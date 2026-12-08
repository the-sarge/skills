# Portfolio publication policy

Adopted 2026-08-05 (owner decision). Applies to all portfolio repos across the-sarge, GridSwarm, GridCastIO, SwarmCast, and GrainBin. Cross-org private reusable workflows are not possible on GitHub, so the sharing vehicle is this policy plus per-repo copies of the reference implementations, pinned and adapted.

Grounded in a 2026-08-05 survey of the portfolio's live release paths: cpace (hardened, mature), wiremux (dispatch-gated publisher, post-simplification), ras (baseline publisher, designed but never run), codemux/wellspring (manual tag + notes), tapmux/swarmcast/archive-simulator (validation-only `release-check`, no publisher). madmap's TEST-INFRASTRUCTURE §9 (goreleaser prescription) predates all of these, matches none of them, and is superseded by this policy; madmap is stale and must be independently vetted before anything else is built on it.

## Invariants (every tier, every release)

1. **Tags are immutable.** Never moved, never reused, never replaced in place. The publisher fails if a Release already exists for the tag. A wrong published release gets a new patch version, not a rewrite.
2. **Annotated tag, on the default branch.** The publisher verifies the tagged commit is an ancestor of the default branch before doing anything else.
3. **Version numbers are deliberate.** Recorded in CHANGELOG or a release issue before tagging — never inferred from prior tags, especially across architecture rewrites.
4. **Validation at the exact tagged commit.** The repo's merge-gate equivalent (`task check` / `task release-check`) runs green at that commit before publication.
5. **Checksums cover every asset.** A `SHA256SUMS` asset listing every other asset. No assets (library tier) → no checksums needed.
6. **Binaries prove their source.** version/commit/date injected via ldflags; `<binary> --version` (or equivalent) must identify the release commit.
7. **Notes state the boundaries.** User-visible changes, compatibility expectations, and the platform tier of every artifact: **tested** (a CI lane exercised it) vs **build-only** (cross-compiled, never run). Explicit non-claims beat implied support.
8. **Workflow hygiene.** Actions pinned to full commit SHAs; top-level `permissions: contents: read` with per-job escalation; `persist-credentials: false`; timeouts on every job; private-module credentials never exposed to untrusted code.

## Tiers

### Library (default for libraries)

Annotated tag + GitHub Release with notes satisfying invariants 1–4 and 7. No workflow required at all — codemux releases this way today and is compliant. A repo may add a small tag-triggered validation workflow if it wants CI proof at the tag, nothing more.

### Binary-shipping (default for CLIs/servers)

Everything in Library, plus a single-job, tag-push-triggered publisher:

- Trigger: push of an annotated `v*` tag (the tag push is the deliberate operator act; no dispatch ceremony). `workflow_dispatch` on an existing tag allowed as a retry path.
- Flow: verify tag format and default-branch ancestry → run the repo's release gate → cross-build the supported targets → archive as `<name>_<version>_<os>_<arch>.tar.gz` → `SHA256SUMS` → `gh release create --verify-tag`, failing if the release exists.
- Notes from CHANGELOG or a tracked notes file, stating platform tiers (invariant 7).
- **Reference implementation: `SwarmCast/tapmux` `.github/workflows/release.yml` + `docs/runbooks/release.md`** — the proven baseline (first verified release v2.0.0-rc.3). Adapt module path, binary name, target list, and gate decomposition: private-module deploy keys must be scoped to the steps that need them (gate fixtures may require their absence), and aggregate local gate tasks usually decompose into separate CI steps. `the-sarge/ras` contributed the original design and its Homebrew-tap-from-checksums flow remains the optional distribution add-on, but its publisher has never executed — verify it before treating it as reference.
- Prefer draft-create → spot-check → publish for the *first* release of a new major line; steady-state releases publish directly.

### Hardened (opt-in only, security-critical repos)

For repos whose artifacts are themselves security infrastructure (today: cpace only). Adds signed annotated tags verified in CI against checked-in allowed-signers, SBOM + artifact attestation, frozen-candidate evidence bundles. **Reference implementation: `the-sarge/cpace`.** Adoption requires the operator's explicit decision; never propose it as an upgrade.

## Anti-patterns (learned the hard way)

- Multi-job evidence pipelines, digest read-backs, terminal publication records, typed dispatch inputs, exact-asset-set enforcement: wiremux-style machinery. It was over-engineered, caused real frustration, and had to be dramatically simplified. Do not reintroduce it absent a written threat justification.
- goreleaser is acceptable if a repo prefers it, but is not the standard; the portfolio reference is the small hand-rolled publisher already in ras, which fits the Taskfile-centric house style.
- A publisher that has never run (ras today) is design, not evidence. Adoption ends with a real verified release.

## Rollout status

| Repo | Tier | Status (2026-08-05) |
|---|---|---|
| the-sarge/acgo | Binary | Compliant: [v3.0.0](https://github.com/the-sarge/acgo/releases/tag/v3.0.0) published 2026-11-28 UTC from SHA `259cfa88e7161924ec6ce48f240be89507feac50` ([publisher 46191362819](https://github.com/the-sarge/acgo/actions/runs/46191362819), all 5 archives and `SHA256SUMS` independently downloaded and checksum-verified; `darwin/arm64` reported `3.0.0` / `259cfa88e7161924ec6ce48f240be89507feac50` via `--version` and passed `--smoke`). First verified release: [v3.0.0-rc.1](https://github.com/the-sarge/acgo/releases/tag/v3.0.0-rc.1), 2026-11-27 UTC ([publisher 45937569424](https://github.com/the-sarge/acgo/actions/runs/45937569424)). |
| the-sarge/cpace | Hardened | Compliant (reference) |
| the-sarge/ai-cli | Binary | Compliant: first verified release v0.2.0-rc.1 published 2026-08-09; publisher ran green, all 13 assets independently downloaded, 12 checksums passed, and all six arm64 binaries reported the exact tagged commit |
| the-sarge/ras | Binary | Publisher designed, never run — needs first verified release |
| the-sarge/sctp | Library | Compliant: first fork release [v1.13.0](https://github.com/the-sarge/sctp/releases/tag/v1.13.0) published 2026-12-08 UTC, annotated tag `30864f74b5c320788b05300448df2571a684e01d` on SHA `374961fd8132aa1769a6ac5aeb44bca09a4fd8db`. No publisher workflow: local `task preflight` (Darwin/arm64) and [deep checks 48006018728](https://github.com/the-sarge/sctp/actions/runs/48006018728) passed at the tagged SHA, and a `pion/webrtc/v4` consumer built against it through `proxy.golang.org`. The module path stays `github.com/pion/sctp`, so consumers use `replace`; runbook `docs/release.md`. Adoption lesson: read the assembled notes file before `gh release create`, which accepts an empty file (v1.13.0 briefly published with an empty body, corrected by `gh release edit`; tag untouched) |
| GridSwarm/wiremux | Binary | Publishing works; over-spec relative to policy; simplify opportunistically, don't rewrite |
| GridSwarm/codemux | Library | Compliant (manual) |
| GridSwarm/keymux | Library | No code yet; adopt at first release |
| GridCastIO/gridcast | Binary | [v0.4.0](https://github.com/GridCastIO/gridcast/releases/tag/v0.4.0) published 2026-09-16 UTC from SHA `dd2053c26cdfc479f4519730608e90bee05099a2`; [publisher 35036106274](https://github.com/GridCastIO/gridcast/actions/runs/35036106274) passed its built-in gate and five native builds. All five draft binaries and SHA256SUMS were independently downloaded and checksum-verified; publication preserved their asset identities and digests. Owner decision: extra standalone certification and the RD5/RD5′ fresh-machine campaign are deferred until the 1.0 public release; v0.4.0 does not claim that certification. [Publication and asset evidence](https://github.com/GridCastIO/gridcast/issues/1056#issuecomment-5689886535); [recorded pre-1.0 release policy](https://github.com/GridCastIO/gridcast/blob/main/docs/release-runbook.md#private-pre-10-releases). First verified release: v0.1.0, 2026-08-08. |
| SwarmCast/tapmux | Binary | Compliant (reference for Binary tier): publisher proven with v2.0.0-rc.3 (2026-08-05); v2.0.0 final pending readiness gates in SwarmCast/tapmux#428. Adoption lessons: keys must be step-scoped or gate fixtures break; aggregate local gate tasks must be decomposed in CI |
| SwarmCast/swarmcast | Binary | Validation-only `release-check`; no publisher |
| GrainBin/wellspring | Library | Manual releases; verify invariants on next release |
| GrainBin/offload | Binary | No publisher |
| GrainBin/archive-simulator | Binary (future) | Validation-only `release-check`; adopt when it ships binaries |
