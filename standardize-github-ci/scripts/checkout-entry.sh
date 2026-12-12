# shellcheck shell=bash disable=SC2034
# SC2034: checkout_kind, checkout_problem and checkout_reason are this file's results,
#         read by the scripts that source it.
# The one entry-type rule for checkout inputs, sourced by select-ci-asset.sh and
# audit-ci.sh. Live `mq` reads workflows and policies only as regular Git blobs (mode
# 100644 or 100755), so the checkout is held to the same kind of entry: a regular,
# readable in-tree file, or a real, readable and searchable directory, with no symlink on
# any component below the repository root. Bash 3.2; lstat semantics: every component is
# tested with -L before -e, -f or -d.
#
#   checkout_entry <root> <relative-path>
#     Returns 0 and sets checkout_kind to:
#       absent  no entry: every existing parent is a real searchable directory, and the
#               first missing component makes everything below it absent
#       file    a regular readable file
#       dir     a real readable, searchable directory
#     Returns 1 for anything else and sets checkout_problem and checkout_reason (naming
#     the path):
#       symlink a symlink on any component, dangling or not
#       type    a non-directory where a directory belongs, or neither a regular file nor
#               a directory
#       access  an unreadable file, or an unreadable or unsearchable directory
#
#   checkout_require <root> <relative-path> <kind>...
#     checkout_entry, then returns 1 with checkout_problem='type' when the kind found is not
#     one of the kinds given (a directory where a file belongs, or the reverse).

checkout_entry() {
  local path=$1 rest=$2 comp
  checkout_kind='' checkout_problem='' checkout_reason=''
  while :; do
    comp=${rest%%/*}
    path="$path/$comp"
    if [ -L "$path" ]; then
      checkout_problem='symlink' checkout_reason="$path is a symlink"
      return 1
    fi
    if [ ! -e "$path" ]; then
      checkout_kind='absent'
      return 0
    fi
    if [ "$comp" = "$rest" ]; then
      if [ -d "$path" ]; then
        if [ -r "$path" ] && [ -x "$path" ]; then
          checkout_kind='dir'
          return 0
        fi
        checkout_problem='access' checkout_reason="$path is not a readable, searchable directory"
        return 1
      fi
      if [ -f "$path" ]; then
        if [ -r "$path" ]; then
          checkout_kind='file'
          return 0
        fi
        checkout_problem='access' checkout_reason="$path is not readable"
        return 1
      fi
      checkout_problem='type' checkout_reason="$path is neither a regular file nor a directory"
      return 1
    fi
    if [ ! -d "$path" ]; then
      checkout_problem='type' checkout_reason="$path is not a directory"
      return 1
    fi
    if [ ! -x "$path" ]; then
      checkout_problem='access' checkout_reason="$path is not a searchable directory"
      return 1
    fi
    rest=${rest#*/}
  done
}

checkout_require() {
  local root=$1 rel=$2 want
  shift 2
  checkout_entry "$root" "$rel" || return 1
  for want in "$@"; do
    [ "$checkout_kind" != "$want" ] || return 0
  done
  checkout_problem='type'
  case $checkout_kind in
    file) checkout_reason="$root/$rel is a regular file where a directory belongs" ;;
    dir) checkout_reason="$root/$rel is a directory where a regular file belongs" ;;
    *) checkout_reason="$root/$rel is $checkout_kind" ;;
  esac
  return 1
}
