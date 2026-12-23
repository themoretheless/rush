#!/bin/sh
# tables.sh   the compiler begins behind the library with tables that lie inside of it (compiler/snap.r). With them and with --no-tables it has to
# write the same RIR and the same messages, for every program below tests/ and bench/
#   tests/tables.sh [EVERY]     every EVERY-th program, default 1
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
t=$(mktemp -d); trap 'rm -rf $t' EXIT
./build/rush --time check tests/lang/lexical/*.rush 2>&1 </dev/null | grep -q "^tables" || printf 'fn main() {}\n' >$t/a.rush
[ -f $t/a.rush ] && { ./build/rush --time check $t/a.rush 2>&1 </dev/null | grep -q "^tables" || { echo "tables: FAILED, build/rush has no tables"; exit 1; }; }
n=0; bad=0; k=0
for f in tests/lang/*/*.rush tests/models/*.rush tests/core/*.rush tests/lower/run/*.rush bench/v2/*.rush; do
  [ -f "$f" ] || continue
  k=$((k + 1)); [ $((k % ${1:-1})) = 0 ] || continue
  ./build/rush ir "$f" >$t/1 2>$t/1e </dev/null; s1=$?
  ./build/rush --no-tables ir "$f" >$t/2 2>$t/2e </dev/null; s2=$?
  n=$((n + 1))
  if [ $s1 != $s2 ] || ! cmp -s $t/1 $t/2 || ! cmp -s $t/1e $t/2e; then bad=$((bad + 1)); echo "FAILED $f"; [ $bad -gt 20 ] && break; fi
done
echo "tables: $((n - bad)) passed, $bad failed"
[ $bad = 0 ] && [ $n -gt 0 ]
