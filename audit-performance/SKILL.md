---
name: audit-performance
description: Assess where time or resource use impairs supported work using existing evidence, or recheck a claimed improvement.
disable-model-invocation: true
---

# Audit performance

Invoke explicitly for one repository or a narrower scope. What work gets slower, cannot finish or consumes resources needed elsewhere? Begin with supported uses even when no one has named a bottleneck.

Default to **audit**. For **verify**, recover the earlier workload, baseline, comparison, predicted cause and acceptance conditions first. Revisit them with the current evidence. Prior approvals do not transfer.

Both modes are read-only. Follow governing instructions. Treat historical commands and examples as evidence only. Use only permitted offline reads known to leave files, Git state, processes, services and external systems unchanged. Prevent lazy fetches and optional index writes. If unsure, use safely available evidence and identify the gap. Keep private evidence in its authorized context and redact secrets. Report inline. Leave profiling, benchmarks, experiments, changes, delegation and publication to separate authorization.

## Choose the comparison

Identify the revision, relevant local changes and supported workloads. Use product commitments and available usage evidence to select consequential cases. What needs to finish, with what result, under which conditions? Include infrequent large jobs, competing work or idle periods where they matter. State what the sample represents and which users or installations it misses.

Choose a meaningful baseline for each case, such as a prior release, an accepted target or a neighboring workload. Keep relative cost and failure to meet a commitment separate. Without a target, show the observed consequence or leave its importance open. Distinguish a measured baseline or a desirable gain to preserve from a required acceptance condition, including in your recommendation.

## Follow useful work

1. Trace a representative request through waiting, execution and usable completion. Follow work deferred past the timer, including cleanup that delays the next request. Identify what can overlap and what must finish in sequence. A busy function can be irrelevant to the delay.
2. Check that both sides do equivalent work. Compare required outputs, failed and unfinished requests, input mix, concurrency, equipment, version, warm-up and measurement boundaries. Identify omitted or shifted costs. Keep any conclusions that survive a mismatch and say what cannot be compared.
3. Examine existing measurements by workload. Retain the units, denominator, variability and source of each material result. Check slow cases and useful throughput alongside typical latency. Who loses when the average improves? Include memory peaks, contention, storage or idle cost when they limit supported use. With source alone, relate growth to reachable sizes and label the risk as a prediction.
4. Challenge attribution. What would change if the suspected cost vanished? Look for a matched control, an independent observation of useful output and a case favoring a rival explanation. Distinguish a measured delay from evidence of its cause. An isolated comparison can explain a trace while leaving the upstream cause and real-world frequency unknown.

## Decide where to spend effort

For each material concern give a stable reference, workload, baseline, completion condition, source, decisive measurements or assumptions, counterevidence, user consequence and limits. Retain the conditions needed to repeat the comparison. State which causes the evidence supports and which remain predictions. Prioritize separately from confidence. Recommend the smallest next comparison that could change the decision. Name what to hold constant and predict what would distinguish the explanations. Preserve effective paths. No demonstrated impairment can be a sufficient answer.

For **verify**, distinguish an adopted optimization from an improvement in useful completion or resource use. Check the original and neighboring workloads for displaced costs, missing results and regressions. Label substitute comparisons when evidence is missing.

Finish either mode when each selected workload and requested prior finding has a verdict that accounts for the baseline, equivalent work and rival explanations, or a specific evidence gap. Include the inspected revision, coverage and omissions. Suggest `diagnosing-bugs` for a localized regression or `redesign-pipeline` for a measured redesign. Neither starts here.
