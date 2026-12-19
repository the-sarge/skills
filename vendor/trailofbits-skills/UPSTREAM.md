# trailofbits-skills (trailofbits/skills)

This vendored specialist skill (`property-based-testing`) comes from [trailofbits/skills](https://github.com/trailofbits/skills). `source.conf` pins the upstream commit, exported skill path, and license notice.

## Notices and license quarantine

- `NOTICES/trailofbits.LICENSE`: Creative Commons Attribution-ShareAlike 4.0 International (CC-BY-SA 4.0), copied from the pinned upstream commit on every refresh.

Keep this vendored directory strictly unmodified (`local-changes.tsv` empty) so ShareAlike obligations stay quarantined to this untouched copy. Repository-owned testing guidance lives separately as original prose under `_shared/` and top-level skills.

## Refreshing

Every payload file under `property-based-testing/` must match `upstream.sha256` or a row in `local-changes.tsv`, declared notices must be non-empty regular files, and no symlinks may appear in the vendored tree; `scripts/check-vendor.sh` enforces those checks, while keeping `local-changes.tsv` empty is a repository policy enforced by review. Because `trailofbits/skills` does not publish Git tags for individual skill updates, `source.conf` pins an explicit commit SHA in `tag`. Refresh to a newer commit with `scripts/vendor-refresh.sh trailofbits-skills --tag <commit-sha>`.
