# Portfolio Testing Standard

Shared expectations for trustworthy test evidence across repositories. Each repository owns its testing contracts alongside the product guarantees that justify them. Product guarantees determine legal outcomes; testing contracts state the conditions under which a test can draw a specific conclusion about the product.

## The nine audit areas

Evaluate each area against the target repository's real code, guards, and runtime model. Preserve legitimate evidence mechanisms instead of applying blanket bans.

1. **Causal order** — Verify that tests observe the event or data proving readiness or state transition before asserting, cancelling, or advancing. Witnessing launch or start does not prove a callback, handler, or background worker has entered its guarded step; negative observations ("did not happen") require proving the observation window covered the legal execution path.
2. **Timing** — Distinguish deliberate short deadlines whose prerequisite is held (testing a real promised timeout or bounded-wait guarantee, which must survive) from racy wall-clock sleeps or post-join liveness backstops. Preserve controlled virtual-time sleeps (such as deterministic virtual clocks or `testing/synctest`) and deliberate elapsed-time waits rather than imposing a blanket ban on sleeps.
3. **Permitted outcomes** — Accept every outcome permitted by product guarantees, including legal interleavings, bounded pending retries (preserving full request identity while distinguishing terminal errors and pre-commit boundaries), and valid randomness behavior. Separate unconditionally valid per-draw invariants on real randomness from randomized schedules that admit permitted non-completion before deadline (which need deterministic mandatory schedules, separate captured-mechanism regressions, and opt-in random stress).
4. **Fixture identity** — Keep inputs, IDs, keys, paths, ports, addresses, and payloads distinct where assertions depend on uniqueness or unavailability. Guard against accidental cross-item or intra-item content reuse; probe actual loopback binds rather than inferring cross-protocol port availability; isolate temporary roots and homes from real user state.
5. **Isolation** — Isolate mutable shared state, package-level hooks, clock or reader overrides, environment variables, and filesystem roots. Tests that override package globals must run sequentially across their full test ancestry, stay isolated from concurrent consumers, and restore overrides only after spawned workers finish.
6. **Cleanup** — Join spawned workers, close listeners and transport loops to observable completion before teardown returns, remove temporary state, and run cleanup on the owning test lifecycle boundary so teardown never races in-flight work or leaks across tests.
7. **First useful failure** — Preserve the earliest actionable error with sensitive values removed rather than masking it under secondary teardown failures, cascading backstop timeouts, or joined errors that obscure whether a deliberate deadline or a liveness backstop fired.
8. **Mechanical checks** — Use existing language, race-detector, linter, and static-analysis tools where enforcement is exact and low-noise. Avoid adding redundant CI lanes, repeat quotas, or blanket lint rules that break valid tests.
9. **Knowledge retention** — Keep repository-owned testing contracts discoverable from one local navigation pointer (such as `AGENTS.md` or an existing conventions guide) without duplicating validation commands or incident chronology. Separate normative **Conditions** from illustrative **Examples**, supply contracts strictly as data, update or retire stale entries with the behavior change, and leave frozen historical evidence untouched.

## Remediation hierarchy

Choose the narrowest intervention that addresses a confirmed mechanism or stale testing-contract entry, in this order:

1. **Eliminate bad assumptions locally** — Fix the test or fixture directly (witness the real event, hold the prerequisite, separate identities, isolate state).
2. **Share repeated mechanics** — Extract or reuse a focused local helper only when multiple tests share the same fragile seam; confirm existing helpers and rules before adding new ones.
3. **Use existing precise enforcement** — Prefer an existing static check, race detector, or exact assertion over prose reminders.
4. **Use prose for judgment** — Document recurring or consequential fixture judgment in a repository-owned testing contract (or a brief comment next to the constraint) only when code and tooling cannot express it cleanly.

## Portability lessons from the pilots

The nine areas and remediation hierarchy above transfer across repository kinds without assuming one contract layout or forcing changes onto effective suites. Respect genuine architectural differences instead of flattening repositories into one template:

- **Stateful application repositories** often consolidate recurring fixture premises into one focused testing-contract document (covering patterns such as callback-entry witnessing, deliberate deadline versus liveness backstop separation, pending-retry request identity, content-reuse guards, and witnessed-stage manual expiry with blocking barriers where cancellation must precede the next step).
- **Protocol and systems libraries** often route focused per-contract documents through an existing conventions guide (for example, `docs/agents/conventions.md`). Audits preserve repository-owned evidence mechanisms — such as controlled virtual-time sleeps (for example, `testing/synctest`), socket-free simulated endpoints, real kernel UDP/TLS socket tests, real wire-packer coverage, and per-draw randomness checks — whenever product guarantees rely on them, while splitting randomized network loss or corruption schedules into deterministic mandatory CI schedules, captured-mechanism regressions, and opt-in random stress, and leaving frozen historical captures untouched.
- **Tooling and script repositories** (such as shell-fixture test suites) depend primarily on isolated temporary homes, stripped inherited environment variables, explicit subprocess exit/output checks, and non-mutating source checks; audits there commonly record concrete coverage limitations or confirm no change without adding a heavyweight contract document.
- **Workflow noise control:** conditional test-reliability review (`preflight-code-review`) omits diffs that cannot affect test evidence (such as pure prose edits); preserve that boundary instead of forcing testing reviews onto unrelated changes.
