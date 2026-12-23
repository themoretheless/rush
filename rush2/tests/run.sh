#!/bin/sh
# run.sh   all tests: every tests/*.sh, tests/rt and tests/image, two at a time, one line for each: ok or FAILED, seconds, its summary.
#   tests/run.sh             tests/run.sh NAME...   only these, for example: tests/run.sh rir lower
# build/tests/NAME.out keeps what each one wrote. A test that takes more than LIMIT seconds (default 280) is ended and counts as failed.
# RUSH1 as in tools/build.sh. Status 0 when all have passed
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
out=build/tests; mkdir -p $out; rm -f $out/*.out $out/*.line
began=$(date +%s)
# The compiler first, several tests use it
. tools/parts.sh
if [ ! -x build/rush ] || [ -n "$(find compiler runtime/arm64 std tools -newer build/rush -type f 2>/dev/null | head -1)" ]; then
  NODBG=1 nice -n 10 sh tools/build_rush.sh >$out/build.log 2>&1 || { echo "FAILED to build build/rush"; head -5 $out/build.log; exit 1; }
fi
# cuda.sh runs programs too (FULL=1), which takes longer, when the launcher is another one than at its last full run without a mistake
[ "$(cat runtime/arm64/cuda.S runtime/arm64/gpu_shared.inc runtime/arm64/gpu_launch.inc | cksum)" = "$(cat build/cudart/full.ok 2>/dev/null)" ] || cuda_full=1
skipped=
list=
for t in tests/*.sh tests/rt/run.sh tests/image/run.sh; do
  [ -f $t ] || continue
  n=$(echo $t | sed 's|^tests/||; s|/run.sh$||; s|\.sh$||')
  case $n in
    run) continue;;
    run_rir) skipped="$skipped\nskipped run_rir: an older form of rir"; continue;;
  esac
  if [ $# -gt 0 ]; then case " $* " in *" $n "*) ;; *) continue;; esac; fi
  list="$list $n:$t"
done
one() {   # NAME:SCRIPT
  n=${1%%:*}; s=${1#*:}; from=$(date +%s); most=${LIMIT:-280}
  [ "$n$cuda_full" = cuda1 ] && { export FULL=1; most=${LIMIT:-600}; }
  perl -e 'setpgrp(0, 0); alarm shift; $SIG{ALRM} = "DEFAULT"; exec @ARGV' $most nice -n 10 sh $s </dev/null >$out/$n.out 2>&1; st=$?
  word="ok    "; [ $st = 0 ] || word=FAILED
  last=$(grep -E "(passed|right|wrong|FAILED|all)" $out/$n.out | tail -1 | cut -c1-120)
  [ $st = 142 ] && last="ended after $most seconds"
  printf '%s %-9s %4ds  %s\n' "$word" "$n" $(($(date +%s) - from)) "$last" >$out/$n.line
  [ $n = cuda ] && unset FULL
  cat $out/$n.line
}
half() { i=0; for t in $list; do i=$((i + 1)); [ $((i % 2)) = $1 ] && one $t; done; }
half 0 & a=$!
half 1 & b=$!
wait $a; wait $b
[ $# = 0 ] && [ -n "$skipped" ] && printf "${skipped#\\n}\n"
good=$(cat $out/*.line | grep -c "^ok"); bad=$(cat $out/*.line | grep -c "^FAILED")
echo "all: $good passed, $bad failed, $(($(date +%s) - began)) seconds"
[ $bad = 0 ]
