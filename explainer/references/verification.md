# Verification

Read this at stage 5. A page is finished when it is correct, works, and, for a disagreement page, is fair. Run the checks in this order, since fixes from later checks can change what earlier checks covered.

## 1. Computation

Every number the page states or a widget produces that can be computed is computed by a script in `verify/`. This includes worked-example values, figures derived from a formula, table cells computed from other values, and widget outputs.

- Write the scripts in Python 3 with the standard library (or the language the topic's own code uses, in codebase mode). One script per subject, named for what it checks: `verify/worked_example.py`, `verify/widget_simulation.py`.
- For each widget, copy its pure logic (see [widgets.md](widgets.md)) into a script, run it with the widget's seed and default inputs, and compare its outputs with what the page shows. For simulations, also compare their long-run behavior with the closed form or published result when one exists, and print both.
- When a fix changes a widget's logic, reread every caption and passage that describes what the widget does, on every page that runs it, and correct those it no longer matches.
- Compare a seeded simulation with theory at the same parameters it ran with (for example, the expected zero fraction e^(−k/c) at the integer k used), with a tolerance justified by the sample size, rather than with a headline approximation that holds only at the ideal optimum.
- When two quoted figures imply a third (a total and a count imply a per-item size; a size implies a unit), compute it. If it disagrees with a third quoted figure, quote what the source actually measured, or drop the derived figure.
- Compute each figure with exactly the formula or method the page attributes it to; when a formula has an exact and an approximate form, check the one the page shows.
- Each script prints each value it checks, the expected value, the source of the expectation, and `OK` or `MISMATCH`.
- Write `verify/README.md`: one line per script saying what it checks and its result from the latest run.

**Done when:** every computable number on the page traces to a script line printing `OK`, and `verify/README.md` reflects the latest run.

## 2. Browser

Open the page with a browser tool. If the harness has none, use a headless browser already installed on the host (for example, Playwright) from a script in `verify/`. If neither is available, skip this check, finish the others, and report the page as **not browser-checked**; installing browser tooling needs the user's approval.

Open the page from its file. If the browser tool cannot open file URLs, or a file URL cannot load the KaTeX CDN while the host has network access, serve the output root with `python3 -m http.server --bind 127.0.0.1` and open the page under it. If math still does not load (the host has no network access, or its browser cannot reach the CDN), the math item passes when the offline fallback is readable; record that limitation in `verify/browser.md`. Then:

- The console shows no errors or warnings from the page's own code.
- All math renders (no raw `\(` remains in the page text once KaTeX has loaded).
- Every glossary term and math explanation opens its entry.
- Every widget control is operated at least once; each widget's reset restores the initial state; values read out in `<output>` elements match the computation check.
- At desktop width and at 390 px: no horizontal page scroll, nothing overlaps, popovers stay on screen. Look at a screenshot of each widget at both widths.
- With reduced motion (emulated, or by overriding `Explainer.prefersReducedMotion` to return true), widgets jump to end states.

Record what was operated and seen in `verify/browser.md`: the console state, each widget's controls and the values read out, both widths, and any fix made.

**Done when:** every item above holds and `verify/browser.md` records it, or the check is reported unavailable as described.

## 3. Fact-check

Copy `index.html` to `verify/fact-check-baseline.html`: the page as the checker saw it, which section 5 compares against. Fill in [fact-check-brief.md](fact-check-brief.md) with the whole page as its scope and `verify/fact-check.md` as its report, and dispatch it to a subagent with a fresh context. When it returns, act on `verify/fact-check.md`:

- **contradicted**: correct the page from the better source, and fix `sources.md` if the error started there. If the claim rests on a user-named source, present both sources' accounts with an honesty label instead, and list the conflict in the report.
- **unsupported**: find support and add it to `sources.md`, or remove the claim.
- **contested-presented-as-settled**: rewrite with an honesty label naming who disagrees.
- **Could not settle**: keep the claim only with an honesty label, and list it in the report to the user.

If numbers changed, rerun the computation check.

**Done when:** no row remains contradicted, unsupported, or contested-presented-as-settled.

## 4. Fairness (disagreement pages only)

Dispatch [fairness-brief.md](fairness-brief.md) once per position, each to its own fresh subagent. Fix every finding that its cited support substantiates. When two reviewers pull in opposite directions, resolve toward the symmetry checklist in [disagreement.md](disagreement.md) and note the conflict in the report. Record each finding's disposition in `verify/fairness-dispositions.md`. A reviewer's suggested fix is an advocate's draft, not a checked claim: it can state its position's reading as that position's rule, or generalize one case into a pattern, so section 5 checks it.

**Done when:** every substantiated finding is fixed or recorded as a reviewer conflict.

## 5. Changed text

The fact-check covered the page it saw. Every passage written since (corrections from the fact-check itself, fairness rewrites, caption disclosures, fixes from the browser check) is unchecked text, so check it. Compare the page's visible text (prose, headings, captions, glossary entries, math explanations, table cells, widget labels, and text a widget shows only after interaction) with `verify/fact-check-baseline.html`, and list every passage added or rewritten, with its page location and current text, in `verify/revision-scope.md`. Dispatch [fact-check-brief.md](fact-check-brief.md) to a fresh subagent with that list as its scope and `verify/fact-check-revisions.md` as its report. Act on its report as in section 3, and record at the end of the report what you did for each contradicted, unsupported, or contested-presented-as-settled row and each Could not settle item. One scoped dispatch closes the check, so the corrections it prompts are the one text no later check reads; rerun the computation check if numbers changed. When no visible text changed, skip the dispatch and say so in the report to the user.

**Done when:** `verify/revision-scope.md` lists every passage whose visible text changed since the baseline, and every contradicted, unsupported, or contested-presented-as-settled row and every Could not settle item in `verify/fact-check-revisions.md` has its action recorded; or no visible text changed and the report to the user says so.

## Checking by domain

- **Technical**: compute every figure; run the algorithm, not just the formula; quote normative requirements in the specification's exact terms, with section numbers.
- **Economic and financial**: compute every figure and state the conventions it depends on (compounding, day count, nominal versus real); distinguish mechanism ("when rates rise, existing bond prices fall") from prediction ("rates will…"); the page explains and never recommends an action.
- **Historical**: cross-check every date, figure, and name across independent sources; verify every quotation's exact wording and attribution, labeling apocryphal or disputed ones as such; mark historiographical debate with who holds which view.
- **Codebase**: every claim about the user's system cites a file and line range or a commit; behavior claims are checked by reading the code path; note the commit the page describes, since the code will move.

## Report to the user

When verification is done, open `index.html` in the user's default browser (`open` on macOS, `xdg-open` on Linux, `start "" <path>` on Windows), then tell the user:

- the path to `index.html`, and whether it opened (if not, why);
- two lines on what the page teaches and how (the mental shift or the cruxes, and the widgets);
- verification results: computation scripts and their status, browser check (or "not browser-checked" and why), fact-check counts, fairness findings fixed and any reviewer conflicts, and the changed-text fact-check counts (or that no visible text changed after the fact-check);
- named sources that could not be read, and any conflict between a named source and other sources, with how the page presents it;
- anything that could not be settled, as a list.
