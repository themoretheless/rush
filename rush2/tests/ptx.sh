#!/bin/sh
# ptx.sh   tests of the CUDA back end without a card: a strict validator of PTX, the texts of all kernels for several
#          targets, and the launcher against an imitation of the driver that runs them; results as in the interpreter of RIR
# RUSH1 as in tools/build.sh. SEED = other random kernels and damages, ROUNDS, DAMAGED = how many of each kind
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
mkdir -p build
c=compiler; b=build; g=tests/gpu; failed=$b/ptx-failed
: >$failed
seed=${SEED:-1}; rounds=${ROUNDS:-100}
wrong() { echo "FAILED $*"; echo "$*" >>$failed; }        # a file, because half of the tests run in the background
case $(uname) in Darwin) shared=-dynamiclib; so=dylib;; *) shared="-shared -fPIC"; so=so;; esac
warn="-Wall -Wextra -Wno-missing-field-initializers -Wno-format-extra-args -Wno-format-security -Wno-cast-function-type"

# ---- build ----
clang -std=gnu2x $warn -O1 -g -fsanitize=address,undefined $g/ptxi/ptxi_load.c $g/ptxi/ptxi_run.c $g/ptxi/ptxi_check.c -o $b/ptxi_check -lm >$b/ptx-c1.log 2>&1 & p1=$!
clang -std=gnu2x $warn -O2 $shared -fvisibility=hidden $g/fakecuda/fakecuda.c $g/ptxi/ptxi_load.c $g/ptxi/ptxi_run.c -o $b/libfakecuda.$so -lm >$b/ptx-c2.log 2>&1 & p2=$!
base="$c/base.r $c/rir.r $c/rirtext.r $c/cfg.r $c/decfloat.r"
back="$c/gpu_common.r $c/gpu_range.r $c/gpu_narrow.r $c/gpu_bound.r $c/gpu_case.r $c/ptx.r $c/ptx_ops.r $c/ptx_flow.r $c/gpu_blob.r $c/ptx_unit.r $c/cuda.r $c/cuda_run.r $c/cuda_blob.r"
wait $p1 || wrong "build"; wait $p2 || wrong "build"
sh tools/build.sh "$here/$b/tool_cudarun" $base $c/host1.r $back $c/tool_cudarun.r >$b/ptx-t1.log 2>&1 & p3=$!
sh tools/build.sh "$here/$b/tool_cuda" $base $c/host1.r $c/interp.r $c/gpu_ref.r $back $c/tool_cuda.r >$b/ptx-t2.log 2>&1 & p4=$!
for p in $p3 $p4; do wait $p || wrong "build"; done
for f in c1 c2 t1 t2; do [ -s $b/ptx-$f.log ] && { wrong "build"; head -5 $b/ptx-$f.log; }; done
[ -s $failed ] && { echo "ptx: does not build"; exit 1; }
lib=$here/$b/libfakecuda.$so

# ---- the validator ----
said=$($b/ptxi_check -cases $g/ptxi/cases.txt </dev/null 2>&1) || wrong "validator"
echo "validator: $said"

# ---- the launcher ----
for f in $g/cuda/*.txt; do
  s=$(basename $f .txt); [ $s = errors ] && continue
  for v in "" .dbg; do
    FAKECUDA=$(sed -n 's/^# FAKECUDA //p' $f) $b/tool_cudarun$v $lib $f $g/cuda/kernels.rir </dev/null >$b/ptx-$s$v.out 2>&1
    cmp -s $b/ptx-$s$v.out $g/cuda/$s.out || { wrong "$f: $b/ptx-$s$v.out is different from $g/cuda/$s.out"; diff $g/cuda/$s.out $b/ptx-$s$v.out | head -5; }
  done
done
echo "launcher: $(ls $g/cuda/*.out | wc -l | tr -d ' ') scripts"
python3 $g/cuda/errors.py $b/tool_cudarun.dbg $lib 3 || wrong "errors of the driver"

# ---- the texts for several targets ----
mine="$g/*.rir $g/ptx/*.rir"
cases() { { echo x; echo BODY; $b/tool_cuda$1 x p2t$2 $mine </dev/null; } >$b/ptx-$2$1.cases 2>&1; }
texts() { cases "" $1; $b/ptxi_check -cases $b/ptx-$1.cases >$b/ptx-$1.out 2>&1 || { wrong "texts for sm_$1"; head -3 $b/ptx-$1.out | cut -c1-300; }; }
texts 80 & texts 90 & wait; texts 100 & texts 120 & wait
echo "texts for sm_80, sm_90, sm_100 and sm_120: $(tail -1 $b/ptx-120.out)"
cases .dbg 80
cmp -s $b/ptx-80.cases $b/ptx-80.dbg.cases || wrong "the builds of tool_cuda give different texts"

# ---- kernels: the bytes of the interpreter in every kind of machine ----
run() {                                                      # run NAME SETTINGS COMMAND...
  out=$b/ptx-run-$1.out; name="$1 ($2)"; settings=$2; shift 2
  FAKECUDA=$settings "$@" </dev/null >$out 2>&1 || { wrong "kernels, $name"; head -4 $out | cut -c1-300; }
  echo "$name: $(tail -1 $out)"
}
# Two at a time: the machine is shared
run linux world=linux $b/tool_cuda.dbg $lib gm5 $mine &
run windows "world=windows seed=$seed" $b/tool_cuda $lib m4bkr2 $mine &
wait
run grace "world=ats sm=90 seed=2" $b/tool_cuda $lib m3t90 $mine &
run jetson "world=jetson threads=64 seed=3" $b/tool_cuda $lib m6b $mine &
wait
run small "world=linux total=5M grid=2 threads=8" $b/tool_cuda $lib gbm2 $mine &
run slow "world=linux threads=16 cost=100000000000 seed=4" $b/tool_cuda $lib m7r2 $mine &
for k in any floats tight; do rm -rf $b/ptx-rnd/$k; mkdir -p $b/ptx-rnd/$k; python3 $g/random_kernels.py $b/ptx-rnd/$k $((seed * 1000)) $rounds $k >/dev/null || wrong "random kernels"; done
wait
for k in any floats tight; do run random-$k "world=linux seed=$seed" $b/tool_cuda $lib m5b $b/ptx-rnd/$k/*.rir & [ $k = floats ] && wait; done
wait

# ---- damaged inputs ----
rm -rf $b/ptx-texts $b/ptx-damaged; mkdir -p $b/ptx-texts
for f in saxpy loops switches atomics trap_axes slots_mixed; do $b/tool_cuda x l1p $g/$f.rir </dev/null >$b/ptx-texts/$f.ptx; done
python3 $g/ptx/damage.py $b/ptxi_check $b/tool_cuda.dbg ${DAMAGED:-1000} $seed $b/ptx-damaged $mine $b/ptx-texts/*.ptx || wrong "damaged inputs"

# ---- kernels of real programs, and the script for a real card against the imitation ----
if [ -x $b/rush ]; then
  python3 $g/rush/make.py $b/rush $b/tool_cuda $b/ptx-programs || wrong "kernels of programs"
  $b/ptxi_check -cases $b/ptx-programs/texts.cases >$b/ptx-programs.out 2>&1 || { wrong "texts of programs"; head -3 $b/ptx-programs.out | cut -c1-300; }
else echo "programs: not run, tools/build_rush.sh makes build/rush"; fi
python3 $g/card/check.py $g/card/cases.xz --library $lib </dev/null >$b/ptx-card.out 2>&1 || { wrong "tests/gpu/card/check.py"; tail -4 $b/ptx-card.out | cut -c1-300; }
grep "^result" $b/ptx-card.out | sed 's/^result/card script/'

echo "ptx: $(wc -l <$failed | tr -d ' ') failed"
[ ! -s $failed ]
