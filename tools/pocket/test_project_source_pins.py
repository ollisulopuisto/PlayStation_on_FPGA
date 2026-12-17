#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check Pocket project source pins before fetching the Quartus template."""
import json
import unittest

import prepare_ps1_project as project


class ProjectSourcePinTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.spec = json.loads(project.FIXES.read_text())

    def test_pocket_core_sflp_and_top_v_patches_apply_in_order(self):
        # PR #17: updating core.sflp left both its digest and include anchor
        # stale. Use the same committed bytes and patch function as prepare().
        for source in ('Pocket/core.sflp', 'Pocket/core_top.v'):
            raw = project.git_head(source)
            with self.subTest(source=source):
                fixes = [f for f in self.spec['fixes'] if f['file'] == source]
                self.assertTrue(fixes, f'missing base fixes for {source}')
                patched, ids = project.patch(raw, fixes, source)
                self.assertNotEqual(patched, raw)
                self.assertEqual(ids, [f['id'] for f in fixes])

    def test_copied_project_inputs_match_their_reviewed_pins(self):
        # PR #17 also repaired three imported JTAG inputs. Keep the check
        # across all copied inputs so another stale pin fails locally too.
        copied = {item['source']: item['sha256'] for item in self.spec['copied_inputs']}
        for name in ('vjtag_uart.v', 'VirtualJTAG.v', 'vjtag_uart.h'):
            self.assertIn('hdl/USB-JTAG/DE0-CV/' + name, copied)
        for source, expected in copied.items():
            with self.subTest(source=source):
                self.assertEqual(project.sha256((project.ROOT / source).read_bytes()), expected)


if __name__ == '__main__':
    unittest.main()
