#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Tests of ps1_cue.py with small made-up discs."""
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ps1_cue as cue  # noqa: E402

S = cue.SECTOR


class Convert(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)

    def disc(self, sheet, **files):
        for name, sectors in files.items():
            (self.dir / (name + '.bin')).write_bytes(b''.join(
                bytes(S) if n == 0 and name == 'a' else bytes([ord(name), n % 251]) * (S // 2) for n in range(sectors)))
        (self.dir / 'x.cue').write_text(sheet)
        cue.convert(self.dir / 'x.cue', self.dir / 'out.bin')
        return (self.dir / 'out.bin').read_bytes()

    def entry(self, image, n):
        return tuple(image[0x400 + 8 * n:0x408 + 8 * n])

    def test_one_file_per_track(self):
        image = self.disc('FILE "a.bin" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n'
                          'FILE "b.bin" BINARY\n TRACK 02 AUDIO\n  INDEX 00 00:00:00\n  INDEX 01 00:02:00\n', a=200, b=300)
        self.assertEqual(len(image), 500 * S)
        self.assertEqual(self.entry(image, 0), (0xa5, 0, 8, 50, 2, 0, 8, 50))        # 500 + 150 sectors
        self.assertEqual(self.entry(image, 1), (0xa5, 0, 2, 0, 0, 0, 4, 50))         # up to track 2's index 0
        self.assertEqual(self.entry(image, 2), (0xa5, 0, 6, 50, 1, 0, 8, 50))        # 200 + 150 + 150
        self.assertEqual(image[200 * S:], (self.dir / 'b.bin').read_bytes())

    def test_single_file_with_a_pregap_that_is_not_in_it(self):
        image = self.disc('FILE a.bin BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n'
                          ' TRACK 02 AUDIO\n  PREGAP 00:02:00\n  INDEX 01 00:01:00\n'
                          ' TRACK 03 AUDIO\n  INDEX 00 00:02:00\n  INDEX 01 00:02:10\n', a=200)
        self.assertEqual(len(image), 350 * S)
        self.assertEqual(self.entry(image, 0)[4], 3)
        self.assertEqual(self.entry(image, 1)[1:], (0, 2, 0, 0, 0, 3, 0))
        self.assertEqual(self.entry(image, 2)[1:], (0, 5, 0, 1, 0, 6, 0))
        self.assertEqual(self.entry(image, 3)[1:], (0, 6, 10, 1, 0, 6, 50))
        source = (self.dir / 'a.bin').read_bytes()
        self.assertEqual(image[75 * S:225 * S], bytes(150 * S))
        self.assertEqual(image[225 * S:], source[75 * S:])

    def test_refuses(self):
        good = 'FILE "a.bin" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n'
        for sheet in (good.replace('BINARY', 'WAVE'), good.replace('a.bin', 'c.bin'), good.replace('01 MODE2', '02 MODE2'),
                      good.replace('MODE2/2352', 'MODE1/2048'), good.replace('INDEX 01', 'INDEX 02'),
                      good + ' TRACK 02 AUDIO\n  INDEX 01 09:00:00\n'):
            with self.subTest(sheet), self.assertRaises(SystemExit):
                self.disc(sheet, a=10)

    def test_stays_in_the_folder_and_keeps_the_source(self):
        with self.assertRaises(SystemExit):
            self.disc('FILE "../../etc/hosts" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n', a=1)
        (self.dir / 'x.cue').write_text('FILE "a.bin" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n')
        with self.assertRaises(SystemExit):
            cue.convert(self.dir / 'x.cue', self.dir / 'a.bin')

    def test_sector_0_in_use(self):
        (self.dir / 'b.bin').write_bytes(b'\1' * S * 3)
        (self.dir / 'x.cue').write_text('FILE "b.bin" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:00\n')
        with self.assertRaises(SystemExit):
            cue.convert(self.dir / 'x.cue', self.dir / 'out.bin')
        self.assertFalse((self.dir / 'out.bin').exists())


if __name__ == '__main__':
    if unittest.main(exit=False).result.wasSuccessful():
        print('PASS ps1_cue')
