#!/bin/sh
# gpu.sh   tests of the Metal back end and its launcher: shared kernels, random ones and damaged ones, all with the interpreter of
# RIR as the judge, then the launcher alone with several threads. Without a GPU only the texts are made.
# RUSH1 as in tools/build.sh. More random kernels: tests/gpu/random_kernels.py and tool_gputest
cd "$(dirname "$0")/.." || exit 1
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}
rm -rf build/gpu/rand build/gpu/damaged; mkdir -p build/gpu/rand
R=runtime/arm64; O=build/gpu
tests/gpu/build.sh $O launch >$O/build.log 2>&1 || { echo "gpu: the launcher does not build"; head -5 $O/build.log; exit 1; }
objects=
for p in $(sed -n 's/^parts="\(.*\)"$/\1/p' tests/rt/run.sh) gpu; do objects="$objects $PWD/$O/$p.o"; done
c=compiler
EXTRA="$objects" tools/build.sh $O/tool_gputest $c/base.r $c/rir.r $c/rirtext.r $c/cfg.r $c/decfloat.r $c/host1.r $c/interp.r $c/gpu_case.r $c/gpu_ref.r \
  $c/gpu_common.r $c/gpu_range.r $c/gpu_narrow.r $c/gpu_bound.r $c/gpu_shape.r $c/gpu_blob.r $c/msl_expr.r $c/msl.r $c/msl_unit.r $c/ptx.r $c/ptx_ops.r $c/ptx_flow.r $c/ptx_unit.r $c/tool_gputest.r >$O/build.log 2>&1 &&
  [ -x $O/tool_gputest ] && [ -x $O/tool_gputest.dbg ] || { echo "gpu: does not build"; head -5 $O/build.log; exit 1; }
bad=0
# $1 = name; 0 and 1 are answers of the tools, everything else is a crash
wrong() { bad=$((bad + 1)); echo "FAILED $1"; grep -v " 0 wrong$" $O/$1.txt | head -5; }
run() { name=$1; shift; "$@" </dev/null >$O/$name.txt 2>&1 || wrong $name; }
python3 tests/gpu/random_kernels.py $O/rand 1 60 any >/dev/null && python3 tests/gpu/random_kernels.py $O/rand 501 60 floats >/dev/null &&
  python3 tests/gpu/damage.py $O/damaged 3000 1 tests/gpu/*.rir
# 250 at a time, because the tool keeps everything it has read
for g in 0 1 2 3 4 5 6 7 8 9 10 11; do
  files=$(i=$((g * 250)); while [ $i -lt $((g * 250 + 250)) ]; do echo "$O/damaged/d$i.rir"; i=$((i + 1)); done)
  $O/tool_gputest.dbg p $files </dev/null 2>&1; [ $? -le 1 ] || echo "runtime error in group $g"
done | grep -a "rir: \|out of range\|Sanitizer\|runtime error\|E0999" >$O/damaged.txt
if grep -q "out of range\|Sanitizer\|runtime error\|E0999" $O/damaged.txt; then
  bad=$((bad + 1)); echo "FAILED damaged"; grep "out of range\|Sanitizer\|runtime error\|E0999" $O/damaged.txt | head -3
fi
refusals=$(grep -c "rir: " $O/damaged.txt)
[ "$refusals" -gt 500 ] || { bad=$((bad + 1)); echo "FAILED damaged: only $refusals refusals"; }
if $O/launch 1 </dev/null >$O/launch.txt 2>&1; then :; elif grep -q "^no GPU" $O/launch.txt; then echo "gpu: $(head -1 $O/launch.txt); $refusals damaged kernels refused, $bad parts failed"; exit $bad; else wrong launch; fi
run cases $O/tool_gputest ab30 tests/gpu/*.rir
run outside $O/tool_gputest.dbg f tests/gpu/*.rir
run rand $O/tool_gputest b30 $O/rand/*.rir
RUSH=${RUSH:-build/rush}
if [ -x "$RUSH" ]; then             # the module gpu of the library, in memory and as an executable. Not in tests/gpu: that folder would be a module gpu itself
  (. tools/parts.sh; library_folder $O/lib)
  "$RUSH" --std $O/lib tests/gpu_info.rush </dev/null >$O/module.txt 2>&1 && "$RUSH" build --std $O/lib tests/gpu_info.rush -o $O/module </dev/null >>$O/module.txt 2>&1 &&
    $O/module </dev/null >>$O/module.txt 2>&1 && [ "$(grep -c '^[01] GPU$' $O/module.txt)" = 2 ] || wrong module
  # Programs with par(gpu) that compare the GPU with the processor themselves, then those that have to fail
  : >$O/programs.txt
  for f in picture matmul spheres functions stencil own tree totals loss order; do
    "$RUSH" --std $O/lib tests/gpu/rush/$f.rush </dev/null 2>/dev/null >$O/program.txt; tail -1 $O/program.txt | sed "s/^/$f: /" >>$O/programs.txt
  done
  [ "$(grep -c ': 0 wrong, [1-9][0-9]* launches$' $O/programs.txt)" = 10 ] || wrong programs
  "$RUSH" --std $O/lib tests/gpu/rush/index.rush </dev/null >$O/index.txt 2>&1; [ $? = 101 ] && grep -q "index 700 is outside 0..8" $O/index.txt && grep -q "index.rush:5:" $O/index.txt || wrong index
  "$RUSH" --std $O/lib tests/gpu/rush/text.rush </dev/null >$O/text.txt 2>&1; [ $? = 101 ] && grep -q "text.rush:1:" $O/text.txt && ! grep -q "note:" $O/text.txt || wrong text
  for f in --std --no-gpu; do   # subnormal numbers are zero, on the processor too
    "$RUSH" $([ $f = --std ] || echo $f) --std $O/lib tests/gpu/rush/small.rush </dev/null >$O/small.txt 2>&1; grep -q '^0.0 0.0$' $O/small.txt || wrong small
  done
  # Random programs about the order of launches and the work of the processor; the library comes from the compiler itself
  python3 tests/gpu/random_order.py $O/order 1 6 "$RUSH" </dev/null >$O/order.txt 2>&1 || wrong order
  for f in 'total_fails:index 140002' 'total_overflow:addition overflows' 'first_fails:index 5000'; do
    "$RUSH" --std $O/lib tests/gpu/rush/${f%%:*}.rush </dev/null >$O/total.txt 2>&1; [ $? = 101 ] && grep -q "${f#*:}" $O/total.txt || wrong total
  done
  for f in file:E0710 float64:E0711 lists:E0712 memory:E0713; do
    "$RUSH" --std $O/lib tests/gpu/rush/${f%:*}.rush </dev/null >$O/refused.txt 2>&1; grep -q "${f#*:}" $O/refused.txt || wrong refused
  done
fi
launches=$(cat $O/cases.txt $O/outside.txt $O/rand.txt | sed -n 's/.* files, \([0-9]*\) launches.*/\1/p' | paste -sd+ - | sed 's/$/+0/' | bc)
echo "gpu: $launches launches compared with the interpreter, $refusals of 3000 damaged kernels refused, $bad parts failed"
[ $bad = 0 ]
