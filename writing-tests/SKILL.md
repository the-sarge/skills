---
name: writing-tests
description: Write effective, refactor-resilient, reliable tests. Use whenever creating, editing, or hardening unit, integration, regression, or characterization tests — standalone or alongside TDD — or when choosing test doubles, test shapes, or reliability fixtures.
---

# Writing Tests

Author tests that catch real regressions, survive behavior-preserving refactors, and stay reliable under concurrency and isolation. This skill applies the shared [portfolio testing standard](../_shared/TESTING-STANDARD.md) at authoring time — standalone for characterization, regression, or suite-hardening work, or paired with the `tdd` skill when working red → green.

## Before writing

1. **Discover local contracts and vocabulary.** Check `GLOSSARY.md`, relevant ADRs, and any repository testing contract via the [testing-contract discovery rule](../_shared/REVIEW-LOOP.md#testing-contracts); proceed normally when none exists. Identify the repository's existing test runner, focused test invocation, and test helpers before creating anything new.
2. **Confirm the seam and test shape.** Target the public boundary where callers observe behavior. Choose the right shape for the contract: focused example test for a single rule, table-driven matrix with literal `want` values for multi-case contracts, focused integration check when boundary wiring is the risk, or load `property-based-testing` when the code has an algebraic shape (roundtrip, inverse, oracle, idempotence, or invariant).
3. **Pass the pre-write gate.** For every test you plan to add:
   - **Name the break:** identify the concrete production bug or violated guarantee that must make this test fail. Redesign around observable behavior if only an intentional constant, wording, or internal structure change can fail it.
   - **Exercise the real thing:** prefer real local collaborators (temp dirs, in-memory stores, ephemeral ports), then small contract-faithful fakes, then mocks strictly at system boundaries. Keep internal collaborators real and inspect every side effect of a dependency before replacing it.
   - **Check practicality:** if testing at this seam forces brittle mocks, heavy unrelated harness churn, or timing hacks, skip the bad unit test and use the closest real executable verification instead.

## While writing

- **Keep expectations independent.** Use hand-derived literals, worked examples, or known specs — never compute expected values with the code under test or its helpers.
- **Assert contract outcomes clearly.** Check specific return values, observable state transitions, or error classes rather than loose non-nil checks or brittle raw text dumps. Keep test-only cleanup and inspection helpers in test utilities, never as methods or hooks on production types.
- **Mirror complete real shapes.** When a system-boundary double returns structured data, populate the full realistic shape and give distinct branches (success, error, malformed) distinct fixtures so the wrong branch cannot satisfy the expectation.
- **Build reliability in upfront.** Apply the [nine reliability areas](../_shared/TESTING-STANDARD.md#the-nine-reliability-areas) as you write rather than waiting for review:
  - Witness the real event or state transition before asserting, cancelling, or claiming something did not happen.
  - Separate deliberate promised-deadline tests (with prerequisites held) from racy sleeps; use deterministic virtual clocks where the repo provides them.
  - Keep fixture IDs, keys, paths, and ephemeral ports distinct; isolate temp roots, environment variables, package hooks, and global overrides across their full lifetime.
  - Join spawned workers and close listeners cleanly on the test lifecycle boundary so teardown never races in-flight work or masks the first actionable failure.
- **Keep simple cases concise.** Reserve detailed premise notes (required condition, establishing event, legal alternative outcomes, and failing regression) for **sensitive assertions** where timing, ordering, shared state, overrides, or product guarantees affect the verdict.

## Before finishing

1. **Run the mutation check.** Mentally mutate the production code you are protecting — wrong constant or argument, wrong branch, missing state change or side effect, empty/default return, missing validation on zero/empty/nil/unauthorized/malformed input — and confirm a test catches each realistic break.
2. **Run focused verification.** Execute the narrowest test command that runs your new or changed tests (plus the race detector or static check when the repository uses it and the seam warrants it).
3. **Report concrete evidence.** For bug fixes and TDD cycles, name the failing-before test or executable check and the failure it produced alongside the passing-after run; if failing-before evidence could not be demonstrated, state why and name the closest verification used instead.

**Complete when:** every new or edited test names a concrete break, derives expectations independently, exercises real collaborators or faithful boundary doubles with zero test-only production pollution, upholds the applicable reliability areas, passes the mental mutation check, and has observed local verification output.
