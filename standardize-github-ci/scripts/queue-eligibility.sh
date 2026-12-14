#!/usr/bin/env bash
# Read-only recommendation. This cannot authorize adoption or change mq mode.
set -euo pipefail
[[ $# == 1 && $1 =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+$ ]] || { echo 'usage: queue-eligibility.sh OWNER/REPO' >&2; exit 2; }
data="$(gh api --hostname github.com "repos/$1")"
owner="$(jq -er '.owner.type' <<<"$data")"
org='{}'
if [[ "$owner" == Organization ]]; then
  org="$(gh api --hostname github.com "orgs/${1%/*}" || printf '{}')"
fi
jq -e --argjson org "$org" '
  (if .owner.type == "User" then "personal"
   elif .owner.type != "Organization" then "unknown"
   elif .visibility == "public" then "eligible"
   elif .visibility != "private" then "unknown"
   elif $org.plan.name == "enterprise" then "eligible"
   elif ($org.plan.name == "team" or $org.plan.name == "free") then "unsupported-plan"
   else "unknown" end) as $platform
  | {repository:.full_name, branch:.default_branch, platform:$platform,
     recommendation:(if $platform=="eligible" then "queue" elif $platform=="unknown" then "verify eligibility" else "direct" end),
     prerequisites: [
       if $platform=="eligible" then
         "owner authorization", "verify organization private-fork policy", "qualify rules, tools, all clients and scratch queue",
         (if .allow_forking != false then "trusted origin required" else empty end),
         (if .allow_merge_commit != false or .allow_rebase_merge != false or .allow_squash_merge != true or .allow_auto_merge != false
          then "squash only and auto-merge off required" else empty end)
       else empty end]}
' <<<"$data"
