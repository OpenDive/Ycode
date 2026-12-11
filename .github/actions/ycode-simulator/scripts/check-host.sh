#!/bin/sh
# Step 1: is this runner able to run Ycode simulators? (docs/CI-LINUX.md §2)
#
#   arm64 Linux, /dev/kvm that this user can open, room in the data folder,
#   and the few tools the later steps use.
#
# Environment:
#   YCODE_DATA               Ycode's data folder (default: $RUNNER_TEMP/ycode-data, else ~/.local/share/ycode)
#   YCODE_CI_MIN_FREE_GB     free space the data folder needs (default 40; 20 with a runtime given)
#   YCODE_CI_KVM_UDEV_RULE   auto (default): on GitHub's hosted runners only, open /dev/kvm to
#                            this user with a udev rule (sudo); never: only report
set -eu
# shellcheck disable=SC2034 # read by lib.sh
YCODE_CI_FIRST_STEP=1
. "$(dirname "$0")/lib.sh"

ci_group "Check the runner"
# Files newer than this belong to this run (the logs the last step collects).
: > "$YCODE_CI_WORK/started"

os=$(uname -s)
arch=$(uname -m)
[ "$os" = Linux ] || ci_fail "Ycode's simulator runs on arm64 Linux; this runner is $os ($arch). On macOS or x86-64 Linux, run the IDE or ycrun against an arm64 simulator host instead (docs/YCRUN.md)."
case $arch in
    aarch64 | arm64) ;;
    *) ci_fail "Ycode's simulator needs an arm64 (aarch64) Linux runner with KVM; this one is $arch. Use an arm64 runner (docs/CI-LINUX.md §2)." ;;
esac
ci_log "arm64 Linux: $(uname -r), $(nproc) CPUs, $(awk '/MemTotal/ {printf "%.0f GB", $2 / 1048576}' /proc/meminfo) memory"

# KVM.
if [ ! -e /dev/kvm ]; then
    ci_fail "This runner has no /dev/kvm: its virtual machine does not pass virtualization through, so Ycode's simulator cannot run here. Use a runner with KVM (a self-hosted arm64 server or board, or a hosted arm64 runner that offers nested virtualization; docs/CI-LINUX.md §2)."
fi
if [ ! -r /dev/kvm ] || [ ! -w /dev/kvm ]; then
    rule=${YCODE_CI_KVM_UDEV_RULE:-auto}
    if [ "$rule" = auto ] && ci_github_hosted && sudo -n true 2>/dev/null; then
        ci_log "opening /dev/kvm to this user with a udev rule (a GitHub-hosted runner, thrown away after the job)"
        printf '%s\n' 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' |
            sudo tee /etc/udev/rules.d/99-ycode-kvm.rules > /dev/null
        sudo udevadm control --reload-rules
        sudo udevadm trigger --name-match=kvm
        sleep 1
    fi
fi
if [ ! -r /dev/kvm ] || [ ! -w /dev/kvm ]; then
    ci_fail "/dev/kvm is there but $(id -un) cannot open it ($(ls -l /dev/kvm)). Add the runner's user to the kvm group once, as root: sudo usermod -aG kvm $(id -un), then restart the runner service."
fi
ci_log "KVM: /dev/kvm opens for $(id -un)"

# The data folder and its free space.
data=${YCODE_DATA:-}
if [ -z "$data" ]; then
    if [ -n "${RUNNER_TEMP:-}" ]; then data=$RUNNER_TEMP/ycode-data; else data=$HOME/.local/share/ycode; fi
fi
mkdir -p "$data"
data=$(cd "$data" && pwd)
need=${YCODE_CI_MIN_FREE_GB:-}
if [ -z "$need" ]; then
    if [ -n "${YCODE_CI_RUNTIME_PATH:-}" ]; then need=20; else need=40; fi
fi
free=$(df -Pk "$data" | awk 'NR == 2 {printf "%d", $4 / 1048576}')
[ "$free" -ge "$need" ] || ci_fail "The data folder $data has $free GB free; Ycode needs about $need GB there (a runtime download takes ~25 GB while it unpacks; each device's saved state ~3 GB). Point data-dir at a larger disk."
ci_log "data folder: $data ($free GB free)"

# Tools the later steps use.
missing=""
for t in tar xz sha256sum curl python3 flock setsid nohup; do
    command -v "$t" > /dev/null 2>&1 || missing="$missing $t"
done
[ -z "$missing" ] || ci_fail "Missing on this runner:$missing (Debian/Ubuntu: apt-get install xz-utils curl python3 util-linux coreutils)."

# The version, the tools folder and the results folder, known up front so
# that a workflow can cache the tools and upload the results by path.
version=${YCODE_CI_VERSION:-}
if [ -z "$version" ] && [ -z "${YCODE_CI_YCODE_PATH:-}" ] && [ -f "$YCODE_CI_CHECKOUT/ycode/VERSION" ]; then
    version=$(tr -d ' \n' < "$YCODE_CI_CHECKOUT/ycode/VERSION")
fi
ci_set YCODE_CI_VERSION "$version"
ci_set YCODE_CI_TOOLS_DIR "${YCODE_CI_TOOLS_DIR:-$data/ci-tools}"
ci_set YCODE_CI_RESULTS_DIR "${YCODE_CI_RESULTS_DIR:-$YCODE_CI_WORK/results}"
ci_set YCODE_CI_WORK "$YCODE_CI_WORK"
ci_set YCODE_DATA "$data"
ci_set YCODE_CI_KVM ok
ci_endgroup
ci_summary "### Ycode simulator"
ci_summary ""
ci_summary "| Step | Result |"
ci_summary "|---|---|"
ci_summary "| Runner | arm64 Linux $(uname -r), $(nproc) CPUs, KVM ok, $free GB free in the data folder |"
