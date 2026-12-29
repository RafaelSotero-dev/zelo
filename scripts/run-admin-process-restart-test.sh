#!/usr/bin/env bash
# Two-phase real process-death + reboot check on a fresh, private, disposable AVD.
set -euo pipefail
if [[ $# != 1 || ! "$1" =~ ^(31|35)$ ]]; then
  echo "usage: $0 <31|35>" >&2
  exit 2
fi
api=$1
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[[ -n "$sdk" ]] || { echo "ANDROID_SDK_ROOT/ANDROID_HOME required" >&2; exit 2; }
cmdline="${ANDROID_CMDLINE_TOOLS:-12.0}"
adb="$sdk/platform-tools/adb"
emulator="$sdk/emulator/emulator"
avdmanager="$sdk/cmdline-tools/$cmdline/bin/avdmanager"
[[ -x "$adb" && -x "$emulator" && -x "$avdmanager" ]] || {
  echo "pinned Android SDK tools missing" >&2
  exit 2
}
command -v setsid >/dev/null || { echo "setsid required" >&2; exit 2; }
command -v ss >/dev/null || { echo "ss required for private ADB ownership validation" >&2; exit 2; }

run_id="zelo-z007-restart-api${api}-$(date +%s)-$$-${RANDOM}"
artifacts_base="${ZELO_ADMIN_TEST_ROOT:-$HOME/.cache/zelo-z002/z007-process-tests}"
root="$artifacts_base/$run_id"
if [[ -e "$root" ]]; then echo "run directory already exists" >&2; exit 1; fi
umask 077
mkdir -p "$root"
owner="$root/OWNER"
printf '%s\n' "$run_id" >"$owner"
avd_home="$root/avd"
avd="$run_id"
adb_port=$((52000 + ($$ % 12000)))
console_port=$((5554 + ($$ % 64) * 2))
serial="emulator-$console_port"
export ANDROID_AVD_HOME="$avd_home"
export ANDROID_SERIAL="$serial"
export ANDROID_ADB_SERVER_PORT="$adb_port"
export ADB_SERVER_SOCKET="tcp:127.0.0.1:$adb_port"

adb_pid=""
emulator_pid=""
gradle_pid=""
avd_created=0
cleanup_started=0
adb_cmd() { "$adb" -P "$adb_port" "$@"; }
process_running() {
  local pid=$1 state
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null || return 1
  state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ')"
  [[ -n "$state" && "$state" != Z* ]]
}
server_owns_port() {
  local sockets
  sockets="$(ss -H -ltnp "sport = :$adb_port" 2>/dev/null)" || return 1
  [[ "$sockets" == *"pid=$adb_pid,"* ]]
}
stop_group() {
  local pgid=$1 label=$2
  [[ -n "$pgid" ]] || return 0
  if kill -0 -- "-$pgid" 2>/dev/null; then
    kill -TERM -- "-$pgid" 2>/dev/null || true
    for _ in {1..30}; do
      kill -0 -- "-$pgid" 2>/dev/null || break
      sleep .1
    done
    if kill -0 -- "-$pgid" 2>/dev/null; then
      kill -KILL -- "-$pgid" 2>/dev/null || true
    fi
  fi
  echo "stopped owned $label group=$pgid"
}
cleanup() {
  local original=$? failed=0
  (( cleanup_started )) && return
  cleanup_started=1
  trap - EXIT
  trap '' INT TERM
  stop_group "$gradle_pid" Gradle
  stop_group "$emulator_pid" emulator
  stop_group "$adb_pid" private-ADB
  if (( avd_created )); then
    if [[ -f "$owner" && "$(cat "$owner")" == "$run_id" && "$avd_home" == "$root/avd" ]]; then
      rm -rf -- "$avd_home" || failed=1
    else
      echo "AVD ownership validation failed; preserved $avd_home" >&2
      failed=1
    fi
  fi
  echo "run=$run_id artifacts=$root"
  if (( original != 0 )); then exit "$original"; fi
  (( failed == 0 )) || exit 1
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -m 700 "$avd_home"
image="system-images;android-${api};google_apis;x86_64"
avd_created=1
printf 'no\n' | "$avdmanager" create avd -n "$avd" -k "$image" --force \
  >"$root/avdmanager.log" 2>&1

setsid "$adb" -P "$adb_port" nodaemon server >"$root/adb.log" 2>&1 &
adb_pid=$!
disown "$adb_pid" 2>/dev/null || true
for _ in {1..50}; do
  process_running "$adb_pid" || { echo "private ADB server failed to start" >&2; exit 1; }
  adb_cmd devices >/dev/null 2>&1 && break
  sleep .1
done
process_running "$adb_pid" && server_owns_port || {
  echo "private ADB port is not owned by this run" >&2
  exit 1
}

setsid "$emulator" -avd "$avd" -port "$console_port" -no-window -no-audio \
  -no-boot-anim -no-snapshot -no-snapshot-save -wipe-data -gpu swiftshader_indirect \
  >"$root/emulator.log" 2>&1 &
emulator_pid=$!
disown "$emulator_pid" 2>/dev/null || true
wait_for_boot() {
  local booted=0
  adb_cmd wait-for-device >/dev/null 2>&1 || true
  for _ in {1..180}; do
    process_running "$emulator_pid" || { echo "owned emulator exited" >&2; return 1; }
    if adb_cmd -s "$serial" shell getprop sys.boot_completed 2>/dev/null | grep -q '^1'; then
      booted=1
      break
    fi
    sleep 2
  done
  (( booted )) || { echo "emulator boot timed out" >&2; return 1; }
  local online
  online="$(adb_cmd devices | awk 'NR > 1 && $2 == "device" { print $1 }')"
  [[ "$online" == "$serial" ]] || { echo "private ADB does not own exactly the expected emulator" >&2; return 1; }
}
wait_for_boot

setsid ./gradlew --no-daemon -Pkotlin.compiler.execution.strategy=in-process \
  :app:installDebug :app:installDebugAndroidTest >"$root/install.log" 2>&1 &
gradle_pid=$!
if ! wait "$gradle_pid"; then
  cat "$root/install.log" >&2
  exit 1
fi
gradle_pid=""
if ! adb_cmd -s "$serial" shell pm path org.zelo >/dev/null ||
   ! adb_cmd -s "$serial" shell pm path org.zelo.test >/dev/null; then
  echo "expected Zelo and Zelo test packages not installed on owned AVD" >&2
  exit 1
fi

run_phase() {
  local method=$1 output="$root/${method}.instrumentation.log"
  local selector="org.zelo.admin.AdminProcessRestartTest#$method"
  if ! adb_cmd -s "$serial" shell am instrument -w -e class "$selector" \
      org.zelo.test/androidx.test.runner.AndroidJUnitRunner >"$output" 2>&1; then
    cat "$output" >&2
    return 1
  fi
  cat "$output"
  grep -q 'OK (1 test)' "$output" &&
    grep -q 'INSTRUMENTATION_CODE: -1' "$output" &&
    ! grep -Eq 'FAILURES!!!|INSTRUMENTATION_STATUS_CODE: -2|shortMsg=' "$output" || {
      echo "instrumentation phase failed: $method" >&2
      return 1
    }
}

run_phase stageSessionAndPersistentLockoutBeforeHarnessKillsProcess

# Only exact package IDs on this private, newly created AVD are stopped. No host PID is targeted.
adb_cmd -s "$serial" shell am force-stop org.zelo
adb_cmd -s "$serial" shell am force-stop org.zelo.test
for package in org.zelo org.zelo.test; do
  pids="$(adb_cmd -s "$serial" shell pidof "$package" 2>/dev/null | tr -d '\r' || true)"
  [[ -z "$pids" ]] || { echo "package process survived force-stop: $package" >&2; exit 1; }
done

# Real guest reboot: no Device Owner provisioning, persistent policy, or user device is involved.
adb_cmd -s "$serial" reboot >"$root/reboot.log" 2>&1 || true
wait_for_boot
run_phase verifyProcessRestartRetainsAttemptsAndKeystoreButNotSession
