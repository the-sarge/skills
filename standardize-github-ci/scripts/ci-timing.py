#!/usr/bin/env python3
"""Report one completed GitHub Actions workflow attempt."""
import argparse
import json
import re
import subprocess
from datetime import datetime


def timestamp(value):
    if isinstance(value, str) and value.endswith("Z"):
        value = value[:-1] + "+00:00"  # Python 3.9 and 3.10
    try:
        parsed = datetime.fromisoformat(value)
        return parsed if parsed.tzinfo else None
    except (ValueError, TypeError):
        return None


def seconds(start, end):
    if start is None or end is None or end < start:
        return "-"
    return f"{(end - start).total_seconds():.6f}".rstrip("0").rstrip(".")


def work_step(job):
    name = job["name"]
    if name == "ci-health":
        names = {"Health gate", "Health", "Run ./scripts/main-ci-health.sh", "Run task ci-health"}
    else:
        target = "ci" if name == "ci-required" else name
        names = {"Task", f"Run task {target}"}
    matches = [s for s in job.get("steps") or [] if s["name"] in names]
    if len(matches) == 1 and matches[0].get("conclusion") != "skipped":
        return matches[0]
    return {}


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("repository")
    cli.add_argument("run_id", type=int)
    cli.add_argument("attempt", type=int)
    args = cli.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+", args.repository) or min(args.run_id, args.attempt) < 1:
        cli.error("expected OWNER/REPO and positive run ID and attempt")
    endpoint = f"repos/{args.repository}/actions/runs/{args.run_id}/attempts/{args.attempt}"
    run = json.loads(subprocess.check_output(["gh", "api", endpoint]))
    pages = json.loads(subprocess.check_output(["gh", "api", "--paginate", "--slurp", endpoint + "/jobs?per_page=100"]))
    jobs = [job for page in pages for job in page["jobs"]]
    if (run["id"] != args.run_id or run["run_attempt"] != args.attempt or run["status"] != "completed"
            or not jobs or any(p["total_count"] != len(jobs) for p in pages)
            or len({j["id"] for j in jobs}) != len(jobs)
            or any(j["run_id"] != run["id"] or j["run_attempt"] != run["run_attempt"]
                   or j["head_sha"] != run["head_sha"] or j["status"] != "completed" for j in jobs)):
        cli.error("expected one complete job list for the requested finished attempt")

    start = timestamp(run.get("run_started_at"))
    ends = []
    rows = []
    for job in jobs:
        began = timestamp(job.get("started_at"))
        end = timestamp(job.get("completed_at"))
        result = job["conclusion"]
        durations = ["-"] * 4
        if start and began and began < start:
            result = "carried"
        elif start and end and end >= (began or start):
            ends.append(end)

        if start and began and result not in {"carried", "skipped"}:
            step = work_step(job)
            work = timestamp(step.get("started_at"))
            durations = [seconds(timestamp(job.get("created_at")), began), seconds(began, end),
                         seconds(began, work), seconds(work, timestamp(step.get("completed_at")))]
        rows.append([job["name"], result, ",".join(job.get("labels") or []), *durations])

    print(args.repository, run.get("path", "-"), run.get("event", "-"), run["head_sha"],
          "run", args.run_id, "attempt", args.attempt, run.get("conclusion", "-"))
    print("start to last job (s):", seconds(start, max(ends, default=None)))
    print("job", "result", "labels", "wait_s", "run_s", "before_work_s", "work_s", sep="\t")
    for row in rows:
        print(*row, sep="\t")


if __name__ == "__main__":
    main()
