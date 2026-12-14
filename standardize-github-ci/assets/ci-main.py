#!/usr/bin/env python3
"""Read trunk health, verify a release commit, or report an authoritative run."""

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import quote

GREEN = "heads/ci/green"
LABEL = "ci:main-red"
MARKER = "<!-- ci-main:v1 "
SHA = r"[0-9a-f]{40}"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def gh(*args, data=None):
    return subprocess.run(
        ["gh", *args],
        text=True,
        check=True,
        stdout=subprocess.PIPE,
        input=None if data is None else json.dumps(data),
    ).stdout.strip()


def api(path, method="GET", body=None):
    args = ["api", "--hostname", "github.com", f"repos/{repo}/{path}".rstrip("/"), "--method", method]
    if body is not None:
        args += ["--input", "-"]
    return json.loads(gh(*args, data=body))


def tip():
    value = api("git/ref/heads/" + quote(branch, safe=""))["object"]["sha"]
    require(re.fullmatch(SHA, value), "invalid default branch tip")
    return value


def verified():
    matches = api("git/matching-refs/" + GREEN)
    require(isinstance(matches, list), "invalid verified ref response")
    for ref in matches:
        if ref["ref"] == "refs/" + GREEN:
            value = ref["object"]["sha"]
            require(re.fullmatch(SHA, value), "invalid verified ref")
            return value
    return None


def covers(head, base):
    return head == base or api(f"compare/{base}...{head}?per_page=1")["status"] == "ahead"


def incident():
    items = api("issues?state=open&labels=ci%3Amain-red&per_page=100")
    require(isinstance(items, list) and len(items) <= 1, "ambiguous recovery incidents")
    if not items:
        return None
    item = items[0]
    require("pull_request" not in item and item["body"].startswith(MARKER), "unrecognized incident")
    failed = item["body"][len(MARKER) :].split(" ")[0]
    require(re.fullmatch(SHA, failed), "invalid incident revision")
    return {"number": item["number"], "url": item["html_url"], "failed_sha": failed}


def latest(sha):
    path = "actions/workflows/main-ci.yml/runs"
    runs = api(f"{path}?head_sha={sha}&branch={quote(branch, safe='')}&per_page=100")["workflow_runs"]
    for run in runs:
        if (
            run["event"] in ("push", "workflow_dispatch")
            and run["head_sha"] == sha
            and run["head_branch"] == branch
        ):
            require(run["path"] == ".github/workflows/main-ci.yml", "unexpected workflow")
            return run
    raise ValueError("no matching authoritative run")


def passed(run, extra):
    if run["status"] != "completed" or run["conclusion"] != "success":
        return False
    path = f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs"
    result = api(path + "?per_page=100")
    jobs = result["jobs"]
    require(result["total_count"] == len(jobs), "incomplete job evidence")
    return sorted(j["name"] for j in jobs) == sorted(lanes | {extra}) and all(
        j["conclusion"] == "success"
        and j["head_sha"] == run["head_sha"]
        and j["run_attempt"] == run["run_attempt"]
        and j["run_id"] == run["id"]
        and (
            j["name"] == extra or [s["conclusion"] for s in j["steps"] if s["name"] == "Task"] == ["success"]
        )
        for j in jobs
    )


def health():
    head = tip()
    green = verified()
    issue = incident()
    info = {"head": head, "verified_sha": green, "incident": issue}
    verdict = "unknown"
    if issue:
        verdict = "red"
    else:
        run = latest(head)
        info["run"] = run["html_url"]
        if run["status"] == "completed":
            if run["conclusion"] in ("failure", "timed_out", "action_required"):
                verdict = "red"
            elif green == head and passed(run, "report"):
                verdict = "green"
        elif run["status"] in ("queued", "in_progress", "waiting", "pending", "requested"):
            if green and covers(head, green):
                verdict = "pending"
    require(head == tip(), "tip moved during health query")
    return dict(info, verdict=verdict)


def exact(sha, run_id):
    require(
        re.fullmatch(SHA, sha) and covers(tip(), sha), "release SHA must be reachable from the default branch"
    )
    if run_id:
        run = api("actions/runs/" + str(run_id))
        require(
            run["path"] == ".github/workflows/verify-ci.yml"
            and run["event"] == "workflow_dispatch"
            and run["head_branch"] == branch
            and run["display_title"] == f"verify {sha} all",
            "expected a full verification of this exact revision",
        )
        ok = passed(run, "resolve")
    else:
        run = latest(sha)
        ok = passed(run, "report")
    return {"revision": sha, "qualified": ok, "run": run["html_url"], "attempt": run["run_attempt"]}


def report():
    env = os.environ
    head = env["GITHUB_SHA"]
    require(
        re.fullmatch(SHA, head)
        and env["GITHUB_REF"] == "refs/heads/" + branch
        and env["GITHUB_WORKFLOW_REF"] == f"{repo}/.github/workflows/main-ci.yml@refs/heads/{branch}"
        and env["GITHUB_EVENT_NAME"] in ("push", "workflow_dispatch"),
        "not an authoritative run",
    )
    require(covers(tip(), head), "revision outside the default branch")
    results = json.loads(env["CI_RESULTS"])
    require(results.keys() == lanes and lanes, "unexpected validation lanes")
    good = all(v["result"] == "success" for v in results.values())
    green = verified()
    if green and green != head and covers(green, head):
        return {"superseded": head}
    issue = incident()
    if issue and not covers(head, issue["failed_sha"]):
        require(covers(issue["failed_sha"], head), "divergent incident history")
        return {"superseded": head}
    if good:
        if not green:
            api("git/refs", "POST", {"ref": "refs/" + GREEN, "sha": head})
        elif green != head:
            require(covers(head, green), "verified history diverged")
            api("git/refs/" + GREEN, "PATCH", {"sha": head, "force": False})
        require(verified() == head, "verified ref readback failed")
        if issue:
            api(f"issues/{issue['number']}", "PATCH", {"state": "closed"})
    else:
        url = f"https://github.com/{repo}/actions/runs/{env['GITHUB_RUN_ID']}/attempts/{env['GITHUB_RUN_ATTEMPT']}"
        data = {
            "title": "Default-branch validation failed",
            "body": f"{MARKER}{head} -->\nValidation failed for {head}. [Inspect the run]({url}). Hold unrelated integrations until recovery.",
        }
        if issue:
            api(f"issues/{issue['number']}", "PATCH", data)
        else:
            api("issues", "POST", dict(data, labels=[LABEL]))
        require(incident()["failed_sha"] == head, "incident readback failed")
        raise ValueError("validation failed, incident recorded")
    return {"verified_sha": head}


def guard(result):
    # Only the owner can authorize this exact integrated tree, failure and base.
    base = os.environ["CI_GROUP_BASE"]
    require(
        os.environ["GITHUB_EVENT_NAME"] == "merge_group" and result["head"] == base,
        "group base differs from the live default branch",
    )
    if result["verdict"] in ("green", "pending"):
        return True
    failed = (result.get("incident") or {}).get("failed_sha") or result["verdict"]
    tree = subprocess.check_output(["git", "rev-parse", "HEAD^{tree}"], text=True).strip()
    return os.getenv("CI_MAIN_RECOVERY") == f"{base}:{failed}:{tree}"


def main():
    global repo, branch, lanes
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["health", "guard", "report"])
    parser.add_argument("--exact")
    parser.add_argument("--run", type=int)
    args = parser.parse_args()
    try:
        cfg = json.loads((Path(__file__).resolve().parents[1] / ".github/ci-pipeline.json").read_text())
        branch, lanes = cfg["branch"], set(cfg["async"])
        repo = os.getenv("GITHUB_REPOSITORY") or gh(
            "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner"
        )
        require(api("")["default_branch"] == branch, "default branch differs from policy")
        if args.command == "report":
            require(args.exact is None and args.run is None, "report takes no revision")
            print(json.dumps(report()))
            return 0
        if args.command == "guard":
            require(args.exact is None and args.run is None, "guard takes no revision")
            result = health()
            if not guard(result):
                print(json.dumps(dict(result, hold="post-merge-health")))
                return 1
            print(json.dumps(result))
            return 0
        if args.exact is not None:
            result = exact(args.exact, args.run)
            print(json.dumps(result))
            return 0 if result["qualified"] else 1
        require(args.run is None, "--run requires --exact")
        result = health()
        print(json.dumps(result))
        return 0 if result["verdict"] in ("green", "pending") else 1
    except (ValueError, KeyError, AttributeError, TypeError, OSError, subprocess.CalledProcessError) as exc:
        print(json.dumps({"verdict": "unknown", "qualified": False, "reason": str(exc)}))
        return 2


if __name__ == "__main__":
    sys.exit(main())
