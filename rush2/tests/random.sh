#!/bin/sh
# random.sh   random programs of RIR in five ways: interpreter, behind the optimiser, machine code of the module as it is, of level 0, of level 1
#   tests/random.sh [FIRST] [COUNT] [options of tools/rirgen.py]     default 1 100 --again; RIRC = another build of rirc
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
first=${1:-1}; count=${2:-100}; [ $# -gt 0 ] && shift; [ $# -gt 0 ] && shift; [ $# = 0 ] && set -- --again
rirc=${RIRC:-build/rirc}; [ -x "$rirc" ] || sh tools/build_rirc.sh >/dev/null 2>&1; { [ -x build/interp ] && [ -z "$(find compiler/rir*.r compiler/interp.r -newer build/interp)" ]; } || sh tools/build_interp.sh >/dev/null 2>&1
d=build/random/$$; rm -rf $d; mkdir -p $d; trap 'rm -rf $d' EXIT
python3 tools/rirgen.py $first --count $count --dir $d "$@" || exit 1
python3 - $d <<'P' || exit 1
"""Puts what the reference interpreter says into the head of each program"""
import pathlib, subprocess, sys
for f in sorted(pathlib.Path(sys.argv[1]).glob("*.rir")):
    r = subprocess.run(["build/interp", "run", str(f), "--strict"], capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
    head = []
    for x in r.stdout.splitlines():
        head.append("; trap: " + x[10:] if x.startswith("trap site ") else "; expect: " + x[2:] if x.startswith("= ") else "; out: " + x)
    f.write_text("\n".join(head) + "\n" + f.read_text())
P
mkdir -p build/random/bad
ls $d/*.rir | xargs -n 50 $rirc corpus --strict --jobs 2 >$d/said 2>&1
grep "^FAILED" $d/said | cut -c1-160 | head -10
for f in $(grep "^FAILED" $d/said | sed 's/^FAILED //; s/,.*//' | sort -u); do cp $f build/random/bad/; done
bad=$(grep "^FAILED" $d/said | sed 's/,.*//' | sort -u | wc -l)
all=$(grep -h "programs in five ways" $d/said | awk '{n += $1} END {print n + 0}')
echo "random: $all programs, $((bad)) differ (kept in build/random/bad)"
[ "$all" = "$count" ] && [ "$bad" -eq 0 ]
