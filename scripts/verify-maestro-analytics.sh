#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 || ! -s "$1" ]]; then
  echo "usage: $0 <verified-maestro-cli.jar>" >&2
  exit 2
fi
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
javap -classpath "$1" -c -p maestro.cli.analytics.Analytics >"$tmp"
python3 - "$tmp" <<'PY'
import sys
import re
text = open(sys.argv[1], encoding="utf-8").read()
def method(header, next_header):
    start = text.find(header)
    end = text.find(next_header, start + len(header))
    if start < 0 or end < 0:
        raise SystemExit("Maestro analytics method missing")
    return text[start:end]
env = method("private final boolean getAnalyticsDisabledWithEnvVar();", "public final boolean getHasRunBefore();")
if "MAESTRO_CLI_NO_ANALYTICS" not in env or not re.search(
    r"System\.getenv.*?ifnull\s+\d+.*?iconst_1.*?goto\s+\d+.*?iconst_0.*?ireturn",
    env,
    re.S,
):
    raise SystemExit("Maestro opt-out environment guard not verified")
dispatch = method("private static final boolean eventDispatcher$lambda$2();", "public static final void access$identifyUserIfNeeded")
if not re.search(
    r"AnalyticsState\.getEnabled.*?ifeq\s+\d+.*?"
    r"getAnalyticsDisabledWithEnvVar.*?ifne\s+\d+.*?"
    r"iconst_1.*?goto\s+\d+.*?iconst_0.*?ireturn",
    dispatch,
    re.S,
):
    raise SystemExit("Maestro telemetry dispatch opt-out guard not verified")
PY
echo "PASS: verified Maestro bytecode disables analytics dispatch when the env var is present"
