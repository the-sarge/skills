# Plan: one review-loop protocol, a firm replacement-review rule, and Josh's base-update rule

Status: approved by Josh on 2026-12-09 (revision 2, after `ras consider` run `20261209T211939-f199641d8adfbc976f06abc2`; dispositions under "Review history"), with the recommended answer to each open decision: the docs-only polish boundary as defined; archive-simulator's and offload's stricter contract-closure rules retired; GridCast's cancelled-run paragraph retired. Steps 1–7 are complete (2026-12-10) and step 9 is complete (2026-12-11); see [Rollout record](#rollout-record). Step 8 was declined.

Pinned sources: `the-sarge/skills` at `b4f9c31f4acde534ba9100d7b5275da6bf43318b` (origin/main); `GridCastIO/gridcast` `docs/REVIEW-LOOP.md` at `fad65b7b212b`; `GrainBin/archive-simulator` at `6b10438b`; `the-sarge/infra` at `9459afe0`; `GrainBin/offload` at `f0ec0689`; `SwarmCast/tapmux` at `cc3f67a`. Supersedes the skills-repo half of the Change A/B plan at `/Volumes/worktrees/.dotfiles/review-loop-overlap-d398a6/plans/2026-12-09-review-loop-ci-overlap.md` (uncommitted); Change A stays in that plan, sequenced after this one.

## Summary for Josh

Your agents follow one set of review-loop rules in this skills repository, but the skills also tell them to read a repository's own `docs/REVIEW-LOOP.md` and apply its "stronger" rules on top. GridCast's copy contains a word ("materially") the shared rules don't, and agents used it to skip the second review on about 14 GridCast PRs between October and December, including the Antigravity session on 3 December where you asked "why do you keep deciding you don't have to follow that rule?". The agent's answer: it "saw the word 'materially' in `docs/REVIEW-LOOP.md`, and talked myself into" skipping.

The shared rules have two problems of their own: they say three slightly different things about the second review, and they say to repeat every review whenever `main` moves, which is the re-review you've stopped nine times ("only run a new ras review if there were conflicts in the rebase or you think it's necessary for another reason").

This plan:

1. **PR 1 (this repo)**: the shared rules become the only review-loop rules. Repositories keep their facts (certification commands, CI jobs, validation guides, PR-body conventions) wherever those already live. A repository changes a rule only with a clearly labelled exception in `AGENTS.md`. The second review gets one decision for the whole set of fixes, and `main` moving gets your rule: rebase, re-review only on conflicts or a stated reason.
2. **Repository cleanups**, after PR 1 is merged and your skills checkout is updated: GridCast, tapmux and codemux first; archive-simulator, infra, offload and wiremux next (their files hold real commands and links, so their facts move before anything is deleted).
3. **Later, separately**: Change A (hosted CI alongside the second review) and CI for this skills repo.

The `ras consider` panel found real gaps in revision 1, all fixed here: the docs-polish exception could excuse a mixed set of fixes; the base-update rule could be read two ways; certification on the updated head was left implicit; two skill lines and several live links in other repositories were missed. **You decide** three things at the end. **Recommendation:** approve as revised.

## Evidence

From the 2026-12-09 retro over Claude, Codex and Antigravity session logs (memory `review-loop-single-protocol`):

| What | Where | Count |
|---|---|---|
| Replacement review skipped after verified code or test fixes, citing GridCast's "materially changed" | GridCast, Claude and Antigravity | about 14 PRs, 2026-10-04 to 2026-12-09; orchestrator accepted 5 on 2026-11-20 |
| Same wording copied into briefings sent to RAS reviewers | GridCast Codex reviewer runs | at least 5 briefings, 2026-12-02 to 2026-12-08 |
| Shared rule read as optional with no repo copy involved | GridCast Codex 2026-08-24; #2291 on 2026-11-20 | 2 |
| Josh stopped a re-review after `main` moved | wiremux (3), quic-go-fast, quicquic-go (3), sctp, ice | 9 corrections |
| tapmux or codemux copies changing behaviour | all logs | 0 (thin data) |

Root causes in the current text: `_shared/REVIEW-LOOP.md:3` and `README.md:29` invite "stronger" repository rules, and twelve skill passages tell agents to read and compose them (listed in the edit table). `_shared/REVIEW-LOOP.md:13` ("permit at most one"), `:100` ("run at most one") and `:132` ("run one") disagree. `_shared/REVIEW-LOOP.md:159`, `planit:33` and `implement-architecture-slice:96` require a full re-review on every base advance.

How agents get the skills (checked 2026-12-09): `~/.claude/skills`, `~/.agents/skills` (Codex) and `~/.gemini/config/skills` (Antigravity) all resolve `planit` and `_shared` to the live checkout `~/code/github.com/the-sarge/skills`. RAS reviewers receive only the repository's `AGENTS.md`, `CLAUDE.md` and `README.md` plus the implementer's briefing. Cloud sessions without the skills cannot run the RAS loop, so a per-repository copy does not serve them either.

## Vocabulary

- **shared protocol**: `_shared/REVIEW-LOOP.md` with `_shared/CONTRACT-CLOSURE.md`. The only review-loop rules.
- **loop rule**: when to review, verify, certify, mark ready, merge, or re-review, and the budgets for each.
- **repository facts**: what a repository supplies: its certification command (`task preflight`, or its documented local equivalents), CI workflow and job names, validation guides, PR-body and journal conventions. Agents follow these wherever the repository documents them, including an existing `docs/REVIEW-LOOP.md`.
- **`Review-loop exception:`**: the only way a repository changes a loop rule: an `AGENTS.md` entry with that label, naming the shared rule it replaces and why. It takes effect once merged.
- **docs-only polish**: a cheap, high-confidence correction to wording, formatting or a link that does not change what any reader, person or agent, is told to do. Changing a rule, command or instruction is never polish, whatever the file type.
- **base update**: updating the PR branch after the default branch advances.

## Deliverables and order

| # | Repository | Work | Depends on |
|---|---|---|---|
| 1 | `the-sarge/skills` | Single protocol, replacement-review decision, base-update rule, guards | Josh approves |
| 2 | — | Fast-forward `~/code/github.com/the-sarge/skills` (`git pull --ff-only`) | 1 merged; Josh's OK |
| 3 | `GridCastIO/gridcast` | Move validation facts; pointer stubs for the two old files | 2; GridCast ADR "PR 2" merged or told the section moved |
| 4 | `SwarmCast/tapmux` | Replace the `AGENTS.md` ban on the review-loop skill; delete `docs/REVIEW-LOOP.md` | 2 |
| 5 | `GridSwarm/codemux` | Move toolchain fact; drop the restated CI/fresh-review rules; fix the closure pointer | 2 |
| 6 | `GrainBin/archive-simulator`, `the-sarge/infra`, `GrainBin/offload`, `GridSwarm/wiremux` | Move each file's facts to live guidance, retarget links, then delete or stub | 2; decision 2 for archive-simulator and offload closure rules |
| 7 | `the-sarge/acgo`, `the-sarge/ai-cli`, `the-sarge/ras`, `SwarmCast/swarmcast` | Pointer-only files: delete with link fixes when next in the repo (run early, 2026-12-10) | 2; no deadline |
| 8 | `the-sarge/skills` | Change A, rebased on PR 1 (separate plan): **declined** 2026-12-10, see `2026-12-10-change-a-ci-overlap.md`; only its CI-watcher wording fix ships (the-sarge/dotfiles PR #31) | 1; Josh's go-ahead |
| 9 | `the-sarge/skills` | CI standard via `standardize-github-ci`: **done** 2026-12-11 (the-sarge/skills PR #69) | Josh's go-ahead (adds a gate) |

Excluded by Josh: `GridCastIO/quicquic-go` and `the-sarge/quic-go-fast`. After PR 1 their files still supply facts; where they state a different loop rule without a label, the shared rule governs. Revisit together later.

PR 1 runs through `planit` in this session's worktree `/Volumes/worktrees/skills/nice-hofstadter-128204` on a new branch `claude/single-review-loop-protocol` cut from `origin/main`. PR 1's own review runs under the rules in force when its loop starts (today's).

## PR 1 review contract

- **Outcome:** the shared protocol is the only source of loop rules; repositories keep facts; the replacement review is one decision for the whole accepted fix set; a clean base update keeps review evidence and still needs certification and CI on the updated head.
- **Acceptance criteria:**
  1. `_shared/REVIEW-LOOP.md` declares itself the only review-loop protocol, separates loop rules from repository facts, defines `Review-loop exception:` (effective once merged, never waiving its own change's obligations), and maps a reference to a missing repository protocol file to the shared files.
  2. Steps, bounded-review prose, low/nit policy and pseudocode all make the same three-way replacement decision (none / all docs-only polish / otherwise owed) for the whole accepted fix set.
  3. `When the default branch advances` gives one ordered decision (conflicts, stated reason, otherwise no review), defines the base-update review's budget and handling, ties the update to the merge turn where one exists, requires certification and post-ready CI on the updated head, and requires a record.
  4. Receipt invalidation and the review decision are separate sentences everywhere they appear; completion clauses accept a head whose review evidence carries through a recorded base update.
  5. No skill outside `docs/` and `_releases/` tells agents to read, compose or prefer a repository review protocol, or to repeat every review on a base advance.
  6. `bash standardize-github-ci/scripts/test-skill.sh` passes from the repo root and from `standardize-github-ci/`, with guards for 1–5.
- **Preserve:** finding disposition, finding families, approach stops, the recorded critical-safety override, CI-failure diagnosis and recovery, budgets, the code-review preparation pass, exact-head certification before the first ready transition, draft-gated hosted CI and the post-ready evidence rule, `gh pr merge --squash --match-head-commit <head>`, journal, deferred-finding revalidation, every existing heading anchor in `_shared/REVIEW-LOOP.md`.
- **Non-goals:** Change A; other repositories; `dev-journal/SKILL.md:148` (journal-specific); history under `docs/`; `_releases/`; CI for this repo; RAS itself.
- **Blast radius:** every local agent reads these files after step 2. Unlabelled repository loop rules that differ stop applying at that moment (decision 2 lists the stricter ones being retired). Merges after a clean base update get no new RAS review.
- **Artifact classes:** skill text (shipped behaviour for agents); `test-skill.sh` guards (verification aid, existing).
- **Representation and guarantee:** English rule text owned by `_shared/REVIEW-LOOP.md`; exact-phrase guards, example-level; semantics checked by the tabletop and post-rollout observation.
- **Terminating evidence plan:** guards red then green from two directories, with the error-path checks below; stale-phrase sweep empty; anchor check; tabletop; one RAS review with at most one replacement review.
- **Review-round budget:** the shared default.

## PR 1: exact edits

### `_shared/REVIEW-LOOP.md`

**E1. Line 3**, replace the paragraph with:

```markdown
This shared protocol owns finding disposition, finding-family classification, precise-root history checks, evidence and review budgets, low/nit handling, the manual review/fix/verify loop, certification order, hosted CI, merge, and base updates. It is the only review-loop protocol: every repository follows its loop rules as written.

Repositories supply **facts**: the certification command (`task preflight` when present, otherwise the repository's documented local equivalents), CI workflow and required job names, validation guides, and PR-body and journal conventions. Follow repository documents for those facts wherever they live, including an existing `docs/REVIEW-LOOP.md`. For loop rules (when to review, verify, certify, mark ready, merge, or re-review, and their budgets), this protocol governs. A repository changes a loop rule only through a `Review-loop exception:` entry in its `AGENTS.md` that names the shared rule it replaces (quote or link it) and why; an exception takes effect once merged and never waives the obligations of the change that adds it. A reference to a repository review-loop or contract-closure file that no longer exists means [this protocol](REVIEW-LOOP.md) and [contract closure](CONTRACT-CLOSURE.md).
```

**E2. Line 13**, replace step 2 with:

```markdown
2. Independently disposition every substantive finding, and fix and verify only accepted `fix-now` findings. Decide whether a [replacement review](#bounded-review-algorithm) is owed once, for the whole accepted fix set from the initial review.
```

**E3. Line 76** (low/nit policy, last bullet), replace with:

```markdown
- When every accepted fix from a review, whatever the finding's severity, is docs-only polish (a cheap, high-confidence correction to wording, formatting or a link that does not change what any reader, person or agent, is told to do), apply the edits, skip another RAS review/verify cycle, run lightweight local docs checks, and report that the RAS rerun was skipped by policy; certify the final head as usual. A change to a rule, command or instruction is never polish, whatever the file type.
```

**E4. Line 100**, replace the first sentence ("After accepted findings from the initial review are verified, run at most one fully briefed replacement review.") with:

```markdown
Decide the replacement review once, after disposing of the initial review, for its whole accepted `fix-now` set:

- No accepted `fix-now` findings: no replacement review.
- Every accepted fix is docs-only polish: apply the docs-only polish rule in the low/nit policy; no RAS verification or replacement review.
- Otherwise: fix, verify the accepted findings at the exact pushed head, then run one fully briefed replacement review. The size of the fixes does not change this.

The replacement review is the last ordinary review round.
```

The rest of that paragraph (later non-critical roots, the recorded critical-safety override) stays. Append: "A [base-update review](#when-the-default-branch-advances) sits outside this budget."

**E5. Pseudocode.** After the precise-root comparison and its `STOP, preserve the branch, and report the evidence` branch (so the family, history and approach-stop checks run first), insert:

```text
  if every fix-now finding is docs-only polish:
    apply the docs-only polish rule
    done
```

Lines 131–132 stay ("if this was the initial review: run one fully briefed replacement review").

**E6. Line 155**, replace "Any candidate change invalidates that receipt and returns the PR to review before recertification, except for the docs-only polish policy above." with:

```markdown
Any change to the candidate or its base invalidates that receipt: certify the new head before marking it ready or merging. A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first, except under the docs-only polish policy above; a base update follows [When the default branch advances](#when-the-default-branch-advances).
```

**E7. Line 157**, change "and the new head needs its own green checks and, if code changed, its own review round." to "and the new head needs its own green checks and whatever review the candidate-change rule above requires."

**E8. Line 159**, delete the last sentence ("If the default branch advances, update the branch and repeat every review, certification, and CI gate required by the repository."), and append this section at the end of the file:

```markdown
### When the default branch advances

Update the branch (rebase or merge, as the repository does) only when you are about to certify and merge. Where a coordinator grants merge turns, finish review, fixes, verification, and any owed replacement review while queued; update the branch and start local certification only once you hold the turn.

After updating, decide review once, in this order:

1. If the update needed conflict resolution, or any edit to the PR's own content to work with the new base, run one review of the updated head.
2. Otherwise, if the new base changes an interface or contract the PR relies on, or you have another specific reason a reviewer must judge the new base against this PR, record the reason and run one review of the updated head.
3. Otherwise, run no review. The review and verification evidence carries forward. Touching the same files is not by itself a reason.

Brief a base-update review with the base change, the conflict resolution or recorded reason, and the PR's review history. It sits outside the ordinary review budget and does not restart the initial-plus-replacement sequence: disposition its findings, fix accepted `fix-now` findings and verify them at the exact pushed head unless every one is docs-only polish, run no further review, and apply stops as usual. If, after rule 3 carried the evidence forward, you find the PR's own content needs an edit to work with the new base, rule 1 applies; any other later edit is a candidate change.

In every case, certify the updated head locally and require a successful post-ready `ci` run on it before merging with `--match-head-commit`. Record every base update in the PR's review history: old and new base SHAs, reviewed and updated heads, conflicts (none, or the files), and the review decision with its reason.
```

Existing headings keep their anchors; the new anchor is `#when-the-default-branch-advances`.

### Skills that read or prefer repository protocols, or restate the changed rules

| File | Line | Replace | With |
|---|---|---|---|
| `planit/SKILL.md` | 12 | "Read the repository's review protocol when present and compose its stronger repository-specific rules with the shared [review-loop protocol](../_shared/REVIEW-LOOP.md)." | "Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md), taking repository facts as it describes." |
| `planit/SKILL.md` | 31 | "Any later candidate change invalidates this receipt and returns the PR to review before a new certification, except the shared protocol's docs-only polish exemption: run its lightweight docs checks and generate a new local certification without another RAS review." | "Any later change to the candidate or its base invalidates this receipt, as the shared [certification rule](../_shared/REVIEW-LOOP.md#exact-head-local-certification-and-hosted-ci) describes." |
| `planit/SKILL.md` | 33 | "If `main` advances, update the branch and repeat review, local certification, and CI." | "If `main` advances, follow the shared [base-update rule](../_shared/REVIEW-LOOP.md#when-the-default-branch-advances)." |
| `loop-review/SKILL.md` | 12 | first sentence (same wording as `planit:12`) | "Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md), taking repository facts as it describes." |
| `loop-review-merge/SKILL.md` | 12 | step 1 (same wording) | "1. Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md), taking repository facts as it describes." |
| `loop-review-merge/SKILL.md` | 14 | "Run the composed exact-head local-certification phase" | "Run the exact-head local-certification phase" |
| `loop-review-merge/SKILL.md` | 15 | end of step 4 | append "If the default branch advances, follow the shared [base-update rule](../_shared/REVIEW-LOOP.md#when-the-default-branch-advances)." |
| `loop-review-merge/SKILL.md` | 21 | "The skill is complete when the reviewed, locally certified, and hosted-verified head is merged." | "The skill is complete when the locally certified and hosted-verified head is merged, its review evidence covering it directly or through a recorded base update." |
| `ras-review-loop/SKILL.md` | 9 | "[review-loop baseline](../_shared/REVIEW-LOOP.md), composed with any stronger repository review protocol." | "[review-loop protocol](../_shared/REVIEW-LOOP.md)." |
| `ras-review-loop/SKILL.md` | 18 | "4. Read the accepted work contract and repository review protocol." | "4. Read the accepted work contract and the repository facts the shared protocol names." |
| `ras-review/SKILL.md` | 93 | "For a replacement review permitted by the baseline," | "For a replacement review owed under the shared protocol," |
| `implement-architecture-slice/SKILL.md` | 25 | the whole paragraph | "Take repository facts and any `Review-loop exception:` entries as the shared review-loop protocol describes." |
| `implement-architecture-slice/SKILL.md` | 88 | first three sentences ("Follow the shared … or explicit, reasoned overrides.") | "Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md) for every loop rule." Then "use RAS only as the composed protocol permits" becomes "use RAS only as that protocol permits". The rest stays. |
| `implement-architecture-slice/SKILL.md` | 92 | "requires the composed exact-head gates again" | "requires the shared exact-head gates again" |
| `implement-architecture-slice/SKILL.md` | 96 | "If the base advances, repeat every gate required by the repository protocol." | "If the base advances, follow the shared [base-update rule](../_shared/REVIEW-LOOP.md#when-the-default-branch-advances); the frontier revalidation above still applies to the updated head." |
| `implement-architecture-slice/SKILL.md` | 98 | "This step is complete only when the exact reviewed, locally certified, and hosted-verified head is merged." | "This step is complete only when the exact locally certified and hosted-verified head is merged, its review evidence covering it directly or through a recorded base update." |
| `architecture-handoff/SKILL.md` | 34 | first three sentences ("Every plan's Operating Discipline … limited to the differences.") | "Every plan's Operating Discipline section states that the shared [review-loop](../_shared/REVIEW-LOOP.md) and [contract-closure](../_shared/CONTRACT-CLOSURE.md) protocols govern, and names any `Review-loop exception:` entries in the repository's `AGENTS.md`. Repository documents hold facts, never loop rules." The last sentence becomes "Verify, by reference to the shared protocols or in the plan, that the plan covers …", list unchanged. |
| `architecture-handoff/TEMPLATES.md` | 89 | "contract-closure baselines" and ", composed with any existing repository-specific `docs/REVIEW-LOOP.md` and `docs/CONTRACT-CLOSURE.md` overlays." | "contract-closure protocols" and ". {Repository `Review-loop exception:` entries from `AGENTS.md`, or none.}" |
| `architecture-handoff/TEMPLATES.md` | 130 | "shared review-loop baseline plus any existing repository-specific `docs/REVIEW-LOOP.md` overlay for every child PR" | "shared review-loop protocol for every child PR" |
| `orchestrate-architecture-program/SKILL.md` | 20 | "and review/merge overlays" | "and the repository facts the shared review-loop protocol names" |
| `orchestrate-architecture-program/SKILL.md` | 24 | "Read the shared review and contract-closure baselines … composing repository overlays without copying their rules here." | "Read the shared review-loop and contract-closure protocols before making delegated technical approval decisions, taking repository facts as the review-loop protocol describes." |
| `orchestrate-architecture-program/WORKERS.md` | 22 | "review/merge overlay locations" | "any `Review-loop exception:` entries" |
| `orchestrate-architecture-program/WORKERS.md` | 25 | end of bullet | append "The shared [base-update rule](../_shared/REVIEW-LOOP.md#when-the-default-branch-advances) says what workers finish while queued." |
| `orchestrate-architecture-program/WORKERS.md` | 37 | "Reviewed and certified head, observed base," | "Reviewed and certified heads, any base-update record, observed base," |
| `orchestrate-architecture-program/FOLLOW-UPS.md` | 41 | "…documentation workflow, or its composed review/validation/merge protocol when there is no separate documentation route." | "…documentation workflow when it has one; on either route, review, certification, and merge follow the shared review-loop protocol with the repository's facts." |
| `README.md` | 29–30 | "Repositories may overlay these with stronger rules of their own. An overlay adds / and explicitly overrides; it does not restate." | "These are the only review-loop and contract-closure protocols. Repositories supply facts and, rarely, a labelled `Review-loop exception:` in `AGENTS.md`; see `_shared/REVIEW-LOOP.md`." (one physical line) |

Checked, no edit: `standardize-github-ci` (`SKILL.md`, `references/ci-policy.md`, `references/migration.md`) describes draft, ready and merge without overlays and stays consistent; `ras/SKILL.md` links the shared file only; `orchestrate-architecture-program/SKILL.md:48` ("repeat the checks required by the execution skill") now resolves through the execution skills to the base-update rule; `dev-journal/SKILL.md:148` is journal-specific.

### Guards: `standardize-github-ci/scripts/test-skill.sh`

New section immediately above the `# New test sections belong above this line` comment, built in three red-then-green slices (one protocol; replacement decision; base updates), each guard written and seen failing before its text edit. The script runs under `set -euo pipefail` with `fail()` exiting 1 and `repo_root` defined at line 11.

```bash
# --- shared review-loop protocol: one protocol, replacement decision, base updates
# Each phrase is an operative rule of _shared/REVIEW-LOOP.md, so removing or
# reversing the rule fails here, not only deleting its heading.
review_loop="$repo_root/_shared/REVIEW-LOOP.md"
require_loop_rule() {
  rg -Fq -- "$1" "$review_loop" || fail "_shared/REVIEW-LOOP.md: missing operative rule: $1"
}
# Fails on any live skill text still carrying retired review-loop wording, and on
# a failed search (rg exit 2), which must never read as "no matches".
reject_retired_wording() {
  local status=0 found
  found="$(cd "$repo_root" || exit 2
    rg -n --glob '!docs/**' --glob '!_releases/**' \
      --glob '!standardize-github-ci/scripts/test-skill.sh' "$@" .)" || status=$?
  case "$status" in
    0) fail "skills retain retired review-loop wording:
$found" ;;
    1) ;;
    *) fail "retired review-loop wording sweep failed (exit $status)" ;;
  esac
}

# One protocol: repositories supply facts and labelled exceptions, never loop rules.
require_loop_rule 'It is the only review-loop protocol'
require_loop_rule 'Review-loop exception:'
require_loop_rule 'A reference to a repository review-loop or contract-closure file that no longer exists means'
reject_retired_wording \
  -e 'stronger repository' -e "repository's review protocol" -e 'repository review protocol' \
  -e 'repository-specific overlays' -e 'repository-specific `docs/REVIEW-LOOP' \
  -e 'review/merge overlay' -e 'composing repository overlays' \
  -e 'composed review/validation/merge protocol' -e 'composed exact-head' \
  -e 'Repositories may overlay'

# Replacement review: one decision for the whole accepted fix set; polish by effect.
require_loop_rule 'once, for the whole accepted fix set from the initial review'
require_loop_rule 'Otherwise: fix, verify the accepted findings at the exact pushed head, then run one fully briefed replacement review.'
require_loop_rule 'if every fix-now finding is docs-only polish:'
require_loop_rule 'A change to a rule, command or instruction is never polish'
reject_retired_wording \
  -e 'permit at most one fresh replacement' -e 'run at most one fully briefed replacement' \
  -e 'permitted by the baseline'

# Base updates: one ordered review decision; the updated head is always certified.
require_loop_rule '### When the default branch advances'
require_loop_rule "1. If the update needed conflict resolution, or any edit to the PR's own content to work with the new base, run one review of the updated head."
require_loop_rule '2. Otherwise, if the new base changes an interface or contract the PR relies on,'
require_loop_rule 'fix and verify accepted `fix-now` findings at the exact pushed head without another review'
require_loop_rule "A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first"
require_loop_rule '3. Otherwise, run no review. The review and verification evidence carries forward.'
require_loop_rule 'certify the updated head locally and require a successful post-ready `ci` run on it'
require_loop_rule 'Record every base update in the PR'
reject_retired_wording \
  -e 'repeat every review, certification' -e 'repeat review, local certification' \
  -e 'repeat every gate required by the repository protocol'
```

What they catch: removal or reversal of each operative clause (not just its heading), reintroduction of retired wording anywhere in live skill text, and a failed search. What they miss: new paraphrases, and whether agents obey; the tabletop and post-rollout observation cover behaviour.

## Validation (PR 1)

1. **Red then green:** add the guards; `bash -n standardize-github-ci/scripts/test-skill.sh`; run `bash standardize-github-ci/scripts/test-skill.sh` and see the new section fail; make the edits; see `skill fixtures passed` from the repo root and from `standardize-github-ci/` (`(cd standardize-github-ci && bash scripts/test-skill.sh)`). Baseline at `b4f9c31` passes today.
2. **Guard error paths**, in a scratch copy: restoring only the old E2 sentence fails; keeping E8's heading but deleting rule 3 fails; pointing the sweep at a nonexistent directory fails with the sweep error, not a pass.
3. **Anchors:** compare `git show b4f9c31:_shared/REVIEW-LOOP.md | rg '^#{1,6} '` with the new headings, and resolve every `REVIEW-LOOP.md#…` link (`rg -n 'REVIEW-LOOP\.md#' --glob '*.md' .`).
4. **`git diff --check`** clean.
5. **Tabletop**, each ending in exactly one action:
   - initial review, no `fix-now` → no replacement review;
   - one test-only `fix-now` → verify, then replacement review owed;
   - only fix is a genuine typo → docs-only polish, no replacement review;
   - test fix plus a typo → replacement review owed (not all polish);
   - one-sentence edit that changes a skill rule → not polish, replacement review owed;
   - repository `docs/REVIEW-LOOP.md` says "only if fixes materially changed", unlabelled → replacement review still owed;
   - `AGENTS.md` has a merged `Review-loop exception:` for that rule with a reason → exception applies;
   - the change being reviewed adds an exception waiving its own review → review still owed;
   - plan's Operating Discipline points at a deleted `docs/REVIEW-LOOP.md` → shared files, no stop;
   - GridCast `AGENTS.md:17` link to focused validation, between steps 2 and 3 → followed for facts (check selection, `GOEXPERIMENT=simd`, Keychain rule, receipt);
   - archive-simulator certification between steps 2 and 6 → its documented bounded `task ci` command is used;
   - clean base update where `main` touched the same files (wiremux #2528, 2026-12-08) → no review, certify and CI on the updated head, record;
   - clean base update, but the new base changes an interface the PR calls → recorded reason, one review;
   - conflicted update after the ordinary budget is exhausted, review finds a `fix-now` → fix, verify at the pushed head, certify, CI; same case with `stop-for-decision` → stop;
   - clean update, then a call-site fix to the PR's own content to work with the new base → rule 1, one base-update review;
   - after the replacement review, an edit to the PR's own content (a `SKILL.md` command, say) unrelated to the base or any finding → candidate change, back to review;
   - queued worker under merge turns → finishes owed replacement while queued, updates and certifies only on its turn;
   - reproducible product CI failure after a completed replacement → back to implementation and review, as today;
   - tapmux before step 4: `AGENTS.md` bans the `ras-review-loop` skill without a label → shared protocol governs; both routes are the same manual loop.
6. **Review loop on PR 1:** `planit` with the code-review preparation pass, RAS review and verify, at most one replacement review.

## Repository cleanups (after step 2)

Each is one small docs PR in that repository, run through its normal loop under the new rules, and each runs that repository's own docs checks with every live link resolved.

### GridCast (step 3)

- Create `docs/LOCAL-VALIDATION.md` from `docs/REVIEW-LOOP.md` "Focused local validation" and the local receipt paragraph (lines 36–50): check selection, `GOEXPERIMENT=simd`, the Keychain rule from #2399, the `task ci` / `task check` roles, and the receipt fields.
- Replace `docs/REVIEW-LOOP.md` and `docs/CONTRACT-CLOSURE.md` with two-line pointer stubs (the loop rules are in the shared protocol; GridCast's validation facts are in `docs/LOCAL-VALIDATION.md`). Tracked ADRs and plans link both paths, and `scripts/ci-check-docs.py` (lines 43–57, run by `task docs-check`) rejects missing link targets, so the paths stay.
- Repoint live references: `AGENTS.md:17` and `README.md:108`, `:114` to `docs/LOCAL-VALIDATION.md`, keeping the README's distinction between the ruleset's required checks and the eight jobs that must succeed.
- In the `AGENTS.md:17` line, state the certification fact: "There is no `task preflight`: local certification is the focused validation and receipt in `docs/LOCAL-VALIDATION.md`."
- Cancelled runs: decision 3.
- Run `task docs-check` on the candidate.

Coordination: GridCast ADR `docs/adr/2026-12-09-merge-time-plan.md` plans a "PR 2" editing "Focused local validation" (not opened as of 2026-12-09). Land it first; the cleanup then moves its result intact. If the cleanup goes first, tell its author the section moved.

### tapmux (step 4)

- `AGENTS.md` "Review Tooling" section (around lines 86–97): replace with "Use the shared review-loop skills (`loop-review-merge`, `ras-review-loop`, `ras-review`, `ras-verify`); the `ras review-fix` and `ras review-loop` CLI auto-fixers stay off. Record RAS run IDs and validation commands in PR bodies and journal entries."
- Delete `docs/REVIEW-LOOP.md` after `git ls-tree -r --name-only HEAD -- docs/` and a link check (`STATUS.md:285` references the loop docs; retarget it). There is no `docs/CONTRACT-CLOSURE.md` at `cc3f67a`.

### codemux (step 5)

- Move "Toolchain maintenance" to `CONTRIBUTING.md` (or `AGENTS.md`), and keep the `deep-check` "diagnostic only, never merge evidence" fact beside the CI description in `AGENTS.md`.
- Drop the "Hosted CI uses draft readiness" restatement (including its fresh-review sentences). The journal section points at policy that stays in `AGENTS.md`.
- Retarget `docs/CONTRACT-CLOSURE.md:7`'s pointer, then delete both files, or stub them if tracked links need the paths.
- `AGENTS.md:80` describes GitHub behaviour; keep it.

### archive-simulator, infra, offload, wiremux (step 6)

These files hold real facts and must move before anything is deleted:

- **archive-simulator** (`docs/REVIEW-LOOP.md:22–39` at `6b10438b`): move the bounded certification command and the merge-base calculation (`CI_BASE_SHA="$BASE_SHA" CI_HEAD_SHA="$HEAD_SHA" task ci`, required by `scripts/ci/check_docs.py:228–229`) into its live validation guidance, retarget `README.md:79`, then stub or delete. Its `docs/CONTRACT-CLOSURE.md` (lines 22–46) adds look-alike non-consumer rows and two assertion forms: decision 2.
- **infra** (`docs/REVIEW-LOOP.md:17–35` at `9459afe0`): `docs/ci.md:37–41` already states the focused-during-review, `task check` once per stable candidate timing; reconcile anything still delegated to the old file, retarget `docs/ci.md:41`, then delete.
- **offload**: retarget `AGENTS.md:7`, `:9` and `CONTRIBUTING.md:71`, `:80`; keep journal completion, pending reporting and release-account guidance reachable. Its `docs/CONTRACT-CLOSURE.md` (lines 22–36 at `f0ec0689`) requires "not triggered" records in plan and child issue and mutation-verified covered rows: decision 2. `CONTRIBUTING.md:76–84` restates the merge path; replace with a pointer.
- **wiremux**: move the PR-body and closing-directive rules to `CONTRIBUTING.md`, retarget `AGENTS.md:31`, then delete.

### Pointer-only files (step 7)

`the-sarge/acgo` (`README.md:114` links it), `the-sarge/ai-cli`, `the-sarge/ras`, `SwarmCast/swarmcast` (`CONTRIBUTING.md:14` restates the merge path): delete with link fixes when next in the repo.

Historical plans and ADRs keep their links: stubs where a docs checker needs the path, and E1's last sentence for any that dangle.

### Rollout record

Every cleanup ran the full loop: preparation pass, RAS review, local exact-head certification, then post-ready CI and a squash of the exact head. All of them are journaled, and their follow-ups are in OmniFocus.

- **Step 3, GridCast (2026-12-10, GridCastIO/gridcast #2699, `0599c94e6`):**
  - combined with the merge-time ADR's PR 2;
  - validation facts are in `docs/LOCAL-VALIDATION.md`, and both old files are pointer stubs;
  - not carried over: the Legacy rebaseline procedure, which has no shared equivalent.
- **Step 4, tapmux (2026-12-10, SwarmCast/tapmux #755, `2a5961d`):**
  - also folded in the restated certification rules in `docs/runbooks/ci.md`;
  - `docs/REVIEW-LOOP.md` stays a stub, because 21 ADRs link it and the link checker checks changed files.
- **Step 5, codemux (2026-12-10, GridSwarm/codemux #652, `e940a29`):**
  - both files are stubs, because the docs gate checks link targets.
- **Step 6, archive-simulator (2026-12-10, GrainBin/archive-simulator #1004, `ac63a55`):**
  - the bound certification command moved to README `## Validation`;
  - both files are stubs;
  - decision 2 retired the look-alike rows, "pending until observed" and the two-shape census, keeping their examples as reference;
  - the closure "Recording" convention (where the matrix lives) is a repository fact, so the stub keeps it.
- **Step 6, wiremux (2026-12-10, GridSwarm/wiremux #2592, `59aebc4`):**
  - the PR-body and closing-directive rules moved to a new `CONTRIBUTING.md`, and `docs/REVIEW-LOOP.md` is a stub;
  - Josh chose to rewrite `docs/CI.md` "Review and exact-head merge" as facts, which retires "after the user authorizes Ready";
  - certification is `task check`: Josh asked for the portfolio standard, which is `task preflight` where present, otherwise the documented local equivalent;
  - the last review round found two roots in new text, and Josh chose "Fix, verify only".
- **Step 6, offload (2026-12-10, GrainBin/offload #787, `1fb2932`):**
  - the journal rule moved word for word to `CONTRIBUTING.md`, and the merge path became a pointer plus facts;
  - certification is the existing documented command lists, because `task check` would add `workflow-check`, which docs-only CI skips;
  - decision 2 retired "not triggered" records and mutation-verified covered rows, and the recording convention stays in the stub;
  - the last round found one root, and Josh again chose "Fix, verify only".
- **Step 6, infra (2026-12-10, the-sarge/infra #794, `99b46ee`):**
  - `docs/REVIEW-LOOP.md` was deleted, because the docs check is whitespace-only;
  - eight runbooks and two `scripts/wiremux-impairment` notes now link the shared protocol;
  - the first certification failed on a flaky `garm:service:test`, which passed 5 of 5 isolated reruns; it was rerun at the same head and passed.
- **Step 7, run early with Josh's approval on 2026-12-10, because the acgo and ras overlays still invited repository loop rules:**
  - SwarmCast/swarmcast #394 (`5067e03`);
  - the-sarge/acgo #789 (`c79b614`): a stub, because its checker link-checks every tracked Markdown file;
  - the-sarge/ras #1433 (`7336369`);
  - the-sarge/ai-cli #866 (`b463b27`);
  - ras and ai-cli `docs/ci.md` also dropped a restated "repeat review, certification and CI after every base update" rule, which contradicted the shared base-update rules.
- **Sweeps:** the sweep after step 6 found no overlay in any of the 19 uncloned repositories, and the re-sweep of every local clone after step 7 found only the intended stubs. quicquic-go and quic-go-fast are excluded by Josh's decision and keep their overlays.
- **Step 9, skills CI (2026-12-11, the-sarge/skills #69, `2c752c2`):**
  - plan: `docs/superpowers/plans/2026-12-10-skills-ci.md`, on GitHub-hosted runners by Josh's choice;
  - `ci-required` (Ubuntu) and a path-gated `ci-macos` that runs every script under bash 3.2;
  - `task check` is where the repository-wide skill tests live, which answers the deferral in PR 1's review history;
  - ruleset `29256104`, applied with Josh's go-ahead: squash only, both checks required, no bypass, so direct pushes to `main` have stopped;
  - follow-ups in the-sarge/skills #71.
- **Shared-protocol gap found during rollout:** "Diagnose failed CI" (`_shared/REVIEW-LOOP.md:169`) covers hosted CI only, not a failed local certification. Tracked in OmniFocus.

## Risks

| Risk | Effect | Mitigation |
|---|---|---|
| A clean base update hides a semantic interaction with new `main` | No reviewer judges it | Rule 2 asks for a recorded reason when the base changes something the PR relies on; hosted CI tests the combined change; Josh asked for this trade nine times. |
| Agents still skip an owed replacement review | Unreviewed fixes merge | One decision in steps, prose, low/nit policy and pseudocode; polish defined by effect, not file type; guards check the operative clauses. |
| Stronger repository rules stop applying at step 2 | Archive-simulator and offload closure obligations lapse | Decision 2 makes the retirement explicit; any kept rule becomes a merged `Review-loop exception:` before step 2. |
| A repository fact becomes unreachable | Agent certifies or validates wrongly | E1 keeps repository facts in force wherever they live; each cleanup moves facts before deleting and runs the repository's link checks. |
| `Review-loop exception:` entries multiply | Drift returns via `AGENTS.md` | Each names a shared rule and a reason and loads on every turn, which keeps them visible and few; re-run the retro scan if they spread. |
| Change A interacts with merge turns and the CI-watcher rule | Conflicting guidance | Kept out of PR 1; revised after it merges. |

## After rollout

Over the next ~10 GridCast and wiremux PRs, count replacement reviews skipped after accepted non-polish `fix-now` findings (target 0), base updates by case (conflict, reason, none), and Josh's review-loop corrections. Reproducible queries:

- Claude: `rg -l 'replacement review' ~/.claude/projects/*gridcast*/*.jsonl`, then read records near "skip".
- Codex: `~/.codex/sessions/YYYY/MM/DD/*.jsonl[.zst]` (use `zstdcat` for `.zst`), filtered by `session_meta` `cwd`.
- Antigravity: `~/.gemini/antigravity*/conversations/<id>.db`, opened read-only with `sqlite3 'file:<path>?immutable=1'`; table `steps`, `step_type` 14 is the user's message and 15 the agent's, text in `step_payload`; `conversation_summaries.db` maps conversations to workspaces.

## Decisions (all answered 2026-12-09 with the recommendation)

1. **Approve PR 1 as revised**, including the docs-only polish boundary: a correction that changes what any reader is told to do (any rule, command or instruction, including in Markdown skills) is not polish and owes the second review; genuine typo, formatting and link fixes in any file remain polish. Recommended: approve.
2. **Stricter repository closure rules** that stop applying at step 2 unless kept as exceptions: archive-simulator's look-alike non-consumer rows and assertion forms, and offload's "not triggered" records and mutation-verified covered rows (the shared protocol makes mutation optional). Recommended: retire both, consistent with "Don't create new gates or budgets without good reason"; keep their examples as reference text in those repositories.
3. **GridCast cancelled-run paragraph** (abort certification, recheck the live head, diagnose a required-job cancellation): the shared protocol already requires successful CI on the exact live head and limits reruns, but not the immediate abort and head recheck. Recommended: retire it; a cancelled run still can't satisfy the merge rule. Alternative: keep it as a GridCast `Review-loop exception:` effective before step 2, excluding runs cancelled because a later push superseded the head.

Change A and skills-repo CI stay separate later decisions.

## Review history

`ras consider` run `20261209T211939-f199641d8adfbc976f06abc2` on revision 1 (`consider` profile, no overrides; inspect with `ras show 20261209T211939-f199641d8adfbc976f06abc2 --json`). Dispositions:

| Item | Disposition | Where in revision 2 |
|---|---|---|
| 1 Replacement decision for the whole fix set | Fixed; polish boundary is decision 1 | E2, E3, E4, E5; vocabulary |
| 2 One ordered base-update decision | Fixed | E8 rules 1–3 |
| 3 Receipt pinned to the live head; review carries forward | Fixed | E6, E7, E8 last paragraph; `planit:31`, `loop-review-merge:21`, `implement-architecture-slice:98`, `WORKERS.md:37` |
| 4 Base-update review budget and handling | Fixed | E4 appended sentence; E8 third paragraph |
| 5 Repository facts reachable during cutover | Fixed | E1 facts paragraph; tabletop cases |
| 6 Missed entry points | Fixed | `ras-review-loop:18`, `FOLLOW-UPS.md:41`, `implement-architecture-slice:92`, `ras-review:93`, `architecture-handoff:34` |
| 7 Link-safe cleanups | Fixed | GridCast stubs and link retargets; tapmux, codemux, offload, acgo links |
| 8 archive-simulator and infra certification | Fixed | step 6 |
| 9 Stronger closure obligations | Owner decision | decision 2 |
| 10 Guards | Fixed | guard section; validation 1–2 |
| 11 Merge-turn timing | Fixed | E8 first paragraph; `WORKERS.md:25` |
| 12 tapmux transition and exception authority | Partly fixed: exceptions take effect once merged and never waive their own change (E1). Narrowing E1 to "protocol references" rejected: unlabelled loop rules anywhere are the drift this plan closes; tapmux's ban and the shared skills prescribe the same manual loop | E1; tabletop |
| 13 GridCast cancellation | Owner decision; summary and risk table corrected | decision 3 |
| 14 Reproducible rollout count | Fixed | After rollout |
| Do Not Act On (5 items) | Agreed | — |

Code-review preparation pass at `2a729fc` (Standards and Spec reviewers in parallel, fresh contexts). Spec: no findings. Standards, fixed: "protocol" rather than "baseline" on the lines this PR edits; the polish rule applies whatever the finding's severity; `WORKERS.md` and `implement-architecture-slice` point at the shared rule instead of restating it; `review_loop` variable name. Rejected: loosening the guards to short phrases (they deliberately pin operative clauses); pre-existing `planit` restatements and `implement-architecture-slice:92` wording. Deferred: where repository-wide skill tests live (with skills-repo CI, step 9).

Initial RAS review run `20261209T220433-f059ed1735670914bf1b58f2` at `a81a9be`: four Fix First items accepted as `fix-now`. C-005: the review trigger covers the PR's own content in any file type, restoring the old "any candidate change" breadth that E6 had narrowed to code. C-010: the polish exit follows the family, history and approach-stop checks. C-001: the late rule-1 trigger applies only after rule 3 carried evidence forward. C-002: a repository's documentation route still follows the shared loop. Follow-ups deferred for post-merge revalidation: C-003 (`ras-review-loop` wrapper verifies before the polish decision), C-004 (how a retained closure exception would apply), C-011 (scoped re-audit rebasing while queued). Verification at `eea3bd2` resolved C-001, C-002, C-005, C-007 and C-010 and raised one concern: the post-ready paragraph had taken C-005's broader trigger without the polish exemption. Fixed in the inner loop as part of C-005 by pointing it at the candidate-change rule. One replacement review is owed.

Replacement RAS review run `20261209T222632-ba569b1dac032c0e51162baf` at `d07256a` found three new non-critical roots, all in this PR's text: C-004 (the polish exit came before the edit), C-001 (the polish rule certified immediately, against the merge-turn rule), C-005 (a polish fix accepted in a base-update review matched both "skip verification" and "verify"). Under the budget these were stopped for decision; Josh chose "Fix, verify only" on 2026-12-09: fix all three in place, verify against the replacement run at the exact pushed head, no third review. Fixes: the polish rule applies the edits, runs lightweight docs checks and certifies the final head as usual; a base-update review's accepted fixes are verified unless every one is docs-only polish. Follow-ups deferred for post-merge revalidation: C-002 (the sweep does not list the old completion phrase "reviewed, locally certified, and hosted-verified head"), C-003 (whether completion clauses should name the polish skip).

Implementation tabletop (fresh agent reading only `_shared/REVIEW-LOOP.md` and `planit/SKILL.md`, 17 scenarios): 12 unambiguous as intended. Fixed: a code change made inside the loop's fix/verify steps no longer reads as owing another review (E6); an edit the PR's code needs for the new base is rule 1 (E8); an interface change in the new base is a stated rule-2 trigger; an exception quotes or links the rule it replaces (E1). Pre-existing ambiguities left for a follow-up: where CI-failure fixes sit in the review budget, `gh pr merge --squash` versus planit's "repository-required strategy", the inner fix/verify loop's lack of a limit, and pushing a base update to an already-ready PR before recertification.
