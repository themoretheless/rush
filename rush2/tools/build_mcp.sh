#!/bin/sh
# build_mcp.sh   builds the server for agents with the whole compiler inside: build/rush-mcp, and build/rush-mcp.dbg unless NODBG=1
#   RUSH_HOME=. build/rush-mcp mcp      speaks the protocol on standard input and output; RUSH_HOME: the folder with spec/ and agent/
set -e
cd "$(dirname "$0")/.."
mkdir -p build
T=tests/mcp
. tools/parts.sh
eval "$(sed -n '/^WHOLE=/,/mcpmain.r"$/p' tests/mcp.sh)"
runtime_objects
library_object
python3 tools/front_copy.py build/front_copy.r
clang -arch arm64 -c tools/cell_arm64.S -o build/cell.o
EXTRA="$(ls build/runtime/*.o) build/inside.o build/library.o build/cell.o" exec tools/build.sh build/rush-mcp $WHOLE $SERVER $C/probe0.r $C/mcpalone.r
