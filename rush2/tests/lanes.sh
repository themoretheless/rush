#!/bin/sh
# lanes.sh   What loops add up, and tensors: the programs of tests/lanes/run as machine code and in the interpreter, against X.want, against the
#            reference model, or with a check that fails (X.trap); random loops for the vectoriser; damaged programs.
# Longer: tests/lanes/fuzz.py COUNT SEED, tests/lanes/rings.py COUNT SEED, tests/lanes/damage.py COUNT SEED,
#         tests/lanes/records.py, masks.py and watched.py FIRST COUNT
cd "$(dirname "$0")/.." || exit 1
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}
for x in rush interp opt; do [ -x build/$x ] || { echo "lanes: build/$x is missing (tools/build_$x.sh)"; exit 1; }; done
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
good=0; bad=0
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
for p in tests/lanes/run/*.rush; do
  b=${p%.rush}
  if [ -f $b.want ]; then cp $b.want "$t/want"; elif [ -f $b.trap ]; then echo 101 >"$t/want"; else limit 30 python3 tests/lang/tools/model $p >"$t/want" 2>/dev/null </dev/null; fi
  for how in "" --interp; do
    limit 30 build/rush $how $p >"$t/out" 2>"$t/err" </dev/null; st=$?
    [ -f $b.trap ] && echo $st >"$t/out"
    if [ -s "$t/want" ] && cmp -s "$t/out" "$t/want"; then good=$((good + 1))
    else bad=$((bad + 1)); echo "FAILED $p $how"; head -n 3 "$t/err"; diff "$t/out" "$t/want" | head -n 4; fi
  done
done
for c in "rings.py 25 1" "damage.py 25 1" "records.py 1 25" "masks.py 1 60" "watched.py 1 60"; do
  if limit 60 python3 tests/lanes/$c >"$t/log" 2>&1 </dev/null; then good=$((good + 1)); else bad=$((bad + 1)); head -n 4 "$t/log"; fi
done
echo "lanes: $good passed, $bad failed"
[ $bad = 0 ]
