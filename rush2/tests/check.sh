#!/bin/sh
# Types of bodies: programs of tests/check/cases with the small library of tests/check/lib. The first line of a program says what is
# compared: `//! -t` the annotated tree, `//! -f` the text after the safe repairs, `//!` the messages
#   tests/check.sh         compares      tests/check.sh write   writes the expected results anew, to be read before they are committed
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here"; mkdir -p build
C=compiler
FRONT="$C/base.r $C/ast.r $C/types.r $C/prog.r $C/tokens.r $C/decfloat.r $C/lex.r $C/words.r $C/foreign.r $C/foreign_expr.r $C/foreign_text.r $C/foreign_item.r $C/parse.r $C/parse_type.r $C/parse_expr.r
       $C/parse_stmt.r $C/parse_item.r $C/decl.r $C/decl_sig.r $C/decl_near.r $C/decl_impl.r $C/infer.r $C/decl_need.r $C/decl_item.r
       $C/scan.r $C/format.r $C/format_expr.r $C/format_type.r $C/format_item.r $C/json.r $C/diag.r"
CHECK=$(ls $C/check*.r | grep -v checktest.r | tr '\n' ' ')
sh tools/build.sh build/checktest $FRONT $CHECK $C/checktest.r || exit 1
bad=0; count=0
out=$(mktemp -d)
cd tests/check/lib
LIB=$(find std -name '*.rush' | sort | tr '\n' ' ')
# The library itself is read without a message
../../../build/checktest -l $LIB </dev/null >"$out/a" 2>&1
if [ -s "$out/a" ]; then head -5 "$out/a"; bad=$((bad + 1)); fi
for t in ../cases/*.rush; do
  want=${t%.rush}.out
  how=$(sed -n '1s|^//! *||p' "$t")
  ../../../build/checktest $how $LIB "$t" </dev/null >"$out/a" 2>&1
  ../../../build/checktest.dbg $how $LIB "$t" </dev/null >"$out/b" 2>&1
  [ "$1" = write ] && cp "$out/a" "$want"
  count=$((count + 1))
  if ! cmp -s "$out/a" "$out/b"; then echo "$t: the two builds differ"; diff "$out/a" "$out/b" | head -5; bad=$((bad + 1)); fi
  if [ ! -s "$out/a" ] || ! cmp -s "$out/a" "$want"; then echo "$t: other result"; diff "$out/a" "$want" | head -10; bad=$((bad + 1)); fi
done
# Every repair of every message is applied: the text can be read, the message is gone, nothing new stands there, and no edit begins or ends
# inside of a word. tests/repairs.sh does the same with tests/lang and the real library
cd "$here"
NODBG=1 sh tools/build.sh build/bodyfuzz $FRONT $CHECK $C/damage.r $C/bodyfuzz.r || exit 1
cd tests/check/lib
for t in ../cases/*.rush; do ../../../build/bodyfuzz repairs $LIB "$t" </dev/null; done | sed 's|^[^ ]*cases/||' | grep -v 'repairs tried' >"$out/r"
if ! cmp -s "$out/r" ../repairs.txt; then echo "repairs: other result"; diff "$out/r" ../repairs.txt | head -10; [ "$1" = write ] && cp "$out/r" ../repairs.txt; bad=$((bad + 1)); fi
rm -rf "$out"
if [ $bad = 0 ]; then echo "check: $count programs ok"; else echo "check: $bad failures"; exit 1; fi
