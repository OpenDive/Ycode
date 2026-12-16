#!/bin/sh
# Step 5: set this runner up as its own simulator host and boot a device
# (docs/CI-LINUX.md §3.5).
#
# The device lives in the data folder under a fixed name, so on a runner
# whose data folder persists (self-hosted) the next job finds it again and,
# with warm boot, resumes its saved state in seconds instead of booting cold.
# Nothing of the device, the runtime or the SDK is put in a CI cache.
#
# Environment:
#   YCODE_CI_DEVICE_TYPE   Ycode device type (default iphone-18-pro; `ycrun simctl list devicetypes`)
#   YCODE_CI_DEVICE_NAME   the device's name (default ycode-ci-<type>; make it unique per
#                          concurrent job on one runner, e.g. with the runner's name)
#   YCODE_CI_ERASE         true: erase the device before booting (a clean device, no warm state)
#   YCODE_CI_BOOT_TIMEOUT  seconds to wait for the boot (default 900)
#   YCODE_CI_SETUP_ARGS    more options for `ycrun remote setup` (e.g. --tcp-port N --udp-port N
#                          when the machine already serves Ycode's link on the default ports)
set -eu
. "$(dirname "$0")/lib.sh"

ci_group "Boot a Ycode simulator device"
t0=$(date +%s)
data=${YCODE_DATA:?run check-host.sh first}
root=${YCODE_CI_RUNTIME_ROOT:?run prepare-runtime.sh first}
: "${YCRUN:?run install-ycode.sh first}"
type=${YCODE_CI_DEVICE_TYPE:-iphone-18-pro}
name=${YCODE_CI_DEVICE_NAME:-ycode-ci-$type}

# ycrun's settings for this runner, kept with the data folder and apart from
# any Ycode IDE settings of the runner's user.
ci_set YCRUN_CONFIG_DIR "$data/ycrun-config"
ci_set YCODE_DEFAULTS_DOMAIN ycode-ci
ci_set YCODE_SIM_RUNTIME "$root"

# This machine as its own simulator host: the data folders, the launcher and
# its configuration, the guest tools (ycrun remote setup --local; it changes
# nothing that is already right).
# The launcher's link and configuration name the tree they were made for:
# they are made again on every run, so a new Ycode version takes effect.
# The service's settings go in the data folder, never in the user's
# ~/.config/ycode, where a simulator service of the machine may keep its own.
rm -f "$data/bin/ycode-sim" "$data/bin/ycode-sim.conf"
setup_log=$YCODE_CI_WORK/remote-setup.log
# shellcheck disable=SC2086 # YCODE_CI_SETUP_ARGS: extra words for ycrun remote setup
if ! "$YCRUN" remote setup --local --data "$data" --config-dir "$data/config" --sim-tree "$YCODE_CI_SIM_TREE" \
    --runtime-root "$root" --no-device --no-build --no-probe --min-free-gb 1 --yes ${YCODE_CI_SETUP_ARGS:-} > "$setup_log" 2>&1; then
    # A setup that lists things still missing (packages for building Ycode
    # itself, firewall ports for the link) exits 1; the test below decides.
    ci_log "ycrun remote setup listed things to do (most concern serving other computers):"
    sed 's/^/    /' "$setup_log"
fi
if ! "$YCRUN" remote test local > "$YCODE_CI_WORK/remote-test.log" 2>&1; then
    sed 's/^/    /' "$YCODE_CI_WORK/remote-test.log"
    ci_fail "This runner is not ready to run devices (ycrun remote test local, above)."
fi

# The device: found by name, else created.
devices() { "$YCRUN" simctl --local list -j devices; }
pick='
import json, sys
name, root = sys.argv[1], sys.argv[2]
for runtime, devs in json.load(sys.stdin).get("devices", {}).items():
    for d in devs:
        if d.get("name") == name and d.get("runtimeRoot", root) == root:
            print("\t".join([d["udid"], d.get("state", ""), d.get("dataPath", ""), d.get("logPath", "")]))
            sys.exit(0)
sys.exit(1)
'
if found=$(devices | python3 -I -c "$pick" "$name" "$root"); then
    udid=$(printf '%s' "$found" | cut -f1)
    state=$(printf '%s' "$found" | cut -f2)
    devdir=$(printf '%s' "$found" | cut -f3)
    devlog=$(printf '%s' "$found" | cut -f4)
    ci_log "device: $name ($udid), $state"
else
    udid=$("$YCRUN" simctl --local create "$name" "$type" "$YCODE_CI_RUNTIME_VERSION" | tail -n 1) ||
        ci_fail "Could not create a $type device on the ${YCODE_CI_RUNTIME_VERSION} runtime (ycrun simctl list devicetypes lists the types)."
    state=Shutdown
    found=$(devices | python3 -I -c "$pick" "$name" "$root") || found=""
    devdir=$(printf '%s' "$found" | cut -f3)
    devlog=$(printf '%s' "$found" | cut -f4)
    ci_log "device: created $name ($udid), a $type on ${YCODE_CI_RUNTIME_VERSION}"
fi
ci_set YCODE_CI_UDID "$udid"
ci_set YCODE_CI_DEVICE_NAME "$name"
ci_set YCODE_CI_DEVICE_LOG "$devlog"

if ci_bool "${YCODE_CI_ERASE:-false}" && [ "$state" = Shutdown ]; then
    "$YCRUN" simctl --local erase "$udid"
    ci_log "erased (a clean device; no saved state)"
fi
# A saved state (snapshot.md §12) is in <data>/snapshots/<device folder> (which a
# device that was never saved holds only a lock file in).
warm=no
[ -n "$devdir" ] && [ -n "$(find "$data/snapshots/$(basename "$devdir")" -mindepth 1 ! -name .lock -print 2> /dev/null | head -n 1)" ] && warm=yes
ci_set YCODE_CI_WARM "$warm"

# Boot and wait.
case $state in
    Booted) ci_log "already booted (left running by an earlier step)" ;;
    *)
        "$YCRUN" simctl --local boot "$udid" || ci_fail "ycrun could not boot $name."
        if ! timeout "${YCODE_CI_BOOT_TIMEOUT:-900}" "$YCRUN" simctl --local bootstatus "$udid"; then
            tail -n 40 "$data/ycrun/"*.log 2> /dev/null | sed 's/^/    /' || true
            ci_fail "$name did not finish booting within ${YCODE_CI_BOOT_TIMEOUT:-900} s (its log is above)."
        fi
        ;;
esac
ci_set YCODE_CI_BOOTED_BY_ACTION "$([ "$state" = Booted ] && echo no || echo yes)"
boot_time=$(ci_duration "$t0")
ci_log "booted in $boot_time"
ci_endgroup
ci_summary "| Device | $name ($type, ${YCODE_CI_RUNTIME_VERSION}), booted in $boot_time$([ "$warm" = yes ] && echo ', resumed from its saved state' || echo ', cold') |"
