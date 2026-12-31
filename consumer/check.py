#!/usr/bin/env python3
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 X11Libre contributors

import argparse
import hashlib
import json
import sys
from pathlib import Path, PurePosixPath

from jsonschema import Draft202012Validator, FormatChecker

from verify import verify_manifest


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON object key: {key!r}")
        result[key] = value
    return result


def load_runtime_evidence(path, expected_sha256):
    ignored = []
    try:
        raw = path.read_bytes()
    except OSError as error:
        return [], ignored, 5, [f"cannot read runtime-evidence file: {error}"]

    actual_sha256 = hashlib.sha256(raw).hexdigest()
    if actual_sha256 != expected_sha256.lower():
        return [], ignored, 3, [
            f"runtime-evidence SHA-256 mismatch: expected {expected_sha256.lower()}, got {actual_sha256}"
        ]

    try:
        document = json.loads(raw, object_pairs_hook=unique_object)
    except (UnicodeError, ValueError) as error:
        return [], ignored, 2, [f"invalid runtime-evidence JSON: {error}"]

    records = document if isinstance(document, list) else [document]
    schema_path = Path(__file__).resolve().parents[1] / "schema" / "runtime-evidence.schema.json"
    try:
        with schema_path.open("r", encoding="utf-8") as stream:
            schema = json.load(stream)
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        return [], ignored, 5, [f"cannot read runtime-evidence schema: {error}"]

    validator = Draft202012Validator(schema, format_checker=FormatChecker())
    accepted = []
    for index, record in enumerate(records):
        label = f"runtime-evidence[{index}]"
        if not isinstance(record, dict):
            ignored.append(f"{label}: record is not a JSON object")
            continue
        errors = sorted(
            validator.iter_errors(record),
            key=lambda error: tuple(str(part) for part in error.absolute_path),
        )
        if errors:
            error = errors[0]
            location = ".".join(str(part) for part in error.absolute_path) or "<root>"
            ignored.append(f"{label}: schema {location}: {error.message}")
            continue
        if record["review"]["status"] != "accepted":
            ignored.append(f"{label}: review status is {record['review']['status']!r}, not 'accepted'")
            continue
        accepted.append((index, record))
    return accepted, ignored, 0, []


def main():
    parser = argparse.ArgumentParser(description="Check NVIDIA module ABI evidence.")
    parser.add_argument("--manifest", action="append", required=True, type=Path)
    parser.add_argument("--corpus-root", required=True, type=Path)
    parser.add_argument("--module", default="nvidia_drv.so")
    parser.add_argument("--runtime-evidence", type=Path)
    parser.add_argument("--runtime-evidence-sha256")
    parser.add_argument("--fail-on-hit", action="store_true")
    parser.add_argument("--strict-completeness", action="store_true")
    parser.add_argument("--json", action="store_true", dest="json_output")
    parser.add_argument("symbols", nargs="+")
    args = parser.parse_args()

    if args.runtime_evidence and not args.runtime_evidence_sha256:
        parser.error("--runtime-evidence requires --runtime-evidence-sha256 from a trusted pinned source")
    if args.runtime_evidence_sha256 and not args.runtime_evidence:
        parser.error("--runtime-evidence-sha256 requires --runtime-evidence")
    if args.runtime_evidence_sha256 and (
        len(args.runtime_evidence_sha256) != 64 or
        any(char not in "0123456789abcdefABCDEF" for char in args.runtime_evidence_sha256)
    ):
        parser.error("--runtime-evidence-sha256 must be 64 hexadecimal characters")

    runtime_records, ignored_evidence, evidence_code, evidence_errors = [], [], 0, []
    if args.runtime_evidence:
        runtime_records, ignored_evidence, evidence_code, evidence_errors = load_runtime_evidence(
            args.runtime_evidence, args.runtime_evidence_sha256
        )
        for error in evidence_errors:
            print(f"ERROR: {error}", file=sys.stderr)
        if evidence_code:
            return evidence_code

    reports, results = [], []
    unknown = False
    completeness_unknown = False
    any_hit = False
    matched_runtime = set()

    for manifest_path in args.manifest:
        report, manifest = verify_manifest(manifest_path, args.corpus_root)
        reports.append({"manifest": str(manifest_path), **report})
        if report["code"]:
            for error in report.get("errors", []):
                print(f"ERROR: {error}", file=sys.stderr)
            return report["code"]
        for warning in report.get("warnings", []):
            print(f"WARNING: {manifest_path}: {warning}", file=sys.stderr)
        if report["effective_completeness"] != "complete":
            unknown = True
            completeness_unknown = True
        if not report.get("elf_architecture_verified", True):
            unknown = True

        selected = [
            entry for entry in manifest["modules"]
            if entry["path"] == args.module or PurePosixPath(entry["path"]).name == args.module
        ]
        if not selected:
            print(f"ERROR: {manifest_path}: selected module {args.module!r} is absent", file=sys.stderr)
            return 3

        for entry in selected:
            imports = entry.get("undefined_imports")
            literals = entry.get("string_candidates")
            if not isinstance(imports, list) or not isinstance(literals, list):
                unknown = True
                imports = imports if isinstance(imports, list) else []
                literals = literals if isinstance(literals, list) else []

            module_runtime = []
            for index, record in runtime_records:
                if (
                    record["driver_version"] == manifest["version"] and
                    record["arch"] == manifest["arch"] and
                    record["module"]["path"] == entry["path"] and
                    record["module"]["sha256"] == entry["sha256"]
                ):
                    module_runtime.append(record)
                    matched_runtime.add(index)

            for symbol in args.symbols:
                import_hit = symbol in imports
                exact = [literal for literal in literals if literal == symbol]
                embedded = []
                needle = symbol.encode("utf-8")
                for literal in literals:
                    haystack = literal.encode("utf-8")
                    offset = haystack.find(needle)
                    if offset >= 0 and literal != symbol:
                        embedded.append({"literal": literal, "literal_byte_offset": offset})

                confirmed_lookup = [
                    record for record in module_runtime
                    if record["symbol"] == symbol and
                    record["classification"] == "confirmed-runtime-lookup"
                ]
                confirmed_invocation = [
                    record for record in module_runtime
                    if record["symbol"] == symbol and
                    record["classification"] == "confirmed-runtime-invocation"
                ]
                if import_hit or exact or embedded or confirmed_lookup or confirmed_invocation:
                    any_hit = True
                results.append({
                    "version": manifest["version"], "arch": manifest["arch"],
                    "module": entry["path"], "sha256": entry["sha256"], "symbol": symbol,
                    "undefined_import": import_hit, "exact_string_candidates": exact,
                    "embedded_string_candidates": embedded,
                    "confirmed_runtime_lookup": confirmed_lookup,
                    "confirmed_runtime_invocation": confirmed_invocation,
                })

    for index, _record in runtime_records:
        if index not in matched_runtime:
            ignored_evidence.append(
                f"runtime-evidence[{index}]: no selected manifest entry matches version, architecture, module path and SHA-256"
            )
    for warning in ignored_evidence:
        print(f"WARNING: {warning}", file=sys.stderr)
    if ignored_evidence:
        unknown = True

    status = "PRESERVE_PENDING_REVIEW" if any_hit else (
        "INDETERMINATE" if unknown else "NO_REFERENCE_DETECTED"
    )
    output = {
        "status": status, "module_selector": args.module, "results": results,
        "verification": reports, "ignored_runtime_evidence": ignored_evidence,
    }
    if args.json_output:
        print(json.dumps(output, indent=2, sort_keys=True))
    else:
        print(f"MODULE: {args.module}")
        print(f"STATUS: {status}")
        for result in results:
            if (
                result["undefined_import"] or result["exact_string_candidates"] or
                result["embedded_string_candidates"] or result["confirmed_runtime_lookup"] or
                result["confirmed_runtime_invocation"]
            ):
                print(f"{result['version']} {result['module']} {result['symbol']}:")
                if result["undefined_import"]:
                    print("  undefined-import")
                for _ in result["exact_string_candidates"]:
                    print("  string-candidate")
                for match in result["embedded_string_candidates"]:
                    print(f"  embedded-string-candidate offset={match['literal_byte_offset']}: {match['literal']}")
                for _record in result["confirmed_runtime_lookup"]:
                    print("  confirmed-runtime-lookup")
                for _record in result["confirmed_runtime_invocation"]:
                    print("  confirmed-runtime-invocation")

    if args.strict_completeness and completeness_unknown:
        return 4
    if args.fail_on_hit and any_hit:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
