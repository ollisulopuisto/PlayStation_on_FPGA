#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Make one BIN with a track list from a CUE sheet, for PlayStation discs with CD audio tracks.

  python3 tools/pocket/ps1_cue.py GAME.cue OUT.bin

The Pocket core loads one BIN and cannot read CUE sheets. This joins the tracks (raw 2,352-byte
sectors) in disc order, puts in the pregaps that the CUE sheet only mentions, and writes the
track list into sector 0, which is empty on PlayStation discs. The source files stay as they are.
Discs without audio tracks need none of this.

Track list, from byte 0x400 of the file, 8 bytes per track at 0x400 + 8 * track number:
  A5, start (minute, second, frame), 1 = audio, end (minute, second, frame); binary, not BCD.
Entry 0: start and end are the lead-out, and the number of tracks is in the place of the audio flag.
A track ends where the next one's pregap (index 0) begins.
"""
import re
import sys
from pathlib import Path

SECTOR, LIST = 2352, 0x400


def msf(text: str) -> int:
    m, s, f = (int(v) for v in text.split(':'))
    if s > 59 or f > 74:
        raise SystemExit('bad time in the CUE sheet: ' + text)
    return (m * 60 + s) * 75 + f


def split(sector: int) -> bytes:
    return bytes((sector // 4500, sector // 75 % 60, sector % 75))


def parse(cue: Path) -> list:
    """[(file, sectors in it, [track])]; a track: number, audio, index 0 or None, index 1, pregap."""
    files, track = [], None
    for line in cue.read_text(encoding='utf-8-sig', errors='replace').splitlines():
        word = line.split()
        key = word[0].upper() if word else ''
        if key == 'FILE':
            name = re.match(r'\s*FILE\s+(?:"([^"]+)"|(\S+))\s+(\S+)', line, re.I)
            if not name or name[3].upper() != 'BINARY':
                raise SystemExit('only BINARY files are supported: ' + line.strip())
            path = cue.parent / Path(name[1] or name[2]).name       # never outside the CUE's folder
            if not path.is_file():
                raise SystemExit('missing: %s' % path)
            size = path.stat().st_size
            if size % SECTOR:
                raise SystemExit('%s is not made of raw %d-byte sectors' % (path.name, SECTOR))
            files.append((path, size // SECTOR, []))
        elif key == 'TRACK':
            if not files or word[2].upper() not in ('AUDIO', 'MODE1/2352', 'MODE2/2352'):
                raise SystemExit('unsupported track: ' + line.strip())
            track = {'n': int(word[1]), 'audio': word[2].upper() == 'AUDIO', 'i0': None, 'i1': None, 'gap': 0}
            files[-1][2].append(track)
        elif key == 'PREGAP' and track:
            track['gap'] = msf(word[1])
        elif key == 'INDEX' and track and int(word[1]) < 2:
            track['i%d' % int(word[1])] = msf(word[2])
    tracks = [t for f in files for t in f[2]]
    if not tracks or [t['n'] for t in tracks] != list(range(1, len(tracks) + 1)) or len(tracks) > 99:
        raise SystemExit('the tracks are not numbered from 1 on')
    if any(t['i1'] is None for t in tracks) or tracks[0]['audio']:
        raise SystemExit('not a PlayStation disc: track 1 must be data, and every track needs INDEX 01')
    return files


def layout(files: list):
    """(pieces, tracks): pieces are (file or None for silence, first sector, sectors), in disc order."""
    pieces, tracks, pos = [], [], 0
    for path, size, inside in files:
        begins = [t['i1'] if t['i0'] is None else t['i0'] for t in inside]
        if begins != sorted(begins) or (begins and (begins[0] > size or max(t['i1'] for t in inside) > size)):
            raise SystemExit('%s is shorter than the CUE sheet says' % path.name)
        for k, t in enumerate(inside):
            first = begins[k] if k else 0
            last = begins[k + 1] if k + 1 < len(inside) else size
            # track 1's pregap is the two seconds before sector 0; an image does not hold it
            gap = t['gap'] if tracks else 0
            if gap:
                pieces.append((None, 0, gap))
            tracks.append((t['audio'], pos, pos + gap + t['i1'] - first))
            pieces.append((path, first, last - first))
            pos += gap + last - first
    return pieces, tracks, pos


def track_list(tracks: list, end: int) -> bytes:
    out = b'\xa5' + split(end + 150) + bytes([len(tracks)]) + split(end + 150)
    for k, (audio, _, start) in enumerate(tracks):
        stop = tracks[k + 1][1] if k + 1 < len(tracks) else end
        out += b'\xa5' + split(start + 150) + bytes([audio]) + split(stop + 150)
    return out


def convert(cue: Path, target: Path) -> list:
    files = parse(cue)
    pieces, tracks, end = layout(files)
    if any(target.exists() and target.samefile(f[0]) for f in files):
        raise SystemExit('the output must not be one of the source files')
    entries = track_list(tracks, end)
    with open(files[0][0], 'rb') as f:
        first = f.read(SECTOR)
    if any(first[LIST:LIST + 800]) and first[LIST] != 0xa5:
        raise SystemExit('sector 0 is not empty: no place for the track list')
    part = target.with_name(target.name + '.part')
    with open(part, 'wb') as out:
        for path, begin, count in pieces:
            if path is None:
                for _ in range(count):
                    out.write(bytes(SECTOR))
                continue
            with open(path, 'rb') as f:
                f.seek(begin * SECTOR)
                left = count * SECTOR
                while left:
                    block = f.read(min(left, 1 << 22))
                    if not block:
                        raise SystemExit('%s ended early' % path.name)
                    out.write(block)
                    left -= len(block)
        out.seek(LIST)
        out.write(entries.ljust(800, b'\0'))
    part.replace(target)
    return tracks


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    tracks = convert(Path(sys.argv[1]), Path(sys.argv[2]))
    print('%s: %d tracks, %d with audio' % (sys.argv[2], len(tracks), sum(t[0] for t in tracks)))


if __name__ == '__main__':
    main()
