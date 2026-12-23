#!/bin/sh
# Builds the tool of the ARM64 back end: build/tool_a64 and, unless NODBG=1, the checked build/tool_a64.dbg
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
c=$here/compiler
mkdir -p "$here/build"
EXTRA="$here/tools/a64_testrt.S" "$here/tools/build.sh" "${1:-$here/build/tool_a64}" \
  $c/base.r $c/rir.r $c/rirtext.r $c/cfg.r $c/obj.r $c/host1.r \
  $c/a64sum.r $c/a64way.r $c/a64pre.r $c/a64enc.r $c/a64mir.r $c/a64cut.r $c/a64sel.r $c/a64int.r $c/a64mem.r $c/a64flt.r $c/a64fun.r \
  $c/a64live.r $c/a64ra.r $c/a64mov.r $c/a64frm.r $c/a64lay.r $c/a64out.r $c/a64emit.r $c/a64.r $c/a64load.r $c/tool_a64.r
