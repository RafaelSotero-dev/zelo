#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 9 ]]; then
  echo "usage: $0 <api> <run-root> <compile> <unit> <lint> <assemble> <install> <android> <artifact>" >&2
  exit 2
fi
api=$1 run_root=$2 compile=$3 unit=$4 lint=$5 assemble=$6 install=$7 android=$8 evidence=$9
rm -f "$evidence"
if ! scripts/write-ci-evidence.py "$api" "$run_root" "$compile" "$unit" "$lint" \
  "$assemble" "$install" "$android" >"$evidence"; then
  rm -f "$evidence"
  echo "evidence-generation-failure" >&2
  exit 1
fi
if [[ ! -s "$evidence" ]]; then
  rm -f "$evidence"
  echo "evidence-empty" >&2
  exit 1
fi
if grep -Fq 'BLOCKED' "$evidence"; then
  echo "gates-blocked; sanitized evidence preserved" >&2
  exit 1
fi
