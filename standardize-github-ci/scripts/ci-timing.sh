#!/usr/bin/env bash
# Read one workflow attempt. No inference about applicability from duration.
set -euo pipefail
if [[ $# != 3 || ! $1 =~ ^[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+$ || ! $2 =~ ^[1-9][0-9]*$ || ! $3 =~ ^[1-9][0-9]*$ ]]; then
  echo 'usage: ci-timing.sh OWNER/REPO RUN_ID ATTEMPT' >&2
  exit 2
fi

endpoint="repos/$1/actions/runs/$2/attempts/$3"
run="$(gh api "$endpoint" | jq -c '{id,run_attempt,status,conclusion,path,head_sha,event,run_started_at}')"
pages="$(gh api --paginate "$endpoint/jobs?per_page=100")"
jq -rs --arg repo "$1" --arg id "$2" --arg attempt "$3" --argjson run "$run" '
  def seconds($a; $b):
    try (($b | fromdateiso8601) - ($a | fromdateiso8601) | if . < 0 then null else . end)
    catch null;
  def work:
    [.steps[]? | select(.name == "Task" or .name == "Health gate" or .name == "Health"
      or (.name | test("^Run task ci(-[A-Za-z0-9_-]+)?$|^Run .*/main-ci-health[.]sh$")))]
    | if length == 1 and .[0].conclusion != "skipped" then .[0] else null end;
  def durations:
    if .conclusion == "skipped" then [null,null,null,null]
    else work as $t | [seconds(.created_at; .started_at), seconds(.started_at; .completed_at),
                      seconds(.started_at; $t.started_at), seconds($t.started_at; $t.completed_at)]
    end;
  def row: [.name, .conclusion, (.labels // [] | join(","))] + durations | map(. // "-") | @tsv;
  [.[].jobs[]] as $jobs
  | if ($run.id|tostring) != $id or ($run.run_attempt|tostring) != $attempt
       or $run.status != "completed" or ($jobs|length) == 0
       or any(.[]; .total_count != ($jobs|length))
       or ($jobs|unique_by(.id)|length) != ($jobs|length)
       or any($jobs[]; .run_id != $run.id or .run_attempt != $run.run_attempt or .head_sha != $run.head_sha or .status != "completed")
    then error("expected one complete, non-empty job list for the requested finished attempt") else . end
  | "\($repo) \($run.path) \($run.event) \($run.head_sha) run \($id) attempt \($attempt) \($run.conclusion)",
    ("start to last job (s): " + ((seconds($run.run_started_at; ($jobs | map(.completed_at) | max)) // "-") | tostring)),
    (["job","result","labels","wait_s","run_s","before_work_s","work_s"] | @tsv),
    ($jobs[] | row)
' <<< "$pages"
