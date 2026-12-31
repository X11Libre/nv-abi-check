#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors
#
# Download and extract NVIDIA runfiles without installing them. Proprietary
# binaries remain local and must never be committed or redistributed.

set -euo pipefail
ARCH="${NVIDIA_ARCH:-Linux-x86_64}"
[[ "$ARCH" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || { echo "unsafe architecture selector: $ARCH" >&2; exit 2; }
case "$ARCH" in
    Linux-x86_64) EXPECTED_CLASS=ELF64; EXPECTED_MACHINE="X86-64"; EXPECTED_ENDIAN="little" ;;
    Linux-x86) EXPECTED_CLASS=ELF32; EXPECTED_MACHINE=80386; EXPECTED_ENDIAN="little" ;;
    Linux-aarch64) EXPECTED_CLASS=ELF64; EXPECTED_MACHINE=AArch64; EXPECTED_ENDIAN="little" ;;
    *) echo "unsupported architecture selector: $ARCH" >&2; exit 2 ;;
esac
BASE="${NVIDIA_BASE:-https://download.nvidia.com/XFree86}"
command -v readelf >/dev/null || { echo "readelf (binutils) is required" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 2; }
DEST="${NVIDIA_DEST:-$PWD/_WORK_/nvidia}"
DEFAULT_VERSIONS=(340.108 390.157 470.256.02 550.142 570.133.07)
MODULE_GLOBS=(
  'nvidia_drv.so*' 'libglxserver_nvidia.so*' 'libglx.so*'
  'libGL.so*' 'libnvidia-glcore.so*'
  'libEGL_nvidia.so*' 'libGLX_nvidia.so*'
  'libnvidia-egl-gbm.so*' 'libnvidia-egl-wayland.so*'
  'libnvidia-egl-xcb.so*' 'libnvidia-egl-xlib.so*'
)
versions=("$@")
failed=0
(("${#versions[@]}" > 0)) || versions=("${DEFAULT_VERSIONS[@]}")
for ver in "${versions[@]}"; do
    [[ "$ver" =~ ^[0-9]+(\.[0-9]+)+$ ]] || { echo "unsafe driver version: $ver" >&2; exit 2; }
done
[[ ! -L "$DEST/cache" ]] || { echo "runfile cache directory is a symlink: $DEST/cache" >&2; exit 2; }
mkdir -p "$DEST/cache"

module_matches_arch() {
    local module=$1 header class machine data
    if ! header=$(readelf -h "$module" 2>/dev/null); then
        echo "not a valid ELF module: $module" >&2
        return 2
    fi
    class=$(awk -F: '/Class:/{gsub(/^[[:space:]]+/, "", $2); print $2}' <<< "$header")
    machine=$(awk -F: '/Machine:/{sub(/^[[:space:]]+/, "", $2); print $2}' <<< "$header")
    data=$(awk -F: '/Data:/{sub(/^[[:space:]]+/, "", $2); print $2}' <<< "$header")
    if [[ -z "$class" || -z "$machine" || -z "$data" ]]; then
        echo "incomplete ELF header: $module" >&2
        return 2
    fi
    if [[ "$class" != "$EXPECTED_CLASS" || "$machine" != *"$EXPECTED_MACHINE"* || "$data" != *"$EXPECTED_ENDIAN endian"* ]]; then
        echo "[$ver] skipping foreign-architecture module $module ($class / $machine / $data)" >&2
        return 1
    fi
    return 0
}

copy_unique() {
    local src=$1 target_dir=$2 name
    name=$(basename "$src")
    [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || {
        echo "unsafe module basename '$name'; refusing extraction" >&2
        return 2
    }
    [[ ! -L "$src" ]] || {
        echo "symlink module candidate '$src'; refusing ambiguous extraction" >&2
        return 2
    }
    [[ -f "$src" ]] || {
        echo "non-regular module candidate '$src'; refusing extraction" >&2
        return 2
    }
    [[ ! -e "$target_dir/$name" ]] || {
        echo "duplicate extracted basename '$name'; refusing overwrite" >&2
        return 2
    }
    cp -- "$src" "$target_dir/$name"
}

for ver in "${versions[@]}"; do
    run="NVIDIA-$ARCH-$ver.run"
    url="$BASE/$ARCH/$ver/$run"
    cache="$DEST/cache/$run"
    out="$DEST/$ARCH/$ver"
    [[ -f "$out/.extracted" ]] && { echo "[$ver] already extracted -> $out"; continue; }

    [[ ! -L "$cache" ]] || { echo "cached runfile is a symlink: $cache" >&2; exit 2; }
    [[ ! -L "$cache.provenance.json" ]] || { echo "runfile provenance sidecar is a symlink: $cache.provenance.json" >&2; exit 2; }
    [[ ! -e "$cache" || -f "$cache" ]] || { echo "cached runfile is not a regular file: $cache" >&2; exit 2; }
    [[ ! -L "$cache.part" ]] || { echo "partial runfile path is a symlink: $cache.part" >&2; exit 2; }
    downloaded=0
    if [[ ! -f "$cache" ]]; then
        echo "[$ver] downloading $url"
        if ! curl -fSL --retry 3 --max-time 300 -o "$cache.part" "$url"; then
            echo "[$ver] download FAILED" >&2
            rm -f "$cache.part"
            failed=1
            continue
        fi
        mv "$cache.part" "$cache"
        downloaded=1
    fi
    source_sha256=$(sha256sum "$cache" | awk '{print $1}')
    source_url=""
    if [[ "$downloaded" == 1 ]]; then
        source_url=$url
        jq -n --arg source_url "$source_url" --arg source_sha256 "$source_sha256" \
            '{source_url:$source_url,source_sha256:$source_sha256}' > "$cache.provenance.json"
    elif [[ -f "$cache.provenance.json" ]]; then
        recorded_sha=$(jq -r '.source_sha256 // empty' "$cache.provenance.json")
        recorded_url=$(jq -r '.source_url // empty' "$cache.provenance.json")
        if [[ "$recorded_sha" == "$source_sha256" && -n "$recorded_url" ]]; then
            source_url=$recorded_url
        else
            echo "[$ver] cached provenance does not match package bytes; URL provenance ignored" >&2
        fi
    fi
    rm -rf "$out"
    mkdir -p "$out"
    extract=$(mktemp -d)
    echo "[$ver] extracting modules (no install)..."
    if ! (cd "$extract" && sh "$cache" --extract-only >/dev/null 2>&1); then
        echo "[$ver] extraction failed" >&2
        rm -rf "$extract" "$out"
        failed=1
        continue
    fi

    n=0
    find_args=("$extract" -type f '(')
    first=1
    for glob in "${MODULE_GLOBS[@]}"; do
        ((first)) || find_args+=(-o)
        first=0
        find_args+=(-name "$glob")
    done
    find_args+=(')' -print0)
    module_list="$extract/.nv-abi-module-list"
    if ! find "${find_args[@]}" > "$module_list"; then
        echo "[$ver] module discovery failed" >&2
        rm -rf "$extract" "$out"
        failed=1
        continue
    fi
    while IFS= read -r -d '' module_path; do
        if module_matches_arch "$module_path"; then
            :
        else
            match_rc=$?
            if ((match_rc == 1)); then
                continue
            fi
            rm -rf "$extract" "$out"
            exit 3
        fi
        if ! copy_unique "$module_path" "$out"; then
            rm -rf "$extract" "$out"
            exit 3
        fi
        n=$((n + 1))
    done < "$module_list"

    mkdir -p "$out/metadata"
    metadata_list="$extract/.nv-abi-metadata-list"
    if ! find "$extract" -type f -name '*_nvidia*.json' -print0 > "$metadata_list"; then
        echo "[$ver] metadata discovery failed" >&2
        rm -rf "$extract" "$out"
        failed=1
        continue
    fi
    while IFS= read -r -d '' metadata_path; do
        if ! copy_unique "$metadata_path" "$out/metadata"; then
            rm -rf "$extract" "$out"
            exit 3
        fi
    done < "$metadata_list"
    rm -rf "$extract"

    jq -n --arg version "$ver" --arg arch "$ARCH" --arg url "$source_url" \
        --arg sha256 "$source_sha256" --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --argjson modules_found "$n" \
        '{format:"nvidia-abi-source",version:$version,arch:$arch,extraction_method:"runfile --extract-only",source_url:(if $url == "" then null else $url end),source_sha256:$sha256,extracted_at:$date,modules_found:$modules_found}' \
        > "$out/source.json"

    if ((n > 0)); then
        touch "$out/.extracted"
        echo "[$ver] extracted $n module(s) -> $out"
        [[ "${NVIDIA_PRUNE_CACHE:-0}" == 1 ]] && rm -f "$cache"
    else
        echo "[$ver] WARNING: no X-server modules found" >&2
        rm -rf "$out"
        failed=1
    fi
done
if ((failed)); then
    echo "one or more requested NVIDIA versions failed to download or extract" >&2
    exit 5
fi
echo "done. extracted modules under: $DEST/<arch>/<version>/"
