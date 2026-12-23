#!/bin/sh
# whole.sh   the nine programs of tests/programs and the sixty of tests/models as machine code, with and without --copies, and their test blocks
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
[ -x "${RUSH:-build/rush}" ] || { echo "whole: no compiler at ${RUSH:-build/rush}"; exit 1; }
exec python3 tests/whole.py "$@" </dev/null
