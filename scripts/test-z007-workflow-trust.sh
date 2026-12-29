#!/usr/bin/env bash
set -Eeuo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$repo/.github/workflows/z007-reboot-proof.yml" "$repo/scripts/validate-z007-proof.sh" <<'PY'
import copy, os, pathlib, subprocess, sys, tempfile, yaml

workflow_path, validator_source = sys.argv[1:]
raw = pathlib.Path(workflow_path).read_text()
doc = yaml.safe_load(raw)

def steps_for(job):
    return doc["jobs"][job]["steps"]

def step_named(job, name):
    return next(s for s in steps_for(job) if s.get("name") == name)

def checkout_is_trusted(job):
    checks = [s for s in steps_for(job) if str(s.get("uses", "")).startswith("actions/checkout@")]
    return len(checks) == 1 and checks[0].get("with", {}).get("ref") == "${{ github.sha }}" and \
        checks[0]["with"].get("path") == "trusted" and checks[0]["with"].get("persist-credentials") is False

def structurally_safe(d):
    try:
        def jobsteps(job): return d["jobs"][job]["steps"]
        def named(job, name): return next(s for s in jobsteps(job) if s.get("name") == name)
        def checkout(job):
            cs = [s for s in jobsteps(job) if str(s.get("uses", "")).startswith("actions/checkout@")]
            return len(cs) == 1 and cs[0].get("with", {}).get("ref") == "${{ github.sha }}" and \
                cs[0]["with"].get("path") == "trusted" and cs[0]["with"].get("persist-credentials") is False
        auth = named("authorize", "Validate authorization and exact remote HEAD")
        confirm = named("reboot", "Confirm checkout identity")
        pending = named("reboot", "Run destructive process/reboot harness")
        return checkout("authorize") and checkout("reboot") and \
            auth.get("working-directory") == "trusted" and confirm.get("working-directory") == "trusted" and \
            pending.get("working-directory") == "trusted" and \
            "scripts/validate-z007-proof.sh" in auth.get("run", "") and \
            "scripts/validate-z007-proof.sh" in confirm.get("run", "") and \
            "scripts/run-admin-process-restart-test.sh" not in pending.get("run", "") and \
            pending.get("run", "").rstrip().endswith("exit 1") and "remote proof PENDING" in pending.get("run", "")
    except (KeyError, StopIteration, TypeError):
        return False

assert structurally_safe(doc), "workflow does not bind trusted checkout, validator cwd and unconditional PENDING"
# Negative mutations prove the assertions fail closed.
for index, mutate in enumerate((
    lambda d: next(s for s in d["jobs"]["reboot"]["steps"] if str(s.get("uses","")).startswith("actions/checkout@"))["with"].update(path="target"),
    lambda d: next(s for s in d["jobs"]["reboot"]["steps"] if s.get("name") == "Confirm checkout identity").update(**{"working-directory": "target"}),
    lambda d: next(s for s in d["jobs"]["authorize"]["steps"] if str(s.get("uses","")).startswith("actions/checkout@"))["with"].update(ref="${{ needs.authorize.outputs.sha }}"),
    lambda d: next(s for s in d["jobs"]["reboot"]["steps"] if s.get("name") == "Run destructive process/reboot harness").update(run="echo PENDING; exit 0"),
)):
    altered = copy.deepcopy(doc)
    mutate(altered)
    assert not structurally_safe(altered), f"negative workflow mutation {index} escaped structural test"

with tempfile.TemporaryDirectory(prefix="z019-workflow-trust-") as td:
    workspace = pathlib.Path(td) / "workspace"
    trusted = workspace / "trusted"
    target = workspace / "target"
    trusted.mkdir(parents=True); target.mkdir()
    (trusted / "scripts").mkdir()
    validator = trusted / "scripts/validate-z007-proof.sh"
    validator.write_text(pathlib.Path(validator_source).read_text())
    validator.chmod(0o755)
    marker = pathlib.Path(td) / "task-script-ran"
    evil = target / "scripts"; evil.mkdir()
    (evil / "validate-z007-proof.sh").write_text(f"#!/usr/bin/env bash\ntouch {marker}\nexit 0\n")
    (evil / "run-admin-process-restart-test.sh").write_text(f"#!/usr/bin/env bash\ntouch {marker}\nexit 0\n")

    def git(cwd, *args):
        return subprocess.check_output(["git", "-C", str(cwd), *args], text=True).strip()
    origin = pathlib.Path(td) / "origin.git"
    subprocess.run(["git", "init", "--bare", str(origin)], check=True, stdout=subprocess.DEVNULL)
    git(trusted, "init", "-q")
    git(trusted, "config", "user.name", "fixture")
    git(trusted, "config", "user.email", "fixture@example.invalid")
    (trusted / "fixture").write_text("main\n")
    git(trusted, "add", "fixture"); git(trusted, "commit", "-qm", "main")
    main = git(trusted, "rev-parse", "HEAD")
    git(trusted, "branch", "main", main)
    (trusted / "fixture").write_text("task\n")
    git(trusted, "commit", "-qam", "task")
    task = git(trusted, "rev-parse", "HEAD")
    git(trusted, "branch", "-M", "task/Z007")
    git(trusted, "remote", "add", "origin", str(origin))
    git(trusted, "push", "-q", "origin", "refs/heads/main:refs/heads/main")
    git(trusted, "push", "-q", "origin", "refs/heads/task/Z007:refs/heads/task/Z007")
    git(trusted, "fetch", "-q", "origin", "main:refs/remotes/origin/main")
    git(trusted, "checkout", "-q", "main")

    # Execute the actual YAML scripts with their actual working-directory layout.
    auth = step_named("authorize", "Validate authorization and exact remote HEAD")
    env = os.environ | {"REQUEST_BRANCH":"task/Z007", "REQUEST_SHA":task,
                       "EVENT_REF":"refs/heads/main", "EVENT_SHA":main,
                       "GITHUB_OUTPUT":str(pathlib.Path(td)/"outputs")}
    auth_run = subprocess.run(["bash", "-e", "-u", "-o", "pipefail", "-c", auth["run"]], cwd=trusted, env=env)
    assert auth_run.returncode == 0, "extracted authorize step failed in trusted checkout cwd"
    assert not marker.exists(), "task script ran during authorization"

    confirm = step_named("reboot", "Confirm checkout identity")
    confirm_env = env | {"EXPECTED_SHA":task, "EVENT_SHA":main}
    # The workflow confirm script is expected to fail closed if main advances; normal path validates.
    confirmed = subprocess.run(["bash", "-e", "-u", "-o", "pipefail", "-c", confirm["run"]], cwd=trusted, env=confirm_env)
    assert confirmed.returncode == 0, "extracted confirmation step failed in trusted checkout cwd"
    pending = step_named("reboot", "Run destructive process/reboot harness")
    pending_env = env | {"GITHUB_SHA":main}
    stopped = subprocess.run(["bash", "-e", "-u", "-o", "pipefail", "-c", pending["run"]], cwd=trusted, env=pending_env,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    assert stopped.returncode != 0 and "remote proof PENDING" in stopped.stdout, "PENDING step did not fail"
    assert not marker.exists(), "task-provided malicious script was executed"
print("PASS: semantic workflow binding, extracted scripts in trusted cwd, malicious target not executed, PENDING fails")
PY
