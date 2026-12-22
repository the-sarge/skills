# nettotalizer · Can traffic after exit inflate my total?

On macOS, `nettotalizer <command>` samples the measured command’s process tree with `nettop`. If the samples show unusually few received bytes, nettotalizer can use an interface delta estimate instead. When does it take the final reading of the default interface’s counters?

Follow normal completion with usable process samples and valid interface counters. Read down each column. The two readings in bold mark the measurement window for the estimate. Any traffic on that interface during the window can affect it.

| v0.1.0 | v0.2.0 |
| --- | --- |
| **Read counters** → start sampler | Start sampler → wait for readiness or timeout → **read counters** |
| Release command → observe exit | Release command → observe exit |
| Wait for sampler → combine samples → **read counters** | **Read counters** → request sampler stop → combine samples |
| Choose counts → print summary | Choose counts → print summary |

Traffic can still count between command exit and the last reading, but v0.2.0 takes that reading before sampler cleanup and sample processing.

## Follow the decision in the released scripts

- [v0.1.0](https://github.com/the-sarge/nettotalizer/releases/tag/v0.1.0) · `6eaa44c2b2988e4056f48d3204fea01819a90a12`
- [v0.2.0](https://github.com/the-sarge/nettotalizer/releases/tag/v0.2.0) · `5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec`

| Responsibility | v0.1.0 | v0.2.0 |
| --- | --- | --- |
| Open the window | [Darwin dispatch](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L568-L570) enters `run_macos`. It [reads the baseline](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L251-L296) before sampler startup. | [Darwin dispatch](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L1097-L1107) reaches [the macOS callbacks](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L821-L830). The [baseline](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L633-L638) follows readiness or timeout. |
| Close the window | `run_macos` [waits for both jobs and combines samples](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L298-L361) before [reading counters again](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L378-L386). | [`run_gated_lifecycle`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L377-L411) saves the exit code and requests a normal stop. [`macos_measurement_stop`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L662-L674) calls [`finish_interface`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L541-L555) before requesting sampler termination. |
| Choose the summary | [The inline receive threshold](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L388-L404) can replace both counts, warn and return the command's status. | [The same threshold](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L768-L781) works on the [already captured delta](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L836-L867). |

## What the caller sees

In controlled runs of both tagged scripts, a fake `nettop` reported 123 bytes received and 45 sent. Fake interface counters rose by 131,072 bytes received and 4,096 sent. Moving that increase from command execution to sample processing changed the summary on stderr only in v0.2.0.

| When the counters rose | v0.1.0 | v0.2.0 |
| --- | --- | --- |
| While combining samples | `132.0KB` with warning | `168B` |
| During the command | `132.0KB` with warning | `132.0KB` with warning |
| No increase | `168B` | `168B` |

All six runs returned the measured command's status of 19. The [release test](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/tests/smoke.sh#L797-L833) injects traffic when the wrapper requests sampler termination. The [ordering guarantee](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/docs/adr/2026-12-12-interface-window-plan.md#L49-L55) fixes the sequence of operations without promising an exact exit timestamp.
