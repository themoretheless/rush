#!/bin/sh
# Declarations, search of implementations and methods: programs of tests/decl/cases with the small library of tests/decl/std; damaged programs
#   tests/decl.sh          compares      tests/decl.sh write    writes the expected results anew, to be read before they are committed
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here"; mkdir -p build
C=compiler
FRONT="$C/base.r $C/ast.r $C/types.r $C/prog.r $C/tokens.r $C/decfloat.r $C/lex.r $C/words.r $C/foreign.r $C/foreign_expr.r $C/foreign_text.r $C/foreign_item.r $C/parse.r $C/parse_type.r $C/parse_expr.r
       $C/parse_stmt.r $C/parse_item.r $C/decl.r $C/decl_sig.r $C/decl_near.r $C/decl_impl.r $C/infer.r $C/decl_need.r $C/decl_item.r"
sh tools/build.sh build/decltest $FRONT $C/decltest.r || exit 1
sh tools/build.sh build/declfuzz $FRONT $C/damage.r $C/declfuzz.r || exit 1
bad=0; count=0
out=$(mktemp -d)
cd tests/decl
LIB="std/core/base.rush std/path.rush"
for t in cases/*.rush; do
  want=${t%.rush}.out
  # A first line `// with: …` names the other modules of the program
  more=$(sed -n '1s|^// with:||p' "$t")
  ../../build/decltest $LIB $more "$t" </dev/null >"$out/a" 2>&1
  ../../build/decltest.dbg $LIB $more "$t" </dev/null >"$out/b" 2>&1
  [ "$1" = write ] && cp "$out/a" "$want"
  count=$((count + 1))
  if ! cmp -s "$out/a" "$out/b"; then echo "$t: the two builds differ"; diff "$out/a" "$out/b" | head -5; bad=$((bad + 1)); fi
  if [ ! -s "$out/a" ] || ! cmp -s "$out/a" "$want"; then echo "$t: other result"; diff "$out/a" "$want" | head -10; bad=$((bad + 1)); fi
done
../../build/declfuzz ${SEED:-1} 0 12000 run $LIB cases/*.rush </dev/null >"$out/f1" 2>&1 &
one=$!
../../build/declfuzz.dbg ${SEED:-2} 0 6000 run $LIB cases/*.rush </dev/null >"$out/f2" 2>&1 &
two=$!
wait $one || bad=$((bad + 1))
wait $two || bad=$((bad + 1))
for r in f1 f2; do if ! grep -q "^cases" "$out/$r"; then tail -5 "$out/$r"; bad=$((bad + 1)); fi; done
rm -rf "$out"
if [ $bad = 0 ]; then echo "declarations: $count programs and 18000 damaged ones ok"; else echo "declarations: $bad failures"; exit 1; fi
