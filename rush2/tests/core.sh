#!/bin/sh
# The library std/core: the programs of tests/core run in the interpreter of the RIR with every check it has, containers against simple models.
#   tests/core.sh          compares      tests/core.sh write   writes the expected results anew, to be read before they are committed
# RUSH1 as in tools/build.sh, RUSHC = the compiler (otherwise it is built), INTERP = the interpreter
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
mkdir -p build
if [ -z "$RUSHC" ]; then
  C=compiler; RUSHC=$here/build/rushc
  eval "$(sed -n '/^FRONT="/,/^LOWER=/p' tests/lower.sh)"
  NODBG=1 tools/build.sh build/rushc $FRONT $IR $LOWER $C/rushc.r >build/core.log 2>&1 || { echo "FAILED to build rushc"; tail -5 build/core.log; exit 1; }
fi
for i in "$INTERP" build/interp ../interp/build/interp ../w/interp/build/interp; do [ -n "$i" ] && [ -x "$i" ] && break; done
[ -x "$i" ] || { echo "core: no interpreter"; exit 1; }
INTERP=$(cd "$(dirname "$i")" && pwd)/$(basename "$i")
t=$(mktemp -d); ok=0; bad=0; waits=0
LIB=$(ls std/core/*.rush)
for p in tests/core/*.rush; do
  name=$(basename $p .rush)
  # A first line `// waits: …` names what is missing in another part
  if [ "$(sed -n '1s|^// waits:.*|x|p' $p)" = x ]; then waits=$((waits + 1)); continue; fi
  if "$RUSHC" $LIB $p </dev/null >$t/rir 2>$t/err; then "$INTERP" run $t/rir --strict </dev/null 2>&1 | sed 's/^trap site [0-9]*$/trap/' >$t/out; else head -20 $t/err >$t/out; fi
  [ "$1" = write ] && cp $t/out tests/core/$name.out
  if [ -s $t/out ] && cmp -s $t/out tests/core/$name.out; then ok=$((ok + 1)); else bad=$((bad + 1)); echo "FAILED $name"; diff $t/out tests/core/$name.out | head -6; fi
done
rm -rf $t
echo "core: $ok passed, $bad failed, $waits wait"
[ $bad = 0 ]
