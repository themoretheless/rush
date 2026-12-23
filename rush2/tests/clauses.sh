#!/bin/sh
# Clauses that are not proved are tested where they stand: programs that print what `//> N` says and end at the line with `//! fails`, or with 0.
# Both builds of the compiler; closures apart (-b), copies instead of the memory analysis (-c), without the checks that are proved (-p) and with them
# (-P, none of which may fail); in the interpreter and as machine code.
#   tests/clauses.sh [NAME...]      the programs are built when build/rushc is older than the compiler; RUSH1 as in tools/build.sh
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
mkdir -p build
C=compiler
export RUSH_MEMORY_MB=1024
newer() {
  for x in "$1" "$1.dbg"; do
    [ -x "$x" ] || return 0
    [ -n "$(find $C runtime -name '*.[rS]' -newer "$x" | head -1)" ] && return 0
  done
  return 1
}
if newer build/rushc; then
  . tools/parts.sh
  tools/build.sh build/rushc $BASE $FRONT $IR $C/opt_fold.r $MEMORY $PROVE $LOWER $C/interp.r $C/rushc.r >build/rushc.log 2>&1 || { tail -5 build/rushc.log; echo "clauses: rushc cannot be built"; exit 1; }
fi
if newer build/tool_rir; then tests/image/rir.sh NONE >build/tool_rir.log 2>&1; fi
machine=0; [ -x build/tool_rir ] && machine=1
if [ -z "$INTERP" ]; then
  if newer build/interp; then sh tools/build_interp.sh >build/interp.log 2>&1 || { echo "clauses: no interpreter"; exit 1; }; fi
  INTERP=$here/build/interp
fi
t=$(mktemp -d); ok=0; bad=0; ran=0; left=0
mkdir -p $t/std; ln -s "$here/std/core" $t/std/core; ln -s "$here/tests/lower/lib/std/lab" $t/std/lab
cd $t || exit 1
LIB=$(find -L std -name '*.rush' | sort | tr '\n' ' ')
[ $# = 0 ] && set -- $(ls "$here"/tests/clauses/*.rush | sed 's|.*/||; s|\.rush$||')
for name; do
  p="$here/tests/clauses/$name.rush"; good=1
  sed -n 's|.*//> *||p' "$p" >$t/want
  line=$(grep -n '//! fails' "$p" | cut -d: -f1)
  not=$(sed -n '1s|^//! not with \([^:]*\):.*|\1|p' "$p")
  for how in "" -b -c -p -P; do
    told=0
    [ -n "$not" ] && [ "$how" = "$not" ] && { left=$((left + 1)); continue; }
    for b in rushc rushc.dbg; do
      "$here"/build/$b $how $LIB "$p" </dev/null >$t/$b.rir 2>$t/$b.err || {
        # With proofs a clause that certainly fails is an error of the program: told where it fails first
        if [ -n "$line" ] && grep -q '^error\[E0604\]' $t/$b.err && [ -z "$(grep '^error' $t/$b.err | grep -v E0604)" ]; then told=1; continue; fi
        echo "FAILED $name: $b $how"; head -4 $t/$b.err; good=0; break 2; }
    done
    [ $told = 1 ] && { cmp -s $t/rushc.err $t/rushc.dbg.err || { echo "FAILED $name: the builds say different things $how"; good=0; }; ran=$((ran + 1)); continue; }
    cmp -s $t/rushc.rir $t/rushc.dbg.rir || { echo "FAILED $name: the builds write different RIR $how"; good=0; break; }
    perl -e 'alarm 30; exec @ARGV' $INTERP run $t/rushc.rir --strict </dev/null >$t/out 2>&1
    ran=$((ran + 1))
    # The last line is the result or the place of the check that failed
    last=$(tail -1 $t/out); sed '$d' $t/out >$t/lines
    if [ -z "$line" ]; then [ "$last" = "= 0" ] || { echo "FAILED $name $how: ends with $last"; good=0; }
    else
      site=$(printf '%s\n' "$last" | sed -n 's/^trap site //p')
      at=$(sed -n "s/^; site ${site:-none} [0-9]* .*\.rush:\([0-9]*\):.*/\1/p" $t/rushc.rir)
      grep -q "^; proved ${site:-none}\$" $t/rushc.rir && { echo "FAILED $name: a check fails that was PROVED: $last"; good=0; }
      [ "$at" = "$line" ] || { echo "FAILED $name $how: stops at line ${at:-none} instead of $line: $last"; good=0; }
    fi
    cmp -s $t/lines $t/want || { echo "FAILED $name $how: other lines"; diff $t/want $t/lines | head -5; good=0; }
    if [ $machine = 1 ]; then
      perl -e 'alarm 30; exec @ARGV' "$here"/build/tool_rir run $t/rushc.rir </dev/null >$t/machine 2>$t/err; st=$?
      cmp -s $t/machine $t/want || { echo "FAILED $name $how: the machine code prints something else"; diff $t/want $t/machine | head -5; good=0; }
      if [ -z "$line" ]; then [ $st = 0 ]; else [ $st = 101 ]; fi || { echo "FAILED $name $how: the machine code ends with $st"; good=0; }
    fi
  done
  ok=$((ok + good)); bad=$((bad + 1 - good))
done
rm -rf $t
echo "clauses: $ok passed, $bad failed, $ran runs, $left left out$([ $machine = 1 ] || echo ', no machine code')"
[ $bad = 0 ]
