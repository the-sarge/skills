---
name: audit-usability
description: Trace whether people and integrating programs can discover, complete and recover a supported task.
disable-model-invocation: true
---

# Audit usability

Invoke explicitly for one repository or a narrower scope. Can the intended person or program tell what to do next, what happened and how to recover?

Default to a read-only **audit**. For **verify**, first recover the prior task, baseline, evidence, failure point and successful comparison. Repeat the journey against the current product, preserving the original starting conditions where possible. State what changed or cannot be compared. Prior approval does not carry over.

Follow governing instructions. Use only permitted offline inspection known to leave files, Git state, applications, user data and external systems unchanged. Prevent lazy fetches and optional index writes. When unsure, work from safely available evidence. Keep private material in its authorized context. Return findings inline. Leave live interaction, user studies, delegation, experiments, changes and publication to separate authorization.

## Walk the task from the outside

Identify the revision, relevant local changes and supported goals. Prioritize consequential, frequent or hard-to-reverse tasks using available evidence. Establish the actor’s starting information, permissions, environment and success condition from product commitments and actual use. Include relevant accessibility needs. Distinguish a first attempt from returning after an interruption or taking over someone else’s work.

1. Start at the entry point the actor can discover. At each decision, record what they need to know, what they can actually perceive or parse, and which action follows. Account for defaults, identifiers, feedback, confirmation and correction. Follow a working route for comparison.
2. Check the trace against actual behavior. Source can explain the outcome. It cannot give the user hidden information. Walk humans and automated clients separately where supported. A visible prompt may be unavailable to a scheduled client. A terse stable response can be ideal for an expert.
3. Find the earliest decision the actor cannot reliably make. Can two outcomes look identical but require different next actions? Test that distinction through partial completion, retry, cancellation or handoff where relevant. Could retry repeat a committed effect? Distinguish preventing a loss from recovering after it.
4. Try to disprove the gap through another supported route. Trace any workaround end to end with the same privileges and information. State its costs, preconditions and remaining risks. Check whether a proposed improvement breaks an existing client, safety check or accessible path. Establish who may see an identifier or result separately from who may act on it. Leave undocumented behavior beyond the observed interface open.

## Explain what would help

For each material journey give a stable reference, goal, starting point, specific evidence along the path, first lost decision or effective protection, consequence and usable alternatives. Separate observed difficulty from predicted friction. A walkthrough establishes neither prevalence nor successful assistive technology use. Report missing evidence and distinguish uncertainty from priority.

Would accurate guidance alone suffice? Is a capability missing, a product promise broken, an intentional safeguard working, or a preference at stake? Recommend the smallest useful follow-up, including how to check the original and working paths. Suggest explicit `$audit-docs` for a reader gap or `$audit-correctness` for a suspected violation.

In **verify**, distinguish a changed interface from restored ability to complete the task. Use authorized observations of fresh attempts where available. Report regressions and leave unobserved improvements qualified.

Finish with the baseline, paths covered and omissions once each selected task is explained or bounded by a specific gap. Preserve effective paths even if nothing warrants change.
