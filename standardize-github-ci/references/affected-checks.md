# Selecting affected checks

Use this when independent suites share a runner or expensive checks run on unrelated changes. Keep a single fast suite intact when splitting it saves little. This changes work inside Task. Runner allocation, required job names, merge mode and post-merge coverage stay unchanged.

## Measure first

Choose comparable completed attempts for documentation, instructions, tooling and source where applicable. From the skill directory run `scripts/ci-timing.py OWNER/REPO RUN_ID ATTEMPT` with Python 3.9+ and authenticated `gh` supporting `--paginate --slurp`. Record the workflow revision, event, runner labels and result. Compare ready-PR and merge-group attempts separately.

| Measurement | Interpretation |
|---|---|
| Start to last job | Elapsed seconds from attempt start through the last job. Parallel jobs overlap. |
| `wait_s` | Job creation to runner start. This includes scheduling and excludes time before job creation. |
| `run_s` | Job start to completion, including setup and teardown. |
| `before_work_s`, `work_s` | Time before and inside the unique Task or health step. Both are included in execution. A dash means unavailable, skipped or ambiguous. |

A rerun may include a job from an earlier attempt. Jobs starting before the requested attempt are marked `carried` and excluded from its durations. Use the original attempt for their execution times. Times with offsets are compared in UTC.

Use logs to identify the actual suites and their durations. The Skills pilot prints `CI elapsed` with whole seconds and exit status separately for tool installation and each executed suite. The Task step also includes classification and setup. A short step alone cannot identify a shortcut. For queue deployments record the gap from the final successful ready-PR check to observed admission separately, using the matching head and queue entry. Leave it unknown without reliable timestamps. Avoid inferring a polling delay or adding parallel job durations to estimate elapsed time.

## Map inputs to suites

1. Inventory commands in the full `check` and each additional lane. For each, list the source, fixtures, consumers, generated inputs, runner and shared dependencies. Include instructions and manifests that change behavior. Treat Markdown as documentation only where the repository establishes that meaning.
2. Identify checks such as whitespace or policy validation that must still run across several groups. Keep shared setup, workflow changes and unknown paths on the full route. Approve a shortcut only when every changed path is covered by reviewed groups.
3. For independent suites on the same runner, merge the selected tasks from [Taskfile.affected.yml](../assets/Taskfile.affected.yml) into [Taskfile.ci.yml](../assets/Taskfile.ci.yml). Replace sample paths and commands together. Preserve every existing obligation in `task check`. Keep additional lanes and release targets complete. Do not move checks to post-merge as part of this change.
4. Run `scripts/ci-classify.sh --affected "docs=$PROSE" "tool=$TOOL"` once per lane. Each argument assigns space-separated globs to a lowercase identifier. The classifier returns `affected=all` on uncertainty or an uncovered path. Otherwise it returns the comma-separated union of matching names, such as `affected=docs,tool`. Treat the order as unspecified and match whole names. Patterns are space-separated Bash case globs. An asterisk can cross directory separators. Match both sides of renames. Use the same base and head throughout. Empty diffs, unavailable comparisons or unrecognized paths require full work. Propagate failures of selected commands.

Keep the workflow command `task ci` (or the corresponding lane target). When a check also reads the diff, have that Task target call a repository-owned script that pins the range before classification. The Skills pilot uses `scripts/ci-checks.sh` with `scripts/ci-base.sh`. The example Taskfile leaves this integration to the adopter.

1. Resolve the checked-out head to a commit and export it as `CI_HEAD_SHA`. Honor a supplied head for local replays.
2. Use the explicit `CI_BASE_SHA` when provided, including the event base on a merge group. For an ordinary PR without it, use the unique merge base of the head and target branch. Prefer the selected remote’s tracking branch, then the local branch if the tracking branch is absent. Use `git merge-base --all` to detect ambiguity.
3. Export the verified base commit as `CI_BASE_SHA` in the same script. Run classification and all diff-dependent checks, including whitespace validation, with those two commit IDs. If the range is missing or ambiguous, select full work and stop with a clear error if a mandatory check needs the range.

## Verify

Use small fixture histories and record executed commands or output markers. Cover each group alone, overlapping and mixed groups, an unknown file alongside prose, a deletion or rename out of a group, missing base, empty diff and a failing selected check. Verify `task check` always runs everything. Exercise both the PR range and explicit merge-group base when supported. Preserve existing draft guards, real required Task execution and terminal health ordering.

Report which commands actually stopped running, the fallback behavior and comparable timings when available. Both runners still start for a two-job workflow. Report runner startup delays separately for follow-up.
