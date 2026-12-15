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
docs='docs/* LICENSE LICENSE.*'
portable='README.md */SKILL.md */agents/openai.yaml'
instructions="$portable _shared/REVIEW-LOOP.md orchestrate-architecture-program/WORKERS.md orchestrate-architecture-program/FOLLOW-UPS.md"
skill='standardize-github-ci/* docs/superpowers/specs/2026-08-18-simplify-ci-standard-design.md'
queue='_shared/scripts/mq _shared/scripts/test-mq.sh _shared/scripts/testdata/mq/*'
vendor='vendor/* scripts/check-vendor.sh scripts/test-check-vendor.sh scripts/vendor-refresh.sh'
install='scripts/install-skills.sh scripts/test-install-skills.sh'

only() { [[ $(scripts/ci-classify.sh --only "$1") == only=true ]]; }
matches() { [[ $(CI_MATCH_GLOBS="$1" scripts/ci-classify.sh) != matches=false ]]; }

full=true
case "$1" in
  check) ;;
  ci|ci-macos)
    if only "$docs $instructions $skill $queue $vendor $install"; then
      full=false
      if [[ $1 == ci-macos ]] && only "$docs $portable" &&
         ! matches "$vendor $skill _shared/* scripts/* */scripts/*"; then
        echo 'macOS lane not applicable'
        exit 0
      fi
      if [[ $1 == ci ]] && only "$docs" && ! matches "$skill"; then
        exec task docs-check
      fi
    fi ;;
  *) exit 2 ;;
esac

task docs-check
printf 'CI interpreter: %s, Bash %s\n' "$BASH" "$BASH_VERSION"
root="${RUNNER_TEMP:-${XDG_CACHE_HOME:-$HOME/.cache}}/skills-ci-tools"
"$BASH" scripts/ci-tools.sh install "$root"
prefix="$("$BASH" scripts/ci-tools.sh path "$root")"
export PATH="$prefix:$PATH"

run_suite() {
  echo "Checking $1"
  "$BASH" "$@"
}
if $full || matches "$vendor"; then
  run_suite scripts/check-vendor.sh
  run_suite scripts/test-check-vendor.sh
fi
if $full || matches "$instructions $vendor $install $queue"; then
  run_suite scripts/test-install-skills.sh
fi
if $full; then run_suite scripts/test-ci-tools.sh; fi
if $full || matches "$queue"; then run_suite _shared/scripts/test-mq.sh; fi

# The skill's instruction assertions scan all shipped files. Keep the
# outer range out of both fixture histories.
run_fixture() (
  unset GITHUB_BASE_REF CI_BASE_SHA CI_HEAD_SHA CI_DEFAULT_BRANCH CI_REMOTE
  run_suite "standardize-github-ci/scripts/$1"
)
run_fixture test-skill.sh
if $full || matches "$skill"; then run_fixture test-validation.sh; fi
run_suite standardize-github-ci/scripts/audit-ci.sh .
