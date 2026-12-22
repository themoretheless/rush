// Rush Pure ARM64 Assembly Direct JIT Compiler
// Zero C dependencies. Recursive-descent parser + direct ARM64 emitter:
// - Int64 & IEEE-754 Float64 with mixed-type promotion
// - Hardware FMA fusion (fmadd d0, d1, d0, d2 / fmsub d0, d1, d0, d2)
// - Call-site specialization for untyped fn / async fn (int & float)
// - Multi-core spawn, await, task_all, task_race, chan, send, recv, close
// - Multi-core pipeline kernels: range_iter(a, b) | map(...) | filter(...) | par_sum() / par_count() / sum() / count()
// - Multi-core par_for(a, b, i => { ... })
// - MAP_JIT + W^X toggle + I-cache invalidation + built-in ARM64 disassembler

#include "defs.inc"

// One translation unit keeps private labels local and preserves the public ABI.
#include "jit/data.inc"
#include "jit/guards.inc"
#include "jit/tokens.inc"
#include "jit/emitter.inc"
#include "jit/symbols.inc"
#include "generics.inc"
#include "enum.inc"
#include "tuple.inc"
#include "record.inc"

#include "jit/declarations.inc"
#include "jit/specialization.inc"
#include "jit/conversions.inc"
#include "jit/primary.inc"
#include "jit/builtins.inc"
#include "jit/calls.inc"
#include "jit/assertions.inc"
#include "jit/returns.inc"
#include "jit/tasks.inc"
#include "jit/pipelines.inc"
#include "jit/parallel_loops.inc"
#include "jit/postfix.inc"
#include "jit/unary.inc"
#include "jit/arithmetic.inc"
#include "jit/ranges.inc"
#include "jit/shifts.inc"
#include "jit/comparisons.inc"
#include "jit/logic.inc"
#include "jit/expression.inc"
#include "jit/assignment.inc"
#include "jit/compound.inc"
#include "jit/conditional.inc"
#include "recurrence.inc"
#include "induction.inc"
#include "ir/data.inc"
#include "ir/graph.inc"
#include "ir/blocks.inc"
#include "ir/expr.inc"
#include "ir/leaf.inc"
#include "ir/stmt.inc"
#include "ir/optimize.inc"
#include "ir/regalloc.inc"
#include "ir/spill.inc"
#include "ir/arm64.inc"
#include "ir/versions.inc"
#include "ir/driver.inc"
#include "jit/loops.inc"
#include "jit/statement_parser.inc"
#include "jit/blocks.inc"
#include "jit/regions.inc"
#include "jit/scopes.inc"
#include "diagnostics.inc"

#include "jit/disassembler.inc"
#include "jit/compile.inc"
#include "jit/typecheck.inc"
#include "jit/program_symbols.inc"
#include "jit/reflection.inc"
#include "aot.inc"
#include "arrays.inc"
#include "constants.inc"
#include "session.inc"

#ifndef RUSH_AOT_ONLY
#include "jit/execution.inc"
#endif
#include "jit/cache.inc"
#include "jit/debug.inc"
#include "jit/inline_asm.inc"
