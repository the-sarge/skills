#!/usr/bin/env bash
# Sourced by a test-mq.sh snippet with mq already loaded in a fresh sandbox.
reader() {
  local id=$1 fault=$2 body
  export MQ_TEST_READER=$id
  # shellcheck disable=SC2329 # gh_call invokes these reader-local overrides.
  case "$id:$fault" in
    3:startup) gh() { echo 'injected startup failure' >&2; return 98; } ;;
    4:response)
      gh() {
        # gh_call guards gh with ||, so errexit alone cannot protect this injection.
        command gh "$@" | sed '1d' || return
        echo 'injected lost response' >&2
        return 98
      }
      ;;
  esac
  gh_call body api repos/o/r/pulls/1
  if [ "$MQ_ERR" = ok ] && [ "$MQ_HTTP" = 200 ] && [ "$body" = '{"number":1,"title":"a"}' ]; then
    if [ "$id:$fault" = 2:missing ]; then return 0; fi
    echo ok
  else
    echo failed
    printf 'typed=%s http=%s diagnostic=%s body=%s\n' "$MQ_ERR" "$MQ_HTTP" "$MQ_GH_STDERR" "$body" >&2
    return 1
  fi
}

# Limit bursts of process creation on CI while sharing one *20 expectation.
# Reap every child by PID. Completion order never determines the verdict.
stages="$MQ_TEST_STATE/readers"
mkdir "$stages"
# Hold the real lock until two distinct fakes have tried to acquire it.
# Bound synchronization even when readers fail before acquisition.
lock="$MQ_TEST_STATE/lock"
mkdir "$lock"
trap 'rmdir "$lock" 2>/dev/null || true' EXIT
overlap=0
successes=0
for first in 1 5 9 13 17; do
  for ((i=first; i<first+4; i++)); do
    reader "$i" "$1" >"result.$i" 2>"err.$i" &
    pids[i]=$!
  done
  if [ "$first" = 1 ]; then
    for ((poll=0; poll<200; poll++)); do
      contenders=0
      for marker in "$stages"/*; do
        if [ -s "$marker" ] && [ "$(<"$marker")" = contended ]; then
          contenders=$((contenders + 1))
        fi
      done
      if [ "$contenders" -ge 2 ]; then
        overlap=1
        break
      fi
      # Keep synchronization failures on the join path. Otherwise scenario_end
      # can count unused answers while these readers are still consuming them.
      sleep 0.05 || { printf 'polling sleep exited %d\n' "$?" >&2; break; }
    done
    if [ -s "$MQ_TEST_CALLS" ] || [ -e "$MQ_TEST_STATE/remaining" ]; then
      echo 'fixture consumed while the lock was held' >&2
      overlap=0
    fi
    if rmdir "$lock"; then
      trap - EXIT
    else
      overlap=0
    fi
    if [ "$overlap" = 0 ]; then echo 'overlap unconfirmed: synchronization failed' >&2; fi
  fi
  for ((i=first; i<first+4; i++)); do
    rc=0
    wait "${pids[i]}" || rc=$?
    result='missing result'
    if [ -s "result.$i" ]; then result=$(<"result.$i"); fi
    if [ "$rc" -eq 0 ] && [ "$result" = ok ]; then
      successes=$((successes + 1))
    else
      stage=startup
      if [ -s "$stages/$i" ]; then stage=$(<"$stages/$i"); fi
      printf 'reader %d exit=%d stage=%s %s %s\n' "$i" "$rc" "$stage" "$result" "$(cat "err.$i")" >&2
    fi
  done
  if [ "$1" = normal ] && [ "$first" = 1 ]; then
    if [ "$successes" != 4 ] || [ "$(cat "$MQ_TEST_STATE/remaining")" != 16 ] ||
       [ "$(grep -cx 'gh api repos/o/r/pulls/1' "$MQ_TEST_CALLS")" != 4 ]; then
      echo 'expected four successful calls and 16 answers remaining' >&2
      overlap=0
    fi
  fi
  if [ "$overlap" = 0 ]; then break; fi
done
echo "$successes"
[ "$successes" = 20 ] && [ "$overlap" = 1 ]
