#!/usr/bin/env bash
# Read-only recommendation. This cannot authorize adoption or change mq mode.
set -euo pipefail
[[ $# == 1 && $1 =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+$ ]] || { echo 'usage: queue-eligibility.sh OWNER/REPO' >&2; exit 2; }
data="$(gh api --hostname github.com "repos/$1")"
owner="$(jq -er '.owner.type' <<<"$data")"
org='{}'
if [[ "$owner" == Organization && $(jq -r '.visibility' <<<"$data") == private ]]; then
  org="$(gh api --hostname github.com "orgs/${1%/*}")" || org='{}'
  org="$(jq -ces 'select(length == 1) | .[0] | objects' <<<"$org")" || org='{}'
fi
jq -e --argjson org "$org" '
  (if .owner.type == "User" then "personal"
   elif .owner.type != "Organization" then "unknown"
   elif .visibility == "public" then "eligible"
   elif .visibility != "private" then "unknown"
   elif ($org.plan | type) != "object" then "unknown"
   elif $org.plan.name == "enterprise" then "eligible"
   elif ($org.plan.name == "team" or $org.plan.name == "free") then "unsupported-plan"
   else "unknown" end) as $platform
  | {repository:.full_name, branch:.default_branch, platform:$platform,
     recommendation:(if $platform=="unknown" then "verify eligibility"
                     elif $platform!="eligible" then "direct"
                     elif .visibility=="public" or .allow_forking==true then "retain current mode"
                     elif .allow_forking!=false then "verify fork policy"
                     else "queue" end),
     prerequisites: [
       if $platform=="eligible" then
         "owner authorization", "verify organization private-fork policy", "qualify rules, tools, all clients and scratch queue",
         (if .visibility=="public" or .allow_forking==true then "managed queue blocked by fork policy" elif .allow_forking != false then "trusted origin unresolved" else empty end),
         (if .allow_merge_commit != false or .allow_rebase_merge != false or .allow_squash_merge != true or .allow_auto_merge != false
          then "squash only and auto-merge off required" else empty end)
       else empty end]}
' <<<"$data"
