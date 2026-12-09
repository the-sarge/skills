# Narrative: writing a mechanism page

How to turn research into a story a reader is pulled through. Read this at the plan stage to shape the story and again at build to write it. Disagreement pages use [disagreement.md](disagreement.md) for their shape and this file for voice, the worked example, and honesty labels.

## The tension chain

A **tension chain** is the page's spine: a sequence of problems where each fix creates the next problem. The reader keeps reading because every section ends with something newly broken.

Build it from the research by asking, for each idea in the topic: what problem does this solve, and what does it cost or break? Line those up until the chain reaches the topic's core idea. Example chains:

- Fountain codes: Reed-Solomon is optimal but fixed-rate and slow → random linear codes are rateless but cubic to decode → sparse codes are fast but miss symbols (the coupon-collector tax) → tuned degree distributions help but stall at the tail → a precode cleans up the tail cheaply.
- Merkle trees: hashing a whole file detects tampering but cannot say where → hashing each chunk locates the bad chunk but means trusting a long list of hashes → hashing the hashes into a tree gives one root that commits to everything, and proving one chunk needs only a logarithmic path of hashes.
- Bond prices: a bond promises fixed payments → new bonds pay whatever rates are now → an old bond paying less must sell for less to compete → so price and yield move opposite, and longer bonds move more.

A chain of five to eight links is typical. When a topic has no natural problem-and-fix structure (a historical arc, a system tour), use the closest equivalent: a question the reader would ask next at each step ("the Church survived earlier reformers; what was different in 1517?").

## The mental shift

The **mental shift** is the single reframing after which the rest of the topic reads as "of course." It is usually a change of representation: packets are equations; a bond is a stream of payments priced at today's rates; a Merkle root is a commitment to every leaf at once. Find it by asking what an expert sees that a newcomer does not. State it in one sentence in the plan, introduce it early, make it concrete immediately with the worked example, and refer back to it as later sections build on it.

## The bridge

Before the new idea, start from something the reader already knows and show where it runs out. RAID and PAR2 files before erasure codes; a checksum before a Merkle tree; a mortgage payment before bond pricing. The bridge tells the reader where they stand and makes the new idea feel like an extension rather than a foreign object. Choose the bridge for the stated reader.

## The worked example

Pick one example small enough to follow by hand and carry it through the page: four one-byte symbols, an eight-leaf Merkle tree, one $1,000 bond, one town in 1521. Show every step with real numbers the first time; later sections and widgets reuse the same example before generalizing. Every figure in it is computed in `verify/`.

## Section rhythm

Each section does one job: introduce a tension, resolve it, or let the reader operate the idea in a widget. Lead with the claim, then the example, then the general statement. Put a widget directly after the paragraph that sets up the question it answers, and have the paragraph after it say what the reader should have seen. Use headings that state the idea ("Packets are equations", "The one clever idea") rather than labels ("Overview", "Details").

## Voice

Write as a knowledgeable guide talking to one smart reader: direct, concrete, conversational. Say what is surprising, elegant, or strange when it is, because that is where attention goes. On a disagreement page, attribute any such judgment to whoever holds it, so the guide's own voice stays neutral between positions. Speak from the sources and the mechanism; write experience only as attributed fact ("operators at Google reported…"), never as the guide's own anecdote.

Prose habits to use:

- Open sections with the point, in the first sentence.
- Use specific numbers, names, and dates in place of "many", "significant", "various".
- Use short paragraphs and vary sentence length.
- End a section on the next tension, not on a summary of the section.
- Use plain verbs: "uses", "shows", "breaks", rather than "leverages", "showcases", "delves into".
- Let the example carry the argument; one strong example beats three thin ones.

## Honesty labels

An **honesty label** names what a simplification leaves out, or that a point is contested, right where it happens. Use the template's `.label-honest` callout or a caption line: "Illustrative: the real precode uses LDPC and HDPC constraints, not one parity per erasure." Label every widget that models a simplified version of the mechanism, every approximation in a formula, and every claim where reputable sources disagree (with who disagrees). A labeled simplification keeps the reader's trust; an unlabeled one spends it.

## Precision

Quote normative or primary figures exactly, with their source: a specification's required failure rates, a central bank's published rate, a treaty's date. Give the formula when it carries the argument, and an explanation of it in the math popover. Round only for readability and say so ("about 0.7%").

Write every factual sentence from `sources.md`, keeping exactly what the source supports. The fact-check most often catches five slips, so check for them as you write: a source's hedge firmed into a fact ("might well be too large" becoming "was too large"); a condition dropped ("when configured" becoming "always"); two studies merged into one; a quotation moved into a context it was not about; and a date taken from a later citation instead of the first publication.

## The closing

End with whatever of these serves the topic, in an order that ends on a lift:

- **How we got here**: a short timeline of the ideas, people, and dates that produced it.
- **A cousin concept**: a related idea from another field that the reader can now see clearly (Shamir secret sharing beside erasure codes; git's object store beside Merkle trees).
- **A comparison**: a table against the alternatives on the dimensions the tension chain was about.

## Plan template (mechanism page)

```markdown
# <Topic>: plan

**Kind:** mechanism page
**Checkpoint:** <on, awaiting approval | approved | off>
**Reader:** <who>. Assumes they know: <list>. Does not assume: <list>.
**Focus:** <user's focus, or "none given">
**Mental shift:** <one sentence>
**Worked example:** <the example, with its numbers>
**Commit:** <codebase mode: the repository commit the page describes; otherwise omit>

## Tension chain
1. <Section title>: <the tension or resolution, one line>
2. …

## Widgets
| # | Pattern | Reader manipulates | Reveals | After section |
| --- | --- | --- | --- | --- |
| 1 | <pattern from widgets.md> | <controls> | <what they see> | <n> |

## Visual identity
<one or two sentences>

## Honesty labels and contested areas
- <simplification or disagreement, and how the page presents it>

## Sources
- <S-id>: <source> (<named by user?>, <access status>)
- Named sources that could not be read: <list or "none">
- Conflicts between named and other sources: <list or "none">
```
