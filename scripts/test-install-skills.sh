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
mkdir -p "$src/scripts" "$src/alpha" "$src/beta" "$src/_shared/scripts" "$src/_shared/ci-queue" \
  "$src/_releases/legacy-hold/alpha" "$src/docs" "$src/vendor/v/gamma"
cp "$here/install-skills.sh" "$src/scripts/"
# The shared mq helper keeps the executable bit of the checkout; the fixture commit records it.
cp -p "$here/../_shared/scripts/mq" "$src/_shared/scripts/"
cp -p "$here/../_shared/ci-queue/policy.sh" "$src/_shared/ci-queue/"
printf -- '---\nname: alpha\n---\n' >"$src/alpha/SKILL.md"
printf -- '---\nname: beta\n---\nSee [doc](../_shared/doc.md).\n' >"$src/beta/SKILL.md"
printf 'shared doc\n' >"$src/_shared/doc.md"
printf -- '---\nname: alpha\n---\nhold\n' >"$src/_releases/legacy-hold/alpha/SKILL.md"
printf 'docs\n' >"$src/docs/x.md"
printf -- '---\nname: gamma\n---\n' >"$src/vendor/v/gamma/SKILL.md"
# Reserved folders and hidden folders are never managed, even holding SKILL.md.
for d in docs scripts _releases vendor .hidden; do mkdir -p "$src/$d" && printf 'not a skill\n' >"$src/$d/SKILL.md"; done
git -C "$src" init -q
git -C "$src" add -A
git -C "$src" -c user.name=t -c user.email=t@t commit -qm fixture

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

# --- shared helper: mq runs through both roots --------------------------------------------------
if repo_mode=$(git -C "$here/.." ls-files -s -- _shared/scripts/mq 2>/dev/null) && [ -n "$repo_mode" ]; then
  [ "${repo_mode%% *}" = 100755 ] || bad "_shared/scripts/mq is tracked as ${repo_mode%% *}, not 100755"
fi
fixture_mode=$(git -C "$src" ls-tree HEAD -- _shared/scripts/mq)
[ "${fixture_mode%% *}" = 100755 ] || bad "_shared/scripts/mq is not executable in the fixture commit: $fixture_mode"
for root in "$HOME/.agents/skills" "$HOME/.claude/skills"; do
  out=$("$root/_shared/scripts/mq" --help 2>&1) || bad "mq --help failed through $root: $out"
  grep -qF 'usage: mq' <<<"$out" || bad "mq --help through $root printed no usage: $out"
  [ -f "$root/_shared/ci-queue/policy.sh" ] || bad "ci-queue/policy.sh does not arrive beside mq through $root"
done
ok "mq --help runs through both skill roots, with ci-queue/policy.sh beside it"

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

# --- seam 5: dangling links -----------------------------------------------------------------
fresh_home 5
run --apply >/dev/null
A="$HOME/.agents/skills" C="$HOME/.claude/skills"
ln -s "$src" "$t/src-alias"
ln -s "$src/nothere" "$t/dangle-alias"
ln -s "$src/oldskill" "$A/oldskill"                  # a retired skill's link
ln -s "$src/docs/gone" "$A/docs"                     # a bookmark named like a reserved folder
ln -s "$src/notes*" "$C/.notes*"                     # hidden, with a wildcard in its name
ln -s "$t/gone" "$A/elsewhere"                       # outside the checkout
ln -s "../../../elsewhere/gone" "$A/relelse"         # relative, outside the checkout
ln -s "../../../src/oldskill" "$A/relold"            # relative, into the checkout
ln -s "$t/src-alias/oldskill" "$A/aliasold"          # through an alias of the checkout
ln -s "$t/dangle-alias/x" "$A/viadangle"             # through an alias that itself dangles
ln -s "$(dirname "$src")/SRC/oldskill" "$A/caseold"  # a differently cased spelling
out=$(run) && bad "dangling links should be reported"
for n in "$A/oldskill" "$A/docs" "$C/.notes*" "$A/elsewhere" "$A/relelse" "$A/relold" "$A/aliasold" "$A/viadangle" "$A/caseold"; do
  line=$(grep -F -- "$n -> " <<<"$out" || true)
  grep -qF "is a dangling link; remove it" <<<"$line" || bad "check did not report $n: $out"
done
ln -s "$t/gone" "$A/alpha"$'\n'"retired"            # one line of its name matches a managed name
out=$(run) || true
grep -qF "$A/alpha"$'\n'"retired -> $t/gone is a dangling link" <<<"$out" || bad "a multiline name matching a managed name hid its dangling link: $out"
rm "$A/alpha"$'\n'"retired"
ok "check reports every dangling link in a root, whatever it points at and however it is spelled"
before=$(tree)
run --apply >/dev/null || true
[ "$(tree)" = "$before" ] || bad "apply without an adopt file removed a link"
printf 'oldskill\t%s\n.notes*\t%s\nelsewhere\t%s\n' "$src/oldskill" "$src/notes*" "$t/gone" >"$t/adopt5.tsv"
run --apply --adopt "$t/adopt5.tsv" >/dev/null || true
[ ! -L "$A/oldskill" ] && [ ! -L "$C/.notes*" ] && [ ! -L "$A/elsewhere" ] || bad "adopt-listed dangling links not removed"
[ -L "$A/docs" ] && [ -L "$A/relold" ] && [ -L "$A/caseold" ] || bad "an unlisted dangling link was removed"
ok "apply removes a dangling link only when the adopt file lists its name and exact target"
rm "$A/docs" "$C/.notes*" "$A/relelse" "$A/relold" "$A/aliasold" "$A/viadangle" "$A/caseold" 2>/dev/null || true

ln -s "$src/oldskill" "$A/oldskill"
ln -s "$src/oldskill" "$A/oldskill"$'\n'
printf 'oldskill\t%s\n' "$src/oldskill" >"$t/adopt5b.tsv"
run --apply --adopt "$t/adopt5b.tsv" >/dev/null || true
[ ! -L "$A/oldskill" ] && [ -L "$A/oldskill"$'\n' ] || bad "adopt row for a plain name did not act on exactly that name"
ok "an adopt row removes only the exactly named link, not one whose name adds a trailing newline"
ln -s "$src/oldskill" "$A/old"$'\t'"x"
printf 'old\tx\t%s\n' "$src/oldskill" >"$t/adopt5c.tsv"
run --apply --adopt "$t/adopt5c.tsv" >/dev/null || true
[ -L "$A/old"$'\t'"x" ] || bad "a name containing a tab was adopted from an ambiguous row"
ok "a link whose name the adopt file cannot represent unambiguously is never removed"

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
printf 'model = "x"\n' >"$HOME/.codex/config.toml"
out=$(run) || bad "check failed: $out"
grep -qF "config.toml mentions skills" <<<"$out" && bad "note without any skills entry: $out"
printf '\n[[skills.config]]\nname = "gamma"\nenabled = false\n' >>"$HOME/.codex/config.toml"
cfg=$(cksum <"$HOME/.codex/config.toml")
out=$(run) || bad "check failed: $out"
grep -qF "$HOME/.codex/config.toml mentions skills; check by hand" <<<"$out" || bad "no note for skills config: $out"
[ "$(cksum <"$HOME/.codex/config.toml")" = "$cfg" ] || bad "config changed"
ok "Codex config is not parsed: a skills entry produces a note to check by hand, and the file is untouched"

mkdir -p "$t/empty-codex"
ln -s "$src/beta" "$HOME/.codex/skills/beta"
out=$(CODEX_HOME="$t/empty-codex" run) && bad "duplicate in ~/.codex hidden by CODEX_HOME"
grep -qF "$HOME/.codex/skills/beta also exists" <<<"$out" && grep -qF "$HOME/.codex/config.toml mentions skills" <<<"$out" || bad "default Codex folder not inspected with CODEX_HOME set: $out"
rm "$HOME/.codex/skills/beta"
ok "the default Codex folder is inspected even when CODEX_HOME points elsewhere"

# --- seam 8: folded root and linked worktree ------------------------------------------------
fresh_home 8
dot="$t/dotfiles"
mkdir -p "$dot/agents/.agents/skills"
printf 'agents\n' >"$dot/agents/.agents/AGENTS.md"
git -C "$dot" init -q
git -C "$dot" add -A
git -C "$dot" -c user.name=t -c user.email=t@t commit -qm dot
ln -s "$dot/agents/.agents" "$HOME/.agents"
expect_problem "a root folded into dotfiles is reported" "$HOME/.agents/skills: $HOME/.agents is a symlink"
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

# --- aliases into ~/.codex/skills -------------------------------------------------------------
for alias in .codex .CODEX; do
  fresh_home "13$alias"
  mkdir -p "$HOME/.codex/skills/.system"
  ln -s "$alias" "$HOME/.agents"
  before=$(cd "$HOME/.codex" && find . | LC_ALL=C sort)
  out=$(CODEX_HOME="$t/other-codex" run --apply) || true
  [ "$(cd "$HOME/.codex" && find . | LC_ALL=C sort)" = "$before" ] || bad "apply wrote into the Codex skills folder through $alias"
  grep -qF "$HOME/.agents is a symlink" <<<"$out" || bad "alias $alias not diagnosed: $out"
done
ok "a root aliased to ~/.codex/skills, in any spelling and with CODEX_HOME elsewhere, is refused and left unchanged"

# --- a home inside a git work tree ---------------------------------------------------------------
fresh_home 16
git -C "$HOME" init -q
out=$(run --apply) && bad "a home inside a work tree should be reported"
grep -qF "$HOME/.agents/skills: it is inside the git work tree $HOME" <<<"$out" || bad "work tree not diagnosed: $out"
[ ! -e "$HOME/.agents" ] && [ ! -e "$HOME/.claude" ] || bad "apply wrote into a home inside a work tree"
ok "roots inside a git work tree are reported and not created"

# --- _shared is required ------------------------------------------------------------------------
nos="$t/noshared"
git clone -q "$src" "$nos"
fresh_home 17
"$nos/scripts/install-skills.sh" --apply >/dev/null || bad "clone with _shared failed"
mv "$nos/_shared" "$t/shared-away"
if out=$("$nos/scripts/install-skills.sh" 2>&1); then bad "check passed without _shared"; fi
grep -qF "_shared is not a folder" <<<"$out" || bad "missing _shared not named: $out"
fresh_home 18
if "$nos/scripts/install-skills.sh" --apply >/dev/null 2>&1; then bad "apply succeeded without _shared"; fi
[ ! -e "$HOME/.agents" ] && [ ! -e "$HOME/.claude" ] || bad "apply without _shared wrote to the home"
ok "a source without _shared fails check and refuses apply before any write"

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
grep -qF "$HOME/.agents is a symlink" <<<"$out" && grep -qF "$HOME/.agents/skills/alpha -> /old/alpha (expected $src/alpha)" <<<"$out" || bad "folded root hid entry drift: $out"
ok "a folded root still reports each entry's actual and expected target"

# --- a checkout path with punctuation -------------------------------------------------------
punct="$t/skills [staging]"
git clone -q "$src" "$punct"
fresh_home 19
echo "edit" >>"$punct/alpha/SKILL.md"
out=$("$punct/scripts/install-skills.sh" 2>&1) || true
grep -qF "local modifications under managed folders" <<<"$out" && grep -qF " M alpha/SKILL.md" <<<"$out" || bad "edit in a punctuated checkout not noted: $out"
out=$(GIT_LITERAL_PATHSPECS=1 "$punct/scripts/install-skills.sh" 2>&1) || true
grep -qF " M alpha/SKILL.md" <<<"$out" || bad "inherited literal-pathspec mode hid the edit: $out"
ok "a content edit is noted from a checkout path with brackets and a space"

# --- expect-ref ----------------------------------------------------------------------------
fresh_home 10
run --apply >/dev/null
expect_ok "--expect-ref HEAD passes" --expect-ref HEAD
expect_problem "--expect-ref on another commit is reported" "is not HEAD~0^" --expect-ref "HEAD~0^"

echo "test-install-skills: $pass passed"
