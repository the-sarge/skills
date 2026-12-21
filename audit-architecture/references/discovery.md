# From pressure to findings

## 1. Inventory

Map intended behavior beside the implemented path. Start from public entry points, accepted decisions, dependency contracts, tests, operational constraints and active plans. Distinguish shipped behavior from drafts and work in progress. For a large scope identify major areas first, then prioritize consequential seams, repeated change and reported difficulties. Include a working path for comparison.

Follow a representative caller through construction, execution, failure, cleanup and recovery as applicable. At each consequential step name the decision, module, state owner, execution context, facts available, interface promise and observable result. Mark changes of owner, lifetime, representation, resources and external effects. Cite revision-relative paths and symbols or lines. Show where intent and implementation diverge and which areas remain unmapped.

## 2. Discover pressure

Look beyond current defects. Inspect relevant local history for co-changes, reverted fixes, repeated compensations, expanding flags or callbacks and hard-to-construct tests. Where authorized and useful, consult review resolutions, issues, incidents, journals, earlier assessments, experiments and supplied sessions. Read selectively around decisions and failed attempts. Treat churn, size, agent agreement and similarity as leads.

For each incident capture its source and revision, task, constraint, sticking point, attempted solution, consequence and resolution. Separate independent observations from repeated accounts of one event. Reconcile each historical path with current code. A past failure may be fixed while the same decision still burdens every new caller.

Compare incidents side by side. Which precise invariant, decision owner or missing owner, and causal mechanism explain each path? Would correcting that mechanism address them together? Group only supported matches. Keep related pressures visible even when their causes differ. Search for other consumers of the same decision, including differently named paths and successful counterexamples. Distinguish what you searched from what you actually traced.

## 3. Challenge independently

Challenge the diagnosis yourself by default. If independent reviewers are authorized and useful, give each a fresh context and a distinct read-only question about the same pinned evidence. One might check which guarantee applies, another seek a reachable counterexample. Collect their reports separately before comparing the evidence.

For each material candidate, construct the strongest competing explanation before judging it. Try a misunderstood contract, local defect, missing product choice, essential complexity, or a mechanism that could simply disappear. Seek a reachable case that would falsify the leading diagnosis. If none surfaces, report the challenge attempted. Even a confirmed mechanism may explain only part of an incident. Keep unexplained observations open. Ask whether a local correction leaves the same reasoning distributed. Check earlier rejections, changed premises and overlapping programs. Preserve substantive disagreement and corrections. Consensus adds no missing evidence.

For each material finding cite the applicable guarantee and say whether the behavior violates it or remains permitted. If the guarantee is unclear, leave that judgment open. Describe any gap to a stronger target separately, identifying whether it is proposed or agreed. Correct behavior may reflect an accepted trade-off or still admit simplification. Keep this assessment independent of evidence strength, priority and disposition.

Rank by demonstrated consequence, exposure, recurring engineering cost and confidence. Explain the ordering. For each finding give a stable handle for follow-up, evidence status, invariant, path, consequence, counterevidence, disposition and next check or reconsideration trigger. Distinguish a confirmed mechanism from a claim that restructuring is necessary. Identify architecture worth preserving. State sampling, inaccessible sources and in-scope blind spots separately from exclusions. Stop an ordinary audit here.
