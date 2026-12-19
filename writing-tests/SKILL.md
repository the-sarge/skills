---
name: writing-tests
description: Write effective, refactor-resilient, reliable tests. Use whenever creating, editing, or hardening unit, integration, regression, or characterization tests — standalone or alongside TDD — or when choosing test doubles, test shapes, or reliability fixtures.
---

# Writing Tests

Author tests that catch real regressions, survive behavior-preserving refactors, and stay reliable under concurrency and isolation — standalone for characterization, regression, or suite-hardening work, or paired with the `tdd` skill when working red → green.

Read [../_shared/TESTING-STANDARD.md](../_shared/TESTING-STANDARD.md) before authoring tests. Both **Test design and value** (all six rules) and **The nine reliability areas** apply upfront as you write, not only during review or audit.

## Authoring workflow

1. **Discover local contracts, vocabulary, and tooling.** Check `GLOSSARY.md`, relevant ADRs, and any repository testing contract via the [testing-contract discovery rule](../_shared/REVIEW-LOOP.md#testing-contracts); proceed normally when none exists. Identify the repository's existing test runner, focused test invocation, and shared test helpers before adding anything new.
2. **Choose seam and test shape.** Target the public boundary where callers observe behavior, then apply **Case selection and test shape** from [../_shared/TESTING-STANDARD.md](../_shared/TESTING-STANDARD.md#test-design-and-value) — loading `property-based-testing` when the code has an algebraic shape (and confirming with the user before introducing a new PBT dependency).
3. **Pass the pre-write gate.** Before writing each test body, apply **Name the break**, **Exercise the real thing**, and **No test is better than a bad test** from [../_shared/TESTING-STANDARD.md](../_shared/TESTING-STANDARD.md#test-design-and-value). When an invoking workflow supplies pre-agreed seams, follow [../_shared/IMPLEMENTATION-PRACTICES.md](../_shared/IMPLEMENTATION-PRACTICES.md#tdd-handoff) before skipping or changing a planned seam.
4. **Write with upfront reliability and concise notes.** Apply **Independent expectations and diagnostic assertions** and all **nine reliability areas** from [../_shared/TESTING-STANDARD.md](../_shared/TESTING-STANDARD.md) directly in setup, assertions, and teardown. Keep simple cases concise; write explicit premise notes (required condition, establishing event, legal alternative outcomes, and failing regression) only for sensitive assertions per [../_shared/IMPLEMENTATION-PRACTICES.md](../_shared/IMPLEMENTATION-PRACTICES.md#tdd-handoff).
5. **Run the mutation check and focused verification.** Complete the **Pre-finish mutation check** from [../_shared/TESTING-STANDARD.md](../_shared/TESTING-STANDARD.md#test-design-and-value). When the test is locally runnable and due at the current stage, run the narrowest local command that exercises your new or changed tests (plus the race detector or static check where the repository uses it and the seam warrants it). When the approved validation schedule assigns execution to another stage or platform (such as hosted CI), record the limitation, pending check, and responsible stage without claiming a pass or waiving certification.
6. **Report concrete evidence.** For bug fixes and TDD cycles, name the failing-before test or executable check and the failure it produced alongside the passing-after run; if failing-before evidence could not be demonstrated, state why and name the closest executable verification used instead.

**Complete when:** every new or edited test satisfies both halves of [../_shared/TESTING-STANDARD.md](../_shared/TESTING-STANDARD.md), passes the mental mutation check, respects any workflow seam agreement and repository testing contract, and has either observed local verification output (where runnable and due) or an explicitly recorded pending validation stage with its limitation and responsible owner.
