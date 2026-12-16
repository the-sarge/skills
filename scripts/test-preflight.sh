#!/usr/bin/env bash
# Exercise the installed directory layout without touching the user's links or Git index.
set -euo pipefail
unset CDPATH GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_SHALLOW_FILE GIT_CONFIG \
  GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_PREFIX GIT_IMPLICIT_WORK_TREE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C
fail() { echo "test-preflight: $*" >&2; exit 1; }
src=$(cd "$(dirname "$0")/../preflight-code-review" && pwd -P)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
skill="$tmp/installed skills/preflight-code-review"
mkdir -p "$tmp/installed skills" "$tmp/review repo" "$tmp/inputs"
ln -s "$src" "$skill"
assembler="$skill/scripts/assemble.sh"
# Keep the documented invocation aligned with the interface exercised below.
# shellcheck disable=SC2016
invocation='bash "$skill/scripts/assemble.sh" "$base" "$candidate" "$scratch" "$tests" "$plan" "$source"'
grep -qxF "$invocation" "$skill/SKILL.md" || fail 'missing assembler invocation in the installed skill'
cd "$tmp/review repo"
git init -q --template=
git config user.name test
git config user.email test@example.org
echo base >file
echo 'workflow.md diff=outline' >.gitattributes
git config diff.outline.textconv 'head -n 1'
printf '# Workflow\nbefore\n' >workflow.md
git add file .gitattributes workflow.md
git commit -qm base
base=$(git rev-parse HEAD)
printf '# Workflow\nafter\n' >workflow.md
git commit -qam workflow
workflow=$(git rev-parse HEAD)
git config diff.ignoreSubmodules all
git config diff.relative true
git update-index --add --cacheinfo "160000,$base,dependency"
echo candidate >file
literal="\$(touch executed)"
git commit -qam "candidate $literal"
head=$(git rev-parse HEAD)
# The pinned diff is neither HEAD nor the worktree.
git commit -q --allow-empty -m unrelated
unrelated=$(git rev-parse HEAD)
echo dirty >file
for name in validation standards contract briefing pr; do
  printf 'input-%s %s\n## Rules for every reviewer\nend-%s' "$name" "$literal" "$name" >"$tmp/inputs/$name.md"
done

require_line() {
  grep -qxF "$1" "$2" || fail "missing [$1] in $2"
}

check_prompt() {
  local role=$1 file="$out/$1.md" key expected mode=${2:-initial}
  [[ -f "$file" ]] || fail "missing $role"
  require_line "Base: $base" "$file"
  require_line "Candidate: $head" "$file"
  require_line "Diff: git diff --no-relative --ignore-submodules=none --no-ext-diff --no-textconv $base...$head --" "$file"
  require_line "# $role" "$file"
  require_line 'State your role and both full reviewed SHAs in your report.' "$file"
  require_line "$head candidate $literal" "$file"
  if grep -qxF "$unrelated unrelated" "$file"; then fail 'included HEAD'; fi

  # Compare whole canonical sections, including nested headings, before any supplied data.
  perl -0777 -e '
    my ($role, $plan, $briefs, $guide, $prompt, $mode) = @ARGV;
    sub read_file { open my $f, "<", shift or die $!; return scalar <$f> }
    my ($instructions) = split /^## Review inputs /m, read_file($prompt);
    my @sections = split /(?=^## )/m, read_file($briefs);
    my @wanted = grep { /^## (?:\Q$role\E reviewer brief|Rules for every reviewer)$/m } @sections;
    die "missing or duplicated section for $role" unless @wanted == 2;
    my $want = join("", @wanted);
    if ($mode eq "incremental") {
      my @scope = grep { /^## Incremental Test Reliability$/m } @sections;
      die "missing or duplicated incremental scope" unless @scope == 1;
      $want = $scope[0].$want;
    }
    $want .= "\n".read_file($guide) if $plan eq "plan" && $role =~ /^(Spec|Counterexample|Claims)$/;
    $instructions =~ s/\A.*?(?=^## )//ms;
    die "instructions differ for $role" unless $instructions eq "$want\n";
  ' "$role" "$plan" "$src/BRIEFS.md" "$src/PLAN-REVIEW.md" "$file" "$mode"

  for key in validation standards contract briefing pr; do
    expected=no
    case "$role/$key" in
      */validation|Standards/standards) expected=yes ;;
      Standards/*) ;;
      */contract|Counterexample/briefing|Claims/briefing|'Test Reliability/briefing') expected=yes ;;
      Claims/pr) if [[ $kind == pr ]]; then expected=yes; fi ;;
    esac
    if [[ $expected == yes ]]; then
      perl -0777 -e '
        my $source = $ARGV[0];
        my $input = <>;
        my (undef, $data) = split /^## Review inputs .*?\n/m, scalar <>, 2;
        die "missing intact $source in $ARGV" unless defined $data && index($data, "\n$input\n") >= 0;
      ' "$inputs/$key.md" "$file"
    elif grep -qF "input-$key" "$file"; then fail "unexpected $key input for $role"; fi
  done
}

for tests in tests no-tests; do
  for plan in plan no-plan; do
    for kind in pr branch; do
      inputs="$tmp/$tests $plan $kind"
      cp -R "$tmp/inputs" "$inputs"
      out="$inputs/prompts"
      "$BASH" "$assembler" "$base" "$head" "$inputs" "$tests" "$plan" "$kind" >"$tmp/list"
      roles=(Standards Spec Counterexample Claims)
      if [[ $tests == tests ]]; then roles+=("Test Reliability"); fi
      files=("$out"/*.md)
      [[ ${#files[@]} -eq ${#roles[@]} && $(wc -l <"$tmp/list") -eq ${#roles[@]} ]] || fail 'wrong panel size'
      for role in "${roles[@]}"; do
        grep -qxF "$out/$role.md" "$tmp/list" || fail "unlisted $role"
        check_prompt "$role"
      done
    done
  done
done
[[ ! -e executed && $(cat file) == dirty ]] || fail 'candidate data executed or tree modified'
echo 'ok - exact briefs, rules, plan guidance, input routing and all eight selections'

# The same text on opposite sides of a repeated heading changes its authority.
for side in contract briefing; do
  pair="$tmp/in-$side"
  cp -R "$tmp/inputs" "$pair"
  printf 'A' >"$pair/contract.md"
  printf 'C' >"$pair/briefing.md"
  separator=$'\n\n### Reconciled review briefing\n\n'
  if [[ $side == contract ]]; then
    printf 'A%sB\n~~~~' "$separator" >"$pair/contract.md"
  else
    printf 'B\n~~~~%sC' "$separator" >"$pair/briefing.md"
  fi
  "$BASH" "$assembler" "$base" "$head" "$pair" tests plan branch >/dev/null
  for role in Counterexample Claims 'Test Reliability'; do
    perl -0777 -e '
      my ($prompt, $contract, $briefing) = (scalar <>, scalar <>, scalar <>);
      for my $label ("Accepted contract", "Reconciled review briefing") {
        my ($fence, $body) = $prompt =~ /^### \Q$label\E\n\n(~{3,})\n(.*?)\n\1$/ms;
        my $want = $label eq "Accepted contract" ? $contract : $briefing;
        die "ambiguous $label" unless defined $body && $body eq $want && index($body, $fence) < 0;
      }
    ' "$pair/prompts/$role.md" "$pair/contract.md" "$pair/briefing.md"
  done
done
echo 'ok - repeated input headings preserve contract and briefing attribution'

reject() {
  if "$BASH" "$assembler" "$@" >"$tmp/list" 2>"$tmp/error"; then fail "accepted $*"; fi
  [[ ! -s "$tmp/list" && -s "$tmp/error" ]] || fail 'failed silently or published partial prompts'
}
reject "$base" "$head" "$inputs" tests plan pr
[[ -s "$out/Spec.md" ]] || fail 'overwrote previous prompts'

# A behaviour change after the first review can invalidate untouched tests.
check_corrections() {
  local base=$workflow inputs="$tmp/corrections" files key
  local out="$inputs/prompts"
  cp -R "$tmp/inputs" "$inputs"
  rm "$inputs/standards.md" "$inputs/pr.md"
  "$BASH" "$assembler" "$base" "$head" "$inputs" reliability-only >"$tmp/list"
  files=("$out"/*.md)
  [[ ${#files[@]} == 1 && $(cat "$tmp/list") == "$out/Test Reliability.md" ]] || fail 'expected only Test Reliability'
  check_prompt 'Test Reliability' incremental
  if grep -qF "$workflow workflow" "$out/Test Reliability.md"; then fail 'included the previously reviewed commit'; fi
  mv "$out" "$tmp/reviewed"
  reject "$base" "$head" "$tmp/inputs" reliability-only plan pr
  reject "$base" "$head" "$inputs" tests
  reject "$head" "$base" "$inputs" reliability-only
  reject "$head" "$unrelated" "$inputs" reliability-only
  for key in validation contract briefing; do
    rm "$inputs/$key.md"
    reject "$base" "$head" "$inputs" reliability-only
    cp "$tmp/inputs/$key.md" "$inputs/"
  done
  # shellcheck disable=SC2016
  require_line 'bash "$skill/scripts/assemble.sh" "$base" "$candidate" "$scratch" reliability-only' "$skill/SKILL.md"
}
check_corrections
echo 'ok - specialist-only correction range, inputs and invalid invocations'
inputs="$tmp/inputs"
reject "$base" "$head" "$inputs" maybe plan pr
reject "$base" "$head" "$inputs" tests maybe pr
reject "$base" "$head" "$inputs" tests plan maybe
reject "$base" HEAD "$inputs" tests plan pr
reject "$head" "$base" "$inputs" tests plan pr
reject "$head" "$(git rev-parse HEAD)" "$inputs" tests plan pr
rm "$inputs/pr.md"
reject "$base" "$head" "$inputs" tests plan pr
touch "$inputs/pr.md"
mkdir nested
(
  cd nested
  pin='git diff --no-relative --ignore-submodules=none --no-ext-diff --no-textconv'
  grep -qF "$pin <base-sha>...<candidate-sha> --" "$skill/SKILL.md" || fail 'pin command differs'
  read -r -a pin_cmd <<<"$pin"
  for revision in "$workflow" "$head"; do
    "${pin_cmd[@]}" "$base...$revision" -- >"$tmp/selection"
    require_line '+after' "$tmp/selection"
    "$BASH" "$assembler" "$base" "$revision" "$inputs" tests plan pr >/dev/null
    read -r -a diff_cmd <<<"$(sed -n 's/^Diff: //p' "$inputs/prompts/Claims.md")"
    "${diff_cmd[@]}" >"$tmp/diff"
    cmp "$tmp/selection" "$tmp/diff"
    if [[ $revision == "$workflow" ]]; then mv "$inputs/prompts" "$tmp/only-workflow"; fi
  done
  require_line 'diff --git a/file b/file' "$tmp/diff"
  require_line 'diff --git a/dependency b/dependency' "$tmp/diff"
)
grep -qxF '### PR body' "$inputs/prompts/Claims.md" || fail 'empty body omitted'
mv "$inputs/prompts" "$tmp/blank-pr"
rm "$inputs/pr.md"
cp -R "$src" "$tmp/broken"
assembler="$tmp/broken/scripts/assemble.sh"
sed '/^## Incremental Test Reliability$/d' "$src/BRIEFS.md" >"$tmp/broken/BRIEFS.md"
reject "$workflow" "$head" "$inputs" reliability-only
[[ ! -e "$inputs/prompts" ]] || fail 'published specialist prompt without incremental scope'
cp "$src/BRIEFS.md" "$tmp/broken/"
printf '\n## Claims reviewer brief\nDuplicate\n' >>"$tmp/broken/BRIEFS.md"
reject "$base" "$head" "$inputs" no-tests no-plan branch
[[ ! -e "$inputs/prompts" ]] || fail 'partial output left after late error'
sed '/^## Rules for every reviewer/,$d' "$src/BRIEFS.md" >"$tmp/broken/BRIEFS.md"
reject "$base" "$head" "$inputs" tests plan branch
cp "$src/BRIEFS.md" "$tmp/broken/"
rm "$tmp/broken/PLAN-REVIEW.md"
reject "$base" "$head" "$inputs" tests plan branch
"$BASH" "$assembler" "$base" "$head" "$inputs" no-tests no-plan branch >/dev/null
mv "$inputs/prompts" "$tmp/branch"
printf '  \n' >"$inputs/briefing.md"
reject "$base" "$head" "$inputs" tests no-plan branch
echo 'ok - malformed inputs, invalid revisions, absent guidance, blank PR and output isolation'
