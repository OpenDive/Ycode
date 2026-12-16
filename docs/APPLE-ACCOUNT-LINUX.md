# Sign in with an Apple Account on Linux

Ycode can sign in to an Apple Account (Settings ▸ Accounts ▸ **+** ▸ Apple
Account) and then sign apps automatically with that account's teams. On
Linux, sign-in needs one more thing that Xcode on a Mac does not: an
**anisette server**. The sign-in sheet starts with the address of a server
that you run yourself on this computer with a macOS backend, the setup that
completed sign-in in our tests. This page tells you how to
choose one, how to run your own, how to check it, and how to sign in.

The behaviour and formats are in
[specs/ide/apple-account.md](../specs/ide/apple-account.md). The design
decisions are in [beta7/b7-appleid.md](beta7/b7-appleid.md).

## What anisette data is, and why you need a server

Apple's sign-in service (GrandSlam) and its developer services accept a
request only if it carries **anisette data**: headers that identify the
device and contain a one-time password (`X-Apple-I-MD`, `X-Apple-I-MD-M`,
`X-Apple-I-MD-RINFO` and others). Only Apple's own software can compute
these values. Ycode doesn't include that software and doesn't download it.

Instead, Ycode asks an anisette server that you choose. The server computes
the data and Ycode adds it to its requests. Ycode speaks only the server's
**v3 protocol**:

1. `GET /v3/client_info`: the client description and user agent to send.
2. The first time only, provisioning: Ycode sends Apple's start request,
   relays the answer to the server over a WebSocket
   (`/v3/provisioning_session`), sends the server's reply to Apple, and gives
   Apple's answer back to the server. The server returns the provisioning
   data, which Ycode keeps sealed with the account secrets.
3. Before each request to Apple: `POST /v3/get_headers` for a fresh set of
   headers.

The sign-in sheet's Server field starts with `http://127.0.0.1:6971`
(see "Choose a server"). Nothing is sent to it, or to any server, until you
tick the acknowledgement and press Sign In.

**What the server sees.** The anisette server is a third party: it is not
run by Apple or by Ycode. It sees the device data of each request that Ycode
sends to Apple for your account, and when the request is sent. It never sees
your password (Apple receives only a cryptographic proof of it) or the
verification codes you type. If you run the server on your own computer,
the third party is the server's software.

## Choose a server

**What worked in our test (2026-12-15).** Sign-in completed on an ARM64 Linux
computer, through two-factor authentication, app tokens and the team list,
with a server that you run yourself: anisette-server-rs with its **macOS
backend**, a **current macOS client profile**, and **fresh** provisioning
state (see "Run a macOS-backed server in Docker"). The same account with the
public `mac-ani.jkcoxson.com` server got a refused text message and, after
the code was accepted, a second two-factor challenge. A
[public iloader report](https://github.com/nab138/iloader/issues/1304)
describes the same difference: mac-ani advertises an old macOS 10.12.6
client profile, and a fresh state with a current profile completed
two-factor authentication. Servers that compute device data with
**Android's** libraries have been reported to fail the two-factor steps too
(xtool issues #345 and #378).

- **Your own macOS-backed server (recommended, and the default text).** The
  Server field starts with `http://127.0.0.1:6971`, the address of the
  Docker command below. The server software is then the only third party.
  This is the setup that completed sign-in in our test. If nothing runs
  there, Sign In says it can't connect.
- **`https://mac-ani.jkcoxson.com`.** A public server that runs macOS
  anisette, xtool's default since xtool 1.23.0 and first on iloader's
  current list; the sheet offers it with one click after some failures. It
  did not complete two-factor authentication in our 2026-12-15 test (see
  above). A third party runs it: it sees the device
  data of your requests to Apple, never your password or your codes. The
  acknowledgement starts unticked, so Ycode sends nothing to it until you
  tick the box.
- **anisette-v3-server** (Dadoum's image; "Run anisette-v3-server in
  Docker"). It computes its data with Android's libraries and got -29003 from
  Apple in our tests (see Troubleshooting).
- **Servers known to be Android-based.** When the address is one of these,
  the sheet shows a warning under the field: "Two-factor authentication may
  fail with this server…". It is a warning only; you can still sign in.
  The list is from iloader (its "Old android servers", read 2026-12-15):
  `ani.sidestore.io`, `ani.stikstore.app`, `ani.sidestore.app`,
  `ani.sidestore.zip`, `ani.846969.xyz`, `ani.neoarz.xyz`, `ani.xu30.top`,
  `anisette.wedotstud.io`. SideStore's current server,
  `new.ani.sidestore.io`, is not on it.

After one of the failures below, the sheet may offer **Use
mac-ani.jkcoxson.com** when another server is selected. The button puts that
address in the field and unticks the acknowledgement. These symptoms can
also occur with a macOS-derived server, so the suggestion is an option rather
than a diagnosis. The relevant failures are:

- -29003 when the server is provisioned ("possible environment mismatch");
- a 403 on a text-message request, while no text is sent;
- "Apple accepted the code, then asked for two-factor authentication again.";
- -80046 ("This action cannot be completed at this time").

The sheet doesn't show the button when the field already holds
`mac-ani.jkcoxson.com`.

## Run a macOS-backed server in Docker

[anisette-server-rs](https://github.com/fdkevin0/anisette-server-rs) is a v3
server (GPL-2.0 source) with a macOS backend. This is the command of our
successful test, with the image pinned to the digest we used. Publish the
port **on this computer only** (`127.0.0.1`), and give the server a new,
empty volume:

```sh
docker run -d --name anisette-macos \
  -p 127.0.0.1:6971:6969 \
  --volume anisette-macos_data:/data \
  -e ANISETTE_STATE_DIR=/data \
  -e ANISETTE_LISTEN=0.0.0.0:6969 \
  -e 'ANISETTE_MACOS_CLIENT_INFO=<MacBookPro18,3> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>' \
  -e 'ANISETTE_MACOS_USER_AGENT=akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0' \
  ghcr.io/fdkevin0/anisette-server-rs@sha256:6ae1da55d55fe666d5b6baf4067b3ee2aa65bb252d3cd205b81a327308eab27c \
  --backend macos
```

- The client profile and user agent are the current-macOS values that the
  iloader report above used. They are compatibility values. They don't
  describe your computer.
- **Change the profile only together with a new volume.** iloader's report
  saw a refusal (-22410) when old provisioning state was reused with a new
  profile. Ycode forgets its own saved provisioning when you change the
  server address.
- The server is ready when `curl -s http://127.0.0.1:6971/v3/client_info`
  answers with the profile above. Then run the checks in "Check the server"
  with `--server http://127.0.0.1:6971`.

**Disclosure.** The project's image contains Apple's macOS `adid` program and
runs it in an x86-64 emulator, so it works on ARM64 and x86-64 Linux (read
the project's `docs/compatibility.md` and `THIRD_PARTY_NOTICES.md`). Ycode
never downloads, bundles or loads that program. Read the server's own
documentation before you run it, and decide whether you accept this.

## Run anisette-v3-server in Docker

[anisette-v3-server](https://github.com/Dadoum/anisette-v3-server) is an open
source v3 server with a Docker image. Publish its port **on this computer
only** (`127.0.0.1`). Keep its data in a named volume so that it survives
container updates:

```sh
docker run -d --restart always --name anisette-v3 \
  -p 127.0.0.1:6969:6969 \
  --volume anisette-v3_data:/home/Alcoholic/.config/anisette-v3/lib/ \
  dadoum/anisette-v3-server
```

This is the command from the server's README with one change: `-p 6969:6969`
becomes `-p 127.0.0.1:6969:6969`, so other computers on your network can't
reach the server.

**Disclosure.** On its first start, the server downloads Apple's libraries
for anisette data by itself, from Apple, into its volume. Ycode never
downloads, bundles or loads these libraries. Read the server's own
documentation before you run it, and decide whether you accept this.

The server is ready when its client info answers:

```sh
curl -s http://127.0.0.1:6969/v3/client_info
```

The server's older v1 address (`GET /`) can answer with an error. Ycode
doesn't use it.

## Check the server

Before you sign in, check the server with the same code that sign-in uses:

```sh
ycode appleid anisette-check --server http://127.0.0.1:6969
```

The check gets the client info, runs the provisioning session (the WebSocket
goes to the anisette server; Ycode sends Apple's two provisioning requests
itself, as sign-in does), and gets one set of headers. It shows each stage,
how long it took, and the **names** of the headers it got. It never shows
their values. No account and no password are involved.

```
anisette-check: https://anisette.test
  The server is a third party: it sees the device data of the requests Ycode sends to Apple, never a password or code.
  provisioning state: in memory only: Settings › Accounts has no anisette server yet, and choosing one there starts a new provisioning
  ok      client_info             0 ms GET /v3/client_info (anisette server)
  ok      lookup                  0 ms GrandSlam lookup (Apple, sent by Ycode)
  ok      start_provisioning      0 ms start machine provisioning (Apple, sent by Ycode)
  ok      provisioning_session    0 ms WebSocket /v3/provisioning_session: identifier and Apple's start data (anisette server)
  ok      finish_provisioning     0 ms finish machine provisioning (Apple, sent by Ycode)
  ok      provisioning_result     0 ms WebSocket: Apple's answer in, provisioning data out (anisette server)
  ok      get_headers             0 ms POST /v3/get_headers (anisette server)
  header names: X-Apple-I-Client-Time, X-Apple-I-MD, X-Apple-I-MD-LU, X-Apple-I-MD-M, X-Apple-I-MD-RINFO, X-Apple-I-TimeZone, X-Apple-Locale, X-MMe-Client-Info, X-Mme-Device-Id
anisette-check: ok in 2 ms
```

(This output is from Ycode's tests, against a fake server; real times are
longer.)

Options:

| Option | Effect |
|---|---|
| `--server <url>` | The server. `https://`, or plain `http://` for this computer only (`localhost`, `127.0.0.1`, `::1`), the same rule as the sign-in sheet |
| `--json` | The report as JSON (stages, times, header names, the error, the exit status) |
| `--fresh` | Provision again in memory, even if this server's provisioning is saved |
| `--verbose` | Each request to Apple: its method and path, the names of the headers Ycode set (on Linux also every header name libcurl sent, and the HTTP version), the key names of the request's property list, the HTTP status, and Apple's `Status` (`ec`, `em`). Then checks: whether the device headers were the same on every request, whether the device ID is the one the provisioning session used, and whether the start and end data passed between Apple and the server unchanged; and the provisioning requests' `Accept-Language` and `X-MMe-Country` values. It never shows a value; long token-like text in Apple's message shows as `<redacted>` |

With `--verbose`, a refused finish looks like this (from Ycode's tests, on
macOS; on Linux each request also has a "sent by libcurl" line, and header names
are title-cased, as `X-Apple-I-Md-Lu`; HTTP header names don't depend on case):

```
  FAILED  finish_provisioning     1 ms finish machine provisioning (Apple, sent by Ycode)
  requests to Apple (--verbose; names only, never values):
    1. GET gsa.apple.com/grandslam/GsService2/lookup → 200
       headers set by Ycode: User-Agent, X-Apple-I-Locale, X-Apple-I-TimeZone, X-Apple-I-TimeZone-Offset, X-MMe-Client-Info, X-MMe-Country, X-Mme-Device-Id
    2. POST gsa.apple.com/grandslam/MidService/startMachineProvisioning → 200, Status ec 0
       headers set by Ycode: Accept, Accept-Language, Content-Type, User-Agent, X-Apple-I-MD-LU, X-MMe-Client-Info, X-MMe-Country, X-Mme-Device-Id
       body keys: Header{}, Request{}
    3. POST gsa.apple.com/grandslam/MidService/finishMachineProvisioning → 401, Status ec -45061, em "refused <redacted>"
       headers set by Ycode: Accept, Accept-Language, Content-Type, User-Agent, X-Apple-I-MD-LU, X-MMe-Client-Info, X-MMe-Country, X-Mme-Device-Id
       body keys: Header{}, Request{cpim}
    the same X-Mme-Device-Id, X-MMe-Client-Info and X-Apple-I-MD-LU on every request to Apple: yes
    X-Mme-Device-Id is the UUID the provisioning session got as its identifier: yes
    the spim the server got is Apple's (same bytes): yes
    the cpim Apple got is the server's (same bytes, base64 text in a <string>): yes
    provisioning requests' Accept-Language en_US, X-MMe-Country US
anisette-check: provisioning failed: Provisioning with the anisette server failed: gsa.apple.com answered 401 (-45061: refused <redacted>)
```

**Where the provisioning goes.** Sign-in keeps one provisioning per Ycode
user, sealed with the account secrets and tagged with its server. If you
choose another server in the sign-in sheet, Ycode forgets the old
provisioning. The check follows the same rule:

- If Settings ▸ Accounts already uses this server, the check keeps the
  provisioning where sign-in keeps it. A later sign-in then reuses it, and
  the next check skips provisioning (and says so).
- Otherwise the check keeps the provisioning in memory and discards it when
  it ends. Your saved provisioning, if any, doesn't change.

The check's second line tells you which one applied.

## Apple's root certificate

Apple's account and developer-services hosts (`gsa.apple.com`,
`developerservices2.apple.com`) use certificates issued by Apple's own root,
**Apple Root CA**. macOS trusts it. The CA bundles of Linux distributions don't
include it, so these requests fail with "self-signed certificate in
certificate chain".

Ycode trusts Apple Root CA **only for its own Apple Account requests**: https
requests to `apple.com` hosts from Apple Account sign-in, the anisette check
and developer services. All other connections from Ycode, and the rest of your
system, are unchanged. For those requests Ycode uses your system's CA bundle
plus Apple Root CA.

Ycode doesn't include the certificate. The first time it needs it, Ycode:

1. downloads "Apple Inc. Root" from Apple's public certificate authority page
   (`https://www.apple.com/appleca/AppleIncRootCertificate.cer`, an ordinary
   https download that your system already trusts);
2. checks its SHA-256 fingerprint:
   `B0B1730ECBC7FF4505142C49F1295E6EDA6BCAED7E2C68C5BE91B5A11001F024`.
   If the fingerprint is different, Ycode refuses the certificate and says so;
3. keeps it as `Trust/AppleRootCA.cer` in Ycode's Apple Accounts folder (next to
   Ycode's identity store, or in `YCODE_APPLE_ACCOUNTS` if you set it). The
   CA file for Apple's hosts, `Trust/apple-hosts-ca.pem`, is written next to it.

To use your own copy instead (for example on a computer without internet
access), set `YCODE_APPLE_ROOT_CA` to a PEM or DER certificate file before you
start Ycode or `ycode`:

```sh
export YCODE_APPLE_ROOT_CA=$HOME/certs/AppleIncRootCertificate.cer
```

Ycode trusts that file as it is, without the fingerprint check. Use only a copy
that you trust.

These requests use the system's `libcurl.so.4`, which Swift's networking
library already needs.

The provisioning session (the WebSocket to the anisette server) also uses that
library, as a plain connection. Many distributions build libcurl without
WebSocket support (Ubuntu 24.04 is one), so Ycode does the WebSocket protocol
itself. Your libcurl needs no WebSocket support.

## Sign in

1. Open the Linux IDE: Ycode ▸ Settings… ▸ Accounts ▸ **+** ▸ *Apple
   Account* ▸ **Continue**.
2. The Server field shows `http://127.0.0.1:6971`, or the server you
   used last time. The acknowledgement is not ticked: nothing is sent to the
   server until you tick it and press Sign In.
3. Type your Apple Account and password. Keep the server, or type another
   one (`https://…`, or `http://127.0.0.1:6969` for the server below). If a
   warning shows under the field, read "Choose a server". Read the
   disclosure and tick the acknowledgement. Press **Sign In**.
4. Type the six-digit code from your other device (or press *Send Code by
   Text Message* and type that code). Press **Continue**.
5. The account appears in the list. Select it to see its teams (Name, Role).
6. Optional: open a project, choose the team in Signing & Capabilities with
   automatic signing on, and build.
7. To sign out, select the account and press **−**.

If step 3 or 4 fails, the red line under the sheet shows a short message.
The full error, with its URL and status, is in the sign-in log (below).

Apple can change these private services, or restrict accounts that use them
outside Xcode. Use a separate Apple Account for development.

## Troubleshooting

`ycode appleid anisette-check` ends with one of these exit statuses:

| Exit | Meaning | What to do |
|---|---|---|
| 0 | The server works: provisioning (or the saved provisioning) and headers | Sign in |
| 1 | The server can't be used: it is unreachable, isn't a v3 server, answered `client_info` with an error, or the address breaks the rule (plain `http://` to another computer, no scheme) | `docker ps` shows the container? `curl -s http://127.0.0.1:6969/v3/client_info` answers? On the first start, wait until the server has its libraries (`docker logs anisette-v3`). Use `https://` for a server on another computer |
| 2, with "Apple's root certificate" or "SHA-256 fingerprint" | Ycode couldn't get Apple Root CA, or the download didn't match its fingerprint | Check that `https://www.apple.com` is reachable, or set `YCODE_APPLE_ROOT_CA` (see "Apple's root certificate") |
| 2 | Provisioning failed. The last line shows the server's message (for example `the server answered StartProvisioningError: …`) or Apple's message with its code | A server message: see the server's logs; delete and re-create its volume if its libraries are damaged. Apple's message: try again later; if Apple refuses again, try with `--fresh` |
| 2, at `finish_provisioning` with "answered 401 (-29003: … possible environment mismatch.)" | Apple refuses the anisette server's own provisioning environment, not Ycode's requests. On 2026-12-15, dadoum/anisette-v3-server 2.2.2 (client info `<MacBookPro13,2> <macOS;13.1;22C65> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`, user agent `akd/1.0 CFNetwork/808.1.4`, a CFNetwork from a much older macOS than 13.1) got -29003 at this step every time. With the same Ycode on the same computer, SideStore's public v3 server (client info `<MacBookPro13,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`, `akd/1.0 CFNetwork/811.5.4 Darwin/16.7.0`) passed all seven stages | Use a server that runs macOS anisette, ideally your own with a current client profile ("Run a macOS-backed server in Docker"); the sheet also offers **Use mac-ani.jkcoxson.com**. To compare servers, run `ycode appleid anisette-check --server <url> --verbose`. The check doesn't change your saved settings (see "Where the provisioning goes"). A public server is a third party: it sees the device data of the requests Ycode sends to Apple, never your password or a code |
| 2, at `finish_provisioning` with "answered 401" | Apple refused to finish the device's provisioning | Run the check again with `--verbose` and keep its output: it shows what Ycode sent (names only) and Apple's `Status`. Try once more with `--fresh` |
| 2, at `provisioning_session` with "WebSocket" | The connection to the server's `/v3/provisioning_session` failed or the server refused the upgrade | Check that the server is a v3 server and that no proxy sits between Ycode and an `https://` server |
| 3 | Provisioning worked, but the server didn't return headers | Restart the container. If Settings ▸ Accounts uses this server, its saved provisioning may be stale: choose another address in the sheet and then this one again (that forgets it), or check with `--fresh` |
| 64 | The command was typed wrong | `ycode appleid --help` |

The FAILED line shows the stage that failed, and whether the anisette server
or Apple answered it.

### Teams missing after sign-in

If the account appears in Settings ▸ Accounts with no teams, the sign-in
worked but Ycode couldn't read the teams. The sign-in log has a line that
starts with "teams not read" and gives the reason. Read them again:

```sh
ycode appleid teams
```

With more than one Apple Account, add `--account <Apple ID>`. The command
prints each team's name and ID (and its status, when it isn't active), saves
them, and exits with a non-zero status and a short reason when Apple's answer
can't be read. An account
with no paid membership has only its personal team. A team you have left,
or whose membership has ended, may be missing or shown with its status.

## If the code doesn't arrive

- **The code step says "Apple didn't send a code to your other devices (…)".**
  Apple refused to notify your devices; the reason in brackets is Apple's.
  You can still type a code: on an iPhone, iPad or Mac signed in to the same
  Apple Account, get a verification code in Settings (under Sign-In &
  Security), or press *Send Code by Text Message*.
- **The code step asks for a code, but no device shows a notification.**
  A successful request response does not establish that a device displayed
  the notification. Public reports from xtool's users
  name two causes: Advanced Data Protection on the account (xtool issue #407:
  turning it off helped), and anisette data from a server built on Android's
  libraries (xtool issue #378, error -80046; xtool now uses a server that runs
  macOS anisette). A code can be generated manually in Apple Account settings
  on a trusted device. You can also try another anisette server or a text
  message.
- **"Apple didn't send a text message (Apple answered 403: …)".** The sign-in
  stays open: type a code from a device instead. Ycode asks for the account's
  trusted numbers first and uses the first one; Apple's own reason is in the
  brackets. This 403 also occurred with the public mac-ani server on
  2026-12-15. It does not identify the server's backend. A freshly
  provisioned macOS-backed server with a current client profile completed
  sign-in in our test ("Run a macOS-backed server in Docker").
- **"Apple's server answered 503 (busy or refused). Try again later."** Apple's
  edge refused the request before looking at the account. xtool's users see
  the same (xtool issues #404, #510); it was once caused by a User-Agent that
  didn't match the anisette server's client info. Ycode sends the server's
  own. Wait, then sign in again (a new code is needed).

- **"Apple accepted the code, then asked for two-factor authentication
  again."** Ycode observed successful code validation, followed by another
  2FA challenge on the next password exchange. This happened with the
  public mac-ani server on 2026-12-15, so switching from an Android-based
  server to mac-ani is not a guaranteed fix. The anisette device profile or
  saved provisioning state may be involved. A freshly provisioned
  macOS-backed server with a current client profile completed sign-in in our
  test: see "Run a macOS-backed server in Docker". Use a new volume when you
  change the profile.

## The sign-in log

Ycode writes one line per request of a sign-in to standard error (start the
IDE from a terminal to see it). Set `YCODE_APPLEID_LOG=0` to turn it off.

```
ycode appleid: POST gsa.apple.com/grandslam/GsService2 (init) → 200, Status ec 0 in 412 ms
ycode appleid: POST gsa.apple.com/grandslam/GsService2 (complete) → 200, Status ec 0, au trustedDeviceSecondaryAuth in 380 ms
ycode appleid: password exchange 1: status-code 409, url trustedDeviceSecondaryAuth
ycode appleid: device identity: init and complete the same: yes
ycode appleid: second factor required (409, url trustedDeviceSecondaryAuth, mode trustedDevice)
ycode appleid: GET gsa.apple.com/auth/verify/trusteddevice → 403, "Could not connect to iCloud" in 301 ms
```

Each line has the method, host and path, the GrandSlam operation, the HTTP
status, Apple's `Status` (`ec`, `au`, `em`) or reason, the type and size of
an answer Ycode can't read, and the time. Each password exchange adds its
status and whether the device (device ID, local user, machine ID, routing
info, client info, user agent) stayed the same, as "same" or "changed",
never the values; requests
to the anisette server appear too (`POST <server>/v3/get_headers`). It never
shows a header value, a body, your password, a code or a token.
