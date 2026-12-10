#!/usr/bin/env bash
# Refresh a vendored skill source from upstream, or record a local change to it.
#
# Usage:
#   scripts/vendor-refresh.sh SOURCE [--tag TAG]
#       Export the pinned (or given) upstream tag cleanly, replace the payload,
#       regenerate upstream.sha256 from the clean export, copy upstream notices,
#       and carry every recorded local change forward with a three-way merge
#       (git merge-file) of the local file, the old export and the new export.
#       Prints one line per prior row: "reapplied" (patch remade against the new
#       export), "already upstream" (row and patch removed) or "failed" (row
#       kept, file left as upstream; rewrite or retire it by hand). Exits 1 if
#       any row failed.
#
#   scripts/vendor-refresh.sh --record SOURCE PATH REASON
#       Record the current state of PATH (repository-relative, inside
#       vendor/SOURCE/) as a local change: writes patches/<name>.patch against
#       the clean upstream export and its local-changes.tsv row. A path that
#       matches upstream again has its row and patch removed.
#
# Both modes need network access to the upstream URL in source.conf.
# Run scripts/check-vendor.sh afterwards.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
header=$(printf 'path\tstate\tsha256\tpatch\treason')
work=
trap 'rm -rf "${work:-}"' EXIT

die() { printf 'vendor-refresh: %s\n' "$*" >&2; exit 1; }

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
  mkdir -p "$dest"
  git -C "$clone/repo" archive "$commit" | tar -x -C "$dest"
  rm -rf "$clone"
  printf '%s\n' "$commit"
}

patch_name() { printf '%s.patch\n' "$(printf '%s' "$1" | sed 's|/|__|g')"; }

# Print the upstream path (skill path plus rest) for a source-relative REL.
upstream_path() {
  local conf=$1 rel=$2 name skill
  name=${rel%%/*}
  skill=$(awk -v n="$name" '$1 == "skill" { m = $2; sub(/.*\//, "", m); if (m == n) { print $2; exit } }' "$conf")
  [ -n "$skill" ] || die "no skill named $name in $conf"
  printf '%s/%s\n' "$skill" "${rel#*/}"
}

# Write PATCH for repository-relative PATH as a diff from UPFILE (the clean
# upstream file) to the working file, then check that it reverses cleanly.
write_patch() {
  local path=$1 upfile=$2 state=$3 patch=$4
  local from=$upfile from_label="a/$path" to="$repo_root/$path" to_label="b/$path"
  [ "$state" = added ] && from=/dev/null && from_label=/dev/null
  [ "$state" = deleted ] && to=/dev/null && to_label=/dev/null
  mkdir -p "$(dirname "$patch")"
  diff -u --label "$from_label" --label "$to_label" "$from" "$to" >"$patch" || [ $? -eq 1 ] || die "diff failed for $path"
  git -C "$repo_root" apply --reverse --check "$patch" || die "the patch for $path does not reverse cleanly"
}

# Rewrite local-changes.tsv without the row for PATH.
drop_row() {
  local rows=$1 path=$2 tmp
  tmp=$(mktemp)
  awk -F '\t' -v p="$path" 'NR == 1 || $1 != p' "$rows" >"$tmp"
  mv "$tmp" "$rows"
}

refresh() {
  local source=$1 tag_override=$2
  local src_dir="$repo_root/vendor/$source" conf rows url ref commit
  conf="$src_dir/source.conf"
  rows="$src_dir/local-changes.tsv"
  [ -f "$conf" ] || die "vendor/$source/source.conf not found"
  url=$(conf_get "$conf" url)
  ref=${tag_override:-$(conf_get "$conf" tag)}
  [ -n "$url" ] && [ -n "$ref" ] || die "source.conf needs url and tag"
  [ -f "$rows" ] || printf '%s\n' "$header" >"$rows"

  work=$(mktemp -d)
  commit=$(export_upstream "$url" "$ref" "$work/export")

  # Keep what the recorded changes need: the old clean export and the local files.
  local old_commit path state hash pname reason
  old_commit=$(conf_get "$conf" commit)
  if [ "$(awk 'NR > 1' "$rows" | wc -l)" -gt 0 ]; then
    [ -n "$old_commit" ] || die "local changes are recorded but source.conf pins no commit"
    export_upstream "$url" "$old_commit" "$work/old" >/dev/null
    while IFS=$'\t' read -r path state hash pname reason; do
      [ "$state" = deleted ] && continue
      [ -f "$src_dir/$path" ] || die "recorded file vendor/$source/$path is missing; run check-vendor.sh"
      mkdir -p "$work/local/$(dirname "$path")"
      cp "$src_dir/$path" "$work/local/$path"
    done < <(awk 'NR > 1' "$rows")
  fi

  # Stage the new payload from the clean export.
  mkdir -p "$work/stage"
  local skill name
  while IFS= read -r skill; do
    name=$(basename "$skill")
    case "$name" in NOTICES | patches) die "a vendored skill cannot be named $name" ;; esac
    [ -d "$work/export/$skill" ] || die "upstream $ref has no $skill"
    [ ! -e "$work/stage/$name" ] || die "two upstream skills are named $name"
    cp -R "$work/export/$skill" "$work/stage/$name"
  done < <(awk '$1 == "skill" { print $2 }' "$conf")

  # Remove the old payload: every top-level folder except the metadata folders.
  local entry
  for entry in "$src_dir"/*/; do
    entry=$(basename "$entry")
    case "$entry" in NOTICES | patches) continue ;; esac
    rm -rf "${src_dir:?}/$entry"
  done
  cp -R "$work/stage/." "$src_dir/"

  # Manifest from the clean stage, never from the edited payload.
  (
    cd "$work/stage"
    find . -type f ! -name '.DS_Store' -print | sed 's|^\./||' | LC_ALL=C sort |
      while IFS= read -r f; do printf '%s  %s\n' "$(sha256_of "$f")" "$f"; done
  ) >"$src_dir/upstream.sha256"

  # Upstream notices.
  mkdir -p "$src_dir/NOTICES"
  local upath nname
  while read -r upath nname; do
    [ -f "$work/export/$upath" ] || die "upstream $ref has no notice $upath"
    cp "$work/export/$upath" "$src_dir/NOTICES/$nname"
  done < <(awk '$1 == "notice" { print $2, $3 }' "$conf")

  # Pin the exported tag and commit.
  local tmp
  tmp=$(mktemp)
  awk -v t="$ref" -v c="$commit" '
    $1 == "tag" { print "tag " t; next }
    $1 == "commit" { print "commit " c; seen = 1; next }
    { print }
    END { if (!seen) print "commit " c }
  ' "$conf" >"$tmp"
  mv "$tmp" "$conf"

  # Carry recorded local changes forward.
  local failed=0 up new base mine dest patch newhash outcome
  while IFS=$'\t' read -r path state hash pname reason; do
    up=$(upstream_path "$conf" "$path")
    new="$work/export/$up"
    base="$work/old/$up"
    mine="$work/local/$path"
    dest="$src_dir/$path"
    patch="$src_dir/patches/$pname"
    outcome=failed
    case "$state" in
      modified)
        if [ -f "$new" ] && [ -f "$base" ]; then
          cp "$mine" "$work/merged"
          if git merge-file -q "$work/merged" "$base" "$new"; then
            if cmp -s "$work/merged" "$new"; then outcome=upstream; else cp "$work/merged" "$dest"; outcome=reapplied; fi
          fi
        fi
        ;;
      added)
        if [ ! -e "$new" ]; then
          mkdir -p "$(dirname "$dest")"
          cp "$mine" "$dest"
          outcome=reapplied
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
        rm -f "$patch"
        echo "already upstream: $path (row and patch removed)"
        ;;
      reapplied)
        write_patch "vendor/$source/$path" "$new" "$state" "$patch"
        if [ "$state" = deleted ]; then newhash=-; else newhash=$(sha256_of "$dest"); fi
        tmp=$(mktemp)
        awk -F '\t' -v OFS='\t' -v p="$path" -v h="$newhash" 'NR > 1 && $1 == p { $3 = h } { print }' "$rows" >"$tmp"
        mv "$tmp" "$rows"
        echo "reapplied: $path"
        ;;
      *)
        echo "failed: $path (upstream changed it too; rewrite or retire this row by hand)"
        failed=1
        ;;
    esac
  done < <(awk 'NR > 1' "$rows")

  echo "vendor-refresh: vendor/$source now at $ref ($commit)"
  return "$failed"
}

record() {
  local source=$1 path=$2 reason=$3
  local src_dir="$repo_root/vendor/$source" conf rows rel up state pname patch
  conf="$src_dir/source.conf"
  rows="$src_dir/local-changes.tsv"
  [ -f "$conf" ] || die "vendor/$source/source.conf not found"
  case "$reason" in *$'\t'* | *$'\n'* | '') die "REASON must be one line without tabs" ;; esac
  case "$path" in
    "vendor/$source/"*) rel=${path#"vendor/$source/"} ;;
    *) die "PATH must be repository-relative and inside vendor/$source/" ;;
  esac
  case "${rel%%/*}" in NOTICES | patches) die "$path is not payload" ;; esac
  [ "${rel#*/}" != "$rel" ] || die "$path is not inside a vendored skill folder"
  up=$(upstream_path "$conf" "$rel")
  [ -f "$rows" ] || printf '%s\n' "$header" >"$rows"

  work=$(mktemp -d)
  export_upstream "$(conf_get "$conf" url)" "$(conf_get "$conf" commit)" "$work/export" >/dev/null
  up="$work/export/$up"

  local local_file="$repo_root/$path"
  if [ -f "$local_file" ] && [ -f "$up" ]; then
    state=modified
  elif [ -f "$local_file" ]; then
    state=added
  elif [ -f "$up" ]; then
    state=deleted
  else
    die "$path exists neither locally nor upstream"
  fi
  pname=$(patch_name "$rel")
  patch="$src_dir/patches/$pname"
  drop_row "$rows" "$rel"
  rm -f "$patch"

  if [ "$state" = modified ] && cmp -s "$local_file" "$up"; then
    echo "vendor-refresh: $path matches upstream; its row and patch are removed"
    return 0
  fi

  write_patch "$path" "$up" "$state" "$patch"

  local hash=-
  [ "$state" = deleted ] || hash=$(sha256_of "$local_file")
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
