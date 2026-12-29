#!/usr/bin/env bash
# Disposable, privately-ADB-backed Device Owner proof. Never targets default ADB.
set -Eeuo pipefail
[[ ( $# == 1 || $# == 2 ) && ( "$1" == 31 || "$1" == 35 ) ]] || {
  echo "usage: $0 <31|35> [google_apis|aosp]" >&2; exit 2;
}
api=$1
variant="${2:-google_apis}"
if [[ "$variant" == aosp && "$api" == 35 ]]; then
  image_variant=default
elif [[ "$variant" == google_apis ]]; then
  image_variant=google_apis
else
  echo "unsupported image variant/API: $variant/$api" >&2; exit 2
fi
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
java="${JAVA_HOME:-}"
[[ -n "$sdk" && -n "$java" ]] || { echo "isolated ANDROID_SDK_ROOT and JAVA_HOME required" >&2; exit 2; }
adb="${Z003_ADB_BIN:-$sdk/platform-tools/adb}"
emulator="${Z003_EMULATOR_BIN:-$sdk/emulator/emulator}"
avdmanager="${Z003_AVDMANAGER_BIN:-$sdk/cmdline-tools/12.0/bin/avdmanager}"
[[ -x "$adb" && -x "$emulator" && -x "$avdmanager" ]] || { echo "pinned SDK tools missing" >&2; exit 2; }
command -v setsid >/dev/null && command -v ss >/dev/null && command -v timeout >/dev/null || {
  echo "setsid/ss/timeout required" >&2; exit 2;
}

run_id="z003-proof-api${api}-${variant}-$(date +%s)-$$-${RANDOM}"
root="${Z003_RUN_ROOT:-${TMPDIR:-/tmp}/$run_id}"
[[ ! -e "$root" ]] || { echo "refusing existing root $root" >&2; exit 1; }
umask 077; mkdir -m 700 "$root"
printf '%s\n' "$run_id" >"$root/OWNER"
avd_home="$root/avd"; avd="$run_id"
adb_port=$((50371 + ( $$ % 1000 ) * 2))
console_port=$((5554 + ( $$ % 64 ) * 2)); serial="emulator-$console_port"
export ANDROID_AVD_HOME="$avd_home" ANDROID_ADB_SERVER_PORT="$adb_port"
export ADB_SERVER_SOCKET="tcp:127.0.0.1:$adb_port" ANDROID_SERIAL="$serial"
adb_serial() { timeout --signal=TERM --kill-after=5s 45s "$adb" -P "$adb_port" -s "$serial" "$@"; }
adb_pid="" emulator_pid="" avd_made=0 cleanup_once=0
running() {
  local pid=$1 state
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null || return 1
  state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ')"
  [[ -n "$state" && "$state" != Z* ]]
}
stop_group() {
  local pgid=$1 label=$2
  [[ -n "$pgid" ]] || return 0
  if kill -0 -- "-$pgid" 2>/dev/null; then
    kill -TERM -- "-$pgid" 2>/dev/null || true
    for _ in {1..40}; do kill -0 -- "-$pgid" 2>/dev/null || break; sleep .1; done
    if kill -0 -- "-$pgid" 2>/dev/null; then
      kill -KILL -- "-$pgid" 2>/dev/null || echo "cleanup failed killing $label group $pgid" >&2
    fi
  fi
}
cleanup() {
  local original=$? failed=0
  (( cleanup_once )) && return
  cleanup_once=1; trap - EXIT; trap '' INT TERM
  stop_group "$emulator_pid" emulator
  stop_group "$adb_pid" adb
  if (( avd_made )); then
    if [[ -f "$root/OWNER" && "$(cat "$root/OWNER")" == "$run_id" && "$avd_home" == "$root/avd" ]]; then
      rm -rf -- "$avd_home" || failed=1
    else echo "cleanup refused unowned AVD path $avd_home" >&2; failed=1
    fi
  fi
  # Emulator boot logs may echo the host's public ADB key and user label.
  if [[ -f "$root/emulator.log" ]]; then
    sed -i -e '/Sending adb public key /c\INFO         | [redacted host ADB public key line]' \
      -e '/androidboot.qemu.adb.pubkey=/c\INFO         | [redacted host ADB boot property]' \
      "$root/emulator.log" || failed=1
  fi
  echo "run=$run_id artifacts=$root"
  (( original != 0 )) && exit "$original"
  (( failed )) && exit 1
  exit 0
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

export PATH="$java/bin:$PATH"
timeout --signal=TERM --kill-after=10s 300s ./gradlew --no-daemon \
  -Pkotlin.compiler.execution.strategy=in-process :app:assembleDebug >"$root/build.log" 2>&1
cp app/build/outputs/apk/debug/app-debug.apk "$root/app-debug.apk"
mkdir -m 700 "$avd_home"
avd_made=1
printf 'no\n' | timeout --signal=TERM --kill-after=5s 90s "$avdmanager" create avd \
  -n "$avd" -k "system-images;android-${api};${image_variant};x86_64" --force >"$root/avdmanager.log" 2>&1

# Fail closed if either private port is already occupied.
if ss -H -ltn "sport = :$adb_port" | grep -q . || ss -H -ltn "sport = :$console_port" | grep -q .; then
  echo "private ADB/emulator port collision; refusing to attach" >&2; exit 1
fi
setsid "$adb" -P "$adb_port" nodaemon server >"$root/adb.log" 2>&1 &
adb_pid=$!; disown "$adb_pid" 2>/dev/null || true
for _ in {1..50}; do
  running "$adb_pid" || { echo "private ADB failed to start" >&2; exit 1; }
  ss -H -ltnp "sport = :$adb_port" 2>/dev/null | grep -F "pid=$adb_pid," >/dev/null && break
  sleep .1
done
ss -H -ltnp "sport = :$adb_port" 2>/dev/null | grep -F "pid=$adb_pid," >/dev/null || {
  echo "ADB port ownership not proven" >&2; exit 1;
}
setsid "$emulator" -avd "$avd" -port "$console_port" -wipe-data -no-snapshot-load \
  -no-snapshot-save -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect >"$root/emulator.log" 2>&1 &
emulator_pid=$!; disown "$emulator_pid" 2>/dev/null || true
booted=0
for _ in {1..180}; do
  running "$emulator_pid" || { echo "owned emulator exited during boot" >&2; exit 1; }
  if adb_serial shell getprop sys.boot_completed 2>/dev/null | grep -q '^1'; then booted=1; break; fi
  sleep 2
done
(( booted )) || { echo "boot timeout" >&2; exit 1; }

# Identity gate before any dpm invocation: exact serial is sole private-server device,
# process is this script's child, qemu properties identify emulator, AVD name matches.
devices="$(timeout --signal=TERM --kill-after=5s 15s "$adb" -P "$adb_port" devices | sed '1d;/^[[:space:]]*$/d')"
[[ "$devices" == "$serial"$'\t'device ]] || { echo "unexpected private ADB devices: $devices" >&2; exit 1; }
args="$(tr '\0' ' ' <"/proc/$emulator_pid/cmdline")"
[[ "$args" == *"-avd $avd "* && "$args" == *"-port $console_port "* ]] || {
  echo "emulator process identity mismatch; refusing dpm" >&2; exit 1;
}
qemu="$(adb_serial shell getprop ro.kernel.qemu | tr -d '\r')"
[[ "$qemu" == 1 ]] || { echo "qemu identity not confirmed; refusing dpm" >&2; exit 1; }
avd_prop="$(adb_serial shell getprop ro.boot.qemu.avd_name | tr -d '\r')"
[[ "$avd_prop" == "$avd" ]] || { echo "AVD property mismatch '$avd_prop'; refusing dpm" >&2; exit 1; }
printf 'api=%s serial=%s avd=%s process=%s qemu=%s\n' "$api" "$serial" "$avd" "$emulator_pid" "$qemu" | tee "$root/identity.txt"

package_state="$(adb_serial shell dumpsys device_policy)"
if grep -Eiq 'Device Owner:|Device Owner.*org\.zelo|mDeviceOwner' <<<"$package_state"; then
  echo "fresh AVD unexpectedly has device owner; refusing dpm" >&2; exit 1
fi
account_entries="$(adb_serial shell dumpsys account | grep -c 'Account {name=' || true)"
cmd_accounts="$(adb_serial shell cmd account list 2>/dev/null || true)"
cmd_account_entries="$(grep -c 'Account {name=' <<<"$cmd_accounts" || true)"
setup_complete="$(adb_serial shell settings get secure user_setup_complete | tr -d '\r')"
device_provisioned="$(adb_serial shell settings get global device_provisioned | tr -d '\r')"
printf 'dumpsys_account_entries=%s cmd_account_entries=%s user_setup_complete=%s device_provisioned=%s\n' \
  "$account_entries" "$cmd_account_entries" "$setup_complete" "$device_provisioned" | tee "$root/account-check.txt"
adb_serial install -t "$root/app-debug.apk" >"$root/install.log"
timeout --signal=TERM --kill-after=5s 45s "$adb" -P "$adb_port" -s "$serial" \
  shell dpm set-device-owner org.zelo/.Z003ProofAdminReceiver >"$root/provision.log" 2>&1
owner_state="$(adb_serial shell dumpsys device_policy)"
grep -Fq 'org.zelo/.Z003ProofAdminReceiver' <<<"$owner_state" || {
  echo "Device Owner diagnostic did not confirm exact receiver" >&2; exit 1;
}
echo "PASS provisioned Device Owner (no policies)" | tee "$root/result.txt"
# Debug app is android:testOnly; only that disposable AVD may accept this test removal.
timeout --signal=TERM --kill-after=5s 45s "$adb" -P "$adb_port" -s "$serial" \
  shell dpm remove-active-admin org.zelo/.Z003ProofAdminReceiver >"$root/removal.log" 2>&1
owner_after="$(adb_serial shell dumpsys device_policy)"
if grep -Fq 'org.zelo/.Z003ProofAdminReceiver' <<<"$owner_after"; then
  echo "receiver still listed as owner after supported test-only removal" >&2; exit 1
fi
echo "PASS test-only owner removal; not a production deprovisioning claim" | tee -a "$root/result.txt"
adb_serial shell am force-stop org.zelo
adb_serial shell monkey -p org.zelo 1 >"$root/recovery-launch.log" 2>&1
adb_serial shell dumpsys activity activities >"$root/recovery-activity.log"
grep -Fq 'org.zelo/.MainActivity' "$root/recovery-activity.log" || {
  echo "MainActivity did not return after owner removal" >&2; exit 1;
}
echo "PASS Activity launch after test-only owner removal" | tee -a "$root/result.txt"
