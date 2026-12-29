# nvidia-abi-tooling

Standalone NVIDIA proprietary driver ABI tooling — independent of any X
server checkout, branch, tag, or source version.

Purpose: analyse locally available NVIDIA driver `.run` installers and emit
text-only ABI reference data (ELF undefined imports, string-based runtime
lookup candidates, module/version/build-id/SHA256 metadata, provenance and
completeness). That reference data is consumed offline by an X-server ABI
reviewer to decide whether unexporting/changing a server symbol would break
any shipped NVIDIA blob.

## Producer / Consumer separation

* **producer/** — runs outside CI, with access to local blobs. Downloads
  `.run` installers, extracts only the X-server-loadable modules, and emits a
  text-only `manifest.json` per driver version. Never commits or
  redistributes binaries.
* **consumer/** — runs offline, never touches a blob. Takes one or more
  `manifest.json` files plus a list of candidate symbols and reports which
  are referenced (link-import or runtime string lookup) by any covered
  version.

## Manifest format (shared tool v2 producer layout with ABI extensions)

One manifest per driver version:

```json
{
  "format": "nvidia-abi-manifest",
  "driver_version": "570.133.07",
  "architecture": "Linux-x86_64",
  "extraction_date": "2026-...",
  "producer": "nvidia-abi-tooling producer v1",
  "source_url": "https://us.download.nvidia.com/XFree86/Linux-x86_64/570.133.07/NVIDIA-Linux-x86_64-570.133.07.run",
  "source_sha256": "...",
  "extraction_method": "local-.run-extract",
  "modules": [
    {
      "module": "nvidia_drv.so",
      "size_bytes": 1234567,
      "sha256": "...",
      "build_id": "...",
      "undefined_imports": ["foo", "bar"],
      "string_candidates": ["baz"]
    }
  ],
  "provenance": { ... },
  "completeness": { "modules_found": 3, "modules_expected": null, "complete": true }
}
```

## Supported versions

340.108, 390.157, 470.256.02, 550.142, 570.133.07.
Module counts observed via .run extraction: 2/8/7/8/10.
(Wormhole corpus, from Git blobs: 4/8/7/8/10 — 340.108 differs because
Git blobs include modules not captured by .run extraction globs.)

## Status

Under development. GitHub repo creation, name, visibility and license await
Owner approval (see BLOCKER in `doc/BLOCKER.md`).

## License

Tooling: AGPL-3.0-or-later. No NVIDIA binaries are stored here.
