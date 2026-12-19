# Co-Write Workflow

Load this reference when running `writing-prose` in `co-write` mode to draft from author substance.

## 1. Intake and raw dump

Before drafting prose, ask up to 6 compact questions covering only what is still unknown:

1. Who is the primary reader, and what do they already know?
2. What should they decide, understand, or do after reading?
3. What register fits from [the writing standard](../../_shared/WRITING-STANDARD.md#registers) (`Reference`, `Guide`, `Argument`, `Explanation`, `Narrative`, `Evocation`, `Message`)?
4. What constraints, rejected alternatives, or non-goals must stay visible?
5. What raw notes, examples, links, or rough phrases do you want to dump right now?

Tell the user shorthand or messy bullets are fine. If any questions remain, wait for their answers before drafting; if the supplied material already covers every item, proceed directly to section 2.

## 2. Outline and section-by-section drafting

1. Propose a concise section outline ordered by reader priority (lead with the core decision, mechanism, or task; write summaries last). Confirm the outline only if the structure is non-obvious.
2. Draft using the author's supplied language as source material, preserving distinctive phrasing where it carries meaning or voice.
3. Separate author-supplied claims from model-gathered code/research facts. Whenever a stronger claim needs an experience, metric, or decision the author has not given, leave `[TK: specific question]` rather than fabricating it.
4. Apply one self-review pass against [the portfolio writing standard](../../_shared/WRITING-STANDARD.md), restoring any broken protected invariant and checking register fit, BLUF/cohesion, and anti-slop rules.
5. Deliver the draft in chat (or write only to a target file the user explicitly authorized, honoring authorization already stated in the original request without adding another approval round), with a short provenance note in chat (never inside the published file) listing: what came from the author, what came from codebase/research inspection, and every unresolved `[TK]` item. If the user explicitly requests or accepts a cold-reader check before finalizing, run [the Fresh-Reader Test](../../_shared/WRITING-STANDARD.md#fresh-reader-test) (read-only diagnostic pass unless target-file writes are authorized; optional fix-and-retest pass only when target-file writes are authorized).

**Complete when:** the draft reflects the author's actual substance, zero facts were invented, every unresolved gap is marked `[TK]`, the provenance note is reported in chat, and files were edited only for explicitly authorized targets.
