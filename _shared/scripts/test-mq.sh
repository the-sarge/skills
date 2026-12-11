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
#     -d <dir>    use <dir> as the fake's scenario directory instead of
#                 testdata/mq/<name>/ (scenarios generated at test time)
#     -e <regex>  stderr must match <regex> too
#     -p <path>   PATH after the fake's bin directory (default: this script's PATH)
#     -s          the single word after -- is a bash snippet, run with mq sourced
#                 (its functions loaded, main not run) instead of mq arguments
#
#   scenario_start <name> [<scenario-dir>]; scenario_run [options] <exit> <stdout-regex> -- <args...>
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
sb_data=
sb_now=
sb_step=0
problem() { printf '%s\n' "$*" >>"$sb/problems"; }

scenario_start() { # <name> [<scenario-dir>]
  sb_name=$1
  sb_data=${2:-$data/$1}
  sb="$t/s/$1"
  [ ! -e "$sb" ] || harness_bug "duplicate scenario name: $1"
  mkdir -p "$sb/bin" "$sb/fake" "$sb/home" "$sb/cwd"
  : >"$sb/calls.log"
  : >"$sb/problems"
  printf "#!/bin/sh\nexec '%s' '%s' \"\$@\"\n" "$BASH" "$fake_gh" >"$sb/bin/gh"
  chmod +x "$sb/bin/gh"
  sb_now=$default_now
  if [ -f "$sb_data/now" ]; then read -r sb_now <"$sb_data/now"; fi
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
    MQ_TEST_SCENARIO="$sb_data" "$BASH" "$@" >"$sb/out" 2>"$sb/err" </dev/null) || rc=$?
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
  if unconsumed=$(MQ_TEST_SCENARIO="$sb_data" MQ_TEST_STATE="$sb/fake" MQ_TEST_CALLS=/dev/null \
    "$BASH" "$fake_gh" __mq_unconsumed 2>&1); then
    [ -z "$unconsumed" ] || printf '%s\n' "$unconsumed" | sed 's/^/fake gh: /' >>"$sb/problems"
  else
    problem "fake gh: cannot list unconsumed lines: $unconsumed"
  fi
  if [ -s "$sb/problems" ]; then not_ok "$sb_name" "$sb/problems"; else ok "$sb_name"; fi
  return 0
}

run_scenario() { # [options] <name> <exit> <stdout-regex> -- <args...>
  local opts=() dir=''
  while :; do
    case ${1:-} in
      -C | -e | -p) opts+=("$1" "$2"); shift 2 ;;
      -d) dir=$2; shift 2 ;;
      -s) opts+=("$1"); shift ;;
      *) break ;;
    esac
  done
  local name=$1
  shift
  scenario_start "$name" ${dir:+"$dir"}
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
for sub in evidence enqueue wait status; do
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
run_scenario -s fake_gh_optional_line 0 '^ok$' -- 'gh_call x api repos/o/r/pulls/1; echo "$MQ_ERR"'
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

# --- mq mode -------------------------------------------------------------------------
# Scenarios are generated at test time in $t/mode/<name>/ from the base fixtures in
# testdata/mq/mode/ (repository o/r in queue mode at main), the canonical workflow and
# the example policy, with a small edit or two per scenario. Every read mq mode is
# expected to make is one keyed line of <dir>/keys (key TAB glob TAB response); mrun
# renders them as the fake's calls file, so a read mq skips is an unconsumed line and a
# read it adds is an unexpected call.
mb="$data/mode"
raw='api -H Accept: application/vnd.github.raw+json'
mkey() { # <key>: the standard glob TAB response of one read
  case $1 in
    repo) printf 'api repos/o/r\trepo.json' ;;
    branch) printf 'api repos/o/r/branches/main\tbranch.json' ;;
    root) printf 'api repos/o/r/git/trees/2222222222222222222222222222222222222222\ttree-root.json' ;;
    github) printf 'api repos/o/r/git/trees/3333333333333333333333333333333333333333\ttree-github.json' ;;
    workflows) printf 'api repos/o/r/git/trees/4444444444444444444444444444444444444444\ttree-workflows.json' ;;
    ci) printf '%s repos/o/r/git/blobs/5555555555555555555555555555555555555555\tci.yml' "$raw" ;;
    nightly) printf '%s repos/o/r/git/blobs/6666666666666666666666666666666666666666\tnightly.yml' "$raw" ;;
    rules) printf 'api repos/o/r/rules/branches/main?per_page=100&page=1\trules.json' ;;
    active) printf '%s repos/o/r/git/blobs/7777777777777777777777777777777777777777\tpolicy.json' "$raw" ;;
    pending) printf '%s repos/o/r/git/blobs/8888888888888888888888888888888888888888\tpending.json' "$raw" ;;
    ruleset) printf 'api repos/o/r/rulesets/100?includes_parents=true\truleset.json' ;;
    vars) printf 'api repos/o/r/actions/variables?per_page=100&page=1\tvariables.json' ;;
    orgvars) printf 'api repos/o/r/actions/organization-variables?per_page=100&page=1\torg-variables.json' ;;
    *) harness_bug "mkey: unknown key $1" ;;
  esac
}
mdir() { printf '%s/mode/%s' "$t" "$1"; }
mkeys() { # <name> <key...>: adds standard reads
  local d n=$1
  d=$(mdir "$n")
  shift
  for k in "$@"; do printf '%s\t%s\n' "$k" "$(mkey "$k")" >>"$d/keys"; done
}
madd() { printf '%s\t%s\t%s\n' "$2" "$3" "$4" >>"$(mdir "$1")/keys"; } # <name> <key> <glob> <response>
medit() { # <name> <key> <field 2=glob 3=response> <value>
  local d
  d=$(mdir "$1")
  awk -F'\t' -v OFS='\t' -v k="$2" -v f="$3" -v v="$4" '$1 == k { $f = v; hit = 1 } { print } END { exit !hit }' \
    "$d/keys" >"$d/keys.tmp" || harness_bug "medit: $1 has no key $2"
  mv "$d/keys.tmp" "$d/keys"
}
mresp() { medit "$1" "$2" 3 "$3"; }
mdrop() { # <name> <key...>
  local d n=$1 k
  d=$(mdir "$n")
  shift
  for k in "$@"; do
    awk -F'\t' -v k="$k" '$1 == k { hit = 1; next } { print } END { exit !hit }' "$d/keys" >"$d/keys.tmp" ||
      harness_bug "mdrop: $n has no key $k"
    mv "$d/keys.tmp" "$d/keys"
  done
}
mjq() { # <name> <file> <jq program>: edits a fixture file in place
  local d
  d=$(mdir "$1")
  jq "$3" "$d/$2" >"$d/$2.tmp" || harness_bug "mjq: $1 $2: $3"
  mv "$d/$2.tmp" "$d/$2"
}
mtext() { printf '%s' "$3" >"$(mdir "$1")/$2"; } # <name> <file> <text>
mrun() { # [run_scenario options] <name> <exit> <stdout-regex> [mq mode args...]
  local opts=()
  while :; do
    case ${1:-} in
      -e | -p | -C) opts+=("$1" "$2"); shift 2 ;;
      *) break ;;
    esac
  done
  local n=$1 rc=$2 re=$3 d
  shift 3
  d=$(mdir "$n")
  cut -f2,3 "$d/keys" | tr '\t' ' ' >"$d/calls"
  run_scenario ${opts[@]+"${opts[@]}"} -d "$d" "$n" "$rc" "$re" -- mode --repo o/r "$@"
}

no_queue_rule='map(select(.type != "merge_queue"))'
strict_on='map(if .type == "required_status_checks" then .parameters.strict_required_status_checks_policy = true else . end)'
strict_off='map(if .type == "required_status_checks" then .parameters.strict_required_status_checks_policy = false else . end)'
four_checks='map(if .type == "required_status_checks" then .parameters.required_status_checks |= .[0:4] else . end)'
no_vars='.total_count = 0 | .variables = []'
step1_keys='repo branch root github workflows ci nightly rules'
# mnew <name> <state>: a fresh scenario in one of the reference states.
#   plain       no policy, workflows without merge_group, no queue rule
#   unadopted   the canonical (merge_group) workflow without any policy file
#   queue       active policy, queue rule, MERGE_QUEUE=on, everything matching
#   transition  queue without the variable
#   direct      active policy, no queue rule, the full direct policy, no variable
#   dormant     pending policy only, the policy's dormant_baseline, no variable
mnew() {
  local n=$1 d
  d=$(mdir "$n")
  [ ! -e "$d" ] || harness_bug "mnew: duplicate scenario $n"
  mkdir -p "$d"
  cp "$mb"/* "$d/"
  cp "$canonical" "$d/ci.yml"
  cp "$example" "$d/policy.json"
  : >"$d/keys"
  # shellcheck disable=SC2086 # a key list
  mkeys "$n" $step1_keys
  case $2 in
    plain)
      cp "$mb/nightly.yml" "$d/ci.yml"
      mjq "$n" tree-github.json 'del(.tree[] | select(.path == "merge-queue.json"))'
      mjq "$n" rules.json "$no_queue_rule | $strict_on"
      ;;
    unadopted)
      mjq "$n" tree-github.json 'del(.tree[] | select(.path == "merge-queue.json"))'
      mjq "$n" rules.json "$no_queue_rule | $strict_on"
      mjq "$n" variables.json "$no_vars"
      mkeys "$n" vars orgvars
      ;;
    queue | transition | direct)
      mkeys "$n" active ruleset vars orgvars
      [ "$2" = queue ] || mjq "$n" variables.json "$no_vars"
      [ "$2" != direct ] || mjq "$n" rules.json "$no_queue_rule | $strict_on"
      ;;
    dormant)
      cp "$example" "$d/pending.json"
      mjq "$n" tree-github.json '(.tree[] | select(.path == "merge-queue.json")) |= (.path = "merge-queue.pending.json" | .sha = "8888888888888888888888888888888888888888")'
      mjq "$n" rules.json "$no_queue_rule | $strict_on | $four_checks"
      mjq "$n" ruleset.json ".bypass_actors = $(jq -c .dormant_baseline.bypass_actors "$example")"
      mjq "$n" variables.json "$no_vars"
      mkeys "$n" pending ruleset vars orgvars
      ;;
    *) harness_bug "mnew: unknown state $2" ;;
  esac
}

# Tools for runs that must not find yq (and the plain path needs nothing else).
mkdir -p "$t/path-mode-no-yq"
for tool in jq git awk grep mktemp rm rmdir mv cat sed tr mkdir sleep sort head tail wc cut date dirname basename; do
  if p=$(command -v "$tool"); then ln -s "$p" "$t/path-mode-no-yq/$tool"; fi
done

# The plain path: REST tree and blob reads plus the rules, nothing else, and no yq.
mnew mode_plain_direct_minimal_reads plain
mrun -p "$t/path-mode-no-yq" mode_plain_direct_minimal_reads 0 '^direct$'
assert_calls mode_plain_direct_minimal_reads '^gh ' 8
assert_calls mode_plain_direct_minimal_reads 'actions/(organization-)?variables' 0
assert_calls mode_plain_direct_minimal_reads 'rulesets' 0
assert_calls mode_plain_direct_minimal_reads 'graphql' 0
mnew mode_plain_no_github_dir plain
mjq mode_plain_no_github_dir tree-root.json 'del(.tree[] | select(.path == ".github"))'
mdrop mode_plain_no_github_dir github workflows ci nightly
mrun -p "$t/path-mode-no-yq" mode_plain_no_github_dir 0 '^direct$'
mnew mode_plain_no_workflows_dir plain
mjq mode_plain_no_workflows_dir tree-github.json 'del(.tree[] | select(.path == "workflows"))'
mdrop mode_plain_no_workflows_dir workflows ci nightly
mrun -p "$t/path-mode-no-yq" mode_plain_no_workflows_dir 0 '^direct$'
mnew mode_rules_500_indeterminate plain
mresp mode_rules_500_indeterminate rules 500
mrun mode_rules_500_indeterminate 3 '^hold: indeterminate rules-500$'

# Every spelling of the trigger sends a plain-looking repository to variant discovery,
# which finds merge_group without a policy. A file with a backslash is parsed with yq:
# an escaped trigger is a variant, and a backslash without one stays plain. A literal
# merge_group (even in a comment) is a variant, which then finds no trigger.
spelling() { # <sub> <ci.yml text> <exit> <regex> [plain]: plain = no variant reads
  local n="mode_trigger_spellings_variant/$1"
  mnew "$n" plain
  mtext "$n" ci.yml "$2"
  if [ "${5:-}" != plain ]; then
    mjq "$n" variables.json "$no_vars"
    mkeys "$n" vars orgvars
  fi
  mrun "$n" "$3" "$4"
}
spelling scalar $'name: ci\non: merge_group\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: task ci\n' 3 '^hold: policy merge-group-without-policy$'
spelling quoted $'name: ci\n"on": "merge_group"\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: task ci\n' 3 '^hold: policy merge-group-without-policy$'
spelling flow $'name: ci\non: [pull_request, merge_group]\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: task ci\n' 3 '^hold: policy merge-group-without-policy$'
spelling escaped $'name: ci\non: [pull_request, "merge\\x5fgroup"]\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: task ci\n' 3 '^hold: policy merge-group-without-policy$'
spelling escape_only $'name: ci\non: [pull_request]\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: "printf \'%s\\\\n\' ok"\n' 0 '^direct$' plain
# The reviewer's repros: a quote inside a plain scalar must not hide a later escape.
spelling w1 $'name: ci\nenv:\n  X: a:"b\non: [pull_request, "merge\\x5fgroup"]\njobs: {}\n' 3 '^hold: policy merge-group-without-policy$'
spelling w2 $'name: ci\nenv:\n  X: echo a,"b\non:\n  "merge\\x5fgroup": {}\njobs: {}\n' 3 '^hold: policy merge-group-without-policy$'
spelling escaped_map $'name: ci\n"o\\x6e":\n  pull_request:\n  "merge\\x5fgroup":\njobs: {}\n' 3 '^hold: policy merge-group-without-policy$'
spelling comment_only $'# no merge_group here yet\nname: ci\non: [pull_request]\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: task ci\n' 0 '^direct$'
mnew mode_escape_variant_needs_yq plain
mtext mode_escape_variant_needs_yq ci.yml $'on: ["merge\\x5fgroup"]\n'
mdrop mode_escape_variant_needs_yq nightly rules
mjq mode_escape_variant_needs_yq tree-workflows.json 'del(.tree[] | select(.path == "nightly.yml"))'
mrun -p "$t/path-mode-no-yq" mode_escape_variant_needs_yq 3 '^hold: indeterminate yq-unavailable$'
# A backslash without any trigger: plain with yq (no variant read), held without it.
mnew mode_backslash_plain_direct plain
mtext mode_backslash_plain_direct ci.yml $'name: ci\non: [pull_request]\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: "printf \'%s\\\\n\' ok"\n'
mrun mode_backslash_plain_direct 0 '^direct$'
assert_calls mode_backslash_plain_direct 'variables|rulesets' 0
mnew mode_backslash_without_yq_indeterminate plain
mtext mode_backslash_without_yq_indeterminate ci.yml $'name: ci\non: [pull_request]\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: "printf \'%s\\\\n\' ok"\n'
mdrop mode_backslash_without_yq_indeterminate nightly rules
mrun -p "$t/path-mode-no-yq" mode_backslash_without_yq_indeterminate 3 '^hold: indeterminate yq-unavailable$'
mnew mode_backslash_unparseable_indeterminate plain
mtext mode_backslash_unparseable_indeterminate ci.yml $'on: "\\q"\n'
mdrop mode_backslash_unparseable_indeterminate nightly rules
mrun mode_backslash_unparseable_indeterminate 3 '^hold: indeterminate workflow-ci\.yml-unparseable$'

# The text rule: 0 variant signal, 1 plain, 2 yq needed but unavailable, 3 unparseable.
# Files without merge_group or a backslash are never parsed.
mkdir -p "$t/sig"
printf 'run: |\n  echo "a\\b"\n  x: "\\x41"\n' >"$t/sig/a_block_backslash"
printf 'x: "a\\tb"\n' >"$t/sig/b_double_escape"
printf 'on: merge_group\n' >"$t/sig/c_trigger"
printf '{"on": ["merge\\x5fgroup"]}\n' >"$t/sig/d_flow_escape"
printf 'name: ci\nenv:\n  X: a:"b\non: [pull_request, "merge\\x5fgroup"]\njobs: {}\n' >"$t/sig/e_w1"
printf 'name: ci\nenv:\n  X: echo a,"b\non:\n  "merge\\x5fgroup": {}\njobs: {}\n' >"$t/sig/f_w2_map"
printf '"o\\x6e": ["merge\\x5fgroup"]\n' >"$t/sig/g_escaped_on_key"
printf 'on: [pull_request]\n# a comment naming merge_group\n' >"$t/sig/h_comment_literal"
printf 'on: [pull_request]\n' >"$t/sig/i_plain"
printf 'on: "\\q"\n' >"$t/sig/j_unparseable"
run_scenario -s mode_text_signal_cases 0 \
  '^a_block_backslash=1 b_double_escape=1 c_trigger=0 d_flow_escape=0 e_w1=0 f_w2_map=0 g_escaped_on_key=0 h_comment_literal=0 i_plain=1 j_unparseable=3 $' -- \
  "for f in '$t'/sig/*; do s=0; mode_text_signal \"\$f\" || s=\$?; printf '%s=%s ' \"\${f##*/}\" \"\$s\"; done; echo"
run_scenario -s -p "$t/path-mode-no-yq" mode_text_signal_without_yq 0 '^b_double_escape=2 c_trigger=0 i_plain=1 $' -- \
  "for f in '$t'/sig/b_double_escape '$t'/sig/c_trigger '$t'/sig/i_plain; do s=0; mode_text_signal \"\$f\" || s=\$?; printf '%s=%s ' \"\${f##*/}\" \"\$s\"; done; echo"

# Absence is proven only by a readable, untruncated parent tree.
mnew mode_plain_masked_404_holds/repo plain
mdrop mode_plain_masked_404_holds/repo branch root github workflows ci nightly rules
mresp mode_plain_masked_404_holds/repo repo 404
mrun mode_plain_masked_404_holds/repo 3 '^hold: indeterminate repo-404$'
mnew mode_plain_masked_404_holds/github_tree plain
mdrop mode_plain_masked_404_holds/github_tree workflows ci nightly rules
mresp mode_plain_masked_404_holds/github_tree github 404
mrun mode_plain_masked_404_holds/github_tree 3 '^hold: indeterminate tree-\.github-404$'
mnew mode_plain_masked_404_holds/workflow plain
mdrop mode_plain_masked_404_holds/workflow nightly rules
mresp mode_plain_masked_404_holds/workflow ci 404
mrun mode_plain_masked_404_holds/workflow 3 '^hold: indeterminate workflow-ci\.yml-404$'
mnew mode_plain_masked_404_holds/forbidden plain
mdrop mode_plain_masked_404_holds/forbidden rules
mresp mode_plain_masked_404_holds/forbidden nightly 403
mrun mode_plain_masked_404_holds/forbidden 3 '^hold: indeterminate workflow-nightly\.yml-403$'
mnew mode_tree_truncated_holds/workflows plain
mjq mode_tree_truncated_holds/workflows tree-workflows.json '.truncated = true'
mdrop mode_tree_truncated_holds/workflows ci nightly rules
mrun mode_tree_truncated_holds/workflows 3 '^hold: indeterminate tree-\.github/workflows-truncated$'
mnew mode_tree_truncated_holds/root plain
mjq mode_tree_truncated_holds/root tree-root.json 'del(.truncated)'
mdrop mode_tree_truncated_holds/root github workflows ci nightly rules
mrun mode_tree_truncated_holds/root 3 '^hold: indeterminate tree-root-truncated$'
mnew mode_policy_unreadable_tree_ok_holds/500 queue
mresp mode_policy_unreadable_tree_ok_holds/500 active 500
mrun mode_policy_unreadable_tree_ok_holds/500 3 '^hold: indeterminate policy-merge-queue\.json-500$'
mnew mode_policy_unreadable_tree_ok_holds/404 queue
mresp mode_policy_unreadable_tree_ok_holds/404 active 404
mrun mode_policy_unreadable_tree_ok_holds/404 3 '^hold: indeterminate policy-merge-queue\.json-404$'

# The reference states.
mnew mode_queue_ok queue
mrun mode_queue_ok 0 '^queue$'
mnew mode_transition transition
mrun mode_transition 3 '^hold: transition variable-absent$'
mnew mode_direct_variant_ok direct
mrun mode_direct_variant_ok 0 '^direct variant$'
mnew mode_dormant_direct_variant dormant
mrun mode_dormant_direct_variant 0 '^direct variant$'
mnew mode_unsafe direct
mjq mode_unsafe variables.json '.total_count = 1 | .variables = [{"name": "MERGE_QUEUE", "value": "on"}]'
mrun mode_unsafe 3 '^hold: unsafe variable-on-without-rule$'
mnew mode_queue_explicit_default_base queue
mrun mode_queue_explicit_default_base 0 '^queue$' --base refs/heads/main

# Policy files: lost, doubled, pending with a live signal.
mnew mode_adopted_policy_lost_policy unadopted
mrun mode_adopted_policy_lost_policy 3 '^hold: policy merge-group-without-policy$'
mnew mode_transition_missing_active_file_policy unadopted
mjq mode_transition_missing_active_file_policy rules.json "$(jq -c . "$mb/rules.json")"
mrun mode_transition_missing_active_file_policy 3 '^hold: policy merge-group-without-policy$'
mnew mode_both_policy_files_policy queue
cp "$example" "$(mdir mode_both_policy_files_policy)/pending.json"
mjq mode_both_policy_files_policy tree-github.json '.tree += [{"path": "merge-queue.pending.json", "mode": "100644", "type": "blob", "sha": "8888888888888888888888888888888888888888"}]'
mkeys mode_both_policy_files_policy pending
mrun mode_both_policy_files_policy 3 '^hold: policy both-policy-files$'
mnew mode_pending_with_rule_policy dormant
mjq mode_pending_with_rule_policy rules.json ". + [$(jq -c '.[] | select(.type == "merge_queue")' "$mb/rules.json")]"
mrun mode_pending_with_rule_policy 3 '^hold: policy pending-with-rule$'
mnew mode_pending_with_variable_policy dormant
mjq mode_pending_with_variable_policy variables.json '.total_count = 1 | .variables = [{"name": "MERGE_QUEUE", "value": "off"}]'
mrun mode_pending_with_variable_policy 3 '^hold: policy pending-with-variable$'
mnew mode_policy_schema_invalid_policy queue
mjq mode_policy_schema_invalid_policy policy.json '.merge_queue.max_entries_to_build = 2'
mrun mode_policy_schema_invalid_policy 3 '^hold: policy policy-schema: merge_queue\.max_entries_to_build: got 2, want 1$'

# The dormant baseline: strictness, one context, bypass scope, ruleset absent.
mnew mode_dormant_baseline_mismatch_policy/strictness dormant
mjq mode_dormant_baseline_mismatch_policy/strictness rules.json "$strict_off"
mrun mode_dormant_baseline_mismatch_policy/strictness 3 '^hold: policy rules: strict_required_status_checks_policy is false, want true$'
mnew mode_dormant_baseline_mismatch_policy/one_context dormant
mjq mode_dormant_baseline_mismatch_policy/one_context rules.json 'map(if .type == "required_status_checks" then .parameters.required_status_checks |= .[0:3] else . end)'
mrun mode_dormant_baseline_mismatch_policy/one_context 3 '^hold: policy rules: required check ci-native-windows is not required$'
mnew mode_dormant_baseline_mismatch_policy/bypass_scope dormant
mjq mode_dormant_baseline_mismatch_policy/bypass_scope ruleset.json '.bypass_actors[0].bypass_mode = "pull_request"'
mrun mode_dormant_baseline_mismatch_policy/bypass_scope 3 '^hold: policy bypass-actors$'
mnew mode_dormant_baseline_mismatch_policy/ruleset_absent dormant
mjq mode_dormant_baseline_mismatch_policy/ruleset_absent rules.json '[]'
mdrop mode_dormant_baseline_mismatch_policy/ruleset_absent ruleset
mrun mode_dormant_baseline_mismatch_policy/ruleset_absent 3 '^hold: policy rules: no required_status_checks rule$'
mnew mode_dormant_baseline_mismatch_policy/source_pin dormant
mjq mode_dormant_baseline_mismatch_policy/source_pin rules.json 'map(if .type == "required_status_checks" then .parameters.required_status_checks[1].integration_id = 57789 else . end)'
mrun mode_dormant_baseline_mismatch_policy/source_pin 3 '^hold: policy rules: required check ci-native-linux-arm64 has integration_id 57789, want 15368$'
# A baseline check recorded without a source pin (integration_id null) matches only a
# live check without one.
mnew mode_dormant_unpinned_check_direct_variant dormant
mjq mode_dormant_unpinned_check_direct_variant pending.json '.dormant_baseline.required_checks[0].integration_id = null'
mjq mode_dormant_unpinned_check_direct_variant rules.json 'map(if .type == "required_status_checks" then del(.parameters.required_status_checks[0].integration_id) else . end)'
mrun mode_dormant_unpinned_check_direct_variant 0 '^direct variant$'
mnew mode_dormant_baseline_mismatch_policy/pin_added dormant
mjq mode_dormant_baseline_mismatch_policy/pin_added pending.json '.dormant_baseline.required_checks[0].integration_id = null'
mrun mode_dormant_baseline_mismatch_policy/pin_added 3 '^hold: policy rules: required check ci-required has integration_id 15368, want no source pin$'

# R25: an absent integration_id is no source pin, a readable mismatch where a pin is wanted.
mnew mode_queue_unpinned_check_policy queue
mjq mode_queue_unpinned_check_policy rules.json 'map(if .type == "required_status_checks" then del(.parameters.required_status_checks[4].integration_id) else . end)'
mrun mode_queue_unpinned_check_policy 3 '^hold: policy rules: required check ci-desktop-web has no source pin, want integration_id 15368$'

# Bypass actors of every contributing ruleset, inherited ones included; nothing else.
# R24: the policy itself cannot permit a bypass, even one the live ruleset matches.
mnew mode_policy_bypass_matches_live_policy queue
actor='[{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]'
mjq mode_policy_bypass_matches_live_policy policy.json ".bypass_actors = $actor"
mjq mode_policy_bypass_matches_live_policy ruleset.json ".bypass_actors = $actor"
mrun mode_policy_bypass_matches_live_policy 3 '^hold: policy policy-schema: bypass_actors: got '
# M3: a bypass actor that does not say who, what or how is unreadable.
mnew mode_bypass_actor_incomplete_indeterminate transition
mjq mode_bypass_actor_incomplete_indeterminate ruleset.json '.bypass_actors = [{"actor_type": "RepositoryRole", "bypass_mode": "always"}]'
mrun mode_bypass_actor_incomplete_indeterminate 3 '^hold: indeterminate ruleset-100-bypass-actor-incomplete$'
# M1: an invalid policy does not hide unreadable inputs.
mnew mode_schema_invalid_rules_field_missing_indeterminate queue
mjq mode_schema_invalid_rules_field_missing_indeterminate policy.json '.merge_queue.max_entries_to_build = 2'
mjq mode_schema_invalid_rules_field_missing_indeterminate rules.json 'map(if .type == "required_status_checks" then del(.parameters.strict_required_status_checks_policy) else . end)'
mrun mode_schema_invalid_rules_field_missing_indeterminate 3 '^hold: indeterminate rules: strict_required_status_checks_policy \(ruleset 100\) is missing from the rules response$'
mnew mode_schema_invalid_unparseable_workflow_indeterminate queue
mjq mode_schema_invalid_unparseable_workflow_indeterminate policy.json '.merge_queue.max_entries_to_build = 2'
mtext mode_schema_invalid_unparseable_workflow_indeterminate nightly.yml $'jobs: [unclosed\n'
mrun mode_schema_invalid_unparseable_workflow_indeterminate 3 '^hold: indeterminate workflow-nightly\.yml-unparseable$'

mnew mode_transition_with_bypass_policy transition
mjq mode_transition_with_bypass_policy ruleset.json '.bypass_actors = [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]'
mrun mode_transition_with_bypass_policy 3 '^hold: policy bypass-actors$'
mnew mode_transition_hidden_bypass_indeterminate transition
mjq mode_transition_hidden_bypass_indeterminate ruleset.json 'del(.bypass_actors)'
mrun mode_transition_hidden_bypass_indeterminate 3 '^hold: indeterminate ruleset-100-bypass-hidden$'
inherited() { # <name> <ruleset-200 jq edit>: queue with a deletion rule also from org ruleset 200
  mnew "$1" queue
  mjq "$1" rules.json '. + [{"type": "deletion", "ruleset_source_type": "Organization", "ruleset_source": "o", "ruleset_id": 200}]'
  jq '.id = 200 | .source_type = "Organization" | .source = "o"' "$mb/ruleset.json" >"$(mdir "$1")/ruleset-200.json"
  mjq "$1" ruleset-200.json "$2"
  madd "$1" ruleset200 'api repos/o/r/rulesets/200?includes_parents=true' ruleset-200.json
}
inherited mode_inherited_bypass_policy '.bypass_actors = [{"actor_id": 1, "actor_type": "OrganizationAdmin", "bypass_mode": "always"}]'
mrun mode_inherited_bypass_policy 3 '^hold: policy bypass-actors$'
inherited mode_inherited_bypass_hidden_indeterminate 'del(.bypass_actors)'
mrun mode_inherited_bypass_hidden_indeterminate 3 '^hold: indeterminate ruleset-200-bypass-hidden$'
inherited mode_inherited_bypass_empty_queue '.'
mrun mode_inherited_bypass_empty_queue 0 '^queue$'
# Only rulesets that contribute rules to the target are read. Ruleset 300 (another
# branch's, with a bypass) is offered on every endpoint that could reveal it, as optional
# lines: reading it is harmless only if its bypass is ignored, and mq reads none of them.
mnew mode_unrelated_bypass_ignored queue
d=$(mdir mode_unrelated_bypass_ignored)
jq '.id = 300 | .name = "release" | .conditions.ref_name.include = ["refs/heads/release"]
  | .bypass_actors = [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]' "$mb/ruleset.json" >"$d/ruleset-300.json"
jq -s '[.[0], .[1]] | map({id, name, target, source_type, source, enforcement})' "$mb/ruleset.json" "$d/ruleset-300.json" >"$d/rulesets.json"
madd mode_unrelated_bypass_ignored ruleset300 'api repos/o/r/rulesets/300*' ruleset-300.json+optional
madd mode_unrelated_bypass_ignored rulesets 'api repos/o/r/rulesets\?*' rulesets.json+optional
mrun mode_unrelated_bypass_ignored 0 '^queue$'
assert_calls mode_unrelated_bypass_ignored 'rulesets' 1
assert_calls mode_unrelated_bypass_ignored 'rulesets/300|rulesets\?' 0
mnew mode_inherited_rule_later_page queue
d=$(mdir mode_inherited_rule_later_page)
jq '[.[] | select(.type == "pull_request") | .ruleset_source_type = "Organization" | .ruleset_source = "o" | .ruleset_id = 200]' "$mb/rules.json" >"$d/rules-p2.json"
mjq mode_inherited_rule_later_page rules.json 'map(select(.type != "pull_request"))'
jq '.id = 200 | .source_type = "Organization" | .source = "o"' "$mb/ruleset.json" >"$d/ruleset-200.json"
mresp mode_inherited_rule_later_page rules rules.json+next
madd mode_inherited_rule_later_page rules2 'api repos/o/r/rules/branches/main?per_page=100&page=2' rules-p2.json
madd mode_inherited_rule_later_page ruleset200 'api repos/o/r/rulesets/200?includes_parents=true' ruleset-200.json
mrun mode_inherited_rule_later_page 0 '^queue$'

# Variables: every page, exact value, no organization variable.
mnew mode_variable_later_page queue
d=$(mdir mode_variable_later_page)
printf '{"total_count": 101, "variables": [{"name": "OTHER", "value": "x"}]}\n' >"$d/variables-p1.json"
mresp mode_variable_later_page vars variables-p1.json+next
madd mode_variable_later_page vars2 'api repos/o/r/actions/variables?per_page=100&page=2' variables.json
mrun mode_variable_later_page 0 '^queue$'
mnew mode_org_variable_later_page_value queue
d=$(mdir mode_org_variable_later_page_value)
printf '{"total_count": 101, "variables": [{"name": "OTHER", "value": "x", "visibility": "all"}]}\n' >"$d/org-p1.json"
printf '{"total_count": 101, "variables": [{"name": "merge_queue", "value": "on", "visibility": "all"}]}\n' >"$d/org-p2.json"
mresp mode_org_variable_later_page_value orgvars org-p1.json+next
madd mode_org_variable_later_page_value orgvars2 'api repos/o/r/actions/organization-variables?per_page=100&page=2' org-p2.json
mrun mode_org_variable_later_page_value 3 '^hold: value org-variable$'
mnew mode_value_uppercase queue
mjq mode_value_uppercase variables.json '.variables[0].value = "ON"'
mrun mode_value_uppercase 3 '^hold: value variable-not-on$'
mnew mode_value_off_transition_state queue
mjq mode_value_off_transition_state variables.json '.variables[0].value = "off"'
mrun mode_value_off_transition_state 3 '^hold: value variable-not-on$'
mnew mode_variables_forbidden_indeterminate queue
mresp mode_variables_forbidden_indeterminate vars 403
mrun mode_variables_forbidden_indeterminate 3 '^hold: indeterminate variables-403$'

# Precedence: indeterminate, then policy, value, unsafe, transition.
mnew mode_precedence_unreadable_over_mismatch queue
mjq mode_precedence_unreadable_over_mismatch rules.json "$strict_on"
mresp mode_precedence_unreadable_over_mismatch orgvars 500
mrun mode_precedence_unreadable_over_mismatch 3 '^hold: indeterminate org-variables-500$'
mnew mode_precedence_policy_over_value queue
mjq mode_precedence_policy_over_value rules.json "$strict_on"
mjq mode_precedence_policy_over_value variables.json '.variables[0].value = "On"'
mrun mode_precedence_policy_over_value 3 '^hold: policy rules: strict_required_status_checks_policy is true, want false$'
mnew mode_precedence_value_over_unsafe direct
mjq mode_precedence_value_over_unsafe variables.json '.total_count = 1 | .variables = [{"name": "MERGE_QUEUE", "value": "on"}]'
mjq mode_precedence_value_over_unsafe org-variables.json '.total_count = 1 | .variables = [{"name": "MERGE_QUEUE", "value": "on"}]'
mrun mode_precedence_value_over_unsafe 3 '^hold: value org-variable$'

# Readable mismatches of the effective rules against the policy.
mismatch() { # <name> <state> <rules jq edit> <detail regex>
  mnew "$1" "$2"
  mjq "$1" rules.json "$3"
  mrun "$1" 3 "^hold: policy $4\$"
}
mismatch mode_direct_variant_strict_off_policy direct "$strict_off" 'rules: strict_required_status_checks_policy is false, want true'
mismatch mode_direct_variant_four_checks_policy direct "$four_checks" 'rules: required check ci-desktop-web is not required'
mismatch mode_queue_four_checks_policy queue "$four_checks" 'rules: required check ci-desktop-web is not required'
mismatch mode_wrong_integration_policy queue 'map(if .type == "required_status_checks" then .parameters.required_status_checks[3].integration_id = 57789 else . end)' \
  'rules: required check ci-native-windows has integration_id 57789, want 15368'
mismatch mode_queue_params_policy queue 'map(if .type == "merge_queue" then .parameters.max_entries_to_build = 5 else . end)' \
  'rules: merge_queue max_entries_to_build is 5, want 1'
mismatch mode_queue_strict_on_policy queue "$strict_on" 'rules: strict_required_status_checks_policy is true, want false'
mismatch mode_missing_deletion_policy queue 'map(select(.type != "deletion"))' 'rules: no deletion rule'
mismatch mode_missing_non_fast_forward_policy queue 'map(select(.type != "non_fast_forward"))' 'rules: no non_fast_forward rule'
mismatch mode_missing_pull_request_rule_policy queue 'map(select(.type != "pull_request"))' 'rules: no pull_request rule'
mismatch mode_two_queue_rules_policy queue '. + [.[] | select(.type == "merge_queue")]' 'rules: 2 merge_queue rules, want 1'
mismatch mode_squash_only_policy/rule queue 'map(if .type == "pull_request" then .parameters.allowed_merge_methods = ["squash", "merge"] else . end)' \
  'rules: pull_request allowed_merge_methods is \["squash","merge"\], want \["squash"\]'
mnew mode_rules_field_missing_indeterminate queue
mjq mode_rules_field_missing_indeterminate rules.json 'map(if .type == "pull_request" then del(.parameters.allowed_merge_methods) else . end)'
mrun mode_rules_field_missing_indeterminate 3 '^hold: indeterminate rules: pull_request allowed_merge_methods \(ruleset 100\) is missing from the rules response$'
mnew mode_direct_variant_bypass_policy direct
mjq mode_direct_variant_bypass_policy ruleset.json '.bypass_actors = [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]'
mrun mode_direct_variant_bypass_policy 3 '^hold: policy bypass-actors$'

# Repository settings.
setting() { # <name> <state> <repo.json edit> <exit> <regex>
  mnew "$1" "$2"
  mjq "$1" repo.json "$3"
  mrun "$1" "$4" "$5"
}
setting mode_forking_policy queue '.allow_forking = true' 3 '^hold: policy settings-allow_forking$'
setting mode_auto_merge_policy queue '.allow_auto_merge = true' 3 '^hold: policy settings-allow_auto_merge$'
setting mode_squash_only_policy/settings queue '.allow_merge_commit = true' 3 '^hold: policy settings-allow_merge_commit$'
setting mode_squash_only_policy/rebase transition '.allow_rebase_merge = true' 3 '^hold: policy settings-allow_rebase_merge$'
setting mode_settings_field_missing_indeterminate/null queue '.allow_auto_merge = null' 3 '^hold: indeterminate settings-allow_auto_merge-missing$'
setting mode_settings_field_missing_indeterminate/absent transition 'del(.allow_squash_merge)' 3 '^hold: indeterminate settings-allow_squash_merge-missing$'

# The shape check at the pinned revision: guard changed, lane removed, task substituted,
# validator step removed (the shared corpus supplies three of them).
drift() { # <sub> <ci.yml file> <detail regex>
  local n="mode_shape_drift_policy/$1"
  mnew "$n" queue
  cp "$2" "$(mdir "$n")/ci.yml"
  mrun "$n" 3 "^hold: policy shape: $3"
}
drift guard_changed "$corpus/job_guard_altered.yml" 'job ci-native-windows: if: got '
yq 'del(.jobs["ci-desktop-web"])' "$canonical" >"$t/mode-lane-removed.yml"
drift lane_removed "$t/mode-lane-removed.yml" 'workflow: missing job ci-desktop-web$'
drift task_substituted "$corpus/task_substituted.yml" 'job ci-desktop-windows: step Task: run: got "task ci-desktop-web"'
drift validator_step_removed "$corpus/workflow_contract_missing.yml" 'job ci-required: missing step Workflow contract$'
mnew mode_shape_drift_policy/other_workflow queue
mtext mode_shape_drift_policy/other_workflow nightly.yml $'on: [merge_group]\njobs:\n  x:\n    runs-on: y\n'
mrun mode_shape_drift_policy/other_workflow 3 '^hold: policy shape: others nightly\.yml: merge_group trigger$'
mnew mode_shape_no_ci_yml_policy direct
mjq mode_shape_no_ci_yml_policy tree-workflows.json 'del(.tree[] | select(.path == "ci.yml"))'
mdrop mode_shape_no_ci_yml_policy ci
mrun mode_shape_no_ci_yml_policy 3 '^hold: policy shape: no \.github/workflows/ci\.yml$'
mnew mode_yq_missing_variant_indeterminate queue
mdrop mode_yq_missing_variant_indeterminate active ruleset vars orgvars
mrun -p "$t/path-mode-no-yq" mode_yq_missing_variant_indeterminate 3 '^hold: indeterminate yq-unavailable$'

# Non-default targets: rules and policy at the target, the variable ignored.
nondefault() { # <name> <state>
  mnew "$1" "$2"
  medit "$1" branch 2 'api repos/o/r/branches/release'
  medit "$1" rules 2 'api repos/o/r/rules/branches/release?per_page=100&page=1'
}
nondefault mode_non_default_target_direct queue
mjq mode_non_default_target_direct rules.json '[]'
mdrop mode_non_default_target_direct active ruleset vars orgvars
mrun mode_non_default_target_direct 0 '^direct$' --base release
# MERGE_QUEUE=on in the repository and an organization variable, offered as optional
# reads: on the default branch either is a hold; here neither may matter.
nondefault mode_non_default_target_with_variable_on direct
cp "$mb/variables.json" "$(mdir mode_non_default_target_with_variable_on)/variables.json"
mjq mode_non_default_target_with_variable_on org-variables.json '.total_count = 1 | .variables = [{"name": "MERGE_QUEUE", "value": "on"}]'
mresp mode_non_default_target_with_variable_on vars variables.json+optional
mresp mode_non_default_target_with_variable_on orgvars org-variables.json+optional
mrun mode_non_default_target_with_variable_on 0 '^direct variant$' --base release
assert_calls mode_non_default_target_with_variable_on 'variables' 0
nondefault mode_non_default_target_queue_rule transition
mdrop mode_non_default_target_queue_rule vars orgvars
mrun mode_non_default_target_queue_rule 0 '^queue$' --base release
nondefault mode_non_default_target_plain plain
mrun mode_non_default_target_plain 0 '^direct$' --base release

# Usage.
run_scenario -e '^mq: mode: unknown option --frob' mode_usage_unknown_option 2 '^$' -- mode --repo o/r --frob
run_scenario -e '^mq: mode: ' mode_usage_positional 2 '^$' -- mode --repo o/r main
run_scenario -e '^mq: mode: --base needs a value' mode_usage_base_value 2 '^$' -- mode --repo o/r --base

printf '%s passed, %s failed\n' "$passed" "$failed"
completed=1
[ "$failed" -eq 0 ]
