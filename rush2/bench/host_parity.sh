#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp/ref" "$tmp/test" "$tmp/cast.onnx"; rmdir "$tmp"' EXIT
PYTHONPATH=bench python3 -c 'from ort_cast import model;import sys;sys.stdout.buffer.write(model())' >"$tmp/cast.onnx"
clang -Wall -Werror -O2 -I../src/compiler -I../src/kernels -I../src/runtime \
    tests/host_parity.c tests/host_reference.{c,S} ../src/kernels/{metal,ort}.S \
    ../src/runtime/host_lib.S -o "$tmp/ref"
clang -Wall -Werror -O2 tests/host_parity.c "${1:-build/runtime.a}" -o "$tmp/test"
echo Rush1
"$tmp/ref" "$tmp/cast.onnx"
echo Rush2
"$tmp/test" "$tmp/cast.onnx"
