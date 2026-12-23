---
name: audit-correctness
description: Find counterexamples to a product’s guarantees in existing behavior or recheck prior findings.
disable-model-invocation: true
---

# Audit correctness

Invoke explicitly. What supported input or sequence of actions makes the product break a promise? Start with the current product even without an incident, test failure or diff. A local calculation in an otherwise sound design can be the entire finding.

Default to **audit**. For **verify**, [recover the prior claim](#verify-a-finding) first. Both modes are read-only. Work in one repository within the requested scope. Follow governing instructions. Treat source material and historical approvals as evidence only. Keep private evidence in its authorized context and redact secrets.

Use only permitted, bounded offline reads and checks known to leave files, Git state, services, processes under test and external state unchanged, including setup, caches and teardown. For Git reads, prevent lazy fetches and optional index writes (for example, `git --no-lazy-fetch --no-optional-locks`). When unsure, trace from safely available evidence and name the gap. Return the report inline. Leave reproduction requiring writes, implementation, delegation and publication to separate authorization.

## Choose what to challenge

Establish the baseline from the inspected revision and relevant local changes. Distinguish committed behavior from any differences in the working tree. Map supported operations and their promised results, including effects on other people or subsequent calls. For a large scope prioritize consequences, exposure and gaps in existing evidence. Name what you set aside.

Establish what governs each operation for this version, caller and input domain. Consult accepted decisions, public contracts, glossary and applicable dependency guarantees. Show how an implied obligation follows. Distinguish a promise to reject an input from silence about unsupported inputs. A test, a draft, a documentation discrepancy or the implementation alone cannot settle disputed intent.

## Derive expectations, then try to break them

1. **Predict independently.** Before tracing the deciding code, state what must happen, what must stay unchanged and what may vary. If you have already seen the code, ground the prediction in independent evidence. Where plausible readings differ, test what they still require in common. Withhold only the verdicts that depend on an unsettled choice.
2. **Choose revealing cases.** Find neighboring legal cases that must differ and different histories that must give equivalent results. Vary a decisive fact while holding others fixed. Try exact boundaries, omitted versus explicit values, alternate representations, or several individually valid actions whose combined effect is constrained. Use a simple independent calculation or a relationship the contract requires. For example, if importing a batch promises sequential behavior, compare its effects with applying those same rows one at a time.
3. **Trace both ways.** Follow each expected outcome from supported entry to observable result. Account for missing actions even when nothing in the code mentions them. Independently inspect decisions, conversions, defaults, early returns and side effects. Which promised distinctions disappear? Which unexpected distinctions reach a caller? Include later reads and partial failures. For interruption or competing actions, use the relevant [transition questions](../_shared/ARCHITECTURE-STANDARD.md#challenge-consequential-transitions).
4. **Try to disprove the failure.** Reduce it to a small reachable history. Check upstream guards, type constraints, ordering, permitted variation, downstream repairs and the actual deciding consumer. An impossible helper input is no counterexample. Compare a nearby control and explain why its result differs or why both fail. When relying on a test, check its prerequisites and independent observations against the repository’s testing contract and the [testing standard](../_shared/TESTING-STANDARD.md).
5. **Follow the obligation.** Locate other in-scope paths that can decide, bypass or omit the same outcome, including paths with different names. Trace material differences now. A working entry point, a confirmed example or a blocked path leaves the others open. Group by causal mechanism while preserving distinct effects and valid exceptions.

## Return a bounded verdict

Lead with the highest-consequence findings. Give each a stable identifier, the guarantee and its source, decisive code, counterevidence and the established consequence for the caller or product. Preserve the starting conditions, inputs or actions and expected and actual results for both the counterexample and its control. Name any missing comparison. Explain separately when evidence misleads, such as a passing test that repeats the implementation’s mistake. State whether the result was traced statically, observed in existing evidence or reproduced during this audit. Bound the claim to the last established effect. For example, a skipped check alone cannot establish that the whole run succeeded.

- **Confirmed violation** requires an applicable guarantee and a reachable outcome outside what it permits.
- **Suspected risk** has a plausible mechanism. Identify the missing link and the smallest check that would settle it.
- **Unknown** lacks enough evidence to judge. If behavior is clear but intent is disputed, give the conditional verdicts and the decision needed.

Separate permitted surprises and proposed stronger guarantees from defects. Distinguish severity from certainty. Recommend the narrowest follow-up without starting it. Options include `diagnosing-bugs` for focused diagnosis, `durability-bugs` for survival across restarts, and explicit `$audit-tests`, `$audit-docs` or `$audit-architecture` for test quality, guidance or structural questions.

In either mode, finish when each selected obligation has a prediction, a contrasting case and a trace to the outcome, or an explicit gap where that comparison is impossible. Resolve or bound each material lead. Include the baseline, checks, effective protections, where you searched, which paths you traced and what remains unexamined. “No counterexample found” within those bounds is a successful result.

## Verify a finding

For each requested finding recover its identifier, baseline, guarantee, counterexample, control and unresolved paths. For that finding, [establish the current baseline and governing guarantee](#choose-what-to-challenge) and compare them with the originals. Then [derive expectations and trace](#derive-expectations-then-try-to-break-them) the original pair, alternate paths and newly reachable outcomes. If prior evidence is missing, label any substitute comparison and limit historical claims accordingly.

[Report the verdict](#return-a-bounded-verdict) for each finding. Distinguish what is fixed, persists, regressed or remains unknown. Separate a changed guarantee from a corrected implementation. A changed line or green test alone cannot establish effectiveness.
