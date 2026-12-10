#!/usr/bin/env bash
# Tests for scripts/check-vendor.sh and scripts/vendor-refresh.sh against a
# two-version fixture upstream in a temporary directory. Offline.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
# Isolate from personal git configuration (signing, hooks, templates).
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT

pass=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*" >&2; exit 1; }

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -c1-64; }

# --- fixture upstream: v1 and v2 -------------------------------------------
up="$t/up"
mkdir -p "$up/skills/a" "$up/skills/b"
printf 'MIT fixture notice\n' >"$up/LICENSE"
printf -- '---\nname: a\n---\nAlpha skill.\n' >"$up/skills/a/SKILL.md"
for i in $(seq 1 30); do echo "notes line $i"; done >"$up/skills/a/notes.md"
printf -- '---\nname: b\n---\nBravo skill.\n' >"$up/skills/b/SKILL.md"
printf 'extra\n' >"$up/skills/b/extra.md"
: >"$up/skills/b/empty.md"
git -C "$up" init -q
git -C "$up" add -A
git -C "$up" -c user.name=t -c user.email=t@t commit -qm v1
git -C "$up" tag v1

# --- fixture repository using the real scripts --------------------------------
repo="$t/repo"
mkdir -p "$repo/scripts" "$repo/vendor/fix"
cp "$here/check-vendor.sh" "$here/vendor-refresh.sh" "$repo/scripts/"
git -C "$repo" init -q
cat >"$repo/vendor/fix/source.conf" <<EOF
url $up
tag v1
skill skills/a
skill skills/b
notice LICENSE fix.LICENSE
EOF
printf 'Fixture source.\n' >"$repo/vendor/fix/UPSTREAM.md"
printf 'path\tstate\tsha256\tpatch\treason\n' >"$repo/vendor/fix/local-changes.tsv"
v="$repo/vendor/fix"
check() { "$repo/scripts/check-vendor.sh" 2>&1; }
snap() { (cd "$v" && find . -print | LC_ALL=C sort && find . -type f -exec cksum {} \; | LC_ALL=C sort); }
reverses() { git -C "$repo" apply --reverse --check "$v/patches/$1" 2>/dev/null; }
refresh() { "$repo/scripts/vendor-refresh.sh" "$@" 2>&1; }

expect_pass() {
  local out
  out=$(check) || bad "$1: expected pass, got: $out"
  ok "$1"
}
expect_fail() { # NAME PATTERN
  local out
  if out=$(check); then bad "$1: expected failure matching '$2', passed"; fi
  grep -qF -- "$2" <<<"$out" || bad "$1: expected '$2' in: $out"
  ok "$1"
}

# Independent manifest of a clean export of REF, in the vendored layout.
clean_manifest() {
  local ref=$1 d="$t/clean-$1"
  rm -rf "$d"
  mkdir -p "$d/x"
  git -C "$up" archive "$ref" | tar -x -C "$d/x"
  mkdir -p "$d/v"
  cp -R "$d/x/skills/a" "$d/x/skills/b" "$d/v/"
  (cd "$d/v" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | while IFS= read -r f; do printf '%s  %s\n' "$(sha "$f")" "$f"; done)
}

# --- import ---------------------------------------------------------------------
refresh fix >/dev/null || bad "initial refresh failed"
expect_pass "import of v1 passes"
[ "$(cat "$v/upstream.sha256")" = "$(clean_manifest v1)" ] || bad "manifest differs from a clean v1 export"
ok "manifest matches an independent clean export"
grep -q "^commit $(git -C "$up" rev-parse v1)$" "$v/source.conf" || bad "commit not pinned"
ok "source.conf pins the exported commit"

# --- seam 12: notices -------------------------------------------------------------
mv "$v/NOTICES/fix.LICENSE" "$t/notice"
expect_fail "missing notice fails" "notice NOTICES/fix.LICENSE is missing"
mv "$t/notice" "$v/NOTICES/fix.LICENSE"
mv "$v/NOTICES/fix.LICENSE" "$t/notice" && mkdir "$v/NOTICES/fix.LICENSE" && echo x >"$v/NOTICES/fix.LICENSE/f"
expect_fail "a directory in place of a notice fails" "notice NOTICES/fix.LICENSE is missing, empty, or not a regular file"
rm -rf "$v/NOTICES/fix.LICENSE" && mv "$t/notice" "$v/NOTICES/fix.LICENSE"

ln -s SKILL.md "$v/a/link.md"
expect_fail "a payload symlink fails" "a/link.md: symlinks are not supported"
rm "$v/a/link.md"

# --- seam 10: unrecorded and lost changes -----------------------------------------
sed -i.bak 's/notes line 2$/notes line 2 (local)/' "$v/a/notes.md" && rm "$v/a/notes.md.bak"
expect_fail "unrecorded edit fails" "a/notes.md: differs from upstream and has no local-changes row"

sed -i.bak 's/notes line 28$/notes line 28 (local)/' "$v/a/notes.md" && rm "$v/a/notes.md.bak"
refresh --record fix vendor/fix/a/notes.md "two local notes" >/dev/null || bad "record failed"
expect_pass "recorded two-change file passes"

cp "$v/a/notes.md" "$t/notes.keep"
echo "a second edit" >>"$v/a/notes.md"
expect_fail "second unrecorded edit to a recorded file fails" "a/notes.md: differs from its recorded local change"
cp "$t/notes.keep" "$v/a/notes.md"

sed -i.bak 's/notes line 28 (local)$/notes line 28/' "$v/a/notes.md" && rm "$v/a/notes.md.bak"
expect_fail "partly lost two-change file fails" "a/notes.md: differs from its recorded local change"
cp "$t/notes.keep" "$v/a/notes.md"

git -C "$up" show v1:skills/a/notes.md >"$v/a/notes.md"
expect_fail "recorded change lost to upstream content fails" "a/notes.md: matches upstream, so its recorded local change was lost"
cp "$t/notes.keep" "$v/a/notes.md"

rm "$v/b/extra.md"
expect_fail "missing upstream file without a deleted row fails" "b/extra.md: upstream file is missing and has no deleted row"
refresh --record fix vendor/fix/b/extra.md "not needed here" >/dev/null || bad "record deletion failed"
expect_pass "recorded deletion passes"

printf 'local addition\n' >"$v/a/local.md"
expect_fail "unrecorded added file fails" "a/local.md: not in upstream and has no local-changes row"
refresh --record fix vendor/fix/a/local.md "local addition" >/dev/null || bad "record addition failed"
expect_pass "recorded addition passes"

sed -i.bak 's/^Bravo skill\.$/Bravo skill, improved./' "$v/b/SKILL.md" && rm "$v/b/SKILL.md.bak"
refresh --record fix vendor/fix/b/SKILL.md "wording" >/dev/null || bad "record b failed"
sed -i.bak 's/^Alpha skill\.$/Alpha skill, local./' "$v/a/SKILL.md" && rm "$v/a/SKILL.md.bak"
refresh --record fix vendor/fix/a/SKILL.md "local alpha" >/dev/null || bad "record a failed"
expect_pass "five recorded changes pass"

# Re-recording a file that matches upstream removes its row.
cp "$v/a/SKILL.md" "$t/a.keep"
git -C "$up" show v1:skills/a/SKILL.md >"$v/a/SKILL.md"
refresh --record fix vendor/fix/a/SKILL.md "reverted" >/dev/null || bad "record revert failed"
grep -q '^a/SKILL.md' "$v/local-changes.tsv" && bad "reverted row kept"
expect_pass "recording a reverted file removes its row"
cp "$t/a.keep" "$v/a/SKILL.md"
refresh --record fix vendor/fix/a/SKILL.md "local alpha" >/dev/null || bad "re-record a failed"

# --- patch names, empty files, retiring an addition, failed re-record ------------------
mkdir -p "$v/a/notes"
printf 'nested\n' >"$v/a/notes/new.md"
printf 'flat\n' >"$v/a/notes__new.md"
refresh --record fix vendor/fix/a/notes/new.md "nested" >/dev/null || bad "record nested failed"
refresh --record fix vendor/fix/a/notes__new.md "flat" >/dev/null || bad "record flat failed"
p1=$(awk -F '\t' '$1 == "a/notes/new.md" { print $4 }' "$v/local-changes.tsv")
p2=$(awk -F '\t' '$1 == "a/notes__new.md" { print $4 }' "$v/local-changes.tsv")
[ -n "$p1" ] && [ -n "$p2" ] && [ "$p1" != "$p2" ] && reverses "$p1" && reverses "$p2" || bad "nested and flat paths share or break a patch: $p1 $p2"
ok "a nested path and its formerly colliding flat path get distinct reversible patches"
cp "$v/local-changes.tsv" "$t/rows.keep"
awk -F '\t' -v OFS='\t' -v p="$p1" '$1 == "a/notes__new.md" { $4 = p } { print }' "$t/rows.keep" >"$v/local-changes.tsv"
expect_fail "a patch shared by two rows fails" "is shared with another row"
cp "$t/rows.keep" "$v/local-changes.tsv"

rm "$v/a/notes/new.md" "$v/a/notes__new.md" && rmdir "$v/a/notes"
refresh --record fix vendor/fix/a/notes/new.md "gone" >/dev/null || bad "retiring a removed addition failed"
refresh --record fix vendor/fix/a/notes__new.md "gone" >/dev/null || bad "retiring a removed addition failed"
grep -q 'notes/new.md\|notes__new.md' "$v/local-changes.tsv" && bad "retired addition rows kept"
[ ! -e "$v/patches/$p1" ] && [ ! -e "$v/patches/$p2" ] || bad "retired addition patches kept"
if refresh --record fix vendor/fix/a/never.md "x" >/dev/null; then bad "unknown absent path accepted"; fi
expect_pass "removed additions are retired and an unknown absent path still fails"

: >"$v/a/empty-new.md"
refresh --record fix vendor/fix/a/empty-new.md "empty addition" >/dev/null || bad "record empty addition failed"
rm "$v/b/empty.md"
refresh --record fix vendor/fix/b/empty.md "empty deletion" >/dev/null || bad "record empty deletion failed"
reverses "$(awk -F '\t' '$1 == "a/empty-new.md" { print $4 }' "$v/local-changes.tsv")" &&
  reverses "$(awk -F '\t' '$1 == "b/empty.md" { print $4 }' "$v/local-changes.tsv")" || bad "empty-file patches do not reverse"
expect_pass "empty additions and deletions are recorded with reversible patches"

before=$(snap)
cp "$v/a/notes.md" "$t/notes.keep2"
printf 'bin\000ary\n' >"$v/a/notes.md"
if refresh --record fix vendor/fix/a/notes.md "binary" >/dev/null 2>&1; then bad "binary record accepted"; fi
cp "$t/notes.keep2" "$v/a/notes.md"
[ "$(snap)" = "$before" ] || bad "a failed re-record changed the existing row or patch"
ok "a failed re-record leaves the existing row and patch byte-identical"

before=$(snap)
printf 'unrecorded\n' >"$v/b/new.md"
echo "second edit" >>"$v/a/local.md"
if out=$(refresh fix 2>&1); then bad "refresh over unrecorded state succeeded"; fi
grep -qF "b/new.md" <<<"$out" && grep -qF "a/local.md" <<<"$out" || bad "refusal did not name both paths: $out"
rm "$v/b/new.md"
sed -i.bak '$d' "$v/a/local.md" && rm "$v/a/local.md.bak"
[ "$(snap)" = "$before" ] || bad "refused refresh changed the source"
ok "refresh refuses unrecorded additions and second edits, naming both, changing nothing"

# --- seam 11: refresh across two versions -------------------------------------------
# v2: notes change elsewhere (reapplies), b's wording lands upstream (already
# upstream), a's line changes upstream too (fails).
{ echo "v2 header 1"; echo "v2 header 2"; for i in $(seq 1 30); do if [ "$i" = 15 ]; then echo "notes line 15 (v2)"; else echo "notes line $i"; fi; done; } >"$up/skills/a/notes.md"
printf -- '---\nname: b\n---\nBravo skill, improved.\n' >"$up/skills/b/SKILL.md"
printf -- '---\nname: a\n---\nAlpha skill, v2.\n' >"$up/skills/a/SKILL.md"
git -C "$up" add -A
git -C "$up" -c user.name=t -c user.email=t@t commit -qm v2
git -C "$up" tag v2

if out=$(refresh fix --tag v2); then bad "refresh with a conflicting row should exit 1"; fi
for line in "reapplied: a/notes.md" "reapplied: b/extra.md" "reapplied: a/local.md" "already upstream: b/SKILL.md" "failed: a/SKILL.md"; do
  grep -qF -- "$line" <<<"$out" || bad "refresh output lacks '$line': $out"
done
ok "refresh reports every prior row as reapplied, already upstream or failed"
[ "$(cat "$v/upstream.sha256")" = "$(clean_manifest v2)" ] || bad "manifest after refresh differs from a clean v2 export"
ok "manifest after refresh matches an independent clean v2 export despite local edits"
grep -q '^tag v2$' "$v/source.conf" || bad "tag not updated"
[ ! -e "$v/patches/b%2FSKILL.md.patch" ] || bad "already-upstream patch kept"
expect_fail "failed row keeps check red" "a/SKILL.md"
before=$(snap)
if refresh fix --tag v2 >/dev/null 2>&1; then bad "retrying after a conflict succeeded"; fi
[ "$(snap)" = "$before" ] || bad "retrying after a conflict changed the source"
ok "retrying the same tag after a conflict is refused, keeping the row and patch"

# Resolve the failed row by hand: retire it.
git -C "$up" show v2:skills/a/SKILL.md >"$v/a/SKILL.md"
refresh --record fix vendor/fix/a/SKILL.md "retired after v2" >/dev/null || bad "retire failed"
expect_pass "check passes after the failed row is retired"
grep -q 'notes line 15 (v2)' "$v/a/notes.md" && grep -q 'notes line 2 (local)' "$v/a/notes.md" || bad "notes lost a change"
ok "reapplied file carries both upstream and local changes"
expected=$(printf 'diff --git a/vendor/fix/a/notes.md b/vendor/fix/a/notes.md\n'; diff -u --label a/vendor/fix/a/notes.md --label b/vendor/fix/a/notes.md <(git -C "$up" show v2:skills/a/notes.md) "$v/a/notes.md" || true)
[ "$(cat "$v/patches/a%2Fnotes.md.patch")" = "$expected" ] || bad "reapplied patch was not remade against the v2 export"
ok "a reapplied patch is remade against the new clean export"

# --- a failing refresh publishes nothing ---------------------------------------------
git -C "$up" checkout -q -b v3line v2
echo "v3 change" >>"$up/skills/b/SKILL.md"
git -C "$up" rm -q LICENSE
git -C "$up" -c user.name=t -c user.email=t@t commit -qam v3
git -C "$up" tag v3
before=$(snap)
if out=$(refresh fix --tag v3); then bad "refresh without the configured notice succeeded"; fi
grep -qF "no notice LICENSE" <<<"$out" || bad "missing notice not named: $out"
[ "$(snap)" = "$before" ] || bad "a failed refresh changed the source"
ok "a refresh missing a configured notice fails before publishing anything"

git -C "$up" checkout -q -b symline v2
ln -s SKILL.md "$up/skills/a/alias.md"
git -C "$up" add -A
git -C "$up" -c user.name=t -c user.email=t@t commit -qm sym
git -C "$up" tag vsym
if out=$(refresh fix --tag vsym); then bad "refresh with an upstream symlink succeeded"; fi
grep -qF "contains symlinks" <<<"$out" || bad "upstream symlink not named: $out"
[ "$(snap)" = "$before" ] || bad "a refused symlink refresh changed the source"
ok "a refresh whose upstream payload has symlinks fails before publishing anything"

echo "test-check-vendor: $pass passed"
