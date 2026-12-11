# B7-CI: iOS tests on Ycode simulators in CI (arm64 Linux)

Beta 7 wave 2 workstream. The goal: a team can run its iOS app's tests on
Ycode simulators in CI, on arm64 Linux machines with KVM. This is a clean-room
workstream. It used only `specs/`, `docs/`, public documentation and Ycode's
own code.

## 1. Scope and files

| File | What |
|---|---|
| `.github/actions/ycode-simulator/action.yml` | The composite GitHub Action: inputs, outputs, and the steps that run the scripts |
| `.github/actions/ycode-simulator/scripts/*.sh` | One script per step (`check-host`, `install-ycode`, `prepare-runtime`, `prepare-sdk`, `boot-device`, `run-tests`, `shutdown-device`), the shared `lib.sh`, and the `ycrun test` stub |
| `.github/actions/ycode-simulator/scripts/runtimes.py` | Finds and selects a runtime by its `SystemVersion.plist` |
| `docs/CI-LINUX.md` | The user documentation: runner requirements, each step, the shell and GitLab recipe, licensing, and what has been tried |
| `docs/examples/ycode-simulator-tests.yml` | An example workflow. It is under `docs/`, so it does not run on Ycode's own CI |

This workstream did not change Ycode's own `.github/workflows`, Swift code
or shared files. It needs no hook lines from other workstreams.

## 2. Decisions

- **One set of scripts for every CI system.** The action's steps are shell
  scripts that read environment variables. They pass results to the next
  step through a state file (`$YCODE_CI_WORK/state.env`), and under GitHub
  Actions also as step outputs. So the GitLab or plain-shell recipe runs
  exactly the code that the action runs.
- **No Apple software in any cache or artifact.** The runtime is a copy on
  the runner (`runtime-path`), or a download from Apple for that runner with
  `ycode runtime download` (route B of `runtime-downloads.md`). The download
  happens only when the user sets `runtime-download: true`, because the spec
  says route B is "never automatic". The SDK is the user's own copy on the
  runner (`sdk-path`). The Actions cache holds only Ycode's own release and
  its command-line build. Reason: an Actions cache is shared across the
  repository's workflows, and pull requests can read the base branch's
  cache, so a cache of a runtime, an SDK or a device's saved state (which
  holds runtime memory) would give Apple's software to other people.
- **Warm state only where the disk persists.** The device has a fixed name
  in the data folder. On a self-hosted runner with a persistent `data-dir`,
  shutdown saves the device and the next job resumes it. On GitHub-hosted
  runners the save is skipped (`save-device-state: auto`), because nothing
  persists there.
- **The simulator tree comes from the release; `ycrun` and `ycode` may be
  built from source.** On Ubuntu 24.04, the release tarball's `ycode` does
  not start: its bundled libcurl needs glibc 2.43 and OpenSSL 3.2. This was
  seen with the 1.0.0-beta.4 tarball on the Thor (Ubuntu 24.04, glibc 2.39).
  Its `ycode-swb`, `ycodebuild` and `ycode-simhost` start. `ycrun` links the
  same Foundation, so it is expected to fail the same way. The install step
  therefore tests both tools. If either does not start, it builds them once
  from Ycode's source at the same version, with `--static-swift-stdlib`, and
  keeps only the two programs. The simulator tree is checked on Ubuntu 24.04
  by the release workflow, so it is always taken from the release.
- **The runner is its own simulator host** through ycrun's existing route:
  `ycrun remote setup --local`, then `ycrun simctl create/boot/bootstatus`.
  ycrun's settings (`YCRUN_CONFIG_DIR`) and the service configuration
  (`--config-dir`) go in the data folder. The defaults domain is `ycode-ci`.
  So a CI run does not touch the IDE settings of the runner's user or a
  simulator service that the machine runs. The launcher link and its
  configuration are made again on every run, so a new Ycode version takes
  effect.
- **`/dev/kvm` permissions.** On GitHub-hosted runners only, the action
  opens a closed `/dev/kvm` with a udev rule, which is the usual step there.
  On self-hosted runners it never runs `sudo`. It prints the `kvm` group
  command instead, as ycrun does.

## 3. The `ycrun test` contract (designed against; B7-SIMTEST builds it)

```
ycrun test (-project P | -workspace W) -scheme S -destination id=<UDID>
           [-testPlan N] [-only-testing:ID]... [-skip-testing:ID]... [-derivedDataPath DIR]
           [--junit FILE] [--attachments DIR]
```

Exit 0 means every test passed. Exit 1 means a build or a test failed. Exit
64 is a usage error. `ycrun test --help` exits 0, and the action uses this to
detect the verb. The flags have the same names as `xcodebuild test`'s.
`--junit` and `--attachments` are Ycode's. The device is the one the action
booted. B7-SIMTEST must confirm this contract or send the differences.
Changes go in one place: the argument list in `run-tests.sh`.

Until B7-SIMTEST is ready, `scripts/ycrun-test-stub.sh` takes the same
arguments. It builds the scheme's app with `ycode-ios-build-linux`,
installs and launches the app with `ycrun simctl`, takes a screenshot, and
writes those three steps as a JUnit suite marked `ycode-ci.stub = true`.
`test-runner: auto` uses `ycrun test` when it is there. This is why no
change is needed when B7-SIMTEST lands.

## 4. The dry run on the Thor

`act` is not installed on the Thor, so the scripts were run directly, in
the order of `docs/CI-LINUX.md` §5. The driver is
a small driver script in the workstream's scratch folder (outside the repository). Setup:

- **Ycode:** a release-layout tarball (`Ycode-1.0.0-beta.6-aarch64.tar.xz`
  with `SHA256SUMS.txt`), made from this branch's release build on the Thor
  (`make-release-tarball.sh`). It contains `ycrun`, `ycode`,
  `ycode-simhost`, the simulator tree with the shim, host libraries, guest
  frameworks, translator and guest tools, and `ycode-ios-build-linux`.
  `ycode-swb` was taken from an older Ycode release already on the machine.
  No download from the internet was made: the release download path was
  served from a local web server on the workstream's port.
- **Runtime:** the owner's iOS 27.1 runtime on the Thor, found through
  `runtime-path` (a folder of runtimes) and `runtime: 27.1`. It was used in
  place and not copied.
- **SDK:** the owner's SDK copy on the Thor (`YCODE_USER_SDK`).
- **Samples:** `ycode/Samples/TestHostSamples/HostPhone` (scheme
  `HostPhone`, SwiftUI) and `ycode/Samples/StreamSamples` (scheme `AVSync`,
  UIKit).
- **Device:** `ycode-ci-dryrun`, `iphone-18-pro`, iOS 27.1.
- **Linker:** the Thor has no `lld-18` package. A link named `ld64.lld` to
  the Rust toolchain's `rust-lld` (LLVM lld 23) was passed as `YCODE_LD64`.

The machine was shared and very busy during the runs: the load average was
67 to 155 on 14 cores.

| Run | Sample | Boot | Test step | Shutdown | Result |
|---|---|---|---|---|---|
| 1 | HostPhone | created, cold, 305 s | build failed in 8 s: `#Preview` needs the `PreviewsMacros` plug-in, which a Linux toolchain does not have | 16 s, not saved | JUnit with 1 failed case; step exit 1; total 329 s |
| 2 | AVSync | cold, 114 s | 531 s: build 9 s, install and launch 481 s (the launch restarts the device, a second cold boot), screenshot 1 s | 39 s, not saved | 3 of 3 stub cases passed; total 686 s |
| 3 | AVSync | cold, 257 s | 924 s (the restart took 5 min to the home screen) | 43 s, not saved | 3 of 3 passed; total 1224 s |

Steps 1 to 4 (host check, install, runtime, SDK) took 0 to 6 s in every
run. The first install downloaded and checked the tarball (6 s); later runs
reused the unpacked tree (0 s).

Before run 1 succeeded, two bugs in `lib.sh` were found and fixed: `ci_set`
overwrote the caller's `name` variable, and the state file was not exported
to the programs the steps run (the stub and `ycrun`).

**The saves failed.** In runs 2 and 3 the launcher could not pause the
guest within its fixed 15 s at shutdown ("not settled after 15000 ms",
about 100 threads still running), so the device was not saved. The
shutdown step at first still printed "saved". It now reads the launcher's
last line in the device log and warns. A resume of a saved device in the
next job is therefore not shown by this dry run.

Results, logs and screenshots of each run are in the workstream's scratch
folder (outside the repository).
The run 2 screenshot shows AVSync running on the device.

## 5. What is left

- **`ycrun test`.** Switch from the stub when B7-SIMTEST lands, and check
  its flags against §3.
- **Warm resume in CI.** Run two jobs back to back on a quiet machine and
  confirm that the second resumes the device.
- **The action under GitHub Actions.** Nobody ran `action.yml` itself: the
  scripts were run directly. Needs a self-hosted arm64 runner with KVM.
- **The source build of `ycrun` and `ycode`** for runners where the
  release's do not start (the path exists, but was not exercised, because
  the test tarball was built on the Thor itself).
- **GitHub's hosted arm64 runners.** Whether they have `/dev/kvm` is not
  known.

## 6. Candidates for later betas

- The release tarball's `ycode` (and probably `ycrun`) does not start on
  Ubuntu 24.04: its libcurl needs glibc 2.43 and OpenSSL 3.2. Ship them so
  they start there (as `ycode-airc` already does with its own loader), or
  publish them for Ubuntu 24.04. Then CI needs no source build.
- The launcher's save deadline (15 s) is fixed. Let a CI run set it
  (for example `YCODE_SNAPSHOT_DEADLINE_MS` through the launcher), or retry
  the pause, so busy runners keep their saved state.
- Installing a new build restarts the device. A way to install and launch
  into a running device would save a boot per CI job when no saved state
  exists.
- SwiftUI's `#Preview` macro has no plug-in on Linux, so most new SwiftUI
  apps do not build in CI. A Linux build of a `PreviewsMacros` stand-in
  that expands `#Preview` to nothing would fix this.

## 7. Decisions for the owner

- Should GitHub's hosted arm64 runners be supported if they turn out to
  have KVM? Each job there would download the runtime from Apple (the user's
  choice, `runtime-download: true`) and boot cold.
- The action never puts a runtime, an SDK or a device's saved state in the
  Actions cache, also not for private repositories. Keep this rule?
