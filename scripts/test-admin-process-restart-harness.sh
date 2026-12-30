#!/usr/bin/env bash
# The legacy dedicated harness is disabled; runner/helper safety is tested by
# test-run-android-tests.sh and the trusted workflow remains separately pending.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
output="$("$repo/scripts/run-admin-process-restart-test.sh" 31 2>&1)" && {
  echo "legacy harness unexpectedly ran" >&2
  exit 1
}
[[ "$output" == *"legacy Z007 harness disabled"* ]] || {
  echo "legacy harness did not report explicit disablement" >&2
  exit 1
}
echo "PASS: legacy Z007 harness is explicitly disabled; mock runner tests are in test-run-android-tests.sh"
