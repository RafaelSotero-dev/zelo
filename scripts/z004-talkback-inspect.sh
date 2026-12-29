#!/usr/bin/env bash
# Manual TalkBack inspection on an owned, throwaway AVD. Never used by CI.
# PID, start-time, group, and socket checks reduce races but cannot eliminate OS-level TOCTOU.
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
declare -A seen_process_starts=()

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
proc_ppid() {
  python3 - "$1" <<'PY'
import pathlib, sys
try:
    rest = pathlib.Path(f"/proc/{sys.argv[1]}/stat").read_text()
    fields = rest[rest.rfind(")") + 2:].split()
    print(fields[1])
except (OSError, IndexError):
    raise SystemExit(1)
PY
}
remember_process() {
  local pid=$1 start
  start="$(proc_start "$pid")" || return 1
  if [[ -n "${seen_process_starts[$pid]:-}" ]]; then
    [[ "${seen_process_starts[$pid]}" == "$start" ]]
  else
    seen_process_starts[$pid]="$start"
  fi
}
descendant_of() {
  local pid=$1 ancestor=$2 cursor=$1 parent depth
  for ((depth = 0; depth < 64; depth++)); do
    [[ "$cursor" == "$ancestor" ]] && return 0
    parent="$(proc_ppid "$cursor" 2>/dev/null)" || return 1
    [[ "$parent" =~ ^[0-9]+$ && "$parent" -gt 1 && "$parent" != "$cursor" ]] || return 1
    cursor="$parent"
  done
  return 1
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
process_in_owned_emulator_tree() {
  local pid=$1 owner_pid=$2 pgid exe emulator_root
  group_is_owned_leader "$owner_pid" "$emulator_start" || return 1
  descendant_of "$pid" "$owner_pid" || return 1
  pgid="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')" || return 1
  [[ "$pgid" == "$owner_pid" ]] || return 1
  exe="$(realpath "/proc/$pid/exe" 2>/dev/null)" || return 1
  emulator_root="$(realpath "$sdk/emulator" 2>/dev/null)" || return 1
  [[ "$exe" == "$emulator_root"/* ]] || return 1
  remember_process "$pid"
}
port_only_owned_by_emulator_tree() {
  local port=$1 owner_pid=$2 pids pid
  pids="$(listener_pids "$port")" || return 1
  [[ -n "$pids" ]] || return 1
  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    process_in_owned_emulator_tree "$pid" "$owner_pid" || return 1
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
    has_arg "$emulator_pid" "-avd" && has_arg "$emulator_pid" "$avd" &&
    has_arg "$emulator_pid" "-port" && has_arg "$emulator_pid" "$console_port" &&
    port_only_owned_by_emulator_tree "$console_port" "$emulator_pid" &&
    port_only_owned_by_emulator_tree "$((console_port + 1))" "$emulator_pid"
}
adb_transport_connected() {
  local line recv send local_addr peer_addr details peer_port found=0
  adb_identity_valid && emulator_identity_valid || return 1
  while IFS= read -r line; do
    read -r recv send local_addr peer_addr details <<<"$line"
    [[ "$details" == *"pid=$adb_pid,"* ]] || continue
    peer_port="${peer_addr##*:}"
    [[ "$peer_port" == "$((console_port + 1))" ]] || continue
    case "$local_addr" in 127.0.0.1:*|\[::1\]:*) ;; *) continue ;; esac
    case "$peer_addr" in 127.0.0.1:*|\[::1\]:*) found=1 ;; esac
  done < <(ss -H -tnp state established 2>/dev/null)
  (( found == 1 ))
}
device_identity_valid() {
  adb_identity_valid && emulator_identity_valid && [[ "$serial" == "emulator-$console_port" ]] &&
    timeout --signal=TERM --kill-after=2s 15s "$adb" -P "$adb_port" -s "$serial" emu avd name 2>/dev/null |
      grep -Fxq "AVD name: $avd" &&
    adb_transport_connected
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
    if [[ "$label" == emulator ]]; then
      emulator_identity_valid || { echo "cleanup: emulator ownership revalidation failed; preserving group" >&2; return 1; }
    else
      adb_identity_valid || { echo "cleanup: ADB ownership revalidation failed; preserving group" >&2; return 1; }
    fi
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
      if [[ "$label" == emulator ]]; then
        emulator_identity_valid || { echo "cleanup: emulator ownership changed before KILL; preserving group" >&2; return 1; }
      else
        adb_identity_valid || { echo "cleanup: ADB ownership changed before KILL; preserving group" >&2; return 1; }
      fi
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
  local original=$? cleanup_rc=0 avd_removed=0 marker_removed=0
  trap - EXIT INT TERM HUP
  set +e
  stop_owned_group "$emulator_pid" "$emulator_start" emulator || cleanup_rc=1
  stop_owned_group "$adb_pid" "$adb_start" private-adb || cleanup_rc=1
  if owner_valid && [[ "$(realpath "$avd_home" 2>/dev/null)" == "$root/avd" ]] &&
     [[ -d "$avd_home" && ! -L "$avd_home" ]] && (( cleanup_rc == 0 )) &&
     group_absent "$emulator_pid" && group_absent "$adb_pid"; then
    if rm -rf -- "$avd_home" && [[ ! -e "$avd_home" && ! -L "$avd_home" ]] &&
       owner_valid && group_absent "$emulator_pid" && group_absent "$adb_pid"; then
      avd_removed=1
      if rm -f -- "$owner" && [[ ! -e "$owner" && ! -L "$owner" ]]; then
        marker_removed=1
      else
        echo "cleanup: AVD removed but ownership marker removal could not be confirmed" >&2
        cleanup_rc=1
      fi
    else
      echo "cleanup: AVD removal could not be confirmed; preserving ownership marker" >&2
      cleanup_rc=1
    fi
  else
    echo "cleanup: preserving private resources because ownership or process teardown was not proven" >&2
    cleanup_rc=1
  fi
  if (( avd_removed && marker_removed )); then
    echo "cleanup: owned AVD and marker removed; only sanitized evidence is retained"
  else
    echo "cleanup: private resources retained because safe removal was not proven"
  fi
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
printf 'no\n' | timeout --signal=TERM --kill-after=3s 60s "$avdmanager" create avd -n "$avd" -k "$image" --force >/dev/null 2>&1 || {
  echo "AVD creation failed; details intentionally not retained" >&2; exit 1;
}
config="$avd_home/$avd.avd/config.ini"
[[ -f "$config" && ! -L "$config" ]] &&
  grep -Eq "^AvdId[[:space:]]*=[[:space:]]*$avd$" "$config" || {
    echo "AVD config identity mismatch; refusing start" >&2; exit 1;
  }

setsid "$adb" -P "$adb_port" nodaemon server >/dev/null 2>&1 &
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

setsid "$emulator" -avd "$avd" -port "$console_port" -no-snapshot-load -no-snapshot-save -no-boot-anim -gpu swiftshader_indirect >/dev/null 2>&1 &
emulator_pid=$!
emulator_start="$(proc_start "$emulator_pid")" || { echo "cannot identify owned emulator process" >&2; exit 1; }
listener_deadline=$((SECONDS + 30))
until emulator_identity_valid; do
  group_is_owned_leader "$emulator_pid" "$emulator_start" &&
    has_arg "$emulator_pid" "-avd" && has_arg "$emulator_pid" "$avd" &&
    has_arg "$emulator_pid" "-port" && has_arg "$emulator_pid" "$console_port" || {
      echo "emulator launcher PID/AVD identity mismatch" >&2; exit 1;
    }
  for port in "$console_port" "$((console_port + 1))"; do
    if [[ -n "$(listener_pids "$port")" ]] &&
       ! port_only_owned_by_emulator_tree "$port" "$emulator_pid"; then
      echo "late console/transport port collision; refusing guest commands" >&2
      exit 1
    fi
  done
  (( SECONDS < listener_deadline )) || { echo "owned emulator listeners did not appear in time" >&2; exit 1; }
  sleep .1
done
booted=0
boot_deadline=$((SECONDS + 180))
transport_deadline=0
while (( SECONDS < boot_deadline )); do
  adb_identity_valid && emulator_identity_valid || {
    echo "ADB/emulator identity changed during boot" >&2; exit 1;
  }
  if adb_identity_valid && emulator_identity_valid &&
     private_adb_readonly devices | grep -Fxq "$serial"$'\t'device; then
    adb_identity_valid && emulator_identity_valid || {
      echo "ADB/emulator identity changed before boot probe" >&2; exit 1;
    }
    if private_adb_readonly -s "$serial" emu avd name 2>/dev/null | grep -Fxq "AVD name: $avd"; then
      if adb_transport_connected; then
        adb_identity_valid && emulator_identity_valid && adb_transport_connected || {
          echo "ADB transport ownership changed before guest boot probe" >&2; exit 1;
        }
        if private_adb_readonly -s "$serial" shell getprop sys.boot_completed 2>/dev/null | grep -Fxq 1; then
          booted=1; break
        fi
      else
        (( transport_deadline != 0 )) || transport_deadline=$((SECONDS + 15))
        (( SECONDS < transport_deadline )) || {
          echo "ADB private transport did not bind to the owned console+1 port" >&2; exit 1;
        }
      fi
    fi
  fi
  sleep 2
done
(( booted )) || { echo "owned AVD boot timed out; diagnostics were not retained" >&2; exit 1; }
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
private_adb install -r app/build/outputs/apk/debug/app-debug.apk >/dev/null 2>&1 || {
  echo "Zelo APK install failed; command output intentionally not retained" >&2; exit 1;
}
private_adb shell am start -a android.settings.ACCESSIBILITY_SETTINGS >/dev/null 2>&1 || exit 1
echo "Guest-owned AVD is visible. Enable only the existing service $service_component in Android Accessibility settings."
echo "This harness installs the built Zelo APK only; it does not install TalkBack or any other guest package."
echo "Then return to the Zelo app and manually check focus/scroll/disabled Emergency. Do not place calls."
echo "After listening, choose heard, not-heard, or unable. Timeout: ${inspection_timeout} seconds."
answer=""
IFS= read -r -t "$inspection_timeout" -p "Audio [heard/not-heard/unable]: " answer || true
case "$answer" in heard|not-heard|unable) ;; *) answer=unable ;; esac
device_identity_valid || { echo "guest identity proof failed before evidence capture" >&2; exit 1; }
accessibility_summary="$(private_adb shell dumpsys accessibility 2>/dev/null |
  grep -E 'Bound services|mBoundServices' |
  grep -Fq "$talkback_package" && printf 'bound\n' || true)"
[[ "$accessibility_summary" == bound ]] || {
  echo "BLOCKED: TalkBack not confirmed bound; no guest dump retained" >&2; exit 1;
}
[[ "$answer" == heard ]] || {
  echo "BLOCKED: service bound, but audible feedback was not confirmed; no operator response retained" >&2
  exit 1
}
printf 'TalkBack bound and operator audio confirmation received; no guest content or operator text retained.\n' >"$root/result.txt"
echo "TalkBack binding and operator audio confirmation recorded without guest content or free-form response; this is not automated speech proof."
