#!/usr/bin/env bash
# Called only by run-android-tests.sh after it created and booted its fresh AVD.
set -Eeuo pipefail
[[ $# == 5 ]] || { echo "internal Z007 phase helper usage error" >&2; exit 2; }
adb=$1 adb_port=$2 serial=$3 root=$4 api=$5
phase_root="$root/z007-phases"
mkdir -m 700 "$phase_root"
status_file="$root/z007-proof-status"
printf 'FAIL in-progress\n' >"$status_file"
trap 'rm -f "$phase_root/.instrumentation.tmp"' EXIT

adb_call() {
  local seconds=$1
  shift
  timeout --foreground --signal=TERM --kill-after=5s "${seconds}s" "$adb" "$@"
}
operation_failed() {
  local rc=$1 operation=$2
  if [[ "$rc" == 124 || "$rc" == 137 ]]; then
    printf 'FAIL timeout-%s\n' "$operation" >"$status_file"
  else
    printf 'FAIL %s\n' "$operation" >"$status_file"
  fi
}
assert_single_device() {
  local devices rc
  if devices="$(adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" devices | sed '1d;/^[[:space:]]*$/d')"; then
    :
  else
    rc=$?; operation_failed "$rc" adb-devices; return 1
  fi
  [[ "$devices" == "$serial"$'\t'device ]] || {
    echo "Z007 preflight failed: private ADB must expose only this job AVD" >&2
    operation_failed 1 device-identity
    return 1
  }
}
assert_avd_identity() {
  local qemu name rc
  assert_single_device
  if qemu="$(adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" shell getprop ro.kernel.qemu | tr -d '\r')"; then
    :
  else
    rc=$?; operation_failed "$rc" avd-identity; return 1
  fi
  if name="$(adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" shell getprop ro.boot.qemu.avd_name | tr -d '\r')"; then
    :
  else
    rc=$?; operation_failed "$rc" avd-identity; return 1
  fi
  [[ "$qemu" == 1 && "$name" == "${ZELO_PROOF_AVD_NAME:-}" && -n "$name" ]] || {
    echo "Z007 preflight failed: guest AVD identity mismatch" >&2
    operation_failed 1 avd-identity; return 1
  }
}
run_phase() {
  local method=$1 output="$phase_root/.instrumentation.tmp" selector="org.zelo.admin.AdminProcessRestartTest#$1"
  printf 'FAIL phase-%s\n' "$method" >"$status_file"
  assert_avd_identity
  if adb_call "${Z007_INSTRUMENTATION_TIMEOUT_SECONDS:-90}" -P "$adb_port" -s "$serial" shell am instrument -w \
      -e z007_reboot_harness confirmed -e notClass '' -e class "$selector" \
      org.zelo.test/androidx.test.runner.AndroidJUnitRunner >"$output" 2>&1; then
    :
  else
    rc=$?
    if [[ "$rc" == 124 || "$rc" == 137 ]]; then
      operation_failed "$rc" instrumentation
      echo "Z007 instrumentation timed out: $method" >&2
    else
      echo "Z007 phase failed: $method (instrumentation output suppressed)" >&2
    fi
    return 1
  fi
  if ! z007_instrumentation_passes "$output" org.zelo.admin.AdminProcessRestartTest "$method"; then
    echo "Z007 phase did not report exactly one executed and successful test: $method" >&2
    return 1
  fi
  rm -f "$output" || { printf 'FAIL evidence-temp-cleanup\n' >"$status_file"; return 1; }
}
source "$(dirname "$0")/z007-instrumentation-result.sh"

build_dir="${ZELO_PROOF_BUILD_DIR:-$PWD/app/build/outputs/apk}"
app_apk="$build_dir/debug/app-debug.apk"
test_apk="$build_dir/androidTest/debug/app-debug-androidTest.apk"
[[ -s "$app_apk" && -s "$test_apk" ]] || {
  echo "Z007 proof APKs missing" >&2; printf 'FAIL apk-missing\n' >"$status_file"; exit 1;
}
assert_avd_identity
adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" install -t "$app_apk" >/dev/null 2>&1 || { rc=$?; printf 'FAIL %s\n' "$([[ "$rc" == 124 || "$rc" == 137 ]] && echo timeout-app-install || echo app-install)" >"$status_file"; echo "Z007 app install failed" >&2; exit 1; }
assert_avd_identity
adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" install -t "$test_apk" >/dev/null 2>&1 || { rc=$?; printf 'FAIL %s\n' "$([[ "$rc" == 124 || "$rc" == 137 ]] && echo timeout-test-install || echo test-install)" >"$status_file"; echo "Z007 test install failed" >&2; exit 1; }
run_phase stageSessionAndPersistentLockoutBeforeHarnessKillsProcess

# Kill only the two known Zelo packages on the explicit private job serial.
assert_avd_identity
adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" shell am force-stop org.zelo >/dev/null 2>&1 || { rc=$?; printf 'FAIL %s\n' "$([[ "$rc" == 124 || "$rc" == 137 ]] && echo timeout-force-stop || echo force-stop)" >"$status_file"; echo "Z007 force-stop failed: org.zelo" >&2; exit 1; }
assert_avd_identity
adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" shell am force-stop org.zelo.test >/dev/null 2>&1 || { rc=$?; printf 'FAIL %s\n' "$([[ "$rc" == 124 || "$rc" == 137 ]] && echo timeout-force-stop || echo force-stop)" >"$status_file"; echo "Z007 force-stop failed: org.zelo.test" >&2; exit 1; }
for package in org.zelo org.zelo.test; do
  assert_avd_identity
  pid_rc=0
  pids="$(adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" shell pidof "$package" 2>&1 | tr -d '\r')" || pid_rc=$?
  if [[ -n "$pids" ]]; then
    echo "Z007 process-death check failed for $package" >&2
    printf 'FAIL process-remains\n' >"$status_file"; exit 1
  fi
  if [[ "$pid_rc" != 0 && "$pid_rc" != 1 ]]; then
    echo "Z007 pidof command failed for $package" >&2
    printf 'FAIL %s\n' "$([[ "$pid_rc" == 124 || "$pid_rc" == 137 ]] && echo timeout-pidof || echo pidof-error)" >"$status_file"; exit 1
  fi
  assert_avd_identity || { printf 'FAIL pidof-transport\n' >"$status_file"; exit 1; }
done
run_phase verifyForceStoppedProcessRestartRetainsAttemptsButNotSession

# The test verifies BOOT_COUNT advanced, and checks persisted lockout + Keystore.
assert_avd_identity
adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" reboot >/dev/null 2>&1 || {
  rc=$?
  if [[ "$rc" == 124 || "$rc" == 137 ]]; then
    operation_failed "$rc" reboot
    echo "Z007 reboot command timed out" >&2
    exit 1
  fi
  echo "Z007 reboot command returned an error; only post-reboot BOOT_COUNT proof may pass" >&2
}
booted=0
boot_deadline=$((SECONDS + ${Z007_BOOT_TIMEOUT_SECONDS:-360}))
while (( SECONDS < boot_deadline )); do
  if assert_avd_identity &&
     adb_call "${Z007_ADB_TIMEOUT_SECONDS:-20}" -P "$adb_port" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | grep -q '^1'; then
    booted=1
    break
  fi
  sleep "${Z007_BOOT_WAIT_SECONDS:-2}"
done
(( booted )) || { echo "Z007 guest reboot timed out" >&2; printf 'FAIL reboot-timeout\n' >"$status_file"; exit 1; }
run_phase verifyRebootRetainsAttemptsAndKeystoreButNotSession
printf 'PASS complete\n' >"$status_file"
