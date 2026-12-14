# Portfolio CI design and rollout

The [standard](../../../standardize-github-ci/references/ci-policy.md) fixes the merge evidence. The [validation guide](../../../standardize-github-ci/references/validation.md) lets each repository decide which tests run and when. The [managed pipeline generator](../../../standardize-github-ci/references/pipeline.md) now supplies optional runner selection and asynchronous reporting. Live qualification remains separate for each target.

## Evidence

Two adjacent changes in this repository illustrate why the file extension alone cannot determine the gate. Both changed only Markdown. The table uses attempt 1 and measures execution from each job's start to its completion.

| Change | Linux | macOS | Reason |
|---|---:|---:|---|
| [Plan and design updates, PR #80](https://github.com/the-sarge/skills/pull/80) · [run](https://github.com/the-sarge/skills/actions/runs/49321951052) | 13s | 11s | Both runners started. The Task steps took 0s and 1s at the reported precision. |
| [Agent validation instructions, PR #81](https://github.com/the-sarge/skills/pull/81) · [run](https://github.com/the-sarge/skills/actions/runs/49328077054) | 9m 45s | 19m 25s | The shared review protocol selected the full suite on both systems. The helper tests alone took 8m 02s and 16m 14s. |

In a separate multi-platform sample, a job waited 83m 34s to perform 20s of work, including a 1s Task step. Its log confirmed that the lane was inapplicable. Reducing test execution alone would leave almost the entire wait intact.

## First pilot in Skills

Keep the two required check names, guards and runner labels. Preserve the existing full local targets. Start with the narrowest change that addresses the observed delay. Validate the selection with the same classifier on both lanes and record the executed targets.

| Change | Proposed evidence |
|---|---|
| Existing prose paths | Existing documentation checks |
| Known skill or shared instruction paths | Documentation, relevant instruction contracts, frontmatter and local links, installation and discovery |
| Merge queue helper, shell policy, associated fixtures | Their implementation and consumer tests on Linux and Bash 3.2 |
| Standardization skill scripts, templates or workflow fixtures | Standardization tests and repository audit, plus consumers on each relevant platform |
| Installer or vendor tools | Their own tests and affected consumers, including platform compatibility |
| Mixed inputs | Union of all affected checks |
| Unknown inputs, shared executable dependencies, CI wiring or routing changes | Existing full gate on both platforms |

First implement the prose and instruction cases only. Leave every other change on the full path until dependencies are enumerated. Extract the fast instruction assertions from the existing test harness without losing any assertions. Confirm what an installation check actually reads and cover real skill discovery. Only then allow a portable instruction edit to bypass unrelated helper and shell suites. Repeat the [PR #81](https://github.com/the-sarge/skills/pull/81) diff, a mixed diff and a deliberately broken instruction in fixtures. Measure real hosted attempts after separate approval. A changed selection is insufficient evidence of a time saving.

## Checkpoint before merge-queue Task 10

The [queue plan](../plans/2026-12-10-merge-queue.md) can retain its current workflow contract for this iteration. The direct path runs the real gate on the ready revision. In queue mode the placeholder remains an admission check. The real gate runs against the integrated group using its own base. Keep the single fast required lane, its workflow and policy checks, and the separate comprehensive default-branch workflow for the split deployment. Keep the planned health checks around admission and group execution. A conditional Task body must never bypass a required health check.

The original queue shape remains available. The managed extension adds optional lane independence patterns and health steps around group execution. Before Task 10, choose the exact profile, review the new vendored policy and make the repository validator agree with the selected helper revision. Preserve the existing seven-lane implementation and incident semantics on GridCast unless a separately approved replacement proves equivalent. A new required check or change to a production queue needs the matching owner procedure.

## Qualifying scarce-runner routing

Use an owner-approved scratch repository. Start with a direct workflow whose common gate can run on a readily available, low-cost runner. The following cases apply to the generated workflow. Preserve any existing exchange graph outside the managed shape until its dependencies are supported.

1. Run the common checks and compute the affected lanes on that runner. Bind the decision to the tested base, head, event and current workflow attempt. Include prerequisites of all selected artifact consumers. Treat unknown paths as full coverage. Fail on missing, invalid or inconsistent evidence.
2. Keep a named required job for each lane. Verify [job outputs in runner choice](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts#context-availability) to select between two fixed, approved labels. An applicable lane uses its native runner. An independent lane confirms the same decision on the low-cost runner and reports real success. A disagreement fails. Never take runner labels from filenames or arbitrary output. Keep privileges and environment-specific setup off the independent path.
3. Exercise absent outputs, failed and cancelled planners, skipped jobs, stale attempts, a selected failure, a missing artifact, overlapping changes and an advancing base. Confirm that each prevents false success. Verify the actual check names, runner labels, steps, attempt and tested revision. Retain the draft and same-repository guards. Prove behavior under a queue placeholder and integrated group separately before considering queue support.
4. Compare runner allocation, total occupancy and end-to-end time for prose and source. The planning dependency serializes part of a source build. Reject the design if that trade-off outweighs the observed savings. Revert to the existing required workflow and matching policy if the evidence is incomplete.

Pilot and roll back one repository at a time. The experiment cannot change the production rules or retire the direct merge coordinator.
