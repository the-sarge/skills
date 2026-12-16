#!/usr/bin/env bash
# Read-only conformance audit of one repository against the portfolio CI standard
# (standardize-github-ci/references/ci-policy.md), including its optional merge_group
# trigger and optional terminal ci-health job for repositories with post-merge CI health.
#
# Usage: audit-ci.sh [repository-path]
# Env:   CI_AUDIT_RULESET_JSON=<file>  audit default-branch rules from this JSON (array from
#                                      GET /repos/{o}/{r}/rules/branches/{branch}) instead of GitHub
#        CI_AUDIT_RULESET=live         query GitHub with gh for the default-branch rules
# Exit:  0 conformant, 3 deviations found, 2 usage or tool error.
#
# shellcheck disable=SC2016
# SC2016: single quotes are intentional throughout; they hold jq programs and
#         literal GitHub Actions expression syntax, not shell expansions.
set -euo pipefail

repo_input="${1:-.}"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'error: required command not found: %s\n' "$1" >&2
    exit 2
  fi
}
require_command git
require_command jq
require_command yq

repo_root="$(git -C "$repo_input" rev-parse --show-toplevel 2>/dev/null)" || {
  printf 'error: not a git repository: %s\n' "$repo_input" >&2
  exit 2
}

script_dir="$(cd "$(dirname "$0")" && pwd)"

deviations=""
deviate() { # code, message
  if test -z "$deviations"; then
    deviations="- \`$1\` $2"
  else
    deviations="$deviations
- \`$1\` $2"
  fi
}

# Cache-locality drift check: no job on a self-hosted runner label uses the
# GitHub Actions cache (the infra repository's decision 0017). Takes a jobs
# map (JSON object) and prints one "<job>\t<uses>" line per offending step:
# an actions/setup-go step whose with.cache is not false (its cache input
# defaults to true), any other actions/setup-* step that enables its cache
# (those inputs are off by default, and cache: false is not a valid value
# for the string-typed ones -- setup-node rejects it), or any actions/cache
# step. A job is classified self-hosted when any literal runs-on label is
# not a hosted one (ubuntu-*, macos-*, windows-*), even beside expression
# labels; a job whose only runner evidence is an expression cannot be
# classified at audit time and is skipped, so the guarantee is that
# canonical subset.
cache_violations() { # jobs-map-json
  printf '%s' "$1" | jq -r '
    to_entries[]
    | select(.value | type=="object")
    | .key as $name
    | (.value["runs-on"]
       | if type=="string" then [.]
         elif type=="array" then [.[] | select(type=="string")]
         elif type=="object" then ((.labels // []) | if type=="string" then [.] elif type=="array" then [.[] | select(type=="string")] else [] end)
         else [] end) as $labels
    | select($labels
             | map(select(contains("${{") | not))
             | any(test("^(ubuntu|macos|windows)-"; "i") | not))
    | ((.value.steps? // []) | if type=="array" then . else [] end)[]
    | select(type=="object" and has("uses") and (.uses | type=="string"))
    | ((((.with? // {}) | if type=="object" then .cache else null end)) as $c
       | select(
           ((.uses | test("^actions/setup-go@"))
            and ((($c == false) or ($c == "false")) | not))
           or ((.uses | test("^actions/setup-[A-Za-z0-9_.-]+@"))
               and ($c != null) and ($c != false) and ($c != "false") and ($c != ""))
           or (.uses | test("^actions/cache(/(save|restore))?@"))))
    | "\($name)\t\(.uses)"' 2>/dev/null || true
}

# --- header
printf '# CI conformance audit: %s\n\n' "$(basename "$repo_root")"
printf -- '- Repository: `%s`\n' "$repo_root"
printf -- '- Branch: `%s`\n' "$(git -C "$repo_root" branch --show-current 2>/dev/null || true)"
printf -- '- HEAD: `%s`\n' "$(git -C "$repo_root" rev-parse --short HEAD)"
printf -- '- Origin: `%s`\n\n' "$(git -C "$repo_root" remote get-url origin 2>/dev/null || printf 'none')"

# --- required workflow
# Every check below tolerates a malformed workflow: `.jobs`, each job body, and
# each step list are normalized to the expected type before they are inspected,
# and jq stderr is discarded. An odd document therefore yields deviations and a
# complete report rather than a jq error, a truncated report, and an exit status
# outside the 0/2/3 contract.
workflow_dir="$repo_root/.github/workflows"
ci_yml="$workflow_dir/ci.yml"
required_jobs=""
needs_edges=""
has_merge_group=0
has_ci_health=0
ci_health_uses_task=0
printf '## Required workflow `.github/workflows/ci.yml`\n\n'
if ! test -f "$ci_yml"; then
  printf -- '- Missing\n\n'
  deviate CI-MISSING 'ci.yml: required workflow not found'
elif ! wf="$(yq -o=json -I=0 '.' "$ci_yml" 2>/dev/null)"; then
  printf -- '- Present but not parseable as YAML\n\n'
  deviate CI-MISSING 'ci.yml: not parseable as YAML'
else
  j() { printf '%s' "$wf" | jq -e "$1" >/dev/null 2>&1; }

  if j '(.on|type=="object") and (.on|has("merge_group"))'; then
    has_merge_group=1
  fi
  if test "$has_merge_group" -eq 1; then
    j '(.on|type=="object") and ((.on|keys|sort)==["merge_group","pull_request"])
       and (.on.pull_request|type=="object") and (.on.pull_request|keys)==["types"]
       and ((.on.pull_request.types|sort)==["opened","ready_for_review","reopened","synchronize"])
       and (.on.merge_group as $mg | $mg == null or (($mg|type=="object") and (($mg|keys)==[] or (($mg|keys)==["types"] and $mg.types==["checks_requested"]))))' \
      || deviate CI-TRIGGER 'ci.yml: trigger must be pull_request (types [opened, synchronize, reopened, ready_for_review]) with optional unfiltered merge_group and no paths or branches filters'
    j '(.concurrency.group|type=="string")
       and (.concurrency.group
            | gsub("\\s+"; " ") | gsub("^ | $"; "")
            | test("^ci-\\$\\{\\{\\s*(github\\.event\\.pull_request\\.number\\s*\\|\\|\\s*github\\.event\\.merge_group\\.head_sha|github\\.event\\.merge_group\\.head_sha\\s*\\|\\|\\s*github\\.event\\.pull_request\\.number)\\s*\\}\\}$"))
       and .concurrency["cancel-in-progress"]==true' \
      || deviate CI-CONCURRENCY 'ci.yml: concurrency with merge_group must group by ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }} with cancel-in-progress: true'
  else
    j '(.on|type=="object") and (.on|keys)==["pull_request"] and (.on.pull_request|type=="object") and (.on.pull_request|keys)==["types"] and ((.on.pull_request.types|sort)==["opened","ready_for_review","reopened","synchronize"])' \
      || deviate CI-TRIGGER 'ci.yml: trigger must be exactly pull_request with types [opened, synchronize, reopened, ready_for_review] and no paths or branches filters'
    j '(.concurrency.group|type=="string") and (.concurrency.group|contains("github.event.pull_request.number")) and .concurrency["cancel-in-progress"]==true' \
      || deviate CI-CONCURRENCY 'ci.yml: concurrency must group by github.event.pull_request.number with cancel-in-progress: true'
  fi
  j '.permissions == {"contents":"read"}' \
    || deviate CI-PERMISSIONS 'ci.yml: workflow permissions must be exactly contents: read'
  j '(.jobs|type=="object") and (.jobs|has("ci-required"))' \
    || deviate CI-JOBS 'ci.yml: job ci-required is required'

  job_names="$(printf '%s' "$wf" | jq -r '(.jobs? // {} | if type=="object" then . else {} end) | keys_unsorted[]' 2>/dev/null || true)"
  routing_output=false
  j '.jobs["ci-required"].outputs.affected == "${{ steps.gate.outputs.affected }}"' && routing_output=true
  has_route=false
  other_ci_jobs="$(printf '%s\n' "$job_names" | { grep -E '^ci-' || true; } | { grep -vxF 'ci-health' || true; } | LC_ALL=C sort)"

  while IFS= read -r job; do
    test -n "$job" || continue
    case "$job" in
      ci-required) target='task ci' ;;
      ci-health) has_ci_health=1; target='' ;;
      ci-*) target="task $job" ;;
      *) deviate CI-JOB-NAME "ci.yml: job $job is not part of the standard; delete it, or fold its check into task check (ci-required) or into a new task ci-<lane> with its own ci-<lane> job if it must block merging; non-blocking work moves to a non-required workflow"; continue ;;
    esac
    required_jobs="${required_jobs:+$required_jobs, }\`$job\`"
    jobjson="$(printf '%s' "$wf" | jq -c --arg job "$job" '.jobs[$job] | if type=="object" then . else {} end' 2>/dev/null)" || jobjson=''
    test -n "$jobjson" || jobjson='{}'
    stepsjson="$(printf '%s' "$jobjson" | jq -c '(.steps? // []) | if type=="array" then . else [] end' 2>/dev/null)" || stepsjson=''
    test -n "$stepsjson" || stepsjson='[]'
    jj() { printf '%s' "$jobjson" | jq -e "$1" >/dev/null 2>&1; }
    js() { printf '%s' "$stepsjson" | jq -e "$1" >/dev/null 2>&1; }
    printf '%s' "$jobjson" | jq -e --arg job "$job" '(has("name") | not) or (.name == $job)' >/dev/null 2>&1 \
      || deviate CI-JOB-NAME "ci.yml: job $job display name must be absent or identical to job ID '$job' so GitHub check and job names match rulesets and mq"
    js 'all(.[]; (type=="object" and (.name // "") == "Placeholder") | not)' \
      || deviate CI-TARGET "ci.yml: job $job must not use the reserved step name 'Placeholder'"
    jj '(.steps? // []) | (type=="array") and all(type=="object")' \
      || deviate CI-PIN "ci.yml: job $job has a step that is not a mapping; every step must be a run step or a SHA-pinned uses step"
    while IFS= read -r uses; do
      test -n "$uses" || continue
      # Local composite actions and docker:// images carry no ref to pin.
      case "$uses" in ./*|docker://*) continue ;; esac
      grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_./-]+)?@[0-9a-f]{40}$' <<< "$uses" \
        || deviate CI-PIN "ci.yml: job $job uses unpinned action $uses"
    done <<< "$(printf '%s' "$stepsjson" | jq -r '.[] | select(type=="object" and has("uses")) | .uses' 2>/dev/null || true)"
    if test "$has_merge_group" -eq 1; then
      jj '(.if|type=="string")
          and (.if
               | gsub("^\\s*\\$\\{\\{\\s*|\\s*\\}\\}\\s*$"; "")
               | gsub("\\s+"; " ") | gsub("^ | $"; "")
               | gsub("\\( "; "(") | gsub(" \\)"; ")") | gsub("! "; "!")
               | test("^github\\.event_name == (\u0027merge_group\u0027|\"merge_group\") \\|\\| \\((!github\\.event\\.pull_request\\.draft && github\\.event\\.pull_request\\.head\\.repo\\.full_name == github\\.repository|github\\.event\\.pull_request\\.head\\.repo\\.full_name == github\\.repository && !github\\.event\\.pull_request\\.draft)\\)$"))' \
        || deviate CI-GUARD "ci.yml: job $job with merge_group must guard with github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository)"
    else
      jj '(.if|type=="string")
          and (.if
               | gsub("^\\s*\\$\\{\\{\\s*|\\s*\\}\\}\\s*$"; "")
               | gsub("\\s+"; " ") | gsub("^ | $"; "")
               | gsub("\\( "; "(") | gsub(" \\)"; ")") | gsub("! "; "!")
               | test("^\\(?(!github\\.event\\.pull_request\\.draft && github\\.event\\.pull_request\\.head\\.repo\\.full_name == github\\.repository|github\\.event\\.pull_request\\.head\\.repo\\.full_name == github\\.repository && !github\\.event\\.pull_request\\.draft)\\)?$"))' \
        || deviate CI-GUARD "ci.yml: job $job must guard with !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository"
    fi
    jj '(has("continue-on-error") | not) or .["continue-on-error"] == false' \
      || deviate CI-TARGET "ci.yml: job $job must not set continue-on-error (required checks must never mask failures)"
    jj '.["timeout-minutes"]|type=="number"' \
      || deviate CI-TIMEOUT "ci.yml: job $job must set timeout-minutes"
    # Only a literal pair of hosted labels may depend on a required Task output.
    # Reserve the needs token in runner expressions, then compare complete
    # values. Unrelated runner variables retain their existing cache policy.
    if jj 'any(.["runs-on"] | .. | strings; contains("${{") and test("\\bneeds\\b"; "i"))'; then
      if printf '%s' "$wf" | jq -e --arg job "$job" '
          .jobs["ci-required"] as $gate | .jobs[$job] as $lane
          | $job != "ci-required" and $job != "ci-health"
          and ($lane | (has("permissions") | not) or .permissions == {"contents":"read"})
          and ($lane.needs == "ci-required" or $lane.needs == ["ci-required"])
          and all($lane.steps[]; (.uses // "") | test("^actions/(upload|download)-artifact@"; "i") | not)
          and ($lane["runs-on"] | IN(
            "${{ needs.ci-required.outputs.affected == \u0027docs\u0027 && \u0027ubuntu-latest\u0027 || \u0027macos-latest\u0027 }}",
            "${{ needs.ci-required.outputs.affected == \u0027docs\u0027 && \u0027ubuntu-latest\u0027 || \u0027windows-latest\u0027 }}"))
          and $gate.outputs.affected == "${{ steps.gate.outputs.affected }}"
          and ([$gate.steps[] | select((.id // "" | ascii_downcase) == "gate") | [.id,.run]] == [["gate","task ci"]])
        ' >/dev/null 2>&1; then
        has_route=true
        printf -- '- Runner routing: `%s` waits for `ci-required`. Verify native and docs execution and measure added latency.\n' "$job"
      else
        deviate CI-ROUTING "ci.yml: $job may use needs in runs-on only for the exact approved docs route from ci-required with contents: read and no artifact exchange steps (see references/runner-routing.md)"
      fi
    elif test "$routing_output" = true && test "$job" != ci-health &&
         jj '([.needs] | flatten | index("ci-required") != null)'; then
      deviate CI-ROUTING "ci.yml: $job must use the approved route or remove its dependency on ci-required. Use separate jobs for artifact exchanges"
    fi
    # needs: is permitted for (a) runner routing or a cross-runner artifact exchange (destination ci-<lane>, never ci-required)
    # or (b) the optional terminal ci-health job, which must depend on every other required ci-* job.
    # In both cases, every target is a different ci-* job in this workflow and the job's if must not call
    # any status function (always/failure/cancelled/success).
    if test "$job" = ci-health; then
      needs_list="$(printf '%s' "$jobjson" | jq -r '.needs | if type=="array" then .[] elif type=="string" then . else empty end' 2>/dev/null | LC_ALL=C sort || true)"
      needs_ok=true
      test -n "$needs_list" && test "$needs_list" = "$other_ci_jobs" || needs_ok=false
      if jj '(.if // "" | tostring) | test("(always|failure|cancelled|success)[[:space:]]*\\("; "i")'; then needs_ok=false; fi
      if test "$needs_ok" = true; then
        needs_edges="${needs_edges:+$needs_edges; }\`ci-health\` needs $(printf '%s\n' "$needs_list" | sed 's/.*/`&`/' | paste -sd, - | sed 's/,/, /g')"
      else
        deviate CI-NEEDS "ci.yml: terminal job ci-health must declare needs listing every other required ci-* job ($(printf '%s\n' "$other_ci_jobs" | paste -sd, -)) and must not call any status function (always(), failure(), cancelled(), success())"
      fi
      # ci-health may declare job-level read-only permissions (contents, actions, issues, pull-requests).
      if jj 'has("permissions")'; then
        jj '(.permissions | type=="object") and ([.permissions | to_entries[] | select((.key | IN("contents","actions","issues","pull-requests") | not) or (.value != "read"))] | length == 0)' \
          || deviate CI-PERMISSIONS "ci.yml: job ci-health permissions must be read-only and restricted to contents, actions, issues, pull-requests"
      fi
    elif jj 'has("needs")'; then
      needs_list="$(printf '%s' "$jobjson" | jq -r '.needs | if type=="array" then .[] elif type=="string" then . else empty end' 2>/dev/null || true)"
      needs_ok=true
      test -n "$needs_list" || needs_ok=false
      test "$job" != ci-required || needs_ok=false
      while IFS= read -r dep; do
        test -n "$dep" || continue
        case "$dep" in
          ci-health) needs_ok=false ;;
          ci-*) { test "$dep" != "$job" && grep -qxF -- "$dep" <<< "$job_names"; } || needs_ok=false ;;
          *) needs_ok=false ;;
        esac
      done <<< "$needs_list"
      if jj '(.if // "" | tostring) | test("(always|failure|cancelled|success)[[:space:]]*\\("; "i")'; then needs_ok=false; fi
      if test "$needs_ok" = true; then
        needs_edges="${needs_edges:+$needs_edges; }\`$job\` needs $(printf '%s\n' "$needs_list" | sed 's/.*/`&`/' | paste -sd, - | sed 's/,/, /g')"
      else
        deviate CI-NEEDS "ci.yml: job $job may declare needs only for runner routing or as the destination ci-<lane> of a cross-runner artifact exchange: every target must be a different ci-* job in ci.yml (not ci-health), ci-required never depends on other jobs, and the job's if must not call any status function (always(), failure(), cancelled(), success())"
      fi
    fi
    # Aggregation: fail closed on any use of the needs context inside an expression other than an outputs access.
    if printf '%s' "$jobjson" | jq -e '
        ([.. | strings | scan("\\$\\{\\{[\\s\\S]*?\\}\\}")]
         + [(.if // "" | tostring)]
         + [((.steps? // []) | if type=="array" then .[] else empty end | if type=="object" then (.if // "" | tostring) else "" end)])
        | map(gsub("(?<![A-Za-z0-9_.-])needs[[:space:]]*(\\.[[:space:]]*[A-Za-z0-9_-]+|\\[[[:space:]]*(\"[^\"]*\"|\u0027[^\u0027]*\u0027)[[:space:]]*\\])[[:space:]]*(\\.[[:space:]]*outputs|\\[[[:space:]]*(\"outputs\"|\u0027outputs\u0027)[[:space:]]*\\])[[:space:]]*(\\.[[:space:]]*[A-Za-z0-9_-]+|\\[[[:space:]]*(\"[^\"]*\"|\u0027[^\u0027]*\u0027)[[:space:]]*\\])"; ""; "i"))
        | any(test("(?<![A-Za-z0-9_.-])needs(?![A-Za-z0-9_-])"; "i"))' >/dev/null 2>&1; then
      deviate CI-AGGREGATE "ci.yml: job $job uses the needs context for something other than needs.<job>.outputs.<name> (for example .result, .conclusion, needs.*, or toJSON(needs)); jobs must not aggregate other jobs — each ci-* job is required on its own"
    fi
    jj '(has("strategy")|not) or ((.strategy|type=="object") and (.strategy.matrix == null))' \
      || deviate CI-MATRIX "ci.yml: job $job must not use a matrix; route by job, not by matrix"
    if test "$job" = ci-health; then
      checkout_pin=""
      if asset_json="$(yq -o=json "$script_dir/../assets/ci.yml" 2>/dev/null)" \
         && checkout_pin="$(printf '%s' "$asset_json" | jq -r '[.jobs["ci-required"].steps[]? | select(type=="object" and (.uses? | type=="string") and ((.uses | ascii_downcase) | startswith("actions/checkout@"))) | .uses][0] // ""' 2>/dev/null)" \
         && grep -Eiq '^actions/checkout@[0-9a-f]{40}$' <<< "$checkout_pin"; then
        :
      else
        printf 'error: unable to read supported actions/checkout pin from %s/../assets/ci.yml\n' "$script_dir" >&2
        exit 2
      fi
      # ci-health checks out trusted base code unconditionally (non-masked, case-insensitive
      # checkout inputs) into workspace root BEFORE running the health step, and validates
      # checkout pin (output-capable pin from assets/ci.yml for output-based forms), step ID
      # (case-insensitively unique, non-reserved), trusted ref, and MQ_BASE_SHA binding
      # together (exact \A...\z boundaries, refusing dynamic non-object env, computed env keys,
      # and case-variant mq_base_sha). Under merge_group (and dual-event migration), a canonical
      # pre-checkout Validate trusted base step rejects missing or malformed merge_group.base_sha
      # before checkout can run.
      if ! printf '%s' "$wf" | jq -e --arg job "$job" --argjson has_mg "$has_merge_group" --arg checkout_pin "$checkout_pin" '
        def env_is_valid($e):
          $e == null
          or (($e | type == "object")
              and all($e | keys_unsorted[]; (type == "string") and (contains("${{") | not)));
        def mq_base_entries($e):
          if $e == null then []
          elif ($e | type) == "object" then [$e | to_entries[] | select((.key | ascii_downcase) == "mq_base_sha")]
          else ["non-object"] end;
        def env_no_mq_base_case_variants($e):
          env_is_valid($e)
          and all(mq_base_entries($e)[]; .key == "MQ_BASE_SHA");
        def eff_workdir_root($s; $jdef; $wdef):
          (if ($s | type == "object") and (($s["working-directory"]? // null) != null) then $s["working-directory"]
           elif ($jdef | type == "object") and (($jdef["working-directory"]? // null) != null) then $jdef["working-directory"]
           elif ($wdef | type == "object") and (($wdef["working-directory"]? // null) != null) then $wdef["working-directory"]
           else "" end) | (. == "" or . == ".");
        def step_is_sync_flat($s):
          ($s | type == "object")
          and ((($s | has("background")) | not) or ($s.background == false))
          and (($s | has("steps")) | not)
          and (($s | has("parallel")) | not);
        def valid_step_id($steps; $cid):
          ($cid | test("\\A[A-Za-z_][A-Za-z0-9_-]*\\z"))
          and ($cid | startswith("__") | not)
          and ([$steps[] | select(type=="object" and ((.id? | if type=="string" then ascii_downcase else "" end) == ($cid | ascii_downcase)))] | length == 1);
        def exact_expr($v; $inner):
          ($v | type == "string") and ($v | test("\\A\\$\\{\\{\\s*" + $inner + "\\s*\\}\\}\\z"));
        def dual_ref_ok($r):
          exact_expr($r; "\\(\\s*github\\.event_name\\s*==\\s*\u0027merge_group\u0027\\s*&&\\s*\\(\\s*github\\.event\\.merge_group\\.base_sha\\s*\\|\\|\\s*\u0027invalid\\.\\.missing-merge-group-base-sha\u0027\\s*\\)\\s*\\)\\s*\\|\\|\\s*\\(\\s*github\\.event_name\\s*==\\s*\u0027pull_request\u0027\\s*&&\\s*\\(\\s*\\(\\s*github\\.event\\.repository\\.default_branch\\s*&&\\s*format\\(\\s*\u0027refs/heads/\\{0\\}\u0027\\s*,\\s*github\\.event\\.repository\\.default_branch\\s*\\)\\s*\\)\\s*\\|\\|\\s*\u0027invalid\\.\\.missing-default-branch\u0027\\s*\\)\\s*\\)\\s*\\|\\|\\s*\u0027invalid\\.\\.unsupported-event\u0027");
        def dual_base_ok($v; $cid):
          exact_expr($v; "\\(\\s*github\\.event_name\\s*==\\s*\u0027merge_group\u0027\\s*&&\\s*\\(\\s*github\\.event\\.merge_group\\.base_sha\\s*\\|\\|\\s*\u0027invalid\\.\\.missing-merge-group-base-sha\u0027\\s*\\)\\s*\\)\\s*\\|\\|\\s*\\(\\s*github\\.event_name\\s*==\\s*\u0027pull_request\u0027\\s*&&\\s*\\(\\s*steps\\." + $cid + "\\.outputs\\.commit\\s*\\|\\|\\s*\u0027invalid\\.\\.missing-checkout-commit\u0027\\s*\\)\\s*\\)\\s*\\|\\|\\s*\u0027invalid\\.\\.unsupported-event\u0027");
        def direct_ref_ok($r):
          exact_expr($r; "\\(\\s*github\\.event_name\\s*==\\s*\u0027pull_request\u0027\\s*&&\\s*\\(\\s*\\(\\s*github\\.event\\.repository\\.default_branch\\s*&&\\s*format\\(\\s*\u0027refs/heads/\\{0\\}\u0027\\s*,\\s*github\\.event\\.repository\\.default_branch\\s*\\)\\s*\\)\\s*\\|\\|\\s*\u0027invalid\\.\\.missing-default-branch\u0027\\s*\\)\\s*\\)\\s*\\|\\|\\s*\u0027invalid\\.\\.unsupported-event\u0027");
        def direct_base_ok($v; $cid):
          exact_expr($v; "\\(\\s*github\\.event_name\\s*==\\s*\u0027pull_request\u0027\\s*&&\\s*\\(\\s*steps\\." + $cid + "\\.outputs\\.commit\\s*\\|\\|\\s*\u0027invalid\\.\\.missing-checkout-commit\u0027\\s*\\)\\s*\\)\\s*\\|\\|\\s*\u0027invalid\\.\\.unsupported-event\u0027");
        def legacy_pr_sha_ref($r):
          ($r | type == "string") and ($r | test("\\A\\s*\\$\\{\\{\\s*github\\.event\\.pull_request\\.base\\.sha\\s*\\}\\}\\s*\\z"));
        def legacy_pr_sha_exact($v):
          exact_expr($v; "github\\.event\\.pull_request\\.base\\.sha");
        def exact_step_mq_base($e):
          env_no_mq_base_case_variants($e)
          and (mq_base_entries($e) as $m | ($m | length) == 1 and $m[0].key == "MQ_BASE_SHA");
        def val_step_ok($v; $jdef; $wdef):
          step_is_sync_flat($v)
          and (($v.name // "") == "Validate trusted base")
          and (($v | has("if")) | not)
          and ((($v | has("continue-on-error")) | not) or ($v["continue-on-error"] == false))
          and (($v.shell // "") == "bash")
          and eff_workdir_root($v; $jdef; $wdef)
          and env_is_valid($v.env? // null)
          and (($v.env? | type == "object") and (($v.env | keys_unsorted | sort) == ["DEFAULT_BRANCH", "EVENT_NAME", "MG_BASE_SHA"]))
          and exact_expr($v.env.EVENT_NAME; "github\\.event_name")
          and exact_expr($v.env.MG_BASE_SHA; "github\\.event\\.merge_group\\.base_sha")
          and exact_expr($v.env.DEFAULT_BRANCH; "github\\.event\\.repository\\.default_branch")
          and (($v.run // "") | type == "string")
          and (($v.run | sub("\\n+$"; "")) == "LC_ALL=C\nif [ \"$EVENT_NAME\" = \"merge_group\" ]; then\n  [[ \"$MG_BASE_SHA\" =~ ^[0-9a-fA-F]{40}$ ]] || { echo \"invalid merge_group.base_sha\" >&2; exit 1; }\nelif [ \"$EVENT_NAME\" = \"pull_request\" ]; then\n  [[ \"$DEFAULT_BRANCH\" =~ ^[!-~]+$ ]] || { echo \"invalid repository.default_branch\" >&2; exit 1; }\nelse\n  echo \"unsupported event\" >&2; exit 1\nfi");
        (.jobs[$job].steps? // []) as $steps
        | (.jobs[$job].defaults.run? // null) as $jdef
        | (.defaults.run? // null) as $wdef
        | [range(0; ($steps | length)) | select(($steps[.] | type=="object") and (($steps[.].uses? | type) == "string") and (($steps[.].uses | ascii_downcase) | startswith("actions/checkout@")))] as $co_idx
        | [$steps | .. | objects | select((.uses? | type) == "string" and ((.uses | ascii_downcase) | startswith("actions/checkout@")))] as $all_co
        | [range(0; ($steps | length)) | select(($steps[.] | type=="object") and ($steps[.] | has("run")))] as $run_idx
        | (($steps | type) == "array")
        and all($steps[]; step_is_sync_flat(.))
        and ($co_idx | length) == 1
        and ($all_co | length) == 1
        and ($co_idx[0] as $cidx
          | [$run_idx[] | select(. < $cidx)] as $pre_runs
          | [$run_idx[] | select(. > $cidx)] as $post_runs
          | ($post_runs | length) == 1
          and (
            $steps[$cidx] as $co
            | $steps[$post_runs[0]] as $run
            | (($co.id? // "") | if type=="string" then . else "" end) as $cid
            | (($co.with? // {}) | if type=="object" then with_entries(.key |= ascii_downcase) else {} end) as $w
            | ($run.env? // null) as $step_env
            | (.jobs[$job].env? // null) as $job_env
            | (.env? // null) as $wf_env
            | (($co | has("if")) | not)
            and ((($co | has("continue-on-error")) | not) or ($co["continue-on-error"] == false))
            and ((($w | has("path")) | not) or ($w.path == "") or ($w.path == "."))
            and (($w | has("repository")) | not)
            and (($w["fetch-depth"] // 1) | (. == 0 or . == 1))
            and eff_workdir_root($run; $jdef; $wdef)
            and env_no_mq_base_case_variants($step_env)
            and env_no_mq_base_case_variants($job_env)
            and env_no_mq_base_case_variants($wf_env)
            and (
              if $has_mg == 1 then
                ($pre_runs | length) == 1
                and val_step_ok($steps[$pre_runs[0]]; $jdef; $wdef)
                and (($w | has("github-server-url")) | not)
                and (($co.uses | ascii_downcase) == ($checkout_pin | ascii_downcase))
                and valid_step_id($steps; $cid)
                and dual_ref_ok($w.ref // "")
                and exact_step_mq_base($step_env)
                and dual_base_ok($step_env.MQ_BASE_SHA; $cid)
              else
                (
                  ($pre_runs | length) == 0
                  and (($w | has("github-server-url")) | not)
                  and (($co.uses | ascii_downcase) == ($checkout_pin | ascii_downcase))
                  and valid_step_id($steps; $cid)
                  and exact_step_mq_base($step_env)
                  and direct_ref_ok($w.ref // "")
                  and direct_base_ok($step_env.MQ_BASE_SHA; $cid)
                )
                or (
                  ($pre_runs | length) == 1
                  and val_step_ok($steps[$pre_runs[0]]; $jdef; $wdef)
                  and (($w | has("github-server-url")) | not)
                  and (($co.uses | ascii_downcase) == ($checkout_pin | ascii_downcase))
                  and valid_step_id($steps; $cid)
                  and exact_step_mq_base($step_env)
                  and dual_ref_ok($w.ref // "")
                  and dual_base_ok($step_env.MQ_BASE_SHA; $cid)
                )
                or (
                  ($pre_runs | length) == 0
                  and legacy_pr_sha_ref($w.ref // "")
                  and (mq_base_entries($step_env) as $sm | mq_base_entries($job_env) as $jm | mq_base_entries($wf_env) as $wm
                    | ($sm | length) <= 1 and ($jm | length) <= 1 and ($wm | length) <= 1
                    and (
                      (($sm | length) == 0 and ($jm | length) == 0 and ($wm | length) == 0)
                      or (
                        (if ($sm | length) == 1 then $sm[0]
                         elif ($jm | length) == 1 then $jm[0]
                         else $wm[0] end) as $eff
                        | $eff.key == "MQ_BASE_SHA" and legacy_pr_sha_exact($eff.value)
                      )
                    ))
                )
              end
            )
          )
        )' >/dev/null 2>&1; then
        if test "$has_merge_group" -eq 1; then
          deviate CI-HEALTH-CHECKOUT "ci.yml: job ci-health with merge_group must run the canonical unconditional pre-checkout Validate trusted base step (strict 40-hex merge_group.base_sha and non-whitespace repository.default_branch check), then unconditionally check out this repository once using supported pin $checkout_pin (non-masked, fetch-depth 1 or 0, workspace root) with a case-insensitively unique non-reserved step id and fail-closed event-branched ref (merge_group -> github.event.merge_group.base_sha, pull_request -> refs/heads/<default_branch>) paired with exact step env MQ_BASE_SHA binding merge_group.base_sha and steps.<id>.outputs.commit"
        else
          deviate CI-HEALTH-CHECKOUT "ci.yml: job ci-health must unconditionally check out this repository once (non-masked, fetch-depth 1 or 0, workspace root) using either the fail-closed refs/heads/<default_branch> checkout via $checkout_pin (with a case-insensitively unique non-reserved step id and exact paired step env MQ_BASE_SHA referencing steps.<id>.outputs.commit, plus pre-checkout Validate trusted base when using the dual-event migration form) or legacy \${{ github.event.pull_request.base.sha }} (with effective MQ_BASE_SHA omitted or set exactly to \${{ github.event.pull_request.base.sha }}) before the health run step"
        fi
      fi
      printf '%s' "$wf" | jq -e --arg job "$job" '
        (.jobs[$job].steps? // []) as $steps
        | [range(0; ($steps | length)) | select(($steps[.] | type=="object") and (($steps[.].uses? | type) == "string") and (($steps[.].uses | ascii_downcase) | startswith("actions/checkout@")))] as $co_idx
        | [range(0; ($steps | length)) | select(($steps[.] | type=="object") and ($steps[.] | has("run")))] as $run_idx
        | (if ($co_idx | length) == 1 then [$run_idx[] | select(. > $co_idx[0]) | $steps[.]] else [$run_idx[] | $steps[.]] end) as $health_runs
        | (if ($co_idx | length) == 1 then [$run_idx[] | select(. < $co_idx[0]) | $steps[.]] else [] end) as $pre_runs
        | [$steps[] | select(type=="object" and ((has("run") | not) or ((.name // "") == "Validate trusted base")) and (((.name // "") == "Health gate") or ((.name // "") == "Health") or ((.name // "") == "Placeholder") or ((.name // "") | test("^Run .*main-ci-health\\.sh$|^Run task ci-health$"))))] as $collisions
        | ($health_runs | length) == 1
        and (($pre_runs | length) == 0 or (($pre_runs | length) == 1 and (($pre_runs[0].name // "") == "Validate trusted base")))
        and ($collisions | length) == 0
        and ($health_runs[0].run | type=="string")
        and ($health_runs[0].run | test("^(\\./scripts/main-ci-health\\.sh|task ci-health)[[:space:]]*$"))
        and ((($health_runs[0] | has("name")) | not) or ($health_runs[0].name == "Health gate") or ($health_runs[0].name == "Health"))
        and (($health_runs[0] | has("if")) | not)
        and ((($health_runs[0] | has("continue-on-error")) | not) or ($health_runs[0]["continue-on-error"] == false))
        and ((if ($health_runs[0] | has("shell")) then $health_runs[0].shell
              elif ((.jobs[$job].defaults.run? // {}) | type=="object" and has("shell")) then .jobs[$job].defaults.run.shell
              elif ((.defaults.run? // {}) | type=="object" and has("shell")) then .defaults.run.shell
              else null end) as $sh
             | $sh == null or (($sh | type=="string") and ($sh | IN("bash","sh","pwsh","powershell"))))' >/dev/null 2>&1 \
        || deviate CI-TARGET "ci.yml: job ci-health must have one unconditional, non-masked run step after checkout with a standard shell invoking ./scripts/main-ci-health.sh or task ci-health (unnamed, or named 'Health gate' / 'Health'), at most the canonical pre-checkout Validate trusted base step before checkout, and no colliding step names"
      if js '[.[] | select(type=="object" and has("run") and (.run | type=="string") and (.run | test("^task ci-health[[:space:]]*$")))] | length > 0'; then
        ci_health_uses_task=1
      fi
      if ! test -x "$repo_root/scripts/main-ci-health.sh"; then
        deviate CI-HEALTH-SCRIPT "scripts/main-ci-health.sh: missing or not executable (required by ci-health job)"
      fi
    else
      printf '%s' "$wf" | jq -e --arg job "$job" --arg t "$target" '
        (.jobs[$job].steps? // []) as $steps
        | [$steps[] | select(type=="object" and has("run"))] as $runs
        | [$steps[] | select(type=="object" and (has("run") | not) and (((.name // "") == "Task") or ((.name // "") == ("Run " + $t))))] as $collisions
        | ($runs | length) == 1
        and ($collisions | length) == 0
        and $runs[0].run == $t
        and ((($runs[0] | has("name")) | not) or ($runs[0].name == "Task"))
        and (($runs[0] | has("if")) | not)
        and ((($runs[0] | has("continue-on-error")) | not) or ($runs[0]["continue-on-error"] == false))
        and ((if ($runs[0] | has("shell")) then $runs[0].shell
              elif ((.jobs[$job].defaults.run? // {}) | type=="object" and has("shell")) then .jobs[$job].defaults.run.shell
              elif ((.defaults.run? // {}) | type=="object" and has("shell")) then .defaults.run.shell
              else null end) as $sh
             | $sh == null or (($sh | type=="string") and ($sh | IN("bash","sh","pwsh","powershell"))))' >/dev/null 2>&1 \
        || deviate CI-TARGET "ci.yml: job $job must have one unconditional, non-masked run step with a standard shell: $target (unnamed, or named 'Task') and no other step colliding with those names"
      js '. as $steps
          | [range(0; ($steps | length)) | select(($steps[.] | type=="object") and (($steps[.].uses? // "") | type=="string") and (($steps[.].uses? // "") | startswith("actions/checkout@")))] as $co_idx
          | [range(0; ($steps | length)) | select(($steps[.] | type=="object") and ($steps[.] | has("run")))] as $run_idx
          | ($co_idx | length) > 0
          and ($run_idx | length) == 1
          and all($co_idx[];
            . < $run_idx[0]
            and ($steps[.] as $co
              | (($co | has("if")) | not)
              and ((($co | has("continue-on-error")) | not) or ($co["continue-on-error"] == false))
              and ((($co.with? // {}) | if type=="object" then with_entries(.key |= ascii_downcase) else {} end) as $w
                | $w["fetch-depth"] == 0
                and (($w | has("ref")) | not)
                and (($w | has("repository")) | not))))' \
        || deviate CI-FETCH-DEPTH "ci.yml: job $job must unconditionally check out the event revision of this repository (non-masked, fetch-depth: 0, no ref or repository override) before the task step"
      if test "$has_merge_group" -eq 1; then
        printf '%s' "$wf" | jq -e --arg job "$job" '
          ([(.jobs[$job].steps? // [])[] | select(type=="object" and has("run"))][0] // {}) as $rstep
          | (if (($rstep.env? // {}) | type=="object" and has("CI_BASE_SHA")) then $rstep.env.CI_BASE_SHA
             elif ((.jobs[$job].env? // {}) | type=="object" and has("CI_BASE_SHA")) then .jobs[$job].env.CI_BASE_SHA
             elif ((.env? // {}) | type=="object" and has("CI_BASE_SHA")) then .env.CI_BASE_SHA
             else "" end)
          | type=="string" and test("^\\s*\\$\\{\\{\\s*github\\.event\\.merge_group\\.base_sha\\s*\\}\\}\\s*$")' >/dev/null 2>&1 \
          || deviate CI-BASE-SHA "ci.yml: job $job with merge_group must set effective env.CI_BASE_SHA on the task step to exactly \${{ github.event.merge_group.base_sha }}"
      fi
    fi
  done <<< "$job_names"
  if test "$routing_output" = true && test "$has_route" = false; then
    deviate CI-ROUTING "ci.yml: ci-required exports the routing output without a matching routed lane"
  fi

  jobs_map="$(printf '%s' "$wf" | jq -c '(.jobs? // {}) | if type=="object" then . else {} end' 2>/dev/null)" || jobs_map='{}'
  test -n "$jobs_map" || jobs_map='{}'
  while IFS=$'\t' read -r cache_job cache_uses; do
    test -n "$cache_job" || continue
    deviate CI-CACHE "ci.yml: job $cache_job runs on a self-hosted label but $cache_uses leaves the GitHub Actions cache enabled; self-hosted jobs never use it — set cache: false on actions/setup-go steps, drop enabled cache inputs from other setup actions, and remove actions/cache steps"
  done <<< "$(cache_violations "$jobs_map")"

  printf -- '- Required jobs: %s\n' "${required_jobs:-none}"
  printf -- '- Merge-queue trigger (`merge_group`): %s\n' "$(test "$has_merge_group" -eq 1 && printf 'present' || printf 'absent')"
  printf -- '- Terminal health job (`ci-health`): %s\n' "$(test "$has_ci_health" -eq 1 && printf 'present' || printf 'absent')"
  printf -- '- Job `needs` edges: %s\n' "${needs_edges:-none}"
  printf -- '- Runners:\n'
  printf '%s' "$wf" | jq -r '(.jobs? // {} | if type=="object" then . else {} end) | to_entries[] | "  - `\(.key)` = `\((.value | if type=="object" then .["runs-on"] else null end) | tostring)`"' 2>/dev/null || true
  printf '\n'
fi

# --- other workflows
printf '## Other workflows\n\n'
other_count=0
release_workflow_count=0
other_single_branch_pushes=""
if test -d "$workflow_dir"; then
  while IFS= read -r wf_path; do
    test -n "$wf_path" || continue
    test "$wf_path" != "$ci_yml" || continue
    other_count=$((other_count + 1))
    rel="${wf_path#"$repo_root"/}"
    base_name="$(basename "$wf_path")"
    if ! owf="$(yq -o=json -I=0 '.' "$wf_path" 2>/dev/null)" || test -z "$owf"; then
      printf -- '- `%s`: not parseable as YAML\n' "$base_name"
      deviate WF-PARSE "$rel: not parseable as YAML; timeout and pin checks skipped"
      continue
    fi
    ojobs="$(printf '%s' "$owf" | jq -c '(.jobs? // {}) | if type=="object" then . else {} end' 2>/dev/null)" || ojobs=''
    test -n "$ojobs" || ojobs='{}'
    triggers="$(printf '%s' "$owf" | jq -r '.on | if type=="string" then . elif type=="array" then join(", ") elif type=="object" then (keys|join(", ")) else "none" end' 2>/dev/null)" || triggers=''
    printf -- '- `%s`: triggers `%s`\n' "$base_name" "${triggers:-none}"
    if printf '%s' "$owf" | jq -e '.on | if type=="string" then (.=="pull_request" or .=="pull_request_target" or .=="merge_group") elif type=="array" then (index("pull_request")!=null or index("pull_request_target")!=null or index("merge_group")!=null) elif type=="object" then (has("pull_request") or has("pull_request_target") or has("merge_group")) else false end' >/dev/null 2>&1; then
      deviate WF-PR-TRIGGER "$rel: only ci.yml may use pull_request, pull_request_target, or merge_group; move this workflow to schedule, push tags, workflow_dispatch, or default-branch push for repository-declared post-merge validation"
    fi
    if test "$base_name" = main-ci.yml; then
      # Report evidence for the standard layout without certifying arbitrary workflows.
      printf -- '  - Async CI concurrency (push, manual): %s\n' "$(jq -c '[.["execute-push"], .["execute-manual-authoritative"]] | map(if type == "object" then .concurrency else null end)' <<< "$ojobs" 2>/dev/null)"
      printf -- '  - Check checkpoint ancestry, open incidents, health and exact release evidence per references/async-ci.md.\n'
    fi
    push_kind="$(printf '%s' "$owf" | jq -r '
      .on |
      if type=="string" then
        if .=="push" then "unfiltered" else "none" end
      elif type=="array" then
        if index("push")!=null then "unfiltered" else "none" end
      elif type=="object" and has("push") then
        if (.push|type)!="object" then "unfiltered"
        elif (.push | (has("tags") or has("tags-ignore")) and (has("branches")|not) and (has("branches-ignore")|not)) then "tag-only"
        elif (.push | has("branches-ignore")) then "branches-ignore"
        elif (.push | (has("branches")|not)) then "unfiltered"
        elif (.push.branches|type)!="array" or (.push.branches|length)!=1 or (.push.branches[0]|type)!="string" or (.push.branches[0]=="") then "non-single"
        elif (.push.branches[0] | test("^!|[*?+\\[\\]\\\\\\t\\r\\n]")) then "glob"
        else "single:" + .push.branches[0]
        end
      else "none"
      end' 2>/dev/null || printf 'none')"
    case "$push_kind" in
      none | tag-only) ;;
      unfiltered | branches-ignore | non-single | glob)
        deviate WF-PUSH-BRANCH "$rel: non-required branch-push workflow must restrict push.branches to a single literal default branch for repository-declared post-merge validation (found $push_kind)"
        ;;
      single:*)
        push_branch="${push_kind#single:}"
        printf -- '  - manual check: confirm `%s` (`push.branches: [%s]`) is repository-declared post-merge validation on the default branch\n' "$base_name" "$push_branch"
        if test -z "$other_single_branch_pushes"; then
          other_single_branch_pushes="$(printf '%s\t%s' "$rel" "$push_branch")"
        else
          other_single_branch_pushes="$other_single_branch_pushes
$(printf '%s\t%s' "$rel" "$push_branch")"
        fi
        ;;
    esac
    ci_calls="$(printf '%s' "$ojobs" | jq -r '[.[] | (if type=="object" then (.steps? // []) else [] end) | (if type=="array" then . else [] end) | .[] | select(type=="object" and has("run")) | (.run|tostring) | scan("(?:^|[[:space:]&|;(<>`])task[[:space:]]+(ci(?:-[A-Za-z0-9_-]+)?)(?=$|[[:space:]&|;)<>`])") | .[0]] | unique | .[]' 2>/dev/null || true)"
    if test -n "$ci_calls"; then
      deviate WF-TASK-CI "$rel: runs $(printf '%s\n' "$ci_calls" | sed 's/.*/`task &`/' | paste -sd, - | sed 's/,/, /g'); ci and ci-<lane> are the PR merge gate (fast path, classified against a PR merge base) — call a purpose-named Taskfile target such as release-gate or nightly instead"
    fi
    if printf '%s' "$owf" | jq -e '.on | type=="object" and (.push | type=="object") and (.push | has("tags"))' >/dev/null 2>&1; then
      release_workflow_count=$((release_workflow_count + 1))
      if ! printf '%s' "$ojobs" | jq -e '[.[] | (if type=="object" then (.steps? // []) else [] end) | (if type=="array" then . else [] end) | .[] | select(type=="object" and has("run")) | (.run|tostring)] | any(test("(?:^|[[:space:]&|;(<>`])task[[:space:]]+release-gate(?:$|[[:space:]&|;)<>`])"))' >/dev/null 2>&1; then
        deviate WF-RELEASE-GATE "$rel: tag-push workflow does not run task release-gate; every release workflow runs the repository's release gate before publishing"
      fi
    fi
    missing_timeouts="$(printf '%s' "$ojobs" | jq -r '[to_entries[] | select(.value | (type!="object") or (((.uses|type)!="string" or .uses=="") and .["timeout-minutes"] == null)) | .key] | join(", ")' 2>/dev/null)" || missing_timeouts=''
    if test -n "$missing_timeouts"; then
      deviate WF-TIMEOUT "$rel: jobs missing timeout-minutes: $missing_timeouts"
    fi
    while IFS= read -r uses; do
      test -n "$uses" || continue
      case "$uses" in ./*|docker://*) continue ;; esac
      grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_./-]+)?@[0-9a-f]{40}$' <<< "$uses" \
        || deviate WF-PIN "$rel: unpinned action $uses"
    done <<< "$(printf '%s' "$ojobs" | jq -r '.[] | (if type=="object" then (.steps? // []) else [] end) | (if type=="array" then . else [] end) | .[] | select(type=="object" and has("uses")) | .uses' 2>/dev/null || true)"
    while IFS=$'\t' read -r cache_job cache_uses; do
      test -n "$cache_job" || continue
      deviate WF-CACHE "$rel: job $cache_job runs on a self-hosted label but $cache_uses leaves the GitHub Actions cache enabled; self-hosted jobs never use it — set cache: false on actions/setup-go steps, drop enabled cache inputs from other setup actions, and remove actions/cache steps"
    done <<< "$(cache_violations "$ojobs")"
  done <<< "$(find "$workflow_dir" -maxdepth 1 -type f \( -name '*.yml' -o -name '*.yaml' \) -print | sort)"
fi
if test "$other_count" -eq 0; then
  printf -- '- None\n'
fi
printf '\n'

# --- Taskfile and classifier
printf '## Taskfile\n\n'
taskfile="$(find "$repo_root" -maxdepth 1 -type f \( -iname 'taskfile.yml' -o -iname 'taskfile.yaml' \) -print -quit)"
if test -z "$taskfile"; then
  printf -- '- Missing\n'
  deviate TASK-CI-MISSING 'Taskfile.yml: not found; the required workflow runs task ci -- add a Taskfile and copy task ci from the skill asset assets/Taskfile.ci.yml'
  deviate TASK-CHECK-MISSING 'Taskfile.yml: not found; task check is required'
  deviate TASK-DOCS-CHECK-MISSING 'Taskfile.yml: not found; task docs-check is required'
  if test "${release_workflow_count:-0}" -gt 0; then
    deviate TASK-RELEASE-GATE-MISSING 'Taskfile.yml: not found; task release-gate is required because a tag-push workflow exists'
  fi
  if test "${ci_health_uses_task:-0}" -eq 1; then
    deviate TASK-LANE-MISSING 'Taskfile.yml: not found; task ci-health is required by job ci-health'
  fi
else
  tasks_json="$(yq -o=json -I=0 '.tasks // {}' "$taskfile" 2>/dev/null)" || tasks_json=''
  case "$tasks_json" in '{'*) ;; *) tasks_json='{}' ;; esac
  has_task() { printf '%s' "$tasks_json" | jq -e --arg t "$1" 'has($t)' >/dev/null 2>&1; }
  for t in ci check docs-check; do
    if has_task "$t"; then printf -- '- `%s`: present\n' "$t"; else printf -- '- `%s`: missing\n' "$t"; fi
  done
  has_task ci || deviate TASK-CI-MISSING "$(basename "$taskfile"): task ci is required; copy it from the skill asset assets/Taskfile.ci.yml"
  has_task check || deviate TASK-CHECK-MISSING "$(basename "$taskfile"): task check is required"
  has_task docs-check || deviate TASK-DOCS-CHECK-MISSING "$(basename "$taskfile"): task docs-check is required"
  if test "${release_workflow_count:-0}" -gt 0; then
    if has_task release-gate; then printf -- '- `release-gate`: present\n'; else printf -- '- `release-gate`: missing\n'; deviate TASK-RELEASE-GATE-MISSING "$(basename "$taskfile"): task release-gate is required because a tag-push workflow exists; copy it from assets/Taskfile.ci.yml and fill in the repository's deep checks"; fi
  fi
  while IFS= read -r job; do
    test -n "$job" || continue
    case "$job" in
      ci-required) ;;
      ci-health)
        if test "${ci_health_uses_task:-0}" -eq 1; then
          has_task ci-health || deviate TASK-LANE-MISSING "$(basename "$taskfile"): task ci-health is required by job ci-health"
        fi
        ;;
      ci-*) has_task "$job" || deviate TASK-LANE-MISSING "$(basename "$taskfile"): task $job is required by job $job" ;;
    esac
  done <<< "${job_names:-}"
fi
if test -x "$repo_root/scripts/ci-classify.sh"; then
  printf -- '- `scripts/ci-classify.sh`: present\n'
else
  printf -- '- `scripts/ci-classify.sh`: missing\n'
  deviate CLASSIFY-MISSING 'scripts/ci-classify.sh: missing or not executable; copy the skill asset assets/ci-classify.sh to scripts/ci-classify.sh and chmod +x it'
fi
printf '\n'

# --- default-branch rules
printf '## Default-branch rules\n\n'
rules_json=""
repository_json=""
rules_configured=0
rules_source='not checked (set CI_AUDIT_RULESET=live or CI_AUDIT_RULESET_JSON=<file>)'
legacy_protection='not checked'
legacy_reason=""
default_branch=""
rules_single_array() {
  printf '%s' "$rules_json" | jq -s -e 'length == 1 and (.[0] | type == "array")' >/dev/null 2>&1 \
    || { printf 'error: default-branch rules source is not exactly one JSON array: %s\n' "$rules_origin" >&2; exit 2; }
}
gh_failed() { # what, detail
  printf 'error: cannot read %s via gh: %s\n' "$1" "$(printf '%s' "$2" | tr '\n' ' ')" >&2
  exit 2
}
if test -n "${CI_AUDIT_RULESET_JSON:-}"; then
  rules_configured=1
  rules_origin="$CI_AUDIT_RULESET_JSON"
  rules_source="\`$CI_AUDIT_RULESET_JSON\`"
  rules_json="$(cat "$CI_AUDIT_RULESET_JSON" 2>/dev/null)" || {
    printf 'error: cannot read CI_AUDIT_RULESET_JSON: %s\n' "$CI_AUDIT_RULESET_JSON" >&2
    exit 2
  }
elif test "${CI_AUDIT_RULESET:-}" = live; then
  rules_configured=1
  require_command gh
  unset GH_REPO
  export GH_HOST=github.com
  origin_url="$(git -C "$repo_root" remote get-url origin 2>/dev/null || true)"
  if test -z "$origin_url"; then
    printf 'error: cannot read default-branch rules: no origin remote to derive a GitHub slug from\n' >&2
    exit 2
  fi
  case "$origin_url" in
    https://github.com/?*/?* | git@github.com:?*/?*) ;;
    *)
      printf 'error: cannot read default-branch rules: origin %s is not a github.com repository URL\n' "$origin_url" >&2
      exit 2
      ;;
  esac
  slug="$(printf '%s' "$origin_url" | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')"
  rules_origin="live $slug"
  repository_json="$(gh api "repos/$slug" 2>&1)" \
    || gh_failed "the default branch of $slug" "$repository_json"
  default_branch="$(printf '%s' "$repository_json" | jq -er '.default_branch | strings' 2>/dev/null)" \
    || gh_failed "the default branch of $slug" 'missing branch metadata'
  test -n "$default_branch" || gh_failed "the default branch of $slug" 'empty response'
  default_branch_enc="$(jq -rn --arg s "$default_branch" '$s | @uri')"
  pages="$(gh api --paginate "repos/$slug/rules/branches/$default_branch_enc" 2>&1)" \
    || gh_failed "default-branch rules for $slug" "$pages"
  rules_json="$(jq -ces '
    select(length > 0 and all(.[]; type == "array" and all(.[]; (.type | type == "string" and length > 0))))
    | add' <<< "$pages" 2>/dev/null)" \
    || gh_failed "default-branch rules for $slug" 'missing or malformed rules page'
  rules_source="live \`$slug\` \`$default_branch\`"
  rules_origin="live $slug $default_branch"
  if protection_err="$(gh api --silent "repos/$slug/branches/$default_branch_enc/protection" 2>&1)"; then
    legacy_protection=present
  elif grep -q 'HTTP 404' <<< "$protection_err"; then
    legacy_protection=absent
  else
    legacy_protection=unknown
    legacy_reason="$(printf '%s' "$protection_err" | tr '\n' ' ')"
  fi
fi
printf -- '- Source: %s\n' "$rules_source"
printf -- '- Legacy branch protection: %s\n' "$legacy_protection"
if test "$rules_configured" -eq 1; then
  rules_single_array
  r() { printf '%s' "$rules_json" | jq -e "$1" >/dev/null 2>&1; }
  mq_rule_count="$(printf '%s' "$rules_json" | jq -r '[.[] | select(type=="object" and .type=="merge_queue")] | length')"
  r 'any(.[]; .type=="pull_request")' || deviate RULES-PR 'default branch: a pull_request rule is required (no direct pushes)'
  r 'any(.[]; .type=="pull_request" and (.parameters.allowed_merge_methods // []) == ["squash"])' || deviate RULES-SQUASH 'default branch: allowed merge methods must be exactly [squash]'
  r 'any(.[]; .type=="deletion")' || deviate RULES-DELETION 'default branch: deletion must be blocked'
  r 'any(.[]; .type=="non_fast_forward")' || deviate RULES-FF 'default branch: force pushes must be blocked'
  if test "$mq_rule_count" -gt 0; then
    printf -- '- Merge mode: `queue`\n'
    if test "$mq_rule_count" -gt 1; then
      deviate RULES-MQ "default branch: expected exactly one merge_queue rule, found $mq_rule_count"
    fi
    r 'any(.[]; .type=="merge_queue" and .parameters.merge_method=="SQUASH" and .parameters.grouping_strategy=="ALLGREEN" and .parameters.max_entries_to_build==1)' \
      || deviate RULES-MQ 'default branch: merge_queue rule must use SQUASH merge_method, ALLGREEN grouping_strategy, and sequential max_entries_to_build: 1'
    r 'any(.[]; .type=="required_status_checks") and all(.[] | select(.type=="required_status_checks"); .parameters.strict_required_status_checks_policy==false)' \
      || deviate RULES-STRICT 'default branch: queue mode sets strict_required_status_checks_policy to false across all contributing required_status_checks rules (the merge queue builds on live base)'
    if test "$has_merge_group" -ne 1; then
      deviate RULES-MQ-TRIGGER 'default branch: merge_queue rule is active, but ci.yml does not trigger on merge_group'
    fi
    if test -x "$repo_root/scripts/main-ci-health.sh" && test "$has_ci_health" -ne 1; then
      deviate CI-HEALTH-MISSING 'default branch: merge_queue rule is active and executable scripts/main-ci-health.sh is declared, so ci.yml must define and require the terminal ci-health job'
    fi
  else
    printf -- '- Merge mode: `direct`\n'
    r 'any(.[]; .type=="required_status_checks" and .parameters.strict_required_status_checks_policy==true)' \
      || deviate RULES-STRICT 'default branch: required status checks must be strict (branch up to date)'
  fi
  if ! r 'all(.[] | select(.type=="required_status_checks") | (.parameters.required_status_checks // [])[]; type=="object" and .integration_id == 15368)'; then
    deviate RULES-CHECKS 'default branch: every required status check must be pinned to GitHub Actions (integration_id 15368)'
  fi
  actual_contexts="$(printf '%s' "$rules_json" | jq -c '[.[] | select(.type=="required_status_checks") | .parameters.required_status_checks[]? | select(.integration_id == 15368) | .context] | unique | sort' 2>/dev/null)" || actual_contexts=''
  test -n "$actual_contexts" || actual_contexts='[]'
  if test -z "${job_names:-}"; then
    printf -- '- Required contexts (from rulesets only): expected unknown (ci.yml missing or unparseable), actual `%s`\n' "$actual_contexts"
  else
    expected_contexts="$(printf '%s\n' "$job_names" | { grep -E '^ci-' || true; } | LC_ALL=C sort | jq -R . | jq -sc .)"
    printf -- '- Required contexts (from rulesets only): expected `%s`, actual `%s`\n' "$expected_contexts" "$actual_contexts"
    test "$expected_contexts" = "$actual_contexts" || deviate RULES-CHECKS "default branch: required status checks must be exactly the ci-* jobs $expected_contexts (actual $actual_contexts)"
  fi
  # Advisory only. A repository response cannot prove plan entitlement,
  # organization fork policy, scratch qualification or cutover authority.
  if test "$mq_rule_count" -gt 0; then
    printf -- '- Queue recommendation: preserve the existing queue. Resolve any deviations before further changes.\n'
  elif test -n "$repository_json"; then
    recommendation="$(printf '%s' "$repository_json" | jq -r '
      if .owner.type == "User" then "direct (personal repository)"
      elif .owner.type != "Organization" then "verify owner and eligibility"
      elif .visibility == "public" then "direct under current fork policy (GitHub supports public organization queues)"
      elif .visibility != "private" then "verify visibility and entitlement"
      elif .allow_forking != false then "hold adoption until fork policy is verified and forks are disabled"
      elif .allow_squash_merge != true or .allow_merge_commit != false or .allow_rebase_merge != false or .allow_auto_merge != false then "review squash-only and auto-merge prerequisites before qualification"
      else "candidate for queue qualification subject to Enterprise Cloud, organization fork policy and migration section 9 approval" end')"
    printf -- '- Queue recommendation: %s\n' "$recommendation"
  fi
  case "$legacy_protection" in
    present) deviate RULES-LEGACY 'default branch: legacy branch protection is present; the rule checks above read rulesets only, so any protection it enforces (required checks, strict, reviews) is not reflected above. Delete the legacy protection, then apply the ruleset' ;;
    unknown) deviate RULES-LEGACY "default branch: legacy branch protection state unknown (gh returned $legacy_reason); verify and remove it manually" ;;
  esac
fi
printf '\n'

if test -n "$other_single_branch_pushes"; then
  authoritative_default_branch="${default_branch:-}"
  if test -z "$authoritative_default_branch"; then
    origin_head="$(git -C "$repo_root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)"
    case "$origin_head" in
      origin/?*) authoritative_default_branch="${origin_head#origin/}" ;;
    esac
  fi
  if test -n "$authoritative_default_branch"; then
    while IFS=$'\t' read -r push_rel push_branch; do
      test -n "$push_rel" || continue
      if test "$push_branch" != "$authoritative_default_branch"; then
        deviate WF-PUSH-BRANCH "$push_rel: push.branches targets \`$push_branch\`, not the default branch \`$authoritative_default_branch\`; non-required branch-push workflows are permitted only on the default branch for repository-declared post-merge validation"
      fi
    done <<< "$other_single_branch_pushes"
  fi
fi

# --- deviations
printf '## Deviations\n\n'
if test -z "$deviations"; then
  printf -- '- None. Repository conforms to the standard.\n'
  exit 0
fi
printf '%s\n' "$deviations"
exit 3
