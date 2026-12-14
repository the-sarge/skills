# Choosing validation for a repository

Use this with the [CI policy](ci-policy.md) during inventory, planning and verification. A structurally conforming repository can still spend most of its merge time waiting for an unused runner or running unrelated suites. Report these findings separately from deviations. A small repository can keep one fast, complete gate.

## Measure the current path

1. Pick recent completed attempts with comparable base, runner pool and workflow revision. Include ordinary prose, shipped instructions or tooling when present, and source. Inspect the actual changed files, including renames. Record the repository, PR number or group, head, base, run ID, attempt and conclusion. Distinguish a ready direct run, a queue placeholder, the integrated group and a default-branch run. Keep skipped drafts and reruns separate. If no representative attempt is available, report the gap.
2. From the skill directory run `scripts/ci-timing.sh OWNER/REPO RUN_ID ATTEMPT` for each sample. This reads one [workflow attempt and its job pages](https://docs.github.com/en/rest/actions/workflow-jobs#list-jobs-for-a-workflow-run-attempt) via `gh` and `jq`. It never runs checkout code. An incomplete read is unavailable evidence. Record the slowest path through any dependencies and keep runner labels. Compare elapsed time with the sum of job execution times separately.
3. Check the logs for the selected Task bodies, their duration, repeated suites and explicit inapplicable messages. A short Task step can also be a real test. List the checks duplicated across lanes and the distinct environment each copy covers. Count self-hosted occupancy separately from hosted usage. Keep time estimates separate from billing.
4. Recommend the smallest change that addresses the measured cause. Long Task steps suggest better selection or placement. Long waits for inapplicable jobs warrant [runner selection](pipeline.md#runner-selection). Changing a Taskfile cannot remove queueing, checkout or setup for a job. Record that limitation even when all checks pass.

| Output in seconds | Meaning |
|---|---|
| Start to last job | Attempt start through the latest job completion. Parallel jobs overlap. |
| `wait_s` | Job creation to start. This can include scheduling overhead and excludes delays before job creation. |
| `run_s` | Start to completion, including setup and teardown. |
| `before_task_s`, `task_s` | Time before the unique standard `Task` or `Run task ci[-lane]` step and time inside it. Both are parts of execution. |
| `-` | Unmeasured, skipped, ambiguous or inconsistent. Inspect custom steps and placeholders manually. |

## Choose coverage and timing independently of merge mode

Map each existing obligation to its inputs (including shared dependencies), Task target, runner, stage, evidence and failure response. Include the union for mixed changes and a fallback row. Keep the original commands and blocking coverage until the owner approves any change in protection. A duration alone never justifies removing a gate.

| Decision | Default | When to specialize |
|---|---|---|
| Which tests run | Prose checks for reviewed prose paths, complete pre-merge gate otherwise | Use affected checks when independent components and their shared inputs can be enumerated and tested. |
| When they run | All blocking work before merge | Split fast integration from comprehensive post-merge validation only with approved recovery and release coverage. Either path can use affected checks. |
| Where they run | Existing required jobs and their runner labels | Move work that needs a distinct environment to its own required lane when it must block merging. Use [verified runner selection](pipeline.md#runner-selection) to avoid unnecessary allocations. |
| How the candidate lands | Native queue wherever eligible, direct otherwise | Adopt the queue variant only through the owner procedure. It changes the tested commit and merge evidence. It never determines which suites matter. |

### Affected checks

Start with the [affected Taskfile example](../assets/Taskfile.affected.yml). Merge it over the [base tasks](../assets/Taskfile.ci.yml), replacing the indicated tasks and deleting unused examples. Supply real commands and a repository-specific path map. Never use a filename, branch, PR text or classifier output as a command or task name.

- Identify mandatory checks on every path, including mixed diffs. Keep prose validation separate from shipped content. For skills, instructions can need frontmatter, link, installation and protocol tests. For a compiler, Markdown may be a test fixture. Treat files consumed by a generator as inputs to its consumers.
- Allow narrower execution only when **every** changed path is covered. `scripts/ci-classify.sh --only "$paths"` must report exactly `only=true`. Then use `CI_MATCH_GLOBS` per independent set and execute the union once, including overlapping matches. A selected failure must fail the gate. An old classifier returning `docs_only=...` cannot authorize the shortcut.
- Use reviewed, space-separated shell patterns. In these patterns `*` can span directory separators. Keep shared code, build and CI wiring, selection policy, lockfiles and unknown inputs outside the allowlist unless all affected consumers are explicitly covered. A broad positive match in one set cannot justify skipping a different set. For a separate platform lane, skip its body only on a proved independent set or a complete documented dependency map.
- Keep unconditional workflow, policy and trunk-health checks outside all shortcuts, including any required recheck before success. Keep `task check` as the complete pre-merge fallback for the primary lane. Include all relevant lanes when selection is uncertain. A missing base, empty diff or failed comparison must widen coverage or stop the run. Check both sides of moves and deletions. Pin the same head and base throughout selection. In a merge group use the group base and integrated commit, with no reuse of a PR's path decision.

### Splitting pre-merge and post-merge validation

Keep the failure modes that must prevent integration in the fast gate. Before moving any blocking suite, record the owner's approval, demonstrate the replacement on the same revisions, and document how to restore the previous gate and required contexts. Preserve repository-specific local obligations under [validation timing](../../_shared/REVIEW-LOOP.md#validation-timing).

| Stage | Evidence and failure response |
|---|---|
| Ready PR or integrated group | Required `ci-*` checks for the tested revision. A queue placeholder only establishes readiness for admission. |
| Default-branch validation | A purpose-named target on the merged revision with a durable result, a known last verified revision, a machine-readable [health query](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in), an incident owner and a tested recovery path. Keep pending work visible. |
| Scheduled or manual | Extended tests, stress and focused diagnostics. Record the tested SHA. Diagnostic runs cannot advance verified state or resolve an authoritative incident. |
| Release | Run `task release-gate` and qualify the exact release revision, including deferred coverage required for publication. If a coalesced run passed a descendant, obtain separate exact-revision evidence. |

For high push rates, consider [one authoritative concurrency group](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency) with `cancel-in-progress: false` and the default single pending slot. Allow active validation to finish while newer pushes replace pending work. Prove that the latest tip eventually gets coverage after displacement, cancellation or a manual run. Keep results bound to the tested SHA, prevent stale results from moving verified state backward, and separate read-only diagnostics from reporting. Exercise failure, recovery and an unknown health result before relying on the split. In queue mode also demonstrate the handling of work already admitted when health changes. An unresolved gap keeps the affected checks blocking.

## Verify the recommendation

In a trusted fixture or approved worktree, run the actual Task entry points with explicit `CI_BASE_SHA` and `CI_HEAD_SHA`. Record selected and omitted checks for prose, shipped content, each component, overlap, mixed changes, shared dependencies, unknown files, renames, empty ranges and missing bases. Force a selected failure. Preserve required job success evidence for inapplicable bodies. Verify both direct and integrated ranges where supported.

After adoption compare equivalent live attempts with the baseline. State what stopped executing, which runners still started, which checks moved, any observed change in wait and execution time, and what remains unmeasured. No fixed time threshold controls conformance.
