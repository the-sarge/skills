# nettotalizer · Can traffic after exit inflate my total?

On macOS, `nettotalizer <command>` samples the process tree with `nettop`. If the samples show unusually few received bytes, the wrapper can use the change in the default interface's counters instead. When does it take the final reading?

Follow normal completion with valid counters. Read down each column. Traffic between the two readings in bold can affect the estimate.

| v0.1.0 | v0.2.0 |
| --- | --- |
| **Read counters** → start sampler | Start sampler → wait for readiness or timeout → **read counters** |
| Release command → observe exit | Release command → observe exit |
| Wait for sampler → combine samples → **read counters** | **Read counters** → stop sampler → combine samples |
| Choose counts → print summary | Choose counts → print summary |

In v0.2.0 the macOS adapter takes the last reading before stopping the sampler, so traffic during cleanup or sample processing can no longer trigger fallback.

## Follow the decision in the released scripts

- [v0.1.0](https://github.com/the-sarge/nettotalizer/releases/tag/v0.1.0) · `6eaa44c2b2988e4056f48d3204fea01819a90a12`
- [v0.2.0](https://github.com/the-sarge/nettotalizer/releases/tag/v0.2.0) · `5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec`

| Responsibility | v0.1.0 | v0.2.0 |
| --- | --- | --- |
| Wrap the command | [Darwin dispatch](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L568-L570) enters `run_macos`. It [reads the baseline](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L251-L296) before sampler startup. | [Darwin dispatch](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L1097-L1107) reaches [the macOS callbacks](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L821-L830). The [baseline](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L633-L638) follows readiness or timeout. |
| Close the window | `run_macos` [waits for both jobs and combines samples](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L298-L324) before [reading counters again](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L378-L386). | [`run_gated_lifecycle`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L377-L411) saves the exit code and requests a normal stop. [`macos_measurement_stop`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L662-L674) calls [`finish_interface`](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L541-L555) before stopping the sampler. |
| Choose the summary | [The inline receive threshold](https://github.com/the-sarge/nettotalizer/blob/6eaa44c2b2988e4056f48d3204fea01819a90a12/nettotalizer#L388-L404) can replace both counts, warn and return the command's status. | [The same threshold](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L768-L781) works on the [already captured delta](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/nettotalizer#L836-L867). |

## What the caller sees

In controlled runs of both tagged scripts, a fake `nettop` reported 123 bytes received and 45 sent. Fake interface counters rose by 131,072 bytes received and 4,096 sent. Moving that increase across the command's exit changed the summary on stderr.

| When the counters rose | v0.1.0 | v0.2.0 |
| --- | --- | --- |
| While combining samples | `132.0KB` with warning | `168B` |
| During the command | `132.0KB` with warning | `132.0KB` with warning |
| No increase | `168B` | `168B` |

All six runs returned the wrapped command's status of 19. The [release test](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/tests/smoke.sh#L797-L833) injects traffic when the sampler stops. The [ordering guarantee](https://github.com/the-sarge/nettotalizer/blob/5ce5ff4e98d7d62568cec16f9ff9fc0c65743dec/docs/adr/2026-12-12-interface-window-plan.md#L49-L55) allows a delay between actual exit and the final reading. Unrelated traffic inside the window can still count.
