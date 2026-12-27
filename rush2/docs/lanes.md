# Accumulators, vector mode, tensors

Language side: spec 2.1 rule 5, 5.2, 6.1, 6.4. Files: `compiler/low_lanes.r` (accumulators, vector mode), `compiler/low_tensor.r` (index notation, kernels), `std/core/reduce.rush` (definitions in Rush), `std/tensor/*.rush`.

## 1. Accumulators of loops

Found by `accum_scan` in `compiler/accum.r` on the checked tree, which checker, prover and lowering share: a number (local variable, or a field path of one) that occurs only in `v += e`, `v -= e` (or only in one of the other operators of 6.1), whose variable is not used as a whole, in a `for`, `while` or `loop`. A clause that reads it counts as a use, and so does a closure.
`AC_ORDER` of a row says what happens to floats: 0 lanes, 1 chain, 2 = no accumulator for floats (`while`, `loop`, `strict for`, a loop that `break`, `return` or `?` leaves): every change happens where it stands. Integers are accumulators in all three cases. `ac_holds(a, r, type)` answers for a type; for a `K_PAR` type it is asked after the parameters are replaced. The function answers for the loop on its own; an inner loop with the same variable is a term of the outer one. The totals of integers run through the whole nest and are tested once, on every way out of the outermost loop that has the variable as an accumulator (`break`, and `return` and `?` too, although nobody reads the total there).
`xs.sum()`, `dot`, `mean`, `norm`, `product` are library functions whose body is such a loop, so there is one mechanism.

**Integers.** The total is exact: two registers `lo`, `hi`. `lo2 = add lo, x; c = zext(icmp.ult(lo2, x)); hi2 = hi + (x >> 63) + c` (`adds`, `adc` on ARM64). Behind the loop `chk hi == lo >> 63`, kind 2, with the site of the statement; then `v = lo`. When the prover answers `PROVED` for the statement (range of the term times rounds fits) plain `add`. When the term has
at most 32 bits: one test `n < 2^31` in front of the loop chooses between plain adds and the pair.
Vector form: 8 to 16 registers of `vsqadd`, the sticky flag is read once behind the loop (`qcget`), the lanes are joined with `lo`, `hi`; when the flag is set the scalar pair loop runs again from the start (only for bodies that store nothing). x86-64 has no such addition: there a second sum for the upper halves makes the total exact, and nothing is tested or done again (docs/x64.md, "Totals"). Terms of 8, 16, 32 bits: `vsadalp`, `vuadalp` into wider lanes. Products: factors of 32 bits tried first (`vsmull`).
When the terms multiply numbers of 64 bits (`o.many * o.cents - o.off`) there is no vector form; `compiler/vec_watch.r` does eight rounds in a turn in plain registers: no step is tested, everything that is loaded is gathered with `or`. If the gathered bits are below 2^k (k from 20 to 40, as large as the terms allow), no step and no sum of the piece can have left 64 bits; otherwise the plain loop does the piece again and finds the step that fails. Cost: 7.4 instructions a round instead of 15.

Interpreters and the constant evaluator do the same with the scalar pair.

**Floats.** With n = number of rounds, known before the loop, and one of two classes that the text of the loop decides (`AC_ORDER`; for `sum[k]` `reduce_order`):

- *chain*: anywhere in the body the counting variable k (the last one of a tuple; a variable bound by a range or by `enumerate`) stands, outside of nested brackets and calls, in an index, and behind it, in the same bracket or a later one of the same path, stands a variable from around the loop; or k is multiplied in an index and such a variable is added to it (`b[k * n + j]`). A variable from around: bound by the pattern of a `for` or of a closure (the parser marks these `P_BIND` with d = 1) or an index of a definition, and not bound inside of this loop. Function parameters, `let` variables, constants do not count.
  Or the elements come from an `Iter`. In `sum[k](e)` also when two factors of e have k in a bracket and each has a variable from around in its brackets that the other has not.
  The loop runs in order: `v` itself is the accumulator.
- *lanes*: everything else.

```
chain, or n < 16    the plain loop, v = v + value (one fma when the only term is a product)
otherwise     for each block of 16384 rounds:   lanes l[0..32] = -0.0 in a slot
                  round i:  l[i & 31] += its value         (one term that is a product: fma into the lane)
                  for w in 16 8 4 2 1: l[j] += l[j + w]    -> one number for the block
              r = the numbers of the blocks, by the same rule, beginning with -0.0 (`Blocks`, below; one block: its number)
              v = v + r
```

A round with several terms adds them up first, from left to right; an inner loop with accumulators counts as one term (its own rule, beginning with -0.0). Rounds that add nothing leave the lanes alone. n decides once for the whole loop: a short last block uses its lanes like the others. A constant number of rounds below 16 makes only the first form.
Two copies of the body are made only for innermost loops; an outer loop uses `l[i & mask]` with `mask = n < 16 ? 0 : 31` and `l[0] = v` when the mask is 0.
The last group of fewer than 32 rounds enters a copy of the unrolled body by a jump, counted from its end; adding it through a slot costs 2.5 times as much (n = 48: 45 cycles instead of 18). The rest below one register goes into its lanes with a load of a whole register that ends at the last element, the lanes before it masked, or one by one.

**The greatest** (`AC_OP` `OPA_GT OPA_GE OPA_LT OPA_LE`, the variables that go with it are rows `OPA_WITH` with the same `AC_ONE`, the `if`). The meaning is that of the loop in order. In lanes, for bodies in vector mode: blocks of 1024 rounds, `m` = greatest value of the block (`vfmaxnm`; integers `vsmax`, `vumax`); only when `m > v` the block is walked again for the first round whose value equals `m` (`>=`, `<=`: the last one), which gives `v` the bits of that element, so that `-0.0` and `0.0` come out as in order; then the other variables are computed for this round.
Pieces of `par for` begin with the `v` from before the loop and leave (changed, v, the others); they are compared in the order of the pieces with the same operator.
`Blocks<T>` (library, 3 levels of 32 lanes in the frame): `begin(count)`, `add(value)`, `end()`.

**`par for`.** Pieces are whole blocks when the body is cheap (its counted cost below about 100 operations): each block leaves its number in an array, then the rule goes on over the array. Heavy bodies: every round leaves its value (for a single product both factors) in an array of at most 16384 numbers, in pieces of any size; whoever finishes a block reduces it. Integer totals: one pair for each piece, added in 128 bits.
**`par(gpu)`** (`low_total.r`). Light rounds that store nothing: the grid is 32 lanes x blocks; thread (j, b) runs the rounds `b * 16384 + j + 32 r` in order and leaves one number (16 bytes: a float, the pair of an integer total, or what `min max & | ^` gave); more than 16384 rounds. All others: one thread for each round, which leaves its value, a single product its two factors; 16 to 2^22 rounds. The processor puts the cells together with the functions of `par for` (`par_fold`, `par_total`, `blocks_call`), so the bits are the same by construction.
When a thread of the first kind fails, the loop runs again on the processor, which tells the first failing round. Measured: 100 million `f32` in 4.5 to 14 ms, 4 to 10 ms on the threads (the memory is the limit); the loss of 8192 rows of 256 numbers with softmax in 2.5 ms, 17 ms on one thread. The greatest with its place runs on the processor.

## 2. Vector mode of the lowering

The body of such a loop, or the closure chain of a reduction, is walked in vector mode: the same functions as the scalar walk, but a value is one RIR vector (4 x 32 bits, 2 x 64 bits) instead of a scalar, and an index is *affine*: scalar base, constant step. The front end builds the loop itself: R registers of lanes (8 for `f32`, 16 for `f64`), one phi for each.

| in the body | in vector mode |
| --- | --- |
| arithmetic, comparisons, `min max abs sqrt fma`, conversions between `f32 i32 u32`, `f32 -> f64` (two registers), `u8 i8 u16 i16 f16 bf16` loads widened | the vector operation; comparisons give a mask |
| `a * b + c` with one product | `vfma`, `vfnma` |
| `if` on plain values without calls that have effects | both sides, then `select`; a division or a load that is protected by the condition gives up |
| load at an affine index with step 1; 2, 3, 4 | `load.v`; `ld2 ld3 ld4` with the lane wanted. Structures with fields of 32 bits: the step is the size of the structure |
| load with constant index or outer variable | broadcast once before the loop |
| load `table[ix[i]]` | lanes filled one by one; the largest index of 32 rounds is compared once |
| the index as a number | 32-bit lanes `base + 0..w` when one test before the loop (`first + n < 2^31`) allows it, products of two such numbers in 64-bit lanes (`vsmull`) |
| bounds of the runs | tested once: `n <= len` for each run that is indexed by the counter |
| checked integer arithmetic | lanes as wide as the widest stored operand, twice as wide for products; when ranges do not prove that this is enough: saturating forms, the sticky flag is read once for each block of at least 256 elements, a block with the flag set is computed again in wide lanes |
| functions made of all this (`exp`, `tanh`, user functions) | expanded |
| inner `while` or early `return` of an expanded function, independent rounds | eight rounds in lanes with a mask until all have left: an iteration count (Mandelbrot), a march along a ray. The mask is an ordinary value of the loop, a lane that has left keeps its values by `select` |
| everything else | give up |

Giving up: cut the block list back to the mark, take the scalar form of section 1. The result has the same bits, so tests compare both. `rush asm --why` tells which node was the reason. Register pressure: when the body needs more than about 14 registers for `f32`, the loop over the registers stays a loop (accumulators in a slot).

**Loops from numbers to numbers** (`out[i] = e`, `map`, `collect`) whose body has checked arithmetic on narrow operands (`u8 i8 u16 i16 i32 u32`) take the same way as the bodies of reductions: lanes as wide as the widest stored operand, twice as wide for products, saturating forms, one test of the flag for each block of at least 256 elements, a block with the flag set is computed again in wide lanes.
A loop that reads what it writes uses wide lanes at once. Bounds like `a * t + b * (255 - t) <= 255 * 255` come from the prover (product of two facts). All other maps, comparisons and copies stay ordinary loops: the loop optimiser vectorises them (ir.md facts `independent`, `ro`, `tag`). `filter` or `filter_map` in front of a reduction: the value is `select(keep, value, neutral)` at its position. `collect()` behind a `filter`: room for all, write always, advance by the condition, give the rest back.

Wanted saturation (`+|`, `u8.saturating`, `narrow_saturating`) sets the same sticky flag: a loop that has both kinds uses wide lanes for the checked one.

## 3. Tensors as values

`Tensor<T, [d1, d2…]>` = address and the dimensions that are not constants of the type; row by row without gaps; no strides. `t[i]`, `t[a..b]` share memory. `permute` makes a new tensor, but index notation reads any order without it.
A lower-case parameter is a constant of the instance when every use gives one, otherwise the instance is made for "unknown" and the value is read from the first tensor that has it; equal names are compared once at the entry (kind 9, both shapes in the message), nothing when the types already say so.

## 4. Index notation

`let c[i, j] = e` makes c in the region of its home (large ones in blocks of their own) and is lowered by the first of these that fits:

1. **Product of matrices**: e is `sum[k…](a[…] * b[…])`, both factors with an index variable that the other lacks, optionally times a factor or plus terms without k. Classes: batch (in a, b, c), rows (a, c), columns (b, c), summed (a, b). When each class stands together in both sources and in the result, in any of the orders `… I K`, `… K I`, `… K J`, `… J K`: a kernel of the runtime
   (`rk_gemm_f32` and its family); transposed sources are packed by the kernel. Other orders: copy into the right order when the product is large, plain loops when it is small. The same kernel serves loops whose only statement is `c[…] += a[…] * b[…]` and whose bounds are the dimensions, in any nesting, and the two outer loops with `mut s = 0.0`, the inner loop `s += a[…] * b[…]` and `c[…] = s`. Rows in a list of lists (`a[i][k]`): packed from the addresses of the rows, their lengths tested before `[2]`.
2. **Lanes**: the summed index is the last one of everything it indexes: one accumulator loop of section 1 for each element of the result; matrix with a vector: `rk_matvec_f32`.
3. **Chain** for a summed index that stands elsewhere (sum down the columns): the loops are interchanged so that the innermost loop runs over the last index of the result; the accumulators are the row of the result, starting with 0.0.
4. **Elementwise**: plain loops, innermost over the last index, vectorised by the loop optimiser; sources that do not have the innermost index are broadcast; when a source has the last two indices exchanged, tiles of 16 x 16.

Bounds are proved from the ranges of the indices; index expressions get their test before the loops. An index has the range of the dimensions where it stands alone; several must be equal; otherwise its range is written.

**A chain** starts with +0.0 and adds in rising order of the summed index, one fused multiply-add for each step. Kernels may cut the summed index into blocks for the caches, but every block goes on from the values of the one before (the accumulators are loaded from the result, not cleared). So NEON, SME, Metal and CUDA give the same bits for every size.

**Definitions that are not stored.** The definitions of a function form a graph. One that is used by exactly one other definition is joined with it: the loops over the first indices that both have in common run together, the definition is computed for the rest of its indices into a small buffer of 32 rows (4 where only NEON computes) that the next tile overwrites: with one row a product would become 32 products of a vector with a matrix, 4 times slower; when it is used at its own indices only, it is computed where it is read. The others are stored;
`rush check` lists them with their bytes and the reason. Elementwise work behind a product runs on each finished tile. A definition may take over the memory of a source that dies only when every element depends on the element at the same place alone.

`softmax[j](e)`: `m = max[j](e)`, `w = exp(e - m)`, `s = sum[j](w)`, result `w * (1 / s)`. `logsumexp[j](e) = m + ln(s)`. `argmax`: the first position of the greatest value.

**Parallel**: `par let`: rows of the result in tiles of 16 rows, handed out by the pool; matrix units are used by at most two threads at a time (`rk_sme_enter`, the runtime counts), all others run the NEON form on the same packed data. `par(gpu) let`: section 5 of spec 06.

## 5. Elementwise operators

`a * 0.5 + b` on tensors is index notation without names: one loop over all elements, the rule about one product and fusing included. Shapes must be equal, numbers go with everything; there is no other broadcasting, the message has the definition in index notation as its repair. A chain of operators is one loop, no temporary tensor.

## 6. Explicit vectors, `@simd` structures

`simd<T, N>` values are one or more RIR vectors; operations by register; `N` that is not a multiple of the register: the last one is partly used and masked where it matters (division, comparisons, loads at the end of a run).
A structure marked `@simd` (2 to 16 equal numbers, 16 bytes) is one RIR vector: reading a field takes a lane, writing one puts a lane in; memory format as without the attribute, alignment that of one number. Operators written field by field over the whole structure become one vector operation (the lowering sees equal operations on lanes 0 to N-1 of the same sources).

## 7. Tests

Every reduction and every elementwise function: vector form = scalar form of section 1 = `reduced` written in Rush, bit by bit, for lengths 0 to 100, 16383 to 16420, 2^20 to 2^20 + 70, with NaN, infinities, -0.0, denormals; index notation = nested loops written by hand; the kernels against the definition in Rush; totals of integers against Python with terms near the limits of the type and partial sums that do not fit.
Counters (`tools/insns`): `dot` f32 at most 0.45 instructions per element, `sum(x*x)` the same, `softmax` within 10 percent of the hand-written kernel, sum of `[int]` at most 0.2 cycles.

## 8. What a loop says about its speed

The promise of the project is "faster than the same program in Rust, otherwise the reason". So the compiler knows for every innermost loop what limits it. The optimiser keeps one number and one place for each loop, the driver has the texts. They are printed by `rush asm --why`, `dev.why(f)` and the comparison of `rush bench`: form of the loop (lanes, registers, unrolled how often), instructions for one element, the limit, and the edit that lifts it when there is one.

| number | text | edit that is offered |
| --- | --- | --- |
| 1 `LIM_PORTS` | at the limit of the machine: 3 loads, 2 stores or 4 vector operations a cycle | none |
| 2 `LIM_CHAIN` | each round needs the result of the one before: `v` | for `strict for`: the plain loop, whose sum is defined in lanes; for a total that is read inside of the loop: the place of the read |
| 3 `LIM_POINTER` | every address comes out of the load before | none; for a search in a sorted run: `lower_bound` for many keys at once |
| 4 `LIM_BRANCH` | a jump that cannot be predicted: `if` | both sides computed when they have no effect and cost less than 10 operations: done by itself, so the note names what prevents it |
| 5 `LIM_OPERATION` | no vector instruction for this operation: `u64 * u64` | a narrower type, when the range is known |
| 6 `LIM_MEMORY` | the memory: N bytes for one element | narrower elements, `Soa<T>` when less than half of the bytes of a record are read |
| 7 `LIM_CHECK` | a kept check: `xs[k]`, nothing says that `k < xs.len()` | the clause that would prove it (`requires`, `invariant`), as the prover proposes it |
| 8 `LIM_CALL` | a call that is not put in place: `f` | none, or `@inline` when it is small and used here only |
| 9 `LIM_ALLOC` | takes memory in each round | the variable outside of the loop with `clear()`, or `with_capacity` |
| 10 `LIM_EXACT` | an exact total of 64-bit factors | fields of `i32`, or an invariant about their range |
| 11 `LIM_DEVICE` | the work is smaller than the start of the device: 50 us for the GPU, 5 us for the pool | none |

Several limits: the one with the greatest cost in cycles. The figures come from a table of the machine (loads, stores, vector operations a cycle, latencies), not from a measurement, so the text is the same in every run.
