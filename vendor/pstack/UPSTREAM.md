# pstack (backnotprop/pstack)

These 10 skills are vendored from [backnotprop/pstack](https://github.com/backnotprop/pstack), a harness-neutral standalone mirror of Lauren Tan's [cursor/plugins/pstack](https://github.com/cursor/plugins/tree/main/pstack) (synced at upstream `0.15.51` / `aa9d1df`). `source.conf` pins the commit, each selected skill's upstream path, and the upstream license notice.

## Notices

- `NOTICES/pstack.LICENSE`: the upstream MIT notice, copyright Lauren Tan, copied from the pinned commit on every refresh. The `bro` skill originated in [backnotprop/bro](https://github.com/backnotprop/bro) and ships under the same upstream repository license.

A skill promoted out of this folder keeps every notice that covers material it retains in its own `LICENSE`.

## Changing and refreshing

Every file must match `upstream.sha256` or its row in `local-changes.tsv`; `scripts/check-vendor.sh` enforces it. Because `backnotprop/pstack` does not publish Git tags, `source.conf` pins an explicit commit SHA in `tag`. Refresh to a newer commit with `scripts/vendor-refresh.sh pstack --tag <commit-sha>`, and see the repository README's "Vendored skills" section for recording local changes.
