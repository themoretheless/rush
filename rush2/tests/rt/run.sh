#!/bin/sh
# Builds the runtime twice, as it ships and with random pauses at the places where the order of steps of several
# threads matters (RT_STRESS), and runs the tests of tests/rt with both, at most 4 programs at a time. Tasks and
# loops are also tested with RUSH_THREADS = 1, 2 and 3 (names with a number). lock_model.py goes through all
# orders of steps of the lock of shared values.
#   tests/rt/run.sh          tests
#   tests/rt/run.sh bench    speed, tests/rt/bench.c
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=$root/build/rt
mkdir -p "$out"
parts="macos macos_sys linux linux_sys memory thread region entry pieces lock task scope image trap text signal pool ring par stall output start stress sys sysnet sysproc door"

# $1 = suffix, $2 = flags
assemble() {
  objects=
  for p in $parts; do
    clang $2 -c "$root/runtime/arm64/$p.S" -o "$out/$p$1.o"
    objects="$objects $out/$p$1.o"
  done
  for p in code regs; do clang -I "$root/runtime/arm64" -c "$here/$p.S" -o "$out/$p.o"; done
  objects="$objects $out/code.o $out/regs.o"
}

# $1 = test, $2 = suffix
link() {
  clang -O1 -g -Wall -Wno-unused-function -Wno-infinite-recursion -o "$out/$1$2" "$here/$1.c" $objects
}

if [ "$1" = bench ]; then
  assemble "" ""
  clang -O2 -g -Wall -Wno-unused-function -o "$out/bench" "$here/bench.c" $objects
  exec "$out/bench" < /dev/null
fi

assemble "" ""
for t in region trap pool start unwind; do link $t ""; done
assemble _stress -DRT_STRESS
for t in region trap pool start unwind; do link $t _stress; done

# $1 = how it is called in the list, $2 = program, rest = arguments
rm -f "$out"/*.txt
run() {
  name=$1; program=$2; shift 2
  { "$out/$program" "$@" < /dev/null > "$out/$name.txt" 2>&1 && echo "exit 0" || echo "exit $?"; } > "$out/$name.status.txt"
}
( run region region; run unwind unwind 100; run unwind_stress unwind_stress 20; run start start; run start_stress start_stress; RUSH_THREADS=1 run pool_stress_1 pool_stress 1 ) &
( run trap trap; run trap_stress trap_stress; RUSH_THREADS=1 run pool_1 pool 2 ) &
( run pool pool 10; RUSH_THREADS=2 run pool_stress_2 pool_stress 1 ) &
( run pool_stress pool_stress 2; run region_stress region_stress; RUSH_THREADS=3 run pool_stress_3 pool_stress 1 ) &
wait
failed=0
python3 -I "$here/lock_model.py" > "$out/lock_model.txt" || { failed=1; echo "FAILED  lock_model"; tail -40 "$out/lock_model.txt"; }
python3 -I "$here/ring_model.py" > "$out/ring_model.txt" || { failed=1; echo "FAILED  ring_model"; tail -40 "$out/ring_model.txt"; }
for t in region trap pool start unwind unwind_stress region_stress trap_stress pool_stress start_stress pool_1 pool_stress_1 pool_stress_2 pool_stress_3; do
  if [ "$(cat "$out/$t.status.txt")" = "exit 0" ]; then echo "passed  $t"; else failed=1; echo "FAILED  $t"; cat "$out/$t.txt" "$out/$t.status.txt"; fi
done
exit $failed
