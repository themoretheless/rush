#!/bin/sh
# Lexer on cases with known results, and tables of types and names under attack
set -e
here=$(cd "$(dirname "$0")/../.." && pwd); cd "$here"; mkdir -p build
F="compiler/base.r compiler/tokens.r compiler/types.r compiler/ast.r compiler/prog.r compiler/decfloat.r compiler/lex.r"
sh tools/build.sh build/lextest $F compiler/lextest.r
sh tools/build.sh build/typetest compiler/base.r compiler/tokens.r compiler/types.r tests/lex/typetest.r
for t in limits ops; do for b in lextest lextest.dbg; do ./build/$b tests/lex/$t.rush </dev/null | cmp - tests/lex/$t.out; done; done
for b in typetest typetest.dbg; do ./build/$b </dev/null | cmp - tests/lex/typetest.out; done
echo "lexer and types: ok"
