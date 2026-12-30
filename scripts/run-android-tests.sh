#!/usr/bin/env bash
# One private ADB server, emulator and Gradle process tree per invocation.
set -uo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -lt 1 ]]; then echo "usage: $0 <31|35> [Gradle args...]" >&2; exit 2; fi
api=$1; shift
case "$api" in 31|35) ;; *) echo "unsupported API: $api" >&2; exit 2;; esac
proof_mode=0
if [[ "${1:-}" == --z007-process-restart ]]; then
  proof_mode=1
  shift
  [[ $# == 0 ]] || { echo "Z007 proof mode takes no Gradle arguments" >&2; exit 2; }
  [[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_REF:-}" == refs/heads/main &&
     "${GITHUB_SHA:-}" =~ ^[0-9a-f]{40}$ &&
     "${Z007_TASK_SHA:-}" =~ ^[0-9a-f]{40}$ &&
     "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ ]] || {
    echo "Z007 proof mode is reserved for the reviewed hosted workflow" >&2; exit 2;
  }
fi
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
if (( proof_mode )); then printf 'SKIP not-executed\n' >"$root/z007-proof-status"; fi
avd_home="$root/avd"
avd="$run_id"
adb_port=$((50371 + ($$ % 1000) * 2))
# Emulator console ports use Android's supported even range; ADB is console+1.
console_port=$((5554 + ($$ % 64) * 2))
serial="emulator-$console_port"
export ANDROID_AVD_HOME="$avd_home" ANDROID_SERIAL="$serial"
export ZELO_RUN_AVD_NAME="$avd"
export ANDROID_ADB_SERVER_PORT="$adb_port" ADB_SERVER_SOCKET="tcp:127.0.0.1:$adb_port"

adb_pid="" emulator_pid="" gradle_pid="" proof_pid="" avd_created=0 cleanup_started=0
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
  local pgid=$1 label=$2 failed=0 state
  [[ -n "$pgid" ]] || return 0
  group_state() {
    local members counts valid count
    members="$(ps -eo stat=,pgid=)" || return 2
    [[ -n "$members" ]] || return 2
    counts="$(awk -v group="$pgid" 'NF == 2 && $2 ~ /^[0-9]+$/ {valid++; if ($2 == group && $1 !~ /^Z/) n++} END {print valid+0, n+0}' <<<"$members")" || return 2
    read -r valid count <<<"$counts"
    [[ "$valid" =~ ^[0-9]+$ && "$valid" -gt 0 && "$count" =~ ^[0-9]+$ ]] || return 2
    (( count == 0 )) && return 1
    return 0
  }
  wait_group() {
    local tries=$1
    local i
    for ((i=0; i<tries; i++)); do
      group_state
      state=$?
      [[ "$state" == 1 ]] && return 0
      [[ "$state" == 2 ]] && return 2
      sleep .1
    done
    group_state
    state=$?
    [[ "$state" == 1 ]] && return 0
    [[ "$state" == 2 ]] && return 2
    return 1
  }
  group_state
  state=$?
  if [[ "$state" == 2 ]]; then
    echo "cleanup: could not inspect owned $label process group=$pgid" >&2
    failed=1
    kill -TERM -- "-$pgid" 2>/dev/null || true
    kill -KILL -- "-$pgid" 2>/dev/null || true
  elif [[ "$state" == 0 ]]; then
    kill -TERM -- "-$pgid" 2>/dev/null || true
    if wait_group "${ZELO_GROUP_TERM_WAIT_ITERATIONS:-30}"; then
      :
    else
      state=$?
      [[ "$state" != 2 ]] || failed=1
      kill -KILL -- "-$pgid" 2>/dev/null || true
      wait_group "${ZELO_GROUP_KILL_WAIT_ITERATIONS:-30}" || failed=1
    fi
  fi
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
  stop_group "$proof_pid" Z007-proof || failed=1
  stop_group "$emulator_pid" emulator || failed=1
  stop_group "$adb_pid" adb || failed=1
  if (( avd_created )); then
    if [[ -f "$owner" ]] && [[ "$(cat "$owner")" == "$run_id" ]] && [[ "$avd_home" == "$root/avd" ]]; then
      rm -rf -- "$avd_home" || { echo "cleanup: failed removing owned AVD files ($root/avd)" >&2; failed=1; }
    else echo "cleanup: ownership validation failed; preserved $root" >&2; failed=1
    fi
  fi
  if (( proof_mode )); then
    local phase=SKIP reason=not-executed result=FAIL cleanup=PASS summary="$root/z007-summary.txt"
    if [[ -f "$root/z007-proof-status" ]]; then
      IFS=' ' read -r phase reason <"$root/z007-proof-status"
    elif (( original != 0 )) && [[ "$reason" == not-executed ]]; then
      reason=runner-or-build-failed
    fi
    rm -f "$root/gradle.log" "$root/adb.log" "$root/emulator.log" "$root/avdmanager.log" "$root/proof.log" \
      "$root/adb.pgid" "$root/emulator.pgid" "$root/gradle.pgid" "$root/proof.pgid" || failed=1
    rm -rf "$root/androidTest-results" "$root/z007-phases" || failed=1
    rm -f "$root/z007-proof-status" || failed=1
    (( failed == 0 )) || cleanup=FAIL
    if (( original == 0 && failed == 0 )) && [[ "$phase" == PASS ]]; then result=PASS; fi
    if ! printf 'main_sha=%s task_sha=%s run=%s api=%s proof=%s reason=%s cleanup=%s result=%s\n' \
      "$GITHUB_SHA" "$Z007_TASK_SHA" "$GITHUB_RUN_ID" "$api" "$phase" "$reason" "$cleanup" "$result" >"$summary"; then
      echo "could not write sanitized Z007 summary" >&2
      failed=1
    elif ! cat "$summary"; then
      echo "could not emit sanitized Z007 summary" >&2
      failed=1
    fi
    [[ "$result" == PASS ]] || exit 1
  else
    echo "run=$run_id artifacts=$root"
  fi
  (( original != 0 )) && exit "$original"
  (( failed )) && exit 1
  exit 0
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -m 700 "$avd_home" || exit 1
for port in "$adb_port" "$console_port" "$((console_port + 1))"; do
  if ! sockets="$(ss -H -ltn "sport = :$port")"; then
    echo "could not verify private ADB/emulator port availability" >&2
    exit 1
  fi
  if [[ -n "$sockets" ]]; then
    echo "private ADB/emulator port collision; refusing to attach" >&2
    exit 1
  fi
done
image="system-images;android-${api};google_apis;x86_64"
avd_created=1
if (( proof_mode )); then
  printf 'no\n' | timeout --foreground --signal=TERM --kill-after=5s "${Z007_AVDMANAGER_TIMEOUT_SECONDS:-90}s" \
    "$avdmanager" create avd -n "$avd" -k "$image" --force >"$root/avdmanager.log" 2>&1
else
  printf 'no\n' | "$avdmanager" create avd -n "$avd" -k "$image" --force >"$root/avdmanager.log" 2>&1
fi || {
  rc=$?
  if (( proof_mode )) && [[ "$rc" == 124 || "$rc" == 137 ]]; then
    printf 'FAIL timeout-avdmanager\n' >"$root/z007-proof-status"
  fi
  (( proof_mode )) || cat "$root/avdmanager.log" >&2
  exit "$rc"
}
  setsid "$adb" -P "$adb_port" nodaemon server >"$root/adb.log" 2>&1 &
adb_pid=$!
printf '%s\n' "$adb_pid" >"$root/adb.pgid"
disown "$adb_pid" 2>/dev/null || true
for _ in {1..50}; do
  process_running "$adb_pid" || { echo "private ADB server failed to start or port is already owned" >&2; exit 1; }
  timeout --foreground --signal=TERM --kill-after=2s "${ZELO_ADB_COMMAND_TIMEOUT_SECONDS:-20}s" \
    "$adb" -P "$adb_port" devices >/dev/null 2>&1 && break
  sleep .1
done
timeout --foreground --signal=TERM --kill-after=2s "${ZELO_ADB_COMMAND_TIMEOUT_SECONDS:-20}s" \
  "$adb" -P "$adb_port" devices >/dev/null 2>&1 || { echo "private ADB server not responding" >&2; exit 1; }
sleep .1
process_running "$adb_pid" && server_owns_port || {
  echo "private ADB ownership validation failed on port $adb_port" >&2
  exit 1
}
setsid "$emulator" -avd "$avd" -port "$console_port" -wipe-data -no-snapshot-load -no-snapshot-save -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect >"$root/emulator.log" 2>&1 &
emulator_pid=$!
printf '%s\n' "$emulator_pid" >"$root/emulator.pgid"
disown "$emulator_pid" 2>/dev/null || true
booted=0
boot_deadline=$((SECONDS + ${ZELO_AVD_BOOT_TIMEOUT_SECONDS:-360}))
while (( SECONDS < boot_deadline )); do
  process_running "$emulator_pid" || { echo "emulator exited during boot" >&2; exit 1; }
  if timeout --foreground --signal=TERM --kill-after=2s "${ZELO_ADB_COMMAND_TIMEOUT_SECONDS:-20}s" \
       "$adb" -P "$adb_port" devices | sed '1d;/^[[:space:]]*$/d' | grep -Fxq "$serial"$'\t'device &&
     timeout --foreground --signal=TERM --kill-after=2s "${ZELO_ADB_COMMAND_TIMEOUT_SECONDS:-20}s" \
       "$adb" -P "$adb_port" -s "$serial" shell getprop ro.kernel.qemu 2>/dev/null | grep -Fxq 1 &&
     timeout --foreground --signal=TERM --kill-after=2s "${ZELO_ADB_COMMAND_TIMEOUT_SECONDS:-20}s" \
       "$adb" -P "$adb_port" -s "$serial" shell getprop ro.boot.qemu.avd_name 2>/dev/null | grep -Fxq "$avd" &&
     timeout --foreground --signal=TERM --kill-after=2s "${ZELO_ADB_COMMAND_TIMEOUT_SECONDS:-20}s" \
       "$adb" -P "$adb_port" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | grep -q '^1'; then
    booted=1; break
  fi
  sleep 2
done
(( booted )) || {
  if (( proof_mode )); then
    printf 'FAIL timeout-emulator-boot\n' >"$root/z007-proof-status"
    echo "emulator boot timed out" >&2
  else echo "emulator boot timed out; see $root/emulator.log" >&2; fi
  exit 1
}
gradle="${ZELO_GRADLE:-./gradlew}"
if (( proof_mode )); then
  gradle_tasks=(:app:assembleDebug :app:assembleDebugAndroidTest)
else
  gradle_tasks=("$@" :app:connectedDebugAndroidTest)
fi
if (( proof_mode )); then
  setsid timeout --foreground --signal=TERM --kill-after=10s "${Z007_GRADLE_TIMEOUT_SECONDS:-600}s" \
    "$gradle" --no-daemon -Pkotlin.compiler.execution.strategy=in-process "${gradle_tasks[@]}" >"$root/gradle.log" 2>&1 &
else
  setsid "$gradle" --no-daemon -Pkotlin.compiler.execution.strategy=in-process "${gradle_tasks[@]}" >"$root/gradle.log" 2>&1 &
fi
gradle_pid=$!
printf '%s\n' "$gradle_pid" >"$root/gradle.pgid"
wait "$gradle_pid"; rc=$?
if (( proof_mode && rc != 0 )); then
  if [[ "$rc" == 124 || "$rc" == 137 ]]; then printf 'FAIL timeout-gradle-build\n' >"$root/z007-proof-status"
  else printf 'SKIP gradle-build-failed\n' >"$root/z007-proof-status"; fi
fi
# Retain its PGID: descendants can outlive the Gradle leader.
if (( proof_mode == 0 )); then cat "$root/gradle.log"; fi
test_results_dir="${ZELO_ANDROID_TEST_RESULTS_DIR:-$repo/app/build/outputs/androidTest-results}"
if (( proof_mode == 0 )) && [[ -d "$test_results_dir" ]]; then
  cp -a "$test_results_dir" "$root/" || {
    echo "could not preserve instrumented XML reports in $root" >&2
    (( rc != 0 )) || rc=1
  }
fi
if (( rc == 0 && proof_mode )); then
  setsid env ZELO_PROOF_RUN_ROOT="$root" ZELO_PROOF_AVD_NAME="$avd" \
    ZELO_PROOF_BUILD_DIR="${ZELO_PROOF_BUILD_DIR:-$repo/app/build/outputs/apk}" \
    GITHUB_SHA="$GITHUB_SHA" Z007_TASK_SHA="$Z007_TASK_SHA" GITHUB_RUN_ID="$GITHUB_RUN_ID" \
    bash "$repo/scripts/run-z007-proof-phases.sh" "$adb" "$adb_port" "$serial" "$root" "$api" >"$root/proof.log" 2>&1 &
  proof_pid=$!
  printf '%s\n' "$proof_pid" >"$root/proof.pgid"
  wait "$proof_pid"; proof_rc=$?
  (( proof_rc == 0 )) || { echo "Z007 proof phases failed (details suppressed)" >&2; rc=$proof_rc; }
fi
exit "$rc"
