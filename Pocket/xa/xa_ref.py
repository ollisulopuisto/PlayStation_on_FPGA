#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Reference model and test vectors for Pocket/xa/xa_audio.sv.

  xa_ref.py OUT_DIR     writes, per case, sectors.hex (coding byte, then 2,304 audio bytes per
                        sector) and expect.hex (the 44.1 kHz output frames, LLLLRRRR)

XA-ADPCM as in the CD-ROM XA format: 18 groups of 128 bytes; bytes 4-11 of a group hold filter
and shift of its 8 units, bytes 16-127 the 28 x 4 bytes of nibbles. With 8-bit samples (coding
bit 4) a group has 4 units, their filter and shift in bytes 4-7, one byte per sample.
"""
import random
import sys
from pathlib import Path

F0, F1 = (0, 60, 115, 98), (0, 0, -52, -55)
W = [round(k * 16384 / 7) for k in range(8)]


def clamp(v: int) -> int:
    return max(-32768, min(32767, v))


def mac(*pairs) -> int:
    return clamp((0x2000 + sum(m * k for m, k in pairs)) >> 14)


def s16(v: int) -> int:
    return v - 65536 if v & 0x8000 else v


def frames(sectors):
    """Decoded (left, right) frames; right equals left for mono."""
    state = [[0, 0], [0, 0]]
    for coding, data in sectors:
        stereo, eight = coding & 1, coding >> 4 & 1
        for g in range(0, 2304, 128):
            group = data[g:g + 128]
            for u in range(0, 4 if eight else 8, 2 if stereo else 1):
                for s in range(28):
                    out = []
                    for ch in range(2 if stereo else 1):
                        par, st = group[4 + u + ch], state[ch]
                        byte = group[16 + 4 * s + (u + ch if eight else u >> 1)]
                        top = s16(byte << 8 if eight else (byte << 8 if (u + ch) & 1 else byte << 12) & 0xf000)
                        shift, flt = par & 15, par >> 4 & 3
                        shift = 9 if shift > 12 else shift
                        new = clamp((top >> shift) + ((st[0] * F0[flt] + st[1] * F1[flt] + 32) >> 6))
                        st[1], st[0] = st[0], new
                        out.append(new)
                    yield coding >> 2 & 1, out[0], out[-1]


def output(sectors, att, vol, raw=False):
    """44.1 kHz frames while the decoder plays: linear steps of 6/7 (37.8 kHz) or 3/7 frame.
    raw: before the sound chip's CD volume, as in its capture buffer."""
    ll, lr, rl, rr = (a << 7 for a in att)
    vl, vr = (s16(v) >> 1 for v in vol)
    old = older = (0, 0)
    phase, half = 0, 0
    src = frames(sectors)
    while True:
        phase += 3 if half else 6
        if phase >= 7:
            phase -= 7
            try:
                half, a, b = next(src)
            except StopIteration:
                return
            older, old = old, (a, b)
        il, ir = (mac((older[c], W[7 - phase]), (old[c], W[phase])) for c in (0, 1))
        ml, mr = mac((il, ll), (ir, rl)), mac((il, lr), (ir, rr))
        yield (ml, mr) if raw else (mac((ml, vl)), mac((mr, vr)))


def pcm_output(data, att, vol, raw=False):
    """CD audio: 16-bit stereo frames at 44.1 kHz through the same volumes. Whole groups of 32 only."""
    ll, lr, rl, rr = (a << 7 for a in att)
    vl, vr = (s16(v) >> 1 for v in vol)
    for i in range(0, len(data) // 128 * 128, 4):
        a, b = (s16(int.from_bytes(data[i + n:i + n + 2], 'little')) for n in (0, 2))
        ml, mr = mac((a, ll), (b, rl)), mac((a, lr), (b, rr))
        yield (ml, mr) if raw else (mac((ml, vl)), mac((mr, vr)))


def sector(rnd, coding, tone=False):
    data = bytearray(rnd.randbytes(2304))
    for g in range(0, 2304, 128):
        for u in range(8):
            data[g + 4 + u] = rnd.randrange(4) << 4 | (rnd.randrange(9) if coding & 16 else rnd.randrange(3, 13) if tone else rnd.randrange(16))
        data[g:g + 4], data[g + 12:g + 16] = data[g + 4:g + 8], data[g + 8:g + 12]
    return coding, bytes(data)


CASES = {  # coding bytes, attenuators LL LR RL RR, CD volume left right
    'stereo': ([1, 1], (0x80, 0, 0, 0x80), (0x7fff, 0x7fff)),
    'mono': ([0], (0x80, 0, 0, 0x80), (0x4000, 0x7fff)),
    'slow': ([5], (0x80, 0, 0, 0x80), (0x7fff, 0x3000)),
    'stereo8': ([0x11, 1], (0x80, 0, 0, 0x80), (0x7fff, 0x7fff)),
    'mono8': ([0, 0x14], (0x80, 0, 0, 0x80), (0x7fff, 0x7fff)),
    'pcm': (['pcm'] * 2, (0x80, 0, 0, 0x80), (0x7fff, 0x5000)),
    'pcmmix': (['pcm'], (0x30, 0x90, 0x55, 0x80), (0x7fff, 0x7fff)),
    'matrix': ([1], (0x40, 0x20, 0xff, 0x33), (0x6000, 0xa000)),
}


def main() -> None:
    out = Path(sys.argv[1])
    for name, (codings, att, vol) in CASES.items():
        rnd = random.Random(name)
        pcm = codings[0] == 'pcm'
        sectors = [(0, rnd.randbytes(2352)) if pcm else sector(rnd, c, name != 'mono') for c in codings]
        (out / (name + '.sectors.hex')).write_text(''.join(
            '%02x\n' % c + ''.join('%02x\n' % b for b in d) for c, d in sectors))
        want = list(pcm_output(b''.join(d for _, d in sectors), att, vol) if pcm else output(sectors, att, vol))
        (out / (name + '.expect.hex')).write_text(''.join(
            '%04x%04x\n' % (l & 0xffff, r & 0xffff) for l, r in want))
        print(name, len(sectors), len(want), '%02x%02x%02x%02x' % att, '%04x%04x' % vol, int(pcm))


if __name__ == '__main__':
    main()
