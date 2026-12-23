#!/bin/sh
# build_rush.sh   builds the compiler (compiler/rush.r): build/rush and, unless NODBG=1, the checked build/rush.dbg
set -e
cd "$(dirname "$0")/.."
mkdir -p build
. tools/parts.sh
runtime_objects
library_object
snap_source
server_files
EXTRA="$(ls build/runtime/*.o) build/inside.o build/library.o build/home.o build/cell.o" VALUES=tools/values.sh exec tools/build.sh build/rush $BASE $FRONT $IR $MEMORY $PROVE $LOWER $BACK $SNAP $C/job.r $SERVER $C/probe0.r $GPU $C/rush_kernel.r $C/rush.r
