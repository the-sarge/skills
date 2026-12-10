# Sibling pages

Read this when one request asks for more than one page on a topic, such as a mechanism page and a disagreement page. Siblings share one research pass, one worked example, and any logic both pages run, so a fact or a model lives in one place and a fix to it reaches every page. Each stage of `SKILL.md` runs as written, with these differences.

## Intake

Give each sibling its own slug, page kind, and output directory. The other fields apply to the whole set. Source mode and named sources must, since the siblings share one research pass: when the user wants different source rules for different pages, build those pages as separate requests instead.

## Research

Dispatch one research brief covering what every sibling needs: the mechanism material and the positions and cruxes. It writes one `sources.md` in the first sibling's directory; every other sibling's directory holds a symlink named `sources.md` pointing to it, so later additions land once.

## Plan

Write a `plan.md` per sibling. Each plan names its siblings, the directory that owns the shared files (`sources.md` and any shared source, below), and divides the ground with the others: what this page teaches, what it leaves to a sibling and links to instead, and the worked example they share, so a reader can carry it from one page to the other. With the checkpoint on, show all the plans together and take one approval.

## Build

Each sibling links to the others where its plan hands ground to them, with relative links (`../<sibling-slug>/index.html`).

Logic that more than one sibling runs (a simulator, a data set, a formula library) has one **shared source**: a file in the owner's `verify/`, such as `verify/model.js`. Each page inlines it between marker comments (`/* SHARED-BEGIN model.js */` … `/* SHARED-END */`) by a build step that reads the shared source; edit the shared source, never an inlined copy. A figure that more than one sibling states comes from one script line.

## Verify

Run stage 5 on each sibling, each with its own fact-check and browser check, in this order: sections 1 to 4 of `verification.md` on every sibling, then section 5 on every sibling, so shared fixes from a late fairness review land before any changed-text check. In addition:

- Serve the output root (`python3 -m http.server` from `<output-root>`), not one page's directory, so links between siblings resolve, and follow every sibling link during the browser check.
- A computation script on each page confirms that each inlined copy between the markers is byte-identical to the shared source.
- A fix to the shared source, or to a claim more than one sibling makes, lands in every sibling in the same pass, and every check it touches reruns on every sibling. On each sibling, reread the captions and prose that describe what the changed model does or what the claim implies, and correct any it no longer matches. A fairness finding on the disagreement sibling that changes shared logic therefore changes the mechanism sibling too.
- A shared fix after a sibling's section 5 has closed reopens that section for the passages it changed: list them in a new `verify/revision-scope-<n>.md` and dispatch the scoped fact-check with `verify/fact-check-revisions-<n>.md` as its report (n = 2, 3, …), keeping the earlier files. Each report meets section 5's done condition.

## Report

Give one report covering every sibling: each page's path and its URL under the served output root, what each teaches and how the pages divide the ground, and each page's verification results.

## Revising

A revision to any sibling, or a request whose pages partly exist, runs as a sibling set: read every sibling's `plan.md`, revise the pages that exist, create any that are missing, and give every plan the full list of siblings. Changes to the shared files, or to a claim more than one sibling makes, reach every sibling as Verify describes. Starting over applies to the whole set: rename every sibling's directory as `SKILL.md` describes, then repoint each archived sibling's `sources.md` symlink at the archived owner, so the archived set stays whole.
