# Applying approved audit changes

After the audit skill confirms approval, baseline and scope, use the target repository's existing branch and worktree workflow to implement only the requested portion of the approved plan. Run focused checks, commit, push and open a draft PR following [PR composition](IMPLEMENTATION-PRACTICES.md#pr-composition).

Choose one path from the operator's explicit request. The same request can approve changes and select a continuation. Repository rules govern how to perform authorized steps and grant no additional authority.

| Operator request | Action and stopping point |
| --- | --- |
| Apply (default) | Stop at the draft before review. Report the PR number, URL, head and focused check results. Recommend a next step based on the changes. |
| Apply and review | Run [`loop-review`](../loop-review/SKILL.md) and leave the reviewed PR in draft. |
| Apply and merge (with or without mentioning review) | Run [`loop-review-merge`](../loop-review-merge/SKILL.md) directly. It includes review and owns completion through merge and follow-up. |

Only an explicit merge request authorizes final certification, marking the draft ready, initiating or monitoring hosted CI, and merging. For either continuation, give the selected skill the approved subset and its boundaries as the review contract. Follow its reporting and stop conditions. If blocked, report the blocker and recommend a next step without switching paths.
