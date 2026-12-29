#!/usr/bin/env bash
# Fully mocked safety tests; never invokes an installed Android SDK or real ADB.
set -Eeuo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
runner="$repo/scripts/run-admin-process-restart-test.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/z007-harness-mock.XXXXXX")"
external_pid=""
trap 'rc=$?; [[ -z "$external_pid" ]] || { kill "$external_pid" 2>/dev/null || true; wait "$external_pid" 2>/dev/null || true; }; if (( rc != 0 )) || [[ "${KEEP_MOCK_TMP:-0}" == 1 ]]; then echo "mock artifacts=$tmp" >&2; else rm -rf "$tmp"; fi' EXIT
mkdir -p "$tmp/sdk/platform-tools" "$tmp/sdk/emulator" "$tmp/sdk/cmdline-tools/12.0/bin" "$tmp/mock"
export MOCK_ROOT="$tmp" MOCK_MODE=ok

cat >"$tmp/sdk/cmdline-tools/12.0/bin/avdmanager" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *"create avd"* ]] || exit 2
exit 0
MOCK
cat >"$tmp/sdk/emulator/emulator" <<'MOCK'
#!/usr/bin/env bash
avd=""
console=""
while (($#)); do
  case "$1" in
    -avd) avd=$2; shift 2 ;;
    -port) console=$2; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$avd" && -n "$console" ]] || exit 8
printf '%s\n' "$console" >"$MOCK_ROOT/console"
exec -a "emulator -avd $avd -port $console" sleep 300
MOCK
cat >"$tmp/mock/gradlew" <<'MOCK'
#!/usr/bin/env bash
if [[ "${MOCK_MODE:-ok}" == gradle-fails ]]; then
  exit 23
fi
if [[ "${MOCK_MODE:-ok}" == gradle-leader-exits ]]; then
  sleep 300 &
  echo "$!" >"$MOCK_ROOT/gradle-descendant.pid"
fi
exit 0
MOCK
cat >"$tmp/sdk/platform-tools/adb" <<'MOCK'
#!/usr/bin/env bash
[[ "${1:-}" == -P ]] || exit 90
port=$2; shift 2
printf '%s\n' "$*" >>"$MOCK_ROOT/adb.commands"
if [[ "${1:-}" == nodaemon && "${2:-}" == server ]]; then
  if [[ "${MOCK_MODE:-ok}" == leader-exits ]]; then
    sleep 300 &
    echo "$!" >"$MOCK_ROOT/adb-descendant.pid"
    exit 0
  fi
  trap 'exit 0' TERM
  while :; do sleep 1; done
fi
if [[ "${1:-}" == devices ]]; then
  console="$(cat "$MOCK_ROOT/console" 2>/dev/null || true)"
  printf 'List of devices attached\n'
  [[ -z "$console" ]] || printf 'emulator-%s\tdevice\n' "$console"
  exit
fi
[[ "${1:-}" == -s ]] || exit 91
serial=$2; shift 2
[[ "$serial" =~ ^emulator-[0-9]+$ ]] || exit 92
if [[ "${1:-}" == shell ]]; then
 shift
 case "${1:-}" in
   getprop)
     case "${2:-}" in
       sys.boot_completed) echo 1 ;;
       ro.kernel.qemu) [[ "${MOCK_MODE:-ok}" == bad-qemu ]] && echo 0 || echo 1 ;;
       ro.boot.qemu.avd_name) [[ "${MOCK_MODE:-ok}" == bad-avd ]] && echo wrong || echo "$(basename "$(dirname "$ANDROID_AVD_HOME")")" ;;
       *) exit 0 ;;
     esac ;;
   pm) echo 'package:/data/app/mock/base.apk' ;;
    am)
      if [[ "${2:-}" == instrument ]]; then
        echo "MOCK_INSTRUMENT_SELECTOR: $*"
         if [[ "${MOCK_MODE:-ok}" == block-instrument ]]; then
           touch "$MOCK_ROOT/instrument-entered"
           sleep 300
         fi
         if [[ "${MOCK_MODE:-ok}" == delayed-instrument && "$*" == *verifyProcessRestartRetainsAttemptsAndKeystoreButNotSession* ]]; then
           sleep 16
         fi
        echo 'OK (1 test)'; echo 'INSTRUMENTATION_CODE: -1'
     fi ;;
   pidof) exit 1 ;;
   reboot) exit 0 ;;
 esac
fi
exit 0
MOCK
for file in "$tmp/sdk/platform-tools/adb" "$tmp/sdk/emulator/emulator" "$tmp/sdk/cmdline-tools/12.0/bin/avdmanager" "$tmp/mock/gradlew"; do chmod +x "$file"; done

export PATH="$tmp/mock:$PATH" ANDROID_SDK_ROOT="$tmp/sdk" ANDROID_CMDLINE_TOOLS=12.0
export ZELO_ADMIN_TEST_ROOT="$tmp/runs"
export Z007_GRADLE_WRAPPER="$tmp/mock/gradlew"
printf 'mock unrelated listener is immutable\n' >"$tmp/third-party.resource"
third_party_checksum="$(sha256sum "$tmp/third-party.resource")"
setsid sleep 300 &
external_pid=$!
disown "$external_pid" 2>/dev/null || true

# Launch mocked ADB/emulator with an observable process group and allow test script to see ADB PID.
# The wrapper discovers the private server PID using a mock ss implementation.
cat >"$tmp/mock/ss" <<'MOCK'
#!/usr/bin/env bash
echo "mock-ss args=[$*] mode=$MOCK_MODE port=$ANDROID_ADB_SERVER_PORT" >&2
if [[ "${MOCK_MODE:-ok}" == collision && "$*" != *-p* ]]; then
  port="${*: -1}"
  port="${port##*:}"
  echo "LISTEN 0 4 127.0.0.1:${port} 0.0.0.0:*"
  exit
fi
if [[ "$*" == *ltnp* ]]; then
  pidfile="$(find "$MOCK_ROOT/runs" -name adb.server.pid | sort | tail -1)"
  pid="$(cat "$pidfile" 2>/dev/null || true)"
  state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ' || true)"
  [[ -n "$pid" && -n "$state" && "$state" != Z* ]] &&
    echo "LISTEN 0 4 127.0.0.1:${ANDROID_ADB_SERVER_PORT} 0.0.0.0:* users:((\"adb\",pid=${pid},fd=3))"
fi
MOCK
chmod +x "$tmp/mock/ss"

# One instrument phase takes 16 seconds: it fails the old 15-second timeout but
# stays far below the real lockout's 30+5-second duration.
MOCK_MODE=delayed-instrument
export MOCK_MODE
if ! timeout --signal=TERM --kill-after=5s 40s "$runner" 31 >"$tmp/positive.log" 2>&1; then
  cat "$tmp/positive.log" "$tmp/debug" >&2
  exit 1
fi
grep -q 'stageSessionAndPersistentLockoutBeforeHarnessKillsProcess' "$tmp/positive.log"
grep -q 'verifyProcessRestartRetainsAttemptsAndKeystoreButNotSession' "$tmp/positive.log"
grep -Eq 'MOCK_INSTRUMENT_SELECTOR: am instrument .* -e notClass  -e class org.zelo.admin.AdminProcessRestartTest#stageSessionAndPersistentLockoutBeforeHarnessKillsProcess' "$tmp/positive.log"
grep -Eq 'MOCK_INSTRUMENT_SELECTOR: am instrument .* -e notClass  -e class org.zelo.admin.AdminProcessRestartTest#verifyProcessRestartRetainsAttemptsAndKeystoreButNotSession' "$tmp/positive.log"
grep -q 'stopped owned emulator' "$tmp/positive.log"

# Refuse both port collision and guest identity mismatch before any destructive command.
MOCK_MODE=collision
export MOCK_MODE
commands_before="$(wc -l <"$tmp/adb.commands" 2>/dev/null || echo 0)"
if timeout --signal=TERM --kill-after=5s 20s "$runner" 31 >"$tmp/collision.log" 2>&1; then echo "collision was accepted" >&2; exit 1; fi
grep -q 'port collision' "$tmp/collision.log"
commands_after="$(wc -l <"$tmp/adb.commands" 2>/dev/null || echo 0)"
[[ "$commands_before" == "$commands_after" ]] || { echo "collision path touched ADB" >&2; exit 1; }
[[ "$(sha256sum "$tmp/third-party.resource")" == "$third_party_checksum" ]] || {
  echo "collision path changed unrelated resource" >&2; exit 1;
}
MOCK_MODE=bad-qemu
export MOCK_MODE
commands_before="$commands_after"
if timeout --signal=TERM --kill-after=5s 20s "$runner" 31 >"$tmp/identity.log" 2>&1; then echo "identity mismatch was accepted" >&2; exit 1; fi
grep -q 'QEMU identity' "$tmp/identity.log"
commands_after="$(wc -l <"$tmp/adb.commands" 2>/dev/null || echo 0)"
if (( commands_after > commands_before )) &&
   tail -n "+$((commands_before + 1))" "$tmp/adb.commands" | grep -Eq 'am force-stop|reboot'; then
  echo "identity-negative path reached a destructive command" >&2; exit 1
fi
MOCK_MODE=bad-avd
export MOCK_MODE
commands_before="$commands_after"
if timeout --signal=TERM --kill-after=5s 20s "$runner" 31 >"$tmp/bad-avd.log" 2>&1; then
  echo "invalid AVD identity was accepted" >&2; exit 1
fi
grep -q 'guest AVD name mismatch' "$tmp/bad-avd.log"
commands_after="$(wc -l <"$tmp/adb.commands" 2>/dev/null || echo 0)"
if (( commands_after > commands_before )) &&
   tail -n "+$((commands_before + 1))" "$tmp/adb.commands" | grep -Eq 'am force-stop|reboot'; then
  echo "invalid AVD path reached a destructive command" >&2; exit 1
fi

# A failing Gradle child must preserve its exit code and still tear down its session.
MOCK_MODE=gradle-fails
export MOCK_MODE
set +e
timeout --signal=TERM --kill-after=5s 30s "$runner" 31 >"$tmp/gradle-failure.log" 2>&1
gradle_rc=$?
set -e
[[ "$gradle_rc" == 23 ]] || { cat "$tmp/gradle-failure.log" >&2; echo "Gradle failure code lost: $gradle_rc" >&2; exit 1; }
grep -q 'stopped owned Gradle group' "$tmp/gradle-failure.log"
kill -0 "$external_pid" 2>/dev/null || { echo "Gradle failure cleanup signaled unrelated process" >&2; exit 1; }

# Fake Gradle exits after spawning a same-session descendant. The runner's supervisor
# remains the process-group owner until cleanup; unrelated process remains alive.
MOCK_MODE=gradle-leader-exits
export MOCK_MODE
if ! timeout --signal=TERM --kill-after=5s 30s "$runner" 31 >"$tmp/gradle-leader-exit.log" 2>&1; then
  cat "$tmp/gradle-leader-exit.log" >&2
  exit 1
fi
gradle_descendant="$(cat "$tmp/gradle-descendant.pid")"
state="$(ps -o stat= -p "$gradle_descendant" 2>/dev/null | tr -d ' ' || true)"
[[ -z "$state" || "$state" == Z* ]] || { echo "Gradle descendant survived cleanup" >&2; exit 1; }
kill -0 "$external_pid" 2>/dev/null || { echo "unrelated process was signaled" >&2; exit 1; }
[[ "$(sha256sum "$tmp/third-party.resource")" == "$third_party_checksum" ]] || {
  echo "Gradle teardown changed unrelated resource" >&2; exit 1;
}

# The server leader exits while its process-group descendant stays alive. Teardown
# must use the recorded PGID, not leader liveness, and reap that owned descendant.
MOCK_MODE=leader-exits
export MOCK_MODE
if timeout --signal=TERM --kill-after=5s 20s "$runner" 31 >"$tmp/leader-exit.log" 2>&1; then
  echo "leader-exit setup unexpectedly passed" >&2; exit 1
fi
grep -q 'ADB port ownership not proven' "$tmp/leader-exit.log"
descendant="$(cat "$tmp/adb-descendant.pid")"
for _ in {1..50}; do
  state="$(ps -o stat= -p "$descendant" 2>/dev/null | tr -d ' ' || true)"
  [[ -z "$state" || "$state" == Z* ]] && break
  sleep .05
done
state="$(ps -o stat= -p "$descendant" 2>/dev/null | tr -d ' ' || true)"
[[ -z "$state" || "$state" == Z* ]] || { echo "descendant survived leader-exit cleanup" >&2; exit 1; }

# Signal only the harness process group; verify its private ADB/emulator children are reaped.
MOCK_MODE=block-instrument
export MOCK_MODE
setsid "$runner" 31 >"$tmp/signal.log" 2>&1 &
runner_pid=$!
for _ in {1..100}; do
  [[ -f "$tmp/instrument-entered" ]] && break
  kill -0 "$runner_pid" 2>/dev/null || break
  sleep .05
done
[[ -f "$tmp/instrument-entered" ]] || { cat "$tmp/signal.log" >&2; echo "signal scenario did not reach instrumentation" >&2; exit 1; }
latest_run="$(find "$tmp/runs" -mindepth 1 -maxdepth 1 -type d | sort | tail -1)"
adb_pid="$(cat "$latest_run/adb.pid")"
emulator_pid="$(cat "$latest_run/emulator.pid")"
kill -TERM "$runner_pid"
if wait "$runner_pid"; then echo "signal scenario unexpectedly succeeded" >&2; exit 1; fi
for pid in "$adb_pid" "$emulator_pid"; do
  [[ -n "$pid" ]] || { echo "missing private process record" >&2; exit 1; }
  for _ in {1..50}; do
    state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ' || true)"
    [[ -z "$state" || "$state" == Z* ]] && break
    sleep .05
  done
  state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ' || true)"
  [[ -z "$state" || "$state" == Z* ]] || { echo "owned child survived cleanup: $pid" >&2; exit 1; }
done
echo 'PASS mocked launch/selectors, collision+identity refusal, leader-exit descendant cleanup, signal cleanup'
