#!/bin/sh
# text.sh [MODULE ...]   std/base64, bytes, url, json, csv, toml, html, cli, diff, regex, cbor, yaml and the other text formats as machine code: examples and tests of the
# modules, then sampled and damaged texts against other implementations (tests/std/text/check_MODULE.py says which). SEED=n, COUNT=n.
# MODEL=1: on the reference model of the language instead of build/rush
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-2048}; export RUSH_MEMORY_MB
[ -n "$MODEL" ] || { RUSH="$here/build/rush run --std $here/std"; export RUSH; }
all=0
[ $# = 0 ] && set -- base64 bytes url json csv toml html cli diff regex cbor yaml
for m in "$@"; do
  if [ -n "$MODEL" ]; then { python3 tools/onmodel.py examples $m --time 200 && python3 tools/onmodel.py test std/$m.rush --time 200; } >$out/t 2>&1 </dev/null; a=$?
  else RUSH=$here/build/rush python3 tools/native.py $m >$out/t 2>&1 </dev/null; a=$?; fi
  nice -n 15 python3 tests/std/text/check_$m.py ${COUNT:-60} ${SEED:-1} >$out/c 2>&1 </dev/null; c=$?
  if [ $((a + c)) = 0 ]; then echo "text: $(tail -1 $out/t); $(tail -1 $out/c)"
  else cat $out/t $out/c; echo "text: $m FAILED"; all=1; fi
done
exit $all
