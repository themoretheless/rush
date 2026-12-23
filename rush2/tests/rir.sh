#!/bin/sh
# rir.sh   everything behind the front end on the corpus tests/rir (compiler/rirc.r): every program in the interpreter, behind the optimiser,
#          and as machine code of three levels with the real runtime; what they print, how they end and the messages of failed checks have
#          to agree with each other and with the comments in the file. Then programs with a mistake that the interpreter has to report.
#          Both builds of the compiler.
# RUSH1 as in tools/build.sh. Longer: tools/rirfuzz.py, tests/a64/random.sh, tests/loops/interp.sh
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
mkdir -p build
. tools/parts.sh
if [ ! -x build/rirc.dbg ] || [ -n "$(find $BASE $IR $BACK $C/rirc.r tools/*.S tools/*.sh runtime/arm64 -newer build/rirc.dbg 2>/dev/null | head -1)" ]; then
  nice -n 15 sh tools/build_rirc.sh >build/rirc.log 2>&1 || { echo "FAILED to build build/rirc"; tail -3 build/rirc.log; exit 1; }
fi
ok=0; bad=0
check() {   # NAME COMMAND...
  name=$1; shift
  if out=$(nice -n 5 "$@" 2>&1 </dev/null); then ok=$((ok + 1)); else bad=$((bad + 1)); echo "FAILED $name"; echo "$out" | head -${LINES_SHOWN:-20}; fi
}
for tool in build/rirc build/rirc.dbg; do
  check "$tool, corpus" $tool corpus tests/rir/*.rir --strict --jobs 2
  check "$tool, programs with a mistake" $tool corpus tests/rir_misuse/*.rir --strict --steps 100000
done
echo "rir: $ok passed, $bad failed"
[ $bad = 0 ]
