# Explainer skill design

Date: 2026-12-09
Status: draft for approval

## Intent

Josh read Jeffrey Emanuel's RaptorQ explainer (https://jeffreyemanuel.com/writing/raptorq) and found it unusually engaging and effective at teaching. He wants an agent skill that produces explainer pages of that quality on any topic he names, so he can learn things in depth. Later he may use the same pages to explain his own products to users, customers, or investors. There is no fixed end goal yet; the skill should make "a page like that, about this" cheap to ask for.

The topics he named span three technical shapes and two non-technical ones:

- algorithms and data structures: Merkle trees, Bloom filters
- protocols and dynamics: BBRv3 congestion control, ICE/STUN NAT traversal, CPace/PAKE, bulk-data-transfer protocols
- systems and his own work: CI/CD and how Task fits in, "explain my GridCast app"
- economics and finance: bond yields versus prices, how Fed rates affect markets
- history: what drove the Protestant Reformation, the arc of the Civil War

The skill must be generic enough to teach any of these. What it reproduces is the RaptorQ page's pedagogy, not its look or its domain.

Josh also wants a second kind of page: one that explains a **disagreement** rather than a mechanism (his example: Calvinism versus Arminianism). His principle is that clarity matters more than agreement. A disagreement page succeeds when a reader understands exactly where and why the positions part ways and could state each one well enough that its adherents would accept the description, not when the reader is persuaded of anything.

## Page kinds

**Mechanism pages** explain how something works or why something happened (Bloom filters, BBRv3, bond prices, the Reformation). Most of this document describes them.

**Disagreement pages** explain a debate, controversy, or set of differing perspectives (Calvinism versus Arminianism, and similarly any "X vs Y", "the debate over", or "why do people disagree about" request). The goal is clarity, not persuasion. Their pedagogy differs from mechanism pages:

- **Map the disagreement before arguing it.** Start with what the positions share, then locate the cruxes: the specific points where they diverge. Classify each crux as factual, definitional, interpretive (for example, how to read a text), or about values and priorities, because each kind is resolved, or not, in a different way. For Calvinism versus Arminianism the shared ground includes salvation by grace through faith; the cruxes include whether election is conditional, whether grace can be resisted, the nature of human freedom (compatibilist or libertarian), and how to read texts such as Romans 9 and 1 Timothy 2:4.
- **Each position in its strongest form.** State every position as its best advocates would, drawn from its own primary sources (for this example, the Remonstrance of 1610, the Canons of Dort, Arminius's Declaration of Sentiments, Wesley), well enough that an adherent would sign off on the description.
- **Arguments and replies.** Give each position's strongest arguments together with the other side's best responses, and each position's hardest problems as its own adherents acknowledge them.
- **The whole space, not a forced binary.** Include positions between or beyond the named poles where they matter (here: Molinism, the Lutheran view), and the history of how the positions formed.
- **What would move someone.** For each crux, what evidence or argument would change a thoughtful adherent's mind, or why the crux may not be resolvable by evidence at all.
- **No verdict.** The page does not declare a winner, overall or per crux. It does report factual errors and logical flaws, attributed to those who raise them, because clarity requires that; and it says plainly when a supposed debate is over a question that evidence has settled, rather than presenting false balance.
- **Structural symmetry.** Comparable space and care for each position, neutral vocabulary (noting where a position's common name was coined by its opponents), alternating order, and no position getting the last word by default.

The skill infers the kind from the request and states it in the plan, where the user can correct it. A mechanism page with one contested area stays a mechanism page and uses honesty labels; a disagreement page is for when the disagreement is the subject.

## What made the reference page work

The analysis behind this design, so the builder can encode it rather than rediscover it:

- **A tension chain.** Each section introduces a problem, a fix, and the new problem the fix creates (Reed-Solomon is optimal but fixed-rate and slow → random linear codes are rateless but cubic → sparse codes are fast but pay the coupon-collector tax → LT codes stall in the tail → a precode cleans up the tail). The page builds to a section titled "The One Clever Idea."
- **One mental shift, made concrete.** "Packets are equations," shown with a four-byte file (A=5, B=3, C=7, D=2) before any generality.
- **A bridge from what the reader knows.** PAR2 and RAID 5 before Reed-Solomon, TCP before fountain codes.
- **Widgets that model the mechanism.** Five interactives, each teaching one idea: matrix rank growing as packets arrive, a degree-distribution simulation that actually runs a peeling decoder, precode repair, a step-through toy decode, the peeling cascade. Each carries a caption naming its simplification.
- **Two layers of inline help.** About 30 dotted-underline glossary terms with popover definitions, and an "explain this math" popover beside formulas.
- **Precision with honesty labels.** Exact normative numbers from the RFC, alongside "a mental model (not exact RFC layout)."
- **A closing triad.** A history timeline, a cousin concept (Shamir secret sharing), and a comparison table against alternatives.
- **A distinct visual identity.** Dark theme, display/serif/mono type pairing, animated hero, consistent widget chrome.

Each of these generalizes:

| Reference technique | General form | Finance example | History example |
| --- | --- | --- | --- |
| Problem → fix → new problem | A tension chain that pulls the reader forward | "Why would anyone sell a bond at a loss?" | "The Church survived reformers for centuries. Why not Luther?" |
| Packets are equations | The one mental shift the rest hangs on | A bond is a fixed payment stream; its price is that stream's value at today's rates | Long-building pressures plus a press that let one spark reach all of them at once |
| Four-byte example | A tiny concrete case followed end to end | One $1,000 bond at 5% when rates move to 6% | One town in 1521 |
| Simulations | A manipulable model of the mechanism | Rate slider moving price; toggling Fed transmission channels | Timeline and map scrubber; causal web of forces |
| "Illustrative, not RFC layout" | Honesty labels | "Ignores convexity" | "Historians disagree here; here's the split" |
| Glossary and math popovers | The same, in any domain | Duration, yield curve | Indulgences, Diet of Worms |
| Running the math | Domain-appropriate verification | Compute every figure | Cross-check every date, figure, and quotation across independent sources |

## Goals

- Produce one standalone HTML file per topic that teaches the topic's core mechanism through narrative, a concrete worked example, and interactive widgets, or, for a disagreement, maps it clearly enough that each side would recognize its own view.
- Work across technical, economic, historical, and "my own product" topics.
- Get the facts right: every number, date, and quotation on the page is checked against sources or computed, and contested claims are labeled as contested.
- Calibrate depth to the reader. Default reader: a smart, curious adult new to the topic; for technical topics, an experienced software engineer. The user can name a different reader ("for a non-technical investor").
- Let the user steer once, cheaply, before the expensive build.

## Non-goals

- Hosting, publishing, or sharing pipelines. The output is a local file; publishing it is a separate, later decision.
- Multi-session courses or curricula (the installed `teach` skill covers stateful learning).
- Slide decks, videos, or PDFs.
- A reusable widget component library. Widgets are designed per topic.
- Reproducing the reference page's branding, layout, or text.

## Anti-goals

These make the skill a failure even if a page renders:

- A beautiful page that is wrong, or that states a contested interpretation as settled.
- A wall of text with decorative widgets: animations that move but do not model anything the reader can change or test.
- Generic AI-sounding prose (throat-clearing intros, "delve", "in today's fast-paced world", summaries of what was just said).
- Fabricated personal experience in the voice ("when I first deployed BBR…").
- Investment, legal, or medical advice dressed as explanation. Finance pages explain mechanisms; they do not recommend actions.
- On a disagreement page: a strawman of any position, a verdict, or a thumb on the scale through word choice, ordering, space, or which side answers last.
- Reproducing copyrighted text or images from sources.

## Approaches considered

1. **One skill with a template and reference files (chosen).** `SKILL.md` carries the workflow; reference files hold narrative craft, a widget catalog, design guidance, and domain verification rules, loaded only at the stage that needs them; an HTML starter shell supplies shared mechanics. Fresh-context subagents do primary research and an independent fact-check; the main agent writes prose and widgets so they share one voice and identity. Trade-off: quality rests on one agent's frontend craft; browser verification catches broken widgets, not mediocre ones.
2. **Multi-agent pipeline.** Separate researcher, story architect, parallel per-widget builders, fact-checker, assembler. Rejected: widgets built apart from the prose drift in voice and look, cost multiplies per page, and handoffs lose the continuity that makes each reference widget pay off the section before it.
3. **Build toolchain with a component library.** Vite/React project compiling MDX plus reusable widgets to one file. Rejected: adds a frontend project to maintain and pushes topics toward existing widgets, when the best widgets are designed for the topic.

The user chose approach 1.

## Decided

Decided by the user in conversation:

- Purpose: personal learning first; possible later use explaining his products.
- Output: standalone HTML files.
- Scope: any topic, technical or not.
- Approach 1 above.
- A single plan checkpoint by default (below), with a way to skip it.
- The user can name sources for the agent to use, rather than relying only on what research finds.
- A second page kind for disagreements, aiming at clarity rather than persuasion.
- Done means the skill files plus a Bloom filters smoke test, with fixes from that run.
- A topic-fitting visual identity per page rather than one house style, sharing typography quality and widget conventions.

## Workflow

The skill runs five stages. Each has a completion condition the agent checks before moving on.

### 1. Intake

Parse the request into: topic, page kind (mechanism or disagreement), reader (default above), any focus the user named ("skip the basics, focus on counting Bloom filters"), source mode, and whether to skip the checkpoint. Phrases like "just build it" or "no plan" skip it.

Source mode is **web** by default and **codebase** when the topic is the user's own project ("explain my GridCast app"). In codebase mode the agent locates the repository (current directory, a path the user gives, or one it asks for) and treats code, docs, and commit history as the primary sources. A topic can be both (for example, "how Task fits into CI/CD" uses web sources for CI/CD and the user's repos for how they use Task).

The user may also name **sources** to use: URLs, local files (PDFs, notes, design docs), repositories, or works by title and author. These are anchors, not suggestions. By default the research reads every named source first and builds on them, then supplements only for gaps, competing views, and verification. When the user says to use only their sources ("stick to these"), research does not add others, and the page says it is drawn from the named sources. In either mode:

- A named source that cannot be read (paywalled, unreachable, a book the agent has no access to) is reported to the user at the plan checkpoint, not silently dropped.
- Named sources still go through the fact-check. Where a named source conflicts with other reputable sources, the page presents the disagreement rather than siding with the named source by default, and `plan.md` flags it so the user can decide.

Complete when topic, page kind, reader, source mode, named sources, and checkpoint choice are known. Ask the user only when the topic itself is ambiguous enough that research would go in the wrong direction.

### 2. Research

Dispatch a research subagent with a fresh context. It reads primary and high-trust sources (specifications, RFCs, papers, official documentation, central-bank publications, scholarly histories; the repository itself in codebase mode) and writes `sources.md` in the output directory: findings grouped by subtopic, each claim with its citation, explicit notes on where sources disagree or where scholarly debate exists, and the specific numbers, dates, and quotations the page might use with their sources. Large topics may use several subagents split by subtopic.

The main agent then reads `sources.md` and identifies the material for the plan: the mechanism, the tension chain, candidate mental shifts, the worked example, and what the reader likely already knows.

Complete when `sources.md` exists, every factual claim in it carries a citation, and contested areas are marked.

### 3. Plan checkpoint

Write `plan.md` in the output directory and show it to the user. It is one page and contains:

- the page kind
- the reader and what the page assumes they already know
- for a mechanism page, the one mental shift, in a sentence
- for a disagreement page, the positions covered (with the primary sources each is drawn from), the shared ground, and the cruxes with their kind (factual, definitional, interpretive, values)
- the tension chain as a section list, one line per section
- the worked example
- the widgets: for each, what the reader manipulates, what it reveals, which section it serves, and its widget pattern
- the visual identity in a sentence or two
- contested areas and how the page will present them
- the sources the page rests on, marking which the user named, any named source that could not be read, and any conflict between a named source and others

The user approves or redirects; the agent revises and proceeds. With the checkpoint skipped, the agent writes `plan.md` anyway and proceeds directly.

Complete when the user has approved (or the checkpoint was skipped) and `plan.md` reflects the final plan.

### 4. Build

The main agent builds `index.html` from the starter shell: prose, glossary, math, and widgets, following the narrative, widget, and design references. There is no fixed section or widget count; typical pages have 8–15 sections and 3–6 widgets, and each widget must earn its place by letting the reader change something and see the mechanism respond.

Complete when every planned section and widget exists and every glossary term used on the page has an entry.

### 5. Verify

Three checks, all required:

- **Computation.** Every number the page states or a widget produces that can be computed is computed by a script, kept in `verify/` in the output directory. Widget logic is exercised the same way where feasible (for example, run the Bloom filter simulation's false-positive rate against the closed-form formula).
- **Browser.** Open the page with whatever browser tool the harness provides. Confirm no console errors, operate every widget control, and look at the page at desktop and phone widths. Fix and recheck until clean. If the harness has no browser tool, use a headless browser already installed on the host (for example, Playwright) from a script in `verify/`. If neither exists, finish the other checks and report the page plainly as not browser-checked; do not install browser tooling without the user's approval.
- **Independent fact-check.** Dispatch a fresh subagent that receives the page text and `sources.md`, but not the plan or the conversation, and has web access (and repository access in codebase mode). It lists every factual claim with a verdict: supported (with source), unsupported, contradicted, or contested-but-presented-as-settled. It checks the page against `sources.md` for every claim, and for every number, date, and quotation it reopens the cited original source rather than trusting `sources.md`, so research errors cannot pass through unchecked. For claims marked contested, it looks for at least one source independent of those cited. The main agent fixes or removes everything not supported, then reruns the computation check if numbers changed.

Disagreement pages get a fourth check:

- **Fairness.** For each position, dispatch a fresh subagent briefed to read the page as a knowledgeable, sympathetic adherent of that position, with that position's primary sources. It reports where the page misstates, weakens, or omits the position's best arguments or replies, and where wording, ordering, or space tilts against it. The main agent fixes what is substantiated, and when two fairness reviewers pull in opposite directions, it resolves the conflict toward symmetry and notes the conflict in its report to the user.

Complete when all required checks pass, or the browser check is reported as unavailable as described above. Report to the user the file path, a two-line summary of the page, and anything the fact-check could not settle.

### Revising an existing page

When the topic directory already exists, the request is a revision ("add a section on counting Bloom filters", "this widget is confusing"). The agent reads `plan.md` and `sources.md`, researches only new subtopics (appending to `sources.md`), updates `plan.md`, and shows the user the plan change only if the revision changes the story spine or adds widgets. It then edits `index.html` and reruns all of stage 5, with the fact-check covering the whole page. A request to start over moves the old directory aside rather than deleting it.

## Output

Each topic gets its own directory:

```text
<output-root>/<topic-slug>/
  index.html     # the explainer
  plan.md        # the approved plan
  sources.md     # research findings with citations
  verify/        # computation scripts and their output
```

Output root: a path the user gives; otherwise `~/explainers/`. (Builder's call, marked below.)

`index.html` is one file the user can open directly. All page code, styles, and widget logic are inline. Math is rendered with KaTeX, at build time when the agent can run it, otherwise client-side. External requests are limited to pinned-version, integrity-checked CDN assets for KaTeX and web fonts; the page must remain readable (system fonts, raw TeX) if those fail to load. Any geographic or other data a widget needs is inlined, from public-domain sources (for example, Natural Earth for maps), with attribution in the page footer.

## Skill files

The skill lives in this repository as `explainer/`:

```text
explainer/
  SKILL.md                    # frontmatter + the five-stage workflow
  references/
    narrative.md              # tension chain, mental shift, worked example, voice, honesty labels, closing triad
    disagreement.md           # disagreement pages: cruxes, strongest forms, symmetry, no verdict
    widgets.md                # widget catalog by mechanism type, with design rules
    design.md                 # visual identity, typography, layout, accessibility
    verification.md           # computation, browser, and fact-check procedures by domain
    research-brief.md         # the research subagent's brief, web and codebase modes
    fact-check-brief.md       # the fact-check subagent's brief
    fairness-brief.md         # the per-position fairness reviewer's brief
  assets/
    template.html             # starter shell
  agents/
    openai.yaml               # display metadata, matching other skills in this repo
```

`SKILL.md` stays short: the workflow, completion conditions, and pointers to each reference at the stage that needs it.

### references/narrative.md

How to find and write the story. Covers: finding the tension chain (what problem does each idea solve, and what does it break); finding the one mental shift (the reframing after which the rest is "of course"); bridging from the reader's existing knowledge; the tiny worked example; voice (direct, conversational, allowed to say what is surprising or elegant, never claiming personal experience it does not have); honesty labels for simplifications and for contested interpretations; the optional closing triad (how we got here, a cousin concept, a comparison with alternatives) used when it serves the topic; a list of AI-prose tics to avoid.

### references/disagreement.md

Loaded only for disagreement pages. Expands the pedagogy under Page kinds into working guidance: how to find shared ground and cruxes and classify them, how to source each position from its own primary texts, how to write each position so an adherent would sign off, how to handle positions beyond the named poles, how to report errors without delivering a verdict, how to recognize and say when a "debate" is over a settled question, and a symmetry checklist (space, ordering, vocabulary, last word). It also describes the disagreement page's shape, which replaces the tension chain: shared ground → the map of cruxes → each crux in turn with every position's case and replies → what would move someone → how the positions formed.

### references/widgets.md

A catalog keyed by the kind of mechanism being taught, each entry with when to use it, what the reader manipulates, and a topic example:

- **Simulation**: parameters in, behavior over time out (BBR probing cycle, Bloom filter fill rate).
- **Manipulable structure**: edit the data structure and watch invariants respond (tamper with a Merkle leaf).
- **Step-through sequence**: next/back through a protocol exchange or algorithm trace (ICE candidate gathering, CPace message flow, a toy decode).
- **Calculator / model**: sliders over a closed-form relationship (bond price versus yield).
- **Architecture map**: clickable boxes and flows (GridCast components, a CI pipeline with Task targets).
- **Timeline and map scrubber**: time slider driving events and territory (Civil War).
- **Causal web**: factors and their links, with weightings and the historians or schools who argue each (Reformation, Fed transmission channels).
- **Comparison table** and **before/after toggle** for alternatives.
- **Crux map** (disagreement pages): choose a stance on each crux and see which positions hold that combination, showing how the positions follow from premises. It never scores or recommends.
- **Two readings** (disagreement pages): one text, data set, or event with a toggle between each position's interpretation, annotated (Romans 9 read each way).
- **Position spectrum** (disagreement pages): the positions laid out along the cruxes that separate them, each opening to its strongest statement.

Shared rules: each widget teaches one idea; it models the real mechanism (or labels where it simplifies); it has a reset; it works by keyboard; it respects reduced-motion preferences; it has a caption that says what to try; it is deterministic when replayed (seeded randomness).

### references/design.md

Choosing a visual identity that fits the topic (for example, a terminal-dark identity for protocols, a printed-book identity for history, a clean financial-report identity for markets), within shared standards: a display/body/mono type pairing, readable line length, a hero that states the promise of the page, consistent widget chrome, sufficient contrast, and layouts that work at phone width. It describes the starter shell's theme variables and how to set them.

### references/verification.md

The three checks from stage 5 in detail, with domain-specific guidance: technical (compute every figure, exercise algorithms in code, check against the specification's normative text), economic (compute every figure, state assumptions such as compounding conventions, distinguish mechanism from prediction), historical (cross-check dates and figures across independent sources, verify every quotation and its attribution, mark historiographical debate), codebase (every claim about the user's system cites a file or commit; behavior claims are checked by reading the code path, not the docs alone).

### assets/template.html

A starter shell, not a component library. It provides: theme CSS variables; the hero, section, and footer skeleton; the glossary popover mechanism (term markup plus a glossary data block, accessible by hover, click, and keyboard); the formula-explanation popover; KaTeX hookup with the fallback behavior described under Output; a widget container convention (title, caption, controls row, reset, reduced-motion handling, seeded random helper); and a sources/attribution footer. The agent replaces the theme and content and writes widgets inside the container convention.

## Constraints

- Follow this repository's skill conventions and the `writing-for-agents` guidance when writing the skill files: concise always-loaded `SKILL.md`, progressive disclosure into references, explicit completion criteria.
- Harness-neutral wording: refer to "a subagent," "a browser tool," and "a fresh context" rather than Claude-Code-specific tool names, so the skill also works in compatible harnesses.
- Markdown in the skill is soft-wrapped (one line per paragraph).
- No hard budgets on page length, widget count, or research time.

## Builder's calls

Settled by the designer, open to the user's correction:

- Skill name `explainer`.
- Default output root `~/explainers/`.
- Default reader as stated under Goals.
- Vanilla JavaScript, SVG, and Canvas for widgets; no framework.
- KaTeX as the math renderer, with the CDN and fallback rules under Output.
- The voice rule against fabricated personal experience (the reference page's first-person enthusiasm is kept as tone, not as invented anecdotes).
- The fact-checker reopens original sources for every number, date, and quotation, not just `sources.md`.
- The browser-check fallback order, and no tooling installs without approval.
- A lightweight revision path for existing pages, since the first pages will prompt "fix this" requests.
- Disagreement pages report factual errors and logical flaws (attributed) and say when a question is settled by evidence, while giving no verdict; this is how "clarity over agreement" is read when clarity and neutrality pull apart.
- A per-position fairness check on disagreement pages, run by subagents briefed as sympathetic adherents.
- Named sources default to "anchor and supplement", with "only these" on request; a named source that conflicts with others is presented as a disagreement and flagged in the plan, not followed by default.

Left to the builder:

- Exact wording and structure inside each reference file.
- The starter shell's markup and CSS details.
- How the research subagent splits large topics.
- The slug format.

## Done and success

**Done for this build** (decided by Josh): the skill files are written, the skill is run end to end on one smoke-test topic, **Bloom filters**, and whatever that run exposes in the instructions is fixed before the pull request opens. The smoke-test page itself is a by-product, not a deliverable of the repository; it is written outside the repository.

The smoke test exercises only the mechanism kind in web mode. Disagreement pages, codebase mode, and named sources are written but not yet exercised; the pull request says so.

**Success** is Josh's judgment of real pages: one topic from each shape (for example, ICE/STUN, bond yields versus prices, the Protestant Reformation, GridCast) plus a disagreement page (Calvinism versus Arminianism), judged against the reference page for engagement, correctness, whether the widgets teach, and, for disagreement pages, whether an adherent of each position would recognize their view. His reactions drive a second round of revisions.
