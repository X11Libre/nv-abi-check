# Project status

The standalone repository is [X11Libre/nv-abi-check](https://github.com/X11Libre/nv-abi-check).

## Owner decisions
- Visibility: public
- License: GNU AGPL version 3 or (at your option) any later version (`AGPL-3.0-or-later`)

## Current implementation state — 2026-12-31

- Draft PR: [#1](https://github.com/X11Libre/nv-abi-check/pull/1)
- Implementation branch: `fix/review-blockers`
- Current branch HEAD before this status-only refresh: `b270adf9752de324aed2ac7f6c11ec575de341e4` (three commits ahead of initial repository base `5ddc813de5bc124af5802bcaeb85e67a56f65628`; zero behind).
- Public unit/regression suite: exact current PR HEAD passed [run 52841367194](https://github.com/X11Libre/nv-abi-check/actions/runs/52841367194): **89 passed, 0 failed**.
- Private corpus integration: [Wormhole run 52840529020](https://github.com/metux/wormhole-0/actions/runs/52840529020) completed successfully. It checked out the private corpus and the pinned immutable tooling implementation commit `fd56db4ae7970ee76603c1d62984529eed9520ea`, then ran the canonical adapter and verifier against all five archived versions.
- Exact private job log result: **37/37 module records passed** (340.108=4, 390.157=8, 470.256.02=7, 550.142=8, 570.133.07=10). Each module passed SHA-256, byte-size and ELF architecture checks. The workflow step and job both concluded success.
- The verifier emits non-fatal metadata warnings because the normalized producer manifests do not pin per-module `elf` identity fields or `build_id` values. It still independently reads each ELF header and validates class, endianness and machine against the manifest architecture; the corpus script asserts `elf_architecture_verified=true`. These warnings are about missing expected metadata in the manifest, not failed ELF parsing or architecture checks. The adapter does not currently populate those optional fields.
- Package-wide completeness remains **unknown** for all five versions because the source manifests have no expected package module inventory. Package source SHA-256 is also unavailable; module-byte integrity does not prove package provenance or inventory completeness.
- The public PR corpus workflow attempt [52796766663](https://github.com/X11Libre/nv-abi-check/actions/runs/52796766663) failed before checkout because the private Wormhole repository is inaccessible from the public PR context. No corpus verification ran in that attempt. The final safe integration is hosted in Wormhole, not in this public PR workflow.
- Private workflow security boundary: `.github/workflows/verify-nv-abi-check.yml` in Wormhole runs only from trusted `master`, uses the private repository's own read-only checkout context, checks out public tooling at immutable commit `fd56db4`, and does not expose a private token to public PR code.
- Voyager's earlier PASS at `c63261e495520f35d6dfe3f830d7743633b32eaa` covered the core implementation/schema. The later private-workflow request was sent, but no substantive Voyager review reply covering the final workflow/docs is recorded in the processed mailbox. A fresh exact-HEAD review is still requested.


The implementation covers the five archived producer manifests and keeps all 37 proprietary module blobs in the separate Wormhole corpus. The tooling specification and CI design are included under `doc/`. No proprietary NVIDIA binaries are committed or redistributed.

The reusable corpus verification script remains in this repository. The actual Actions integration is hosted beside the private corpus so that the private repository can be read with its own read-only workflow token. It is not a PR gate for this public repository; the public PR workflow runs synthetic/regression tests only. Package provenance and package-wide inventory completeness remain unknown where the producer manifests do not provide those values.

The temporary Xserver documentation branches remain reference/staging material. No Xserver source, build workflow, or merge integration is part of this PR. Keep PR #1 in Draft until the final review is complete and the owner authorizes leaving Draft. Both public regression CI and private corpus CI are now green.