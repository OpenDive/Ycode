# Beta 7: B7-POOL (device fleets: pools, pause, saved states, limits)

Workstream B7-POOL of 1.0.0-beta.7 (`docs/ROADMAP-1.0.md`, wave 2): fleet
operations for CI and agents on a Ycode simulator host. Clean room: written
from `specs/simulator/snapshot.md` (§2.7, §6, §12), `docs/SIMULATOR-LINUX.md`,
`specs/ide/ycrun.md`, `specs/ide/device-hub.md`, the launcher
(`ycode/scripts/ycode-sim.sh`), Ycode's own code, systemd's and the Linux
kernel's public documentation (cgroups v2, `systemd-run --scope`,
`signal(7)`, `proc(5)`).

## 1. Warm pools

`ycrun pool up <pool> --device-type <type> [--runtime <rt>] --count <n> [--ttl 30m] [--from-state <state>] [--memory 6G] [--cpus 4]`

1. Admission (§4) for all devices at once.
2. The members are **created devices** of the host (`<pool> 1` … `<pool> n`,
   directories `<pool>-1` …), so every `ycrun simctl` verb, Run and both
   IDEs see them. The template (`<pool>-template`) is ycrun's own, not listed.
3. The template boots cold (or is restored from a saved state), settles at
   its home screen (the launcher's `settled` marker, then 120 s in all:
   snapshot.md §12.3 gives 60 s as safe, a busy host needs more), and stops
   with a save. Its stop may wait up to 180 s for the guest to go quiet
   (`YCODE_WARM_STOP_DEADLINE_MS`, a new launcher variable; the default 15 s
   gave up on a host at load 55–85, where the first boot's 230 threads took
   about 70 s to settle).
4. Each member gets its own copy of the template's saved run, **relocated**
   to the member's directory (`ycode-simd --relocate-snapshot`, §1.2), and a
   reset script (`members/<n>/reset.sh`).
5. Every member is started by its reset script: the template's directory is
   copied into place, the relocated saved run installed as the device's
   current saved run (with the member's own fingerprint, inode record and
   sync id), and the launcher restores it in place.

Every device the fleet starts (template, members, `ycrun pause`-able runs)
gets roomier launcher watchdogs than the IDE's (`FleetHost.fleetEnvironment`):
`YCODE_WARM_FRAME_TIMEOUT_S=300` (a restore must draw a new frame),
`YCODE_WARM_STOP_DEADLINE_MS=90000` and `YCODE_WARM_STOP_TIMEOUT_S=180`
(a stop with a save). With the defaults (90 s, 15 s, 120 s) a busy shared
host ended good restores and skipped saves.

`pool take <pool> [--ttl <time>] [--wait <s>] [--client <name>] [-j]` leases a
ready member at once (a `flock` on the pool, one shell command): prints
`<lease id> <UDID>`. `pool renew <pool> <lease> [--ttl]` extends it.
`pool release <pool> <lease | device> [--wait]` returns it: the member's run
is ended **without a save** (SIGKILL to its session), its directory replaced
by the spare copy of the template made ahead (or a new copy), its relocated
saved run installed again, and the launcher restores it. With `--wait` the
command waits until the device is ready again and prints the reset time.
`pool status [<pool>] [-j]` (each member's state, lease, PSS memory and last
reset; the host's free memory and load), `pool list`, `pool down <pool>`
(ends every run, erases the members and the template, removes the records
and the created devices).

Expired leases and members whose run ended (a crash, the launcher's
`YCODE_SIM_TIMEOUT_MS`) are reset by the next pool command (any client):
`reconcile` in `FleetPool.prelude`. A member that fails three resets in a
row stays `failed` (its `reset.log` says why) until `pool down`.

### 1.1 Records on the host

`<data>/ycrun/pools/<pool>/`: `pool.conf`, `.lock`, `template.snapshot/`
(hard links of the template's saved run), `members/<n>/{device, state, lease,
snapshot/, reset.sh, reset.log, reset.pid, times, failures}`. Spare copies:
`<data>/devices/.<pool>-<n>.spare` (made at the lowest I/O and CPU priority
after a reset). Lease: `<id> <expires, epoch s> <client>`.

### 1.2 Relocation (contract)

A copied device keeps the guest path of its source (`ycode-device-path`,
`DeviceRelocation.swift`), so every guest path in a saved run stays valid.
The host paths do not: a restore opens read-only host files and maps file
regions by recorded host path. `SnapshotRelocation` (YcodeDarwinKernel)
rewrites exactly three fields, at the top level of their records, when they
name a path at or below the old device directory: host file (kind 21) tag 2,
region (kind 5) tag 7, shared file view (kind 6) tag 6. Every other byte of
the manifest is kept (records, order, header, `createdAt`); page files are
shared by hard link. `ycode-simd --relocate-snapshot <src> <dst> <old dev>
<new dev>` writes `dst/manifest.ysnap` and `dst/device-path`, and prints how
many host paths it rewrote and how many other fields still name the old
directory (guest paths; expected).

### 1.3 The launcher's warm query (contract)

`YCODE_WARM_QUERY=1 ycode-sim.sh --device … <the run's arguments>` prints
`YCODE-WARM fingerprint|snapshots|runs|simd|timeout-ms|slots <value>` and
exits before it takes the device lock or a boot slot; in cold mode it prints
`YCODE-WARM unavailable` and exits 3. ycrun uses it so a saved run it
installs carries the exact fingerprint the next start computes.

## 2. Pause and resume

`ycrun pause <device>` / `ycrun resume <device>`: SIGSTOP / SIGCONT to the
device's whole session (launcher, `ycode-simd` and its helpers). A stopped
vCPU thread returns from `KVM_RUN` with `EINTR` and does not run again until
SIGCONT, so every vCPU and every host-side thread stops: no guest
instructions, no frames, no host CPU. Pause waits until every task of the
session is in state `T` and prints the time; resume waits until none is,
then asks the device's control socket (`--control state`) and prints both
times. Guest clocks keep their host time base (as after a host sleep). Only
devices ycrun started (pid file) can be paused, and only after the launcher's
run has settled (a run that is still being watched could be judged hung).
`simctl shutdown` and Device Hub's Shut Down continue a paused device first,
so it stops with a save.

## 3. Saved device states

`ycrun state save <device> <name> [--overwrite]` (shut-down devices),
`state restore <name> <device>`, `state create <name> <new device name>`,
`state list [-j]`, `state delete <name>`. A state is
`<data>/ycrun/states/<name>/{state.conf, device/, snapshot/}`: the device
directory copied with `cp --reflink=auto` (copy-on-write where the file
system has it: Btrfs, XFS with reflink, APFS through cp -c; a full copy on
ext4), and the device's last saved run linked (hard links: its files are
never written after they are made) when its sync id matches. A restore puts
both into a shut-down device of the same type and runtime, relocating the
saved run when the paths differ; the next boot resumes it. Saving a paused
device is not offered (its memory is not on disk; candidate below).

## 4. Limits and admission

`ycrun limits [-j]` (the host's memory, load, CPUs, whether limits apply,
the admission rules and every device's limits), `limits set <device>
[--memory 6G] [--cpus 4]`, `limits clear <device>`, `limits check <device>…`,
`limits admission [--min-free-memory 4G] [--device-memory 4G] [--max-load 2]
[--on|--off]`. A device with limits starts inside
`systemd-run --user --scope -p Delegate=yes -p MemoryMax=… -p MemorySwapMax=0
-p CPUQuota=…%` (cgroups v2); Delegate=yes keeps ycode-simd's own scheduling
cgroups (scheduling-policy.md §4.7) inside the scope. Without a systemd user
manager the run starts without limits and its log says so. Admission:
before every ycrun start and pool up, the host must keep `min-free-memory`
free after the devices' share (their memory limit, else `device-memory`)
and its 1-minute load per CPU must be at most `max-load`;
`YCRUN_ADMISSION=off` skips it. Rules: `<data>/ycrun/limits/admission.conf`;
limits: `<data>/ycrun/limits/<device>.conf`.

## 5. Boot slots

The launcher's boot slots (`YCODE_SIM_SLOTS`, default 3) are held by a
running device for its whole run, so a host running a pool of n needs at
least n slots (plus other users'); `pool up` says so when n is larger.

## 6. Device Hub

Ycode-only UI (HIG with Liquid Glass), the same on both IDEs, from
`FleetHubText` / `FleetHub` (YcodeSimControl):

- A Ycode simulator's context menu (and More Actions on Linux), after Open
  in New Window: **Pause** (running) or **Resume** (paused), **Save State…**
  (shut down; asks for a name), **Restore State ▸** (the saved states of the
  same type and OS; shut down), **Resource Limits…** (Memory and CPUs
  choices, the host's numbers), **Return to Pool** (a leased pool device).
- The sidebar's **Pools** section: a glass card per pool (name, type and OS,
  a dot per device: ready green, leased blue, busy orange, paused grey,
  failed red, with tooltips; the summary; memory in all) and **Take Device**.
  Read every 5 s while the hub shows.

## How to run

```sh
ycrun pool up ci --device-type iphone-duo --count 3 --ttl 30m
read lease udid < <(ycrun pool take ci --client "$CI_JOB_ID")
ycrun simctl install "$udid" App.app && ycrun simctl launch "$udid" com.example.app
ycrun pool release ci "$lease"
ycrun pool down ci
```

Tests: `swift test --filter "Fleet|SnapshotRelocation"` (units),
`HubFleetTests` (macOS hub, offscreen; `YCODE_B7_SHOTS=<dir>` for pictures),
`YCODE_IDE_B7POOL=<prefix>` walk (Linux hub; `YCODE_IDE_POOL_SAMPLE=1` for
the sample host), and the live test on a host:
`YCODE_POOL_LIVE=1 swift test --filter FleetLiveTests`.

Recorded live run (the Simulator-track host, debug test build, one device
slot, 2026-12-11, load 49.6 at the start and 14.9 at the end):
`poolLifecycle()` passed in 591.9 s. `pool up --count 2` 408.8 s; `pool take`
0.05 s; `renew` 0.04 s; `pause` refused three times while the member was
still settling, then 0.38 s; `resume` 0.19 s; a screenshot right after the
resume 0.61 s; `release --wait` 32.0 s; a second `take` 0.10 s; `state save`
of the running member refused ("shut it down first"); `simctl shutdown` with
save 74.3 s; `state save` 6.9 s; `state restore` 1.4 s; `limits set
--memory 6G --cpus 4` 0.10 s; `pool down` 16.9 s; `state delete` 1.3 s. The
test spawns ycrun with posix_spawn and waitpid and reads its output from
files: in the Linux test runner Foundation's Process did not reap the
finished ycrun, and the parent's copies of a Pipe's write ends kept reads
from ending, so the first two attempts hung after `pool up` succeeded.

## Measurements

The Simulator-track host (arm64 Linux, 14 CPUs, 122 GB, ext4), iOS 27.2,
iPhone Duo, release build, 2026-12-11, each run inside one shared device slot
(`ycode-device-slot`), at most 3 devices. The host is shared and was very
busy: the 1-minute load is given next to every number. A third run was
started at load 17 for representative numbers, but the load rose to 46–77
within minutes and stayed there; no measurement could be taken below 28, so
these are busy-host figures (the owner may want a rerun on a quiet host).

| What | Result | Load |
|---|---|---|
| `pool up --count 3` (template cold boot + settle + save, 3 members restored) | 384 s (template 347 s, members ready 28 s after their start; 1539 host paths relocated per member); another run 467 s | 37–79 |
| `pool take` (lease, one locked shell command on the host) | 69 / 180 / 443 ms (first take after `up`); 30–39 ms later; earlier run 65–71 ms | 81–123 |
| `pool take` with none ready | exit 1 at once, with the hint `--wait` | 81 |
| `pool release --wait` (kill, template copy back, relocated saved run, restore, home screen) | 30.4 / 31.3 / 39.1 s; the member's own reset 25.5–27.4 s; 27.7 s, 36.4 s later | 106–148 |
| Restored member: home screen after start | 15–17 s (launcher log) | 80–150 |
| Memory, 3 ready members (PSS) | 4.3–5.7 GB each, 13.0–19.7 GB in all over the runs (template's pages shared by hard link) | 79–126 |
| Template stop with a save | 78 s pause (guest quiet after ~70 s), 3.7 GB, manifest 115 MB | 55 |
| `limits set --memory 6G --cpus 4`, then a release | the member's ycode-simd runs in `ycrun-ycode-pool-a-1-….scope`: `memory.max 6442450944`, `cpu.max 400000 100000` | 123 |
| Admission at load 118–126 | refused: `9.02 per CPU, the limit is 2.00` (`limits admission --max-load 30` for these runs) | 126 |
| `pool up --count 2` | 410 s (template cold boot 156 s to the home screen); another run: template home screen 95–102 s | 17–117 |
| `pool release --wait`, quieter moments | 18.8 s; 38.0 s (member reset 35.1 s); a member reset 16.6 s | 46–75 |
| `state save` of a shut-down member whose stop saved its run | 7.5 s: device folder 581 MB full copy (ext4) in 1.1 s, saved run 3.6 GB hard-linked; 6.3 s (601 MB in 1.0 s, 4.7 GB linked) | 47–81 |
| `state save` of a member without a saved run (data only) | 1.4 s (431 MB copied in 1.0 s) | 97 |
| `state restore` (with the saved run, relocated) | 5.5 s; data only 1.4 s | 51–97 |
| `state restore` again | 7.9 s | 55 |
| Boot of a restored state with its saved run | home screen 21.3 s / 22.1 s after start (a restore, not a cold boot); first screenshot 19.3 s / 28.9 s after `simctl boot` | 49–64 |
| Shutdown of a member (stop with a save) | 79 s (saved); 41 s (not saved, before the roomier stop deadline) | 86–97 |

Pause and resume (`ycrun pause` / `ycrun resume`, a pool member restored
from the pool's saved run; load 80–120):

| What | Result | Load |
|---|---|---|
| Resume: every task of the session running again | 52, 61, 70, 106, 106, 147 ms; 52, 64, 65, 78, 87, 93, 102 ms | 64–99 |
| Resume: the device's control socket answers | 96, 120, 144, 148, 161, 188, 214 ms; 74, 88, 89, 104, 120, 133, 164 ms | 64–99 |
| `ycrun resume` command, end to end (local host, no ssh) | 250–353 ms (one 1484 ms); 190–296 ms | 64–99 |
| A screenshot right after the resume (a fresh frame) | 0.65–0.92 s (one 2.0 s); 0.48–3.7 s | 67–94 |
| Host CPU of the paused device's whole session over 20 s | 0 ticks (twice) | 67–86 |

So a paused device is interactive again in about 0.1–0.2 s. Pause is refused
until the launcher's run has settled and, after a restore, the guest has
drawn its first new frame: at load 90–150 a restored member drew it only
after 60–90 s (or not at all within the launcher's 90 s, which then ended the
run; ycrun's fleet starts now give it 300 s, see §1).

## What is left (candidates)

- Saving a paused device (memory to disk without a stop): a snapshot
  capture of a paused run.
- A member's in-guest identity is the template's (its memory came from the
  template's run); tools that read the guest's own device name see the
  template's.
- Limits for runs the IDEs start (they go through the launcher directly,
  not through ycrun's start).
- `YcrunDeviceFiles.stopCommand` (SimHub.swift, not B7-POOL's) ends a run
  that outlives its grace with `kill -KILL -- -"$p"`; dash, the host's
  `/bin/sh`, rejects `--`, so only the launcher is killed (its fallback) and
  ycode-simd is left to `YCODE_EXIT_WITH_PARENT`. `kill -KILL -"$p"` fixes it
  (B7-POOL fixed the same form in its own commands).
- A cold first boot on the Simulator-track host at load 50–100 once stopped
  in the guest's data-migration screen (progress bar at about half, new
  processes still spawning) and did not reach the home screen in 1500 s;
  the next attempt at load 20–80 took 347 s. For the simulator's owners.
- The launcher's watchdog defaults (90 s first frame after a restore, 15 s
  stop settle) are tight for a busy shared host; the IDE's runs use them too.

## Hooks in shared files

- `ycode-simd/main.swift`: one line, `--relocate-snapshot` (`SnapshotRelocateCommand.swift`).
- `scripts/ycode-sim.sh`: the warm query (a comment and one line before the
  device lock; one line at the top of `cold_exec`), one documented variable
  (`YCODE_WARM_STOP_DEADLINE_MS`, its use in the stop's environment).
- `YcodeSimControl/Ycrun.swift`: a usage line and one `case` (the `Fleet` tools).
- `YcodeSimControl/Simctl.swift`: `start` checks admission; `startCommand` wraps the launch in the device's limits.
- `YcodeSimControl/SimHub.swift`: the stop continues a paused device first.
- `YcodeUI/Window/DevicesController.swift`: the fleet menu items; the Pools section.
- `ycode-ide/DeviceHubWindow.swift`: the fleet menu items; the Pools section; the sheets overlay.
- `ycode-ide/ShellDriver.swift`: `YCODE_IDE_B7POOL` in the switch list and its walk line.
