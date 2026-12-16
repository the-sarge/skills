## Reviewing plans, decisions and workflow instructions

Could someone follow the changed document literally, satisfy every stated check and still violate an accepted requirement? Trace the smallest such example for your role. Treat proposed steps as future behaviour and verify claims about current behaviour against pinned sources.

- **Spec** — Map each affected obligation to the step that fulfils it and the evidence the contract requires. Where two outcomes differ, check whether the stated observation distinguishes them. A check for a cleared value may pass even if the value was never present.
- **Counterexample** — Walk each supported route through its prerequisites, handoffs, first effect and recovery. Try a legal ordering where a timeout or interruption lands during a pending operation. Can a literal implementation skip an obligation and still pass the proposed checks?
- **Claims** — Check who acts, what crosses each handoff, and when the stated guarantee begins and ends. Trace references in both directions. Can the next owner follow the instruction using only what the previous step actually provides?

Finish when each changed instruction or decision has been checked from your role's perspective. Cite the passage, the requirement it would break and the distinguishing example. Respect the approved scope and evidence limits. Leave implementation choices open where the contract permits alternatives.
