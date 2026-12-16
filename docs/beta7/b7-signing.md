# B7-SIGNING: signing without Apple's codesign (#43, #90)

Beta 7 workstream for signing on macOS and Linux. Issue #90 asks to borrow
xtool's signing functions with attribution; #43 is the wider signing,
distribution and device issue. This beta does the signing part of both.
Device install, notarization and Apple's private services stay out (§6).

## 1. Survey: xtool and Ycode

xtool (https://github.com/xtool-org/xtool), MIT, Copyright (c) 2024 Kabir
Oberai. Surveyed at commit `a63730944b2a790fe352c2d804dcef23f9a39ec1`
(main, 2026-11-29, 26 commits after tag 1.24.0). Read in a scratch clone
outside the repository.

| Area | xtool | Ycode before beta 7 | Ycode in beta 7 |
|---|---|---|---|
| SDK from an Xcode download | `xtool sdk` (`XToolSupport/SDKBuilder.swift`): unpacks `Xcode.xip` (unxip) and builds a Darwin SDK for SwiftPM on Linux | Not used: Apple-platform products build on the Mac; Linux runs simulators from runtime copies | No change. It needs Apple's Xcode download (§6). |
| Builds | SwiftPM with that SDK, then packs an `.app` (`PackLib`) | swift-build through `ycode-swb`, or xcodebuild | No change. |
| Mach-O code signature | Done by rcodesign (Rust apple-codesign, MPL-2.0) through `swift-rcodesign`, a prebuilt binary artifact (`XKit/Signer/RCodesignSigner.swift`) | `codesign` on macOS; on Linux only a planned rcodesign command line (`signing.md` §8) | New: Ycode's own Swift signer (`MachOCodeSigner`), macOS and Linux. |
| Resource seal (`CodeResources`) | rcodesign | `codesign` | New: `CodeResources.swift`. |
| CMS signature | rcodesign (with a certificate and a PEM key) | `codesign` (keychain) | New: `CodeSigningIdentity` (swift-crypto). |
| Signer interface | `Signer.sign(app:identity:entitlementMapping:deep:)`: identity is a certificate and key or ad hoc; entitlements are keyed by bundle-relative path (`""` = the app) | `CodesignCommand` builds `codesign` command lines | Borrowed as `BundleSigner` / `BundleSigningOptions`. |
| Entitlements | Typed entitlements; the application identifier, team identifier and keychain group are replaced with team + bundle ID; `get-task-allow` true for development; free-team filtering | `ProvisioningResolver` composes entitlements for builds (`signing.md` §4) | Added `ProfileEntitlements.merge` for re-signing a finished app with a profile. |
| Provisioning profiles | `Mobileprovision`: OpenSSL `PKCS7_dataDecode` for the property list (the "digest"); keys Name, UUID, TeamIdentifier, dates, devices, DeveloperCertificates, Entitlements | `ProfileStore`: `security cms -D` (macOS only) | Ycode's own CMS reader (`CMSSignedData`), so profiles open on Linux. |
| Profile selection | Creates one profile per App ID through Apple's developer services | `ProvisioningResolver` selects installed profiles (`signing.md` §3) | The same resolver, now also fed with identities loaded from files. |
| Certificates and keys | Generates an RSA key and a CSR (swift-certificates), gets a development certificate from Apple, stores the PEM key in its key-value store | Keychain identities through `security` (names and hashes only) | `CodeSigningIdentity` from a PKCS #12 or PEM file the user chooses; nothing is stored. |
| App Store Connect API | API key → ES256 JWT (`DeveloperServices/OpenAPI/ASCKey.swift`); generated OpenAPI client for bundle IDs, capabilities, devices, certificates, profiles | `AppStoreConnectAPIKey` model, no store (Settings ▸ Accounts) | See §5. |
| Apple ID sign-in | GrandSlam with anisette data (Apple's private services) | None | Not borrowed (§6). |
| Device install | SwiftyMobileDevice (libimobiledevice, LGPL-2.1): usbmux, lockdown, installation_proxy, AFC, developer disk image mounting, debugserver | Device Hub lists devices | Not borrowed (§6). |

What this shows: xtool's own Swift code covers the signing interface,
provisioning-profile reading, entitlement rules, certificate fields and
the App Store Connect key, while the Mach-O signature itself is
rcodesign's (MPL-2.0, Rust, linked as a binary). Ycode does not take
rcodesign: an MPL-2.0 Rust binary in the DMG and Flatpak is a weight and
licence change the owner has not asked for, and the signature format is
documented well enough to write in Swift (§3).

## 2. Borrow list

Every adapted file names its xtool source in its header and points to
`THIRD_PARTY_NOTICES.md`, which carries xtool's MIT notice
(`packaging/licenses/xtool-LICENSE.txt`, entry in
`packaging/generate-notices.py`). Source commit for all rows:
`a6373094` (above).

| Ycode file | xtool source | Taken | Ycode changes |
|---|---|---|---|
| `YcodeSigning/BundleSigner.swift` | `Sources/XKit/Signer/Signer.swift`, `RCodesignSigner.swift` | The signer's shape: an identity or ad hoc; entitlements per bundle keyed by the path relative to the app, compared by path components; deep or shallow | Signs in Swift instead of rcodesign; embeds profiles per bundle; nested code ordered by `NestedCode.signingOrder` (TN2206); returns each item's code directory hash. |
| `YcodeSigning/CMSContent.swift` | `Sources/XKit/Model/Mobileprovision.swift`, `Sources/CXKit/mobileprovision.c` | Reading a profile as the property list inside its CMS envelope; no signature check is needed to read it | Ycode's ASN.1 reader instead of OpenSSL; feeds the existing `ProvisioningProfile` model; plain property lists still read as before. |
| `YcodeSigning/ProfileEntitlements.swift` | `Sources/XKit/DeveloperServices/App IDs/Entitlements/EntitlementWithTeamOrBundleID.swift`, `App IDs/DeveloperServicesAddAppOperation.swift` | The application identifier, team identifier and keychain group derived from team + bundle ID replace the app's; `get-task-allow` for development; the app plus its `PlugIns`/`Extensions` `.appex` bundles each get their own entitlements | Works on installed profiles (xtool creates App IDs and profiles): drops what the profile does not allow (`EntitlementPolicy`), keeps the app's own keychain and app groups when allowed, uses the macOS key names on the Mac. |
| `YcodeCodeSigner/Certificate.swift` | `Sources/XKit/Model/Certificate.swift` | Developer identity (common name), team (organizational unit), serial number in Apple's hex form (leading zero bytes dropped, not nibbles), numeric serial comparison | Parsed with Ycode's ASN.1 reader, not swift-certificates; adds the fields CMS needs (issuer, serial, public key) and a throwaway self-signed certificate maker for tests. |
| `YcodeCodeSigner/AppStoreConnect.swift` (§5) | `Sources/XKit/DeveloperServices/OpenAPI/ASCKey.swift` | The App Store Connect JWT: ES256, header `kid`, payload `iss`, `iat`, `exp`, `aud` `appstoreconnect-v1`, 15-minute lifetime, reuse until 2 minutes before expiry | No actor (a lock), the key read from the user's `.p8` file on demand, an injectable clock and HTTP layer. |

Not borrowed: the developer-services operations (App ID, device,
certificate and profile creation), GrandSlam/anisette, the device
installer, the SDK builder, `PackLib` and the `xtool` command line.

## 3. What Ycode wrote itself, and from what

| Piece | File | Sources (evidence level 1 unless noted) |
|---|---|---|
| SHA-256 (Foundation only, for `ycode-swb`) | `YcodeSigning/SHA256.swift` | FIPS 180-4. `YcodeCodeSigner` swaps in swift-crypto's (`CodeSignerDigests.crypto`). |
| BER/DER reader and DER writer | `YcodeSigning/DER.swift` | ITU-T X.690; RFC 5280; RFC 5652. |
| Code directory 0x20400, requirements, XML and DER entitlements, SuperBlob | `YcodeSigning/CodeSignatureFormat.swift` | Apple open source: xnu `osfmk/kern/cs_blobs.h` (magic numbers, slots, flags, code directory layout), Security `requirement.h` (operators, designated requirement type, certificate slots); TN3126 "Inside Code Signing: Hashes", TN3127 "Inside Code Signing: Requirements"; lld's ad hoc signer (`lld/MachO/SyntheticSections.cpp`, Apache-2.0 WITH LLVM-exception) for page size and execution-segment fields. DER entitlements: Apple's "Using the latest code signature format" (why both forms are needed); the DER layout is Ycode's reading of the format, checked with `codesign --verify` (§4). |
| Mach-O editing (thin 64-bit and universal) | `YcodeSigning/MachOCodeSigner.swift` | `<mach-o/loader.h>`, `<mach-o/fat.h>` (cctools, xnu open source): `LC_CODE_SIGNATURE`, `__LINKEDIT`, fat headers. |
| Resource seal | `YcodeSigning/CodeResources.swift` | TN2206 "macOS Code Signing In Depth" (resource rules, version 2 seals, nested code, `--strict`); "Placing content in a bundle". The rules are codesign's documented defaults; `codesign --verify --strict` is the check (§4). |
| Static checker | `BundleSigner.swift` (`SignatureVerifier`), `CMSCodeSigner.swift` (`CMSSignatureVerifier`) | The formats above; RFC 5652 §5.4 (signed attributes are signed as a SET OF). |
| CMS signer | `YcodeCodeSigner/CMSCodeSigner.swift` | RFC 5652; RFC 5754 (SHA-2 identifiers); Apple's code-signing CMS attributes 1.2.840.113635.100.9.1 (code directory hashes as a property list) and .9.2 (algorithm and hash pairs), TN3126. RSA PKCS #1 v1.5 or ECDSA P-256 through swift-crypto. |
| PKCS #12 | `YcodeCodeSigner/PKCS12.swift` | RFC 7292 (PFX, safe bags, the PKCS #12 KDF, MAC), RFC 8018 (PBES2, PBKDF2). |
| 3DES and RC2 (decrypt only) | `YcodeCodeSigner/LegacyCiphers.swift` | FIPS 46-3 / SP 800-67; RFC 2268 (with its test vectors). Needed for Keychain and LibreSSL exports; swift-crypto has neither. |

New dependency: none. `YcodeCodeSigner` uses swift-crypto's `Crypto` and
`_CryptoExtras` products (Apache-2.0), which the package already depends
on (`YcodeSimLink`). `YcodeSigning` stays Foundation only because the
`ycode-swb` helper compiles it through a symbolic link; everything that
needs swift-crypto is in the new `YcodeCodeSigner` module.

### Signing interface (for other workstreams)

- `CodeSigningIdentity.load(pkcs12: URL, password:)` or
  `.load(certificatePEM:keyPEM:)` → an identity. Its
  `certificate.signingIdentity` is a `SigningIdentity` (SHA-1, common
  name, team, expiry) that `ProvisioningResolver` can choose and match
  against profiles (`SigningEnvironment(identities:profiles:)`).
- `BundleSigner.sign(url, options: BundleSigningOptions(signer:
  entitlements: profiles: flags: deep: digests:))` signs a bundle in place,
  nested code first; `signer: nil` signs ad hoc.
- `ProfileEntitlements.merge(app:profile:bundleIdentifier:platform:)`
  for re-signing with a profile.
- `SignatureVerifier.check(url)` and
  `CMSSignatureVerifier.verify(cms:codeDirectory:)`: Ycode's static check
  (no trust evaluation).
- `ycode codesign sign|verify|display` (`CodesignCLI`): the same from the
  command line. The password comes from `--password-file` or
  `YCODE_P12_PASSWORD`, never from the command line.

## 4. Verification

Every test makes its own throwaway identity (openssl or
`SelfSignedCertificate.make`); no keychain, certificate or profile of the
owner's is read, and nothing is sent to Apple.

- **Cross-platform check (2026-12-03).** `SigningSamples/SandboxedMac`
  compiled on the Mac (`xcrun swiftc -O`) into an unsigned app bundle,
  copied to the x86 Linux PC, signed there by `ycode codesign sign
  --p12 … --password-file … --entitlements SandboxedMac.entitlements
  --options runtime` with an RSA-2048 identity openssl made for the run,
  copied back: `codesign --verify --strict --deep -vvv` on the Mac says
  "valid on disk" and "satisfies its Designated Requirement".
  `codesign -d` shows CodeDirectory v=20400, flags 0x10000 (runtime),
  sha256, Authority "Ycode Cross Test", TeamIdentifier from the
  certificate's OU, sealed resources version 2 (13 rules, 1 file), one
  internal requirement (`identifier "io.ycode.samples.SandboxedMac" and
  certificate leaf = H"…"`) and the entitlements. The scripts are in the
  run's scratch folder; the bundle's entitlements still say
  `$(PRODUCT_BUNDLE_IDENTIFIER)` because expanding build settings is the
  build system's job, not the signer's.
- **Tests on both platforms**: `YcodeCodeSignerTests` (signing thin and
  universal files ad hoc and with an identity, bundles nested code first
  in macOS and iOS layouts, cdhash requirements for ad hoc nested code,
  profile choice for a file identity, PKCS #12 in four encodings
  including OpenSSL 3's legacy RC2, PEM, DES and RC2 vectors, the App
  Store Connect token and the mocked API) and `SignatureFormatTests`
  (SHA-256 vectors, BER/DER, reading a profile's CMS with no `security`
  tool, code directory and blob layouts, entitlement merging, resource
  rules). On the Mac, `CodesignVerificationTests` also runs `codesign
  --verify --strict --deep` on the synthetic bundles (identity and ad hoc)
  and on SandboxedMac signed in-process with entitlements and the runtime
  flag.
- **Accounts**: `AccountsPageTests` and `AppStoreConnectKeyStoreTests`
  (both platforms), `AccountsPaneShotTests` (macOS, offscreen), and the
  Linux walk `YCODE_IDE_ACCOUNTS` (empty list, refused form, filled form,
  the key in the list, − removes it; light and dark).

- **Runs (2026-12-03).** Mac focused: `YcodeSigningTests` 37,
  `YcodeCodeSignerTests` 16 (with `CodesignVerificationTests`),
  Accounts and key store 7, `AccountsPaneShotTests` and
  `SettingsPanesTests` passed. x86 focused: the same, with the two
  codesign tests skipped (no codesign on Linux); Linux walk "accounts:
  ok". Mac full `YcodeUITests`: 1045 tests, 7 failed under load, all
  unrelated; 6 passed when rerun alone and the seventh is the known
  `welcomeOpenClosesWelcomeFirst` flake. x86 full: 3295 tests in 42
  runs, 1 failed under load and passed alone
  (`DeviceHubShellTests.aStartedDeviceShowsItsLiveScreenAndTakesTheControls`).

## 5. App Store Connect API key (Accounts)

- **Model** (`YcodeIDECore`): `AccountsPage.KeyForm` (issuer ID, key ID,
  `.p8` file; `choose(_:)` fills the key ID from `AuthKey_<ID>.p8`;
  `problem` gives the reason a value is refused) and
  `AppStoreConnectKeyFileStore` (`Application Support/Ycode/
  AppStoreConnectKeys.json`: key ID, issuer ID and the file's path only;
  the private key is never copied). `AppStoreConnectKeyStore` gained
  `add` and `remove(keyID:)`.
- **Panes**: Settings ▸ Accounts on both IDEs lists the keys; + shows the
  "Add App Store Connect API Key" sheet (the existing "Ycode does not sign
  in" text, what a key is for, Issuer ID, Key ID, Private Key with
  Choose…, Cancel and Add); − removes the selected key.
  `specs/ide/settings.md` §Accounts has the details.
- **Requests** (`YcodeCodeSigner/AppStoreConnect.swift`):
  `AppStoreConnectTokenGenerator` makes ES256 tokens (15-minute lifetime,
  renewed 2 minutes before expiry; adapted from xtool's `ASCKey`).
  `AppStoreConnectClient` lists `certificates`, `profiles`, `devices` and
  `bundleIds` and writes a profile's content where `ProfileStore` finds
  it. Its HTTP layer is a protocol (`AppStoreConnectTransport`); the tests
  use a mock, and nothing in Ycode calls the live transport yet. Turning
  on "download profiles with this key" is the owner's decision (§6).

## 6. Out of scope, and what needs Apple's private services (flags for the owner)

- **Installing on a device** (xtool: libimobiledevice over usbmux,
  lockdown, installation_proxy, AFC, developer disk images,
  debugserver). These are Apple's private device services; on macOS the
  public route is `devicectl`. Not done; #43's "installs on a device" and
  #90's first "done when" box stay open.
- **Automatic provisioning with an Apple ID** (xtool: GrandSlam sign-in
  with anisette data, the Xcode developer-services API). Private
  services. Not borrowed.
- **Automatic provisioning with an App Store Connect API key** (public
  REST API: bundle IDs, devices, certificates, profiles). Public, but it
  sends requests to Apple with the owner's account; Ycode has the key and
  request signing only, tested against a mocked HTTP layer. Turning it on
  is the owner's decision.
- **The SDK from an Xcode download** (`xtool sdk`): needs Apple's Xcode
  `.xip`. Not needed for Ycode's build paths today.
- **Notarization**: out for this beta.
- **Trust**: Ycode's checker verifies hashes and the CMS signature, not
  the certificate chain. `codesign --verify` accepts a self-signed
  identity too; Gatekeeper, the App Store and devices need a certificate
  Apple issued, which only the owner's account can get.

## 7. For the Signing tab (B7-PROJECT)

The Signing & Capabilities tab is B7-PROJECT's. What it can use from here,
without new API in shared files:

- Team and identity lists: `CodeSigningIdentity.load(pkcs12:password:)`
  for an identity file the user chooses, `certificate.signingIdentity`
  for the row (common name, team, expiry), and `ProvisioningResolver`
  with `SigningEnvironment(identities:profiles:)` as today.
- Profiles: `ProfileStore` (now reads a profile's CMS without the
  `security` tool, so it works on Linux) and, with an App Store Connect
  key from Settings ▸ Accounts (`AppStoreConnectKeyFileStore().keys()`),
  `AppStoreConnectClient(key:).profiles()` +
  `AppStoreConnectClient.install(_:into:)` for a "Download Profiles"
  button. Sending that request is the owner's decision (§6).
- Signing at build time: `BundleSigner.sign(_:options:)` with the
  target's entitlements (after build-setting expansion) and
  `ProfileEntitlements.merge` when a profile is chosen.
