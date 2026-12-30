#!/usr/bin/env bash
set -euo pipefail
expected_node=v22.15.0
expected_npm=10.9.2
actual_node="$(node --version)"
actual_npm="$(npm --version)"
if [[ "$actual_node" != "$expected_node" || "$actual_npm" != "$expected_npm" ]]; then
  echo "Node/npm mismatch: require $expected_node / $expected_npm; found $actual_node / $actual_npm" >&2
  exit 1
fi
echo "PASS: Node $expected_node / npm $expected_npm"
