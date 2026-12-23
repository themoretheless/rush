#!/bin/sh
# Builds the ARM64 back end, the image writer and the runtime into one tool and runs the programs
# of tests/image/rir with it.
# usage: tests/image/rir.sh [WORD...]    RUSH1 = a built Rush 1 tree (tools/build.sh)
set -e
cd "$(dirname "$0")/../.."
if [ ! -f compiler/a64.r ] || [ ! -d runtime/arm64 ]; then
  echo "the back end (compiler/a64*.r) or the runtime (runtime/arm64) is not in this tree"
  exit 2
fi
mkdir -p build
c=compiler
EXTRA=$(ls runtime/arm64/*.S | tr '\n' ' ') tools/build.sh build/tool_rir $c/base.r $c/rir.r $c/rirtext.r $c/cfg.r $c/obj.r $c/host1.r \
  $(ls $c/a64*.r | grep -v 'a64load\.r') $c/image.r $c/macho.r $c/elf.r $c/elf_names.r $c/tool_rir.r
exec python3 tests/image/rir.py "$@"
