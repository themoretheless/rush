#!/bin/sh
# linux.sh   programs, runtime and system layer for Linux on ARM64, in containers of this machine.
#   tests/linux.sh [rt|sys|kernels|programs ...]     nothing named: all
# Without Docker only what can be tested here: everything assembles, no name of macOS is left over, and programs are written.
# FULL=1: every program of the corpora, otherwise a sample, so that it ends within a minute.
# Containers: LINUX_IMAGE has gcc and glibc; LINUX_OLD, when it is there, an older glibc for the finished programs. Nothing is pulled.
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
LINUX_IMAGE=${LINUX_IMAGE:-rust:1-bookworm}; LINUX_OLD=${LINUX_OLD:-confluentinc/cp-kafka:7.6.1}
. tools/parts.sh; out=build/linux; mkdir -p $out/objects $out/programs
runtime_objects || { echo "linux: the runtime does not assemble"; exit 1; }
groups=${*:-rt sys kernels programs}; ok=0; bad=0
good() { ok=$((ok + 1)); }
fail() { bad=$((bad + 1)); echo "FAILED $*"; }
python3 -I tests/linux/names.py build/runtime_linux && good || fail "names"

# Programs of the corpus and of the language with what they print here
RUSH_MEMORY_MB=1024; export RUSH_MEMORY_MB
case " $groups " in *" programs "*)
  if [ -x build/rirc ]; then
    k=0
    for f in tests/rir/*.rir; do
      k=$((k + 1)); [ -n "$FULL" ] || [ $((k % 12)) = 0 ] || continue
      n=$(basename $f .rir); build/rirc build $f $out/programs/$n --linux 2>/dev/null </dev/null || { fail "build $n"; continue; }
      build/rirc build $f $out/programs/mac 2>/dev/null </dev/null; perl -e 'alarm 20; exec @ARGV' $out/programs/mac </dev/null >$out/programs/$n.want 2>&1; echo "status $?" >>$out/programs/$n.want
    done; rm -f $out/programs/mac
  fi
  if [ -x build/rush ]; then k=0
    for f in tests/lower/run/*.rush tests/lang/run/*.rush; do
      [ -f "$f" ] || continue; k=$((k + 1)); [ -n "$FULL" ] || [ $((k % 12)) = 0 ] || continue
      n=rush_$(basename $f .rush)
      build/rush build $f -o $out/programs/mac </dev/null >/dev/null 2>&1 || continue
      build/rush build $f --target linux-arm64 -o $out/programs/$n </dev/null >/dev/null 2>&1 || { fail "build $n"; continue; }
      perl -e 'alarm 20; exec @ARGV' $out/programs/mac </dev/null >$out/programs/$n.want 2>&1; echo "status $?" >>$out/programs/$n.want
    done; rm -f $out/programs/mac
  fi
  [ "$(ls $out/programs/*.want 2>/dev/null | wc -l)" -gt 0 ] && good || fail "no program was built: build/rirc and build/rush are missing" ;;
esac

if ! docker image inspect $LINUX_IMAGE >/dev/null 2>&1; then
  echo "linux: $ok passed, $bad failed; Docker does not run or has no $LINUX_IMAGE, so nothing was executed on Linux"
  [ $bad = 0 ]; exit
fi
for p in runtime/arm64/*.S; do clang --target=aarch64-linux-gnu -DRT_STRESS -c $p -o $out/objects/$(basename $p .S)_stress.o; done
for p in code regs; do clang --target=aarch64-linux-gnu -Iruntime/arm64 -c tests/rt/$p.S -o $out/objects/test_$p.o; done
clang --target=aarch64-linux-gnu -Iruntime/arm64 -c tests/sys/call.S -o $out/objects/test_call.o
clang --target=aarch64-linux-gnu -c tests/kernels/harness_arm64.S -o $out/objects/test_kernels.o
# x = where it stands in the container; every group in one of its own that ends within a minute
in_container() {   # NAME IMAGE SCRIPT FILES...
  name=$1; image=$2; script=$3; shift 3
  tar -cf - "$@" | perl -e 'alarm 90; exec @ARGV' docker run --rm -i --network none --cpus 2 --memory 1g --name rush-test-$name-$$ -e RUSH_MEMORY_MB=700 --entrypoint sh $image -c \
    "mkdir /tmp/x && cd /tmp/x && tar -xf - 2>/dev/null; timeout -s KILL 60 sh tests/linux/$script" >$out/$name.txt 2>&1
  status=$?
  sed -n 's/^FAILED/FAILED linux:/p' $out/$name.txt | head -20
  n=$(sed -n 's/^passed: //p' $out/$name.txt | tail -1)
  if [ $status = 0 ] && [ "${n:-0}" -gt 0 ]; then good; echo "  $name: $n passed"; else fail "$name, status $status: $(tail -2 $out/$name.txt | tr '\n' ' ' | cut -c1-200)"; fi
}
for g in $groups; do
  case $g in
    programs) in_container programs $LINUX_IMAGE programs.sh tests/linux $out/programs
      docker image inspect $LINUX_OLD >/dev/null 2>&1 && in_container programs_old $LINUX_OLD programs.sh tests/linux $out/programs ;;
    *) in_container $g $LINUX_IMAGE $g.sh tests/linux tests/rt tests/sys tests/kernels build/runtime_linux $out/objects ;;
  esac
done
echo "linux: $ok passed, $bad failed"
[ $bad = 0 ]
