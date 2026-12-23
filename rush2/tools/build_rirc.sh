#!/bin/sh
# build_rirc.sh   builds the back end as a program of its own (compiler/rirc.r): build/rirc and, unless NODBG=1, the checked build/rirc.dbg
set -e
cd "$(dirname "$0")/.."
mkdir -p build
. tools/parts.sh
runtime_objects
EXTRA="$(ls build/runtime/*.o) build/inside.o" exec tools/build.sh build/rirc $BASE $IR $BACK $C/rirc.r
