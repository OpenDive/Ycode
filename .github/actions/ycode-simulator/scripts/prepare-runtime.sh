#!/bin/sh
# Step 3: the simulator runtime (docs/CI-LINUX.md §3.3).
#
# Apple's runtimes are never part of Ycode, of this action or of a cache it
# writes. The runtime is the user's own copy: a folder already on the runner
# (a self-hosted runner's disk), or, only when runtime-download is true,
# fetched from Apple for this runner by Ycode's own route
# (`ycode runtime download`, specs/simulator/runtime-downloads.md §6.1 route B).
#
# Environment:
#   YCODE_CI_PLATFORM          iOS (default), watchOS, tvOS or visionOS
#   YCODE_CI_RUNTIME           a version (27.1; 27 = the newest 27.x) or a build (24A94401); default: the newest
#   YCODE_CI_RUNTIME_PATH      a RuntimeRoot on this runner, or a folder of runtimes (default: $YCODE_DATA/runtimes)
#   YCODE_CI_RUNTIME_DOWNLOAD  true: when no runtime fits, download it from Apple (default false)
set -eu
. "$(dirname "$0")/lib.sh"

ci_group "Prepare the simulator runtime"
t0=$(date +%s)
data=${YCODE_DATA:?run check-host.sh first}
platform=${YCODE_CI_PLATFORM:-iOS}
wanted=${YCODE_CI_RUNTIME:-}
runtimes=$data/runtimes
find_runtime() {
    python3 -I "$YCODE_CI_SCRIPTS/runtimes.py" "$platform" "$wanted" "$@"
}

how=""
if [ -n "${YCODE_CI_RUNTIME_PATH:-}" ]; then
    found=$(find_runtime "$YCODE_CI_RUNTIME_PATH") || ci_fail "runtime-path: no $platform runtime ${wanted:+$wanted }in $YCODE_CI_RUNTIME_PATH (see above)"
    how="on the runner"
elif found=$(find_runtime "$runtimes" 2> /dev/null); then
    how="in the data folder"
elif ci_bool "${YCODE_CI_RUNTIME_DOWNLOAD:-false}"; then
    # Route B, which the user turned on: Ycode asks Apple's asset service for
    # the runtime, describing this machine truthfully, downloads and checks
    # it, decrypts it with python-aea and reads its disk image with 7-Zip.
    mkdir -p "$runtimes"
    aea=$runtimes/.tools/python-aea
    if ! "$aea/bin/python3" -I -c 'import aea' > /dev/null 2>&1; then
        ci_log "setting up python-aea (MIT) in $aea"
        if ! { python3 -m venv "$aea" && "$aea/bin/pip" install --disable-pip-version-check -q python-aea==1.1.0; }; then
            ci_fail "Could not set up python-aea (needs python3-venv and access to PyPI)."
        fi
    fi
    if ! command -v 7zz > /dev/null 2>&1 && ! command -v 7z > /dev/null 2>&1; then
        if ci_github_hosted && sudo -n true 2> /dev/null; then
            sudo apt-get install -y -qq 7zip > /dev/null
        fi
        command -v 7zz > /dev/null 2>&1 || command -v 7z > /dev/null 2>&1 ||
            ci_fail "runtime-download needs 7-Zip 23 or later (apt-get install 7zip)."
    fi
    select=""
    if [ -n "$wanted" ]; then
        if printf '%s' "$wanted" | grep -Eq '^[0-9]+[A-Z][0-9]+[a-z]?$'; then select="--build $wanted"; else select="--version $wanted"; fi
    fi
    ci_log "no $platform runtime ${wanted:+$wanted }on this runner: Ycode downloads it from Apple for this runner (runtime-download is true)"
    # shellcheck disable=SC2086 # $select is two words or none
    YCODE_RUNTIMES_DIR=$runtimes ycode runtime download "$platform" $select --yes ||
        ci_fail "ycode runtime download $platform failed (see above)."
    found=$(find_runtime "$runtimes") || ci_fail "The download finished but no $platform runtime fits in $runtimes."
    how="downloaded from Apple for this runner"
else
    ci_fail "No $platform runtime ${wanted:+$wanted }on this runner. Give runtime-path (a RuntimeRoot from your own Xcode, copied to the runner), or set runtime-download: true to have Ycode fetch it from Apple for this runner (docs/CI-LINUX.md §3.3)."
fi

root=$(printf '%s' "$found" | cut -f1)
rversion=$(printf '%s' "$found" | cut -f3)
rbuild=$(printf '%s' "$found" | cut -f4)
ci_log "runtime: $platform $rversion ($rbuild), $how: $root"
ci_set YCODE_CI_RUNTIME_ROOT "$root"
ci_set YCODE_CI_RUNTIME_VERSION "$rversion"
ci_set YCODE_CI_RUNTIME_BUILD "$rbuild"
ci_endgroup
ci_summary "| Runtime | $platform $rversion ($rbuild), $how; $(ci_duration "$t0") |"
