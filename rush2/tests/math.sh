#!/bin/sh
# Tests of std/math and the libraries of numbers beside it. The compiler does not run them yet, so tools/rush2c.py
# translates the source to C, one operation of the language after the other, and tests/math/*.c compare the translation with
# exact values; the reference model of the language runs the source itself and has to give the same bits.
# FULL=1 takes all 2^32 arguments of the f32 functions, with and without subnormal numbers (hours).
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2
out=build/math; mkdir -p $out
# as the rules of this machine ask: two processes, a time limit for all
[ -n "$FULL$LIMITED" ] || { LIMITED=1; export LIMITED; exec perl -e 'alarm 400; exec @ARGV' sh "$0" "$@"; }
fail() { echo "math: FAILED: $1"; [ -f "$2" ] && grep -v " ok " "$2" | head -20; exit 1; }
python3 tools/minimax.py --check std/math.rush >$out/minimax.txt </dev/null || fail "constants and polynomials" $out/minimax.txt

names() { sed -n "s/^[FG](\([a-z0-9_]*\),.*/\1/p" "$1"; }
roots() { for n in $(names "$1"); do for t in $2; do echo "--root $n<$t> --root ${n}_v<$t>"; done; done; }
translate() { python3 tools/rush2c.py "$1" $(roots "$2" "$3") std/math.rush >$out/translate.txt 2>&1 </dev/null || fail "translation" $out/translate.txt; }
build() { clang -O2 -fdenormal-fp-math=dynamic -Wno-everything -I$1 -Itools -Itests/math $3 tests/math/$2.c -o $out/$2 2>$out/$2.txt || fail "$2 does not build" $out/$2.txt; }
mkdir -p $out/one $out/two $out/d $out/both
(translate $out/one/math_f32.c tests/math/f32_list.h f32; build $out/one f32_all) & a=$!
(translate $out/two/math_f32.c tests/math/f32_list2.h f32; build $out/two f32_two) & b=$!
wait $a && wait $b || exit 1
(translate $out/d/math_f64.c tests/math/f64_list.h f64; build $out/d f64_all) & c=$!
(translate $out/both/math_both.c tests/math/speed_list.h "f32 f64"; build $out/both dump) & d=$!
wait $c && wait $d || exit 1

# The other modules: tests/math/MODULE.c looks at results, and the numbers of same_MODULE.rush are the same in C and on the model
module() {
  m=$1; o=$out/$m; mkdir -p $o; files=$(ls std/math.rush std/rand.rush std/stats.rush std/linalg.rush std/fft.rush std/interp.rush std/integrate.rush std/optim.rush 2>/dev/null)
  python3 tools/rush2c.py $o/module.c $(sed -n '1s|^// roots: ||p' tests/math/$m.c | tr ' ' '\n' | sed 's/^/--root /') $files >$o/log.txt 2>&1 </dev/null &&
    clang -O2 -Wno-everything -I$o -Itools tests/math/$m.c -o $o/$m 2>$o/log.txt || fail "$m does not build" $o/log.txt
  $o/$m >$o/out.txt </dev/null || fail "$m" $o/out.txt
  python3 tools/rush2c.py $o/same.c --root numbers tests/math/same_$m.rush $files >$o/log.txt 2>&1 </dev/null &&
    clang -O1 -Wno-everything -I$o -Itools tests/math/numbers.c -o $o/numbers 2>$o/log.txt || fail "same_$m does not build" $o/log.txt
  $o/numbers >$o/c.txt && python3 tests/math/onmodel.py numbers tests/math/same_$m.rush >$o/model.txt </dev/null || fail "numbers of $m" $o/model.txt
  cmp -s $o/c.txt $o/model.txt || { diff $o/c.txt $o/model.txt | head -5 >$o/log.txt; fail "$m: source and translation differ" $o/log.txt; }
}
for m in rand stats linalg fft; do module $m; done

step=30011; pairs=1; points=6
[ -n "$FULL" ] && step=1 && pairs=400 && points=200
$out/f32_all $step >$out/f32.txt </dev/null || fail "f32" $out/f32.txt
$out/f32_all z$step >$out/f32z.txt </dev/null || fail "f32 without subnormal numbers" $out/f32z.txt
$out/f32_two $pairs >$out/pairs.txt </dev/null && $out/f32_two z$pairs >$out/pairsz.txt </dev/null || fail "f32, two arguments" $out/pairs.txt
python3 tests/math/vectors.py $out/vectors.txt </dev/null || fail "exact values"
$out/f64_all $out/vectors.txt >$out/f64.txt </dev/null || fail "f64" $out/f64.txt
$out/dump $points >$out/dump.txt
python3 tests/math/onmodel.py examples >$out/examples.txt </dev/null & a=$!
python3 tests/math/onmodel.py run tests/math/curves.rush >$out/curves.txt </dev/null & d=$!
wait $a || fail "examples" $out/examples.txt
wait $d && tail -1 $out/curves.txt | grep -q "groups right" || fail "curves, integrals and searches" $out/curves.txt
# std/math itself: special values and numbers of all sizes, one at a time and in loops
python3 tools/rush2c.py $out/same.c --root numbers tests/math/same_math.rush std/math.rush std/rand.rush >$out/log.txt 2>&1 </dev/null && clang -O1 -Wno-everything -I$out -Itools tests/math/numbers.c -o $out/numbers 2>$out/log.txt || fail "same_math does not build" $out/log.txt
$out/numbers >$out/both/c.txt && python3 tests/math/onmodel.py numbers tests/math/same_math.rush >$out/model.txt </dev/null
cmp -s $out/both/c.txt $out/model.txt || { diff $out/both/c.txt $out/model.txt | head -5 >$out/log.txt; fail "math: source and translation differ" $out/log.txt; }
awk 'NR % 2 == 0' $out/dump.txt >$out/dump0.txt; awk 'NR % 2 == 1' $out/dump.txt >$out/dump1.txt
python3 tests/math/onmodel.py compare $out/dump0.txt >$out/compare0.txt </dev/null & b=$!
python3 tests/math/onmodel.py compare $out/dump1.txt >$out/compare1.txt </dev/null & c=$!
wait $b || fail "source and translation differ" $out/compare0.txt
wait $c || fail "source and translation differ" $out/compare1.txt
echo "math: $(cat $out/f32.txt $out/pairs.txt $out/f64.txt | grep -c ' ok ') functions right (f32 and f64, one number and lanes, with and without subnormal numbers), $(cat $out/*/out.txt | grep -c ' ok ') tests of random numbers, statistics, matrices and transforms, $(tail -1 $out/curves.txt) of curves, integrals and searches, $(tail -1 $out/examples.txt), $(cat $out/dump.txt $out/*/c.txt | wc -l | tr -d ' ') results equal on the reference model"
[ -n "$KEEP" ] || [ -n "$FULL" ] || rm -rf $out
exit 0
