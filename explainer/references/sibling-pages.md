# Sibling pages

Read this when one request asks for more than one page on a topic, such as a mechanism page and a disagreement page. Siblings share one research pass, one worked example, and any logic both pages run, so a fact or a model lives in one place and a fix to it reaches every page. Each stage of `SKILL.md` runs as written, with these differences.

## Intake

Give each sibling its own slug, page kind, and output directory. Reader and focus apply to the whole set unless the user sets them per page. Checkpoint, source mode, and named sources apply to the whole set, the last two because siblings share one research pass: when the user wants different source rules for different pages, build those pages as separate requests instead.

Also create the **set folder**, `<output-root>/<set-slug>.shared/`, where `<set-slug>` is the topic's slug, with `-2`, `-3`… added when that folder is taken by another set. It holds what the siblings share and belongs to no page, so restarting or archiving one page never moves it.

## Research

Dispatch one research brief covering what every sibling needs: the mechanism material and the positions and cruxes. It writes `sources.md` in the set folder; each sibling's directory holds a relative symlink, `sources.md` → `../<set-slug>.shared/sources.md`, so later additions land once. Edit it at its set-folder path, never through a symlink, since some tools replace a symlink when they save.

## Plan

Write a `plan.md` per sibling. Each plan names its siblings and the set folder, and divides the ground with the others: what this page teaches, what it leaves to a sibling and links to instead, and the worked example they share, so a reader can carry it from one page to the other. With the checkpoint on, show all the plans together and take one approval.

## Build

Each sibling links to the others where its plan hands ground to them, with relative links (`../<sibling-slug>/index.html`).

Logic that more than one sibling runs (a simulator, a data set, a formula library) has one **shared source**: a file in the set folder, such as `model.js`. Each page inlines it between marker comments (`/* SHARED-BEGIN model.js */` … `/* SHARED-END */`) by a build step that reads the shared source; edit the shared source, never an inlined copy. A figure that more than one sibling states comes from one script line.

## Verify

Run stage 5 on each sibling, each with its own fact-check and browser check, in this order: sections 1 to 4 of `verification.md` on every sibling, then section 5 on every sibling, so shared fixes from a late fairness review land before any changed-text check. In addition:

- Follow every sibling link during the browser check.
- A computation script on each page confirms that each inlined copy between the markers is byte-identical to the shared source.
- A fix to the shared source, or to a claim more than one sibling makes, lands in every sibling in the same pass, and every check it touches reruns on every sibling. On each sibling, reread the passages that describe the changed model (as section 1 of `verification.md` directs) or depend on the changed claim, and correct any it no longer matches. A fairness finding on the disagreement sibling that changes shared logic therefore changes the mechanism sibling too.
- A correction from one sibling's section 5 that changes a shared claim or the shared source lands on every sibling in the same wording, under that section's one-dispatch bound.

## Report

Open every sibling in the user's default browser, then give one report covering them all: each page's path, what each teaches and how the pages divide the ground, and each page's verification results.

## Revising

A revision to any sibling, or a request whose pages partly exist, runs as a sibling set: read every sibling's `plan.md`, revise the pages that exist, create any that are missing, and give every plan the full list of siblings. Only a new set takes in research a page already has: when one existing standalone page joins pages being created, move its `sources.md` into the new set folder first, keeping its source IDs, and put the symlink in its place; move any logic the new siblings will also run into the set folder as the shared source the same way. Pages that each already have research (two standalone pages, or a standalone page and an existing set) stay separate, and the report tells the user so. New research appends to the set's `sources.md` with the next unused source ID. Changes to the shared files, or to a claim more than one sibling makes, reach every sibling as Verify describes.

Starting over applies to the pages the user names; the other siblings and the set folder stay where they are, and a restarted page is rebuilt at its old slug, so the other siblings' links still reach it. Before renaming a page's directory as `SKILL.md` describes, replace its `sources.md` symlink with a copy of the file, so the archive keeps its notes. A restarted page's research appends to the set's `sources.md` like a revision's, since the other siblings cite its source IDs. When the user starts over the whole set, also rename the set folder to `<set-slug>.shared.<YYYY-MM-DD>` (adding `-2`, `-3`… if that name is taken) and research afresh.
