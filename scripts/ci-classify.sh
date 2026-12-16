#!/usr/bin/env bash
# Answers exactly one question about the change and always exits 0.
#   Default mode (for `task ci`): is this change docs-only?
#     Prints `docs_only=true` or `docs_only=false`. Fails closed: any doubt
#     (no base, empty diff, non-doc file) => false, so the full gate runs.
#   CI_MATCH_GLOBS mode (for path-gated `task ci-<lane>` targets): does any changed
#     file match these globs? Prints `matches=true` or `matches=false`. Fails closed:
#     any doubt (no base, empty diff) => true, so the lane runs.
#
#   --affected 'name=globs' ...: select every matching group in one diff.
#     Prints affected=group,group or affected=all on uncertainty or uncovered paths.
#     Names are lowercase identifiers. Globs have the same syntax as CI_MATCH_GLOBS.
#
# Env:
#   CI_BASE_SHA        required on merge_group, otherwise defaults to merge-base with the default branch
#   CI_HEAD_SHA        head commit (default: HEAD)
#   CI_DEFAULT_BRANCH  default branch name (default: GITHUB_BASE_REF, else the origin/HEAD
#                      target, else main)
#   CI_REMOTE          remote name (default: origin)
#   CI_DOCS_GLOBS      space-separated shell globs treated as documentation (empty => false)
#                      (default: '*.md docs/* DEV-JOURNAL.md LICENSE LICENSE.*')
#   CI_MATCH_GLOBS     when set (even empty), switch to match mode: space-separated shell
#                      globs a lane cares about (for example 'codec/* internal/codec/*');
#                      empty => matches=true (fail closed)
set -euo pipefail
set -f # never pathname-expand the globs

remote="${CI_REMOTE:-origin}"
head="${CI_HEAD_SHA:-HEAD}"
docs_globs="${CI_DOCS_GLOBS-*.md docs/* DEV-JOURNAL.md LICENSE LICENSE.*}"
match_globs="${CI_MATCH_GLOBS:-}"

# Mode is selected by the presence of CI_MATCH_GLOBS, not its content: a set-but-empty value
# (for example an undefined Taskfile variable) is match mode with no globs and fails closed to true.
key=docs_only
test -z "${CI_MATCH_GLOBS+x}" || key=matches
if test "${1:-}" = --affected; then
  key=affected
  shift
fi

emit() {
  printf '%s=%s\n' "$key" "$1"
  if test -n "${GITHUB_OUTPUT:-}"; then
    printf '%s=%s\n' "$key" "$1" >> "$GITHUB_OUTPUT"
  fi
  exit 0
}

fail_closed() {
  case "$key" in
    matches) emit true ;;
    affected) emit all ;;
    *) emit false ;;
  esac
}

default_branch="${CI_DEFAULT_BRANCH:-${GITHUB_BASE_REF:-}}"
if test -z "$default_branch"; then
  ref="$(git symbolic-ref -q "refs/remotes/$remote/HEAD" 2>/dev/null || true)"
  case "$ref" in refs/remotes/"$remote"/*) default_branch=${ref#"refs/remotes/$remote/"} ;; esac
  default_branch="${default_branch:-main}"
fi

base="${CI_BASE_SHA:-}"
if test -z "$base"; then
  if test "${GITHUB_EVENT_NAME:-}" = merge_group; then
    printf 'ci-classify: missing merge group base; failing closed\n' >&2
    fail_closed
  fi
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

if test -z "$base" || ! git rev-parse --verify -q "$base^{commit}" >/dev/null || ! git rev-parse --verify -q "$head^{commit}" >/dev/null; then
  printf 'ci-classify: cannot determine a trustworthy base; failing closed\n' >&2
  fail_closed
fi

# Pathnames are read NUL-delimited with quoting disabled so non-ASCII and newline-bearing
# names are compared as-is (git would otherwise quote them, breaking the glob match).
if ! changed_list="$(mktemp 2>/dev/null)" || test -z "$changed_list"; then
  printf 'ci-classify: cannot create a temporary file; failing closed\n' >&2
  fail_closed
fi
trap 'rm -f "$changed_list"' EXIT
if ! git -c core.quotePath=false diff --name-only --no-relative --no-renames --ignore-submodules=none -z "$base" "$head" > "$changed_list"; then
  printf 'ci-classify: git diff failed; failing closed\n' >&2
  fail_closed
fi
if ! test -s "$changed_list"; then
  printf 'ci-classify: empty diff; failing closed\n' >&2
  fail_closed
fi

if test "$key" = affected; then
  for group in "$@"; do
    [[ $group =~ ^[a-z][a-z0-9_]*= && ${group%%=*} != all && ${group#*=} == *[![:space:]]* ]] || fail_closed
  done
  selected=''
  while IFS= read -r -d '' path; do
    matched=false
    for group in "$@"; do
      name=${group%%=*}
      for glob in ${group#*=}; do
        # shellcheck disable=SC2254
        case "$path" in
          $glob)
            matched=true
            if [[ ,$selected, != *,"$name",* ]]; then selected="${selected:+$selected,}$name"; fi
            break ;;
        esac
      done
    done
    if ! "$matched"; then fail_closed; fi
  done < "$changed_list"
  test -n "$selected" || fail_closed
  emit "$selected"
fi

if test "$key" = matches; then
  if [[ -z "${match_globs//[[:space:]]/}" ]]; then
    printf 'ci-classify: CI_MATCH_GLOBS is empty; failing closed (lane runs)\n' >&2
    emit true
  fi
  while IFS= read -r -d '' path; do
    test -n "$path" || continue
    for glob in $match_globs; do
      # shellcheck disable=SC2254
      case "$path" in
        $glob) printf 'ci-classify: %s matches %s\n' "$path" "$glob" >&2; emit true ;;
      esac
    done
  done < "$changed_list"
  emit false
fi

while IFS= read -r -d '' path; do
  test -n "$path" || continue
  matched=false
  for glob in $docs_globs; do
    # shellcheck disable=SC2254
    case "$path" in
      $glob) matched=true; break ;;
    esac
  done
  if test "$matched" = false; then
    printf 'ci-classify: %s is outside the allowlist\n' "$path" >&2
    emit false
  fi
done < "$changed_list"

emit true
