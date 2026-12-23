#!/bin/sh
# The modules of numbers through the real compiler (build/rush): the numbers of tests/math/same_*.rush and the results of
# tests/math/curves.rush. The C translation gives the bits to compare with; tests/math.sh compares the same bits with the model.
#   tests/math_real.sh [--interp] [MODULE...]     as machine code, or in the interpreter
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}
[ -x build/rush ] || { echo "math_real: no compiler, sh tools/build_rush.sh makes it"; exit 2; }
how=; [ "$1" = --interp ] && { how=--interp; shift; }
o=build/math_real; mkdir -p $o; bad=0; all=0
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
for m in ${@:-math rand stats fft linalg curves}; do
  if [ $m = curves ]; then
    cp tests/math/curves.rush $o/run_curves.rush
    limit 120 build/rush run --std std $how $o/run_curves.rush >$o/curves.txt 2>$o/curves.err </dev/null; st=$?
    if [ $st = 0 ] && tail -1 $o/curves.txt | grep -q "groups right"; then echo "curves: $(tail -1 $o/curves.txt)"; else bad=1; echo "curves: FAILED, status $st"; grep BAD $o/curves.txt | head -5; head -4 $o/curves.err; fi
    continue
  fi
  python3 tools/rush2c.py $o/same.c --root numbers tests/math/same_$m.rush std/math.rush std/rand.rush std/stats.rush std/linalg.rush std/fft.rush >$o/log.txt 2>&1 </dev/null &&
    clang -O1 -Wno-everything -I$o -Itools tests/math/numbers.c -o $o/numbers 2>$o/log.txt && limit 60 $o/numbers >$o/$m.c.txt || { echo "$m: the C translation failed"; head -3 $o/log.txt; bad=1; continue; }
  { cat tests/math/same_$m.rush; printf '\nfn main() { for x in numbers() { print(f"{x:x}") } }\n'; } >$o/run_$m.rush         # a file stats.rush would hide the module stats
  limit 120 build/rush run --std std $how $o/run_$m.rush >$o/$m.txt 2>$o/$m.err </dev/null; st=$?
  n=$(wc -l <$o/$m.c.txt | tr -d ' ')
  if [ $st = 0 ] && [ $n -gt 0 ] && cmp -s $o/$m.txt $o/$m.c.txt; then echo "$m: $n numbers equal"; all=$((all + n))
  else bad=1; echo "$m: FAILED, status $st, $(diff $o/$m.txt $o/$m.c.txt | grep -c '^<') different, $(wc -l <$o/$m.txt | tr -d ' ') of $n numbers"; head -4 $o/$m.err; fi
done
[ $bad = 0 ] && echo "math_real: $all numbers equal"
exit $bad
