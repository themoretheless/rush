#!/bin/sh
# Every repair of every message about the programs of tests/lang and tests/models is applied, one at a time, and the program is read and checked
# again. A repair is bad when its message stays, when a new mistake stands where it was written, or when it cuts a word. What is known stands in
# tests/repairs.txt; everything else fails. Takes some minutes.
#   tests/repairs.sh [write]      build/bodyfuzz is built by tests/check.sh
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here"
[ -x build/bodyfuzz ] || { echo "build/bodyfuzz is missing: run tests/check.sh"; exit 1; }
L=$(find std -name '*.rush' | sort)
out=$(mktemp)
for p in $(find tests/lang tests/models -name '*.rush' | sort); do
  perl -e 'alarm 60; exec @ARGV' build/bodyfuzz repairs $L $p </dev/null || echo "$p: ended with $?"
done | grep -v 'repairs tried' >$out
[ "$1" = write ] && cp $out tests/repairs.txt
if cmp -s $out tests/repairs.txt; then echo "repairs: ok, $(wc -l <$out | tr -d ' ') known"; else diff $out tests/repairs.txt | head -40; echo "repairs: other result"; rm $out; exit 1; fi
rm $out
