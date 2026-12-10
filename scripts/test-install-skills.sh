#!/usr/bin/env bash
# Tests for scripts/install-skills.sh against a fixture checkout and temporary
# homes. Offline; never touches the real home.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset CODEX_HOME
t=$(mktemp -d)
t=$(cd "$t" && pwd -P)
trap 'rm -rf "$t"' EXIT

pass=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*" >&2; exit 1; }

# --- fixture checkout -------------------------------------------------------------
src="$t/src"
mkdir -p "$src/scripts" "$src/alpha" "$src/beta" "$src/_shared" "$src/_releases/legacy-hold/alpha" \
  "$src/docs" "$src/vendor/v/gamma"
cp "$here/install-skills.sh" "$src/scripts/"
printf -- '---\nname: alpha\n---\n' >"$src/alpha/SKILL.md"
printf -- '---\nname: beta\n---\nSee [doc](../_shared/doc.md).\n' >"$src/beta/SKILL.md"
printf 'shared doc\n' >"$src/_shared/doc.md"
printf -- '---\nname: alpha\n---\nhold\n' >"$src/_releases/legacy-hold/alpha/SKILL.md"
printf 'docs\n' >"$src/docs/x.md"
printf -- '---\nname: gamma\n---\n' >"$src/vendor/v/gamma/SKILL.md"
# Reserved folders and hidden folders are never managed, even holding SKILL.md.
for d in docs scripts _releases vendor .hidden; do printf 'not a skill\n' >"$src/$d/SKILL.md" 2>/dev/null || { mkdir -p "$src/$d"; printf 'not a skill\n' >"$src/$d/SKILL.md"; }; done
# Skills that existed once and were removed: evidence for retired-link removal.
mkdir -p "$src/oldskill" "$src/oldtrail" "$src/vendor/v/oldvendor"
for d in oldskill oldtrail vendor/v/oldvendor; do printf 'old\n' >"$src/$d/SKILL.md"; done
git -C "$src" init -q
git -C "$src" add -A
git -C "$src" -c user.name=t -c user.email=t@t commit -qm fixture
git -C "$src" rm -q -r oldskill oldtrail vendor/v/oldvendor
git -C "$src" -c user.name=t -c user.email=t@t commit -qm "retire old skills"

managed_names="_shared alpha beta gamma"
target_of() { case "$1" in gamma) echo "$src/vendor/v/gamma" ;; *) echo "$src/$1" ;; esac; }

fresh_home() {
  HOME="$t/home-$1"
  export HOME
  mkdir -p "$HOME"
}
run() { "$src/scripts/install-skills.sh" "$@" 2>&1; }
expect_ok() { # NAME ARGS...
  local name=$1 out
  shift
  out=$(run "$@") || bad "$name: expected success, got: $out"
  ok "$name"
}
expect_problem() { # NAME PATTERN ARGS...
  local name=$1 pattern=$2 out
  shift 2
  if out=$(run "$@"); then bad "$name: expected exit 1, passed: $out"; fi
  grep -qF -- "$pattern" <<<"$out" || bad "$name: expected '$pattern' in: $out"
  ok "$name"
}
tree() { # listing of HOME with link targets, plus file contents
  (cd "$HOME" && find . -print | LC_ALL=C sort | while IFS= read -r p; do
    if [ -L "$p" ]; then echo "$p -> $(readlink "$p")"
    elif [ -f "$p" ]; then echo "$p = $(cat "$p")"
    else echo "$p/"; fi
  done)
}

# --- seam 1: fresh roots ----------------------------------------------------------
fresh_home 1
expect_ok "fresh --apply succeeds" --apply
for root in "$HOME/.agents/skills" "$HOME/.claude/skills"; do
  [ "$(cd "$root" && ls -A | LC_ALL=C sort | tr '\n' ' ')" = "$managed_names " ] || bad "unexpected entries in $root: $(ls -A "$root")"
  for n in $managed_names; do
    [ "$(readlink "$root/$n")" = "$(target_of "$n")" ] || bad "$root/$n has the wrong target"
  done
done
ok "fresh roots hold exactly the managed links with exact targets"
expect_ok "--check passes after a fresh install"

# --- seam 9: _shared resolves ------------------------------------------------------
[ "$(cat "$HOME/.claude/skills/beta/../_shared/doc.md")" = "shared doc" ] || bad "physical ../_shared does not resolve"
[ -f "$HOME/.claude/skills/_shared/doc.md" ] || bad "lexical ../_shared does not resolve"
ok "beta's ../_shared/ reference resolves physically and lexically"

# --- seam 2: wrong entries are reported with no writes -----------------------------
fresh_home 2
run --apply >/dev/null
mkdir -p "$t/snapshot/alpha" "$t/nodir"
printf 'snap\n' >"$t/snapshot/alpha/SKILL.md"
A="$HOME/.agents/skills" C="$HOME/.claude/skills"
ln -sfn "$t/snapshot/alpha" "$A/alpha"
ln -sfn "$src/_releases/legacy-hold/alpha" "$C/alpha"
ln -sfn "$src/alpha" "$A/beta"
ln -sfn ../../.agents/skills/gamma "$C/gamma"
rm "$A/gamma" && ln -s "$t/nodir" "$A/gamma"
before=$(tree)
out=$(run) && bad "check should fail with wrong entries"
for p in "$A/alpha -> $t/snapshot/alpha" "$C/alpha -> $src/_releases/legacy-hold/alpha" "$A/beta -> $src/alpha" \
  "$C/gamma -> ../../.agents/skills/gamma" "$A/gamma -> $t/nodir"; do
  grep -qF -- "$p" <<<"$out" || bad "check did not report '$p': $out"
done
[ "$(tree)" = "$before" ] || bad "--check wrote to the home"
ok "check reports outside pin, in-checkout hold, wrong live skill, two-hop alias and folder without SKILL.md, writing nothing"

# --- seam 3: authority --------------------------------------------------------------
fresh_home 3
A="$HOME/.agents/skills" C="$HOME/.claude/skills"
mkdir -p "$A" "$C/alpha" "$t/foreign" "$t/mygamma"
ln -s "$t/snapshot/alpha" "$A/alpha"
printf 'sentinel\n' >"$C/alpha/keep.txt"
ln -s "$t/foreign" "$A/beta"
ln -s "$src/beta/" "$C/beta"
ln -s "$t/mygamma" "$A/gamma"
adopt="$t/adopt.tsv"
printf '# reviewed prior targets\nalpha\t%s\n' "$t/snapshot/alpha" >"$adopt"
before=$(tree)
out=$(run --apply --adopt "$adopt") && bad "apply should still report conflicts"
# Only alpha's link and the newly created links may differ; every prior entry but alpha is identical.
changed=$(diff <(echo "$before") <(tree) | grep '^<' || true)
[ "$changed" = "< ./.agents/skills/alpha -> $t/snapshot/alpha" ] || bad "apply changed more than the adopted link: $changed"
[ "$(readlink "$A/alpha")" = "$src/alpha" ] || bad "adopt-listed link not replaced"
[ "$(cat "$C/alpha/keep.txt")" = sentinel ] || bad "real folder disturbed"
[ "$(readlink "$A/beta")" = "$t/foreign" ] || bad "foreign link replaced"
[ "$(readlink "$C/beta")" = "$src/beta/" ] || bad "unlisted manual checkout link replaced"
[ "$(readlink "$A/gamma")" = "$t/mygamma" ] || bad "user-repointed link replaced"
for p in "$C/alpha is a real folder" "$A/beta -> $t/foreign" "$C/beta -> $src/beta/" "$A/gamma -> $t/mygamma"; do
  grep -qF -- "$p" <<<"$out" || bad "apply did not report '$p': $out"
done
ok "apply replaces only the adopt-listed link and reports the rest untouched"

# --- seam 4: app entries --------------------------------------------------------------
fresh_home 4
mkdir -p "$HOME/.claude/skills/synced" "$HOME/.claude/skills/rex" "$HOME/.agents/skills/rex" "$HOME/.codex/skills/.system"
printf 'stub\n' >"$HOME/.claude/skills/rex/SKILL.md"
printf 'sys\n' >"$HOME/.codex/skills/.system/marker"
printf 'x' >"$HOME/.agents/skills/.DS_Store"
before=$(tree | grep -E 'synced|rex|\.system|DS_Store')
run >/dev/null || true
run --apply >/dev/null
run >/dev/null
[ "$(tree | grep -E 'synced|rex|\.system|DS_Store')" = "$before" ] || bad "app entries changed"
ok "app entries are untouched in every mode"

# --- seam 5: retired skills -------------------------------------------------------------
fresh_home 5
run --apply >/dev/null
A="$HOME/.agents/skills"
ln -s "$src/oldskill" "$A/oldskill"
ln -s "$src/vendor/v/oldvendor" "$HOME/.claude/skills/oldvendor"
ln -s "$src/oldtrail/" "$A/oldtrail"
ln -s "$src/notes" "$A/notes"          # bookmark to a checkout path that never held a skill
ln -s "$src/oldskill" "$A/renamed"     # a former skill, but under another name
ln -s "$t/gone" "$A/elsewhere"
expect_problem "check reports a dangling link to a retired skill" "$A/oldskill -> $src/oldskill is a dangling link to a retired skill"
out=$(run) || true
for keep in notes renamed elsewhere; do grep -qF "$A/$keep" <<<"$out" && bad "$keep reported: $out"; done
run --apply >/dev/null
[ ! -L "$A/oldskill" ] && [ ! -L "$HOME/.claude/skills/oldvendor" ] && [ ! -L "$A/oldtrail" ] || bad "retired links not removed"
for keep in notes renamed elsewhere; do [ -L "$A/$keep" ] || bad "$keep removed"; done
ok "apply removes only links whose target held that skill in history; bookmarks and renames stay"

# --- seam 6: duplicate managed names ------------------------------------------------------
dup="$t/dup"
git clone -q "$src" "$dup"
mkdir -p "$dup/vendor/w/alpha"
printf -- '---\nname: alpha\n---\n' >"$dup/vendor/w/alpha/SKILL.md"
fresh_home 6
if out=$("$dup/scripts/install-skills.sh" --apply 2>&1); then bad "duplicate names should fail"; fi
grep -qF "more than one managed folder named: alpha" <<<"$out" || bad "duplicate not named: $out"
[ ! -e "$HOME/.agents" ] && [ ! -e "$HOME/.claude" ] || bad "duplicate run wrote to the home"
ok "a duplicate managed name fails before any write"

# --- seam 7: Codex ---------------------------------------------------------------------------
fresh_home 7
run --apply >/dev/null
mkdir -p "$HOME/.codex/skills"
ln -s "$src/beta" "$HOME/.codex/skills/beta"
expect_problem "a managed name in ~/.codex/skills is reported" "$HOME/.codex/skills/beta also exists"
rm "$HOME/.codex/skills/beta"
cat >"$HOME/.codex/config.toml" <<EOF
model = "x"

[[skills.config]]
path = "$src/alpha/SKILL.md"
enabled = false

[[skills.config]]
name = "gamma"
enabled = false

[[skills.config]]
path = "/elsewhere/other/SKILL.md"
enabled = false

[agents]
x = 1
EOF
out=$(run) && bad "disables should be reported"
grep -qF "Codex disables $src/alpha/SKILL.md" <<<"$out" || bad "path disable not reported: $out"
grep -qF "Codex disables skill name gamma" <<<"$out" || bad "name disable not reported: $out"
grep -qF elsewhere <<<"$out" && bad "unmanaged disable reported"
ok "Codex disables by path and by name are reported, unmanaged ones ignored"
cat >>"$HOME/.codex/config.toml" <<EOF

[[skills.config]]
path = "$src/alpha/SKILL.md"
enabled = true

[[skills.config]]
name = "gamma"
enabled = true
EOF
expect_ok "a later matching enable clears the Codex reports"

# --- seam 8: folded root and linked worktree ------------------------------------------------
fresh_home 8
dot="$t/dotfiles"
mkdir -p "$dot/agents/.agents/skills"
printf 'agents\n' >"$dot/agents/.agents/AGENTS.md"
git -C "$dot" init -q
git -C "$dot" add -A
git -C "$dot" -c user.name=t -c user.email=t@t commit -qm dot
ln -s "$dot/agents/.agents" "$HOME/.agents"
expect_problem "a root folded into a git work tree is reported" "$HOME/.agents/skills: it is inside the git work tree"
run --apply >/dev/null || true
[ -z "$(git -C "$dot" status --porcelain)" ] || bad "apply wrote into the dotfiles work tree"
[ -L "$HOME/.claude/skills/alpha" ] || bad "apply did not install the unfolded root"
ok "apply skips the folded root and still installs the other"

git -C "$src" worktree add -q "$t/wt"
fresh_home 9
if out=$("$t/wt/scripts/install-skills.sh" --apply 2>&1); then bad "linked worktree accepted"; fi
grep -qF "is a linked worktree" <<<"$out" || bad "worktree refusal unclear: $out"
[ ! -e "$HOME/.claude" ] || bad "worktree run wrote to the home"
"$t/wt/scripts/install-skills.sh" --apply --source-override >/dev/null || bad "--source-override refused"
[ "$(readlink "$HOME/.claude/skills/alpha")" = "$t/wt/alpha" ] || bad "override did not install from the worktree"
ok "a linked worktree is refused as a source unless overridden"

# --- byte-exact link targets ---------------------------------------------------------------
fresh_home 11
run --apply >/dev/null
A="$HOME/.agents/skills"
rm "$A/alpha" && ln -s "$src/alpha"$'\n' "$A/alpha"
expect_problem "a target with a trailing newline is reported" "$A/alpha -> $src/alpha"
printf 'alpha\t%s\n' "$src/alpha" >"$t/adopt-nl.tsv"
run --apply --adopt "$t/adopt-nl.tsv" >/dev/null || true
got=$(readlink -n "$A/alpha" && printf x)
[ "${got%x}" = "$src/alpha"$'\n' ] || bad "adopt row for the newline-free target replaced a different link"
ok "an adopt row for the newline-free target leaves the newline target in place"

# --- read-only source status ----------------------------------------------------------------
fresh_home 12
run --apply >/dev/null
git -C "$src" status --porcelain >/dev/null
touch -t 202001010000 "$src/alpha/SKILL.md"
idx=$(cksum <"$src/.git/index")
run >/dev/null
[ "$(cksum <"$src/.git/index")" = "$idx" ] || bad "--check rewrote the source index"
touch "$src/alpha/SKILL.md"
ok "--check leaves the source index untouched"
echo "edit" >>"$src/beta/SKILL.md"
out=$(run) || true
grep -qF "local modifications under managed folders" <<<"$out" && grep -qF "beta/SKILL.md" <<<"$out" || bad "content edit not noted: $out"
git -C "$src" checkout -q -- beta/SKILL.md
ok "a content edit is still noted"

# --- Codex skills folder alias ----------------------------------------------------------------
fresh_home 13
mkdir -p "$HOME/.codex/skills/.system"
ln -s .codex "$HOME/.agents"
before=$(cd "$HOME/.codex" && find . | LC_ALL=C sort)
out=$(run --apply) || true
[ "$(cd "$HOME/.codex" && find . | LC_ALL=C sort)" = "$before" ] || bad "apply wrote into the Codex skills folder"
grep -qF "resolves into the Codex skills folder" <<<"$out" || bad "alias not diagnosed: $out"
ok "an install root aliased to ~/.codex/skills is refused and left unchanged"

# --- folded root: discovery overrides and per-entry drift -------------------------------------
fresh_home 14
dot="$t/dotfiles14"
mkdir -p "$dot/agents/.agents/skills"
ln -s /old/alpha "$dot/agents/.agents/skills/alpha"
git -C "$dot" init -q
git -C "$dot" add -A
git -C "$dot" -c user.name=t -c user.email=t@t commit -qm dot
ln -s "$dot/agents/.agents" "$HOME/.agents"
GIT_CEILING_DIRECTORIES="$dot/agents" run --apply >/dev/null || true
[ -z "$(git -C "$dot" status --porcelain)" ] || bad "apply wrote into the folded checkout under a discovery ceiling"
ok "a discovery ceiling does not hide a folded root from the write guard"
out=$(run) || true
grep -qF "is inside the git work tree" <<<"$out" && grep -qF "$HOME/.agents/skills/alpha -> /old/alpha (expected $src/alpha)" <<<"$out" || bad "folded root hid entry drift: $out"
ok "a folded root still reports each entry's actual and expected target"

# --- Codex config subset ------------------------------------------------------------------------
fresh_home 15
run --apply >/dev/null
mkdir -p "$HOME/.codex"
cat >"$HOME/.codex/config.toml" <<EOF
[[skills.config]] # header comment
path = "$src/alpha/SKILL.md" # inline comment
enabled = false

[[ skills.config ]]
name = 'gamma'
enabled = false

[[skills.config]]
name = "beta"
enabled = false

[[skills.config]]
name = "beta"
enabled = true # was false
EOF
cfg=$(cksum <"$HOME/.codex/config.toml")
out=$(run) && bad "disables should be reported"
grep -qF "Codex disables $src/alpha/SKILL.md" <<<"$out" || bad "commented header or inline comment hid a path disable: $out"
grep -qF "Codex disables skill name gamma" <<<"$out" || bad "literal-string name disable not reported: $out"
grep -qF "skill name beta" <<<"$out" && bad "a later enable with 'false' in its comment did not clear beta: $out"
[ "$(cksum <"$HOME/.codex/config.toml")" = "$cfg" ] || bad "config changed"
ok "Codex comments, literal strings and later enables are read correctly, config untouched"
printf '\n[skills]\nconfig = [{ name = "alpha", enabled = false }]\n' >>"$HOME/.codex/config.toml"
expect_problem "an unsupported skills configuration form is reported" "configures skills in a form this check does not read"

# --- expect-ref ----------------------------------------------------------------------------
fresh_home 10
run --apply >/dev/null
expect_ok "--expect-ref HEAD passes" --expect-ref HEAD
expect_problem "--expect-ref on another commit is reported" "is not HEAD~0^" --expect-ref "HEAD~0^"

echo "test-install-skills: $pass passed"
