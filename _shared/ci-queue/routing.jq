# One transform for the renderer and mq shape. Input is a canonical lane job.
# An absent independent set preserves the original shape.
def health($phase):
  {name: "Trunk health \($phase)", if:"${{ github.event_name == 'merge_group' }}",
   shell: "bash", env:{GH_TOKEN: "${{ github.token }}", CI_MAIN_RECOVERY: "${{ vars.CI_MAIN_RECOVERY }}",
      CI_GROUP_BASE: "${{ github.event.merge_group.base_sha }}"}, run:"bash scripts/main-ci-health.sh --guard"};
def route_job($p; $id):
  ($p.lanes | with_entries(select(.value | has("independent")))) as $routes
  | ($p | has("placeholder_label")) as $queue
  | "github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'" as $ph
  | (if $queue then "github.event.merge_group.base_sha || github.event.pull_request.base.sha" else "github.event.pull_request.base.sha" end) as $base
  | {"CI_BASE_SHA": "${{ \($base) }}", "CI_HEAD_SHA": "${{ github.sha }}"} as $range
  | .steps |= map(if .name == "Task" then .env = $range else . end)
  | if $id == "ci-required" and ($routes | length) > 0 then
      .outputs = ($routes | with_entries(.value = "${{ steps.\(.key).outputs.route }}"))
      | .steps = (.steps[:(if $queue then 2 else 1 end)] +
          [$routes | to_entries | sort_by(.key)[] |
            {name: "Route \(.key)", id: .key, shell:"bash",
             env: ($range + {CI_INDEPENDENT: .value.independent}),
             run:"bash scripts/ci-route.sh plan"} +
            (if $queue then {"if":"${{ !(\($ph)) }}"} else {} end)]
          + .steps[(if $queue then 2 else 1 end):])
    elif $routes | has($id) then
      "needs.ci-required.outputs.\($id)" as $out
      | "\($out) == format('light-{0}-{1}-{2}-{3}', github.run_id, github.run_attempt, github.sha, \($base))" as $light
      | .needs = "ci-required"
      | .["runs-on"] = ("${{ " + (if $queue then "(\($ph)) && '\($p.placeholder_label)' || " else "" end) +
          "(\($light)) && '\($p.lanes["ci-required"].runs_on)' || '\($routes[$id].runs_on)' }}")
      | .steps |= map(
          if .name == "Placeholder" or (.uses | if type == "object" then .["$pinned"]=="actions/checkout"
             elif type == "string" then startswith("actions/checkout@") else false end) then .
          elif .name == "Task" then
            .shell = "bash" | .run = "bash scripts/ci-route.sh execute \($id)"
            | .env = ($range + {CI_INDEPENDENT: $routes[$id].independent, CI_DECISION: "${{ \($out) }}"})
          else
            .if = ("${{ " + (if $queue then "!(\($ph)) && " else "" end) + "!(\($light)) }}")
          end)
    else . end
  | if $p.post_merge_health == true then
      .steps = (.steps[:2] + [health("before")] + .steps[2:] + [health("after")])
    else . end;
