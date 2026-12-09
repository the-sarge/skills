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
_shared/            # protocol documents several skills compose
_releases/          # reviewed installation states that are not installed
```

`_shared/` is not a skill. It holds protocol documents that skills reference as
`../_shared/<FILE>.md`, so the rules live in one place instead of being restated
— and drifting — inside each caller.

| Document | Owns |
| --- | --- |
| `_shared/REVIEW-LOOP.md` | independent finding disposition, semantic finding-family classification, representation and repeated-root stops, and the bounded manual review/fix/verify loop |
| `_shared/PREFLIGHT-REVIEWERS.md` | the Counterexample and Claims reviewer briefs, the rules every preflight reviewer follows, and reviewer model tiers for the code-review preparation pass |
| `_shared/CONTRACT-CLOSURE.md` | representation-aware, artifact-aware, evidence-budgeted coverage arguments for materially risky accepted invariants |
| `_shared/DESIGN-COST.md` | weighing design options by the ordering and consistency obligations they add before footprint, the owner's-design counterfactual, revisit triggers for rejected alternatives, and borrowed invariants |

These are the only review-loop and contract-closure protocols. Repositories supply facts and, rarely, a labelled `Review-loop exception:` in `AGENTS.md`; see `_shared/REVIEW-LOOP.md`.

## Installing

Skills are discovered from a skills directory — commonly `~/.claude/skills`.
Symlink the ones you want, or the whole tree:

```bash
git clone git@github.com:the-sarge/skills.git ~/code/github.com/the-sarge/skills

# individual skills
ln -s ~/code/github.com/the-sarge/skills/planit ~/.claude/skills/planit

# or everything, including _shared but not _releases
for d in ~/code/github.com/the-sarge/skills/*/; do
  [ "$(basename "$d")" = _releases ] && continue
  ln -s "$d" ~/.claude/skills/"$(basename "$d")"
done
```

Link `_shared` too, and link `dev-journal` wherever `append-dev-journal` is linked: the wrapper refers to it as `../dev-journal/`. Skills that reference `../_shared/…` resolve it relative to
their own location in the skills directory, so a missing `_shared` leaves those
links broken with no error — the referencing skill simply proceeds without the
protocol it was supposed to compose.

## Releases

`_releases/` holds reviewed installation states that ship beside, not in place of, the live skills. Installation never links `_releases/` (the install loop above skips it), so merging or pulling one leaves every installed skill unchanged. Each `_releases/<state>/<skill>/` directory is a complete, self-contained skill that keeps its live skill's name; installing one is an explicit link or copy change by whoever owns that transition.

| State | Contents |
| --- | --- |
| `_releases/legacy-hold/append-dev-journal/` | journal-cutover hold: pauses Markdown and hosted journal writes, preserves each account's inputs, and reports journal-pending; its `scripts/dev_journal.py` stub refuses every cached legacy command |

## The RAS family

Most skills here drive [RAS](https://github.com/the-sarge/ras), a multi-agent
review and implementation system. `ras` is the router; use it when the right
operation is not yet clear. The rest map to one RAS operation each:

| Skill | Operation |
| --- | --- |
| `ras-review` | one-shot multi-agent review of a pull request |
| `ras-verify` | re-check a prior run against an exact head |
| `ras-review-loop` | agent-judged manual review/fix/verify iteration |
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

`planit` plans standalone work and drives it to merge.
`architecture-handoff` packages reviewed architecture candidates into dispatchable
programs; `implement-architecture-slice` executes one of its child slices.
`loop-review` and `loop-review-merge` run a PR through the review loop on its own.
`dev-journal` writes, reads, and amends hosted development-journal entries; `append-dev-journal` is its compatibility name for older journal steps and writes no Markdown journal. `standardize-github-ci`, `omnifocus-cli`, `devonthink-cli`, and `omnioutliner-cli` cover CI policy and local tool access.

`orchestrate-architecture-program` coordinates an existing audited program through fresh workers, delegates routine follow-up triage and approval of in-scope `planit` plans, and keeps GitHub issues authoritative. It uses `implement-architecture-slice` for audited children and a separately installed `triage` skill for follow-ups. Existing or requested OmniFocus mirrors are conveniences; failed synchronization is recorded for repair without blocking independent GitHub work.

`redesign-pipeline` drives whole-pipeline diagnosis and iterative redesign against end-to-end targets, with a reusable experiment template and explicit qualification and delivery criteria.

## Scripts

Skills invoke their own helpers as `<skill-base-dir>/scripts/<name>`, resolved at
run time. Do not hardcode an absolute path — it breaks for every other install.
