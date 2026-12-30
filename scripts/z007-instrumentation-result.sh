#!/usr/bin/env bash
# Strict parser for the AndroidJUnitRunner text protocol used by Z007.
z007_instrumentation_passes() {
  local output=$1 class_name=$2 method=$3
  [[ -s "$output" ]] || return 1
  [[ "$(grep -Fxc -- "INSTRUMENTATION_STATUS: class=${class_name}" "$output" || true)" == 2 ]] || return 1
  [[ "$(grep -Fxc -- "INSTRUMENTATION_STATUS: test=${method}" "$output" || true)" == 2 ]] || return 1
  [[ "$(grep -Ec '^INSTRUMENTATION_STATUS_CODE: 1$' "$output" || true)" == 1 ]] || return 1
  [[ "$(grep -Ec '^INSTRUMENTATION_STATUS_CODE: 0$' "$output" || true)" == 1 ]] || return 1
  [[ "$(grep -Ec '^INSTRUMENTATION_STATUS_CODE:' "$output" || true)" == 2 ]] || return 1
  [[ "$(grep -Ec '^INSTRUMENTATION_RESULT: stream=$' "$output" || true)" == 1 ]] || return 1
  [[ "$(grep -Ec '^OK \(1 test\)$' "$output" || true)" == 1 ]] || return 1
  [[ "$(grep -Ec '^INSTRUMENTATION_CODE: -1$' "$output" || true)" == 1 ]] || return 1
  ! grep -Eiq 'assumption|skip(ped)?|ignored|FAILURES!!!|shortMsg=|INSTRUMENTATION_STATUS_CODE: -' "$output"
}
