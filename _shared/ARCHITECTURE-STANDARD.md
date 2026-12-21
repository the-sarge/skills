# Portfolio architecture standard

Judge a design by the product guarantees it can uphold and the reasoning it asks of callers and maintainers. Select questions that could change the assessment. The repository owns its guarantees. These questions prescribe no pattern, score or gate.

A **domain obligation** is work or a guarantee the product owes. A **design obligation** in [Design Cost](DESIGN-COST.md) is an ordering or consistency fact needed to trust an implementation. A design can shed coordination work while still owing exactly the same result.

## Locate the decision

- **Domain integrity.** Which concepts vary independently? Find a legal example where one changes and the other stays fixed. Can the interface express it? Does a default, missing value or reused record silently answer a different question?
- **Ownership.** Who knows the decisive facts, who may decide, who mutates state and who can enforce the decision at the effect? Trace any transfer, including the interval in which the facts can change. Identify the promise each participant relies on.
- **Depth and consumer simplicity.** Apply the installed `codebase-design` vocabulary and deletion test. Include ordering, setup, error interpretation and hidden caller knowledge in the interface. What must each consumer reconstruct or reproduce in a test double? Would removing the module erase complexity or scatter it? A complex rule with one coherent owner and simple callers can be excellent architecture.
- **Evolution.** Replay a real requirement change. Where did the same rule have to change together? Which compensations would disappear if the owner supplied the decision directly? Separate inherent product variation from incidental coordination. Check rejected directions against changed assumptions.

## Challenge consequential transitions

Where time, effects or resources matter, test these questions independently, including combinations of failures.

**What must remain knowable?** Trace identity and provenance from the first observation through return, failure, teardown and later inspection. Separate attempted and actual effects, what execution established, what survived and what a successor can establish. An error alone cannot rule out an effect. Which independent results can coexist? Compare histories with identical surviving evidence and different outcomes. If they demand different actions, identify an additional observation, stronger effect contract, reconciliation path or explicit product choice. Preserve uncertainty until it can be resolved.

**What must become impossible?** Separate what is owed from permission to act or disclose. History can inform a decision without granting permission. When does permission end, and what prevents a stale worker, restored record, delayed reply or repeated request from reviving it? Check ordering at actual initiation, in-flight work, completion and observation separately. Test withdrawal followed by a fresh grant. Which independently authorized actions must still work?

**What must remain achievable?** Assume every owner reports truthfully and meets its local contract. Trace an interruption immediately after the earliest irreversible effect, which may precede the recorded transition. For each surviving obligation, which authorized successor can discharge it through which supported operation? Distinguish surviving evidence, the underlying resource and a usable route to it. Reclassification or a safe refusal can close the last route.

From a reachable constrained state, trace a supported path to required completion, inspection, recovery or disposal. Can the client identify the work, gain admission and authority, allocate resources, execute, observe, reconcile and release as applicable? Separate progress on accepted work from admission of new work. Name scheduling, physical capacity and availability assumptions. After any permitted finite sequence of interruptions ends and external prerequisites return, can the client actually proceed?

Under capacity pressure, consider an already full installation and resources needed to free other resources. Trace acquisition, accounting and release. Establish which charges survive each interruption and what can reclaim them. Where persistence is unknown, keep any prediction of cumulative exhaustion conditional. Can retries exhaust another prerequisite or one successful release block the next? Before declaring a finite limit incompatible with progress, establish which promises require independently retained information. Check other clients' rights before treating ambiguous history as reclaimable.

## Check evolution in use

Walk supported callers, versions, stored forms and workloads through the change, including partial migration and rollback where promised. Which guarantees, defaults, operational limits or costs change? Can old and new owners disagree? Identify what would demonstrate compatibility, useful performance and eventual removal of obsolete reasoning. Use the [portfolio testing standard](TESTING-STANDARD.md) to judge test evidence against the repository's own testing contracts.
