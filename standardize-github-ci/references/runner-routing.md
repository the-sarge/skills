# Choosing a runner before allocation

Use this option for an existing required macOS or Windows lane when a small, independently required `ci-required` job can already identify changes that need only portable checks. Keep the primary job and the platform job parallel if the primary is slow. [Affected checks](affected-checks.md) save test execution time even when both jobs keep their original runners.

## Decide from measurements

Use the [attempt timing report](affected-checks.md#measure-first) on representative documentation, mixed and native changes. Record the work skipped inside Task separately from the runner allocation avoided. The routed lane still starts a runner and runs a real check. Count the cost and startup of its replacement, including setup. A job's wait from creation can omit time blocked by a dependency.

For two parallel jobs taking A and B seconds, compare the observed critical path with A + B on a native change and A + the lightweight job on a portable change. Count any existing dependency once. A terminal health check follows both paths. Measure ready PRs and merge groups separately. Measure the time between the prerequisite finishing and the next job starting so scheduling delays remain visible. Prefer a static runner if the estimated delay on normal changes outweighs the avoided platform starts, or if the target, checkout, credentials or setup cannot safely run on both machines.

## Apply the optional route

1. Start from [ci.yml](../assets/ci.yml) and merge [ci-routing.yml](../assets/ci-routing.yml) into its jobs. The example adds `ci-macos` to a single-job template. For an existing lane, retain its ID and merge only the routing fields, keeping its unconditional Task step, guard, checkout, toolchain and timeout. Only routed jobs and terminal `ci-health` may depend on a routing-enabled `ci-required`. Keep artifact uploads and downloads on separate static jobs. If an exchange must use `ci-required` as its source, retain static runners instead of adopting routing. Inherit the workflow permissions or repeat exactly `contents: read`. Keep the lane setup usable on both operating systems. Keep `ci-required` on a static runner.
2. Set `id: gate` on the existing `task ci` step. Export `affected: ${{ steps.gate.outputs.affected }}` as a job output. The [affected Taskfile example](../assets/Taskfile.affected.yml) runs the classifier once and the classifier writes `affected` to `GITHUB_OUTPUT`. Preserve that output for the classifier and give no other command ownership of that key. A custom entry point that unsets `GITHUB_OUTPUT` needs explicit output wiring before adopting this option.
3. Make `ci-required` the routed lane’s sole dependency with `needs: ci-required`. GitHub [resolves the runner from the predecessor's output](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts#context-availability) before allocating it. Only the single group `docs` selects Ubuntu. Empty or unrecognized output, combined groups and `all` select the normal platform. A failed producer blocks through its own required check. Keep the two choices literal. Never pass a label, runner group or JSON supplied by the change into `runs-on`.
4. Use the example's `ci-macos` target in place of its static `ci-platform` example. Supply a real `platform` suite and portable `docs-check`. On macOS run the native suite even if the output was missing. On Linux recompute coverage on the event checkout with the same reviewed inputs, reject a mismatch, and run the portable validation. Limit the docs group to genuinely portable paths. Keep executable instructions, shared inputs and unknown changes on the native runner. For Windows replace only the fallback literal with `windows-latest`, adapt the platform test to the actual Windows shell, and prove the same behavior before use.
5. For a queue, apply the [dual-event contract](ci-policy.md#merge-queue-option) to both jobs. Supply the exact group base to both Task calls, retain the usual PR comparison on PRs, and keep `ci-health` on its own static runner with every other required job in its `needs` list. The trusted health checkout stays separate. Review required contexts whenever adding a lane. Routing an existing lane changes no check names.

To exercise the direct example without replacing a repository workflow, run these commands from the skill directory with mikefarah yq v4.

```bash
example="$(mktemp -d)"
yq ea 'select(fi == 0) * select(fi == 1)' assets/ci.yml assets/ci-routing.yml > "$example/ci.yml"
actionlint "$example/ci.yml"
```

## Qualify and roll back

Run the audit and inspect the Task bodies. `CI-ROUTING` checks the workflow wiring. It cannot prove that a repository's file groups are portable or that the commands perform meaningful validation. Rehearse a clean docs change, an invalid doc, docs plus native code, an unknown input, a missing output and a forced mismatch. Verify the labels, real steps, results and durations on authorized hosted examples. A failing docs check must block through its own job. A native change on Linux must fail visibly. Never accept a skipped required check. Include a scratch merge group for queued repositories.

If allocation or latency regresses, restore the static platform label and its original Task target, remove the routing dependency and unused output, then recheck the same required contexts and health ordering. Leave the merge rules unchanged.
