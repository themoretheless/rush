#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
runtime=${1:-rush2/build/runtime.a}
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/*.o "$tmp"/test; rmdir "$tmp"' EXIT
for f in simd matvec gather vectors scatter; do
    clang -c -Isrc/compiler -Isrc/kernels -march=armv8.2-a+dotprod+crc src/kernels/$f.S -o "$tmp/$f.o"
done
rename=()
for f in io_concat8 io_gather8 io_ramp64 io_token8 io_words8 asm_u8_count_records; do
    rename+=("-Drush_$f=rk_$f")
done
for test in tests/c/{packed,gather_alias}.c; do
    clang -O3 -Iinclude "${rename[@]}" "$test" "$runtime" -o "$tmp/test"
    "$tmp/test" >&2
done
clang -O3 -Wall -Werror rush2/tests/packed_parity.c "$tmp"/*.o "$runtime" -lm -o "$tmp/test"
"$tmp/test"
