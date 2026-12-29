#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 Enrico Weigelt, metux IT consult
#
# consumer/check.sh — Offline ABI review against text-only reference data.
# Never touches a blob. Takes candidate symbols + one or more manifest.json
# files (or a directory of manifests) and reports which candidates are
# referenced (link-import via undefined imports OR runtime string lookup) by
# any covered NVIDIA version.
#
# Two reference columns are kept SEPARATE:
#   LINK-IMPORT   — symbol is an undefined ELF import of a module
#   RUNTIME-LOOKUP— symbol appears as a string literal in a module
#                   (dlsym/LoaderSymbol); NOT proof of actual use, and a
#                   dynamically-built name evades this scan.
#
# Exit status: 0 = none of the candidates referenced anywhere (safe to unexport)
#              1 = at least one candidate referenced (inspect output — breakage risk)
#              2 = usage / no reference data
#
# CI: fail-closed — missing, incomplete or corrupt reference data => exit 2.

set -euo pipefail

DEST="${NVIDIA_DEST:-$PWD/_WORK_/nvidia}"
ARCH="${NVIDIA_ARCH:-Linux-x86_64}"

cands=(); refs=()
for a in "$@"; do
    if [ -f "$a" ] || [ -d "$a" ]; then refs+=("$a"); else cands+=("$a"); fi
done
[ "${#cands[@]}" -gt 0 ] || { echo "usage: consumer/check.sh [manifest...] SYM [SYM ...]   (or pipe names on stdin)" >&2; exit 2; }

# Gather reference manifest files.
manifests=()
if [ "${#refs[@]}" -gt 0 ]; then
    for r in "${refs[@]}"; do
        if [ -f "$r" ]; then manifests+=("$r");
        elif [ -d "$r" ]; then
            while IFS= read -r f; do [ -f "$f" ] && manifests+=("$f"); done \
                < <(find -L "$r" -name manifest.json -type f)
        fi
    done
else
    while IFS= read -r f; do [ -f "$f" ] && manifests+=("$f"); done \
        < <(find -L "$DEST/$ARCH" -name manifest.json -type f)
fi
[ "${#manifests[@]}" -gt 0 ] || { echo "no reference manifests found — run producer first" >&2; exit 2; }

# Validate each manifest parses and has required keys (fail-closed).
for f in "${manifests[@]}"; do
    jq -e '
        .format == "nvidia-abi-manifest" and
        (.driver_version | type == "string") and
        (.modules | type == "array")
    ' "$f" >/dev/null || { echo "corrupt or incomplete manifest: $f" >&2; exit 2; }
done

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
printf '%s\n' "${cands[@]}" | sort -u > "$tmp/cand"

declare -A ver_link ver_str ver_any
for f in "${manifests[@]}"; do
    ver="$(jq -r '.driver_version' "$f")"
    complete="$(jq -r '.completeness.complete // false' "$f")"
    [ "$complete" = "true" ] || { echo "incomplete reference data for $ver ($f) — fail-closed" >&2; exit 2; }

    link_file="$tmp/link.$ver"; str_file="$tmp/str.$ver"
    : > "$link_file"; : > "$str_file"

    # Flatten all modules' undefined_imports and string_candidates (no subshell
    # state needed — write to files directly).
    jq -r '[.modules[].undefined_imports[]] | unique | .[]' "$f" 2>/dev/null >> "$link_file" || true
    jq -r '[.modules[].string_candidates[]] | unique | .[]' "$f" 2>/dev/null >> "$str_file" || true

    sort -u "$link_file" -o "$link_file" 2>/dev/null || true
    sort -u "$str_file" -o "$str_file" 2>/dev/null || true

    if [ -s "$link_file" ]; then
        ver_link["$ver"]="$link_file"; ver_any["$ver"]=1
    fi
    if [ -s "$str_file" ]; then
        ver_str["$ver"]="$str_file"; ver_any["$ver"]=1
    fi
done

vers=($(printf '%s\n' "${!ver_any[@]}" | sort -V))

echo "checked versions: ${vers[*]:-(none)}"
echo
printf '%-46s %-26s %s\n' "SYMBOL" "LINK-IMPORT(ver)" "RUNTIME-LOOKUP(ver)"
printf '%-46s %-26s %s\n' "------" "----------------" "------------------"

hit=0
for s in "${cands[@]}"; do
    imp=""; dyn=""
    for v in "${vers[@]}"; do
        if [ -n "${ver_link[$v]:-}" ] && grep -Fxq "$s" "${ver_link[$v]}"; then imp="$imp${imp:+,}$v"; fi
        if [ -n "${ver_str[$v]:-}" ] && grep -Fxq "$s" "${ver_str[$v]}"; then dyn="$dyn${dyn:+,}$v"; fi
    done
    [ -n "$imp$dyn" ] && hit=1
    printf '%-46s %-26s %s\n' "$s" "${imp:--}" "${dyn:--}"
done

echo
if [ "$hit" = 1 ]; then
    echo "RESULT: BREAKAGE RISK — at least one candidate is referenced by a covered NVIDIA blob." >&2
    exit 1
else
    echo "RESULT: SAFE — none of the candidates are referenced by any covered NVIDIA blob."
    exit 0
fi
