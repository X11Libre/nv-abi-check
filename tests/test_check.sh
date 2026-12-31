#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0

ok() { echo "PASS: $1"; pass=$((pass + 1)); }
bad() { echo "FAIL: $1" >&2; fail=$((fail + 1)); }
expect_rc() {
    local want=$1 name=$2
    shift 2
    local got=0
    "$@" >/dev/null 2>&1 || got=$?
    if [[ $got -eq $want ]]; then ok "$name"; else bad "$name (wanted $want, got $got)"; fi
}

# The adapter accepts only the exact archived Wormhole producer v2 format.
normalized=()
for version in 340.108 390.157 470.256.02 550.142 570.133.07; do
    input="$ROOT/tests/fixtures/wormhole-v2/$version.json"
    output="$TMP/$version.canonical.json"
    "$ROOT/producer/adapter.sh" "$input" "$output"
    raw="$TMP/$version.canonical.source.json"
    cmp "$input" "$raw"
    jq -e --arg version "$version" '
        .schema_version == 2 and .version == $version and
        .arch == "Linux-x86_64" and
        .completeness.modules_expected == null and .completeness.complete == null and
        (.modules | all(.[]; (.path | startswith("nvidia/"+$version+"/")) and
            has("sha256") and has("size_bytes") and
            (has("build_id") | not) and (has("undefined_imports") | not) and
            (has("string_candidates") | not) and (has("elf") | not))) and
        (.provenance.source_url | type == "string") and
        (.provenance.extraction_method | type == "string") and
        (.provenance | has("source_sha256") | not) and
        (has("source_url") | not) and (has("source_sha256") | not)
    ' "$output" >/dev/null || bad "canonical mapping for $version"
    normalized+=("$output")
done
ok "all five Wormhole producer manifests normalized without fabricated evidence"

"$ROOT/producer/adapter.sh" "$ROOT/tests/fixtures/wormhole-v2/340.108.json" "$TMP/version-root.json" --version-root
jq -e '.modules[0].path == "libGL.so.340.108"' "$TMP/version-root.json" >/dev/null && ok "explicit version-directory corpus root" || bad "version-root mapping"
expect_rc 2 "adapter rejects path traversal names" bash -c 'jq ".modules[0].module = \"../escape\"" "$1" > "$2"; "$3" "$2" "$4"' _ "$ROOT/tests/fixtures/wormhole-v2/340.108.json" "$TMP/unsafe.json" "$ROOT/producer/adapter.sh" "$TMP/unsafe-out.json"
expect_rc 2 "adapter rejects duplicate module names" bash -c 'jq ".modules += [.modules[0]]" "$1" > "$2"; "$3" "$2" "$4"' _ "$ROOT/tests/fixtures/wormhole-v2/340.108.json" "$TMP/duplicate.json" "$ROOT/producer/adapter.sh" "$TMP/duplicate-out.json"
ln -s "$TMP/adapter-target.json" "$TMP/adapter-output-link.json"
expect_rc 2 "adapter rejects symlinked output paths" "$ROOT/producer/adapter.sh" "$ROOT/tests/fixtures/wormhole-v2/340.108.json" "$TMP/adapter-output-link.json"
expect_rc 2 "adapter rejects unsupported producer identity" bash -c 'jq ".producer = \"other producer\"" "$1" > "$2"; "$3" "$2" "$4"' _ "$ROOT/tests/fixtures/wormhole-v2/340.108.json" "$TMP/unsupported.json" "$ROOT/producer/adapter.sh" "$TMP/unsupported-out.json"
python3 - "$ROOT/tests/fixtures/wormhole-v2/340.108.json" "$TMP/duplicate-key.json" <<'PY'
import re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
match = re.search(r'"driver_version"\s*:\s*"[^"]+"\s*,', raw)
if not match:
    raise SystemExit("fixture driver_version field not found")
raw = raw[:match.end()] + "\n  " + match.group(0) + raw[match.end():]
open(sys.argv[2], "w", encoding="utf-8").write(raw)
PY
set +e
"$ROOT/producer/adapter.sh" "$TMP/duplicate-key.json" "$TMP/duplicate-key-out.json" > "$TMP/duplicate-key.log" 2>&1
duplicate_key_rc=$?
set -e
if [[ $duplicate_key_rc -eq 2 ]] && grep -q "duplicate JSON object key" "$TMP/duplicate-key.log"; then
    ok "adapter rejects duplicate JSON object keys"
else
    bad "adapter duplicate JSON key rejection (rc=$duplicate_key_rc)"
fi

expect_rc 2 "fetcher rejects unsafe version path selectors" env NVIDIA_DEST="$TMP/unsafe-fetch" "$ROOT/producer/fetch.sh" ../escape
expect_rc 2 "fetcher rejects unsafe architecture selectors" env NVIDIA_ARCH=../escape NVIDIA_DEST="$TMP/unsafe-arch-fetch" "$ROOT/producer/fetch.sh" 999.991
CACHE_LINK="$TMP/cache-dir-link"
mkdir -p "$CACHE_LINK" "$TMP/real-cache"
ln -s "$TMP/real-cache" "$CACHE_LINK/cache"
expect_rc 2 "fetcher rejects symlinked cache directories" env NVIDIA_DEST="$CACHE_LINK" "$ROOT/producer/fetch.sh" 999.987

PROV_LINK="$TMP/provenance-link"
mkdir -p "$PROV_LINK/cache"
printf '#!/bin/sh\nexit 0\n' > "$PROV_LINK/cache/NVIDIA-Linux-x86_64-999.986.run"
ln -s "$TMP/other-provenance.json" "$PROV_LINK/cache/NVIDIA-Linux-x86_64-999.986.run.provenance.json"
expect_rc 2 "fetcher rejects symlinked provenance sidecars" env NVIDIA_DEST="$PROV_LINK" "$ROOT/producer/fetch.sh" 999.986
expect_rc 2 "producer rejects unsafe version path selectors" env NVIDIA_DEST="$TMP/unsafe-manifest" "$ROOT/producer/manifest.sh" ../escape
expect_rc 2 "producer rejects unsafe architecture selectors" env NVIDIA_ARCH=../escape NVIDIA_DEST="$TMP/unsafe-arch-manifest" "$ROOT/producer/manifest.sh" 999.991
expect_rc 2 "producer rejects unsupported architecture selectors" env NVIDIA_ARCH=Linux-riscv64 NVIDIA_DEST="$TMP/unsupported-arch-manifest" "$ROOT/producer/manifest.sh" 999.991

# A symlinked cached runfile must not be executed.
LINK_DEST="$TMP/symlink-cache"
mkdir -p "$LINK_DEST/cache"
printf '#!/bin/sh\ntouch "%s"\n' "$TMP/should-not-run" > "$TMP/untrusted-runfile"
ln -s "$TMP/untrusted-runfile" "$LINK_DEST/cache/NVIDIA-Linux-x86_64-999.990.run"
expect_rc 2 "fetcher rejects symlinked cached runfiles" env NVIDIA_DEST="$LINK_DEST" "$ROOT/producer/fetch.sh" 999.990
[[ ! -e "$TMP/should-not-run" ]] && ok "symlinked cached runfile was not executed" || bad "symlinked runfile execution"

python3 - "$ROOT/producer/fetch.sh" "$ROOT/tests/fixtures/wormhole-v2" <<'PY'
import fnmatch, json, pathlib, re, sys
source = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(r"MODULE_GLOBS=\(\s*(.*?)\s*\)", source, re.S)
if not match:
    raise SystemExit("MODULE_GLOBS array not found")
patterns = re.findall(r"'([^']+)'", match.group(1))
missing = []
for fixture in sorted(pathlib.Path(sys.argv[2]).glob("*.json")):
    document = json.loads(fixture.read_text(encoding="utf-8"))
    for entry in document["modules"]:
        if not any(fnmatch.fnmatchcase(entry["module"], pattern) for pattern in patterns):
            missing.append(f"{fixture.name}:{entry['module']}")
if missing:
    raise SystemExit("fetcher globs omit archived modules: " + ", ".join(missing))
print("PASS: fetcher globs cover every archived module basename")
PY
ok "fetcher module globs cover all five archived inventories"

# Build two synthetic ELF shared objects. No proprietary binaries are used.
CORPUS="$TMP/corpus"
VERSION_DIR="$CORPUS/Linux-x86_64/999.999"
mkdir -p "$VERSION_DIR"
cat > "$TMP/ddx.c" <<'C'
extern void ddx_import(void);
const char *exact_name = "exact_lookup";
const char *short_name = "q";
const char *embedded_name = "Unresolved symbol: embedded_lookup";
const char *both_name = "ddx_import";
void call_ddx(void) { ddx_import(); }
C
cat > "$TMP/support.c" <<'C'
extern void support_only_import(void);
const char *support_name = "support_only_lookup";
void call_support(void) { support_only_import(); }
C
gcc -shared -fPIC -Wl,--build-id=sha1 -o "$VERSION_DIR/nvidia_drv.so" "$TMP/ddx.c"
gcc -shared -fPIC -Wl,--build-id=sha1 -o "$VERSION_DIR/libglx.so" "$TMP/support.c"
touch "$VERSION_DIR/.extracted"
WRONG_MANIFEST="$TMP/wrong-arch-manifest"
WRONG_VERSION="$WRONG_MANIFEST/Linux-x86/999.985"
mkdir -p "$WRONG_VERSION"
cp "$VERSION_DIR/nvidia_drv.so" "$WRONG_VERSION/nvidia_drv.so"
touch "$WRONG_VERSION/.extracted"
expect_rc 3 "producer rejects ELF modules that do not match the selected architecture" env NVIDIA_ARCH=Linux-x86 NVIDIA_DEST="$WRONG_MANIFEST" "$ROOT/producer/manifest.sh" 999.985
jq -n --arg date "2026-12-29T00:00:00Z" '{
    source_url:"https://example.invalid/nvidia.run",
    extracted_at:$date
}' > "$VERSION_DIR/source.json"
NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" 999.999
MANIFEST="$VERSION_DIR/manifest.json"
# Large real-world string tables must not be passed through argv to jq.
LARGE_CORPUS="$TMP/large-corpus"
LARGE_VERSION="$LARGE_CORPUS/Linux-x86_64/999.101"
mkdir -p "$LARGE_VERSION"
python3 - "$TMP/large-string.c" <<'PY'
import sys
with open(sys.argv[1], "w", encoding="ascii") as stream:
    stream.write('const char large_string[] = "')
    stream.write("L" * 200000)
    stream.write('";\n')
PY
gcc -shared -fPIC -Wl,--build-id=sha1 -o "$LARGE_VERSION/nvidia_drv.so" "$TMP/large-string.c"
touch "$LARGE_VERSION/.extracted"
if ! NVIDIA_DEST="$LARGE_CORPUS" "$ROOT/producer/manifest.sh" --stdout 999.101 > "$TMP/large-manifest.json" 2> "$TMP/large-export.log"; then
    cat "$TMP/large-export.log" >&2
    bad "producer large-string export failed"
fi
jq -e 'any(.modules[0].dynamic_symbols[]; .name == "large_string" and .size == 200001)' "$TMP/large-manifest.json" >/dev/null &&
    ok "producer converts hexadecimal readelf symbol sizes" ||
    bad "producer hexadecimal dynamic-symbol size conversion"
jq -e 'any(.modules[0].string_candidates[]; length >= 200000)' "$TMP/large-manifest.json" >/dev/null &&
    ok "producer handles a 200 KiB printable string without argv overflow" ||
    bad "producer large-string table handling"
"$ROOT/consumer/verify.py" "$TMP/large-manifest.json" "$LARGE_CORPUS" >/dev/null 2>&1 &&
    ok "large-string producer manifest passes canonical verification" ||
    bad "large-string manifest verification"

OUTPUT_DIR="$TMP/manifest-output"
mkdir -p "$OUTPUT_DIR"
cp "$CORPUS/Linux-x86_64/manifest_index.json" "$TMP/index-before-output.json"
NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" --output "$OUTPUT_DIR/named.json" 999.999 > "$TMP/named-output.log" 2>&1
jq -e '.version == "999.999"' "$OUTPUT_DIR/named.json" >/dev/null && ok "producer writes a named manifest output" || bad "named manifest output"
NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" --stdout 999.999 > "$TMP/stdout.json" 2> "$TMP/stdout.log"
jq -es 'length == 1 and .[0].version == "999.999"' "$TMP/stdout.json" >/dev/null && ok "producer writes exactly one machine-readable manifest to stdout" || bad "stdout manifest output"
cmp "$TMP/index-before-output.json" "$CORPUS/Linux-x86_64/manifest_index.json" && ok "named/stdout modes leave the corpus index unchanged" || bad "output mode modified corpus index"
expect_rc 2 "producer rejects --output without a path" env NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" --output
expect_rc 2 "producer rejects conflicting stdout and file output modes" env NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" --stdout --output "$OUTPUT_DIR/conflict.json" 999.999
expect_rc 2 "producer requires one version for named output" env NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" --output "$OUTPUT_DIR/multiple.json" 999.999 999.100
ln -s "$TMP/output-target.json" "$OUTPUT_DIR/output-link.json"
expect_rc 3 "producer rejects symlinked named output paths" env NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" --output "$OUTPUT_DIR/output-link.json" 999.999
[[ ! -e "$TMP/output-target.json" ]] && ok "named output symlink target was not overwritten" || bad "named output symlink escape"
cp "$MANIFEST" "$TMP/manifest-backup.json"
rm "$MANIFEST"
ln -s "$TMP/manifest-target.json" "$MANIFEST"
expect_rc 3 "producer rejects symlinked manifest output paths" env NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" 999.999
[[ ! -e "$TMP/manifest-target.json" ]] && ok "manifest symlink target was not overwritten" || bad "manifest output symlink escape"
rm "$MANIFEST"
cp "$TMP/manifest-backup.json" "$MANIFEST"

INDEX="$CORPUS/Linux-x86_64/manifest_index.json"
mv "$INDEX" "$TMP/index-backup.json"
ln -s "$TMP/index-target.json" "$INDEX"
expect_rc 3 "producer rejects symlinked manifest-index output paths" env NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" 999.999
[[ ! -e "$TMP/index-target.json" ]] && ok "manifest-index symlink target was not overwritten" || bad "manifest-index output symlink escape"
rm "$INDEX"
mv "$TMP/index-backup.json" "$INDEX"
python3 - "$MANIFEST" "$TMP/duplicate-manifest.json" <<'PY'
import re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
match = re.search(r'"version"\s*:\s*"[^"]+"\s*,', raw)
if not match:
    raise SystemExit("manifest version field not found")
raw = raw[:match.end()] + "\n  " + match.group(0) + raw[match.end():]
open(sys.argv[2], "w", encoding="utf-8").write(raw)
PY
expect_rc 2 "verifier rejects duplicate JSON keys in canonical manifests" "$ROOT/consumer/verify.py" "$TMP/duplicate-manifest.json" "$CORPUS"
jq -e '.modules | all(.[]; (.dynamic_symbols | type == "array") and (.dynamic_symbols | length > 0))' "$MANIFEST" >/dev/null && ok "producer retains complete dynamic-symbol metadata" || bad "dynamic-symbol inventory"
jq -e '.modules | all(.[]; has("build_id"))' "$MANIFEST" >/dev/null && ok "producer records available ELF build IDs" || bad "build-id inventory"

# The legacy adapter does not invent ELF metadata; enrich it only after verifying exact module bytes.
LEGACY_NO_ELF="$TMP/legacy-no-elf.json"
ENRICHED="$TMP/enriched.json"
jq '(.modules[] |= del(.elf, .build_id))' "$MANIFEST" > "$LEGACY_NO_ELF"
python3 python3 "$ROOT/producer/enrich.py" "$LEGACY_NO_ELF" "$CORPUS" "$ENRICHED" > "$TMP/enrich.log"
jq -e '.modules | all(.[]; has("elf") and has("build_id") and .elf.class == "ELF64" and .elf.endianness == "little" and .elf.machine == "Advanced Micro Devices X86-64" and (.build_id | type == "string"))' "$ENRICHED" >/dev/null && ok "enricher records byte-verified ELF identity and build IDs" || bad "ELF metadata enrichment"
jq -e 'all(.modules[]; (has("elf") | not) and (has("build_id") | not))' "$LEGACY_NO_ELF" >/dev/null && ok "ELF enrichment leaves original manifest unchanged" || bad "enrichment modified source manifest"
"$ROOT/consumer/verify.py" "$ENRICHED" "$CORPUS" >/dev/null 2>&1 && ok "enriched legacy manifest passes canonical verification" || bad "enriched manifest verification"
jq '.modules[0].elf.class = "ELF32"' "$ENRICHED" > "$TMP/conflicting-elf.json"
expect_rc 3 "enricher rejects conflicting pre-recorded ELF identity" python3 "$ROOT/producer/enrich.py" "$TMP/conflicting-elf.json" "$CORPUS" "$TMP/conflict-output.json"

# A checked absence of a GNU build ID is distinct from metadata that was never inspected.
NO_BUILDID="$TMP/no-buildid-corpus"
NO_BUILDID_VERSION="$NO_BUILDID/Linux-x86_64/999.998"
mkdir -p "$NO_BUILDID_VERSION"
printf 'int no_build_id(void) { return 1; }\n' > "$TMP/no-buildid.c"
gcc -shared -fPIC -Wl,--build-id=none -o "$NO_BUILDID_VERSION/nvidia_drv.so" "$TMP/no-buildid.c"
touch "$NO_BUILDID_VERSION/.extracted"
NVIDIA_DEST="$NO_BUILDID" "$ROOT/producer/manifest.sh" 999.998 > "$TMP/no-buildid-export.log" 2>&1
jq -e '.modules[0].build_id == null' "$NO_BUILDID_VERSION/manifest.json" >/dev/null && ok "producer records a checked missing build ID as null" || bad "explicit missing build ID"
"$ROOT/consumer/verify.py" "$NO_BUILDID_VERSION/manifest.json" "$NO_BUILDID" >/dev/null 2>&1 && ok "verifier accepts an explicitly absent build ID" || bad "null build ID verification"
NO_BUILDID_LEGACY="$TMP/no-buildid-legacy.json"
NO_BUILDID_ENRICHED="$TMP/no-buildid-enriched.json"
jq '(.modules[] |= del(.elf, .build_id))' "$NO_BUILDID_VERSION/manifest.json" > "$NO_BUILDID_LEGACY"
python3 python3 "$ROOT/producer/enrich.py" "$NO_BUILDID_LEGACY" "$NO_BUILDID" "$NO_BUILDID_ENRICHED" > "$TMP/no-buildid-enrich.log"
jq -e '.modules[0] | has("elf") and has("build_id") and .build_id == null' "$NO_BUILDID_ENRICHED" >/dev/null && ok "enricher records inspected absence of GNU build ID as null" || bad "enricher null build ID"
"$ROOT/consumer/verify.py" "$NO_BUILDID_ENRICHED" "$NO_BUILDID" >/dev/null 2>&1 && ok "verifier accepts enriched explicit build-ID absence" || bad "enriched null build ID verification"

CORRUPT_ROOT="$TMP/enrich-corrupt"
mkdir -p "$CORRUPT_ROOT/Linux-x86_64/999.999"
cp "$VERSION_DIR"/*.so "$CORRUPT_ROOT/Linux-x86_64/999.999/"
printf x >> "$CORRUPT_ROOT/Linux-x86_64/999.999/nvidia_drv.so"
expect_rc 3 "enricher rejects module bytes that do not match the manifest SHA-256" python3 "$ROOT/producer/enrich.py" "$LEGACY_NO_ELF" "$CORRUPT_ROOT" "$TMP/corrupt-enriched.json"

jq -e '.modules[] | select(.path | endswith("nvidia_drv.so")) | (.string_candidates | index("q") != null)' "$MANIFEST" >/dev/null && ok "producer retains one-character printable strings" || bad "short string inventory"
jq -e '.provenance | has("extraction_method") | not' "$MANIFEST" >/dev/null && ok "producer does not invent an extraction method" || bad "extraction method provenance"

# Explicit producer module selection must keep support modules out of a DDX-only export.
DDX_ONLY="$TMP/ddx-only"
DDX_VERSION="$DDX_ONLY/Linux-x86_64/999.999"
mkdir -p "$DDX_VERSION"
cp "$VERSION_DIR"/*.so* "$DDX_VERSION/"
cp "$VERSION_DIR/source.json" "$DDX_VERSION/source.json"
touch "$DDX_VERSION/.extracted"
ln -s nvidia_drv.so "$DDX_VERSION/unselected-support-link.so"
NVIDIA_DEST="$DDX_ONLY" "$ROOT/producer/manifest.sh" --module nvidia_drv.so 999.999 > "$TMP/ddx-only.log" 2>&1
rm "$DDX_VERSION/unselected-support-link.so"
jq -e '(.modules | length == 1) and (.modules[0].path | endswith("nvidia_drv.so"))' "$DDX_VERSION/manifest.json" >/dev/null && ok "producer supports explicit DDX-only export" || bad "explicit producer module selection"
expect_rc 2 "producer rejects absent explicit module selector" env NVIDIA_DEST="$DDX_ONLY" "$ROOT/producer/manifest.sh" --module absent.so 999.999
expect_rc 5 "producer rejects explicitly requested versions without extraction markers" env NVIDIA_DEST="$DDX_ONLY" "$ROOT/producer/manifest.sh" 999.998
NO_MARKER="$TMP/no-marker"
mkdir -p "$NO_MARKER/Linux-x86_64/999.992"
expect_rc 5 "producer rejects automatic export with no extracted versions" env NVIDIA_DEST="$NO_MARKER" "$ROOT/producer/manifest.sh"

ln -s nvidia_drv.so "$VERSION_DIR/alias.so"
NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" 999.999 > "$TMP/symlink-export.log" 2>&1
jq -e '(.modules | length == 2)' "$MANIFEST" >/dev/null && ok "producer ignores symlink aliases and exports regular files only" || bad "producer symlink alias handling"
rm "$VERSION_DIR/alias.so"

# A second export must retain the first version in the generated index and
# leave unknown extraction time/provenance explicitly unknown.
SECOND_DIR="$CORPUS/Linux-x86_64/999.100"
mkdir -p "$SECOND_DIR"
cp "$VERSION_DIR/nvidia_drv.so" "$SECOND_DIR/nvidia_drv.so"
touch "$SECOND_DIR/.extracted"
NVIDIA_DEST="$CORPUS" "$ROOT/producer/manifest.sh" 999.100 > "$TMP/second-export.log" 2>&1
jq -e '[.[].version] | sort == ["999.100","999.999"]' "$CORPUS/Linux-x86_64/manifest_index.json" >/dev/null && ok "manifest index preserves previously exported versions" || bad "manifest index lost an existing version"
jq -e '.extracted_at == null and (.provenance | length == 0)' "$SECOND_DIR/manifest.json" >/dev/null && ok "missing source metadata remains unknown" || bad "unknown source metadata handling"

# Download/extraction failures must propagate as nonzero status, not a misleading success.
FAIL_BIN="$TMP/fail-bin"
FAIL_DEST="$TMP/fail-download"
mkdir -p "$FAIL_BIN"
cat > "$FAIL_BIN/curl" <<'CURL'
#!/bin/sh
exit 22
CURL
chmod +x "$FAIL_BIN/curl"
expect_rc 5 "fetcher reports download failures" env PATH="$FAIL_BIN:$PATH" NVIDIA_DEST="$FAIL_DEST" "$ROOT/producer/fetch.sh" 999.995

EXTRACT_DEST="$TMP/fail-extract"
mkdir -p "$EXTRACT_DEST/cache"
cat > "$EXTRACT_DEST/cache/NVIDIA-Linux-x86_64-999.994.run" <<'RUNFILE'
#!/bin/sh
exit 1
RUNFILE
expect_rc 5 "fetcher reports runfile extraction failures" env NVIDIA_DEST="$EXTRACT_DEST" "$ROOT/producer/fetch.sh" 999.994

EMPTY_DEST="$TMP/empty-extract"
mkdir -p "$EMPTY_DEST/cache"
cat > "$EMPTY_DEST/cache/NVIDIA-Linux-x86_64-999.993.run" <<'RUNFILE'
#!/bin/sh
exit 0
RUNFILE
expect_rc 5 "fetcher reports packages without supported X-server modules" env NVIDIA_DEST="$EMPTY_DEST" "$ROOT/producer/fetch.sh" 999.993

# The fetcher must refuse colliding basenames instead of overwriting one module.
FDEST="$TMP/fetch"
mkdir -p "$FDEST/cache"
printf '#!/bin/sh\nmkdir -p a b\ncp "%s/nvidia_drv.so" a/nvidia_drv.so\ncp "%s/nvidia_drv.so" b/nvidia_drv.so\n' "$VERSION_DIR" "$VERSION_DIR" > "$FDEST/cache/NVIDIA-Linux-x86_64-999.998.run"
set +e
NVIDIA_DEST="$FDEST" "$ROOT/producer/fetch.sh" 999.998 > "$TMP/fetch.log" 2>&1
fetch_rc=$?
set -e
if [[ $fetch_rc -ne 0 ]] && grep -q "duplicate extracted basename" "$TMP/fetch.log"; then
    ok "fetcher rejects colliding module basenames"
else
    bad "fetcher duplicate basename protection (rc=$fetch_rc)"
fi

# A pre-populated cache without provenance must not inherit the default NVIDIA URL.
PREFETCH="$TMP/preloaded"
mkdir -p "$PREFETCH/cache"
printf '#!/bin/sh\nmkdir -p usr/lib64/xorg/modules/drivers usr/lib64\ncp "%s/nvidia_drv.so" usr/lib64/xorg/modules/drivers/nvidia_drv.so\ncp "%s/libglx.so" usr/lib64/libGL.so.340.108\ncp "%s/libglx.so" usr/lib64/libnvidia-glcore.so.340.108\n' "$VERSION_DIR" "$VERSION_DIR" "$VERSION_DIR" > "$PREFETCH/cache/NVIDIA-Linux-x86_64-999.997.run"
NVIDIA_DEST="$PREFETCH" "$ROOT/producer/fetch.sh" 999.997 > "$TMP/preloaded.log" 2>&1
jq -e '.source_url == null and (.source_sha256 | test("^[0-9a-f]{64}$"))' "$PREFETCH/Linux-x86_64/999.997/source.json" >/dev/null && ok "unprovenanced cache does not acquire an invented source URL" || bad "cache provenance handling"
jq -e '.extraction_method == "runfile --extract-only"' "$PREFETCH/Linux-x86_64/999.997/source.json" >/dev/null && ok "fetcher records the actual extraction mode" || bad "extraction method metadata"
[[ -f "$PREFETCH/Linux-x86_64/999.997/nvidia_drv.so" ]] && ok "fetcher finds modules in nested package directories" || bad "recursive module discovery"
[[ -f "$PREFETCH/Linux-x86_64/999.997/libGL.so.340.108" && -f "$PREFETCH/Linux-x86_64/999.997/libnvidia-glcore.so.340.108" ]] && ok "fetcher includes legacy GL and GLCore modules" || bad "legacy module glob coverage"

SDEST="$TMP/symlink-fetch"
mkdir -p "$SDEST/cache"
printf '#!/bin/sh\nmkdir -p nested\ncp "%s/nvidia_drv.so" nested/nvidia_drv.so\nln -s nvidia_drv.so nested/libGL.so.1.7.0\n' "$VERSION_DIR" > "$SDEST/cache/NVIDIA-Linux-x86_64-999.996.run"
expect_rc 0 "fetcher ignores symlink aliases while extracting regular ELF files" env NVIDIA_DEST="$SDEST" "$ROOT/producer/fetch.sh" 999.996
[[ -f "$SDEST/Linux-x86_64/999.996/nvidia_drv.so" && ! -e "$SDEST/Linux-x86_64/999.996/libGL.so.1.7.0" ]] && ok "fetcher copies regular target but not symlink alias" || bad "fetcher symlink alias filtering"

WRONG_ARCH="$TMP/wrong-arch"
mkdir -p "$WRONG_ARCH/cache"
printf '#!/bin/sh\nmkdir -p nested\ncp "%s/nvidia_drv.so" nested/nvidia_drv.so\n' "$VERSION_DIR" > "$WRONG_ARCH/cache/NVIDIA-Linux-x86-999.988.run"
expect_rc 5 "fetcher excludes ELF modules from another architecture" env NVIDIA_ARCH=Linux-x86 NVIDIA_DEST="$WRONG_ARCH" "$ROOT/producer/fetch.sh" 999.988
[[ ! -e "$WRONG_ARCH/Linux-x86/999.988/nvidia_drv.so" ]] && ok "wrong-architecture module is not copied" || bad "fetcher architecture filtering"

# Validate generated canonical schema and byte integrity.
python3 - "$ROOT/schema/manifest.schema.json" "$MANIFEST" "${normalized[@]}" <<'PY'
import json, sys
from jsonschema import Draft202012Validator, FormatChecker
schema = json.load(open(sys.argv[1], encoding="utf-8"))
validator = Draft202012Validator(schema, format_checker=FormatChecker())
for path in sys.argv[2:]:
    data = json.load(open(path, encoding="utf-8"))
    errors = list(validator.iter_errors(data))
    if errors:
        raise SystemExit(f"{path}: " + "; ".join(error.message for error in errors))
print("PASS: canonical schema validates producer output and all adapter outputs")
PY
ok "canonical schema validation"

python3 - "$ROOT/schema/runtime-evidence.schema.json" <<'PY'
import copy, json, sys
from jsonschema import Draft202012Validator, FormatChecker
schema=json.load(open(sys.argv[1],encoding="utf-8"))
validator=Draft202012Validator(schema,format_checker=FormatChecker())
base={
    "format":"nvidia-abi-runtime-evidence","schema_version":1,
    "driver_version":"999.999","arch":"Linux-x86_64",
    "module":{"path":"nvidia_drv.so","sha256":"a"*64},
    "symbol":"sample_lookup","classification":"confirmed-runtime-lookup",
    "lookup":{"api":"LoaderSymbol","callsite_va":"0x1000","name_source_va":"0x2000","dataflow":"name pointer passed in RDI"},
    "analysis":{"method":"static-disassembly","reference":"synthetic fixture"},
    "review":{"status":"accepted","reviewer":"test","reviewed_at":"2026-12-29T00:00:00Z"}
}
assert validator.is_valid(base)
bad_lookup=copy.deepcopy(base)
bad_lookup["invocation"]={"callsite_va":"0x3000","dataflow":"returned pointer called"}
assert not validator.is_valid(bad_lookup)
missing_invocation=copy.deepcopy(base)
missing_invocation["classification"]="confirmed-runtime-invocation"
assert not validator.is_valid(missing_invocation)
invocation=copy.deepcopy(missing_invocation)
invocation["invocation"]={"callsite_va":"0x3000","dataflow":"returned pointer called"}
assert validator.is_valid(invocation)
print("PASS: runtime-evidence schema distinguishes lookup from invocation")
PY
ok "runtime-evidence classification contract"

python3 - "$MANIFEST" "$TMP/runtime-evidence.json" <<'PY'
import json, sys
manifest=json.load(open(sys.argv[1],encoding="utf-8"))
module=next(entry for entry in manifest["modules"] if entry["path"].endswith("nvidia_drv.so"))
base={
    "format":"nvidia-abi-runtime-evidence","schema_version":1,
    "driver_version":manifest["version"],"arch":manifest["arch"],
    "module":{"path":module["path"],"sha256":module["sha256"]},
    "symbol":"runtime_lookup","classification":"confirmed-runtime-lookup",
    "lookup":{"api":"LoaderSymbol","callsite_va":"0x1000","name_source_va":"0x2000","dataflow":"symbol-name pointer passed to LoaderSymbol"},
    "analysis":{"method":"static-disassembly","reference":"synthetic runtime-evidence test"},
    "review":{"status":"accepted","reviewer":"test","reviewed_at":"2026-12-29T00:00:00Z"}
}
invocation=json.loads(json.dumps(base))
invocation["symbol"]="runtime_call"
invocation["classification"]="confirmed-runtime-invocation"
invocation["invocation"]={"callsite_va":"0x3000","dataflow":"returned pointer reaches an indirect call"}
rejected=json.loads(json.dumps(base))
rejected["symbol"]="rejected_lookup"
rejected["review"]["status"]="rejected"
stale=json.loads(json.dumps(base))
stale["symbol"]="stale_lookup"
stale["module"]["sha256"]="0"*64
invalid={"format":"wrong"}
with open(sys.argv[2],"w",encoding="utf-8") as stream:
    json.dump([base,invocation,rejected,stale,invalid],stream,separators=(",",":"))
PY
RUNTIME_SHA=$(sha256sum "$TMP/runtime-evidence.json" | awk '{print $1}')
python3 - "$TMP/runtime-evidence.json" "$TMP/runtime-evidence-duplicate.json" <<'PY'
import sys
raw = open(sys.argv[1], encoding="utf-8").read()
needle = '"symbol":"runtime_lookup"'
if needle not in raw:
    raise SystemExit("runtime evidence symbol field not found")
raw = raw.replace(needle, needle + ',"symbol":"runtime_lookup"', 1)
open(sys.argv[2], "w", encoding="utf-8").write(raw)
PY
RUNTIME_DUP_SHA=$(sha256sum "$TMP/runtime-evidence-duplicate.json" | awk '{print $1}')
expect_rc 2 "consumer rejects duplicate JSON keys in runtime evidence" "$ROOT/consumer/check.sh" --runtime-evidence "$TMP/runtime-evidence-duplicate.json" --runtime-evidence-sha256 "$RUNTIME_DUP_SHA" --corpus-root "$CORPUS" --manifest "$MANIFEST" duplicate_symbol
"$ROOT/consumer/check.sh" --json --runtime-evidence "$TMP/runtime-evidence.json" --runtime-evidence-sha256 "$RUNTIME_SHA" --corpus-root "$CORPUS" --manifest "$MANIFEST" runtime_lookup runtime_call > "$TMP/runtime-check.json" 2> "$TMP/runtime-check.err"
python3 - "$TMP/runtime-check.json" <<'PY'
import json, sys
data=json.load(open(sys.argv[1],encoding="utf-8"))
lookup=next(row for row in data["results"] if row["symbol"]=="runtime_lookup")
invocation=next(row for row in data["results"] if row["symbol"]=="runtime_call")
assert len(lookup["confirmed_runtime_lookup"])==1
assert not lookup["confirmed_runtime_invocation"]
assert len(invocation["confirmed_runtime_invocation"])==1
assert not invocation["confirmed_runtime_lookup"]
assert data["status"]=="PRESERVE_PENDING_REVIEW"
print("PASS: accepted hash-pinned lookup and invocation evidence is consumed")
PY
ok "consumer accepts only matching reviewed runtime evidence"
expect_rc 1 "fail-on-hit treats confirmed runtime evidence as a positive hit" "$ROOT/consumer/check.sh" --fail-on-hit --runtime-evidence "$TMP/runtime-evidence.json" --runtime-evidence-sha256 "$RUNTIME_SHA" --corpus-root "$CORPUS" --manifest "$MANIFEST" runtime_lookup
jq '.completeness.modules_found = (.modules | length) | .completeness.modules_expected = (.modules | length) | .completeness.complete = true' "$MANIFEST" > "$TMP/complete-manifest.json"
"$ROOT/consumer/check.sh" --json --runtime-evidence "$TMP/runtime-evidence.json" --runtime-evidence-sha256 "$RUNTIME_SHA" --corpus-root "$CORPUS" --manifest "$TMP/complete-manifest.json" rejected_lookup > "$TMP/rejected-runtime.json" 2> "$TMP/rejected-runtime.err"
jq -e '.status == "INDETERMINATE"' "$TMP/rejected-runtime.json" >/dev/null && ok "ignored runtime evidence keeps no-hit status indeterminate" || bad "ignored runtime evidence no-hit status"
grep -q "review status is 'rejected'" "$TMP/runtime-check.err" && ok "consumer reports rejected sidecar records" || bad "rejected sidecar diagnostic"
grep -q "no selected manifest entry matches" "$TMP/runtime-check.err" && ok "consumer reports stale sidecar records" || bad "stale sidecar diagnostic"
grep -q "schema <root>" "$TMP/runtime-check.err" && ok "consumer reports malformed sidecar records" || bad "malformed sidecar diagnostic"
expect_rc 3 "consumer rejects runtime-evidence digest mismatch" "$ROOT/consumer/check.sh" --runtime-evidence "$TMP/runtime-evidence.json" --runtime-evidence-sha256 "$(printf '0%.0s' {1..64})" --corpus-root "$CORPUS" --manifest "$MANIFEST" runtime_lookup
expect_rc 2 "consumer requires a trusted runtime-evidence digest pin" "$ROOT/consumer/check.sh" --runtime-evidence "$TMP/runtime-evidence.json" --corpus-root "$CORPUS" --manifest "$MANIFEST" runtime_lookup

expect_rc 0 "manifest verification accepts unknown completeness with warnings" "$ROOT/consumer/verify.py" "$MANIFEST" "$CORPUS"
expect_rc 4 "strict completeness rejects unknown expected inventory" "$ROOT/consumer/verify.py" --strict-completeness "$MANIFEST" "$CORPUS"
expect_rc 4 "strict provenance rejects missing package digest" "$ROOT/consumer/verify.py" --strict-provenance "$MANIFEST" "$CORPUS"
jq '.source_url = "https://root.example.invalid/source.run" | .provenance.source_url = "https://nested.example.invalid/source.run"' "$MANIFEST" > "$TMP/provenance-conflict.json"
"$ROOT/consumer/verify.py" --json "$TMP/provenance-conflict.json" "$CORPUS" > "$TMP/provenance.json" 2>/dev/null
python3 - "$TMP/provenance.json" <<'PY'
import json, sys
report=json.load(open(sys.argv[1],encoding="utf-8"))["report"]
assert report["effective_provenance"]["source_url"]=="https://nested.example.invalid/source.run"
assert any("nested source_url takes precedence" in warning for warning in report["warnings"])
print("PASS: nested provenance takes precedence over root metadata")
PY
ok "nested provenance precedence"
jq '.source_url = "https://root.example.invalid/source.run" | .provenance.source_url = ""' "$MANIFEST" > "$TMP/provenance-empty.json"
"$ROOT/consumer/verify.py" --json "$TMP/provenance-empty.json" "$CORPUS" > "$TMP/provenance-empty.json.out" 2>/dev/null
python3 - "$TMP/provenance-empty.json.out" <<'PY'
import json, sys
report=json.load(open(sys.argv[1],encoding="utf-8"))["report"]
assert report["effective_provenance"]["source_url"]==""
assert any("source package URL is unavailable" in warning for warning in report["warnings"])
print("PASS: present-but-empty nested provenance does not fall back to root")
PY
ok "empty nested provenance is not masked by root fallback"

# DDX-only selection, exact matching, embedded matching, and independent classes.
expect_rc 0 "normal hit check is not a tool failure" "$ROOT/consumer/check.sh" --corpus-root "$CORPUS" --manifest "$MANIFEST" ddx_import
expect_rc 1 "explicit fail-on-hit returns 1" "$ROOT/consumer/check.sh" --fail-on-hit --corpus-root "$CORPUS" --manifest "$MANIFEST" ddx_import
expect_rc 0 "no hit with unknown completeness remains a normal indeterminate result" "$ROOT/consumer/check.sh" --corpus-root "$CORPUS" --manifest "$MANIFEST" absent_symbol
jq '.arch = "Linux-riscv64" | .completeness.modules_found = (.modules | length) | .completeness.modules_expected = (.modules | length) | .completeness.complete = true' "$MANIFEST" > "$TMP/unsupported-arch.json"
"$ROOT/consumer/check.sh" --json --corpus-root "$CORPUS" --manifest "$TMP/unsupported-arch.json" absent_arch_symbol > "$TMP/unsupported-arch-result.json" 2> "$TMP/unsupported-arch.err"
jq -e '.status == "INDETERMINATE"' "$TMP/unsupported-arch-result.json" >/dev/null && ok "unsupported ELF architecture keeps no-hit result indeterminate" || bad "unsupported architecture no-hit status"
expect_rc 4 "strict symbol check rejects unknown completeness" "$ROOT/consumer/check.sh" --strict-completeness --corpus-root "$CORPUS" --manifest "$MANIFEST" absent_symbol
expect_rc 0 "support-module-only symbol is excluded from default DDX check" "$ROOT/consumer/check.sh" --corpus-root "$CORPUS" --manifest "$MANIFEST" support_only_import
expect_rc 1 "support module is selectable explicitly" "$ROOT/consumer/check.sh" --fail-on-hit --module libglx.so --corpus-root "$CORPUS" --manifest "$MANIFEST" support_only_import

"$ROOT/consumer/check.sh" --json --corpus-root "$CORPUS" --manifest "$MANIFEST" ddx_import > "$TMP/import.json"
python3 - "$TMP/import.json" <<'PY'
import json, sys
data=json.load(open(sys.argv[1],encoding="utf-8"))
row=next(item for item in data["results"] if item["symbol"]=="ddx_import")
assert row["undefined_import"] is True
assert "ddx_import" in row["exact_string_candidates"]
print("PASS: import and exact-string evidence are both reported")
PY
ok "independent import and exact-string evidence"

"$ROOT/consumer/check.sh" --json --corpus-root "$CORPUS" --manifest "$MANIFEST" embedded_lookup > "$TMP/embedded.json"
python3 - "$TMP/embedded.json" <<'PY'
import json, sys
data=json.load(open(sys.argv[1],encoding="utf-8"))
row=next(item for item in data["results"] if item["symbol"]=="embedded_lookup")
match=row["embedded_string_candidates"][0]
assert match["literal"]=="Unresolved symbol: embedded_lookup"
assert match["literal_byte_offset"]==len("Unresolved symbol: ".encode())
assert not row["exact_string_candidates"]
print("PASS: embedded match preserves containing string and byte offset")
PY
ok "embedded string evidence and byte offset"

# Integrity and path-safety regressions.
jq '.modules[0].sha256 = "0000000000000000000000000000000000000000000000000000000000000000"' "$MANIFEST" > "$TMP/bad-hash.json"
expect_rc 3 "verifier rejects SHA-256 mismatch" "$ROOT/consumer/verify.py" "$TMP/bad-hash.json" "$CORPUS"
jq '.modules[0].size_bytes += 1' "$MANIFEST" > "$TMP/bad-size.json"
expect_rc 3 "verifier rejects byte-size mismatch" "$ROOT/consumer/verify.py" "$TMP/bad-size.json" "$CORPUS"
jq '.modules[0].build_id = "0000000000000000000000000000000000000000"' "$MANIFEST" > "$TMP/bad-build-id.json"
expect_rc 3 "verifier rejects build-ID mismatch" "$ROOT/consumer/verify.py" "$TMP/bad-build-id.json" "$CORPUS"
jq '.modules[0].elf.machine = "AArch64"' "$MANIFEST" > "$TMP/bad-elf-machine.json"
expect_rc 3 "verifier rejects recorded ELF identity mismatch" "$ROOT/consumer/verify.py" "$TMP/bad-elf-machine.json" "$CORPUS"
jq '.arch = "Linux-aarch64"' "$MANIFEST" > "$TMP/bad-arch.json"
expect_rc 3 "verifier rejects manifest architecture mismatch" "$ROOT/consumer/verify.py" "$TMP/bad-arch.json" "$CORPUS"
jq '.modules[0].path = "../escape"' "$MANIFEST" > "$TMP/traversal.json"
expect_rc 2 "schema rejects traversal path" "$ROOT/consumer/verify.py" "$TMP/traversal.json" "$CORPUS"
jq '.modules[1].path = .modules[0].path' "$MANIFEST" > "$TMP/duplicate-path.json"
expect_rc 3 "verifier rejects duplicate module paths" "$ROOT/consumer/verify.py" "$TMP/duplicate-path.json" "$CORPUS"
ln -s /etc/passwd "$VERSION_DIR/escape.so"
jq '.modules += [{path:"Linux-x86_64/999.999/escape.so",sha256:"0000000000000000000000000000000000000000000000000000000000000000"}] | .completeness.modules_found = 3' "$MANIFEST" > "$TMP/symlink-escape.json"
expect_rc 3 "verifier rejects symlinks escaping the corpus root" "$ROOT/consumer/verify.py" "$TMP/symlink-escape.json" "$CORPUS"
jq '.schema_version = 99' "$MANIFEST" > "$TMP/unsupported-schema.json"
expect_rc 2 "verifier rejects unsupported schema version" "$ROOT/consumer/verify.py" "$TMP/unsupported-schema.json" "$CORPUS"

# A legacy contradictory complete=true with no expected count remains unknown.
jq '.completeness.complete = true' "$MANIFEST" > "$TMP/legacy-contradiction.json"
expect_rc 0 "legacy complete=true cannot override unknown expected count" "$ROOT/consumer/verify.py" "$TMP/legacy-contradiction.json" "$CORPUS"

echo "results: $pass passed, $fail failed"
((fail == 0))
