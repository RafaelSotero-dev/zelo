#!/usr/bin/env bash
# One private ADB server, emulator and Gradle process tree per invocation.
set -uo pipefail
if [[ $# -lt 1 ]]; then echo "usage: $0 <31|35> [Gradle args...]" >&2; exit 2; fi
api=$1; shift
case "$api" in 31|35) ;; *) echo "unsupported API: $api" >&2; exit 2;; esac
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[[ -n "$sdk" ]] || { echo "ANDROID_SDK_ROOT/ANDROID_HOME required" >&2; exit 2; }
cmdline="${ANDROID_CMDLINE_TOOLS:-12.0}"
emulator="$sdk/emulator/emulator"; adb="$sdk/platform-tools/adb"
avdmanager="${ANDROID_AVDMANAGER:-$sdk/cmdline-tools/$cmdline/bin/avdmanager}"
[[ -x "$emulator" && -x "$adb" && -x "$avdmanager" ]] || { echo "pinned Android SDK tools missing (cmdline-tools/$cmdline)" >&2; exit 2; }
command -v setsid >/dev/null || { echo "setsid required" >&2; exit 2; }
command -v ss >/dev/null || { echo "ss required for private ADB ownership validation" >&2; exit 2; }

run_id="zelo-${api}-$(date +%s)-$$-${RANDOM}"
root="${ZELO_RUN_ROOT:-${TMPDIR:-/tmp}/$run_id}"
if [[ -e "$root" ]]; then echo "run path already exists: $root" >&2; exit 1; fi
umask 077
mkdir -m 700 "$root" || exit 1
owner="$root/OWNER"
printf '%s\n' "$run_id" >"$owner" || exit 1
result_file="$root/zelo-status.txt"
write_status() { printf 'instrumented=%s\nmaestro=%s\n' "$1" "$2" >"$result_file"; }
write_status not-run not-run
avd_home="$root/avd"
avd="$run_id"
adb_port=$((50371 + ($$ % 1000) * 2))
# Emulator console ports use Android's supported even range; ADB is console+1.
console_port=$((5554 + ($$ % 64) * 2))
serial="emulator-$console_port"
export ANDROID_AVD_HOME="$avd_home" ANDROID_SERIAL="$serial"
export ANDROID_ADB_SERVER_PORT="$adb_port" ADB_SERVER_SOCKET="tcp:127.0.0.1:$adb_port"

adb_pid="" emulator_pid="" gradle_pid="" avd_created=0 cleanup_started=0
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
  local pgid=$1 label=$2 failed=0
  [[ -n "$pgid" ]] || return 0
  # The dedicated session/group remains ours after its leader exits.
  if kill -0 -- "-$pgid" 2>/dev/null; then
    kill -TERM -- "-$pgid" 2>/dev/null || failed=1
    for _ in {1..30}; do
      kill -0 -- "-$pgid" 2>/dev/null || break
      sleep .1
    done
    if kill -0 -- "-$pgid" 2>/dev/null; then
      kill -KILL -- "-$pgid" 2>/dev/null || failed=1
    fi
  fi
  # Do not wait here: a pathological child can keep wait blocked after KILL.
  (( failed == 0 )) || echo "cleanup: failed to stop owned $label process group=$pgid" >&2
  return "$failed"
}
cleanup() {
  local original=$? failed=0
  (( cleanup_started )) && return
  cleanup_started=1
  trap - EXIT
  trap '' INT TERM
  stop_group "$gradle_pid" Gradle || failed=1
  stop_group "$emulator_pid" emulator || failed=1
  stop_group "$adb_pid" adb || failed=1
  if (( avd_created )); then
    if [[ -f "$owner" ]] && [[ "$(cat "$owner")" == "$run_id" ]] && [[ "$avd_home" == "$root/avd" ]]; then
      rm -rf -- "$avd_home" || { echo "cleanup: failed removing owned AVD files ($root/avd)" >&2; failed=1; }
    else echo "cleanup: ownership validation failed; preserved $root" >&2; failed=1
    fi
  fi
  echo "run=$run_id artifacts=$root"
  (( original != 0 )) && exit "$original"
  (( failed )) && exit 1
  exit 0
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -m 700 "$avd_home" || exit 1
image="system-images;android-${api};google_apis;x86_64"
avd_created=1
printf 'no\n' | "$avdmanager" create avd -n "$avd" -k "$image" --force >"$root/avdmanager.log" 2>&1 || {
  rc=$?
  echo "AVD creation failed; raw output withheld" >&2
  exit "$rc"
}
setsid "$adb" -P "$adb_port" nodaemon server >"$root/adb.log" 2>&1 &
adb_pid=$!
disown "$adb_pid" 2>/dev/null || true
for _ in {1..50}; do
  process_running "$adb_pid" || { echo "private ADB server failed to start or port is already owned" >&2; exit 1; }
  "$adb" devices >/dev/null 2>&1 && break
  sleep .1
done
"$adb" devices >/dev/null 2>&1 || { echo "private ADB server not responding" >&2; exit 1; }
sleep .1
process_running "$adb_pid" && server_owns_port || {
  echo "private ADB ownership validation failed on port $adb_port" >&2
  exit 1
}
setsid "$emulator" -avd "$avd" -port "$console_port" -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect >"$root/emulator.log" 2>&1 &
emulator_pid=$!
disown "$emulator_pid" 2>/dev/null || true
booted=0
for _ in {1..180}; do
  process_running "$emulator_pid" || { echo "emulator exited during boot" >&2; exit 1; }
  if "$adb" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | grep -q '^1'; then booted=1; break; fi
  sleep 2
done
(( booted )) || { echo "emulator boot timed out; see $root/emulator.log" >&2; exit 1; }
gradle="${ZELO_GRADLE:-./gradlew}"
setsid "$gradle" --no-daemon -Pkotlin.compiler.execution.strategy=in-process "$@" :app:connectedDebugAndroidTest >"$root/gradle.log" 2>&1 &
gradle_pid=$!
wait "$gradle_pid"; rc=$?
# Retain its PGID: descendants can outlive the Gradle leader.
instrumented=success
(( rc == 0 )) || instrumented=failure
maestro=not-run
write_status "$instrumented" "$maestro"
if [[ -d app/build/outputs/androidTest-results ]]; then
  cp -a app/build/outputs/androidTest-results "$root/" || {
    echo "could not preserve instrumented XML reports in $root" >&2
    (( rc != 0 )) || rc=1
  }
fi
if (( rc != 0 )); then
  maestro=skipped-instrumented-failure
  write_status "$instrumented" "$maestro"
elif [[ -n "${MAESTRO_BIN:-}" ]]; then
  apk="app/build/outputs/apk/debug/app-debug.apk"
  if maestro_result="$(scripts/run-maestro-smoke.sh "$adb" "$serial" "$apk" \
    "$MAESTRO_BIN" .maestro/preview-home.yaml "$root/maestro-private")"; then
    maestro=success
  else
    maestro="$maestro_result"
    write_status "$instrumented" "$maestro"
    echo "Maestro preview smoke failed ($maestro); raw output withheld" >&2
    exit 1
  fi
  write_status "$instrumented" "$maestro"
else
  maestro=not-configured
  write_status "$instrumented" "$maestro"
fi
exit "$rc"
