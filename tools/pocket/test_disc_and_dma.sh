#!/usr/bin/env bash
# Behaviour of SFL+ modules, translated with sflc:
# Cache_D (invalidation by DMA bursts), DMA_OTC (list contents for every burst length) and CDROM_controller (GetID).
# cdrom_tracks: the same controller with the Pocket fixes: CD audio, positions, loading while the CPU runs.
# Usage: tools/pocket/test_disc_and_dma.sh cache_d|dma_otc|cdrom_getid|cdrom_tracks [disc without a track list: 0]
set -eu
cd "$(dirname "$0")/../.."
work="$(mktemp -d "${TMPDIR:-/tmp}/pocket_sflp.XXXXXX")"
trap 'rm -rf "$work"' EXIT
python3 tools/pocket/prepare_core_sources.py "$work/src" > "$work/prepare.log"
sfl() { (cd "$work/src" && python3 -I "$OLDPWD/tools/sflc/sflc.py" --register-banks "$1.sflp" > "$work/$1.sv"); }
case "$1" in
    cache_d)
        python3 -I tools/sflc/sflc.py Cache_D.sflp > "$work/Cache_D.sv"
        iverilog -g2012 -s tb_cache_d -o "$work/tb" "$work/Cache_D.sv" tools/pocket/tests/tb_cache_d.sv ;;
    dma_otc)
        sfl DMA_OTC
        iverilog -g2012 -s tb_dma_otc -o "$work/tb" "$work/DMA_OTC.sv" tools/pocket/tests/tb_dma_otc.sv ;;
    cdrom_getid)
        sfl CDROM_controller; sfl ram_8x2352
        iverilog -g2012 -s tb_cdrom_getid -o "$work/tb" "$work/CDROM_controller.sv" "$work/ram_8x2352.sv" \
            bcd_btoi.v bcd_itob.v tools/pocket/tests/tb_cdrom_getid.sv ;;
    cdrom_tracks)
        python3 - "$work/src" CDROM_controller.sflp ram_8x2352.sflp <<'PY'
import json, sys
from pathlib import Path
sys.path.insert(0, 'tools/pocket')
import prepare_ps1_project as project
fixes = json.loads(project.FIXES.read_text())['fixes']
for name in sys.argv[2:]:
    path = Path(sys.argv[1]) / name
    data, _ = project.patch(path.read_bytes(), [f for f in fixes if f['file'] == name], name)
    # the wait for the first sector, 11 ms, takes Icarus half a minute each time
    assert name != 'CDROM_controller.sflp' or data.count(b'0x006E400') == 1
    path.write_bytes(data.replace(b'0x006E400', b'0x0006E40'))
PY
        sfl CDROM_controller; sfl ram_8x2352
        iverilog -g2012 -s tb_cdrom_tracks -P "tb_cdrom_tracks.LIST=${2:-1}" -o "$work/tb" "$work/CDROM_controller.sv" \
            "$work/ram_8x2352.sv" bcd_btoi.v bcd_itob.v tools/pocket/tests/tb_cdrom_tracks.sv ;;
    *) echo "unknown test: $1" >&2; exit 2 ;;
esac
vvp -n "$work/tb"
