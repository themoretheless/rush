#!/bin/sh
# The declarations of the library (spec/api) agree with themselves, with the layers of 9.2 and with the programs in tests/programs
cd "$(dirname "$0")/.." || exit 2
mkdir -p build
for t in check layers aliases plant; do python3 -I "tools/api/$t.py" >"build/api-$t.log" 2>&1 </dev/null & eval "p_$t=$!"; done
bad=0
for t in check layers aliases plant; do eval "wait \$p_$t" || { bad=1; echo "api: $t"; cat "build/api-$t.log"; }; done
[ $bad = 0 ] && echo "declarations of the library: ok"
exit $bad
