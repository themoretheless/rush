#!/bin/sh
# build_interp.sh   builds the reference interpreter of RIR: build/interp and, unless NODBG=1, the checked build/interp.dbg.
#   tests/run_rir.sh 'build/interp --strict'                                          the corpus
#   tests/run_rir.sh -d tests/rir_misuse 'build/interp --strict --steps 100000'       programs with a mistake it must report
#   tools/rirfuzz.py 1 500 --clang                                                    random programs, clang as the second judge
set -e
cd "$(dirname "$0")/.."
mkdir -p build
exec tools/build.sh build/interp compiler/base.r compiler/rir.r compiler/rirtext.r compiler/cfg.r compiler/host1.r \
  compiler/interp.r compiler/tool_interp.r
