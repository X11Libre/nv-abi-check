# Design — NVIDIA ABI tooling (standalone)

## Scope
Standalone, independent of any X server checkout / branch / tag / source
version. Analyses locally available NVIDIA driver `.run` installers and emits
text-only ABI reference data.

## Producer / Consumer
- **producer/** (outside CI, local blobs): fetches `.run`, extracts only the
  X-server-loadable modules, writes `manifest.json` per version. Never commits
  or redistributes binaries. Output is gitignored under DEST.
- **consumer/** (offline, no blob): reads manifest(s) + candidate symbols,
  reports link-import and runtime-string hits per version. Fail-closed on
  missing/incomplete/corrupt reference data.

## Manifest format (shared tool v2 producer layout with ABI extensions)
Top-level: format, driver_version, architecture, extraction_date, producer,
source_url, source_sha256, extraction_method, modules[], provenance,
completeness.
Module: module, size_bytes, sha256, build_id, undefined_imports[],
string_candidates[].

The undefined_imports and string_candidates columns are tracked SEPARATELY:
- LINK-IMPORT   — undefined ELF dynamic symbol (visible to `nm -D`)
- RUNTIME-LOOKUP — string literal in the module (dlsym/LoaderSymbol);
                   heuristic, not proof of actual use

## Supported versions
340.108, 390.157, 470.256.02, 550.142, 570.133.07.
Module counts observed via .run extraction: 2/8/7/8/10.
(Wormhole corpus, from Git blobs: 4/8/7/8/10 — 340.108 differs because
Git blobs include modules not captured by .run extraction globs.)

## Known limitations (documented, not hidden)
- String scan catches verbatim names only; a name built by concatenation
  evades detection (residual blind spot).
- `modules_expected` is null unless a reference module list is supplied;
  completeness is best-effort (found > 0).
- ELF-import vs string-candidate separation means false positives (a string
  that is never actually dlsym'd) are possible — they are reported in the
  runtime column and must be inspected, not auto-blocked.
- source-package SHA-256 and expected package module count are absent from
  the shared tool v2 layout; effective package completeness remains unknown.

## Out of scope
- Struct/layout ABI risks (separate checks).
- Downloading/installing NVIDIA drivers on a target system.
- Committing any binary.
