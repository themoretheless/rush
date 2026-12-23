#!/bin/sh
# std.sh   the checker reads every signature and every body of the library, whoever needs them. A program is only refused for a mistake that
#          it reaches (docs/driver.md), so this is where the others show. With -p the prover looks at what functions of the library promise
#          (notrap, total, prove): each check that is not proved there is a mistake too. One line for each module with mistakes: number, number that
#          tests/std.txt allows, owner, first message. It fails when a module has more than its number there, so the numbers only fall.
#   tests/std.sh             all modules          tests/std.sh MODULE...   every message about them, for example: std/math.rush
#   tests/std.sh lower       writes the numbers that have become smaller into tests/std.txt
# RUSH = the compiler, otherwise build/rush
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
RUSH=${RUSH:-build/rush}
[ -x "$RUSH" ] || { echo "std: no compiler at $RUSH, sh tools/build_rush.sh makes it"; exit 1; }
t=$(mktemp -d); trap 'rm -rf $t' EXIT
. tools/parts.sh
library_folder $t/std
"$RUSH" check --library --all -p --std $t/std </dev/null >$t/out 2>$t/err; st=$?
if [ $st -gt 1 ] || [ -s $t/err ] || { [ $st = 1 ] && [ ! -s $t/out ]; }; then
  echo "FAILED the compiler ends with $st"; head -5 $t/err; echo "std: 0 passed, 1 failed"; exit 1
fi
case $1 in std/*) for m in "$@"; do grep "^$m:" $t/out; done; exit 0;; esac
[ "$(wc -l <$t/out)" -lt 1000 ] || echo "the checker keeps 1000 messages: there may be more"
find std -name '*.rush' | LC_ALL=C sort >$t/files
awk -v T=$t/table -v L="$1" '
  FILENAME ~ /std.txt$/ { if ($0 !~ /^#/ && NF >= 3) { most[$1] = $2; owner[$1] = $3; } else if ($0 ~ /^#/) head = head $0 "\n"; next }
  FILENAME ~ /files$/   { file[++n] = $1; next }
  { f = $0; sub(/:.*/, "", f); if (!(f in count)) first[f] = substr($0, length(f) + 2); count[f]++ }
  END {
    printf "%s", head > T
    for (i = 1; i <= n; i++) {
      f = file[i]; c = count[f] + 0; m = (f in most) ? most[f] + 0 : 0; o = (f in owner) ? owner[f] : "nobody"; all += c
      if (c > m) { bad++; word = "FAILED" } else word = "open  "
      if (c > 0) printf "%s %-24s %4d of %4d  %-6s %s\n", word, f, c, m, o, substr(first[f], 1, 150)
      print f, (c < m ? c : m), o > T
    }
    print "std: " n - bad " passed, " bad + 0 " failed, " all " mistakes in all"
    exit bad > 0
  }' tests/std.txt $t/files $t/out; st=$?
[ "$1" = lower ] && cp $t/table tests/std.txt
exit $st
