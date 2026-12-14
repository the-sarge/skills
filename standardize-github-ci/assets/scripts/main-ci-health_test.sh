#!/usr/bin/env bash
# Verifies scripts/main-ci-health.sh preserves distinct 0/1/2 exit codes and
# valid JSON output across green, pending, failed-run red, incident-only red,
# unknown, blank/valid --exact, and jq-free build/mktemp error paths using a
# stubbed gh binary (no network access).
set -euo pipefail
# Keep the host runner's Actions identity out of the simulated repository.
export GITHUB_ACTIONS=true GITHUB_REPOSITORY=example/project

repo_root="$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/main-ci-health-test.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT

stub_bin="$tmp_dir/bin"
mkdir -p "$stub_bin"
cat > "$stub_bin/git" <<'SH'
#!/usr/bin/env bash
if [[ "$*" == 'remote get-url origin' ]]; then
  echo https://github.com/example/project.git
else
  exit 1
fi
SH
chmod +x "$stub_bin/git"
cat > "$stub_bin/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
# Drop leading "api" and "--include"
shift
if [[ "${1:-}" == "--include" ]]; then
  shift
fi
endpoint="$1"
mode="${TEST_GH_MODE:?}"

emit_ok() {
  printf 'HTTP/2 200\r\ncontent-type: application/json\r\n\r\n%s' "$1"
}

sha_a="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
sha_b="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

case "$endpoint" in
  repos/example/project)
    emit_ok '{"default_branch":"main"}' ;;
  repos/example/project/contents/.github/ci-pipeline.json*)
    emit_ok '{"branch":"main","async":{"main-race":{},"main-linux":{},"main-macos":{},"main-windows":{},"main-browser":{},"main-integration":{},"main-ui":{}}}' ;;
  repos/*/actions/runs/103/attempts/1/jobs*)
    emit_ok '{"total_count":0,"jobs":[]}' ;;
  repos/*/git/ref/heads/main)
    if [[ "$mode" == "unknown" ]]; then
      printf 'HTTP/2 500\r\ncontent-type: application/json\r\n\r\n{"message":"boom"}'
      exit 1
    fi
    if [[ "$mode" == "green" ]]; then
      emit_ok "{\"object\":{\"sha\":\"$sha_a\"}}"
    else
      emit_ok "{\"object\":{\"sha\":\"$sha_b\"}}"
    fi
    ;;
  repos/*/git/ref/heads/ci/green)
    emit_ok "{\"object\":{\"sha\":\"$sha_a\"}}"
    ;;
  repos/*/issues*)
    if [[ "$mode" == "red-incident" ]]; then
      emit_ok '[{"number":999,"user":{"login":"github-actions[bot]"},"body":"<!-- main-ci-incident bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb 102 1 -->","title":"Post-merge main-ci is red","html_url":"https://example.test/issues/999"}]'
    else
      emit_ok '[]'
    fi
    ;;
  repos/*/commits/*)
    emit_ok '{"commit":{"committer":{"date":"2026-12-14T08:00:00Z"}}}'
    ;;
  repos/*/compare/*)
    pair="${endpoint##*/compare/}"
    case "$pair" in
      "${sha_a}...${sha_b}")
        emit_ok "{\"status\":\"ahead\",\"ahead_by\":1,\"total_commits\":1,\"commits\":[{\"sha\":\"$sha_b\"}],\"files\":[{\"filename\":\"internal/example/x.go\"}]}"
        ;;
      "${sha_b}...${sha_a}")
        emit_ok '{"status":"behind","ahead_by":0,"total_commits":0,"commits":[],"files":[]}'
        ;;
      "${sha_a}...${sha_a}"|"${sha_b}...${sha_b}")
        emit_ok '{"status":"identical","ahead_by":0,"total_commits":0,"commits":[],"files":[]}'
        ;;
      *)
        emit_ok '{"status":"diverged","ahead_by":0,"total_commits":0,"commits":[],"files":[]}'
        ;;
    esac
    ;;
  repos/*/actions/workflows/main-ci.yml/runs*)
    case "$mode" in
      green)
        emit_ok "{\"total_count\":1,\"workflow_runs\":[{\"path\":\".github/workflows/main-ci.yml\",\"id\":101,\"run_attempt\":1,\"display_title\":\"main-ci / continuous / $sha_a\",\"head_sha\":\"$sha_a\",\"head_branch\":\"main\",\"event\":\"push\",\"status\":\"completed\",\"conclusion\":\"success\",\"created_at\":\"2026-12-14T08:05:00Z\",\"run_started_at\":\"2026-12-14T08:05:00Z\",\"html_url\":\"https://example.test/runs/101\"}]}"
        ;;
      pending)
        emit_ok "{\"total_count\":2,\"workflow_runs\":[{\"path\":\".github/workflows/main-ci.yml\",\"id\":103,\"run_attempt\":1,\"display_title\":\"main-ci / continuous / $sha_b\",\"head_sha\":\"$sha_b\",\"head_branch\":\"main\",\"event\":\"push\",\"status\":\"in_progress\",\"conclusion\":\"\",\"created_at\":\"2026-12-14T08:06:00Z\",\"run_started_at\":\"2026-12-14T08:06:00Z\",\"html_url\":\"https://example.test/runs/103\"},{\"path\":\".github/workflows/main-ci.yml\",\"id\":101,\"run_attempt\":1,\"display_title\":\"main-ci / continuous / $sha_a\",\"head_sha\":\"$sha_a\",\"head_branch\":\"main\",\"event\":\"push\",\"status\":\"completed\",\"conclusion\":\"success\",\"created_at\":\"2026-12-14T08:05:00Z\",\"run_started_at\":\"2026-12-14T08:05:00Z\",\"html_url\":\"https://example.test/runs/101\"}]}"
        ;;
      red-run)
        emit_ok "{\"total_count\":1,\"workflow_runs\":[{\"path\":\".github/workflows/main-ci.yml\",\"id\":102,\"run_attempt\":1,\"display_title\":\"main-ci / continuous / $sha_b\",\"head_sha\":\"$sha_b\",\"head_branch\":\"main\",\"event\":\"push\",\"status\":\"completed\",\"conclusion\":\"failure\",\"created_at\":\"2026-12-14T08:05:00Z\",\"run_started_at\":\"2026-12-14T08:05:00Z\",\"html_url\":\"https://example.test/runs/102\"}]}"
        ;;
      red-incident)
        emit_ok '{"total_count":0,"workflow_runs":[]}'
        ;;
      *)
        emit_ok '{"total_count":0,"workflow_runs":[]}'
        ;;
    esac
    ;;
  repos/*/actions/runs/101/attempts/1/jobs*)
    emit_ok '{"total_count":9,"jobs":[{"name":"classify","status":"completed","conclusion":"success","run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"main-race","status":"completed","conclusion":"success","steps":[{"name":"Checkout aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","conclusion":"success"},{"name":"Task","conclusion":"success"}],"run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"main-linux","status":"completed","conclusion":"success","steps":[{"name":"Checkout aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","conclusion":"success"},{"name":"Task","conclusion":"success"}],"run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"main-macos","status":"completed","conclusion":"success","steps":[{"name":"Checkout aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","conclusion":"success"},{"name":"Task","conclusion":"success"}],"run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"main-windows","status":"completed","conclusion":"success","steps":[{"name":"Checkout aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","conclusion":"success"},{"name":"Task","conclusion":"success"}],"run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"main-browser","status":"completed","conclusion":"success","steps":[{"name":"Checkout aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","conclusion":"success"},{"name":"Task","conclusion":"success"}],"run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"main-integration","status":"completed","conclusion":"success","steps":[{"name":"Checkout aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","conclusion":"success"},{"name":"Task","conclusion":"success"}],"run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"main-ui","status":"completed","conclusion":"success","steps":[{"name":"Checkout aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","conclusion":"success"},{"name":"Task","conclusion":"success"}],"run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"name":"report-status","status":"completed","conclusion":"success","run_id":101,"run_attempt":1,"head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]}'
    ;;
  repos/*/actions/runs/102/attempts/1/jobs*)
    emit_ok '{"total_count":9,"jobs":[{"name":"classify","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"main-race","status":"completed","conclusion":"failure","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"main-linux","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"main-macos","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"main-windows","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"main-browser","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"main-integration","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"main-ui","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"name":"report-status","status":"completed","conclusion":"success","run_id":102,"run_attempt":1,"head_sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}]}'
    ;;
  *)
    printf 'unexpected gh api endpoint: %s\n' "$endpoint" >&2
    exit 1
    ;;
esac
SH
chmod +x "$stub_bin/gh"

run_case() {
  local mode="$1"
  local want_rc="$2"
  local want_state="$3"
  shift 3
  local out rc=0
  out="$(PATH="$stub_bin:$PATH" TEST_GH_MODE="$mode" "$repo_root/scripts/main-ci-health.sh" --repo example/project "$@")" || rc=$?
  if [[ "$rc" -ne "$want_rc" ]]; then
    printf 'FAIL [%s]: exit=%d, want %d\noutput:\n%s\n' "$mode" "$rc" "$want_rc" "$out" >&2
    exit 1
  fi
  if [[ -n "$want_state" ]]; then
    local got_state
    got_state="$(printf '%s' "$out" | jq -r '.state')"
    if [[ "$got_state" != "$want_state" ]]; then
      printf 'FAIL [%s]: state=%q, want %q\noutput:\n%s\n' "$mode" "$got_state" "$want_state" "$out" >&2
      exit 1
    fi
  fi
  printf '%s' "$out"
}

run_case green 0 green >/dev/null
run_case pending 0 pending >/dev/null

# Separate red/1 assertions: failed run 102 without incident, and incident-only without failed run.
red_run_out="$(run_case red-run 1 red)"
if [[ "$(printf '%s' "$red_run_out" | jq -r '.authoritative_run_id')" != "102" ]]; then
  printf 'FAIL [red-run]: expected authoritative_run_id=102, got:\n%s\n' "$red_run_out" >&2
  exit 1
fi
red_inc_out="$(run_case red-incident 1 red)"
if [[ "$(printf '%s' "$red_inc_out" | jq -r '.incident.number')" != "999" ]]; then
  printf 'FAIL [red-incident]: expected incident.number=999, got:\n%s\n' "$red_inc_out" >&2
  exit 1
fi

GITHUB_REPOSITORY=example/other run_case green 2 unknown --guard >/dev/null
GITHUB_REPOSITORY=example/other run_case green 2 "" --exact aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa >/dev/null
GITHUB_ACTIONS=false GITHUB_REPOSITORY=example/other run_case green 0 green >/dev/null
run_case unknown 2 unknown >/dev/null
run_case green 0 "" --exact aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa >/dev/null
run_case red-run 1 "" --exact bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb >/dev/null

# Explicitly blank --exact targets must never fall through to green/pending trunk health.
for mode in green pending; do
  for blank in "" "   "; do
    out="$(run_case "$mode" 1 "" --exact "$blank")"
    if [[ "$(printf '%s' "$out" | jq -r '.qualified')" != "false" ]]; then
      printf 'FAIL [blank-exact mode=%s val=%q]: expected qualified=false, got:\n%s\n' "$mode" "$blank" "$out" >&2
      exit 1
    fi
  done
  # stray positional arguments before or after --exact must fail closed with JSON + exit 2.
  run_case "$mode" 2 unknown stray --exact bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb >/dev/null
  run_case "$mode" 2 unknown --exact aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa stray >/dev/null
done

# Forced build and mktemp failures MUST emit valid unknown/2 JSON even without jq on PATH.
no_jq_build_bin="$tmp_dir/no-jq-build-bin"
mkdir -p "$no_jq_build_bin"
ln -s "$(command -v dirname)" "$no_jq_build_bin/dirname"
ln -s "$(command -v mktemp)" "$no_jq_build_bin/mktemp"
ln -s "$(command -v rm)" "$no_jq_build_bin/rm"
cat > "$no_jq_build_bin/go" <<'SH'
#!/usr/bin/env bash
exit 1
SH
chmod +x "$no_jq_build_bin/go"

build_rc=0
build_out="$(PATH="$no_jq_build_bin" /bin/bash "$repo_root/scripts/main-ci-health.sh" --repo example/project 2>/dev/null)" || build_rc=$?
if [[ "$build_rc" -ne 2 ]]; then
  printf 'FAIL [build-error-no-jq]: exit=%d, want 2\noutput:\n%s\n' "$build_rc" "$build_out" >&2
  exit 1
fi
if [[ "$(printf '%s' "$build_out" | jq -er '.state == "unknown" and (.reason | length > 0)')" != "true" ]]; then
  printf 'FAIL [build-error-no-jq]: invalid unknown JSON:\n%s\n' "$build_out" >&2
  exit 1
fi

no_jq_mktemp_bin="$tmp_dir/no-jq-mktemp-bin"
mkdir -p "$no_jq_mktemp_bin"
ln -s "$(command -v dirname)" "$no_jq_mktemp_bin/dirname"
ln -s "$(command -v rm)" "$no_jq_mktemp_bin/rm"
cat > "$no_jq_mktemp_bin/mktemp" <<'SH'
#!/usr/bin/env bash
exit 1
SH
chmod +x "$no_jq_mktemp_bin/mktemp"

mktemp_rc=0
mktemp_out="$(PATH="$no_jq_mktemp_bin" /bin/bash "$repo_root/scripts/main-ci-health.sh" --repo example/project 2>/dev/null)" || mktemp_rc=$?
if [[ "$mktemp_rc" -ne 2 ]]; then
  printf 'FAIL [mktemp-error-no-jq]: exit=%d, want 2\noutput:\n%s\n' "$mktemp_rc" "$mktemp_out" >&2
  exit 1
fi
if [[ "$(printf '%s' "$mktemp_out" | jq -er '.state == "unknown" and (.reason | length > 0)')" != "true" ]]; then
  printf 'FAIL [mktemp-error-no-jq]: invalid unknown JSON:\n%s\n' "$mktemp_out" >&2
  exit 1
fi

printf 'ok: scripts/main-ci-health.sh preserves 0/1/2 exit codes and valid JSON across green, pending, red-run, red-incident, unknown, blank/valid --exact, and jq-free setup/build failures\n'
