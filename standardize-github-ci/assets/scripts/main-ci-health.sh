#!/usr/bin/env bash
# Repository-owned post-merge main-ci health query.
# Builds to a temporary binary so distinct exit codes are preserved verbatim:
#   0 = green or pending (or qualified --exact)
#   1 = red (or unqualified --exact)
#   2 = unknown or tool/API error
set -euo pipefail

repo_root="$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)"
tmp_dir=""
if ! tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/main-ci-health.XXXXXX" 2>/dev/null)"; then
  printf '{"state":"unknown","reason":"failed to create temporary build directory","main_sha":"","verified_sha":"","authoritative_run_id":0,"unverified_commits":-1,"incident":null}\n'
  exit 2
fi
trap 'rm -rf "$tmp_dir"' EXIT

bin="$tmp_dir/main-ci"
if ! GOWORK=off go -C "$repo_root/scripts/main-ci" build -buildvcs=false -o "$bin" . >&2; then
  printf '{"state":"unknown","reason":"failed to build scripts/main-ci helper","main_sha":"","verified_sha":"","authoritative_run_id":0,"unverified_commits":-1,"incident":null}\n'
  exit 2
fi

cd "$repo_root"
rc=0
"$bin" health "$@" || rc=$?
exit "$rc"
