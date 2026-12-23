#!/bin/sh
# pre.sh run FILE.rir: the program after the changes that the ARM64 back end makes to the RIR (tool_a64 pre), run by the
# reference interpreter in strict mode. Works as a tool for tests/run_rir.sh, tools/rirfuzz.py and random.sh.
# Needs build/tool_a64 and build/interp.
cd "$(dirname "$0")/../.." || exit 2
file=$(mktemp "${TMPDIR:-/tmp}/pre.XXXXXX") || exit 2
trap 'rm -f "$file"' EXIT
"${TOOL:-build/tool_a64}" pre "$2" > "$file" || exit 2
build/interp run "$file" --strict
