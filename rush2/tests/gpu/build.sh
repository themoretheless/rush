#!/bin/sh
# build.sh FOLDER PROGRAM...   the runtime and test programs, tests/gpu/PROGRAM.c, window: tests/window/window.m, into FOLDER
cd "$(dirname "$0")/../.." || exit 1
O=$1; shift; mkdir -p "$O"; objects=
for p in $(sed -n 's/^parts="\(.*\)"$/\1/p' tests/rt/run.sh) gpu window; do
  s=runtime/arm64/$p.S; objects="$objects $O/$p.o"
  [ -n "$(find $s runtime/arm64/*.inc -newer "$O/$p.o" 2>/dev/null)" ] || [ ! -f "$O/$p.o" ] || continue
  clang -c $s -o "$O/$p.o" || exit 1
done
for p in code regs; do clang -I runtime/arm64 -c tests/rt/$p.S -o "$O/$p.o" || exit 1; done
for p in "$@"; do
  [ $p = window ] && { clang -O1 -g -w -Itests/rt -o "$O/window" tests/window/window.m $objects "$O/code.o" "$O/regs.o" -framework AppKit -framework Metal -framework QuartzCore || exit 1; continue; }
  clang -O1 -g -w -Itests/rt -Itests/gpu -o "$O/$p" tests/gpu/$p.c $objects "$O/code.o" "$O/regs.o" || exit 1
done
