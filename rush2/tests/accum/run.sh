#!/bin/sh
# What loops add up: the answers of accum.r for tests/accum/cases.rush, one line for each loop and each sum[k]
set -e
here=$(cd "$(dirname "$0")/../.." && pwd); cd "$here"; mkdir -p build; C=compiler
sh tools/build.sh build/accumtest $C/base.r $C/ast.r $C/types.r $C/prog.r $C/tokens.r $C/decfloat.r $C/lex.r $C/words.r $C/foreign.r $C/foreign_expr.r $C/foreign_text.r $C/foreign_item.r $C/parse.r $C/parse_item.r \
  $C/parse_stmt.r $C/parse_expr.r $C/parse_type.r $C/json.r $C/diag.r $C/format.r $C/format_expr.r $C/format_type.r $C/format_item.r $C/treetext.r $C/scan.r $C/accum.r tests/accum/accumtest.r
for b in accumtest accumtest.dbg; do ./build/$b tests/accum/cases.rush </dev/null | cmp - tests/accum/cases.out; done
echo "accumulators: ok"
