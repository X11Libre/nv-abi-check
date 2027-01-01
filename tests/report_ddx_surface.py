#!/usr/bin/env python3
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2027 X11Libre contributors

import argparse
import json
import sys
from pathlib import Path, PurePosixPath


def load_ddx_manifest(path, module_name):
    try:
        with path.open(encoding="utf-8") as stream:
            manifest = json.load(stream)
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise ValueError(f"{path}: cannot read manifest: {error}") from error

    if not isinstance(manifest, dict) or not isinstance(manifest.get("modules"), list):
        raise ValueError(f"{path}: invalid manifest structure")
    selected = [
        entry for entry in manifest["modules"]
        if isinstance(entry, dict) and (
            entry.get("path") == module_name or
            PurePosixPath(str(entry.get("path", entry.get("module", "")))).name == module_name
        )
    ]
    if len(selected) != 1:
        raise ValueError(f"{path}: expected exactly one {module_name!r}, found {len(selected)}")

    entry = selected[0]
    imports = entry.get("undefined_imports")
    strings = entry.get("string_candidates")
    dynamic_symbols = entry.get("dynamic_symbols")
    if not isinstance(imports, list) or not all(isinstance(item, str) for item in imports):
        raise ValueError(f"{path}: {module_name}: undefined_imports is missing or invalid")
    if not isinstance(strings, list) or not all(isinstance(item, str) for item in strings):
        raise ValueError(f"{path}: {module_name}: string_candidates is missing or invalid")
    if not isinstance(dynamic_symbols, list):
        raise ValueError(f"{path}: {module_name}: dynamic_symbols is missing or invalid")

    version = manifest.get("version", manifest.get("driver_version"))
    if not isinstance(version, str) or not version:
        raise ValueError(f"{path}: manifest has no driver version")
    arch = manifest.get("arch", manifest.get("architecture"))
    if not isinstance(arch, str) or not arch:
        raise ValueError(f"{path}: manifest has no architecture")
    sha256 = entry.get("sha256")
    if not isinstance(sha256, str) or len(sha256) != 64 or any(
        char not in "0123456789abcdef" for char in sha256
    ):
        raise ValueError(f"{path}: {module_name}: missing or invalid lowercase SHA-256")
    return {
        "version": version,
        "arch": arch,
        "module": module_name,
        "sha256": sha256,
        "dynamic_symbol_count": len(dynamic_symbols),
        "undefined_imports": set(imports),
        "string_candidates": set(strings),
    }


def build_report(paths, module_name="nvidia_drv.so"):
    records = [load_ddx_manifest(path, module_name) for path in paths]
    versions = [record["version"] for record in records]
    if len(versions) != len(set(versions)):
        raise ValueError("manifest versions must be unique")
    architectures = {record["arch"] for record in records}
    if len(architectures) != 1:
        raise ValueError(
            "all manifests must use the same architecture; got "
            + ", ".join(sorted(architectures))
        )

    import_union = set().union(*(record["undefined_imports"] for record in records))
    result = []
    for record in records:
        imports = record["undefined_imports"]
        strings = record["string_candidates"]
        other_imports = set().union(*(
            other["undefined_imports"] for other in records
            if other["version"] != record["version"]
        ))
        exact_candidates = sorted(symbol for symbol in import_union if symbol in strings)
        embedded_candidates = sorted(
            symbol for symbol in import_union
            if any(symbol in literal and literal != symbol for literal in strings)
        )
        result.append({
            "version": record["version"],
            "arch": record["arch"],
            "module": record["module"],
            "sha256": record["sha256"],
            "dynamic_symbol_count": record["dynamic_symbol_count"],
            "undefined_import_count": len(imports),
            "string_candidate_count": len(strings),
            "import_names_unique_to_version": sorted(imports - other_imports),
            "exact_import_name_string_candidates": exact_candidates,
            "embedded_import_name_string_candidates": embedded_candidates,
            "cross_version_exact_string_candidates": sorted(
                symbol for symbol in exact_candidates if symbol not in imports
            ),
            "cross_version_embedded_string_candidates": sorted(
                symbol for symbol in embedded_candidates if symbol not in imports
            ),
        })

    return {
        "format": "nvidia-ddx-surface-report",
        "schema_version": 1,
        "module": module_name,
        "versions": result,
        "union_undefined_import_count": len(import_union),
        "union_undefined_imports": sorted(import_union),
        "interpretation": (
            "undefined imports are direct ELF evidence; string matches are candidates only "
            "and do not prove LoaderSymbol/dlsym lookup or invocation"
        ),
    }


def main():
    parser = argparse.ArgumentParser(
        description="Compare verified NVIDIA DDX import and string-candidate surfaces."
    )
    parser.add_argument("--module", default="nvidia_drv.so")
    parser.add_argument("--json", action="store_true", dest="json_output")
    parser.add_argument("manifests", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        report = build_report(args.manifests, args.module)
    except ValueError as error:
        print(f"ddx-surface: {error}", file=sys.stderr)
        return 2

    if args.json_output:
        print(json.dumps(report, indent=2, sort_keys=True))
    else:
        print(f"DDX module: {report['module']}")
        print(f"Union of undefined imports: {report['union_undefined_import_count']}")
        for item in report["versions"]:
            print(
                f"{item['version']}: dynsym={item['dynamic_symbol_count']} "
                f"imports={item['undefined_import_count']} "
                f"strings={item['string_candidate_count']} "
                f"version-only-imports={len(item['import_names_unique_to_version'])} "
                f"cross-version-exact={len(item['cross_version_exact_string_candidates'])} "
                f"cross-version-embedded={len(item['cross_version_embedded_string_candidates'])}"
            )
            for symbol in item["import_names_unique_to_version"]:
                print(f"  import-only: {symbol}")
            for symbol in item["cross_version_exact_string_candidates"]:
                print(f"  exact-string-candidate: {symbol}")
            for symbol in item["cross_version_embedded_string_candidates"]:
                print(f"  embedded-string-candidate: {symbol}")
        print("String candidates are heuristic; they do not prove runtime lookup or invocation.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
