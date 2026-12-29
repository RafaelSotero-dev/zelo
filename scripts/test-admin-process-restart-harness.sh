#!/usr/bin/env bash
# Fully mocked safety tests; never invokes an installed Android SDK or real ADB.
set -Eeuo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${Z007_MOCK_SANDBOXED:-0}" != 1 ]]; then
  bwrap="$(command -v bwrap || true)"
  [[ -n "$bwrap" && -x "$bwrap" && -c /dev/kvm ]] || {
    echo "bwrap plus KVM device node required for isolated mock suite" >&2; exit 1;
  }
  outer="$HOME/.cache/zelo-z002/z007-mock-sandbox-$(date +%s)-$$-${RANDOM}"
  mkdir -m 700 -p "$outer/home" "$outer/gradle-home"
  host_netns="$(readlink /proc/self/ns/net)"
  host_pidns="$(readlink /proc/self/ns/pid)"
  cat >"$outer/host-listener.py" <<'PY'
import socket, sys, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(1)
open(sys.argv[1], "w").write(str(s.getsockname()[1]))
while True:
    time.sleep(1)
PY
  python3 "$outer/host-listener.py" "$outer/listener.port" >"$outer/listener.log" 2>&1 &
  listener_pid=$!
  cleanup_outer() {
    kill "$listener_pid" 2>/dev/null || true
    wait "$listener_pid" 2>/dev/null || true
    rm -rf -- "$outer"
  }
  trap cleanup_outer EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  for _ in {1..100}; do [[ -s "$outer/listener.port" ]] && break; sleep .02; done
  [[ -s "$outer/listener.port" ]] || { echo "mock external listener failed to start" >&2; exit 1; }
  host_listener_port="$(cat "$outer/listener.port")"
  if "$bwrap" --die-with-parent --new-session \
      --unshare-user --unshare-pid --unshare-net --unshare-ipc --unshare-uts \
      --ro-bind / / --dev /dev --dev-bind /dev/kvm /dev/kvm \
      --proc /proc --tmpfs /tmp --tmpfs /run \
      --bind "$outer" "$outer" \
      --bind "$repo/app/build" "$repo/app/build" \
      --bind "$repo/.gradle" "$repo/.gradle" \
      --ro-bind "$(readlink -f /usr/bin/python3)" "$(readlink -f /usr/bin/python3)" \
      --setenv HOME "$outer/home" --setenv TMPDIR "$outer" \
      --setenv GRADLE_USER_HOME "$outer/gradle-home" \
      --setenv Z007_MOCK_SANDBOXED 1 \
      --setenv Z007_SANDBOX_TOKEN z007-private-bwrap-v1 \
      --setenv Z007_SANDBOX_PIDNS "$(readlink /proc/self/ns/pid)" \
      --setenv Z007_SANDBOX_NETNS "$(readlink /proc/self/ns/net)" \
      --setenv Z007_EXPECT_SS_PATH "$repo/scripts/test-admin-process-restart-harness.sh" \
      --setenv Z007_EXPECT_NETNS "$host_netns" \
      --setenv Z007_EXPECT_PIDNS "$host_pidns" \
      --setenv Z007_HOST_LISTEN_PORT "$host_listener_port" \
      --chdir "$repo" /usr/bin/bash "$repo/scripts/test-admin-process-restart-harness.sh"; then
    result=0
  else
    result=$?
  fi
  if ! kill -0 "$listener_pid" 2>/dev/null; then
    echo "host-side mock listener was unexpectedly affected" >&2
    result=1
  fi
  cleanup_outer
  trap - EXIT INT TERM
  exit "$result"
fi
[[ "$(readlink /proc/self/ns/net)" != "$Z007_EXPECT_NETNS" ]] || {
  echo "network namespace was not isolated" >&2; exit 1;
}
[[ "${Z007_SANDBOX_TOKEN:-}" == "z007-private-bwrap-v1" ]] || {
  echo "runner sandbox token missing" >&2; exit 1;
}
[[ "$(readlink /proc/self/ns/pid)" != "$Z007_EXPECT_PIDNS" ]] || {
  echo "PID namespace was not isolated" >&2; exit 1;
}
[[ -z "$(ss -H -ltn "sport = :$Z007_HOST_LISTEN_PORT")" ]] || {
  echo "host listener is visible inside private network namespace" >&2; exit 1;
}
echo "mock namespace pid=$(readlink /proc/self/ns/pid) net=$(readlink /proc/self/ns/net) ss=$(command -v ss)" >&2
runner="$repo/scripts/run-admin-process-restart-test.sh"
source "$repo/scripts/process-identity.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/z007-harness-mock.XXXXXX")"
PATH="$tmp/mock:$PATH"
export PATH
export Z007_SANDBOX_TOKEN=z007-private-bwrap-v1
export Z007_MOCK_SANDBOXED=1
export Z007_SANDBOX_PIDNS="$(readlink /proc/self/ns/pid)"
export Z007_SANDBOX_NETNS="$(readlink /proc/self/ns/net)"
export Z007_EXPECT_SS_PATH="$tmp/mock/ss"
external_pid=""
trap 'rc=$?; [[ -z "$external_pid" ]] || { kill "$external_pid" 2>/dev/null || true; wait "$external_pid" 2>/dev/null || true; }; if (( rc != 0 )) || [[ "${KEEP_MOCK_TMP:-0}" == 1 ]]; then echo "mock artifacts=$tmp" >&2; else rm -rf "$tmp"; fi' EXIT
mkdir -p "$tmp/sdk/platform-tools" "$tmp/sdk/emulator" "$tmp/sdk/cmdline-tools/12.0/bin" "$tmp/mock"
export MOCK_ROOT="$tmp" MOCK_MODE=ok
self_identity="$(proc_snapshot "$$")"
identity_alive "$self_identity" || { echo "fresh /proc identity rejected" >&2; exit 1; }
IFS=: read -r self_pid self_start self_pgid self_sid <<<"$self_identity"
if identity_alive "$self_pid:$((self_start + 1)):$self_pgid:$self_sid"; then
  echo "reused PID with different /proc starttime was accepted" >&2
  exit 1
fi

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
  exec -a "mock-adb-server-$port" sleep 300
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
if [[ "${1:-}" == devices ]]; then
  console="$(cat "$MOCK_ROOT/console" 2>/dev/null || true)"
  printf 'List of devices attached\n'
  [[ -z "$console" ]] || printf 'emulator-%s\tdevice\n' "$console"
  exit
fi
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
         if [[ "$*" == *stageSessionAndPersistentLockoutBeforeHarnessKillsProcess* ]]; then
           touch "$MOCK_ROOT/stage-done"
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
export MOCK_FOREIGN_PID="$external_pid"

# Launch mocked ADB/emulator with an observable process group and allow test script to see ADB PID.
# The wrapper discovers the private server PID using a mock ss implementation.
cat >"$tmp/mock/ss" <<'MOCK'
#!/usr/bin/env bash
echo "mock-ss pid=$$ ns=$(readlink /proc/self/ns/pid) path=$0 args=[$*] mode=$MOCK_MODE" >&2
if [[ "${MOCK_MODE:-ok}" == collision && "$*" != *-p* ]]; then
  port="${@: -1}"
  port="${port##*:}"
  echo "LISTEN 0 4 127.0.0.1:${port} 0.0.0.0:*"
  exit
fi
if [[ "$*" == *ltnp* ]]; then
  port="${@: -1}"
  port="${port##*:}"
  latest_run="$(find "$MOCK_ROOT/runs" -mindepth 1 -maxdepth 1 -type d | sort | tail -1)"
  if [[ "${MOCK_MODE:-ok}" == guardian-dead && -f "$MOCK_ROOT/stage-done" &&
        "$port" == "$ANDROID_ADB_SERVER_PORT" && ! -f "$MOCK_ROOT/guardian-killed" ]]; then
    kill "$(cat "$latest_run/adb.pid")" 2>/dev/null || true
    kill "$(cat "$latest_run/adb.server.pid")" 2>/dev/null || true
    touch "$MOCK_ROOT/guardian-killed"
  fi
  owner_pid=""
  if [[ -f "$MOCK_ROOT/stage-done" && "${MOCK_MODE:-ok}" == collision-after-stage-adb &&
        "$port" == "$ANDROID_ADB_SERVER_PORT" ]]; then
    owner_pid="$MOCK_FOREIGN_PID"
  elif [[ -f "$MOCK_ROOT/stage-done" && "${MOCK_MODE:-ok}" == collision-after-stage-console &&
        "$port" == "$(cat "$MOCK_ROOT/console" 2>/dev/null)" ]]; then
    owner_pid="$MOCK_FOREIGN_PID"
  elif [[ -f "$MOCK_ROOT/stage-done" && "${MOCK_MODE:-ok}" == collision-after-stage-transport &&
        "$port" == "$(( $(cat "$MOCK_ROOT/console" 2>/dev/null || echo 0) + 1 ))" ]]; then
    owner_pid="$MOCK_FOREIGN_PID"
  elif [[ "$port" == "$ANDROID_ADB_SERVER_PORT" ]]; then
    owner_pid="$(cat "$latest_run/adb.server.pid" 2>/dev/null || true)"
  elif [[ "$port" == "$(cat "$MOCK_ROOT/console" 2>/dev/null)" ]]; then
    owner_pid="$(cat "$latest_run/emulator.child.pid" 2>/dev/null || true)"
  elif [[ "$port" == "$(( $(cat "$MOCK_ROOT/console" 2>/dev/null || echo 0) + 1 ))" ]]; then
    owner_pid="$(cat "$latest_run/emulator.child.pid" 2>/dev/null || true)"
  fi
  pid="$owner_pid"
  state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ' || true)"
  [[ -n "$pid" && -n "$state" && "$state" != Z* ]] &&
    echo "LISTEN 0 4 127.0.0.1:${port} 0.0.0.0:* users:((\"mock\",pid=${pid},fd=3))"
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
   tail -n "+$((commands_before + 1))" "$tmp/adb.commands" | grep -Eq 'shell am force-stop|(^| )reboot$'; then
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
   tail -n "+$((commands_before + 1))" "$tmp/adb.commands" | grep -Eq 'shell am force-stop|(^| )reboot$'; then
  echo "invalid AVD path reached a destructive command" >&2; exit 1
fi

run_late_ownership_failure() {
  local mode=$1 logfile="$tmp/${1}.log" before after
  rm -f "$tmp/stage-done"
  before="$(wc -l <"$tmp/adb.commands" 2>/dev/null || echo 0)"
  MOCK_MODE="$mode" timeout --signal=TERM --kill-after=5s 30s "$runner" 31 >"$logfile" 2>&1 && {
    echo "$mode unexpectedly passed ownership gate" >&2; return 1;
  }
  after="$(wc -l <"$tmp/adb.commands" 2>/dev/null || echo 0)"
  if (( after > before )) &&
      tail -n "+$((before + 1))" "$tmp/adb.commands" | grep -Eq 'shell am force-stop|(^| )reboot$'; then
    echo "$mode reached a destructive operation" >&2; return 1
  fi
  kill -0 "$external_pid" 2>/dev/null || { echo "$mode affected third-party process" >&2; return 1; }
}
run_late_ownership_failure collision-after-stage-adb
run_late_ownership_failure collision-after-stage-console
run_late_ownership_failure collision-after-stage-transport
run_late_ownership_failure guardian-dead
grep -q 'cleanup refused unverified/reused private-ADB' "$tmp/guardian-dead.log"
latest_run="$(find "$tmp/runs" -mindepth 1 -maxdepth 1 -type d | sort | tail -1)"
orphan_adb="$(cat "$latest_run/adb.server.pid")"
orphan_state="$(ps -o stat= -p "$orphan_adb" 2>/dev/null | tr -d ' ' || true)"
[[ -z "$orphan_state" || "$orphan_state" == Z* ]] || { echo "mock server survived guardian-failure simulation" >&2; exit 1; }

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
grep -q 'stopped owned private-ADB' "$tmp/leader-exit.log"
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
echo 'PASS starttime/PID-reuse gate, late ADB+console ownership changes, dead guardian, Gradle failures/descendants, third-party isolation, phase selectors, signal cleanup'
