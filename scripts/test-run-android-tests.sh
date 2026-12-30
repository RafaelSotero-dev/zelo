#!/usr/bin/env bash
set -euo pipefail
tmp="$(mktemp -d "${TMPDIR:-/tmp}/zelo-runner-test.XXXXXX")"
repo="$(cd "$(dirname "$0")/.." && pwd)"
sleep 300 &
external_pid=$!
trap 'kill "$external_pid" 2>/dev/null || true; wait "$external_pid" 2>/dev/null || true; [[ "${KEEP_MOCK_TMP:-0}" == 1 ]] || rm -rf "$tmp"' EXIT
sdk="$tmp/sdk"; bin="$sdk/platform-tools"; mkdir -p "$bin" "$sdk/emulator" "$sdk/cmdline-tools/12.0/bin"
mkdir -p "$tmp/mockbin"
cat >"$tmp/mockbin/ss" <<'MOCK'
#!/usr/bin/env bash
[[ "${MOCK_SS_FAIL:-0}" != 1 ]] || exit 8
[[ -s "$ZELO_RUN_ROOT/adb.pid" ]] || exit 0
printf 'LISTEN 0 4 127.0.0.1:%s 0.0.0.0:* users:(("adb",pid=%s,fd=3))\n' \
  "${ANDROID_ADB_SERVER_PORT:-}" "$(cat "$ZELO_RUN_ROOT/adb.pid")"
MOCK
cat >"$tmp/mockbin/rm" <<'MOCK'
#!/usr/bin/env bash
for arg in "$@"; do
  [[ -z "${MOCK_FAIL_RM_PATH:-}" || "$arg" != "$MOCK_FAIL_RM_PATH" ]] || exit 7
done
exec /bin/rm "$@"
MOCK
chmod +x "$tmp/mockbin/rm" "$tmp/mockbin/ss"
real_ps="$(command -v ps)"
cat >"$tmp/mockbin/ps" <<MOCK
#!/usr/bin/env bash
if [[ "\$*" == *"-eo stat=,pgid="* ]]; then
  case "\${MOCK_PS_GROUP_MODE:-normal}" in
    inspect-fail) exit 42 ;;
    transient-after-term)
      listing="\$("$real_ps" "\$@")" || exit
      group_file="\$ZELO_RUN_ROOT/\${MOCK_PS_TARGET_GROUP_FILE:-gradle.pgid}"
      if [[ -f "\$ZELO_RUN_ROOT/proof-term-received" && -s "\$group_file" ]]; then
        target_group="\$(cat "\$group_file")"
        live="\$(awk -v group="\$target_group" '\$2 == group && \$1 !~ /^Z/ {n++} END {print n+0}' <<<"\$listing")"
        if [[ "\$live" != 0 && ! -f "\$ZELO_RUN_ROOT/group-inspection-after-term-failed" ]]; then
          touch "\$ZELO_RUN_ROOT/group-inspection-after-term-failed"
          exit 42
        fi
        if [[ "\$live" == 0 && -f "\$ZELO_RUN_ROOT/group-inspection-after-term-failed" ]]; then
          touch "\$ZELO_RUN_ROOT/group-inspection-after-kill-gone"
        fi
      fi
      printf '%s\\n' "\$listing"
      exit 0
      ;;
    survive)
      "$real_ps" "\$@" || exit
      if [[ -s "\$ZELO_RUN_ROOT/gradle.pgid" ]]; then
        group="\$(cat "\$ZELO_RUN_ROOT/gradle.pgid")"
        [[ -z "\$group" ]] || printf 'S %s\\n' "\$group"
      fi
      exit 0
      ;;
  esac
fi
exec "$real_ps" "\$@"
MOCK
chmod +x "$tmp/mockbin/ps"
cat >"$sdk/cmdline-tools/12.0/bin/avdmanager" <<'MOCK'
#!/usr/bin/env bash
[[ "$1 $2" == "create avd" ]] || exit 0
mkdir -p "$ANDROID_AVD_HOME/$4.avd"
MOCK
cat >"$bin/adb" <<'MOCK'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$ANDROID_ADB_SERVER_PORT" "$ADB_SERVER_SOCKET" "$*" >>"$ZELO_RUN_ROOT/adb.calls"
if [[ " $* " == *" nodaemon "* ]]; then
  echo "$$" >"$ZELO_RUN_ROOT/adb.pid"
  trap 'exit 0' TERM INT
  while :; do sleep 300 & child=$!; echo "$child" >"$ZELO_RUN_ROOT/adb-child.pid"; wait "$child"; done
fi
if [[ " $* " == *" devices"* ]]; then
  if [[ "${Z007_RUNNER_PROOF:-0}" == 1 ]]; then
    printf 'List of devices attached\n%s\tdevice\n' "${ANDROID_SERIAL:-}"
    exit 0
  fi
  printf 'List of devices attached\n%s\tdevice\n' "${ANDROID_SERIAL:-}"
  exit 0
fi
if [[ " $* " == *" ro.kernel.qemu"* ]]; then echo 1; exit 0; fi
if [[ " $* " == *" ro.boot.qemu.avd_name"* ]]; then echo "${ZELO_RUN_AVD_NAME:-}"; exit 0; fi
if [[ "${Z007_RUNNER_PROOF:-0}" == 1 && " $* " == *" pidof "* ]]; then exit 0; fi
if [[ "${Z007_RUNNER_PROOF:-0}" == 1 && " $* " == *" am instrument "* ]]; then
  if [[ "${Z007_RUNNER_STALL:-0}" == 1 ]]; then
    trap 'touch "$ZELO_RUN_ROOT/proof-term-received"; sleep 300' TERM
    sleep 300
    exit 0
  fi
  method=""
  while (($#)); do
    if [[ "$1" == class ]]; then method="${2##*#}"; break; fi
    shift
  done
  printf 'INSTRUMENTATION_STATUS: class=org.zelo.admin.AdminProcessRestartTest\n'
  printf 'INSTRUMENTATION_STATUS: test=%s\nINSTRUMENTATION_STATUS_CODE: 1\n' "$method"
  printf 'INSTRUMENTATION_STATUS: class=org.zelo.admin.AdminProcessRestartTest\n'
  printf 'INSTRUMENTATION_STATUS: test=%s\nINSTRUMENTATION_STATUS_CODE: 0\n' "$method"
  printf 'INSTRUMENTATION_RESULT: stream=\nOK (1 test)\nINSTRUMENTATION_CODE: -1\n'
  exit 0
fi
if [[ "${*: -1}" == "sys.boot_completed" ]]; then
  [[ "${MOCK_BOOT_FAIL:-0}" == 1 ]] && exit 1
  echo 1
fi
exit 0
MOCK
cat >"$sdk/emulator/emulator" <<'MOCK'
#!/usr/bin/env bash
[[ "${MOCK_BOOT_FAIL:-0}" == 1 ]] && exit 9
trap 'exit 0' TERM INT
while :; do sleep 300 & child=$!; echo "$child" >"$ZELO_RUN_ROOT/emulator-child.pid"; wait "$child"; done
MOCK
chmod +x "$sdk/cmdline-tools/12.0/bin/avdmanager" "$bin/adb" "$sdk/emulator/emulator"
external="$tmp/external-device"; touch "$external"
run() {
  local mode=$1 expected=$2 root="$tmp/run-$1"
  local report="$tmp/androidTest-results/zelo-teardown-$1.xml"
  local -a owned_groups=()
  set +e
  env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$root" ZELO_GRADLE="$tmp/gradle" \
    MOCK_BOOT_FAIL="$([[ "$mode" == boot-fail ]] && echo 1 || echo 0)" \
    MOCK_SS_FAIL="$([[ "$mode" == ss-fail ]] && echo 1 || echo 0)" \
    MOCK_PS_GROUP_MODE="$([[ "$mode" == group-inspection-fail ]] && echo inspect-fail || echo normal)" \
    MOCK_FAIL_RM_PATH="$([[ "$mode" == cleanup-fail ]] && echo "$root/avd" || echo '')" \
    MOCK_REPORT_PATH="$report" ZELO_ANDROID_TEST_RESULTS_DIR="$tmp/androidTest-results" \
    PATH="$tmp/mockbin:$PATH" \
    python3 -c 'import os,signal,sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' \
      "$repo/scripts/run-android-tests.sh" 31 >"$tmp/$mode.out" 2>&1 &
  local pid=$!
  if [[ "$mode" == int || "$mode" == term || "$mode" == stuck ]]; then
    for _ in {1..100}; do [[ -e "$root/gradle.started" ]] && break; sleep .05; done
    for pid_file in "$root/adb-child.pid" "$root/emulator-child.pid" "$root/gradle.pid"; do
      if [[ -s "$pid_file" ]]; then
        child_pid="$(cat "$pid_file")"
        child_group="$(ps -o pgid= -p "$child_pid" 2>/dev/null | tr -d ' ' || true)"
        [[ -z "$child_group" ]] || owned_groups+=("$child_group")
      fi
    done
    signal=TERM; [[ "$mode" == int ]] && signal=INT
    kill "-$signal" "$pid"
    kill "-$signal" "$pid" 2>/dev/null || true
  fi
  wait "$pid"; local rc=$?
  set -e
  [[ "$rc" == "$expected" ]] || { echo "$mode exit=$rc expected=$expected"; cat "$tmp/$mode.out"; return 1; }
  [[ -e "$external" ]] || { echo "external fixture removed"; return 1; }
  kill -0 "$external_pid" 2>/dev/null || { echo "external process was touched"; return 1; }
  for owned_pid_file in "$root/adb-child.pid" "$root/emulator-child.pid"; do
    if [[ -f "$owned_pid_file" ]]; then
      local owned_pid owned_state
      owned_pid="$(cat "$owned_pid_file")"
      owned_state="$(ps -o stat= -p "$owned_pid" 2>/dev/null | tr -d ' ' || true)"
      [[ -z "$owned_state" || "$owned_state" == Z* ]] || {
        echo "owned child still alive: $owned_pid_file pid=$owned_pid"
        return 1
      }
    fi
  done
  for owned_group in "${owned_groups[@]}"; do
    live="$(ps -eo stat=,pgid= | awk -v group="$owned_group" '$2 == group && $1 !~ /^Z/ {found=1} END {print found+0}')"
    [[ "$live" == 0 ]] || { echo "owned process group survived forced teardown: $owned_group"; return 1; }
  done
  if [[ "$mode" == success || "$mode" == gradle-fail || "$mode" == stuck ]]; then
    grep -q 'artifacts=' "$tmp/$mode.out"
    [[ -f "$root/gradle.log" && -f "$root/emulator.log" && -f "$root/adb.log" ]]
    grep -Eq '^[0-9]+\|tcp:127\.0\.0\.1:[0-9]+\|' "$root/adb.calls"
    ! grep -q 'emu kill' "$root/adb.calls"
    grep -q 'ANDROID_ADB_SERVER_PORT=' "$root/gradle.log"
    [[ ! -d "$root/avd" ]]
  fi
  if [[ "$mode" == boot-fail ]]; then
    [[ -f "$root/emulator.log" && -f "$root/avdmanager.log" ]]
  fi
  if [[ "$mode" == cleanup-fail ]]; then
    grep -q 'cleanup: failed removing owned AVD files' "$tmp/$mode.out"
    [[ -d "$root/avd" ]]
  fi
  if [[ "$mode" == descendant-success || "$mode" == descendant-fail ]]; then
    local child state
    child="$(cat "$root/child.pid")"
    for _ in {1..40}; do
      state="$(ps -o stat= -p "$child" 2>/dev/null | tr -d ' ' || true)"
      [[ -z "$state" || "$state" == Z* ]] && break
      sleep .05
    done
    [[ -z "$state" || "$state" == Z* ]] || { echo "descendant $child remains alive"; return 1; }
    if [[ ! -f "$root/androidTest-results/$(basename "$report")" ]]; then
      echo "report not preserved: $root/androidTest-results/$(basename "$report") source=$report"
      find "$root" -maxdepth 3 -type f -print >&2
      return 1
    fi
  fi
}
for mode in success gradle-fail boot-fail ss-fail group-inspection-fail int term stuck cleanup-fail descendant-success descendant-fail; do
  cat >"$tmp/gradle" <<MOCK
#!/usr/bin/env bash
echo "\$\$" >"\$ZELO_RUN_ROOT/gradle.pid"
touch "$tmp/run-$mode/gradle.started"
printf 'ANDROID_ADB_SERVER_PORT=%s ADB_SERVER_SOCKET=%s ANDROID_SERIAL=%s\n' "\${ANDROID_ADB_SERVER_PORT:-}" "\${ADB_SERVER_SOCKET:-}" "\${ANDROID_SERIAL:-}"
mkdir -p "\$(dirname "\$MOCK_REPORT_PATH")"
printf '<testsuite/>\n' > "\$MOCK_REPORT_PATH"
case "$mode" in
gradle-fail) exit 23 ;;
descendant-success|descendant-fail)
  sleep 300 &
  echo \$! > "\$ZELO_RUN_ROOT/child.pid"
  [[ "$mode" == descendant-fail ]] && exit 23
  exit 0
  ;;
int|term) trap 'exit 0' INT TERM; while :; do sleep .1; done ;;
stuck) trap '' TERM INT; while :; do sleep .1; done ;;
esac
exit 0
MOCK
  chmod +x "$tmp/gradle"
  expected=0; [[ "$mode" == gradle-fail ]] && expected=23
  [[ "$mode" == boot-fail ]] && expected=1
  [[ "$mode" == ss-fail ]] && expected=1
  [[ "$mode" == group-inspection-fail ]] && expected=1
  [[ "$mode" == int ]] && expected=130
  [[ "$mode" == term ]] && expected=143
  [[ "$mode" == stuck ]] && expected=143
  [[ "$mode" == cleanup-fail ]] && expected=1
  [[ "$mode" == descendant-fail ]] && expected=23
  run "$mode" "$expected"
  if [[ "$mode" == group-inspection-fail ]]; then
    grep -q 'could not inspect owned' "$tmp/$mode.out"
  fi
done

# End-to-end orchestration through runner and helper with mock tools only.
proof_build="$tmp/runner-proof-apks"
mkdir -p "$proof_build/debug" "$proof_build/androidTest/debug"
cat >"$tmp/proof-gradle" <<'MOCK'
#!/usr/bin/env bash
mkdir -p "$ZELO_PROOF_BUILD_DIR/debug" "$ZELO_PROOF_BUILD_DIR/androidTest/debug"
printf 'fixture app\n' >"$ZELO_PROOF_BUILD_DIR/debug/app-debug.apk"
printf 'fixture test\n' >"$ZELO_PROOF_BUILD_DIR/androidTest/debug/app-debug-androidTest.apk"
exit 0
MOCK
chmod +x "$tmp/proof-gradle"
env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$tmp/run-proof" ZELO_GRADLE="$tmp/proof-gradle" \
  ZELO_PROOF_BUILD_DIR="$proof_build" Z007_RUNNER_PROOF=1 \
  GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
  GITHUB_SHA=0123456789012345678901234567890123456789 \
  Z007_TASK_SHA=abcdefabcdefabcdefabcdefabcdefabcdefabcd GITHUB_RUN_ID=1234 \
  PATH="$tmp/mockbin:$PATH" "$repo/scripts/run-android-tests.sh" 31 --z007-process-restart \
  >"$tmp/runner-proof.out" 2>&1
grep -q 'proof=PASS reason=complete cleanup=PASS result=PASS' "$tmp/runner-proof.out"
grep -q 'main_sha=0123456789012345678901234567890123456789 task_sha=abcdefabcdefabcdefabcdefabcdefabcdefabcd' \
  "$tmp/run-proof/z007-summary.txt"
grep -q 'proof=PASS reason=complete cleanup=PASS result=PASS' "$tmp/run-proof/z007-summary.txt"
"$repo/scripts/validate-z007-summary.sh" "$tmp/run-proof/z007-summary.txt" \
  0123456789012345678901234567890123456789 abcdefabcdefabcdefabcdefabcdefabcdefabcd 1234 31 >/dev/null
! find "$tmp/run-proof" -type f \( -name '*.log' -o -name '*.instrumentation*' -o -name '*.xml' \) | grep -q .
echo "PASS: mocked runner-to-helper Z007 integration"

cat >"$tmp/proof-gradle-fail" <<'MOCK'
#!/usr/bin/env bash
exit 23
MOCK
chmod +x "$tmp/proof-gradle-fail"
if env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$tmp/run-proof-gradle-fail" \
  ZELO_GRADLE="$tmp/proof-gradle-fail" ZELO_PROOF_BUILD_DIR="$proof_build" Z007_RUNNER_PROOF=1 \
  GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
  GITHUB_SHA=0123456789012345678901234567890123456789 \
  Z007_TASK_SHA=abcdefabcdefabcdefabcdefabcdefabcdefabcd GITHUB_RUN_ID=1234 \
  PATH="$tmp/mockbin:$PATH" "$repo/scripts/run-android-tests.sh" 31 --z007-process-restart \
  >"$tmp/runner-proof-gradle-fail.out" 2>&1; then
  echo "Z007 runner accepted failed Gradle build" >&2; exit 1
fi
grep -q 'proof=SKIP reason=gradle-build-failed cleanup=PASS result=FAIL' \
  "$tmp/run-proof-gradle-fail/z007-summary.txt"
! find "$tmp/run-proof-gradle-fail" -type f \( -name '*.log' -o -name '*.xml' \) | grep -q .

if env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$tmp/run-proof-group-survives" \
  ZELO_GRADLE="$tmp/proof-gradle" ZELO_PROOF_BUILD_DIR="$proof_build" Z007_RUNNER_PROOF=1 \
  MOCK_PS_GROUP_MODE=survive ZELO_GROUP_TERM_WAIT_ITERATIONS=1 ZELO_GROUP_KILL_WAIT_ITERATIONS=1 \
  GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
  GITHUB_SHA=0123456789012345678901234567890123456789 \
  Z007_TASK_SHA=abcdefabcdefabcdefabcdefabcdefabcdefabcd GITHUB_RUN_ID=1234 \
  PATH="$tmp/mockbin:$PATH" "$repo/scripts/run-android-tests.sh" 31 --z007-process-restart \
  >"$tmp/runner-proof-group-survives.out" 2>&1; then
  echo "Z007 runner accepted a process group reported as surviving SIGKILL" >&2; exit 1
fi
grep -q 'cleanup=FAIL result=FAIL' "$tmp/run-proof-group-survives/z007-summary.txt"

if env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$tmp/run-proof-group-inspection-fail" \
  ZELO_GRADLE="$tmp/proof-gradle" ZELO_PROOF_BUILD_DIR="$proof_build" Z007_RUNNER_PROOF=1 \
  MOCK_PS_GROUP_MODE=inspect-fail \
  GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
  GITHUB_SHA=0123456789012345678901234567890123456789 \
  Z007_TASK_SHA=abcdefabcdefabcdefabcdefabcdefabcdefabcd GITHUB_RUN_ID=1234 \
  PATH="$tmp/mockbin:$PATH" "$repo/scripts/run-android-tests.sh" 31 --z007-process-restart \
  >"$tmp/runner-proof-group-inspection-fail.out" 2>&1; then
  echo "Z007 runner accepted group-inspection failure" >&2; exit 1
fi
grep -q 'cleanup=FAIL result=FAIL' "$tmp/run-proof-group-inspection-fail/z007-summary.txt"

if env ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$tmp/run-proof-cleanup-fail" \
  ZELO_GRADLE="$tmp/proof-gradle" ZELO_PROOF_BUILD_DIR="$proof_build" Z007_RUNNER_PROOF=1 \
  MOCK_FAIL_RM_PATH="$tmp/run-proof-cleanup-fail/avd" \
  GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
  GITHUB_SHA=0123456789012345678901234567890123456789 \
  Z007_TASK_SHA=abcdefabcdefabcdefabcdefabcdefabcdefabcd GITHUB_RUN_ID=1234 \
  PATH="$tmp/mockbin:$PATH" "$repo/scripts/run-android-tests.sh" 31 --z007-process-restart \
  >"$tmp/runner-proof-cleanup-fail.out" 2>&1; then
  echo "Z007 runner accepted failed cleanup" >&2; exit 1
fi
grep -q 'proof=PASS reason=complete cleanup=FAIL result=FAIL' \
  "$tmp/run-proof-cleanup-fail/z007-summary.txt"
! find "$tmp/run-proof-cleanup-fail" -type f \( -name '*.log' -o -name '*.xml' \) | grep -q .

if timeout --foreground --signal=TERM --kill-after=2s 5s env \
  ANDROID_SDK_ROOT="$sdk" ZELO_RUN_ROOT="$tmp/run-proof-signal" ZELO_GRADLE="$tmp/proof-gradle" \
  ZELO_PROOF_BUILD_DIR="$proof_build" Z007_RUNNER_PROOF=1 Z007_RUNNER_STALL=1 \
  MOCK_PS_GROUP_MODE=transient-after-term MOCK_PS_TARGET_GROUP_FILE=proof.pgid \
  ZELO_GROUP_TERM_WAIT_ITERATIONS=1 ZELO_GROUP_KILL_WAIT_ITERATIONS=1 \
  GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
  GITHUB_SHA=0123456789012345678901234567890123456789 \
  Z007_TASK_SHA=abcdefabcdefabcdefabcdefabcdefabcdefabcd GITHUB_RUN_ID=1234 \
  PATH="$tmp/mockbin:$PATH" "$repo/scripts/run-android-tests.sh" 31 --z007-process-restart \
  >"$tmp/runner-proof-signal.out" 2>&1; then
  echo "Z007 proof runner unexpectedly survived forced timeout" >&2; exit 1
fi
[[ -s "$tmp/run-proof-signal/z007-summary.txt" ]] || {
  echo "forced signal did not produce final sanitized summary" >&2; exit 1;
}
grep -q 'cleanup=FAIL result=FAIL' "$tmp/run-proof-signal/z007-summary.txt"
[[ -f "$tmp/run-proof-signal/proof-term-received" &&
   -f "$tmp/run-proof-signal/group-inspection-after-term-failed" &&
   -f "$tmp/run-proof-signal/group-inspection-after-kill-gone" ]] || {
  echo "mock did not prove TERM, wait inspection failure, and post-SIGKILL absence in order" >&2
  exit 1
}
if "$repo/scripts/validate-z007-summary.sh" "$tmp/run-proof-signal/z007-summary.txt" \
  0123456789012345678901234567890123456789 abcdefabcdefabcdefabcdefabcdefabcdefabcd 1234 31 >/dev/null 2>&1; then
  echo "summary validator accepted signal-interrupted proof" >&2; exit 1
fi
! find "$tmp/run-proof-signal" -type f \( -name '*.log' -o -name '*.xml' \) | grep -q .

if env ANDROID_SDK_ROOT="$tmp/nonexistent-sdk" ZELO_RUN_ROOT="$tmp/run-proof-pretrap" \
  Z007_RUNNER_PROOF=1 GITHUB_ACTIONS=true GITHUB_REF=refs/heads/main \
  GITHUB_SHA=0123456789012345678901234567890123456789 \
  Z007_TASK_SHA=abcdefabcdefabcdefabcdefabcdefabcdefabcd GITHUB_RUN_ID=1234 \
  PATH="$tmp/mockbin:$PATH" "$repo/scripts/run-android-tests.sh" 31 --z007-process-restart \
  >"$tmp/runner-proof-pretrap.out" 2>&1; then
  echo "Z007 runner accepted missing SDK before cleanup trap" >&2; exit 1
fi
if "$repo/scripts/validate-z007-summary.sh" "$tmp/run-proof-pretrap/z007-summary.txt" \
  0123456789012345678901234567890123456789 abcdefabcdefabcdefabcdefabcdefabcdefabcd 1234 31 >/dev/null 2>&1; then
  echo "summary validator accepted pre-trap failure with no summary" >&2; exit 1
fi

# Exercise runner -> helper using only temporary, non-empty APK fixtures.
mkdir -p "$tmp/proof-apks/debug" "$tmp/proof-apks/androidTest/debug"
printf 'temporary app fixture\n' >"$tmp/proof-apks/debug/app-debug.apk"
printf 'temporary test fixture\n' >"$tmp/proof-apks/androidTest/debug/app-debug-androidTest.apk"
cat >"$tmp/z007-adb" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$Z007_MOCK_CALLS"
if [[ "$*" == *' devices' ]]; then
  printf 'List of devices attached\n%s\tdevice\n' "$Z007_MOCK_SERIAL"
elif [[ "$*" == *' getprop ro.kernel.qemu' ]]; then
  echo 1
elif [[ "$*" == *' getprop ro.boot.qemu.avd_name' ]]; then
  echo "$Z007_MOCK_AVD"
elif [[ "$*" == *' getprop sys.boot_completed' ]]; then
  [[ "${Z007_MOCK_REBOOT_FAIL:-0}" != 1 ]] || exit 1
  echo 1
elif [[ "$*" == *' pidof '* ]]; then
  [[ "${Z007_MOCK_PIDOF_FAIL:-0}" != 1 ]] || { echo 'adb: device offline' >&2; exit 1; }
  [[ "${Z007_MOCK_PIDOF_FAIL:-0}" != 2 ]] || exit 2
  if [[ "${Z007_MOCK_SURVIVE:-0}" == 1 ]]; then echo 4242; exit 0; fi
  exit 1 # Android toybox pidof returns 1 when no process matches.
elif [[ "$*" == *' reboot' && "${Z007_MOCK_REBOOT_FAIL:-0}" == 1 ]]; then
  exit 17
elif [[ "$*" == *' am instrument '* ]]; then
  if [[ "$*" == *"$Z007_MOCK_FAIL_SELECTOR"* && -n "${Z007_MOCK_FAIL_SELECTOR:-}" ]]; then exit 19; fi
  if [[ "${Z007_MOCK_STALL_INSTRUMENT:-0}" == 1 ]]; then sleep 300; fi
  method=""
  while (($#)); do
    if [[ "$1" == class ]]; then method="${2##*#}"; break; fi
    shift
  done
  printf 'INSTRUMENTATION_STATUS: class=org.zelo.admin.AdminProcessRestartTest\n'
  printf 'INSTRUMENTATION_STATUS: test=%s\nINSTRUMENTATION_STATUS_CODE: 1\n' "$method"
  if [[ "${Z007_MOCK_OUTPUT_MODE:-valid}" == malformed ]]; then
    printf 'INSTRUMENTATION_RESULT: stream=\nOK (1 test)\nINSTRUMENTATION_CODE: -1\n'
    exit 0
  fi
  printf 'INSTRUMENTATION_STATUS: class=org.zelo.admin.AdminProcessRestartTest\n'
  printf 'INSTRUMENTATION_STATUS: test=%s\nINSTRUMENTATION_STATUS_CODE: 0\n' "$method"
  case "${Z007_MOCK_OUTPUT_MODE:-valid}" in
    skip) printf 'INSTRUMENTATION_STATUS: stack=AssumptionFailure\n' ;;
    two-tests) printf 'INSTRUMENTATION_RESULT: stream=\nOK (2 tests)\n' ;;
    *) printf 'INSTRUMENTATION_RESULT: stream=\nOK (1 test)\n' ;;
  esac
  printf 'INSTRUMENTATION_CODE: -1\n'
fi
MOCK
chmod +x "$tmp/z007-adb"
run_z007_helper() {
  local label=$1 survive=${2:-0} fail=${3:-} output_mode=${4:-valid} stall=${5:-0} calls="$tmp/z007-$1.calls"
  : >"$calls"
  mkdir -p "$tmp/z007-$label"
  (
    Z007_MOCK_CALLS="$calls" Z007_MOCK_SERIAL=emulator-5554 Z007_MOCK_AVD=proof-avd \
      Z007_MOCK_SURVIVE="$survive" Z007_MOCK_FAIL_SELECTOR="$fail" \
      Z007_MOCK_OUTPUT_MODE="$output_mode" Z007_MOCK_STALL_INSTRUMENT="$stall" \
      ZELO_PROOF_AVD_NAME=proof-avd ZELO_PROOF_BUILD_DIR="$tmp/proof-apks" \
      Z007_ADB_TIMEOUT_SECONDS=3 Z007_INSTRUMENTATION_TIMEOUT_SECONDS=1 \
      bash "$repo/scripts/run-z007-proof-phases.sh" "$tmp/z007-adb" 50371 emulator-5554 "$tmp/z007-$label" 31
  )
}
run_z007_helper positive
grep -q -- '-e class org.zelo.admin.AdminProcessRestartTest#stageSessionAndPersistentLockoutBeforeHarnessKillsProcess' "$tmp/z007-positive.calls"
grep -q -- '-e class org.zelo.admin.AdminProcessRestartTest#verifyForceStoppedProcessRestartRetainsAttemptsButNotSession' "$tmp/z007-positive.calls"
grep -q -- '-e class org.zelo.admin.AdminProcessRestartTest#verifyRebootRetainsAttemptsAndKeystoreButNotSession' "$tmp/z007-positive.calls"
phase2_line="$(grep -n 'verifyForceStoppedProcessRestartRetainsAttemptsButNotSession' "$tmp/z007-positive.calls" | cut -d: -f1)"
reboot_line="$(grep -n 'reboot$' "$tmp/z007-positive.calls" | cut -d: -f1)"
phase3_line="$(grep -n 'verifyRebootRetainsAttemptsAndKeystoreButNotSession' "$tmp/z007-positive.calls" | cut -d: -f1)"
(( phase2_line < reboot_line && reboot_line < phase3_line ))
if run_z007_helper process-survives 1; then
  echo "Z007 helper accepted surviving package process" >&2; exit 1
fi
! grep -q 'reboot$' "$tmp/z007-process-survives.calls"
if run_z007_helper phase-fails 0 verifyForceStoppedProcessRestartRetainsAttemptsButNotSession; then
  echo "Z007 helper accepted failed phase" >&2; exit 1
fi
  ! grep -q 'reboot$' "$tmp/z007-phase-fails.calls"
if run_z007_helper phase1-fails 0 stageSessionAndPersistentLockoutBeforeHarnessKillsProcess; then
  echo "Z007 helper accepted failed phase one" >&2; exit 1
fi
! grep -q 'force-stop' "$tmp/z007-phase1-fails.calls"
if run_z007_helper phase3-fails 0 verifyRebootRetainsAttemptsAndKeystoreButNotSession; then
  echo "Z007 helper accepted failed phase three" >&2; exit 1
fi
grep -q 'reboot$' "$tmp/z007-phase3-fails.calls"
if run_z007_helper instrument-timeout 0 '' valid 1; then
  echo "Z007 helper accepted instrumentation timeout" >&2; exit 1
fi
grep -q '^FAIL timeout-instrumentation$' "$tmp/z007-instrument-timeout/z007-proof-status"
for malformed in skip two-tests malformed; do
  if run_z007_helper "parser-$malformed" 0 verifyForceStoppedProcessRestartRetainsAttemptsButNotSession "$malformed"; then
    echo "Z007 parser accepted $malformed instrumentation output" >&2; exit 1
  fi
  ! grep -q 'reboot$' "$tmp/z007-parser-$malformed.calls"
done
mkdir -p "$tmp/z007-pidof-fails" "$tmp/z007-reboot-fails"
if Z007_MOCK_CALLS="$tmp/z007-pidof-fails.calls" Z007_MOCK_SERIAL=emulator-5554 \
   Z007_MOCK_AVD=proof-avd Z007_MOCK_PIDOF_FAIL=2 ZELO_PROOF_AVD_NAME=proof-avd \
   ZELO_PROOF_BUILD_DIR="$tmp/proof-apks" bash "$repo/scripts/run-z007-proof-phases.sh" \
     "$tmp/z007-adb" 50371 emulator-5554 "$tmp/z007-pidof-fails" 31; then
  echo "Z007 helper accepted pidof failure" >&2; exit 1
fi
mkdir -p "$tmp/z007-pidof-transport-fails"
if Z007_MOCK_CALLS="$tmp/z007-pidof-transport-fails.calls" Z007_MOCK_SERIAL=emulator-5554 \
   Z007_MOCK_AVD=proof-avd Z007_MOCK_PIDOF_FAIL=1 ZELO_PROOF_AVD_NAME=proof-avd \
   ZELO_PROOF_BUILD_DIR="$tmp/proof-apks" bash "$repo/scripts/run-z007-proof-phases.sh" \
     "$tmp/z007-adb" 50371 emulator-5554 "$tmp/z007-pidof-transport-fails" 31; then
  echo "Z007 helper accepted pidof transport failure" >&2; exit 1
fi
if Z007_MOCK_CALLS="$tmp/z007-reboot-fails.calls" Z007_MOCK_SERIAL=emulator-5554 \
   Z007_MOCK_AVD=proof-avd Z007_MOCK_REBOOT_FAIL=1 ZELO_PROOF_AVD_NAME=proof-avd \
   ZELO_PROOF_BUILD_DIR="$tmp/proof-apks" Z007_BOOT_TIMEOUT_SECONDS=0 \
   bash "$repo/scripts/run-z007-proof-phases.sh" \
     "$tmp/z007-adb" 50371 emulator-5554 "$tmp/z007-reboot-fails" 31; then
  echo "Z007 helper accepted failed reboot without BOOT_COUNT advance" >&2; exit 1
fi
echo "PASS: Z007 phase helper mock negatives (including failed reboot)"
echo "PASS: success/failure, boot failure, INT/TERM, exited-leader descendants, cleanup failure, reports and external-process preservation"
