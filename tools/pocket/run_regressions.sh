#!/usr/bin/env bash
# Run the bounded Pocket regressions: HDL benches with Icarus Verilog, and every
# Python test of tools/pocket and tools/sflc.
#
# Usage: tools/pocket/run_regressions.sh [LOG_DIR]
#
# Builds each bench in a temporary directory, keeps per-test logs in LOG_DIR
# (default: a new temporary directory, printed at the end), and exits nonzero
# if any compile or simulation step fails. No waveforms are dumped.
# Covers isolated behavioral benches only; not a full-system or hardware test.
#
# Tests run concurrently (each compile+sim is independent) and results are
# reported in a fixed order once all of them finish. Set REGRESSION_JOBS=1 to
# force serial execution, e.g. on a single-core machine.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

# Check tools before creating any files, so an empty PATH is reported cleanly.
for tool in iverilog vvp python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "ERROR: required tool not found in PATH: $tool" >&2
        exit 2
    fi
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pocket_regress.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
LOG_DIR="${1:-$(mktemp -d "${TMPDIR:-/tmp}/pocket_regress_logs.XXXXXX")}"
mkdir -p "$LOG_DIR" || exit 2
LOG_DIR="$(cd "$LOG_DIR" && pwd)" || exit 2  # the tests run from ROOT
STATUS_DIR="$WORK/status"
mkdir -p "$STATUS_DIR" || exit 2

# One worker per test: run it, then record the verdict in a status file.
# Nothing here may touch shared state; the main shell only reads the status
# files after wait.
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

# Fixed report order; tests are launched in this order too.
TESTS=()

launch_test() {
    local name="$1"; shift
    case " ${TESTS[*]-} " in
        *" $name "*) echo "ERROR: two tests are called $name" >&2; exit 2 ;;
    esac
    TESTS+=("$name")
    if [ "${REGRESSION_JOBS:-0}" = 1 ]; then
        run_test "$name" "$@"
    else
        run_test "$name" "$@" &
    fi
}

# bench NAME TOP "SIMULATION ARGUMENTS" [iverilog options and sources ...]
# shellcheck disable=SC2329  # called through run_test
bench() {
    local vvp_file="$WORK/$1.vvp" top="$2" args="$3"; shift 3
    # shellcheck disable=SC2086  # the arguments are words
    iverilog -g2012 -s "$top" -o "$vvp_file" "$@" && vvp -n "$vvp_file" $args
}
launch_bench() { launch_test "$1" bench "$@"; }

# shellcheck disable=SC2329  # called through run_test
python_test() { python3 "$@" && echo "PASS $1"; }

# Memory frontend at the documented parameter sets (see docs/POCKET_IMPLEMENTATION.md).
MEM=(-c Pocket/rtl/psx_mem.f Pocket/tb/tb_psx_mem.sv)
launch_bench psx_mem_default tb_psx_mem "+seed=3 +cycles=6000" "${MEM[@]}"
launch_bench psx_mem_min tb_psx_mem "+seed=3 +cycles=6000" \
    -Ptb_psx_mem.N=1 -Ptb_psx_mem.URGENT_MAX=0 -Ptb_psx_mem.TAGW=1 "${MEM[@]}"
launch_bench psx_mem_wide tb_psx_mem "+seed=3 +cycles=6000" \
    -Ptb_psx_mem.N=7 -Ptb_psx_mem.URGENT_MAX=1 -Ptb_psx_mem.TAGW=5 "${MEM[@]}"

launch_bench ram_320x240x15_dp tb_ram_320x240x15_dp "+seed=3" \
    Pocket/rtl/ram_320x240x15_dp.sv Pocket/tb/tb_ram_320x240x15_dp.sv
launch_bench sram_ctrl tb_sram_ctrl "+seed=3 +ops=4000" Pocket/rtl/sram_ctrl.sv Pocket/tb/tb_sram_ctrl.sv
launch_bench bcd_itob tb_bcd_itob "" bcd_itob.v tools/pocket/tests/tb_bcd_itob.sv
launch_bench bcd_btoi tb_bcd_btoi "" bcd_btoi.v tools/pocket/tests/tb_bcd_btoi.sv
launch_bench pocket_gamepad_ctrl tb_pocket_gamepad_ctrl "" \
    Pocket/rtl/pocket_gamepad_ctrl.sv Pocket/tb/tb_pocket_gamepad_ctrl.sv

for name in cache_d dma_otc cdrom_getid; do
    launch_test "$name" tools/pocket/test_disc_and_dma.sh "$name"
done

launch_test cdrom_tracks tools/pocket/test_disc_and_dma.sh cdrom_tracks 1
launch_test cdrom_no_tracks tools/pocket/test_disc_and_dma.sh cdrom_tracks 0
launch_test ps1_cue python3 -I tools/pocket/test_ps1_cue.py

# XA audio decoder against its reference model.
launch_test xa_audio Pocket/xa/run_xa_tests.sh

# Diagnostic core, the SFL+ compiler, and every test_*.py (a new one needs no line here).
launch_test diagnostic python_test tools/pocket/run_diagnostic.py --timeout-seconds 300
launch_test sflc python_test tools/sflc/tests/run_tests.py
for test in tools/pocket/test_*.py tools/sflc/tests/test_*.py; do
    launch_test "$(basename "$test" .py)" python_test "$test"
done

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
