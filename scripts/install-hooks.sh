#!/bin/sh
set -eu
common=$(git rev-parse --path-format=absolute --git-common-dir)
dest="$common/zelo-hooks"
current=$(git config --get core.hooksPath || :)
if [ -n "$current" ] && [ "$current" != "$dest" ]; then
  echo "Já existe core.hooksPath: $current. Revise antes de instalar." >&2
  exit 1
fi
mkdir -p "$dest"
for hook in pre-commit pre-merge-commit pre-push; do
  install -m 755 .githooks/guard "$dest/$hook"
done
git config --local core.hooksPath "$dest"
