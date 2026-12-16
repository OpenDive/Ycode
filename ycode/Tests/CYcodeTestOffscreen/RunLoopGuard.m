// The main run loop of a Swift Testing process: kept running, and guarded;
// see include/CYcodeTestOffscreen.h and docs/beta7/b7-fix-runner.md.
//
// Swift Testing runs a test process from an `async` main. Its main thread
// runs the main run loop once (`CFRunLoopRun`) for the whole run, and the
// testing library calls `exit` itself, from inside that run, once the run is
// over and its summary is written. When something stops that run first,
// `CFRunLoopRun` returns, the async main ends, and the process exits with
// status 0 in the middle of the run: no summary, the remaining suites never
// run, and `swift test` reports success.
//
// A stop meant for a nested run reaches it: AppKit's event thread queues a
// block that stops the main run loop to wake an event wait (when an event
// arrives from the window server), and `Process.waitUntilExit()` queues one
// when the child ends. When the nested wait has already returned, the block
// runs in the outer run. An application's own loop (`NSApp.run`) simply runs
// again after such a stop; Swift Testing's does not.
//
// - The keeper (B7-FIX-WIRING's finding and design): once the async main's
//   run has started, a run-loop block in it runs the main run loop itself, in
//   the default mode, and runs it again whenever something stops it, as
//   `NSApp.run` would. Main-actor work, timers, sources and blocks are served
//   as before; a stray stop ends only this inner run; the process still ends
//   when Swift Testing calls `exit` from its last job. A run-loop block, not
//   a main-queue block: inside a main-queue block the main queue is not
//   drained, and main-actor work would wait. At exit it prints how many stops
//   it absorbed. `YCODE_TESTS_PLAIN_MAIN_LOOP=1` turns it off.
// - The guard: it watches the main run loop's entries and exits and counts
//   how deeply they nest. The entry at depth 0 that comes from the async
//   main's drain (`swift_task_asyncMainDrainQueue` on the stack) arms it and
//   starts the keeper. When that run exits anyway (the keeper is off, or
//   something got past it), the run did not end the way it should: the guard
//   prints a loud block and ends the process with status 1, so the run
//   fails. Nested runs (the keeper's, a test's `RunLoop.main.run(until:)`,
//   AppKit's tracking loops) do not count.

#import "CYcodeTestOffscreen.h"
#import <dlfcn.h>
#import <execinfo.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <string.h>

#if !__has_feature(objc_arc)
#error "CYcodeTestOffscreen is built with ARC"
#endif

/// Nesting depth of the main run loop (main thread only).
static NSInteger depth;
/// The depth of the async main's run once armed, else 0.
static NSInteger armedDepth;
static atomic_bool armedFlag;
static atomic_bool keeperRunning;
static atomic_long strayStops;

/// Whether the calling stack holds the async main's drain (the Swift
/// runtime's main executor loop).
static BOOL calledFromAsyncMain(void) {
    void *frames[48];
    int n = backtrace(frames, 48);
    for (int i = 0; i < n; i++) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_sname && strstr(info.dli_sname, "swift_task_asyncMainDrainQueue")) return YES;
    }
    return NO;
}

static void reportStrayStops(void) {
    long n = atomic_load(&strayStops);
    if (n > 0) fprintf(stderr, "RunLoopGuard: the main run loop was stopped %ld time(s) during the run and kept running\n", n);
}

/// Runs inside the async main's run, as its first block, and never returns.
static void startKeeper(void) {
    if ([[[NSProcessInfo processInfo] environment][@"YCODE_TESTS_PLAIN_MAIN_LOOP"] isEqualToString:@"1"]) return;
    atexit(reportStrayStops);
    CFRunLoopRef main = CFRunLoopGetMain();
    CFRunLoopPerformBlock(main, kCFRunLoopDefaultMode, ^{
        // A timer far off keeps the default mode from being empty, so a run
        // waits instead of returning at once.
        CFRunLoopTimerRef keep = CFRunLoopTimerCreateWithHandler(
            NULL, CFAbsoluteTimeGetCurrent() + 1.0e9, 1.0e9, 0, 0, ^(CFRunLoopTimerRef timer) { (void)timer; });
        CFRunLoopAddTimer(main, keep, kCFRunLoopDefaultMode);
        CFRelease(keep);
        atomic_store(&keeperRunning, true);
        for (;;) {
            if (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0e10, false) == kCFRunLoopRunStopped) {
                atomic_fetch_add(&strayStops, 1);
            }
        }
    });
    CFRunLoopWakeUp(main);
}

static void mainLoopActivity(CFRunLoopActivity activity) {
    if (activity == kCFRunLoopEntry) {
        depth += 1;
        if (depth == 1 && armedDepth == 0 && calledFromAsyncMain()) {
            armedDepth = 1;
            atomic_store(&armedFlag, true);
            startKeeper();
        }
        return;
    }
    // kCFRunLoopExit
    if (armedDepth > 0 && depth == armedDepth) {
        fflush(stdout);
        fprintf(stderr,
                "\nRunLoopGuard: FAILED: the main run loop of this test process stopped before the test run finished.\n"
                "RunLoopGuard: Swift Testing's async main would now exit with status 0 and no summary, and every test\n"
                "RunLoopGuard: not yet finished would be skipped without a word. Something stopped the main run loop\n"
                "RunLoopGuard: (a CFRunLoopStop block from AppKit's event thread or Process.waitUntilExit(), NSApp.stop,\n"
                "RunLoopGuard: a main loop left with nothing to run) and the keeper did not run it again%s.\n"
                "RunLoopGuard: The run is incomplete; ending with status 1. To find the caller, see docs/beta7/b7-fix-runner.md.\n",
                atomic_load(&keeperRunning) ? "" : " (it is off: YCODE_TESTS_PLAIN_MAIN_LOOP=1, or it never started)");
        fflush(stderr);
        exit(1);
    }
    depth = MAX(0, depth - 1);
}

BOOL YcodeRunLoopGuardIsArmed(void) {
    return atomic_load(&armedFlag);
}

BOOL YcodeRunLoopKeeperIsRunning(void) {
    return atomic_load(&keeperRunning);
}

long YcodeMainRunLoopDepth(void) {
    return (long)depth;
}

long YcodeRunLoopStrayStops(void) {
    return atomic_load(&strayStops);
}

__attribute__((constructor)) static void installRunLoopGuard(void) {
    // One copy per process: each test bundle links this file, and a process
    // may load several bundles.
    Class marker = [NSObject class];
    SEL key = @selector(ycodeRunLoopGuardInstalled);
    if (objc_getAssociatedObject(marker, key)) return;
    objc_setAssociatedObject(marker, key, @YES, OBJC_ASSOCIATION_RETAIN);
    CFRunLoopObserverRef observer = CFRunLoopObserverCreateWithHandler(
        kCFAllocatorDefault, kCFRunLoopEntry | kCFRunLoopExit, true, LONG_MIN,
        ^(CFRunLoopObserverRef o, CFRunLoopActivity activity) { (void)o; mainLoopActivity(activity); });
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
    CFRelease(observer);
}
