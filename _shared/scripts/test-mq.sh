#!/usr/bin/env bash
# Offline regression suite for _shared/scripts/mq (macOS /bin/bash 3.2 & Linux bash).
# Every gh call goes through testdata/mq/fake-gh; every sleep uses the fake clock.
# shellcheck disable=SC2016 # snippets and jq scripts are single-quoted on purpose
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
mq="$here/mq"
fake_gh="$here/testdata/mq/fake-gh"

t=$(mktemp -d "${TMPDIR:-/tmp}/test-mq.XXXXXX")
trap 'rm -rf "$t"' EXIT

pass=0
fail=0
ok() {
  pass=$((pass + 1))
  printf 'ok   %s\n' "$1"
}
not_ok() {
  fail=$((fail + 1))
  printf 'FAIL %s\n' "$1"
  if [ -n "${2:-}" ]; then printf '     %s\n' "$2"; fi
}

# Build a sandboxed PATH containing fake gh + standard tools (deliberately excluding yq
# from default mq runs to prove mq needs only gh, jq, and git).
make_sandbox() { # <name> -> sets SB_DIR, SB_BIN, SB_HOME, SB_STATE, SB_CALLS
  SB_DIR="$t/s/$1"
  SB_BIN="$SB_DIR/bin"
  SB_HOME="$SB_DIR/home"
  SB_STATE="$SB_DIR/state"
  SB_CALLS="$SB_DIR/calls.log"
  mkdir -p "$SB_BIN" "$SB_HOME" "$SB_STATE" "$SB_DIR/cwd"
  : >"$SB_CALLS"
  cat >"$SB_BIN/gh" <<EOF
#!/usr/bin/env bash
exec "$BASH" "$fake_gh" "\$@"
EOF
  chmod +x "$SB_BIN/gh"
}

run_mq() { # [-C dir] [-d scen_dir] [-e stderr_re] [-E K=V] <name> <want_rc> <stdout_re> -- <args...>
  local cwd='' scen='' err_re='' extra_env=()
  while :; do
    case ${1:-} in
      -C) cwd=$2; shift 2 ;;
      -d) scen=$2; shift 2 ;;
      -e) err_re=$2; shift 2 ;;
      -E) extra_env+=("$2"); shift 2 ;;
      *) break ;;
    esac
  done
  local name=$1 want_rc=$2 out_re=$3
  shift 3
  [ "${1:-}" = -- ] || { not_ok "$name: missing --"; return 0; }
  shift

  make_sandbox "$name"
  [ -n "$scen" ] || scen="$SB_DIR/empty-scen"
  mkdir -p "$scen"
  [ -n "$cwd" ] || cwd="$SB_DIR/cwd"

  local rc=0
  (
    cd "$cwd"
    env \
      PATH="$SB_BIN:$PATH" \
      HOME="$SB_HOME" \
      XDG_STATE_HOME="$SB_HOME/.local/state" \
      MQ_SLEEP=fake \
      MQ_TEST_NOW=1796083200 \
      MQ_TEST_STATE="$SB_STATE" \
      MQ_TEST_SCENARIO="$scen" \
      MQ_TEST_CALLS="$SB_CALLS" \
      ${extra_env[@]+"${extra_env[@]}"} \
      "$BASH" "$mq" "$@"
  ) >"$SB_DIR/out" 2>"$SB_DIR/err" || rc=$?

  local errs=''
  if [ "$rc" -ne "$want_rc" ]; then
    errs="exit $rc, want $want_rc"
  fi
  if [ "$out_re" = '^$' ]; then
    [ ! -s "$SB_DIR/out" ] || errs="${errs:+$errs; }stdout not empty"
  elif [ -n "$out_re" ] && ! grep -Eq -- "$out_re" "$SB_DIR/out"; then
    errs="${errs:+$errs; }stdout lacks /$out_re/"
  fi
  if [ -n "$err_re" ] && ! grep -Eq -- "$err_re" "$SB_DIR/err"; then
    errs="${errs:+$errs; }stderr lacks /$err_re/"
  fi
  if [ -s "$SB_STATE/errors" ]; then
    errs="${errs:+$errs; }fake-gh errors: $(tr '\n' ' ' <"$SB_STATE/errors")"
  fi
  local unconsumed=''
  unconsumed=$(MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$scen" MQ_TEST_CALLS="$SB_CALLS" "$BASH" "$fake_gh" __mq_unconsumed 2>&1 || true)
  if [ -n "$unconsumed" ]; then
    errs="${errs:+$errs; }$(printf '%s' "$unconsumed" | tr '\n' ' ')"
  fi

  if [ -n "$errs" ]; then
    not_ok "$name" "$errs"
    sed 's/^/       out | /' "$SB_DIR/out"
    sed 's/^/       err | /' "$SB_DIR/err"
  else
    ok "$name"
  fi
}

assert_calls() { # <name> <regex> <want_count>
  local n=$1 re=$2 want=$3 got
  got=$(grep -Ec -- "$re" "$t/s/$n/calls.log" || true)
  if [ "$got" -eq "$want" ]; then
    ok "$n: $got calls match /$re/"
  else
    not_ok "$n: $got calls match /$re/, want $want"
    sed 's/^/       call | /' "$t/s/$n/calls.log"
  fi
}

assert_json() { # <name> <file-rel-to-sandbox> <jq-expr>
  local n=$1 f="$t/s/$1/$2" expr=$3
  if jq -e "$expr" "$f" >/dev/null 2>&1; then
    ok "$n: $2 satisfies $expr"
  else
    not_ok "$n: $2 failed $expr" "$(cat "$f" 2>/dev/null || echo '<missing>')"
  fi
}

# Reusable synthetic SHAs and fixture builders.
SHA_BASE=1111111111111111111111111111111111111111
SHA_BASE2=2222222222222222222222222222222222222222
SHA_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
SHA_HEAD2=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
SHA_LANDED=cccccccccccccccccccccccccccccccccccccccc
RUN_PR=48700000101
RUN_MG=48700000202

sc_dir() { printf '%s/scen/%s' "$t" "$1"; }
sc_init() {
  local d
  d=$(sc_dir "$1")
  mkdir -p "$d"
  : >"$d/calls"
}
sc_file() { # <name> <file> <content>
  printf '%s\n' "$3" >"$(sc_dir "$1")/$2"
}
sc_call() { # <name> <glob> <resp>
  printf '%s %s\n' "$2" "$3" >>"$(sc_dir "$1")/calls"
}

mk_repo_git() { # <dir> [health-script-body] -> sets MK_BASE_SHA
  local d=$1 body=${2:-}
  mkdir -p "$d/sub/nested"
  git -C "$d" init -q -b main
  git -C "$d" config user.email test@example.com
  git -C "$d" config user.name Tester
  git -C "$d" remote add origin https://github.com/o/r.git
  printf 'readme\n' >"$d/README.md"
  if [ -n "$body" ]; then
    mkdir -p "$d/scripts"
    printf '#!/usr/bin/env bash\n%s\n' "$body" >"$d/scripts/main-ci-health.sh"
    chmod +x "$d/scripts/main-ci-health.sh"
  fi
  git -C "$d" add -A
  git -C "$d" commit -q -m "base"
  MK_BASE_SHA=$(git -C "$d" rev-parse HEAD)
}

mk_rules_queue() { # [extra_check]
  if [ -n "${1:-}" ]; then
    printf '[{"type":"merge_queue","parameters":{"merge_method":"SQUASH"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci-required","integration_id":15368},{"context":"%s","integration_id":15368}]}}]' "$1"
  else
    printf '[{"type":"merge_queue","parameters":{"merge_method":"SQUASH"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci-required","integration_id":15368}]}}]'
  fi
}

mk_pr_json() { # <state> <draft> <head> <base> <queued:0|1> [landed] [mergedAt] [armed:0|1] [mergeable] [headRepo]
  local st=$1 dr=$2 hd=$3 ba=$4 q=$5 la=${6:-} ma=${7:-} ar=${8:-0} mb=${9:-MERGEABLE} hr=${10:-o/r}
  local mqe='null' amr='null' mc='null' mat='null'
  if [ "$q" = 1 ]; then
    mqe='{"id":"MQE_live1","state":"AWAITING_CHECKS","position":1,"enqueuedAt":"2026-12-14T10:00:00Z","headCommit":{"oid":"'"$SHA_LANDED"'"},"baseCommit":{"oid":"'"$SHA_BASE"'"}}'
  fi
  if [ "$ar" = 1 ]; then amr='{"enabledAt":"2026-12-14T09:59:00Z"}'; fi
  if [ -n "$la" ]; then mc='{"oid":"'"$la"'"}'; fi
  if [ -n "$ma" ]; then mat='"'"$ma"'"'; fi
  printf '{"data":{"repository":{"pullRequest":{"id":"PR_7","state":"%s","isDraft":%s,"headRefOid":"%s","headRefName":"feat/x","baseRefName":"%s","mergeable":"%s","mergedAt":%s,"mergeCommit":%s,"headRepository":{"nameWithOwner":"%s"},"autoMergeRequest":%s,"mergeQueueEntry":%s}}}}' \
    "$st" "$dr" "$hd" "$ba" "$mb" "$mat" "$mc" "$hr" "$amr" "$mqe"
}

mk_tl_ready() { # <head> [extra_nodes_comma_prefixed]
  printf '{"data":{"repository":{"pullRequest":{"timelineItems":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"__typename":"PullRequestCommit","commit":{"oid":"%s"}},{"__typename":"ReadyForReviewEvent","createdAt":"2026-12-14T10:00:00Z"}%s]}}}}}' "$1" "${2:-}"
}

mk_pr_runs() { # <status> <conclusion> [created_at]
  printf '{"total_count":1,"workflow_runs":[{"id":%s,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"%s","status":"%s","conclusion":%s,"run_attempt":1,"created_at":"%s","html_url":"https://github.com/o/r/actions/runs/%s"}]}' \
    "$RUN_PR" "$SHA_HEAD" "$1" "$2" "${3:-2026-12-14T10:00:05Z}" "$RUN_PR"
}

mk_jobs_ok() { # <run_id> <att> <sha> <completed_at> [with_health:0|1] [task_step_name] [task_conc]
  local rid=$1 att=$2 sha=$3 cat=$4 wh=${5:-0} tname=${6:-Run task ci} tconc=${7:-success}
  local j1='{"id":1001,"run_id":'"$rid"',"run_attempt":'"$att"',"head_sha":"'"$sha"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"'"$cat"'","steps":[{"name":"Run actions/checkout","conclusion":"success"},{"name":"'"$tname"'","conclusion":"'"$tconc"'"}]}'
  if [ "$wh" = 1 ]; then
    local j2='{"id":1002,"run_id":'"$rid"',"run_attempt":'"$att"',"head_sha":"'"$sha"'","name":"ci-health","status":"completed","conclusion":"success","completed_at":"'"$cat"'","steps":[{"name":"Health gate","conclusion":"success"}]}'
    printf '{"total_count":2,"jobs":[%s,%s]}' "$j1" "$j2"
  else
    printf '{"total_count":1,"jobs":[%s]}' "$j1"
  fi
}

# --- 1. Usage, tooling (no yq required), repo resolution ------------------------------
run_mq -e 'unknown subcommand: bogus' usage_unknown 2 '^$' -- bogus
run_mq usage_help 0 '^usage: mq <command>' -- --help
run_mq -e 'enqueue: --assessed-base must be a 40-hex' usage_enqueue_needs_assessed_base 2 '^$' -- enqueue 7 --head "$SHA_HEAD" --repo o/r
run_mq -e 'enqueue: unknown option: --health-cmd' usage_enqueue_forbids_health_cmd 2 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$SHA_BASE" --health-cmd /bin/true --repo o/r
run_mq -e 'enqueue: --checkout directory does not exist' usage_enqueue_bad_checkout 2 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$SHA_BASE" --checkout "$t/nope" --repo o/r

# Prove mq mode runs without yq on PATH.
no_yq_bin="$t/no-yq-bin"
mkdir -p "$no_yq_bin"
for tool in env bash jq git awk grep sed tr cat rm mkdir rmdir mv mktemp cut date shasum sha256sum sleep; do
  p=$(command -v "$tool" 2>/dev/null || true)
  [ -n "$p" ] && ln -sf "$p" "$no_yq_bin/$tool"
done
sc_init mode_no_yq
sc_file mode_no_yq repo.json '{"default_branch":"main"}'
sc_file mode_no_yq rules.json '[]'
sc_call mode_no_yq 'api repos/o/r' repo.json
sc_call mode_no_yq 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
make_sandbox mode_no_yq
rc=0
(
  PATH="$SB_BIN:$no_yq_bin" HOME="$SB_HOME" MQ_SLEEP=fake MQ_TEST_NOW=1796083200 \
    MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir mode_no_yq)" MQ_TEST_CALLS="$SB_CALLS" \
    "$BASH" "$mq" mode --repo o/r
) >"$SB_DIR/out" 2>"$SB_DIR/err" || rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$SB_DIR/out")" = direct ]; then
  ok mode_runs_without_yq
else
  not_ok mode_runs_without_yq "rc=$rc out=$(cat "$SB_DIR/out") err=$(cat "$SB_DIR/err")"
fi

# --- 2. mq mode -----------------------------------------------------------------------
sc_init mode_queue
sc_file mode_queue repo.json '{"default_branch":"main"}'
sc_file mode_queue rules.json "$(mk_rules_queue)"
sc_call mode_queue 'api repos/o/r' repo.json
sc_call mode_queue 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
run_mq -d "$(sc_dir mode_queue)" mode_queue 0 '^queue$' -- mode --repo o/r

sc_init mode_direct_uri_encoded
sc_file mode_direct_uri_encoded rules.json '[]'
sc_call mode_direct_uri_encoded 'api repos/o/r/rules/branches/release%2Fv1%232?per_page=100&page=1' rules.json
run_mq -d "$(sc_dir mode_direct_uri_encoded)" mode_direct_uri_encoded 0 '^direct$' -- mode --repo o/r --base 'release/v1#2'

sc_init mode_hold_non_default
sc_file mode_hold_non_default rules.json "$(mk_rules_queue)"
sc_file mode_hold_non_default repo.json '{"default_branch":"main"}'
sc_call mode_hold_non_default 'api repos/o/r/rules/branches/release?per_page=100&page=1' rules.json
sc_call mode_hold_non_default 'api repos/o/r' repo.json
run_mq -d "$(sc_dir mode_hold_non_default)" mode_hold_non_default 3 '^hold: merge_queue rule on non-default target release' -- mode --repo o/r --base release

sc_init mode_unreadable_500
sc_file mode_unreadable_500 repo.json '{"default_branch":"main"}'
sc_call mode_unreadable_500 'api repos/o/r' repo.json
sc_call mode_unreadable_500 'api repos/o/r/rules/branches/main?per_page=100&page=1' 500
run_mq -d "$(sc_dir mode_unreadable_500)" -e 'unreadable branch rules' mode_unreadable_500 20 '^$' -- mode --repo o/r

# --- 3. mq enqueue --------------------------------------------------------------------
# Helper to populate a standard enqueue scenario up to admission.
setup_enq_base() { # <name> <base_sha> [extra_req_check]
  local n=$1 bsha=$2 extra=${3:-}
  sc_init "$n"
  sc_file "$n" repo.json '{"default_branch":"main"}'
  sc_file "$n" rules.json "$(mk_rules_queue "$extra")"
  sc_file "$n" pr.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
  sc_file "$n" branch.json '{"commit":{"sha":"'"$bsha"'"}}'
  sc_file "$n" openprs.json '[{"number":7,"head":{"sha":"'"$SHA_HEAD"'"}}]'
  sc_file "$n" tl.json "$(mk_tl_ready "$SHA_HEAD")"
  sc_file "$n" runs.json "$(mk_pr_runs completed '"success"')"
  local wh=0; [ "$extra" = ci-health ] && wh=1
  sc_file "$n" jobs.json "$(mk_jobs_ok "$RUN_PR" 1 "$SHA_HEAD" 2026-12-14T10:02:00Z "$wh")"
  sc_file "$n" enq.json '{"data":{"enqueuePullRequest":{"mergeQueueEntry":{"id":"MQE_new1","position":1,"state":"QUEUED"}}}}'
}

# 3a. Happy path without health script (from checkout with no scripts/main-ci-health.sh).
co_plain="$t/co-plain"
mk_repo_git "$co_plain"
base_plain=$MK_BASE_SHA
setup_enq_base enq_plain_ok "$base_plain"
sc_call enq_plain_ok 'api repos/o/r' repo.json
sc_call enq_plain_ok 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_plain_ok 'api graphql *pullRequest*number=7' pr.json
sc_call enq_plain_ok 'api repos/o/r/branches/main' branch.json
sc_call enq_plain_ok 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_plain_ok 'api graphql *timelineItems*number=7' tl.json
sc_call enq_plain_ok "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_plain_ok "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_plain_ok 'api repos/o/r/branches/main' branch.json
sc_call enq_plain_ok 'api graphql *pullRequest*number=7' pr.json
sc_call enq_plain_ok 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_plain_ok)" enq_plain_ok 0 "^admitted pr=7 head=$SHA_HEAD entry=MQE_new1 position=1\$" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_plain_ok 'enqueuePullRequest' 1

# 3b. Trusted-base health check from nested subdirectory: green admits, verifies env vars, ignores dirty worktree!
co_health="$t/co-health-green"
mk_repo_git "$co_health" '
[ "${GITHUB_REPOSITORY:-}" = "o/r" ] || { printf "{\"state\":\"unknown\",\"reason\":\"bad repo\"}\n"; exit 2; }
[ "${MQ_PR:-}" = "7" ] && [ "${MQ_HEAD_SHA:-}" = "'"$SHA_HEAD"'" ] || { printf "{\"state\":\"unknown\",\"reason\":\"bad pr/head\"}\n"; exit 2; }
printf "{\"state\":\"green\",\"main_sha\":\"%s\",\"incident\":null}\n" "$MQ_BASE_SHA"
'
base_hgreen=$MK_BASE_SHA
# Sabotage working-tree copy to prove archive ignores uncommitted/candidate edits!
printf '#!/usr/bin/env bash\nprintf "{\"state\":\"red\"}\n"; exit 1\n' >"$co_health/scripts/main-ci-health.sh"
setup_enq_base enq_health_green_nested "$base_hgreen" ci-health
sc_call enq_health_green_nested 'api repos/o/r' repo.json
sc_call enq_health_green_nested 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_green_nested 'api graphql *pullRequest*number=7' pr.json
sc_call enq_health_green_nested 'api repos/o/r/branches/main' branch.json
sc_call enq_health_green_nested 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_green_nested 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_green_nested "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_green_nested "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_health_green_nested 'api repos/o/r/branches/main' branch.json
sc_call enq_health_green_nested 'api graphql *pullRequest*number=7' pr.json
sc_call enq_health_green_nested 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_health/sub/nested" -d "$(sc_dir enq_health_green_nested)" enq_health_green_nested 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hgreen"
assert_calls enq_health_green_nested 'enqueuePullRequest' 1

# 3c. Trusted-base health red blocks admission (zero mutation); authorized_recovery=true admits.
co_hred="$t/co-health-red"
mk_repo_git "$co_hred" 'printf "{\"state\":\"red\",\"main_sha\":\"%s\",\"incident\":{\"number\":99},\"reason\":\"main-race failed\"}\n" "$MQ_BASE_SHA"; exit 1'
base_hred=$MK_BASE_SHA
setup_enq_base enq_health_red_refused "$base_hred" ci-health
sc_call enq_health_red_refused 'api repos/o/r' repo.json
sc_call enq_health_red_refused 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_red_refused 'api graphql *pullRequest*number=7' pr.json
sc_call enq_health_red_refused 'api repos/o/r/branches/main' branch.json
sc_call enq_health_red_refused 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_red_refused 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_red_refused "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_red_refused "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -C "$co_hred" -d "$(sc_dir enq_health_red_refused)" enq_health_red_refused 15 '^refused: post-merge health is red.*#99' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hred"
assert_calls enq_health_red_refused 'enqueuePullRequest' 0

# Contradictory exit 0 with red JSON and authorized_recovery!=true must be refused.
co_hcontra="$t/co-health-contra"
mk_repo_git "$co_hcontra" 'printf "{\"state\":\"red\",\"main_sha\":\"%s\",\"authorized_recovery\":false}\n" "$MQ_BASE_SHA"; exit 0'
base_hcontra=$MK_BASE_SHA
setup_enq_base enq_health_contra_refused "$base_hcontra" ci-health
sc_call enq_health_contra_refused 'api repos/o/r' repo.json
sc_call enq_health_contra_refused 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_contra_refused 'api graphql *pullRequest*number=7' pr.json
sc_call enq_health_contra_refused 'api repos/o/r/branches/main' branch.json
sc_call enq_health_contra_refused 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_contra_refused 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_contra_refused "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_contra_refused "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -C "$co_hcontra" -d "$(sc_dir enq_health_contra_refused)" enq_health_contra_refused 15 '^refused: post-merge health is red' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hcontra"
assert_calls enq_health_contra_refused 'enqueuePullRequest' 0

# Authorized recovery (exit 0 + red + authorized_recovery=true) admits.
co_hauth="$t/co-health-auth"
mk_repo_git "$co_hauth" 'printf "{\"state\":\"red\",\"main_sha\":\"%s\",\"authorized_recovery\":true,\"incident\":{\"number\":99}}\n" "$MQ_BASE_SHA"; exit 0'
base_hauth=$MK_BASE_SHA
setup_enq_base enq_health_auth_ok "$base_hauth" ci-health
sc_call enq_health_auth_ok 'api repos/o/r' repo.json
sc_call enq_health_auth_ok 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_auth_ok 'api graphql *pullRequest*number=7' pr.json
sc_call enq_health_auth_ok 'api repos/o/r/branches/main' branch.json
sc_call enq_health_auth_ok 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_auth_ok 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_auth_ok "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_auth_ok "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_health_auth_ok 'api repos/o/r/branches/main' branch.json
sc_call enq_health_auth_ok 'api graphql *pullRequest*number=7' pr.json
sc_call enq_health_auth_ok 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_hauth" -d "$(sc_dir enq_health_auth_ok)" enq_health_auth_ok 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hauth"
assert_calls enq_health_auth_ok 'enqueuePullRequest' 1

# 3d. Target advances AFTER health verification -> exit 14 base-moved with zero mutation (Correction 3).
setup_enq_base enq_base_moved_after_health "$base_hgreen" ci-health
sc_file enq_base_moved_after_health branch2.json '{"commit":{"sha":"'"$SHA_BASE2"'"}}'
sc_call enq_base_moved_after_health 'api repos/o/r' repo.json
sc_call enq_base_moved_after_health 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_base_moved_after_health 'api graphql *pullRequest*number=7' pr.json
sc_call enq_base_moved_after_health 'api repos/o/r/branches/main' branch.json
sc_call enq_base_moved_after_health 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_base_moved_after_health 'api graphql *timelineItems*number=7' tl.json
sc_call enq_base_moved_after_health "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_base_moved_after_health "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_base_moved_after_health 'api repos/o/r/branches/main' branch2.json
run_mq -C "$co_health" -d "$(sc_dir enq_base_moved_after_health)" enq_base_moved_after_health 14 "^base-moved $SHA_BASE2\$" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hgreen"
assert_calls enq_base_moved_after_health 'enqueuePullRequest' 0

# 3e. Uncertain mutation outcome (transport error) -> exit 20, NEVER auto-resubmits (Correction 4).
setup_enq_base enq_uncertain_transport "$base_plain"
sc_call enq_uncertain_transport 'api repos/o/r' repo.json
sc_call enq_uncertain_transport 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_uncertain_transport 'api graphql *pullRequest*number=7' pr.json
sc_call enq_uncertain_transport 'api repos/o/r/branches/main' branch.json
sc_call enq_uncertain_transport 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_uncertain_transport 'api graphql *timelineItems*number=7' tl.json
sc_call enq_uncertain_transport "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_uncertain_transport "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_uncertain_transport 'api repos/o/r/branches/main' branch.json
sc_call enq_uncertain_transport 'api graphql *pullRequest*number=7' pr.json
sc_call enq_uncertain_transport 'api graphql *enqueuePullRequest*' transport
run_mq -C "$co_plain" -d "$(sc_dir enq_uncertain_transport)" enq_uncertain_transport 20 '^uncertain: enqueuePullRequest' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_uncertain_transport 'enqueuePullRequest' 1

# 3f. Stale head from GraphQL -> exit 12; already-queued -> exit 15.
setup_enq_base enq_stale_head_12 "$base_plain"
sc_file enq_stale_head_12 err.json '{"errors":[{"message":"expected head oid does not match the current head oid"}]}'
sc_call enq_stale_head_12 'api repos/o/r' repo.json
sc_call enq_stale_head_12 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_stale_head_12 'api graphql *pullRequest*number=7' pr.json
sc_call enq_stale_head_12 'api repos/o/r/branches/main' branch.json
sc_call enq_stale_head_12 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_stale_head_12 'api graphql *timelineItems*number=7' tl.json
sc_call enq_stale_head_12 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_stale_head_12 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_stale_head_12 'api repos/o/r/branches/main' branch.json
sc_call enq_stale_head_12 'api graphql *pullRequest*number=7' pr.json
sc_call enq_stale_head_12 'api graphql *enqueuePullRequest*' 200:err.json
run_mq -C "$co_plain" -d "$(sc_dir enq_stale_head_12)" enq_stale_head_12 12 '^head-changed:' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"

# 3g. Outside checkout when repo declares scripts/main-ci-health.sh -> fails closed (exit 2).
setup_enq_base enq_outside_co_health_refused "$SHA_BASE"
sc_call enq_outside_co_health_refused 'api repos/o/r' repo.json
sc_call enq_outside_co_health_refused 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_outside_co_health_refused 'api graphql *pullRequest*number=7' pr.json
sc_call enq_outside_co_health_refused 'api repos/o/r/branches/main' branch.json
sc_call enq_outside_co_health_refused 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_outside_co_health_refused 'api graphql *timelineItems*number=7' tl.json
sc_call enq_outside_co_health_refused "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_outside_co_health_refused "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_outside_co_health_refused "api repos/o/r/contents/scripts/main-ci-health.sh?ref=$SHA_BASE" 200
run_mq -d "$(sc_dir enq_outside_co_health_refused)" -e 'pass --checkout DIR' enq_outside_co_health_refused 2 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$SHA_BASE" --repo o/r
assert_calls enq_outside_co_health_refused 'enqueuePullRequest' 0

# --- 4. mq wait -----------------------------------------------------------------------
mk_mg_runs() { # <run_attempt> [target] [pr]
  printf '{"total_count":1,"workflow_runs":[{"id":%s,"path":".github/workflows/ci.yml","event":"merge_group","head_branch":"gh-readonly-queue/%s/pr-%s-%s","head_sha":"%s","status":"completed","conclusion":"success","run_attempt":%s,"html_url":"https://github.com/o/r/actions/runs/%s"}]}' \
    "$RUN_MG" "${2:-main}" "${3:-7}" "$SHA_BASE" "$SHA_LANDED" "$1" "$RUN_MG"
}
mk_att() { # <att> <status> <conclusion> <started_at> [head_sha]
  printf '{"id":%s,"run_attempt":%s,"head_sha":"%s","status":"%s","conclusion":%s,"run_started_at":"%s"}' \
    "$RUN_MG" "$1" "${5:-$SHA_LANDED}" "$2" "$3" "$4"
}

# 4a. Normal merged verification (identical ancestry, ci-required + ci-health both pass).
sc_init wait_merged_identical
sc_file wait_merged_identical repo.json '{"default_branch":"main"}'
sc_file wait_merged_identical pr-live.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_merged_identical pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_merged_identical comp.json '{"status":"identical"}'
sc_file wait_merged_identical rules.json "$(mk_rules_queue ci-health)"
sc_file wait_merged_identical runs.json "$(mk_mg_runs 1)"
sc_file wait_merged_identical att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_merged_identical jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 1)"
sc_call wait_merged_identical 'api repos/o/r' repo.json
sc_call wait_merged_identical 'api graphql *pullRequest*number=7' pr-live.json
sc_call wait_merged_identical 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_merged_identical "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_merged_identical 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_merged_identical "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_merged_identical "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_merged_identical "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_merged_identical)" wait_merged_identical 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED run=$RUN_MG " -- wait 7 --head "$SHA_HEAD" --repo o/r
assert_calls wait_merged_identical '^sleep 120$' 1

# 4b. Correction 1: another PR lands on main before verification (compare/{landed}...main -> ahead)!
sc_init wait_merged_ahead_another_pr_landed
sc_file wait_merged_ahead_another_pr_landed repo.json '{"default_branch":"main"}'
sc_file wait_merged_ahead_another_pr_landed pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_merged_ahead_another_pr_landed comp.json '{"status":"ahead","ahead_by":2,"behind_by":0}'
sc_file wait_merged_ahead_another_pr_landed rules.json "$(mk_rules_queue ci-health)"
sc_file wait_merged_ahead_another_pr_landed runs.json "$(mk_mg_runs 1)"
sc_file wait_merged_ahead_another_pr_landed att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_merged_ahead_another_pr_landed jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 1)"
sc_call wait_merged_ahead_another_pr_landed 'api repos/o/r' repo.json
sc_call wait_merged_ahead_another_pr_landed 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_merged_ahead_another_pr_landed 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_merged_ahead_another_pr_landed)" wait_merged_ahead_another_pr_landed 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED run=$RUN_MG " -- wait 7 --head "$SHA_HEAD" --repo o/r

# Compare diverged/behind must fail closed (13).
sc_init wait_merged_diverged_13
sc_file wait_merged_diverged_13 repo.json '{"default_branch":"main"}'
sc_file wait_merged_diverged_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_merged_diverged_13 comp.json '{"status":"diverged"}'
sc_call wait_merged_diverged_13 'api repos/o/r' repo.json
sc_call wait_merged_diverged_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_merged_diverged_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
run_mq -d "$(sc_dir wait_merged_diverged_13)" wait_merged_diverged_13 13 '^merged-unverified .* diverged' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 4c. Correction 4: temporarily incomplete GitHub state settles on subsequent poll -> exit 0!
sc_init wait_incomplete_then_verified
sc_file wait_incomplete_then_verified repo.json '{"default_branch":"main"}'
sc_file wait_incomplete_then_verified pr-nomc.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 '' '')"
sc_file wait_incomplete_then_verified pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_incomplete_then_verified comp.json '{"status":"ahead"}'
sc_file wait_incomplete_then_verified rules.json "$(mk_rules_queue)"
sc_file wait_incomplete_then_verified runs-empty.json '{"total_count":0,"workflow_runs":[]}'
sc_file wait_incomplete_then_verified runs.json "$(mk_mg_runs 1)"
sc_file wait_incomplete_then_verified att1-prog.json "$(mk_att 1 in_progress null 2026-12-14T10:01:00Z)"
sc_file wait_incomplete_then_verified att1-ok.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_incomplete_then_verified jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0)"
sc_call wait_incomplete_then_verified 'api repos/o/r' repo.json
sc_call wait_incomplete_then_verified 'api graphql *pullRequest*number=7' pr-nomc.json
sc_call wait_incomplete_then_verified 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_incomplete_then_verified "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_incomplete_then_verified 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_incomplete_then_verified "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs-empty.json
sc_call wait_incomplete_then_verified 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_incomplete_then_verified "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_incomplete_then_verified 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_incomplete_then_verified "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_incomplete_then_verified "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1-prog.json
sc_call wait_incomplete_then_verified 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_incomplete_then_verified "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_incomplete_then_verified 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_incomplete_then_verified "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_incomplete_then_verified "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1-ok.json
sc_call wait_incomplete_then_verified "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_incomplete_then_verified)" wait_incomplete_then_verified 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

# 4d. Retroactive rerun protection: post-merge rerun cannot rescue failed attempt 1 (13),
#     post-merge rerun does not break green attempt 1 (0), pre-merge rerun escalates (13).
sc_init wait_post_merge_rerun_cannot_rescue_13
sc_file wait_post_merge_rerun_cannot_rescue_13 repo.json '{"default_branch":"main"}'
sc_file wait_post_merge_rerun_cannot_rescue_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_post_merge_rerun_cannot_rescue_13 comp.json '{"status":"identical"}'
sc_file wait_post_merge_rerun_cannot_rescue_13 rules.json "$(mk_rules_queue)"
sc_file wait_post_merge_rerun_cannot_rescue_13 runs.json "$(mk_mg_runs 2)"
sc_file wait_post_merge_rerun_cannot_rescue_13 att1.json "$(mk_att 1 completed '"failure"' 2026-12-14T10:01:00Z)"
sc_call wait_post_merge_rerun_cannot_rescue_13 'api repos/o/r' repo.json
sc_call wait_post_merge_rerun_cannot_rescue_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_post_merge_rerun_cannot_rescue_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_post_merge_rerun_cannot_rescue_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_post_merge_rerun_cannot_rescue_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_post_merge_rerun_cannot_rescue_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
run_mq -d "$(sc_dir wait_post_merge_rerun_cannot_rescue_13)" wait_post_merge_rerun_cannot_rescue_13 13 '^merged-unverified .*detail=attempt 1 .* failure' -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_post_merge_rerun_after_green_ok
sc_file wait_post_merge_rerun_after_green_ok repo.json '{"default_branch":"main"}'
sc_file wait_post_merge_rerun_after_green_ok pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_post_merge_rerun_after_green_ok comp.json '{"status":"identical"}'
sc_file wait_post_merge_rerun_after_green_ok rules.json "$(mk_rules_queue)"
sc_file wait_post_merge_rerun_after_green_ok runs.json "$(mk_mg_runs 2)"
sc_file wait_post_merge_rerun_after_green_ok att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_post_merge_rerun_after_green_ok att2.json "$(mk_att 2 completed '"success"' 2026-12-14T10:09:00Z)"
sc_file wait_post_merge_rerun_after_green_ok jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0)"
sc_call wait_post_merge_rerun_after_green_ok 'api repos/o/r' repo.json
sc_call wait_post_merge_rerun_after_green_ok 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_post_merge_rerun_after_green_ok 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_post_merge_rerun_after_green_ok)" wait_post_merge_rerun_after_green_ok 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_pre_merge_rerun_13
sc_file wait_pre_merge_rerun_13 repo.json '{"default_branch":"main"}'
sc_file wait_pre_merge_rerun_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_pre_merge_rerun_13 comp.json '{"status":"identical"}'
sc_file wait_pre_merge_rerun_13 rules.json "$(mk_rules_queue)"
sc_file wait_pre_merge_rerun_13 runs.json "$(mk_mg_runs 2)"
sc_file wait_pre_merge_rerun_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_pre_merge_rerun_13 att2.json "$(mk_att 2 completed '"success"' 2026-12-14T10:04:00Z)"
sc_call wait_pre_merge_rerun_13 'api repos/o/r' repo.json
sc_call wait_pre_merge_rerun_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_pre_merge_rerun_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_pre_merge_rerun_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_pre_merge_rerun_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_pre_merge_rerun_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_pre_merge_rerun_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2.json
run_mq -d "$(sc_dir wait_pre_merge_rerun_13)" wait_pre_merge_rerun_13 13 '^merged-unverified .* rerun before merge' -- wait 7 --head "$SHA_HEAD" --repo o/r

# Skipped required task step must fail closed (13).
sc_init wait_skipped_task_13
sc_file wait_skipped_task_13 repo.json '{"default_branch":"main"}'
sc_file wait_skipped_task_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_skipped_task_13 comp.json '{"status":"identical"}'
sc_file wait_skipped_task_13 rules.json "$(mk_rules_queue)"
sc_file wait_skipped_task_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_skipped_task_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_skipped_task_13 jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0 'Run task ci' skipped)"
sc_call wait_skipped_task_13 'api repos/o/r' repo.json
sc_call wait_skipped_task_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_skipped_task_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_skipped_task_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_skipped_task_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_skipped_task_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_skipped_task_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_skipped_task_13)" wait_skipped_task_13 13 '^merged-unverified .* failed required check/step' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 4e. Correction 4: replacement session encountering a surviving local watcher -> exit 20, zero gh calls (even case-variant repo)!
sc_init wait_surviving_watcher_lock
sc_file wait_surviving_watcher_lock repo.json '{"default_branch":"main"}'
sc_file wait_surviving_watcher_lock pr-closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
sc_call wait_surviving_watcher_lock 'api repos/o/r' repo.json
sc_call wait_surviving_watcher_lock 'api graphql *pullRequest*number=7' pr-closed.json
make_sandbox wait_surviving_watcher_lock
(
  PATH="$SB_BIN:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
    MQ_SLEEP=fake MQ_TEST_NOW=1796083200 MQ_TEST_HOLD_AT=wait-locked \
    MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir wait_surviving_watcher_lock)" MQ_TEST_CALLS="$SB_CALLS" \
    "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo o/r
) >"$SB_DIR/w1.out" 2>"$SB_DIR/w1.err" &
w1_pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [ -f "$SB_STATE/held-wait-locked" ] && break
  sleep 0.05
done
w2_rc=0
(
  PATH="$SB_BIN:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
    MQ_SLEEP=fake MQ_TEST_NOW=1796083200 \
    MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir wait_surviving_watcher_lock)" MQ_TEST_CALLS="$SB_CALLS" \
    "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo O/R
) >"$SB_DIR/w2.out" 2>"$SB_DIR/w2.err" || w2_rc=$?
: >"$SB_STATE/release-wait-locked"
w1_rc=0
wait "$w1_pid" || w1_rc=$?
if [ "$w2_rc" -eq 20 ] && grep -Eq 'another watcher \(pid [0-9]+\) is already active' "$SB_DIR/w2.err" && [ "$w1_rc" -eq 11 ]; then
  ok wait_surviving_watcher_refused_20
else
  not_ok wait_surviving_watcher_refused_20 "w1_rc=$w1_rc w2_rc=$w2_rc w2_err=$(cat "$SB_DIR/w2.err")"
fi
assert_calls wait_surviving_watcher_lock '^gh api repos/o/r$' 1

# 4f. Queue removals: failed_checks (10), manual user withdrawal (16), head changed (12), unknown reason (20).
sc_init wait_removed_10
sc_file wait_removed_10 repo.json '{"default_branch":"main"}'
sc_file wait_removed_10 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_removed_10 tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:04:00Z","reason":"failed_checks","actor":{"login":"github-merge-queue"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}')"
sc_file wait_removed_10 runs.json "$(mk_mg_runs 1)"
sc_call wait_removed_10 'api repos/o/r' repo.json
sc_call wait_removed_10 'api graphql *pullRequest*number=7' pr-open.json
sc_call wait_removed_10 'api graphql *timelineItems*number=7' tl.json
sc_call wait_removed_10 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
run_mq -d "$(sc_dir wait_removed_10)" wait_removed_10 10 "^removed pr=7 head=$SHA_HEAD reason=failed_checks group=$SHA_LANDED url=https://github.com/o/r/actions/runs/$RUN_MG\$" -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_withdrawn_16
sc_file wait_withdrawn_16 repo.json '{"default_branch":"main"}'
sc_file wait_withdrawn_16 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_withdrawn_16 tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:04:00Z","reason":"manual","actor":{"login":"the-sarge"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}')"
sc_call wait_withdrawn_16 'api repos/o/r' repo.json
sc_call wait_withdrawn_16 'api graphql *pullRequest*number=7' pr-open.json
sc_call wait_withdrawn_16 'api graphql *timelineItems*number=7' tl.json
run_mq -d "$(sc_dir wait_withdrawn_16)" wait_withdrawn_16 16 "^withdrawn pr=7 head=$SHA_HEAD actor=the-sarge\$" -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_head_changed_12
sc_file wait_head_changed_12 repo.json '{"default_branch":"main"}'
sc_file wait_head_changed_12 pr-moved.json "$(mk_pr_json OPEN false "$SHA_HEAD2" main 0)"
sc_call wait_head_changed_12 'api repos/o/r' repo.json
sc_call wait_head_changed_12 'api graphql *pullRequest*number=7' pr-moved.json
run_mq -d "$(sc_dir wait_head_changed_12)" wait_head_changed_12 12 "^head-changed pr=7 head=$SHA_HEAD live=$SHA_HEAD2\$" -- wait 7 --head "$SHA_HEAD" --repo o/r

# --- 5. mq status ---------------------------------------------------------------------
sc_init status_pr_queued
sc_file status_pr_queued repo.json '{"default_branch":"main"}'
sc_file status_pr_queued pr.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_call status_pr_queued 'api repos/o/r' repo.json
sc_call status_pr_queued 'api graphql *pullRequest*number=7' pr.json
run_mq -d "$(sc_dir status_pr_queued)" status_pr_queued 0 '^\{' -- status 7 --head "$SHA_HEAD" --repo o/r
assert_json status_pr_queued out ".pr == 7 and .state == \"queued\" and .position == 1 and .group_sha == \"$SHA_LANDED\""

sc_init status_pr_open_unqueued
sc_file status_pr_open_unqueued repo.json '{"default_branch":"main"}'
sc_file status_pr_open_unqueued pr.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file status_pr_open_unqueued tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:04:00Z","reason":"failed_checks","actor":{"login":"github-merge-queue"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}')"
sc_file status_pr_open_unqueued runs.json "$(mk_mg_runs 1)"
sc_call status_pr_open_unqueued 'api repos/o/r' repo.json
sc_call status_pr_open_unqueued 'api graphql *pullRequest*number=7' pr.json
sc_call status_pr_open_unqueued 'api graphql *timelineItems*number=7' tl.json
sc_call status_pr_open_unqueued "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
run_mq -d "$(sc_dir status_pr_open_unqueued)" status_pr_open_unqueued 0 '^\{' -- status 7 --head "$SHA_HEAD" --repo o/r
assert_json status_pr_open_unqueued out ".state == \"open-unqueued\" and .last_removal_reason == \"failed_checks\" and .run_url == \"https://github.com/o/r/actions/runs/$RUN_MG\""

sc_init status_queue_table
sc_file status_queue_table repo.json '{"default_branch":"main"}'
sc_file status_queue_table q.json '{"data":{"repository":{"mergeQueue":{"entries":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"position":1,"state":"AWAITING_CHECKS","headCommit":{"oid":"'"$SHA_LANDED"'"},"pullRequest":{"number":7,"headRefOid":"'"$SHA_HEAD"'"}}]}}}}}'
sc_call status_queue_table 'api repos/o/r' repo.json
sc_call status_queue_table 'api graphql *mergeQueue*branch=main' q.json
run_mq -d "$(sc_dir status_queue_table)" status_queue_table 0 "^1 7 AWAITING_CHECKS $SHA_HEAD $SHA_LANDED\$" -- status --repo o/r

# --- 6. Additional edge-case regressions (Corrections 3 & 4) --------------------------
# 6a. PR checks pending then completed -> sleeps 120s then admits.
setup_enq_base enq_pr_wait_then_admit "$base_plain"
sc_file enq_pr_wait_then_admit runs-prog.json "$(mk_pr_runs in_progress null)"
sc_call enq_pr_wait_then_admit 'api repos/o/r' repo.json
sc_call enq_pr_wait_then_admit 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_pr_wait_then_admit 'api graphql *pullRequest*number=7' pr.json
sc_call enq_pr_wait_then_admit 'api repos/o/r/branches/main' branch.json
sc_call enq_pr_wait_then_admit 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_pr_wait_then_admit 'api graphql *timelineItems*number=7' tl.json
sc_call enq_pr_wait_then_admit "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-prog.json
sc_call enq_pr_wait_then_admit 'api graphql *pullRequest*number=7' pr.json
sc_call enq_pr_wait_then_admit 'api repos/o/r/branches/main' branch.json
sc_call enq_pr_wait_then_admit "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_pr_wait_then_admit "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_pr_wait_then_admit 'api graphql *timelineItems*number=7' tl.json
sc_call enq_pr_wait_then_admit 'api repos/o/r/branches/main' branch.json
sc_call enq_pr_wait_then_admit 'api graphql *pullRequest*number=7' pr.json
sc_call enq_pr_wait_then_admit 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_pr_wait_then_admit)" enq_pr_wait_then_admit 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_pr_wait_then_admit '^sleep 120$' 1
assert_calls enq_pr_wait_then_admit 'enqueuePullRequest' 1

# 6b. Missing assessed-base commit in local git fails closed (exit 20, zero mutation).
setup_enq_base enq_missing_base_commit_20 "$SHA_BASE2"
sc_call enq_missing_base_commit_20 'api repos/o/r' repo.json
sc_call enq_missing_base_commit_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_missing_base_commit_20 'api graphql *pullRequest*number=7' pr.json
sc_call enq_missing_base_commit_20 'api repos/o/r/branches/main' branch.json
sc_call enq_missing_base_commit_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_missing_base_commit_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_missing_base_commit_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_missing_base_commit_20 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -C "$co_plain" -d "$(sc_dir enq_missing_base_commit_20)" -e 'not found in local git checkout' enq_missing_base_commit_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$SHA_BASE2"
assert_calls enq_missing_base_commit_20 'enqueuePullRequest' 0

# 6c. Health script reports contradictory main_sha vs confirmed tip -> exit 15, zero mutation.
co_hmismatch="$t/co-health-mismatch"
mk_repo_git "$co_hmismatch" 'printf "{\"state\":\"green\",\"main_sha\":\"'"$SHA_BASE2"'\",\"incident\":null}\n"'
base_hmismatch=$MK_BASE_SHA
setup_enq_base enq_health_rev_mismatch "$base_hmismatch" ci-health
sc_call enq_health_rev_mismatch 'api repos/o/r' repo.json
sc_call enq_health_rev_mismatch 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_rev_mismatch 'api graphql *pullRequest*number=7' pr.json
sc_call enq_health_rev_mismatch 'api repos/o/r/branches/main' branch.json
sc_call enq_health_rev_mismatch 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_rev_mismatch 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_rev_mismatch "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_rev_mismatch "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_health_rev_mismatch 'api repos/o/r/branches/main' branch.json
run_mq -C "$co_hmismatch" -d "$(sc_dir enq_health_rev_mismatch)" enq_health_rev_mismatch 15 '^refused: health-revision-mismatch' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hmismatch"
assert_calls enq_health_rev_mismatch 'enqueuePullRequest' 0

# 6d. Job completed_at > mergedAt or Placeholder step present -> exit 13 (merged-unverified).
sc_init wait_job_after_merge_13
sc_file wait_job_after_merge_13 repo.json '{"default_branch":"main"}'
sc_file wait_job_after_merge_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_job_after_merge_13 comp.json '{"status":"identical"}'
sc_file wait_job_after_merge_13 rules.json "$(mk_rules_queue)"
sc_file wait_job_after_merge_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_job_after_merge_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_job_after_merge_13 jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:06:00Z 0)"
sc_call wait_job_after_merge_13 'api repos/o/r' repo.json
sc_call wait_job_after_merge_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_job_after_merge_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_job_after_merge_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_job_after_merge_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_job_after_merge_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_job_after_merge_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_job_after_merge_13)" wait_job_after_merge_13 13 '^merged-unverified .* failed required check/step/timestamp' -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_placeholder_step_13
sc_file wait_placeholder_step_13 repo.json '{"default_branch":"main"}'
sc_file wait_placeholder_step_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_placeholder_step_13 comp.json '{"status":"identical"}'
sc_file wait_placeholder_step_13 rules.json "$(mk_rules_queue)"
sc_file wait_placeholder_step_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_placeholder_step_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_placeholder_step_13 jobs.json '{"total_count":1,"jobs":[{"id":1001,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:30Z","steps":[{"name":"Placeholder","conclusion":"success"},{"name":"Run task ci","conclusion":"success"}]}]}'
sc_call wait_placeholder_step_13 'api repos/o/r' repo.json
sc_call wait_placeholder_step_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_placeholder_step_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_placeholder_step_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_placeholder_step_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_placeholder_step_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_placeholder_step_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_placeholder_step_13)" wait_placeholder_step_13 13 '^merged-unverified .* failed required check/step/timestamp' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 6e. Stale watcher lock from dead PID is cleaned safely.
sc_init wait_stale_lock_cleaned
sc_file wait_stale_lock_cleaned repo.json '{"default_branch":"main"}'
sc_file wait_stale_lock_cleaned pr-closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
sc_call wait_stale_lock_cleaned 'api repos/o/r' repo.json
sc_call wait_stale_lock_cleaned 'api graphql *pullRequest*number=7' pr-closed.json
make_sandbox wait_stale_lock_cleaned
repo_hash=$(printf 'o/r' | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)
stale_lock="$SB_HOME/.local/state/mq-watch/$repo_hash/pr-7-$SHA_HEAD.lock"
mkdir -p "$stale_lock"
printf '999999\n' >"$stale_lock/pid"
rc=0
(
  PATH="$SB_BIN:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
    MQ_SLEEP=fake MQ_TEST_NOW=1796083200 \
    MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir wait_stale_lock_cleaned)" MQ_TEST_CALLS="$SB_CALLS" \
    "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo o/r
) >"$SB_DIR/out" 2>"$SB_DIR/err" || rc=$?
if [ "$rc" -eq 11 ] && [ ! -d "$stale_lock" ]; then
  ok wait_stale_lock_cleaned
else
  not_ok wait_stale_lock_cleaned "rc=$rc lock_exists=$([ -d "$stale_lock" ] && echo yes || echo no) err=$(cat "$SB_DIR/err")"
fi

# --- 7. Preflight regressions (Spec & Counterexample findings) ------------------------
# 7a. Persistent timeline failure in mq wait escalates 20 after 30m with exponential backoff.
sc_init wait_timeline_err_timeout_20
sc_file wait_timeline_err_timeout_20 repo.json '{"default_branch":"main"}'
sc_file wait_timeline_err_timeout_20 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_call wait_timeline_err_timeout_20 'api repos/o/r' repo.json
sc_call wait_timeline_err_timeout_20 'api graphql *mergeQueueEntry*number=7' pr-open.json*6
sc_call wait_timeline_err_timeout_20 'api graphql *timelineItems*number=7' 500*6
run_mq -d "$(sc_dir wait_timeline_err_timeout_20)" wait_timeline_err_timeout_20 20 '^indeterminate pr=7 .*detail=unreadable-timeline$' -- wait 7 --head "$SHA_HEAD" --repo o/r
assert_calls wait_timeline_err_timeout_20 '^sleep 600$' 2

# 7b. Unparseable att2 timestamp fails closed (13), and queued post-merge rerun retries then passes (0).
sc_init wait_att2_unparseable_13
sc_file wait_att2_unparseable_13 repo.json '{"default_branch":"main"}'
sc_file wait_att2_unparseable_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_att2_unparseable_13 comp.json '{"status":"identical"}'
sc_file wait_att2_unparseable_13 rules.json "$(mk_rules_queue)"
sc_file wait_att2_unparseable_13 runs.json "$(mk_mg_runs 2)"
sc_file wait_att2_unparseable_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_att2_unparseable_13 att2.json "$(mk_att 2 completed '"success"' 2026-12-14T10:04:00+00:00)"
sc_call wait_att2_unparseable_13 'api repos/o/r' repo.json
sc_call wait_att2_unparseable_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_att2_unparseable_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_att2_unparseable_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_att2_unparseable_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_att2_unparseable_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_att2_unparseable_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2.json
run_mq -d "$(sc_dir wait_att2_unparseable_13)" wait_att2_unparseable_13 13 '^merged-unverified .* rerun before merge or has unparseable' -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_att2_queued_then_post_merge_ok
sc_file wait_att2_queued_then_post_merge_ok repo.json '{"default_branch":"main"}'
sc_file wait_att2_queued_then_post_merge_ok pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_att2_queued_then_post_merge_ok comp.json '{"status":"identical"}'
sc_file wait_att2_queued_then_post_merge_ok rules.json "$(mk_rules_queue)"
sc_file wait_att2_queued_then_post_merge_ok runs.json "$(mk_mg_runs 2)"
sc_file wait_att2_queued_then_post_merge_ok att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_att2_queued_then_post_merge_ok att2-q.json '{"id":'"$RUN_MG"',"run_attempt":2,"head_sha":"'"$SHA_LANDED"'","status":"queued","conclusion":null,"created_at":"2026-12-14T10:00:05Z","run_started_at":null}'
sc_file wait_att2_queued_then_post_merge_ok att2-ok.json "$(mk_att 2 in_progress null 2026-12-14T10:06:00Z)"
sc_file wait_att2_queued_then_post_merge_ok jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0)"
sc_call wait_att2_queued_then_post_merge_ok 'api repos/o/r' repo.json
sc_call wait_att2_queued_then_post_merge_ok 'api graphql *pullRequest*number=7' pr-merged.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/compare/$SHA_LANDED...main" comp.json*2
sc_call wait_att2_queued_then_post_merge_ok 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2-q.json
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2-ok.json
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_att2_queued_then_post_merge_ok)" wait_att2_queued_then_post_merge_ok 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

# 7c. Non-15368 required check fails closed in enqueue (15) and wait (13).
setup_enq_base enq_unpinned_integration_15 "$base_plain"
sc_file enq_unpinned_integration_15 rules.json '[{"type":"merge_queue","parameters":{"merge_method":"SQUASH"}},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci-required","integration_id":15368},{"context":"ci-health","integration_id":null}]}}]'
sc_call enq_unpinned_integration_15 'api repos/o/r' repo.json
sc_call enq_unpinned_integration_15 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
run_mq -C "$co_plain" -d "$(sc_dir enq_unpinned_integration_15)" enq_unpinned_integration_15 15 '^refused: required status checks .*integration_id 15368' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"

# 7d. Two open PRs sharing same head branch/SHA escalates (20, zero mutation).
setup_enq_base enq_duplicate_open_pr_20 "$base_plain"
sc_file enq_duplicate_open_pr_20 openprs.json '[{"number":6,"head":{"sha":"'"$SHA_HEAD"'"}},{"number":7,"head":{"sha":"'"$SHA_HEAD"'"}}]'
sc_call enq_duplicate_open_pr_20 'api repos/o/r' repo.json
sc_call enq_duplicate_open_pr_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_duplicate_open_pr_20 'api graphql *pullRequest*number=7' pr.json
sc_call enq_duplicate_open_pr_20 'api repos/o/r/branches/main' branch.json
sc_call enq_duplicate_open_pr_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
run_mq -C "$co_plain" -d "$(sc_dir enq_duplicate_open_pr_20)" -e 'multiple open PRs share head branch' enq_duplicate_open_pr_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_duplicate_open_pr_20 'enqueuePullRequest' 0

# 7e. head_index == -1 (head missing from timeline) does not match older events.
sc_init wait_missing_head_tl_ignores_stale_removal
sc_file wait_missing_head_tl_ignores_stale_removal repo.json '{"default_branch":"main"}'
sc_file wait_missing_head_tl_ignores_stale_removal pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_missing_head_tl_ignores_stale_removal tl.json '{"data":{"repository":{"pullRequest":{"timelineItems":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"__typename":"PullRequestCommit","commit":{"oid":"'"$SHA_HEAD2"'"}},{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T09:00:00Z","reason":"failed_checks","actor":{"login":"github-merge-queue"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}]}}}}}'
sc_call wait_missing_head_tl_ignores_stale_removal 'api repos/o/r' repo.json
sc_call wait_missing_head_tl_ignores_stale_removal 'api graphql *mergeQueueEntry*number=7' pr-open.json*4
sc_call wait_missing_head_tl_ignores_stale_removal 'api graphql *timelineItems*number=7' tl.json*4
run_mq -d "$(sc_dir wait_missing_head_tl_ignores_stale_removal)" wait_missing_head_tl_ignores_stale_removal 20 '^indeterminate pr=7 .*detail=unqueued-without-removal-event$' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 7f. Same-head re-enqueue ignores earlier attempt's RemovedFromMergeQueueEvent before AddedToMergeQueueEvent.
sc_init wait_reenqueue_ignores_prior_removal
sc_file wait_reenqueue_ignores_prior_removal repo.json '{"default_branch":"main"}'
sc_file wait_reenqueue_ignores_prior_removal pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_reenqueue_ignores_prior_removal pr-closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
sc_file wait_reenqueue_ignores_prior_removal tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"AddedToMergeQueueEvent","createdAt":"2026-12-14T10:01:00Z"},{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:02:00Z","reason":"failed_checks","actor":{"login":"github-merge-queue"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}},{"__typename":"AddedToMergeQueueEvent","createdAt":"2026-12-14T10:03:00Z"}')"
sc_call wait_reenqueue_ignores_prior_removal 'api repos/o/r' repo.json
sc_call wait_reenqueue_ignores_prior_removal 'api graphql *mergeQueueEntry*number=7' pr-open.json
sc_call wait_reenqueue_ignores_prior_removal 'api graphql *timelineItems*number=7' tl.json
sc_call wait_reenqueue_ignores_prior_removal 'api graphql *mergeQueueEntry*number=7' pr-closed.json
run_mq -d "$(sc_dir wait_reenqueue_ignores_prior_removal)" wait_reenqueue_ignores_prior_removal 11 "^closed pr=7 head=$SHA_HEAD\$" -- wait 7 --head "$SHA_HEAD" --repo o/r

# 7g. refs/* rejected on --base.
run_mq -e 'must be a branch name, not a refs/\* path' mode_rejects_refs_prefix 2 '^$' -- mode --repo o/r --base refs/heads/main

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
