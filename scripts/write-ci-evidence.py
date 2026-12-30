#!/usr/bin/env python3
"""Emit counts and fixed outcomes only; never copy test names or messages."""
import glob
import os
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def fail(message):
    print(f"evidence_error={message}")
    raise SystemExit(1)


def outcome(value):
    return value if value in {"success", "failure", "cancelled", "skipped"} else "invalid"


def counts(paths):
    tests = failures = errors = skipped = 0
    found = False
    for path in paths:
        found = True
        try:
            root = ET.parse(path).getroot()
        except (ET.ParseError, OSError):
            return None
        suites = [root] if root.tag == "testsuite" else root.findall(".//testsuite")
        if not suites:
            return None
        for suite in suites:
            try:
                tests += int(suite.attrib["tests"])
                failures += int(suite.attrib.get("failures", "0"))
                errors += int(suite.attrib.get("errors", "0"))
                skipped += int(suite.attrib.get("skipped", "0"))
            except (KeyError, ValueError):
                return None
    return (tests, failures, errors, skipped) if found else None


def report_line(name, state, matches):
    values = counts(matches)
    if values is None:
        global blocked
        blocked = True
        report_state = "not-run" if state == "skipped" or state.startswith("skipped-") or state == "not-run" else "missing-or-invalid"
        return f"{name}={state} report={report_state} BLOCKED"
    tests, failures, errors, skipped = values
    if state != "success" or tests == 0 or failures > 0 or errors > 0 or skipped > 0:
        blocked = True
        reason = "zero-tests" if tests == 0 else "failure-or-skip" if failures > 0 or errors > 0 or skipped > 0 else "gate-outcome"
        return f"{name}={state} tests={tests} failures={failures} errors={errors} skipped={skipped} BLOCKED({reason})"
    return f"{name}={state} tests={tests} failures={failures} errors={errors} skipped={skipped}"


if len(sys.argv) != 9:
    fail("usage")
api, run_root, compile_state, unit_state, lint_state, assemble_state, install_state, android_state = sys.argv[1:]
if api not in {"31", "35"}:
    fail("api_invalid")
for value in (compile_state, unit_state, lint_state, assemble_state, install_state, android_state):
    if outcome(value) == "invalid":
        fail("outcome_invalid")
compile_state, unit_state, lint_state, assemble_state, install_state, android_state = map(
    outcome, (compile_state, unit_state, lint_state, assemble_state, install_state, android_state)
)
root = Path(run_root)
workspace = Path(os.environ.get("CI_EVIDENCE_WORKSPACE", "."))
blocked = False
status = {"instrumented": "not-run", "maestro": "not-run"}
status_file = root / "zelo-status.txt"
if status_file.is_file():
    for line in status_file.read_text(errors="replace").splitlines():
        key, sep, value = line.partition("=")
        allowed_status = {"not-run", "success", "failure", "skipped-instrumented-failure",
                          "not-configured", "install-failure", "maestro-failure", "preflight-failure"}
        if sep and key in status and value in allowed_status:
            status[key] = value

print(f"api={api}")
for name, state in (("compile", compile_state), ("maestro_install", install_state), ("android_executor", android_state), ("assemble", assemble_state)):
    if state != "success":
        blocked = True
        print(f"{name}={state} BLOCKED")
    else:
        print(f"{name}={state}")
print(report_line("unit", unit_state, glob.glob(str(workspace / "app/build/test-results/testDebugUnitTest/TEST-*.xml"))))
lint_report = workspace / "app/build/intermediates/lint_intermediate_text_report/debug/lintReportDebug/lint-results-debug.txt"
lint_counts = None
if lint_report.is_file():
    match = re.search(r"(\d+) errors?, (\d+) warnings?", lint_report.read_text(errors="replace"))
    if match:
        lint_counts = match.groups()
if lint_counts is None:
    blocked = True
    report_state = "not-run" if lint_state == "skipped" else "missing-or-invalid"
    print(f"lint={lint_state} counts={report_state} BLOCKED")
else:
    if lint_state != "success" or int(lint_counts[0]) > 0:
        blocked = True
        print(f"lint={lint_state} errors={lint_counts[0]} warnings={lint_counts[1]} BLOCKED")
    else:
        print(f"lint={lint_state} errors={lint_counts[0]} warnings={lint_counts[1]}" if lint_counts else f"lint={lint_state} counts=unavailable")
print(report_line("instrumented", status["instrumented"], glob.glob(str(root / "androidTest-results/**/TEST-*.xml"), recursive=True)))
print(report_line("maestro", status["maestro"], glob.glob(str(root / "maestro-private/maestro-report.xml"))))
# A BLOCKED summary is still a valid, sanitized artifact. The workflow decides
# the job outcome after preserving it; nonzero here is reserved for generation errors.
