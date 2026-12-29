#!/usr/bin/env bash
# Linux /proc identity helpers. Snapshot binds PID to starttime and its original session.
proc_snapshot() {
  local pid=$1 stat rest
  [[ -r "/proc/$pid/stat" ]] || return 1
  stat="$(cat "/proc/$pid/stat")" || return 1
  rest="${stat##*) }"
  set -- $rest
  [[ $# -ge 20 ]] || return 1
  printf '%s:%s:%s:%s' "$pid" "${20}" "$3" "$4"
}

identity_alive() {
  local expected=$1 pid expected_start expected_pgid expected_sid actual rest
  IFS=: read -r pid expected_start expected_pgid expected_sid <<<"$expected"
  actual="$(proc_snapshot "$pid")" || return 1
  [[ "$actual" == "$expected" ]] || return 1
  rest="$(cat "/proc/$pid/stat")"
  rest="${rest##*) }"
  set -- $rest
  [[ "$1" != Z && "$3" == "$expected_pgid" && "$4" == "$expected_sid" ]]
}

session_member_alive() {
  local pid=$1 group=$2 snapshot actual_group actual_session
  snapshot="$(proc_snapshot "$pid")" || return 1
  IFS=: read -r _ _ actual_group actual_session <<<"$snapshot"
  [[ "$actual_group" == "$group" && "$actual_session" == "$group" ]] &&
    identity_alive "$snapshot"
}
