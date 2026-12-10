#!/usr/bin/env bash
# Link this repository's skills into each agent's personal skills root, and
# report drift.
#
# Usage: scripts/install-skills.sh [--check | --apply] [--adopt FILE]
#                                  [--expect-ref REF] [--source-override]
#
#   --check (default)  Write nothing. Report every problem below; exit 1 if any.
#   --apply            Create missing links and replace or remove adopt-listed
#                      links, then check. Real folders and unlisted links are
#                      never touched.
#   --adopt FILE       Lines "NAME<TAB>TARGET": links with exactly this target
#                      (as readlink prints it) that --apply may replace with the
#                      managed link or, when NAME is not managed and the link
#                      dangles, remove. '#' starts a comment.
#   --expect-ref REF   Report a problem when HEAD is not REF.
#   --source-override  Allow a linked worktree as the source (test homes only).
#
# Managed names: each direct child of the repository root or of vendor/<source>/
# that holds SKILL.md, plus _shared. Each must be, in every root, a symlink whose
# target is exactly that folder's absolute path.
#
# Roots: ~/.agents/skills (Codex, Gemini CLI, and Antigravity through aliases)
# and ~/.claude/skills. No part of a root's path below $HOME may be a symlink,
# and a root may not lie inside a git work tree; such a root is reported and
# never written. ~/.codex/skills is not a root; a managed name there is reported
# because Codex would list it twice (both ~/.codex and $CODEX_HOME, if set, are
# inspected). Codex config is not parsed: when it mentions skills, a note asks
# for inspection by hand. Notes never change the exit status.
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

# Inherited Git settings must not steer discovery or status.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM GIT_NAMESPACE \
  GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
case "$repo_root" in *$'\t'* | *$'\n'*) echo "install-skills: the source path contains a tab or newline" >&2; exit 2 ;; esac
[ -n "${HOME:-}" ] && [ "$HOME" != / ] || { echo "install-skills: HOME is not set" >&2; exit 2; }
home=${HOME%/}
roots="$home/.agents/skills
$home/.claude/skills"
codex_homes="$home/.codex"
[ -z "${CODEX_HOME:-}" ] || [ "${CODEX_HOME%/}" = "$home/.codex" ] || codex_homes="$codex_homes
${CODEX_HOME%/}"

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
if [ ! -d "$repo_root/_shared" ] || [ -L "$repo_root/_shared" ]; then
  echo "install-skills: $repo_root/_shared is not a folder; skills that share files would break" >&2
  exit 2
fi
head=$(git --no-optional-locks -C "$repo_root" rev-parse HEAD)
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
  want=$(git --no-optional-locks -C "$repo_root" rev-parse --verify -q "$expect_ref^{commit}" || true)
  [ "$want" = "$head" ] || problem "HEAD $head is not $expect_ref (${want:-unknown})"
fi
if ! modified=$(cut -f2 "$managed" | while IFS= read -r d; do printf ':(literal)%s\0' "${d#"$repo_root"/}"; done |
  xargs -0 git --no-optional-locks -C "$repo_root" status --porcelain --); then
  problem "cannot read the source's git status"
  modified=
fi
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

# Set root_bad to the reason writes into ROOT are unsafe, or empty: a symlink
# anywhere in its path below $HOME, or a git work tree around its nearest
# existing folder.
check_root() {
  local rel=${1#"$home"/} p=$home phys
  root_bad=
  while [ -n "$rel" ]; do
    [ -e "$p/${rel%%/*}" ] || [ -L "$p/${rel%%/*}" ] || break
    p="$p/${rel%%/*}"
    if [ -L "$p" ]; then root_bad="$p is a symlink; a root must be a real folder"; return; fi
    if [ "${rel#*/}" != "$rel" ]; then rel=${rel#*/}; else rel=; fi
  done
  phys=$(cd "$p" && pwd -P) || { root_bad="$p cannot be entered"; return; }
  while :; do
    if [ -e "$phys/.git" ]; then root_bad="it is inside the git work tree $phys; unfold it before installing"; return; fi
    [ "$phys" != / ] || return 0
    phys=$(dirname "$phys")
  done
}

# Print the physical path that TARGET, a link target read from a link in DIR,
# names: every symlink along the way is followed, dangling or not (at most 40
# hops), and missing components are kept as written.
resolved_target() {
  local path=$2 out='' part hops=0 next
  case "$path" in /*) ;; *) path="$1/$path" ;; esac
  path=${path#/}
  while [ -n "$path" ]; do
    part=${path%%/*}
    if [ "$part" = "$path" ]; then path=; else path=${path#*/}; fi
    case "$part" in
      '' | .) continue ;;
      ..) out=${out%/*}; continue ;;
    esac
    if [ -L "$out/$part" ]; then
      hops=$((hops + 1))
      [ "$hops" -le 40 ] || return 1
      next=$(readlink -n "$out/$part" && printf x) || return 1
      next=${next%x}
      case "$next" in /*) out='' ;; esac
      path="${next#/}${path:+/$path}"
      continue
    fi
    out="$out/$part"
  done
  printf '%s\n' "${out:-/}"
}

adoptable() { # NAME TARGET
  [ -n "$adopt" ] || return 1
  case "$1" in *$'\t'* | *$'\n'*) return 1 ;; esac # the adopt file cannot name it unambiguously
  N=$1 T=$2 awk 'BEGIN { want = ENVIRON["N"] "\t" ENVIRON["T"] } !/^#/ && $0 == want { found = 1 } END { exit !found }' "$adopt"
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
    for entry in "$root"/* "$root"/.[!.]* "$root"/..?*; do
      [ -L "$entry" ] && [ ! -e "$entry" ] || continue
      name=${entry##*/}
      ! is_managed "$name" || continue
      read_link "$entry" || continue
      if adoptable "$name" "$link_target"; then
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
  for entry in "$root"/* "$root"/.[!.]* "$root"/..?*; do
    [ -L "$entry" ] && [ ! -e "$entry" ] || continue
    ! is_managed "${entry##*/}" || continue
    read_link "$entry" || continue
    for t in "$link_target" "$(resolved_target "$root" "$link_target" || true)"; do
      case "$t" in "$repo_root" | "$repo_root"/*) ;; *) continue ;; esac
      problem "$entry -> $link_target is a dangling link into the skills checkout; remove it, or list it in the adopt file for --apply to remove"
      break
    done
  done
done <<<"$roots"

while IFS= read -r codex_home; do
  while IFS=$'\t' read -r name target; do
    if [ -e "$codex_home/skills/$name" ] || [ -L "$codex_home/skills/$name" ]; then
      problem "$codex_home/skills/$name also exists; Codex would list $name twice"
    fi
  done <"$managed"
  if [ -f "$codex_home/config.toml" ] && grep -q 'skills' "$codex_home/config.toml"; then
    note "$codex_home/config.toml mentions skills; check by hand that it disables none of the managed skills"
  fi
done <<<"$codex_homes"

if [ "$problems" -gt 0 ]; then
  echo "install-skills: $problems problem(s), $count managed names"
  exit 1
fi
echo "install-skills: ok ($count managed names in $(wc -l <<<"$roots" | tr -d ' ') roots)"
