#!/usr/bin/env bash
set -euo pipefail
tmp="$(mktemp -d "${TMPDIR:-/tmp}/zelo-node-toolchain.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/node" <<'MOCK'
#!/usr/bin/env bash
echo v21.0.0
MOCK
cat >"$tmp/npm" <<'MOCK'
#!/usr/bin/env bash
echo 10.0.0
MOCK
chmod +x "$tmp/node" "$tmp/npm"
if PATH="$tmp:$PATH" scripts/check-node-toolchain.sh >"$tmp/out" 2>"$tmp/err"; then
  echo "mismatched Node/npm unexpectedly accepted" >&2
  exit 1
fi
grep -Fq 'Node/npm mismatch' "$tmp/err"
echo "PASS: exact Node/npm contract rejects mismatched toolchains"
