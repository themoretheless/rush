#!/bin/sh
# rushi.sh FILE   lowers a program and runs it in the interpreter, for tests/lang/run.py --cmd: status 0, 1 = errors, 101 = a check failed
here=$(cd "$(dirname "$0")/../.." && pwd)
f=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/std"; ln -s "${CORE:-$here/std/core}" "$t/std/core"; ln -s "$here/tests/lower/lib/std/lab" "$t/std/lab"; ln -s "$here/tests/lanes/lib/std/more" "$t/std/more"
cd "$t" || exit 70
"${RUSHC:-$here/build/rushc}" $(find -L std -name '*.rush' | sort) "$f" >p.rir 2>p.err </dev/null; st=$?
[ $st = 0 ] || { cat p.err >&2; exit $st; }
"${INTERP:-$here/build/interp}" run p.rir --strict </dev/null >p.out 2>p.bad; st=$?
if [ $st != 0 ]; then cat p.out; cat p.bad >&2; exit 70; fi
last=$(tail -n 1 p.out)
case "$last" in
"trap site "*) sed '$d' p.out
  set -- $(grep "^; site ${last#trap site } " p.rir | cut -c3- | cut -d' ' -f1-4)
  k=$(echo index addition subtraction multiplication zero conversion assertion contract unreachable slice negation shift memory stack missing other | cut -d' ' -f"${3:-16}")
  echo "error: kind $k" >&2; echo "  --> $4" >&2; exit 101 ;;
"trap kind "*) sed '$d' p.out; echo "error: kind other" >&2; exit 101 ;;
"= "*) sed '$d' p.out; exit "${last#= }" ;;
*) cat p.out; echo "no result" >&2; exit 70 ;;
esac
