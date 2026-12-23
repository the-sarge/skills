# Selection and verification

## 7. Selection

Recover the decisions, competing designs and experiment results. Fill material gaps using [focused investigation](investigation.md) within read-only limits. If a choice still turns on a missing fact or incompatible requirements, give the conditional recommendation and the smallest decision or experiment needed. Settle independent choices separately.

Connect each original problem to the current gap, target owner, proposed interface, preserved invariant and evidence that would demonstrate improvement. Show what stays, moves or disappears, including responsibilities and any ordering or consistency obligations. For a moved check, trace the interval it protected. Can a guard or exit bypass the check, even if paths rejoin before the effect? Explain why the design covers related histories beyond the known counterexample and what still needs implementation evidence. Explain why the preferred design beats the strongest feasible alternative, costs accepted or still proposed, operational assumptions and reconsideration conditions. Keep a justified no-change outcome short.

Walk the transition from current to target. Identify affected consumers, existing issues, PRs or programs where available, dependencies and independently safe changes. For coordinated changes name the guarantee that would break if separated. Check mixed versions, existing data, interruption, fallback or irreversible steps, temporary ownership, performance and the condition for retiring each obsolete mechanism. Identify required qualification evidence and remaining risks. Flag conflicts with active work. An unmerged change is a scenario, never an assumed dependency.

## Next workflow

Provide the outcome, scope, non-goals, decision status, source anchors, representative scenarios, evidence, unresolved risks and recommended next step. For standalone work recommend `planit`. For coordinated work recommend explicit `$architecture-handoff` with the grilled decisions, rejected options and triggers, dependencies and migration constraints. Note its OmniFocus parent link requirement for that later invocation. Leave slicing, contract closure, publication and tracking to that workflow.

For an existing audited program identify the affected plan and recommend coordination through `orchestrate-architecture-program` or `implement-architecture-slice` for an existing marked child within contract. A changed contract needs re-evaluation by its owner before execution. No dispatch here.

## 8. Verification

Recover the prior audit, decisions, ADR, plan or program and the original success evidence. Distinguish accepted objectives from proposals. If the baseline is incomplete, assess the current paths you can establish and leave unsupported comparisons unknown.

For each objective give two verdicts with current anchors.

- **Adoption.** Is the intended ownership, interface or migration present, partial, missing or unknown? Check all material callers, bypasses, old readers, retained mechanisms and temporary paths. Explain deviations, including valid alternatives.
- **Effectiveness.** Revisit the original incident or change pressure. Is it resolved, partial, persistent, regressed or unknown? Trace the invariant through actual owners. Check whether callers shed reasoning or it moved into adapters, helpers, tests or operations. Check relevant independent lifetimes, progress, compatibility and resource behavior. Identify evidence of new problems.

Compare original discriminating results with current evidence under equivalent conditions. Use only permitted non-mutating checks. Name any needed `experiment` rerun and what it would decide. Passing tests and closed tickets alone establish neither verdict. Report drift, residual risk, working architecture and gaps without repairing them.
