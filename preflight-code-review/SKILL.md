---
name: preflight-code-review
description: Preflight a pinned diff with four parallel read-only reviewers before RAS review. Use when planit or implement-architecture-slice runs its code-review preparation pass, or when the user asks to preflight a branch or PR. For an ad hoc two-axis review, use code-review.
---

# Preflight code review

Four reviewers each read one immutable diff, in parallel and with fresh contexts:

- **Standards:** documented repository rules and a code-smell baseline.
- **Spec:** the accepted contract.
- **Counterexample:** breaks the runtime behaviour.
- **Claims:** finds text and dependent code that the change makes false.

Their briefs live in [BRIEFS.md](BRIEFS.md). This skill prepares the candidate, dispatches the reviewers, and returns their reports. Dispositions, fixes, and receipts belong to the invoking workflow. In the shared review loop that is the [code-review preparation pass](../_shared/REVIEW-LOOP.md#code-review-preparation-pass). Run standalone, with no invoking workflow, the skill changes nothing and runs nothing from the candidate: it skips step 2 except **Pin**, reports the base and checks as unchecked, and hands the reports to the user.

## 1. Gather inputs

- **Base and candidate:** the invoking workflow supplies the default branch as the base. Standalone, use the user's fixed point, or ask for one. The candidate is the committed branch head.
- **Spec authority:** the invoking workflow supplies the exact accepted contract, and it takes precedence. Standalone, use the spec the user names; otherwise look for one in this order: issue references in the commit messages, then a spec file under `docs/`, `specs/`, or `.scratch/` matching the branch. If none exists, the Spec reviewer reports "no spec available".
- **Review briefing:** from the invoking workflow. Standalone, write a short one: the supported input domain, the representation owner and guarantee level (marked unknown where nothing establishes them), the non-goals, and what is out of scope. Without a spec, the briefing names the repository's documented behaviour at the base as the contract, treats the changed text at the candidate as claims to check against the code, and asks the Counterexample and Claims reviewers to list what they could not assess without one.
- **Standards sources:** every file in the repository that documents how code should be written. Always include `CODING_STANDARDS.md` and `CONTRIBUTING.md` when present.
- **PR body:** include it when a PR exists.

## 2. Prepare the candidate

1. **Base.** Fetch the default branch and take its fetched tip SHA as the base, whatever local ref was supplied. If that tip is not an ancestor of the candidate (`git merge-base --is-ancestor <default-tip> <candidate>` fails), update the branch as the invoking workflow allows, following its rules for method, push, and records, and rerun the focused checks; the candidate is then the updated head.
2. **Lint.** In a clean worktree at the candidate commit, run the repository's lint and static checks at the versions CI pins, or its documented local checks where it has no CI, and record the candidate SHA with each result. Run each check in its non-mutating form; a check that changes the worktree counts as a failure. Disposition each failure the candidate causes under the invoking workflow's rules before editing, fix and commit the accepted ones, then check again at the new commit. A failure the candidate does not cause, or a pinned tool that is not installed, is a stop for the invoking workflow's decision branch; report it rather than editing around it or installing the tool on the host. Once the decision branch resolves the stop, resume the skill at this step.
3. **Pin.** Resolve the base and candidate to full SHAs, capture `git diff <base-sha>...<candidate-sha>` and `git log --oneline <base-sha>..<candidate-sha>`, and confirm the diff is non-empty.

## 3. Dispatch the four reviewers

Issue all four subagent calls together and wait for every one. Where the harness caps concurrent subagents below four, start the rest as slots free, each in a fresh context with the same inputs. Each prompt carries:

- the pinned SHAs, the diff command, and the commit list;
- the reviewer's own brief from [BRIEFS.md](BRIEFS.md);
- the [rules for every reviewer](BRIEFS.md#rules-for-every-reviewer).

Each reviewer also gets its own inputs:

| Reviewer | Inputs |
|---|---|
| Standards | the standards sources |
| Spec | the spec authority |
| Counterexample | the contract and the review briefing |
| Claims | the contract, the review briefing, and the PR body |

**Model tier.** Where the harness lets a subagent's model be chosen, run the Counterexample reviewer on the strongest available model at high reasoning effort. Tracing failure paths and interleavings is the hardest work in the pass. Spec and Claims run on the session's default model. Standards may run on a faster tier, because it applies written rules and a fixed smell checklist.

## 4. Report

Present the four reports under `## Standards`, `## Spec`, `## Counterexample`, and `## Claims`, verbatim or lightly cleaned, with the pinned base and candidate SHAs. Keep them separate and in their own order; reranking across reviewers would let one axis mask another. End with one line per reviewer giving its finding count and worst finding.

The skill is complete when all four reports have returned and been presented against the pinned SHAs.
