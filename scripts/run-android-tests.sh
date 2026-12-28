#!/usr/bin/env bash
# Runs instrumented tests against an execution-owned emulator, never a user AVD.
set -uo pipefail

if [[ $# -lt 1 ]]; then
  echo "usage: $0 <api-level> [gradle arguments...]" >&2
  exit 2
fi
api="$1"; shift
case "$api" in 31|35) ;; *) echo "unsupported API: $api" >&2; exit 2;; esac

sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [[ -z "$sdk" ]]; then echo "ANDROID_SDK_ROOT/ANDROID_HOME is required" >&2; exit 2; fi
emulator="$sdk/emulator/emulator"
adb="$sdk/platform-tools/adb"
avdmanager="$sdk/cmdline-tools/latest/bin/avdmanager"
[[ -x "$emulator" && -x "$adb" && -x "$avdmanager" ]] || { echo "Android SDK tools missing" >&2; exit 2; }

run_id="zelo-${api}-$$-${RANDOM}"
avd="$run_id"
home="$(mktemp -d "${TMPDIR:-/tmp}/zelo-android.XXXXXX")" || exit 1
port=$((20000 + ($$ % 20000)))
serial="emulator-$port"
avd_created=0
emulator_pid=""
cleanup() {
  local original=$? cleanup_failed=0
  trap - EXIT INT TERM
  if [[ -n "$emulator_pid" ]] && kill -0 "$emulator_pid" 2>/dev/null; then
    "$adb" -s "$serial" emu kill >/dev/null 2>&1 || kill "$emulator_pid" 2>/dev/null || cleanup_failed=1
    wait "$emulator_pid" 2>/dev/null || true
  fi
  if (( avd_created )); then
    "$avdmanager" delete avd -n "$avd" >/dev/null 2>&1 || cleanup_failed=1
  fi
  rm -rf -- "$home" || cleanup_failed=1
  if (( cleanup_failed )); then echo "ERROR: cleanup incomplete for owned run $run_id" >&2; fi
  (( original == 0 && cleanup_failed )) && original=1
  exit "$original"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

export ANDROID_AVD_HOME="$home/avd"
mkdir -p "$ANDROID_AVD_HOME"
image="system-images;android-${api};google_apis;x86_64"
printf 'no\n' | "$avdmanager" create avd -n "$avd" -k "$image" --force || exit $?
avd_created=1
"$emulator" -avd "$avd" -port "$port" -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect >"$home/emulator.log" 2>&1 &
emulator_pid=$!
export ANDROID_SERIAL="$serial"
booted=0
for _ in $(seq 1 180); do
  if ! kill -0 "$emulator_pid" 2>/dev/null; then echo "emulator exited during boot" >&2; exit 1; fi
  if "$adb" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | grep -q '^1'; then booted=1; break; fi
  sleep 2
done
(( booted )) || { cat "$home/emulator.log" >&2; echo "emulator boot timed out" >&2; exit 1; }
./gradlew --no-daemon "$@" :app:connectedDebugAndroidTest
