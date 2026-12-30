#!/usr/bin/env bash
set -euo pipefail
flow=.maestro/preview-home.yaml
python3 - "$flow" <<'PY'
import pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text().splitlines()
expected = [
    "appId: org.zelo", "---",
    "- launchApp",
    '- assertVisible: "Prévia do Zelo"',
    "- swipe:", "    direction: UP",
    '- assertVisible: "Emergência"',
]
if lines != expected:
    raise SystemExit("Maestro flow must match the reviewed safe preview-only smoke")
PY
if grep -Eq 'reports/|outputs/|maestro-cli\.log|gradle\.log|app/build/' .github/workflows/ci.yml; then
  echo "workflow must not publish raw reports or logs" >&2
  exit 1
fi
[[ "$(grep -Fc 'uses: actions/upload-artifact@' .github/workflows/ci.yml)" == 1 ]]
grep -Fq 'path: ${{ runner.temp }}/zelo-evidence-api-${{ matrix.api-level }}.txt' .github/workflows/ci.yml
for id in compile unit lint assemble maestro-install android; do
  grep -Fq "id: $id" .github/workflows/ci.yml
done
grep -Fq 'scripts/publish-ci-evidence.sh' .github/workflows/ci.yml
grep -Fq 'https://github.com/mobile-dev-inc/Maestro/releases/download/cli-2.14.0/maestro.zip' .github/workflows/ci.yml
grep -Fq '8ec4d45b57d8fe1cabac5063fba93fe8badd1b0768a01918be2c192b28b96500' .github/workflows/ci.yml
grep -Fq 'MAESTRO_CLI_NO_ANALYTICS: ' .github/workflows/ci.yml
grep -Fq 'MAESTRO_CLI_ANALYSIS_NOTIFICATION_DISABLED: ' .github/workflows/ci.yml
grep -Fq 'MAESTRO_DISABLE_UPDATE_CHECK: ' .github/workflows/ci.yml
grep -Fq "MAESTRO_BIN: \${{ steps.maestro-install.outcome == 'success' && format('{0}/maestro/bin/maestro', runner.temp) || '' }}" .github/workflows/ci.yml
! grep -Fq 'MAESTRO_BIN: ${{ runner.temp }}/maestro/bin/maestro' .github/workflows/ci.yml
grep -Fq 'scripts/verify-maestro-analytics.sh "$RUNNER_TEMP/maestro/lib/maestro-cli-2.14.0.jar"' .github/workflows/ci.yml
grep -Fq '>"$logs/maestro-cli.log" 2>&1' scripts/run-maestro-smoke.sh
if grep -Fq 'cat "$root/gradle.log"' scripts/run-android-tests.sh; then
  echo "raw Gradle output must not be printed" >&2
  exit 1
fi
echo "PASS: preview-only Maestro smoke contract and minimal-artifact allowlist"
