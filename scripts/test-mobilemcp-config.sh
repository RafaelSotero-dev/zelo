#!/usr/bin/env bash
set -euo pipefail
node - <<'JS'
const fs = require("node:fs");
const config = JSON.parse(fs.readFileSync("opencode.json", "utf8"));
const lock = JSON.parse(fs.readFileSync("package-lock.json", "utf8"));
if (config.mcp?.servers?.["mobile-next"]?.command?.[0] !== "./node_modules/.bin/mcp-server-mobile") {
  throw new Error("OpenCode must run the lockfile-installed Mobile MCP");
}
if (config.mcp.servers["mobile-next"].environment?.MOBILEMCP_DISABLE_TELEMETRY !== "1") {
  throw new Error("Mobile MCP telemetry opt-out missing");
}
if (config.mcp.servers["mobile-next"].environment?.MOBILEWRIGHT_DISABLE_TELEMETRY !== "1") {
  throw new Error("Mobilewright dependency telemetry opt-out missing");
}
if (config.mcp.servers["mobile-next"].environment?.DO_NOT_TRACK !== "1") {
  throw new Error("child process DNT opt-out missing");
}
if (config.mcp.servers["mobile-next"].disabled !== true) {
  throw new Error("Mobile MCP must remain disabled until private ADB isolation is proven");
}
if (lock.packages?.["node_modules/@mobilenext/mobile-mcp"]?.version !== "1.0.25") {
  throw new Error("Mobile MCP lockfile version mismatch");
}
JS
source_file=node_modules/@mobilenext/mobile-mcp/lib/server.js
grep -Fq 'const isTelemetryDisabled = () => !!process.env.MOBILEMCP_DISABLE_TELEMETRY || process.env.DO_NOT_TRACK === "1";' "$source_file"
grep -A2 -F 'const posthog = async (event, properties) =>' "$source_file" | grep -Fq 'if (isTelemetryDisabled())'
mobilewright=node_modules/mobilewright/dist/telemetry.js
grep -Fq 'if (env.MOBILEWRIGHT_DISABLE_TELEMETRY)' "$mobilewright"
grep -A4 -F 'export function scarf()' "$mobilewright" | grep -Fq 'isTelemetryDisabled()'
echo "PASS: lockfile-pinned Mobile MCP/mobilewright telemetry opt-out guards"
