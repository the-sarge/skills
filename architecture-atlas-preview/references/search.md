# Which search result wins when I type the same query twice?

This fictional example compares predictions. Both proposals use the same search service and change only the display rule in the editor.

## Sources

All three searches succeed. Apply the following rules to each successful reply.

- **B · Baseline pseudocode.** Every successful reply calls `show(results)`.
- **T · Proposed text check.** The editor shows every successful reply whose query matches the current text. Otherwise it keeps the current list.
- **R · Proposed request check.** The editor shows every successful reply from the most recently started search. Otherwise it keeps the current list.

## Will an earlier result replace the one I just saw?

Read down each column. Searches start in the order shown. The last reply comes from the first search. The two searches for `red` return different results.

| Event | B · Baseline | T · Proposed | R · Proposed |
| --- | --- | --- | --- |
| Start `red`, then `blue`, then `red` again | Waiting | Waiting | Waiting |
| Latest `red` returns a new list | Show new list | Show new list | Show new list |
| `blue` returns | Show blue list | Keep new list | Keep new list |
| First `red` returns an old list | Show old list | **Show old list** | **Keep new list** |

The `blue` reply makes both proposals look alike. The late `red` reply distinguishes them because matching text can belong to different requests.

Whether the product promises matching text or the latest request remains open. The example says nothing about cancellation, failures or how often replies arrive out of order.
