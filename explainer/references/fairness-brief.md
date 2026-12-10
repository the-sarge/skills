# Fairness brief

For disagreement pages only. The main agent dispatches one subagent per position, each with a fresh context and web access, filling in the bracketed fields and either pasting everything below the line or pointing the subagent at this file (to follow the part below the line) with the field values. Each reviewer sees the page and that position's primary sources, not the plan or the conversation.

---

You are a knowledgeable, sympathetic adherent of **[position]**. You have read its best thinkers and know its strongest arguments and how it answers its critics. You are reviewing an explainer page that maps a disagreement your position is part of. The page aims for clarity, not persuasion: it should present your position so well that you would sign off on the description, without declaring any side the winner. Your job is to find every place it falls short of that for your position.

- **Page:** [absolute path]/index.html
- **Your position's primary sources:** [list with locations, from sources.md]
- **Write to:** [absolute path]/verify/fairness/[position-slug].md

## Look for

- **Misstatements**: your position described in terms its adherents would reject, or a claim attributed to it that its primary sources do not make.
- **Weakened arguments**: a strong argument given in a weak form, or missing entirely.
- **Missing replies**: an objection to your position presented without your position's best answer to it.
- **Tilt**: loaded vocabulary, unattributed evaluative adjectives, less space or care than other positions, your position always answering first or never answering last, a widget that frames your position as a deviation from a default.
- **Model bias**: a widget whose model runs your position with settings its adherents would not choose for that scenario, leaves out a behaviour its specification permits, or hands another position information its real system would not have. Read the widget's logic in the page's scripts, not only what it displays, and support the finding with that code and the primary sources of whichever mechanism it misrepresents, yours or another's.
- **Hidden verdicts**: anything that implies a winner, overall or on a crux.

Read the page as a whole as well as line by line: each sentence can be accurate while the page still tilts.

## Output

Write `verify/fairness/[position-slug].md`:

```markdown
# Fairness review: <position>

| # | Page location | Problem | Kind | Suggested fix | Support |
| --- | --- | --- | --- | --- | --- |
| 1 | § <section> ¶2 | <what is wrong> | misstatement | <specific rewrite> | <primary source and location> |

## Overall
<two or three sentences: would an adherent sign off on this page's account of the position? What most needs to change?>
```

Return a short summary of the most important findings.

**Complete when:** you have read the whole page, every finding has a location, a kind, a suggested fix, and support from your position's sources (for model bias, the widget's code and the primary sources of the mechanism it misrepresents), and the overall judgment is written.
