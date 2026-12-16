# Running iOS tests on Ycode simulators in CI (arm64 Linux)

This page shows how a team runs its iOS app's tests on Ycode's simulator in
continuous integration, on arm64 Linux machines. There are two ways:

- **GitHub Actions:** the composite action
  [`.github/actions/ycode-simulator`](../.github/actions/ycode-simulator/action.yml).
  An example workflow is [docs/examples/ycode-simulator-tests.yml](examples/ycode-simulator-tests.yml).
- **GitLab CI, Jenkins, Buildkite or a plain shell:** the same steps as
  shell scripts (§5).

The action and the recipe run the same scripts, from
`.github/actions/ycode-simulator/scripts/`. Each script reads its settings
from environment variables and passes its results to the next script in a
state file. Under GitHub Actions the results are also step outputs.

Section 8 says what has been tried and what has not.

## 1. What a run does

1. Checks the runner: arm64 Linux, `/dev/kvm` that the runner's user can
   open, enough free space.
2. Installs Ycode from its aarch64 release tarball (with a SHA-256 check).
   The release's `ycrun` and `ycode` may not start on the runner (§3.2). In
   that case, the run builds them once from Ycode's source at the same
   version.
3. Finds the simulator runtime: your own copy on the runner, or, if you
   allow it, a download from Apple with Ycode's own route.
4. Checks your SDK copy and the build tools (LLVM's `ld64.lld`, Swift 6.4).
5. Makes the runner its own simulator host (`ycrun remote setup --local`),
   then finds or creates a device by name and boots it.
6. Builds and runs the scheme's tests with `ycrun test`, and collects the
   JUnit report, screenshots and logs.
7. Shuts the device down. If the data folder persists, the device's state
   is saved so that the next run resumes it.
8. Uploads the results folder as an artifact (GitHub Actions only).

## 2. The runner

| Need | Why |
|---|---|
| arm64 (aarch64) Linux | Ycode's simulator runs the runtime's arm64 code in KVM micro-VMs ([SIMULATOR-LINUX.md](SIMULATOR-LINUX.md) §2). x86-64 runners cannot run devices. |
| `/dev/kvm`, readable and writable by the runner's user | One KVM VM per guest process. Add the user to the `kvm` group once (`sudo usermod -aG kvm <runner user>`), then restart the runner service. |
| About 40 GB free in the data folder | A runtime is about 16 GB unpacked, plus about 8 GB for the archive while a download unpacks. Each saved device state is about 3 GB. With `runtime-path` (no download), 20 GB is enough. |
| `tar`, `xz`, `curl`, `sha256sum`, `python3`, `flock`, `setsid` | The scripts and Ycode's launcher use these. |
| Swift 6.4 and LLVM's `ld64.lld` (`lld-18`) | These build the app with your SDK copy ([sim-link.md](../specs/simulator/sim-link.md) §10.1). Swift also builds `ycrun` where the release's does not start. |
| A host kernel with the KVM SVE fix | See [postmortem-kvm-sve.md](postmortem-kvm-sve.md). `ycrun remote setup` probes for it on hosts with SVE. |

Where you can get such a runner:

- **A self-hosted runner** on an arm64 server or board: Ampere, AWS Graviton
  *bare-metal* instances (`*.metal`; Graviton VM instances have no
  `/dev/kvm`), or an NVIDIA Jetson. This is the recommended setup. Its disk
  keeps your runtime, your SDK copy and the device's saved state between
  runs, so later boots are warm. **Tried** on an NVIDIA Jetson Thor (Ubuntu
  24.04, 14 cores), with the scripts run directly (§8).
- **GitHub-hosted arm64 runners** (`ubuntu-24.04-arm`): **not tried.**
  GitHub documents KVM for its x86-64 Linux runners. We have not confirmed
  that its arm64 runners have `/dev/kvm`. If they do not, the action's first
  step stops with "This runner has no /dev/kvm". If `/dev/kvm` is there but
  closed to the user, the action opens it with a udev rule, which is the
  usual step on hosted runners. Even with KVM, a hosted runner keeps
  nothing between runs: every boot is cold, and with `runtime-download` the
  runtime is downloaded from Apple again on every run.
- **Other CI services' arm64 machines:** these work if they give you
  `/dev/kvm` (bare metal, or a VM with nested virtualization). Check with
  `test -r /dev/kvm -a -w /dev/kvm`.

## 3. The steps in detail

The variables in this section are the scripts' settings. The action's inputs
set them (`sdk-path` sets `YCODE_USER_SDK`, and so on; see `action.yml`).

### 3.1 Check the runner (`check-host.sh`)

This step stops with a message that tells you what to change when one of
these is true: the runner is not arm64 Linux, there is no `/dev/kvm`, the
user cannot open `/dev/kvm`, the data folder has too little space, or a tool
is missing. `YCODE_DATA` is the data folder. Its default is a folder in the
runner's temporary folder. Give a persistent folder on self-hosted runners.
On a GitHub-hosted runner only, a closed `/dev/kvm` is opened with a udev
rule (`YCODE_CI_KVM_UDEV_RULE=never` turns this off). This step never runs
`sudo` on a self-hosted runner.

### 3.2 Install Ycode (`install-ycode.sh`)

- **Where Ycode comes from.** The default is the release of the action's own
  version: `Ycode-<version>-aarch64.tar.xz`, checked against the release's
  `SHA256SUMS.txt`, and unpacked into `<data>/ci-tools`. A later run on the
  same disk uses the unpacked copy. `ycode-tarball` (`YCODE_CI_TARBALL`, with
  `ycode-tarball-sha256` or a `SHA256SUMS.txt` next to it) installs a tarball
  that is already on the runner. `ycode-path` (`YCODE_CI_YCODE_PATH`) uses an
  unpacked release folder.
- **The simulator tree** (`ycode-simd`, the shim, the host libraries, the
  shader translator and the guest tools) always comes from the release. It is
  built to run on plain distributions: the release workflow checks it on
  Ubuntu 24.04 ([SIMULATOR-LINUX.md](SIMULATOR-LINUX.md) §5.1).
- **`ycrun` and `ycode`.** The release builds these for the Flatpak runtime.
  On Ubuntu 24.04 they do not start, because their bundled libcurl needs
  glibc 2.43 and OpenSSL 3.2 (this was seen with the 1.0.0-beta.4 tarball on
  Ubuntu 24.04). With `build-cli: auto`, the step checks whether they start.
  If they do not, it builds the two tools from Ycode's source at the same
  version (`swift build -c release --static-swift-stdlib`). It keeps only the
  two programs, in `<data>/ci-tools/cli-<version>`. The GitHub action builds
  from its own checkout. Elsewhere, set `YCODE_CI_SOURCE` to a clone of the
  release tag. The first build takes about half an hour on four cores. After
  that, the Actions cache or the runner's disk keeps the result.
- **What may be cached.** With `cache-ycode`, the Actions cache keeps
  `<data>/ci-tools`, which holds only Ycode's own files (MIT). The Actions
  cache never holds the runtime, the SDK or a device. A cache is shared with
  every workflow of the repository, and pull requests can read the base
  branch's cache. A cache of Apple's software would therefore share it with
  other people.

### 3.3 The runtime (`prepare-runtime.sh`)

Apple's simulator runtimes are Apple software. Each user gets them for
themselves ([runtime-downloads.md](../specs/simulator/runtime-downloads.md)).
Ycode and this action never host, mirror or cache runtimes for anyone. The
step uses the first runtime it finds, in this order:

1. `runtime-path` (`YCODE_CI_RUNTIME_PATH`): a `RuntimeRoot`, or a folder of
   Ycode runtimes. The runtime is used where it is and is not copied. On a
   self-hosted runner, put your own runtime there once. Ways to do this:
   `ycrun remote setup --copy-runtime` from your Mac, the IDE's runtime
   wizard, or `ycode runtime import` with a bundle exported by
   `xcodebuild -downloadPlatform iOS -exportPath` on your Mac.
2. A runtime already in `<data>/runtimes`, for example one downloaded
   earlier.
3. Only with `runtime-download: true` (`YCODE_CI_RUNTIME_DOWNLOAD=true`):
   `ycode runtime download <platform> [--version V | --build B] --yes`, which
   is route B of the spec. Ycode asks Apple's asset service for the runtime
   and describes the runner truthfully. It downloads the runtime, checks its
   size and SHA-256, decrypts it with python-aea (MIT; installed from PyPI
   into `<data>/runtimes/.tools`) and reads the disk image with 7-Zip 23 or
   later. Downloading from Apple is your choice, so it is off by default.

`runtime` (`YCODE_CI_RUNTIME`) chooses a version (`27.1`; `27` selects the
newest 27.x) or a build (`24A94401`). The default is the newest runtime
found.

### 3.4 The SDK and the build tools (`prepare-sdk.sh`)

To build an iOS app on Linux, Ycode uses your own copy of Xcode's simulator
platform and toolchain resources: `YCODE_USER_SDK`, a folder with
`Platforms/iPhoneSimulator.platform` and
`Toolchains/XcodeDefault.xctoolchain/usr/lib/{swift,clang}`. The tests also
load XCTest from that folder. Ycode does not ship the SDK, and this action
does not download or cache it. Put the folder on a self-hosted runner's disk
once. On a hosted runner, get it from storage that only you can read, before
the action runs. The step also finds LLVM's `ld64.lld` (`YCODE_LD64`; on
GitHub-hosted runners it installs `lld-18` when the linker is missing) and
the Swift toolchain (`YCODE_SWIFT_BIN`).

### 3.5 Boot a device (`boot-device.sh`)

- **The runner as its own host.** The step runs
  `ycrun remote setup --local --data <data> --sim-tree <release>/lib/ycode-sim --runtime-root <runtime> --no-device --no-build --yes`,
  then `ycrun remote test local`. ycrun's settings go in
  `<data>/ycrun-config` (`YCRUN_CONFIG_DIR`), with the defaults domain
  `ycode-ci`, so the run does not touch any Ycode IDE settings of the
  runner's user.
- **The device** is found by name (`device-name`, default
  `ycode-ci-<device-type>`) in `ycrun simctl list -j devices`. If there is
  none, the step creates it with `ycrun simctl create`. It then boots the
  device with `ycrun simctl boot` and waits with `ycrun simctl bootstatus`
  (`boot-timeout`, default 900 s).
- **Warm state.** Ycode's launcher saves a device at shutdown and resumes it
  at the next boot ([snapshot.md](../specs/simulator/snapshot.md) §12). On a
  runner whose data folder persists, the second and later runs resume the
  device instead of booting it cold. `erase-device: true` starts from a
  clean device. If jobs run concurrently on one runner, give each job its
  own `device-name`, for example with the runner's name.

### 3.6 Build and run the tests (`run-tests.sh`)

The step runs `ycrun test` (§4) with the project or workspace, the scheme
and the device. It writes these files to the results folder
(`<work>/results`, or `results-dir`):

| File | What |
|---|---|
| `junit.xml` | One `testcase` per test, with failures and their messages |
| `attachments/` | The test run's attachments, as `ycrun test` writes them |
| `screenshots/` | Screenshots from the run, and `final.png` (the screen at the end) |
| `logs/test.log` | The build and test output |
| `logs/<device>.log` | The device's launcher log for this run |

The step's exit status is the test run's exit status. The step outputs are
`tests` and `failures`, and the job summary shows a table of all steps.

### 3.7 Shut down (`shutdown-device.sh`)

This step always runs, also after a failure. With `save-device-state: auto`,
the device is saved when the runner is self-hosted. On GitHub-hosted runners
it is erased instead, because nothing persists there. `keep-running: true`
leaves the device running for later steps of the job. The step reads the
launcher's log to say whether the save worked; if it did not, it warns and
the next job boots cold (§6).

## 4. `ycrun test`

The action calls `ycrun test` with the arguments below. Ycode's B7-SIMTEST
workstream is building `ycrun test`. Until a Ycode release has it, the
action uses a stub with the same arguments
(`scripts/ycrun-test-stub.sh`, `test-runner: stub`).

```
ycrun test (-project P.xcodeproj | -workspace W.xcworkspace) -scheme S
           -destination id=<UDID>
           [-testPlan NAME] [-only-testing:Target[/Class[/method]]]... [-skip-testing:…]...
           [-derivedDataPath DIR]
           [--junit FILE] [--attachments DIR]
```

The exit status is 0 when every test passed and 1 when a build or a test
failed. A usage error exits 64. `ycrun test --help` exits 0. The action uses
this to detect whether the installed Ycode has `ycrun test`.

The stub does not run XCTest. It does three things, each reported as a
JUnit test case in a suite marked `ycode-ci.stub = true`:

1. Builds the scheme's app with `ycode-ios-build-linux`.
2. Installs and launches the app with `ycrun simctl install` and
   `ycrun simctl launch`.
3. Takes a screenshot with `ycrun simctl io screenshot`.

This lets you set up and try the pipeline today. The job summary says
"stub steps … not XCTest" so that a stub run cannot be taken for a test run.

## 5. The recipe for other CI systems

Run the scripts in order in one job, with the same environment. They need a
copy of the action's folder: clone Ycode at the release tag, which also
gives the source for §3.2.

```sh
set -eu
git clone --depth 1 --branch "v$YCODE_VERSION" https://github.com/MarcoDotIO/Ycode.git ycode-src
ci=ycode-src/.github/actions/ycode-simulator/scripts

export YCODE_CI_WORK=$PWD/.ycode-ci            # the run's work folder and state file
export YCODE_DATA=/srv/ycode-data              # persistent on a self-hosted runner
export YCODE_CI_VERSION=$YCODE_VERSION
export YCODE_CI_SOURCE=$PWD/ycode-src          # used only if the release's ycrun does not start
export YCODE_CI_RUNTIME=27.1
export YCODE_CI_RUNTIME_PATH=/srv/ycode-data/runtimes   # or YCODE_CI_RUNTIME_DOWNLOAD=true
export YCODE_USER_SDK=/srv/ycode-sdk           # your own copy (§3.4)
export YCODE_CI_DEVICE_NAME=ycode-ci-$(hostname)
export YCODE_CI_PROJECT=MyApp.xcodeproj YCODE_CI_SCHEME=MyApp

sh "$ci/check-host.sh"
sh "$ci/install-ycode.sh"
sh "$ci/prepare-runtime.sh"
sh "$ci/prepare-sdk.sh"
sh "$ci/boot-device.sh"
status=0
sh "$ci/run-tests.sh" || status=$?
sh "$ci/shutdown-device.sh"
exit $status
```

The results are in `$YCODE_CI_WORK/results`, and `junit.xml` is there.
`$YCODE_CI_WORK/summary.md` is the summary table.

A GitLab CI job with these steps:

```yaml
ios-tests:
  tags: [arm64, kvm]          # your self-hosted runner's tags
  variables:
    YCODE_VERSION: "1.0.0-beta.7"
    YCODE_DATA: /srv/ycode-data
    YCODE_USER_SDK: /srv/ycode-sdk
    YCODE_CI_RUNTIME: "27.1"
    YCODE_CI_RUNTIME_PATH: /srv/ycode-data/runtimes
    YCODE_CI_PROJECT: MyApp.xcodeproj
    YCODE_CI_SCHEME: MyApp
  script:
    - sh ci/ycode-tests.sh        # the block above
  artifacts:
    when: always
    paths: [.ycode-ci/results]
    reports:
      junit: .ycode-ci/results/junit.xml
```

Use a shell or custom executor. A Docker executor works only if the
container gets `/dev/kvm` (`--device /dev/kvm`) and the data folder as a
volume. This has not been tried.

## 6. Limits today

- **SwiftUI macros.** An app or test target that uses the SDK's SwiftUI
  macros (`#Preview`, for example) does not build on Linux yet. The macros'
  compiler plug-ins (`PreviewsMacros`) are part of Apple's toolchain for
  macOS, and a Linux toolchain does not have them
  ([sim-link.md](../specs/simulator/sim-link.md) §10.1,
  [SIMULATOR-UX.md](SIMULATOR-UX.md)). The build stops with "plugin for
  module 'PreviewsMacros' not found". UIKit apps build. So do SwiftUI apps
  that do not use those macros, for example with `#Preview` blocks inside
  `#if DEBUG && os(macOS)` or moved to a file the CI build leaves out.
- **The iOS 27 SDK's UIKit needs the scene life cycle.** An app without a
  scene delegate stops at launch (sim-link.md §10.1).
- **The linker.** Any LLVM `lld` called by the name `ld64.lld` works. On a
  machine without the `lld-18` package, a link named `ld64.lld` to another
  LLVM lld, such as Rust's `rust-lld`, worked in the dry run. Pass it as
  `YCODE_LD64`.
- **Cold boots take minutes.** On the Thor, a cold boot of an iPhone to
  its home screen took between 1.5 and 5 minutes, depending on what else the
  machine was running.
- **Installing an app restarts the device.** Ycode's simulator installs and
  launches apps as the device starts, so `ycrun simctl launch` of a new
  build restarts the device. With a saved state that takes seconds. Without
  one it is a second cold boot.
- **A save can fail on a busy machine.** At shutdown the simulator pauses
  the guest to save it, and gives up after 15 s. With other work keeping
  every core busy, the guest's threads did not pause in time and the device
  was not saved (twice in the dry run, with a load average of 100 to 150 on
  14 cores). The shutdown step then says "not saved" and warns. The next job
  boots cold; nothing else is lost. A device is also saved only once it has
  been up for 30 s after its home screen (`YCODE_WARM_SAVE_SETTLE_S`).

## 7. Privacy and licensing

- No Apple runtime, SDK, key or index goes into the Actions cache, an
  artifact, a log or this repository. The results folder holds your app's
  reports, screenshots and logs only.
- `runtime-download` is the user's choice. It downloads from Apple for that
  one runner only, and it never signs in to an Apple account.
- On GitHub-hosted runners the action uses `sudo` for two things: the udev
  rule for `/dev/kvm` and, when they are missing, the packages `lld-18`,
  `7zip` and Swift's build dependencies. On self-hosted runners it never uses
  `sudo`.

## 8. What has been tried

| What | Status |
|---|---|
| The scripts end to end on an arm64 Linux machine with KVM (Jetson Thor, Ubuntu 24.04): install from a release-layout tarball with its SHA-256 (served by a local web server), the runtime from a path on the runner, the SDK, setup, device create and cold boot, the stub's build, install, launch and screenshot, JUnit, shutdown | **Works.** See [beta7/b7-ci.md](beta7/b7-ci.md) §4 for the recorded runs |
| A failing build reported as a failed JUnit case | **Works** (a sample with `#Preview`, §6) |
| Resuming a saved device in the next job | **Not shown.** Both saves failed on a fully loaded machine (§6). The resume itself is Ycode's warm boot, which is in use outside CI |
| The action under GitHub Actions (`action.yml` itself, caching, artifact upload) | **Not run.** The scripts behind each step were run directly; `act` was not available |
| GitHub's hosted arm64 runners | **Not tried**: KVM is not confirmed (§2) |
| Downloading the release from GitHub, and building `ycrun` and `ycode` from source on a runner where the release's do not start | **Not tried.** The run used a local tarball, built on the same machine, so its programs started |
| `runtime-download` in CI | **Not tried in CI.** The same `ycode runtime download` command is in use outside CI ([SIMULATOR-LINUX.md](SIMULATOR-LINUX.md) §5.1) |
| `ycrun test` with XCTest and XCUITest | Waits for B7-SIMTEST. The stub ran in its place |
| GitLab CI | **Not run.** The recipe is the same scripts in the same order |
| watchOS, tvOS, visionOS devices | **Not tried.** The scripts accept the platform, but the stub and the defaults are for iOS |
