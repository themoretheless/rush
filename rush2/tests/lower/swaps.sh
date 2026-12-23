#!/bin/bash
# tests/lower/swaps.sh [RUSH] [run options]   Exchanges of elements for every shape and container, in both modes
cd "$(dirname "$0")/../.." || exit 2
r=${1:-build/rush}; shift; d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}
python3 -I tests/lower/swaps/make.py "$d" || exit 2
runs=0; bad=0
for f in "$d"/*.rush; do for m in "" -m; do
    runs=$((runs + 1))
    got=$(perl -e 'alarm 20; exec @ARGV' "$r" run "$@" $m "$f" 2>&1 </dev/null | grep -v '^note\|^ *|')
    [ "$got" = 52 ] || { bad=$((bad + 1)); echo "BAD $(basename "$f" .rush) $m: $(echo "$got" | head -3)"; }
done; done
echo "swaps: $runs programs with 52 comparisons each, $bad wrong"; [ $runs -gt 0 ] && [ $bad = 0 ]
