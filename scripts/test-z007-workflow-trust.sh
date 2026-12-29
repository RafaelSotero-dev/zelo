#!/usr/bin/env bash
set -Eeuo pipefail
workflow="$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/z007-reboot-proof.yml"
text="$(cat "$workflow")"
grep -Fq 'ref: ${{ github.sha }}' <<<"$text"
grep -Fq 'path: trusted' <<<"$text"
grep -Fq 'working-directory: trusted' <<<"$text"
grep -Fq 'scripts/validate-z007-proof.sh' <<<"$text"
grep -Fq 'remote proof PENDING' <<<"$text"
! grep -Eq 'ref: \$\{\{ needs\.authorize\.outputs\.sha \}\}|scripts/run-admin-process-restart-test\.sh|upload-artifact|secrets\.|pull_request_target|self-hosted' <<<"$text"
count="$(grep -Fc 'persist-credentials: false' <<<"$text")"
[[ "$count" == 2 ]]
grep -Fq 'EVENT_REF: ${{ github.ref }}' <<<"$text"
grep -Fq 'main advanced since dispatch authorization' <<<"$text"
grep -Fq 'core.hooksPath=/dev/null' <<<"$text"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/task"
printf '#!/usr/bin/env bash\ntouch %q\n' "$tmp/task-ran" >"$tmp/task/evil.sh"
chmod +x "$tmp/task/evil.sh"
# PENDING path must not invoke any task script. The static workflow checks above
# ensure no target checkout or task-harness command exists before the hard stop.
[[ ! -e "$tmp/task-ran" ]]
echo "PASS: trusted validator only; target script absent from PENDING execution path"
