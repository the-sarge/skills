"""Offline conformance cases for managed CI profiles. No API calls."""

import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parent / "assets"
MQ = HERE.parents[1] / "_shared/scripts/mq"


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


render = load("renderer", HERE / "render-pipeline.py")
A, B, C = [c * 40 for c in "abc"]


class Profile(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.call("git", "init", "-q", "-b", "main")
        self.call("git", "config", "user.email", "ci@example.invalid")
        self.call("git", "config", "user.name", "test")
        self.call("git", "commit", "--allow-empty", "-qm", "baseline")
        (self.root / ".github").mkdir()
        self.cfg = json.loads((ASSETS / "ci-pipeline.json").read_text())
        self.policy = self.root / ".github/merge-queue.pending.json"
        self.workflow = self.root / ".github/workflows/ci.yml"
        tasks = ["ci", "ci-macos", "check", "docs-check", "main-race", "main-macos", "main-windows"]
        (self.root / "Taskfile.yml").write_text(
            json.dumps({"version": "3", "tasks": {t: "echo ran-" + t for t in tasks}})
        )

    def call(self, *args, rc=0, env=None):
        proc = subprocess.run(args, cwd=self.root, env=env, text=True, capture_output=True)
        self.assertEqual(proc.returncode, rc, (args, proc.stdout[-1400:], proc.stderr[-800:]))
        return proc.stdout.strip()

    def generate(self, queue=False, split=False):
        if split:
            self.cfg["async"] = json.loads((ASSETS / "ci-pipeline.split.json").read_text())["async"]
        if queue:
            p = json.loads((ASSETS / "merge-queue.json").read_text())
            p["workflow_contract_run"] = "task validate-policy"
            p["placeholder_label"] = "ubuntu-latest"
            p["lanes"]["ci-required"]["runs_on"] = "ubuntu-latest"
            p["lanes"]["ci-macos"] = dict(self.cfg["required"]["ci-macos"], setup="unix")
            p["required_checks"].append("ci-macos")
            p["task_map"]["ci-macos"] = "task ci-macos"
            if split:
                p["post_merge_health"] = True
            self.policy.write_text(json.dumps(p))
            self.cfg.update(required="policy", go="1.27.5")
        (self.root / render.CONFIG).write_text(json.dumps(self.cfg))
        self.call("python3", HERE / "render-pipeline.py", ".", "--write")
        self.call("python3", HERE / "render-pipeline.py", ".")
        self.call("actionlint", *self.workflow.parent.glob("*.yml"))
        audit = self.call(HERE / "audit-ci.sh", ".")
        self.assertIn("Artifact-exchange edges: none", audit)
        self.assertIn("Routed job `ci-macos`", audit)
        self.assertIn("README.md docs/guides/*.md LICENSE", audit)
        jobs = json.loads(self.call("yq", "-o=json", ".jobs", self.workflow))
        for job in jobs.values():
            task = next(s for s in job["steps"] if s.get("name") == "Task")
            self.assertEqual(task["env"]["CI_HEAD_SHA"], "${{ github.sha }}")
            expected = "github.event.pull_request.base.sha"
            if queue:
                expected = "github.event.merge_group.base_sha || " + expected
            self.assertEqual(task["env"]["CI_BASE_SHA"], "${{ " + expected + " }}")

    def test_direct(self):
        self.generate()
        self.assertIn("needs.ci-required.outputs.ci-macos", self.workflow.read_text())
        self.assertFalse((self.workflow.parent / "main-ci.yml").exists())
        self.call("yq", "-i", 'del(.jobs."ci-macos".needs)', self.workflow)
        self.assertIn("CI-PIPELINE", self.call(HERE / "audit-ci.sh", ".", rc=3))

    def test_queue(self):
        self.generate(queue=True)
        self.call(MQ, "shape", self.workflow, "--policy", self.policy)
        self.assertNotIn("Trunk health", self.workflow.read_text())

    def test_split(self):
        self.generate(split=True)
        verify = self.workflow.parent / "verify-ci.yml"
        self.assertNotIn("write", verify.read_text())
        self.assertNotIn("report", verify.read_text())
        self.call("yq", "-i", '.permissions.contents = "write"', verify)
        self.assertIn("CI-PIPELINE", self.call(HERE / "audit-ci.sh", ".", rc=3))

    def test_existing_queue_bootstrap(self):
        self.generate(queue=True)
        self.policy = self.policy.rename(self.root / ".github/merge-queue.json")
        original = self.workflow.read_bytes()
        self.cfg["async"] = {"main-race": {"runs_on": "ubuntu-latest", "timeout_minutes": 30}}
        profile = self.root / render.CONFIG
        profile.write_text(json.dumps(self.cfg))
        generate = ["python3", HERE / "render-pipeline.py", ".", "--write"]
        self.call(*generate, rc=1)
        self.cfg["shadow"] = True
        profile.write_text(json.dumps(self.cfg))
        self.call(*generate)
        self.assertEqual(self.workflow.read_bytes(), original)
        reporter = self.workflow.with_name("main-ci.yml")
        self.assertTrue(reporter.is_file())
        self.call(HERE / "audit-ci.sh", ".")
        policy = json.loads(self.policy.read_text())
        policy["post_merge_health"] = True
        self.policy.write_text(json.dumps(policy))
        self.call(*generate, rc=1)
        del self.cfg["shadow"]
        profile.write_text(json.dumps(self.cfg))
        self.call(*generate)
        self.assertIn("Trunk health before", self.workflow.read_text())
        self.call(HERE / "audit-ci.sh", ".")

    def test_queue_split(self):
        self.generate(queue=True, split=True)
        original = self.workflow.read_text()
        self.assertIn("Trunk health before", original)
        self.assertIn("Trunk health after", original)
        for mutation in [
            'del(.jobs."ci-macos".needs)',
            'del(.jobs."ci-required".steps[-2].env.CI_HEAD_SHA)',
            '.jobs."ci-macos".runs-on = "ubuntu-latest"',
            'del(.jobs."ci-required".outputs)',
            'del(.jobs."ci-macos".steps[-1])',
            '.permissions.actions = "write"',
            '.jobs."ci-macos".steps[-2].run = "true"',
        ]:
            self.workflow.write_text(original)
            self.call("yq", "-i", mutation, self.workflow)
            self.call(MQ, "shape", self.workflow, "--policy", self.policy, rc=15)

    def test_group_receipt(self):
        # Use the executed policy for guard requirements even on a policy transition.
        script = """
        source "$1"
        ev_tmp=. mq_repo=o/r ev_id=1 ev_attempt=1 ev_want_event=$2 mq_evidence_merged_by=''
        gh_paginate() { body=$JOBS; MQ_ERR=ok; }
        ev_mismatch() { echo "mismatch $1"; }
        ev_pending() { echo "pending $1"; }
        ev_jobs '["ci-required"]' policy.json
        """
        base = ["Task", "Workflow contract", "Queue policy"]
        guards = ["Trunk health before", "Trunk health after"]

        def inspect(names, health=True, event="merge_group", result="success"):
            steps = [{"name": "Placeholder", "conclusion": "skipped"}]
            steps.extend({"name": n, "conclusion": result if n in guards else "success"} for n in names)
            job = dict(
                name="ci-required",
                conclusion="success",
                status="completed",
                run_attempt=1,
                completed_at="2026-01-01T00:00:00Z",
                steps=steps,
            )
            (self.root / "policy.json").write_text(json.dumps({"post_merge_health": True} if health else {}))
            return self.call(
                "bash", "-c", script, "test", MQ, event, env=dict(os.environ, JOBS=json.dumps([job]))
            )

        self.assertEqual(inspect(base, False), "")
        self.assertEqual(inspect(base, event="pull_request"), "")
        self.assertEqual(inspect(base + guards), "")
        for guard in guards:
            self.assertIn(guard + " missing", inspect(base + [g for g in guards if g != guard]))
            self.assertIn(guard + " appears", inspect(base + guards + [guard]))
        self.assertIn("mismatch", inspect(base + guards, result="skipped"))
        self.assertIn("pending", inspect(base + guards, result=None))

    def test_invalid_policy(self):
        self.generate(queue=True)
        original = self.workflow.read_bytes()
        policy = json.loads(self.policy.read_text())
        policy["lanes"]["ci-required"]["env"] = {"CI_HEAD_SHA": A}
        self.policy.write_text(json.dumps(policy))
        self.call("python3", HERE / "render-pipeline.py", ".", "--write", rc=1)
        del policy["lanes"]["ci-required"]["env"]
        policy["lanes"]["ci-macos"]["env"] = {"SPECIAL": "must-stay-off-light-runner"}
        self.policy.write_text(json.dumps(policy))
        self.call("python3", HERE / "render-pipeline.py", ".", "--write", rc=1)
        self.assertEqual(self.workflow.read_bytes(), original)

    def test_routes(self):
        self.generate()

        def commit(path):
            (self.root / path).write_text("change")
            self.call("git", "add", "-A")
            self.call("git", "commit", "-qm", "fixture")
            return self.call("git", "rev-parse", "HEAD")

        base = commit("base")
        docs = commit("README.md")
        out = self.root / "decision"
        env = dict(
            os.environ,
            CI_BASE_SHA=base,
            CI_HEAD_SHA=docs,
            GITHUB_SHA=docs,
            CI_INDEPENDENT="README.md",
            GITHUB_OUTPUT=str(out),
            GITHUB_RUN_ID="12",
            GITHUB_RUN_ATTEMPT="1",
        )
        route = ["bash", "scripts/ci-route.sh"]

        def decide():
            self.call(*route, "plan", env=env)
            return out.read_text().splitlines()[-1].split("=")[1]

        execute = route + ["execute", "ci-macos"]
        env["CI_DECISION"] = decide()
        self.assertIn("independent", self.call(*execute, env=env))
        for override in [
            dict(CI_DECISION=""),
            dict(GITHUB_RUN_ATTEMPT="2"),
            dict(GITHUB_RUN_ID="13"),
            dict(CI_BASE_SHA="missing"),
            dict(CI_INDEPENDENT="other"),
        ]:
            self.call(*execute, env=dict(env, **override), rc=1)
        out.unlink()
        source = commit("source")
        env.update(CI_HEAD_SHA=source, GITHUB_SHA=source)
        self.call(*execute, env=env, rc=1)
        env["CI_DECISION"] = decide()
        self.assertIn("ran-ci-macos", self.call(*execute, env=env))

        env.update(CI_INDEPENDENT="*")
        wiring = commit(".github/changed")
        env.update(CI_BASE_SHA=source, CI_HEAD_SHA=wiring, GITHUB_SHA=wiring)
        self.assertTrue(decide().startswith("native-"))

    def test_mixed_dependency(self):
        self.generate()
        self.call("git", "add", "-A")
        self.call("git", "commit", "-qm", "base")
        base = self.call("git", "rev-parse", "HEAD")
        self.call("git", "update-index", "--add", "--cacheinfo", "160000," + base + ",dependency")
        (self.root / "README.md").write_text("change")
        self.call("git", "add", "README.md")
        self.call("git", "commit", "-qm", "mixed")
        head = self.call("git", "rev-parse", "HEAD")
        self.call("git", "config", "diff.ignoreSubmodules", "all")
        out = self.root / "receipt"
        env = dict(
            os.environ,
            CI_HEAD_SHA=head,
            CI_BASE_SHA=base,
            GITHUB_SHA=head,
            GITHUB_RUN_ID="12",
            GITHUB_RUN_ATTEMPT="1",
            GITHUB_OUTPUT=str(out),
            CI_INDEPENDENT="README.md",
            CI_MATCH_GLOBS="dependency",
        )
        self.assertEqual(self.call("scripts/ci-classify.sh", env=env), "matches=true")
        del env["CI_MATCH_GLOBS"]
        self.assertEqual(self.call("scripts/ci-classify.sh", env=env), "docs_only=false")
        self.call("bash", "scripts/ci-route.sh", "plan", env=env)
        self.assertTrue(out.read_text().splitlines()[-1].startswith("route=native-"))

    def test_published_checkpoint(self):
        self.cfg["branch"] = "trunk"
        self.generate(split=True)
        self.call("git", "remote", "add", "origin", "https://github.com/example/project.git")
        self.call("git", "add", "-A")
        self.call("git", "commit", "-qm", "generated pipeline")
        sha = self.call("git", "rev-parse", "HEAD")
        workflow = self.workflow.with_name("main-ci.yml")
        jobs = json.loads(self.call("yq", "-o=json", ".jobs", workflow))
        run = dict(
            id=123,
            run_attempt=1,
            head_sha=sha,
            head_branch="trunk",
            event="push",
            path=".github/workflows/main-ci.yml",
            display_title="main-ci / continuous / " + sha,
            status="in_progress",
            created_at="2026-01-01T00:00:00Z",
        )
        records = [
            dict(
                name=name,
                run_id=123,
                run_attempt=1,
                head_sha=sha,
                status="completed",
                conclusion="success",
                steps=[dict(name=step, conclusion="success") for step in ("Checkout " + sha, "Task")],
            )
            for name in jobs
            if name != "report-status"
        ]
        (self.root / "run.json").write_text(json.dumps(run))
        (self.root / "jobs.json").write_text(json.dumps({"total_count": len(records), "jobs": records}))
        gh = self.root / "gh"
        gh.write_text(r"""#!/usr/bin/env bash
set -eu
cd "$FIXTURE"
if [[ $3 == repos/example/project/git/ref/heads/ci/green && ! -f published ]]; then
  printf 'HTTP/2 404\r\n\r\n{}'
  exit 1
fi
printf 'HTTP/2 200\r\n\r\n'
case "$3" in
  repos/example/project) echo '{"default_branch":"trunk"}' ;;
  repos/example/project/git/ref/heads/*) printf '{"object":{"sha":"%s"}}' "$GITHUB_SHA" ;;
  repos/example/project/contents/.github/ci-pipeline.json?ref="$GITHUB_SHA") cat .github/ci-pipeline.json ;;
  repos/example/project/issues\?*) echo '[]' ;;
  repos/example/project/compare/*)
    printf '{"status":"ahead","ahead_by":1,"total_commits":1,"commits":[{"sha":"%s"}]}' "$GITHUB_SHA" ;;
  repos/example/project/actions/runs/123/attempts/1) cat run.json ;;
  repos/example/project/actions/runs/123/attempts/1/jobs\?*) cat jobs.json ;;
  repos/example/project/actions/workflows/main-ci.yml/runs\?*)
    if [[ -f competing.json && -f checked ]]; then
      printf '{"total_count":2,"workflow_runs":[%s,%s]}' "$(cat competing.json)" "$(cat run.json)"
    elif [[ -f legacy.json && $3 != *head_sha=* ]]; then
      printf '{"total_count":2,"workflow_runs":[%s,%s]}' "$(cat run.json)" "$(cat legacy.json)"
    else
      if [[ -f competing.json ]]; then touch checked; fi
      printf '{"total_count":1,"workflow_runs":[%s]}' "$(cat run.json)"
    fi ;;
  -X)
    [[ "$*" == "api --include -X POST repos/example/project/git/refs -f ref=refs/heads/ci/green -f sha=$GITHUB_SHA" ]]
    touch published
    echo '{}' ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
""")
        gh.chmod(0o755)
        output = self.root / "output"
        env = dict(
            os.environ,
            PATH=str(self.root) + os.pathsep + os.environ["PATH"],
            FIXTURE=str(self.root),
            GOWORK="off",
            GITHUB_REPOSITORY="example/project",
            GITHUB_RUN_ID="123",
            GITHUB_RUN_ATTEMPT="1",
            GITHUB_SERVER_URL="https://github.com",
            GITHUB_WORKFLOW_REF="example/project/.github/workflows/main-ci.yml@refs/heads/trunk",
            GITHUB_OUTPUT=str(output),
            GITHUB_EVENT_NAME="push",
            GITHUB_SHA=sha,
            GITHUB_REF="refs/heads/trunk",
            CLASSIFY_RESULT="success",
            CI_RESULTS=json.dumps({r["name"]: {"result": "success"} for r in records}),
        )
        self.call("bash", "-c", jobs["classify"]["steps"][-1]["run"], env=env)
        self.assertIn("run_matrix=true", output.read_text().splitlines())
        env["RUN_MATRIX"] = "true"
        publish = jobs["report-status"]["steps"][-1]["run"]
        competing = self.root / "competing.json"
        competing.write_text(json.dumps(dict(run, id=124, status="queued", created_at="2026-01-01T00:01:00Z")))
        self.call("bash", "-c", publish, env=env, rc=1)
        self.assertTrue((self.root / "checked").exists())
        self.assertFalse((self.root / "published").exists())
        competing.unlink()
        self.call("bash", "-c", publish, env=env)
        self.assertTrue((self.root / "published").exists())
        run.update(status="completed", conclusion="success")
        records.append(dict(records[0], name="report-status"))
        (self.root / "run.json").write_text(json.dumps(run))
        (self.root / "jobs.json").write_text(json.dumps({"total_count": len(records), "jobs": records}))
        env.update(GITHUB_EVENT_NAME="merge_group", CI_GROUP_BASE=sha)
        self.call("./scripts/main-ci-health.sh", "--guard", env=env)
        self.call("./scripts/main-ci-health.sh", "--exact", sha, env=env)

        # An old title is tolerable only behind a complete new-generation checkpoint.
        legacy = self.root / "legacy.json"
        previous = self.call("git", "rev-parse", "HEAD^")
        legacy.write_text(json.dumps(dict(run, id=122, display_title="main-ci", head_sha=previous)))
        self.call("./scripts/main-ci-health.sh", "--guard", env=env)
        legacy.write_text(json.dumps(dict(run, id=122, display_title="main-ci")))
        self.call("./scripts/main-ci-health.sh", "--guard", env=env, rc=1)
        legacy.write_text(json.dumps(dict(run, id=122, display_title="main-ci", head_sha=previous)))
        (self.root / "jobs.json").write_text(json.dumps({"total_count": 0, "jobs": []}))
        self.call("./scripts/main-ci-health.sh", "--guard", env=env, rc=1)

    def test_eligibility(self):
        fake = self.root / "gh"
        fake.write_text(
            '#!/bin/sh\ncase "$*" in *orgs/*) touch lookup; echo "$ORG"; exit "$ORG_RC";; *) echo "$REPO";; esac\n'
        )
        fake.chmod(0o755)
        for kind, visibility, plan, forks, decision in [
            ("User", "public", "enterprise", True, "direct"),
            ("Organization", "public", None, True, "retain current mode"),
            ("Organization", "private", "enterprise", True, "retain current mode"),
            ("Organization", "private", "enterprise", None, "verify fork policy"),
            ("Organization", "private", "enterprise", False, "queue"),
            ("Organization", "private", "team", False, "direct"),
            ("Organization", "private", None, False, "verify eligibility"),
            ("Organization", "private", "error", False, "verify eligibility"),
        ]:
            lookup = self.root / "lookup"
            lookup.unlink(missing_ok=True)
            env = dict(
                os.environ,
                PATH=str(self.root) + ":" + os.environ["PATH"],
                ORG=json.dumps({"message": "API failure"} if plan == "error" else {"plan": {"name": plan}}),
                ORG_RC="1" if plan == "error" else "0",
                REPO=json.dumps({"owner": {"type": kind}, "visibility": visibility, "allow_forking": forks}),
            )
            got = json.loads(self.call(HERE / "queue-eligibility.sh", "o/r", env=env))
            self.assertEqual(got["recommendation"], decision)
            self.assertEqual(lookup.exists(), visibility == "private")
            if decision == "retain current mode":
                self.assertEqual(got["platform"], "eligible")


if __name__ == "__main__":
    unittest.main()
