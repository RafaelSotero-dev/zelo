#!/usr/bin/env bash
set -Eeuo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
validator="$repo/scripts/validate-z007-proof.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/workspace/trusted/scripts"
trusted="$tmp/workspace/trusted"
cp "$validator" "$trusted/scripts/validate-z007-proof.sh"
mkdir -p "$tmp/workspace/task/scripts"
printf '#!/usr/bin/env bash\ntouch %q\n' "$tmp/task-ran" >"$tmp/workspace/task/scripts/validate-z007-proof.sh"
chmod +x "$tmp/workspace/task/scripts/validate-z007-proof.sh"
git -C "$trusted" init -q
git -C "$trusted" config user.name test
git -C "$trusted" config user.email test@example.invalid
printf base >"$trusted/file"; git -C "$trusted" add file; git -C "$trusted" commit -qm main
main="$(git -C "$trusted" rev-parse HEAD)"
printf child >>"$trusted/file"; git -C "$trusted" commit -qam task
task="$(git -C "$trusted" rev-parse HEAD)"
[[ "$task" != "$main" ]] || { echo "fixture error: task commit was not created"; exit 1; }
git -C "$trusted" checkout -q --orphan divergent
git -C "$trusted" rm -rf . >/dev/null 2>&1 || true
printf divergence >"$trusted/other"; git -C "$trusted" add other; git -C "$trusted" commit -qm divergent
divergent="$(git -C "$trusted" rev-parse HEAD)"
git -C "$trusted" checkout -q --detach "$task"
git -C "$trusted" merge-base --is-ancestor "$main" "$task"
if git -C "$trusted" merge-base --is-ancestor "$main" "$divergent"; then
  echo "fixture error: supposedly divergent commit has main as ancestor"; exit 1
fi
git -C "$trusted" checkout -q --orphan ancestor-main
git -C "$trusted" rm -rf . >/dev/null 2>&1 || true
printf ancestor >"$trusted/ancestor"; git -C "$trusted" add ancestor; git -C "$trusted" commit -qm ancestor
ancestor="$(git -C "$trusted" rev-parse HEAD)"
printf main >>"$trusted/ancestor"; git -C "$trusted" commit -qam main-after-ancestor
main_after_ancestor="$(git -C "$trusted" rev-parse HEAD)"
git -C "$trusted" checkout -q --detach "$task"
run() {
  (
    cd "$trusted"
    REQUEST_BRANCH="$1" REQUEST_SHA="$2" EVENT_REF="$3" EVENT_SHA="$4" MAIN_REF="$5" TASK_REF="$6" \
      scripts/validate-z007-proof.sh
  ) >/dev/null 2>&1
}
run task/Z007 "$task" refs/heads/main "$main" "$main" "$task" || { echo "descendant positive failed"; exit 1; }
[[ ! -e "$tmp/task-ran" ]] || { echo "untrusted task validator executed"; exit 1; }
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
[[ ! -e "$tmp/task-ran" ]] || { echo "untrusted task validator executed in negative path"; exit 1; }
echo "PASS: descendant accepted; ancestor/divergent/invalid/uppercase/short/stale/wrong-branch/ref-mismatch rejected"
