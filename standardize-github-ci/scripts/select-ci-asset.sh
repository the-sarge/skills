#!/usr/bin/env bash
# Chooses the required-workflow asset for one repository's working tree: prints
# ci.merge-queue.yml when the repository already carries a merge-queue variant signal
# (it has adopted the variant, or is adopting it: the pending policy is committed),
# else ci.yml. Adopting the variant is the owner's decision, recorded in the plan; this
# script only reads the signal. The skill's apply step, the re-standardize procedure
# (references/migration.md §9) and audit-ci.sh use it, so the choice is made in one place.
#
# Usage: select-ci-asset.sh <path>   (any path inside the repository's working tree)
# Exit:  0 printed; 2 usage error, a path outside a git repository, or a workflow whose
#        triggers cannot be read (scripts/checkout-entry.sh holds the entry-type rule):
#        .github or .github/workflows not absent and not a real readable, searchable
#        directory (a symlink included); a policy file not absent and not a regular
#        readable file (a symlink included); a *.yml or *.yaml entry in .github/workflows
#        whose name starts with a dot (`.yml` and `.yaml` included, refused as `mq mode`
#        refuses them) or that is not a regular readable file (a symlink, dangling or
#        not, a directory, a permission-denied file); or a workflow with a backslash that
#        mikefarah yq v4 is unavailable to read or cannot parse.
#
# Inventory first: every entry of .github/workflows is listed (find, dot names included)
# and every *.yml and *.yaml entry checked before any decision, so neither a policy file
# nor an earlier trigger ends discovery with a later entry unchecked.
#
# The variant signal:
#   - .github/merge-queue.json (active policy) or .github/merge-queue.pending.json
#     (pending policy) exists; or
#   - a *.yml or *.yaml file in .github/workflows mentions merge_group. This script
#     treats the literal text as the signal wherever it appears, comments included
#     (`mq mode` in _shared/scripts/mq uses the same text as a prefilter, then parses).
#     Without the text only a YAML escape, which needs a backslash, could spell the
#     trigger, so a file with a backslash is parsed with mikefarah yq v4 and its parsed
#     `on` checked.
set -euo pipefail

fail() {
  printf 'select-ci-asset: %s\n' "$*" >&2
  exit 2
}

[ $# -eq 1 ] || fail 'usage: select-ci-asset.sh <path>'
[ -d "$1" ] || fail "not a directory: $1"
root=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || fail "not inside a git repository: $1"
wf_dir="$root/.github/workflows"

case "${BASH_SOURCE[0]}" in */*) script_dir="${BASH_SOURCE[0]%/*}" ;; *) script_dir=. ;; esac
# The entry-type rule every checkout input follows (checkout_entry, checkout_require).
checkout_kind='' checkout_reason=''
# shellcheck source=SCRIPTDIR/checkout-entry.sh disable=SC1091
. "$script_dir/checkout-entry.sh" || fail "cannot load $script_dir/checkout-entry.sh"
# require <relative-path> <kind>...: the entry is one of the kinds, else exit 2 naming it.
require() {
  checkout_require "$root" "$@" || fail "$checkout_reason"
}

# .github and .github/workflows: absent, or real readable, searchable directories (a
# symlink on either is refused: GitHub does not read workflows through a linked directory).
require .github absent dir
require .github/workflows absent dir
wf_kind=$checkout_kind
require .github/merge-queue.json absent file
active_kind=$checkout_kind
require .github/merge-queue.pending.json absent file
pending_kind=$checkout_kind

# has <fixed-text> <file>: 0 found, 1 not found. A read error is exit 2, so "no signal"
# comes only from a successful read.
has() {
  local rc=0
  grep -qF -e "$1" "$2" 2>/dev/null || rc=$?
  case $rc in
    0 | 1) return "$rc" ;;
    *) fail "cannot read $2" ;;
  esac
}

if [ "$wf_kind" = dir ]; then
  inventory=$(mktemp "${TMPDIR:-/tmp}/select-ci-asset.XXXXXX") || fail 'cannot create a temporary file'
  trap 'rm -f "$inventory"' EXIT
  find "$wf_dir" -mindepth 1 -maxdepth 1 -print0 >"$inventory" 2>/dev/null || fail "cannot list $wf_dir"
  while IFS= read -r -d '' f; do
    name=${f##*/}
    case $name in
      *.yml | *.yaml) ;;
      *) continue ;;
    esac
    case $name in
      .*) fail "$f is a dot-prefixed workflow, which mq mode refuses; rename or remove it" ;;
    esac
    require ".github/workflows/$name" file
    has merge_group "$f" >/dev/null || true
  done <"$inventory"
fi

if [ "$active_kind" = file ] || [ "$pending_kind" = file ]; then
  printf 'ci.merge-queue.yml\n'
  exit 0
fi

yq_ok=''
have_yq() {
  if [ -z "$yq_ok" ]; then
    case $(yq --version 2>/dev/null || true) in
      *mikefarah*' version v4.'*) yq_ok=yes ;;
      *) yq_ok=no ;;
    esac
  fi
  [ "$yq_ok" = yes ]
}

# The decision, over the checked inventory in the same order as always.
for f in "$root"/.github/workflows/*.yml "$root"/.github/workflows/*.yaml; do
  [ -e "$f" ] || [ -L "$f" ] || continue
  if has merge_group "$f"; then
    printf 'ci.merge-queue.yml\n'
    exit 0
  fi
  has "\\" "$f" || continue
  have_yq || fail "$f has a backslash: reading its triggers needs mikefarah yq v4"
  json=$(yq -o=json 'explode(.)' "$f" 2>/dev/null) || fail "cannot parse $f"
  # One document whose `on` names merge_group as a string, a list item or a key.
  signal=$(jq -s 'if length != 1 then error("several documents") else .[0] end
    | if type == "object" then
        .on | if type == "string" then . == "merge_group"
              elif type == "array" then any(.[]; . == "merge_group")
              elif type == "object" then has("merge_group")
              else false end
      else false end' <<<"$json" 2>/dev/null) || fail "cannot parse $f"
  if [ "$signal" = true ]; then
    printf 'ci.merge-queue.yml\n'
    exit 0
  fi
done
printf 'ci.yml\n'
