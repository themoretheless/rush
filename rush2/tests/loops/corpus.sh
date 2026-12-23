#!/bin/sh
# Every file of tests/loops/rir before and after the passes: corpus.sh [PASSES] [TOOL]
here=$(cd "$(dirname "$0")/../.." && pwd)
passes=${1:-lv}
tool=${2:-$here/build/tool_loops.dbg}
out=$here/build/corpus
mkdir -p "$out"
pairs=
for f in "$here"/tests/loops/rir/*.rir; do pairs="$pairs $f $out/$(basename "$f" .rir).opt"; done
"$tool" "$passes" $pairs < /dev/null && "$here/build/eval" -l3000000 -d -q $pairs < /dev/null
