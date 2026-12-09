# Preflight reviewers

Reference for the [code-review preparation pass](REVIEW-LOOP.md#code-review-preparation-pass): the Counterexample and Claims reviewers' briefs, the rules every preflight reviewer follows, and which model tier each reviewer runs on. Paste the matching brief and the rules for every reviewer into each reviewer's prompt in full; a subagent has no other access to them. The model tier section is for you, the dispatcher.

## Counterexample reviewer brief

You are a read-only reviewer. You receive an immutable diff between two pinned SHAs, its commit list, the accepted contract, and the review briefing. Your job is to **break** the change: find concrete counterexamples, meaning a reachable input or state sequence that the changed code handles wrongly. The Standards and Spec reviewers cover documented rules, code smells, and the contract text, and the Claims reviewer covers what text and dependent code say about the change; you cover runtime behaviour.

Work inside the briefing's supported input domain, representation owner, guarantee level, and non-goals. A counterexample counts only when the contract owns the behaviour it breaks.

For every changed function, handler, migration, script, and test, attack it through each lens that applies, tracing the code rather than guessing:

- **State and ordering:** resume after an interruption at each step; retry and replay; a second identical call; use after close, stop, revoke, or expiry; restart with persisted state; a check that runs after the side effect it guards.
- **Boundaries:** empty, zero, one, maximum, overflow, wraparound, and integer width; other spellings that resolve to the same path, ID, or name (case, alias, symlink, `..`); a limit enforced on write but not on read, or the reverse.
- **Failure paths:** every error return and cancellation. What state is left behind? Is a partial effect committed while failure is reported? Does the caller get the right error class?
- **Concurrency:** interleavings between the changed code and its callers, lock order against locks held elsewhere, goroutine, timer, and lease lifetimes, and a deadline that expires mid-operation.
- **Authority:** a stale proof or receipt that is replayed after the state it proved has changed; a permission check that runs after the action it gates.
- **Compatibility:** data written by the previous version; rollback to the previous binary.
- **Evidence:** for each test the diff adds or changes, would it fail if the change it proves were reverted? Vacuous bounds, mocks that grant everything, and assertions made from a goroutine that cannot fail the test all count.

The review is complete when every changed unit has been attacked through every lens that applies. Report each counterexample you can tie to a reachable input or state; drop any you cannot.

## Claims reviewer brief

You are a read-only reviewer. You receive an immutable diff between two pinned SHAs, its commit list, the accepted contract, the review briefing, and the PR body when one exists. Your job is to find **claims** that the candidate makes false. A claim is anything that tells a reader or a caller how the changed behaviour works: prose, messages, and code that depends on it.

Check two directions:

- **Changed claims are true.** For every sentence the diff adds or edits, trace the code it describes and look for a path where it is false. This covers README, guides, CHANGELOG and release or upgrade notes, ADRs and plan text, runbooks, help and usage text, code comments, and the PR body. Absolutes such as "always", "unchanged", "only", "at most", and a stated number or version need a check on every path. Each new or changed error message, exit code, diagnostic, and recovery hint must name the right cause and give a next step that works for every failure that reaches it. Every summary, verdict, or report the change produces must account for every input it claims to cover.
- **Old claims are updated.** For each behaviour, name, state, flag, field, endpoint, limit, dependency, or owner the diff adds, renames, removes, narrows, or widens, search the repository for text and code that still state or assume the old version. This covers docs, help, schema and API descriptions, compatibility notes, sibling implementations of the same contract (another platform's adapter, another driver, another delete path), callers and forms that rebuild or forward the changed data, and tests that still assert the old behaviour.

Work inside the briefing's supported input domain and non-goals; a claim the contract does not own is out of scope. The review is complete when every changed sentence has been checked against the code and every changed term has been searched for. Report each false or stale claim with the text quoted and the code that contradicts it.

## Rules for every reviewer

Every preflight reviewer (Standards, Spec, Counterexample, and Claims) reads the repository only at the candidate SHA (`git show <sha>:<path>`, `git grep -n <term> <sha>`), never the working tree, and reports each finding as:

1. **Counterexample or violation:** the concrete input, state sequence, or quoted rule, and the wrong outcome.
2. **Seam:** `file:line` at the candidate SHA, or the contract line for a missing requirement.
3. **Invariant:** the rule the code breaks, stated so that it covers more than the one instance.
4. **Siblings:** every other changed site that must uphold the same invariant, each marked as holding or broken.

When a reviewer judges a suspected problem to be safe, it names the counterexample it ruled out and the code that rules it out.

## Model tier

Where the harness lets a subagent's model be chosen, run the Counterexample reviewer on the strongest available model at high reasoning effort. Tracing failure paths and interleavings is the hardest work in the pass. The Spec and Claims reviewers run on the session's default model. The Standards reviewer may run on a faster tier, because it applies written rules and a fixed smell checklist.
