#!/usr/bin/env bash
# Pinned tools that `task check` needs and the hosted runner images lack:
# actionlint (standardize-github-ci/scripts/test-skill.sh lints its fixtures) and
# ripgrep (test-skill.sh calls rg). The standard allows one run step per job, so
# the Taskfile installs them, not the workflow.
#
# Usage:
#   ci-tools.sh path ROOT     print the PATH prefix: one version-keyed directory per tool
#   ci-tools.sh install ROOT  make every tool available at its pinned version
#
# install uses the copy on PATH when it reports the pinned version. Otherwise it
# downloads the pinned release for this platform, checks it against the SHA-256
# recorded below, and moves it into ROOT/<tool>-<version>/. A version-keyed
# directory only ever receives a verified copy of that version, and install removes
# one that fails its version check, so putting the prefix first on PATH can never
# select a stale or unverified binary. Platforms: linux x86_64 and darwin arm64,
# the two hosted runners in .github/workflows/ci.yml.
set -euo pipefail

actionlint_version=1.7.12
ripgrep_version=16.0.0

usage() {
  printf 'usage: ci-tools.sh path|install ROOT\n' >&2
  exit 2
}

mode="${1:-}"
root="${2:-}"
test -n "$root" || usage

tool_dir() { # tool version
  printf '%s/%s-%s' "$root" "$1" "$2"
}

case "$mode" in
  path)
    printf '%s:%s\n' "$(tool_dir actionlint "$actionlint_version")" "$(tool_dir ripgrep "$ripgrep_version")"
    exit 0
    ;;
  install) ;;
  *) usage ;;
esac

case "$(uname -s)/$(uname -m)" in
  Linux/x86_64) platform=linux_x86_64 ;;
  Darwin/arm64) platform=darwin_arm64 ;;
  *) platform=unsupported ;;
esac

first_line() { # binary
  "$1" --version 2>/dev/null | head -1
}

# reports BINARY WANT: the first --version line is WANT exactly, or WANT followed by a
# space and build details ("ripgrep 16.0.0 (rev 669cb4c755)" from the release build).
reports() {
  local line
  line="$(first_line "$1")"
  case "$line" in
    "$2" | "$2 "*) return 0 ;;
    *) return 1 ;;
  esac
}

sha256() { # file
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# ensure TOOL VERSION BINARY WANT URL SUM MEMBER
#   WANT is how the first line of BINARY --version starts at the pinned version;
#   MEMBER is the binary's path inside the release tarball.
ensure() {
  local tool="$1" version="$2" bin="$3" want="$4" url="$5" sum="$6" member="$7"
  local dir stage actual
  dir="$(tool_dir "$tool" "$version")"

  if test -e "$dir/$bin" && ! reports "$dir/$bin" "$want"; then
    printf 'ci-tools: removing %s, which does not report %s\n' "$dir" "$want" >&2
    rm -rf "$dir"
  fi
  if test -x "$dir/$bin"; then
    return 0
  fi
  if command -v "$bin" >/dev/null 2>&1 && reports "$bin" "$want"; then
    return 0
  fi
  if test -z "$url"; then
    printf 'ci-tools: no pinned %s %s for %s/%s; put %s %s on PATH\n' "$tool" "$version" "$(uname -s)" "$(uname -m)" "$bin" "$version" >&2
    return 1
  fi

  mkdir -p "$root"
  stage="$(mktemp -d "$root/.stage.XXXXXX")"
  curl -fsSL --retry 3 -o "$stage/archive.tar.gz" "$url"
  actual="$(sha256 "$stage/archive.tar.gz")"
  if test "$actual" != "$sum"; then
    printf 'ci-tools: checksum mismatch for %s: expected %s, got %s\n' "$url" "$sum" "$actual" >&2
    rm -rf "$stage"
    return 1
  fi
  tar -xzf "$stage/archive.tar.gz" -C "$stage" "$member"
  mkdir "$stage/bin"
  mv "$stage/$member" "$stage/bin/$bin"
  if ! reports "$stage/bin/$bin" "$want"; then
    printf 'ci-tools: %s from %s does not report %s\n' "$bin" "$url" "$want" >&2
    rm -rf "$stage"
    return 1
  fi
  rm -rf "$dir"
  mv "$stage/bin" "$dir"
  rm -rf "$stage"
  printf 'ci-tools: installed %s in %s\n' "$want" "$dir"
}

al_url='' al_sum='' rg_url='' rg_sum='' rg_member=''
al_base="https://github.com/rhysd/actionlint/releases/download/v$actionlint_version"
rg_base="https://github.com/BurntSushi/ripgrep/releases/download/$ripgrep_version"
case "$platform" in
  linux_x86_64)
    al_url="$al_base/actionlint_${actionlint_version}_linux_amd64.tar.gz"
    al_sum=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8
    rg_member="ripgrep-$ripgrep_version-x86_64-unknown-linux-musl/rg"
    rg_url="$rg_base/ripgrep-$ripgrep_version-x86_64-unknown-linux-musl.tar.gz"
    rg_sum=54268ab4643c00a290a29b0086066d64b3f56236dd805ec64629a86f9bd29fd0
    ;;
  darwin_arm64)
    al_url="$al_base/actionlint_${actionlint_version}_darwin_arm64.tar.gz"
    al_sum=aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f
    rg_member="ripgrep-$ripgrep_version-aarch64-apple-darwin/rg"
    rg_url="$rg_base/ripgrep-$ripgrep_version-aarch64-apple-darwin.tar.gz"
    rg_sum=5a145656d5067144001bfce6648767fd3254599aa736f1ffdb7fb907760b8ca1
    ;;
esac

ensure actionlint "$actionlint_version" actionlint "$actionlint_version" "$al_url" "$al_sum" actionlint
ensure ripgrep "$ripgrep_version" rg "ripgrep $ripgrep_version" "$rg_url" "$rg_sum" "$rg_member"
