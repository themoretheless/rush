#!/bin/sh
# make.sh   makes cases.xz for check.py: all kernels of tests/gpu and those of the programs in tests/gpu/rush, every level.
# Needs build/tool_cuda (tests/ptx.sh) and build/rush (tools/build_rush.sh)
cd "$(dirname "$0")/../../.." || exit 1
python3 tests/gpu/rush/make.py build/rush build/tool_cuda build/ptx-programs || exit 1
build/tool_cuda x w tests/gpu/*.rir tests/gpu/ptx/*.rir build/ptx-programs/*.rir </dev/null >build/cases.txt || exit 1
xz -9e -c build/cases.txt >tests/gpu/card/cases.xz && echo "$(grep -c '^case ' build/cases.txt) launches, $(wc -c <tests/gpu/card/cases.xz) bytes"
