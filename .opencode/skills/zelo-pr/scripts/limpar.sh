#!/usr/bin/env bash
set -euo pipefail
number=${1:?número do PR}
sha=${2:?SHA aprovado}
[[ $number =~ ^[0-9]+$ && $sha =~ ^[0-9a-f]{40}$ ]]
[[ $(git branch --show-current) == main && $PWD == "$(git rev-parse --show-toplevel)" ]]
[[ -z $(git status --porcelain) ]]
expected='^(https://github.com/|git@github.com:)RafaelSotero-dev/zelo(\.git)?$'
[[ $(git remote get-url --all origin) =~ $expected && $(git remote get-url --push --all origin) =~ $expected ]] ||
  { echo 'Zelo: origin de leitura ou escrita inesperado' >&2; exit 1; }
branch=$(gh pr view "$number" -R RafaelSotero-dev/zelo --json state,baseRefName,headRefName,headRefOid,isCrossRepository |
  jq -er --arg sha "$sha" 'select(.state=="MERGED" and .baseRefName=="main" and .headRefOid==$sha and (.isCrossRepository|not)) | .headRefName')
[[ $branch =~ ^task/Z[0-9]{3}$ ]]
path=".worktrees/${branch#task/}"
[[ $(git -C "$path" branch --show-current) == "$branch" && $(git -C "$path" rev-parse HEAD) == "$sha" ]]
[[ -z $(git -C "$path" status --porcelain) ]]
git fetch origin main
git merge-base --is-ancestor "$sha" origin/main
git merge --ff-only origin/main
remote=$(git ls-remote --heads origin "refs/heads/$branch")
if [[ -n $remote ]]; then
  [[ ${remote%%[[:space:]]*} == "$sha" ]]
  git push origin --delete "$branch"
fi
git worktree remove "$path"
git branch -d "$branch"
