#!/bin/sh
# geo.sh   the modules geom geo sdf bvh stl obj ply: their tests and examples, and the programs of tests/std/geo. One line, status 0 or 1.
#          Modules run through tools/rush2cpp.py, programs as machine code of build/rush; `areas` and `search` look at inner functions, so they
#          and all programs without a compiler go through the translator too
cd "$(dirname "$0")/.." || exit 1
t=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf $t' EXIT
passed=0; failed=0
look() { if [ "$1" = 0 ]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "FAILED $2"; tail -5 "$3" | cut -c1-400; fi; }
RUSH=${RUSH:-build/rush}; export RUSH_MEMORY_MB=1024
. tools/parts.sh; library_folder $t/std
run() {
  case $1 in *areas*|*search*) inner=1;; *) inner=;; esac
  rights=; case $1 in *files.rush) rights="--allow fs.read:$t/files/ --allow fs.write:$t/files/out.stl --allow fs.write:$t/files/out.obj --allow fs.write:$t/files/out.ply";; esac
  if [ -x "$RUSH" ] && [ -z "$inner" ]; then perl -e 'alarm 100; exec @ARGV' "$RUSH" run --std $t/std $rights "$1"; else python3 tools/rush2cpp.py -O2 run "$1"; fi
}
for m in geom geo sdf bvh stl obj ply; do
  python3 tools/rush2cpp.py examples $m >$t/out 2>&1 </dev/null; look $? "examples of $m" $t/out
  grep -q '^test "' std/$m.rush || continue
  python3 tools/rush2cpp.py test std/$m.rush >$t/out 2>&1 </dev/null; look $? "tests of $m" $t/out
done
for p in tests/std/shapes/*.rush; do
  n=$(basename $p .rush)
  [ $n = files ] && { mkdir $t/files; python3 tests/std/shapes/files.py $t/files write; sed "s#FOLDER#$t/files#" $p >$t/files.rush; p=$t/files.rush; }
  run $p >$t/out 2>&1 </dev/null; look $? "$n" $t/out
  [ $n = files ] && { python3 tests/std/shapes/files.py $t/files read >$t/out 2>&1; look $? "files read by python" $t/out; }
done
python3 tools/rush2cpp.py run tests/std/shapes/order.rush >$t/a 2>&1 </dev/null && python3 tools/rush2cpp.py --backwards run tests/std/shapes/order.rush >$t/out 2>&1 </dev/null && cmp $t/a $t/out >>$t/out
look $? "parallel loops in another order" $t/out
python3 tests/std/shapes/geom_exact.py python3 tools/rush2cpp.py run >$t/out 2>&1
look $? "geom against exact arithmetic" $t/out
echo "geo: $passed passed, $failed failed"; [ $failed = 0 ]
