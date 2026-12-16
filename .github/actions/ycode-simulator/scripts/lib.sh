# Shared helpers for the ycode-simulator action's steps (docs/CI-LINUX.md).
# shellcheck shell=sh
# Sourced, not run. Every step reads its settings from the environment and
# passes its results to the next steps through a state file, so the same
# scripts run under GitHub Actions, GitLab CI or a plain shell.
#
#   YCODE_CI_WORK    the run's work folder (default: $RUNNER_TEMP/ycode-ci, else $TMPDIR/ycode-ci)
#   YCODE_CI_STATE   the state file (default: $YCODE_CI_WORK/state.env), shell assignments
#
# Under GitHub Actions a value is also an output of the step ($GITHUB_OUTPUT),
# a message is an annotation, and the summary goes to $GITHUB_STEP_SUMMARY.

YCODE_CI_WORK=${YCODE_CI_WORK:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ycode-ci}
YCODE_CI_STATE=${YCODE_CI_STATE:-$YCODE_CI_WORK/state.env}
mkdir -p "$YCODE_CI_WORK"
# The first step starts a new state; the others add to it.
if [ "${YCODE_CI_FIRST_STEP:-}" = 1 ] || [ ! -f "$YCODE_CI_STATE" ]; then : > "$YCODE_CI_STATE"; fi
export YCODE_CI_WORK YCODE_CI_STATE

ci_in_actions() { [ "${GITHUB_ACTIONS:-}" = true ]; }

ci_log() { printf '%s\n' "ycode-ci: $*"; }

ci_warn() {
    if ci_in_actions; then printf '::warning::%s\n' "$*"; else printf '%s\n' "ycode-ci: warning: $*" >&2; fi
}

ci_error() {
    if ci_in_actions; then printf '::error::%s\n' "$*"; else printf '%s\n' "ycode-ci: error: $*" >&2; fi
}

# ci_fail <message>: reports and stops the step.
ci_fail() {
    ci_error "$*"
    exit 1
}

ci_group() { if ci_in_actions; then printf '::group::%s\n' "$*"; else printf '== %s\n' "$*"; fi; }
ci_endgroup() { if ci_in_actions; then printf '::endgroup::\n'; fi; }

# Single-quotes a value for the state file.
ci_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# ci_set NAME value: records NAME for the later steps (and exports it in
# this one). Under GitHub Actions, also the step output named like NAME in
# lower case with dashes, without its YCODE_CI_ prefix.
ci_set() {
    _ci_name=$1
    _ci_value=$2
    printf '%s=%s\n' "$_ci_name" "$(ci_quote "$_ci_value")" >> "$YCODE_CI_STATE"
    eval "$_ci_name=\$_ci_value"
    # shellcheck disable=SC2163 # exports the variable named by $_ci_name
    export "$_ci_name"
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
        _ci_out=$(printf '%s' "${_ci_name#YCODE_CI_}" | tr 'A-Z_' 'a-z-')
        printf '%s=%s\n' "$_ci_out" "$_ci_value" >> "$GITHUB_OUTPUT"
    fi
}

# Loads what the earlier steps recorded (the last value of a name wins).
# Exported, so the programs a step runs (ycrun, the stub) see them too.
ci_load() {
    set -a
    # shellcheck disable=SC1090 # the run's own state file
    . "$YCODE_CI_STATE"
    set +a
}

# ci_path <folder>: puts a folder first on PATH for this step and the later ones.
ci_path() {
    PATH=$1:$PATH
    export PATH
    [ -n "${GITHUB_PATH:-}" ] && printf '%s\n' "$1" >> "$GITHUB_PATH"
    ci_set YCODE_CI_PATH_PREFIX "$1${YCODE_CI_PATH_PREFIX:+:$YCODE_CI_PATH_PREFIX}"
}

# ci_summary <markdown line>: the run's summary (GitHub's job summary too).
ci_summary() {
    printf '%s\n' "$*" >> "$YCODE_CI_WORK/summary.md"
    [ -n "${GITHUB_STEP_SUMMARY:-}" ] && printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY"
    return 0
}

# Whether this runner is one of GitHub's hosted machines (ephemeral; passwordless sudo).
ci_github_hosted() { [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; }

# ci_bool <value>: true for true/yes/1/on.
ci_bool() {
    case $(printf '%s' "$1" | tr '[:upper:]' '[:lower:]') in
        true | yes | 1 | on) return 0 ;;
        *) return 1 ;;
    esac
}

# The folder of these scripts and of the Ycode checkout they came with (the
# action's own repository, when the action runs from it).
YCODE_CI_SCRIPTS=$(cd "$(dirname "$0")" && pwd)
YCODE_CI_ACTION_ROOT=$(cd "$YCODE_CI_SCRIPTS/.." && pwd)
# shellcheck disable=SC2034 # used by the scripts that source this file
YCODE_CI_CHECKOUT=$(cd "$YCODE_CI_ACTION_ROOT/../../.." 2>/dev/null && pwd)

# ci_duration <start seconds>: "N s" since then.
ci_duration() { printf '%s s' "$(($(date +%s) - $1))"; }

ci_load
# Earlier steps' PATH additions (outside GitHub Actions, where $GITHUB_PATH does it).
if [ -n "${YCODE_CI_PATH_PREFIX:-}" ]; then
    PATH=$YCODE_CI_PATH_PREFIX:$PATH
    export PATH
fi
