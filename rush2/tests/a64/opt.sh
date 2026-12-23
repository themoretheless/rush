#!/bin/sh
# opt.sh run FILE.rir: the program after the optimiser, compiled and run by the ARM64 back end. Works as a tool for
# tests/run_rir.sh, tools/rirfuzz.py and random.sh. Needs build/opt and build/tool_a64 (or $OPT, $TOOL).
cd "$(dirname "$0")/../.." || exit 2
file=$(mktemp "${TMPDIR:-/tmp}/opt.XXXXXX") || exit 2
trap 'rm -f "$file"' EXIT
"${OPT:-build/opt}" print "$2" --fast > "$file" || exit 2
"${TOOL:-build/tool_a64}" run "$file"
