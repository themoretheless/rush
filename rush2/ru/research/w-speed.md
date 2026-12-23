# How a young compiler and a fresh standard library can beat Rust

Research report, 2026-12-22. Target machine: Apple M4 Max (12 P + 4 E cores), macOS 27.3. Rust used for comparison: stable 1.98.1 installed here (2026-09-01); the current stable per the online documentation is 1.100.1.

How to read the evidence marks:

- **[M]** measured here today with my own small C and Rust programs. Unit is P-core cycles, read per thread with `thread_selfcounts()`; best of 15 to 40 runs, runs that touched an E-core dropped. The machine was heavily loaded (load average 19 to 335), so cycles are trustworthy and wall-clock times are not. "ns" next to a cycle count is cycles divided by a nominal 4.5 GHz. Sources of the programs: `<work>/lab/speed-ubench/`.
- **[S n]** published source, numbered in section 10 with address and date.
- **[own]** my inference or proposal, not a published fact.

---

## 1. The answer in one page

LLVM is very hard to beat on plain scalar code, and a young back-end should aim for parity there (0.9 to 1.0 of `-O3`). The wins of 2x to 20x come from three other places:

1. **Semantics that Rust cannot change**: strict order of float sums, a trap at the exact failing element, panics with a source location per check, array-of-structs layout, unwinding, per-object malloc.
2. **Library defaults that Rust will not change**: SipHash, comparison sort for integers, the `fmt` machinery, Grisu for floats, scalar UTF-8 validation, Rayon-style fork cost.
3. **The closed world**: whole-program specialisation, real clobber sets, layouts chosen per use.

### 1.1 Where Rust loses today, on this machine [M]

| Operation (data in L1 unless a size is given) | Rust std or idiomatic Rust, cycles per item | Prototype, cycles per item | Gain | Why Rust is slower |
|---|---|---|---|---|
| `f32` sum | 2.05 | 0.089 (32 lanes) | 23x | addition order is part of the contract |
| `f32` dot product, fused | 3.34 (strict chain, C) | 0.171 | 19.6x | same |
| `u32` checked sum | 1.016 | 0.099 (`i32`, `sqadd` lanes) | 10x | a panic must name the exact step |
| `i32` map `a+b`, overflow checked | 1.022 | 0.212 (`sqadd` + one flag test) | 4.8x | same; wrapping costs 0.193 |
| `i32` map `a*k`, overflow checked | 1.129 | 0.266 | 4.2x | same |
| gather `a[ix[i]]`, bounds checked | 1.050 | 0.705 (32 indices checked at once) | 1.5x | one branch per element; unchecked is 0.515 |
| matrix product 48x48, indexed `c[i*n+j]` | 0.604 | 0.334 (row check hoisted) | 1.8x | checks stay in the inner loop |
| `x,y,z += v*dt` over 32-byte particles, per particle | 2.11 (array of structs, C) | 0.575 (structure of arrays) | 3.7x | layout |
| map lookup, `u64` key, hit, 1 Ki / 64 Ki / 1 Mi entries | 16.1 / 19.2 / 59.5 | 4.4 / 6.3 / 18.7 (best of two tables, see 6.2) | 3.0 to 3.7x | SipHash by default |
| map lookup, miss, 1 Ki / 64 Ki / 1 Mi | 18.6 / 20.9 / 28.3 | 5.0 / 5.7 / 7.0 | 3.7 to 4.1x | SipHash and 8-byte groups |
| `sort_unstable`, `u32`, 1 Mi | 38.2 | 7.7 (LSD radix) | 4.9x | comparison sort |
| `sort_unstable`, `u64`, 1 Mi | 39.1 | 17.0 (LSD radix) | 2.3x | comparison sort |
| `u64` to text, `write!` | 49.4 (324 instructions) | 4.5 (40 instructions) | 10.9x | scalar digits plus `fmt` |
| `u64` to text, new `NumBuffer::format_into` | 18.9 | 4.5 | 4.2x | scalar digits |
| `f64` to text, `write!` | 158 (35 ns) | about 18 to 21, published for Zmij [S 30] | 7 to 9x | Grisu3 with Dragon4 fallback, `fmt` |
| UTF-8 validation, Cyrillic and CJK, per byte | 1.45 | 0.309 | 4.7x | scalar state machine |
| UTF-8 validation, ASCII, per byte | 0.074 | 0.039 | 1.9x | 16 bytes per step |
| allocate and free 48 bytes | 57 | 6.9 (region bump, store included) | 8x | general malloc |

### 1.2 Where being faster is not realistic, with the reason

| Operation | Expected result | Reason |
|---|---|---|
| Straight scalar code already optimised by LLVM | 0.9 to 1.0 of Rust | same instructions, same core; small optimising compilers reach 0.91 of `gcc -O2` [S 8] |
| `sum += a[i]` over `0..n` with unknown `n` | equal (0.120 both) [M] | LLVM of 2026 already hoists this check |
| memcpy | equal: 22.6 B/cycle in L1, 21.2 in L2, 17.7 from DRAM [M] | both call the system routine, bounded by load and store ports |
| Float parsing | equal or slightly better; Rust needs 36.7 cycles for 17 digits [M] | Rust already uses Eisel-Lemire |
| SHA-256 of one stream | equal: 100 cycles per block [M] | limited by the latency of the `sha256h` chain; two interleaved streams give 1.55x |
| Sorting fewer than about 700 `u32` or 1100 `u64` | equal | same small-sort networks are the best known; radix loses at 1 Ki `u64` (26.3 against 17.3 cycles) [M] |

---

## 2. The M4 performance core, as a code generator sees it

### 2.1 Measured today, compared with the published tables

| Item | Measured here | Published | Rule for the compiler |
|---|---|---|---|
| width | 10 instructions per cycle (`nop` 0.102) | 10 [S 1] | count instructions; a loop body of 12 costs 2 cycles, not 1.2 |
| `add` | 1 cycle, 7.1 per cycle | 8 ALU [S 1] | |
| `add x,x,x,lsl #3` | **2 cycles**, 4.3 per cycle | | put the scale into the load, not into an `add` |
| `mul`, `umulh` | 3 cycles | 3, 3 per cycle | |
| `madd` through the addend | 1 cycle | 1 | accumulate through the addend |
| `udiv` | 7 cycles | 7, one per 2 cycles | divide by constants with `umulh` + shift |
| `csel` | 1 cycle | 4 per cycle | `cmp`+`csel` in a chain is 2 cycles |
| `bfi` | 1 cycle | one per cycle only | avoid in throughput code |
| `mov x,x` | eliminated | one per chain per group [S 2] | |
| `mov w,w` | **not eliminated**, 1 cycle | same on M1 [S 3] | copy with the 64-bit form |
| `movz`+`movk` | 0.21 per pair | | rematerialise constants up to two instructions |
| `fadd` | 2 cycles (scalar and vector) | 2 scalar, 3 vector [S 1] | |
| `fmul`, `fmadd`, `fmla` | 3 cycles, 4 per cycle | 3 to 4 | |
| `fdiv f64`, `fsqrt f64` | 10 and 13 cycles | 10 and 13 | |
| integer `add.4s`, `mul.4s`, `tbl`, `udot`, `addv` | 2, 3, 2, 3, 3 cycles | | |
| GPR to vector and back | **10 cycles** round trip | 10 on M5 [S 2] | never bounce a value inside a loop |
| `ucvtf`+`fcvtzu` | 16 cycles round trip | | keep one induction variable per register class |
| `ldr x`, `ldr q` | 3 per cycle | 3 loads or 2+2 [S 1] | |
| `ldp x` / `ldp q` | 3 / 1.5 per cycle | | `ldp x` fills 6 registers per cycle; `ldp q` only saves instructions |
| `str x`, `stp x` / `stp q` | 2 per cycle / 1 per cycle | | pair spills |
| load latency | 3 cycles through the base, 4 through the index | 3 and 4 [S 1] | pointer chains through the base register |
| chained post-index loads | **1.0 cycle per load** against 0.33 | | no post-index in unrolled loops: one `add` per iteration and constant offsets |
| store then load then add | 1.63 cycles | 1.66 on M5 [S 2] | a spill in a loop is cheaper than its reputation |
| `cmp`+`b.cond` not taken | 0.40 per pair | fused when adjacent [S 2][S 3] | keep the pair adjacent |
| taken branch | 0.53 inside one 64-byte block, 1.12 otherwise | [S 1] | at least one cycle per loop iteration: unroll small bodies |
| mispredicted branch | about 18 cycles | 16.7 on M5 [S 2] | see if-conversion, 3.8 |
| `bl`+`ret` / with a frame / with six more callee-saved registers | 2.1 / 5.0 / 5.9 cycles | | price of a call that was not inlined |
| `ldr q` unaligned | free inside a page, also across 64 and 128 byte lines | | do not spend instructions on alignment |
| `ldr q` / `str q` across a 16 KiB page | **29 / 33 cycles** | | keep the base of big arrays 16-byte aligned, then it never happens |
| loop head at offsets 0 to 60 in a 64-byte block | no difference | | do not pad loop heads with `nop` |
| `swpal`, `casal`, `ldaddal`, `ldapr`, `stlr`, `dmb ish` (own line in L1) | 2.5, 3.2, 7, 1.1, 1, 1.6 cycles | | prefer `cas`/`swp` and acquire-release to barriers |
| `aese`+`aesmc` | 2.1 cycles per fused pair | 2.2 [S 2] | |
| `crc32cx` | 3 cycles | 3, one per cycle | |
| random load latency by footprint | 3.0 up to 96 KiB, 27 at 256 KiB to 1 MiB, 33 at 4 MiB, 137 at 12 MiB, 388 at 32 MiB | | |
| first touch of fresh memory | about 700 ns per 16 KiB page, 44 ns per KiB (wall clock, loaded machine) | | recycle region chunks, never `munmap` on a hot path |

From the literature, not re-measured: L1I 192 KB, L1D 128 KB 8-way, L2 16 MB per P cluster, system cache 48 MB on M4 Max, L1 DTLB 160 entries (2.5 MB), L2 TLB 3072 entries (48 MB), DTLB miss about 9 cycles, reorder window of about 313 groups of 10, store-to-load forwarding for any overlap, load address predictor (since M2) and load value predictor (since M3) [S 1]. Page size is 16384 bytes and `hw.cachelinesize` reports 128 (sysctl here). Memory bandwidth is 546 GB/s for the whole M4 Max [S 4].

Features present here (sysctl): LSE and LSE2, LRCPC2, DotProd, I8MM, BF16, FP16, FHM, FCMA, AES, PMULL, SHA1/256/512/3, CRC32, WFxT, SME and SME2 with F64 and I16 to I64. Absent: CSSC (no scalar `smin`, `umax`, `cnt`, `ctz`), MTE, HBC, non-streaming SVE. So scalar minimum is `cmp`+`csel`, count trailing zeros is `rbit`+`clz` (2 cycles), population count goes through NEON.

### 2.2 Throughput arithmetic that decides unrolling

`accumulators = latency x units`, unless loads run out first. Measured cycles per `f32` [M]:

| vectors of 4 lanes | 1 | 2 | 4 | 6 | 8 |
|---|---|---|---|---|---|
| sum (`fadd`, one load) | 0.554 | 0.272 | 0.155 | 0.111 | **0.089** |
| dot (`fmla`, two loads) | 0.779 | 0.420 | 0.213 | 0.175 | **0.171** |

The sum needs 8 accumulators; the dot product is load-bound from 6. An independent test on an M4 Pro shows the same shape: 1536-element `f32` dot in Go 1.27.1 takes 1303 ns scalar, 302 ns with one vector accumulator and 127 ns with four [S 5].

### 2.3 Matrix unit

NEON `fmla` on one P-core reaches 107 GFLOPS in `f32`, streaming SVE `fmla` only 31, SME2 multi-vector `fmla` 502, and the SME outer product `fmopa` 2008; `smopa` i8 to i32 gives 4020 GOPS (Uni Jena, 2024) [S 6]. There is one unit per cluster and its data path goes through L2. Conclusion for the back-end: NEON for everything except dense matrix products (and `i8` ones), where SME is worth a hand-written kernel; do not vectorise ordinary loops for streaming mode.

---

## 3. Compiler: what a small optimising back-end needs, in order of payoff

### 3.1 The order

| # | Work | Evidence of the payoff |
|---|---|---|
| 1 | SSA built while parsing, aggregates split at birth (SROA), values never in memory | whole benchmark set of MIR: `gcc -O0` 0.57, MIR 0.91 of `gcc -O2` [S 8]; SROA and early CSE are in the seven passes that carry LLVM `-O3` [S 11] |
| 2 | Inlining, bottom-up over the closed program | first in a single-pass ablation (22% there) [S 13]; QBE goes from 63% to 70% of gcc on CoreMark when one helper is inlined and one CRC made branch-free, and its author names missing inlining as the limit [S 7]; one missed inline costs a hash map 14 to 20% [S 28]; a call costs 5 to 6 cycles here [M] and blocks 3, 5, 6 |
| 3 | Register allocation with live-range splitting | same compiler, two allocators: TPDE code is 1.31x faster than Cranelift with its fast allocator and 1.64x slower than Cranelift with the backtracking one, so about **2.1x** between them [S 9]; adding splitting gave Cranelift 10 to 20% on register-hungry code [S 17] |
| 4 | Loop rotation, invariant motion, induction variables | rotate and LICM are in the core seven; `indvars` was never harmful [S 11] |
| 5 | Vectorised maps and reductions, unrolled | 5.2x for `y+=a*x`, 20x for reductions [M]; `gemm` 3.86x and `jacobi-2d` 3.72x over `-O0` need the whole loop group [S 11] |
| 6 | Checks: hoisted, batched, or turned into a sticky flag | 1.8x, 1.5x, 4 to 10x [M]; hoisting turned selection sort from 2.95x to 1.00x of C and merge sort from 1.43x to 0.91x [S 18] |
| 7 | Value numbering with redundant load elimination, one framework with rewrites and LICM | QBE 1.3: 40% to 63% of `gcc -O2` on CoreMark from GVN/GCM, loop work, if-elimination and CFG clean-up together [S 7]; GVN alone matters in 7 of 30 kernels [S 11]; merging the passes gives Cranelift 2% [S 12] |
| 8 | `csel` instead of unpredictable branches | 10.6 against 2.1 cycles per iteration on random data [M] |
| 9 | Instruction selection: address modes, fusion, pairs, `madd`, compare-and-branch | instruction count falls directly; a chained post-index form is 3x slower than offsets [M] |
| 10 | Strength reduction: division by constants, `x % 2^k`, multiply by small constants | `udiv` 7 cycles, `umulh`+shift 3 to 4 |
| 11 | Profile use | 2 to 14% on representative Go programs, by Go's own documentation [S 47] |
| 12 | Scheduling | skip in version 1: the core reorders thousands of instructions, and LLVM still ships a 2013 model for the newest Apple cores [S 2] |
| 13 | Per-program pass tuning | 8.5% over `-O3` on ARM64 is all that is left [S 14] |

Negative results worth copying: 58 of 112 LLVM pass positions never changed anything, 14 of 113 give 80% of the effect, and 36% of the significant steps are regressions, mostly from `instcombine`, `simplifycfg` and LICM, that later passes repair [S 11]. Hence: few passes, run once, with a cost check on each rewrite. A language model evolved LLVM's inlining rule and got 5.2% smaller code but only 0.61% more speed [S 15], so the exact inline formula is not where speed is.

### 3.2 Intermediate form

SSA over a control-flow graph with block parameters. Pure operations are hash-consed and have no position ("sea of nodes, but only for pure nodes"); effects, calls and traps stay in blocks. Adopt this middle design:

- Cranelift measured it in 2026: about 2% faster code than the classical pass order for 7 to 8% more compile time, and repeating the classical passes does not reach the same result. The multi-value e-graph on top added only 0.1%; the average class held 1.13 nodes [S 12]. So take the scheme, **reject the e-graph**.
- V8 left the full sea of nodes: about 3x more L1D misses in the compiler and harder effect handling [S 24].

Construction (Braun et al., 2013), during the walk of the syntax tree:

```
write(v, b, x):  def[b][v] = x
read(v, b):      if v in def[b]            -> def[b][v]
                 if b is not sealed        -> p = new param of b; pending[b][v] = p; write(v,b,p); p
                 if b has one predecessor  -> x = read(v, pred); write(v,b,x); x
                 else p = new param of b; write(v,b,p)      // breaks cycles
                      for each pred: append read(v,pred) as argument
                      if all arguments are the same x or p -> replace p by x
seal(b):         all predecessors known; fill the pending parameters
```

Because the language has no `goto`, the parser already knows which variables a loop body assigns. Create loop parameters for exactly that set and no sealing is needed. [own]

**Memory as SSA values.** If distinct regions and arrays cannot alias by construction, give each one its own "memory version" variable and pass it through `read`/`write` above. A load becomes a pure node `load(mem_a, i)`; a store defines a new `mem_a`. Hash-consing then removes redundant loads, forwards stores, and moves loads out of loops with no separate alias analysis. [own; it is MIR's load elimination and MemorySSA made trivial by the type system]

### 3.3 Order of the pipeline

```
parse + types
  -> SSA with folding, hash-consing and field splitting while building
  -> bottom-up over the call graph: inline, then re-simplify only what changed
  -> loops: already rotated; induction variables; check hoisting
  -> vectorise loops that the source declares as map / reduce / scan
  -> placement: scoped elaboration (GVN + LICM + rematerialisation in one walk)
  -> instruction selection, bottom-up, using use counts
  -> register allocation with splitting and hints
  -> pairing (ldp/stp), branch layout, encoding
```

Placement in one walk [S 12]: visit the dominator tree; when an effect needs a pure value, place its arguments first, then the value at the outermost loop level where all arguments are available; keep a scoped table so that a value already placed in a dominating block is reused; constants of at most two instructions and frame addresses are recomputed instead of kept alive.

### 3.4 Inlining rule

Measured price of a call: 2.1 cycles for `bl`+`ret`, 5.0 with a frame, 5.9 with six more saved registers, that is 50 instruction slots, before counting lost value numbering. For orientation, LLVM `-O3` uses a threshold of 250 cost units (5 per instruction) and 50 at `-Os`; Go allows 80 syntax nodes, charges 57 for a call inside the callee, and raises the budget to 2000 for hot profiled calls [S 16].

Proposal [own]: walk the call graph bottom-up; inline when any of these holds, stop when the caller passes 5000 nodes:

1. callee body is at most 12 instructions after simplification;
2. the only call site of a private function;
3. an argument is a closure, a type descriptor or a constant that decides a branch or a loop count;
4. the call sits in a loop and the body is at most 100 instructions;
5. the source says `inline`.

Everything else keeps the call, but with the **real clobber set** of the callee: functions are compiled callees first, so the caller knows which registers survive. Rust cannot do this across its fixed calling convention.

### 3.5 Loops and bounds checks

Emit `while c { b }` directly as `if c { do { b } while c }`. One taken branch per iteration is also the hardware limit (1 cycle), so any body under 10 instructions should be unrolled until it fills several cycles.

Induction variables: with scaled addressing `ldr x, [b, i, lsl #3]` an index costs nothing extra except one cycle of load latency, so keep the index form for one or two arrays; use one moving pointer with constant offsets when the loop is unrolled or the element size is not a power of two. Count down to zero with `subs`+`b.ne`, which fuses.

Bounds checks, cheapest first:

1. **No check by construction**: `for x in a`, `for i in a.indices`, zips of equal shapes, index types tied to an array (`Idx<a>`).
2. **One check before the loop** for an affine index `k*i + c`: test the smallest and largest value. The language must say that a trap that is certain to happen may be reported before the loop starts.
3. **Two versions** when the trap is not certain (early exit, effects inside): the preheader test chooses the clean loop or the original one. This is what fixed the Rust sorting kernels above [S 18].
4. **Range splitting**, as HotSpot C2 does: pre-loop, main loop where all affine indices are provably inside, post-loop [S 41].
5. **Batches** for data-dependent indices: take the maximum of 32 indices with NEON, compare once, then load without checks: 0.705 against 1.050 cycles, 0.515 without any check [M].
6. **One trap block per function**, with a side table from the address of the check to the message. Rust passes a different `Location` to each panic call, so two otherwise equal checks cannot be merged, and this alone blocked branch-free code in merge sort [S 18].

What checks cost when they stay: 0.30% on average in Google's servers [S 19] and nothing visible in a scalar loop here (1.0096 against 1.0094 cycles). The damage is always the lost vector loop: 2.8 to 8.0x on x86, 6.58x for a reverse loop and 5.50x for a stride-2 loop on Neoverse N2 [S 20].

### 3.6 Vectorisation

Do not write a general auto-vectoriser first. Let the front-end mark loops as **map**, **reduce**, **scan** or **gather** (the library combinators and simple `for` loops lower to these), and vectorise by widening each node of the element expression. With arrays that cannot alias there is no dependence test and no run-time overlap check.

- map: 4 vectors per iteration. `y += a*x` measured 0.193 cycles per element against 1.009, which is the load and store port limit (0.1875).
- reduce: 8 vectors for additions, 6 to 8 for fused multiply-add (table in 2.2).
- scan (prefix sum, `u32`): two vectors per step, `x + ext(0,x,3)`, `+ ext(0,x,2)`, add carry, new carry `dup x.s[3]`: 0.442 against 1.016 cycles, 2.3x [M].
- tail: for a map with separate output, run the last full vector again at `n-4` (overlap); for reductions, mask the last vector.
- operation without a vector form: keep that loop scalar and say so in the compiler's report, which matters more to an AI user than a silent fallback.

```asm
// sum of f32, 32 lanes; x0 = data, x1 = n/32
1:  ldp   q16, q17, [x0]
    ldp   q18, q19, [x0, #32]
    ldp   q20, q21, [x0, #64]
    ldp   q22, q23, [x0, #96]
    add   x0, x0, #128            // one address update, not eight post-index forms
    fadd  v0.4s, v0.4s, v16.4s
    // ... v1 to v6
    fadd  v7.4s, v7.4s, v23.4s
    subs  x1, x1, #1
    b.ne  1b                      // adjacent: fuses with subs
```

### 3.7 Overflow checks that do not stop vector code: the sticky flag

This is the strongest compiler finding of the report; I found no compiler that documents it. `sqadd`, `uqadd`, `sqsub`, `sqxtn` set the cumulative bit `FPSR.QC` (bit 27) when any lane saturates. `fcvtzs` sets `FPSR.IOC` (bit 0) when a value is out of range or NaN, and ordinary float operations set IOC for invalid results such as infinity times zero. So the check costs one flag clear and one flag read per loop, 22 cycles together, and no work per element.

| cycles per element, 4032 elements [M] | unchecked | sticky flag | Rust `checked_*().unwrap()` |
|---|---|---|---|
| `i32` `a+b` | 0.193 | **0.212** | 1.022 |
| `i32` `a*k` (`smull`, `smull2`, `sqxtn`, `sqxtn2`) | 0.187 | **0.266** | 1.129 |
| `i32` sum | 0.12 | **0.099** (8 accumulators) | 1.016 |
| `f32` to `i32` | 0.156 | **0.159** | not measured |
| `f32` `a*b`, detect NaN creation | 0.193 | **0.208** | no equivalent |

```asm
    msr   fpsr, xzr
1:  // ... ldp / ldp
    sqadd v0.4s, v0.4s, v4.4s
    // ... stp, subs, b.ne 1b
    mrs   x9, fpsr
    tbnz  w9, #27, trap_overflow
```

I verified that both flags fire on one injected bad element out of 4032 and stay clear on good data. Conditions: no call inside the loop, the trap may be reported at the end of the loop, results of a trapped loop are not observable. x86-64 has no such flag: there use `e |= (s^a)&(s^b)` and test at the end, measured 0.319 on NEON, still 3.2x better than Rust's checked form; AVX-512 can fold it with `vpternlog`.

Rust in release mode does not check at all, so the honest comparison there is 0.212 against 0.18 (Rust) or 0.193 (same loop with `add`): 10 to 17% slower than silent wrapping, 4.8x faster than checked. The fixed 22 cycles disappear in loops of more than a few thousand elements.

### 3.8 If-conversion

Break-even from the measurements [M]: a data-dependent branch costs 1.0 to 2.0 cycles when predicted and 18 more when missed. The same loop took 2.07 cycles with `csel`, and with the branch 2.25 at 1% random misses, 2.76 at 4%, 3.78 at 10%, 10.6 at 50%.

Rule [own]: convert when both arms are pure and together at most 6 instructions, unless (a) the profile or the source says the branch is at least 99% one-sided, (b) an arm holds a load that is likely to miss, or (c) the result feeds the address of the next load. Case (c) is real: turning the branches of a binary search into conditional moves serialised its loads and cost Rust 15 to 26% [S 18]. For large sorted arrays use the branch-free form together with a prefetch of both next probes.

### 3.9 Instruction selection patterns that pay on this core

| Source shape | Emit | Not |
|---|---|---|
| `a[i]`, element 1, 2, 4, 8, 16 bytes | `ldr x, [b, i, lsl #s]`, `[b, w, uxtw #s]` | `add` with shift, then load (2 cycles for the `add`) |
| struct field, spill slot, two neighbours | `ldp`, `stp` | two loads |
| `x + y*z` | `madd` (addend path 1 cycle) | |
| `a*b - c*d`, 3D cross products | `fmul` + `fmls` lane forms | |
| `if x == 0`, `x < 0`, `x & bit` | `cbz`, `tbnz`, `tst`+`b.cond` | `cmp` with a materialised constant |
| `lo <= x && x < hi` | `sub`, `cmp`, `b.lo` | two compares |
| `c1 && c2` without side effects | `cmp`, `ccmp`, one branch | two branches |
| `x + (c as int)`, `-x if c` | `cinc`, `cneg`, `csetm` | `csel` with a spare register |
| `x / 10`, `x % 10` | `umulh`, `lsr`, `msub` | `udiv` |
| constant | `movz`+`movk`, `orr` logical immediate, `fmov #imm8` | literal pool load |
| `adrp`+`add` | adjacent | hoisted halves |
| bytes to a mask | `cmeq`, `shrn #4`, `fmov`, then `rbit`+`clz`, divide by 4 | `addv` with a bit table for 16 bytes |
| min and max of integers | `cmp`+`csel`, or NEON inside loops | `smin` scalar: CSSC is absent |

Fusion list for adjacent instructions: `cmp`, `cmn`, `tst`, `adds`, `subs`, `ands` with `b.cond`; `add`, `sub`, `and` with `cbz`/`cbnz`; `aese`+`aesmc`; `pmull`+`eor`; `adrp`+`add` on newer cores. Forms with a shifted or extended operand do not fuse [S 2][S 3].

Matching: walk each block from the last instruction to the first; a pure node with one use is folded into its user, a node with several uses is folded only into addresses. A table of patterns compiled into a decision tree is enough; QBE 1.3 moved to generated matchers of this kind [S 7].

### 3.10 Register allocation

| Method | Quality | Cost | Verdict |
|---|---|---|---|
| one forward pass (TPDE, copy-and-patch, Zig, Cranelift `single_pass`) | 1.5 to 1.8x slower than LLVM `-O1` [S 9] | lowest | tier 0 only |
| classic linear scan without splitting | 5 to 10% behind colouring (older literature, secondary source) | low | no |
| **linear scan or priority order on SSA intervals with holes, splitting, coalescing hints** (HotSpot client, MIR) | MIR reaches 0.91 of `gcc -O2` with it [S 8] | near linear | **adopt** |
| backtracking with bundles (Cranelift, IonMonkey) | best of the small ones | can grow super-linearly | copy its ideas: bundles, split at the first conflict |
| graph colouring | reference quality | quadratic interference graph | no |

Recipe: number instructions in loop order; walk backwards for live ranges with holes; weight = sum of uses times 8 to the loop depth, divided by length; allocate by weight; when no register is free, split before the conflict at the shallowest loop level, not at the use; give block parameters, call arguments and two-address operands the same register as a hint; recompute constants instead of spilling them. With 31 and 32 registers most trouble comes from calls: a value that lives across a call goes to a callee-saved register only if its weight exceeds the save and restore, otherwise split around the call. The real clobber sets from 3.4 remove many of these cases.

### 3.11 Compile time and tiers

MIR compiles a sieve in 249 microseconds against 27.1 ms for `gcc -O2`, in 23.4 thousand lines [S 8]. TPDE's back-end is 19x faster than LLVM `-O0` on AArch64 at similar run time [S 9]. Two tiers sharing one encoder and one calling convention are enough:

- **tier 0**: one pass, no SSA, for the first answer of a code-mode call and for debugging;
- **tier 1**: the pipeline above, per function, cached by content hash, run in parallel over functions.

---

## 4. What other back-ends teach

| Project | Result | Lesson |
|---|---|---|
| **MIR** [S 8] | geomean against `gcc -O2`: MIR 0.91, clang `-O2` 1.09, libFirm 0.98, Cranelift in wasmtime 0.87, QBE (cproc) 0.65, `gcc -O0` 0.57, tcc 0.50 | about 15 passes and 23.4 K lines are enough for 90%; the list: inline, CFG, SSA (Braun), address transform, GVN with constants and loads, copy propagation, dead stores, dead code, pressure relief, combine, aggressive coalescing, priority allocation with splitting |
| **QBE 1.3**, 2026-06-02 [S 7] | CoreMark from 40% to 63% of `gcc -O2`; 70% with one helper inlined | loops, GVN and if-elimination give half as much again; a per-function streaming design cannot inline |
| **Cranelift** [S 9][S 10][S 12][S 46] | compiles 20 to 35% faster than LLVM on query code, run time near unoptimised LLVM there; Rust project goal 2026 reports 5 to 12% faster incremental builds | verified rewrite rules are good; no loop vectoriser means numeric loops stay 2x or more behind |
| **TPDE** [S 9] | back-end 12.2x (x86-64) and 19.0x (AArch64) faster than LLVM `-O0`, run time within 9% | the right shape for tier 0 |
| **Copy-and-patch** [S 21] | two orders of magnitude faster than LLVM `-O0` to compile, code 14% faster than `-O0` in the 2021 paper; 2.38x slower than `-O0` with 4.44x the size on SPEC in TPDE's comparison | needs a C compiler at build time and gives poor registers: **reject**, a direct encoder is as fast and better |
| **CPython JIT** (copy-and-patch) [S 21] | 12.6% faster on an M3 Pro, 4 to 12% across platforms, June 2026 | even a weak JIT pays when it removes interpretation |
| **Zig self-hosted AArch64** [S 23] | still experimental and not usable in 0.17.0 | a second architecture back-end takes years; share everything above instruction selection |
| **Go** [S 5][S 16][S 44] | no auto-vectorisation; explicit `simd` package since 1.27 (August 2026), 10x on a dot product | explicit vector types plus a compiler that keeps them in registers is a cheap first step |
| **HotSpot C2** [S 41] | range splitting, loop predication, superword; float reductions are not vectorised because Java fixes the order | the same wall as Rust: semantics, not technique |
| **V8 Turboshaft** [S 24] | left sea of nodes | see 3.2 |

---

## 5. Semantics that let the language beat Rust

### 5.1 Reductions are lane-wise with 32 lanes

Definition, independent of machine, vector width and thread count:

```
sum(x):  acc[0..32] = -0.0
         for i in 0..n:  acc[i mod 32] += x[i]            // increasing i inside a lane
         for w in 16, 8, 4, 2, 1:  for j in 0..w:  acc[j] += acc[j + w]
         acc[0]
dot(x,y): the same with  acc[i mod 32] = fma(x[i], y[i], acc[i mod 32])
```

Why 32 [own]: it is exactly 8 NEON registers of `f32`, which is what the M4 needs to saturate its loads (2.2); 4 AVX registers, 2 AVX-512 or 512-bit SME registers; and one SIMD group on every Apple GPU and one warp on every NVIDIA GPU, both 32 wide [S 43]. The same program can therefore give **the same bits on CPU, Metal and CUDA** (given IEEE `fma` and no flush of subnormals), which no current language promises. The identity is `-0.0` so that the sum of `[-0.0]` keeps its sign.

Blocks belong to the definition: inputs longer than 16384 elements are always cut into blocks of 16384, each block is reduced to its 32 lanes, and the lane vectors are combined by the same fixed tree, on one thread as on sixteen. So the result does not depend on the number of threads.

Rust: since 1.98 there are `algebraic_add` and friends [S 42], but they allow any order, so results may differ between builds, and default `sum()` stays strict: 23x slower. Provide `sum.strict` and `sum.exact` for people who need them.

### 5.2 Integer overflow is an error, reported at the end of the vector loop

Rule: an overflow in a loop stops the task no later than the end of the loop; nothing written by the loop is observable. `sum` and `product` over integers are defined on the exact mathematical total, so order does not matter. This is what makes section 3.7 legal. Scalar code keeps the exact position: `adds` + `b.vs`, 1.16 against 1.01 cycles [M].

```
let total: i32 = prices.sum()          // error if the exact total does not fit
let c = a +% b                         // wrapping, explicit
let d = a +| b                         // saturating, explicit
```

### 5.3 A trap ends the task; there is no unwinding

No landing pads, no cleanup tables, checks may move and merge. The Rust documentation only claims small gains for `panic=abort`, a Fuchsia estimate is 10 to 20% of binary size, and I found no rigorous run-time measurement. The real gain is freedom to reorder checks (3.5) and one cold block per function. Memory is returned by dropping the task's region, so cleanup needs no code on the failure path.

### 5.4 Distinct arrays cannot overlap

Parameters are either shared and read-only or exclusive, and this holds for every array expression, not only for function parameters as in LLVM's `noalias` for Rust. The direct effect on scalar code is small (0 to 5% by old Rust reports; one 2026 study finds LLVM proving "no alias" for 24.4% of queries in Rust and 14.5% in C on one program, and 0% against 40% on another [S 18]). The use is in the compiler: loads become pure values (3.2) and vector loops need no run-time overlap tests.

### 5.5 Structure of arrays by default

`[Particle]` stores one column per field; `p[i].x` reads column `x`. Measured gain for updating 3 of 8 fields: 3.7x [M]. Use 64-byte tiles (16 `f32` per field) when most fields are used together, which keeps one record inside few cache lines. Array of structs remains better for random access to whole records, so the layout is a property of the type with an override:

```
struct Particle { pos: vec3, vel: vec3, mass: f32, id: u32 }
let a: [Particle]                      // columns
let b: [Particle; layout: record]      // interleaved, for random access or a foreign ABI
let c: [Particle; layout: tile(16)]    // columns inside blocks of 16
```

### 5.6 Regions instead of malloc

Measured: 57 cycles for a `malloc` and `free` of 48 bytes, 6.9 for a bump allocation including the store and a limit check [M]. Fresh pages cost about 44 ns per KiB, several times more than writing them, so a region must keep its chunks: each thread holds a free list of 64 KiB and 1 MiB chunks, dropping a region pushes them back, nothing is unmapped while the task runs. The last block of a region can grow in place, which makes string building and `push` loops copy-free in the common case.

### 5.7 Facts instead of checks

A check disappears when the compiler or a proof knows the fact. The cheap sources come first: loop shapes, refinement from a branch (`if i < a.len`), index types, array sizes in types, facts exported by a function's contract. A proof assistant is only needed for the rest. The benefit is bounded by the tables above: 0% for simple loops, 1.5 to 2.0x for gathers, 1.8x for index arithmetic, 10% for checked vector arithmetic. So proofs are for safety first and speed second. [own]

### 5.8 Specialisation, ahead of time and at run time

Ahead of time: closed world, one copy per distinct set of type and closure arguments, identical bodies merged by hash.

At run time: the compiler already emits machine code in memory, so `specialize f(n: 384, stride: 4)` can compile a clone with constants folded. macOS offers `MAP_JIT` with `pthread_jit_write_protect_np` (headers checked here). Evidence: Proteus reports up to 2.8x on AMD and 1.78x on NVIDIA end to end over ahead-of-time code, and 1.23x over Jitify [S 22]; generated small-matrix kernels beat Apple's Accelerate in almost all tested settings, but only by 2 to 5% in the published 32x32x32 case [S 6]. Use it for tensor shapes, GPU kernels, regular expressions, JSON schemas and query filters, not for ordinary code.

### 5.9 Parallel loops with a cheap pool

| Test | Result |
|---|---|
| n-body, 512 bodies, M5 Pro, microseconds per iteration, static / dynamic split [S 40] | ForkUnion 28 / 32, Taskflow 83 / 94, OpenMP 115 / 137, **Rayon 222 / 339** |
| tree of 1023 nodes, M1 [S 40] | serial 1.6, chili 3.5, **Rayon 29.2** microseconds |
| cost per fork [S 40] | Spice below 1 ns, Rayon about 15 ns |

Two mechanisms, both without allocation:

- **Flat loops** (map, reduce over arrays): one shared epoch counter and one cache line per worker. The caller writes function, range and grain, then increments the epoch; workers take their fixed slice, then help others by `fetch_add` on the neighbour's cursor; the caller waits on a countdown. Idle workers spin with `WFE`/`WFET` for a few microseconds, then sleep with `os_sync_wait_on_address`, a public macOS call since 14.4 (header checked here).
- **Recursive work**: heartbeat scheduling. `fork` only links a record on the stack into a list; `join` unlinks it and calls the function directly when nobody took it. A timer sets a flag every 100 microseconds or so; the next call sees it and hands the oldest record to an idle worker. Keep the handing-over function out of line and cold.

Rules: give efficiency cores smaller slices or let stealing do it; run in parallel only when the estimated work is above 20 microseconds; blocks are multiples of 16384 elements so that 5.1 stays deterministic. The caller's region is read-only for workers, each worker has its own region.

---

## 6. Library: the best known algorithms, in implementable detail

General rule for all of them: no function allocates. Whatever needs scratch memory takes a region or a slice and says how much in its contract.

### 6.1 Sorting

**Integers and floats: radix sort, least significant digit first.**

```
digits: 11 bits; u32 -> 3 passes, u64 -> 6; for n < 2000 use 8-bit digits       // small n: own proposal
one read of the input fills all histograms at once and also OR and AND of all keys
digit k is constant when ((or ^ and) >> 11k) & 2047 == 0            -> skip the pass
prefix sums turn counts into offsets
for each digit: for x in src: b = (x >> 11k) & 2047; dst[off[b]] = x; off[b] += 1; swap(src, dst)
odd number of passes -> copy back
floats: key = x ^ ((x >>arith 31) >>logic 1) on the bits, then sort as signed integers; the same map undoes it
```

Measured against `sort_unstable` (ipnsort), cycles per element [M]:

| n | `u32` std | `u32` radix | `u64` std | `u64` radix |
|---|---|---|---|---|
| 1 Ki | 17.1 | 12.8 (1.3x) | 17.3 | 26.3 (**0.66x**) |
| 16 Ki | 23.0 | 7.1 (3.2x) | 23.6 | 16.7 (1.4x) |
| 1 Mi | 38.2 | 7.7 (4.9x) | 39.1 | 17.0 (2.3x) |

Published on Apple: blazing-radix on M4 Pro, 1 Mi random keys: `u8` 0.214 ms, `u16` 0.563, `u32` 2.03, `u64` 2.69, `f32` 2.34 [S 26]; crossover against comparison sorting at n of about 64 (`u8`), 100 (`u16`), 700 (`u32`), 1100 (`u64`); the in-place variant is 1.8 to 7.3x slower, so take scratch memory [S 26]. Needs `n` elements of scratch.

**Small inputs matter most**: over 99% of calls sort at most 20 elements and take about half of all sorting time in the measured Rust programs [S 25]. For primitives use sorting networks with `cmp`+`csel` or NEON `smin`/`smax`; blazing-radix gives 1.58 ns for 4 `u32`, 5.3 for 8, 15.0 for 16, 49.7 for 32.

**Comparison sort** (records with a comparison, strings): the ipnsort design [S 25]: insertion sort up to 20; one pass that detects an already sorted or reversed input; pivot by recursive median of samples, about sqrt(n) of them; branch-free cyclic Lomuto partition; a second partition for equal keys when the pivot equals its ancestor; small sort of networks plus two-ended merge for 32 or fewer; heapsort after `2*log2(n)` bad levels. Closures must be inlined, which the closed world guarantees. **Stable**: driftsort's run detection with lazy merging, minimum run about sqrt(n), 4 KiB on the stack and up to n elements of scratch. **Strings**: sort pairs of (first 8 bytes as a big-endian `u64`, index) with radix, then resolve equal prefixes by comparison [own].

**Reject vectorised quicksort on NEON**: on M1 Pro vqsort was about as fast as pdqsort while ipnsort was 1.9x faster [S 25]; its published 499 MB/s for 1 Mi `u32` on M1 [S 27] is a fraction of radix here.

### 6.2 Hash tables

The measurement that should drive the design: replacing SipHash gives **3.0 to 3.7x**; replacing the 8-byte NEON group of hashbrown by a 16-byte one changes results by -19% to +31% [M]:

| cycles per lookup | hit 1 Ki | hit 64 Ki | hit 1 Mi | miss 1 Ki | miss 64 Ki | miss 1 Mi |
|---|---|---|---|---|---|---|
| Rust std, SipHash | 16.1 | 19.2 | 59.5 | 18.6 | 20.9 | 28.3 |
| Rust std table, folded multiply hash | **4.36** | **6.32** | 20.1 | 6.27 | 7.48 | 9.16 |
| prototype, 16-byte group, same hash | 5.19 | 7.50 | **18.7** | **5.00** | **5.72** | **6.98** |

hashbrown 0.17.2 still uses `uint8x8_t` on ARM (checked in its source here). The 16-byte probe costs more latency because the mask travels from a vector to a general register (about 5 cycles).

**Default map: dense** (design of unordered_dense 5.0, September 2026 [S 28]). Values live in one contiguous array in insertion order; the index consists of 88-byte blocks for 16 slots: 16 one-byte tags (0 = empty), 8 overflow counters selected by `tag & 7`, 16 `u32` positions.

```
h = mix(key);  g = h >> shift;  tag = (h & 255) or 8 when 0
loop:  m = match16(block[g].tags, tag)
       for each slot in m: if values[block[g].pos[slot]].key == key -> hit
       if block[g].overflow[tag & 7] == 0 -> miss
       step += 1; g = (g + step) & mask
insert into the first empty slot; add 1 to the counter of every full block passed
erase: subtract the counters on the path, move the last value into the hole, fix its position
```

Load factor 0.8. Relative time for `u64` keys at 32 Ki entries (dense = 1.00): boost flat 0.80 hit, 0.83 miss, but 10.2 for iteration and 1.69 for building; Abseil flat 0.75, 1.42, 14.4, 1.62; `std::unordered_map` 1.88, 4.04, 32.5, 5.55. Iteration in insertion order is also deterministic, which a language driven by an AI needs.

**Flat map** as an explicit choice for small values and read-mostly tables: 16-byte groups with keys and values beside them:

```
match16(p, tag):  v = ldr q [p];  c = cmeq v, dup(tag);  m = fmov(shrn c, #4)     // 4 bits per slot
first slot:       ctz(m) >> 2                                                    // rbit + clz
next:             m &= ~(15 << (ctz(m) & ~3))
insert-only groups fill from slot 0, so "last tag is 0" means "group not full" and ends a miss
```

**Watch: multitable** (arXiv, 2026-09-30, M2 Pro, equal memory against hashbrown): hits 1.57x (byte keys) and 1.34x (integers), misses 3.24x and 2.94x, inserts 1.57x and 1.47x [S 29]. Levels of 16-slot buckets that shrink geometrically, keys never move, growth adds a level. That last property suits regions: no rehash copy leaves garbage behind. It is a preprint without independent confirmation; prototype it after the dense map.

**Small keys and small maps** [own]: up to 8 entries compare the keys directly with one or two `cmeq`, no hash; `u8` and enum keys use a direct table; dense integer ids use an array with a bitset.

**Flooding attacks**: a fast hash is not a cryptographic one. Seed each table from a random per-process value, and when a probe passes 8 groups, which does not happen at load 0.8 with a good hash, rebuild with a new seed and SipHash-1-3. Fast in normal life, still safe for untrusted keys. [own]

### 6.3 Hash functions

| Function | 4 to 16 byte keys | Long input | Licence |
|---|---|---|---|
| rapidhash V3 [S 34] | 1.38 ns on M3 Pro, 1.79 on M1 Pro | **71 GB/s on M4** (xxh3 49) | MIT |
| foldhash-f, gxhash, fxhash, ahash, SipHash on M1 Max, suite geomean [S 34] | rapidhash 4.29, 4.83, 4.93, 5.50, 5.94, **22.2 ns** | | Zlib, MIT |

- integers: `x = (k ^ s0) * s1` as 128 bits, result `lo ^ hi`: `mul`, `umulh` in parallel, 5 cycles of latency in total.
- strings: up to 16 bytes read two overlapping words; 17 to 144 bytes mix independent 16-byte blocks and xor them before one final mix; longer input runs six independent lanes [S 28].
- For maps choose by latency, not by GB/s: an AES hash made the same map 1.10 to 1.59x slower [S 28].
- Use the same function for the content hash of the build cache, but a cryptographic one (6.12) for anything that crosses a trust boundary.

### 6.4 Integers to text

Checked against Rust's output on 2.2 million values including all powers of two and ten [M]. 40 instructions for any `u64` below 10^16, 51 above.

```
hi = v / 10^8;  lo = v - hi * 10^8                       // umulh, shift, msub
x  = [hi, lo] as 2 x u64
q  = (x * 109951163) >> 40                               // umull, ushr: x / 10^4 for x < 10^8
x  = x + q * (2^32 - 10^4)                               // umlal: low half x % 10^4, high half x / 10^4
h  = sqdmulh(x as 4 x i32, 21474837);  x = mla(x, h, 2^16 - 100)
t  = sqdmulh(x as 8 x i16, 3277);      x = mla(x, t, 2^8 - 10)
d  = rev64(x as bytes) + '0'                             // 16 digits, most significant first
len = (bits(v) * 1233 >> 12), plus 1 if v >= 10^that     // table of powers of ten
out = tbl(d, ident[16 - len ..])                         // drop leading zeros, one 16-byte store
v >= 10^16: write v / 10^16 this way, then 16 digits of the rest
```

The single multiply-add that packs quotient and remainder together, and the final `rev64`, come from Dougall Johnson (2022, 0.88 ns for 16 digits on M1) [S 33]. Result: 4.5 cycles against 49.4 for `write!` and 18.9 for `NumBuffer::format_into`. The output slice needs 20 writable bytes, so the buffer type should always keep 32 bytes of slack.

### 6.5 Floats to text

Two good choices. **Recommended: unrounded scaling** (Russ Cox, 2026-01-19 [S 31], BSD-3, with a published proof), because one primitive covers shortest output, fixed precision and parsing:

- `uscale(m, e, p)` returns `m * 2^e * 10^p` as integer part, half bit and sticky bit. A table holds 10^p for p from -343 to 341 as 128 bits rounded up and stored as `hi * 2^64 - lo`. Multiply the left-justified `m` by `hi`; if any of the low `s` bits of the top word is set, that is already the answer with sticky = 1; otherwise a second multiplication by `lo` settles it. Mostly one `umulh`+`mul`.
- shift `s = -(e + floor(log2 10^p) + 3)`; logarithms in integers: `floor(log10 2^x) = x*78913 >> 18`, `floor(log2 10^x) = x*108853 >> 15`.
- shortest: choose `p` so that the rounding interval scales to a width from 1 to 10; scale both ends, take ceiling and floor (moved inwards for odd mantissas); if a multiple of ten lies between them use it and strip zeros; else if more than one integer fits, scale the value itself and round. Powers of two use the constant `(e*631305 - 261663) >> 21` for their lopsided interval.
- fixed precision: `p = n - 1 - floor(log10 2^(e+63))`, round, divide once more by ten when a digit too many appears.
- strip zeros without division: multiply by the inverse of 5^k, rotate right by k, compare with `max / 10^k`, for k = 1, 8, 4, 2, 1.

Then print the 17 digits with the kernel of 6.4. That last step is where the published gap sits: Cox notes that most of Dragonbox's lead came from its digit writer, and in the dtoa benchmark on M5 Max Zmij with vector digits needs 3.93 ns while uscale with a scalar writer needs 28.8 [S 30].

**Zmij** (V. Zverovich, MIT, December 2025, still active, "Formally verified in Lean" according to its README) is the fastest today: 3.93 ns on M5 Max and 6.45 on M1 Pro, against Dragonbox 20.3 and 29.0, Ryu 30.5 and 46.1 [S 30]. Independent review on M4 Max: Schubfach 7.2 ns and Dragonbox 9.5 ns on real data, 210 to 310 instructions, and none of the tested libraries always gives the shortest string [S 32]. Rust: 35 ns here.

### 6.6 Text to numbers

- Floats: collect up to 19 digits as `d`, then `parse(d, p)`: `e = min(1074, 53 - bits(d) - floor(log2 10^p))`, `uscale`, round, shift once if 2^53 is reached. Cox reports his C version faster than fast_float on Apple M4 [S 31]. Rust today: 36.7 cycles for 17 digits, already Eisel-Lemire, so expect 1.0 to 1.5x.
- Integers: 8 digits at once in a general register: subtract `0x30` from each byte, then combine neighbours with weights 10, 100, 10000 by three multiply-and-shift steps; validity test on the same word. 16 digits with NEON: align right with `tbl`, then `umlal` with weights (10,1), (100,1), (10000,1). Rust needs 19.0 cycles for a `u64` of mixed length [M].
- In JSON and CSV the length is known from the scanner, which removes the digit loop.

### 6.7 UTF-8 validation (Keiser and Lemire [S 35])

For each 16-byte vector `x` with predecessor `p`:

```
p1 = ext(p, x, 15);  p2 = ext(p, x, 14);  p3 = ext(p, x, 13)
bad  = tbl(T1, p1 >> 4) & tbl(T2, p1 & 15) & tbl(T3, x >> 4)     // three 16-byte tables of error classes
need = ((p2 >= 0xE0) | (p3 >= 0xF0)) & 0x80                      // byte must be a 2nd or 3rd continuation
err |= bad ^ need
```

Per 64 bytes: `or` the four vectors, `umaxv`, and if all are below 0x80 skip the block after testing that the previous block did not end inside a character (`uqsub` of the last vector with a limit vector ending in 0xEF, 0xDF, 0xBF). Pad the last block with zeros.

Written and tested here against `from_utf8` on 200,000 mutated inputs: 0.309 cycles per byte for Cyrillic and CJK against 1.452 (4.7x), 0.039 against 0.074 for ASCII (1.9x) [M]. simdutf8 reports up to 11x and 4x on M1 with an older Rust [S 35]. Better still, the language should keep text validated once at the border and never again.

### 6.8 Search in bytes

- one byte: four `cmeq` per 64 bytes, `orr` them, `umaxv` or a narrowed mask to test, position by the `shrn` trick; limit 48 bytes per cycle.
- substring: pick two rare bytes of the needle by a frequency table, compare both at their offsets, `and`, verify candidates; the memchr crate reaches 40 to 63 GB/s on Apple this way [S 36] (Unlicense or MIT).
- sets of up to 16 classes: two `tbl` lookups on the nibbles and `cmtst`.
- Rust's `str::find` is a scalar two-way search with some special cases; the gain is large but I did not measure it.

### 6.9 Base64 and hex

Encode 48 bytes to 64: `ld3` de-interleaves, shifts make four 6-bit vectors, `tbl` with four table registers holds the whole alphabet, `st4`. Decode 64 to 48: `ld4`, `tbl` plus `tbx` over 128 entries, `or` all results and test the error bit once per block, `st3`. On M5 Max [S 37]: encode 25.7 GB/s and decode 18.1, against 5.0 and 4.65 for Rust's `base64` crate and 26.0 and 15.4 for simdutf. Hex: `tbl` with one register.

### 6.10 JSON

Rust crates on M1 Pro (file last changed in January 2024), parsing twitter.json (631 KB) [S 38]: into structs `serde_json` 832 microseconds, sonic-rs 459, simd-json 425; into a tree 1596, 381, 897. So SIMD gives 1.8 to 2.0x for typed data and 4.2x for trees. simdjson On-Demand reaches 3.3 to 3.6 GiB/s against 1.9 to 2.1 for its tree on x86 [S 38]; I found no M4 number.

Design:

1. **Typed decoding compiled per type**: the closed world sees the struct, so generate straight-line code: expect fields in declared order and compare the key with 8 or 16-byte loads; on a miss use a perfect hash of length and first 8 bytes; numbers through 6.6; strings stay slices of the input unless they contain an escape.
2. **Lazy cursor** for unknown data, no tree, no allocation (On-Demand model).
3. Skipping strings and whitespace with 16-byte vectors; the full bit-index stage only for documents above some 10 KB: four vectors to a 64-bit mask with `and` + three `addp`, quotes to an in-string mask with `pmull` by all ones, structural characters by two `tbl`.
4. Output: 6.4, 6.5, and a 16-byte test for characters that need escaping.

This is also the wire format of the MCP server, so it belongs to the first library release.

### 6.11 Number vectors

`sum`, `dot`, `axpy`, prefix sums: shapes and numbers in 2.2 and 3.6. Types: `f16` with FP16 and `fmlal`, `bf16` with `bfdot`/`bfmmla`, `i8` with `sdot`/`smmla` (all present on M4). Use SME only for matrix products from about 32x32 up, through one shared worker per cluster because the unit is shared.

### 6.12 SHA-256, checksums

SHA-256 with `sha256h`, `sha256h2`, `sha256su0`, `sha256su1`: 100 cycles per 64-byte block, about 2.9 GB/s, equal to OpenSSL 3.6.4 on an M4 Max (HMAC of 4 KiB in 1454 ns [S 39]). The chain of state updates is the limit, so **two independent streams interleaved cost 64.6 cycles per block, 1.55x** [M]: give the library `sha256_many(files)`, useful for a content-addressed cache. BLAKE3 with NEON was slower than SHA-256 on one Apple core in a 2023 report; its strength is many threads.

CRC32C: `crc32cx` 3 cycles, one per cycle, so three interleaved streams; `pmull` folding for long input.

### 6.13 memcpy, compare, strings, regions

- Copies of a known size up to 64 bytes: inline `ldp`/`stp q`; 17 to 32 bytes of unknown length: two overlapping 16-byte moves. Above that call the system `memmove`.
- Equality of short strings: compare length, then overlapping 8 or 16-byte loads, `ccmp` chain, no loop.
- Text building writes into the open end of a region; `format` is resolved at compile time into direct calls of 6.4 and 6.5. 1000 numbers with commas: 4.5 cycles each against 59.7 for `write!` (13x) [M].
- Region allocation: pointer and limit in registers inside loops, `add`, `cmp`, `b.hi` to a cold path.

### 6.14 Licences of the references

MIT: Zmij, rapidhash, unordered_dense, blazing-radix, mm_radix_sort, itoa-benchmark, MIR, gxhash. Apache-2.0 (several also MIT): sort-research-rs, simdutf, simdjson, fast_float, sonic-rs, ForkUnion, chili, Dragonbox (LLVM exception or Boost). BSD-3: rsc.io/fpfmt. Zlib: foldhash. 0BSD: Spice. Unlicense or MIT: memchr. TPDE: Apache-2.0 with LLVM exception. Everything above can be reimplemented from papers; copying code needs only the notices.

---

## 7. Decisions

### 7.1 Adopt, adapt, reject

| Topic | Decision | Reason |
|---|---|---|
| Lane-wise reductions, 32 lanes, fixed tree | **adopt** | 23x and 20x over Rust, same width as Apple and NVIDIA GPUs, deterministic |
| Overflow checked by default, reported at the end of a vector loop, through `FPSR.QC` | **adopt** | 4.2 to 10x over Rust's checked arithmetic, 10% over unchecked |
| Loops declared as map, reduce, scan, gather | **adopt** instead of an auto-vectoriser | no dependence analysis, predictable for people and agents |
| SSA with block parameters, pure nodes without position, scoped placement | **adopt** | +2% speed over separate passes, one mechanism for CSE, LICM, rematerialisation |
| E-graph | **reject** | 0.1% |
| One memory variable per array or region | **adopt** | load elimination without alias analysis |
| Allocation by priority or linear scan with splitting | **adopt** | about 2.1x between the simplest and a good allocator |
| Graph colouring, instruction scheduling, polyhedral transformations | **reject** for version 1 | small or unproven gain on this core |
| Copy-and-patch | **reject** | slower and larger code, foreign tool in the build |
| Single-pass tier 0 in TPDE style | **adopt later** | needed for instant answers in code mode |
| Alignment padding, prefetch instructions, SVE code | **reject** | no effect measured, or unavailable outside streaming mode |
| SME | **adapt**: hand-written matrix kernels only | 2008 GFLOPS for `fmopa`, but 31 for ordinary streaming `fmla` |
| Default hash: seeded folded multiply; rebuild with SipHash on long probes | **adopt** | 3.0 to 3.7x, still safe |
| Default map: dense index blocks, insertion order | **adopt** | iteration 6 to 32x faster, deterministic; lookups within 25% of the best |
| 16-byte flat map | **adapt**: opt-in | wins on misses and big tables only |
| Multitable | **prototype** | fits regions, single source |
| Radix sort as default for numbers above about 1000 elements | **adopt** | 1.4 to 3.2x at 16 Ki, 2.3 to 4.9x at 1 Mi |
| Vectorised quicksort | **reject** on ARM | slower than radix and than ipnsort-style code |
| Digit kernel of 6.4 under all number printing | **adopt** | 4.2 to 13x |
| Unrounded scaling for floats, both directions | **adopt**, compare with Zmij | one primitive, both have proofs (Ivy, Lean), so a good first target for the language's own proof system |
| Regions with recycled chunks | **adopt** | 8x over malloc; fresh pages are expensive |
| Fork-join pool in the runtime, no allocation | **adopt** | about 8x lower cost than Rayon in the two published Apple tests |
| Run-time specialisation | **adapt**: explicit `specialize` for shapes, kernels, patterns | big for GPU kernels, small for CPU matrix kernels |
| Proof-driven check removal | **adapt** | mostly 0 to 10% speed once checks are batched, up to 2x in index-heavy code |

### 7.2 Order of work

1. **Measuring tool first.** `thread_selfcounts(2, buf, 32)` returns instructions and cycles of the calling thread for P and E cores, without root. With a load average above 300 the cycle counts here stayed reproducible while wall-clock times did not. Report cycles and instructions per element. The symbol is private, so keep it in the benchmark tool only.
2. Library kernels that need nothing from the optimiser: digits, UTF-8, radix sort, hash and map, region allocator. Each is under 200 lines and gives 2x to 13x at once.
3. Aggregates as separate values, inlining with real clobber sets, allocation with splitting.
4. Map and reduce loops with 4 and 8 vectors, sticky overflow, batched index checks.
5. Fork-join pool with fixed blocks.
6. Placement pass with value numbering, `csel`, address modes, pairs.
7. Float text, typed JSON.
8. Tier 0, `specialize`, SME kernels.

### 7.3 What the MCP server should expose for speed [own]

- `bench(expr, sizes)` returning cycles, instructions and bytes per element, plus the same for a stored baseline;
- `explain(loop)`: vectorised or not, lanes, unroll, which checks stayed, which value was spilled, why;
- a gate that fails when instructions per element grow by more than 2%, since instruction counts are stable on a loaded machine.

---

## 8. Not confirmed, or weak

- Apple's CPU Optimization Guide needs a developer login and was not read; the note that the M4 splits integer `madd` into two operations comes from a forum.
- Numbers for Zmij, uscale, rapidhash, base64, JSON, and all parallel pools are published values from other Apple chips; the cycle figure for Zmij in 1.1 is derived from nanoseconds and an assumed clock.
- No parallel measurement was made here because other jobs were using the machine.
- Rust 1.100.1 was not installed, 1.98.1 was measured. SME numbers were not re-measured.
- MIR, TPDE and QBE percentages are mostly from x86-64; only TPDE has AArch64 (M1) figures.
- Identical bits on CPU and GPU need checks of subnormal handling and of Metal's fast-math setting; not tested.
- The sticky flag was tested in P-core loops with normal data; E-cores and signal handlers were not.
- The gain from having no unwinding, and from `noalias` alone, has no good recent measurement.
- Multitable is a single-author preprint. "Linear scan is 5 to 10% behind colouring" is from a secondary source.
- Time for the first touch of a page is wall-clock on a loaded machine.
- No M4 figure was found for JSON or for memmem; the 2023 BLAKE3 comparison is old.

---

## 9. How the numbers were produced

Programs (own code, no third-party code executed): `ub.c` (latency and throughput of 75 instruction patterns), `ub2.c` (branches, footprints, probe chains), `ub3.c` (reductions, prefix sum, layouts), `ub4.c` (loop alignment, calls, unaligned access), `rb.rs` and `rb2.rs` (Rust baselines, radix sort, 16-byte map, UTF-8), `itoa.rs`, `chk.rs` (checks in Rust), `qc.c` (sticky flags), `last.c` (SHA-256, page faults). Compilers: rustc 1.98.1 `-C opt-level=3 -C target-cpu=native`, Apple clang 21. Each prototype was compared with the reference result: radix sort with `sort_unstable`, digits with `to_string`, UTF-8 with `from_utf8`, SHA-256 with the standard test vector.

---

## 10. Sources

1. J. Chen, Apple M4 review, 2025-05-21, https://jia.je/hardware/2025/05/21/apple-m4/
2. m5-uarch measurements, updated 2026-10-02, https://github.com/useless-husband/m5-uarch
3. D. Johnson, Firestorm tables, https://dougallj.github.io/applecpu/firestorm.html
4. Apple, M4 Pro and M4 Max, 2024-10, https://www.apple.com/newsroom/2024/10/apple-introduces-m4-pro-and-m4-max/
5. ImportStatic, Go simd dot product, 2026-10-05, https://importstatic.com/go/go-simd-package-dot-product
6. Uni Jena, SME microbenchmarks, 2024-05, https://scalable.uni-jena.de/opt/sme/micro.html ; Hello SME, https://arxiv.org/abs/2409.18779 ; MpGEMM, 2025-12, https://arxiv.org/abs/2512.21473
7. QBE 1.3, 2026-06-02, https://c9x.me/compile/release/qbe-1.3.html
8. MIR README, updated 2026-12-20, https://github.com/vnmakarov/mir
9. TPDE, 2025-05, https://arxiv.org/abs/2505.22610
10. Engelke and Schwarz, CGO 2024, https://home.cit.tum.de/~engelke/pubs/2403-cgo.pdf
11. LLVM -O3 pass by pass, v2 2026-10-22, https://arxiv.org/abs/2606.31238
12. C. Fallin, the acyclic e-graph, 2026-04-09, https://cfallin.org/blog/2026/04/09/aegraph/
13. zkVM pass ablation, 2025-08, https://arxiv.org/abs/2508.17518
14. IRCompass, 2026-12, https://arxiv.org/abs/2612.32574
15. Magellan, 2026-01-28, https://arxiv.org/abs/2601.21096
16. LLVM InlineCost.h, https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm/Analysis/InlineCost.h ; Go inl.go, https://github.com/golang/go/blob/master/src/cmd/compile/internal/inline/inl.go (both read 2026-12-22)
17. C. Fallin, regalloc2, 2022-06-09, https://cfallin.org/blog/2022/06/09/cranelift-regalloc2/
18. C-to-Rust performance, 2026-11-24, https://arxiv.org/abs/2611.33490 ; 2026-10-16, https://arxiv.org/abs/2610.23044 ; Rust issue 54878, https://github.com/rust-lang/rust/issues/54878
19. Google, spatial safety, 2024-11-15, https://security.googleblog.com/2024/11/retrofitting-spatial-safety-to-hundreds.html
20. Third of a percent, 2026-11, https://github.com/JacoboPacheco/third-of-a-percent
21. Copy-and-patch, 2020-11 and 2021, https://arxiv.org/abs/2011.13127 ; PEP 836, 2026, https://peps.python.org/pep-0836/
22. Proteus, CGO 2025, https://jnamaral.github.io/CDOL/papers/GeorgakoudisCGO25.pdf
23. Zig 0.17.0 notes, 2026, https://ziglang.org/download/0.17.0/release-notes.html
24. V8, leaving the sea of nodes, 2025, https://v8.dev/blog/leaving-the-sea-of-nodes
25. Bergdoll and Peters, ipnsort and driftsort, 2024-04-16, and the intel_avx512 comparison, 2023, https://github.com/Voultapher/sort-research-rs
26. blazing-radix, 2026-10-17, https://github.com/metacircu1ar/blazing-radix ; mm_radix_sort, 2026-09-16, https://github.com/Mojo-Mania/mm_radix_sort
27. vqsort, 2022-05, https://arxiv.org/abs/2205.05982
28. M. Leitner-Ankerl, 2026-09-04, https://martin.ankerl.com/2026/09/04/unordered-dense-four-buckets-at-a-time/ ; 2026-09-09, revised 2026-10-02, https://martin.ankerl.com/2026/09/09/hash-map-index-structures/
29. Multitable, 2026-09-30, https://arxiv.org/abs/2609.39233
30. Zmij, https://github.com/vitaut/zmij ; design, 2025-12-13, https://vitaut.net/posts/2025/faster-dtoa/ ; results, https://fmtlib.github.io/dtoa-benchmark/
31. R. Cox, unrounded scaling, 2026-01-19, https://research.swtch.com/fp ; code https://pkg.go.dev/rsc.io/fpfmt
32. Champagne Gareau and Lemire, v2 2026-12-12, https://arxiv.org/abs/2603.06581
33. D. Johnson, fixed-width digits, 2022-04-01, https://dougallj.wordpress.com/2022/04/01/converting-integers-to-fixed-width-strings-faster-with-neon-simd-on-the-apple-m1/ ; itoa-benchmark, 2026-10, https://github.com/TobiSchluter/itoa-benchmark
34. rapidhash, 2026-08-19, https://github.com/Nicoshev/rapidhash ; crate 4.4.1, https://docs.rs/crate/rapidhash/4.4.1/source/README.md
35. Keiser and Lemire, 2020, https://arxiv.org/abs/2010.03090 ; https://github.com/rusticstuff/simdutf8
36. memchr NEON, https://github.com/BurntSushi/memchr/pull/129
37. encodify, 2026, https://docs.rs/encodify
38. sonic-rs on AArch64, 2024-01-02, https://github.com/cloudwego/sonic-rs/blob/main/docs/benchmark_aarch64.md ; simdjson On-Demand, 2023-12, https://arxiv.org/abs/2312.17149
39. theca issue 9, 2026-11, https://github.com/go-theca/theca/issues/9 ; BLAKE3 issue 315, 2023-06-17, https://github.com/BLAKE3-team/BLAKE3/issues/315
40. ForkUnion, 2026, https://github.com/ashvardanian/ForkUnion ; chili, https://github.com/dragostis/chili ; Spice, https://github.com/judofyr/spice
41. OpenJDK wiki, range check elimination, https://wiki.openjdk.org/x/roU3AQ
42. Rust documentation of `f32`, https://doc.rust-lang.org/stable/std/primitive.f32.html
43. WWDC 2022 session 10159, https://developer.apple.com/videos/play/wwdc2022/10159/ ; Cornell, warps of 32 threads, https://cvw.cac.cornell.edu/gpu-architecture/gpu-characteristics/simt_warp
44. Go 1.27 release notes, 2026-08, https://go.dev/doc/go1.27
45. Braun et al., simple SSA construction, CC 2013 (used from knowledge and from MIR's description, paper not reopened)
46. Rust project goal for cg_clif, 2026, https://goals.rust-lang.org/2026/improve-cg_clif-performance.html
47. Go profile-guided optimisation, https://go.dev/doc/pgo
