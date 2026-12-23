#!/bin/sh
# Tensors, training, model files, tokens and language models: std/{tensor,nn,weights,gguf,safetensors,token,tools,llm,eval}.rush.
# The tests and examples inside of the modules, then the programs of tests/std/llm, whose expected numbers Python computes.
# One line at the end, status 0 or 1. With a compiler (RUSH, otherwise build/rush when it is there) everything runs as machine code;
# MODEL=1 takes the reference model instead, which is slow and checks the compiler.
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2
out=build/llm; mkdir -p $out; rm -f $out/*.txt
RUSH=${RUSH:-$here/build/rush}; export RUSH
export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}
[ -n "$MODEL" ] || [ ! -x "$RUSH" ] || export RUSH_RUN="$RUSH run {}"
mods=""; for m in ${MODULES:-tensor nn weights gguf safetensors jinja token tools llm eval}; do [ -f std/$m.rush ] && mods="$mods $m"; done

one() { n=$1; shift; perl -e 'alarm 300; exec @ARGV' nice -n 15 "$@" >$out/$n.txt 2>&1 </dev/null && return 0; echo "$n" >>$out/failed.txt; return 1; }
modules() { for m in $mods; do
  if [ -n "$RUSH_RUN" ]; then one "module-$m" python3 tools/libtest.py $m
  else one "test-$m" python3 tools/onmodel.py test std/$m.rush --time 300; one "module-$m" python3 tools/onmodel.py examples $m --time 300; fi; done; }
programs() { for p in tests/std/llm/*.py; do n=$(basename $p .py); [ $n = common ] || one "$n" python3 $p; done; }
modules & a=$!
programs & b=$!
wait $a; wait $b
if [ -f $out/failed.txt ]; then
  for n in $(sort $out/failed.txt); do echo "== $n"; tail -12 $out/$n.txt | cut -c1-300; done
  echo "llm: FAILED: $(sort $out/failed.txt | tr '\n' ' ')"; exit 1
fi
said=$(for p in $out/*.txt; do n=$(basename $p); [ "${n#test-}" = "$n" ] && [ "${n#module-}" = "$n" ] && tail -1 $p; done | tr '\n' ' ')
echo "llm: $(echo $mods | wc -w | tr -d ' ') modules, $(cat $out/module-*.txt | grep -oE '([0-9]+ examples|examples: [0-9]+)' | tr -dc '0-9\n' | awk '{s += $1} END {print s}') examples; $said"
[ -n "$KEEP" ] || rm -rf $out
exit 0
