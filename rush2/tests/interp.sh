#!/bin/sh
# Reference interpreter of RIR, its corpus and the generator of random programs
#   tests/interp.sh         compares      tests/interp.sh write   writes the expected results of the library test anew, to be read before they are committed
# RUSH1 as in tools/build.sh. RANDOM_FIRST and RANDOM_COUNT choose the random programs, which clang judges as well.
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
C=compiler
tools/build_interp.sh || exit 1
L="$C/base.r $C/rir.r $C/rirtext.r $C/cfg.r $C/host1.r $C/interp.r"
tools/build.sh build/interp_api $L tests/interp/api.r || exit 1
tools/build.sh build/interp_blank $L tests/interp/blank.r || exit 1
bad=0
for b in interp_api interp_api.dbg; do
  ./build/$b tests/interp/api.rir tests/interp/other.rir </dev/null >build/interp_api.out 2>&1
  [ "$1" = write ] && cp build/interp_api.out tests/interp/api.out
  if cmp -s build/interp_api.out tests/interp/api.out; then echo "build/$b: all right"; else echo "FAILED build/$b"; diff build/interp_api.out tests/interp/api.out | head -10; bad=1; fi
done
# What the strict mode says about bytes that were never written, for every form of every operation
for b in interp_blank interp_blank.dbg; do printf 'build/%s: ' $b; ./build/$b tests/interp/blank.rir 20 </dev/null || bad=1; done
tests/run_rir.sh build/interp 'build/interp --strict' 'build/interp.dbg --strict' || bad=1
tests/run_rir.sh -d tests/rir_misuse 'build/interp --strict --steps 100000' 'build/interp.dbg --strict --steps 100000' || bad=1
tests/run_rir.sh -d tests/rir_misuse -s strict -s steps build/interp || bad=1
python3 tools/rirfuzz.py ${RANDOM_FIRST:-1} ${RANDOM_COUNT:-100} --clang --tool 'build/interp.dbg --strict' </dev/null || bad=1
python3 tools/rirfuzz.py ${RANDOM_FIRST:-1} ${RANDOM_COUNT:-100} --regions --clang --tool 'build/interp.dbg --strict' </dev/null || bad=1
exit $bad
