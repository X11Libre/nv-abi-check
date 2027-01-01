#!/usr/bin/env python3
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path, PurePosixPath
from jsonschema import Draft202012Validator, FormatChecker


def _unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON object key: {key!r}")
        result[key] = value
    return result


def _read_json(path):
    with path.open("r", encoding="utf-8") as stream:
        return json.load(stream, object_pairs_hook=_unique_object)


def _elf_header(path):
    result = subprocess.run(["readelf", "-h", str(path)], check=True, capture_output=True, text=True)
    fields = {}
    for line in result.stdout.splitlines():
        if ":" in line:
            key, value = line.split(":", 1)
            fields[key.strip()] = value.strip()
    data = fields.get("Data", "")
    return {
        "class": fields.get("Class"),
        "endianness": "little" if "little endian" in data else ("big" if "big endian" in data else None),
        "machine": fields.get("Machine"),
        "type": fields.get("Type", "").split()[0] if fields.get("Type") else None,
    }


def _build_id(path):
    result = subprocess.run(["readelf", "-n", str(path)], check=True, capture_output=True, text=True)
    match = re.search(r"Build ID:\s*([0-9a-fA-F]+)", result.stdout)
    return match.group(1).lower() if match else None


def verify_manifest(manifest_path, corpus_root):
    errors, warnings = [], []
    manifest_path = Path(manifest_path)
    try:
        manifest = _read_json(manifest_path)
    except (OSError, UnicodeError, ValueError) as error:
        return {"code": 2, "errors": [f"cannot read manifest: {error}"], "warnings": []}, None

    schema_path = Path(__file__).resolve().parents[1] / "schema" / "manifest.schema.json"
    try:
        schema = _read_json(schema_path)
        validator = Draft202012Validator(schema, format_checker=FormatChecker())
        schema_errors = sorted(validator.iter_errors(manifest), key=lambda error: tuple(str(part) for part in error.absolute_path))
    except (OSError, ValueError) as error:
        return {"code": 5, "errors": [f"cannot read manifest schema: {error}"], "warnings": []}, manifest
    if schema_errors:
        for error in schema_errors:
            location = ".".join(str(part) for part in error.absolute_path) or "<root>"
            errors.append(f"schema {location}: {error.message}")
        return {"code": 2, "errors": errors, "warnings": warnings}, manifest

    schema_version = manifest.get("schema_version", 1)
    if schema_version not in (1, 2):
        return {"code": 2, "errors": [f"unsupported schema_version: {schema_version}"], "warnings": warnings}, manifest
    try:
        root_real = Path(corpus_root).resolve(strict=True)
    except OSError as error:
        return {"code": 5, "errors": [f"cannot resolve corpus root: {error}"], "warnings": warnings}, manifest

    seen = set()
    elf_architecture_verified = True
    modules = manifest["modules"]
    completeness = manifest.get("completeness") or {}
    modules_found = completeness.get("modules_found")
    if modules_found is not None and modules_found != len(modules):
        errors.append(f"completeness.modules_found={modules_found} but manifest contains {len(modules)} module entries")

    for index, entry in enumerate(modules):
        rel = entry["path"]
        if not rel or rel.startswith("/") or "\\" in rel or ":" in rel or "\x00" in rel or re.match(r"^[A-Za-z]:", rel):
            errors.append(f"modules[{index}].path is absolute or unsafe: {rel!r}")
            continue
        raw_parts = rel.split("/")
        if any(part in ("", ".", "..") for part in raw_parts):
            errors.append(f"modules[{index}].path contains unsafe components: {rel!r}")
            continue
        posix = PurePosixPath(rel)
        normalized = posix.as_posix()
        if normalized in seen:
            errors.append(f"duplicate module path: {normalized}")
            continue
        seen.add(normalized)
        try:
            target = (root_real / Path(*posix.parts)).resolve(strict=True)
            target.relative_to(root_real)
            if not target.is_file():
                raise OSError("not a regular file")
        except (OSError, ValueError) as error:
            errors.append(f"module unavailable or escapes corpus root ({normalized}): {error}")
            continue
        try:
            digest = hashlib.sha256()
            with target.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
            actual_sha = digest.hexdigest()
            if actual_sha != entry["sha256"]:
                errors.append(f"SHA-256 mismatch for {normalized}: expected {entry['sha256']}, got {actual_sha}")
            if "size_bytes" in entry and target.stat().st_size != entry["size_bytes"]:
                errors.append(f"size mismatch for {normalized}: expected {entry['size_bytes']}, got {target.stat().st_size}")
            elf = _elf_header(target)
            arch = manifest["arch"]
            arch_identity = {
                "Linux-x86_64": ("ELF64", "little", "X86-64"),
                "Linux-x86": ("ELF32", "little", "80386"),
                "Linux-aarch64": ("ELF64", "little", "AArch64"),
            }.get(arch)
            if arch_identity is None:
                elf_architecture_verified = False
                warnings.append(f"ELF architecture mapping unavailable for manifest arch {arch!r}")
            else:
                expected_class, expected_endianness, expected_machine = arch_identity
                if elf.get("class") != expected_class or elf.get("endianness") != expected_endianness or expected_machine not in (elf.get("machine") or ""):
                    errors.append(f"ELF identity does not match manifest arch {arch}: {elf}")
            expected_elf = entry.get("elf") or {}
            if not expected_elf:
                warnings.append(f"ELF identity metadata unavailable for {normalized}")
            if "build_id" not in entry:
                warnings.append(f"build ID was not inspected for {normalized}")
            for key in ("class", "endianness", "machine", "type"):
                if key in expected_elf and expected_elf[key] != elf.get(key):
                    errors.append(f"ELF {key} mismatch for {normalized}: expected {expected_elf[key]!r}, got {elf.get(key)!r}")
            if "build_id" in entry:
                actual_build_id = _build_id(target)
                expected_build_id = entry["build_id"]
                if expected_build_id is not None:
                    expected_build_id = expected_build_id.lower()
                if actual_build_id != expected_build_id:
                    errors.append(f"build-id mismatch for {normalized}: expected {expected_build_id!r}, got {actual_build_id!r}")
        except subprocess.CalledProcessError as error:
            errors.append(f"ELF inspection failed for {normalized}: {error}")
        except OSError as error:
            return {"code": 5, "errors": [f"I/O failure for {normalized}: {error}"], "warnings": warnings}, manifest

    expected = completeness.get("modules_expected")
    raw_complete = completeness.get("complete")
    if expected is None:
        effective = "unknown"
        warnings.append("package inventory completeness is unknown (modules_expected is null/missing)")
        if raw_complete is True:
            warnings.append("legacy contradiction: complete=true is not accepted when modules_expected is unknown")
    elif isinstance(expected, int) and expected == len(modules) and modules_found == len(modules):
        effective = "complete"
    else:
        effective = "incomplete"
        warnings.append(f"package inventory incomplete: expected {expected}, found {len(modules)}")
    if expected is not None and raw_complete is not None and raw_complete != (effective == "complete"):
        warnings.append("legacy completeness boolean contradicts count-derived effective completeness")

    provenance = manifest.get("provenance") or {}
    root_url, root_sha = manifest.get("source_url"), manifest.get("source_sha256")
    nested_url, nested_sha = provenance.get("source_url"), provenance.get("source_sha256")
    if "source_url" in manifest and "source_url" in provenance and root_url != nested_url:
        warnings.append("provenance conflict: nested source_url takes precedence over root source_url")
    if "source_sha256" in manifest and "source_sha256" in provenance and root_sha != nested_sha:
        warnings.append("provenance conflict: nested source_sha256 takes precedence over root source_sha256")
    effective_url = nested_url if "source_url" in provenance else root_url
    effective_sha = nested_sha if "source_sha256" in provenance else root_sha
    if not effective_url:
        warnings.append("source package URL is unavailable")
    if not effective_sha:
        warnings.append("source package SHA-256 is unavailable")

    effective_provenance = {"source_url": effective_url, "source_sha256": effective_sha}
    return {"code": 3 if errors else 0, "errors": errors, "warnings": warnings,
            "effective_completeness": effective, "effective_provenance": effective_provenance,
            "elf_architecture_verified": elf_architecture_verified,
            "modules_verified": len(modules)}, manifest


def main():
    parser = argparse.ArgumentParser(description="Verify a canonical NVIDIA ABI manifest against a local corpus.")
    parser.add_argument("manifest", type=Path)
    parser.add_argument("corpus_root", type=Path)
    parser.add_argument("--strict-provenance", action="store_true")
    parser.add_argument("--strict-completeness", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    report, manifest = verify_manifest(args.manifest, args.corpus_root)
    for warning in report.get("warnings", []):
        print(f"WARNING: {warning}", file=sys.stderr)
    for error in report.get("errors", []):
        print(f"ERROR: {error}", file=sys.stderr)
    if args.json:
        print(json.dumps({"report": report, "raw_completeness": (manifest or {}).get("completeness"),
                          "raw_root_provenance": {"source_url": (manifest or {}).get("source_url"),
                                                  "source_sha256": (manifest or {}).get("source_sha256")},
                          "raw_provenance": (manifest or {}).get("provenance")}, indent=2, sort_keys=True))
    if report["code"]:
        return report["code"]
    strict = ((args.strict_provenance and any("provenance" in w or "source package" in w for w in report["warnings"])) or
              (args.strict_completeness and report["effective_completeness"] != "complete"))
    if strict:
        print("ERROR: strict provenance/completeness requirement not met", file=sys.stderr)
        return 4
    if not args.json:
        print(f"verified {report['modules_verified']} module(s); effective completeness: {report['effective_completeness']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
