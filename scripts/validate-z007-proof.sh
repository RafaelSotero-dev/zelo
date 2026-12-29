#!/usr/bin/env bash
# Fail-closed authorization validation. Inputs are environment variables only.
set -Eeuo pipefail
branch="${REQUEST_BRANCH:-}"
requested="${REQUEST_SHA:-}"
event_ref="${EVENT_REF:-}"
event_sha="${EVENT_SHA:-}"
main_ref="${MAIN_REF:-}"
task_ref="${TASK_REF:-}"

[[ "$event_ref" == refs/heads/main ]] || { echo "dispatch must use refs/heads/main" >&2; exit 1; }
[[ "$branch" == task/Z007 ]] || { echo "only task/Z007 is authorized" >&2; exit 1; }
[[ "$requested" =~ ^[0-9a-f]{40}$ ]] || { echo "SHA must be 40 lowercase hex characters" >&2; exit 1; }
[[ "$event_sha" =~ ^[0-9a-f]{40}$ && "$main_ref" =~ ^[0-9a-f]{40}$ && "$task_ref" =~ ^[0-9a-f]{40}$ ]] ||
  { echo "invalid resolved ref SHA" >&2; exit 1; }
[[ "$event_sha" == "$main_ref" ]] || { echo "workflow event SHA is not current main" >&2; exit 1; }
[[ "$requested" == "$task_ref" ]] || { echo "requested SHA is not exact task HEAD" >&2; exit 1; }
git merge-base --is-ancestor "$main_ref" "$task_ref" ||
  { echo "task SHA is not descended from current main" >&2; exit 1; }
printf '%s\n' "$requested"
