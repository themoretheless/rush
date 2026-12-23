#!/bin/sh
# Builds the tool of the x86-64 back end, build/tool_x64 and, unless NODBG=1, the checked build/tool_x64.dbg, and the
# program for x86-64 processors that runs what it compiles, build/x64_loader
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
c=$here/compiler
mkdir -p "$here/build"
clang -arch x86_64 -O1 -mavx2 "$here/tests/x64/loader.c" -o "$here/build/x64_loader"
cd "$here"
. tools/parts.sh
x64="obj a64sum a64way a64pre a64enc a64mir a64cut a64sel a64int a64mem a64flt a64fun a64live a64ra a64mov a64frm a64lay a64out a64emit a64
  x64enc x64mir x64sel x64int x64mem x64flt x64vec x64fun x64live x64ra x64mov x64frm x64lay x64out x64emit x64 tool_x64"
tools/build.sh "${1:-build/tool_x64}" $BASE $IR $OPT $C/interp.r $(for f in $x64; do echo $C/$f.r; done)
