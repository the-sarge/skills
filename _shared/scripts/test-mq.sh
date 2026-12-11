#!/usr/bin/env bash
# Tests for _shared/scripts/mq. Offline: every gh call goes to the sequenced fake
# (testdata/mq/fake-gh) and every sleep to the fake clock, so nothing reaches the
# network or waits on the wall clock. Runs under macOS /bin/bash 3.2 and Linux bash;
# mq and the fake run under the same interpreter as this script ($BASH).
#
# Harness:
#
#   run_scenario [options] <name> <exit> <stdout-regex> -- <mq args...>
#       Runs mq once in a fresh sandbox and prints one ok/FAIL line. The sandbox has
#       the fake gh first on PATH, its own HOME and XDG_STATE_HOME, the fake clock
#       (MQ_SLEEP=fake), and testdata/mq/<name>/ as the fake's scenario directory
#       (a missing directory means no gh call is expected). The scenario fails on a
#       wrong exit status, stdout not matching <stdout-regex> (ERE, any line; an empty
#       stdout is one empty line, so '^$' asserts it and '' accepts anything), an
#       unexpected gh call, a fixture error, or a calls line left unconsumed.
#     -C <dir>    run in <dir> instead of an empty directory
#     -e <regex>  stderr must match <regex> too
#     -p <path>   PATH after the fake's bin directory (default: this script's PATH)
#     -s          the single word after -- is a bash snippet, run with mq sourced
#                 (its functions loaded, main not run) instead of mq arguments
#
#   scenario_start <name>; scenario_run [options] <exit> <stdout-regex> -- <args...>
#   (repeatable); scenario_end
#       run_scenario split into steps that share one sandbox: fake gh consumption,
#       fake clock and state directories persist between steps.
#
#   assert_calls <name> <regex> <count>
#       After a scenario: exactly <count> lines of its call log match <regex>. The
#       log ($MQ_TEST_CALLS) holds "gh <argv>" per gh call (the calls-file form:
#       -i dropped, newlines as spaces) and "sleep <seconds>" per fake sleep, in order.
#
#   expect_harness_failure <label> <regex> <run_scenario args...>
#       The harness must report the scenario as FAIL with a reason matching <regex>.
#
# Fixtures: testdata/mq/<name>/calls (format in the header of testdata/mq/fake-gh),
# response files beside it (or shared ones via ../), and an optional `now` file
# holding the epoch seconds that seed the fake clock (default 1796083200,
# 2026-12-01T00:00:00Z).
#
# shellcheck disable=SC2016 # snippets are single-quoted on purpose: they expand inside mq's shell
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
mq="$here/mq"
data="$here/testdata/mq"
fake_gh="$data/fake-gh"
default_now=1796083200

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
# Nothing from the caller's environment steers mq, gh or the fake.
unset MQ_SLEEP MQ_TEST_NOW MQ_TEST_STATE MQ_TEST_CALLS MQ_TEST_SCENARIO GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO

t=$(mktemp -d)
t=$(cd "$t" && pwd -P)
# Fail closed on an early exit: bash 3.2 can run the EXIT trap with $? reset to 0
# after a `set -u` abort, so `completed` is set only on the last line.
completed=0
cleanup() {
  cleanup_rc=$?
  rm -rf "$t"
  if [ "$cleanup_rc" -eq 0 ] && [ "$completed" -ne 1 ]; then
    printf 'FAIL harness exited before the end\n'
    cleanup_rc=1
  fi
  exit "$cleanup_rc"
}
trap cleanup EXIT

passed=0
failed=0
ok() {
  passed=$((passed + 1))
  printf 'ok   %s\n' "$1"
}
not_ok() { # <label> [detail-file]
  failed=$((failed + 1))
  printf 'FAIL %s\n' "$1"
  if [ -n "${2:-}" ] && [ -s "$2" ]; then sed 's/^/     /' "$2"; fi
}
harness_bug() {
  printf 'harness: %s\n' "$*" >&2
  exit 1
}

# matches <regex> <file>: some line of <file> matches; an empty file is one empty line.
matches() {
  if [ -s "$2" ]; then
    grep -Eq -- "$1" "$2"
  else
    grep -Eq -- "$1" <<<''
  fi
}

sb=
sb_name=
sb_now=
sb_step=0
problem() { printf '%s\n' "$*" >>"$sb/problems"; }

scenario_start() { # <name>
  sb_name=$1
  sb="$t/s/$1"
  [ ! -e "$sb" ] || harness_bug "duplicate scenario name: $1"
  mkdir -p "$sb/bin" "$sb/fake" "$sb/home" "$sb/cwd"
  : >"$sb/calls.log"
  : >"$sb/problems"
  printf "#!/bin/sh\nexec '%s' '%s' \"\$@\"\n" "$BASH" "$fake_gh" >"$sb/bin/gh"
  chmod +x "$sb/bin/gh"
  sb_now=$default_now
  if [ -f "$data/$1/now" ]; then read -r sb_now <"$data/$1/now"; fi
  sb_step=0
}

scenario_run() { # [-C dir] [-e stderr-regex] [-p path] [-s] <exit> <stdout-regex> -- <args...>
  local cwd="$sb/cwd" err_re='' path=$PATH snippet=0 want_rc want_out rc=0
  while :; do
    case ${1:-} in
      -C) cwd=$2; shift 2 ;;
      -e) err_re=$2; shift 2 ;;
      -p) path=$2; shift 2 ;;
      -s) snippet=1; shift ;;
      *) break ;;
    esac
  done
  if [ $# -lt 3 ] || [ "$3" != -- ]; then harness_bug "$sb_name: want <exit> <stdout-regex> -- <args>"; fi
  want_rc=$1 want_out=$2
  shift 3
  if [ "$snippet" = 1 ]; then
    [ $# -eq 1 ] || harness_bug "$sb_name: -s takes exactly one snippet word"
    # $0 is not mq's path, so sourcing mq loads its functions without running main.
    set -- -c '. "$1"; eval "$2"' mq-snippet "$mq" "$1"
  else
    set -- "$mq" "$@"
  fi
  sb_step=$((sb_step + 1))
  (cd "$cwd" && env PATH="$sb/bin:$path" HOME="$sb/home" XDG_STATE_HOME="$sb/home/.local/state" \
    MQ_SLEEP=fake MQ_TEST_NOW="$sb_now" MQ_TEST_STATE="$sb/fake" MQ_TEST_CALLS="$sb/calls.log" \
    MQ_TEST_SCENARIO="$data/$sb_name" "$BASH" "$@" >"$sb/out" 2>"$sb/err" </dev/null) || rc=$?
  local before
  before=$(wc -l <"$sb/problems")
  [ "$rc" = "$want_rc" ] || problem "step $sb_step: exit $rc, want $want_rc"
  matches "$want_out" "$sb/out" || problem "step $sb_step: stdout does not match /$want_out/"
  [ -z "$err_re" ] || matches "$err_re" "$sb/err" || problem "step $sb_step: stderr does not match /$err_re/"
  if [ "$(wc -l <"$sb/problems")" != "$before" ]; then
    { printf 'step %s stdout:\n' "$sb_step"; sed 's/^/  | /' "$sb/out"
      printf 'step %s stderr:\n' "$sb_step"; sed 's/^/  | /' "$sb/err"; } >>"$sb/problems"
  fi
  return 0
}

scenario_end() {
  local unconsumed
  if [ -s "$sb/fake/errors" ]; then sed 's/^/fake gh: /' "$sb/fake/errors" >>"$sb/problems"; fi
  if unconsumed=$(MQ_TEST_SCENARIO="$data/$sb_name" MQ_TEST_STATE="$sb/fake" MQ_TEST_CALLS=/dev/null \
    "$BASH" "$fake_gh" __mq_unconsumed 2>&1); then
    [ -z "$unconsumed" ] || printf '%s\n' "$unconsumed" | sed 's/^/fake gh: /' >>"$sb/problems"
  else
    problem "fake gh: cannot list unconsumed lines: $unconsumed"
  fi
  if [ -s "$sb/problems" ]; then not_ok "$sb_name" "$sb/problems"; else ok "$sb_name"; fi
  return 0
}

run_scenario() { # [options] <name> <exit> <stdout-regex> -- <args...>
  local opts=()
  while :; do
    case ${1:-} in
      -C | -e | -p) opts+=("$1" "$2"); shift 2 ;;
      -s) opts+=("$1"); shift ;;
      *) break ;;
    esac
  done
  local name=$1
  shift
  scenario_start "$name"
  scenario_run ${opts[@]+"${opts[@]}"} "$@"
  scenario_end
}

assert_calls() { # <name> <regex> <count>
  local log="$t/s/$1/calls.log" n
  [ -f "$log" ] || harness_bug "assert_calls: no scenario named $1"
  n=$(grep -Ec -- "$2" "$log" || true)
  if [ "$n" = "$3" ]; then
    ok "$1: $3 calls match /$2/"
  else
    sed 's/^/call log: /' "$log" >"$t/assert.detail"
    not_ok "$1: $n calls match /$2/, want $3" "$t/assert.detail"
  fi
}

expect_harness_failure() { # <label> <reason-regex> <run_scenario args...>
  local label=$1 re=$2 out
  shift 2
  # A subshell, so the inner verdict does not touch this run's counters.
  out=$(run_scenario "$@" 2>&1) || true
  printf '%s\n' "$out" >"$t/harness.detail"
  if grep -q '^FAIL ' "$t/harness.detail" && grep -Eq -- "$re" "$t/harness.detail"; then
    ok "$label"
  else
    not_ok "$label: harness did not fail with /$re/" "$t/harness.detail"
  fi
}

# --- usage and dispatch -------------------------------------------------------------
run_scenario -e 'unknown subcommand: frobnicate' usage_unknown_subcommand 2 '^$' -- frobnicate
run_scenario -e '^usage: mq ' usage_no_subcommand 2 '^$' --
run_scenario usage_help 0 '^usage: mq ' -- --help
run_scenario usage_help_short 0 '^usage: mq ' -- -h
run_scenario usage_help_word 0 '^usage: mq ' -- help
run_scenario usage_subcommand_help 0 '^usage: mq ' -- enqueue --help
for sub in mode evidence enqueue wait status; do
  run_scenario -e "^mq: $sub: not implemented" "stub_$sub" 2 '^$' -- "$sub"
done

# --- required tools -----------------------------------------------------------------
# mq runs by absolute $BASH, so a PATH of one directory is enough to hide a tool.
mkdir -p "$t/path-no-jq" "$t/path-no-git" "$t/path-none"
ln -s "$(command -v git)" "$t/path-no-jq/git"
ln -s "$(command -v jq)" "$t/path-no-git/jq"
run_scenario -p "$t/path-no-jq" -e '^mq: required tool not found: jq$' requires_core_tools 2 '^$' -- status
run_scenario -p "$t/path-no-git" -e '^mq: required tool not found: git$' requires_core_tools_git 2 '^$' -- status
run_scenario -p "$t/path-none" -e '^mq: required tool not found: jq git$' requires_core_tools_all_named 2 '^$' -- mode
run_scenario -p "$t/path-none" usage_help_needs_no_tools 0 '^usage: mq ' -- --help

# --- repository resolution ----------------------------------------------------------
mkrepo() { # <dir> [origin-url]
  mkdir -p "$1"
  git -C "$1" init -q
  if [ -n "${2:-}" ]; then git -C "$1" remote add origin "$2"; fi
}
mkrepo "$t/co-https" https://github.com/octo/widgets.git
mkdir -p "$t/co-https/sub/dir"
mkrepo "$t/co-https-bare" https://github.com/octo/widgets
mkrepo "$t/co-https-user" https://someone@github.com/octo/widgets.git
mkrepo "$t/co-scp" git@github.com:octo/widgets.git
mkrepo "$t/co-scp-bare" git@github.com:octo/widgets
mkrepo "$t/co-ssh" ssh://git@github.com/octo/widgets.git
mkrepo "$t/co-none"
mkrepo "$t/co-other-host" https://gitlab.com/octo/widgets.git
mkrepo "$t/co-lookalike" https://evil.example/x@github.com/octo/widgets.git
print_repo='resolve_repo repo ""; printf "%s\n" "$repo"'
run_scenario -s -C "$t/co-https/sub/dir" repo_defaults_to_checkout 0 '^octo/widgets$' -- "$print_repo"
assert_calls repo_defaults_to_checkout '^gh ' 0
run_scenario -s -C "$t/co-https-bare" repo_https_without_git_suffix 0 '^octo/widgets$' -- "$print_repo"
run_scenario -s -C "$t/co-https-user" repo_https_with_user 0 '^octo/widgets$' -- "$print_repo"
run_scenario -s -C "$t/co-scp" repo_scp_ssh 0 '^octo/widgets$' -- "$print_repo"
run_scenario -s -C "$t/co-scp-bare" repo_scp_ssh_without_git_suffix 0 '^octo/widgets$' -- "$print_repo"
run_scenario -s -C "$t/co-ssh" repo_ssh_url 0 '^octo/widgets$' -- "$print_repo"
run_scenario -s -C "$t/co-https" repo_flag_wins 0 '^other/thing$' -- 'resolve_repo repo other/thing; printf "%s\n" "$repo"'
run_scenario -s -e '^mq: invalid repository' repo_flag_invalid 2 '^$' -- 'resolve_repo repo "not a repo"; echo reached'
run_scenario -s repo_flag_git_suffix 0 '^octo/widgets$' -- 'resolve_repo repo octo/widgets.git; printf "%s\n" "$repo"'
run_scenario -s -e '^mq: invalid repository' repo_flag_dotdot 2 '^$' -- 'resolve_repo repo "octo/.."; echo reached'
# gh would follow GH_REPO/GH_HOST while resolve_repo insists on github.com: main drops them.
run_scenario -s -C "$t/co-https" main_ignores_gh_repo_and_gh_host 0 '^unset\|unset\|octo/widgets$' -- \
  'export GH_REPO=evil/thing GH_HOST=evil.example; cmd_status() { resolve_repo r ""; printf "%s|%s|%s\n" "${GH_REPO-unset}" "${GH_HOST-unset}" "$r"; }; main status'
run_scenario -s -C "$t/co-none" -e '^mq: cannot resolve the repository' repo_no_origin 2 '^$' -- "$print_repo"
run_scenario -s -e '^mq: cannot resolve the repository' repo_outside_checkout 2 '^$' -- "$print_repo"
run_scenario -s -C "$t/co-other-host" -e '^mq: origin is not a github.com' repo_other_host 2 '^$' -- "$print_repo"
run_scenario -s -C "$t/co-lookalike" -e '^mq: origin is not a github.com' repo_lookalike_host 2 '^$' -- "$print_repo"

# --- typed transport ----------------------------------------------------------------
# Every class in one pass, under mq's own `set -e`: gh_call never exits the script.
run_scenario -s gh_call_classifies_status 0 \
  '^ok-file=ok 201=ok 204=ok 404=not_found 401=forbidden 403=forbidden 429=server 500=server 503=server 422=transport 302=transport transport=transport $' -- \
  'for c in ok-file 201 204 404 401 403 429 500 503 422 302 transport; do gh_call b api "c/$c"; printf "%s=%s " "$c" "$MQ_ERR"; done; echo'
run_scenario -s gh_call_keeps_body_and_status 0 '^ok 200 \{"id":7\} \| transport 422 Validation Failed$' -- \
  'gh_call a api c/ok; s="$MQ_ERR $MQ_HTTP"; gh_call b api c/422; printf "%s %s | %s %s %s\n" "$s" "$(jq -c . <<<"$a")" "$MQ_ERR" "$MQ_HTTP" "$(jq -r .message <<<"$b")"'
run_scenario -s gh_call_graphql_errors_keep_body 0 "^ok 200 Field 'nope' doesn't exist on type 'Query'\$" -- \
  'q="query {
  nope
}"; gh_call b api graphql -f "query=$q"; printf "%s %s %s\n" "$MQ_ERR" "$MQ_HTTP" "$(jq -r ".errors[0].message" <<<"$b")"'
assert_calls gh_call_graphql_errors_keep_body '^gh api graphql -f query=query \{   nope \}$' 1
run_scenario -s gh_call_non_api_is_transport 0 '^transport \[\]$' -- \
  'gh_call b pr view 5; printf "%s [%s]\n" "$MQ_ERR" "$b"'
run_scenario -s gh_call_refuses_output_flags 0 '^transport transport transport$' -- \
  'r=; for f in --jq=.x --paginate -i; do gh_call b api repos/o/r "$f"; r="$r $MQ_ERR"; done; echo $r'
# A function shadows the fake: gh printed a 200 but then failed (a truncated body).
run_scenario -s gh_call_failed_2xx_is_transport 0 '^transport 200$' -- \
  'gh() { printf "HTTP/2.0 200 OK\r\n\r\n{\"partial\""; return 1; }; gh_call b api repos/o/r; printf "%s %s\n" "$MQ_ERR" "$MQ_HTTP"'
run_scenario -s gh_call_transport_clears_previous_body 0 '^transport \[\] \[\]$' -- \
  'gh_call b api c/ok; gh_call b api c/down; printf "%s [%s] [%s]\n" "$MQ_ERR" "$b" "$MQ_HTTP"'

run_scenario -s gh_paginate_follows_next 0 '^ok \[1,2,3\]$' -- \
  'gh_paginate all .workflow_runs repos/o/r/actions/runs; printf "%s %s\n" "$MQ_ERR" "$(jq -c "map(.id)" <<<"$all")"'
assert_calls gh_paginate_follows_next '^gh api repos/o/r/actions/runs\?per_page=100&page=[12]$' 2
run_scenario -s gh_paginate_page_fails_transport 0 '^transport 500 \[\]$' -- \
  'gh_paginate all .workflow_runs repos/o/r/actions/runs; printf "%s %s [%s]\n" "$MQ_ERR" "$MQ_HTTP" "$all"'
run_scenario -s gh_paginate_not_found_is_transport 0 '^transport 404 \[\]$' -- \
  'gh_paginate all . repos/o/r/actions/variables; printf "%s %s [%s]\n" "$MQ_ERR" "$MQ_HTTP" "$all"'
run_scenario -s gh_paginate_top_level_array_with_query 0 '^ok \["a","b"\]$' -- \
  'gh_paginate all . "repos/o/r/issues/5/timeline?filter=x"; printf "%s %s\n" "$MQ_ERR" "$(jq -c "map(.event)" <<<"$all")"'
run_scenario -s gh_paginate_items_not_array_transport 0 '^transport \[\]$' -- \
  'gh_paginate all .workflow_runs repos/o/r/actions/runs; printf "%s [%s]\n" "$MQ_ERR" "$all"'
run_scenario -s gh_paginate_malformed_page_transport 0 '^transport \[\]$' -- \
  'gh_paginate all .workflow_runs repos/o/r/actions/runs; printf "%s [%s]\n" "$MQ_ERR" "$all"'
# A failing final merge must not leave the last page's `ok` standing with an empty list.
run_scenario -s gh_paginate_merge_failure_transport 0 '^transport \[\]$' -- \
  'jq() { if [ "$1" = -cs ]; then return 5; fi; command jq "$@"; }; gh_paginate all .workflow_runs repos/o/r/actions/runs; printf "%s [%s]\n" "$MQ_ERR" "$all"'
run_scenario -s gh_paginate_empty_list 0 '^ok \[\]$' -- \
  'gh_paginate all .jobs repos/o/r/actions/runs/9/attempts/1/jobs; printf "%s %s\n" "$MQ_ERR" "$all"'

# --- the sequenced fake gh ----------------------------------------------------------
run_scenario -s fake_gh_sequenced_reads 0 '^a b not_found$' -- \
  'gh_call x api repos/o/r/pulls/1; a=$(jq -r .title <<<"$x"); gh_call x api repos/o/r/pulls/2; b=$(jq -r .title <<<"$x"); gh_call x api repos/o/r/pulls/1; printf "%s %s %s\n" "$a" "$b" "$MQ_ERR"'
run_scenario -s fake_gh_repeat_count 0 '^ok ok ok$' -- \
  'r=; for i in 1 2 3; do gh_call x api repos/o/r/pulls/1; r="$r $MQ_ERR"; done; echo $r'
assert_calls fake_gh_repeat_count '^gh api repos/o/r/pulls/1$' 3
# Twenty concurrent readers share one line answering twenty calls: none lost, none doubled.
run_scenario -s fake_gh_concurrent_consumption 0 '^20$' -- \
  'for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do (gh_call x api repos/o/r/pulls/1; echo "$MQ_ERR" >"r.$i") & done; wait; cat r.* | grep -c "^ok$"'
expect_harness_failure fake_gh_rejects_unexpected_call 'unexpected call: api repos/o/r/pulls/2$' \
  -s fake_gh_rejects_unexpected_call 0 '^ok transport$' -- \
  'gh_call x api repos/o/r/pulls/1; a=$MQ_ERR; gh_call x api repos/o/r/pulls/2; printf "%s %s\n" "$a" "$MQ_ERR"'
expect_harness_failure fake_gh_rejects_unconsumed_line 'unconsumed: line 3: api repos/o/r/pulls/2 404 \(1 left\)$' \
  -s fake_gh_rejects_unconsumed_line 0 '^ok$' -- 'gh_call x api repos/o/r/pulls/1; echo "$MQ_ERR"'
expect_harness_failure fake_gh_rejects_unconsumed_repeat 'unconsumed: line 1: .* \(1 left\)$' \
  -s fake_gh_rejects_unconsumed_repeat 0 '' -- 'gh_call x api repos/o/r/pulls/1; gh_call x api repos/o/r/pulls/1'
expect_harness_failure fake_gh_rejects_missing_response_file 'missing response file no-such.json' \
  -s fake_gh_rejects_missing_response_file 0 '' -- 'gh_call x api repos/o/r/pulls/1'
expect_harness_failure fake_gh_rejects_wrong_exit 'exit 0, want 3' fake_gh_rejects_wrong_exit 3 '' -- --help

# --- the fake clock -----------------------------------------------------------------
run_scenario -s fake_clock_advances_without_waiting 0 '^1796083200 3600 fast$' -- \
  'a=$(now); s=$SECONDS; mq_sleep 3600; w=$((SECONDS - s)); b=$(now); if [ "$w" -lt 5 ]; then f=fast; else f=slow; fi; printf "%s %s %s\n" "$a" "$((b - a))" "$f"'
assert_calls fake_clock_advances_without_waiting '^sleep 3600$' 1
scenario_start fake_clock_persists_across_invocations
scenario_run -s 0 '^$' -- 'mq_sleep 120; mq_sleep 600'
scenario_run -s 0 '^1800000720$' -- 'now'
scenario_end
assert_calls fake_clock_persists_across_invocations '^sleep (120|600)$' 2
run_scenario -s -e 'MQ_TEST_STATE' fake_clock_requires_state 2 '^$' -- 'unset MQ_TEST_STATE; t=$(now); echo "$t"'
run_scenario -s -e 'MQ_TEST_NOW' fake_clock_requires_seed 2 '^$' -- 'unset MQ_TEST_NOW; t=$(now); echo "$t"'
run_scenario -s -e 'whole number of seconds' sleep_rejects_non_integer 2 '^$' -- 'mq_sleep 1.5; echo reached'
run_scenario -s real_clock_now 0 '^close$' -- \
  'unset MQ_SLEEP; a=$(now); b=$(date +%s); if [ $((b - a)) -ge 0 ] && [ $((b - a)) -le 5 ]; then echo close; fi'

# --- mq shape ------------------------------------------------------------------------
shape="$data/shape"
canonical="$shape/canonical.yml"
mutations="$shape/mutations"
example="$data/policy.example.json"
# ere_quote <text>: an ERE matching <text> literally (builtins only: BSD and GNU sed
# disagree on backslashes inside bracket expressions).
ere_quote() {
  local s=$1 out='' c i
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in
      \\ | '[' | '.' | '*' | '^' | '$' | '+' | '?' | '(' | ')' | '{' | '|') out="$out\\$c" ;;
      *) out="$out$c" ;;
    esac
  done
  printf '%s' "$out"
}

run_scenario shape_canonical_ok 0 '^$' -- shape "$canonical" --policy "$example"
# --others may hold the checked file itself and workflows that stay out of the queue.
mkdir -p "$t/wf-clean"
cp "$canonical" "$t/wf-clean/ci.yml"
printf 'name: nightly\non:\n  schedule:\n    - cron: "0 3 * * *"\njobs:\n  fuzz:\n    name: fuzz\n    runs-on: ubuntu-latest\n    steps:\n      - run: task nightly\n' >"$t/wf-clean/nightly.yaml"
run_scenario shape_canonical_with_others_ok 0 '^$' -- shape "$t/wf-clean/ci.yml" --policy "$example" --others "$t/wf-clean"
# --others reads .yaml files too, and every spelling of the trigger: a mapping key, a
# plain string and a list.
others_case() { # <name> <file-name> <workflow text> <expected line>
  mkdir -p "$t/oth-$1"
  cp "$canonical" "$t/oth-$1/ci.yml"
  printf '%s' "$3" >"$t/oth-$1/$2"
  run_scenario "$1" 15 "^$(ere_quote "$4")\$" -- shape "$t/oth-$1/ci.yml" --policy "$example" --others "$t/oth-$1"
}
others_case shape_others_yaml_extension lint.yaml $'on:\n  merge_group:\njobs:\n  lint:\n    runs-on: x\n' \
  'others lint.yaml: merge_group trigger'
others_case shape_others_on_string lint.yml $'on: merge_group\njobs:\n  lint:\n    runs-on: x\n' \
  'others lint.yml: merge_group trigger'
others_case shape_others_on_list lint.yml $'on: [push, merge_group]\njobs:\n  lint:\n    runs-on: x\n' \
  'others lint.yml: merge_group trigger'
others_case shape_others_on_list_quoted lint.yml $'"on": ["push", "merge_group"]\njobs:\n  lint:\n    runs-on: x\n' \
  'others lint.yml: merge_group trigger'

# The shared mutation corpus (GridCast's validator runs the same materializer): one
# spec row per mutation; materialize.sh writes the files and expect.tsv, each file
# listed with the start of a deviation line mq shape must print for it (exit 15).
corpus="$t/corpus"
if ! "$BASH" "$shape/materialize.sh" "$corpus" >"$t/materialize.out" 2>&1; then
  not_ok "shape corpus: materialize.sh failed" "$t/materialize.out"
fi
# Deterministic: a second run writes the same bytes.
"$BASH" "$shape/materialize.sh" "$t/corpus-again" >/dev/null 2>&1 || true
if diff -r "$corpus" "$t/corpus-again" >"$t/materialize.diff" 2>&1; then
  ok "shape corpus: materialize.sh is deterministic"
else
  not_ok "shape corpus: materialize.sh output differs between runs" "$t/materialize.diff"
fi
# The corpus directory holds the spec and only the standalone files the spec names.
while IFS= read -r f; do
  f=${f##*/}
  [ "$f" = spec.tsv ] && continue
  if ! grep -qxF -- "$f" < <(cut -f1 "$corpus/expect.tsv"); then not_ok "shape corpus: mutations/$f is not named in spec.tsv"; fi
done < <(find "$mutations" -type f | LC_ALL=C sort)
canonical_json=$(yq -o=json -I=0 'explode(.)' "$canonical")
example_json=$(jq -cS . "$example")
unchanged() { # <materialized file>: succeeds when it parses equal to its base (a no-op)
  case $1 in
    *.others.yml) return 1 ;;
    *.policy.json) [ "$(jq -cS . "$1")" = "$example_json" ] ;;
    *) [ "$(yq -o=json -I=0 'explode(.)' "$1")" = "$canonical_json" ] ;;
  esac
}
while IFS=$'\t' read -r f line; do
  name=${f%%.*}
  [ -f "$corpus/$f" ] || { not_ok "shape corpus: expect.tsv lists missing file $f"; continue; }
  case $f in
    *.others.yml)
      mkdir -p "$t/others/$name"
      cp "$canonical" "$t/others/$name/ci.yml"
      cp "$corpus/$f" "$t/others/$name/$f"
      set -- shape "$t/others/$name/ci.yml" --policy "$example" --others "$t/others/$name"
      ;;
    *.policy.json)
      set -- shape "$canonical" --policy "$corpus/$f"
      ;;
    *.yml)
      set -- shape "$corpus/$f" --policy "$example"
      ;;
    *) harness_bug "shape corpus: unknown mutation kind $f" ;;
  esac
  # An expression that silently changes nothing fails here, whatever mq prints.
  if unchanged "$corpus/$f"; then not_ok "shape corpus: $f is unchanged from its base"; fi
  re="^$(ere_quote "$line")"
  # The quoted pattern must match its own line and be more than an anchor.
  if [ "$re" = '^' ] || ! grep -Eq -- "$re" <<<"$line"; then harness_bug "shape corpus: cannot quote: $line"; fi
  run_scenario "shape_$name" 15 "$re" -- "$@"
done <"$corpus/expect.tsv"
set --
[ "$(wc -l <"$corpus/expect.tsv")" -ge 50 ] || not_ok "shape corpus: fewer than 50 mutations materialized"
# The no-op check works: a copy of the corpus directory whose spec has one row that
# changes nothing (and one that edits a key canonical.yml lacks, leaving it unchanged).
mkdir -p "$t/noop/shape/mutations"
cp "$shape/materialize.sh" "$shape/canonical.yml" "$t/noop/shape/"
cp "$example" "$t/noop/policy.example.json"
printf 'noop\tyml\t.\tworkflow: x\nnoop_del\tyml\tdel(.jobs.nope)\tworkflow: x\nnoop_policy\tpolicy\t.version = 1\tpolicy: x\n' \
  >"$t/noop/shape/mutations/spec.tsv"
if "$BASH" "$t/noop/shape/materialize.sh" "$t/noop/out" >/dev/null 2>&1 &&
  unchanged "$t/noop/out/noop.yml" && unchanged "$t/noop/out/noop_del.yml" && unchanged "$t/noop/out/noop_policy.policy.json" &&
  ! unchanged "$corpus/job_needs.yml"; then
  ok "shape corpus: a no-op expression is detected"
else
  not_ok "shape corpus: a no-op expression is not detected"
fi

# Only jq and yq (plus the coreutils mq uses) are needed: no gh, no git.
mkdir -p "$t/path-shape" "$t/path-shape-no-yq"
for tool in jq yq mktemp rm tail cut cat sha256sum shasum; do
  if p=$(command -v "$tool"); then
    ln -s "$p" "$t/path-shape/$tool"
    [ "$tool" = yq ] || ln -s "$p" "$t/path-shape-no-yq/$tool"
  fi
done
run_scenario -p "$t/path-shape" shape_needs_only_jq_and_yq 0 '^$' -- shape "$canonical" --policy "$example"
run_scenario -p "$t/path-shape-no-yq" -e '^mq: required tool not found: yq$' shape_requires_yq 2 '^$' -- \
  shape "$canonical" --policy "$example"
# A parser that turns the `on:` key into boolean true, and a yq that is not mikefarah v4.
mkdir -p "$t/yq-on-true" "$t/yq-python"
printf '#!/bin/sh\ncase "$1" in --version) echo "yq (https://github.com/mikefarah/yq/) version v4.54.3" ;; *) echo "{\\"true\\":{\\"pull_request\\":{\\"types\\":[\\"opened\\"]}}}" ;; esac\n' >"$t/yq-on-true/yq"
printf '#!/bin/sh\necho "yq 3.4.3"\n' >"$t/yq-python/yq"
chmod +x "$t/yq-on-true/yq" "$t/yq-python/yq"
run_scenario -p "$t/yq-on-true:$PATH" -e 'unsupported parser' yq_misparses_on_key 2 '^$' -- shape "$canonical" --policy "$example"
run_scenario -p "$t/yq-python:$PATH" -e 'unsupported parser' shape_yq_not_mikefarah_v4 2 '^$' -- shape "$canonical" --policy "$example"

run_scenario -e '^mq: shape: ' shape_usage_no_policy 2 '^$' -- shape "$canonical"
run_scenario -e '^mq: shape: ' shape_usage_no_workflow 2 '^$' -- shape --policy "$example"
run_scenario -e '^mq: shape: ' shape_usage_missing_workflow_file 2 '^$' -- shape "$t/nope.yml" --policy "$example"
run_scenario -e '^mq: shape: ' shape_usage_unknown_option 2 '^$' -- shape "$canonical" --policy "$example" --frob
jq '.version = 2 | .job_env.CI_BASE_SHA = "x"' "$example" >"$t/policy-invalid.json"
run_scenario -e 'version: got 2, want 1' shape_invalid_policy_2 2 '^$' -- shape "$canonical" --policy "$t/policy-invalid.json"
printf 'jobs: [unclosed\n' >"$t/broken.yml"
run_scenario shape_unparseable_workflow_15 15 '^workflow: cannot parse as YAML$' -- shape "$t/broken.yml" --policy "$example"
printf -- '- just\n- a list\n' >"$t/list.yml"
run_scenario shape_not_a_mapping_15 15 '^workflow: not a mapping$' -- shape "$t/list.yml" --policy "$example"
# A lane missing from the workflow, and a job the policy does not list.
yq 'del(.jobs["ci-desktop-web"]) | .jobs.extra = .jobs["ci-native-linux-arm64"]' "$canonical" >"$t/lanes.yml"
run_scenario shape_missing_and_extra_job 15 '^workflow: missing job ci-desktop-web$' -- shape "$t/lanes.yml" --policy "$example"
run_scenario shape_extra_job 15 '^workflow: unexpected job extra$' -- shape "$t/lanes.yml" --policy "$example"
# Lanes of one setup kind share one pinned setup: a different go-version in one lane.
yq '.jobs["ci-desktop-web"].steps[2].with["go-version"] = "1.26.0"' "$canonical" >"$t/drift.yml"
run_scenario shape_setup_differs_between_lanes 15 '^job ci-desktop-web: step actions/setup-go differs from job ci-required$' -- \
  shape "$t/drift.yml" --policy "$example"
# Action pins are full commit SHAs.
yq '.jobs["ci-required"].steps[1].uses = "actions/checkout@v7"' "$canonical" >"$t/tagpin.yml"
run_scenario shape_checkout_tag_pin 15 '^job ci-required: step actions/checkout: uses: got "actions/checkout@v7", want actions/checkout@<40-hex commit SHA>$' -- \
  shape "$t/tagpin.yml" --policy "$example"

printf '%s passed, %s failed\n' "$passed" "$failed"
completed=1
[ "$failed" -eq 0 ]
