#!/usr/bin/env bash
# Makes the pinned actionlint available for standardize-github-ci/scripts/test-skill.sh.
#
# Usage: ci-actionlint.sh DIR
#   When `actionlint` on PATH already reports the pinned version, does nothing.
#   Otherwise downloads the pinned release for this OS and architecture into DIR,
#   verifies its SHA-256 against the value recorded below, and leaves DIR/actionlint.
#   Callers put DIR first on PATH. Supported: linux/amd64 and darwin/arm64, the two
#   hosted runners in .github/workflows/ci.yml.
set -euo pipefail

version=1.7.12
dir="${1:?usage: ci-actionlint.sh DIR}"

installed_version() { # binary
  "$1" --version 2>/dev/null | head -1
}

if command -v actionlint >/dev/null 2>&1 && test "$(installed_version actionlint)" = "$version"; then
  exit 0
fi
if test -x "$dir/actionlint" && test "$(installed_version "$dir/actionlint")" = "$version"; then
  exit 0
fi

case "$(uname -s)/$(uname -m)" in
  Linux/x86_64) platform=linux_amd64; sum=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8 ;;
  Darwin/arm64) platform=darwin_arm64; sum=aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f ;;
  *)
    printf 'ci-actionlint: no pinned actionlint %s for %s/%s; install it on PATH\n' "$version" "$(uname -s)" "$(uname -m)" >&2
    exit 1
    ;;
esac

archive="actionlint_${version}_${platform}.tar.gz"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsSL --retry 3 -o "$work/$archive" "https://github.com/rhysd/actionlint/releases/download/v$version/$archive"
if command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "$work/$archive" | cut -d' ' -f1)"
else
  actual="$(shasum -a 256 "$work/$archive" | cut -d' ' -f1)"
fi
if test "$actual" != "$sum"; then
  printf 'ci-actionlint: checksum mismatch for %s: expected %s, got %s\n' "$archive" "$sum" "$actual" >&2
  exit 1
fi

tar -xzf "$work/$archive" -C "$work" actionlint
mkdir -p "$dir"
mv "$work/actionlint" "$dir/actionlint"
printf 'ci-actionlint: installed actionlint %s in %s\n' "$(installed_version "$dir/actionlint")" "$dir"
