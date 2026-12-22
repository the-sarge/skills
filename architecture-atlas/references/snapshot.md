# nettotalizer · Why did I get a warning but no total?

You wrap a command on FreeBSD. The command prints `ok` and exits with status 19. The interface received more bytes, but its sent counter went backwards. Can the wrapper still give a total?

Snapshot of `the-sarge/nettotalizer` at [v0.2.0](https://github.com/the-sarge/nettotalizer/releases/tag/v0.2.0), commit `5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec`. Arrows show the order of decisions.

```text
FreeBSD → read em0 → run command
                         ↓
                   read em0 again
                         ↓
              sent counter decreased
                         ↓
          warn with received bytes only
                         ↓
                  return status 19
```

The wrapper needs two valid differences for a total. It can report the surviving count as a diagnostic while preserving the command's output and exit status.

## Where to check

| Owner | Decision |
| --- | --- |
| [`main`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L1104-L1107) | Routes FreeBSD to `run_bsd`. |
| [`run_bsd`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L1069-L1091) | Saves the command status. A failed closing read or an incomplete delta skips the summary. |
| [`finish_interface`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L541-L555) | Accepts each direction independently only if its counter stayed level or increased. Both must pass to return success. |
| [Smoke test](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/tests/smoke.sh#L852-L877) | Checks that a counter reset preserves the received count in a warning without printing a total. |

## What the caller sees

With simulated FreeBSD tools, received bytes rose from 0 to 131,072 and sent bytes fell from 2,000 to 100. The wrapper warned of an incomplete estimate on stderr and reported 131,072 received bytes. With sent bytes rising to 6,096 instead, the wrapper printed a `132.0KB` total. Both runs preserved `ok` and status 19. The trial exercised the tagged Bash script on macOS with fake interface readings.
