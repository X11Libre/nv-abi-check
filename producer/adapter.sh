#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 Enrico Weigelt, metux IT consult
#
# producer/adapter.sh — Compatibility adapter for the five existing Wormhole
# producer manifests. Normalizes a Wormhole-format manifest into the canonical
# nvidia-abi-manifest shape so the offline consumer can ingest it without
# touching any blob.
#
# Wormhole producer layout (tool v2, described in m30186):
#   top-level: format, driver_version, architecture, extraction_date,
#              producer, source_url, extraction_method, modules[]
#   module:    module, size_bytes, sha256
#   (ABI extensions build_id / undefined_imports / string_candidates may be
#    absent — the adapter tolerates that and emits empty arrays.)
#
# Canonical output keeps the Wormhole top-level fields and adds:
#   modules[].build_id, modules[].undefined_imports[], modules[].string_candidates[]
#   provenance (source_url, source_sha256), completeness
#
# Usage:
#   producer/adapter.sh <wormhole-manifest.json> [out.json]
#   (default out: <input>.canonical.json)

set -euo pipefail

IN="${1:?usage: adapter.sh <wormhole-manifest.json> [out.json]}"
OUT="${2:-${IN%.json}.canonical.json}"
[ -f "$IN" ] || { echo "adapter: input not found: $IN" >&2; exit 2; }

jq '
  {
    format: "nvidia-abi-manifest",
    driver_version: .driver_version,
    architecture: .architecture,
    extraction_date: .extraction_date,
    producer: .producer,
    source_url: .source_url,
    source_sha256: (.source_sha256 // ""),
    extraction_method: (.extraction_method // "wormhole-git-blob"),
    modules: ([.modules[] | {
      module: .module,
      size_bytes: (.size_bytes // 0),
      sha256: .sha256,
      build_id: (.build_id // ""),
      undefined_imports: (.undefined_imports // []),
      string_candidates: (.string_candidates // [])
    }]),
    provenance: {
      source_url: .source_url,
      source_sha256: (.source_sha256 // "")
    },
    completeness: {
      modules_found: (.modules | length),
      modules_expected: null,
      complete: ((.modules | length) > 0)
    }
  }
' "$IN" > "$OUT"

echo "adapter: $IN -> $OUT ($(jq '.modules | length' "$OUT") module(s))"
