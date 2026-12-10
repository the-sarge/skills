# Single-source skills: one repository, one install script

Status: revision 3. Revision 2 was approved by Josh on 2026-12-09 with the four recommended decisions ("Approve as recommended"); it resolves the RAS consideration recorded under [Review history](#review-history). Revision 3 narrows what the scripts promise after PR #54's review loop stopped, approved by Josh on 2026-12-09 ("Narrow as recommended"); its dangling-link rule was narrowed again after a second stop, approved the same day ("Yes, report all"). All four hosts were switched on 2026-12-10 and passed (see [Rollout record](#rollout-record)). PR 2 merged the same day with a scope Josh widened (see [PR 2](#pr-2-dotfiles-stop-carrying-skills)), and the old journal skill releases were then deleted on every host. The cloud trial still needs Josh's go.

## Outcome

`the-sarge/skills` is the only source of every skill any agent loads from a personal skill root, on every host and in a verified cloud surface. One script in this repository links its skills into each agent's skills root and reports drift. Updating a host means `git pull` in its serving checkout and running the script; a cloud session's setup is an HTTPS clone plus the same script.

## Why

- **Agents silently ran old rules.** After PR #49 merged and the live checkout was fast-forwarded, `implement-architecture-slice` in Claude and Codex still ran the pre-#49 review loop. A temporary journal install had pointed those entries at a snapshot of skills commit `3dda4d9` and disabled Codex's live copies in `~/.codex/config.toml`. The plan to retire those bindings replaced them with a new snapshot instead. Nothing reported the drift.
- **Several places hold skill wiring.** Dotfiles stows `~/.agents/skills` as part of a folded `~/.agents` link: per-skill links into this repository plus 28 vendored third-party skills. `~/.claude/skills` is untracked, with hand-made links into `~/.agents/skills`. Antigravity reaches skills through two aliases, one of them straight into dotfiles. One host serves skills from dotfiles copies rather than a checkout. Adding a skill takes a dotfiles PR and hand-made links on every host.
- **Cloud agents see none of it.** A cloud session gets a fresh machine. Sixteen of this repository's skill files call the third-party skills by name (`code-review`, `tdd`, `pr`, `writing-for-agents`, `codebase-design` and others), so cloning this repository alone yields skills whose dependencies are missing.

## Facts this plan relies on

- `the-sarge/skills` and dotfiles are both public. Host names, per-host state and detailed rollout records (inventories, adopt lists, configuration history, backups) stay in the operator's private notes (the OmniFocus project note for this work). This plan refers to hosts only by role and records only brief role-level outcomes and lessons.
- The 28 third-party skills come from dotfiles' `.skill-lock.json`: 27 from `mattpocock/skills` and `find-skills` from `vercel-labs/skills`. All 27 `mattpocock/skills` copies are byte-identical to upstream tag `v1.3.2`. No name collides with a skill in this repository, and none links into a sibling skill by relative path.
- Notices: `mattpocock/skills` is MIT, copyright Matt Pocock. Its `pr` skill credits and adapts HumanLayer's `show-me` skill, which carries HumanLayer's MIT notice. The `vercel-labs/skills` revision matching the installed `find-skills` has no root license file; a later commit adds one with different skill bytes.
- Each agent root holds entries this plan must not touch: the Claude app's `synced` folder and a Rex stub in `~/.claude/skills`; a second Rex stub in `~/.agents/skills`; Codex's `.system`, `codex-primary-runtime` and `warm-up` in `~/.codex/skills`.
- Discovery: Claude reads `~/.claude/skills`. Codex reads `~/.codex/skills` and `~/.agents/skills` and honours per-path and per-name disables in `config.toml` ([Codex skill locations](https://learn.chatgpt.com/docs/build-skills#where-codex-loads-local-skills)). Antigravity CLI gives its CLI-specific root precedence and also searches its personal configuration root ([Antigravity discovery](https://antigravity.google/docs/customization-discovery/#where-antigravity-looks)). Gemini CLI, which read `~/.agents/skills` as a native alias, is deprecated; Antigravity CLI (`agy`) replaces it. Claude's cloud sessions bundle some skills (including `/code-review`) and may reuse a cached environment without rerunning setup ([Claude cloud environments](https://code.claude.com/docs/en/cloud-environments#environment-caching)).
- A whole-root symlink to the checkout would let the apps above write into the repository, so each root keeps per-skill links owned and checked by a script.
- `_releases/legacy-hold/append-dev-journal` is a complete same-name skill inside the checkout, so "resolves somewhere in the checkout" is not a sufficient check.
- One host's checkout carries the journal hold's two files modified in place (`append-dev-journal/SKILL.md` and `scripts/dev_journal.py`, byte-identical to `_releases/legacy-hold/`). Both files also change in the incoming revision.
- Each host's journal pin installer recorded a partial "before" state under `~/.local/share/dev-journal/skill-releases/`. It covers the journal selectors only, so it cannot by itself restore a host.

## Design

### Repository layout

```text
skills/
├── <own skills>/                  # unchanged
├── _shared/                       # linked beside the skills
├── _releases/ docs/ scripts/      # never linked
├── vendor/
│   └── mattpocock-skills/
│       ├── NOTICES/               # Matt Pocock MIT and HumanLayer MIT, verbatim
│       ├── UPSTREAM.md            # source URL, tag, commit, per-skill path, credits
│       ├── upstream.sha256        # SHA-256 of every file in a clean export of that commit
│       ├── local-changes.tsv      # path, state, local SHA-256, patch, reason
│       ├── patches/               # one reproducible patch per local change
│       └── <27 skills>/
└── scripts/
    ├── install-skills.sh
    ├── check-vendor.sh
    └── vendor-refresh.sh
```

`find-skills` is shown as dropped, per decision 2. If it is kept, it gets its own `vendor/vercel-labs-skills/` pinned to the revision matching the installed tree, with the notice gap recorded in `UPSTREAM.md` and accepted at import.

### `scripts/install-skills.sh`

- **Managed names and exact targets.** A managed name is a direct child of the repository root or of `vendor/<source>/` containing `SKILL.md`, plus `_shared`. Its only correct entry in a root is a symlink whose target is exactly that folder's absolute path. `_releases`, `docs`, `scripts` and `vendor` itself are never managed. Two managed folders with one name, or a source without a `_shared` folder, fail the run before anything changes.
- **Roots.** `~/.agents/skills` and `~/.claude/skills`. `~/.codex/skills` is not a root: linking both makes Codex list each skill twice. Antigravity's CLI root becomes an alias to `~/.agents/skills` during rollout.
- **Source validation.** The script prints the source path, `HEAD`, and any local modification under a managed folder. It refuses a linked worktree as the source of a persistent install; `--source-override` exists for test homes. `--expect-ref REF` reports when `HEAD` differs.
- **Destination validation.** No part of a root's path below `$HOME` may be a symlink, and the root must lie outside every git work tree. One rule catches a root folded into dotfiles and any alias into another folder such as `~/.codex/skills`, whatever its spelling. `--check` reports such a root and still inspects its entries; `--apply` refuses to write into it. After rollout both roots are real folders.
- **`--check`** (default) writes nothing. It reports:
  - each managed name whose entry is missing, a real folder, or a link with any target other than the exact one, including two-hop aliases;
  - each dangling link in a root, whatever it points at. A dangling link in a skills root is broken wherever it points, so the script does not work out whether a missing target lies inside this checkout: deciding that meant resolving every spelling of a path, and review kept finding new ones.
  - each managed name also present in `~/.codex/skills` (and in `$CODEX_HOME/skills` when that is set elsewhere);
  - a note to inspect `~/.codex/config.toml` by hand when it mentions skills. The script does not parse Codex config: a home-made reader for TOML kept missing forms in review, and the rollout's Codex step inspects it by hand.

  It exits non-zero when it reports a problem. The Codex note is advice for the operator and does not change the exit status.
- **`--apply`** creates missing entries. It replaces an existing entry only when that entry is a symlink whose current target string appears for that name in an adopt file (`--adopt FILE`). The adopt file is the reviewed list of expected prior targets: dotfiles links, the snapshot pins and Claude's `../../.agents/skills/<name>` aliases. Real folders and unlisted links are reported and left in place. It removes a link only when that link dangles, its name is not managed, and the adopt file lists that name with its exact current target. Nothing is removed on inference.
- **Portability.** bash plus coreutils on macOS and Linux. No network.

### Dotfiles

Dotfiles keeps its skill payload until every host has migrated or has an approved disposition, so a routine pull never withdraws a host's skills mid-migration. Then one dotfiles PR:

- removes `agents/.agents/skills/` and `agents/.agents/.skill-lock.json`;
- changes the bootstrap to stow `agents`, `claude` and `codex` one at a time with `--no-folding`, `--ignore='skills'` and `--ignore='\.DS_Store'`, so `~/.agents`, `~/.claude` and `~/.codex` stay real folders, an old checkout's leftovers under `agents/.agents/skills/` are left alone, Finder metadata never blocks a stow, and one package's conflict does not block the others;
- ignores `/agents/.agents/skills/` in `.gitignore`, so leftover untracked skills on existing hosts cannot be committed back;
- drops the nonexistent `smug` package from the bootstrap and the package table;
- replaces the README's skills section with a pointer to this repository's script.

`npx skills` is no longer used to install anything.

### Vendored skills and local changes

Vendored skills may be edited. Upstream notices stay with them.

- **Each local change is bound to content.** It is one row in `local-changes.tsv` and one patch in `patches/` made against the clean upstream export. The row records the path, its state (`modified`, `added` or `deleted`), the SHA-256 of the local file and the reason.
- **`scripts/check-vendor.sh` (offline)** fails when:
  - a payload file's hash matches neither `upstream.sha256` nor its row;
  - an upstream file is missing without a `deleted` row;
  - a row's file matches upstream, meaning the change was lost;
  - a row's hash differs from the file, meaning a second unrecorded edit or a partly lost change;
  - a row's path is not a plain path inside a configured skill folder, or its patch name is not a plain file name;
  - two rows share a patch, or a patch, reversed in scratch space, does not leave exactly the upstream file (or, for an addition, nothing);
  - a payload file is a symlink;
  - a notice is missing, empty, a symlink, or not a regular file.

  It runs with the repository's tests now and joins skills-repo CI when that lands.
- **`scripts/vendor-refresh.sh SOURCE --tag TAG`** requires the source to have no uncommitted or ignored files, so Git holds an exact undo copy of everything it replaces. Configured upstream paths must be plain relative paths that pass through no symlink. It also refuses unless `check-vendor.sh` passes for that source; only a first import, with no pinned commit yet, skips that check. It builds the candidate in a temporary folder and replaces the source only after every step succeeded. If the replacement itself fails, it prints the Git command that restores the committed source. It exports the exact upstream commit cleanly with `git archive` and regenerates `upstream.sha256` from that export. It replaces the payload and carries each recorded change forward with a three-way merge (`git merge-file`) of the local file, the old export and the new export, then remakes the change's patch against the new export. (`git apply --3way` was dropped because it stages into the index, and plain `git apply` fails whenever upstream shifts a hunk's position.) `--record` requires every other path in the source to be committed (the recorded file itself may be uncommitted), then writes a change's patch and row. It then prints one line per prior row: reapplied, already upstream, or failed. A failed patch is rewritten or retired by hand. The refresh PR records every prior row's outcome, and `check-vendor.sh` must pass.
- **A rewrite becomes an own skill.** It moves to a top-level folder under a new name, keeps the applicable notices in its own `LICENSE` (as `code-simplification/LICENSE` already does), and credits the source.

### Cloud sessions

The README's skill table states prerequisites per workflow phase, not one label per skill:

- **Planning, reading, read-only review:** the repository only. Covers most skills, including `planit`'s planning stage.
- **PR, RAS review and merge:** authenticated GitHub with REST access and the `ras` CLI. Claude's hosted GitHub proxy rejects GraphQL-backed `gh pr` commands ([GitHub proxy](https://code.claude.com/docs/en/cloud-environments#github-proxy)).
- **Journal closure:** a `dev-journal` writer profile. Without one, a cloud session can only leave the account journal-pending, and that is safe only where the retained inputs and named resume owner survive the environment's disposal.
- **Mac apps:** `omnifocus-cli`, `devonthink-cli`, `omnioutliner-cli` are local-Mac only.

The README's cloud recipe, for Claude Code cloud environments:

1. A setup script clones `https://github.com/the-sarge/skills.git` to a stable path outside the consumer repository.
2. It checks out a pinned ref idempotently.
3. It runs `install-skills.sh --apply`, then `--check --expect-ref REF`.

The machine-readable source definition lives in `source.conf` beside `UPSTREAM.md`.

The recipe also documents how to refresh a cached environment to a new ref, as established by the trial.

## PR breakdown

### PR 1 (this repository): vendor, install script, vendor checks

Changes:

- The vendored payload, `NOTICES/`, `UPSTREAM.md`, an empty `local-changes.tsv`, an empty `patches/` and `upstream.sha256`. All are produced by `vendor-refresh.sh` from tag `v1.3.2`, not copied from dotfiles; that the payload matches the dotfiles copies is checked.
- `scripts/install-skills.sh`, `scripts/check-vendor.sh`, `scripts/vendor-refresh.sh`.
- README: skill table with phase prerequisites, install and check instructions, cloud recipe, how to change and refresh a vendored source.
- `scripts/test-install-skills.sh` against temporary homes, on macOS and Linux. Seams:
  1. Fresh roots: `--apply` creates exactly the managed links, and `--check` then passes.
  2. Wrong entries are reported by `--check` with no writes: an outside snapshot pin, a link to the in-checkout hold, a link to the wrong live skill, a two-hop alias, a folder missing `SKILL.md`.
  3. Authority: `--apply` replaces an adopt-listed link. It leaves in place, with a report: a same-name real folder holding a sentinel file, a foreign symlink, an unlisted manually created checkout link, and a user-repointed installer link. Before-and-after trees prove it.
  4. App entries (`synced`, a real Rex folder, `.system`) are untouched in every mode.
  5. Every dangling link in a root is reported, whatever it points at. `--apply` removes one only when the adopt file lists its name and exact target; unlisted ones are kept.
  6. A duplicate managed name fails before any write.
  7. Codex: a same-name `~/.codex/skills` entry is reported, and a `config.toml` that mentions skills produces a note to inspect it by hand.
  8. A root reached through a symlink below `$HOME` (folded into dotfiles, or aliased to `~/.codex/skills`) or lying inside a git work tree is reported with its entries' drift and not written. A linked worktree is refused as a persistent source. A source without `_shared` fails before any write.
  9. `_shared` is linked, and a managed skill's `../_shared/` reference resolves through its root.
- `scripts/test-check-vendor.sh` against a two-version fixture source. Seams:
  10. Unrecorded edit; second edit to a recorded file; partly lost change in a two-change file; missing upstream file without a `deleted` row; recorded change lost to upstream content. Each fails, naming the file.
  11. Refresh across two versions reports every prior row as reapplied, already upstream or failed. The regenerated `upstream.sha256` matches an independent clean export even when local edits are present.
  12. A missing, empty or symlinked notice fails, as does a corrupt or wrong-path patch. Refresh and record refuse uncommitted state, and a refresh that fails, including a failed download, leaves the committed source unchanged or restorable from Git.

Review contract:

- **Acceptance:** seams 1–12 pass on macOS and Linux. `check-vendor.sh` passes on the real tree. A diff of the vendored payload against a clean `v1.3.2` export is empty.
- **Preserve:** every existing skill's content and relative links.
- **Non-goals:** changing any host, dotfiles, dev-journal or Codex config; a CI workflow (skills-repo CI is its own planned item); editing vendored skill text.
- **Blast radius:** additive files. Nothing links them until a host runs the script.
- **Guarantee level:** `--check` detects every managed name whose entry is not the exact link, every root reached through a symlink or inside a work tree, and every dangling link in a root. It does not read Codex config. Vendor refresh and record rely on Git for undo and refuse to start without it. Agent discovery is verified per host in the rollout, not by tests.
- **Review budget:** the shared review loop's default.

### PR 2 (dotfiles): stop carrying skills

Opened only after every host has migrated or has an approved disposition. Contents as under [Dotfiles](#dotfiles). Acceptance: the documented fresh-home bootstrap on a temporary home, with a regular `.DS_Store` in both the `agents` package root and the home, produces a real `~/.agents` folder holding the `AGENTS.md` link and no skills, leaves the home's `.DS_Store` unchanged, and running the installer afterwards writes nothing into dotfiles.

Merged as [the-sarge/dotfiles PR #30](https://github.com/the-sarge/dotfiles/pull/30) on 2026-12-10 (`a04f2c0`). Josh widened the contract that day after the fresh-home test showed that the folded `claude` and `codex` packages made `~/.claude` and `~/.codex` links into dotfiles, so the installer refused `~/.claude/skills`: those packages are stowed unfolded too, and the missing `smug` package left the bootstrap. Review added the `skills` ignore, per-package stows and the `.gitignore` rule. The acceptance test passed on the merged head with 16 checks, adding a populated `~/.claude/skills`, no `.skill-lock.json`, and a rerun of the agent-package stows on an installed home with leftover files under `agents/.agents/skills/`.

## Rollout (operator steps; each host needs Josh's go)

### Rehearsal, before the first host

Rehearse the whole switch and its rollback in two temporary homes against a scratch dotfiles clone. Each home starts with a folded `~/.agents`, ordinary dotfiles skills, an absolute snapshot pin, a real Rex folder, a `.DS_Store` in the skills folder, and independent regular `.DS_Store` files in the `agents` package root and in the home itself (seed the folded `~/.agents` with `stow --ignore='\.DS_Store' agents`, since a plain `stow` would link the package's file into the home and hide the conflict), and one serves skills from real dotfiles copies. Switch one home and leave the other unmigrated. Then:

- Verify the unmigrated home still serves its full catalog.
- Verify the migrated roots are independent of dotfiles.
- Verify Rex's contents survive.
- Inject a failure after unfolding and another after a partial install, roll back each, and compare with the starting inventory.

### Per host

1. **Inventory, privately.** Record:
   - serving revisions and local modifications;
   - the physical layout of `~/.agents`, `~/.claude/skills`, `~/.codex/skills` and both Antigravity aliases;
   - untracked and ignored files under dotfiles' `agents/`, real folders such as Rex, and the dev-journal pin records;
   - a byte copy of `~/.codex/config.toml`.
2. **Journal preflight.** The operator runs `dev-journal profile show --profile "$PROFILE"` and records the role. `diff -rq` each active `dev-journal` and `append-dev-journal` payload against the incoming checkout revision; any behavioural difference goes to the operator before the switch. On the host with modified hold files, the operator decides their disposition and preserves both files before any fast-forward; the fast-forward is rehearsed in a scratch clone first.
3. **Pull** the serving checkout to the approved ref.
4. **Unfold `~/.agents`.** Run `stow -D --ignore='\.DS_Store' agents`, then `stow --no-folding --ignore='skills' --ignore='skill-lock\.json' --ignore='\.DS_Store' agents`, dry-run with `-n -v` first. The `.DS_Store` ignore is required: Finder leaves one in the package root, and stow refuses to place it over an existing `~/.DS_Store`. Copy the Rex stub's contents into the new `~/.agents/skills/rex`.
5. **Install.** `install-skills.sh --apply --adopt <reviewed list for this host>`. Its follow-up check may still report only the Codex duplicates recorded in the inventory; any other problem stops the rollout.
6. **Codex.** Remove the snapshot links and the stray `redesign-pipeline` link from `~/.codex/skills`. Re-enable the disables recorded in `discovery.json`. Then `install-skills.sh --check --expect-ref REF` must pass, and the operator confirms by hand that `config.toml` disables no managed skill.
7. **Antigravity.** Repoint the CLI-specific alias to `~/.agents/skills`. Confirm the configuration alias resolves there too.
8. **Verify in fresh sessions** of Claude, Codex and Antigravity CLI (and the App where used). Gemini CLI is not verified: it is deprecated, and Antigravity CLI (`agy`) replaces it. Each must load from the checkout at `REF`: one ordinary skill, `implement-architecture-slice`, `dev-journal`, `append-dev-journal` and one vendored skill the model can invoke, such as `tdd` (a skill marked `disable-model-invocation: true`, such as `ask-matt`, never appears in a session's own list). The wrapper's relative reference must resolve. The operator runs `dev-journal agent --profile "$PROFILE" repository resolve --remote <skills remote>` read-only and records the selected repository.
9. **Rollback** on any failure: remove the new `~/.agents` folder, restow `agents` folded with `stow --ignore='\.DS_Store' agents`, and restore the Claude, Codex and Antigravity entries and `config.toml` from the inventory. Pointing back at the known snapshot is valid temporary recovery. Keep `~/.local/share/dev-journal/skill-releases/` until every host has passed step 8 (done: deleted on every host on 2026-12-10, each copy archived in that host's private rollout backup).

Order: the host with the live checkout first, then the copy-served host, then the host with modified hold files after its disposition, then the unreachable host. PR 2 waits for all four, or for Josh's recorded disposition of any host left behind.

### Rollout record

- **Host 1, the live-checkout host (2026-12-10, `9cf1b94`):** steps 1–7 passed. Step 8 passed for Claude, Codex and Antigravity CLI sessions, the Antigravity App (confirmed by the operator), the wrapper's relative reference and the journal repository lookup. Lesson: a Finder `.DS_Store` in the `agents` package root blocked stow in both directions until ignored; the commands above now include the ignore. Details are in the operator's private notes.
- **Host 2, the copy-served host (2026-12-10, `23012b5`):** steps 1–7 passed. Step 8 passed on structural checks (every client folder serves the required skills from the checkout, the wrapper's relative reference resolves, the journal repository lookup succeeds) and a fresh Codex session; Josh waived per-host fresh-session tests. Lesson: unstowing `agents` also removes a dangling `~/.tmux` link owned by another package; recreate it as it was.
- **Host 3, the host with modified hold files (2026-12-10, `23012b5`):** Josh chose to discard the hold files; both were preserved first and the fast-forward was rehearsed in a scratch clone. This host had never been stowed, so step 4 became moving its real managed copies into the backup before installing; both Antigravity aliases were created. One unmanaged skill installed outside dotfiles and this repository was left in place. Step 8 passed on the structural checks.
- **Host 4, the previously unreachable host (2026-12-10, `23012b5`):** steps 1–7 passed; it has no Antigravity CLI. Step 8 passed on the structural checks. Codex cannot run there and stays off it by Josh's decision.

### Cloud trial

From a different repository, in a Claude Code cloud environment set up with the documented recipe:

- Confirm the loaded source path and revision of `planit` and of a vendored skill with no bundled namesake (for example `wait-what`).
- Confirm that `planit`'s `../_shared/` reference resolves.
- Rerun setup against an existing clone to show it is idempotent.
- Refresh a cached environment from ref A to ref B and show the session loads B.

The trial covers discovery and planning only, with no PR, merge or journal closure.

## Decisions for Josh (approved as recommended)

1. **The modified hold files on the Linux host.** Recommendation: discard them during that host's switch. The operator first confirms the host's writer profile and preserves both files.
2. **`find-skills`.** Its job is installing skills with `npx skills`, which this plan retires, and its pinned revision has a notice gap. Recommendation: drop it.
3. **Vendor layout.** Recommendation: `vendor/<source>/` as above.
4. **A drift check in sessions.** Recommendation: leave it out, since it adds a gate. Run `--check` after each pull.

## Not traced

- How Antigravity App discovery behaves after the CLI alias is repointed (checked in rollout step 8; confirmed on host 1).
- The unreachable host's current state (inventoried at its turn).
- The cached-environment refresh method (established by the cloud trial and then documented).

## Review history

- RAS consideration `20261209T233334-f271ceec2873b4f58982efff` on revision 1 recommended revision before approval, raising 12 fixes. All 12 were dispositioned `fix-now` and resolved in revision 2:
  - 1, 2: migrate before deleting the dotfiles payload; full private inventory and rehearsed rollback
  - 3: adopt list replaces blanket replacement; dangling-only removal
  - 4: source and destination validation
  - 5: exact targets and the Codex disable report
  - 6: cloud trial from a consumer repository with source and refresh proof
  - 7: journal payload diff and operator read-only checks
  - 8: Antigravity aliases
  - 9: hosts by role only
  - 10: notices including HumanLayer
  - 11: content-bound local changes and refresh reporting
  - 12: phase prerequisites

  Its "Do Not Act On" items were not acted on. Revision 1 was never pushed and was replaced in the local commit, so no host names reach the public history.
- The code-review preparation pass on PR #54 (Standards and Spec axes) led to eight fixes:
  - help output
  - a pinned cloud recipe with `--expect-ref`
  - a seam 3 tree comparison
  - patches remade on reapply
  - the three-way merge above
  - root paths derived from one list
  - trailing-slash former links
  - a guard for metadata-named skills

  Rejected: an empty tracked `patches/` (git cannot track it), allowing `--check` from a linked worktree, and small duplication smells.
- RAS review of PR #54, round 1 (`20261210T004850-4336b9386af5345e73c7268d` at `e1324ef`): 16 clusters, all accepted `fix-now` (part of C-001 rejected: hidden folders stay unmanaged) and fixed at `3596bee`, `40669a5` and `c95a7fa`.
- RAS replacement review, round 2 (`20261210T011410-a3aa95cd026ca74600905303` at `c95a7fa`): 13 clusters. Seven showed round-1 fixes were incomplete at the same rule and owner: Codex config reading (a home-made TOML reader, which the shared loop treats as a design stop), keeping out of `~/.codex/skills`, vendor refresh safety, and stale-link removal. The loop stopped without fixing. Revision 3 narrows each part as above, and the rest are folded in: `_shared` required, notices and patches validated, download failures caught. Deferred: Git settings such as line-ending conversion altering an export (C-001, low). The revised contract gets a fresh bounded review.
- Fresh review under revision 3 (`20261210T014948-5870fa61aa2e0367b1c0ba6d` at `8afeff6`): 14 clusters accepted `fix-now` and fixed with regressions (relative and aliased dangling links, both Codex folders, exact adopt names, punctuated checkout paths, ignored files, symlinked upstream ancestors, row-path and patch-name validation, reversal leaving exactly the upstream file, blocked additions as failed rows, safely quoted restore command, and the rollout check order). The Codex note stays advisory, as the narrowing intended; the plan text now says so. Deferred: an upstream tag that drops a configured skill's `SKILL.md` (C-012), which needs a policy decision.
- Verification of that review (at `9bd5a87`, then `f1f68f7`) resolved 15 clusters. The dangling-link report then failed twice at the same rule, through a dangling alias and through a differently cased spelling, which is the shared loop's repeated-root stop. Josh chose to report every dangling link in a root ("Yes, report all"), which removes the path resolver; with that answer he also confirmed the Codex note stays advisory. The same verification found that check-vendor reused scratch folders across sources, fixed with a fresh folder per row.
- Verification at `9941214` cleared the blocking projection; its one new low finding (a multiline link name hiding a dangling link) was fixed at `53e1830`. The replacement review (`20261210T025043-8d9448ba643a700e813f4852` at `53e1830`) was the last ordinary round. Its new roots were dispositioned under the review-round budget: deferred, as vendor-tool hardening before the first upstream refresh or first recorded change (C-002, C-004, C-006, C-011, C-014, C-016, C-020, C-023, C-024), install-script edge cases (C-005, C-018, C-021), and follow-ups (C-001 cached cloud setup with a dirty clone, C-008 non-ASCII patch paths); rejected, C-012 (newlines in `$HOME` or `$CODEX_HOME`, tabs in vendor folder names). None was critical, and nothing runs the vendor tools before they are revalidated against the merged head.
