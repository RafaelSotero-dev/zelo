#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
main=0123456789012345678901234567890123456789
task=abcdefabcdefabcdefabcdefabcdefabcdefabcd
summary="$tmp/summary"
printf 'main_sha=%s task_sha=%s run=1234 api=31 proof=PASS reason=complete cleanup=PASS result=PASS\n' \
  "$main" "$task" >"$summary"
"$repo/scripts/validate-z007-summary.sh" "$summary" "$main" "$task" 1234 31
reject() {
  if "$repo/scripts/validate-z007-summary.sh" "$@" >/dev/null 2>&1; then
    echo "summary validator accepted negative case: $*" >&2
    exit 1
  fi
}
reject "$tmp/missing" "$main" "$task" 1234 31
reject "$summary" "$task" "$main" 1234 31
reject "$summary" "$main" "$task" 1235 31
reject "$summary" "$main" "$task" 1234 35
for failed in \
  "proof=FAIL reason=timeout-instrumentation cleanup=PASS result=FAIL" \
  "proof=PASS reason=complete cleanup=FAIL result=FAIL" \
  "proof=SKIP reason=not-executed cleanup=PASS result=FAIL"; do
  printf 'main_sha=%s task_sha=%s run=1234 api=31 %s\n' "$main" "$task" "$failed" >"$summary"
  reject "$summary" "$main" "$task" 1234 31
done
printf 'main_sha=%s task_sha=%s run=1234 api=31 proof=PASS reason=complete cleanup=PASS result=PASS\nextra=bad\n' \
  "$main" "$task" >"$summary"
reject "$summary" "$main" "$task" 1234 31
echo "PASS: sanitized-summary validation rejects missing, mismatched, fail/skip and extra data"
