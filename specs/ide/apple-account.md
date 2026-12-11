# Apple Account sign-in (Settings ▸ Accounts)

Scope: signing in to an Apple Account from Settings ▸ Accounts, the
account's team list, and the developer-services calls that automatic
signing makes with the account's token. The Accounts pane itself (its
list, + and −, the App Store Connect API key sheet) is described in
`specs/ide/settings.md` §Accounts and `specs/ide/signing.md` §9; this
spec adds the Apple Account kind to it. Implementation:
`ycode/Sources/YcodeAppleID` (both platforms), the macOS sheet
`ycode/Sources/YcodeUI/App/AppleIDAccountSheets.swift`, the Linux sheet
`ycode/Sources/ycode-ide/AppleIDSignInSheet.swift`.

## 1. Accounts pane

1. **+** shows a chooser first: "Choose the type of account to add:"
   with two radio choices, *Apple Account* ("Sign in to use your teams
   for automatic signing.") and *App Store Connect API Key* ("Use a
   team's API key to download provisioning profiles."), and Cancel /
   Continue. App Store Connect API Key continues to the existing key
   sheet unchanged.
2. A signed-in account is a list row titled "Apple Account" with the
   account's address as its detail. Apple Account rows come after the
   API key rows.
3. Selecting an Apple Account row shows a card under the list: the
   account's name and address, and a note saying where the token is kept
   ("The account's token is kept in <store>. The password is not
   stored.") or "Session expired. Remove the account and sign in again."
   when the token has expired. The card is hidden while no Apple Account
   row is selected. The account's teams are listed in the teams card
   under it (`automatic-provisioning.md`, Settings ▸ Accounts), the same
   list an API key's teams use: Team (a personal team's title ends in
   "(Personal Team)") and Team ID. There is one teams list for both
   account kinds. Refresh, Download Manual Profiles and Manage
   Certificates' create items work through the account's
   `ProvisioningService` (§6), as for a key.
4. **−** on an Apple Account row signs the account out: its row, its
   stored token and its team list are removed. Certificates and profiles
   made with it stay.

## 2. Sign-in sheet

Stages, in order. Each stage replaces the sheet's content; a red line
under the content says why the last step failed.

| Stage | Content | Buttons |
|---|---|---|
| Credentials | "Sign in with your Apple Account"; *Apple Account:* field (placeholder "Email or Phone Number"); *Password:* secure field ("Required"); a note that the password is sent only to Apple as a cryptographic proof and never stored; a note that Apple can change or restrict these private services and that a separate Apple Account should be used for development; the "Anisette Server" heading, disclosure text, *Server:* field and acknowledgement checkbox (§4). | Cancel, Sign In (default) |
| Code | "Two-Factor Authentication"; "Enter the verification code sent to your other devices." (or "…to your trusted phone number." after a text message); a centred code field ("6-digit code"); a "Send Code by Text Message" link while the code went to devices. | Cancel, Continue (default) |
| Working | a small spinner and "Signing in…", "Verifying…" or "Reading your teams…". | Cancel |

Rules:

- The Apple Account is trimmed and lower-cased before use.
- Sign In is refused with a reason while the Apple Account or password
  is empty, or while the server address is empty, not an
  `https` URL (plain `http` is accepted only for `localhost`/loopback),
  or the acknowledgement is not checked.
- The password leaves the sheet's model as soon as Sign In is pressed;
  it is held in memory by the sign-in session only until the session
  finishes, fails or is cancelled, and is never written to disk, logs
  or the account list.
- The code: whitespace is removed; anything but six digits is refused
  without a request. A wrong code keeps the Code stage with "The
  verification code is incorrect." A wrong password returns to
  Credentials with Apple's message.
- After the code is accepted the sheet reads the account's name and
  teams, adds the account, and closes.

## 3. Protocol (interop facts)

All requests are HTTPS. Requests to `gsa.apple.com` carry the anisette
headers (§4) and the client headers `X-Mme-Client-Info`,
`X-Xcode-Version`, `X-Apple-App-Info: com.apple.gs.xcode.auth`.

1. **Endpoints**: `GET https://gsa.apple.com/grandslam/GsService2/lookup`
   returns a property list whose `urls` dictionary names `gsService`,
   `secondaryAuth`, `trustedDeviceSecondaryAuth`, `validateCode`,
   `midStartProvisioning`, `midFinishProvisioning`.
2. **Operations** are XML property lists posted to `gsService`:
   `{Header: {Version: "1.0.1"}, Request: {o: <operation>, cpd: {…}, …}}`;
   the answer's `Response.Status.ec` is 0 on success, otherwise `em` is
   the message to show.
3. **SRP-6a** with the RFC 5054 2048-bit group, g = 2, SHA-256 (k =
   H(N | PAD(g)), u = H(PAD(A) | PAD(B)), K = H(S)).
   - `init`: `A2k` = A, `u` = account, `ps` = [`s2k`, `s2k_fo`]; answer
     `sp` (protocol), `s` (salt), `i` (iterations), `B`, `c` (cookie).
   - Password key: PBKDF2-HMAC-SHA256 over SHA-256(password) (`s2k`) or
     over its lower-case hex text (`s2k_fo`), 32 bytes; x = H(s |
     H(":" | key)) (the identity is not in x).
   - `complete`: `M1` = H(H(N) xor H(PAD g) | H(account) | s | A | B | K),
     `c`; answer `M2` (= H(A | M1 | K), checked), `np` (HMAC-SHA256 with
     key HMAC(K, "HMAC key:") over H of the negotiation transcript,
     checked), `spd`.
   - `spd` is AES-256-CBC (PKCS#7) with key HMAC(K, "extra data key:")
     and IV the first 16 bytes of HMAC(K, "extra data iv:"); it holds
     `adsid`, `GsIdmsToken`, `sk`, `c` and, when a second factor is
     needed, `status-code` 409 with `url`.
4. **Second factor** (headers add `X-Apple-Identity-Token` = base64 of
   "adsid:GsIdmsToken"): trusted devices — `GET
   trustedDeviceSecondaryAuth` (a 403 still allows typing a code), then
   `GET validateCode` with header `security-code`; text message — `PUT
   https://gsa.apple.com/auth/verify/phone` with
   `{"phoneNumber":{"id":1},"mode":"sms"}`, then `POST
   …/auth/verify/phone/securitycode` with the code. A wrong code is
   `ec` −21669 or an HTTP 4xx. After a code is accepted the SRP exchange
   is repeated.
5. **App token**: operation `apptokens` with `u` = adsid, `app` =
   [`com.apple.gs.xcode.auth`], `c`, `t` = GsIdmsToken, `checksum` =
   HMAC-SHA256(sk, "apptokens" | adsid | app names); the answer's `et` is
   "XYZ" (also the AAD) | 16-byte nonce | ciphertext | 16-byte tag,
   AES-GCM with `sk`, holding `t[app] = {token, expiry (ms)}`.
6. **Developer services** use headers `X-Apple-I-Identity-Id` = adsid and
   `X-Apple-GS-Token` = the app token. Teams and the developer's name come
   from the property-list service
   `https://developerservices2.apple.com/services/QH65B2/<action>.action?clientId=XABBG36SBA`
   (`listTeams`, `viewDeveloper`). Everything else uses App Store Connect
   API resources under `https://developerservices2.apple.com/services/v1/`
   (`bundleIds`, `bundleIdCapabilities`, `certificates`, `devices`,
   `profiles`), always sent as POST: a GET or DELETE carries
   `X-HTTP-Method-Override` and a JSON body
   `{"urlEncodedQueryParams": "<query>&teamId=<team>"}`; a POST or PATCH
   carries `data.attributes.teamId`.

## 4. Anisette data

GrandSlam requires device data ("anisette": `X-Apple-I-MD`,
`X-Apple-I-MD-M`, `X-Apple-I-MD-RINFO`, `X-Apple-I-MD-LU`,
`X-Mme-Device-Id`, client time, locale, time zone) that only Apple's
software computes.

- **macOS and Linux**: the user names an anisette server (protocol v3:
  `GET /v3/client_info`; a WebSocket `/v3/provisioning_session` that
  relays GrandSlam's `midStartProvisioning`/`midFinishProvisioning`;
  `POST /v3/get_headers`). Off by default; there is no default server.
  The sheet discloses that the server is a third party that sees the
  device data of every request (not the password or codes) and requires
  the acknowledgement. The device's provisioning (`adi_pb`) is kept with
  the account secrets and forgotten when the server changes.
- No route through the system's own frameworks is used.

## 5. Stored data

| What | Where |
|---|---|
| Account list (address, name, teams, token expiry) | `AppleAccounts/AppleAccounts.json` next to the signing store (`~/Library/Application Support/Ycode/AppleAccounts` on macOS, `~/.local/share/Ycode/AppleAccounts` on Linux; `YCODE_APPLE_ACCOUNTS` overrides). No secrets. |
| Token (adsid, app token, expiry) and anisette provisioning | macOS: the login keychain, generic passwords of service "Ycode Apple Accounts". Linux: `AppleAccounts/Secrets/*.sealed`, AES-GCM under the identity store's key (Secret Service or a 0600 key file). |
| Password, verification codes | Nowhere. |

## 6. Automatic provisioning with an account

For a bundle identifier, team, platform, entitlements and devices:
register missing devices (a 409 means already registered); find the App
ID by exact identifier or create it; add each capability the
entitlements need (a personal team skips paid capabilities and reports
them); reuse a development certificate whose private key is in Ycode's
identity store, otherwise create a key pair and CSR (RSA-2048, SHA-256)
and request a `DEVELOPMENT` certificate — on a personal team, only after
the user agrees to revoke the existing development certificates; delete
profiles named "Ycode Development: <bundle id>" and create a new one with
the certificate and devices; write it to the profiles folder as
`<UUID>.mobileprovision` (`.provisionprofile` for macOS).

## Evidence

| Claim | Level |
|---|---|
| §3 endpoints, operations, SRP parameters, spd/np, second factor, app tokens, developer-services rewriting | 1 (xtool, MIT, read at a6373094: `GrandSlam/*`, `DeveloperServices/*`) |
| §3 SRP-6a arithmetic | 1 (RFC 5054, tested with its Appendix B vectors) |
| §4 anisette fields and the v3 server protocol | 1 (xtool `Anisette/*`) |
| §4 a user-chosen server on both platforms | orchestrator's decision 2026-12-11 (`docs/beta7/b7-appleid.md`) |
| §6 provisioning order, capability table, free-team limits | 1 (xtool `ProvisioningOperation`, `AddAppOperation`, `FetchCertificateOperation`, `FetchProfileOperation`) |
| §1–§2 sheet layout and texts | Ycode's own design (HIG); Xcode's sheet was not observed for this spec — a parity observation is pending |
