#!/bin/sh
# Measures the kernels against clang -O3: kernels.sh [NAME-PART] [ELEMENTS]
# Needs build/opt (tools/build_opt.sh), the ARM64 back end in A64 and a C compiler
set -e
here=$(cd "$(dirname "$0")/../../.." && pwd)
b=$here/build
A64=${A64:-$b/a64src/build/tool_a64}
python3 "$here/tests/loops/kernels/kernels.py" > "$b/kernels.rir"
"$b/opt" print "$b/kernels.rir" > "$b/kernels.opt.rir"
"$A64" asm "$b/kernels.opt.rir" > "$b/kernels.s"
clang -c -o "$b/kernels_r.o" "$b/kernels.s"
clang -O2 -c -o "$b/bench.o" "$here/tests/loops/kernels/bench.c"
clang -O3 -ffp-contract=off -mcpu=apple-m4 -c -o "$b/kernels_c.o" "$here/tests/loops/kernels/kernels.c"
clang -o "$b/bench" "$b/bench.o" "$b/kernels_c.o" "$b/kernels_r.o"
"$b/bench" "$@"
