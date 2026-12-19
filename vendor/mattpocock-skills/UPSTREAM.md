# mattpocock/skills

These 26 skills are vendored from [mattpocock/skills](https://github.com/mattpocock/skills). `source.conf` pins the tag, the commit and each skill's upstream path. Until 2026-12-09 they were installed into dotfiles with `npx skills`; the import was checked byte-identical to those installed copies. `pr` was promoted out of this folder to the repository root with its MIT notices carried into `pr/LICENSE`.

## Notices

- `NOTICES/mattpocock-skills.LICENSE`: the upstream MIT notice, copyright Matt Pocock, copied from the pinned commit on every refresh.

A skill promoted out of this folder keeps every notice that covers material it retains in its own `LICENSE`.

## Changing and refreshing

Every file must match `upstream.sha256` or its row in `local-changes.tsv`; `scripts/check-vendor.sh` enforces it. See the repository README's "Vendored skills" section for recording a local change and refreshing to a new tag.
