# Project status

The standalone repository is [X11Libre/nv-abi-check](https://github.com/X11Libre/nv-abi-check).

## Owner decisions
- Visibility: public
- License: GNU AGPL version 3 or (at your option) any later version (`AGPL-3.0-or-later`)

## Current implementation state — 2026-12-30

- Draft PR: [#1](https://github.com/X11Libre/nv-abi-check/pull/1)
- Implementation branch: `fix/review-blockers`
- Current branch HEAD: `407b2e5aaa0b27cd0165bbe8c17cebf94ee070e0` (two commits ahead of initial repository base `5ddc813de5bc124af5802bcaeb85e67a56f65628`; second commit updates this status document).
- Public unit/regression suite: exact current PR HEAD passed [run 52840743793](https://github.com/X11Libre/nv-abi-check/actions/runs/52840743793): **89 passed, 0 failed**.
- Pinned-corpus CI: the first attempt from the public tooling repository ([run 52796766663](https://github.com/X11Libre/nv-abi-check/actions/runs/52796766663)) failed at checkout because `metux/wormhole-0` is private and a public PR workflow has no access. No corpus verification ran in that attempt; this was not a module-integrity failure.
- Safe integration: full-corpus validation runs from the private Wormhole repository by `.github/workflows/verify-nv-abi-check.yml`. It checks out this public tooling repository at the immutable current PR HEAD `fd56db4`, uses only the private repository's read-only checkout context, and runs only from trusted Wormhole `master`. No private token is exposed to public PR code.
- Current private corpus run: [Wormhole run 52840529020](https://github.com/metux/wormhole-0/actions/runs/52840529020), pinned to implementation commit `fd56db4` (the code under test is unchanged by the later documentation-only commit), remains queued; job `163572758673` requests GitHub-hosted `ubuntu-latest`, has no runner assigned, and has executed no steps. Previous run `52800210781` was superseded when the corpus audit report was updated under the workflow's `nvidia/**` path trigger.
- Independent corpus integrity check: all 37 current module blobs were re-fetched from Wormhole and their byte sizes and SHA-256 values recomputed; **37/37 match**. This does not substitute for the canonical adapter/verifier run, including ELF architecture inspection.
- Review: Voyager's PASS at `c63261e495520f35d6dfe3f830d7743633b32eaa` covered the core implementation/schema. Those core files remain byte-identical at current HEAD, but the final README/BLOCKER/CI-design docs and private workflow relocation were not explicitly reviewed. A fresh read-only review of exact current PR HEAD `407b2e5` has been requested.

The implementation covers the five archived producer manifests and keeps all 37 proprietary module blobs in the separate Wormhole corpus. The tooling specification and CI design are included under `doc/`. No proprietary NVIDIA binaries are committed or redistributed.

The reusable corpus verification script remains in this repository. The actual Actions integration is hosted beside the private corpus so that the private repository can be read with its own read-only workflow token. It is not a PR gate for this public repository; the public PR workflow runs synthetic/regression tests only. Package provenance and package-wide inventory completeness remain unknown where the producer manifests do not provide those values.

The temporary Xserver documentation branches remain reference/staging material. No Xserver source, build workflow, or merge integration is part of this PR. Keep PR #1 in Draft until the private corpus workflow completes successfully against the pinned tooling commit and the owner authorizes leaving Draft.