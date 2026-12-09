# Explainer Skill Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an `explainer` skill that turns a topic into a verified, interactive, standalone HTML explainer page (mechanism or disagreement kind), and smoke-test it on Bloom filters.

**Architecture:** One user-invoked skill directory: a short `SKILL.md` with the five-stage workflow, reference files loaded at the stage that needs them, three subagent briefs, and an HTML starter shell in `assets/`. No build toolchain; pages are vanilla HTML/CSS/JS with KaTeX from a pinned CDN.

**Tech Stack:** Markdown (skill files), HTML/CSS/vanilla JS (template), KaTeX 0.16.x via jsDelivr with SRI, Python 3 for verify scripts.

**Spec:** `docs/superpowers/specs/2026-12-09-explainer-skill-design.md`

## Global Constraints

- Follow the `writing-for-agents` skill and its `SKILL-MECHANICS.md`: progressive disclosure, a completion criterion on every stage, leading words, positive phrasing over prohibitions, no duplicated meanings across files.
- Markdown prose is soft-wrapped: one physical line per paragraph.
- Harness-neutral wording: "a subagent", "a browser tool", "a fresh context"; no Claude-Code tool names.
- No hard budgets on page length, widget count, or research time.
- Pages are one `index.html` with all page code inline; external requests only for pinned, integrity-checked KaTeX and web fonts; readable with system fonts and raw TeX if those fail.
- Default output root `~/explainers/<topic-slug>/` containing `index.html`, `plan.md`, `sources.md`, `verify/`.
- No browser-tooling installs without the user's approval.
- Skill name `explainer`. Invocation: **user-invoked** (`disable-model-invocation: true`) with `argument-hint`. Reason: "explain X" is an everyday chat request, and a model-invoked description would risk firing a long page build on it; the user calls the skill by name.

## Review Focus

1. **A topic whose name is ambiguous** ("CPace", "Task") → intake asks one question before research rather than researching the wrong thing. Pinned in Task 2's SKILL.md intake wording and checked in Task 5's review.
2. **An output directory that already exists** → treated as a revision, never overwritten; "start over" moves the old directory aside. Pinned in Task 2.
3. **No network when the page is opened** → page stays readable: body text in system fonts, math as raw TeX, widgets still work. Pinned by Task 1 Step 4 (offline check).
4. **Keyboard-only and reduced-motion readers** → popovers open and close by keyboard (Enter/Escape), widgets have a reset, animations honor `prefers-reduced-motion`. Pinned by Task 1 Step 4.
5. **A user-named source that cannot be read** → reported in `plan.md`, not silently dropped. Pinned in Task 2 intake and Task 4 research brief.

---

### Task 1: HTML starter shell

**Files:**
- Create: `explainer/assets/template.html`

**Interfaces:**
- Produces, for Tasks 3 and 5 to reference by these exact names:
  - Theme CSS custom properties on `:root`: `--bg`, `--surface`, `--ink`, `--ink-muted`, `--accent`, `--accent-2`, `--rule`, `--font-display`, `--font-body`, `--font-mono`, `--measure`.
  - Glossary term markup: `<span class="term" data-term="bloom-filter">Bloom filter</span>`; glossary data: `<script type="application/json" id="glossary">{"bloom-filter": {"title": "Bloom filter", "body": "…"}}</script>`.
  - Math-explanation markup: `<span class="math-explain" data-explain="fp-rate">…TeX…</span>`, explanations in `<script type="application/json" id="math-explanations">`.
  - Inline math `\( … \)`, display math `\[ … \]` (KaTeX auto-render delimiters).
  - Widget container: `<figure class="widget" id="w-…">` containing `<header class="widget-head">` (label + title), `<div class="widget-controls">`, `<div class="widget-stage">`, `<figcaption class="widget-caption">`; reset button `<button data-reset>`.
  - JS helpers on `window.Explainer`: `seededRandom(seed: number) → () => number` (mulberry32), `prefersReducedMotion() → boolean`, `registerWidget(id: string, {init(root), reset(root)})`.
  - Sections: `<section class="chapter" id="…">` with `<h2>`; hero `<header class="hero">`; footer `<footer class="sources">`.
  - Placeholder comments `<!-- EXPLAINER: … -->` mark every spot the agent replaces.

- [ ] **Step 1: Write the shell.** One file containing: the theme variables above with a neutral default identity; hero, two sample chapters, one sample widget (a seeded coin-flip counter demonstrating `registerWidget`, reset, and reduced motion), sources footer; glossary and math-explanation popovers (hover, click, focus; Enter/Space opens, Escape closes, one open at a time, positioned within the viewport); KaTeX 0.16.x CSS/JS/auto-render from jsDelivr with `integrity` and `crossorigin`, loaded `defer`; when KaTeX fails to load, TeX stays visible in a mono style. Font stacks fall back to system fonts.

- [ ] **Step 2: Load the shell in the browser tool** (file URL, or `python3 -m http.server` from `explainer/assets/` if file URLs are blocked).
Expected: console has no errors; inline and display math render; sample widget runs and resets.

- [ ] **Step 3: Exercise interactions.** Click a term → popover shows its glossary body; press Escape → closes; Tab to a term and press Enter → opens. Click the math-explain element → explanation shows. Resize to 390 px width → no horizontal scroll, popover stays on screen.
Expected: all pass.

- [ ] **Step 4: Degraded modes.** Emulate `prefers-reduced-motion: reduce` (or set the media query override via the browser tool's JS) → sample widget does not animate. Block the KaTeX CDN (load with the script URLs pointed at an invalid host in a scratch copy) → page readable, TeX shown raw, no uncaught errors from page code.
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add explainer/assets/template.html
git commit -m "feat(explainer): add HTML starter shell"
```

### Task 2: SKILL.md and agent metadata

**Files:**
- Create: `explainer/SKILL.md`
- Create: `explainer/agents/openai.yaml`

**Interfaces:**
- Consumes: Task 1 names (refers to `assets/template.html` only by path).
- Produces: pointers to these exact reference paths, which Tasks 3–4 create: `references/narrative.md`, `references/disagreement.md`, `references/widgets.md`, `references/design.md`, `references/verification.md`, `references/research-brief.md`, `references/fact-check-brief.md`, `references/fairness-brief.md`.

- [ ] **Step 1: Write the frontmatter.**

```yaml
---
name: explainer
description: Build a verified, interactive, standalone HTML explainer page that teaches how something works or maps a disagreement, from research through fact-check.
disable-model-invocation: true
argument-hint: "<topic> [for: <reader>] [sources: <urls, files, works>] [just build it]"
---
```

- [ ] **Step 2: Write the body.** A one-paragraph purpose stating the leading words (*mechanism page*, *disagreement page*, *tension chain*, *mental shift*, *crux*, *honesty label*), then the five stages from the spec (Intake, Research, Plan checkpoint, Build, Verify) plus "Revising an existing page", each ending in a **Complete when:** line copied in substance from the spec. Each stage points to the reference it needs, at that stage only: Research → `research-brief.md`; Plan → `narrative.md` (mechanism) or `disagreement.md` (disagreement), `widgets.md`; Build → `design.md`, `widgets.md`, `assets/template.html`; Verify → `verification.md`, `fact-check-brief.md`, `fairness-brief.md`. Intake carries: page-kind inference, reader default, named-source modes (anchor-and-supplement default, "only these"), codebase mode, checkpoint skip phrases, the ambiguous-topic question, and the existing-directory rule. Keep it under ~120 lines; detail belongs in references.

- [ ] **Step 3: Write `agents/openai.yaml`** following `standardize-github-ci/agents/openai.yaml`: `display_name: "Explainer"`, a one-line `short_description`, and a `default_prompt` beginning `Use $explainer to`.

- [ ] **Step 4: Verify structure.**
Run: `cd explainer && python3 - <<'EOF'
import re,pathlib
s=pathlib.Path('SKILL.md').read_text()
assert s.startswith('---\nname: explainer\n')
refs=set(re.findall(r'\((references/[\w-]+\.md|assets/template\.html)\)',s))
print(sorted(refs))
EOF`
Expected: prints all eight reference paths plus `assets/template.html` (Task 3–4 files will not exist yet; Task 5 checks they resolve).

- [ ] **Step 5: Commit**

```bash
git add explainer/SKILL.md explainer/agents/openai.yaml
git commit -m "feat(explainer): add skill workflow"
```

### Task 3: Craft references

**Files:**
- Create: `explainer/references/narrative.md`
- Create: `explainer/references/disagreement.md`
- Create: `explainer/references/widgets.md`
- Create: `explainer/references/design.md`

**Interfaces:**
- Consumes: Task 1 names (widget container, theme variables, `Explainer` helpers) for `widgets.md` and `design.md`.
- Produces: the leading words defined in Task 2, each defined in exactly one of these files.

- [ ] **Step 1: `narrative.md`.** Content per the spec's "references/narrative.md" section and "What made the reference page work" table, written as guidance, not as a description of the RaptorQ page: finding the tension chain, the mental shift, the bridge, the worked example, voice, honesty labels, the optional closing triad, and the prose tics to replace (phrased positively: what to write instead). Include the plan.md template for mechanism pages.

- [ ] **Step 2: `disagreement.md`.** Content per the spec's "Page kinds" and "references/disagreement.md" sections: shared ground, crux classification, strongest forms from each position's own primary sources, arguments and replies, the whole space of positions, what would move someone, errors reported with attribution and no verdict, settled-question rule, symmetry checklist, page shape. Include the plan.md additions for disagreement pages.

- [ ] **Step 3: `widgets.md`.** The catalog from the spec (simulation, manipulable structure, step-through sequence, calculator/model, architecture map, timeline and map scrubber, causal web, comparison table, before/after toggle, crux map, two readings, position spectrum), each with when-to-use, what the reader manipulates, and an example; the shared rules (one idea per widget, models the real mechanism or labels the simplification, reset, keyboard, reduced motion, caption saying what to try, seeded randomness); and how to build inside Task 1's container convention.

- [ ] **Step 4: `design.md`.** Choosing a topic-fitting identity, the shared standards from the spec, how to set Task 1's theme variables, accessibility (contrast, focus states, phone width), and public-domain data sources with attribution.

- [ ] **Step 5: Verify single source of truth.**
Run: `grep -c "tension chain" explainer/references/*.md explainer/SKILL.md` and read the hits.
Expected: the term is defined in `narrative.md` only; other files use it without redefining. Repeat for `crux`, `honesty label`, `mental shift`.

- [ ] **Step 6: Commit**

```bash
git add explainer/references/narrative.md explainer/references/disagreement.md explainer/references/widgets.md explainer/references/design.md
git commit -m "feat(explainer): add narrative, disagreement, widget, and design references"
```

### Task 4: Research, verification, and reviewer briefs

**Files:**
- Create: `explainer/references/research-brief.md`
- Create: `explainer/references/verification.md`
- Create: `explainer/references/fact-check-brief.md`
- Create: `explainer/references/fairness-brief.md`

**Interfaces:**
- Consumes: output layout (`sources.md`, `verify/`) from Global Constraints.
- Produces: the `sources.md` format both research and fact-check rely on: subtopic headings; each claim as a bullet ending in a bracketed citation `[S3]`; a `## Sources` list `S1…Sn` with URL or path and access status (`read`, `unreachable`, `paywalled`, `not available`) and a `named by user` marker; a `## Disagreements` section; a `## Figures, dates, quotations` section listing each with its source ID.

- [ ] **Step 1: `research-brief.md`.** A self-contained brief the main agent fills in (topic, page kind, reader, focus, named sources and mode, source mode, output path) and hands to the research subagent: source quality order, web and codebase modes, named-source handling, the `sources.md` format above, splitting large topics, and a completion criterion (every claim cited; every named source has an access status; contested areas listed).

- [ ] **Step 2: `fact-check-brief.md`.** A self-contained brief: inputs (page text, `sources.md`; not the plan), web access and repo access in codebase mode, the verdict set (supported, unsupported, contradicted, contested-presented-as-settled), reopening original sources for every number, date, and quotation, an independent source for contested claims, and the output format (one row per claim: claim, verdict, source, note).

- [ ] **Step 3: `fairness-brief.md`.** A self-contained brief, one dispatch per position: read as a knowledgeable, sympathetic adherent with that position's primary sources; report misstatements, weakened or omitted arguments and replies, and tilts in wording, ordering, space, or last word; output as findings with page location and suggested fix.

- [ ] **Step 4: `verification.md`.** The stage-5 procedure: computation (scripts in `verify/`, every computable figure and widget output, a `verify/README.md` listing what each script checks and its result), browser (the browser tool, else an installed headless browser, else report unchecked; console clean, every control operated, desktop and 390 px widths, reduced motion), fact-check and fairness dispatch and how to act on results, per-domain guidance (technical, economic, historical, codebase), and the report-to-user format.

- [ ] **Step 5: Verify links resolve.**
Run: `cd explainer && python3 - <<'EOF'
import re,pathlib
for f in [pathlib.Path('SKILL.md'),*pathlib.Path('references').glob('*.md')]:
    for l in re.findall(r'\]\(([^)#]+)\)',f.read_text()):
        if l.startswith('http'): continue
        p=(f.parent/l).resolve()
        print('OK ' if p.exists() else 'MISSING ',f,l)
EOF`
Expected: every line starts with `OK`.

- [ ] **Step 6: Commit**

```bash
git add explainer/references/research-brief.md explainer/references/verification.md explainer/references/fact-check-brief.md explainer/references/fairness-brief.md
git commit -m "feat(explainer): add research, verification, and reviewer briefs"
```

### Task 5: Smoke test on Bloom filters and fix the skill

**Files:**
- Output (outside the repo): `~/explainers/bloom-filters/{index.html,plan.md,sources.md,verify/}`
- Modify: any `explainer/` file the run shows to be unclear, missing, or wrong.

- [ ] **Step 1: Run the skill as written** on "Bloom filters" with the default reader, web mode, checkpoint skipped ("just build it", since the run cannot pause for the user), following `SKILL.md` literally and dispatching the research and fact-check subagents from their briefs. Keep a friction log in the scratchpad: every place the instructions were ambiguous, silent, or wrong.

- [ ] **Step 2: Check the page against the spec.**
Expected: `plan.md` names the tension chain, mental shift, worked example, and 3+ widgets; the page has a glossary and math explanations; at least one widget is a simulation whose output a `verify/` script checks against the closed form \(p \approx (1-e^{-kn/m})^k\); the browser check is clean at both widths; the fact-check report has no unresolved unsupported or contradicted claims.

- [ ] **Step 3: Fix the skill** for every friction-log entry (edit the skill, not just the page), then re-run only the stages the fixes affect.

- [ ] **Step 4: Fresh-eyes review.** Dispatch a fresh subagent with the `writing-for-agents` skill to review `explainer/` against the spec (not the conversation): coverage of each spec section, completion criteria, single source of truth, positive phrasing, harness neutrality. Fix substantiated findings.

- [ ] **Step 5: Commit**

```bash
git add explainer/
git commit -m "fix(explainer): apply smoke-test and review fixes"
```

### Task 6: Pull request

- [ ] **Step 1:** Verify worktree path, branch, HEAD, and a clean tree. Push the branch and open a PR using the `pr` skill's body conventions. The body states what the smoke test exercised (mechanism kind, web mode) and what it did not (disagreement pages, codebase mode, named sources), and links the smoke-test page's location on the author's machine as a local path only.
