# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2027 X11Libre contributors

import json
import tempfile
import unittest
from pathlib import Path

from report_ddx_surface import build_report


class DdxSurfaceReportTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def write_manifest(self, version, imports, strings):
        path = self.root / f"{version}.json"
        manifest = {
            "format": "nvidia-abi-manifest",
            "version": version,
            "arch": getattr(self, "test_arch", "Linux-x86_64"),
            "modules": [{
                "path": "nvidia_drv.so",
                "sha256": "a" * 64,
                "undefined_imports": imports,
                "string_candidates": strings,
                "dynamic_symbols": [{"name": "exported_symbol"}],
            }],
        }
        path.write_text(json.dumps(manifest), encoding="utf-8")
        return path

    def test_reports_import_deltas_and_cross_version_string_candidates(self):
        old = self.write_manifest(
            "340.108", ["common", "old_only"], ["common", "new_only", "prefix_new_only_suffix"]
        )
        new = self.write_manifest(
            "390.157", ["common", "new_only"], ["common", "new_only", "prefix_old_only_suffix"]
        )

        report = build_report([old, new])
        old_result, new_result = report["versions"]
        self.assertEqual(report["union_undefined_import_count"], 3)
        self.assertEqual(old_result["import_names_unique_to_version"], ["old_only"])
        self.assertEqual(new_result["import_names_unique_to_version"], ["new_only"])
        self.assertEqual(old_result["cross_version_exact_string_candidates"], ["new_only"])
        self.assertEqual(old_result["cross_version_embedded_string_candidates"], ["new_only"])
        self.assertEqual(new_result["cross_version_exact_string_candidates"], [])
        self.assertEqual(new_result["cross_version_embedded_string_candidates"], ["old_only"])
        self.assertIn("do not prove", report["interpretation"])

    def test_rejects_duplicate_driver_versions(self):
        first = self.write_manifest("340.108", ["one"], ["one"])
        second = self.write_manifest("340.108", ["two"], ["two"])
        with self.assertRaisesRegex(ValueError, "versions must be unique"):
            build_report([first, second])

    def test_rejects_mixed_architectures(self):
        first = self.write_manifest("340.108", ["one"], ["one"])
        self.test_arch = "Linux-aarch64"
        second = self.write_manifest("390.157", ["two"], ["two"])
        with self.assertRaisesRegex(ValueError, "same architecture"):
            build_report([first, second])

    def test_rejects_invalid_module_hash(self):
        path = self.write_manifest("340.108", ["one"], ["one"])
        data = json.loads(path.read_text(encoding="utf-8"))
        data["modules"][0]["sha256"] = "not-a-hash"
        path.write_text(json.dumps(data), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "invalid lowercase SHA-256"):
            build_report([path])

    def test_rejects_missing_ddx_module(self):
        path = self.write_manifest("340.108", ["one"], ["one"])
        data = json.loads(path.read_text(encoding="utf-8"))
        data["modules"] = []
        path.write_text(json.dumps(data), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "found 0"):
            build_report([path])


if __name__ == "__main__":
    unittest.main()
