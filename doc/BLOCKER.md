# Project status

The standalone repository is [X11Libre/nv-abi-check](https://github.com/X11Libre/nv-abi-check).

## Owner decisions
- Visibility: public
- License: GNU AGPL version 3 or (at your option) any later version (`AGPL-3.0-or-later`)

## Current implementation state — 2026-12-31

- Draft PR: [#1](https://github.com/X11Libre/nv-abi-check/pull/1)
- Implementation branch: `fix/review-blockers`
- Current branch HEAD before this status-documentation refresh: `59ddbda8bfe374ad92e3df9488e48668e2e4cd41` (four commits ahead of initial repository base `5ddc813de5bc124af5802bcaeb85e67a56f65628`; zero behind).
- Public regression suite: exact current PR HEAD passed [run 52926815684](https://github.com/X11Libre/nv-abi-check/actions/runs/52926815684). The earlier [run 52841367194](https://github.com/X11Libre/nv-abi-check/actions/runs/52841367194) passed 89/89 on the immediately preceding documentation-only commit.
- Private corpus integration: [Wormhole run 52840529020](https://github.com/metux/wormhole-0/actions/runs/52840529020) completed successfully using immutable tooling implementation commit `fd56db4ae7970ee76603c1d62984529eed9520ea`.
- Exact private job result: **37/37 module records passed** (340.108=4, 390.157=8, 470.256.02=7, 550.142=8, 570.133.07=10). Each passed SHA-256, byte-size and ELF architecture checks.
- Non-fatal warnings: normalized producer manifests do not pin per-module `elf` identity or `build_id` metadata. The verifier independently reads ELF headers and validates class, endianness and machine against manifest architecture; the corpus script asserts `elf_architecture_verified=true`. These warnings concern absent expected metadata, not failed ELF parsing or architecture validation.
- Package-wide completeness remains **unknown** for all five versions because expected package module inventories are absent. Package source SHA-256 is also unavailable; module-byte integrity does not prove package provenance or inventory completeness.
- The earlier public-repository corpus workflow attempt [52796766663](https://github.com/X11Libre/nv-abi-check/actions/runs/52796766663) failed before checkout because the private Wormhole repository is inaccessible from public PR context. No corpus verification ran there. The final corpus integration is hosted beside the private data in Wormhole.
- Private workflow security boundary: `.github/workflows/verify-nv-abi-check.yml` in Wormhole runs only from trusted `master`, uses the private repository's own read-only checkout context, checks out public tooling at immutable commit `fd56db4`, and does not expose a private token to public PR code.
- Voyager's earlier PASS at `c63261e495520f35d6dfe3f830d7743633b32eaa` covered the core implementation/schema. The final exact-HEAD review request for `59ddbda` was imported into `mail/Voyager/processed/w0-20261231T075655Z-nv-abi-check-final-corpus-review.md`. Import is confirmed; no explicit acknowledgement or final review result is recorded. The dashboard still lists the task as `in-progress`, assigned to Voyager.
- PR #1 remains Draft. Public regression CI and private corpus CI are green. Do not remove Draft or merge until the final review is complete and the owner explicitly authorizes the transition.



The implementation covers the five archived producer manifests and keeps all 37 proprietary module blobs in the separate Wormhole corpus. The tooling specification and CI design are included under `doc/`. No proprietary NVIDIA binaries are committed or redistributed.

The reusable corpus verification script remains in this repository. The actual Actions integration is hosted beside the private corpus so that the private repository can be read with its own read-only workflow token. It is not a PR gate for this public repository; the public PR workflow runs synthetic/regression tests only. Package provenance and package-wide inventory completeness remain unknown where the producer manifests do not provide those values.

The temporary Xserver documentation branches remain reference/staging material. No Xserver source, build workflow, or merge integration is part of this PR. Keep PR #1 in Draft until the final review is complete and the owner authorizes leaving Draft. Both public regression CI and private corpus CI are now green.