#!/usr/bin/env bash
# Exercise actual Task selection and a pinned, paginated attempt without GitHub.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
assets="$here/../assets"
tmp="$(mktemp -d)"
tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
cd "$tmp"
fail() { echo "validation fixture: $*" >&2; exit 1; }

cat >gh <<'SH'
#!/usr/bin/env bash
set -eu
case "$*" in
  'api repos/a/b/actions/runs/10/attempts/2')
    echo '{"id":10,"run_attempt":2,"status":"completed","head_sha":"abc","run_started_at":"2026-01-01T10:24:50Z"}' ;;
  'api --paginate --slurp repos/a/b/actions/runs/10/attempts/2/jobs?per_page=100')
    case "${BAD_PAGE:-}" in
      failed) exit 1 ;;
      missing) jq '.[0:1]' pages ;;
      wrong) jq '.[1].jobs[0].run_attempt = 1' pages ;;
      *) cat pages ;;
    esac ;;
  *) exit 2 ;;
esac
SH
chmod +x gh
# Offset timestamps intentionally sort in a different order from absolute time.
cat >pages <<'JSON'
[
  {"total_count":5,"jobs":[
    {"id":1,"name":"ci-macos","labels":["mac"],"conclusion":"success",
     "created_at":"2026-01-01T10:24:52Z","started_at":"2026-01-01T02:24:54.000-08:00","completed_at":"2026-01-01T02:33:16-08:00",
     "steps":[{"name":"Health"},{"name":"Run task ci-macos","started_at":"2026-01-01T10:24:57Z","completed_at":"2026-01-01T10:33:15Z"}]},
    {"id":2,"name":"ci-arm","conclusion":"skipped"}]},
  {"total_count":5,"jobs":[
    {"id":3,"name":"ci-required","conclusion":"success",
     "started_at":"2026-01-01T10:03:23Z","completed_at":"2026-01-01T10:24:41Z"},
    {"id":4,"name":"ci-health","conclusion":"success",
     "started_at":"2026-01-01T10:25:00Z","completed_at":"2026-01-01T10:25:10Z",
     "steps":[{"name":"Task"},{"name":"Health gate","started_at":"2026-01-01T10:25:01Z","completed_at":"2026-01-01T10:25:09Z"}]},
    {"id":5,"name":"ci-extra","conclusion":"success",
     "started_at":"2026-01-01T10:25:00Z","completed_at":"2026-01-01T10:25:10Z",
     "steps":[{"name":"Task","started_at":"2026-01-01T10:25:01Z"},{"name":"Run task ci-extra"}]}]}
]
JSON
jq '.[].jobs[] += {run_id:10,run_attempt:2,head_sha:"abc",status:"completed"}' pages > complete && mv complete pages
timing() { PATH="$tmp:$PATH" "$here/ci-timing.py" a/b 10 2; }
out="$(timing)"
grep -Fxq $'ci-macos\tsuccess\tmac\t2\t502\t3\t498' <<< "$out" || fail "$out"
grep -Fxq $'ci-arm\tskipped\t\t-\t-\t-\t-' <<< "$out" || fail "$out"
grep -Fxq $'ci-required\tcarried\t\t-\t-\t-\t-' <<< "$out" || fail "$out"
grep -Fxq $'ci-health\tsuccess\t\t-\t10\t1\t8' <<< "$out" || fail "$out"
grep -Fxq $'ci-extra\tsuccess\t\t-\t10\t-\t-' <<< "$out" || fail "$out"
grep -Fxq 'start to last job (s): 506' <<< "$out" || fail "$out"
# A terminal skipped job has a completion time but no execution to credit.
jq '.[0].jobs[1].completed_at = "2026-01-01T10:33:19Z"' pages > updated && mv updated pages
out="$(timing)"
grep -Fxq 'start to last job (s): 509' <<< "$out" || fail "$out"
grep -Fxq $'ci-arm\tskipped\t\t-\t-\t-\t-' <<< "$out" || fail "$out"
for issue in missing failed wrong; do
  if BAD_PAGE=$issue timing >/dev/null 2>&1; then fail "accepted $issue page"; fi
done

command -v task >/dev/null || fail 'task is required for affected checks'
unset GITHUB_EVENT_NAME CI_HEAD_SHA CI_BASE_SHA CI_MATCH_GLOBS CI_DOCS_GLOBS GITHUB_OUTPUT CI_REMOTE
export CI_DEFAULT_BRANCH=main
git init -q --template= -b main
git config user.name 'CI tests'
git config user.email ci@example.invalid
mkdir -p scripts planit _shared tools/export
cp "$assets/ci-classify.sh" scripts/
export TOOL=go PROSE='*' INSTRUCTIONS=none PORTABLE='*'
yq eval-all 'select(fileIndex == 0) * select(fileIndex == 1)' "$assets/Taskfile.ci.yml" "$assets/Taskfile.affected.yml" > Taskfile.yml
# Record actual execution. Task prints command text even for untaken branches.
for t in docs-check instructions-check tool-check source-check platform; do
  yq -i ".tasks.\"$t\".cmds = [\"echo $t >> ran\"]" Taskfile.yml
done
commit() { git add -A && git commit -qm test; }
commit
git checkout -qb test
expect() {
  local got
  rm -f ran
  task --silent "$1" >log 2>&1 || { cat log >&2; fail "$1 failed"; }
  got="$(paste -sd , ran 2>/dev/null || true)"
  rm -f ran log
  test "$got" = "$2" || fail "$1 selected '$got', expected '$2'"
}
full=docs-check,instructions-check,tool-check,source-check
expect ci "$full" # empty diff
echo text > README.md
commit
# Exercise the actual output file and both runner paths without allocating runners.
mkdir -p "$tmp/.git/bin"
cat >"$tmp/.git/bin/uname" <<'SH'
#!/usr/bin/env bash
echo "$TEST_KERNEL"
SH
chmod +x "$tmp/.git/bin/uname"
route() {
  rm -f "$tmp/.git/outputs"
  GITHUB_OUTPUT="$tmp/.git/outputs" expect ci "$1"
  test "$(cat "$tmp/.git/outputs")" = "affected=$2" || fail "unexpected routing output: $(cat "$tmp/.git/outputs")"
  rm -f "$tmp/.git/outputs"
}
route docs-check docs
PATH="$tmp/.git/bin:$PATH" TEST_KERNEL=Linux expect ci-macos docs-check
PATH="$tmp/.git/bin:$PATH" TEST_KERNEL=Darwin expect ci-macos platform
GITHUB_EVENT_NAME=merge_group CI_BASE_SHA='' route "$full" all
GITHUB_EVENT_NAME=merge_group CI_BASE_SHA='' expect ci-platform platform
if GITHUB_EVENT_NAME=merge_group PATH="$tmp/.git/bin:$PATH" TEST_KERNEL=Linux task --silent ci-macos >log 2>&1; then
  fail 'missing merge group base accepted on Linux'
fi
grep -q 'missing merge group base' log || fail 'wrong group base diagnostic'
rm -f log
# Wrongly accepting either ref would select docs-only, not the full gate.
git update-ref refs/remotes/other/collision main
git tag collision main
for branch in other/collision collision; do
  CI_DEFAULT_BRANCH=$branch expect ci "$full"
done
git update-ref refs/remotes/fixture/remote-only main
CI_REMOTE=fixture CI_DEFAULT_BRANCH=remote-only expect ci docs-check
expect ci-platform ''
echo text > planit/SKILL.md
echo text > _shared/REVIEW-LOOP.md
commit
expect ci docs-check,instructions-check
rm -f ran
if PATH="$tmp/.git/bin:$PATH" TEST_KERNEL=Linux task --silent ci-macos >log 2>&1; then fail 'mixed diff accepted on Linux'; fi
grep -q 'requires macOS' log || fail 'wrong reason for rejecting light runner'
test ! -e ran || fail 'wrong runner executed a suite'
rm -f log
PATH="$tmp/.git/bin:$PATH" TEST_KERNEL=Darwin expect ci-macos platform
expect ci-platform ''
CI_BASE_SHA=missing route "$full" all
GITHUB_EVENT_NAME=merge_group CI_BASE_SHA="$(git rev-parse HEAD^)" route docs-check,instructions-check instructions
CI_BASE_SHA=missing expect ci-platform platform
# The group contains only docs. Inferring main would also include instructions.
echo more >> README.md
commit
GITHUB_EVENT_NAME=merge_group CI_BASE_SHA="$(git rev-parse HEAD^)" PATH="$tmp/.git/bin:$PATH" TEST_KERNEL=Linux expect ci-macos docs-check
for invalid in '' broken all=docs 'tools= '; do
  test "$(scripts/ci-classify.sh --affected 'docs=*' "$invalid")" = affected=all || fail 'invalid group'
done
test "$(CI_DOCS_GLOBS='' scripts/ci-classify.sh 2>/dev/null)" = docs_only=false || fail 'empty prose globs'
test "$(CI_MATCH_GLOBS=' ' scripts/ci-classify.sh 2>/dev/null)" = matches=true || fail 'empty match globs'
yq -i '.vars.CI_TOOL_GLOBS = "planit/* tools/export/*"' Taskfile.yml
expect ci docs-check,instructions-check,tool-check # overlapping path sets
expect ci-platform platform
yq -i '.vars.CI_TOOL_GLOBS = "tools/export/*"' Taskfile.yml
echo text > tools/export/code
commit
expect ci docs-check,instructions-check,tool-check
expect ci-platform platform
group_base="$(git rev-parse HEAD)"
echo text > tools/export/test
commit
TOOL=foo CI_BASE_SHA="$group_base" expect ci docs-check,tool-check
mv tools/export/code unrecognized
commit
expect ci "$full"
expect ci-platform platform
before="$(git rev-parse HEAD)"
mv unrecognized tools/export/back
commit
CI_BASE_SHA="$before" expect ci "$full" # deleted side of a rename
# A gitlink must be visible beside a known portable file even under local ignore settings.
before="$(git rev-parse HEAD)"
git update-index --add --cacheinfo "160000,$before,dependency"
echo more >> README.md
git add README.md
git commit -qm gitlink
git config diff.ignoreSubmodules all
CI_BASE_SHA="$before" expect ci "$full"
CI_BASE_SHA="$before" expect ci-platform platform
git config --unset diff.ignoreSubmodules
# A selected failure must remain a failing gate.
yq -i '.tasks."instructions-check".cmds = ["echo deliberate-failure >&2 && exit 1"]' Taskfile.yml
if CI_HEAD_SHA="$group_base" task --silent ci >log 2>&1; then fail 'lost failure'; fi
grep -Fq 'deliberate-failure' log || { cat log >&2; fail 'failed before injected failure'; }
