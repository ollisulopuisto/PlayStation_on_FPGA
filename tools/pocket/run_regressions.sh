#!/usr/bin/env bash
# Run the bounded Pocket HDL regressions with Icarus Verilog.
#
# Usage: tools/pocket/run_regressions.sh [LOG_DIR]
#
# Builds each bench in a temporary directory, keeps per-test logs in LOG_DIR
# (default: a new temporary directory, printed at the end), and exits nonzero
# if any compile or simulation step fails. No waveforms are dumped.
# Covers isolated behavioral benches only; not a full-system or hardware test.
#
# Benches run concurrently (each compile+sim is independent) and results are
# reported in a fixed order once all of them finish. Set REGRESSION_JOBS=1 to
# force serial execution, e.g. on a single-core machine.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

# Check tools before creating any files, so an empty PATH is reported cleanly.
for tool in iverilog vvp; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "ERROR: required tool not found in PATH: $tool" >&2
        exit 2
    fi
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pocket_regress.XXXXXX")" || exit 2
LOG_DIR="${1:-$WORK/logs}"
mkdir -p "$LOG_DIR" || exit 2
STATUS_DIR="$WORK/status"
mkdir -p "$STATUS_DIR" || exit 2

# One worker per bench: compile + sim, then record the verdict in a status
# file. Nothing here may touch shared state; the main shell only reads the
# status files after wait.
run_test() {
    local name="$1"; shift
    local log="$LOG_DIR/$name.log"
    if ! "$@" > "$log" 2>&1; then
        echo "FAIL (exit status or compile error)" > "$STATUS_DIR/$name"
        return
    fi
    if grep -q '^PASS' "$log"; then
        grep -m1 '^PASS' "$log" > "$STATUS_DIR/$name"
    else
        echo "FAIL (no PASS line)" > "$STATUS_DIR/$name"
    fi
}

cd "$ROOT" || exit 2

# Memory frontend at the documented parameter sets (see docs/POCKET_IMPLEMENTATION.md).
MEM_SRC=(-c Pocket/rtl/psx_mem.f Pocket/tb/tb_psx_mem.sv)
mem_params=(
    "default:"
    "min:-Ptb_psx_mem.N=1 -Ptb_psx_mem.URGENT_MAX=0 -Ptb_psx_mem.TAGW=1"
    "wide:-Ptb_psx_mem.N=7 -Ptb_psx_mem.URGENT_MAX=1 -Ptb_psx_mem.TAGW=5"
)

# Fixed report order; tests are launched in this order too.
TESTS=()

launch_test() {
    local name="$1"; shift
    TESTS+=("$name")
    if [ "${REGRESSION_JOBS:-0}" = 1 ]; then
        run_test "$name" "$@"
    else
        run_test "$name" "$@" &
    fi
}

for entry in "${mem_params[@]}"; do
    label="${entry%%:*}"
    # shellcheck disable=SC2086
    params="${entry#*:}"
    out="$WORK/tb_psx_mem_$label.vvp"
    # shellcheck disable=SC2086
    launch_test "psx_mem_$label" sh -c \
        "iverilog -g2012 -s tb_psx_mem $params -o '$out' ${MEM_SRC[*]} && vvp -n '$out' +seed=3 +cycles=6000"
done

out="$WORK/tb_ram.vvp"
launch_test ram_320x240x15_dp sh -c \
    "iverilog -g2012 -s tb_ram_320x240x15_dp -o '$out' Pocket/rtl/ram_320x240x15_dp.sv Pocket/tb/tb_ram_320x240x15_dp.sv && vvp -n '$out' +seed=3"

out="$WORK/tb_sram.vvp"
launch_test sram_ctrl sh -c \
    "iverilog -g2012 -s tb_sram_ctrl -o '$out' Pocket/rtl/sram_ctrl.sv Pocket/tb/tb_sram_ctrl.sv && vvp -n '$out' +seed=3 +ops=4000"

out="$WORK/tb_bcd_itob.vvp"
launch_test bcd_itob sh -c \
    "iverilog -g2012 -s tb_bcd_itob -o '$out' bcd_itob.v tools/pocket/tests/tb_bcd_itob.sv && vvp -n '$out'"

out="$WORK/tb_bcd_btoi.vvp"
launch_test bcd_btoi sh -c \
    "iverilog -g2012 -s tb_bcd_btoi -o '$out' bcd_btoi.v tools/pocket/tests/tb_bcd_btoi.sv && vvp -n '$out'"

out="$WORK/tb_pocket_gamepad_ctrl.vvp"
launch_test pocket_gamepad_ctrl sh -c \
    "iverilog -g2012 -s tb_pocket_gamepad_ctrl -o '$out' Pocket/rtl/pocket_gamepad_ctrl.sv Pocket/tb/tb_pocket_gamepad_ctrl.sv && vvp -n '$out'"

for name in cache_d dma_otc cdrom_getid; do
    launch_test "$name" tools/pocket/test_disc_and_dma.sh "$name"
done

launch_test cdrom_tracks tools/pocket/test_disc_and_dma.sh cdrom_tracks 1
launch_test cdrom_no_tracks tools/pocket/test_disc_and_dma.sh cdrom_tracks 0
launch_test ps1_cue python3 -I tools/pocket/test_ps1_cue.py

# XA audio decoder against its reference model.
launch_test xa_audio Pocket/xa/run_xa_tests.sh

wait

failures=0
for name in "${TESTS[@]}"; do
    echo "== $name"
    verdict="$(cat "$STATUS_DIR/$name")"
    case "$verdict" in
        PASS*) echo "   $verdict" ;;
        *)     echo "   $verdict, log: $LOG_DIR/$name.log"
               tail -n 30 "$LOG_DIR/$name.log" | sed 's/^/   | /'
               failures=$((failures + 1)) ;;
    esac
done

echo
echo "Logs: $LOG_DIR"
if [ "$failures" -ne 0 ]; then
    echo "RESULT: $failures regression(s) failed"
    exit 1
fi
echo "RESULT: all regressions passed"
exit 0
