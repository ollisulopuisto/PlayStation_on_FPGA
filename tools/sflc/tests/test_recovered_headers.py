#!/usr/bin/env python3
"""Recovered interfaces and hierarchical code generation share a source parse."""
from collections import Counter
from pathlib import Path
import sys
import unittest
from unittest.mock import patch


TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import sflc  # noqa: E402


class RecoveredHeaderTests(unittest.TestCase):
    def test_hierarchy_reuses_exact_sibling_parse(self):
        root = Path(__file__).with_name('hierarchy')
        source = root / 'linked.sflp'
        child = (root / 'holding_child.sflp').resolve()
        parse = sflc.sflp_parse.parse_file
        calls = Counter()

        def observe(path, defines):
            calls[path] += 1
            return parse(path, defines)

        with patch.object(sflc.sflp_parse, 'parse_file', observe):
            emitted = sflc.translate(source, assertions=True, hierarchy=True)
        self.assertEqual(emitted.count('module holding_child ('), 1)
        self.assertEqual(emitted.count('module linked ('), 1)
        self.assertEqual(calls[child], 1, 'recovered sibling should not be parsed again for its body')


if __name__ == '__main__':
    unittest.main()
