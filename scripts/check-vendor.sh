#!/usr/bin/env bash
# Check every vendored skill source against its upstream manifest and its
# recorded local changes. Offline; writes nothing.
#
# Usage: scripts/check-vendor.sh [SOURCE ...]
#
# A vendored source is vendor/<source>/ holding:
#   source.conf        upstream url, tag, commit, skill paths, notices
#   upstream.sha256    SHA-256 of every payload file in a clean upstream export
#   local-changes.tsv  path, state, sha256, patch, reason (one row per changed path)
#   patches/           one patch per row, made by scripts/vendor-refresh.sh --record
#   NOTICES/           license notices named in source.conf
#   UPSTREAM.md        provenance and credits for people
# Everything else under vendor/<source>/ is payload.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
vendor_root="$repo_root/vendor"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

failures=0
fail() {
  printf 'check-vendor: %s\n' "$*" >&2
  failures=$((failures + 1))
}

# Print "<sha256>  <path>" for every payload file, paths relative to the source dir.
payload_hashes() {
  local src_dir=$1
  (
    cd "$src_dir"
    find . -type f \
      ! -path './source.conf' ! -path './UPSTREAM.md' ! -path './upstream.sha256' \
      ! -path './local-changes.tsv' ! -path './NOTICES/*' ! -path './patches/*' \
      ! -name '.DS_Store' -print |
      sed 's|^\./||' | LC_ALL=C sort |
      while IFS= read -r f; do sha256 "$f"; done
  )
}

check_source() {
  local src_dir=$1 name meta
  name=$(basename "$src_dir")
  for meta in source.conf upstream.sha256 local-changes.tsv UPSTREAM.md; do
    if [ ! -f "$src_dir/$meta" ]; then
      fail "vendor/$name: missing $meta"
      return
    fi
  done
  if [ "$(head -n 1 "$src_dir/local-changes.tsv")" != "$(printf 'path\tstate\tsha256\tpatch\treason')" ]; then
    fail "vendor/$name: local-changes.tsv must start with the header row"
    return
  fi

  # Notices named in source.conf must exist and be non-empty.
  local notice
  while IFS= read -r notice; do
    [ -f "$src_dir/NOTICES/$notice" ] && [ -s "$src_dir/NOTICES/$notice" ] ||
      fail "vendor/$name: notice NOTICES/$notice is missing, empty, or not a regular file"
  done < <(awk '$1 == "notice" { print $3 } $1 == "pinned-notice" { print $2 }' "$src_dir/source.conf")

  # Rows must name an existing patch and give a reason.
  local row_problems
  row_problems=$(awk -F '\t' -v dir="$src_dir" '
    NR == 1 { next }
    NF != 5 { print $1 ": row needs 5 tab-separated fields"; next }
    $2 != "modified" && $2 != "added" && $2 != "deleted" { print $1 ": unknown state " $2; next }
    $5 == "" { print $1 ": row has no reason" }
    {
      patch = dir "/patches/" $4
      if ((getline line < patch) <= 0) print $1 ": patch patches/" $4 " is missing or empty"
      close(patch)
    }
    seen[$1]++ == 1 { print $1 ": more than one row" }
    pseen[$4]++ == 1 { print $1 ": patch patches/" $4 " is shared with another row" }
  ' "$src_dir/local-changes.tsv")
  if [ -n "$row_problems" ]; then
    while IFS= read -r line; do fail "vendor/$name: $line"; done <<<"$row_problems"
  fi

  # Payload is regular files only.
  local link
  while IFS= read -r link; do
    fail "vendor/$name: ${link#./}: symlinks are not supported in vendored payload"
  done < <(cd "$src_dir" && find . -type l ! -path './NOTICES/*' ! -path './patches/*' -print | LC_ALL=C sort)

  # Compare the payload with the manifest and the rows.
  local problems
  problems=$(
    payload_hashes "$src_dir" |
      awk -F '\t' '
        FILENAME == ARGV[1] { h = substr($0, 1, 64); p = substr($0, 67); up[p] = h; next }
        FILENAME == ARGV[2] { if (FNR > 1) { state[$1] = $2; rec[$1] = $3 } next }
        {
          h = substr($0, 1, 64); p = substr($0, 67); present[p] = 1
          if (p in state) {
            if (state[p] == "deleted") print p ": recorded as deleted but present"
            else if ((p in up) && h == up[p]) print p ": matches upstream, so its recorded local change was lost"
            else if (h != rec[p]) print p ": differs from its recorded local change (unrecorded edit or partly lost change)"
            else if (state[p] == "added" && (p in up)) print p ": recorded as added but upstream has it"
          } else if (!(p in up)) print p ": not in upstream and has no local-changes row"
          else if (h != up[p]) print p ": differs from upstream and has no local-changes row"
        }
        END {
          for (p in up) if (!(p in present) && state[p] != "deleted") print p ": upstream file is missing and has no deleted row"
          for (p in state) if (!(p in present) && state[p] != "deleted") print p ": recorded as " state[p] " but missing"
        }
      ' "$src_dir/upstream.sha256" "$src_dir/local-changes.tsv" -
  )
  if [ -n "$problems" ]; then
    while IFS= read -r line; do fail "vendor/$name: $line"; done <<<"$(LC_ALL=C sort <<<"$problems")"
  fi
}

sources=()
if [ $# -gt 0 ]; then
  for s in "$@"; do sources+=("$vendor_root/$s"); done
else
  for d in "$vendor_root"/*/; do [ -d "$d" ] && sources+=("${d%/}"); done
fi
if [ ${#sources[@]} -eq 0 ]; then
  echo "check-vendor: no vendored sources under vendor/" >&2
  exit 1
fi
for src in "${sources[@]}"; do
  if [ -d "$src" ]; then check_source "$src"; else fail "vendor/$(basename "$src"): no such source"; fi
done

if [ "$failures" -gt 0 ]; then
  echo "check-vendor: $failures problem(s)" >&2
  exit 1
fi
echo "check-vendor: ok (${#sources[@]} source(s))"
