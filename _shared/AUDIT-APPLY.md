# Applying approved audit changes

After the audit skill confirms approval, baseline and scope, use the target repository's existing branch and worktree workflow to implement only the requested portion of the approved plan. Run focused checks and commit.

Follow [PR composition](IMPLEMENTATION-PRACTICES.md#pr-composition). For receipt-dependent issues, apply the [issue-closing rule](MERGE-PATH.md#issue-closing-rule). Before pushing, confirm the head branch has no open PR or exactly one matching draft for the intended target. If the PR is ready, the destination conflicts or its state is uncertain, stop before pushing and report the blocker. Otherwise push, open or update the draft and confirm its head, target and draft status before continuing.

Choose one path from the operator's explicit request. The same request can approve changes and select a continuation. Repository rules govern how to perform authorized steps and grant no additional authority.

| Operator request | Action and stopping point |
| --- | --- |
| Apply (default) | Stop at the draft before review. Report the PR number, URL, head and focused check results. |
| Apply and review | Run [`loop-review`](../loop-review/SKILL.md) with a draft requirement. Before every review push and before reporting success, confirm the same PR is still open in draft on the intended target. Stop if it is ready, conflicting or uncertain. |
| Apply and merge (with or without mentioning review) | Run [`loop-review-merge`](../loop-review-merge/SKILL.md) directly. It includes review and owns completion through merge and follow-up. |

Only an explicit merge request authorizes final certification, marking the draft ready, initiating or monitoring hosted CI, and merging. For either continuation, pass the approved subset, its boundaries and the target workflow's prerequisites to the selected skill. Enforce those prerequisites at each phase where the workflow requires them. If a required check cannot be honored or the path is blocked, stop and report the blocker without switching paths.

Preserve the selected skill's reporting and stop conditions. End every report with a recommendation based on the changes and their outcome, including when no further action is needed.
