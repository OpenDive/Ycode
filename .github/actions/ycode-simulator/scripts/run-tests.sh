#!/bin/sh
# Step 6: build and run the tests on the device; collect JUnit, screenshots
# and logs (docs/CI-LINUX.md §3.6 and §4).
#
# Environment:
#   YCODE_CI_PROJECT / YCODE_CI_WORKSPACE   the .xcodeproj or .xcworkspace (one of them)
#   YCODE_CI_SCHEME        the scheme to test (required)
#   YCODE_CI_TEST_PLAN     a test plan of the scheme (optional)
#   YCODE_CI_ONLY_TESTING  tests to run, Target[/Class[/method]], separated by spaces or new lines
#   YCODE_CI_SKIP_TESTING  tests to skip, the same form
#   YCODE_CI_RESULTS_DIR   where the reports go (default: $YCODE_CI_WORK/results)
#   YCODE_CI_TEST_RUNNER   auto (default): `ycrun test` when this Ycode has it, else the stub;
#                          ycrun | stub to choose
set -u
. "$(dirname "$0")/lib.sh"

ci_group "Run the tests"
t0=$(date +%s)
: "${YCODE_CI_UDID:?run boot-device.sh first}"
scheme=${YCODE_CI_SCHEME:-}
[ -n "$scheme" ] || ci_fail "scheme is required."
if [ -n "${YCODE_CI_WORKSPACE:-}" ]; then
    set -- -workspace "$YCODE_CI_WORKSPACE"
elif [ -n "${YCODE_CI_PROJECT:-}" ]; then
    set -- -project "$YCODE_CI_PROJECT"
else
    ci_fail "Give project or workspace."
fi
results=${YCODE_CI_RESULTS_DIR:-$YCODE_CI_WORK/results}
mkdir -p "$results/attachments" "$results/screenshots" "$results/logs"
results=$(cd "$results" && pwd)
ci_set YCODE_CI_RESULTS_DIR "$results"
junit=$results/junit.xml
rm -f "$junit"

set -- "$@" -scheme "$scheme" -destination "id=$YCODE_CI_UDID" -derivedDataPath "$YCODE_CI_WORK/DerivedData"
[ -n "${YCODE_CI_TEST_PLAN:-}" ] && set -- "$@" -testPlan "$YCODE_CI_TEST_PLAN"
for t in ${YCODE_CI_ONLY_TESTING:-}; do set -- "$@" "-only-testing:$t"; done
for t in ${YCODE_CI_SKIP_TESTING:-}; do set -- "$@" "-skip-testing:$t"; done
set -- "$@" --junit "$junit" --attachments "$results/attachments"

runner=${YCODE_CI_TEST_RUNNER:-auto}
if [ "$runner" = auto ]; then
    if "$YCRUN" test --help > /dev/null 2>&1; then runner=ycrun; else runner=stub; fi
fi
case $runner in
    ycrun) set -- "$YCRUN" test "$@" ;;
    stub)
        ci_warn "This Ycode has no \`ycrun test\` yet: the stub builds, launches and screenshots the app instead of running XCTest (docs/CI-LINUX.md §4)."
        set -- "$YCODE_CI_SCRIPTS/ycrun-test-stub.sh" "$@"
        ;;
    *) ci_fail "test-runner must be auto, ycrun or stub (not $runner)" ;;
esac
ci_log "running: $*"
# POSIX sh has no PIPESTATUS: the status leaves the pipeline through a file.
{
    "$@" 2>&1
    echo $? > "$YCODE_CI_WORK/test-status"
} | tee "$results/logs/test.log"
status=$(cat "$YCODE_CI_WORK/test-status" 2> /dev/null || echo 1)
ci_endgroup

# What the run leaves for people to look at: the screen at the end, the
# device's log, the reports.
ci_group "Collect the results"
data=$YCODE_DATA
"$YCRUN" simctl --local io "$YCODE_CI_UDID" screenshot "$results/screenshots/final.png" > /dev/null 2>&1 ||
    ci_log "no final screenshot (the device is not running)"
cp "$results/attachments/"*.png "$results/screenshots/" 2> /dev/null || true
find "$data/ycrun" -maxdepth 1 -name '*.log' -newer "$YCODE_CI_WORK/started" -exec cp {} "$results/logs/" \; 2> /dev/null || true
[ -f "$YCODE_CI_WORK/remote-setup.log" ] && cp "$YCODE_CI_WORK/remote-setup.log" "$results/logs/"
counts=$(python3 -I - "$junit" << 'PY'
import sys, xml.etree.ElementTree as ET
try:
    root = ET.parse(sys.argv[1]).getroot()
except (OSError, ET.ParseError):
    print("0 0 0 0 no"); sys.exit(0)
suites = [root] if root.tag == "testsuite" else root.iter("testsuite")
t = f = e = s = 0
stub = "no"
for x in suites:
    t += int(x.get("tests", 0)); f += int(x.get("failures", 0)); e += int(x.get("errors", 0)); s += int(x.get("skipped", 0))
    for p in x.iter("property"):
        if p.get("name") == "ycode-ci.stub" and p.get("value") == "true":
            stub = "yes"
print(t, f, e, s, stub)
PY
)
set -- $counts
tests=$1 failures=$2 errors=$3 skipped=$4 stub=$5
ci_set YCODE_CI_JUNIT "$junit"
ci_set YCODE_CI_TESTS "$tests"
ci_set YCODE_CI_FAILURES "$((failures + errors))"
ci_set YCODE_CI_TEST_RUNNER "$runner"
ci_set YCODE_CI_TEST_STATUS "$status"
ci_log "$tests tests, $failures failures, $errors errors, $skipped skipped (runner: $runner, exit $status); results in $results"
ci_endgroup
what="tests"
[ "$stub" = yes ] && what="stub steps (build, launch, screenshot; not XCTest)"
ci_summary "| Tests | $tests $what, $((failures + errors)) failed, $skipped skipped; exit $status; $(ci_duration "$t0") |"
exit "$status"
