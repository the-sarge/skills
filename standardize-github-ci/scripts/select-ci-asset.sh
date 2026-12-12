#!/usr/bin/env bash
# Chooses the required-workflow asset for one repository's working tree: prints
# ci.merge-queue.yml when the repository has adopted the merge-queue variant or is
# adopting it, else ci.yml. The skill's apply and re-standardize steps and audit-ci.sh
# use it, so the choice is made in one place.
#
# Usage: select-ci-asset.sh <repository-path>
# Exit:  0 printed; 2 usage error, or a workflow whose triggers cannot be read.
#
# The variant signal, as mq mode reads it (R23 of the merge-queue plan):
#   - .github/merge-queue.json (active policy) or .github/merge-queue.pending.json
#     (pending policy) exists; or
#   - a *.yml or *.yaml file in .github/workflows has a merge_group trigger. A file
#     holding the literal text merge_group is a signal. Otherwise only a YAML escape,
#     which needs a backslash, could spell the trigger, so a file with a backslash is
#     parsed with mikefarah yq v4 and its parsed `on` checked; without that yq, or when
#     yq cannot parse it, the trigger is unknown and the script exits 2.
set -euo pipefail

fail() {
  printf 'select-ci-asset: %s\n' "$*" >&2
  exit 2
}

[ $# -eq 1 ] || fail 'usage: select-ci-asset.sh <repository-path>'
root=$1
[ -d "$root" ] || fail "not a directory: $root"

if [ -f "$root/.github/merge-queue.json" ] || [ -f "$root/.github/merge-queue.pending.json" ]; then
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

for f in "$root"/.github/workflows/*.yml "$root"/.github/workflows/*.yaml; do
  [ -f "$f" ] || continue
  if grep -q merge_group "$f"; then
    printf 'ci.merge-queue.yml\n'
    exit 0
  fi
  grep -qF -e "\\" "$f" || continue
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
