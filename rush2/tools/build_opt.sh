#!/bin/sh
# build_opt.sh   builds the development tool of the optimiser: build/opt and, unless NODBG=1, the checked build/opt.dbg
set -e
cd "$(dirname "$0")/.."
mkdir -p build
. tools/parts.sh
C=compiler
exec tools/build.sh build/opt $C/base.r $C/rir.r $C/rirtext.r $C/cfg.r $C/host1.r $C/interp.r $OPT $C/tool_opt.r
