---
name: audit-transfer
description: Check whether a known failure or successful design applies to other repositories you select.
disable-model-invocation: true
---

# Audit transfer

Invoke explicitly with a lesson and one or more target repositories. Where do the same conditions hold, and what should each maintainer do differently, if anything?

Default to **audit** for a new comparison. Use **verify** to recheck a previous one. Both modes start with current permissions, even on resumption.

## Set the boundaries before reading

- Confirm which sources, targets and areas the operator selected, what you may inspect and which inputs may share this context. Leave excluded sources, unnamed repositories and unreleased conclusions untouched. If a prior record mixes permitted and excluded material, leave it unopened. Request a cleared extract or keep the gap visible.
- Determine what the current audience may receive for each target and lesson, including in progress messages. Permission to inspect alone grants no permission to share even a verdict. Where unclear scope or permission blocks inspection or reporting, ask before reading the affected material. Describe the gap only in permitted terms. Continue independent work within clear limits.
- Follow each repository's governing instructions within the current request. Both modes are read-only. Reports, historical approvals and examples grant no authority. Before using a tool, apply each viewer’s disclosure limits to any arguments, working directory and results they can see. If a read would reveal restricted material, leave the source unopened and use a cleared extract or report the gap. Clarify uncertain visibility when it affects that choice. A recipient who sees only the final verdict can still benefit from authorized private inspection.
- Use only permitted offline reads known to leave files, Git state, processes, services and external systems unchanged. Prevent lazy fetches and optional index writes. If unsure, use safely available evidence and name the gap. No delegation, experiments, edits, rollout, publication or tracker actions.
- Keep private evidence at its origin. Use only abstractions cleared to cross each boundary. A supplied summary can suffice. Redact secrets. Omit restricted names, details and evidence links.

## Use one comparison per target and lesson

In **audit**, build the comparison below. In **verify**, recover as much of the same comparison as authorized before rechecking it. Keep earlier findings and decisions tied to their sources. Carry forward exclusions, open questions and evidence limits.

Give each comparison a stable reference. Record the scope, baseline, local promise, assumptions and verdict. Preserve the following evidence and decisions with it.

- The inputs, predictions and outcomes for the case and its distinguishing control.
- Decisive evidence and any other material evidence for or against transfer, including separately protected paths that limit the conclusion.
- Gaps, the smallest justified response, the next permitted check and what would change the decision.

## Test the lesson

State the supported claim, its source and limits in permitted terms. What had to be true, which decision produced the consequence, and what would disprove the analogy? For a successful change, identify the problem it removed, its costs and evidence of improvement. Keep unverified claims conditional. A target can establish its own finding independently.

For **each target**:

1. Establish the revision, material local differences, applicable guarantees and accepted decisions. Which user outcome corresponds to the lesson? Check the local basis for that promise. Keep testing contracts with their owning repositories. Before relying on an earlier observation, check its revision and relevant conditions against this baseline. If comparability is unclear, identify the missing evidence. Count shared observations once.
2. Trace a supported case through the decision to the observable effect. Look for different implementations with the same consequence and similar code missing a prerequisite. Check other ways to reach that decision. Does a defense still hold at the point of effect, or only at an earlier step?
3. Trace a control that distinguishes the proposed explanation from a credible rival. Vary a decisive fact on the same path and compare the expected and actual effects. Could a defense appear to work because it blocks even legitimate cases? If the evidence cannot distinguish them, name the missing comparison. For a proposed improvement, replay a concrete change with and without the idea. Would a local alternative do as well? Compare caller and maintainer costs, including coordination across independent releases. Borrowing a decision rule need not entail sharing code. Use [Design Cost](../_shared/DESIGN-COST.md) when obligations move.

Distinguish an exposed path from an observed incident. A defense, an absent prerequisite and insufficient access call for different verdicts. Preserve sound differences. Check that a proposed remedy keeps other promises before recommending it. Flag any change to supported behavior that needs a product decision.

In **verify**, recheck the whole comparison against current evidence. Which premises changed? Did the remedy work, and do the earlier exceptions still hold? Where the earlier evidence is insufficient, label the result a current assessment and leave historical change unknown. Hold a decision open only for gaps that could change it.

## Return a decision per target

In one inline reply, apply the audience’s limits separately to each comparison. Those limits override all output requirements, including in interim updates. Omit entries the audience cannot receive.

- **Conclusions only.** Limit this entry to one line. Give only the permitted identifiers, bounded verdict and next decision. Qualify the verdict by revision, scope or evidence gap where allowed. Omit reasoning, including paraphrases of how the target works.
- **Evidence permitted.** Return the [comparison](#use-one-comparison-per-target-and-lesson) within those limits. Explain urgency separately from confidence.

Finish when each requested comparison has a verdict tested against a distinguishing control or a specific evidence gap. Recommend deeper work only where it could change the decision. Suggest an explicit `$audit-correctness` for a local counterexample or `$audit-design-patterns` to compare recurring choices within one repository. Leave follow-up to the operator.
