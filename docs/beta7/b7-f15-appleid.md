# B7-F15-APPLEID: the first live Apple Account sign-in on Linux

Scope (`b7-f15.md`, "B7-F15-APPLEID"): the owner's live sign-in on the Thor's
Linux IDE (debug build of `f503cc38`, a public v3 anisette server) passed
anisette provisioning and the password step (SRP), then failed at the second
factor. Six items: the device prompt, the text message, the 503 after the
code, the sheet's size, raw error text and the −29003 hint. Clean room:
Ycode's code, `specs/`, `docs/`, and xtool (MIT) — its source at a6373094
(the B7-APPLEID clone), and its public issues and pull requests, read with
`gh` for the protocol facts they quote. No request went to Apple or to any
anisette server; every test runs against the fakes.

## What the comparison found

Ycode's requests were already xtool's, field by field, for the trusted-device
request, `PUT /auth/verify/phone`, the code checks, the second password
exchange and `apptokens` (method, URL, body, `Accept`, `Content-Type`, the
akd `User-Agent` from the anisette server, `X-Apple-Identity-Token`,
`X-Apple-App-Info`, `X-Xcode-Version`, the anisette headers, one connection
per request). xtool's history since then (all public, MIT):

| xtool | What it says |
|---|---|
| #378, #380 (1.23.0) | Apple refuses two-factor steps (−80046, after the code; then "the code doesn't even send") for anisette data from Android-derived servers; xtool moved to a server running macOS anisette |
| #404, #406 (1.24.0) | GSA's edge answers 503 (an nginx page "Apple", in 0.2 s, before the account is looked at) to client identification it doesn't like; the cause then was a User-Agent that didn't match the anisette server's client info |
| #510 (open, 2026-12-12) | the same 503 with 1.24.0, cause unknown |
| #345, #349 | `…/verify/phone/put?mode=sms` answered 403 with an `xmlui` alert "Could not connect to iCloud"; a code generated on a device still works |
| #405 (live-tested request sequence) | `GET /auth` (JSON) lists `trustedPhoneNumbers`; `PUT /auth/verify/phone` (a trailing slash is a 405); `POST …/securitycode` |
| #424 | a text to an ID that isn't the account's is a 412 whose answer lists the account's numbers |
| #407, #283 | the device prompt never shows with Advanced Data Protection on (turning it off helped); no error is printed |

So part of what the owner saw is on Apple's and the anisette server's side,
and Ycode can't fix that. What Ycode did wrong made it impossible to tell, and
sometimes made it worse.

## Per item: cause and fix

1. **No device prompt.**
   - Causes in Ycode:
     - Ycode asked the devices only when the decrypted answer's `url` was
       exactly `trustedDeviceSecondaryAuth`. With no `url`, or a URL, or any
       other name, it showed "Enter the code sent to your other devices"
       without asking Apple to send one.
     - A 403 from the trusted-device request was ignored, and so was a
       `Status` error in a 200: the sheet said the code was sent either way.
   - Fixes (`AppleIDSignIn.start`, `requestTrustedDevice`): every 409 that
     isn't `secondaryAuth` or `repair` sends the trusted-device request, at
     once. A refusal shows on the code step, with Apple's reason: "Apple
     didn't send a code to your other devices (Apple answered 403: …). Get a
     verification code on a device signed in to this Apple Account (in
     Settings, under Sign-In & Security), or send one by text message."
   - The sign-in log names the mode Apple gave and the request's status.
   - Possible causes outside Ycode (the log will tell): Advanced Data
     Protection, or an Android-derived anisette server.
2. **Text message 403.**
   - Causes in Ycode:
     - It texted phone ID 1 without asking which numbers the account has.
     - It discarded Apple's answer (the `xmlui` alert with the reason).
     - It ended the whole sign-in, so the owner had to start again.
   - Fixes (`requestText`):
     - `GET https://gsa.apple.com/auth` (JSON) first, and the first listed
       ID (text-message numbers first).
     - The `PUT` with that ID. A 412 is asked once more with the ID its
       answer lists. The code check uses the same ID.
     - A refusal keeps the code step open (a code from a device still works)
       with "Apple didn't send a text message (Apple answered 403: <Apple's
       reason>)."
3. **"Verifying" for about a minute, then 503.**
   - What Ycode did after the code: `GET validate`, then `init`, `complete`
     and `apptokens`, each with fresh anisette data. No retry, no loop. Each
     request had the default 60-second limit.
   - Two things made it slow:
     - Every request read the anisette provisioning state from the sealed
       secret store two or three times. On Linux each read runs
       `secret-tool` (Secret Service) to get the store key: about 12 process
       launches and D-Bus round trips for the four requests after the code.
     - The one-time password was fetched before the lookup and the state
       reads, so it aged before the request went out.
   - The 503 itself came from Apple's edge (the error names
     `/grandslam/GsService2`, so the code check had passed).
   - Fixes:
     - `RemoteAnisetteProvider` reads the state once and keeps it in memory.
     - Operations resolve the URL first and fetch anisette data last.
     - GrandSlam and `get_headers` requests have a 30-second limit.
     - After the code, one try each: a failure returns to the sign-in with a
       short message ("Apple's server answered 503 (busy or refused). Try
       again later.").
     - The log times every request, so the next try shows where the time
       goes and which operation got the 503.
4. **The sheet hides Cancel and Sign In.**
   - Cause: the Linux sheet had a fixed height (560). OpenViews gives a
     desktop sheet at most the window less 40 points. When the window can't
     grow (a small or scaled display), the bottom of the content, with the
     buttons, fell outside the window. Reproduced on a headless 1100 × 560
     display (`base/s560-signin-filled.png` in the scratch folder).
   - Fix (`AppleIDSignInSheet.swift`): the content scrolls, and Cancel and
     the primary button sit below it. The height is the stage's own (ideal)
     and shrinks to the window (minimum 160).
   - macOS already sized the panel to its content. A new test checks every
     stage with the longest texts.
5. **Raw error text.**
   - Cause: the sheet showed `"\(error)"`: an `NSURLErrorDomain … UserInfo=…`
     dump, or "https://gsa.apple.com/… answered 503."
   - Fix: `AppleIDErrorText.message(for:)` (`AppleIDAnswers.swift`).
     - URL errors by code, with the host: "Can't find the server
       ani-example.io. Check the address.", "Can't connect to …", "… didn't
       answer in time. Try again.", "Can't make a secure connection to …".
     - Linux's libcurl messages, mapped the same way.
     - Apple's HTTP statuses: 503, other 5xx, 429, 4xx.
     - The anisette server's statuses.
     - Never an error dump.
   - The full error (URL, status) goes to the sign-in log.
6. **The −29003 hint.** A provisioning refusal with −29003 adds "Apple
   refused the anisette server's device data. Try a different anisette
   server." The local-server pre-fill is unchanged. −80046 adds a similar line
   ("may be refusing").

## The sign-in log (new)

`AppleIDLog` writes to standard error. It is off in test processes unless
`YCODE_APPLEID_LOG=1`; `YCODE_APPLEID_LOG=0` turns it off. It has one line
per request (method, host and path, the GrandSlam operation, status, Apple's
`ec`, a refusal's reason, milliseconds), the second-factor mode, and each
failure's full text. It never shows header values, bodies, the password,
codes, tokens or anisette values: a test checks for the password, the code,
the IDMS token, the identity token, the one-time password, the machine ID,
the device ID and the cookie.

## Files

| File | What |
|---|---|
| `ycode/Sources/YcodeAppleID/AppleIDSignIn.swift` | second-factor mode, device request and its refusal, numbers list, 412, one try after the code |
| `ycode/Sources/YcodeAppleID/AppleIDAnswers.swift` (new) | reading Apple's answers, short messages, the log, the logging transport |
| `ycode/Sources/YcodeAppleID/GrandSlam.swift` | `notAccepted`, 30 s limit, anisette data last |
| `ycode/Sources/YcodeAppleID/Anisette.swift` | state read once, `get_headers` limit, device info before the one-time password |
| `ycode/Sources/YcodeAppleID/AppleIDAccounts.swift` | requests through the logging transport |
| `ycode/Sources/YcodeAppleID/AppleIDSignInModel.swift` | the not-sent prompt, short messages, a refused text keeps the code step |
| `ycode/Sources/ycode-ide/AppleIDSignInSheet.swift` | scrolling content, buttons fixed, flexible height |
| `ycode/Sources/ycode-ide/ShellDriver+B7AppleID.swift` | walk: buttons inside the window, the −29003 problem, the not-sent step |
| `ycode/Tests/YcodeAppleIDTests/AppleIDSecondFactorTests.swift` (new), `Fakes.swift`, `AppleIDTests.swift` | the tests below |
| `ycode/Tests/YcodeUITests/AppleIDSheetTests.swift` | `sheetFitsItsContent` |
| `specs/ide/apple-account.md`, `docs/APPLE-ACCOUNT-LINUX.md` | §2, §3.4, Evidence; "If the code doesn't arrive", "The sign-in log" |

No hooks in shared files.

## Results (2026-12-15)

- Mac: `swift build --build-tests` complete. Focused `swift test --skip-build
  --filter 'YcodeAppleIDTests|AppleIDSheetTests|AccountsPageTests'`: 87 tests
  in 21 suites, 4 in 1 suite (`shots` skipped without an output folder), and
  6 in 1 suite. All passed. The new sheet test `sheetFitsItsContent` passed on
  the unchanged macOS sheet. The macOS UI source did not change, so the full
  `YcodeUITests` suite was not run.
- Fixes reverted, to check that the tests catch the old behaviour: the old
  device request (unknown mode sends nothing, 403 counts as sent), no number
  list, the state read on every request. 8 issues in 5 tests:
  `anySecondFactorAsksTheDevices` (nil and unknown name),
  `refusedDeviceCodeIsSaid`, `textMessageListsTheNumbersFirst`,
  `a412IsFollowedOnce`, `readOncePerSignIn`. The fixes were then restored.
- Thor (Linux arm64): `swift build --build-tests -j 4` complete. Focused
  `swift test --skip-build --filter
  'YcodeAppleIDTests|YcodeProvisioningTests|AccountsPageTests'`: 90 tests in
  22 suites, 6 in 1 suite, and 16 XCTest. All passed. Linux found one build
  error that macOS did not: `URLError.Code(rawValue:)` is failable there.
- Walk (`YCODE_IDE_B7APPLEID`, headless, 1800 × 1190 and 1100 × 560):
  `appleid: ok` at both sizes, in Light and Dark. The new checks are "Cancel
  and Sign In are inside the window", "the -29003 problem names a different
  server", "Cancel and Sign In stay inside the window with a problem shown",
  "a refused device code is said, with the text-message choice" and "Cancel
  and Continue are inside the window". At 1100 × 560, Cancel and Sign In
  are now visible; before the fix they were below the window's edge.
- Lint: `ycode/scripts/lint.sh` on the touched files: 0 violations.

## What the next live try should show

Start the IDE from a terminal. The log lines below are on standard error;
times and statuses are examples.

1. Sign In with the server: provisioning happens on the first use only.
   ```
   ycode appleid: GET <server>/v3/client_info → 200 in … ms         (once per run)
   ycode appleid: GET gsa.apple.com/grandslam/GsService2/lookup → 200 in … ms
   ycode appleid: POST <server>/v3/get_headers → 200 in … ms        (before every request to Apple)
   ycode appleid: POST gsa.apple.com/grandslam/GsService2 (init) → 200 in … ms
   ycode appleid: POST gsa.apple.com/grandslam/GsService2 (complete) → 200 in … ms
   ycode appleid: second factor required (409, url <what Apple named>, mode trustedDevice)
   ycode appleid: GET gsa.apple.com/auth/verify/trusteddevice → <status> in … ms
   ```
   - On a 2xx, the sheet says the code was sent to your other devices. If
     still no device shows a code, the cause is Apple's side: check
     Advanced Data Protection, or try another anisette server.
   - On a 403 or a Status error, the sheet says "Apple didn't send a code to
     your other devices (<reason>)…", and the log line has Apple's reason.
     You can still use a code from Settings on a device.
   - If provisioning is refused with −29003, the problem has the second line
     "Apple refused the anisette server's device data. Try a different
     anisette server."
2. Send Code by Text Message:
   ```
   ycode appleid: GET gsa.apple.com/auth → 200/201 in … ms
   ycode appleid: PUT gsa.apple.com/auth/verify/phone → 200 in … ms     (or 412, then a second PUT)
   ```
   - On a refusal, the sheet stays on the code step with "Apple didn't send a
     text message (Apple answered 403: <reason>)."
3. Continue with the code:
   ```
   ycode appleid: GET gsa.apple.com/grandslam/GsService2/validate → 200 in … ms   (or POST …/auth/verify/phone/securitycode)
   ycode appleid: code accepted; signing in again
   ycode appleid: POST gsa.apple.com/grandslam/GsService2 (init) → … in … ms
   ycode appleid: POST gsa.apple.com/grandslam/GsService2 (complete) → … in … ms
   ycode appleid: POST gsa.apple.com/grandslam/GsService2 (apptokens) → … in … ms
   ```
   - Each step takes seconds, not a minute; the limit is 30 s per request.
   - A 503 at any step is one line with its operation, and the sheet says
     "Apple's server answered 503 (busy or refused). Try again later."
     There is no retry.
   - If the 503 comes on `init` after the code, the anisette server's client
     identification is the likely cause (xtool #404, #510): try another
     server.

## Candidates

- Show the masked phone number (from `GET /auth`) on the text-message link.
- A `ycode appleid signin` command-line check that prints the same log
  lines, for live tries without the IDE.
- A Settings choice of anisette server presets, including a Mac-backed one,
  if the owner accepts the third-party trust question.

## Live retry 1 (owner, build 5b20ebd1, the public server ani.sidestore.io)

What the log showed:
- Provisioning and the password step worked. Apple then asked for a text
  message (`url secondaryAuth`).
- `GET /auth` and `PUT /auth/verify/phone` were both refused with 403.
- `trusteddevice` answered 200, but no device showed a prompt.
- A code generated on the iPhone passed `validate` (200).
- The password exchange after the code still answered 409, so the sign-in
  failed with "Two-factor authentication could not be completed."
- A later try got 503 on `complete`.

### Causes

- **The anisette server.**
  - xtool's maintainer, in issue #378 (answering the −80046 reports): Apple
    now blocks the GrandSlam two-factor steps for clients whose anisette
    data comes from Android's libraries. xtool 1.23.0 (pull request #380)
    moved to a server that runs macOS anisette, and reporters confirmed it
    fixed the error.
  - The maintainer also called this a better fix for #345: the text
    message refused with 403, and the trusted-device request accepted with
    no prompt.
  - iloader (MIT), whose change xtool cites, lists `ani.sidestore.io` under
    "Old android servers". Its current list has only servers running macOS
    anisette (`new.ani.sidestore.io` is SideStore's).
  - The owner's log matches this pattern: the device and text requests were
    refused or ignored, and the code check passed but Apple still asked for
    the second factor.
- **Not Ycode's headers.** The two-factor requests were checked against
  xtool's source at a6373094 (`GrandSlamTwoFactorRequest.configure`,
  `GrandSlamClient.send`, `AnisetteData.dictionary`, `DeviceInfo`):
  - Ycode sends exactly the same 15 headers with the same values and
    formats: identity token = base64("adsid:GsIdmsToken"), `Accept:
    application/x-buddyml`, `Content-Type: application/x-plist`, the akd
    User-Agent, `X-Apple-App-Info: com.apple.gs.xcode.auth`, `X-Xcode-Version:
    26.5 (17F42)`, client info, device ID, locale, time zone, client time,
    routing info, machine ID, local user ID and the one-time password.
  - The JSON requests swap in `application/json`; `validate` adds
    `security-code`.
  - The device ID is the local user UUID and the local user ID is its
    SHA-256, both from one saved record, as in xtool.
  - The second sign-in after the code is xtool's too: init, then complete,
    and a 409 at that point is a failure (`failedSecondaryAuth`).
  - Libcurl adds no other headers (`Expect` is sent empty).
  - The one request xtool doesn't make is `GET /auth`, taken from xtool's
    live-tested pull request #405.
  - A test now holds the exact header set for every /auth-family request
    and `validate`.
- **The 503.** This is Apple's edge refusal, as in xtool #404 and #510.
  Repeated tries within minutes may be rate-limited.

### Fixes

- After an accepted code, a second 409 is now its own error: "Apple
  accepted the code, then asked for two-factor authentication again." plus
  the line "Apple may be refusing the anisette server's device data for
  two-factor steps (servers built on Android's libraries are refused). Try
  a server that runs macOS anisette."
- A refused text message (403) adds the same line.
- The log gives more detail:
  - Every answer from Apple that is a property list shows its `Status`:
    `ec`, `au` and `em`.
  - An answer that is not a property list shows its type and size, so an
    unreadable 200 is visible.
  - Each password exchange logs its decrypted `status-code` and `url`
    ("password exchange 1: …", "password exchange 2: …").
  - The device identity is compared by SHA-256 digests held in memory. The
    log says yes or no (same or changed) per value and never shows a value
    or a digest: init against complete in each exchange, and the second
    exchange against the first, for the device ID, local user, machine ID,
    routing info, client info and user agent.
- The final line is the short message:
  `sign-in failed: Apple's server answered 503 (busy or refused). Try again
  later.` The failed request's own line, just above it, has its host,
  path and status. The text-message failure line is short too.
- The coordinator later said the 502 in the report was a typo (the sheet
  said 503), so no change was needed there.

### A test flake found on the way

- `AnisetteWebSocketSessionTests.overTheTestsOwnSocket` sent on raw test
  sockets without SIGPIPE protection. When the Mac was busy, the fake
  server gave up after 5–10 s and closed. The client's next send then
  raised SIGPIPE, which killed the whole `YcodeAppleIDTests` process
  ("exited with unexpected signal code 13"). Another agent's full UI suite
  was running at the same time; the suites around this one run SRP
  sign-ins in parallel.
- Fix: the test sockets use `MSG_NOSIGNAL` (Linux) or `SO_NOSIGPIPE`
  (Darwin), and the fake server's waits are 60 s.
- Production is not affected: the WebSocket goes through libcurl, which
  guards against SIGPIPE itself.

### Tests (retry-1 fixes)

- Mac: focused `swift test --skip-build --filter
  'YcodeAppleIDTests|AppleIDSheetTests|AccountsPageTests'`, run 3 times in a
  row. Each run passed: 91 tests in 21 suites, 4 in 1 suite and 6 in 1
  suite.
- Thor: `swift build --build-tests -j 4` complete. Focused `swift test
  --skip-build --filter
  'YcodeAppleIDTests|YcodeProvisioningTests|AccountsPageTests'`: 94 tests in
  22 suites, 6 in 1 suite and 16 XCTest. All passed.
- Lint: 0 violations on the touched files.

### What the next log should show (with a server that runs macOS anisette)

```
ycode appleid: GET <server>/v3/client_info → 200 in … ms
ycode appleid: GET gsa.apple.com/grandslam/GsService2/lookup → 200 in … ms
ycode appleid: POST <server>/v3/get_headers → 200 in … ms
ycode appleid: POST gsa.apple.com/grandslam/GsService2 (init) → 200, Status ec 0 in … ms
ycode appleid: POST gsa.apple.com/grandslam/GsService2 (complete) → 200, Status ec 0, au trustedDeviceSecondaryAuth in … ms
ycode appleid: password exchange 1: status-code 409, url trustedDeviceSecondaryAuth
ycode appleid: device identity: init and complete the same: yes
ycode appleid: second factor required (409, url trustedDeviceSecondaryAuth, mode trustedDevice)
ycode appleid: GET gsa.apple.com/auth/verify/trusteddevice → 200, … in … ms
ycode appleid: GET gsa.apple.com/grandslam/GsService2/validate → 200, Status ec 0 in … ms
ycode appleid: code accepted; signing in again
ycode appleid: POST gsa.apple.com/grandslam/GsService2 (init) → 200, Status ec 0 in … ms
ycode appleid: POST gsa.apple.com/grandslam/GsService2 (complete) → 200, Status ec 0 in … ms
ycode appleid: password exchange 2: status-code 200, url none
ycode appleid: device identity against the first exchange: device ID same, local user same, machine ID same, routing info same, client info same, user agent same; init and complete the same: yes
ycode appleid: POST gsa.apple.com/grandslam/GsService2 (apptokens) → 200, Status ec 0 in … ms
```

- **Same server again:** expect the same failure. The log will then show
  what Apple said: `au` and `em` on the second `complete`, `password
  exchange 2: status-code 409, …`, and the device-identity line.
- **Any "changed" in the identity line:** that is a Ycode defect; report it.
- **A `validate` 200 with `answer text/html, N bytes`:** Apple did not
  accept the code. Report that line.

### Owner decisions

- Suggest a server that runs macOS anisette in the sheet, in place of or
  next to the local `http://127.0.0.1:6969` prefill (xtool's default:
  `mac-ani.jkcoxson.com`; iloader's list). Ycode ships no default server
  today.
- Warn when the address is one iloader lists as an old Android server.
  This would need a host list in Ycode.

## Owner decisions of 2026-12-15 (B7-F15-APPLEID2)

The owner chose three changes after live retry 1. A second clean agent
finished them, starting from the first agent's uncommitted work (kept, with
the changes below). Sources read: Ycode's code, `specs/`, `docs/`, and the
public GitHub pages of xtool (MIT) and iloader (MIT), read with `gh`. No
request went to Apple or to any anisette server, `mac-ani.jkcoxson.com`
included; every test uses the fakes.

### 1. The default entry

- The Server field starts with `https://mac-ani.jkcoxson.com`
  (`AnisetteServers.recommended`), on both IDEs, when no server was saved
  by an earlier sign-in. A saved server is shown instead.
- The acknowledgement starts unticked, and Sign In is refused until it is
  ticked ("…third party…" reason), so nothing is sent before that.
- The third-party disclosure is unchanged.
- Why this server: it runs macOS anisette, it is xtool's default
  (`OmnisetteADIProvider.swift`, since xtool 1.23.0 / pull request #380),
  and it is first in iloader's current list.
- The local Docker server stays in `docs/APPLE-ACCOUNT-LINUX.md` as an
  option (type `http://127.0.0.1:6969`). The automatic local fill of
  `AnisetteLocalServer` only fills an empty field, so it no longer happens
  by default; its code and tests stay (the tests empty the field first).

### 2. The suggestion in the sheet

After a failure that points to an Android-based server, the problem ends
with "Try mac-ani.jkcoxson.com, a macOS-based anisette server." and a link
button **Use mac-ani.jkcoxson.com** sits under it
(`AppleIDSignInModel.suggestsRecommendedServer`,
`useRecommendedServer()`). The button ends the sign-in, fills the field,
unticks the acknowledgement (another third party), clears the password and
the code, and shows Credentials without a problem.

| Failure | Detected by | Stage after |
|---|---|---|
| −29003 at provisioning | `AnisetteError` text has −29003 | Credentials |
| 403 on `GET /auth` or `PUT /auth/verify/phone`, the text not sent (Send Code by Text Message) | `AppleIDSignIn.textRefused` | Code (a device code still works) |
| the same right after Sign In, when Apple asked for a text message (the devices are asked instead) | `textRefused` after `start()` | Code, with "Apple refused to send a text message (403)." and the two-factor line |
| a second 409 after an accepted code | `GrandSlamError.stillNeedsSecondFactor` | Credentials |
| −80046 | `GrandSlamError.refused(-80046)` | Credentials |

- Not shown when the field already holds `mac-ani.jkcoxson.com`, nor after
  other failures (503, a wrong code, a text refused with another status).
- −80046 is Ycode's addition to the owner's three: it is the error of
  xtool #378, the issue whose fix was the move to a macOS server. Drop the
  one `case` in `AppleIDErrorText.pointsToAnisetteServer` if the owner
  wants only the three.
- Changes to the first agent's work: a 403 on `GET /auth` now counts as
  well as one on the `PUT` (the owner's try 4 had both); the flag is set
  only when no text was sent; the suggestion after Send Code by Text
  Message reads the sign-in's flag instead of matching the message text.

### 3. The warning on known hosts

- `AnisetteServers.androidHosts`: the eight hosts iloader lists under "Old
  android servers" (`src/pages/Settings.tsx` at 0464ab04, 2026-12-03, read
  2026-12-15): `ani.sidestore.io`, `ani.stikstore.app`,
  `ani.sidestore.app`, `ani.sidestore.zip`, `ani.846969.xyz`,
  `ani.neoarz.xyz`, `ani.xu30.top`, `anisette.wedotstud.io`. Cited in the
  spec's Evidence section.
- The typed address's host is compared case-insensitively, with or
  without a scheme, port, path or trailing dot. Subdomains are other hosts
  (`new.ani.sidestore.io`, SideStore's current server, is not warned
  about).
- Under the Server field: a yellow triangle and "Two-factor authentication
  may fail with this server: it computes the device data with Android's
  libraries, which Apple refuses for two-factor steps. A macOS-based
  server such as mac-ani.jkcoxson.com is suggested." It follows typing
  (macOS: the row shows or hides without rebuilding the fields, so the
  caret stays). Sign In stays available.

### Files

| File | What |
|---|---|
| `ycode/Sources/YcodeAppleID/AnisetteServers.swift` (new) | the default server, the host list, host parsing |
| `ycode/Sources/YcodeAppleID/AppleIDSignInModel.swift` | default text, `serverWarning`, the suggestion and `useRecommendedServer()` |
| `ycode/Sources/YcodeAppleID/AppleIDSignIn.swift` | `textRefused` (either text request answered 403, no text sent) |
| `ycode/Sources/YcodeAppleID/AppleIDAnswers.swift` | `pointsToAnisetteServer` |
| `ycode/Sources/YcodeUI/App/AppleIDAccountSheets.swift` | macOS: warning row, Use button |
| `ycode/Sources/ycode-ide/AppleIDSignInSheet.swift` | Linux: warning row, Use button, heights |
| `ycode/Sources/ycode-ide/ShellDriver+B7AppleID.swift` | walk: default, warning picture, suggestion and its click |
| `ycode/Tests/YcodeAppleIDTests/AppleIDSecondFactorTests.swift`, `Fakes.swift`, `AnisetteCheckTests.swift` | `AnisetteServerChoiceTests`; a provisioning refusal in the fake |
| `ycode/Tests/YcodeUITests/AppleIDSheetTests.swift` | `serverDefaultWarningAndSuggestion` |
| `specs/ide/apple-account.md` | §2, §4, new §4.1, Evidence |
| `docs/APPLE-ACCOUNT-LINUX.md` | "Choose a server", sign-in steps, troubleshooting |

No hooks in shared files.

### Tests (2026-12-15)

New or changed tests:
- `AnisetteServerChoiceTests` (YcodeAppleIDTests, 9 tests):
  - `theFieldStartsWithTheMacOSServerUnticked`
  - `aKnownAndroidServerIsWarnedAboutNotBlocked` (listed hosts in several
    spellings warn; `mac-ani…`, `new.ani.sidestore.io`, loopback, empty
    and `sidestore.io` don't)
  - `afterASecond409`, `afterARefusedTextMessage`,
    `afterARefusedAutomaticTextMessage`, `after29003` (through the whole
    sign-in, with the fake refusing `finishMachineProvisioning`),
    `afterMinus80046`, `afterARefusedNumbersList`: each checks the
    suggestion line, the button state and the fill
  - `notSuggestedOtherwise`
- `AppleIDSheetTests.serverDefaultWarningAndSuggestion` (macOS offscreen):
  the default text, the warning row live while typing, the Use button
  inside the panel and its fill.
- Updated to the new default: `AppleIDSheetTests.sheetStages`,
  `AppleIDSignInModelTests.chooserAndChecks`,
  `AppleIDSignInModelF15Tests.refusedTextStaysOnTheCode`, and the
  local-server tests in `AnisetteCheckTests` (they empty the field first).
- Linux walk (`YCODE_IDE_B7APPLEID`): the default server with its tick
  off, no warning for it, a typed `https://ani.sidestore.io` warned about
  (`-signin-warning.png`), the −29003 problem naming the macOS server,
  the Use button inside the window, and its click filling the field.

Results:
- Mac: `swift build --build-tests` complete. `swift test --skip-build
  --filter 'YcodeAppleIDTests|AppleIDSheetTests|AccountsPageTests'`, three
  runs in a row, each passed: 100 tests in 22 suites, 5 tests in 1 suite
  and 6 tests in 1 suite.
- Thor (Linux arm64): `swift build --build-tests -j 4` complete.
  `swift test --skip-build --filter
  'YcodeAppleIDTests|YcodeProvisioningTests|AccountsPageTests'`: 103 tests
  in 23 suites, 6 tests in 1 suite and 16 XCTest tests passed.
- Linux walk, headless Weston at 1800 × 1190 and 1100 × 560, Light and
  Dark: `appleid: ok` at both sizes, 52 checks each.
- Lint: 0 violations in the 11 touched Swift files.

### Expected result before the 17:07 live try

With the default server (tick the acknowledgement after reading it):
- No warning under the field.
- The log as in "What the next log should show" above, with
  `<server>` = `mac-ani.jkcoxson.com`: `password exchange 1: status-code
  409`, a device prompt or a text, `validate → 200, Status ec 0`,
  `password exchange 2: status-code 200`, every identity value `same`,
  `apptokens → 200`, then the teams.
- The first use of a new server provisions it again (the old server's
  provisioning is forgotten): `startMachineProvisioning`,
  `/v3/provisioning_session`, `finishMachineProvisioning` before `init`.
- If it still fails with this server, no suggestion appears (the field
  already holds it); the log records `au`, `em` and identity consistency.

### Observed 2026-12-15 live result and follow-up

The owner authorized one live Ycode attempt with the public mac-ani server.
Its provisioning passed. The first password exchange returned 409 for 2FA.
The trusted-phone lookup and automatic text request returned 403. Ycode's
trusted-device request returned HTTP 200, but the owner reported no iOS or
macOS notification and obtained a code manually from iPhone Apple Account
settings. Ycode's code validation returned HTTP 200; the next password
exchange again returned 409 for 2FA. All logged device-identity fields
remained stable. No app token, team, ASC or signing step was reached. The
log therefore narrows the failure, but it does not establish Apple's reason
for the second challenge.

The public server advertised an old macOS 10.12.6 client profile. A
[separate iloader report](https://github.com/nab138/iloader/issues/1304)
describes successful 2FA after pairing a current macOS client profile with
fresh provisioning state. That is a lead, not a result for this account.
An isolated Thor macOS ADI server with a current client profile and matching
user agent has passed Ycode's seven credential-free provisioning stages;
its account 2FA result is unknown.

The spec, sign-in text and Linux guide now state these limits. The code
prompt does not claim a trusted-device notification appeared based only on
HTTP 200. A new sign-in sheet starts with the server acknowledgement
unticked, and editing the server address clears it. An automatic text 403 is
shown even when the public mac-ani server is already selected; the UI offers
the one-click server switch only for a different selected server.

### Live result of 2026-12-15 18:33: sign-in completed

With a self-run anisette-server-rs (`--backend macos`, client info
`<MacBookPro18,3> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`,
user agent `akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0`, a new volume) on
the Thor's loopback, the owner signed in from the Linux IDE. The sanitized
sign-in log shows: fresh provisioning (start and finish 200, ec 0); the
first password exchange 409 for the trusted device; trusted-device request
and code validation 200; the second password exchange **200** with no
`secondaryAuth`; the device identity unchanged across the exchanges;
`apptokens` 200, ec 0; `listTeams.action` 200. The account appears in
Settings ▸ Accounts. Not yet run live: certificates, devices, App IDs and
profiles through the account (automatic signing).

The Linux guide now recommends this setup ("Run a macOS-backed server in
Docker"). The Swift side of commit `bc1c49b7` (the neutral two-factor hint,
the code prompt, the acknowledgement reset, the suggestion only for another
server) was written in a session that had also read the dirty `adid`
analysis, so it was not merged; a clean agent implements the same spec
changes (B7-F15-APPLEID3).


## B7-F15-APPLEID3 (clean implementation of the 311e994f spec changes)

Written from `specs/ide/apple-account.md` only (clean room; commit
`bc1c49b7` was not read).

- §2 code prompt: trusted-device and already-sent deliveries now read
  "Enter the verification code from a device signed in to this Apple
  Account." (no claim that a code was sent). The text-message and
  not-sent prompts are unchanged.
- §2 hint: `AppleIDErrorText.twoFactorRefusedHint` is the spec's line
  "The anisette device profile or saved state may be incompatible. A
  freshly provisioned server with a current macOS client profile may
  help." (after a second 409 and after a text message refused with 403).
- §2 automatic text refused with 403 right after Sign In: the note and the
  hint show with any server, also when mac-ani.jkcoxson.com is selected;
  the "Use mac-ani.jkcoxson.com" suggestion only for a different server.
- §4 acknowledgement: a new sign-in model starts unticked even for an
  acknowledged saved server; changing `serverAddress` clears it (the macOS
  sheet's checkbox follows when the field is edited).
- §4.1 the Android-host warning uses the new wording; doc comments no
  longer state that Apple refuses Android data as a fact.
- Tests: `FakeNetwork.anisetteHost` lets a test stand the fake anisette
  server in for the suggested host (still no network). New tests:
  `aNewSheetStartsUntickedForASavedServer`,
  `editingTheServerClearsTheAcknowledgement`,
  `aRefusedAutomaticTextWithTheSuggestedServerSelected`; exact-text checks
  for the code prompts, the second-409 hint and the warning; the macOS
  sheet test checks the checkbox unticks on edit.

Results (Mac, `--filter 'YcodeAppleIDTests|AppleIDSheetTests|AccountsPageTests'`):
YcodeAppleIDTests 103 tests in 22 suites passed; AppleIDSheetTests 5 tests
passed; AccountsPageTests 6 tests passed. SwiftLint clean on the touched
files.

Not changed: the spec's §2 stage table still quotes "Enter the
verification code sent to your other devices."; the rule text below it
takes precedence.

- Default Server text (spec a90fa92c, §4): a new sheet with no saved server
  starts with `http://127.0.0.1:6971` (`AnisetteServers.defaultAddress`,
  the self-run macOS-backed server), unticked; mac-ani stays the one-click
  suggestion (`AnisetteServers.recommended`). The 6969 auto-fill is
  unchanged and still applies only to an empty field. New tests
  `aFreshSheetStartsWithTheLocalServerUnticked` and
  `aSecond409WithTheLocalDefaultSuggestsMacAni`. Results: YcodeAppleIDTests
  104 tests in 22 suites passed; AppleIDSheetTests 5 passed;
  AccountsPageTests 6 passed.
- Command line uses Apple Accounts (parity with xcodebuild): `ycode
  provision` and `ycodebuild` now call `AppleIDAccounts.registerProvisioning()`
  at start-up, as both IDEs do, so `ProvisioningAccounts` (and
  `-allowProvisioningUpdates`) see signed-in Apple Accounts, not only API
  keys. `ycodebuild-cli` gains the `YcodeAppleID` dependency;
  `registerProvisioning` takes an optional team cache for tests. New test
  `registrationAddsStoredAppleAccounts`. Results: YcodeAppleIDTests 105
  tests in 22 suites passed; AppleIDSheetTests 5 passed; AccountsPageTests
  6 passed.
- Empty teams after the live Linux sign-in: the log line "answer
  text/x-xml-plist, 1207 bytes" is printed only when the answer does not
  parse as a property list, so `teams()` most likely threw `badAnswer`,
  and the sheet swallowed it, keeping the account with no teams. Now the
  failure is logged ("teams not read: …"). An unreadable answer logs its
  format (XML, binary plist, gzip, JSON, HTML), size and the parser's
  message. A readable one logs the root's key names and types, each entry
  (kept or dropped) with its key types, a known status word and whether it
  has an Apple Developer Program membership, and the counts. Values are
  never logged. Entries are kept whenever they have a team ID (a number is
  accepted, a missing name becomes the ID), with their status. Entries but
  none readable is `badAnswer`. New command `ycode appleid teams [--account
  <apple id>]` reads the teams again with the stored token and saved
  server and saves them. Tests: `AppleIDTeamsTests` (3). Results:
  YcodeAppleIDTests 108 tests in 23 suites passed; AppleIDSheetTests 5
  passed; AccountsPageTests 6 passed.
- gzip answers on Linux: the live `ycode appleid teams` on the Thor logged
  "listTeams answer is not a property list: gzip, 1206 bytes". Apple's
  developer services send `Content-Encoding: gzip`, and the libcurl path
  (`AppleHostsTLS`, every https request to `*.apple.com` on Linux:
  GrandSlam, QH65B2, /v1) never asked libcurl to decode. It now sets
  `CURLOPT_ACCEPT_ENCODING` to "" (libcurl offers its encodings and decodes,
  as URLSession does on macOS). An answer still gzip-compressed under that
  header is an error, not data. No code set `Accept-Encoding` by hand.
  Tests: `decodesAGzipAnswer` (Linux: a local `openssl s_server -HTTP`
  answering a gzip body with `Content-Encoding: gzip`) and
  `aGzipBodyLeftEncodedIsNoticed`. Mac: YcodeAppleIDTests 109 tests in 23
  suites passed; AppleIDSheetTests 5; AccountsPageTests 6. Linux (swift:6.4
  container, arm64, offline): YcodeAppleIDTests 113 tests in 24 suites
  passed; `decodesAGzipAnswer` fails without the option.
