#!/usr/bin/env bash
# Manual TalkBack inspection on an owned, throwaway AVD. Never used by CI.
set -uo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo" || exit 2
api="${1:-35}"
[[ "$api" == 31 || "$api" == 35 ]] || { echo "usage: $0 <31|35>" >&2; exit 2; }
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[[ -n "$sdk" ]] || { echo "ANDROID_SDK_ROOT/ANDROID_HOME required" >&2; exit 2; }
[[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] || { echo "BLOCKED: run from an approved graphical desktop" >&2; exit 2; }
[[ "${Z004_TALKBACK_AUDIO_CONFIRMED:-}" == YES ]] || {
  echo "BLOCKED: confirm audible desktop output with Z004_TALKBACK_AUDIO_CONFIRMED=YES" >&2
  exit 2
}
cmdline="${ANDROID_CMDLINE_TOOLS:-12.0}"
adb="$sdk/platform-tools/adb"
emulator="$sdk/emulator/emulator"
avdmanager="$sdk/cmdline-tools/$cmdline/bin/avdmanager"
[[ -x "$adb" && -x "$emulator" && -x "$avdmanager" ]] || { echo "pinned Android tools missing" >&2; exit 2; }
for tool in setsid ss python3 realpath timeout; do command -v "$tool" >/dev/null || { echo "required tool missing: $tool" >&2; exit 2; }; done

run_id="zelo-talkback-${api}-$(date +%s)-$$-${RANDOM}"
inspection_timeout="${Z004_INSPECT_TIMEOUT_SEC:-240}"
[[ "$inspection_timeout" =~ ^[0-9]+$ ]] && (( inspection_timeout >= 1 && inspection_timeout <= 300 )) || {
  echo "inspection timeout must be 1..300 seconds" >&2; exit 2;
}
root="${Z004_TALKBACK_ROOT:-/tmp/opencode/$run_id}"
if [[ -e "$root" || -L "$root" ]]; then echo "refusing existing run path: $root" >&2; exit 1; fi
umask 077
mkdir -m 700 -p "$(dirname "$root")" || exit 1
mkdir -m 700 "$root" || exit 1
root="$(realpath "$root")"
owner="$root/OWNER"
token="$run_id-$RANDOM-$RANDOM"
printf '%s\n' "$token" >"$owner" || exit 1
avd_home="$root/avd"
avd="zelo-talkback-${api}-$$-${RANDOM}"
mkdir -m 700 "$avd_home" || exit 1
export ANDROID_AVD_HOME="$avd_home" Z004_TALKBACK_ROOT="$root" Z004_AVD_NAME="$avd"

adb_pid="" adb_start="" emulator_pid="" emulator_start=""
adb_port="" console_port="" serial="" avd_created=0 cleanup_failed=0

proc_start() {
  python3 - "$1" <<'PY'
import pathlib, sys
try:
    text = pathlib.Path(f"/proc/{sys.argv[1]}/stat").read_text()
    rest = text[text.rfind(")") + 2:].split()
    print(rest[19])
except (OSError, IndexError):
    raise SystemExit(1)
PY
}
same_process() {
  local pid=$1 expected=$2
  [[ -n "$pid" && -n "$expected" && -r "/proc/$pid/stat" ]] || return 1
  [[ "$(proc_start "$pid" 2>/dev/null)" == "$expected" ]]
}
group_is_owned_leader() {
  local pid=$1 start=$2 pgid
  same_process "$pid" "$start" || return 1
  pgid="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')" || return 1
  [[ "$pgid" == "$pid" ]]
}
has_arg() {
  local pid=$1 arg=$2
  tr '\0' '\n' <"/proc/$pid/cmdline" 2>/dev/null | grep -Fxq -- "$arg"
}
listener_pids() {
  ss -H -ltnp "sport = :$1" 2>/dev/null |
    grep -oE 'pid=[0-9]+' | sed 's/^pid=//' | sort -nu
}
port_only_owned_by() {
  local port=$1 owner_pid=$2 pids
  pids="$(listener_pids "$port")" || return 1
  [[ -n "$pids" && "$pids" == "$owner_pid" ]]
}
port_only_owned_by_group() {
  local port=$1 owner_pid=$2 pids pid pgid
  pids="$(listener_pids "$port")" || return 1
  [[ -n "$pids" ]] || return 1
  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    pgid="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')" || return 1
    [[ "$pgid" == "$owner_pid" ]] || return 1
  done <<<"$pids"
}
owner_valid() {
  [[ -f "$owner" && ! -L "$owner" && "$(cat "$owner" 2>/dev/null)" == "$token" &&
     "$avd_home" == "$root/avd" && ! -L "$avd_home" ]]
}
adb_identity_valid() {
  owner_valid && group_is_owned_leader "$adb_pid" "$adb_start" &&
    [[ "$(realpath "/proc/$adb_pid/exe" 2>/dev/null)" == "$(realpath "$adb")" ]] &&
    port_only_owned_by "$adb_port" "$adb_pid"
}
emulator_identity_valid() {
  owner_valid && group_is_owned_leader "$emulator_pid" "$emulator_start" &&
    [[ "$(realpath "/proc/$emulator_pid/exe" 2>/dev/null)" == "$(realpath "$emulator")" ]] &&
    has_arg "$emulator_pid" "-avd" && has_arg "$emulator_pid" "$avd" &&
    has_arg "$emulator_pid" "-port" && has_arg "$emulator_pid" "$console_port" &&
    port_only_owned_by_group "$console_port" "$emulator_pid"
}
device_identity_valid() {
  adb_identity_valid && emulator_identity_valid && [[ "$serial" == "emulator-$console_port" ]] &&
    timeout --signal=TERM --kill-after=2s 15s "$adb" -P "$adb_port" -s "$serial" emu avd name 2>/dev/null |
      grep -Fxq "AVD name: $avd"
}
private_adb() {
  device_identity_valid || { echo "identity proof failed; refusing guest command" >&2; return 97; }
  timeout --signal=TERM --kill-after=2s 15s "$adb" -P "$adb_port" -s "$serial" "$@"
}
private_adb_readonly() {
  adb_identity_valid && emulator_identity_valid ||
    { echo "identity proof failed; refusing boot probe" >&2; return 97; }
  timeout --signal=TERM --kill-after=2s 15s "$adb" -P "$adb_port" "$@"
}
stop_owned_group() {
  local pid=$1 start=$2 label=$3
  [[ -n "$pid" && -n "$start" ]] || return 0
  if group_is_owned_leader "$pid" "$start"; then
    kill -TERM -- "-$pid" 2>/dev/null || return 1
    for _ in {1..40}; do
      kill -0 -- "-$pid" 2>/dev/null || break
      sleep .1
    done
    if kill -0 -- "-$pid" 2>/dev/null; then
      group_is_owned_leader "$pid" "$start" || {
        echo "cleanup: identity changed; preserving uncertain $label group=$pid" >&2
        return 1
      }
      kill -KILL -- "-$pid" 2>/dev/null || return 1
    fi
    return 0
  fi
  if kill -0 -- "-$pid" 2>/dev/null; then
    echo "cleanup: cannot prove $label group ownership; preserving it" >&2
    return 1
  fi
  return 0
}
group_has_live_members() {
  local pgid=$1 stat rest state found=0
  [[ -n "$pgid" ]] || return 1
  for stat in /proc/[0-9]*/stat; do
    [[ -r "$stat" ]] || continue
    rest="$(cat "$stat" 2>/dev/null)" || continue
    rest="${rest##*) }"
    state="${rest%% *}"
    rest="${rest#* }" # ppid
    rest="${rest#* }" # pgrp
    [[ "$rest" == "$pgid "* ]] || continue
    [[ "$state" == Z ]] || return 0
    found=1
  done
  return 1
}
group_absent() {
  local pid=$1
  [[ -z "$pid" ]] && return 0
  ! group_has_live_members "$pid"
}
cleanup() {
  local original=$? cleanup_rc=0
  trap - EXIT INT TERM HUP
  set +e
  stop_owned_group "$emulator_pid" "$emulator_start" emulator || cleanup_rc=1
  stop_owned_group "$adb_pid" "$adb_start" private-adb || cleanup_rc=1
  if owner_valid && (( cleanup_rc == 0 )) &&
     group_absent "$emulator_pid" && group_absent "$adb_pid"; then
    rm -rf -- "$avd_home" || cleanup_rc=1
  else
    echo "cleanup: preserving run artifacts/AVD because ownership or process teardown was not proven: $root" >&2
    cleanup_rc=1
  fi
  echo "run=$run_id artifacts=$root"
  if (( original != 0 )); then exit "$original"; fi
  exit "$cleanup_rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# Choose only currently unused ports. Post-bind PID ownership is still mandatory.
port_free() { [[ -z "$(listener_pids "$1")" ]]; }
for candidate in $(seq 50371 2 51369 | shuf); do
  if port_free "$candidate"; then adb_port=$candidate; break; fi
done
for candidate in $(seq 5554 2 5680 | shuf); do
  if port_free "$candidate" && port_free "$((candidate + 1))"; then console_port=$candidate; break; fi
done
[[ -n "$adb_port" && -n "$console_port" ]] || { echo "no verified free ADB/emulator port pair" >&2; exit 1; }
serial="emulator-$console_port"
export ANDROID_ADB_SERVER_PORT="$adb_port" Z004_CONSOLE_PORT="$console_port"

image="system-images;android-${api};google_apis;x86_64"
avd_created=1
printf 'no\n' | timeout --signal=TERM --kill-after=3s 60s "$avdmanager" create avd -n "$avd" -k "$image" --force >"$root/avdmanager.log" 2>&1 || {
  cat "$root/avdmanager.log" >&2; exit 1;
}
config="$avd_home/$avd.avd/config.ini"
[[ -f "$config" && ! -L "$config" ]] &&
  grep -Eq "^AvdId[[:space:]]*=[[:space:]]*$avd$" "$config" || {
    echo "AVD config identity mismatch; refusing start" >&2; exit 1;
  }

setsid "$adb" -P "$adb_port" nodaemon server >"$root/adb.log" 2>&1 &
adb_pid=$!
adb_start="$(proc_start "$adb_pid")" || { echo "cannot identify private ADB process" >&2; exit 1; }
group_is_owned_leader "$adb_pid" "$adb_start" &&
  [[ "$(realpath "/proc/$adb_pid/exe" 2>/dev/null)" == "$(realpath "$adb")" ]] || {
    echo "private ADB process identity mismatch" >&2; exit 1;
  }
for _ in {1..80}; do
  group_is_owned_leader "$adb_pid" "$adb_start" || { echo "private ADB exited or changed identity" >&2; exit 1; }
  if port_only_owned_by "$adb_port" "$adb_pid"; then break; fi
  sleep .1
done
port_only_owned_by "$adb_port" "$adb_pid" || { echo "private ADB port ownership mismatch" >&2; exit 1; }

setsid "$emulator" -avd "$avd" -port "$console_port" -no-snapshot-load -no-snapshot-save -no-boot-anim -gpu swiftshader_indirect >"$root/emulator.log" 2>&1 &
emulator_pid=$!
emulator_start="$(proc_start "$emulator_pid")" || { echo "cannot identify owned emulator process" >&2; exit 1; }
emulator_identity_valid || { echo "emulator PID/AVD/port identity mismatch" >&2; exit 1; }
booted=0
boot_deadline=$((SECONDS + 180))
while (( SECONDS < boot_deadline )); do
  adb_identity_valid && emulator_identity_valid || {
    echo "ADB/emulator identity changed during boot" >&2; exit 1;
  }
  if adb_identity_valid && emulator_identity_valid &&
     private_adb_readonly devices | grep -Fxq "$serial"$'\t'device; then
    adb_identity_valid && emulator_identity_valid || {
      echo "ADB/emulator identity changed before boot probe" >&2; exit 1;
    }
    if private_adb_readonly -s "$serial" emu avd name 2>/dev/null | grep -Fxq "AVD name: $avd" &&
       adb_identity_valid && emulator_identity_valid &&
       private_adb_readonly -s "$serial" shell getprop sys.boot_completed 2>/dev/null | grep -Fxq 1; then
      booted=1; break
    fi
  fi
  sleep 2
done
(( booted )) || { echo "owned AVD boot timed out; see $root/emulator.log" >&2; exit 1; }
device_identity_valid || { echo "guest identity proof failed" >&2; exit 1; }

# Only an already-present guest TalkBack service is acceptable; no package install/download.
packages="$(private_adb shell pm list packages)" || exit 1
talkback_package="$(printf '%s\n' "$packages" | sed -nE 's/^package:([^ ]*[Tt]alk[Bb]ack[^ ]*)$/\1/p' | head -n1)"
[[ -n "$talkback_package" ]] || { echo "BLOCKED: guest has no installed TalkBack package" >&2; exit 1; }
service_list="$(private_adb shell cmd package query-services --brief -a android.accessibilityservice.AccessibilityService -p "$talkback_package" 2>&1)" || {
  echo "BLOCKED: cannot identify installed TalkBack accessibility service" >&2; exit 1;
}
service_component="$(printf '%s\n' "$service_list" | grep -F "$talkback_package/" | head -n1 | tr -d '\r')"
[[ -n "$service_component" ]] || { echo "BLOCKED: installed TalkBack service component unresolved" >&2; exit 1; }
[[ -s app/build/outputs/apk/debug/app-debug.apk ]] || { echo "build debug APK first" >&2; exit 1; }
private_adb install -r app/build/outputs/apk/debug/app-debug.apk >"$root/install.log" 2>&1 || {
  cat "$root/install.log" >&2; exit 1;
}
private_adb shell am start -a android.settings.ACCESSIBILITY_SETTINGS >"$root/settings-launch.log" 2>&1 || exit 1
echo "Guest-owned AVD is visible. Enable only the existing service $service_component in Android Accessibility settings."
echo "Then return to the Zelo app and manually check focus/scroll/disabled Emergency. Do not place calls."
echo "After listening, type heard, not-heard, or unable. Timeout: ${inspection_timeout} seconds."
answer=""
IFS= read -r -t "$inspection_timeout" -p "TalkBack audio observation: " answer || true
printf '%s\n' "$answer" >"$root/operator-audio-note.txt"
device_identity_valid || { echo "guest identity proof failed before evidence capture" >&2; exit 1; }
private_adb shell dumpsys accessibility >"$root/accessibility-dumpsys.txt" 2>&1 || exit 1
grep -Fq "$talkback_package" "$root/accessibility-dumpsys.txt" || {
  echo "BLOCKED: TalkBack not shown bound in accessibility service dump" >&2; exit 1;
}
grep -E 'Bound services|mBoundServices' "$root/accessibility-dumpsys.txt" |
  grep -Fq "$talkback_package" || {
    echo "BLOCKED: dump does not confirm TalkBack in the bound-services list" >&2; exit 1;
  }
private_adb exec-out screencap -p >"$root/screen.png" || exit 1
private_adb shell uiautomator dump /sdcard/z004-window.xml >"$root/uiautomator.log" 2>&1 || exit 1
private_adb pull /sdcard/z004-window.xml "$root/window.xml" >>"$root/uiautomator.log" 2>&1 || exit 1
[[ "$answer" == heard ]] || {
  echo "BLOCKED: service bound, but operator did not confirm audible feedback ($answer); artifacts=$root" >&2
  exit 1
}
echo "Captured guest service dump, screenshot, and UI hierarchy. Operator reports audio was heard; this is manual evidence, not automated speech proof."
