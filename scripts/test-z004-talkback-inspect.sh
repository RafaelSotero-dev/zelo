#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/z004-talkback-test.XXXXXX")"
external_pid=""
cleanup_test() {
  [[ -z "$external_pid" ]] || { kill "$external_pid" 2>/dev/null || true; wait "$external_pid" 2>/dev/null || true; }
  while IFS= read -r pidfile; do
    pid="$(cat "$pidfile" 2>/dev/null || true)"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
    [[ "$exe" == "$tmp/mock-sdk/"* ]] || continue
    pgid="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')"
    [[ "$pgid" == "$pid" ]] || continue
    tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -Fq "$tmp/" || continue
    kill -TERM -- "-$pid" 2>/dev/null || true
  done < <(find "$tmp" -type f \( -name adb.pid -o -name emulator.pid \) 2>/dev/null)
  [[ "${Z004_KEEP_TEST:-0}" == 1 ]] || rm -rf -- "$tmp"
}
trap cleanup_test EXIT
mkdir -p "$tmp/mock-sdk/platform-tools" "$tmp/mock-sdk/emulator" "$tmp/mock-sdk/cmdline-tools/12.0/bin" "$tmp/bin"

cat >"$tmp/fake-device.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int has(int argc, char **argv, const char *value) {
  for (int i = 1; i < argc; ++i) if (!strcmp(argv[i], value)) return 1;
  return 0;
}
static const char *arg_after(int argc, char **argv, const char *key) {
  for (int i = 1; i + 1 < argc; ++i) if (!strcmp(argv[i], key)) return argv[i + 1];
  return "";
}
static void write_pid(const char *name) {
  char path[4096]; snprintf(path, sizeof(path), "%s/%s.pid", getenv("Z004_TALKBACK_ROOT"), name);
  FILE *f = fopen(path, "w"); if (f) { fprintf(f, "%ld\n", (long)getpid()); fclose(f); }
}
int main(int argc, char **argv) {
  const char *root = getenv("Z004_TALKBACK_ROOT");
  char trace[4096]; snprintf(trace, sizeof(trace), "%s/fake-adb.calls", root ? root : "/tmp");
  FILE *trace_file = fopen(trace, "a");
  if (trace_file) { for (int i = 0; i < argc; ++i) fprintf(trace_file, "%s%s", i ? " " : "", argv[i]); fputc('\n', trace_file); fclose(trace_file); }
  if (has(argc, argv, "nodaemon") && has(argc, argv, "server")) {
    write_pid("adb");
    for (;;) pause();
  }
  if (has(argc, argv, "-avd")) {
    write_pid("emulator");
    for (;;) pause();
  }
  FILE *f;
  if (has(argc, argv, "devices")) {
    printf("List of devices attached\nemulator-%s\tdevice\n", getenv("Z004_CONSOLE_PORT"));
  } else if (has(argc, argv, "avd") && has(argc, argv, "name")) {
    printf("AVD name: %s\n", getenv("Z004_AVD_NAME"));
  } else if (has(argc, argv, "getprop") && has(argc, argv, "sys.boot_completed")) {
    puts("1");
  } else if (has(argc, argv, "list") && has(argc, argv, "packages")) {
    puts("package:com.google.android.marvin.talkback");
  } else if (has(argc, argv, "query-services")) {
    puts("com.google.android.marvin.talkback/com.google.android.marvin.talkback.TalkBackService");
  } else if (has(argc, argv, "dumpsys") && has(argc, argv, "accessibility")) {
    puts("Bound services: com.google.android.marvin.talkback/com.google.android.marvin.talkback.TalkBackService");
  } else if (has(argc, argv, "am") && has(argc, argv, "start")) {
    char path[4096]; snprintf(path, sizeof(path), "%s/settings-launched", root);
    f = fopen(path, "w"); if (f) fclose(f);
    puts("Starting Settings");
  } else if (has(argc, argv, "uiautomator")) {
    puts("UI hierchary dumped to: /sdcard/z004-window.xml");
  } else if (has(argc, argv, "pull")) {
    const char *dst = argv[argc - 1]; f = fopen(dst, "w");
    if (f) { fputs("<hierarchy/>", f); fclose(f); }
  } else if (has(argc, argv, "screencap")) {
    const unsigned char png[] = {137,80,78,71,13,10,26,10};
    fwrite(png, 1, sizeof(png), stdout);
  } else if (has(argc, argv, "install")) {
    puts("Success");
  }
  return 0;
}
C
cc "$tmp/fake-device.c" -o "$tmp/mock-sdk/platform-tools/fake-adb"
cp "$tmp/mock-sdk/platform-tools/fake-adb" "$tmp/mock-sdk/platform-tools/adb"
cp "$tmp/mock-sdk/platform-tools/fake-adb" "$tmp/mock-sdk/emulator/emulator"
cat >"$tmp/mock-sdk/cmdline-tools/12.0/bin/avdmanager" <<'AVD'
#!/usr/bin/env bash
set -eu
[[ "${1:-} ${2:-}" == "create avd" ]] || exit 2
while [[ $# -gt 0 && "$1" != -n ]]; do shift; done
[[ "$1" == -n && -n "$2" ]]
mkdir -p "$ANDROID_AVD_HOME/$2.avd"
printf 'AvdId = %s\n' "$2" >"$ANDROID_AVD_HOME/$2.avd/config.ini"
if [[ "${MOCK_CORRUPT_OWNER:-0}" == 1 ]]; then printf 'tampered\n' >"$Z004_TALKBACK_ROOT/OWNER"; fi
AVD
cat >"$tmp/bin/ss" <<'SS'
#!/usr/bin/env bash
set -eu
if [[ "$*" == *"established"* ]]; then
  [[ -f "$Z004_TALKBACK_ROOT/adb.pid" && -f "$Z004_TALKBACK_ROOT/emulator.pid" ]] || exit 0
  adb_pid="$(cat "$Z004_TALKBACK_ROOT/adb.pid")"
  peer="$((Z004_CONSOLE_PORT + 1))"
  [[ "${MOCK_SPOOF_TRANSPORT:-0}" == 0 ]] || peer="$((peer + 2))"
  printf '0 0 127.0.0.1:5037 127.0.0.1:%s users:(("adb",pid=%s,fd=4))\n' "$peer" "$adb_pid"
  exit 0
fi
port="${*: -1}"; port="${port##*:}"
if [[ "${MOCK_COLLISION:-0}" == 1 ]]; then
  printf 'LISTEN 0 4 127.0.0.1:%s 0.0.0.0:* users:(("third-party",pid=777777,fd=1))\n' "$port"
  exit 0
fi
if [[ -f "$Z004_TALKBACK_ROOT/adb.pid" && "$port" == "${ANDROID_ADB_SERVER_PORT:-}" ]]; then
  pid="$(cat "$Z004_TALKBACK_ROOT/adb.pid")"
  [[ "${MOCK_SPOOF_ADB_PORT:-0}" == 0 ]] || pid=777777
  printf 'LISTEN 0 4 127.0.0.1:%s 0.0.0.0:* users:(("adb",pid=%s,fd=1))\n' "$port" "$pid"
fi
if [[ -f "$Z004_TALKBACK_ROOT/emulator.pid" && ( "$port" == "${Z004_CONSOLE_PORT:-}" || "$port" == "$(( ${Z004_CONSOLE_PORT:-0} + 1 ))" ) ]]; then
  pid="$(cat "$Z004_TALKBACK_ROOT/emulator.pid")"
  [[ "${MOCK_SPOOF_EMULATOR_PORT:-0}" == 0 ]] || pid=777777
  if [[ "${MOCK_LATE_CONSOLE_COLLISION:-0}" == 1 && "$port" == "$((Z004_CONSOLE_PORT + 1))" ]]; then pid=777778; fi
  printf 'LISTEN 0 4 127.0.0.1:%s 0.0.0.0:* users:(("emulator",pid=%s,fd=1))\n' "$port" "$pid"
fi
SS
chmod +x "$tmp/bin/ss" "$tmp/mock-sdk/cmdline-tools/12.0/bin/avdmanager"
cat >"$tmp/bin/python3" <<'PYWRAP'
#!/usr/bin/python3
import os, pathlib, subprocess, sys
real = "/usr/bin/python3"
source = sys.stdin.read() if len(sys.argv) > 1 and sys.argv[1] == "-" else ""
pid = sys.argv[2] if len(sys.argv) > 2 else ""
if os.environ.get("MOCK_PID_STARTTIME_FLIP") == "1" and "print(rest[19])" in source and pid.isdigit():
    marker = pathlib.Path(os.environ["Z004_TALKBACK_ROOT"]) / "starttime-seen"
    if marker.exists():
        try:
            rest = pathlib.Path(f"/proc/{pid}/stat").read_text()
            value = int(rest[rest.rfind(")") + 2:].split()[19])
            print(value + 1)
            raise SystemExit(0)
        except (OSError, IndexError, ValueError):
            pass
    marker.write_text(pid)
if len(sys.argv) > 1 and sys.argv[1] == "-":
    result = subprocess.run([real, *sys.argv[1:]], input=source, text=True)
    raise SystemExit(result.returncode)
os.execv(real, [real, *sys.argv[1:]])
PYWRAP
chmod +x "$tmp/bin/python3"

base_env=(
  "ANDROID_SDK_ROOT=$tmp/mock-sdk"
  "ANDROID_CMDLINE_TOOLS=12.0"
  "DISPLAY=:mock-display"
  "Z004_TALKBACK_AUDIO_CONFIRMED=YES"
  "PATH=$tmp/bin:$PATH"
)
check_no_process_leak() {
  local pidfile=$1 pid state
  [[ -f "$pidfile" ]] || return 0
  pid="$(cat "$pidfile")"
  state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ' || true)"
  [[ -z "$state" || "$state" == Z* ]] || { echo "owned test process remains: $pid"; return 1; }
}
cleanup_mock_process() {
  local pidfile=$1 pid exe
  [[ -f "$pidfile" ]] || return 0
  pid="$(cat "$pidfile")"
  exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
  [[ "$exe" == "$tmp/mock-sdk/"* ]] || return 0
  tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -Fq "$tmp/" || return 0
  kill -TERM -- "-$pid" 2>/dev/null || true
  for _ in {1..30}; do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep .1
  done
  exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
  pgid="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')"
  if [[ "$exe" == "$tmp/mock-sdk/"* && "$pgid" == "$pid" ]] &&
     tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -Fq "$tmp/"; then
    kill -KILL -- "-$pid" 2>/dev/null || true
  fi
}

# Existing target collision: must fail before invoking tools or modifying the directory.
collision="$tmp/collision"
mkdir -m 700 "$collision"; printf 'third-party\n' >"$collision/OWNER"
set +e
env "${base_env[@]}" Z004_TALKBACK_ROOT="$collision" "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/collision.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && "$(cat "$collision/OWNER")" == third-party ]]

# Missing explicit host-audio confirmation must fail before creating an AVD.
set +e
env "${base_env[@]}" Z004_TALKBACK_AUDIO_CONFIRMED=NO Z004_TALKBACK_ROOT="$tmp/no-audio" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/no-audio.out" 2>&1
rc=$?
set -e
[[ "$rc" == 2 && ! -e "$tmp/no-audio" ]]

# Port collisions must be rejected before any guest command; third-party pid remains untouched.
set +e
env "${base_env[@]}" MOCK_COLLISION=1 Z004_TALKBACK_ROOT="$tmp/ports" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/ports.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && ! -e "$tmp/ports/avdmanager.log" ]]

# A private listener that resolves to a foreign PID fails closed; no guest commands are sent.
set +e
env "${base_env[@]}" MOCK_SPOOF_ADB_PORT=1 Z004_TALKBACK_ROOT="$tmp/spoof" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/spoof.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && ! -e "$tmp/spoof/settings-launched" ]]
[[ -f "$tmp/spoof/adb.pid" ]]
cleanup_mock_process "$tmp/spoof/adb.pid"

# A foreign PID on the emulator console port must stop inspection before devices are queried.
set +e
env "${base_env[@]}" MOCK_SPOOF_EMULATOR_PORT=1 Z004_TALKBACK_ROOT="$tmp/console-spoof" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/console-spoof.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && -f "$tmp/console-spoof/adb.pid" && -f "$tmp/console-spoof/emulator.pid" ]]
! grep -q ' devices$' "$tmp/console-spoof/fake-adb.calls"
failure_token="$(cat "$tmp/console-spoof/OWNER")"
grep -Fq 'preserving private resources' "$tmp/console-spoof.out"
! grep -Fq "$failure_token" "$tmp/console-spoof.out"
[[ -d "$tmp/console-spoof/avd" && -f "$tmp/console-spoof/OWNER" ]]
check_no_process_leak "$tmp/console-spoof/adb.pid"
cleanup_mock_process "$tmp/console-spoof/emulator.pid"

# A collision appearing only after process startup is detected, not treated as the selected transport.
set +e
env "${base_env[@]}" MOCK_LATE_CONSOLE_COLLISION=1 Z004_TALKBACK_ROOT="$tmp/late-collision" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/late-collision.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && -f "$tmp/late-collision/emulator.pid" ]]
! grep -q ' devices$' "$tmp/late-collision/fake-adb.calls"
cleanup_mock_process "$tmp/late-collision/emulator.pid"
cleanup_mock_process "$tmp/late-collision/adb.pid"

# ADB transport connected to any port but console+1 is rejected before guest commands.
set +e
env "${base_env[@]}" MOCK_SPOOF_TRANSPORT=1 Z004_TALKBACK_ROOT="$tmp/transport-spoof" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/transport-spoof.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && ! -e "$tmp/transport-spoof/settings-launched" ]]
cleanup_mock_process "$tmp/transport-spoof/adb.pid"
cleanup_mock_process "$tmp/transport-spoof/emulator.pid"

# Owner marker mutation must not cause cleanup to delete the unverified AVD tree.
set +e
env "${base_env[@]}" MOCK_CORRUPT_OWNER=1 Z004_TALKBACK_ROOT="$tmp/owner" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/owner.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && -d "$tmp/owner/avd" && "$(cat "$tmp/owner/OWNER")" == tampered ]]
[[ "$(stat -c '%a' "$tmp/owner")" == 700 ]]
cleanup_mock_process "$tmp/owner/adb.pid"

# A changed /proc start time after the initial PID capture is rejected before any guest command.
set +e
env "${base_env[@]}" MOCK_PID_STARTTIME_FLIP=1 Z004_TALKBACK_ROOT="$tmp/starttime" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/starttime.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && -f "$tmp/starttime/adb.pid" && ! -e "$tmp/starttime/settings-launched" ]]
cleanup_mock_process "$tmp/starttime/adb.pid"
cleanup_mock_process "$tmp/starttime/emulator.pid"

# Arbitrary operator text is never echoed or persisted; only the fixed vocabulary is accepted.
runroot="$tmp/sanitize"
input_fifo="$tmp/input-sanitize"
mkfifo "$input_fifo"
exec {input_fd}<>"$input_fifo"
setsid env "${base_env[@]}" Z004_INSPECT_TIMEOUT_SEC=2 Z004_TALKBACK_ROOT="$runroot" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 <&"$input_fd" >"$tmp/sanitize.out" 2>&1 &
script_pid=$!
for _ in {1..300}; do [[ -e "$runroot/settings-launched" ]] && break; sleep .05; done
[[ -e "$runroot/settings-launched" ]]
printf 'private-user-text\n' >&"$input_fd"
set +e; wait "$script_pid"; rc=$?; set -e
exec {input_fd}>&-
[[ "$rc" != 0 ]]
! grep -Fq 'private-user-text' "$tmp/sanitize.out"
[[ ! -e "$runroot/operator-audio-note.txt" && ! -e "$runroot/accessibility-dumpsys.txt" ]]
[[ ! -e "$runroot/OWNER" && ! -e "$runroot/avd" ]]
cleanup_mock_process "$runroot/adb.pid"
cleanup_mock_process "$runroot/emulator.pid"

# Successful heard path removes token and AVD, retains only sanitized result, and is idempotently refused.
runroot="$tmp/success"
input_fifo="$tmp/input-success"
mkfifo "$input_fifo"
exec {input_fd}<>"$input_fifo"
setsid env "${base_env[@]}" Z004_INSPECT_TIMEOUT_SEC=2 Z004_TALKBACK_ROOT="$runroot" \
  "$repo/scripts/z004-talkback-inspect.sh" 35 <&"$input_fd" >"$tmp/success.out" 2>&1 &
script_pid=$!
for _ in {1..300}; do [[ -e "$runroot/settings-launched" ]] && break; sleep .05; done
[[ -e "$runroot/settings-launched" && -f "$runroot/OWNER" ]]
success_token="$(cat "$runroot/OWNER")"
printf 'heard\n' >&"$input_fd"
set +e; wait "$script_pid"; rc=$?; set -e
exec {input_fd}>&-
[[ "$rc" == 0 && ! -e "$runroot/OWNER" && ! -e "$runroot/avd" ]]
[[ "$(find "$runroot" -maxdepth 1 -type f -printf '%f\\n')" == result.txt ]]
[[ "$(cat "$runroot/result.txt")" == 'TalkBack bound and operator audio confirmation received; no guest content or operator text retained.' ]]
! grep -Fq "$success_token" "$tmp/success.out"
set +e
env "${base_env[@]}" Z004_TALKBACK_ROOT="$runroot" "$repo/scripts/z004-talkback-inspect.sh" 35 >"$tmp/idempotent.out" 2>&1
rc=$?
set -e
[[ "$rc" != 0 && "$(cat "$runroot/result.txt")" == 'TalkBack bound and operator audio confirmation received; no guest content or operator text retained.' ]]
! grep -Fq "$success_token" "$tmp/idempotent.out"

# INT/TERM during the bounded manual phase stops only owned groups and preserves an external process.
sleep 300 & external_pid=$!
for signal in HUP INT TERM; do
  runroot="$tmp/signal-$signal"
  input_fifo="$tmp/input-$signal"
  mkfifo "$input_fifo"
  exec {input_fd}<>"$input_fifo"
  setsid python3 -c 'import os,signal,sys; signal.signal(signal.SIGINT, signal.SIG_DFL); signal.signal(signal.SIGTERM, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])' env \
    "${base_env[@]}" Z004_TALKBACK_ROOT="$runroot" "$repo/scripts/z004-talkback-inspect.sh" 35 \
    <&"$input_fd" >"$tmp/$signal.out" 2>&1 &
  script_pid=$!
  for _ in {1..300}; do [[ -e "$runroot/settings-launched" ]] && break; sleep .05; done
  [[ -e "$runroot/settings-launched" ]] || {
    echo "$signal case never reached controlled prompt"
    cat "$tmp/$signal.out" >&2
    for log in "$runroot"/*.log; do [[ -f "$log" ]] && { echo "--- $log" >&2; cat "$log" >&2; }; done
    find "$runroot" -maxdepth 3 -type f -print >&2 2>/dev/null || true
    kill "$script_pid" 2>/dev/null || true
    exit 1
  }
  kill "-$signal" "$script_pid"
  set +e; wait "$script_pid"; rc=$?; set -e
  exec {input_fd}>&-
  case "$signal:$rc" in INT:130|TERM:143|HUP:129) ;; *) exit 1 ;; esac
  check_no_process_leak "$runroot/adb.pid"
  check_no_process_leak "$runroot/emulator.pid"
  kill -0 "$external_pid"
  [[ ! -d "$runroot/avd" && ! -e "$runroot/OWNER" ]]
done
if find "$tmp" -type f \( -name '*.log' -o -name '*dumpsys*' -o -name 'screen.png' -o -name 'window.xml' -o -name 'operator-audio-note.txt' \) |
   grep -q .; then
  echo "unexpected verbose/private evidence artifact retained" >&2
  exit 1
fi
echo "PASS: ownership/spoofing, start-time mismatch, fail-closed preservation, marker cleanup, heard/idempotent success, sanitization, HUP/INT/TERM, and external-process preservation"
