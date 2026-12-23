#!/bin/sh
# Programs on which some walk over types or calls once took for ever: each has to be checked and to run within 10 seconds. What it prints stands in
# NAME.out. RUSH = the compiler, build/rush otherwise
cd "$(dirname "$0")/.." || exit 1
r=${RUSH:-build/rush}; ok=0; bad=0
[ -x "$r" ] || { echo "endless: no compiler"; exit 1; }
t=$(mktemp -d)
for p in tests/endless/*.rush; do
  for how in check run "run --interp"; do
    perl -e 'alarm 10; exec @ARGV' $r $how $p </dev/null >$t/out 2>&1; st=$?
    if [ $st = 142 ]; then echo "FAILED $p: $how does not end"; bad=$((bad + 1)); continue; fi
    if [ "$how" != check ] && ! cmp -s $t/out ${p%.rush}.out; then echo "FAILED $p: $how"; diff $t/out ${p%.rush}.out | head -4; bad=$((bad + 1)); continue; fi
    if [ "$how" = check ] && [ $st != 0 ]; then echo "FAILED $p: $how ends with $st"; head -5 $t/out; bad=$((bad + 1)); continue; fi
    ok=$((ok + 1))
  done
done
rm -rf $t
echo "endless: $ok passed, $bad failed"
[ $bad = 0 ]
