#!/bin/sh
# proved.sh [all]   runs the programs that exist with every check, also those that are proved; one that fails was proved wrongly (tests/proved.py)
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
[ -x "${RUSH:-build/rush}" ] || { echo "proved: no compiler at build/rush, sh tools/build_rush.sh makes it"; exit 1; }
export RUSH_MEMORY_MB=1024 PYTHONDONTWRITEBYTECODE=1
exec python3 tests/proved.py "$@" </dev/null
