---
name: pr
description: "Create, update, or write titles and bodies for GitHub pull requests. Use when opening a PR, composing or revising a PR description, or checking a branch diff and blast radius before submitting."
---

# Pull Requests

Open and describe pull requests so a reviewer can verify why the change exists, how it works, what proof backs it, and why it is safe to merge in under a minute.

Repository PR templates (`.github/pull_request_template.md`, `.github/PULL_REQUEST_TEMPLATE.md`, or `.github/PULL_REQUEST_TEMPLATE/`) and invoking-workflow fields (parent and plan pointers, plan commit, slice heading, `Refs #N` or closing keywords, and visible `#N` issue/PR references) take precedence over the generic layout below. Match the repository's domain language from `GLOSSARY.md` when present. Omit automatic AI provenance footers unless a repository explicitly requires one.

## 1. Preflight the branch

1. Inspect `git status --short --branch` and check whether a PR already exists for the current branch (`gh pr view --json url,number,title,state,baseRefName,headRefName`).
2. Read `git diff <base>...HEAD --stat` and review the full diff against the target base branch. Confirm only scoped, committed work is on the branch; surface stray files or mixed unrelated concerns (such as an unrelated refactor bundled with a behavior change) before opening.
3. Check recent merged PRs or `git log --oneline -n 20` for title conventions, and check for a repository PR template.

**Complete when:** branch cleanliness, existing PR state, diff scope, title convention, and any repository template are known.

## 2. Write the title

Squash-merge turns the PR title into the default-branch commit message. Follow the repository's title convention (defaulting to concise imperative or conventional `type(scope): subject`), lead with user or system impact rather than internal mechanics, and name a real symbol when one carries the change.

```text
BAD:  perf(server): negotiate permessage-deflate on the websocket
GOOD: perf(server): cut websocket frame size by 70%+ with gzipping
```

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
  - For a non-trivial or `one-way` PR resting on an unproven safety assumption, prove the fact at level 4 or 5 before opening, or mark it explicitly `unproven` and name the cheapest repro.

## 4. Scan and submit

1. Scan the title, body, quoted output, and attachments for secrets, tokens, credentials, private hostnames, or local-only filesystem paths.
2. Write the body to a temporary file and open a **draft** PR with `gh pr create --draft --title "<title>" --body-file <file>` (or update an existing PR with `gh pr edit <number> --title "<title>" --body-file <file>`). Open ready (omitting `--draft`) only when the user or repository workflow explicitly requests it.
3. If `gh pr create` fails because GitHub's GraphQL rate limit is exhausted, fall back to REST: `gh api repos/<owner>/<repo>/pulls -f title="<title>" -f head="<branch>" -f base="<base>" -F body=@<file> -F draft=true`.
4. Confirm the returned PR URL and number. Post no unsolicited follow-up PR comment.

**Complete when:** the diff and secrets scan are clean, every visible issue/PR reference includes its `#N` number, the PR is created (as a draft by default) or updated via `--body-file`, and the verified PR URL and number are reported.
