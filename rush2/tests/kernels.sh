#!/bin/sh
# kernels.sh   the kernels of the runtime against plain C: tests/kernels/test_*.c, each one a program of its own
#   tests/kernels.sh [NAME...]     for example: tests/kernels.sh chacha gemm
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
. tools/parts.sh; mkdir -p build/kernels; runtime_objects || exit 1
good=0; bad=0
for f in tests/kernels/test_*.c; do
  n=$(basename $f .c); n=${n#test_}
  if [ $# -gt 0 ]; then case " $* " in *" $n "*) ;; *) continue;; esac; fi
  if clang -O2 -march=native -w $f tests/kernels/harness_arm64.S build/runtime/*.o -o build/kernels/$n 2>build/kernels/$n.log; then
    perl -e 'alarm 60; exec @ARGV' build/kernels/$n </dev/null >build/kernels/$n.out 2>&1; s=$?
    if [ $s = 0 ]; then good=$((good + 1)); else bad=$((bad + 1)); echo "FAILED $n, status $s: $(tail -2 build/kernels/$n.out | tr '\n' ' ' | cut -c1-160)"; fi
  else bad=$((bad + 1)); echo "FAILED to build $n: $(grep -m1 "error\|Undefined\|duplicate" build/kernels/$n.log)"; fi
done
echo "kernels: $good passed, $bad failed"
[ $bad = 0 ]
