# Project status

The standalone repository is [X11Libre/nv-abi-check](https://github.com/X11Libre/nv-abi-check), licensed under GNU AGPL version 3 or (at your option) any later version (`AGPL-3.0-or-later`).

## Owner decisions

- Visibility: public.
- Merge authority: the owner authorizes ChatGPT to mark completed PRs ready and merge completed work in `X11Libre/nv-abi-check` without per-PR approval, once CI/review/acceptance gates pass.
- Scope boundary: this authorization does not apply to any other repository, especially `X11Libre/xserver`; those require explicit owner approval.
- Durable decision and first application: Wormhole `decisions/2026-12-31--nv-abi-check-merge-authorization.md`.

## Current state — 2027-01-01

- **PR #3 merged:** [verified ELF metadata enrichment](https://github.com/X11Libre/nv-abi-check/pull/3), squash merge `a132ddef9f65a2a5b34426834f89221e49dd596e` on 2027-01-01.
- Exact PR-head public CI: [run 53052098315](https://github.com/X11Libre/nv-abi-check/actions/runs/53052098315), success.
- Post-merge `master` CI: [run 53117509259](https://github.com/X11Libre/nv-abi-check/actions/runs/53117509259), success on the merge commit.
- Private corpus CI: [Wormhole run 53052197592](https://github.com/metux/wormhole-0/actions/runs/53052197592), success; adapter → byte-verified ELF enrichment → verifier and fresh producer export → verifier passed for **37/37 real module records** across all five versions.
- **PR #1 merged:** [canonicalize manifests and verify NVIDIA ABI coverage](https://github.com/X11Libre/nv-abi-check/pull/1) was marked Ready and squash-merged on 2026-12-31 22:12:22Z under the standing authorization.
- PR #2 also merged: [refresh post-merge ABI checker status](https://github.com/X11Libre/nv-abi-check/pull/2), documentation-only squash merge `fbb98095025da6aa5aee65f2f78384b13f3b276b`. Current `master` HEAD before PR #3: `fbb98095025da6aa5aee65f2f78384b13f3b276b`.
- Exact PR-head public CI: [run 52994047244](https://github.com/X11Libre/nv-abi-check/actions/runs/52994047244), success, **92 passed / 0 failed**.
- Post-merge `master` CI: [run 53046594638](https://github.com/X11Libre/nv-abi-check/actions/runs/53046594638), success.
- Private corpus CI: [Wormhole run 52975446770](https://github.com/metux/wormhole-0/actions/runs/52975446770), success; adapter/verifier **37/37** and producer export/verifier recheck **37/37 real modules** across 340.108 (4), 390.157 (8), 470.256.02 (7), 550.142 (8), and 570.133.07 (10). Generated module names, SHA-256 values and sizes matched the source manifests; ELF architecture checks passed.
- Independent review: Voyager's final read-only review of implementation `37de7b8065d4a03f28f6e1585c4a774e7dd5ebee` and private workflow `4b8410c9481d23aa81cb899f6d4dd7087e76bd4c` was **FINAL PASS — no findings**. It covered hexadecimal size parsing, large-input handling, the 200 KiB regression and private workflow trust boundaries.
- The large-string regression fixed GNU `readelf --dyn-syms --wide` hexadecimal symbol sizes (for example `0x30d41`); the producer now parses hexadecimal sizes explicitly and the test asserts `large_string` size 200001.
- The private corpus workflow runs only from trusted Wormhole `master`, pins public tooling by immutable commit, uses its own private read-only checkout context, stages binaries only in the ephemeral private runner, and exposes no private token to public PR code.

## Evidence limitations and remaining work

- Package-wide completeness remains **unknown** for all five versions because expected package module inventories are absent.
- Source package SHA-256 is unavailable; module-byte integrity does not prove package provenance or inventory completeness.
- The five original Wormhole producer manifests still omit per-module ELF identity and build IDs. The merged enrichment step now recomputes module SHA-256/size, validates architecture, records ELF identity, and represents inspected-but-absent GNU build IDs as `null`. Both public CI and the private 37-module corpus run passed. The original source manifests remain unchanged.
- 340.108 targeted DDX result: `nvidia_drv.so` is ELF64/x86-64, 9,761,088 bytes, SHA-256 `60a1e9dc6460c8db702f88dd4dc24edec43c1f3ab5df1797b17a1000bbbd1063`. All four archived 340.108 modules match their manifest size/hash. Static analysis confirms 17 `fbGetGCPrivateKey` and 5 `wfbGetGCPrivateKey` lookups through `LoaderSymbol`; returned pointers are not proven invoked. This is targeted lookup evidence, not a full symbol sweep.
- No Xserver source/build/CI integration has occurred. The temporary Xserver documentation branches remain staging/reference material.
- Remaining work: source-package provenance, expected package inventories, and a reviewed immutable corpus snapshot/distribution mechanism before proposing an Xserver CI gate. These remain advisory/tooling follow-ups; no Xserver changes are authorized.

