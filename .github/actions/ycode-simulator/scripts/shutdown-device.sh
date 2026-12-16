#!/bin/sh
# Step 7 (always, even after a failure): shut the device down (docs/CI-LINUX.md §3.7).
#
# With warm boot (Ycode's default) the shutdown saves the device, so on a
# runner whose data folder persists the next job resumes it in seconds. On
# GitHub's hosted runners nothing persists, so the save is skipped there
# unless YCODE_CI_SAVE_STATE is true.
#
# Environment:
#   YCODE_CI_SAVE_STATE  auto (default: save except on GitHub's hosted runners) | true | false
#   YCODE_CI_KEEP_RUNNING  true: leave the device running (a later step of the job uses it)
set -u
. "$(dirname "$0")/lib.sh"

[ -n "${YCODE_CI_UDID:-}" ] || { ci_log "no device to shut down"; exit 0; }
if ci_bool "${YCODE_CI_KEEP_RUNNING:-false}"; then
    ci_log "leaving $YCODE_CI_DEVICE_NAME running (keep-running)"
    exit 0
fi
ci_group "Shut the device down"
t0=$(date +%s)
save=${YCODE_CI_SAVE_STATE:-auto}
if [ "$save" = auto ]; then
    if ci_github_hosted; then save=false; else save=true; fi
fi
if ci_bool "$save"; then
    "$YCRUN" simctl --local shutdown "$YCODE_CI_UDID" || ci_warn "ycrun could not shut $YCODE_CI_DEVICE_NAME down"
    # The launcher's log ends with what became of the save.
    last=$(grep 'warm boot: the device was' "${YCODE_CI_DEVICE_LOG:-/nonexistent}" 2> /dev/null | tail -n 1)
    case "$last" in
        *"was saved"*) note="saved for the next job" ;;
        *"not saved"*)
            note="not saved (the next job boots cold)"
            ci_warn "The device was not saved: the simulator could not pause its guest in time (on a busy machine this happens; see the device log). The next job boots it cold." ;;
        *) note="shut down (whether it was saved is not known)" ;;
    esac
else
    # No save: the launcher is stopped and the device boots cold next time.
    "$YCRUN" simctl --local shutdown "$YCODE_CI_UDID" > /dev/null 2>&1 || true
    "$YCRUN" simctl --local erase "$YCODE_CI_UDID" > /dev/null 2>&1 || true
    note="erased (nothing persists on this runner)"
fi
ci_log "shut down in $(ci_duration "$t0"), $note"
ci_endgroup
ci_summary "| Shutdown | $note; $(ci_duration "$t0") |"
