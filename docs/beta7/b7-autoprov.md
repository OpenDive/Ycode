# B7-AUTOPROV: Automatically manage signing with an App Store Connect API key (beta 7 wave 2)

Clean room: written from `specs/ide/signing.md`, `docs/beta7/b7-signing.md`,
`docs/beta7/b7-signbuild.md`, Apple's public App Store Connect API
documentation (Bundle IDs, Bundle ID Capabilities, Certificates, Devices,
Profiles; "Generating Tokens for API Requests"; "Create a certificate
signing request"), RFC 2986 (PKCS #10), TN3125, and Ycode's own code.
Branch `b7-autoprov`, cut from `b7-signbuild` at `5827942b`.

No test or walk sends a request to Apple: every request goes to
`FakeAppStoreConnect` (an in-memory server with the documented JSON:API
shapes) or a test's own transport, and the live transport refuses inside a
test process. The one live check is the orchestrator's, with the owner's
key ("Live check" below).

## Contract

Published for B7-APPLEID (merge `b7-autoprov`) and for B7-ARCHIVE
(distribution profiles). Module `YcodeProvisioning`
(`ycode/Sources/YcodeProvisioning/`), depends on `YcodeCodeSigner`,
`YcodeSigning` and swift-crypto. `ycode`, `YcodeXcodebuild` and
`YcodeIDECore` depend on it (so `YcodeUI`, `YcodeIDEShell` and `ycode-ide`
see it too).

### 1. The backend-neutral protocol: `ProvisioningService`

`ProvisioningService.swift`. Every call takes the team ID (`DEVELOPMENT_TEAM`);
an App Store Connect key reaches one team, an Apple ID may reach several.
Calls are `async throws` and throw `ProvisioningError`.

```swift
public protocol ProvisioningService: Sendable {
    var account: ProvisioningAccountInfo { get }                 // id, kind ("App Store Connect API Key" / "Apple ID"), title
    func teams() async throws -> [ProvisioningTeam]              // id, name, kind, accountID
    func bundleIDs(team:identifier:) async throws -> [ProvisioningBundleID]
    func registerBundleID(team:identifier:name:platform:) async throws -> ProvisioningBundleID
    func capabilities(team:bundleID:) async throws -> [ProvisioningCapability]
    func enableCapability(team:bundleID:_:) async throws -> ProvisioningCapability     // ProvisioningCapabilityRequest
    func disableCapability(team:bundleID:_:) async throws
    func certificates(team:kinds:) async throws -> [ProvisioningCertificate]           // content = DER
    func createCertificate(team:kind:csr:) async throws -> ProvisioningCertificate     // CertificateSigningRequest; key stays local
    func revokeCertificate(team:_:) async throws
    func devices(team:platform:) async throws -> [ProvisioningDevice]
    func registerDevice(team:name:udid:platform:) async throws -> ProvisioningDevice
    func profiles(team:bundleID:types:) async throws -> [ProvisioningProfileRecord]    // content = the profile file, when listed
    func createProfile(team:_:) async throws -> ProvisioningProfileRecord              // ProvisioningProfileRequest
    func deleteProfile(team:_:) async throws
    func downloadProfile(team:_:) async throws -> Data
}
```

Value types (all `Hashable, Sendable, Codable`): `ProvisioningTeam`,
`ProvisioningBundleID`, `ProvisioningCapability(Type|Setting|Request)`,
`ProvisioningCertificate`, `ProvisioningCertificateKind` (App Store
Connect's `certificateType` names: `.development`, `.distribution`,
`.developerIDApplication`, …; `identityKind` gives "Apple Development",
…), `ProvisioningDevice`, `ProvisioningProfileRecord`,
`ProvisioningProfileRequest`, `ProvisioningProfileType` (`IOS_APP_DEVELOPMENT`,
… from `ProvisioningProfilePlatform` × `ProvisioningDistribution`),
`ProvisioningPlatform` (`IOS`, `MAC_OS`, `UNIVERSAL`). Raw names are App
Store Connect's; another backend maps its own names to them.

Errors (`ProvisioningError`, texts in `ProvisioningTexts.describe`):
`.notAuthorized(account:detail:)`, `.forbidden(detail:)`,
`.certificateLimit(kind:detail:)`, `.bundleIDUnavailable(identifier:detail:)`,
`.noDevices(team:)`, `.rejected(status:detail:)`, `.transport(_)`,
`.dryRun`, `.unsupported(_)`.

### 2. The App Store Connect implementation

`AppStoreConnectProvisioning(key: AppStoreConnectKey, transport:)`
(`AppStoreConnectProvisioning.swift`): `GET/POST bundleIds`,
`GET bundleIds/{id}/bundleIdCapabilities`, `POST/DELETE bundleIdCapabilities`,
`GET/POST/DELETE certificates`, `GET/POST devices`,
`GET bundleIds/{id}/profiles`, `GET/POST/DELETE profiles`, pages through
`links.next`, ES256 tokens from `AppStoreConnectTokenGenerator`. 401 →
`.notAuthorized`, 403 → `.forbidden`, 409 on a bundle ID →
`.bundleIDUnavailable`, 409 on a certificate → `.certificateLimit`.
`teams()`: the API has no team resource, so the team is read from a
profile (`TeamIdentifier`, `TeamName`), else a certificate's subject
(OU = team ID, O = name), else a bundle ID's `seedId`.

### 3. The engine: `AutomaticProvisioner`

```swift
let result = try await AutomaticProvisioner(service: anyService, keyring: UserProvisioningKeyring(),
                                            profilesDirectory: AutomaticProvisioner.defaultProfilesDirectory())
    .provision(AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.App", targetName: "App",
                                            platform: .iOS, distribution: .development, entitlements: expanded)) { progress in … }
// result.bundleID, .enabledCapabilities, .certificate, .identity (SigningIdentity), .certificateCreated,
// .profile (installed ProvisioningProfile with .path), .profileCreated, .log
```

Steps: bundle ID found or registered (name `Ycode <identifier words>`);
the capabilities the entitlements need enabled (`CapabilityEntitlements`,
none removed); a certificate of the destination's kind whose private key
is local (`ProvisioningKeyring.identityHashes`), else a new RSA 2048 key +
CSR (`CertificateSigningRequest`), the certificate created and the key
kept by the keyring (`YcodeIdentityStore` on both platforms); devices
(development, ad hoc) listed, requested ones registered, none →
`.noDevices`; a profile of the right type that is active, unexpired,
lists the certificate and every device and allows the entitlements, else
one created (`Ycode Managed: <type> <bundle id>`; an earlier Ycode profile
with that name is deleted first); the profile installed as
`<UUID>.mobileprovision` / `.provisionprofile` where `ProfileStore` finds it.

### 4. Accounts: `ProvisioningAccounts`

`ProvisioningAccountProvider` (`accounts()`, `service(for:environment:)`);
`ProvisioningAccounts.register(_:)` adds one (B7-APPLEID registers its
Apple ID provider at start-up), `.accounts()`, `.service(for:)`,
`.service(forTeam:)`, `.cachedTeams()` (the Team pop-up),
`.refreshTeams()`. `AppStoreConnectAccountProvider` reads the keys
Settings ▸ Accounts keeps. `ProvisioningTeamCache`
(`Application Support/Ycode/ProvisioningTeams.json`, team IDs and names only).

### 5. Network: `ProvisioningNetwork`

`ProvisioningNetwork.transport(environment:)`: live (`URLSession`,
refused inside a test process or with `YCODE_PROVISIONING_OFFLINE=1`),
`YCODE_PROVISIONING_TRANSPORT=dry-run` (print every request, answer from
`FakeAppStoreConnect`), `=fake` (answer silently; walks and UI tests;
`YCODE_PROVISIONING_FAKE_TEAM=<ID>:<name>`).

## Contract commit

`0eb7c2e8` ("B7-AUTOPROV contract: YcodeProvisioning …") on branch
`b7-autoprov`. B7-APPLEID: merge that commit (or the branch tip); later
commits keep these names and shapes.

## Where provisioning runs

swift-build chooses the profile in Ycode's `ycode-swb` helper before any
signing task runs, so provisioning cannot wait for `ycode codesign` to
fail. It runs as a step before the build engine starts:

- **ycodebuild**: `XcodebuildProvisioning.preflight` (one line in
  `BuildActions.swift`), per target of the plan, only with
  `-allowProvisioningUpdates`. Without the flag nothing changes: signing
  reports the missing profile as before.
- **The IDE** (both): `AutomaticSigningBuild.wrap` around the engine's
  start (one line in `WorkspaceSession.build`). Progress goes to the
  activity view, lines to the build log, failures to the issue navigator
  as errors, and the build stops (status failed, 65).
- **`ycode provision`**: the engine alone, for scripts and the live check.

In each, a target that the installed profiles already sign sends nothing.

## Decisions (Ycode)

- Capabilities are added, never removed (another app may rely on them).
- Profiles Ycode creates are named `Ycode Managed: <type> <bundle id>`;
  only those are deleted and recreated when they no longer fit.
- New private keys go into Ycode's identity store on both platforms (not
  the macOS keychain; importing there could prompt the user). The macOS
  IDE's xcodebuild route signs with keychain identities only, so on macOS
  a certificate created by Ycode signs through Ycode's own signer
  (B7-SIGNBUILD's `CodesignHook`).
- A certificate whose private key is not on this computer is never used;
  at the account's limit the error says to import the identity or revoke one.
- In-house (Enterprise) profiles: an error, the API does not serve Enterprise teams.
- The Team pop-up lists cached teams (no request when it opens); Refresh
  in Settings ▸ Accounts asks the account.
- Tests, walks and UI tests never reach the network: the live transport
  refuses inside a test process, and `AutomaticSigningBuild.isEnabled` and
  `TeamMenu.accountTeams` are off/empty there until a test sets them.

## Hooks into files other workstreams own (one line each)

| File | Line |
|---|---|
| `ycode/Package.swift` | the `YcodeProvisioning` target, its tests, and the dependency loop (block after YcodeCodeSigner) |
| `Sources/ycode/main.swift` | `case "provision": exit(ProvisionCLI.run(args))`, the import and a usage line |
| `Sources/YcodeXcodebuild/BuildActions.swift` | `try XcodebuildProvisioning.preflight(inv, plan: plan, action: action, context: ctx)` |
| `Sources/YcodeXcodebuild/Arguments.swift` | the help texts of `-allowProvisioningUpdates` and `-allowProvisioningDeviceRegistration` |
| `Sources/YcodeIDECore/Session/WorkspaceSession.swift` | `start: AutomaticSigningBuild.wrap({ engine.start($0) }, model: model)` |
| `Sources/YcodeIDECore/Project/SigningTabModel.swift` | `teamChoices` → `TeamMenu.items(…)`, `selectedTeam` → `TeamMenu.title(…)`, `setTeam` → `TeamMenu.id(…)` |
| `Sources/YcodeIDECore/Project/Capabilities.swift` | `setAutomaticSigning(on, target:)` → `setAutomaticSigning(on, target: target, configuration: nil)` |
| `Sources/YcodeUI/Project/ProjectEditorController.swift` | the per-configuration switch calls `model.setAutomaticSigning(on, target: t, configuration: signingScope)` |
| `Sources/YcodeIDEShell/ProjectEditorShellModel+Tabs.swift` | the same on Linux |
| `Sources/YcodeUI/App/SettingsPanes.swift` | `endCard(); cardContent(AccountsProvisioningCard(pane: self), inset: 0)` |
| `Sources/ycode-ide/SettingsPaneAccounts.swift` | `AccountsProvisioningSection(keys: keys, store: store)` |
| `Sources/ycode-ide/ShellDriver.swift` | `if let prefix = env["YCODE_IDE_B7AUTOPROV"] { … b7AutoprovWalk … }` |

B7-ACCOUNTS merged this card with B7-SIGNBUILD's rows: Manage
Certificates now opens B7-SIGNBUILD's sheet, whose + menu offers "Import
from File…" and the items of `AccountsProvisioning.createCertificateItems`
(through `AccountsProvisioningState.createCertificate(kind)`), and
"Import Profiles…" sits next to "Download Manual Profiles"
(`docs/beta7/b7-signbuild.md`, "B7-ACCOUNTS").

## How to run

```sh
# What a first run would send, without sending anything:
ycode provision --dry-run --team ABCDE12345 --bundle-id com.example.App
# Mac app, App Store profile:
ycode provision --dry-run --team ABCDE12345 --bundle-id com.example.Mac --platform macos --distribution app-store
# A build that may create what it needs:
ycodebuild -project App.xcodeproj -scheme App -destination generic/platform=iOS -allowProvisioningUpdates \
  -authenticationKeyPath AuthKey_KEYID.p8 -authenticationKeyID KEYID -authenticationKeyIssuerID ISSUER build
```

Walk (Linux): `YCODE_IDE_B7AUTOPROV=<prefix> OV_QUIT_AFTER=120 ycode-ide <copy of Hello.xcodeproj>`.
macOS shots: `YCODE_AUTOPROV_SHOTS=<dir> swift test --skip-build --filter B7AutoprovUITests`.

## Live check (orchestrator, with the owner's key)

Nothing in this branch has sent a request to Apple. Run in this order and
stop at the first surprise:

1. `ycode provision --dry-run --team <TEAM> --bundle-id <an unused id>`:
   read the printed requests (method, path, JSON body). No network.
2. `ycode provision teams --key-path <p8> --key-id <KEY> --issuer-id <ISSUER>`:
   three GETs (`profiles?limit=1`, then `certificates?limit=1`,
   `bundleIds?limit=1` if needed). Read-only. Expect the team ID and name.
3. Optional, writes to the account: `ycode provision --team <TEAM>
   --bundle-id <a throwaway id> --key-path … --key-id … --issuer-id …`
   registers that bundle ID, may create an Apple Development certificate
   (the account's limit applies; the key goes to Ycode's identity store)
   and a profile named `Ycode Managed: …`. Remove them afterwards in
   Certificates, Identifiers & Profiles.
4. Optional: the `ycodebuild … -allowProvisioningUpdates -authenticationKey…`
   build above on a project with that bundle ID.

Things to compare with the real API: the `teams()` order of lookups, the
error bodies for 401/403/409, and the capability settings for iCloud,
data protection and Sign in with Apple (shapes from the documentation only).

## Tests

All requests go to `FakeAppStoreConnect`.

- `YcodeProvisioningTests` (XCTest, 16): the first run's exact calls and
  JSON bodies; a second run sends no writes; a capability change
  replaces the Ycode profile; a certificate without a local key is not
  used; distribution profile types per destination; Mac profiles are
  `.provisionprofile`; no devices; registering devices; 401/403/409
  mapping; no in-house Mac type; the PKCS #10 request verifies; the
  entitlements → capabilities table; teams from a profile, then a
  certificate; App ID names; the live transport refuses in tests; a dry
  run prints every request.
- `B7AutoprovTests` (IDECore, 6): the Team menu (names in, IDs out), the
  automatic switch's settings, the build step (provisions, then the
  engine; a second build sends nothing), a failure stops the build with
  an issue, no account leaves the build alone, the Accounts card state
  (Refresh, Download Manual Profiles, + certificate, errors shown).
- `B7AutoprovUITests` (macOS, offscreen, 3): the teams card follows the
  list's selection and its buttons; Manage Certificates' + menu; the
  Team pop-up; `YCODE_AUTOPROV_SHOTS` writes the screenshots.
- Linux walk `YCODE_IDE_B7AUTOPROV` (ShellDriver+B7Autoprov.swift): 13
  checks through the pointer on a headless compositor.

## What is left (candidates)

- App group and iCloud container identifiers: the App Store Connect API
  cannot register them, so a target that names new ones still needs them
  made on the developer website once.
- "Add an Account…" at the end of the Team pop-up (opens Settings ▸ Accounts).
- Revoking a certificate from Manage Certificates (`revokeCertificate`
  exists in the protocol).
- Importing a new key into the macOS keychain (Ycode's identity store holds it now).
- Status rows in Signing & Capabilities that show the provisioning
  step's progress and errors (the build log and issue navigator show them now).
- The Signing tab's line under the switch ("Ycode will choose matching
  installed profiles and certificates.", B7-PROJECT's file) could say that
  Ycode also creates them when an account reaches the team.
- ycodebuild without `-allowProvisioningUpdates`: a note with
  `ProvisioningTexts.updatesNotAllowed` when the build then fails for a
  missing profile.
- `-allowProvisioningDeviceRegistration` registers nothing yet (no connected devices).
