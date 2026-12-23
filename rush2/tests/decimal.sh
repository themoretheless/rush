#!/bin/sh
# Tests of std/core/decimal.rush, the digits behind print, f-strings and T.parse, as machine code: its examples and tests, many numbers there and
# back, then sampled numbers and texts against exact arithmetic (tests/std/decimal). Other seeds: SEED=n; more numbers: COUNT=n
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-2048}; export RUSH_MEMORY_MB
run="$here/build/rush run --std $here/std"; bad=0
python3 tools/native.py decimal >$out/tests </dev/null || bad=1
mkdir $out/p; cp tests/std/decimal/round.rush $out/p
nice -n 15 $run $out/p/round.rush >$out/round </dev/null 2>&1; [ "$(cat $out/round)" = "0 wrong" ] || bad=1
for w in write fixed parse; do nice -n 15 python3 tests/std/decimal/check.py $w ${COUNT:-1000} ${SEED:-1} --run "$run" >$out/$w 2>&1 </dev/null || bad=1; done
[ $bad = 0 ] || { cat $out/* 2>/dev/null; echo "decimal: FAILED"; exit 1; }
echo "$(tail -1 $out/tests); there and back: $(cat $out/round); $(tail -1 $out/write), $(tail -1 $out/fixed), $(tail -1 $out/parse)"
