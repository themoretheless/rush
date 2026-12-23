#!/bin/sh
# Memory analysis (compiler/flow*.r). A small language with its generator, reducer and machine is in tests/flow/*.c; the solver is called as
# one process for many programs (tests/flow/solve.r). Checked here:
#   the programs of tests/flow/*.txt with the answers written at their lines, random programs, both builds of the solver give the same,
#   every rule of the solver switched off once: the programs or the random ones have to notice it.
#   tests/flow.sh [N] [SEED]    N random programs (3000), from SEED on (1)
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
mkdir -p build
n=${1:-3000}; seed=${2:-1}
C=compiler; T=tests/flow
ok=0; bad=0
good() { ok=$((ok + 1)); }
fail() { bad=$((bad + 1)); echo "FAILED $*"; }

tools/build.sh build/solve $C/base.r $C/mt.r $C/flowset.r $C/flowrule.r $C/flowhome.r $C/flowexcl.r $C/flow.r $C/mttext.r $T/solve.r >build/solve.log 2>&1 & a=$!
cc -O2 -o build/flowmodel $T/lang.c $T/lower.c $T/run.c $T/gen.c $T/main.c >build/flowmodel.log 2>&1 & b=$!
if ! wait $a; then echo "FAILED to build the solver"; tail -5 build/solve.log; exit 1; fi
if ! wait $b; then echo "FAILED to build the model"; tail -5 build/flowmodel.log; exit 1; fi
m="build/flowmodel"

for f in $T/*.txt; do
  if out=$($m check $f -solver build/solve </dev/null 2>&1); then good; else fail "$f"; echo "$out" | head -20; fi
done

$m traces $seed 400 </dev/null >build/flow.traces
build/solve <build/flow.traces >build/flow.a 2>&1; build/solve.dbg <build/flow.traces >build/flow.b 2>&1
if [ -s build/flow.a ] && cmp -s build/flow.a build/flow.b; then good; else fail "the two builds of the solver answer differently"; fi

if out=$($m fuzz $seed $n -solver build/solve </dev/null 2>&1); then good; else fail "random programs"; fi
echo "$out" | tail -6

# Programs from tables: every way to make a view x every change of its owner x every surrounding, tasks and parallel loops included.
# TABLES=0/1 runs all of them (11,000)
python3 $T/tables.py ${TABLES:-$((seed % 5))/5} >build/flow.tables
if out=$($m table build/flow.tables -solver build/solve </dev/null 2>&1); then good; else fail "programs from tables"; fi
echo "$out" | tail -6

# Rules that only save memory or time are SOFT KEEP SAME STILL LEFT: their answers are in the files
rules=$(sed -n 's/^fn FX_\([A-Z]*\)() -> int { return \([0-9 <]*\) }.*/\1 \2/p' $C/flowset.r)
echo "$rules" | while read r v; do echo "$r $((v))"; done | xargs -P 4 -L 1 sh -c '
  case $0 in SOFT|KEEP|SAME|STILL|LEFT) mode=check;; *) mode=file;; esac
  for f in tests/flow/*.txt; do build/flowmodel $mode $f -solver build/solve -off $1 </dev/null >/dev/null 2>&1 || { echo "$0 noticed"; exit 0; }; done
  build/flowmodel table build/flow.tables -solver build/solve -off $1 </dev/null >/dev/null 2>&1 || { echo "$0 noticed"; exit 0; }
  build/flowmodel fuzz '$seed' '$n' -q -solver build/solve -off $1 </dev/null >/dev/null 2>&1 || { echo "$0 noticed"; exit 0; }
  echo "$0 not noticed"' >build/flow.mutants
if grep -q "not noticed" build/flow.mutants; then fail "rules whose loss nobody notices: $(grep 'not noticed' build/flow.mutants | cut -d' ' -f1 | tr '\n' ' ')"; else good; fi
echo "flow: $ok passed, $bad failed, $(grep -vc 'not noticed' build/flow.mutants) of $(echo "$rules" | wc -l | tr -d ' ') rules missed when switched off"
[ $bad = 0 ]
