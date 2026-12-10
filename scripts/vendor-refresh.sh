#!/usr/bin/env bash
# Refresh a vendored skill source from upstream, or record a local change to it.
#
# Usage:
#   scripts/vendor-refresh.sh SOURCE [--tag TAG]
#       Export the pinned (or given) upstream tag cleanly, replace the payload,
#       regenerate upstream.sha256 from the clean export, copy upstream notices,
#       and reapply every recorded local change. Prints one line per prior row:
#       "reapplied", "already upstream" (row and patch removed) or "failed"
#       (row kept; rewrite or retire it by hand). Exits 1 if any row failed.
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

  # Stage the new payload from the clean export.
  mkdir -p "$work/stage"
  local skill name
  while IFS= read -r skill; do
    name=$(basename "$skill")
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

  # Reapply recorded local changes.
  local failed=0 path state hash pname reason patch newhash
  while IFS=$'\t' read -r path state hash pname reason; do
    patch="$src_dir/patches/$pname"
    if [ ! -s "$patch" ]; then
      echo "failed: $path (patch patches/$pname is missing)"
      failed=1
      continue
    fi
    if git -C "$repo_root" apply --reverse --check "$patch" 2>/dev/null; then
      drop_row "$rows" "$path"
      rm -f "$patch"
      echo "already upstream: $path (row and patch removed)"
    elif git -C "$repo_root" apply "$patch" 2>/dev/null; then
      if [ "$state" = deleted ]; then newhash=-; else newhash=$(sha256_of "$src_dir/$path"); fi
      tmp=$(mktemp)
      awk -F '\t' -v OFS='\t' -v p="$path" -v h="$newhash" 'NR > 1 && $1 == p { $3 = h } { print }' "$rows" >"$tmp"
      mv "$tmp" "$rows"
      echo "reapplied: $path"
    else
      echo "failed: $path (patch no longer applies; rewrite or retire this row by hand)"
      failed=1
    fi
  done < <(awk 'NR > 1' "$rows")

  echo "vendor-refresh: vendor/$source now at $ref ($commit)"
  return "$failed"
}

record() {
  local source=$1 path=$2 reason=$3
  local src_dir="$repo_root/vendor/$source" conf rows rel name rest skill up state pname patch
  conf="$src_dir/source.conf"
  rows="$src_dir/local-changes.tsv"
  [ -f "$conf" ] || die "vendor/$source/source.conf not found"
  case "$reason" in *$'\t'* | *$'\n'* | '') die "REASON must be one line without tabs" ;; esac
  case "$path" in
    "vendor/$source/"*) rel=${path#"vendor/$source/"} ;;
    *) die "PATH must be repository-relative and inside vendor/$source/" ;;
  esac
  name=${rel%%/*}
  rest=${rel#*/}
  case "$name" in NOTICES | patches) die "$path is not payload" ;; esac
  [ "$rest" != "$rel" ] || die "$path is not inside a vendored skill folder"
  skill=$(awk -v n="$name" '$1 == "skill" { m = $2; sub(/.*\//, "", m); if (m == n) { print $2; exit } }' "$conf")
  [ -n "$skill" ] || die "no skill named $name in vendor/$source/source.conf"
  [ -f "$rows" ] || printf '%s\n' "$header" >"$rows"

  work=$(mktemp -d)
  export_upstream "$(conf_get "$conf" url)" "$(conf_get "$conf" commit)" "$work/export" >/dev/null
  up="$work/export/$skill/$rest"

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

  mkdir -p "$src_dir/patches"
  local from=$up from_label="a/$path" to=$local_file to_label="b/$path"
  [ "$state" = added ] && from=/dev/null && from_label=/dev/null
  [ "$state" = deleted ] && to=/dev/null && to_label=/dev/null
  diff -u --label "$from_label" --label "$to_label" "$from" "$to" >"$patch" || [ $? -eq 1 ] || die "diff failed for $path"
  git -C "$repo_root" apply --reverse --check "$patch" || die "the recorded patch does not reverse cleanly; check $path"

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
    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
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
