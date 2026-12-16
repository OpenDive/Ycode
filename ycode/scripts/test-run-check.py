#!/usr/bin/env python3
"""Checks that a `swift test` log ran everything it should have.

Run with `python3 -I`. A test process whose run ends early can still end
with status 0 (docs/beta7/b7-fix-runner.md). This reads the console log of a
run (stdout and stderr together) and, with `--list`, the output of
`swift test list` for the same filter, and reports:

- Swift Testing runs that started and never wrote their
  "Test run with N tests" summary;
- suites listed that never started, and suites that started and never
  finished;
- a "RunLoopGuard" or "OffscreenGuard" line, if the log has one.

Exit status 1 when any of these is found, else 0. Failing tests are listed
but do not change the status (judge them by rerunning each alone).

Usage: test-run-check.py LOG [--list LIST] [--module YcodeUITests]
"""
import argparse
import re
import sys


def listed_suites(path, module):
    """Suite names from `swift test list` lines `Module.Suite/test()`
    (nested suites: `Module.Outer/Inner/test()`), innermost suite only."""
    suites = set()
    with open(path, encoding="utf-8", errors="replace") as listing:
        for line in listing:
            line = line.strip()
            if not line.startswith(module + "."):
                continue
            parts = line[len(module) + 1:].split("/")
            if len(parts) >= 2:
                suites.add(parts[-2])
    return suites


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("log")
    parser.add_argument("--list", help="output of `swift test list` for the same filter")
    parser.add_argument("--module", default="YcodeUITests", help="test module whose suites --list holds")
    options = parser.parse_args()
    with open(options.log, encoding="utf-8", errors="replace") as f:
        text = f.read()

    runs_started = len(re.findall(r"Test run started\.", text))
    summaries = re.findall(r"Test run with \d+ tests?\b[^\n]*", text)
    # Swift Testing: "◇ Suite X started.", "✔ Suite X passed …", "✘ Suite X failed …";
    # XCTest: "Test Suite 'X' started at …" (not the bundles or 'Selected tests').
    started = set(re.findall(r"^\S+ Suite (\w+) started\.", text, re.M))
    started |= set(re.findall(r"^Test Suite '(\w+)' started", text, re.M))
    finished = set(re.findall(r"^\S+ Suite (\w+) (?:passed|failed)", text, re.M))
    finished |= set(re.findall(r"^Test Suite '(\w+)' (?:passed|failed)", text, re.M))
    skipped = set(re.findall(r"^\S+ Suite (\w+) skipped", text, re.M))
    failing = sorted(set(re.findall(r"✘ Test (\S+?\(.*?\)) (?:failed|recorded)", text)))
    guards = sorted(set(re.findall(r"^(?:RunLoopGuard|OffscreenGuard): [^\n]*", text, re.M)))
    # The keeper's count at exit is information: each stop it absorbed would
    # have ended the run, and the run went on.
    kept = [line for line in guards if " kept running" in line]
    guards = [line for line in guards if line not in kept]

    problems = 0
    print(f"Swift Testing runs: {runs_started} started, {len(summaries)} with a summary")
    for line in summaries:
        print(f"  {line.strip()}")
    if runs_started > len(summaries):
        problems += 1
        print(f"PROBLEM: {runs_started - len(summaries)} run(s) never wrote their summary: the run ended early")
    print(f"Suites: {len(started)} started, {len(finished)} finished")
    unfinished = sorted(started - finished)
    if unfinished:
        problems += 1
        print(f"PROBLEM: {len(unfinished)} suites started and never finished: {', '.join(unfinished)}")
    if options.list:
        listed = listed_suites(options.list, options.module)
        missing = sorted(listed - started - skipped)
        print(f"Suites listed by `swift test list`: {len(listed)}; started: {len(listed & started)}; "
              f"skipped as a whole: {len(listed & skipped - started)}")
        if missing:
            problems += 1
            print(f"PROBLEM: {len(missing)} listed suites never started: {', '.join(missing)}")
    for line in kept:
        print(line)
    if guards:
        problems += 1
        print("PROBLEM: a guard reported:")
        for line in guards:
            print(f"  {line}")
    print(f"Failing tests: {len(failing)}")
    for name in failing:
        print(f"  {name}")
    print("OK: every run finished and every suite ran" if not problems else f"{problems} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
