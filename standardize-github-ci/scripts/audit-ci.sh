#!/usr/bin/env bash
# Read-only conformance audit of one repository against the portfolio CI standard
# (standardize-github-ci/references/ci-policy.md), or against its merge-queue variant
# when scripts/select-ci-asset.sh chooses ci.merge-queue.yml for the repository.
#
# Usage: audit-ci.sh [repository-path]
# Env:   CI_AUDIT_RULESET_JSON=<file>  audit default-branch rules from this JSON (array from
#                                      GET /repos/{o}/{r}/rules/branches/{branch}) instead of GitHub
#        CI_AUDIT_RULESET=live         query GitHub with gh for the default-branch rules
# Exit:  0 conformant, 3 deviations found, 2 usage or tool error. Every audit, direct or
#        variant, first asks scripts/select-ci-asset.sh which standard applies, so its
#        refusals are exit 2 here too: a dot-prefixed *.yml or *.yaml workflow, an
#        unreadable workflow, or a workflow with a backslash that mikefarah yq v4 is
#        unavailable to read or cannot parse.
#
# The merge-queue variant needs the skills repository's shared files beside the skill
# (<skill>/../_shared, the installed layout): scripts/mq and ci-queue/policy.sh and
# placeholder.sh; a missing one is exit 2. For a variant, `mq shape` replaces the
# structural checks of ci.yml (one deviation per line it prints); the pin, cache,
# Taskfile, classifier and other-workflow checks still run. Rules: a fixture is compared
# with the policy by policy.sh's normalization in the mode the fixture shows (a
# merge_queue rule is queue; otherwise an active policy is direct, a pending one
# dormant); live, `mq mode` reads the audited repository's default branch: queue or
# direct variant conform, direct (a plain target) and any other hold are deviations,
# hold: indeterminate is exit 2, and any mq failure is exit 2. Live, the audit's own gh
# reads (default branch, legacy protection) go to github.com, the host mq pins; on the
# variant path a legacy-protection probe that is neither 200 nor 404 is exit 2. Rules
# from a fixture must be exactly one top-level JSON array. Checkout inputs (.github,
# its workflows and policy files, scripts and the vendored copy) follow one entry-type
# rule, scripts/checkout-entry.sh, shared with select-ci-asset.sh. A _shared file the
# audit cannot read, source or hash is exit 2.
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

case "${BASH_SOURCE[0]}" in */*) script_dir="${BASH_SOURCE[0]%/*}" ;; *) script_dir=. ;; esac
script_dir="$(cd "$script_dir" && pwd -P)"
skill_dir="${script_dir%/*}"
shared_dir="${skill_dir%/*}/_shared"

# --- direct standard or merge-queue variant: select-ci-asset.sh decides, for the audit
# and for apply alike
ci_asset="$("$BASH" "$script_dir/select-ci-asset.sh" "$repo_root")" || {
  printf 'error: cannot tell whether %s uses the merge-queue variant (select-ci-asset.sh failed)\n' "$repo_root" >&2
  exit 2
}
case "$ci_asset" in
  ci.yml) variant=0 ;;
  ci.merge-queue.yml) variant=1 ;;
  *) printf 'error: select-ci-asset.sh printed %s\n' "$ci_asset" >&2; exit 2 ;;
esac
if test "$variant" -eq 1; then
  # The entry-type rule for checkout inputs, shared with select-ci-asset.sh.
  checkout_kind='' checkout_problem='' checkout_reason=''
  # shellcheck source=SCRIPTDIR/checkout-entry.sh disable=SC1091
  . "$script_dir/checkout-entry.sh" || {
    printf 'error: cannot load %s\n' "$script_dir/checkout-entry.sh" >&2
    exit 2
  }
  mq="$shared_dir/scripts/mq"
  ciq_lib="$shared_dir/ci-queue/policy.sh"
  ciq_placeholder="$shared_dir/ci-queue/placeholder.sh"
  # Present, readable (and for mq executable): a file the audit cannot read is a tool
  # error naming it, never exit 1 or a drift finding.
  for shared_file in "$mq" "$ciq_lib" "$ciq_placeholder"; do
    test -f "$shared_file" || {
      printf 'error: the merge-queue variant needs %s (the skills repository'"'"'s _shared, installed beside this skill)\n' "$shared_file" >&2
      exit 2
    }
    test -r "$shared_file" || {
      printf 'error: cannot read %s\n' "$shared_file" >&2
      exit 2
    }
  done
  test -x "$mq" || {
    printf 'error: %s is not executable\n' "$mq" >&2
    exit 2
  }
  # Sourced, not run: ciq_schema_errors, ciq_rules_mismatches and ciq_placeholder_digest,
  # the one copy of the version-1 schema, the rules normalization and the placeholder digest.
  # shellcheck source=SCRIPTDIR/../../_shared/ci-queue/policy.sh disable=SC1091
  . "$ciq_lib" || {
    printf 'error: cannot source %s\n' "$ciq_lib" >&2
    exit 2
  }
fi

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
# canonical subset. The merge-queue variant's canonical runner expression,
# ${{ (<placeholder predicate>) && '<label>' || '<label>' }}, contributes both
# of its literal labels: the job runs on either, so either one self-hosted
# brings it under the rule.
mq_runner_re="^[\$][{][{] [(]github[.]event_name == 'pull_request' && github[.]event[.]pull_request[.]base[.]ref == github[.]event[.]repository[.]default_branch && vars[.]MERGE_QUEUE == 'on'[)] && '(?<a>[^']+)' [|][|] '(?<b>[^']+)' [}][}]\$"
cache_violations() { # jobs-map-json
  printf '%s' "$1" | jq -r --arg re "$mq_runner_re" '
    to_entries[]
    | select(.value | type=="object")
    | .key as $name
    | (.value["runs-on"]
       | if type=="string" then [.]
         elif type=="array" then [.[] | select(type=="string")]
         elif type=="object" then ((.labels // []) | if type=="string" then [.] elif type=="array" then [.[] | select(type=="string")] else [] end)
         else [] end
       | map(if test($re) then (capture($re) | .a, .b) else . end)) as $labels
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
printf -- '- Origin: `%s`\n' "$(git -C "$repo_root" remote get-url origin 2>/dev/null || printf 'none')"
if test "$variant" -eq 1; then
  printf -- '- Standard: merge-queue variant (`assets/ci.merge-queue.yml`)\n\n'
else
  printf -- '- Standard: direct (`assets/ci.yml`)\n\n'
fi

# --- merge-queue variant: policy file, vendored policy.sh, template drift
policy_file=""
policy_rel=""
if test "$variant" -eq 1; then
  printf '## Merge-queue variant\n\n'
  active_policy="$repo_root/.github/merge-queue.json"
  pending_policy="$repo_root/.github/merge-queue.pending.json"
  # The same entry-type answers the selector used: absent or a regular in-tree file.
  checkout_require "$repo_root" .github/merge-queue.json absent file || {
    printf 'error: %s\n' "$checkout_reason" >&2
    exit 2
  }
  active_kind=$checkout_kind
  checkout_require "$repo_root" .github/merge-queue.pending.json absent file || {
    printf 'error: %s\n' "$checkout_reason" >&2
    exit 2
  }
  pending_kind=$checkout_kind
  if test "$active_kind" = file; then
    policy_file="$active_policy"
  elif test "$pending_kind" = file; then
    policy_file="$pending_policy"
  fi
  if test "$active_kind" = file && test "$pending_kind" = file; then
    deviate MQ-POLICY-FILE '.github/merge-queue.json and .github/merge-queue.pending.json both exist; keep exactly one: the pending file until activation, the active file after it'
  fi
  if test -z "$policy_file"; then
    printf -- '- Policy: none\n\n'
    deviate MQ-POLICY-FILE 'a workflow mentions merge_group (literal text counts, comments included) but neither .github/merge-queue.json nor .github/merge-queue.pending.json exists; adopt the variant (references/migration.md §9), or remove the text: the trigger or the mention'
  else
    policy_rel="${policy_file#"$repo_root"/}"
    # An invalid policy is a tool error, never a shape finding: nothing can be compared with it.
    policy_errors="$(ciq_schema_errors "$policy_file")" || {
      printf 'error: cannot check %s\n' "$policy_rel" >&2
      exit 2
    }
    if test -n "$policy_errors"; then
      printf 'error: %s is not a valid version-1 policy:\n' "$policy_rel" >&2
      printf '%s\n' "$policy_errors" | sed 's/^/  /' >&2
      exit 2
    fi
    if test "$policy_file" = "$active_policy"; then
      printf -- '- Policy: `%s` (active)\n' "$policy_rel"
    else
      printf -- '- Policy: `%s` (pending: dormant until activation)\n' "$policy_rel"
    fi
    vendored="$repo_root/scripts/ci-queue-policy.sh"
    # The entry-type rule (checkout_require) answers for scripts, then for the file, before
    # bytes and mode are checked. A symlink on either, a non-directory scripts and a
    # non-file copy are MQ-VENDOR (a runner cannot follow a link out of the repository);
    # a confirmed absence is the missing MQ-VENDOR; an entry the audit cannot read or
    # search is a tool error naming it.
    vendor_state=''
    if ! checkout_require "$repo_root" scripts absent dir; then
      case "$checkout_problem" in
        symlink) vendor_state=symlink ;;
        type) vendor_state=scripts-not-dir ;;
        *)
          printf 'error: cannot check %s: %s\n' "$vendored" "$checkout_reason" >&2
          exit 2
          ;;
      esac
    elif test "$checkout_kind" = absent; then
      vendor_state=missing
    elif ! checkout_require "$repo_root" scripts/ci-queue-policy.sh absent file; then
      case "$checkout_problem" in
        symlink) vendor_state=symlink ;;
        type) vendor_state=not-file ;;
        *)
          printf 'error: cannot compare %s with %s: %s\n' "$vendored" "$ciq_lib" "$checkout_reason" >&2
          exit 2
          ;;
      esac
    elif test "$checkout_kind" = absent; then
      vendor_state=missing
    fi
    case "$vendor_state" in
      symlink) deviate MQ-VENDOR 'scripts/ci-queue-policy.sh: a symlink on its path (scripts or the file); replace it with a regular, unchanged, executable copy of _shared/ci-queue/policy.sh in a regular scripts directory' ;;
      scripts-not-dir) deviate MQ-VENDOR 'scripts/ci-queue-policy.sh: missing, because scripts is not a directory; replace scripts with a regular directory holding an unchanged, executable copy of _shared/ci-queue/policy.sh' ;;
      missing) deviate MQ-VENDOR 'scripts/ci-queue-policy.sh: missing; vendor the skills repository'"'"'s _shared/ci-queue/policy.sh there unchanged and make it executable' ;;
      not-file) deviate MQ-VENDOR 'scripts/ci-queue-policy.sh: not a regular file; replace it with an unchanged, executable copy of _shared/ci-queue/policy.sh' ;;
    esac
    if test -z "$vendor_state"; then
      # cmp: 0 identical, 1 a confirmed difference; anything else is a failed comparison.
      vendor_rc=0
      cmp -s "$vendored" "$ciq_lib" || vendor_rc=$?
      case "$vendor_rc" in
        0)
          test -x "$vendored" || deviate MQ-VENDOR 'scripts/ci-queue-policy.sh: not executable; the Queue policy step runs it directly'
          ;;
        1) deviate MQ-VENDOR 'scripts/ci-queue-policy.sh: differs from the shared _shared/ci-queue/policy.sh; replace it with an unchanged copy' ;;
        *)
          printf 'error: cannot compare %s with %s (cmp exit %s)\n' "$vendored" "$ciq_lib" "$vendor_rc" >&2
          exit 2
          ;;
      esac
    fi
    sentinel="$(jq -r .workflow_contract_run "$skill_dir/assets/merge-queue.json")" || {
      printf 'error: cannot read the template policy %s\n' "$skill_dir/assets/merge-queue.json" >&2
      exit 2
    }
    if test "$(jq -r .workflow_contract_run "$policy_file")" = "$sentinel"; then
      deviate MQ-CONTRACT-RUN "$policy_rel: workflow_contract_run is still the template's placeholder; set it, and the Workflow contract step with it, to the exact invocation of the repository's workflow contract validator"
    fi
    # The shared digest, run where its own failures stop it (errexit inside the
    # substitution) and its status is kept; anything but 64 lowercase hex digits is a
    # failed digest, a tool error, never drift.
    hex64_re='^[0-9a-f]{64}$'
    set +e
    placeholder_digest="$(set -e; ciq_placeholder_digest "$ciq_placeholder" 2>/dev/null)"
    digest_rc=$?
    set -e
    if test "$digest_rc" -ne 0 || ! [[ $placeholder_digest =~ $hex64_re ]]; then
      printf 'error: cannot compute the digest of %s with ciq_placeholder_digest (exit %s)\n' "$ciq_placeholder" "$digest_rc" >&2
      exit 2
    fi
    if test "$(jq -r .placeholder_sha256 "$policy_file")" != "$placeholder_digest"; then
      deviate MQ-PLACEHOLDER-DIGEST "$policy_rel: placeholder_sha256 differs from the shared _shared/ci-queue/placeholder.sh ($placeholder_digest); update it together with every Placeholder step body"
    fi
    printf '\n'
  fi
fi

# Compare only with the trusted renderer. Never invoke a target script or Taskfile.
managed=0
pipeline="$repo_root/.github/ci-pipeline.json"
async_lanes=""
if [ -e "$pipeline" ] || [ -L "$pipeline" ]; then
  require_command python3
  if [ -L "$pipeline" ] || [ ! -f "$pipeline" ]; then
    deviate CI-PIPELINE 'expected a regular ci-pipeline.json'
  elif plan_check="$(python3 "$skill_dir/scripts/render-pipeline.py" "$repo_root" 2>&1)"; then
    printf '%s\n\n' 'Managed pipeline files match the selected profile.'
    if jq -e 'has("required")' "$pipeline" >/dev/null; then managed=1; fi
    async_lanes="$(jq -r '(.async // {}) | keys[]' "$pipeline")"
  else
    deviate CI-PIPELINE "$plan_check"
  fi
elif [ -n "$policy_file" ] && jq -e '.post_merge_health or any(.lanes[]; has("independent"))' "$policy_file" >/dev/null; then
  deviate CI-PIPELINE 'routing and health extensions require .github/ci-pipeline.json and matching generated helpers'
elif [ -f "$repo_root/.github/workflows/main-ci.yml" ] && grep -Eq 'python3 scripts/ci-main[.]py report|go -C scripts/main-ci run [.] status' "$repo_root/.github/workflows/main-ci.yml"; then
  deviate CI-PIPELINE 'generated reporting requires .github/ci-pipeline.json'
fi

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
printf '## Required workflow `.github/workflows/ci.yml`\n\n'
if ! test -f "$ci_yml"; then
  printf -- '- Missing\n\n'
  deviate CI-MISSING 'ci.yml: required workflow not found'
elif ! wf="$(yq -o=json -I=0 '.' "$ci_yml" 2>/dev/null)"; then
  printf -- '- Present but not parseable as YAML\n\n'
  deviate CI-MISSING 'ci.yml: not parseable as YAML'
else
  j() { printf '%s' "$wf" | jq -e "$1" >/dev/null 2>&1; }

  if test "$variant" -eq 1; then
    # mq shape is the variant's definition: each line it prints is one deviation. It
    # also checks every other workflow (--others) for merge_group and required check names.
    if test -n "$policy_file"; then
      set +e
      shape_out="$("$BASH" "$mq" shape "$ci_yml" --policy "$policy_file" --others "$workflow_dir" 2>&1)"
      shape_rc=$?
      set -e
      case "$shape_rc" in
        0) printf -- '- Shape (`mq shape`): conforms to `%s`\n' "$policy_rel" ;;
        15)
          printf -- '- Shape (`mq shape`): deviates from `%s`\n' "$policy_rel"
          while IFS= read -r shape_line; do
            test -n "$shape_line" || continue
            deviate CI-SHAPE "mq shape: $shape_line"
          done <<< "$shape_out"
          ;;
        *)
          printf 'error: mq shape failed (exit %s):\n%s\n' "$shape_rc" "$shape_out" >&2
          exit 2
          ;;
      esac
    else
      printf -- '- Shape (`mq shape`): not checked, no policy\n'
    fi
  else
    j '(.on|type=="object") and (.on|keys)==["pull_request"] and (.on.pull_request|type=="object") and (.on.pull_request|keys)==["types"] and ((.on.pull_request.types|sort)==["opened","ready_for_review","reopened","synchronize"])' \
      || deviate CI-TRIGGER 'ci.yml: trigger must be exactly pull_request with types [opened, synchronize, reopened, ready_for_review] and no paths or branches filters'
    j '(.concurrency.group|type=="string") and (.concurrency.group|contains("github.event.pull_request.number")) and .concurrency["cancel-in-progress"]==true' \
      || deviate CI-CONCURRENCY 'ci.yml: concurrency must group by github.event.pull_request.number with cancel-in-progress: true'
    j '.permissions == {"contents":"read"}' \
      || deviate CI-PERMISSIONS 'ci.yml: workflow permissions must be exactly contents: read'
    j '(.jobs|type=="object") and (.jobs|has("ci-required"))' \
      || deviate CI-JOBS 'ci.yml: job ci-required is required'
  fi

  job_names="$(printf '%s' "$wf" | jq -r '(.jobs? // {} | if type=="object" then . else {} end) | keys_unsorted[]' 2>/dev/null || true)"
  while IFS= read -r job; do
    test -n "$job" || continue
    case "$job" in
      ci-required) target='task ci' ;;
      ci-*) target="task $job" ;;
      # mq shape reports a job the policy does not list.
      *) test "$variant" -eq 1 && continue; deviate CI-JOB-NAME "ci.yml: job $job is not part of the standard; delete it, or fold its check into task check (ci-required) or into a new task ci-<lane> with its own ci-<lane> job if it must block merging; non-blocking work moves to a non-required workflow"; continue ;;
    esac
    required_jobs="${required_jobs:+$required_jobs, }\`$job\`"
    jobjson="$(printf '%s' "$wf" | jq -c --arg job "$job" '.jobs[$job] | if type=="object" then . else {} end' 2>/dev/null)" || jobjson=''
    test -n "$jobjson" || jobjson='{}'
    stepsjson="$(printf '%s' "$jobjson" | jq -c '(.steps? // []) | if type=="array" then . else [] end' 2>/dev/null)" || stepsjson=''
    test -n "$stepsjson" || stepsjson='[]'
    jj() { printf '%s' "$jobjson" | jq -e "$1" >/dev/null 2>&1; }
    js() { printf '%s' "$stepsjson" | jq -e "$1" >/dev/null 2>&1; }
    jj '(.steps? // []) | (type=="array") and all(type=="object")' \
      || deviate CI-PIN "ci.yml: job $job has a step that is not a mapping; every step must be a run step or a SHA-pinned uses step"
    while IFS= read -r uses; do
      test -n "$uses" || continue
      # Local composite actions and docker:// images carry no ref to pin.
      case "$uses" in ./*|docker://*) continue ;; esac
      printf '%s' "$uses" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_./-]+)?@[0-9a-f]{40}$' \
        || deviate CI-PIN "ci.yml: job $job uses unpinned action $uses"
    done <<< "$(printf '%s' "$stepsjson" | jq -r '.[] | select(type=="object" and has("uses")) | .uses' 2>/dev/null || true)"
    # The variant's remaining job checks are mq shape's.
    test "$variant" -eq 0 || continue
    jj '(.if|type=="string") and (.if|contains("!github.event.pull_request.draft")) and (.if|contains("github.event.pull_request.head.repo.full_name == github.repository"))' \
      || deviate CI-GUARD "ci.yml: job $job must guard with !github.event.pull_request.draft && head.repo.full_name == github.repository"
    jj '.["timeout-minutes"]|type=="number"' \
      || deviate CI-TIMEOUT "ci.yml: job $job must set timeout-minutes"
    # needs: is permitted only for a cross-runner artifact exchange: the job is a destination ci-<lane> (never
    # ci-required), every target is a different ci-* job in this workflow (hence itself a required check), and the
    # job must keep GitHub's implicit success gate: no status function at all (always/failure/cancelled would run after
    # an upstream failure; !success() or success() == false would skip after a green upstream, and a skipped required
    # check counts as passing). GitHub expression functions are case-insensitive and allow spaces.
    if jj 'has("needs")'; then
      needs_list="$(printf '%s' "$jobjson" | jq -r '.needs | if type=="array" then .[] elif type=="string" then . else empty end' 2>/dev/null || true)"
      needs_ok=true
      test -n "$needs_list" || needs_ok=false
      test "$job" != ci-required || needs_ok=false
      while IFS= read -r dep; do
        test -n "$dep" || continue
        case "$dep" in
          ci-*) { test "$dep" != "$job" && printf '%s\n' "$job_names" | grep -qxF -- "$dep"; } || needs_ok=false ;;
          *) needs_ok=false ;;
        esac
      done <<< "$needs_list"
      if jj '(.if // "" | tostring) | test("(always|failure|cancelled|success)[[:space:]]*\\("; "i")'; then needs_ok=false; fi
      if test "$needs_ok" = true && test "$managed" -eq 1; then
        : # Generated routing is inventoried separately below.
      elif test "$needs_ok" = true; then
        needs_edges="${needs_edges:+$needs_edges; }\`$job\` needs $(printf '%s\n' "$needs_list" | sed 's/.*/`&`/' | paste -sd, - | sed 's/,/, /g')"
      else
        deviate CI-NEEDS "ci.yml: job $job may declare needs only as the destination ci-<lane> of a cross-runner artifact exchange: every target must be a different ci-* job in ci.yml, ci-required never depends on other jobs, and the job's if must not call any status function (always(), failure(), cancelled(), success())"
      fi
    fi
    # Aggregation: fail closed on any use of the needs context inside an expression other than an outputs access
    # (needs.<job>.outputs.<name> or bracket equivalents; a bare .outputs object is not a named output and is rejected). Expression text is every ${{ }} fragment anywhere in the
    # job (spanning lines via [\s\S]) plus the job-level and step-level `if` values, which GitHub evaluates as expressions even
    # without delimiters. This catches .result, .conclusion, wildcard, bracket, toJSON(needs), and future spellings.
    if printf '%s' "$jobjson" | jq -e '
        ([.. | strings | scan("\\$\\{\\{[\\s\\S]*?\\}\\}")]
         + [(.if // "" | tostring)]
         + [((.steps? // []) | if type=="array" then .[] else empty end | if type=="object" then (.if // "" | tostring) else "" end)])
        | map(gsub("needs[[:space:]]*(\\.[[:space:]]*[A-Za-z0-9_-]+|\\[[[:space:]]*(\"[^\"]*\"|\u0027[^\u0027]*\u0027)[[:space:]]*\\])[[:space:]]*(\\.[[:space:]]*outputs|\\[[[:space:]]*(\"outputs\"|\u0027outputs\u0027)[[:space:]]*\\])[[:space:]]*(\\.[[:space:]]*[A-Za-z0-9_-]+|\\[[[:space:]]*(\"[^\"]*\"|\u0027[^\u0027]*\u0027)[[:space:]]*\\])"; ""; "i"))
        | any(test("\\bneeds\\b"; "i"))' >/dev/null 2>&1; then
      deviate CI-AGGREGATE "ci.yml: job $job uses the needs context for something other than needs.<job>.outputs.<name> (for example .result, .conclusion, needs.*, or toJSON(needs)); jobs must not aggregate other jobs — each ci-* job is required on its own"
    fi
    jj '(has("strategy")|not) or ((.strategy|type=="object") and (.strategy.matrix == null))' \
      || deviate CI-MATRIX "ci.yml: job $job must not use a matrix; route by job, not by matrix"
    # Managed steps were compared in full, including guards and routing.
    if test "$managed" -eq 0; then
      printf '%s' "$stepsjson" | jq -e --arg t "$target" '[.[] | select(type=="object" and has("run")) | .run] == [$t]' >/dev/null 2>&1 \
        || deviate CI-TARGET "ci.yml: job $job must run exactly one step: $target"
    fi
    js '[.[] | select(type=="object" and ((.uses? // "") | type=="string") and ((.uses? // "") | startswith("actions/checkout@"))) | ((.with? // {}) | if type=="object" then .["fetch-depth"] else null end)] | length > 0 and all(. == 0)' \
      || deviate CI-FETCH-DEPTH "ci.yml: job $job must check out with fetch-depth: 0"
  done <<< "$job_names"

  jobs_map="$(printf '%s' "$wf" | jq -c '(.jobs? // {}) | if type=="object" then . else {} end' 2>/dev/null)" || jobs_map='{}'
  test -n "$jobs_map" || jobs_map='{}'
  while IFS=$'\t' read -r cache_job cache_uses; do
    test -n "$cache_job" || continue
    deviate CI-CACHE "ci.yml: job $cache_job runs on a self-hosted label but $cache_uses leaves the GitHub Actions cache enabled; self-hosted jobs never use it — set cache: false on actions/setup-go steps, drop enabled cache inputs from other setup actions, and remove actions/cache steps"
  done <<< "$(cache_violations "$jobs_map")"

  printf -- '- Required jobs: %s\n' "${required_jobs:-none}"
  printf -- '- Artifact-exchange edges: %s\n' "${needs_edges:-none}"
  if [ "$managed" -eq 1 ]; then
    if [ "$variant" -eq 1 ]; then
      routing_profile="$policy_file"
    else
      routing_profile="$pipeline"
    fi
    jq -r '
      (.lanes // .required) as $lanes | $lanes | to_entries[]
      | select(.value.independent)
      | "- Routed job `\(.key)` needs `ci-required`. Independent paths `\(.value.independent)` use `\($lanes["ci-required"].runs_on)`. Native runner `\(.value.runs_on)`."
    ' "$routing_profile"
  fi
  printf -- '- Runners:\n'
  printf '%s' "$wf" | jq -r '(.jobs? // {} | if type=="object" then . else {} end) | to_entries[] | "  - `\(.key)` = `\((.value | if type=="object" then .["runs-on"] else null end) | tostring)`"' 2>/dev/null || true
  printf '\n'
fi

# --- other workflows
# Same tolerance as the required workflow: an unparseable or oddly-shaped
# document is reported and skipped rather than aborting the run.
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
    if printf '%s' "$owf" | jq -e '.on | if type=="string" then (.=="pull_request" or .=="pull_request_target") elif type=="array" then (index("pull_request")!=null or index("pull_request_target")!=null) elif type=="object" then (has("pull_request") or has("pull_request_target")) else false end' >/dev/null 2>&1; then
      deviate WF-PR-TRIGGER "$rel: only ci.yml may use pull_request or pull_request_target; move this workflow to schedule, push tags, workflow_dispatch, or default-branch push for repository-declared post-merge validation"
    fi
    # Non-required branch-push workflows are permitted only as push.branches targeting the single default branch
    # for repository-declared post-merge validation. Tag-only pushes remain release workflows (WF-RELEASE-GATE).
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
    # `task ci` / `task ci-<lane>` are the PR merge gate: they classify against a PR merge base (absent on a tag or
    # schedule) and are deliberately the fast path. A non-required workflow must call a purpose-named target instead
    # (for example `task release-gate` or `task nightly`) so it does not silently inherit the narrower gate.
    ci_calls="$(printf '%s' "$ojobs" | jq -r '[.[] | (if type=="object" then (.steps? // []) else [] end) | (if type=="array" then . else [] end) | .[] | select(type=="object" and has("run")) | (.run|tostring) | scan("(?:^|[[:space:]&|;(<>`])task[[:space:]]+(ci(?:-[A-Za-z0-9_-]+)?)(?=$|[[:space:]&|;)<>`])") | .[0]] | unique | .[]' 2>/dev/null || true)"
    if test -n "$ci_calls"; then
      deviate WF-TASK-CI "$rel: runs $(printf '%s\n' "$ci_calls" | sed 's/.*/`task &`/' | paste -sd, - | sed 's/,/, /g'); ci and ci-<lane> are the PR merge gate (fast path, classified against a PR merge base) — call a purpose-named Taskfile target such as release-gate or nightly instead"
    fi
    # A tag-push (release) workflow must run `task release-gate`, the repository-owned release gate, so the
    # validation that precedes an immutable release is named, visible, and never silently the fast PR gate.
    if printf '%s' "$owf" | jq -e '.on | type=="object" and (.push | type=="object") and (.push | has("tags"))' >/dev/null 2>&1; then
      release_workflow_count=$((release_workflow_count + 1))
      if ! printf '%s' "$ojobs" | jq -e '[.[] | (if type=="object" then (.steps? // []) else [] end) | (if type=="array" then . else [] end) | .[] | select(type=="object" and has("run")) | (.run|tostring)] | any(test("(?:^|[[:space:]&|;(<>`])task[[:space:]]+release-gate(?:$|[[:space:]&|;)<>`])"))' >/dev/null 2>&1; then
        deviate WF-RELEASE-GATE "$rel: tag-push workflow does not run task release-gate; every release workflow runs the repository's release gate before publishing"
      fi
    fi
    # A job that calls a reusable workflow (`uses:` at job level) cannot carry timeout-minutes; the called workflow owns them.
    missing_timeouts="$(printf '%s' "$ojobs" | jq -r '[to_entries[] | select(.value | (type!="object") or (((.uses|type)!="string" or .uses=="") and .["timeout-minutes"] == null)) | .key] | join(", ")' 2>/dev/null)" || missing_timeouts=''
    if test -n "$missing_timeouts"; then
      deviate WF-TIMEOUT "$rel: jobs missing timeout-minutes: $missing_timeouts"
    fi
    while IFS= read -r uses; do
      test -n "$uses" || continue
      # Local composite actions and docker:// images carry no ref to pin.
      case "$uses" in ./*|docker://*) continue ;; esac
      printf '%s' "$uses" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_./-]+)?@[0-9a-f]{40}$' \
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
      ci-*) has_task "$job" || deviate TASK-LANE-MISSING "$(basename "$taskfile"): task $job is required by job $job" ;;
    esac
  done <<< "${job_names:-}"
  while IFS= read -r job; do
    test -n "$job" || continue
    has_task "$job" || deviate TASK-LANE-MISSING "missing post-merge task $job"
  done <<< "$async_lanes"
fi
if test -x "$repo_root/scripts/ci-classify.sh"; then
  printf -- '- `scripts/ci-classify.sh`: present\n'
  if ! cmp -s "$repo_root/scripts/ci-classify.sh" "$skill_dir/assets/ci-classify.sh"; then
    deviate CLASSIFY-DRIFT 'review and synchronize scripts/ci-classify.sh with the current skill asset before relying on routing'
  fi
else
  printf -- '- `scripts/ci-classify.sh`: missing\n'
  deviate CLASSIFY-MISSING 'scripts/ci-classify.sh: missing or not executable; copy the skill asset assets/ci-classify.sh to scripts/ci-classify.sh and chmod +x it'
fi
printf '\n'

# Keep this read-only. Taskfile variables are inventory, never proof of which
# commands run. Never execute an audited checkout to discover its routing.
printf '## Validation cost (advisory)\n\n'
printf '%s\n' '- Every applicable job above acquires its runner before Taskfile selection. Check waits and no-op lanes separately.'
if test -n "$taskfile"; then
  yq -o=json -I=0 '.vars // {}' "$taskfile" 2>/dev/null | jq -r '
    objects | to_entries[] | select(.key | test("^CI_.*_GLOBS$"))
    | "- Declared `\(.key)` = `\(.value | if type=="string" then tojson else "dynamic" end)`"
  ' 2>/dev/null || printf '%s\n' '- Could not inventory Taskfile glob variables.'
fi
printf '%s\n\n' '- Timing unmeasured. Compare representative attempts with `scripts/ci-timing.sh OWNER/REPO RUN_ID ATTEMPT` in the skill.'

# --- default-branch rules
# Fails closed: a configured rules source that cannot be read, is empty, or is
# not a JSON array is a tool error (exit 2), never a silent pass. The same goes
# for any gh call in live mode -- an unauthenticated or rate-limited run must
# not be reported as "no rules found".
printf '## Default-branch rules\n\n'
rules_json=""
rules_configured=0
rules_source='not checked (set CI_AUDIT_RULESET=live or CI_AUDIT_RULESET_JSON=<file>)'
legacy_protection='not checked'
legacy_reason=""
mode_line=""
default_branch=""
# Exactly one top-level JSON array: never empty text, malformed text or a stream of values.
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
  # Every gh read goes to github.com, the host mq pins: never an ambient GH_HOST or GH_REPO.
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
  default_branch="$(gh api "repos/$slug" --jq .default_branch 2>&1)" \
    || gh_failed "the default branch of $slug" "$default_branch"
  test -n "$default_branch" || gh_failed "the default branch of $slug" 'empty response'
  if test "$variant" -eq 1; then
    # mq mode reads the rules, rulesets, variables and settings and compares them with the
    # policy at the branch tip, with the mode-dependent strictness.
    set +e
    mode_out="$("$BASH" "$mq" mode --repo "$slug" --base "$default_branch" 2>&1)"
    mode_rc=$?
    set -e
    mode_line="${mode_out%%$'\n'*}"
    case "$mode_rc:$mode_line" in
      '0:queue' | '0:direct variant') ;;
      '0:direct')
        deviate RULES-MODE "default branch: mq mode reports \`$mode_line\`; the target is still on the direct standard, which is expected until the adoption PR merges (references/migration.md §9)"
        ;;
      '3:hold: indeterminate'*)
        printf 'error: cannot read the merge mode of %s %s: mq mode reports %s\n' "$slug" "$default_branch" "$mode_line" >&2
        exit 2
        ;;
      '3:hold: '*)
        deviate RULES-MODE "default branch: mq mode reports \`$mode_line\`; the live rules, variables or settings disagree with the policy or are between modes; a hold: policy while MERGE_QUEUE is on and no merge_queue rule is present is a rule loss (references/migration.md §9 owner procedures)"
        ;;
      *)
        printf 'error: mq mode failed for %s %s (exit %s): %s\n' "$slug" "$default_branch" "$mode_rc" "$(printf '%s' "$mode_out" | tr '\n' ' ')" >&2
        exit 2
        ;;
    esac
  else
    rules_json="$(gh api "repos/$slug/rules/branches/$default_branch" 2>&1)" \
      || gh_failed "default-branch rules for $slug" "$rules_json"
  fi
  rules_source="live \`$slug\` \`$default_branch\`"
  rules_origin="live $slug $default_branch"
  # A 404 means "not protected"; anything else (403, 401, network) is unknown,
  # and unknown must not read as absent.
  if protection_err="$(gh api --silent "repos/$slug/branches/$default_branch/protection" 2>&1)"; then
    legacy_protection=present
  elif printf '%s' "$protection_err" | grep -q 'HTTP 404'; then
    legacy_protection=absent
  elif test "$variant" -eq 1; then
    # The variant path: an unread protection state is a failed read, not a removal hint.
    gh_failed "the legacy branch protection of $slug $default_branch" "$protection_err"
  else
    legacy_protection=unknown
    legacy_reason="$(printf '%s' "$protection_err" | tr '\n' ' ')"
  fi
fi
printf -- '- Source: %s\n' "$rules_source"
printf -- '- Legacy branch protection: %s\n' "$legacy_protection"
if test "$rules_configured" -eq 1 && test "$variant" -eq 1 && test -n "$mode_line"; then
  printf -- '- Merge mode (`mq mode`): `%s`\n' "$mode_line"
elif test "$rules_configured" -eq 1 && test "$variant" -eq 1; then
  rules_single_array
  if test -z "$policy_file"; then
    printf -- '- Merge mode (from the rules): not compared, no policy\n'
  else
    # The mode the fixture shows: a merge_queue rule is queue; otherwise an active policy
    # is direct and a pending one dormant. A queue rule with only a pending policy is
    # compared as dormant, as mq mode does.
    if printf '%s' "$rules_json" | jq -e 'any(.[]; type=="object" and .type=="merge_queue")' >/dev/null 2>&1; then
      rules_mode=queue
    elif test "$policy_file" = "$active_policy"; then
      rules_mode=direct
    else
      rules_mode=dormant
    fi
    if test "$rules_mode" = queue && test "$policy_file" != "$active_policy"; then
      deviate RULES-POLICY 'default branch: a merge_queue rule is live while the policy is only pending; remove the rule, or activate the policy (references/migration.md)'
      rules_mode=dormant
    fi
    printf -- '- Merge mode (from the rules): `%s`\n' "$rules_mode"
    # The text already read and checked above, never a second read of the source.
    rules_mismatches="$(ciq_rules_mismatches "$policy_file" <(printf '%s\n' "$rules_json") "$rules_mode")" || {
      printf 'error: cannot compare %s with %s\n' "$rules_origin" "$policy_rel" >&2
      exit 2
    }
    while IFS= read -r rules_line; do
      test -n "$rules_line" || continue
      case "$rules_line" in
        *' is missing from the rules response' | 'the rules response is not a list of rules')
          printf 'error: default-branch rules from %s: %s\n' "$rules_origin" "$rules_line" >&2
          exit 2
          ;;
      esac
      deviate RULES-POLICY "default branch ($rules_mode mode): $rules_line"
    done <<< "$rules_mismatches"
  fi
elif test "$rules_configured" -eq 1; then
  rules_single_array
  r() { printf '%s' "$rules_json" | jq -e "$1" >/dev/null 2>&1; }
  r 'any(.[]; .type=="pull_request")' || deviate RULES-PR 'default branch: a pull_request rule is required (no direct pushes)'
  r 'any(.[]; .type=="pull_request" and (.parameters.allowed_merge_methods // []) == ["squash"])' || deviate RULES-SQUASH 'default branch: allowed merge methods must be exactly [squash]'
  r 'any(.[]; .type=="deletion")' || deviate RULES-DELETION 'default branch: deletion must be blocked'
  r 'any(.[]; .type=="non_fast_forward")' || deviate RULES-FF 'default branch: force pushes must be blocked'
  r 'any(.[]; .type=="required_status_checks" and .parameters.strict_required_status_checks_policy==true)' || deviate RULES-STRICT 'default branch: required status checks must be strict (branch up to date)'
  actual_contexts="$(printf '%s' "$rules_json" | jq -c '[.[] | select(.type=="required_status_checks") | .parameters.required_status_checks[]? | .context] | sort' 2>/dev/null)" || actual_contexts=''
  test -n "$actual_contexts" || actual_contexts='[]'
  if test -z "${job_names:-}"; then
    # CI-MISSING already covers this; comparing against no jobs would only add noise.
    printf -- '- Required contexts (from rulesets only): expected unknown (ci.yml missing or unparseable), actual `%s`\n' "$actual_contexts"
  else
    expected_contexts="$(printf '%s\n' "$job_names" | { grep -E '^ci-' || true; } | LC_ALL=C sort | jq -R . | jq -sc .)"
    printf -- '- Required contexts (from rulesets only): expected `%s`, actual `%s`\n' "$expected_contexts" "$actual_contexts"
    test "$expected_contexts" = "$actual_contexts" || deviate RULES-CHECKS "default branch: required status checks must be exactly the ci-* jobs $expected_contexts (actual $actual_contexts)"
  fi
fi
if test "$rules_configured" -eq 1; then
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

if [ -n "$default_branch" ] && [ -f "$pipeline" ] && [ ! -L "$pipeline" ]; then
  jq -e --arg b "$default_branch" '.branch == $b' "$pipeline" >/dev/null || deviate CI-PIPELINE 'pipeline branch must match the actual default branch'
fi

# --- deviations
printf '## Deviations\n\n'
if test -z "$deviations"; then
  printf -- '- None. Repository conforms to the standard.\n'
  exit 0
fi
printf '%s\n' "$deviations"
exit 3
