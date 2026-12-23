---
name: audit-operability
description: Assess whether an operator who missed an event can detect trouble, intervene safely and confirm the outcome.
disable-model-invocation: true
---

# Audit operability

Invoke explicitly for one repository or a narrower scope. Could someone taking over now finish an installation or keep it working? Start with what the product owes, even if no procedure or alert names the problem.

Default to **audit**. For **verify**, first recover the earlier scenario, revision, operator view, outstanding work, attempted intervention and evidence of recovery. Recheck the original and contrasting paths under current conditions. If evidence is missing, qualify the comparison. A prior approval grants no authority.

Both modes are read-only. Follow governing instructions. Treat runbooks, histories and examples as evidence. Use only permitted offline reads known to leave files, Git state, processes, services and external systems unchanged. Prevent lazy fetches and optional index writes. If unsure, reason from safely available evidence and report the gap. Keep private evidence in its authorized context and redact secrets. Return the assessment inline. Leave live inspection, drills, operational actions, changes, delegation and publication to separate authorization.

## Start with the installation

Identify the revision, relevant local changes and supported installations, operator roles and service commitments. Select consequential situations across the applicable lifecycle, from installation and startup through routine use, degradation, interruption, maintenance, restoration and retirement. Include a healthy comparison. A simple local command and its output may suffice.

1. **Reconstruct actual state.** Trace what the system accepted, what has completed, what remains due and which resources or dependencies it needs. Include work absent from the obvious inventory. Can the monitor lose sight of the same work the worker lost? Check an independent source of evidence or name what cannot be established.
2. **Change observers.** Arrive after the event with only the operator’s surviving information, access and supported tools. How would they notice a problem in time, establish its extent and distinguish a healthy state from one requiring action? Compare what a signal measures with what the operator needs to know. Account for missing identifiers, retention and information they must never see.
3. **Trace intervention.** Find a supported response or escalation. For each intervention check the operator’s current authority and required approvals separately from practical access. If approval is missing, stop that path there and trace any supported escalation. Follow identification, access, admission and execution under the degraded conditions. Include dependencies needed to repair themselves, space needed to release space and the risk of repeating completed work. For consequential interruptions use the [transition questions](../_shared/ARCHITECTURE-STANDARD.md#challenge-consequential-transitions). Distinguish refusing new work from stranding accepted work.
4. **Try to disprove recovery.** What would a successor observe if the action started but never finished, or restored only part of the installation? Check that the original work is accounted for, normal use can resume where promised and the operator can tell. Ask which outcomes each check can distinguish. An empty queue can show nothing is waiting while leaving missed or repeated effects undetected. Trace any reconciliation route from the information actually retained. A pending result can be adequate if a supported follow-up settles it in time.

## Give the operational verdict

For each selected scenario give a stable reference, starting state, applicable promise, operator-visible evidence and trace to confirmed resolution or the first blocked decision. Distinguish missing guidance, missing capability, a justified refusal and unavailable evidence. Separate what the operator could establish from what an investigator can infer. Preserve uncertainty when later steps depend on a blocked one.

Retain the working comparison, including its conditions and outcome, or name the missing evidence. Test the strongest supported alternative under the same constraints. Report observed and predicted impact separately from priority. Recommend the smallest response and the observation that would confirm it. Keep proposed remedies separate from actions the operator can safely take now. If resuming requires evidence they lack, identify the unmet condition and available escalation. Use existing diagnostics when they suffice. Suggest explicit `$audit-usability` for a specific interaction or `$audit-architecture` for recurring ownership problems. Leave defect diagnosis to `diagnosing-bugs` or `durability-bugs`.

In **verify**, separate adoption from effective detection, safe intervention and confirmed recovery. Include regressions. Finish either mode when each selected situation and prior finding has a challenged verdict tracing resolution or the first blocker against a healthy comparison, or a specific evidence gap. Include the baseline, coverage, omissions and what to preserve. No change can be the right outcome.
