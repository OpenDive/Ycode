# B7-ARCHIVE: Product ▸ Archive for iOS, the Organizer and Distribute App

Beta 7 wave 2 workstream. Specs: `specs/ide/distribution.md` (this work),
`specs/ide/organizer.md`, `specs/xcodebuild/archive.md`, `specs/ide/signing.md`.
Clean room: built from those specs, Apple's public documentation
(distributing apps, `xcodebuild -help` export options, the App Store Connect
API's Build Uploads resources) and Ycode's own code.

## 1. What is in this branch

| Part | Where |
|---|---|
| `.ipa` writing and reading (ZIP with stored directories and deflated files; zlib loaded at run time) | `YcodeXcodebuild/ZipArchive.swift` |
| Every value taken from the spec and public docs (methods per platform, profile types, certificate kinds, messages, keys, endpoints, OPEN defaults) | `YcodeXcodebuild/DistributionValues.swift` |
| Export options: strict decoding, deprecated names, per-method echo (§5.2) | `YcodeXcodebuild/ExportOptions.swift` |
| Export pipeline: checks in the spec's order (§5.3), identity and profile choice (§6.3), the ad hoc test path (§5.4), entitlements (§6.2), re-signing nested code first, `Symbols/` and `SwiftSupport/` for App Store methods, `.ipa`, thinning outputs, `manifest.plist`, `DistributionSummary.plist`, `ExportOptions.plist`, `Packaging.log`, the `.xcdistributionlogs` folder | `YcodeXcodebuild/ArchiveExport.swift` |
| App Store Connect: app lookup, taken build numbers and the next one, local checks (§8.3), package checks, upload through the Build Uploads API (reserve, parts, commit with MD5, state polling) | `YcodeXcodebuild/AppStoreConnectDistribution.swift` |
| `--dry-run` transport and the stored-key lookup for the command line | `YcodeXcodebuild/AppStoreConnectDryRun.swift` |
| `ycodebuild -exportArchive` for iOS archives (§9); archive `SigningIdentity`/`Team` from the signature; flat-bundle application properties | `YcodeXcodebuild/Archives.swift` |
| Distribute App / Validate App: the pages, options and blockers (`DistributionFlow`), the run (`DistributionRunner`: review, export, upload, validation), Organizer comment and Trash actions, Product ▸ Archive's command (`ArchiveCommand`), the walks' throwaway identity and in-memory App Store Connect (`DistributionWalkSupport`) | `YcodeIDECore/Distribution/` |
| macOS: the sheet (720 × 500, one page per step) and the Organizer's Validate App, editable comment, Delete Archive… | `YcodeUI/Window/DistributeAppSheetController.swift`, `OrganizerController.swift` |
| Linux: the same sheet in SwiftUI (OpenViews), the Organizer's buttons, comment field, Delete Archive… and its confirmation; Product ▸ Archive | `ycode-ide/OrganizerViewDistribute.swift`, `OrganizerWindow.swift`, `YcodeIDEShell/DistributionShellModel.swift`, `OrganizerShellModel.swift`, `ShellAppModel+Archive.swift` |
| Linux walk (`YCODE_IDE_B7ARCHIVE=<prefix>`) | `ycode-ide/ShellDriver+B7Archive.swift` |

## 2. Command line

Export (any iOS method; the ad hoc test path needs no identity):

    ycodebuild -exportArchive -archivePath Sample.xcarchive -exportPath out \
        -exportOptionsPlist options.plist

`options.plist` for a local test export with no Apple identity:

    method = release-testing; signingStyle = manual;
    teamID = ABCDE12345; signingCertificate = "-";

Identities for `-exportArchive`: the macOS keychain (unless
`YCODE_EXPORT_NO_KEYCHAIN` is set), and PKCS #12 files listed in
`YCODE_EXPORT_P12` (`:`-separated; password in `YCODE_P12_PASSWORD` or the
file named by `YCODE_P12_PASSWORD_FILE`). Profiles: the installed profile
folders, or `YCODE_PROVISIONING_PROFILES`.

Upload (App Store Connect; an explicit user action, the only path that
talks to Apple):

    ycodebuild -exportArchive -archivePath Sample.xcarchive -exportPath out \
        -exportOptionsPlist upload.plist \
        -authenticationKeyPath AuthKey_KEYID.p8 \
        -authenticationKeyID KEYID -authenticationKeyIssuerID ISSUER-UUID

`upload.plist`: `method = app-store-connect; destination = upload;`
(add `teamID` when the archive is unsigned). Without the three
`-authenticationKey*` options, the key added in Settings ▸ Accounts is
used (`YCODE_ASC_KEY_ID` picks one of several).

Add `--dry-run` to print every request the upload would send (method, URL,
headers with the token hidden, JSON bodies, part sizes) with made-up
answers; nothing is sent and no key is needed.

Progress lines of an upload: `App record: …`, `Builds uploaded for <v>: …`,
`Uploading <App>.ipa (<n> bytes)`, `Reserved build upload <id> …`,
`Reserved file <id>: … in <n> parts`, `Sent part i of n (bytes a–b)`,
`Committed <App>.ipa (MD5 …)`, `Processing state: PROCESSING|COMPLETE|FAILED`,
then `Uploaded <Name> (<v> (<b>)) to App Store Connect: build upload <id>, <state>`.

## 3. How to upload to TestFlight

Ycode signs in to Apple only with an App Store Connect API key; never an
Apple ID. Before the first upload, create on Apple's side (Apple Developer
account and App Store Connect, in a web browser):

1. **App ID (bundle identifier)**: Certificates, Identifiers & Profiles ▸
   Identifiers ▸ +, App IDs, an explicit bundle ID equal to the app's
   `PRODUCT_BUNDLE_IDENTIFIER`.
2. **App record**: App Store Connect ▸ Apps ▸ + ▸ New App, platform iOS,
   the bundle ID from step 1, any name and SKU. Ycode does not create app
   records (the upload stops with "App Store Connect has no app record").
3. **Distribution certificate**: Certificates ▸ + ▸ Apple Distribution.
   Make the CSR with Keychain Access (macOS) or `openssl req`, download the
   certificate, and have the identity (certificate + private key) in the
   keychain (macOS) or as a `.p12` for `YCODE_EXPORT_P12`.
4. **App Store provisioning profile**: Profiles ▸ + ▸ Distribution ▸ App
   Store Connect, the App ID from step 1 and the certificate from step 3.
   Download the `.mobileprovision` and put it in the profiles folder
   (`~/Library/Developer/Xcode/UserData/Provisioning Profiles`, or a folder
   named by `YCODE_PROVISIONING_PROFILES`).
5. **API key**: App Store Connect ▸ Users and Access ▸ Integrations ▸ App
   Store Connect API ▸ Team Keys ▸ +, role **App Manager** (Admin also
   works; Developer cannot upload builds). Download `AuthKey_<KEYID>.p8`
   once and note the key ID and the issuer ID. Add it in Ycode's Settings ▸
   Accounts or pass it with `-authenticationKey*`.

Then:

1. Archive for a device: `ycodebuild -project App.xcodeproj -scheme App
   -destination generic/platform=iOS archive` (or Product ▸ Archive with
   Any iOS Device). The build must be device-signed or unsigned
   (`CODE_SIGNING_ALLOWED=NO`); export re-signs it.
2. Dry run: the upload command of §2 with `--dry-run`. Check the app
   lookup, the build number and the part sizes.
3. Upload: the same command without `--dry-run`. With
   `manageAppVersionAndBuildNumber` (default YES) Ycode raises
   `CFBundleVersion` in the package when App Store Connect already has the
   archive's build for that version.
4. The build appears in App Store Connect ▸ TestFlight after Apple's
   processing (the command polls the state for up to five minutes).
   `testFlightInternalTestingOnly` cannot be set through the public API
   (spec §8.2): mark the build internal-only on the web if wanted.

## 4. In the IDEs

Product ▸ Archive builds the scheme with ycodebuild's archive action and
opens the Organizer on the new archive (a failure is an "Archive failed: …"
issue). On macOS the project's SDK decides (an iOS app archives for Any iOS
Device). On Linux the swift-build engine builds with the user's own SDK copy
(`YCODE_USER_SDK`, the recipe of `scripts/ycode-ios-build-linux`): for Any
iOS Device when the copy has `iPhoneOS.platform`, else for Any iOS
Simulator Device. Such an archive exports, but App Store Connect does not
take it. The Linux build passes `CODE_SIGNING_ALLOWED=NO` (signing happens
at export), `STRIP_INSTALLED_PRODUCT=NO` and an empty `INSTALL_MODE_FLAG`
(the host's `strip` does not read Mach-O and its `chmod` has no `-H`).

The Organizer shows `iOS App Archive` (and the other types of §3) as Type.
Distribute App and Validate App are enabled for iOS-family archives. The
comment can be edited in place (it is written to the archive's Info.plist
as `Comment`). Delete Archive… (row menu) asks first, then moves the
archive to the Trash (macOS Trash; on Linux the freedesktop.org Trash,
`$XDG_DATA_HOME/Trash`).

Distribute App opens a sheet. The method list has App Store Connect,
TestFlight Internal Only, Release Testing, Enterprise (only when an
in-house profile is installed), Debugging and Custom. The presets go
straight to the review. Custom adds these pages: method, destination (App
Store Connect only), options (App Store Connect: symbols, version and build
management, TestFlight internal only; others: thinning, the
over-the-air manifest with https URLs, strip Swift symbols) and re-sign
(automatic, or a certificate of the method's kind). The review page lists
each signed item: bundle ID, version, certificate, team, profile and
entitlements. The progress page shows the run's lines. The result page has
Show in Finder/Files for exports. Validate App starts at re-sign, and its
checks are local (§8: there is no public validation endpoint). Exports go
to `<Name> <yyyy-MM-dd HH-mm-ss>` in the chosen folder. Uploads use the key
from Settings ▸ Accounts. Without a key, Next is disabled and says why. An
unsigned archive is signed for the one team the user's identities belong
to.

## 5. Proof and status

End to end on the Mac (`ycodebuild`, a scratch `HOME`, the HostPhone
sample):

1. `ycodebuild archive -scheme HostPhone -destination generic/platform=iOS
   CODE_SIGNING_ALLOWED=NO` writes the archive under
   `~/Library/Developer/Xcode/Archives/<date>/` (`ArchiveVersion` 2,
   `ApplicationProperties` with an empty `SigningIdentity` and `Team`, an
   arm64 Mach-O app).
2. `-exportArchive` with method `release-testing` and `signingStyle`
   `manual` without an identity takes the ad hoc test path (§5.4). The
   folder has `DistributionSummary.plist`, `ExportOptions.plist`,
   `HostPhone.ipa`, `Packaging.log`. The `.ipa` holds `Payload/HostPhone.app/`
   with `_CodeSignature/CodeResources`, and `codesign --verify --deep
   --strict` accepts the extracted app (`Signature=adhoc`).
3. The same export with a self-signed TEST identity (`Apple Distribution:
   Ycode Test (TESTTEAM01)`, a PKCS #12 made for the run, given with
   `YCODE_EXPORT_P12`) and a plain-plist ad hoc profile
   (`YCODE_PROVISIONING_PROFILES`): `codesign` accepts the app
   (`TeamIdentifier=TESTTEAM01`, entitlements
   `application-identifier` and `com.apple.developer.team-identifier`), the
   package has `embedded.mobileprovision`, and `DistributionSummary.plist`
   names the certificate, profile and team.
4. `--dry-run` with method `app-store-connect`, destination `upload`, on a
   copy of the archive whose Info.plist has `CFBundleIcons` and
   `ITSAppUsesNonExemptEncryption` (HostPhone has neither): the seven
   requests are printed (app lookup, build numbers, `buildUploads`,
   `buildUploadFiles`, the part, the commit with MD5, the state poll) and
   nothing is sent. The local checks stop an app without an app icon or
   `ITSAppUsesNonExemptEncryption` first, as §8.3 says.

On Linux (the Thor), Product ▸ Archive of HostPhone succeeds with the user's
SDK copy (a simulator archive, see §4), `-exportArchive` writes the same
folder, and the walk (`YCODE_IDE_B7ARCHIVE`) goes through the Organizer, the
comment, every Distribute App page of the Custom method, the export folder,
the App Store Connect review and upload (in memory) and Validate App, in
light and dark.

Limits:

- Linux archives are simulator builds while the SDK copy has no
  `iPhoneOS.platform`; their binaries are not stripped (the host `strip`
  does not read Mach-O).
- Apps that use `#Preview` do not archive on Linux: the macro plug-in
  (`PreviewsMacros`) is not part of the SDK copy.
- Validate App checks locally only. The public API has no validation
  endpoint (§8).
- On the Thor's SDL 3.2 build, popup windows (the row menu) do not open, so
  the walk takes Delete Archive… through the model's action and checks that
  it asks first.
- The export's `.xcdistributionlogs` folder goes to the temporary folder, as
  `xcodebuild` does; tests and walks put it in their own folder
  (`ArchiveExporter.logsDirectory`, `DistributionRunner.logsDirectory`).

Tests: `ArchiveExportTests`, `ZipArchiveTests`, `ExportOptionsTests`,
`AppStoreConnectUploadTests` (YcodeXcodebuildTests), `DistributionFlowTests`
(YcodeIDECoreTests), `B7ArchiveShellTests` (YcodeIDEShellTests),
`B7ArchiveUITests` (YcodeUITests, macOS; screenshots of each page in light
and dark). The Linux walk is `YCODE_IDE_B7ARCHIVE=<prefix>` with
`YCODE_USER_SDK` set; it writes `<prefix>-*.png`.
