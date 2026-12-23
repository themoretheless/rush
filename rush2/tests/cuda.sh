#!/bin/sh
# cuda.sh   the launcher for cards of NVIDIA (runtime/arm64/cuda.S) without a card, on the imitation of the driver in tests/gpu/fakecuda: all kernels
# in every kind of machine, random ones, several threads, errors of every call. FULL=1: also programs with a compiler built with this runtime.
# On a real card: docs/cuda-check.md. RUSH1 as in tools/build.sh
cd "$(dirname "$0")/.." || exit 1
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}
O=$PWD/build/cudart; c=compiler; g=tests/gpu; bad=0
mkdir -p $O/k
wrong() { bad=$((bad + 1)); echo "FAILED $*"; }
fail() { echo "cuda: does not build"; head -5 $O/build.log; exit 1; }
sh $g/cudart/build.sh $O ${FULL:+rush} >$O/build.log 2>&1 || fail
clang -std=gnu2x -w -O2 -dynamiclib -fvisibility=hidden $g/fakecuda/fakecuda.c $g/ptxi/ptxi_load.c $g/ptxi/ptxi_run.c -o $O/libfakecuda.dylib >$O/build.log 2>&1 || fail
back="$c/base.r $c/rir.r $c/rirtext.r $c/cfg.r $c/decfloat.r"; gpu="$c/gpu_common.r $c/gpu_range.r $c/gpu_narrow.r $c/gpu_bound.r"
EXTRA=$(ls $O/rt/*.o | tr "\n" " ") sh tools/build.sh $O/tool $back $c/host1.r $c/interp.r $c/gpu_case.r $c/gpu_ref.r $gpu $c/gpu_shape.r $c/gpu_blob.r $c/msl_expr.r $c/msl.r $c/msl_unit.r \
  $c/ptx.r $c/ptx_ops.r $c/ptx_flow.r $c/ptx_unit.r $c/tool_gputest.r >$O/build.log 2>&1 || fail
NODBG=1 sh tools/build.sh $O/tool_ptx $back $gpu $c/ptx.r $c/ptx_ops.r $c/ptx_flow.r $c/tool_ptx.r >$O/build.log 2>&1 || fail
$O/tool_ptx $g/cuda/kernels.rir 'inc$gpu' 8 3 >$O/k/inc.ptx && $O/tool_ptx $g/cuda/kernels.rir 'cube$gpu' 32 3 >$O/k/cube.ptx || fail
clang -O1 -g -w -I runtime/arm64 -Itests/rt -Itests/gpu -o $O/tasks $g/cudart/tasks.c tests/rt/code.S tests/rt/regs.S $O/rt/*.o -framework AppKit -framework Metal -framework QuartzCore >$O/build.log 2>&1 || fail
export RUSH_CUDA_LIBRARY=$O/libfakecuda.dylib

run() {                                 # run SETTINGS COMMAND...
  s=$1; shift
  FAKECUDA=$s nice -n 15 perl -e 'alarm 120; exec @ARGV' "$@" </dev/null >$O/run.txt 2>&1 || { wrong "$s: $(basename $1) $2"; grep -v " 0 wrong$" $O/run.txt | head -4 | cut -c1-250; }
  echo "$s: $(tail -1 $O/run.txt | cut -c1-200)"
}
most=$(ls $g/*.rir | grep -v trap_every)        # parts behind a failed check do not start: see docs/gpu.md, section 3
run "world=linux" $O/tool.dbg ac $g/*.rir
run "world=jetson seed=6" $O/tool acf $g/*.rir
run "world=ats sm=90" $O/tool ac $g/*.rir
run "world=ats seed=4" $O/tool cf $g/*.rir
run "world=windows seed=3" $O/tool acf $g/*.rir
run "world=linux total=70M seed=9" $O/tool acf $g/*.rir
run "world=linux grid=2 threads=8 seed=5" $O/tool ac $most
run "world=linux threads=16 cost=100000000000 seed=4" $O/tool ac $most
rm -rf $O/rand; mkdir -p $O/rand
python3 $g/random_kernels.py $O/rand 1 60 any >/dev/null && python3 $g/random_kernels.py $O/rand 501 60 floats >/dev/null || wrong "random kernels"
run "world=linux seed=8" $O/tool c $O/rand/*.rir
for w in linux jetson ats "windows seed=3"; do run "world=$w" $O/tasks $O/k; run "world=$w" $O/tasks $O/k lost; done
python3 $g/cudart/errors.py $O/tasks $O/k $RUSH_CUDA_LIBRARY 1 || wrong "errors of the driver"
if [ -n "$FULL" ]; then
  (. tools/parts.sh; library_folder $O/lib)
  for f in matmul spheres functions stencil own tree totals loss picture; do
    for w in linux jetson ats; do
      FAKECUDA="world=$w" perl -e 'alarm 120; exec @ARGV' $O/rush --std $O/lib $g/rush/$f.rush </dev/null 2>/dev/null >$O/run.txt
      tail -1 $O/run.txt | grep -q '^0 wrong, [1-9][0-9]* launches$' || wrong "program $f on $w: $(tail -1 $O/run.txt)"
    done
  done
  # These end with a failure of their own
  for f in 'index:index 700 is outside 0..8' 'total_fails:index 140002' 'total_overflow:addition overflows'; do
    perl -e 'alarm 120; exec @ARGV' $O/rush --std $O/lib $g/rush/${f%%:*}.rush </dev/null >$O/run.txt 2>&1
    [ $? = 101 ] && grep -q "${f#*:}" $O/run.txt || wrong "program ${f%%:*}: $(tail -3 $O/run.txt)"
  done
  echo "9 programs in three kinds of machine compared with the processor, 3 that fail"
fi
# For tests/run.sh: this launcher has passed with the programs
[ -n "$FULL" ] && [ $bad = 0 ] && cat runtime/arm64/cuda.S runtime/arm64/gpu_shared.inc runtime/arm64/gpu_launch.inc | cksum >$O/full.ok
echo "cuda: $bad failed"
[ $bad = 0 ]
