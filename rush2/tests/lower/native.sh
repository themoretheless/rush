#!/bin/bash
# tests/lower/native.sh [RUSH]   programs with files, tasks and connections: machine code only, in both modes. FILE and NEW stand for files of the test
cd "$(dirname "$0")/../.." || exit 2
r=${1:-build/rush}; d=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$d"' EXIT; printf 'abc' > "$d/file.txt"
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}; runs=0; bad=0
for f in tests/lower/native/*.rush; do for m in "" -m; do
    runs=$((runs + 1)); sed "s#FILE#$d/file.txt#g; s#NEW#$d/new.txt#g" "$f" > "$d/p.rush"
    got=$(perl -e 'alarm 20; exec @ARGV' "$r" run $m --allow "fs.read:$d/file.txt" --allow "fs.read:$d/new.txt" --allow "fs.write:$d/new.txt" --allow net:127.0.0.1 --allow listen:0 "$d/p.rush" 2>&1 </dev/null | grep -v '^note\|^repaired\|^  [0-9]')
    [ "$got" = "$(cat "${f%.rush}.out")" ] || { bad=$((bad + 1)); echo "BAD $(basename "$f" .rush) $m: $(echo "$got" | tail -3)"; }
done; done
echo "native: $runs runs, $bad wrong"; [ $runs -gt 0 ] && [ $bad = 0 ]
