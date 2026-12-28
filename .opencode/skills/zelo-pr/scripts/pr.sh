#!/usr/bin/env bash
set -euo pipefail
action=${1:?abrir ou integrar}
sha=${2:?SHA completo do PASS}
branch=$(git branch --show-current)
repo=RafaelSotero-dev/zelo
fail() { echo "Zelo: $*" >&2; exit 1; }

validate() {
  [[ $branch =~ ^task/Z[0-9]{3}$ ]] || fail "branch inválida"
  common=$(git rev-parse --path-format=absolute --git-common-dir)
  [[ $PWD == "${common%/.git}/.worktrees/${branch#task/}" ]] || fail "worktree incorreta"
  [[ $(git rev-parse HEAD) == "$sha" && $(git branch --show-current) == "$branch" ]] || fail "HEAD mudou"
  [[ -z $(git status --porcelain) ]] || fail "árvore suja"
  [[ $(git remote get-url origin) =~ ^(https://github.com/|git@github.com:)RafaelSotero-dev/zelo(\.git)?$ ]] || fail "origin inesperado"
  git fetch origin main "$branch"
  [[ $(git rev-parse "origin/$branch") == "$sha" ]] || fail "branch remota divergente"
  git merge-base --is-ancestor origin/main "$sha" || fail "atualize a base e repita o QA"
  gh api "repos/$repo/commits/$sha/status" --jq '.statuses[] | select(.context=="Zelo QA") | .state' |
    grep -qx success || fail "sem PASS remoto do QA"
}

validate
case "$action" in
  abrir)
    title=${3:?título}
    evidence=${4:?evidências}
    url=$(gh pr list -R "$repo" --base main --head "$branch" --state open --json url,isCrossRepository --jq '.[] | select(.isCrossRepository==false) | .url')
    if [[ -n $url ]]; then
      echo "$url"
    else
      gh pr create -R "$repo" --base main --head "$branch" --title "$title" --body "QA: PASS $sha

$evidence"
    fi
    ;;
  integrar)
    number=${3:?número do PR}
    [[ $number =~ ^[0-9]+$ ]] || fail "PR inválido"
    gh pr checks "$number" -R "$repo" --watch --interval 5
    validate
    gh pr view "$number" -R "$repo" --json state,isDraft,isCrossRepository,baseRefName,headRefName,headRefOid,mergeStateStatus |
      jq -e --arg sha "$sha" --arg branch "$branch" '
        .state=="OPEN" and (.isDraft|not) and (.isCrossRepository|not) and .baseRefName=="main"
        and .headRefName==$branch and .headRefOid==$sha and .mergeStateStatus=="CLEAN"' ||
      fail "PR não está pronto ou não corresponde à task"
    gh pr checks "$number" -R "$repo" --json bucket,name |
      jq -e 'any(.[]; .name=="Zelo bootstrap") and all(.[]; .bucket=="pass")' || fail "gates incompletos"
    gh pr merge "$number" -R "$repo" --merge --match-head-commit "$sha"
    ;;
  *) fail "use abrir ou integrar" ;;
esac
