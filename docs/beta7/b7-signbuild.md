# B7-SIGNBUILD: signing as a build step, signing status, identities (beta 7 wave 2)

Workstream of the first-priority chain (New Project → build → **sign** →
install and run on a Ycode simulator → archive → Distribute App). Clean
room: written from `specs/ide/signing.md`, `specs/ide/build.md`,
`specs/ide/project-editor.md`, `docs/beta7/b7-signing.md`, open-source
swift-build (Apache-2.0: `CodeSign.xcspec`, `CodeSign.swift`,
`CodeSignTaskAction.swift`, `Embedded-Simulator.xcspec`,
`SWBServiceConsoleBuildCommandProtocol.swift`), public documentation
(TN2206, TN3125, `codesign(1)`) and Ycode's own code.

## Contract

Published for B7-E2E and B7-ARCHIVE (merge `b7-signbuild`). Commit: see
"Contract commit" below.

### 1. Signing a built product: `YcodeCodeSigner.ProductSigner`

`ycode/Sources/YcodeCodeSigner/ProductSigning.swift`.

```swift
let result = ProductSigner().sign(ProductSigningRequest(
    product: appURL,                 // .app / .appex / .framework / a Mach-O file
    settings: expandedBuildSettings, // [String: String], $(…) already expanded
    entitlements: nil,               // nil: read CODE_SIGN_ENTITLEMENTS (relative to PROJECT_DIR), expand settings
    nestedEntitlements: [:],         // "PlugIns/W.appex": entitlements; others keep their existing ones
    debuggable: true))               // false for archives (no get-task-allow)
// result.status: .signed | .skipped (CODE_SIGNING_ALLOWED=NO, no identity) | .failed
// result.identityName ("Sign to Run Locally" or the certificate's name), result.identityHash ("-" or SHA-1)
// result.profile (embedded as embedded.mobileprovision / embedded.provisionprofile)
// result.signedEntitlements, result.simulatedEntitlements (+ simulatedEntitlementsPlist for -sectcreate)
// result.items: [SignedItem] (nested code first, the product last; cdhash per item)
// result.logLines: the build log's Sign step (xcodebuild form, see 3.)
// result.issues: [SigningIssue] (.error/.warning, signing.md §7 texts); result.issueLines: "error: …" lines
```

Settings read: `TARGET_NAME`, `PROJECT_NAME`, `PROJECT_DIR`/`SRCROOT`,
`CODE_SIGNING_ALLOWED`, `CODE_SIGNING_REQUIRED`, `CODE_SIGN_IDENTITY`,
`CODE_SIGN_STYLE`, `DEVELOPMENT_TEAM`, `PRODUCT_BUNDLE_IDENTIFIER`,
`PROVISIONING_PROFILE_SPECIFIER`, `PROVISIONING_PROFILE`,
`PROVISIONING_PROFILE_REQUIRED`, `CODE_SIGN_ENTITLEMENTS`,
`OTHER_CODE_SIGN_FLAGS`, `ENABLE_HARDENED_RUNTIME`, `SDK_NAME` (else
`PLATFORM_NAME`), `SDK_VARIANT`, `PRODUCT_TYPE`, `MACH_O_TYPE`.
Simulator SDKs are always signed ad hoc (swift-build's rule). The
identity and profile are chosen by `ProvisioningResolver` (signing.md
§2–§4). `ProductSigner(environment:)` takes a `ProductSigningEnvironment`
(identities, profiles, private keys); `.user()` is the user's: the
keychain (macOS, signed by `/usr/bin/codesign`) and Ycode's identity
store (both platforms; Linux only has the store). The step never throws.

### 2. Builds that sign on their own: swift-build's tasks run Ycode's signer

`YcodeBuild.CodesignHook` (`ycode/Sources/YcodeBuild/CodesignHook.swift`):
with `YCODE_CODE_SIGNER=ycode` (setting or environment; the default on
Linux) both swift-build paths (`SwiftBuildEngine` for the IDE and
`ycode build --engine swift-build`, and `ycodebuild`) set `CODESIGN` to a
wrapper that runs `ycode codesign "$@"`. `ycode codesign` accepts
codesign's own arguments (`CodesignCompatibility`): `--force --sign
<-|SHA-1|name> [--entitlements x.xcent] [-o runtime] [--timestamp=none]
[--generate-entitlement-der] [--preserve-metadata=…] <path>`, plus
`--verify` and `--display`. So on Linux a simulator build **with signing
allowed** is signed ad hoc with its `get-task-allow` entitlement and
swift-build links the simulated entitlements into `__TEXT,__entitlements`
as on the Mac.

**Changed after the contract commit (additive):** swift-build plans a
`/usr/bin/derq` task (entitlements to DER, a fixed path) in every signing
build, so on Linux a build that allows signing fails ("Unable to spawn
process '/usr/bin/derq'"). Where that tool is missing (or with
`YCODE_SIGN_AFTER_BUILD=YES`) `SwiftBuildEngine` now uses
`YcodeBuild.PostBuildSigning` (`ycode/Sources/YcodeBuild/PostBuildSigning.swift`):
1. It resolves each executable target's simulated entitlements before the
   build (`ProductSigner.resolve`, new) and links them through
   `LD_ENTITLEMENTS_SECTION`.
2. It builds with `CODE_SIGNING_ALLOWED=NO`.
3. It signs each product with `ProductSigner` after a successful build.

The Sign rows and issues join the build's, and a signing error fails the
build. `CodesignHook` is still the route where swift-build can sign
(macOS with `YCODE_CODE_SIGNER=ycode`).

For B7-E2E: build the iOS app on the Thor **without**
`CODE_SIGNING_ALLOWED=NO` (`ycode/scripts/ycode-ios-build-linux` passes
it today; drop it, or pass `CODE_SIGNING_ALLOWED=YES` after it, which
wins). Check the result with `ycode codesign --verify <app>`. Nothing else
changes for callers: `ycode build --engine swift-build` and the Linux IDE
sign on their own. The ycode-swb helper is not involved in this route.

### 3. The Sign step in the build log

Both paths produce xcodebuild-form lines, which `ReportModel` already
turns into a "Signing" group with a "Sign <product>" row on both IDEs:

```
CodeSign /…/Products/Debug-iphonesimulator/Demo.app (in target 'Demo' from project 'Demo')
    cd /…/Demo
    
    Signing Identity:     "Sign to Run Locally"
    
    ycode codesign --force --sign - --entitlements Demo.app.xcent --generate-entitlement-der /…/Demo.app
```

`SwiftBuildMessageReader` emits the first line and the task's command
for swift-build's CodeSign tasks; `ProductSigner` returns all of them
in `logLines`. Signing errors and warnings are `issue` events (swift-build)
or `SigningIssue`s (ProductSigner), with signing.md §7's texts.

### 4. Identities on Linux: `YcodeCodeSigner.YcodeIdentityStore`

`ycode/Sources/YcodeCodeSigner/IdentityStore.swift`, public index
`ycode/Sources/YcodeSigning/IdentityIndex.swift`.
`YcodeIdentityStore.user().importPKCS12(data, password:)`,
`.identities()`, `.remove(hash)`, `.signer(for: hash)`. Folder:
`YCODE_SIGNING_STORE`, else `~/.local/share/Ycode/Signing`. On Linux
`SigningEnvironment.user()` (and so `ycode-swb`'s provisioning answers)
lists these identities. Where the key lives and why: §Decisions.

## Contract commit

`36334a11` — B7-SIGNBUILD contract: ProductSigner, codesign-compatible
`ycode codesign` + CodesignHook, Ycode's identity store, Sign rows from
swift-build tasks. Later commits keep these names and shapes.

## What works

- **Linux simulator builds are signed as a build step.** Example on the
  Thor: the iOS App template "SignDemo", with an entitlements file that
  uses `$(AppIdentifierPrefix)` and an app group. It is built with
  `ycode/scripts/ycode-ios-build-linux … CODE_SIGNING_ALLOWED=YES
  DEVELOPMENT_TEAM=YCODETEST1 CODE_SIGN_ENTITLEMENTS=…`. The result:
  - BUILD SUCCEEDED;
  - one Sign row ("Sign to Run Locally");
  - `ycode codesign --verify` gives "valid on disk";
  - `--display` shows `Flags=0x2 (adhoc)` and `get-task-allow`;
  - the executable carries `__TEXT,__entitlements` with
    `application-identifier`, `com.apple.developer.team-identifier`,
    `keychain-access-groups` and `com.apple.security.application-groups`,
    all expanded (`YCODETEST1.org.ycode.signbuild.SignDemo`).
- **Device signing** of a built product (identity, profile,
  `embedded.mobileprovision`, nested code inside out, `OTHER_CODE_SIGN_FLAGS`,
  hardened runtime): `ProductSigner`, tested on synthetic bundles. On the
  Mac, `codesign --verify` accepts the output.
- **The Sign row and signing issues** in the build log on both IDEs.
  Both engines write xcodebuild's form, which `ReportModel` already groups
  under "Signing".
- **The Signing & Capabilities boxes** on both IDEs come from the real
  resolver. Without an identity the Status row is the resolver's error,
  shown red. With an identity and a matching profile the box shows the
  certificate's name and "Ycode Managed Profile".
- **Settings › Accounts** on both IDEs (merged with B7-AUTOPROV's teams
  card by B7-ACCOUNTS; see the section below):
  - "Manage Certificates…" opens a sheet (Name, Team, Expires,
    Location; + ▸ "Import from File…" imports a `.p12` with a secure
    password prompt, and with an account that has a team + ▸ Apple
    Development / Apple Distribution creates one through it; − remove;
    where imports go; Done).
  - "Import Profiles…", next to "Download Manual Profiles", installs
    profiles where the resolver looks.

## How to run

```
# Linux (the Thor): sign while building for the simulator
YCODE_SWB=… YCODE_USER_SDK=~/ycode-data/user-sdk YCODE_LD64=<ld64.lld> \
  ycode/scripts/ycode-ios-build-linux App.xcodeproj App <derived> CODE_SIGNING_ALLOWED=YES
ycode codesign --verify <derived>/Products/Debug-iphonesimulator/App.app
ycode codesign --display <derived>/Products/Debug-iphonesimulator/App.app

# Mac: the focused tests
swift build --build-tests --scratch-path <scratch>
swift test --skip-build --scratch-path <scratch> --filter 'ProductSigningTests|IdentityStoreTests|CodesignCompatibilityTests|ProductSigningCodesignTests|SignBuildStepTests|SigningStatusTests|SigningIdentitiesPageTests|SignStepLogTests|SigningCertificatesSheetTests'
# Mac screenshots of the sheet, the Accounts rows and the Signing tab
YCODE_SIGNBUILD_SHOTS=<folder> swift test --skip-build … --filter SigningCertificatesSheetTests

# Linux IDE walk (headless Weston): YCODE_IDE_B7SIGNBUILD=<prefix>, see ShellDriver+B7SignBuild.swift
```

## Tests

- Mac, focused (`--filter` as above plus `SigningTests`, `CodeSignerTests`,
  `SigningTrademarkTests`): 94 tests in 22 suites pass. This includes
  `codesign --verify` accepting the step's output on a self-signed test
  identity made in the test (`ProductSigningCodesignTests`,
  `CodesignVerificationTests`).
- Linux (the Thor), full suite: 42 runs, 3514 tests. Two failures:
  - `SwiftBuildMessageReaderTests.invocationArguments` was caused by both
    signing routes adding overrides. Fixed: the engine now chooses one
    route.
  - `CLIAgentTests.exitWithoutEventsExplainsSignIn` hit "Text file busy"
    in a `--parallel` run, a race between writing and running a tool
    script.
  Both pass on a rerun of the affected suites plus the signing suites.
  After the last text changes, the signing suites passed again on the
  Thor (95 tests, including `ResolverTests`, whose Linux expectation now
  names Ycode's identity store).
- Mac, after the status-row fix (the Status text was cut off on macOS;
  the label now wraps at the width it gets, and the test checks that the
  whole message fits): 47 tests in the signing UI, IDE-core, resolver and
  build-step suites pass.
- Mac, full `YcodeUITests` (under the full-suite lock): 1115 tests in
  262 suites, plus 6 more. `test-run-check.py` with the `swift test list`
  output reports "every run finished and every suite ran". Five tests
  outside signing failed under load: `aDeviceYcrunBootedIsRunning…`,
  `anAgentsEditIsAProposal…`, `runtimeVersionFromPathPlistAndDefaults`
  (300 s limit), `slideFramesLeaveTheWholeLayoutForTheEnd` and
  `typingAnOpeningParenthesisAfterAType…`. Each passes when rerun alone.
- Linux IDE walk (`YCODE_IDE_B7SIGNBUILD`, headless Weston): every check
  "yes", "b7signbuild: ok", and the `.p12` password never appears in
  the log.
- Linux simulator build of SignDemo, signed and verified (see "What
  works").
- Not run: installing and launching SignDemo on a Ycode simulator. That
  is the next link of the chain (B7-E2E). The Thor was loaded (load
  average 40 to 140 on 14 cores) and a full simulator boot belongs to that
  workstream.

## Screenshots

In the workstream's scratch folder (not
committed):
- macOS, light and dark: `mac-<appearance>-accounts-signing`,
  `-certificates-empty`, `-certificates-password`, `-certificates`,
  `-signing-tab`.
- Linux: `linux-signing-none`, `linux-accounts`,
  `linux-certificates-empty`, `linux-certificates-password`,
  `linux-certificates-refused`, `linux-certificates`, `linux-profiles`,
  `linux-signing-resolved`, plus `linux-dark-accounts`,
  `linux-dark-certificates` and `linux-dark-signing-resolved`.

## Decisions

- **Linux signs after the build, not inside swift-build.** swift-build
  runs `/usr/bin/derq` (a fixed path) in every signing build, and Linux has
  no such tool. `PostBuildSigning` builds with signing off, links the
  simulated entitlements through `LD_ENTITLEMENTS_SECTION` (the setting
  swift-build uses for this), and then signs with `ProductSigner`. The
  ycode-swb helper is not involved, so no helper rebuild is needed. When
  `/usr/bin/derq` exists (macOS), swift-build signs itself, optionally
  through `CodesignHook`.
- **Default identity.** A target with no `CODE_SIGN_IDENTITY` (the
  template) signs with `-` on simulators and "Apple Development" on
  devices with automatic signing. swift-build's core default is empty;
  the value comes from the SDKs' default properties, which Ycode does not
  read.
- **Identity store on Linux** (`YcodeIdentityStore`):
  - The private key and chain are sealed with AES-256-GCM. The store key
    is kept in the Secret Service (`secret-tool`, the desktop's keyring)
    when a session bus and `secret-tool` exist, else in a 0600
    `store.key` file next to the store. That is the same protection as an
    `ssh` key in `~/.ssh`.
  - Why: a desktop Linux user gets keyring protection, and a headless
    build machine (like the Thor, which has no `secret-tool`) still works
    without a prompt.
  - The `.p12` password is used once and never stored or logged. The walk
    checks the log for it.
  - `YCODE_SIGNING_STORE_KEY=file|secret-service` overrides the choice.
- **macOS imports into the login keychain** (`SecPKCS12Import`, which on
  macOS writes to the default keychain). The sheet lists the keychain's
  code-signing identities. − is disabled for keychain items: Keychain
  Access removes them. Ycode's own PKCS #12 reader runs first, so a wrong
  password or a file that cannot sign gives the same text on both IDEs.
- **Status errors are red** (`xmark.octagon.fill` on macOS, the octagon
  glyph on Linux) and warnings yellow, as in the issue navigator. The
  reference shows only the no-team warning in that row, so Ycode-only
  states follow the HIG.

## Files owned

New:
- `ycode/Sources/YcodeCodeSigner/{ProductSigning,ProductSigningStep,IdentityStore,CodesignCompatibility}.swift`
- `ycode/Sources/YcodeSigning/IdentityIndex.swift`
- `ycode/Sources/YcodeBuild/{CodesignHook,PostBuildSigning}.swift`
- `ycode/Sources/YcodeIDECore/Project/SigningStatus.swift`
- `ycode/Sources/YcodeIDECore/Model/SigningIdentitiesPage.swift`
- `ycode/Sources/YcodeUI/App/SigningCertificatesSheet.swift`
- `ycode/Sources/ycode-ide/{SettingsPaneSigning,ShellDriver+B7SignBuild}.swift`
- Tests:
  - `ycode/Tests/YcodeCodeSignerTests/ProductSigningTests.swift`
  - `ycode/Tests/YcodeBuildTests/SignBuildStepTests.swift`
  - `ycode/Tests/YcodeIDECoreTests/SigningStatusTests.swift`
  - `ycode/Tests/YcodeUITests/SigningCertificatesSheetTests.swift`

The signing sections of the Signing & Capabilities tab, which this
workstream now owns:
- the signing box loop in `YcodeUI/Project/ProjectEditorTabs.swift`;
- `signingBox` in `ycode-ide/ProjectEditorTargetTabs.swift`;
- `signingBoxes` in `YcodeIDEShell/ProjectEditorShellModel+Tabs.swift`;
- `SigningBox` in `YcodeIDECore/Project/ProjectEditorReference.swift`
  (added `statusIsError`).

Small edits to files owned by B7-SIGNING:
- `YcodeSigning/BundleSigner.swift`: a public `SignedItem` init and a
  public `relativePath`;
- `YcodeSigning/ProvisioningResolver.swift`: `SigningEnvironment.user()`
  on Linux lists the store; the identity-source wording; the advice in
  both texts now points at Settings › Accounts (Manage Certificates,
  Import Profiles) on both IDEs;
- `YcodeCodeSigner/CodesignCLI.swift`: the codesign-compatible mode first.

## One-line hooks (in files others own)

| File | Where | What |
|---|---|---|
| `ycode/Package.swift` | after the `ycode` → `YcodeCodeSigner` line | `YcodeIDECore` and `YcodeIDECoreTests` += `YcodeSigning`, `YcodeCodeSigner` |
| `ycode/Package.swift` | next line | `YcodeBuild` += `YcodeCodeSigner`, `YcodeSettings` |
| `ycode/Sources/YcodeBuild/SwiftBuildEngine.swift` | the overrides in `invocation` | `+ CodesignHook.overrides(…)`; `PostBuildSigning` overrides; `signAfterBuild` on `Invocation`; the post-build signing block after swift-build exits; `signStep` in the reader |
| `ycode/Sources/YcodeXcodebuild/BuildActions.swift` | the overrides | `+ CodesignHook.overrides(…)` |
| `ycode/Sources/YcodeUI/App/SettingsPanes.swift` | end of `AccountsSettingsPane.build()` | `addSigningRows()` |
| `ycode/Sources/ycode-ide/SettingsPaneAccounts.swift` | after the account card's section | `SigningAccountsSection()` |
| `ycode/Sources/ycode-ide/ShellDriver.swift` | the switch list and the dispatch | `YCODE_IDE_B7SIGNBUILD` → `b7SignBuildWalk` |
| `ycode/Tests/YcodeBuildTests/SwiftBuildEngineTests.swift` | `invocationArguments` | ignore `CODE_SIGNING_ALLOWED` (off macOS Ycode signs after the build) |
| `ycode/Tests/YcodeSigningTests/SigningTests.swift` | `manualProfileProblemsAreReported` | the expected text names `SigningEnvironment.identitySourceName` |

For B7-E2E: `ycode/scripts/ycode-ios-build-linux` passes
`CODE_SIGNING_ALLOWED=NO`. Append `CODE_SIGNING_ALLOWED=YES` (it wins) or
drop the NO from the script.

## B7-ACCOUNTS: one Accounts pane

Settings › Accounts had two overlapping parts: B7-AUTOPROV's teams card
with its own Manage Certificates (+ created a certificate through the
account), and B7-SIGNBUILD's two rows under it (Manage Certificates…
for `.p12` files, Import Profiles…). They are now one card, the same on
both IDEs:

- Teams list (follows the selected account), status line.
- Refresh · · · Manage Certificates…
- · · · Download Manual Profiles · Import Profiles…

Refresh and Download Manual Profiles need a selected account. Manage
Certificates and Import Profiles work without one. There is one Manage
Certificates sheet (`SigningCertificatesSheetController`,
`SigningCertificatesSheetView`). Its + is a menu:
`SigningIdentitiesPage.addChoices(account:)` gives "Import from File…",
then Apple Development and Apple Distribution when the account has a
team. Those call `AccountsProvisioningState.createCertificate`. The
sheet shows the account's status line next to + and −. It also lists
the identities the account created, which are in Ycode's identity
store, also on macOS (`AccountIdentityLibrary`). Import Profiles' result
goes to the card's status line (`AccountsProvisioningState.report`).

After B7-APPLEID: the card serves both account kinds. Selecting an
Apple Account selects it in `AccountsProvisioningState`
(`select(account:teams:service:)`), so its teams are listed in this card
and Refresh, Download and the create items go through its
`ProvisioningService` (`AppleIDAccountProvider`), as a key's do. The
Apple Account card above (`AppleIDDetailsView`, `AppleIDTeamsSection`)
keeps the account's name and token note and no longer lists teams, so
the pane has one teams list. In tests, offline or dry runs the Apple
Account makes no service and the status line says to sign in again.

Removed: the rows (`addSigningRows`, `SigningAccountsSection`) and
B7-AUTOPROV's own sheet (`ManageCertificatesAlert`,
`ManageCertificatesSheet`, `AccountsProvisioningView.isCertificatesShown`).
The card is 226 points high (was 196) for the second button line. The
sheet's columns are 226/96/100/72 points so Location is no longer cut
off. `ProvisioningTexts.teamTitle` no longer repeats "(Personal Team)"
when an Apple personal team's name already ends in it.

Checks (2026-12-11, after merging B7-APPLEID 67393a8d):
- Mac: `swift test --skip-build --filter 'SigningTests|AccountsPaneShotTests|AccountsPageTests|SettingsPanesTests|B7AutoprovUITests|B7AutoprovTests|SigningCertificatesSheetTests|SigningIdentitiesPageTests|SigningStatusTests|AppleIDSheetTests|YcodeAppleIDTests'`:
  124 tests in 31 suites passed; `AutomaticProvisionerTests` 16 passed.
  Light and dark shots: accounts-pane, accounts-teams, manage-certificates,
  certificates*, appleid-*.
- Linux (the Thor, headless): `YCODE_IDE_B7SIGNBUILD` 24 checks,
  `YCODE_IDE_B7AUTOPROV` 14, `YCODE_IDE_B7APPLEID` 32, all "ok"; the
  `.p12` password appears 0 times in the log.
- The autoprov shots swap `AccountsProvisioningState.shared`, and other
  suites build Accounts panes in parallel, so take them with
  `--filter B7AutoprovUITests` alone. `accountsTeamsCard` now uses its own
  card on its own state and does not swap it.

## Candidates

- `ycode build` prints issues only with `--quiet`. Showing them at the end
  of a verbose run would help on the command line.
- On Linux the app template's `#Preview` fails to compile (no
  PreviewsMacros plugin). B7-E2E will hit this with the template.
- Device builds on Linux need an iPhoneOS SDK. Today a device product is
  signed with `ProductSigner` after it is built elsewhere.
- Keychain import is not exercised by tests. Doing so would touch the
  user's keychain search list. Owner: try it once by hand.
- Show general swift-build task rows (not only CodeSign) in the build log.
- The shared `libSDL3.so.0` in the Thor's Ycode data folder now needs
  glibc 2.43 (the Thor has 2.39), so `ycode-ide` runs headless without
  a window. The walk uses SDL 3.2 from a conda environment, as B7-E2E
  does.
- The Thor's system `ld64.lld` (`/usr/lib/llvm-18`) is gone. The B7
  agents use the rust toolchain's `rust-lld` as `ld64.lld`.

## Owner decisions

- Linux identity store key: Secret Service, else a 0600 key file.
  Alternatives: always ask for a store passphrase, or the file only.
- macOS: − in Manage Certificates does not delete from the keychain.
  Deleting from the keychain is irreversible, so it is left to Keychain
  Access.
