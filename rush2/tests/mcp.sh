#!/bin/sh
# The server with its processes: parts against references, conversations, attacks, ended workers, times.
#   tests/mcp.sh             everything
#   tests/mcp.sh NAME...     only these: parts talk cells work pages rights attack net forged limits memory places kill outer imports fuzz speed
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2; mkdir -p build
C=compiler; T=tests/mcp
. tools/parts.sh
WHOLE="$BASE $FRONT $IR $MEMORY $PROVE $LOWER $BACK $SNAP $C/job.r"
snap_source
SERVER="$C/proc.r $C/store.r $C/schema.r $C/rights.r $C/toml.r $C/gen.r $C/rpc.r $C/pool.r $C/files.r $C/runs.r $C/answer.r $C/door.r $C/help.r $C/import.r
       $C/edit.r $C/dev.r $C/config.r $C/home.r $C/mcp.r $C/serve.r $C/known.r $C/service.r $C/whole.r $C/vars.r build/front_copy.r $C/warm.r $C/proofs.r $C/measure.r $C/change.r $C/play.r $C/playrun.r $C/worker.r $C/mcpmain.r"
all="parts talk cells work pages rights attack net forged limits memory places kill outer imports fuzz speed"; want=${*:-$all}
bad=0
make() { sh tools/build.sh "$@" || { echo "mcp: $1 does not build"; bad=$((bad + 1)); }; }
say() { "$@" </dev/null || { echo "mcp: failed: $*"; bad=$((bad + 1)); }; }
case " $want " in *" parts "*)
  make build/jsontest $C/base.r $C/ast.r $C/json.r $T/jsontest.r
  make build/schematest $C/base.r $C/ast.r $C/json.r $C/schema.r $T/schematest.r
  make build/rightstest $C/base.r $C/ast.r $C/json.r $C/schema.r $C/rights.r $T/rightstest.r
  make build/storetest $C/base.r $C/ast.r $C/store.r $T/storetest.r
  make build/proctest $C/base.r $C/ast.r $C/host1.r $C/proc.r $T/proctest.r
  say python3 $T/json_check.py build
  say python3 $T/schema_check.py build agent/tools.json
  for b in build/rightstest build/rightstest.dbg; do say python3 $T/rights_check.py $b; done
  for b in build/storetest build/storetest.dbg build/proctest build/proctest.dbg; do
    $b </dev/null >build/part.txt 2>&1; s=$?
    if [ $s != 0 ] || grep -qv '^ok ' build/part.txt || [ ! -s build/part.txt ]; then echo "$b: status $s"; grep -v '^ok ' build/part.txt | head -5; bad=$((bad + 1)); fi
  done;;
esac
# The server for the tests knows cells that try what a program may not do (tests/mcp/probe.r)
made=$bad
runtime_objects; library_object; python3 tools/front_copy.py build/front_copy.r
clang -arch arm64 -c tools/cell_arm64.S -o build/cell.o
EXTRA="$(ls build/runtime/*.o) build/inside.o build/library.o build/cell.o"; export EXTRA
make build/mcptest $WHOLE $SERVER $T/probe.r $C/mcpalone.r
# An old program would only show that the old one was good
if [ $made != $bad ]; then echo "mcp: $bad failures"; exit 1; fi
for p in $all; do
  [ $p = parts ] && continue
  case " $want " in *" $p "*) [ -f $T/$p.py ] && say python3 $T/$p.py build/mcptest;; esac
done
if [ $bad = 0 ]; then echo "mcp: ok ($want)"; else echo "mcp: $bad failures"; exit 1; fi
