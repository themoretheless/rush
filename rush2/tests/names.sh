#!/bin/sh
# names.sh   the files of the compiler become one program, and the seed knows no modules: every function and every structure
#            needs a name of its own, also across parts that are not joined yet
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
# Programs, and what only tests put together
files=$(grep -L '^fn main()' compiler/*.r | grep -v -e /a64load.r -e /objtext.r -e /treetext.r -e /mttext.r -e /damage.r)
# rush.r is joined with all of them as well, so its names count like theirs
files="$files $(ls compiler/rush.r 2>/dev/null)"
awk '/^(fn|struct) / {
       n = $2; sub(/[({].*/, "", n); all++
       if (n in at) { print "FAILED " n " stands in " at[n] " and in " FILENAME; bad++ } else at[n] = FILENAME
     }
     END { print "names: " all - bad " passed, " bad + 0 " failed"; exit bad > 0 }' $files || exit 1
# A value of a structure that lacks a field, or has one that does not exist: the seed says nothing, the program crashes
python3 -I tools/fields.py $files
