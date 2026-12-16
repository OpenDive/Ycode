#!/bin/sh
# A stand-in for `ycrun test` until Ycode ships it (B7-SIMTEST), with the
# same arguments (docs/CI-LINUX.md §4). It does not run XCTest. It runs
# what already exists end to end — build the scheme's app with the user's
# SDK, install and launch it on the device, take a screenshot — and reports
# those three steps as a JUnit file, marked as a stub, so the pipeline
# around it (device, artifacts, reports) can be built and tried today.
#
# usage: ycrun-test-stub.sh (-project P | -workspace W) -scheme S -destination id=<UDID>
#            [-testPlan N] [-only-testing:ID]... [-skip-testing:ID]... [-derivedDataPath DIR]
#            [--junit FILE] [--attachments DIR]
# Environment: YCRUN, YCODE_CI_IOS_BUILD (ycode-ios-build-linux) and its
# YCODE_USER_SDK, YCODE_LD64, YCODE_SWIFT_BIN; YCODE_CI_STUB_SETTLE (seconds
# between the launch and the screenshot, default 20).
set -u
container=""
scheme=""
udid=""
dd=""
junit=""
attach=""
while [ $# -gt 0 ]; do
    case $1 in
        -project | -workspace) container=$2; shift ;;
        -scheme) scheme=$2; shift ;;
        -destination) udid=${2#id=}; shift ;;
        -derivedDataPath) dd=$2; shift ;;
        -testPlan) shift ;;
        -only-testing:* | -skip-testing:*) ;;
        --junit) junit=$2; shift ;;
        --attachments) attach=$2; shift ;;
        *) echo "ycrun-test-stub: unknown argument $1" >&2; exit 64 ;;
    esac
    shift
done
[ -n "$container" ] && [ -n "$scheme" ] && [ -n "$udid" ] || { echo "ycrun-test-stub: -project/-workspace, -scheme and -destination id=<UDID> are required" >&2; exit 64; }
dd=${dd:-${TMPDIR:-/tmp}/ycode-ci-dd}
junit=${junit:-junit.xml}
attach=${attach:-attachments}
mkdir -p "$attach" "$(dirname "$junit")"

# Each case: name, seconds, failure message (empty: passed).
cases=$(mktemp)
trap 'rm -f "$cases"' EXIT
record() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$cases"; }
now() { date +%s; }

# 1. Build the app.
t=$(now)
app=""
bundle=""
if "$YCODE_CI_IOS_BUILD" "$container" "$scheme" "$dd"; then
    app=$(find "$dd" -path '*-iphonesimulator/*.app' -prune -name '*.app' ! -name '*-Runner.app' 2> /dev/null | head -n 1)
    if [ -n "$app" ]; then
        record build "$(($(now) - t))" ""
        bundle=$(python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["CFBundleIdentifier"])' "$app/Info.plist" 2>&1) ||
            { record launch 0 "no CFBundleIdentifier in $app/Info.plist: $bundle"; bundle=""; }
    else
        record build "$(($(now) - t))" "the build succeeded but made no .app under $dd"
    fi
else
    record build "$(($(now) - t))" "ycode-ios-build-linux $scheme failed (see the log)"
fi

# 2. Install and launch it (Ycode's devices install an app as it launches).
if [ -n "$bundle" ]; then
    t=$(now)
    if out=$("$YCRUN" simctl --local install "$udid" "$app" 2>&1) && out=$("$YCRUN" simctl --local launch "$udid" "$bundle" 2>&1); then
        record launch "$(($(now) - t))" ""
        echo "$out"
        # 3. A screenshot once it has settled.
        sleep "${YCODE_CI_STUB_SETTLE:-20}"
        t=$(now)
        if shot=$("$YCRUN" simctl --local io "$udid" screenshot "$attach/launch.png" 2>&1); then
            record screenshot "$(($(now) - t))" ""
        else
            record screenshot "$(($(now) - t))" "$shot"
        fi
    else
        echo "$out" >&2
        record launch "$(($(now) - t))" "$(printf '%s' "$out" | tail -n 5)"
    fi
fi

# The report.
python3 -I - "$cases" "$junit" "$scheme" << 'PY'
import sys
from xml.sax.saxutils import escape, quoteattr
cases_file, junit, scheme = sys.argv[1:4]
rows = [line.rstrip("\n").split("\t", 2) for line in open(cases_file) if line.strip()]
failures = sum(1 for r in rows if r[2])
total = sum(float(r[1]) for r in rows)
out = ['<?xml version="1.0" encoding="UTF-8"?>',
       f'<testsuites name="ycode-ci" tests="{len(rows)}" failures="{failures}" errors="0" time="{total:.0f}">',
       f'  <testsuite name={quoteattr("ycode-ci-stub." + scheme)} tests="{len(rows)}" failures="{failures}" errors="0" skipped="0" time="{total:.0f}">',
       '    <properties>',
       '      <property name="ycode-ci.stub" value="true"/>',
       '      <property name="ycode-ci.note" value="ycrun test is not available in this Ycode: these are the build, launch and screenshot steps, not XCTest results"/>',
       '    </properties>']
for name, secs, msg in rows:
    out.append(f'    <testcase classname={quoteattr("ycode-ci-stub." + scheme)} name={quoteattr(name)} time="{float(secs):.0f}">')
    if msg:
        out.append(f'      <failure message={quoteattr(msg.splitlines()[0][:200] if msg else "")}>{escape(msg)}</failure>')
    out.append('    </testcase>')
out += ['  </testsuite>', '</testsuites>']
open(junit, "w").write("\n".join(out) + "\n")
sys.exit(1 if failures or not rows else 0)
PY
