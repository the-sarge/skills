# Checkpoint and recovery

## Find the right starting point

Read the map's destination, Notes, scope, unresolved areas and decision index. Use the repository's Wayfinding operations for read access. For a local Markdown tracker, identify the live checkout and map path before isolating the work. Read the map, question files and edges there for every comparison and handoff, including discard. A copy in an experiment worktree may be stale or missing. If the designated source is unavailable, label the current state and frontier unknown. Identify the map by canonical locator and repository or project, including its title and number for GitHub. Check that it is a map.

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

Before carrying an answer forward, compare the questions, edges, resolutions and source versions it relied on in the selected parent with the current live inputs. A later iteration may already have observed a change that the parent missed. Recheck affected answers and their dependents or mark them stale or unverified in this iteration, even on a focused pass.

## External actions

When repeating an external action could cause harm, cost money or exceed permission, use one durable record for the map across all directions. An existing authorized operations log or a single private note outside branch snapshots can serve. Before any submission, ensure even a session starting from an old checkpoint can find the current record through the map's stable investigation home. Link it from the index. An older branch or uncommitted index alone cannot establish unused permission.

On continuation, before acting and at handoff, consult that current record for pending and confirmed uses, including other directions. Verify uncertain outcomes with the provider. If you cannot establish the current record, remaining permission or outcome, withhold the affected action and continue independent work.

The coordinator saves a pending entry there before submission or delegation. Include the permission and its limits, a distinguishing reference, the designated executor and where to verify the result. If the entry cannot be saved and read back, leave the action unstarted. Give only that executor permission for the recorded action. Other investigators return proposals. Record the confirmed outcome, consumed permission and any surviving resources when known.

## Pick the operation

- **Continue or deepen.** Verify saved artifacts and read the parent summary, assumptions and open questions. Reuse supported answers by reference.
- **Change a premise.** Record the old and new premise, mark its direct users and transitive dependents for reconsideration, and recheck any affected evidence. Explain why each recommendation changed or survived.
- **Explore an alternative.** Start a sibling from the chosen parent. Keep common criteria and the original direction for comparison. Distinguish a hypothetical relaxation from a change to a live constraint.
- **Discard.** Leave the artifacts aside. Point to the live map and, when verifiable, the first eligible question after accounting for other people's work. Alongside the map, hand back any pending or confirmed external effects, verification pointers, consumed permissions, remaining resources and overlapping live tasks. Flag unavailable history and warn against repeating unresolved work. Hand control back to the owner for ordinary Wayfinder without adopting proposals, cleaning up resources, deleting files, resetting history, reopening tickets or editing mirrors.

Keep the baseline and completed iterations immutable. Record source changes and new work in the next iteration. Update only the working index and any in-progress record you own. For Git work, follow the repository's validation and commit rules. Record the branch, revisions and paths needed to recover the work, including any local-only evidence. Use stable paths or commit links for earlier material. A reader starting with the index should be able to identify the active direction, find its evidence and select a different parent without the chat.
