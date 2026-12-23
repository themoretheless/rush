#!/bin/sh
# lang.sh   conformance tests of the language: tests/lang/SECTION/NAME.rush, run by build/rush in the interpreter
# RUSHC = another compiler. Without one the tests are only compared with the reference model.
#   tests/lang.sh machine ...   as machine code instead
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
c=${RUSHC:-build/rush}; how=--interp
if [ "$1" = machine ]; then how=; shift; fi
if [ -x "$c" ]; then
  exec python3 tests/lang/run.py --cmd "$c $how {}" --test-cmd "$c $how --test {}" --check-cmd "$c --check {}" --fmt-cmd "$c fix --show {}" --short "$@" </dev/null
fi
echo "lang: no compiler at $c; the tests are compared with the reference model"
exec python3 tests/lang/run.py --short --model "$@" </dev/null
