#!/bin/sh
# build_prove.sh   build/tool_prove (compiler/tool_prove.r): the obligations of a program and what is left of them. NODBG=1 leaves out the checked build
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
. tools/parts.sh
exec tools/build.sh build/tool_prove $BASE $FRONT $C/low_about.r $(echo $PROVE | tr ' ' '\n' | grep -v oblig_give) $C/tool_prove.r
