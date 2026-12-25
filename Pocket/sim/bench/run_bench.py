#!/usr/bin/env python3
"""Run the bench programs on a simulator built by run_pocket_sim.py and check their results.

  python3 -I Pocket/sim/bench/run_bench.py Pocket/build/<prepared dir> [out dir]

Needs LLVM's llvm-mc and llvm-objcopy (LLVM_BIN, default: PATH, then Homebrew).
No BIOS and no game: the programs and the disc image are made here.
ONLY=name,name in the environment picks some. The runs are concurrent; each takes about a minute.
"""
import os
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parents[1] / 'xa'), str(HERE.parents[2] / 'tools' / 'pocket')]
import ps1_cue  # noqa: E402
import xa_ref  # noqa: E402
# name: source, symbols, clock budget, needs disc, values the RESULT line must show
BENCHES = {
    'gameloop': ('gameloop.s', {}, 12000000, False, {'ram': '852fcfe2', 'picture': '067438b6'}),
    'textured': ('gameloop.s', {'TEX': 1, 'FRAMES': 10}, 12000000, False,
                 {'ram': '0f2aef7d', 'sound': '89d965c6', 'picture': 'e2071097'}),
    'disc': ('gameloop.s', {'DISC': 2}, 12000000, True, {}),
    'sound': ('sound.s', {}, 7000000, False, {}),
    'xa': ('sound.s', {'XA': 1}, 7000000, True, {'word1': '00151719', 'xa': 'exact', 'capture': 'exact'}),
    'cdda': ('disc.s', {'LEADOUT_S': 2}, 9000000, True, {'cdda': 'exact'}),
    'stream': ('disc.s', {'STREAM': 6}, 6000000, True, {}),
    'cdcmd': ('cdcmd.s', {}, 20000000, True, {}),
    'gte': ('gte.s', {}, 7000000, False, {}),
    'pad': ('pad.s', {}, 5200000, False, {'answer': 'in_time'}),
    'video': ('video.s', {}, 11000000, False, {'rates': 'right'}),
    'tolerance': ('tolerance.s', {}, 5200000, False, {}),
}


def tool(name: str) -> str:
    for d in (os.environ.get('LLVM_BIN'), None, '/opt/homebrew/opt/llvm/bin'):
        found = shutil.which(name, path=d) if d else shutil.which(name)
        if found:
            return found
    raise SystemExit(name + ' not found; set LLVM_BIN')


def assemble(source: str, symbols: dict, out: Path) -> None:
    asm, obj = out.with_suffix('.s'), out.with_suffix('.o')
    asm.write_text(''.join('\t.set %s, %d\n' % kv for kv in symbols.items()) + (HERE / source).read_text())
    subprocess.run([tool('llvm-mc'), '-triple=mipsel', '-mcpu=mips1', '-filetype=obj', asm, '-o', obj], check=True)
    subprocess.run([tool('llvm-objcopy'), '-O', 'binary', '-j', '.text', obj, out], check=True)
    out.write_bytes(out.read_bytes().ljust(524288, b'\0'))


def make_disc(path: Path, count: int) -> int:
    """64 raw sectors of random data; returns the checksum of `count` of them from sector 20 on."""
    rnd, image, h = random.Random(1), bytearray(), 0
    for n in range(64):
        t = n + 150
        head = bytes((v // 10 << 4) | v % 10 for v in (t // 4500, t // 75 % 60, t % 75))
        data = rnd.randbytes(2048)
        image += b'\0' + b'\xff' * 10 + b'\0' + head + b'\2' + bytes((0, 0, 8, 0)) * 2 + data + bytes(280)
        if 20 <= n < 20 + count:
            for (w,) in struct.iter_unpack('<I', data):
                h = (h * 3 + w) & 0xffffffff
    path.write_bytes(image)
    return h


XA_CODING, XA_VOLUMES = 1, (0x7fff, 0x6000)


def make_xa_disc(path: Path) -> list:
    """The same layout with a stream at sector 20: ours, data, other channel, data, ours, data."""
    rnd, image, ours = random.Random(2), bytearray(), []
    for n in range(64):
        t = n + 150
        head = bytes((v // 10 << 4) | v % 10 for v in (t // 4500, t // 75 % 60, t % 75))
        kind = 'adbdad'[n - 20] if 20 <= n < 26 else 'd'
        if kind == 'd':
            sub, body = bytes((1, 1, 8, 0)), bytes([n]) + rnd.randbytes(2047) + bytes(280)
        else:
            sub = bytes((1, 1 if kind == 'a' else 2, 0x64, XA_CODING))
            body = xa_ref.sector(rnd, XA_CODING, True)[1] + bytes(24)
            if kind == 'a':
                ours.append((XA_CODING, body[:2304]))
        image += b'\0' + b'\xff' * 10 + b'\0' + head + b'\2' + sub * 2 + body
    path.write_bytes(image)
    return ours


def make_cdda_disc(path: Path) -> list:
    """Track 1: 9 data sectors, tracks 2 and 3: 3 sectors of audio each. Returns the two sounds that are played."""
    rnd = random.Random(3)
    audio = [rnd.randbytes(2352) for _ in range(6)]
    image = bytearray(9 * 2352) + b''.join(audio)
    tracks = ps1_cue.track_list([(False, 0, 0), (True, 9, 9), (True, 12, 12)], 15)
    image[ps1_cue.LIST:ps1_cue.LIST + len(tracks)] = tracks
    path.write_bytes(image.ljust(64 * 2352, b'\0'))
    return [b''.join(audio[:3]), b''.join(audio[2:])]


def make_command_disc(path: Path) -> None:
    """64 sectors, data that begins with the number of its frame in the second; 20 to 39: XA audio, file 1, channel 1."""
    rnd, image = random.Random(4), bytearray()
    for n in range(64):
        t = n + 150
        head = bytes((v // 10 << 4) | v % 10 for v in (t // 4500, t // 75 % 60, t % 75))
        audio = 20 <= n < 40
        sub = bytes((1, 1, 0x64 if audio else 8, XA_CODING if audio else 0))
        body = xa_ref.sector(rnd, XA_CODING, True)[1] + bytes(24) if audio else bytes([n]) + rnd.randbytes(2047) + bytes(280)
        image += b'\0' + b'\xff' * 10 + b'\0' + head + b'\2' + sub * 2 + body
    path.write_bytes(image)


def check_cdda(raw: bytes, sounds: list) -> str:
    """Each sound must appear whole and unbroken, in this order."""
    got, pos = list(struct.iter_unpack('<ii', raw[:len(raw) // 8 * 8])), 0
    for k, sound in enumerate(sounds):
        want = list(xa_ref.pcm_output(sound, (0x80, 0, 0, 0x80), XA_VOLUMES))
        while pos < len(got) and got[pos] != want[0]:
            pos += 1
        wrong = [i for i, w in enumerate(want) if pos + i >= len(got) or got[pos + i] != w]
        if wrong:
            return 'sound_%d_wrong_from_%d_of_%d' % (k + 1, wrong[0], len(want))
        pos += len(want)
    return 'exact'


def check_xa(raw: bytes, ours: list) -> str:
    """The sound must be silence, then the reference decoder's frames, from the first on."""
    got = list(struct.iter_unpack('<ii', raw[:len(raw) // 8 * 8]))
    want = list(xa_ref.output(ours, (0x80, 0, 0, 0x80), XA_VOLUMES))
    while want and want[0] == (0, 0):
        want.pop(0)
    first = next((i for i, f in enumerate(got) if f != (0, 0)), None)
    if first is None:
        return 'silent'
    n = min(len(got) - first, len(want))
    wrong = sum(g != w for g, w in zip(got[first:], want))
    return 'exact' if n >= 500 and not wrong else '%d_of_%d_frames_wrong' % (wrong, n)


def check_capture(ram: list, ours: list) -> str:
    """0x5000: 256 consecutive left samples, 0x5200: the right samples of the same time."""
    left, right = ([v - 65536 if v & 0x8000 else v for w in ram[a // 4:a // 4 + 128]
                    for v in (w & 0xffff, w >> 16)] for a in (0x5000, 0x5200))
    want = list(xa_ref.output(ours, (0x80, 0, 0, 0x80), XA_VOLUMES, raw=True))
    got = list(zip(left, right))
    if not any(map(any, got)):
        return 'empty'
    return 'exact' if any(want[i:i + 256] == got for i in range(len(want) - 255)) else 'wrong'


def run(name: str, sim: Path, out: Path) -> bool:
    source, symbols, cycles, disc, want = BENCHES[name]
    work = out / name
    work.mkdir(parents=True, exist_ok=True)
    assemble(source, symbols, work / 'rom.bin')
    args = [sim, '+slot20=%s' % (work / 'rom.bin'), '+outdir=%s' % work, '+cycles=%d' % cycles,
            '+frames_every=100000', '+wr_interval=8', '+endmagic=1', '+dchk=2000000']
    if source in ('sound.s', 'video.s', 'pad.s'):
        args += ['+fast_1sec=2', '+sdram_init=0']
    if name == 'cdda':
        sounds = make_cdda_disc(work / 'disc.img')
        args += ['+slot40=%s' % (work / 'disc.img'), '+audio=1', '+fast_1sec=2', '+sdram_init=0']
    elif name == 'xa':
        ours = make_xa_disc(work / 'disc.img')
        args += ['+slot40=%s' % (work / 'disc.img'), '+audio=1']
    elif name == 'cdcmd':
        make_command_disc(work / 'disc.img')
        args += ['+slot40=%s' % (work / 'disc.img'), '+fast_1sec=2', '+sdram_init=0']
    elif name == 'stream':
        want = {'word2': '%08x' % make_disc(work / 'disc.img', symbols['STREAM'])}
        # 2 ms before each 4 KB block, as from an SD card
        args += ['+slot40=%s' % (work / 'disc.img'), '+slot_delay=148500', '+fast_1sec=2']
    elif disc:
        want = {'word3': '%08x' % make_disc(work / 'disc.img', symbols['DISC'])}
        args.append('+slot40=%s' % (work / 'disc.img'))
    log = subprocess.run(args, capture_output=True, text=True).stdout
    (work / 'run.log').write_text(log)
    result = re.search(r'^RESULT .*', log, re.M)
    if not result:
        halt, step = re.search(r'^HALT .*', log, re.M), re.search(r' step=(\d+)', log)
        print('FAIL %s: step %s, %s' % (name, step.group(1) if step else '?',
                                        halt.group() if halt else 'hangs, or needs more than %d clocks' % cycles))
        return False
    line = result.group()
    got = dict(re.findall(r'(\w+)=(\w+)', line))
    words = re.search(r'words (\w+) (\w+) (\w+) (\w+)', line).groups()
    got.update(('word%d' % i, w) for i, w in enumerate(words))
    if name == 'xa':
        got['xa'] = check_xa((work / 'audio_in.raw').read_bytes(), ours)
        got['capture'] = check_capture([int(w, 16) for w in (work / 'ram.hex').read_text().split()], ours)
    if name == 'cdda':
        got['cdda'] = check_cdda((work / 'audio_in.raw').read_bytes(), sounds)
    if name == 'pad':
        ticks = [int(got['word%d' % i], 16) for i in (1, 2)]
        got['answer'] = 'in_time' if all(1088 <= n <= 1500 for n in ticks) else '%d_%d_ticks' % tuple(ticks)
    if name == 'video':  # 262.5 and 314 lines on the console
        lines = [int(got['word%d' % i], 16) for i in (1, 2, 3)]
        right = all(low <= n <= low + 6 for n, low in zip(lines, (260, 312, 260)))
        got['rates'] = 'right' if right else '%d_%d_%d_lines' % tuple(lines)
    bad = ['%s=%s, expected %s' % (k, got.get(k), v) for k, v in want.items() if got.get(k) != v]
    if got['scan'] != got['game']:
        bad.append('%s of %s vertical blanks reached the game' % (got['game'], got['scan']))
    end = dict(re.findall(r'(\w+)=(\w+)', re.search(r'^END .*', log, re.M).group()))
    bad += ['%s=%s' % (k, end[k]) for k in ('sdram_mismatch', 'dropped', 'sdram_model_errors') if end[k] != '0']
    bad += ['stale data-cache words'] if re.search(r'DCHK .*mism=[1-9]', log) else []
    work_done = ', %d rounds of work' % int(got['word1'], 16) if name == 'stream' else ''
    if name == 'gte':
        work_done = ', %d for 32 packed rounds, %d interrupts, results %s' % (
            int(got['word1'], 16), int(got['word2'], 16), got['word3'])
    print('%s %s: %s clocks%s%s' % ('FAIL' if bad else 'PASS', name, got['cycles'], work_done, ''.join('; ' + b for b in bad)))
    return not bad


def main() -> int:
    global BENCHES
    if os.environ.get('ONLY'):
        BENCHES = {k: v for k, v in BENCHES.items() if k in os.environ['ONLY'].split(',')}
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    sim = Path(sys.argv[1]).resolve() / 'sim' / 'Vtb_pocket_boot'
    out = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else Path(tempfile.mkdtemp(prefix='ps1bench.'))
    with ThreadPoolExecutor(6) as pool:
        ok = list(pool.map(lambda n: run(n, sim, out), BENCHES))
    print('logs:', out)
    return 0 if all(ok) else 1


if __name__ == '__main__':
    sys.exit(main())
