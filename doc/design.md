# Design — nv-abi-check

## Scope

Standalone producer, corpus verifier and offline symbol consumer, independent
of any Xserver checkout, branch, tag or source version. No proprietary binary
is loaded or executed. Binary files remain in a separately supplied local
corpus and are never committed here.

## Canonical manifest

New exports use `schema_version: 2` with `version`, `arch`,
`extracted_at`, producer identity, repository-relative module `path`,
SHA-256, optional size/build-id/ELF identity, imports, and complete printable
string candidates. New provenance is nested under `provenance`.

The historical Wormhole producer format is a separate strict input schema.
Its adapter maps the five current producer-v2 manifests to canonical schema
v2, preserves the original source document, maps
`driver_version/architecture/extraction_date/module` to
`version/arch/extracted_at/path`, and does not synthesize missing ELF or
symbol evidence. Default paths are `nvidia/<version>/<module>`; explicit
version-directory mode uses the module basename. The separate
`producer/enrich.py` step can then add ELF identity and build-ID metadata only
after checking each module's SHA-256 and size against the canonical manifest
and validating its architecture. A `build_id: null` means the ELF note was
inspected and no GNU build ID exists; an omitted field means it was not
inspected.

## Evidence classes

- **undefined-import**: exact undefined ELF dynamic-symbol entry.
- **string-candidate**: exact printable string.
- **embedded-string-candidate**: exact candidate bytes inside a longer string;
  retain the full containing string and its zero-based byte offset within that literal.
- **confirmed-runtime-lookup/invocation**: only from separately reviewed,
  module-hash-bound instruction-level evidence.

A string match is never promoted to a confirmed lookup. Import and string
evidence are evaluated independently.

## Module isolation

The default symbol-check target is exactly `nvidia_drv.so`. EGL, GLX and
other support modules remain separately identified in manifests and require
explicit module selection.

## Verification and completeness

The verifier validates schema, safe relative paths, duplicate paths, module
availability, byte size, SHA-256, and recorded ELF/build-id metadata. It
rejects paths escaping the corpus root, including through symlinks. Enrichment
produces a separate manifest and never edits the source manifest or module
bytes.

Provenance, byte integrity and package completeness are distinct. If
`modules_expected` is null, effective completeness is unknown even when
legacy raw metadata says `complete: true`. The raw manifest is retained;
the verifier reports effective completeness separately. Missing package
provenance is a warning, not a hash failure.

## Consumer result policy

Positive hits are `PRESERVE_PENDING_REVIEW`; normal interactive checking
returns success unless `--fail-on-hit` is explicitly requested. A no-hit
result with unknown package or evidence coverage is `INDETERMINATE`, not
SAFE. Only a verified, complete selected-module scan can return
`NO_REFERENCE_DETECTED`.

## Limitations

- Runtime-built, split, encrypted or compressed names can evade literal scans.
- Exact and embedded string matches can be false positives.
- ELF symbol and string evidence do not cover struct/layout ABI changes.
- A schema-valid manifest is not proof of NVIDIA package provenance.
- The consumer accepts reviewed runtime-evidence sidecars only when the caller
  supplies a matching SHA-256 pin. The pin must come from trusted,
  access-controlled configuration outside an untrusted pull request; the
  sidecar's `accepted` field is a review attestation, not a cryptographic
  identity proof. Records are schema-validated and must match version,
  architecture, module path and module SHA-256. Malformed, rejected or stale
  records are reported and ignored; any ignored sidecar record keeps a no-hit
  result `INDETERMINATE`.

## Out of scope

Installing drivers on a target system, storing proprietary binaries,
automatic approval of ABI removals, Xserver build integration, and
struct/layout ABI analysis.
