#!/bin/sh
# Packing, pictures as files, checksums, cryptography: translates the libraries to C (tools/bytes2c.py), runs their tests and examples,
# then compares them with other programs (tests/std/pack/check.py), and once more with the compiler itself. pack.sh PART…: only these. One line at the end, 0 when all is well.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
. tools/parts.sh; runtime_objects
B=build/pack.$$
trap 'rm -rf $B $B.*' EXIT
MODULES="checksum zlib gzip zstd png qoi jpeg crypto"
fail() { echo "pack: $1"; exit 1; }
python3 tools/bytes2c.py $B.t.c --tests $MODULES sha2 aes && clang -O2 -fno-strict-aliasing -Wno-everything -Itools $B.t.c build/runtime.a -o $B.t || fail "the tests do not translate"
python3 tools/bytes2c.py $B.e.c --examples $MODULES && clang -O2 -fno-strict-aliasing -Wno-everything -Itools $B.e.c build/runtime.a -o $B.e || fail "the examples do not translate"
python3 tools/bytes2c.py $B.d.c tests/std/pack/driver.rush && clang -O2 -fno-strict-aliasing -Wno-everything -Itools $B.d.c build/runtime.a -o $B.d || fail "the driver does not translate"
$B.t </dev/null || fail "a test fails"
$B.e </dev/null || fail "an example fails"
python3 tests/std/pack/check.py $B.d "$@" </dev/null || exit 1
# The same with the compiler, when it is built
RUSH=${RUSH:-build/rush}
[ -x "$RUSH" ] || { echo "pack: no compiler at $RUSH, only the way through C was tested"; exit 0; }
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-2048}
library_folder $B.std && python3 tests/std/pack/outside.py $B.o.rush
$RUSH build --std $B.std $B.o.rush -o $B.o </dev/null >$B.o.txt 2>&1 || { grep -v '^note' $B.o.txt | head -5; fail "the driver does not compile"; }
echo "with the compiler:"
python3 tests/std/pack/check.py $B.o "$@" </dev/null
