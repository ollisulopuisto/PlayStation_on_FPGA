#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Offline checks for diagnostic bitstream bytes and package provenance."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from convert_rbf_r import convert
from prepare_diagnostic_package import BITSTREAM, package


class DiagnosticPackageTests(unittest.TestCase):
    def test_large_artifacts_do_not_require_whole_file_reads(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rbf = root / 'input.rbf'
            data = bytes(range(256)) * 4096 + b'\x96\x07\x80'
            rbf.write_bytes(data)
            original = Path.read_bytes

            def guarded_read(path):
                if path.suffix in {'.rbf', '.rbf_r', '.zip'}:
                    self.fail(f'whole-file read of {path.name}')
                return original(path)

            output = root / 'package'
            with patch.object(Path, 'read_bytes', guarded_read):
                archive = package(rbf, output, 'synthetic')
            reversed_byte = bytes(sum(((n >> bit) & 1) << (7 - bit)
                                     for bit in range(8)) for n in range(256))
            expected = data.translate(reversed_byte)
            with zipfile.ZipFile(archive) as bundle:
                bitstream, = [name for name in bundle.namelist() if name.endswith('/' + BITSTREAM)]
                self.assertEqual(bundle.read(bitstream), expected)
            manifest = json.loads((output / 'diagnostic_package_manifest.json').read_text())
            for field, content in (('quartus_rbf', data), ('rbf_r', expected), ('package', archive.read_bytes())):
                self.assertEqual(manifest[f'{field}_sha256'], hashlib.sha256(content).hexdigest())

    def test_existing_hard_link_keeps_read_before_write_behavior(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / 'a.rbf'
            destination = root / 'b.rbf_r'
            source.write_bytes(b'\x96\x07\x80')
            try:
                destination.hardlink_to(source)
            except OSError:
                self.skipTest('filesystem does not support creating hard links')
            convert(source, destination)
            self.assertEqual(destination.read_bytes(), b'\x69\xe0\x01')
            self.assertEqual(source.read_bytes(), destination.read_bytes())


if __name__ == '__main__':
    unittest.main()
