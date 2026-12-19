#!/usr/bin/env bash
# Offline regression suite for _shared/scripts/mq (macOS /bin/bash 3.2 & Linux bash).
# Every gh call goes through testdata/mq/fake-gh; mq sleeps use the fake clock.
# Harness synchronization in the concurrent-reader checks uses real sleeps.
# shellcheck disable=SC2016 # snippets and jq scripts are single-quoted on purpose
set -euo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset MQ_SLEEP MQ_TEST_NOW MQ_TEST_STATE MQ_TEST_CALLS MQ_TEST_SCENARIO GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO

here=$(cd "$(dirname "$0")" && pwd -P)
mq="$here/mq"
fake_gh="$here/testdata/mq/fake-gh"

t=$(mktemp -d "${TMPDIR:-/tmp}/test-mq.XXXXXX")
completed=0
cleanup() {
  local cleanup_rc=$?
  # A setup error may arrive after the first watcher started but before its
  # hold marker exists. Release every sandbox and join before removing it.
  if [ "$completed" != 1 ]; then
    local state
    for state in "$t"/s/*/state; do
      if [ -d "$state" ]; then : >"$state/release-wait-locked" || true; fi
    done
    wait || true
  fi
  rm -rf "$t"
  if [ "$cleanup_rc" -eq 0 ] && [ "$completed" -ne 1 ]; then
    printf 'FAIL test-mq.sh exited prematurely before final verdict\n' >&2
    cleanup_rc=1
  fi
  exit "$cleanup_rc"
}
trap cleanup EXIT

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

check_unconsumed() { # <out-var> <rc-var> <state> <scen> <calls>
  local _cu_out='' _cu_rc=0
  _cu_out=$(MQ_TEST_STATE="$3" MQ_TEST_SCENARIO="$4" MQ_TEST_CALLS="$5" "$BASH" "$fake_gh" __mq_unconsumed 2>&1) || _cu_rc=$?
  printf -v "$1" '%s' "$_cu_out"
  printf -v "$2" '%s' "$_cu_rc"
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
  local unconsumed='' unconsumed_rc=0
  check_unconsumed unconsumed unconsumed_rc "$SB_STATE" "$scen" "$SB_CALLS"
  if [ "$unconsumed_rc" -ne 0 ]; then
    errs="${errs:+$errs; }fake-gh __mq_unconsumed failed (exit $unconsumed_rc): $(printf '%s' "$unconsumed" | tr '\n' ' ')"
  elif [ -n "$unconsumed" ]; then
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
repo_json='{"default_branch":"main","full_name":"o/r","node_id":"R_1"}'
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
  printf '{"data":{"repository":{"id":"R_1","nameWithOwner":"o/r","pullRequest":{"id":"PR_7","state":"%s","isDraft":%s,"headRefOid":"%s","headRefName":"feat/x","baseRefName":"%s","mergeable":"%s","mergedAt":%s,"mergeCommit":%s,"headRepository":{"id":"R_1","nameWithOwner":"%s"},"autoMergeRequest":%s,"mergeQueueEntry":%s}}}}' \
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
for tool in env bash jq git awk grep sed tr cat rm mkdir gnumkdir rmdir mv mktemp cut date shasum sha256sum sleep; do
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
  sc_file "$n" repo.json "$repo_json"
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
check_admission() {
  local n=$1 spelling=$2
  shift 2
  setup_enq_base "$n" "$base_plain"
  sc_call "$n" "api repos/$spelling" repo.json
  sc_call "$n" 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
  sc_call "$n" 'api graphql *pullRequest*number=7' pr.json
  sc_call "$n" 'api repos/o/r/branches/main' branch.json
  sc_call "$n" 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
  sc_call "$n" 'api graphql *timelineItems*number=7' tl.json
  sc_call "$n" "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
  sc_call "$n" "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
  sc_call "$n" 'api repos/o/r/branches/main' branch.json
  sc_call "$n" 'api graphql *mergeQueueEntry*number=7' pr.json
  sc_call "$n" 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
  sc_call "$n" 'api graphql *timelineItems*number=7' tl.json
  sc_call "$n" "api graphql *enqueuePullRequest*id=PR_7 -f head=$SHA_HEAD" enq.json
  run_mq -C "$co_plain" -d "$(sc_dir "$n")" "$n" 0 "^admitted pr=7 head=$SHA_HEAD entry=MQE_new1 position=1\$" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain" "$@"
  assert_calls "$n" 'enqueuePullRequest' 1
}

check_admission enq_plain_ok o/r
check_admission enq_case O/R --repo O/R
check_admission enq_alias o/old --repo o/old --base main
git -C "$co_plain" remote set-url origin git@github.com:o/old.git
check_admission enq_origin_alias o/old
git -C "$co_plain" remote set-url origin https://github.com/o/r.git

check_rejected_identity() {
  local n=$1 filter=$2 rc=$3
  setup_enq_base "$n" "$base_plain"
  sc_call "$n" 'api repos/o/old' repo.json
  sc_call "$n" 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
  sc_file "$n" changed.json "$(jq -c "$filter" "$(sc_dir "$n")/pr.json")"
  sc_call "$n" 'api graphql *mergeQueueEntry*number=7' changed.json
  if [ "$rc" = 15 ]; then
    run_mq -d "$(sc_dir "$n")" "$n" 15 '^refused: fork-pr' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain" --repo o/old
  else
    run_mq -d "$(sc_dir "$n")" -e 'repository identity' "$n" 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain" --repo o/old
  fi
  assert_calls "$n" 'enqueuePullRequest' 0
}
check_rejected_identity enq_fork '.data.repository.pullRequest.headRepository={id:"R_2",nameWithOwner:"fork/r"}' 15
check_rejected_identity enq_managed_fork '.data.repository.pullRequest.headRepository={id:"R_2",nameWithOwner:"jane_corp/r"}' 15
check_rejected_identity enq_target_conflict '.data.repository.id="R_2"' 20
check_rejected_identity enq_head_conflict '.data.repository.pullRequest.headRepository.id="R_2"' 20
check_rejected_identity enq_head_missing 'del(.data.repository.pullRequest.headRepository.id)' 20

# The last eligibility read must still identify the same repository.
setup_enq_base enq_changed_identity "$base_plain"
sc_file enq_changed_identity changed.json "$(jq -c '.data.repository.id="R_2"' "$(sc_dir enq_plain_ok)/pr.json")"
sed '/ jobs.json$/q' "$(sc_dir enq_plain_ok)/calls" >"$(sc_dir enq_changed_identity)/calls"
sc_call enq_changed_identity 'api graphql *mergeQueueEntry*number=7' changed.json
run_mq -C "$co_plain" -d "$(sc_dir enq_changed_identity)" -e 'repository identity' enq_changed_identity 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_changed_identity 'enqueuePullRequest' 0

# Unsettled jobs remain pending until the original 180-minute deadline.
n=enq_jobs_never_settle
setup_enq_base "$n" "$base_plain"
sc_file "$n" jobs.json '{"total_count":0,"jobs":[]}'
sc_call "$n" 'api repos/o/r' repo.json
sc_call "$n" 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call "$n" 'api graphql *mergeQueueEntry*number=7' 'pr.json*91'
sc_call "$n" 'api repos/o/r/branches/main' 'branch.json*91'
sc_call "$n" 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call "$n" 'api graphql *timelineItems*number=7' tl.json
sc_call "$n" "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" 'runs.json*90'
sc_call "$n" "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" 'jobs.json*90'
run_mq -C "$co_plain" -d "$(sc_dir "$n")" -e 'timed out waiting for post-ready' "$n" 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls "$n" '^sleep 120$' 90
assert_calls "$n" 'enqueuePullRequest' 0
assert_json "$n" state/clock '. == 1796094000'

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
sc_call enq_health_green_nested 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_health_green_nested 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_green_nested 'api graphql *timelineItems*number=7' tl.json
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
sc_call enq_health_auth_ok 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_health_auth_ok 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_auth_ok 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_auth_ok 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_hauth" -d "$(sc_dir enq_health_auth_ok)" enq_health_auth_ok 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hauth"
assert_calls enq_health_auth_ok 'enqueuePullRequest' 1

# 3d. Target advances AFTER health verification (including during final timeline read) -> exit 14 base-moved with zero mutation (Correction 3, C-007).
setup_enq_base enq_base_moved_after_health "$base_hgreen" ci-health
sc_file enq_base_moved_after_health branch2.json '{"commit":{"sha":"'"$SHA_BASE2"'"}}'
sc_call enq_base_moved_after_health 'api repos/o/r' repo.json
sc_call enq_base_moved_after_health 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_base_moved_after_health 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_base_moved_after_health 'api repos/o/r/branches/main' branch.json
sc_call enq_base_moved_after_health 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_base_moved_after_health 'api graphql *timelineItems*number=7' tl.json
sc_call enq_base_moved_after_health "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_base_moved_after_health "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_base_moved_after_health 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_base_moved_after_health 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_base_moved_after_health 'api graphql *timelineItems*number=7' tl.json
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
sc_call enq_uncertain_transport 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_uncertain_transport 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_uncertain_transport 'api graphql *timelineItems*number=7' tl.json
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
sc_call enq_stale_head_12 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_stale_head_12 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_stale_head_12 'api graphql *timelineItems*number=7' tl.json
sc_call enq_stale_head_12 'api graphql *enqueuePullRequest*' 200:err.json
run_mq -C "$co_plain" -d "$(sc_dir enq_stale_head_12)" enq_stale_head_12 12 '^head-changed:' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"

# 3g. Outside checkout when repo declares scripts/main-ci-health.sh -> fails closed BEFORE polling (exit 2; C-019).
setup_enq_base enq_outside_co_health_refused "$SHA_BASE"
sc_call enq_outside_co_health_refused 'api repos/o/r' repo.json
sc_call enq_outside_co_health_refused 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_outside_co_health_refused 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_outside_co_health_refused 'api repos/o/r/branches/main' branch.json
sc_call enq_outside_co_health_refused "api repos/o/r/contents/scripts/main-ci-health.sh?ref=$SHA_BASE" 200
run_mq -d "$(sc_dir enq_outside_co_health_refused)" -e 'pass --checkout DIR' enq_outside_co_health_refused 2 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$SHA_BASE" --repo o/r
assert_calls enq_outside_co_health_refused 'enqueuePullRequest' 0
assert_calls enq_outside_co_health_refused 'actions/runs' 0

# --- 4. mq wait -----------------------------------------------------------------------
mk_mg_runs() { # <run_attempt> [target] [pr]
  printf '{"total_count":1,"workflow_runs":[{"id":%s,"path":".github/workflows/ci.yml","event":"merge_group","head_branch":"gh-readonly-queue/%s/pr-%s-%s","head_sha":"%s","status":"completed","conclusion":"success","run_attempt":%s,"html_url":"https://github.com/o/r/actions/runs/%s"}]}' \
    "$RUN_MG" "${2:-main}" "${3:-7}" "$SHA_BASE" "$SHA_LANDED" "$1" "$RUN_MG"
}
mk_att() { # <att> <status> <conclusion> <started_at> [head_sha]
  printf '{"id":%s,"run_attempt":%s,"head_sha":"%s","status":"%s","conclusion":%s,"run_started_at":"%s"}' \
    "$RUN_MG" "$1" "${5:-$SHA_LANDED}" "$2" "$3" "$4"
}
mk_ci_yml_contents() { # [with_health:0|1]
  local yml='name: ci\njobs:\n  ci-required:\n    runs-on: ubuntu-latest\n'
  if [ "${1:-0}" = 1 ]; then
    yml="${yml}  ci-health:\n    needs: [ci-required]\n    runs-on: ubuntu-latest\n"
  fi
  printf '%b' "$yml" | jq -Rs '{encoding: "base64", content: @base64}'
}

# 4a. Normal merged verification (identical ancestry, ci-required + ci-health both pass).
sc_init wait_merged_identical
sc_file wait_merged_identical repo.json "$repo_json"
sc_file wait_merged_identical pr-live.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_merged_identical pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_merged_identical comp.json '{"status":"identical"}'
sc_file wait_merged_identical rules.json "$(mk_rules_queue ci-health)"
sc_file wait_merged_identical runs.json "$(mk_mg_runs 1)"
sc_file wait_merged_identical att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_merged_identical ci.json "$(mk_ci_yml_contents 1)"
sc_file wait_merged_identical jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 1)"
sc_call wait_merged_identical 'api repos/o/r' repo.json
sc_call wait_merged_identical 'api graphql *pullRequest*number=7' pr-live.json
sc_call wait_merged_identical 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_merged_identical "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_merged_identical 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_merged_identical "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_merged_identical "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_merged_identical "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_merged_identical "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_merged_identical)" wait_merged_identical 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED run=$RUN_MG " -- wait 7 --head "$SHA_HEAD" --repo o/r
assert_calls wait_merged_identical '^sleep 120$' 1

# 4b. Correction 1: another PR lands on main before verification (compare/{landed}...main -> ahead)!
sc_init wait_merged_ahead_another_pr_landed
sc_file wait_merged_ahead_another_pr_landed repo.json "$repo_json"
sc_file wait_merged_ahead_another_pr_landed pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_merged_ahead_another_pr_landed comp.json '{"status":"ahead","ahead_by":2,"behind_by":0}'
sc_file wait_merged_ahead_another_pr_landed rules.json "$(mk_rules_queue ci-health)"
sc_file wait_merged_ahead_another_pr_landed runs.json "$(mk_mg_runs 1)"
sc_file wait_merged_ahead_another_pr_landed att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_merged_ahead_another_pr_landed ci.json "$(mk_ci_yml_contents 1)"
sc_file wait_merged_ahead_another_pr_landed jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 1)"
sc_call wait_merged_ahead_another_pr_landed 'api repos/o/r' repo.json
sc_call wait_merged_ahead_another_pr_landed 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_merged_ahead_another_pr_landed 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_merged_ahead_another_pr_landed "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_merged_ahead_another_pr_landed)" wait_merged_ahead_another_pr_landed 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED run=$RUN_MG " -- wait 7 --head "$SHA_HEAD" --repo o/r

# Explicit null means GitHub reports an unavailable head. Omission is incomplete.
merged_scenario=$(sc_dir wait_merged_ahead_another_pr_landed)
for field in absent missing_id unavailable; do
  n="wait_merged_head_$field"
  sc_init "$n"
  case $field in
    absent) edit='del(.headRepository)' ;;
    missing_id) edit='del(.headRepository.id)' ;;
    unavailable) edit='.headRepository=null' ;;
  esac
  if [ "$field" = unavailable ]; then
    cp "$merged_scenario"/* "$(sc_dir "$n")/"
  else
    sc_file "$n" repo.json "$repo_json"
    sc_call "$n" 'api repos/o/r' repo.json
    sc_call "$n" 'api graphql *pullRequest*number=7' pr-merged.json
  fi
  sc_file "$n" pr-merged.json "$(jq ".data.repository.pullRequest |= ($edit)" "$merged_scenario/pr-merged.json")"
  if [ "$field" = unavailable ]; then
    run_mq -d "$(sc_dir "$n")" "$n" 0 '^merged ' -- wait 7 --head "$SHA_HEAD" --repo o/r
  else
    run_mq -d "$(sc_dir "$n")" -e 'repository identity' "$n" 20 '^$' -- wait 7 --head "$SHA_HEAD" --repo o/r
    assert_calls "$n" '/compare/|/actions/' 0
  fi
done

# Compare diverged/behind must fail closed (13).
sc_init wait_merged_diverged_13
sc_file wait_merged_diverged_13 repo.json "$repo_json"
sc_file wait_merged_diverged_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_merged_diverged_13 comp.json '{"status":"diverged"}'
sc_call wait_merged_diverged_13 'api repos/o/r' repo.json
sc_call wait_merged_diverged_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_merged_diverged_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
run_mq -d "$(sc_dir wait_merged_diverged_13)" wait_merged_diverged_13 13 '^merged-unverified .* diverged' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 4c. Correction 4: temporarily incomplete GitHub state settles on subsequent poll -> exit 0!
sc_init wait_incomplete_then_verified
sc_file wait_incomplete_then_verified repo.json "$repo_json"
sc_file wait_incomplete_then_verified pr-nomc.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 '' '')"
sc_file wait_incomplete_then_verified pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_incomplete_then_verified comp.json '{"status":"ahead"}'
sc_file wait_incomplete_then_verified rules.json "$(mk_rules_queue)"
sc_file wait_incomplete_then_verified runs-empty.json '{"total_count":0,"workflow_runs":[]}'
sc_file wait_incomplete_then_verified runs.json "$(mk_mg_runs 1)"
sc_file wait_incomplete_then_verified att1-prog.json "$(mk_att 1 in_progress null 2026-12-14T10:01:00Z)"
sc_file wait_incomplete_then_verified att1-ok.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_incomplete_then_verified ci.json "$(mk_ci_yml_contents 0)"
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
sc_call wait_incomplete_then_verified "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_incomplete_then_verified "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_incomplete_then_verified)" wait_incomplete_then_verified 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

# 4d. Retroactive rerun protection: post-merge rerun cannot rescue failed attempt 1 (13),
#     post-merge rerun does not break green attempt 1 (0), pre-merge rerun escalates (13).
sc_init wait_post_merge_rerun_cannot_rescue_13
sc_file wait_post_merge_rerun_cannot_rescue_13 repo.json "$repo_json"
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
sc_file wait_post_merge_rerun_after_green_ok repo.json "$repo_json"
sc_file wait_post_merge_rerun_after_green_ok pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_post_merge_rerun_after_green_ok comp.json '{"status":"identical"}'
sc_file wait_post_merge_rerun_after_green_ok rules.json "$(mk_rules_queue)"
sc_file wait_post_merge_rerun_after_green_ok runs.json "$(mk_mg_runs 2)"
sc_file wait_post_merge_rerun_after_green_ok att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_post_merge_rerun_after_green_ok att2.json "$(mk_att 2 completed '"success"' 2026-12-14T10:09:00Z)"
sc_file wait_post_merge_rerun_after_green_ok ci.json "$(mk_ci_yml_contents 0)"
sc_file wait_post_merge_rerun_after_green_ok jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0)"
sc_call wait_post_merge_rerun_after_green_ok 'api repos/o/r' repo.json
sc_call wait_post_merge_rerun_after_green_ok 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_post_merge_rerun_after_green_ok 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_post_merge_rerun_after_green_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_post_merge_rerun_after_green_ok)" wait_post_merge_rerun_after_green_ok 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_pre_merge_rerun_13
sc_file wait_pre_merge_rerun_13 repo.json "$repo_json"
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
sc_file wait_skipped_task_13 repo.json "$repo_json"
sc_file wait_skipped_task_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_skipped_task_13 comp.json '{"status":"identical"}'
sc_file wait_skipped_task_13 rules.json "$(mk_rules_queue)"
sc_file wait_skipped_task_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_skipped_task_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_skipped_task_13 ci.json "$(mk_ci_yml_contents 0)"
sc_file wait_skipped_task_13 jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0 'Run task ci' skipped)"
sc_call wait_skipped_task_13 'api repos/o/r' repo.json
sc_call wait_skipped_task_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_skipped_task_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_skipped_task_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_skipped_task_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_skipped_task_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_skipped_task_13 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_skipped_task_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_skipped_task_13)" wait_skipped_task_13 13 '^merged-unverified .* failed verification \(fail:exec-step-skipped' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 4e. Each watcher has private responses and logs but shares the host lock root.
start_watcher() { # <sandbox> <spelling> <explicit|infer> <mode>
  local n=$1 spelling=$2 meta=$repo_json closed opts=(--repo "$2")
  make_sandbox "$n"
  sc_init "$n"
  closed=$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)
  if [ "$spelling" = o/new ]; then
    # Rename between lookups. The spelling locks are disjoint, only the node ID matches.
    meta='{"default_branch":"main","full_name":"o/new","node_id":"R_1"}'
    closed=$(jq -c '.data.repository.nameWithOwner="o/new"' <<<"$closed")
  elif [ "$spelling" = other/r ]; then
    meta='{"default_branch":"main","full_name":"other/r","node_id":"R_2"}'
    closed=$(jq -c '.data.repository |= (.id="R_2" | .nameWithOwner="other/r")' <<<"$closed")
  fi
  sc_file "$n" repo.json "$meta"
  sc_file "$n" closed.json "$closed"
  sc_call "$n" "api repos/$spelling" repo.json
  sc_call "$n" 'api graphql *mergeQueueEntry*number=7' closed.json
  if [ "$4" = race ]; then
    # Block each first gh call inside the lookup. Both spelling locks must
    # be held before either caller can resolve the shared identity.
    mv "$SB_BIN/gh" "$SB_BIN/gh-real"
    cat >"$SB_BIN/gh" <<'SH'
#!/usr/bin/env bash
set -eu
: >"$MQ_TEST_STATE/looking-up"
while [ ! -f "$MQ_TEST_STATE/release-lookup" ] && [ ! -f "$MQ_TEST_STATE/release-wait-locked" ]; do sleep 0.02; done
exec gh-real "$@"
SH
    chmod +x "$SB_BIN/gh"
  fi
  if [ "$3" = infer ]; then
    git -C "$SB_DIR/cwd" init -q
    git -C "$SB_DIR/cwd" remote add origin "https://github.com/$spelling.git"
    opts=(--base main)
  fi
  (
    cd "$SB_DIR/cwd"
    rc=0
    PATH="$SB_BIN:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$watch_root" \
      MQ_SLEEP=fake MQ_TEST_NOW=1796083200 MQ_TEST_HOLD_AT=wait-locked \
      MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir "$n")" MQ_TEST_CALLS="$SB_CALLS" \
      "$BASH" "$mq" wait 7 --head "$SHA_HEAD" "${opts[@]}" || rc=$?
    echo "$rc" >"$SB_DIR/done"
    exit "$rc"
  ) >"$SB_DIR/out" 2>"$SB_DIR/err" &
}

watch_pair() { # <name> <first spelling> <second spelling> <duplicate|alias|race|renamed|independent>
  local a="$1-a" b="$1-b" watch_root="$t/$1" pa pb poll ra=0 rb=0 ready=0
  local overlap=1 winner loser refusal='another watcher .*already active'
  start_watcher "$a" "$2" explicit "$4"
  pa=$!
  if [ "$4" != race ]; then
    for ((poll=0; poll<200; poll++)); do
      [ -f "$t/s/$a/state/held-wait-locked" ] && break
      sleep 0.05
    done
  fi
  start_watcher "$b" "$3" infer "$4"
  pb=$!
  if [ "$4" = race ]; then
    overlap=0
    for ((poll=0; poll<200; poll++)); do
      if [ -f "$t/s/$a/state/looking-up" ] && [ -f "$t/s/$b/state/looking-up" ]; then
        overlap=1
        break
      fi
      if [ -f "$t/s/$a/state/held-wait-locked" ] || [ -f "$t/s/$b/state/held-wait-locked" ]; then break; fi
      sleep 0.05
    done
    : >"$t/s/$a/state/release-lookup"
    : >"$t/s/$b/state/release-lookup"
  fi
  # A refusal must occur while the winner is held. In a race either may win.
  for ((poll=0; poll<200; poll++)); do
    if [ -f "$t/s/$a/state/held-wait-locked" ] && [ -f "$t/s/$b/state/held-wait-locked" ]; then
      if [ "$4" = independent ]; then ready=1; fi
      break
    elif [ -f "$t/s/$a/state/held-wait-locked" ] && [ -f "$t/s/$b/done" ]; then
      ready=1
      break
    elif [ "$4" = race ] && [ -f "$t/s/$b/state/held-wait-locked" ] && [ -f "$t/s/$a/done" ]; then
      ready=1
      break
    fi
    sleep 0.05
  done
  : >"$t/s/$a/state/release-wait-locked"
  : >"$t/s/$b/state/release-wait-locked"
  wait "$pa" || ra=$?
  wait "$pb" || rb=$?
  if [ -n "$(find "$watch_root" -type f -print)" ]; then
    not_ok "$1" "watcher left lock files behind"
    return
  fi
  if [ "$overlap" != 1 ] || [ "$ready" != 1 ] || [ -s "$t/s/$a/state/errors" ] || [ -s "$t/s/$b/state/errors" ]; then
    not_ok "$1" "overlap=$overlap ready=$ready exits=$ra,$rb $(cat "$t/s/$a/err" "$t/s/$b/err")"
    return
  fi
  if [ "$4" = independent ] && [ "$ra,$rb" = 11,11 ]; then
    assert_calls "$a" mergeQueueEntry 1
    assert_calls "$b" mergeQueueEntry 1
    ok "$1"
    return
  elif [ "$4" != independent ] && [ "$ra,$rb" = 11,20 ]; then
    winner=$a loser=$b
  elif [ "$4" = race ] && [ "$ra,$rb" = 20,11 ]; then
    winner=$b loser=$a
  else
    not_ok "$1" "exits=$ra,$rb"
    return
  fi
  assert_calls "$winner" 'mergeQueueEntry' 1
  if [ "$4" = race ]; then refusal="$refusal|watcher lock mutex .* busy"; fi
  if grep -Eq "$refusal" "$t/s/$loser/err" &&
     { { [ "$4" != renamed ] && [ ! -s "$t/s/$loser/calls.log" ]; } ||
       { [ "$4" != duplicate ] && grep -Eq '^gh api repos/[^/]+/[^/]+$' "$t/s/$loser/calls.log" &&
         [ "$(wc -l <"$t/s/$loser/calls.log")" -eq 1 ]; }; }; then
    ok "$1"
  else
    not_ok "$1" "unexpected loser $(cat "$t/s/$loser/err" "$t/s/$loser/calls.log")"
  fi
}
watch_pair wait_exact o/old o/old duplicate
watch_pair wait_case o/r O/R duplicate
watch_pair wait_alias_second o/r o/old alias
watch_pair wait_alias_first o/old o/r alias
watch_pair wait_alias_race o/old o/r race
watch_pair wait_between_renames o/r o/new renamed
watch_pair wait_distinct o/r other/r independent

for cmd in wait enqueue; do
  for response in incomplete transport; do
    n=identity_${cmd}_$response
    sc_init "$n"
    sc_file "$n" incomplete '{"full_name":"o/r","default_branch":"main"}'
    sc_call "$n" 'api repos/o/old' "$response"
    args=(--base main --repo o/old)
    if [ "$cmd" = enqueue ]; then args+=(--assessed-base "$SHA_BASE"); fi
    run_mq -d "$(sc_dir "$n")" -e 'unreadable repository metadata' "$n" 20 '^$' -- "$cmd" 7 --head "$SHA_HEAD" "${args[@]}"
  done
done

sc_init wait_partial_identity
sc_file wait_partial_identity repo.json "$repo_json"
sc_file wait_partial_identity partial.json '{"data":{"repository":{"id":"R_2","nameWithOwner":"o/r","pullRequest":null}},"errors":[{"message":"not found"}]}'
sc_call wait_partial_identity 'api repos/o/r' repo.json
sc_call wait_partial_identity 'api graphql *mergeQueueEntry*number=7' partial.json
run_mq -d "$(sc_dir wait_partial_identity)" -e 'repository identity' wait_partial_identity 20 '^$' -- wait 7 --head "$SHA_HEAD" --repo o/r
assert_calls wait_partial_identity '^sleep ' 0

sc_init wait_head_conflict
sc_file wait_head_conflict repo.json "$repo_json"
sc_file wait_head_conflict conflict.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1 | jq '.data.repository.pullRequest.headRepository.id="R_2"')"
sc_call wait_head_conflict 'api repos/o/r' repo.json
sc_call wait_head_conflict 'api graphql *mergeQueueEntry*number=7' conflict.json
run_mq -d "$(sc_dir wait_head_conflict)" -e 'repository identity' wait_head_conflict 20 '^$' -- wait 7 --head "$SHA_HEAD" --repo o/r
assert_calls wait_head_conflict '^sleep ' 0

# An execution error is a failed observation. A closed request may have lost its head repository.
sc_init wait_transient
sc_file wait_transient repo.json "$repo_json"
sc_file wait_transient error.json '{"data":null,"errors":[{"type":"INTERNAL","message":"temporarily unavailable"}]}'
sc_file wait_transient closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0 | jq '.data.repository.pullRequest.headRepository=null')"
sc_call wait_transient 'api repos/o/r' repo.json
sc_call wait_transient 'api graphql *mergeQueueEntry*number=7' error.json
sc_call wait_transient 'api graphql *mergeQueueEntry*number=7' closed.json
run_mq -d "$(sc_dir wait_transient)" wait_transient 11 '^closed ' -- wait 7 --head "$SHA_HEAD" --repo o/r
assert_calls wait_transient '^sleep 120$' 1
assert_calls wait_transient 'mergeQueueEntry' 2

# 4f. Queue removals (after observing live queue entry): failed_checks (10), manual withdrawal (16), head changed (12).
sc_init wait_removed_10
sc_file wait_removed_10 repo.json "$repo_json"
sc_file wait_removed_10 pr-queued.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_removed_10 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_removed_10 tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"AddedToMergeQueueEvent","createdAt":"2026-12-14T10:00:00Z"},{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:04:00Z","reason":"failed_checks","actor":{"login":"github-merge-queue"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}')"
sc_file wait_removed_10 runs.json "$(mk_mg_runs 1)"
sc_call wait_removed_10 'api repos/o/r' repo.json
sc_call wait_removed_10 'api graphql *mergeQueueEntry*number=7' pr-queued.json
sc_call wait_removed_10 'api graphql *mergeQueueEntry*number=7' pr-open.json
sc_call wait_removed_10 'api graphql *timelineItems*number=7' tl.json
sc_call wait_removed_10 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
run_mq -d "$(sc_dir wait_removed_10)" wait_removed_10 10 "^removed pr=7 head=$SHA_HEAD reason=failed_checks group=$SHA_LANDED url=https://github.com/o/r/actions/runs/$RUN_MG\$" -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_withdrawn_16
sc_file wait_withdrawn_16 repo.json "$repo_json"
sc_file wait_withdrawn_16 pr-queued.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_withdrawn_16 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_withdrawn_16 tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"AddedToMergeQueueEvent","createdAt":"2026-12-14T10:00:00Z"},{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:04:00Z","reason":"manual","actor":{"login":"the-sarge"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}')"
sc_call wait_withdrawn_16 'api repos/o/r' repo.json
sc_call wait_withdrawn_16 'api graphql *mergeQueueEntry*number=7' pr-queued.json
sc_call wait_withdrawn_16 'api graphql *mergeQueueEntry*number=7' pr-open.json
sc_call wait_withdrawn_16 'api graphql *timelineItems*number=7' tl.json
run_mq -d "$(sc_dir wait_withdrawn_16)" wait_withdrawn_16 16 "^withdrawn pr=7 head=$SHA_HEAD actor=the-sarge\$" -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_head_changed_12
sc_file wait_head_changed_12 repo.json "$repo_json"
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

sc_init status_pr_merged
sc_file status_pr_merged repo.json '{"default_branch":"main"}'
sc_file status_pr_merged pr.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_call status_pr_merged 'api repos/o/r' repo.json
sc_call status_pr_merged 'api graphql *pullRequest*number=7' pr.json
run_mq -d "$(sc_dir status_pr_merged)" status_pr_merged 0 '^\{' -- status 7 --head "$SHA_HEAD" --repo o/r
assert_json status_pr_merged out ".state == \"merged\" and .landed_sha == \"$SHA_LANDED\""

sc_init status_pr_closed
sc_file status_pr_closed repo.json '{"default_branch":"main"}'
sc_file status_pr_closed pr.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
sc_call status_pr_closed 'api repos/o/r' repo.json
sc_call status_pr_closed 'api graphql *pullRequest*number=7' pr.json
run_mq -d "$(sc_dir status_pr_closed)" status_pr_closed 0 '^\{' -- status 7 --head "$SHA_HEAD" --repo o/r
assert_json status_pr_closed out ".state == \"closed\" and has(\"landed_sha\") and .landed_sha == null"

# landed_sha alone separates a PR that landed at another head from one still open.
sc_init status_pr_head_changed_merged
sc_file status_pr_head_changed_merged repo.json '{"default_branch":"main"}'
sc_file status_pr_head_changed_merged pr.json "$(mk_pr_json MERGED false "$SHA_HEAD2" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_call status_pr_head_changed_merged 'api repos/o/r' repo.json
sc_call status_pr_head_changed_merged 'api graphql *pullRequest*number=7' pr.json
run_mq -d "$(sc_dir status_pr_head_changed_merged)" status_pr_head_changed_merged 0 '^\{' -- status 7 --head "$SHA_HEAD" --repo o/r
assert_json status_pr_head_changed_merged out ".state == \"head-changed\" and .live_head == \"$SHA_HEAD2\" and .landed_sha == \"$SHA_LANDED\""

sc_init status_pr_head_changed_open
sc_file status_pr_head_changed_open repo.json '{"default_branch":"main"}'
sc_file status_pr_head_changed_open pr.json "$(mk_pr_json OPEN false "$SHA_HEAD2" main 0)"
sc_call status_pr_head_changed_open 'api repos/o/r' repo.json
sc_call status_pr_head_changed_open 'api graphql *pullRequest*number=7' pr.json
run_mq -d "$(sc_dir status_pr_head_changed_open)" status_pr_head_changed_open 0 '^\{' -- status 7 --head "$SHA_HEAD" --repo o/r
assert_json status_pr_head_changed_open out ".state == \"head-changed\" and .live_head == \"$SHA_HEAD2\" and has(\"landed_sha\") and .landed_sha == null"

sc_init status_queue_table
sc_file status_queue_table repo.json '{"default_branch":"main"}'
sc_file status_queue_table q.json '{"data":{"repository":{"mergeQueue":{"entries":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"position":1,"state":"AWAITING_CHECKS","headCommit":{"oid":"'"$SHA_LANDED"'"},"pullRequest":{"number":7,"headRefOid":"'"$SHA_HEAD"'"}}]}}}}}'
sc_call status_queue_table 'api repos/o/r' repo.json
sc_call status_queue_table 'api graphql *mergeQueue*branch=main' q.json
run_mq -d "$(sc_dir status_queue_table)" status_queue_table 0 "^1 7 AWAITING_CHECKS $SHA_HEAD $SHA_LANDED\$" -- status --repo o/r

# --- 6. Additional edge-case regressions (Corrections 3 & 4) --------------------------
# 6a. PR checks pending then completed -> sleeps 120s then admits.
check_pending_admission() {
  local n=$1 reread=$2
  setup_enq_base "$n" "$base_plain"
  if [ "$reread" = error.json ]; then
    sc_file "$n" error.json "$(jq '.data.repository.pullRequest.headRepository=null | .errors=[{type:"INTERNAL"}]' "$(sc_dir "$n")/pr.json")"
  fi
  sc_file "$n" runs-prog.json "$(mk_pr_runs in_progress null)"
  sc_call "$n" 'api repos/o/r' repo.json
  sc_call "$n" 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
  sc_call "$n" 'api graphql *pullRequest*number=7' pr.json
  sc_call "$n" 'api repos/o/r/branches/main' branch.json
  sc_call "$n" 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
  sc_call "$n" 'api graphql *timelineItems*number=7' tl.json
  sc_call "$n" "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-prog.json
  sc_call "$n" 'api graphql *pullRequest*number=7' "$reread"
  if [ "$reread" = absent.json ]; then
    sc_file "$n" absent.json "$(jq '.data.repository.pullRequest=null' "$(sc_dir "$n")/pr.json")"
    run_mq -C "$co_plain" -d "$(sc_dir "$n")" -e 'repository identity' "$n" 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
    assert_calls "$n" '^sleep 120$' 1
    assert_calls "$n" 'enqueuePullRequest' 0
    return
  fi
  sc_call "$n" 'api repos/o/r/branches/main' branch.json
  sc_call "$n" "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
  sc_call "$n" "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
  sc_call "$n" 'api repos/o/r/branches/main' branch.json
  sc_call "$n" 'api graphql *mergeQueueEntry*number=7' pr.json
  sc_call "$n" 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
  sc_call "$n" 'api graphql *timelineItems*number=7' tl.json
  sc_call "$n" 'api graphql *enqueuePullRequest*' enq.json
  run_mq -C "$co_plain" -d "$(sc_dir "$n")" "$n" 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
  assert_calls "$n" '^sleep 120$' 1
  assert_calls "$n" 'enqueuePullRequest' 1
}
check_pending_admission enq_pr_wait_then_admit pr.json
check_pending_admission enq_transient error.json
check_pending_admission enq_absent_request absent.json

# 6b. Missing assessed-base commit in local git fails closed BEFORE polling (exit 20, zero sleeps/mutations; C-019).
setup_enq_base enq_missing_base_commit_20 "$SHA_BASE2"
sc_call enq_missing_base_commit_20 'api repos/o/r' repo.json
sc_call enq_missing_base_commit_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_missing_base_commit_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_missing_base_commit_20 'api repos/o/r/branches/main' branch.json
run_mq -C "$co_plain" -d "$(sc_dir enq_missing_base_commit_20)" -e 'not found in local git checkout' enq_missing_base_commit_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$SHA_BASE2"
assert_calls enq_missing_base_commit_20 'enqueuePullRequest' 0
assert_calls enq_missing_base_commit_20 'actions/runs' 0

# 6c. Health script reports contradictory main_sha vs confirmed tip -> exit 15, zero mutation (C-013).
co_hmismatch="$t/co-health-mismatch"
mk_repo_git "$co_hmismatch" 'printf "{\"state\":\"green\",\"main_sha\":\"'"$SHA_BASE2"'\",\"incident\":null}\n"'
base_hmismatch=$MK_BASE_SHA
setup_enq_base enq_health_rev_mismatch "$base_hmismatch" ci-health
sc_call enq_health_rev_mismatch 'api repos/o/r' repo.json
sc_call enq_health_rev_mismatch 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_rev_mismatch 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_health_rev_mismatch 'api repos/o/r/branches/main' branch.json
sc_call enq_health_rev_mismatch 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_rev_mismatch 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_rev_mismatch "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_rev_mismatch "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -C "$co_hmismatch" -d "$(sc_dir enq_health_rev_mismatch)" enq_health_rev_mismatch 15 '^refused: health-revision-mismatch' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hmismatch"
assert_calls enq_health_rev_mismatch 'enqueuePullRequest' 0

# 6d. Job completed_at > mergedAt or Placeholder step present -> exit 13 (merged-unverified).
sc_init wait_job_after_merge_13
sc_file wait_job_after_merge_13 repo.json "$repo_json"
sc_file wait_job_after_merge_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_job_after_merge_13 comp.json '{"status":"identical"}'
sc_file wait_job_after_merge_13 rules.json "$(mk_rules_queue)"
sc_file wait_job_after_merge_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_job_after_merge_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_job_after_merge_13 ci.json "$(mk_ci_yml_contents 0)"
sc_file wait_job_after_merge_13 jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:06:00Z 0)"
sc_call wait_job_after_merge_13 'api repos/o/r' repo.json
sc_call wait_job_after_merge_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_job_after_merge_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_job_after_merge_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_job_after_merge_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_job_after_merge_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_job_after_merge_13 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_job_after_merge_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_job_after_merge_13)" wait_job_after_merge_13 13 '^merged-unverified .* failed verification \(fail:completed-after-merge' -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_placeholder_step_13
sc_file wait_placeholder_step_13 repo.json "$repo_json"
sc_file wait_placeholder_step_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_placeholder_step_13 comp.json '{"status":"identical"}'
sc_file wait_placeholder_step_13 rules.json "$(mk_rules_queue)"
sc_file wait_placeholder_step_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_placeholder_step_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_placeholder_step_13 ci.json "$(mk_ci_yml_contents 0)"
sc_file wait_placeholder_step_13 jobs.json '{"total_count":1,"jobs":[{"id":1001,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:30Z","steps":[{"name":"Placeholder","conclusion":"success"},{"name":"Run task ci","conclusion":"success"}]}]}'
sc_call wait_placeholder_step_13 'api repos/o/r' repo.json
sc_call wait_placeholder_step_13 'api graphql *pullRequest*number=7' pr-merged.json
sc_call wait_placeholder_step_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_placeholder_step_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_placeholder_step_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_placeholder_step_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_placeholder_step_13 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_placeholder_step_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_placeholder_step_13)" wait_placeholder_step_13 13 '^merged-unverified .* failed verification \(fail:placeholder-step' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 6e. Stale watcher lock from dead PID is cleaned safely.
sc_init wait_stale_lock_cleaned
sc_file wait_stale_lock_cleaned repo.json "$repo_json"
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
# 7a. Persistent timeline failure in mq wait (after observing queued) escalates 20 after 30m with exponential backoff.
sc_init wait_timeline_err_timeout_20
sc_file wait_timeline_err_timeout_20 repo.json "$repo_json"
sc_file wait_timeline_err_timeout_20 pr-queued.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_timeline_err_timeout_20 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_call wait_timeline_err_timeout_20 'api repos/o/r' repo.json
sc_call wait_timeline_err_timeout_20 'api graphql *mergeQueueEntry*number=7' pr-queued.json
sc_call wait_timeline_err_timeout_20 'api graphql *mergeQueueEntry*number=7' pr-open.json*6
sc_call wait_timeline_err_timeout_20 'api graphql *timelineItems*number=7' 500*6
run_mq -d "$(sc_dir wait_timeline_err_timeout_20)" wait_timeline_err_timeout_20 20 '^indeterminate pr=7 .*detail=unreadable-timeline$' -- wait 7 --head "$SHA_HEAD" --repo o/r
assert_calls wait_timeline_err_timeout_20 '^sleep 600$' 2

# 7b. Unparseable att2 timestamp fails closed (13), and queued post-merge rerun retries then passes (0).
sc_init wait_att2_unparseable_13
sc_file wait_att2_unparseable_13 repo.json "$repo_json"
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
sc_file wait_att2_queued_then_post_merge_ok repo.json "$repo_json"
sc_file wait_att2_queued_then_post_merge_ok pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_att2_queued_then_post_merge_ok comp.json '{"status":"identical"}'
sc_file wait_att2_queued_then_post_merge_ok rules.json "$(mk_rules_queue)"
sc_file wait_att2_queued_then_post_merge_ok runs.json "$(mk_mg_runs 2)"
sc_file wait_att2_queued_then_post_merge_ok att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_att2_queued_then_post_merge_ok att2-q.json '{"id":'"$RUN_MG"',"run_attempt":2,"head_sha":"'"$SHA_LANDED"'","status":"queued","conclusion":null,"created_at":"2026-12-14T10:00:05Z","run_started_at":null}'
sc_file wait_att2_queued_then_post_merge_ok att2-ok.json "$(mk_att 2 in_progress null 2026-12-14T10:06:00Z)"
sc_file wait_att2_queued_then_post_merge_ok ci.json "$(mk_ci_yml_contents 0)"
sc_file wait_att2_queued_then_post_merge_ok jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0)"
sc_call wait_att2_queued_then_post_merge_ok 'api repos/o/r' repo.json
sc_call wait_att2_queued_then_post_merge_ok 'api graphql *pullRequest*number=7' pr-merged.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/compare/$SHA_LANDED...main" comp.json*2
sc_call wait_att2_queued_then_post_merge_ok 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json*2
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2-q.json
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2-ok.json
sc_call wait_att2_queued_then_post_merge_ok "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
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
run_mq -C "$co_plain" -d "$(sc_dir enq_duplicate_open_pr_20)" -e 'does not uniquely match PR #7' enq_duplicate_open_pr_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_duplicate_open_pr_20 'enqueuePullRequest' 0

# 7e. head_index == -1 (head missing from timeline) does not match older events.
sc_init wait_missing_head_tl_ignores_stale_removal
sc_file wait_missing_head_tl_ignores_stale_removal repo.json "$repo_json"
sc_file wait_missing_head_tl_ignores_stale_removal pr-queued.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_missing_head_tl_ignores_stale_removal pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_missing_head_tl_ignores_stale_removal tl.json '{"data":{"repository":{"pullRequest":{"timelineItems":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"__typename":"PullRequestCommit","commit":{"oid":"'"$SHA_HEAD2"'"}},{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:04:00Z","reason":"failed_checks","actor":{"login":"github-merge-queue"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}]}}}}}'
sc_call wait_missing_head_tl_ignores_stale_removal 'api repos/o/r' repo.json
sc_call wait_missing_head_tl_ignores_stale_removal 'api graphql *mergeQueueEntry*number=7' pr-queued.json
sc_call wait_missing_head_tl_ignores_stale_removal 'api graphql *mergeQueueEntry*number=7' pr-open.json*4
sc_call wait_missing_head_tl_ignores_stale_removal 'api graphql *timelineItems*number=7' tl.json*4
run_mq -d "$(sc_dir wait_missing_head_tl_ignores_stale_removal)" wait_missing_head_tl_ignores_stale_removal 20 '^indeterminate pr=7 .*detail=unqueued-without-removal-event$' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 7f. Same-head re-enqueue ignores earlier attempt's RemovedFromMergeQueueEvent before AddedToMergeQueueEvent.
sc_init wait_reenqueue_ignores_prior_removal
sc_file wait_reenqueue_ignores_prior_removal repo.json "$repo_json"
sc_file wait_reenqueue_ignores_prior_removal pr-queued.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_reenqueue_ignores_prior_removal pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_reenqueue_ignores_prior_removal pr-closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
sc_file wait_reenqueue_ignores_prior_removal tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"AddedToMergeQueueEvent","createdAt":"2026-12-14T10:01:00Z"},{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:02:00Z","reason":"failed_checks","actor":{"login":"github-merge-queue"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}},{"__typename":"AddedToMergeQueueEvent","createdAt":"2026-12-14T10:03:00Z"}')"
sc_call wait_reenqueue_ignores_prior_removal 'api repos/o/r' repo.json
sc_call wait_reenqueue_ignores_prior_removal 'api graphql *mergeQueueEntry*number=7' pr-queued.json
sc_call wait_reenqueue_ignores_prior_removal 'api graphql *mergeQueueEntry*number=7' pr-open.json
sc_call wait_reenqueue_ignores_prior_removal 'api graphql *timelineItems*number=7' tl.json
sc_call wait_reenqueue_ignores_prior_removal 'api graphql *mergeQueueEntry*number=7' pr-closed.json
run_mq -d "$(sc_dir wait_reenqueue_ignores_prior_removal)" wait_reenqueue_ignores_prior_removal 11 "^closed pr=7 head=$SHA_HEAD\$" -- wait 7 --head "$SHA_HEAD" --repo o/r

# 7g. refs/* rejected on --base.
run_mq -e 'must be a branch name, not a refs/\* path' mode_rejects_refs_prefix 2 '^$' -- mode --repo o/r --base refs/heads/main

# --- 8. RAS review regressions (C-001..C-024) -----------------------------------------
# 8a. C-001: git replace objects cannot spoof or hide scripts/main-ci-health.sh.
co_repl="$t/co-replace"
mk_repo_git "$co_repl" 'printf "{\"state\":\"red\",\"main_sha\":\"%s\",\"reason\":\"real-pinned-red\"}\n" "$MQ_BASE_SHA"; exit 1'
base_repl=$MK_BASE_SHA
# Create a replacement commit with a fake green health script and wire git replace.
git -C "$co_repl" checkout -qb fake-green
cat >"$co_repl/scripts/main-ci-health.sh" <<'SH'
#!/usr/bin/env bash
printf '{"state":"green","main_sha":"%s"}\n' "$MQ_BASE_SHA"
SH
chmod +x "$co_repl/scripts/main-ci-health.sh"
git -C "$co_repl" add scripts/main-ci-health.sh && git -C "$co_repl" commit -qm fake
fake_sha=$(git -C "$co_repl" rev-parse HEAD)
git -C "$co_repl" replace "$base_repl" "$fake_sha"
setup_enq_base enq_git_replace_ignored "$base_repl" ci-health
sc_call enq_git_replace_ignored 'api repos/o/r' repo.json
sc_call enq_git_replace_ignored 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_git_replace_ignored 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_git_replace_ignored 'api repos/o/r/branches/main' branch.json
sc_call enq_git_replace_ignored 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_git_replace_ignored 'api graphql *timelineItems*number=7' tl.json
sc_call enq_git_replace_ignored "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_git_replace_ignored "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -C "$co_repl" -d "$(sc_dir enq_git_replace_ignored)" enq_git_replace_ignored 15 '^refused: post-merge health is red.*real-pinned-red' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_repl"
assert_calls enq_git_replace_ignored 'enqueuePullRequest' 0

# 8b. C-003: Same-second draft-to-ready reset during health refuses admission unconditionally (zero mutation).
setup_enq_base enq_ready_reset_during_health_15 "$base_hgreen" ci-health
sc_file enq_ready_reset_during_health_15 tl2.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"ConvertToDraftEvent","createdAt":"2026-12-14T10:00:00Z"},{"__typename":"ReadyForReviewEvent","id":"RFR_2","createdAt":"2026-12-14T10:00:00Z"}')"
sc_call enq_ready_reset_during_health_15 'api repos/o/r' repo.json
sc_call enq_ready_reset_during_health_15 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_ready_reset_during_health_15 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_ready_reset_during_health_15 'api repos/o/r/branches/main' branch.json
sc_call enq_ready_reset_during_health_15 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_ready_reset_during_health_15 'api graphql *timelineItems*number=7' tl.json
sc_call enq_ready_reset_during_health_15 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_ready_reset_during_health_15 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_ready_reset_during_health_15 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_ready_reset_during_health_15 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_ready_reset_during_health_15 'api graphql *timelineItems*number=7' tl2.json
run_mq -C "$co_health" -d "$(sc_dir enq_ready_reset_during_health_15)" enq_ready_reset_during_health_15 15 '^refused: not-ready-on-head: PR ready cycle changed before admission' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hgreen"
assert_calls enq_ready_reset_during_health_15 'enqueuePullRequest' 0

# 8c. C-005: Permission-denied PID (PID 1) preserves watcher lock intact, exits 20, zero gh calls.
sc_init wait_lock_eperm_preserved_20
make_sandbox wait_lock_eperm_preserved_20
repo_hash=$(printf 'o/r' | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)
eperm_lock="$SB_HOME/.local/state/mq-watch/$repo_hash/pr-7-$SHA_HEAD.lock"
mkdir -p "$eperm_lock"
printf '1\n' >"$eperm_lock/pid"
rc=0
(
  PATH="$SB_BIN:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
    MQ_SLEEP=fake MQ_TEST_NOW=1796083200 \
    MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir wait_lock_eperm_preserved_20)" MQ_TEST_CALLS="$SB_CALLS" \
    "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo o/r
) >"$SB_DIR/out" 2>"$SB_DIR/err" || rc=$?
if [ "$rc" -eq 20 ] && [ -f "$eperm_lock/pid" ] && [ "$(cat "$eperm_lock/pid")" = "1" ] && [ ! -s "$SB_CALLS" ]; then
  ok wait_lock_eperm_preserved_20
else
  not_ok wait_lock_eperm_preserved_20 "rc=$rc pid=$(cat "$eperm_lock/pid" 2>/dev/null || echo missing) calls=$(wc -l <"$SB_CALLS")"
fi

# A watcher from the prior version owns just the canonical spelling.
sc_init wait_legacy_owner
sc_file wait_legacy_owner repo.json "$repo_json"
sc_call wait_legacy_owner 'api repos/o/old' repo.json
make_sandbox wait_legacy_owner
legacy="$SB_HOME/.local/state/mq-watch/$repo_hash/pr-7-$SHA_HEAD.lock"
mkdir -p "$legacy"
echo "$$" >"$legacy/pid"
run_mq -d "$(sc_dir wait_legacy_owner)" -e 'another watcher' wait_legacy_owner 20 '^$' -- wait 7 --head "$SHA_HEAD" --repo o/old
if [ "$(cat "$legacy/pid")" = "$$" ]; then ok legacy_owner_preserved; else not_ok legacy_owner_preserved; fi

# 8d. C-009: Three competing starters against a confirmed-dead stale lock -> at most one polls, other two exit 20.
sc_init wait_three_starters_stale_lock
sc_file wait_three_starters_stale_lock repo.json "$repo_json"
sc_file wait_three_starters_stale_lock pr-closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
sc_call wait_three_starters_stale_lock 'api repos/o/r' repo.json
sc_call wait_three_starters_stale_lock 'api graphql *mergeQueueEntry*number=7' pr-closed.json
make_sandbox wait_three_starters_stale_lock
race_lock="$SB_HOME/.local/state/mq-watch/$repo_hash/pr-7-$SHA_HEAD.lock"
mkdir -p "$race_lock"
printf '999999\n' >"$race_lock/pid"
r_pids=()
for idx in 1 2 3; do
  (
    c_rc=0
    PATH="$SB_BIN:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
      MQ_SLEEP=fake MQ_TEST_NOW=1796083200 MQ_TEST_HOLD_AT=wait-locked \
      MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir wait_three_starters_stale_lock)" MQ_TEST_CALLS="$SB_CALLS" \
      "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo o/r || c_rc=$?
    printf '%s\n' "$c_rc" >"$SB_DIR/r$idx.done"
    exit "$c_rc"
  ) >"$SB_DIR/r$idx.out" 2>"$SB_DIR/r$idx.err" &
  r_pids+=("$!")
done
winner_held=0
for ((poll=0; poll<200; poll++)); do
  if [ -f "$SB_STATE/held-wait-locked" ]; then
    winner_held=1
    break
  fi
  sleep 0.05
done
contenders_refused=0
if [ "$winner_held" -eq 1 ]; then
  for ((poll=0; poll<200; poll++)); do
    ref_done=0
    for idx in 1 2 3; do
      if [ -f "$SB_DIR/r$idx.done" ] && [ "$(cat "$SB_DIR/r$idx.done")" = 20 ] \
        && grep -Eq 'already active or liveness is uncertain|watcher lock mutex .* busy' "$SB_DIR/r$idx.err"; then
        ref_done=$((ref_done + 1))
      fi
    done
    if [ "$ref_done" -eq 2 ]; then
      contenders_refused=1
      break
    fi
    sleep 0.05
  done
fi
: >"$SB_STATE/release-wait-locked"
win_11=0 ref_20=0 other_rc=0
for p in "${r_pids[@]}"; do
  rc=0
  wait "$p" || rc=$?
  case $rc in
    11) win_11=$((win_11 + 1)) ;;
    20) ref_20=$((ref_20 + 1)) ;;
    *) other_rc=$((other_rc + 1)) ;;
  esac
done
if [ "$winner_held" -eq 1 ] && [ "$contenders_refused" -eq 1 ] && [ "$win_11" -eq 1 ] && [ "$ref_20" -eq 2 ] && [ "$other_rc" -eq 0 ]; then
  ok wait_three_starters_stale_lock_one_winner
else
  not_ok wait_three_starters_stale_lock_one_winner "winner_held=$winner_held contenders_refused=$contenders_refused win_11=$win_11 ref_20=$ref_20 other_rc=$other_rc"
fi
assert_calls wait_three_starters_stale_lock '^gh api repos/o/r$' 1

# 8e. C-011: Missing run_attempt retries then passes; invalid run_attempt or attempt identity mismatch fails 13.
sc_init wait_att_missing_then_valid_0
sc_file wait_att_missing_then_valid_0 repo.json "$repo_json"
sc_file wait_att_missing_then_valid_0 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_att_missing_then_valid_0 comp.json '{"status":"identical"}'
sc_file wait_att_missing_then_valid_0 rules.json "$(mk_rules_queue)"
sc_file wait_att_missing_then_valid_0 runs-null.json '{"total_count":1,"workflow_runs":[{"id":'"$RUN_MG"',"path":".github/workflows/ci.yml","event":"merge_group","head_branch":"gh-readonly-queue/main/pr-7-'"$SHA_BASE"'","head_sha":"'"$SHA_LANDED"'","status":"completed","conclusion":"success","run_attempt":null,"html_url":"https://github.com/o/r/actions/runs/'"$RUN_MG"'"}]}'
sc_file wait_att_missing_then_valid_0 runs-ok.json "$(mk_mg_runs 1)"
sc_file wait_att_missing_then_valid_0 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_att_missing_then_valid_0 ci.json "$(mk_ci_yml_contents 0)"
sc_file wait_att_missing_then_valid_0 jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0)"
sc_call wait_att_missing_then_valid_0 'api repos/o/r' repo.json
sc_call wait_att_missing_then_valid_0 'api graphql *mergeQueueEntry*number=7' pr-merged.json*2
sc_call wait_att_missing_then_valid_0 "api repos/o/r/compare/$SHA_LANDED...main" comp.json*2
sc_call wait_att_missing_then_valid_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json*2
sc_call wait_att_missing_then_valid_0 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs-null.json
sc_call wait_att_missing_then_valid_0 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs-ok.json
sc_call wait_att_missing_then_valid_0 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_att_missing_then_valid_0 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_att_missing_then_valid_0 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_att_missing_then_valid_0)" wait_att_missing_then_valid_0 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_att1_id_mismatch_13
sc_file wait_att1_id_mismatch_13 repo.json "$repo_json"
sc_file wait_att1_id_mismatch_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_att1_id_mismatch_13 comp.json '{"status":"identical"}'
sc_file wait_att1_id_mismatch_13 rules.json "$(mk_rules_queue)"
sc_file wait_att1_id_mismatch_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_att1_id_mismatch_13 att1-bad.json '{"id":999999,"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","status":"completed","conclusion":"success","run_started_at":"2026-12-14T10:01:00Z"}'
sc_call wait_att1_id_mismatch_13 'api repos/o/r' repo.json
sc_call wait_att1_id_mismatch_13 'api graphql *mergeQueueEntry*number=7' pr-merged.json
sc_call wait_att1_id_mismatch_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_att1_id_mismatch_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_att1_id_mismatch_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_att1_id_mismatch_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1-bad.json
run_mq -d "$(sc_dir wait_att1_id_mismatch_13)" wait_att1_id_mismatch_13 13 '^merged-unverified .* identity mismatch' -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_att2_sha_mismatch_13
sc_file wait_att2_sha_mismatch_13 repo.json "$repo_json"
sc_file wait_att2_sha_mismatch_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_att2_sha_mismatch_13 comp.json '{"status":"identical"}'
sc_file wait_att2_sha_mismatch_13 rules.json "$(mk_rules_queue)"
sc_file wait_att2_sha_mismatch_13 runs.json "$(mk_mg_runs 2)"
sc_file wait_att2_sha_mismatch_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_att2_sha_mismatch_13 att2-bad.json "$(mk_att 2 completed '"success"' 2026-12-14T10:06:00Z "$SHA_HEAD2")"
sc_call wait_att2_sha_mismatch_13 'api repos/o/r' repo.json
sc_call wait_att2_sha_mismatch_13 'api graphql *mergeQueueEntry*number=7' pr-merged.json
sc_call wait_att2_sha_mismatch_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_att2_sha_mismatch_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_att2_sha_mismatch_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_att2_sha_mismatch_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_att2_sha_mismatch_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2-bad.json
run_mq -d "$(sc_dir wait_att2_sha_mismatch_13)" wait_att2_sha_mismatch_13 13 '^merged-unverified .* identity mismatch' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8f. C-012 (incl. C-010): Empty/partial jobs retry cleanly instead of false 15/13.
setup_enq_base enq_jobs_empty_then_complete_0 "$base_plain"
sc_file enq_jobs_empty_then_complete_0 jobs-empty.json '{"total_count":0,"jobs":[]}'
sc_call enq_jobs_empty_then_complete_0 'api repos/o/r' repo.json
sc_call enq_jobs_empty_then_complete_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_jobs_empty_then_complete_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_jobs_empty_then_complete_0 'api repos/o/r/branches/main' branch.json
sc_call enq_jobs_empty_then_complete_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_jobs_empty_then_complete_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_jobs_empty_then_complete_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_jobs_empty_then_complete_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs-empty.json
sc_call enq_jobs_empty_then_complete_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_jobs_empty_then_complete_0 'api repos/o/r/branches/main' branch.json
sc_call enq_jobs_empty_then_complete_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_jobs_empty_then_complete_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_jobs_empty_then_complete_0 'api repos/o/r/branches/main' branch.json
sc_call enq_jobs_empty_then_complete_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_jobs_empty_then_complete_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_jobs_empty_then_complete_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_jobs_empty_then_complete_0 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_jobs_empty_then_complete_0)" enq_jobs_empty_then_complete_0 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_jobs_empty_then_complete_0 '^sleep 120$' 1

sc_init wait_jobs_missing_ci_health_then_complete_0
sc_file wait_jobs_missing_ci_health_then_complete_0 repo.json "$repo_json"
sc_file wait_jobs_missing_ci_health_then_complete_0 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_jobs_missing_ci_health_then_complete_0 comp.json '{"status":"identical"}'
sc_file wait_jobs_missing_ci_health_then_complete_0 rules.json "$(mk_rules_queue ci-health)"
sc_file wait_jobs_missing_ci_health_then_complete_0 runs.json "$(mk_mg_runs 1)"
sc_file wait_jobs_missing_ci_health_then_complete_0 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_jobs_missing_ci_health_then_complete_0 ci.json "$(mk_ci_yml_contents 1)"
sc_file wait_jobs_missing_ci_health_then_complete_0 jobs-partial.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:00Z 0)"
sc_file wait_jobs_missing_ci_health_then_complete_0 jobs-full.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 1)"
sc_call wait_jobs_missing_ci_health_then_complete_0 'api repos/o/r' repo.json
sc_call wait_jobs_missing_ci_health_then_complete_0 'api graphql *mergeQueueEntry*number=7' pr-merged.json*2
sc_call wait_jobs_missing_ci_health_then_complete_0 "api repos/o/r/compare/$SHA_LANDED...main" comp.json*2
sc_call wait_jobs_missing_ci_health_then_complete_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json*2
sc_call wait_jobs_missing_ci_health_then_complete_0 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json*2
sc_call wait_jobs_missing_ci_health_then_complete_0 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json*2
sc_call wait_jobs_missing_ci_health_then_complete_0 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json*2
sc_call wait_jobs_missing_ci_health_then_complete_0 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs-partial.json
sc_call wait_jobs_missing_ci_health_then_complete_0 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs-full.json
run_mq -d "$(sc_dir wait_jobs_missing_ci_health_then_complete_0)" wait_jobs_missing_ci_health_then_complete_0 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8g. C-013 (incl. C-015): Missing main_sha on green and authorized unknown both refuse (15, zero mutation).
co_hnomain="$t/co-health-nomain"
mk_repo_git "$co_hnomain" 'printf "{\"state\":\"green\",\"incident\":null}\n"'
base_hnomain=$MK_BASE_SHA
setup_enq_base enq_health_missing_main_sha_15 "$base_hnomain" ci-health
sc_call enq_health_missing_main_sha_15 'api repos/o/r' repo.json
sc_call enq_health_missing_main_sha_15 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_missing_main_sha_15 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_health_missing_main_sha_15 'api repos/o/r/branches/main' branch.json
sc_call enq_health_missing_main_sha_15 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_missing_main_sha_15 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_missing_main_sha_15 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_missing_main_sha_15 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -C "$co_hnomain" -d "$(sc_dir enq_health_missing_main_sha_15)" enq_health_missing_main_sha_15 15 '^refused: health-revision-mismatch' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hnomain"
assert_calls enq_health_missing_main_sha_15 'enqueuePullRequest' 0

co_hunk="$t/co-health-unk-auth"
mk_repo_git "$co_hunk" 'printf "{\"state\":\"unknown\",\"main_sha\":\"%s\",\"authorized_recovery\":true}\n" "$MQ_BASE_SHA"; exit 0'
base_hunk=$MK_BASE_SHA
setup_enq_base enq_health_unknown_auth_refused_15 "$base_hunk" ci-health
sc_call enq_health_unknown_auth_refused_15 'api repos/o/r' repo.json
sc_call enq_health_unknown_auth_refused_15 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_health_unknown_auth_refused_15 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_health_unknown_auth_refused_15 'api repos/o/r/branches/main' branch.json
sc_call enq_health_unknown_auth_refused_15 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_health_unknown_auth_refused_15 'api graphql *timelineItems*number=7' tl.json
sc_call enq_health_unknown_auth_refused_15 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_health_unknown_auth_refused_15 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -C "$co_hunk" -d "$(sc_dir enq_health_unknown_auth_refused_15)" enq_health_unknown_auth_refused_15 15 '^refused: post-merge health is unknown' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_hunk"
assert_calls enq_health_unknown_auth_refused_15 'enqueuePullRequest' 0

# 8h. C-016: Zero open-head matches or multiple unattributed runs escalate (20, zero mutation).
setup_enq_base enq_zero_open_pr_20 "$base_plain"
sc_file enq_zero_open_pr_20 openprs.json '[]'
sc_call enq_zero_open_pr_20 'api repos/o/r' repo.json
sc_call enq_zero_open_pr_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_zero_open_pr_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_zero_open_pr_20 'api repos/o/r/branches/main' branch.json
sc_call enq_zero_open_pr_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
run_mq -C "$co_plain" -d "$(sc_dir enq_zero_open_pr_20)" -e 'does not uniquely match PR #7' enq_zero_open_pr_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_zero_open_pr_20 'enqueuePullRequest' 0

setup_enq_base enq_two_unattributed_runs_20 "$base_plain"
sc_file enq_two_unattributed_runs_20 runs2.json '{"total_count":2,"workflow_runs":[{"id":48700000101,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"failure","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000101"},{"id":48700000102,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:10Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000102"}]}'
sc_call enq_two_unattributed_runs_20 'api repos/o/r' repo.json
sc_call enq_two_unattributed_runs_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_two_unattributed_runs_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_two_unattributed_runs_20 'api repos/o/r/branches/main' branch.json
sc_call enq_two_unattributed_runs_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_two_unattributed_runs_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_two_unattributed_runs_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs2.json
# Also update error message check in 8h for new 'multiple ambiguous' message.
run_mq -C "$co_plain" -d "$(sc_dir enq_two_unattributed_runs_20)" -e 'multiple ambiguous pull_request' enq_two_unattributed_runs_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_two_unattributed_runs_20 'enqueuePullRequest' 0

# 8i. C-018: Removing ci-health from live rules cannot rescue a skipped ci-health job in attempt 1 (13).
sc_init wait_removed_live_rule_skipped_lane_13
sc_file wait_removed_live_rule_skipped_lane_13 repo.json "$repo_json"
sc_file wait_removed_live_rule_skipped_lane_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_removed_live_rule_skipped_lane_13 comp.json '{"status":"identical"}'
sc_file wait_removed_live_rule_skipped_lane_13 rules.json "$(mk_rules_queue)"
sc_file wait_removed_live_rule_skipped_lane_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_removed_live_rule_skipped_lane_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_removed_live_rule_skipped_lane_13 ci.json "$(mk_ci_yml_contents 1)"
sc_file wait_removed_live_rule_skipped_lane_13 jobs-partial.json '{"total_count":2,"jobs":[{"id":1001,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:00Z","steps":[{"name":"Run task ci","conclusion":"success"}]}]}'
sc_file wait_removed_live_rule_skipped_lane_13 jobs.json '{"total_count":2,"jobs":[{"id":1001,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:00Z","steps":[{"name":"Run task ci","conclusion":"success"}]},{"id":1002,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-health","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:04:10Z","steps":[]}]}'
sc_call wait_removed_live_rule_skipped_lane_13 'api repos/o/r' repo.json
sc_call wait_removed_live_rule_skipped_lane_13 'api graphql *mergeQueueEntry*number=7' pr-merged.json*2
sc_call wait_removed_live_rule_skipped_lane_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json*2
sc_call wait_removed_live_rule_skipped_lane_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json*2
sc_call wait_removed_live_rule_skipped_lane_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json*2
sc_call wait_removed_live_rule_skipped_lane_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json*2
sc_call wait_removed_live_rule_skipped_lane_13 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json*2
sc_call wait_removed_live_rule_skipped_lane_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs-partial.json
sc_call wait_removed_live_rule_skipped_lane_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_removed_live_rule_skipped_lane_13)" wait_removed_live_rule_skipped_lane_13 13 '^merged-unverified .*fail:job-conclusion-skipped\(ci-health\)' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8j. C-020: Setup step named Task + skipped Run task ci rejected in BOTH enqueue (15) and wait (13).
setup_enq_base enq_setup_named_task_skipped_run_15 "$base_plain"
sc_file enq_setup_named_task_skipped_run_15 jobs-collide.json '{"total_count":1,"jobs":[{"id":1001,"run_id":'"$RUN_PR"',"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:02:00Z","steps":[{"name":"Task","conclusion":"success"},{"name":"Run task ci","conclusion":"skipped"}]}]}'
sc_call enq_setup_named_task_skipped_run_15 'api repos/o/r' repo.json
sc_call enq_setup_named_task_skipped_run_15 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_setup_named_task_skipped_run_15 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_setup_named_task_skipped_run_15 'api repos/o/r/branches/main' branch.json
sc_call enq_setup_named_task_skipped_run_15 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_setup_named_task_skipped_run_15 'api graphql *timelineItems*number=7' tl.json
sc_call enq_setup_named_task_skipped_run_15 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_setup_named_task_skipped_run_15 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs-collide.json
run_mq -C "$co_plain" -d "$(sc_dir enq_setup_named_task_skipped_run_15)" enq_setup_named_task_skipped_run_15 15 '^refused: pr-checks-incomplete: .*fail:duplicate-exec-step\(ci-required\)' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_setup_named_task_skipped_run_15 'enqueuePullRequest' 0

sc_init wait_setup_named_task_skipped_run_13
sc_file wait_setup_named_task_skipped_run_13 repo.json "$repo_json"
sc_file wait_setup_named_task_skipped_run_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_setup_named_task_skipped_run_13 comp.json '{"status":"identical"}'
sc_file wait_setup_named_task_skipped_run_13 rules.json "$(mk_rules_queue ci-health)"
sc_file wait_setup_named_task_skipped_run_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_setup_named_task_skipped_run_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_setup_named_task_skipped_run_13 ci.json "$(mk_ci_yml_contents 1)"
sc_file wait_setup_named_task_skipped_run_13 jobs.json '{"total_count":2,"jobs":[{"id":1001,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:00Z","steps":[{"name":"Run task ci","conclusion":"success"}]},{"id":1002,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-health","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:30Z","steps":[{"name":"Health gate","conclusion":"success"},{"name":"Run ./scripts/main-ci-health.sh","conclusion":"skipped"}]}]}'
sc_call wait_setup_named_task_skipped_run_13 'api repos/o/r' repo.json
sc_call wait_setup_named_task_skipped_run_13 'api graphql *mergeQueueEntry*number=7' pr-merged.json
sc_call wait_setup_named_task_skipped_run_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_setup_named_task_skipped_run_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_setup_named_task_skipped_run_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_setup_named_task_skipped_run_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_setup_named_task_skipped_run_13 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_setup_named_task_skipped_run_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_setup_named_task_skipped_run_13)" wait_setup_named_task_skipped_run_13 13 '^merged-unverified .*fail:duplicate-exec-step\(ci-health\)' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8k. C-022 (incl. C-027): Same-second skipped draft workflow waits for genuine post-ready execution then admits once.
setup_enq_base enq_same_second_skipped_draft_then_ready_0 "$base_plain"
sc_file enq_same_second_skipped_draft_then_ready_0 runs-draft.json "$(mk_pr_runs completed '"skipped"' 2026-12-14T10:00:00Z)"
sc_file enq_same_second_skipped_draft_then_ready_0 runs-both.json '{"total_count":2,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"skipped","run_attempt":1,"created_at":"2026-12-14T10:00:00Z","html_url":"https://github.com/o/r/actions/runs/48700000100"},{"id":'"$RUN_PR"',"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","html_url":"https://github.com/o/r/actions/runs/'"$RUN_PR"'"}]}'
sc_call enq_same_second_skipped_draft_then_ready_0 'api repos/o/r' repo.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api repos/o/r/branches/main' branch.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_same_second_skipped_draft_then_ready_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-draft.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api repos/o/r/branches/main' branch.json
sc_call enq_same_second_skipped_draft_then_ready_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-both.json
sc_call enq_same_second_skipped_draft_then_ready_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api repos/o/r/branches/main' branch.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_same_second_skipped_draft_then_ready_0 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_same_second_skipped_draft_then_ready_0)" enq_same_second_skipped_draft_then_ready_0 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_same_second_skipped_draft_then_ready_0 '^sleep 120$' 1
assert_calls enq_same_second_skipped_draft_then_ready_0 'enqueuePullRequest' 1

# 8l. C-024: Delayed second addition and live entry never return 10/16 for previous removal; resumes when visible, escalates 20 if persistent.
sc_init wait_delayed_readmission_resumes_0
sc_file wait_delayed_readmission_resumes_0 repo.json "$repo_json"
sc_file wait_delayed_readmission_resumes_0 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_delayed_readmission_resumes_0 pr-queued.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_delayed_readmission_resumes_0 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_delayed_readmission_resumes_0 comp.json '{"status":"identical"}'
sc_file wait_delayed_readmission_resumes_0 rules.json "$(mk_rules_queue)"
sc_file wait_delayed_readmission_resumes_0 runs.json "$(mk_mg_runs 1)"
sc_file wait_delayed_readmission_resumes_0 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_delayed_readmission_resumes_0 ci.json "$(mk_ci_yml_contents 0)"
sc_file wait_delayed_readmission_resumes_0 jobs.json "$(mk_jobs_ok "$RUN_MG" 1 "$SHA_LANDED" 2026-12-14T10:04:30Z 0)"
sc_call wait_delayed_readmission_resumes_0 'api repos/o/r' repo.json
sc_call wait_delayed_readmission_resumes_0 'api graphql *mergeQueueEntry*number=7' pr-open.json
sc_call wait_delayed_readmission_resumes_0 'api graphql *mergeQueueEntry*number=7' pr-queued.json
sc_call wait_delayed_readmission_resumes_0 'api graphql *mergeQueueEntry*number=7' pr-merged.json
sc_call wait_delayed_readmission_resumes_0 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_delayed_readmission_resumes_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_delayed_readmission_resumes_0 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_delayed_readmission_resumes_0 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_delayed_readmission_resumes_0 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci.json
sc_call wait_delayed_readmission_resumes_0 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs.json
run_mq -d "$(sc_dir wait_delayed_readmission_resumes_0)" wait_delayed_readmission_resumes_0 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED " -- wait 7 --head "$SHA_HEAD" --repo o/r

sc_init wait_delayed_readmission_persists_20
sc_file wait_delayed_readmission_persists_20 repo.json "$repo_json"
sc_file wait_delayed_readmission_persists_20 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_call wait_delayed_readmission_persists_20 'api repos/o/r' repo.json
sc_call wait_delayed_readmission_persists_20 'api graphql *mergeQueueEntry*number=7' pr-open.json*4
run_mq -d "$(sc_dir wait_delayed_readmission_persists_20)" wait_delayed_readmission_persists_20 20 '^indeterminate pr=7 .*detail=unqueued-never-observed-in-queue$' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8m. C-011 verify follow-up: float-formatted integer run_attempt=2.0 still detects pre-merge rerun (13).
sc_init wait_att_float_2_0_pre_merge_13
sc_file wait_att_float_2_0_pre_merge_13 repo.json "$repo_json"
sc_file wait_att_float_2_0_pre_merge_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_att_float_2_0_pre_merge_13 comp.json '{"status":"identical"}'
sc_file wait_att_float_2_0_pre_merge_13 rules.json "$(mk_rules_queue)"
sc_file wait_att_float_2_0_pre_merge_13 runs.json "$(mk_mg_runs 2.0)"
sc_file wait_att_float_2_0_pre_merge_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_att_float_2_0_pre_merge_13 att2.json "$(mk_att 2 completed '"success"' 2026-12-14T10:04:00Z)"
sc_call wait_att_float_2_0_pre_merge_13 'api repos/o/r' repo.json
sc_call wait_att_float_2_0_pre_merge_13 'api graphql *mergeQueueEntry*number=7' pr-merged.json
sc_call wait_att_float_2_0_pre_merge_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json
sc_call wait_att_float_2_0_pre_merge_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call wait_att_float_2_0_pre_merge_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json
sc_call wait_att_float_2_0_pre_merge_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json
sc_call wait_att_float_2_0_pre_merge_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/2" att2.json
run_mq -d "$(sc_dir wait_att_float_2_0_pre_merge_13)" wait_att_float_2_0_pre_merge_13 13 '^merged-unverified .* rerun before merge' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8n. C-012 verify follow-up: null completed_at and partial checkout-only steps retry instead of accepting or failing 15.
setup_enq_base enq_jobs_null_completed_and_partial_steps_0 "$base_plain"
sc_file enq_jobs_null_completed_and_partial_steps_0 jobs-null-ts.json '{"total_count":1,"jobs":[{"id":1001,"run_id":'"$RUN_PR"',"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":null,"steps":[{"name":"Run task ci","conclusion":"success"}]}]}'
sc_file enq_jobs_null_completed_and_partial_steps_0 jobs-checkout-only.json '{"total_count":1,"jobs":[{"id":1001,"run_id":'"$RUN_PR"',"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:02:00Z","steps":[{"name":"Run actions/checkout","conclusion":"success"}]}]}'
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r' repo.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r/branches/main' branch.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_jobs_null_completed_and_partial_steps_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_jobs_null_completed_and_partial_steps_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs-null-ts.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r/branches/main' branch.json
sc_call enq_jobs_null_completed_and_partial_steps_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_jobs_null_completed_and_partial_steps_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs-checkout-only.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r/branches/main' branch.json
sc_call enq_jobs_null_completed_and_partial_steps_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_jobs_null_completed_and_partial_steps_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r/branches/main' branch.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_jobs_null_completed_and_partial_steps_0 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_jobs_null_completed_and_partial_steps_0)" enq_jobs_null_completed_and_partial_steps_0 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_jobs_null_completed_and_partial_steps_0 '^sleep 120$' 2

# 8o. C-024 verify follow-up: same-second prior manual removal (10:02:00 == new enqueuedAt) without new Add event never exits 16.
sc_init wait_same_second_prev_removal_no_new_add_20
sc_file wait_same_second_prev_removal_no_new_add_20 repo.json "$repo_json"
sc_file wait_same_second_prev_removal_no_new_add_20 pr-queued.json '{"data":{"repository":{"id":"R_1","nameWithOwner":"o/r","pullRequest":{"id":"PR_7","state":"OPEN","isDraft":false,"headRefOid":"'"$SHA_HEAD"'","headRefName":"feat/x","baseRefName":"main","mergeable":"MERGEABLE","mergedAt":null,"mergeCommit":null,"headRepository":{"id":"R_1","nameWithOwner":"o/r"},"autoMergeRequest":null,"mergeQueueEntry":{"id":"MQE_2","state":"AWAITING_CHECKS","position":1,"enqueuedAt":"2026-12-14T10:02:00Z","headCommit":{"oid":"'"$SHA_LANDED"'"},"baseCommit":{"oid":"'"$SHA_BASE"'"}}}}}}'
sc_file wait_same_second_prev_removal_no_new_add_20 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_file wait_same_second_prev_removal_no_new_add_20 tl.json "$(mk_tl_ready "$SHA_HEAD" ',{"__typename":"AddedToMergeQueueEvent","createdAt":"2026-12-14T10:01:00Z"},{"__typename":"RemovedFromMergeQueueEvent","createdAt":"2026-12-14T10:02:00Z","reason":"manual","actor":{"login":"the-sarge"},"beforeCommit":{"oid":"'"$SHA_LANDED"'"}}')"
sc_call wait_same_second_prev_removal_no_new_add_20 'api repos/o/r' repo.json
sc_call wait_same_second_prev_removal_no_new_add_20 'api graphql *mergeQueueEntry*number=7' pr-queued.json
sc_call wait_same_second_prev_removal_no_new_add_20 'api graphql *mergeQueueEntry*number=7' pr-open.json*4
sc_call wait_same_second_prev_removal_no_new_add_20 'api graphql *timelineItems*number=7' tl.json*4
run_mq -d "$(sc_dir wait_same_second_prev_removal_no_new_add_20)" wait_same_second_prev_removal_no_new_add_20 20 '^indeterminate pr=7 .*detail=unqueued-without-removal-event$' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8p. Verify new concern 1: same-second success-concluded all-skipped draft workflow is excluded before ambiguity check.
setup_enq_base enq_same_second_success_draft_disambiguated_0 "$base_plain"
sc_file enq_same_second_success_draft_disambiguated_0 runs-draft.json '{"total_count":1,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:00Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000100"}]}'
sc_file enq_same_second_success_draft_disambiguated_0 runs-both.json '{"total_count":2,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:00Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000100"},{"id":'"$RUN_PR"',"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/'"$RUN_PR"'"}]}'
sc_file enq_same_second_success_draft_disambiguated_0 jobs-skipped.json '{"total_count":1,"jobs":[{"id":1000,"run_id":48700000100,"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:00:01Z","steps":[]}]}'
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r' repo.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_same_second_success_draft_disambiguated_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/branches/main' branch.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_same_second_success_draft_disambiguated_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_same_second_success_draft_disambiguated_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-draft.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/actions/runs/48700000100/attempts/1/jobs?per_page=100&page=1' jobs-skipped.json
sc_call enq_same_second_success_draft_disambiguated_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/branches/main' branch.json
sc_call enq_same_second_success_draft_disambiguated_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-both.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/actions/runs/48700000100/attempts/1/jobs?per_page=100&page=1' jobs-skipped.json
sc_call enq_same_second_success_draft_disambiguated_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/branches/main' branch.json
sc_call enq_same_second_success_draft_disambiguated_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_same_second_success_draft_disambiguated_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_same_second_success_draft_disambiguated_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_same_second_success_draft_disambiguated_0 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_same_second_success_draft_disambiguated_0)" enq_same_second_success_draft_disambiguated_0 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_same_second_success_draft_disambiguated_0 '^sleep 120$' 1
assert_calls enq_same_second_success_draft_disambiguated_0 'enqueuePullRequest' 1

# 8q. C-016 multi-PR association list (PR #7 + PR #8) escalates 20 (zero mutation).
setup_enq_base enq_multi_pr_assoc_20 "$base_plain"
sc_file enq_multi_pr_assoc_20 runs-multi.json '{"total_count":2,"workflow_runs":[{"id":48700000101,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"failure","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[{"number":7,"base":{"ref":"main"}},{"number":8,"base":{"ref":"main"}}],"html_url":"https://github.com/o/r/actions/runs/48700000101"},{"id":48700000102,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:10Z","pull_requests":[{"number":7,"base":{"ref":"main"}},{"number":8,"base":{"ref":"main"}}],"html_url":"https://github.com/o/r/actions/runs/48700000102"}]}'
sc_call enq_multi_pr_assoc_20 'api repos/o/r' repo.json
sc_call enq_multi_pr_assoc_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_multi_pr_assoc_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_multi_pr_assoc_20 'api repos/o/r/branches/main' branch.json
sc_call enq_multi_pr_assoc_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_multi_pr_assoc_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_multi_pr_assoc_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-multi.json
run_mq -C "$co_plain" -d "$(sc_dir enq_multi_pr_assoc_20)" -e 'multiple ambiguous pull_request' enq_multi_pr_assoc_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_multi_pr_assoc_20 'enqueuePullRequest' 0

# 8r. C-018 quoted YAML key ("ci-health":) in landed ci.yml still prevents false 0 after live rule removal.
sc_init wait_quoted_ci_health_landed_13
sc_file wait_quoted_ci_health_landed_13 repo.json "$repo_json"
sc_file wait_quoted_ci_health_landed_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_quoted_ci_health_landed_13 comp.json '{"status":"identical"}'
sc_file wait_quoted_ci_health_landed_13 rules.json "$(mk_rules_queue)"
sc_file wait_quoted_ci_health_landed_13 runs.json "$(mk_mg_runs 1)"
sc_file wait_quoted_ci_health_landed_13 att1.json "$(mk_att 1 completed '"success"' 2026-12-14T10:01:00Z)"
sc_file wait_quoted_ci_health_landed_13 ci-quoted.json "$(printf 'name: ci\njobs:\n  ci-required:\n    runs-on: ubuntu-latest\n  "ci-health":\n    needs: [ci-required]\n    runs-on: ubuntu-latest\n' | jq -Rs '{encoding: "base64", content: @base64}')"
sc_file wait_quoted_ci_health_landed_13 jobs-1.json '{"total_count":1,"jobs":[{"id":1001,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:00Z","steps":[{"name":"Run task ci","conclusion":"success"}]}]}'
sc_file wait_quoted_ci_health_landed_13 jobs-2.json '{"total_count":2,"jobs":[{"id":1001,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-required","status":"completed","conclusion":"success","completed_at":"2026-12-14T10:04:00Z","steps":[{"name":"Run task ci","conclusion":"success"}]},{"id":1002,"run_id":'"$RUN_MG"',"run_attempt":1,"head_sha":"'"$SHA_LANDED"'","name":"ci-health","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:04:10Z","steps":[]}]}'
sc_call wait_quoted_ci_health_landed_13 'api repos/o/r' repo.json
sc_call wait_quoted_ci_health_landed_13 'api graphql *mergeQueueEntry*number=7' pr-merged.json*2
sc_call wait_quoted_ci_health_landed_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json*2
sc_call wait_quoted_ci_health_landed_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json*2
sc_call wait_quoted_ci_health_landed_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs.json*2
sc_call wait_quoted_ci_health_landed_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1" att1.json*2
sc_call wait_quoted_ci_health_landed_13 "api repos/o/r/contents/.github/workflows/ci.yml?ref=$SHA_LANDED" ci-quoted.json*2
sc_call wait_quoted_ci_health_landed_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs-1.json
sc_call wait_quoted_ci_health_landed_13 "api repos/o/r/actions/runs/$RUN_MG/attempts/1/jobs?per_page=100&page=1" jobs-2.json
run_mq -d "$(sc_dir wait_quoted_ci_health_landed_13)" wait_quoted_ci_health_landed_13 13 '^merged-unverified .*fail:job-conclusion-skipped\(ci-health\)' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8s. C-024 empty enqueuedAt on live entry preserves uncertainty (exits 20, never 16).
sc_init wait_empty_enqueued_at_20
sc_file wait_empty_enqueued_at_20 repo.json "$repo_json"
sc_file wait_empty_enqueued_at_20 pr-queued-nots.json '{"data":{"repository":{"id":"R_1","nameWithOwner":"o/r","pullRequest":{"id":"PR_7","state":"OPEN","isDraft":false,"headRefOid":"'"$SHA_HEAD"'","headRefName":"feat/x","baseRefName":"main","mergeable":"MERGEABLE","mergedAt":null,"mergeCommit":null,"headRepository":{"id":"R_1","nameWithOwner":"o/r"},"autoMergeRequest":null,"mergeQueueEntry":{"id":"MQE_2","state":"AWAITING_CHECKS","position":1,"enqueuedAt":null,"headCommit":{"oid":"'"$SHA_LANDED"'"},"baseCommit":{"oid":"'"$SHA_BASE"'"}}}}}}'
sc_file wait_empty_enqueued_at_20 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_call wait_empty_enqueued_at_20 'api repos/o/r' repo.json
sc_call wait_empty_enqueued_at_20 'api graphql *mergeQueueEntry*number=7' pr-queued-nots.json
sc_call wait_empty_enqueued_at_20 'api graphql *mergeQueueEntry*number=7' pr-open.json*4
run_mq -d "$(sc_dir wait_empty_enqueued_at_20)" wait_empty_enqueued_at_20 20 '^indeterminate pr=7 .*detail=unqueued-without-enqueued-at$' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 8t. Partial draft-run jobs (total_count=2, 1 skipped job) never erases ambiguity; mixed attr draft + unattr ready resolves cleanly.
setup_enq_base enq_partial_draft_probe_waits_then_0 "$base_plain"
sc_file enq_partial_draft_probe_waits_then_0 runs-mixed.json '{"total_count":2,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:00Z","pull_requests":[{"number":7,"base":{"ref":"main"}}],"html_url":"https://github.com/o/r/actions/runs/48700000100"},{"id":'"$RUN_PR"',"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/'"$RUN_PR"'"}]}'
sc_file enq_partial_draft_probe_waits_then_0 jobs-partial-skip.json '{"total_count":2,"jobs":[{"id":1000,"run_id":48700000100,"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:00:01Z","steps":[]}]}'
sc_file enq_partial_draft_probe_waits_then_0 jobs-full-skip.json '{"total_count":2,"jobs":[{"id":1000,"run_id":48700000100,"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:00:01Z","steps":[]},{"id":1001,"run_id":48700000100,"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-health","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:00:01Z","steps":[]}]}'
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r' repo.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_partial_draft_probe_waits_then_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/branches/main' branch.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_partial_draft_probe_waits_then_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_partial_draft_probe_waits_then_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-mixed.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/actions/runs/48700000100/attempts/1/jobs?per_page=100&page=1' jobs-partial-skip.json
sc_call enq_partial_draft_probe_waits_then_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/branches/main' branch.json
sc_call enq_partial_draft_probe_waits_then_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-mixed.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/actions/runs/48700000100/attempts/1/jobs?per_page=100&page=1' jobs-full-skip.json
sc_call enq_partial_draft_probe_waits_then_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/branches/main' branch.json
sc_call enq_partial_draft_probe_waits_then_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_partial_draft_probe_waits_then_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_partial_draft_probe_waits_then_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_partial_draft_probe_waits_then_0 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_partial_draft_probe_waits_then_0)" enq_partial_draft_probe_waits_then_0 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_partial_draft_probe_waits_then_0 '^sleep 120$' 1
assert_calls enq_partial_draft_probe_waits_then_0 'enqueuePullRequest' 1

# 8u. Unparseable created_at on matching same-branch ci.yml run fails closed (20, zero mutation).
setup_enq_base enq_unparseable_created_at_20 "$base_plain"
sc_file enq_unparseable_created_at_20 runs-badts.json '{"total_count":2,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"failure","run_attempt":1,"created_at":"not-a-timestamp","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000100"},{"id":'"$RUN_PR"',"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/'"$RUN_PR"'"}]}'
sc_call enq_unparseable_created_at_20 'api repos/o/r' repo.json
sc_call enq_unparseable_created_at_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_unparseable_created_at_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_unparseable_created_at_20 'api repos/o/r/branches/main' branch.json
sc_call enq_unparseable_created_at_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_unparseable_created_at_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_unparseable_created_at_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-badts.json
run_mq -C "$co_plain" -d "$(sc_dir enq_unparseable_created_at_20)" -e 'missing or unparseable created_at' enq_unparseable_created_at_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_unparseable_created_at_20 'enqueuePullRequest' 0

# --- 9. Replacement review regressions (C-002..C-012) ---------------------------------
# 9a. C-002: mq status distinguishes absent mergeQueue (null -> exit 0) from empty queue (0) and unreadable (20).
sc_init status_queue_absent_0
sc_file status_queue_absent_0 repo.json '{"default_branch":"main"}'
sc_file status_queue_absent_0 q-null.json '{"data":{"repository":{"mergeQueue":null}}}'
sc_call status_queue_absent_0 'api repos/o/r' repo.json
sc_call status_queue_absent_0 'api graphql *mergeQueue*' q-null.json
run_mq -d "$(sc_dir status_queue_absent_0)" status_queue_absent_0 0 '^merge queue: absent on o/r:main$' -- status --repo o/r

sc_init status_queue_gql_err_20
sc_file status_queue_gql_err_20 repo.json '{"default_branch":"main"}'
sc_file status_queue_gql_err_20 q-err.json '{"data":{"repository":{"mergeQueue":null}},"errors":[{"message":"boom"}]}'
sc_call status_queue_gql_err_20 'api repos/o/r' repo.json
sc_call status_queue_gql_err_20 'api graphql *mergeQueue*' 200:q-err.json
run_mq -d "$(sc_dir status_queue_gql_err_20)" -e 'unreadable merge queue' status_queue_gql_err_20 20 '^$' -- status --repo o/r

# 9b. C-003: Single-candidate truncated same-second skipped draft jobs waits instead of refusing 15.
setup_enq_base enq_single_cand_truncated_draft_0 "$base_plain"
sc_file enq_single_cand_truncated_draft_0 runs-draft.json '{"total_count":1,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:00Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000100"}]}'
sc_file enq_single_cand_truncated_draft_0 runs-both.json '{"total_count":2,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:00Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000100"},{"id":'"$RUN_PR"',"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/'"$RUN_PR"'"}]}'
sc_file enq_single_cand_truncated_draft_0 jobs-trunc-skip.json '{"total_count":2,"jobs":[{"id":1000,"run_id":48700000100,"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:00:01Z","steps":[]}]}'
sc_file enq_single_cand_truncated_draft_0 jobs-full-skip.json '{"total_count":2,"jobs":[{"id":1000,"run_id":48700000100,"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-required","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:00:01Z","steps":[]},{"id":1001,"run_id":48700000100,"run_attempt":1,"head_sha":"'"$SHA_HEAD"'","name":"ci-health","status":"completed","conclusion":"skipped","completed_at":"2026-12-14T10:00:01Z","steps":[]}]}'
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r' repo.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_single_cand_truncated_draft_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/branches/main' branch.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_single_cand_truncated_draft_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_single_cand_truncated_draft_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-draft.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/actions/runs/48700000100/attempts/1/jobs?per_page=100&page=1' jobs-trunc-skip.json
sc_call enq_single_cand_truncated_draft_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/branches/main' branch.json
sc_call enq_single_cand_truncated_draft_0 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-both.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/actions/runs/48700000100/attempts/1/jobs?per_page=100&page=1' jobs-full-skip.json
sc_call enq_single_cand_truncated_draft_0 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_single_cand_truncated_draft_0 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_single_cand_truncated_draft_0 'api graphql *timelineItems*number=7' tl.json
sc_call enq_single_cand_truncated_draft_0 'api repos/o/r/branches/main' branch.json
sc_call enq_single_cand_truncated_draft_0 'api graphql *enqueuePullRequest*' enq.json
run_mq -C "$co_plain" -d "$(sc_dir enq_single_cand_truncated_draft_0)" enq_single_cand_truncated_draft_0 0 "^admitted pr=7 head=$SHA_HEAD" -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_single_cand_truncated_draft_0 '^sleep 120$' 1
assert_calls enq_single_cand_truncated_draft_0 'enqueuePullRequest' 1

# 9c. C-004 (incl. C-011): Truncated workflow_runs inventory retries in BOTH enqueue and wait (never premature admit/verify).
setup_enq_base enq_runs_truncated_then_competing_20 "$base_plain"
sc_file enq_runs_truncated_then_competing_20 runs-trunc.json '{"total_count":2,"workflow_runs":[{"id":'"$RUN_PR"',"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/'"$RUN_PR"'"}]}'
sc_file enq_runs_truncated_then_competing_20 runs-two.json '{"total_count":2,"workflow_runs":[{"id":48700000100,"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"failure","run_attempt":1,"created_at":"2026-12-14T10:00:02Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/48700000100"},{"id":'"$RUN_PR"',"path":".github/workflows/ci.yml","event":"pull_request","head_branch":"feat/x","head_sha":"'"$SHA_HEAD"'","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2026-12-14T10:00:05Z","pull_requests":[],"html_url":"https://github.com/o/r/actions/runs/'"$RUN_PR"'"}]}'
sc_call enq_runs_truncated_then_competing_20 'api repos/o/r' repo.json
sc_call enq_runs_truncated_then_competing_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_runs_truncated_then_competing_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_runs_truncated_then_competing_20 'api repos/o/r/branches/main' branch.json
sc_call enq_runs_truncated_then_competing_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_runs_truncated_then_competing_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_runs_truncated_then_competing_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-trunc.json
sc_call enq_runs_truncated_then_competing_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_runs_truncated_then_competing_20 'api repos/o/r/branches/main' branch.json
sc_call enq_runs_truncated_then_competing_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-two.json
run_mq -C "$co_plain" -d "$(sc_dir enq_runs_truncated_then_competing_20)" -e 'multiple ambiguous pull_request' enq_runs_truncated_then_competing_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_runs_truncated_then_competing_20 'enqueuePullRequest' 0

sc_init wait_runs_truncated_then_duplicate_13
sc_file wait_runs_truncated_then_duplicate_13 repo.json "$repo_json"
sc_file wait_runs_truncated_then_duplicate_13 pr-merged.json "$(mk_pr_json MERGED false "$SHA_HEAD" main 0 "$SHA_LANDED" 2026-12-14T10:05:00Z)"
sc_file wait_runs_truncated_then_duplicate_13 comp.json '{"status":"identical"}'
sc_file wait_runs_truncated_then_duplicate_13 rules.json "$(mk_rules_queue)"
sc_file wait_runs_truncated_then_duplicate_13 runs-trunc.json '{"total_count":2,"workflow_runs":[{"id":'"$RUN_MG"',"path":".github/workflows/ci.yml","event":"merge_group","head_branch":"gh-readonly-queue/main/pr-7-'"$SHA_BASE"'","head_sha":"'"$SHA_LANDED"'","status":"completed","conclusion":"success","run_attempt":1,"html_url":"https://github.com/o/r/actions/runs/'"$RUN_MG"'"}]}'
sc_file wait_runs_truncated_then_duplicate_13 runs-two.json '{"total_count":2,"workflow_runs":[{"id":'"$RUN_MG"',"path":".github/workflows/ci.yml","event":"merge_group","head_branch":"gh-readonly-queue/main/pr-7-'"$SHA_BASE"'","head_sha":"'"$SHA_LANDED"'","status":"completed","conclusion":"success","run_attempt":1,"html_url":"https://github.com/o/r/actions/runs/'"$RUN_MG"'"},{"id":48700000203,"path":".github/workflows/ci.yml","event":"merge_group","head_branch":"gh-readonly-queue/main/pr-7-'"$SHA_BASE"'","head_sha":"'"$SHA_LANDED"'","status":"completed","conclusion":"failure","run_attempt":1,"html_url":"https://github.com/o/r/actions/runs/48700000203"}]}'
sc_call wait_runs_truncated_then_duplicate_13 'api repos/o/r' repo.json
sc_call wait_runs_truncated_then_duplicate_13 'api graphql *mergeQueueEntry*number=7' pr-merged.json*2
sc_call wait_runs_truncated_then_duplicate_13 "api repos/o/r/compare/$SHA_LANDED...main" comp.json*2
sc_call wait_runs_truncated_then_duplicate_13 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json*2
sc_call wait_runs_truncated_then_duplicate_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs-trunc.json
sc_call wait_runs_truncated_then_duplicate_13 "api repos/o/r/actions/runs?event=merge_group&head_sha=$SHA_LANDED&per_page=100&page=1" runs-two.json
run_mq -d "$(sc_dir wait_runs_truncated_then_duplicate_13)" wait_runs_truncated_then_duplicate_13 13 '^merged-unverified .*multiple \(2\) matching merge_group' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 9d. C-005: Partial mutation success with errors (entry ID + error mentioning merge queue) exits 20 (uncertain, 1 mutation).
setup_enq_base enq_partial_mut_with_err_20 "$base_plain"
sc_file enq_partial_mut_with_err_20 mut-partial.json '{"data":{"enqueuePullRequest":{"mergeQueueEntry":{"id":"MQE_partial","position":null,"state":"QUEUED"}}},"errors":[{"message":"Unable to read merge queue position"}]}'
sc_call enq_partial_mut_with_err_20 'api repos/o/r' repo.json
sc_call enq_partial_mut_with_err_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_partial_mut_with_err_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_partial_mut_with_err_20 'api repos/o/r/branches/main' branch.json
sc_call enq_partial_mut_with_err_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_partial_mut_with_err_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_partial_mut_with_err_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_partial_mut_with_err_20 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_partial_mut_with_err_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_partial_mut_with_err_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_partial_mut_with_err_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_partial_mut_with_err_20 'api repos/o/r/branches/main' branch.json
sc_call enq_partial_mut_with_err_20 'api graphql *enqueuePullRequest*' 200:mut-partial.json
run_mq -C "$co_plain" -d "$(sc_dir enq_partial_mut_with_err_20)" enq_partial_mut_with_err_20 20 '^uncertain: Unable to read merge queue position' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_partial_mut_with_err_20 'enqueuePullRequest' 1

# 9e. C-008: Valid entry A followed by replacement entry B with null enqueuedAt clears stale bound -> exits 20 (never 16).
sc_init wait_stale_enqueued_at_cleared_20
sc_file wait_stale_enqueued_at_cleared_20 repo.json "$repo_json"
sc_file wait_stale_enqueued_at_cleared_20 pr-q1.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 1)"
sc_file wait_stale_enqueued_at_cleared_20 pr-q2-null.json '{"data":{"repository":{"id":"R_1","nameWithOwner":"o/r","pullRequest":{"id":"PR_7","state":"OPEN","isDraft":false,"headRefOid":"'"$SHA_HEAD"'","headRefName":"feat/x","baseRefName":"main","mergeable":"MERGEABLE","mergedAt":null,"mergeCommit":null,"headRepository":{"id":"R_1","nameWithOwner":"o/r"},"autoMergeRequest":null,"mergeQueueEntry":{"id":"MQE_2","state":"AWAITING_CHECKS","position":1,"enqueuedAt":null,"headCommit":{"oid":"'"$SHA_LANDED"'"},"baseCommit":{"oid":"'"$SHA_BASE"'"}}}}}}'
sc_file wait_stale_enqueued_at_cleared_20 pr-open.json "$(mk_pr_json OPEN false "$SHA_HEAD" main 0)"
sc_call wait_stale_enqueued_at_cleared_20 'api repos/o/r' repo.json
sc_call wait_stale_enqueued_at_cleared_20 'api graphql *mergeQueueEntry*number=7' pr-q1.json
sc_call wait_stale_enqueued_at_cleared_20 'api graphql *mergeQueueEntry*number=7' pr-q2-null.json
sc_call wait_stale_enqueued_at_cleared_20 'api graphql *mergeQueueEntry*number=7' pr-open.json*4
run_mq -d "$(sc_dir wait_stale_enqueued_at_cleared_20)" wait_stale_enqueued_at_cleared_20 20 '^indeterminate pr=7 .*detail=unqueued-without-enqueued-at$' -- wait 7 --head "$SHA_HEAD" --repo o/r

# 9f. C-012: Admission elapsed deadline counts error backoff time (exits 20 at 10800s with zero mutations).
setup_enq_base enq_elapsed_deadline_with_backoff_20 "$base_plain"
sc_file enq_elapsed_deadline_with_backoff_20 runs-prog.json "$(mk_pr_runs in_progress null)"
sc_call enq_elapsed_deadline_with_backoff_20 'api repos/o/r' repo.json
sc_call enq_elapsed_deadline_with_backoff_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_elapsed_deadline_with_backoff_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_elapsed_deadline_with_backoff_20 'api repos/o/r/branches/main' branch.json
sc_call enq_elapsed_deadline_with_backoff_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_elapsed_deadline_with_backoff_20 'api graphql *timelineItems*number=7' tl.json
# 9 cycles of (500 -> backoff 120s, 500 -> backoff 240s, 500 -> backoff 480s, in_progress -> 120s = 960s) + 18 x 120s = 10800s exact!
# Simpler: 18 cycles of (500 [120s] + 500 [240s] + in_progress [240s? no 120s] = 480s -> 22.5 cycles).
# Even simpler: 30 cycles of (500 -> 120s, 500 -> 240s, in_progress -> 120s) = 480s/cycle; 23rd cycle hits >=10800s!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23; do
  sc_call enq_elapsed_deadline_with_backoff_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" 500+optional
  sc_call enq_elapsed_deadline_with_backoff_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" 500+optional
  sc_call enq_elapsed_deadline_with_backoff_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-prog.json+optional
done
sc_call enq_elapsed_deadline_with_backoff_20 'api graphql *mergeQueueEntry*number=7' pr.json+optional*80
sc_call enq_elapsed_deadline_with_backoff_20 'api repos/o/r/branches/main' branch.json+optional*80
run_mq -C "$co_plain" -d "$(sc_dir enq_elapsed_deadline_with_backoff_20)" -e 'timed out waiting for post-ready pull_request checks' enq_elapsed_deadline_with_backoff_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_elapsed_deadline_with_backoff_20 'enqueuePullRequest' 0

# 9g. C-005 verify follow-up: GraphQL INTERNAL error containing "pull request is a draft" exits 20 (uncertain, 1 mutation).
setup_enq_base enq_internal_graphql_err_20 "$base_plain"
sc_file enq_internal_graphql_err_20 mut-internal.json '{"data":{"enqueuePullRequest":null},"errors":[{"type":"INTERNAL","message":"Could not determine whether the pull request is a draft"}]}'
sc_call enq_internal_graphql_err_20 'api repos/o/r' repo.json
sc_call enq_internal_graphql_err_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_internal_graphql_err_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_internal_graphql_err_20 'api repos/o/r/branches/main' branch.json
sc_call enq_internal_graphql_err_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_internal_graphql_err_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_internal_graphql_err_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json
sc_call enq_internal_graphql_err_20 "api repos/o/r/actions/runs/$RUN_PR/attempts/1/jobs?per_page=100&page=1" jobs.json
sc_call enq_internal_graphql_err_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_internal_graphql_err_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_internal_graphql_err_20 'api graphql *timelineItems*number=7' tl.json
sc_call enq_internal_graphql_err_20 'api repos/o/r/branches/main' branch.json
sc_call enq_internal_graphql_err_20 'api graphql *enqueuePullRequest*' 200:mut-internal.json
run_mq -C "$co_plain" -d "$(sc_dir enq_internal_graphql_err_20)" enq_internal_graphql_err_20 20 '^uncertain: Could not determine whether the pull request is a draft' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_internal_graphql_err_20 'enqueuePullRequest' 1

# 9h. C-012 verify follow-up: Backoff capped to 10800s so green evidence arriving after 10800s cannot admit.
setup_enq_base enq_elapsed_deadline_green_after_10800_20 "$base_plain"
sc_file enq_elapsed_deadline_green_after_10800_20 runs-prog.json "$(mk_pr_runs in_progress null)"
sc_call enq_elapsed_deadline_green_after_10800_20 'api repos/o/r' repo.json
sc_call enq_elapsed_deadline_green_after_10800_20 'api repos/o/r/rules/branches/main?per_page=100&page=1' rules.json
sc_call enq_elapsed_deadline_green_after_10800_20 'api graphql *mergeQueueEntry*number=7' pr.json
sc_call enq_elapsed_deadline_green_after_10800_20 'api repos/o/r/branches/main' branch.json
sc_call enq_elapsed_deadline_green_after_10800_20 'api repos/o/r/pulls?state=open&head=o%3Afeat%2Fx&per_page=100&page=1' openprs.json
sc_call enq_elapsed_deadline_green_after_10800_20 'api graphql *timelineItems*number=7' tl.json
# 22 cycles * (120 + 240 + 120 = 480s) = 10560s; cycle 23 has two 500s (120 + capped 120 = 240s -> 10800s), then green would follow if not timed out!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22; do
  sc_call enq_elapsed_deadline_green_after_10800_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" 500
  sc_call enq_elapsed_deadline_green_after_10800_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" 500
  sc_call enq_elapsed_deadline_green_after_10800_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs-prog.json
done
sc_call enq_elapsed_deadline_green_after_10800_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" 500
sc_call enq_elapsed_deadline_green_after_10800_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" 500
sc_call enq_elapsed_deadline_green_after_10800_20 "api repos/o/r/actions/runs?event=pull_request&head_sha=$SHA_HEAD&per_page=100&page=1" runs.json+optional
sc_call enq_elapsed_deadline_green_after_10800_20 'api graphql *mergeQueueEntry*number=7' pr.json+optional*80
sc_call enq_elapsed_deadline_green_after_10800_20 'api repos/o/r/branches/main' branch.json+optional*80
run_mq -C "$co_plain" -d "$(sc_dir enq_elapsed_deadline_green_after_10800_20)" -e 'timed out waiting for post-ready pull_request checks' enq_elapsed_deadline_green_after_10800_20 20 '^$' -- enqueue 7 --head "$SHA_HEAD" --assessed-base "$base_plain"
assert_calls enq_elapsed_deadline_green_after_10800_20 'enqueuePullRequest' 0

# 10. Exclusive lock safety (PR #101 / Ubuntu 26.04 uutils mkdir) and concurrent fake-gh reads.
readers_dir="$here/testdata/mq/fake_gh_concurrent_consumption"
run_sourced_mq() { # <name> <scen_dir> <snippet>
  local name=$1 scen=$2 snippet=$3 rc=0
  make_sandbox "$name"
  (
    cd "$SB_DIR/cwd"
    env \
      PATH="$SB_BIN:$PATH" \
      HOME="$SB_HOME" \
      XDG_STATE_HOME="$SB_HOME/.local/state" \
      MQ_SLEEP=fake \
      MQ_TEST_NOW=1796083200 \
      MQ_TEST_STATE="$SB_STATE" \
      MQ_TEST_SCENARIO="$scen" \
      MQ_TEST_CALLS="$SB_CALLS" \
      "$BASH" -c '. "$1"; eval "$2"' _ "$mq" "$snippet"
  ) >"$SB_DIR/out" 2>"$SB_DIR/err" || rc=$?
  return "$rc"
}

# 10a. Concurrent fake-gh consumption (PR #101): 5 groups of 4 overlapping readers consume 20 answers.
if run_sourced_mq fake_gh_concurrent_consumption "$readers_dir" '. "$MQ_TEST_SCENARIO/readers.sh" normal'; then
  unconsumed='' unconsumed_rc=0
  check_unconsumed unconsumed unconsumed_rc "$SB_STATE" "$readers_dir" "$SB_CALLS"
  if [ "$unconsumed_rc" -ne 0 ]; then
    not_ok fake_gh_concurrent_consumption "fake-gh __mq_unconsumed failed (exit $unconsumed_rc): $unconsumed"
  elif [ "$(cat "$SB_DIR/out")" = 20 ] && [ ! -s "$SB_STATE/errors" ] && [ -z "$unconsumed" ]; then
    ok fake_gh_concurrent_consumption
  else
    not_ok fake_gh_concurrent_consumption "out=$(cat "$SB_DIR/out") errors=$(cat "$SB_STATE/errors" 2>/dev/null || true) unconsumed=$unconsumed"
  fi
else
  not_ok fake_gh_concurrent_consumption "snippet failed: $(tr '\n' ' ' <"$SB_DIR/err")"
fi
assert_calls fake_gh_concurrent_consumption '^gh api repos/o/r/pulls/1$' 20

# 10b. Injected reader failure diagnostics (PR #101): require the injected failure alone.
expect_reader_failure() { # <mode> <stderr_re>
  local mode=$1 re=$2 name="fake_gh_reader_$1" rc=0 unconsumed='' unconsumed_rc=0
  run_sourced_mq "$name" "$readers_dir" ". \"\$MQ_TEST_SCENARIO/readers.sh\" $mode" || rc=$?
  check_unconsumed unconsumed unconsumed_rc "$SB_STATE" "$readers_dir" "$SB_CALLS"
  if [ "$rc" -eq 0 ]; then
    not_ok "$name: expected nonzero exit"
  elif [ "$unconsumed_rc" -ne 0 ]; then
    not_ok "$name: fake-gh __mq_unconsumed failed (exit $unconsumed_rc)" "$unconsumed"
  elif ! grep -Eq -- "$re" "$SB_DIR/err"; then
    not_ok "$name: stderr lacks /$re/" "$(tr '\n' ' ' <"$SB_DIR/err")"
  elif [ "$(cat "$SB_DIR/out")" != 19 ] || [ -s "$SB_STATE/errors" ] || grep -Eq 'overlap unconfirmed' "$SB_DIR/err"; then
    not_ok "$name: expected only the injected failure" "out=$(cat "$SB_DIR/out") err=$(tr '\n' ' ' <"$SB_DIR/err")"
  elif [ "$mode" = startup ]; then
    if grep -Eq 'unconsumed: line 1: .* \(1 left\)$' <<<"$unconsumed"; then
      ok "$name"
    else
      not_ok "$name: lost the spare answer" "$unconsumed"
    fi
  elif [ -n "$unconsumed" ]; then
    not_ok "$name: expected all answers consumed" "$unconsumed"
  else
    ok "$name"
  fi
}
expect_reader_failure startup 'reader 3 .*stage=startup .*transport.*injected startup failure'
expect_reader_failure missing 'reader 2 exit=0 .*missing result'
expect_reader_failure response 'reader 4 .*stage=response .*transport.*injected lost response'

# 10c. Excess repeat call reports unexpected call with zero unconsumed lines (PR #101).
sc_init fake_gh_rejects_excess_repeat
sc_file fake_gh_rejects_excess_repeat pr-a.json '{"number":1,"title":"a"}'
sc_call fake_gh_rejects_excess_repeat 'api repos/o/r/pulls/1' 'pr-a.json*3'
if run_sourced_mq fake_gh_rejects_excess_repeat "$(sc_dir fake_gh_rejects_excess_repeat)" 'r=; for i in 1 2 3 4; do gh_call x api repos/o/r/pulls/1; r="$r $MQ_ERR"; done; echo $r'; then
  unconsumed='' unconsumed_rc=0
  check_unconsumed unconsumed unconsumed_rc "$SB_STATE" "$(sc_dir fake_gh_rejects_excess_repeat)" "$SB_CALLS"
  if [ "$unconsumed_rc" -ne 0 ]; then
    not_ok fake_gh_rejects_excess_repeat "fake-gh __mq_unconsumed failed (exit $unconsumed_rc): $unconsumed"
  elif [ "$(cat "$SB_DIR/out")" = 'ok ok ok transport' ] && grep -Eq 'unexpected call: api repos/o/r/pulls/1$' "$SB_STATE/errors" && [ -z "$unconsumed" ]; then
    ok fake_gh_rejects_excess_repeat
  else
    not_ok fake_gh_rejects_excess_repeat "out=$(cat "$SB_DIR/out") err=$(cat "$SB_STATE/errors" 2>/dev/null || true) unconsumed=$unconsumed"
  fi
else
  not_ok fake_gh_rejects_excess_repeat "snippet failed"
fi

# Concurrent fake sleeps must preserve every increment, in any completion order.
if run_sourced_mq concurrent_clock "$readers_dir" '
  children=()
  for ((i=0; i<20; i++)); do
    mq_sleep 1 &
    children+=("$!")
  done
  failed=0
  for pid in "${children[@]}"; do wait "$pid" || failed=1; done
  now
  [ "$failed" = 0 ]
' && [ "$(cat "$SB_DIR/out")" = 1796083220 ] && [ ! -s "$SB_DIR/err" ]; then
  ok concurrent_clock
else
  not_ok concurrent_clock "$(cat "$SB_DIR/out" "$SB_DIR/err")"
fi
assert_calls concurrent_clock '^sleep 1$' 20

# TERM during stale recovery must not strand the acquired mutex.
sc_init wait_term
rc=0
run_sourced_mq wait_term "$(sc_dir wait_term)" '
  dir="$XDG_STATE_HOME/mq-watch/$(mq_sha256_str o/r)/pr-7-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.lock"
  mkdir -p "$dir"
  echo 999999 >"$dir/pid"
  cat() {
    if [ "$1" = "$dir/pid" ] && [ ! -f "$MQ_TEST_STATE/interrupted" ]; then
      : >"$MQ_TEST_STATE/interrupted"
      kill -TERM "$$"
    fi
    command cat "$@"
  }
  cmd_wait 7 --head aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --repo o/r
' || rc=$?
if [ "$rc" = 143 ] && [ -f "$SB_STATE/interrupted" ] && [ ! -s "$SB_CALLS" ] &&
   [ -z "$(find "$SB_HOME" -name '*.mtx*' -print)" ]; then
  ok wait_term
else
  not_ok wait_term "exit=$rc $(find "$SB_HOME" -name '*.mtx*' -print)"
fi

# Isolate each watcher in a new process group. Interrupt the creator after
# mkdir succeeds or the releaser before rmdir, never the test runner.
check_group_term() {
  local n="wait_group_term_$1" real tool=$1 pid rc=0
  sc_init "$n"
  sc_file "$n" repo.json "$repo_json"
  sc_file "$n" closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
  sc_call "$n" 'api repos/o/r' repo.json
  sc_call "$n" 'api graphql *mergeQueueEntry*number=7' closed.json
  make_sandbox "$n"
  if [ "$tool" = gnumkdir ]; then real=$(command -v mkdir); else real=$(command -v rmdir); fi
  cat >"$SB_BIN/$tool" <<'SH'
#!/usr/bin/env bash
set -eu
if [ "$operation" = gnumkdir ]; then "$real" "$@"; fi
if [[ $1 = *.mtx ]] && [ ! -f "$MQ_TEST_STATE/sent" ]; then
  : >"$MQ_TEST_STATE/sent"
  kill -TERM -- "-$watch_group"
fi
if [ "$operation" = rmdir ]; then "$real" "$@"; fi
SH
  chmod +x "$SB_BIN/$tool"
  set -m
  env PATH="$SB_BIN:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
    MQ_SLEEP=fake MQ_TEST_NOW=1796083200 MQ_TEST_STATE="$SB_STATE" \
    MQ_TEST_SCENARIO="$(sc_dir "$n")" MQ_TEST_CALLS="$SB_CALLS" real="$real" operation="$tool" \
    "$BASH" -c '
      export watch_group=$$
      if [ "$operation" != before_guard ]; then exec "$@"; fi
      . "$2"
      shift 2
      # Interrupt the release child before it can install its first trap.
      trap() {
        if [ "${FUNCNAME[1]}" = mq_lock_rmdir ] && [ ! -e "$MQ_TEST_STATE/sent" ]; then
          : >"$MQ_TEST_STATE/sent"
          kill -TERM -- "-$watch_group"
        fi
        builtin trap "$@"
      }
      main "$@"
    ' _ "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo o/r \
    >"$SB_DIR/out" 2>"$SB_DIR/err" &
  pid=$!
  set +m
  wait "$pid" || rc=$?
  if [ "$rc" != 143 ] || [ ! -f "$SB_STATE/sent" ] || [ -s "$SB_CALLS" ] ||
     [ -n "$(find "$SB_HOME" -name '*.lock*' -print)" ]; then
    not_ok "$n" "exit=$rc $(cat "$SB_DIR/err") $(find "$SB_HOME" -name '*.lock*' -print)"
    return
  fi
  rm "$SB_BIN/$tool"
  run_mq -d "$(sc_dir "$n")" "$n" 11 '^closed ' -- wait 7 --head "$SHA_HEAD" --repo o/r
  assert_calls "$n" 'mergeQueueEntry' 1
}
check_group_term gnumkdir
check_group_term rmdir
check_group_term before_guard

# 10d. mq_lock_mkdir prefers gnumkdir across all 5 exclusive lock sites (acquire/release mtx, fresh lock, stale reclaim, clock lock).
make_sandbox wait_prefers_gnumkdir_shim
shim_bin="$SB_BIN"
real_mkdir=$(command -v mkdir)
gnumkdir_log="$SB_DIR/gnumkdir.log"
cat >"$shim_bin/gnumkdir" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$1" >>"$gnumkdir_log"
exec "$real_mkdir" "\$@"
EOF
chmod +x "$shim_bin/gnumkdir"
run_mq -d "$(sc_dir wait_merged_ahead_another_pr_landed)" -E "PATH=$shim_bin:$PATH" wait_prefers_gnumkdir 0 "^merged pr=7 head=$SHA_HEAD landed=$SHA_LANDED run=$RUN_MG " -- wait 7 --head "$SHA_HEAD" --repo o/r
mtx_hits=$(grep -Ec '\.lock\.mtx$' "$gnumkdir_log" || true)
lock_hits=$(grep -Ec '\.lock$' "$gnumkdir_log" || true)
if [ "$mtx_hits" -eq 4 ] && [ "$lock_hits" -eq 2 ]; then
  ok wait_prefers_gnumkdir_invoked
else
  not_ok wait_prefers_gnumkdir_invoked "mtx_hits=$mtx_hits lock_hits=$lock_hits log=$(tr '\n' ' ' <"$gnumkdir_log" 2>/dev/null || true)"
fi
: >"$gnumkdir_log"
make_sandbox wait_reclaim_prefers_gnumkdir
reclaim_lock="$SB_HOME/.local/state/mq-watch/$repo_hash/pr-7-$SHA_HEAD.lock"
mkdir -p "$reclaim_lock"
printf '999999\n' >"$reclaim_lock/pid"
rc=0
(
  PATH="$shim_bin:$PATH" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
    MQ_SLEEP=fake MQ_TEST_NOW=1796083200 \
    MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir wait_merged_ahead_another_pr_landed)" MQ_TEST_CALLS="$SB_CALLS" \
    "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo o/r
) >"$SB_DIR/out" 2>"$SB_DIR/err" || rc=$?
rmtx_hits=$(grep -Ec '\.lock\.mtx$' "$gnumkdir_log" || true)
rlock_hits=$(grep -Ec '\.lock$' "$gnumkdir_log" || true)
if [ "$rc" -eq 0 ] && [ "$rmtx_hits" -eq 4 ] && [ "$rlock_hits" -eq 2 ]; then
  ok wait_reclaim_prefers_gnumkdir_invoked
else
  not_ok wait_reclaim_prefers_gnumkdir_invoked "rc=$rc mtx_hits=$rmtx_hits lock_hits=$rlock_hits log=$(tr '\n' ' ' <"$gnumkdir_log" 2>/dev/null || true)"
fi
: >"$gnumkdir_log"
sc_init sleep_prefers_gnumkdir
if run_sourced_mq sleep_prefers_gnumkdir "$(sc_dir sleep_prefers_gnumkdir)" "PATH=\"$shim_bin:\$PATH\"; mq_sleep 60"; then
  if [ "$(grep -Ec 'clock\.lock$' "$gnumkdir_log" || true)" -eq 1 ]; then
    ok sleep_prefers_gnumkdir_invoked
  else
    not_ok sleep_prefers_gnumkdir_invoked "log=$(tr '\n' ' ' <"$gnumkdir_log" 2>/dev/null || true)"
  fi
else
  not_ok sleep_prefers_gnumkdir_invoked "mq_sleep failed"
fi

# 10e. C-007: Without gnumkdir, even a non-exclusive uutils-style mkdir shim cannot grant two simultaneous watchers.
make_sandbox wait_uutils_mkdir_fallback
uutils_bin="$SB_DIR/uutils-bin"
mkdir -p "$uutils_bin"
for tool in env bash jq git awk grep sed tr cat rm rmdir mv mktemp cut date shasum sha256sum sleep kill ps; do
  p=$(command -v "$tool" || true)
  [ -n "$p" ] && ln -sf "$p" "$uutils_bin/$tool"
done
ln -sf "$SB_BIN/gh" "$uutils_bin/gh"
cat >"$uutils_bin/mkdir" <<EOF
#!/usr/bin/env bash
# Reproduce uutils/coreutils#13970: concurrent non-exclusive mkdir returns 0 even if directory already exists.
if [ "\${1:-}" = -p ]; then exec "$real_mkdir" "\$@"; fi
"$real_mkdir" -p "\$@"
exit 0
EOF
chmod +x "$uutils_bin/mkdir"
# A GNU caller arrives while the fallback is inside a false-success mkdir.
if run_sourced_mq mixed_lock "$readers_dir" "PATH=\"$uutils_bin\"; "'
  mkdir() {
    (
      gnumkdir() { "'"$real_mkdir"'" "$@"; }
      : >"$MQ_TEST_STATE/attempted"
      if mq_lock_mkdir "$1"; then : >"$MQ_TEST_STATE/second-owner"; fi
    )
    command mkdir "$1"
  }
  mq_lock_mkdir "$MQ_TEST_STATE/shared"
  mq_lock_rmdir "$MQ_TEST_STATE/shared"
  [ -e "$MQ_TEST_STATE/attempted" ] && [ ! -e "$MQ_TEST_STATE/second-owner" ]
'; then
  ok mixed_lock
else
  not_ok mixed_lock "GNU caller bypassed the fallback guard"
fi

# Exercise the held directory with no GNU companion and a false-success mkdir.
if run_sourced_mq fake_gh_uutils "$readers_dir" "PATH=\"$uutils_bin\"; . \"\$MQ_TEST_SCENARIO/readers.sh\" normal" &&
   [ "$(cat "$SB_DIR/out")" = 20 ] && [ "$(cat "$SB_STATE/remaining")" = 0 ] &&
   [ ! -s "$SB_STATE/errors" ] && [ ! -s "$SB_DIR/err" ]; then
  ok fake_gh_uutils
else
  not_ok fake_gh_uutils "$(cat "$SB_DIR/out" "$SB_DIR/err")"
fi
assert_calls fake_gh_uutils '^gh api repos/o/r/pulls/1$' 20

make_sandbox wait_uutils_mkdir_fallback
sc_init wait_uutils_mkdir_fallback
sc_file wait_uutils_mkdir_fallback repo.json "$repo_json"
sc_file wait_uutils_mkdir_fallback pr-closed.json "$(mk_pr_json CLOSED false "$SHA_HEAD" main 0)"
sc_call wait_uutils_mkdir_fallback 'api repos/o/r' repo.json
sc_call wait_uutils_mkdir_fallback 'api graphql *mergeQueueEntry*number=7' pr-closed.json
u_pids=()
for idx in 1 2; do
  (
    c_rc=0
    PATH="$uutils_bin" HOME="$SB_HOME" XDG_STATE_HOME="$SB_HOME/.local/state" \
      MQ_SLEEP=fake MQ_TEST_NOW=1796083200 MQ_TEST_HOLD_AT=wait-locked \
      MQ_TEST_STATE="$SB_STATE" MQ_TEST_SCENARIO="$(sc_dir wait_uutils_mkdir_fallback)" MQ_TEST_CALLS="$SB_CALLS" \
      "$BASH" "$mq" wait 7 --head "$SHA_HEAD" --repo o/r || c_rc=$?
    printf '%s\n' "$c_rc" >"$SB_DIR/u$idx.done"
    exit "$c_rc"
  ) >"$SB_DIR/u$idx.out" 2>"$SB_DIR/u$idx.err" &
  u_pids+=("$!")
done
u_held=0
for ((poll=0; poll<200; poll++)); do
  if [ -f "$SB_STATE/held-wait-locked" ]; then
    u_held=1
    break
  fi
  sleep 0.05
done
u_refused=0
if [ "$u_held" -eq 1 ]; then
  for ((poll=0; poll<200; poll++)); do
    for idx in 1 2; do
      if [ -f "$SB_DIR/u$idx.done" ] && [ "$(cat "$SB_DIR/u$idx.done")" = 20 ] \
        && grep -Eq 'already active or liveness is uncertain|watcher lock mutex .* busy' "$SB_DIR/u$idx.err"; then
        u_refused=1
        break 2
      fi
    done
    sleep 0.05
  done
fi
: >"$SB_STATE/release-wait-locked"
u_win=0 u_ref=0 u_other=0
for p in "${u_pids[@]}"; do
  rc=0
  wait "$p" || rc=$?
  case $rc in
    11) u_win=$((u_win + 1)) ;;
    20) u_ref=$((u_ref + 1)) ;;
    *) u_other=$((u_other + 1)) ;;
  esac
done
if [ "$u_held" -eq 1 ] && [ "$u_refused" -eq 1 ] && [ "$u_win" -eq 1 ] && [ "$u_ref" -eq 1 ] && [ "$u_other" -eq 0 ]; then
  ok wait_uutils_mkdir_fallback_single_owner
else
  not_ok wait_uutils_mkdir_fallback_single_owner "held=$u_held refused=$u_refused win=$u_win ref=$u_ref other=$u_other"
fi
assert_calls wait_uutils_mkdir_fallback '^gh api repos/o/r$' 1

completed=1
printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
