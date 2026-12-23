#!/bin/sh
# Lowering: unit tests of its machinery, and the programs of tests/lower/run, which are lowered by both builds of the compiler and run in the
# interpreter of the RIR with every check it has. The library is std/core; tests/lower/lib has what it lacks so far, and `out` for numbers.
#   tests/lower.sh         compares      tests/lower.sh write   writes the expected results anew, to be read before they are committed
# RUSH1 as in tools/build.sh, INTERP = the interpreter (compiler/interp.r), otherwise one that is built already
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
mkdir -p build
C=compiler; u=tests/lower/unit
ok=0; bad=0
FRONT="$C/base.r $C/ast.r $C/types.r $C/prog.r $C/tokens.r $C/decfloat.r $C/json.r $C/diag.r $C/format.r $C/format_expr.r $C/format_type.r $C/format_item.r $C/lex.r $C/words.r $C/foreign.r $C/foreign_expr.r $C/foreign_text.r $C/foreign_item.r $C/scan.r
       $C/parse.r $C/parse_type.r $C/parse_expr.r $C/parse_stmt.r $C/parse_item.r
       $(ls $C/decl.r $C/decl_*.r $C/infer.r $C/check*.r | grep -v 'checktest\|decltest\|declfuzz') $C/accum.r"
IR="$C/rir.r $C/rirtext.r $C/cfg.r $C/opt_fold.r $C/mt.r $C/mtrir.r $C/flowset.r $C/flowrule.r $C/flowhome.r $C/flowexcl.r $C/flow.r $C/flowsay.r $C/mttext.r $C/flowshow.r $C/host1.r $C/interp.r"
LOWER="$C/low.r $C/lay.r $(ls $C/low_*.r) $(ls $C/consts*.r) $C/lower.r $(ls $C/prove*.r $C/oblig*.r | grep -v provetest) $C/cert.r"

# unit NAME FILES...   both builds print what stands in NAME.txt
unit() {
  name=$1; shift
  tools/build.sh build/$name "$@" $u/$name.r >build/$name.log 2>&1 || { echo "FAILED to build $name"; tail -3 build/$name.log; return 1; }
  ./build/$name </dev/null >build/$name.out 2>&1
  ./build/$name.dbg </dev/null >build/$name.dbg.out 2>&1
  [ -s build/$name.out ] || { echo "FAILED $name prints nothing"; return 1; }
  for o in build/$name.out build/$name.dbg.out; do
    cmp -s $o $u/$name.txt || { echo "FAILED $name: $o"; diff $u/$name.txt $o | head -5; return 1; }
  done
}
unit laytest $C/base.r $C/rir.r $C/rirtext.r $C/cfg.r $C/ast.r $C/types.r $C/prog.r $u/stubs.r $C/lay.r & a=$!
unit lowtest $C/base.r $C/rir.r $C/rirtext.r $C/cfg.r $C/ast.r $C/types.r $C/prog.r $C/mt.r $u/stubs.r $C/lay.r $C/low.r & b=$!
tools/build.sh build/rushc $FRONT $IR $LOWER $C/rushc.r >build/rushc.log 2>&1; built=$?
for p in $a $b; do if wait $p; then ok=$((ok + 1)); else bad=$((bad + 1)); fi; done
if [ $built != 0 ]; then echo "FAILED to build rushc"; tail -5 build/rushc.log; echo "lower: $ok passed, $((bad + 1)) failed"; exit 1; fi

# An interpreter that is older than its source does not know what the lowering writes now
if [ -z "$INTERP" ] && { [ ! -x build/interp ] || [ compiler/interp.r -nt build/interp ]; }; then sh tools/build_interp.sh >/dev/null 2>&1; fi
for i in "$INTERP" build/interp ../interp/build/interp ../w/interp/build/interp; do [ -n "$i" ] && [ -x "$i" ] && break; done
[ -x "$i" ] || { echo "lower: no interpreter, only the units: $ok passed, $bad failed"; exit 1; }
INTERP=$(cd "$(dirname "$i")" && pwd)/$(basename "$i")
t=$(mktemp -d); waits=0
mkdir -p $t/std
ln -s "$here/std/core" $t/std/core
ln -s "$here/tests/lower/lib/std/lab" $t/std/lab
cd $t || exit 1
LIB=$(find -L std -name '*.rush' | sort | tr '\n' ' ')
# What a program prints; standard error (the error that main gave back) is no part of it, unless the interpreter says that the RIR is wrong (2)
runs() { $INTERP run $t/$1.rir --strict </dev/null 2>$t/said; [ $? = 2 ] && cat $t/said; }
for p in "$here"/tests/lower/run/*.rush; do
  name=$(basename $p .rush)
  # A first line `// waits: …` names what is missing in another part
  if [ "$(sed -n '1s|^// waits:.*|x|p' $p)" = x ]; then waits=$((waits + 1)); continue; fi
  good=1
  for b in rushc rushc.dbg; do
    "$here"/build/$b $LIB $p </dev/null >$t/$b.rir 2>$t/$b.err; st=$?
    if [ $st != 0 ]; then echo "FAILED $name: $b ends with $st"; head -4 $t/$b.err; good=0; break; fi
  done
  if [ $good = 1 ] && ! cmp -s $t/rushc.rir $t/rushc.dbg.rir; then echo "FAILED $name: the builds write different RIR"; good=0; fi
  if [ $good = 1 ]; then
    runs rushc >$t/out
    [ "$1" = write ] && cp $t/out "$here"/tests/lower/run/$name.out
    # The same with closures as functions that get a record of their variables
    "$here"/build/rushc -b $LIB $p </dev/null >$t/apart.rir 2>$t/apart.err && { runs apart >$t/out2; true; }
    if ! cmp -s $t/out $t/out2; then echo "FAILED $name: other result with -b"; good=0; fi
    if [ ! -s $t/out ] || ! cmp -s $t/out "$here"/tests/lower/run/$name.out; then echo "FAILED $name: other result"; diff $t/out "$here"/tests/lower/run/$name.out | head -5; good=0; fi
  fi
  # With copies of everything that is taken (-k), without the memory analysis (-c) and with the proofs (-p) the program does the same
  for way in -k -c -p; do
    if [ $good = 1 ]; then
      if "$here"/build/rushc $way $LIB $p </dev/null >$t/flow.rir 2>$t/flow.err; then
        runs flow >$t/flow.out
        cmp -s $t/flow.out $t/out || { echo "FAILED $name: other result with $way"; diff $t/flow.out $t/out | head -5; good=0; }
      else echo "FAILED $name: with $way"; head -4 $t/flow.err; good=0; fi
    fi
  done
  ok=$((ok + good)); bad=$((bad + 1 - good))
done
# What the lowering refuses (low_task.r)
for p in "$here"/tests/lower/refused/*.rush; do
  name=refused/$(basename $p .rush); good=1
  for o in "" -m; do
    for b in rushc rushc.dbg; do
      "$here"/build/$b $o $LIB $p </dev/null >$t/no.rir 2>$t/no.err; st=$?
      if [ $st = 0 ] || ! grep -qF "$(sed -n '1s|^// refused: ||p' $p)" $t/no.err; then echo "FAILED $name: $b $o ends with $st"; head -3 $t/no.err; good=0; fi
    done
  done
  ok=$((ok + good)); bad=$((bad + 1 - good))
done
# Which parallel loops go to several threads: those of par_names do, those of par_here must not (low_par.r)
for o in "" -m; do
  for p in names here; do
    "$here"/build/rushc $o $LIB "$here"/tests/lower/run/par_$p.rush </dev/null >$t/par_$p.rir 2>&1
  done
  if ! grep -q 'rt_par_regions' $t/par_names.rir || [ ! -s $t/par_here.rir ] || grep -q 'rt_par\|rt_spawn' $t/par_here.rir; then echo "FAILED par_names or par_here $o: threads where none may be, or none"; bad=$((bad + 1)); else ok=$((ok + 1)); fi
done
cd "$here"
rm -rf $t
# Parallel loops on real threads, again and again: the same as in the interpreter
if [ -x build/rush ]; then
  for p in tests/lower/run/par_*.rush tests/lower/threads/*.rush; do
    sed '/^= 0$/d' ${p%.rush}.out >build/par.want; good=1
    for turn in 1 2 3 4 5; do for m in "" -m; do
      RUSH_MEMORY_MB=1024 perl -e 'alarm 60; exec @ARGV' build/rush run $m $p </dev/null 2>&1 | cmp -s - build/par.want || { echo "FAILED $p $m as machine code, turn $turn"; good=0; }
    done; done
    ok=$((ok + good)); bad=$((bad + 1 - good))
  done
fi
# Programs whose memory has to stay small, as machine code, when the whole compiler is built
if [ -x build/rush ]; then
  for p in tests/lower/memory/*.rush; do
    for m in "" -m; do
      # A line `// modes: -m`: only with the memory analysis
      if [ -z "$m" ] && grep -q '^// modes: -m' $p; then continue; fi
      build/rush build $m -o build/memory_test $p </dev/null >/dev/null 2>&1
      if RUSH_MEMORY_MB=64 perl -e 'alarm 60; exec @ARGV' build/memory_test </dev/null 2>&1 | cmp -s - ${p%.rush}.out; then ok=$((ok + 1)); else echo "FAILED $p $m: more than 64 MB, or another result"; bad=$((bad + 1)); fi
    done
  done
fi
echo "lower: $ok passed, $bad failed, $waits wait"
[ $bad = 0 ]
