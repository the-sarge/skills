# skills

Agent skills for [Claude Code](https://claude.com/claude-code) and compatible
harnesses. Each directory is one skill: a `SKILL.md` with YAML frontmatter,
plus any scripts, assets, or agent configs it needs.

## Layout

```text
<skill-name>/
  SKILL.md          # frontmatter (name, description) + instructions
  scripts/          # optional deterministic helpers
  assets/           # optional templates the skill installs
  agents/           # optional per-agent configuration
_shared/            # protocol documents and shared helpers several skills compose
  scripts/          # shared helpers: mq (merge-queue helper), test-mq.sh, testdata/
_releases/          # reviewed installation states that are not installed
vendor/<source>/    # third-party skills, pinned and checked (see Vendored skills)
scripts/            # install-skills.sh, the vendor tools and the CI helpers, with their tests
```

`_shared/` is not a skill. It holds shared helpers (below) and the protocol documents that skills reference as `../_shared/<FILE>.md`, so the rules live in one place instead of being restated — and drifting — inside each caller.

| Document | Owns |
| --- | --- |
| `_shared/REVIEW-LOOP.md` | independent finding disposition, semantic finding-family classification, representation and repeated-root stops, and the bounded manual review/fix/verify loop |
| `_shared/MERGE-PATH.md` | the review loop's second half: exact-head certification, hosted CI, direct and queue merges, base updates, post-merge CI health and closure receipts |
| `_shared/CONTRACT-CLOSURE.md` | representation-aware, artifact-aware, evidence-budgeted coverage arguments for materially risky accepted invariants |
| [`_shared/ARCHITECTURE-VIEWS.md`](_shared/ARCHITECTURE-VIEWS.md) | how the two architecture previews compare decisions and tie each view to its evidence |
| [`_shared/ARCHITECTURE-STANDARD.md`](_shared/ARCHITECTURE-STANDARD.md) | questions for assessing domain integrity, decision ownership, consumer simplicity, evidence, authority, progress and compatibility against local guarantees |
| `_shared/DESIGN-COST.md` | testing assumptions that affect design choices, weighing ordering and consistency obligations before footprint, the owner's-design counterfactual, revisit triggers for rejected alternatives, and borrowed invariants |
| `_shared/WRITING-STANDARD.md` | shared expectations for human-facing prose: protected invariants, diagnosis order, registers, anti-slop and staging catalog, personal voice override seam, single-pass polish discipline, and fresh-reader testing |
| `_shared/TESTING-STANDARD.md` | shared expectations for test evidence: test design and value, the nine reliability areas, and the remediation hierarchy |
| `_shared/IMPLEMENTATION-PRACTICES.md` | the TDD handoff and PR composition rules that implementation workflows follow |
| `_shared/AUDIT-APPLY.md` | draft PRs for approved `audit-docs` and `audit-tests` changes, with explicit opt-in to review or merge |

`REVIEW-LOOP.md` and `CONTRACT-CLOSURE.md` are the only review-loop and contract-closure protocols. Repositories supply facts and, rarely, a labelled `Review-loop exception:` in `AGENTS.md`; see `_shared/REVIEW-LOOP.md`.

`_shared/` also holds shared helpers, which skills call as `<skill-base-dir>/../_shared/scripts/<name>`, resolved at run time like a skill's own scripts. `_shared/scripts/mq` is executable and standalone (requiring only `gh`, `jq`, and `git`); the installer links `_shared` as a whole into both skill roots. Run `mq --help` for its commands.

## Installing

This repository is the only source of skills for every agent. `scripts/install-skills.sh` links each skill, the vendored ones and `_shared` into `~/.agents/skills` (read by Codex, and by Antigravity through aliases) and `~/.claude/skills`:

```bash
git clone https://github.com/the-sarge/skills.git ~/code/github.com/the-sarge/skills
~/code/github.com/the-sarge/skills/scripts/install-skills.sh --apply
```

After every `git pull`, run it again: `--apply` adds new skills, and `--check` (the default) changes nothing and reports drift:

- an entry that is missing, a real folder, or a link to anything other than its exact folder in this checkout, such as an old snapshot or `_releases/`;
- a skill also present in `~/.codex/skills` (or `$CODEX_HOME/skills`), which makes Codex list it twice;
- a dangling link, whatever it points at, such as one left by a skill that was removed or renamed;
- a skills root reached through a symlink, such as a folded dotfiles link, or lying inside a git work tree. Both roots must be real folders, and `--apply` never writes into one that is not.

The script does not read Codex's `config.toml`. When that file mentions skills, `--check` prints a note: check by hand that it disables none of the installed skills. The note does not change the exit status.

`--apply` never replaces a real folder or an existing link to somewhere else. To replace links from an older install, or remove a dangling one, list each link in an adopt file and pass `--adopt FILE`; nothing is removed otherwise. The file holds one `NAME<TAB>TARGET` line per link, with the target exactly as `readlink` prints it. For example, `printf 'tdd\t%s\n' "$(readlink ~/.agents/skills/tdd)" >> adopt.tsv` adds the current `tdd` link. Install from a durable checkout: the script refuses a linked worktree, because the links would break when the worktree is removed. Skills reference `_shared` as `../_shared/…`, so it is linked beside them; never link `_releases/`.

## Releases

`_releases/` holds reviewed installation states that ship beside, not in place of, the live skills. Installation never links `_releases/`, so merging or pulling one leaves every installed skill unchanged. Each `_releases/<state>/<skill>/` directory is a complete, self-contained skill that keeps its live skill's name; installing one is an explicit link or copy change by whoever owns that transition.

| State | Contents |
| --- | --- |
| `_releases/legacy-hold/append-dev-journal/` | journal-cutover hold: pauses Markdown and hosted journal writes, preserves each account's inputs, and reports journal-pending; its `scripts/dev_journal.py` stub refuses every cached legacy command |

## The RAS family

The skills below drive [RAS](https://github.com/the-sarge/ras), a multi-agent
review and implementation system. `ras` is the router; use it when the right
operation is not yet clear. The rest map to one RAS operation each:

| Skill | Operation |
| --- | --- |
| `ras-review` | one-shot multi-agent review of a pull request |
| `ras-verify` | re-check a prior run against an exact head |
| `ras-consider` | critique a local document with no PR |
| `ras-consider-resolve` | apply decisions back to that document |
| `ras-implement` | drive a work item through an isolated local builder under the shared safety policy |
| `ras-improve-architecture` | architecture review at repository HEAD |
| `ras-grill-candidate` | interrogate one architecture candidate |
| `ras-experiment` | compare context shapes, agents, or prompts |
| `ras-benchmark` | manifest-driven benchmark suites |
| `ras-inspect` | browse existing run history |
| `ras-admin` | init, config, and maintenance |

## Workflow skills

Use [`$architecture-atlas`](architecture-atlas/SKILL.md) to follow a user action through the code and back to the caller. Ask for a [snapshot](architecture-atlas/references/snapshot.md), compare [two releases](architecture-atlas/references/nettotalizer.md), or explore an [approved design comparison](architecture-atlas/references/design.md) with a fictional library kiosk. Each atlas links responsibilities to source or design decisions.

Invoke [`$audit-architecture`](audit-architecture/SKILL.md) explicitly to assess one repository or a narrower concern. You can start with the repository alone or supply prior findings as evidence. The default `audit` traces recurring difficulties to current evidence and identifies what to preserve. Use `investigate` for causes and alternatives, `experiment` for isolated trials, `plan` for a recommendation and migration strategy, and `verify` to check adoption and effectiveness. Only `experiment` permits isolated writes. Resume with the [investigation record](audit-architecture/assets/investigation-record.md). Implementation and publication require separate workflows.

Two opt-in previews sit alongside the originals. Invoke [`$audit-architecture-visual`](audit-architecture-visual/SKILL.md) to see the decision behind a finding or compare outcomes before settling a choice. Invoke [`$architecture-atlas-preview`](architecture-atlas-preview/SKILL.md) on its own to trace an action, [compare proposals](architecture-atlas-preview/references/search.md) or explain existing experimental results. You can supply an investigation record to focus the walkthrough. Neither preview calls the other.

For an **independent investigation**, tell `$audit-architecture` which reports and summaries to exclude before it starts. To **reconcile audits of one repository**, preserve each independent account before sharing comparison material, even when resuming. Then give `$audit-architecture investigate` the reports cleared for comparison. Ask [which findings share evidence](audit-architecture/assets/investigation-record.md#reconcile-investigations), what has changed, which decisions depend on each other and what can proceed separately.

To **check a lesson across repositories**, invoke [`$audit-transfer`](audit-transfer/SKILL.md) with a known failure or successful design and name the targets. A summary cleared for sharing is enough to start. The default `audit` reports a verdict or evidence gap for each target the audience may hear about. Use `verify` to revisit those conclusions as evidence changes. Both modes are read-only.

Invoke [`$audit-correctness`](audit-correctness/SKILL.md) explicitly to find inputs or histories that break a product guarantee. The default `audit` works without a reported bug or recent change. Use `verify` to recheck a prior counterexample, its control and related paths. Both modes are read-only.

For **compatibility**, ask `$audit-correctness` to check each supported combination of releases and consumers. For example, can an older editor read, edit and save a newer file without losing data? Include changed defaults, existing automation and promised rollback. Check supported reads and edits on partially migrated data both during rollout and after an interruption. For each supported direction ask what works, what protects it, what fails, what remains untested and when to reassess. Restricting or dropping a promised use requires a product decision and leaves the original compatibility failure unresolved. Use `$audit-architecture investigate` to compare alternatives and `$audit-architecture plan` to recommend a migration.

Invoke these read-only audits explicitly for one repository or a narrower scope. Each defaults to `audit` and accepts `verify` to recheck a prior finding.

- [`$audit-code-smells`](audit-code-smells/SKILL.md) finds avoidable maintenance work and inconsistent conventions. It reports inline and needs no DEVONthink or OmniFocus links.
- [`$audit-design-patterns`](audit-design-patterns/SKILL.md) compares how recurring design choices handle different changes. Decide where to reuse an idea, share code or keep solutions separate.
- [`$audit-usability`](audit-usability/SKILL.md) traces whether a person or program can discover and complete a task through supported interfaces and recover when it fails.
- [`$audit-operability`](audit-operability/SKILL.md) checks whether an operator who missed an event can detect trouble, intervene and confirm recovery.
- [`$audit-performance`](audit-performance/SKILL.md) weighs time and resource costs against completed work using existing evidence.
- [`$audit-agent-instructions`](audit-agent-instructions/SKILL.md) traces which rules an agent receives, how it resolves them and whether it stops at the authorized point.

[Durability Bugs](durability-bugs/SKILL.md) helps diagnose lost or repeated work after a restart. `architecture-handoff` and `planit` use it to split fixes into independent PRs. `planit` and `implement-architecture-slice` use its brief design review before coding.

[Fogcutter](fogcutter/SKILL.md) explores an existing Wayfinder map autonomously. Run `$fogcutter <map> [brief]` after charting to investigate provisional answers, compare alternatives or revisit a premise. Each iteration preserves its predecessor and leaves the live map and task mirrors unchanged.

`planit` plans standalone work and drives it to merge. Every full [PR review loop](_shared/REVIEW-LOOP.md#bounded-review-algorithm) completes one preparation pass with `preflight-code-review` before the first RAS review. Its [prompt assembler](preflight-code-review/SKILL.md#3-dispatch-reviewers) supplies the complete briefs to five parallel read-only reviewers: Standards, Spec, Counterexample, Claims and Test Reliability. It adds plan guidance for decisions and workflow instructions.

After every batch of corrections, [Test Reliability](_shared/REVIEW-LOOP.md#repeat-test-reliability) runs again on the whole PR diff, starting with what changed since its last report. It looks for missing tests and for untouched tests the changes invalidate. The specialist runs alongside RAS verification when possible. Certification needs a report covering the final candidate.

`architecture-handoff` packages reviewed architecture candidates into dispatchable
programs; `implement-architecture-slice` executes one of its child slices.
`loop-review` runs an existing PR through the review loop and stops before certification and merge. `loop-review-merge` continues through merge.
`dev-journal` writes, reads, and amends hosted development-journal entries; `append-dev-journal` is its compatibility name for older journal steps and writes no Markdown journal. `writing-tests` guides test-design craft and upfront reliability against the shared [portfolio testing standard](_shared/TESTING-STANDARD.md) (standalone or paired with `tdd`). `standardize-github-ci`, `audit-tests`, `omnifocus-cli`, `devonthink-cli`, and `omnioutliner-cli` cover CI policy, test-suite auditing, and local tool access (`audit-tests` is explicitly user-invoked to sweep and challenge one repository's tests against the portfolio testing standard, plan targeted changes, route approved work through the repository's existing workflow, and verify drift).

`orchestrate-architecture-program` coordinates an existing audited program through fresh workers, delegates routine follow-up triage and approval of in-scope `planit` plans, and keeps GitHub issues authoritative. It uses `implement-architecture-slice` for audited children and the vendored `triage` skill for follow-ups. Existing or requested OmniFocus mirrors are conveniences; failed synchronization is recorded for repair without blocking independent GitHub work.

`redesign-pipeline` drives whole-pipeline diagnosis and iterative redesign against end-to-end targets, with a reusable experiment template and explicit qualification and delivery criteria.

`standardize-publication` applies the portfolio release standard to one repository. For a published code-smell report and archival, invoke [`$code-smell-audit`](code-smell-audit/SKILL.md) with DEVONthink and OmniFocus links. It asks for approval before filing batched tickets. `explainer` builds a fact-checked interactive HTML page that teaches a topic or maps a disagreement. In Claude Code and Codex, the last two run only when you invoke them.

[PR](pr/SKILL.md) opens and describes GitHub pull requests with branch-diff and secrets preflight, impact-first titles, proportional summaries, observed evidence, and proof-backed blast-radius analysis.

`writing-prose` drafts, co-writes, rewrites, and reviews human-facing prose (READMEs, guides, RFCs, ADRs, specs, PR bodies, memos, emails, and essays) against `_shared/WRITING-STANDARD.md`, with opt-in co-write interviews, fresh-reader testing, and personal voice-sample matching for authored prose.

Invoke [`$audit-docs`](audit-docs/SKILL.md) explicitly to check one repository's human-facing docs for accuracy, structure, clarity and redundancy. It traces what readers need to know and do across guides, examples and references, including guidance missing from every page. Use `plan` for minimal improvements, `apply` to route approved changes through the repository's workflow, and `verify` to check whether edits landed, solved the reader's problem or introduced drift.

## Scripts

Skills invoke their own helpers as `<skill-base-dir>/scripts/<name>`, resolved at
run time. Do not hardcode an absolute path — it breaks for every other install.

## Vendored skills

`vendor/mattpocock-skills/` holds skills from [mattpocock/skills](https://github.com/mattpocock/skills), including `code-review`, `tdd` and `writing-for-agents`, which this repository's skills call by name. `vendor/pstack/` holds a selected subset of skills (`blast-radius`, `bro`, `how`, `in-your-own-words`, `ketchup`, `reframe`, `sharpen`, `technical-writing`, `unslop` and `why`) from [backnotprop/pstack](https://github.com/backnotprop/pstack), a harness-neutral mirror of [cursor/plugins/pstack](https://github.com/cursor/plugins/tree/main/pstack). `vendor/trailofbits-skills/` holds the unmodified `property-based-testing` specialist skill from [trailofbits/skills](https://github.com/trailofbits/skills) (quarantined under its upstream CC-BY-SA 4.0 license notice). They install like any other skill. Each vendored source keeps:

| File | Holds |
| --- | --- |
| `source.conf` | upstream URL, tag, commit, the upstream path of each skill, and notices |
| `UPSTREAM.md` | provenance and credits |
| `NOTICES/` | every license notice that covers the payload |
| `upstream.sha256` | the SHA-256 of every file in a clean export of the pinned commit |
| `local-changes.tsv` and `patches/` | one row and one patch per locally changed file |

`scripts/check-vendor.sh` fails when a file differs from upstream without a row, when a recorded change was lost or edited again, when a row's path or patch name is malformed, when a patch does not turn the local file back into exactly the upstream file or two rows share one, when the payload holds a symlink, or when a notice is missing, empty or not a regular file.

Both vendor commands use Git as their undo copy, so they refuse to run while the source has uncommitted or ignored files. To change a vendored skill, edit it, then record the change (this fetches the pinned upstream to write the patch); only the file being recorded may be uncommitted. Commit the edit, row and patch together. Recording a file that matches upstream again, or an added file you have since removed, retires its row and patch:

```bash
scripts/vendor-refresh.sh --record mattpocock-skills vendor/mattpocock-skills/tdd/SKILL.md "why this change"
```

To refresh a source to a new tag, run `scripts/vendor-refresh.sh mattpocock-skills --tag vX.Y.Z` in one PR. It refuses to start unless the source is committed and `check-vendor.sh` passes for it, builds the new copy in a temporary folder, and replaces the source only when every step succeeded. If the replacement itself fails, it prints the Git command that restores the committed source. It replaces the payload from a clean export, regenerates `upstream.sha256`, carries each recorded change forward with a three-way merge against the old and new exports, and reports it as reapplied (patch remade), already upstream (row removed) or failed. A failed row is rewritten or retired by hand, and the PR body lists every row's outcome.

A skill rewritten beyond small changes moves to a top-level folder, keeps the notices covering what it retains in its own `LICENSE` (as `code-simplification/LICENSE` does), and credits its source. It takes a new name when the vendored original stays in `vendor/<source>/`, or keeps its own name when removed from `source.conf` (as `pr/` does; existing host installs repoint their link with `--adopt`).

## Running in the cloud

A cloud session's setup script installs skills the same way, from a stable path outside the repository being worked on, pinned to a tag or commit so every session loads the same skills:

```bash
set -euo pipefail
SKILLS_REF=${SKILLS_REF:?set SKILLS_REF to a tag or commit of the-sarge/skills}
src="$HOME/skills-src"
[ -d "$src/.git" ] || git clone --quiet https://github.com/the-sarge/skills.git "$src"
git -C "$src" fetch --quiet --tags origin
git -C "$src" checkout --quiet --detach "$SKILLS_REF"
"$src/scripts/install-skills.sh" --apply
"$src/scripts/install-skills.sh" --check --expect-ref "$SKILLS_REF"
```

How to refresh a cached cloud environment to a new ref is not yet established; the first cloud trial records it here.

What a skill can do there depends on the workflow phase:

| Phase | Needs | Examples |
| --- | --- | --- |
| Planning, reading, read-only review | this repository only | most skills, the vendored skills, `planit`'s planning stage |
| Pull requests, RAS review, merge | authenticated GitHub with REST access, and the `ras` CLI | `planit` after planning, `loop-review`, `loop-review-merge`, the `ras-*` skills, `implement-architecture-slice` |
| Journal closure | a `dev-journal` writer profile | `dev-journal`, `append-dev-journal`, the journal step of `planit`, `implement-architecture-slice` and `loop-review-merge` |
| Local Mac apps | macOS with the app installed | `omnifocus-cli`, `devonthink-cli`, `omnioutliner-cli` |

Claude's hosted GitHub proxy rejects GraphQL-backed `gh pr` commands. Without a writer profile, a journal account can only be left journal-pending, which is safe only where its retained inputs and named resume owner outlive the environment.

## Tests

```bash
task check          # every check, with the bash on PATH
task check-macos    # the same with /bin/bash (bash 3.2 on macOS) first on PATH, nested scripts included
task ci             # select affected suites for the PR diff
```

`task check` supports only Linux x86_64 and macOS arm64. It needs Task 3, `git`, `jq`, Perl and Python 3.9 or later on `PATH`, and uses `curl` to download the pinned `actionlint`, `rg` and `yq` when needed. On other platforms `scripts/test-ci-tools.sh` fails even with those tools on `PATH`.

`task check` runs a whitespace check of the change, `scripts/check-vendor.sh`, `scripts/test-check-vendor.sh`, `scripts/test-install-skills.sh`, `scripts/test-ci-tools.sh`, `scripts/test-preflight.sh`, `_shared/scripts/test-mq.sh` and the CI skill’s `test-skill.sh` and `test-validation.sh`, then audits this repository's CI against the standard it publishes. `_shared/scripts/test-mq.sh` needs only `jq`, `git`, and `sha256sum` or `shasum`, and uses a sequenced fake `gh` and fake clock; `standardize-github-ci` uses `actionlint`, `rg`, and mikefarah `yq` v4 (`scripts/ci-tools.sh` pins them). They run in CI on Linux and on macOS bash 3.2, and by hand on either:

```bash
/bin/bash _shared/scripts/test-mq.sh        # macOS bash 3.2
bash _shared/scripts/test-mq.sh             # Linux
```

The tests use temporary homes and fixture repositories and need no network once the pinned tools are installed. Run `bash scripts/test-ci-tools.sh` to exercise concurrent cache repair, offline tool selection and CI routing in isolation. Run `bash scripts/test-preflight.sh` to verify the reviewer panel, prompt contents and input handling through an installed skill link.

Tool installation requires Perl for per-version file locking. It uses a writable `skills-ci-tools` directory under the first available location among `RUNNER_TEMP`, `XDG_CACHE_HOME` and `$HOME/.cache`. Keep this cache private to your user. The installer accepts a cached executable by SHA-256 or an external tool on `PATH` by version. Otherwise it downloads the pinned release and verifies both archive and binary checksums before publishing it.

Pull requests follow the [portfolio CI standard](standardize-github-ci/references/ci-policy.md). Both required jobs start on ready PRs. Linux runs `task ci` and macOS runs `task ci-macos` under system Bash. [The suite selection script](scripts/ci-checks.sh) combines affected checks for mixed changes. `task check` and `task check-macos` always run everything.

| Changed inputs | Selected work |
|---|---|
| Files under `docs/` and root LICENSE, LICENSE.md or LICENSE.txt alone, when no row below names the file | Whitespace on Linux. The macOS Task reports that the lane is inapplicable. |
| Root README, `*/SKILL.md`, `*/agents/openai.yaml`, `_shared/REVIEW-LOOP.md`, `_shared/MERGE-PATH.md`, and the orchestrator’s `WORKERS.md` and `FOLLOW-UPS.md` | Installation and skill contract tests. The macOS shortcut covers only the root README, `*/SKILL.md` and `*/agents/openai.yaml` with optional inputs from the first row. Overlapping preflight, vendor, queue or CI skill changes still run there. |
| `preflight-code-review/SKILL.md` or `_shared/REVIEW-LOOP.md` | Also run prompt assembly tests on both platforms. Preflight references, the assembler and its tests take the complete route. |
| Queue helper, tests or fixtures | Queue and installation tests on both platforms |
| Vendor payload or vendor tooling | Vendor integrity, vendor fixtures and installation tests |
| Installer | Installation tests |
| CI skill or the design spec its tests read | CI skill fixtures and affected-check regression tests |
| Taskfile, shared CI tools, workflow, empty or unclassified change (including `GLOSSARY.md`, `AGENTS.md`, and reference files and templates in other skills outside the listed groups) | Complete checks |

Every applicable non-documentation route also checks whitespace, runs the CI skill’s repository-wide instruction assertions and audits CI. A failed comparison cannot justify a shortcut. An unavailable base stops the mandatory whitespace check. Use the [timing guide](standardize-github-ci/references/affected-checks.md) to distinguish runner wait from execution.
