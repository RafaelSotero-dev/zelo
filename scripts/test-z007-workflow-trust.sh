#!/usr/bin/env bash
set -Eeuo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$repo/.github/workflows/z007-reboot-proof.yml" "$repo/scripts/validate-z007-proof.sh" <<'PY'
import copy, hashlib, os, pathlib, re, subprocess, sys, tempfile, yaml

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
        def flatten(x):
            if isinstance(x, dict):
                for k, v in x.items(): yield from flatten(k); yield from flatten(v)
            elif isinstance(x, list):
                for v in x: yield from flatten(v)
            elif isinstance(x, str): yield x
        if set(d["jobs"]) != {"authorize", "reboot"} or d.get("permissions") != {"contents": "read"}:
            return False
        if set(d) != {"name", True, "permissions", "concurrency", "jobs"}: return False
        if d["name"] != "Z007 reboot proof (manual)" or d["permissions"] != {"contents": "read"}: return False
        if d["concurrency"] != {"group": "z007-reboot-proof-${{ inputs.sha }}", "cancel-in-progress": False}: return False
        dispatch = d[True]
        if set(dispatch) != {"workflow_dispatch"}: return False
        if dispatch["workflow_dispatch"] != {"inputs": {
            "branch":{"description":"Authorized task branch","required":True,"type":"string"},
            "sha":{"description":"Full commit SHA at the branch HEAD","required":True,"type":"string"}}}: return False
        if any(re.search(r"\$\{\{\s*secrets\.", s) for s in flatten(d)): return False
        if any("upload-artifact" in s or "run-admin-process-restart-test.sh" in s or
               "pull_request_target" in s or "self-hosted" in s or "target/" in s for s in flatten(d)): return False
        if any("permissions" in job for job in d["jobs"].values()): return False
        if any(job.get("runs-on") != "ubuntu-latest" for job in d["jobs"].values()): return False
        if set(d["jobs"]["authorize"]) != {"runs-on", "outputs", "steps"}: return False
        if set(d["jobs"]["reboot"]) != {"needs", "runs-on", "timeout-minutes", "strategy", "steps"}: return False
        if d["jobs"]["reboot"].get("needs") != "authorize": return False
        if d["jobs"]["reboot"].get("timeout-minutes") != 45: return False
        if d["jobs"]["reboot"].get("strategy") != {"fail-fast": False, "max-parallel": 1, "matrix": {"api": [31, 35]}}: return False
        if d["jobs"]["authorize"].get("outputs") != {"sha": "${{ steps.validate.outputs.sha }}"}: return False
        def checkout_step(job):
            cs = [s for s in jobsteps(job) if str(s.get("uses", "")).startswith("actions/checkout@")]
            return len(cs) == 1 and cs[0].get("uses") == "actions/checkout@11d5960a326750d5838078e36cf38b85af677262" and \
                cs[0].get("with", {}).get("ref") == "${{ github.sha }}" and \
                cs[0]["with"].get("path") == "trusted" and cs[0]["with"].get("persist-credentials") is False
        auth_steps = jobsteps("authorize")
        reboot_steps = jobsteps("reboot")
        if len(auth_steps) != 2 or len(reboot_steps) != 6: return False
        expected_step_keys = [
            {"uses", "with"},
            {"name", "id", "shell", "working-directory", "env", "run"},
        ]
        if any(set(s) != keys for s, keys in zip(auth_steps, expected_step_keys)): return False
        expected_reboot_keys = [
            {"name", "uses", "with"},
            {"name", "working-directory", "env", "run"},
            {"uses", "with"},
            {"uses", "with"},
            {"name", "env", "run"},
            {"name", "working-directory", "env", "run"},
        ]
        if any(set(s) != keys for s, keys in zip(reboot_steps, expected_reboot_keys)): return False
        if not checkout_step("authorize") or not checkout_step("reboot"): return False
        checkout_with = {"ref":"${{ github.sha }}", "path":"trusted", "fetch-depth":0, "persist-credentials":False}
        if auth_steps[0].get("with") != checkout_with or reboot_steps[0].get("with") != checkout_with: return False
        if auth_steps[1].get("id") != "validate" or auth_steps[1].get("shell") != "bash": return False
        if auth_steps[1].get("env") != {
            "REQUEST_BRANCH":"${{ inputs.branch }}", "REQUEST_SHA":"${{ inputs.sha }}",
            "EVENT_REF":"${{ github.ref }}", "EVENT_SHA":"${{ github.sha }}"}: return False
        if reboot_steps[1].get("env") != {
            "EXPECTED_SHA":"${{ needs.authorize.outputs.sha }}", "EVENT_SHA":"${{ github.sha }}"}: return False
        if reboot_steps[2].get("with") != {"distribution":"temurin", "java-version":"17.0.13+11"}: return False
        if reboot_steps[3].get("with") != {"cmdline-tools-version":"12266719", "packages":"platform-tools"}: return False
        if reboot_steps[4].get("env") != {"API":"${{ matrix.api }}"}: return False
        if reboot_steps[5].get("env") != {
            "API":"${{ matrix.api }}", "EXPECTED_SHA":"${{ needs.authorize.outputs.sha }}",
            "ANDROID_CMDLINE_TOOLS":"latest",
            "ZELO_ADMIN_TEST_ROOT":"${{ runner.temp }}/z007-reboot-${{ matrix.api }}-${{ github.run_id }}"}: return False
        if auth_steps[1].get("name") != "Validate authorization and exact remote HEAD": return False
        if [s.get("name") for s in reboot_steps[1:]] != [
            "Confirm checkout identity", None, None,
            "Install pinned SDK packages", "Run destructive process/reboot harness"
        ]: return False
        allowed_actions = {
            "authorize": ["actions/checkout@11d5960a326750d5838078e36cf38b85af677262"],
            "reboot": [
                "actions/checkout@11d5960a326750d5838078e36cf38b85af677262",
                "actions/setup-java@cf277c60eb25467037889841efdb72551f06f6c3",
                "android-actions/setup-android@9fc6c4e9069bf8d3d10b2204b1fb8f6ef7065407",
            ],
        }
        for job in ("authorize", "reboot"):
            actions = [s["uses"] for s in jobsteps(job) if "uses" in s]
            if actions != allowed_actions[job]: return False
        approved_run_hashes = {
            ("authorize", "Validate authorization and exact remote HEAD"): "029d5285b1d3ba0e9fae57fbd7668a21404358b09d19cce528cc2d2604c28dfa",
            ("reboot", "Confirm checkout identity"): "354a18710431adba4efa7468d29f6ee82264eec833ccd311425e22d585021b67",
            ("reboot", "Install pinned SDK packages"): "42a39d4da3fbd9859077d243f256ccf054dd3eaf54cdd9b1ffe6a442a004de4c",
            ("reboot", "Run destructive process/reboot harness"): "c6407d90e79fb98d7838cdb2e5fb788fb7d855e0ea52868a5a762a2d740aef0a",
        }
        for (job, name), digest in approved_run_hashes.items():
            if hashlib.sha256(named(job, name).get("run", "").encode()).hexdigest() != digest: return False
        auth = named("authorize", "Validate authorization and exact remote HEAD")
        confirm = named("reboot", "Confirm checkout identity")
        pending = named("reboot", "Run destructive process/reboot harness")
        return \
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
    lambda d: d["jobs"]["reboot"]["steps"].append({"name":"Untrusted target", "run":"target/script"}),
    lambda d: d["jobs"]["reboot"]["steps"].append({"name":"Artifact", "uses":"actions/upload-artifact@deadbeef"}),
    lambda d: d["jobs"]["reboot"]["steps"][-1].update(env={"TOKEN":"${{ secrets.TOKEN }}"}),
    lambda d: next(s for s in d["jobs"]["authorize"]["steps"] if str(s.get("uses","")).startswith("actions/checkout@"))["with"].update(ref="refs/heads/task/Z007"),
    lambda d: next(s for s in d["jobs"]["reboot"]["steps"] if s.get("name") == "Run destructive process/reboot harness").update(**{"continue-on-error": True}),
    lambda d: d["jobs"]["reboot"].update(**{"continue-on-error": True}),
    lambda d: next(s for s in d["jobs"]["authorize"]["steps"] if s.get("name") == "Validate authorization and exact remote HEAD").update(**{"if": "false"}),
    lambda d: next(s for s in d["jobs"]["reboot"]["steps"] if s.get("name") == "Run destructive process/reboot harness").update(**{"if": "always()"}),
    lambda d: d["jobs"]["reboot"].update(needs=[]),
    lambda d: d["jobs"]["authorize"].update(outputs={"sha":"${{ steps.validate.outputs.sha }}", "status":"${{ job.status }}"}),
    lambda d: d.update(defaults={"run":{"shell":"bash"}}),
    lambda d: d["jobs"]["reboot"]["steps"][-1]["env"].update(STATUS="${{ job.status }}"),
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
print("PASS: allowlisted workflow structure, extracted trusted scripts, target not executed, PENDING fails")
PY
