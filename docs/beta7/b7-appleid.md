# B7-APPLEID: Apple Account sign-in and developer services

Owner decision (2026-12-11): Ycode signs in with an Apple Account as Xcode
does — Settings ▸ Accounts ▸ + ▸ Apple Account, the password, then a
two-factor code — and automatic signing then works through Apple's
developer services, as xtool does. Behaviour and formats:
`specs/ide/apple-account.md`.

## What is in the branch

| Piece | Files |
|---|---|
| Module `YcodeAppleID` | `ycode/Sources/YcodeAppleID/` |
| macOS sheet, account row, teams card | `ycode/Sources/YcodeUI/App/AppleIDAccountSheets.swift` |
| Linux sheet, account row, teams card | `ycode/Sources/ycode-ide/AppleIDSignInSheet.swift` |
| Linux walk | `ycode/Sources/ycode-ide/ShellDriver+B7AppleID.swift` (`YCODE_IDE_B7APPLEID=<prefix>`) |
| Accounts rows hook point | `ycode/Sources/YcodeIDECore/Model/AccountsPage+Extra.swift` (`AccountsPage.extraRows`) |
| Tests (mocked network only) | `ycode/Tests/YcodeAppleIDTests/` (incl. `AppleIDServiceTests`), `ycode/Tests/YcodeUITests/AppleIDSheetTests.swift` |
| `ProvisioningService` backend | `ycode/Sources/YcodeAppleID/AppleIDProvisioningService.swift` |
| Spec | `specs/ide/apple-account.md` |

## What was adapted from where

Everything below is a Swift adaptation of xtool (MIT,
<https://github.com/xtool-org/xtool>, read at a6373094, cloned read-only
into the agent's scratch folder). Each file names its xtool sources in
its header; `THIRD_PARTY_NOTICES.md` carries xtool's MIT notice (row
extended in `packaging/generate-notices.py`). No other xtool code, and no
Rust or C, was copied.

| Ycode file | xtool source | Notes |
|---|---|---|
| `SRPClient.swift` | `GrandSlam/SRPClient.swift`, `GrandSlamAuthenticateRequest` (SRP part) | xtool uses a C SRP library; Ycode's SRP-6a and its big integer (`BigUInt.swift`) are written from RFC 5054 and tested with its Appendix B vectors. |
| `GrandSlam.swift` | `GrandSlam/GrandSlamClient.swift`, `GrandSlamRequest`, `GrandSlamOperation`, `GrandSlamLookupRequest`, `GrandSlamEndpoints`, `GrandSlamLoginData` | Plist envelope, lookup, client headers. |
| `AppleIDSignIn.swift` | `GrandSlam/GrandSlamAuthenticateRequest.swift`, the two-factor requests, `GrandSlamAppTokensRequest` | Session actor; drops the password on every exit path. |
| `Anisette.swift` | `Anisette/ADIDataProvider.swift`, `OmnisetteADIProvider.swift`, `AnisetteData.swift`, `DeviceInfo.swift` | Only the v3 server client; no default server (below). |
| `DeveloperServices.swift` | `DeveloperServices/DeveloperServicesClient.swift`, the legacy `QH65B2` requests, `XcodeAuthMiddleware` (the GET→POST rewrite), `TeamFetcher` | Hand-written requests instead of xtool's generated OpenAPI client. |
| `AppleIDProvisioning.swift` | `DeveloperServices/ProvisioningOperation.swift`, `AddAppOperation`, `FetchCertificateOperation`, `AddDeviceOperation`, `FetchProfileOperation`, `Capability` table, `Utilities/ProvisioningIdentifiers.swift` | Development certificates go into B7-SIGNBUILD's `YcodeIdentityStore`; profiles into `ProfileStore`'s folder. |
| `CertificateRequest.swift` | `Model/Keypair.swift` (CSR) | Re-written with Ycode's `DER` writer; SHA-256 signature. |
| `AppleIDAccounts.swift`, `AppleIDSignInModel.swift`, `AppleIDTransport.swift`, both sheets | — | Ycode's own. |

## Anisette decision

GrandSlam refuses requests without anisette data, which only Apple's
software computes. The brief allows, on macOS, asking the system through
an API present on the user's Mac **if xtool or another permissive
project shows a way**, and on Linux a user-configured server, off by
default, with a disclosure.

- xtool has no macOS-native route: it asks an omnisette v3 server on
  every platform, with a third-party default server (not adopted).
- Projects that show a macOS route, with their licences (checked through
  the GitHub API, code not opened): SideStore `apple-private-apis`
  (contains omnisette with a macOS provider) — **MPL-2.0**, weak
  copyleft, not permissive; AltStore — AGPL-3.0; AltSign and SideStore's
  AltSign — no licence; Dadoum/Provision — no clear licence.
- Decision (orchestrator, 2026-12-11, for the owner's goal of Apple
  Account sign-in on the Mac too): **macOS and Linux** both use a v3
  server the user types in, `https` only (plain `http` for loopback),
  with the third-party disclosure and a required acknowledgement; off by
  default, no default server; provisioning state kept with the account
  secrets and forgotten when the server changes. One gate:
  `AnisetteSetup.serverAllowed`. `apple-private-apis` and any
  system-framework route were not studied.
- No Apple binaries (e.g. CoreADI libraries) are downloaded or bundled.

## Secrets

- The password is typed into a secure field (NSSecureTextField / the
  OpenViews `SecureField`), moved out of the sheet model when Sign In is
  pressed, and held only by the `AppleIDSignIn` actor until it finishes,
  fails or is cancelled. It is used only to derive the SRP proof; tests
  check it is in no request body and that `holdsPassword` is false after
  every outcome.
- Stored: the adsid, the Xcode app token and its expiry — macOS keychain
  (service "Ycode Apple Accounts"); Linux `AppleAccounts/Secrets/*.sealed`
  with B7-SIGNBUILD's store key (Secret Service or 0600 key file). The
  account list file holds no secrets.
- Nothing is logged.

## Contract with B7-AUTOPROV

`b7-autoprov` (contract 0eb7c2e8) is merged. The Apple ID backend:

- `AppleIDProvisioningService: ProvisioningService`
  (`YcodeAppleID/AppleIDProvisioningService.swift`), account kind
  "Apple ID", over `DeveloperServicesClient`: bundle IDs (exact-match
  filter, `seedId` = team), capabilities (with the `capability`
  relationship developer services need; a personal team gets
  `.unsupported` for paid ones), certificates (CSR as PEM; the key stays
  with `AutomaticProvisioner`'s keyring), devices (a 409 answers the
  already registered device), profiles (create, delete, download).
  Errors map to `ProvisioningError`: expired session → `.notAuthorized`,
  403 → `.forbidden`, 409 → `.bundleIDUnavailable` / `.certificateLimit`
  / `.rejected`.
- `AppleIDAccountProvider: ProvisioningAccountProvider`, registered at
  launch by both IDEs (`AppleIDAccounts.registerProvisioning`, through
  `AppleIDAccountsUI` / `AppleIDLinuxAccounts`). It returns no service in
  a test process, offline (`YCODE_PROVISIONING_OFFLINE`) or in a dry run,
  so nothing reaches Apple from tests.
- Adding, refreshing or removing an account updates
  `ProvisioningTeamCache` (the Team pop-up) through
  `AppleIDAccounts.didChange`, which only the IDEs set.
- `AutomaticProvisioner` runs end to end against the Apple ID service
  and the fake developer services in `AppleIDServiceTests`.
- `AppleIDProvisioner` (the first, own-interface version) stays for its
  personal-team revocation prompt; candidate to fold into
  `AutomaticProvisioner` once that has a revoke-with-confirmation step.

## Hooks in files owned by others (one line each)

| File | Line |
|---|---|
| `ycode/Package.swift` | the `YcodeAppleID` target and test target; `YcodeAppleID` added to `YcodeUI`, `ycode-ide`, `YcodeUITests` (two lines and a comment, at the end) |
| `YcodeIDECore/Model/AccountsPage.swift` | `rows(from:)` appends `extraRows()` |
| `YcodeUI/App/SettingsPanes.swift` | `AppleIDAccountsUI.install()` in `AccountsSettingsPane.init`; `addDetails(to:)` after the list card; `offerKinds(for:in:)` in `addClicked()`; `remove(row:from:)` in `removeClicked()` |
| `ycode-ide/SettingsPaneAccounts.swift` | the sheet shows `AppleIDAddAccountSheet`; `remove()` also signs out; `AccountsKeys.shared` installs the rows; `AppleIDTeamsSection` after the list |
| `ycode-ide/ShellDriver.swift` | `YCODE_IDE_B7APPLEID` in the switch list and its dispatch line |
| `ycode-ide/AccountsDriver.swift` | after + : `B7AppleIDWalk.chooseAPIKey()` |
| `YcodeUI/App/AppSupport.swift` | `AppleIDAccountsUI.registerProvisioning()` in `applicationDidFinishLaunching` |
| `ycode-ide/YcodeIDEApp.swift` | `AppleIDLinuxAccounts.registerProvisioning()` in `init()` |
| `ycode/Package.swift` (merge) | `YcodeAppleID` and its tests also depend on `YcodeProvisioning` |

`AccountsPage.explanation` ("Ycode does not sign in to accounts …") and
`specs/ide/settings.md` §Accounts now contradict the feature; both belong
to B7-SIGNBUILD and are left for it (or the orchestrator) to reword.

## Risks

- **Private interfaces.** GrandSlam and developer services are not public
  API. Apple can change them without notice or restrict accounts that
  use them outside Xcode. The sheet says so and recommends a separate
  Apple Account for development.
- **Client identification.** Like xtool, requests carry Xcode's client
  identifiers (`X-Xcode-Version: 26.5 (17F42)`, the AuthKit client-info
  string, `com.apple.gs.xcode.auth`). Without them the services refuse
  the request. The owner accepted this.
- **Third-party anisette server**: it sees device data and
  request timing for the account; it never sees the password, codes or
  tokens.
- **Personal teams**: creating a development certificate can require
  revoking an existing one (another Mac's); Ycode asks first and does
  nothing on "no".
- Nothing here has met Apple's real servers: all tests use a fake
  server. The Live check below is the first contact.

## Live check (for the owner)

On the Mac or on Linux:

1. Run an anisette v3 server you trust (for example on this machine) and
   note its address.
2. Ycode ▸ Settings… ▸ Accounts ▸ **+** ▸ *Apple Account* ▸ **Continue**.
3. Type the Apple Account and password; type the anisette server address
   (`https://…`, or `http://localhost:<port>`); tick the acknowledgement;
   **Sign In**.
4. Type the six-digit code from your other device (or press *Send Code by
   Text Message* and type that one); **Continue**.
5. Expect the account in the list; select it: the team list appears
   (Name, Role).
6. Optional: open a project, pick the team in Signing & Capabilities with
   automatic signing on (once B7-AUTOPROV is merged), build for a device.
7. To undo: select the account, **−**.

If step 3 or 4 fails, the red line under the sheet shows Apple's message;
send it with the time of the attempt.

## How to run

```
cd ycode
nice -n 5 swift build --build-tests --scratch-path <scratch>
swift test --skip-build --scratch-path <scratch> --filter 'YcodeAppleIDTests|AppleIDSheetTests'
```

Linux walk (headless compositor):
`YCODE_IDE_B7APPLEID=<prefix> OV_QUIT_AFTER=… ycode-ide` → `<prefix>-chooser.png`,
`-signin.png`, `-signin-filled.png`, `-code.png`, `-teams.png` and the
`-dark-*` set; prints `appleid: ok`.

## Results (2026-12-11, after merging B7-AUTOPROV 2075def8)

- Mac, focused (`swift test --skip-build --filter …`):
  - YcodeAppleIDTests: 30 tests in 9 suites passed (BigUInt, RFC 5054
    vectors, sign-in with s2k/s2k_fo, trusted-device and text-message
    codes, wrong password and code, cancel, app-token envelope, anisette
    v3 and the server rule, developer services, provisioning, account
    stores, the sheet model through sign-in, `AppleIDProvisioningService`
    under `AutomaticProvisioner`).
  - YcodeProvisioningTests: 16 tests, 0 failures.
  - AppleIDSheetTests, AccountsPaneShotTests, AccountsPageTests,
    SettingsPanesTests: all passed.
- Mac screenshots (offscreen, on the window background):
  `mac-{light,dark}-appleid-{chooser,signin,signin-filled,code,teams}.png`.
- Mac full YcodeUITests: not run (the orchestrator runs it on the merged line).
- Linux (arm64, `ycode-slot -j 4`): build passed; YcodeAppleIDTests 30
  tests passed, YcodeProvisioningTests 16 tests 0 failures,
  AccountsPageTests 6 passed. The walk `YCODE_IDE_B7APPLEID` on a
  headless Weston printed "appleid: ok" in Light and Dark; screenshots
  `linux-{,dark-}{chooser,signin,signin-filled,code,teams}.png`.
- Found on Linux: its Foundation reports header names canonicalised
  ("X-Apple-Gs-Token"); the test fake now looks headers up without
  regard to case, as HTTP does. Ycode's own code never reads them back.

## Decisions taken (2026-12-11)

1. Anisette on macOS: the same user-configured server as on Linux
   (orchestrator, for the owner). Candidate: system anisette on macOS.
2. Xcode client identifiers kept (owner accepted the risk).
3. Risk note short and plain; it recommends a separate development
   Apple Account.
4. Sheet layout: waits for a later Xcode observation pass.
5. `AccountsPage.explanation` and `specs/ide/settings.md` §Accounts
   reworded here, as small as possible ("An API key does not sign in to
   an account. … Ycode never stores passwords.").
