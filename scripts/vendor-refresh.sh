#!/usr/bin/env bash
# Refresh a vendored skill source from upstream, or record a local change to it.
#
# Usage:
#   scripts/vendor-refresh.sh SOURCE [--tag TAG]
#       Refuse unless vendor/SOURCE has no uncommitted changes (Git is the undo
#       copy) and scripts/check-vendor.sh passes for it; a first import, with no
#       commit pinned in source.conf yet, skips the check. Export the pinned (or given) upstream tag cleanly,
#       build the new payload, upstream.sha256, notices and pin in a temporary
#       copy, and carry every recorded local change forward with a three-way
#       merge (git merge-file) of the local file, the old export and the new
#       export. Publish the copy only when every step succeeded; if replacing
#       the source itself fails, print the Git command that restores it. Prints one line
#       per prior row: "reapplied" (patch remade against the new export),
#       "already upstream" (row and patch removed) or "failed" (row kept, file
#       left as upstream; rewrite or retire it by hand). Exits 1 if any row
#       failed.
#
#   scripts/vendor-refresh.sh --record SOURCE PATH REASON
#       Refuse unless every other path in vendor/SOURCE is committed. Record
#       the current state of PATH (repository-relative, inside vendor/SOURCE/)
#       as a local change: a git-style patch against the clean
#       upstream export and its local-changes.tsv row, both replaced only after
#       the new patch is validated. A path that matches upstream again, or a
#       recorded addition whose file is gone, has its row and patch removed.
#
# Both modes need network access to the upstream URL in source.conf.
set -euo pipefail

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM GIT_NAMESPACE \
  GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
header=$(printf 'path\tstate\tsha256\tpatch\treason')
work=
trap 'rm -rf "${work:-}"' EXIT

die() { printf 'vendor-refresh: %s\n' "$*" >&2; exit 1; }

# Refuse unless vendor/SOURCE has no uncommitted changes, apart from EXCEPT.
require_committed() {
  local source=$1 except=${2:-} dirty
  git --no-optional-locks -C "$repo_root" rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
    die "$repo_root is not a git work tree; vendor tools need Git as the undo copy"
  if [ -n "$except" ]; then
    dirty=$(git --no-optional-locks -C "$repo_root" status --porcelain --untracked-files=all --ignored -- "vendor/$source" ":(exclude,literal)$except")
  else
    dirty=$(git --no-optional-locks -C "$repo_root" status --porcelain --untracked-files=all --ignored -- "vendor/$source")
  fi
  [ -z "$dirty" ] || die "commit or discard these changes under vendor/$source first, so Git holds an undo copy:
$dirty"
}

# Refuse a vendored source that is, or holds, a symlink: its files must all be
# inside the source and in Git's undo copy.
require_no_symlinks() {
  local src_dir=$1
  [ ! -L "$repo_root/vendor" ] && [ ! -L "$src_dir" ] || die "vendor/ and ${src_dir#"$repo_root"/} must be real folders, not symlinks"
  [ ! -d "$src_dir" ] || [ -z "$(find "$src_dir" -type l -print)" ] || die "${src_dir#"$repo_root"/} holds symlinks, which vendored sources do not support"
}

# Succeed when an upstream file or symlink sits where DEST's folder would be,
# inside the candidate CAND.
blocked_parent() {
  local cand=$1 d
  d=$(dirname "$2")
  while [ "$d" != "$cand" ] && [ "${d#"$cand"/}" != "$d" ]; do
    if [ -L "$d" ] || { [ -e "$d" ] && [ ! -d "$d" ]; }; then return 0; fi
    d=$(dirname "$d")
  done
  return 1
}

# Refuse an upstream path that leaves the export or passes through a symlink.
safe_export_path() {
  local rel=$1 p=$2 part
  case "/$rel/" in //* | */../* | */./* | *//*) die "upstream path $rel is not a plain relative path" ;; esac
  while [ -n "$rel" ]; do
    part=${rel%%/*}
    p="$p/$part"
    [ ! -L "$p" ] || die "upstream path ${1} passes through a symlink"
    if [ "$part" = "$rel" ]; then rel=; else rel=${rel#*/}; fi
  done
}

# Succeed when FILE is a non-empty regular file, not a symlink.
good_notice() { [ -f "$1" ] && [ ! -L "$1" ] && [ -s "$1" ]; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -c1-64
}

conf_get() { awk -v k="$2" '$1 == k { print $2; exit }' "$1"; }

# Clone URL into a temp dir, export REF into DEST, print the full commit.
export_upstream() {
  local url=$1 ref=$2 dest=$3 clone commit
  clone=$(mktemp -d)
  git clone -q --no-checkout "$url" "$clone/repo" || { rm -rf "$clone"; die "cannot clone $url"; }
  commit=$(git -C "$clone/repo" rev-parse --verify -q "$ref^{commit}") || { rm -rf "$clone"; die "no ref $ref in $url"; }
  mkdir -p "$dest" || { rm -rf "$clone"; die "cannot create $dest"; }
  git -C "$clone/repo" archive "$commit" | tar -x -C "$dest" || { rm -rf "$clone"; die "cannot export $ref from $url"; }
  rm -rf "$clone"
  printf '%s\n' "$commit"
}

# Collision-free patch file name for a source-relative path.
patch_name() { printf '%s.patch\n' "$(printf '%s' "$1" | sed 's/%/%25/g; s|/|%2F|g')"; }

# Print the upstream path (skill path plus rest) for a source-relative REL.
upstream_path() {
  local conf=$1 rel=$2 name skill
  name=${rel%%/*}
  skill=$(awk -v n="$name" '$1 == "skill" { m = $2; sub(/.*\//, "", m); if (m == n) { print $2; exit } }' "$conf")
  [ -n "$skill" ] || die "no skill named $name in $conf"
  printf '%s/%s\n' "$skill" "${rel#*/}"
}

# Write OUT: a git-style patch taking UPFILE (the clean upstream file) to
# ROOT/PATH, where PATH is repository-relative and ROOT is laid out like the
# repository. Validate that it reverses cleanly in ROOT.
make_patch() {
  local root=$1 path=$2 upfile=$3 state=$4 out=$5 mode rc=0
  local cur="$root/$path" from=$3 from_label="a/$2" to="$root/$2" to_label="b/$2"
  {
    printf 'diff --git a/%s b/%s\n' "$path" "$path"
    case "$state" in
      added)
        mode=100644
        [ ! -x "$cur" ] || mode=100755
        printf 'new file mode %s\n' "$mode"
        ;;
      deleted)
        mode=100644
        [ ! -x "$upfile" ] || mode=100755
        printf 'deleted file mode %s\n' "$mode"
        ;;
    esac
  } >"$out"
  [ "$state" != added ] || { from=/dev/null; from_label=/dev/null; }
  [ "$state" != deleted ] || { to=/dev/null; to_label=/dev/null; }
  diff -u --label "$from_label" --label "$to_label" "$from" "$to" >>"$out" || rc=$?
  [ "$rc" -le 1 ] || die "cannot diff $path (binary files are not supported)"
  (cd "$root" && git apply --reverse --check "$out") 2>/dev/null || die "the patch for $path does not reverse cleanly"
}

# Rewrite ROWS without the row for PATH.
drop_row() {
  local rows=$1 path=$2 tmp
  tmp=$(mktemp)
  P=$path awk -F '\t' 'NR == 1 || $1 != ENVIRON["P"]' "$rows" >"$tmp"
  mv "$tmp" "$rows"
}

# Print FIELD (2 state, 4 patch) of the row for PATH, if any.
row_field() { P=$2 awk -F '\t' -v f="$3" 'NR > 1 && $1 == ENVIRON["P"] { print $f; exit }' "$1"; }

refresh() {
  local source=$1 tag_override=$2
  local src_dir="$repo_root/vendor/$source" conf url ref commit old_commit nrows
  conf="$src_dir/source.conf"
  [ -f "$conf" ] || die "vendor/$source/source.conf not found"
  url=$(conf_get "$conf" url)
  ref=${tag_override:-$(conf_get "$conf" tag)}
  [ -n "$url" ] && [ -n "$ref" ] || die "source.conf needs url and tag"
  nrows=0
  [ ! -f "$src_dir/local-changes.tsv" ] || nrows=$(awk 'NR > 1' "$src_dir/local-changes.tsv" | wc -l | tr -d ' ')

  # Refuse to build on uncommitted, unrecorded or unresolved state.
  require_no_symlinks "$src_dir"
  require_committed "$source"
  if [ -n "$(conf_get "$conf" commit)" ]; then
    if ! "$repo_root/scripts/check-vendor.sh" "$source" >/dev/null 2>&1; then
      "$repo_root/scripts/check-vendor.sh" "$source" >&2 || true
      die "vendor/$source fails check-vendor.sh; record or resolve those problems before refreshing"
    fi
  elif [ "$nrows" -gt 0 ]; then
    die "vendor/$source has local-changes rows but no pinned commit"
  fi

  work=$(mktemp -d)
  commit=$(export_upstream "$url" "$ref" "$work/export")
  old_commit=$(conf_get "$conf" commit)
  if [ "$nrows" -gt 0 ]; then
    [ -n "$old_commit" ] || die "local changes are recorded but source.conf pins no commit"
    export_upstream "$url" "$old_commit" "$work/old" >/dev/null
  fi

  # Build the candidate source in its own repository-shaped root.
  git init -q "$work/root"
  local cand="$work/root/vendor/$source" meta
  mkdir -p "$cand"
  for meta in source.conf UPSTREAM.md local-changes.tsv; do
    [ ! -f "$src_dir/$meta" ] || cp "$src_dir/$meta" "$cand/$meta"
  done
  [ -f "$cand/local-changes.tsv" ] || printf '%s\n' "$header" >"$cand/local-changes.tsv"
  [ ! -d "$src_dir/NOTICES" ] || cp -R "$src_dir/NOTICES" "$cand/NOTICES"
  [ ! -d "$src_dir/patches" ] || cp -R "$src_dir/patches" "$cand/patches"

  # Stage the clean payload and its manifest.
  mkdir -p "$work/stage"
  local skill name
  while IFS= read -r skill; do
    name=$(basename "$skill")
    case "$name" in NOTICES | patches) die "a vendored skill cannot be named $name" ;; esac
    safe_export_path "$skill" "$work/export"
    [ -d "$work/export/$skill" ] || die "upstream $ref has no $skill"
    [ ! -e "$work/stage/$name" ] || die "two upstream skills are named $name"
    [ -z "$(find "$work/export/$skill" -type l -print)" ] || die "upstream $skill contains symlinks, which vendored payload does not support"
    cp -R "$work/export/$skill" "$work/stage/$name"
  done < <(awk '$1 == "skill" { print $2 }' "$conf")
  (
    cd "$work/stage"
    find . -type f ! -name '.DS_Store' -print | sed 's|^\./||' | LC_ALL=C sort |
      while IFS= read -r f; do printf '%s  %s\n' "$(sha256_of "$f")" "$f"; done
  ) >"$cand/upstream.sha256"
  cp -R "$work/stage/." "$cand/"

  # Notices: upstream ones from the export, pinned ones must already be present.
  mkdir -p "$cand/NOTICES"
  local upath nname
  while read -r upath nname; do
    safe_export_path "$upath" "$work/export"
    good_notice "$work/export/$upath" || die "upstream $ref has no notice $upath, or it is empty or a symlink"
    cp "$work/export/$upath" "$cand/NOTICES/$nname"
  done < <(awk '$1 == "notice" { print $2, $3 }' "$conf")
  while read -r nname; do
    good_notice "$cand/NOTICES/$nname" || die "pinned notice NOTICES/$nname is missing, empty or a symlink"
  done < <(awk '$1 == "pinned-notice" { print $2 }' "$conf")

  # Pin the exported tag and commit.
  local tmp
  tmp=$(mktemp)
  awk -v t="$ref" -v c="$commit" '
    $1 == "tag" { print "tag " t; next }
    $1 == "commit" { print "commit " c; seen = 1; next }
    { print }
    END { if (!seen) print "commit " c }
  ' "$conf" >"$tmp"
  mv "$tmp" "$cand/source.conf"

  # Carry recorded local changes forward.
  local rows="$cand/local-changes.tsv" failed=0 path state hash pname reason
  local up new base mine dest outcome newhash
  local summary="$work/summary"
  : >"$summary"
  while IFS=$'\t' read -r path state hash pname reason; do
    up=$(upstream_path "$conf" "$path")
    new="$work/export/$up"
    base="$work/old/$up"
    mine="$src_dir/$path"
    dest="$cand/$path"
    outcome=failed
    case "$state" in
      modified)
        if [ -f "$new" ] && [ -f "$base" ]; then
          cp "$mine" "$work/merged"
          if git -C "$work" merge-file -q "$work/merged" "$base" "$new"; then
            if cmp -s "$work/merged" "$new"; then outcome=upstream; else cp "$work/merged" "$dest"; outcome=reapplied; fi
          fi
        fi
        ;;
      added)
        if [ ! -e "$new" ] && [ ! -L "$new" ]; then
          if ! blocked_parent "$cand" "$dest"; then
            mkdir -p "$(dirname "$dest")" || die "cannot create the folder for $path in the candidate"
            cp -p "$mine" "$dest" || die "cannot copy $path into the candidate"
            outcome=reapplied
          fi
        elif cmp -s "$mine" "$new"; then
          outcome=upstream
        fi
        ;;
      deleted)
        if [ ! -e "$new" ]; then
          outcome=upstream
        elif [ -f "$base" ] && cmp -s "$new" "$base"; then
          rm "$dest"
          outcome=reapplied
        fi
        ;;
    esac
    case "$outcome" in
      upstream)
        drop_row "$rows" "$path"
        rm -f "$cand/patches/$pname"
        echo "already upstream: $path (row and patch removed)" >>"$summary"
        ;;
      reapplied)
        make_patch "$work/root" "vendor/$source/$path" "$new" "$state" "$work/patch.new"
        mv "$work/patch.new" "$cand/patches/$pname"
        if [ "$state" = deleted ]; then newhash=-; else newhash=$(sha256_of "$dest"); fi
        tmp=$(mktemp)
        P=$path awk -F '\t' -v OFS='\t' -v h="$newhash" 'NR > 1 && $1 == ENVIRON["P"] { $3 = h } { print }' "$rows" >"$tmp"
        mv "$tmp" "$rows"
        echo "reapplied: $path" >>"$summary"
        ;;
      *)
        echo "failed: $path (upstream changed it too; rewrite or retire this row by hand)" >>"$summary"
        failed=1
        ;;
    esac
  done < <(awk 'NR > 1' "$src_dir/local-changes.tsv" 2>/dev/null)

  # Publish.
  rm -rf "$work/root/.git"
  local restore
  restore=$(printf 'git -C %q restore --source=HEAD --staged --worktree -- %q && git -C %q clean -fdx -- %q' \
    "$repo_root" "vendor/$source" "$repo_root" "vendor/$source")
  rm -rf "${src_dir:?}" || die "could not remove the old vendor/$source; restore it with: $restore"
  cp -R "$cand" "$src_dir" || die "could not publish vendor/$source; restore it with: $restore"
  cat "$summary"
  echo "vendor-refresh: vendor/$source now at $ref ($commit)"
  return "$failed"
}

record() {
  local source=$1 path=$2 reason=$3
  local src_dir="$repo_root/vendor/$source" conf rows rel up state pname old_patch old_state
  conf="$src_dir/source.conf"
  rows="$src_dir/local-changes.tsv"
  [ -f "$conf" ] || die "vendor/$source/source.conf not found"
  case "$reason" in *$'\t'* | *$'\n'* | '') die "REASON must be one line without tabs" ;; esac
  case "$path" in
    "vendor/$source/"*) rel=${path#"vendor/$source/"} ;;
    *) die "PATH must be repository-relative and inside vendor/$source/" ;;
  esac
  case "${rel%%/*}" in NOTICES | patches) die "$path is not payload" ;; esac
  case "/$rel/" in */../* | */./* | *//*) die "$path is not a plain path" ;; esac
  [ "${rel#*/}" != "$rel" ] || die "$path is not inside a vendored skill folder"
  require_no_symlinks "$src_dir"
  require_committed "$source" "$path"
  [ -f "$rows" ] || printf '%s\n' "$header" >"$rows"
  old_state=$(row_field "$rows" "$rel" 2)
  old_patch=$(row_field "$rows" "$rel" 4)
  case "$old_patch" in */* | . | ..) die "the recorded patch name '$old_patch' for $path is not a plain file name; fix the row by hand" ;; esac

  work=$(mktemp -d)
  export_upstream "$(conf_get "$conf" url)" "$(conf_get "$conf" commit)" "$work/export" >/dev/null
  up="$work/export/$(upstream_path "$conf" "$rel")"

  local local_file="$repo_root/$path"
  [ ! -L "$local_file" ] || die "$path is a symlink, which vendored payload does not support"
  if [ -f "$local_file" ] && [ -f "$up" ]; then
    state=modified
  elif [ -f "$local_file" ]; then
    state=added
  elif [ -f "$up" ]; then
    state=deleted
  elif [ "$old_state" = added ]; then
    drop_row "$rows" "$rel"
    [ -z "$old_patch" ] || rm -f "$src_dir/patches/$old_patch"
    echo "vendor-refresh: retired the recorded addition $path (row and patch removed)"
    return 0
  else
    die "$path exists neither locally nor upstream"
  fi

  if [ "$state" = modified ] && cmp -s "$local_file" "$up"; then
    drop_row "$rows" "$rel"
    [ -z "$old_patch" ] || rm -f "$src_dir/patches/$old_patch"
    echo "vendor-refresh: $path matches upstream; its row and patch are removed"
    return 0
  fi

  # Build and validate the new patch before touching the existing record.
  make_patch "$repo_root" "$path" "$up" "$state" "$work/candidate.patch"
  pname=$(patch_name "$rel")
  local hash=-
  [ "$state" = deleted ] || hash=$(sha256_of "$local_file")
  mkdir -p "$src_dir/patches"
  drop_row "$rows" "$rel"
  [ -z "$old_patch" ] || rm -f "$src_dir/patches/$old_patch"
  mv "$work/candidate.patch" "$src_dir/patches/$pname"
  printf '%s\t%s\t%s\t%s\t%s\n' "$rel" "$state" "$hash" "$pname" "$reason" >>"$rows"
  echo "vendor-refresh: recorded $state $path as patches/$pname"
}

case "${1:-}" in
  --record)
    [ $# -eq 4 ] || die "usage: vendor-refresh.sh --record SOURCE PATH REASON"
    record "$2" "$3" "$4"
    ;;
  '' | -h | --help)
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    ;;
  *)
    source_name=$1
    shift
    tag=
    if [ "${1:-}" = --tag ]; then
      [ -n "${2:-}" ] || die "--tag needs a value"
      tag=$2
    elif [ $# -gt 0 ]; then
      die "unknown argument $1"
    fi
    refresh "$source_name" "$tag"
    ;;
esac
