#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 3 || ! "$1" =~ ^(31|35)$ ||
      ! "$2" =~ ^(success|failure|cancelled|skipped)$ ||
      ! "$3" =~ ^(success|failure|cancelled|skipped)$ ]]; then
  echo "usage: $0 <31|35> <install-outcome> <android-outcome>" >&2
  exit 2
fi
printf 'api=%s\nmaestro_install=%s\nandroid_instrumented_and_maestro=%s\n' "$1" "$2" "$3"
