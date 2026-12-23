#!/bin/sh
# Builds the image writer with the small runtime of these tests and runs them.
# usage: tests/image/run.sh [WORD...]    RUSH1 = a built Rush 1 tree (tools/build.sh)
set -e
cd "$(dirname "$0")/../.."
mkdir -p build
EXTRA=tests/image/runtime.S tools/build.sh build/tool_image compiler/base.r compiler/rir.r compiler/obj.r \
    compiler/host1.r compiler/image.r compiler/macho.r compiler/elf.r compiler/elf_names.r compiler/objtext.r compiler/tool_image.r
exec python3 tests/image/test.py "$@"
