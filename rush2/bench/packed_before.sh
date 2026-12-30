#!/bin/bash
# Compare a saved Rush 2 runtime with current ARM64 sources in one process.
# Current objects get a distinct symbol prefix. The old archive stays intact.
set -euo pipefail
cd "$(dirname "$0")/.."
before=${1:-build/packed-9256c87/runtime.a}
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/*.o "$tmp"/test; rmdir "$tmp"' EXIT
for src in runtime/arm64/packed_*.S; do
    sed 's/^FUNC rk_/FUNC next_/' "$src" |
        clang -arch arm64 -Iruntime/arm64 -x assembler-with-cpp -c - -o "$tmp/$(basename "$src").o"
done
sed -e 's/rk_##/next_##/g' -e 's/rush_##/rk_##/g' \
    -e 's/rush1_ns,rush2_ns/before_ns,after_ns/' tests/packed_parity.c |
    clang -O3 -Wall -Werror -x c - -x none "$tmp"/*.o "$before" -lm -o "$tmp/test"
"$tmp/test"
