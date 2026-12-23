#!/bin/sh
# run.sh run FILE.rir   one program as x86-64 code, in the way run_rir.sh, rirreduce.py and rirfuzz.py call a tool; LEVEL = raw, 0, 1
here=$(cd "$(dirname "$0")/../.." && pwd)
pack=$(mktemp)
"${TOOL_X64:-$here/build/tool_x64}" pack "${LEVEL:-raw}" "$2" > "$pack" </dev/null || { rm -f "$pack"; exit 3; }
out=$(arch -x86_64 "$here/build/x64_loader" "$pack" </dev/null)
rm -f "$pack"
code=${out##*exit }
printf '%s\n' "$out" | sed -e '/^== /d' -e '$d'
exit "$code"
