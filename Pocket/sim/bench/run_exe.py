#!/usr/bin/env python3
"""Runs a small PS-X EXE test program in the full simulator with the open-source OpenBIOS.

run_exe.py BUILD_DIR OUT_DIR OPENBIOS.bin CYCLES PROGRAM.exe

The program is put into the free part of a copy of the BIOS image and started in place of the shell, so
the core runs as it does for a game. What the program prints comes out as TTY lines (and run.log).
OpenBIOS (PCSX-Redux, MIT) and the programs (JaCzekanski/ps1-tests, MIT) are not kept in this repository.
"""
import struct
import subprocess
import sys
from pathlib import Path

SHELL_START = bytes.fromhex('d0ffbd27 1800b1af 1400b0af c1bf113c')  # startShell() of OpenBIOS
FREE, SIZE = 0x23100, 0x65F00 - 0x23100


def loader(src, dst, size, entry, sp):
    """MIPS words: copy size bytes from src to dst, flush the instruction cache, call the program."""
    def li(r, v):
        return [0x3C000000 | r << 16 | v >> 16, 0x34000000 | r << 21 | r << 16 | v & 0xFFFF]
    code = li(8, src) + li(9, dst) + li(10, dst + size)
    code += [0x8D0B0000, 0x25080004, 0xAD2B0000, 0x25290004, 0x152AFFFB, 0]    # lw sw loop, bne
    code += [0x24090044, 0x240A00A0, 0x0140F809, 0]                            # A0(44h) FlushCache
    code += li(29, sp) + li(8, entry) + [0x24040000, 0x0100F809, 0x24050000]   # program(0, 0)
    code += li(8, 0x600D600D) + li(9, 0x80001FFC) + [0xAD280000, 0x1000FFFF, 0]
    return struct.pack('<%dI' % len(code), *code)


def main():
    build, out, bios, cycles, exe = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4], Path(sys.argv[5])
    data = exe.read_bytes()
    if data[:8] != b'PS-X EXE':
        sys.exit('not a PS-X EXE: %s' % exe)
    entry, _, dst, size = struct.unpack_from('<4I', data, 16)
    text = data[2048:2048 + size]
    if len(text) + 256 > SIZE:
        sys.exit('%s: %d bytes do not fit into the BIOS image' % (exe.name, len(text)))
    rom = bytearray(bios.read_bytes())
    at = rom.find(SHELL_START)
    if at < 0 or any(rom[FREE:FREE + len(text) + 256]):
        sys.exit('unexpected OpenBIOS image')
    struct.pack_into('<2I', rom, at, 0x08000000 | (0xBFC00000 + FREE & 0x0FFFFFFF) >> 2, 0)
    code = loader(0xBFC00000 + FREE + 256, dst, len(text) + 3 & ~3, entry, 0x801FFF00)
    rom[FREE:FREE + len(code)] = code
    rom[FREE + 256:FREE + 256 + len(text)] = text
    out.mkdir(parents=True, exist_ok=True)
    (out / 'rom.bin').write_bytes(rom)
    log = out / 'run.log'
    with log.open('w') as f:
        subprocess.run([build / 'sim/Vtb_pocket_boot', '+slot20=%s' % (out / 'rom.bin'), '+outdir=%s' % out, '+tty', '+fast_1sec=2', '+sdram_init=0',
                        '+cycles=' + cycles, '+endmagic=1', '+wr_interval=8', '+frames_every=100000',
                        '+status_every=5000000'], stdout=f, stderr=subprocess.STDOUT, check=False)
    for line in log.read_text(errors='replace').splitlines():
        if line.startswith(('TTY', 'HALT', 'RESULT', 'STUCK', 'RUNAWAY', 'END')):
            print(line[:200])


if __name__ == '__main__':
    main()
