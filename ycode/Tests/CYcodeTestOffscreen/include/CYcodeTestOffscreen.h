// The offscreen guard for Ycode's macOS test bundle (ycode/README.md,
// "Nothing on screen"). It is linked into every macOS test target and
// installs itself when the bundle loads, before any test runs: no window,
// panel, sheet, alert or menu of a test process reaches a display.
//
// - Every window ordered in, and every frame given to a visible window, is
//   moved 20,000 points to the left of all displays (only when it would
//   touch one, by AppKit's display list or the window server's), and
//   AppKit's constraint to a screen is off, so it stays there. Sheets and
//   child windows are placed the same way. A visible window that moves,
//   resizes or changes screen by any other path (AppKit's own, a display
//   added or rearranged) is moved off again at once; after a display
//   change every visible window gets its frame again. Windows order in and
//   out without AppKit's animations, which draw on a display even for a
//   window off every display.
// - Every window is fully transparent on the window server (its
//   `alphaValue` still reads what was set, except for AppKit itself, which
//   reads 0 when it creates a deferred window's server window or animates a
//   sheet or popover; drawing is unchanged), so a window that reaches a
//   display shows nothing there. Such a window still counts as on a display
//   for the checks below.
// - App-modal alerts and panels (`runModal`, open and save panels) are not
//   shown: they return Cancel at once. Menus do not pop up. The app is not
//   activated. Finder and other apps are not asked to open anything. Each of
//   these is noted (`YcodeOffscreenSuppressed`).
// - A sentinel thread, started with the first window, checks the window
//   server every 100 ms for a window of this process on a display. The
//   window server can hold a window there while AppKit's frame for it is off
//   every display (a display that drops out and comes back moves such
//   windows to the main display's top left without telling AppKit), so the
//   sentinel moves the window off on the window server itself, from its own
//   thread, every tick it is there, then has the main thread give the window
//   server AppKit's frame again. It notes the window
//   (`YcodeOffscreenViolations`), and at exit the process fails (status 1)
//   naming it.
//
// `YCODE_TESTS_ON_SCREEN=1` turns all of it off, for a recording the owner
// runs by hand. Nothing in CI or an agent's run sets it.
// `YCODE_OFFSCREEN_TRACE=1` prints each window the guard moves, with the
// test frame that showed it.

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Whether the guard is installed in this process.
BOOL YcodeOffscreenIsActive(void);

/// What the guard kept off the screen instead of showing (modal alerts and
/// panels, menus, activation, files opened in other apps), one line each.
NSArray<NSString *> *YcodeOffscreenSuppressed(void);

/// Windows of this process on a display now, from the window server (one
/// line each: number, layer, bounds, alpha). Empty when none.
NSArray<NSString *> *YcodeOffscreenWindowsOnDisplays(void);

/// Every window of this process the sentinel found on a display since the
/// process started, one line each. Empty when none.
NSArray<NSString *> *YcodeOffscreenViolations(void);

/// Runs `capture` (a `screencapture -l` of the window) with the window
/// opaque on the window server; the window is moved off the displays first,
/// and is transparent again afterwards. Without it a capture is blank.
void YcodeOffscreenOpaqueDuringCapture(NSWindow *window, void (NS_NOESCAPE ^capture)(void));

/// Moves a window as AppKit's own paths or the window server would, past
/// the guard's setters (tests of the guard). The sentinel ignores the
/// window during the call.
void YcodeOffscreenMoveUnguardedForTesting(NSWindow *window, NSRect frame);

/// Moves a window on the window server alone, as the window server does
/// with windows off every display when a display is removed or added:
/// AppKit's frame stays as it was. `topLeft` is in the window server's
/// coordinates (origin at the main display's top left). The sentinel moves
/// the window off again without noting it. NO when the call is not
/// available.
BOOL YcodeOffscreenMoveOnWindowServerForTesting(NSWindow *window, NSPoint topLeft);

/// How many times the guard moved a window off the displays.
NSInteger YcodeOffscreenParkCount(void);

/// `frame` unchanged when it touches no display, else moved left of all of
/// them (same size and height on screen).
NSRect YcodeOffscreenParkedFrame(NSRect frame);

/// The run-loop guard (RunLoopGuard.m): whether it watches this process's
/// main run loop. True in a Swift Testing run once the run has started;
/// when that loop stops before the run ends, the process fails (status 1)
/// instead of ending silently with status 0.
BOOL YcodeRunLoopGuardIsArmed(void);

/// Whether the keeper runs the main run loop again after a stray stop
/// (RunLoopGuard.m; off with `YCODE_TESTS_PLAIN_MAIN_LOOP=1`).
BOOL YcodeRunLoopKeeperIsRunning(void);

/// How deeply runs of the main run loop are nested right now (main thread
/// only): 1 is Swift Testing's own run, 2 the keeper's, more a nested wait.
long YcodeMainRunLoopDepth(void);

/// How many stops of the main run loop the keeper absorbed (each would have
/// ended the run).
long YcodeRunLoopStrayStops(void);

NS_ASSUME_NONNULL_END
