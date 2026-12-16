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
  'api repos/a/b/actions/runs/10/attempts/1')
    echo '{"id":10,"run_attempt":1,"status":"completed","head_sha":"abc","run_started_at":"2026-01-01T05:00:00Z"}' ;;
  'api --paginate repos/a/b/actions/runs/10/attempts/1/jobs?per_page=100')
    echo '{"total_count":2,"jobs":[{"id":1,"run_id":10,"run_attempt":1,"head_sha":"abc","status":"completed","name":"ci-required","labels":["linux"],"conclusion":"success","created_at":"2026-01-01T05:00:02Z","started_at":"2026-01-01T05:05:02Z","completed_at":"2026-01-01T05:05:12Z","steps":[{"name":"Run task ci","started_at":"2026-01-01T05:05:07Z","completed_at":"2026-01-01T05:05:08Z"}]}]}' | sed "s/Run task ci/${WORK_NAME:-Run task ci}/"
    case "${BAD_PAGE:-}" in
      missing) exit 0 ;;
      failed) exit 1 ;;
      wrong) attempt=2 ;;
      *) attempt=1 ;;
    esac
    printf '{"total_count":2,"jobs":[{"id":2,"run_id":10,"run_attempt":%s,"head_sha":"abc","status":"completed","name":"ci-arm","labels":[],"conclusion":"skipped"}]}\n' "$attempt" ;;
  *) exit 2 ;;
esac
SH
chmod +x gh
timing() { PATH="$tmp:$PATH" "$here/ci-timing.sh" a/b 10 1; }
out="$(timing)"
grep -Fxq $'ci-required\tsuccess\tlinux\t300\t10\t5\t1' <<< "$out" || fail "$out"
grep -Fxq $'ci-arm\tskipped\t\t-\t-\t-\t-' <<< "$out" || fail "$out"
grep -Fxq 'start to last job (s): 312' <<< "$out" || fail "$out"
health="$(WORK_NAME='Health gate' timing)"
grep -Fxq $'ci-required\tsuccess\tlinux\t300\t10\t5\t1' <<< "$health" || fail "$health"
for issue in missing failed wrong; do
  if BAD_PAGE=$issue timing >/dev/null 2>&1; then fail "accepted $issue page"; fi
done

command -v task >/dev/null || fail 'task is required for affected checks'
unset CI_HEAD_SHA CI_BASE_SHA CI_MATCH_GLOBS CI_DOCS_GLOBS GITHUB_OUTPUT
export CI_DEFAULT_BRANCH=main
git init -q --template= -b main
git config user.name 'CI tests'
git config user.email ci@example.invalid
mkdir -p scripts planit _shared tools/export
cp "$assets/ci-classify.sh" scripts/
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
expect ci docs-check
expect ci-platform ''
echo text > planit/SKILL.md
echo text > _shared/REVIEW-LOOP.md
commit
expect ci docs-check,instructions-check
expect ci-platform ''
CI_BASE_SHA=missing expect ci "$full"
CI_BASE_SHA=missing expect ci-platform platform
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
CI_BASE_SHA="$group_base" expect ci docs-check,tool-check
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
