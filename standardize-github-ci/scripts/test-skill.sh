#!/usr/bin/env bash
# Forward tests for the standardize-github-ci skill: assets, classifier, audit, docs.
# shellcheck disable=SC2034,SC2016
# SC2034: repo_root/classify/taskfile_asset/ruleset_asset/audit are used by
#         later sections appended under the markers below.
# SC2016: single quotes are intentional where they hold literal GitHub
#         Actions expression syntax (e.g. ${{ ... }}), not shell expansion.
set -euo pipefail
# Synthetic repositories supply their own event and diff range.
unset GITHUB_EVENT_NAME CI_BASE_SHA CI_HEAD_SHA GITHUB_OUTPUT

skill_root="$(cd "$(dirname "$0")/.." && pwd)"
repo_root="$(cd "$skill_root/.." && pwd)"
workflow_asset="$skill_root/assets/ci.yml"
classify="$skill_root/assets/ci-classify.sh"
taskfile_asset="$skill_root/assets/Taskfile.ci.yml"
ruleset_asset="$skill_root/assets/ruleset.json"
audit="$skill_root/scripts/audit-ci.sh"
mq_ruleset_asset="$skill_root/assets/ruleset.merge-queue.json"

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

# A non-main default branch. A merge_group run has no GITHUB_BASE_REF, so a merge_group
# workflow passes the group's base as CI_BASE_SHA; without it the symbolic origin/HEAD names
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
test "$(classify_trunk CI_BASE_SHA= GITHUB_BASE_REF=trunk)" = 'docs_only=true' || fail 'classifier: an empty CI_BASE_SHA (a pull_request run of a merge_group workflow) must fall through to GITHUB_BASE_REF'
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
GIT_DEFAULT_HASH=sha1 make_conformant_repo "$conf"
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
# Invalid dependencies are rejected for all supported uses of needs.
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
test "$audit_rc" -eq 0 || fail "unrelated dynamic label changed routing policy: $out"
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
  *'/rules/branches/'*)
    cat "$GH_FAKE_RULES"
    case "$*" in
      *--paginate*) case "${GH_FAKE_NEXT:-}" in
        '') ;;
        fail) exit 1 ;;
        *) cat "$GH_FAKE_NEXT" ;;
      esac ;;
    esac ;;
  *) printf '%s\n' "$GH_FAKE_REPO" ;;
esac
SH
chmod +x "$ghbin/gh"

export GH_FAKE_REPO='{"default_branch":"main","owner":{"type":"User"},"visibility":"public"}'
live="$tmp/live"
make_conformant_repo "$live"
git -C "$live" remote add origin https://github.com/example/repo.git

run_audit "$live" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_RULES="$good_rules" GH_FAKE_PROTECTION=404
out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: live mode with a conformant ruleset must exit 0; got $audit_rc:
$out"
printf '%s\n' "$out" | rg -Fq -- '- Legacy branch protection: absent' || fail "audit: must report legacy protection absent:
$out"

grep -q 'direct (personal repository)' <<< "$out" || fail 'personal repo recommendation'
org='{"default_branch":"main","owner":{"type":"Organization"},"visibility":"private","allow_forking":false,"allow_squash_merge":true,"allow_merge_commit":false,"allow_rebase_merge":false,"allow_auto_merge":false}'
run_audit "$live" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_RULES="$good_rules" GH_FAKE_REPO="$org"
grep -q 'candidate for queue qualification subject to Enterprise Cloud' <<< "$audit_out" || fail 'organization recommendation'
run_audit "$live" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_RULES="$good_rules" GH_FAKE_REPO="$(jq -c 'del(.allow_forking)' <<< "$org")"
grep -q 'hold adoption' <<< "$audit_out" || fail 'missing fork policy'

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

# --- merge-queue option & optional terminal ci-health job

jq -e '.rules | any(.type == "merge_queue" and .parameters.merge_method == "SQUASH" and .parameters.grouping_strategy == "ALLGREEN" and .parameters.max_entries_to_build == 1)' "$mq_ruleset_asset" >/dev/null \
  || fail 'ruleset.merge-queue.json: must define sequential SQUASH/ALLGREEN merge_queue rule'
jq -e '.rules | any(.type == "required_status_checks" and .parameters.strict_required_status_checks_policy == false)' "$mq_ruleset_asset" >/dev/null \
  || fail 'ruleset.merge-queue.json: must set strict_required_status_checks_policy to false'
jq -e '.bypass_actors == []' "$mq_ruleset_asset" >/dev/null \
  || fail 'ruleset.merge-queue.json: must have empty bypass_actors'

make_mq_repo() { # dir [with_health:0|1]
  local dir="$1" wh="${2:-0}"
  make_conformant_repo "$dir"
  cat > "$dir/.github/workflows/ci.yml" <<'YAML'
name: ci
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]
  merge_group:
concurrency:
  group: ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }}
  cancel-in-progress: true
permissions:
  contents: read
jobs:
  ci-required:
    if: ${{ github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository) }}
    runs-on: ubuntu-latest
    timeout-minutes: 30
    env:
      CI_BASE_SHA: ${{ github.event.merge_group.base_sha }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          fetch-depth: 0
      - uses: actions/setup-go@b7ad1dad31e06c5925ef5d2fc7ad053ef454303e
        with:
          go-version-file: go.mod
          cache: false
      - uses: arduino/setup-task@c0bc642852239c2689f73f4ea6459c29405f3c52
        with:
          version: 3.x
          repo-token: ${{ secrets.GITHUB_TOKEN }}
      - run: task ci
YAML
  if test "$wh" = 1; then
    cat >> "$dir/.github/workflows/ci.yml" <<'YAML'
  ci-health:
    needs: [ci-required]
    if: ${{ github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository) }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
      actions: read
      issues: read
      pull-requests: read
    steps:
      - name: Validate trusted base
        shell: bash
        env:
          EVENT_NAME: ${{ github.event_name }}
          MG_BASE_SHA: ${{ github.event.merge_group.base_sha }}
          DEFAULT_BRANCH: ${{ github.event.repository.default_branch }}
        run: |
          LC_ALL=C
          if [ "$EVENT_NAME" = "merge_group" ]; then
            [[ "$MG_BASE_SHA" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "invalid merge_group.base_sha" >&2; exit 1; }
          elif [ "$EVENT_NAME" = "pull_request" ]; then
            [[ "$DEFAULT_BRANCH" =~ ^[!-~]+$ ]] || { echo "invalid repository.default_branch" >&2; exit 1; }
          else
            echo "unsupported event" >&2; exit 1
          fi
      - id: trusted-base
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ (github.event_name == 'merge_group' && (github.event.merge_group.base_sha || 'invalid..missing-merge-group-base-sha')) || (github.event_name == 'pull_request' && ((github.event.repository.default_branch && format('refs/heads/{0}', github.event.repository.default_branch)) || 'invalid..missing-default-branch')) || 'invalid..unsupported-event' }}
          fetch-depth: 1
      - name: Health gate
        env:
          MQ_BASE_SHA: ${{ (github.event_name == 'merge_group' && (github.event.merge_group.base_sha || 'invalid..missing-merge-group-base-sha')) || (github.event_name == 'pull_request' && (steps.trusted-base.outputs.commit || 'invalid..missing-checkout-commit')) || 'invalid..unsupported-event' }}
        run: ./scripts/main-ci-health.sh
YAML
    printf '#!/usr/bin/env bash\necho "{\"state\":\"green\"}"\n' > "$dir/scripts/main-ci-health.sh"
    chmod +x "$dir/scripts/main-ci-health.sh"
  fi
  git -C "$dir" add -A
  git -C "$dir" commit -qm 'mq-setup'
}

mq_repo="$tmp/mq-conformant"
make_mq_repo "$mq_repo" 0
run_audit "$mq_repo"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: merge_group ci.yml must conform (rc=$audit_rc):
$out"
actionlint "$mq_repo/.github/workflows/ci.yml" || fail 'actionlint: merge_group ci.yml must pass'

mq_rules="$tmp/mq-rules.json"
jq '.rules' "$mq_ruleset_asset" > "$mq_rules"
# Only the second live page reveals the active queue.
git -C "$mq_repo" remote add origin https://github.com/example/repo.git
jq 'map(select(.type != "merge_queue"))' "$mq_rules" > "$tmp/first"
jq 'map(select(.type == "merge_queue"))' "$mq_rules" > "$tmp/second"
for page in "$tmp/second" "$tmp/rules-notfound.json" fail; do
  run_audit "$mq_repo" PATH="$ghbin:$PATH" CI_AUDIT_RULESET=live GH_FAKE_REPO="$org" GH_FAKE_RULES="$tmp/first" GH_FAKE_NEXT="$page"
  if test "$page" = "$tmp/second"; then
    test "$audit_rc" -eq 0 || fail "paginated rules: $audit_out"
    grep -Fq 'Merge mode: `queue`' <<< "$audit_out" || fail 'queue on second page missed'
    grep -q 'preserve the existing queue' <<< "$audit_out" || fail 'second page recommendation'
  else
    test "$audit_rc" -eq 2 || fail "incomplete rules accepted: $audit_out"
    if grep -Eq 'Merge mode:|Queue recommendation:' <<< "$audit_out"; then fail 'advice from incomplete rules'; fi
  fi
done
run_audit "$mq_repo" CI_AUDIT_RULESET_JSON="$mq_rules"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: merge_group repo with merge_queue ruleset must conform (rc=$audit_rc):
$out"

# Direct ci.yml (no merge_group) with merge_queue ruleset must fail RULES-MQ-TRIGGER.
run_audit "$conf" CI_AUDIT_RULESET_JSON="$mq_rules"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`RULES-MQ-TRIGGER`' <<< "$out"; }; then
  fail "audit: merge_queue ruleset without merge_group trigger must fail RULES-MQ-TRIGGER (rc=$audit_rc):
$out"
fi

# Strict=true with merge_queue ruleset must fail RULES-STRICT.
mq_rules_strict="$tmp/mq-rules-strict.json"
jq 'map(if .type=="required_status_checks" then .parameters.strict_required_status_checks_policy=true else . end)' "$mq_rules" > "$mq_rules_strict"
run_audit "$mq_repo" CI_AUDIT_RULESET_JSON="$mq_rules_strict"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`RULES-STRICT`' <<< "$out"; }; then
  fail "audit: merge_queue ruleset with strict=true must fail RULES-STRICT (rc=$audit_rc):
$out"
fi

# Multiple required_status_checks rules (one strict=true, one strict=false) with merge_queue must fail RULES-STRICT.
mq_rules_mixed_strict="$tmp/mq-rules-mixed-strict.json"
jq '. + [{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[{"context":"ci-required","integration_id":15368}]}}]' "$mq_rules" > "$mq_rules_mixed_strict"
run_audit "$mq_repo" CI_AUDIT_RULESET_JSON="$mq_rules_mixed_strict"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`RULES-STRICT`' <<< "$out"; }; then
  fail "audit: merge_queue ruleset with mixed strict=true/false rules must fail RULES-STRICT (rc=$audit_rc):
$out"
fi

# Required check with unpinned/non-Actions integration_id must fail RULES-CHECKS.
mq_rules_unpinned="$tmp/mq-rules-unpinned.json"
jq 'map(if .type=="required_status_checks" then .parameters.required_status_checks=[{"context":"ci-required","integration_id":null}] else . end)' "$mq_rules" > "$mq_rules_unpinned"
run_audit "$mq_repo" CI_AUDIT_RULESET_JSON="$mq_rules_unpinned"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`RULES-CHECKS`' <<< "$out"; }; then
  fail "audit: required check with integration_id=null must fail RULES-CHECKS (rc=$audit_rc):
$out"
fi

# merge_group ci-required missing CI_BASE_SHA must fail CI-BASE-SHA.
mq_nobasesha="$tmp/mq-no-basesha"
make_mq_repo "$mq_nobasesha" 0
yq -i 'del(.jobs["ci-required"].env.CI_BASE_SHA)' "$mq_nobasesha/.github/workflows/ci.yml"
run_audit "$mq_nobasesha"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-BASE-SHA`' <<< "$out"; }; then
  fail "audit: merge_group ci-required without CI_BASE_SHA must fail CI-BASE-SHA (rc=$audit_rc):
$out"
fi

# Custom step name on ci-required task step must fail CI-TARGET.
mq_badstepname="$tmp/mq-bad-step-name"
make_mq_repo "$mq_badstepname" 0
yq -i '.jobs["ci-required"].steps[-1].name = "Custom CI step"' "$mq_badstepname/.github/workflows/ci.yml"
run_audit "$mq_badstepname"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: ci-required step with custom non-canonical name must fail CI-TARGET (rc=$audit_rc):
$out"
fi

# Terminal ci-health job conforms with ci-required + ci-health ruleset.
mq_health="$tmp/mq-health-conformant"
make_mq_repo "$mq_health" 1
mq_rules_health="$tmp/mq-rules-health.json"
jq 'map(if .type=="required_status_checks" then .parameters.required_status_checks += [{"context":"ci-health","integration_id":15368}] else . end)' "$mq_rules" > "$mq_rules_health"
run_audit "$mq_health" CI_AUDIT_RULESET_JSON="$mq_rules_health"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: terminal ci-health repo must conform (rc=$audit_rc):
$out"
actionlint "$mq_health/.github/workflows/ci.yml" || fail 'actionlint: ci-health ci.yml must pass'

# Overlay the example onto both supported event shapes. The job names and
# required task steps stay stable when runner allocation changes.
routed="$tmp/routed"
make_conformant_repo "$routed"
route_wf="$routed/.github/workflows/ci.yml"
yq ea 'select(fi == 0) * select(fi == 1)' "$workflow_asset" "$skill_root/assets/ci-routing.yml" > "$route_wf"
yq ea 'select(fi == 0) * select(fi == 1)' "$taskfile_asset" "$skill_root/assets/Taskfile.affected.yml" > "$routed/Taskfile.yml"
actionlint "$route_wf" || fail 'actionlint: routed PR'
run_audit "$routed"
test "$audit_rc" -eq 0 || fail "routed PR: $audit_out"
grep -q 'Runner routing:' <<< "$audit_out" || fail 'missing route report'
cp "$route_wf" "$tmp/direct.yml"
sed 's/macos-latest/windows-latest/g; s/ci-macos/ci-windows/g' "$tmp/direct.yml" > "$route_wf"
yq -i '.tasks["ci-windows"] = {"cmds":["task platform"]}' "$routed/Taskfile.yml"
actionlint "$route_wf" || fail 'actionlint: Windows fallback'
run_audit "$routed"
test "$audit_rc" -eq 0 || fail "Windows fallback: $audit_out"
# Check both platforms together.
yq ea -i 'select(fi == 0) * select(fi == 1)' "$route_wf" "$tmp/direct.yml"
actionlint "$route_wf" || fail 'actionlint: two routes'
run_audit "$routed"
test "$audit_rc" -eq 0 || fail "two routes: $audit_out"
# Independent static exchanges can coexist with both routes.
yq ea -i 'select(fi == 1) * select(fi == 0)' "$route_wf" "$exch/.github/workflows/ci.yml"
yq ea -i 'select(fi == 1) * select(fi == 0)' "$routed/Taskfile.yml" "$exch/Taskfile.yml"
actionlint "$route_wf" || fail 'actionlint: independent exchange'
run_audit "$routed"
test "$audit_rc" -eq 0 || fail "independent exchange: $audit_out"

# Neither a valid selector nor a static runner can share the routing
# dependency with an exchange, regardless of when the download runs.
yq -i '.jobs["ci-required"].steps += [{"uses":"actions/upload-artifact@fedcba9876543210fedcba9876543210fedcba98","with":{"name":"bundle","path":"dist"}}] |
  .jobs["ci-macos"].steps = [.jobs["ci-macos"].steps[0], {"uses":"actions/download-artifact@0123456789abcdef0123456789abcdef01234567","with":{"name":"bundle"}}] + .jobs["ci-macos"].steps[1:]' "$route_wf"
for variant in routed static failure missing; do
  case "$variant" in
    static) yq -i '.jobs["ci-macos"]["runs-on"] = "ubuntu-latest" | .jobs["ci-macos"].needs = ["ci-required"]' "$route_wf" ;;
    failure) yq -i '.jobs["ci-macos"].steps[1].if = "failure()"' "$route_wf" ;;
    missing) yq -i 'del(.jobs["ci-macos"].steps[1])' "$route_wf" ;;
  esac
  actionlint "$route_wf" || fail "actionlint: $variant exchange"
  run_audit "$routed"
  test "$audit_rc" -eq 3 || fail "$variant exchange accepted: $audit_out"
  expect_deviation "$audit_out" CI-ROUTING
done
for drift in \
  'del(.jobs["ci-macos"].needs)' \
  '.jobs["ci-macos"].steps += [{"uses":"actions/upload-artifact@fedcba9876543210fedcba9876543210fedcba98","with":{"path":"dist"}}]' \
  '.jobs["ci-macos"]["runs-on"] = "ubuntu-latest"' \
  '.jobs["ci-macos"].permissions.contents = "write"' \
  '.jobs["ci-macos"]["runs-on"] |= sub("macos-latest", "self-hosted")' \
  '.jobs["ci-macos"]["runs-on"] = "${{ needs.ci-required.outputs.affected }}"' \
  '.jobs["ci-macos"]["runs-on"] = ["self-hosted", "${{ needs.ci-required.outputs.affected }}"]' \
  '.jobs["ci-required"].outputs.affected = "docs"' \
  '.jobs["ci-required"].steps[-1].id = "wrong"' \
  '.jobs["ci-required"].steps[0].id = "GATE"'; do
  yq "$drift" "$tmp/direct.yml" > "$route_wf"
  run_audit "$routed"
  test "$audit_rc" -eq 3 || fail "accepted routing drift: $drift"
  expect_deviation "$audit_out" CI-ROUTING
done
cp -R "$mq_health" "$tmp/routed-group"
group_wf="$tmp/routed-group/.github/workflows/ci.yml"
cp "$routed/Taskfile.yml" "$tmp/routed-group/"
yq ea 'select(fi == 0) * select(fi == 1) |
  .jobs["ci-required"].steps[-1].id = "gate" |
  .jobs["ci-macos"].if = .jobs["ci-required"].if |
  .jobs["ci-macos"].env = .jobs["ci-required"].env |
  .jobs["ci-health"].needs += ["ci-macos"]' "$mq_health/.github/workflows/ci.yml" "$skill_root/assets/ci-routing.yml" > "$group_wf"
jq 'map(if .type=="required_status_checks" then .parameters.required_status_checks += [{"context":"ci-macos","integration_id":15368}] else . end)' "$mq_rules_health" > "$tmp/routed-rules.json"
actionlint "$group_wf" || fail 'actionlint: routed group'
run_audit "$tmp/routed-group" CI_AUDIT_RULESET_JSON="$tmp/routed-rules.json"
test "$audit_rc" -eq 0 || fail "routed group: $audit_out"
grep -q 'preserve the existing queue' <<< "$audit_out" || fail 'queue recommendation'
yq -i 'del(.jobs["ci-macos"].env) | .jobs["ci-health"].needs = ["ci-required"]' "$group_wf"
run_audit "$tmp/routed-group" CI_AUDIT_RULESET_JSON="$mq_rules_health"
expect_deviation "$audit_out" CI-BASE-SHA
expect_deviation "$audit_out" CI-NEEDS
expect_deviation "$audit_out" RULES-CHECKS

# Only raw commit IDs establish provenance, even when a tree or tag resolves the same paths.
git -C "$conf" -c tag.gpgSign=false tag -a export-fixture -m fixture HEAD
for rev in 'HEAD^{tree}' 'refs/tags/export-fixture'; do
  if "$skill_root/scripts/export-async.py" "$conf" "$(git -C "$conf" rev-parse "$rev")" "$tmp/unreviewed" >"$tmp/export.log" 2>&1; then
    fail "exported non-commit $rev"
  fi
  test ! -e "$tmp/unreviewed" || fail "non-commit $rev left a partial bundle"
  grep -Fq 'commit object' "$tmp/export.log" || fail "unexpected $rev rejection: $(cat "$tmp/export.log")"
done

# A local fixture without the reviewed blobs must not export.
if "$skill_root/scripts/export-async.py" "$conf" "$(git -C "$conf" rev-parse HEAD)" "$tmp/unreviewed" >"$tmp/export.log" 2>&1; then
  fail 'exported unreviewed source'
fi
test ! -e "$tmp/unreviewed" || fail 'failed export left a partial bundle'
grep -Fq 'missing or changed' "$tmp/export.log" || fail "unexpected export failure: $(cat "$tmp/export.log")"

# Check the portable examples without a source checkout or live writes.
async_repo="$tmp/async"
cp -R "$mq_repo" "$async_repo"
async_wf="$async_repo/.github/workflows"
cp "$skill_root"/assets/async/main-ci*.yml "$async_wf/"
cp "$mq_health/scripts/main-ci-health.sh" "$async_repo/scripts/"
yq ea -i 'select(fi == 0) * select(fi == 1)' "$async_wf/ci.yml" "$skill_root/assets/async/ci-health.yml"
(cd "$async_repo" && actionlint .github/workflows/*.yml) || fail 'actionlint: async CI'
run_audit "$async_repo" CI_AUDIT_RULESET_JSON="$mq_rules_health"
test "$audit_rc" -eq 0 || fail "async CI with terminal health: $audit_out"
grep -Fq 'Async CI concurrency' <<< "$audit_out" || fail 'missing async CI inventory'
yq -o=json '.' "$async_wf/main-ci.yml" | jq -e \
  --arg push "github.event_name == 'push' && github.run_attempt == '1'" \
  --arg admit "github.event_name == 'workflow_dispatch'" \
  --arg writer "github.run_attempt == '1' && needs.admit.outputs.route == 'authoritative'" \
  --arg reader "needs.admit.outputs.route == 'readonly'" '
  .on.push == {"branches":["main"]} and
  .jobs["execute-push"].if == $push and .jobs.admit.if == $admit and
  .jobs.admit.steps[0].id == "route" and
  .jobs.admit.outputs.route == "${{ steps.route.outputs.route }}" and
  .jobs["execute-manual-authoritative"].if == $writer and
  .jobs["execute-non-authoritative"].if == $reader and
  (.jobs["execute-push"].concurrency as $group |
    $group == {"group":"main-ci-authoritative","cancel-in-progress":false} and
    .jobs["execute-manual-authoritative"].concurrency == $group) and
  (.jobs["execute-non-authoritative"] |
    .uses == "./.github/workflows/main-ci-validate.yml" and
    .with.release_commit == "${{ inputs.release_commit }}" and
    .concurrency == null and all(.permissions[]; . == "read"))' >/dev/null || fail 'async admission'
# A superseded main dispatch must not enter the writer group.
yq -r '.jobs.admit.steps[0].run' "$async_wf/main-ci.yml" > "$tmp/admit.sh"
(
  export GITHUB_REF=refs/heads/main GITHUB_REPOSITORY=example/project TARGET='' GITHUB_OUTPUT="$tmp/route"
  export GITHUB_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  export PATH="$ghbin:$PATH"
  GH_FAKE_REPO=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb bash "$tmp/admit.sh"
  printf '%s\n' 'route=stale' | cmp -s - "$GITHUB_OUTPUT" || fail 'stale main dispatch'
  : > "$GITHUB_OUTPUT"
  GH_FAKE_REPO="$GITHUB_SHA" bash "$tmp/admit.sh"
  printf '%s\n' 'route=authoritative' | cmp -s - "$GITHUB_OUTPUT" || fail 'current main dispatch'
)
yq -o=json '.' "$async_wf/main-ci-validate.yml" | jq -e '
  .jobs.classify.steps[-1].id == "select" and
  .jobs.classify.steps[-1].env.RELEASE_COMMIT == "${{ inputs.release_commit }}" and
  .jobs.classify.steps[-1].run == "go -C scripts/main-ci run . classify --release-commit \"$RELEASE_COMMIT\"" and
  .jobs.classify.outputs.checkout_sha == "${{ steps.select.outputs.checkout_sha }}" and
  .jobs["main-full"].steps[0].with.ref == "${{ needs.classify.outputs.checkout_sha }}" and
  .jobs["main-full"].steps[-1].env.SELECTED_SHA == "${{ needs.classify.outputs.checkout_sha }}" and
  (.jobs["main-full"].steps[-1].run | contains("task main-full")) and
  all(.jobs[]; all(.permissions[]?; . == "read"))' >/dev/null || fail 'async validation'
yq -o=json '.' "$async_wf/main-ci-authoritative.yml" | jq -e --arg report "always() && github.run_attempt == '1'" '
  .jobs["report-status"] | .needs == "validate" and .if == $report and
    .steps[-1].env.CLASSIFY == "${{ needs.validate.outputs.classify_result }}" and
    .permissions.contents == "write" and .permissions.issues == "write"' >/dev/null || fail 'async reporter'

# Malformed writers must leave the other inventory position intact.
for writer in execute-push execute-manual-authoritative; do
  writer="$writer" yq '.jobs[strenv(writer)] = "invalid"' "$skill_root/assets/async/main-ci.yml" > "$async_wf/main-ci.yml"
  run_audit "$async_repo" CI_AUDIT_RULESET_JSON="$mq_rules_health"
  test "$audit_rc" -eq 3 || fail "malformed $writer: $audit_out"
  expect_deviation "$audit_out" WF-TIMEOUT
  if grep -Fq 'jq: error' <<< "$audit_out"; then fail "raw jq diagnostic for $writer"; fi
  sed -n 's/^  - Async CI concurrency (push, manual): //p' <<< "$audit_out" |
    jq -se --arg job "$writer" '
      {"group":"main-ci-authoritative","cancel-in-progress":false} as $valid |
      . == [if $job == "execute-push" then [null,$valid] else [$valid,null] end]' >/dev/null ||
    fail "malformed $writer inventory: $audit_out"
done

# ci-health missing needs must fail CI-NEEDS.
mq_health_noneeds="$tmp/mq-health-no-needs"
make_mq_repo "$mq_health_noneeds" 1
yq -i 'del(.jobs["ci-health"].needs)' "$mq_health_noneeds/.github/workflows/ci.yml"
run_audit "$mq_health_noneeds"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-NEEDS`' <<< "$out"; }; then
  fail "audit: ci-health without needs must fail CI-NEEDS (rc=$audit_rc):
$out"
fi

# ci-health with write permission must fail CI-PERMISSIONS.
mq_health_write="$tmp/mq-health-write-perm"
make_mq_repo "$mq_health_write" 1
yq -i '.jobs["ci-health"].permissions.issues = "write"' "$mq_health_write/.github/workflows/ci.yml"
run_audit "$mq_health_write"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-PERMISSIONS`' <<< "$out"; }; then
  fail "audit: ci-health with write permission must fail CI-PERMISSIONS (rc=$audit_rc):
$out"
fi

# ci-health without base checkout ref must fail CI-HEALTH-CHECKOUT.
mq_health_badco="$tmp/mq-health-bad-checkout"
make_mq_repo "$mq_health_badco" 1
yq -i 'del(.jobs["ci-health"].steps[1].with.ref)' "$mq_health_badco/.github/workflows/ci.yml"
run_audit "$mq_health_badco"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health without base ref checkout must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# ci-health with single-event checkout ref under merge_group must fail CI-HEALTH-CHECKOUT.
mq_health_singleco="$tmp/mq-health-single-checkout"
make_mq_repo "$mq_health_singleco" 1
yq -i '.jobs["ci-health"].steps[1].with.ref = "${{ github.event.pull_request.base.sha }}"' "$mq_health_singleco/.github/workflows/ci.yml"
run_audit "$mq_health_singleco"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health missing merge_group.base_sha ref must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# ci-health run step with chained command (|| true) must fail CI-TARGET.
mq_health_badrun="$tmp/mq-health-bad-run"
make_mq_repo "$mq_health_badrun" 1
yq -i '.jobs["ci-health"].steps[2].run = "./scripts/main-ci-health.sh || true"' "$mq_health_badrun/.github/workflows/ci.yml"
run_audit "$mq_health_badrun"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: ci-health with || true must fail CI-TARGET (rc=$audit_rc):
$out"
fi

# Other workflow with merge_group must fail WF-PR-TRIGGER.
mq_other="$tmp/mq-other-merge-group"
make_mq_repo "$mq_other" 0
cat > "$mq_other/.github/workflows/extra.yml" <<'YAML'
name: extra
on: [merge_group]
jobs:
  x:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - run: echo hi
YAML
run_audit "$mq_other"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`WF-PR-TRIGGER`' <<< "$out"; }; then
  fail "audit: non-ci.yml merge_group trigger must fail WF-PR-TRIGGER (rc=$audit_rc):
$out"
fi

# C-004: merge_group accepts null, {}, and {types: [checks_requested]}, rejects unsupported filters.
mq_mg_empty="$tmp/mq-mg-empty-obj"
make_mq_repo "$mq_mg_empty" 0
yq -i '.on.merge_group = {}' "$mq_mg_empty/.github/workflows/ci.yml"
run_audit "$mq_mg_empty"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: merge_group: {} must conform (rc=$audit_rc):
$out"

mq_mg_types="$tmp/mq-mg-types-ok"
make_mq_repo "$mq_mg_types" 0
yq -i '.on.merge_group = {"types": ["checks_requested"]}' "$mq_mg_types/.github/workflows/ci.yml"
run_audit "$mq_mg_types"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: merge_group: {types: [checks_requested]} must conform (rc=$audit_rc):
$out"

mq_mg_bad="$tmp/mq-mg-types-bad"
make_mq_repo "$mq_mg_bad" 0
yq -i '.on.merge_group = {"types": ["other"]}' "$mq_mg_bad/.github/workflows/ci.yml"
run_audit "$mq_mg_bad"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TRIGGER`' <<< "$out"; }; then
  fail "audit: merge_group with unsupported types must fail CI-TRIGGER (rc=$audit_rc):
$out"
fi

# C-006 + C-021: ci-health checkout rejects conjunction (&&) and github.ref precedence.
mq_health_and="$tmp/mq-health-and-ref"
make_mq_repo "$mq_health_and" 1
yq -i '.jobs["ci-health"].steps[1].with.ref = "${{ github.event.merge_group.base_sha && github.event.pull_request.base.sha }}"' "$mq_health_and/.github/workflows/ci.yml"
run_audit "$mq_health_and"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health ref using && must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_health_ghref="$tmp/mq-health-ghref"
make_mq_repo "$mq_health_ghref" 1
yq -i '.jobs["ci-health"].steps[1].with.ref = "${{ github.ref || github.event.merge_group.base_sha || github.event.pull_request.base.sha }}"' "$mq_health_ghref/.github/workflows/ci.yml"
run_audit "$mq_health_ghref"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health ref prioritizing github.ref must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# C-014 + C-025: Reject continue-on-error masking on required jobs and execution steps (including ci-health).
mq_coe_job="$tmp/mq-coe-job"
make_mq_repo "$mq_coe_job" 0
yq -i '.jobs["ci-required"]["continue-on-error"] = true' "$mq_coe_job/.github/workflows/ci.yml"
run_audit "$mq_coe_job"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: job-level continue-on-error must fail CI-TARGET (rc=$audit_rc):
$out"
fi

mq_coe_step="$tmp/mq-coe-step"
make_mq_repo "$mq_coe_step" 0
yq -i '.jobs["ci-required"].steps[-1]["continue-on-error"] = true' "$mq_coe_step/.github/workflows/ci.yml"
run_audit "$mq_coe_step"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: task step continue-on-error must fail CI-TARGET (rc=$audit_rc):
$out"
fi

mq_coe_health="$tmp/mq-coe-health"
make_mq_repo "$mq_coe_health" 1
yq -i '.jobs["ci-health"].steps[2]["continue-on-error"] = true' "$mq_coe_health/.github/workflows/ci.yml"
run_audit "$mq_coe_health"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: ci-health step continue-on-error must fail CI-TARGET (rc=$audit_rc):
$out"
fi

# C-020: Reject colliding setup step name and conditional execution step.
mq_collide="$tmp/mq-step-collide"
make_mq_repo "$mq_collide" 0
yq -i '.jobs["ci-required"].steps[0].name = "Task"' "$mq_collide/.github/workflows/ci.yml"
run_audit "$mq_collide"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: non-run step colliding with reserved name Task must fail CI-TARGET (rc=$audit_rc):
$out"
fi

mq_cond_step="$tmp/mq-cond-step"
make_mq_repo "$mq_cond_step" 0
yq -i '.jobs["ci-required"].steps[-1].if = "false"' "$mq_cond_step/.github/workflows/ci.yml"
run_audit "$mq_cond_step"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: conditional execution step (if:) must fail CI-TARGET (rc=$audit_rc):
$out"
fi

# C-023: max_entries_to_build != 1 must fail RULES-MQ.
mq_rules_par="$tmp/mq-rules-parallel.json"
jq 'map(if .type=="merge_queue" then .parameters.max_entries_to_build=2 else . end)' "$mq_rules" > "$mq_rules_par"
run_audit "$mq_repo" CI_AUDIT_RULESET_JSON="$mq_rules_par"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`RULES-MQ`' <<< "$out"; }; then
  fail "audit: merge_queue with max_entries_to_build=2 must fail RULES-MQ (rc=$audit_rc):
$out"
fi

# C-026: Regrouped guard (merge_group || !draft) && same_repo must fail CI-GUARD.
mq_bad_guard="$tmp/mq-bad-guard"
make_mq_repo "$mq_bad_guard" 0
yq -i '.jobs["ci-required"].if = "${{ (github.event_name == '\''merge_group'\'' || !github.event.pull_request.draft) && github.event.pull_request.head.repo.full_name == github.repository }}"' "$mq_bad_guard/.github/workflows/ci.yml"
run_audit "$mq_bad_guard"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-GUARD`' <<< "$out"; }; then
  fail "audit: regrouped guard (merge_group || !draft) && same_repo must fail CI-GUARD (rc=$audit_rc):
$out"
fi

# Replacement C-001: ci-health checkout path override or reversed step order must fail CI-HEALTH-CHECKOUT.
mq_h_path="$tmp/mq-health-path"
make_mq_repo "$mq_h_path" 1
yq -i '.jobs["ci-health"].steps[1].with.path = "trusted-base"' "$mq_h_path/.github/workflows/ci.yml"
run_audit "$mq_h_path"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health checkout with path override must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_rev="$tmp/mq-health-reversed"
make_mq_repo "$mq_h_rev" 1
yq -i '.jobs["ci-health"].steps = [.jobs["ci-health"].steps[0], .jobs["ci-health"].steps[2], .jobs["ci-health"].steps[1]]' "$mq_h_rev/.github/workflows/ci.yml"
run_audit "$mq_h_rev"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health checkout after run step must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# Replacement C-006: integration lane checkout with ref or repository override must fail CI-FETCH-DEPTH.
mq_ref_ov="$tmp/mq-ref-override"
make_mq_repo "$mq_ref_ov" 0
yq -i '.jobs["ci-required"].steps[0].with.ref = "${{ github.event.merge_group.base_sha || github.event.pull_request.base.sha }}"' "$mq_ref_ov/.github/workflows/ci.yml"
run_audit "$mq_ref_ov"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-FETCH-DEPTH`' <<< "$out"; }; then
  fail "audit: ci-required checkout with ref override must fail CI-FETCH-DEPTH (rc=$audit_rc):
$out"
fi

mq_repo_ov="$tmp/mq-repo-override"
make_mq_repo "$mq_repo_ov" 0
yq -i '.jobs["ci-required"].steps[0].with.repository = "other/repo"' "$mq_repo_ov/.github/workflows/ci.yml"
run_audit "$mq_repo_ov"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-FETCH-DEPTH`' <<< "$out"; }; then
  fail "audit: ci-required checkout with repository override must fail CI-FETCH-DEPTH (rc=$audit_rc):
$out"
fi

# Replacement C-009: step/job CI_BASE_SHA overrides and non-canonical expressions must fail CI-BASE-SHA.
mq_bs_job="$tmp/mq-basesha-job-override"
make_mq_repo "$mq_bs_job" 0
yq -i '.env.CI_BASE_SHA = "${{ github.event.merge_group.base_sha }}" | .jobs["ci-required"].env.CI_BASE_SHA = ""' "$mq_bs_job/.github/workflows/ci.yml"
run_audit "$mq_bs_job"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-BASE-SHA`' <<< "$out"; }; then
  fail "audit: job-level CI_BASE_SHA override must fail CI-BASE-SHA (rc=$audit_rc):
$out"
fi

mq_bs_step="$tmp/mq-basesha-step-override"
make_mq_repo "$mq_bs_step" 0
yq -i '.jobs["ci-required"].steps[-1].env.CI_BASE_SHA = "HEAD"' "$mq_bs_step/.github/workflows/ci.yml"
run_audit "$mq_bs_step"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-BASE-SHA`' <<< "$out"; }; then
  fail "audit: step-level CI_BASE_SHA override must fail CI-BASE-SHA (rc=$audit_rc):
$out"
fi

# Replacement C-010 (incl. C-013): concurrency conjunction (&&) must fail CI-CONCURRENCY.
mq_conc_and="$tmp/mq-conc-and"
make_mq_repo "$mq_conc_and" 0
yq -i '.concurrency.group = "ci-${{ github.event.pull_request.number && github.event.merge_group.head_sha }}"' "$mq_conc_and/.github/workflows/ci.yml"
run_audit "$mq_conc_and"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-CONCURRENCY`' <<< "$out"; }; then
  fail "audit: concurrency.group using && must fail CI-CONCURRENCY (rc=$audit_rc):
$out"
fi

# Replacement C-014: non-executing shell override (echo {0}) at step, job-default, workflow-default, and ci-health must fail CI-TARGET.
for sh_case in step job wf health-step health-job; do
  mq_sh="$tmp/mq-shell-$sh_case"
  case "$sh_case" in
    step)
      make_mq_repo "$mq_sh" 0
      yq -i '.jobs["ci-required"].steps[-1].shell = "echo {0}"' "$mq_sh/.github/workflows/ci.yml"
      ;;
    job)
      make_mq_repo "$mq_sh" 0
      yq -i '.jobs["ci-required"].defaults.run.shell = "echo {0}"' "$mq_sh/.github/workflows/ci.yml"
      ;;
    wf)
      make_mq_repo "$mq_sh" 0
      yq -i '.defaults.run.shell = "echo {0}"' "$mq_sh/.github/workflows/ci.yml"
      ;;
    health-step)
      make_mq_repo "$mq_sh" 1
      yq -i '.jobs["ci-health"].steps[2].shell = "echo {0}"' "$mq_sh/.github/workflows/ci.yml"
      ;;
    health-job)
      make_mq_repo "$mq_sh" 1
      yq -i '.jobs["ci-health"].defaults.run.shell = "echo {0}"' "$mq_sh/.github/workflows/ci.yml"
      ;;
  esac
  run_audit "$mq_sh"; out="$audit_out"
  if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
    fail "audit: shell=echo {0} ($sh_case) must fail CI-TARGET (rc=$audit_rc):
$out"
  fi
done

# Replacement C-016: active queue with executable scripts/main-ci-health.sh requires ci-health job and context.
mq_missing_health="$tmp/mq-active-missing-health"
make_mq_repo "$mq_missing_health" 0
printf '#!/usr/bin/env bash\necho "{\"state\":\"green\"}"\n' > "$mq_missing_health/scripts/main-ci-health.sh"
chmod +x "$mq_missing_health/scripts/main-ci-health.sh"
run_audit "$mq_missing_health" CI_AUDIT_RULESET_JSON="$mq_rules"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-MISSING`' <<< "$out"; }; then
  fail "audit: active queue with executable scripts/main-ci-health.sh and no ci-health job must fail CI-HEALTH-MISSING (rc=$audit_rc):
$out"
fi
# Direct mode with executable scripts/main-ci-health.sh and no ci-health job remains conformant.
direct_with_health="$tmp/direct-with-health"
make_conformant_repo "$direct_with_health"
printf '#!/usr/bin/env bash\necho "{\"state\":\"green\"}"\n' > "$direct_with_health/scripts/main-ci-health.sh"
chmod +x "$direct_with_health/scripts/main-ci-health.sh"
direct_rules="$tmp/direct-rules.json"
jq '.rules' "$skill_root/assets/ruleset.json" > "$direct_rules"
run_audit "$direct_with_health" CI_AUDIT_RULESET_JSON="$direct_rules"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: direct mode with executable scripts/main-ci-health.sh without ci-health must stay conformant (rc=$audit_rc):
$out"

# Compat #2: Job display name mismatch fails CI-JOB-NAME; identical name conforms; Placeholder step fails CI-TARGET.
mq_bad_jname="$tmp/mq-bad-job-name"
make_mq_repo "$mq_bad_jname" 0
yq -i '.jobs["ci-required"].name = "Required CI"' "$mq_bad_jname/.github/workflows/ci.yml"
run_audit "$mq_bad_jname"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-JOB-NAME`' <<< "$out"; }; then
  fail "audit: ci-required display name != job ID must fail CI-JOB-NAME (rc=$audit_rc):
$out"
fi

mq_same_jname="$tmp/mq-same-job-name"
make_mq_repo "$mq_same_jname" 0
yq -i '.jobs["ci-required"].name = "ci-required"' "$mq_same_jname/.github/workflows/ci.yml"
run_audit "$mq_same_jname"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: ci-required display name identical to job ID must conform (rc=$audit_rc):
$out"

mq_placeholder="$tmp/mq-placeholder-step"
make_mq_repo "$mq_placeholder" 0
yq -i '.jobs["ci-required"].steps[0].name = "Placeholder"' "$mq_placeholder/.github/workflows/ci.yml"
run_audit "$mq_placeholder"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-TARGET`' <<< "$out"; }; then
  fail "audit: reserved Placeholder step name must fail CI-TARGET (rc=$audit_rc):
$out"
fi

# Compat #3 + Verify #1: Integration checkout must be unconditional, non-masked, before Task, and case-insensitively free of ref/repository.
mq_co_if="$tmp/mq-co-if"
make_mq_repo "$mq_co_if" 0
yq -i '.jobs["ci-required"].steps[0].if = "false"' "$mq_co_if/.github/workflows/ci.yml"
run_audit "$mq_co_if"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-FETCH-DEPTH`' <<< "$out"; }; then
  fail "audit: conditional checkout (if:) must fail CI-FETCH-DEPTH (rc=$audit_rc):
$out"
fi

mq_co_coe="$tmp/mq-co-coe"
make_mq_repo "$mq_co_coe" 0
yq -i '.jobs["ci-required"].steps[0]["continue-on-error"] = true' "$mq_co_coe/.github/workflows/ci.yml"
run_audit "$mq_co_coe"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-FETCH-DEPTH`' <<< "$out"; }; then
  fail "audit: masked checkout (continue-on-error: true) must fail CI-FETCH-DEPTH (rc=$audit_rc):
$out"
fi

mq_co_after="$tmp/mq-co-after"
make_mq_repo "$mq_co_after" 0
yq -i '.jobs["ci-required"].steps = [.jobs["ci-required"].steps[1], .jobs["ci-required"].steps[2], .jobs["ci-required"].steps[3], .jobs["ci-required"].steps[0]]' "$mq_co_after/.github/workflows/ci.yml"
run_audit "$mq_co_after"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-FETCH-DEPTH`' <<< "$out"; }; then
  fail "audit: checkout after Task must fail CI-FETCH-DEPTH (rc=$audit_rc):
$out"
fi

mq_co_upper_ref="$tmp/mq-co-upper-ref"
make_mq_repo "$mq_co_upper_ref" 0
yq -i '.jobs["ci-required"].steps[0].with.REF = "${{ github.event.merge_group.base_sha || github.event.pull_request.base.sha }}"' "$mq_co_upper_ref/.github/workflows/ci.yml"
run_audit "$mq_co_upper_ref"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-FETCH-DEPTH`' <<< "$out"; }; then
  fail "audit: mixed-case with.REF override must fail CI-FETCH-DEPTH (rc=$audit_rc):
$out"
fi

mq_h_upper_path="$tmp/mq-health-upper-path"
make_mq_repo "$mq_h_upper_path" 1
yq -i '.jobs["ci-health"].steps[1].with.Path = "trusted-base"' "$mq_h_upper_path/.github/workflows/ci.yml"
run_audit "$mq_h_upper_path"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: mixed-case ci-health with.Path override must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# Compat #4: task ci-health requires Taskfile ci-health target; direct ./scripts/main-ci-health.sh stays exempt.
mq_h_task_missing="$tmp/mq-health-task-missing"
make_mq_repo "$mq_h_task_missing" 1
yq -i '.jobs["ci-health"].steps[2].run = "task ci-health"' "$mq_h_task_missing/.github/workflows/ci.yml"
run_audit "$mq_h_task_missing"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`TASK-LANE-MISSING`' <<< "$out"; }; then
  fail "audit: task ci-health without Taskfile ci-health target must fail TASK-LANE-MISSING (rc=$audit_rc):
$out"
fi

mq_h_task_ok="$tmp/mq-health-task-ok"
make_mq_repo "$mq_h_task_ok" 1
yq -i '.jobs["ci-health"].steps[2].run = "task ci-health"' "$mq_h_task_ok/.github/workflows/ci.yml"
yq -i '.tasks["ci-health"].cmds = ["./scripts/main-ci-health.sh"]' "$mq_h_task_ok/Taskfile.yml"
run_audit "$mq_h_task_ok"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: task ci-health with Taskfile ci-health target must conform (rc=$audit_rc):
$out"

# Single-resolution ci-health contract: pre-checkout validator, checkout pin/id, fail-closed event-branched ref, and paired MQ_BASE_SHA.
# Reject legacy || pull_request.base.sha fallback under merge_group.
mq_h_legacy_ref="$tmp/mq-health-legacy-ref"
make_mq_repo "$mq_h_legacy_ref" 1
yq -i '.jobs["ci-health"].steps[1].with.ref = "${{ github.event.merge_group.base_sha || github.event.pull_request.base.sha }}"' "$mq_h_legacy_ref/.github/workflows/ci.yml"
run_audit "$mq_h_legacy_ref"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health using legacy pull_request.base.sha fallback under merge_group must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# Reject unguarded merge_group.base_sha || repository.default_branch fallback independently on ref and MQ_BASE_SHA.
mq_h_unguarded_ref="$tmp/mq-health-unguarded-ref"
make_mq_repo "$mq_h_unguarded_ref" 1
yq -i '.jobs["ci-health"].steps[1].with.ref = "${{ github.event.merge_group.base_sha || github.event.repository.default_branch }}"' "$mq_h_unguarded_ref/.github/workflows/ci.yml"
run_audit "$mq_h_unguarded_ref"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: unguarded merge_group.base_sha || repository.default_branch checkout ref must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_unguarded_env="$tmp/mq-health-unguarded-env"
make_mq_repo "$mq_h_unguarded_env" 1
yq -i '.jobs["ci-health"].steps[2].env.MQ_BASE_SHA = "${{ github.event.merge_group.base_sha || steps.trusted-base.outputs.commit }}"' "$mq_h_unguarded_env/.github/workflows/ci.yml"
run_audit "$mq_h_unguarded_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: unguarded merge_group.base_sha || steps.trusted-base.outputs.commit MQ_BASE_SHA must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# Reject missing checkout step id, duplicate step id, missing MQ_BASE_SHA, and mismatched MQ_BASE_SHA step id.
mq_h_noid="$tmp/mq-health-no-id"
make_mq_repo "$mq_h_noid" 1
yq -i 'del(.jobs["ci-health"].steps[1].id)' "$mq_h_noid/.github/workflows/ci.yml"
run_audit "$mq_h_noid"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health checkout without step id must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_dupid="$tmp/mq-health-dup-id"
make_mq_repo "$mq_h_dupid" 1
yq -i '.jobs["ci-health"].steps[2].id = "trusted-base"' "$mq_h_dupid/.github/workflows/ci.yml"
run_audit "$mq_h_dupid"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health duplicate checkout step id must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_dupid_case="$tmp/mq-health-dup-id-case"
make_mq_repo "$mq_h_dupid_case" 1
yq -i '.jobs["ci-health"].steps[2].id = "TRUSTED-BASE"' "$mq_h_dupid_case/.github/workflows/ci.yml"
run_audit "$mq_h_dupid_case"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health case-insensitive duplicate checkout step id must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_case_env="$tmp/mq-health-case-env"
make_mq_repo "$mq_h_case_env" 1
yq -i '.jobs["ci-health"].steps[2].env.mq_base_sha = "HEAD"' "$mq_h_case_env/.github/workflows/ci.yml"
run_audit "$mq_h_case_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health duplicate case-variant mq_base_sha must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_nomqbase="$tmp/mq-health-no-mq-base"
make_mq_repo "$mq_h_nomqbase" 1
yq -i 'del(.jobs["ci-health"].steps[2].env.MQ_BASE_SHA)' "$mq_h_nomqbase/.github/workflows/ci.yml"
run_audit "$mq_h_nomqbase"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health missing step env MQ_BASE_SHA must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_mismatch_id="$tmp/mq-health-mismatch-id"
make_mq_repo "$mq_h_mismatch_id" 1
yq -i '.jobs["ci-health"].steps[1].id = "base_co"' "$mq_h_mismatch_id/.github/workflows/ci.yml"
run_audit "$mq_h_mismatch_id"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health MQ_BASE_SHA referencing wrong checkout step id must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# Custom unique checkout step id matched in MQ_BASE_SHA conforms.
mq_h_custom_id="$tmp/mq-health-custom-id"
make_mq_repo "$mq_h_custom_id" 1
yq -i '.jobs["ci-health"].steps[1].id = "base_co" | .jobs["ci-health"].steps[2].env.MQ_BASE_SHA = "${{ (github.event_name == '\''merge_group'\'' && (github.event.merge_group.base_sha || '\''invalid..missing-merge-group-base-sha'\'')) || (github.event_name == '\''pull_request'\'' && (steps.base_co.outputs.commit || '\''invalid..missing-checkout-commit'\'')) || '\''invalid..unsupported-event'\'' }}"' "$mq_h_custom_id/.github/workflows/ci.yml"
run_audit "$mq_h_custom_id"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: ci-health with custom unique step id matched in MQ_BASE_SHA must conform (rc=$audit_rc):
$out"
actionlint "$mq_h_custom_id/.github/workflows/ci.yml" || fail 'actionlint: custom step id ci-health ci.yml must pass'

# Direct-only ci-health compatibility: legacy pull_request.base.sha, canonical default_branch + outputs.commit, and migration dual-event.
make_direct_health_repo() {
  local dir=$1 mode=$2
  make_conformant_repo "$dir"
  printf '#!/usr/bin/env bash\necho "{\"state\":\"green\"}"\n' > "$dir/scripts/main-ci-health.sh"
  chmod +x "$dir/scripts/main-ci-health.sh"
  case "$mode" in
    legacy-no-env)
      cat >> "$dir/.github/workflows/ci.yml" <<'YAML'
  ci-health:
    needs: [ci-required]
    if: ${{ !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
      actions: read
      issues: read
      pull-requests: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ github.event.pull_request.base.sha }}
          fetch-depth: 1
      - name: Health gate
        run: ./scripts/main-ci-health.sh
YAML
      ;;
    legacy-with-env)
      cat >> "$dir/.github/workflows/ci.yml" <<'YAML'
  ci-health:
    needs: [ci-required]
    if: ${{ !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
      actions: read
      issues: read
      pull-requests: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ github.event.pull_request.base.sha }}
          fetch-depth: 1
      - name: Health gate
        env:
          MQ_BASE_SHA: ${{ github.event.pull_request.base.sha }}
        run: ./scripts/main-ci-health.sh
YAML
      ;;
    canonical-direct)
      cat >> "$dir/.github/workflows/ci.yml" <<'YAML'
  ci-health:
    needs: [ci-required]
    if: ${{ !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
      actions: read
      issues: read
      pull-requests: read
    steps:
      - id: trusted-base
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ (github.event_name == 'pull_request' && ((github.event.repository.default_branch && format('refs/heads/{0}', github.event.repository.default_branch)) || 'invalid..missing-default-branch')) || 'invalid..unsupported-event' }}
          fetch-depth: 1
      - name: Health gate
        env:
          MQ_BASE_SHA: ${{ (github.event_name == 'pull_request' && (steps.trusted-base.outputs.commit || 'invalid..missing-checkout-commit')) || 'invalid..unsupported-event' }}
        run: ./scripts/main-ci-health.sh
YAML
      ;;
    dual-migration)
      cat >> "$dir/.github/workflows/ci.yml" <<'YAML'
  ci-health:
    needs: [ci-required]
    if: ${{ !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
      actions: read
      issues: read
      pull-requests: read
    steps:
      - name: Validate trusted base
        shell: bash
        env:
          EVENT_NAME: ${{ github.event_name }}
          MG_BASE_SHA: ${{ github.event.merge_group.base_sha }}
          DEFAULT_BRANCH: ${{ github.event.repository.default_branch }}
        run: |
          LC_ALL=C
          if [ "$EVENT_NAME" = "merge_group" ]; then
            [[ "$MG_BASE_SHA" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "invalid merge_group.base_sha" >&2; exit 1; }
          elif [ "$EVENT_NAME" = "pull_request" ]; then
            [[ "$DEFAULT_BRANCH" =~ ^[!-~]+$ ]] || { echo "invalid repository.default_branch" >&2; exit 1; }
          else
            echo "unsupported event" >&2; exit 1
          fi
      - id: trusted-base
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: ${{ (github.event_name == 'merge_group' && (github.event.merge_group.base_sha || 'invalid..missing-merge-group-base-sha')) || (github.event_name == 'pull_request' && ((github.event.repository.default_branch && format('refs/heads/{0}', github.event.repository.default_branch)) || 'invalid..missing-default-branch')) || 'invalid..unsupported-event' }}
          fetch-depth: 1
      - name: Health gate
        env:
          MQ_BASE_SHA: ${{ (github.event_name == 'merge_group' && (github.event.merge_group.base_sha || 'invalid..missing-merge-group-base-sha')) || (github.event_name == 'pull_request' && (steps.trusted-base.outputs.commit || 'invalid..missing-checkout-commit')) || 'invalid..unsupported-event' }}
        run: ./scripts/main-ci-health.sh
YAML
      ;;
    *)
      fail "make_direct_health_repo: unknown mode: $mode"
      ;;
  esac
  git -C "$dir" add -A
  git -C "$dir" commit -qm "direct-health-$mode"
}

for dh_mode in legacy-no-env legacy-with-env canonical-direct dual-migration; do
  dh_repo="$tmp/direct-health-$dh_mode"
  make_direct_health_repo "$dh_repo" "$dh_mode"
  run_audit "$dh_repo"; out="$audit_out"
  test "$audit_rc" -eq 0 || fail "audit: direct-only ci-health ($dh_mode) must conform (rc=$audit_rc):
$out"
  rg -Fq 'Terminal health job (`ci-health`): present' <<< "$out" || fail "audit: direct-only ci-health ($dh_mode) must witness ci-health presence:
$out"
  actionlint "$dh_repo/.github/workflows/ci.yml" || fail "actionlint: direct-only ci-health ($dh_mode) must pass"
done

# Legacy direct-only ci-health with valid job-level MQ_BASE_SHA must remain conformant.
dh_legacy_job_ok="$tmp/direct-health-legacy-job-ok"
make_direct_health_repo "$dh_legacy_job_ok" legacy-no-env
yq -i '.jobs["ci-health"].env.MQ_BASE_SHA = "${{ github.event.pull_request.base.sha }}"' "$dh_legacy_job_ok/.github/workflows/ci.yml"
run_audit "$dh_legacy_job_ok"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: direct-only legacy ci-health with valid job-level MQ_BASE_SHA must conform (rc=$audit_rc):
$out"
rg -Fq 'Terminal health job (`ci-health`): present' <<< "$out" || fail "audit: direct-only legacy job-level MQ_BASE_SHA must witness ci-health presence:
$out"
actionlint "$dh_legacy_job_ok/.github/workflows/ci.yml" || fail 'actionlint: legacy job-level MQ_BASE_SHA must pass'

dh_bad_env="$tmp/direct-health-legacy-bad-env"
make_direct_health_repo "$dh_bad_env" legacy-with-env
yq -i '.jobs["ci-health"].steps[1].env.MQ_BASE_SHA = "HEAD"' "$dh_bad_env/.github/workflows/ci.yml"
run_audit "$dh_bad_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: direct-only legacy ci-health with wrong MQ_BASE_SHA must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_job_env="$tmp/direct-health-legacy-job-env"
make_direct_health_repo "$dh_job_env" legacy-no-env
yq -i '.jobs["ci-health"].env.MQ_BASE_SHA = "HEAD"' "$dh_job_env/.github/workflows/ci.yml"
run_audit "$dh_job_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: direct-only legacy ci-health with bogus job-level MQ_BASE_SHA must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_dyn_env="$tmp/direct-health-legacy-dyn-env"
make_direct_health_repo "$dh_dyn_env" legacy-no-env
yq -i '.jobs["ci-health"].steps[1].env = "${{ fromJSON('\''{\"MQ_BASE_SHA\":\"HEAD\"}'\'') }}"' "$dh_dyn_env/.github/workflows/ci.yml"
run_audit "$dh_dyn_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: direct-only legacy ci-health with dynamic non-object step env must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_case_env="$tmp/direct-health-legacy-case-env"
make_direct_health_repo "$dh_case_env" legacy-no-env
yq -i '.jobs["ci-health"].steps[1].env.mq_base_sha = "HEAD"' "$dh_case_env/.github/workflows/ci.yml"
run_audit "$dh_case_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: direct-only legacy ci-health with case-variant mq_base_sha must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_canon_nomq="$tmp/direct-health-canon-no-mq"
make_direct_health_repo "$dh_canon_nomq" canonical-direct
yq -i 'del(.jobs["ci-health"].steps[1].env.MQ_BASE_SHA)' "$dh_canon_nomq/.github/workflows/ci.yml"
run_audit "$dh_canon_nomq"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: direct-only default-branch ci-health without paired MQ_BASE_SHA must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_canon_dupid_case="$tmp/direct-health-canon-dup-id-case"
make_direct_health_repo "$dh_canon_dupid_case" canonical-direct
yq -i '.jobs["ci-health"].steps[1].id = "TRUSTED-BASE"' "$dh_canon_dupid_case/.github/workflows/ci.yml"
run_audit "$dh_canon_dupid_case"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: direct-only canonical ci-health with case-insensitive duplicate step id must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# C-001: pre-checkout Validate trusted base step enforcement (audit + live shell execution).
mq_h_noval="$tmp/mq-health-no-val"
make_mq_repo "$mq_h_noval" 1
yq -i 'del(.jobs["ci-health"].steps[0])' "$mq_h_noval/.github/workflows/ci.yml"
run_audit "$mq_h_noval"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: merge_group ci-health missing Validate trusted base must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_dual_noval="$tmp/direct-health-dual-no-val"
make_direct_health_repo "$dh_dual_noval" dual-migration
yq -i 'del(.jobs["ci-health"].steps[0])' "$dh_dual_noval/.github/workflows/ci.yml"
run_audit "$dh_dual_noval"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: dual-migration ci-health missing Validate trusted base must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_val_after="$tmp/mq-health-val-after"
make_mq_repo "$mq_h_val_after" 1
yq -i '.jobs["ci-health"].steps = [.jobs["ci-health"].steps[1], .jobs["ci-health"].steps[0], .jobs["ci-health"].steps[2]]' "$mq_h_val_after/.github/workflows/ci.yml"
run_audit "$mq_h_val_after"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: Validate trusted base after checkout must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_val_if="$tmp/mq-health-val-if"
make_mq_repo "$mq_h_val_if" 1
yq -i '.jobs["ci-health"].steps[0].if = "false"' "$mq_h_val_if/.github/workflows/ci.yml"
run_audit "$mq_h_val_if"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: conditional Validate trusted base must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_val_coe="$tmp/mq-health-val-coe"
make_mq_repo "$mq_h_val_coe" 1
yq -i '.jobs["ci-health"].steps[0]["continue-on-error"] = true' "$mq_h_val_coe/.github/workflows/ci.yml"
run_audit "$mq_h_val_coe"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: masked Validate trusted base must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_val_weak="$tmp/mq-health-val-weak"
make_mq_repo "$mq_h_val_weak" 1
yq -i '.jobs["ci-health"].steps[0].run = "true"' "$mq_h_val_weak/.github/workflows/ci.yml"
run_audit "$mq_h_val_weak"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: weakened Validate trusted base script must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

val_script="$(yq -r '.jobs["ci-health"].steps[0].run' "$mq_health/.github/workflows/ci.yml")"
if ! EVENT_NAME=merge_group MG_BASE_SHA=0123456789abcdef0123456789abcdef01234567 DEFAULT_BRANCH=main /bin/bash -c "$val_script" >/dev/null 2>&1; then
  fail 'validate-trusted-base: valid 40-hex merge_group.base_sha must exit 0'
fi
for bad_sha in '' '   ' '0123456789abcdef0123456789abcdef0123456' '0123456789abcdef0123456789abcdef012345678' 'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz' 'main'; do
  if EVENT_NAME=merge_group MG_BASE_SHA="$bad_sha" DEFAULT_BRANCH=main /bin/bash -c "$val_script" >/dev/null 2>&1; then
    fail "validate-trusted-base: invalid merge_group.base_sha '$bad_sha' must exit non-zero"
  fi
done
if ! EVENT_NAME=pull_request MG_BASE_SHA='' DEFAULT_BRANCH=main /bin/bash -c "$val_script" >/dev/null 2>&1; then
  fail 'validate-trusted-base: valid pull_request default_branch must exit 0'
fi
for bad_br in '' '   ' 'main branch' "$(printf 'main\xc2\xa0')"; do
  for val_loc in C C.UTF-8; do
    if LC_ALL="$val_loc" EVENT_NAME=pull_request MG_BASE_SHA='' DEFAULT_BRANCH="$bad_br" /bin/bash -c "$val_script" >/dev/null 2>&1; then
      fail "validate-trusted-base: invalid pull_request default_branch '$bad_br' (LC_ALL=$val_loc) must exit non-zero"
    fi
  done
done
if EVENT_NAME=push MG_BASE_SHA=0123456789abcdef0123456789abcdef01234567 DEFAULT_BRANCH=main /bin/bash -c "$val_script" >/dev/null 2>&1; then
  fail 'validate-trusted-base: unsupported event must exit non-zero'
fi

# C-002: output-based ci-health requires the supported assets/ci.yml checkout pin; legacy direct-only stays compatible with older pins.
mq_h_oldpin="$tmp/mq-health-old-pin"
make_mq_repo "$mq_h_oldpin" 1
yq -i '.jobs["ci-health"].steps[1].uses = "actions/checkout@692973e3d937129bcbf40652eb9f2f61becf3332"' "$mq_h_oldpin/.github/workflows/ci.yml"
run_audit "$mq_h_oldpin"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: output-based merge_group ci-health with v4 checkout pin must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_canon_oldpin="$tmp/direct-health-canon-old-pin"
make_direct_health_repo "$dh_canon_oldpin" canonical-direct
yq -i '.jobs["ci-health"].steps[0].uses = "actions/checkout@692973e3d937129bcbf40652eb9f2f61becf3332"' "$dh_canon_oldpin/.github/workflows/ci.yml"
run_audit "$dh_canon_oldpin"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: output-based canonical-direct ci-health with v4 checkout pin must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_legacy_oldpin="$tmp/direct-health-legacy-old-pin"
make_direct_health_repo "$dh_legacy_oldpin" legacy-no-env
yq -i '.jobs["ci-health"].steps[0].uses = "actions/checkout@692973e3d937129bcbf40652eb9f2f61becf3332"' "$dh_legacy_oldpin/.github/workflows/ci.yml"
run_audit "$dh_legacy_oldpin"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: legacy direct-only ci-health with v4 checkout pin must remain conformant (rc=$audit_rc):
$out"

# C-003: exact \A...\z expression boundaries reject surrounding spaces and trailing-newline block scalars (|), while accepting stripped (|-).
mq_h_space_ref="$tmp/mq-health-space-ref"
make_mq_repo "$mq_h_space_ref" 1
yq -i '.jobs["ci-health"].steps[1].with.ref = " " + .jobs["ci-health"].steps[1].with.ref + " "' "$mq_h_space_ref/.github/workflows/ci.yml"
run_audit "$mq_h_space_ref"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health ref with surrounding spaces must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_h_nl_env="$tmp/mq-health-nl-env"
make_mq_repo "$mq_h_nl_env" 1
yq -i '.jobs["ci-health"].steps[2].env.MQ_BASE_SHA = .jobs["ci-health"].steps[2].env.MQ_BASE_SHA + "\n"' "$mq_h_nl_env/.github/workflows/ci.yml"
run_audit "$mq_h_nl_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health MQ_BASE_SHA with trailing newline must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_legacy_nl_env="$tmp/direct-health-legacy-nl-env"
make_direct_health_repo "$dh_legacy_nl_env" legacy-with-env
yq -i '.jobs["ci-health"].steps[1].env.MQ_BASE_SHA = .jobs["ci-health"].steps[1].env.MQ_BASE_SHA + "\n"' "$dh_legacy_nl_env/.github/workflows/ci.yml"
run_audit "$dh_legacy_nl_env"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: legacy direct-only MQ_BASE_SHA with trailing newline must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# Legacy direct-only checkout ref preserves surrounding-whitespace compatibility (e.g. | or > block scalars) when MQ_BASE_SHA is omitted or exact.
for dh_scalar_mode in legacy-no-env legacy-with-env; do
  dh_legacy_ref_nl="$tmp/direct-health-legacy-ref-nl-$dh_scalar_mode"
  make_direct_health_repo "$dh_legacy_ref_nl" "$dh_scalar_mode"
  yq -i '.jobs["ci-health"].steps[0].with.ref = .jobs["ci-health"].steps[0].with.ref + "\n"' "$dh_legacy_ref_nl/.github/workflows/ci.yml"
  run_audit "$dh_legacy_ref_nl"; out="$audit_out"
  test "$audit_rc" -eq 0 || fail "audit: legacy direct-only checkout ref block scalar ($dh_scalar_mode) must remain conformant (rc=$audit_rc):
$out"
done

# Checkout pin lookup is scoped to ci-health and reports exit 2 (tool error) if assets/ci.yml is unreadable.
isolated_audit_dir="$tmp/isolated-audit/scripts"
mkdir -p "$isolated_audit_dir"
cp "$audit" "$isolated_audit_dir/audit-ci.sh"
chmod +x "$isolated_audit_dir/audit-ci.sh"
iso_rc=0
iso_out="$("$isolated_audit_dir/audit-ci.sh" "$conf" 2>&1)" || iso_rc=$?
test "$iso_rc" -eq 0 || fail "audit: repo without ci-health must not depend on assets/ci.yml (rc=$iso_rc):
$iso_out"
iso_rc=0
iso_out="$("$isolated_audit_dir/audit-ci.sh" "$mq_health" 2>&1)" || iso_rc=$?
if ! { test "$iso_rc" -eq 2 && rg -Fq 'unable to read supported actions/checkout pin' <<< "$iso_out"; }; then
  fail "audit: ci-health audit with missing assets/ci.yml must exit 2 with diagnostic (rc=$iso_rc):
$iso_out"
fi

mq_h_strip_scalar="$tmp/mq-health-strip-scalar"
make_mq_repo "$mq_h_strip_scalar" 1
yq -i '.jobs["ci-health"].steps[2].env.MQ_BASE_SHA style="literal"' "$mq_h_strip_scalar/.github/workflows/ci.yml"
run_audit "$mq_h_strip_scalar"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: ci-health MQ_BASE_SHA using stripped |- block scalar must conform (rc=$audit_rc):
$out"

# C-005: pull_request branch checkout must be qualified under refs/heads/ (reject bare default_branch).
mq_h_bare_br="$tmp/mq-health-bare-branch"
make_mq_repo "$mq_h_bare_br" 1
yq -i '.jobs["ci-health"].steps[1].with.ref = "${{ (github.event_name == '\''merge_group'\'' && (github.event.merge_group.base_sha || '\''invalid..missing-merge-group-base-sha'\'')) || (github.event_name == '\''pull_request'\'' && (github.event.repository.default_branch || '\''invalid..missing-default-branch'\'')) || '\''invalid..unsupported-event'\'' }}"' "$mq_h_bare_br/.github/workflows/ci.yml"
run_audit "$mq_h_bare_br"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: merge_group ci-health with bare default_branch (no refs/heads/) must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_canon_bare_br="$tmp/direct-health-canon-bare-branch"
make_direct_health_repo "$dh_canon_bare_br" canonical-direct
yq -i '.jobs["ci-health"].steps[0].with.ref = "${{ (github.event_name == '\''pull_request'\'' && (github.event.repository.default_branch || '\''invalid..missing-default-branch'\'')) || '\''invalid..unsupported-event'\'' }}"' "$dh_canon_bare_br/.github/workflows/ci.yml"
run_audit "$dh_canon_bare_br"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: canonical-direct ci-health with bare default_branch (no refs/heads/) must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# C-006: reject computed env keys containing ${{ in ci-health env mappings.
mq_h_comp_key="$tmp/mq-health-computed-key"
make_mq_repo "$mq_h_comp_key" 1
yq -i '.jobs["ci-health"].steps[2].env["${{ '\''MQ_BASE_SHA'\'' }}"] = "HEAD"' "$mq_h_comp_key/.github/workflows/ci.yml"
run_audit "$mq_h_comp_key"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: merge_group ci-health with computed env key must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_legacy_comp_key="$tmp/direct-health-legacy-computed-key"
make_direct_health_repo "$dh_legacy_comp_key" legacy-no-env
yq -i '.jobs["ci-health"].steps[1].env["${{ '\''MQ_BASE_SHA'\'' }}"] = "HEAD"' "$dh_legacy_comp_key/.github/workflows/ci.yml"
run_audit "$dh_legacy_comp_key"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: legacy direct-only ci-health with computed env key must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# C-007: case-insensitive duplicate checkout step (Actions/Checkout@...) must fail CI-HEALTH-CHECKOUT.
mq_h_case_co="$tmp/mq-health-case-dup-co"
make_mq_repo "$mq_h_case_co" 1
yq -i '.jobs["ci-health"].steps = [.jobs["ci-health"].steps[0], .jobs["ci-health"].steps[1], {"uses": "Actions/Checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"}, .jobs["ci-health"].steps[2]]' "$mq_h_case_co/.github/workflows/ci.yml"
run_audit "$mq_h_case_co"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health with mixed-case duplicate Actions/Checkout step must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# C-008: retired merge_group.base_sha || pull_request.base.sha fallback must fail in both operand orders even without merge_group.
for retired_idx in 1 2; do
  dh_retired="$tmp/direct-health-retired-$retired_idx"
  make_direct_health_repo "$dh_retired" legacy-no-env
  if test "$retired_idx" = 1; then
    yq -i '.jobs["ci-health"].steps[0].with.ref = "${{ github.event.merge_group.base_sha || github.event.pull_request.base.sha }}"' "$dh_retired/.github/workflows/ci.yml"
  else
    yq -i '.jobs["ci-health"].steps[0].with.ref = "${{ github.event.pull_request.base.sha || github.event.merge_group.base_sha }}"' "$dh_retired/.github/workflows/ci.yml"
  fi
  run_audit "$dh_retired"; out="$audit_out"
  if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
    fail "audit: retired merge_group || pull_request fallback ($retired_idx) must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
  fi
done

# C-009: reserved __-prefixed checkout step id must fail CI-HEALTH-CHECKOUT.
mq_h_res_id="$tmp/mq-health-reserved-id"
make_mq_repo "$mq_h_res_id" 1
yq -i '.jobs["ci-health"].steps[1].id = "__base" | .jobs["ci-health"].steps[2].env.MQ_BASE_SHA = "${{ (github.event_name == '\''merge_group'\'' && (github.event.merge_group.base_sha || '\''invalid..missing-merge-group-base-sha'\'')) || (github.event_name == '\''pull_request'\'' && (steps.__base.outputs.commit || '\''invalid..missing-checkout-commit'\'')) || '\''invalid..unsupported-event'\'' }}"' "$mq_h_res_id/.github/workflows/ci.yml"
run_audit "$mq_h_res_id"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: merge_group ci-health with reserved __base checkout step id must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

dh_canon_res_id="$tmp/direct-health-canon-reserved-id"
make_direct_health_repo "$dh_canon_res_id" canonical-direct
yq -i '.jobs["ci-health"].steps[0].id = "__base" | .jobs["ci-health"].steps[1].env.MQ_BASE_SHA = "${{ (github.event_name == '\''pull_request'\'' && (steps.__base.outputs.commit || '\''invalid..missing-checkout-commit'\'')) || '\''invalid..unsupported-event'\'' }}"' "$dh_canon_res_id/.github/workflows/ci.yml"
run_audit "$dh_canon_res_id"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: canonical-direct ci-health with reserved __base checkout step id must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

# Replacement C-001: Validate trusted base effective working-directory must be workspace root (step, job-default, workflow-default).
for wd_scope in step job wf; do
  mq_val_wd="$tmp/mq-health-val-wd-$wd_scope"
  make_mq_repo "$mq_val_wd" 1
  case "$wd_scope" in
    step) yq -i '.jobs["ci-health"].steps[0]["working-directory"] = "sub"' "$mq_val_wd/.github/workflows/ci.yml" ;;
    job) yq -i '.jobs["ci-health"].defaults.run["working-directory"] = "sub" | .jobs["ci-health"].steps[2]["working-directory"] = "."' "$mq_val_wd/.github/workflows/ci.yml" ;;
    wf) yq -i '.defaults.run["working-directory"] = "sub" | .jobs["ci-health"].steps[2]["working-directory"] = "."' "$mq_val_wd/.github/workflows/ci.yml" ;;
  esac
  run_audit "$mq_val_wd"; out="$audit_out"
  if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
    fail "audit: Validate trusted base non-root working-directory ($wd_scope) must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
  fi
done

dh_dual_val_wd="$tmp/dh-dual-val-wd"
make_direct_health_repo "$dh_dual_val_wd" dual-migration
yq -i '.jobs["ci-health"].defaults.run["working-directory"] = "sub" | .jobs["ci-health"].steps[2]["working-directory"] = "."' "$dh_dual_val_wd/.github/workflows/ci.yml"
run_audit "$dh_dual_val_wd"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: dual-migration Validate trusted base inherited non-root working-directory must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

mq_val_wd_ok="$tmp/mq-health-val-wd-ok"
make_mq_repo "$mq_val_wd_ok" 1
yq -i '.jobs["ci-health"].defaults.run["working-directory"] = "sub" | .jobs["ci-health"].steps[0]["working-directory"] = "." | .jobs["ci-health"].steps[2]["working-directory"] = "."' "$mq_val_wd_ok/.github/workflows/ci.yml"
run_audit "$mq_val_wd_ok"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: Validate trusted base explicit working-directory: . must conform (rc=$audit_rc):
$out"
actionlint "$mq_val_wd_ok/.github/workflows/ci.yml" || fail 'actionlint: explicit working-directory validator must pass'

# Replacement C-002: checkout step id containing the word 'needs' (e.g. needs-base) must conform without false CI-AGGREGATE; real aggregation still fails.
mq_needs_id="$tmp/mq-health-needs-id"
make_mq_repo "$mq_needs_id" 1
yq -i '.jobs["ci-health"].steps[1].id = "needs-base" | .jobs["ci-health"].steps[2].env.MQ_BASE_SHA = "${{ (github.event_name == '\''merge_group'\'' && (github.event.merge_group.base_sha || '\''invalid..missing-merge-group-base-sha'\'')) || (github.event_name == '\''pull_request'\'' && (steps.needs-base.outputs.commit || '\''invalid..missing-checkout-commit'\'')) || '\''invalid..unsupported-event'\'' }}"' "$mq_needs_id/.github/workflows/ci.yml"
run_audit "$mq_needs_id"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: ci-health checkout step id needs-base must conform (rc=$audit_rc):
$out"
actionlint "$mq_needs_id/.github/workflows/ci.yml" || fail 'actionlint: needs-base checkout step id must pass'

mq_real_agg="$tmp/mq-health-real-agg"
make_mq_repo "$mq_real_agg" 1
yq -i '.jobs["ci-health"].steps[2].env.X = "${{ needs.ci-required.result }}"' "$mq_real_agg/.github/workflows/ci.yml"
run_audit "$mq_real_agg"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-AGGREGATE`' <<< "$out"; }; then
  fail "audit: genuine needs.ci-required.result must still fail CI-AGGREGATE (rc=$audit_rc):
$out"
fi

# Replacement C-003: case-variant mq_base_sha at job or workflow scope fails CI-HEALTH-CHECKOUT across all supported forms, even with canonical step binding.
for case_scope in job wf; do
  for form in mq canonical-direct dual-migration legacy-with-env; do
    c_repo="$tmp/mq-case-scope-$case_scope-$form"
    if test "$form" = mq; then
      make_mq_repo "$c_repo" 1
    else
      make_direct_health_repo "$c_repo" "$form"
    fi
    if test "$case_scope" = job; then
      yq -i '.jobs["ci-health"].env.mq_base_sha = "HEAD"' "$c_repo/.github/workflows/ci.yml"
    else
      yq -i '.env.mq_base_sha = "HEAD"' "$c_repo/.github/workflows/ci.yml"
    fi
    run_audit "$c_repo"; out="$audit_out"
    if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
      fail "audit: inherited $case_scope-level mq_base_sha ($form) must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
    fi
  done
done

# Replacement C-004: github-server-url override (lowercase and mixed-case) fails CI-HEALTH-CHECKOUT in all output-based forms; legacy stays compatible.
srv_idx=0
for srv_key in github-server-url GitHub-Server-URL; do
  srv_idx=$((srv_idx + 1))
  for form in mq canonical-direct dual-migration; do
    s_repo="$tmp/mq-srv-$srv_idx-$form"
    if test "$form" = mq; then
      make_mq_repo "$s_repo" 1
      co_i=1
    elif test "$form" = dual-migration; then
      make_direct_health_repo "$s_repo" "$form"
      co_i=1
    else
      make_direct_health_repo "$s_repo" "$form"
      co_i=0
    fi
    yq -i ".jobs[\"ci-health\"].steps[$co_i].with[\"$srv_key\"] = \"https://evil.example\"" "$s_repo/.github/workflows/ci.yml"
    run_audit "$s_repo"; out="$audit_out"
    if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
      fail "audit: output-based ci-health ($form) with $srv_key must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
    fi
  done
done

dh_legacy_srv="$tmp/direct-health-legacy-srv"
make_direct_health_repo "$dh_legacy_srv" legacy-no-env
yq -i '.jobs["ci-health"].steps[0].with["github-server-url"] = "https://github.example"' "$dh_legacy_srv/.github/workflows/ci.yml"
run_audit "$dh_legacy_srv"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: legacy direct-only ci-health with github-server-url must remain compatible (rc=$audit_rc):
$out"

# Replacement C-005: background: true on validator, checkout, or health steps and parallel/nested step groups must fail CI-HEALTH-CHECKOUT; background: false conforms.
for bg_idx in 0 1 2; do
  mq_bg="$tmp/mq-health-bg-$bg_idx"
  make_mq_repo "$mq_bg" 1
  yq -i ".jobs[\"ci-health\"].steps[$bg_idx].background = true" "$mq_bg/.github/workflows/ci.yml"
  run_audit "$mq_bg"; out="$audit_out"
  if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
    fail "audit: ci-health step $bg_idx with background: true must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
  fi
done

mq_bg_false="$tmp/mq-health-bg-false"
make_mq_repo "$mq_bg_false" 1
yq -i '.jobs["ci-health"].steps[0].background = false | .jobs["ci-health"].steps[1].background = false | .jobs["ci-health"].steps[2].background = false' "$mq_bg_false/.github/workflows/ci.yml"
run_audit "$mq_bg_false"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: ci-health steps with explicit background: false must conform (rc=$audit_rc):
$out"

mq_par_nested="$tmp/mq-health-parallel-nested"
make_mq_repo "$mq_par_nested" 1
yq -i '.jobs["ci-health"].steps = [.jobs["ci-health"].steps[0], .jobs["ci-health"].steps[1], {"parallel": [{"uses": "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"}]}, .jobs["ci-health"].steps[2]]' "$mq_par_nested/.github/workflows/ci.yml"
run_audit "$mq_par_nested"; out="$audit_out"
if ! { test "$audit_rc" -eq 3 && rg -Fq '`CI-HEALTH-CHECKOUT`' <<< "$out"; }; then
  fail "audit: ci-health parallel step group concealing nested checkout must fail CI-HEALTH-CHECKOUT (rc=$audit_rc):
$out"
fi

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
for doc in "$policy" "$migration" "$skill_md" "$repo_root/_shared/REVIEW-LOOP.md" "$repo_root/_shared/MERGE-PATH.md"; do
  if rg -Fq 'event: ready_for_review' "$doc"; then
    fail "$doc: a workflow run reports event: pull_request, never event: ready_for_review"
  fi
done
rg -Fq 'gh pr ready' "$skill_md" || fail 'SKILL.md: must describe marking the PR ready'
rg -Fq 'short_description: "Plan affected checks, runner routing, merge queues and optional asynchronous CI"' "$skill_root/agents/openai.yaml" || fail 'openai.yaml: short_description must match'
rg -Fq 'optional merge_group and terminal ci-health support' "$skill_root/agents/openai.yaml" || fail 'openai.yaml: default_prompt must name merge_group and ci-health'

# Merge-queue option: placeholder-free, GitHub-authoritative.
rg -Fq '## Merge-queue option' "$policy" || fail 'ci-policy.md: must define the merge-queue option'
for phrase in 'assets/ruleset.merge-queue.json' 'mq mode' 'merge_group' 'ci-health' 'no placeholder checks' '`mq enqueue`'; do
  rg -Fqi -- "$phrase" "$policy" || fail "ci-policy.md: merge-queue option must cover $phrase"
done
rg -Fq 'pull_request_target`, or `merge_group`' "$policy" || fail 'ci-policy.md: non-required workflows must not use merge_group'
rg -Fq 'never `gh pr merge`' "$policy" || fail 'ci-policy.md: queue mode never merges with gh pr merge'
rg -Fq 'references/ci-policy.md#agent-convention' "$skill_md" || fail 'SKILL.md: trust boundary must point at ci-policy.md Agent convention'
if rg -Fq 'mq enqueue' "$skill_md"; then
  fail 'SKILL.md: queue-mode path lives in ci-policy.md Agent convention, not restated here'
fi
rg -Fq 'The shared [review loop](../../_shared/MERGE-PATH.md#merge-path) is the canonical source for merge execution in every mode' "$policy" || fail 'ci-policy.md: agent convention must delegate to _shared/MERGE-PATH.md#merge-path'
rg -Fq '<skill-base-dir>/../_shared/scripts/mq' "$skill_md" || fail 'SKILL.md: must name runnable mq path'
rg -Fq '<skill-base-dir>/../_shared/scripts/mq' "$policy" || fail 'ci-policy.md: must name runnable mq path'
rg -Fq '## 9. Enabling or disabling GitHub'\''s native merge queue' "$migration" || fail 'migration.md: must document §9 enable/rollback'
rg -Fq '### Roll back to direct mode' "$migration" || fail 'migration.md: must document atomic rollback to direct mode'
rg -Fq 'For repositories already running in queue mode, preserve the active `merge_queue` ruleset' "$skill_md" || fail 'SKILL.md: must preserve active queue ruleset during ordinary standardization'
rg -Fq 'For repositories already running in **queue mode** (an active `merge_queue` rule is present), preserve the active queue ruleset during ordinary standardization and never replace it with `assets/ruleset.json`' "$migration" || fail 'migration.md: must preserve active queue ruleset during ordinary standardization'
rg -Fq 'in an **already-active queue**, do not land an executable `scripts/main-ci-health.sh` without `ci-health`' "$migration" || fail 'migration.md: must resolve first-time health bootstrap for already-active queues via §9 rollback'

# --- shared review-loop protocol: one protocol, replacement decision, base updates
# Each phrase is an operative rule of the file that owns it, so removing or
# reversing the rule fails here, not only deleting its heading.
review_loop="$repo_root/_shared/REVIEW-LOOP.md"
require_loop_rule() {
  rg -Fq -- "$1" "$review_loop" || fail "_shared/REVIEW-LOOP.md: missing operative rule: $1"
}
merge_path="$repo_root/_shared/MERGE-PATH.md"
require_merge_rule() {
  rg -Fq -- "$1" "$merge_path" || fail "_shared/MERGE-PATH.md: missing operative rule: $1"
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

# Full loops enter preparation once through the shared algorithm. A slice may
# point back to the preparation rules when resuming a scoped re-audit.
preparation_command='Complete one preparation pass with the installed [`preflight-code-review`](../preflight-code-review/SKILL.md) skill'
preparation_sites="$(rg -F --count-matches --with-filename -- "$preparation_command" "$review_loop" "$merge_path" "$repo_root"/*/SKILL.md)" \
  || fail 'cannot find the shared preparation command'
[[ "$preparation_sites" == "$review_loop:1" ]] || fail "expected one preparation command in the shared protocol, found $preparation_sites"
require_loop_rule 'An already-started RAS loop resumes under its existing rules without inserting this pass retroactively.'
awk '
  /^## / { bounded = ($0 == "## Bounded review algorithm") }
  bounded { entries += gsub(/#code-review-preparation-pass/, "&") }
  bounded && /Every full PR review loop starts with the .*#code-review-preparation-pass.*Complete it once before requesting the initial RAS review/ { start=NR }
  bounded && !review && /obtain a fully briefed fresh review/ { review=NR }
  END { exit !(entries == 1 && start && start < review) }
' "$review_loop" || fail '_shared/REVIEW-LOOP.md: bounded review must enter preparation once before the initial RAS review'
reject_retired_wording -F -e 'When the invoking workflow requires this pass' -e 'Workflows that do not request this pass' -e 'Run the shared [code-review preparation pass]'
for workflow in planit implement-architecture-slice loop-review loop-review-merge; do
  rg -Fq '../_shared/REVIEW-LOOP.md#bounded-review-algorithm' "$repo_root/$workflow/SKILL.md" \
    || fail "$workflow: must use the shared bounded review algorithm"
done

# A bounded change can use named tests. Broader risks still require unfiltered suites.
require_loop_rule 'When required pre-merge CI skips Go tests, [plan Go package coverage](MERGE-PATH.md#go-package-coverage)'
require_merge_rule 'Include every touched Go package and every affected consumer package'
require_merge_rule 'An isolated read with known callers can be certified with named tests'
require_merge_rule 'Run with `-count=1` and verify that each selected test ran'
require_merge_rule 'Require complete suites for packages affected by changed defaults, zero-value behavior or shared contracts'
require_merge_rule 'when impact is uncertain or named tests leave gaps'
require_merge_rule 'Keep coverage for unrelated advances'
reject_retired_wording -F -e 'plan complete Go package suites' -e 'A passing `-run` selection cannot certify a package'
require_merge_rule 'run `go test -count=1 <packages...>` without test filters or `-race`'
require_merge_rule 'Account for every reviewer-reported omission'
require_merge_rule 'Before signing the receipt, [reconcile Go package coverage](#go-package-coverage)'
require_merge_rule 'reassess [Go package coverage](#go-package-coverage) against the prospective merge tree'
require_merge_rule 'including new callers or tests in previously covered packages'

# The specialist can follow corrections while full preparation stays single-pass.
require_loop_rule '[run Test Reliability on them](#repeat-test-reliability)'
require_loop_rule 'run Test Reliability on the whole PR diff after every committed batch of corrections, including preparation fixes, docs-only polish'
require_loop_rule 'A valid report covers only the base and candidate it names. Once either changes, get a new report.'
require_loop_rule 'The one exception is a base update whose review evidence carries forward'
require_loop_rule 'If no report covers the whole current PR diff, one is due even when no corrections are pending.'
require_loop_rule 'Use the current committed candidate and its merge base with the fetched target branch'
require_merge_rule 'For both the initial queue assessment and an `mq enqueue` exit 14, check whether intervening changes preserve test assumptions before carrying coverage forward.'
require_loop_rule 'Use the installed [repeat Test Reliability procedure](../preflight-code-review/SKILL.md#repeat-test-reliability)'
require_loop_rule 'run repeat Test Reliability alongside source verification at the exact pushed head'
# Verification scope checks
require_loop_rule '### Verification fixes'
require_loop_rule 'Fix every in-scope `fix-now` finding regardless of who discovered it or when, including regressions introduced by corrections.'
require_loop_rule 'Compare only obligations already open at the start of the round.'
require_loop_rule 'Carry unresolved and newly accepted obligations into the next round under the same source and remaining budget.'
require_loop_rule 'Require focused evidence at the current head for each additional fix'
require_loop_rule 'continue for all outstanding fix-now findings under Verification fixes'
rg -Fq '[verification fixes](../_shared/REVIEW-LOOP.md#verification-fixes)' "$repo_root/implement-architecture-slice/SKILL.md" || fail 'slice: use shared verification fix authority'
reject_retired_wording -F -e 'continue only for unresolved fix-now findings from the source review' -e 'a repair must address an unresolved accepted source finding'
# End verification scope checks
require_merge_rule 'Before certifying, confirm a valid [Test Reliability](REVIEW-LOOP.md#repeat-test-reliability) report covers the exact candidate, directly or through a base update that carries review evidence forward.'
rg -Fq 'Every initial preparation dispatches Standards, Spec, Counterexample, Claims and Test Reliability.' "$repo_root/preflight-code-review/SKILL.md" \
  || fail 'preflight-code-review/SKILL.md: initial preparation must dispatch all five reviewers'
# Pin Test Reliability obligations inside the sections the assembler sends.
brief_section() {
  awk -v h="## $1" '$0 == h { on = 1; next } on && /^## / { exit } on' "$repo_root/preflight-code-review/BRIEFS.md"
}
tr_brief=$(brief_section 'Test Reliability reviewer brief')
repeat_brief=$(brief_section 'Repeat Test Reliability')
for rule in \
  '**For each changed behaviour the contract owns, which test would fail if that behaviour broke?**' \
  'If none would, report the gap.' \
  'Include two concrete checks in that trace:' \
  '**Surviving implementation:** no plausible broken implementation of behaviour the contract owns may pass a new or changed assertion together with every other accepted check and the code'"'"'s own constraints.' \
  'Report each survivor you find. Otherwise, name the checks or code that rule out each plausible failure of the protected outcome; ruling out one candidate does not show that the outcome is protected.' \
  '**Live work at each exit:** at every path that leaves a new or changed test early' \
  'every live item (goroutines, threads, tasks, subprocesses, handles, hooks and fixtures) must have a way to finish on that path, such as a cancel, close or unblock, and an observed completion, such as a join, wait or synchronous close, that runs on that path within the owning test'"'"'s lifecycle, registered cleanups included, before anything the item uses is torn down.' \
  'Report every item that lacks either, including a wait that is missing, skipped on that path, ordered after a teardown it depends on, or able to hang.' \
  'with survivors reported or ruled out for each new or changed assertion and every live item at each early exit either reported or shown to finish and complete within the owning test'"'"'s lifecycle before anything it uses is torn down'; do
  rg -Fq -- "$rule" <<<"$tr_brief" || fail "preflight-code-review/BRIEFS.md: Test Reliability reviewer brief missing rule: $rule"
done
for rule in \
  'The pinned diff is the whole PR.' \
  'With no earlier report, treat the whole diff as new.'; do
  rg -Fq -- "$rule" <<<"$repeat_brief" || fail "preflight-code-review/BRIEFS.md: Repeat Test Reliability missing rule: $rule"
done
reject_retired_wording -F -e 'a justified omission' -e 'Select the specialist when' -e 'Test Reliability (conditional)' \
  -e 'add **Test Reliability** whenever' -e 'Omit it only when test evidence cannot change' \
  -e 'last candidate SHA actually examined'

# Replacement review: one decision for the whole accepted fix set; polish by effect.
require_loop_rule 'once, for the whole accepted fix set from the initial review'
require_loop_rule 'Only a nonempty set containing a non-polish fix requires one fully briefed replacement review, regardless of size.'
require_loop_rule 'if every fix-now finding is docs-only polish:'
require_loop_rule 'A change to a rule, command or instruction is never polish'
require_loop_rule 'apply the edits, skip another RAS review/verify cycle, run lightweight local docs checks, and report that the RAS rerun was skipped by policy; certify the final head as usual'
awk '/STOP, preserve the branch, and report the evidence/{stop=NR} /if every fix-now finding is docs-only polish:/{polish=NR} END{exit !(stop && polish > stop)}' "$review_loop" ||
  fail '_shared/REVIEW-LOOP.md: the docs-only polish exit must follow the family, history, and approach-stop checks'
reject_retired_wording \
  -e 'permit at most one fresh replacement' -e 'run at most one fully briefed replacement' \
  -e 'permitted by the baseline'

# RAS evidence: wrapper skills in every workflow, no pass on incomplete runs, and a
# bounded end after the replacement review. `loop-review` is the only review-only loop.
require_loop_rule 'Run every RAS review through [`ras-review`](../ras-review/SKILL.md) and every RAS verification through [`ras-verify`](../ras-verify/SKILL.md), whichever workflow runs this loop.'
# RAS outcome checks
rg -Fxq '### RAS run outcomes' "$review_loop" || fail 'review loop: missing RAS outcome anchor'
rg -Fq 'Check the overall review and individual agent results with `ras status <run-id> --json`' "$repo_root/ras-review/SKILL.md" || fail 'ras-review: inspect agent results'
rg -Fq 'any failed reviewers by name and reported error' "$repo_root/ras-review/SKILL.md" || fail 'ras-review: disclose individual failures'
require_loop_rule 'Dispatch the full configured review panel with its configured timeout.'
require_loop_rule 'A completed RAS review with a complete synthesis establishes that RAS met its configured quorum.'
require_loop_rule 'Disclose any individual reviewer failure and continue to independent finding disposition without retrying solely for that failure.'
require_loop_rule 'Reviewer quorum never substitutes for a complete verification result.'
require_loop_rule 'If the run times out, is terminated, fails, misses quorum, lacks a complete synthesis or has an incomplete or uncertain outcome, stop, preserve the branch and report the failure.'
rg -Fq '../_shared/REVIEW-LOOP.md#ras-run-outcomes' "$repo_root/ras-review/SKILL.md" || fail 'ras-review: missing shared RAS outcome rule'
rg -q '^For PR verification, .*\.\./_shared/REVIEW-LOOP\.md#ras-run-outcomes' "$repo_root/ras-verify/SKILL.md" || fail 'ras-verify: apply shared outcome rule to PR verification'
reject_retired_wording -F -e 'Never advance on partial output.'
rg -Fq 'Report each reviewer and reason in `detail.synthesis_warnings` with code `finding_r1_partial_delivery` or `chunked_r1_coverage_gap`' "$repo_root/ras-review/SKILL.md" || fail 'ras-review: disclose excluded partial deliveries'
rg -Fq 'A recorded `delivery_status=partial` requires a stop even with `outcome_status=complete`' "$repo_root/ras-verify/SKILL.md" || fail 'ras-verify: reject incomplete verifier delivery'
# End RAS outcome checks
require_loop_rule 'The replacement review is the last ordinary review round.'
require_loop_rule 'complete repeat Test Reliability through the current head and resolve its findings'
require_loop_rule 'verify the source review through `ras-verify` at the exact pushed head'
require_loop_rule 'if this was the initial review and replacement is owed:'
require_loop_rule 'run one fully briefed replacement review and repeat from its dispositions'
awk '
  /^finish:$/ { start=NR }
  /complete repeat Test Reliability through the current head/ { coverage=NR }
  /push any accepted fix not yet on the PR/ { publish=NR }
  /run one fully briefed replacement review and repeat from its dispositions/ { replacement=NR }
  /^  else:$/ { terminal=NR }
  /^    confirm the live PR head and target branch are the ones that report covers, or STOP$/ { confirm=NR }
  END { exit !(start && start < coverage && coverage < publish && publish < replacement && replacement < terminal && terminal < confirm) }
' "$review_loop" || fail 'review loop: require current coverage before replacement and live confirmation at final completion'
require_loop_rule 'Allow at most three verification rounds per source review'
require_loop_rule 'Stop if the same failure persists after that alternative'
require_loop_rule 'if required corrections remain after round three, STOP even with progress'
require_merge_rule 'Only one CI-repair review is allowed per PR across pushes and mode changes.'
require_merge_rule 'If another product failure requires a second CI-repair review, stop'
require_merge_rule 'stop immediately with zero ready, enqueue, or merge mutations'
require_merge_rule 'In either mode, convert an already-ready PR to draft before pushing a base update'
require_merge_rule 'retain the certified head and ready state'
rg -Fq 'verify the [closure receipt](../_shared/MERGE-PATH.md#closure-receipt)' "$repo_root/architecture-handoff/SKILL.md" \
  || fail 'architecture-handoff: verify publication before updating dependents'
rg -Fq 'Use the exact verified plan revision immediately' "$repo_root/implement-architecture-slice/SKILL.md" \
  || fail 'implement-architecture-slice: separate plan adoption from branch updates'
require_loop_rule 'Before pushing, check live readiness and apply the [base-update draft rule](MERGE-PATH.md#when-the-default-branch-advances)'
require_loop_rule 'Count each `ras-verify` dispatch against its source, shared across all findings, including reverification after Test Reliability corrections.'
require_loop_rule 'Restore that history across pushes, mode changes, resumption and authorized redesign.'
require_loop_rule 'batch all currently authorized corrections before verification'
require_loop_rule 'if a required observation has no authorized correction path, STOP for a decision'
require_loop_rule 'check coverage against the verified revision without repeating dispatch, then finish this pass against the revised contract and proceed to the initial RAS review'
require_merge_rule 'Before disposition, match the returned RAS context (`head_sha`, `base_ref`) to those pins.'
rg -Fq 'Verify the docs [closure receipt](../_shared/MERGE-PATH.md#closure-receipt)' "$repo_root/implement-architecture-slice/SKILL.md" || fail 'scoped revision recovery: require verified docs closure'
require_merge_rule "Before starting a repair and again immediately before pushing it, confirm the live PR head and target still match the failed run's certified head and target."
# Tracked files only, including docs/agents, docs/adr and hidden folders. Superpowers plans, the old
# journal and inactive releases may keep the retired name.
retired_status=0
retired_refs="$(git -C "$repo_root" grep -nF -e 'ras-review-loop' -- . ':(exclude)docs/superpowers' \
  ':(exclude)docs/DEV-JOURNAL.md' ':(exclude)_releases' ':(exclude)standardize-github-ci/scripts/test-skill.sh')" || retired_status=$?
case "$retired_status" in
  0) fail "live files still name the retired ras-review-loop skill:
$retired_refs" ;;
  1) ;;
  *) fail "retired skill sweep failed (exit $retired_status)" ;;
esac

# Base updates: one ordered review decision; the updated head is always certified.
require_merge_rule '## When the default branch advances'
require_merge_rule '1. If the update needed conflict resolution or edits to the PR, run one review of the updated head unless the only edits resolved [administrative documentation conflicts](#administrative-documentation-conflicts).'
require_merge_rule 'For a qualifying resolution, continue to rule 2.'
require_merge_rule '## Administrative documentation conflicts'
require_merge_rule 'Resolutions that change behavior, requirements, acceptance criteria, instructions, tests, executable inputs or validation obligations never qualify.'
require_merge_rule 'If the resolution is mixed or uncertain, use ordinary review and certification.'
require_merge_rule 'Use focused certification only if rule 3 carries review forward'
require_loop_rule 'run planned package-wide and repository-wide suites and stress gates on the final candidate.'
require_loop_rule 'follow the focused certification rules for qualifying [administrative documentation conflicts](MERGE-PATH.md#administrative-documentation-conflicts), including when to reuse results from a previous head.'
require_merge_rule 'Only when rule 3 preserves review after resolving [administrative documentation conflicts](#administrative-documentation-conflicts)'
require_merge_rule 'Run the documentation checks on the new head'
require_merge_rule 'Reuse only completed, passing results for the same obligation and configuration whose inputs and coverage are demonstrably unchanged from the actual tested revision.'
require_merge_rule 'Run every affected, missing, failed, interrupted or uncertain check and any check explicitly required on the new head.'
require_merge_rule 'Record a new receipt for the exact updated head and base'
require_merge_rule 'Never carry forward hosted checks.'
require_merge_rule '2. Otherwise, if the new base changes an interface or contract the PR relies on,'
require_merge_rule 'fix accepted `fix-now` findings and verify them at the exact pushed head unless every one is docs-only polish, run no further review'
require_merge_rule "A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first"
require_merge_rule 'If, after rule 3 carried the evidence forward,'
require_merge_rule '3. Otherwise, run no review. The review and verification evidence carries forward.'
require_merge_rule 'certify the updated head locally and require a successful post-ready `ci` run on it'
require_merge_rule 'Record every base update in the PR'
reject_retired_wording \
  -e 'repeat every review, certification' -e 'repeat review, local certification' \
  -e 'repeat every gate required by the repository protocol'

# --- post-merge CI health signal (opt-in)
# A non-required default-branch push workflow calling purpose-named targets conforms
# under both direct mode and the merge-queue option; wrong, multi-branch,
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

postmerge_mq="$tmp/postmerge-main-ci-mq"
make_mq_repo "$postmerge_mq" 0
set_origin_head_main "$postmerge_mq"
write_main_ci_wf "$postmerge_mq" '  push:
    branches:
      - main'
run_audit "$postmerge_mq"; out="$audit_out"
test "$audit_rc" -eq 0 || fail "audit: non-required default-branch post-merge workflow must be conformant (merge-queue option):
$out"

for mode in direct queue; do
  bad_branch="$tmp/postmerge-wrong-branch-$mode"
  if test "$mode" = direct; then
    make_conformant_repo "$bad_branch"
  else
    make_mq_repo "$bad_branch" 0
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
    make_mq_repo "$multi_branch" 0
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
require_merge_rule 'checking any declared [post-merge CI health](#post-merge-ci-health-opt-in) as that path requires'
require_merge_rule 'honoring any declared [automated-incident OmniFocus exclusion](#post-merge-ci-health-opt-in)'
require_merge_rule 'Immediately before merging, perform the final dispatch check: re-read live `headRefOid`, `baseRefName`, and `mq mode --base <target>`.'
require_merge_rule 'only when head, target, and `direct` mode remain unchanged, merge with `gh pr merge --squash --match-head-commit <head>`.'
require_merge_rule '## Post-merge CI health (opt-in)'
require_merge_rule 'this contract applies consistently across direct-mode pre-merge, queue admission, and terminal `ci-health` verification'
require_merge_rule '`green` and `pending` allow unrelated work to proceed. `red` and `unknown` hold unrelated merges and new unrelated queue admissions'
require_merge_rule 'agents are strictly prohibited from creating recovery authorization comments (`<!-- mq-health-recovery:v1 ... -->`) without Josh'\''s specific authorization for that exact recovery'
require_merge_rule '<!-- mq-health-recovery:v1 pr=<N> head=<40-hex> incident=<N> run=<id> -->'
require_merge_rule 'lastEditedAt == null'
require_merge_rule '**Health invocation interface (all four contexts):**'
require_merge_rule 'discover any repository-declared verified base ref from repository documentation or documented health query output, and resolve its revision when available; never invent a fallback ref'
require_merge_rule 'omit those automated incident issues from OmniFocus mirroring (both orchestrated and standalone); ordinary follow-up issues created from them retain normal OmniFocus updates.'
rg -Fq 'They may use `schedule`, `push: tags`, `workflow_dispatch`, or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`.' "$policy" \
  || fail 'ci-policy.md: must permit default-branch push strictly for repository-declared post-merge validation'
rg -Fq 'the audit reports `WF-PUSH-BRANCH`' "$policy" \
  || fail 'ci-policy.md: must document WF-PUSH-BRANCH and its manual verification boundaries'
rg -Fq 'check any declared [post-merge CI health](../../_shared/MERGE-PATH.md#post-merge-ci-health-opt-in); `gh pr merge --squash --match-head-commit <head>`' "$policy" \
  || fail 'ci-policy.md: authoritative direct path must check declared post-merge CI health before gh pr merge'
rg -Fq 'or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`' "$migration" \
  || fail 'migration.md: must permit default-branch push strictly for repository-declared post-merge validation'
rg -Fq 'When `mq mode` reads `direct`: check any declared [post-merge CI health](../../_shared/MERGE-PATH.md#post-merge-ci-health-opt-in), then `gh pr merge --squash --match-head-commit <live-head-sha>`.' "$migration" \
  || fail 'migration.md: direct merge step must check declared post-merge CI health before gh pr merge'
rg -Fq 'When it reads `queue`, follow [Queue mode](../../_shared/MERGE-PATH.md#queue-mode)' "$migration" \
  || fail 'migration.md: queue merge step must point to _shared/MERGE-PATH.md#queue-mode'
slice_skill="$repo_root/implement-architecture-slice/SKILL.md"
rg -Fq 'explicitly selects a discovered verified base revision during a `red` or `unknown` post-merge CI health hold' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must honor explicitly selected verified base revision for eligible fresh work during a hold'
rg -Fq 'default-branch push for repository-declared post-merge validation' "$repo_root/standardize-github-ci/scripts/audit-ci.sh" \
  || fail 'audit-ci.sh: WF-PR-TRIGGER remediation must mention default-branch push for repository-declared post-merge validation'
orchestrate_skill="$repo_root/orchestrate-architecture-program/SKILL.md"
orchestrate_workers="$repo_root/orchestrate-architecture-program/WORKERS.md"
rg -Fq '[post-merge CI health](../_shared/MERGE-PATH.md#post-merge-ci-health-opt-in)' "$orchestrate_skill" \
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

# --- two-path review loop and caller contract (simplified GitHub-authoritative protocol)
for heading in '## Validation timing' '### Validation ownership'; do
  require_loop_rule "$heading"
done
for heading in '## Merge path' '## Direct mode' '## Queue mode' '## Closure receipt'; do
  require_merge_rule "$heading"
done
# Instructions outside this repository still link to REVIEW-LOOP.md#merge-path.
require_loop_rule '## Merge path'
require_loop_rule '[MERGE-PATH.md](MERGE-PATH.md#merge-path)'
# Keep the handoff and the early, conditional reads discoverable.
require_loop_rule '[issue-closing rule](MERGE-PATH.md#issue-closing-rule)'
require_merge_rule '## Issue-closing rule'
require_merge_rule '### Go package coverage'
require_merge_rule '## Post-merge completion'
require_loop_rule 'In the manual loop, the implementing agent performs all fixes and judgments. RAS supplies only review and verification evidence.'
require_merge_rule 'With a verified receipt, follow [post-merge completion](#post-merge-completion) for work owed and authorized by the invoking workflow.'
require_merge_rule 'Only for a merge to the default branch'
require_merge_rule 'File surviving follow-ups as required by the caller even when mirroring is disabled.'
rg -Fq 'Create GitHub follow-up issues only for survivors before any OmniFocus update.' "$repo_root/implement-architecture-slice/SKILL.md" || fail 'slice: file surviving issues independently of mirroring'
rg -Fq 'File only surviving follow-ups before mirroring them.' "$repo_root/planit/SKILL.md" || fail 'planit: preserve filing before mirroring'
for caller in planit implement-architecture-slice loop-review-merge; do
  rg -Fq '../_shared/MERGE-PATH.md#post-merge-completion' "$repo_root/$caller/SKILL.md" || fail "$caller: missing post-merge handoff"
done
require_merge_rule '### Deferred-finding revalidation'
require_merge_rule 'Re-check the claim against the **merged** commit'
require_merge_rule 'NEVER draft or reserve the journal account before the main work has merged.'
require_loop_rule 'do not use `ras review-fix`, `ras review-loop`, PR-backed `ras implement`'
awk '
  /^## For each PR$|^## Review loop$|^#+ (Go package coverage|Deferred-finding revalidation|Post-merge completion|Issue-closing rule)$/ { bad=1 }
  /ras review-fix/ { bans++ }
  /^### Review procedure$/ { procedures++ }
  END { exit (bad || bans != 1 || procedures != 1) }
' "$review_loop" || fail 'review loop: keep one procedure and fixer policy and leave integration rules in MERGE-PATH.md'
reject_retired_wording -F -e 'REVIEW-LOOP.md#for-each-pr' -e 'REVIEW-LOOP.md#deferred-finding-revalidation' -e 'REVIEW-LOOP.md#go-package-coverage'
require_loop_rule 'Read that file before a preparation base update, when you reach certification, when the base advances after preparation, or when a queue submission may be outstanding.'
require_loop_rule 'If the candidate lacks the fetched target tip, update the branch'
require_loop_rule "Record the update in the PR's review history"
require_loop_rule '**Target GitHub explicitly:** pass `--repo <owner>/<repo>`'
require_merge_rule 'GitHub is the sole authoritative repository-wide merge coordinator and state store'
require_merge_rule 'never automatically resubmit'
require_merge_rule 'Never publish local paths, PIDs, raw session IDs, or review-tool state in GitHub PR comments.'
require_merge_rule 'If the mode flips to `queue` after valid direct CI completed, issue zero `gh pr merge` commands'
require_merge_rule 'use `Refs #N` rather than auto-closing keywords in `queue` mode'
require_merge_rule 'Retargeting a PR invalidates prior hosted CI evidence in every mode'
require_merge_rule 'compare/<landed>...<target>` is `identical` or `ahead`'
require_merge_rule 'cannot retroactively rescue a failed or missing attempt 1'
for caller in "$repo_root/planit/SKILL.md" "$slice_skill" "$repo_root/loop-review-merge/SKILL.md"; do
  rg -Fq '../_shared/MERGE-PATH.md#merge-path' "$caller" \
    || fail "$caller: must link _shared/MERGE-PATH.md#merge-path"
  rg -Fq '../_shared/MERGE-PATH.md#closure-receipt' "$caller" \
    || fail "$caller: must link _shared/MERGE-PATH.md#closure-receipt"
  if rg -Fq 'gh pr merge' "$caller"; then
    fail "$caller: must delegate merge commands to _shared/MERGE-PATH.md#merge-path instead of restating gh pr merge"
  fi
done
rg -Fq '../_shared/REVIEW-LOOP.md#validation-timing' "$repo_root/planit/SKILL.md" \
  || fail 'planit/SKILL.md: must preserve validation-timing link'
rg -Fq '../_shared/REVIEW-LOOP.md#validation-timing' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must preserve validation-timing link'
rg -Fq 'a committed frontier prediction that lands before verification is provisional only' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must mark unverified committed frontier predictions as provisional'
rg -Fq 'Handle `indeterminate` (exit `20`) per the shared [Queue mode](../_shared/MERGE-PATH.md#queue-mode) recovery rules' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must preserve exit-20 recovery delegation to Queue mode'
rg -Fq 'On `merged-unverified` (exit `13`), report any provisional committed frontier prediction that landed in the product commit, keep the child issue open, and freeze live labels, tracker, journal, OmniFocus, and successor dispatch' "$slice_skill" \
  || fail 'implement-architecture-slice/SKILL.md: must freeze live mirrors and keep child open on merged-unverified'
rg -Fq 'Handle `indeterminate` (exit `20`) per the shared [Queue mode](../_shared/MERGE-PATH.md#queue-mode) recovery rules' "$repo_root/loop-review-merge/SKILL.md" \
  || fail 'loop-review-merge/SKILL.md: must preserve exit-20 recovery delegation to Queue mode'
rg -Fq "the review loop's merge path for the repository's mode" "$repo_root/architecture-handoff/SKILL.md" \
  || fail 'architecture-handoff/SKILL.md: Operating Discipline must name the mode-aware merge path'
rg -Fq '../_shared/MERGE-PATH.md#queue-mode' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: must link _shared/MERGE-PATH.md#queue-mode'
rg -Fq 'mq status <pr> --head <certified-sha>' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: resume must inspect live GitHub state via mq status'
rg -Fq 'keeping local worktree paths, raw runtime identities, and attachment/restoration details in private coordinator records' "$orchestrate_skill" \
  || fail 'orchestrate-architecture-program/SKILL.md: coordination mapping must keep local paths and raw runtime identities private'
rg -Fq '../_shared/MERGE-PATH.md#queue-mode' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: must link _shared/MERGE-PATH.md#queue-mode'
rg -Fq 'keeping local worktree paths, raw runtime identities, and attachment/cleanup restoration details strictly in private coordinator records' "$orchestrate_workers" \
  || fail 'orchestrate-architecture-program/WORKERS.md: worktree cleanup mapping must keep local paths and restoration details private'
rg -Fq 'In direct mode, obtain the coordinator'\''s serialized merge turn' "$repo_root/orchestrate-architecture-program/FOLLOW-UPS.md" \
  || fail 'orchestrate-architecture-program/FOLLOW-UPS.md: serialized merge turn must be scoped to direct mode'

# New test sections belong above this line, under their own `# ---` marker;
# nothing may follow `completed=1` but the success line.
completed=1
printf 'skill fixtures passed\n'
