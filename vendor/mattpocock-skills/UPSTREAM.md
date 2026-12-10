# mattpocock/skills

These 27 skills are vendored from [mattpocock/skills](https://github.com/mattpocock/skills). `source.conf` pins the tag, the commit and each skill's upstream path. Until 2026-12-09 they were installed into dotfiles with `npx skills`; the import was checked byte-identical to those installed copies.

## Notices

- `NOTICES/mattpocock-skills.LICENSE`: the upstream MIT notice, copyright Matt Pocock, copied from the pinned commit on every refresh.
- `NOTICES/humanlayer-skills.LICENSE`: HumanLayer's MIT notice from [humanlayer/skills at `bba9d13`](https://github.com/humanlayer/skills/blob/bba9d13ab34f0a87f1cc33df4dd196372393ddfc/LICENSE). The `pr` skill credits and adapts HumanLayer's [`show-me` skill](https://github.com/humanlayer/skills/blob/bba9d13ab34f0a87f1cc33df4dd196372393ddfc/plugins/show-me/skills/show-me/SKILL.md), so its notice ships here too.

A skill promoted out of this folder keeps every notice that covers material it retains in its own `LICENSE`.

## Changing and refreshing

Every file must match `upstream.sha256` or its row in `local-changes.tsv`; `scripts/check-vendor.sh` enforces it. See the repository README's "Vendored skills" section for recording a local change and refreshing to a new tag.
