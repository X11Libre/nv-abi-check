#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 Enrico Weigelt, metux IT consult
#
# producer/fetch.sh — Download NVIDIA driver .run installers and extract ONLY
# the X-server-loadable modules. Nothing is installed. Runs outside CI with
# access to local blobs; never commits or redistributes binaries.
#
# Output layout (gitignored, under DEST):
#   $DEST/<arch>/<version>/          extracted *.so* modules + .extracted marker
#   $DEST/<arch>/<version>/source.json  provenance for this version
#   $DEST/cache/                     downloaded .run installers (prunable)
#
# Env overrides: NVIDIA_ARCH (Linux-x86_64), NVIDIA_BASE, NVIDIA_DEST.
#
# Usage:
#   producer/fetch.sh [version ...]   # default: 340.108 390.157 470.256.02 550.142 570.133.07

set -euo pipefail

ARCH="${NVIDIA_ARCH:-Linux-x86_64}"
BASE="${NVIDIA_BASE:-https://us.download.nvidia.com/XFree86}"
DEST="${NVIDIA_DEST:-$PWD/_WORK_/nvidia}"
DEFAULT_VERSIONS=(340.108 390.157 470.256.02 550.142 570.133.07)

MODULE_GLOBS=(
  'nvidia_drv.so*' 'libglxserver_nvidia.so*' 'libglx.so*'
  'libEGL_nvidia.so*' 'libGLX_nvidia.so*'
  'libnvidia-egl-gbm.so*' 'libnvidia-egl-wayland.so*'
  'libnvidia-egl-xcb.so*' 'libnvidia-egl-xlib.so*'
)

versions=("$@")
[ "${#versions[@]}" -gt 0 ] || versions=("${DEFAULT_VERSIONS[@]}")

mkdir -p "$DEST/cache"
for ver in "${versions[@]}"; do
    run="NVIDIA-$ARCH-$ver.run"
    url="$BASE/$ARCH/$ver/$run"
    cache="$DEST/cache/$run"
    out="$DEST/$ARCH/$ver"

    if [ -f "$out/.extracted" ]; then
        echo "[$ver] already extracted -> $out"
        continue
    fi

    if [ ! -f "$cache" ]; then
        echo "[$ver] downloading $url"
        if ! curl -fSL --retry 3 --max-time 300 -o "$cache.part" "$url"; then
            echo "[$ver] download FAILED — skipping" >&2
            rm -f "$cache.part"; continue
        fi
        mv "$cache.part" "$cache"
    else
        echo "[$ver] using cached installer"
    fi

    source_sha256="$(sha256sum "$cache" | awk '{print $1}')"

    rm -rf "$out"; mkdir -p "$out"
    extract="$(mktemp -d)"
    echo "[$ver] extracting modules (no install)..."
    if ! ( cd "$extract" && sh "$cache" --extract-only >/dev/null 2>&1 ); then
        echo "[$ver] extraction failed" >&2; rm -rf "$extract"; continue
    fi

    n=0
    while IFS= read -r m; do
        cp -a "$m" "$out/"; n=$((n + 1))
    done < <(find "$extract" -maxdepth 2 -type f \( $(printf -- '-name %s -o ' "${MODULE_GLOBS[@]}" | sed 's/ -o $//') \) 2>/dev/null)
    while IFS= read -r j; do
        cp -a "$j" "$out/"; n=$((n + 1))
    done < <(find "$extract" -maxdepth 3 -type f -name '*_nvidia*.json' 2>/dev/null)
    rm -rf "$extract"

    cat > "$out/source.json" <<EOF
{
  "format": "nvidia-abi-source",
  "version": "$ver",
  "arch": "$ARCH",
  "source_url": "$url",
  "source_sha256": "$source_sha256",
  "extracted_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "modules_found": $n
}
EOF

    if [ "$n" -gt 0 ]; then
        touch "$out/.extracted"
        echo "[$ver] extracted $n module(s) -> $out"
        [ "${NVIDIA_PRUNE_CACHE:-0}" = 1 ] && rm -f "$cache"
    else
        echo "[$ver] WARNING: no X-server modules found in archive" >&2
    fi
done
echo "done. nvidia server modules under: $DEST/<arch>/<version>/"
