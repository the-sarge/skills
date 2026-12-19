---
name: ras-verify
description: >-
  Use to run or guide a one-shot `ras verify` of a prior RAS review or consideration run, optionally pinned to a PR head SHA or model profile. Use for requests such as "run ras verify", "verify this review run", "check whether the fixes resolved that RAS review", or "verify this consideration run". Do not use for a complete review/fix/fresh-review loop; use `loop-review` for that.
---

# RAS Verify

Use `ras verify` when the user wants RAS to check whether a changed PR head or local consideration document resolves findings from one prior RAS run.

## Operating Model

`ras verify <run-id>` dispatches by the stored run type. For GitHub PR review runs, it verifies the live PR head against the prior synthesis. For consideration runs, it verifies the current local document in a matching source-aware checkout. The command stores verification artifacts and prints a verification synthesis.

## Before Running

1. Confirm the current directory is the intended git repository.
2. Inspect `git status --short --branch`; `ras verify` warns on dirty checkouts because verifier agents run in detached worktrees and may ignore dirty files that are not committed, pushed, or explicit consideration target/context files.
3. Confirm the prior run id from the user, the previous RAS output, `ras status <run-id> --json`, or `ras serve`.
4. For PR review verification, when the user or workflow needs protection against verifying the wrong commit, use `--head <40-character-sha>` with the commit you expect RAS to verify. Take it from the pushed checkout, never from the live PR, because `--head` only fails when the two differ.
5. For consideration verification, do not pass `--head`; RAS uses stored source metadata and document fingerprints.
6. Check `.ras/config.yaml`, then `~/.config/ras/config.yaml` if verifier agent, model profile, or source identity behavior matters.
7. When verification belongs to an engineering review loop, recover the source review's accepted contract and findings required by the shared [review briefing](../_shared/REVIEW-LOOP.md#review-briefing). Verification is scoped to those accepted findings; it is not a fresh review.
8. For PR verification, apply [validation ownership](../_shared/REVIEW-LOOP.md#validation-ownership) to the fixes. Record relevant check results against the pushed revision. Verifiers inherit the source review's operator prompt, including its original evidence. Keep updated results with the fix record and never credit an earlier run to a changed head.

## Run Pattern

Verify a prior run:

```bash
ras verify <run-id>
```

Pin PR verification to the commit you pushed, after confirming it is the live PR head:

```bash
head="$(git rev-parse HEAD)"
gh pr view <pr> --repo <owner>/<repo> --json headRefOid --jq .headRefOid # must print $head
ras verify <run-id> --head "$head"
```

Use a model profile when requested:

```bash
ras verify <run-id> --model-profile deep-review
```

Use offline verifier guidance when live URL probes, downloads, or package fetches are inappropriate:

```bash
ras verify <run-id> --offline
```

## Handling Output

Wait for the command to finish and read the final verification synthesis. Apply the [RAS run outcomes](../_shared/REVIEW-LOOP.md#ras-run-outcomes) rule to this verification’s own outcome, independently of the source review. Do not infer success from silence or from an exit code alone.

For PR verification, inspect `detail.verifications[].structured.outcome` in `ras status <source-run-id> --json` for the just-completed attempt at the pinned head. A recorded `delivery_status=partial` requires a stop even with `outcome_status=complete` because coverage of prior findings can omit a rejected new concern. Preserve the branch and report incomplete delivery or an uncertain attempt match. A complete system-derived unchanged-source result legitimately has no agent delivery status. Judge its findings on their merits.

If RAS leaves a finding open because a different remedy was used, compare the result and evidence with the original obligation. Report the RAS judgment separately from your conclusion about any remaining violation.

While `ras verify` is actively running, monitor that command's own output as the primary progress source. Use `ras status`, `ras show`, `ras report`, or `ras serve` for explicit diagnostics or after verification completes rather than as a polling loop, and do not run cleanup/admin mutations while verification may still own local state.

When reporting back, include the verified run id, PR or consideration target, head SHA when used, RAS's verification judgment, the implementing agent's disposition of every unresolved or new finding when this is part of a manual review loop, the precise invariant and enforcement owner for any counterexample, command failures, and where to inspect artifacts with `ras status <run-id> --json`, `ras show <run-id> --json`, `ras report <run-id>`, or `ras serve`.

## Safety Notes

- Do not verify against an unpushed or stale local commit; when verification gates a PR update, pin `--head` to the commit you pushed, as step 4 describes.
- Do not assume unrelated uncommitted local files are visible to verifier agents; commit/push them, include them as consideration context refs, or treat true dirty-workspace verification as outside current `ras verify` behavior.
- In a manual review loop, feed verification output through the shared [finding disposition](../_shared/REVIEW-LOOP.md#finding-disposition), [approach stops](../_shared/REVIEW-LOOP.md#approach-stops), and [bounded review algorithm](../_shared/REVIEW-LOOP.md#bounded-review-algorithm). A recorded `defer` or `reject` finding may remain open in RAS without holding the loop open.
- Do not treat consideration verification as applying changes to the caller checkout; it only verifies the current source-aware document state.
- Do not hide verifier failures, missing verifier agents, parse failures, or source identity mismatches.
