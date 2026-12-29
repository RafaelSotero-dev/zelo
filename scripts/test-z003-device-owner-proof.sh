#!/usr/bin/env bash
set -Eeuo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/z003-proof-mock.XXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[[ -n "$sdk" ]] || { echo "ANDROID_SDK_ROOT required" >&2; exit 2; }
mkdir -p "$tmp/mockbin" "$tmp/sdk/emulator" "$tmp/sdk/platform-tools" "$tmp/sdk/cmdline-tools/12.0/bin"
cat >"$tmp/mockbin/ss" <<'MOCK'
#!/usr/bin/env bash
if [[ "$*" == *ltnp* ]]; then
  [[ -f "$Z003_RUN_ROOT/adb.pid" ]] || exit 0
  printf 'LISTEN 0 4 127.0.0.1:%s 0.0.0.0:* users:(("adb",pid=%s,fd=3))\n' \
    "$ANDROID_ADB_SERVER_PORT" "$(cat "$Z003_RUN_ROOT/adb.pid")"
fi
MOCK
cat >"$tmp/adb" <<'MOCK'
#!/usr/bin/env bash
args="$*"
if [[ "$args" == *"nodaemon server"* ]]; then
  echo "$$" >"$Z003_RUN_ROOT/adb.pid"
  trap 'exit 0' TERM INT
  while :; do sleep 300 & wait $!; done
fi
if [[ "$args" == *"sys.boot_completed"* ]]; then
  if [[ "${Z003_MOCK_HANG_BOOT:-0}" == 1 ]]; then
    touch "$Z003_RUN_ROOT/boot-wait"
    while :; do sleep 300 & wait $!; done
  fi
  echo 1; exit 0
fi
if [[ "$args" == *" devices"* ]]; then echo 'List of devices attached'; echo "${ANDROID_SERIAL}	device"; exit 0; fi
if [[ "$args" == *"getprop ro.kernel.qemu"* ]]; then echo 0; exit 0; fi
if [[ "$args" == *"dpm "* ]]; then echo "MOCK ERROR: dpm must not be reached" >>"$Z003_RUN_ROOT/dpm-called"; exit 90; fi
exit 0
MOCK
cat >"$tmp/emulator" <<'MOCK'
#!/usr/bin/env bash
trap 'exit 0' TERM INT
while :; do sleep 300 & wait $!; done
MOCK
cat >"$tmp/avdmanager" <<'MOCK'
#!/usr/bin/env bash
mkdir -p "$ANDROID_AVD_HOME/$4.avd"
MOCK
chmod +x "$tmp/mockbin/ss" "$tmp/adb" "$tmp/emulator" "$tmp/avdmanager"
root="$tmp/run"
set +e
PATH="$tmp/mockbin:$PATH" \
ANDROID_SDK_ROOT="$sdk" \
JAVA_HOME="${JAVA_HOME:?JAVA_HOME required}" \
Z003_RUN_ROOT="$root" \
Z003_ADB_BIN="$tmp/adb" Z003_EMULATOR_BIN="$tmp/emulator" \
Z003_AVDMANAGER_BIN="$tmp/avdmanager" \
  "$repo/scripts/z003-device-owner-proof.sh" 31 >"$tmp/output" 2>&1
rc=$?
set -e
[[ "$rc" != 0 ]] || { echo "identity mismatch unexpectedly passed"; cat "$tmp/output"; exit 1; }
[[ ! -e "$root/dpm-called" ]] || { echo "dpm executed despite identity mismatch"; exit 1; }
[[ ! -d "$root/avd" ]] || { echo "owned mock AVD was not cleaned"; exit 1; }
grep -q 'refusing dpm' "$tmp/output" || { cat "$tmp/output"; exit 1; }
[[ -f "$root/build.log" && -f "$root/emulator.log" ]] || {
  cat "$tmp/output"; find "$root" -maxdepth 2 -type f -print; exit 1;
}
echo "PASS: private ADB/AVD identity mismatch blocks dpm and cleans only the owned mock AVD"

# A TERM during a private ADB boot probe must stop owned processes and remove
# only the marked mock AVD while keeping the run logs for diagnosis.
term_root="$tmp/term-run"
env PATH="$tmp/mockbin:$PATH" ANDROID_SDK_ROOT="$sdk" \
  JAVA_HOME="${JAVA_HOME:?JAVA_HOME required}" Z003_RUN_ROOT="$term_root" \
  Z003_ADB_BIN="$tmp/adb" Z003_EMULATOR_BIN="$tmp/emulator" \
  Z003_AVDMANAGER_BIN="$tmp/avdmanager" Z003_MOCK_HANG_BOOT=1 \
  python3 -c 'import os,signal,sys; signal.signal(signal.SIGTERM,signal.SIG_DFL); os.execv(sys.argv[1],sys.argv[1:])' \
  "$repo/scripts/z003-device-owner-proof.sh" 31 >"$tmp/term-output" 2>&1 &
term_pid=$!
for _ in {1..500}; do [[ -e "$term_root/boot-wait" ]] && break; sleep .05; done
[[ -e "$term_root/boot-wait" ]] || { echo "mock harness never reached boot wait"; cat "$tmp/term-output"; exit 1; }
kill -TERM "$term_pid"
set +e; wait "$term_pid"; term_rc=$?; set -e
[[ "$term_rc" == 143 ]] || { echo "TERM exit=$term_rc expected=143"; cat "$tmp/term-output"; exit 1; }
[[ ! -d "$term_root/avd" && -f "$term_root/emulator.log" && -f "$term_root/adb.log" ]]
[[ ! -e "$term_root/dpm-called" ]]
echo "PASS: TERM cleans the owned mock AVD, preserves logs and never reaches dpm"

int_root="$tmp/int-run"
env PATH="$tmp/mockbin:$PATH" ANDROID_SDK_ROOT="$sdk" \
  JAVA_HOME="${JAVA_HOME:?JAVA_HOME required}" Z003_RUN_ROOT="$int_root" \
  Z003_ADB_BIN="$tmp/adb" Z003_EMULATOR_BIN="$tmp/emulator" \
  Z003_AVDMANAGER_BIN="$tmp/avdmanager" Z003_MOCK_HANG_BOOT=1 \
  python3 -c 'import os,signal,sys; signal.signal(signal.SIGINT,signal.SIG_DFL); os.execv(sys.argv[1],sys.argv[1:])' \
  "$repo/scripts/z003-device-owner-proof.sh" 31 >"$tmp/int-output" 2>&1 &
int_pid=$!
for _ in {1..500}; do [[ -e "$int_root/boot-wait" ]] && break; sleep .05; done
[[ -e "$int_root/boot-wait" ]] || { echo "mock harness never reached boot wait"; cat "$tmp/int-output"; exit 1; }
kill -INT "$int_pid"
set +e; wait "$int_pid"; int_rc=$?; set -e
[[ "$int_rc" == 130 ]] || { echo "INT exit=$int_rc expected=130"; cat "$tmp/int-output"; exit 1; }
[[ ! -d "$int_root/avd" && -f "$int_root/emulator.log" && -f "$int_root/adb.log" ]]
[[ ! -e "$int_root/dpm-called" ]]
echo "PASS: INT cleans the owned mock AVD, preserves logs and never reaches dpm"
