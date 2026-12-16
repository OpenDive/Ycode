# Distribution: Product ▸ Archive for iOS and Distribute App

Ycode modules: `YcodeUI` (`Organizer`, `OrganizerController`, a new
`DistributeAppSheet`), `YcodeXcodebuild` (`Archives`, `-exportArchive`),
`YcodeSigning` (re-signing, profiles). This spec extends
`specs/ide/organizer.md` (Archives list, the macOS Copy App method) and
`specs/xcodebuild/archive.md` (the archive action, the `.xcarchive`
bundle, the `-exportArchive` checks for macOS). It does not repeat them.
Signing rules (identities, kinds, profiles) are in `specs/ide/signing.md`.

Scope: iOS and iPadOS application archives. The same sheet serves
tvOS, visionOS and watchOS archives with other method sets (§4.4); macOS
methods stay as `organizer.md` describes.

## 1. Product ▸ Archive for an iOS app

- Destination: the generic device `generic/platform=iOS` ("Any iOS
  Device (arm64)"). With a simulator selected as run destination,
  Product ▸ Archive still archives for the generic device (OPEN: whether
  the reference shows the destination menu change; default: archive for
  the generic device without changing the selected run destination).
- Configuration, build locations, archive path and naming: as
  `archive.md` §1–§3; the SDK is `iphoneos`.
- Signing: a device build of an application needs a provisioning profile.
  With `CODE_SIGN_IDENTITY = -` and no team, the archive fails before
  compiling with the error `"<Target>" requires a provisioning profile.
  Enable development signing and select a provisioning profile in the
  Signing & Capabilities editor.` (in target … from project …) and
  `** ARCHIVE FAILED **`, exit 65. Ad hoc signing cannot make an iOS
  archive. With `CODE_SIGNING_ALLOWED=NO` the archive succeeds and the
  app is unsigned (no `_CodeSignature`).
- Normal (team) archives are signed with the development identity of the
  team (automatic signing) or the configured identity and profile
  (manual). Distribution re-signs (§6), so the archive's own signature is
  never what ships.

## 2. The iOS `.xcarchive`

    <name>.xcarchive/
        Info.plist
        Products/Applications/<App>.app     the app as built (DSTROOT contents)
        dSYMs/<App>.app.dSYM                one dSYM per binary with debug info
                                            (app, app extensions, embedded frameworks)
        SwiftSupport/iphoneos/*.dylib       only when Swift runtime libraries were
                                            copied into the app (old deployment targets)
        SCMBlueprint/                       OPEN (Xcode GUI archives of a git
                                            working copy); Ycode: not written

- The app inside contains what the build produced: executable,
  `Info.plist`, `PkgInfo`, `Assets.car`, the flattened app icon PNGs
  (`AppIcon60x60@2x.png`, `AppIcon76x76@2x~ipad.png`), `Frameworks/`,
  `PlugIns/`, `embedded.mobileprovision` (signed builds) and
  `_CodeSignature/`.
- A dSYM is `Contents/Info.plist`, `Contents/Resources/DWARF/<binary>`,
  and `Contents/Resources/Relocations/<arch>/<binary>.yml`.
- `SwiftSupport/`: comes from the archive build setting
  `SWIFT_STDLIB_TOOL_UNSIGNED_DESTINATION_DIR` (`archive.md` §2). With an
  iOS 12.2 or later deployment target no Swift library is copied and the
  folder is absent (observed for a 27.0 target). Xcode 27.1 accepts iOS
  deployment targets 15.0 to 27.1 only (below that the build fails: `The
  iOS deployment target 'IPHONEOS_DEPLOYMENT_TARGET' is set to <v>, but
  the range of supported deployment target versions is 15.0 to 27.1.x.`),
  so new archives practically never have `SwiftSupport/`; Ycode copies it
  to the IPA when an older archive has it.
- `Info.plist`: the keys of `archive.md` §3, identical in shape for iOS:
  `ArchiveVersion` 2, `CreationDate`, `Name`, `SchemeName`,
  `ApplicationProperties` = `ApplicationPath` (`Applications/<App>.app`),
  `Architectures` (`[arm64]`), `CFBundleIdentifier`,
  `CFBundleShortVersionString`, `CFBundleVersion`, `SigningIdentity`,
  `Team`.
  - `SigningIdentity`: the common name of the certificate the app was
    signed with (for example `Apple Development: <Name> (<ID>)`); empty
    for unsigned apps. `Team`: the 10-character team identifier of that
    certificate; empty when unsigned.
    OPEN: exact source of both for a real signature; default as stated.
  - `IconPaths` (array of paths relative to `Products/`, for example
    `Applications/<App>.app/AppIcon60x60@2x.png`): OPEN. Not written by
    `xcodebuild archive` 27.1 even for an app with an icon. Default: Ycode
    does not write it and reads the icon from the app's
    `CFBundleIcons`/`CFBundlePrimaryIcon` when present.
  - `Comment` (string): OPEN, as in `organizer.md`. Default: written by
    the Organizer when the user edits the comment.
  - `Distributions`/status history: OPEN. Default: not stored; status is
    per session (`organizer.md`).

## 3. Organizer for iOS archives

Adds to `organizer.md`:

- Type column/detail: `iOS App Archive` (for `CFBundleSupportedPlatforms`
  `iPhoneOS` in the app's `Info.plist`). Other platforms: `tvOS App
  Archive`, `visionOS App Archive`, `watchOS App Archive` (OPEN wording;
  default as given).
- Buttons in the detail pane: **Distribute App** and **Validate App**.
  Both are enabled only for an archive that holds exactly one top-level
  application.
- Status after a session action: `Uploaded`, `Exported`, `Validated`
  (OPEN wording; default as given).
- **Download Debug Symbols** (for archives whose dSYMs are held by App
  Store Connect): OPEN; not offered by Ycode.

## 4. The Distribute App sheet

A sheet over the Organizer with a page header, a content area, and
**Cancel** / **Back** / **Next** (or **Distribute**, **Export**, **Upload**
on the final page). The first page is "Select a method for distribution".

### 4.1 Method list (iOS archive)

Each row is an icon, a title and a one-line description. Selecting a
preset and pressing **Distribute** runs it with the preset's options and
automatic signing; no further pages except the summary.

| Row | Export options it implies | Description (paraphrase) |
|---|---|---|
| App Store Connect | `method app-store-connect`, `destination upload`, `uploadSymbols YES`, `manageAppVersionAndBuildNumber YES`, `stripSwiftSymbols YES`, `signingStyle automatic` | Upload for TestFlight (internal and external) and App Store submission |
| TestFlight Internal Only | same as App Store Connect plus `testFlightInternalTestingOnly YES` | Upload a build only the team can test; it can never be submitted |
| Release Testing | `method release-testing`, `destination export`, `thinning <none>`, `signingStyle automatic` | Export a distribution-signed IPA for registered devices |
| Enterprise | `method enterprise`, `destination export` | Export an in-house signed IPA; only listed for teams in the Apple Developer Enterprise Program |
| Debugging | `method debugging`, `destination export` | Export a development-signed IPA for the team's registered devices |
| Custom | (no preset) | Choose every option (§4.2) |

- The App Store Connect row was titled "TestFlight & App Store" in Xcode
  15; Ycode uses the 27.1 names above.
- Enterprise row visibility: OPEN. Default: shown only when the selected
  team is an enterprise team (an In House profile or an enterprise
  account is known); otherwise hidden.
- A preset page shows nothing for options it fixes; to change one, the
  user picks Custom.

### 4.2 Custom

Pages in order; **Back** returns to the previous page and keeps choices.

1. **Method**: App Store Connect, Release Testing, Enterprise (same
   visibility rule), Debugging. (The older names App Store, Ad Hoc,
   Development map to these.)
2. **Destination** (App Store Connect only): **Upload** ("Upload your app
   to App Store Connect") or **Export** ("Sign and export without
   uploading"). Other methods always export.
3. **Options** (§4.3).
4. **Re-sign**: **Automatically manage signing** (default when the archive
   was signed automatically) or **Manually manage signing** (default when
   it was signed manually). Manual shows one row per signable item (the
   app, each extension, each embedded app such as a watch app): bundle
   name and identifier, a **Distribution certificate** popup (identities
   of the team of the right kind, §6.3; ad hoc signing is not offered
   in the GUI) and a **Provisioning profile** popup (installed profiles of
   the team whose app identifier matches and whose type matches the
   method, §6.3; plus "Download Profile…" OPEN, not offered by Ycode).
   Automatic needs an account that can create profiles; without one the
   page shows the error and **Next** stays disabled (Ycode: §8.4).
5. **Review** (summary): one disclosure block per item: name, bundle
   identifier, version (build), certificate (type and name), team (name
   and ID), provisioning profile (name; an arrow reveals the profile file
   in Finder), entitlements (key/value list), and the options chosen
   (symbols, thinning, manifest). The final button is **Upload** or
   **Export**.
6. **Progress**: a progress bar with the current step ("Packaging…",
   "Signing…", "Uploading…"; OPEN wording) and **Cancel**.
7. **Result**: for export, a save panel picks the parent folder first;
   the export folder is named `<Name> <yyyy-MM-dd HH-mm-ss>` inside it
   (OPEN: exact format; default as given) and the page says the export
   finished with **Show in Finder** and **Done**. For upload, the page
   says the app was uploaded, with a link to App Store Connect's build
   page and **Done**. On failure, the page lists the errors (one row per
   error with its recovery text) and offers **Show Logs** (opens the
   distribution log folder, §7.6).

### 4.3 Options pages

| Method | Options shown (check boxes unless noted) | Export option |
|---|---|---|
| App Store Connect | Upload your app's symbols to receive symbolicated reports from Apple | `uploadSymbols` (default on) |
| | Manage Version and Build Number | `manageAppVersionAndBuildNumber` (default on) |
| | Strip Swift symbols | `stripSwiftSymbols` (default on) |
| | TestFlight internal testing only | `testFlightInternalTestingOnly` (default off) — OPEN whether this box is on the Custom page; default: shown |
| Release Testing, Enterprise, Debugging | App Thinning popup: None; All compatible device variants; one entry per device model | `thinning` (`<none>`, `<thin-for-all-variants>`, a model identifier) |
| | Include manifest for over-the-air installation | `manifest` (§7.5); when checked, a sheet "Distribution manifest information" asks Name, App URL, Display Image URL, Full Size Image URL (all HTTPS) |
| | Strip Swift symbols | `stripSwiftSymbols` |
| | iCloud container environment popup (only when the app has the iCloud container entitlement): Development, Production | `iCloudContainerEnvironment` |
| | On Demand Resources (only when the app has asset packs): embed in app, or host at a base URL field | `embedOnDemandResourcesAssetPacksInBundle`, `onDemandResourcesAssetPacksBaseURL` |

Bitcode options (Rebuild from Bitcode, Include bitcode, `compileBitcode`,
`uploadBitcode`) no longer exist in 27.1; Ycode does not show them and
ignores the keys (§5).

### 4.4 Other platforms (method sets)

The method set depends on the archive's platform. Observed set for iOS
(from the `-exportArchive` error, §5.3): `app-store-connect`,
`release-testing`, `enterprise`, `debugging`, `validation`. Defaults for
others: tvOS and visionOS same set; watchOS-only apps `app-store-connect`
and `release-testing`, `enterprise`, `debugging` (OPEN); macOS:
`app-store-connect`, `developer-id`, `debugging`, `mac-application`,
`validation` (OPEN beyond `organizer.md`).

### 4.5 Validate App

**Validate App** runs `method validation` with `destination upload`
(§5.3): the archive is packaged as for App Store Connect, then sent to
Apple for checks without creating a build. Pages: method (single row
"Validate"), re-sign (as §4.2 step 4), review, progress, result (a
success page, or the list of issues each with its message). If App Store
Connect has no app record for the bundle identifier, the reference offers
to create one (name, bundle ID). Ycode: §8.3.

## 5. Export options property list

### 5.1 Keys

Types are property-list types. "Echo" says whether the key is written
back into the export folder's `ExportOptions.plist` (§7.2).

| Key | Type | Values / default | Applies to | Echo |
|---|---|---|---|---|
| `method` | string | `app-store-connect`, `release-testing`, `enterprise`, `debugging`, `developer-id`, `mac-application`, `validation`; deprecated aliases `app-store`, `ad-hoc`, `development`; default `debugging` | all | yes (the new name) |
| `destination` | string | `export`, `upload`; default `export` | all; `upload` only for `app-store-connect` and `validation` (the only value for `validation`) | yes |
| `teamID` | string | 10-character team ID; default the team of the archive's signature | all | yes |
| `signingStyle` | string | `automatic`, `manual`; default: how the archive was signed | all | yes when given |
| `signingCertificate` | string | full name, SHA-1, or a selector: `Apple Development`, `Apple Distribution`, `Developer ID Application`, `iOS Developer`, `iOS Distribution`, `Mac App Distribution`, `Mac Developer`; also `-` (ad hoc, Ycode test path §5.4) | manual | yes when given |
| `installerSigningCertificate` | string | name, SHA-1, or `Developer ID Installer`, `Mac Installer Distribution` | macOS `.pkg` exports | when given |
| `provisioningProfiles` | dictionary | bundle identifier, or path relative to `Products/`, → profile name or UUID | manual | when given |
| `uploadSymbols` | bool | default YES | `app-store-connect` | yes |
| `manageAppVersionAndBuildNumber` | bool | default YES | `app-store-connect` | yes |
| `testFlightInternalTestingOnly` | bool | default NO | `app-store-connect` | yes |
| `generateAppStoreInformation` | bool | default NO | `app-store-connect` | yes |
| `stripSwiftSymbols` | bool | default YES | iOS-family methods | yes (see §5.2) |
| `thinning` | string | `<none>` (default), `<thin-for-all-variants>`, or a device model identifier (`iPhone17,1`, `iPad16,3-A`, `RealityFamily22,1`, `MacFamily20,1`, …) | non-App Store iOS methods | yes |
| `manifest` | dictionary | `appURL`, `displayImageURL`, `fullSizeImageURL`, plus `assetPackManifestURL` with ODR | non-App Store iOS methods | yes |
| `iCloudContainerEnvironment` | string | `Development`, `Production`; default by profile type | apps with CloudKit | only when the entitlement exists (OPEN; not echoed for an app without it) |
| `embedOnDemandResourcesAssetPacksInBundle` | bool | default YES unless the base URL is given | non-App Store, ODR apps | OPEN |
| `onDemandResourcesAssetPacksBaseURL` | string | URL | non-App Store, ODR apps | OPEN |
| `distributionBundleIdentifier` | string | a bundle identifier inside the archive; default the top-level app | archives with several apps | not echoed when equal to the default |

Unknown keys are ignored (no error, not echoed). Keys of the wrong type
fail when the plist is read (§5.3, first row).

Defaults applied before validation (the full option set the exporter
works with, from the distribution log): `method debugging`,
`destination export`, `manageAppVersionAndBuildNumber YES`,
`uploadSymbols YES`, `testFlightInternalTestingOnly NO`,
`stripSwiftSymbols YES`, `generateAppStoreInformation NO`,
`thinning <none>`, `embedOnDemandResourcesAssetPacksInBundle YES`, and an
undocumented `raiseProfileSupportOptionalToRequired NO` (OPEN meaning;
Ycode accepts and ignores it).

### 5.2 Echo rules (`ExportOptions.plist` in the export folder)

The file is written in XML with the effective options, keys sorted:

- `app-store-connect`: `destination`, `generateAppStoreInformation`,
  `manageAppVersionAndBuildNumber`, `method`, `signingCertificate`*,
  `signingStyle`*, `stripSwiftSymbols`, `teamID`,
  `testFlightInternalTestingOnly`, `uploadSymbols`.
- `release-testing`, `enterprise`, `debugging`: `destination`,
  `manifest`*, `method`, `signingCertificate`*, `signingStyle`*,
  `stripSwiftSymbols`, `teamID`, `thinning`.

(* only when given or resolved.) `stripSwiftSymbols` was echoed as YES
even when NO was given, for an app with no Swift libraries to strip
(OPEN: whether NO is kept for an app that has some; default: echo the
given value when the app embeds Swift libraries, else YES).
The deprecated method names are echoed as their new names (OPEN;
default as stated).

### 5.3 Validation and its messages

Each failure prints `error: exportArchive <message>` (then, on the next
line indented two spaces, a recovery suggestion when there is one) on
stderr, then `** EXPORT FAILED **` and a blank line on stdout; exit 70.
Checks in observed order:

| Check | Message | Recovery line |
|---|---|---|
| a value has the wrong type | `error: Couldn't load -exportOptionsPlist Failed to decode "<key>". Expected to decode Bool but found a string instead.` (no `exportArchive` prefix) | — |
| deprecated method name | not an error: a log line `Command line name "<old>" is deprecated. Use "<new>" instead.` | — |
| method not valid for the archive | `exportOptionsPlist error for key "method" expected one {app-store-connect, release-testing, enterprise, debugging, validation} but found <m>` (the set for the archive's platform) | — |
| destination not valid for the method | `exportOptionsPlist error for key "destination": expected one of {<set>}, but found <d>` with set `{upload, export}` (app-store-connect), `{upload}` (validation), `{export}` (others) | — |
| no team (no `teamID` and an unsigned archive) | `No Team Found in Archive` | `Use the Signing & Capabilities editor to assign a team to the targets and build a new archive.` |
| `signingStyle` not `automatic`/`manual` | `Unknown "signingStyle" specified <s>. Must be either automatic or manual.` | — |
| `thinning` not known | `exportOptionsPlist error for key "thinning": expected one of {<none>, <thin-for-all-variants>, <model identifiers…>}, but found <t>` | — |
| manual, profile named but not installed | `No "<profile type>" profiles for team '<team>' matching '<name>' are installed.` | `Install a profile (by dragging and dropping it onto Xcode's dock item) or specify a different profile in your Export Options property list.` |
| manual, named certificate not found | `No certificate for team '<team>' matching '<cert>' found` | `Specify a different signing certificate for "signingCertificate" in your Export Options property list.` |
| manual, default certificate not found | `No signing certificate "<kind>" found` | `No "<kind>" signing certificate matching team ID "<team>" with a private key was found.` |

- Profile types by method (iOS): `debugging` → `iOS App Development`,
  `release-testing` → `iOS Ad Hoc`, `app-store-connect` → `iOS App
  Store`, `enterprise` → `iOS In House`.
- Default certificate kind by method (iOS, manual, no
  `signingCertificate`): `debugging` → `iOS Development`; the others →
  `iOS Distribution`.
- When `provisioningProfiles` names a profile for the item, the profile
  is checked before the certificate.
- The `teamID` key alone supplies the team: the archive's `Team` in
  `Info.plist` is not used (an unsigned archive with `Team` set still
  fails "No Team Found" without `teamID`).
- Automatic signing without `-allowProvisioningUpdates` on an archive
  with a team: OPEN (not run, it may contact Apple). Default: if no
  matching installed profile and certificate exist, fail with
  `No profiles for '<bundle id>' were found` and the recovery line
  `Xcode couldn't find any <profile type> provisioning profiles matching
  '<bundle id>'. Automatic signing is disabled and unable to generate a
  profile. To enable automatic signing, pass -allowProvisioningUpdates to
  xcodebuild.`

### 5.4 Ad hoc exports (test path)

`signingStyle manual`, `teamID <any 10 characters>`, `signingCertificate
-` exports every iOS method without any identity or profile: the app is
signed ad hoc, no profile is embedded, and the summary's certificate type
is `Sign to Run Locally`. ycodebuild must accept the same, because it is
how Ycode's tests exercise the whole export pipeline without Apple
credentials.

## 6. Export pipeline (behaviour)

For each export the exporter works in a private temporary folder and
moves results to `-exportPath` (created if needed; an existing folder is
reused and files in it with the same names are replaced) at the end.

### 6.1 Steps (in order; skipped when they do not apply)

1. Copy the app from `Products/Applications/` to `Root/Payload/<App>.app`
   (a full copy; extended attributes kept).
2. Embed the provisioning profile of each item as
   `embedded.mobileprovision` (skipped for ad hoc).
3. App Store methods: edit the app's `Info.plist` (OPEN: a
   `DTXcodeBuildDistribution` key with the Xcode build is added when the
   tools build is known; default: not added) and remove items not
   allowed on the App Store (OPEN: which; default: none).
4. App Store methods with `uploadSymbols`: write one symbols file per
   binary slice as `Symbols/<UUID>.symbols` (UUID upper-case with
   hyphens, from the dSYMs). The format is the "symbols package" of the
   public `symbols(1)` tool (`symbols -symbolsPackageDir <dir> <dSYM>`
   writes a file of the same name; OPEN: the exact options, the bytes
   differ in size). Ycode on macOS runs `symbols`; on Linux: OPEN,
   default: no `Symbols/` and `symbols` false in the summary, with a
   warning.
5. App Store methods: copy Apple-provided content: `SwiftSupport/iphoneos/`
   from the archive when present (needed for apps embedding Swift
   libraries; the App Store rejects a missing or wrong folder).
6. Thinning (§7.4) and architecture thinning (remove slices not supported
   by the deployment target; none for arm64-only apps).
7. On-demand resources: embed or reference asset packs (§5.1).
8. Strip disallowed extended attributes, then re-sign every item, nested
   code first, the app last: `codesign -f -s <identity>
   --entitlements <file> --preserve-metadata=identifier,flags,runtime,launch-constraints,library-constraints
   --generate-entitlement-der --strip-disallowed-xattrs`. Entitlements
   come from the profile and the archived signature (§6.2).
9. Make the IPA: a ZIP of `Root` (which holds `Payload/` and, when
   present, `Symbols/` and `SwiftSupport/`), without resource forks
   (`ditto -c -k --norsrc` semantics: no `__MACOSX`, no AppleDouble
   files), named `<App>.ipa`.
10. `generateAppStoreInformation`: write `AppStoreInfo.plist` (binary
    plist) beside the IPA. It is produced by an Apple tool in Xcode and
    describes the package for the Transporter upload (top-level keys
    `product-metadata`, `app-info`, `dev-tools-info`, `package-type`,
    `tool-version`, `os-version`, timings). Ycode: OPEN; default: not
    supported; the option is accepted and a warning says no file was
    written.
11. Write the summary, the echoed options, the manifest (§7.5), the
    thinning outputs, and the log.

### 6.2 Entitlements on re-sign

Per item: the archived signature's entitlements, restricted to those the
profile allows, with `application-identifier` and
`com.apple.developer.team-identifier` from the profile,
`get-task-allow` YES only for `debugging`, `aps-environment` and
`com.apple.developer.icloud-container-environment` set from the profile
type and `iCloudContainerEnvironment`, and
`beta-reports-active` YES for App Store profiles. App Clip identifiers
(`com.apple.developer.associated-appclip-app-identifiers`) are rewritten
to the team. OPEN: exact rules; defaults as stated (they follow Apple's
public entitlement docs). Ad hoc: the archived entitlements unchanged
(empty for an unsigned archive).

### 6.3 Identities and profiles per method (iOS)

| Method | Certificate kind | Profile type | `get-task-allow` |
|---|---|---|---|
| `debugging` | Apple Development (`iOS Development` family) | iOS App Development | YES |
| `release-testing` | Apple Distribution | iOS Ad Hoc | NO |
| `enterprise` | Apple Distribution (enterprise team) | iOS In House | NO |
| `app-store-connect`, `validation` | Apple Distribution | iOS App Store | NO |

Profile matching: the profile's team equals `teamID`, its app identifier
(with wildcard) matches the item's bundle identifier, its type matches,
it is not expired, and it contains the chosen certificate. With several,
the newest wins. Detail in `signing.md`.

## 7. The export folder

| File | When |
|---|---|
| `<App>.ipa` | every iOS export without thinning |
| `Apps/<App>.ipa` and `Apps/<App>-<UUID>.ipa` (one per variant) | `thinning <thin-for-all-variants>` (no top-level IPA) |
| `<App>-<UUID>.ipa` | `thinning <model identifier>` (one variant, top level) |
| `App Thinning Size Report.txt`, `app-thinning.plist` | any thinning other than `<none>` |
| `manifest.plist` | `manifest` given |
| `AppStoreInfo.plist` | `generateAppStoreInformation YES` |
| `ExportOptions.plist` | always (§5.2) |
| `DistributionSummary.plist` | always |
| `Packaging.log` | always |

Success output: `Exported <Name> to: <export path>`, `** EXPORT
SUCCEEDED **`, blank line, exit 0 (`archive.md` §4).

### 7.1 `.ipa` layout

    Payload/<App>.app/...           the re-signed app (with _CodeSignature/,
                                    embedded.mobileprovision when signed by a team)
    SwiftSupport/iphoneos/*.dylib   App Store methods, when the archive has it
    Symbols/<UUID>.symbols          App Store methods with uploadSymbols

Directory entries are stored (`Payload/`, `Payload/<App>.app/`, …),
files are deflated.

### 7.2 `ExportOptions.plist`

§5.2. It can be passed back to `xcodebuild -exportOptionsPlist`.

### 7.3 `DistributionSummary.plist`

XML. Top level: one key per IPA file name (`<App>.ipa`, also for thinned
variants: OPEN, observed `<App>.ipa` as the key for a single-variant
export whose file was `<App>-<UUID>.ipa`), value an array with one
dictionary per signed item (the app first, then nested items):

| Key | Value |
|---|---|
| `name` | `<App>.app` (or the nested bundle's file name) |
| `versionNumber` | `CFBundleShortVersionString` |
| `buildNumber` | `CFBundleVersion` |
| `architectures` | array, for example `[arm64]` |
| `certificate` | dictionary `type` (`Apple Distribution`, `Apple Development`, `Sign to Run Locally`), `SHA1` (hex, empty for ad hoc), `dateExpires` (empty for ad hoc; OPEN format for a real certificate, default `M/d/yy`) |
| `team` | dictionary `id`, `name` (empty when unknown) |
| `symbols` | bool; App Store methods only |
| `profile` | dictionary `name`, `UUID` — OPEN (absent for ad hoc); default written for team signing |
| `entitlements` | dictionary — OPEN (absent for ad hoc); default the signed entitlements |
| `embeddedBinaries` | array of the same dictionaries for nested items — OPEN; default used instead of further array entries when the app has extensions |

### 7.4 Thinning outputs

- Variants are computed per device model and OS version supported by the
  deployment target. `<thin-for-all-variants>` produces the universal
  `Apps/<App>.ipa` plus one thinned IPA per distinct variant, named with
  a random UUID.
- `app-thinning.plist`: `variants` → dictionary keyed by the variant's
  path relative to the export folder; each value has
  `variantDescriptors` (array of `{device, os-version}`; empty for the
  universal IPA), the sizes `sizeCompressedApp`, `sizeUncompressedApp`,
  `sizeCompressedODR`, `sizeUncompressedODR`, `sizeCompressedAppAndODR`,
  `sizeUncompressedAppAndODR`, `sizeUncompressedInitialPrefetchedODR`,
  `limitUncompressedInitialPrefetchedODR` (2147483648),
  `sizeUncompressedInitialPrefetchedODRExceedsLimit` (bool),
  `tagsUncompressedInitialPrefetchedODR` (array),
  `onDemandResourcesAssetPacks` (dictionary).
- `App Thinning Size Report.txt`: a title line naming the app, then per
  variant a block: the variant file name, its supported variant
  descriptors (`Universal` for the universal IPA), and three size lines
  (app plus ODR, app, ODR) each "N KB compressed, M KB uncompressed"
  ("Zero KB" for 0).
- The model list comes from the platform's device catalog (iPhone, iPad,
  and the Mac and Vision families that run iOS apps). Ycode: its own
  device catalog (`specs/ide/devices.md`); OPEN: the exact list.

### 7.5 `manifest.plist` (over-the-air installation)

`items` → one dictionary: `assets` = `[{kind software-package, url
<appURL>}, {kind display-image, url <displayImageURL>}, {kind
full-size-image, url <fullSizeImageURL>}]`; `metadata` =
`{bundle-identifier, bundle-version (CFBundleShortVersionString), kind
software, platform-identifier com.apple.platform.iphoneos, title (the
app name)}`. The page that links it uses
`itms-services://?action=download-manifest&url=<https URL of manifest.plist>`.

### 7.6 Logs

- `Packaging.log`: a free-form text log of the steps with timestamps.
  Ycode writes its own (step names, commands run, their output); the
  content is not an interop format.
- Every export, success or failure, also creates a distribution log folder
  `<Name>_<yyyy-MM-dd_HH-mm-ss.SSS>.xcdistributionlogs` in the temporary
  directory, announced on stderr (`Created bundle at path "<path>"`). It
  holds several text logs. Ycode writes one such folder with its own log
  files and prints the same line.

## 8. Upload and validation (App Store Connect)

### 8.1 What Apple documents publicly

- **Build Uploads API** (App Store Connect API): resources `buildUploads`
  and `buildUploadFiles`.
  1. `POST /v1/buildUploads` with attributes `cfBundleShortVersionString`,
     `cfBundleVersion`, `platform` (`IOS`, …) and relationship `app` (the
     App Store Connect app ID).
  2. `POST /v1/buildUploadFiles` with `assetType` `ASSET`, `fileName`,
     `fileSize`, `uti` `com.apple.ipa`, relationship `buildUpload`. The
     response has `uploadOperations` (each `method`, `url`, `offset`,
     `length`, `partNumber`, `requestHeaders`, `expiration`).
  3. Send each part with its method (`PUT`) to its URL with its headers;
     no JWT on these URLs; parts may go in parallel.
  4. `PATCH /v1/buildUploadFiles/{id}` with `uploaded true` and
     `sourceFileChecksums` (`file` and/or `composite`, each `algorithm`
     `MD5` or `SHA_256` and `hash`).
  5. Poll `GET /v1/buildUploads/{id}`: `state.state` goes
     `AWAITING_UPLOAD` → `PROCESSING` → `COMPLETE` or `FAILED`, with
     `errors`, `warnings`, `infos` lists; on completion the `build`
     relationship names the build. The build's `processingState` is
     `PROCESSING`, `FAILED`, `INVALID` or `VALID`; `buildAudienceType` is
     `INTERNAL_ONLY` for TestFlight-internal builds, else
     `APP_STORE_ELIGIBLE`.
- **Authentication**: JWT signed ES256 with an App Store Connect API key
  (`.p8`): header `alg ES256`, `kid` key ID, `typ JWT`; claims `iss`
  issuer ID, `iat`, `exp` (at most 20 minutes), `aud appstoreconnect-v1`
  (individual keys: `sub user` instead of `iss`). Sent as
  `Authorization: Bearer <token>`.
- **Command-line alternatives**: `xcrun altool --validate-app` and
  `--upload-package` (still supported for App Store uploads; deprecated
  only for notarization), authenticated with `--apiKey`/`--apiIssuer`
  (keys looked up in `API_PRIVATE_KEYS_DIR` or
  `~/.appstoreconnect/private_keys`); Transporter (`iTMSTransporter`).
- **xcodebuild**: `-exportArchive` with `destination upload` uploads;
  `-allowProvisioningUpdates` with `-authenticationKeyPath`,
  `-authenticationKeyID`, `-authenticationKeyIssuerID` lets it sign in
  with an API key instead of an Xcode account.

### 8.2 What is not public (OPEN)

- The protocol Xcode itself uses to upload and validate (it is not the
  public Build Uploads API as far as documented). Default: Ycode uses the
  public Build Uploads API.
- A public validation endpoint: none is documented. Default: Ycode's
  Validate App runs local checks (below), then, if the user has an API
  key, `altool --validate-app` on macOS; on Linux local checks only, and
  the page says server validation was not run.
- The App Store Connect app ID lookup: `GET /v1/apps?filter[bundleId]=<id>`
  is public; creating an app record through the API is not offered.
  Default: Ycode asks the user to create the record on the web.
- How `manageAppVersionAndBuildNumber` picks the next build number.
  Default: Ycode reads the highest `version` of `GET /v1/builds?filter[app]=…`
  for the same marketing version and, if the archive's `CFBundleVersion`
  is not greater, rewrites `CFBundleVersion` in every bundle of the IPA to
  that plus 1 before signing (the archive itself is not changed), and
  shows the number on the review page.
- How `testFlightInternalTestingOnly` reaches the server. Default: Ycode
  cannot set it through the public API; the option is shown but
  disabled, with a note, until evidence is found.

### 8.3 Ycode's local validation (before any upload)

Errors stop the upload; warnings are listed on the review page:
missing `CFBundleIdentifier`, `CFBundleShortVersionString`,
`CFBundleVersion` (error); a profile that is not an App Store profile or
a certificate that is not a distribution certificate (error); missing
app icon in the asset catalog (error); `get-task-allow` true (error);
architectures other than arm64 (error); `UIRequiredDeviceCapabilities`
missing (warning); `ITSAppUsesNonExemptEncryption` missing (warning:
App Store Connect will ask).

### 8.4 Accounts

Ycode signs in to Apple only with an App Store Connect API key the user
adds in Settings ▸ Accounts (issuer ID, key ID, `.p8` file kept in the
keychain on macOS or a 0600 file on Linux). Never an Apple ID password.
Without a key, App Store Connect upload, Validate App's server step and
automatic signing that needs new profiles are disabled with the reason
shown; export with installed identities and profiles still works.

## 9. ycodebuild additions

`-exportArchive` for iOS archives follows §5–§7, including the messages
of §5.3, the ad hoc path of §5.4 and the folder of §7. `destination
upload` and `method validation` use §8 and need
`-authenticationKeyPath`/`-authenticationKeyID`/`-authenticationKeyIssuerID`;
without them they fail with exit 70 and `exportArchive: Uploading
requires an App Store Connect API key.` (Ycode wording).

## Evidence

- §1 generic destination, the profile-required error and exit code,
  unsigned archive success: black-box `xcodebuild archive` 27.1 runs on a
  hand-written iOS app project (level 3).
- §2 layout, dSYM layout, `Info.plist` keys and values for an unsigned
  archive, no `IconPaths`, no `SwiftSupport` for a 27.0 target: the same
  runs, archives studied as files (levels 2–3). `SigningIdentity`/`Team`
  values for a real signature: inferred from the key names and
  `archive.md` (OPEN). `SwiftSupport` purpose and the App Store
  rejection of a missing folder: Apple developer forums (level 1, weak).
- §3 and §4 page flow, method rows and their meaning, Xcode 15 rename,
  the preset defaults (automatic signing, symbols, build number, Swift
  symbol stripping), Custom's Upload/Export choice, options of the App
  Store Connect and non-App Store pages, the manifest sheet's fields,
  review page contents, Validate App and the app-record offer: Apple's
  public documentation "Distributing your app for beta testing and
  releases", "Distributing apps to your development devices", "Preparing
  your app for distribution", Xcode Help distribution pages, Xcode 15
  release notes, WWDC23 session 10224 (level 1). Method set per
  platform for iOS and the preset → export-option mapping: the
  `-exportArchive` error listing the iOS method set and the option
  defaults in the distribution log (level 3). Page wording marked OPEN,
  Enterprise visibility, manual-signing popups per item, status words,
  export folder naming in the GUI: OPEN (not observable without the GUI).
- §5 keys, types, documented defaults and value lists: `xcodebuild -help`
  27.1 (level 3). Applied defaults, echo rules, validation order and every
  message, profile types and default certificate kinds per method, the
  `teamID`-only team rule, the ad hoc path: black-box `-exportArchive`
  runs with crafted option lists, no identity or profile, no network
  (level 3). Bitcode keys absent from 27.1 help (level 3).
  Automatic-signing failure text: OPEN (default from public forum
  reports, level 1 weak).
- §6.1 step order and which steps run per method, the commands run
  (`ditto`, `codesign` options, `rsync`), the `Symbols/<UUID>.symbols`
  naming, `AppStoreInfo.plist` and its top-level keys: the exporter's own
  `Packaging.log` and outputs of the same runs (level 3). The symbols
  package format: `symbols(1)` man page (level 1) and a run of `symbols`
  producing the same file name (level 3). §6.2 entitlements: Apple's
  public entitlement documentation (level 1), OPEN in detail. §6.3:
  §5.3 messages (level 3) and `signing.md`.
- §7 folder contents, IPA entries, summary keys for ad hoc exports,
  thinning outputs and their keys, manifest structure, log folder naming:
  the same runs (level 3). Manifest structure also in Apple's public
  device-management documentation (level 1). Summary keys for team
  signing (`profile`, `entitlements`, `embeddedBinaries`): OPEN.
- §8.1: App Store Connect API documentation (Build Uploads, BuildUpload,
  BuildUploadFile, uploading assets, generating tokens, Build
  attributes, BuildAudienceType), WWDC25 session 324, altool and
  Transporter documentation, TN3147, `xcodebuild -help` (levels 1 and 3).
  §8.2–§8.4 and §9 wording: Ycode decisions (no level).
- Not done, by rule: no upload, no `-allowProvisioningUpdates`, no
  contact with Apple, no Xcode GUI.
