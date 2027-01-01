#!/usr/bin/env python3
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors
#
# Add ELF metadata extracted from byte-verified module files to a canonical
# manifest. The input and proprietary binaries are never modified.

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath

from jsonschema import Draft202012Validator, FormatChecker


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON object key: {key!r}")
        result[key] = value
    return result


def read_json(path):
    with path.open("r", encoding="utf-8") as stream:
        return json.load(stream, object_pairs_hook=unique_object)


def validate(document, schema, label):
    validator = Draft202012Validator(schema, format_checker=FormatChecker())
    errors = sorted(validator.iter_errors(document),
                    key=lambda error: tuple(str(part) for part in error.absolute_path))
    if errors:
        for error in errors:
            location = ".".join(str(part) for part in error.absolute_path) or "<root>"
            print(f"{label}: {location}: {error.message}", file=sys.stderr)
        raise ValueError(f"{label}: schema validation failed")


def module_target(root, relative):
    if (not isinstance(relative, str) or not relative or relative.startswith("/")
            or "\\" in relative or ":" in relative or "\x00" in relative
            or re.match(r"^[A-Za-z]:", relative)):
        raise ValueError(f"unsafe module path: {relative!r}")
    parts = relative.split("/")
    if any(part in ("", ".", "..") for part in parts):
        raise ValueError(f"unsafe module path components: {relative!r}")
    try:
        target = (root / Path(*PurePosixPath(relative).parts)).resolve(strict=True)
    except FileNotFoundError as error:
        raise RuntimeError(f"module is unavailable: {relative}") from error
    try:
        target.relative_to(root)
    except ValueError as error:
        raise ValueError(f"module path escapes corpus root: {relative}") from error
    if not target.is_file():
        raise RuntimeError(f"module is not a regular file: {relative}")
    return target


def elf_metadata(path):
    try:
        header = subprocess.run(["readelf", "-h", str(path)], check=True,
                                capture_output=True, text=True).stdout
    except subprocess.CalledProcessError as error:
        raise RuntimeError(f"ELF header inspection failed for {path}") from error
    fields = {}
    for line in header.splitlines():
        if ":" in line:
            key, value = line.split(":", 1)
            fields[key.strip()] = value.strip()
    data = fields.get("Data", "")
    endianness = ("little" if "little endian" in data else
                  "big" if "big endian" in data else None)
    elf_type = fields.get("Type", "").split()
    result = {
        "class": fields.get("Class"),
        "endianness": endianness,
        "machine": fields.get("Machine"),
        "type": elf_type[0] if elf_type else None,
    }
    if any(value is None for value in result.values()):
        raise ValueError(f"incomplete ELF header in {path}")
    try:
        notes = subprocess.run(["readelf", "-n", str(path)], check=True,
                               capture_output=True, text=True).stdout
    except subprocess.CalledProcessError as error:
        raise RuntimeError(f"ELF note inspection failed for {path}") from error
    match = re.search(r"Build ID:\s*([0-9a-fA-F]+)", notes)
    return result, match.group(1).lower() if match else None


def main():
    parser = argparse.ArgumentParser(
        description="Enrich a canonical manifest with ELF metadata from byte-verified modules.")
    parser.add_argument("manifest", type=Path)
    parser.add_argument("corpus_root", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    if args.manifest.is_symlink() or args.output.is_symlink():
        print("enrich: manifest and output paths must not be symlinks", file=sys.stderr)
        return 2
    try:
        source = args.manifest.resolve(strict=True)
        output = args.output.resolve()
        if output == source:
            raise ValueError("output must differ from the input manifest")
        root = args.corpus_root.resolve(strict=True)
        if not root.is_dir():
            raise ValueError("corpus root is not a directory")
        document = read_json(source)
        schema_path = Path(__file__).resolve().parents[1] / "schema" / "manifest.schema.json"
        validate(document, read_json(schema_path), "input manifest")

        arch_map = {
            "Linux-x86_64": ("ELF64", "little", "X86-64"),
            "Linux-x86": ("ELF32", "little", "80386"),
            "Linux-aarch64": ("ELF64", "little", "AArch64"),
        }
        expected_arch = arch_map.get(document["arch"])
        if expected_arch is None:
            raise ValueError(f"unsupported manifest architecture: {document['arch']!r}")

        seen = set()
        enriched = 0
        for index, entry in enumerate(document["modules"]):
            relative = entry["path"]
            normalized = PurePosixPath(relative).as_posix()
            if normalized in seen:
                raise ValueError(f"duplicate normalized module path: {normalized}")
            seen.add(normalized)
            target = module_target(root, relative)

            digest = hashlib.sha256()
            with target.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
            actual_sha = digest.hexdigest()
            if actual_sha != entry["sha256"]:
                raise RuntimeError(
                    f"SHA-256 mismatch for {relative}: expected {entry['sha256']}, got {actual_sha}")
            actual_size = target.stat().st_size
            if "size_bytes" in entry and actual_size != entry["size_bytes"]:
                raise RuntimeError(
                    f"size mismatch for {relative}: expected {entry['size_bytes']}, got {actual_size}")

            elf, build_id = elf_metadata(target)
            expected_class, expected_endianness, expected_machine = expected_arch
            if (elf["class"] != expected_class or
                    elf["endianness"] != expected_endianness or
                    expected_machine not in elf["machine"]):
                raise RuntimeError(f"ELF identity does not match {document['arch']} for {relative}: {elf}")
            recorded_elf = entry.get("elf") or {}
            for key in ("class", "endianness", "machine", "type"):
                if key in recorded_elf and recorded_elf[key] != elf[key]:
                    raise RuntimeError(
                        f"recorded ELF {key} conflicts with module bytes for {relative}: "
                        f"{recorded_elf[key]!r} != {elf[key]!r}")
            if "build_id" in entry and entry["build_id"] != build_id:
                raise RuntimeError(
                    f"recorded build ID conflicts with module bytes for {relative}: "
                    f"{entry['build_id']!r} != {build_id!r}")

            entry["elf"] = {**recorded_elf, **elf}
            entry["build_id"] = build_id
            enriched += 1

        validate(document, read_json(schema_path), "enriched manifest")
        args.output.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", newline="\n",
                                         dir=args.output.parent, prefix=f".{args.output.name}.",
                                         delete=False) as stream:
            temporary = Path(stream.name)
            json.dump(document, stream, indent=2, sort_keys=True)
            stream.write("\n")
        os.replace(temporary, args.output)
        print(f"enrich: verified byte size/SHA-256 and recorded ELF identity/build ID for {enriched} module(s)")
        print("enrich: absent GNU build IDs are recorded explicitly as null")
        print(f"enrich: {source} -> {args.output}")
        return 0
    except ValueError as error:
        print(f"enrich: {error}", file=sys.stderr)
        return 2
    except RuntimeError as error:
        print(f"enrich: {error}", file=sys.stderr)
        return 3
    except (OSError, UnicodeError, subprocess.CalledProcessError) as error:
        print(f"enrich: I/O or ELF inspection failure: {error}", file=sys.stderr)
        return 5


if __name__ == "__main__":
    sys.exit(main())
