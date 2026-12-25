#!/usr/bin/env python3
"""Compare the GPUs of two prepared projects (Pocket/build/<name>) on random command lists.

  python3 -I Pocket/sim/gpu/run_gpu_pair.py REFERENCE NEW [verilator -G arguments, e.g. -GKIND=1 -GLOCK=0]

REFERENCE and NEW are prepared projects or directories with the .sflp files. Needs Verilator 5.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SFLC = HERE.parents[2] / 'tools/sflc/sflc.py'


def translate(where: Path, prefix: str, out: Path) -> Path:
    if (where / 'ps1/sfl').is_dir():
        where = where / 'ps1/sfl'
    text = subprocess.run([sys.executable, '-I', str(SFLC), '--hierarchy', 'GraphicProcessingUnit.sflp'], cwd=where,
                          check=True, capture_output=True, text=True).stdout
    for name in re.findall(r'^module (\w+)', text, re.M):
        text = re.sub(r'\b%s\b' % name, prefix + name, text)
    (out / (prefix + 'gpu.sv')).write_text(text)
    return where


def main() -> int:
    ref, new = (Path(p).resolve() for p in sys.argv[1:3])
    with tempfile.TemporaryDirectory(prefix='gpu_pair.') as tmp:
        out = Path(tmp)
        lib = translate(ref, 'ref_', out)
        translate(new, 'new_', out)
        prims = [str(lib / n) for n in ('compare_s11.v', 'mul_s11.v', 'mul_s18s16.v', 'mul_s26s16.v')]
        subprocess.run(['verilator', '--binary', '--timing', '-j', '3', '-O3', '--x-initial', 'unique', '-Wno-fatal', '-Wno-lint',
                        '-Wno-style', '-Wno-MULTIDRIVEN', '-Wno-TIMESCALEMOD', '--top-module', 'tb_gpu_pair', *sys.argv[3:],
                        '--Mdir', str(out / 'v'), str(HERE / 'tb_gpu_pair.sv'), str(out / 'ref_gpu.sv'), str(out / 'new_gpu.sv'),
                        *prims], check=True, stdout=subprocess.DEVNULL)
        return subprocess.run([str(out / 'v/Vtb_gpu_pair')], check=False).returncode


if __name__ == '__main__':
    sys.exit(main())
