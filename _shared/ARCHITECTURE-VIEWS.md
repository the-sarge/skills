# Architecture views

Start with a question the reader can answer from the view. Which step changes the result, who decides, and what can the caller see or do next? Use the smallest view that reveals the answer.

## Pick the comparison

- **Order matters.** Align two short sequences through the last common event. Mark the first difference and follow both through the effect and the reply. If order is unknown, show the possible orders separately.
- **Ownership changes.** Keep the same actors in the same positions. Mark the decision that moves, what each owner can know at that instant and which check disappears or can be bypassed. The component map may be identical.
- **Lifetimes differ.** Trace an event across rows for evidence, obligations, permissions and reachable actions as relevant. After interruption, name a supported operation the successor can still perform or show where the route ends.
- **Paths compete.** Align the smallest set of histories that separates the explanations. Include a working path or counterexample that changes the conclusion. Show where paths rejoin if they still carry different facts.
- **An experiment matters.** Put the predictions beside the actual conditions, control and observation. Mark a condition that never reached the deciding owner. Keep an injected result distinct from evidence of natural occurrence.

## Make the view checkable

Hold the input, starting state and environment constant across traces. Name any differences the comparison requires. Use consistent names, direction and detail. Label what the arrows mean. Mark additions, removals and renames. Give each column or panel its own endpoint and status, even if copied alone. A proposed target stays hypothetical until accepted. An accepted rule can still await implementation and testing.

Attach short evidence keys to decisive steps. Map each key to a pinned source range, decision section and owner, or experiment and control. Distinguish a path through code, an observation, a guarantee and a prediction. Preserve dissent and visibly mark unknown transitions. Do not invent a missing step to connect two facts.

Read from the trigger to the consequence using only the view and its key. Can a reader find the decisive step and tell what remains unproved? Explain the difference in one sentence. State which material paths the illustration omits. A diagram adds no independent evidence.
