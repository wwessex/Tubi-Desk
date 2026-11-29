#!/bin/bash
set -euo pipefail

suite_heading="$1"
suite_directory="$2"
test_log="$(mktemp)"
trap 'rm -f "$test_log"' EXIT

test_exit=0
python3 -B -m unittest discover -s "$suite_directory" -v 2>&1 | tee "$test_log" || test_exit=$?

test_summary="$(awk '
  /^Ran [0-9]+ tests? in [0-9]+[.][0-9]+s$/ { result = $0 }
  END { print result }
' "$test_log")"
{
  printf '### %s\n\n' "$suite_heading"
  printf '%s\n\n' "${test_summary:-Test count and runtime unavailable. See the test step log.}"
} >> "$GITHUB_STEP_SUMMARY"
exit "$test_exit"
