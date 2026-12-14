"""Offline conformance cases for managed CI profiles. No API calls."""

import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parent / "assets"
MQ = HERE.parents[1] / "_shared/scripts/mq"


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


main = load("health", ASSETS / "ci-main.py")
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
        self.call(HERE / "audit-ci.sh", ".")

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

    def test_queue_split(self):
        self.generate(queue=True, split=True)
        original = self.workflow.read_text()
        self.assertIn("Trunk health before", original)
        self.assertIn("Trunk health after", original)
        for mutation in [
            'del(.jobs."ci-macos".needs)',
            '.jobs."ci-macos".runs-on = "ubuntu-latest"',
            'del(.jobs."ci-required".outputs)',
            'del(.jobs."ci-macos".steps[-1])',
            '.permissions.actions = "write"',
            '.jobs."ci-macos".steps[-2].run = "true"',
        ]:
            self.workflow.write_text(original)
            self.call("yq", "-i", mutation, self.workflow)
            self.call(MQ, "shape", self.workflow, "--policy", self.policy, rc=15)

    def test_invalid_policy(self):
        self.generate(queue=True)
        original = self.workflow.read_bytes()
        policy = json.loads(self.policy.read_text())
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

    def test_eligibility(self):
        fake = self.root / "gh"
        fake.write_text('#!/bin/sh\ncase "$*" in *orgs/*) echo "$ORG";; *) echo "$REPO";; esac\n')
        fake.chmod(0o755)
        for kind, visibility, plan, decision in [
            ("User", "public", "enterprise", "direct"),
            ("Organization", "public", None, "queue"),
            ("Organization", "private", "enterprise", "queue"),
            ("Organization", "private", "team", "direct"),
            ("Organization", "private", None, "verify eligibility"),
        ]:
            env = dict(
                os.environ,
                PATH=str(self.root) + ":" + os.environ["PATH"],
                ORG=json.dumps({"plan": {"name": plan}}),
                REPO=json.dumps({"owner": {"type": kind}, "visibility": visibility}),
            )
            got = self.call(HERE / "queue-eligibility.sh", "o/r", env=env)
            self.assertEqual(json.loads(got)["recommendation"], decision)


class Health(unittest.TestCase):
    def setUp(self):
        main.repo, main.branch, main.lanes = "a/b", "main", {"main-test"}
        self.run_data = dict(
            id=3,
            run_attempt=1,
            head_sha=B,
            status="completed",
            conclusion="success",
            event="push",
            head_branch="main",
            path=".github/workflows/main-ci.yml",
            html_url="run",
        )
        self.jobs = [
            dict(
                name=n,
                conclusion="success",
                run_id=3,
                run_attempt=1,
                head_sha=B,
                steps=[dict(name="Task", conclusion="success")],
            )
            for n in ["report", "main-test"]
        ]
        self.green, self.issues, self.writes = B, [], []

        def api(path, method="GET", body=None):
            if method != "GET":
                self.writes.append((path, method, body))
                if path.startswith("git/refs"):
                    self.green = body["sha"]
                elif body.get("state") == "closed":
                    self.issues.clear()
                else:
                    self.issues = [dict(body, number=1, html_url="incident")]
                return {}
            if path.startswith("git/ref/"):
                return {"object": {"sha": B}}
            if path.startswith("git/matching"):
                return [{"ref": "refs/" + main.GREEN, "object": {"sha": self.green}}]
            if path.startswith("compare/"):
                older, newer = path.split("/")[1].split("?")[0].split("...")
                return {"status": "ahead" if older < newer else "behind"}
            if path.startswith("issues?"):
                return self.issues
            if path.startswith("actions/workflows/"):
                return {"workflow_runs": [self.run_data]}
            if path.endswith("/3"):
                return self.run_data
            if "/jobs?" in path:
                return dict(total_count=2, jobs=self.jobs)
            raise AssertionError(path)

        mock = patch.object(main, "api", api)
        mock.start()
        self.addCleanup(mock.stop)
        env = patch.dict(
            os.environ,
            GITHUB_SHA=B,
            GITHUB_EVENT_NAME="push",
            GITHUB_REF="refs/heads/main",
            GITHUB_WORKFLOW_REF="a/b/.github/workflows/main-ci.yml@refs/heads/main",
            GITHUB_RUN_ID="3",
            GITHUB_RUN_ATTEMPT="1",
            CI_RESULTS='{"main-test":{"result":"success"}}',
        )
        env.start()
        self.addCleanup(env.stop)

    def test_verdicts(self):
        self.assertEqual(main.health()["verdict"], "green")
        self.jobs[1]["conclusion"] = "skipped"
        self.assertEqual(main.health()["verdict"], "unknown")
        self.run_data.update(conclusion="failure")
        self.assertEqual(main.health()["verdict"], "red")
        self.run_data.update(status="in_progress", conclusion=None)
        self.green = A
        self.assertEqual(main.health()["verdict"], "pending")
        self.assertFalse(self.writes)

    def test_failure_then_recovery(self):
        self.green = A
        with patch.dict(os.environ, CI_RESULTS='{"main-test":{"result":"failure"}}'):
            with self.assertRaises(ValueError):
                main.report()
        self.assertEqual(self.green, A)
        self.assertEqual(main.health()["verdict"], "red")
        main.report()
        self.assertFalse(self.issues)
        self.assertEqual(self.green, B)
        self.assertEqual(self.writes[1][2], {"sha": B, "force": False})

    def test_exact(self):
        self.assertTrue(main.exact(B, None)["qualified"])
        with self.assertRaises(ValueError):
            main.exact(A, None)
        self.run_data.update(
            event="workflow_dispatch",
            path=".github/workflows/verify-ci.yml",
            display_title="verify " + A + " main-test",
        )
        with self.assertRaises(ValueError):
            main.exact(A, 3)
        self.run_data.update(display_title="verify " + A + " all")
        self.jobs[0]["name"] = "resolve"
        self.assertTrue(main.exact(A, 3)["qualified"])
        self.assertFalse(self.writes)

    def test_stale(self):
        self.green = C
        self.assertEqual(main.report()["superseded"], B)
        with patch.dict(os.environ, GITHUB_REF="refs/heads/topic"):
            with self.assertRaises(ValueError):
                main.report()
        self.assertFalse(self.writes)

    def test_guard(self):
        with patch.dict(
            os.environ, CI_GROUP_BASE=B, GITHUB_EVENT_NAME="merge_group", CI_MAIN_RECOVERY=f"{B}:{A}:{C}"
        ):
            with patch.object(subprocess, "check_output", return_value=C):
                red = dict(verdict="red", incident={"failed_sha": A}, head=B)
                self.assertTrue(main.guard(red))
                red["incident"]["failed_sha"] = C
                self.assertFalse(main.guard(red))


if __name__ == "__main__":
    unittest.main()
