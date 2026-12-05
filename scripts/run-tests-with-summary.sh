#!/bin/bash
set -euo pipefail

suite_heading="$1"
shift
test_log="$(mktemp)"
trap 'rm -f "$test_log"' EXIT

test_exit=0
"$@" 2>&1 | tee "$test_log" || test_exit=$?

test_summary="$(awk '
  /^Ran [0-9]+ tests? in [0-9]+[.][0-9]+s$/ { result = $0 }
  match($0, /Test run with [0-9]+ tests?( in [0-9]+ suites?)? (passed|failed) after [0-9]+([.][0-9]+)? seconds?( with [0-9]+ issues?)?[.]?$/) {
    result = substr($0, RSTART, RLENGTH)
  }
  END { print result }
' "$test_log")"
{
  printf '### %s\n\n' "$suite_heading"
  printf '%s\n\n' "${test_summary:-Test count and runtime unavailable. See the test step log.}"
} >> "$GITHUB_STEP_SUMMARY"
exit "$test_exit"
