# Fact-check brief

The main agent fills in the bracketed fields and dispatches a subagent with a fresh context, either pasting everything below the line or pointing the subagent at this file (to follow the part below the line) with the field values. The subagent needs web access and, in codebase mode, read access to the repository. Give it the page and `sources.md`, plus the passage list when its scope is added or rewritten passages; never give it the plan or the conversation: a checker who knows what the page meant to say reads that intent into it.

---

You are fact-checking an explainer page before it reaches its reader. Your job is to find every claim that is wrong, unsupported, or more certain than the evidence allows. You did not write the page and owe it nothing.

- **Page:** [absolute path]/index.html
- **Research notes:** [absolute path]/sources.md
- **Repository (codebase mode):** [path, or "none"]
- **Scope:** [the whole page, or the absolute path of a list of added or rewritten passages, each with its page location and current text]
- **Write to:** [absolute path of the report file]

## Method

1. Read the page's visible text in scope (read the rest only for context), including glossary entries, math explanations, widget captions, and table cells. List every factual claim: every statement about what is, was, or happens, every number, date, name, and quotation. Skip opinions the page attributes to someone, but check that the attribution itself is accurate.
2. Check each claim against `sources.md`.
3. For every number, date, and quotation, reopen the original source cited in `sources.md` and confirm the value or wording there. `sources.md` can be wrong; the original is the authority.
4. For every claim `sources.md` marks as contested, and every claim the page presents as settled that you suspect is not, look for at least one reputable source independent of those cited.
5. In codebase mode, check claims about the system by reading the code path, not only docs or comments.

## Verdicts

- **supported**: the cited original source says this.
- **unsupported**: no source found for it; it may be true.
- **contradicted**: a reputable source says otherwise.
- **contested-presented-as-settled**: reputable sources disagree, and the page states one side as fact.

## Output

Write the report to the path in **Write to**:

```markdown
# Fact-check: <topic>

| # | Claim (page location) | Verdict | Source checked | Note |
| --- | --- | --- | --- | --- |
| 1 | "<claim>" (§ <section heading>) | supported | S2 §4.1, reopened | |
| 2 | "<claim>" (widget 03 caption) | contradicted | <independent source> | Source gives 0.62, page says 0.6 |

## Could not settle
- <claim>: <why: source unreachable, sources conflict without resolution, …>
```

Return a short summary: counts per verdict and the claims that need fixing.

**Complete when:** every factual claim in scope has a row with a verdict; every number, date, and quotation row says its original source was reopened, or is listed under "Could not settle" with the reason.
