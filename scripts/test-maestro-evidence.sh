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
out="$(scripts/write-ci-evidence.sh 31 success success)"
[[ "$out" == $'api=31\nmaestro_install=success\nandroid_instrumented_and_maestro=success' ]]
if scripts/write-ci-evidence.sh 31 'success
secret' success >/dev/null 2>&1; then
  echo "unsafe evidence field unexpectedly accepted" >&2
  exit 1
fi
if scripts/write-ci-evidence.sh 35 failure skipped extra >/dev/null 2>&1; then
  echo "extra/malformed evidence field unexpectedly accepted" >&2
  exit 1
fi
if grep -Eq 'reports/|outputs/|maestro-cli\.log|gradle\.log|app/build/' .github/workflows/ci.yml; then
  echo "workflow must not publish raw reports or logs" >&2
  exit 1
fi
[[ "$(grep -Fc 'uses: actions/upload-artifact@' .github/workflows/ci.yml)" == 1 ]]
grep -Fq 'path: ${{ runner.temp }}/zelo-evidence-api-${{ matrix.api-level }}.txt' .github/workflows/ci.yml
grep -Fq '>"$root/maestro-cli.log" 2>&1' scripts/run-android-tests.sh
if grep -Fq 'cat "$root/gradle.log"' scripts/run-android-tests.sh; then
  echo "raw Gradle output must not be printed" >&2
  exit 1
fi
echo "PASS: preview smoke contract and minimal evidence; negative input rejected"
