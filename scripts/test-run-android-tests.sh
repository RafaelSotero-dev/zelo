#!/usr/bin/env bash
set -euo pipefail
tmp="$(mktemp -d "${TMPDIR:-/tmp}/zelo-runner-test.XXXXXX")"
repo="$(cd "$(dirname "$0")/.." && pwd)"
sleep 300 &
external_pid=$!
trap 'kill "$external_pid" 2>/dev/null || true; wait "$external_pid" 2>/dev/null || true; rm -rf "$tmp"; rm -f "$repo"/app/build/outputs/androidTest-results/zelo-teardown-*.xml' EXIT
sdk="$tmp/sdk"; bin="$sdk/platform-tools"; mkdir -p "$bin" "$sdk/emulator" "$sdk/cmdline-tools/12.0/bin"
mkdir -p "$tmp/mockbin"
cat >"$tmp/mockbin/ss" <<'MOCK'
#!/usr/bin/env bash
[[ -s "$ZELO_RUN_ROOT/adb.pid" ]] || exit 0
printf 'LISTEN 0 4 127.0.0.1:%s 0.0.0.0:* users:(("adb",pid=%s,fd=3))\n' \
  "${ANDROID_ADB_SERVER_PORT:-}" "$(cat "$ZELO_RUN_ROOT/adb.pid")"
MOCK
cat >"$tmp/mockbin/rm" <<'MOCK'
#!/usr/bin/env bash
for arg in "$@"; do
  [[ -z "${MOCK_FAIL_RM_PATH:-}" || "$arg" != "$MOCK_FAIL_RM_PATH" ]] || exit 7
done
exec /bin/rm "$@"
MOCK
chmod +x "$tmp/mockbin/rm" "$tmp/mockbin/ss"
cat >"$sdk/cmdline-tools/12.0/bin/avdmanager" <<'MOCK'
#!/usr/bin/env bash
[[ "$1 $2" == "create avd" ]] || exit 0
if [[ "${MOCK_AVD_FAIL:-0}" == 1 ]]; then
  echo 'SYNTHETIC_PRIVATE_PERSONAL_DATA'
  echo 'SYNTHETIC_PRIVATE_ERROR' >&2
  exit 42
fi
mkdir -p "$ANDROID_AVD_HOME/$4.avd"
MOCK
cat >"$bin/adb" <<'MOCK'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$ANDROID_ADB_SERVER_PORT" "$ADB_SERVER_SOCKET" "$*" >>"$ZELO_RUN_ROOT/adb.calls"
if [[ " $* " == *" nodaemon "* ]]; then
  echo "$$" >"$ZELO_RUN_ROOT/adb.pid"
  trap 'exit 0' TERM INT
  while :; do sleep 300 & child=$!; echo "$child" >"$ZELO_RUN_ROOT/adb-child.pid"; wait "$child"; done
fi
if [[ "${*: -1}" == "sys.boot_completed" ]]; then
  [[ "${MOCK_BOOT_FAIL:-0}" == 1 ]] && exit 1
  echo 1
fi
exit 0
MOCK
cat >"$sdk/emulator/emulator" <<'MOCK'
#!/usr/bin/env bash
[[ "${MOCK_BOOT_FAIL:-0}" == 1 ]] && exit 9
trap 'exit 0' TERM INT
while :; do sleep 300 & child=$!; echo "$child" >"$ZELO_RUN_ROOT/emulator-child.pid"; wait "$child"; done
MOCK
chmod +x "$sdk/cmdline-tools/12.0/bin/avdmanager" "$bin/adb" "$sdk/emulator/emulator"
external="$tmp/external-device"; touch "$external"
run() {
  local mode=$1 expected=$2 root="$tmp/run-$1"
  local report="$repo/app/build/outputs/androidTest-results/zelo-teardown-$1.xml"
  set +e
  env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$root" ZELO_GRADLE="$tmp/gradle" \
    MOCK_BOOT_FAIL="$([[ "$mode" == boot-fail ]] && echo 1 || echo 0)" \
    MOCK_AVD_FAIL="$([[ "$mode" == avd-fail ]] && echo 1 || echo 0)" \
    MOCK_FAIL_RM_PATH="$([[ "$mode" == cleanup-fail ]] && echo "$root/avd" || echo '')" \
    MOCK_REPORT_PATH="$report" \
    PATH="$tmp/mockbin:$PATH" \
    python3 -c 'import os,signal,sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' \
      "$repo/scripts/run-android-tests.sh" 31 >"$tmp/$mode.out" 2>&1 &
  local pid=$!
  if [[ "$mode" == int || "$mode" == term || "$mode" == stuck ]]; then
    for _ in {1..100}; do [[ -e "$root/gradle.started" ]] && break; sleep .05; done
    signal=TERM; [[ "$mode" == int ]] && signal=INT
    kill "-$signal" "$pid"
    kill "-$signal" "$pid" 2>/dev/null || true
  fi
  wait "$pid"; local rc=$?
  set -e
  [[ "$rc" == "$expected" ]] || { echo "$mode exit=$rc expected=$expected"; cat "$tmp/$mode.out"; return 1; }
  [[ -e "$external" ]] || { echo "external fixture removed"; return 1; }
  kill -0 "$external_pid" 2>/dev/null || { echo "external process was touched"; return 1; }
  for owned_pid_file in "$root/adb-child.pid" "$root/emulator-child.pid"; do
    if [[ -f "$owned_pid_file" ]]; then
      local owned_pid owned_state
      owned_pid="$(cat "$owned_pid_file")"
      for _ in {1..100}; do
        owned_state="$(ps -o stat= -p "$owned_pid" 2>/dev/null | tr -d ' ' || true)"
        [[ -z "$owned_state" || "$owned_state" == Z* ]] && break
        sleep .05
      done
      [[ -z "$owned_state" || "$owned_state" == Z* ]] || {
        echo "owned child still alive: $owned_pid_file pid=$owned_pid"
        return 1
      }
    fi
  done
  if [[ "$mode" == success || "$mode" == gradle-fail || "$mode" == stuck ]]; then
    grep -q 'artifacts=' "$tmp/$mode.out"
    [[ -f "$root/gradle.log" && -f "$root/emulator.log" && -f "$root/adb.log" ]]
    grep -Eq '^[0-9]+\|tcp:127\.0\.0\.1:[0-9]+\|' "$root/adb.calls"
    ! grep -q 'emu kill' "$root/adb.calls"
    grep -q 'ANDROID_ADB_SERVER_PORT=' "$root/gradle.log"
    [[ ! -d "$root/avd" ]]
  fi
  if [[ "$mode" == boot-fail ]]; then
    [[ -f "$root/emulator.log" && -f "$root/avdmanager.log" ]]
  fi
  if [[ "$mode" == avd-fail ]]; then
    ! grep -Eq 'SYNTHETIC_PRIVATE_(PERSONAL_DATA|ERROR)' "$tmp/$mode.out"
    grep -q 'SYNTHETIC_PRIVATE_PERSONAL_DATA' "$root/avdmanager.log"
  fi
  if [[ "$mode" == cleanup-fail ]]; then
    grep -q 'cleanup: failed removing owned AVD files' "$tmp/$mode.out"
    [[ -d "$root/avd" ]]
  fi
  if [[ "$mode" == descendant-success || "$mode" == descendant-fail ]]; then
    local child state
    child="$(cat "$root/child.pid")"
    for _ in {1..40}; do
      state="$(ps -o stat= -p "$child" 2>/dev/null | tr -d ' ' || true)"
      [[ -z "$state" || "$state" == Z* ]] && break
      sleep .05
    done
    [[ -z "$state" || "$state" == Z* ]] || { echo "descendant $child remains alive"; return 1; }
    if [[ ! -f "$root/androidTest-results/$(basename "$report")" ]]; then
      echo "report not preserved: $root/androidTest-results/$(basename "$report") source=$report"
      find "$root" -maxdepth 3 -type f -print >&2
      return 1
    fi
  fi
}
for mode in success gradle-fail boot-fail avd-fail int term stuck cleanup-fail descendant-success descendant-fail; do
  cat >"$tmp/gradle" <<MOCK
#!/usr/bin/env bash
touch "$tmp/run-$mode/gradle.started"
printf 'ANDROID_ADB_SERVER_PORT=%s ADB_SERVER_SOCKET=%s ANDROID_SERIAL=%s\n' "\${ANDROID_ADB_SERVER_PORT:-}" "\${ADB_SERVER_SOCKET:-}" "\${ANDROID_SERIAL:-}"
mkdir -p "\$(dirname "\$MOCK_REPORT_PATH")"
printf '<testsuite/>\n' > "\$MOCK_REPORT_PATH"
case "$mode" in
gradle-fail) exit 23 ;;
descendant-success|descendant-fail)
  sleep 300 &
  echo \$! > "\$ZELO_RUN_ROOT/child.pid"
  [[ "$mode" == descendant-fail ]] && exit 23
  exit 0
  ;;
int|term) trap 'exit 0' INT TERM; while :; do sleep .1; done ;;
stuck) trap '' TERM INT; while :; do sleep .1; done ;;
esac
exit 0
MOCK
  chmod +x "$tmp/gradle"
  expected=0; [[ "$mode" == gradle-fail ]] && expected=23
  [[ "$mode" == boot-fail ]] && expected=1
  [[ "$mode" == avd-fail ]] && expected=42
  [[ "$mode" == int ]] && expected=130
  [[ "$mode" == term ]] && expected=143
  [[ "$mode" == stuck ]] && expected=143
  [[ "$mode" == cleanup-fail ]] && expected=1
  [[ "$mode" == descendant-fail ]] && expected=23
  run "$mode" "$expected"
  rm -f "$repo/app/build/outputs/androidTest-results/zelo-teardown-$mode.xml"
done
echo "PASS: success/failure, boot failure, INT/TERM, exited-leader descendants, cleanup failure, reports and external-process preservation"
