# Checkpoint and recovery

## Find the right starting point

Read the map's destination, Notes, scope, unresolved areas and decision index. Use the repository's Wayfinding operations for read access. For a local Markdown tracker, inspect the corresponding map, question files and recorded edges. Identify the map by canonical locator and repository or project, including its title and number for GitHub. Check that it is a map.

Look for an existing exploration of that identity in the supplied index, the project's investigation area and accessible experiment branches. Use the requested parent or the unique matching current iteration. If several histories fit, ask which to extend. A new pass can start from a partly completed live map. Honor completed research and human decisions, including those made outside Fogcutter.

## Isolate the work

Use the project's existing research conventions. For Git, follow local branch and worktree rules, pin source revisions and keep experiments off default branches. Use a dedicated feature branch for a new line of investigation. Leave the initiating checkout alone. A separate authorized lab is useful for executable artifacts. Otherwise keep them with the isolated notes. For a non-Git map use a separate writable folder and versioned files.

Keep visibility at least as restrictive as the inputs. Store safe summaries and stable source pointers. Use an authorized private destination for sensitive evidence. When remote publication is outside scope, keep local work and give its path. If no persistent workspace is available, return a portable checkpoint and handoff in the reply and say what was unsaved.

In the absence of a project convention, use this layout under `experiments/<map-slug>/`.

```text
README.md
checkpoint.md
iterations/<id>/iteration.md
iterations/<id>/decisions/<question-id>.md
iterations/<id>/assumptions.md
iterations/<id>/evidence/
```

Use the [index](../templates/exploration-index.md) and [checkpoint](../templates/checkpoint.md) as adaptable outlines. Replace brace prompts with concrete values and links. Resolve template paths relative to this skill and generated links relative to their output or durable source. Create only artifacts with content. Never reuse an ID for a different map or overwrite a prior iteration.

## Capture and compare

Record the live baseline once. Include child membership, questions, types, states, claims, direct blockers, resolution pointers and relevant source versions. For a large map, save an export or revision plus a compact index and fetch detail as needed. Check for pagination, missing endpoints and unresolved dependencies. Mark incomplete observations explicitly.

On every continuation and before reporting, compare the current map to the latest observed live state. Include changed bodies, resolutions and edges even if counts agree. Check relevant source revisions, artifact links and any existing mirror you can read. If access is unavailable, state which snapshot you used and which checks remain unknown. Distinguish outside progress from changes you made. Treat a new live resolution as authoritative. Recheck the proposals it affects, or label them stale and say why. Preserve concurrent work. Never restore an old snapshot into the tracker.

## Pick the operation

Before investigating any direction, check the index for pending actions across all iterations and verify saved artifacts. Reconcile each pending entry against the external record before reusing its authorization. If the outcome is uncertain, leave it pending, skip any repeat and continue independent work.

- **Continue or deepen.** Read the parent summary, assumptions and open questions. Reuse supported answers by reference.
- **Change a premise.** Record the old and new premise, mark its direct users and transitive dependents for reconsideration, and recheck any affected evidence. Explain why each recommendation changed or survived.
- **Explore an alternative.** Start a sibling from the chosen parent. Keep common criteria and the original direction for comparison. Distinguish a hypothetical relaxation from a change to a live constraint.
- **Discard.** Leave the artifacts aside. Point to the current live map and first eligible question after accounting for other people's work. A fresh session can resume ordinary Wayfinder from that map alone. Discarding requires no deletion, reset, reopening or mirror edit.

Keep the baseline and completed iterations immutable. Record source changes and new work in the next iteration. Update only the working index and any in-progress record you own. For Git work, follow the repository's validation and commit rules. Record the branch, revisions and paths needed to recover the work, including any local-only evidence. Use stable paths or commit links for earlier material. A reader starting with the index should be able to identify the active direction, find its evidence and select a different parent without the chat.
