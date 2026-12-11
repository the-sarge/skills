# Merge-queue design: review dispositions

Doc: `the-sarge/skills` branch `claude/merge-queue-design`, `docs/superpowers/specs/2026-12-10-merge-queue-design.md`.

Source consideration: `20261210T154351-96689b3d954c6f9bf6f95912` (15 items: 13 fix-now, 2 stop-for-decision answered by Josh 2026-12-10 "Take recommendations").

## Rounds

| Round | Head | Result |
| --- | --- | --- |
| Fix pass 1 | `d02e5df` | verify: 18 resolved, 21 still open, 3 evidence-insufficient, 6 new |
| Fix pass 2 | `78872a8` | verify: 17 still open, 5 evidence-insufficient, 6 new |

## Round 2 dispositions

### Approach stop: attempt identity (mq)

Invariant: a queue outcome is credited only to the certified attempt that produced it. Enforcement seam: `mq`'s attempt handle.

- Round 1 counterexample: `mq wait <pr>` followed the latest enqueue, so a later attempt's merge could be credited to an earlier removed head (04f5, f431).
- Round 2 counterexample (distinct): the timeline cannot rebuild a head per attempt (`AddedToMergeQueueEvent` has no head field; `RemovedFromMergeQueueEvent.beforeCommit` is nullable), and the attempt handle is optional on wait and wake, so a replacement session can bind to another attempt or miscount retries (3ea7, d09d, bb73, 7c20).

Two distinct counterexamples at the same invariant and seam: approach stop per REVIEW-LOOP. Proposed representation: a mandatory portable attempt handle (repository, target, certified head, entry ID) returned by `mq enqueue` and required by `mq wait` and `mq status`; unknown attribution is `indeterminate` and blocks both closure and retry.

### Other still-open and new items (proposed dispositions, not yet applied)

| Item | Disposition | Note |
| --- | --- | --- |
| 779e, be6b, f810, 2ed4, d5cb rollback drafts | reject (carried) | Same window as today's skipped-draft results; fix the anti-goal wording that over-claims |
| a56e `env` not readable in `runs-on` | fix-now | Canonical predicate written from `github`/`vars` contexts in both places; audit checks textual equality |
| e843 / 3f18 masked task failure | fix-now | Canonical task step is exactly `run: task ci-<lane>` with no `continue-on-error` at step or job level |
| 8dcc workspace SHA | fix-now | Receipt records each lane's checked-out SHA via a step output, or audit forbids `working-directory`/second checkout |
| e545 native admission with drifted ruleset | fix-now | Placeholder step and `ci-required` (queue runs) compare effective required checks with the policy file and fail on drift |
| e339 canary history | fix-now | Before enabling, reconcile deferred requests; an unexpected admission is a cutover exception checked against queue-run and `main` history |
| de96 / 99d1 / 8a63 stalled run during removal | fix-now | Reconcile on a paced interval during `gh run watch`; rollback owner cancels exact obsolete run IDs if a watcher is gone |
| 0baa / c0a7 installer needs `--apply` | fix-now | Docs polish of the refresh command |
| ea75 base read before mutation | fix-now | Re-read base immediately before the enqueue call |
| a114 retargeting | fix-now | Retarget invalidates PR-level evidence; refresh by ready --undo/ready on the new target |
| 03e1 auto-merge wording | fix-now | Anti-goal names repository auto-merge; native deferred admission covered separately |
| 31a1, 60b6, a4e8, a0bf, 6357 | evidence-insufficient | Owned by Rollout step 4 qualification; no doc change |

## Round 3: fix pass 3 (`fc64c00`, attempt handle) and final replacement consideration `20261210T221025-e0f52445d9baaf0750f9fd1a`

Josh approved the attempt-handle representation and fix list ("Yes, go ahead"). Final review: 19 findings, none critical (6 high, 11 medium, 2 low). Per the bounded algorithm the replacement review is the last ordinary round and no critical in-scope safety defect overrides it, so nothing is fixed in the design doc. Every finding is valid and is `defer` into the implementation plan, which gets its own RAS consideration before merge. None rejected; no stop-for-decision.

| # | Finding | Disposition | Plan must |
| --- | --- | --- | --- |
| 1 | Direct path can accept a variant placeholder run as evidence | defer → plan | Direct-mode verifier requires the seven real task steps succeeded and placeholders skipped |
| 2 | Rollback drain and inventory incomplete; bulk re-ready floods the single-runner pool | defer → plan | Drain/cancel all active runs while the rule stays; inventory heads; return to draft; turn owner re-readies one at a time |
| 3 | `direct` reported before strict/required contexts restored | defer → plan | One ruleset write for queue removal + strict; full direct-policy readback before release |
| 4 | Shell/working-directory can mask the task; `ci-required` runs `task ci` (doc says `task ci-<lane>`) | defer → plan | Audit effective shell and working dir at all scopes; exact guard match; one task mapping (`ci-required` → `task ci`) |
| 5 | Handle can't distinguish A-removed/B-merged same head; events lack entry IDs | defer → plan, qualification first | Record entry IDs, events, group SHAs in scratch before finalizing; add enqueue time; positive correlation or `merged-unverified`/`indeterminate` |
| 6 | Gridcast Go workflow validator (`scripts/ci-workflow-contract`) rejects the variant | defer → plan | Update validator and fixtures in the gridcast adoption PR |
| 7 | Policy revision for group audit unspecified; no policy-change procedure | defer → plan | Read policy from `merge_group.base_sha`; owner change procedure |
| 8 | `hold: unsafe` guarantee overstated for already-green heads | defer → plan | Narrow wording; owner recovery steps |
| 9 | Duplicate required check names from another workflow | defer → plan | Reserve names for `ci.yml`; reject secondary `merge_group` triggers |
| 10 | Lost-response recovery uses `MergeQueueEntry.headCommit` | defer → plan | Use `PullRequest.headRefOid`; ambiguous → `indeterminate` |
| 11 | Outage can strand rollback at `transition` | defer → plan | Keep rule and hold until drain verifiable; resume check |
| 12 | `Closes #N` in slice PRs closes child before verified receipt | defer → plan | Plain references in queue mode; close after verified receipt; include IAS Step 3 |
| 13 | `mq enqueue` has no input for the assessed base | defer → plan | `--assessed-base`; return a moved base for assessment before mutation |
| 14 | Retry consumption across hosts; administrative removals | defer → plan (with 5) | Durable retry history; administrative-removal disposition |
| 15 | Mode discovery under real credentials and non-variant repos | defer → plan | Minimum reads for non-variant repos; paginated variable reads; fail closed |
| 16 | Background enqueue result can be lost on interruption | defer → plan | Result file; persist handle in coordinator state |
| 17 | CI-standard skill/launcher/tests still direct-only | defer → plan | Expand file list incl. `agents/openai.yaml`, `test-skill.sh:908` |
| 18 | Fallback turn channel unspecified | defer → plan | Rollback announcement names owner and channel |
| 19 | Cleanup after `closed`/`superseded` | defer → plan | Same obsolescence test |

Attempt-identity seam (items 5, 10, 14, 16) has now drawn findings in all three rounds; the remaining gap is unknown GitHub behavior, so the plan resolves it by experiment before writing `mq`, not by further design.

Not acted on (per synthesis): separate Claude/Codex watcher edits (symlinked), draft-window and native-admission conventions (Josh's settled positions), aggregate required check.

## Plan round 1: consideration `20261210T230118-6235a8e26e065d794bd9102c` of `docs/superpowers/plans/2026-12-10-merge-queue.md` at `852132b`

28 findings (17 high, 10 medium, 1 low), none critical. All `fix-now` in the plan; none rejected; no stop-for-decision (item 1 is solved by ordering — the policy file lands inside the cutover hold — with no production ruleset change moved earlier; item 21 keeps the one-retry rule and gives a withdrawn retry a clean refusal for Josh to disposition). Not a repeated root of the design rounds: this is the first review of the plan artifact.

| P# | Fix in the plan |
| --- | --- |
| P1 | Policy file not in PR 5; lands as its own PR during the cutover hold |
| P2 | `ci-required` runs the Go validator as a pinned `merge_group` step outside Taskfile dispatch |
| P3 | `mq shape` (workflow-only, no GridCast code) in PR 1; `mq mode` runs it on the target tip; audit reuses it |
| P4 | `mq evidence` uses attempt jobs, unique step names, and the workflow at the executed revision |
| P5 | Q11 extended; wizard built before qualification; fresh full inventory immediately before rule removal |
| P6 | Plain direct needs proven absence from a tree read; `direct variant` signal; masked reads hold |
| P7 | One ordered canonical job fixture with exact guards; `requireToolchainBaseline`; all workflow files scanned; asset ships `ci-queue-policy.sh` |
| P8 | Group step env bindings pinned; placeholder body executed in tests by extraction |
| P9 | Full versioned policy contract; only active contributing rulesets' bypass |
| P10 | Phase 0 traces Q12 (A removed/B merged same head, receipt-free) and Q13 (ambiguous lost response) |
| P11 | Coordinator records owner, PR/head and result locator before launch; reconciliation rules |
| P12 | Ready-cycle binding; re-read PR, mode, base after waiting; test matrix |
| P13 | Evidence read failures keep polling → 20; 13 only on adjudicated mismatch |
| P14 | Owner-actions table: actor, approval, readback, cost estimate from matrix |
| P15 | Qualification keeps real guards/validator/classifier; `git rev-parse HEAD` per lane; explicit prerequisites; two-week measurement owner; Change A closes after release |
| P16 | Q8 covers every credential class and field mq reads |
| P17 | Inventory parked slice PRs for closing keywords at refresh and before admission |
| P18 | Phase 0 controls per event and lane; captured preconditions |
| P19 | Sequenced fake `gh`, fake clock, strict unexpected/unconsumed calls |
| P20 | Versioned handle (`mq1.` + base64url JSON); portable state paths; result/receipt/status schemas |
| P21 | Complete pagination; Phase 0 reason table; withdrawn retry refused cleanly |
| P22 | Live-entry rebuild cancels exact obsolete run |
| P23 | Procedures authoritative in CI-standard `migration.md`; policy-change sequence; durable rollback inventory |
| P24 | One exit-code contract table; typed transport errors; caller dispositions; trace-based checks |
| P25 | `yq` only on the variant path with capability check; turn owner scoped to GridCast |
| P26 | Audit interfaces preserved; review-loop assertions updated with the text; GridCast validator and workflow in one commit |
| P27 | Dispositions, probe and qualification results published in-repo on their own branches |
| P28 | Install test exercises the tracked helper and its `100755` mode |

## Plan round 2: verification `ras verify 20261210T230118-6235a8e26e065d794bd9102c` of plan `6b4f3b4`

41 prior items resolved, 33 still open (partial fixes), 8 new concerns (5 high, 3 medium). All `fix-now`; none rejected. No approach stop: the open items are specificity gaps inside the same tasks, not counterexamples to the approach. Grouped as V-items:

| V# | Items | Fix in the plan |
| --- | --- | --- |
| V1 | qualification tree incomplete (×3) | Task 12 copies GridCast's full tree at the PR 5 merge commit; stubs only Taskfile target bodies; expected diagnostic per case |
| V2 | Phase 0 gaps: entry-node reads, run/merge linkage, masked-failure conclusion, close/draft reasons, controls per event/lane, duplicate/stale-head mutations, rerun across variable flip, integration IDs, credentials (×6) | Task 0 Q3, Q7, Q8, Q10, Q12–Q15 and the `ctl.json` schema |
| V3 | owner boundary for scratch writes, task refs, fork case, pool windows (×4) | Global Constraints scratch rule; Owner actions table rewritten; 15-minute stuck-run bound; GARM instance readback |
| V4 | enqueue interruption recovery (×3) | caller-supplied `--op`, intent states `prepared/sending/accepted/failed`, `--resume`, kill-point fixtures, coordinator records op ID |
| V5 | final reads ordering, hold mapping, missing ready event, result file (×3) | Task 5 enqueue steps 2 and 5; `indeterminate` → 20 with zero mutations; fixtures |
| V6 | evidence revision binding, policy source, credited attempt, dormant PR 5 proof (×4 + new) | `--attempt` required; group base = first parent; PR base ancestor check; `--policy` override for the dormant proof |
| V7 | plain-direct proof, adoption signal, minimal reads, policy contract fixtures, normalization (×5) | Task 3 plain/variant split by tree + workflow text; dormant pending policy; Task 2 normalization rules and fixtures |
| V8 | closing links before admission from every caller (×4) | Task 8 body rule by mode and pre-enqueue `closingIssuesReferences` conversion; trace (e) |
| V9 | review-loop activation on hosts, exit 2, direct-variant evidence dispositions (×4) | Task 8 host readiness before PR 3 merges; exit 2/missing `mq` stops; evidence 15/20 dispositions |
| V10 | audit mapping, re-standardization test, portfolio validator contract (×2 + new) | Task 7 audit mapping table, `select-ci-asset.sh`, `workflow_contract_run` in policy |
| V11 | owner procedure text: F8 wording, rollback write and re-ready ownership, F18 channel (×3 + new) | Task 7 `migration.md` content; design line 91 corrected |
| V12 | new: wrapper invocation, canary vs activation commit, task ordering, alternate-integration case, inline placeholder tests, later-page live entry/run, receipt keys | direct `go -C … run` validator step; hold-start SHA allows activation + canary; shape before mode and scripts owned by PR 1; Q7 and Task 12 integration case; empty-dir placeholder tests; page fixtures; exact receipt keys with sources |

## Plan round 3: replacement consideration `20261210T234639-e5ad818d234477edeb6963c5` of plan `2e582dd`

24 findings (12 high, 10 medium, 2 low), none critical. All `fix-now`; none rejected; nothing needs Josh. Approach-stop check: R8–R11 again touch attempt identity and enqueue recovery, the seam escalated in design round 2. They refine the approved mandatory-handle design (exclusive claim, terminal states, credited attempt) rather than show it cannot work, so no stop; Phase 0 Q16–Q19 supply the observations.

| R# | Fix in the plan |
| --- | --- |
| R1 | `merged` requires run `head_sha` = group SHA = `mergeCommit.oid`; `wait_group_sha_differs_from_landed_13` |
| R2 | Pre-upload isolation checks for probe and qualification repos; Actions off during import |
| R3 | `hold: transition` only for a fully conforming active config; precedence order; candidate must carry the active filename and full schema |
| R4 | PR evidence uses active-or-pending policy at the base; override only on a proven policy-free base; `dormant_baseline` recorded from live readback |
| R5 | Qualification, report merge and confirmations gate Task 14; turn drained before the hold-start SHA; pre-canary history read |
| R6 | Exact setup steps per `lanes.<id>.setup`, shells, job env, timeouts in the policy; shared mutation corpus for both validators; literal validator invocation test |
| R7 | Placeholder checked by `placeholder_sha256` in the pinned policy, not the installed template |
| R8 | Q16 (group base), Q17 (credited attempt across reruns); evidence fixtures for both orderings |
| R9 | `mkdir` claim, `claimed` state, cross-host `--resume` never sends; two-sender fixture |
| R10 | Immutable op inputs; `failed:<exit>` persisted; fresh op after 12/14/15; Q13 refusals mapped |
| R11 | `recovery` field (`none`/`resume`/`escalate`/`new-op`); one watcher per entry; PID checks |
| R12 | Shape verified against the candidate revision's policy; policy-change procedure covers shape changes |
| R13 | Proven absence from parent-tree reads; substring trigger detection; non-default targets |
| R14 | Evidence bound to PR, target and ready cycle; mode re-read before the direct merge |
| R15 | Initial assessed base recorded with `git merge-tree` before queue certification |
| R16 | Eligibility before waiting; `re-ready` disposition; Q18; exact retry and readmit arguments |
| R17 | Armed-request cancellation in rollback; abort path; reactivation without activation commit |
| R18 | Wizard is a reviewed skills script; inventory in a GridCast issue log, resumable from any host |
| R19 | Job-token Q8 rows first; image tools from definitions; host readiness runs the variant parser and reads |
| R20 | Q6 and qualification test drift after `Queue policy` passed |
| R21 | Jump and withdrawal only on Josh's request; pre-jump snapshot persisted; bounded cleanup |
| R22 | Cache rule applied through expression-selected runners; two fixtures |
| R23 | Handle and op validation before any path or call |
| R24 | Dotfiles PR depends on PR 3; Task 12 publication step; F1–F19 falsification tests listed |

## Plan round 4: verification of the replacement review (`ras verify 20261210T234639-e5ad818d234477edeb6963c5`, plan `510d745`)

36 resolved, 31 still open, 7 new (5 high, 2 medium), 1 coverage gap. This ends the bounded loop (fix, verify, one replacement review, fix, verify). Dispositions:

Fixed now (commit after `510d745`): PR 5 proof arguments; canonical digest bytes; group evidence active-only; exclusive intent creation and forward-only state writes; final-read 20 keeps `prepared`; credited attempt only from the Q17 rule with attempt-scoped metadata; cross-host watcher transfer through the coordinator; PID file before launch for missing results; assessed-base `merge-tree` operands and contract check; escaped YAML and non-default zero-rule targets in `mq mode`; scratch rehearsal starts dormant and uses the approved matrix instead of production prerequisites; inventory identity by operation ID.

Deferred (implementation detail, reviewed with real code and Phase 0 data in the named PR's own review loop):

| Item | Destination |
| --- | --- |
| Candidate-tree mode command for host readiness; unresolvable `sending` owner decision transition; jump cleanup after `accepted`; promotion keeps handle when Q4 shows entry ID survives; F19 superseded-run fixture; canonical Windows setup and tool-report bodies (copy from GridCast `ci.yml` at a pinned SHA) | PR 1 |
| Placeholder template drift audit; repair path for a content hold between activation and forward switch; shape change the old checks cannot pass | PR 2 (`migration.md`) |
| Negative isolation cases; qualification repo creator and fork baseline; empty bypass in probe ruleset; unexpected entry that leaves before the canary; API request rate under many `mq` processes | Task 0 / Task 12 matrices, approved by Josh |
| Job-token field gaps as a hard dependency before Task 2 | Task 0 Step 0 (already first); any gap goes to Josh |
| Cloud sessions as participants | Task 13: only hosts that pass readiness participate; cloud sessions are not participants unless Josh adds one |

Rejected: cross-host continuation of a `prepared` op without proof it was never sent. The plan deliberately never sends without proof (safety over liveness); the escalation path resolves it.

Approach-stop note: attempt credit and cross-host ownership drew counterexamples in four rounds. They refine the approved mandatory-handle design and are bounded by "never send or credit without proof"; reported to Josh with the recommendation to settle the rest in PR 1 against Phase 0 observations.
