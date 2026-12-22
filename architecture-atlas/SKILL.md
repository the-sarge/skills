---
name: architecture-atlas
description: Create a visual, source-backed walkthrough of how a user action works in a repository. Use for an architecture snapshot, a comparison across revisions, or a comparison with an approved design.
---

# Architecture atlas

Give a maintainer a picture they can check against the code. Follow one action out to its effect and back to the person who needs the answer.

Investigate read-only and produce only the requested outputs. Leave design decisions, implementation, tracker changes, delegation and publication to separately authorized work. An atlas can explain an accepted plan without starting a planning workflow.

## 1. Fix the question and endpoints

Identify the repository, reader, system boundary and action. Match the evidence to the intended audience. Keep private details local unless sharing them with that audience is authorized. Prefer a question with an observable consequence, such as “Did the loan go through when the printer jammed?” Use the project's terms. Infer routine defaults and state them. Ask only when the missing choice changes the answer. Record the full ID of each commit used as evidence.

For all local Git reads, including history, diffs and citation checks, use `git --no-lazy-fetch` to prevent a partial clone from downloading missing objects. If Git lacks this option, use ordinary reads only on a known-complete local copy. Check diagnostics even when a search returns no matches. Report missing objects as evidence gaps and leave retrieval to separately authorized work.

Resolve symbolic names with `git --no-lazy-fetch rev-parse --verify '<ref>^{commit}'` or equivalent.

- **Snapshot** — For “how does this work today?”, pin the requested tree or the current checkout's HEAD. Identify any local changes included separately. Show one path and its consequence, as in [a missing total on FreeBSD](references/snapshot.md).
- **History** — For releases, verify publication and the commit behind each tag. Check ancestry before describing one revision as the successor. When order explains the outcome, see [nettotalizer's release comparison](references/nettotalizer.md) for a compact timing table.
- **Approved design** — Pin the code baseline and the accepted decision's exact version, scope and owner. Read the governing sections, including conditions and open qualification. If approval is missing, identify the gap and keep any requested proposal explicitly hypothetical. See [a library kiosk](references/design.md) for a self-contained fictional example that separates a recorded effect from the message on screen.

For a date, identify the default branch, its tip and the reader's time zone. Use the last first-parent commit by history order through the stated local cutoff. For example, `git --no-lazy-fetch log -1 --first-parent --before='2026-12-20T23:59:59-05:00' --format='%H %cI' <tip>`. Check the adjacent newer commit and the offset on that date. Record the cutoff, branch and SHA. Name any limit from shallow history or stale refs.

## 2. Trace before drawing

At each code endpoint, read that tree directly with `git --no-lazy-fetch show <sha>:<path>` and `git --no-lazy-fetch grep -n <pattern> <sha> -- <scope>`. Hold the input, starting state and environment constant across traces. Account for any difference needed to make the scenario possible.

1. Start at the real command, request, UI event or public call. Follow dispatch and the deciding branch through the consequential effect. Identify who may act, what actually changes and what records it.
2. Follow the result, error or missing reply back through every consumer that can change what the user learns. Compare what the system knows with what this caller can see. Check the healthy path to isolate where a failure diverges.
3. Where interruption matters, stop just after the effect. Who still has the evidence and authority to finish, retry, disclose or clean up? What survives restart? Find the check that permits or prevents repeating the effect. Mark any gap.
4. For each important claim, capture the responsible symbol and pinned source lines or test. Distinguish a possible path in code, a test's assertion, an outcome actually observed under stated conditions and a promised guarantee. For the design, trace the same action through cited decisions and responsible roles. Leave unspecified mechanisms open.

For comparisons, use the diff or decision record to challenge both traces. Date intervening fixes, experiments and partial implementations separately. A later test can explain a plausible earlier failure without proving it occurred there. Distinguish what shipped, what exists only in source, what was approved and what still needs validation. Qualify or omit claims that outrun their evidence.

## 3. Draw the smallest useful atlas

Open with the reader's question, a small system map and a key for the endpoints and arrows. Prefer editable Mermaid or text in Markdown. One shared map can orient both sides when structure stays put. A compact sequence or timing table can itself be the map.

Choose each additional view by the question it answers. Show ownership when the same components make different decisions, a sequence when order matters, a failure when it separates the effect from the report, or a timeline or state transition when obligations outlive a call. Cut any view that repeats an answer.

For each comparison, align actor names, positions, arrow meanings, level of detail and event order up to the divergence. Label additions, removals and renames explicitly. Keep planning tracks out of the runtime topology. Write one sentence under each pair naming the changed decision and its consequence. For a snapshot, explain the decisive step instead.

Include a compact responsibility-to-source map. Link directly to immutable file ranges or give a revision key and `path:lines` for local objects. Point planned guarantees to the exact decision section and owner. Make intended behavior recognizable even if a diagram is copied alone.

## 4. Check the reader's path

- Walk each view from the question to the answer using only its citations. Reopen every pinned range in its own tree, check that the lines support the claim and resolve local links and fragments. Confirm that the reader can locate the deciding branch and tell what has shipped.
- Render every diagram. Inspect labels, ordering and alignment at normal and narrow widths and in print preview. Split unreadable views or stack pairs in the same reading order. Keep the caption and endpoint labels with the view.
- When useful, offer an offline reader or print edition. Generate requested editions from the same editable source. Open offline output with networking disabled, exercise any navigation and zoom, and inspect printed pages for clipping, missing content and broken pairs.
- Deliver the atlas with a short account of what you checked, what you could not verify and what remains prospective. If a renderer or source is unavailable, preserve the editable work and name the precise limit.
