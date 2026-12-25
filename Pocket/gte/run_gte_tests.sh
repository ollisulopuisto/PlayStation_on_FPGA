#!/bin/sh
# run_gte_tests.sh shared|PREPARED_BUILD LOG [failures to print per command]
# The GTE alone against register states recorded on a console: gte_shared.sv, or upstream's module as it
# is in a prepared build. LOG is gte-fuzz/gte_valid_0xc0ffee_50.log from
# https://github.com/JaCzekanski/ps1-tests (MIT), release build-158; not kept in this repository.
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
if [ "$1" = shared ]; then
  out=$(mktemp -d "${TMPDIR:-/tmp}/gte.XXXXXX")/obj; top=gte_shared; def="-CFLAGS -DSHARED"; src=$here/gte_shared.sv
else
  rtl=$1/ps1/rtl/core.sv; out=$1/gte; top=GeometryTransformationEngine; def=
  [ -f "$rtl" ] || { echo "no $rtl"; exit 2; }
  grep -q "NCLIP, .*DCPL" "$rtl" && def="-CFLAGS -DHAVE_CDP"
  src="$rtl $root/mul_s16.v $root/mul_s32.v"
fi
[ -f "$2" ] || { echo "usage: $0 shared|PREPARED_BUILD LOG"; exit 2; }
# shellcheck disable=SC2086  # $def and $src are lists of words
verilator --cc --exe --build -O3 -Wno-fatal -Wno-lint --top-module $top --prefix Vgte $def \
  --Mdir "$out" $src "$here/tb_gte.cpp" -j 2 > "$out.log" 2>&1 || { grep -A3 -i error "$out.log" | head -20; exit 1; }
"$out/Vgte" "$2" "${3:-0}"; rc=$?
[ "$1" != shared ] || "$out/Vgte" random 300000 || rc=1
exit $rc
