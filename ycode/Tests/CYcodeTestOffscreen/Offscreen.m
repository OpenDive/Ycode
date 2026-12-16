// The offscreen guard; see include/CYcodeTestOffscreen.h.

#import "CYcodeTestOffscreen.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <objc/objc-exception.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <unistd.h>
#if __has_feature(ptrauth_calls)
#import <ptrauth.h>
#endif

#if !__has_feature(objc_arc)
#error "CYcodeTestOffscreen is built with ARC"
#endif

// MARK: State

// Each test bundle links its own copy of this file, and one process may load
// several bundles. The first copy to load installs the guard; it keeps the
// state in a dictionary attached to the NSWindow class (selectors are unique
// in a process, so every copy finds it), and the other copies only read it.
static NSMutableDictionary *shared;
static BOOL trace;
static NSMutableArray<NSString *> *suppressed;
static NSMutableArray<NSString *> *violations;
static NSMutableSet<NSNumber *> *reportedWindows;
static atomic_bool sentinelStarted;
static dispatch_source_t sentinel;
/// Window numbers the guard made transparent on the window server (they
/// still count when one is on a display), and those a test moves past the
/// guard on purpose (`YcodeOffscreenMoveUnguardedForTesting`).
static NSMutableSet<NSNumber *> *transparentWindows;
static NSMutableSet<NSNumber *> *exemptWindows;
/// Windows being captured (`YcodeOffscreenOpaqueDuringCapture`): opaque for
/// the length of the capture.
static NSMutableSet<NSValue *> *capturing;
/// Windows a test moved on the window server alone
/// (`YcodeOffscreenMoveOnWindowServerForTesting`): the sentinel moves them
/// off without noting them, once.
static NSMutableSet<NSNumber *> *serverMovedWindows;

/// The gap between a moved window and the leftmost display: wider than any
/// display, so a display attached or rearranged during the run (to the left
/// of the others) does not reach the windows already moved.
static const CGFloat gap = 20000;

static void note(NSMutableArray<NSString *> *list, NSString *line) {
    @synchronized(shared) { [list addObject:line]; }
}

static NSArray<NSString *> *copyOf(NSMutableArray<NSString *> *list) {
    if (!list) return @[];
    @synchronized(shared) { return [list copy]; }
}

extern char *swift_demangle(const char *name, size_t length, char *out, size_t *outSize, uint32_t flags) __attribute__((weak_import));

/// The first frame of the calling stack in a test's Swift code, for notes.
static NSString *caller(void) {
    for (NSString *frame in [NSThread callStackSymbols]) {
        NSArray<NSString *> *parts = [frame componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        parts = [parts filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
        if (parts.count < 4) continue;
        NSString *symbol = parts[3];
        if (![symbol hasPrefix:@"$s"] || ![symbol containsString:@"Tests"]) continue;
        if (swift_demangle) {
            char *plain = swift_demangle(symbol.UTF8String, strlen(symbol.UTF8String), NULL, NULL, 0);
            if (plain) {
                NSString *out = @(plain);
                free(plain);
                return out;
            }
        }
        return symbol;
    }
    return @"(no test frame)";
}

static void suppress(NSString *what) {
    note(suppressed, what);
    if (trace) fprintf(stderr, "OffscreenGuard: suppressed %s from %s\n", what.UTF8String, caller().UTF8String);
}

// MARK: Displays

/// The displays as AppKit sees them and as the window server does (in
/// AppKit's coordinates): while a display is removed or added, AppKit's
/// list lags behind or is empty, so a frame is checked against both.
static NSArray<NSValue *> *displayFrames(void) {
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    for (NSScreen *s in [NSScreen screens]) [out addObject:[NSValue valueWithRect:s.frame]];
    CGDirectDisplayID ids[32];
    uint32_t n = 0;
    if (CGGetActiveDisplayList(32, ids, &n) == kCGErrorSuccess && n > 0) {
        CGFloat mainHeight = CGDisplayBounds(CGMainDisplayID()).size.height;
        for (uint32_t i = 0; i < n; i++) {
            CGRect b = CGDisplayBounds(ids[i]);
            [out addObject:[NSValue valueWithRect:NSMakeRect(b.origin.x, mainHeight - CGRectGetMaxY(b), b.size.width, b.size.height)]];
        }
    }
    return out;
}

static BOOL touchesAScreen(NSRect r) {
    for (NSValue *d in displayFrames()) {
        if (NSIntersectsRect(r, d.rectValue)) return YES;
    }
    return NO;
}

NSRect YcodeOffscreenParkedFrame(NSRect r) {
    NSArray<NSValue *> *displays = displayFrames();
    if (displays.count == 0 || !touchesAScreen(r)) return r;
    CGFloat left = 0;
    for (NSValue *d in displays) left = MIN(left, NSMinX(d.rectValue));
    r.origin.x = floor(left - gap - NSWidth(r));
    return r;
}

/// The window server's view: windows of this process on an active display,
/// each as its number, bounds (the window server's coordinates) and a line
/// naming it.
static NSArray<NSDictionary *> *windowsOnDisplays(void) {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    CGDirectDisplayID ids[32];
    uint32_t n = 0;
    if (CGGetActiveDisplayList(32, ids, &n) != kCGErrorSuccess || n == 0) return out;
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!list) return out;
    pid_t me = getpid();
    NSSet<NSNumber *> *transparent, *exempt;
    @synchronized(shared) {
        transparent = [transparentWindows copy];
        exempt = [exemptWindows copy];
    }
    for (NSDictionary *info in (__bridge NSArray *)list) {
        if ([info[(__bridge NSString *)kCGWindowOwnerPID] intValue] != me) continue;
        NSNumber *number = info[(__bridge NSString *)kCGWindowNumber];
        if ([exempt containsObject:number]) continue;
        // A transparent window of AppKit's own does not count; one the guard
        // made transparent does (its frame reached a display all the same).
        double alpha = [info[(__bridge NSString *)kCGWindowAlpha] doubleValue];
        if (alpha <= 0 && ![transparent containsObject:number]) continue;
        CGRect b;
        NSDictionary *bounds = info[(__bridge NSString *)kCGWindowBounds];
        if (!bounds || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &b)) continue;
        for (uint32_t i = 0; i < n; i++) {
            CGRect x = CGRectIntersection(b, CGDisplayBounds(ids[i]));
            if (!CGRectIsNull(x) && x.size.width >= 1 && x.size.height >= 1) {
                NSString *name = info[(__bridge NSString *)kCGWindowName];
                NSString *line = [NSString stringWithFormat:@"window %@ layer %@ at %@ alpha %.2f on display %u%@",
                                  number, info[(__bridge NSString *)kCGWindowLayer], NSStringFromRect(NSRectFromCGRect(b)), alpha, ids[i],
                                  name.length ? [NSString stringWithFormat:@" named \"%@\"", name] : @""];
                [out addObject:@{@"number": number, @"bounds": [NSValue valueWithRect:NSRectFromCGRect(b)], @"line": line}];
                break;
            }
        }
    }
    CFRelease(list);
    return out;
}

NSArray<NSString *> *YcodeOffscreenWindowsOnDisplays(void) {
    return [windowsOnDisplays() valueForKey:@"line"];
}

// MARK: The window server's own calls

/// The window server's calls that move a window, as open-source window
/// managers use them; looked up at run time (NULL when missing). They move
/// a window without the main thread, which a test may keep busy for
/// seconds, and without AppKit, whose frame for the window is already right.
typedef int (*ConnectionIMP)(void);
typedef CGError (*ServerMoveIMP)(int, uint32_t, CGPoint *);
static ConnectionIMP serverConnection;
static ServerMoveIMP serverMove;

static BOOL moveOnServer(NSInteger number, CGPoint topLeft) {
    if (!serverConnection || !serverMove || number <= 0) return NO;
    return serverMove(serverConnection(), (uint32_t)number, &topLeft) == kCGErrorSuccess;
}

/// Runs `block` on the main thread at its next run loop pass, in any mode,
/// even inside a test that runs the run loop from a main-queue job (where
/// blocks sent to the main queue wait until the test returns).
/// Set once a display was removed or added, or a window of this process was
/// found on a display: from then on AppKit may no longer place windows on
/// the window server (a process alive across a display drop-out puts every
/// window it orders in at the main display's top left, whatever AppKit's
/// frame), so the guard checks each window it orders in on the window
/// server and moves it there itself.
static atomic_bool placeOnServer;

/// The window server's bounds for one window (null when it has none).
static CGRect serverBounds(NSInteger number) {
    CGRect b = CGRectNull;
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)number);
    if (!list) return b;
    if (CFArrayGetCount(list) > 0) {
        NSDictionary *info = ((__bridge NSArray *)list)[0];
        NSDictionary *bounds = info[(__bridge NSString *)kCGWindowBounds];
        if (!bounds || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &b)) b = CGRectNull;
    }
    CFRelease(list);
    return b;
}

static BOOL onAnActiveDisplay(CGRect b) {
    if (CGRectIsNull(b)) return NO;
    CGDirectDisplayID ids[32];
    uint32_t n = 0;
    if (CGGetActiveDisplayList(32, ids, &n) != kCGErrorSuccess) return NO;
    for (uint32_t i = 0; i < n; i++) {
        CGRect x = CGRectIntersection(b, CGDisplayBounds(ids[i]));
        if (!CGRectIsNull(x) && x.size.width >= 1 && x.size.height >= 1) return YES;
    }
    return NO;
}

static void onMain(dispatch_block_t block) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, block);
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

// MARK: Moving windows

typedef void (*SetFrameIMP)(id, SEL, NSRect, BOOL);
static SetFrameIMP origSetFrame;

// MARK: Transparency

typedef void (*SetAlphaIMP)(id, SEL, CGFloat);
typedef CGFloat (*AlphaIMP)(id, SEL);
static SetAlphaIMP origSetAlpha;
static AlphaIMP origAlpha;
static char requestedAlphaKey;

/// AppKit's image: the alpha getter answers AppKit itself with the real
/// alpha (0), everyone else with the one asked for.
static const void *appKitBase;

static BOOL calledFromAppKit(const void *ret) {
#if __has_feature(ptrauth_calls)
    ret = ptrauth_strip(ret, ptrauth_key_return_address);
#endif
    Dl_info info;
    return appKitBase && dladdr(ret, &info) && info.dli_fbase == appKitBase;
}

/// The window is fully transparent on the window server from the moment
/// it exists or is ordered in, whatever alpha it is given: a window that
/// reaches a display by a path the guard does not know shows nothing there.
/// `alphaValue` still answers what was asked, and drawing (`cacheDisplay`,
/// layers) is unchanged.
static void makeTransparent(NSWindow *w) {
    if (!origSetAlpha) return;
    @synchronized(shared) {
        if ([capturing containsObject:[NSValue valueWithNonretainedObject:w]]) return;
    }
    if (!objc_getAssociatedObject(w, &requestedAlphaKey)) {
        objc_setAssociatedObject(w, &requestedAlphaKey, @(origAlpha(w, @selector(alphaValue))), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (origAlpha(w, @selector(alphaValue)) != 0) origSetAlpha(w, @selector(setAlphaValue:), 0);
    if (w.windowNumber > 0) {
        @synchronized(shared) { [transparentWindows addObject:@(w.windowNumber)]; }
    }
}

static void park(NSWindow *w, NSString *why) {
    makeTransparent(w);
    NSRect f = w.frame, p = YcodeOffscreenParkedFrame(f);
    if (NSEqualRects(f, p)) return;
    origSetFrame(w, @selector(setFrame:display:), p, NO);
    @synchronized(shared) { shared[@"parks"] = @([shared[@"parks"] integerValue] + 1); }
    if (trace) {
        fprintf(stderr, "OffscreenGuard: moved %s \"%s\" (%s) from %s to %s; %s\n", NSStringFromClass(w.class).UTF8String,
                w.title.UTF8String, why.UTF8String, NSStringFromRect(f).UTF8String, NSStringFromRect(p).UTF8String, caller().UTF8String);
    }
}

/// Gives the window server the window's frame again, moved off every
/// display. AppKit sends a frame only when it differs from the one AppKit
/// has, so `park` cannot correct a window the window server holds somewhere
/// else than AppKit believes (see `resyncAll`): two different frames, the
/// parked one last, reach the window server either way.
static void resync(NSWindow *w, NSString *why) {
    makeTransparent(w);
    NSRect f = w.frame, p = YcodeOffscreenParkedFrame(f);
    origSetFrame(w, @selector(setFrame:display:), NSOffsetRect(p, -1, 0), NO);
    origSetFrame(w, @selector(setFrame:display:), p, NO);
    @synchronized(shared) { shared[@"parks"] = @([shared[@"parks"] integerValue] + 1); }
    if (trace) {
        fprintf(stderr, "OffscreenGuard: gave %s \"%s\" (%s) its frame %s again; %s\n", NSStringFromClass(w.class).UTF8String,
                w.title.UTF8String, why.UTF8String, NSStringFromRect(p).UTF8String, caller().UTF8String);
    }
}

static void startSentinel(void);

/// Ordering-in calls in progress (main thread): AppKit may place the window
/// while it orders it in, before it counts as visible.
static NSInteger orderingIn;
/// The same per window: AppKit creates a deferred window's server window
/// inside the call, reading `alphaValue` for it.
static char orderingInKey;

/// A frame given to this window would reach the window server now.
static BOOL placed(NSWindow *w) { return w.isVisible || orderingIn > 0; }

/// Who ordered each window in last (window number → class, title, test),
/// so the sentinel can name a window it finds without the main thread.
static NSMutableDictionary<NSNumber *, NSString *> *orderedBy;

/// Before a window is ordered in: off every display first.
static void beforeOrderIn(NSWindow *w, NSString *why) {
    startSentinel();
    if (w.windowNumber > 0) {
        NSString *who = [NSString stringWithFormat:@"%@ \"%@\" ordered in by %@ (%@)", NSStringFromClass(w.class), w.title, caller(), why];
        @synchronized(shared) { orderedBy[@(w.windowNumber)] = who; }
    }
    park(w, why);
    orderingIn += 1;
    objc_setAssociatedObject(w, &orderingInKey, @([objc_getAssociatedObject(w, &orderingInKey) integerValue] + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// After anything that may have placed a visible window: off again if it is on.
static void afterChange(NSWindow *w, NSString *why) {
    if (placed(w)) park(w, why);
}

/// After the window was ordered in.
/// After a window is ordered in, once `placeOnServer` is set: the order-in
/// is committed to the window server at once and, if the window server put
/// the window on a display while AppKit's frame is off every display, it is
/// moved off there, before the window server draws it.
static void placeOnTheServer(NSWindow *w, NSString *why) {
    if (!atomic_load(&placeOnServer) || !serverMove || w.windowNumber <= 0 || !w.isVisible) return;
    [CATransaction flush];
    CGRect b = serverBounds(w.windowNumber);
    if (!onAnActiveDisplay(b) || touchesAScreen(w.frame)) return;
    moveOnServer(w.windowNumber, CGPointMake(NSMinX(w.frame), CGRectGetMinY(b)));
    if (trace) {
        fprintf(stderr, "OffscreenGuard: the window server put %s \"%s\" (%s) at %s; moved it there to x %.0f\n", NSStringFromClass(w.class).UTF8String,
                w.title.UTF8String, why.UTF8String, NSStringFromRect(NSRectFromCGRect(b)).UTF8String, NSMinX(w.frame));
    }
}

static void afterOrderIn(NSWindow *w, NSString *why) {
    orderingIn -= 1;
    NSInteger mine = [objc_getAssociatedObject(w, &orderingInKey) integerValue] - 1;
    objc_setAssociatedObject(w, &orderingInKey, mine > 0 ? @(mine) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    makeTransparent(w);
    afterChange(w, why);
    placeOnTheServer(w, why);
}

/// Runs an ordering call with the window's ordering animation off. AppKit
/// draws a document window's appear and close animations (a fade and a
/// slight zoom) on a display even for a window off every display.
static void still(NSWindow *w, void (^call)(void)) {
    NSWindowAnimationBehavior saved = w.animationBehavior;
    if (saved != NSWindowAnimationBehaviorNone) w.animationBehavior = NSWindowAnimationBehaviorNone;
    call();
    if (saved != NSWindowAnimationBehaviorNone) w.animationBehavior = saved;
}

// MARK: The sentinel

/// Windows the sentinel asked the main thread to move off (one request at
/// a time per window).
static NSMutableSet<NSNumber *> *fixing;

static void sentinelTick(void) {
    NSArray<NSDictionary *> *on = windowsOnDisplays();
    if (on.count == 0) return;
    CGDirectDisplayID ids[32];
    uint32_t n = 0;
    CGFloat left = 0;
    if (CGGetActiveDisplayList(32, ids, &n) == kCGErrorSuccess) {
        for (uint32_t i = 0; i < n; i++) left = MIN(left, CGRectGetMinX(CGDisplayBounds(ids[i])));
    }
    for (NSDictionary *found in on) {
        NSInteger number = [found[@"number"] integerValue];
        NSRect b = [found[@"bounds"] rectValue];
        BOOL fresh, pending;
        @synchronized(shared) {
            fresh = ![reportedWindows containsObject:@(number)] && ![serverMovedWindows containsObject:@(number)];
            if (fresh) [reportedWindows addObject:@(number)];
            pending = [fixing containsObject:@(number)];
            if (!pending) [fixing addObject:@(number)];
        }
        if (fresh) {
            NSString *who;
            @synchronized(shared) { who = orderedBy[@(number)]; }
            NSString *line = found[@"line"];
            NSString *entry = who ? [line stringByAppendingFormat:@"; %@", who] : line;
            note(violations, entry);
            fprintf(stderr, "OffscreenGuard: a window of this test process is on a display: %s\n", entry.UTF8String);
        }
        // Every tick it is still there, not only the first. The window
        // server may hold a window on a display while AppKit's frame for it
        // is off every display (a display removed and added moves such
        // windows, and AppKit is not told): moving it by AppKit's frame does
        // nothing then. It is moved off here on the window server, at once
        // and whatever the main thread is doing, to the left of every display
        // as the guard places windows; the main thread then gives AppKit's
        // frame to the window server again.
        moveOnServer(number, CGPointMake(floor(left - gap - NSWidth(b)), NSMinY(b)));
        atomic_store(&placeOnServer, true);
        if (pending) continue;
        onMain(^{
            @synchronized(shared) { [fixing removeObject:@(number)]; }
            if (!NSApp) return;
            NSWindow *w = [NSApp windowWithWindowNumber:number];
            if (!w) return;
            if (fresh) note(violations, [NSString stringWithFormat:@"window %ld is %@ \"%@\"", (long)number, NSStringFromClass(w.class), w.title]);
            resync(w, @"sentinel");
            @synchronized(shared) { [serverMovedWindows removeObject:@(number)]; }
        });
    }
}

static void startSentinel(void) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&sentinelStarted, &expected, true)) return;
    dispatch_queue_t q = dispatch_queue_create("dev.ycode.tests.offscreen-sentinel", DISPATCH_QUEUE_SERIAL);
    sentinel = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(sentinel, dispatch_time(DISPATCH_TIME_NOW, 0), 100 * NSEC_PER_MSEC, 10 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(sentinel, ^{ @autoreleasepool { sentinelTick(); } });
    dispatch_resume(sentinel);
}

static void checkAtExit(void) {
    if (!atomic_load(&sentinelStarted)) return;
    @autoreleasepool {
        NSMutableArray<NSString *> *all = [copyOf(violations) mutableCopy];
        [all addObjectsFromArray:YcodeOffscreenWindowsOnDisplays()];
        if (all.count == 0) return;
        fprintf(stderr, "OffscreenGuard: windows of this test process were on a display (ycode/README.md, \"Nothing on screen\"):\n");
        for (NSString *line in all) fprintf(stderr, "  %s\n", line.UTF8String);
        _exit(1);
    }
}

// MARK: Swizzling

static IMP replace(Class cls, SEL sel, id block) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        fprintf(stderr, "OffscreenGuard: %s has no %s\n", class_getName(cls), sel_getName(sel));
        return NULL;
    }
    IMP imp = imp_implementationWithBlock(block);
    IMP old = method_getImplementation(m);
    // An inherited method gets an override in `cls`; its own is replaced.
    if (class_addMethod(cls, sel, imp, method_getTypeEncoding(m))) return old;
    return method_setImplementation(m, imp);
}

/// AppKit would move a window that touches no display back onto one: the
/// constraint to a screen keeps every frame as given, in NSWindow and in
/// each system subclass with a constraint of its own (panels). Ycode's own
/// overrides stay, so their tests still test them; the setters' check
/// catches one that would put a window on a display.
static void unconstrain(void) {
    Class W = [NSWindow class];
    SEL constrain = @selector(constrainFrameRect:toScreen:);
    NSRect (^keep)(NSWindow *, NSRect, NSScreen *) = ^NSRect(NSWindow *w, NSRect r, NSScreen *s) { return r; };
    method_setImplementation(class_getInstanceMethod(W, constrain), imp_implementationWithBlock(keep));
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) {
        const char *image = class_getImageName(classes[i]);
        if (!image || strncmp(image, "/System/", 8) != 0) continue;
        Class sup = class_getSuperclass(classes[i]);
        while (sup && sup != W) sup = class_getSuperclass(sup);
        if (!sup) continue;
        unsigned int n = 0;
        Method *methods = class_copyMethodList(classes[i], &n);
        for (unsigned int j = 0; j < n; j++) {
            if (method_getName(methods[j]) == constrain) method_setImplementation(methods[j], imp_implementationWithBlock(keep));
        }
        free(methods);
    }
    free(classes);
}

/// Prints every Objective-C exception's name, reason and stack as it is
/// raised (AppKit's layout catches one and crashes on it without printing
/// the reason). The engine's own unsatisfiable-constraint exceptions, which
/// it handles, are left out.
static objc_exception_preprocessor previousPreprocessor;
static id logException(id e) {
    if ([e isKindOfClass:[NSException class]]) {
        NSException *x = e;
        if (![x.reason containsString:@"not satisfiable"]) {
            fprintf(stderr, "YcodeTestException: %s: %s\n%s\n", x.name.UTF8String, x.reason.UTF8String,
                    [[NSThread.callStackSymbols subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)40, NSThread.callStackSymbols.count))]
                        componentsJoinedByString:@"\n"].UTF8String);
        }
    }
    return previousPreprocessor ? previousPreprocessor(e) : e;
}
static void logExceptions(void) { previousPreprocessor = objc_setExceptionPreprocessor(logException); }

static void guardWindows(void) {
    Class W = [NSWindow class];
    Dl_info appKit;
    if (dladdr((const void *)method_getImplementation(class_getInstanceMethod(W, @selector(orderOut:))), &appKit)) appKitBase = appKit.dli_fbase;
    origAlpha = (AlphaIMP)method_getImplementation(class_getInstanceMethod(W, @selector(alphaValue)));
    origSetAlpha = (SetAlphaIMP)replace(W, @selector(setAlphaValue:), ^(NSWindow *w, CGFloat a) {
        objc_setAssociatedObject(w, &requestedAlphaKey, @(a), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        makeTransparent(w);
    });
    replace(W, @selector(alphaValue), ^CGFloat(NSWindow *w) {
        NSNumber *asked = objc_getAssociatedObject(w, &requestedAlphaKey);
        // AppKit reads the alpha when it creates a deferred window's server
        // window (inside the ordering-in call) and when it animates a sheet,
        // popover or panel in or out: it gets the real one (0), or the window
        // would be opaque on the window server.
        if (objc_getAssociatedObject(w, &orderingInKey) || calledFromAppKit(__builtin_return_address(0))) {
            return origAlpha(w, @selector(alphaValue));
        }
        return asked ? asked.doubleValue : origAlpha(w, @selector(alphaValue));
    });
    typedef id (*InitIMP)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);
    static InitIMP initIMP;
    initIMP = (InitIMP)replace(W, @selector(initWithContentRect:styleMask:backing:defer:),
                               ^id(NSWindow *w, NSRect r, NSWindowStyleMask style, NSBackingStoreType backing, BOOL deferred) {
        NSWindow *made = initIMP(w, @selector(initWithContentRect:styleMask:backing:defer:), r, style, backing, deferred);
        if (made) makeTransparent(made);
        return made;
    });
    origSetFrame = (SetFrameIMP)replace(W, @selector(setFrame:display:), ^(NSWindow *w, NSRect r, BOOL display) {
        if (placed(w)) {
            NSRect asked = r;
            r = YcodeOffscreenParkedFrame(r);
            if (trace && !NSEqualRects(asked, r)) {
                fprintf(stderr, "OffscreenGuard: kept %s \"%s\" off at %s instead of %s (setFrame:display:%s)\n",
                        NSStringFromClass(w.class).UTF8String, w.title.UTF8String, NSStringFromRect(r).UTF8String,
                        NSStringFromRect(asked).UTF8String, w.isVisible ? "" : ", ordering in");
            }
        }
        origSetFrame(w, @selector(setFrame:display:), r, display);
    });

    typedef void (*Animate)(id, SEL, NSRect, BOOL, BOOL);
    static Animate animate;
    animate = (Animate)replace(W, @selector(setFrame:display:animate:), ^(NSWindow *w, NSRect r, BOOL display, BOOL anim) {
        if (placed(w)) r = YcodeOffscreenParkedFrame(r);
        animate(w, @selector(setFrame:display:animate:), r, display, anim);
        afterChange(w, @"setFrame:display:animate:");
    });

    typedef void (*PointIMP)(id, SEL, NSPoint);
    static PointIMP origin, topLeft;
    origin = (PointIMP)replace(W, @selector(setFrameOrigin:), ^(NSWindow *w, NSPoint p) {
        if (placed(w)) p = YcodeOffscreenParkedFrame((NSRect){p, w.frame.size}).origin;
        origin(w, @selector(setFrameOrigin:), p);
        afterChange(w, @"setFrameOrigin:");
    });
    topLeft = (PointIMP)replace(W, @selector(setFrameTopLeftPoint:), ^(NSWindow *w, NSPoint p) {
        if (placed(w)) {
            NSSize s = w.frame.size;
            NSRect r = YcodeOffscreenParkedFrame(NSMakeRect(p.x, p.y - s.height, s.width, s.height));
            p = NSMakePoint(r.origin.x, NSMaxY(r));
        }
        topLeft(w, @selector(setFrameTopLeftPoint:), p);
        afterChange(w, @"setFrameTopLeftPoint:");
    });

    typedef void (*PlainIMP)(id, SEL);
    static PlainIMP center, regardless;
    center = (PlainIMP)replace(W, @selector(center), ^(NSWindow *w) {
        center(w, @selector(center));
        afterChange(w, @"center");
    });
    regardless = (PlainIMP)replace(W, @selector(orderFrontRegardless), ^(NSWindow *w) {
        beforeOrderIn(w, @"orderFrontRegardless");
        still(w, ^{ regardless(w, @selector(orderFrontRegardless)); });
        afterOrderIn(w, @"orderFrontRegardless");
    });

    typedef void (*SenderIMP)(id, SEL, id);
    static SenderIMP front, back, keyFront;
    front = (SenderIMP)replace(W, @selector(orderFront:), ^(NSWindow *w, id sender) {
        beforeOrderIn(w, @"orderFront:");
        still(w, ^{ front(w, @selector(orderFront:), sender); });
        afterOrderIn(w, @"orderFront:");
    });
    back = (SenderIMP)replace(W, @selector(orderBack:), ^(NSWindow *w, id sender) {
        beforeOrderIn(w, @"orderBack:");
        still(w, ^{ back(w, @selector(orderBack:), sender); });
        afterOrderIn(w, @"orderBack:");
    });
    keyFront = (SenderIMP)replace(W, @selector(makeKeyAndOrderFront:), ^(NSWindow *w, id sender) {
        beforeOrderIn(w, @"makeKeyAndOrderFront:");
        still(w, ^{ keyFront(w, @selector(makeKeyAndOrderFront:), sender); });
        afterOrderIn(w, @"makeKeyAndOrderFront:");
    });

    typedef void (*OrderIMP)(id, SEL, NSWindowOrderingMode, NSInteger);
    static OrderIMP order;
    order = (OrderIMP)replace(W, @selector(orderWindow:relativeTo:), ^(NSWindow *w, NSWindowOrderingMode place, NSInteger other) {
        if (place != NSWindowOut) beforeOrderIn(w, @"orderWindow:relativeTo:");
        still(w, ^{ order(w, @selector(orderWindow:relativeTo:), place, other); });
        if (place != NSWindowOut) afterOrderIn(w, @"orderWindow:relativeTo:");
    });

    static SenderIMP out;
    out = (SenderIMP)replace(W, @selector(orderOut:), ^(NSWindow *w, id sender) {
        still(w, ^{ out(w, @selector(orderOut:), sender); });
    });
    static PlainIMP closeIMP;
    closeIMP = (PlainIMP)replace(W, @selector(close), ^(NSWindow *w) {
        still(w, ^{ closeIMP(w, @selector(close)); });
    });

    typedef void (*BoolIMP)(id, SEL, BOOL);
    static BoolIMP visible;
    visible = (BoolIMP)replace(W, @selector(setIsVisible:), ^(NSWindow *w, BOOL flag) {
        if (flag) beforeOrderIn(w, @"setIsVisible:");
        still(w, ^{ visible(w, @selector(setIsVisible:), flag); });
        if (flag) afterOrderIn(w, @"setIsVisible:");
    });

    // Sheets and child windows are ordered in by the parent, past the
    // ordering methods above.
    typedef void (*SheetIMP)(id, SEL, NSWindow *, id);
    static SheetIMP sheetIMP, criticalIMP;
    sheetIMP = (SheetIMP)replace(W, @selector(beginSheet:completionHandler:), ^(NSWindow *w, NSWindow *sheet, id done) {
        beforeOrderIn(sheet, @"beginSheet:");
        sheetIMP(w, @selector(beginSheet:completionHandler:), sheet, done);
        afterOrderIn(sheet, @"beginSheet:");
    });
    criticalIMP = (SheetIMP)replace(W, @selector(beginCriticalSheet:completionHandler:), ^(NSWindow *w, NSWindow *sheet, id done) {
        beforeOrderIn(sheet, @"beginCriticalSheet:");
        criticalIMP(w, @selector(beginCriticalSheet:completionHandler:), sheet, done);
        afterOrderIn(sheet, @"beginCriticalSheet:");
    });
    typedef void (*ChildIMP)(id, SEL, NSWindow *, NSWindowOrderingMode);
    static ChildIMP childIMP;
    childIMP = (ChildIMP)replace(W, @selector(addChildWindow:ordered:), ^(NSWindow *w, NSWindow *child, NSWindowOrderingMode place) {
        beforeOrderIn(child, @"addChildWindow:ordered:");
        childIMP(w, @selector(addChildWindow:ordered:), child, place);
        afterOrderIn(child, @"addChildWindow:ordered:");
    });

    unconstrain();

    // Full screen and the Dock's minimize animation would show the window.
    replace(W, @selector(toggleFullScreen:), ^(NSWindow *w, id sender) {
        suppress([NSString stringWithFormat:@"toggleFullScreen: of %@", NSStringFromClass(w.class)]);
    });
    replace(W, @selector(miniaturize:), ^(NSWindow *w, id sender) {
        suppress([NSString stringWithFormat:@"miniaturize: of %@", NSStringFromClass(w.class)]);
    });
}

/// After a display is removed or added (a monitor that drops out for a
/// second does both), the window server moves windows that are off every
/// display onto the main one, and AppKit's frames are not updated: every
/// visible window gets its parked frame again, at once and twice more while
/// the window server settles.
static void resyncAll(NSString *why) {
    if (!NSApp) return;
    for (NSWindow *w in NSApp.windows) {
        if (w.isVisible) resync(w, why);
    }
}

static void displaysChanged(CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags, void *info) {
    if (flags & kCGDisplayBeginConfigurationFlag) return;
    atomic_store(&placeOnServer, true);
    for (NSNumber *delay in @[@0, @0.5, @2]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ onMain(^{ resyncAll(@"a display change"); }); });
    }
}

/// Frames that change without the setters above (AppKit's own paths, the
/// window server moving a window, a display added, removed or rearranged)
/// are caught where AppKit reports them: a visible window that moved,
/// resized, changed screen or visibility, or became key, is moved off again
/// at once; after a display change every visible window is.
static void watchWindows(void) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    for (NSNotificationName name in @[NSWindowDidMoveNotification, NSWindowDidResizeNotification, NSWindowDidChangeScreenNotification,
                                      NSWindowDidChangeOcclusionStateNotification, NSWindowDidBecomeKeyNotification,
                                      NSWindowDidBecomeMainNotification]) {
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
            NSWindow *w = n.object;
            if (![NSThread isMainThread] || ![w isKindOfClass:[NSWindow class]]) return;
            if (placed(w)) park(w, n.name);
        }];
    }
    [center addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([NSThread isMainThread]) resyncAll(@"a display change");
    }];
    CGDisplayRegisterReconfigurationCallback(displaysChanged, NULL);
}

static void guardModals(void) {
    replace([NSAlert class], @selector(runModal), ^NSModalResponse(NSAlert *a) {
        suppress([NSString stringWithFormat:@"NSAlert runModal \"%@\"", a.messageText]);
        return NSModalResponseCancel;
    });
    replace([NSApplication class], @selector(runModalForWindow:), ^NSModalResponse(NSApplication *app, NSWindow *w) {
        suppress([NSString stringWithFormat:@"runModalForWindow: %@ \"%@\"", NSStringFromClass(w.class), w.title]);
        return NSModalResponseCancel;
    });
    // Open panels inherit these; an own implementation is replaced too.
    for (Class P in @[[NSSavePanel class], [NSOpenPanel class]]) {
        replace(P, @selector(runModal), ^NSModalResponse(NSSavePanel *p) {
            suppress([NSString stringWithFormat:@"%@ runModal", NSStringFromClass(p.class)]);
            return NSModalResponseCancel;
        });
        replace(P, @selector(beginSheetModalForWindow:completionHandler:), ^(NSSavePanel *p, NSWindow *w, void (^done)(NSModalResponse)) {
            suppress([NSString stringWithFormat:@"%@ beginSheetModalForWindow:", NSStringFromClass(p.class)]);
            if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(NSModalResponseCancel); });
        });
        replace(P, @selector(beginWithCompletionHandler:), ^(NSSavePanel *p, void (^done)(NSModalResponse)) {
            suppress([NSString stringWithFormat:@"%@ beginWithCompletionHandler:", NSStringFromClass(p.class)]);
            if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(NSModalResponseCancel); });
        });
    }
}

static void guardMenus(void) {
    replace([NSMenu class], @selector(popUpMenuPositioningItem:atLocation:inView:),
            ^BOOL(NSMenu *m, NSMenuItem *item, NSPoint at, NSView *view) {
        suppress([NSString stringWithFormat:@"popUpMenuPositioningItem: \"%@\" (%ld items)", m.title, (long)m.numberOfItems]);
        return NO;
    });
    Class meta = object_getClass([NSMenu class]);
    replace(meta, @selector(popUpContextMenu:withEvent:forView:), ^(id cls, NSMenu *m, NSEvent *e, NSView *v) {
        suppress([NSString stringWithFormat:@"popUpContextMenu: \"%@\"", m.title]);
    });
    replace(meta, @selector(popUpContextMenu:withEvent:forView:withFont:), ^(id cls, NSMenu *m, NSEvent *e, NSView *v, NSFont *f) {
        suppress([NSString stringWithFormat:@"popUpContextMenu: \"%@\"", m.title]);
    });
    replace([NSPopUpButtonCell class], @selector(performClickWithFrame:inView:), ^(NSPopUpButtonCell *c, NSRect r, NSView *v) {
        suppress([NSString stringWithFormat:@"pop-up button menu \"%@\"", c.title]);
    });
}

static void guardApp(void) {
    replace([NSApplication class], @selector(activateIgnoringOtherApps:), ^(NSApplication *app, BOOL flag) {
        suppress(@"activateIgnoringOtherApps:");
    });
    if ([NSApplication instancesRespondToSelector:@selector(activate)]) {
        replace([NSApplication class], @selector(activate), ^(NSApplication *app) { suppress(@"activate"); });
    }
}

static NSError *notOpened(void) { return [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]; }

static void guardWorkspace(void) {
    Class S = [NSWorkspace class];
    replace(S, @selector(openURL:), ^BOOL(NSWorkspace *ws, NSURL *url) {
        suppress([NSString stringWithFormat:@"NSWorkspace openURL: %@", url]);
        return YES;
    });
    replace(S, @selector(openURL:configuration:completionHandler:),
            ^(NSWorkspace *ws, NSURL *url, NSWorkspaceOpenConfiguration *c, void (^done)(NSRunningApplication *, NSError *)) {
        suppress([NSString stringWithFormat:@"NSWorkspace openURL:configuration: %@", url]);
        if (done) done(nil, notOpened());
    });
    replace(S, @selector(openURLs:withApplicationAtURL:configuration:completionHandler:),
            ^(NSWorkspace *ws, NSArray<NSURL *> *urls, NSURL *app, NSWorkspaceOpenConfiguration *c,
              void (^done)(NSRunningApplication *, NSError *)) {
        suppress([NSString stringWithFormat:@"NSWorkspace openURLs: %@ with %@", urls, app]);
        if (done) done(nil, notOpened());
    });
    replace(S, @selector(openApplicationAtURL:configuration:completionHandler:),
            ^(NSWorkspace *ws, NSURL *app, NSWorkspaceOpenConfiguration *c, void (^done)(NSRunningApplication *, NSError *)) {
        suppress([NSString stringWithFormat:@"NSWorkspace openApplicationAtURL: %@", app]);
        if (done) done(nil, notOpened());
    });
    replace(S, @selector(activateFileViewerSelectingURLs:), ^(NSWorkspace *ws, NSArray<NSURL *> *urls) {
        suppress([NSString stringWithFormat:@"NSWorkspace activateFileViewerSelectingURLs: %@", urls]);
    });
    replace(S, @selector(selectFile:inFileViewerRootedAtPath:), ^BOOL(NSWorkspace *ws, NSString *path, NSString *root) {
        suppress([NSString stringWithFormat:@"NSWorkspace selectFile: %@", path]);
        return YES;
    });
}

// MARK: Public

BOOL YcodeOffscreenIsActive(void) { return shared != nil; }
NSArray<NSString *> *YcodeOffscreenSuppressed(void) { return copyOf(suppressed); }
NSArray<NSString *> *YcodeOffscreenViolations(void) {
    void (^start)(void) = shared[@"startSentinel"];
    if (start) start();
    return copyOf(violations);
}
void YcodeOffscreenOpaqueDuringCapture(NSWindow *w, void (NS_NOESCAPE ^capture)(void)) {
    if (!origSetAlpha) { capture(); return; }
    park(w, @"a capture");
    NSValue *key = [NSValue valueWithNonretainedObject:w];
    NSNumber *asked = objc_getAssociatedObject(w, &requestedAlphaKey);
    @synchronized(shared) { [capturing addObject:key]; }
    origSetAlpha(w, @selector(setAlphaValue:), asked ? asked.doubleValue : 1);
    [CATransaction flush];
    capture();
    @synchronized(shared) { [capturing removeObject:key]; }
    makeTransparent(w);
    [CATransaction flush];
}

void YcodeOffscreenMoveUnguardedForTesting(NSWindow *w, NSRect frame) {
    if (!origSetFrame) return;
    NSNumber *number = @(w.windowNumber);
    @synchronized(shared) { [exemptWindows addObject:number]; }
    origSetFrame(w, @selector(setFrame:display:), frame, NO);
    @synchronized(shared) { [exemptWindows removeObject:number]; }
}

BOOL YcodeOffscreenMoveOnWindowServerForTesting(NSWindow *w, NSPoint topLeft) {
    if (!shared || !serverConnection || !serverMove || w.windowNumber <= 0) return NO;
    @synchronized(shared) { [serverMovedWindows addObject:@(w.windowNumber)]; }
    if (moveOnServer(w.windowNumber, NSPointToCGPoint(topLeft))) return YES;
    @synchronized(shared) { [serverMovedWindows removeObject:@(w.windowNumber)]; }
    return NO;
}

NSInteger YcodeOffscreenParkCount(void) {
    if (!shared) return 0;
    @synchronized(shared) { return [shared[@"parks"] integerValue]; }
}

// Runs when the test bundle loads, before any test.
__attribute__((constructor)) static void install(void) {
    NSDictionary<NSString *, NSString *> *env = [[NSProcessInfo processInfo] environment];
    if ([env[@"YCODE_TESTS_ON_SCREEN"] isEqualToString:@"1"]) {
        fprintf(stderr, "OffscreenGuard: off (YCODE_TESTS_ON_SCREEN=1): test windows may appear on screen\n");
        return;
    }
    trace = [env[@"YCODE_OFFSCREEN_TRACE"] isEqualToString:@"1"];
    serverConnection = (ConnectionIMP)dlsym(RTLD_DEFAULT, "SLSMainConnectionID");
    serverMove = (ServerMoveIMP)dlsym(RTLD_DEFAULT, "SLSMoveWindow");
    Class W = [NSWindow class];
    SEL key = @selector(ycodeOffscreenGuardState);
    NSMutableDictionary *installed = objc_getAssociatedObject(W, key);
    if (installed) {
        // Another bundle's copy guards this process; share its state.
        shared = installed;
        suppressed = shared[@"suppressed"];
        violations = shared[@"violations"];
        reportedWindows = shared[@"reported"];
        transparentWindows = shared[@"transparent"];
        exemptWindows = shared[@"exempt"];
        capturing = shared[@"capturing"];
        serverMovedWindows = shared[@"serverMoved"];
        return;
    }
    suppressed = [NSMutableArray array];
    violations = [NSMutableArray array];
    reportedWindows = [NSMutableSet set];
    transparentWindows = [NSMutableSet set];
    exemptWindows = [NSMutableSet set];
    capturing = [NSMutableSet set];
    serverMovedWindows = [NSMutableSet set];
    orderedBy = [NSMutableDictionary dictionary];
    fixing = [NSMutableSet set];
    shared = [@{@"suppressed": suppressed, @"violations": violations, @"reported": reportedWindows, @"parks": @0,
                @"transparent": transparentWindows, @"exempt": exemptWindows, @"capturing": capturing, @"serverMoved": serverMovedWindows,
                @"startSentinel": [^{ startSentinel(); } copy]} mutableCopy];
    objc_setAssociatedObject(W, key, shared, OBJC_ASSOCIATION_RETAIN);
    logExceptions();
    guardWindows();
    watchWindows();
    guardModals();
    guardMenus();
    guardApp();
    guardWorkspace();
    atexit(checkAtExit);
}
