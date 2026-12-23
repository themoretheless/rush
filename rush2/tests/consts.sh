#!/bin/sh
# Constants and everything else that is computed while compiling. A program of tests/consts is compiled by both builds of the compiler and runs in
# the interpreter of the RIR with every check it has; NAME.out holds what it prints, or the messages of the compiler when it is refused.
#   tests/consts.sh         compares      tests/consts.sh write   writes the expected results anew, to be read before they are committed
# RUSH1 as in tools/build.sh. The compiler and the interpreter are built when a file is newer than they are
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
mkdir -p build
# The files of the compiler stand in tests/lower.sh
C=compiler
eval "$(sed -n '/^FRONT=/,/^LOWER=/p' tests/lower.sh)"
old() { [ ! -x "$1" ] || [ ! -x "$1.dbg" ] || [ -n "$(find compiler tools/build.sh tools/sub2c.py -newer "$1" \( -name '*.r' -o -name '*.sh' -o -name '*.py' \) 2>/dev/null | head -1)" ]; }
if old build/rushc; then tools/build.sh build/rushc $FRONT $IR $LOWER $C/rushc.r >build/rushc.log 2>&1 || { echo "FAILED to build rushc"; tail -5 build/rushc.log; exit 1; }; fi
if old build/interp; then sh tools/build_interp.sh >build/interp.log 2>&1 || { echo "FAILED to build interp"; tail -5 build/interp.log; exit 1; }; fi

ok=0; bad=0
t=$(mktemp -d)
mkdir -p $t/std
ln -s "$here/std/core" $t/std/core
cp "$here/std/target.rush" $t/std/
ln -s "$here/tests/lower/lib/std/lab" $t/std/lab
cp -R "$here/tests/consts/data" $t/data
cd $t || exit 1
LIB=$(find -L std -name '*.rush' | sort | tr '\n' ' ')
for p in "$here"/tests/consts/*.rush; do
  name=$(basename "$p" .rush)
  cp "$p" $name.rush
  "$here"/build/rushc -s $LIB $name.rush </dev/null >a.rir 2>a.err; st=$?
  "$here"/build/rushc.dbg -s $LIB $name.rush </dev/null >b.rir 2>b.err; st2=$?
  good=1
  if [ $st != $st2 ] || ! cmp -s a.rir b.rir || ! cmp -s a.err b.err; then
    echo "FAILED $name: the builds differ, status $st and $st2"; diff a.err b.err | head -5; good=0
  elif [ $st = 0 ]; then "$here"/build/interp run a.rir --strict </dev/null >out 2>&1
  else { echo "status $st"; cat a.err; } >out; fi
  [ "$1" = write ] && cp out "$here"/tests/consts/$name.out
  if [ $good = 1 ] && { [ ! -s out ] || ! cmp -s out "$here"/tests/consts/$name.out; }; then echo "FAILED $name"; diff out "$here"/tests/consts/$name.out | head -5; good=0; fi
  ok=$((ok + good)); bad=$((bad + 1 - good))
done
# The same program for the other machines
for o in "-x x86_64-macos 22" "-l arm64-linux 40" "-x -l x86_64-linux 21"; do
  want=$(echo "$o" | sed 's/-[xl] //g'); options=${o%$want}
  "$here"/build/rushc -s $options $LIB machine.rush </dev/null >a.rir 2>&1
  if [ "$("$here"/build/interp run a.rir --strict </dev/null 2>&1 | tr '\n' ' ')" = "$want = 0 " ]; then ok=$((ok + 1)); else echo "FAILED target $want"; bad=$((bad + 1)); fi
done
# exit ends a program at once
if [ "$("$here"/build/interp run "$here"/tests/consts/exit.rir </dev/null | tr '\n' ' ')" = "7 exit 41 " ]; then ok=$((ok + 1)); else echo "FAILED exit"; bad=$((bad + 1)); fi
# Random expressions have the same value while compiling and while running, damaged programs are refused or compiled
for seed in 1 2 3; do
  python3 "$here"/tests/consts_random.py $seed 60 >r.rush
  if "$here"/build/rushc -s $LIB r.rush </dev/null >a.rir 2>&1 && [ "$("$here"/build/interp run a.rir --strict </dev/null 2>&1 | tr '\n' ' ')" = "-1 = 0 " ]; then ok=$((ok + 1)); else echo "FAILED random expressions, seed $seed"; bad=$((bad + 1)); fi
done
if TMPDIR=$t python3 "$here"/tests/consts_damage.py "$here"/build/rushc.dbg 60 ${DAMAGE:-1} $LIB -- "$here"/tests/consts/*.rush >out; then ok=$((ok + 1)); else echo "FAILED damaged programs"; cat out; bad=$((bad + 1)); fi
cd "$here"
rm -rf $t
echo "consts: $ok passed, $bad failed"
[ $bad = 0 ]
