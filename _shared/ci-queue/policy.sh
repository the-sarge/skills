#!/usr/bin/env bash
# ci-queue-policy: checks that a repository's live branch rules put the approved
# merge-queue policy in force. Canonical copy of scripts/ci-queue-policy.sh, which
# repositories vendor verbatim as one self-contained file; it needs bash, jq, gh and,
# for `group`, git. Runs on macOS bash 3.2 and Linux.
#
# Commands (every missing input, unreadable source or mismatch exits 1, one line each):
#   group        The `Queue policy` step of ci-required in a merge_group run, after
#                checkout of the group commit. Reads the base policy with
#                `git show "$MQ_BASE_SHA":.github/merge-queue.json`, requires HEAD to
#                carry exactly .github/merge-queue.json (no pending file) passing the
#                version-1 schema, and compares the live rules for the base branch with
#                the base policy.
#   placeholder  Run by placeholder.sh before checkout: reads the active policy at
#                $MQ_BASE_SHA through the contents API (a pending-only base fails) and
#                compares the live rules for the base branch with it.
# Inputs: GH_TOKEN; GITHUB_REPOSITORY (OWNER/NAME); MQ_BASE_SHA (40-hex); MQ_BASE_REF
# (refs/heads/ is stripped; URL-encoded for the rules endpoint). Only the contents API,
# git and GET repos/{r}/rules/branches/{branch} (every page) are read: never variables,
# ruleset bypass actors or repository settings. A field the comparison needs that the
# rules response lacks is a mismatch, never a pass.
#
# Sourcing this file defines the functions without running a command; mq uses it as
# the one copy of the policy schema, the rules normalization and the placeholder digest:
#   ciq_schema_errors <policy-file>          version-1 schema errors, one per line
#   ciq_rules_mismatches <policy-file> <rules-file> <queue|direct|dormant>
#                                            effective-rules mismatches, one per line
#   ciq_rules_missing <rules-file>           fields the comparison needs that the
#                                            rules response lacks (needs no policy)
#   ciq_placeholder_digest <file>            SHA-256 of <file> without its first line,
#                                            with exactly one trailing newline
#   ciq_sha256                               SHA-256 of stdin, lowercase hex
set -euo pipefail

# The merge queue parameters version 1 pins, in one place: the schema checks the policy's
# merge_queue against them and the rules check reads each of them from the rules response.
CIQ_QUEUE_PINS='
def queue_pins: {merge_method: "SQUASH", grouping_strategy: "ALLGREEN", max_entries_to_build: 1,
  min_entries_to_merge: 1, max_entries_to_merge: 1, min_entries_to_merge_wait_minutes: 0,
  check_response_timeout_minutes: 180};
'

# The version-1 policy schema. Input: the policy. Output: one string per error.
# shellcheck disable=SC2016 # a jq program: $ is jq's
CIQ_SCHEMA_JQ=$CIQ_QUEUE_PINS'
def str: type == "string" and length > 0;
def posint: type == "number" and . == floor and . > 0;
def nonneg: type == "number" and . == floor and . >= 0;
def isbool: type == "boolean";
def relpath: type == "string" and length > 0 and test("\\A[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*\\z")
  and ([split("/")[] | select(. == "." or . == "..")] | length) == 0;
def gh_login: type == "string" and test("\\A[A-Za-z0-9]([A-Za-z0-9-]{0,38})\\z");
# The global constraints are part of version 1: these fields take exactly one value.
def pinned($where; $want): if . == $want then empty else "\($where): got \(tojson), want \($want | tojson)" end;
def keys_exactly($want; $where):
  (keys - $want | .[] | "\($where)unexpected key \(.)"),
  ($want - keys | .[] | "\($where)missing key \(.)");
def envmap($where; $job_env_keys):
  if type != "object" then "\($where): want a mapping of variable names to strings"
  else
    (to_entries[]
      | if (.key | test("\\A[A-Za-z_][A-Za-z0-9_]*\\z") | not) then "\($where): \(.key) is not an environment variable name"
        elif .key == "CI_BASE_SHA" then "\($where): CI_BASE_SHA is reserved"
        elif (.value | type) != "string" then "\($where).\(.key): want a string"
        else empty end),
    (keys[] as $k | select($job_env_keys | index($k)) | "\($where): \($k) is also in job_env")
  end;
def repo_settings($where; $pin_auto_merge):
  if type != "object" then "\($where): want a mapping"
  else keys_exactly(["allow_auto_merge", "allow_forking"]; "\($where): "),
    (if has("allow_auto_merge") | not then empty
     elif $pin_auto_merge then .allow_auto_merge | pinned("\($where).allow_auto_merge"; false)
     elif (.allow_auto_merge | isbool) then empty
     else "\($where).allow_auto_merge: want true or false" end),
    (.allow_forking | if isbool then empty else "\($where).allow_forking: want true or false" end)
  end;
def names_list($where):
  if type == "array" and length > 0 and all(.[]; str) and (unique | length) == length then empty
  else "\($where): want a non-empty list of distinct names" end;
def strict_mode($where; $want):
  if type != "object" then "\($where): want a mapping"
  else keys_exactly(["strict_required_status_checks_policy"]; "\($where): "),
    (.strict_required_status_checks_policy
      | if isbool then pinned("\($where).strict_required_status_checks_policy"; $want)
        else "\($where).strict_required_status_checks_policy: want true or false" end)
  end;
if type != "object" then "not a JSON object"
else
  (.required_checks | if type == "array" then map(strings) else [] end) as $checks
  | (.job_env | if type == "object" then keys else [] end) as $job_env_keys
  | (keys - ["version", "required_checks", "task_map", "check_integration_id", "placeholder_label",
      "workflow_contract_run", "placeholder_sha256", "job_env", "lanes", "merge_queue", "queue_mode",
      "direct_mode", "pull_request", "protections", "bypass_actors", "repository", "dormant_baseline",
      "post_merge_health"] | .[] | "unexpected key \(.)"),
    (["version", "required_checks", "task_map", "check_integration_id", "placeholder_label",
      "workflow_contract_run", "placeholder_sha256", "job_env", "lanes", "merge_queue", "queue_mode",
      "direct_mode", "pull_request", "protections", "bypass_actors", "repository", "dormant_baseline"]
      - keys | .[] | "missing key \(.)"),
  (if .version == 1 then empty else "version: got \(.version | tojson), want 1" end),
  (.required_checks | names_list("required_checks")),
  (.task_map
    | if type != "object" then "task_map: want a mapping of required checks to commands"
      else to_entries[]
        | .key as $k
        | if ($checks | index($k)) == null then "task_map: \($k) is not a required check"
          elif (.value | str | not) then "task_map.\($k): want a command"
          # The one global mapping (R26 keeps the check names policy-owned): ci-required
          # runs `task ci`, every other lane `task <its name>`. A substitution that the
          # workflow repeats would pass every comparison with the policy; it is no
          # version-1 policy (C-013).
          elif .value != (if $k == "ci-required" then "task ci" else "task \($k)" end)
          then "task_map.\($k): got \(.value | tojson), want \(if $k == "ci-required" then "task ci" else "task \($k)" end | tojson)"
          else empty end
      end),
  # ci-required, when the checks declare it, runs `task ci`: a missing mapping is no
  # version-1 policy (C-018). A policy whose checks omit ci-required need not map it.
  (if ($checks | index("ci-required")) != null and (.task_map | type) == "object"
      and (.task_map | has("ci-required") | not)
    then "task_map.ci-required: missing, want \"task ci\"" else empty end),
  (.check_integration_id | pinned("check_integration_id"; 15368)),
  (.placeholder_label | if str then empty else "placeholder_label: want a runner label" end),
  (.workflow_contract_run | if str then empty else "workflow_contract_run: want a command" end),
  (.placeholder_sha256
    | if type == "string" and test("\\A[0-9a-f]{64}\\z") then empty else "placeholder_sha256: want 64 lowercase hex digits" end),
  (if has("job_env") then .job_env | envmap("job_env"; []) else empty end),
  (.lanes
    | if type != "object" then "lanes: want a mapping of required checks to lanes"
      else
        ($checks - keys | .[] | "lanes: missing lane \(.)"),
        (keys - $checks | .[] | "lanes: unexpected lane \(.)"),
        (to_entries[] | .key as $id | "lanes.\($id)" as $w | .value
          | if type != "object" then "\($w): want a mapping"
            else
              (keys - ["runs_on", "timeout_minutes", "setup", "env"] | .[] | "\($w): unexpected key \(.)"),
              (["runs_on", "timeout_minutes", "setup"] - keys | .[] | "\($w): missing key \(.)"),
              (if has("runs_on") and (.runs_on | str | not) then "\($w).runs_on: want a runner label" else empty end),
              (if has("timeout_minutes") and (.timeout_minutes | posint | not)
                then "\($w).timeout_minutes: want a positive integer" else empty end),
              (if has("setup") and ((.setup == "unix" or .setup == "windows") | not)
                then "\($w).setup: got \(.setup | tojson), want \"unix\" or \"windows\"" else empty end),
              (if has("env") then .env | envmap("\($w).env"; $job_env_keys) else empty end)
            end)
      end),
  (.merge_queue
    | if type != "object" then "merge_queue: want a mapping"
      else
        queue_pins as $want
        | keys_exactly($want | keys; "merge_queue: "),
          (to_entries[] | .key as $k | select($want | has($k)) | .value | pinned("merge_queue.\($k)"; $want[$k]))
      end),
  (.queue_mode | strict_mode("queue_mode"; false)),
  (.direct_mode | strict_mode("direct_mode"; true)),
  (.pull_request
    | if type != "object" then "pull_request: want a mapping"
      else keys_exactly(["allowed_merge_methods"]; "pull_request: "),
        (if has("allowed_merge_methods") then .allowed_merge_methods | pinned("pull_request.allowed_merge_methods"; ["squash"])
         else empty end)
      end),
  (.protections | names_list("protections")),
  (.protections | arrays | ["deletion", "non_fast_forward", "pull_request"] - . | .[] | "protections: missing \(.)"),
  # Queue and direct mode allow no bypass; only the dormant baseline records the legacy one.
  (.bypass_actors | pinned("bypass_actors"; [])),
  (.repository | repo_settings("repository"; true)),
  (.dormant_baseline
    | if type != "object" then "dormant_baseline: want a mapping"
      else keys_exactly(["required_checks", "strict_required_status_checks_policy", "protections", "bypass_actors", "repository"];
          "dormant_baseline: "),
        (.required_checks
          | if type != "array" or length == 0 then "dormant_baseline.required_checks: want a non-empty list"
            else to_entries[]
              | select((.value | type == "object" and (keys == ["context", "integration_id"]) and (.context | str)
                  and (.integration_id == null or (.integration_id | posint))) | not)
              | "dormant_baseline.required_checks[\(.key)]: want {\"context\": name, \"integration_id\": integer or null}"
            end),
        (.strict_required_status_checks_policy
          | if isbool then empty else "dormant_baseline.strict_required_status_checks_policy: want true or false" end),
        (.protections | names_list("dormant_baseline.protections")),
        (.bypass_actors | if type == "array" then empty else "dormant_baseline.bypass_actors: want a list" end),
        (.repository | repo_settings("dormant_baseline.repository"; false))
      end),
  (if has("post_merge_health") then
    .post_merge_health
    | if type != "object" then "post_merge_health: want a mapping"
      else keys_exactly(["command", "gate_script", "permissions", "override_actors"]; "post_merge_health: "),
        (if has("command") and (.command | relpath | not)
         then "post_merge_health.command: want a safe repo-relative path" else empty end),
        (if has("gate_script") and (.gate_script | relpath | not)
         then "post_merge_health.gate_script: want a safe repo-relative path" else empty end),
        (if has("permissions") then .permissions
          | if type != "object" or (keys | length) == 0
            then "post_merge_health.permissions: want a non-empty mapping of read-only actions/issues permissions"
            else
              (keys - ["actions", "issues"] | .[] | "post_merge_health.permissions: unexpected scope \(.)"),
              (to_entries[] | select(.key == "actions" or .key == "issues")
                | select(.value != "read")
                | "post_merge_health.permissions.\(.key): got \(.value | tojson), want \"read\"")
            end
         else empty end),
        (if has("override_actors") then .override_actors
          | if type != "array" or length == 0 or (all(.[]; gh_login) | not)
              or ((map(ascii_downcase) | unique | length) != length)
            then "post_merge_health.override_actors: want a non-empty list of distinct GitHub usernames"
            else empty end
         else empty end)
      end
   else empty end)
end
'

# Effective-rules normalization, in two parts sharing CIQ_RULES_DEFS. Input: the rules
# for a branch (GET repos/{r}/rules/branches/{branch}, every page).
#
# rules_missing needs no policy: one line per field the comparison reads that the
# response lacks ("... is missing from the rules response"; a field is never assumed):
# each required_status_checks rule's list and strict flag, each merge_queue rule's
# parameters, each pull_request rule's allowed_merge_methods, and each required check's
# integration_id when present and neither null nor a number. An absent integration_id
# on a required check is not missing: it means the check has no source pin.
#
# CIQ_RULES_JQ, with $p (a valid version-1 policy) and $mode (queue, direct or dormant):
# the rules_missing lines, then one line per mismatch. Required checks are the union
# across contributing required_status_checks rules and must equal required_checks, each
# from check_integration_id (dormant: dormant_baseline's checks, each from its recorded
# integration_id, where null means no source pin); strictness is true when any
# contributing rule sets it; queue mode needs exactly one merge_queue rule with the
# policy's parameters, direct and dormant none; every pull_request rule allows exactly
# the policy's merge methods; each protection (dormant: the baseline's) is contributed
# by at least one rule.
# shellcheck disable=SC2016 # a jq program: $ is jq's
CIQ_RULES_DEFS=$CIQ_QUEUE_PINS'
def missing($what): "\($what) is missing from the rules response";
def rules_list: type == "array" and all(.[]; type == "object" and (.type | type) == "string");
def queue_parameters: queue_pins | keys_unsorted;
def rules_missing:
  if rules_list | not then "the rules response is not a list of rules"
  else
    (.[] | select(.type == "required_status_checks") | (.ruleset_id // "unknown") as $id
      | (if (.parameters.required_status_checks | type) != "array"
         then missing("required_status_checks list (ruleset \($id))") else empty end),
        (if (.parameters.strict_required_status_checks_policy | type) != "boolean"
         then missing("strict_required_status_checks_policy (ruleset \($id))") else empty end),
        (.parameters.required_status_checks | arrays | .[] | objects
          | select(has("integration_id") and .integration_id != null and (.integration_id | type) != "number")
          | missing("integration_id of required check \(.context | tojson) (ruleset \($id))"))),
    (.[] | select(.type == "merge_queue") | .parameters as $q
      | queue_parameters[] | . as $k
      | select(($q | type) != "object" or ($q | has($k) | not)) | missing("merge_queue \($k)")),
    (.[] | select(.type == "pull_request") | (.ruleset_id // "unknown") as $id
      | if (.parameters.allowed_merge_methods | type) != "array"
        then missing("pull_request allowed_merge_methods (ruleset \($id))") else empty end)
  end;
'
# shellcheck disable=SC2016 # a jq program: $ is jq's
CIQ_RULES_JQ='
if (["queue", "direct", "dormant"] | index($mode)) == null then error("unknown mode \($mode)")
elif rules_list | not then rules_missing
else
  . as $rules
  | [.[] | select(.type == "required_status_checks")] as $rsc
  | [.[] | select(.type == "merge_queue")] as $mq
  | [.[] | select(.type == "pull_request")] as $pr
  | (if $mode == "dormant" then $p.dormant_baseline.required_checks
     else [$p.required_checks[] | {context: ., integration_id: $p.check_integration_id}] end) as $want_checks
  | (if $mode == "queue" then $p.queue_mode.strict_required_status_checks_policy
     elif $mode == "direct" then $p.direct_mode.strict_required_status_checks_policy
     else $p.dormant_baseline.strict_required_status_checks_policy end) as $want_strict
  | (if $mode == "dormant" then $p.dormant_baseline.protections else $p.protections end) as $protections
  | rules_missing,
    (if ($rsc | length) == 0 then "no required_status_checks rule"
     else
       ($rsc[] | (.ruleset_id // "unknown") as $id | .parameters.required_status_checks | arrays | .[]
         | select(type != "object" or (.context | type) != "string")
         | "a required status check without a context (ruleset \($id))"),
       ([$rsc[] | .parameters.required_status_checks | arrays | .[] | objects | select((.context | type) == "string")] as $checks
         | ([$checks[].context] | unique) as $ctx
         | [$want_checks[].context] as $want_ctx
         | ($want_ctx - $ctx | .[] | "required check \(.) is not required"),
           ($ctx - $want_ctx | .[] | "unexpected required check \(.)"),
           # An absent integration_id reads as null: no source pin, never a missing field.
           ($checks[] | . as $c | $c.integration_id as $got
             | ([$want_checks[] | select(.context == $c.context) | .integration_id]
                | if length > 0 then .[0] else $p.check_integration_id end) as $want_id
             | if $got == $want_id then empty
               elif $got == null then "required check \($c.context) has no source pin, want integration_id \($want_id)"
               elif $want_id == null then "required check \($c.context) has integration_id \($got | tojson), want no source pin"
               else "required check \($c.context) has integration_id \($got | tojson), want \($want_id)" end)),
       (if all($rsc[]; (.parameters.strict_required_status_checks_policy | type) == "boolean") then
          any($rsc[]; .parameters.strict_required_status_checks_policy) as $strict
          | if $strict != $want_strict then "strict_required_status_checks_policy is \($strict), want \($want_strict)" else empty end
        else empty end)
     end),
    (if $mode == "queue" then
       if ($mq | length) == 0 then "no merge_queue rule"
       elif ($mq | length) > 1 then "\($mq | length) merge_queue rules, want 1"
       else $mq[0].parameters as $q
         | $p.merge_queue | to_entries[]
         | .key as $k
         | select(($q | type) == "object" and ($q | has($k)) and $q[$k] != .value)
         | "merge_queue \($k) is \($q[$k] | tojson), want \(.value | tojson)"
       end
     elif ($mq | length) > 0 then "merge_queue rule present"
     else empty end),
    ($pr[] | select((.parameters.allowed_merge_methods | type) == "array"
        and (.parameters.allowed_merge_methods | unique) != ($p.pull_request.allowed_merge_methods | unique))
      | "pull_request allowed_merge_methods is \(.parameters.allowed_merge_methods | tojson), want \($p.pull_request.allowed_merge_methods | tojson)"),
    ($protections[] as $name | if any($rules[]; .type == $name) then empty else "no \($name) rule" end)
end
'

ciq_schema_errors() { # <policy-file>
  if ! jq -e . "$1" >/dev/null 2>&1; then
    printf 'not valid JSON\n'
    return 0
  fi
  # Exactly one document: two objects in one file are not one policy (C-002).
  if ! jq -en '[inputs] | length == 1' <"$1" >/dev/null 2>&1; then
    printf 'not one JSON object\n'
    return 0
  fi
  jq -r "$CIQ_SCHEMA_JQ" "$1"
}

ciq_rules_mismatches() { # <policy-file> <rules-file> <queue|direct|dormant>
  jq -r --slurpfile p "$1" --arg mode "$3" "$CIQ_RULES_DEFS \$p[0] as \$p | $CIQ_RULES_JQ" "$2"
}

ciq_rules_missing() { # <rules-file>
  jq -r "$CIQ_RULES_DEFS rules_missing" "$1"
}

ciq_sha256() {
  local sum
  if command -v sha256sum >/dev/null 2>&1; then
    sum=$(sha256sum)
  else
    sum=$(shasum -a 256)
  fi
  printf '%s\n' "${sum%% *}"
}

ciq_placeholder_digest() { # <file>
  local body
  body=$(tail -n +2 "$1")
  printf '%s\n' "$body" | ciq_sha256
}

# --- commands -----------------------------------------------------------------------
ciq_fail() {
  printf 'ci-queue-policy: %s\n' "$*"
  exit 1
}

# Validates the inputs and sets ciq_repo, ciq_sha, ciq_branch and ciq_branch_enc.
ciq_inputs() {
  local repo_re='^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$'
  [ -n "${GH_TOKEN:-}" ] || ciq_fail "GH_TOKEN is not set"
  [ -n "${GITHUB_REPOSITORY:-}" ] || ciq_fail "GITHUB_REPOSITORY is not set"
  [[ $GITHUB_REPOSITORY =~ $repo_re ]] || ciq_fail "GITHUB_REPOSITORY is not OWNER/NAME: $GITHUB_REPOSITORY"
  [[ ${MQ_BASE_SHA:-} =~ ^[0-9a-f]{40}$ ]] || ciq_fail "MQ_BASE_SHA is not a 40-hex commit SHA: ${MQ_BASE_SHA:-}"
  ciq_branch=${MQ_BASE_REF:-}
  ciq_branch=${ciq_branch#refs/heads/}
  [ -n "$ciq_branch" ] || ciq_fail "MQ_BASE_REF is not set"
  ciq_repo=$GITHUB_REPOSITORY
  ciq_sha=$MQ_BASE_SHA
  ciq_branch_enc=$(jq -rn --arg b "$ciq_branch" '$b | @uri')
}

# ciq_read_rules <out-file>: every page of the rules for the base branch; a page with
# fewer than 100 rules is the last.
ciq_read_rules() {
  local page=1 body n
  : >"$ciq_tmp/pages"
  while :; do
    body=$(gh api "repos/$ciq_repo/rules/branches/$ciq_branch_enc?per_page=100&page=$page") ||
      ciq_fail "cannot read the rules for $ciq_branch"
    # Exactly one JSON document, a list: an empty, blank or multi-document body is not a
    # page, and only a whole-number count can end the read (C-003).
    n=$(jq -en '[inputs] | if length == 1 and (.[0] | type) == "array" then .[0] | length
      else error("not a list") end' <<<"$body" 2>/dev/null) ||
      ciq_fail "rules page $page for $ciq_branch is not a list"
    [[ $n =~ ^[0-9]+$ ]] || ciq_fail "rules page $page for $ciq_branch is not a list"
    printf '%s\n' "$body" >>"$ciq_tmp/pages"
    [ "$n" -ge 100 ] || break
    page=$((page + 1))
    [ "$page" -le 50 ] || ciq_fail "the rules for $ciq_branch run past 50 pages"
  done
  jq -s 'add // []' "$ciq_tmp/pages" >"$1" || ciq_fail "cannot merge the rules pages for $ciq_branch"
}

# Prints the collected problem lines and exits 1 when there are any.
ciq_report() {
  if [ -s "$ciq_tmp/problems" ]; then
    cat "$ciq_tmp/problems"
    exit 1
  fi
}

ciq_check_policy() { # <label> <file>: schema errors, prefixed with <label>, into problems
  local errors
  errors=$(ciq_schema_errors "$2") || ciq_fail "cannot check the $1"
  if [ -n "$errors" ]; then printf '%s\n' "$errors" | sed "s/^/$1: /" >>"$ciq_tmp/problems"; fi
}

ciq_compare_rules() {
  local lines
  ciq_read_rules "$ciq_tmp/rules.json"
  lines=$(ciq_rules_mismatches "$ciq_tmp/base.json" "$ciq_tmp/rules.json" queue) ||
    ciq_fail "cannot compare the rules for $ciq_branch with the policy"
  if [ -n "$lines" ]; then printf '%s\n' "$lines" | sed 's/^/rules: /' >>"$ciq_tmp/problems"; fi
  ciq_report
}

ciq_group() {
  ciq_inputs
  git rev-parse --verify --quiet "$ciq_sha^{commit}" >/dev/null 2>&1 ||
    ciq_fail "MQ_BASE_SHA $ciq_sha is not a commit in this checkout"
  git show "$ciq_sha:.github/merge-queue.json" >"$ciq_tmp/base.json" 2>/dev/null ||
    ciq_fail "no active policy .github/merge-queue.json at the base $ciq_sha"
  if git cat-file -e HEAD:.github/merge-queue.pending.json 2>/dev/null; then
    ciq_fail "the candidate carries .github/merge-queue.pending.json"
  fi
  git show HEAD:.github/merge-queue.json >"$ciq_tmp/candidate.json" 2>/dev/null ||
    ciq_fail "the candidate has no .github/merge-queue.json"
  ciq_check_policy "base policy" "$ciq_tmp/base.json"
  ciq_check_policy "candidate policy" "$ciq_tmp/candidate.json"
  # Local problems end the check before any network read.
  ciq_report
  ciq_compare_rules
  printf 'ci-queue-policy: the merge queue matches the approved policy at %s\n' "$ciq_branch"
}

ciq_placeholder() {
  ciq_inputs
  if ! gh api -H 'Accept: application/vnd.github.raw+json' \
    "repos/$ciq_repo/contents/.github/merge-queue.json?ref=$ciq_sha" >"$ciq_tmp/base.json" 2>"$ciq_tmp/err"; then
    # Only a 404 proves the file absent; anything else (403 included) is unreadable.
    if grep -q '(HTTP 404)' "$ciq_tmp/err"; then
      ciq_fail "no active policy .github/merge-queue.json at the base $ciq_sha"
    fi
    ciq_fail "cannot read .github/merge-queue.json at the base $ciq_sha"
  fi
  ciq_check_policy "base policy" "$ciq_tmp/base.json"
  ciq_report
  ciq_compare_rules
  printf 'ci-queue-policy: the merge queue is in force at %s; the full gate runs in the queue\n' "$ciq_branch"
}

ciq_main() {
  case ${1:-} in
    group | placeholder) ;;
    *)
      printf 'usage: ci-queue-policy.sh group|placeholder\n' >&2
      exit 2
      ;;
  esac
  command -v jq >/dev/null 2>&1 || ciq_fail "jq is not installed"
  command -v gh >/dev/null 2>&1 || ciq_fail "gh is not installed"
  if [ "$1" = group ]; then command -v git >/dev/null 2>&1 || ciq_fail "git is not installed"; fi
  unset GH_HOST GH_REPO
  ciq_tmp=$(mktemp -d)
  trap 'rm -rf "$ciq_tmp"' EXIT
  : >"$ciq_tmp/problems"
  "ciq_$1"
}

# Sourcing loads the functions without running a command (mq, test-ci-queue.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  ciq_main "$@"
fi
