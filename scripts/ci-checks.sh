#!/usr/bin/env bash
# These are the inputs of this repository's checks. Shared CI wiring and
# unclassified changes take the same path as an explicit task check.
set -euo pipefail
unset CI_DOCS_GLOBS CI_MATCH_GLOBS GITHUB_OUTPUT
# Resolve once so every query and the whitespace check use the same range.
CI_HEAD_SHA="$(git rev-parse --verify "${CI_HEAD_SHA:-HEAD}^{commit}")"
export CI_HEAD_SHA
CI_BASE_SHA="$("$BASH" scripts/ci-base.sh)"
export CI_BASE_SHA
selected=all
case "$1" in
  check) ;;
  ci|ci-macos)
    result="$(scripts/ci-classify.sh --affected \
      'docs=docs/* LICENSE LICENSE.md LICENSE.txt' \
      'portable=README.md */SKILL.md */agents/openai.yaml' \
      'instructions=_shared/REVIEW-LOOP.md _shared/MERGE-PATH.md orchestrate-architecture-program/WORKERS.md orchestrate-architecture-program/FOLLOW-UPS.md' \
      'preflight=preflight-code-review/SKILL.md _shared/REVIEW-LOOP.md' \
      'skill=standardize-github-ci/* docs/superpowers/specs/2026-08-18-simplify-ci-standard-design.md' \
      'queue=_shared/scripts/mq _shared/scripts/test-mq.sh _shared/scripts/testdata/mq/*' \
      'vendor=vendor/* scripts/check-vendor.sh scripts/test-check-vendor.sh scripts/vendor-refresh.sh' \
      'install=scripts/install-skills.sh scripts/test-install-skills.sh')"
    case "$result" in affected=?*) selected=${result#affected=} ;; esac
    case "$1:$selected" in
      ci-macos:docs|ci-macos:portable|ci-macos:docs,portable|ci-macos:portable,docs)
        echo 'macOS lane not applicable'
        exit 0 ;;
    esac ;;
  *) exit 2 ;;
esac

includes() {
  [[ $selected == all ]] && return 0
  local group
  for group in "$@"; do
    [[ ,$selected, == *,"$group",* ]] && return 0
  done
  return 1
}

timed() {
  local start=$SECONDS rc=0
  "$@" || rc=$?
  printf 'CI elapsed %ss (exit %s) %s\n' "$((SECONDS-start))" "$rc" "$*"
  return "$rc"
}

echo "Selected groups: $selected"
timed task docs-check
if [[ $selected == docs ]]; then exit 0; fi
printf 'CI interpreter: %s, Bash %s\n' "$BASH" "$BASH_VERSION"
root="${RUNNER_TEMP:-${XDG_CACHE_HOME:-$HOME/.cache}}/skills-ci-tools"
timed "$BASH" scripts/ci-tools.sh install "$root"
prefix="$("$BASH" scripts/ci-tools.sh path "$root")"
export PATH="$prefix:$PATH"

run_suite() {
  echo "Checking $1"
  timed "$BASH" "$@"
}
if includes vendor; then
  run_suite scripts/check-vendor.sh
  run_suite scripts/test-check-vendor.sh
fi
if includes portable instructions vendor install queue; then
  run_suite scripts/test-install-skills.sh
fi
if [[ $selected == all ]]; then run_suite scripts/test-ci-tools.sh; fi
if includes preflight; then run_suite scripts/test-preflight.sh; fi
if includes queue; then run_suite _shared/scripts/test-mq.sh; fi

# The skill's instruction assertions scan all shipped files. Keep the
# outer range out of both fixture histories.
run_fixture() (
  unset GITHUB_BASE_REF CI_BASE_SHA CI_HEAD_SHA CI_DEFAULT_BRANCH CI_REMOTE
  run_suite "standardize-github-ci/scripts/$1"
)
run_fixture test-skill.sh
if includes skill; then run_fixture test-validation.sh; fi
run_suite standardize-github-ci/scripts/audit-ci.sh .
