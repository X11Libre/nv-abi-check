#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 Enrico Weigelt, metux IT consult
#
# producer/manifest.sh — Scan extracted NVIDIA modules and emit a text-only
# manifest.json per driver version, in the shared "nvidia-abi-tooling tool v2"
# producer layout (compatible with the Wormhole corpus interchange format):
#
#   top-level: format, driver_version, architecture, extraction_date,
#              producer, source_url, extraction_method, modules[]
#   module:    module, size_bytes, sha256
#
# ABI-relevant extensions (kept for the offline consumer):
#   module:    build_id, undefined_imports[], string_candidates[]
#   top-level: source_sha256, provenance, completeness
#
# Two ways a blob reaches a server symbol are tracked SEPARATELY:
#   1. link-import   — undefined dynamic symbol (visible to nm)
#   2. runtime lookup — dlsym()/LoaderSymbol(); symbol is only a string
#                      literal in the module (invisible to nm), caught via
#                      strings. A symbol built at runtime by concatenation
#                      evades this scan — documented blind spot.
#
# Output: $DEST/<arch>/<version>/manifest.json   (plus a consolidated
#         $DEST/<arch>/manifest_index.json across versions)
#
# Env: NVIDIA_ARCH, NVIDIA_DEST.
#
# Usage:
#   producer/manifest.sh [<version> ...]   # default: every extracted version

set -euo pipefail

ARCH="${NVIDIA_ARCH:-Linux-x86_64}"
DEST="${NVIDIA_DEST:-$PWD/_WORK_/nvidia}"
VERSION_DIR="$DEST/$ARCH"
EXTRACTION_METHOD="local-.run-extract"

mapfile -t versions < <(
    if [ "$#" -gt 0 ]; then printf '%s\n' "$@";
    else find -L "$VERSION_DIR" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' -printf '%f\n' | sort -V; fi
)
[ "${#versions[@]}" -gt 0 ] || { echo "no extracted versions under $VERSION_DIR — run producer/fetch.sh first" >&2; exit 2; }

: > "$VERSION_DIR/manifest_index.json"

for ver in "${versions[@]}"; do
    vdir="$VERSION_DIR/$ver"
    [ -f "$vdir/.extracted" ] || { echo "[$ver] not extracted, skipping" >&2; continue; }

    source_json="$vdir/source.json"
    source_url="$(jq -r '.source_url // empty' "$source_json" 2>/dev/null || true)"
    source_sha256="$(jq -r '.source_sha256 // empty' "$source_json" 2>/dev/null || true)"
    extracted_at="$(jq -r '.extracted_at // empty' "$source_json" 2>/dev/null || true)"
    [ -n "$extracted_at" ] || extracted_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    tmp="$(mktemp -d)"
    modules_json="["
    first=1
    found=0
    for m in "$vdir"/*.so*; do
        [ -e "$m" ] || continue
        found=$((found + 1))
        bn="$(basename "$m")"
        sha="$(sha256sum "$m" | awk '{print $1}')"
        size="$(stat -c %s "$m" 2>/dev/null || stat -f %z "$m" 2>/dev/null || echo 0)"
        build_id="$(readelf -n "$m" 2>/dev/null | awk '/Build ID/{print $NF; exit}')"
        [ -n "$build_id" ] || build_id=""

        und_file="$tmp/und.$bn"; str_file="$tmp/str.$bn"
        : > "$und_file"; : > "$str_file"
        nm -D --undefined-only "$m" 2>/dev/null | awk '{print $NF}' > "$und_file" || true
        strings -a "$m" 2>/dev/null > "$str_file" || true

        und_json="$(jq -Rs 'split("\n") | map(select(length>0)) | sort | unique' "$und_file")"
        str_json="$(jq -Rs 'split("\n") | map(select(length>0)) | sort | unique' "$str_file")"

        if [ "$first" = 1 ]; then first=0; else modules_json+=","; fi
        modules_json+=$(printf '%s' '
{
  "module": "'"$bn"'",
  "size_bytes": '"$size"',
  "sha256": "'"$sha"'",
  "build_id": "'"$build_id"'",
  "undefined_imports": '"$und_json"',
  "string_candidates": '"$str_json"'
}'
        )
    done
    modules_json+="]"

    manifest="$(printf '%s' '
{
  "format": "nvidia-abi-manifest",
  "driver_version": "'"$ver"'",
  "architecture": "'"$ARCH"'",
  "extraction_date": "'"$extracted_at"'",
  "producer": "nvidia-abi-tooling producer v1",
  "source_url": "'"$source_url"'",
  "source_sha256": "'"$source_sha256"'",
  "extraction_method": "'"$EXTRACTION_METHOD"'",
  "modules": '"$modules_json"',
  "provenance": {
    "source_url": "'"$source_url"'",
    "source_sha256": "'"$source_sha256"'"
  },
  "completeness": {
    "modules_found": '"$found"',
    "modules_expected": null,
    "complete": '"$([ "$found" -gt 0 ] && echo true || echo false)"'
  }
}' | jq .)"
    echo "$manifest" > "$vdir/manifest.json"

    echo "$ver" >> "$VERSION_DIR/manifest_index.json"
    echo "[$ver] manifest -> $vdir/manifest.json ($found module(s))"
    rm -rf "$tmp"
done

# Consolidated index (dedup + sort)
mapfile -t index_vers < <(sort -u "$VERSION_DIR/manifest_index.json")
index_json="["
first=1
for v in "${index_vers[@]}"; do
    [ -f "$VERSION_DIR/$v/manifest.json" ] || continue
    if [ "$first" = 1 ]; then first=0; else index_json+=","; fi
    index_json+=$(printf '{"driver_version": "%s", "path": "%s/%s/manifest.json"}' "$v" "$ARCH" "$v")
done
index_json+="]"
echo "$index_json" | jq . > "$VERSION_DIR/manifest_index.json"
echo "index -> $VERSION_DIR/manifest_index.json"
