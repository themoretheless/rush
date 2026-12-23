#!/bin/sh
# x64.sh   the x86-64 back end: every encoding against clang, the programs of tests/rir and 60 random ones under Rosetta.
# Needs a Mac that can run x86-64 programs; elsewhere it says so and passes. SEED and COUNT choose other random programs
set -e
cd "$(dirname "$0")/.."
if ! arch -x86_64 /usr/bin/true 2>/dev/null; then echo "x64: skipped, this machine does not run x86-64 programs"; exit 0; fi
status=0
python3 tests/x64/encoders.py </dev/null || status=1
[ -x build/tool_x64 ] && [ -z "$(find compiler tests/x64/loader.c -newer build/tool_x64 -name '*[.rc]' | head -1)" ] || NODBG=1 tools/build_x64.sh </dev/null
[ -x build/interp ] || NODBG=1 tools/build_interp.sh </dev/null
python3 tests/x64/corpus.py </dev/null || status=1
python3 tests/x64/fuzz.py "${SEED:-1}" "${COUNT:-60}" --levels raw,1 </dev/null || status=1
exit $status
