---
name: pr
description: "Create, update, or write titles and bodies for GitHub pull requests. Use when opening a PR, composing or revising a PR description, or checking a branch diff and blast radius before submitting."
---

# Pull Requests

Open and describe pull requests so a reviewer can verify why the change exists, how it works, what proof backs it, and why it is safe to merge in under a minute.

Repository PR templates (`.github/pull_request_template.md`, `.github/PULL_REQUEST_TEMPLATE.md`, or `.github/PULL_REQUEST_TEMPLATE/`) and invoking-workflow fields (parent and plan pointers, plan commit, slice heading, `Refs #N` or closing keywords, and visible `#N` issue/PR references) take precedence over the generic layout below. Match the repository's domain language from `GLOSSARY.md` when present. Omit automatic AI provenance footers unless a repository explicitly requires one.

## 1. Preflight the branch

1. Inspect `git status --short --branch` and check whether an **open** PR already exists for the current branch (`gh pr view --json url,number,title,state,baseRefName,headRefName,body`; if GraphQL-backed `gh pr` commands fail due to rate limits or a GraphQL-blocking proxy, query REST with `gh api "repos/<owner>/<repo>/pulls?head=<owner>:<branch>&state=open"`). Treat only a `state == OPEN` PR as an update target; ignore `CLOSED` or `MERGED` PRs and open a new PR instead. When updating an open PR, read its existing `body` first so workflow-required fields (`Refs #N`, parent/plan/slice pointers, filled template sections) are preserved.
2. Read `git diff <base>...HEAD --stat` and review the full diff against the target `<base>` branch. Confirm only scoped, committed work is on the branch; surface stray files or mixed unrelated concerns (such as an unrelated refactor bundled with a behavior change) before opening.
3. Check recent merged PRs or `git log --oneline -n 20` for title conventions, and check for a repository PR template.

**Complete when:** branch cleanliness, target `<base>` branch, open PR state (including existing `body` when updating), diff scope, title convention, and any repository template are known.

## 2. Write the title

Squash-merge turns the PR title into the default-branch commit message. Follow the repository's title convention (defaulting to concise imperative or conventional `type(scope): subject`), lead with user or system impact rather than internal mechanics, and name a real symbol when one carries the change.

```text
BAD:  perf(server): negotiate permessage-deflate on the websocket
GOOD: perf(server): cut websocket frame size by 70%+ with gzipping
```

**Complete when:** the title matches the repository's convention, states the user or system impact, and names the key symbol when one carries the change.

## 3. Compose the body

Keep the body proportional to the change and scannable in under a minute, with no fixed line cap. Skip preambles, drop empty sections, and omit file-by-file changelogs. Summarize and link long logs, SHA lists, or metric tables instead of pasting walls of raw output.

```markdown
## Why

<1–2 plain sentences leading with the problem solved or capability unlocked.>

## Summary

<Smallest visual(s) that make the change clear; omit visuals on small prose or config PRs.>

## Notes & Tradeoffs

- <Optional: 1–3 bullets for reviewer warnings, migrations, rejected alternatives a reviewer would otherwise ask about, or "worth a close look / safe to skim" pointers. Drop section if none.>

## Evidence

- **Before:** <observed output, screenshot, or failing test; note unavailable baseline honestly>
- **After:** <observed output, screenshot, or passing test>

## Merge Danger

**Door:** <one-way | two-way> — <brief reversibility note if one-way>

**Blast Radius:** Safe because <the one concrete fact safety depends on> (proof level <1–5>). <Non-grep risks or cleared checks when material.>
```

### Section rules

- **Why:** Open with the user-visible or system problem in plain human language, never an implementation inventory of deleted helpers and touched files.
- **Summary:** When a visual clarifies the change, read [references/visuals.md](references/visuals.md) and pick the smallest view(s) that tell the story in the clearest order (prefer `diff` blocks for edits to existing shapes and complete blocks for new shapes). Small prose or config changes need no diagram.
- **Notes & Tradeoffs:** Include only what saves a reviewer time or prevents a predictable review question: migrations, compatibility constraints, deliberate omissions, rejected alternatives, or which 1–2 files deserve close review while mechanical files are safe to skim. Drop the section when empty.
- **Evidence:** Report only evidence actually obtained. Screenshots are strongest for UI changes; exact commands and observed outputs for code. When no permanent test clears the repository's bar, write `Tests kept: none` and show the executable verification used instead. Identify checks not run or unavailable baselines without fabricating failing-before output.
- **Merge Danger:**
  - **Door:** Mark `one-way` for destructive or hard-to-reverse changes (data/schema migrations, wire or public API breaks, irreversible state) and `two-way` for cheap reverts.
  - **Blast Radius:** State **the one fact this change is safe because of** rather than a vague adjective or a grep list of callers. Trace what grep misses (wire formats, DB columns, teardown order, downstream consumers, another language reading the same bytes) and state where the safety fact sits on the proof ladder:
    1. Asserted only (insufficient on its own)
    2. Cited `file:line` or dependency source
    3. Walked the failure path step by step
    4. Ran real code (a focused test or script that fails loud if wrong)
    5. Reproduced in the running app
  - For a non-trivial or `one-way` PR resting on an unproven safety assumption, run real code to prove the fact at level 4 or 5 before opening. Mark it `unproven` (stating why execution is blocked in this environment and naming the cheapest repro) only when running that proof is genuinely unavailable.

**Complete when:** all required template and workflow fields (including preserved fields when updating an open PR) are present, empty sections are dropped, evidence reflects only observed runs, and any non-trivial or `one-way` safety assumption holds level 4–5 execution proof (or a documented execution-blocked `unproven` note with the cheapest repro).

## 4. Scan and submit

1. Confirm the remote branch matches local `HEAD` before creating or updating the PR (pushing with `git push -u origin <branch>` when push is authorized so the GitHub diff matches the preflighted commits, secrets scan, and evidence).
2. Scan the title, body, quoted output, and attachments for secrets, tokens, credentials, private hostnames, or local-only filesystem paths.
3. Write the body to a temporary file and open a **draft** PR with `gh pr create --draft --base "<base>" --title "<title>" --body-file <file>` (or update an existing **open** PR with `gh pr edit <number> --title "<title>" --body-file <file>`). Open ready (omitting `--draft`) only when the user or repository workflow explicitly requests it.
4. If GraphQL-backed `gh pr` commands fail (rate-limit exhaustion or a GraphQL-blocking proxy), fall back to REST while preserving the selected draft/ready mode:
   - Create: `gh api repos/<owner>/<repo>/pulls -f title="<title>" -f head="<branch>" -f base="<base>" -F body=@<file> -F draft=true` (pass `-F draft=false` when explicitly opening ready).
   - Update open PR: `gh api -X PATCH repos/<owner>/<repo>/pulls/<number> -f title="<title>" -F body=@<file>`.
5. Confirm the returned PR URL, number, and draft/ready state. Post no unsolicited follow-up PR comment.

**Complete when:** the remote branch matches `HEAD`, the diff and secrets scan are clean, every visible issue/PR reference includes its `#N` number, required `Merge Danger` execution proof (or an execution-blocked `unproven` exception) is satisfied, the PR is created against `<base>` (as a draft by default) or an open PR is updated via `--body-file`, and the verified PR URL and number are reported.
