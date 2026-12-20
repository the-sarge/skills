# Applying approved audit changes

After the audit skill confirms approval, baseline and scope, use the target repository's existing branch and worktree workflow to implement only the requested portion of the approved plan. Run focused checks and commit.

Follow [PR composition](IMPLEMENTATION-PRACTICES.md#pr-composition) and the [issue-closing rule](MERGE-PATH.md#issue-closing-rule) for receipt-dependent issues. Before pushing, confirm the head branch has no open PR or exactly one matching draft for the intended target. If the PR is ready, the destination conflicts or its state is uncertain, stop before pushing and report the blocker. Otherwise push, open or update the draft and confirm its head, target and draft status before continuing.

Choose one path from the operator's explicit request. The same request can approve changes and select a continuation. Repository rules govern how to perform authorized steps and grant no additional authority.

| Operator request | Action and stopping point |
| --- | --- |
| Apply (default) | Stop at the draft before review. Report the PR number, URL, head and focused check results. Recommend a next step based on the changes. |
| Apply and review | Run [`loop-review`](../loop-review/SKILL.md) and leave the reviewed PR in draft. |
| Apply and merge (with or without mentioning review) | Run [`loop-review-merge`](../loop-review-merge/SKILL.md) directly. It includes review and owns completion through merge and follow-up. |

Only an explicit merge request authorizes final certification, marking the draft ready, initiating or monitoring hosted CI, and merging. For either continuation, give the selected skill the approved subset and its boundaries as the review contract. Follow its reporting and stop conditions. If blocked, report the blocker and recommend a next step without switching paths.
