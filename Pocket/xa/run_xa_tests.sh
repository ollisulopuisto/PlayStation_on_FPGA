#!/bin/bash
# SPDX-License-Identifier: MIT
# XA decoder against its reference model (Verilator if installed, else Icarus). Prints PASS or FAIL last.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
one() { # name sectors frames attenuators volumes pcm
    local control=0; if [ "$1" = matrix ]; then control=1; fi   # full, flush and pace: once
    local params=(SECTORS="$2" FRAMES="$3" CONTROL="$control" PCM="$6" ATT="32'h$4" VOL="32'h$5")
    if command -v verilator > /dev/null; then       # about ten times faster
        verilator --binary --timing -O3 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style --top-module tb_xa_audio \
            "${params[@]/#/-G}" --Mdir "$tmp/$1" "$here/tb_xa_audio.sv" "$here/xa_audio.sv" > "$tmp/$1.build" 2>&1
        "$tmp/$1/Vtb_xa_audio" "+s=$tmp/$1.sectors.hex" "+w=$tmp/$1.expect.hex"
    else
        iverilog -g2012 -s tb_xa_audio "${params[@]/#/-Ptb_xa_audio.}" -o "$tmp/$1.vvp" "$here/tb_xa_audio.sv" "$here/xa_audio.sv"
        vvp -n "$tmp/$1.vvp" "+s=$tmp/$1.sectors.hex" "+w=$tmp/$1.expect.hex"
    fi | sed "s/^/$1: /" > "$tmp/$1.log"
}
python3 "$here/xa_ref.py" "$tmp" > "$tmp/cases"
while read -r line; do
    # shellcheck disable=SC2086
    one $line &
done < "$tmp/cases"
wait
cat "$tmp"/*.log
n="$(grep -c ': PASS' "$tmp"/*.log | awk -F: '{s+=$2} END {print s}')"
if [ "$n" -eq "$(wc -l < "$tmp/cases")" ]; then echo "PASS xa_audio, $n cases"; else echo "FAIL xa_audio"; exit 1; fi
