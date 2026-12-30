#!/usr/bin/env bash
set -euo pipefail
tmp="$(mktemp -d "${TMPDIR:-/tmp}/zelo-maestro-stub.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/logs"
apk="$tmp/app.apk"; flow="$tmp/flow.yaml"
printf 'apk-fixture\n' >"$apk"; printf 'appId: org.zelo\n---\n- launchApp\n' >"$flow"
cat >"$tmp/bin/adb" <<'MOCK'
#!/usr/bin/env bash
echo 'RAW_PRIVATE_ADB_OUTPUT'
echo 'RAW_PRIVATE_ADB_ERROR' >&2
[[ "${MOCK_INSTALL_FAIL:-0}" != 1 ]]
MOCK
cat >"$tmp/bin/maestro" <<'MOCK'
#!/usr/bin/env bash
echo 'RAW_PRIVATE_MAESTRO_OUTPUT'
echo 'RAW_PRIVATE_MAESTRO_ERROR' >&2
if [[ "${MOCK_MAESTRO_FAIL:-0}" == 1 ]]; then exit 7; fi
printf '<testsuite tests="1" failures="0" errors="0" skipped="0"/>\n' >"$9"
MOCK
chmod +x "$tmp/bin/"*
run_case() {
  local name=$1 expected=$2 maestro=$3 apk_path=$4 install_fail=$5 maestro_fail=$6
  local stdout="$tmp/$name.stdout" stderr="$tmp/$name.stderr" rc=0
  GITHUB_ACTIONS=true MOCK_INSTALL_FAIL="$install_fail" MOCK_MAESTRO_FAIL="$maestro_fail" \
    scripts/run-maestro-smoke.sh "$tmp/bin/adb" test-serial "$apk_path" "$maestro" "$flow" "$tmp/$name-logs" >"$stdout" 2>"$stderr" || rc=$?
  if [[ "$expected" == success ]]; then
    [[ $rc == 0 && "$(cat "$stdout")" == success ]]
  else
    [[ $rc != 0 && "$(cat "$stdout")" == "$expected" ]]
  fi
  [[ ! -s "$stderr" ]]
  ! grep -q 'RAW_PRIVATE_' "$stdout" "$stderr"
  if [[ "$name" == success ]]; then
    grep -q 'RAW_PRIVATE_' "$tmp/$name-logs/install.log"
    grep -q 'RAW_PRIVATE_' "$tmp/$name-logs/maestro-cli.log"
    grep -q '<testsuite tests="1"' "$tmp/$name-logs/maestro-report.xml"
    ! grep -q 'RAW_PRIVATE_' "$stdout" "$stderr" "$tmp/$name-logs/maestro-report.xml"
  fi
}
run_case missing-bin preflight-failure "$tmp/not-installed" "$apk" 0 0
run_case missing-apk preflight-failure "$tmp/bin/maestro" "$tmp/missing.apk" 0 0
run_case install-fail install-failure "$tmp/bin/maestro" "$apk" 1 0
run_case maestro-fail maestro-failure "$tmp/bin/maestro" "$apk" 0 1
run_case success success "$tmp/bin/maestro" "$apk" 0 0
guard_stdout="$tmp/guard.stdout"; guard_stderr="$tmp/guard.stderr"; guard_rc=0
env -u GITHUB_ACTIONS scripts/run-maestro-smoke.sh \
  "$tmp/bin/adb" test-serial "$apk" "$tmp/bin/maestro" "$flow" "$tmp/guard-logs" \
  >"$guard_stdout" 2>"$guard_stderr" || guard_rc=$?
[[ $guard_rc != 0 && ! -s "$guard_stdout" ]]
grep -Fxq 'blocked: Maestro smoke is restricted to GitHub Actions' "$guard_stderr"
[[ ! -e "$tmp/guard-logs/install.log" ]]
echo "PASS: Maestro preflight/install/exec/success stubs; no raw output reached stdout, stderr or report"
