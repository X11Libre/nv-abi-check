#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors
#
# Export canonical schema-v2 manifests from explicitly extracted local ELF
# modules. This command never downloads or executes a driver runfile.

set -euo pipefail
export LC_ALL=C
ARCH="${NVIDIA_ARCH:-Linux-x86_64}"
[[ "$ARCH" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || { echo "unsafe architecture selector: $ARCH" >&2; exit 2; }
case "$ARCH" in
    Linux-x86_64) EXPECTED_CLASS=ELF64; EXPECTED_MACHINE="X86-64"; EXPECTED_ENDIAN=little ;;
    Linux-x86) EXPECTED_CLASS=ELF32; EXPECTED_MACHINE=80386; EXPECTED_ENDIAN=little ;;
    Linux-aarch64) EXPECTED_CLASS=ELF64; EXPECTED_MACHINE=AArch64; EXPECTED_ENDIAN=little ;;
    *) echo "unsupported architecture selector: $ARCH" >&2; exit 2 ;;
esac
DEST="${NVIDIA_DEST:-$PWD/_WORK_/nvidia}"
CORPUS_ROOT="${NVIDIA_CORPUS_ROOT:-$DEST}"
VERSION_DIR="$DEST/$ARCH"
mkdir -p "$DEST" "$CORPUS_ROOT"
ROOT_REAL=$(realpath -e "$CORPUS_ROOT")

declare -a version_args=()
declare -a module_selectors=()
output_file=""
stdout_output=0
while (($#)); do
    case "$1" in
        --module)
            shift
            (($#)) || { echo "--module requires a module basename" >&2; exit 2; }
            selector=$1
            [[ "$selector" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || { echo "unsafe module selector: $selector" >&2; exit 2; }
            for existing in "${module_selectors[@]}"; do
                [[ "$existing" != "$selector" ]] || { echo "duplicate module selector: $selector" >&2; exit 2; }
            done
            module_selectors+=("$selector")
            ;;
        --output)
            shift
            (($#)) || { echo "--output requires a file path" >&2; exit 2; }
            [[ -z "$output_file" && "$stdout_output" -eq 0 && -n "$1" && "$1" != -* ]] || { echo "--output and --stdout are mutually exclusive and require one non-empty output path" >&2; exit 2; }
            output_file=$1
            ;;
        --stdout)
            [[ -z "$output_file" && "$stdout_output" -eq 0 ]] || { echo "--output and --stdout are mutually exclusive and may be specified only once" >&2; exit 2; }
            stdout_output=1
            ;;
        --)
            shift
            version_args+=("$@")
            break
            ;;
        -*)
            echo "unknown option: $1" >&2
            exit 2
            ;;
        *)
            version_args+=("$1")
            ;;
    esac
    shift
done

explicit_versions=0
if (("${#version_args[@]}" > 0)); then
    versions=("${version_args[@]}")
    explicit_versions=1
else
    mapfile -t versions < <(find "$VERSION_DIR" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' -printf '%f\n' | sort -V)
fi
(("${#versions[@]}" > 0)) || { echo "no extracted versions under $VERSION_DIR" >&2; exit 2; }
for ver in "${versions[@]}"; do
    [[ "$ver" =~ ^[0-9]+(\.[0-9]+)+$ ]] || { echo "unsafe driver version: $ver" >&2; exit 2; }
done
if [[ -n "$output_file" || "$stdout_output" -eq 1 ]]; then
    (("${#versions[@]}" == 1)) || { echo "--output and --stdout require exactly one driver version" >&2; exit 2; }
fi
mkdir -p "$VERSION_DIR"
processed=0
failed=0

for ver in "${versions[@]}"; do
    vdir="$VERSION_DIR/$ver"
    if [[ ! -f "$vdir/.extracted" ]]; then
        echo "[$ver] not extracted" >&2
        if ((explicit_versions)); then
            exit 5
        fi
        failed=1
        continue
    fi
    source_json="$vdir/source.json"
    source_url=""
    source_sha256=""
    extracted_at=""
    extraction_method=""
    if [[ -f "$source_json" ]]; then
        source_url=$(jq -r '.source_url // empty' "$source_json")
        source_sha256=$(jq -r '.source_sha256 // empty' "$source_json")
        extracted_at=$(jq -r '.extracted_at // empty' "$source_json")
        extraction_method=$(jq -r '.extraction_method // empty' "$source_json")
    else
        echo "[$ver] source.json missing; package provenance and extraction time remain unknown" >&2
    fi

    tmp=$(mktemp -d)
    found=0
    declare -A seen_paths=()
    declare -A seen_modules=()
    for m in "$vdir"/*.so*; do
        [[ -f "$m" && ! -L "$m" ]] || continue
        bn=$(basename "$m")
        if (("${#module_selectors[@]}" > 0)); then
            selected=0
            for selector in "${module_selectors[@]}"; do
                if [[ "$bn" == "$selector" ]]; then
                    selected=1
                    seen_modules["$selector"]=1
                    break
                fi
            done
            ((selected)) || continue
        fi
        found=$((found + 1))
        [[ "$bn" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || { echo "[$ver] unsafe module basename: $bn" >&2; rm -rf "$tmp"; exit 2; }
        module_real=$(realpath -e "$m")
        case "$module_real" in
            "$ROOT_REAL"/*) rel="${module_real#"$ROOT_REAL"/}" ;;
            *) echo "[$ver] module escapes corpus root: $m" >&2; rm -rf "$tmp"; exit 3 ;;
        esac
        [[ "$rel" != *"\\"* && "$rel" != *":"* && "$rel" != *"/../"* ]] || { echo "[$ver] unsafe module path: $rel" >&2; rm -rf "$tmp"; exit 3; }
        if [[ -n "${seen_paths[$rel]:-}" ]]; then
            echo "[$ver] duplicate normalized module path: $rel" >&2
            rm -rf "$tmp"
            exit 3
        fi
        seen_paths["$rel"]=1

        header="$tmp/header.$found"
        readelf -h "$m" > "$header" 2>/dev/null || { echo "[$ver] not a valid ELF module: $m" >&2; rm -rf "$tmp"; exit 3; }
        elf_class=$(awk -F: '/Class:/{gsub(/^[[:space:]]+/, "", $2); print $2}' "$header")
        elf_data=$(awk -F: '/Data:/{sub(/^[[:space:]]+/, "", $2); print $2}' "$header")
        elf_machine=$(awk -F: '/Machine:/{sub(/^[[:space:]]+/, "", $2); print $2}' "$header")
        elf_type=$(awk -F: '/Type:/{sub(/^[[:space:]]+/, "", $2); split($2,a,/ /); print a[1]}' "$header")
        case "$elf_data" in *"little endian"*) endianness=little ;; *"big endian"*) endianness=big ;; *) echo "[$ver] unknown ELF byte order: $m" >&2; rm -rf "$tmp"; exit 3 ;; esac
        if [[ "$elf_class" != "$EXPECTED_CLASS" || "$elf_machine" != *"$EXPECTED_MACHINE"* || "$endianness" != "$EXPECTED_ENDIAN" ]]; then
            echo "[$ver] unexpected ELF identity for $ARCH: $bn ($elf_class / $elf_machine / $endianness)" >&2
            rm -rf "$tmp"
            exit 3
        fi

        sha=$(sha256sum "$m" | awk '{print $1}')
        size=$(stat -c %s "$m" 2>/dev/null || stat -f %z "$m")
        build_id=$(readelf -n "$m" 2>/dev/null | awk '/Build ID/{print $NF; exit}' || true)
        und_file="$tmp/und.$found"
        str_file="$tmp/str.$found"
        dyn_file="$tmp/dyn.$found"
        nm -D --undefined-only "$m" 2>/dev/null | awk 'NF {print $NF}' | sort -u > "$und_file" || { echo "[$ver] undefined-symbol scan failed: $m" >&2; rm -rf "$tmp"; exit 5; }
        readelf --dyn-syms --wide "$m" 2>/dev/null | awk '/^[[:space:]]*[0-9]+:/ { idx=$1; sub(/:$/, "", idx); if (NF >= 8) printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", idx,$2,$3,$4,$5,$6,$7,$8 }' > "$dyn_file" || { echo "[$ver] dynamic-symbol scan failed: $m" >&2; rm -rf "$tmp"; exit 5; }
        strings -a -n 1 "$m" 2>/dev/null | sort -u > "$str_file" || { echo "[$ver] string scan failed: $m" >&2; rm -rf "$tmp"; exit 5; }
        jq -n --arg path "$rel" --arg sha256 "$sha" --arg build_id "${build_id:-}" \
            --argjson size_bytes "$size" --rawfile undefined_imports "$und_file" \
            --rawfile dynamic_symbols "$dyn_file" --rawfile string_candidates "$str_file" \
            --arg class "$elf_class" --arg endianness "$endianness" --arg machine "$elf_machine" --arg type "$elf_type" \
            '{
              path:$path,
              sha256:$sha256,
              size_bytes:$size_bytes,
              elf:{class:$class,endianness:$endianness,machine:$machine,type:$type},
              undefined_imports:($undefined_imports | split("\n") | map(select(length > 0))),
              dynamic_symbols:($dynamic_symbols | split("\n") | map(select(length > 0) | split("\t") | {
                index:(.[0]|tonumber),value:.[1],size:(.[2] |
                  if startswith("0x") then
                    (ltrimstr("0x") | explode |
                      reduce .[] as $digit (0;
                        . * 16 + (if $digit >= 48 and $digit <= 57 then $digit - 48
                                  elif $digit >= 65 and $digit <= 70 then $digit - 55
                                  elif $digit >= 97 and $digit <= 102 then $digit - 87
                                  else error("invalid hexadecimal ELF size") end)))
                  else tonumber end),type:.[3],
                binding:.[4],visibility:.[5],section_index:.[6],name:.[7],defined:(.[6] != "UND")
              })),
              string_candidates:($string_candidates | split("\n") | map(select(length > 0)))
            } + (if $build_id == "" then {} else {build_id:$build_id} end)' \
            > "$tmp/module.$found.json"
    done
    ((found > 0)) || { echo "[$ver] no selected module files found" >&2; rm -rf "$tmp"; exit 2; }
    for selector in "${module_selectors[@]}"; do
        [[ -n "${seen_modules[$selector]:-}" ]] || { echo "[$ver] requested module not found: $selector" >&2; rm -rf "$tmp"; exit 2; }
    done
    jq -s 'sort_by(.path)' "$tmp"/module.*.json > "$tmp/modules.json"
    jq -n \
        --arg ver "$ver" --arg arch "$ARCH" --arg date "$extracted_at" \
        --arg source_url "$source_url" --arg source_sha256 "$source_sha256" \
        --arg method "$extraction_method" --slurpfile modules "$tmp/modules.json" --argjson found "$found" '
        {
          format:"nvidia-abi-manifest",
          schema_version:2,
          version:$ver,
          arch:$arch,
          extracted_at:(if $date == "" then null else $date end),
          producer:"nv-abi-check producer v1",
          modules:$modules[0],
          provenance:((if $method == "" then {} else {extraction_method:$method} end) +
            (if $source_url == "" then {} else {source_url:$source_url} end) +
            (if ($source_sha256 | test("^[0-9a-f]{64}$")) then {source_sha256:$source_sha256} else {} end)),
          completeness:{modules_found:$found,modules_expected:null,complete:null}
        }' > "$tmp/manifest.json"
    if ((stdout_output)); then
        cat "$tmp/manifest.json"
        echo "[$ver] canonical manifest written to stdout ($found module(s); completeness unknown)" >&2
    elif [[ -n "$output_file" ]]; then
        output_dir=$(dirname -- "$output_file")
        output_name=$(basename -- "$output_file")
        [[ "$output_name" != "." && "$output_name" != "/" ]] || { echo "invalid output file path: $output_file" >&2; rm -rf "$tmp"; exit 2; }
        mkdir -p -- "$output_dir"
        [[ ! -L "$output_file" && ! -d "$output_file" ]] || { echo "refusing symlink or directory manifest output: $output_file" >&2; rm -rf "$tmp"; exit 3; }
        output_tmp=$(mktemp "$output_dir/.$output_name.XXXXXX") || { echo "cannot create output file beside $output_file" >&2; rm -rf "$tmp"; exit 5; }
        if ! cat "$tmp/manifest.json" > "$output_tmp" || ! mv -f -- "$output_tmp" "$output_file"; then
            rm -f -- "$output_tmp"
            echo "cannot write manifest output: $output_file" >&2
            rm -rf "$tmp"
            exit 5
        fi
        echo "[$ver] canonical manifest -> $output_file ($found module(s); completeness unknown)" >&2
    else
        [[ ! -L "$vdir/manifest.json" ]] || { echo "[$ver] refusing symlink manifest output: $vdir/manifest.json" >&2; rm -rf "$tmp"; exit 3; }
        cat "$tmp/manifest.json" > "$vdir/manifest.json"
        echo "[$ver] canonical manifest -> $vdir/manifest.json ($found module(s); completeness unknown)"
    fi
    processed=$((processed + 1))
    rm -rf "$tmp"
done

if ((processed == 0)); then
    failed=1
fi
if ((failed)); then
    echo "one or more extracted versions could not be exported" >&2
    exit 5
fi
if [[ -n "$output_file" || "$stdout_output" -eq 1 ]]; then
    exit 0
fi

mapfile -t index_manifests < <(find "$VERSION_DIR" -mindepth 2 -maxdepth 2 -type f -name manifest.json -print | sort -V)
[[ ! -L "$VERSION_DIR/manifest_index.json" ]] || { echo "refusing symlink manifest index output: $VERSION_DIR/manifest_index.json" >&2; exit 3; }
{
    printf '[\n'
    first=1
    for manifest_path in "${index_manifests[@]}"; do
        manifest_real=$(realpath -e "$manifest_path")
        case "$manifest_real" in
            "$ROOT_REAL"/*) manifest_rel="${manifest_real#"$ROOT_REAL"/}" ;;
            *) echo "manifest escapes corpus root: $manifest_path" >&2; exit 3 ;;
        esac
        ver=$(basename "$(dirname "$manifest_path")")
        ((first)) || printf ',\n'
        first=0
        jq -n --arg version "$ver" --arg arch "$ARCH" --arg path "$manifest_rel" '{version:$version,arch:$arch,path:$path}' | sed 's/^/  /'
    done
    printf '\n]\n'
} | jq . > "$VERSION_DIR/manifest_index.json"
echo "index -> $VERSION_DIR/manifest_index.json"
