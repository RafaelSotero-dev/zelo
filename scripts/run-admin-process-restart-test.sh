#!/usr/bin/env bash
# Two-phase process-death/reboot test. No default ADB and no user device are targeted.
set -Eeuo pipefail
[[ $# == 1 && ( "$1" == 31 || "$1" == 35 ) ]] || { echo "usage: $0 <31|35>" >&2; exit 2; }
api=$1
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[[ -n "$sdk" ]] || { echo "ANDROID_SDK_ROOT/ANDROID_HOME required" >&2; exit 2; }
cmdline="${ANDROID_CMDLINE_TOOLS:-12.0}"
adb="$sdk/platform-tools/adb"
emulator="$sdk/emulator/emulator"
avdmanager="$sdk/cmdline-tools/$cmdline/bin/avdmanager"
[[ -x "$adb" && -x "$emulator" && -x "$avdmanager" ]] || { echo "pinned SDK tools missing" >&2; exit 2; }
for tool in setsid ss timeout ps tr awk grep sed; do
  command -v "$tool" >/dev/null || { echo "$tool required" >&2; exit 2; }
done

run_id="zelo-z007-restart-api${api}-$(date +%s)-$$-${RANDOM}"
artifacts_base="${ZELO_ADMIN_TEST_ROOT:-$HOME/.cache/zelo-z002/z007-process-tests}"
root="$artifacts_base/$run_id"
[[ ! -e "$root" ]] || { echo "refusing existing root $root" >&2; exit 1; }
umask 077
mkdir -p "$root"
printf '%s\n' "$run_id" >"$root/OWNER"
avd_home="$root/avd"
avd="$run_id"
adb_port=$((52000 + ($$ % 12000)))
console_port=$((5554 + ($$ % 64) * 2))
serial="emulator-$console_port"
export ANDROID_AVD_HOME="$avd_home" ANDROID_SERIAL="$serial"
export ANDROID_ADB_SERVER_PORT="$adb_port" ADB_SERVER_SOCKET="tcp:127.0.0.1:$adb_port"

adb_pid="" adb_pgid="" adb_server_pid="" emulator_pid="" emulator_pgid="" emulator_child_pid=""
gradle_pid="" gradle_pgid=""
avd_created=0 cleanup_started=0
gradle_wrapper="${Z007_GRADLE_WRAPPER:-$repo/gradlew}"
adb_serial() { timeout --signal=TERM --kill-after=3s 15s "$adb" -P "$adb_port" -s "$serial" "$@"; }
adb_serial_slow() { local seconds=$1; shift; timeout --signal=TERM --kill-after=5s "${seconds}s" "$adb" -P "$adb_port" -s "$serial" "$@"; }
process_running() {
  local pid=$1 state
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null || return 1
  state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ')"
  [[ -n "$state" && "$state" != Z* ]]
}
server_owns_port() {
  local sockets
  sockets="$(ss -H -ltnp "sport = :$adb_port" 2>/dev/null)" || return 1
  [[ -n "$adb_server_pid" && "$sockets" == *"pid=$adb_server_pid,"* ]]
}
stop_group() {
  local leader=$1 pgid=$2 label=$3 failed=0 owner=""
  [[ -n "$leader" && -n "$pgid" ]] || return 0
  owner="$(ps -o pgid=,sid= -p "$leader" 2>/dev/null | awk '{print $1 ":" $2}')"
  [[ "$owner" == "$pgid:$pgid" ]] || {
    echo "cleanup refused unverified/reused $label group=$pgid leader=$leader" >&2
    return 1
  }
  group_live() { ps -eo stat=,pgid= | awk -v group="$pgid" '$2 == group && $1 !~ /^Z/ {found=1} END {exit !found}'; }
  # Captured setsid PGID survives leader exit; never signal a guessed process/group.
  kill -TERM -- "-$pgid" 2>/dev/null || true
  for _ in {1..30}; do
    group_live || break
    sleep .1
  done
  if group_live; then
    kill -KILL -- "-$pgid" 2>/dev/null || failed=1
    for _ in {1..10}; do
      group_live || break
      sleep .1
    done
    group_live && failed=1
  fi
  (( failed == 0 )) || { echo "cleanup failed: $label group $pgid (leader $leader)" >&2; return 1; }
  echo "stopped owned $label group=$pgid"
}
cleanup() {
  local original=$? failed=0
  (( cleanup_started )) && return
  cleanup_started=1
  trap - EXIT
  trap '' INT TERM
  stop_group "$gradle_pid" "$gradle_pgid" Gradle || failed=1
  stop_group "$emulator_pid" "$emulator_pgid" emulator || failed=1
  stop_group "$adb_pid" "$adb_pgid" private-ADB || failed=1
  if (( avd_created )); then
    if [[ -f "$root/OWNER" && "$(cat "$root/OWNER")" == "$run_id" && "$avd_home" == "$root/avd" ]]; then
      rm -rf -- "$avd_home" || failed=1
    else
      echo "cleanup refused unowned AVD path; preserved $avd_home" >&2
      failed=1
    fi
  fi
  echo "run=$run_id artifacts=$root"
  (( original == 0 )) || exit "$original"
  (( failed == 0 )) || exit 1
  exit 0
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -m 700 "$avd_home"
avd_created=1
printf 'no\n' | timeout --signal=TERM --kill-after=3s 90s "$avdmanager" create avd \
  -n "$avd" -k "system-images;android-${api};google_apis;x86_64" --force >"$root/avdmanager.log" 2>&1
if ss -H -ltn "sport = :$adb_port" | grep -q . || ss -H -ltn "sport = :$console_port" | grep -q .; then
  echo "private ADB/emulator port collision; refusing to attach" >&2
  exit 1
fi

export Z007_ADB_LOG="$root/adb.log"
setsid bash -c '
  pid_file=$1
  shift
  "$@" >"$Z007_ADB_LOG" 2>&1 &
  server=$!
  printf "%s\n" "$server" >"$pid_file"
  wait "$server"
  # Keep the group owner alive even if the ADB server exits unexpectedly.
  while :; do sleep 1; done
' z007-adb-session "$root/adb.server.pid" "$adb" -P "$adb_port" nodaemon server &
adb_pid=$!; adb_pgid=$adb_pid
printf '%s\n' "$adb_pid" >"$root/adb.pid"
disown "$adb_pid" 2>/dev/null || true
for ((i=0; i<50; i++)); do
  [[ -s "$root/adb.server.pid" ]] && { adb_server_pid="$(cat "$root/adb.server.pid")"; break; }
  process_running "$adb_pid" || { echo "private ADB guardian failed to start" >&2; exit 1; }
  sleep .1
done
[[ -n "$adb_server_pid" ]] || { echo "private ADB server PID was not recorded" >&2; exit 1; }
for _ in {1..50}; do
  process_running "$adb_pid" || { echo "private ADB failed to start" >&2; exit 1; }
  ss -H -ltnp "sport = :$adb_port" 2>/dev/null | grep -F "pid=$adb_server_pid," >/dev/null && break
  sleep .1
done
server_owns_port || { echo "ADB port ownership not proven" >&2; exit 1; }

export Z007_EMULATOR_LOG="$root/emulator.log"
setsid bash -c '
  pid_file=$1
  shift
  "$@" >"$Z007_EMULATOR_LOG" 2>&1 &
  emulator=$!
  printf "%s\n" "$emulator" >"$pid_file"
  wait "$emulator"
  # Preserve a verifiable process-group owner if the emulator child exits early.
  while :; do sleep 1; done
' z007-emulator-session "$root/emulator.child.pid" "$emulator" \
  -avd "$avd" -port "$console_port" -wipe-data -no-snapshot-load \
  -no-snapshot-save -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect &
emulator_pid=$!; emulator_pgid=$emulator_pid
printf '%s\n' "$emulator_pid" >"$root/emulator.pid"
disown "$emulator_pid" 2>/dev/null || true
for ((i=0; i<50; i++)); do
  [[ -s "$root/emulator.child.pid" ]] && { emulator_child_pid="$(cat "$root/emulator.child.pid")"; break; }
  process_running "$emulator_pid" || { echo "emulator guardian failed to start" >&2; exit 1; }
  sleep .1
done
[[ -n "$emulator_child_pid" ]] || { echo "emulator child PID was not recorded" >&2; exit 1; }

verify_identity() {
  local devices args qemu avd_prop
  process_running "$adb_pid" && server_owns_port || { echo "private ADB identity lost" >&2; return 1; }
  devices="$(timeout --signal=TERM --kill-after=3s 15s "$adb" -P "$adb_port" devices | sed '1d;/^[[:space:]]*$/d')"
  [[ "$devices" == "$serial"$'\t'device ]] || { echo "unexpected private devices: $devices" >&2; return 1; }
  process_running "$emulator_pid" && process_running "$emulator_child_pid" || {
    echo "owned emulator process missing" >&2; return 1;
  }
  args="$(tr '\0' ' ' <"/proc/$emulator_child_pid/cmdline")"
  [[ "$args" == *"-avd $avd "* && "$args" == *"-port $console_port "* ]] || {
    echo "emulator process argv identity mismatch" >&2; return 1;
  }
  qemu="$(adb_serial shell getprop ro.kernel.qemu | tr -d '\r')"
  [[ "$qemu" == 1 ]] || { echo "guest QEMU identity not confirmed" >&2; return 1; }
  avd_prop="$(adb_serial shell getprop ro.boot.qemu.avd_name | tr -d '\r')"
  [[ "$avd_prop" == "$avd" ]] || { echo "guest AVD name mismatch" >&2; return 1; }
}
wait_for_boot() {
  local booted=0
  local deadline=$((SECONDS + ${Z007_BOOT_TIMEOUT_SECONDS:-300}))
  while (( SECONDS < deadline )); do
    process_running "$emulator_pid" && process_running "$emulator_child_pid" || {
      echo "owned emulator exited during boot" >&2; return 1;
    }
    if adb_serial shell getprop sys.boot_completed 2>/dev/null | grep -q '^1'; then booted=1; break; fi
    sleep 2
  done
  (( booted )) || { echo "boot timeout" >&2; return 1; }
  verify_identity
}
wait_for_boot

export Z007_GRADLE_RESULT_FILE="$root/gradle.exit"
export Z007_INSTALL_LOG="$root/install.log"
setsid bash -c '
  result_file=$1
  wrapper=$2
  shift 2
  timeout --foreground --signal=TERM --kill-after=5s 180s "$wrapper" "$@" >"$Z007_INSTALL_LOG" 2>&1
  result=$?
  printf "%s\n" "$result" >"$result_file"
  # Keep the original session leader alive until the parent tears the process group down.
  while :; do sleep 1; done
' z007-gradle-session "$Z007_GRADLE_RESULT_FILE" "$gradle_wrapper" \
  --no-daemon -Pkotlin.compiler.execution.strategy=in-process \
  :app:installDebug :app:installDebugAndroidTest &
gradle_pid=$!; gradle_pgid=$gradle_pid
printf '%s\n' "$gradle_pid" >"$root/gradle.pid"
disown "$gradle_pid" 2>/dev/null || true
gradle_ready=0
for ((i=0; i<1900; i++)); do
  process_running "$gradle_pid" || { echo "Gradle session supervisor exited early" >&2; exit 1; }
  [[ -f "$Z007_GRADLE_RESULT_FILE" ]] && { gradle_ready=1; break; }
  sleep .1
done
(( gradle_ready )) || { echo "Gradle install timed out; see $root/install.log" >&2; exit 1; }
gradle_result="$(cat "$Z007_GRADLE_RESULT_FILE")"
[[ "$gradle_result" == 0 ]] || { cat "$root/install.log" >&2; exit "$gradle_result"; }
verify_identity
adb_serial shell pm path org.zelo >/dev/null
adb_serial shell pm path org.zelo.test >/dev/null

run_phase() {
  local method=$1
  local output="$root/${method}.instrumentation.log"
  local selector="org.zelo.admin.AdminProcessRestartTest#$method"
  verify_identity
  adb_serial_slow 90 shell am instrument -w -e z007_reboot_harness confirmed -e notClass '' -e class "$selector" \
    org.zelo.test/androidx.test.runner.AndroidJUnitRunner >"$output" 2>&1 || {
      cat "$output" >&2; return 1;
    }
  cat "$output"
  grep -q 'OK (1 test)' "$output" &&
    grep -q 'INSTRUMENTATION_CODE: -1' "$output" &&
    ! grep -Eq 'FAILURES!!!|INSTRUMENTATION_STATUS_CODE: -2|shortMsg=' "$output" || {
      echo "instrumentation phase failed: $method" >&2; return 1;
    }
}
run_phase stageSessionAndPersistentLockoutBeforeHarnessKillsProcess

# Identity is re-proven immediately before each state-changing command.
verify_identity
adb_serial shell am force-stop org.zelo
verify_identity
adb_serial shell am force-stop org.zelo.test
for package in org.zelo org.zelo.test; do
  pids="$(adb_serial shell pidof "$package" 2>/dev/null | tr -d '\r' || true)"
  [[ -z "$pids" ]] || { echo "package process survived force-stop: $package" >&2; exit 1; }
done
verify_identity
adb_serial reboot >"$root/reboot.log" 2>&1 || true
wait_for_boot
run_phase verifyProcessRestartRetainsAttemptsAndKeystoreButNotSession
