#!/usr/bin/env python3
"""Check the width work to emit a long left-associated expression."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import sflc  # noqa: E402


class WidthCostTests(unittest.TestCase):
    def test_long_expression_does_not_rewalk_the_same_width_prefixes(self):
        count = 128
        widths = []
        original = sflc.Gen.width

        def observe(generator, node):
            widths.append(node[0])
            return original(generator, node)

        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'cost.sflp'
            path.write_text('circuit cost { input a<8>; output out<8>; out = '
                            + ' + '.join(['a'] * count) + '; }\n')
            with patch.object(sflc.Gen, 'width', observe):
                output = sflc.translate(path)
        assign = next(line for line in output.splitlines() if line.lstrip().startswith('assign out ='))
        self.assertEqual(assign.count('+'), count - 1)
        self.assertLessEqual(len(widths), count * 3, 'width work should scale with the expression length')


if __name__ == '__main__':
    unittest.main()
