#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/*.o "$tmp"/test "$tmp"/math_cases.inc; rmdir "$tmp"' EXIT
awk '/^ +RUSH_MATH /{sub(",","",$2); print "RUSH_MATH(" $2 "," $3 ")"}' src/kernels/math_functions.inc >"$tmp/math_cases.inc"
for f in matvec math; do
    clang -c -Isrc/compiler -Isrc/kernels -march=armv8.2-a+dotprod+crc src/kernels/$f.S -o "$tmp/$f.o"
done
clang -Wall -Werror -O3 -I"$tmp" rush2/tests/matrix_parity.c "$tmp"/*.o "${1:-rush2/build/runtime.a}" -lm -o "$tmp/test"
"$tmp/test"
