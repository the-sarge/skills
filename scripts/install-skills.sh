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


# Inherited Git settings must not steer discovery, status, or the work-tree probe.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM GIT_NAMESPACE

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
case "$repo_root" in *$'\t'* | *$'\n'*) echo "install-skills: the source path contains a tab or newline" >&2; exit 2 ;; esac
roots="$HOME/.agents/skills
$HOME/.claude/skills"
codex_home=${CODEX_HOME:-$HOME/.codex}

problems=0
problem() { printf 'problem: %s\n' "$*"; problems=$((problems + 1)); }
note() { printf 'note: %s\n' "$*"; }
git_ro() { git --no-optional-locks -C "$repo_root" "$@"; }

# --- source -------------------------------------------------------------------
git_dir=$(cd "$repo_root" && cd "$(git rev-parse --git-dir)" && pwd -P)
common_dir=$(cd "$repo_root" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
if [ "$git_dir" != "$common_dir" ] && [ "$source_override" -eq 0 ]; then
  echo "install-skills: $repo_root is a linked worktree; install from the durable checkout (or pass --source-override for a test home)" >&2
  exit 2
fi
head=$(git_ro rev-parse HEAD)
echo "source: $repo_root"
echo "HEAD: $head"

# --- managed names --------------------------------------------------------------
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
managed="$work/managed"
names="$work/names"
{
  printf '_shared\t%s\n' "$repo_root/_shared"
  for d in "$repo_root"/*/ "$repo_root"/vendor/*/*/; do
    d=${d%/}
    case "$d" in
      "$repo_root/_releases" | "$repo_root/docs" | "$repo_root/scripts" | "$repo_root/vendor") continue ;;
      "$repo_root"/vendor/*/NOTICES | "$repo_root"/vendor/*/patches) continue ;;
    esac
    [ -f "$d/SKILL.md" ] || continue
    printf '%s\t%s\n' "$(basename "$d")" "$d"
  done
} | LC_ALL=C sort >"$managed"
cut -f1 "$managed" >"$names"
dups=$(uniq -d "$names")
if [ -n "$dups" ]; then
  echo "install-skills: more than one managed folder named: $(echo $dups)" >&2
  exit 2
fi
count=$(wc -l <"$managed" | tr -d ' ')

if [ -n "$expect_ref" ]; then
  want=$(git_ro rev-parse --verify -q "$expect_ref^{commit}" || true)
  [ "$want" = "$head" ] || problem "HEAD $head is not $expect_ref (${want:-unknown})"
fi
modified=$(cut -f2 "$managed" | sed "s|^$repo_root/||" | xargs git --no-optional-locks -C "$repo_root" status --porcelain -- 2>/dev/null || true)
[ -z "$modified" ] || note "local modifications under managed folders:
$modified"

# --- helpers --------------------------------------------------------------------
is_managed() { grep -qxF -- "$1" "$names"; }

# Set link_target to ENTRY's symlink target, byte for byte.
read_link() {
  local t
  t=$(readlink -n "$1" && printf x) || { link_target=; return 1; }
  link_target=${t%x}
}

# Print where PATH physically is, or would be once created. Fails when a
# component is a dangling link or cannot be entered.
dest_phys() {
  local p=$1 rest='' phys
  while [ ! -d "$p" ]; do
    [ ! -L "$p" ] || return 1
    rest="/$(basename "$p")$rest"
    p=$(dirname "$p")
  done
  phys=$(cd "$p" 2>/dev/null && pwd -P) || return 1
  printf '%s%s\n' "${phys%/}" "$rest"
}

# Print the work tree containing physical PATH, found by walking up for .git.
work_tree_of() {
  local p=$1
  while :; do
    if [ -e "$p/.git" ]; then printf '%s\n' "$p"; return 0; fi
    [ "$p" != / ] && [ -n "$p" ] || return 1
    p=$(dirname "$p")
  done
}

codex_phys=$(dest_phys "$codex_home/skills" || true)

# Set root_bad to the reason writes into ROOT are unsafe, or empty.
check_root() {
  local root=$1 phys wt
  root_bad=
  if ! phys=$(dest_phys "$root"); then root_bad="its physical location cannot be determined"; return; fi
  if wt=$(work_tree_of "$phys"); then root_bad="it is inside the git work tree $wt ($phys); unfold it before installing"; return; fi
  if [ -n "$codex_phys" ]; then
    case "$phys/" in "$codex_phys"/*) root_bad="it resolves into the Codex skills folder ($phys)"; return ;; esac
    case "$codex_phys/" in "$phys"/*) root_bad="it contains the Codex skills folder ($codex_phys)"; return ;; esac
  fi
}

adoptable() { # NAME TARGET
  [ -n "$adopt" ] || return 1
  N=$1 T=$2 awk 'BEGIN { want = ENVIRON["N"] "\t" ENVIRON["T"] } !/^#/ && $0 == want { found = 1 } END { exit !found }' "$adopt"
}

# Succeed when ENTRY is a dangling link to a folder of this checkout that once
# held a skill of the same name (shown by Git history) and holds none now.
retired_link() {
  local entry=$1 name t rel
  [ -L "$entry" ] && [ ! -e "$entry" ] || return 1
  name=$(basename "$entry")
  ! is_managed "$name" || return 1
  read_link "$entry" || return 1
  t=$link_target
  while [ "${t%/}" != "$t" ]; do t=${t%/}; done
  case "$t" in
    "$repo_root/$name") rel=$name ;;
    "$repo_root"/vendor/*/"$name")
      rel=${t#"$repo_root"/}
      case "$rel" in vendor/*/*/*) return 1 ;; esac
      ;;
    *) return 1 ;;
  esac
  [ -n "$(git_ro log -1 --format=%H -- "$rel/SKILL.md" 2>/dev/null)" ]
}

# --- apply ----------------------------------------------------------------------
if [ "$mode" = apply ]; then
  while IFS= read -r root; do
    check_root "$root"
    if [ -n "$root_bad" ]; then
      echo "apply: skipped $root: $root_bad"
      continue
    fi
    mkdir -p "$root"
    while IFS=$'\t' read -r name target; do
      entry="$root/$name"
      if [ -L "$entry" ]; then
        read_link "$entry" || continue
        [ "$link_target" != "$target" ] || continue
        if adoptable "$name" "$link_target"; then
          rm "$entry"
          ln -s "$target" "$entry"
          echo "apply: replaced $entry (was -> $link_target)"
        fi
      elif [ ! -e "$entry" ]; then
        ln -s "$target" "$entry"
        echo "apply: linked $entry"
      fi
    done <"$managed"
    for entry in "$root"/* "$root"/.[!.]*; do
      if retired_link "$entry"; then
        rm "$entry"
        echo "apply: removed dangling $entry (was -> $link_target)"
      fi
    done
  done <<<"$roots"
fi

# --- check ----------------------------------------------------------------------
while IFS= read -r root; do
  check_root "$root"
  [ -z "$root_bad" ] || problem "$root: $root_bad"
  if [ ! -d "$root" ]; then
    problem "$root does not exist"
    continue
  fi
  while IFS=$'\t' read -r name target; do
    entry="$root/$name"
    if [ -L "$entry" ]; then
      if ! read_link "$entry"; then
        problem "$entry cannot be read"
      elif [ "$link_target" != "$target" ]; then
        problem "$entry -> $link_target (expected $target)"
      fi
    elif [ -e "$entry" ]; then
      problem "$entry is a real folder or file, not a link to $target"
    else
      problem "$entry is missing"
    fi
  done <"$managed"
  for entry in "$root"/* "$root"/.[!.]*; do
    if retired_link "$entry"; then
      problem "$entry -> $link_target is a dangling link to a retired skill"
    fi
  done
done <<<"$roots"

while IFS=$'\t' read -r name target; do
  if [ -e "$codex_home/skills/$name" ] || [ -L "$codex_home/skills/$name" ]; then
    problem "$codex_home/skills/$name also exists; Codex would list $name twice"
  fi
done <"$managed"

# Codex disables. Supported subset of TOML: [[skills.config]] tables whose path
# and name are single-line basic strings without escapes or literal strings, and
# whose enabled is true or false; comments anywhere. Anything else that could
# configure skills is reported for inspection by hand. The last entry for a path
# or name wins.
config="$codex_home/config.toml"
if [ -f "$config" ]; then
  results=$(awk '
    function strip(s,   i, c, q, out) {
      q = ""; out = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q == "") { if (c == "#") break; if (c == "\"" || c == "\047") q = c }
        else if (c == q) q = ""
        out = out c
      }
      sub(/^[ \t]+/, "", out); sub(/[ \t]+$/, "", out)
      return out
    }
    function strval(v) {
      if (v ~ /^"[^"\\]*"$/ || v ~ /^\047[^\047]*\047$/) return substr(v, 2, length(v) - 2)
      bad = 1
      return ""
    }
    function record(k) { val[k] = enabled; if (!(k in seen)) { seen[k] = 1; keys[++n] = k } }
    function flush() {
      if (inblock) { if (path != "") record("path\t" path); if (name != "") record("name\t" name) }
      inblock = 0; path = ""; name = ""; enabled = "true"
    }
    function unsupported() { print "unsupported\t" NR }
    BEGIN { enabled = "true" }
    {
      line = strip($0)
      if (line == "") next
      if (line ~ /^\[\[[ \t]*skills[ \t]*\.[ \t]*config[ \t]*\]\]$/) { flush(); inblock = 1; table = ""; next }
      if (line ~ /^\[/) {
        flush()
        table = line; gsub(/[ \t]/, "", table)
        if (table ~ /skills/ && table != "[skills]") unsupported()
        next
      }
      if (inblock) {
        if (line ~ /"""|\047\047\047/) { unsupported(); next }
        if (line ~ /^(path|name|enabled)[ \t]*=/) {
          k = line; sub(/[ \t]*=.*/, "", k)
          v = line; sub(/^[^=]*=[ \t]*/, "", v)
          bad = 0
          if (k == "enabled") { if (v == "true" || v == "false") enabled = v; else bad = 1 }
          else if (k == "path") path = strval(v)
          else name = strval(v)
          if (bad) unsupported()
        }
        next
      }
      if (table == "[skills]" && line ~ /^config[ \t]*=/) unsupported()
      if (table == "" && line ~ /^skills[ \t]*(\.|=)/) unsupported()
    }
    END { flush(); for (i = 1; i <= n; i++) if (val[keys[i]] == "false") print keys[i] }
  ' "$config")
  while IFS=$'\t' read -r kind value; do
    case "$kind" in
      unsupported)
        problem "$config line $value configures skills in a form this check does not read; inspect it by hand"
        ;;
      name)
        ! is_managed "$value" || problem "Codex disables skill name $value in $config"
        ;;
      path)
        dir=$(dirname "$value")
        name=$(basename "$dir")
        target=$(N=$name awk -F '\t' '$1 == ENVIRON["N"] { print $2 }' "$managed")
        [ -n "$target" ] || continue
        phys=$dir
        [ ! -d "$dir" ] || phys=$(cd "$dir" && pwd -P)
        in_root=0
        while IFS= read -r root; do [ "$dir" != "$root/$name" ] || in_root=1; done <<<"$roots"
        if [ "$phys" = "$target" ] || [ "$in_root" -eq 1 ]; then
          problem "Codex disables $value in $config"
        fi
        ;;
    esac
  done <<<"$results"
fi

if [ "$problems" -gt 0 ]; then
  echo "install-skills: $problems problem(s), $count managed names"
  exit 1
fi
echo "install-skills: ok ($count managed names in $(wc -l <<<"$roots" | tr -d ' ') roots)"
