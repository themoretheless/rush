#!/bin/sh
# window.sh   the module window: runtime/arm64/window.S with a hidden window and events made by the test, pictures painted into a texture, and
#             std/window.rush in memory and as an executable. Nothing appears on the screen.
#   tests/window.sh show    a small window for half a second, behind the others, that takes nothing from the person at the machine
# RUSH = the compiler, otherwise build/rush
cd "$(dirname "$0")/.." || exit 1
O=build/window; RUSH=${RUSH:-build/rush}; export RUSH_MEMORY_MB=${RUSH_MEMORY_MB:-1024}
mkdir -p $O
tests/gpu/build.sh $O window >$O/build.log 2>&1 || { echo "window: does not build"; head -5 $O/build.log; exit 1; }
[ "$1" = show ] && exec $O/window show </dev/null
bad=0
wrong() { bad=$((bad + 1)); echo "FAILED $1"; head -5 $O/$1.txt; }
perl -e 'alarm 60; exec @ARGV' $O/window </dev/null >$O/runtime.txt 2>&1 || wrong runtime
if [ -x "$RUSH" ]; then
  export RUSH_WINDOW=hidden
  (. tools/parts.sh; library_folder $O/lib)
  { perl -e 'alarm 60; exec @ARGV' "$RUSH" --std $O/lib tests/window_hidden.rush && "$RUSH" build --std $O/lib tests/window_hidden.rush -o $O/hidden && perl -e 'alarm 60; exec @ARGV' $O/hidden; } </dev/null >$O/module.txt 2>&1
  [ "$(grep -c '^window$' $O/module.txt)" = 2 ] || wrong module
else echo "window: no compiler at $RUSH, the module is not tested"; fi
echo "window: $((2 - bad)) passed, $bad failed"
[ $bad = 0 ]
