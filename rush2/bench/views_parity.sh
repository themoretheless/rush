#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/*.o "$tmp"/test; rmdir "$tmp"' EXIT
for f in simd vectors bitmaps topk; do
    clang -c -Isrc/compiler -Isrc/kernels -march=armv8.2-a+dotprod+crc src/kernels/$f.S -o "$tmp/$f.o"
done
clang -Wall -Werror -O3 rush2/tests/views_parity.c "$tmp"/*.o "${1:-rush2/build/runtime.a}" -o "$tmp/test"
"$tmp/test"
