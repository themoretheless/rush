# In the container: the kernels against plain C
ok=0; n=0
for f in tests/kernels/test_*.c; do
  b=$(basename $f .c); n=$((n + 1))
  gcc -O2 -march=native -D_GNU_SOURCE -w -o $b $f build/linux/objects/test_kernels.o build/runtime_linux/*.o -ldl -lm -lutil -lpthread 2>log || { echo "FAILED to build $b: $(grep -m1 error log)"; continue; }
  if ./$b </dev/null >out 2>&1; then ok=$((ok + 1)); else echo "FAILED $b, status $?: $(tail -2 out | tr '\n' ' ')"; fi
done
echo "passed: $ok"; [ $ok = $n ]
