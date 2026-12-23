#!/bin/sh
# prove.sh   tests of the proof engine, in both builds of the compiler: statements with expected outcomes, twice with a store
# of certificates, and random tests with fixed numbers (more of them: build/provefuzz truth|cert|loops|stores|.. SEED COUNT)
# RUSH1 as in tools/build.sh
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
mkdir -p build
c=compiler; t=tests/prove
engine="$c/base.r $c/cert.r $c/prove.r $c/prove_rows.r $c/prove_case.r $c/prove_ask.r $c/prove_store.r $c/prove_loop.r"
tools/build.sh build/provetest $engine $c/host1.r $c/provetest.r >build/provetest.log 2>&1 & a=$!
tools/build.sh build/provefuzz $engine $t/attack.r $t/stores.r $t/planted.r $t/fuzz.r >build/provefuzz.log 2>&1 & b=$!
wait $a; one=$?
wait $b; two=$?
[ $one = 0 ] && [ $two = 0 ] || { echo "prove: does not build"; head -5 build/provetest.log build/provefuzz.log; exit 1; }
bad=0; n=0
for f in $t/*.txt; do
  name=$(basename "$f" .txt)
  rm -f "build/prove-$name.bin"
  ./build/provetest "$f" -v </dev/null >"build/prove-$name.out" 2>&1 & a=$!
  ./build/provetest.dbg "$f" -v </dev/null >"build/prove-$name.dbg.out" 2>&1 & b=$!
  wait $a; one=$?
  wait $b; two=$?
  n=$((n + $(tail -1 "build/prove-$name.out" | cut -d' ' -f1)))
  if [ $one != 0 ] || [ $two != 0 ]; then bad=$((bad + 1)); echo "FAILED $f"; grep -E "EXPECTED|syntax|REFUSED|rror|out of range" "build/prove-$name.out" "build/prove-$name.dbg.out" | head -5; fi
  cmp -s "build/prove-$name.out" "build/prove-$name.dbg.out" || { bad=$((bad + 1)); echo "FAILED $f: the builds differ"; }
  # with certificates: the second time everything that was proved comes from the store
  ./build/provetest "$f" "build/prove-$name.bin" </dev/null >"build/prove-$name.1.out" 2>&1 && cp "build/prove-$name.bin" "build/prove-$name.2.bin" &&
  ./build/provetest.dbg "$f" "build/prove-$name.2.bin" </dev/null >"build/prove-$name.2.out" 2>&1 && cmp -s "build/prove-$name.bin" "build/prove-$name.2.bin" ||
    { bad=$((bad + 1)); echo "FAILED $f: other answers with stored certificates"; tail -2 "build/prove-$name.1.out" "build/prove-$name.2.out"; }
done
run() {
  ./build/provefuzz "$1" "$2" "$3" </dev/null >"build/provefuzz-$1.out" 2>&1 & a=$!
  ./build/provefuzz.dbg "$1" "$2" "$4" </dev/null >"build/provefuzz-$1.dbg.out" 2>&1 & b=$!
  wait $a; one=$?
  wait $b; two=$?
  if [ $one != 0 ] || [ $two != 0 ]; then bad=$((bad + 1)); echo "FAILED random test $1"; head -c 2000 "build/provefuzz-$1.out"; tail -c 2000 "build/provefuzz-$1.dbg.out"; fi
}
run planted 1 1 1
run truth 1 1500 150
run cert 1 60 5
run loops 1 1000 60
run stores 1 40 6
run wide 1 400 60
run big 1 40 4
run ops 1 5000 500
run arith 1 30000 3000
echo "prove: $n statements, $bad files or random tests failed"
[ $bad = 0 ]
