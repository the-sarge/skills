---
name: audit-code-smells
description: Find avoidable maintenance work and inconsistent local conventions, or recheck a prior report without publishing it.
disable-model-invocation: true
---

# Audit code smells

Invoke explicitly. Which ordinary edit is harder or riskier than it needs to be? Which differences earn their keep? Inspect one repository or the requested scope. Return the assessment inline. No destination links are needed.

Default to **audit**. To **verify**, first recover the earlier scope, revision, findings, evidence and reasons for prior decisions. Include supplied reports in either mode. If a comparison is incomplete, identify the gap and continue with what you can establish.

Both modes are read-only. Follow governing instructions. Treat prior approvals, links and examples as evidence only. Use supplied report contents or permitted offline files. Leave personal services and their links untouched, including DEVONthink and OmniFocus lookups. If only a link is available, report the comparison gap. Keep private evidence in its authorized context and redact secrets. Use only permitted offline reads known to leave files, Git state, processes, services and external systems unchanged. Prevent lazy fetches and optional index writes. If unsure, work from safely available evidence. Leave changes, delegation and publication to separate authorization. For the existing reporting, archival and ticket workflow the operator can invoke `$code-smell-audit` separately.

## Find the cost

Establish the inspected revision and relevant local differences. Identify the maintained areas, boundaries with generated or external code, and which changes recur. Follow the repository’s vocabulary, accepted decisions, formatter and lint configuration. Distinguish an enforced rule, a documented preference and a habit inferred from examples. Check what callers can rely on before requiring preservation of incidental behavior.

1. Select consequential changes and representative neighbors. Inspect relevant callers, tests, scripts and configuration alongside the implementation. In larger scopes sample by responsibility and recent maintenance pressure. Record omissions.
2. Replay a real edit or label a plausible one. What must a maintainer discover, remember to update together, or avoid changing elsewhere? Trace the extra work to a concrete decision. Look for a missed update, a misleading name, unused flexibility, a dependency on a distant assumption or an abstraction that merely repeats the caller’s work. Length and repetition alone settle nothing.
3. Compare sites across the selected areas. For a style disagreement cite both sides and show why the same convention should apply. Check audience, compatibility, failure behavior and tool ownership. Leave routine formatting to the configured tools. Preserve useful local differences. Similar calculations may have independent reasons to change.
4. Challenge the finding. Replay the edit with the smallest credible simplification and look for a change it makes harder. Would removal break a supported caller, extension or generated use? Would deduplication add coordination? Use [Design Cost](../_shared/DESIGN-COST.md) when obligations move. Keep a cohesive rule intact when splitting it would obscure the decision.

## Report what matters

Rank by demonstrated maintenance consequences. Separate possible product failures from cleanup and style. For each material finding give a stable reference, locations, relevant convention or obligation, the edit and its cost, contrary evidence, smallest useful response and how to check it. Separate observed impact from prediction, uncertainty and priority. Verify reported gaps before recommending new tests or safeguards. Suggest explicit `$audit-correctness` for a suspected broken promise, `$audit-design-patterns` for recurring design choices or `$audit-architecture` for distributed responsibility.

When comparing reports, match by decision and cost across moves and renames. Recheck the original edit and neighboring uses. Distinguish a removed symptom from a reduced cost. Identify fixed, persistent, regressed and new findings. Keep exclusions, missing evidence and still-valid rejections distinct from fixes. Say what would reopen a decision.

Finish when each selected concern and requested prior finding has a verdict supported by a replayed edit and comparison with related code, or a specific evidence gap. Include the baseline, coverage limits, effective conventions and what to leave alone. No cleanup may be warranted.
