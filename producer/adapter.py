#!/usr/bin/env python3
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors
#
# Strict adapter for the exact Wormhole producer v2 format. The source
# document is preserved byte-for-byte; normalization writes a separate copy.

import argparse
import json
import re
import shutil
import sys
from pathlib import Path

from jsonschema import Draft202012Validator, FormatChecker


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON object key: {key!r}")
        result[key] = value
    return result


def load_schema(path):
    with path.open("r", encoding="utf-8") as stream:
        return json.load(stream)


def validate(document, schema, label):
    validator = Draft202012Validator(schema, format_checker=FormatChecker())
    errors = sorted(validator.iter_errors(document), key=lambda error: tuple(str(part) for part in error.absolute_path))
    if errors:
        for error in errors:
            location = ".".join(str(part) for part in error.absolute_path) or "<root>"
            print(f"{label}: {location}: {error.message}", file=sys.stderr)
        raise ValueError(f"{label}: schema validation failed")


def main():
    parser = argparse.ArgumentParser(description="Normalize a Wormhole NVIDIA ABI producer v2 manifest.")
    parser.add_argument("input", type=Path)
    parser.add_argument("output", nargs="?", type=Path)
    parser.add_argument("--version-root", action="store_true",
                        help="Treat the supplied corpus root as this version directory; module paths become basenames.")
    parser.add_argument("--raw-output", type=Path,
                        help="Path for a byte-for-byte copy of the original producer document.")
    args = parser.parse_args()

    source = args.input
    output = args.output or source.with_name(source.stem + ".canonical.json")
    raw_output = args.raw_output or output.with_name(output.stem + ".source.json")
    if not source.is_file():
        print(f"adapter: input not found: {source}", file=sys.stderr)
        return 5
    resolved_source = source.resolve()
    if output.is_symlink() or raw_output.is_symlink():
        print("adapter: output paths must not be symlinks", file=sys.stderr)
        return 2
    if output.resolve() == resolved_source or raw_output.resolve() == resolved_source:
        print("adapter: output paths must not overwrite the source document", file=sys.stderr)
        return 2
    if output.resolve() == raw_output.resolve():
        print("adapter: canonical and raw output paths must differ", file=sys.stderr)
        return 2

    root = Path(__file__).resolve().parents[1]
    try:
        with source.open("r", encoding="utf-8") as stream:
            original = json.load(stream, object_pairs_hook=unique_object)
        input_schema = load_schema(root / "schema" / "wormhole-producer-manifest.schema.json")
        validate(original, input_schema, str(source))

        names = [entry["module"] for entry in original["modules"]]
        if len(names) != len(set(names)):
            raise ValueError("adapter: duplicate module names are not allowed")
        for name in names:
            if (name in ("", ".", "..") or "/" in name or "\\" in name or
                    ":" in name or "\x00" in name or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]*", name)):
                raise ValueError(f"adapter: unsafe module filename: {name!r}")

        version = original["driver_version"]
        modules = []
        for entry in original["modules"]:
            path = entry["module"] if args.version_root else f"nvidia/{version}/{entry['module']}"
            modules.append({
                "path": path,
                "sha256": entry["sha256"],
                "size_bytes": entry["size_bytes"],
            })

        normalized = {
            "format": "nvidia-abi-manifest",
            "schema_version": 2,
            "version": version,
            "arch": original["architecture"],
            "extracted_at": original["extraction_date"],
            "producer": original["producer"],
            "modules": modules,
            "provenance": {
                "source_url": original["source_url"],
                "extraction_method": original["extraction_method"],
            },
            "completeness": {
                "modules_found": len(modules),
                "modules_expected": None,
                "complete": None,
            },
            "normalization": {
                "adapter": "nv-abi-check Wormhole producer v2 adapter",
                "adapter_version": 1,
                "source_format": "nvidia-abi-tooling tool v2",
                "corpus_root_mode": "version-directory" if args.version_root else "Wormhole-corpus-root",
            },
        }

        canonical_schema = load_schema(root / "schema" / "manifest.schema.json")
        validate(normalized, canonical_schema, "normalized manifest")

        output.parent.mkdir(parents=True, exist_ok=True)
        raw_output.parent.mkdir(parents=True, exist_ok=True)
        with output.open("w", encoding="utf-8", newline="\n") as stream:
            json.dump(normalized, stream, indent=2, sort_keys=True)
            stream.write("\n")
        shutil.copyfile(source, raw_output)

        print(f"adapter: {source} -> {output}")
        print(f"adapter: original producer document preserved at {raw_output}")
        print(f"adapter: driver_version -> version ({version})")
        print(f"adapter: architecture -> arch ({original['architecture']})")
        print(f"adapter: extraction_date -> extracted_at ({original['extraction_date']})")
        print(f"adapter: module.module -> module.path ({'basename' if args.version_root else 'nvidia/<version>/<module>'})")
        print("adapter: source_url/extraction_method -> provenance; source SHA-256 remains absent")
        print(f"adapter: {len(modules)} modules; expected inventory unknown; complete=null")
        return 0
    except (OSError, UnicodeError, json.JSONDecodeError, ValueError) as error:
        print(f"adapter: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
