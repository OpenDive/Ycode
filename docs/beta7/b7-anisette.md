# B7-ANISETTE: checking an anisette server, and a local one in the sign-in sheet

Scope: Apple Account sign-in (B7-APPLEID, [b7-appleid.md](b7-appleid.md))
needs a v3 anisette server that the user runs. This workstream adds a command
that checks such a server, a suggestion in the sign-in sheet when one runs on
this computer, and the guide [APPLE-ACCOUNT-LINUX.md](../APPLE-ACCOUNT-LINUX.md).
Clean room: Ycode's own code, the anisette-v3-server README (public), nothing
else. No Apple library is downloaded or bundled; tests use the fakes only.

## What is in the branch

| Piece | Files |
|---|---|
| The check and `ycode appleid` | `ycode/Sources/YcodeAppleID/AnisetteCheck.swift` (new) |
| The local-server probe and the model's suggestion | `ycode/Sources/YcodeAppleID/AnisetteLocalServer.swift` (new) |
| Stage hook and the server's message on an error result | `ycode/Sources/YcodeAppleID/Anisette.swift` (`provision(_:finished:)`, `receive`) |
| Model hooks | `ycode/Sources/YcodeAppleID/AppleIDSignInModel.swift` (`localServerProbe`, `suggestion`, one line in `chooseKind()`) |
| Linux walk | `ycode/Sources/ycode-ide/ShellDriver+B7AppleID.swift` (the probe faked to "answers"; one more check) |
| Tests | `ycode/Tests/YcodeAppleIDTests/AnisetteCheckTests.swift` (new) |
| Guide | `docs/APPLE-ACCOUNT-LINUX.md` (new), linked from `docs/README.md` and `docs/E2E-LINUX.md` |

Hooks in shared files (one line each): `ycode/Sources/ycode/main.swift` (the
`appleid` case, its usage line, `import YcodeAppleID`); `ycode/Package.swift`
(`"ycode"` added to the `YcodeAppleID` dependants list).

## `ycode appleid anisette-check`

```
ycode appleid anisette-check --server <url> [--json] [--fresh]
```

- Gate: sign-in's own (`AnisetteSetup.serverAllowed`, then
  `AnisetteServerSetting.problem` with the acknowledgement taken as given by
  running the command): `https://`, or `http://` for loopback only. A refused
  address is never contacted.
- Stages (each timed): `client_info`, `lookup`, `start_provisioning`,
  `provisioning_session`, `finish_provisioning`, `provisioning_result`,
  `get_headers`. The WebSocket stages go to the anisette server; `lookup` and
  the two provisioning requests go to Apple through Ycode's transport, exactly
  as sign-in sends them (`RemoteAnisetteProvider.provision`, the same code).
- Prints header names only, never values (tests check the fakes' values never
  appear, in text or JSON).
- Exit: 0 ok; 1 unreachable, not a v3 server, `client_info` error, or refused by
  the gate; 2 provisioning failed (the server's `message`, or Apple's `em` with
  its code); 3 headers failed; 64 usage.
- Provisioning state. Sign-in does **not** tie it to an account: it keeps one
  provisioning per Ycode user, sealed with the secrets
  (`AppleIDAccounts.anisetteState`) and tagged with its server; setting another
  server forgets it. So the check uses that store when Settings ▸ Accounts
  already uses the same server (sign-in then reuses it; a second check skips
  provisioning and says so). Otherwise, or with `--fresh`, it uses throwaway
  memory state and leaves the saved provisioning alone (saving it would be
  wiped by the next sign-in anyway). The second output line says which.

## The sheet's suggestion

`AppleIDSignInModel.chooseKind()` (both IDEs share it) starts
`suggestLocalServer()`: when the sign-in is showing, the server field, Apple
Account and password are all empty, and `GET http://127.0.0.1:6969/v3/client_info`
answers 2xx with a `client_info` within 300 ms, the field gets
`http://127.0.0.1:6969`. The acknowledgement is set off; Sign In answers with
"Confirm that you understand the anisette server is a third party." until the
user ticks it. "Nothing typed" also keeps the
macOS sheet (which redraws its fields from the model on `changed()`) from losing
a typed password or focus, so macOS gets the same suggestion with no change to
its sheet. The probe is nil in test processes (`ProvisioningNetwork.isTestProcess`);
tests and the Linux walk pass their own.

## Apple's root on Linux (fix after the first live check)

The orchestrator's first live run on the Linux machine failed at `lookup`
with "SSL certificate problem: self-signed certificate in certificate
chain". `gsa.apple.com` chains to "Apple Server Authentication CA" and then
to "Apple Root CA". macOS trusts that root, but Linux CA bundles don't
include it. So every Apple Account request from Linux failed, not only the
check.

Fix, Linux only (`AppleHostsTLS.swift`, `CYcodeCurl`):

- **Scope:** `URLSessionAppleIDTransport.send` sends a request to an https
  `apple.com` host (`AppleHostsTLS.applies`) through libcurl with its own CA
  file. Other requests, the anisette server's WebSocket included, keep
  URLSession and the system's trust. Nothing is changed globally.
- **Why libcurl directly:** swift-corelibs-foundation's URLSession has no
  per-session CA setting on Linux. Only the Android build reads
  `URLSessionCertificateAuthorityInfoFile`, and Linux has no server-trust
  delegate. Adding swift-nio-ssl would mean downloading a package.
  `CYcodeCurl` opens the `libcurl.so.4` that FoundationNetworking already links
  with `dlopen`, and calls its easy interface from C. That needs no curl headers
  to build, and C handles the variadic `curl_easy_setopt`. The option numbers
  are libcurl's stable public ABI. Only https is allowed, and peer and host
  verification stay on, as libcurl defaults.
- **CA file:** the first system bundle found (libcurl's list), plus
  Apple Root CA, written to `<Apple Accounts>/Trust/apple-hosts-ca.pem` once
  per process.
- **Certificate:** not in the repository.
  - On first need, `AppleRootTrust` downloads
    `https://www.apple.com/appleca/AppleIncRootCertificate.cer` (the
    "Apple Inc. Root" link on `https://www.apple.com/certificateauthority/`),
    then checks its SHA-256 (`B0B1730E…F024`). A mismatch is refused with a
    message naming both fingerprints and the override.
  - It keeps the DER as `Trust/AppleRootCA.cer`. A kept copy that no longer
    matches is downloaded again.
  - `YCODE_APPLE_ROOT_CA` names a local PEM or DER file, used as given.
- **Fingerprint source:** the certificate authority page gives the download
  link, but in the text read from it, no fingerprint. The constant was
  checked against the "Apple Root CA" in this Mac's system root store
  (`security find-certificate -Z`, a local read). No certificate was
  downloaded during development.
- **Errors** are `AppleTrustError`. The anisette check and the sign-in sheet
  show its text.

Hook: three lines in `AppleIDTransport.swift`. `Package.swift` gets the
`CYcodeCurl` target (with `dl` on Linux) and its entry in `YcodeAppleID`'s
dependencies. `AppleIDAccounts.userDirectory` now holds the folder rule that
`user()` had.

## Ycode's own WebSocket on Linux (fix after the second live check)

The second live check passed `lookup` (662 ms) and `start_provisioning`
(232 ms), then failed at once at `provisioning_session`: "WebSockets not
supported by libcurl". swift-corelibs-foundation's `URLSessionWebSocketTask`
needs a libcurl built with WebSockets; Ubuntu 24.04's libcurl 8.5 isn't, and
many distributions are the same.

Fix, Linux only (`AnisetteWebSocket.swift`, `CYcodeCurl`):

- `URLSessionAppleIDTransport.open` returns Ycode's client on Linux. macOS
  keeps `URLSessionWebSocketTask`. The client is used only for the anisette
  provisioning session.
- **Connection:** libcurl with `CURLOPT_CONNECT_ONLY` = 1 (plain TCP for a
  loopback `ws://`, TCP and TLS for `wss://` with the system's CA bundle; the
  anisette server isn't an Apple host), then `curl_easy_send` and
  `curl_easy_recv` (both looked up with `dlsym`, like the rest), with `poll`
  on `CURLINFO_ACTIVESOCKET` while they would block (30 s limit). ALPN asks
  for HTTP/1.1, because the Upgrade is HTTP/1.1. No proxy for `ws://`.
- **Handshake:** `GET <path> HTTP/1.1` with `Upgrade: websocket`,
  `Connection: Upgrade`, a random 16-byte `Sec-WebSocket-Key` and
  `Sec-WebSocket-Version: 13`. The answer must be 101 with `Upgrade:
  websocket`, `Connection` containing `upgrade`, and `Sec-WebSocket-Accept` =
  base64(SHA-1(key + the RFC 6455 GUID)). Bytes after the headers are kept as
  the first frames.
- **Frames:** client frames are always masked with a fresh 4-byte key; 7-bit,
  16-bit and 64-bit lengths. Received: text and binary, fragmented messages
  (continuation), ping answered with pong, pong ignored, close answered with
  a close (the peer's code) and reported as "The anisette server closed the
  WebSocket (code): reason". Masked server frames, reserved bits, fragmented
  or long control frames, stray continuations and messages over 16 MiB are
  protocol errors. `close()` sends close 1000 unless one was exchanged.
- Each socket call runs on one serial Dispatch queue, so blocking I/O never
  runs on the Swift concurrency pool.

## The provisioning requests against xtool (after the third live check)

The third live check passed `provisioning_session` (15 ms) on Ycode's own
WebSocket, then Apple answered `midFinishProvisioning` with HTTP 401. The two
provisioning requests, compared line by line with xtool's
(`ADIDataProvider.sendRequest`, `provision`, `endProvisioning`;
`GrandSlamLookupManager`; `OmnisetteADIProvider`; `DeviceInfo`; its HTTP
clients):

| Property | xtool | Ycode before | Now |
|---|---|---|---|
| URL | lookup bag `midStartProvisioning` / `midFinishProvisioning` | same | same |
| Method, Content-Type | POST, `text/x-xml-plist` | same | same |
| Body | XML plist `{Header: {}, Request: {}}`, then `{Header: {}, Request: {cpim}}` | same | same |
| `cpim` | the session's `GiveEndProvisioningData` value, base64 text as received | same | same |
| ptm, tk, session id | not sent to Apple (ptm and tk go to the server after finish) | same | same |
| `X-Mme-Device-Id` | `localUserUID.uuidString`; the session's identifier is the same UUID's 16 bytes | same | same (now checked by a test and by `--verbose`) |
| `X-Apple-I-MD-LU` | SHA-256 of that UUID's text, upper-case hex | same | same |
| `X-MMe-Client-Info` | the server's `client_info` | same | same |
| `Accept-Language`, `X-MMe-Country` | `en_US`; the locale's region when there is one | same | same |
| `User-Agent` | none set; xtool's HTTP clients always send their own | **none on Linux** (libcurl sends none) | the akd User-Agent from `client_info`, as on the lookup and GrandSlam's operations |
| `Accept` | the HTTP client's | libcurl's `*/*` | `*/*`, set |
| `Expect: 100-continue` | never | not sent: libcurl 8.5 adds it only to far larger bodies (checked on the Linux test host: a 2000-byte POST goes out with Host, User-Agent (curl's own, from the command line tool), Accept, Content-Type, Content-Length) | suppressed anyway, so no libcurl release can add it |
| `X-Apple-I-Client-Time`, `X-Apple-I-TimeZone`, `X-Apple-Locale`, `X-Apple-I-SRL-NO` | not on provisioning requests | not sent | not sent (as xtool) |
| Start and finish | the same device and client info (one `deviceInfo()`); each on a fresh HTTP client, no cookies | the same; one libcurl handle per request, no cookies | same |

The device and body handling were already xtool's. The one real difference
was in the Linux transport: libcurl the library sends no `User-Agent` unless
told to, so Ycode's provisioning requests went to Apple without one, where
xtool's always carry one. That is fixed. Whether it explains the 401 only the
live check can say: the start request was accepted without it. A refusal's own `Status` (ec, em) is now part of the error, with any
token-like text redacted.

`--verbose` (`AnisetteCheckRecorder` around the transport) lists each request
to Apple: method, host and path, the header names Ycode set, on Linux the
protocol and every header name libcurl put on the wire (`AppleWireTrace`,
from `CURLOPT_DEBUGFUNCTION`'s `CURLINFO_HEADER_OUT` through `CYcodeCurl`;
the body is never traced), the request property list's key names, the HTTP
status, and Apple's `Status`. It ends with two checks made in memory without
printing values: one device, client info and LU on every request; the device
ID is the session's identifier. JSON gets `appleRequests`,
`sameDeviceOnEveryRequest` and `deviceIsSessionIdentifier`.

## "Possible environment mismatch" (after the fourth live check)

Live, with `--verbose`: lookup 200, start 200 (ec 0), the session ok, then
finish → 401, Status ec -29003, em "This action could not be completed due
to possible environment mismatch." libcurl sent HTTP/1.1 with Host, Accept,
Accept-Language, Connection, Content-Type, User-Agent, X-Apple-I-MD-LU,
X-MMe-Client-Info, X-MMe-Country, X-Mme-Device-Id, Content-Length; the device
headers were the same on every request and the device ID was the session's
identifier.

Checked against xtool only, for each candidate:

- **spim and cpim:** xtool decodes both to bytes (Apple's spim with
  `Data(base64Encoded:)`, the server's cpim with JSONDecoder's base64) and
  passes them on as standard base64: a JSON string to the server, a plist
  `<string>` to Apple. Ycode passed the text unchanged, so a line break or
  other byte either side added would have reached the other. **Changed:**
  `RemoteAnisetteProvider.base64Text` decodes and re-encodes both, as xtool
  does; the cpim stays a `<string>`.
- **Client info and User-Agent:** xtool takes both from `client_info` and
  sends the same client info on lookup, start and finish; its lookup carries
  the akd User-Agent, as Ycode's does. Unchanged.
- **Device headers:** xtool's provisioning builder (`ADIDataProvider.sendRequest`)
  adds only Content-Type, Accept-Language `en_US`, X-Apple-I-MD-LU,
  X-MMe-Country (the locale's region, if any) and `DeviceInfo.dictionary`
  (X-MMe-Client-Info, X-Mme-Device-Id). The shared `AnisetteData.dictionary`
  with X-Apple-I-Client-Time, X-Apple-I-TimeZone and X-Apple-Locale is used by
  GrandSlam's operations, two-factor and developer services, never by
  provisioning. Ycode sends the same set. Unchanged.
- **Order:** xtool sends finish after the server's GiveEndProvisioningData and
  before it sends ptm and tk (which come from finish's answer) to the server.
  The same in Ycode. Unchanged.
- **Locale:** xtool's Accept-Language is always `en_US`; X-MMe-Country is
  `Locale.current.region`. The same in Ycode; `--verbose` now prints both
  values for the provisioning requests (they aren't secrets), so the live run
  shows what the host's locale gave.
- **Connection:** xtool's clients send no Connection header. Ycode's libcurl
  route sent `Connection: close`. **Changed:** none on that route (one handle
  per request; the connection ends with it). URLSession's requests keep it.
- **HTTP version:** libcurl's default for https is already HTTP/2 over TLS
  when it has HTTP/2 (the test host's libcurl 8.5 does, with nghttp2), so
  HTTP/1.1 is what Apple's server chose. **Added:** a hidden `--http2` that
  sets `CURLOPT_HTTP_VERSION` to `CURL_HTTP_VERSION_2TLS` explicitly, for the
  live check; the "sent by libcurl" lines show the version used.

`--verbose` also says whether the spim the server got and the cpim Apple got
are the same bytes as received (compared in memory), and the cpim is a
`<string>`.

If the request matches xtool's in every field and Apple still answers
-29003, the remaining suspects are outside Ycode's requests: the anisette
server's provisioning environment against the client info it advertises, or
Apple refusing that environment.

## The locale on Linux (fifth live check)

Still -29003 (with `--http2` too; Apple kept HTTP/1.1), both byte checks yes,
but `--verbose` showed `X-MMe-Country 001` with `LANG=en_US.UTF-8` (and with
`LC_ALL`): Foundation's `Locale.current.region` on Linux gives the world
region. `AppleLocale` (new) reads `LC_ALL`, `LC_MESSAGES`, `LANG` (the first
set) on Linux and Foundation's identifier elsewhere, and takes language and
region from it (`en_US.UTF-8` → `en`, `US`); with no two-letter region (`001`,
`C`, `POSIX`, none) the region is `US`, matching `Accept-Language: en_US`.
It gives X-MMe-Country (lookup, provisioning), X-Apple-I-Locale (lookup),
X-Apple-Locale (anisette headers on sign-in) and sign-in's `cpd.loc`.
Developer services' `Accept-Language` (`Locale.preferredLanguages`) and
`userLocale` are unchanged. Tests: `AppleLocaleTests` (parsing, the variables'
order on Linux, no numeric region). Thor, one scoped run: YcodeAppleIDTests 71
tests in 17 suites, YcodeProvisioningTests 16, AccountsPageTests 6, passed.

## Live results (orchestrator, 2026-12-14 to 2026-12-15)

1. Apple's root (`a79c3fb1`): lookup and start provisioning reached Apple
   from Linux (662 ms, 232 ms) instead of failing at TLS.
2. Ycode's own WebSocket (`cc9de568`): `provisioning_session` passed (15 ms)
   on Ubuntu 24.04's libcurl 8.5, which has no WebSockets.
3. The locale fix (`041ddfe2`): X-MMe-Country `US` instead of `001`.
4. With the local dadoum/anisette-v3-server 2.2.2, finish provisioning stayed
   401, ec -29003 ("possible environment mismatch"), with HTTP/1.1 and with
   `--http2`, while `--verbose` showed Ycode's requests as xtool's (same device
   on every request, the session's identifier, spim and cpim passed
   unchanged). Its client info:
   `<MacBookPro13,2> <macOS;13.1;22C65> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`,
   user agent `akd/1.0 CFNetwork/808.1.4` (CFNetwork 808 is from a much
   older macOS than 13.1).
5. With the owner's OK for one check against a public server,
   `anisette-check --server https://ani.sidestore.io --verbose` from the same
   Linux machine passed all seven stages (finish 200, ec 0; `ok in 2661 ms`).
   Its client info: `<MacBookPro13,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`,
   `akd/1.0 CFNetwork/811.5.4 Darwin/16.7.0`, consistent with each other.

So Ycode's requests are right; Apple refuses the local server's provisioning
environment. `docs/APPLE-ACCOUNT-LINUX.md` has a troubleshooting row for
-29003.

## Tests

`ycode/Tests/YcodeAppleIDTests/AnisetteCheckTests.swift`, against the fakes in
`Fakes.swift` (wrapped by `ScriptedNetwork` to replace single answers) and a
TCP listener on `127.0.0.1` (an ephemeral port, never 6969):

- `AnisetteCheckTests` (10): every stage with a time and header names, no
  header value in text or JSON; the JSON report; the gate (no request for a
  refused address); exit 1 for an unreachable server and for a 500 on
  `client_info`; exit 2 with the server's message and with Apple's message and
  code; exit 3 with the server's message; sign-in's store reused and skipped on
  the second run, `--fresh` leaving it alone; another server's provisioning left
  alone; usage (exit 64, nothing sent).
- `LocalAnisetteSuggestionTests` (4): off in test processes; the probe (an
  anisette answer, a non-anisette answer, no answer within 300 ms, nothing
  listening); the sheet model pre-fills `http://127.0.0.1:6969` with the tick
  off and Sign In still refused; no suggestion when a server is set, when
  typing started, when nothing answers in time, or with no probe.

`ycode/Tests/YcodeAppleIDTests/AnisetteWebSocketTests.swift` (no network):

- `WebSocketFramingTests` (6): the accept value of RFC 6455's example key;
  client frames masked at lengths 5, 125, 126, 65535, 65536 and 70000 (7-,
  16- and 64-bit), read back by an independent parser; the handshake request,
  a message fragmented around a ping (pong sent, masked), a 70000-byte message,
  close answered once and reported with its code and reason, no send after
  close; refused handshakes (404, wrong accept, no upgrade, cut short);
  protocol errors (masked server frame, stray continuation, fragmented ping,
  a new message inside a fragmented one); Host and path from the URL.
- `AnisetteWebSocketSessionTests`: an in-process v3 WebSocket server on
  `127.0.0.1` (ephemeral port, plain `ws://`) runs the provisioning
  conversation (answer and first frames in one write, first message
  fragmented around a ping, a long third message) while the fakes play Apple;
  `ycode appleid anisette-check` must end 0, every client frame masked, the
  pong and the closing frame received. Over the test's own TCP socket on both
  platforms, and on Linux also through `URLSessionAppleIDTransport.open`
  (libcurl CONNECT_ONLY, the production path).

`ycode/Tests/YcodeAppleIDTests/AnisetteVerboseTests.swift` (no network):

- `startAndFinishAreXtoolsRequestsForOneDevice`: every property in the table
  above for both requests: the bag's URLs, POST, Content-Type, Accept,
  Accept-Language, the akd User-Agent, client info, `X-Mme-Device-Id` equal to
  the UUID the session got as its identifier, LU from it, no one-time password
  yet, the same device headers on both, the XML bodies with the session's
  cpim. It fails on the old code (no User-Agent).
- `aRefusalCarriesApplesStatus`: a 401 with a Status shows "answered 401
  (ec: em)"; a bare 401 as before.
- `verboseNamesEachRequestToAppleWithoutValues`: the text and JSON reports,
  and no value anywhere (device UUID, identifier, client info, user agent,
  spim, cpim, a token in em).
- `verboseSaysNoWhenTheDeviceDiffers`, `redaction`.
- `spimAndCpimPassAsTheSameBytes`: Apple's spim and the server's cpim each
  with an added line break; the server gets `{"spim":"U1BJTQ=="}`, Apple gets
  `<string>Q1BJTQ==</string>` (no `<data>`), and the fake Apple accepts it. It
  fails on the old code (the cpim kept its line break). `base64Text`.
- `http2IsAHiddenExperiment` (not in the usage; reported in JSON and
  `--verbose`); `connectionHeader` (none on Linux's route to Apple, "close"
  elsewhere). Linux: `trustsTheGivenRootOnly` also asks for HTTP/2 against the
  local TLS server, which answers over HTTP/1.1.
- Linux, `AppleHostsTLSTests.trustsTheGivenRootOnly` also posts a 2000-byte
  body through libcurl to the local TLS server and checks the traced wire
  headers: HTTP/1.1, Content-Type, User-Agent, Host, Content-Length, no
  `Expect`, no body.

`YCODE_ANISETTE_CHECK_PRINT=1` prints the first test's output (quoted in
`docs/APPLE-ACCOUNT-LINUX.md`).

## Results (2026-12-14)

- arm64 Linux (the Thor, `ycode-slot … swift build --build-tests -j 4`, load
  under 5): build passed. `swift test --skip-build --filter
  'YcodeAppleIDTests|YcodeProvisioningTests|AccountsPageTests'` three times:
  YcodeAppleIDTests 44 tests in 11 suites passed (30 before + 14 new),
  YcodeProvisioningTests 16 tests 0 failures, AccountsPageTests 6 passed.
  - First run: the probe's first loopback answer took over 300 ms while the
    SRP suites loaded the machine; the tests that expect an answer now give it
    5 s, and the 300 ms limit is tested with a listener that never answers.
- The `ycode` binary on Linux, offline: `--server http://192.0.2.1:6969` →
  "refused: Use https:// for a server on another computer.", exit 1; a closed
  loopback port → `FAILED client_info`, exit 1; no `--server` → usage, exit 64.
- Linux walk `YCODE_IDE_B7APPLEID` on a headless Weston: "appleid: ok" in Light
  and Dark, with the new check "the local anisette server is suggested, its tick
  off"; `linux-signin.png` shows the pre-filled address with the tick off.
- Lint (`ycode/scripts/lint.sh` on the touched files): 0 violations.
- After the Apple root fix (Thor, three runs): YcodeAppleIDTests 51 tests in
  13 suites passed each time (`AppleRootTrustTests` 6, `AppleHostsTLSTests` 1:
  libcurl against a local `openssl s_server` whose leaf chains to a generated
  root, accepted with that root's CA file, refused with the system bundle
  alone, plain http refused). YcodeProvisioningTests 16, AccountsPageTests 6.
  - Found while testing: a child started from a Dispatch worker inherits its
    blocked signals, so `Process.terminate()` (SIGTERM) didn't stop
    `s_server` and the test waited for it; the test now ends it with SIGKILL.
- Mac (`nice -n 5 swift build --build-tests --scratch-path …`, then
  `swift test --skip-build --filter 'YcodeAppleIDTests|AppleIDSheetTests|AccountsPageTests'`):
  build passed; YcodeAppleIDTests 50 tests in 12 suites (the TLS test is
  Linux-only), AppleIDSheetTests 3, AccountsPageTests 6, all passed.
- Full lint: 0 violations in 3149 files.

- After Ycode's own WebSocket (Thor, three runs, `--build-tests -j 4`):
  YcodeAppleIDTests 59 tests in 15 suites passed each time (the framing suite
  6; the session suite 2, `throughTheTransportOnLinux` included, through
  libcurl CONNECT_ONLY); YcodeProvisioningTests 16, AccountsPageTests 6.
  Mac, three runs: 57 tests in 14 suites (the transport test is Linux-only),
  AppleIDSheetTests 3, AccountsPageTests 6, all passed. Full lint: 0
  violations in 3151 files.

- After the -29003 changes (Thor, three runs): YcodeAppleIDTests 68 tests in
  16 suites, YcodeProvisioningTests 16, AccountsPageTests 6, all passed.
- After the xtool comparison and `--verbose` (Thor, three runs): YcodeAppleIDTests
  64 tests in 16 suites passed each time (`trustsTheGivenRootOnly` with the
  libcurl wire trace included), YcodeProvisioningTests 16, AccountsPageTests 6.
  Mac, three runs plus one after the last test edit: 62 tests in 15 suites,
  AppleIDSheetTests 3, AccountsPageTests 6, all passed. Full lint: 0 violations
  in 3152 files.

## For the live check (orchestrator)

On the Linux machine with the anisette container on `127.0.0.1:6969`:

1. `ycode appleid anisette-check --server http://127.0.0.1:6969` (this one
   reaches Apple: lookup and the two provisioning requests). Expect exit 0 and
   seven `ok` lines. With Settings ▸ Accounts not yet set to this server, the
   provisioning is in memory only; the sign-in provisions again.
2. Open Settings ▸ Accounts ▸ + ▸ Apple Account ▸ Continue: the server field
   should show `http://127.0.0.1:6969`, tick off. Then the steps in
   `docs/APPLE-ACCOUNT-LINUX.md` "Sign in".
2b. If a stage fails, run `ycode appleid anisette-check --server
   http://127.0.0.1:6969 --verbose`: each request to Apple with its header
   names (and, on Linux, every name libcurl sent), the body's key names, the
   status and Apple's `Status`, and the two device checks. No values.
3. After a sign-in, `ycode appleid anisette-check --server http://127.0.0.1:6969`
   again should say "kept where sign-in keeps it" and skip provisioning.

## Candidates (not done)

- A "Found a server on this computer" note beside the pre-filled field.
- On macOS the CLI reads the login keychain only when Settings uses the same
  server; the keychain may ask once whether `ycode` may read the IDE's item.
- A way to forget a stale provisioning other than changing the server
  (`AnisetteProvider.reset()` exists; no UI or CLI calls it).
