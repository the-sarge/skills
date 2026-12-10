---
name: explainer
description: Build a verified, interactive, standalone HTML explainer page that teaches how something works or maps a disagreement, from research through fact-check.
disable-model-invocation: true
argument-hint: "<topic> [for: <reader>] [sources: <urls, files, works>] [just build it]"
---

# Explainer

Turn a topic into one standalone HTML page that teaches it the way the best interactive essays do: a story the reader is pulled through, one concrete example followed end to end, widgets that let the reader operate the idea, and every fact checked. The page is either a **mechanism page** (how something works, or why something happened) or a **disagreement page** (where and why positions part ways, written for clarity rather than persuasion). The work runs in five stages; each ends on a **Complete when** line, and the next stage starts only when that line is true.

Output goes to `<output-root>/<topic-slug>/`, where the output root is a path the user gives or else `~/explainers/`:

```text
index.html   the page
plan.md      the plan the page was built from
sources.md   research findings with citations
verify/      computation scripts, their output, and verify/README.md
```

## 1. Intake

Read the request into these fields, stating any default you apply:

- **Topic**, and its **slug** (lowercase words joined by hyphens).
- **Page kind.** A disagreement page when the disagreement is the subject: "X vs Y", "the debate over", "why do people disagree about", differing perspectives. Otherwise a mechanism page; a mechanism page with a contested corner stays a mechanism page and uses honesty labels there.
- **Reader.** Default: a smart, curious adult new to this topic but not to thinking; for technical topics, an experienced software engineer. A `for:` phrase names someone else.
- **Focus**, if the user named one ("skip the basics, focus on how BBR probes for bandwidth").
- **Source mode.** Web by default. Codebase when the topic is the user's own project ("explain my GridCast app"): find the repository (current directory, a path the user gives, or ask), and treat its code, docs, and history as the primary sources. A topic can use both.
- **Named sources**: URLs, local files, repositories, or works by title and author. They are anchors: research reads them first and builds on them, then supplements for gaps, competing views, and verification. When the user says "only these" or "stick to these", research adds nothing else and the page states that it draws on the named sources.
- **Pages.** One by default. When the user asks for more than one page on the topic ("one of each", a mechanism page and a disagreement page), the pages are **siblings**: follow [references/sibling-pages.md](references/sibling-pages.md) at every stage.
- **Checkpoint.** On by default. "Just build it", "no plan", or similar turns it off.

Last, list `<output-root>`. If a directory holds a page on this topic (archives, `<slug>.<YYYY-MM-DD>`, never count), of the requested kind when the request names one (the same slug, or the same subject under another name: "BBRv3" and "BBR congestion control"), the request is a revision: go to [Revising an existing page](#revising-an-existing-page). Otherwise create `<slug>/`, choosing an unused slug when that directory is taken (add the page kind, `<slug>-disagreement`, then `-2`, `-3`… if needed). For siblings, decide per page: a requested page that exists is revised and a missing one created, all as one sibling set, within the limits in [references/sibling-pages.md](references/sibling-pages.md#revising).

When the topic name could mean materially different things ("Task" the runner versus task queues, "CPace" the PAKE versus anything else), ask one question before research.

**Complete when:** topic, slug, page kind, reader, source mode, named sources (with mode), pages, and checkpoint choice are all known, `<output-root>` has been checked for an existing page on the topic, and each new output directory is created.

## 2. Research

Fill in [references/research-brief.md](references/research-brief.md) and dispatch a research subagent with a fresh context to write `sources.md`. Large topics can be split across several subagents by subtopic, each appending to its own section.

When it returns, read `sources.md` and draw out the material for the plan: for a mechanism page, the mechanism, candidate tension chains and mental shifts, a worked example, and what the reader likely already knows; for a disagreement page, the positions, shared ground, and cruxes.

**Complete when:** `sources.md` exists in the format the brief defines, every claim in it carries a citation, every named source has an access status, and contested areas are listed.

## 3. Plan checkpoint

Write `plan.md` using the plan template in [references/narrative.md](references/narrative.md) (mechanism page) or [references/disagreement.md](references/disagreement.md) (disagreement page), choosing widgets from [references/widgets.md](references/widgets.md). The plan states the sources the page rests on, marks which the user named, and flags any named source that could not be read or that conflicts with other reputable sources.

With the checkpoint on, show the plan to the user and stop until they approve or redirect; revise and show again if they redirect. With it off, continue.

**Complete when:** `plan.md` holds the final plan, and the user approved it or the checkpoint is off.

## 4. Build

Copy [assets/template.html](assets/template.html) to `index.html`, then replace every `EXPLAINER:` placeholder. Set the visual identity per [references/design.md](references/design.md); write the prose per the narrative or disagreement reference; build each planned widget inside the template's widget container per [references/widgets.md](references/widgets.md). Every term a reader might not know gets a glossary entry, and every formula that carries the argument gets a math explanation.

**Complete when:** every planned section and widget exists, no `EXPLAINER:` placeholder remains, and every `data-term` and `data-explain` on the page has a matching entry.

## 5. Verify

Run the checks in [references/verification.md](references/verification.md): computation, browser, and an independent fact-check (brief: [references/fact-check-brief.md](references/fact-check-brief.md)). Disagreement pages also get a fairness review for each position (brief: [references/fairness-brief.md](references/fairness-brief.md)). Last, the passages changed after the whole-page fact-check go through one scoped fact-check. Fix what the checks find in the page, then rerun the checks the fix touches, as `verification.md` directs.

**Complete when:** every check passes or, for the browser check only, is reported unavailable as `verification.md` describes; then open the page in the user's default browser and report to the user, both as `verification.md` specifies.

## Revising an existing page

Read `plan.md` and `sources.md` first. When `plan.md` names sibling pages, revise them as a set per [references/sibling-pages.md](references/sibling-pages.md#revising). Research only what is new, appending to `sources.md` in its existing format; give the research subagent the next unused source ID so numbering continues. Update `plan.md`; when the revision changes the tension chain or cruxes, or adds widgets, show the plan change to the user (unless the checkpoint is off). Edit `index.html`, then run all of stage 5, with the fact-check covering the whole page. When the user asks to start over, rename the old directory to `<topic-slug>.<YYYY-MM-DD>` (adding `-2`, `-3`… if that name is taken) and begin at stage 1, rebuilding at the same slug.

**Complete when:** the page reflects the request and stage 5's completion line holds.
