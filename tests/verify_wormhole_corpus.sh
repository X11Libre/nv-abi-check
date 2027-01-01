#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors
#
# Verify the canonical adapter/verifier against a pinned external Wormhole corpus.
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
CORPUS_ROOT=${WORMHOLE_CORPUS_ROOT:-}
if [[ -z "$CORPUS_ROOT" || ! -d "$CORPUS_ROOT/nvidia" ]]; then
    echo "WORMHOLE_CORPUS_ROOT must name a checkout containing nvidia/<version>/" >&2
    exit 2
fi
CORPUS_ROOT=$(realpath -e "$CORPUS_ROOT")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

versions=(340.108 390.157 470.256.02 550.142 570.133.07)
expected_counts=(4 8 7 8 10)
total=0

for i in "${!versions[@]}"; do
    version=${versions[$i]}
    expected=${expected_counts[$i]}
    source="$CORPUS_ROOT/nvidia/$version/manifest.json"
    canonical="$tmp/$version.canonical.json"
    enriched="$tmp/$version.enriched.json"
    report="$tmp/$version.verify.json"

    [[ -f "$source" ]] || { echo "missing Wormhole producer manifest: $source" >&2; exit 5; }
    python3 "$ROOT/producer/adapter.py" "$source" "$canonical"
    python3 "$ROOT/producer/enrich.py" "$canonical" "$CORPUS_ROOT" "$enriched"
    python3 "$ROOT/consumer/verify.py" --json "$enriched" "$CORPUS_ROOT" > "$report"
    python3 - "$report" "$enriched" "$version" "$expected" <<'PY'
import json
import sys
from pathlib import Path

report_path, manifest_path, version, expected_text = sys.argv[1:]
expected = int(expected_text)
with Path(report_path).open(encoding="utf-8") as stream:
    result = json.load(stream)
with Path(manifest_path).open(encoding="utf-8") as stream:
    manifest = json.load(stream)
summary = result["report"]
count = len(manifest["modules"])
if manifest["version"] != version:
    raise SystemExit(f"{version}: adapter emitted version {manifest['version']!r}")
if count != expected or summary["modules_verified"] != expected:
    raise SystemExit(f"{version}: expected {expected} modules, adapter/verifier found {count}/{summary['modules_verified']}")
if summary["code"] != 0 or summary["errors"]:
    raise SystemExit(f"{version}: verifier errors: {summary['errors']}")
if not summary["elf_architecture_verified"]:
    raise SystemExit(f"{version}: ELF architecture was not verified")
if not all("elf" in module and "build_id" in module for module in manifest["modules"]):
    raise SystemExit(f"{version}: enrichment omitted checked ELF identity/build-ID metadata")
if any("ELF identity metadata unavailable" in warning or "build ID was not inspected" in warning
       for warning in summary["warnings"]):
    raise SystemExit(f"{version}: verifier still reports uninspected ELF metadata")
if summary["effective_completeness"] != "unknown":
    raise SystemExit(f"{version}: expected unknown package completeness, got {summary['effective_completeness']!r}")
provenance = manifest.get("provenance", {})
if not provenance.get("source_url") or provenance.get("source_sha256"):
    raise SystemExit(f"{version}: expected source URL and explicitly absent package SHA-256")
print(f"{version}: {count} module(s) byte-verified and enriched (ELF identity/build ID); package completeness unknown; source package digest unavailable")
PY
    total=$((total + expected))
done

[[ "$total" -eq 37 ]] || { echo "expected 37 archived module records, checked $total" >&2; exit 5; }
echo "Wormhole corpus verification: $total/37 module records passed across ${#versions[@]} versions."


# Exercise the real producer against every archived private module, not only
# the synthetic ELF fixtures used by the public regression suite.
producer_root="$tmp/producer-corpus"
producer_arch_root="$producer_root/Linux-x86_64"
mkdir -p "$producer_arch_root"

for i in "${!versions[@]}"; do
    version=${versions[$i]}
    source_dir="$CORPUS_ROOT/nvidia/$version"
    source_manifest="$source_dir/manifest.json"
    staged_dir="$producer_arch_root/$version"
    mkdir -p "$staged_dir"
    : > "$staged_dir/.extracted"

    mapfile -t manifest_modules < <(jq -r '.modules[].module' "$source_manifest" | sort)
    mapfile -t actual_modules < <(find "$source_dir" -mindepth 1 -maxdepth 1 -type f -name '*.so*' -printf '%f\n' | sort)
    [[ "${#manifest_modules[@]}" -eq "${#actual_modules[@]}" ]] || {
        echo "$version: source manifest lists ${#manifest_modules[@]} modules, directory contains ${#actual_modules[@]} regular .so* files" >&2
        exit 5
    }
    diff -u <(printf '%s\n' "${manifest_modules[@]}") <(printf '%s\n' "${actual_modules[@]}") || {
        echo "$version: source manifest inventory differs from archived module files" >&2
        exit 5
    }
    for module in "${manifest_modules[@]}"; do
        source_module="$source_dir/$module"
        [[ -f "$source_module" && ! -L "$source_module" ]] || {
            echo "$version: expected regular module file missing: $source_module" >&2
            exit 5
        }
        cp -- "$source_module" "$staged_dir/$module"
    done
done

producer_total=0
for i in "${!versions[@]}"; do
    version=${versions[$i]}
    expected=${expected_counts[$i]}
    generated="$tmp/$version.producer.json"
    report="$tmp/$version.producer.verify.json"
    source_manifest="$CORPUS_ROOT/nvidia/$version/manifest.json"

    NVIDIA_ARCH=Linux-x86_64 NVIDIA_DEST="$producer_root" NVIDIA_CORPUS_ROOT="$producer_root" \
        bash "$ROOT/producer/manifest.sh" --stdout "$version" > "$generated"
    python3 "$ROOT/consumer/verify.py" --json "$generated" "$producer_root" > "$report"
    python3 - "$report" "$generated" "$source_manifest" "$version" "$expected" <<'PY'
import json
import sys
from pathlib import Path

report_path, generated_path, source_path, version, expected_text = sys.argv[1:]
expected = int(expected_text)
with Path(report_path).open(encoding="utf-8") as stream:
    report = json.load(stream)["report"]
with Path(generated_path).open(encoding="utf-8") as stream:
    generated = json.load(stream)
with Path(source_path).open(encoding="utf-8") as stream:
    source = json.load(stream)
if report["code"] != 0 or report["errors"]:
    raise SystemExit(f"{version}: generated manifest verification failed: {report['errors']}")
if report["modules_verified"] != expected or len(generated["modules"]) != expected:
    raise SystemExit(f"{version}: expected {expected} exported modules, got {len(generated['modules'])}/{report['modules_verified']}")
if not report["elf_architecture_verified"]:
    raise SystemExit(f"{version}: producer output ELF architecture was not verified")
if not all("elf" in module and "build_id" in module for module in generated["modules"]):
    raise SystemExit(f"{version}: producer omitted checked ELF identity/build-ID metadata")
if report["effective_completeness"] != "unknown":
    raise SystemExit(f"{version}: package completeness must remain unknown")
source_modules = {item["module"]: (item["sha256"], item["size_bytes"]) for item in source["modules"]}
generated_modules = {
    Path(item["path"]).name: (item["sha256"], item["size_bytes"])
    for item in generated["modules"]
}
if generated_modules != source_modules:
    raise SystemExit(f"{version}: producer module names, hashes or sizes differ from the source inventory")
print(f"{version}: producer exported and verifier rechecked {expected} real modules; source hashes/sizes match; completeness unknown")
PY
    producer_total=$((producer_total + expected))
done

[[ "$producer_total" -eq 37 ]] || { echo "expected 37 producer-exported module records, checked $producer_total" >&2; exit 5; }
echo "Wormhole producer export: $producer_total/37 real module records passed across ${#versions[@]} versions."

# Compare the complete nvidia_drv.so import surfaces and test every imported
# name from any generation against exact/embedded strings in every generation.
# String hits remain candidates, never confirmed runtime lookups.
python3 "$ROOT/tests/report_ddx_surface.py" \
    "$tmp/340.108.producer.json" \
    "$tmp/390.157.producer.json" \
    "$tmp/470.256.02.producer.json" \
    "$tmp/550.142.producer.json" \
    "$tmp/570.133.07.producer.json"

