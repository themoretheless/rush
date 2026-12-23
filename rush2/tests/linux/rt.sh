# In the container: the tests of tests/rt, as the runtime ships and with random pauses
R=build/runtime_linux; O=build/linux/objects; ok=0
mkdir -p t; plain=$(ls $R/*.o); stress=$(ls $O/*_stress.o)
for t in region trap start pool; do for m in "" _stress; do
  [ -z "$m" ] && o=$plain || o=$stress
  gcc -O1 -g -D_GNU_SOURCE -w -o t/$t$m tests/rt/$t.c $O/test_code.o $O/test_regs.o $o -ldl -lm -lutil -lpthread 2>t/log || { echo "FAILED to build $t$m"; tail -5 t/log; }
done; done
run() { if "$@" </dev/null >t/out 2>&1; then ok=$((ok + 1)); else s=$?; echo "FAILED $*, status $s"; tail -12 t/out; fi; }
for t in region trap start pool region_stress trap_stress start_stress pool_stress; do run t/$t; done
for n in 1 2 3; do export RUSH_THREADS=$n; run t/pool 1; run t/pool_stress 1; done
echo "passed: $ok"; [ $ok = 14 ]
