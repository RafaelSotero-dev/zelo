#!/usr/bin/env python3
import pathlib
import os
import subprocess
import tempfile

repo = pathlib.Path(__file__).resolve().parent.parent
writer = repo / "scripts/write-ci-evidence.py"
marker = "PRIVATE_SYNTHETIC_CASE_AND_MESSAGE"


def invoke(work, root, overrides=None, make_output_parent=True):
    args = ["31", str(root), "success", "success", "success", "success", "success", "success"]
    if overrides:
        args = overrides
    output = work / "evidence" / "result.txt"
    if make_output_parent:
        output.parent.mkdir(parents=True, exist_ok=True)
    try:
        with output.open("w", encoding="utf-8") as stream:
            result = subprocess.run([str(writer), *args], text=True, stdout=stream, stderr=subprocess.PIPE, cwd=work)
    except OSError as exc:
        # Deliberately omit exception text: it may contain a path or private data.
        return 125, "", "artifact-open-failure"
    stdout = output.read_text(encoding="utf-8") if output.exists() else ""
    combined = stdout + result.stderr
    assert marker not in combined, combined
    return result.returncode, stdout, result.stderr


def status(root, instrumented="success", maestro="success"):
    (root / "zelo-status.txt").write_text(f"instrumented={instrumented}\nmaestro={maestro}\n", encoding="utf-8")


with tempfile.TemporaryDirectory(prefix="zelo-evidence-test-") as temp:
    work = pathlib.Path(temp) / "work"
    work.mkdir()
    root = work / "run"
    instrumented = root / "androidTest-results/connected/debug/TEST-instrumented.xml"
    maestro = root / "maestro-private/maestro-report.xml"
    unit = work / "app/build/test-results/testDebugUnitTest/TEST-unit.xml"
    lint = work / "app/build/intermediates/lint_intermediate_text_report/debug/lintReportDebug/lint-results-debug.txt"
    for path in (instrumented, maestro, unit, lint):
        path.parent.mkdir(parents=True, exist_ok=True)
    status(root)
    unit.write_text(f'<testsuite tests="3" failures="0" errors="0" skipped="0"><testcase name="{marker}"/></testsuite>', encoding="utf-8")
    instrumented.write_text('<testsuite tests="31" failures="0" errors="0" skipped="0"/>', encoding="utf-8")
    maestro.write_text('<testsuite tests="1" failures="0" errors="0" skipped="0"/>', encoding="utf-8")
    lint.write_text("0 errors, 2 warnings\n", encoding="utf-8")
    rc, out, err = invoke(work, root)
    assert rc == 0 and not err, (rc, out, err)
    for expected in (
        "unit=success tests=3 failures=0 errors=0 skipped=0",
        "lint=success errors=0 warnings=2",
        "instrumented=success tests=31 failures=0 errors=0 skipped=0",
        "maestro=success tests=1 failures=0 errors=0 skipped=0",
    ):
        assert expected in out, out

    # Keep unit-report and lint regressions covered independently from device reports.
    unit_cases = (
        ("missing", None, "report=missing-or-invalid"),
        ("zero", '<testsuite tests="0" failures="0" errors="0" skipped="0"/>', "BLOCKED(zero-tests)"),
        ("failure", f'<testsuite tests="2" failures="1" errors="0" skipped="0"><failure>{marker}</failure></testsuite>', "BLOCKED(failure-or-skip)"),
        ("skip", '<testsuite tests="2" failures="0" errors="0" skipped="1"/>', "BLOCKED(failure-or-skip)"),
    )
    for case, xml, expected in unit_cases:
        unit.write_text(xml, encoding="utf-8") if xml is not None else unit.unlink(missing_ok=True)
        rc, out, err = invoke(work, root)
        assert rc == 0 and expected in out and "unit=" in out, (case, rc, out, err)
        assert marker not in out + err
    unit.write_text('<testsuite tests="1" failures="0" errors="0" skipped="0"/>', encoding="utf-8")
    lint.write_text(f"1 error, 0 warnings {marker}\n", encoding="utf-8")
    rc, out, err = invoke(work, root)
    assert rc == 0 and "lint=success errors=1 warnings=0 BLOCKED" in out, (rc, out, err)
    assert marker not in out + err
    lint.write_text("0 errors, 2 warnings\n", encoding="utf-8")

    # Independently exercise instrumented and Maestro reports against every bad report shape.
    bad_reports = (
        ("missing", None, "report=missing-or-invalid"),
        ("zero", '<testsuite tests="0" failures="0" errors="0" skipped="0"/>', "BLOCKED(zero-tests)"),
        ("failure", f'<testsuite tests="2" failures="1" errors="0" skipped="0"><failure message="{marker}"/></testsuite>', "BLOCKED(failure-or-skip)"),
        ("skip", '<testsuite tests="2" failures="0" errors="0" skipped="1"/>', "BLOCKED(failure-or-skip)"),
        ("malformed", f'<testsuite tests="2"><failure>{marker}', "report=missing-or-invalid"),
    )
    for target_name, target in (("instrumented", instrumented), ("maestro", maestro)):
        for case, xml, expected in bad_reports:
            other = maestro if target_name == "instrumented" else instrumented
            target.write_text(xml, encoding="utf-8") if xml is not None else target.unlink(missing_ok=True)
            other.write_text('<testsuite tests="1" failures="0" errors="0" skipped="0"/>', encoding="utf-8")
            status(root)
            rc, out, err = invoke(work, root)
            assert rc == 0 and expected in out, (target_name, case, rc, out, err)
            assert marker not in out + err
        target.write_text('<testsuite tests="1" failures="0" errors="0" skipped="0"/>', encoding="utf-8")

    # State not run is blocking even if an unrelated valid XML report exists.
    for key, report in (("instrumented", instrumented), ("maestro", maestro)):
        status(root, **({"instrumented": "not-run"} if key == "instrumented" else {"maestro": "not-run"}))
        rc, out, _ = invoke(work, root)
        assert rc == 0 and f"{key}=not-run" in out and "BLOCKED" in out, out
        status(root)
        report.write_text('<testsuite tests="1" failures="0" errors="0" skipped="0"/>', encoding="utf-8")

    # Invalid/failed generator inputs must fail closed and never disclose XML content.
    for label, args in (
        ("compile-failure", ["31", str(root), "failure", "success", "success", "success", "success", "success"]),
        ("unit-skipped", ["31", str(root), "success", "skipped", "success", "success", "success", "success"]),
    ):
        rc, out, err = invoke(work, root, args)
        assert rc == 0 and "BLOCKED" in out, (label, rc, out, err)
    (work / "evidence/result.txt").unlink(missing_ok=True)
    (work / "evidence").rmdir()
    rc, out, err = invoke(work, root, make_output_parent=False)
    assert rc == 125 and out == "" and err == "artifact-open-failure", (rc, out, err)

    # Exercise the exact publisher used by CI: a valid BLOCKED report survives,
    # while a genuine writer/generation error removes any partial artifact.
    publisher = repo / "scripts/publish-ci-evidence.sh"
    artifact = work / "publisher-evidence.txt"
    publisher_args = ["31", str(root), "success", "success", "success", "success", "success", "success", str(artifact)]
    status(root, instrumented="not-run")
    env = {**os.environ, "CI_EVIDENCE_WORKSPACE": str(work)}
    result = subprocess.run([str(publisher), *publisher_args], text=True, capture_output=True, cwd=repo, env=env)
    assert result.returncode != 0 and artifact.is_file() and "BLOCKED" in artifact.read_text(), (result, artifact)
    bad_args = ["invalid-api", str(root), "success", "success", "success", "success", "success", "success", str(artifact)]
    result = subprocess.run([str(publisher), *bad_args], text=True, capture_output=True, cwd=repo, env=env)
    assert result.returncode != 0 and not artifact.exists(), result
    status(root)
    result = subprocess.run([str(publisher), *publisher_args], text=True, capture_output=True, cwd=repo, env=env)
    assert result.returncode == 0 and artifact.is_file() and "BLOCKED" not in artifact.read_text(), result
    workflow = (repo / ".github/workflows/ci.yml").read_text(encoding="utf-8")
    assert "scripts/publish-ci-evidence.sh" in workflow
    assert "if-no-files-found: error" in workflow

print("PASS: independent instrumented/Maestro missing, zero, failure, skip, malformed and not-run cases; fail-closed artifact and sanitization")
