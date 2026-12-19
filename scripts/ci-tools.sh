#!/usr/bin/env bash
# Pinned tools that `task check` needs and the hosted runner images lack:
# actionlint (standardize-github-ci/scripts/test-skill.sh lints its fixtures),
# ripgrep (test-skill.sh calls rg) and mikefarah yq v4 (standardize-github-ci's audit
# and test-skill.sh read YAML with it). The standard allows one run step per job, so scripts/ci-checks.sh installs them,
# not the workflow.
#
# Usage:
#   ci-tools.sh path ROOT     print the PATH prefix: one version-keyed directory per tool
#   ci-tools.sh install ROOT  make every tool available at its pinned version
#
# install keeps only the binary in ROOT/<tool>-<version>/, removing anything else there,
# and trusts that binary only as a regular file (not a symlink) whose SHA-256 matches the
# pinned value below. A stale binary there gives way to the pinned copy on PATH, or is
# replaced by a downloaded copy. With no trusted copy it uses the one on PATH when that reports the pinned version, else it
# downloads the pinned release for this platform, checks the archive's and the
# binary's SHA-256, and renames the binary into place, so concurrent runs sharing ROOT
# never remove each other's copy. So putting the prefix first on
# PATH can never select a stale, planted or unverified binary. ROOT should still be a
# directory only this user can write (scripts/ci-checks.sh uses RUNNER_TEMP, else
# ${XDG_CACHE_HOME:-$HOME/.cache}). Platforms: linux x86_64 and darwin arm64, the two
# hosted runners in .github/workflows/ci.yml.
set -euo pipefail

actionlint_version=1.7.12
ripgrep_version=16.0.0
yq_version=4.54.3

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

managed_dirs=("$(tool_dir actionlint "$actionlint_version")"
              "$(tool_dir ripgrep "$ripgrep_version")"
              "$(tool_dir yq "$yq_version")")
case "$mode" in
  path)
    printf '%s:%s:%s\n' "${managed_dirs[@]}"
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

# reports BINARY WANT: the first --version line is WANT exactly, or WANT followed by a
# space and build details ("ripgrep 16.0.0 (rev 669cb4c755)" from the release build).
# Used only for the copy on PATH, which is the user's own choice.
reports() {
  local line
  line="$("$1" --version 2>/dev/null)" || return 1
  line="${line%%$'\n'*}"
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

# Let Bash expand each PATH component before comparing file identities.
# Keep empty components and stop at the first external executable, even when
# its version is wrong. One lookup per component avoids parsing line lists.
external_tool() {
  local rest="$PATH:" part candidate resolved managed
  while test -n "$rest"; do
    part="${rest%%:*}"
    rest="${rest#*:}"
    # With just one directory, type -P can report a non-executable file.
    # Bash enumerates only executable matches with -aP.
    candidate="$(PATH="${part:-.}" type -aP "$bin")" || continue
    resolved="$candidate"
    if test -L "$candidate"; then
      resolved="$(perl -MCwd=abs_path -e 'print abs_path($ARGV[0]) // exit 1' -- "$candidate")" || return 1
    fi
    # Only the current stale entry disappears with this fallback. An
    # external hard link survives, and a sibling tool may replace its own
    # binary later. Neither can be skipped to reach a pin behind it.
    if test "$candidate" -ef "$dir/$bin"; then
      test "${resolved%/*}" -ef "$dir" && continue
      return 1
    fi
    for managed in "${managed_dirs[@]}"; do
      test "${resolved%/*}" -ef "$managed" && return 1
    done
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

# Hold fd 9 only during the operation. Perl takes the kernel lock on the
# shared descriptor (macOS has no flock command). Never unlink the lock file.
lock_cache() {
  perl -e 'flock(STDIN, 2) or die "ci-tools: cannot lock cache: $!\n"' <&9 || return 1
}

# Clean the entire prefix before choosing any PATH fallback. Otherwise a
# stray actionlint in the ripgrep directory could be selected, then deleted.
# Cooperating installers subsequently publish only verified files by rename.
prepare_dir() {
  local tool="$1" version="$2" bin="$3" dir
  dir="$(tool_dir "$tool" "$version")"
  clean_dir 9<>"$root/.$tool-$version.lock"
}

clean_dir() {
  lock_cache
  if test -L "$dir" || { test -e "$dir" && ! test -d "$dir"; }; then
    printf 'ci-tools: removing %s, which is not a plain directory\n' "$dir" >&2
    rm -rf "$dir" || return 1
  fi
  if test -d "$dir"; then
    local entry
    for entry in "$dir"/* "$dir"/.[!.]* "$dir"/..?*; do
      if { test -e "$entry" || test -L "$entry"; } && test "$entry" != "$dir/$bin"; then
        printf 'ci-tools: removing %s, which is not the pinned %s binary\n' "$entry" "$tool" >&2
        rm -rf "$entry" || return 1
      fi
    done
    if test -L "$dir/$bin" || { test -e "$dir/$bin" && ! test -f "$dir/$bin"; }; then
      printf 'ci-tools: removing %s, which is not a regular file\n' "$dir/$bin" >&2
      rm -rf "${dir:?}/$bin" || return 1
    fi
  fi
}

# Recheck after probing PATH or downloading: a peer may have won meanwhile.
# Reads the caller's dir, bin and binsum, and sets ready on a cache hit.
cache_transaction() { # inspect | fallback | publish [verified binary]
  local action="$1" actual
  lock_cache || return 1
  if test -f "$dir/$bin" && ! test -L "$dir/$bin"; then
    if test -n "$binsum" && test -x "$dir/$bin"; then
      actual="$(sha256 "$dir/$bin")" || return 1
      if test "$actual" = "$binsum"; then
        ready=1
        return 0
      fi
    fi
    if test "$action" = fallback; then
      rm -f "$dir/$bin" || return 1
    fi
  fi
  # Keep lookup and identity checks in the same inspection. A peer could
  # otherwise unlink the stale file between Bash finding it and our -ef test.
  if test "$action" = inspect; then
    onpath="$(external_tool || true)"
  elif test "$action" = publish; then
    # The verified stage is on the same filesystem, so replacement is atomic.
    mkdir -p "$dir" && mv -f "$2" "$dir/$bin"
  fi
}

# ensure TOOL VERSION BINARY WANT URL SUM MEMBER BINSUM
#   WANT is how the first line of BINARY --version starts at the pinned version;
#   SUM is the release archive's SHA-256, MEMBER the binary's path inside it, and
#   BINSUM the SHA-256 of that binary. URL, SUM, MEMBER and BINSUM are empty on an
#   unsupported platform.
ensure() {
  local tool="$1" version="$2" bin="$3" want="$4" url="$5" sum="$6" member="$7" binsum="$8"
  local dir stage lock onpath ready=0
  dir="$(tool_dir "$tool" "$version")"

  lock="$root/.$tool-$version.lock"
  cache_transaction inspect 9<>"$lock"
  test "$ready" = 0 || return 0
  # Never run a version probe or download while holding the lock.
  if test -n "$onpath" && reports "$onpath" "$want"; then
    cache_transaction fallback 9<>"$lock"
    return 0
  fi
  if test -z "$url"; then
    printf 'ci-tools: no pinned %s %s for %s/%s; put %s %s on PATH\n' "$tool" "$version" "$(uname -s)" "$(uname -m)" "$bin" "$version" >&2
    return 1
  fi

  stage="$(mktemp -d "$root/.stage.XXXXXX")"
  if ! fetch "$stage" "$url" "$sum" "$member" "$bin" "$binsum"; then
    rm -rf "$stage"
    return 1
  fi
  if ! cache_transaction publish "$stage/bin/$bin" 9<>"$lock"; then
    printf 'ci-tools: cannot publish %s in %s\n' "$bin" "$dir" >&2
    rm -rf "$stage"
    return 1
  fi
  rm -rf "$stage"
  test "$ready" = 0 || return 0
  printf 'ci-tools: installed %s in %s\n' "$want" "$dir"
}

# fetch STAGE URL SUM MEMBER BINARY BINSUM: download, verify and unpack into STAGE/bin.
# Returns non-zero on any failure; the caller removes STAGE.
fetch() {
  local stage="$1" url="$2" sum="$3" member="$4" bin="$5" binsum="$6" actual
  curl -fsSL --retry 3 -o "$stage/archive.tar.gz" "$url" || return 1
  actual="$(sha256 "$stage/archive.tar.gz")" || return 1
  if test "$actual" != "$sum"; then
    printf 'ci-tools: checksum mismatch for %s: expected %s, got %s\n' "$url" "$sum" "$actual" >&2
    return 1
  fi
  tar -xzf "$stage/archive.tar.gz" -C "$stage" "$member" || return 1
  mkdir "$stage/bin" || return 1
  mv "$stage/$member" "$stage/bin/$bin" || return 1
  actual="$(sha256 "$stage/bin/$bin")" || return 1
  if test "$actual" != "$binsum"; then
    printf 'ci-tools: checksum mismatch for %s in %s: expected %s, got %s\n' "$bin" "$url" "$binsum" "$actual" >&2
    return 1
  fi
  chmod 755 "$stage/bin/$bin"
}

al_url='' al_sum='' al_bin='' rg_url='' rg_sum='' rg_member='' rg_bin=''
yq_url='' yq_sum='' yq_member='' yq_bin=''
al_base="https://github.com/rhysd/actionlint/releases/download/v$actionlint_version"
rg_base="https://github.com/BurntSushi/ripgrep/releases/download/$ripgrep_version"
yq_base="https://github.com/mikefarah/yq/releases/download/v$yq_version"
case "$platform" in
  linux_x86_64)
    al_url="$al_base/actionlint_${actionlint_version}_linux_amd64.tar.gz"
    al_sum=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8
    al_bin=c872d6db8c6bf83a8eaa704fc93999f027d55dffbc63b8a6abdccb47df5f4cd4
    rg_member="ripgrep-$ripgrep_version-x86_64-unknown-linux-musl/rg"
    rg_url="$rg_base/ripgrep-$ripgrep_version-x86_64-unknown-linux-musl.tar.gz"
    rg_sum=54268ab4643c00a290a29b0086066d64b3f56236dd805ec64629a86f9bd29fd0
    rg_bin=a60f4ad2206cb0234c077d9789231fd8a0f9895ff2e2dbbb3d2c944dc14b2613
    yq_member=./yq_linux_amd64
    yq_url="$yq_base/yq_linux_amd64.tar.gz"
    yq_sum=09a25baa0e136b8633949e03117fc82cb9e50d10910f988ef17a1305539ebce4
    yq_bin=129534601871538efe0ba4c5e62a34fb1d5f469bcb975c4fddeb467d82974973
    ;;
  darwin_arm64)
    al_url="$al_base/actionlint_${actionlint_version}_darwin_arm64.tar.gz"
    al_sum=aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f
    al_bin=8db11704dc296f096216db4db65d86cd7f0ebfdf4c38453a1da276b137b88388
    rg_member="ripgrep-$ripgrep_version-aarch64-apple-darwin/rg"
    rg_url="$rg_base/ripgrep-$ripgrep_version-aarch64-apple-darwin.tar.gz"
    rg_sum=5a145656d5067144001bfce6648767fd3254599aa736f1ffdb7fb907760b8ca1
    rg_bin=de3a7aa933fb5f2ddfcbf6043b4276fe59d0df08bc91d9003e64050e834e4b24
    yq_member=./yq_darwin_arm64
    yq_url="$yq_base/yq_darwin_arm64.tar.gz"
    yq_sum=153069933ca07d6a3a2212641a4393f198aea0c7bfc7418a4a9d11445792cd6d
    yq_bin=a2aebb93b5bdcb61bb76f630e42a0ef6a3ee10842a6516cd7b9e4080786ec593
    ;;
esac

# Use the same version and executable names for both passes.
each_tool() {
  "$1" actionlint "$actionlint_version" actionlint "$actionlint_version" "$al_url" "$al_sum" actionlint "$al_bin"
  "$1" ripgrep "$ripgrep_version" rg "ripgrep $ripgrep_version" "$rg_url" "$rg_sum" "$rg_member" "$rg_bin"
  "$1" yq "$yq_version" yq "yq (https://github.com/mikefarah/yq/) version v$yq_version" "$yq_url" "$yq_sum" "$yq_member" "$yq_bin"
}

mkdir -p "$root"
each_tool prepare_dir
each_tool ensure
