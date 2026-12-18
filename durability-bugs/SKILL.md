---
name: durability-bugs
description: Diagnose and plan fixes for cross-layer durability bugs when acknowledged work disappears, retries duplicate effects, or reported status disagrees with what survives a restart.
---

# Cross-layer durability bugs

Follow the same operation from the caller through storage and recovery to the reported outcome. Name the guarantee the caller relies on and the point at which it takes effect.

## Locate the failure

When the symptom could originate in different layers, [test the assumption that changes the fix](../_shared/DESIGN-COST.md#experiment-before-debating).

- **A field disappears after an older client saves a record.** Round-trip a record containing the field through that client. Compare the stored record before and after the save. If the field survives, trace the reader. If it disappears, compare what the client sent with what the server received for that same save. If you cannot observe receipt, leave it unresolved.
- **After restart the dashboard shows two deliveries for one job.** Count deliveries at the receiver. If it saw one, check reporting. If it saw two, match them to dispatch attempts for that job and establish when each began. Leave unobserved timing or write outcomes open.
  - If both attempts began after restart, inspect recovery claims and dispatch. If both began before restart, trace the original dispatch.
  - For a pre-restart attempt retried after restart, reproduce the failure and read the completion marker through a fresh connection before recovery starts. If present, check how recovery reads and uses it.
  - If the marker is absent, trace the earlier attempt. If the sender stopped before writing, check how recovery handles an unknown delivery outcome. A failed write calls for inspecting the write and error handling. A confirmed durable write calls for checking preservation.

## Plan independent PRs

When planning the fix, propose a separate PR for each broken guarantee. Leave guarantees that already hold intact. For each PR, name the module that owns the guarantee and the regression test that demonstrates it even if no later PR ships.

| Concern | Example observation |
| --- | --- |
| Preservation | A failed replacement leaves the last good copy usable. |
| Durable representation | A fresh reader reconstructs the required fact from committed state and handles supported older records. |
| Recovery behavior | Restart or retry takes the promised action without losing or repeating a completed effect. |
| Reporting | The caller sees success only when confirmed and an unknown outcome when confirmation is lost. |

Order PRs only where one needs a guarantee another supplies. If a split would leave an unused format or an unsafe intermediate state, name the obligation and keep the smallest complete behavior together. A write that promises restart safety includes the recovery needed to honor it.

## Review the design before coding

For the guarantees this PR owns or must preserve, walk through a crash just before the write becomes durable and a lost reply just afterward. What survives, what will a retry do, and what can the caller truthfully report?

Summarize the verdict in a few lines in the existing plan or preflight. During planning, revise a proposed split that fails the walkthrough. For an approved slice, keep the accepted boundary and follow the workflow's decision path for any contradiction.
