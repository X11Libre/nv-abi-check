# nv-abi-check

Standalone NVIDIA proprietary-driver ABI reference tooling, independent of
any Xserver checkout, branch, tag or source version.

The project has two separate parts:

- **Producer**: operates on locally available NVIDIA runfiles or extracted
  modules and emits canonical, text-only ABI evidence. The runfile fetcher
  recursively discovers regular ELF modules, filters by requested ELF class,
  machine and byte order, ignores symlink aliases, and rejects duplicate
  basenames after architecture filtering. The manifest exporter ignores
  symlink aliases and supports exact module selection. It does not install
  drivers or commit/redistribute proprietary binaries.
- **Consumer**: verifies supplied module bytes against a canonical manifest,
  then checks candidate Xserver symbols offline. It never loads or executes
  NVIDIA modules.

## Design documents

- [Tooling specification](doc/TOOLING_SPEC.md) — manifest, evidence, adapter, verifier, and consumer contracts.
- [CI design](doc/CI_DESIGN.md) — separation between full corpus verification and the lightweight Xserver compatibility check.

These documents define the proposed tooling contract. They do not authorize Xserver source/build changes or a required Xserver CI gate.

## Manifest format

New exports use canonical `nvidia-abi-manifest` schema version 2:
`schema_version: 2`, `version`, `arch`, `extracted_at` (null when the
original extraction time is unknown), repository-relative module `path`
values, SHA-256, optional size/build-id/ELF metadata, the
dynamic-symbol table, undefined imports, and complete printable string
candidates. Source package provenance
lives under `provenance`.

The historical Wormhole producer v2 documents are not canonical schema v2.
`producer/adapter.sh` validates that exact input format against
`schema/wormhole-producer-manifest.schema.json`, preserves the original
source document byte-for-byte, and writes a separate normalized copy. It does
not invent ELF metadata absent from the source. `producer/enrich.py` is a
separate opt-in step: it verifies module bytes against the normalized SHA-256
and size, checks architecture, then records ELF identity and the GNU build ID
(or `null` when the note was inspected and absent). The producer's `tool v2`
label is not a manifest schema version.

## Evidence model

For each queried symbol and selected module, the consumer reports independently:

- **undefined-import** — exact undefined ELF dynamic-symbol entry.
- **string-candidate** — exact printable string equal to the candidate.
- **embedded-string-candidate** — candidate occurs as a strict byte substring
  inside a longer printable string; the containing string and its
  zero-based `literal_byte_offset` are retained (relative to that string).

String evidence is heuristic. It is not proof that the string is passed to
`dlsym()`, `dlvsym()` or `LoaderSymbol()`, and it does not prove that a
returned address is invoked. The separate runtime-evidence schema describes
reviewed instruction-level records; automatic string scanning never creates
confirmed runtime evidence.

The default consumer target is exactly **`nvidia_drv.so`**. EGL/GLX and other
support modules are recorded in the same manifest but never silently mixed
into the DDX result. A support module must be selected explicitly with
`--module MODULE`.

## Integrity, provenance and completeness

`consumer/verify.py` validates the canonical schema, rejects duplicate JSON
object keys, resolves each repository-relative module path beneath the supplied
corpus root, rejects unsafe paths and symlinks escaping that root, and
recomputes module SHA-256 and size. Recorded ELF identity/build IDs are checked
against the exact module bytes. The separate `producer/enrich.py` step can add
ELF identity and an explicitly present or absent build ID to a normalized
legacy manifest, but only after independently matching each module's recorded
SHA-256 and size.

Provenance, byte integrity and package completeness are distinct:

- Missing source package URL/hash is a provenance warning, not a byte-integrity
  failure. A recorded source-package hash is metadata; the verifier does not
  download or independently re-hash the runfile. Compare it with an independent
  vendor/distribution checksum before treating it as authenticated provenance.
- A missing `build_id` field means the note was not inspected; `build_id: null` means it was inspected and absent, and the verifier checks that absence against the exact module bytes.
- If `modules_expected` is null, effective package completeness is **unknown**,
  even if a legacy manifest says `complete: true`.
- A no-hit result with unknown/incomplete module evidence is
  `INDETERMINATE`, never a safe-to-unexport conclusion.

Default verification reports provenance/completeness warnings. Strict flags
promote them to a failure.

## Cross-version DDX surface report

After producer exports have been generated and their module bytes have passed
the canonical verifier, compare multiple versions of the DDX ABI surface:

```sh
python3 tests/report_ddx_surface.py --json \
    340.108.producer.json \
    390.157.producer.json \
    470.256.02.producer.json \
    550.142.producer.json \
    570.133.07.producer.json
```

The report compares undefined ELF imports and checks the union of imported
names against exact and embedded printable strings in each version. It
requires unique version identifiers, one selected DDX module per manifest,
a common architecture, and valid module SHA-256 values. It does not itself
verify module bytes; use it only on manifests whose modules have already
passed `consumer/verify.py`. String matches remain heuristic candidates,
not proof of runtime lookup or invocation.

## Dependencies

Python 3 and `jsonschema` are required by the adapter, verifier and tests.
The producer and runfile fetcher additionally use `jq`, `binutils`
(`readelf`/`nm`). The producer and runfile fetcher currently support `Linux-x86_64`,
`Linux-x86`, and `Linux-aarch64`; other architecture selectors are rejected.
`strings` (including one-character printable runs), `sha256sum`, `realpath`
and standard build utilities. `source.json` is optional; missing extraction
metadata stays explicitly unknown rather than being fabricated.
The explicit runfile fetch command also requires `curl`. It returns exit status 5
if any requested version fails to download/extract or contains no supported
X-server modules; a partially successful multi-version fetch is not reported
as complete success.

```sh
python3 -m pip install -r requirements.txt
```

## Commands

The explicit fetch command downloads NVIDIA runfiles and invokes their
shell stub with `--extract-only`; this does not install the driver, but it
does execute vendor-provided shell code. Use only runfiles obtained from a
trusted NVIDIA source or a separately verified cache. Manifest export itself
never downloads or executes runfiles:

```sh
# Optional explicit download/extraction, outside CI:
producer/fetch.sh 570.133.07

# Export all selected modules, or only the DDX:
NVIDIA_DEST="$PWD/_WORK_/nvidia" producer/manifest.sh 570.133.07
NVIDIA_DEST="$PWD/_WORK_/nvidia" producer/manifest.sh --module nvidia_drv.so 570.133.07

# Write a single-version manifest to stdout or a named file:
NVIDIA_DEST="$PWD/_WORK_/nvidia" producer/manifest.sh --stdout 570.133.07
NVIDIA_DEST="$PWD/_WORK_/nvidia" producer/manifest.sh --output /tmp/570.133.07.json 570.133.07
# --stdout/--output require exactly one version and do not update manifest_index.json.

# Normalize an archived Wormhole producer-v2 manifest:
producer/adapter.sh path/to/manifest.json normalized.json
# Enrich it from the exact module bytes, then verify the enriched manifest:
python3 producer/enrich.py normalized.json /path/to/corpus-root enriched.json
consumer/verify.py enriched.json /path/to/corpus-root
# Use --version-root only when the supplied corpus root is that version dir.

# Check DDX symbols (default module is nvidia_drv.so):
consumer/check.sh --corpus-root /path/to/corpus-root \
  --manifest path/to/normalized.json fbGetGCPrivateKey

# Make a positive hit fail a CI step; machine-readable output:
consumer/check.sh --fail-on-hit --json --corpus-root /path/to/corpus-root \
  --manifest path/to/normalized.json fbGetGCPrivateKey

# Add separately reviewed runtime evidence only from a trusted pinned source:
consumer/check.sh --json --runtime-evidence trusted-runtime-evidence.json \
  --runtime-evidence-sha256 REPLACE_WITH_TRUSTED_SHA256 \
  --corpus-root /path/to/corpus-root --manifest path/to/normalized.json \
  fbGetGCPrivateKey

# Run regression tests:
bash tests/test_check.sh
```

The runtime-evidence digest pin must come from protected, trusted configuration
outside an untrusted pull request. A record's `review.status: accepted` is a
human attestation, not a cryptographic reviewer identity. Malformed, rejected
or stale records are reported and ignored; if any are ignored, a no-hit result
is `INDETERMINATE`, not `NO_REFERENCE_DETECTED`.

### Exit statuses

- `0`: operation completed; no policy-triggered failure. Inspect the reported
  status (`PRESERVE_PENDING_REVIEW`, `INDETERMINATE` or
  `NO_REFERENCE_DETECTED`).
- `1`: symbol hit only when `--fail-on-hit` is enabled.
- `2`: invalid arguments or malformed/unsupported manifest.
- `3`: binary/filesystem integrity failure (missing module, resolved path or symlink
  escape, SHA/size/ELF identity mismatch).
- `4`: strict provenance or completeness requirement not met.
- `5`: I/O or extraction failure.

A clean result is not an unconditional ABI-safety proof. It is limited to the
selected module, versions, architecture and evidence classes in the supplied,
byte-verified manifests.

## Pinned corpus integration

The reusable `tests/verify_wormhole_corpus.sh` script validates the adapter
and canonical verifier against all five archived Wormhole versions. The private
end-to-end Actions workflow is hosted in `metux/wormhole-0` at
`.github/workflows/verify-nv-abi-check.yml`. It checks out this public tooling
repository at an immutable implementation commit and verifies the private
`nvidia/` subtree. It runs only from trusted Wormhole `master`, never from an
untrusted pull request; no private read token is exposed to this public
repository's PR workflows. The runner retains no artifacts and copies no
proprietary binaries into `nv-abi-check`.

An earlier complete private corpus run passed **37/37 module records** across
340.108, 390.157, 470.256.02, 550.142 and 570.133.07 using the adapter,
verifier and producer export. This PR updates the trusted corpus script to add
the separate byte-verified enrichment step between adapter and verifier, and
to assert ELF identity/build-ID metadata on both enriched manifests and fresh
producer exports. The updated 37-module path still requires a new private run.
Package-wide completeness remains unknown and source package SHA-256 is absent.

The script can also be run locally with `WORMHOLE_CORPUS_ROOT` pointing to a
Wormhole checkout. Update the tooling commit pin only as a reviewed change.

## Corpus status

The compatibility adapter supports the five archived producer manifests:
340.108, 390.157, 470.256.02, 550.142 and 570.133.07. Their 37 module blobs
have been independently re-read and SHA-256 verified in the separate Wormhole
corpus. The producer manifests do not record source package SHA-256 or expected
package module counts, so package-wide completeness remains unknown. The
proprietary binaries are not included here.

## License

GNU Affero General Public License, version 3 or (at your option) any later
version. See [LICENSE](LICENSE).
