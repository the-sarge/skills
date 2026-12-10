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
snapdir() { (cd "$1" && find . -print | LC_ALL=C sort && find . -type f -exec cksum {} \; | LC_ALL=C sort); }
snap() { snapdir "$v"; }
reverses() { git -C "$repo" apply --reverse --check "$v/patches/$1" 2>/dev/null; }
refresh() { "$repo/scripts/vendor-refresh.sh" "$@" 2>&1; }
commit_all() { git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "${1:-step}"; }
record() { refresh --record fix "$@" >/dev/null && commit_all "record $1"; }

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
if refresh fix >/dev/null; then bad "refresh of an uncommitted scaffold succeeded"; fi
printf '*.ignored\n' >"$repo/.gitignore"
commit_all scaffold
printf 'keep me\n' >"$v/sentinel.ignored"
if out=$(refresh fix); then bad "first import over an ignored file succeeded"; fi
grep -qF "vendor/fix/sentinel.ignored" <<<"$out" && [ "$(cat "$v/sentinel.ignored")" = "keep me" ] || bad "ignored file not named or not preserved: $out"
rm "$v/sentinel.ignored"
ok "first import refuses while an ignored file would be lost"
refresh fix >/dev/null || bad "initial refresh failed"
commit_all import
git -C "$repo" rm -q vendor/fix/upstream.sha256 && commit_all "manifest removed, no rows"
before=$(snap)
if refresh fix >/dev/null 2>&1; then bad "refresh of a pinned source without a manifest or rows succeeded"; fi
[ "$(snap)" = "$before" ] || bad "refused refresh changed the source"
git -C "$repo" checkout -q HEAD~1 -- vendor/fix/upstream.sha256 && commit_all "manifest restored"
ok "a pinned source with no rows and no manifest is refused, not treated as a first import"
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
expect_fail "a directory in place of a notice fails" "notice NOTICES/fix.LICENSE is missing, empty, a symlink, or not a regular file"
rm -rf "$v/NOTICES/fix.LICENSE" && ln -s "$t/notice" "$v/NOTICES/fix.LICENSE"
expect_fail "a symlinked notice fails" "notice NOTICES/fix.LICENSE is missing, empty, a symlink"
rm "$v/NOTICES/fix.LICENSE" && : >"$v/NOTICES/fix.LICENSE"
expect_fail "an empty notice fails" "notice NOTICES/fix.LICENSE is missing, empty"
mv "$t/notice" "$v/NOTICES/fix.LICENSE"

ln -s SKILL.md "$v/a/link.md"
expect_fail "a payload symlink fails" "a/link.md: symlinks are not supported"
rm "$v/a/link.md"

# --- seam 10: unrecorded and lost changes -----------------------------------------
sed -i.bak 's/notes line 2$/notes line 2 (local)/' "$v/a/notes.md" && rm "$v/a/notes.md.bak"
expect_fail "unrecorded edit fails" "a/notes.md: differs from upstream and has no local-changes row"

sed -i.bak 's/notes line 28$/notes line 28 (local)/' "$v/a/notes.md" && rm "$v/a/notes.md.bak"
record vendor/fix/a/notes.md "two local notes" || bad "record failed"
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
record vendor/fix/b/extra.md "not needed here" || bad "record deletion failed"
expect_pass "recorded deletion passes"

printf 'local addition\n' >"$v/a/local.md"
expect_fail "unrecorded added file fails" "a/local.md: not in upstream and has no local-changes row"
record vendor/fix/a/local.md "local addition" || bad "record addition failed"
expect_pass "recorded addition passes"

sed -i.bak 's/^Bravo skill\.$/Bravo skill, improved./' "$v/b/SKILL.md" && rm "$v/b/SKILL.md.bak"
record vendor/fix/b/SKILL.md "wording" || bad "record b failed"
sed -i.bak 's/^Alpha skill\.$/Alpha skill, local./' "$v/a/SKILL.md" && rm "$v/a/SKILL.md.bak"
record vendor/fix/a/SKILL.md "local alpha" || bad "record a failed"
expect_pass "five recorded changes pass"

# Re-recording a file that matches upstream removes its row.
cp "$v/a/SKILL.md" "$t/a.keep"
git -C "$up" show v1:skills/a/SKILL.md >"$v/a/SKILL.md"
record vendor/fix/a/SKILL.md "reverted" || bad "record revert failed"
grep -q '^a/SKILL.md' "$v/local-changes.tsv" && bad "reverted row kept"
expect_pass "recording a reverted file removes its row"
cp "$t/a.keep" "$v/a/SKILL.md"
record vendor/fix/a/SKILL.md "local alpha" || bad "re-record a failed"

# --- patch names, empty files, retiring an addition, failed re-record ------------------
mkdir -p "$v/a/notes"
printf 'nested\n' >"$v/a/notes/new.md"
record vendor/fix/a/notes/new.md "nested" || bad "record nested failed"
printf 'flat\n' >"$v/a/notes__new.md"
record vendor/fix/a/notes__new.md "flat" || bad "record flat failed"
p1=$(awk -F '\t' '$1 == "a/notes/new.md" { print $4 }' "$v/local-changes.tsv")
p2=$(awk -F '\t' '$1 == "a/notes__new.md" { print $4 }' "$v/local-changes.tsv")
[ -n "$p1" ] && [ -n "$p2" ] && [ "$p1" != "$p2" ] && reverses "$p1" && reverses "$p2" || bad "nested and flat paths share or break a patch: $p1 $p2"
ok "a nested path and its formerly colliding flat path get distinct reversible patches"
cp "$v/local-changes.tsv" "$t/rows.keep"
awk -F '\t' -v OFS='\t' -v p="$p1" '$1 == "a/notes__new.md" { $4 = p } { print }' "$t/rows.keep" >"$v/local-changes.tsv"
expect_fail "a patch shared by two rows fails" "is shared with another row"
cp "$t/rows.keep" "$v/local-changes.tsv"

rm "$v/a/notes/new.md" && rmdir "$v/a/notes"
record vendor/fix/a/notes/new.md "gone" || bad "retiring a removed addition failed"
rm "$v/a/notes__new.md"
record vendor/fix/a/notes__new.md "gone" || bad "retiring a removed addition failed"
grep -q 'notes/new.md\|notes__new.md' "$v/local-changes.tsv" && bad "retired addition rows kept"
[ ! -e "$v/patches/$p1" ] && [ ! -e "$v/patches/$p2" ] || bad "retired addition patches kept"
if refresh --record fix vendor/fix/a/never.md "x" >/dev/null; then bad "unknown absent path accepted"; fi
expect_pass "removed additions are retired and an unknown absent path still fails"

: >"$v/a/empty-new.md"
record vendor/fix/a/empty-new.md "empty addition" || bad "record empty addition failed"
rm "$v/b/empty.md"
record vendor/fix/b/empty.md "empty deletion" || bad "record empty deletion failed"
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
if out=$(refresh fix 2>&1); then bad "refresh over uncommitted state succeeded"; fi
grep -qF "vendor/fix/b/new.md" <<<"$out" && grep -qF "vendor/fix/a/local.md" <<<"$out" && grep -qF "commit or discard" <<<"$out" || bad "refusal did not name both paths: $out"
if out=$(refresh --record fix vendor/fix/a/local.md "x"); then bad "record with another uncommitted path succeeded"; fi
grep -qF "vendor/fix/b/new.md" <<<"$out" || bad "record refusal did not name the other path: $out"
rm "$v/b/new.md"
sed -i.bak '$d' "$v/a/local.md" && rm "$v/a/local.md.bak"
[ "$(snap)" = "$before" ] || bad "refused refresh changed the source"
ok "refresh and record refuse uncommitted state, naming it, changing nothing"

printf 'unrecorded\n' >"$v/b/new.md"
commit_all "unrecorded but committed"
before=$(snap)
if out=$(refresh fix 2>&1); then bad "refresh over committed unrecorded state succeeded"; fi
grep -qF "b/new.md: not in upstream and has no local-changes row" <<<"$out" || bad "check refusal did not name the file: $out"
[ "$(snap)" = "$before" ] || bad "refused refresh changed the source"
git -C "$repo" rm -q vendor/fix/b/new.md && commit_all "drop unrecorded"
ok "refresh refuses committed but unrecorded state through check-vendor"

git -C "$repo" rm -q vendor/fix/upstream.sha256 && commit_all "manifest removed"
before=$(snap)
if refresh fix >/dev/null 2>&1; then bad "refresh of a pinned source without a manifest succeeded"; fi
[ "$(snap)" = "$before" ] || bad "refused refresh changed the source"
git -C "$repo" checkout -q HEAD~1 -- vendor/fix/upstream.sha256 && commit_all "manifest restored"
ok "a pinned source without its manifest is refused, not treated as a first import"

pa=$(awk -F '\t' '$1 == "a/local.md" { print $4 }' "$v/local-changes.tsv")
pn=$(awk -F '\t' '$1 == "a/notes.md" { print $4 }' "$v/local-changes.tsv")
printf 'not a patch\n' >"$v/patches/$pa"
expect_fail "a corrupt patch fails" "a/local.md: patch patches/$pa does not touch exactly this path"
cp "$v/patches/$pn" "$v/patches/$pa"
expect_fail "another path's patch fails" "a/local.md: patch patches/$pa does not touch exactly this path"
git -C "$repo" checkout -q -- "vendor/fix/patches/$pa"
sed 's/^+notes line 2 (local)$/+notes line 2 (LOCAL)/' "$v/patches/$pn" >"$t/p" && cp "$t/p" "$v/patches/$pn"
expect_fail "a patch that no longer matches the local file fails" "a/notes.md: patch patches/$pn does not reverse the local file"
git -C "$repo" checkout -q -- "vendor/fix/patches/$pn"
git -C "$up" show v1:skills/a/notes.md | sed 's/^notes line 5$/notes line 5 (elsewhere)/' >"$t/x"
{ printf 'diff --git a/vendor/fix/a/notes.md b/vendor/fix/a/notes.md\n'; diff -u --label a/vendor/fix/a/notes.md --label b/vendor/fix/a/notes.md "$t/x" "$v/a/notes.md" || true; } >"$v/patches/$pn"
expect_fail "a patch that reverses to other bytes fails" "a/notes.md: reversing patches/$pn does not restore the upstream file"
git -C "$repo" checkout -q -- "vendor/fix/patches/$pn"
expect_pass "every recorded patch reverses to the upstream bytes"
cp -R "$v" "$repo/vendor/fix2"
for f in "$repo/vendor/fix2/patches"/*; do sed 's|vendor/fix/|vendor/fix2/|g' "$f" >"$t/p2" && cp "$t/p2" "$f"; done
out=$("$repo/scripts/check-vendor.sh" 2>&1) || bad "two valid sources with recorded changes fail together: $out"
grep -qF "ok (2 source(s))" <<<"$out" || bad "two sources not both checked: $out"
rm -r "$repo/vendor/fix2"
ok "two sources with recorded changes pass when checked in one call"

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
commit_all "refresh to v2"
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
record vendor/fix/a/SKILL.md "retired after v2" || bad "retire failed"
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

git -C "$up" checkout -q -b emptyline v2
: >"$up/LICENSE"
git -C "$up" -c user.name=t -c user.email=t@t commit -qam empty
git -C "$up" tag vempty
if out=$(refresh fix --tag vempty); then bad "refresh with an empty license succeeded"; fi
grep -qF "or it is empty or a symlink" <<<"$out" || bad "empty license not named: $out"
[ "$(snap)" = "$before" ] || bad "a refused empty-license refresh changed the source"
ok "a refresh whose upstream license is empty fails before publishing anything"

# --- injected failures: download and publication ---------------------------------------
mkdir -p "$t/shim-tar" "$t/shim-cp"
printf '#!/bin/sh\n"%s" "$@"\nexit 1\n' "$(command -v tar)" >"$t/shim-tar/tar"
printf '#!/bin/sh\nif [ "$#" -eq 3 ] && [ "$3" = "$FAIL_DEST" ]; then echo "cp: injected failure" >&2; exit 1; fi\nexec "%s" "$@"\n' "$(command -v cp)" >"$t/shim-cp/cp"
chmod +x "$t/shim-tar/tar" "$t/shim-cp/cp"
if out=$(PATH="$t/shim-tar:$PATH" refresh fix); then bad "refresh with a failing extraction succeeded"; fi
grep -qF "cannot export" <<<"$out" || bad "extraction failure not named: $out"
[ "$(snap)" = "$before" ] || bad "a failed extraction changed the source"
ok "a failed download or extraction fails the refresh before publishing anything"
if out=$(FAIL_DEST=$(cd "$v" && pwd -P) PATH="$t/shim-cp:$PATH" refresh fix); then bad "refresh with a failing publication succeeded"; fi
cmd=$(sed -n 's/.*restore it with: //p' <<<"$out")
[ -n "$cmd" ] || bad "publication failure gave no restore command: $out"
eval "$cmd"
[ "$(snap)" = "$before" ] || bad "the printed restore command did not bring back the committed source"
ok "a failed publication prints a Git command that restores the committed source exactly"

# --- malformed rows touch nothing outside scratch ---------------------------------------
cp "$v/local-changes.tsv" "$t/rows.keep3"
up30=$(for _ in $(seq 1 30); do printf '../'; done)
esc="a/${up30}${t#/}/x-escape/f.md"    # reaches / from any scratch depth, then names a folder in $t
printf '%s\tadded\t-\ta%%2Flocal.md.patch\tbad\n' "$esc" >>"$v/local-changes.tsv"
if out=$(check); then bad "an escaping row path passed"; fi
grep -qF "row path must be a file inside a vendored skill folder" <<<"$out" || bad "escaping row path not named: $out"
[ ! -e "$t/x-escape" ] || bad "check-vendor wrote outside its scratch folder"
cp "$t/rows.keep3" "$v/local-changes.tsv"
ok "a row path that leaves the source is rejected before any file operation"
awk -F '\t' -v OFS='\t' '$1 == "a/local.md" { $4 = "../a/SKILL.md" } { print }' "$t/rows.keep3" >"$v/local-changes.tsv"
commit_all "bad patch name"
expect_fail "a patch name with a path fails" "a/local.md: patch name ../a/SKILL.md must be a plain file name"
before=$(snap)
if out=$(refresh --record fix vendor/fix/a/local.md "x"); then bad "record over a bad patch name succeeded"; fi
grep -qF "is not a plain file name" <<<"$out" || bad "bad patch name not named: $out"
[ "$(snap)" = "$before" ] || bad "record over a bad patch name changed the source"
cp "$t/rows.keep3" "$v/local-changes.tsv" && commit_all "patch name restored"
ok "record refuses a stored patch name outside patches/, leaving the row and files intact"

pa=$(awk -F '\t' '$1 == "a/local.md" { print $4 }' "$v/local-changes.tsv")
printf 'diff --git a/vendor/fix/a/other.md b/vendor/fix/a/local.md\nsimilarity index 100%%\nrename from vendor/fix/a/other.md\nrename to vendor/fix/a/local.md\n' >"$v/patches/$pa"
if out=$(check); then bad "a renaming patch passed"; fi
grep -qF "a/local.md: " <<<"$out" && grep -qF "patches/$pa" <<<"$out" || bad "renaming patch not named: $out"
git -C "$repo" checkout -q -- "vendor/fix/patches/$pa"
printf 'diff --git a/elsewhere/x.md b/vendor/fix/a/local.md\nsimilarity index 100%%\nrename from elsewhere/x.md\nrename to vendor/fix/a/local.md\n' >"$v/patches/$pa"
if out=$(check); then bad "a patch renaming from outside the source passed"; fi
grep -qF "a/local.md: " <<<"$out" && grep -qF "patches/$pa" <<<"$out" || bad "outside rename not named: $out"
git -C "$repo" checkout -q -- "vendor/fix/patches/$pa"
expect_pass "a renaming patch fails and the valid addition passes again"

mkdir -p "$t/away" && cp -R "$v/patches" "$t/away/patches"
git -C "$repo" rm -q -r vendor/fix/patches && ln -s "$t/away/patches" "$v/patches" && commit_all "patches as a symlink"
expect_fail "a symlinked patches folder fails" "patches: symlinks are not supported in a vendored source"
away=$(snapdir "$t/away")
if out=$(refresh --record fix vendor/fix/a/local.md "x"); then bad "record through a symlinked patches folder succeeded"; fi
grep -qF "holds symlinks" <<<"$out" || bad "symlinked patches folder not named: $out"
[ "$(snapdir "$t/away")" = "$away" ] || bad "record wrote through the symlinked patches folder"
git -C "$repo" rm -q vendor/fix/patches && cp -R "$t/away/patches" "$v/patches" && commit_all "patches restored"
ok "record refuses a symlinked patches folder and writes nothing through it"

# --- upstream paths through symlinks ---------------------------------------------------
git -C "$up" checkout -q -b linkline v2
git -C "$up" mv skills real
ln -s real "$up/skills"
git -C "$up" add -A
git -C "$up" -c user.name=t -c user.email=t@t commit -qm linked
git -C "$up" tag vlinked
before=$(snap)
if out=$(refresh fix --tag vlinked); then bad "refresh through a symlinked upstream folder succeeded"; fi
grep -qF "passes through a symlink" <<<"$out" || bad "symlinked ancestor not named: $out"
[ "$(snap)" = "$before" ] || bad "a refused symlink-ancestor refresh changed the source"
ok "an upstream skill path through a symlinked folder fails before publishing anything"

# --- printed restore command from a checkout with an apostrophe -----------------------------
apos="$t/it's repo"
cp -R "$repo" "$apos"
av="$apos/vendor/fix"
before=$(snapdir "$av")
if out=$(FAIL_DEST=$(cd "$av" && pwd -P) PATH="$t/shim-cp:$PATH" "$apos/scripts/vendor-refresh.sh" fix 2>&1); then bad "injected publication failure succeeded"; fi
cmd=$(sed -n 's/.*restore it with: //p' <<<"$out")
eval "$cmd" || bad "the printed restore command failed: $cmd"
[ "$(snapdir "$av")" = "$before" ] || bad "restore from an apostrophe path did not bring back the source"
ok "the printed restore command works from a checkout path with an apostrophe"

# --- an unexpected copy error aborts before publishing ------------------------------------
printf '#!/bin/sh\ncase "$3" in *"$FAIL_SUFFIX") printf partial >"$3"; echo "cp: injected failure" >&2; exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v cp)" >"$t/shim-cp/cp2"
mkdir -p "$t/shim-cp2" && mv "$t/shim-cp/cp2" "$t/shim-cp2/cp" && chmod +x "$t/shim-cp2/cp"
before=$(snap)
if out=$(FAIL_SUFFIX=/vendor/fix/a/local.md PATH="$t/shim-cp2:$PATH" refresh fix); then bad "refresh with a failing copy succeeded"; fi
grep -qF "cannot copy a/local.md into the candidate" <<<"$out" || bad "copy failure not named: $out"
grep -qF "now at" <<<"$out" && bad "refresh published after a copy failure: $out"
[ "$(snap)" = "$before" ] || bad "a copy failure changed the source"
ok "an unexpected copy error aborts the refresh before publishing anything"

# --- a blocked addition is a failed row, not an abort --------------------------------------
mkdir -p "$v/a/sub"
printf 'sub addition\n' >"$v/a/sub/new.md"
record vendor/fix/a/sub/new.md "sub addition" || bad "record sub addition failed"
git -C "$up" checkout -q -b blockline v2
printf 'upstream file where a folder was\n' >"$up/skills/a/sub"
git -C "$up" add -A
git -C "$up" -c user.name=t -c user.email=t@t commit -qm block
git -C "$up" tag vblock
if out=$(refresh fix --tag vblock); then bad "refresh with a blocked addition should exit 1"; fi
grep -qF "failed: a/sub/new.md" <<<"$out" && grep -qF "reapplied: a/local.md" <<<"$out" && grep -qF "now at vblock" <<<"$out" || bad "blocked addition did not yield one outcome per row: $out"
ok "a recorded addition blocked by an upstream file is a failed row, and the other rows still report"

echo "test-check-vendor: $pass passed"
