#!/usr/bin/env bash
# Merge-queue placeholder: the body of the `Placeholder` step of every lane job in
# the merge-queue variant of ci.yml, inlined there verbatim without this first line.
# It runs on pull_request events to the default branch while vars.MERGE_QUEUE is
# on, before checkout, and passes only while the merge queue is really in force: it
# fetches the base revision's vendored scripts/ci-queue-policy.sh through the
# contents API and runs its `placeholder` check, which compares the live branch
# rules with the active policy at the base. A missing input or failed read fails
# the step, which blocks both admission and a direct merge.
# Inputs, all set by GitHub Actions: GH_TOKEN (the step env), GITHUB_REPOSITORY,
# GITHUB_EVENT_PATH (its .pull_request.base.sha) and GITHUB_BASE_REF.
set -euo pipefail
fail() {
  printf 'ci-queue-placeholder: %s\n' "$*"
  exit 1
}
unset GH_HOST GH_REPO
[ -n "${GH_TOKEN:-}" ] || fail "GH_TOKEN is not set"
[ -n "${GITHUB_REPOSITORY:-}" ] || fail "GITHUB_REPOSITORY is not set"
[ -n "${GITHUB_BASE_REF:-}" ] || fail "GITHUB_BASE_REF is not set"
[ -f "${GITHUB_EVENT_PATH:-}" ] || fail "GITHUB_EVENT_PATH does not name the event file"
base_sha=$(jq -r '.pull_request.base.sha // empty' "$GITHUB_EVENT_PATH") || fail "cannot read the event file"
[[ $base_sha =~ ^[0-9a-f]{40}$ ]] || fail "the event has no 40-hex pull_request.base.sha"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
gh api -H 'Accept: application/vnd.github.raw+json' \
  "repos/$GITHUB_REPOSITORY/contents/scripts/ci-queue-policy.sh?ref=$base_sha" >"$dir/policy.sh" ||
  fail "cannot read scripts/ci-queue-policy.sh at the base $base_sha"
# A successful empty read is no check: running it would pass.
[ -s "$dir/policy.sh" ] || fail "scripts/ci-queue-policy.sh at the base $base_sha is empty"
# The running interpreter, never a `bash` found on PATH.
MQ_BASE_SHA=$base_sha MQ_BASE_REF=$GITHUB_BASE_REF "$BASH" "$dir/policy.sh" placeholder
