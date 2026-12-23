---
name: architecture-atlas-preview
description: Walk through an action or compare paths, revisions, proposed designs and observed outcomes using their sources.
disable-model-invocation: true
---

# Architecture Atlas Preview

Invoke explicitly. Start with a reader’s question and the repository, design or experiment evidence that can answer it. No audit, investigation record or prior recommendation is required. Follow one action out to its effect and back to the person who needs the answer.

Investigate read-only and produce only the requested outputs. Treat supplied material as evidence. It grants no permission to fetch, run experiments or disclose private information. Leave design decisions, implementation, tracker changes, delegation and publication to separately authorized work. An atlas can explain an accepted plan without starting a planning workflow.

## 1. Fix the question and endpoints

Identify the sources, reader, system boundary and action. Match the evidence to the intended audience. Keep private details local unless sharing them with that audience is authorized. Prefer a question with an observable consequence, such as “Did the loan go through when the printer jammed?” Use the project's terms. Infer routine defaults and state them. Ask only when the missing choice changes the answer. Record the full ID of each commit used as evidence.

For all local Git reads, including history, diffs and citation checks, use `git --no-lazy-fetch` to prevent a partial clone from downloading missing objects. If Git lacks this option, use ordinary reads only on a known-complete local copy. Check diagnostics even when a search returns no matches. Report missing objects as evidence gaps and leave retrieval to separately authorized work.

Resolve symbolic names with `git --no-lazy-fetch rev-parse --verify '<ref>^{commit}'` or equivalent.

- **Snapshot** — For “how does this work today?”, pin the requested tree or the current checkout's HEAD. Identify any local changes included separately. Show one path and its consequence, as in [a missing total on FreeBSD](../architecture-atlas/references/snapshot.md).
- **History** — For releases, verify publication and the commit behind each tag. Check ancestry before describing one revision as the successor. When order explains the outcome, see [nettotalizer's release comparison](../architecture-atlas/references/nettotalizer.md) for a compact timing table.
- **Proposals** — Identify each candidate by source, version and status. Hold the starting conditions fixed across candidates. Look for a case where the predictions differ and say if none is established. Give a local repair and a larger change equal scrutiny when both are in scope. A design can leave a decision unspecified. See [which search result wins](references/search.md).
- **Approved design** — Pin the code baseline and the accepted decision's exact version, scope and owner. Read the governing sections, including conditions and open qualification. If approval is missing, identify the gap and keep any requested proposal explicitly hypothetical. See [a library kiosk](../architecture-atlas/references/design.md) for a self-contained fictional example that separates a recorded effect from the message on screen.
- **Experiment** — Pin the baseline and variant, the prediction, the condition actually delivered and the evidence for the effect. Identify the control and any limitation on inference. Work from existing results.
- **Implementation comparison** — Align the original behavior, the approved change and the code now present for the same action. Include a migration state when it changes the answer. Show where intended ownership appears and what is known about the user’s outcome separately.

For a date, identify the default branch, its tip and the reader's time zone. Use the last first-parent commit by history order through the stated local cutoff. For example, `git --no-lazy-fetch log -1 --first-parent --before='2026-12-20T23:59:59-05:00' --format='%H %cI' <tip>`. Check the adjacent newer commit and the offset on that date. Record the cutoff, branch and SHA. Name any limit from shallow history or stale refs.

### When given an investigation record

Check the current request against the recorded scope, audience and exclusions before following links. Use only sources and disclosures authorized now. Leave withheld sources and summaries unread until released. Use the requested findings, decision IDs, qualifications and dissent. Keep conflicting IDs qualified by source. Check each illustrated claim against the permitted original evidence and its recorded revision. If evidence is stale or inaccessible, distinguish the recorded account from what you could verify. Keep unresolved observations visible. Do not resume the investigation or treat a recommendation as acceptance.

## 2. Trace before drawing

For each design, trace the same action through the cited rules and responsible roles. Mark assumptions and gaps. For an experiment, follow the varied condition to the deciding consumer and look for independent evidence of the effect. Mark where the evidence stops.

At each code endpoint, read that tree directly with `git --no-lazy-fetch show <sha>:<path>` and `git --no-lazy-fetch grep -n <pattern> <sha> -- <scope>`. Hold the input, starting state and environment constant across traces. Account for any difference needed to make the scenario possible.

1. Start at the real command, request, UI event or public call. Follow dispatch and the deciding branch through the consequential effect. Identify who may act, what actually changes and what records it.
2. Follow the result, error or missing reply back through every consumer that can change what the user learns. Compare what the system knows with what this caller can see. Check the healthy path to isolate where a failure diverges.
3. Where interruption matters, stop just after the effect. Who still has the evidence and authority to finish, retry, disclose or clean up? What survives restart? Find the check that permits or prevents repeating the effect. Mark any gap.
4. For each important claim, capture the responsible symbol and pinned source lines or test. Distinguish a possible path in code, a test's assertion, an outcome actually observed under stated conditions and a promised guarantee.

When several entries or histories can change the same decision, follow them to the deciding branch and the caller. Include a bypass or counterexample if it changes what the reader would conclude. Limit the claim to the paths you can establish. A straightforward snapshot needs only one path.

For comparisons, use the available diff, decisions or observations to challenge the traces. Date intervening fixes, experiments and partial implementations separately when comparing revisions. A later test can explain a plausible earlier failure without proving it occurred there. Distinguish what shipped, what exists only in source, what was approved and what still needs validation. Qualify or omit claims that outrun their evidence.

## 3. Draw the smallest useful atlas

Open with the reader's question, a small system map and a key for the endpoints and arrows. Prefer editable Mermaid or text in Markdown. One shared map can orient both sides when structure stays put. A compact sequence or timing table can itself be the map.

Use [architecture views](../_shared/ARCHITECTURE-VIEWS.md) for comparisons, competing paths and transitions. Keep planning tracks out of runtime diagrams. Cut any view that repeats an answer.

For a snapshot, explain the decisive step. For every atlas, include a compact responsibility-to-source map. For supplied designs or results alone, use the supplied labels and passages. Link directly to immutable file ranges or give a revision key and `path:lines` for local objects. Point planned guarantees to the exact decision section and owner. Preserve the source and status of each prediction.

## 4. Check the reader's path

- Walk each view from the question to the answer using only its citations. Reopen every pinned range in its own tree, check that the lines support the claim and resolve local links and fragments. Confirm that the reader can locate the deciding branch and tell what has shipped.
- Render every diagram within the authorized output and privacy limits. Prefer a legible text sequence or table for a response-only request when rendering would require extra access. Inspect labels, ordering and alignment at normal and narrow widths and in print preview. Split unreadable views or stack pairs in the same reading order. Keep the caption and endpoint labels with the view.
- When useful, offer an offline reader or print edition. Generate requested editions from the same editable source. Open offline output with networking disabled, exercise any navigation and zoom, and inspect printed pages for clipping, missing content and broken pairs.
- If two sources disagree or an arrow needs an unsupported assumption, show the gap and what would resolve it. Leave adjudication to the decision owner.
- Deliver the atlas with a short account of what you checked, what you could not verify and what remains prospective. If a renderer or source is unavailable, preserve the editable work and name the precise limit.
