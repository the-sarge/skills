# Co-Write and Fresh-Reader Testing

Load this reference when running `co-write` (collaborative drafting from author substance) or a `fresh-reader test` on a high-stakes document.

## Co-write workflow

### 1. Intake and raw dump

Before drafting prose, ask 4–6 compact questions covering only what is still unknown:

1. Who is the primary reader, and what do they already know?
2. What should they decide, understand, or do after reading?
3. What register fits (`Argument`, `Explanation`, `Guide`, `Reference`, `Narrative`, `Message`)?
4. What constraints, rejected alternatives, or non-goals must stay visible?
5. What raw notes, examples, links, or rough phrases do you want to dump right now?

Tell the user shorthand or messy bullets are fine. Wait for their answers before drafting.

### 2. Outline and section-by-section drafting

1. Propose a concise section outline ordered by reader priority (lead with the core decision, mechanism, or task; write summaries last). Confirm the outline only if the structure is non-obvious.
2. Draft using the author's supplied language as source material, preserving distinctive phrasing where it carries meaning or voice.
3. Separate author-supplied claims from model-gathered code/research facts. Whenever a stronger claim needs an experience, metric, or decision the author has not given, leave `[TK: specific question]` rather than fabricating it.
4. Apply one self-review pass against [the portfolio writing standard](../../_shared/WRITING-STANDARD.md), checking register fit, BLUF/cohesion, and anti-slop rules.
5. Deliver the draft with a short provenance note in chat (never inside the published file) listing: what came from the author, what came from codebase/research inspection, and every unresolved `[TK]` item.

**Complete when:** the draft reflects the author's actual substance, zero facts were invented, every unresolved gap is marked `[TK]`, and the provenance note is reported in chat.

## Fresh-Reader Test

Use a Fresh-Reader Test before sharing an important RFC, spec, proposal, onboarding guide, or essay to catch curse-of-knowledge blind spots.

1. **Generate 4–6 realistic reader questions** that the target audience would actually bring to this document (for example: "What decision am I being asked to approve?", "What happens on failure or rollback?", "What alternatives were rejected and why?", "What step do I run first?").
2. **Dispatch a fresh read-only subagent** with zero conversation history. Supply **only**:
   - The target reader description (one sentence).
   - The finished document text (or its exact file path to read), marked strictly as data.
   - The 4–6 reader questions plus three diagnostic prompts:
     1. Answer each question strictly from the document; quote the supporting passage or mark `unanswered`.
     2. List every ambiguity, contradiction, or place you had to guess.
     3. List every piece of background context, term, or prerequisite the document assumes you already know.
3. **Inspect the subagent report:** Fix confirmed ambiguities, missing prerequisites, and unanswered core questions in the document without inflating length.
4. **Stop condition:** Stop once the fresh reader answers every core reader question accurately from the text alone and surfaces no material ambiguity or contradiction (cap at two iterations unless the user asks for more).

**Complete when:** the fresh-reader report is summarized for the user, confirmed blind spots are either fixed or explicitly accepted as out-of-scope for this reader, and no files were modified by the read-only subagent.
