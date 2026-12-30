#!/usr/bin/env python3
import pathlib
import subprocess
import tempfile

repo = pathlib.Path(__file__).resolve().parent.parent
writer = repo / "scripts/write-ci-evidence.py"
with tempfile.TemporaryDirectory(prefix="zelo-evidence-test-") as temp:
    work = pathlib.Path(temp) / "work"
    work.mkdir()
    root = work / "run"
    (root / "androidTest-results/connected/debug").mkdir(parents=True)
    (root / "maestro-private").mkdir(parents=True)
    unit = work / "app/build/test-results/testDebugUnitTest/TEST-synthetic.xml"
    lint = work / "app/build/intermediates/lint_intermediate_text_report/debug/lintReportDebug/lint-results-debug.txt"
    status = root / "zelo-status.txt"
    try:
        unit.parent.mkdir(parents=True, exist_ok=True)
        unit.write_text(
            '<testsuite tests="3" failures="0" errors="0" skipped="0">'
            '<testcase name="SYNTHETIC_PRIVATE_CASE"/></testsuite>'
        )
        (root / "androidTest-results/connected/debug/TEST-instrumented.xml").write_text(
            '<testsuite tests="31" failures="0" errors="0" skipped="0"/>'
        )
        (root / "maestro-private/maestro-report.xml").write_text(
            '<testsuite tests="1" failures="0" errors="0" skipped="0"/>'
        )
        lint.parent.mkdir(parents=True, exist_ok=True)
        lint.write_text("0 errors, 2 warnings\n")
        status.write_text("instrumented=success\nmaestro=success\n")
        args = ["31", str(root), "success", "success", "success", "success", "success", "success"]
        result = subprocess.run([str(writer), *args], text=True, capture_output=True, cwd=work)
        assert result.returncode == 0, result.stdout
        for expected in (
            "unit=success tests=3 failures=0 errors=0 skipped=0",
            "lint=success errors=0 warnings=2",
            "instrumented=success tests=31 failures=0 errors=0 skipped=0",
            "maestro=success tests=1 failures=0 errors=0 skipped=0",
        ):
            assert expected in result.stdout, result.stdout
        assert "SYNTHETIC_PRIVATE_CASE" not in result.stdout + result.stderr

        unit.unlink()
        result = subprocess.run([str(writer), *args], text=True, capture_output=True, cwd=work)
        assert result.returncode != 0
        assert "unit=success report=missing-or-invalid BLOCKED" in result.stdout
        assert "SYNTHETIC_PRIVATE" not in result.stdout + result.stderr

        unit.write_text('<testsuite tests="0" failures="0" errors="0" skipped="0"/>')
        result = subprocess.run([str(writer), *args], text=True, capture_output=True, cwd=work)
        assert result.returncode != 0
        assert "unit=success tests=0 failures=0 errors=0 skipped=0 BLOCKED(zero-tests)" in result.stdout
        unit.write_text('<testsuite tests="2" failures="1" errors="0" skipped="0"/>')
        result = subprocess.run([str(writer), *args], text=True, capture_output=True, cwd=work)
        assert result.returncode != 0
        assert "tests=2 failures=1 errors=0 skipped=0 BLOCKED(failure-or-skip)" in result.stdout
        unit.write_text('<testsuite tests="2" failures="0" errors="0" skipped="1"/>')
        result = subprocess.run([str(writer), *args], text=True, capture_output=True, cwd=work)
        assert result.returncode != 0
        assert "tests=2 failures=0 errors=0 skipped=1 BLOCKED(failure-or-skip)" in result.stdout
        unit.write_text('<testsuite tests="2" failures="0" errors="0" skipped="0"/>')
        lint.write_text("1 error, 0 warnings\n")
        result = subprocess.run([str(writer), *args], text=True, capture_output=True, cwd=work)
        assert result.returncode != 0
        assert "lint=success errors=1 warnings=0 BLOCKED" in result.stdout
    finally:
        unit.unlink(missing_ok=True)
        lint.unlink(missing_ok=True)
print("PASS: sanitized per-gate counts, no XML names, missing/zero test reports BLOCK")
