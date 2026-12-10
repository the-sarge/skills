# Sibling pages

Read this when one request asks for more than one page on a topic, such as a mechanism page and a disagreement page. Siblings share one research pass, one worked example, and any logic both pages run, so a fact or a model lives in one place and a fix to it reaches every page. Each stage of `SKILL.md` runs as written, with these differences.

## Intake

Give each sibling its own slug, page kind, and output directory. The other fields (reader, focus, source mode, named sources, checkpoint) apply to all of them unless the user set them per page.

## Research

Dispatch one research brief covering what every sibling needs: the mechanism material and the positions and cruxes. It writes one `sources.md` in the first sibling's directory; every other sibling's directory holds a symlink named `sources.md` pointing to it, so later additions land once.

## Plan

Write a `plan.md` per sibling. Each plan names its siblings and divides the ground with them: what this page teaches, what it leaves to a sibling and links to instead, and the worked example they share, so a reader can carry it from one page to the other. With the checkpoint on, show all the plans together and take one approval.

## Build

Each sibling links to the others where its plan hands ground to them.

Logic that more than one sibling runs (a simulator, a data set, a formula library) has one **shared source**: a file in the first sibling's `verify/`, such as `verify/model.js`. Each page inlines it between marker comments (`/* SHARED-BEGIN model.js */` … `/* SHARED-END */`) by a build step that reads the shared source; edit the shared source, never an inlined copy. A figure that more than one sibling states comes from one script line.

## Verify

Run all of stage 5 on each sibling, each with its own fact-check and browser check. In addition:

- A computation script on each page confirms that each inlined copy between the markers is byte-identical to the shared source.
- A fix to the shared source, or to a claim more than one sibling makes, lands in every sibling in the same pass, and every check it touches reruns on every sibling. A fairness finding on the disagreement sibling that changes shared logic therefore changes the mechanism sibling too: its computation, browser, and changed-text checks rerun as well.

## Report

Give one report covering every sibling: each page's path and URL, what each teaches and how the pages divide the ground, and each page's verification results.
