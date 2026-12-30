# Project status

The standalone repository is [X11Libre/nv-abi-check](https://github.com/X11Libre/nv-abi-check).

## Owner decisions
- Visibility: public
- License: GNU AGPL version 3 or (at your option) any later version (`AGPL-3.0-or-later`)

## Current implementation state — 2026-12-30

- Draft PR: [#1](https://github.com/X11Libre/nv-abi-check/pull/1)
- Implementation branch: `fix/review-blockers`
- Current branch HEAD: see the live PR; the implementation remains a single squashed commit on the initial repository commit.
- Unit/regression suite: exact implementation candidate `ea28e7e0eac6cf5b18b23fcd9a096fb7633d69e3` passed [run 52796766544](https://github.com/X11Libre/nv-abi-check/actions/runs/52796766544): **89 passed, 0 failed**.
- Pinned-corpus CI: the first attempt from the public tooling repository ([run 52796766663](https://github.com/X11Libre/nv-abi-check/actions/runs/52796766663)) failed at checkout because `metux/wormhole-0` is private and a public PR workflow has no access. No corpus verification ran in that attempt; this was not a module-integrity failure.
- Safe integration: full-corpus validation is now run from the private Wormhole repository by `.github/workflows/verify-nv-abi-check.yml`. It checks out this public tooling repository at a reviewed immutable commit, and runs only from trusted Wormhole `master`. No private token is exposed to public PR code. The exact-HEAD corpus run is tracked in Wormhole Actions.
- Review: Voyager reported no findings on the implementation, specifications, CI design, and the pinned-corpus integration script/workflow. The final PASS for the previous implementation head remains valid for the unchanged implementation; the public workflow's placement was changed to respect the private-corpus boundary.

The implementation covers the five archived producer manifests and keeps all 37 proprietary module blobs in the separate Wormhole corpus. The tooling specification and CI design are included under `doc/`. No proprietary NVIDIA binaries are committed or redistributed.

The reusable corpus verification script remains in this repository. The actual Actions integration is hosted beside the private corpus so that the private repository can be read with its own read-only workflow token. It is not a PR gate for this public repository; the public PR workflow runs synthetic/regression tests only. Package provenance and package-wide inventory completeness remain unknown where the producer manifests do not provide those values.

The temporary Xserver documentation branches remain reference/staging material. No Xserver source, build workflow, or merge integration is part of this PR. Keep PR #1 in Draft until the private corpus workflow completes successfully against the pinned tooling commit and the owner authorizes leaving Draft.