#!/usr/bin/env bash
# Link this repository's skills into each agent's personal skills root, and
# report drift.
#
# Usage: scripts/install-skills.sh [--check | --apply] [--adopt FILE]
#                                  [--expect-ref REF] [--source-override]
#
#   --check (default)  Write nothing. Report every problem below; exit 1 if any.
#   --apply            Create missing links, replace adopt-listed links, remove
#                      dangling links to former skills of this checkout, then
#                      check. Real folders and unlisted links are never touched.
#   --adopt FILE       Lines "NAME<TAB>TARGET": existing links with exactly this
#                      target (as readlink prints it) that --apply may replace.
#                      '#' starts a comment.
#   --expect-ref REF   Report a problem when HEAD is not REF.
#   --source-override  Allow a linked worktree as the source (test homes only).
#
# Managed names: each direct child of the repository root or of vendor/<source>/
# that holds SKILL.md, plus _shared. Each must be, in every root, a symlink whose
# target is exactly that folder's absolute path.
#
# Roots: ~/.agents/skills (Codex, Gemini CLI, and Antigravity through aliases)
# and ~/.claude/skills. ~/.codex/skills is not a root; a managed name there is
# reported because Codex would list it twice. Codex [[skills.config]] disables of
# managed skills are reported, never edited.
set -euo pipefail

mode=check
adopt=
expect_ref=
source_override=0
while [ $# -gt 0 ]; do
  case "$1" in
    --check) mode=check ;;
    --apply) mode=apply ;;
    --adopt) adopt=${2:?--adopt needs a file}; shift ;;
    --expect-ref) expect_ref=${2:?--expect-ref needs a ref}; shift ;;
    --source-override) source_override=1 ;;
    -h | --help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
    *) echo "install-skills: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
[ -z "$adopt" ] || [ -f "$adopt" ] || { echo "install-skills: adopt file $adopt not found" >&2; exit 2; }

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
roots="$HOME/.agents/skills
$HOME/.claude/skills"
codex_home=${CODEX_HOME:-$HOME/.codex}

problems=0
problem() { printf 'problem: %s\n' "$*"; problems=$((problems + 1)); }
note() { printf 'note: %s\n' "$*"; }

# --- source -------------------------------------------------------------------
git_dir=$(cd "$repo_root" && cd "$(git rev-parse --git-dir)" && pwd -P)
common_dir=$(cd "$repo_root" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
if [ "$git_dir" != "$common_dir" ] && [ "$source_override" -eq 0 ]; then
  echo "install-skills: $repo_root is a linked worktree; install from the durable checkout (or pass --source-override for a test home)" >&2
  exit 2
fi
head=$(git -C "$repo_root" rev-parse HEAD)
echo "source: $repo_root"
echo "HEAD: $head"

# --- managed names --------------------------------------------------------------
managed=$(mktemp)
trap 'rm -f "$managed"' EXIT
{
  printf '_shared\t%s\n' "$repo_root/_shared"
  for d in "$repo_root"/*/ "$repo_root"/vendor/*/*/; do
    [ -f "$d/SKILL.md" ] || continue
    d=${d%/}
    printf '%s\t%s\n' "$(basename "$d")" "$d"
  done
} | LC_ALL=C sort >"$managed"
dups=$(cut -f1 "$managed" | uniq -d)
if [ -n "$dups" ]; then
  echo "install-skills: more than one managed folder named: $(echo $dups)" >&2
  exit 2
fi
count=$(wc -l <"$managed" | tr -d ' ')

if [ -n "$expect_ref" ]; then
  want=$(git -C "$repo_root" rev-parse --verify -q "$expect_ref^{commit}" || true)
  [ "$want" = "$head" ] || problem "HEAD $head is not $expect_ref (${want:-unknown})"
fi
modified=$(cut -f2 "$managed" | sed "s|^$repo_root/||" | xargs git -C "$repo_root" status --porcelain -- 2>/dev/null || true)
[ -z "$modified" ] || note "local modifications under managed folders:
$modified"

# --- helpers --------------------------------------------------------------------
# Print the physical path of the nearest existing ancestor of PATH (or PATH).
physical() {
  local p=$1
  while [ ! -d "$p" ]; do p=$(dirname "$p"); done
  (cd "$p" && pwd -P)
}

# Succeed when PATH's physical location is inside a git work tree.
in_work_tree() {
  local phys
  phys=$(physical "$1")
  git -C "$phys" rev-parse --show-toplevel >/dev/null 2>&1
}

adoptable() { # NAME TARGET
  [ -n "$adopt" ] || return 1
  grep -qxF "$1	$2" < <(grep -v '^#' "$adopt")
}

# A former managed location of this checkout: <repo>/<x> or <repo>/vendor/<s>/<x>.
former_managed() {
  local t=$1
  while [ "${t%/}" != "$t" ]; do t=${t%/}; done
  case "$t" in
    "$repo_root"/vendor/*/*/*) return 1 ;;
    "$repo_root"/vendor/*/*) return 0 ;;
    "$repo_root"/*/*) return 1 ;;
    "$repo_root"/*) return 0 ;;
  esac
  return 1
}

# --- apply ----------------------------------------------------------------------
if [ "$mode" = apply ]; then
  while IFS= read -r root; do
    if in_work_tree "$root"; then
      echo "apply: skipped $root: it is inside a git work tree"
      continue
    fi
    mkdir -p "$root"
    while IFS=$'\t' read -r name target; do
      entry="$root/$name"
      if [ -L "$entry" ]; then
        current=$(readlink "$entry")
        [ "$current" != "$target" ] || continue
        if adoptable "$name" "$current"; then
          rm "$entry"
          ln -s "$target" "$entry"
          echo "apply: replaced $entry (was -> $current)"
        fi
      elif [ ! -e "$entry" ]; then
        ln -s "$target" "$entry"
        echo "apply: linked $entry"
      fi
    done <"$managed"
    for entry in "$root"/* "$root"/.[!.]*; do
      [ -L "$entry" ] && [ ! -e "$entry" ] || continue
      current=$(readlink "$entry")
      if former_managed "$current" && ! grep -q "^$(basename "$entry")	" "$managed"; then
        rm "$entry"
        echo "apply: removed dangling $entry (was -> $current)"
      fi
    done
  done <<<"$roots"
fi

# --- check ----------------------------------------------------------------------
while IFS= read -r root; do
  if in_work_tree "$root"; then
    problem "$root is inside a git work tree ($(physical "$root")); unfold it before installing"
    continue
  fi
  if [ ! -d "$root" ]; then
    problem "$root does not exist"
    continue
  fi
  while IFS=$'\t' read -r name target; do
    entry="$root/$name"
    if [ -L "$entry" ]; then
      current=$(readlink "$entry")
      [ "$current" = "$target" ] || problem "$entry -> $current (expected $target)"
    elif [ -e "$entry" ]; then
      problem "$entry is a real folder or file, not a link to $target"
    else
      problem "$entry is missing"
    fi
  done <"$managed"
  for entry in "$root"/* "$root"/.[!.]*; do
    [ -L "$entry" ] && [ ! -e "$entry" ] || continue
    current=$(readlink "$entry")
    if former_managed "$current" && ! grep -q "^$(basename "$entry")	" "$managed"; then
      problem "$entry -> $current is a dangling link to a former skill"
    fi
  done
done <<<"$roots"

while IFS=$'\t' read -r name target; do
  if [ -e "$codex_home/skills/$name" ] || [ -L "$codex_home/skills/$name" ]; then
    problem "$codex_home/skills/$name also exists; Codex would list $name twice"
  fi
done <"$managed"

# Codex disables: the last [[skills.config]] entry for a path or name wins.
config="$codex_home/config.toml"
if [ -f "$config" ]; then
  disables=$(awk '
    function flush() {
      if (inblock && key != "") { val[key] = enabled; if (!(key in order)) { order[key] = ++n; keys[n] = key } }
      inblock = 0; key = ""; enabled = "true"
    }
    /^[[:space:]]*\[\[skills\.config\]\][[:space:]]*$/ { flush(); inblock = 1; next }
    /^[[:space:]]*\[/ { flush(); next }
    inblock && /^[[:space:]]*(path|name)[[:space:]]*=/ {
      line = $0; sub(/^[^=]*=[[:space:]]*/, "", line); gsub(/^"|"[[:space:]]*$/, "", line)
      kind = ($0 ~ /^[[:space:]]*path/) ? "path" : "name"
      key = kind "\t" line
    }
    inblock && /^[[:space:]]*enabled[[:space:]]*=/ { enabled = ($0 ~ /false/) ? "false" : "true" }
    END { flush(); for (i = 1; i <= n; i++) if (val[keys[i]] == "false") print keys[i] }
  ' "$config")
  while IFS=$'\t' read -r kind value; do
    [ -n "$kind" ] || continue
    if [ "$kind" = name ]; then
      grep -q "^$value	" "$managed" && problem "Codex disables skill name $value in $config"
      continue
    fi
    dir=$(dirname "$value")
    name=$(basename "$dir")
    target=$(awk -F '\t' -v n="$name" '$1 == n { print $2 }' "$managed")
    [ -n "$target" ] || continue
    phys=$dir
    [ -d "$dir" ] && phys=$(cd "$dir" && pwd -P)
    in_root=0
    while IFS= read -r root; do [ "$dir" != "$root/$name" ] || in_root=1; done <<<"$roots"
    if [ "$phys" = "$target" ] || [ "$in_root" -eq 1 ]; then
      problem "Codex disables $value in $config"
    fi
  done <<<"$disables"
fi

if [ "$problems" -gt 0 ]; then
  echo "install-skills: $problems problem(s), $count managed names"
  exit 1
fi
echo "install-skills: ok ($count managed names in $(wc -l <<<"$roots" | tr -d ' ') roots)"
