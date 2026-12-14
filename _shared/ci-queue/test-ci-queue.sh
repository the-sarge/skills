#!/usr/bin/env bash
# Tests for the canonical in-run CI scripts: placeholder.sh (the Placeholder step body)
# and policy.sh (vendored as scripts/ci-queue-policy.sh). Offline: every gh call goes
# to the sequenced fake gh shared with test-mq.sh (../scripts/testdata/mq/fake-gh,
# calls-file format in its header). Runs under macOS /bin/bash 3.2 and Linux bash;
# the scripts run under the same interpreter as this file ($BASH).
#
# Each case gets a fresh fixture directory ($fx: the fake's `calls` file and response
# files, written by the case) and sandbox; it fails on a wrong exit status, stdout not
# matching the case's ERE (any line; '^$' asserts an empty stdout), an unexpected gh
# call, or a calls line left unconsumed.
#
# shellcheck disable=SC2016 # jq programs and snippets are single-quoted on purpose
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd -P)
fake_gh="$here/../scripts/testdata/mq/fake-gh"
example="$here/../scripts/testdata/mq/policy.example.json"
rules="$here/testdata/rules.json"
policy_sh="$here/policy.sh"
placeholder_sh="$here/placeholder.sh"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
# Nothing from the caller's environment steers the scripts, gh or the fake.
unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO GITHUB_REPOSITORY GITHUB_EVENT_PATH GITHUB_BASE_REF \
  MQ_BASE_SHA MQ_BASE_REF MQ_TEST_SCENARIO MQ_TEST_STATE MQ_TEST_CALLS

t=$(mktemp -d)
t=$(cd "$t" && pwd -P)
# Fail closed on an early exit (see test-mq.sh: bash 3.2 can reset $? in the trap).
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
matches() { # <regex> <file>: some line matches; an empty file is one empty line
  if [ -s "$2" ]; then grep -Eq -- "$1" "$2"; else grep -Eq -- "$1" <<<''; fi
}

case_name=
fx=
sb=
case_start() { # <name>
  case_name=$1
  fx="$t/fx/$1"
  sb="$t/sb/$1"
  [ ! -e "$fx" ] || harness_bug "duplicate case name: $1"
  mkdir -p "$fx" "$sb/bin" "$sb/state" "$sb/cwd"
  : >"$fx/calls"
  : >"$sb/calls.log"
  printf "#!/bin/sh\nexec '%s' '%s' \"\$@\"\n" "$BASH" "$fake_gh" >"$sb/bin/gh"
  chmod +x "$sb/bin/gh"
}
call() { printf '%s %s\n' "$1" "$2" >>"$fx/calls"; } # <argv-glob> <response>

case_run() { # [-C dir] <exit> <stdout-regex> -- [VAR=value...] <command...>
  local cwd="$sb/cwd" want_rc want_out rc=0 unconsumed
  if [ "${1:-}" = -C ]; then
    cwd=$2
    shift 2
  fi
  if [ $# -lt 4 ] || [ "$3" != -- ]; then harness_bug "$case_name: want <exit> <stdout-regex> -- <command>"; fi
  want_rc=$1 want_out=$2
  shift 3
  : >"$sb/problems"
  (cd "$cwd" && env PATH="$sb/bin:$PATH" HOME="$sb" MQ_TEST_SCENARIO="$fx" MQ_TEST_STATE="$sb/state" \
    MQ_TEST_CALLS="$sb/calls.log" "$@" >"$sb/out" 2>"$sb/err" </dev/null) || rc=$?
  [ "$rc" = "$want_rc" ] || printf 'exit %s, want %s\n' "$rc" "$want_rc" >>"$sb/problems"
  matches "$want_out" "$sb/out" || printf 'stdout does not match /%s/\n' "$want_out" >>"$sb/problems"
  if [ -s "$sb/state/errors" ]; then sed 's/^/fake gh: /' "$sb/state/errors" >>"$sb/problems"; fi
  if unconsumed=$(MQ_TEST_SCENARIO="$fx" MQ_TEST_STATE="$sb/state" MQ_TEST_CALLS=/dev/null \
    "$BASH" "$fake_gh" __mq_unconsumed 2>&1); then
    [ -z "$unconsumed" ] || printf '%s\n' "$unconsumed" | sed 's/^/fake gh: /' >>"$sb/problems"
  else
    printf 'fake gh: cannot list unconsumed lines: %s\n' "$unconsumed" >>"$sb/problems"
  fi
  if [ -s "$sb/problems" ]; then
    { printf 'stdout:\n'; sed 's/^/  | /' "$sb/out"; printf 'stderr:\n'; sed 's/^/  | /' "$sb/err"; } >>"$sb/problems"
    not_ok "$case_name" "$sb/problems"
  else
    ok "$case_name"
  fi
}

assert_calls() { # <case> <regex> <count>: lines of the case's call log matching <regex>
  local log="$t/sb/$1/calls.log" n
  n=$(grep -Ec -- "$2" "$log" || true)
  if [ "$n" = "$3" ]; then
    ok "$1: $3 calls match /$2/"
  else
    sed 's/^/call log: /' "$log" >"$t/assert.detail"
    not_ok "$1: $n calls match /$2/, want $3" "$t/assert.detail"
  fi
}

# --- fixtures -----------------------------------------------------------------------
# Rules variants: rules_variant <name> <jq filter over testdata/rules.json>.
mkdir -p "$t/rules"
rules_variant() { jq "$2" "$rules" >"$t/rules/$1.json"; }
rsc='(.[] | select(.type == "required_status_checks") | .parameters)'
mqr='(.[] | select(.type == "merge_queue") | .parameters)'
prr='(.[] | select(.type == "pull_request") | .parameters)'
rules_variant ok '.'
rules_variant candidate_only "$rsc.required_status_checks |= map(select(.context != \"ci-desktop-windows\"))"
rules_variant four_checks "$rsc.required_status_checks |= .[0:4]"
rules_variant wrong_integration "$rsc.required_status_checks[1].integration_id = 12345"
rules_variant extra_check "$rsc.required_status_checks += [{\"context\": \"ci-extra\", \"integration_id\": 15368}]"
rules_variant wrong_queue_params "$mqr.max_entries_to_build = 5"
rules_variant missing_merge_queue_rule 'map(select(.type != "merge_queue"))'
rules_variant two_queue_rules '. + [.[] | select(.type == "merge_queue") | .ruleset_id = 202]'
rules_variant missing_deletion 'map(select(.type != "deletion"))'
rules_variant missing_non_fast_forward 'map(select(.type != "non_fast_forward"))'
rules_variant missing_pull_request_rule 'map(select(.type != "pull_request"))'
rules_variant missing_required_status_checks_rule 'map(select(.type != "required_status_checks"))'
rules_variant strict_on "$rsc.strict_required_status_checks_policy = true"
# A second contributing rule that only sets strictness still makes the union strict.
rules_variant strict_on_in_second_rule '. + [.[] | select(.type == "required_status_checks") | .ruleset_id = 303 | .parameters.strict_required_status_checks_policy = true | .parameters.required_status_checks |= .[0:1]]'
rules_variant union_across_rules '(map(select(.type != "required_status_checks"))) + [(.[] | select(.type == "required_status_checks") | .parameters.required_status_checks |= .[0:3]), (.[] | select(.type == "required_status_checks") | .ruleset_id = 303 | .parameters.required_status_checks |= .[3:])]'
rules_variant merge_methods_widened "$prr.allowed_merge_methods = [\"merge\", \"squash\"]"
rules_variant strict_field_missing "$rsc |= del(.strict_required_status_checks_policy)"
rules_variant merge_methods_field_missing "$prr |= del(.allowed_merge_methods)"
rules_variant integration_id_missing "$rsc.required_status_checks[4] |= del(.integration_id)"
# A present integration_id that is neither null nor a number is unreadable, never a pin.
rules_variant integration_id_not_number "$rsc.required_status_checks[4].integration_id = \"15368\""
rules_variant queue_param_missing "$mqr |= del(.check_response_timeout_minutes)"
rules_variant not_a_list '{"message": "not a list"}'
# One hundred rules on page 1 (padding with an extra active rule type), the queue rule on page 2.
rules_variant page1 '[.[] | select(.type != "merge_queue")] + [range(96) | {type: "required_linear_history", ruleset_id: 404}]'
rules_variant page2 '[.[] | select(.type == "merge_queue")]'
# Every rule the policy needs on page 1, padded to a full page of 100: a page 2 follows.
rules_variant page1_complete '. + [range(100 - length) | {type: "required_linear_history", ruleset_id: 404}]'
[ "$(jq length "$t/rules/page1_complete.json")" = 100 ] || harness_bug "page1_complete fixture must hold exactly 100 rules"
[ "$(jq length "$t/rules/page1.json")" = 100 ] || harness_bug "page1 fixture must hold exactly 100 rules"

# Rules mismatches every check must reject, with the line it prints.
mismatches='four_checks	^rules: required check ci-desktop-web is not required$
wrong_integration	^rules: required check ci-native-linux-arm64 has integration_id 12345, want 15368$
extra_check	^rules: unexpected required check ci-extra$
wrong_queue_params	^rules: merge_queue max_entries_to_build is 5, want 1$
missing_merge_queue_rule	^rules: no merge_queue rule$
two_queue_rules	^rules: 2 merge_queue rules, want 1$
missing_deletion	^rules: no deletion rule$
missing_non_fast_forward	^rules: no non_fast_forward rule$
missing_pull_request_rule	^rules: no pull_request rule$
missing_required_status_checks_rule	^rules: no required_status_checks rule$
strict_on	^rules: strict_required_status_checks_policy is true, want false$
strict_on_in_second_rule	^rules: strict_required_status_checks_policy is true, want false$
merge_methods_widened	^rules: pull_request allowed_merge_methods is \["merge","squash"\], want \["squash"\]$
strict_field_missing	^rules: strict_required_status_checks_policy \(ruleset 101\) is missing from the rules response$
merge_methods_field_missing	^rules: pull_request allowed_merge_methods \(ruleset 101\) is missing from the rules response$
integration_id_missing	^rules: required check ci-desktop-web has no source pin, want integration_id 15368$
integration_id_not_number	^rules: integration_id of required check "ci-desktop-web" \(ruleset 101\) is missing from the rules response$
queue_param_missing	^rules: merge_queue check_response_timeout_minutes is missing from the rules response$
not_a_list	^ci-queue-policy: rules page 1 for main is not a list$'

base_sha=1111111111111111111111111111111111111111
printf '{"pull_request": {"base": {"sha": "%s", "ref": "main"}}}\n' "$base_sha" >"$t/event.json"
printf '{"pull_request": {"base": {"ref": "main"}}}\n' >"$t/event-no-sha.json"
printf '{"pull_request": {"base": {"sha": "%s", "ref": "main"}}}\n' "${base_sha:0:12}" >"$t/event-short-sha.json"
printf '{"pull_request": {"base": {"sha": "%s", "ref": "main"}}}\n' "$(printf '%s' "$base_sha" | tr 1 G)" >"$t/event-bad-sha.json"
contents="api -H Accept: application/vnd.github.raw+json repos/o/r/contents"
rules_call="api repos/o/r/rules/branches/main?per_page=100&page=1"

# --- placeholder.sh -----------------------------------------------------------------
# Run in an empty working directory, as before checkout.
ph_env=(GH_TOKEN=tok GITHUB_REPOSITORY=o/r GITHUB_EVENT_PATH="$t/event.json" GITHUB_BASE_REF=main)
ph_start() { # <name>: the two contents reads every placeholder run makes first
  case_start "$1"
  cp "$policy_sh" "$fx/policy-sh.txt"
  cp "$example" "$fx/policy.json"
  call "$contents/scripts/ci-queue-policy.sh?ref=$base_sha" policy-sh.txt
  call "$contents/.github/merge-queue.json?ref=$base_sha" policy.json
}

ph_start placeholder_match_ok
cp "$t/rules/ok.json" "$fx/rules.json"
call "$rules_call" rules.json
case_run 0 '^ci-queue-policy: the merge queue is in force at main; the full gate runs in the queue$' -- \
  "${ph_env[@]}" "$BASH" "$placeholder_sh"
assert_calls placeholder_match_ok '^gh api repos/o/r/rules/branches/main\?per_page=100&page=1$' 1

ph_start placeholder_rules_later_page
cp "$t/rules/page1.json" "$fx/page1.json"
cp "$t/rules/page2.json" "$fx/page2.json"
call "$rules_call" page1.json
call "api repos/o/r/rules/branches/main?per_page=100&page=2" page2.json
case_run 0 '^ci-queue-policy: the merge queue is in force' -- "${ph_env[@]}" "$BASH" "$placeholder_sh"

# A continuation page is exactly one JSON list (C-003): 100 conforming rules followed by a
# blank or two-document page fail, as an unreadable page; an empty list ends the read.
# rules_continuation <page 2 body>: page 1 complete, then that page 2.
rules_continuation() {
  cp "$t/rules/page1_complete.json" "$fx/page1.json"
  printf '%s' "$1" >"$fx/page2.json"
  call "$rules_call" page1.json
  call "api repos/o/r/rules/branches/main?per_page=100&page=2" page2.json
}
ph_start placeholder_rules_full_page_then_empty_ok
rules_continuation $'[]\n'
case_run 0 '^ci-queue-policy: the merge queue is in force' -- "${ph_env[@]}" "$BASH" "$placeholder_sh"
for c in blank two_documents; do
  ph_start "placeholder_rules_continuation_unreadable_$c"
  if [ "$c" = blank ]; then rules_continuation $' \n'; else rules_continuation $'[]\n[]\n'; fi
  case_run 1 '^ci-queue-policy: rules page 2 for main is not a list$' -- "${ph_env[@]}" "$BASH" "$placeholder_sh"
done

# The fetched policy script is empty (a successful zero-byte contents response): the
# step fails before running it, never passes on an empty script (C-011).
case_start placeholder_empty_policy_script
: >"$fx/empty.txt"
call "$contents/scripts/ci-queue-policy.sh?ref=$base_sha" empty.txt
case_run 1 "^ci-queue-placeholder: scripts/ci-queue-policy.sh at the base $base_sha is empty\$" -- \
  "${ph_env[@]}" "$BASH" "$placeholder_sh"

while IFS=$'\t' read -r variant line; do
  ph_start "placeholder_$variant"
  cp "$t/rules/$variant.json" "$fx/rules.json"
  call "$rules_call" rules.json
  case_run 1 "$line" -- "${ph_env[@]}" "$BASH" "$placeholder_sh"
done <<<"$mismatches"

case_start placeholder_missing_token
case_run 1 '^ci-queue-placeholder: GH_TOKEN is not set$' -- \
  GITHUB_REPOSITORY=o/r GITHUB_EVENT_PATH="$t/event.json" GITHUB_BASE_REF=main "$BASH" "$placeholder_sh"
case_start placeholder_missing_repository
case_run 1 '^ci-queue-placeholder: GITHUB_REPOSITORY is not set$' -- \
  GH_TOKEN=tok GITHUB_EVENT_PATH="$t/event.json" GITHUB_BASE_REF=main "$BASH" "$placeholder_sh"
case_start placeholder_missing_base_ref
case_run 1 '^ci-queue-placeholder: GITHUB_BASE_REF is not set$' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r GITHUB_EVENT_PATH="$t/event.json" "$BASH" "$placeholder_sh"
case_start placeholder_missing_event
case_run 1 '^ci-queue-placeholder: GITHUB_EVENT_PATH does not name the event file$' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r GITHUB_EVENT_PATH="$t/nope.json" GITHUB_BASE_REF=main "$BASH" "$placeholder_sh"
for ev in no-sha short-sha bad-sha; do
  case_start "placeholder_base_sha_$ev"
  case_run 1 '^ci-queue-placeholder: the event has no 40-hex pull_request.base.sha$' -- \
    GH_TOKEN=tok GITHUB_REPOSITORY=o/r GITHUB_EVENT_PATH="$t/event-$ev.json" GITHUB_BASE_REF=main "$BASH" "$placeholder_sh"
done

# The bootstrap cannot fetch the base's vendored policy script: absent (404) or unreadable.
for status in 404 500 403 transport; do
  case_start "placeholder_policy_script_unreadable_$status"
  call "$contents/scripts/ci-queue-policy.sh?ref=$base_sha" "$status"
  case_run 1 "^ci-queue-placeholder: cannot read scripts/ci-queue-policy.sh at the base $base_sha\$" -- \
    "${ph_env[@]}" "$BASH" "$placeholder_sh"
done
# The bootstrap runs the fetched script with its own interpreter, never a `bash` from PATH.
ph_start placeholder_runs_policy_with_its_own_bash
cp "$t/rules/ok.json" "$fx/rules.json"
call "$rules_call" rules.json
printf '#!/bin/sh\necho "bash from PATH"\nexit 97\n' >"$sb/bin/bash"
chmod +x "$sb/bin/bash"
case_run 0 '^ci-queue-policy: the merge queue is in force' -- "${ph_env[@]}" "$BASH" "$placeholder_sh"
# The base carries only the pending policy (or none): the placeholder fails.
case_start placeholder_missing_base_policy
cp "$policy_sh" "$fx/policy-sh.txt"
call "$contents/scripts/ci-queue-policy.sh?ref=$base_sha" policy-sh.txt
call "$contents/.github/merge-queue.json?ref=$base_sha" 404
case_run 1 "^ci-queue-policy: no active policy .github/merge-queue.json at the base $base_sha\$" -- \
  "${ph_env[@]}" "$BASH" "$placeholder_sh"
case_start placeholder_unreadable_policy
cp "$policy_sh" "$fx/policy-sh.txt"
call "$contents/scripts/ci-queue-policy.sh?ref=$base_sha" policy-sh.txt
call "$contents/.github/merge-queue.json?ref=$base_sha" 500
case_run 1 "^ci-queue-policy: cannot read .github/merge-queue.json at the base $base_sha\$" -- \
  "${ph_env[@]}" "$BASH" "$placeholder_sh"
# A 403 can be a secondary rate limit: unreadable, never an answer.
case_start placeholder_forbidden_policy
cp "$policy_sh" "$fx/policy-sh.txt"
call "$contents/scripts/ci-queue-policy.sh?ref=$base_sha" policy-sh.txt
call "$contents/.github/merge-queue.json?ref=$base_sha" 403
case_run 1 "^ci-queue-policy: cannot read .github/merge-queue.json at the base $base_sha\$" -- \
  "${ph_env[@]}" "$BASH" "$placeholder_sh"
ph_start placeholder_invalid_base_policy
jq '.version = 2' "$example" >"$fx/policy.json"
case_run 1 '^base policy: version: got 2, want 1$' -- "${ph_env[@]}" "$BASH" "$placeholder_sh"
for status in 500 403 transport; do
  ph_start "placeholder_rules_unreadable_$status"
  call "$rules_call" "$status"
  case_run 1 '^ci-queue-policy: cannot read the rules for main$' -- "${ph_env[@]}" "$BASH" "$placeholder_sh"
done

# --- policy.sh group ----------------------------------------------------------------
# A fixture checkout: the base commit carries the base policy, HEAD a distinct valid
# candidate policy (without the ci-desktop-windows lane), so a pass proves the live
# rules were compared with the base policy.
jq '.required_checks -= ["ci-desktop-windows"] | del(.lanes["ci-desktop-windows"])' "$example" >"$t/candidate.json"
mkrepo() { # <dir> <base: file|-> <head: file|-> [head-pending-file] [base-pending-file]
  local d=$1
  mkdir -p "$d/.github"
  git -C "$d" init -q
  if [ "$2" != - ]; then cp "$2" "$d/.github/merge-queue.json"; fi
  if [ -n "${5:-}" ]; then cp "$5" "$d/.github/merge-queue.pending.json"; fi
  printf 'base\n' >"$d/README"
  git -C "$d" add -A
  git -C "$d" commit -q -m base
  git -C "$d" rm -q --cached --ignore-unmatch .github/merge-queue.json .github/merge-queue.pending.json
  rm -f "$d/.github/merge-queue.json" "$d/.github/merge-queue.pending.json"
  if [ "$3" != - ]; then cp "$3" "$d/.github/merge-queue.json"; fi
  if [ -n "${4:-}" ]; then cp "$4" "$d/.github/merge-queue.pending.json"; fi
  printf 'candidate\n' >"$d/README"
  git -C "$d" add -A
  git -C "$d" commit -q -m candidate
}
mkrepo "$t/repo" "$example" "$t/candidate.json"
base=$(git -C "$t/repo" rev-parse HEAD~1)
printf '{not json\n' >"$t/not-json.json"
jq '.version = 2' "$example" >"$t/version-2.json"
mkrepo "$t/repo-no-base-policy" - "$t/candidate.json"
mkrepo "$t/repo-pending-only-base" - "$t/candidate.json" "" "$example"
mkrepo "$t/repo-no-candidate" "$example" -
mkrepo "$t/repo-candidate-pending" "$example" "$t/candidate.json" "$example"
mkrepo "$t/repo-candidate-invalid" "$example" "$t/version-2.json"
mkrepo "$t/repo-candidate-not-json" "$example" "$t/not-json.json"
mkrepo "$t/repo-base-invalid" "$t/version-2.json" "$t/candidate.json"
# A candidate without the ci-required mapping its checks declare (C-018), and one holding
# two policy objects (C-002): each is rejected before the rules are read.
jq 'del(.task_map["ci-required"])' "$example" >"$t/no-ci-required-map.json"
{ cat "$example"; jq '.lanes["ci-desktop-web"].timeout_minutes += 1' "$example"; } >"$t/two-policies.json"
mkrepo "$t/repo-candidate-no-ci-required-map" "$example" "$t/no-ci-required-map.json"
mkrepo "$t/repo-candidate-two-policies" "$example" "$t/two-policies.json"
base_of() { git -C "$1" rev-parse HEAD~1; }

g_env() { # <repo>: the environment of the Queue policy step for that checkout
  g=(GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA="$(base_of "$1")" MQ_BASE_REF=refs/heads/main)
}
g_env "$t/repo"

case_start group_match_ok
cp "$t/rules/ok.json" "$fx/rules.json"
call "$rules_call" rules.json
case_run -C "$t/repo" 0 '^ci-queue-policy: the merge queue matches the approved policy at main$' -- \
  "${g[@]}" "$BASH" "$policy_sh" group
assert_calls group_match_ok '^gh api repos/o/r/rules/branches/main\?per_page=100&page=1$' 1
assert_calls group_match_ok '^gh ' 1

case_start group_rules_match_candidate_only
cp "$t/rules/candidate_only.json" "$fx/rules.json"
call "$rules_call" rules.json
case_run -C "$t/repo" 1 '^rules: required check ci-desktop-windows is not required$' -- \
  "${g[@]}" "$BASH" "$policy_sh" group

case_start group_union_across_rules_ok
cp "$t/rules/union_across_rules.json" "$fx/rules.json"
call "$rules_call" rules.json
case_run -C "$t/repo" 0 '^ci-queue-policy: the merge queue matches' -- "${g[@]}" "$BASH" "$policy_sh" group

case_start group_rules_later_page
cp "$t/rules/page1.json" "$fx/page1.json"
cp "$t/rules/page2.json" "$fx/page2.json"
call "$rules_call" page1.json
call "api repos/o/r/rules/branches/main?per_page=100&page=2" page2.json
case_run -C "$t/repo" 0 '^ci-queue-policy: the merge queue matches' -- "${g[@]}" "$BASH" "$policy_sh" group

case_start group_rules_full_page_then_empty_ok
rules_continuation $'[]\n'
case_run -C "$t/repo" 0 '^ci-queue-policy: the merge queue matches' -- "${g[@]}" "$BASH" "$policy_sh" group
for c in blank two_documents; do
  case_start "group_rules_continuation_unreadable_$c"
  if [ "$c" = blank ]; then rules_continuation $' \n'; else rules_continuation $'[]\n[]\n'; fi
  case_run -C "$t/repo" 1 '^ci-queue-policy: rules page 2 for main is not a list$' -- "${g[@]}" "$BASH" "$policy_sh" group
done

case_start group_branch_name_is_encoded
cp "$t/rules/ok.json" "$fx/rules.json"
call "api repos/o/r/rules/branches/release%2F1?per_page=100&page=1" rules.json
case_run -C "$t/repo" 0 '^ci-queue-policy: the merge queue matches the approved policy at release/1$' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA="$base" MQ_BASE_REF=refs/heads/release/1 "$BASH" "$policy_sh" group

while IFS=$'\t' read -r variant line; do
  case_start "group_$variant"
  cp "$t/rules/$variant.json" "$fx/rules.json"
  call "$rules_call" rules.json
  case_run -C "$t/repo" 1 "$line" -- "${g[@]}" "$BASH" "$policy_sh" group
done <<<"$mismatches"

for status in 500 403 transport; do
  case_start "group_rules_unreadable_$status"
  call "$rules_call" "$status"
  case_run -C "$t/repo" 1 '^ci-queue-policy: cannot read the rules for main$' -- "${g[@]}" "$BASH" "$policy_sh" group
done

# Missing or malformed inputs: no gh call is made.
case_start group_missing_token
case_run -C "$t/repo" 1 '^ci-queue-policy: GH_TOKEN is not set$' -- \
  GITHUB_REPOSITORY=o/r MQ_BASE_SHA="$base" MQ_BASE_REF=main "$BASH" "$policy_sh" group
case_start group_missing_repository
case_run -C "$t/repo" 1 '^ci-queue-policy: GITHUB_REPOSITORY is not set$' -- \
  GH_TOKEN=tok MQ_BASE_SHA="$base" MQ_BASE_REF=main "$BASH" "$policy_sh" group
case_start group_invalid_repository
case_run -C "$t/repo" 1 '^ci-queue-policy: GITHUB_REPOSITORY is not OWNER/NAME: o/r/x$' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r/x MQ_BASE_SHA="$base" MQ_BASE_REF=main "$BASH" "$policy_sh" group
case_start group_empty_base_sha
case_run -C "$t/repo" 1 '^ci-queue-policy: MQ_BASE_SHA is not a 40-hex commit SHA: $' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA= MQ_BASE_REF=main "$BASH" "$policy_sh" group
case_start group_malformed_base_sha
case_run -C "$t/repo" 1 '^ci-queue-policy: MQ_BASE_SHA is not a 40-hex commit SHA: main$' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA=main MQ_BASE_REF=main "$BASH" "$policy_sh" group
case_start group_unknown_base_sha
case_run -C "$t/repo" 1 "^ci-queue-policy: MQ_BASE_SHA $base_sha is not a commit in this checkout\$" -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA="$base_sha" MQ_BASE_REF=main "$BASH" "$policy_sh" group
case_start group_missing_base_ref
case_run -C "$t/repo" 1 '^ci-queue-policy: MQ_BASE_REF is not set$' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA="$base" "$BASH" "$policy_sh" group
case_start group_base_ref_only_prefix
case_run -C "$t/repo" 1 '^ci-queue-policy: MQ_BASE_REF is not set$' -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA="$base" MQ_BASE_REF=refs/heads/ "$BASH" "$policy_sh" group
case_start group_not_a_checkout
case_run 1 "^ci-queue-policy: MQ_BASE_SHA $base is not a commit in this checkout\$" -- \
  GH_TOKEN=tok GITHUB_REPOSITORY=o/r MQ_BASE_SHA="$base" MQ_BASE_REF=main "$BASH" "$policy_sh" group

# Policy files: base and candidate.
group_policy_case() { # <name> <repo> <stdout-regex>
  case_start "$1"
  g_env "$2"
  case_run -C "$2" 1 "$3" -- "${g[@]}" "$BASH" "$policy_sh" group
}
group_policy_case group_missing_base_policy "$t/repo-no-base-policy" \
  '^ci-queue-policy: no active policy .github/merge-queue.json at the base [0-9a-f]{40}$'
group_policy_case group_pending_only_base "$t/repo-pending-only-base" \
  '^ci-queue-policy: no active policy .github/merge-queue.json at the base [0-9a-f]{40}$'
group_policy_case group_invalid_base_policy "$t/repo-base-invalid" '^base policy: version: got 2, want 1$'
group_policy_case group_missing_candidate_policy "$t/repo-no-candidate" \
  '^ci-queue-policy: the candidate has no .github/merge-queue.json$'
group_policy_case group_candidate_with_pending "$t/repo-candidate-pending" \
  '^ci-queue-policy: the candidate carries .github/merge-queue.pending.json$'
group_policy_case group_invalid_candidate_policy "$t/repo-candidate-invalid" '^candidate policy: version: got 2, want 1$'
group_policy_case group_candidate_not_json "$t/repo-candidate-not-json" '^candidate policy: not valid JSON$'
group_policy_case group_candidate_no_ci_required_map "$t/repo-candidate-no-ci-required-map" \
  '^candidate policy: task_map.ci-required: missing, want "task ci"$'
group_policy_case group_candidate_two_policies "$t/repo-candidate-two-policies" '^candidate policy: not one JSON object$'
g_env "$t/repo"

mkdir -p "$t/path-jq"
ln -s "$(command -v jq)" "$t/path-jq/jq"
case_start group_requires_git
case_run -C "$t/repo" 1 '^ci-queue-policy: git is not installed$' -- \
  "${g[@]}" PATH="$sb/bin:$t/path-jq" "$BASH" "$policy_sh" group
assert_calls group_requires_git '^gh ' 0

case_start group_unknown_subcommand
case_run -C "$t/repo" 2 '^$' -- "${g[@]}" "$BASH" "$policy_sh" frobnicate

# --- the version-1 schema and the digest (policy.sh sourced as a library) ------------
lib() { # <name> <exit> <stdout-regex> <snippet>: run <snippet> with policy.sh sourced
  case_start "$1"
  case_run "$2" "$3" -- "$BASH" -c '. "$1"; eval "$2"' lib "$policy_sh" "$4"
}
lib schema_example_ok 0 '^$' "ciq_schema_errors '$example'"
lib sourcing_runs_nothing 0 '^loaded$' 'echo loaded'
schema_case() { # <name> <jq edit of the example> <stdout-regex>
  jq "$2" "$example" >"$t/$1.json"
  lib "$1" 0 "$3" "ciq_schema_errors '$t/$1.json'"
}
schema_case schema_job_env_reserved_key '.job_env.CI_BASE_SHA = "x"' '^job_env: CI_BASE_SHA is reserved$'
schema_case schema_lane_env_reserved_key '.lanes["ci-desktop-macos"].env.CI_BASE_SHA = "x"' \
  '^lanes.ci-desktop-macos.env: CI_BASE_SHA is reserved$'
schema_case schema_lane_env_overlaps_job_env '.lanes["ci-desktop-macos"].env.GOTOOLCHAIN = "auto"' \
  '^lanes.ci-desktop-macos.env: GOTOOLCHAIN is also in job_env$'
schema_case schema_job_env_value_not_string '.job_env.GOTOOLCHAIN = 1' '^job_env.GOTOOLCHAIN: want a string$'
schema_case schema_job_env_bad_name '.job_env["BAD-NAME"] = "x"' '^job_env: BAD-NAME is not an environment variable name$'
schema_case schema_job_env_missing 'del(.job_env)' '^missing key job_env$'
schema_case schema_unknown_key '.extra = 1' '^unexpected key extra$'
schema_case schema_lane_missing 'del(.lanes["ci-desktop-web"])' '^lanes: missing lane ci-desktop-web$'
schema_case schema_lane_unexpected '.lanes.extra = .lanes["ci-desktop-web"]' '^lanes: unexpected lane extra$'
schema_case schema_lane_setup '.lanes["ci-desktop-web"].setup = "mac"' '^lanes.ci-desktop-web.setup: got "mac", want "unix" or "windows"$'
schema_case schema_lane_timeout '.lanes["ci-desktop-web"].timeout_minutes = 0' '^lanes.ci-desktop-web.timeout_minutes: want a positive integer$'
schema_case schema_digest '.placeholder_sha256 = "ABC"' '^placeholder_sha256: want 64 lowercase hex digits$'
schema_case schema_task_map_unknown_check '.task_map.other = "task other"' '^task_map: other is not a required check$'
schema_case schema_task_map_lane_substituted '.task_map["ci-desktop-windows"] = "task ci-desktop-web"' \
  '^task_map.ci-desktop-windows: got "task ci-desktop-web", want "task ci-desktop-windows"$'
schema_case schema_task_map_ci_required_mapped_away '.task_map["ci-required"] = "task ci-required"' \
  '^task_map.ci-required: got "task ci-required", want "task ci"$'
# ci-required, when the checks declare it, must be mapped (C-018); a policy whose checks
# omit it need not map it (R26 keeps the check names policy-owned).
schema_case schema_task_map_ci_required_missing 'del(.task_map["ci-required"])' \
  '^task_map.ci-required: missing, want "task ci"$'
schema_case schema_task_map_no_ci_required_check_ok \
  '.required_checks -= ["ci-required"] | del(.lanes["ci-required"]) | del(.task_map["ci-required"])' '^$'
# Exactly one JSON document, an object (C-002): two objects are not one policy.
{ cat "$example"; cat "$example"; } >"$t/schema-two-documents.json"
lib schema_two_documents 0 '^not one JSON object$' "ciq_schema_errors '$t/schema-two-documents.json'"
schema_case schema_task_map_canonical_override_ok '.task_map["ci-desktop-web"] = "task ci-desktop-web"' '^$'
schema_case schema_duplicate_checks '.required_checks += ["ci-required"]' '^required_checks: want a non-empty list of distinct names$'
schema_case schema_queue_key_missing 'del(.merge_queue.grouping_strategy)' '^merge_queue: missing key grouping_strategy$'
schema_case schema_queue_mode_type '.queue_mode.strict_required_status_checks_policy = "false"' \
  '^queue_mode.strict_required_status_checks_policy: want true or false$'
schema_case schema_merge_methods '.pull_request.allowed_merge_methods = ["fast-forward"]' \
  '^pull_request.allowed_merge_methods: got \["fast-forward"\], want \["squash"\]$'
schema_case schema_dormant_check '.dormant_baseline.required_checks[0] |= del(.integration_id)' \
  '^dormant_baseline.required_checks\[0\]: want \{"context": name, "integration_id": integer or null\}$'
schema_case schema_repository '.repository.allow_forking = null' '^repository.allow_forking: want true or false$'
schema_case schema_dormant_repository '.dormant_baseline.repository.allow_auto_merge = null' \
  '^dormant_baseline.repository.allow_auto_merge: want true or false$'
lib schema_not_an_object 0 '^not a JSON object$' "printf '[]' >'$t/array.json'; ciq_schema_errors '$t/array.json'"
lib schema_not_json 0 '^not valid JSON$' "ciq_schema_errors '$t/not-json.json'"
# The global constraints are pinned: version 1 accepts only these values.
while IFS=$'\t' read -r label edit line; do
  schema_case "schema_pinned_$label" "$edit" "$line"
done <<'EOF'
merge_method	.merge_queue.merge_method = "MERGE"	^merge_queue.merge_method: got "MERGE", want "SQUASH"$
grouping_strategy	.merge_queue.grouping_strategy = "HEADGREEN"	^merge_queue.grouping_strategy: got "HEADGREEN", want "ALLGREEN"$
max_entries_to_build	.merge_queue.max_entries_to_build = 2	^merge_queue.max_entries_to_build: got 2, want 1$
min_entries_to_merge	.merge_queue.min_entries_to_merge = 2	^merge_queue.min_entries_to_merge: got 2, want 1$
max_entries_to_merge	.merge_queue.max_entries_to_merge = 5	^merge_queue.max_entries_to_merge: got 5, want 1$
min_entries_to_merge_wait_minutes	.merge_queue.min_entries_to_merge_wait_minutes = 5	^merge_queue.min_entries_to_merge_wait_minutes: got 5, want 0$
check_response_timeout_minutes	.merge_queue.check_response_timeout_minutes = 60	^merge_queue.check_response_timeout_minutes: got 60, want 180$
check_integration_id	.check_integration_id = 12345	^check_integration_id: got 12345, want 15368$
allowed_merge_methods	.pull_request.allowed_merge_methods = ["squash", "merge"]	^pull_request.allowed_merge_methods: got \["squash","merge"\], want \["squash"\]$
allow_auto_merge	.repository.allow_auto_merge = true	^repository.allow_auto_merge: got true, want false$
bypass_actors	.bypass_actors = [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]	^bypass_actors: got \[\{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"\}\], want \[\]$
queue_mode_strict	.queue_mode.strict_required_status_checks_policy = true	^queue_mode.strict_required_status_checks_policy: got true, want false$
direct_mode_strict	.direct_mode.strict_required_status_checks_policy = false	^direct_mode.strict_required_status_checks_policy: got false, want true$
protections_deletion	.protections = ["non_fast_forward", "pull_request"]	^protections: missing deletion$
protections_non_fast_forward	.protections = ["deletion", "pull_request", "required_signatures"]	^protections: missing non_fast_forward$
protections_pull_request	.protections = ["deletion", "non_fast_forward"]	^protections: missing pull_request$
EOF
# The legacy bypass may stay in the dormant baseline (it is today's live state).
lib schema_dormant_bypass_allowed 0 '^$' "ciq_schema_errors '$example'"

# Optional post_merge_health block (Task 9.5): opt-in, safe repo-relative paths,
# strictly read-only actions/issues permissions, distinct non-empty override_actors.
pmh_ok='.post_merge_health = {"command": "scripts/main-ci-health.sh", "gate_script": "scripts/ci-merge-group-health-gate.sh", "permissions": {"actions": "read", "issues": "read"}, "override_actors": ["the-sarge"]}'
schema_case schema_post_merge_health_ok "$pmh_ok" '^$'
schema_case schema_post_merge_health_not_object '.post_merge_health = true' '^post_merge_health: want a mapping$'
schema_case schema_post_merge_health_missing_key "$pmh_ok | del(.post_merge_health.gate_script)" '^post_merge_health: missing key gate_script$'
schema_case schema_post_merge_health_extra_key "$pmh_ok | .post_merge_health.extra = 1" '^post_merge_health: unexpected key extra$'
schema_case schema_post_merge_health_abs_cmd "$pmh_ok | .post_merge_health.command = \"/usr/bin/true\"" '^post_merge_health\.command: want a safe repo-relative path$'
schema_case schema_post_merge_health_dotdot_cmd "$pmh_ok | .post_merge_health.command = \"../evil.sh\"" '^post_merge_health\.command: want a safe repo-relative path$'
schema_case schema_post_merge_health_dot_prefix_gate "$pmh_ok | .post_merge_health.gate_script = \"./scripts/gate.sh\"" '^post_merge_health\.gate_script: want a safe repo-relative path$'
schema_case schema_post_merge_health_shell_cmd "$pmh_ok | .post_merge_health.command = \"scripts/a;b\"" '^post_merge_health\.command: want a safe repo-relative path$'
schema_case schema_post_merge_health_write_perm "$pmh_ok | .post_merge_health.permissions.issues = \"write\"" '^post_merge_health\.permissions\.issues: got "write", want "read"$'
schema_case schema_post_merge_health_extra_scope "$pmh_ok | .post_merge_health.permissions[\"pull-requests\"] = \"read\"" '^post_merge_health\.permissions: unexpected scope pull-requests$'
schema_case schema_post_merge_health_empty_perms "$pmh_ok | .post_merge_health.permissions = {}" '^post_merge_health\.permissions: want a non-empty mapping'
schema_case schema_post_merge_health_empty_actors "$pmh_ok | .post_merge_health.override_actors = []" '^post_merge_health\.override_actors: want a non-empty list'
schema_case schema_post_merge_health_dup_actors "$pmh_ok | .post_merge_health.override_actors = [\"the-sarge\", \"The-Sarge\"]" '^post_merge_health\.override_actors: want a non-empty list'
schema_case schema_post_merge_health_bot_actor "$pmh_ok | .post_merge_health.override_actors = [\"dependabot[bot]\"]" '^post_merge_health\.override_actors: want a non-empty list'

# The same normalization in direct mode (mq mode's direct readback): strict on and no
# merge_queue rule.
rules_variant direct_ok "map(select(.type != \"merge_queue\")) | $rsc.strict_required_status_checks_policy = true"
lib rules_direct_mode_ok 0 '^$' "ciq_rules_mismatches '$example' '$t/rules/direct_ok.json' direct"
lib rules_direct_mode_rejects_queue_rules 0 '^merge_queue rule present$' "ciq_rules_mismatches '$example' '$t/rules/ok.json' direct"
lib rules_direct_mode_wants_strict 0 '^strict_required_status_checks_policy is false, want true$' \
  "ciq_rules_mismatches '$example' '$t/rules/ok.json' direct"
lib rules_queue_mode_ok 0 '^$' "ciq_rules_mismatches '$example' '$t/rules/ok.json' queue"
# The presence checks need no policy: mq mode runs them even when the policy is invalid.
lib rules_missing_needs_no_policy 0 '^strict_required_status_checks_policy \(ruleset 101\) is missing from the rules response$' \
  "ciq_rules_missing '$t/rules/strict_field_missing.json'"
lib rules_missing_clean 0 '^$' "ciq_rules_missing '$t/rules/ok.json'"
# An absent integration_id is no source pin: a mismatch in queue mode, never "missing".
lib rules_missing_ignores_unpinned 0 '^$' "ciq_rules_missing '$t/rules/integration_id_missing.json'"
lib rules_missing_integration_id_not_number 0 '^integration_id of required check "ci-desktop-web" \(ruleset 101\) is missing from the rules response$' \
  "ciq_rules_missing '$t/rules/integration_id_not_number.json'"

# The example policy pins the digest of the committed placeholder.sh: any edit to the
# script must update placeholder_sha256 (and the inline bodies in shape/canonical.yml).
want=$(jq -r .placeholder_sha256 "$example")
lib policy_example_digest_matches_placeholder 0 "^$want\$" "ciq_placeholder_digest '$placeholder_sh'"
# The digest drops the first line and normalises trailing newlines to exactly one.
printf '#!/bin/sh\necho hi\n' >"$t/d1"
printf '#!/usr/bin/env bash\necho hi\n\n\n' >"$t/d2"
printf '#!/bin/sh\necho hi' >"$t/d3"
d1=$(printf 'echo hi\n' | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)
lib digest_normalises_trailing_newlines 0 "^$d1 $d1 $d1\$" \
  "printf '%s %s %s\n' \"\$(ciq_placeholder_digest '$t/d1')\" \"\$(ciq_placeholder_digest '$t/d2')\" \"\$(ciq_placeholder_digest '$t/d3')\""

printf '%s passed, %s failed\n' "$passed" "$failed"
completed=1
[ "$failed" -eq 0 ]
