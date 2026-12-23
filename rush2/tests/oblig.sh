#!/bin/sh
# oblig.sh   the way from programs to proofs: every program of tests/prove/ok and bad has the outcomes that it says (//~ outcome kind at the end of a
#            line; what is not said has to be proved), in both builds; then some random programs against their truth.
#   tests/oblig.sh            tests/oblig.sh long      ten times as many random programs, and every repaired hole is taken out again
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
export RUSH_MEMORY_MB=2000 PYTHONDONTWRITEBYTECODE=1
. tools/parts.sh
if [ ! -x build/tool_prove ] || [ ! -x build/tool_prove.dbg ] || [ -n "$(find compiler std/core -newer build/tool_prove.dbg -type f 2>/dev/null | head -1)" ]; then
  sh tools/build_prove.sh >build/oblig.log 2>&1 || { head -5 build/oblig.log; echo "oblig: 0 passed, 1 failed"; exit 1; }
fi
good=0; bad=0
for p in tests/prove/ok/*.rush tests/prove/bad/*.rush; do
  for t in build/tool_prove build/tool_prove.dbg; do
    r=$(perl -e 'alarm shift; exec @ARGV' 60 $t -t std/core/*.rush $p </dev/null 2>&1); st=$?
    if [ $st = 0 ] && echo "$r" | grep -q ", 0 differences"; then good=$((good + 1)); else
      bad=$((bad + 1)); echo "FAILED $p with $t, status $st"; echo "$r" | grep "line\|^error" | head -4
    fi
  done
done
seed=$(git rev-list --count HEAD 2>/dev/null || echo 1)
n=1; [ "$1" = long ] && n=10
rand() { if r=$(perl -e 'alarm shift; exec @ARGV' 600 "$@" </dev/null 2>&1); then good=$((good + 1)); else bad=$((bad + 1)); echo "FAILED $*"; echo "$r" | grep -v "^refused" | tail -5 | cut -c1-300; fi; }
rand python3 tests/prove/fuzz/rounds.py $seed $((n * 100))
if [ -x build/rush ]; then SECONDS=$((n * 10)); export SECONDS; rand python3 tests/prove/fuzz/chains.py $seed 1000; fi
[ "$1" = long ] && rand python3 tests/prove/repairs.py
echo "oblig: $good passed, $bad failed"
[ $bad = 0 ]
