#!/usr/bin/env bash
# Prints the base commit of the change, chosen exactly as scripts/ci-classify.sh
# chooses it: CI_BASE_SHA, else the merge base of CI_HEAD_SHA (default HEAD) with
# the default branch on CI_REMOTE (default origin), else with the local branch.
# Exits 1 when no trustworthy base exists, so a check that needs one fails closed.
# Keep the selection in step with scripts/ci-classify.sh, which is copied verbatim
# from the standardize-github-ci assets and cannot be edited here.
set -euo pipefail

remote="${CI_REMOTE:-origin}"
head="${CI_HEAD_SHA:-HEAD}"

default_branch="${CI_DEFAULT_BRANCH:-${GITHUB_BASE_REF:-}}"
if test -z "$default_branch"; then
  ref="$(git symbolic-ref -q "refs/remotes/$remote/HEAD" 2>/dev/null || true)"
  case "$ref" in refs/remotes/"$remote"/*) default_branch=${ref#"refs/remotes/$remote/"} ;; esac
  default_branch="${default_branch:-main}"
fi

base="${CI_BASE_SHA:-}"
if test -z "$base"; then
  for ref in "refs/remotes/$remote/$default_branch" "refs/heads/$default_branch"; do
    if tip="$(git show-ref --verify --hash "$ref" 2>/dev/null)"; then
      # Criss-cross merges can have multiple equally good bases.
      if ! base="$(git merge-base --all "$tip" "$head" 2>/dev/null)" || [[ $base == *$'\n'* ]]; then
        base=''
      fi
      break
    fi
  done
fi

if test -z "$base" || ! git rev-parse --verify -q "$base^{commit}" >/dev/null; then
  printf 'ci-base: cannot determine a trustworthy base. Set CI_BASE_SHA to the intended commit.\n' >&2
  exit 1
fi
git rev-parse "$base^{commit}"
