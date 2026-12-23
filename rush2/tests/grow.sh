#!/bin/sh
# grow.sh   tools/growcheck.py on the compiler, the server and the x86-64 back end: a table that grows while its old buffer is in use loses writes
# without a word. Under two minutes, builds nothing
cd "$(dirname "$0")/.." || exit 1
# The files that a build script gives to tools/build.sh
files() { sed 's/^set -e$//; s/^\( *\)runtime_objects.*$//; s/^library_object.*$//' "$1" | sed 's|exec [^ ]*tools/build.sh|echo|; s|sh tools/build.sh|echo|; s|^tools/build.sh|echo|' >"$t/list.sh"; (cd . && . tools/parts.sh && . "$t/list.sh") 2>/dev/null | tr ' ' '\n' | grep '\.r$' | sort -u; }
t=$(mktemp -d); bad=0
for b in rush mcp x64; do
  perl -e 'alarm 170; exec @ARGV' nice -n 15 python3 tools/growcheck.py $(files tools/build_$b.sh) >"$t/$b" || bad=1
  sed "s/^growcheck:/$b:/" "$t/$b"
done
rm -rf "$t"
exit $bad
