#!/usr/bin/env bash
# Only literal labels in the workflow can select a machine. Both sides recompute
# applicability on the checked-out integration commit, including on merge_group.
set -euo pipefail
[[ ${GITHUB_RUN_ID:-} =~ ^[0-9]+$ && ${GITHUB_RUN_ATTEMPT:-} =~ ^[0-9]+$ ]] || exit 1
[[ ${CI_HEAD_SHA:-} =~ ^[0-9a-f]{40}$ && ${CI_BASE_SHA:-} =~ ^[0-9a-f]{40}$ ]] || exit 1
[[ $(git rev-parse HEAD) == "$CI_HEAD_SHA" && "$CI_HEAD_SHA" == "$GITHUB_SHA" ]] || exit 1
git merge-base --is-ancestor "$CI_BASE_SHA" "$CI_HEAD_SHA"
# Keep the classifier's optional GitHub output out of the route record.
covered="$(GITHUB_OUTPUT='' bash scripts/ci-classify.sh --only "${CI_INDEPENDENT:-}")"
wiring="$(GITHUB_OUTPUT='' CI_MATCH_GLOBS='.github/* Taskfile* scripts/ci-*' bash scripts/ci-classify.sh)"
route=native
if [[ $covered == only=true && $wiring == matches=false ]]; then route=light; fi
receipt="$route-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT-$CI_HEAD_SHA-$CI_BASE_SHA"
case ${1:-} in
  plan) printf 'route=%s\n' "$receipt" >> "$GITHUB_OUTPUT" ;;
  execute)
    [[ ${2:-} =~ ^ci-[a-z0-9-]+$ ]] || exit 1
    if [[ $receipt != "${CI_DECISION:-}" ]]; then
      echo 'Missing, stale or inconsistent routing decision. Rerun the complete workflow.' >&2
      exit 1
    fi
    if [[ $route == native ]]; then exec task "$2"; fi
    printf '%s independent of this diff, verified %s\n' "$2" "$receipt"
    ;;
  *) exit 2 ;;
esac
