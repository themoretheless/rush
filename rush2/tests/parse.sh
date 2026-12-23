#!/bin/sh
# Parser, messages, types as text: files of tests/parse/cases with the expected trees, messages and repairs; damaged programs
#   tests/parse.sh         compares      tests/parse.sh write   writes the expected results anew, to be read before they are committed
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here"; mkdir -p build
C=compiler
FRONT="$C/base.r $C/ast.r $C/types.r $C/prog.r $C/tokens.r $C/decfloat.r $C/lex.r $C/words.r $C/foreign.r $C/foreign_expr.r $C/foreign_text.r $C/foreign_item.r $C/parse.r $C/parse_item.r $C/parse_stmt.r
       $C/parse_expr.r $C/parse_type.r $C/json.r $C/diag.r $C/format.r $C/format_expr.r $C/format_type.r $C/format_item.r $C/treetext.r"
sh tools/build.sh build/asttest $FRONT $C/asttest.r || exit 1
sh tools/build.sh build/parsefuzz $FRONT $C/damage.r $C/parsefuzz.r || exit 1
sh tools/build.sh build/typetext $FRONT tests/parse/typetext.r || exit 1
sh tools/build.sh build/edits $FRONT tests/parse/edits.r || exit 1
bad=0; count=0
out=$(mktemp -d)
for u in typetext edits; do
  for b in $u $u.dbg; do
    ./build/$b </dev/null >"$out/t" 2>&1
    [ "$1" = write ] && cp "$out/t" tests/parse/$u.out
    cmp "$out/t" tests/parse/$u.out || bad=$((bad + 1))
  done
done
for t in tests/parse/cases/*.rush; do
  want=${t%.rush}.out
  mode=all
  case $t in */open_*) mode=open ;; */cell_*) mode=cell ;; esac
  ./build/asttest "$t" $mode </dev/null >"$out/a" 2>&1
  ./build/asttest.dbg "$t" $mode </dev/null >"$out/b" 2>&1
  [ "$1" = write ] && cp "$out/a" "$want"
  count=$((count + 1))
  if ! cmp -s "$out/a" "$out/b"; then echo "$t: the two builds differ"; bad=$((bad + 1)); fi
  if [ ! -s "$out/a" ] || ! cmp -s "$out/a" "$want"; then echo "$t: other result"; diff "$out/a" "$want" | head -10; bad=$((bad + 1)); fi
done
cases="tests/parse/cases/*.rush"
./build/parsefuzz ${SEED:-1} 0 20000 run $cases </dev/null >"$out/f1" 2>&1 &
one=$!
./build/parsefuzz.dbg ${SEED:-2} 0 6000 run $cases </dev/null >"$out/f2" 2>&1 &
two=$!
wait $one || bad=$((bad + 1))
wait $two || bad=$((bad + 1))
./build/parsefuzz ${SEED:-1} 0 20000 cut tests/programs/*.rush </dev/null >"$out/f3" 2>&1 || bad=$((bad + 1))      # any beginning of a correct program is accepted
for r in f1 f2 f3; do if grep -q WRONG "$out/$r" || ! grep -q "^cases" "$out/$r"; then tail -5 "$out/$r"; bad=$((bad + 1)); fi; done
python3 -I tools/specblocks.py build/asttest >"$out/s" </dev/null || { cat "$out/s"; bad=$((bad + 1)); }      # the examples of the specification
python3 -I tests/parse/grammar/compare.py build/asttest ${GRAMMAR:-150} ${SEED:-1} >"$out/g" </dev/null || { cat "$out/g"; bad=$((bad + 1)); }      # the grammar of 1.2 and random programs of it
rm -rf "$out"
if [ $bad = 0 ]; then echo "parser and messages: $count files and 26000 damaged programs ok"; else echo "parser and messages: $bad failures"; exit 1; fi
