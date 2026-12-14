#!/usr/bin/env bash
# Forward tests for the standardize-github-ci skill: assets, classifier, audit, docs.
# shellcheck disable=SC2034,SC2016
# SC2034: repo_root/classify/taskfile_asset/ruleset_asset/audit are used by
#         later sections appended under the markers below.
# SC2016: single quotes are intentional where they hold literal GitHub
#         Actions expression syntax (e.g. ${{ ... }}), not shell expansion.
set -euo pipefail

skill_root="$(cd "$(dirname "$0")/.." && pwd)"
repo_root="$(cd "$skill_root/.." && pwd)"
workflow_asset="$skill_root/assets/ci.yml"
classify="$skill_root/assets/ci-classify.sh"
taskfile_asset="$skill_root/assets/Taskfile.ci.yml"
ruleset_asset="$skill_root/assets/ruleset.json"
audit="$skill_root/scripts/audit-ci.sh"
mq_workflow_asset="$skill_root/assets/ci.merge-queue.yml"
mq_policy_asset="$skill_root/assets/merge-queue.json"
mq_ruleset_asset="$skill_root/assets/ruleset.merge-queue.json"
direct_variant_ruleset_asset="$skill_root/assets/ruleset.direct-variant.json"
select_asset="$skill_root/scripts/select-ci-asset.sh"

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

for tool in yq jq rg git; do
  command -v "$tool" >/dev/null || fail "required tool not found: $tool"
done

tmp="$(mktemp -d)"
# Fail closed on an early exit. bash 3.2 runs the EXIT trap with `$?` already
# reset to 0 after a `set -u` abort, so the status alone cannot be trusted;
# `completed` is set only on the last line of the file.
completed=0
cleanup() {
  cleanup_rc=$?
  rm -rf "$tmp"
  if test "$cleanup_rc" -eq 0 && test "$completed" -ne 1; then
    printf 'error: test harness exited before the end\n' >&2
    cleanup_rc=1
  fi
  exit "$cleanup_rc"
}
trap cleanup EXIT

# --- assets

test -f "$workflow_asset" || fail "missing $workflow_asset"
yq eval '.' "$workflow_asset" >/dev/null
test "$(yq -o=json -I=0 '.on | keys' "$workflow_asset")" = '["pull_request"]' || fail 'ci.yml: trigger must be exactly pull_request'
test "$(yq -o=json -I=0 '.on.pull_request | keys' "$workflow_asset")" = '["types"]' || fail 'ci.yml: pull_request must carry only types'
test "$(yq -o=json -I=0 '.on.pull_request.types | sort' "$workflow_asset")" = '["opened","ready_for_review","reopened","synchronize"]' || fail 'ci.yml: wrong pull_request types'
test "$(yq -r '.concurrency.group' "$workflow_asset")" = 'ci-${{ github.event.pull_request.number }}' || fail 'ci.yml: concurrency group'
test "$(yq -r '.concurrency["cancel-in-progress"]' "$workflow_asset")" = true || fail 'ci.yml: cancel-in-progress'
test "$(yq -o=json -I=0 '.permissions' "$workflow_asset")" = '{"contents":"read"}' || fail 'ci.yml: permissions'
test "$(yq -o=json -I=0 '.jobs | keys' "$workflow_asset")" = '["ci-required"]' || fail 'ci.yml: exactly one job named ci-required'
job_if="$(yq -r '.jobs["ci-required"].if' "$workflow_asset")"
printf '%s' "$job_if" | rg -Fq '!github.event.pull_request.draft' || fail 'ci.yml: draft guard'
printf '%s' "$job_if" | rg -Fq 'github.event.pull_request.head.repo.full_name == github.repository' || fail 'ci.yml: same-repo guard'
test "$(yq -r '.jobs["ci-required"]["timeout-minutes"]' "$workflow_asset")" = 30 || fail 'ci.yml: timeout'
test "$(yq -r '.jobs["ci-required"] | has("needs")' "$workflow_asset")" = false || fail 'ci.yml: needs must be absent'
test "$(yq -r '.jobs["ci-required"] | has("strategy")' "$workflow_asset")" = false || fail 'ci.yml: strategy must be absent'
test "$(yq -o=json -I=0 '[.jobs["ci-required"].steps[] | select(has("run")) | .run]' "$workflow_asset")" = '["task ci"]' || fail 'ci.yml: exactly one run step, task ci'
while IFS= read -r uses; do
  printf '%s' "$uses" | rg -q '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+@[0-9a-f]{40}$' || fail "ci.yml: unpinned action: $uses"
done < <(yq -r '.jobs["ci-required"].steps[] | select(has("uses")) | .uses' "$workflow_asset")
uses_step_count="$(yq -r '[.jobs["ci-required"].steps[] | select(has("uses"))] | length' "$workflow_asset")"
pinned_with_version_count="$(rg -c 'uses: .*@[0-9a-f]{40} # v[0-9]+\.[0-9]+\.[0-9]+$' "$workflow_asset" || true)"
test "${pinned_with_version_count:-0}" = "$uses_step_count" || fail 'ci.yml: every pinned action must carry a trailing # vX.Y.Z comment'
test "$(yq -r '.jobs["ci-required"].steps[] | select(.uses | test("^actions/checkout@")) | .with["fetch-depth"]' "$workflow_asset")" = 0 || fail 'ci.yml: checkout fetch-depth 0'
if rg -qi 'ras|certify|expected_sha|statuses' "$workflow_asset"; then
  fail 'ci.yml: exposes review-tool or dispatch state'
fi
if command -v actionlint >/dev/null; then
  actionlint "$workflow_asset"
fi

test -f "$taskfile_asset" || fail "missing $taskfile_asset"
yq eval '.' "$taskfile_asset" >/dev/null
for t in ci ci-race ci-platform docs-check check release-gate; do
  test "$(yq -r ".tasks | has(\"$t\")" "$taskfile_asset")" = true || fail "Taskfile.ci.yml: missing task $t"
done
rg -Fq 'scripts/ci-classify.sh' "$taskfile_asset" || fail 'Taskfile.ci.yml: ci must call scripts/ci-classify.sh'
rg -Fq 'docs_only=true' "$taskfile_asset" || fail 'Taskfile.ci.yml: ci must branch on docs_only=true'
rg -Fq 'CI_MATCH_GLOBS' "$taskfile_asset" || fail 'Taskfile.ci.yml: must show a path-gated ci-<lane> using CI_MATCH_GLOBS'

test -f "$ruleset_asset" || fail "missing $ruleset_asset"
jq -e '.target == "branch" and .enforcement == "active"' "$ruleset_asset" >/dev/null || fail 'ruleset.json: target/enforcement'
jq -e '.conditions.ref_name.include == ["~DEFAULT_BRANCH"]' "$ruleset_asset" >/dev/null || fail 'ruleset.json: must target the default branch'
jq -e '[.rules[].type] | sort == ["deletion","non_fast_forward","pull_request","required_status_checks"]' "$ruleset_asset" >/dev/null || fail 'ruleset.json: rule set'
jq -e '.rules[] | select(.type=="pull_request") | .parameters.allowed_merge_methods == ["squash"]' "$ruleset_asset" >/dev/null || fail 'ruleset.json: squash only'
jq -e '.rules[] | select(.type=="required_status_checks") | .parameters.strict_required_status_checks_policy == true' "$ruleset_asset" >/dev/null || fail 'ruleset.json: strict up-to-date'
jq -e '.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks == [{"context":"ci-required","integration_id":15368}]' "$ruleset_asset" >/dev/null || fail 'ruleset.json: required check ci-required from Actions'

# --- classifier

test -x "$classify" || fail "missing or non-executable $classify"

cls_repo="$tmp/classify-repo"
mkdir -p "$cls_repo/docs" "$cls_repo/pkg"
git -C "$cls_repo" init -q -b main
git -C "$cls_repo" config user.email ci-skill-test@example.invalid
git -C "$cls_repo" config user.name ci-skill-test
printf '# readme\n' > "$cls_repo/README.md"
printf 'package pkg\n' > "$cls_repo/pkg/pkg.go"
git -C "$cls_repo" add . && git -C "$cls_repo" commit -qm initial

classify_in() { (cd "$cls_repo" && env "$@" "$classify" 2>/dev/null); }

# empty diff on main -> fail closed
test "$(classify_in CI_DEFAULT_BRANCH=main)" = 'docs_only=false' || fail 'classifier: empty diff must be docs_only=false'

git -C "$cls_repo" checkout -qb docs-branch
printf 'more\n' >> "$cls_repo/README.md"
mkdir -p "$cls_repo/docs/deep" && printf 'note\n' > "$cls_repo/docs/deep/notes.txt"
printf 'entry\n' > "$cls_repo/DEV-JOURNAL.md"
git -C "$cls_repo" add . && git -C "$cls_repo" commit -qm docs
docs_commit="$(git -C "$cls_repo" rev-parse HEAD)"
test "$(classify_in CI_DEFAULT_BRANCH=main)" = 'docs_only=true' || fail 'classifier: markdown, docs/**, DEV-JOURNAL.md must be docs_only=true'

# default-branch fallback order: CI_DEFAULT_BRANCH, then GITHUB_BASE_REF, then the
# origin/HEAD probe, then main. This fixture has no remote, so the probe is empty.
test "$(classify_in GITHUB_BASE_REF=main)" = 'docs_only=true' || fail 'classifier: GITHUB_BASE_REF must supply the default branch'
test "$(classify_in GITHUB_BASE_REF=does-not-exist)" = 'docs_only=false' || fail 'classifier: GITHUB_BASE_REF must be consulted before the origin/HEAD probe and the main fallback'
test "$(classify_in CI_DEFAULT_BRANCH=does-not-exist GITHUB_BASE_REF=main)" = 'docs_only=false' || fail 'classifier: CI_DEFAULT_BRANCH must win over GITHUB_BASE_REF'

# unknown extension outside docs/ -> not docs
printf 'x\n' > "$cls_repo/notes.txt"
git -C "$cls_repo" add . && git -C "$cls_repo" commit -qm txt
test "$(classify_in CI_DEFAULT_BRANCH=main)" = 'docs_only=false' || fail 'classifier: unknown extension must be docs_only=false'
# allowlist extension via CI_DOCS_GLOBS
test "$(classify_in CI_DEFAULT_BRANCH=main CI_DOCS_GLOBS='*.md docs/* DEV-JOURNAL.md *.txt')" = 'docs_only=true' || fail 'classifier: CI_DOCS_GLOBS must extend the allowlist'

# source change -> not docs (fresh branch off main so the diff contains only the .go change)
git -C "$cls_repo" checkout -q main
git -C "$cls_repo" checkout -qb src-branch
printf 'var Changed = true\n' >> "$cls_repo/pkg/pkg.go"
git -C "$cls_repo" add . && git -C "$cls_repo" commit -qm source
test "$(classify_in CI_DEFAULT_BRANCH=main)" = 'docs_only=false' || fail 'classifier: source change must be docs_only=false'

# explicit base wins
test "$(classify_in CI_DEFAULT_BRANCH=main CI_HEAD_SHA="$docs_commit" CI_BASE_SHA=main)" = 'docs_only=true' || fail 'classifier: CI_BASE_SHA/CI_HEAD_SHA must be honoured'

# missing base -> fail closed, still exit 0
test "$(classify_in CI_DEFAULT_BRANCH=does-not-exist)" = 'docs_only=false' || fail 'classifier: unknown base must be docs_only=false'
(cd "$cls_repo" && CI_DEFAULT_BRANCH=does-not-exist "$classify" >/dev/null 2>&1) || fail 'classifier: must exit 0 when failing closed'

# GITHUB_OUTPUT mirror
gh_out="$tmp/github-output"
: > "$gh_out"
(cd "$cls_repo" && GITHUB_OUTPUT="$gh_out" CI_DEFAULT_BRANCH=main "$classify" >/dev/null 2>&1)
test "$(cat "$gh_out")" = 'docs_only=false' || fail 'classifier: GITHUB_OUTPUT mirror'

# non-ASCII and newline-bearing pathnames: git quotes them unless core.quotePath=false and -z are used
git -C "$cls_repo" checkout -q main
git -C "$cls_repo" checkout -qb odd-names
mkdir -p "$cls_repo/platform" && printf 'x\n' > "$cls_repo/platform/café.go" && printf 'y\n' > "$cls_repo/platform/new
line.go"
git -C "$cls_repo" add . && git -C "$cls_repo" commit -qm oddnames
test "$(classify_in CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='platform/*')" = 'matches=true' || fail 'classifier: non-ASCII / newline pathnames must still match in match mode'
git -C "$cls_repo" checkout -q main
git -C "$cls_repo" checkout -qb odd-docs
printf 'doc\n' > "$cls_repo/naïve.md"
git -C "$cls_repo" add . && git -C "$cls_repo" commit -qm odddocs
test "$(classify_in CI_DEFAULT_BRANCH=main)" = 'docs_only=true' || fail 'classifier: non-ASCII markdown must still be docs-only'
git -C "$cls_repo" checkout -q src-branch

# CI_MATCH_GLOBS mode: does any changed file match these globs? (path-gated ci-<lane> targets use it)
# src-branch is checked out here: its diff against main is only pkg/pkg.go
test "$(classify_in CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='pkg/*')" = 'matches=true' || fail 'classifier: CI_MATCH_GLOBS must report a matching change'
test "$(classify_in CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='docs/* *.md')" = 'matches=false' || fail 'classifier: CI_MATCH_GLOBS must report no match when only other paths changed'
test "$(classify_in CI_DEFAULT_BRANCH=does-not-exist CI_MATCH_GLOBS='docs/*')" = 'matches=true' || fail 'classifier: CI_MATCH_GLOBS must fail closed to matches=true without a base'
git -C "$cls_repo" checkout -q main
test "$(classify_in CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='docs/*')" = 'matches=true' || fail 'classifier: CI_MATCH_GLOBS must fail closed to matches=true on an empty diff'
git -C "$cls_repo" checkout -q src-branch
: > "$gh_out"
(cd "$cls_repo" && GITHUB_OUTPUT="$gh_out" CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='pkg/*' "$classify" >/dev/null 2>&1)
test "$(cat "$gh_out")" = 'matches=true' || fail 'classifier: CI_MATCH_GLOBS must mirror matches= to GITHUB_OUTPUT'
test "$(classify_in CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='pkg/*' | wc -l | tr -d ' ')" = 1 || fail 'classifier: CI_MATCH_GLOBS mode must print exactly one line'
# mktemp failure must still produce the mode-appropriate one-line fail-closed answer and exit 0
fakebin="$tmp/fakebin"; mkdir -p "$fakebin"; printf '#!/bin/sh\nexit 1\n' > "$fakebin/mktemp"; chmod +x "$fakebin/mktemp"
test "$(classify_in PATH="$fakebin:$PATH" CI_DEFAULT_BRANCH=main)" = 'docs_only=false' || fail 'classifier: mktemp failure must fail closed to docs_only=false'
test "$(classify_in PATH="$fakebin:$PATH" CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='pkg/*')" = 'matches=true' || fail 'classifier: mktemp failure must fail closed to matches=true'
(cd "$cls_repo" && PATH="$fakebin:$PATH" CI_DEFAULT_BRANCH=main "$classify" >/dev/null 2>&1) || fail 'classifier: must exit 0 when mktemp fails'
# set-but-empty CI_MATCH_GLOBS is match mode with no globs: fail closed to matches=true (an undefined Taskfile var)
test "$(classify_in CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='')" = 'matches=true' || fail 'classifier: empty CI_MATCH_GLOBS must fail closed to matches=true'
: > "$gh_out"
(cd "$cls_repo" && GITHUB_OUTPUT="$gh_out" CI_DEFAULT_BRANCH=main CI_MATCH_GLOBS='' "$classify" >/dev/null 2>&1)
test "$(cat "$gh_out")" = 'matches=true' || fail 'classifier: empty CI_MATCH_GLOBS must mirror matches=true to GITHUB_OUTPUT'

# no globbing against the working tree: without set -f, docs/* would pathname-expand to the
# existing docs/nested directory and no longer match docs/nested/only.txt, yielding false
git -C "$cls_repo" checkout -q main
git -C "$cls_repo" checkout -qb glob-branch
mkdir -p "$cls_repo/docs/nested" && printf 'note\n' > "$cls_repo/docs/nested/only.txt"
git -C "$cls_repo" add . && git -C "$cls_repo" commit -qm glob
test "$(classify_in CI_DEFAULT_BRANCH=main)" = 'docs_only=true' || fail 'classifier: must not pathname-expand globs'

# A non-main default branch. A merge_group run has no GITHUB_BASE_REF, so the merge-queue
# variant passes the group's base as CI_BASE_SHA; without it the symbolic origin/HEAD names
# the default branch, and without that the classifier fails closed rather than guess main.
trunk_up="$tmp/trunk-upstream"
mkdir -p "$trunk_up/pkg"
git -C "$trunk_up" init -q -b trunk
git -C "$trunk_up" config user.email ci-skill-test@example.invalid
git -C "$trunk_up" config user.name ci-skill-test
printf '# readme\n' > "$trunk_up/README.md"
printf 'package pkg\n' > "$trunk_up/pkg/pkg.go"
git -C "$trunk_up" add . && git -C "$trunk_up" commit -qm initial
trunk_base="$(git -C "$trunk_up" rev-parse HEAD)"
trunk_clone="$tmp/trunk-clone"
git clone -q "$trunk_up" "$trunk_clone"
git -C "$trunk_clone" config user.email ci-skill-test@example.invalid
git -C "$trunk_clone" config user.name ci-skill-test
git -C "$trunk_clone" checkout -qb docs-change
printf 'more\n' >> "$trunk_clone/README.md"
git -C "$trunk_clone" commit -qam docs
classify_trunk() { (cd "$trunk_clone" && env "$@" "$classify" 2>/dev/null); }
test "$(git -C "$trunk_clone" symbolic-ref -q --short refs/remotes/origin/HEAD)" = origin/trunk || fail 'classifier fixture: the clone must carry a symbolic origin/HEAD'
test "$(classify_trunk)" = 'docs_only=true' || fail 'classifier: a symbolic origin/HEAD must supply a non-main default branch'
test "$(classify_trunk CI_BASE_SHA="$trunk_base")" = 'docs_only=true' || fail 'classifier: CI_BASE_SHA must be the base on a non-main default branch'
git -C "$trunk_clone" remote set-head origin -d
test "$(classify_trunk)" = 'docs_only=false' || fail 'classifier: without a symbolic origin/HEAD or a base, a non-main default branch must fail closed'
test "$(classify_trunk CI_BASE_SHA="$trunk_base")" = 'docs_only=true' || fail 'classifier: CI_BASE_SHA must be the base without a symbolic origin/HEAD'
test "$(classify_trunk CI_BASE_SHA= GITHUB_BASE_REF=trunk)" = 'docs_only=true' || fail 'classifier: an empty CI_BASE_SHA (a pull_request run of the variant) must fall through to GITHUB_BASE_REF'
printf 'var Changed = true\n' >> "$trunk_clone/pkg/pkg.go"
git -C "$trunk_clone" commit -qam source
test "$(classify_trunk CI_BASE_SHA="$trunk_base")" = 'docs_only=false' || fail 'classifier: CI_BASE_SHA must still see a source change'

# --- audit

test -x "$audit" || fail "missing or non-executable $audit"

# helper: build a repo with the shipped assets in place; caller mutates then audits
make_conformant_repo() {
  dir="$1"
  mkdir -p "$dir/.github/workflows" "$dir/scripts"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.email ci-skill-test@example.invalid
  git -C "$dir" config user.name ci-skill-test
  cp "$workflow_asset" "$dir/.github/workflows/ci.yml"
  cp "$classify" "$dir/scripts/ci-classify.sh"
  cp "$taskfile_asset" "$dir/Taskfile.yml"
  printf 'module example.test\n\ngo 1.22\n' > "$dir/go.mod"
  git -C "$dir" add . && git -C "$dir" commit -qm conformant
}

# Sets audit_out and audit_rc in the caller. Deliberately not used inside a
# command substitution: that subshell would discard audit_rc.
run_audit() { # dir [env...]
  dir="$1"; shift
  set +e
  audit_out="$(env "$@" "$audit" "$dir" 2>&1)"
  audit_rc=$?
  set -e
}

expect_deviation() { # output code
  printf '%s\n' "$1" | rg -Fq "\`$2\`" || fail "audit: expected deviation $2; got:
$1"
}

# a repository with no language toolchain deletes the setup-go step; still conformant
notool="$tmp/no-toolchain"
make_conformant_repo "$notool"
yq -i 'del(.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")))' "$notool/.github/workflows/ci.yml"
rm -f "$notool/go.mod"
run_audit "$notool"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: deleting the toolchain setup step must stay conformant; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq -- '- None. Repository conforms to the standard.' || fail "audit: no-toolchain repo must report no deviations:
$out"

conf="$tmp/conformant"
make_conformant_repo "$conf"
run_audit "$conf"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: conformant repo must exit 0; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq -- '- None. Repository conforms to the standard.' || fail "audit: conformant repo must report no deviations:
$out"
printf '%s\n' "$out" | rg -Fq 'Required jobs: `ci-required`' || fail 'audit: must list required jobs'

# each mutation of ci.yml produces its named deviation and exit 3
mutate() { # code, yq-expression
  d="$tmp/mut-$1"
  rm -rf "$d"; make_conformant_repo "$d"
  yq -i "$2" "$d/.github/workflows/ci.yml"
  run_audit "$d"; out="$audit_out"
  test "$audit_rc" -eq 3 || fail "audit: $1 fixture must exit 3; got $audit_rc:
$out"
  expect_deviation "$out" "$1"
}
mutate CI-TRIGGER '.on.push = {"branches":["main"]}'
mutate CI-TRIGGER '.on.pull_request.types = ["opened","synchronize"]'
mutate CI-TRIGGER '.on.pull_request.paths = ["**.go"]'
mutate CI-CONCURRENCY 'del(.concurrency)'
mutate CI-CONCURRENCY '.concurrency["cancel-in-progress"] = false'
mutate CI-PERMISSIONS '.permissions.contents = "write"'
mutate CI-JOB-NAME '.jobs.build = .jobs["ci-required"] | .jobs.build.steps[-1].run = "task build"'
mutate CI-JOBS 'del(.jobs["ci-required"])'
mutate CI-GUARD '.jobs["ci-required"].if = "${{ !github.event.pull_request.draft }}"'
mutate CI-GUARD 'del(.jobs["ci-required"].if)'
mutate CI-TIMEOUT 'del(.jobs["ci-required"]["timeout-minutes"])'
# needs: is allowed only for a cross-runner artifact exchange between ci-* jobs; everything else deviates
mutate CI-NEEDS '.jobs.build = .jobs["ci-required"] | .jobs.build.steps[-1].run = "task build" | .jobs["ci-required"].needs = ["build"]'
mutate CI-NEEDS '.jobs["ci-required"].needs = ["ci-missing"]'
mutate CI-NEEDS '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = ["ci-required"] | .jobs["ci-race"].if = "${{ always() && !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}"'
mutate CI-NEEDS '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = "ci-required" | .jobs["ci-race"].if = "${{ failure() || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository) }}"'
mutate CI-NEEDS '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = ["ci-required"] | .jobs["ci-race"].if = "${{ ALWAYS ( ) && !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}"'
mutate CI-NEEDS '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = ["ci-required"] | .jobs["ci-race"].if = "${{ !success() && !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}"'
mutate CI-NEEDS '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = ["ci-required"] | .jobs["ci-race"].if = "success() == false && !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository"'
mutate CI-NEEDS '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = ["ci-race"]'
mutate CI-NEEDS '.jobs["ci-origin"] = .jobs["ci-required"] | .jobs["ci-origin"].steps[-1].run = "task ci-origin" | .jobs["ci-required"].needs = ["ci-origin"]'
mutate CI-NEEDS '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = ["ci-r.quired"]'
# aggregation: any expression that reads dependency results, in any GitHub expression form
exchange_lane='.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"].steps[-1].run = "task ci-race" | .jobs["ci-race"].needs = ["ci-required"]'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].env.UPSTREAM = "${{ needs.ci-required.result }}"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].env.UPSTREAM = "${{ Needs[ '"'"'ci-required'"'"' ].Result }}"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].if = "${{ !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository && needs.*.result != '"'"'failure'"'"' }}"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].env.ALL = "${{ toJSON(needs) }}"'
# job-level and step-level if are expressions even without ${{ }} delimiters
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].if = "!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository && needs.ci-required.result == '"'"'success'"'"'"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].steps[-1].if = "needs.ci-required.result == '"'"'success'"'"'"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].env.UP = "${{ needs['"'"'ci-required'"'"']['"'"'result'"'"'] }}"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].env.UP = "${{\n  needs.ci-required.result\n}}"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].env.UP = "${{ fromJSON(toJSON(needs)).ci-required.conclusion }}"'
mutate CI-AGGREGATE "$exchange_lane"' | .jobs["ci-race"].env.ALL_OUTPUTS = "${{ toJSON(needs.ci-required.outputs) }}"'
# inert text and dependency outputs are not aggregation
inert="$tmp/inert"
make_conformant_repo "$inert"
yq -i "$exchange_lane"' | .jobs["ci-race"].env.NOTE = "plain text mentioning needs.ci-required.result is not an expression" | .jobs["ci-race"].env.BUNDLE = "${{ needs.ci-required.outputs.bundle_name }}" | .jobs["ci-race"].env.BUNDLE2 = "${{ needs['"'"'ci-required'"'"'].outputs['"'"'bundle_name'"'"'] }}"' "$inert/.github/workflows/ci.yml"
git -C "$inert" commit -qam inert
run_audit "$inert"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: inert text and needs.<job>.outputs must not be aggregation:
$out"
mutate CI-MATRIX '.jobs["ci-required"].strategy.matrix.os = ["ubuntu-latest","macos-latest"]'
mutate CI-TARGET '.jobs["ci-required"].steps[-1].run = "task check"'
mutate CI-TARGET '.jobs["ci-required"].steps += [{"run":"task extra"}]'
mutate CI-TARGET '.jobs["ci-race"] = .jobs["ci-required"]'
mutate CI-PIN '.jobs["ci-required"].steps[0].uses = "actions/checkout@v7"'
mutate CI-FETCH-DEPTH 'del(.jobs["ci-required"].steps[0].with)'

# a cross-runner artifact exchange between ci-* jobs is conformant: origin jobs feed destination jobs via needs
exch="$tmp/exchange"
make_conformant_repo "$exch"
# destination is declared before its origins to prove forward references resolve
yq -i '.jobs["ci-portable-linux"] = .jobs["ci-required"] | .jobs["ci-portable-linux"].steps[-1].run = "task ci-portable-linux" | .jobs["ci-portable-linux"].needs = ["ci-origin-linux","ci-origin-windows"] | .jobs["ci-portable-linux"].steps = [.jobs["ci-portable-linux"].steps[0], {"uses":"actions/download-artifact@0123456789abcdef0123456789abcdef01234567","with":{"pattern":"bundle-*"}}] + .jobs["ci-portable-linux"].steps[1:] | .jobs["ci-origin-linux"] = .jobs["ci-required"] | .jobs["ci-origin-linux"].steps[-1].run = "task ci-origin-linux" | .jobs["ci-origin-linux"].steps += [{"uses":"actions/upload-artifact@fedcba9876543210fedcba9876543210fedcba98","with":{"name":"bundle-linux","path":"dist/bundle-linux.tar"}}] | .jobs["ci-origin-windows"] = .jobs["ci-origin-linux"] | .jobs["ci-origin-windows"]["runs-on"] = "windows-latest" | .jobs["ci-origin-windows"].steps[-2].run = "task ci-origin-windows" | .jobs["ci-origin-windows"].steps[-1].with.name = "bundle-windows"' "$exch/.github/workflows/ci.yml"
yq -i '.tasks["ci-origin-linux"] = .tasks["ci-race"] | .tasks["ci-origin-windows"] = .tasks["ci-race"] | .tasks["ci-portable-linux"] = .tasks["ci-race"]' "$exch/Taskfile.yml"
git -C "$exch" commit -qam exchange
run_audit "$exch"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: ci-* artifact-exchange graph must be conformant:
$out"
printf '%s\n' "$out" | rg -Fq 'Required jobs: `ci-required`, `ci-portable-linux`, `ci-origin-linux`, `ci-origin-windows`' || fail 'audit: exchange jobs must be listed as required'
printf '%s\n' "$out" | rg -Fq 'ci-portable-linux` needs `ci-origin-linux`, `ci-origin-windows`' || fail 'audit: exchange edges must be reported'

# a second well-formed lane is conformant
lane="$tmp/lane"
make_conformant_repo "$lane"
yq -i '.jobs["ci-race"] = .jobs["ci-required"] | .jobs["ci-race"]["runs-on"] = "self-hosted-xlarge" | .jobs["ci-race"].steps[-1].run = "task ci-race"' "$lane/.github/workflows/ci.yml"
git -C "$lane" commit -qam lane
run_audit "$lane"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: two-lane repo must exit 0:
$out"
printf '%s\n' "$out" | rg -Fq 'Required jobs: `ci-required`, `ci-race`' || fail 'audit: must list both required jobs'

# missing workflow
nowf="$tmp/nowf"
make_conformant_repo "$nowf"
git -C "$nowf" rm -q .github/workflows/ci.yml && git -C "$nowf" commit -qm nowf
run_audit "$nowf"; out="$audit_out"
test "$audit_rc" -eq 3 || fail 'audit: missing ci.yml must exit 3'
expect_deviation "$out" CI-MISSING

# malformed or oddly-shaped ci.yml must still honour the exit contract and finish the report
expect_report() { # output
  printf '%s\n' "$1" | rg -Fq '## Deviations' || fail "audit: report must reach the Deviations section; got:
$1"
}

broken="$tmp/broken-yaml"
make_conformant_repo "$broken"
printf 'on: [\n' > "$broken/.github/workflows/ci.yml"
run_audit "$broken"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: unparseable ci.yml must exit 3; got $audit_rc:
$out"
expect_deviation "$out" CI-MISSING
expect_report "$out"

mutate CI-JOBS '.jobs = "hello"'
expect_report "$out"
mutate CI-GUARD '.jobs["ci-required"] = "foo"'
expect_report "$out"
mutate CI-PIN '.jobs["ci-required"].steps = ["task ci"]'
expect_deviation "$out" CI-TARGET
expect_report "$out"

# other workflows must not use pull_request / pull_request_target
other="$tmp/other"
make_conformant_repo "$other"
cat > "$other/.github/workflows/deep-ci.yml" <<'YAML'
name: deep-ci
on:
  schedule:
    - cron: '17 3 * * *'
  workflow_dispatch:
jobs:
  race:
    runs-on: ubuntu-latest
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
      - run: task race
  # a reusable-workflow call cannot carry timeout-minutes; the called workflow owns its timeouts
  windows_contracts:
    uses: ./.github/workflows/windows-contracts.yml
    with:
      lane: portable
YAML
git -C "$other" add . && git -C "$other" commit -qm deep
run_audit "$other"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: scheduled non-required workflow must be conformant:
$out"
printf '%s\n' "$out" | rg -Fq '`deep-ci.yml`' || fail 'audit: must list other workflows'

# malformed or empty job-level uses must not exempt a job from the timeout rule
cat > "$other/.github/workflows/malformed.yml" <<'YAML'
name: malformed
on:
  workflow_dispatch:
jobs:
  scalar_job: just-a-string
  null_uses:
    uses:
  empty_uses:
    uses: ""
  numeric_uses:
    uses: 42
  fine:
    uses: ./.github/workflows/x.yml
YAML
git -C "$other" add . && git -C "$other" commit -qm malformed
run_audit "$other"; out="$audit_out"
test "$audit_rc" -eq 3 || fail 'audit: malformed uses jobs must exit 3'
printf '%s\n' "$out" | rg -Fq 'malformed.yml: jobs missing timeout-minutes: scalar_job, null_uses, empty_uses, numeric_uses' || fail "audit: WF-TIMEOUT must name each malformed job and spare the valid reusable caller:
$out"
git -C "$other" rm -q .github/workflows/malformed.yml && git -C "$other" commit -qm rm-malformed

cat > "$other/.github/workflows/preflight.yml" <<'YAML'
name: preflight
on: [pull_request]
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: task lint
YAML
git -C "$other" add . && git -C "$other" commit -qm preflight
run_audit "$other"; out="$audit_out"
test "$audit_rc" -eq 3 || fail 'audit: pull_request on a non-required workflow must exit 3'
expect_deviation "$out" WF-PR-TRIGGER
expect_deviation "$out" WF-TIMEOUT
expect_deviation "$out" WF-PIN

cat > "$other/.github/workflows/preflight.yml" <<'YAML'
name: preflight
on:
  pull_request_target:
    types: [labeled]
jobs:
  lint:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - run: 'true'
YAML
git -C "$other" add . && git -C "$other" commit -qm target
run_audit "$other"; out="$audit_out"
expect_deviation "$out" WF-PR-TRIGGER

# a non-required workflow that runs `task ci` inherits the fast PR gate (and classifies against a PR merge base that
# does not exist on a tag or schedule); it must call a purpose-named target instead
rel="$tmp/release"
make_conformant_repo "$rel"
cat > "$rel/.github/workflows/release.yml" <<'YAML'
name: release
on:
  push:
    tags: ['v*']
jobs:
  publish:
    runs-on: ubuntu-latest
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
      - name: Run complete validation
        run: task ci
      - run: |
          echo build
          task ci-race
      - run: task ci>/dev/null
      - run: 'test -n "`task ci-portable-linux`"'
      - run: task cicd && task ci_fast && task ci-
YAML
git -C "$rel" add . && git -C "$rel" commit -qm release
run_audit "$rel"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: non-required workflow running task ci must exit 3:
$out"
expect_deviation "$out" WF-TASK-CI
printf '%s\n' "$out" | rg -Fq 'release.yml: runs `task ci`, `task ci-portable-linux`, `task ci-race`' || fail "audit: WF-TASK-CI must name exactly the ci targets it found (not cicd/ci_fast/ci-):
$out"
yq -i '.jobs.publish.steps[1].run = "task release-gate" | .jobs.publish.steps[2].run = "task build" | .jobs.publish.steps[3].run = "task release-gate>/dev/null" | .jobs.publish.steps[4].run = "task nightly"' "$rel/.github/workflows/release.yml"
git -C "$rel" commit -qam release-gate
run_audit "$rel"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: non-required workflow calling a purpose-named target must be conformant:
$out"
# a tag-push workflow must run task release-gate, and the Taskfile must define it
yq -i '.jobs.publish.steps[1].run = "task build" | .jobs.publish.steps[3].run = "task package>/dev/null"' "$rel/.github/workflows/release.yml"
git -C "$rel" commit -qam no-gate
run_audit "$rel"; out="$audit_out"
test "$audit_rc" -eq 3 || fail 'audit: tag-push workflow without task release-gate must exit 3'
expect_deviation "$out" WF-RELEASE-GATE
yq -i '.jobs.publish.steps[1].run = "task release-gate"' "$rel/.github/workflows/release.yml"
yq -i 'del(.tasks["release-gate"])' "$rel/Taskfile.yml"
git -C "$rel" commit -qam no-gate-task
run_audit "$rel"; out="$audit_out"
expect_deviation "$out" TASK-RELEASE-GATE-MISSING
# no Taskfile at all, but a tag-push workflow: the release-specific diagnostic must still appear
norel_tf="$tmp/release-notaskfile"
make_conformant_repo "$norel_tf"
cp "$rel/.github/workflows/release.yml" "$norel_tf/.github/workflows/release.yml"
git -C "$norel_tf" rm -q Taskfile.yml && git -C "$norel_tf" add . && git -C "$norel_tf" commit -qm notaskfile
run_audit "$norel_tf"; out="$audit_out"
test "$audit_rc" -eq 3 || fail 'audit: tag-push workflow with no Taskfile must exit 3'
expect_deviation "$out" TASK-RELEASE-GATE-MISSING
# a repo with no tag-push workflow does not need release-gate
norel="$tmp/norelease"
make_conformant_repo "$norel"
yq -i 'del(.tasks["release-gate"])' "$norel/Taskfile.yml"
git -C "$norel" commit -qam norel
run_audit "$norel"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: release-gate is only required when a tag-push workflow exists:
$out"

# local composite actions and docker:// images carry no ref to pin and must not be flagged
localact="$tmp/localaction"
make_conformant_repo "$localact"
yq -i '.jobs["ci-required"].steps += [{"uses":"./.github/actions/setup"},{"uses":"docker://alpine:3.20"}]' "$localact/.github/workflows/ci.yml"
cat > "$localact/.github/workflows/nightly.yml" <<'YAML'
name: nightly
on:
  schedule:
    - cron: '23 4 * * *'
jobs:
  deep:
    runs-on: ubuntu-latest
    timeout-minutes: 45
    steps:
      - uses: ./.github/actions/setup
      - run: task deep
YAML
run_audit "$localact"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: local composite actions must not be reported as unpinned; got $audit_rc:
$out"

# an unpinned third-party action beside them still fires, in ci.yml and elsewhere
yq -i '.jobs["ci-required"].steps += [{"uses":"actions/setup-node@v4"}]' "$localact/.github/workflows/ci.yml"
yq -i '.jobs.deep.steps += [{"uses":"actions/setup-node@v4"}]' "$localact/.github/workflows/nightly.yml"
run_audit "$localact"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: unpinned third-party action must exit 3; got $audit_rc:
$out"
expect_deviation "$out" CI-PIN
expect_deviation "$out" WF-PIN

# Taskfile and classifier presence
tf="$tmp/taskfile"
make_conformant_repo "$tf"
yq -i 'del(.tasks.ci)' "$tf/Taskfile.yml"
git -C "$tf" commit -qam noci
run_audit "$tf"; out="$audit_out"
expect_deviation "$out" TASK-CI-MISSING
yq -i 'del(.tasks.check) | del(.tasks["docs-check"])' "$tf/Taskfile.yml"
git -C "$tf" commit -qam nolanes
run_audit "$tf"; out="$audit_out"
expect_deviation "$out" TASK-CHECK-MISSING
expect_deviation "$out" TASK-DOCS-CHECK-MISSING
git -C "$tf" rm -q scripts/ci-classify.sh && git -C "$tf" commit -qm noclassify
run_audit "$tf"; out="$audit_out"
expect_deviation "$out" CLASSIFY-MISSING

lanetf="$tmp/lanetf"
make_conformant_repo "$lanetf"
yq -i '.jobs["ci-fuzz"] = .jobs["ci-required"] | .jobs["ci-fuzz"].steps[-1].run = "task ci-fuzz"' "$lanetf/.github/workflows/ci.yml"
git -C "$lanetf" commit -qam lane
run_audit "$lanetf"; out="$audit_out"
expect_deviation "$out" TASK-LANE-MISSING

# --- self-hosted cache locality: no self-hosted job uses the GitHub Actions cache

# the asset ships cache: false, so a self-hosted lane built from it is conformant
swept="$tmp/cache-swept"
make_conformant_repo "$swept"
yq -i '.jobs["ci-required"]["runs-on"] = "repo-garm-linux-arm64"' "$swept/.github/workflows/ci.yml"
git -C "$swept" commit -qam swept
run_audit "$swept"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: self-hosted job with cache: false must be conformant; got $audit_rc:
$out"

# seeded violations: cache enabled explicitly, by omission, by a package-manager
# string, or via an actions/cache step, on a self-hosted job
mutate CI-CACHE '.jobs["ci-required"]["runs-on"] = "self-hosted-xlarge" | (.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache) = true'
mutate CI-CACHE '.jobs["ci-required"]["runs-on"] = ["self-hosted", "linux"] | del(.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache)'
mutate CI-CACHE '.jobs["ci-required"]["runs-on"] = "self-hosted-xlarge" | .jobs["ci-required"].steps += [{"uses":"actions/setup-node@0123456789abcdef0123456789abcdef01234567","with":{"cache":"npm"}}]'
mutate CI-CACHE '.jobs["ci-required"]["runs-on"] = "self-hosted-xlarge" | .jobs["ci-required"].steps += [{"uses":"actions/cache@0123456789abcdef0123456789abcdef01234567","with":{"path":"~/.cache/go-build","key":"go-build"}}]'
# a literal self-hosted label beside an expression label still classifies the job
mutate CI-CACHE '.jobs["ci-required"]["runs-on"] = ["self-hosted", "linux", "${{ matrix.runner_label }}"] | del(.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache)'

# setup actions whose cache input is off by default stay unset on self-hosted jobs:
# cache: false is not a valid value for their string-typed inputs (setup-node
# rejects it), so an absent cache input is conformant, not a deviation
offdefault="$tmp/cache-off-default"
make_conformant_repo "$offdefault"
yq -i '.jobs["ci-required"]["runs-on"] = "self-hosted-xlarge" | .jobs["ci-required"].steps += [{"uses":"actions/setup-node@0123456789abcdef0123456789abcdef01234567","with":{"node-version":"24"}}]' "$offdefault/.github/workflows/ci.yml"
git -C "$offdefault" commit -qam offdefault
run_audit "$offdefault"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: setup-node without a cache input on a self-hosted job must be conformant; got $audit_rc:
$out"

# hosted jobs may keep the action default: cache enabled by omission is conformant
hostedcache="$tmp/cache-hosted"
make_conformant_repo "$hostedcache"
yq -i 'del(.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache)' "$hostedcache/.github/workflows/ci.yml"
git -C "$hostedcache" commit -qam hosted
run_audit "$hostedcache"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: hosted job may keep the cache default; got $audit_rc:
$out"

# a runtime-resolved runner cannot be classified: canonical-subset guarantee, no deviation
dyncache="$tmp/cache-dynamic"
make_conformant_repo "$dyncache"
yq -i '.jobs["ci-required"]["runs-on"] = "${{ inputs.runner_label }}" | del(.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache)' "$dyncache/.github/workflows/ci.yml"
git -C "$dyncache" commit -qam dynamic
run_audit "$dyncache"; out="$audit_out"
if printf '%s\n' "$out" | rg -Fq '`CI-CACHE`'; then
  fail "audit: a runtime-resolved runs-on must not be classified as self-hosted:
$out"
fi

# the check covers non-required workflows too
wfcache="$tmp/cache-wf"
make_conformant_repo "$wfcache"
cat > "$wfcache/.github/workflows/deep.yml" <<'YAML'
name: deep
on:
  schedule:
    - cron: '7 2 * * *'
jobs:
  deep:
    runs-on: repo-garm-linux-arm64
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
      - uses: actions/setup-go@b7ad1dad31e06c5925ef5d2fc7ad053ef454303e
        with:
          go-version-file: go.mod
      - run: task deep
YAML
git -C "$wfcache" add . && git -C "$wfcache" commit -qm wfcache
run_audit "$wfcache"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: self-hosted setup-go without cache: false in a non-required workflow must exit 3; got $audit_rc:
$out"
expect_deviation "$out" WF-CACHE
yq -i '(.jobs.deep.steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache) = false' "$wfcache/.github/workflows/deep.yml"
git -C "$wfcache" commit -qam wfcache-fixed
run_audit "$wfcache"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: cache: false on the self-hosted job must clear WF-CACHE; got $audit_rc:
$out"

# ruleset from JSON
good_rules="$tmp/rules-good.json"
cat > "$good_rules" <<'JSON'
[
  {"type":"deletion","ruleset_id":1},
  {"type":"non_fast_forward","ruleset_id":1},
  {"type":"pull_request","ruleset_id":1,"parameters":{"allowed_merge_methods":["squash"],"required_approving_review_count":0}},
  {"type":"required_status_checks","ruleset_id":1,"parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[{"context":"ci-required","integration_id":15368}]}}
]
JSON
run_audit "$conf" CI_AUDIT_RULESET_JSON="$good_rules"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: good ruleset must be conformant:
$out"
printf '%s\n' "$out" | rg -Fq 'Default-branch rules' || fail 'audit: must report rules section'

bad_rules="$tmp/rules-bad.json"
cat > "$bad_rules" <<'JSON'
[
  {"type":"pull_request","ruleset_id":1,"parameters":{"allowed_merge_methods":["merge","squash","rebase"]}},
  {"type":"required_status_checks","ruleset_id":1,"parameters":{"strict_required_status_checks_policy":false,"required_status_checks":[{"context":"Verify","integration_id":15368}]}}
]
JSON
run_audit "$conf" CI_AUDIT_RULESET_JSON="$bad_rules"; out="$audit_out"
test "$audit_rc" -eq 3 || fail 'audit: bad ruleset must exit 3'
expect_deviation "$out" RULES-CHECKS
expect_deviation "$out" RULES-STRICT
expect_deviation "$out" RULES-SQUASH
expect_deviation "$out" RULES-DELETION
expect_deviation "$out" RULES-FF

# two-lane repo: rules must require both contexts
run_audit "$lane" CI_AUDIT_RULESET_JSON="$good_rules"; out="$audit_out"
expect_deviation "$out" RULES-CHECKS

# empty rules array: no PR rule and no checks
printf '[]\n' > "$tmp/rules-empty.json"
run_audit "$conf" CI_AUDIT_RULESET_JSON="$tmp/rules-empty.json"; out="$audit_out"
expect_deviation "$out" RULES-PR
expect_deviation "$out" RULES-CHECKS

# an unparseable non-required workflow must not pass silently
badwf="$tmp/badwf"
make_conformant_repo "$badwf"
printf 'on: [\n' > "$badwf/.github/workflows/broken.yml"
git -C "$badwf" add . && git -C "$badwf" commit -qm broken
run_audit "$badwf"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: unparseable non-required workflow must exit 3; got $audit_rc:
$out"
expect_deviation "$out" WF-PARSE
expect_report "$out"

# a missing Taskfile is missing every required task, not just ci
notf="$tmp/notaskfile"
make_conformant_repo "$notf"
git -C "$notf" rm -q Taskfile.yml && git -C "$notf" commit -qm notaskfile
run_audit "$notf"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: missing Taskfile must exit 3; got $audit_rc:
$out"
expect_deviation "$out" TASK-CI-MISSING
expect_deviation "$out" TASK-CHECK-MISSING
expect_deviation "$out" TASK-DOCS-CHECK-MISSING

# an unusable rules source is a tool error, never a silent pass
: > "$tmp/rules-empty-file.json"
run_audit "$conf" CI_AUDIT_RULESET_JSON="$tmp/rules-empty-file.json"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: empty rules file must exit 2; got $audit_rc:
$out"
printf '{"message":"Not Found"}\n' > "$tmp/rules-notfound.json"
run_audit "$conf" CI_AUDIT_RULESET_JSON="$tmp/rules-notfound.json"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: non-array rules source must exit 2; got $audit_rc:
$out"
run_audit "$conf" CI_AUDIT_RULESET_JSON="$tmp/does-not-exist.json"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: unreadable rules file must exit 2; got $audit_rc:
$out"

# without a parseable ci.yml the required contexts are unknown, not empty
run_audit "$nowf" CI_AUDIT_RULESET_JSON="$good_rules"; out="$audit_out"
printf '%s\n' "$out" | rg -Fq 'expected unknown' || fail "audit: required contexts must read unknown without ci.yml:
$out"
if printf '%s\n' "$out" | rg -Fq '`RULES-CHECKS`'; then
  fail "audit: must not compare required contexts without ci.yml:
$out"
fi

# --- live ruleset mode, against a gh stand-in (never the network)
ghbin="$tmp/ghbin"
mkdir -p "$ghbin"
cat > "$ghbin/gh" <<'SH'
#!/usr/bin/env bash
# Minimal gh stand-in for audit-ci.sh live mode. GH_FAKE_FAIL fails every call;
# GH_FAKE_PROTECTION selects the HTTP status of the legacy-protection probe.
if test -n "${GH_FAKE_FAIL:-}"; then
  printf 'gh: Bad credentials (HTTP 401)\n' >&2
  exit 1
fi
case "$*" in
  *'/protection'*)
    case "${GH_FAKE_PROTECTION:-404}" in
      200) exit 0 ;;
      404) printf 'gh: Branch not protected (HTTP 404)\n' >&2; exit 1 ;;
      *) printf 'gh: Resource not accessible (HTTP %s)\n' "${GH_FAKE_PROTECTION}" >&2; exit 1 ;;
    esac ;;
  *'/rules/branches/'*) cat "$GH_FAKE_RULES" ;;
  *) printf 'main\n' ;;
esac
SH
chmod +x "$ghbin/gh"

live="$tmp/live"
make_conformant_repo "$live"
git -C "$live" remote add origin https://github.com/example/repo.git

run_audit "$live" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_RULES="$good_rules" GH_FAKE_PROTECTION=404
out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: live mode with a conformant ruleset must exit 0; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq -- '- Legacy branch protection: absent' || fail "audit: must report legacy protection absent:
$out"

run_audit "$live" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_RULES="$good_rules" GH_FAKE_PROTECTION=200
out="$audit_out"
test "$audit_rc" -eq 3 || fail 'audit: live legacy protection present must exit 3'
expect_deviation "$out" RULES-LEGACY
printf '%s\n' "$out" | rg -Fq -- '- Legacy branch protection: present' || fail "audit: must report legacy protection present:
$out"

# a 403 on the protection probe must not read as absent
run_audit "$live" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_RULES="$good_rules" GH_FAKE_PROTECTION=403
out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: unknown legacy protection must exit 3; got $audit_rc:
$out"
expect_deviation "$out" RULES-LEGACY
printf '%s\n' "$out" | rg -Fq -- '- Legacy branch protection: unknown' || fail "audit: must report legacy protection unknown:
$out"

# gh failure and a missing origin are tool errors, not partial reports
run_audit "$live" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_FAIL=1; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: gh failure in live mode must exit 2; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq 'via gh' || fail "audit: gh failure must name the cause:
$out"

run_audit "$conf" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_RULES="$good_rules"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: live mode without an origin remote must exit 2; got $audit_rc:
$out"

# --- merge-queue variant: assets, asset selection, audit
# The variant's definition is shared code: `mq shape` (_shared/scripts/mq) and the
# version-1 policy library _shared/ci-queue/policy.sh. Live reads go to the sequenced fake
# gh (_shared/scripts/testdata/mq/fake-gh) and the mq mode fixtures beside it; nothing here reads the network or waits on a clock.

mq_bin="$repo_root/_shared/scripts/mq"
ciq_lib="$repo_root/_shared/ci-queue/policy.sh"
ciq_placeholder="$repo_root/_shared/ci-queue/placeholder.sh"
mq_data="$repo_root/_shared/scripts/testdata/mq"
canonical="$mq_data/shape/canonical.yml"
example_policy="$mq_data/policy.example.json"
fake_gh="$mq_data/fake-gh"
contract_run='go -C scripts/ci-workflow-contract run . "$GITHUB_WORKSPACE"'
queue_predicate="github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'"

ciq() { "$BASH" -c '. "$1"; shift; "$@"' ciq "$ciq_lib" "$@"; }
# Sets shape_out and shape_rc.
mq_shape() { # workflow policy
  set +e
  shape_out="$("$BASH" "$mq_bin" shape "$1" --policy "$2" 2>&1)"
  shape_rc=$?
  set -e
}

for f in "$mq_workflow_asset" "$mq_policy_asset" "$mq_ruleset_asset" "$direct_variant_ruleset_asset"; do
  test -f "$f" || fail "missing $f"
done
test -x "$select_asset" || fail "missing or non-executable $select_asset"

# The template policy: complete and valid but for the one sentinel the adopter replaces.
test -z "$(ciq ciq_schema_errors "$mq_policy_asset")" || fail "merge-queue.json: must be a valid version-1 policy:
$(ciq ciq_schema_errors "$mq_policy_asset")"
test "$(jq -r .placeholder_sha256 "$mq_policy_asset")" = "$(ciq ciq_placeholder_digest "$ciq_placeholder")" || fail 'merge-queue.json: placeholder_sha256 must be the digest of _shared/ci-queue/placeholder.sh'
jq -e '.required_checks == ["ci-required"] and (.lanes | keys) == ["ci-required"] and .lanes["ci-required"].setup == "unix" and .job_env == {}' "$mq_policy_asset" >/dev/null || fail 'merge-queue.json: one lane, ci-required, unix setup, no job_env'
jq -e '.placeholder_label != .lanes["ci-required"].runs_on and ([.placeholder_label, .lanes["ci-required"].runs_on] | all(test("^(ubuntu|macos|windows)-"; "i") | not))' "$mq_policy_asset" >/dev/null || fail 'merge-queue.json: placeholder_label and the lane runs_on must be two distinct non-hosted labels'
jq -e '.dormant_baseline.required_checks == [{"context":"ci-required","integration_id":15368}] and .dormant_baseline.bypass_actors == []' "$mq_policy_asset" >/dev/null || fail 'merge-queue.json: the dormant baseline is the direct standard'
sentinel="$(jq -r .workflow_contract_run "$mq_policy_asset")"
test "$(yq -r '.jobs["ci-required"].steps[] | select(.name == "Workflow contract") | .run' "$mq_workflow_asset")" = "$sentinel" || fail 'ci.merge-queue.yml: the Workflow contract step must run the template sentinel'

# The workflow asset passes mq shape with the template policy, and with both filled in.
mq_shape "$mq_workflow_asset" "$mq_policy_asset"
test "$shape_rc" -eq 0 || fail "ci.merge-queue.yml: must pass mq shape with merge-queue.json; got $shape_rc:
$shape_out"
filled_policy="$tmp/mq-filled.json"
jq --arg r "$contract_run" '.workflow_contract_run = $r' "$mq_policy_asset" > "$filled_policy"
filled_wf="$tmp/mq-filled.yml"
R="$contract_run" yq '(.jobs["ci-required"].steps[] | select(.name == "Workflow contract") | .run) = strenv(R)' "$mq_workflow_asset" > "$filled_wf"
mq_shape "$filled_wf" "$filled_policy"
test "$shape_rc" -eq 0 || fail "ci.merge-queue.yml: must pass mq shape with a filled-in policy; got $shape_rc:
$shape_out"
test "$(yq -r '.jobs["ci-required"]["runs-on"]' "$mq_workflow_asset")" = "\${{ ($queue_predicate) && '$(jq -r .placeholder_label "$mq_policy_asset")' || '$(jq -r '.lanes["ci-required"].runs_on' "$mq_policy_asset")' }}" || fail 'ci.merge-queue.yml: runs-on must be the canonical runner expression over the template labels'
uses_step_count="$(yq -r '[.jobs[].steps[] | select(has("uses"))] | length' "$mq_workflow_asset")"
pinned_with_version_count="$(rg -c 'uses: .*@[0-9a-f]{40} # v[0-9]+\.[0-9]+\.[0-9]+$' "$mq_workflow_asset" || true)"
test "${pinned_with_version_count:-0}" = "$uses_step_count" || fail 'ci.merge-queue.yml: every pinned action must carry a trailing # vX.Y.Z comment'
if rg -qi 'certify|expected_sha|statuses' "$mq_workflow_asset"; then
  fail 'ci.merge-queue.yml: exposes review-tool or dispatch state'
fi
if command -v actionlint >/dev/null; then
  actionlint "$mq_workflow_asset"
fi

# The rulesets are the policy's queue and direct modes, as policy.sh normalizes live rules.
for rs in "$mq_ruleset_asset" "$direct_variant_ruleset_asset"; do
  jq -e '.target == "branch" and .enforcement == "active" and .conditions.ref_name.include == ["~DEFAULT_BRANCH"] and .bypass_actors == []' "$rs" >/dev/null || fail "$(basename "$rs"): default branch, active, no bypass actors"
done
jq '[.rules[] | . + {ruleset_id: 1}]' "$mq_ruleset_asset" > "$tmp/mq-rules-queue.json"
test -z "$(ciq ciq_rules_mismatches "$mq_policy_asset" "$tmp/mq-rules-queue.json" queue)" || fail "ruleset.merge-queue.json: must match merge-queue.json in queue mode:
$(ciq ciq_rules_mismatches "$mq_policy_asset" "$tmp/mq-rules-queue.json" queue)"
jq '[.rules[] | . + {ruleset_id: 1}]' "$direct_variant_ruleset_asset" > "$tmp/mq-rules-direct.json"
test -z "$(ciq ciq_rules_mismatches "$mq_policy_asset" "$tmp/mq-rules-direct.json" direct)" || fail "ruleset.direct-variant.json: must match merge-queue.json in direct mode:
$(ciq ciq_rules_mismatches "$mq_policy_asset" "$tmp/mq-rules-direct.json" direct)"

# select-ci-asset.sh: the variant for an active policy, a pending policy or a merge_group
# workflow (literal, or spelled with a YAML escape that only yq reads); ci.yml otherwise.
# Sets sel_out and sel_rc.
select_in() { # dir [env...]
  sel_dir="$1"; shift
  set +e
  sel_out="$(env "$@" "$BASH" "$select_asset" "$sel_dir" 2>&1)"
  sel_rc=$?
  set -e
}
expect_selection() { # dir want label [env...]
  sel_want="$2"; sel_label="$3"; sel_dir="$1"; shift 3
  select_in "$sel_dir" "$@"
  test "$sel_rc" -eq 0 && test "$sel_out" = "$sel_want" || fail "select-ci-asset.sh: $sel_label must print $sel_want; got $sel_rc:
$sel_out"
}
seldir="$tmp/select"
make_conformant_repo "$seldir"
expect_selection "$seldir" ci.yml 'the direct standard'
cp "$mq_policy_asset" "$seldir/.github/merge-queue.json"
expect_selection "$seldir" ci.merge-queue.yml 'an active policy'
mv "$seldir/.github/merge-queue.json" "$seldir/.github/merge-queue.pending.json"
expect_selection "$seldir" ci.merge-queue.yml 'a pending policy'
rm "$seldir/.github/merge-queue.pending.json"
printf 'name: queue\non:\n  merge_group:\njobs: {}\n' > "$seldir/.github/workflows/queue.yml"
expect_selection "$seldir" ci.merge-queue.yml 'a merge_group workflow'
printf '%s\n' 'name: queue' 'on: [pull_request, "merge\x5fgroup"]' 'jobs: {}' > "$seldir/.github/workflows/queue.yml"
expect_selection "$seldir" ci.merge-queue.yml 'an escaped merge_group trigger'
mkdir -p "$tmp/path-no-yq"
for tool in grep jq cat git find mktemp rm; do ln -s "$(command -v "$tool")" "$tmp/path-no-yq/$tool"; done
select_in "$seldir" PATH="$tmp/path-no-yq"
test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: an escape it cannot read without yq must exit 2; got $sel_rc:
$sel_out"
printf '%s\n' "$sel_out" | rg -Fq 'yq' || fail "select-ci-asset.sh: must name yq when it needs it:
$sel_out"
printf '%s\n' 'name: queue' 'on: [workflow_dispatch]  # C:\tools' 'jobs: {}' > "$seldir/.github/workflows/queue.yml"
expect_selection "$seldir" ci.yml 'a backslash without a merge_group trigger'
set +e
"$BASH" "$select_asset" >/dev/null 2>&1; sel_rc=$?
set -e
test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: no argument must exit 2; got $sel_rc"
select_in "$tmp/does-not-exist"
test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: a missing directory must exit 2; got $sel_rc"
# The selector answers for the repository that holds the path: a subdirectory reads the
# repository's .github, and a path outside any git repository is exit 2.
mkdir -p "$seldir/sub/dir" "$tmp/not-a-repo"
cp "$mq_policy_asset" "$seldir/.github/merge-queue.pending.json"
expect_selection "$seldir/sub/dir" ci.merge-queue.yml 'a subdirectory of a variant repository'
rm "$seldir/.github/merge-queue.pending.json"
select_in "$tmp/not-a-repo"
test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: a path outside a git repository must exit 2; got $sel_rc:
$sel_out"
# A dot-prefixed workflow is refused, as mq mode refuses it: exit 2 naming the file.
for spoof in .spoof.yml .spoof.yaml; do
  printf 'name: spoof\non:\n  merge_group:\njobs: {}\n' > "$seldir/.github/workflows/$spoof"
  select_in "$seldir"
  test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: a dot-prefixed workflow $spoof must exit 2; got $sel_rc:
$sel_out"
  printf '%s\n' "$sel_out" | rg -Fq "$spoof" || fail "select-ci-asset.sh: must name the dot-prefixed workflow:
$sel_out"
  rm "$seldir/.github/workflows/$spoof"
done
# "No signal" needs a successful read: an unreadable workflow is exit 2 naming it.
if test "$(id -u)" -ne 0; then
  chmod 000 "$seldir/.github/workflows/queue.yml"
  select_in "$seldir"
  chmod 644 "$seldir/.github/workflows/queue.yml"
  test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: an unreadable workflow must exit 2; got $sel_rc:
$sel_out"
  printf '%s\n' "$sel_out" | rg -Fq 'queue.yml' || fail "select-ci-asset.sh: must name the unreadable workflow:
$sel_out"
fi
# Inventory first: every *.yml and *.yaml entry passes before any decision, so neither a
# policy file nor an earlier trigger ends discovery before a later entry is checked.
expect_refusal() { # dir name label
  select_in "$1"
  test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: $3 must exit 2; got $sel_rc:
$sel_out"
  printf '%s\n' "$sel_out" | rg -Fq -- "$2" || fail "select-ci-asset.sh: $3 must name $2:
$sel_out"
}
cp "$mq_policy_asset" "$seldir/.github/merge-queue.json"
ln -s "$seldir/no-such-target.yml" "$seldir/.github/workflows/z.yml"
expect_refusal "$seldir" z.yml 'a dangling workflow after an active policy'
rm "$seldir/.github/workflows/z.yml"
mkdir "$seldir/.github/workflows/dir.yml"
expect_refusal "$seldir" dir.yml 'a directory named like a workflow'
rmdir "$seldir/.github/workflows/dir.yml"
rm "$seldir/.github/merge-queue.json"
printf 'name: a\non:\n  merge_group:\njobs: {}\n' > "$seldir/.github/workflows/a.yml"
if test "$(id -u)" -ne 0; then
  printf 'name: z\non: [workflow_dispatch]\njobs: {}\n' > "$seldir/.github/workflows/z.yml"
  chmod 000 "$seldir/.github/workflows/z.yml"
  expect_refusal "$seldir" z.yml 'a permission-denied workflow after a trigger'
  rm -f "$seldir/.github/workflows/z.yml"
fi
rm "$seldir/.github/workflows/a.yml"
for spoof in .yml .yaml; do
  printf 'name: spoof\non:\n  merge_group:\njobs: {}\n' > "$seldir/.github/workflows/$spoof"
  expect_refusal "$seldir" "workflows/$spoof" "an extension-only workflow name $spoof"
  rm "$seldir/.github/workflows/$spoof"
done
if test "$(id -u)" -ne 0; then
  chmod 000 "$seldir/.github/workflows"
  select_in "$seldir"
  chmod 755 "$seldir/.github/workflows"
  test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: an unreadable .github/workflows must exit 2; got $sel_rc:
$sel_out"
  printf '%s\n' "$sel_out" | rg -Fq '.github/workflows' || fail "select-ci-asset.sh: must name the unreadable directory:
$sel_out"
fi
expect_selection "$seldir" ci.yml 'the direct standard after the refusals are removed'

# A repository on the variant, from the skill's assets with the sentinel filled in.
make_variant_repo() { # dir workflow policy
  dir="$1"
  mkdir -p "$dir/.github/workflows" "$dir/scripts"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.email ci-skill-test@example.invalid
  git -C "$dir" config user.name ci-skill-test
  cp "$2" "$dir/.github/workflows/ci.yml"
  cp "$3" "$dir/.github/merge-queue.json"
  cp "$ciq_lib" "$dir/scripts/ci-queue-policy.sh"
  chmod +x "$dir/scripts/ci-queue-policy.sh"
  cp "$classify" "$dir/scripts/ci-classify.sh"
  cp "$taskfile_asset" "$dir/Taskfile.yml"
  for lane in $(yq -r '.jobs | keys | .[] | select(. != "ci-required")' "$2"); do
    yq -i ".tasks[\"$lane\"] = {\"cmds\": [\"echo $lane\"]}" "$dir/Taskfile.yml"
  done
  printf 'module example.test\n\ngo 1.22\n' > "$dir/go.mod"
  git -C "$dir" add . && git -C "$dir" commit -qm variant
}

vconf="$tmp/variant"
make_variant_repo "$vconf" "$filled_wf" "$filled_policy"
run_audit "$vconf"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: a variant repository from the assets must be conformant; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq -- '- None. Repository conforms to the standard.' || fail "audit: conformant variant must report no deviations:
$out"
printf '%s\n' "$out" | rg -Fq 'merge-queue variant' || fail "audit: must say it audited the merge-queue variant:
$out"

# A dot-prefixed workflow stops the audit of either standard: the selector refuses it, and
# a selector failure is exit 2, not a fallback to the direct standard.
for spoof_base in "$conf" "$vconf"; do
  spoof_repo="$tmp/spoof-$(basename "$spoof_base")"
  rm -rf "$spoof_repo"; cp -R "$spoof_base" "$spoof_repo"
  printf 'name: spoof\non:\n  merge_group:\njobs: {}\n' > "$spoof_repo/.github/workflows/.spoof.yml"
  run_audit "$spoof_repo"; out="$audit_out"
  test "$audit_rc" -eq 2 || fail "audit: a dot-prefixed workflow in $(basename "$spoof_base") must exit 2; got $audit_rc:
$out"
  printf '%s\n' "$out" | rg -Fq '.spoof.yml' || fail "audit: must name the dot-prefixed workflow:
$out"
done
# The same refusals reach the audit: a dangling workflow beside an active policy, a
# permission-denied workflow after a trigger, and extension-only names.
audit_refuses() { # base name label: run_audit on a copy prepared by the caller's prep_entry
  refuse_repo="$tmp/refuse-$(basename "$1")"
  rm -rf "$refuse_repo"; cp -R "$1" "$refuse_repo"
  prep_entry "$refuse_repo/.github/workflows"
  run_audit "$refuse_repo"; out="$audit_out"
  chmod -R u+rwX "$refuse_repo" 2>/dev/null || true
  test "$audit_rc" -eq 2 || fail "audit: $3 must exit 2; got $audit_rc:
$out"
  printf '%s\n' "$out" | rg -Fq -- "$2" || fail "audit: $3 must name $2:
$out"
}
prep_entry() { ln -s "$1/no-such-target.yml" "$1/z.yml"; }
audit_refuses "$vconf" z.yml 'a dangling workflow beside an active policy'
if test "$(id -u)" -ne 0; then
  prep_entry() {
    printf 'name: a\non:\n  merge_group:\njobs: {}\n' > "$1/a.yml"
    printf 'name: z\non: [workflow_dispatch]\njobs: {}\n' > "$1/z.yml"
    chmod 000 "$1/z.yml"
  }
  audit_refuses "$conf" z.yml 'a permission-denied workflow after a trigger'
fi
prep_entry() { printf 'name: spoof\non:\n  merge_group:\njobs: {}\n' > "$1/.yml"; }
audit_refuses "$conf" 'workflows/.yml' 'an extension-only .yml workflow'
prep_entry() { printf 'name: spoof\non:\n  merge_group:\njobs: {}\n' > "$1/.yaml"; }
audit_refuses "$vconf" 'workflows/.yaml' 'an extension-only .yaml workflow'
# GitHub does not read workflows through a linked directory: a symlinked .github or
# .github/workflows is refused before any inventory, by the selector and the audit alike.
linked_refuses() { # name linked-path label: $linked_repo prepared by the caller
  select_in "$linked_repo"
  test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: $3 must exit 2; got $sel_rc:
$sel_out"
  printf '%s\n' "$sel_out" | rg -Fq -- "$2 is a symlink" || fail "select-ci-asset.sh: $3 must name $2:
$sel_out"
  run_audit "$linked_repo"; out="$audit_out"
  test "$audit_rc" -eq 2 || fail "audit: $3 must exit 2; got $audit_rc:
$out"
  printf '%s\n' "$out" | rg -Fq -- "$2 is a symlink" || fail "audit: $3 must name $2:
$out"
}
linked_copy() { # name: a fresh copy of the variant repository (active policy) and an outside directory
  linked_repo="$tmp/linked-$1"; linked_ext="$tmp/linked-ext-$1"
  rm -rf "$linked_repo" "$linked_ext"; cp -R "$vconf" "$linked_repo"; mkdir -p "$linked_ext"
}
linked_copy wf-dangling
mv "$linked_repo/.github/workflows" "$linked_ext/workflows"
ln -s "$linked_ext/workflows" "$linked_repo/.github/workflows"
ln -s "$linked_ext/no-such-target.yml" "$linked_ext/workflows/z.yml"
linked_refuses wf-dangling .github/workflows 'a linked .github/workflows holding a dangling z.yml'
linked_copy wf-spoof
mv "$linked_repo/.github/workflows" "$linked_ext/workflows"
ln -s "$linked_ext/workflows" "$linked_repo/.github/workflows"
printf 'name: spoof\non:\n  merge_group:\njobs: {}\n' > "$linked_ext/workflows/.spoof.yml"
linked_refuses wf-spoof .github/workflows 'a linked .github/workflows holding .spoof.yml'
linked_copy github
mv "$linked_repo/.github" "$linked_ext/github"
ln -s "$linked_ext/github" "$linked_repo/.github"
linked_refuses github .github 'a linked .github'

# One entry-type rule for every checkout input: a regular in-tree file (or a real
# directory for .github, .github/workflows and scripts), with no symlink on any component.
# Anything else is refused by the selector and the audit alike (exit 2), naming the path.
entry_refuses() { # name text label: $linked_repo prepared by the caller
  select_in "$linked_repo"
  test "$sel_rc" -eq 2 || fail "select-ci-asset.sh: $3 must exit 2; got $sel_rc:
$sel_out"
  printf '%s\n' "$sel_out" | rg -Fq -- "$2" || fail "select-ci-asset.sh: $3 must name $2:
$sel_out"
  run_audit "$linked_repo"; out="$audit_out"
  test "$audit_rc" -eq 2 || fail "audit: $3 must exit 2; got $audit_rc:
$out"
  printf '%s\n' "$out" | rg -Fq -- "$2" || fail "audit: $3 must name $2:
$out"
}
linked_copy wf-file-link
cp "$linked_repo/.github/workflows/ci.yml" "$linked_ext/extra.yml"
ln -s "$linked_ext/extra.yml" "$linked_repo/.github/workflows/extra.yml"
entry_refuses wf-file-link 'workflows/extra.yml is a symlink' 'a resolvable symlinked workflow beside an active policy'
linked_copy policy-link
mv "$linked_repo/.github/merge-queue.json" "$linked_ext/merge-queue.json"
ln -s "$linked_ext/merge-queue.json" "$linked_repo/.github/merge-queue.json"
entry_refuses policy-link 'merge-queue.json is a symlink' 'a symlinked active policy'
linked_copy policy-dangling
mv "$linked_repo/.github/merge-queue.json" "$linked_repo/.github/merge-queue.pending.json"
ln -s "$linked_ext/no-such-policy.json" "$linked_repo/.github/merge-queue.json"
entry_refuses policy-dangling 'merge-queue.json is a symlink' 'a dangling active-policy link beside a valid pending policy'
linked_copy pending-dir
mkdir "$linked_repo/.github/merge-queue.pending.json"
entry_refuses pending-dir 'merge-queue.pending.json' 'a pending policy that is a directory beside a valid active policy'
linked_copy workflows-file
rm -rf "$linked_repo/.github/workflows"
printf 'not a directory\n' > "$linked_repo/.github/workflows"
entry_refuses workflows-file '.github/workflows' 'a regular file at .github/workflows'
# The control: a regular conformant checkout passes both.
expect_selection "$vconf" ci.merge-queue.yml 'a regular conformant variant checkout'
run_audit "$vconf"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: a regular conformant variant checkout must exit 0; got $audit_rc:
$out"

# Each mutation of the variant repository produces its named deviation and exit 3.
vmutate() { # code, yq-expression on ci.yml, [jq program on the policy]
  d="$tmp/vmut-$1"
  rm -rf "$d"; make_variant_repo "$d" "$filled_wf" "$filled_policy"
  yq -i "$2" "$d/.github/workflows/ci.yml"
  if test -n "${3:-}"; then
    jq "$3" "$d/.github/merge-queue.json" > "$d/policy.tmp" && mv "$d/policy.tmp" "$d/.github/merge-queue.json"
  fi
  run_audit "$d"; out="$audit_out"
  test "$audit_rc" -eq 3 || fail "audit: variant $1 fixture must exit 3; got $audit_rc:
$out"
  expect_deviation "$out" "$1"
}
# cache: removing only cache: false, and separately adding a cache action
vmutate CI-CACHE 'del(.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache)'
vmutate CI-CACHE '.jobs["ci-required"].steps |= (.[0:4] + [{"uses":"actions/cache@0123456789abcdef0123456789abcdef01234567","if":.[1].if,"with":{"path":"~/go/pkg/mod","key":"go"}}] + .[4:])'
expect_deviation "$out" CI-SHAPE
# Both literal alternatives of the runner expression are classified: either one on a
# self-hosted label brings the job under the cache rule.
runner_pair() { # placeholder-label lane-label: a variant repository using them, cache enabled
  d="$tmp/vrunner"
  rm -rf "$d"; make_variant_repo "$d" "$filled_wf" "$filled_policy"
  E="\${{ ($queue_predicate) && '$1' || '$2' }}" yq -i '.jobs["ci-required"]["runs-on"] = strenv(E) | del(.jobs["ci-required"].steps[] | select(.uses | (. // "") | test("^actions/setup-go@")) | .with.cache)' "$d/.github/workflows/ci.yml"
  jq --arg a "$1" --arg b "$2" '.placeholder_label = $a | .lanes["ci-required"].runs_on = $b' "$d/.github/merge-queue.json" > "$d/policy.tmp" && mv "$d/policy.tmp" "$d/.github/merge-queue.json"
  run_audit "$d"; out="$audit_out"
}
runner_pair ubuntu-latest repo-ci-runner
expect_deviation "$out" CI-CACHE
runner_pair repo-placeholder-runner ubuntu-latest
expect_deviation "$out" CI-CACHE
runner_pair ubuntu-latest ubuntu-24.04
if printf '%s\n' "$out" | rg -Fq '`CI-CACHE`'; then
  fail "audit: a runner expression with two hosted labels must not be classified as self-hosted:
$out"
fi
# drift from the shared template
vmutate MQ-PLACEHOLDER-DIGEST '.' '.placeholder_sha256 = "0000000000000000000000000000000000000000000000000000000000000000"'
vmutate CI-SHAPE '.jobs["ci-required"]["timeout-minutes"] = 5'

# The template's sentinel workflow_contract_run is not an adoption, even though the
# workflow and the policy agree on it.
vtemplate="$tmp/variant-template"
make_variant_repo "$vtemplate" "$mq_workflow_asset" "$mq_policy_asset"
run_audit "$vtemplate"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: the template workflow_contract_run must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-CONTRACT-RUN
if printf '%s\n' "$out" | rg -Fq '`CI-SHAPE`'; then
  fail "audit: the template pair agrees on its shape:
$out"
fi

# The vendored scripts/ci-queue-policy.sh is the shared policy.sh, byte for byte.
vvendor="$tmp/variant-vendor"
make_variant_repo "$vvendor" "$filled_wf" "$filled_policy"
printf '# local edit\n' >> "$vvendor/scripts/ci-queue-policy.sh"
run_audit "$vvendor"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: an edited vendored ci-queue-policy.sh must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-VENDOR
cp "$ciq_lib" "$vvendor/scripts/ci-queue-policy.sh"
chmod -x "$vvendor/scripts/ci-queue-policy.sh"
run_audit "$vvendor"; out="$audit_out"
expect_deviation "$out" MQ-VENDOR
rm "$vvendor/scripts/ci-queue-policy.sh"
run_audit "$vvendor"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: a missing vendored ci-queue-policy.sh must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-VENDOR
# A symlink to the shared script is not a vendored copy, even with identical bytes.
ln -s "$ciq_lib" "$vvendor/scripts/ci-queue-policy.sh"
run_audit "$vvendor"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: a symlinked ci-queue-policy.sh must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-VENDOR
rm "$vvendor/scripts/ci-queue-policy.sh"
cp "$ciq_lib" "$vvendor/scripts/ci-queue-policy.sh"
chmod 755 "$vvendor/scripts/ci-queue-policy.sh"
run_audit "$vvendor"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: a restored regular executable copy must be conformant; got $audit_rc:
$out"
# A comparison that cannot read its input is a tool error naming both inputs, not drift.
if test "$(id -u)" -ne 0; then
  chmod 000 "$vvendor/scripts/ci-queue-policy.sh"
  run_audit "$vvendor"; out="$audit_out"
  chmod 755 "$vvendor/scripts/ci-queue-policy.sh"
  test "$audit_rc" -eq 2 || fail "audit: an unreadable vendored copy must exit 2; got $audit_rc:
$out"
  printf '%s\n' "$out" | rg -Fq 'scripts/ci-queue-policy.sh' || fail "audit: must name the vendored copy:
$out"
  printf '%s\n' "$out" | rg -Fq '_shared/ci-queue/policy.sh' || fail "audit: must name the shared policy.sh:
$out"
fi
# A linked scripts directory is no vendored copy either, even holding an identical
# executable copy outside the repository.
vlink_ext="$tmp/vendor-ext"
rm -rf "$vlink_ext"; mv "$vvendor/scripts" "$vlink_ext"
ln -s "$vlink_ext" "$vvendor/scripts"
run_audit "$vvendor"; out="$audit_out"
rm "$vvendor/scripts"; mv "$vlink_ext" "$vvendor/scripts"
test "$audit_rc" -eq 3 || fail "audit: a linked scripts directory must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-VENDOR
# Only a confirmed absence is the missing-file MQ-VENDOR: an unsearchable scripts directory
# holding a valid copy cannot be answered, so it is a tool error naming the path.
if test "$(id -u)" -ne 0; then
  chmod 600 "$vvendor/scripts"
  run_audit "$vvendor"; out="$audit_out"
  chmod 755 "$vvendor/scripts"
  test "$audit_rc" -eq 2 || fail "audit: an unsearchable scripts directory must exit 2; got $audit_rc:
$out"
  printf '%s\n' "$out" | rg -Fq "$vvendor/scripts" || fail "audit: must name the unsearchable scripts directory:
$out"
fi
# A regular file at scripts is a confirmed absence of the vendored copy: MQ-VENDOR, exit 3.
mv "$vvendor/scripts" "$tmp/vendor-scripts-aside"
printf 'not a directory\n' > "$vvendor/scripts"
run_audit "$vvendor"; out="$audit_out"
rm "$vvendor/scripts"; mv "$tmp/vendor-scripts-aside" "$vvendor/scripts"
test "$audit_rc" -eq 3 || fail "audit: a regular file at scripts must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-VENDOR
printf '%s\n' "$out" | rg -Fq 'scripts is not a directory' || fail "audit: must say scripts is not a directory:
$out"
run_audit "$vvendor"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: the restored vendored copy must be conformant again; got $audit_rc:
$out"

# Policy files: active, else pending; both, or a merge_group workflow with neither, deviate.
vfiles="$tmp/variant-files"
make_variant_repo "$vfiles" "$filled_wf" "$filled_policy"
cp "$filled_policy" "$vfiles/.github/merge-queue.pending.json"
run_audit "$vfiles"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: both policy files must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-POLICY-FILE
rm "$vfiles/.github/merge-queue.json"
run_audit "$vfiles"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: a pending policy alone (dormant adoption) must be conformant; got $audit_rc:
$out"
rm "$vfiles/.github/merge-queue.pending.json"
run_audit "$vfiles"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: a merge_group workflow without a policy must exit 3; got $audit_rc:
$out"
expect_deviation "$out" MQ-POLICY-FILE

# An invalid policy is a tool error (exit 2) quoting the schema error, never a shape finding.
vinvalid="$tmp/variant-invalid"
make_variant_repo "$vinvalid" "$filled_wf" "$filled_policy"
jq '.version = 2' "$filled_policy" > "$vinvalid/.github/merge-queue.json"
run_audit "$vinvalid"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: an invalid policy must exit 2; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq 'version: got 2, want 1' || fail "audit: an invalid policy must quote the schema error:
$out"

# mq and the shared library resolve beside the installed skill (<skill>/../_shared); a
# tree without them fails closed on the variant and leaves the direct standard alone.
skcopy="$tmp/skill-copy"
mkdir -p "$skcopy/_shared/ci-queue" "$skcopy/_shared/scripts"
cp -R "$skill_root" "$skcopy/standardize-github-ci"
cp "$ciq_lib" "$ciq_placeholder" "$skcopy/_shared/ci-queue/"
copy_audit() { # dir [env...]: sets audit_out and audit_rc
  dir="$1"; shift
  set +e
  audit_out="$(env "$@" "$BASH" "$skcopy/standardize-github-ci/scripts/audit-ci.sh" "$dir" 2>&1)"
  audit_rc=$?
  set -e
}
copy_audit "$vconf"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: a missing mq on the variant path must exit 2; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq '_shared/scripts/mq' || fail "audit: a missing mq must be named:
$out"
copy_audit "$conf"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: the direct standard needs no mq; got $audit_rc:
$out"
cp "$mq_bin" "$skcopy/_shared/scripts/mq"
rm "$skcopy/_shared/ci-queue/policy.sh"
copy_audit "$vconf"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: a missing policy.sh on the variant path must exit 2; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq '_shared/ci-queue/policy.sh' || fail "audit: a missing policy.sh must be named:
$out"
cp "$ciq_lib" "$skcopy/_shared/ci-queue/policy.sh"
rm "$skcopy/_shared/ci-queue/placeholder.sh"
copy_audit "$vconf"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: a missing placeholder.sh on the variant path must exit 2; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq '_shared/ci-queue/placeholder.sh' || fail "audit: a missing placeholder.sh must be named:
$out"
cp "$ciq_placeholder" "$skcopy/_shared/ci-queue/placeholder.sh"
# The audit's global tool check (require_command) stops every audit without yq.
mkdir -p "$tmp/path-audit-no-yq"
for tool in git jq; do ln -s "$(command -v "$tool")" "$tmp/path-audit-no-yq/$tool"; done
copy_audit "$vconf" PATH="$tmp/path-audit-no-yq"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: the require_command check must stop an audit without yq; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq 'required command not found: yq' || fail "audit: the require_command check must name yq:
$out"

# A failing mq is a tool error, never a conformant audit: a stub mq beside the copied skill
# exits 2 for one command and runs the real mq for the others.
stub_mq() { # command
  printf '#!/usr/bin/env bash\nif [ "$1" = %s ]; then printf "stub mq: %%s failed\\n" "$1" >&2; exit 2; fi\nexec bash %q "$@"\n' "$1" "$mq_bin" > "$skcopy/_shared/scripts/mq"
  chmod +x "$skcopy/_shared/scripts/mq"
}
stub_mq shape
copy_audit "$vconf"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: a failing mq shape must exit 2; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq 'stub mq: shape failed' || fail "audit: must report the mq shape failure:
$out"

# Reading, sourcing or hashing a shared dependency is a tool error (exit 2) naming the file
# or the tool, never exit 1 and never placeholder drift. A fresh copied installation.
skdeps="$tmp/skill-copy-deps"
mkdir -p "$skdeps/_shared/ci-queue" "$skdeps/_shared/scripts"
cp -R "$skill_root" "$skdeps/standardize-github-ci"
cp "$ciq_lib" "$ciq_placeholder" "$skdeps/_shared/ci-queue/"
cp "$mq_bin" "$skdeps/_shared/scripts/mq"
deps_audit() { # [env...]: sets audit_out and audit_rc
  set +e
  audit_out="$(env "$@" "$BASH" "$skdeps/standardize-github-ci/scripts/audit-ci.sh" "$vconf" 2>&1)"
  audit_rc=$?
  set -e
}
deps_audit; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: the copied installation control must exit 0; got $audit_rc:
$out"
if test "$(id -u)" -ne 0; then
  for dep in ci-queue/policy.sh ci-queue/placeholder.sh scripts/mq; do
    chmod 000 "$skdeps/_shared/$dep"
    deps_audit; out="$audit_out"
    chmod 755 "$skdeps/_shared/$dep"
    test "$audit_rc" -eq 2 || fail "audit: an unreadable _shared/$dep must exit 2; got $audit_rc:
$out"
    printf '%s\n' "$out" | rg -Fq "_shared/$dep" || fail "audit: must name the unreadable _shared/$dep:
$out"
    if printf '%s\n' "$out" | rg -Fq 'MQ-PLACEHOLDER-DIGEST'; then
      fail "audit: an unreadable _shared/$dep is not placeholder drift:
$out"
    fi
  done
fi
# A failing checksum tool: stubs for both tools ciq_sha256 may use.
mkdir -p "$tmp/path-bad-sha"
for tool in sha256sum shasum; do
  printf '#!/bin/sh\necho "%s: simulated failure" >&2\nexit 1\n' "$tool" > "$tmp/path-bad-sha/$tool"
  chmod +x "$tmp/path-bad-sha/$tool"
done
deps_audit PATH="$tmp/path-bad-sha:$PATH"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: a failing checksum tool must exit 2; got $audit_rc:
$out"
if printf '%s\n' "$out" | rg -Fq 'MQ-PLACEHOLDER-DIGEST'; then
  fail "audit: a failing checksum tool is not placeholder drift:
$out"
fi
printf '%s\n' "$out" | rg -Fq 'placeholder.sh' || fail "audit: a failed digest must name the placeholder:
$out"
deps_audit; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: the restored copied installation must exit 0; got $audit_rc:
$out"

# Every rejection in the shared mutation corpus (_shared/scripts/testdata/mq/shape/mutations)
# reaches the audit: a GridCast-shaped
# repository (the canonical workflow and the example policy) is conformant, and each row
# yields its expected line (exit 3), or for an invalid policy its schema error (exit 2).
corpus="$tmp/mq-corpus"
"$BASH" "$mq_data/shape/materialize.sh" "$corpus" >/dev/null
gc="$tmp/gridcast-shape"
make_variant_repo "$gc" "$canonical" "$example_policy"
gc_restore() {
  cp "$canonical" "$gc/.github/workflows/ci.yml"
  cp "$example_policy" "$gc/.github/merge-queue.json"
  rm -f "$gc"/.github/workflows/*.others.yml
}
run_audit "$gc"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: the canonical workflow with the example policy must be conformant; got $audit_rc:
$out"
corpus_rows=0
while IFS=$'\t' read -r row_file row_prefix; do
  test -n "$row_file" || continue
  corpus_rows=$((corpus_rows + 1))
  gc_restore
  case "$row_file" in
    *.invalid.policy.json)
      cp "$corpus/$row_file" "$gc/.github/merge-queue.json"
      row_name="${row_file%.invalid.policy.json}"
      if test -f "$corpus/$row_name.yml"; then cp "$corpus/$row_name.yml" "$gc/.github/workflows/ci.yml"; fi
      row_rc=2 ;;
    *.policy.json) cp "$corpus/$row_file" "$gc/.github/merge-queue.json"; row_rc=3 ;;
    *.others.yml) cp "$corpus/$row_file" "$gc/.github/workflows/$row_file"; row_rc=3 ;;
    *.yml) cp "$corpus/$row_file" "$gc/.github/workflows/ci.yml"; row_rc=3 ;;
    *) fail "mutation corpus: unknown file $row_file" ;;
  esac
  run_audit "$gc"; out="$audit_out"
  test "$audit_rc" -eq "$row_rc" || fail "audit: mutation $row_file must exit $row_rc; got $audit_rc:
$out"
  printf '%s\n' "$out" | rg -Fq -- "$row_prefix" || fail "audit: mutation $row_file must report: $row_prefix
got:
$out"
done < "$corpus/expect.tsv"
gc_restore
test "$corpus_rows" -ge 50 || fail "audit: the mutation corpus has only $corpus_rows rows"

# Default-branch rules from a fixture: the mode follows from the rules (a merge_queue rule
# is queue; otherwise an active policy is direct and a pending one dormant), and policy.sh
# compares them; strictness is off in queue mode and on in direct mode.
mode_rules="$mq_data/mode/rules.json"
vrules() { # name jq-program-on-rules: writes $tmp/vrules-<name>.json
  jq "$2" "$mode_rules" > "$tmp/vrules-$1.json"
}
no_queue_rule='map(select(.type != "merge_queue"))'
strict_on='map(if .type == "required_status_checks" then .parameters.strict_required_status_checks_policy = true else . end)'
vrules queue-strict-off '.'
vrules queue-strict-on "$strict_on"
vrules direct-strict-on "$no_queue_rule | $strict_on"
vrules direct-strict-off "$no_queue_rule"
vrules dormant "$no_queue_rule | $strict_on | map(if .type == \"required_status_checks\" then .parameters.required_status_checks |= .[0:4] else . end)"
vrules missing-strict 'map(if .type == "required_status_checks" then del(.parameters.strict_required_status_checks_policy) else . end)'
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-queue-strict-off.json"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: queue rules with strict off must be conformant; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq 'Merge mode (from the rules): `queue`' || fail "audit: must report the queue mode:
$out"
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-queue-strict-on.json"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: queue rules with strict on must exit 3; got $audit_rc:
$out"
expect_deviation "$out" RULES-POLICY
printf '%s\n' "$out" | rg -Fq 'strict_required_status_checks_policy is true, want false' || fail "audit: must quote the strictness mismatch:
$out"
# A source that reads only once (a pipe) is compared as read, never read a second time empty.
run_audit "$gc" CI_AUDIT_RULESET_JSON=<(cat "$tmp/vrules-queue-strict-on.json"); out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: a one-shot rules source must still be compared; got $audit_rc:
$out"
# The rules text is exactly one top-level JSON array: a stream of arrays, empty text or
# malformed text is a tool error, never compared value by value.
for stream in queue-strict-off direct-strict-on; do
  cat "$tmp/vrules-$stream.json" "$tmp/vrules-$stream.json" > "$tmp/vrules-$stream-twice.json"
  run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-$stream-twice.json"; out="$audit_out"
  test "$audit_rc" -eq 2 || fail "audit: two concatenated $stream rules arrays must exit 2; got $audit_rc:
$out"
done
: > "$tmp/vrules-empty.json"
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-empty.json"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: empty rules text must exit 2; got $audit_rc:
$out"
printf '[{"type":' > "$tmp/vrules-malformed.json"
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-malformed.json"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: malformed rules text must exit 2; got $audit_rc:
$out"
# The direct standard's fixture path holds the same boundary.
cat "$good_rules" "$good_rules" > "$tmp/direct-rules-twice.json"
run_audit "$conf" CI_AUDIT_RULESET_JSON="$tmp/direct-rules-twice.json"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: two concatenated direct-standard rules arrays must exit 2; got $audit_rc:
$out"
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-direct-strict-on.json"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: direct rules with strict on must be conformant; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq 'Merge mode (from the rules): `direct`' || fail "audit: must report the direct mode:
$out"
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-direct-strict-off.json"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: direct rules with strict off must exit 3; got $audit_rc:
$out"
expect_deviation "$out" RULES-POLICY
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-missing-strict.json"; out="$audit_out"
test "$audit_rc" -eq 2 || fail "audit: rules missing a field the comparison needs must exit 2; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq 'is missing from the rules response' || fail "audit: must quote the missing field:
$out"
mv "$gc/.github/merge-queue.json" "$gc/.github/merge-queue.pending.json"
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-dormant.json"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: the dormant baseline with a pending policy must be conformant; got $audit_rc:
$out"
run_audit "$gc" CI_AUDIT_RULESET_JSON="$tmp/vrules-queue-strict-off.json"; out="$audit_out"
test "$audit_rc" -eq 3 || fail "audit: a merge_queue rule with only a pending policy must exit 3; got $audit_rc:
$out"
expect_deviation "$out" RULES-POLICY
mv "$gc/.github/merge-queue.pending.json" "$gc/.github/merge-queue.json"

# Live rules: mq mode against _shared/scripts/testdata/mq/fake-gh and the mode fixtures in
# _shared/scripts/testdata/mq/mode (o/r at main).
# Every read the audit and mq mode make is one line of the scenario's calls file; an
# unexpected call is recorded by the fake and fails the case.
git -C "$gc" remote add origin https://github.com/o/r.git
mq_ghbin="$tmp/mq-ghbin"
mkdir -p "$mq_ghbin"
printf '#!/usr/bin/env bash\nexec bash %q "$@"\n' "$fake_gh" > "$mq_ghbin/gh"
chmod +x "$mq_ghbin/gh"
raw_read='api -H Accept: application/vnd.github.raw+json'
live_scenario() { # name: a fresh scenario in the queue state
  live_dir="$tmp/mq-live/$1"
  mkdir -p "$live_dir/state"
  cp "$mq_data"/mode/* "$live_dir/"
  cp "$canonical" "$live_dir/ci.yml"
  cp "$example_policy" "$live_dir/policy.json"
  printf 'main\n' > "$live_dir/default-branch.txt"
  {
    printf '%s\t%s\n' 'api repos/o/r --jq .default_branch' default-branch.txt
    printf '%s\t%s\n' 'api repos/o/r' repo.json
    printf '%s\t%s\n' 'api repos/o/r/branches/main' branch.json
    printf '%s\t%s\n' 'api repos/o/r/git/trees/2222222222222222222222222222222222222222' tree-root.json
    printf '%s\t%s\n' 'api repos/o/r/git/trees/3333333333333333333333333333333333333333' tree-github.json
    printf '%s\t%s\n' 'api repos/o/r/git/trees/4444444444444444444444444444444444444444' tree-workflows.json
    printf '%s\t%s\n' "$raw_read repos/o/r/git/blobs/5555555555555555555555555555555555555555" ci.yml
    printf '%s\t%s\n' "$raw_read repos/o/r/git/blobs/6666666666666666666666666666666666666666" nightly.yml
    printf '%s\t%s\n' 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
    printf '%s\t%s\n' "$raw_read repos/o/r/git/blobs/7777777777777777777777777777777777777777" policy.json
    printf '%s\t%s\n' 'api repos/o/r/rulesets/100?includes_parents=true' ruleset.json
    printf '%s\t%s\n' 'api repos/o/r/actions/variables?per_page=100&page=1' variables.json
    printf '%s\t%s\n' 'api repos/o/r/actions/organization-variables?per_page=100&page=1' org-variables.json
    printf '%s\t%s\n' 'api --silent repos/o/r/branches/main/protection' 404
  } > "$live_dir/calls"
}
live_jq() { # name file jq-program: edits a scenario fixture in place
  jq "$3" "$tmp/mq-live/$1/$2" > "$tmp/mq-live/$1/$2.tmp" && mv "$tmp/mq-live/$1/$2.tmp" "$tmp/mq-live/$1/$2"
}
# Sets audit_out and audit_rc; fails on any call the scenario did not expect.
live_audit() { # name [cwd]
  live_dir="$tmp/mq-live/$1"
  set +e
  audit_out="$(cd "${2:-$live_dir}" && env PATH="$mq_ghbin:$PATH" CI_AUDIT_RULESET=live \
    MQ_TEST_SCENARIO="$live_dir" MQ_TEST_STATE="$live_dir/state" MQ_TEST_CALLS="$live_dir/calls.log" \
    "$audit" "$gc" 2>&1)"
  audit_rc=$?
  set -e
  if test -s "$live_dir/state/errors"; then
    fail "audit: live $1 made a call the scenario does not answer:
$(cat "$live_dir/state/errors")
$audit_out"
  fi
}
live_consumed() { # name: every read of the scenario was made
  live_left="$(MQ_TEST_SCENARIO="$tmp/mq-live/$1" MQ_TEST_STATE="$tmp/mq-live/$1/state" MQ_TEST_CALLS=/dev/null bash "$fake_gh" __mq_unconsumed)"
  test -z "$live_left" || fail "audit: live $1 left reads unmade:
$live_left"
}

live_scenario queue
live_audit queue
test "$audit_rc" -eq 0 || fail "audit: live queue mode with strict off must be conformant; got $audit_rc:
$audit_out"
printf '%s\n' "$audit_out" | rg -Fq 'Merge mode (`mq mode`): `queue`' || fail "audit: must report mq mode's answer:
$audit_out"
live_consumed queue

live_scenario direct
live_jq direct rules.json "$no_queue_rule | $strict_on"
live_jq direct variables.json '.total_count = 0 | .variables = []'
live_audit direct
test "$audit_rc" -eq 0 || fail "audit: live direct variant with strict on must be conformant; got $audit_rc:
$audit_out"
printf '%s\n' "$audit_out" | rg -Fq 'Merge mode (`mq mode`): `direct variant`' || fail "audit: must report the direct variant:
$audit_out"
live_consumed direct

live_scenario disagree
live_jq disagree rules.json "$strict_on"
live_audit disagree
test "$audit_rc" -eq 3 || fail "audit: live rules that disagree with the policy must exit 3; got $audit_rc:
$audit_out"
expect_deviation "$audit_out" RULES-MODE
printf '%s\n' "$audit_out" | rg -Fq 'hold: policy rules: strict_required_status_checks_policy is true, want false' || fail "audit: must quote the mq mode line:
$audit_out"

live_scenario transition
live_jq transition variables.json '.total_count = 0 | .variables = []'
live_audit transition
test "$audit_rc" -eq 3 || fail "audit: live hold: transition must exit 3; got $audit_rc:
$audit_out"
expect_deviation "$audit_out" RULES-MODE
printf '%s\n' "$audit_out" | rg -Fq 'hold: transition' || fail "audit: must quote the transition hold:
$audit_out"

live_scenario indeterminate
sed 's#rules\.json$#500#' "$tmp/mq-live/indeterminate/calls" > "$tmp/mq-live/indeterminate/calls.tmp"
mv "$tmp/mq-live/indeterminate/calls.tmp" "$tmp/mq-live/indeterminate/calls"
live_audit indeterminate
test "$audit_rc" -eq 2 || fail "audit: an indeterminate live read must exit 2; got $audit_rc:
$audit_out"
printf '%s\n' "$audit_out" | rg -Fq 'hold: indeterminate rules-500' || fail "audit: must quote the indeterminate hold:
$audit_out"

# Every other hold is a RULES-MODE deviation quoting the line.
live_scenario unsafe
live_jq unsafe rules.json "$no_queue_rule | $strict_on"
live_audit unsafe
test "$audit_rc" -eq 3 || fail "audit: live hold: unsafe must exit 3; got $audit_rc:
$audit_out"
expect_deviation "$audit_out" RULES-MODE
printf '%s\n' "$audit_out" | rg -Fq 'hold: unsafe variable-on-without-rule' || fail "audit: must quote the unsafe hold:
$audit_out"
live_scenario value
live_jq value variables.json '.variables[0].value = "ON"'
live_audit value
test "$audit_rc" -eq 3 || fail "audit: live hold: value must exit 3; got $audit_rc:
$audit_out"
expect_deviation "$audit_out" RULES-MODE
printf '%s\n' "$audit_out" | rg -Fq 'hold: value variable-not-on' || fail "audit: must quote the value hold:
$audit_out"

# The variant path: an unknown legacy-protection probe (anything but 200 or 404) is a tool
# error with the probe's diagnostic, not a RULES-LEGACY removal hint; 200 is a deviation.
protection_response() { # name status
  sed "s#/protection$(printf '\t')404\$#/protection$(printf '\t')$2#" "$tmp/mq-live/$1/calls" > "$tmp/mq-live/$1/calls.tmp"
  mv "$tmp/mq-live/$1/calls.tmp" "$tmp/mq-live/$1/calls"
}
live_scenario protection-403
protection_response protection-403 403
live_audit protection-403
test "$audit_rc" -eq 2 || fail "audit: a variant protection probe 403 must exit 2; got $audit_rc:
$audit_out"
printf '%s\n' "$audit_out" | rg -Fq 'protection' || fail "audit: must give the protection probe diagnostic:
$audit_out"
if printf '%s\n' "$audit_out" | rg -Fq 'RULES-LEGACY'; then
  fail "audit: an unreadable protection probe is not a removal hint:
$audit_out"
fi
live_scenario protection-200
protection_response protection-200 200
live_audit protection-200
test "$audit_rc" -eq 3 || fail "audit: variant legacy protection present must exit 3; got $audit_rc:
$audit_out"
expect_deviation "$audit_out" RULES-LEGACY

# mq mode failing (any exit but 0 and 3) is a tool error: the stub mq beside the copied
# skill exits 2 for mode.
stub_mq mode
live_scenario stub-mode
set +e
audit_out="$(cd "$tmp/mq-live/stub-mode" && env PATH="$mq_ghbin:$PATH" CI_AUDIT_RULESET=live \
  MQ_TEST_SCENARIO="$tmp/mq-live/stub-mode" MQ_TEST_STATE="$tmp/mq-live/stub-mode/state" MQ_TEST_CALLS="$tmp/mq-live/stub-mode/calls.log" \
  "$BASH" "$skcopy/standardize-github-ci/scripts/audit-ci.sh" "$gc" 2>&1)"
audit_rc=$?
set -e
test "$audit_rc" -eq 2 || fail "audit: a failing live mq mode must exit 2; got $audit_rc:
$audit_out"
printf '%s\n' "$audit_out" | rg -Fq 'stub mq: mode failed' || fail "audit: must report the mq mode failure:
$audit_out"

# A variant checkout against a plain remote (before the adoption PR merges): mq mode reads
# only step 1 and answers `direct`, which is a RULES-MODE deviation, not a tool failure (P2-15).
live_scenario plain
cp "$tmp/mq-live/plain/nightly.yml" "$tmp/mq-live/plain/ci.yml"
live_jq plain tree-github.json 'del(.tree[] | select(.path == "merge-queue.json"))'
live_jq plain rules.json "$no_queue_rule | $strict_on"
grep -Ev 'blobs/7777|rulesets/100|actions/(organization-)?variables' "$tmp/mq-live/plain/calls" > "$tmp/mq-live/plain/calls.tmp"
mv "$tmp/mq-live/plain/calls.tmp" "$tmp/mq-live/plain/calls"
live_audit plain
test "$audit_rc" -eq 3 || fail "audit: a variant checkout against a plain remote must exit 3; got $audit_rc:
$audit_out"
expect_deviation "$audit_out" RULES-MODE
printf '%s\n' "$audit_out" | rg -Fq 'mq mode reports `direct`; the target is still on the direct standard' || fail "audit: must quote mq mode's direct answer:
$audit_out"
live_consumed plain

# Checkout B audited from inside checkout A: the repository and default branch are B's.
other_checkout="$tmp/other-checkout"
make_conformant_repo "$other_checkout"
git -C "$other_checkout" remote add origin https://github.com/other/a.git
live_scenario from-other
live_audit from-other "$other_checkout"
test "$audit_rc" -eq 0 || fail "audit: checkout B audited from checkout A must read B's repository; got $audit_rc:
$audit_out"
live_consumed from-other
# The fixture mode and the local checks read B too: A's direct standard and files never leak in.
set +e
audit_out="$(cd "$other_checkout" && env CI_AUDIT_RULESET_JSON="$tmp/vrules-queue-strict-on.json" "$audit" "$gc" 2>&1)"
audit_rc=$?
set -e
test "$audit_rc" -eq 3 || fail "audit: checkout B's fixture comparison from checkout A must exit 3; got $audit_rc:
$audit_out"
printf '%s\n' "$audit_out" | rg -Fq 'Standard: merge-queue variant' || fail "audit: checkout B is the variant, not checkout A's standard:
$audit_out"
expect_deviation "$audit_out" RULES-POLICY

# The audit's own gh reads (default branch, legacy protection) go to github.com, the host
# mq uses, whatever GH_HOST the caller has. A wrapper records each call's host; another host
# answers the default-branch read with `trunk` and refuses everything else.
mq_hostbin="$tmp/mq-hostbin"
mkdir -p "$mq_hostbin"
{
  printf '#!/usr/bin/env bash\n'
  printf 'printf "%%s\\t%%s\\n" "${GH_HOST-unset}" "$*" >> "$MQ_TEST_STATE/hosts"\n'
  printf 'if [ "${GH_HOST-}" != github.com ]; then\n'
  printf '  case "$*" in *"--jq .default_branch"*) printf "trunk\\n"; exit 0 ;; esac\n'
  printf '  printf "wrong host %%s: %%s\\n" "${GH_HOST-unset}" "$*" >> "$MQ_TEST_STATE/errors"; exit 1\n'
  printf 'fi\n'
  printf 'exec bash %q "$@"\n' "$fake_gh"
} > "$mq_hostbin/gh"
chmod +x "$mq_hostbin/gh"
live_scenario host
set +e
audit_out="$(cd "$other_checkout" && env PATH="$mq_hostbin:$PATH" GH_HOST=ghe.example.invalid CI_AUDIT_RULESET=live \
  MQ_TEST_SCENARIO="$tmp/mq-live/host" MQ_TEST_STATE="$tmp/mq-live/host/state" MQ_TEST_CALLS="$tmp/mq-live/host/calls.log" \
  "$audit" "$gc" 2>&1)"
audit_rc=$?
set -e
if test -s "$tmp/mq-live/host/state/errors"; then
  fail "audit: a gh call left github.com or was not answered:
$(cat "$tmp/mq-live/host/state/errors")
$audit_out"
fi
test "$audit_rc" -eq 0 || fail "audit: the auxiliary reads must use github.com; got $audit_rc:
$audit_out"
for aux in 'api repos/o/r --jq .default_branch' 'api --silent repos/o/r/branches/main/protection'; do
  rg -Fxq "github.com	$aux" "$tmp/mq-live/host/state/hosts" || fail "audit: $aux must go to github.com:
$(cat "$tmp/mq-live/host/state/hosts")"
done
rg -Fq 'actions/variables' "$tmp/mq-live/host/calls.log" || fail "audit: mq mode must read the variables of the real default branch:
$(cat "$tmp/mq-live/host/calls.log")"
live_consumed host

# --- task ci end to end (only when `task` is installed)

# Proves the Taskfile branch, not just the classifier: the asset's docs-check and
# check bodies echo distinctive placeholder text, so the output names the lane taken.
if command -v task >/dev/null; then
  docs_marker="replace with the repository's documentation checks"
  check_marker="replace with the repository's format, vet, lint, test, and build checks"
  taskrun="$tmp/taskrun"
  make_conformant_repo "$taskrun"

  git -C "$taskrun" checkout -qb docs-only-change
  printf '# readme\n' > "$taskrun/README.md"
  git -C "$taskrun" add . && git -C "$taskrun" commit -qm docs
  task_out="$(cd "$taskrun" && task ci 2>&1)" || fail "task ci: failed on a docs-only diff:
$task_out"
  printf '%s\n' "$task_out" | rg -Fq "$docs_marker" || fail "task ci: docs-only diff must run docs-check; got:
$task_out"
  if printf '%s\n' "$task_out" | rg -Fq "$check_marker"; then
    fail "task ci: docs-only diff must not run check; got:
$task_out"
  fi

  git -C "$taskrun" checkout -q main
  git -C "$taskrun" checkout -qb source-change
  printf 'package pkg\n' > "$taskrun/pkg.go"
  git -C "$taskrun" add . && git -C "$taskrun" commit -qm source
  task_out="$(cd "$taskrun" && task ci 2>&1)" || fail "task ci: failed on a source diff:
$task_out"
  printf '%s\n' "$task_out" | rg -Fq "$check_marker" || fail "task ci: source diff must run check; got:
$task_out"

  # path-gated lane: a source change outside its globs reports not-applicable; a change inside runs the lane body
  platform_marker="replace with the repository's platform-specific checks"
  task_out="$(cd "$taskrun" && task ci-platform 2>&1)" || fail "task ci-platform: failed:
$task_out"
  printf '%s\n' "$task_out" | rg -Fq 'not applicable' || fail "task ci-platform: change outside its globs must report not applicable; got:
$task_out"
  mkdir -p "$taskrun/platform" && printf 'x\n' > "$taskrun/platform/windows.go"
  git -C "$taskrun" add . && git -C "$taskrun" commit -qm platform
  task_out="$(cd "$taskrun" && task ci-platform 2>&1)" || fail "task ci-platform: failed on a platform diff:
$task_out"
  printf '%s\n' "$task_out" | rg -Fq "$platform_marker" || fail "task ci-platform: platform diff must run the lane; got:
$task_out"
fi

# --- docs

policy="$skill_root/references/ci-policy.md"
rg -Fq 'types: [opened, synchronize, reopened, ready_for_review]' "$policy" || fail 'ci-policy.md: must state the trigger'
rg -Fq 'ci-<lane>' "$policy" || fail 'ci-policy.md: must define ci-<lane> jobs'
rg -Fq 'cross-runner artifact exchange' "$policy" || fail 'ci-policy.md: must define the needs: exception for cross-runner artifact exchange'
rg -Fq 'CI_MATCH_GLOBS' "$policy" || fail 'ci-policy.md: must describe path-gated ci-<lane> targets via CI_MATCH_GLOBS'
rg -Fq 'fold into `task check`' "$policy" || fail 'ci-policy.md: choice rule must include the fold-into-check branch'
rg -Fq 'hosted runner' "$policy" || fail 'ci-policy.md: Runners section must carry the hosted-runner cost rule'
rg -Fq 'toolchain setup step' "$policy" || fail 'ci-policy.md: must document the toolchain setup step as the variable slot (replace per toolchain, delete when none)'
rg -Fq 'toolchain setup step' "$skill_root/references/migration.md" || fail 'migration.md: apply must carry the toolchain setup slot allowance'
rg -Fq 'toolchain setup step' "$skill_root/SKILL.md" || fail 'SKILL.md: apply scope must carry the toolchain setup slot allowance'
head -8 "$workflow_asset" | rg -q 'toolchain setup slot' || fail 'ci.yml: header must name the toolchain setup slot among the allowed variations'
if head -8 "$workflow_asset" | rg -q 'change only `runs-on`\.'; then fail 'ci.yml: header must not claim runs-on is the only allowed change'; fi
rg -B1 -F 'actions/setup-go@' "$workflow_asset" | rg -q '^\s*#.*[Tt]oolchain' || fail 'ci.yml: the setup-go step must be marked as the toolchain slot with a comment'
rg -Fq 'cache: false' "$workflow_asset" || fail 'ci.yml: the setup-go step must set cache: false'
rg -Fq 'cache: false' "$policy" || fail 'ci-policy.md: must state the self-hosted cache: false rule'
rg -Fq 'GitHub Actions cache' "$policy" || fail 'ci-policy.md: must forbid the GitHub Actions cache on self-hosted labels'
rg -Fq 'CI-CACHE' "$policy" || fail 'ci-policy.md: must name the CI-CACHE/WF-CACHE audit codes'
rg -Fq 'cache: false' "$skill_root/SKILL.md" || fail 'SKILL.md: replacement toolchain setup must keep cache: false'
rg -Fq 'path-gated' "$skill_root/SKILL.md" || fail 'SKILL.md: audit checklist must record path-gated lanes and hosted runners'
rg -Fq 'glob variable' "$skill_root/references/migration.md" || fail 'migration.md: plan/apply must carry each gated lane glob variable'
rg -Fq 'path-gated' "$skill_root/references/migration.md" || fail 'migration.md: must tell migrators to path-gate conditional lanes inside the Taskfile'
if rg -qi 'never add `needs`' "$workflow_asset"; then fail 'ci.yml: header must not contradict the cross-runner exchange exception'; fi
rg -Fq 'upload-artifact' "$skill_root/SKILL.md" || fail 'SKILL.md: Apply must authorize the artifact steps an exchange needs'
if rg -q 'no job depends on another|`needs:` present' "$repo_root/docs/superpowers/specs/2026-08-18-simplify-ci-standard-design.md"; then fail 'spec: stale blanket needs: statements remain'; fi
rg -Fq 'strict' "$policy" || fail 'ci-policy.md: must require strict up-to-date'
rg -Fq 'squash' "$policy" || fail 'ci-policy.md: must require squash-only'
if rg -qi 'expected_sha|status bridge|ci:certify|ci-certify|workflow_dispatch.*certif|labeled' "$policy"; then
  fail 'ci-policy.md: must not describe dispatch/label certification'
fi

migration="$skill_root/references/migration.md"
rg -Fq 'gh pr ready' "$migration" || fail 'migration.md: must describe marking the PR ready'
rg -Fq 'every caller' "$migration" || fail 'migration.md: must require an inventory of every caller of a renamed or redefined Taskfile target'
rg -Fq 'for every caller found in §1.5, the purpose-named target it will call' "$migration" || fail 'migration.md §2: plan must map each caller to its purpose-named target'
rg -Fq 'Define the purpose-named targets planned in §2' "$migration" || fail 'migration.md §3: apply must define the targets and repoint callers'
rg -Fq 'never `task ci` or `task ci-<lane>`' "$policy" || fail 'ci-policy.md: non-required workflows must call purpose-named targets, never task ci or ci-<lane>'
rg -Fq 'cannot carry `timeout-minutes`' "$policy" || fail 'ci-policy.md: must qualify the timeout rule for reusable-workflow callers'
rg -Fq '`task release-gate`' "$policy" || fail 'ci-policy.md: tag-push release workflows must run task release-gate'
rg -Fq 'Every tag-push release workflow calls `task release-gate`' "$migration" || fail 'migration.md: must mandate task release-gate for tag-push workflows'
rg -Fq 'tag-push release workflows run `task release-gate`' "$skill_root/SKILL.md" || fail 'SKILL.md: audit guidance must name task release-gate'
rg -Fq 'never `task ci` or `task ci-<lane>`' "$skill_root/SKILL.md" || fail 'SKILL.md: audit summary must cover both task ci and task ci-<lane>'
rg -Fq 'gh pr merge --squash --match-head-commit' "$migration" || fail 'migration.md: must describe the exact-head squash merge'
rg -Fq 'assets/ruleset.json' "$migration" || fail 'migration.md: must apply the ruleset asset'
rg -Fq 'gh pr create --draft' "$migration" || fail 'migration.md: must open the migration PR as a draft'
if rg -qi 'expected_sha|ci:certify|ci-certify|status bridge' "$migration"; then
  fail 'migration.md: must not describe dispatch/label certification'
fi

skill_md="$skill_root/SKILL.md"
rg -Fq 'name: standardize-github-ci' "$skill_md" || fail 'SKILL.md: frontmatter name'
rg -Fq 'scripts/audit-ci.sh' "$skill_md" || fail 'SKILL.md: must run the audit'
rg -Fq 'references/ci-policy.md' "$skill_md" || fail 'SKILL.md: must load the policy'
rg -Fq 'references/migration.md' "$skill_md" || fail 'SKILL.md: must load the migration checklist'
if rg -qi 'dispatch-gated|expected_sha|ci:certify|status bridge|labeled' "$skill_md"; then
  fail 'SKILL.md: must not describe dispatch/label certification'
fi
if rg -qi 'dispatch|exact-head' "$skill_root/agents/openai.yaml"; then
  fail 'openai.yaml: stale description'
fi

rg -Fq 'skipped' "$policy" || fail 'ci-policy.md: must state the skipped-check mechanism'
rg -Fq 'post-ready' "$migration" || fail 'migration.md: must describe the post-ready run'
# A workflow run's `event` is the trigger name; the activity type lives in the
# payload, so no document may tell an agent to match on `event: ready_for_review`.
for doc in "$policy" "$migration" "$skill_md" "$repo_root/_shared/REVIEW-LOOP.md"; do
  if rg -Fq 'event: ready_for_review' "$doc"; then
    fail "$doc: a workflow run reports event: pull_request, never event: ready_for_review"
  fi
done
rg -Fq 'gh pr ready' "$skill_md" || fail 'SKILL.md: must describe marking the PR ready'
rg -Fq 'short_description: "Audit and apply the draft-gated CI standard and its merge-queue variant"' "$skill_root/agents/openai.yaml" || fail 'openai.yaml: short_description must match'
rg -Fq 'merge-queue variant' "$skill_root/agents/openai.yaml" || fail 'openai.yaml: default_prompt must name the merge-queue variant'

# Merge-queue variant: the policy defines it, the skill chooses it, migration owns the switches.
rg -Fq '## Merge-queue variant' "$policy" || fail 'ci-policy.md: must define the merge-queue variant'
for phrase in 'assets/ci.merge-queue.yml' 'assets/merge-queue.json' 'assets/ruleset.merge-queue.json' 'assets/ruleset.direct-variant.json' \
  'scripts/ci-queue-policy.sh' 'workflow_contract_run' 'mq shape' 'mq mode' 'direct variant' 'merge_group' 'MERGE_QUEUE'; do
  rg -Fq -- "$phrase" "$policy" || fail "ci-policy.md: the merge-queue variant must cover $phrase"
done
rg -Fq 'both literal labels' "$policy" || fail 'ci-policy.md: the cache rule must classify both literal labels of the runner expression'
rg -Fq 'pull_request_target`, or `merge_group`' "$policy" || fail 'ci-policy.md: non-required workflows must not use merge_group'
rg -Fq '`mq enqueue`' "$policy" || fail 'ci-policy.md: the agent convention must give the queue-mode path'
rg -Fq 'never `gh pr merge`' "$policy" || fail 'ci-policy.md: queue mode never merges with gh pr merge'
rg -Fq 'scripts/select-ci-asset.sh' "$skill_md" || fail 'SKILL.md: apply must choose the asset with select-ci-asset.sh'
rg -Fq 'assets/ci.merge-queue.yml' "$skill_md" || fail 'SKILL.md: apply must name the variant asset'
rg -Fq 'references/ci-policy.md#agent-convention' "$skill_md" || fail 'SKILL.md: the trust boundary must point at the queue-mode path'
if rg -Fq 'mq enqueue' "$skill_md"; then
  fail 'SKILL.md: the queue-mode path lives in ci-policy.md Agent convention, not restated here'
fi
rg -Fq 'The shared [review loop](../../_shared/REVIEW-LOOP.md#merge-path) is the canonical source for merge execution in every mode' "$policy" || fail 'ci-policy.md: the agent convention must delegate canonical merge execution to _shared/REVIEW-LOOP.md#merge-path'
if rg -Fq 'until the shared review loop carries it' "$policy"; then
  fail 'ci-policy.md: remove temporary bridge wording now that _shared/REVIEW-LOOP.md carries the queue path'
fi
rg -Fq '<skill-base-dir>/../_shared/scripts/mq' "$skill_md" || fail 'SKILL.md: must name the runnable mq path'
rg -Fq '<skill-base-dir>/../_shared/scripts/mq' "$policy" || fail 'ci-policy.md: must name the runnable mq path'
rg -Fq '<skill-base-dir>/../_shared/scripts/mq' "$migration" || fail 'migration.md: must name the runnable mq path'
for doc in "$skill_md" "$policy" "$migration"; do
  for phrase in 'organization-owned' 'allow_forking' 'private-fork policy' 'repository owner'; do
    rg -Fq -- "$phrase" "$doc" || fail "$doc: the merge-queue variant's eligibility must cover $phrase"
  done
done
rg -Fq 'direct variant' "$skill_md" || fail 'SKILL.md: validation must name the live variant modes'
rg -Fq 'scripts/select-ci-asset.sh' "$migration" || fail 'migration.md: must choose the asset with select-ci-asset.sh'
if rg -Fq 'wizard' "$migration"; then
  fail 'migration.md: must not point at a wizard that does not exist yet'
fi
# The cutover releases only after the allowed history is confirmed (Forward and Reactivation).
for phrase in 'exactly the activation commit and then the canary commit' 'only the canary commit' 'appeared and left' 'cutover exception'; do
  rg -Fq -- "$phrase" "$migration" || fail "migration.md: the release step must cover: $phrase"
done
# Rule-loss diagnosis reads every rules page before any recovery.
rg -Fq 'gh api --paginate repos/<o>/<r>/rules/branches/<default>' "$migration" || fail 'migration.md: rule-loss diagnosis must read every rules page'
rg -Fq 'leave the ruleset untouched' "$migration" || fail 'migration.md: an incomplete rules read must leave the ruleset untouched'
# Adoption prechecks the live rules and the check producers, read-only.
for phrase in 'legacy-only or unconfigured' 'dormant kind' 'every check context the live rules require'; do
  rg -Fq -- "$phrase" "$migration" || fail "migration.md: the Adopt precheck must cover: $phrase"
done
rg -Fq '§9 Adopt step 0' "$migration" || fail 'migration.md §2: planning must reference the Adopt precheck'
rg -Fq '§3–§5, §7 and §8' "$migration" || fail 'migration.md: re-standardize must not run §6'
rg -Fq 'queue admission follows the [Agent convention]' "$policy" || fail 'ci-policy.md: the responsibility row must split the direct sequence from queue admission'
rg -Fq 'any mq failure is exit 2' "$audit" || fail 'audit-ci.sh: the header must give the mq failure mapping'
# Policy change drains the queue itself; Adopt refuses a MERGE_QUEUE variable at either scope.
for phrase in 'native admissions' 'no entries' 'no `merge_group` run is active' 'An incomplete read keeps the hold'; do
  rg -Fq -- "$phrase" "$migration" || fail "migration.md: the policy-change drain must cover: $phrase"
done
if rg -Fq 'Hold and drain as in Forward step 2' "$migration"; then
  fail 'migration.md: a policy change drains the queue, not the direct-mode merge turns'
fi
# The policy-change hold covers every enqueuing session, and the ruleset write waits for the
# policy PR to land.
policy_change="$(awk '/^### Policy change/{on=1; print; next} on && /^##/{exit} on' "$migration")"
for phrase in 'announces the admission hold to every session that enqueues' 'names one coordinating session' \
  'confirms in its own thread that it has stopped `mq enqueue`' 'keeps the confirmations, as at cutover' \
  'a session that has not confirmed does not enqueue' 'The coordinator admits the policy PR as the sole entry with `mq enqueue`' \
  'Only after `mq wait` ends `merged` for that PR, the owner applies the matching ruleset' \
  'Any other outcome keeps the hold, skips the ruleset write and goes to the owner' 'The owner announces the release once `mq mode` reads `queue`'; do
  printf '%s\n' "$policy_change" | rg -Fq -- "$phrase" || fail "migration.md Policy change: must say: $phrase"
done
if printf '%s\n' "$policy_change" | rg -Fq 'merge-token holder'; then
  fail 'migration.md Policy change: the hold is announced to every enqueuing session, not left to the merge-token holder'
fi
for phrase in 'gh api --paginate repos/<o>/<r>/actions/variables' 'gh api --paginate repos/<o>/<r>/actions/organization-variables' 'case-insensitively' 'hold: policy pending-with-variable'; do
  rg -Fq -- "$phrase" "$migration" || fail "migration.md: the Adopt precheck must check MERGE_QUEUE: $phrase"
done
for heading in '### Adopt the variant' '### Re-standardize a variant repository' '### Forward: first activation' '### Reactivation after a rollback' '### Abort before the forward ruleset write' \
  '### Rollback to direct mode' '### Unexpected rule loss' '### Policy change'; do
  rg -Fq -- "$heading" "$migration" || fail "migration.md: missing owner procedure: $heading"
done
for phrase in 'hold-start SHA' 'hold: transition' 'hold: unsafe' 'workflow_contract_run' 'placeholder_sha256' 'autoMergeRequest' 'sole queue entry' 'inventory'; do
  rg -Fq -- "$phrase" "$migration" || fail "migration.md: the owner procedures must cover $phrase"
done

# --- shared review-loop protocol: one protocol, replacement decision, base updates
# Each phrase is an operative rule of _shared/REVIEW-LOOP.md, so removing or
# reversing the rule fails here, not only deleting its heading.
review_loop="$repo_root/_shared/REVIEW-LOOP.md"
require_loop_rule() {
  rg -Fq -- "$1" "$review_loop" || fail "_shared/REVIEW-LOOP.md: missing operative rule: $1"
}
# Fails on any live skill text still carrying retired review-loop wording, and on
# a failed search (rg exit 2), which must never read as "no matches".
reject_retired_wording() {
  local status=0 found
  found="$(cd "$repo_root" || exit 2
    rg -n --glob '!docs/**' --glob '!_releases/**' \
      --glob '!standardize-github-ci/scripts/test-skill.sh' "$@" .)" || status=$?
  case "$status" in
    0) fail "skills retain retired review-loop wording:
$found" ;;
    1) ;;
    *) fail "retired review-loop wording sweep failed (exit $status)" ;;
  esac
}

# One protocol: repositories supply facts and labelled exceptions, never loop rules.
require_loop_rule 'It is the only review-loop protocol'
require_loop_rule 'Review-loop exception:'
require_loop_rule 'A reference to a repository review-loop or contract-closure file that no longer exists means'
reject_retired_wording \
  -e 'stronger repository' -e "repository's review protocol" -e 'repository review protocol' \
  -e 'repository-specific overlays' -e 'repository-specific `docs/REVIEW-LOOP' \
  -e 'review/merge overlay' -e 'composing repository overlays' \
  -e 'composed review/validation/merge protocol' -e 'composed exact-head' \
  -e 'Repositories may overlay'

# Replacement review: one decision for the whole accepted fix set; polish by effect.
require_loop_rule 'once, for the whole accepted fix set from the initial review'
require_loop_rule 'Otherwise: fix, verify the accepted findings at the exact pushed head, then run one fully briefed replacement review.'
require_loop_rule 'if every fix-now finding is docs-only polish:'
require_loop_rule 'A change to a rule, command or instruction is never polish'
require_loop_rule 'apply the edits, skip another RAS review/verify cycle, run lightweight local docs checks, and report that the RAS rerun was skipped by policy; certify the final head as usual'
awk '/STOP, preserve the branch, and report the evidence/{stop=NR} /if every fix-now finding is docs-only polish:/{polish=NR} END{exit !(stop && polish > stop)}' "$review_loop" ||
  fail '_shared/REVIEW-LOOP.md: the docs-only polish exit must follow the family, history, and approach-stop checks'
reject_retired_wording \
  -e 'permit at most one fresh replacement' -e 'run at most one fully briefed replacement' \
  -e 'permitted by the baseline'

# Base updates: one ordered review decision; the updated head is always certified.
require_loop_rule '### When the default branch advances'
require_loop_rule "1. If the update needed conflict resolution, or any edit to the PR's own content to work with the new base, run one review of the updated head."
require_loop_rule '2. Otherwise, if the new base changes an interface or contract the PR relies on,'
require_loop_rule 'fix accepted `fix-now` findings and verify them at the exact pushed head unless every one is docs-only polish, run no further review'
require_loop_rule "A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first"
require_loop_rule 'If, after rule 3 carried the evidence forward,'
require_loop_rule '3. Otherwise, run no review. The review and verification evidence carries forward.'
require_loop_rule 'certify the updated head locally and require a successful post-ready `ci` run on it'
require_loop_rule 'Record every base update in the PR'
reject_retired_wording \
  -e 'repeat every review, certification' -e 'repeat review, local certification' \
  -e 'repeat every gate required by the repository protocol'

# --- post-merge CI health signal (opt-in)
# A non-required default-branch push workflow calling purpose-named targets conforms
# under both the direct standard and the merge-queue variant; wrong, multi-branch,
# or unfiltered branch pushes deviate with WF-PUSH-BRANCH when checkable without
# guessing an unknown offline default branch.
write_main_ci_wf() { # dest_dir push_block
  local dir="$1" push_block="$2"
  cat > "$dir/.github/workflows/main-ci.yml" <<YAML
name: main-ci
on:
$push_block
  workflow_dispatch:
concurrency:
  group: main-ci-authoritative
  cancel-in-progress: false
permissions:
  contents: read
jobs:
  main-race:
    runs-on: ubuntu-latest
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
      - run: task main-race
YAML
  git -C "$dir" add .github/workflows/main-ci.yml
  git -C "$dir" commit -qm main-ci
}

set_origin_head_main() { # repo_dir
  local dir="$1" head_sha
  head_sha="$(git -C "$dir" rev-parse HEAD)"
  git -C "$dir" update-ref refs/remotes/origin/main "$head_sha"
  git -C "$dir" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}

postmerge="$tmp/postmerge-main-ci"
make_conformant_repo "$postmerge"
set_origin_head_main "$postmerge"
write_main_ci_wf "$postmerge" '  push:
    branches:
      - main'
run_audit "$postmerge"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: non-required default-branch post-merge workflow must be conformant (direct):
$out"
printf '%s\n' "$out" | grep -Fq 'manual check: confirm `main-ci.yml` (`push.branches: [main]`)' \
  || fail "audit: single-branch post-merge workflow must report manual declaration/purpose check (direct):
$out"

postmerge_mq="$tmp/postmerge-main-ci-variant"
make_variant_repo "$postmerge_mq" "$filled_wf" "$filled_policy"
set_origin_head_main "$postmerge_mq"
write_main_ci_wf "$postmerge_mq" '  push:
    branches:
      - main'
run_audit "$postmerge_mq"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: non-required default-branch post-merge workflow must be conformant (merge-queue variant):
$out"

for mode in direct variant; do
  bad_branch="$tmp/postmerge-wrong-branch-$mode"
  if test "$mode" = direct; then
    make_conformant_repo "$bad_branch"
  else
    make_variant_repo "$bad_branch" "$filled_wf" "$filled_policy"
  fi
  set_origin_head_main "$bad_branch"
  write_main_ci_wf "$bad_branch" '  push:
    branches:
      - develop'
  run_audit "$bad_branch"; out="$audit_out"
  test "$audit_rc" -eq 3 && printf '%s\n' "$out" | grep -Fq '`WF-PUSH-BRANCH`' \
    || fail "audit: wrong single push branch [develop] must fail with WF-PUSH-BRANCH ($mode, rc=$audit_rc):
$out"
  # An ambient exported default_branch variable must never override origin/HEAD.
  default_branch=develop run_audit "$bad_branch"; out="$audit_out"
  test "$audit_rc" -eq 3 && printf '%s\n' "$out" | grep -Fq '`WF-PUSH-BRANCH`' \
    || fail "audit: exported default_branch env var must not override origin/HEAD ($mode, rc=$audit_rc):
$out"

  multi_branch="$tmp/postmerge-multi-branch-$mode"
  if test "$mode" = direct; then
    make_conformant_repo "$multi_branch"
  else
    make_variant_repo "$multi_branch" "$filled_wf" "$filled_policy"
  fi
  set_origin_head_main "$multi_branch"
  write_main_ci_wf "$multi_branch" '  push:
    branches:
      - main
      - feature'
  run_audit "$multi_branch"; out="$audit_out"
  test "$audit_rc" -eq 3 && printf '%s\n' "$out" | grep -Fq '`WF-PUSH-BRANCH`' \
    || fail "audit: multi-branch push [main, feature] must fail with WF-PUSH-BRANCH ($mode, rc=$audit_rc):
$out"
done

unfiltered_push="$tmp/postmerge-unfiltered-push"
make_conformant_repo "$unfiltered_push"
write_main_ci_wf "$unfiltered_push" '  push:'
run_audit "$unfiltered_push"; out="$audit_out"
test "$audit_rc" -eq 3 && printf '%s\n' "$out" | grep -Fq '`WF-PUSH-BRANCH`' \
  || fail "audit: unfiltered push trigger must fail with WF-PUSH-BRANCH (rc=$audit_rc):
$out"

offline_unknown_default="$tmp/postmerge-offline-unknown-default"
make_conformant_repo "$offline_unknown_default"
write_main_ci_wf "$offline_unknown_default" '  push:
    branches:
      - develop'
run_audit "$offline_unknown_default"; out="$audit_out"
test "$audit_rc" -eq 0 && printf '%s\n' "$out" | grep -Fq 'manual check: confirm `main-ci.yml` (`push.branches: [develop]`)' \
  || fail "audit: offline single-branch push without authoritative default branch must not guess main and must emit manual check (rc=$audit_rc):
$out"

# Filter-pattern metacharacters (+, leading !) must be rejected even when
# matching origin/HEAD, while non-leading ! (literal main!) stays accepted.
for bad_pat in 'main+' 'mai+n' 'release/v1+' '!main'; do
  pat_repo="$tmp/postmerge-pattern-$(printf '%s' "$bad_pat" | tr '/+!' '___')"
  make_conformant_repo "$pat_repo"
  write_main_ci_wf "$pat_repo" "  push:
    branches:
      - '$bad_pat'"
  run_audit "$pat_repo"; out="$audit_out"
  test "$audit_rc" -eq 3 && printf '%s\n' "$out" | grep -Fq '`WF-PUSH-BRANCH`' \
    || fail "audit: filter pattern '$bad_pat' must fail with WF-PUSH-BRANCH offline (rc=$audit_rc):
$out"
done

match_plus="$tmp/postmerge-matching-plus"
make_conformant_repo "$match_plus"
plus_head="$(git -C "$match_plus" rev-parse HEAD)"
git -C "$match_plus" update-ref refs/remotes/origin/release/v1+ "$plus_head"
git -C "$match_plus" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/release/v1+
write_main_ci_wf "$match_plus" "  push:
    branches:
      - 'release/v1+'"
run_audit "$match_plus"; out="$audit_out"
test "$audit_rc" -eq 3 && printf '%s\n' "$out" | grep -Fq '`WF-PUSH-BRANCH`' \
  || fail "audit: filter pattern 'release/v1+' must fail with WF-PUSH-BRANCH even when matching origin/HEAD (rc=$audit_rc):
$out"

literal_bang="$tmp/postmerge-literal-bang"
make_conformant_repo "$literal_bang"
write_main_ci_wf "$literal_bang" "  push:
    branches:
      - 'main!'"
run_audit "$literal_bang"; out="$audit_out"
test "$audit_rc" -eq 0 && printf '%s\n' "$out" | grep -Fq 'manual check: confirm `main-ci.yml` (`push.branches: [main!]`)' \
  || fail "audit: literal branch 'main!' without authoritative default must pass with manual check (rc=$audit_rc):
$out"
bang_head="$(git -C "$literal_bang" rev-parse HEAD)"
git -C "$literal_bang" update-ref 'refs/remotes/origin/main!' "$bang_head"
git -C "$literal_bang" symbolic-ref refs/remotes/origin/HEAD 'refs/remotes/origin/main!'
run_audit "$literal_bang"; out="$audit_out"
test "$audit_rc" -eq 0 && printf '%s\n' "$out" | grep -Fq 'manual check: confirm `main-ci.yml` (`push.branches: [main!]`)' \
  || fail "audit: literal branch 'main!' matching origin/HEAD must pass with manual check (rc=$audit_rc):
$out"

require_loop_rule 'any declared post-merge CI health query, verified base ref, and automated-incident OmniFocus exclusion'
require_loop_rule 'checking any declared [post-merge CI health](#post-merge-ci-health-opt-in) as that path requires'
require_loop_rule 'honoring any declared [automated-incident OmniFocus exclusion](#post-merge-ci-health-opt-in)'
require_loop_rule 'Then check any declared [post-merge CI health](#post-merge-ci-health-opt-in). Immediately before merging — after issue-reference, `mq evidence` (including any bounded backoff), and post-merge CI health checks complete — perform the final dispatch check: re-read live `headRefOid`, `baseRefName`, and `mq mode --base <target>`.'
require_loop_rule 'only when head, target, and direct mode remain unchanged, merge with `gh pr merge --squash --match-head-commit <head>`.'
require_loop_rule '### Post-merge CI health (opt-in)'
require_loop_rule 'this contract applies independently of merge mode. Repositories that declare no post-merge CI health query skip it with no behavior change.'
require_loop_rule '`green` and `pending` allow unrelated work to proceed. `red` and `unknown` hold unrelated merges and new unrelated queue admissions'
require_loop_rule 'Only a targeted fix-forward or revert PR resolving that failure (or an explicit operator override) may land while health is `red` or `unknown`.'
require_loop_rule 'run the health query immediately before merging, keeping existing serialized merge turns and exact-head recertification rules unchanged.'
require_loop_rule 'never introduce serialized local certification or recertification merely because another queued change landed first'
require_loop_rule 'queue-mode integration owns enforcing red-trunk behavior and recovery for already-enqueued entries'
require_loop_rule 'discover any repository-declared verified base ref from repository documentation or documented health query output, and resolve its revision when available; never invent a fallback ref'
require_loop_rule 'omit those automated incident issues from OmniFocus mirroring (both orchestrated and standalone); ordinary follow-up issues created from them retain normal OmniFocus updates.'
rg -Fq 'They may use `schedule`, `push: tags`, `workflow_dispatch`, or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`.' "$policy" \
  || fail 'ci-policy.md: must permit default-branch push strictly for repository-declared post-merge validation'
rg -Fq 'the audit reports `WF-PUSH-BRANCH`' "$policy" \
  || fail 'ci-policy.md: must document WF-PUSH-BRANCH and its manual verification boundaries'
rg -Fq 'check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in); `gh pr merge --squash --match-head-commit <head>`' "$policy" \
  || fail 'ci-policy.md: authoritative direct path must check declared post-merge CI health before gh pr merge'
rg -Fq 'check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) before admission; then admit the certified head with `mq enqueue`' "$policy" \
  || fail 'ci-policy.md: authoritative queue path must check declared post-merge CI health before mq enqueue'
rg -Fq 'or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`' "$migration" \
  || fail 'migration.md: must permit default-branch push strictly for repository-declared post-merge validation'
rg -Fq 'When `mq mode` (§9) reads `direct` or `direct variant`: check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in), then `gh pr merge --squash --match-head-commit <live-head-sha>` (after `mq evidence` in `direct variant`).' "$migration" \
  || fail 'migration.md: direct merge step must check declared post-merge CI health and direct-variant mq evidence before gh pr merge'
rg -Fq 'When it reads `queue`, follow [Queue mode](../../_shared/REVIEW-LOOP.md#queue-mode)' "$migration" \
  || fail 'migration.md: queue merge step must point to _shared/REVIEW-LOOP.md#queue-mode'
rg -Fq 'then merge the policy activation PR, which renames `.github/merge-queue.pending.json` to `.github/merge-queue.json`.' "$migration" \
  || fail 'migration.md: Forward activation merge must check declared post-merge CI health'
rg -Fq 'then admit the canary PR with `mq enqueue` and follow it with `mq wait` to `merged`.' "$migration" \
  || fail 'migration.md: Forward/reactivation canary admission must check declared post-merge CI health'
rg -Fq 'Check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) (holding on `red` or `unknown` unless a targeted recovery or explicit operator override applies). The coordinator admits the policy PR as the sole entry with `mq enqueue`, and follows it with `mq wait`.' "$migration" \
  || fail 'migration.md: Policy change admission must check declared post-merge CI health'
slice_skill="$repo_root/implement-architecture-slice/SKILL.md"
rg -Fq 'explicitly selects a discovered verified base revision during a `red` or `unknown` post-merge CI health hold' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must honor explicitly selected verified base revision for eligible fresh work during a hold'
rg -Fq 'default-branch push for repository-declared post-merge validation' "$repo_root/standardize-github-ci/scripts/audit-ci.sh" \
  || fail 'audit-ci.sh: WF-PR-TRIGGER remediation must mention default-branch push for repository-declared post-merge validation'
orchestrate_skill="$repo_root/orchestrate-architecture-program/SKILL.md"
orchestrate_workers="$repo_root/orchestrate-architecture-program/WORKERS.md"
rg -Fq '[post-merge CI health](../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in)' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: must link post-merge CI health'
rg -Fq 'and in direct mode serialize merge turns' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: merge-turn serialization must be scoped to direct mode'
rg -Fq 'scoped narrowly to automatically managed CI incident issues' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: OmniFocus exclusion must be narrowly scoped to automated CI incident issues'
rg -Fq 'keep merged status separate from post-merge verification and claim full post-merge verification complete only when the query returns `green` with evidence covering the program'\''s final merged commit' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: completion must require green covering final commit and keep merged status separate'
rg -Fq 'report `pending` as awaiting validation of that commit, `red` as failed, and `unknown` as indeterminate, including the health output, linked incident if present, and recovery direction.' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: completion must distinguish pending, red, and unknown reporting rules with incident evidence and recovery direction'
rg -Fq 'any declared post-merge CI health query and discovered verified base ref with its resolved revision' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: assignment must propagate health query and discovered verified base ref with resolved revision'
rg -Fq 'obtain its turn for direct-mode merges and for journal and shared status mutation (in both modes)' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: merge-turn prerequisite must be scoped to direct mode while preserving journal/status serialization in both modes'
rg -Fq 'plus the pre-merge post-merge-CI health verdict, covered/verified revision, and linked incident when declared' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: completion receipt must tie health verdict to covered/verified revision and linked incident'
rg -Fq 'any declared automated-incident OmniFocus exclusion' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: assignment must propagate narrow OmniFocus exclusion'

# --- two-path review loop and caller contract (Task 8)
for heading in '## Validation timing' '### Validation ownership' '### Merge path' '### Direct mode' '### Queue mode' '### Closure receipt'; do
  require_loop_rule "$heading"
done
require_loop_rule '<!-- mq-op:v1 op=<uuid> gen=1 -->'
require_loop_rule 'never publish them in GitHub PR comments, and never publish review-tool or RAS state in GitHub'
require_loop_rule 'reading a public UUID alone grants zero authority'
require_loop_rule 'verified state identity'
require_loop_rule 'every earlier generation is permanently retired and invalid'
require_loop_rule 'fails closed (`escalate`) and starts zero watchers; lease expiry or silence alone is never proof of termination'
require_loop_rule 'a live helper or dead launcher whose helper child survived blocks takeover and never authorizes `terminated_confirmed`'
require_loop_rule '& pid=$!; echo "$pid" > <file>.pid; wait "$pid"; rc=$?'
require_loop_rule '& pid=$!; echo "$pid" > <wait-file>.pid; wait "$pid"; rc=$?'
require_loop_rule 'When the active base `.github/merge-queue.json` declares `post_merge_health`, `mq enqueue` also re-runs the policy'\''s declared `command` from a clean `git archive` snapshot of the trusted `--assessed-base` commit'
require_loop_rule 'Verified health-only removals exit `17` (`health-hold`), stay ready without returning to draft or consuming the single `--retry-of`/`--infra-retry` allowance, and re-admit once health returns to `green` or `pending` via `--health-readmit <handle>`'
require_loop_rule 'Under strict R5 attribution, if the launching host becomes unreachable after `enqueuePullRequest` succeeds and before `event=admitted` is posted (an arbitrary crash or outage window, not necessarily brief)'
require_loop_rule 'Ownership stays protocol-level plus local atomic `mkdir` locks, with zero distributed coordination service in `mq`.'
require_loop_rule '<!-- mq-health-auth:v1 kind=recovery pr=<N> head=<40-hex> incident=<N> -->'
require_loop_rule 'separate `Health gate (pre)`/`Health hold (pre)` and `Health gate (post)`/`Health hold (post)` steps on `merge_group` (running the trusted base-revision `gate_script` and exiting `42` only on a verified unauthorized `red` verdict so broken scripts, missing dependencies, setup failures, and `unknown`/incomplete evidence fail `Health gate` directly and classify as ordinary exit `10`'
require_loop_rule 'If the mode flips to `queue` after valid direct CI completed, issue zero `gh pr merge` commands'
require_loop_rule 'if `mq mode --base <target>` reports `queue` for a non-default target branch, stop before queue certification or readying and report the unsupported target'
require_loop_rule 'perform the final dispatch check: re-read live `headRefOid`, `baseRefName`, and `mq mode --base <target>`'
require_loop_rule 'use `Refs #N` rather than auto-closing keywords in `queue` and `direct variant` modes'
require_loop_rule 'Before launching `mq enqueue` (in `queue` mode) or `gh pr merge` (in `direct variant` mode), read the PR'\''s `closingIssuesReferences`'
require_loop_rule '`escalate:` is a stable ambiguity — stop immediately and report to the owner without looping'
require_loop_rule 'Retargeting a PR invalidates prior hosted CI evidence in every mode'
require_loop_rule 'When `event=admitted` already published a `handle` for the operation (matched by `op` and `entry_id` across the verified generation chain)'
require_loop_rule '- `refused`: definitive pre-admission `new-op` exit (`12`, `14`, or `15` — never `20` indeterminate)'
require_loop_rule 'in `direct variant`, `mq evidence` requires a `ReadyForReviewEvent` strictly after the head became current'
require_loop_rule '- `0` (`admitted`): read `handle` from `<file>`, read `.entry` from `mq status --attempt <handle>`'
require_loop_rule 'if `detail` starts with `mode hold:`, stop immediately with zero mutations per [Merge path](#merge-path)'
require_loop_rule 'if `detail` starts with `re-ready:` or `not-ready:`, convert to draft (`gh pr ready --undo`), mark ready (`gh pr ready`) on the certified head, and use a fresh `--op`'
require_loop_rule 'If `<wait-file>` is missing or stale (for example, `mq wait` exited `20` refusing a duplicate lock without writing `--result`'
require_loop_rule 'Only the watcher that actually held ownership for the current generation and wrote its own result file may append `event=terminal`'
require_loop_rule 'read `group_base`, `group_sha`, and `run_url` from `mq status --attempt <handle>`'
require_loop_rule 'A portable `event=terminal` comment supplies `--group-sha <40-hex>` strictly as a discovery hint for cross-host attribution across ended same-head attempts — `mq` independently verifies that the hint matches the handle'\''s unique admission on the timeline (escalating on mismatch or ambiguity) and never substitutes the comment for live GitHub verification.'
require_loop_rule 'Use `--live` when re-verifying independently on a host that already holds a cached local receipt so cached `.outcome` values never mask live read failures or contradictions'
require_loop_rule 'Source `assessed_base` from `mq status --attempt <handle>` when locally present, or from the PR'\''s portable `<!-- mq-op:v1 op=<uuid> gen=1 -->` comment'
if rg -Fq 'pre-Task-10' "$review_loop"; then
  fail '_shared/REVIEW-LOOP.md: runtime protocol must not embed rollout milestone names like pre-Task-10'
fi
for caller in "$repo_root/planit/SKILL.md" "$slice_skill" "$repo_root/loop-review-merge/SKILL.md"; do
  rg -Fq '../_shared/REVIEW-LOOP.md#merge-path' "$caller" \
    || fail "$caller: must link _shared/REVIEW-LOOP.md#merge-path"
  rg -Fq '../_shared/REVIEW-LOOP.md#closure-receipt' "$caller" \
    || fail "$caller: must link _shared/REVIEW-LOOP.md#closure-receipt"
  if rg -Fq 'gh pr merge' "$caller"; then
    fail "$caller: must delegate merge commands to _shared/REVIEW-LOOP.md#merge-path instead of restating gh pr merge"
  fi
done
rg -Fq '../_shared/REVIEW-LOOP.md#validation-timing' "$repo_root/planit/SKILL.md" \
  || fail 'planit/SKILL.md: must preserve validation-timing link'
rg -Fq '../_shared/REVIEW-LOOP.md#validation-timing' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must preserve validation-timing link'
rg -Fq 'a committed frontier prediction that lands before verification is provisional only' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must mark unverified committed frontier predictions as provisional'
rg -Fq 'Handle `indeterminate` (exit `20`) per the shared [Queue mode](../_shared/REVIEW-LOOP.md#queue-mode) recovery rules' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must preserve exit-20 recovery delegation to Queue mode'
rg -Fq 'On `merged-unverified` (exit `13`), report any provisional committed frontier prediction that landed in the product commit, keep the child issue open, and freeze live labels, tracker, journal, OmniFocus, and successor dispatch' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must freeze live mirrors and keep child open on merged-unverified'
rg -Fq 'Handle `indeterminate` (exit `20`) per the shared [Queue mode](../_shared/REVIEW-LOOP.md#queue-mode) recovery rules' "$repo_root/loop-review-merge/SKILL.md" \
  || fail 'loop-review-merge/SKILL.md: must preserve exit-20 recovery delegation to Queue mode'
rg -Fq "the review loop's merge path for the repository's mode" "$repo_root/architecture-handoff/SKILL.md" \
  || fail 'architecture-handoff/SKILL.md: Operating Discipline must name the mode-aware merge path'
rg -Fq '../_shared/REVIEW-LOOP.md#queue-mode' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: must link _shared/REVIEW-LOOP.md#queue-mode'
rg -Fq 'when no handle exists yet and the operation is not refused (only a portable `<!-- mq-op:v1 op=<uuid> gen=1 -->` operation comment)' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: resume must support reconciliation before an admitted handle exists'
rg -Fq 'keeping local worktree paths, raw runtime identities, and attachment/restoration details in private coordinator records' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: coordination mapping must keep local paths and raw runtime identities private'
rg -Fq '../_shared/REVIEW-LOOP.md#queue-mode' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: must link _shared/REVIEW-LOOP.md#queue-mode'
rg -Fq 'keeping local worktree paths, raw runtime identities, and attachment/cleanup restoration details strictly in private coordinator records' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: worktree cleanup mapping must keep local paths and restoration details private'
rg -Fq 'In direct mode, obtain the coordinator'\''s serialized merge turn' "$repo_root/orchestrate-architecture-program/FOLLOW-UPS.md" \
  || fail 'orchestrate-architecture-program/FOLLOW-UPS.md: serialized merge turn must be scoped to direct mode'

# New test sections belong above this line, under their own `# ---` marker;
# nothing may follow `completed=1` but the success line.
completed=1
printf 'skill fixtures passed\n'
