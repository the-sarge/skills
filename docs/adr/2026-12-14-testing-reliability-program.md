# Testing reliability program · 2026-12-14

**Accepted.** Local plans own delivery. The coordinator keeps one private tracker for cross-repository pointers, issue mappings and live readiness. Pending links are resolved there after publication. The following graph describes the initial handoff. Maintain local rows with their implementation changes. External dependencies require a current verified receipt from the coordinator.

| Track | Plan | Parent | Slices | Initial prerequisites | State |
| --- | --- | --- | --- | --- | --- |
| 1 | [Shared test design and review](2026-12-14-testing-reliability-review-plan.md) | [#86](https://github.com/the-sarge/skills/issues/86) | R1, R2 | None | Complete (R1 and R2 complete) |
| 2 | Application testing contracts (external, coordinator pointer) | pending | A1 | R1 + R2 | Complete (verified via coordinator receipt) |
| 3 | Protocol library testing contracts (external, coordinator pointer) | pending | L1 | A1 | Complete (verified via coordinator receipt) |
| 4 | [Reusable testing standardization skill](2026-12-14-testing-reliability-adoption-plan.md) | [#89](https://github.com/the-sarge/skills/issues/89) | S1 | L1 | Complete (S1 complete) |

R1 and R2 can proceed in parallel in separate worktrees. Start with R1 if only one worker is available. Reconcile edits to shared instructions and this index when the base advances. A1 consumes both merged behaviours. L1 needs A1’s application findings for the portability comparison. S1 follows L1 and incorporates both pilot outcomes. Keep private mappings and raw evidence at their origin. Share only safe abstractions.

No work is needed on reviewer comparisons, blanket deadlines, repeat quotas, CI expansion or RAS changes. Preserve single ownership, authority completeness and zero transitional seams. Each child maps to one fresh context and one independently green change. Use the shared review loop, verify the merge, record the development journal and reconcile the issue, task and successor pointers.
