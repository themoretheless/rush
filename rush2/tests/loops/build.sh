#!/bin/sh
# Builds the tool of the loop passes (build/tool_loops and .dbg) and the evaluator of the tests (build/eval)
set -e
cd "$(dirname "$0")/../.."
mkdir -p build
export RUSH1=${RUSH1:-$PWD/../../seed}
[ build/eval -nt tests/loops/eval.c ] || clang -O2 -Wall -o build/eval tests/loops/eval.c
. tools/parts.sh
tools/build.sh build/tool_loops $BASE $IR $OPT $C/tool_loops.r
