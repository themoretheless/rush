# Rush v1 against Rust: performance baseline, and the suite that will judge v2

State: 2026-12-22, clone `S/v1` at commit 3515673, S = `<work>`.
Machine: Apple M4 Max (12 P + 4 E cores), macOS 27.3, shared with other agents. One-minute load after each run of the three parts (scalar and arrays; structs, memory, text; algorithms and parallel): 31; 37, 122, 44; 214, 168, 53, 65, 120, 35.
Toolchain: rustc 1.102.0-nightly (e25a27c33) with `-C opt-level=3 -C target-cpu=native -C codegen-units=1 -C panic=abort`; Apple clang 21; v1 ahead of time (`rush --emit-asm`, clang, `librush_asm.a`).
Every number below comes from `S/bench-suite` and is a cycle count unless a unit is given.

## 1. Result in ten lines

* 46 workloads, each with the same arguments, the same generator and the same printed checksum in both languages. Plain v1 against plain safe Rust: **33 losses, 3 ties (within 3 %), 10 wins**. Geometric mean of v1/Rust: **1.32**; scalar 1.59, arrays 1.70, structs 1.59, memory 0.65, text 1.39, algorithms 1.35, parallel 0.74.
* Fastest form of v1 (assembly kernels, hand-unrolled loops) against the fastest well known form in Rust: **1.83**, 37 losses, 4 ties, 5 wins.
* Losses, plain against plain: `format_float` 20.9, `popcount` 5.48, `sum_i64` 4.00, `softmax` 3.60, `minmax` 3.51, `saxpy` 2.78, `fib` 2.74, `filter_count` 2.62, `aos_sum` 2.40, `par_sum` 2.09, `matmul_f32` 2.07, `byte_count` 2.05, `vec3_transform` 2.05, `par_map` 1.93, `utf8_validate` 1.78, `particles` 1.65, `matvec_f32` 1.63, `sha256` 1.61, `vec_growth` 1.50, `sort_i64` 1.48, `sort_f64` 1.43, `nbody` 1.42, `json_scan` 1.31, `binary_search` 1.26, `stencil` 1.19, `dot_f32` 1.17, `dot_f64` 1.14, `base64` 1.14, `sum_f64` 1.14, `spectral_norm` 1.08, `gcd` 1.08, `histogram` 1.06, `mandelbrot` 1.03.
* Wins: `chan_ping` 0.13, `format_int` 0.23, `hash_map` 0.27, `binary_trees` 0.35, `linked_list` 0.58, `small_strings` 0.59, `chan_stream` 0.60, `parse_int` 0.64, `ray_sphere` 0.78, `word_count` 0.82. Ties: `matmul_f64` 1.02, `prefix_sum` 1.02, `collatz` 1.00.
* Most wins compare a tuned v1 form with a slow default of Rust: SipHash in `hash_map`, `malloc` in `binary_trees`, `linked_list` and `small_strings`, `write!` in `format_int`, parking in `std::sync::mpsc` for `chan_ping`. Against the fastest Rust form only 5 remain: `byte_count` 0.37, `format_int` 0.70, `hash_map` 0.84, `matvec_f32` 0.95, `sha256` 0.77.
* The library is where v1 is slowest: `i64_sort` is a heapsort (11.1 times `sort_unstable`), Vec3 operators cost 17.1 times the same formula on plain floats, the base64 package 30.2 times Rust, `Map<int, int>` 8.46 times a hand-written table.
* Three causes make 18 of the 33 losses: no vector code for integers and comparisons, no scalar types below 64 bits, index checks that a range fact would remove (section 4.1).
* Memory of a long run grows without bound: a `region` does not free strings, and a mutable struct made outside a region is never freed (section 6).
* The published "Rush beats Rust 11/11" is mostly folding: 6 of the 11 rows compare a closed form or a constant with a real loop, a seventh compares compile times (section 2).
* There is room above Rust: hand-written loops on the same data beat idiomatic Rust in nine array workloads out of nine, plain integer `prefix_sum` by 2.26 times, and SME2 outer products (this chip has them, LLVM never emits them by itself) multiply f32 matrices 8.43 times and a matrix by a vector 2.63 times faster than the best NEON forms (section 8).

## 2. Which existing comparisons are honest

| scenario | where | Rush executes | Rust executes | published | verdict |
| --- | --- | --- | --- | --- | --- |
| `sum/folded` | main.rs:420, RESULTS.md:62, THROUGHPUT.md:21 | reads a constant: the literal range pipeline is folded at compile time | a loop over 1,000,000 numbers | 512,744 times | **not comparable** |
| `par_sum` | main.rs:439, THROUGHPUT.md:24 | the same constant | the loop on 16 threads | 734,416 times | **not comparable** |
| `sum/fn d=3`, `d=251` | main.rs:428, THROUGHPUT.md:22-23 | closed form of an arithmetic progression, `src/compiler/periodic.inc` | the loop | 71,952 and 68,546 times | **not comparable** (other algorithm: a good optimisation, a wrong benchmark) |
| `fib/34` | main.rs:21, 453 | linear recurrence in a ring buffer, `src/compiler/recurrence.inc` | exponential recursion | 331,980 times | **not comparable** |
| `par_fib/34` | main.rs:22, 458 | below the spawn threshold every branch is the same linear recurrence | exponential recursion under `rayon::join` | 6.3 times | **not comparable** |
| `inc/1000` | main.rs:20, 450 | a constant behind the C ABI | a constant | 0.33 | measures only the C call; exempt from the gate |
| `inc/1000 x 20000` | main.rs:88-113 | fills an array with a constant | the same | 1.3 | a `memset` comparison |
| `FMA/CLI` | main.rs:330-372 | JIT start, compile, run | `rustc` compile, link, run | 67 times | toolchain latency, not execution speed; true and useful as that (section 7) |
| `dot/batch 1000x1000` | main.rs:116-143 | hand-written NEON kernel | scalar four-element dots | 1.8 | kernel against idiomatic source, not code generation |
| `dot/1M groups of 4` | main.rs:69-86, 474 | four products per call | the same grouping | 1.17 | fair, but another task than `dot/1M` |
| `dot/1M` | main.rs:53-67 | the same NEON sequence behind a call | the sequence inlined | 0.91 | **honest**, v1 loses or ties |
| `mpmc/100k` | main.rs:153-195 | own lock-free channel, 4 producers, 4 consumers | crossbeam, same shape | 1.2 to 3.9 | **honest**, but wall time with a very wide spread |

More about that harness: `make bench-rust-gate` lets `inc/1000` and `dot/1M` pass while Rush is up to twice as slow (`scenario_holds`, main.rs:258-268). The "11/11" of THROUGHPUT.md:9 exists only in the mode that replaced both losing rows by batched ones (THROUGHPUT.md:57-62); C ABI and embedded modes are 9/11.

Other sources:

* `bench/insn/*.r` (21 kernels, `make bench-insn`, Makefile:148-155): instructions retired with the start subtracted. Honest and stable, v1 only, no Rust counterpart.
* `docs/design/rush-performance.md`: says itself that it is historical; it measures an engine written in Rust (AST and bytecode, 9 to 1104 times slower than Rust) that no longer exists. Ignore.
* `optimization-report.md`: percentages without one measurement. Ignore.
* `docs/OPTIMIZATION.md`: v1 against v1. Causes 1.3 (line 52), 2.13 (line 205) and 3.10 (line 290) still hold. 3.4 and 3.6 are out of date: softmax has a 4-lane exponent (`src/kernels/matvec.S:1706`) and `f64_matmul` a 4x4 block in registers (`matvec.S:496-500`). Its section 5 (line 388) lists the missing coverage.
* `docs/audit/rush/*.csv`: v1 before and after a change, or ARM64 against x86-64 **under Rosetta**. No number for a real x86-64 processor exists anywhere, and none against Rust.

## 3. The suite

`S/bench-suite/`: `run.py`, `implementations.json`, `losses.json`, `rust/` (77 files), `v1/` (72 files), `v2/` (empty), `tools/`, `memory/` (the programs of section 6), `results/` (the samples of this report).

```
cd S/bench-suite
python3 run.py                          # everything, 90 s on a calm machine, 130 s at a load of 200
python3 run.py sort_i64 arrays          # workloads or groups by name
python3 run.py --show results/v1-*.json # the tables of this report from the saved samples
python3 run.py --gate v2                # every loss of v2 to rust or v1; exit code 1 if losses.json gives no reason
python3 run.py empty fib --impl rust,v1,v1jit
python3 tools/loops.py sum_i64.v1       # innermost loops of a built program as machine code
python3 tools/v1dis.py v1/fib.r calls   # one v1 function
python3 tools/per_unit.py results/v1-*.json
python3 tools/linear.py [v2]            # no program may do less work than it is asked for or keep growing
tools/floor.sh                          # section 8
```

* **Variants.** `<name>` is the plain form, what a good programmer writes first; `<name>_best` the fastest well known form (SIMD lanes, blocking, radix sort, processor instructions; in v1 a kernel of the runtime or unrolling by hand); `<name>_lib` the same work through v1's library or packages.
* **Opaque data.** Seed and sizes come from the command line: `std::env::args` in Rust, `io_arg(i)` in v1. `io_arg` is a call into the runtime, and v1 specialises functions by the types of arguments, never by values, so nothing can be folded. One element of the input changes in each repetition from the running checksum, so no compiler can hoist the repeated work. `tools/linear.py` proves it: in all 128 programs that take a number of repetitions (channels aside, they spin) the instructions grow in proportion to it. Constants in the source would be folded by v1 (naive `fib(34)` takes 45 ns); `fib` therefore counts its calls with `+ 1`, which the recurrence folder does not match.
* **Same work.** Both sides use the same generator (`x = x * 6364136223846793005 + 1442695040888963407`, bits 33 and up). Float data are whole numbers where possible, so any order of summation gives the same bits; `nbody`, `spectral_norm`, `ray_sphere` agree within 1e-9, `softmax` within 2e-5, `vec3_transform` within 1e-4 (f32 against f64). The runner checks every repetition, not only the first.
* **Metric.** Minimum and median of interleaved repetitions (3 to 9 a program, 2 s a workload) of user time, instructions retired, cycles elapsed and peak memory, from `/usr/bin/time -l`. **Ratios use the least cycles minus the cycles of an empty program of the same implementation.** Runs with a clock below 3 GHz were on an efficiency core and are dropped (12 % of all runs here; the others ran at 3.0 to 3.9 GHz). Median spread of cycles between repetitions 3.5 %. The scalar and array workloads repeated at a load of 138 gave ratios that differ by 1.6 % in the median and 16 % (`sum_f64`) at most from those at a load of 31; the parallel group is not that stable.
* **Third implementation.** Put `v2/<name>.<ext>` files in place and set `build` and `run` in `implementations.json`, or use `--set v2.ext=rs2 --set 'v2.build=CMD {src} -o {out}'`. A program gets `seed` and the arguments of `run.py --list` and prints one number. A new workload is a line in `WORKLOADS` (group, arguments, tolerance) and one file for each implementation. Tested with a differently optimised Rust in the role of v2; the gate then failed on a loss without a reason, as it should.

## 4. v1 against Rust

`v1/rust` compares the plain forms, `v1*/rust*` the fastest forms of each side. Above 1 v1 is slower. The reason is what the machine code shows.

| workload | group | v1/rust | v1\*/rust\* | why v1 is slower |
| --- | --- | --- | --- | --- |
| fib | scalar | 2.74 | 2.74 | a frame saves ten registers and passes results over the stack: 31 instructions; LLVM saves four and turns the second call into a loop |
| collatz | scalar | 1.00 | 1.00 |  |
| gcd | scalar | 1.08 | 1.98 | signed division behind a zero test, 8 instructions a step against 5; no count of trailing zeros for the binary algorithm of the best form |
| mandelbrot | scalar | 1.03 | 4.15 | the escape test is a jump over a jump; no vector type for the lanes of the best form |
| nbody | scalar | 1.42 | 1.42 | loops over five bodies are not unrolled and compare seven buffer lengths before each start: 791 instructions a step against 309 |
| spectral_norm | scalar | 1.08 | 2.15 | 13 instructions an element against 11, no square by multiply-add; no vector type for the paired divisions of the best form |
| popcount | scalar | 5.48 | 5.48 | no population count: 13 scalar instructions an element, LLVM counts 8 elements with 20 (cnt, udot, uadalp) |
| sum_i64 | arrays | 4.00 | 1.69 | integer loops are neither vectorised nor unrolled: one chain of additions, one element a cycle |
| sum_f64 | arrays | 1.14 | 1.80 | the loop is not unrolled: 2.47 cycles an element where the chain of additions needs 2.0; no vector type for the best form |
| dot_f64 | arrays | 1.14 | 1.55 | as sum_f64 |
| dot_f32 | arrays | 1.17 | 2.34 | as sum_f64, and both factors are converted to f64; the kernel f32_dot has two running sums against eight in the best form |
| saxpy | arrays | 2.78 | 0.98 | f32 arithmetic is done in f64: two lanes and three conversions, 17 instructions for 4 elements against 16 for 16 |
| prefix_sum | arrays | 1.02 | 1.02 |  |
| stencil | arrays | 1.19 | 1.19 | two vectors a round against four, one load per operand instead of pairs |
| minmax | arrays | 3.51 | 3.51 | two selects an element, integer comparisons are never vectorised |
| histogram | arrays | 1.06 | 1.48 | two bounds checks an element although a byte cannot leave a table of 256 |
| filter_count | arrays | 2.62 | 2.62 | comparisons are never vectorised: 10 instructions an element against 2.5 |
| particles | structs | 1.65 | 1.85 | an array of mutable structs holds pointers, fields are read again after the stores, conditions take cset, cset, orr instead of fccmp |
| vec3_transform | structs | 2.05 | 2.05 | no f32 fields: a root and a division in f64 for one element, LLVM takes four elements of f32 at once |
| aos_sum | structs | 2.40 | 2.40 | arrays of structs get no loop without bounds checks: cmp, csel and add for every index, 12 instructions against 4.75 |
| ray_sphere | structs | 0.78 | 1.92 | no vector type for the lanes of the best form |
| binary_trees | memory | 0.35 | 2.52 | wins by its regions; the best forms are recursive calls and nothing else, see fib |
| vec_growth | memory | 1.50 | 1.50 | an allocation keeps the whole loop in the first pass: 72 instructions a value through x0 and the stack |
| linked_list | memory | 0.58 | 0.99 |  |
| small_strings | memory | 0.59 | 1.67 | wins by its regions; the best form is slower because loops with calls stay in the first pass and every string is formatted, copied and allocated |
| byte_count | text | 2.05 | 0.37 | no vector comparison: 7 instructions a byte |
| word_count | text | 0.82 | 1.11 | the best form hashes eight bytes at a time |
| parse_int | text | 0.64 | 1.43 | a bounds check a byte, conditions joined by && are all evaluated |
| format_int | text | 0.23 | 0.70 |  |
| format_float | text | 20.90 | 20.90 | io_shortest searches the precision with five rounds of snprintf and strtod: 4000 cycles a number against 200 |
| utf8_validate | text | 1.78 | 9.78 | one byte at a time, joined conditions are all evaluated; no shuffle of bytes for the best form |
| json_scan | text | 1.31 | 1.31 | white space takes four compares, four cset and three orr, LLVM shifts a bit mask |
| base64 | text | 1.14 | 5.08 | four bounds checks a group: the range of v >> 18 is not known; no table lookup instruction for the best form |
| sort_i64 | algorithms | 1.48 | 1.15 | bounds checks on the moving border of the partition, insertion sort instead of sorting networks for small parts |
| sort_f64 | algorithms | 1.43 | 1.05 | as sort_i64 |
| hash_map | algorithms | 0.27 | 0.84 |  |
| binary_search | algorithms | 1.26 | 2.10 | a bounds check a step, 10 instructions against 8, so fewer searches overlap; the best form interleaves eight searches |
| matmul_f32 | algorithms | 2.07 | 3.55 | as saxpy; the kernel f32_matmul loads and stores the output for every k instead of keeping a block in registers |
| matmul_f64 | algorithms | 1.02 | 1.87 | the loop keeps two vectors a round; the kernel keeps 8 running sums, too few for 4 multiply-adds a cycle with a latency of 3, and packs nothing |
| matvec_f32 | algorithms | 1.63 | 0.95 | as dot_f32 |
| softmax | algorithms | 3.60 | 1.07 | one call of exp in f64 an element from a loop of the first pass |
| sha256 | algorithms | 1.61 | 0.77 | no 32-bit integers: a word is doubled for every rotation and masked after every round |
| par_sum | parallel | 2.09 | 2.35 | as sum_i64 on every thread |
| par_map | parallel | 1.93 | 1.93 | the inner loop of eight steps is not unrolled and a logical shift needs a mask: 8.5 instructions a step against 2.75 |
| chan_ping | parallel | 0.13 | 2.19 | wins over the parking channel of std; the best form is one atomic slot for exactly two threads, a v1 channel takes a compare-and-swap and a sequence number at each end |
| chan_stream | parallel | 0.60 | 2.58 | wins over std; the best form knows its one sender and one receiver and publishes 64 messages at once, a v1 channel takes a compare-and-swap at each end for every message |
| **mean of scalar** |  | **1.59** | **2.33** |  |
| **mean of arrays** |  | **1.70** | **1.68** |  |
| **mean of structs** |  | **1.59** | **2.05** |  |
| **mean of memory** |  | **0.65** | **1.58** |  |
| **mean of text** |  | **1.39** | **2.21** |  |
| **mean of algorithms** |  | **1.35** | **1.31** |  |
| **mean of parallel** |  | **0.74** | **2.25** |  |
| **mean of all** |  | **1.32** | **1.83** |  |

Cycles for one unit of work with the start of the process taken off. These are the numbers v2 has to beat:

| workload | one unit | rust | rust best | v1 | v1 best | v1 lib |
| --- | --- | --- | --- | --- | --- | --- |
| fib | call | 1.84 |  | 5.04 |  |  |
| collatz | start value | 403 |  | 402 |  |  |
| gcd | pair | 233 | 126 | 251 |  |  |
| mandelbrot | iteration | 7.03 | 1.74 | 7.24 |  |  |
| nbody | step | 97.1 |  | 138 |  |  |
| spectral_norm | division | 2.5 | 1.26 | 2.7 |  |  |
| popcount | word | 0.409 |  | 2.24 |  |  |
| sum_i64 | element | 0.264 |  | 1.05 | 0.446 |  |
| sum_f64 | element | 2.16 | 0.206 | 2.46 | 0.371 |  |
| dot_f64 | element | 2.23 | 0.51 | 2.55 | 0.791 |  |
| dot_f32 | element | 2.17 | 0.192 | 2.53 | 0.45 |  |
| saxpy | element | 0.189 |  | 0.524 | 0.185 |  |
| prefix_sum | element | 1.01 |  | 1.03 |  |  |
| stencil | cell | 0.754 |  | 0.897 |  |  |
| minmax | element | 0.596 |  | 2.09 |  |  |
| histogram | byte | 1.38 | 0.762 | 1.46 | 1.13 |  |
| filter_count | element | 0.512 |  | 1.34 |  |  |
| particles | particle | 3.48 | 3.1 | 5.74 |  |  |
| vec3_transform | point | 2.46 |  | 5.05 |  |  |
| aos_sum | record | 0.746 |  | 1.79 |  |  |
| ray_sphere | test | 4.21 | 1.71 | 3.3 |  | 56.6 |
| binary_trees | node | 64 | 8.89 | 22.4 | 23.8 |  |
| vec_growth | value | 6.19 |  | 9.29 |  | 16.9 |
| linked_list | node | 60.1 | 8.27 | 34.9 | 8.23 |  |
| small_strings | string | 152 | 54 | 90.1 |  |  |
| byte_count | byte | 0.489 | 0.0871 | 1 | 0.0326 |  |
| word_count | word | 68.5 | 50.6 | 56.1 |  | 123 |
| parse_int | number | 43.1 | 19.3 | 27.6 |  |  |
| format_int | number | 67.7 | 22.4 | 15.6 |  |  |
| format_float | number | 193 |  | 4034 |  |  |
| utf8_validate | byte | 1.64 | 0.298 | 2.92 |  |  |
| json_scan | byte | 2.51 |  | 3.28 |  |  |
| base64 | byte | 1.19 | 0.268 | 1.36 |  | 35.9 |
| sort_i64 | key | 48.3 | 27.3 | 71.5 | 31.3 | 533 |
| sort_f64 | key | 58.4 | 36.7 | 83.5 | 38.5 |  |
| hash_map | operation | 44 | 14.3 | 12.1 |  | 102 |
| binary_search | query | 60.4 | 36.2 | 76.1 |  | 183 |
| matmul_f32 | product | 0.258 | 0.0725 | 0.535 | 0.257 |  |
| matmul_f64 | product | 0.504 | 0.169 | 0.516 | 0.315 |  |
| matvec_f32 | product | 1.49 | 0.228 | 2.43 | 0.217 |  |
| softmax | value | 4.93 | 2.42 | 17.8 | 2.59 |  |
| sha256 | byte | 9.34 | 1.78 | 15.1 | 1.36 | 19.8 |
| par_sum | element | 0.589 | 0.524 | 1.23 |  | 1.39 |
| par_map | round | 0.959 |  | 1.85 |  |  |
| chan_ping | round trip | 11957 | 688 | 1506 |  |  |
| chan_stream | message | 39.2 | 9.07 | 23.4 |  |  |

### 4.1 Causes, with the code

| cause | losses, v1/rust | mean |
| --- | --- | --- |
| integer elements, comparisons and reductions are never vectorised | `popcount` 5.48, `sum_i64` 4.00, `minmax` 3.51, `filter_count` 2.62, `par_sum` 2.09, `byte_count` 2.05 | 3.09 |
| no f32, u32 or narrower scalars: f32 is computed in f64, u32 is emulated in 64 bits | `saxpy` 2.78, `matmul_f32` 2.07, `vec3_transform` 2.05, `matvec_f32` 1.63, `sha256` 1.61, `dot_f32` 1.17 | 1.82 |
| bounds check or clamp although the index cannot leave the array | `aos_sum` 2.40, `sort_i64` 1.48, `sort_f64` 1.43, `binary_search` 1.26, `base64` 1.14, `histogram` 1.06 | 1.41 |
| chains and vector loops are not unrolled, small fixed loops neither | `par_map` 1.93, `nbody` 1.42, `stencil` 1.19, `dot_f64` 1.14, `sum_f64` 1.14 | 1.33 |
| joined conditions are all evaluated; arrays of mutable structs are arrays of pointers | `utf8_validate` 1.78, `particles` 1.65, `json_scan` 1.31 | 1.57 |
| a call or an allocation sends the whole loop to the first pass | `softmax` 3.60, `vec_growth` 1.50 | 2.32 |
| ten saved registers and no inlining | `fib` 2.74 | 2.74 |
| algorithm of the library | `format_float` 20.9 | 20.9 |
| one or two extra instructions in a short loop | `spectral_norm` 1.08, `gcd` 1.08, `mandelbrot` 1.03 | 1.06 |

**No vector code for integers, comparisons and reductions.** The loop compiler vectorises only element-by-element f64 and f32 arithmetic, two lanes at a time (`src/compiler/ir/versions.inc:8-13, 550`, `VECTOR_SHIFT` at line 20). `tools/loops.py sum_i64.v1` and `sum_i64.rust`:

```
v1, one element                       Rust, eight elements
ldr  x2, [x1, x23, lsl #3]            ldp q4, q5, [x8, #-0x20]
add  x22, x22, x2                     ldp q6, q7, [x8], #0x40
add  x23, x23, #1                     add.2d v0, v4, v0   (four of these)
cmp  x23, x0                          subs x10, x10, #8
b.lt                                  b.ne
```

Unrolling by hand to four running sums brings v1 from 1.05 to 0.446 cycles an element, so a factor of 2.36 is lost even without SIMD. `popcount` takes 13 scalar instructions a word, LLVM 20 for eight words (`cnt.16b`, `udot.4s`, `uadalp.2d`).

**f32 is computed in f64.** There is no f32 scalar and no f32 field. Even the vector loop of `saxpy` widens and narrows: `ldr d1; fcvtl v1.2d; ldr d2; fcvtl v2.2d; fmla.2d; fcvtn; str d31`, 17 instructions for 4 elements where LLVM needs 16 for 16. `vec3_transform` takes one `fsqrt` and one `fdiv` in f64 for each point; LLVM loads four points with `ld3.4s` and takes both for four lanes. `sha256` doubles every 32-bit word into 64 bits for a rotation and masks after each round.

**Checks that a range fact would remove.** Linear indices into buffers do get a loop without checks. Arrays of structs never do: `cmp x0, x24; csel x3, x24, x1, hi; add x3, x2, x3, lsl #6` stands in front of each record, 12 instructions a record against 4.75. A byte used as an index into 256 counters is checked twice, for the load and for the store. `v >> 18` of three bytes is not known to be below 64. The border of a partition moves inside the array, yet both accesses are checked.

**A strict chain of additions is not unrolled** (`sum_f64`, `dot_f64`, `dot_f32`). Same order of operations and same latency as LLVM, yet about 15 % slower. In isolation (`tools/chain.S`) `fadd` with one element an iteration takes 2.4 to 2.5 cycles an element, two 2.16, four 2.09, eight 2.03; the latency is 2. `nbody` keeps its loops over five bodies with seven length tests before each start: 791 instructions a step against 309.

**Joined conditions are all evaluated.** `a || b` in the loop compiler becomes `cset, cset, orr, cbz`; LLVM emits `fcmp, fccmp, b.gt` or one shift of a bit mask (white space in `json_scan`: 16 instructions against 8). An array of mutable structs is an array of pointers (`ldr x2, [x0, x24, lsl #3]` in front of each particle), and fields are loaded again after every store.

**A call, a region or an allocation sends the whole loop to the first pass** (`rush --io --disasm --check x.r | grep '^;'` tells; 29 of the 72 v1 programs have such a loop, in the `_best` files only the one around a kernel). There every operand travels through x0 and the stack. `vec_growth` executes 34 instructions for a rejected value and 47 for a kept one, LLVM 6 and 13; the constants of the generator are built again in every iteration:

```
mov x0, x23;  asr x0, x0, #33;  mov x12, x0;  mov x0, #0xffff;  movk x0, #0x7fff, lsl #16
mov x1, x12;  and x0, x1, x0;  stur x0, [x29, #-0x48];  ldur x0, [x29, #-0x48];  mov x12, x0 ...
```

**Calls.** A frame stores x29, x30 and x19 to x26 whatever the function uses (a contract of the runtime), moves arguments through x0 and pushes intermediate results: 31 instructions and 5.04 cycles a call of `fib` against 1.84. LLVM saves four registers and turns the second recursive call into a loop. Library functions are calls too: `dot3` of `use math` is 43 instructions, of which three calculate; a sphere test of 161 instructions, two `dot3` included, costs 56.6 cycles against 3.3 for the formula written out.

**Missing instructions.** No `cnt`, no `rbit`/`clz` (binary gcd: `gcd` best 1.98), no logical shift (`par_map`: `asr` and `and` where Rust has `eor x, x, x, lsr #33`), no byte shuffle (`utf8_validate` best 9.78, `base64` best 5.08), no lanes in the language (`mandelbrot` best 4.15, `spectral_norm` best 2.15, `ray_sphere` best 1.92).

**Library algorithm.** `io_shortest` searches the precision with about five rounds of `snprintf("%.*g")` and `strtod` (`src/runtime/file_io.S:527-588`): 4034 cycles a number against 193.

**Kernels against the best form in Rust.** `f32_matvec` 0.95, `f32_softmax` 1.07, `f32_axpy` 0.98 are level. `f32_matmul` 3.55: it loads and stores the output row for every k (`src/kernels/matvec.S:864-873`); a 4x16 block in registers with a packed strip of B, written in safe Rust without intrinsics, reaches 0.0725 cycles a product. `f64_matmul` 1.87: 8 running sums where 4 pipes with a latency of 3 need 12, and B is read down its columns unpacked. `f32_dot` 2.34: two running sums (`matvec.S:743-751`). Safe Rust with lanes is therefore ahead of three of v1's assembly kernels.

### 4.2 Why v1 wins where it wins

* **Regions**: 22.4 cycles a node for building, counting and freeing against 64 with `Box`; the same effect in `linked_list` and `small_strings`. An index arena in Rust (8.89) is faster still.
* **Integer text**: `u8_write_int` 15.6 cycles a number against 67.7 for `write!` and 22.4 for a two-digit table in Rust.
* **Channels**: about 0.4 microseconds a round trip against 4 (13.6 ms and 118 ms for 30,000 trips): v1 spins with growing pauses before it sleeps (`src/runtime/channels.inc`), `std::sync::mpsc` parks at once. Both are queues for any number of threads. Where each end belongs to one thread, one atomic slot takes 688 cycles a round trip against 1506, and a ring that publishes 64 messages at once 9.07 cycles a message against 23.4 in v1 and 39.2 in std.
* **Hash map**: only because the plain Rust program uses SipHash. With a multiplicative hash Rust is at 14.3 cycles an operation, the table written by hand in v1 at 12.1, v1's own `Map` at 102.
* **Host library**: SHA-256 through the operating system 1.36 cycles a byte, Rust with the processor instructions 1.78.

## 5. The price of v1's abstractions

The same work through the library, against the plain v1 form and plain Rust:

| workload | library, cycles a unit | plain v1 | plain Rust | library / plain v1 | library / Rust |
| --- | --- | --- | --- | --- | --- |
| ray_sphere | 56.6 | 3.3 | 4.21 | 17.1 | 13.4 |
| vec_growth | 16.9 | 9.29 | 6.19 | 1.81 | 2.72 |
| word_count | 123 | 56.1 | 68.5 | 2.19 | 1.79 |
| base64 | 35.9 | 1.36 | 1.19 | 26.4 | 30.2 |
| sort_i64 | 533 | 71.5 | 48.3 | 7.46 | 11.1 |
| hash_map | 102 | 12.1 | 44 | 8.46 | 2.32 |
| binary_search | 183 | 76.1 | 60.4 | 2.40 | 3.03 |
| sha256 | 19.8 | 15.1 | 9.34 | 1.31 | 2.12 |
| par_sum | 1.39 | 1.23 | 0.589 | 1.13 | 2.36 |

Causes: calls that are never inlined; structs passed as pointers to heap cells (`_rush_jit_struct_alloc` at seven places in `ray_sphere_lib`); probing over three arrays in `Map` (`std/collections/map.r:15`); a chain of unpredictable branches and a call per symbol in `packages/encoding/src/base64.r` (2.2 instructions a cycle); a midpoint of four dependent instructions and a varying number of steps in `i64_lower_bound` (`std/collections/sort.r:56`), so that consecutive searches do not overlap (1.6 instructions a cycle against 2.6); heapsort in `i64_sort` and `f64_sort` (`sort.r:22, 127`).

This matters more than the plain ratios: a program written by a model uses the library, so the library form is the speed users get.

## 6. Memory

Peak memory is part of every sample. Three shapes grow without bound (`memory/leak1.r` to `leak6.r`: `/usr/bin/time -l rush --io memory/leak1.r -- 1000000`; the numbers are of ahead-of-time programs, the JIT adds 0.4 MB):

| program | 100,000 rounds | 1,000,000 rounds | a round |
| --- | --- | --- | --- |
| `region { str_from_u8(b, 0, 16) }` in a loop | 4.3 MB | 31.8 MB | 32 bytes, never freed although made inside the region |
| a function with a local `struct P { x: int, y: int }`, called outside a region | 2.8 MB | 16.5 MB | 16 bytes; freed when the call stands in a `region` |
| `let o = a[i]; a[i] = P { ..o, y: r }` on a `readonly struct` of four fields | 7.4 MB | 62.4 MB | 64 bytes |
| a buffer inside a `region` | 1.3 MB | 1.3 MB | freed |
| `a[i] = P { x: r, y: 2 }` | 1.3 MB | 1.3 MB | no allocation |

Cause: struct cells ask for the scoped region (`src/runtime/jit_values.inc:26-40`), strings do not: `_rush_io_string` (`src/runtime/file_io.S:74`) allocates with `_rush_io_region_alloc` (`src/runtime/io_regions.inc:104`), which knows only the regions selected by hand and the arena of the whole program.

In the suite: `aos_sum` 23.4 MB against 1.3, `small_strings` 68.6 against 2.1, `word_count_lib` 73.2 against 1.7; all three double when the repetitions double, no Rust program does (`tools/linear.py`). A long-running server written this way runs out of memory. "No allocation" has to be a property the compiler proves or reports, not a hope.

## 7. Start, compile time, size

| | Rust | v1 |
| --- | --- | --- |
| start of an empty program | 5.6 M cycles | 6.2 M cycles, from source through the JIT about the same; an empty C program 4.7 M |
| compile one file of the suite | 143 to 153 ms, 435 M cycles | 0.4 to 0.6 ms on top of process start, about 1 M cycles (`--check`) |
| source to finished binary | the same | 48 ms, nearly all of it clang assembling and linking |
| speed of JIT code | | that of ahead-of-time code (`fib`, `sort_i64`, `hash_map` within 1 %) |
| binary of an empty program | 492,648 bytes | 694,568 bytes: the runtime archive carries the whole compiler (`.Lcur_tok`, `.Lpeek_kind` in `tools/loops.py sum_i64.v1 --functions`) |

The compiler is roughly 300 times faster than rustc. That is v1's largest advantage and the one an agent loop feels most.

## 8. What the core allows

`tools/floor.c` runs loops written by hand on the same sizes and checks their results against the plain loop (`tools/floor.sh`; the table has the least of several runs, `results/floor.txt`). Cycles an element:

| workload | v1 | Rust | Rust best | floor | what the fastest loop does |
| --- | --- | --- | --- | --- | --- |
| sum_i64 | 1.05 | 0.264 | | **0.17** | twelve running sums: three loads a cycle are the limit. LLVM keeps four sums, and `add.2d` has a latency of 2 |
| sum_f64 | 2.46 | 2.16 | 0.206 | **0.174** | the same; only legal where the language calls the sum unordered |
| dot_f64 | 2.55 | 2.23 | 0.51 | **0.525** | the same with `fmla`; the two arrays (160 KB) do not fit into the first cache of 128 KB, so loads from the second one decide; with half the elements 0.338 |
| dot_f32 | 2.53 | 2.17 | 0.192 | **0.173** | the same |
| prefix_sum | 1.03 | 1.01 | | **0.447** | adds four elements first, the running sum enters each output once. LLVM turns this source back into one chain, so Rust cannot even ask for it |
| minmax | 2.09 | 0.596 | | **0.524** | two compares and two selects for two elements, eight pairs of running values |
| filter_count | 1.34 | 0.512 | | **0.376** | a subtraction and one unsigned comparison instead of two comparisons |
| popcount | 2.24 | 0.409 | | **0.263** | counts stay in bytes for 31 rounds before they are widened |
| byte_count | 1 | 0.489 | 0.0871 | **0.0316** | compare masks subtracted as bytes; v1's kernel is there already (0.0326) |
| matmul_f32, a product | 0.535 | 0.258 | 0.0725 | **0.0086** | SME2 outer products in four tiles, packing included, one thread; NEON cannot go below 0.0625 |
| matvec_f32, a product | 2.43 | 1.49 | 0.228 | **0.0864** | SME2: 64 products an instruction, the sums of 16 rows stay in ZA. The NEON forms wait for loads from the second cache (the matrix has 1 MB) |

`sysctl hw.optional.arm` reports FEAT_SME2, F32F32, I8I32 with 64-byte vectors on this chip: documented Arm instructions, no private AMX needed. An i8 outer product does four times the products of an f32 one, which is what quantised models need. Most NEON instructions are illegal in streaming mode and SVE exists only there (code built with `-march=armv9-a` stops with SIGILL on this chip), so a kernel has to be entered and left as a whole.

Pipes, measured with `tools/peak.S`: vector `fmla` and `fadd` 4 a cycle; latency of `fadd` 2, of `fmadd` 3; `fdiv` 1 a cycle in .2d and in scalar form; `fsqrt.2d` one in 2 cycles; 3 loads of 16 bytes a cycle.

Only ties are possible where one dependent chain decides and nothing can be reordered: `collatz` (both compilers emit the same seven instructions), the strictly ordered `sum_f64`, `dot_f64`, `dot_f32` (latency 2 to 3 an element, unless the language lets the sum be unordered), the best form of `linked_list`, and the NEON forms of `matvec_f32` and `saxpy` (limited by loads and stores). The gate needs the reason "same dependency chain" for them.

## 9. Traps

Writing v1 programs (each checked with `rush -e`):

* `x & 1 == 0` is `x & (1 == 0)`. A loop on it never ends.
* Strings are raw: `len("a\n")` is 3. There is no way to write a quote or a line break in a literal.
* `>>` is arithmetic, shift counts wrap at 64 (`1 << 65` is 2), overflow wraps silently.
* Reads outside a buffer give 0, writes are dropped. Wrong indices look like wrong data, not like an error.
* The printed value of a float has six digits (`0.1 + 0.2` prints 0.3); scale to an integer to compare.
* `s = s + a * b` is fused, `s += a * b` is not: other rounding, longer latency.
* `par_chunks_mut` with fewer than 256 chunks runs on one thread, silently, however large a chunk is: the threshold counts chunks (`src/runtime/parallel_ranges.inc:64`). One chunk a thread, the natural call, is serial.
* `RUSH_THREADS=1` and `--threads 1` give two workers (`src/runtime/worker_pool.inc:120-123`). `chan(1)` holds two values.
* `for x in buf` costs 14 instructions an element, the indexed loop 5, `buf_iter(a) | sum()` 9.
* The move checker refuses `n.next = head; head = n` in a loop; two helper functions do the same thing legally (`v1/linked_list.r`).
* A constant argument at the top level is folded. A benchmark that does not take its data from `io_arg` measures nothing.
* JIT programs get arguments only after `--`: `rush --io file.r -- 1 2`.

Measuring on this machine:

* Wall time is worthless at a load of 20 to 200. Use cycles. For the parallel group even cycles vary by 20 % and more: read several runs.
* A run may land on an efficiency core: other cycle counts, half the clock. Drop runs below 3 GHz.
* `/usr/bin/time` rounds user time to 10 ms; the runner reads the same counter from `getrusage`.
* A process start costs 5 to 6 M cycles, 1 to 2 % of a run. It is subtracted; a shorter workload should be made longer, not corrected more.
* LLVM needs coaxing for the best forms: `matvec_f32_best` and `par_sum_best` stayed scalar in their first versions and had to be rewritten. The same will hold for v2's own best forms: always read the loop with `tools/loops.py`.
* Two arrays at a distance of 2, 4 or 8 MB, give or take their size, slow a dot product down from 0.174 to as much as 0.302 cycles an element although both fit into the first cache (`tools/distance.c`, the same in every run). An allocator that hands out large buffers at multiples of 2 MB, the natural choice for tensors in unified memory, builds this in: shift consecutive buffers by more than their share of the first cache.
* A clever source can be undone by the compiler: LLVM reassociates integer additions back into one chain (`prefix_sum` in `tools/floor.c` needs a barrier).

## 10. For the second generation

Keep: the speed of the compiler and one code generator for JIT and ahead-of-time code; regions; the kernels that are level (matvec, softmax, axpy, byte count), the integer writer; spinning channels; two versions of a loop with one range test in front; instruction counts as a regression test.

Drop: the first pass as a second code generator; the fixed ten-register frame; f32 computed in f64; pointer arrays for mutable structs; heapsort; `io_shortest` over `snprintf`; the compiler inside every binary; silent out-of-range accesses; the old comparison table and its exempted rows.

Change, in the order of what it buys in this suite:

1. One backend for all code, with inlining across the library before loops are compiled: the causes of `fib`, `vec_growth`, `softmax`, `small_strings`, and all of section 5 (up to 17.1 times).
2. Real f32, u8, u32, u64 with their own vector widths, and vector code for integer reductions, comparisons and selects: `sum_i64`, `minmax`, `filter_count`, `popcount`, `byte_count`, `saxpy`, `matmul_f32`, `vec3_transform`, `sha256`, 2 to 5 times each.
3. `sum`, `dot`, `min`, `max`, `scan`, `count` defined as unordered operations of the language. With twelve running values they beat idiomatic Rust everywhere: `sum_f64` 12.4 times, `dot_f32` 12.5 times, `prefix_sum` 2.26 times, without special code by the user.
4. Range facts (proofs) that remove index checks: index types, `u8` into `[T; 256]`, refinement after a comparison, one check before the loop for arrays of structs as well.
5. Unroll strict chains by at least 4; `ccmp` for joined conditions; `madd`, `ldp`, shifted operands.
6. Population count, count of zeros, rotation, logical shift, byte shuffle and table lookup as operations of the language with a portable meaning.
7. Library at the level of the best form: pattern-defeating or radix sort, one flat table with control bytes, a Ryu-class float writer, UTF-8 by blocks. `run.py` compares `_lib` as well.
8. A channel whose two ends have one owner each compiled to the ring without compare-and-swap; a parallel grain chosen by cost, not by the number of items.
9. Matrix kernels on SME2 (packed outer products for matrix by matrix, multi-vector `fmla` into ZA for matrix by vector), NEON with 12 or more running sums as the portable form; then Metal, which this suite does not measure.

Bars for v2, checkable with `run.py --gate v2` and `tools/linear.py v2`: the plain form below plain Rust in every row except the ties named in section 8; the fastest form at or below Rust's fastest; the library form within 10 % of the plain form; peak memory independent of the number of repetitions; start below 5 M cycles; compile below 5 ms a file.

Not covered yet and needed for the stated goals: quantised matrix products (v1 has `q8_0` and `q4_0` kernels), attention with a key-value cache, tokeniser merges, transform and culling of meshes, BVH traversal, GPU round trips over unified memory, and any real x86-64 machine.

## Appendix: every program

| workload | program | runs | user ms | median | wall ms | instr M | median | cycles M | median | IPC | peak MB | / rust |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| empty | rust | 90 | 1.2 | 1.7 | 5.2 | 13.7 | 13.9 | 5.6 | 7.7 | 2.44 | 1.2 | 1.00 |
| empty | v1 | 90 | 1.3 | 1.8 | 5.1 | 15.7 | 16.0 | 6.2 | 8.4 | 2.52 | 1.3 | 1.11 |
| fib | rust | 6 | 62.0 | 66.8 | 70.4 | 1089.2 | 1089.9 | 238.4 | 248.5 | 4.57 | 1.2 | 1.00 |
| fib | v1 | 6 | 167.7 | 176.0 | 198.2 | 3116.2 | 3117.2 | 643.4 | 653.3 | 4.84 | 1.3 | 2.74 |
| collatz | rust | 9 | 74.3 | 77.7 | 92.1 | 647.9 | 648.8 | 287.7 | 291.3 | 2.25 | 1.2 | 1.00 |
| collatz | v1 | 9 | 74.0 | 80.1 | 92.4 | 650.8 | 651.9 | 287.3 | 293.7 | 2.27 | 1.3 | 1.00 |
| gcd | rust | 6 | 75.0 | 75.7 | 89.7 | 135.7 | 136.7 | 284.6 | 285.4 | 0.48 | 1.2 | 1.00 |
| gcd | rust best | 6 | 40.0 | 41.8 | 54.7 | 238.5 | 239.0 | 157.1 | 158.2 | 1.52 | 1.2 | 0.54 |
| gcd | v1 | 6 | 79.2 | 82.0 | 88.7 | 201.8 | 202.3 | 306.9 | 308.4 | 0.66 | 1.3 | 1.08 |
| mandelbrot | rust | 7 | 89.5 | 95.1 | 106.9 | 662.0 | 662.9 | 342.2 | 350.3 | 1.93 | 1.2 | 1.00 |
| mandelbrot | rust best | 7 | 23.0 | 23.8 | 30.6 | 329.6 | 330.1 | 89.1 | 91.4 | 3.70 | 1.2 | 0.25 |
| mandelbrot | v1 | 7 | 91.4 | 97.7 | 102.9 | 667.7 | 668.6 | 353.1 | 365.0 | 1.89 | 1.3 | 1.03 |
| nbody | rust | 8 | 77.0 | 81.5 | 82.6 | 941.0 | 941.7 | 296.8 | 302.7 | 3.17 | 1.2 | 1.00 |
| nbody | v1 | 8 | 107.8 | 123.1 | 114.6 | 2389.2 | 2390.5 | 419.4 | 448.6 | 5.70 | 1.3 | 1.42 |
| spectral_norm | rust | 8 | 74.4 | 78.1 | 82.9 | 1246.8 | 1247.4 | 286.0 | 286.7 | 4.36 | 1.3 | 1.00 |
| spectral_norm | rust best | 8 | 38.0 | 44.3 | 44.0 | 603.6 | 604.1 | 146.7 | 157.9 | 4.11 | 1.3 | 0.50 |
| spectral_norm | v1 | 8 | 81.6 | 84.5 | 89.7 | 1473.7 | 1474.2 | 309.1 | 310.0 | 4.77 | 1.3 | 1.08 |
| popcount | rust | 5 | 45.7 | 46.6 | 51.7 | 1039.1 | 1039.5 | 173.2 | 174.3 | 6.00 | 1.3 | 1.00 |
| popcount | v1 | 5 | 252.8 | 271.1 | 266.9 | 5344.9 | 5346.8 | 924.4 | 973.8 | 5.78 | 1.4 | 5.48 |
| sum_i64 | rust | 4 | 50.7 | 58.8 | 58.8 | 716.9 | 717.7 | 190.3 | 207.8 | 3.77 | 1.3 | 1.00 |
| sum_i64 | v1 | 4 | 201.4 | 204.6 | 224.2 | 3522.8 | 3524.0 | 744.2 | 747.5 | 4.73 | 1.4 | 4.00 |
| sum_i64 | v1 best | 4 | 85.6 | 94.1 | 92.9 | 2649.4 | 2651.3 | 318.5 | 339.2 | 8.32 | 1.4 | 1.69 |
| sum_f64 | rust | 7 | 69.4 | 70.3 | 78.3 | 254.8 | 255.4 | 264.8 | 266.2 | 0.96 | 1.3 | 1.00 |
| sum_f64 | rust best | 7 | 7.5 | 9.3 | 15.9 | 119.6 | 119.9 | 30.3 | 34.2 | 3.95 | 1.3 | 0.10 |
| sum_f64 | v1 | 7 | 79.5 | 81.0 | 91.5 | 617.4 | 618.1 | 301.0 | 301.9 | 2.05 | 1.4 | 1.14 |
| sum_f64 | v1 best | 3 | 12.5 | 13.4 | 20.0 | 423.2 | 423.5 | 50.7 | 51.9 | 8.34 | 1.4 | 0.17 |
| dot_f64 | rust | 6 | 70.2 | 77.3 | 94.3 | 345.0 | 346.1 | 272.7 | 278.5 | 1.27 | 1.4 | 1.00 |
| dot_f64 | rust best | 5 | 17.2 | 18.6 | 27.6 | 164.8 | 164.9 | 66.8 | 74.1 | 2.47 | 1.4 | 0.23 |
| dot_f64 | v1 | 6 | 81.6 | 85.4 | 90.7 | 857.6 | 858.4 | 311.9 | 312.8 | 2.75 | 1.5 | 1.14 |
| dot_f64 | v1 best | 6 | 25.5 | 27.2 | 39.2 | 543.9 | 544.4 | 101.1 | 105.0 | 5.38 | 1.5 | 0.36 |
| dot_f32 | rust | 5 | 86.6 | 89.8 | 102.0 | 371.3 | 371.9 | 331.5 | 335.4 | 1.12 | 1.4 | 1.00 |
| dot_f32 | rust best | 5 | 8.5 | 9.0 | 18.3 | 109.8 | 110.0 | 34.4 | 36.0 | 3.19 | 1.4 | 0.09 |
| dot_f32 | v1 | 5 | 104.3 | 106.2 | 127.0 | 1368.5 | 1369.2 | 386.1 | 389.3 | 3.54 | 1.4 | 1.17 |
| dot_f32 | v1 best | 5 | 18.7 | 19.7 | 28.0 | 167.2 | 167.5 | 73.7 | 76.6 | 2.27 | 1.4 | 0.21 |
| saxpy | rust | 6 | 49.7 | 54.1 | 58.3 | 1018.6 | 1019.2 | 194.2 | 205.3 | 5.25 | 1.3 | 1.00 |
| saxpy | v1 | 6 | 141.0 | 147.5 | 166.1 | 4279.6 | 4281.4 | 529.9 | 545.5 | 8.08 | 1.4 | 2.78 |
| saxpy | v1 best | 6 | 48.2 | 51.9 | 56.3 | 1149.6 | 1150.9 | 190.8 | 199.5 | 6.02 | 1.4 | 0.98 |
| prefix_sum | rust | 9 | 66.1 | 69.7 | 73.8 | 671.4 | 672.2 | 258.2 | 260.3 | 2.60 | 1.4 | 1.00 |
| prefix_sum | v1 | 9 | 68.3 | 73.4 | 77.0 | 1518.6 | 1519.6 | 262.8 | 271.3 | 5.78 | 1.5 | 1.02 |
| stencil | rust | 9 | 64.0 | 71.1 | 71.0 | 1505.2 | 1506.2 | 248.8 | 264.9 | 6.05 | 2.2 | 1.00 |
| stencil | v1 | 9 | 78.9 | 87.2 | 85.5 | 1849.7 | 1850.6 | 295.5 | 317.3 | 6.26 | 2.4 | 1.19 |
| minmax | rust | 6 | 57.2 | 63.5 | 66.6 | 891.2 | 892.3 | 214.4 | 221.0 | 4.16 | 1.3 | 1.00 |
| minmax | v1 | 6 | 191.7 | 206.2 | 200.2 | 2819.9 | 2821.5 | 739.2 | 749.0 | 3.81 | 1.4 | 3.51 |
| histogram | rust | 7 | 59.8 | 64.9 | 67.1 | 731.6 | 732.1 | 232.0 | 239.8 | 3.15 | 1.3 | 1.00 |
| histogram | rust best | 7 | 34.3 | 37.4 | 43.7 | 755.3 | 755.6 | 130.5 | 136.1 | 5.79 | 1.3 | 0.55 |
| histogram | v1 | 7 | 65.6 | 68.6 | 71.6 | 1819.2 | 1819.8 | 245.8 | 257.2 | 7.40 | 1.4 | 1.06 |
| histogram | v1 best | 7 | 49.3 | 53.8 | 57.1 | 1749.0 | 1749.5 | 190.6 | 198.2 | 9.17 | 1.4 | 0.81 |
| filter_count | rust | 8 | 53.5 | 60.8 | 61.7 | 1016.0 | 1016.7 | 210.4 | 220.7 | 4.83 | 1.3 | 1.00 |
| filter_count | v1 | 8 | 144.2 | 158.9 | 151.5 | 4019.8 | 4021.7 | 542.7 | 573.3 | 7.41 | 1.4 | 2.62 |
| particles | rust | 27 | 46.0 | 49.4 | 50.8 | 1166.2 | 1166.4 | 179.8 | 181.2 | 6.48 | 1.3 | 1.00 |
| particles | rust best | 27 | 40.8 | 43.7 | 45.5 | 1216.0 | 1216.2 | 160.5 | 161.8 | 7.58 | 1.3 | 0.89 |
| particles | v1 | 27 | 77.7 | 87.7 | 82.7 | 1969.7 | 1970.2 | 293.4 | 312.9 | 6.71 | 1.4 | 1.65 |
| vec3_transform | rust | 27 | 53.0 | 57.6 | 57.8 | 671.6 | 671.9 | 207.4 | 208.8 | 3.24 | 1.3 | 1.00 |
| vec3_transform | v1 | 27 | 107.3 | 118.0 | 111.9 | 2480.8 | 2481.2 | 419.7 | 421.9 | 5.91 | 2.1 | 2.05 |
| aos_sum | rust | 27 | 52.8 | 57.4 | 57.3 | 1303.0 | 1303.2 | 207.1 | 208.8 | 6.29 | 1.3 | 1.00 |
| aos_sum | v1 | 27 | 123.7 | 132.1 | 130.3 | 3307.9 | 3308.7 | 489.7 | 493.3 | 6.75 | 23.4 | 2.40 |
| ray_sphere | rust | 9 | 59.8 | 63.9 | 65.2 | 1221.9 | 1222.1 | 233.2 | 234.7 | 5.24 | 1.2 | 1.00 |
| ray_sphere | rust best | 9 | 25.1 | 27.0 | 30.1 | 467.0 | 467.1 | 98.3 | 99.9 | 4.75 | 1.2 | 0.41 |
| ray_sphere | v1 | 9 | 47.2 | 49.6 | 51.2 | 1236.3 | 1236.4 | 184.7 | 187.2 | 6.69 | 1.3 | 0.78 |
| ray_sphere | v1 lib | 6 | 793.3 | 856.4 | 809.1 | 16056.8 | 16062.0 | 3066.0 | 3085.5 | 5.24 | 2.1 | 13.44 |
| binary_trees | rust | 19 | 122.9 | 131.7 | 128.8 | 2875.0 | 2876.0 | 477.6 | 486.4 | 6.02 | 1.8 | 1.00 |
| binary_trees | rust best | 16 | 18.0 | 19.5 | 22.8 | 305.2 | 305.6 | 71.2 | 73.3 | 4.29 | 1.5 | 0.14 |
| binary_trees | v1 | 18 | 43.6 | 47.3 | 49.2 | 967.3 | 967.6 | 171.7 | 177.0 | 5.63 | 1.8 | 0.35 |
| binary_trees | v1 best | 18 | 46.6 | 50.6 | 51.5 | 956.2 | 956.6 | 181.4 | 184.7 | 5.27 | 1.8 | 0.37 |
| vec_growth | rust | 14 | 50.4 | 51.9 | 56.3 | 394.2 | 395.0 | 191.3 | 197.6 | 2.06 | 1.8 | 1.00 |
| vec_growth | v1 | 14 | 72.9 | 78.7 | 80.4 | 1472.3 | 1473.2 | 284.9 | 291.8 | 5.17 | 2.6 | 1.50 |
| vec_growth | v1 lib | 16 | 130.6 | 146.3 | 138.1 | 2666.9 | 2668.7 | 511.8 | 527.0 | 5.21 | 2.9 | 2.72 |
| linked_list | rust | 25 | 79.0 | 90.2 | 84.9 | 1842.1 | 1843.3 | 305.9 | 319.0 | 6.02 | 1.4 | 1.00 |
| linked_list | rust best | 15 | 11.6 | 13.9 | 16.6 | 168.9 | 169.2 | 46.9 | 52.2 | 3.60 | 1.4 | 0.14 |
| linked_list | v1 | 22 | 46.3 | 51.9 | 50.8 | 886.2 | 887.1 | 180.6 | 186.4 | 4.91 | 1.5 | 0.58 |
| linked_list | v1 best | 23 | 11.8 | 13.2 | 16.2 | 181.0 | 181.3 | 47.4 | 49.9 | 3.82 | 1.5 | 0.14 |
| small_strings | rust | 24 | 87.6 | 99.2 | 92.1 | 1991.2 | 1992.0 | 339.5 | 346.7 | 5.87 | 2.1 | 1.00 |
| small_strings | rust best | 18 | 31.7 | 32.3 | 36.1 | 667.2 | 667.5 | 124.3 | 126.1 | 5.37 | 1.5 | 0.36 |
| small_strings | v1 | 17 | 48.9 | 50.1 | 57.5 | 1041.1 | 1043.3 | 204.4 | 209.7 | 5.09 | 68.6 | 0.59 |
| byte_count | rust | 17 | 64.2 | 72.9 | 69.3 | 1046.7 | 1047.2 | 250.2 | 255.3 | 4.18 | 1.3 | 1.00 |
| byte_count | rust best | 16 | 12.4 | 13.8 | 16.7 | 267.7 | 268.0 | 49.2 | 50.4 | 5.45 | 1.3 | 0.18 |
| byte_count | v1 | 18 | 130.3 | 152.3 | 135.4 | 3517.8 | 3518.8 | 508.5 | 516.9 | 6.92 | 1.4 | 2.05 |
| byte_count | v1 best | 18 | 5.6 | 6.6 | 10.1 | 113.1 | 113.3 | 22.6 | 23.7 | 5.01 | 1.4 | 0.07 |
| word_count | rust | 14 | 68.0 | 79.1 | 75.6 | 996.6 | 998.0 | 262.3 | 266.8 | 3.80 | 1.7 | 1.00 |
| word_count | rust best | 14 | 51.5 | 58.1 | 58.1 | 602.9 | 604.0 | 195.4 | 200.8 | 3.08 | 1.6 | 0.74 |
| word_count | v1 | 14 | 57.7 | 64.5 | 68.0 | 1228.7 | 1229.4 | 216.7 | 227.8 | 5.67 | 1.7 | 0.82 |
| word_count | v1 lib | 14 | 122.3 | 131.2 | 138.6 | 2164.3 | 2167.2 | 467.1 | 481.9 | 4.63 | 73.2 | 1.79 |
| parse_int | rust | 26 | 79.2 | 90.6 | 87.5 | 1390.7 | 1391.8 | 307.2 | 325.5 | 4.53 | 1.7 | 1.00 |
| parse_int | rust best | 26 | 37.6 | 42.1 | 42.8 | 633.4 | 634.1 | 140.6 | 151.8 | 4.51 | 1.7 | 0.45 |
| parse_int | v1 | 26 | 52.0 | 57.1 | 57.6 | 770.8 | 771.6 | 199.4 | 207.8 | 3.87 | 1.6 | 0.64 |
| format_int | rust | 15 | 177.1 | 182.8 | 184.3 | 2848.3 | 2849.7 | 682.6 | 706.4 | 4.17 | 1.6 | 1.00 |
| format_int | rust best | 15 | 58.5 | 62.6 | 63.1 | 1121.7 | 1122.2 | 229.6 | 237.9 | 4.89 | 1.7 | 0.33 |
| format_int | v1 | 15 | 41.8 | 47.3 | 46.3 | 819.8 | 820.6 | 162.5 | 181.9 | 5.04 | 1.6 | 0.23 |
| format_float | rust | 17 | 16.0 | 18.0 | 20.0 | 305.5 | 305.7 | 63.5 | 68.5 | 4.81 | 1.6 | 1.00 |
| format_float | v1 | 11 | 308.7 | 324.1 | 313.5 | 4621.3 | 4623.4 | 1216.3 | 1228.6 | 3.80 | 1.6 | 20.90 |
| utf8_validate | rust | 26 | 55.5 | 60.6 | 60.1 | 1068.7 | 1069.5 | 218.9 | 229.5 | 4.88 | 1.5 | 1.00 |
| utf8_validate | rust best | 26 | 11.1 | 11.9 | 15.0 | 190.0 | 190.2 | 44.5 | 47.0 | 4.27 | 1.5 | 0.18 |
| utf8_validate | v1 | 26 | 98.3 | 105.2 | 102.6 | 1701.9 | 1702.7 | 386.8 | 397.0 | 4.40 | 1.5 | 1.78 |
| json_scan | rust | 26 | 66.6 | 69.8 | 71.3 | 1401.7 | 1402.2 | 263.2 | 270.1 | 5.33 | 1.5 | 1.00 |
| json_scan | v1 | 26 | 88.5 | 97.6 | 95.7 | 2055.4 | 2056.0 | 342.4 | 378.1 | 6.00 | 1.5 | 1.31 |
| base64 | rust | 9 | 45.3 | 53.7 | 50.5 | 1387.1 | 1388.0 | 178.3 | 197.2 | 7.78 | 1.4 | 1.00 |
| base64 | rust best | 9 | 10.8 | 11.9 | 16.5 | 95.3 | 95.7 | 44.4 | 45.8 | 2.15 | 1.4 | 0.22 |
| base64 | v1 | 9 | 51.7 | 58.2 | 57.4 | 1873.4 | 1874.1 | 203.3 | 215.9 | 9.22 | 1.4 | 1.14 |
| base64 | v1 lib | 6 | 1353.8 | 1415.9 | 1365.1 | 11613.2 | 11624.1 | 5216.3 | 5250.2 | 2.23 | 1.4 | 30.17 |
| sort_i64 | rust | 9 | 51.2 | 54.7 | 57.9 | 656.0 | 657.3 | 198.7 | 205.3 | 3.30 | 8.9 | 1.00 |
| sort_i64 | rust best | 9 | 28.2 | 30.5 | 36.3 | 428.8 | 430.6 | 114.7 | 122.4 | 3.74 | 16.6 | 0.56 |
| sort_i64 | v1 | 12 | 76.6 | 80.7 | 83.8 | 1464.7 | 1466.0 | 292.3 | 299.0 | 5.01 | 9.0 | 1.48 |
| sort_i64 | v1 best | 10 | 32.8 | 36.4 | 42.0 | 747.2 | 750.1 | 131.3 | 135.0 | 5.69 | 16.7 | 0.65 |
| sort_i64 | v1 lib | 8 | 592.7 | 673.9 | 656.0 | 3279.0 | 3283.7 | 2140.0 | 2358.4 | 1.53 | 9.0 | 11.05 |
| sort_f64 | rust | 22 | 61.1 | 67.2 | 69.7 | 882.9 | 884.1 | 239.2 | 248.1 | 3.69 | 8.9 | 1.00 |
| sort_f64 | rust best | 21 | 38.1 | 40.3 | 46.4 | 457.9 | 460.6 | 152.6 | 156.6 | 3.00 | 24.3 | 0.63 |
| sort_f64 | v1 | 22 | 87.6 | 93.2 | 95.5 | 1480.8 | 1482.1 | 340.2 | 344.8 | 4.35 | 9.0 | 1.43 |
| sort_f64 | v1 best | 22 | 41.3 | 44.8 | 48.6 | 827.4 | 829.1 | 160.3 | 167.6 | 5.16 | 16.7 | 0.66 |
| hash_map | rust | 12 | 145.8 | 154.6 | 154.0 | 1547.9 | 1551.2 | 557.0 | 580.4 | 2.78 | 10.0 | 1.00 |
| hash_map | rust best | 10 | 46.9 | 52.6 | 54.5 | 486.5 | 487.3 | 185.2 | 191.9 | 2.63 | 5.5 | 0.33 |
| hash_map | v1 | 11 | 39.6 | 47.9 | 45.6 | 645.2 | 647.4 | 157.6 | 161.9 | 4.09 | 9.5 | 0.27 |
| hash_map | v1 lib | 11 | 336.1 | 367.6 | 361.2 | 3697.2 | 3700.6 | 1286.6 | 1355.6 | 2.87 | 19.2 | 2.32 |
| binary_search | rust | 16 | 55.0 | 59.3 | 62.6 | 540.3 | 541.0 | 216.9 | 223.1 | 2.49 | 2.0 | 1.00 |
| binary_search | rust best | 14 | 33.9 | 35.1 | 40.7 | 635.9 | 636.3 | 132.4 | 135.0 | 4.80 | 2.0 | 0.60 |
| binary_search | v1 | 16 | 70.2 | 76.7 | 75.1 | 696.5 | 697.6 | 272.6 | 283.9 | 2.56 | 2.1 | 1.26 |
| binary_search | v1 lib | 17 | 166.1 | 173.1 | 171.3 | 1039.5 | 1040.7 | 646.6 | 660.0 | 1.61 | 2.1 | 3.03 |
| matmul_f32 | rust | 19 | 51.2 | 54.9 | 59.0 | 815.6 | 816.4 | 200.5 | 204.6 | 4.07 | 2.0 | 1.00 |
| matmul_f32 | rust best | 16 | 15.1 | 16.3 | 19.6 | 351.3 | 351.7 | 60.3 | 62.5 | 5.83 | 2.0 | 0.28 |
| matmul_f32 | v1 | 22 | 111.4 | 120.0 | 119.3 | 3456.1 | 3456.9 | 410.2 | 438.4 | 8.42 | 2.1 | 2.07 |
| matmul_f32 | v1 best | 19 | 51.4 | 54.7 | 56.5 | 906.2 | 906.8 | 200.3 | 206.6 | 4.53 | 2.1 | 1.00 |
| matmul_f64 | rust | 27 | 56.0 | 60.7 | 64.5 | 878.4 | 879.4 | 217.2 | 226.4 | 4.04 | 2.8 | 1.00 |
| matmul_f64 | rust best | 20 | 19.0 | 21.4 | 24.9 | 481.7 | 482.1 | 76.4 | 80.9 | 6.31 | 2.8 | 0.33 |
| matmul_f64 | v1 | 27 | 58.0 | 63.9 | 65.3 | 1286.4 | 1287.4 | 222.7 | 233.7 | 5.78 | 2.9 | 1.02 |
| matmul_f64 | v1 best | 27 | 35.3 | 39.3 | 42.9 | 440.1 | 440.7 | 138.3 | 148.4 | 3.18 | 2.9 | 0.62 |
| matvec_f32 | rust | 26 | 71.8 | 79.9 | 79.7 | 458.1 | 459.0 | 279.4 | 289.7 | 1.64 | 2.2 | 1.00 |
| matvec_f32 | rust best | 24 | 11.7 | 13.5 | 17.5 | 156.1 | 156.5 | 47.4 | 50.7 | 3.30 | 2.2 | 0.15 |
| matvec_f32 | v1 | 26 | 116.7 | 121.6 | 124.3 | 1864.1 | 1865.6 | 451.9 | 456.3 | 4.12 | 2.3 | 1.63 |
| matvec_f32 | v1 best | 23 | 11.4 | 13.7 | 15.8 | 170.5 | 170.9 | 46.0 | 49.8 | 3.71 | 2.3 | 0.15 |
| softmax | rust | 19 | 49.0 | 54.0 | 56.2 | 1489.5 | 1490.2 | 187.5 | 198.5 | 7.94 | 1.2 | 1.00 |
| softmax | rust best | 16 | 24.2 | 26.9 | 31.8 | 359.3 | 359.6 | 95.0 | 98.9 | 3.78 | 1.2 | 0.49 |
| softmax | v1 | 20 | 172.2 | 185.0 | 180.5 | 3340.8 | 3342.0 | 660.8 | 686.8 | 5.06 | 1.3 | 3.60 |
| softmax | v1 best | 17 | 25.8 | 28.3 | 32.2 | 478.0 | 478.4 | 101.6 | 105.2 | 4.70 | 1.3 | 0.52 |
| sha256 | rust | 21 | 48.8 | 54.8 | 55.4 | 938.8 | 939.4 | 189.1 | 201.9 | 4.96 | 1.3 | 1.00 |
| sha256 | rust best | 20 | 10.1 | 10.9 | 15.1 | 132.6 | 133.1 | 40.5 | 42.9 | 3.27 | 1.3 | 0.19 |
| sha256 | v1 | 20 | 77.5 | 83.2 | 85.0 | 1360.6 | 1361.2 | 302.2 | 310.7 | 4.50 | 1.3 | 1.61 |
| sha256 | v1 best | 21 | 8.4 | 9.4 | 12.5 | 53.3 | 53.7 | 33.1 | 35.2 | 1.61 | 1.4 | 0.15 |
| sha256 | v1 lib | 21 | 102.4 | 107.2 | 109.6 | 2035.1 | 2036.5 | 395.1 | 405.8 | 5.15 | 1.7 | 2.12 |
| par_sum | rust | 5 | 111.4 | 127.1 | 62.4 | 961.1 | 965.0 | 476.5 | 530.6 | 2.02 | 32.1 | 1.00 |
| par_sum | rust best | 6 | 109.2 | 134.3 | 54.0 | 881.2 | 889.4 | 424.7 | 473.7 | 2.07 | 32.0 | 0.89 |
| par_sum | v1 | 10 | 300.1 | 318.4 | 92.4 | 4160.4 | 4186.3 | 992.0 | 1067.7 | 4.19 | 32.3 | 2.09 |
| par_sum | v1 lib | 8 | 303.6 | 395.1 | 84.5 | 7373.8 | 7462.2 | 1115.7 | 1345.5 | 6.61 | 32.3 | 2.36 |
| par_map | rust | 12 | 137.9 | 152.2 | 52.6 | 1464.2 | 1467.6 | 542.9 | 579.5 | 2.70 | 9.1 | 1.00 |
| par_map | v1 | 15 | 282.2 | 320.1 | 74.7 | 4768.1 | 4827.1 | 1042.3 | 1110.5 | 4.57 | 9.4 | 1.93 |
| chan_ping | rust | 12 | 17.5 | 21.0 | 113.8 | 860.6 | 869.2 | 364.3 | 429.6 | 2.36 | 1.3 | 1.00 |
| chan_ping | v1 | 16 | 12.7 | 13.5 | 11.7 | 29.3 | 32.4 | 51.4 | 59.7 | 0.57 | 1.8 | 0.13 |
| chan_ping | rust best | 14 | 6.3 | 7.0 | 8.0 | 17.1 | 18.4 | 26.2 | 29.8 | 0.65 | 1.2 | 0.06 |
| chan_stream | rust | 12 | 90.7 | 100.6 | 51.6 | 1209.4 | 1212.6 | 358.2 | 395.8 | 3.38 | 1.3 | 1.00 |
| chan_stream | v1 | 16 | 59.0 | 76.1 | 35.6 | 908.3 | 910.4 | 216.4 | 289.6 | 4.20 | 1.8 | 0.60 |
| chan_stream | rust best | 13 | 22.5 | 25.3 | 16.8 | 242.9 | 243.6 | 87.2 | 99.6 | 2.79 | 1.2 | 0.23 |
