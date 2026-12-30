#!/usr/bin/env bash
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != "true" ]]; then
  echo "blocked: Maestro smoke is restricted to GitHub Actions" >&2
  exit 1
fi
if [[ $# != 6 ]]; then
  echo "usage: $0 <adb> <serial> <apk> <maestro-bin> <flow> <private-log-dir>" >&2
  exit 2
fi
adb=$1 serial=$2 apk=$3 maestro=$4 flow=$5 logs=$6
mkdir -p "$logs"
status=preflight-failure
rc=1
if [[ ! -x "$maestro" || ! -s "$apk" || ! -s "$flow" ]]; then
  echo "$status"
  exit 1
fi
if ! "$adb" -s "$serial" install -r "$apk" >"$logs/install.log" 2>&1; then
  status=install-failure
  echo "$status"
  exit 1
fi
if ! MAESTRO_CLI_NO_ANALYTICS=true \
  MAESTRO_CLI_ANALYSIS_NOTIFICATION_DISABLED=true \
  MAESTRO_DISABLE_UPDATE_CHECK=true \
  ANDROID_SERIAL="$serial" "$maestro" test \
  --test-output-dir "$logs/test-output" --debug-output "$logs/debug" \
  --format junit --output "$logs/maestro-report.xml" "$flow" \
  >"$logs/maestro-cli.log" 2>&1; then
  status=maestro-failure
  echo "$status"
  exit 1
fi
status=success
rc=0
echo "$status"
exit "$rc"
