// libYcodeUIAgent.dylib: Ycode's UI agent inside an app on a Ycode simulator
// (docs/beta7/b7-simagent.md §3; YcodeSimFeatures/Accessibility has the
// model and the channel).
//
// ycode-simd launches apps with DYLD_INSERT_LIBRARIES naming this library.
// Once the app has finished launching, the agent connects to the device's
// host at the guest path /private/var/run/dev.ycode.ui-agent (a host
// channel, answered by the VMM) and answers its requests on the main
// thread:
//   snapshot    the app's screen as accessibility elements: the public
//               UIAccessibility interface of the app's own objects
//               (isAccessibilityElement, accessibilityLabel / Value / Hint /
//               Traits / Frame, accessibilityIdentifier, the
//               UIAccessibilityContainer methods, accessibilityElementsHidden,
//               accessibilityViewIsModal, accessibilityCustomActions)
//   perform     accessibilityActivate / Increment / Decrement, a custom action
//   insertText  UIKeyInput -insertText: on the first responder
//   openURL     UIApplication -openURL:options:completionHandler:
//   push        a notification payload: the app delegate's
//               -application:didReceiveRemoteNotification:fetchCompletionHandler:
//               and, with an alert, a local notification (UserNotifications)
//   terminate   exit(0) after the reply
// Frames are in the screen's fixed (portrait) coordinate space, in points:
// the device's touch space. Text drawn as pixels is not an element.

#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <sys/socket.h>
#import <sys/un.h>
#import <pthread.h>
#import <QuartzCore/QuartzCore.h>

static const char *kPaths[] = {"/private/var/run/dev.ycode.ui-agent", "/var/run/dev.ycode.ui-agent"};
static const int kVersion = 1;
static const uint32_t kMaxFrame = 16u << 20;

static int gFD = -1;
static pthread_mutex_t gWriteLock = PTHREAD_MUTEX_INITIALIZER;
static BOOL gStarted;
static BOOL gKeyboardShown;
/// The objects of the last snapshot, by guest ID (kept alive for actions).
static NSMutableDictionary<NSString *, id> *gObjects;

static void say(NSString *s) {
    fprintf(stderr, "ycode-ui-agent: %s\n", s.UTF8String);
    fflush(stderr);
}

// MARK: - The channel

static BOOL sendMessage(NSDictionary *m) {
    NSError *e;
    NSData *d = [NSJSONSerialization dataWithJSONObject:m options:0 error:&e];
    if (!d || d.length > kMaxFrame) { say([NSString stringWithFormat:@"cannot encode a reply: %@", e]); return NO; }
    uint32_t n = (uint32_t)d.length;
    uint8_t head[4] = {(uint8_t)(n >> 24), (uint8_t)(n >> 16), (uint8_t)(n >> 8), (uint8_t)n};
    pthread_mutex_lock(&gWriteLock);
    BOOL ok = gFD >= 0;
    const uint8_t *parts[2] = {head, d.bytes};
    size_t lengths[2] = {4, d.length};
    for (int p = 0; ok && p < 2; p++) {
        size_t off = 0;
        while (off < lengths[p]) {
            ssize_t w = write(gFD, parts[p] + off, lengths[p] - off);
            if (w < 0 && errno == EINTR) continue;
            if (w <= 0) { ok = NO; break; }
            off += (size_t)w;
        }
    }
    pthread_mutex_unlock(&gWriteLock);
    return ok;
}

static void reply(NSNumber *rid, NSDictionary *fields) {
    NSMutableDictionary *m = [fields mutableCopy] ?: [NSMutableDictionary dictionary];
    if (rid) m[@"id"] = rid;
    if (!m[@"ok"]) m[@"ok"] = @YES;
    sendMessage(m);
}

static void fail(NSNumber *rid, NSString *why) { reply(rid, @{@"ok": @NO, @"error": why ?: @"failed"}); }

static NSString *stateName(void) {
    switch (UIApplication.sharedApplication.applicationState) {
    case UIApplicationStateActive: return @"active";
    case UIApplicationStateInactive: return @"inactive";
    default: return @"background";
    }
}

// MARK: - Snapshot

typedef struct { UIAccessibilityTraits bit; const char *name; } TraitName;

static NSArray<NSString *> *traitNames(UIAccessibilityTraits t) {
    TraitName names[] = {
        {UIAccessibilityTraitButton, "button"}, {UIAccessibilityTraitLink, "link"}, {UIAccessibilityTraitImage, "image"},
        {UIAccessibilityTraitSelected, "selected"}, {UIAccessibilityTraitPlaysSound, "playsSound"},
        {UIAccessibilityTraitKeyboardKey, "keyboardKey"}, {UIAccessibilityTraitStaticText, "staticText"},
        {UIAccessibilityTraitSummaryElement, "summaryElement"}, {UIAccessibilityTraitNotEnabled, "notEnabled"},
        {UIAccessibilityTraitUpdatesFrequently, "updatesFrequently"}, {UIAccessibilityTraitSearchField, "searchField"},
        {UIAccessibilityTraitStartsMediaSession, "startsMediaSession"}, {UIAccessibilityTraitAdjustable, "adjustable"},
        {UIAccessibilityTraitAllowsDirectInteraction, "allowsDirectInteraction"},
        {UIAccessibilityTraitCausesPageTurn, "causesPageTurn"}, {UIAccessibilityTraitTabBar, "tabBar"},
        {UIAccessibilityTraitHeader, "header"}, {UIAccessibilityTraitToggleButton, "toggleButton"},
        {UIAccessibilityTraitSupportsZoom, "supportsZoom"},
    };
    NSMutableArray *out = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (names[i].bit && (t & names[i].bit) == names[i].bit) [out addObject:@(names[i].name)];
    }
    return out;
}

static BOOL isKind(id o, NSString *className) {
    Class c = NSClassFromString(className);
    return c && [o isKindOfClass:c];
}

/// One word for what an element is (YcodeSimFeatures AXRole).
static NSString *roleOf(id o, UIAccessibilityTraits t, BOOL element) {
    if ([o isKindOfClass:UIWindow.class]) return @"window";
    if ([o isKindOfClass:UISearchTextField.class] || (t & UIAccessibilityTraitSearchField)) return @"searchField";
    if ([o isKindOfClass:UITextField.class]) return ((UITextField *)o).secureTextEntry ? @"secureTextField" : @"textField";
    if ([o isKindOfClass:UITextView.class]) return ((UITextView *)o).editable ? @"textView" : @"text";
    if ([o isKindOfClass:UISwitch.class]) return @"switch";
    if ([o isKindOfClass:UISlider.class]) return @"slider";
    if ([o isKindOfClass:UISegmentedControl.class]) return @"segmentedControl";
    if ([o isKindOfClass:UIPickerView.class] || [o isKindOfClass:UIDatePicker.class]) return @"picker";
    if ([o isKindOfClass:UIProgressView.class]) return @"progress";
    if ([o isKindOfClass:UIActivityIndicatorView.class]) return @"activityIndicator";
    if ([o isKindOfClass:UINavigationBar.class]) return @"navigationBar";
    if ([o isKindOfClass:UITabBar.class]) return @"tabBar";
    if ([o isKindOfClass:UIToolbar.class]) return @"toolbar";
    if ([o isKindOfClass:UITableViewCell.class] || [o isKindOfClass:UICollectionViewCell.class]) return @"cell";
    if ([o isKindOfClass:UITableView.class]) return @"table";
    if ([o isKindOfClass:UICollectionView.class]) return @"collection";
    if (isKind(o, @"WKWebView")) return @"webView";
    if (isKind(o, @"MKMapView")) return @"map";
    if (t & UIAccessibilityTraitKeyboardKey) return @"key";
    if (t & UIAccessibilityTraitTabBar) return @"tabBar";
    if (t & UIAccessibilityTraitHeader) return @"header";
    if (t & UIAccessibilityTraitSearchField) return @"searchField";
    if (t & UIAccessibilityTraitAdjustable) return @"adjustable";
    if (t & UIAccessibilityTraitToggleButton) return @"switch";
    if (t & UIAccessibilityTraitButton) return @"button";
    if (t & UIAccessibilityTraitLink) return @"link";
    if (t & UIAccessibilityTraitImage) return @"image";
    if (t & UIAccessibilityTraitStaticText) return @"text";
    if ([o isKindOfClass:UIScrollView.class]) return @"scrollView";
    return element ? @"element" : @"group";
}

/// Containers kept as groups (the rest are flattened into their parent).
static BOOL keepsGroup(NSString *role) {
    static NSSet *kept;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kept = [NSSet setWithArray:@[@"window", @"navigationBar", @"tabBar", @"toolbar", @"table", @"collection", @"cell",
                                     @"webView", @"map", @"picker", @"segmentedControl", @"alert", @"keyboard"]];
    });
    return [kept containsObject:role];
}

typedef struct {
    UIScreen *screen;
    CGRect bounds;       // fixed coordinate space
    NSMutableDictionary *objects;
    int count;
} Walk;

static NSString *str(id v) {
    if ([v isKindOfClass:NSString.class]) return [(NSString *)v length] ? v : nil;
    if ([v isKindOfClass:NSAttributedString.class]) return [(NSAttributedString *)v length] ? [(NSAttributedString *)v string] : nil;
    return nil;
}

static CGRect fixedFrame(id o, Walk *w) {
    CGRect f = [o accessibilityFrame];
    if (CGRectIsNull(f) || CGRectIsInfinite(f)) return CGRectZero;
    if (w->screen) f = [w->screen.coordinateSpace convertRect:f toCoordinateSpace:w->screen.fixedCoordinateSpace];
    return f;
}

static NSArray *childrenOf(id o) {
    NSArray *elements = nil;
    if ([o respondsToSelector:@selector(accessibilityElements)]) elements = [o accessibilityElements];
    if (elements.count) return elements;
    NSInteger n = [o respondsToSelector:@selector(accessibilityElementCount)] ? [o accessibilityElementCount] : 0;
    if (n > 0 && n != NSNotFound) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:(NSUInteger)n];
        for (NSInteger i = 0; i < n && i < 2000; i++) {
            id e = [o accessibilityElementAtIndex:i];
            if (e) [out addObject:e];
        }
        return out;
    }
    if ([o isKindOfClass:UIView.class]) return ((UIView *)o).subviews;
    return @[];
}

static BOOL hiddenView(id o) {
    if (![o isKindOfClass:UIView.class]) return NO;
    UIView *v = o;
    return v.hidden || v.alpha < 0.01;
}

static NSArray<NSDictionary *> *visit(id o, Walk *w, int depth);

static NSMutableDictionary *nodeFor(id o, Walk *w, BOOL element, NSString *role, UIAccessibilityTraits t) {
    NSMutableDictionary *n = [NSMutableDictionary dictionary];
    NSString *gid = [NSString stringWithFormat:@"%p", o];
    w->objects[gid] = o;
    n[@"id"] = gid;
    n[@"role"] = role;
    NSString *label = str([o accessibilityLabel]);
    NSString *value = str([o accessibilityValue]);
    NSString *hint = str([o accessibilityHint]);
    if (label) n[@"label"] = label;
    if (value) n[@"value"] = value;
    if (hint) n[@"hint"] = hint;
    if ([o respondsToSelector:@selector(accessibilityIdentifier)]) {
        NSString *ident = str([(id<UIAccessibilityIdentification>)o accessibilityIdentifier]);
        if (ident) n[@"identifier"] = ident;
    }
    if ([o isKindOfClass:UITextField.class]) {
        NSString *p = str(((UITextField *)o).placeholder);
        if (p) n[@"placeholder"] = p;
        if (!value) {
            NSString *text = str(((UITextField *)o).text);
            if (text && !((UITextField *)o).secureTextEntry) n[@"value"] = text;
        }
    }
    CGRect f = fixedFrame(o, w);
    n[@"frame"] = @{@"x": @(f.origin.x), @"y": @(f.origin.y), @"width": @(f.size.width), @"height": @(f.size.height)};
    NSArray *traits = traitNames(t);
    if (traits.count) n[@"traits"] = traits;
    BOOL enabled = !(t & UIAccessibilityTraitNotEnabled);
    if ([o isKindOfClass:UIControl.class] && !((UIControl *)o).enabled) enabled = NO;
    if (!enabled) n[@"enabled"] = @NO;
    BOOL selected = (t & UIAccessibilityTraitSelected) != 0;
    if ([o isKindOfClass:UIControl.class] && ((UIControl *)o).selected) selected = YES;
    if (selected) n[@"selected"] = @YES;
    if ([o isKindOfClass:UIResponder.class] && [(UIResponder *)o isFirstResponder]) n[@"focused"] = @YES;
    if (!element) n[@"element"] = @NO;
    if (!CGRectIntersectsRect(f, w->bounds) || CGRectIsEmpty(f)) n[@"onScreen"] = @NO;
    n[@"class"] = NSStringFromClass(object_getClass(o)) ?: @"?";
    NSMutableArray *actions = [NSMutableArray array];
    if (element) [actions addObject:@"activate"];
    if (t & UIAccessibilityTraitAdjustable) [actions addObjectsFromArray:@[@"increment", @"decrement"]];
    if ([o respondsToSelector:@selector(accessibilityCustomActions)]) {
        for (UIAccessibilityCustomAction *a in [o accessibilityCustomActions] ?: @[]) {
            if (a.name.length) [actions addObject:[@"custom:" stringByAppendingString:a.name]];
        }
    }
    if (actions.count) n[@"actions"] = actions;
    w->count++;
    return n;
}

static NSArray<NSDictionary *> *visitChildren(id o, Walk *w, int depth) {
    NSArray *children = childrenOf(o);
    // A modal view hides its siblings (accessibilityViewIsModal).
    for (id c in children.reverseObjectEnumerator) {
        if ([c isKindOfClass:UIView.class] && ((UIView *)c).accessibilityViewIsModal && !hiddenView(c)) {
            children = @[c];
            break;
        }
    }
    NSMutableArray *out = [NSMutableArray array];
    for (id c in children) [out addObjectsFromArray:visit(c, w, depth + 1)];
    return out;
}

static NSArray<NSDictionary *> *visit(id o, Walk *w, int depth) {
    if (!o || depth > 80 || w->count > 5000) return @[];
    if (hiddenView(o)) return @[];
    if ([o respondsToSelector:@selector(accessibilityElementsHidden)] && [o accessibilityElementsHidden]) return @[];
    UIAccessibilityTraits t = [o accessibilityTraits];
    BOOL element = [o isAccessibilityElement];
    NSString *role = roleOf(o, t, element);
    if (element) {
        NSMutableDictionary *n = nodeFor(o, w, YES, role, t);
        // A cell or other element that holds more elements keeps them as children.
        if ([role isEqual:@"cell"] || [role isEqual:@"keyboard"]) {
            NSArray *kids = visitChildren(o, w, depth);
            if (kids.count) n[@"children"] = kids;
        }
        return @[n];
    }
    NSArray *kids = visitChildren(o, w, depth);
    BOOL named = str([o accessibilityLabel]) != nil
        || ([o respondsToSelector:@selector(accessibilityIdentifier)] && str([(id<UIAccessibilityIdentification>)o accessibilityIdentifier]) && kids.count);
    if (keepsGroup(role) || (named && kids.count)) {
        NSMutableDictionary *n = nodeFor(o, w, NO, role, t);
        if (kids.count) n[@"children"] = kids;
        return @[n];
    }
    return kids;
}

static NSArray<UIWindow *> *windowsFrontToBack(UIScreen **screenOut) {
    NSMutableArray<UIWindow *> *all = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateBackground || ws.activationState == UISceneActivationStateUnattached) continue;
        if (screenOut && !*screenOut) *screenOut = ws.screen;
        for (UIWindow *win in ws.windows) {
            if (!win.hidden && win.alpha > 0.01) [all addObject:win];
        }
    }
    [all sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
        if (a.windowLevel == b.windowLevel) return a.isKeyWindow ? NSOrderedAscending : (b.isKeyWindow ? NSOrderedDescending : NSOrderedSame);
        return a.windowLevel > b.windowLevel ? NSOrderedAscending : NSOrderedDescending;
    }];
    return all;
}

static NSDictionary *takeSnapshot(void) {
    CFTimeInterval t0 = CACurrentMediaTime();
    UIScreen *screen = nil;
    NSArray<UIWindow *> *windows = windowsFrontToBack(&screen);
    Walk w = {screen, CGRectZero, [NSMutableDictionary dictionary], 0};
    if (screen) w.bounds = screen.fixedCoordinateSpace.bounds;
    NSMutableArray *roots = [NSMutableArray array];
    for (UIWindow *win in windows) {
        NSArray *kids = visitChildren(win, &w, 0);
        if (!kids.count) continue;
        NSMutableDictionary *n = nodeFor(win, &w, NO, @"window", win.accessibilityTraits);
        n[@"children"] = kids;
        [roots addObject:n];
    }
    gObjects = w.objects;
    NSBundle *main = NSBundle.mainBundle;
    NSString *name = [main objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [main objectForInfoDictionaryKey:@"CFBundleName"];
    NSString *orientation = @"portrait";
    UIInterfaceOrientation io = UIInterfaceOrientationPortrait;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) { io = ((UIWindowScene *)scene).effectiveGeometry.interfaceOrientation; break; }
    }
    if (io == UIInterfaceOrientationPortraitUpsideDown) orientation = @"portraitUpsideDown";
    else if (io == UIInterfaceOrientationLandscapeLeft) orientation = @"landscapeLeft";
    else if (io == UIInterfaceOrientationLandscapeRight) orientation = @"landscapeRight";
    NSMutableDictionary *app = [@{@"bundleID": main.bundleIdentifier ?: @"?", @"pid": @(getpid()), @"state": stateName()} mutableCopy];
    if (name) app[@"name"] = name;
    return @{
        @"version": @(kVersion),
        @"sequence": @0,
        @"app": app,
        @"screen": @{@"width": @(w.bounds.size.width), @"height": @(w.bounds.size.height),
                     @"scale": @(screen ? screen.scale : 3), @"orientation": orientation},
        @"elements": roots,
        @"keyboardShown": @(gKeyboardShown),
        @"guestMilliseconds": @((CACurrentMediaTime() - t0) * 1000),
        @"notes": @[],
    };
}

// MARK: - Actions

static UIResponder *firstResponderIn(UIView *v) {
    if (v.isFirstResponder) return v;
    for (UIView *s in v.subviews) {
        UIResponder *r = firstResponderIn(s);
        if (r) return r;
    }
    return nil;
}

static void perform(NSNumber *rid, NSString *action, NSString *gid) {
    id o = gObjects[gid ?: @""];
    if (!o) return fail(rid, @"the element is gone (take a new snapshot)");
    BOOL ok = NO;
    if ([action isEqual:@"activate"]) {
        ok = [o accessibilityActivate];
        if (!ok) return fail(rid, @"the element did not handle activate (tap it instead)");
    } else if ([action isEqual:@"increment"]) {
        [o accessibilityIncrement];
        ok = YES;
    } else if ([action isEqual:@"decrement"]) {
        [o accessibilityDecrement];
        ok = YES;
    } else if ([action hasPrefix:@"custom:"]) {
        NSString *name = [action substringFromIndex:7];
        for (UIAccessibilityCustomAction *a in [o accessibilityCustomActions] ?: @[]) {
            if (![a.name isEqual:name]) continue;
            if (a.actionHandler) ok = a.actionHandler(a);
            else if (a.target && a.selector) {
                NSMethodSignature *sig = [a.target methodSignatureForSelector:a.selector];
                if (sig.numberOfArguments == 3) ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(a.target, a.selector, a);
                else ok = ((BOOL (*)(id, SEL))objc_msgSend)(a.target, a.selector);
            }
            break;
        }
        if (!ok) return fail(rid, [NSString stringWithFormat:@"the custom action %@ failed or is not there", name]);
    } else {
        return fail(rid, [NSString stringWithFormat:@"unknown action %@", action]);
    }
    reply(rid, @{@"done": @YES});
}

static void insertText(NSNumber *rid, NSString *text) {
    UIScreen *screen = nil;
    for (UIWindow *w in windowsFrontToBack(&screen)) {
        UIResponder *r = firstResponderIn(w);
        if ([r conformsToProtocol:@protocol(UIKeyInput)]) {
            [(id<UIKeyInput>)r insertText:text ?: @""];
            return reply(rid, @{@"done": @YES});
        }
    }
    fail(rid, @"no text field has keyboard focus");
}

static void deliverPush(NSNumber *rid, NSDictionary *payload) {
    if (![payload isKindOfClass:NSDictionary.class]) return fail(rid, @"the payload is not a JSON object");
    NSMutableArray *done = [NSMutableArray array];
    UIApplication *app = UIApplication.sharedApplication;
    id<UIApplicationDelegate> delegate = app.delegate;
    SEL remote = @selector(application:didReceiveRemoteNotification:fetchCompletionHandler:);
    if ([delegate respondsToSelector:remote]) {
        [delegate application:app didReceiveRemoteNotification:payload fetchCompletionHandler:^(UIBackgroundFetchResult r) { (void)r; }];
        [done addObject:@"didReceiveRemoteNotification"];
    }
    NSDictionary *aps = [payload[@"aps"] isKindOfClass:NSDictionary.class] ? payload[@"aps"] : nil;
    id alert = aps[@"alert"];
    if (alert) {
        UNMutableNotificationContent *c = [UNMutableNotificationContent new];
        if ([alert isKindOfClass:NSString.class]) c.body = alert;
        else if ([alert isKindOfClass:NSDictionary.class]) {
            c.title = [alert[@"title"] isKindOfClass:NSString.class] ? alert[@"title"] : @"";
            c.subtitle = [alert[@"subtitle"] isKindOfClass:NSString.class] ? alert[@"subtitle"] : @"";
            c.body = [alert[@"body"] isKindOfClass:NSString.class] ? alert[@"body"] : @"";
        }
        if ([aps[@"badge"] isKindOfClass:NSNumber.class]) c.badge = aps[@"badge"];
        if (aps[@"sound"]) c.sound = UNNotificationSound.defaultSound;
        c.userInfo = payload;
        NSString *ident = [NSString stringWithFormat:@"ycode-push-%f", CACurrentMediaTime()];
        UNNotificationRequest *req = [UNNotificationRequest requestWithIdentifier:ident content:c trigger:nil];
        [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:req withCompletionHandler:^(NSError *e) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSMutableArray *all = [done mutableCopy];
                [all addObject:e ? [NSString stringWithFormat:@"notification not shown: %@", e.localizedDescription] : @"notification"];
                reply(rid, @{@"done": all});
            });
        }];
        return;
    }
    if (!done.count) return fail(rid, @"the app takes no remote notifications and the payload has no aps.alert");
    reply(rid, @{@"done": done});
}

static void handle(NSDictionary *m) {
    NSNumber *rid = [m[@"id"] isKindOfClass:NSNumber.class] ? m[@"id"] : nil;
    NSString *op = m[@"op"];
    if ([op isEqual:@"snapshot"]) {
        @try {
            reply(rid, @{@"snapshot": takeSnapshot()});
        } @catch (NSException *e) {
            fail(rid, [NSString stringWithFormat:@"snapshot failed: %@: %@", e.name, e.reason]);
        }
    } else if ([op isEqual:@"perform"]) {
        perform(rid, m[@"action"], m[@"element"]);
    } else if ([op isEqual:@"insertText"]) {
        insertText(rid, m[@"text"]);
    } else if ([op isEqual:@"openURL"]) {
        NSURL *url = [m[@"url"] isKindOfClass:NSString.class] ? [NSURL URLWithString:m[@"url"]] : nil;
        if (!url) return fail(rid, @"not a URL");
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL ok) {
            ok ? reply(rid, @{@"done": @YES}) : fail(rid, @"no app opened the URL");
        }];
    } else if ([op isEqual:@"push"]) {
        deliverPush(rid, m[@"payload"]);
    } else if ([op isEqual:@"terminate"]) {
        reply(rid, @{@"done": @YES});
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ exit(0); });
    } else if ([op isEqual:@"ping"]) {
        reply(rid, @{@"state": stateName()});
    } else {
        fail(rid, [NSString stringWithFormat:@"unknown op %@", op]);
    }
}

// MARK: - Connection

static int connectHost(void) {
    for (size_t i = 0; i < sizeof(kPaths) / sizeof(kPaths[0]); i++) {
        int fd = socket(AF_UNIX, SOCK_STREAM, 0);
        if (fd < 0) return -1;
        struct sockaddr_un a = {0};
        a.sun_family = AF_UNIX;
        strlcpy(a.sun_path, kPaths[i], sizeof(a.sun_path));
        if (connect(fd, (struct sockaddr *)&a, sizeof(a)) == 0) return fd;
        close(fd);
    }
    return -1;
}

static BOOL readAll(int fd, uint8_t *p, size_t n) {
    size_t off = 0;
    while (off < n) {
        ssize_t r = read(fd, p + off, n - off);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return NO;
        off += (size_t)r;
    }
    return YES;
}

static void *channelLoop(void *arg) {
    (void)arg;
    pthread_setname_np("ycode-ui-agent");
    unsigned delay = 1;
    for (;;) {
        int fd = connectHost();
        if (fd < 0) {
            sleep(delay);
            if (delay < 10) delay++;
            continue;
        }
        delay = 1;
        pthread_mutex_lock(&gWriteLock);
        gFD = fd;
        pthread_mutex_unlock(&gWriteLock);
        __block NSString *state = @"active";
        dispatch_sync(dispatch_get_main_queue(), ^{ state = stateName(); });
        NSBundle *main = NSBundle.mainBundle;
        NSString *name = [main objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [main objectForInfoDictionaryKey:@"CFBundleName"] ?: @"";
        sendMessage(@{@"event": @"hello", @"pid": @(getpid()), @"bundleID": main.bundleIdentifier ?: @"?", @"name": name,
                      @"state": state, @"version": @(kVersion)});
        say([NSString stringWithFormat:@"connected (%@, pid %d)", main.bundleIdentifier, getpid()]);
        for (;;) {
            uint8_t head[4];
            if (!readAll(fd, head, 4)) break;
            uint32_t n = (uint32_t)head[0] << 24 | (uint32_t)head[1] << 16 | (uint32_t)head[2] << 8 | head[3];
            if (n > kMaxFrame) break;
            NSMutableData *body = [NSMutableData dataWithLength:n];
            if (!readAll(fd, body.mutableBytes, n)) break;
            NSDictionary *m = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
            if (![m isKindOfClass:NSDictionary.class]) continue;
            dispatch_async(dispatch_get_main_queue(), ^{ handle(m); });
        }
        pthread_mutex_lock(&gWriteLock);
        gFD = -1;
        pthread_mutex_unlock(&gWriteLock);
        close(fd);
        say(@"disconnected; reconnecting");
        sleep(1);
    }
    return NULL;
}

static void start(void) {
    if (gStarted) return;
    gStarted = YES;
    pthread_t t;
    pthread_create(&t, NULL, channelLoop, NULL);
    pthread_detach(t);
}

static void sendState(void) {
    if (gFD >= 0) sendMessage(@{@"event": @"state", @"state": stateName()});
}

__attribute__((constructor)) static void ycode_ui_agent_loaded(void) {
    if (getenv("YCODE_UI_AGENT_DISABLE")) return;
    // Only apps: a process without UIApplication's main bundle id does nothing.
    if (!NSBundle.mainBundle.bundleIdentifier) return;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *n) { (void)n; start(); }];
    [nc addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *n) { (void)n; gKeyboardShown = YES; }];
    [nc addObserverForName:UIKeyboardDidHideNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *n) { (void)n; gKeyboardShown = NO; }];
    for (NSString *name in @[UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                             UIApplicationDidEnterBackgroundNotification, UIApplicationWillEnterForegroundNotification]) {
        [nc addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            (void)n;
            sendState();
        }];
    }
    // An app whose launch notification already went (a late insert) starts on the next turn.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication) start();
    });
}
