#!/bin/sh
# run_gte_tests.sh PREPARED_BUILD LOG [failures to print]
# GTE module alone against register states recorded on a console. LOG is gte-fuzz/gte_valid_0xc0ffee_50.log from
# https://github.com/JaCzekanski/ps1-tests (MIT), release build-158; not kept in this repository.
set -e
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd); rtl=$1/ps1/rtl/core.sv; out=$1/gte
[ -f "$rtl" ] && [ -f "$2" ] || { echo "usage: $0 PREPARED_BUILD LOG"; exit 2; }
grep -q "NCLIP, .*DCPL" "$rtl" && def="-CFLAGS -DHAVE_CDP" || def=
# shellcheck disable=SC2086  # $def is empty or two words
verilator --cc --exe --build -O3 -Wno-fatal -Wno-lint --top-module GeometryTransformationEngine --prefix Vgte $def \
  --Mdir "$out" "$rtl" "$root/mul_s16.v" "$root/mul_s32.v" "$here/tb_gte.cpp" -j 2 > "$out.log" 2>&1 || { grep -A3 -i error "$out.log" | head -20; exit 1; }
"$out/Vgte" "$2" "${3:-0}"
