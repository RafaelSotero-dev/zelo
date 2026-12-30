#!/usr/bin/env bash
set -euo pipefail
[[ $# == 5 ]] || { echo "usage: $0 <summary> <main-sha> <task-sha> <run-id> <31|35>" >&2; exit 2; }
summary=$1 expected_main=$2 expected_task=$3 expected_run=$4 expected_api=$5
[[ "$expected_main" =~ ^[0-9a-f]{40}$ && "$expected_task" =~ ^[0-9a-f]{40}$ &&
   "$expected_run" =~ ^[0-9]+$ && ( "$expected_api" == 31 || "$expected_api" == 35 ) ]] || exit 2
[[ -f "$summary" && -s "$summary" ]] || { echo "Z007 summary missing" >&2; exit 1; }
[[ "$(wc -l <"$summary")" == 1 ]] || { echo "Z007 summary malformed" >&2; exit 1; }
line="$(cat "$summary")"
[[ "$line" =~ ^main_sha=([0-9a-f]{40})\ task_sha=([0-9a-f]{40})\ run=([0-9]+)\ api=(31|35)\ proof=([A-Z]+)\ reason=([^[:space:]]+)\ cleanup=([A-Z]+)\ result=([A-Z]+)$ ]] || {
  echo "Z007 summary malformed" >&2; exit 1;
}
[[ "${BASH_REMATCH[1]}" == "$expected_main" && "${BASH_REMATCH[2]}" == "$expected_task" &&
   "${BASH_REMATCH[3]}" == "$expected_run" && "${BASH_REMATCH[4]}" == "$expected_api" &&
   "${BASH_REMATCH[5]}" == PASS && "${BASH_REMATCH[6]}" == complete &&
   "${BASH_REMATCH[7]}" == PASS && "${BASH_REMATCH[8]}" == PASS ]] || {
  echo "Z007 summary is not a validated PASS for the requested identities" >&2; exit 1;
}
echo "PASS: sanitized Z007 summary matches main/task/run/API and final cleanup"
