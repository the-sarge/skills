# Focused investigation

## 4. Establish the contract

Start with the selected incidents and current counterexamples. Identify the earliest point each fact is known and the last point a decision can be enforced. Apply the [architecture standard](../../_shared/ARCHITECTURE-STANDARD.md) to the disputed behavior. Mark separately a violation of today's guarantee, a gap to a stronger proposed or agreed target, and behavior that remains permitted. Surface ADR conflicts with the assumption that changed and who can revise the commitment.

Use installed `domain-modeling` techniques for disputed terms and concrete edge cases. Keep glossary and ADR proposals in the response. Resolve technical questions from evidence yourself. For interdependent product choices use the installed `grilling` decision tree. If the operator requests your judgment, recommend answers and reason through dependent choices conditionally. Ask only about unresolved intent, incompatible outcomes, authority or trade-offs requiring operator judgment. Work in rounds of ready questions with recommended answers, reasons and user-visible consequences. Wait for answers before settling dependent branches. Continue independent work.

Capture refinements against stable decision names. Distinguish recommendations from agreement, record the source of settlement and test the consequences together before moving on. A contradiction reopens only affected conclusions. Preserve the original decision and reason for revisiting it.

When transitions interact, consolidate them before choosing storage or interfaces. Use a row for each consequential event, including ambiguous outcomes. Adapt the columns to the domain.

| Event and prior conditions | Established facts and uncertainty | Domain obligations created or discharged | Permissions gained or ended | Required, allowed and forbidden actions | What survives and what a successor can do | Responsible role |
| --- | --- | --- | --- | --- | --- | --- |

Trace sequences across rows. Can all proposed invariants hold while a product guarantee fails? Challenge the successor's route on both sides of commitment. Vary who acts first, such as startup, maintenance or explicit recovery. Can temporary loss of access become permanent, or repair discard unrelated work? Identify impossible combinations of requirements. Finish with invariants, settled terms, open choices and which design decisions depend on them.

## 5. Compare alternatives

Use installed `codebase-design` for vocabulary, its Deepening reference for dependency and seam choices, and [Design Cost](../../_shared/DESIGN-COST.md) for the owner's design, borrowed invariants, hand-offs and comparison order. For authorized independent interface exploration use its Design It Twice procedure only when the delegation and resources it requires are permitted. Otherwise compare credible designs directly. Scale the comparison to the decision.

Start with preservation or the strongest local repair. Consider deletion, deepening or moving an existing decision, separating lifetimes or representations, or adding a module where warranted. Sketch a caller, the deciding owner, what it hides and a failure path for each viable approach. Compare against the same scenarios, including a case likely to favor a rival. Identify which choices must move together and which could be combined independently.

Exclude violations of required guarantees. Separate options needing a contract change from currently feasible designs. Compare design obligations and contract changes before footprint. Include relevant depth, locality, ordering, evidence, recovery, progress, testability, resource and migration costs. Explain which complexity remains essential and which reasoning disappears or moves.

Return a provisional preference per consequential choice, its weakest assumption and what observation would reverse it. Record each rejection with reason and observable revisit trigger or `none: rejected on merit`. Where behavior could change the choice, [design a discriminating experiment](experiments.md). Leave execution to an authorized experiment request.
