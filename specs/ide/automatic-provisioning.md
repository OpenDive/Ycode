# Automatic provisioning ("Automatically manage signing")

Ycode's automatic signing through the public App Store Connect API with
the user's API key (1.0.0-beta.7, `docs/beta7/b7-autoprov.md`). It
extends `signing.md`; that spec's §1 (who decides) and §3 (profile
selection) still apply. This spec describes behaviour and formats only.

## 1. When it runs

A target is provisioned before its build when all hold:

- `CODE_SIGNING_ALLOWED` is not `NO` and `CODE_SIGN_STYLE` is not `Manual`;
- `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` are set;
- the SDK is a device SDK (not a simulator) and `CODE_SIGN_IDENTITY` is not `-`;
- the product is an application or an app extension, or
  `PROVISIONING_PROFILE_REQUIRED` is `YES`.

If an installed profile already satisfies the target (`signing.md` §3),
nothing is sent. Otherwise:

- **ycodebuild** provisions only with `-allowProvisioningUpdates`; without
  it the build goes on and signing reports the missing profile
  (`signing.md` §7). The key comes from `-authenticationKeyPath`,
  `-authenticationKeyID` and `-authenticationKeyIssuerID` (all three or
  none), else from the accounts in Settings ▸ Accounts.
- **the IDE** provisions on every build (the IDE always allows updates,
  as the reference IDE does with an account signed in), with the account
  that reaches the team. No account: the build goes on unchanged.

A failure stops the build before the engine starts (exit status 65 in
ycodebuild) with the error in the build log and the issue navigator.

## 2. Steps

In order, each logged with the text in §6:

1. **Bundle ID.** `GET bundleIds?filter[identifier]=<id>`; none: `POST
   bundleIds` with the name `Ycode <identifier as words>` (letters,
   digits and spaces only, which the API requires) and the platform
   (`IOS` for iOS, tvOS, watchOS and visionOS; `MAC_OS` for macOS;
   `UNIVERSAL` for Mac Catalyst).
2. **Capabilities.** The entitlements the target needs (after expansion)
   map to capability types (§4). Missing ones are enabled with `POST
   bundleIdCapabilities`. Capabilities are never disabled (**Ycode
   decision**: another app or a person may rely on them).
3. **Certificate.** Kind from the distribution: development →
   `DEVELOPMENT`; ad hoc, App Store, in-house → `DISTRIBUTION`;
   Developer ID → `DEVELOPER_ID_APPLICATION`. One whose private key is on
   this computer (Ycode's identity store, or the macOS keychain) is used.
   None: a new RSA 2048 key and a PKCS #10 request (§5) are made here, the
   certificate created with `POST certificates`, and the key kept in
   Ycode's identity store. A certificate without a local key is never used.
4. **Devices** (development and ad hoc only). `GET devices?filter[platform]=…`.
   Requested devices not yet registered are registered when device
   registration is allowed. None at all: the error "no devices" (§6).
5. **Profile.** Type from the platform and distribution (§3). A listed
   profile is usable when it is `ACTIVE`, unexpired, includes the
   certificate and (development, ad hoc) every device, and allows every
   entitlement. None usable: an earlier profile named
   `Ycode Managed: <type title> <bundle id>` is deleted, then a new one is
   created with that name, the bundle ID, the certificate and the devices.
6. **Install.** The profile is written as `<UUID>.mobileprovision`
   (`.provisionprofile` for macOS and Mac Catalyst) in the folder Ycode's
   profile store reads (`signing.md` §3), then selection runs again.

## 3. Profile types

| Platform | development | ad hoc | App Store | in-house | Developer ID |
|---|---|---|---|---|---|
| iOS SDKs (iphoneos, watchos, xros) | `IOS_APP_DEVELOPMENT` | `IOS_APP_ADHOC` | `IOS_APP_STORE` | `IOS_APP_INHOUSE` | — |
| tvOS | `TVOS_APP_DEVELOPMENT` | `TVOS_APP_ADHOC` | `TVOS_APP_STORE` | `TVOS_APP_INHOUSE` | — |
| macOS | `MAC_APP_DEVELOPMENT` | — | `MAC_APP_STORE` | — | `MAC_APP_DIRECT` |
| Mac Catalyst | `MAC_CATALYST_APP_DEVELOPMENT` | — | `MAC_CATALYST_APP_STORE` | — | `MAC_CATALYST_APP_DIRECT` |

In-house profiles exist only for Enterprise teams, which the App Store
Connect API does not serve; asking for one is an error (§6). The build
uses development; `-exportArchive` uses the export method's distribution.

## 4. Entitlements to capabilities

| Entitlement key | Capability type (settings) |
|---|---|
| `aps-environment`, `com.apple.developer.aps-environment` | `PUSH_NOTIFICATIONS` |
| `com.apple.security.application-groups` | `APP_GROUPS` |
| `com.apple.developer.icloud-container-identifiers`, `…icloud-services`, `…ubiquity-kvstore-identifier`, `…ubiquity-container-identifiers` | `ICLOUD` (`ICLOUD_VERSION` = `XCODE_6`) |
| `com.apple.developer.associated-domains` | `ASSOCIATED_DOMAINS` |
| `com.apple.developer.healthkit` · `…homekit` | `HEALTHKIT` · `HOMEKIT` |
| `com.apple.developer.in-app-payments` · `…pass-type-identifiers` | `APPLE_PAY` · `WALLET` |
| `com.apple.developer.siri` | `SIRIKIT` |
| `com.apple.developer.networking.networkextension` · `…vpn.api` · `…multipath` · `…HotspotConfiguration` · `…custom-protocol` | `NETWORK_EXTENSIONS` · `PERSONAL_VPN` · `MULTIPATH` · `HOT_SPOT` · `NETWORK_CUSTOM_PROTOCOL` |
| `com.apple.developer.networking.wifi-info` | `ACCESS_WIFI_INFORMATION` |
| `com.apple.external-accessory.wireless-configuration` | `WIRELESS_ACCESSORY_CONFIGURATION` |
| `com.apple.developer.nfc.readersession.formats` | `NFC_TAG_READING` |
| `com.apple.developer.ClassKit-environment` | `CLASSKIT` |
| `com.apple.developer.authentication-services.autofill-credential-provider` | `AUTOFILL_CREDENTIAL_PROVIDER` |
| `com.apple.developer.default-data-protection` | `DATA_PROTECTION` (`DATA_PROTECTION_PERMISSION_LEVEL`: `COMPLETE_PROTECTION`, `PROTECTED_UNLESS_OPEN`, `PROTECTED_UNTIL_FIRST_USER_AUTH` from the value) |
| `com.apple.developer.applesignin` | `APPLE_ID_AUTH` (`APPLE_ID_AUTH_APP_CONSENT` = `PRIMARY_APP_CONSENT`) |
| `com.apple.developer.game-center` · `inter-app-audio` | `GAME_CENTER` · `INTER_APP_AUDIO` |
| `com.apple.developer.coremedia.hls.low-latency` | `COREMEDIA_HLS_LOW_LATENCY` |
| `com.apple.developer.system-extension.install` · `…user-management` | `SYSTEM_EXTENSION_INSTALL` · `USER_MANAGEMENT` |

The full table is `CapabilityEntitlements` in `YcodeProvisioning`.
Entitlements with the value `false` need no capability; on macOS,
app groups need the capability only when one is named `group.…` (the
team-prefixed form needs none). App group and iCloud container
identifiers themselves cannot be registered through the API (§7).

## 5. The certificate request

PKCS #10 (RFC 2986), DER, sent as PEM (`-----BEGIN CERTIFICATE
REQUEST-----`): version 0; subject `CN=<common name>`, plus
`emailAddress` when given; an RSA 2048 public key (`rsaEncryption`);
an empty attribute set; signed with `sha256WithRSAEncryption`. The
common name is `Ycode <kind title>` (**Ycode decision**; the server
replaces it with the account's name).

## 6. Texts

All texts are in `ProvisioningTexts` (**Ycode decision**; the reference's
exact wording is not known):

| Situation | Text |
|---|---|
| progress | `Checking the account for team <team>…` · `Registering bundle identifier "<id>"…` · `Adding <types> to "<id>"…` · `Creating an <kind> certificate…` · `Registering device "<name>"…` · `Replacing provisioning profile "<name>"…` · `Creating provisioning profile "<name>"…` · `Downloading provisioning profile "<name>"…` · `Installed provisioning profile "<name>".` |
| no account | `No Accounts: Add a new account in Accounts settings.` |
| no account for the team | `No Account for Team "<team>": Add a new account in Accounts settings or verify that your accounts have valid credentials.` |
| updates not allowed (ycodebuild) | `No profiles for '<id>' were found: Ycode couldn't find any <type> provisioning profiles matching '<id>'. Automatic signing is disabled and unable to generate a profile. To enable automatic signing, pass -allowProvisioningUpdates to ycodebuild.` |
| 401 | `Authentication failed for <account>[: <detail>]. Check the account in Settings › Accounts.` |
| 403 | `The account is not allowed to manage signing for this team[: <detail>]. It needs access to Certificates, Identifiers & Profiles.` |
| 409, certificate | `You already have a current <kind> certificate or a pending certificate request[ (<detail>)]. Its private key is not on this computer: import the identity, or revoke a certificate in Settings › Accounts › Manage Certificates.` |
| 409, bundle ID | `Failed to register bundle identifier: The app identifier "<id>" cannot be registered to your development team because it is not available. Change your bundle identifier to a unique string to try again.` |
| no devices | `Your team has no devices from which to generate a provisioning profile. Register a device (its UDID) in Certificates, Identifiers & Profiles, or pass -allowProvisioningDeviceRegistration with a connected device.` |
| other refusal · no connection | `The developer account refused the request (<status>)[: <detail>].` · `Ycode could not reach the developer account: <detail>` |
| in-house | `In-house profiles cannot be created with an App Store Connect API key; the Apple Developer Enterprise Program has no App Store Connect API.` |

The same texts go to the build log, the issue navigator (as errors of
the target) and the Signing & Capabilities status rows.

## 7. Settings and editor

- **Team pop-up**: None, then the accounts' teams as `<name> (<kind>)`
  (cached from the last refresh), then team IDs used by the project
  that no account has. Choosing writes `DEVELOPMENT_TEAM` with the ID.
- **Automatically manage signing**: on sets `CODE_SIGN_STYLE = Automatic`,
  removes `PROVISIONING_PROFILE_SPECIFIER` and `PROVISIONING_PROFILE`, and
  sets a `CODE_SIGN_IDENTITY` that is not a kind (a specific certificate)
  to `Apple Development`. Off sets `CODE_SIGN_STYLE = Manual` and leaves
  the rest.
- **Settings ▸ Accounts**: under the account list, a second card: the
  selected account's teams (Team, Team ID), a status line, then Refresh and
  "Manage Certificates…" on one line, and "Download Manual Profiles"
  (installs every active profile of the team) and "Import Profiles…"
  (`signing.md` §10.4) side by side on the next line. "Manage
  Certificates…" opens the one signing certificates sheet (`signing.md`
  §10.4). Its + menu offers "Import from File…" and, when the selected
  account has a team, Apple Development and Apple Distribution, which
  are created through the account. Refresh and Download Manual Profiles
  need a selected account. The other two work without one. The card
  serves both account kinds: an API key and an Apple Account
  (`apple-account.md` §3) list their teams here and work through their
  `ProvisioningService`. An Apple Account's own card above it shows only
  its name and token note, so there is one teams list. In a test, offline
  or dry run an Apple Account makes no service, and the status line says
  to sign in to the account again.

Not yet: registering app group and iCloud container identifiers;
"Add an Account…" in the Team pop-up; revoking from Manage Certificates;
importing the new key into the macOS keychain.

## Evidence

- Resources, attributes, query filters, `links.next` paging, error
  objects, certificate, profile, capability and platform names, JWT
  tokens: Apple's public App Store Connect API documentation — level 1.
- PKCS #10 layout: RFC 2986 — level 1. RSA, SHA-256 and DER through
  swift-crypto (Apache-2.0) — level 1.
- Profile selection and when a profile is needed, `CODE_SIGN_STYLE`,
  `PROVISIONING_PROFILE_REQUIRED`, `DEVELOPMENT_TEAM`: open-source
  swift-build (Apache-2.0) and `signing.md` — level 1.
- Profile file names and folders: `signing.md` §3 — levels 2–3.
- The `-allowProvisioningUpdates` and `-authenticationKey*` options:
  `xcodebuild -help` — level 3.
- Texts, naming, capability policy, the Accounts card's layout: Ycode
  decisions.
