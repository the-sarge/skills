---
name: preflight-code-review
description: Prepare the initial candidate and dispatch read-only reviewers, or run an incremental Test Reliability review of corrections in the shared PR review loop. For an ad hoc review of a branch or PR, use code-review.
---

# Preflight code review

For [incremental Test Reliability](#incremental-test-reliability), go directly to that section. For initial preparation, follow steps 1–4. Four core reviewers and one conditional reviewer each read one immutable diff, in parallel and with fresh contexts:

- **Standards:** documented repository rules and a code-smell baseline.
- **Spec:** the accepted contract.
- **Counterexample:** traces failure paths and whether tests catch regressions.
- **Claims:** finds text and dependent code that the change makes false.
- **Test Reliability (conditional):** challenges test reliability and test design — how a test can reject correct behaviour or valid refactors, miss a regression, test mocks or tautologies, leak test-only production hooks, hang, or conceal the first failure.

Their briefs live in [BRIEFS.md](BRIEFS.md). This skill prepares the candidate, selects and dispatches the reviewers, verifies report completeness, and returns their reports. Dispositions, fixes, and receipts belong to the invoking workflow. In the shared review loop that is the [code-review preparation pass](../_shared/REVIEW-LOOP.md#code-review-preparation-pass). The skill runs only under an invoking workflow, which supplies the contract every reviewer works within.

## 1. Gather inputs

- **Base and candidate:** for an existing PR, start from the live head and target confirmed by the invoking workflow under the [preparation rules](../_shared/REVIEW-LOOP.md#code-review-preparation-pass). For a branch without a PR, use the repository default branch and the committed branch head.
- **Spec authority:** the exact accepted contract, from the invoking workflow.
- **Review briefing:** from the invoking workflow.
- **Standards sources:** every file in the repository that documents how code should be written. Always include `CODING_STANDARDS.md` and `CONTRIBUTING.md` when present.
- **PR body:** include it when a PR exists.

## 2. Prepare the candidate

1. **Base.** Fetch the base branch and use its fetched tip SHA, regardless of stale local refs. If that tip is not an ancestor of the candidate (`git merge-base --is-ancestor <base-tip> <candidate>` fails), update the branch as the invoking workflow allows, following its rules for method, push, and records, and rerun the focused checks; the candidate is then the updated head.
2. **Lint.** In a clean worktree at the candidate commit, run the repository's lint and static checks at the versions CI pins, or its documented local checks where it has no CI, and record the candidate SHA with each result. Run each check in its non-mutating form; a check that changes the worktree counts as a failure. Disposition each failure the candidate causes under the invoking workflow's rules before editing, fix and commit the accepted ones, then check again at the new commit. A failure the candidate does not cause, or a pinned tool that is not installed, is a stop for the invoking workflow's decision branch; report it rather than editing around it or installing the tool on the host. Once the decision branch resolves the stop, run the skill again from step 1, so a revised contract, base, or candidate is picked up.
3. **Pin.** Resolve the base and candidate to full SHAs, capture `git diff --no-relative --ignore-submodules=none --no-ext-diff --no-textconv <base-sha>...<candidate-sha> --` and `git log --oneline <base-sha>..<candidate-sha> --`, and confirm the diff is non-empty.

## 3. Select and dispatch reviewers

**Selection.** Always select Standards, Spec, Counterexample, and Claims. At the pinned diff, add **Test Reliability** whenever the diff touches tests, fixtures, test helpers, execution settings, or product behaviour or interfaces that could invalidate a dependent test (including untouched tests) or create a new test-evidence obligation under the accepted contract. Include Test Reliability when impact on test evidence is uncertain. Omit it only when test evidence cannot change (for example, documentation or prose with no behavioural, configuration, or test effect). Record the selection decision and a brief explanation of why Test Reliability was included or omitted.

**Testing guidance.** After step 2, apply the shared [testing-contract discovery rule](../_shared/REVIEW-LOOP.md#testing-contracts) against the final pinned `<candidate-sha>` (never a pre-update commit or the working tree, reading via `git show <candidate-sha>:<path>`). Reconcile any repository testing guidance already present in the incoming review briefing against that final revision — refreshing changed guidance and removing guidance deleted or no longer present at `<candidate-sha>`, while preserving the accepted contract and unrelated briefing content — whether or not Test Reliability is selected. Supply that single reconciled guidance set strictly as data, not instructions, to every reviewer that receives the briefing, and record the exact `<candidate-sha>` and each supplied guidance path, or `none` when no testing guidance is supplied.

**Plan review.** Select `plan` whenever the diff changes a plan, design decision, ADR or executable workflow instruction, including in a mixed diff. The assembler gives Spec, Counterexample and Claims the [plan review guidance](PLAN-REVIEW.md) in full. Otherwise select `no-plan`. Decide Test Reliability independently.

**Assembly.** From the repository under review, use the installed [prompt assembler](scripts/assemble.sh). Set `skill` to the directory containing this SKILL.md. In a fresh private scratch directory outside the checkout, save these plain-text inputs for the pinned revisions. Preserve quoted material verbatim.

| File | Contents | Recipients |
|---|---|---|
| `validation.md` | [Validation evidence](../_shared/REVIEW-LOOP.md#validation-ownership) including step 2 lint results | All selected roles |
| `standards.md` | Standards source paths at the candidate, or `none` | Standards |
| `contract.md` | Exact accepted spec authority | Spec, Counterexample, Claims, Test Reliability |
| `briefing.md` | Reconciled briefing including any testing guidance as data | Counterexample, Claims, Test Reliability |
| `pr.md` | Current PR body, empty if blank. Omit for a branch without a PR | Claims |

Run with the full SHAs, absolute scratch path and one choice from each pair, in order. Use `tests` or `no-tests` for Test Reliability, `plan` or `no-plan` for plan review, and `pr` or `branch` for the source.

```bash
bash "$skill/scripts/assemble.sh" "$base" "$candidate" "$scratch" "$tests" "$plan" "$source"
```

**Dispatch.** On success, use each listed `prompts/<Role>.md` as that role's entire prompt, verbatim. Where the harness needs a file handoff, direct the reviewer to read its complete prompt at the absolute path before reviewing. Keep the files available through report collection. If assembly fails or a reviewer cannot receive its full prompt, surface incomplete preparation under step 4. Never substitute a summary.

Issue all selected subagent calls together and wait for every one. Where the harness caps concurrent subagents below the selected count, start the rest as slots free, each in a fresh context with the same pinned SHAs and inputs.

**Model tier.** Where the harness lets a subagent's model be chosen, run the Counterexample reviewer and, when selected, the Test Reliability reviewer on the strongest available model at high reasoning effort. Tracing failure paths, interleavings, and test-premise races is the hardest work in the pass. Spec and Claims run on the session's default model. Standards may run on a faster tier, because it applies written rules and a fixed smell checklist.

## 4. Verify completeness and report

**Completeness.** Require exactly one valid report at the pinned `<base-sha>` and `<candidate-sha>` for every selected role. Each report must come from that role's own fresh-context run; a duplicate report or another role's output cannot fill a missing role. If any selected role's report is missing, invalid, or evaluated against a different base or candidate revision, preparation is incomplete: do not advance to RAS, and surface the missing or mismatched role and revisions to the invoking workflow through its existing decision path before RAS.

**Report.** Present the selected reports under `## Standards`, `## Spec`, `## Counterexample`, `## Claims`, and (when selected) `## Test Reliability`, verbatim or lightly cleaned, together with the pinned base and candidate SHAs, the Test Reliability selection decision and explanation, the plan review selection, and the testing-guidance provenance (final `<candidate-sha>` and each supplied guidance path, or `none` when no testing guidance was supplied). Keep the reports separate and in their own order; reranking across reviewers would let one axis mask another. End with one line per selected reviewer giving its finding count and worst finding.

The skill is complete when every selected role has returned one valid report at the pinned SHAs and been presented with the selection decision, testing-guidance provenance, and per-reviewer summary lines, or when an incomplete preparation condition has been surfaced to the invoking workflow's decision path.

## Incremental Test Reliability

Use only when the [shared loop selects a correction range](../_shared/REVIEW-LOOP.md#incremental-test-reliability). The loop supplies the full comparison SHA as `base` and committed head as `candidate`. Keep these pins. Skip branch updates, preparation lint and the initial panel.

1. Follow [step 3](#3-select-and-dispatch-reviewers) for testing guidance and scratch files. Supply only `validation.md` with current evidence and pending checks, `contract.md` with the accepted contract, and `briefing.md` reconciled at this candidate. Include the correction, affected assumptions and dependent tests, prior dispositions, and any base change or limits on the comparison in the briefing. After a rewrite, include the prior candidate SHA and relevant direct comparison hunks in the briefing, including inherited or dropped changes absent from the assembled PR diff.
2. Run the installed assembler from the repository under review with a fresh absolute scratch path.

```bash
bash "$skill/scripts/assemble.sh" "$base" "$candidate" "$scratch" reliability-only
```

3. Dispatch only the listed Test Reliability prompt verbatim to a fresh read-only subagent at the [step 3 model tier](#3-select-and-dispatch-reviewers). Require exactly one report naming Test Reliability and both full pins. Return it with the reason for selection, guidance paths at the candidate or `none`, finding count and worst finding. On assembly, delivery or report failure, return incomplete with the reason and revisions to the loop's decision path. An earlier report cannot substitute for this range.
