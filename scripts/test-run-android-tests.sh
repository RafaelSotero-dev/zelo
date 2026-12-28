#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/zelo-runner-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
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
mkdir -p "$ANDROID_AVD_HOME/$4.avd"
MOCK
cat >"$bin/adb" <<'MOCK'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$ANDROID_ADB_SERVER_PORT" "$ADB_SERVER_SOCKET" "$*" >>"$ZELO_RUN_ROOT/adb.calls"
if [[ " $* " == *" nodaemon "* ]]; then
  echo "$$" >"$ZELO_RUN_ROOT/adb.pid"
  trap 'exit 0' TERM INT
  while :; do sleep .1; done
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
while :; do sleep .1; done
MOCK
chmod +x "$sdk/cmdline-tools/12.0/bin/avdmanager" "$bin/adb" "$sdk/emulator/emulator"
external="$tmp/external-device"; touch "$external"
run() {
  local mode=$1 expected=$2 root="$tmp/run-$1"
  set +e
  env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$root" ZELO_GRADLE="$tmp/gradle" \
    MOCK_BOOT_FAIL="$([[ "$mode" == boot-fail ]] && echo 1 || echo 0)" \
    MOCK_FAIL_RM_PATH="$([[ "$mode" == cleanup-fail ]] && echo "$root/avd" || echo '')" \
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
  if [[ "$mode" == cleanup-fail ]]; then
    grep -q 'cleanup: failed removing owned AVD files' "$tmp/$mode.out"
    [[ -d "$root/avd" ]]
  fi
}
for mode in success gradle-fail boot-fail int term stuck cleanup-fail; do
  cat >"$tmp/gradle" <<MOCK
#!/usr/bin/env bash
touch "$tmp/run-$mode/gradle.started"
printf 'ANDROID_ADB_SERVER_PORT=%s ADB_SERVER_SOCKET=%s ANDROID_SERIAL=%s\n' "\${ANDROID_ADB_SERVER_PORT:-}" "\${ADB_SERVER_SOCKET:-}" "\${ANDROID_SERIAL:-}"
case "$mode" in
gradle-fail) exit 23 ;;
int|term) trap 'exit 0' INT TERM; while :; do sleep .1; done ;;
stuck) trap '' TERM INT; while :; do sleep .1; done ;;
esac
exit 0
MOCK
  chmod +x "$tmp/gradle"
  expected=0; [[ "$mode" == gradle-fail ]] && expected=23
  [[ "$mode" == boot-fail ]] && expected=1
  [[ "$mode" == int ]] && expected=130
  [[ "$mode" == term ]] && expected=143
  [[ "$mode" == stuck ]] && expected=143
  [[ "$mode" == cleanup-fail ]] && expected=1
  run "$mode" "$expected"
done
echo "PASS: success, Gradle failure, boot failure, INT, TERM, stubborn process, cleanup failure, ownership fixture"
