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
#     -E N=V      (scenario_run, scenario_spawn) an extra environment variable for this
#                 step, after the sandbox's own (so -E XDG_STATE_HOME=... is a second
#                 host's state, and -E MQ_TEST_KILL_AT=<point> kills mq there)
#
#   scenario_start <name> [<scenario-dir>]; scenario_run [options] <exit> <stdout-regex> -- <args...>
#   (repeatable); scenario_end
#       run_scenario split into steps that share one sandbox: fake gh consumption,
#       fake clock and state directories persist between steps.
#
#   scenario_spawn [-E N=V]... <tag> -- <mq args...>; scenario_join <tag> <exit> <stdout-regex>
#       One mq run started in the background inside the current sandbox, and its join
#       (checked like a scenario_run step). Concurrent runs share the fake gh state.
#   scenario_await <point>; scenario_release <point>
#       Synchronise with a run started with -E MQ_TEST_HOLD_AT=<point>: wait until it
#       reaches the point (mq creates $MQ_TEST_STATE/held-<point>), then let it go on.
#
#   assert_calls <name> <regex> <count>
#       After a scenario: exactly <count> lines of its call log match <regex>. The
#       log ($MQ_TEST_CALLS) holds "gh <argv>" per gh call (the calls-file form:
#       -i dropped, newlines as spaces) and "sleep <seconds>" per fake sleep, in order.
#       Request fields mq sends with -f/-F (a mutation's expectedHeadOid, say) are
#       argv, so they are in the log; mq sends no request body on stdin.
#
#   assert_order <name> <regex-a> <regex-b>
#       After a scenario: both occur in its call log and the last line matching <a>
#       comes before the first line matching <b>.
#
#   assert_json <name> <file> <jq-expression>
#       <file> (relative to the scenario's sandbox) is JSON and <jq-expression> is true.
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

# sb_env <path> [N=V...]: the sandbox environment of one mq run, as env arguments in
# sb_envs.
sb_env() {
  local path=$1
  shift
  sb_envs=(PATH="$sb/bin:$path" HOME="$sb/home" XDG_STATE_HOME="$sb/home/.local/state"
    MQ_SLEEP=fake MQ_TEST_NOW="$sb_now" MQ_TEST_STATE="$sb/fake" MQ_TEST_CALLS="$sb/calls.log"
    MQ_TEST_SCENARIO="$sb_data" "$@")
}

# sb_check <rc> <want-rc> <want-out> <err-regex> <out-file> <err-file>: one step's verdict.
sb_check() {
  local before
  before=$(wc -l <"$sb/problems")
  [ "$1" = "$2" ] || problem "step $sb_step: exit $1, want $2"
  matches "$3" "$5" || problem "step $sb_step: stdout does not match /$3/"
  [ -z "$4" ] || matches "$4" "$6" || problem "step $sb_step: stderr does not match /$4/"
  if [ "$(wc -l <"$sb/problems")" != "$before" ]; then
    { printf 'step %s stdout:\n' "$sb_step"; sed 's/^/  | /' "$5"
      printf 'step %s stderr:\n' "$sb_step"; sed 's/^/  | /' "$6"; } >>"$sb/problems"
  fi
}

scenario_run() { # [-C dir] [-e stderr-regex] [-p path] [-s] [-E N=V] <exit> <stdout-regex> -- <args...>
  local cwd="$sb/cwd" err_re='' path=$PATH snippet=0 want_rc want_out rc=0 extra=()
  while :; do
    case ${1:-} in
      -C) cwd=$2; shift 2 ;;
      -e) err_re=$2; shift 2 ;;
      -p) path=$2; shift 2 ;;
      -s) snippet=1; shift ;;
      -E) extra+=("$2"); shift 2 ;;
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
  sb_env "$path" ${extra[@]+"${extra[@]}"}
  (cd "$cwd" && env "${sb_envs[@]}" "$BASH" "$@" >"$sb/out" 2>"$sb/err" </dev/null) || rc=$?
  sb_check "$rc" "$want_rc" "$want_out" "$err_re" "$sb/out" "$sb/err"
  return 0
}

scenario_spawn() { # [-E N=V]... <tag> -- <mq args...>
  local extra=() tag
  while [ "${1:-}" = -E ]; do extra+=("$2"); shift 2; done
  tag=$1
  [ "${2:-}" = -- ] || harness_bug "$sb_name: scenario_spawn <tag> -- <args>"
  shift 2
  sb_env "$PATH" ${extra[@]+"${extra[@]}"}
  rm -f "$sb/rc.$tag"
  (
    rc=0
    cd "$sb/cwd" && env "${sb_envs[@]}" "$BASH" "$mq" "$@" >"$sb/out.$tag" 2>"$sb/err.$tag" </dev/null || rc=$?
    printf '%s\n' "$rc" >"$sb/rc.$tag.tmp"
    mv "$sb/rc.$tag.tmp" "$sb/rc.$tag"
  ) &
}

# sb_await_file <file>: waits up to 60 s of wall-clock time (synchronisation only);
# fails the scenario when the file does not appear.
sb_await_file() {
  local n=0
  until [ -e "$1" ]; do
    n=$((n + 1))
    if [ "$n" -ge 1200 ]; then
      problem "${1##*/} did not appear within 60 s"
      return 0
    fi
    sleep 0.05
  done
}
scenario_await() { sb_await_file "$sb/fake/held-$1"; }
scenario_release() { : >"$sb/fake/release-$1"; }

scenario_join() { # <tag> <exit> <stdout-regex>
  local rc
  sb_await_file "$sb/rc.$1"
  read -r rc <"$sb/rc.$1"
  sb_step=$((sb_step + 1))
  sb_check "$rc" "$2" "$3" '' "$sb/out.$1" "$sb/err.$1"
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
      -C | -e | -p | -E) opts+=("$1" "$2"); shift 2 ;;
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

assert_order() { # <name> <regex-a> <regex-b>
  local log="$t/s/$1/calls.log" a b
  [ -f "$log" ] || harness_bug "assert_order: no scenario named $1"
  a=$(grep -En -- "$2" "$log" | tail -n 1 | cut -d: -f1) || true
  b=$(grep -En -- "$3" "$log" | head -n 1 | cut -d: -f1) || true
  if [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; then
    ok "$1: /$2/ before /$3/"
  else
    sed 's/^/call log: /' "$log" >"$t/assert.detail"
    not_ok "$1: /$2/ (last at line ${a:-none}) is not before /$3/ (first at line ${b:-none})" "$t/assert.detail"
  fi
}

assert_json() { # <name> <file> <jq-expression>
  local f="$t/s/$1/$2"
  if [ -f "$f" ] && jq -e "$3" "$f" >/dev/null 2>&1; then
    ok "$1: $2 satisfies $3"
  else
    { printf '%s:\n' "$2"; cat "$f" 2>&1 || true; } >"$t/assert.detail"
    not_ok "$1: $2 does not satisfy $3" "$t/assert.detail"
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
# gh would follow GH_REPO/GH_HOST, or a configured Enterprise default host, while
# resolve_repo insists on github.com: main drops GH_REPO and pins GH_HOST to github.com
# (C-019), exported to every gh call, REST and GraphQL alike.
run_scenario -s -C "$t/co-https" main_ignores_gh_repo_and_gh_host 0 '^unset\|github\.com\|octo/widgets$' -- \
  'export GH_REPO=evil/thing GH_HOST=evil.example; cmd_status() { resolve_repo r ""; printf "%s|%s|%s\n" "${GH_REPO-unset}" "${GH_HOST-unset}" "$r"; }; main status'
for v in evil.example unset; do
  run_scenario -s "gh_host_pinned_for_every_call/$v" 0 '^rest GH_HOST=github\.com graphql GH_HOST=github\.com $' -- \
    "[ $v = unset ] || export GH_HOST=$v; gh() { printf '%s %s ' \"\$3\" \"\$(env | grep '^GH_HOST=')\" >>hosts; }
     cmd_status() { gh_call b api rest; gh_call b api graphql; cat hosts; }; main status"
done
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

# A page is exactly one JSON document: an empty or blank 200 body, on the first or a
# later page, is no page. The read is transport and its partial accumulation is
# discarded; a genuinely empty collection still reads (C-010).
pg_dir() { # <name> <calls line...>: prints a scenario directory with the shared pages
  local d="$t/pg/$1"
  shift
  mkdir -p "$d"
  printf '%s\n' "$@" >"$d/calls"
  : >"$d/empty.json"
  printf ' \n\t\n' >"$d/blank.json"
  printf '{"workflow_runs": [{"id": 1}]}\n' >"$d/runs-p1.json"
  printf '{"data": {"c": {"nodes": [{"id": 1}], "pageInfo": {"hasNextPage": true, "endCursor": "c1"}}}}\n' >"$d/gql-p1.json"
  printf '{"data": {"c": {"nodes": [], "pageInfo": {"hasNextPage": false, "endCursor": null}}}}\n' >"$d/gql-none.json"
  printf '%s' "$d"
}
pg_rest='gh_paginate all .workflow_runs repos/o/r/actions/runs; printf "%s [%s]\n" "$MQ_ERR" "$all"'
pg_gql='mq_tmp=$PWD; gql_nodes all .data.c -f query=q; printf "%s [%s]\n" "$MQ_ERR" "$all"'
for b in empty blank; do
  n=gh_paginate_${b}_first_page_transport
  run_scenario -s -d "$(pg_dir $n "api repos/o/r/actions/runs?per_page=100&page=1 $b.json")" $n 0 '^transport \[\]$' -- "$pg_rest"
  n=gh_paginate_${b}_later_page_transport
  run_scenario -s -d "$(pg_dir $n "api repos/o/r/actions/runs?per_page=100&page=1 runs-p1.json+next" \
    "api repos/o/r/actions/runs?per_page=100&page=2 $b.json")" $n 0 '^transport \[\]$' -- "$pg_rest"
  n=gql_nodes_${b}_first_page_transport
  run_scenario -s -d "$(pg_dir $n "api graphql -f query=q $b.json")" $n 0 '^transport \[\]$' -- "$pg_gql"
  n=gql_nodes_${b}_later_page_transport
  run_scenario -s -d "$(pg_dir $n "api graphql -f query=q gql-p1.json" "api graphql -f query=q -f after=c1 $b.json")" \
    $n 0 '^transport \[\]$' -- "$pg_gql"
done
n=gql_nodes_two_documents_transport
run_scenario -s -d "$(pg_dir $n "api graphql -f query=q gql-none.json")" $n 0 '^transport \[\]$' -- \
  'mq_tmp=$PWD; gh() { command gh "$@" | sed "/^{/p"; }; gql_nodes all .data.c -f query=q; printf "%s [%s]\n" "$MQ_ERR" "$all"'
n=gql_nodes_empty_connection_ok
run_scenario -s -d "$(pg_dir $n "api graphql -f query=q gql-none.json")" $n 0 '^ok \[\[\]\]$' -- "$pg_gql"
n=gql_nodes_follows_cursor
run_scenario -s -d "$(pg_dir $n "api graphql -f query=q gql-p1.json" "api graphql -f query=q -f after=c1 gql-none.json")" \
  $n 0 '^ok \[\[\{"id":1\}\]\]$' -- "$pg_gql"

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
    *.invalid.policy.json)
      [ "$(jq -cS . "$1")" = "$example_json" ] ||
        { [ -f "${1%.invalid.policy.json}.yml" ] && unchanged "${1%.invalid.policy.json}.yml"; } ;;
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
    *.invalid.policy.json)
      # A policy the version-1 schema rejects (the global task mapping, C-013), checked
      # alone or with the workflow of its pair: exit 2, the prefix a line of the report.
      wf=$canonical
      [ ! -f "$corpus/$name.yml" ] || wf=$corpus/$name.yml
      run_scenario -e "^  $(ere_quote "$line")" "shape_$name" 2 '^$' -- shape "$wf" --policy "$corpus/$f"
      if unchanged "$corpus/$f"; then not_ok "shape corpus: $f is unchanged from its base"; fi
      continue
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
# A materializer diagnostic is its message only, the exit status apart.
mkdir -p "$t/badspec/shape/mutations"
cp "$shape/materialize.sh" "$shape/canonical.yml" "$t/badspec/shape/"
cp "$example" "$t/badspec/policy.example.json"
printf '# a comment\nBad-Name\tyml\t.\tworkflow: x\n' >"$t/badspec/shape/mutations/spec.tsv"
mrc=0
"$BASH" "$t/badspec/shape/materialize.sh" "$t/badspec/out" >/dev/null 2>"$t/badspec/err" || mrc=$?
if [ "$mrc" = 1 ] && [ "$(cat "$t/badspec/err")" = 'materialize.sh: spec line 2: bad name Bad-Name' ]; then
  ok "shape corpus: a materializer diagnostic is its message only"
else
  not_ok "shape corpus: materializer diagnostic (exit $mrc)" "$t/badspec/err"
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

# A tip SHA with a trailing newline is malformed: it is validated inside jq, never after a
# $(...) that strips the newline (verify 1).
mnew mode_branch_tip_newline_holds plain
mjq mode_branch_tip_newline_holds branch.json '.commit.sha += "\n"'
mdrop mode_branch_tip_newline_holds root github workflows ci nightly rules
mrun mode_branch_tip_newline_holds 3 '^hold: indeterminate branch-malformed$'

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
  "mq_tmp=\$PWD; for f in '$t'/sig/*; do s=0; mode_text_signal \"\$f\" || s=\$?; printf '%s=%s ' \"\${f##*/}\" \"\$s\"; done; echo"
run_scenario -s -p "$t/path-mode-no-yq" mode_text_signal_without_yq 0 '^b_double_escape=2 c_trigger=0 i_plain=1 $' -- \
  "mq_tmp=\$PWD; for f in '$t'/sig/b_double_escape '$t'/sig/c_trigger '$t'/sig/i_plain; do s=0; mode_text_signal \"\$f\" || s=\$?; printf '%s=%s ' \"\${f##*/}\" \"\$s\"; done; echo"

# Temporary files of mode_text_signal and gql_nodes live in the command's private
# directory ($mq_tmp), so an interrupted run leaves nothing behind in TMPDIR. With rm
# disabled (an interruption before clean-up), TMPDIR keeps only gh_call's two files.
d="$t/mode/tmp_files_in_private_dir"
mkdir -p "$d"
printf '{"data": {"c": {"nodes": [], "pageInfo": {"hasNextPage": false, "endCursor": null}}}}\n' >"$d/conn.json"
printf 'api graphql -f query=q conn.json\n' >"$d/calls"
run_scenario -s -d "$d" tmp_files_in_private_dir 0 '^tmpdir=2 private=3$' -- \
  'shopt -s nullglob; mkdir a b; export TMPDIR=$PWD/a; mq_tmp=$PWD/b; printf "%s\n" "x: \"a\\\\tb\"" >x.yml; rm() { :; }
   mode_text_signal x.yml || true; gql_nodes out .data.c -f query=q
   set -- a/*; na=$#; set -- b/*; printf "tmpdir=%s private=%s\n" "$na" "$#"'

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
# No snapshot blob overwrites another (C-023): a selected workflow whose destination in
# the local snapshot already exists (two names the file system treats as one: case, or
# composed and decomposed spellings) makes the revision unreadable; where the file system
# keeps them apart, both are written. Files the snapshot never writes never block.
# fs_aliases <name-a> <name-b>: this file system (the sandbox's temporary volume, where mq
# writes its snapshot) resolves the two names to one file.
fs_aliases() {
  rm -rf "$t/alias-probe"
  mkdir -p "$t/alias-probe"
  : >"$t/alias-probe/$1"
  [ -e "$t/alias-probe/$2" ]
}
alias_pair() { # <name> <first workflow name> <second workflow name>: both nightly's blob
  local n=$1 g r
  mjq "$n" tree-workflows.json "del(.tree[] | select(.path == \"nightly.yml\")) | .tree += [
    {path: \"$2\", mode: \"100644\", type: \"blob\", sha: \"6666666666666666666666666666666666666666\"},
    {path: \"$3\", mode: \"100644\", type: \"blob\", sha: \"6666666666666666666666666666666666666666\"}]"
  IFS=$'\t' read -r g r <<<"$(mkey nightly)"
  madd "$n" nightly2 "$g" "$r"
  if fs_aliases "$2" "$3"; then
    mdrop "$n" nightly2 rules
    mrun "$n" 3 '^hold: indeterminate entry-\.github/workflows/.*-aliased$'
  else
    mrun "$n" 0 '^direct$'
  fi
}
mnew mode_workflow_alias_pair/case plain
alias_pair mode_workflow_alias_pair/case Nightly.yml NIGHTLY.yml
mnew mode_workflow_alias_pair/normalization plain
alias_pair mode_workflow_alias_pair/normalization "$(printf '\303\211tat.yml')" "$(printf 'E\314\201tat.yml')"
mnew mode_workflow_case_distinct_non_workflow_ok plain
mjq mode_workflow_case_distinct_non_workflow_ok tree-workflows.json \
  '.tree += [{"path": "readme.md", "mode": "100644", "type": "blob", "sha": "b1b1b1b1b1b1b1b1b1b1b1b1b1b1b1b1b1b1b1b1"}]'
mrun mode_workflow_case_distinct_non_workflow_ok 0 '^direct$'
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
# The value is classified inside jq, never through a bash $(...) that strips trailing
# newlines (C-020): "on" plus a newline is another value; a missing or non-string value,
# or two entries matching the name, is unreadable.
mnew mode_value_on_newline_not_on queue
mjq mode_value_on_newline_not_on variables.json '.variables[0].value = "on\n"'
mrun mode_value_on_newline_not_on 3 '^hold: value variable-not-on$'
for c in absent:'del(.variables[0].value)' number:'.variables[0].value = 1' null:'.variables[0].value = null' \
  twice:'.variables += [.variables[0] | .name = "merge_queue"] | .total_count = 2'; do
  n=mode_value_unreadable_indeterminate/${c%%:*}
  mnew "$n" queue
  mjq "$n" variables.json "${c#*:}"
  mrun "$n" 3 '^hold: indeterminate variable-value-malformed$'
done
# An entry the name filter cannot read (no string name, or not an object) makes the list
# unreadable: dropping it could turn a present variable into an absent one. Repository
# list in the direct state (else direct variant), organization list in the queue state
# (else queue).
for shape in no-name null-name not-object; do
  case $shape in
    no-name) entry='{"value": "on"}' ;;
    null-name) entry='{"name": null, "value": "on"}' ;;
    not-object) entry='"MERGE_QUEUE"' ;;
  esac
  n="mode_variable_entry_malformed_indeterminate/repo-$shape"
  mnew "$n" direct
  mjq "$n" variables.json ".total_count = 1 | .variables = [$entry]"
  mrun "$n" 3 '^hold: indeterminate variables-malformed$'
  n="mode_variable_entry_malformed_indeterminate/org-$shape"
  mnew "$n" queue
  mjq "$n" org-variables.json ".total_count = 1 | .variables = [$entry]"
  mrun "$n" 3 '^hold: indeterminate org-variables-malformed$'
done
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

# Every value-taking option of the six commands follows one rule: an empty value (`--opt ''`
# or `--opt=`) is no value, and an option given twice is refused, whatever the values;
# both are usage errors (2) before any read.
for spec in shape:--policy shape:--others mode:--repo mode:--base \
  evidence:--attempt evidence:--expect-sha evidence:--expect-event evidence:--pr evidence:--base-ref evidence:--repo \
  evidence:--policy enqueue:--op enqueue:--head enqueue:--assessed-base enqueue:--result enqueue:--repo \
  enqueue:--retry-of enqueue:--infra-retry wait:--result status:--repo status:--attempt; do
  c=${spec%%:*} o=${spec#*:}
  n="option_rules/$c$o"
  run_scenario -e "^mq: $c: $o needs a value\$" "$n-empty-then-value" 2 '^$' -- "$c" "$o" '' "$o" v
  run_scenario -e "^mq: $c: $o needs a value\$" "$n-eq-empty" 2 '^$' -- "$c" "$o="
  run_scenario -e "^mq: $c: $o given twice\$" "$n-twice" 2 '^$' -- "$c" "$o" v "$o=v"
  for k in empty-then-value eq-empty twice; do assert_calls "$n-$k" '^gh ' 0; done
done

# --- mq evidence ---------------------------------------------------------------------
# Scenarios are generated at test time in $t/mode/<name>/ (the mode helpers above: mdir,
# madd, medit, mresp, mdrop, mjq, mtext) from the base payloads in testdata/mq/evidence/
# and the mode trees, with a small edit or two per scenario. The base payloads keep the
# field names and shapes of the Phase 0 traces (docs/superpowers/specs/merge-queue-probe/):
# run.json is an attempt-scoped run record (runs.tsv run 48709354133, PR 20's group run;
# `pull_requests` empty as the probe read it), job.json one job of the attempt's jobs list
# with the step names of the canonical lane, timeline.json a GraphQL timelineItems page
# (pr-timelines.json's __typename/createdAt/currentRefName shape; the PullRequestCommit
# items are synthetic, the probe's export filtered them out), pull.json, commit.json and
# compare.json are REST shapes. Every SHA, ID and the PR number are synthetic. The world:
# repository o/r, base main at 1111… (tree 2222…, the mode trees), the executed revision
# cccc… (tree dddd…, .github eeee…, workflows ffff…, ci.yml a5…, nightly.yml a6…, active
# policy a7…, pending policy a8…), run 48709354133. A merge_group run's group commit is
# cccc… with the single parent 1111… and ref gh-readonly-queue/main/pr-7-1111…; a
# pull_request run is PR 7's head feature@cccc…, ready at 04:36:05, run created 04:36:08.
eb="$data/evidence"
E_BASE=1111111111111111111111111111111111111111
E_HEAD=cccccccccccccccccccccccccccccccccccccccc
E_MERGE=9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a9a
E_RUN=48709354133
E_GROUP_ARGS="$E_RUN --attempt 1 --expect-sha $E_HEAD --expect-event merge_group --repo o/r"
E_PR_ARGS="$E_RUN --attempt 1 --expect-sha $E_HEAD --expect-event pull_request --pr 7 --base-ref main --repo o/r"
ekey() { # <key>: the standard glob TAB response of one read
  local blob="$raw repos/o/r/git/blobs" tree='api repos/o/r/git/trees'
  case $1 in
    run) printf 'api repos/o/r/actions/runs/%s/attempts/1\trun.json' "$E_RUN" ;;
    jobs) printf 'api repos/o/r/actions/runs/%s/attempts/1/jobs?per_page=100&page=1\tjobs.json' "$E_RUN" ;;
    hcommit) printf 'api repos/o/r/commits/%s\tcommit-head.json' "$E_HEAD" ;;
    hroot) printf '%s/dddddddddddddddddddddddddddddddddddddddd\ttree-root-head.json' "$tree" ;;
    hgithub) printf '%s/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee\ttree-github-head.json' "$tree" ;;
    hworkflows) printf '%s/ffffffffffffffffffffffffffffffffffffffff\ttree-workflows-head.json' "$tree" ;;
    hci) printf '%s/a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5\tci.yml' "$blob" ;;
    hnightly) printf '%s/a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6\tnightly.yml' "$blob" ;;
    hactive) printf '%s/a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7\tpolicy-head.json' "$blob" ;;
    hpending) printf '%s/a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8\tpending-head.json' "$blob" ;;
    bcommit) printf 'api repos/o/r/commits/%s\tcommit-base.json' "$E_BASE" ;;
    mcommit) printf 'api repos/o/r/commits/%s\tcommit-merge.json' "$E_MERGE" ;;
    broot) printf '%s/2222222222222222222222222222222222222222\ttree-root.json' "$tree" ;;
    bgithub) printf '%s/3333333333333333333333333333333333333333\ttree-github.json' "$tree" ;;
    bactive) printf '%s/7777777777777777777777777777777777777777\tpolicy.json' "$blob" ;;
    bpending) printf '%s/8888888888888888888888888888888888888888\tpending.json' "$blob" ;;
    pull) printf 'api repos/o/r/pulls/7\tpull.json' ;;
    openprs) printf 'api repos/o/r/pulls?state=open&head=o%%3Afeature&per_page=100&page=1\topen-prs.json' ;;
    timeline) printf 'api graphql *timelineItems*-F number=7\ttimeline.json' ;;
    runs) printf 'api repos/o/r/actions/runs?event=pull_request&head_sha=%s&per_page=100&page=1\truns.json' "$E_HEAD" ;;
    branch) printf 'api repos/o/r/branches/main\tbranch.json' ;;
    compare) printf 'api repos/o/r/compare/%s...%s\tcompare.json' "$E_BASE" "$E_HEAD" ;;
    *) harness_bug "ekey: unknown key $1" ;;
  esac
}
ekeys() { # <name> <key...>
  local d n=$1 k
  d=$(mdir "$n")
  shift
  for k in "$@"; do printf '%s\t%s\n' "$k" "$(ekey "$k")" >>"$d/keys"; done
}
# ejobs <name> <event> [<jobs jq edit>]: jobs.json, one job per required check from
# job.json; ci-required alone has the Workflow contract and Queue policy steps, which a
# pull_request run skips.
ejobs() {
  local d
  d=$(mdir "$1")
  jq --argjson checks "$(jq -c .required_checks "$example")" --arg event "$2" '
    . as $t
    | {total_count: ($checks | length), jobs: [$checks | to_entries[] | . as $e | $t
       | .id += $e.key | .name = $e.value
       | .steps = [.steps[] | select($e.value == "ci-required" or (.name != "Workflow contract" and .name != "Queue policy"))
           | if $event == "pull_request" and (.name == "Workflow contract" or .name == "Queue policy")
             then .conclusion = "skipped" else . end]
       | .steps |= [to_entries[] | .value.number = .key + 1 | .value]]}' "$eb/job.json" >"$d/jobs.json"
  if [ -n "${3:-}" ]; then mjq "$1" jobs.json "$3"; fi
}
# A jq edit of one job by name: ejob <check> <edit>.
ejob() { printf '.jobs |= map(if .name == "%s" then %s else . end)' "$1" "$2"; }
# enew <name> <state>: a fresh scenario.
#   group     merge_group run; active policy at the group base and the group commit
#   direct    pull_request run of open PR 7 to main; active policy at base and head
#   dormant   as direct, with the pending policy at base and head
enew() {
  local n=$1 d sub f
  d=$(mdir "$n")
  [ ! -e "$d" ] || harness_bug "enew: duplicate scenario $n"
  mkdir -p "$d"
  cp "$eb"/* "$d/"
  cp "$mb"/tree-*.json "$mb/branch.json" "$mb/nightly.yml" "$d/"
  cp "$canonical" "$d/ci.yml"
  cp "$example" "$d/policy.json"
  cp "$example" "$d/policy-head.json"
  : >"$d/keys"
  # The executed revision's trees: the mode trees under the head's SHAs.
  sub='walk(if type == "string" then
      sub("^2{40}$"; "dddddddddddddddddddddddddddddddddddddddd") | sub("^3{40}$"; "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee")
      | sub("^4{40}$"; "ffffffffffffffffffffffffffffffffffffffff") | sub("^5{40}$"; "a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5")
      | sub("^6{40}$"; "a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6") | sub("^7{40}$"; "a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7")
      | sub("^8{40}$"; "a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8") else . end)'
  for f in root github workflows; do jq "$sub" "$mb/tree-$f.json" >"$d/tree-$f-head.json"; done
  jq --arg b "$E_BASE" '.sha = $b | .commit.tree.sha = "2222222222222222222222222222222222222222"
    | .parents = [{sha: "0000000000000000000000000000000000000001"}]' "$eb/commit.json" >"$d/commit-base.json"
  cp "$eb/commit.json" "$d/commit-head.json"
  ekeys "$n" run hcommit hroot hgithub hworkflows hci hnightly broot bgithub
  case $2 in
    group)
      ejobs "$n" merge_group
      ekeys "$n" hactive bcommit bactive jobs
      printf '%s\n' "$E_GROUP_ARGS" >"$d/args"
      ;;
    direct | dormant)
      ejobs "$n" pull_request
      mjq "$n" run.json '.event = "pull_request" | .head_branch = "feature" | .display_title = "Add the feature"
        | .created_at = "2026-12-11T04:36:08Z" | .run_started_at = .created_at | .updated_at = "2026-12-11T04:42:10Z"
        | .actor.login = "the-sarge" | .triggering_actor.login = "the-sarge"'
      jq '{total_count: 1, workflow_runs: [.]}' "$d/run.json" >"$d/runs.json"
      jq '[.]' "$d/pull.json" >"$d/open-prs.json"
      ekeys "$n" pull openprs timeline runs branch compare jobs
      if [ "$2" = direct ]; then
        ekeys "$n" hactive bactive
      else
        epolicies "$n" pending pending
        ekeys "$n" hpending bpending
      fi
      printf '%s\n' "$E_PR_ARGS" >"$d/args"
      ;;
    *) harness_bug "enew: unknown state $2" ;;
  esac
}
# epolicies <name> <base> <head>: the policy files each revision's .github tree lists
# (active, pending, both or none), without touching the keys.
epolicies() {
  local n=$1 which side file active pending
  for side in base head; do
    if [ "$side" = base ]; then
      which=$2 file=tree-github.json active=7777777777777777777777777777777777777777 pending=8888888888888888888888888888888888888888
    else
      which=$3 file=tree-github-head.json active=a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7a7 pending=a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8a8
    fi
    mjq "$n" "$file" 'del(.tree[] | select(.path | startswith("merge-queue")))'
    case $which in
      active | both) mjq "$n" "$file" ".tree += [{path: \"merge-queue.json\", mode: \"100644\", type: \"blob\", sha: \"$active\"}]" ;;
    esac
    case $which in
      pending | both) mjq "$n" "$file" ".tree += [{path: \"merge-queue.pending.json\", mode: \"100644\", type: \"blob\", sha: \"$pending\"}]" ;;
    esac
  done
  cp "$example" "$(mdir "$n")/pending.json"
  cp "$example" "$(mdir "$n")/pending-head.json"
}
erun() { # [-e stderr-regex] <name> <exit> <stdout-regex> [extra mq evidence args...]
  local opts=()
  while :; do
    case ${1:-} in
      -e) opts+=("$1" "$2"); shift 2 ;;
      *) break ;;
    esac
  done
  local n=$1 rc=$2 re=$3 d
  shift 3
  d=$(mdir "$n")
  cut -f2,3 "$d/keys" | tr '\t' ' ' >"$d/calls"
  # shellcheck disable=SC2046 # the stored default arguments are words
  run_scenario ${opts[@]+"${opts[@]}"} -d "$d" "$n" "$rc" "$re" -- evidence $(cat "$d/args") "$@"
}
ok_group="^verified $E_RUN attempt 1 merge_group $E_HEAD\$"
assert_out_lines() { # <name> <count>: the scenario's last stdout has exactly <count> lines
  local n
  n=$(wc -l <"$t/s/$1/out" | tr -d ' ')
  if [ "$n" = "$2" ]; then
    ok "$1: $2 stdout lines"
  else
    not_ok "$1: $n stdout lines, want $2" "$t/s/$1/out"
  fi
}
ok_pr="^verified $E_RUN attempt 1 pull_request $E_HEAD\$"

# The verified paths.
enew evidence_group_ok group
erun evidence_group_ok 0 "$ok_group"
assert_calls evidence_group_ok 'actions/runs/[0-9]+($|\?)|branches/' 0
enew evidence_direct_ok direct
erun evidence_direct_ok 0 "$ok_pr"
# The runs API's pull_requests field is never the binding (it reads empty).
enew evidence_dormant_change_no_override_ok dormant
erun evidence_dormant_change_no_override_ok 0 "$ok_pr"
# The activation PR renames the pending file: pending at the base, active at the head.
enew evidence_activation_rename_ok dormant
epolicies evidence_activation_rename_ok pending active
mdrop evidence_activation_rename_ok hpending
ekeys evidence_activation_rename_ok hactive
erun evidence_activation_rename_ok 0 "$ok_pr"
# PR 5's installation proof: a base with neither policy file, --policy, pending at the head.
enew evidence_dormant_policy_override_ok dormant
epolicies evidence_dormant_policy_override_ok none pending
mdrop evidence_dormant_policy_override_ok bpending
erun evidence_dormant_policy_override_ok 0 "$ok_pr" --policy "$example"
# A merged PR's base is its merge commit's single parent, not the live tip.
enew evidence_merged_pr_base_from_merge_commit_ok direct
mjq evidence_merged_pr_base_from_merge_commit_ok pull.json '.state = "closed" | .merged = true'
mjq evidence_merged_pr_base_from_merge_commit_ok open-prs.json '[]'
jq --arg m "$E_MERGE" --arg b "$E_BASE" '.sha = $m | .parents = [{sha: $b}]' "$eb/commit.json" >"$(mdir evidence_merged_pr_base_from_merge_commit_ok)/commit-merge.json"
mdrop evidence_merged_pr_base_from_merge_commit_ok branch
ekeys evidence_merged_pr_base_from_merge_commit_ok mcommit bcommit
erun evidence_merged_pr_base_from_merge_commit_ok 0 "$ok_pr"

# Policy sources.
enew evidence_group_pending_only_base_15 group
epolicies evidence_group_pending_only_base_15 pending active
mdrop evidence_group_pending_only_base_15 bactive
erun evidence_group_pending_only_base_15 15 "^mismatch: policy at base $E_BASE: \\.github/merge-queue\\.pending\\.json only, want \\.github/merge-queue\\.json\$"
enew evidence_group_pending_head_15 group
epolicies evidence_group_pending_head_15 active pending
mdrop evidence_group_pending_head_15 hactive
erun evidence_group_pending_head_15 15 "^mismatch: policy at head $E_HEAD: \\.github/merge-queue\\.pending\\.json only, want \\.github/merge-queue\\.json\$"
enew evidence_policy_override_refused_when_base_has_policy dormant
mdrop evidence_policy_override_refused_when_base_has_policy bpending
erun evidence_policy_override_refused_when_base_has_policy 15 '^mismatch: policy-override-refused: the base has \.github/merge-queue\.pending\.json$' --policy "$example"
# --policy never stands in for a group base's policy.
enew evidence_group_policy_override_refused_15 group
mdrop evidence_group_policy_override_refused_15 bactive
erun evidence_group_policy_override_refused_15 15 '^mismatch: policy-override-refused: the base has \.github/merge-queue\.json$' --policy "$example"
enew evidence_group_policy_override_no_base_policy_15 group
epolicies evidence_group_policy_override_no_base_policy_15 none active
mdrop evidence_group_policy_override_no_base_policy_15 bactive
erun evidence_group_policy_override_no_base_policy_15 15 "^mismatch: policy at base $E_BASE: no policy file, want \\.github/merge-queue\\.json\$" --policy "$example"
enew evidence_policy_override_unprovable_20 dormant
epolicies evidence_policy_override_unprovable_20 none pending
mjq evidence_policy_override_unprovable_20 tree-github.json '.truncated = true'
mdrop evidence_policy_override_unprovable_20 bpending hpending jobs
erun evidence_policy_override_unprovable_20 20 '^unreadable: base: tree-\.github-truncated$' --policy "$example"
enew evidence_direct_both_policy_files_base_15 direct
epolicies evidence_direct_both_policy_files_base_15 both active
mdrop evidence_direct_both_policy_files_base_15 bactive
erun evidence_direct_both_policy_files_base_15 15 "^mismatch: policy at base $E_BASE: both policy files\$"
# Without the base's required checks no job is judged unexpected.
assert_out_lines evidence_direct_both_policy_files_base_15 1
# A reviewed shape change verifies against its own candidate policy: ci-desktop-web's
# timeout is 90 in the head's policy and workflow (the base policy says 60).
shape90='.jobs["ci-desktop-web"]["timeout-minutes"] = 90'
enew evidence_shape_change_uses_candidate_policy direct
yq -i "$shape90" "$(mdir evidence_shape_change_uses_candidate_policy)/ci.yml"
mjq evidence_shape_change_uses_candidate_policy policy-head.json '.lanes["ci-desktop-web"].timeout_minutes = 90'
erun evidence_shape_change_uses_candidate_policy 0 "$ok_pr"
enew evidence_shape_change_uses_candidate_policy/stale_candidate direct
yq -i "$shape90" "$(mdir evidence_shape_change_uses_candidate_policy/stale_candidate)/ci.yml"
erun evidence_shape_change_uses_candidate_policy/stale_candidate 15 '^mismatch: shape: job ci-desktop-web: timeout-minutes: got 90, want 60$'
# The policy is read at the pinned SHAs: a later edit at main's tip (offered, never read)
# changes nothing.
enew evidence_historical_policy_unchanged_by_later_edit group
d=$(mdir evidence_historical_policy_unchanged_by_later_edit)
jq '.commit.sha = "2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b"' "$mb/branch.json" >"$d/branch-later.json"
jq '.lanes["ci-required"].timeout_minutes = 30' "$example" >"$d/policy-later.json"
madd evidence_historical_policy_unchanged_by_later_edit later 'api repos/o/r/branches/main' branch-later.json+optional
madd evidence_historical_policy_unchanged_by_later_edit later2 'api repos/o/r/contents/*' policy-later.json+optional
erun evidence_historical_policy_unchanged_by_later_edit 0 "$ok_group"
assert_calls evidence_historical_policy_unchanged_by_later_edit 'branches/|contents/' 0
# A merged PR's base is its merge commit's parent: a later edit at main's tip (offered,
# never read) changes nothing either.
n=evidence_historical_policy_unchanged_by_later_edit/merged_pr
enew "$n" direct
d=$(mdir "$n")
mjq "$n" pull.json '.state = "closed" | .merged = true'
mjq "$n" open-prs.json '[]'
jq --arg m "$E_MERGE" --arg b "$E_BASE" '.sha = $m | .parents = [{sha: $b}]' "$eb/commit.json" >"$d/commit-merge.json"
jq '.commit.sha = "2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b"' "$mb/branch.json" >"$d/branch-later.json"
jq '.lanes["ci-required"].timeout_minutes = 30' "$example" >"$d/policy-later.json"
mresp "$n" branch branch-later.json+optional
ekeys "$n" mcommit bcommit
madd "$n" later2 'api repos/o/r/contents/*' policy-later.json+optional
erun "$n" 0 "$ok_pr"
assert_calls "$n" 'branches/|contents/' 0

# The pull_request binding (R3, R4).
enew evidence_other_pr_same_head_15 direct
mjq evidence_other_pr_same_head_15 run.json '.head_branch = "feature-b"'
mdrop evidence_other_pr_same_head_15 openprs timeline runs branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_other_pr_same_head_15 15 "^mismatch: run head_branch feature-b is not pr 7's head ref feature\$"
enew evidence_two_open_prs_same_head_ref_20 direct
mjq evidence_two_open_prs_same_head_ref_20 open-prs.json '. + [.[0] | .number = 8 | .base.ref = "release"]'
mdrop evidence_two_open_prs_same_head_ref_20 timeline runs branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_two_open_prs_same_head_ref_20 20 '^escalate: open pr 8 has the same head ref and SHA$'
enew evidence_pr_targets_other_base_15 direct
mjq evidence_pr_targets_other_base_15 pull.json '.base.ref = "alt"'
mdrop evidence_pr_targets_other_base_15 openprs timeline runs branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_pr_targets_other_base_15 15 '^mismatch: pr 7 targets alt, want main$'
# PR 28's timeline (Q14, Q18): the run is from the ready cycle while PR 7 targeted alt;
# the PR went back to main and was readied again.
pr28='[{"__typename": "PullRequestCommit", "commit": {"oid": "'"$E_HEAD"'"}},
  {"__typename": "ReadyForReviewEvent", "createdAt": "2026-12-11T04:36:05Z"},
  {"__typename": "ConvertToDraftEvent", "createdAt": "2026-12-11T04:37:41Z"},
  {"__typename": "BaseRefChangedEvent", "createdAt": "2026-12-11T04:37:42Z", "currentRefName": "alt"},
  {"__typename": "ReadyForReviewEvent", "createdAt": "2026-12-11T04:37:53Z"},
  {"__typename": "ConvertToDraftEvent", "createdAt": "2026-12-11T04:38:41Z"},
  {"__typename": "BaseRefChangedEvent", "createdAt": "2026-12-11T04:38:42Z", "currentRefName": "main"},
  {"__typename": "ReadyForReviewEvent", "createdAt": "2026-12-11T04:38:53Z"}]'
cycle_late='runs branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs'
enew evidence_former_target_15 direct
mjq evidence_former_target_15 timeline.json ".data.repository.pullRequest.timelineItems.nodes = $pr28"
mjq evidence_former_target_15 run.json '.created_at = "2026-12-11T04:37:56Z"'
# shellcheck disable=SC2086 # a key list
mdrop evidence_former_target_15 $cycle_late
erun evidence_former_target_15 15 '^mismatch: run created 2026-12-11T04:37:56Z, before the ready-for-review at 2026-12-11T04:38:53Z that starts the current ready cycle$'
enew evidence_prior_ready_cycle_15 direct
mjq evidence_prior_ready_cycle_15 timeline.json '.data.repository.pullRequest.timelineItems.nodes += [
  {"__typename": "ConvertToDraftEvent", "createdAt": "2026-12-11T04:37:41Z"},
  {"__typename": "ReadyForReviewEvent", "createdAt": "2026-12-11T04:37:53Z"}]'
# shellcheck disable=SC2086 # a key list
mdrop evidence_prior_ready_cycle_15 $cycle_late
erun evidence_prior_ready_cycle_15 15 '^mismatch: run created 2026-12-11T04:36:08Z, before the ready-for-review at 2026-12-11T04:37:53Z'
# A push while ready (PR 28's 86d1603d): the head became current after the ready event.
enew evidence_push_while_ready_no_ready_event_15 direct
mjq evidence_push_while_ready_no_ready_event_15 timeline.json '.data.repository.pullRequest.timelineItems.nodes |= [.[1], .[0]]'
# shellcheck disable=SC2086 # a key list
mdrop evidence_push_while_ready_no_ready_event_15 $cycle_late
erun evidence_push_while_ready_no_ready_event_15 15 '^mismatch: no ready-for-review event follows the latest draft conversion, retarget and the head becoming current$'
# The timeline is read to its last page.
enew evidence_timeline_later_page direct
d=$(mdir evidence_timeline_later_page)
jq '.data.repository.pullRequest.timelineItems |= (.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjE="} | .nodes |= .[0:1])' \
  "$eb/timeline.json" >"$d/timeline.json"
jq '.data.repository.pullRequest.timelineItems.nodes |= .[1:]' "$eb/timeline.json" >"$d/timeline-p2.json"
madd evidence_timeline_later_page timeline2 'api graphql *timelineItems*-F number=7 -f after=Y3Vyc29yOjE=' timeline-p2.json
erun evidence_timeline_later_page 0 "$ok_pr"
enew evidence_timeline_errors_20 direct
printf '{"data": null, "errors": [{"type": "RATE_LIMITED", "message": "API rate limit exceeded"}]}\n' >"$(mdir evidence_timeline_errors_20)/timeline.json"
# shellcheck disable=SC2086 # a key list
mdrop evidence_timeline_errors_20 $cycle_late
erun evidence_timeline_errors_20 20 '^unreadable: timeline-malformed$'
# A head change whose new head is unreadable is never skipped (C-004): ready on cccc,
# force-pushed away to dddd, then back with an absent, null or malformed afterCommit. The
# return would make cccc current after the ready event; the timeline is unreadable.
FP_AWAY='{__typename: "HeadRefForcePushedEvent", createdAt: "2026-12-11T04:37:00Z", afterCommit: {oid: "dddddddddddddddddddddddddddddddddddddddd"}}'
FP_BACK='{__typename: "HeadRefForcePushedEvent", createdAt: "2026-12-11T04:38:00Z"}'
# A newline after the 40 hex digits is malformed too: every jq regex anchors with \A…\z,
# since Oniguruma's $ also matches before a final newline (verify 1).
fp_cases='absent:{} null:{afterCommit:null} short:{afterCommit:{oid:"cccc"}} upper:{afterCommit:{oid:"CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC"}} newline:{afterCommit:{oid:"cccccccccccccccccccccccccccccccccccccccc\n"}} commit-null:{commit:null}'
for c in $fp_cases; do
  k=${c%%:*}
  n=evidence_force_push_back_unreadable_oid_20/$k
  enew "$n" direct
  if [ "$k" = commit-null ]; then
    mjq "$n" timeline.json '.data.repository.pullRequest.timelineItems.nodes += [{__typename: "PullRequestCommit", commit: null}]'
  else
    mjq "$n" timeline.json ".data.repository.pullRequest.timelineItems.nodes += [$FP_AWAY, $FP_BACK + ${c#*:}]"
  fi
  # shellcheck disable=SC2086 # a key list
  mdrop "$n" $cycle_late
  erun "$n" 20 '^unreadable: timeline-malformed$'
done
enew evidence_two_candidate_runs_20 direct
mjq evidence_two_candidate_runs_20 runs.json '.total_count = 2 | .workflow_runs += [.workflow_runs[0] | .id = 48714803012 | .created_at = "2026-12-11T04:38:56Z"]'
mdrop evidence_two_candidate_runs_20 branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_two_candidate_runs_20 20 '^escalate: 2 candidate runs in the ready cycle: 48709354133 48714803012$'
# 3: an entry the filter cannot judge is unreadable, never dropped.
enew evidence_open_prs_entry_missing_field_20 direct
mjq evidence_open_prs_entry_missing_field_20 open-prs.json '. + [.[0] | .number = 8 | del(.head.sha)]'
mdrop evidence_open_prs_entry_missing_field_20 timeline runs branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_open_prs_entry_missing_field_20 20 '^unreadable: open-pulls-malformed$'
enew evidence_open_prs_entry_without_head_repo_20 direct
mjq evidence_open_prs_entry_without_head_repo_20 open-prs.json '. + [.[0] | .number = 8 | .head.repo = null]'
mdrop evidence_open_prs_entry_without_head_repo_20 timeline runs branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_open_prs_entry_without_head_repo_20 20 '^unreadable: open-pulls-malformed$'
for field in path event head_sha head_branch head_repository created_at; do
  enew "evidence_runs_entry_missing_field_20/$field" direct
  mjq "evidence_runs_entry_missing_field_20/$field" runs.json ".total_count = 2 | .workflow_runs += [.workflow_runs[0] | .id = 48714803012 | del(.$field)]"
  mdrop "evidence_runs_entry_missing_field_20/$field" branch compare hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
  erun "evidence_runs_entry_missing_field_20/$field" 20 '^unreadable: runs-malformed$'
done
enew evidence_direct_head_behind_base_15 direct
mjq evidence_direct_head_behind_base_15 compare.json '.status = "diverged" | .behind_by = 2'
mdrop evidence_direct_head_behind_base_15 hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_direct_head_behind_base_15 15 "^mismatch: head $E_HEAD is diverged from base $E_BASE, want ahead or identical\$"
enew evidence_compare_unreadable_20 direct
mresp evidence_compare_unreadable_20 compare 502
mdrop evidence_compare_unreadable_20 hcommit hroot hgithub hworkflows hci hnightly broot bgithub hactive bactive jobs
erun evidence_compare_unreadable_20 20 '^unreadable: compare-502$'

# The merge_group binding (decision 10): one parent, equal to the ref suffix.
enew evidence_group_two_parents_15 group
mjq evidence_group_two_parents_15 commit-head.json '.parents += [{sha: "2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b"}]'
mdrop evidence_group_two_parents_15 hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive jobs
erun evidence_group_two_parents_15 15 "^mismatch: group commit $E_HEAD has 2 parents, want 1\$"
enew evidence_group_parent_not_ref_base_15 group
mjq evidence_group_parent_not_ref_base_15 run.json '.head_branch = "gh-readonly-queue/main/pr-7-2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b"'
mdrop evidence_group_parent_not_ref_base_15 hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive jobs
erun evidence_group_parent_not_ref_base_15 15 "^mismatch: group commit parent $E_BASE is not the ref's base 2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b\$"
enew evidence_group_not_queue_ref_15 group
mjq evidence_group_not_queue_ref_15 run.json '.head_branch = "main"'
mdrop evidence_group_not_queue_ref_15 hcommit hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive jobs
erun evidence_group_not_queue_ref_15 15 '^mismatch: head_branch main is not a merge queue ref$'
enew evidence_group_base_unreadable_20 group
mresp evidence_group_base_unreadable_20 hcommit 500
mdrop evidence_group_base_unreadable_20 hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive jobs
erun evidence_group_base_unreadable_20 20 "^unreadable: commit-$E_HEAD-500\$"
enew evidence_group_ref_names_other_pr_15 group
mdrop evidence_group_ref_names_other_pr_15 hcommit hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive jobs
erun evidence_group_ref_names_other_pr_15 15 '^mismatch: queue ref names pr 7, want pr 8$' --pr 8

# Run identity.
id_late='hcommit hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive jobs'
identity() { # <name> <run.json edit> <stdout regex> [<mq evidence args>]
  enew "$1" group
  mjq "$1" run.json "$2"
  # shellcheck disable=SC2086 # a key list
  mdrop "$1" $id_late
  if [ -n "${4:-}" ]; then printf '%s\n' "$4" >"$(mdir "$1")/args"; fi
  erun "$1" 15 "$3"
}
identity evidence_wrong_workflow_15 '.path = ".github/workflows/dup.yml" | .name = "dup"' \
  '^mismatch: workflow \.github/workflows/dup\.yml, want \.github/workflows/ci\.yml$'
identity evidence_wrong_event_15 '.' '^mismatch: event merge_group, want pull_request$' "$E_PR_ARGS"
identity evidence_wrong_sha_15 '.head_sha = "e6296a11bc5dd4571b6eee8da38767a55da37c43"' \
  "^mismatch: head_sha e6296a11bc5dd4571b6eee8da38767a55da37c43, want $E_HEAD\$"
identity evidence_run_failed_15 '.conclusion = "failure"' '^mismatch: run conclusion failure, want success$'
enew evidence_run_forbidden_20 group
mresp evidence_run_forbidden_20 run 403
# shellcheck disable=SC2086 # a key list
mdrop evidence_run_forbidden_20 $id_late
erun evidence_run_forbidden_20 20 '^unreadable: run-403$'
enew evidence_run_in_progress_20 group
mjq evidence_run_in_progress_20 run.json '.status = "in_progress" | .conclusion = null'
# shellcheck disable=SC2086 # a key list
mdrop evidence_run_in_progress_20 $id_late
erun evidence_run_in_progress_20 20 '^pending: run status in_progress$'
enew evidence_run_record_other_attempt_20 group
mjq evidence_run_record_other_attempt_20 run.json '.run_attempt = 2'
# shellcheck disable=SC2086 # a key list
mdrop evidence_run_record_other_attempt_20 $id_late
erun evidence_run_record_other_attempt_20 20 '^unreadable: run-malformed$'

# Attempts: the caller names the credited attempt; nothing else is read.
attempt2() { # <name> <run edit> <jobs edit>: attempt 2's record and jobs, keyed run2/jobs2
  local d
  d=$(mdir "$1")
  jq ".run_attempt = 2 | .run_started_at = \"2026-12-11T04:10:00Z\" | $2" "$d/run.json" >"$d/run-2.json"
  jq ".jobs |= map(.run_attempt = 2) | $3" "$d/jobs.json" >"$d/jobs-2.json"
  madd "$1" run2 "api repos/o/r/actions/runs/$E_RUN/attempts/2" "run-2.json${4:-}"
  madd "$1" jobs2 "api repos/o/r/actions/runs/$E_RUN/attempts/2/jobs?per_page=100&page=1" "jobs-2.json${4:-}"
}
task_failed="$(ejob ci-native-windows '.conclusion = "failure" | (.steps[] | select(.name == "Task")).conclusion = "failure"')"
enew evidence_credited_attempt_1_kept_after_attempt_2_fails group
attempt2 evidence_credited_attempt_1_kept_after_attempt_2_fails '.conclusion = "failure"' "$task_failed" +optional
jq '.run_attempt = 2 | .conclusion = "failure"' "$(mdir evidence_credited_attempt_1_kept_after_attempt_2_fails)/run.json" \
  >"$(mdir evidence_credited_attempt_1_kept_after_attempt_2_fails)/run-latest.json"
madd evidence_credited_attempt_1_kept_after_attempt_2_fails latest "api repos/o/r/actions/runs/$E_RUN" run-latest.json+optional
erun evidence_credited_attempt_1_kept_after_attempt_2_fails 0 "$ok_group"
assert_calls evidence_credited_attempt_1_kept_after_attempt_2_fails "attempts/2|runs/$E_RUN\$" 0
# Attempt 1 cancelled (PR 26's A: Task cancelled), attempt 2 green: attempt 1 never verifies.
enew evidence_incomplete_original_then_green_rerun_not_0 group
attempt2 evidence_incomplete_original_then_green_rerun_not_0 '.' '.' +optional
mjq evidence_incomplete_original_then_green_rerun_not_0 run.json '.conclusion = "cancelled"'
mdrop evidence_incomplete_original_then_green_rerun_not_0 hcommit hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive jobs
erun evidence_incomplete_original_then_green_rerun_not_0 15 '^mismatch: run conclusion cancelled, want success$'
assert_calls evidence_incomplete_original_then_green_rerun_not_0 'attempts/2' 0
# Green attempt 1, failed re-run: attempt 1 verifies, attempt 2 does not.
enew evidence_green_original_then_failed_rerun_0_for_credited group
attempt2 evidence_green_original_then_failed_rerun_0_for_credited '.' "$task_failed"
# Attempt 2 reads the revisions again.
for k in hcommit hroot hgithub hworkflows hci hnightly bcommit broot bgithub hactive bactive; do
  ekeys evidence_green_original_then_failed_rerun_0_for_credited "$k"
done
mjq evidence_green_original_then_failed_rerun_0_for_credited run-2.json '.conclusion = "success"'
d=$(mdir evidence_green_original_then_failed_rerun_0_for_credited)
cut -f2,3 "$d/keys" | tr '\t' ' ' >"$d/calls"
scenario_start evidence_green_original_then_failed_rerun_0_for_credited "$d"
# shellcheck disable=SC2086 # the stored default arguments are words
scenario_run 0 "$ok_group" -- evidence $E_GROUP_ARGS
# shellcheck disable=SC2086 # the stored default arguments are words
scenario_run 15 '^mismatch: job ci-native-windows failure, want success$' -- evidence ${E_GROUP_ARGS/--attempt 1/--attempt 2}
scenario_end

# The jobs predicate.
jobs_case() { # <name> <state> <jobs edit> <stdout regex>
  enew "$1" "$2"
  mjq "$1" jobs.json "$3"
  erun "$1" 15 "$4"
}
jobs_case evidence_placeholder_only_15 direct \
  '.jobs |= map(.steps |= map(if .name == "Placeholder" then .conclusion = "success" elif .name == "Task" then .conclusion = "skipped" else . end))' \
  '^mismatch: job ci-desktop-web: step Placeholder success, want skipped$'
# Every lane, both steps: seven jobs, two lines each.
assert_out_lines evidence_placeholder_only_15 14
# PR 32's skipped lane: job conclusion skipped, no steps.
jobs_case evidence_skipped_job_15 group "$(ejob ci-desktop-web '.conclusion = "skipped" | .steps = []')" \
  '^mismatch: job ci-desktop-web skipped$'
jobs_case evidence_task_missing_15 group "$(ejob ci-native-windows '.steps |= map(select(.name != "Task"))')" \
  '^mismatch: job ci-native-windows: step Task missing$'
jobs_case evidence_duplicate_task_15 group "$(ejob ci-native-linux-arm64 '.steps += [.steps[] | select(.name == "Task")]')" \
  '^mismatch: job ci-native-linux-arm64: step Task appears 2 times$'
jobs_case evidence_workflow_contract_missing_15 group "$(ejob ci-required '.steps |= map(select(.name != "Workflow contract"))')" \
  '^mismatch: job ci-required: step Workflow contract missing$'
jobs_case evidence_queue_policy_skipped_15 group "$(ejob ci-required '(.steps[] | select(.name == "Queue policy")).conclusion = "skipped"')" \
  '^mismatch: job ci-required: step Queue policy skipped, want success$'
jobs_case evidence_job_missing_15 group '.jobs |= map(select(.name != "ci-desktop-macos"))' \
  '^mismatch: job ci-desktop-macos missing$'
jobs_case evidence_duplicate_job_15 group '.jobs += [.jobs[] | select(.name == "ci-desktop-macos")]' \
  '^mismatch: job ci-desktop-macos appears 2 times$'
# R28: a lane the executed revision's policy adds (a queue entry that adds a lane) verifies:
# required checks come from the base policy, and shape holds every job to the candidate's.
enew evidence_extra_job_allowed_by_executed_policy_ok group
d=$(mdir evidence_extra_job_allowed_by_executed_policy_ok)
yq -i '.jobs["ci-extra"] = .jobs["ci-native-linux-arm64"] | .jobs["ci-extra"].steps[5].run = "task ci-extra"' "$d/ci.yml"
mjq evidence_extra_job_allowed_by_executed_policy_ok policy-head.json '.required_checks += ["ci-extra"] | .lanes["ci-extra"] = .lanes["ci-native-linux-arm64"]'
mjq evidence_extra_job_allowed_by_executed_policy_ok jobs.json '.jobs += [.jobs[1] | .name = "ci-extra" | .id += 100] | .total_count += 1'
erun evidence_extra_job_allowed_by_executed_policy_ok 0 "$ok_group"
# The Q15 payload: a failing step with continue-on-error records success, step and job,
# so the recorded conclusions are all green; shape at the executed revision refuses it.
enew evidence_masked_failure_15 group
cp "$corpus/step_continue_on_error.yml" "$(mdir evidence_masked_failure_15)/ci.yml"
erun evidence_masked_failure_15 15 '^mismatch: shape: job ci-native-linux-arm64: step Task: continue-on-error not allowed$'
enew evidence_substituted_command_same_name_15 group
cp "$corpus/task_substituted.yml" "$(mdir evidence_substituted_command_same_name_15)/ci.yml"
erun evidence_substituted_command_same_name_15 15 '^mismatch: shape: job ci-desktop-windows: step Task: run: got "task ci-desktop-web"'
enew evidence_no_ci_yml_at_head_15 group
mjq evidence_no_ci_yml_at_head_15 tree-workflows-head.json 'del(.tree[] | select(.path == "ci.yml"))'
mdrop evidence_no_ci_yml_at_head_15 hci
erun evidence_no_ci_yml_at_head_15 15 "^mismatch: no \\.github/workflows/ci\\.yml at head $E_HEAD\$"
# A second workflow aliasing nightly.yml in the snapshot: unreadable (20) where the file
# system aliases the names, else both are written and the evidence verifies (C-023).
n=evidence_workflow_alias_20
enew "$n" group
mjq "$n" tree-workflows-head.json \
  '.tree += [{"path": "NIGHTLY.yml", "mode": "100644", "type": "blob", "sha": "a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6"}]'
IFS=$'\t' read -r g r <<<"$(ekey hnightly)"
madd "$n" hnightly2 "$g" "$r"
if fs_aliases nightly.yml NIGHTLY.yml; then
  mdrop "$n" hnightly2 broot bgithub hactive bactive jobs
  erun "$n" 20 '^unreadable: head: entry-\.github/workflows/NIGHTLY\.yml-aliased$'
else
  erun "$n" 0 "$ok_group"
fi
# A predicate that fails is a tooling failure (2), never an empty list of findings.
enew evidence_jobs_predicate_failure_2 group
d=$(mdir evidence_jobs_predicate_failure_2)
cut -f2,3 "$d/keys" | tr '\t' ' ' >"$d/calls"
run_scenario -s -d "$d" -e '^mq: evidence: internal error: the jobs predicate failed$' evidence_jobs_predicate_failure_2 2 '^$' -- \
  "jq() { case \"\$*\" in *'def steps'*) return 5 ;; esac; command jq \"\$@\"; }; main evidence $E_GROUP_ARGS"
enew evidence_jobs_read_fails_20 group
mresp evidence_jobs_read_fails_20 jobs 500
erun evidence_jobs_read_fails_20 20 '^unreadable: jobs-500$'
enew evidence_jobs_not_yet_published_20 group
mjq evidence_jobs_not_yet_published_20 jobs.json '.total_count = 0 | .jobs = []'
erun evidence_jobs_not_yet_published_20 20 '^pending: jobs not yet published$'
enew evidence_job_in_progress_20 group
mjq evidence_job_in_progress_20 jobs.json "$(ejob ci-desktop-web '.status = "in_progress" | .conclusion = null | .completed_at = null')"
erun evidence_job_in_progress_20 20 '^pending: job ci-desktop-web in_progress$'
# A completed job's step without a conclusion (null or absent) lags: pending (20), never a
# mismatch, and it outranks another lane's mismatch.
n=evidence_step_conclusion_null_pending_20
enew "$n/null" group
mjq "$n/null" jobs.json "$(ejob ci-desktop-web '.steps |= map(if .name == "Task" then .conclusion = null else . end)')"
erun "$n/null" 20 '^pending: job ci-desktop-web: step Task has no conclusion$'
enew "$n/absent" group
mjq "$n/absent" jobs.json "$(ejob ci-desktop-web '.steps |= map(if .name == "Placeholder" then del(.conclusion) else . end)')"
erun "$n/absent" 20 '^pending: job ci-desktop-web: step Placeholder has no conclusion$'
enew "$n/with-mismatch" group
mjq "$n/with-mismatch" jobs.json "$(ejob ci-desktop-web '.steps |= map(if .name == "Task" then .conclusion = null else . end)')"
mjq "$n/with-mismatch" jobs.json "$(ejob ci-native-windows '.conclusion = "failure"')"
erun "$n/with-mismatch" 20 '^pending: job ci-desktop-web: step Task has no conclusion$'
# The same lag one level up: a completed required job without a conclusion (null or
# absent) is pending (20), never a mismatch, and it outranks another lane's mismatch.
n=evidence_job_conclusion_null_pending_20
enew "$n/null" group
mjq "$n/null" jobs.json "$(ejob ci-desktop-web '.conclusion = null')"
erun "$n/null" 20 '^pending: job ci-desktop-web has no conclusion$'
enew "$n/absent" group
mjq "$n/absent" jobs.json "$(ejob ci-desktop-web 'del(.conclusion)')"
erun "$n/absent" 20 '^pending: job ci-desktop-web has no conclusion$'
enew "$n/with-mismatch" group
mjq "$n/with-mismatch" jobs.json "$(ejob ci-desktop-web '.conclusion = null')"
mjq "$n/with-mismatch" jobs.json "$(ejob ci-native-windows '.conclusion = "failure"')"
erun "$n/with-mismatch" 20 '^pending: job ci-desktop-web has no conclusion$'
enew evidence_jobs_later_page group
d=$(mdir evidence_jobs_later_page)
jq '.jobs |= .[0:4]' "$d/jobs.json" >"$d/jobs-p1.json"
jq '.jobs |= .[4:]' "$d/jobs.json" >"$d/jobs-p2.json"
mresp evidence_jobs_later_page jobs jobs-p1.json+next
madd evidence_jobs_later_page jobs2 "api repos/o/r/actions/runs/$E_RUN/attempts/1/jobs?per_page=100&page=2" jobs-p2.json
erun evidence_jobs_later_page 0 "$ok_group"
enew evidence_jobs_later_page_fails_20 group
d=$(mdir evidence_jobs_later_page_fails_20)
jq '.jobs |= .[0:4]' "$d/jobs.json" >"$d/jobs-p1.json"
mresp evidence_jobs_later_page_fails_20 jobs jobs-p1.json+next
madd evidence_jobs_later_page_fails_20 jobs2 "api repos/o/r/actions/runs/$E_RUN/attempts/1/jobs?per_page=100&page=2" 500
erun evidence_jobs_later_page_fails_20 20 '^unreadable: jobs-500$'

# Usage: exit 2 with no gh call.
e_usage() { # <name> <stderr regex> <args...>
  local n=$1 re=$2
  shift 2
  run_scenario -e "$re" "$n" 2 '^$' -- evidence "$@"
  assert_calls "$n" '^gh ' 0
}
e_usage evidence_usage_pr_args_required '^mq: evidence: pull_request needs --pr and --base-ref' \
  "$E_RUN" --attempt 1 --expect-sha "$E_HEAD" --expect-event pull_request --repo o/r --pr 7
e_usage evidence_usage_run_id_not_numeric '^mq: evidence: ' 48709354133x --attempt 1 --expect-sha "$E_HEAD" --expect-event merge_group --repo o/r
e_usage evidence_usage_attempt_not_numeric '^mq: evidence: ' "$E_RUN" --attempt latest --expect-sha "$E_HEAD" --expect-event merge_group --repo o/r
e_usage evidence_usage_attempt_missing '^mq: evidence: ' "$E_RUN" --expect-sha "$E_HEAD" --expect-event merge_group --repo o/r
e_usage evidence_usage_sha_not_hex '^mq: evidence: ' "$E_RUN" --attempt 1 --expect-sha CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC --expect-event merge_group --repo o/r
e_usage evidence_usage_unknown_event '^mq: evidence: ' "$E_RUN" --attempt 1 --expect-sha "$E_HEAD" --expect-event push --repo o/r
e_usage evidence_usage_unknown_option '^mq: evidence: unknown option --frob' "$E_RUN" --attempt 1 --expect-sha "$E_HEAD" --expect-event merge_group --repo o/r --frob
e_usage evidence_usage_policy_missing_file '^mq: evidence: ' "$E_RUN" --attempt 1 --expect-sha "$E_HEAD" --expect-event pull_request --pr 7 --base-ref main --repo o/r --policy "$t/nope.json"
e_usage evidence_usage_policy_invalid '^mq: evidence: ' "$E_RUN" --attempt 1 --expect-sha "$E_HEAD" --expect-event pull_request --pr 7 --base-ref main --repo o/r --policy "$t/policy-invalid.json"

# --- attempt handles ------------------------------------------------------------------
# The handle is mq1. plus unpadded base64url of compact JSON with keys in a fixed order.
# henc <json>: the platform's base64 (BSD or GNU), independent of mq's jq codec.
henc() { printf 'mq1.%s' "$(printf '%s' "$1" | base64 | tr -d '\n=' | tr '+/' '-_')"; }
Q_OP=3f2b8c1e-7d4a-4e6b-9c0d-1a2b3c4d5e6f
Q_OP2=9e8d7c6b-5a49-4382-a716-0f1e2d3c4b5a
Q_RUN=48700000007
Q_ENTRY=MQE_lQDOWO_DNs8AAAABV9X3J84ABiX2zgTLiok
Q_AT=2026-12-11T04:40:55Z
Q_TIP2=9999999999999999999999999999999999999999
Q_ARGV=(7 --op "$Q_OP" --head "$E_HEAD" --assessed-base "$E_BASE" --result result.json --repo o/r)
hjson() { # <entry> <enqueued_at> <op> [pr]: a canonical handle payload
  printf '{"v":1,"repo":"o/r","base":"main","pr":%s,"head":"%s","entry":"%s","enqueued_at":"%s","op":"%s"}' \
    "${4:-7}" "$E_HEAD" "$1" "$2" "$3"
}
Q_HANDLE=$(henc "$(hjson "$Q_ENTRY" "$Q_AT" "$Q_OP")")
ok_handle="^$Q_HANDLE\$"

run_scenario -s handle_matches_platform_base64 0 "$ok_handle" -- \
  "mq_handle_make h o/r main 7 $E_HEAD $Q_ENTRY $Q_AT $Q_OP; printf '%s\n' \"\$h\""
# Entry IDs are opaque: base64url characters, base64 specials, quotes, backslashes and
# non-ASCII text all survive a round trip, and the handle stays in the base64url alphabet.
run_scenario -s handle_roundtrip_opaque_ids 0 '^ok ok ok ok ok$' -- \
  'r=; for e in MQE_lQDOWO_DNs8AAAABV8QE_c4ABiW_zgTLCe0 "a+b/c=d==" "q\"uo\\te" "ünïcödé" "-_-"; do
     mq_handle_make h o/r main 7 cccccccccccccccccccccccccccccccccccccccc "$e" 2026-12-11T04:40:55Z '"$Q_OP"'
     if [[ $h =~ ^mq1\.[A-Za-z0-9_-]+$ ]] && mq_handle_parse "$h" && [ "$mqh_entry" = "$e" ] && [ "$mqh_pr" = 7 ] \
       && [ "$mqh_op" = '"$Q_OP"' ] && [ "$mqh_base" = main ]; then r="$r ok"; else r="$r bad:$e"; fi
   done; echo $r'

# Malformed handles and arguments: exit 2 before any path or remote call.
q_usage() { # <name> <stderr regex> <args...>
  local n=$1 re=$2
  shift 2
  run_scenario -e "$re" "$n" 2 '^$' -- enqueue "$@"
  assert_calls "$n" '^gh ' 0
  if [ -e "$t/s/$n/home/.local/state/mq" ]; then not_ok "$n: wrote state"; else ok "$n: no state written"; fi
}
q_bad_handle() { # <case> <handle>
  q_usage "handle_malformed_2_no_calls/$1" '^mq: enqueue: --retry-of: ' "${Q_ARGV[@]}" --retry-of "$2" --infra-retry 'runner lost'
}
good_payload=$(hjson MQE_prev 2026-12-11T04:41:00Z "$Q_OP2")
q_bad_handle version-prefix "mq2.${Q_HANDLE#mq1.}"
q_bad_handle version-field "$(henc "${good_payload/\"v\":1/\"v\":2}")"
q_bad_handle schema-extra-key "$(henc "${good_payload%\}},\"extra\":1}")"
q_bad_handle schema-missing-key "$(henc "${good_payload/,\"entry\":\"MQE_prev\"/}")"
q_bad_handle schema-key-order "$(henc "$(jq -cS . <<<"$good_payload")")"
q_bad_handle schema-not-json "$(henc 'not json')"
q_bad_handle schema-not-base64url 'mq1.ab+c/d'
q_bad_handle schema-padded "$(henc "$good_payload")=="
q_bad_handle pr-zero "$(henc "$(hjson MQE_prev 2026-12-11T04:41:00Z "$Q_OP2" 0)")"
q_bad_handle pr-string "$(henc "$(hjson MQE_prev 2026-12-11T04:41:00Z "$Q_OP2" '"7"')")"
q_bad_handle head-short "$(henc "${good_payload/$E_HEAD/cccc}")"
q_bad_handle op-uppercase "$(henc "$(hjson MQE_prev 2026-12-11T04:41:00Z 9E8D7C6B-5A49-4382-A716-0F1E2D3C4B5A)")"
q_bad_handle op-not-uuid "$(henc "$(hjson MQE_prev 2026-12-11T04:41:00Z op-1)")"
q_bad_handle enqueued-at "$(henc "$(hjson MQE_prev yesterday "$Q_OP2")")"
q_bad_handle other-pr "$(henc "$(hjson MQE_prev 2026-12-11T04:41:00Z "$Q_OP2" 8)")"
q_usage handle_malformed_2_no_calls/args-pr '^mq: enqueue: ' x7 --op "$Q_OP" --head "$E_HEAD" --assessed-base "$E_BASE" --result result.json --repo o/r
q_usage handle_malformed_2_no_calls/args-pr-zero '^mq: enqueue: ' 0 --op "$Q_OP" --head "$E_HEAD" --assessed-base "$E_BASE" --result result.json --repo o/r
q_usage handle_malformed_2_no_calls/args-head '^mq: enqueue: ' 7 --op "$Q_OP" --head cccc --assessed-base "$E_BASE" --result result.json --repo o/r
q_usage handle_malformed_2_no_calls/args-op '^mq: enqueue: ' 7 --op 3F2B8C1E-7D4A-4E6B-9C0D-1A2B3C4D5E6F --head "$E_HEAD" --assessed-base "$E_BASE" --result result.json --repo o/r
q_usage handle_malformed_2_no_calls/args-assessed-base '^mq: enqueue: ' 7 --op "$Q_OP" --head "$E_HEAD" --assessed-base main --result result.json --repo o/r
q_usage enqueue_usage_result_required '^mq: enqueue: ' 7 --op "$Q_OP" --head "$E_HEAD" --assessed-base "$E_BASE" --repo o/r
q_usage enqueue_usage_unknown_option '^mq: enqueue: unknown option --frob' "${Q_ARGV[@]}" --frob
q_usage enqueue_usage_readmit_jump_refused '^mq: enqueue: ' "${Q_ARGV[@]}" --readmit --jump
q_usage enqueue_usage_retry_needs_diagnosis '^mq: enqueue: ' "${Q_ARGV[@]}" --retry-of "$(henc "$good_payload")"
q_usage enqueue_usage_readmit_with_retry '^mq: enqueue: ' "${Q_ARGV[@]}" --readmit --retry-of "$(henc "$good_payload")" --infra-retry x

# --- mq enqueue -----------------------------------------------------------------------
# Scenarios are generated at test time in $t/mode/<name>/ with the mode helpers (madd,
# medit, mresp, mdrop, mjq) from the base payloads in testdata/mq/enqueue/, the mode
# fixtures (queue state on main) and the evidence run and job. Shapes follow the Phase 0
# traces (docs/superpowers/specs/merge-queue-probe/): pr.json is the GraphQL pull request
# read (the snapshots.jsonl fields), timeline.json a timelineItems page (pr-timelines.json
# shapes; the PullRequestCommit items are synthetic), enqueued.json and the
# refusal-*.json bodies are mutations.log lines verbatim, except the two
# refusal-*.synthetic.json bodies, which Phase 0 did not observe (their messages are
# assumed), and queue.json is a mergeQueue entries page (snapshots.jsonl). The world: PR 7,
# head feature@cccc…, target main at 1111… (the assessed base), post-ready run
# 48700000007 (created 04:36:08 after the ready event at 04:36:05) with every Placeholder
# step successful. Every read is one keyed line in <dir>/keys, rendered as the calls file,
# so a skipped read is an unconsumed line and an extra read an unexpected call. Phases in
# call order: pr (eligibility PR read), elig (+ mode), poll (PR, timeline, runs, jobs),
# hist (timeline), snap (--jump only: queue and unfinished group runs), final (PR,
# timeline, open PRs, mode, target tip), send (the mutation).
qb="$data/enqueue"
qkey() { # <key>: the standard glob TAB response of one read
  case $1 in
    pr) printf 'api graphql *autoMergeRequest*-F number=7\tpr.json' ;;
    timeline) printf 'api graphql *REMOVED_FROM_MERGE_QUEUE_EVENT*-F number=7\ttimeline.json' ;;
    runs) printf 'api repos/o/r/actions/runs?event=pull_request&head_sha=%s&per_page=100&page=1\truns.json' "$E_HEAD" ;;
    jobs) printf 'api repos/o/r/actions/runs/%s/attempts/1/jobs?per_page=100&page=1\tjobs.json' "$Q_RUN" ;;
    openprs) printf 'api repos/o/r/pulls?state=open&head=o%%3Afeature&per_page=100&page=1\topen-prs.json' ;;
    tip) printf 'api repos/o/r/branches/main\tbranch.json' ;;
    mutation) printf 'api graphql *enqueuePullRequest*\tenqueued.json' ;;
    queue) printf 'api graphql *mergeQueue(branch*-f branch=main\tqueue.json' ;;
    mgruns) printf 'api repos/o/r/actions/runs?event=merge_group&status=in_progress&per_page=100&page=1\tmg-runs.json' ;;
    mgqueued | mgwaiting | mgrequested | mgpending)
      printf 'api repos/o/r/actions/runs?event=merge_group&status=%s&per_page=100&page=1\tmg-none.json' "${1#mg}"
      ;;
    *) harness_bug "qkey: unknown key $1" ;;
  esac
}
qk() { printf '%s\t%s\n' "$2" "$(qkey "$3")" >>"$(mdir "$1")/keys"; } # <name> <label> <key>
qmode() { # <name> <prefix>: the twelve reads of mq mode in the queue state
  local k
  for k in repo branch root github workflows ci nightly rules active ruleset vars orgvars; do
    printf '%s.%s\t%s\n' "$2" "$k" "$(mkey "$k")" >>"$(mdir "$1")/keys"
  done
}
# A pull_request run of the ready cycle: the evidence run as PR 7's run.
Q_RUN_JQ='.id = $id | .event = "pull_request" | .head_branch = "feature" | .display_title = "Add the feature"
  | .created_at = $at | .run_started_at = $at | .updated_at = "2026-12-11T04:39:10Z"
  | .url = "https://api.github.com/repos/o/r/actions/runs/\($id)"
  | .html_url = "https://github.com/o/r/actions/runs/\($id)"'
qnew() { # <name> <last phase: pr|elig|poll|hist|final|send> [jump]
  local n=$1 last=$2 jump=${3:-} d ph
  d=$(mdir "$n")
  [ ! -e "$d" ] || harness_bug "qnew: duplicate scenario $n"
  mkdir -p "$d"
  cp "$mb"/* "$qb"/* "$d/"
  cp "$canonical" "$d/ci.yml"
  cp "$example" "$d/policy.json"
  jq '[.]' "$eb/pull.json" >"$d/open-prs.json"
  jq --argjson id "$Q_RUN" --arg at 2026-12-11T04:36:08Z "$Q_RUN_JQ"' | {total_count: 1, workflow_runs: [.]}' \
    "$eb/run.json" >"$d/runs.json"
  jq '.workflow_runs[0] |= (.status = "in_progress" | .conclusion = null)' "$d/runs.json" >"$d/runs-pending.json"
  # The placeholder run: in every required lane the Placeholder step ran and the rest skipped.
  jq --argjson checks "$(jq -c .required_checks "$example")" --argjson id "$Q_RUN" '
    . as $t
    | {total_count: ($checks | length), jobs: [$checks | to_entries[] | . as $e | $t
       | .id += $e.key | .name = $e.value | .run_id = $id | .head_branch = "feature"
       | .steps = [.steps[] | select($e.value == "ci-required" or (.name != "Workflow contract" and .name != "Queue policy"))
           | .conclusion = (if .name == "Placeholder" or .name == "Set up job" or .name == "Complete job" then "success" else "skipped" end)]
       | .steps |= [to_entries[] | .value.number = .key + 1 | .value]]}' "$eb/job.json" >"$d/jobs.json"
  jq --arg s "$Q_TIP2" '.commit.sha = $s' "$mb/branch.json" >"$d/branch-moved.json"
  printf '{"total_count": 0, "workflow_runs": []}\n' >"$d/mg-none.json"
  cp "$d/mg-none.json" "$d/mg-runs.json"
  : >"$d/keys"
  for ph in pr elig poll hist snap final send; do
    case $ph in
      pr) qk "$n" pr.1 pr ;;
      elig) qmode "$n" m1 ;;
      poll) qk "$n" pr.2 pr; qk "$n" tl.1 timeline; qk "$n" runs runs; qk "$n" jobs jobs ;;
      hist) qk "$n" tl.2 timeline ;;
      snap)
        if [ -n "$jump" ]; then
          qk "$n" queue queue
          for k in mgruns mgqueued mgwaiting mgrequested mgpending; do qk "$n" "$k" "$k"; done
        fi
        ;;
      final) qk "$n" pr.3 pr; qk "$n" tl.3 timeline; qk "$n" openprs openprs; qmode "$n" m2; qk "$n" tip tip ;;
      send) qk "$n" mutation mutation ;;
    esac
    [ "$ph" != "$last" ] || break
  done
  printf '%s\n' "${Q_ARGV[*]}${jump:+ --jump}" >"$d/args"
}
qrender() { cut -f2,3 "$(mdir "$1")/keys" | tr '\t' ' ' >"$(mdir "$1")/calls"; }
qrun() { # [-e stderr-regex] <name> <exit> <stdout-regex> [extra mq enqueue args...]
  local opts=() args=()
  while :; do
    case ${1:-} in
      -e) opts+=("$1" "$2"); shift 2 ;;
      *) break ;;
    esac
  done
  local n=$1 rc=$2 re=$3
  shift 3
  qrender "$n"
  read -r -a args <"$(mdir "$n")/args"
  run_scenario ${opts[@]+"${opts[@]}"} -d "$(mdir "$n")" "$n" "$rc" "$re" -- enqueue "${args[@]}" "$@"
}
qstart() { qrender "$1"; scenario_start "$1" "$(mdir "$1")"; }
# qstep [-E N=V] [-e stderr-regex] <name> <exit> <stdout-regex> [extra args...]: one step
# of a started scenario with its stored enqueue arguments; qspawn [-E N=V]... <tag> <name>
# starts one in the background.
qstep() {
  local opts=() args=()
  while :; do
    case ${1:-} in
      -E | -e) opts+=("$1" "$2"); shift 2 ;;
      *) break ;;
    esac
  done
  local n=$1 rc=$2 re=$3
  shift 3
  read -r -a args <"$(mdir "$n")/args"
  scenario_run ${opts[@]+"${opts[@]}"} "$rc" "$re" -- enqueue "${args[@]}" "$@"
}
qspawn() {
  local opts=() args=()
  while [ "${1:-}" = -E ]; do opts+=("$1" "$2"); shift 2; done
  read -r -a args <"$(mdir "$2")/args"
  scenario_spawn ${opts[@]+"${opts[@]}"} "$1" -- enqueue "${args[@]}"
}
qtl() { # <name> <file> <jq nodes edit>: a timeline page from the base one
  local d
  d=$(mdir "$1")
  jq ".data.repository.pullRequest.timelineItems.nodes |= ($3)" "$qb/timeline.json" >"$d/$2"
}
qresult() { assert_json "$1" cwd/result.json "$2"; } # <name> <jq-expression>
qintent() { # <name> <jq-expression>: the scenario's one intent file
  local f
  f=$(find "$t/s/$1/home/.local/state/mq/v1" -name 'intent-*.json' 2>/dev/null) || true
  if [ -n "$f" ] && [ "$(printf '%s\n' "$f" | wc -l | tr -d ' ')" = 1 ] && jq -e "$2" "$f" >/dev/null 2>&1; then
    ok "$1: intent satisfies $2"
  else
    { printf 'intent files: %s\n' "${f:-none}"; [ -z "$f" ] || cat "$f"; } >"$t/assert.detail"
    not_ok "$1: intent does not satisfy $2" "$t/assert.detail"
  fi
}
# qintent_dir: the current sandbox's intent directory for $Q_OP (created when absent).
qintent_dir() {
  local f
  f=$(find "$sb/home/.local/state/mq/v1" -name "intent-$Q_OP.json" 2>/dev/null) || true
  if [ -n "$f" ]; then dirname "$f"; else mkdir -p "$sb/no-intent" && printf '%s\n' "$sb/no-intent"; fi
}
# qstate: the current sandbox's state directory for PR 7 at $E_HEAD (created).
qstate() {
  local d
  d="$sb/home/.local/state/mq/v1/$(printf '%s' o/r | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)/7/$E_HEAD"
  mkdir -p "$d" && printf '%s\n' "$d"
}
# qsecond <name>: a second process's copy of every read but the mutation (labels b.*).
qsecond() {
  local d
  d=$(mdir "$1")
  awk -F'\t' -v OFS='\t' '$1 != "mutation" { $1 = "b." $1; print }' "$d/keys" >"$d/keys.b"
  cat "$d/keys.b" >>"$d/keys"
}
no_sleep() { assert_calls "$1" '^sleep' 0; }
no_mutation() { assert_calls "$1" 'enqueuePullRequest' 0; }
one_mutation() { assert_calls "$1" 'enqueuePullRequest' 1; }
PR_EDIT='.data.repository.pullRequest'
qpr() { mjq "$1" "$2" "$PR_EDIT |= ($3)"; } # <name> <file> <edit>; the file must exist
qprfile() { cp "$qb/pr.json" "$(mdir "$1")/$2"; qpr "$1" "$2" "$3"; } # <name> <new file> <edit>
# A reconciliation: the PR and the timeline, read-only.
qrecon() { qk "$1" pr.r pr; qk "$1" tl.r timeline; }

# The admitted path.
qnew enqueue_result_file_written send
qrun enqueue_result_file_written 0 "$ok_handle"
assert_out_lines enqueue_result_file_written 1
qresult enqueue_result_file_written "keys == ([\"v\",\"command\",\"op\",\"exit\",\"outcome\",\"recovery\",\"handle\",\"position\",\"detail\",\"host\",\"pid\",\"at\"] | sort)
  and .v == 1 and .command == \"enqueue\" and .op == \"$Q_OP\" and .exit == 0 and .outcome == \"admitted\"
  and .recovery == \"none\" and .handle == \"$Q_HANDLE\" and .position == 1 and (.detail | type) == \"string\"
  and (.host | type == \"string\" and length > 0) and (.pid | type) == \"number\" and (.at | test(\"^[0-9-]{10}T[0-9:]{8}Z$\"))"
qintent enqueue_result_file_written ".state == \"accepted\" and .response.data.enqueuePullRequest.mergeQueueEntry.id == \"$Q_ENTRY\" and .post_ready_run == $Q_RUN"
no_sleep enqueue_result_file_written
assert_calls enqueue_result_file_written 'graphql .*autoMergeRequest' 3

qnew enqueue_expected_head_oid_sent send
qrun enqueue_expected_head_oid_sent 0 "$ok_handle"
assert_calls enqueue_expected_head_oid_sent "^gh api graphql -f query=mutation.*enqueuePullRequest.* -f id=PR_kwDOsynthetic7 -f expectedHeadOid=$E_HEAD -F jump=false\$" 1
# The final reads come before the claim and the one mutation, which is the last call.
assert_order enqueue_expected_head_oid_sent 'repos/o/r/branches/main$' 'enqueuePullRequest'
assert_order enqueue_expected_head_oid_sent 'pulls\?state=open' 'enqueuePullRequest'
assert_calls enqueue_expected_head_oid_sent 'enqueuePullRequest' 1

# Eligibility: refused before any wait (no sleep, no mutation).
qnew enqueue_ineligible_no_sleep/closed pr
qpr enqueue_ineligible_no_sleep/closed pr.json '.state = "CLOSED"'
qnew enqueue_ineligible_no_sleep/cross-repo pr
qpr enqueue_ineligible_no_sleep/cross-repo pr.json '.isCrossRepository = true | .headRepository.nameWithOwner = "fork/r"'
qnew enqueue_ineligible_no_sleep/wrong-target elig
qpr enqueue_ineligible_no_sleep/wrong-target pr.json '.baseRefName = "alt"'
qnew enqueue_ineligible_no_sleep/non-queue elig
mjq enqueue_ineligible_no_sleep/non-queue variables.json "$no_vars"
qrun enqueue_ineligible_no_sleep/closed 15 '^refused: closed$'
qrun enqueue_ineligible_no_sleep/cross-repo 15 '^refused: cross-repository'
qrun enqueue_ineligible_no_sleep/wrong-target 15 '^refused: wrong-target alt'
qrun enqueue_ineligible_no_sleep/non-queue 15 '^refused: mode hold: transition variable-absent$'
for c in closed cross-repo wrong-target non-queue; do
  no_sleep "enqueue_ineligible_no_sleep/$c"
  no_mutation "enqueue_ineligible_no_sleep/$c"
done
qresult enqueue_ineligible_no_sleep/closed '.exit == 15 and .outcome == "refused" and .recovery == "new-op" and .handle == null'
qintent enqueue_ineligible_no_sleep/closed '.state == "failed:15"'
qnew enqueue_cross_repo_15 pr
qpr enqueue_cross_repo_15 pr.json '.headRepository.nameWithOwner = "someone/r"'
qrun enqueue_cross_repo_15 15 '^refused: cross-repository'
qnew enqueue_head_changed_at_eligibility_12 pr
qpr enqueue_head_changed_at_eligibility_12 pr.json '.headRefOid = "dddddddddddddddddddddddddddddddddddddddd"'
qrun enqueue_head_changed_at_eligibility_12 12 '^head-changed: dddddddddddddddddddddddddddddddddddddddd$'
qnew enqueue_already_queued_live_entry_15 pr
qpr enqueue_already_queued_live_entry_15 pr.json '.mergeQueueEntry = {id: "MQE_other", state: "QUEUED", position: 1, enqueuedAt: "2026-12-11T04:39:00Z"}'
qrun enqueue_already_queued_live_entry_15 15 '^refused: already-queued'
qnew enqueue_mode_policy_15 elig
mjq enqueue_mode_policy_15 rules.json "$strict_on"
qrun enqueue_mode_policy_15 15 '^refused: mode hold: policy rules: '
no_sleep enqueue_mode_policy_15
qnew enqueue_mode_indeterminate_at_eligibility_20 elig
mresp enqueue_mode_indeterminate_at_eligibility_20 m1.rules 500
mdrop enqueue_mode_indeterminate_at_eligibility_20 m1.active m1.ruleset m1.vars m1.orgvars
qrun enqueue_mode_indeterminate_at_eligibility_20 20 '^indeterminate: mode hold: indeterminate rules-500$'
qresult enqueue_mode_indeterminate_at_eligibility_20 '.exit == 20 and .recovery == "resume"'
qintent enqueue_mode_indeterminate_at_eligibility_20 '.state == "prepared"'

# Armed requests (R6): at eligibility, in the final reads, and unreadable.
qnew enqueue_armed_request_15 pr
qpr enqueue_armed_request_15 pr.json '.autoMergeRequest = {enabledAt: "2026-12-11T04:37:00Z"}'
qrun enqueue_armed_request_15 15 '^refused: armed$'
qnew enqueue_armed_request_final_read_15 final
qprfile enqueue_armed_request_final_read_15 pr-armed.json '.autoMergeRequest = {enabledAt: "2026-12-11T04:39:00Z"}'
mresp enqueue_armed_request_final_read_15 pr.3 pr-armed.json
mdrop enqueue_armed_request_final_read_15 tl.3 openprs m2.repo m2.branch m2.root m2.github m2.workflows m2.ci m2.nightly m2.rules m2.active m2.ruleset m2.vars m2.orgvars tip
qrun enqueue_armed_request_final_read_15 15 '^refused: armed$'
no_mutation enqueue_armed_request_final_read_15
qnew enqueue_armed_unreadable_20 pr
qpr enqueue_armed_unreadable_20 pr.json 'del(.autoMergeRequest)'
qrun enqueue_armed_unreadable_20 20 '^indeterminate: pull request unreadable'
qresult enqueue_armed_unreadable_20 '.exit == 20 and .recovery == "resume"'

# The post-ready run (R3): the current ready cycle's run, waited for on the fake clock.
qnew enqueue_full_run_without_placeholders_re_ready_15 poll
mjq enqueue_full_run_without_placeholders_re_ready_15 jobs.json \
  '.jobs |= map(.steps |= map(if .name == "Placeholder" then .conclusion = "skipped" elif .name == "Task" then .conclusion = "success" else . end))'
qrun enqueue_full_run_without_placeholders_re_ready_15 15 '^refused: re-ready'
no_sleep enqueue_full_run_without_placeholders_re_ready_15
# Q18: a push while ready runs a synchronize run on the new head, but the ready cycle
# needs a ready event after the head became current.
qnew enqueue_synchronize_while_ready_per_q18 poll
mdrop enqueue_synchronize_while_ready_per_q18 runs jobs
qtl enqueue_synchronize_while_ready_per_q18 timeline.json '[{__typename: "PullRequestCommit", commit: {oid: "0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b", committedDate: "2026-12-11T04:20:00Z"}},
  {__typename: "ReadyForReviewEvent", createdAt: "2026-12-11T04:25:00Z"}, .[0]]'
qrun enqueue_synchronize_while_ready_per_q18 15 '^refused: not-ready'
no_sleep enqueue_synchronize_while_ready_per_q18
qnew enqueue_no_ready_event_15 poll
mdrop enqueue_no_ready_event_15 runs jobs
qtl enqueue_no_ready_event_15 timeline.json '[.[0]]'
qrun enqueue_no_ready_event_15 15 '^refused: not-ready'
# The same unreadable head change at the history read (C-004): 20 resume, nothing sent.
for c in $fp_cases; do
  k=${c%%:*}
  n=enqueue_force_push_back_unreadable_oid_20/$k
  qnew "$n" hist
  if [ "$k" = commit-null ]; then
    qtl "$n" timeline-fp.json '. + [{__typename: "PullRequestCommit", commit: null}]'
  else
    qtl "$n" timeline-fp.json ". + [$FP_AWAY, $FP_BACK + ${c#*:}]"
  fi
  mresp "$n" tl.2 timeline-fp.json
  qrun "$n" 20 '^indeterminate: history unreadable \(timeline-malformed\)'
  no_mutation "$n"
done

qnew enqueue_waits_post_ready send
mresp enqueue_waits_post_ready runs runs-pending.json
madd enqueue_waits_post_ready runs.2 "$(qkey runs | cut -f1)" runs.json
qk enqueue_waits_post_ready pr.2b pr
qk enqueue_waits_post_ready tl.1b timeline
qrun enqueue_waits_post_ready 0 "$ok_handle"
assert_calls enqueue_waits_post_ready '^sleep 120$' 1
assert_calls enqueue_waits_post_ready '^sleep' 1
one_mutation enqueue_waits_post_ready

# A completed, successful post-ready run whose jobs list lags (empty, missing a lane, a
# required job without its Placeholder step, or that step without a conclusion) is
# pending: the wait keeps polling, and nothing is persisted as a refusal.
n=enqueue_jobs_list_lagging_keeps_polling
qnew "$n" send
d=$(mdir "$n")
jq '.total_count = 0 | .jobs = []' "$d/jobs.json" >"$d/jobs-empty.json"
jq '.jobs |= .[0:3] | .total_count = 3' "$d/jobs.json" >"$d/jobs-partial.json"
jq "$(ejob ci-desktop-web '.steps |= map(select(.name != "Placeholder"))')" "$d/jobs.json" >"$d/jobs-no-placeholder.json"
jq "$(ejob ci-desktop-web '.steps |= map(if .name == "Task" then .conclusion = null else . end)')" "$d/jobs.json" \
  >"$d/jobs-task-no-conclusion.json"
jq "$(ejob ci-desktop-web '.steps |= map(if .name == "Placeholder" then .conclusion = null else . end)')" "$d/jobs.json" \
  >"$d/jobs-null-conclusion.json"
mresp "$n" pr.2 'pr.json*6'
mresp "$n" tl.1 'timeline.json*6'
mresp "$n" runs 'runs.json*6'
mresp "$n" jobs jobs-empty.json
for f in jobs-partial jobs-no-placeholder jobs-task-no-conclusion jobs-null-conclusion jobs; do
  madd "$n" "$f.later" "$(qkey jobs | cut -f1)" "$f.json"
done
qrun "$n" 0 "$ok_handle"
assert_calls "$n" '^sleep 120$' 5
assert_calls "$n" '^sleep' 5
one_mutation "$n"
qintent "$n" '.state == "accepted"'

qnew enqueue_old_green_from_previous_cycle_ignored send
qtl enqueue_old_green_from_previous_cycle_ignored timeline.json '. + [{__typename: "ConvertToDraftEvent", createdAt: "2026-12-11T04:37:00Z"},
  {__typename: "ReadyForReviewEvent", createdAt: "2026-12-11T04:50:00Z"}]'
d=$(mdir enqueue_old_green_from_previous_cycle_ignored)
jq --argjson id 48700000008 --arg at 2026-12-11T04:50:04Z ".workflow_runs += [.workflow_runs[0] | $Q_RUN_JQ]" "$d/runs.json" >"$d/runs-both.json"
jq '.jobs |= map(.run_id = 48700000008)' "$d/jobs.json" >"$d/jobs-new.json"
madd enqueue_old_green_from_previous_cycle_ignored runs.2 "$(qkey runs | cut -f1)" runs-both.json
medit enqueue_old_green_from_previous_cycle_ignored jobs 2 'api repos/o/r/actions/runs/48700000008/attempts/1/jobs?per_page=100&page=1'
mresp enqueue_old_green_from_previous_cycle_ignored jobs jobs-new.json
qk enqueue_old_green_from_previous_cycle_ignored pr.2b pr
qk enqueue_old_green_from_previous_cycle_ignored tl.1b timeline
qrun enqueue_old_green_from_previous_cycle_ignored 0 "$ok_handle"
assert_calls enqueue_old_green_from_previous_cycle_ignored "runs/$Q_RUN/attempts" 0
assert_calls enqueue_old_green_from_previous_cycle_ignored '^sleep 120$' 1
qintent enqueue_old_green_from_previous_cycle_ignored '.post_ready_run == 48700000008'

# During the wait: draft, retarget and a head push end it; a 15 or 12 is persisted.
during_wait() { # <name> <pr edit> <exit> <regex>
  qnew "$1" poll
  mresp "$1" runs runs-pending.json
  mdrop "$1" jobs
  qprfile "$1" pr-later.json "$2"
  qk "$1" pr.2b pr
  mresp "$1" pr.2b pr-later.json
  qstart "$1"
  qstep "$1" "$3" "$4"
  # The replay of the same op returns the persisted outcome with no read.
  qstep "$1" "$3" "$4"
  scenario_end
  assert_calls "$1" '^sleep 120$' 1
  assert_calls "$1" 'autoMergeRequest' 3
  no_mutation "$1"
  qresult "$1" ".exit == $3 and .recovery == \"new-op\""
}
during_wait enqueue_convert_to_draft_during_wait_15 '.isDraft = true' 15 '^refused: draft$'
during_wait enqueue_retarget_during_wait_15 '.baseRefName = "alt"' 15 '^refused: retargeted alt$'
during_wait enqueue_head_push_during_wait_12 '.headRefOid = "dddddddddddddddddddddddddddddddddddddddd"' 12 '^head-changed: d{40}$'

placeholder_case() { # <name> <run conclusion> <jobs edit> <regex>
  qnew "$1" poll
  mjq "$1" runs.json ".workflow_runs[0].conclusion = \"$2\""
  mjq "$1" jobs.json "$3"
  qrun "$1" 15 "$4"
  no_mutation "$1"
}
placeholder_case enqueue_placeholder_failed_15 failure \
  "$(ejob ci-desktop-web '.conclusion = "failure" | .steps |= map(if .name == "Placeholder" then .conclusion = "failure" else . end)')" \
  '^refused: placeholder-failed'
placeholder_case enqueue_placeholder_cancelled_15 cancelled \
  "$(ejob ci-desktop-web '.conclusion = "cancelled" | .steps |= map(if .name == "Placeholder" then .conclusion = "cancelled" else . end)')" \
  '^refused: placeholder-cancelled'

# Still pending after 180 minutes: 91 polls, 90 sleeps of 120 s, then 20 with the run URL.
qnew enqueue_pending_180_min_20 poll
mdrop enqueue_pending_180_min_20 jobs
mresp enqueue_pending_180_min_20 runs 'runs-pending.json*91'
mresp enqueue_pending_180_min_20 pr.2 'pr.json*91'
mresp enqueue_pending_180_min_20 tl.1 'timeline.json*91'
qrun enqueue_pending_180_min_20 20 "^indeterminate: post-ready run pending after 180 minutes: https://github.com/o/r/actions/runs/$Q_RUN\$"
assert_calls enqueue_pending_180_min_20 '^sleep 120$' 90
no_mutation enqueue_pending_180_min_20
qresult enqueue_pending_180_min_20 '.exit == 20 and .recovery == "resume"'
qintent enqueue_pending_180_min_20 '.state == "prepared"'

# A read outage backs off 120, 240, 480, 600, 600 s and ends after 30 minutes without a
# successful read.
qnew enqueue_wait_read_outage_20_resume poll
mdrop enqueue_wait_read_outage_20_resume jobs
mresp enqueue_wait_read_outage_20_resume runs '500*6'
mresp enqueue_wait_read_outage_20_resume pr.2 'pr.json*6'
mresp enqueue_wait_read_outage_20_resume tl.1 'timeline.json*6'
qrun enqueue_wait_read_outage_20_resume 20 '^indeterminate: no successful read for 30 minutes'
assert_calls enqueue_wait_read_outage_20_resume '^sleep (120|240|480)$' 3
assert_calls enqueue_wait_read_outage_20_resume '^sleep 600$' 2
qresult enqueue_wait_read_outage_20_resume '.recovery == "resume"'

# The final reads, immediately before the claim: every refusal with zero mutations.
qnew enqueue_target_change_during_history_read_15 hist
qtl enqueue_target_change_during_history_read_15 timeline-retargeted.json '. + [{__typename: "BaseRefChangedEvent", createdAt: "2026-12-11T04:45:00Z", currentRefName: "alt"}]'
mresp enqueue_target_change_during_history_read_15 tl.2 timeline-retargeted.json
qrun enqueue_target_change_during_history_read_15 15 '^refused: retargeted alt$'
no_mutation enqueue_target_change_during_history_read_15
# The PR went draft and ready again while the snapshot was read: the final timeline shows
# a new ready cycle, so the green run waited on is no longer this cycle's.
RECYCLE='{__typename: "ConvertToDraftEvent", createdAt: "2026-12-11T04:42:00Z"}, {__typename: "ReadyForReviewEvent", createdAt: "2026-12-11T04:43:00Z"}'
M2_ALL='m2.repo m2.branch m2.root m2.github m2.workflows m2.ci m2.nightly m2.rules m2.active m2.ruleset m2.vars m2.orgvars'
qnew enqueue_ready_change_during_jump_snapshot_15 final jump
qtl enqueue_ready_change_during_jump_snapshot_15 timeline-recycled.json ". + [$RECYCLE]"
mresp enqueue_ready_change_during_jump_snapshot_15 tl.3 timeline-recycled.json
# shellcheck disable=SC2086 # key list
mdrop enqueue_ready_change_during_jump_snapshot_15 openprs $M2_ALL tip
qrun enqueue_ready_change_during_jump_snapshot_15 15 '^refused: ready-cycle-changed: ready at 2026-12-11T04:43:00Z, waited on 2026-12-11T04:36:05Z$'
assert_calls enqueue_ready_change_during_jump_snapshot_15 'status=pending&' 1
no_mutation enqueue_ready_change_during_jump_snapshot_15
qnew enqueue_ready_cycle_changed_at_history_15 hist
qtl enqueue_ready_cycle_changed_at_history_15 timeline-recycled.json ". + [$RECYCLE]"
mresp enqueue_ready_cycle_changed_at_history_15 tl.2 timeline-recycled.json
qrun enqueue_ready_cycle_changed_at_history_15 15 '^refused: ready-cycle-changed'
no_mutation enqueue_ready_cycle_changed_at_history_15
# The final tip read with a trailing newline after the SHA: unreadable, 20 resume, nothing
# sent (validated inside jq, verify 1).
qnew enqueue_final_tip_newline_20 final
jq '.commit.sha += "\n"' "$(mdir enqueue_final_tip_newline_20)/branch.json" >"$(mdir enqueue_final_tip_newline_20)/branch-newline.json"
mresp enqueue_final_tip_newline_20 tip branch-newline.json
qrun enqueue_final_tip_newline_20 20 '^indeterminate: final reads: target tip unreadable \(branch-malformed\)$'
no_mutation enqueue_final_tip_newline_20
# During the final reads: mode still reads the assessed base, the tip read after it does not.
qnew enqueue_base_move_during_final_read_14_zero_mutations final
mresp enqueue_base_move_during_final_read_14_zero_mutations tip branch-moved.json
qrun enqueue_base_move_during_final_read_14_zero_mutations 14 "^base-moved $Q_TIP2\$"
no_mutation enqueue_base_move_during_final_read_14_zero_mutations
no_sleep enqueue_base_move_during_final_read_14_zero_mutations
# After green, before the final reads: the run is pending at the first poll and green at
# the second; the base moved in between, so both final base reads (mode's and the tip)
# see it. Admission still depends only on the tip compared with --assessed-base.
qnew enqueue_base_move_after_green_14_zero_mutations final
mresp enqueue_base_move_after_green_14_zero_mutations runs runs-pending.json
qk enqueue_base_move_after_green_14_zero_mutations pr.2b pr
qk enqueue_base_move_after_green_14_zero_mutations tl.1b timeline
madd enqueue_base_move_after_green_14_zero_mutations runs.b "$(qkey runs | cut -f1)" runs.json
mresp enqueue_base_move_after_green_14_zero_mutations m2.branch branch-moved.json
mresp enqueue_base_move_after_green_14_zero_mutations tip branch-moved.json
qrun enqueue_base_move_after_green_14_zero_mutations 14 "^base-moved $Q_TIP2\$"
assert_calls enqueue_base_move_after_green_14_zero_mutations '^sleep 120$' 1
assert_order enqueue_base_move_after_green_14_zero_mutations '^sleep 120$' 'attempts/1/jobs'
no_mutation enqueue_base_move_after_green_14_zero_mutations
# The final reads repeat mode: a default-branch change or a mode that left queue refuses.
qnew enqueue_target_changed_at_final_reads_15 final
jq '.default_branch = "release"' "$mb/repo.json" >"$(mdir enqueue_target_changed_at_final_reads_15)/repo-release.json"
mresp enqueue_target_changed_at_final_reads_15 m2.repo repo-release.json
medit enqueue_target_changed_at_final_reads_15 m2.branch 2 'api repos/o/r/branches/release'
mresp enqueue_target_changed_at_final_reads_15 m2.branch 404
mdrop enqueue_target_changed_at_final_reads_15 m2.root m2.github m2.workflows m2.ci m2.nightly m2.rules m2.active m2.ruleset m2.vars m2.orgvars tip
qrun enqueue_target_changed_at_final_reads_15 15 '^refused: target-changed: the default branch is now release$'
qresult enqueue_target_changed_at_final_reads_15 '.recovery == "new-op"'
no_mutation enqueue_target_changed_at_final_reads_15
qnew enqueue_mode_left_queue_at_final_reads_15 final
jq "$no_vars" "$mb/variables.json" >"$(mdir enqueue_mode_left_queue_at_final_reads_15)/variables-none.json"
mresp enqueue_mode_left_queue_at_final_reads_15 m2.vars variables-none.json
mdrop enqueue_mode_left_queue_at_final_reads_15 tip
qrun enqueue_mode_left_queue_at_final_reads_15 15 '^refused: mode hold: transition variable-absent$'
no_mutation enqueue_mode_left_queue_at_final_reads_15
qnew enqueue_mode_indeterminate_20_zero_mutations final
mresp enqueue_mode_indeterminate_20_zero_mutations m2.rules 500
mdrop enqueue_mode_indeterminate_20_zero_mutations m2.active m2.ruleset m2.vars m2.orgvars tip
qrun enqueue_mode_indeterminate_20_zero_mutations 20 '^indeterminate: mode hold: indeterminate rules-500$'
no_mutation enqueue_mode_indeterminate_20_zero_mutations
qintent enqueue_mode_indeterminate_20_zero_mutations '.state == "prepared"'
qnew enqueue_same_head_open_pr_escalate_20 final
mjq enqueue_same_head_open_pr_escalate_20 open-prs.json '. + [.[0] | .number = 8]'
mdrop enqueue_same_head_open_pr_escalate_20 m2.repo m2.branch m2.root m2.github m2.workflows m2.ci m2.nightly m2.rules m2.active m2.ruleset m2.vars m2.orgvars tip
qrun enqueue_same_head_open_pr_escalate_20 20 '^indeterminate: open pr 8 has the same head ref and SHA$'
qresult enqueue_same_head_open_pr_escalate_20 '.recovery == "escalate"'

# Persisted outcomes: the same op replays them with no read; changed inputs are a usage error.
qnew enqueue_14_persisted_new_op_required final
mresp enqueue_14_persisted_new_op_required tip branch-moved.json
qstart enqueue_14_persisted_new_op_required
qstep enqueue_14_persisted_new_op_required 14 "^base-moved $Q_TIP2\$"
qstep enqueue_14_persisted_new_op_required 14 "^base-moved $Q_TIP2\$"
scenario_end
qresult enqueue_14_persisted_new_op_required '.exit == 14 and .outcome == "base-moved" and .recovery == "new-op"'
qintent enqueue_14_persisted_new_op_required '.state == "failed:14"'
assert_calls enqueue_14_persisted_new_op_required 'branches/main$' 3

qnew enqueue_replay_changed_assessed_base_2 final
mresp enqueue_replay_changed_assessed_base_2 tip branch-moved.json
qstart enqueue_replay_changed_assessed_base_2
qstep enqueue_replay_changed_assessed_base_2 14 "^base-moved $Q_TIP2\$"
scenario_run -e "^mq: enqueue: op $Q_OP was recorded with other inputs" 2 '^$' -- \
  enqueue 7 --op "$Q_OP" --head "$E_HEAD" --assessed-base "$Q_TIP2" --result result.json --repo o/r
scenario_end
qintent enqueue_replay_changed_assessed_base_2 ".state == \"failed:14\" and .assessed_base == \"$E_BASE\""
# The request's own error: the result says so (error, new-op), not escalate.
qresult enqueue_replay_changed_assessed_base_2 '.exit == 2 and .outcome == "error" and .recovery == "new-op" and (.detail | test("other inputs"))'

refusal_case() { # <name> <response file> <exit> <regex>
  qnew "$1" send
  mresp "$1" mutation "$2"
  qstart "$1"
  qstep "$1" "$3" "$4"
  qstep "$1" "$3" "$4"
  scenario_end
  one_mutation "$1"
  qresult "$1" ".exit == $3 and .recovery == \"new-op\""
  qintent "$1" ".state == \"failed:$3\""
}
# The captured stale-head message names PR #27 (Phase 0's request): the world is moved to
# PR 27 so the request matches the captured sample, which stays verbatim (C-021).
q27() { # <name>: the scenario's request and reads become PR 27's
  local d
  d=$(mdir "$1")
  awk -F '\t' 'BEGIN { OFS = "\t" } { sub(/-F number=7$/, "-F number=27", $2); print }' "$d/keys" >"$d/keys.27" && mv "$d/keys.27" "$d/keys"
  jq '.data.repository.pullRequest.number = 27' "$d/pr.json" >"$d/pr.27" && mv "$d/pr.27" "$d/pr.json"
  jq 'map(.number = 27)' "$d/open-prs.json" >"$d/open-prs.27" && mv "$d/open-prs.27" "$d/open-prs.json"
  sed 's/^7 /27 /' "$d/args" >"$d/args.27" && mv "$d/args.27" "$d/args"
}
refusal_case_27() { # <name> <response file> <exit> <regex>
  qnew "$1" send
  q27 "$1"
  mresp "$1" mutation "$2"
  qstart "$1"
  qstep "$1" "$3" "$4"
  qstep "$1" "$3" "$4"
  scenario_end
  one_mutation "$1"
  qresult "$1" ".exit == $3 and .recovery == \"new-op\""
  qintent "$1" ".state == \"failed:$3\""
}
refusal_case_27 enqueue_stale_head_refusal_12_persisted refusal-stale-head.json 12 '^head-changed: stale-head'
refusal_case enqueue_policy_refusal_15_persisted refusal-policy.synthetic.json 15 '^refused: policy'
refusal_case enqueue_not_mergeable_refusal_15_persisted refusal-not-mergeable.synthetic.json 15 '^refused: not-mergeable'
refusal_case enqueue_already_queued_refusal_15 refusal-already-queued.json 15 '^refused: already-queued$'

# Lost or unrecognised responses (R5): never resent, never adopted.
qnew enqueue_unrecognised_refusal_reconciles_20 send
d=$(mdir enqueue_unrecognised_refusal_reconciles_20)
jq '.errors[0].message = "Something new happened"' "$qb/refusal-already-queued.json" >"$d/refusal-new.json"
mresp enqueue_unrecognised_refusal_reconciles_20 mutation refusal-new.json
qrecon enqueue_unrecognised_refusal_reconciles_20
qrun enqueue_unrecognised_refusal_reconciles_20 20 '^indeterminate: '
qresult enqueue_unrecognised_refusal_reconciles_20 '.recovery == "escalate" and .handle == null'
qintent enqueue_unrecognised_refusal_reconciles_20 '.state == "sending"'

# A refusal is recognised only as recorded: data.enqueuePullRequest explicitly null, one
# UNPROCESSABLE error at path ["enqueuePullRequest"], the complete known message (the
# stale head's naming this request's PR). A success needs every selected field with its
# recorded type. Anything else is unknown: sending, 20, read-only reconciliation, one
# mutation in all (C-021).
partial_case() { # <name> <base response file> <jq edit>
  qnew "$1" send
  jq "$3" "$qb/$2" >"$(mdir "$1")/response.json"
  mresp "$1" mutation response.json
  qrecon "$1"
  qrun "$1" 20 '^indeterminate: '
  one_mutation "$1"
  qintent "$1" '.state == "sending"'
}
n=enqueue_partial_response_reconciles_20
partial_case "$n/refusal-result-absent" refusal-already-queued.json 'del(.data.enqueuePullRequest)'
partial_case "$n/refusal-data-absent" refusal-already-queued.json 'del(.data)'
partial_case "$n/refusal-path-wrong" refusal-already-queued.json '.errors[0].path = ["pullRequest"]'
partial_case "$n/refusal-path-absent" refusal-already-queued.json 'del(.errors[0].path)'
partial_case "$n/refusal-wording-extended" refusal-already-queued.json '.errors[0].message += "."'
partial_case "$n/stale-head-other-pr" refusal-stale-head.json '.'
partial_case "$n/stale-head-substring" refusal-stale-head.json '.errors[0].message = "Not this: expected head oid does not match the current head oid"'
partial_case "$n/success-position-absent" enqueued.json 'del(.data.enqueuePullRequest.mergeQueueEntry.position)'
partial_case "$n/success-position-string" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.position = "1"'
partial_case "$n/success-state-absent" enqueued.json 'del(.data.enqueuePullRequest.mergeQueueEntry.state)'
partial_case "$n/success-jump-absent" enqueued.json 'del(.data.enqueuePullRequest.mergeQueueEntry.jump)'
partial_case "$n/success-head-commit-absent" enqueued.json 'del(.data.enqueuePullRequest.mergeQueueEntry.headCommit)'
partial_case "$n/success-base-commit-malformed" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.baseCommit = {oid: 7}'
partial_case "$n/success-head-commit-not-hex" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.headCommit = {oid: "not-a-commit"}'
partial_case "$n/success-base-commit-not-hex" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.baseCommit = {oid: "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC"}'
partial_case "$n/success-head-commit-newline" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.headCommit = {oid: "cccccccccccccccccccccccccccccccccccccccc\n"}'
partial_case "$n/success-id-newline" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.id += "\n"'
# The entry ID passes the shared entry-ID predicate (no space or control character) and the
# body is exactly one JSON document (verify 2).
partial_case "$n/success-id-control" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.id += "\u0001"'
partial_case "$n/success-id-space" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.id += " x"'
partial_case "$n/two-documents" enqueued.json '., .'
partial_case "$n/refusal-two-documents" refusal-already-queued.json '., .'
partial_case "$n/success-enqueued-at-newline" enqueued.json '.data.enqueuePullRequest.mergeQueueEntry.enqueuedAt += "\n"'

lost_world() { # <name> <mutation response>: a lost response, then the live entry and admission seen
  qnew "$1" send
  mresp "$1" mutation "$2"
  qprfile "$1" pr-queued.json ".mergeQueueEntry = {id: \"$Q_ENTRY\", state: \"QUEUED\", position: 1, enqueuedAt: \"$Q_AT\"}"
  qtl "$1" timeline-queued.json ". + [{__typename: \"AddedToMergeQueueEvent\", createdAt: \"$Q_AT\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}}]"
}
lost_world enqueue_lost_response_complete_reads_escalate_20 transport
qrecon enqueue_lost_response_complete_reads_escalate_20
mresp enqueue_lost_response_complete_reads_escalate_20 pr.r pr-queued.json
mresp enqueue_lost_response_complete_reads_escalate_20 tl.r timeline-queued.json
qk enqueue_lost_response_complete_reads_escalate_20 pr.r2 pr
mresp enqueue_lost_response_complete_reads_escalate_20 pr.r2 pr-queued.json
qk enqueue_lost_response_complete_reads_escalate_20 tl.r2 timeline
mresp enqueue_lost_response_complete_reads_escalate_20 tl.r2 timeline-queued.json
qstart enqueue_lost_response_complete_reads_escalate_20
qstep enqueue_lost_response_complete_reads_escalate_20 20 "^indeterminate: .*live entry $Q_ENTRY"
# The replay reconciles again, read-only.
qstep enqueue_lost_response_complete_reads_escalate_20 20 "^indeterminate: .*live entry $Q_ENTRY"
scenario_end
one_mutation enqueue_lost_response_complete_reads_escalate_20
qresult enqueue_lost_response_complete_reads_escalate_20 '.exit == 20 and .recovery == "escalate" and .handle == null'
qintent enqueue_lost_response_complete_reads_escalate_20 '.state == "sending" and .response == null'

# Q13: Josh's native admission competes with the lost call; two admissions are seen.
lost_world enqueue_lost_response_competing_20_one_mutation 502
qtl enqueue_lost_response_competing_20_one_mutation timeline-queued.json ". + [
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"2026-12-11T04:39:40Z\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}},
  {__typename: \"RemovedFromMergeQueueEvent\", createdAt: \"2026-12-11T04:40:30Z\", actor: {login: \"the-sarge\"}, reason: \"manual\", beforeCommit: null},
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"$Q_AT\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}}]"
qrecon enqueue_lost_response_competing_20_one_mutation
mresp enqueue_lost_response_competing_20_one_mutation pr.r pr-queued.json
mresp enqueue_lost_response_competing_20_one_mutation tl.r timeline-queued.json
qrun enqueue_lost_response_competing_20_one_mutation 20 '^indeterminate: .*2 admissions since the head became current'
one_mutation enqueue_lost_response_competing_20_one_mutation
qresult enqueue_lost_response_competing_20_one_mutation '.recovery == "escalate"'

# A second host with no intent: --resume reconciles read-only and never sends.
qnew enqueue_resume_second_host_never_sends pr
mdrop enqueue_resume_second_host_never_sends pr.1
qrecon enqueue_resume_second_host_never_sends
qrun enqueue_resume_second_host_never_sends 20 "^indeterminate: op $Q_OP has no local intent" --resume
no_mutation enqueue_resume_second_host_never_sends
qresult enqueue_resume_second_host_never_sends '.recovery == "escalate"'
if [ -e "$t/s/enqueue_resume_second_host_never_sends/home/.local/state/mq/v1" ] &&
  [ -n "$(find "$t/s/enqueue_resume_second_host_never_sends/home/.local/state/mq/v1" -name 'intent-*')" ]; then
  not_ok "enqueue_resume_second_host_never_sends: wrote an intent"
else
  ok "enqueue_resume_second_host_never_sends: no intent written"
fi

# Killed at each point, then resumed: at most one mutation ever.
qnew enqueue_killed_after_prepared_resume_same_host_one_mutation send
qstart enqueue_killed_after_prepared_resume_same_host_one_mutation
qstep -E MQ_TEST_KILL_AT=after-prepared enqueue_killed_after_prepared_resume_same_host_one_mutation 137 '^$'
qstep enqueue_killed_after_prepared_resume_same_host_one_mutation 0 "$ok_handle"
scenario_end
one_mutation enqueue_killed_after_prepared_resume_same_host_one_mutation

host2="XDG_STATE_HOME=$t/s/enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation/home2/.local/state"
lost_world enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation enqueued.json
# The second host's first reconciliation fails its PR read (502), the next one is complete.
qk enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation pr.r0 pr
mresp enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation pr.r0 502
qrecon enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation
mresp enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation pr.r pr-queued.json
mresp enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation tl.r timeline-queued.json
qstart enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation
qstep -E MQ_TEST_KILL_AT=after-response enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation 137 '^$'
qstep -E "$host2" enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation 20 '^indeterminate: .*reads incomplete \(pull-502\)' --resume
qstep -E "$host2" enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation 20 "^indeterminate: op $Q_OP has no local intent.*live entry $Q_ENTRY" --resume
scenario_end
one_mutation enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation
qresult enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation '.exit == 20 and .recovery == "escalate" and .handle == null'

qnew enqueue_response_persisted_then_killed_resume_0 send
qstart enqueue_response_persisted_then_killed_resume_0
qstep -E MQ_TEST_KILL_AT=after-persist enqueue_response_persisted_then_killed_resume_0 137 '^$'
qstep enqueue_response_persisted_then_killed_resume_0 0 "$ok_handle"
scenario_end
one_mutation enqueue_response_persisted_then_killed_resume_0
qresult enqueue_response_persisted_then_killed_resume_0 ".exit == 0 and .handle == \"$Q_HANDLE\""

qnew enqueue_killed_after_result_resume_returns_handle send
qstart enqueue_killed_after_result_resume_returns_handle
qstep -E MQ_TEST_KILL_AT=after-result enqueue_killed_after_result_resume_returns_handle 137 '^$'
qstep enqueue_killed_after_result_resume_returns_handle 0 "$ok_handle"
scenario_end
one_mutation enqueue_killed_after_result_resume_returns_handle
qresult enqueue_killed_after_result_resume_returns_handle ".exit == 0 and .recovery == \"none\" and .handle == \"$Q_HANDLE\""

# Two concurrent senders of one op: the loser reads no intent, waits while the winner
# admits, then loses the intent lock and replays the winner's handle.
qnew enqueue_two_senders_one_mutation send
qstart enqueue_two_senders_one_mutation
qspawn -E MQ_TEST_HOLD_AT=after-absence loser enqueue_two_senders_one_mutation
scenario_await after-absence
qstep enqueue_two_senders_one_mutation 0 "$ok_handle"
scenario_release after-absence
scenario_join loser 0 "$ok_handle"
scenario_end
one_mutation enqueue_two_senders_one_mutation

# A process that finds the op `sending` reconciles; when the sender records `accepted`
# while it reads, it follows that (0, the sender's handle) instead of overwriting the
# sender's result with a 20.
n=enqueue_reconcile_follows_accepted_result
qnew "$n" send
qrecon "$n"
qstart "$n"
qspawn -E MQ_TEST_HOLD_AT=after-sending sender "$n"
scenario_await after-sending
qspawn -E MQ_TEST_HOLD_AT=before-reconcile-end follower "$n"
scenario_await before-reconcile-end
scenario_release after-sending
scenario_join sender 0 "$ok_handle"
scenario_release before-reconcile-end
scenario_join follower 0 "$ok_handle"
scenario_end
one_mutation "$n"
qresult "$n" ".exit == 0 and .outcome == \"admitted\" and .handle == \"$Q_HANDLE\""
qintent "$n" '.state == "accepted"'

# A claim that appears before this process claims: another sender; no mutation.
qnew enqueue_claim_exists_escalate final
qstart enqueue_claim_exists_escalate
qspawn -E MQ_TEST_HOLD_AT=before-claim held enqueue_claim_exists_escalate
scenario_await before-claim
mkdir "$(qintent_dir)/claim-$Q_OP"
scenario_release before-claim
scenario_join held 20 "^indeterminate: claim-$Q_OP exists"
scenario_end
no_mutation enqueue_claim_exists_escalate
qresult enqueue_claim_exists_escalate '.recovery == "escalate"'
# A claim already held when the op resumes: escalate before any read.
scenario_start enqueue_claim_held_on_resume_escalate
scenario_run -E MQ_TEST_KILL_AT=after-prepared 137 '^$' -- enqueue "${Q_ARGV[@]}"
mkdir "$(qintent_dir)/claim-$Q_OP"
scenario_run 20 "^indeterminate: claim-$Q_OP exists" -- enqueue "${Q_ARGV[@]}"
scenario_end
assert_calls enqueue_claim_held_on_resume_escalate '^gh ' 0

# The intent lock without an intent (its writer stopped between the two): the waiter's
# bound runs on mq's clock (ten 1 s sleeps), then escalates.
scenario_start enqueue_intent_lock_without_intent_20
mkdir "$(qstate)/intent-$Q_OP.lock"
scenario_run 20 "^indeterminate: intent-$Q_OP.lock exists without an intent" -- enqueue "${Q_ARGV[@]}"
scenario_end
assert_calls enqueue_intent_lock_without_intent_20 '^sleep 1$' 10
assert_calls enqueue_intent_lock_without_intent_20 '^gh ' 0

# A second process entered while the op was prepared, and lost the claim to one that
# went on to send: it follows the intent as a replay would (no escalation, no mutation).
qnew enqueue_second_process_follows_sent_intent send
qsecond enqueue_second_process_follows_sent_intent
qstart enqueue_second_process_follows_sent_intent
qspawn -E MQ_TEST_HOLD_AT=before-claim held enqueue_second_process_follows_sent_intent
scenario_await before-claim
qstep enqueue_second_process_follows_sent_intent 0 "$ok_handle"
scenario_release before-claim
scenario_join held 0 "$ok_handle"
scenario_end
one_mutation enqueue_second_process_follows_sent_intent
qresult enqueue_second_process_follows_sent_intent ".exit == 0 and .handle == \"$Q_HANDLE\""

# A resumed op whose response was persisted completes without the claim (R5) while the
# original holder still lives: whichever writes `accepted` second does nothing, so the
# holder neither fails nor overwrites the shared result.
qnew enqueue_resumed_accept_while_holder_lives send
qstart enqueue_resumed_accept_while_holder_lives
qspawn -E MQ_TEST_HOLD_AT=before-accepted held enqueue_resumed_accept_while_holder_lives
scenario_await before-accepted
qstep enqueue_resumed_accept_while_holder_lives 0 "$ok_handle"
scenario_release before-accepted
scenario_join held 0 "$ok_handle"
scenario_end
one_mutation enqueue_resumed_accept_while_holder_lives
qresult enqueue_resumed_accept_while_holder_lives ".exit == 0 and .outcome == \"admitted\" and .handle == \"$Q_HANDLE\""
qintent enqueue_resumed_accept_while_holder_lives '.state == "accepted"'

# An op names one request: reusing it for another head is a usage error.
scenario_start enqueue_op_reused_for_other_head_2
scenario_run -E MQ_TEST_KILL_AT=after-prepared 137 '^$' -- enqueue "${Q_ARGV[@]}"
scenario_run -e "^mq: enqueue: op $Q_OP already names another request" 2 '^$' -- \
  enqueue 7 --op "$Q_OP" --head dddddddddddddddddddddddddddddddddddddddd --assessed-base "$E_BASE" --result result.json --repo o/r
scenario_end
# The op is definitively another request's: a fresh op recovers, as for the atomic
# binding (C-005); nothing was sent.
assert_json enqueue_op_reused_for_other_head_2 cwd/result.json '.exit == 2 and .outcome == "error" and .recovery == "new-op"'
no_mutation enqueue_op_reused_for_other_head_2

# Two distinct requests with one op both pass the scan before either writes an intent:
# the atomic binding at the state root lets one send and ends the other 2 (C-017). The
# held request (PR 8) never reads anything; the other (PR 7) is admitted.
n=enqueue_op_bound_once_across_requests
qnew "$n" send
qstart "$n"
scenario_spawn -E MQ_TEST_HOLD_AT=after-absence other -- \
  enqueue 8 --op "$Q_OP" --head "$E_HEAD" --assessed-base "$E_BASE" --result other.json --repo o/r
scenario_await after-absence
qstep "$n" 0 "$ok_handle"
scenario_release after-absence
scenario_join other 2 '^$'
grep -q "^mq: enqueue: op $Q_OP already names another request" "$sb/err.other" || problem "the other request's refusal is missing"
scenario_end
one_mutation "$n"
# The op is positively bound to other inputs: a fresh op recovers, as for an intent with
# other inputs (verify 1).
assert_json "$n" cwd/other.json '.exit == 2 and .outcome == "error" and .recovery == "new-op"'

# --- the retry rule -------------------------------------------------------------------
# History since the head became current, in timeline order (R27).
added() { printf '{__typename: "AddedToMergeQueueEvent", createdAt: "%s", actor: {login: "the-sarge"}, enqueuer: {login: "the-sarge"}}' "$1"; }
removed() { # <at> <reason> <actor>
  printf '{__typename: "RemovedFromMergeQueueEvent", createdAt: "%s", actor: {login: "%s"}, reason: "%s", beforeCommit: {oid: "e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1"}}' "$1" "$3" "$2"
}
PREV_HANDLE=$(henc "$(hjson MQE_prev 2026-12-11T04:41:00Z "$Q_OP2")")
RETRY_ARGS=(--retry-of "$PREV_HANDLE" --infra-retry 'runner lost its network')
retry_world() { # <name> <last phase> <nodes appended to the base timeline>
  qnew "$1" "$2"
  qtl "$1" timeline.json ". + [$3]"
}
FAIL1="$(added 2026-12-11T04:41:00Z), $(removed 2026-12-11T04:50:00Z failed_checks github-merge-queue)"
retry_world retry_after_failure_ok send "$FAIL1"
qrun retry_after_failure_ok 0 '^mq1\.' "${RETRY_ARGS[@]}"
one_mutation retry_after_failure_ok
# Decision 1's single-admission fallback is two-sided, as in wait (mq_near: within 1 s
# of the handle's enqueued_at), in the current head cycle (C-007). The head moved away and
# back after an older handle's attempt; the one admission since is not that handle's.
OLD_HANDLE=$(henc "$(hjson MQE_old 2026-12-07T04:41:00Z "$Q_OP2")")
AWAY_BACK="$(added 2026-12-07T04:41:00Z), $(removed 2026-12-07T04:50:00Z failed_checks github-merge-queue),
  {__typename: \"HeadRefForcePushedEvent\", createdAt: \"2026-12-08T09:00:00Z\", afterCommit: {oid: \"dddddddddddddddddddddddddddddddddddddddd\"}},
  {__typename: \"HeadRefForcePushedEvent\", createdAt: \"2026-12-09T09:00:00Z\", afterCommit: {oid: \"$E_HEAD\"}},
  {__typename: \"ReadyForReviewEvent\", createdAt: \"2026-12-11T04:36:05Z\"}, $FAIL1"
retry_world retry_old_handle_after_head_cycle_20 hist "$AWAY_BACK"
qrun retry_old_handle_after_head_cycle_20 20 '^indeterminate: the failed attempt cannot be tied to --retry-of' \
  --retry-of "$OLD_HANDLE" --infra-retry 'runner lost its network'
qresult retry_old_handle_after_head_cycle_20 '.recovery == "escalate"'
no_mutation retry_old_handle_after_head_cycle_20
retry_world retry_actual_handle_after_head_cycle_ok send "$AWAY_BACK"
qrun retry_actual_handle_after_head_cycle_ok 0 '^mq1\.' "${RETRY_ARGS[@]}"
one_mutation retry_actual_handle_after_head_cycle_ok
# A handle enqueued more than 1 s after the admission is not its handle either.
LATE_HANDLE=$(henc "$(hjson MQE_late 2026-12-11T04:41:02Z "$Q_OP2")")
retry_world retry_handle_after_admission_20 hist "$FAIL1"
qrun retry_handle_after_admission_20 20 '^indeterminate: the failed attempt cannot be tied to --retry-of' \
  --retry-of "$LATE_HANDLE" --infra-retry 'runner lost its network'
no_mutation retry_handle_after_admission_20
qintent retry_after_failure_ok ".state == \"accepted\" and .retry_of == \"$PREV_HANDLE\" and .infra_retry == \"runner lost its network\""
retry_world retry_failure_without_retry_flag_15 hist "$FAIL1"
qrun retry_failure_without_retry_flag_15 15 '^refused: removed-needs-retry'
retry_world retry_second_failure_15_empty_state hist \
  "$FAIL1, $(added 2026-12-11T04:52:00Z), $(removed 2026-12-11T04:58:00Z merge_conflict github-merge-queue)"
qrun retry_second_failure_15_empty_state 15 '^refused: second-failure' "${RETRY_ARGS[@]}"
no_mutation retry_second_failure_15_empty_state
WITHDRAWN="$(added 2026-12-11T04:41:00Z), $(removed 2026-12-11T04:45:00Z manual the-sarge)"
retry_world retry_withdrawn_retry_15 hist "$WITHDRAWN"
qrun retry_withdrawn_retry_15 15 '^refused: withdrawn-retry' "${RETRY_ARGS[@]}"
retry_world retry_withdrawn_needs_readmit_15 hist "$WITHDRAWN"
qrun retry_withdrawn_needs_readmit_15 15 '^refused: withdrawn-needs-readmit'
retry_world retry_readmit_after_withdrawal send "$WITHDRAWN"
qrun retry_readmit_after_withdrawal 0 '^mq1\.' --readmit
one_mutation retry_readmit_after_withdrawal
# Two failure-class removals, then a native admission withdrawn on the same head: the
# second-failure refusal comes before readmission (C-007).
retry_world retry_readmit_after_second_failure_15 hist \
  "$FAIL1, $(added 2026-12-11T04:52:00Z), $(removed 2026-12-11T04:58:00Z failed_checks github-merge-queue), $(added 2026-12-11T05:00:00Z), $(removed 2026-12-11T05:02:00Z manual the-sarge)"
qrun retry_readmit_after_second_failure_15 15 '^refused: second-failure' --readmit
no_mutation retry_readmit_after_second_failure_15
qnew retry_readmit_without_withdrawal_15 hist
qrun retry_readmit_without_withdrawal_15 15 '^refused: readmit-without-withdrawal' --readmit
retry_world retry_unknown_reason_20 hist "$(added 2026-12-11T04:41:00Z), $(removed 2026-12-11T04:50:00Z status_check_timeout github-merge-queue)"
qrun retry_unknown_reason_20 20 '^indeterminate: removal status_check_timeout by github-merge-queue' "${RETRY_ARGS[@]}"
qresult retry_unknown_reason_20 '.recovery == "escalate"'
no_mutation retry_unknown_reason_20
# Closing the PR ended the attempt (decision 3's close rule): not a retry case.
retry_world retry_closed_attempt_20 hist "$(added 2026-12-11T04:41:00Z), {__typename: \"ClosedEvent\", createdAt: \"2026-12-11T04:44:00Z\"},
  $(removed 2026-12-11T04:44:00Z manual github-merge-queue), {__typename: \"ReopenedEvent\", createdAt: \"2026-12-11T04:46:00Z\"}"
qrun retry_closed_attempt_20 20 '^indeterminate: an attempt ended when the pr was closed'
# An admission without a removal or a live entry (a vanished entry): escalate.
retry_world retry_vanished_admission_20 hist "$(added 2026-12-11T04:41:00Z)"
qrun retry_vanished_admission_20 20 '^indeterminate: admission at 2026-12-11T04:41:00Z has no removal and no live entry'
# Decision 3: only failed_checks earns an infra retry; after merge_conflict the base is
# reassessed and the PR recertified. Both count toward the second failure.
CONFLICT1="$(added 2026-12-11T04:41:00Z), $(removed 2026-12-11T04:50:00Z merge_conflict github-merge-queue)"
retry_world retry_merge_conflict_refuses_infra_retry_15 hist "$CONFLICT1"
qrun retry_merge_conflict_refuses_infra_retry_15 15 '^refused: merge-conflict-needs-recertification' "${RETRY_ARGS[@]}"
qresult retry_merge_conflict_refuses_infra_retry_15 '.recovery == "new-op"'
no_mutation retry_merge_conflict_refuses_infra_retry_15
retry_world retry_merge_conflict_without_retry_15 hist "$CONFLICT1"
qrun retry_merge_conflict_without_retry_15 15 '^refused: merge-conflict-needs-recertification'
# Decision 3's table, shared with wait: a failure-class reason by anyone but the queue
# is no failure (an unknown removal): escalate.
retry_world retry_failure_class_by_user_20 hist "$(added 2026-12-11T04:41:00Z), $(removed 2026-12-11T04:50:00Z merge_conflict the-sarge)"
qrun retry_failure_class_by_user_20 20 '^indeterminate: removal merge_conflict by the-sarge' "${RETRY_ARGS[@]}"
no_mutation retry_failure_class_by_user_20
retry_world retry_conflict_then_failure_second_failure_15 hist \
  "$CONFLICT1, $(added 2026-12-11T04:52:00Z), $(removed 2026-12-11T04:58:00Z failed_checks github-merge-queue)"
qrun retry_conflict_then_failure_second_failure_15 15 '^refused: second-failure' "${RETRY_ARGS[@]}"
# R27: the close rule reads timeline order. A ClosedEvent after the removal in the
# timeline (dated earlier) did not close the PR before it: the removal stays unknown.
retry_world retry_close_rule_uses_timeline_order_20 hist "$(added 2026-12-11T04:41:00Z), $(removed 2026-12-11T04:44:00Z manual github-merge-queue),
  {__typename: \"ClosedEvent\", createdAt: \"2026-12-11T04:43:00Z\"}, {__typename: \"ReopenedEvent\", createdAt: \"2026-12-11T04:46:00Z\"}"
qrun retry_close_rule_uses_timeline_order_20 20 '^indeterminate: removal manual by github-merge-queue at 2026-12-11T04:44:00Z'
# Decision 1's tolerance: one admission at most 1 s before the handle's enqueued_at.
retry_world retry_tolerance_1s_accepted send "$(added 2026-12-11T04:40:59Z), $(removed 2026-12-11T04:50:00Z failed_checks github-merge-queue)"
qrun retry_tolerance_1s_accepted 0 "$ok_handle" "${RETRY_ARGS[@]}"
retry_world retry_tolerance_2s_escalated_20 hist "$(added 2026-12-11T04:40:58Z), $(removed 2026-12-11T04:50:00Z failed_checks github-merge-queue)"
qrun retry_tolerance_2s_escalated_20 20 '^indeterminate: the failed attempt cannot be tied to --retry-of' "${RETRY_ARGS[@]}"
# The handle's receipt recorded the group commit: the matching removal is attributed even
# with two admissions (the same history escalates without the receipt, below).
retry_world retry_attributed_by_group_sha send "$WITHDRAWN, $(added 2026-12-11T04:46:00Z), $(removed 2026-12-11T04:50:00Z failed_checks github-merge-queue)"
qstart retry_attributed_by_group_sha
d=$(qstate)
printf '{"v":1,"handle":"%s","group_sha":"e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1"}\n' "$PREV_HANDLE" \
  >"$d/receipt-$(printf '%s' "$PREV_HANDLE" | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1).json"
qstep retry_attributed_by_group_sha 0 "$ok_handle" "${RETRY_ARGS[@]}"
scenario_end
one_mutation retry_attributed_by_group_sha
# The handle targets another base: refused.
OTHER_TARGET_HANDLE=$(henc "${good_payload/\"base\":\"main\"/\"base\":\"release\"}")
retry_world retry_of_other_target_15 hist "$FAIL1"
qrun retry_of_other_target_15 15 '^refused: retry-of-other-target: the handle targets release$' --retry-of "$OTHER_TARGET_HANDLE" --infra-retry x
# The retry rule runs again on the final reads' timeline: a withdrawal that appears only
# there refuses the plain enqueue.
qnew retry_rule_rerun_at_final_reads_15 final
qtl retry_rule_rerun_at_final_reads_15 timeline-withdrawn.json ". + [$WITHDRAWN]"
mresp retry_rule_rerun_at_final_reads_15 tl.3 timeline-withdrawn.json
# shellcheck disable=SC2086 # key list
mdrop retry_rule_rerun_at_final_reads_15 openprs $M2_ALL tip
qrun retry_rule_rerun_at_final_reads_15 15 '^refused: withdrawn-needs-readmit'
no_mutation retry_rule_rerun_at_final_reads_15
# A failed attempt the handle cannot be tied to (two admissions, no receipt): escalate.
retry_world retry_unattributable_failure_20 hist "$WITHDRAWN, $(added 2026-12-11T04:46:00Z), $(removed 2026-12-11T04:50:00Z failed_checks github-merge-queue)"
qrun retry_unattributable_failure_20 20 '^indeterminate: the failed attempt cannot be tied to --retry-of' "${RETRY_ARGS[@]}"
# The history is read in full: a second failure on page 2 refuses the retry.
retry_world retry_history_later_page hist "$FAIL1"
d=$(mdir retry_history_later_page)
jq '.data.repository.pullRequest.timelineItems.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjQ="}' "$d/timeline.json" >"$d/timeline-p1.json"
jq ".data.repository.pullRequest.timelineItems.nodes = [$(added 2026-12-11T04:52:00Z), $(removed 2026-12-11T04:58:00Z failed_checks github-merge-queue)]" \
  "$d/timeline.json" >"$d/timeline-p2.json"
mresp retry_history_later_page tl.2 timeline-p1.json
madd retry_history_later_page tl.2p2 'api graphql *REMOVED_FROM_MERGE_QUEUE_EVENT*-F number=7 -f after=Y3Vyc29yOjQ=' timeline-p2.json
qrun retry_history_later_page 15 '^refused: second-failure' "${RETRY_ARGS[@]}"
retry_world retry_history_page_fails_20 hist "$FAIL1"
d=$(mdir retry_history_page_fails_20)
jq '.data.repository.pullRequest.timelineItems.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjQ="}' "$d/timeline.json" >"$d/timeline-p1.json"
mresp retry_history_page_fails_20 tl.2 timeline-p1.json
madd retry_history_page_fails_20 tl.2p2 'api graphql *REMOVED_FROM_MERGE_QUEUE_EVENT*-F number=7 -f after=Y3Vyc29yOjQ=' 500
qrun retry_history_page_fails_20 20 '^indeterminate: history unreadable' "${RETRY_ARGS[@]}"
qresult retry_history_page_fails_20 '.recovery == "resume"'
no_mutation retry_history_page_fails_20
# A blank later page is an incomplete read too (C-010): the history and the competing
# open-PR read each end 20 with nothing sent.
retry_world retry_history_blank_later_page_20 hist "$FAIL1"
d=$(mdir retry_history_blank_later_page_20)
jq '.data.repository.pullRequest.timelineItems.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjQ="}' "$d/timeline.json" >"$d/timeline-p1.json"
printf ' \n' >"$d/blank.json"
mresp retry_history_blank_later_page_20 tl.2 timeline-p1.json
madd retry_history_blank_later_page_20 tl.2p2 'api graphql *REMOVED_FROM_MERGE_QUEUE_EVENT*-F number=7 -f after=Y3Vyc29yOjQ=' blank.json
qrun retry_history_blank_later_page_20 20 '^indeterminate: history unreadable' "${RETRY_ARGS[@]}"
no_mutation retry_history_blank_later_page_20
qnew enqueue_open_prs_blank_later_page_20 final
printf ' \n' >"$(mdir enqueue_open_prs_blank_later_page_20)/blank.json"
mresp enqueue_open_prs_blank_later_page_20 openprs open-prs.json+next
madd enqueue_open_prs_blank_later_page_20 openprs2 'api repos/o/r/pulls?state=open&head=o%3Afeature&per_page=100&page=2' blank.json
# shellcheck disable=SC2086 # a key list
mdrop enqueue_open_prs_blank_later_page_20 $M2_ALL tip
qrun enqueue_open_prs_blank_later_page_20 20 '^indeterminate: '
no_mutation enqueue_open_prs_blank_later_page_20
# The new head's commit is backdated before the old head's failure: timeline order, not
# the commit date, decides what happened since the head became current.
qnew retry_backdated_commit_uses_timeline_order send
qtl retry_backdated_commit_uses_timeline_order timeline.json "[
  {__typename: \"PullRequestCommit\", commit: {oid: \"0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b\", committedDate: \"2026-12-11T04:10:00Z\"}},
  {__typename: \"ReadyForReviewEvent\", createdAt: \"2026-12-11T04:15:00Z\"},
  $(added 2026-12-11T04:16:00Z), $(removed 2026-12-11T04:25:00Z failed_checks github-merge-queue),
  {__typename: \"ConvertToDraftEvent\", createdAt: \"2026-12-11T04:28:00Z\"},
  {__typename: \"PullRequestCommit\", commit: {oid: \"$E_HEAD\", committedDate: \"2026-12-11T04:00:00Z\"}},
  {__typename: \"ReadyForReviewEvent\", createdAt: \"2026-12-11T04:36:05Z\"}]"
qrun retry_backdated_commit_uses_timeline_order 0 "$ok_handle"

# --- jump: the pre-jump snapshot and its bounded cleanup (decision 6 (b)) -------------
# Snapshot: entry A (PR 3) building at 7bcf… with run R1 on it; entry B (PR 4) not yet
# built, and run R2 on a commit no entry was read at.
R1=48700000101
R2=48700000102
A_OLD=7bcf4a0a24e119a0c027565496f3886da7e1b07d
jump_world() { # <name>
  local d
  qnew "$1" send jump
  d=$(mdir "$1")
  jq -c --arg a "$A_OLD" '{total_count: 2, workflow_runs: [
      (.id = 48700000101 | .head_sha = $a | .head_branch = "gh-readonly-queue/main/pr-3-1111111111111111111111111111111111111111"),
      (.id = 48700000102 | .head_sha = "5050505050505050505050505050505050505050" | .head_branch = "gh-readonly-queue/main/pr-4-1111111111111111111111111111111111111111")]}
    | .workflow_runs |= map(.status = "in_progress" | .conclusion = null)' "$eb/run.json" >"$d/mg-runs.json"
  jq --argjson id "$R1" --arg a "$A_OLD" '.id = $id | .head_sha = $a | .status = "in_progress" | .conclusion = null' "$eb/run.json" >"$d/run-r1.json"
  jq --argjson id "$R2" '.id = $id | .head_sha = "5050505050505050505050505050505050505050" | .status = "in_progress" | .conclusion = null' \
    "$eb/run.json" >"$d/run-r2.json"
  jq '.status = "completed" | .conclusion = "success"' "$d/run-r2.json" >"$d/run-r2-done.json"
  # A rebuilding (null), then rebuilt on the jumper's merge commit (another non-null commit).
  jq '.data.repository.mergeQueue.entries.nodes[0].headCommit = null' "$qb/queue.json" >"$d/queue-rebuilding.json"
  jq '.data.repository.mergeQueue.entries.nodes[0].headCommit = {oid: "94e9bda9000000000000000000000000000000aa"}
    | .data.repository.mergeQueue.entries.nodes[1].headCommit = {oid: "5151515151515151515151515151515151515151"}' \
    "$qb/queue.json" >"$d/queue-rebuilt.json"
  jq '.data.enqueuePullRequest.mergeQueueEntry.jump = true' "$qb/enqueued.json" >"$d/enqueued.json"
}
qrunread() { printf 'api repos/o/r/actions/runs/%s' "$1"; }
qcancel() { printf 'api -X POST repos/o/r/actions/runs/%s/cancel' "$1"; }

jump_world jump_cancels_only_proven_obsolete
madd jump_cancels_only_proven_obsolete c.queue1 "$(qkey queue | cut -f1)" queue-rebuilt.json
madd jump_cancels_only_proven_obsolete c.r1 "$(qrunread $R1)" run-r1.json
madd jump_cancels_only_proven_obsolete c.cancel1 "$(qcancel $R1)" 202
madd jump_cancels_only_proven_obsolete c.r2 "$(qrunread $R2)" run-r2.json
madd jump_cancels_only_proven_obsolete c.queue2 "$(qkey queue | cut -f1)" queue-rebuilt.json
madd jump_cancels_only_proven_obsolete c.r2b "$(qrunread $R2)" run-r2-done.json
qrun jump_cancels_only_proven_obsolete 0 "$ok_handle"
assert_calls jump_cancels_only_proven_obsolete "cancel" 1
assert_calls jump_cancels_only_proven_obsolete "$(qcancel $R1)\$" 1
assert_calls jump_cancels_only_proven_obsolete "-F jump=true\$" 1
assert_order jump_cancels_only_proven_obsolete 'status=queued' 'enqueuePullRequest'
assert_order jump_cancels_only_proven_obsolete 'enqueuePullRequest' 'cancel'
qresult jump_cancels_only_proven_obsolete ".exit == 0 and (.detail | test(\"cancelled $R1\")) and (.detail | test(\"left for the owner: none\"))"

# Ownership needs the PR in the run's ref too (decision 6): R1 runs on entry 0's old
# commit, but its ref names PR 5, not entry 0's PR 3, so the rebuilt entry proves nothing
# about it and it is never cancelled (it finishes on its own in round 2).
n=jump_cleanup_same_head_other_pr_not_cancelled
jump_world "$n"
mjq "$n" mg-runs.json '.workflow_runs[0].head_branch = "gh-readonly-queue/main/pr-5-1111111111111111111111111111111111111111"'
jq '.status = "completed" | .conclusion = "success"' "$(mdir "$n")/run-r1.json" >"$(mdir "$n")/run-r1-done.json"
madd "$n" c.queue1 "$(qkey queue | cut -f1)" queue-rebuilt.json
madd "$n" c.r1 "$(qrunread $R1)" run-r1.json
madd "$n" c.r2 "$(qrunread $R2)" run-r2-done.json
madd "$n" c.queue2 "$(qkey queue | cut -f1)" queue-rebuilt.json
madd "$n" c.r1b "$(qrunread $R1)" run-r1-done.json
qrun "$n" 0 "$ok_handle"
assert_calls "$n" 'cancel' 0
assert_calls "$n" '^sleep 120$' 1
qresult "$n" '.exit == 0 and (.detail | test("cancelled none")) and (.detail | test("left for the owner: none"))'

# Never proven obsolete within 30 minutes: 15 rounds (the bound is checked before each),
# 15 sleeps, R1 left for the owner.
jump_world enqueue_jump_cleanup_bounded
mjq enqueue_jump_cleanup_bounded mg-runs.json '.workflow_runs |= .[0:1] | .total_count = 1'
madd enqueue_jump_cleanup_bounded c.queue "$(qkey queue | cut -f1)" 'queue-rebuilding.json*15'
madd enqueue_jump_cleanup_bounded c.r1 "$(qrunread $R1)" 'run-r1.json*15'
qrun enqueue_jump_cleanup_bounded 0 "$ok_handle"
assert_calls enqueue_jump_cleanup_bounded '^sleep 120$' 15
assert_calls enqueue_jump_cleanup_bounded 'cancel' 0
qresult enqueue_jump_cleanup_bounded ".exit == 0 and .recovery == \"none\" and (.detail | test(\"left for the owner: $R1\$\"))"

# A cancel needs the run's status read as unfinished, and both group commits valid
# (40-hex), distinct and of the same entry (decision 6 (b); C-009): a run whose status is
# missing, malformed or unknown, or whose entry's new commit is malformed, stays pending
# to the 30-minute bound and is left for the owner, with no cancel POST. The run detail
# is classified inside jq to a fixed word, never through a $(...) that strips a trailing
# newline, and it must be the requested run's (verify 1: C-009, C-022).
for c in missing:'del(.status)' number:'.status = 7' unknown:'.status = "frozen"' \
  newline:'.status = "in_progress\n"' id-absent:'del(.id)' id-other:'.id = 48700000102'; do
  n=jump_cleanup_status_unreadable_no_cancel/${c%%:*}
  jump_world "$n"
  mjq "$n" mg-runs.json '.workflow_runs |= .[0:1] | .total_count = 1'
  mjq "$n" run-r1.json "${c#*:}"
  madd "$n" c.queue "$(qkey queue | cut -f1)" 'queue-rebuilt.json*15'
  madd "$n" c.r1 "$(qrunread $R1)" 'run-r1.json*15'
  qrun "$n" 0 "$ok_handle"
  assert_calls "$n" 'cancel' 0
  qresult "$n" ".exit == 0 and (.detail | test(\"left for the owner: $R1\$\"))"
done
for c in upper:'"94E9BDA9000000000000000000000000000000AA"' short:'"94e9bda9"' \
  newline:'"94e9bda9000000000000000000000000000000aa\n"'; do
  n=jump_cleanup_replacement_oid_malformed_no_cancel/${c%%:*}
  jump_world "$n"
  mjq "$n" mg-runs.json '.workflow_runs |= .[0:1] | .total_count = 1'
  mjq "$n" queue-rebuilt.json ".data.repository.mergeQueue.entries.nodes[0].headCommit.oid = ${c#*:}"
  madd "$n" c.queue "$(qkey queue | cut -f1)" 'queue-rebuilt.json*15'
  madd "$n" c.r1 "$(qrunread $R1)" 'run-r1.json*15'
  qrun "$n" 0 "$ok_handle"
  assert_calls "$n" 'cancel' 0
  qresult "$n" ".exit == 0 and (.detail | test(\"left for the owner: $R1\$\"))"
done

# The snapshot's group commit is checked inside jq too: one with a trailing newline proves
# no rebuild, even where the entry's current commit is a valid other SHA (verify 1).
n=jump_cleanup_snapshot_head_newline_no_cancel
jump_world "$n"
mjq "$n" mg-runs.json '.workflow_runs |= .[0:1] | .total_count = 1 | .workflow_runs[0].head_sha += "\n"'
madd "$n" c.queue "$(qkey queue | cut -f1)" 'queue-rebuilt.json*15'
madd "$n" c.r1 "$(qrunread $R1)" 'run-r1.json*15'
qrun "$n" 0 "$ok_handle"
assert_calls "$n" 'cancel' 0
qresult "$n" ".exit == 0 and (.detail | test(\"left for the owner: $R1\$\"))"

# Entry identity is part of the proof (verify 2): an entry ID that is empty or holds a
# space or control character fails the shared entry-ID predicate. In the snapshot's
# queue read it makes the snapshot unreadable (20, nothing sent); in the cleanup verdict,
# on both sides alike, it proves no rebuild (unfinished, no cancel). A valid ID still
# proves one (cancel).
for c in empty:'""' control:'"MQE_\u0001x"' space:'"MQE\u0020x"'; do
  n=jump_snapshot_entry_id_unreadable_20/${c%%:*}
  qnew "$n" snap jump
  mjq "$n" queue.json ".data.repository.mergeQueue.entries.nodes[0].id = ${c#*:}"
  mdrop "$n" mgruns mgqueued mgwaiting mgrequested mgpending
  qrun "$n" 20 '^indeterminate: jump snapshot unreadable \(queue-malformed\)$'
  no_mutation "$n"
done
cleanup_id_case() { # <case> <entry ID, JSON> <verdict>
  local f="$t/cleanup-ids/$1.json" live
  mkdir -p "$t/cleanup-ids"
  jq -n --argjson e "$2" --arg a "$A_OLD" \
    '{taken_at: "2026-12-11T04:40:00Z", entries: [{id: $e, head: $a, pr: 3}], runs: [{id: 9, head_sha: $a, pr: 3}]}' >"$f"
  live=$(jq -cn --argjson e "$2" '[{id: $e, head: "94e9bda9000000000000000000000000000000aa", pr: 3}]')
  run_scenario -s "jump_cleanup_entry_id_verdict/$1" 0 "^$3\$" -- \
    "jq -rn --argjson id 9 --slurpfile snap '$f' --argjson entries '$live' --arg body '{\"id\": 9, \"status\": \"in_progress\"}' \"\$MQ_CLEANUP_JQ\""
}
cleanup_id_case empty '""' unfinished
cleanup_id_case control '"MQE_\u0001x"' unfinished
cleanup_id_case space '"MQE x"' unfinished
cleanup_id_case valid '"MQE_lQDOWO_DNs8AAAABV9X3J84ABiX2zgTLiok"' cancel

# Killed after the first cleanup round: the resume finishes the cleanup from the persisted
# snapshot (no new snapshot read, no second mutation).
jump_world enqueue_jump_cleanup_interrupted_resumes_from_snapshot
mjq enqueue_jump_cleanup_interrupted_resumes_from_snapshot mg-runs.json '.workflow_runs |= .[0:1] | .total_count = 1'
madd enqueue_jump_cleanup_interrupted_resumes_from_snapshot c.queue1 "$(qkey queue | cut -f1)" queue-rebuilding.json
madd enqueue_jump_cleanup_interrupted_resumes_from_snapshot c.r1 "$(qrunread $R1)" 'run-r1.json*2'
madd enqueue_jump_cleanup_interrupted_resumes_from_snapshot c.queue2 "$(qkey queue | cut -f1)" queue-rebuilt.json
madd enqueue_jump_cleanup_interrupted_resumes_from_snapshot c.cancel "$(qcancel $R1)" 202
qstart enqueue_jump_cleanup_interrupted_resumes_from_snapshot
qstep -E MQ_TEST_KILL_AT=in-cleanup enqueue_jump_cleanup_interrupted_resumes_from_snapshot 137 '^$'
qstep enqueue_jump_cleanup_interrupted_resumes_from_snapshot 0 "$ok_handle"
scenario_end
one_mutation enqueue_jump_cleanup_interrupted_resumes_from_snapshot
assert_calls enqueue_jump_cleanup_interrupted_resumes_from_snapshot 'status=in_progress' 1
assert_calls enqueue_jump_cleanup_interrupted_resumes_from_snapshot "$(qcancel $R1)\$" 1
qresult enqueue_jump_cleanup_interrupted_resumes_from_snapshot ".exit == 0 and (.detail | test(\"cancelled $R1\"))"

# The 30-minute bound runs from the persisted start of the cleanup, and is checked before
# each round and immediately before each cancel POST (C-015): a replay a day later, and a
# round whose detail read outlasts the bound, send no late cancel. The run is left for
# the owner; the admission result stands.
n=jump_cleanup_replay_after_expiry_no_cancel
jump_world "$n"
mjq "$n" mg-runs.json '.workflow_runs |= .[0:1] | .total_count = 1'
madd "$n" c.queue1 "$(qkey queue | cut -f1)" queue-rebuilding.json
madd "$n" c.r1 "$(qrunread $R1)" run-r1.json
madd "$n" c.queue2 "$(qkey queue | cut -f1)" queue-rebuilt.json+optional
madd "$n" c.r1b "$(qrunread $R1)" run-r1.json+optional
madd "$n" c.cancel "$(qcancel $R1)" 202+optional
qstart "$n"
qstep -E MQ_TEST_KILL_AT=in-cleanup "$n" 137 '^$'
if [ -s "$sb/fake/clock" ]; then read -r v <"$sb/fake/clock"; else v=$default_now; fi
printf '%s\n' $((v + 86400)) >"$sb/fake/clock"
qstep "$n" 0 "$ok_handle"
scenario_end
assert_calls "$n" 'cancel' 0
qresult "$n" ".exit == 0 and (.detail | test(\"left for the owner: $R1\$\"))"
n=jump_cleanup_expiry_during_detail_read_no_cancel
jump_world "$n"
mjq "$n" mg-runs.json '.workflow_runs |= .[0:1] | .total_count = 1'
madd "$n" c.queue "$(qkey queue | cut -f1)" queue-rebuilt.json
madd "$n" c.r1 "$(qrunread $R1)" run-r1.json
madd "$n" c.cancel "$(qcancel $R1)" 202+optional
qstart "$n"
qspawn -E MQ_TEST_HOLD_AT=cleanup-after-read main "$n"
scenario_await cleanup-after-read
if [ -s "$sb/fake/clock" ]; then read -r v <"$sb/fake/clock"; else v=$default_now; fi
printf '%s\n' $((v + 1800)) >"$sb/fake/clock"
scenario_release cleanup-after-read
scenario_join main 0 "$ok_handle"
scenario_end
assert_calls "$n" 'cancel' 0
qresult "$n" ".exit == 0 and (.detail | test(\"left for the owner: $R1\$\"))"

# Snapshot ownership (decision 6): only merge_group runs of the target's queue refs, in
# every unfinished status. A run on another base's queue ref and one on a plain branch are
# not snapshotted (no cleanup read); R1 waiting is.
jump_world jump_snapshot_owns_target_queue_runs
d=$(mdir jump_snapshot_owns_target_queue_runs)
jq '.workflow_runs |= [.[1],
    (.[1] | .id = 48700000103 | .head_branch = "gh-readonly-queue/release/pr-5-1111111111111111111111111111111111111111"),
    (.[1] | .id = 48700000104 | .head_branch = "feature")] | .total_count = 3' "$d/mg-runs.json" >"$d/mg-in-progress.json"
jq --arg a "$A_OLD" '.workflow_runs |= [.[0] | .status = "waiting"] | .total_count = 1' "$d/mg-runs.json" >"$d/mg-waiting.json"
mresp jump_snapshot_owns_target_queue_runs mgruns mg-in-progress.json
mresp jump_snapshot_owns_target_queue_runs mgwaiting mg-waiting.json
madd jump_snapshot_owns_target_queue_runs c.queue1 "$(qkey queue | cut -f1)" queue-rebuilt.json
madd jump_snapshot_owns_target_queue_runs c.r1 "$(qrunread $R1)" run-r1.json
madd jump_snapshot_owns_target_queue_runs c.cancel1 "$(qcancel $R1)" 202
madd jump_snapshot_owns_target_queue_runs c.r2 "$(qrunread $R2)" run-r2-done.json
qrun jump_snapshot_owns_target_queue_runs 0 "$ok_handle"
assert_calls jump_snapshot_owns_target_queue_runs 'runs/4870000010[34]' 0
assert_calls jump_snapshot_owns_target_queue_runs "$(qcancel $R1)\$" 1
assert_calls jump_snapshot_owns_target_queue_runs 'status=(in_progress|queued|waiting|requested|pending)&' 5

# The unfinished-run reads are one read per status, not a snapshot: a run that a runner
# picks up (queued, then in_progress) between two reads is still listed, wherever the
# move falls. A world-model gh (a shell function ahead of the fake) answers each status
# read from the run's status at that read: queued through read K, in_progress after.
for k in 0 1 2 3 4 5; do
  run_scenario -s -E "MQ_T_MOVE_AFTER=$k" "unfinished_runs_queued_to_in_progress_listed/after-read-$k" 0 '^48700000301$' -- '
    reads=0
    gh() {
      local st=queued body="{\"total_count\": 0, \"workflow_runs\": []}"
      case "$*" in *"event=merge_group&status="*) ;; *) return 97 ;; esac
      reads=$((reads + 1))
      [ "$reads" -le "$MQ_T_MOVE_AFTER" ] || st=in_progress
      case "$*" in
        *"status=$st&"*)
          body="{\"total_count\": 1, \"workflow_runs\": [{\"id\": 48700000301, \"path\": \".github/workflows/ci.yml\",
            \"event\": \"merge_group\", \"status\": \"$st\", \"head_sha\": \"cccccccccccccccccccccccccccccccccccccccc\",
            \"head_branch\": \"gh-readonly-queue/main/pr-7-1111111111111111111111111111111111111111\"}]}"
          ;;
      esac
      printf "HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n%s\n" "$body"
    }
    mq_repo=o/r
    mq_unfinished_group_runs runs main || { echo "unreadable: $mq_read_detail"; exit 3; }
    jq -r ".[].id" <<<"$runs"'
  assert_out_lines "unfinished_runs_queued_to_in_progress_listed/after-read-$k" 1
done

# A cleanup fault (here an unreadable progress file left by an earlier run) never
# overwrites the admitted 0 result: the fault goes to the detail.
jump_world enqueue_jump_cleanup_fault_keeps_admitted_0
qstart enqueue_jump_cleanup_fault_keeps_admitted_0
qstep -E MQ_TEST_KILL_AT=after-result enqueue_jump_cleanup_fault_keeps_admitted_0 137 '^$'
printf 'not json\n' >"$(qintent_dir)/cleanup-$Q_OP.json"
qstep enqueue_jump_cleanup_fault_keeps_admitted_0 0 "$ok_handle"
scenario_end
one_mutation enqueue_jump_cleanup_fault_keeps_admitted_0
qresult enqueue_jump_cleanup_fault_keeps_admitted_0 '.exit == 0 and .outcome == "admitted" and .recovery == "none" and (.detail | test("jump cleanup failed: .*cleanup-.*unreadable"))'

# --- mq wait --------------------------------------------------------------------------
# Scenarios are generated at test time in $t/mode/<name>/ from testdata/mq/wait/ (and,
# for the merged path, the evidence group world: enew ... group). entry-live.json and
# entry-gone.json are wait's per-poll GraphQL read, node(id:) of the entry plus the PR:
# entry-live has the snapshots.jsonl live-entry fields; entry-gone carries the node(id:)
# NOT_FOUND error of an ended entry (the message is snapshots.jsonl's entry_node_errors;
# the type/path/locations fields are the GraphQL error shape, synthetic). timeline.json is
# a history page in pr-timelines.json's shape (PR 26: MergedEvent, ClosedEvent and Removed
# merged in one second; the PullRequestCommit item is synthetic). The world: PR 7 head
# abab… on main, entry MQE_…wai admitted 03:54:50 (the handle's enqueued_at), group commit
# cccc… (single parent 1111…, ref gh-readonly-queue/main/pr-7-1111…), its ci.yml
# merge_group run 48709354133 attempt 1 started 03:55:11, merged 03:59:35 with landed SHA
# cccc…. Every SHA and ID is synthetic. Each read is one keyed line in <dir>/keys, so a
# skipped read is an unconsumed line and an extra one an unexpected call.
wb="$data/wait"
W_HEAD=abababababababababababababababababababab
W_ENTRY=MQE_lQDOWO_DNs8AAAABV9wa1t4ABiX2zgTLwai
W_AT=2026-12-11T03:54:50Z
W_G=$E_HEAD
W_X=7bcf4a0a24e119a0c027565496f3886da7e1b07d
W_Z=5656565656565656565656565656565656565656
R_X=48700000201
wjson() { # <entry> <enqueued_at> <op>: a canonical handle payload for PR 7 at W_HEAD
  printf '{"v":1,"repo":"o/r","base":"main","pr":7,"head":"%s","entry":"%s","enqueued_at":"%s","op":"%s"}' \
    "$W_HEAD" "$1" "$2" "$3"
}
W_HANDLE=$(henc "$(wjson "$W_ENTRY" "$W_AT" "$Q_OP")")
hsha() { printf '%s' "$1" | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1; }
W_STATE_REL="home/.local/state/mq/v1/$(hsha o/r)/7/$W_HEAD"
wout() { printf '^%s %s$' "$1" "${2:-$W_HANDLE}"; } # <outcome> [handle]: the stdout line
wkey() { # <key>: the standard glob TAB response of one read
  case $1 in
    entry) printf 'api graphql *node(id:*-f entry=%s\tentry-live.json' "$W_ENTRY" ;;
    timeline) printf 'api graphql *REMOVED_FROM_MERGE_QUEUE_EVENT*-F number=7\ttimeline.json' ;;
    gruns) printf 'api repos/o/r/actions/runs?event=merge_group&head_sha=%s&per_page=100&page=1\tgroup-runs.json' "$W_G" ;;
    xruns) printf 'api repos/o/r/actions/runs?event=merge_group&head_sha=%s&per_page=100&page=1\tx-runs.json' "$W_X" ;;
    attempt1) printf 'api repos/o/r/actions/runs/%s/attempts/1\trun.json' "$E_RUN" ;;
    landed) printf 'api repos/o/r/compare/%s...main\tcompare.json' "$W_G" ;;
    *) harness_bug "wkey: unknown key $1" ;;
  esac
}
wglob() { wkey "$1" | cut -f1; }
wk() { printf '%s\t%s\n' "$2" "$(wkey "$3")" >>"$(mdir "$1")/keys"; } # <name> <label> <key>
wafter() { # <name> <after-label> <label> <glob> <response>: a keyed line right after another
  local d
  d=$(mdir "$1")
  awk -F'\t' -v a="$2" -v l="$3\t$4\t$5" '{ print } $1 == a { print l; hit = 1 } END { exit !hit }' "$d/keys" \
    >"$d/keys.tmp" || harness_bug "wafter: $1 has no key $2"
  mv "$d/keys.tmp" "$d/keys"
}
# wremoved <reason> <actor> [before]: a RemovedFromMergeQueueEvent (jq object text).
wremoved() {
  printf '{__typename: "RemovedFromMergeQueueEvent", createdAt: "2026-12-11T03:59:35Z", actor: {login: "%s"}, reason: "%s", beforeCommit: {oid: "%s"}}' \
    "$2" "$1" "${3:-$W_G}"
}
# wtl <name> <file> <jq array>: the base timeline with these nodes after the admission.
wtl() { jq ".data.repository.pullRequest.timelineItems.nodes |= (.[0:3] + $3)" "$wb/timeline.json" >"$(mdir "$1")/$2"; }
# wrun_on <file> <run-id> <sha> <status>: a runs list with one ci.yml merge_group run.
wrun_on() {
  jq --argjson id "$2" --arg s "$3" --arg st "$4" '.id = $id | .head_sha = $s | .status = $st
    | .conclusion = (if $st == "completed" then "cancelled" else null end) | {total_count: 1, workflow_runs: [.]}' \
    "$eb/run.json" >"$1"
}
# wnew <name> <ending>: one live read (the entry building on cccc…), one gone read, the
# history, then by ending:
#   merged       the verification reads: group runs, attempt 1, the evidence group world, ancestry
#   merged-bare  the merged history without verification reads
#   removed | withdrawn | closed | unknown | none    an unmerged ending (none: no removal),
#                the PR open (closed: CLOSED); removed, withdrawn and closed read the runs on
#                the attempt's group commit for decision 6 (a) cleanup (the run finished)
wnew() {
  local n=$1 d
  d=$(mdir "$n")
  if [ "$2" = merged ]; then
    enew "$n" group
  else
    [ ! -e "$d" ] || harness_bug "wnew: duplicate scenario $n"
    mkdir -p "$d"
    : >"$d/keys"
    cp "$eb/run.json" "$d/run.json"
    cp "$eb/compare.json" "$d/compare.json"
  fi
  cp "$wb"/* "$d/"
  jq '{total_count: 1, workflow_runs: [.]}' "$eb/run.json" >"$d/group-runs.json"
  wk "$n" e.live entry
  madd "$n" e.gone "$(wglob entry)" entry-gone.json
  wk "$n" tl timeline
  case $2 in
    merged) wk "$n" gruns gruns; wk "$n" attempt1 attempt1; wk "$n" landed landed ;;
    merged-bare) ;;
    removed | withdrawn | closed | unknown | none)
      mjq "$n" entry-gone.json '.data.repository.pullRequest.state = "OPEN" | .data.repository.pullRequest.mergeCommit = null'
      case $2 in
        removed) wtl "$n" timeline.json "[$(wremoved failed_checks github-merge-queue)]" ;;
        withdrawn) wtl "$n" timeline.json "[$(wremoved manual the-sarge)]" ;;
        closed)
          wtl "$n" timeline.json "[{__typename: \"ClosedEvent\", createdAt: \"2026-12-11T03:59:35Z\"}, $(wremoved manual github-merge-queue)]"
          mjq "$n" entry-gone.json '.data.repository.pullRequest.state = "CLOSED"'
          ;;
        unknown) wtl "$n" timeline.json "[$(wremoved status_check_timeout github-merge-queue)]" ;;
        none) wtl "$n" timeline.json '[]' ;;
      esac
      case $2 in removed | withdrawn | closed) wk "$n" c.g gruns ;; esac
      ;;
    *) harness_bug "wnew: unknown ending $2" ;;
  esac
  printf 'wait %s --result result.json\n' "$W_HANDLE" >"$d/args"
}
wrun() { # [-e stderr-regex] <name> <exit> <stdout-regex>
  local opts=() args=()
  while :; do
    case ${1:-} in
      -e) opts+=("$1" "$2"); shift 2 ;;
      *) break ;;
    esac
  done
  qrender "$1"
  read -r -a args <"$(mdir "$1")/args"
  run_scenario ${opts[@]+"${opts[@]}"} -d "$(mdir "$1")" "$1" "$2" "$3" -- "${args[@]}"
}
wstep() { # [-E N=V] [-e stderr-regex] <name> <exit> <stdout-regex> [handle]: one step, stored arguments
  local opts=() args=()
  while :; do
    case ${1:-} in
      -E | -e) opts+=("$1" "$2"); shift 2 ;;
      *) break ;;
    esac
  done
  read -r -a args <"$(mdir "$1")/args"
  if [ -n "${4:-}" ]; then args[1]=$4; fi
  scenario_run ${opts[@]+"${opts[@]}"} "$2" "$3" -- "${args[@]}"
}
wreceipt() { assert_json "$1" "$W_STATE_REL/receipt-$(hsha "${3:-$W_HANDLE}").json" "$2"; } # <name> <jq> [handle]
wno_outcome() { wreceipt "$1" '(.outcome // null) == null' "${2:-}"; }
no_cancel() { assert_calls "$1" '/cancel$' 0; }
no_file() { # <name> <file>: <file> (relative to the scenario's sandbox) was not written
  if [ -e "$t/s/$1/$2" ]; then not_ok "$1: wrote $2"; else ok "$1: no $2 written"; fi
}
wsleeps() { assert_calls "$1" '^sleep' "$2"; }

# Malformed handles: exit 2 before any path or remote call.
w_bad_handle() { # <case> <handle>
  local n="handle_malformed_2_no_calls/wait-$1"
  run_scenario -e '^mq: wait: ' "$n" 2 '^$' -- wait "$2"
  assert_calls "$n" '^gh ' 0
  if [ -e "$t/s/$n/home/.local/state/mq" ]; then not_ok "$n: wrote state"; else ok "$n: no state written"; fi
}
w_payload=$(wjson "$W_ENTRY" "$W_AT" "$Q_OP")
w_bad_handle version "mq2.${W_HANDLE#mq1.}"
w_bad_handle schema "$(henc "${w_payload%\}},\"extra\":1}")"
w_bad_handle pr "$(henc "${w_payload/\"pr\":7/\"pr\":-7}")"
w_bad_handle head "$(henc "${w_payload/$W_HEAD/abab}")"
w_bad_handle op "$(henc "${w_payload/$Q_OP/op-1}")"
# A base with the parser's field separator (U+001F) or a newline would shift the parsed
# fields: no plausible branch name has a control character (C-005).
w_bad_handle base-separator "$(henc "${w_payload/\"base\":\"main\"/\"base\":\"ma\\u001fin\"}")"
w_bad_handle base-newline "$(henc "${w_payload/\"base\":\"main\"/\"base\":\"ma\\nin\"}")"
# A field ending in a newline passes no anchored check: Oniguruma's $ matches before a
# final newline, so every jq regex anchors with \A…\z (verify 1).
w_bad_handle head-newline "$(henc "${w_payload/$W_HEAD/$W_HEAD\\n}")"
w_bad_handle repo-newline "$(henc "${w_payload/\"repo\":\"o\/r\"/\"repo\":\"o/r\\n\"}")"
w_bad_handle enqueued-at-newline "$(henc "${w_payload/$W_AT/$W_AT\\n}")"
w_bad_handle op-newline "$(henc "${w_payload/$Q_OP/$Q_OP\\n}")"
# The entry passes the shared entry-ID predicate: no space or control character (verify 2).
w_bad_handle entry-space "$(henc "${w_payload/$W_ENTRY/MQE x}")"
w_bad_handle entry-empty "$(henc "${w_payload/$W_ENTRY/}")"
w_bad_handle missing ''
run_scenario -e '^mq: wait: unknown option --frob' wait_usage_unknown_option 2 '^$' -- wait "$W_HANDLE" --frob
run_scenario -e '^mq: wait: --result: no such directory' wait_usage_result_dir 2 '^$' -- wait "$W_HANDLE" --result nodir/r.json

# The verified merge: the entry builds on cccc…, then ends merged; the credited run's
# attempt 1 (the only one) started before the merge, evidence verifies it, and the landed
# commit is on main.
wnew wait_merged_verified merged
wrun wait_merged_verified 0 "$(wout merged)"
assert_out_lines wait_merged_verified 1
wsleeps wait_merged_verified 1
no_cancel wait_merged_verified
assert_calls wait_merged_verified "evidence|attempts/1$" 2
wreceipt wait_merged_verified ".outcome == \"merged\" and .group_sha == \"$W_G\" and .group_commits == [\"$W_G\"]
  and .landed_sha == \"$W_G\" and .group_base == \"$E_BASE\" and .run_id == $E_RUN and .run_attempt == 1
  and .entry == \"$W_ENTRY\" and .certified_head == \"$W_HEAD\" and .pr == 7 and .op == \"$Q_OP\" and .position == 1"
# The order of the proof: the history, the run and its attempts, evidence, then ancestry.
assert_order wait_merged_verified 'REMOVED_FROM_MERGE_QUEUE_EVENT' "head_sha=$W_G"
assert_order wait_merged_verified "head_sha=$W_G" 'git/trees'
assert_order wait_merged_verified 'attempts/1/jobs' "compare/$W_G\\.\\.\\.main"

wnew wait_result_file_written merged
wrun wait_result_file_written 0 "$(wout merged)"
assert_json wait_result_file_written cwd/result.json "keys == ([\"v\",\"command\",\"op\",\"exit\",\"outcome\",\"recovery\",\"handle\",\"position\",\"detail\",\"host\",\"pid\",\"at\"] | sort)
  and .v == 1 and .command == \"wait\" and .op == \"$Q_OP\" and .exit == 0 and .outcome == \"merged\"
  and .recovery == \"none\" and .handle == \"$W_HANDLE\" and .position == 1 and (.detail | test(\"run $E_RUN\"))
  and (.host | type == \"string\" and length > 0) and (.pid | type) == \"number\" and (.at | test(\"^[0-9-]{10}T[0-9:]{8}Z$\"))"

# A recorded outcome is returned again without any read and without changing the receipt.
wnew wait_resolved_returns_recorded merged
qstart wait_resolved_returns_recorded
wstep wait_resolved_returns_recorded 0 "$(wout merged)"
cp "$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json" "$sb/receipt.before" 2>/dev/null || problem "no receipt after the first wait"
rm -f "$sb/cwd/result.json"
wstep wait_resolved_returns_recorded 0 "$(wout merged)"
cmp -s "$sb/receipt.before" "$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json" || problem "the receipt changed on the second wait"
scenario_end
assert_calls wait_resolved_returns_recorded "node\\(id:" 2
assert_json wait_resolved_returns_recorded cwd/result.json '.exit == 0 and .outcome == "merged" and (.detail | test("recorded"))'

# Unmerged endings (decision 3).
wnew wait_withdrawn_16 withdrawn
wrun wait_withdrawn_16 16 "$(wout withdrawn)"
qresult wait_withdrawn_16 '.exit == 16 and .outcome == "withdrawn" and .recovery == "escalate"'
wreceipt wait_withdrawn_16 ".outcome == \"withdrawn\" and .group_sha == \"$W_G\""
no_cancel wait_withdrawn_16
wnew wait_unknown_reason_20 unknown
wrun -e 'status_check_timeout' wait_unknown_reason_20 20 "$(wout indeterminate)"
qresult wait_unknown_reason_20 '.exit == 20 and .recovery == "escalate" and (.detail | test("status_check_timeout"))'
wno_outcome wait_unknown_reason_20
# A manual removal by the queue with no ClosedEvent before it: escalate.
wnew wait_manual_by_queue_not_closed_20 unknown
wtl wait_manual_by_queue_not_closed_20 timeline.json "[$(wremoved manual github-merge-queue)]"
wrun wait_manual_by_queue_not_closed_20 20 "$(wout indeterminate)"
qresult wait_manual_by_queue_not_closed_20 '.recovery == "escalate"'
# A manual removal with a null actor is no person's withdrawal: decision 3's "manual
# otherwise", 20 escalate (never 16).
wnew wait_manual_null_actor_20 unknown
wtl wait_manual_null_actor_20 timeline.json "[$(wremoved manual x | sed 's/actor: {login: "x"}/actor: null/')]"
wrun wait_manual_null_actor_20 20 "$(wout indeterminate)"
qresult wait_manual_null_actor_20 '.recovery == "escalate"'
wno_outcome wait_manual_null_actor_20
# failed_checks by anyone but the queue is not decision 3's 10.
wnew wait_failed_checks_by_user_20 unknown
wtl wait_failed_checks_by_user_20 timeline.json "[$(wremoved failed_checks the-sarge)]"
wrun wait_failed_checks_by_user_20 20 "$(wout indeterminate)"

# Closed: the run on the attempt's group commit is still running (Q5) and is cancelled.
wnew wait_closed_11_cancels_surviving closed
wrun_on "$(mdir wait_closed_11_cancels_surviving)/group-runs.json" "$E_RUN" "$W_G" in_progress
madd wait_closed_11_cancels_surviving c.cancel "$(qcancel $E_RUN)" 202
wrun wait_closed_11_cancels_surviving 11 "$(wout closed)"
assert_calls wait_closed_11_cancels_surviving "$(qcancel $E_RUN)\$" 1
qresult wait_closed_11_cancels_surviving '.exit == 11 and .outcome == "closed" and .recovery == "none"'
wreceipt wait_closed_11_cancels_surviving ".outcome == \"closed\" and .cancelled_runs == [$E_RUN]"

# A cancel failure is logged on its own line and the outcome stands.
wnew wait_cancel_failure_keeps_outcome removed
wrun_on "$(mdir wait_cancel_failure_keeps_outcome)/group-runs.json" "$E_RUN" "$W_G" in_progress
madd wait_cancel_failure_keeps_outcome c.cancel "$(qcancel $E_RUN)" 500
wrun -e "^mq: wait: cancelling run $E_RUN failed" wait_cancel_failure_keeps_outcome 10 "$(wout removed)"
qresult wait_cancel_failure_keeps_outcome '.exit == 10 and .outcome == "removed" and .recovery == "new-op"'
wreceipt wait_cancel_failure_keeps_outcome '.outcome == "removed"'
# A cleanup-time fault that ends the cleanup (here the receipt write that records the
# cancel, made to fail) is logged; the recorded outcome stands (10, not 2).
n=wait_cleanup_receipt_write_failure_keeps_outcome
wnew "$n" removed
wrun_on "$(mdir "$n")/group-runs.json" "$E_RUN" "$W_G" in_progress
madd "$n" c.cancel "$(qcancel $E_RUN)" 202
qrender "$n"
run_scenario -s -d "$(mdir "$n")" -e 'cleanup failed \(exit 2\); the recorded outcome stands' "$n" 10 "$(wout removed)" -- '
  eval "$(declare -f mq_write_json | sed "1s/^mq_write_json /mq_write_json_real /")"
  mq_write_json() {
    case $2 in *cancelled_runs*) die 2 "wait: cannot write the receipt (test)" ;; esac
    mq_write_json_real "$@"
  }
  main wait '"$W_HANDLE"' --result result.json'
assert_calls "$n" "$(qcancel $E_RUN)\$" 1
qresult "$n" '.exit == 10 and .outcome == "removed" and .recovery == "new-op"'
wreceipt "$n" '.outcome == "removed"'

# Head pushed while the attempt is unresolved (gone, no removal yet): the defensive 12,
# and nothing is cancelled: an entry gone without its removal is no proven unmerged end
# (it is also rule loss's signature), so decision 6 grants no cancellation.
wnew wait_head_pushed_12 none
mjq wait_head_pushed_12 entry-gone.json ".data.repository.pullRequest.headRefOid = \"$W_Z\""
wrun_on "$(mdir wait_head_pushed_12)/group-runs.json" "$E_RUN" "$W_G" in_progress
wrun wait_head_pushed_12 12 "$(wout superseded)"
qresult wait_head_pushed_12 ".exit == 12 and .outcome == \"superseded\" and .recovery == \"new-op\" and (.detail | test(\"$W_Z\"))"
no_cancel wait_head_pushed_12
assert_calls wait_head_pushed_12 'actions/runs' 0
# On a live entry: 12 without cleanup (the entry has not ended).
wnew wait_head_pushed_live_12 none
mdrop wait_head_pushed_live_12 e.gone tl
mjq wait_head_pushed_live_12 entry-live.json ".data.repository.pullRequest.headRefOid = \"$W_Z\""
wrun wait_head_pushed_live_12 12 "$(wout superseded)"
no_cancel wait_head_pushed_live_12

# The wait reads no mode: three live polls, then the removal.
wnew wait_mode_change_keeps_following removed
mresp wait_mode_change_keeps_following e.live 'entry-live.json*3'
wrun wait_mode_change_keeps_following 10 "$(wout removed)"
assert_calls wait_mode_change_keeps_following 'rules/branches|actions/variables|api repos/o/r$|branches/main' 0
assert_calls wait_mode_change_keeps_following '^sleep 120$' 3

# Decision 6 (b): the live entry read on 7bcf… and later on cccc… makes the run on 7bcf…
# obsolete; it is cancelled once, and the merge on cccc… is verified.
wnew wait_live_rebuild_cancels_old_run merged
d=$(mdir wait_live_rebuild_cancels_old_run)
jq --arg x "$W_X" '.data.node.headCommit.oid = $x' "$wb/entry-live.json" >"$d/entry-live-x.json"
mresp wait_live_rebuild_cancels_old_run e.live entry-live-x.json
wafter wait_live_rebuild_cancels_old_run e.live e.live2 "$(wglob entry)" entry-live.json
wrun_on "$d/x-runs.json" "$R_X" "$W_X" in_progress
wk wait_live_rebuild_cancels_old_run c.x xruns
madd wait_live_rebuild_cancels_old_run c.cancel "$(qcancel $R_X)" 202
wrun wait_live_rebuild_cancels_old_run 0 "$(wout merged)"
assert_calls wait_live_rebuild_cancels_old_run "/cancel\$" 1
assert_calls wait_live_rebuild_cancels_old_run "$(qcancel $R_X)\$" 1
wreceipt wait_live_rebuild_cancels_old_run ".group_commits == [\"$W_X\", \"$W_G\"] and .group_sha == \"$W_G\" and .cancelled_runs == [$R_X]"

# Every page of the group runs: the ci.yml run is on page 2 (page 1 holds dup.yml's).
wnew wait_run_later_page merged
d=$(mdir wait_run_later_page)
jq '.workflow_runs[0] |= (.id = 48709354999 | .path = ".github/workflows/dup.yml" | .name = "dup")' "$d/group-runs.json" >"$d/group-runs-p1.json"
mresp wait_run_later_page gruns 'group-runs-p1.json+next'
madd wait_run_later_page gruns.p2 "api repos/o/r/actions/runs?event=merge_group&head_sha=$W_G&per_page=100&page=2" group-runs.json
wrun wait_run_later_page 0 "$(wout merged)"
wreceipt wait_run_later_page ".run_id == $E_RUN"

# A failed runs page: the rebuild cleanup cancels nothing (its list is incomplete) and the
# merge cannot be credited; after 30 minutes without a complete read, 20 resume.
wnew wait_run_page_fails_20_no_cancel merged-bare
d=$(mdir wait_run_page_fails_20_no_cancel)
jq --arg x "$W_X" '.data.node.headCommit.oid = $x' "$wb/entry-live.json" >"$d/entry-live-x.json"
mresp wait_run_page_fails_20_no_cancel e.live entry-live-x.json
wafter wait_run_page_fails_20_no_cancel e.live e.live2 "$(wglob entry)" entry-live.json
wrun_on "$d/x-runs.json" "$R_X" "$W_X" in_progress
madd wait_run_page_fails_20_no_cancel c.x "$(wglob xruns)" 'x-runs.json+next'
madd wait_run_page_fails_20_no_cancel c.x2 "api repos/o/r/actions/runs?event=merge_group&head_sha=$W_X&per_page=100&page=2" 500
mresp wait_run_page_fails_20_no_cancel e.gone 'entry-gone.json*6'
mresp wait_run_page_fails_20_no_cancel tl 'timeline.json*6'
madd wait_run_page_fails_20_no_cancel gruns "$(wglob gruns)" 'group-runs.json+next*6'
madd wait_run_page_fails_20_no_cancel gruns.p2 "api repos/o/r/actions/runs?event=merge_group&head_sha=$W_G&per_page=100&page=2" '500*6'
wrun -e "^mq: wait: .*runs on $W_X" wait_run_page_fails_20_no_cancel 20 "$(wout indeterminate)"
no_cancel wait_run_page_fails_20_no_cancel
qresult wait_run_page_fails_20_no_cancel '.exit == 20 and .recovery == "resume" and (.detail | test("30 minutes"))'
wno_outcome wait_run_page_fails_20_no_cancel

# Read failures back off 120, 240, 480, 600, 600 s.
wnew wait_backoff_caps_600 removed
wafter wait_backoff_caps_600 e.live e.fail "$(wglob entry)" '500*5'
wrun wait_backoff_caps_600 10 "$(wout removed)"
assert_calls wait_backoff_caps_600 '^sleep 120$' 2
assert_calls wait_backoff_caps_600 '^sleep 240$' 1
assert_calls wait_backoff_caps_600 '^sleep 480$' 1
assert_calls wait_backoff_caps_600 '^sleep 600$' 2
assert_calls wait_backoff_caps_600 '^sleep ([0-9]+)$' 6
assert_calls wait_backoff_caps_600 '^sleep (6[0-9][1-9]|[7-9][0-9][0-9]|[0-9]{4,})$' 0

# A complete read resets the backoff: fail, fail, live, fail sleeps 120, 240, then 120 again.
wnew wait_backoff_resets_after_complete_read removed
wafter wait_backoff_resets_after_complete_read e.live e.fail "$(wglob entry)" '500*2'
wafter wait_backoff_resets_after_complete_read e.fail e.live2 "$(wglob entry)" entry-live.json
wafter wait_backoff_resets_after_complete_read e.live2 e.fail2 "$(wglob entry)" 500
wrun wait_backoff_resets_after_complete_read 10 "$(wout removed)"
w_sleeps=$(grep -E '^sleep' "$t/s/wait_backoff_resets_after_complete_read/calls.log" | tr '\n' ' ')
if [ "$w_sleeps" = 'sleep 120 sleep 120 sleep 240 sleep 120 sleep 120 ' ]; then
  ok "wait_backoff_resets_after_complete_read: sleeps $w_sleeps"
else
  not_ok "wait_backoff_resets_after_complete_read: sleeps $w_sleeps, want 120 120 240 120 120"
fi

# 30 minutes without a successful read: 20 resume (six reads: 0, 120, 360, 840, 1440, 2040 s).
scenario_start wait_outage_30_min_20 "$(mdir wait_outage_30_min_20)"
mkdir -p "$(mdir wait_outage_30_min_20)"
printf '%s 500*6\n' "$(wglob entry)" >"$(mdir wait_outage_30_min_20)/calls"
scenario_run 20 "$(wout indeterminate)" -- wait "$W_HANDLE" --result result.json
scenario_end
assert_calls wait_outage_30_min_20 '^sleep' 5
qresult wait_outage_30_min_20 '.exit == 20 and .outcome == "indeterminate" and .recovery == "resume" and (.detail | test("no complete read for 30 minutes"))'

# The same outage, then a resume with readable state: no group commit was ever recorded, so
# the one admission since the head became current (after the handle's enqueued_at) is this
# attempt's, and its failed_checks removal is the outcome.
wnew wait_outage_recovery_resume removed
mresp wait_outage_recovery_resume e.live '500*6'
qstart wait_outage_recovery_resume
wstep wait_outage_recovery_resume 20 "$(wout indeterminate)"
wstep wait_outage_recovery_resume 10 "$(wout removed)"
scenario_end
wreceipt wait_outage_recovery_resume ".outcome == \"removed\" and .group_sha == \"$W_G\" and (.group_commits // []) == []"

# Evidence unreadable (20) keeps polling to the cutoff (20 resume); the resume verifies.
wnew wait_merged_evidence_outage_then_recovers merged
d=$(mdir wait_merged_evidence_outage_then_recovers)
mresp wait_merged_evidence_outage_then_recovers e.gone 'entry-gone.json*7'
mresp wait_merged_evidence_outage_then_recovers tl 'timeline.json*7'
mresp wait_merged_evidence_outage_then_recovers gruns 'group-runs.json*7'
mresp wait_merged_evidence_outage_then_recovers attempt1 'run.json*7'
mresp wait_merged_evidence_outage_then_recovers run 'run.json*7'
mresp wait_merged_evidence_outage_then_recovers hcommit '500*6'
madd wait_merged_evidence_outage_then_recovers hcommit2 "api repos/o/r/commits/$E_HEAD" commit-head.json
qstart wait_merged_evidence_outage_then_recovers
wstep wait_merged_evidence_outage_then_recovers 20 "$(wout indeterminate)"
assert_json wait_merged_evidence_outage_then_recovers cwd/result.json '.exit == 20 and .recovery == "resume" and (.detail | test("commit-"))'
wstep wait_merged_evidence_outage_then_recovers 0 "$(wout merged)"
scenario_end
wreceipt wait_merged_evidence_outage_then_recovers '.outcome == "merged"'

# Decision 10: a re-run attempt started after the merge is ignored; attempt 1 is credited.
wnew wait_credited_attempt_kept_after_rerun merged
d=$(mdir wait_credited_attempt_kept_after_rerun)
mjq wait_credited_attempt_kept_after_rerun group-runs.json '.workflow_runs[0].run_attempt = 2'
jq '.run_attempt = 2 | .run_started_at = "2026-12-11T04:10:00Z" | .url = "https://api.github.com/repos/o/r/actions/runs/48709354133/attempts/2"' \
  "$eb/run.json" >"$d/attempt-2.json"
madd wait_credited_attempt_kept_after_rerun attempt2 "api repos/o/r/actions/runs/$E_RUN/attempts/2" attempt-2.json
wrun wait_credited_attempt_kept_after_rerun 0 "$(wout merged)"
wreceipt wait_credited_attempt_kept_after_rerun ".run_attempt == 1 and .run_id == $E_RUN"
# A re-run attempt started before the merge: the merge cannot be credited to one attempt.
wnew wait_pre_merge_rerun_13 merged-bare
d=$(mdir wait_pre_merge_rerun_13)
mjq wait_pre_merge_rerun_13 group-runs.json '.workflow_runs[0].run_attempt = 2'
jq '.run_attempt = 2 | .run_started_at = "2026-12-11T03:58:00Z"' "$eb/run.json" >"$d/attempt-2.json"
wk wait_pre_merge_rerun_13 gruns gruns
wk wait_pre_merge_rerun_13 attempt1 attempt1
madd wait_pre_merge_rerun_13 attempt2 "api repos/o/r/actions/runs/$E_RUN/attempts/2" attempt-2.json
wrun -e 'attempt 2 started' wait_pre_merge_rerun_13 13 "$(wout merged-unverified)"
qresult wait_pre_merge_rerun_13 '.exit == 13 and .outcome == "merged-unverified" and .recovery == "escalate"'
wreceipt wait_pre_merge_rerun_13 '.outcome == "merged-unverified"'

# Evidence 15 (every lane ran only its Placeholder): 13.
wnew wait_merged_placeholder_only_13 merged
mjq wait_merged_placeholder_only_13 jobs.json \
  '.jobs |= map(.steps |= map(if .name == "Placeholder" then .conclusion = "success" elif .name == "Task" then .conclusion = "skipped" else . end))'
mdrop wait_merged_placeholder_only_13 landed
wrun -e 'Placeholder success, want skipped' wait_merged_placeholder_only_13 13 "$(wout merged-unverified)"
qresult wait_merged_placeholder_only_13 '.exit == 13 and (.detail | test("evidence"))'

# Decision 11: the merge rests only on required jobs complete by the merge time (the
# MergedEvent at 03:59:35). One completed a second later: 13, no verified receipt; at the
# merge time exactly it counts (C-003).
wnew wait_merged_late_required_job_13 merged
mjq wait_merged_late_required_job_13 jobs.json "$(ejob ci-desktop-web '.completed_at = "2026-12-11T03:59:36Z"')"
mdrop wait_merged_late_required_job_13 landed
wrun -e 'completed at 2026-12-11T03:59:36Z, after the merge at 2026-12-11T03:59:35Z' wait_merged_late_required_job_13 13 \
  "$(wout merged-unverified)"
wreceipt wait_merged_late_required_job_13 '.outcome == "merged-unverified"'
wnew wait_merged_required_job_at_merge_time_ok merged
mjq wait_merged_required_job_at_merge_time_ok jobs.json "$(ejob ci-desktop-web '.completed_at = "2026-12-11T03:59:35Z"')"
wrun wait_merged_required_job_at_merge_time_ok 0 "$(wout merged)"
wreceipt wait_merged_required_job_at_merge_time_ok '.outcome == "merged"'
# An impossible completion date (month 13; February 31, which fromdate would normalize to
# March 3) is unreadable: the evidence stays pending, wait polls to the read cutoff and
# ends 20 resume, neither an internal error (2) nor a credited merge (verify 1).
for c in month-13:2026-13-11T03:59:30Z feb-31:2026-02-31T03:59:30Z; do
  n=wait_merged_required_job_date_unreadable_20/${c%%:*}
  wnew "$n" merged
  mjq "$n" jobs.json "$(ejob ci-desktop-web ".completed_at = \"${c#*:}\"")"
  mdrop "$n" landed
  awk -F'\t' -v OFS='\t' '$3 !~ /\*/ { $3 = $3 "+optional*8" } { print }' "$(mdir "$n")/keys" >"$(mdir "$n")/keys.tmp"
  mv "$(mdir "$n")/keys.tmp" "$(mdir "$n")/keys"
  wrun "$n" 20 "$(wout indeterminate)"
  qresult "$n" '.recovery == "resume" and (.detail | test("completion time .* unreadable"))'
  wno_outcome "$n"
done

# The merged event names another commit than the attempt's removal: 13.
wnew wait_merged_wrong_sha_13 merged-bare
d=$(mdir wait_merged_wrong_sha_13)
mjq wait_merged_wrong_sha_13 timeline.json ".data.repository.pullRequest.timelineItems.nodes |= map(if .__typename == \"MergedEvent\" then .commit.oid = \"$W_Z\" else . end)"
mjq wait_merged_wrong_sha_13 entry-gone.json ".data.repository.pullRequest.mergeCommit.oid = \"$W_Z\""
wrun wait_merged_wrong_sha_13 13 "$(wout merged-unverified)"
qresult wait_merged_wrong_sha_13 ".exit == 13 and (.detail | test(\"$W_Z\"))"
# The group commit (merged event and removal) differs from the PR's merge commit: 13.
wnew wait_group_sha_differs_from_landed_13 merged-bare
mjq wait_group_sha_differs_from_landed_13 entry-gone.json ".data.repository.pullRequest.mergeCommit.oid = \"$W_Z\""
wrun wait_group_sha_differs_from_landed_13 13 "$(wout merged-unverified)"
qresult wait_group_sha_differs_from_landed_13 ".exit == 13 and (.detail | test(\"landed $W_Z\"))"
wreceipt wait_group_sha_differs_from_landed_13 ".outcome == \"merged-unverified\" and .landed_sha == \"$W_Z\" and .group_sha == \"$W_G\""
# The landed commit is not reachable from main: 13.
wnew wait_landed_not_on_target_13 merged
mjq wait_landed_not_on_target_13 compare.json '.status = "diverged"'
wrun wait_landed_not_on_target_13 13 "$(wout merged-unverified)"

# A merged removal whose MergedEvent is not published yet is merged evidence still
# incomplete (decision 3): it keeps polling and ends 20 resume at the read cutoff.
wnew wait_merged_event_missing_20_resume merged-bare
mjq wait_merged_event_missing_20_resume timeline.json '.data.repository.pullRequest.timelineItems.nodes |= map(select(.__typename != "MergedEvent"))'
mresp wait_merged_event_missing_20_resume e.gone 'entry-gone.json*6'
mresp wait_merged_event_missing_20_resume tl 'timeline.json*6'
wrun wait_merged_event_missing_20_resume 20 "$(wout indeterminate)"
qresult wait_merged_event_missing_20_resume '.recovery == "resume" and (.detail | test("without a merged event"))'
wno_outcome wait_merged_event_missing_20_resume

# M3: a run_attempt that is not a whole number of at least 1 makes the runs list
# unreadable, never shorter: the merge is not credited; 20 resume at the read cutoff.
wnew wait_run_attempt_zero_unreadable merged-bare
mjq wait_run_attempt_zero_unreadable group-runs.json '.workflow_runs[0].run_attempt = 0'
mresp wait_run_attempt_zero_unreadable e.gone 'entry-gone.json*6'
mresp wait_run_attempt_zero_unreadable tl 'timeline.json*6'
madd wait_run_attempt_zero_unreadable gruns "$(wglob gruns)" 'group-runs.json*6'
wrun wait_run_attempt_zero_unreadable 20 "$(wout indeterminate)"
qresult wait_run_attempt_zero_unreadable '.recovery == "resume"'
wno_outcome wait_run_attempt_zero_unreadable

# A complete runs read lists no ci.yml merge_group run of this PR's queue ref on the group
# commit: polled once more (the list can lag), then 13; never an endless 20 resume.
wnew wait_merged_no_group_run_13 merged-bare
jq '{total_count: 0, workflow_runs: []}' -n >"$(mdir wait_merged_no_group_run_13)/group-runs-empty.json"
mresp wait_merged_no_group_run_13 e.gone 'entry-gone.json*2'
mresp wait_merged_no_group_run_13 tl 'timeline.json*2'
madd wait_merged_no_group_run_13 gruns "$(wglob gruns)" 'group-runs-empty.json*2'
wrun -e "no ci.yml merge_group run" wait_merged_no_group_run_13 13 "$(wout merged-unverified)"
qresult wait_merged_no_group_run_13 '.exit == 13 and .recovery == "escalate" and (.detail | test("two complete reads"))'
wreceipt wait_merged_no_group_run_13 '.outcome == "merged-unverified"'
wsleeps wait_merged_no_group_run_13 2

# Q12: same head, entry A dequeued (manual by the-sarge, on 7bcf…), entry B merged (cccc…).
# Each handle gets its own attempt's outcome; A's handle on a host without its receipt
# escalates (two admissions since the head became current).
A_ENTRY=MQE_lQDOWO_DNs8AAAABV9aaaa4ABiX2zgTLAAA
A_HANDLE=$(henc "$(wjson "$A_ENTRY" 2026-12-11T03:50:10Z "$Q_OP2")")
wnew wait_A_removed_B_merged_same_head merged
d=$(mdir wait_A_removed_B_merged_same_head)
jq --arg a "$W_X" '.data.repository.pullRequest.timelineItems.nodes |= (.[0:2] + [
    {__typename: "AddedToMergeQueueEvent", createdAt: "2026-12-11T03:50:10Z", actor: {login: "the-sarge"}, enqueuer: {login: "the-sarge"}},
    {__typename: "RemovedFromMergeQueueEvent", createdAt: "2026-12-11T03:51:00Z", actor: {login: "the-sarge"}, reason: "manual", beforeCommit: {oid: $a}}]
    + .[2:])' "$wb/timeline.json" >"$d/timeline.json"
jq --arg a "$A_ENTRY" --arg x "$W_X" '.data.node.id = $a | .data.node.headCommit.oid = $x | .data.node.position = 1' "$wb/entry-live.json" >"$d/a-live.json"
jq --arg a "$A_ENTRY" '.errors[0].message = "Could not resolve to a node with the global id of '"'"'\($a)'"'"'."
  | .data.repository.pullRequest |= (.state = "OPEN" | .mergeCommit = null)' "$wb/entry-gone.json" >"$d/a-gone.json"
wrun_on "$d/x-runs.json" "$R_X" "$W_X" completed
{
  printf 'a.live\tapi graphql *node(id:*-f entry=%s\ta-live.json\n' "$A_ENTRY"
  printf 'a.gone\tapi graphql *node(id:*-f entry=%s\ta-gone.json*2\n' "$A_ENTRY"
  printf 'a.tl\t%s\ttimeline.json*2\n' "$(wglob timeline)"
  printf 'a.x\t%s\tx-runs.json\n' "$(wglob xruns)"
} >"$d/keys.a"
cat "$d/keys.a" "$d/keys" >"$d/keys.tmp" && mv "$d/keys.tmp" "$d/keys"
qstart wait_A_removed_B_merged_same_head
wstep wait_A_removed_B_merged_same_head 16 "$(wout withdrawn "$A_HANDLE")" "$A_HANDLE"
wstep wait_A_removed_B_merged_same_head 0 "$(wout merged)"
wstep -E XDG_STATE_HOME="$sb/host2" -e 'admissions' wait_A_removed_B_merged_same_head 20 "$(wout indeterminate "$A_HANDLE")" "$A_HANDLE"
scenario_end
wreceipt wait_A_removed_B_merged_same_head ".outcome == \"withdrawn\" and .group_sha == \"$W_X\"" "$A_HANDLE"
wreceipt wait_A_removed_B_merged_same_head ".outcome == \"merged\" and .group_sha == \"$W_G\""
no_cancel wait_A_removed_B_merged_same_head

# A host with no receipt: the one admission after the handle's enqueued_at is this
# attempt's, and its merge is verified.
wnew wait_receipt_free_second_host merged
mdrop wait_receipt_free_second_host e.live
qstart wait_receipt_free_second_host
wstep -E XDG_STATE_HOME="$sb/host2" wait_receipt_free_second_host 0 "$(wout merged)"
scenario_end
wsleeps wait_receipt_free_second_host 0
assert_json wait_receipt_free_second_host "host2/mq/v1/$(hsha o/r)/7/$W_HEAD/receipt-$(hsha "$W_HANDLE").json" \
  ".outcome == \"merged\" and .group_sha == \"$W_G\" and .assessed_base == null"

# No recorded group commit and two admissions since the head became current: the attempt
# cannot be identified; complete reads escalate at once.
wnew wait_unattributable_after_complete_reads_escalate none
mdrop wait_unattributable_after_complete_reads_escalate e.live
wtl wait_unattributable_after_complete_reads_escalate timeline.json "[$(wremoved failed_checks github-merge-queue $W_Z),
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"2026-12-11T03:56:00Z\", actor: {login: \"the-sarge\"}},
  $(wremoved failed_checks github-merge-queue)]"
wrun -e 'admissions' wait_unattributable_after_complete_reads_escalate 20 "$(wout indeterminate)"
qresult wait_unattributable_after_complete_reads_escalate '.exit == 20 and .recovery == "escalate"'
wsleeps wait_unattributable_after_complete_reads_escalate 0
no_cancel wait_unattributable_after_complete_reads_escalate
wno_outcome wait_unattributable_after_complete_reads_escalate

# Entry gone, no Removed event: keep polling; 30 minutes of successful reads → 20 escalate.
wnew wait_gone_without_removal_30_min_escalate none
mresp wait_gone_without_removal_30_min_escalate e.gone 'entry-gone.json*16'
mresp wait_gone_without_removal_30_min_escalate tl 'timeline.json*16'
wrun wait_gone_without_removal_30_min_escalate 20 "$(wout indeterminate)"
qresult wait_gone_without_removal_30_min_escalate '.recovery == "escalate" and (.detail | test("30 minutes"))'
assert_calls wait_gone_without_removal_30_min_escalate '^sleep 120$' 16

# The gone clock counts successful reads only: ten gone reads (1,080 s), an outage
# (two failed reads), then gone again. Measured from the first gone read the clock would
# escalate at 1,800 s; restarted by the outage it keeps polling and the removal arrives.
wnew wait_gone_clock_counts_only_successful_reads removed
n=wait_gone_clock_counts_only_successful_reads
mdrop $n c.g
mresp $n e.gone 'entry-gone.json*10'
wafter $n e.gone e.fail "$(wglob entry)" '500*2'
wafter $n e.fail e.gone2 "$(wglob entry)" 'entry-gone.json*4'
cp "$(mdir $n)/timeline.json" "$(mdir $n)/timeline-removed.json"
wtl $n timeline.json '[]'
mresp $n tl 'timeline.json*13'
wafter $n tl tl2 "$(wglob timeline)" timeline-removed.json
wk $n c.g gruns
wrun $n 10 "$(wout removed)"
wreceipt $n '.outcome == "removed"'

# The receipt-free fallback (decision 1): the one admission since the head became current
# counts only within 1 s of the handle's enqueued_at (03:54:50); otherwise the attempt is
# unresolved and the gone clock escalates.
wfallback() { # <name> <admission at> <exit>
  wnew "$1" removed
  mdrop "$1" e.live
  mjq "$1" timeline.json ".data.repository.pullRequest.timelineItems.nodes |= map(if .__typename == \"AddedToMergeQueueEvent\" then .createdAt = \"$2\" else . end)"
  if [ "$3" = 20 ]; then
    mdrop "$1" c.g
    mresp "$1" e.gone 'entry-gone.json*16'
    mresp "$1" tl 'timeline.json*16'
    wrun -e 'admissions' "$1" 20 "$(wout indeterminate)"
    qresult "$1" '.recovery == "escalate" and (.detail | test("30 minutes"))'
    wno_outcome "$1"
  else
    wrun "$1" 10 "$(wout removed)"
  fi
}
wfallback wait_fallback_tolerance_minus_1s 2026-12-11T03:54:49Z 10
wfallback wait_fallback_tolerance_plus_1s 2026-12-11T03:54:51Z 10
wfallback wait_fallback_tolerance_minus_2s_unresolved 2026-12-11T03:54:48Z 20
wfallback wait_fallback_tolerance_plus_2s_unresolved 2026-12-11T03:54:52Z 20
wfallback wait_fallback_older_admission_unresolved 2026-12-11T03:51:00Z 20

# merge_conflict by the queue is decision 3's 10, like failed_checks.
wnew wait_merge_conflict_10 removed
wtl wait_merge_conflict_10 timeline.json "[$(wremoved merge_conflict github-merge-queue)]"
wrun wait_merge_conflict_10 10 "$(wout removed)"
qresult wait_merge_conflict_10 '.exit == 10 and .recovery == "new-op"'
# Closed, then reopened, then a manual removal by the queue: the PR was not closed at the
# removal (R27, timeline order), so the ending is unknown: 20 escalate.
wnew wait_closed_reopened_manual_by_queue_20 unknown
wtl wait_closed_reopened_manual_by_queue_20 timeline.json "[{__typename: \"ClosedEvent\", createdAt: \"2026-12-11T03:57:00Z\"},
  {__typename: \"ReopenedEvent\", createdAt: \"2026-12-11T03:58:00Z\"}, $(wremoved manual github-merge-queue)]"
wrun wait_closed_reopened_manual_by_queue_20 20 "$(wout indeterminate)"
qresult wait_closed_reopened_manual_by_queue_20 '.exit == 20 and .recovery == "escalate"'
wno_outcome wait_closed_reopened_manual_by_queue_20
no_cancel wait_closed_reopened_manual_by_queue_20

# One watcher per entry: a live watcher on this host refuses a second; a dead one is replaced;
# another host's lock is the coordinator's to transfer.
wnew wait_second_watcher_refused removed
qstart wait_second_watcher_refused
read -r -a w_args <"$(mdir wait_second_watcher_refused)/args"
scenario_spawn -E MQ_TEST_HOLD_AT=wait-locked first -- "${w_args[@]}"
scenario_await wait-locked
scenario_run -e 'a live watcher' 20 "$(wout indeterminate)" -- wait "$W_HANDLE" --result second.json
scenario_release wait-locked
scenario_join first 10 "$(wout removed)"
scenario_end
# The refused watcher writes no result: its --result may be the live watcher's file.
no_file wait_second_watcher_refused cwd/second.json
qresult wait_second_watcher_refused '.exit == 10 and .outcome == "removed"'
assert_calls wait_second_watcher_refused 'node\(id:' 2

wnew wait_dead_watcher_replaced removed
qstart wait_dead_watcher_replaced
wstep -E MQ_TEST_KILL_AT=wait-locked wait_dead_watcher_replaced 137 '^$'
[ -d "$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")" ] || problem "the killed watcher left no lock"
wstep wait_dead_watcher_replaced 10 "$(wout removed)"
[ ! -e "$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")" ] || problem "the watcher lock was not removed on exit"
scenario_end

# Two watchers find the same dead lock: A passes the dead check and is held before its
# move; B replaces the lock and holds it; A's move takes B's live lock, so A puts it back
# and escalates, and B finishes and removes only its own lock.
wnew wait_dead_lock_race_loser_escalates removed
qstart wait_dead_lock_race_loser_escalates
wstep -E MQ_TEST_KILL_AT=wait-locked wait_dead_lock_race_loser_escalates 137 '^$'
read -r -a w_args <"$(mdir wait_dead_lock_race_loser_escalates)/args"
scenario_spawn -E MQ_TEST_HOLD_AT=wait-stale a -- wait "$W_HANDLE" --result a.json
scenario_await wait-stale
scenario_spawn -E MQ_TEST_HOLD_AT=wait-locked b -- "${w_args[@]}"
scenario_await wait-locked
scenario_release wait-stale
scenario_join a 20 "$(wout indeterminate)"
[ -f "$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")/pid" ] || problem "the loser left the winner without its lock"
scenario_release wait-locked
scenario_join b 10 "$(wout removed)"
[ ! -e "$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")" ] || problem "the winner's lock was not removed on exit"
w_left=$(find "$sb/$W_STATE_REL" -maxdepth 1 -name 'wait-*' | tr '\n' ' ')
[ -z "$w_left" ] || problem "lock directories left behind: $w_left"
scenario_end
no_file wait_dead_lock_race_loser_escalates cwd/a.json
assert_json wait_dead_lock_race_loser_escalates cwd/result.json '.exit == 10 and .outcome == "removed"'

# The loser's restore races a third watcher that recreated the lock after the loser's
# move: the restoring mv would nest the moved lock inside the new one. It is moved back
# out, the loser says two watchers may follow the entry, and escalates (no result). A mv
# wrapper plays the other watchers: B takes the dead lock just before the move, C
# recreates the lock just before the restore.
n=wait_lock_restore_nested_third_watcher
scenario_start "$n"
lk="$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")"
mkdir -p "$lk"
uname -n >"$lk/host"
sh -c 'echo $$' >"$lk/pid"
scenario_run -s -e 'a third watcher took the lock; two watchers may follow entry' 20 "$(wout indeterminate)" -- '
  mv_n=0
  mv() {
    mv_n=$((mv_n + 1))
    case $mv_n in
      1) echo $$ >"$1/pid" ;;
      2) mkdir "$2"; uname -n >"$2/host"; echo 1 >"$2/pid" ;;
    esac
    command mv "$@"
  }
  main wait '"$W_HANDLE"' --result a.json'
w_nested=$(find "$lk" -mindepth 1 -maxdepth 1 -type d | tr '\n' ' ')
[ -z "$w_nested" ] || problem "a lock is nested in the entry lock: $w_nested"
[ "$(cat "$lk/pid")" = 1 ] || problem "the third watcher's lock was not left in place"
w_left=$(find "$sb/$W_STATE_REL" -maxdepth 1 -name 'wait-*.stale.*' | wc -l | tr -d ' ')
[ "$w_left" = 1 ] || problem "the second watcher's lock was not moved back out ($w_left stale locks)"
[ ! -e "$sb/cwd/a.json" ] || problem "the refused watcher wrote a result"
scenario_end

# A lock naming another host is refused like a live one: 20 and no result write, since
# the --result path may be that watcher's (a state directory shared between hosts, or a
# host whose uname -n changed under a live watcher).
scenario_start wait_other_host_lock_escalate
mkdir -p "$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")" "$sb/cwd"
printf 'other-host\n' >"$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")/host"
printf '1\n' >"$sb/$W_STATE_REL/wait-$(hsha "$W_ENTRY")/pid"
printf '{"owner":"the live watcher"}\n' >"$sb/cwd/result.json"
scenario_run -e 'other-host' 20 "$(wout indeterminate)" -- wait "$W_HANDLE" --result result.json
[ "$(cat "$sb/cwd/result.json")" = '{"owner":"the live watcher"}' ] || problem "the refused watcher rewrote the result file"
scenario_end
assert_calls wait_other_host_lock_escalate '^gh ' 0

# Local tooling failures: 2, an error result, no remote call.
scenario_start wait_tooling_failure_2/state-unwritable
printf 'a file\n' >"$sb/statefile"
scenario_run -E XDG_STATE_HOME="$sb/statefile" -e '^mq: ' 2 '^$' -- wait "$W_HANDLE" --result result.json
scenario_end
assert_calls wait_tooling_failure_2/state-unwritable '^gh ' 0
qresult wait_tooling_failure_2/state-unwritable '.exit == 2 and .outcome == "error" and .recovery == "escalate"'
scenario_start wait_tooling_failure_2/receipt-corrupt
mkdir -p "$sb/$W_STATE_REL"
printf 'not json\n' >"$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json"
scenario_run -e 'receipt' 2 '^$' -- wait "$W_HANDLE" --result result.json
scenario_end
assert_calls wait_tooling_failure_2/receipt-corrupt '^gh ' 0
qresult wait_tooling_failure_2/receipt-corrupt '.exit == 2 and .outcome == "error"'

# --- mq status ----------------------------------------------------------------------------
# Read-only. The queue report's world is generated at test time in $t/mode/<name>/ from the
# mode repository (repo.json: o/r, default branch main), the enqueue queue page
# (testdata/mq/enqueue/queue.json, snapshots.jsonl shape, given the fields status reads:
# enqueuedAt, baseCommit and the PR's headRefOid) and the evidence run record as the runs
# list's entries (a ci.yml merge_group run on gh-readonly-queue/main/pr-<N>-1111…). The
# entries: PR 3 built on 7bcf… (W_X), PR 4 not built; no runs. The attempt report's world
# is wait's (wnew: PR 7, entry MQE_…wai, group commit cccc… = W_G), its reads keyed the
# same way, plus the group base (commits/cccc…, single parent 1111…) and the lanes (the
# attempt's jobs). Every read is one keyed line, so a skipped read is an unconsumed line
# and an extra one (a cancel included) an unexpected call.
S_RUNS="actions/runs?event=merge_group&status"
S_HEAD3=3030303030303030303030303030303030303030
S_HEAD4=4040404040404040404040404040404040404040
S_ENTRY3=MQE_lQDOWO_DNs8AAAABV8T_B84ABiW_zgTLETE
S_ENTRY4=MQE_lQDOWO_DNs8AAAABV8UChM4ABiW_zgTLEdU
S_URL=https://github.com/o/r/actions/runs
S_HDR='^position pr entry state head group$'
S_RHDR='^class run pr group url detail$'
skey() { # <key>: the standard glob TAB response of one read
  case $1 in
    repo) printf 'api repos/o/r\trepo.json' ;;
    queue) printf 'api graphql *mergeQueue(branch*-f branch=main\tqueue.json' ;;
    in_progress | queued | waiting | requested | pending)
      printf 'api repos/o/r/%s=%s&per_page=100&page=1\tmg-%s.json' "$S_RUNS" "$1" "$1"
      ;;
    gcommit) printf 'api repos/o/r/commits/%s\tcommit-head.json' "$W_G" ;;
    jobs) printf 'api repos/o/r/actions/runs/%s/attempts/1/jobs?per_page=100&page=1\tlanes.json' "$E_RUN" ;;
    *) wkey "$1" ;;
  esac
}
sk() { printf '%s\t%s\n' "$2" "$(skey "$3")" >>"$(mdir "$1")/keys"; } # <name> <label> <key>
# srun_obj <id> <pr> <sha> <status>: one runs-list entry (jq object text).
srun_obj() {
  jq -c --argjson id "$1" --arg pr "$2" --arg s "$3" --arg st "$4" --arg url "$S_URL/$1" \
    '.id = $id | .head_sha = $s | .head_branch = "gh-readonly-queue/main/pr-\($pr)-1111111111111111111111111111111111111111"
     | .status = $st | .conclusion = null | .html_url = $url' "$eb/run.json"
}
# sadd_run <name> <status> <id> <pr> <sha>: a run in that status's list.
sadd_run() { mjq "$1" "mg-$2.json" ".workflow_runs += [$(srun_obj "$3" "$4" "$5" "$2")] | .total_count += 1"; }
# snew <name>: the queue world (no runs), reads: repository, queue, the five run lists.
snew() {
  local n=$1 d s
  d=$(mdir "$n")
  [ ! -e "$d" ] || harness_bug "snew: duplicate scenario $n"
  mkdir -p "$d"
  : >"$d/keys"
  cp "$mb/repo.json" "$d/"
  cp "$eb/commit.json" "$d/commit-head.json"
  jq --arg b "$E_BASE" --arg h3 "$S_HEAD3" --arg h4 "$S_HEAD4" '.data.repository.mergeQueue.entries.nodes |= map(.
    + {enqueuedAt: "2026-12-11T03:50:00Z", baseCommit: (if .headCommit == null then null else {oid: $b} end)}
    | .pullRequest.headRefOid = (if .pullRequest.number == 3 then $h3 else $h4 end))' "$qb/queue.json" >"$d/queue.json"
  for s in in_progress queued waiting requested pending; do
    printf '{"total_count": 0, "workflow_runs": []}\n' >"$d/mg-$s.json"
  done
  sk "$n" repo repo
  sk "$n" queue queue
  for s in in_progress queued waiting requested pending; do sk "$n" "$s" "$s"; done
  printf 'status --repo o/r\n' >"$d/args"
}
# sattempt <name> <live|removed|merged|gone-none>: wait's world for one --attempt read:
# the entry read (live, or gone with its history), then the group base, the run and its
# lanes (merged: wait's whole verification).
sattempt() {
  local n=$1 d
  d=$(mdir "$n")
  case $2 in
    live) wnew "$n" none; mdrop "$n" e.gone tl ;;
    removed) wnew "$n" removed; mdrop "$n" e.live ;;
    merged) wnew "$n" merged; mdrop "$n" e.live ;;
    gone-none) wnew "$n" none; mdrop "$n" e.live ;;
    *) harness_bug "sattempt: unknown world $2" ;;
  esac
  cp "$eb/commit.json" "$d/commit-head.json"
  jq '{total_count: 2, jobs: [(.name = "ci-required" | .conclusion = "failure"),
    (.id += 1 | .name = "ci-desktop-web" | .conclusion = "success")]}' "$eb/job.json" >"$d/lanes.json"
  case $2 in
    live)
      wrun_on "$d/group-runs.json" "$E_RUN" "$W_G" in_progress
      mjq "$n" group-runs.json ".workflow_runs[0].html_url = \"$S_URL/$E_RUN\""
      mjq "$n" lanes.json '.jobs[0].conclusion = null'
      sk "$n" gcommit gcommit; sk "$n" gruns gruns; sk "$n" jobs jobs
      ;;
    removed)
      mjq "$n" group-runs.json '.workflow_runs[0].conclusion = "failure"'
      sk "$n" gcommit gcommit; sk "$n" jobs jobs
      ;;
    merged)
      cp "$d/jobs.json" "$d/lanes.json"
      sk "$n" gcommit gcommit; sk "$n" jobs jobs
      ;;
  esac
  printf 'status --attempt %s\n' "$W_HANDLE" >"$d/args"
}
sjson() { assert_json "$1" out "$2"; } # <name> <jq>: the scenario's stdout is one JSON object satisfying it
no_state() { # <name>: nothing written under the state root
  if [ -e "$t/s/$1/home/.local/state/mq" ]; then not_ok "$1: wrote state"; else ok "$1: no state written"; fi
}
S_KEYS='["v","handle","op","recovery","pr","certified_head","entry","enqueued_at","assessed_base","position","state","group_base","group_sha","run_id","run_attempt","run_url","lanes","landed_sha","outcome","unavailable"]'

# Malformed handles: exit 2 before any path or remote call.
s_bad_handle() { # <case> <handle>
  local n="status_bad_handle_2_no_calls/$1"
  run_scenario -e '^mq: status: --attempt: ' "$n" 2 '^$' -- status --attempt "$2"
  assert_calls "$n" '^gh ' 0
  no_state "$n"
}
s_bad_handle version "mq2.${W_HANDLE#mq1.}"
s_bad_handle schema "$(henc "${w_payload%\}},\"extra\":1}")"
s_bad_handle pr "$(henc "${w_payload/\"pr\":7/\"pr\":-7}")"
s_bad_handle head "$(henc "${w_payload/$W_HEAD/abab}")"
s_bad_handle op "$(henc "${w_payload/$Q_OP/op-1}")"
s_bad_handle base-separator "$(henc "${w_payload/\"base\":\"main\"/\"base\":\"ma\\u001fin\"}")"
s_bad_handle base-newline "$(henc "${w_payload/\"base\":\"main\"/\"base\":\"ma\\nin\"}")"
s_bad_handle head-newline "$(henc "${w_payload/$W_HEAD/$W_HEAD\\n}")"
s_bad_handle repo-newline "$(henc "${w_payload/\"repo\":\"o\/r\"/\"repo\":\"o/r\\n\"}")"
s_bad_handle enqueued-at-newline "$(henc "${w_payload/$W_AT/$W_AT\\n}")"
s_bad_handle op-newline "$(henc "${w_payload/$Q_OP/$Q_OP\\n}")"
s_bad_handle entry-space "$(henc "${w_payload/$W_ENTRY/MQE x}")"
s_bad_handle entry-empty "$(henc "${w_payload/$W_ENTRY/}")"
run_scenario -e '^mq: status: unknown option --frob' status_usage/unknown-option 2 '^$' -- status --frob
run_scenario -e '^mq: status: unexpected argument 7' status_usage/argument 2 '^$' -- status --repo o/r 7
run_scenario -e '^mq: status: --attempt given twice' status_usage/attempt-twice 2 '^$' -- status --attempt "$W_HANDLE" --attempt "$W_HANDLE"
run_scenario -e "^mq: status: --repo o/other is not the handle's repository o/r" status_usage/repo-mismatch 2 '^$' -- \
  status --attempt "$W_HANDLE" --repo o/other
assert_calls status_usage/repo-mismatch '^gh ' 0

# One test, five worlds: an empty queue (and an empty local state throughout), a live
# entry, a removed attempt, a merged attempt and an unattributable one.
n=status_empty_state_live_removed_merged_ambiguous
snew "$n/empty-queue"
mjq "$n/empty-queue" queue.json '.data.repository.mergeQueue.entries.nodes = []'
wrun "$n/empty-queue" 0 "$S_HDR"
assert_out_lines "$n/empty-queue" 2
if grep -Eq "$S_RHDR" <<<"$(sed -n 2p "$t/s/$n/empty-queue/out")"; then ok "$n/empty-queue: runs header second"; else not_ok "$n/empty-queue: runs header second" "$t/s/$n/empty-queue/out"; fi
no_state "$n/empty-queue"

sattempt "$n/live" live
wrun "$n/live" 0 '^\{.*\}$'
assert_out_lines "$n/live" 1
sjson "$n/live" "keys_unsorted == $S_KEYS and .v == 1 and .handle == \"$W_HANDLE\" and .op == \"$Q_OP\" and .pr == 7
  and .certified_head == \"$W_HEAD\" and .entry == \"$W_ENTRY\" and .enqueued_at == \"$W_AT\"
  and .state == \"AWAITING_CHECKS\" and .position == 1 and .group_sha == \"$W_G\" and .group_base == \"$E_BASE\"
  and .run_id == $E_RUN and .run_attempt == 1 and .run_url == \"$S_URL/$E_RUN\"
  and .lanes == {\"ci-required\": null, \"ci-desktop-web\": \"success\"} and .landed_sha == null
  and .outcome == null and .recovery == \"none\" and .assessed_base == null and .unavailable == [\"assessed_base\"]"
no_state "$n/live"
no_cancel "$n/live"

sattempt "$n/removed" removed
wrun -e 'removed: failed_checks by github-merge-queue' "$n/removed" 0 '^\{.*\}$'
sjson "$n/removed" "keys_unsorted == $S_KEYS and .outcome == \"removed\" and .recovery == \"new-op\" and .state == null
  and .position == null and .group_sha == \"$W_G\" and .group_base == \"$E_BASE\" and .run_id == $E_RUN
  and .run_attempt == 1 and .run_url == null and .lanes == {\"ci-required\": \"failure\", \"ci-desktop-web\": \"success\"}
  and .landed_sha == null and .unavailable == [\"assessed_base\"]"
no_state "$n/removed"
no_cancel "$n/removed"

sattempt "$n/merged" merged
wrun -e "merged: group $W_G landed on main" "$n/merged" 0 '^\{.*\}$'
sjson "$n/merged" "keys_unsorted == $S_KEYS and .outcome == \"merged\" and .recovery == \"none\" and .group_sha == \"$W_G\"
  and .landed_sha == \"$W_G\" and .group_base == \"$E_BASE\" and .run_id == $E_RUN and .run_attempt == 1
  and (.lanes | length) == 7 and .lanes[\"ci-required\"] == \"success\" and .unavailable == [\"assessed_base\"]"
# The proof is wait's: the run and its attempts, evidence, then ancestry.
assert_calls "$n/merged" "attempts/1$" 2
assert_order "$n/merged" "head_sha=$W_G" 'git/trees'
assert_order "$n/merged" 'git/trees' "compare/$W_G\\.\\.\\.main"
no_state "$n/merged"

# Two admissions since the head became current and no receipt on this host: the attempt
# cannot be identified (decision 1). The report is printed (0) with the outcome unknown.
sattempt "$n/ambiguous" gone-none
wtl "$n/ambiguous" timeline.json "[$(wremoved failed_checks github-merge-queue "$W_X"),
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"2026-12-11T04:10:00Z\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}},
  $(wremoved manual the-sarge "$W_Z")]"
wrun -e 'cannot be identified' "$n/ambiguous" 0 '^\{.*\}$'
sjson "$n/ambiguous" "keys_unsorted == $S_KEYS and .outcome == null and .recovery == \"escalate\" and .group_sha == null
  and .run_id == null and .unavailable == [\"assessed_base\",\"group_base\",\"group_sha\",\"run_id\",\"run_attempt\",\"run_url\",\"lanes\",\"landed_sha\",\"outcome\"]"
no_state "$n/ambiguous"

# The queue's later page holds a live entry: the run on its group commit is matched by
# run and entry (no history read), and both entries are listed by position.
n=status_live_entry_later_page
snew "$n"
mjq "$n" queue.json '.data.repository.mergeQueue.entries.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjI="}
  | .data.repository.mergeQueue.entries.nodes |= .[0:1]'
jq --arg e "$W_ENTRY" --arg g "$W_G" --arg h "$W_HEAD" '.data.repository.mergeQueue.entries.pageInfo = {hasNextPage: false, endCursor: "Y3Vyc29yOjM="}
  | .data.repository.mergeQueue.entries.nodes = [.data.repository.mergeQueue.entries.nodes[0] | .id = $e | .position = 2
    | .state = "QUEUED" | .headCommit = {oid: $g} | .pullRequest = {number: 7, headRefOid: $h}]' "$(mdir "$n")/queue.json" >"$(mdir "$n")/queue-2.json"
madd "$n" queue2 'api graphql *mergeQueue(branch*-f after=Y3Vyc29yOjI=' queue-2.json
sadd_run "$n" in_progress "$E_RUN" 7 "$W_G"
sadd_run "$n" queued "$R_X" 3 "$W_X"
wrun "$n" 0 "$S_HDR"
assert_out_lines "$n" 6
wrun_has() { if grep -Eq -- "$2" "$t/s/$1/out"; then ok "$1: stdout has /$2/"; else not_ok "$1: stdout lacks /$2/" "$t/s/$1/out"; fi; }
wrun_has "$n" "^1 3 $S_ENTRY3 AWAITING_CHECKS $S_HEAD3 $W_X\$"
wrun_has "$n" "^2 7 $W_ENTRY QUEUED $W_HEAD $W_G\$"
wrun_has "$n" "^matched $R_X 3 $W_X $S_URL/$R_X entry $S_ENTRY3\$"
wrun_has "$n" "^matched $E_RUN 7 $W_G $S_URL/$E_RUN entry $W_ENTRY\$"
assert_calls "$n" 'REMOVED_FROM_MERGE_QUEUE_EVENT' 0
no_state "$n"

# Orphans (decision 6). (a) from GitHub alone: the run's commit is the beforeCommit of a
# failed_checks removal of PR 7, whose entry is gone.
n=status_orphan_removed_attempt
snew "$n"
cp "$wb/timeline.json" "$(mdir "$n")/"
wtl "$n" timeline.json "[$(wremoved failed_checks github-merge-queue)]"
sk "$n" tl timeline
sadd_run "$n" in_progress "$E_RUN" 7 "$W_G"
wrun "$n" 0 "$S_HDR"
wrun_has "$n" "^orphan $E_RUN 7 $W_G $S_URL/$E_RUN its attempt ended unmerged: failed_checks by github-merge-queue at 2026-12-11T03:59:35Z \\(decision 6 \\(a\\)\\)\$"
assert_out_lines "$n" 5
wrun_has "$n" "^2 4 $S_ENTRY4 QUEUED $S_HEAD4 -\$"
# (b) from this host's receipt: the live entry was read on 7bcf… (W_X) and is now built on
# cccc… (W_G); the run on 7bcf… is an orphan, the run on cccc… matched. The receipt is not
# changed.
n=status_orphan_rebuilt_entry
snew "$n"
jq --arg e "$W_ENTRY" --arg g "$W_G" --arg h "$W_HEAD" '.data.repository.mergeQueue.entries.nodes = [.data.repository.mergeQueue.entries.nodes[0]
  | .id = $e | .headCommit = {oid: $g} | .pullRequest = {number: 7, headRefOid: $h}]' "$(mdir "$n")/queue.json" >"$(mdir "$n")/q.json"
mv "$(mdir "$n")/q.json" "$(mdir "$n")/queue.json"
cp "$wb/timeline.json" "$(mdir "$n")/"
wtl "$n" timeline.json '[]'
sk "$n" tl timeline
sadd_run "$n" in_progress "$R_X" 7 "$W_X"
sadd_run "$n" in_progress "$E_RUN" 7 "$W_G"
qrender "$n"
scenario_start "$n" "$(mdir "$n")"
mkdir -p "$sb/$W_STATE_REL"
jq -cn --arg h "$W_HANDLE" --arg x "$W_X" '{v: 1, handle: $h, group_commits: [$x], group_sha: $x}' \
  >"$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json"
(cd "$sb/home" && find . -type f -exec cksum {} \; | sort) >"$sb/state.before"
scenario_run 0 "$S_HDR" -- status --repo o/r
(cd "$sb/home" && find . -type f -exec cksum {} \; | sort) >"$sb/state.after"
cmp -s "$sb/state.before" "$sb/state.after" || problem "status changed the local state"
grep -Eq "^orphan $R_X 7 $W_X $S_URL/$R_X entry $W_ENTRY was read on $W_X, later on $W_G \\(decision 6 \\(b\\)\\)\$" "$sb/out" ||
  problem "no (b) orphan line"
grep -Eq "^matched $E_RUN 7 $W_G " "$sb/out" || problem "no matched line"
scenario_end
# Without that receipt (another host), the same run is unresolved: nothing proves the rebuild.
n=status_rebuilt_entry_other_host_unresolved
snew "$n"
jq --arg e "$W_ENTRY" --arg g "$W_G" --arg h "$W_HEAD" '.data.repository.mergeQueue.entries.nodes = [.data.repository.mergeQueue.entries.nodes[0]
  | .id = $e | .headCommit = {oid: $g} | .pullRequest = {number: 7, headRefOid: $h}]' "$(mdir "$n")/queue.json" >"$(mdir "$n")/q.json"
mv "$(mdir "$n")/q.json" "$(mdir "$n")/queue.json"
cp "$wb/timeline.json" "$(mdir "$n")/"
wtl "$n" timeline.json '[]'
sk "$n" tl timeline
sadd_run "$n" in_progress "$R_X" 7 "$W_X"
wrun "$n" 0 "$S_HDR"
wrun_has "$n" "^unresolved $R_X 7 $W_X $S_URL/$R_X no live entry runs on it"
# Unresolved: a commit no removal names, and a run on a merged attempt's commit (a merge is
# not an unmerged end); a receipt-recorded commit whose attempt has not ended stays unresolved.
n=status_unresolved_without_proof
snew "$n"
mjq "$n" queue.json '.data.repository.mergeQueue.entries.nodes = []'
cp "$wb/timeline.json" "$(mdir "$n")/"
sk "$n" tl timeline
sadd_run "$n" waiting "$R_X" 7 "$W_Z"
sadd_run "$n" in_progress "$E_RUN" 7 "$W_G"
wrun "$n" 0 "$S_HDR"
wrun_has "$n" "^unresolved $R_X 7 $W_Z $S_URL/$R_X no live entry runs on it"
wrun_has "$n" "^unresolved $E_RUN 7 $W_G $S_URL/$E_RUN removal merged by github-merge-queue at 2026-12-11T03:59:35Z is not a proven unmerged end\$"
assert_calls "$n" 'REMOVED_FROM_MERGE_QUEUE_EVENT' 1
# A run of another target's queue, or another workflow, is not this queue's: not listed.
n=status_other_queue_runs_not_listed
snew "$n"
mjq "$n" queue.json '.data.repository.mergeQueue.entries.nodes = []'
sadd_run "$n" in_progress "$E_RUN" 7 "$W_G"
mjq "$n" mg-in_progress.json '.workflow_runs[0].head_branch = "gh-readonly-queue/release/pr-7-1111111111111111111111111111111111111111"'
sadd_run "$n" queued "$R_X" 7 "$W_X"
mjq "$n" mg-queued.json '.workflow_runs[0].path = ".github/workflows/other.yml"'
wrun "$n" 0 "$S_HDR"
assert_out_lines "$n" 2
# A branch without a merge queue has no entries (a stderr note says so); its active runs
# are still listed and classed.
n=status_no_merge_queue
snew "$n"
mjq "$n" queue.json '.data.repository.mergeQueue = null'
cp "$wb/timeline.json" "$(mdir "$n")/"
sk "$n" tl timeline
sadd_run "$n" in_progress "$E_RUN" 7 "$W_G"
wrun -e '^mq: status: no merge queue on main$' "$n" 0 "$S_HDR"
assert_out_lines "$n" 3
wrun_has "$n" "^unresolved $E_RUN 7 $W_G "
# A null mergeQueue is accepted on the first page only: on a later page it is unreadable.
snew status_unreadable_20/queue-null-later-page
mjq status_unreadable_20/queue-null-later-page queue.json '.data.repository.mergeQueue.entries.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjI="}'
jq '.data.repository.mergeQueue = null' "$(mdir status_unreadable_20/queue-null-later-page)/queue.json" \
  >"$(mdir status_unreadable_20/queue-null-later-page)/queue-2.json"
madd status_unreadable_20/queue-null-later-page queue2 'api graphql *mergeQueue(branch*-f after=Y3Vyc29yOjI=' queue-2.json
mdrop status_unreadable_20/queue-null-later-page in_progress queued waiting requested pending
wrun -e 'unreadable: queue of main' status_unreadable_20/queue-null-later-page 20 '^$'
# An omitted mergeQueue member is no proof of absence (C-015): unreadable, unlike null.
snew status_unreadable_20/queue-member-omitted
mjq status_unreadable_20/queue-member-omitted queue.json 'del(.data.repository.mergeQueue)'
mdrop status_unreadable_20/queue-member-omitted in_progress queued waiting requested pending
wrun -e 'unreadable: queue of main' status_unreadable_20/queue-member-omitted 20 '^$'

# Classification edges (decision 6). s_class <name> <timeline nodes> <class regex>: one run
# of PR 7 on cccc… (W_G), the queue empty, PR 7's history the base admission plus the nodes.
s_class() {
  snew "$1"
  mjq "$1" queue.json '.data.repository.mergeQueue.entries.nodes = []'
  wtl "$1" timeline.json "$2"
  sk "$1" tl timeline
  sadd_run "$1" in_progress "$E_RUN" 7 "$W_G"
  wrun "$1" 0 "$S_HDR"
  wrun_has "$1" "^$3 $E_RUN 7 $W_G "
}
s_class status_class/withdrawn-orphan "[$(wremoved manual the-sarge)]" orphan
s_class status_class/closed-orphan "[{__typename: \"ClosedEvent\", createdAt: \"2026-12-11T03:59:35Z\"}, $(wremoved manual github-merge-queue)]" orphan
s_class status_class/unknown-reason-unresolved "[$(wremoved status_check_timeout github-merge-queue)]" unresolved
s_class status_class/manual-null-actor-unresolved "[$(wremoved manual x | sed 's/actor: {login: "x"}/actor: null/')]" unresolved
s_class status_class/two-removals-one-commit-unresolved "[$(wremoved failed_checks github-merge-queue),
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"2026-12-11T04:10:00Z\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}},
  $(wremoved failed_checks github-merge-queue)]" unresolved
# Matched comes first: a live entry's headCommit equal to an old removal's beforeCommit
# matches (no history is read).
n=status_class/matched-before-orphan
snew "$n"
jq --arg e "$W_ENTRY" --arg g "$W_G" --arg h "$W_HEAD" '.data.repository.mergeQueue.entries.nodes = [.data.repository.mergeQueue.entries.nodes[0]
  | .id = $e | .headCommit = {oid: $g} | .pullRequest = {number: 7, headRefOid: $h}]' "$(mdir "$n")/queue.json" >"$(mdir "$n")/q.json"
mv "$(mdir "$n")/q.json" "$(mdir "$n")/queue.json"
sadd_run "$n" in_progress "$E_RUN" 7 "$W_G"
wrun "$n" 0 "$S_HDR"
wrun_has "$n" "^matched $E_RUN 7 $W_G $S_URL/$E_RUN entry $W_ENTRY\$"
assert_calls "$n" 'REMOVED_FROM_MERGE_QUEUE_EVENT' 0

# --attempt, merged: two ci.yml runs on the group commit after complete reads is stable
# ambiguity (wait's 13: merged-unverified, escalate); an unreadable runs list is resume.
n=status_attempt_merged_two_runs_unverified
sattempt "$n" merged
jq --argjson id "$R_X" '.workflow_runs += [.workflow_runs[0] | .id = $id] | .total_count = 2' "$(mdir "$n")/group-runs.json" \
  >"$(mdir "$n")/g2.json"
mv "$(mdir "$n")/g2.json" "$(mdir "$n")/group-runs.json"
mdrop "$n" attempt1 run hroot hgithub hworkflows hci hnightly broot bgithub hactive bcommit bactive jobs landed hcommit
wrun -e '2 ci.yml merge_group runs on' "$n" 0 '^\{.*\}$'
sjson "$n" '.outcome == "merged-unverified" and .recovery == "escalate" and .run_id == null
  and .unavailable == ["assessed_base","run_id","run_attempt","run_url","lanes"]'
n=status_attempt_merged_runs_unreadable_resume
sattempt "$n" merged
mresp "$n" gruns 502
mdrop "$n" attempt1 run hroot hgithub hworkflows hci hnightly broot bgithub hactive bcommit bactive jobs landed hcommit
wrun -e 'runs on .* unreadable' "$n" 0 '^\{.*\}$'
sjson "$n" '.outcome == null and .recovery == "resume"
  and .unavailable == ["assessed_base","run_id","run_attempt","run_url","lanes","outcome"]'

# Unreadable: 20, nothing on stdout (R11: 403 included; a later page failing too).
n=status_unreadable_20
snew "$n/repo"
mresp "$n/repo" repo 500
mdrop "$n/repo" queue in_progress queued waiting requested pending
wrun -e 'unreadable: repository \(500\)' "$n/repo" 20 '^$'
snew "$n/queue-forbidden"
mresp "$n/queue-forbidden" queue 403
mdrop "$n/queue-forbidden" in_progress queued waiting requested pending
wrun -e 'unreadable: queue of main' "$n/queue-forbidden" 20 '^$'
snew "$n/queue-later-page"
mjq "$n/queue-later-page" queue.json '.data.repository.mergeQueue.entries.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjI="}'
madd "$n/queue-later-page" queue2 'api graphql *mergeQueue(branch*-f after=Y3Vyc29yOjI=' 502
mdrop "$n/queue-later-page" in_progress queued waiting requested pending
wrun -e 'unreadable: queue of main' "$n/queue-later-page" 20 '^$'
snew "$n/queue-malformed"
mjq "$n/queue-malformed" queue.json '.data.repository.mergeQueue.entries.nodes[0].pullRequest = null'
mdrop "$n/queue-malformed" in_progress queued waiting requested pending
wrun -e 'unreadable: queue of main \(malformed\)' "$n/queue-malformed" 20 '^$'
snew "$n/runs-later-page"
mresp "$n/runs-later-page" waiting 'mg-waiting.json+next'
madd "$n/runs-later-page" waiting2 "api repos/o/r/$S_RUNS=waiting&per_page=100&page=2" 500
mdrop "$n/runs-later-page" pending queued in_progress
wrun -e 'unreadable: merge_group runs \(group-runs-waiting-500\)' "$n/runs-later-page" 20 '^$'
snew "$n/runs-forbidden"
# The reads go in lifecycle order (requested ... in_progress), so in_progress is the last.
mresp "$n/runs-forbidden" in_progress 403
wrun -e 'group-runs-in_progress-403' "$n/runs-forbidden" 20 '^$'
snew "$n/timeline"
mjq "$n/timeline" queue.json '.data.repository.mergeQueue.entries.nodes = []'
sadd_run "$n/timeline" in_progress "$E_RUN" 7 "$W_G"
madd "$n/timeline" tl "$(wglob timeline)" timeline.json
cp "$wb/timeline.json" "$(mdir "$n/timeline")/"
mjq "$n/timeline" timeline.json '.data.repository.pullRequest.timelineItems.pageInfo = {hasNextPage: true, endCursor: "Y3Vyc29yOjk="}'
madd "$n/timeline" tl2 'api graphql *REMOVED_FROM_MERGE_QUEUE_EVENT*-f after=Y3Vyc29yOjk=' 500
wrun -e 'unreadable: timeline of pr 7' "$n/timeline" 20 '^$'
sattempt "$n/attempt-entry" removed
mresp "$n/attempt-entry" e.gone 403
mdrop "$n/attempt-entry" tl gcommit c.g jobs
wrun -e 'unreadable: entry ' "$n/attempt-entry" 20 '^$'
sattempt "$n/attempt-timeline" removed
mresp "$n/attempt-timeline" tl 502
mdrop "$n/attempt-timeline" gcommit c.g jobs
wrun -e 'unreadable: timeline of pr 7' "$n/attempt-timeline" 20 '^$'

# The target in the compare path is URI-encoded, as the branch lookups are (C-012): a raw
# "main#x" would reach GitHub as "main", another branch whose tip has the landed commit.
d="$t/pg/ancestry_exact_target_encoded"
mkdir -p "$d"
printf '{"status": "diverged"}\n' >"$d/diverged.json"
printf '{"status": "identical"}\n' >"$d/identical.json"
printf 'api repos/o/r/compare/%s...main%%23x diverged.json\napi repos/o/r/compare/%s...main#x identical.json+optional\n' \
  "$W_G" "$W_G" >"$d/calls"
run_scenario -s -d "$d" ancestry_exact_target_encoded 0 '^unverified landed .* is diverged from main#x' -- \
  "mq_repo=o/r; mq_ancestry $W_G 'main#x'; printf '%s %s\\n' \"\$mq_verdict\" \"\$mq_verdict_detail\""
assert_calls ancestry_exact_target_encoded 'compare/[0-9a-f]{40}\.\.\.main%23x$' 1
# Ancestry is GitHub's compare (<landed>...<base>), never a checkout: status runs from a
# directory that is not one, with a git that records any use.
n=status_ancestry_from_unrelated_dir
mkdir -p "$t/unrelated" "$t/git-spy"
printf '#!/bin/sh\nprintf "git %%s\\n" "$*" >>"%s/git-spy/used"\nexit 1\n' "$t" >"$t/git-spy/git"
chmod +x "$t/git-spy/git"
sattempt "$n" merged
qrender "$n"
read -r -a s_args <"$(mdir "$n")/args"
run_scenario -C "$t/unrelated" -p "$t/git-spy:$PATH" -d "$(mdir "$n")" "$n" 0 '^\{.*\}$' -- "${s_args[@]}"
sjson "$n" ".outcome == \"merged\" and .landed_sha == \"$W_G\""
assert_calls "$n" "compare/$W_G\\.\\.\\.main\$" 1
if [ -e "$t/git-spy/used" ]; then not_ok "$n: git was used" "$t/git-spy/used"; else ok "$n: git never used"; fi
# The landed commit is not reachable from the base: merged-unverified (wait's 13).
sattempt "$n/diverged" merged
mjq "$n/diverged" compare.json '.status = "diverged"'
qrender "$n/diverged"
run_scenario -C "$t/unrelated" -p "$t/git-spy:$PATH" -e 'not reachable from the target' -d "$(mdir "$n/diverged")" "$n/diverged" 0 '^\{.*\}$' -- "${s_args[@]}"
sjson "$n/diverged" '.outcome == "merged-unverified" and .recovery == "escalate" and .unavailable == ["assessed_base"]'

# unavailable lists exactly the keys whose source could not be read: no intent on this
# host, the group commit and the jobs unreadable. The proven removal stands.
n=status_unavailable_fields_listed
sattempt "$n" removed
mresp "$n" gcommit 500
mresp "$n" jobs 502
wrun -e 'group base of .* unreadable \(commit-500\)' "$n" 0 '^\{.*\}$'
sjson "$n" "keys_unsorted == $S_KEYS and .outcome == \"removed\" and .recovery == \"new-op\" and .group_base == null
  and .lanes == null and .assessed_base == null and .run_id == $E_RUN and .group_sha == \"$W_G\"
  and .unavailable == [\"assessed_base\",\"group_base\",\"lanes\"]"
# This host's intent supplies assessed_base; the runs list unreadable empties the run keys.
sattempt "$n/intent-runs-unreadable" removed
mresp "$n/intent-runs-unreadable" c.g 500
mdrop "$n/intent-runs-unreadable" jobs
qrender "$n/intent-runs-unreadable"
scenario_start "$n/intent-runs-unreadable" "$(mdir "$n/intent-runs-unreadable")"
mkdir -p "$sb/$W_STATE_REL"
jq -cn --arg op "$Q_OP" --arg h "$W_HEAD" --arg b "$E_BASE" \
  '{v: 1, op: $op, repo: "o/r", pr: 7, head: $h, assessed_base: $b, state: "accepted"}' >"$sb/$W_STATE_REL/intent-$Q_OP.json"
scenario_run 0 '^\{.*\}$' -- status --attempt "$W_HANDLE"
scenario_end
sjson "$n/intent-runs-unreadable" ".assessed_base == \"$E_BASE\" and .outcome == \"removed\" and .run_id == null
  and .unavailable == [\"run_id\",\"run_attempt\",\"run_url\",\"lanes\"]"
# Merged with a required job completed after the merge: merged-unverified; with its
# completion time unreadable, or absent: not known yet (C-003).
n2=status_attempt_merge_cutoff
sattempt "$n2/late" merged
mjq "$n2/late" lanes.json "$(ejob ci-desktop-web '.completed_at = "2026-12-11T03:59:36Z"')"
mdrop "$n2/late" landed
wrun "$n2/late" 0 '^\{.*\}$'
sjson "$n2/late" '.outcome == "merged-unverified" and .recovery == "escalate"'
# An impossible calendar date is unreadable too, never an error (exit 2) or a normalized
# credit: the time must round-trip through fromdate | todate (verify 1).
for c in unreadable:'"yesterday"' absent:null month-13:'"2026-13-11T03:59:30Z"' feb-31:'"2026-02-31T03:59:30Z"'; do
  sattempt "$n2/${c%%:*}" merged
  mjq "$n2/${c%%:*}" lanes.json "$(ejob ci-desktop-web ".completed_at = ${c#*:}")"
  mdrop "$n2/${c%%:*}" landed
  wrun -e 'outcome not known: evidence: pending' "$n2/${c%%:*}" 0 '^\{.*\}$'
  sjson "$n2/${c%%:*}" '.outcome == null and .recovery == "resume"'
done
# Merged, the compare unreadable: the outcome cannot be told yet (resume), landed known.
sattempt "$n/merged-compare-unreadable" merged
mresp "$n/merged-compare-unreadable" landed 500
wrun -e 'outcome not known: compare-500' "$n/merged-compare-unreadable" 0 '^\{.*\}$'
sjson "$n/merged-compare-unreadable" ".outcome == null and .recovery == \"resume\" and .landed_sha == \"$W_G\"
  and .unavailable == [\"assessed_base\",\"outcome\"]"
# A receipt that recorded an outcome keeps it (decision 3), even where this host's reads
# alone could not attribute the attempt; the receipt is not changed.
sattempt "$n/recorded" gone-none
wtl "$n/recorded" timeline.json "[$(wremoved manual the-sarge "$W_Z"),
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"2026-12-11T04:10:00Z\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}}]"
qrender "$n/recorded"
scenario_start "$n/recorded" "$(mdir "$n/recorded")"
mkdir -p "$sb/$W_STATE_REL"
jq -cn --arg h "$W_HANDLE" '{v: 1, handle: $h, outcome: "withdrawn", recovery: "escalate", group_commits: []}' \
  >"$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json"
cp "$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json" "$sb/receipt.before"
scenario_run -e 'recorded outcome is kept' 0 '^\{.*\}$' -- status --attempt "$W_HANDLE"
cmp -s "$sb/receipt.before" "$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json" || problem "the receipt changed"
scenario_end
sjson "$n/recorded" '.outcome == "withdrawn" and .recovery == "escalate" and (.unavailable | index("outcome")) == null'

# --- Task 9.5: opt-in post_merge_health, post-placeholder health re-check,
# verified health-only removals (exit 17), --health-readmit, --live, --group-sha ---

# Helper: build a policy with opt-in post_merge_health and its conforming ci.yml.
t95_pmh_pol="$t/t95-policy-pmh.json"
jq '.post_merge_health = {
  "command": "scripts/main-ci-health.sh",
  "gate_script": "scripts/ci-merge-group-health-gate.sh",
  "permissions": {"actions": "read", "issues": "read"},
  "override_actors": ["the-sarge"]
}' "$example" >"$t95_pmh_pol"

t95_pmh_ci="$t/t95-ci-pmh.yml"
t95_gate_pre='set -euo pipefail
d=$(mktemp -d)
trap '\''rm -rf "$d"'\'' EXIT
git archive "$MQ_BASE_SHA" | tar -x -C "$d"
rc=0
(cd "$d" && "./scripts/ci-merge-group-health-gate.sh" pre) || rc=$?
if [ "$rc" -eq 42 ]; then
  echo "held=true" >> "$GITHUB_OUTPUT"
  exit 0
fi
exit "$rc"
'
t95_gate_post='set -euo pipefail
d=$(mktemp -d)
trap '\''rm -rf "$d"'\'' EXIT
git archive "$MQ_BASE_SHA" | tar -x -C "$d"
rc=0
(cd "$d" && "./scripts/ci-merge-group-health-gate.sh" post) || rc=$?
if [ "$rc" -eq 42 ]; then
  echo "held=true" >> "$GITHUB_OUTPUT"
  exit 0
fi
exit "$rc"
'
cp "$canonical" "$t95_pmh_ci"
T95_PRE=$t95_gate_pre T95_POST=$t95_gate_post yq -i '
  .permissions = {"contents": "read", "actions": "read", "issues": "read"} |
  .jobs["ci-required"].steps = (
    (.jobs["ci-required"].steps[:-1]) + [
      {
        "name": "Health gate (pre)",
        "id": "health_pre",
        "if": "${{ github.event_name == '\''merge_group'\'' }}",
        "shell": "bash",
        "env": {
          "GH_TOKEN": "${{ github.token }}",
          "MQ_BASE_SHA": "${{ github.event.merge_group.base_sha }}",
          "MQ_BASE_REF": "${{ github.event.merge_group.base_ref }}",
          "MQ_HEAD_SHA": "${{ github.event.merge_group.head_sha }}",
          "MQ_HEAD_REF": "${{ github.event.merge_group.head_ref }}"
        },
        "run": strenv(T95_PRE)
      },
      {
        "name": "Health hold (pre)",
        "if": "${{ github.event_name == '\''merge_group'\'' && steps.health_pre.outputs.held == '\''true'\'' }}",
        "shell": "bash",
        "run": "echo '\''post-merge CI health hold (pre)'\'' >&2\nexit 1\n"
      }
    ] + (.jobs["ci-required"].steps[-1:]) + [
      {
        "name": "Health gate (post)",
        "id": "health_post",
        "if": "${{ github.event_name == '\''merge_group'\'' }}",
        "shell": "bash",
        "env": {
          "GH_TOKEN": "${{ github.token }}",
          "MQ_BASE_SHA": "${{ github.event.merge_group.base_sha }}",
          "MQ_BASE_REF": "${{ github.event.merge_group.base_ref }}",
          "MQ_HEAD_SHA": "${{ github.event.merge_group.head_sha }}",
          "MQ_HEAD_REF": "${{ github.event.merge_group.head_ref }}"
        },
        "run": strenv(T95_POST)
      },
      {
        "name": "Health hold (post)",
        "if": "${{ github.event_name == '\''merge_group'\'' && steps.health_post.outputs.held == '\''true'\'' }}",
        "shell": "bash",
        "run": "echo '\''post-merge CI health hold (post)'\'' >&2\nexit 1\n"
      }
    ]
  )
' "$t95_pmh_ci"

# 1. Opt-in mq shape & mq evidence for post_merge_health
run_scenario t95_shape_health_ok 0 '^$' -- shape "$t95_pmh_ci" --policy "$t95_pmh_pol"
run_scenario t95_shape_non_pmh_rejects_health_ci 15 'permissions\.actions not allowed' -- shape "$t95_pmh_ci" --policy "$example"

t95_bad_gate="$t/t95-ci-bad-gate.yml"
cp "$t95_pmh_ci" "$t95_bad_gate"
yq -i '(.jobs["ci-required"].steps[] | select(.name == "Health gate (pre)")).run = "./scripts/ci-merge-group-health-gate.sh pre\n"' "$t95_bad_gate"
run_scenario t95_shape_health_tampered_gate_run 15 'step Health gate \(pre\): run:' -- shape "$t95_bad_gate" --policy "$t95_pmh_pol"

t95_bad_hold="$t/t95-ci-bad-hold.yml"
cp "$t95_pmh_ci" "$t95_bad_hold"
yq -i '(.jobs["ci-required"].steps[] | select(.name == "Health hold (pre)")).if = "${{ github.event_name == '\''merge_group'\'' }}"' "$t95_bad_hold"
run_scenario t95_shape_health_tampered_hold_guard 15 'step Health hold \(pre\): if:' -- shape "$t95_bad_hold" --policy "$t95_pmh_pol"

# Helper: build merge_group jobs JSON with the 4 post_merge_health steps in ci-required.
t95_make_jobs() { # <out-file> <gpre> <hpre> <task> <gpost> <hpost> <req-conc> [other-conc]
  local out=$1 gpre=$2 hpre=$3 task=$4 gpost=$5 hpost=$6 reqc=$7 othc=${8:-success}
  jq --argjson checks "$(jq -c .required_checks "$example")" \
     --arg gpre "$gpre" --arg hpre "$hpre" --arg task "$task" --arg gpost "$gpost" \
     --arg hpost "$hpost" --arg reqc "$reqc" --arg othc "$othc" '
    . as $t
    | {total_count: ($checks | length), jobs: [$checks | to_entries[] | . as $e | $t
       | .id += $e.key | .name = $e.value
       | if $e.value == "ci-required" then
           .conclusion = $reqc
           | .steps = (
               [.steps[] | select(.name != "Task")]
               + [
                   {"name": "Health gate (pre)", "status": "completed", "conclusion": $gpre, "number": 7},
                   {"name": "Health hold (pre)", "status": "completed", "conclusion": $hpre, "number": 8},
                   {"name": "Task", "status": "completed", "conclusion": $task, "number": 9},
                   {"name": "Health gate (post)", "status": "completed", "conclusion": $gpost, "number": 10},
                   {"name": "Health hold (post)", "status": "completed", "conclusion": $hpost, "number": 11}
                 ]
             )
         else
           .conclusion = $othc
           | .steps = [.steps[] | select(.name != "Workflow contract" and .name != "Queue policy")]
         end
       | .steps |= [to_entries[] | .value.number = .key + 1 | .value]]}' "$eb/job.json" >"$out"
}

enew t95_evidence_health_ok group
cp "$t95_pmh_pol" "$(mdir t95_evidence_health_ok)/policy.json"
cp "$t95_pmh_pol" "$(mdir t95_evidence_health_ok)/policy-head.json"
cp "$t95_pmh_ci" "$(mdir t95_evidence_health_ok)/ci.yml"
t95_make_jobs "$(mdir t95_evidence_health_ok)/jobs.json" success skipped success success skipped success
erun t95_evidence_health_ok 0 "^verified $E_RUN attempt 1 merge_group $E_HEAD\$"

enew t95_evidence_health_missing_post_gate group
cp "$t95_pmh_pol" "$(mdir t95_evidence_health_missing_post_gate)/policy.json"
cp "$t95_pmh_pol" "$(mdir t95_evidence_health_missing_post_gate)/policy-head.json"
cp "$t95_pmh_ci" "$(mdir t95_evidence_health_missing_post_gate)/ci.yml"
t95_make_jobs "$(mdir t95_evidence_health_missing_post_gate)/jobs.json" success skipped success skipped skipped success
erun t95_evidence_health_missing_post_gate 15 'mismatch: job ci-required: step Health gate \(post\) skipped, want success'

# 2. Post-placeholder trusted-base health re-check & verifiable --health-auth in mq enqueue
t95_mk_checkout() { # <dir> <health-script-body> -> sets t95_base_sha
  local dir=$1 body=$2
  mkdir -p "$dir/scripts"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.email t95@example.invalid
  git -C "$dir" config user.name t95
  printf '#!/usr/bin/env bash\n%s\n' "$body" >"$dir/scripts/main-ci-health.sh"
  chmod +x "$dir/scripts/main-ci-health.sh"
  git -C "$dir" add scripts/main-ci-health.sh
  git -C "$dir" commit -qm "base health script"
  t95_base_sha=$(git -C "$dir" rev-parse HEAD)
}

t95_qnew_pmh() { # <name> <last-phase> <base-sha>
  local n=$1 last=$2 base=$3 d
  qnew "$n" "$last"
  d=$(mdir "$n")
  cp "$t95_pmh_pol" "$d/policy.json"
  cp "$t95_pmh_ci" "$d/ci.yml"
  jq --arg s "$base" '.commit.sha = $s' "$mb/branch.json" >"$d/branch.json"
  printf '%s --op %s --head %s --assessed-base %s --result result.json --repo o/r\n' \
    7 "$Q_OP" "$E_HEAD" "$base" >"$d/args"
}

t95_c_green="$t/t95-co-green"
t95_mk_checkout "$t95_c_green" 'printf '\''{"state":"green","main_sha":"%s","incident":null}\n'\'' "'"$E_BASE"'"'
t95_sha_green=$t95_base_sha
t95_qnew_pmh t95_enq_health_green_admits send "$t95_sha_green"
qrun t95_enq_health_green_admits 0 "^mq1\\." --checkout "$t95_c_green"
assert_calls t95_enq_health_green_admits 'enqueuePullRequest' 1

t95_c_pend="$t/t95-co-pend"
t95_mk_checkout "$t95_c_pend" 'printf '\''{"state":"pending","main_sha":"%s","incident":null}\n'\'' "'"$E_BASE"'"'
t95_sha_pend=$t95_base_sha
t95_qnew_pmh t95_enq_health_pending_admits send "$t95_sha_pend"
qrun t95_enq_health_pending_admits 0 "^mq1\\." --checkout "$t95_c_pend"
assert_calls t95_enq_health_pending_admits 'enqueuePullRequest' 1

t95_c_red="$t/t95-co-red"
t95_mk_checkout "$t95_c_red" 'printf '\''{"state":"red","reason":"main-ci failed","main_sha":"%s","incident":{"number":2840}}\n'\'' "'"$E_BASE"'"; exit 1'
t95_sha_red=$t95_base_sha
t95_qnew_pmh t95_enq_health_red_blocks final "$t95_sha_red"
qrun t95_enq_health_red_blocks 15 '^refused: health-hold: post-merge health is red' --checkout "$t95_c_red"
assert_calls t95_enq_health_red_blocks 'enqueuePullRequest' 0

t95_c_unk="$t/t95-co-unk"
t95_mk_checkout "$t95_c_unk" 'printf '\''{"state":"unknown","reason":"api error","main_sha":"","incident":null}\n'\''; exit 2'
t95_sha_unk=$t95_base_sha
t95_qnew_pmh t95_enq_health_unknown_blocks final "$t95_sha_unk"
qrun t95_enq_health_unknown_blocks 15 '^refused: health-hold: post-merge health is unknown' --checkout "$t95_c_unk"
assert_calls t95_enq_health_unknown_blocks 'enqueuePullRequest' 0

# Dirty working tree spoofing green must NEVER override the trusted git archive of $enq_assessed!
t95_c_tamper="$t/t95-co-tamper"
t95_mk_checkout "$t95_c_tamper" 'printf '\''{"state":"red","reason":"committed red","main_sha":"%s","incident":{"number":2840}}\n'\'' "'"$E_BASE"'"; exit 1'
t95_sha_tamper=$t95_base_sha
printf '#!/usr/bin/env bash\nprintf '\''{"state":"green"}\n'\''\n' >"$t95_c_tamper/scripts/main-ci-health.sh"
t95_qnew_pmh t95_enq_health_ignores_untrusted_worktree final "$t95_sha_tamper"
qrun t95_enq_health_ignores_untrusted_worktree 15 '^refused: health-hold: post-merge health is red' --checkout "$t95_c_tamper"
assert_calls t95_enq_health_ignores_untrusted_worktree 'enqueuePullRequest' 0

# Missing base commit in checkout -> 20 resume, zero mutations.
t95_qnew_pmh t95_enq_health_missing_base_resumes final "$E_BASE"
qrun t95_enq_health_missing_base_resumes 20 '^indeterminate: health-base-unavailable:' --checkout "$t95_c_green"
assert_calls t95_enq_health_missing_base_resumes 'enqueuePullRequest' 0
assert_json t95_enq_health_missing_base_resumes cwd/result.json '.recovery == "resume"'

# Verifiable --health-auth comment checks
t95_comments_glob='api repos/o/r/issues/7/comments?per_page=100&page=1'

t95_qnew_pmh t95_enq_health_auth_freeform_rejected final "$t95_sha_red"
mtext t95_enq_health_auth_freeform_rejected comments.json '[{"user":{"login":"the-sarge","type":"User"},"body":"fixing trunk"}]'
madd t95_enq_health_auth_freeform_rejected comments "$t95_comments_glob" comments.json
qrun t95_enq_health_auth_freeform_rejected 15 '^refused: health-auth-invalid:' --checkout "$t95_c_red" --health-auth
assert_calls t95_enq_health_auth_freeform_rejected 'enqueuePullRequest' 0

t95_qnew_pmh t95_enq_health_auth_unauth_actor_rejected final "$t95_sha_red"
mtext t95_enq_health_auth_unauth_actor_rejected comments.json "[{\"user\":{\"login\":\"outsider\",\"type\":\"User\"},\"body\":\"<!-- mq-health-auth:v1 kind=recovery pr=7 head=$E_HEAD incident=2840 -->\"},{\"user\":{\"login\":\"the-sarge\",\"type\":\"Bot\"},\"body\":\"<!-- mq-health-auth:v1 kind=recovery pr=7 head=$E_HEAD incident=2840 -->\"}]"
madd t95_enq_health_auth_unauth_actor_rejected comments "$t95_comments_glob" comments.json
qrun t95_enq_health_auth_unauth_actor_rejected 15 '^refused: health-auth-invalid:' --checkout "$t95_c_red" --health-auth
assert_calls t95_enq_health_auth_unauth_actor_rejected 'enqueuePullRequest' 0

t95_qnew_pmh t95_enq_health_auth_stale_incident_rejected final "$t95_sha_red"
mtext t95_enq_health_auth_stale_incident_rejected comments.json "[{\"user\":{\"login\":\"the-sarge\",\"type\":\"User\"},\"body\":\"<!-- mq-health-auth:v1 kind=recovery pr=7 head=$E_HEAD incident=9999 -->\"}]"
madd t95_enq_health_auth_stale_incident_rejected comments "$t95_comments_glob" comments.json
qrun t95_enq_health_auth_stale_incident_rejected 15 '^refused: health-auth-invalid:' --checkout "$t95_c_red" --health-auth
assert_calls t95_enq_health_auth_stale_incident_rejected 'enqueuePullRequest' 0

t95_qnew_pmh t95_enq_health_auth_recovery_rejected_on_unknown final "$t95_sha_unk"
mtext t95_enq_health_auth_recovery_rejected_on_unknown comments.json "[{\"user\":{\"login\":\"the-sarge\",\"type\":\"User\"},\"body\":\"<!-- mq-health-auth:v1 kind=recovery pr=7 head=$E_HEAD incident=2840 -->\"}]"
madd t95_enq_health_auth_recovery_rejected_on_unknown comments "$t95_comments_glob" comments.json
qrun t95_enq_health_auth_recovery_rejected_on_unknown 15 '^refused: health-auth-invalid:' --checkout "$t95_c_unk" --health-auth
assert_calls t95_enq_health_auth_recovery_rejected_on_unknown 'enqueuePullRequest' 0

t95_qnew_pmh t95_enq_health_auth_recovery_red_admits send "$t95_sha_red"
mtext t95_enq_health_auth_recovery_red_admits comments.json "[{\"user\":{\"login\":\"the-sarge\",\"type\":\"User\"},\"body\":\"Authorized recovery.\n<!-- mq-health-auth:v1 kind=recovery pr=7 head=$E_HEAD incident=2840 -->\"}]"
madd t95_enq_health_auth_recovery_red_admits comments "$t95_comments_glob" comments.json
# Place comments mock right before mutation (enq_health_check runs before enq_send)
qrender t95_enq_health_auth_recovery_red_admits
awk '/enqueuePullRequest/{m=$0; next} /issues\/7\/comments/{c=$0; next} {print} END{print c; print m}' \
  "$(mdir t95_enq_health_auth_recovery_red_admits)/calls" >"$(mdir t95_enq_health_auth_recovery_red_admits)/calls.tmp"
mv "$(mdir t95_enq_health_auth_recovery_red_admits)/calls.tmp" "$(mdir t95_enq_health_auth_recovery_red_admits)/calls"
read -r -a t95_a <"$(mdir t95_enq_health_auth_recovery_red_admits)/args"
run_scenario -d "$(mdir t95_enq_health_auth_recovery_red_admits)" t95_enq_health_auth_recovery_red_admits 0 '^mq1\.' -- enqueue "${t95_a[@]}" --checkout "$t95_c_red" --health-auth
assert_calls t95_enq_health_auth_recovery_red_admits 'enqueuePullRequest' 1

t95_qnew_pmh t95_enq_health_auth_override_unknown_admits send "$t95_sha_unk"
mtext t95_enq_health_auth_override_unknown_admits comments.json "[{\"user\":{\"login\":\"The-Sarge\",\"type\":\"User\"},\"body\":\"<!-- mq-health-auth:v1 kind=override pr=7 head=$E_HEAD main_sha=$t95_sha_unk state=unknown -->\"}]"
madd t95_enq_health_auth_override_unknown_admits comments "$t95_comments_glob" comments.json
qrender t95_enq_health_auth_override_unknown_admits
awk '/enqueuePullRequest/{m=$0; next} /issues\/7\/comments/{c=$0; next} {print} END{print c; print m}' \
  "$(mdir t95_enq_health_auth_override_unknown_admits)/calls" >"$(mdir t95_enq_health_auth_override_unknown_admits)/calls.tmp"
mv "$(mdir t95_enq_health_auth_override_unknown_admits)/calls.tmp" "$(mdir t95_enq_health_auth_override_unknown_admits)/calls"
read -r -a t95_a <"$(mdir t95_enq_health_auth_override_unknown_admits)/args"
run_scenario -d "$(mdir t95_enq_health_auth_override_unknown_admits)" t95_enq_health_auth_override_unknown_admits 0 '^mq1\.' -- enqueue "${t95_a[@]}" --checkout "$t95_c_unk" --health-auth
assert_calls t95_enq_health_auth_override_unknown_admits 'enqueuePullRequest' 1

# 3. Verified health-only removal classification (exit 17) vs broken gate / spoof / incomplete (exit 10)
T95_BTREE=2222222222222222222222222222222222222222
T95_GHTREE=3333333333333333333333333333333333333333
T95_WFTREE=4444444444444444444444444444444444444444
T95_POL=7777777777777777777777777777777777777777
T95_CI=5555555555555555555555555555555555555555
T95_NIGHTLY=6666666666666666666666666666666666666666
T95_HTREE=dddddddddddddddddddddddddddddddddddddddd

t95_seed_tree_files() { # <dir>
  local d=$1
  cp "$t95_pmh_pol" "$d/policy.json"
  cp "$t95_pmh_ci" "$d/ci.yml"
  cp "$mb/nightly.yml" "$d/nightly.yml"
  cp "$eb/commit.json" "$d/commit-head.json"
  jq --arg b "$E_BASE" --arg tr "$T95_BTREE" '.sha = $b | .commit.tree.sha = $tr | .parents = [{sha: "0000000000000000000000000000000000000001"}]' \
    "$eb/commit.json" >"$d/commit-base.json"
  cp "$mb/tree-root.json" "$d/tree-root.json"
  cp "$mb/tree-github.json" "$d/tree-gh.json"
  cp "$mb/tree-workflows.json" "$d/tree-wf.json"
}

t95_wnew_hh() { # <name> <gpre> <hpre> <task> <gpost> <hpost> [other-conc] [with-trees: 1|0]
  local n=$1 gpre=$2 hpre=$3 task=$4 gpost=$5 hpost=$6 othc=${7:-success} trees=${8:-1} d
  wnew "$n" removed
  d=$(mdir "$n")
  t95_seed_tree_files "$d"
  mjq "$n" group-runs.json '.workflow_runs[0].conclusion = "failure"'
  t95_make_jobs "$d/hh-jobs.json" "$gpre" "$hpre" "$task" "$gpost" "$hpost" failure "$othc"
  madd "$n" hh.jobs "api repos/o/r/actions/runs/$E_RUN/attempts/1/jobs?per_page=100&page=1" hh-jobs.json
  if [ "$trees" = 1 ]; then
    madd "$n" hh.c1 "api repos/o/r/commits/$W_G" commit-head.json
    madd "$n" hh.c2 "api repos/o/r/commits/$E_BASE" commit-base.json
    madd "$n" hh.tb1 "api repos/o/r/git/trees/$T95_BTREE" tree-root.json
    madd "$n" hh.tb2 "api repos/o/r/git/trees/$T95_GHTREE" tree-gh.json
    madd "$n" hh.bp "$raw repos/o/r/git/blobs/$T95_POL" policy.json
    madd "$n" hh.th1 "api repos/o/r/git/trees/$T95_HTREE" tree-root.json
    madd "$n" hh.th2 "api repos/o/r/git/trees/$T95_GHTREE" tree-gh.json
    madd "$n" hh.th3 "api repos/o/r/git/trees/$T95_WFTREE" tree-wf.json
    madd "$n" hh.wf "$raw repos/o/r/git/blobs/$T95_CI" ci.yml
    madd "$n" hh.nt "$raw repos/o/r/git/blobs/$T95_NIGHTLY" nightly.yml
  fi
}

t95_wnew_hh t95_wait_health_hold_pre_17 success failure skipped skipped skipped
wrun -e 'health-hold: failed_checks by github-merge-queue' t95_wait_health_hold_pre_17 17 "^health-hold $W_HANDLE\$"
wreceipt t95_wait_health_hold_pre_17 '.outcome == "health-hold" and .recovery == "new-op"'

t95_wnew_hh t95_wait_health_hold_post_17 success skipped success success failure
wrun -e 'health-hold: failed_checks by github-merge-queue' t95_wait_health_hold_post_17 17 "^health-hold $W_HANDLE\$"
wreceipt t95_wait_health_hold_post_17 '.outcome == "health-hold" and .recovery == "new-op"'

# Broken gate / missing dep / unknown (Health gate fails directly, Health hold skipped) -> exit 10!
t95_wnew_hh t95_wait_broken_gate_is_10 failure skipped skipped skipped skipped success 0
wrun -e 'removed: failed_checks' t95_wait_broken_gate_is_10 10 "^removed $W_HANDLE\$"

# Setup step failure before gate -> exit 10!
t95_wnew_hh t95_wait_setup_failure_is_10 success failure skipped skipped skipped success 0
mjq t95_wait_setup_failure_is_10 hh-jobs.json '.jobs |= map(if .name == "ci-required" then .steps[0].conclusion = "failure" else . end)'
wrun -e 'removed: failed_checks' t95_wait_setup_failure_is_10 10 "^removed $W_HANDLE\$"

# Task failure (product failure or spoofing attempt) -> exit 10!
t95_wnew_hh t95_wait_task_spoof_is_10 success skipped failure skipped skipped success 0
wrun -e 'removed: failed_checks' t95_wait_task_spoof_is_10 10 "^removed $W_HANDLE\$"

# Another required lane failed -> exit 10!
t95_wnew_hh t95_wait_other_lane_failed_is_10 success failure skipped skipped skipped failure 1
wrun -e 'removed: failed_checks' t95_wait_other_lane_failed_is_10 10 "^removed $W_HANDLE\$"

# Incomplete/in-progress job -> exit 10 (incomplete evidence never earns health-only readmission)!
t95_wnew_hh t95_wait_incomplete_jobs_is_10 success failure skipped skipped skipped success 0
mjq t95_wait_incomplete_jobs_is_10 hh-jobs.json '.jobs |= map(if .name == "ci-desktop-web" then .status = "in_progress" | .conclusion = null else . end)'
wrun -e 'removed: failed_checks' t95_wait_incomplete_jobs_is_10 10 "^removed $W_HANDLE\$"

# Tampered ci.yml at head fails shape check -> exit 10!
t95_wnew_hh t95_wait_tampered_ci_is_10 success failure skipped skipped skipped success 1
cp "$t95_bad_gate" "$(mdir t95_wait_tampered_ci_is_10)/ci.yml"
wrun -e 'removed: failed_checks' t95_wait_tampered_ci_is_10 10 "^removed $W_HANDLE\$"

# status --attempt classifies verified health-hold cleanly
sattempt t95_status_health_hold removed
t95_seed_tree_files "$(mdir t95_status_health_hold)"
t95_make_jobs "$(mdir t95_status_health_hold)/lanes.json" success failure skipped skipped skipped failure
madd t95_status_health_hold hh.c1 "api repos/o/r/commits/$W_G" commit-head.json
madd t95_status_health_hold hh.c2 "api repos/o/r/commits/$E_BASE" commit-base.json
madd t95_status_health_hold hh.tb1 "api repos/o/r/git/trees/$T95_BTREE" tree-root.json
madd t95_status_health_hold hh.tb2 "api repos/o/r/git/trees/$T95_GHTREE" tree-gh.json
madd t95_status_health_hold hh.bp "$raw repos/o/r/git/blobs/$T95_POL" policy.json
madd t95_status_health_hold hh.th1 "api repos/o/r/git/trees/$T95_HTREE" tree-root.json
madd t95_status_health_hold hh.th2 "api repos/o/r/git/trees/$T95_GHTREE" tree-gh.json
madd t95_status_health_hold hh.th3 "api repos/o/r/git/trees/$T95_WFTREE" tree-wf.json
madd t95_status_health_hold hh.wf "$raw repos/o/r/git/blobs/$T95_CI" ci.yml
madd t95_status_health_hold hh.nt "$raw repos/o/r/git/blobs/$T95_NIGHTLY" nightly.yml
wrun -e 'health-hold: failed_checks' t95_status_health_hold 0 '^\{.*\}$'
sjson t95_status_health_hold '.outcome == "health-hold" and .recovery == "new-op"'

# Repeated verified health-hold removals + --health-readmit + preserved 1x --infra-retry & second-failure
t95_H1=$(henc "$(hjson MQE_h1 2026-12-11T04:41:00Z 22222222-2222-4222-8222-222222222221)")
t95_H2=$(henc "$(hjson MQE_h2 2026-12-11T04:45:00Z 22222222-2222-4222-8222-222222222222)")
t95_H3=$(henc "$(hjson MQE_h3 2026-12-11T04:50:00Z 22222222-2222-4222-8222-222222222223)")
t95_G1="c111111111111111111111111111111111111111"
t95_G2="c222222222222222222222222222222222222222"
t95_G3="c333333333333333333333333333333333333333"
t95_G4="c444444444444444444444444444444444444444"

t95_enq_hh_case() { # <name> <last> <timeline-json> <shas-spec> <exit> <re> <extra-args...>
  local n=$1 last=$2 tl=$3 spec=$4 rc=$5 re=$6
  shift 6
  t95_qnew_pmh "$n" "$last" "$t95_sha_green"
  mjq "$n" timeline.json ".data.repository.pullRequest.timelineItems.nodes += [$tl]"
  local d item sha rid ishh
  d=$(mdir "$n")
  t95_seed_tree_files "$d"
  qrender "$n"
  # Insert health-hold verification lines right after each timeline read (tl.2 and tl.3)
  local reps=1
  if [ "$last" = send ] || [ "$last" = final ]; then reps=2; fi
  local out_calls="$d/calls.new"
  : >"$out_calls"
  local tl_seen=0 line
  while IFS= read -r line; do
    printf '%s\n' "$line" >>"$out_calls"
    case $line in
      *REMOVED_FROM_MERGE_QUEUE_EVENT*)
        tl_seen=$((tl_seen + 1))
        if [ "$tl_seen" -ge 2 ] && [ $((tl_seen - 1)) -le "$reps" ]; then
          for item in $spec; do
            IFS=':' read -r sha rid ishh <<<"$item"
            jq --argjson id "$rid" --arg s "$sha" --arg b "gh-readonly-queue/main/pr-7-$E_BASE" \
              '.id = $id | .head_sha = $s | .head_branch = $b | .conclusion = "failure" | {total_count: 1, workflow_runs: [.]}' \
              "$eb/run.json" >"$d/gr-$rid.json"
            if [ "$ishh" = 1 ]; then
              t95_make_jobs "$d/jb-$rid.json" success failure skipped skipped skipped failure
            else
              t95_make_jobs "$d/jb-$rid.json" success skipped failure skipped skipped failure
            fi
            {
              printf 'api repos/o/r/actions/runs?event=merge_group&head_sha=%s&per_page=100&page=1 gr-%s.json\n' "$sha" "$rid"
              printf 'api repos/o/r/actions/runs/%s/attempts/1/jobs?per_page=100&page=1 jb-%s.json\n' "$rid" "$rid"
              if [ "$ishh" = 1 ]; then
                printf 'api repos/o/r/commits/%s commit-head.json\n' "$sha"
                printf 'api repos/o/r/commits/%s commit-base.json\n' "$E_BASE"
                printf 'api repos/o/r/git/trees/%s tree-root.json\n' "$T95_BTREE"
                printf 'api repos/o/r/git/trees/%s tree-gh.json\n' "$T95_GHTREE"
                printf '%s repos/o/r/git/blobs/%s policy.json\n' "$raw" "$T95_POL"
                printf 'api repos/o/r/git/trees/%s tree-root.json\n' "$T95_HTREE"
                printf 'api repos/o/r/git/trees/%s tree-gh.json\n' "$T95_GHTREE"
                printf 'api repos/o/r/git/trees/%s tree-wf.json\n' "$T95_WFTREE"
                printf '%s repos/o/r/git/blobs/%s ci.yml\n' "$raw" "$T95_CI"
                printf '%s repos/o/r/git/blobs/%s nightly.yml\n' "$raw" "$T95_NIGHTLY"
              fi
            } >>"$out_calls"
          done
        fi
        ;;
    esac
  done <"$d/calls"
  mv "$out_calls" "$d/calls"
  read -r -a t95_a <"$d/args"
  run_scenario -d "$d" "$n" "$rc" "$re" -- enqueue "${t95_a[@]}" --checkout "$t95_c_green" "$@"
}

t95_removed() {
  printf '{__typename: "RemovedFromMergeQueueEvent", createdAt: "%s", actor: {login: "%s"}, reason: "%s", beforeCommit: {oid: "%s"}}' "$1" "$3" "$2" "$4"
}

# 2x verified health-hold -> --health-readmit succeeds (repeated health holds allowed!)
t95_tl_2hh="$(added 2026-12-11T04:41:00Z), $(t95_removed 2026-12-11T04:42:00Z failed_checks github-merge-queue "$t95_G1"), $(added 2026-12-11T04:45:00Z), $(t95_removed 2026-12-11T04:46:00Z failed_checks github-merge-queue "$t95_G2")"
t95_enq_hh_case t95_enq_repeated_health_readmit_ok send "$t95_tl_2hh" "$t95_G1:50001:1 $t95_G2:50002:1" 0 '^mq1\.' --health-readmit "$t95_H2"
assert_calls t95_enq_repeated_health_readmit_ok 'enqueuePullRequest' 1

# 2x verified health-hold + 1x ordinary failure -> 1x --retry-of STILL allowed (receipt supplies group_sha per Decision 1)!
t95_tl_2hh_1fail="$t95_tl_2hh, $(added 2026-12-11T04:50:00Z), $(t95_removed 2026-12-11T04:52:00Z failed_checks github-merge-queue "$t95_G3")"
t95_n_keep=t95_enq_health_holds_preserve_infra_retry
t95_qnew_pmh "$t95_n_keep" send "$t95_sha_green"
mjq "$t95_n_keep" timeline.json ".data.repository.pullRequest.timelineItems.nodes += [$t95_tl_2hh_1fail]"
t95_seed_tree_files "$(mdir "$t95_n_keep")"
qrender "$t95_n_keep"
t95_d=$(mdir "$t95_n_keep")
: >"$t95_d/calls.new"
t95_tl_seen=0
while IFS= read -r t95_line; do
  printf '%s\n' "$t95_line" >>"$t95_d/calls.new"
  case $t95_line in
    *REMOVED_FROM_MERGE_QUEUE_EVENT*)
      t95_tl_seen=$((t95_tl_seen + 1))
      if [ "$t95_tl_seen" -ge 2 ] && [ "$t95_tl_seen" -le 3 ]; then
        for t95_item in "$t95_G1:50001:1" "$t95_G2:50002:1" "$t95_G3:50003:0"; do
          IFS=':' read -r t95_sha t95_rid t95_ishh <<<"$t95_item"
          jq --argjson id "$t95_rid" --arg s "$t95_sha" --arg b "gh-readonly-queue/main/pr-7-$E_BASE" \
            '.id = $id | .head_sha = $s | .head_branch = $b | .conclusion = "failure" | {total_count: 1, workflow_runs: [.]}' \
            "$eb/run.json" >"$t95_d/gr-$t95_rid.json"
          if [ "$t95_ishh" = 1 ]; then
            t95_make_jobs "$t95_d/jb-$t95_rid.json" success failure skipped skipped skipped failure
          else
            t95_make_jobs "$t95_d/jb-$t95_rid.json" success skipped failure skipped skipped failure
          fi
          {
            printf 'api repos/o/r/actions/runs?event=merge_group&head_sha=%s&per_page=100&page=1 gr-%s.json\n' "$t95_sha" "$t95_rid"
            printf 'api repos/o/r/actions/runs/%s/attempts/1/jobs?per_page=100&page=1 jb-%s.json\n' "$t95_rid" "$t95_rid"
            if [ "$t95_ishh" = 1 ]; then
              printf 'api repos/o/r/commits/%s commit-head.json\n' "$t95_sha"
              printf 'api repos/o/r/commits/%s commit-base.json\n' "$E_BASE"
              printf 'api repos/o/r/git/trees/%s tree-root.json\n' "$T95_BTREE"
              printf 'api repos/o/r/git/trees/%s tree-gh.json\n' "$T95_GHTREE"
              printf '%s repos/o/r/git/blobs/%s policy.json\n' "$raw" "$T95_POL"
              printf 'api repos/o/r/git/trees/%s tree-root.json\n' "$T95_HTREE"
              printf 'api repos/o/r/git/trees/%s tree-gh.json\n' "$T95_GHTREE"
              printf 'api repos/o/r/git/trees/%s tree-wf.json\n' "$T95_WFTREE"
              printf '%s repos/o/r/git/blobs/%s ci.yml\n' "$raw" "$T95_CI"
              printf '%s repos/o/r/git/blobs/%s nightly.yml\n' "$raw" "$T95_NIGHTLY"
            fi
          } >>"$t95_d/calls.new"
        done
      fi
      ;;
  esac
done <"$t95_d/calls"
mv "$t95_d/calls.new" "$t95_d/calls"
read -r -a t95_a <"$t95_d/args"
scenario_start "$t95_n_keep" "$t95_d"
t95_sdir="$sb/home/.local/state/mq/v1/$(hsha o/r)/7/$E_HEAD"
mkdir -p "$t95_sdir"
jq -cn --arg h "$t95_H3" --arg g "$t95_G3" '{v: 1, handle: $h, group_sha: $g, outcome: "removed"}' \
  >"$t95_sdir/receipt-$(hsha "$t95_H3").json"
scenario_run 0 '^mq1\.' -- enqueue "${t95_a[@]}" --checkout "$t95_c_green" --retry-of "$t95_H3" --infra-retry "runner crashed"
scenario_end
assert_calls "$t95_n_keep" 'enqueuePullRequest' 1

# 2x verified health-hold + 2x ordinary failure -> STILL refuses second-failure!
t95_tl_2hh_2fail="$t95_tl_2hh_1fail, $(added 2026-12-11T04:55:00Z), $(t95_removed 2026-12-11T04:57:00Z failed_checks github-merge-queue "$t95_G4")"
t95_enq_hh_case t95_enq_second_non_health_failure_still_refused hist "$t95_tl_2hh_2fail" "$t95_G1:50001:1 $t95_G2:50002:1 $t95_G3:50003:0 $t95_G4:50004:0" 15 '^refused: second-failure' --retry-of "$t95_H3" --infra-retry "runner crashed again"
assert_calls t95_enq_second_non_health_failure_still_refused 'enqueuePullRequest' 0

# --health-readmit after ordinary failure -> refused!
t95_tl_1fail="$(added 2026-12-11T04:41:00Z), $(t95_removed 2026-12-11T04:42:00Z failed_checks github-merge-queue "$t95_G1")"
t95_enq_hh_case t95_enq_health_readmit_after_ordinary_failure_refused hist "$t95_tl_1fail" "$t95_G1:50001:0" 15 '^refused: health-readmit-without-health-hold$' --health-readmit "$t95_H1"

# --retry-of after verified health-hold -> refused so caller doesn't waste 1x infra retry!
t95_tl_1hh="$(added 2026-12-11T04:41:00Z), $(t95_removed 2026-12-11T04:42:00Z failed_checks github-merge-queue "$t95_G1")"
t95_enq_hh_case t95_enq_infra_retry_after_health_hold_refused hist "$t95_tl_1hh" "$t95_G1:50001:1" 15 '^refused: health-hold-needs-health-readmit' --retry-of "$t95_H1" --infra-retry "not infra"

# 4. --live and --group-sha (including cross-attempt misattribution regression)
run_scenario -e '^mq: status: --live requires --attempt HANDLE' t95_status_live_needs_attempt 2 '^$' -- status --live
run_scenario -e '^mq: status: --group-sha requires --attempt HANDLE' t95_status_gsha_needs_attempt 2 '^$' -- status --group-sha "$W_G"
run_scenario -e '^mq: status: --group-sha must be a 40-hex' t95_status_gsha_bad 2 '^$' -- status --attempt "$W_HANDLE" --group-sha notasha
run_scenario -e '^mq: wait: --group-sha must be a 40-hex' t95_wait_gsha_bad 2 '^$' -- wait "$W_HANDLE" --group-sha notasha

# --live bypasses cached local receipt outcome
sattempt t95_status_live_bypasses_cache merged
mresp t95_status_live_bypasses_cache landed 500
qrender t95_status_live_bypasses_cache
scenario_start t95_status_live_bypasses_cache "$(mdir t95_status_live_bypasses_cache)"
mkdir -p "$sb/$W_STATE_REL"
jq -cn --arg h "$W_HANDLE" '{v: 1, handle: $h, outcome: "merged", recovery: "none", group_commits: []}' \
  >"$sb/$W_STATE_REL/receipt-$(hsha "$W_HANDLE").json"
scenario_run -e 'outcome not known: compare-500' 0 '^\{.*\}$' -- status --attempt "$W_HANDLE" --live
scenario_end
sjson t95_status_live_bypasses_cache "keys_unsorted == $S_KEYS and .outcome == null and .recovery == \"resume\" and (.unavailable | index(\"outcome\")) != null"

# Two admissions on same PR head: Attempt 1 (W_AT, W_X) removed; Attempt 2 (04:10:00Z, W_G) merged.
t95_H_M2=$(henc "$(wjson MQE_m2 2026-12-11T04:10:00Z 22222222-2222-4222-8222-222222222299)")
t95_tl_two_attempts="[$(wremoved failed_checks github-merge-queue "$W_X"),
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"2026-12-11T04:10:00Z\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}},
  {__typename: \"RemovedFromMergeQueueEvent\", createdAt: \"2026-12-11T04:15:00Z\", reason: \"merged\", actor: {login: \"github-merge-queue\"}, beforeCommit: {oid: \"$W_G\"}},
  {__typename: \"MergedEvent\", createdAt: \"2026-12-11T04:15:01Z\", commit: {oid: \"$W_G\"}}]"

# Attempt 1 with its own group SHA W_X -> cleanly attributed as removed!
sattempt t95_status_gsha_attempt1_ok removed
mjq t95_status_gsha_attempt1_ok entry-gone.json ".data.repository.pullRequest.state = \"MERGED\" | .data.repository.pullRequest.mergeCommit = {oid: \"$W_G\"}"
wtl t95_status_gsha_attempt1_ok timeline.json "$t95_tl_two_attempts"
medit t95_status_gsha_attempt1_ok gcommit 2 "api repos/o/r/commits/$W_X"
medit t95_status_gsha_attempt1_ok c.g 2 "api repos/o/r/actions/runs?event=merge_group&head_sha=$W_X&per_page=100&page=1"
mjq t95_status_gsha_attempt1_ok group-runs.json ".workflow_runs[0].head_sha = \"$W_X\""
printf 'status --attempt %s --group-sha %s\n' "$W_HANDLE" "$W_X" >"$(mdir t95_status_gsha_attempt1_ok)/args"
wrun t95_status_gsha_attempt1_ok 0 '^\{.*\}$'
sjson t95_status_gsha_attempt1_ok ".outcome == \"removed\" and .group_sha == \"$W_X\" and .landed_sha == null"

# Attempt 2 with its own group SHA W_G -> cleanly attributed and live-verified as merged!
sattempt t95_status_gsha_attempt2_ok merged
medit t95_status_gsha_attempt2_ok e.gone 2 'api graphql *node(id:*-f entry=MQE_m2'
wtl t95_status_gsha_attempt2_ok timeline.json "$t95_tl_two_attempts"
printf 'status --attempt %s --group-sha %s\n' "$t95_H_M2" "$W_G" >"$(mdir t95_status_gsha_attempt2_ok)/args"
wrun t95_status_gsha_attempt2_ok 0 '^\{.*\}$'
sjson t95_status_gsha_attempt2_ok ".outcome == \"merged\" and .group_sha == \"$W_G\" and .landed_sha == \"$W_G\""

# CRITICAL REGRESSION: Attempt 1 handle + Attempt 2's valid merged group SHA W_G -> MUST escalate, NEVER false merged!
sattempt t95_status_gsha_cross_attempt_rejected gone-none
mjq t95_status_gsha_cross_attempt_rejected entry-gone.json ".data.repository.pullRequest.state = \"MERGED\" | .data.repository.pullRequest.mergeCommit = {oid: \"$W_G\"}"
wtl t95_status_gsha_cross_attempt_rejected timeline.json "$t95_tl_two_attempts"
printf 'status --attempt %s --group-sha %s\n' "$W_HANDLE" "$W_G" >"$(mdir t95_status_gsha_cross_attempt_rejected)/args"
wrun -e 'does not match the attributed admission' t95_status_gsha_cross_attempt_rejected 0 '^\{.*\}$'
sjson t95_status_gsha_cross_attempt_rejected '.outcome == null and .recovery == "escalate" and .landed_sha == null'

# Same cross-attempt regression in mq wait: exits 20 escalate, zero false merged!
wnew t95_wait_gsha_cross_attempt_rejected none
mdrop t95_wait_gsha_cross_attempt_rejected e.live
mjq t95_wait_gsha_cross_attempt_rejected entry-gone.json ".data.repository.pullRequest.state = \"MERGED\" | .data.repository.pullRequest.mergeCommit = {oid: \"$W_G\"}"
wtl t95_wait_gsha_cross_attempt_rejected timeline.json "$t95_tl_two_attempts"
printf 'wait %s --group-sha %s --result result.json\n' "$W_HANDLE" "$W_G" >"$(mdir t95_wait_gsha_cross_attempt_rejected)/args"
wrun -e 'does not match the attributed admission' t95_wait_gsha_cross_attempt_rejected 20 "$(wout indeterminate)"
assert_json t95_wait_gsha_cross_attempt_rejected cwd/result.json '.outcome == "indeterminate" and .recovery == "escalate"'

# Ambiguous timestamp (two admissions within 1s of W_AT) with --group-sha -> escalates!
sattempt t95_status_gsha_ambiguous_timestamp gone-none
wtl t95_status_gsha_ambiguous_timestamp timeline.json "[$(wremoved failed_checks github-merge-queue "$W_X"),
  {__typename: \"AddedToMergeQueueEvent\", createdAt: \"2026-12-11T03:54:51Z\", actor: {login: \"the-sarge\"}, enqueuer: {login: \"the-sarge\"}},
  $(wremoved failed_checks github-merge-queue "$W_Z")]"
printf 'status --attempt %s --group-sha %s\n' "$W_HANDLE" "$W_X" >"$(mdir t95_status_gsha_ambiguous_timestamp)/args"
wrun -e 'cannot be uniquely attributed' t95_status_gsha_ambiguous_timestamp 0 '^\{.*\}$'
sjson t95_status_gsha_ambiguous_timestamp '.outcome == null and .recovery == "escalate"'

printf '%s passed, %s failed\n' "$passed" "$failed"
completed=1
[ "$failed" -eq 0 ]
