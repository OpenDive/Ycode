# B7-GUARD: the test offscreen guard in full runs (1.0.0-beta.7)

The guard is `ycode/Tests/CYcodeTestOffscreen` (README "Nothing on
screen"). Alone, `OffscreenGuardTests` passed 12/12; in two full
`YcodeUITests` runs on 2026-12-03 dozens of windows of the test process
were reported on the main display, almost all at the main display's top
left `{{0, 0}, size}`, most transparent (alpha 0), some opaque (popovers,
sheets, panels), and `OffscreenGuardTests` itself failed in every test
that asks the window server.

## What happened

It was not the load. The guard's suites, plus four window-heavy suites,
passed at a Mac load of about 140 with 16 extra busy loops. Two things were
wrong.

1. **A display dropping out moves windows that are off every display.**
   On 2026-12-03 the main display (the external one) dropped out for about
   a second and came back at 14:43, 17:10, 17:13, 17:37, 17:48 and 18:00
   (the window server's log: hot-plug "out", then "in"; it had not happened
   on the days before). While it is out, the built-in display is the only
   one and becomes main at (0, 0); when it is back, it is main again. Across
   that change the window server puts the windows that are on no display at
   the main display's top left, and AppKit is not told: AppKit's frame for
   the window still says it is 20,000 points to the left.

   The guard's sentinel saw such a window, but:
   - it moved it by AppKit's frame. That frame was already off every
     display, so `park` did nothing, and the window stayed on the display
     until it was closed;
   - it did so once per window, through `dispatch_async` to the main queue.
     A Swift Testing test runs as a main-queue job and pumps the run loop
     itself; the main queue is not drained inside it, so the request waited
     until the test returned, and a test doing synchronous work holds the
     main thread for seconds in any case.

   The same signature, a window at `{{0, 0}, size}` with AppKit's frame
   still parked, is produced on demand by moving a window on the window
   server alone (`YcodeOffscreenMoveOnWindowServerForTesting`), which is
   how the new tests reproduce it.

2. **Some windows were opaque on the window server.** The guard keeps every
   window at alpha 0 on the window server and answers `alphaValue` with the
   alpha that was asked for. AppKit itself reads `alphaValue`:
   - when it creates a deferred window's server window, inside the
     ordering-in call, so deferred windows (sheets, panels, many popovers)
     were made with alpha 1;
   - when it animates a sheet, popover or panel in or out, so those faded
     from 1.
   Sheets and child windows also reached the window server through the
   parent (`beginSheet:`, `addChildWindow:ordered:`), past the guard's
   ordering methods. Off every display that does not show; with the window
   moved to (0, 0) by (1), it showed (the opaque `_NSPopoverWindow`,
   `MergeSheetWindow`, `GlassPanel` and "Untitled" lines in the log).

## The fix (`Offscreen.m`)

- **The window server's view decides.** Each sentinel tick (100 ms), every
  window of the process that the window server shows on a display is moved
  off on the window server itself, from the sentinel's thread, to the left
  of every display (the window server's move call, looked up at run time as
  open-source window managers use it; without it the main-thread step below
  still runs). Then the main thread gives the window server AppKit's frame
  again (`resync`: two different frames, the parked one last, so AppKit
  sends it even when it believes nothing changed). This runs every tick the
  window is there, not once, and the main-thread step is a run-loop block,
  which runs inside a test's nested run loop.
- **After a display change** (the window server's reconfiguration callback
  and AppKit's screen-parameters notification), every visible window gets
  its frame again, at once and 0.5 s and 2 s later.
- **Frames are checked against both display lists**, AppKit's and the
  window server's: AppKit's lags behind or is empty while a display is
  removed or added.
- **AppKit's own reads of `alphaValue` get the real alpha (0)**: the getter
  checks the calling image, and a window that is being ordered in answers
  its real alpha too. Everyone else (tests, Ycode, Foundation's key-value
  coding, which animator proxies use) still reads what was set.
- **Sheets and child windows** (`beginSheet:completionHandler:`,
  `beginCriticalSheet:completionHandler:`, `addChildWindow:ordered:`) go
  through the guard's ordering-in path (parked first, transparent, checked
  after).

The guard's public behaviour is unchanged. New: the test hook
`YcodeOffscreenMoveOnWindowServerForTesting`.

## Tests

- `OffscreenGuardTests.aWindowTheWindowServerMovedIsMovedBackAtOnce` (two
  points): a window moved on the window server alone is off again within
  2 s, AppKit's frame unchanged.
- `OffscreenGuardStressTests` (new file), with busy loops it starts and
  stops by exact PID and a thread that samples the window server every
  2 ms:
  - `everyKindOfWindowStaysOffAndTransparentUnderLoad`: 5 s of windows
    ordered in by every call (deferred and not), sheets, child windows,
    panels and popovers: none on a display, none opaque, no violation.
  - `windowsTheWindowServerMovesAreMovedBackWhileTheMainThreadIsBusy`: six
    windows moved to (0, 0)…(0, 150) on the window server while the main
    thread is held for 1.5 s: none still there while it is held, none on a
    display for 0.6 s or more, AppKit's frames kept.

A/B on the Mac (logs in the agent's scratch folder):

| Guard | `--filter OffscreenGuard` |
|---|---|
| original (b16f9d53) plus the test hook | 8 issues: opaque windows under load; windows moved by the window server stay at `{{0, 0}, …}` (the full run's signature); `noWindowOfThisProcessHasBeenOnADisplay` fails |
| fixed | 15/15, three times in a row with 8 more busy loops |

## Runs

- Full `YcodeUITests` on the Mac at `52bcb65d` (before the placement step),
  19:52–20:27: 1057 tests, `OffscreenGuardTests` and
  `OffscreenGuardStressTests` passed, **no `OffscreenGuard: a window …`
  line and no exit-time guard failure**. 8 tests failed, none of the
  guard's: `DeviceHubYcrunTests`, `welcomeOpenClosesWelcomeFirst` and
  `AgentModeUITests` (known load flakes); `remoteSimulatorSortsWithTheSimulatorsByRuntime`
  and `typingAnOpeningParenthesisAfterATypeShowsItsParameterLists` pass
  alone; `testDiamondsReplaceNumbersAndIssuesHaveNoGutterGlyph`,
  `testNavigatorModesToggleAndDiamonds` and `runsTestsAndMarksResults`
  fail alone too (test-count text and diamonds, from the B7-SCHEMES merge
  in the base `b16f9d53`, not the guard).
- Focused at `1f5f553b`: `OffscreenGuard|PopoversB5UITests|B4WindowsUITests|MergeSheet`,
  43 tests, passed twice; `--filter OffscreenGuard` 15/15 (several runs,
  three of them with 8 extra busy loops).

## Observed at a real drop-out (19:29:56, 2026-12-03)

Four watcher processes were running (busy main thread, 600 ms of each
second; each keeps three parked windows and orders a fresh one in every
2 s): two with the original guard, two with the fixed one.

- Windows ordered in **before** the drop-out stayed where they were.
- Every window ordered in **after** it, in all four processes, landed at
  the window server's `{{0, 0}, {420, 332}}` while AppKit's frame said
  `{{-20420, 40}, …}`, and it stayed so for as long as the processes ran
  (checked for 40 s). None of the four received AppKit's
  screen-parameters notification.
- In that state, giving the window its frame again through AppKit (two
  different frames) and ordering it out and in again left it at (0, 0);
  the window server's own move took it off at once (the fixed guard's
  sentinel: `{{-20420, 0}, …}`, off every display).
- A process started after the drop-out was not affected.

So the cause is per process: a process that is alive (and busy) across the
drop-out cannot place new windows with AppKit any more. With the sentinel
step alone every such window is moved off within one tick (≤ 100 ms) and
stays off, but it is on the display for up to that tick, and the sentinel
notes it.

**Placing on the window server (commit `1f5f553b`).** Once a display has
changed (the window server's reconfiguration callback) or the sentinel has
found any window of the process on a display, every order-in is committed
at once (`[CATransaction flush]`, which makes the window server create and
order the window synchronously, checked on the Mac) and, if the window
server put the window on a display while AppKit's frame is off every
display, the guard moves it off on the window server before control
returns to the caller. Until one of those events, nothing changes, so a
normal run behaves exactly as in the full run below.

## Left open

- Whether that placement keeps every window off in the stuck state, with
  no sentinel note at all, was not observed: no drop-out happened in the
  30 minutes the coordinator allowed after the code was ready. It is
  verified in a normal process (focused runs below); in the stuck state
  the parts it relies on were observed (the window server's move holds;
  AppKit's frame does not move the window back on its own while nothing
  re-sends it).
- The external display's drop-outs themselves are a hardware, cable or
  monitor-power problem on the Mac, outside Ycode.
- README "Nothing on screen" (not this workstream's file) should say the
  above; suggested text is in the report.
