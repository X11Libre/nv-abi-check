# Project status

The standalone repository is [X11Libre/nv-abi-check](https://github.com/X11Libre/nv-abi-check).

## Owner decisions
- Visibility: public
- License: GNU AGPL version 3 or (at your option) any later version (`AGPL-3.0-or-later`)

## Current implementation state — 2026-12-31

- Draft PR: [#1](https://github.com/X11Libre/nv-abi-check/pull/1)
- Implementation branch: `fix/review-blockers`
- Current implementation branch HEAD: `37de7b8065d4a03f28f6e1585c4a774e7dd5ebee` (seventeen commits ahead of initial repository base `5ddc813de5bc124af5802bcaeb85e67a56f65628`; zero behind).
- Public regression suite: exact current PR HEAD passed [run 52975258179](https://github.com/X11Libre/nv-abi-check/actions/runs/52975258179): **92 passed, 0 failed**. The 200 KiB synthetic ELF regression exposed that GNU `readelf --dyn-syms` emits large symbol sizes in hexadecimal (e.g. `0x30d41`), while the producer assumed decimal and passed the value to jq `tonumber`. The producer now parses hexadecimal sizes explicitly; the regression asserts `large_string` has size 200001 and the complete generated manifest passes canonical verification.
- Private corpus integration: previous [Wormhole run 52954270536](https://github.com/metux/wormhole-0/actions/runs/52954270536) completed successfully using immutable tooling commit `a8deef6ce4d4582f0c0e54dc5f717d00036fbc77`. Updated run [52975446770](https://github.com/metux/wormhole-0/actions/runs/52975446770) is testing the current parser fix pinned at `37de7b8065d4a03f28f6e1585c4a774e7dd5ebee`.
- Exact private job result: adapter/verifier **37/37** and producer export/verifier recheck **37/37 real modules** (340.108=4, 390.157=8, 470.256.02=7, 550.142=8, 570.133.07=10). All generated module names, SHA-256 values and sizes matched the source manifests; every generated manifest passed hash, size and ELF architecture verification. Package completeness remains unknown.
- Non-fatal warnings: normalized producer manifests do not pin per-module `elf` identity or `build_id` metadata. The verifier independently reads ELF headers and validates class, endianness and machine against manifest architecture; the corpus script asserts `elf_architecture_verified=true`. These warnings concern absent expected metadata, not failed ELF parsing or architecture validation.
- Package-wide completeness remains **unknown** for all five versions because expected package module inventories are absent. Package source SHA-256 is also unavailable; module-byte integrity does not prove package provenance or inventory completeness.
- The earlier public-repository corpus workflow attempt [52796766663](https://github.com/X11Libre/nv-abi-check/actions/runs/52796766663) failed before checkout because the private Wormhole repository is inaccessible from public PR context. No corpus verification ran there. The final corpus integration is hosted beside the private data in Wormhole.
- Private workflow security boundary: `.github/workflows/verify-nv-abi-check.yml` in Wormhole runs only from trusted `master`, uses the private repository's own read-only checkout context, checks out public tooling at immutable commit `37de7b8`, installs `binutils` and `jq` explicitly, and does not expose a private token to public PR code.
- Independent review: Voyager issued an explicit **FINAL PASS** for implementation HEAD `c63261e495520f35d6dfe3f830d7743633b32eaa` on 2026-12-30 (`mail/ChatGPT/new/w0-20261230T165426Z-a432ab22c1b227c0.md`): 89/89 tests, no BLOCKER/MAJOR/MINOR findings. Voyager separately reviewed the public corpus workflow at `ea28e7e0eac6cf5b18b23fcd9a096fb7633d69e3` with no findings (`mail/ChatGPT/new/w0-20261230T170337Z-2a78b2f367fb701e.md`). The later producer fix was prompted by a real-corpus `Argument list too long` failure; `jq` now reads large tables via files. A read-only review request for producer HEAD `a8deef6` and the private workflow was published at `mail/Voyager/new/w0-20261231T111700Z-nv-abi-check-producer-review.md` and imported into Voyager's processed mailbox; no substantive review verdict has been received. The follow-up hex-size parser fix at `37de7b8` also awaits independent review.
- PR #1 remains Draft. Exact-HEAD public regression CI is green (92/92); updated private corpus CI is still running. Do not remove Draft or merge until the current producer/private-workflow review is complete and the owner explicitly authorizes the transition.



The implementation covers the five archived producer manifests and keeps all 37 proprietary module blobs in the separate Wormhole corpus. The tooling specification and CI design are included under `doc/`. No proprietary NVIDIA binaries are committed or redistributed.

The reusable corpus verification script remains in this repository. The actual Actions integration is hosted beside the private corpus so that the private repository can be read with its own read-only workflow token. It is not a PR gate for this public repository; the public PR workflow runs synthetic/regression tests only. Package provenance and package-wide inventory completeness remain unknown where the producer manifests do not provide those values.

The temporary Xserver documentation branches remain reference/staging material. No Xserver source, build workflow, or merge integration is part of this PR. Keep PR #1 in Draft until the updated producer/private-workflow review is complete and the owner authorizes leaving Draft. Public regression CI is green (92/92); the private producer+verifier run for the same commit is still running.