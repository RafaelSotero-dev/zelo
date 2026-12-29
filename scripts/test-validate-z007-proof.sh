#!/usr/bin/env bash
set -Eeuo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
validator="$repo/scripts/validate-z007-proof.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q
git -C "$tmp" config user.name test
git -C "$tmp" config user.email test@example.invalid
printf base >"$tmp/file"; git -C "$tmp" add file; git -C "$tmp" commit -qm main
main="$(git -C "$tmp" rev-parse HEAD)"
printf child >>"$tmp/file"; git -C "$tmp" commit -qam task
task="$(git -C "$tmp" rev-parse HEAD)"
[[ "$task" != "$main" ]] || { echo "fixture error: task commit was not created"; exit 1; }
git -C "$tmp" checkout -q --orphan divergent
git -C "$tmp" rm -rf . >/dev/null 2>&1 || true
printf divergence >"$tmp/other"; git -C "$tmp" add other; git -C "$tmp" commit -qm divergent
divergent="$(git -C "$tmp" rev-parse HEAD)"
git -C "$tmp" checkout -q --detach "$task"
git -C "$tmp" merge-base --is-ancestor "$main" "$task"
if git -C "$tmp" merge-base --is-ancestor "$main" "$divergent"; then
  echo "fixture error: supposedly divergent commit has main as ancestor"; exit 1
fi
git -C "$tmp" checkout -q --orphan ancestor-main
git -C "$tmp" rm -rf . >/dev/null 2>&1 || true
printf ancestor >"$tmp/ancestor"; git -C "$tmp" add ancestor; git -C "$tmp" commit -qm ancestor
ancestor="$(git -C "$tmp" rev-parse HEAD)"
printf main >>"$tmp/ancestor"; git -C "$tmp" commit -qam main-after-ancestor
main_after_ancestor="$(git -C "$tmp" rev-parse HEAD)"
git -C "$tmp" checkout -q --detach "$task"
run() {
  (
    cd "$tmp"
    REQUEST_BRANCH="$1" REQUEST_SHA="$2" EVENT_REF="$3" EVENT_SHA="$4" MAIN_REF="$5" TASK_REF="$6" \
      bash "$validator"
  ) >/dev/null 2>&1
}
run task/Z007 "$task" refs/heads/main "$main" "$main" "$task" || { echo "descendant positive failed"; exit 1; }
declare -a cases=(
  "task/Z007|$main|refs/heads/main|$main|$main|$task"
  "task/Z007|$divergent|refs/heads/main|$main|$main|$divergent"
  "task/Z007|BAD|refs/heads/main|$main|$main|$task"
  "task/Z007|${task^^}|refs/heads/main|$main|$main|$task"
  "task/Z007|${task:0:39}|refs/heads/main|$main|$main|$task"
  "task/Z007|$main|refs/heads/main|$main|$main|$task"
  "task/Z006|$task|refs/heads/main|$main|$main|$task"
  "task/Z007|$task|refs/heads/feature|$main|$main|$task"
  "task/Z007|$task|refs/heads/main|$main|$divergent|$task"
  "task/Z007|$task|refs/heads/main|$main|$main|$divergent"
  "task/Z007|$task|refs/heads/main|$divergent|$main|$task"
  "task/Z007|$ancestor|refs/heads/main|$main_after_ancestor|$main_after_ancestor|$ancestor"
)
for case in "${cases[@]}"; do
  IFS='|' read -r branch requested ref event_sha main_ref task_ref <<<"$case"
  if run "$branch" "$requested" "$ref" "$event_sha" "$main_ref" "$task_ref"; then
    echo "negative authorization accepted: $case"; exit 1
  fi
done
echo "PASS: descendant accepted; ancestor/divergent/invalid/uppercase/short/stale/wrong-branch/ref-mismatch rejected"
