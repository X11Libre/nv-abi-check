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
    report="$tmp/$version.verify.json"

    [[ -f "$source" ]] || { echo "missing Wormhole producer manifest: $source" >&2; exit 5; }
    python3 "$ROOT/producer/adapter.py" "$source" "$canonical"
    python3 "$ROOT/consumer/verify.py" --json "$canonical" "$CORPUS_ROOT" > "$report"
    python3 - "$report" "$canonical" "$version" "$expected" <<'PY'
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
if summary["effective_completeness"] != "unknown":
    raise SystemExit(f"{version}: expected unknown package completeness, got {summary['effective_completeness']!r}")
provenance = manifest.get("provenance", {})
if not provenance.get("source_url") or provenance.get("source_sha256"):
    raise SystemExit(f"{version}: expected source URL and explicitly absent package SHA-256")
print(f"{version}: {count} module(s) verified (SHA-256, size, ELF architecture); package completeness unknown; source package digest unavailable")
PY
    total=$((total + expected))
done

[[ "$total" -eq 37 ]] || { echo "expected 37 archived module records, checked $total" >&2; exit 5; }
echo "Wormhole corpus verification: $total/37 module records passed across ${#versions[@]} versions."
