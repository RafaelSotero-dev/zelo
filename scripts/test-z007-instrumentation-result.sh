#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/scripts/z007-instrumentation-result.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
class_name=org.zelo.admin.AdminProcessRestartTest
fixture="$tmp/valid"
emit_valid() {
  local method=$1
  cat >"$fixture" <<EOF
INSTRUMENTATION_STATUS: class=$class_name
INSTRUMENTATION_STATUS: test=$method
INSTRUMENTATION_STATUS_CODE: 1
INSTRUMENTATION_STATUS: class=$class_name
INSTRUMENTATION_STATUS: test=$method
INSTRUMENTATION_STATUS_CODE: 0
INSTRUMENTATION_RESULT: stream=
Time: 0.1

OK (1 test)
INSTRUMENTATION_CODE: -1
EOF
}
for method in \
  stageSessionAndPersistentLockoutBeforeHarnessKillsProcess \
  verifyForceStoppedProcessRestartRetainsAttemptsButNotSession \
  verifyRebootRetainsAttemptsAndKeystoreButNotSession; do
emit_valid "$method"
z007_instrumentation_passes "$fixture" "$class_name" "$method"
  sed 's/^INSTRUMENTATION_STATUS: test=.*/&Extra/' "$fixture" >"$tmp/method-extra"
  if z007_instrumentation_passes "$tmp/method-extra" "$class_name" "$method"; then
    echo "parser accepted method suffix in phase $method" >&2; exit 1
  fi
  sed 's/^INSTRUMENTATION_STATUS: class=.*/&Extra/' "$fixture" >"$tmp/class-extra"
  if z007_instrumentation_passes "$tmp/class-extra" "$class_name" "$method"; then
    echo "parser accepted class suffix in phase $method" >&2; exit 1
  fi
done
for label in assumption skip zero two missing-finish duplicate-status malformed; do
  emit_valid "$method"
  case "$label" in
    assumption) sed -i '/INSTRUMENTATION_RESULT/i INSTRUMENTATION_STATUS: stack=AssumptionFailure' "$fixture" ;;
    skip) sed -i '/INSTRUMENTATION_RESULT/i INSTRUMENTATION_STATUS: skipped=true' "$fixture" ;;
    zero) sed -i 's/OK (1 test)/OK (0 tests)/' "$fixture" ;;
    two) sed -i 's/OK (1 test)/OK (2 tests)/' "$fixture" ;;
    missing-finish) sed -i '/INSTRUMENTATION_STATUS_CODE: 0/d' "$fixture" ;;
    duplicate-status) sed -i '/INSTRUMENTATION_STATUS_CODE: 0/a INSTRUMENTATION_STATUS_CODE: 0' "$fixture" ;;
    malformed) sed -i '/INSTRUMENTATION_CODE:/d' "$fixture" ;;
  esac
  if z007_instrumentation_passes "$fixture" "$class_name" "$method"; then
    echo "parser accepted negative fixture: $label" >&2; exit 1
  fi
done
echo "PASS: AndroidJUnitRunner parser exact class/method, one execution, pass and independent negatives"
