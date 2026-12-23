#!/bin/sh
# Tests of the system layer: the wrappers from C, then the modules of the library as far as the compiler runs them.
# KEEP=1 leaves the built files in build/sys
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2
out=build/sys; mkdir -p $out
[ -f runtime/arm64/rt.inc ] || { echo "sys: runtime/arm64/rt.inc is not there, nothing was tested"; exit 2; }
rm -f $out/*.o
for f in runtime/arm64/*.S; do
  n=$(basename "$f" .S); [ "$n" = stress ] && continue
  clang -c -arch arm64 -Iruntime/arm64 "$f" -o $out/$n.o || { echo "sys: $f does not assemble"; exit 1; }
done
clang -arch arm64 -O1 -Wall -Wno-unused-function -Iruntime/arm64 tests/sys/harness.c tests/sys/call.S $out/*.o -lutil -o $out/harness || { echo "sys: the harness does not build"; exit 1; }
$out/harness </dev/null >$out/harness.txt 2>&1; status=$?
if [ $status != 0 ]; then cat $out/harness.txt; echo "sys: FAILED, status $status"; exit 1; fi
clang -arch arm64 -O2 -Wall tests/sys/head.c $out/head.o -o $out/head || { echo "sys: the test of the heads does not build"; exit 1; }
$out/head </dev/null >$out/head.txt 2>&1 || { cat $out/head.txt; echo "sys: FAILED, heads of HTTP"; exit 1; }
# Protected connections: as they are delivered, and with the authority of the test
frameworks="-lutil -framework Security -framework CoreFoundation"; rest=$(ls $out/*.o | grep -v /tls.o)
clang -c -arch arm64 -DTLS_TEST -Iruntime/arm64 runtime/arm64/tls.S -o $out/tls_test.o2 &&
clang -arch arm64 -O1 -Wall tests/sys/tls.c $rest $out/tls.o $frameworks -o $out/tls_plain &&
clang -arch arm64 -O1 -Wall -DTLS_TEST tests/sys/tls.c $rest $out/tls_test.o2 $frameworks -o $out/tls_test || { echo "sys: the test of protected connections does not build"; exit 1; }
mkdir -p $out/authority
python3 -I tests/sys/tls_server.py "$PWD/$out/authority" $out/tls_plain $out/tls_test </dev/null >$out/tls.txt 2>&1 || { cat $out/tls.txt; echo "sys: FAILED, protected connections"; exit 1; }
# The library: its declarations, the translation of the rights, then its tests, examples and programs through the compiler, when there is one
bad=0
python3 -I tests/sys/contract.py || bad=1
python3 -I tools/rights_rush.py --check >/dev/null || { echo "sys: std/rights.rush is not the translation of compiler/rights.r"; bad=1; }
if [ -x build/rush ]; then
  export RUSH_MEMORY_MB=1024 RUSH_HOW=${RUSH_HOW--m}
  for what in tests examples; do python3 tests/sys/compiled.py build/rush $what </dev/null || bad=1; done
  python3 tests/sys/programs.py --rush build/rush rights_files other_programs rights_net rights_ways bounds lines_of_log database database_nested web web_beside thousand </dev/null || bad=1
  python3 -I tests/sys/client.py build/rush </dev/null || bad=1
  build/rush build $RUSH_HOW --std std -o $out/https tests/sys/https.rush </dev/null >$out/https.txt 2>&1 &&
  python3 -I tests/sys/tls_server.py "$PWD/$out/authority" $out/https </dev/null >>$out/https.txt 2>&1 || { cat $out/https.txt; echo "sys: FAILED, https"; bad=1; }
else echo "sys: no build/rush, the library was not run"; fi
tail -1 $out/harness.txt
[ -n "$KEEP" ] || rm -rf $out
exit $bad
