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
if [[ "$args" == *"sys.boot_completed"* ]]; then echo 1; exit 0; fi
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
