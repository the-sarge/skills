#!/usr/bin/env bash
# Offline installer and Taskfile regressions. All downloads and caches are local fixtures.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
t="$(cd "$t" && pwd -P)"
fail() { echo "FAIL $*" >&2; exit 1; }
ok() { echo "ok   $*"; }

# Give the fixture release its own real archive and binary digests. Keep the actual
# download, unpacking, validation and publication code, with no test overrides in it.
digest() {
  if command -v sha256sum >/dev/null; then sha256sum <"$1"; else shasum -a 256 <"$1"; fi | cut -d' ' -f1
}
mkdir "$t/bin" "$t/pin" "$t/release"
stub() {
  printf '#!/bin/sh\necho "%s"\n' "$2" >"$1"
  chmod +x "$1"
}
stub "$t/bin/rg" 'ripgrep 16.0.0'
stub "$t/bin/yq" 'yq (https://github.com/mikefarah/yq/) version v4.54.3'
stub "$t/release/actionlint" 1.7.12
tar -czf "$t/release.tgz" -C "$t/release" actionlint
sed -e "s/^    al_sum=.*/    al_sum=$(digest "$t/release.tgz")/" \
    -e "s/^    al_bin=.*/    al_bin=$(digest "$t/release/actionlint")/" \
    "$here/ci-tools.sh" >"$t/ci-tools.sh"
cat >"$t/bin/curl" <<'EOF'
#!/bin/sh
echo download >>"$FIXTURE/downloads"
test -n "${ARCHIVE:-}" || exit 1
while test "$#" -gt 0 && test "$1" != -o; do shift; done
test "$#" -ge 2 && cp "$ARCHIVE" "$2"
EOF
chmod +x "$t/bin/curl"
export FIXTURE="$t"
unset ARCHIVE
# Whitelist utilities so even a system-wide actionlint cannot satisfy B.
tools="$t/bin"
for utility in bash perl uname mkdir rm mv cp chmod cut head mktemp tar gzip touch \
               git sed ln env task; do
  ln -s "$(command -v "$utility")" "$tools/$utility"
done
if command -v sha256sum >/dev/null; then
  ln -s "$(command -v sha256sum)" "$tools/sha256sum"
else
  ln -s "$(command -v shasum)" "$tools/shasum"
fi
install_tools() { PATH="$1" "$BASH" "$t/ci-tools.sh" install "$root"; }
resolve() {
  local prefix
  prefix="$("$BASH" "$t/ci-tools.sh" path "$root")"
  PATH="$prefix:$1" "$BASH" -c 'command -v actionlint && actionlint --version'
}

# A's --version probe runs B synchronously. A cannot return from the probe
# until B has published and exited. The alarm only breaks a deadlock.
root="$t/race"
cached="$root/actionlint-1.7.12/actionlint"
mkdir -p "$(dirname "$cached")"
stub "$cached" stale
cat >"$t/pin/actionlint" <<'EOF'
#!/usr/bin/env bash
set -eu
PATH="$FIXTURE/bin" ARCHIVE="$FIXTURE/release.tgz" \
  perl -e 'alarm 30; exec @ARGV or die $!' "$BASH" "$FIXTURE/ci-tools.sh" install "$FIXTURE/race" >"$FIXTURE/B.log" 2>&1
"$FIXTURE/race/actionlint-1.7.12/actionlint" --version >"$FIXTURE/published"
echo 1.7.12
EOF
chmod +x "$t/pin/actionlint"
install_tools "$t/pin:$tools" || { if test -f "$t/B.log"; then cat "$t/B.log" >&2; fi; fail 'installer A'; }
test "$(cat "$t/published")" = 1.7.12 || fail 'B did not publish before A resumed'
test "$(resolve "$tools")" = "$cached"$'\n1.7.12' || fail 'A removed the verified replacement from B'
test "$(resolve "$t/pin:$tools")" = "$cached"$'\n1.7.12' || fail 'A cannot use the verified pin'
ok 'concurrent installers with different PATHs retain the verified replacement'

rm -f "$t/downloads"
install_tools "$tools"
test ! -e "$t/downloads" || fail 'verified cache hit downloaded again'
ok 'verified cache works offline'

root="$t/offline"
dir="$root/actionlint-1.7.12"
mkdir -p "$dir"
stub "$t/pin/actionlint" 1.7.12
# Even a stale file claiming the right version must not serve as a PATH pin.
cat >"$dir/actionlint" <<'EOF'
#!/bin/sh
touch "$FIXTURE/stale-ran"
echo 1.7.12
EOF
chmod +x "$dir/actionlint"
search="$dir:$t/pin:$tools"
install_tools "$search" || fail 'cache first hid the offline pin'
test ! -e "$t/downloads" && test ! -e "$t/stale-ran" || fail 'downloaded or ran stale copy'
test "$(resolve "$search")" = "$t/pin/actionlint"$'\n1.7.12' || fail 'external pin still shadowed'
ok 'stale cache first on PATH gives way to the external pin offline'

mkdir "$t/wrong"
stub "$t/wrong/actionlint" 1.0.0
stub "$dir/actionlint" stale
if install_tools "$dir:$t/wrong:$t/pin:$tools"; then fail 'looked past an external shadow'; fi
test -s "$t/downloads" || fail 'expected download attempt with no usable fallback'
ok 'an earlier wrong external version prevents false success'

# A leftover in a later version directory will be swept during installation.
# Even when the whole prefix is on PATH it cannot count as an external pin.
prefix="$("$BASH" "$t/ci-tools.sh" path "$root")"
mkdir -p "$root/ripgrep-16.0.0"
cp "$t/pin/actionlint" "$root/ripgrep-16.0.0/actionlint"
if install_tools "$prefix:$tools"; then fail 'accepted a fallback removed by later cleanup'; fi
ok 'a stray file in a sibling cache directory cannot supply the pin'

mkdir "$t/alias"
# Exercise filesystem identity where case differences are aliases.
target="$dir/actionlint"
if test "$root/ActionLint-1.7.12/ActionLint" -ef "$target"; then
  target="$root/ActionLint-1.7.12/ActionLint"
fi
ln -s "$target" "$t/alias/actionlint"
rm -f "$t/downloads"
search="$dir:$t/alias:$t/pin:$tools"
install_tools "$search" || fail 'a link to the stale file hid the pin'
test ! -e "$t/downloads" && test "$(resolve "$search")" = "$t/pin/actionlint"$'\n1.7.12' || fail 'alias shadowed pin'
ok 'a symlink to the stale file gives way to the pin offline'

stub "$dir/actionlint" stale
# A link through a surviving hard link still shadows the later pin.
ln "$dir/actionlint" "$t/other"
ln -sf "$t/other" "$t/alias/actionlint"
if install_tools "$search"; then fail 'skipped a surviving hard link'; fi
rm -f "$t/downloads"
# shellcheck disable=SC2088 # Bash expands this when looking up the executable.
search='~/offline/actionlint-1.7.12:'"$t/pin:$tools"
HOME="$t" install_tools "$search" || fail 'Bash-expanded cache path hid the pin'
test ! -e "$t/downloads" && test "$(HOME="$t" resolve "$search")" = "$t/pin/actionlint"$'\n1.7.12' || fail 'tilde shadowed pin'
ok 'Bash-expanded stale directory gives way to the pin'

stub "$dir/actionlint" stale
chmod -x "$t/wrong/actionlint"
search="$dir:$t/wrong:$t/pin:$tools"
install_tools "$search" || fail 'non-executable file hid the pin'
test ! -e "$t/downloads" && test "$(resolve "$search")" = "$t/pin/actionlint"$'\n1.7.12' || fail 'non-executable shadow'
ok 'a non-executable file is skipped during offline lookup'

stub "$dir/actionlint" stale
stub "$t/wrong/actionlint" 1.7.12
echo 'exit 1' >>"$t/wrong/actionlint"
if install_tools "$dir:$t/wrong:$tools"; then fail 'a failed probe authorized a fallback'; fi
test -f "$dir/actionlint" || fail 'failed probe authorized stale removal'
ok 'matching output from a failed version probe cannot authorize removal'

# Unlike a stray file, the sibling's own binary survives the initial sweep.
# A symlink to it would be lost when the later ripgrep fallback removes rg.
stub "$root/ripgrep-16.0.0/rg" 1.7.12
ln -sf "$root/ripgrep-16.0.0/rg" "$t/alias/actionlint"
rm -f "$t/downloads"
if install_tools "$t/alias:$tools"; then fail 'accepted a pin owned by a later repair'; fi
test -s "$t/downloads" || fail 'expected to seek a stable actionlint release'
ok 'a link to a sibling managed binary cannot serve as an external pin'

# Pause A after Bash finds the stale entry. B either finishes removal or
# encounters A's lock and signals before waiting. The timeouts guard only
# against a broken fixture, never decide which ordering occurred.
root="$t/lookup"
dir="$root/actionlint-1.7.12"
mkdir -p "$dir" "$t/peer"
stub "$dir/actionlint" stale
rm -f "$t/downloads"
cat >"$t/pause-lookup" <<'EOF'
type() {
  local found event
  found="$(builtin type "$@")" || return 1
  if test "$found" = "$FIXTURE/lookup/actionlint-1.7.12/actionlint"; then
    echo found >&7
    read -r -t 30 event <&8 || exit 1
    echo "$event" >"$FIXTURE/ordering"
  fi
  printf '%s\n' "$found"
}
EOF
cat >"$t/peer/perl" <<'EOF'
#!/bin/sh
# Observe contention without replacing the installer's blocking flock.
if test -f /dev/stdin; then
  "$FIXTURE/bin/perl" -MFcntl=:flock -e '
    if (!flock(STDIN, LOCK_EX | LOCK_NB)) {
      die "unexpected lock error: $!" unless $!{EWOULDBLOCK};
      print "waiting\n";
    }
  ' >&8 || exit 1
fi
exec "$FIXTURE/bin/perl" "$@"
EOF
chmod +x "$t/peer/perl"
mkfifo "$t/start" "$t/resume"
(
  exec 7<>"$t/start" 8<>"$t/resume"
  (
    read -r -t 30 event <&7 && test "$event" = found || exit 1
    install_tools "$t/peer:$t/pin:$tools"
    echo finished >&8
  ) &
  peer=$!
  rc=0
  BASH_ENV="$t/pause-lookup" install_tools "$dir:$t/pin:$tools" || rc=$?
  wait "$peer" || fail 'peer repair failed'
  test -s "$t/ordering" || fail 'did not observe lookup and peer removal'
  test "$rc" = 0 && test ! -e "$t/downloads" || fail 'peer removal hid the offline pin'
)
for search in "$dir:$t/pin:$tools" "$t/peer:$t/pin:$tools"; do
  test "$(resolve "$search")" = "$t/pin/actionlint"$'\n1.7.12' || fail 'pin unavailable after peer removal'
done
ok 'both offline callers keep the pin when a peer attempts removal during lookup'

root="$t/checksums"
reject_release() {
  if ARCHIVE="$1" install_tools "$tools" 2>"$t/error"; then fail "$2 accepted"; fi
  grep -qF "$2" "$t/error" || { cat "$t/error" >&2; fail 'wrong rejection'; }
  test ! -e "$root/actionlint-1.7.12/actionlint" || fail 'published an unverified binary'
}
stub "$t/release/actionlint" altered
tar -czf "$t/altered.tgz" -C "$t/release" actionlint
reject_release "$t/altered.tgz" 'checksum mismatch for https://'
sed "s/^    al_sum=.*/    al_sum=$(digest "$t/altered.tgz")/" "$t/ci-tools.sh" >"$t/changed"
mv "$t/changed" "$t/ci-tools.sh"
reject_release "$t/altered.tgz" 'checksum mismatch for actionlint in '
ok 'reject both a bad archive and a bad binary inside an accepted archive'

# Exercise real Task routing against a private history. Stand in for the slow
# consumers (including this suite) so a nested check observes PATH without recursion.
repo="$t/repo"
mkdir -p "$repo/scripts" "$repo/_shared/scripts" "$repo/standardize-github-ci/scripts" "$repo/docs"
cp "$here/../Taskfile.yml" "$repo/"
cp "$here"/ci-{tools,base,classify,checks}.sh "$repo/scripts/"
for script in scripts/{check-vendor,test-check-vendor,test-install-skills,test-ci-tools,test-preflight}.sh \
              _shared/scripts/test-mq.sh standardize-github-ci/scripts/{test-skill,test-validation,audit-ci}.sh; do
  cat >"$repo/$script" <<'EOF'
echo "$0" >>"$FIXTURE/consumers"
if test "${FAIL_SUITE:-}" = "$0"; then echo "deliberate failure $0" >&2; exit 1; fi
case "$PATH" in
  "$EXPECTED/actionlint-1.7.12:$EXPECTED/ripgrep-16.0.0:$EXPECTED/yq-4.54.3:"*) ;;
  *) echo "unexpected tool prefix in $PATH" >&2; exit 1 ;;
esac
EOF
done
cd "$repo"
# A caller running from a hook may export an absolute repository or index.
# Keep all writes and nested Task invocations inside this fixture.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_SHALLOW_FILE GIT_CONFIG \
  GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_PREFIX GIT_IMPLICIT_WORK_TREE \
  GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C
unset CI_MATCH_GLOBS CI_DOCS_GLOBS GITHUB_OUTPUT CI_REMOTE
git init -q --template=
git config user.name test
git config user.email test@example.org
commit_fixture() {
  git add . &&
    git commit -qm fixture &&
    git rev-parse HEAD
}
base="$(commit_fixture)"
echo docs >docs/example.md
docs="$(commit_fixture)"
printf 'trailing space \n' >>docs/example.md
bad_docs="$(commit_fixture)"
git restore --source="$docs" docs/example.md
echo change >scripts/example.sh
full="$(commit_fixture)"
# Two independent merges of the same parents give two best bases. Only
# one comparison sees the script, so choosing either base is unsafe.
(
  other="$(git commit-tree "$full^{tree}" -p "$base" -m other)"
  target="$(git commit-tree "$full^{tree}" -p "$other" -p "$docs" -m target)"
  head="$(git commit-tree "$bad_docs^{tree}" -p "$docs" -p "$other" -m candidate)"
  git update-ref refs/remotes/origin/cross "$target"
  export CI_DEFAULT_BRANCH=cross CI_HEAD_SHA="$head" CI_BASE_SHA=''
  classify() { "$repo/scripts/ci-classify.sh" --affected 'docs=*.md' 'source=scripts/*'; }
  test "$(classify)" = affected=all || fail 'ambiguous base allowed a shortcut'
  if scripts/ci-base.sh >"$t/base" 2>"$t/base-error"; then fail 'accepted ambiguous whitespace range'; fi
  grep -q CI_BASE_SHA "$t/base-error" || fail 'missing explicit base guidance'
  test "$(CI_BASE_SHA="$docs" classify)" = affected=docs || fail 'explicit docs range'
  CI_BASE_SHA="$other"
  test "$(scripts/ci-base.sh)" = "$other" || fail 'lost explicit base'
  git config diff.relative true
  union="$(classify)"
  case "$union" in affected=docs,source|affected=source,docs) ;; *) fail "mixed range: $union" ;; esac
  test "$(cd docs && classify)" = "$union" || fail 'subdirectory hid a changed script'
  git config --unset diff.relative
)
ok 'ambiguous ancestry requires an explicit base and paths stay repository-relative'

run_task() {
  # Keep Task's color resets out of the timing lines in the combined log.
  NO_COLOR=1 CI_BASE_SHA="$base" CI_HEAD_SHA="$1" PATH="$search" task "$2" >"$t/task.log" 2>&1
}
expect_task() {
  run_task "$@" || { cat "$t/task.log" >&2; fail "$2"; }
}
search="$t/pin:$tools"
export RUNNER_TEMP="$t/runner \"cache" XDG_CACHE_HOME="$t/xdg \"cache" HOME="$t/home \"cache"
expect_docs_timing() {
  if test "$(grep -c '^CI elapsed ' "$t/task.log")" != 1 ||
      ! grep -Eq "^CI elapsed [0-9]+s [(]exit $1[)] task docs-check$" "$t/task.log"; then
    cat "$t/task.log" >&2
    fail 'expected only the docs timing'
  fi
}
expect_task "$docs" ci
expect_docs_timing 0
expect_task "$docs" ci-macos
grep -q 'macOS lane not applicable' "$t/task.log" || fail 'macOS work ran on docs'
if run_task "$bad_docs" ci; then fail 'missed whitespace error'; fi
grep -q 'trailing whitespace' "$t/task.log" || { cat "$t/task.log" >&2; fail 'whitespace check'; }
expect_docs_timing '[1-9][0-9]*'
test ! -e "$t/consumers" && test ! -d "$RUNNER_TEMP/skills-ci-tools" || fail 'docs ran tool setup'
ok 'quoted cache root leaves docs whitespace checks and macOS classification independent'

check_root() {
  export EXPECTED="$1/skills-ci-tools"
  rm -f "$t/consumers"
  expect_task "$full" "$2"
  test -d "$EXPECTED" || fail "install missed $EXPECTED"
  grep -q 'test-ci-tools.sh' "$t/consumers" || fail 'installer suite omitted from check'
  grep -q 'audit-ci.sh' "$t/consumers" || fail 'audit did not receive the prefix'
  ok "$2 passed the literal $3 path to install and consumers"
}
# Record actual script invocations through both Task entries. Each commit
# below contributes exactly one new input relative to the previous base.
export EXPECTED="$RUNNER_TEMP/skills-ci-tools"
routes() {
  local lane=$1 expected=$2 actual
  rm -f "$t/consumers"
  expect_task "$sample" "$lane"
  actual=''
  if test -f "$t/consumers"; then
    actual=$(sed 's|.*/||; s/\.sh$//' "$t/consumers" | paste -sd ' ' -)
  fi
  test "$actual" = "$expected" || fail "$lane selected [$actual], expected [$expected]"
}
change() {
  mkdir -p "$(dirname "$1")"
  echo edit >>"$1"
  sample="$(commit_fixture)"
}
original=$base
all='check-vendor test-check-vendor test-install-skills test-ci-tools test-preflight test-mq test-skill test-validation audit-ci'
base=$full
sample=$full
routes ci "$all"
change planit/SKILL.md
routes ci 'test-install-skills test-skill audit-ci'
routes ci-macos ''
routes check "$all"
# Same mix as the shared preparation change: README, instructions, review loop and skill test.
change README.md
change _shared/REVIEW-LOOP.md
echo '# edit' >> standardize-github-ci/scripts/test-skill.sh
sample="$(commit_fixture)"
routes ci 'test-install-skills test-preflight test-skill test-validation audit-ci'
routes ci-macos 'test-install-skills test-preflight test-skill test-validation audit-ci'
base=$sample
change _shared/MERGE-PATH.md
routes ci 'test-install-skills test-skill audit-ci'
routes ci-macos 'test-install-skills test-skill audit-ci'
base=$sample
change preflight-code-review/SKILL.md
routes ci-macos 'test-install-skills test-preflight test-skill audit-ci'
base=$sample
change preflight-code-review/BRIEFS.md
routes ci "$all"
base=$sample
change preflight-code-review/scripts/assemble.sh
routes ci-macos "$all"
base=$sample
change _shared/scripts/testdata/mq/case
routes ci 'test-install-skills test-mq test-skill audit-ci'
base=$sample
change _shared/scripts/mq
routes ci-macos 'test-install-skills test-mq test-skill audit-ci'
rm -f "$t/consumers"
if FAIL_SUITE=_shared/scripts/test-mq.sh run_task "$sample" ci; then fail 'ignored queue suite failure'; fi
grep -Fq 'deliberate failure _shared/scripts/test-mq.sh' "$t/task.log" || { cat "$t/task.log" >&2; fail 'queue failure not reached'; }
grep -Eq 'CI elapsed [0-9]+s .exit 1. .*test-mq.sh' "$t/task.log" || fail 'missing elapsed time for failed suite'
base=$sample
change vendor/example/demo/SKILL.md
routes ci-macos 'check-vendor test-check-vendor test-install-skills test-skill audit-ci'
base=$sample
change scripts/install-skills.sh
routes ci 'test-install-skills test-skill audit-ci'
base=$sample
change LICENSE.tools/SKILL.md
routes ci 'test-install-skills test-skill audit-ci'
base=$sample
change LICENSE.tools/run.sh
routes ci "$all"
routes ci-macos "$all"
base=$sample
change new-input
routes ci "$all"
routes ci-macos "$all"
base=$sample
git mv new-input docs/new-input
sample="$(commit_fixture)"
routes ci "$all"
base=$sample
change .github/workflows/ci.yml
routes ci "$all"
for unclassified in explainer/references/design.md _shared/CONTRACT-CLOSURE.md; do
  base=$sample
  change "$unclassified"
  routes ci "$all"
  routes ci-macos "$all"
done
base=$original
ok 'affected suites, mixed changes, both Bash paths, full fallback and failure propagation'
git update-ref refs/remotes/other/collision "$bad_docs"
git tag collision "$bad_docs"
for branch in other/collision collision; do
  if CI_BASE_SHA="" CI_DEFAULT_BRANCH="$branch" CI_HEAD_SHA="$bad_docs" PATH="$search" task ci >"$t/task.log" 2>&1; then
    fail 'an unrelated ref authorized a whitespace check'
  fi
  grep -q 'cannot determine a trustworthy base' "$t/task.log" || { cat "$t/task.log" >&2; fail 'wrong base error'; }
done
check_root "$RUNNER_TEMP" ci RUNNER_TEMP
unset RUNNER_TEMP
check_root "$XDG_CACHE_HOME" ci-macos XDG_CACHE_HOME
unset XDG_CACHE_HOME
check_root "$HOME/.cache" check HOME

rm -f "$t/consumers" "$t/downloads"
search="$tools"
if run_task "$full" check; then fail 'check passed offline without a pin'; fi
test -s "$t/downloads" && test ! -e "$t/consumers" || { cat "$t/task.log" >&2; fail 'check did not stop at install'; }
ok 'failed offline installation stops check before any consumer'
