# Rush v1: standard library, numeric, graphics and language-model packages

Scope: `std/*.r`, `std/collections/*.r`, `packages/{gfx,llm,rand}`, the float paths of `packages/json`, `src/kernels`, the parts of the runtime they call.
Tree: `<work>/v1` (read only). Work copy with every benchmark: `<work>/work-numlib/b` (called `$B` below).

## 0. How the numbers were taken

- Machine: Apple M4 Max (12P+4E), 128 GB, macOS 27.3, 22 Dec 2026 17:31-17:45. Other agents were running: one-minute load average 17 to 330 during the runs. So the primary metric is **P-core cycles and instructions per operation**, not wall time.
- Counter tool: `$B/prun.c` (`proc_pid_rusage` V6, minimum of 2-5 runs; cycles are scaled to the P-core share). The effective clock under this load was 3.3 to 3.9 GHz; times computed from cycles below use a nominal 4.4 GHz. Set-up and process start are removed by subtracting a run with repeat count 0 (or 1 where noted in the script). Wall-clock numbers (GFLOPS, ms per frame) are the minimum of 3-20 repetitions inside one process.
- Reference compilers: rustc 1.102.0-nightly `-O -C target-cpu=native -C codegen-units=1 -C panic=abort`, std only; Apple clang 21 `-O3`; Accelerate.
- Results are compared: every collections/string/sort row printed the same value in Rush and Rust (`eq=YES`) unless the row says otherwise.
- Reproduce: `cd $B; python3 bench1.py; python3 bench2.py; python3 bench3.py; python3 bench4.py; python3 bench5.py` (collections, maps, sorts and strings, linq and vectors, floats), `python3 ins.py` (kernels), `tens.py`, `alloc.py` (bytes per call), `samp.py`, `gfx2.py`, `dos.py`; single programs in `num/` and `gen/`; references `rb.rs`, `mm.rs`, `gfx.rs`, `acc.c`, `gemm.c`.
- JIT and AOT give the same code quality: `Vec.push` 110.0 instructions / 24.2 cycles in JIT, 109.6 / 23.6 in AOT.

### The five facts that decide the design

1. **Raw typed-buffer loops are at Rust parity, the library on top of them is not.** Summing an `i64_buf` costs 0.7-1.1 cycles per element (Rust 0.95-1.0). The same loop through `Vec.get` costs 8.7, through `v[i]` 8.1, through `v.iter()` 14.9. Reason: any method call throws the loop out of the SSA backend (`--disasm` prints `loop at 10:5 is left to the first pass: stopped at 10:31`), and the callee runs a full frame with ten saved registers (about 40 instructions for `Vec.get`).
2. **49% of the public functions allocate on every call** (305 of 620; another 20 only on growth), because structs, enum payloads, slices, iterators, closures and vector results are all heap or arena records, and nothing is freed before the enclosing `region` ends.
3. **The compute kernels are far below the machine.** One core: f32 matmul 32 GFLOPS in Rush, 84 in a packed NEON kernel, 1317 in a short SME2 kernel written for this report (`$B/gemm.c`), 1729 in Accelerate. No kernel uses SME, i8mm or BF16 (`grep -rn "smstart\|smmla\|bfmmla\|fmopa" src` is empty) although `--isa` reports `SME=1`.
4. **Kernels run on one thread unless the program happens to contain a task.** Without a `spawn`, `f32_matmul` 512 takes 8.3 ms at any `--threads`; with one unrelated `spawn {7}` before it, 0.84 ms at 16 threads.
5. **Errors are silent.** Missing keys, out-of-range reads, failed growth, bad kernel shapes and singular systems come back as a sentinel, `0`, `-1` or an empty buffer, with five different conventions; string literals do not process escapes (`len("\n") == 2`); float text loses precision everywhere except `io_shortest`.

## 1. API inventory

The complete list, one line per item with file and line, is **Appendix A** (694 items: 74 types, 620 functions). The allocation class is derived mechanically by `$B/inv.py` (direct allocating constructs, followed through the call graph) and spot-checked with the measured table below.

| module (`use`) | types | functions | no allocation | writes caller's argument, no allocation | allocates on growth only | allocates every call |
|---|---|---|---|---|---|---|
| collections | 20 | 185 | 46 | 34 | 20 | 85 |
| linq | 15 | 80 | 19 | 1 | 0 | 60 |
| result | 3 | 20 | 16 | 0 | 0 | 4 |
| json (std) | 1 | 22 | 2 | 0 | 0 | 20 |
| math (math.r, tensor.r, pipe.r) | 9 | 103 | 44 | 12 | 0 | 47 |
| gfx package | 11 | 62 | 12 | 11 | 0 | 39 |
| llm package | 10 | 64 | 16 | 24 | 0 | 24 |
| rand package | 5 | 84 | 10 | 48 | 0 | 26 |

Only `math`, `collections`, `json`, `result`, `linq` can be imported with `use` in a script; packages must first be bundled (`build/rush pkg --manifest-dir packages/llm bundle --emit-program out.r`). `docs/stdlib.json`, the machine-readable API, contains one module of the five (`math`).

Measured garbage and cost per call (`python3 alloc.py`; bytes are growth of the peak footprint divided by calls, so they include rounding to 16):

| call | bytes | instructions | cycles |
|---|---|---|---|
| `v = v + d` (Vec3 or Vec4) | 32 | 68 | 12.9 |
| `vec3(x,y,z)` | 32 | 83 | 16.6 |
| `transform_point3` | 64 | 281 | 51 |
| `compose3` | 208 | 1477 | 250 |
| `swap_axes(tensor)` (a view) | 144 | 846 | 136 |
| `buf[a..b]` (a view) | 64 | 214 | 35 |
| `Option.Some(x)` + `unwrap_or` | 16 | 95 | 15.9 |
| `Vec.iter()` + one `next` | 80 | 266 | 47 |
| `MapIter.next` (allocates a `MapEntry`) | 16 | 184 | 35 |
| `SyncMap.get_or` | 48 | 378 | 59 |
| `str_contains`, `str_starts_with`, `path_is_abs` on 35 bytes | 80 | 206-349 | 37-54 |
| `str_trim` | 80 | 597 | 95 |
| `vec_add` builder append | 54 | 165 | 33 |
| `vec_new(0)` / `map_new(0,0)` | 96 / 303 | 238 / 499 | 46 / 109 |
| `json_get_int` on a 17-byte document | 128 | 1129 | 166 |
| `str_parse_int` | 64 | 781 | 118 |

Builtin kernels (not in the appendix because they are compiler names, not library functions). All write into caller buffers and allocate nothing; all return `1`/`0`, `0` meaning "shape, type or aliasing rejected".

| builtin | source | threads | instr / cycles per element (1 thread) | note |
|---|---|---|---|---|
| `f64_matmul(a,b,out,m,k,n)` | matvec.S:307 | pool only | 1.01 / 0.31 per FMA (256³) | 4x4 NEON tile, no packing, no cache blocking |
| `f32_matmul` | matvec.S:782 | pool only | 1.18 / 0.25 per FMA | i-k-j axpy, reloads the output row for every k |
| `f32_matvec(w,x,out,rows,cols)` | matvec.S:902 | pool only | 0.82 / 0.23 | 4 rows, one accumulator each |
| `q8_0_matvec`, `q4_0_matvec` | matvec.S:1103 | pool only | 1.16 / 0.21, 1.23 / 0.27 | int8 widened to f32, no SDOT |
| `f32_dot(a,b)` | matvec.S:722 | no | 1.05 / 0.28 | 2 accumulators; returns 0.0 on bad arguments |
| `f32_axpy(dst,x,alpha)` | matvec.S:1952 | no | 1.17 / 0.19 | fine |
| `f32_softmax(x,out)` | matvec.S:1738 | no | 12.5 / 2.4 | 4-wide expf, f64 sum |
| `f32_swiglu(gate,up,out)` | matvec.S:1871 | no | 10.0 / 1.8 | same expf |
| `f32_rms_norm(x,w,eps,out)` | matvec.S:1551 | no | 2.3 / 0.62 | |
| `f32_rope(x,heads,head_dim,pos,base,neox)` | matvec.S:2008 | no | 6.0 / 0.87 | one libm sincos per pair per call, no table |
| `vec4_dot_many`, `vec4_dot4` | simd.S:225, 282 | no | | f64 |
| `f64_filter_gt`, `buf_gather`, `buf_gather2`, `buf_gather_join3`, `f64_scatter_add`, `u8_ht_lookup` | simd.S:813-1296 | no | | column-store helpers |
| `u8_find`, `u8_eq`, `u8_hash`, `str_hash`, `u8_crc32(c)` | simd.S:388-648 | no | find 1.1 / 0.27 per byte including the copy | NEON |
| `io_dot32(x)`, `io_doti8`, `io_tile8(x4)`, `io_matvec8`, `io_normalize32`, `io_top64`, `io_mask64`, `io_scatter32` | vectors.S, matvec.S, topk.S, bitmaps.S, scatter.S | no | | embedding search; the only SDOT users |
| `io_mtl_open/buffer/view_*/compile/run/dispatch_async/wait` | metal.S, metal_commands.inc | GPU | | shared (unified) buffers, see section 3 |

## 2. Collections, sort, linq, strings, formatting

### 2.1 Algorithms and layouts

- **Vec** `std/collections.r:12`: `{data: T[], len, cap, zero: T}`; struct elements are stored as pointers. Growth doubles from 4 (l.88-102) by allocating a new zero-filled array and copying; the old one is not freed. `push` on failure returns the unchanged length (l.112-120). `get`/`op_index` out of range return the `zero` sentinel (l.151, 197); `op_index_set` out of range is ignored (l.211).
- **Map** `std/collections/map.r:15`: three parallel arrays (`states: u8_buf`, `keys`, `vals`). Tag byte `128 + ((h>>7)&127)`, 0 empty, 2 tombstone. Triangular probing one byte at a time (l.200-201), no SIMD group probing; the comments at l.4 and l.7 still say "linear probing" and "1 occupied". Grows at 70% including tombstones (l.166); rehash recomputes every hash (l.136). `map_with_cap(n)` is table slots, not elements (l.54), so `map_with_cap(1000)` still rehashes at 717 entries. Three arrays mean up to three cache misses per hit.
- **Set** `set.r`: the same code without values, copy-pasted.
- **Hash**: `hash_i64` is one `crc32cx` with zero seed (`src/compiler/jit/builtins.inc`, `.Ls_hash_i64`), `str_hash` CRC32C over 8-byte words, 32 bits duplicated into 64 (`src/kernels/simd.S:7-41`). Unseeded and linear: see 2.4.
- **Deque** `deque.r`: power-of-two ring, minimum 8, `grow` linearises, no index access. **Heap** `heap.r`: binary min-heap with full swaps (push l.59-84, pop l.108-135), numbers only, no comparator, no heapify. **SyncMap** `sync_map.r`: one global mutex around `Map`, a closure per operation.
- **sort** `sort.r`: heapsort for `i64` (l.23) and `f64` (l.128) only. No comparator, no stable sort, no f32, no radix, no partial select. `f64_sort` with NaN has undefined order.
- **linq** `std/linq.r`: every operator is eager `Vec` to `Vec`; `order_by_*` is a bottom-up merge sort with key arrays (4 buffers plus the result); `group_by`, joins and `distinct` use `Map` plus chain arrays. The separate builtin pipelines (`buf_iter(b) | filter(..) | map(..) | sum()`) are fused and allocate nothing.
- **strings, format, path, csv, codecs, cli_url**: `str` has no byte access, so nearly every function starts with `u8_buf(len)` + `u8_write_str` (a full copy), even `path_is_abs` (`path.r:7-14`) which reads one byte. `str_replace`, `str_split*` call `u8_eq` at every position (`format.r:15-86`) instead of the NEON `u8_find`. `str_split_get(s, sep, i)` rescans from the start.
- **utf8** `utf8.r`: scalar decode and validation. **bytes** `bytes.r`: growable byte buffer, the only sane way to build text.
- **json** `std/json.r`: lookups copy the whole document and rescan, top-level keys only, no floats. A second, better JSON lives in `packages/json` (tape, streaming reader, writer).
- **Float text**: std has neither a formatter nor a parser. What exists: result printing with 6 decimals, `io_shortest` (binary search over `snprintf("%.*g")`/`strtod`, needs `--io`, `src/runtime/file_io.S:526-585`), and `packages/json` (9 decimals writer, 18-digit reader).

### 2.2 Measured against Rust std

Cycles per operation; "reason" is why v1 loses. Rust `HashMap` was measured with SipHash (std default) and with a multiplicative hasher (the fair target for v2).

| operation | Rush instr | Rush cycles | Rust cycles | Rush / Rust | reason |
|---|---|---|---|---|---|
| Vec push, growing, 1M ints | 110 | 24.2 | 7.0 | 3.4x | call per push, arguments spilled through the stack |
| Vec push, reserved | 104 | 21.2 | 5.3 | 4.0x | same |
| `array` store / `i64_buf` store | 10.1 / 9.5 | 6.1 / 5.6 | 4.6-5.1 | 1.3x / 1.1x | (generator is 4.0 of these cycles on both sides) |
| Vec sum by `get` / `v[i]` / iterator | 57 / 56 / 85 | 8.7 / 8.1 / 14.9 | 0.6-0.9 | 10x / 11x / 24x | no inlining, no vectorisation across the call |
| `i64_buf` sum | 5.0 | 0.7-1.1 | 0.95-1.0 | 0.75-1.07x | parity |
| Map insert, growing to 1M random ints | 466 | 200 | 158 Sip, 66 fast | 1.3x / 3.1x | rehash per key, 3 arrays, scalar probe |
| Map get hit, 1M entries | 167 | 113-118 | 130 Sip, 22-26 fast | 0.9x / 4.3-5.2x | up to 3 cache misses, call |
| Map get miss, 1M entries | 174 | 97-102 | 40 Sip, 10 fast | 2.4x / 10x | byte-at-a-time probe to an empty slot |
| Map get, 1000 entries | 165 | 21 | 25 Sip, 5.7 fast | 0.84x / 3.7x | call overhead |
| insert + remove churn | 219 | 45 | 62 Sip, 6.2 fast | 0.73x / 7.4x | tombstones force rehashes |
| Map str keys, 100k insert | 636 | 274 | 166 Sip | 1.65x | rehash hashes strings again |
| Map str keys, 100k get | 216 | 63 | 61 Sip, 23 fast | 1.03x / 2.8x | |
| Deque push_back + pop_front | 152 | 28.0 | 11.1 | 2.5x | two calls |
| Heap push + pop, 100k | 776 | 327 | 148 | 2.2x | swaps instead of moving a hole |
| SyncMap get (uncontended) | 402 | 61.5 | 34.2 (`Mutex<HashMap>`) | 1.8x | closure + `array(1)` per call |
| `i64_sort` 1M random | 801 | 531 | 44.1 (`sort_unstable`) | **12.0x** | heapsort; 160 ms against 13.9 ms |
| `f64_sort` 1M random | 803 | 659 | 55.1 (`total_cmp`) | **12.0x** | heapsort |
| `order_by_int` 1M random | 1187 | 392 | 48.2 (stable `sort`) | 8.1x | closure per key, generic calls |
| linq `where` + `select` + `sum_int` 1M | 182 | 51.6 | 10.4 (two `Vec`s) | 5.0x | 3 passes, closures by call |
| builtin fused pipeline, same work | 17.7 | 14.3 | 0.84 (iterator chain) | 17x | scalar, one mispredicted branch per element; Rust vectorises |
| `group_by` 1M into 100 groups | 528 | 246 | 43.7 | 5.6x | |
| `distinct` 1M over 65536 values | 184 | 61.5 | 41.4 | 1.5x | |
| `sum_int(vec)` | 58 | 8.2 | 0.8 | 10x | (different data, same length) |
| text building, 3 appends per item | 411 | 69.8 | 25.3 `write!`, 18.8 hand itoa | 2.8x / 3.7x | three calls with reserve checks |
| `t = t + x`, 2000 appends to 10 KB | 3361 | 1349 | | | quadratic, 9.5 MB of garbage per 10 KB string |
| integer to text, `u8_write_int` | 115 | 26.9 | 36.8 `core::fmt`, 31.3 table | **0.73x / 0.85x** | v1 wins |
| text to integer, `str_parse_int` | 781 | 118 | 53.8 | 2.2x | copies the string first |
| float to text, `io_shortest` | 15682 | 4047 | 195 | **21x** | up to 5 rounds of snprintf + strtod |
| float to text, JSON writer | 447 | 86.8 | 187 | 0.47x | **wrong**: 9 decimals, see 2.3 |
| text to float, JSON reader | 857 | 125 | 46.4 | 2.7x | and not correctly rounded, see 2.3 |
| UTF-8 validation, ASCII / Cyrillic, per byte | 11.0 / 39.8 | 1.79 / 5.1 | 0.22 / 1.33 | 8.2x / 3.8x | scalar |
| `str_split` to `Vec<str>`, per byte | 92.5 | 15.4 | 15.4 (to `Vec<String>`) | 1.0x | 10x the memory (38.6 against 3.9 MB) |
| `str_replace`, per byte | 147 | 24.1 | 1.43 | **16.8x** | position by position compare |
| `str_index_of`, 1 MB haystack, per byte | 1.09 | 0.27 | 0.18 | 1.5x | kernel is fine, but copies 1 MB per call |
| `str_split_get` over all parts | 206M / 767M / 3012M instr for 1k / 2k / 4k parts | | | quadratic | rescans from 0 |

### 2.3 Correctness defects found by running

1. **JSON floats are lossy.** `packages/json/src/writer.r:179-207` keeps 9 decimals. Of 20,000 random doubles per class written and read back: uniform in [0,1) **0** survive, about 1e-10 **0**, about 1e20 **0**, about 1e5 with full mantissa 1391 (7%), quarters 20,000. The reader (`core.r:370-530`, 18 digits then one division) is off for 7.5%, 11.5%, 39.6% and 10.2% of shortest strings in the same classes (`$B/gen/float_rt_*.r`).
2. **Result printing loses floats**: `1.0/3.0` prints `0.333333`, `0.00000012345` prints `0`, also in `--code-mode` JSON (`{"ok":true,"result":0}`). An agent that reads results this way silently gets wrong data.
3. **String literals are raw**: `len("\n")` is 2 and `"a\"b"` prints `a\"b` (`src/compiler/lexer/quoted.inc:1-4`). A real line break or tab character inside the quotes works, but a double quote cannot be written in a literal at all; the project's own tests go through a helper `tq` that swaps `'` for `"` (`tests/rush/group1_stdlib_checks.r:106`).
4. **`json_get_str` corrupts `\uXXXX`**: `{"a":"\u0041\u0416x"}` gives `u0041u0416x` (`std/json.r:478`, `else { out[k] = e }`). `json_get_int` on `1.5e3` returns `1`.
5. **`solve` rejects well-conditioned small systems**: the pivot threshold is the absolute value 1e-15 (`std/math.r:456`); `1e-20 * I` returns an empty buffer.
6. **Name collision**: `use collections` together with the `rand` package fails with E014, both define `rng_next_u64` and `rng_range` (`std/collections/random.r:49`, `packages/rand/src/prng.r`).
7. **Ambiguous absence**: `m.get(k)` returns the zero sentinel both for "missing" and for a stored zero; `v.get(5)` on an empty Vec returns the sentinel; `v[3] = 9` on an empty Vec does nothing.
8. **Ownership diagnostic misleads**: moving a `mut` buffer into a `readonly` field consumes the name, and the second use reports `E010 undefined identifier` (`P{a: one, b: one}`), not "moved".

### 2.4 Security

- **Hash flooding works.** CRC32C with a zero seed is linear, so colliding keys come from the kernel of a 32x64 bit matrix. `$B/dos.py` builds them from 16 constants: inserting 16,000 crafted `int` keys costs 980 M cycles against 9.0 M (whole process) for ordinary keys, growing 4x for every doubling (22, 68, 250, 980 M for 2k, 4k, 8k, 16k).
- **Ignored entropy failures** in `packages/rand/src/os.r:33, 50, 68, 86, 124, 148` (`let _rc = io_random(...)`): `rand_os_range`, `rand_os_below`, hex, URL-safe and alphanumeric tokens and `rng_from_os` would return zero-derived values if the call failed. `rand_os_u64/u32` (l.12, 21) and `csprng_from_os` (l.167) do assert.
- `rng_range` in `std/collections/random.r:72` has modulo bias; the package version does not.
- `CancelToken` and `PipeQueue` counters (`std/pipe.r`) are plain fields although the type is meant to be shared between tasks.
- Out-of-range buffer reads give 0 and writes are dropped: memory safe, but it turns logic errors into wrong results.

## 3. Tensor, matrix, vectors

- **Vec2/3/4** (`std/math.r`): readonly records of f64 passed by reference. `+ - *` are compiled inline (`src/compiler/vector_ops.inc`) but each operator calls the struct allocator. `p = p + v * k`: 152 instructions, 28.5 cycles and 64 bytes of garbage per step, Rust 11.5 cycles and none (2.5x); written with `add3(p, scale3(v,k))` 52 cycles (4.5x). No f32 vectors, no matrices for graphics (Mat3/Mat4), `length3` is two libm `hypot` calls (l.242).
- **Matrix** `{rows, cols, data: f64_buf}`: row-major f64 only, at most 33,554,432 elements (l.290). `transpose` uses 16x16 blocks (3.65 cycles per element, 0.95 ns), `solve` is scalar Gaussian elimination with partial pivoting (0.72 cycles per inner update at n=200).
- **Tensor** `std/tensor.r:16`: `{data: f64_buf, shape, stride: i64_buf, offset, count}`, f64 only, rank 1-8, at most 2^25 elements (256 MB), stride 0 rejected so no broadcasting. Every view allocates three objects (144 bytes, 136 cycles). There is **no arithmetic, no reduction, no f32/f16/bf16/i8, no device**. `tensor_iter(t) | sum()` revalidates and divides per element: 11.6 cycles per element against 2.6 for a plain f64 loop and 7.4 for `buf_iter`.
- Any kernel call that fails its shape check returns `0`; nothing forces the caller to look.

### 3.1 Matmul, 512x512 (minimum of 8-30 repetitions, load 17-25; identical sums 503316569)

| implementation | f32 ms | f32 GFLOPS | f64 ms | f64 GFLOPS |
|---|---|---|---|---|
| Rush, one thread | 8.33 | 32 | 10.8 | 25 |
| Rust, plain i-k-j loop | 8.48 | 32 | 17.0 | 16 |
| Rust, naive i-j-k | | | 143 | 1.9 |
| packed NEON, one core (`gemm.c`) | 3.19 | 84 | | |
| Rush, 16 threads, after a `spawn` | 0.84 | 319 | 1.41 | 190 |
| **short SME2 kernel, one core (`gemm.c`)** | **0.204** | **1317** | | |
| Accelerate, one thread | 0.155 | 1729 | 0.614 | 437 |
| Accelerate, default | 0.087 | 3072 | 0.317 | 847 |

1024x1024 f32: Rush 67.5 ms on one thread and 7.1 ms on 12; SME2 kernel 1.53 ms; Accelerate 1.30 ms (one thread) and 0.69 ms; naive Metal shader called from Rush over unified memory 5.4 ms (399 GFLOPS, same sum, `$B/gen/mtl.r`). f32 is not faster than f64 in v1 although the vectors are twice as wide.

`--threads 1` after a `spawn` still uses two workers (`.Ldw_clamp`, `src/runtime/worker_pool.inc:120-124`): 84 GFLOPS. The reason for the missing parallelism: `_rush_par_try_exec` runs inline when the task group is null or the pool was never started (`src/runtime/parallel_ranges.inc:246-264`), and a program without task constructs is executed with a null group (`src/compiler/jit/execution.inc:43-50`).

### 3.2 Other kernels, one thread (load 25-28)

| kernel | Rush | Accelerate | other reference |
|---|---|---|---|
| f32 dot, 1024 | 80 ns | 48 ns | 4-accumulator NEON 46 ns; Rust iterator sum 472 ns; Rust 16-lane 51 ns |
| f32 matvec, 4096x4096 | 1.28-1.40 ms | 0.47 ms | 4-accumulator NEON 0.99 ms; Rust plain 8.9 ms |
| softmax, 4096 | 0.65 ns per element | 0.49 (vDSP + vvexpf) | Rust scalar `exp` 1.27 |
| expf inside softmax/swiglu | 1.8-2.4 cycles per element | vvexpf 0.35 ns | |
| q8_0 matvec, 4096x4096 | 1.06-1.22 ms (15.7 GMAC/s) | | SDOT C reference 0.34-0.40 ms (45-49 GMAC/s) |
| q8_0 per weight, in cache | 0.21 cycles | | 0.066 cycles |
| `sin`, `exp` (libm calls) | 13.2, 10.4 cycles | | |

What is good here: the expf polynomial (Cody-Waite plus degree 6) is within 1.34x of Accelerate and 2x faster than scalar Rust; `f32_axpy`, `f32_rms_norm` and `f32_rope` are sound.

### 3.3 Unified memory today

`io_mtl_buffer` allocates shared storage and `io_mtl_view_i64/f64/u8` return zero-copy CPU views; an f32 view needs `u8_as_f32(io_mtl_view_u8(b), 0, n)`. Verified end to end by the GPU matmul above. A synchronous dispatch costs about 140 us under load (`tests/rush/native_metal_bench.r`), a first shader compile 140 ms. Limits in `metal.S`: 256 MB per buffer, 1 GB in total, 2048 slots, 31 bindings, main thread only. A 7 GB model cannot be placed there. There is no CUDA path and no abstraction over devices.

## 4. packages/llm: is there a full inference path?

No. Tokens cannot enter or leave (no tokenizer, no detokenizer), and the pieces between are at most one layer deep.

| stage | exists | state |
|---|---|---|
| model file | `gguf_parse` v2/v3, zero copy over `io_mmap`, bounds checked (`gguf.r:142-180`) | good base; tensor and key lookup by linear scan; metadata **arrays are not readable**, so the vocabulary inside the file is unreachable; no safetensors |
| tensor types | F32, F16, BF16, Q4_0, Q4_1, Q5_0, Q5_1, Q8_0, Q8_1 sizes (`gguf.r:271`) | kernels only for F32, Q8_0, Q4_0; no K-quants or IQ, which most published files use |
| tokenizer, chat template | no | |
| embedding lookup | f64 only (`llm.r:358`) | |
| matvec | `linear_q_f32` (`llm.r:741`), `QuantWeight` (`kv.r:634-650`) | works, 3.2x more cycles than SDOT |
| batched prefill (matmul) | `kv_prefill_into` is token by token (`kv.r:404`), f64 | prompt processing gets no GEMM speed |
| norm, activation, RoPE | f32 kernels, 4-wide | good; RoPE recomputes sin/cos on every call |
| KV cache | f64 with sliding window and sinks (`kv.r:38-400`), f32 append-only (`kv.r:558-632`) | f32 has no eviction, truncation or quantisation |
| attention | `kv_f32_attention_into` (`kv.r:592-627`) | about 807 instructions per head and position at head size 64 (a dot and an axpy of 64 floats need roughly 100) |
| whole layer | `transformer_layer_into` f64 (`kv.r:520`), `transformer_layer_f32_into` (`kv.r:673`) | llama-style only: no biases, no q/k norm, no MoE, no sliding attention |
| sampling | temperature, top-k, top-p, min-p, repetition penalty, greedy | see below; no grammar or JSON-schema constraint |
| generation loop, streaming, batching, GPU | no | |

Measured, one f32 layer with dim 2048, 32 heads, 8 KV heads, hidden 5632 (45.1 M weights), one thread, average over positions 0-255 (`$B/num/layer.r`):

| weights | instructions per layer and token | cycles | at 4.4 GHz |
|---|---|---|---|
| f32 | 40.2 M | 16.1 M | 3.7 ms |
| q8_0 | 56.0 M | 12.8 M | 2.9 ms |
| q4_0 | 58.9 M | 13.6 M | 3.1 ms |

Defects:

1. **RoPE layout is wrong for the model family it names.** `transformer_layer_f32_into` hard-codes the split-half (NeoX) form (`kv.r:684`, last argument 1). GGUF files with architecture `llama` store q/k permuted for the interleaved form, so real Llama or Mistral files would give wrong text; Qwen-style files are right. The only end-to-end test (`tests/rush/test_std.r:833-923`, called "oracle", architecture `llama`) checks that outputs are finite, not their values.
2. **"0 heap allocations" is false** (`kv.r:591`). Lines 612-613 create two slices per head and cached position, 64 bytes each: the process grew by 135 MB while decoding 256 tokens through one layer. For 32 layers and 2048 tokens that is about 275 GB unless the caller wraps every token in `region { }`.
3. **Sampling allocates and over-sorts.** With a 131,072-token vocabulary: top-k 40 costs 15 cycles per entry (2.0 M cycles, 0.45 ms), top-p without top-k 200, and plain softmax sampling (top_p = 1) 610 cycles per entry (80 M cycles, 18 ms per token) because it heap-sorts the vocabulary although no order is needed. Buffers of vocabulary size are allocated per call (`llm.r:753, 765, 863`). `sample_token` and `f32_sample_token` are 180-line copies of each other.
4. The f64 half of the package (attention, prefill, transformer) is a slow reference implementation with no path to real weights.

Speed bound for a Llama-3-8B q8_0 file (about 7.0 G weights per token): v1 kernels at 0.21-0.28 cycles per weight give roughly 2.2-3 tokens per second on one core at 4.4 GHz, the SDOT reference roughly 9; memory bandwidth allows far more, so kernels and threading, not the model size, limit v1.

## 5. packages/gfx

What exists: an RGBA8 straight-alpha canvas up to 8192x8192 with clear, line (Bresenham), rectangle, circle, PNG writing (stored, and Sub filter with fixed Huffman); a pinhole camera, ray and triangle intersection; quaternions and affine transforms; an indexed mesh, box generator, near and far clipping, flat Lambert shading, z-buffered software rasteriser. All f64, all on one thread, no GPU.

Rasteriser design (`packages/gfx/src/mesh.r:316-472`): every draw call rescans the whole mesh for finite positions and index range (`mesh_valid`, l.432), transforms points into a scratch buffer, then for each triangle allocates at least six `Vec3` (l.450, 461), shades, clips and projects; `raster3` visits every pixel of the bounding box, evaluates two f64 barycentrics, compares with an epsilon, and writes four separate bytes. No back-face culling, no top-left rule (pixels on a shared edge belong to both triangles), no tiles, no SIMD.

Measured at 1920x1080, one core; the last column but one is the same algorithm in plain Rust f64, the last a Rust f32 version that solves the row span and vectorises (`$B/gfx.rs`). For the two-triangle case the image hash is identical (971794).

| scene | Rush ms | triangles/s | pixels/s | Rush cycles per triangle | Rust same algorithm | Rust f32 spans |
|---|---|---|---|---|---|---|
| 2 triangles, 877,022 px | 9.38 | | 93.5 M | | 1.55 ms (6.0x) | 0.345 ms (27x) |
| 100,352 triangles, 8.8 px each | 57.0 | 1.76 M | 15.4 M | 2176 | 4.74 ms (**12.0x**) | 4.76 ms |
| 500,000 triangles, 1.8 px each | 342 | 1.46 M | 2.6 M | 1790 | 11.5 ms (**30x**) | 14.2 ms |

Garbage: 644 bytes per triangle and frame (64.6 MB per frame at 100k triangles, never released without a `region`). The project's target of 100k triangles at 60 fps (`docs/PLAN.md`) needs 16.6 ms; v1 takes 57.

2D per pixel (cycles): clear 0.25, opaque rectangle 0.55, circle 0.96, alpha rectangle 39.5, line 30.7, `put_pixel` 44.6 (revalidates and divides each time, `gfx2d.r:138-156`), PNG stored 7.3, PNG compressed 48.8 (78 KB for a blank 1080p frame, stored form 8.3 MB). `transform_points3_into` 2.9 per coordinate triple is good (scalar f64, no garbage).

Missing for a serious 3D library: window and input; GPU rendering (Metal is reachable only for compute); Mat4 and f32 types; vertex attributes (normals, UV, colour, tangents), textures, materials, lights beyond one; perspective-correct interpolation; back-face and frustum culling; top-left rule and MSAA; index and vertex buffers in GPU memory; scene graph, instancing, BVH and picking; glTF/OBJ/STL import; animation and skinning; shadows; linear colour and tone mapping; text; anti-aliased 2D paths; image decoding.

## 6. Verdict per module

| module | verdict | why |
|---|---|---|
| Vec | rewrite as the one buffer type | doubling growth is right; the sentinel `zero`, pointers to structs and out-of-line methods are not. Make `Vec<T>`, `i64_buf`, `f32_buf`, slices one layout `{ptr,len,cap}` with inline elements, and inline `push/get/set` in loops |
| Map | rewrite | keep tag bytes and power-of-two size; add 16-byte SIMD groups, interleaved key/value slots, stored or cheap rehash, per-process seed, a non-linear 64-bit mix, capacity in elements, `Option`-like result |
| Set | merge into Map | byte-for-byte copy of Map without values |
| Deque | keep algorithm, rewrite code | ring is right; add indexing and two contiguous slices |
| Heap | rewrite | comparator, 4-ary, hole instead of swaps, O(n) heapify; share it with top-k and the sampler |
| SyncMap | drop | a mutex around Map belongs to user code; if needed, a sharded map |
| builders `vec_add`, `map_put`, ... | drop | they copy the header on every step only to please the pipe syntax |
| sort | rewrite | heapsort loses 12x; use a branchless quicksort with SIMD small sorts, radix for integer and float keys, stable merge with caller scratch, select_nth, total order for NaN |
| linq | merge with pipelines | two systems do the same thing; keep the names, compile every chain to one fused loop, allocate only in terminal operators; `order_by + take(k)` must become top-k |
| Option / Result | keep the API, change the representation | 16 bytes of garbage per value; return in registers. Then use them everywhere instead of sentinels |
| strings, format, path, cli_url | rewrite | give `str` byte access and zero-copy substrings; most functions then need no memory. Use `u8_find` for split and replace |
| utf8, codecs, csv | keep semantics, vectorise | tables and rules are right, speed is scalar |
| bytes | merge into `Vec<u8>` | same thing |
| integer formatting | keep | faster than Rust |
| float text | new | one shortest formatter and one exact parser in the core, used by print, JSON and code mode |
| std/json.r | drop | keep `packages/json` (tape, reader, writer), fix its floats |
| random.r | drop | merge into `rand`; it is the biased duplicate |
| packages/rand | keep | right algorithms; make entropy failure fatal everywhere, vectorise ChaCha |
| bitset_ring | rewrite small | use popcount; drop the i64-only ring |
| math scalars | keep | thin libm calls; add vector versions of sin, cos, exp, log |
| Vec2/3/4 | redesign | value types in SIMD registers, f32 by default, plus Mat3/Mat4/Quat |
| Matrix | merge into Tensor | rank-2 case |
| Tensor | redesign | element type and rank in the type, shape and stride inline, borrow-checked views without allocation, broadcasting, fused elementwise expressions, a device tag with unified memory |
| matmul, matvec, dot kernels | rewrite | packed NEON, SME2 on Apple and Arm, AMX/AVX-512 on x86, Metal and CUDA behind one operation set |
| softmax, swiglu, rms_norm, axpy, expf | keep | close to Accelerate; widen, and cache RoPE tables |
| llm f64 path | keep only as test oracle | move out of the public API |
| llm f32 path, GGUF | keep structure, rewrite inner loops | bounds-checked zero-copy parsing and the block formats are right |
| sampler | rewrite | one generic function, partial selection, caller scratch, constrained decoding hook |
| gfx canvas, PNG | keep PNG, rewrite drawing | premultiplied linear colour, anti-aliased coverage |
| gfx mesh, rasteriser | rewrite | f32, structure of arrays, tiles, GPU first with the software path for tests |
| pipe.r | merge into channels and tasks | f64-only queue, non-atomic token |

### What the library needs from the language (derived from the measurements)

1. Aggregates by value: structs up to a few registers, `Option`, `Result`, slices, iterators and closures must not touch the allocator. This removes the garbage in rows 1 to 10 and `vec_add` of the measured table in section 1; byte access and zero-copy substrings on `str` remove four of the remaining five (all but `vec_new`/`map_new`).
2. Generic code inlined into the loop backend. Without it every container loses 3-24x however good the algorithm is.
3. A checked `noalloc` effect and a checked "region bounded" effect. v1 documents zero allocation in a function that allocates 64 bytes per head and position; only the compiler can keep such a promise.
4. Proof obligations with a cheap prover for index ranges and shapes: `matmul(a: [m,k], b: [k,n])` should be a compile error or a proven call, not a `0`. The same facts remove bounds checks in hot loops.
5. One failure model. v1 mixes `1/0`, `-1`, empty buffer, `.valid` field and empty string.
6. Kernel parallelism decided by the kernel's size, never by whether the program contains a task; `--threads 1` must mean one thread.
7. Real string escapes and interpolation, shortest round-trip floats in every output channel, first of all in code mode.

### Baseline to beat

v2 has to be under the smaller of the two numbers (cycles per operation unless a unit is given).

| test | v1 | Rust or best reference |
|---|---|---|
| Vec push growing / sum | 24.2 / 8.1 | 7.0 / 0.6-0.9 |
| int map insert / hit / miss at 1M | 200 / 113 / 97 | 66 / 22 / 10 (fast hasher) |
| str map insert / get at 100k | 274 / 63 | 166 / 23 |
| sort 1M int / float | 531 / 659 | 44 / 55 |
| filter + map + sum | 14.3 | 0.84 |
| int to text / text to int | 26.9 / 118 | 31.3 / 53.8 |
| float to text / text to float | 4047 (exact) / 125 (inexact) | 187 / 46 |
| UTF-8 check, ASCII per byte | 1.79 | 0.22 |
| replace per byte | 24.1 | 1.43 |
| Vec3 `p + v*k` | 28.5 | 11.5 (includes a store barrier) |
| f32 matmul 512 | 8.33 ms, 0.84 ms on 16 threads | 0.155 ms, 0.087 ms |
| f64 matmul 512 | 10.8 ms | 0.61 ms, 0.32 ms |
| f32 dot 1024 | 80 ns | 46 ns |
| q8_0 matvec per weight | 0.21 | 0.066 (SDOT) |
| sample, 131k vocabulary, no filter | 80 M | one pass, about 2.4 per entry (softmax cost) |
| 100k triangles at 1080p | 57 ms | 4.74 ms on one core |
| fill, pixels/s | 93.5 M | 2.5 G on one core |

### Not checked

Multi-threaded scaling of the quantised kernels is only indicative (load 77-88: q8_0 4096 0.24-0.39 ms at 8-12 threads). x86-64 was not measured; its float and quantised kernels are separate code. No real model file was available offline, so the RoPE statement rests on the GGUF convention and the code, not on generated text. `str_to_lower_ascii` has no valid Rust reference (the compiler removed the Rust loop); v1 costs 2.44 cycles per byte.

## Appendix A. Every public item, one line each

Allocation column: `none`; `none, writes argument` (caller's buffer or object is modified, no memory is requested); `growth only` (amortised); `allocates` with the first allocating constructs found. `ro` stands for `readonly`. Joins are also generated as `join_inner`, `join_left`, `join_right`, `join_group` on `JoinBuilder` (`comptime fn _gen_join_builder_op` in `std/linq.r`). Generated by `$B/inv.py` and `$B/invmd.py`.

#### std/collections.r

| line | item | allocation | what it does |
|---|---|---|---|
| 12 | struct `Vec<T> { data: T[], len: int, cap: int, zero: T }` | | Dynamic Array (`Vec<T>`) |
| 23 | `vec_new<T>(mut zero: T) -> Vec<T>` | allocates: array, Vec | Create Dynamic Array |
| 39 | `vec_with_cap<T>(cap: int, mut zero: T) -> Vec<T>` | allocates: array, Vec | Create Preallocated Dynamic Array |
| 57 | `Vec.len(self) -> int` | none | Returns the number of stored elements |
| 66 | `Vec.cap(self) -> int` | none | Returns the currently allocated buffer capacity |
| 75 | `Vec.is_empty(self) -> int` | none | Checks whether the vector contains zero elements |
| 88 | `Vec.reserve(mut self, need: int) -> int` | growth only: array | Ensures capacity for at least `need` elements, growing geometrically when needed |
| 112 | `Vec.push(mut self, mut val: T) -> int` | growth only: array | Appends `val` to the end of `self`, growing capacity if full |
| 132 | `Vec.pop(mut self) -> T` | none, writes argument | Removes and returns the last element of `self` |
| 151 | `Vec.get(self, i: int) -> T` | none | Reads the element at index `i` with bounds checking |
| 168 | `Vec.set(mut self, i: int, mut val: T) -> int` | none, writes argument | Overwrites the element at valid index `i` with `val` |
| 181 | `Vec.clear(mut self) -> int` | none, writes argument | Resets the vector length to `0` while keeping allocated capacity |
| 197 | `Vec.op_index(self, i: int) -> T` | none | Index-read operator (`vec[i]`) |
| 211 | `Vec.op_index_set(mut self, i: int, mut val: T) -> T` | none, writes argument | Index-write operator (`vec[i] = val`), ignoring out-of-bounds indices |
| 223 | `Vec.iter(self) -> VecIter<T>` | allocates: array, VecIter | Creates a forward iterator over elements of `self` |

#### std/collections/map.r

| line | item | allocation | what it does |
|---|---|---|---|
| 15 | struct `Map<K, V> { states: u8_buf, keys: K[], vals: V[], len: int, used: int, cap: int, zero_k: K, zero_v: V }` | | Open-Addressed Hash Map (`Map<K, V>`) |
| 36 | `map_new<K, V>(mut zero_k: K, mut zero_v: V) -> Map<K, V>` | allocates: array, buf, Map | Create Hash Map |
| 54 | `map_with_cap<K, V>(cap0: int, mut zero_k: K, mut zero_v: V) -> Map<K, V>` | allocates: array, buf, Map | Creates an empty `Map<K, V>` with power-of-two capacity at least `cap0` (minimum 8) |
| 93 | `Map.len(self) -> int` | none | Returns the number of live entries in `self` |
| 102 | `Map.is_empty(self) -> int` | none | Checks whether the map has no live entries |
| 115 | `Map.rehash(mut self, new_cap: int) -> int` | growth only: array, buf | Rehashes all live entries into a fresh table of capacity `new_cap` (clamped to `>= 8`) |
| 165 | `Map.insert(mut self, mut key: K, mut val: V) -> int` | growth only: array, buf | Inserts or updates `key -> val`, resizing at 70% load |
| 214 | `Map.contains(self, key: K) -> int` | none | Checks whether `key` exists in `self` |
| 239 | `Map.get_or(self, key: K, mut fallback: V) -> V` | none | Looks up `key`, returning `fallback` when absent |
| 266 | `Map.get(self, key: K) -> V` | none | Looks up `key`, returning `zero_v` sentinel when absent |
| 278 | `Map.remove(mut self, key: K) -> int` | none, writes argument | Removes `key` from `self` by marking its slot as a tombstone |
| 307 | `Map.clear(mut self) -> int` | none, writes argument | Clears all entries and tombstones while preserving table capacity |
| 321 | `Map.keys(self) -> K[]` | allocates: array | Collects all live keys into a newly allocated array |
| 342 | `Map.values(self) -> V[]` | allocates: array | Collects all live values into a newly allocated array |
| 367 | `Map.op_index(self, key: K) -> V` | none | Index-read operator (`map[key]`) |
| 380 | `Map.op_index_set(mut self, mut key: K, mut val: V) -> V` | allocates: array, buf | Index-write operator (`map[key] = val`), inserting or updating the entry |
| 392 | `Map.iter(self) -> MapIter<K, V>` | allocates: array, MapIter | Creates an iterator over live `(key, val)` entries in `self` |

#### std/collections/set.r

| line | item | allocation | what it does |
|---|---|---|---|
| 13 | struct `Set<T> { states: u8_buf, keys: T[], len: int, used: int, cap: int, zero: T }` | | Open-Addressed Hash Set (`Set<T>`) |
| 31 | `set_new<T>(mut zero: T) -> Set<T>` | allocates: array, buf, Set | Create Hash Set |
| 45 | `set_with_cap<T>(cap0: int, mut zero: T) -> Set<T>` | allocates: array, buf, Set | Creates an empty `Set<T>` with power-of-two capacity at least `cap0` (minimum 8) |
| 78 | `Set.len(self) -> int` | none | Returns the number of elements in `self` |
| 87 | `Set.is_empty(self) -> int` | none | Checks whether the set contains zero elements |
| 100 | `Set.rehash(mut self, new_cap: int) -> int` | growth only: array, buf | Rehashes all live elements into a fresh table of capacity `new_cap` (clamped to `>= 8`) |
| 145 | `Set.insert(mut self, mut key: T) -> int` | growth only: array, buf | Inserts `key` into `self`, resizing at 70% load |
| 190 | `Set.contains(self, key: T) -> int` | none | Checks whether `key` exists in `self` |
| 214 | `Set.remove(mut self, key: T) -> int` | none, writes argument | Removes `key` from `self` by marking its slot as a tombstone |
| 242 | `Set.clear(mut self) -> int` | none, writes argument | Clears all elements and tombstones while preserving table capacity |
| 256 | `Set.values(self) -> T[]` | allocates: array | Collects all elements of `self` into a newly allocated array |
| 277 | `Set.iter(self) -> SetIter<T>` | allocates: array, SetIter | Creates an iterator over all unique elements stored in `self` |

#### std/collections/deque.r

| line | item | allocation | what it does |
|---|---|---|---|
| 12 | struct `Deque<T> { data: T[], head: int, len: int, cap: int, zero: T }` | | Double-Ended Ring Queue (`Deque<T>`) |
| 23 | `deque_new<T>(mut zero: T) -> Deque<T>` | allocates: array, Deque | Create Double-Ended Queue |
| 38 | `Deque.len(self) -> int` | none | Returns the number of elements stored in `self` |
| 47 | `Deque.is_empty(self) -> int` | none | Checks whether the deque contains zero elements |
| 59 | `Deque.grow(mut self) -> int` | growth only: array | Doubles ring capacity while linearizing active elements from index `0` |
| 87 | `Deque.push_back(mut self, mut val: T) -> int` | growth only: array | Appends `val` to the back of `self` |
| 106 | `Deque.push_front(mut self, mut val: T) -> int` | growth only: array | Prepends `val` to the front of `self` |
| 127 | `Deque.pop_back(mut self) -> T` | none, writes argument | Removes and returns the back element of `self` |
| 146 | `Deque.pop_front(mut self) -> T` | none, writes argument | Removes and returns the front element of `self` |
| 162 | `Deque.front(self) -> T` | none | Returns the front element without removing it |
| 174 | `Deque.back(self) -> T` | none | Returns the back element without removing it |
| 187 | `Deque.clear(mut self) -> int` | none, writes argument | Removes all elements from `self` while preserving allocated capacity |
| 200 | `Deque.iter(self) -> DequeIter<T>` | allocates: array, DequeIter | Creates a forward iterator from front to back of `self` |
| 225 | struct `DequeIter<T> { data: readonly T[], head: int, pos: int, len: int, cap: int, zero: T }` | | Deque Iterator (`DequeIter<T>`) |
| 236 | `DequeIter.has_next(self) -> int` | none | Returns `1` if more elements remain in `self` |
| 248 | `DequeIter.next(mut self) -> T` | none, writes argument | Advances the cursor and returns the next element |

#### std/collections/heap.r

| line | item | allocation | what it does |
|---|---|---|---|
| 11 | struct `Heap<T> { data: T[], len: int, cap: int, zero: T }` | | Binary Min-Heap (`Heap<T>`) |
| 22 | `heap_new<T>(mut zero: T) -> Heap<T>` | allocates: array, Heap | Create Min-Heap |
| 37 | `Heap.len(self) -> int` | none | Returns the number of elements in `self` |
| 46 | `Heap.is_empty(self) -> int` | none | Checks whether the heap contains zero elements |
| 59 | `Heap.push(mut self, mut val: T) -> int` | growth only: array | Inserts `val` into `self` and restores min-heap ordering |
| 93 | `Heap.peek(self) -> T` | none | Returns the smallest element without removing it |
| 108 | `Heap.pop(mut self) -> T` | none, writes argument | Removes and returns the smallest element in `self` |
| 144 | `Heap.clear(mut self) -> int` | none, writes argument | Clears all elements from `self` while keeping allocated capacity |

#### std/collections/sync_map.r

| line | item | allocation | what it does |
|---|---|---|---|
| 9 | struct `SyncMap<K, V> { lock: Mutex<Map<K, V>>, zero_v: V }` | | Thread-Safe Hash Map (`SyncMap<K, V>`) |
| 21 | `sync_map_new<K, V>(mut zero_k: K, mut zero_v: V) -> SyncMap<K, V>` | allocates: cell, SyncMap | Create Thread-Safe Hash Map |
| 37 | `SyncMap.len(self) -> int` | allocates: closure | Returns the number of live entries under the mutex lock |
| 48 | `SyncMap.is_empty(self) -> int` | allocates: closure | Checks whether `self` has zero entries under the mutex lock |
| 61 | `SyncMap.insert(self, mut key: K, mut val: V) -> int` | allocates: closure | Thread-safely inserts or overwrites `key -> val` |
| 73 | `SyncMap.contains(self, key: K) -> int` | allocates: closure | Thread-safely checks whether `key` exists in `self` |
| 86 | `SyncMap.get_or(self, key: K, mut fallback: V) -> V` | allocates: array, closure | Thread-safely looks up `key`, returning `fallback` if absent |
| 103 | `SyncMap.get(self, key: K) -> V` | allocates: array, closure | Thread-safely looks up `key`, returning `zero_v` sentinel if absent |
| 116 | `SyncMap.remove(self, key: K) -> int` | allocates: closure | Thread-safely removes `key` from `self` |
| 127 | `SyncMap.clear(self) -> int` | allocates: closure | Thread-safely clears all entries from `self` |
| 139 | `vec_builder<T>(mut zero: T) -> Vec<T>` | allocates: array, Vec | Starts a fluent `Vec<T>` builder with sentinel `zero` |
| 151 | `vec_builder_cap<T>(cap: int, mut zero: T) -> Vec<T>` | allocates: array, Vec | Starts a preallocated fluent `Vec<T>` builder with capacity `cap` |
| 163 | `vec_add<T>(mut v: Vec<T>, mut item: T) -> Vec<T>` | allocates: Vec | Appends `item` to `v` and returns `v` for pipe chaining |
| 176 | `map_builder<K, V>(mut zero_k: K, mut zero_v: V) -> Map<K, V>` | allocates: array, buf, Map | Starts a fluent `Map<K, V>` builder with sentinels `zero_k` and `zero_v` |
| 189 | `map_put<K, V>(mut m: Map<K, V>, mut k: K, mut v: V) -> Map<K, V>` | allocates: Map | Inserts `(k, v)` into `m` and returns `m` for pipe chaining |
| 210 | `set_builder<T>(mut zero: T) -> Set<T>` | allocates: array, buf, Set | Starts a fluent `Set<T>` builder with sentinel `zero` |
| 222 | `set_add<T>(mut s: Set<T>, mut item: T) -> Set<T>` | allocates: Set | Inserts `item` into `s` and returns `s` for pipe chaining |

#### std/collections/iterators.r

| line | item | allocation | what it does |
|---|---|---|---|
| 5 | trait `Iterator { type Item fn has_next(self) -> int fn next(mut self) -> Item }` | | Iterator Trait (`Iterator`) |
| 14 | trait `Hash { fn hash_code(self) -> int }` | | Hash Trait (`Hash`) |
| 21 | trait `Display { fn fmt(self) -> str }` | | Display Trait (`Display`) |
| 28 | trait `Eq<T> { fn equals(self, other: T) -> int }` | | Equality Trait (`Eq<T>`) |
| 35 | trait `Clone<T> { fn clone(self) -> T }` | | Clone Trait (`Clone<T>`) |
| 48 | struct `VecIter<T> { data: readonly T[], idx: int, len: int, zero: T }` | | Vector Iterator (`VecIter<T>`) |
| 59 | `VecIter.has_next(self) -> int` | none | Returns `1` if more elements remain in `self` |
| 74 | `VecIter.next(mut self) -> T` | none, writes argument | Advances the cursor and returns the next element |
| 89 | struct `MapEntry<K, V> { key: K, val: V }` | | Map Entry (`MapEntry<K, V>`) |
| 103 | struct `MapIter<K, V> { states: readonly u8_buf, keys: readonly K[], vals: readonly V[], idx: int, cap: int, zero_k: K, zero_v: V }` | | Map Iterator (`MapIter<K, V>`) |
| 122 | `MapIter.has_next(self) -> int` | none | Returns `1` if another occupied entry remains in `self` |
| 137 | `MapIter.next(mut self) -> MapEntry<K, V>` | allocates: MapEntry | Advances to the next occupied entry and returns `(key, val)` |
| 161 | struct `SetIter<T> { states: readonly u8_buf, keys: readonly T[], idx: int, cap: int, zero: T }` | | Set Iterator (`SetIter<T>`) |
| 178 | `SetIter.has_next(self) -> int` | none | Returns `1` if another occupied slot remains in `self` |
| 193 | `SetIter.next(mut self) -> T` | none, writes argument | Advances to the next occupied slot and returns its element |

#### std/collections/sort.r

| line | item | allocation | what it does |
|---|---|---|---|
| 23 | `i64_sort(mut a: i64_buf, n0: int) -> int` | none, writes argument | Sorts `a[0..n]` ascending using iterative O(N log N) O(1)-space heapsort |
| 44 | `i64_is_sorted(a: i64_buf, n0: int) -> int` | none | Returns `1` if `a[0..n]` is sorted in non-decreasing order |
| 56 | `i64_lower_bound(a: i64_buf, n0: int, target: int) -> int` | none | Returns first index `i` in `[0, n]` such that `a[i] >= target` |
| 71 | `i64_upper_bound(a: i64_buf, n0: int, target: int) -> int` | none | Returns first index `i` in `[0, n]` such that `a[i] > target` |
| 86 | `i64_binary_search(a: i64_buf, n0: int, target: int) -> int` | none | Returns an index where `a[i] == target`, or `-1` if absent (requires sorted `a`) |
| 95 | `i64_dedup_sorted(mut a: i64_buf, n0: int) -> int` | none, writes argument | Deduplicates a sorted `i64_buf` slice in place, returning the new length |
| 128 | `f64_sort(mut a: f64_buf, n0: int) -> int` | none, writes argument | Sorts `a[0..n]` ascending using iterative O(N log N) O(1)-space heapsort |
| 149 | `f64_is_sorted(a: f64_buf, n0: int) -> int` | none | Returns `1` if `a[0..n]` is sorted in non-decreasing order |
| 161 | `f64_binary_search(a: f64_buf, n0: int, target: float) -> int` | none | Returns an index where `a[i] == target`, or `-1` if absent (requires sorted `a`) |

#### std/collections/strings.r

| line | item | allocation | what it does |
|---|---|---|---|
| 7 | `str_equals(a: str, b: str) -> int` | none | Byte-exact string equality (`1` if equal, `0` otherwise) |
| 12 | `str_starts_with(s: str, prefix: str) -> int` | allocates: buf | Returns `1` if `s` starts with `prefix` |
| 23 | `str_ends_with(s: str, suffix: str) -> int` | allocates: buf | Returns `1` if `s` ends with `suffix` |
| 34 | `str_index_of(s: str, needle: str) -> int` | allocates: buf | Returns first byte offset of `needle` inside `s`, or `-1` if absent |
| 45 | `str_last_index_of(s: str, needle: str) -> int` | allocates: buf | Returns last byte offset of `needle` inside `s`, or `-1` if absent |
| 64 | `str_contains(s: str, needle: str) -> int` | allocates: buf | Returns `1` if `s` contains `needle` |
| 75 | `str_trim_start(s: str) -> str` | allocates: buf, str | Trims leading ASCII whitespace (`' '`, `'\t'`, `'\n'`, `'\r'`) |
| 88 | `str_trim_end(s: str) -> str` | allocates: buf, str | Trims trailing ASCII whitespace (`' '`, `'\t'`, `'\n'`, `'\r'`) |
| 101 | `str_trim(s: str) -> str` | allocates: buf, str | Trims leading and trailing ASCII whitespace |
| 116 | `str_to_lower_ascii(s: str) -> str` | allocates: buf, str | Converts ASCII uppercase letters `A..Z` to lowercase `a..z` |
| 131 | `str_to_upper_ascii(s: str) -> str` | allocates: buf, str | Converts ASCII lowercase letters `a..z` to uppercase `A..Z` |
| 146 | `str_repeat(s: str, count: int) -> str` | allocates: buf, str | Repeats `s` `count` times (returns `""` if `count <= 0` or `s` is empty) |
| 166 | `str_parse_int(s: str, mut out_ok: i64_buf) -> int` | allocates: buf | Parses a signed base-10 64-bit integer (including `INT64_MIN`) |

#### std/collections/utf8.r

| line | item | allocation | what it does |
|---|---|---|---|
| 9 | `utf8_decode_at(src: u8_buf, off: int, end: int, mut out_step: i64_buf) -> int` | none, writes argument | Decodes one UTF-8 scalar value at `src[off..end]` |
| 82 | `utf8_valid_bytes(src: u8_buf, off: int, n: int) -> int` | none | Returns `1` iff `src[off..off+n]` is strictly valid RFC 3629 UTF-8 |
| 99 | `utf8_valid_str(s: str) -> int` | allocates: buf | Returns `1` iff `s` is strictly valid RFC 3629 UTF-8 |
| 108 | `utf8_char_count_bytes(src: u8_buf, off: int, n: int) -> int` | none | Returns exact Unicode scalar count in `src[off..off+n]`, or `-1` if invalid UTF-8 |
| 127 | `utf8_char_count(s: str) -> int` | allocates: buf | Returns exact Unicode scalar count in `s`, or `-1` if invalid UTF-8 |
| 137 | `utf8_encode_cp(cp: int, mut dst: u8_buf, off: int) -> int` | none, writes argument | Encodes Unicode scalar value `cp` into `dst[off..]` |
| 167 | `utf8_is_char_boundary(src: u8_buf, off: int, n: int, idx: int) -> int` | none | Returns `1` if `idx` lies on a UTF-8 character boundary within `src[off..off+n]` |
| 177 | `utf8_slice_chars(s: str, start_char: int, end_char: int) -> str` | allocates: buf, str | Returns substring of `s` covering Unicode scalar indices `[start_char, end_char)` |

#### std/collections/format.r

| line | item | allocation | what it does |
|---|---|---|---|
| 7 | `str_replace(s: str, from: str, to: str) -> str` | allocates: buf | Replaces all non-overlapping occurrences of `from` in `s` with `to` |
| 28 | `str_split_count(s: str, sep: str) -> int` | allocates: buf | Counts parts when splitting `s` by `sep` (returns `1` if `sep` is empty) |
| 48 | `str_split_get(s: str, sep: str, idx: int) -> str` | allocates: buf, str | Returns the 0-based `idx`-th part of `s` split by `sep`, or `""` if out of range |
| 76 | `str_split(s: str, sep: str) -> Vec<str>` | allocates: buf, str | Splits `s` by `sep` into all its parts in one pass. An empty `sep` gives `s` alone |
| 99 | `str_pad_left(s: str, width: int, pad_byte: int) -> str` | allocates: buf | Pads `s` on the left with `pad_byte` up to byte length `width` |
| 113 | `str_pad_right(s: str, width: int, pad_byte: int) -> str` | allocates: buf | Pads `s` on the right with `pad_byte` up to byte length `width` |
| 127 | `str_format_hex(v: int) -> str` | allocates: buf | Formats 64-bit integer `v` as lowercase hexadecimal with `"0x"` prefix |

#### std/collections/bytes.r

| line | item | allocation | what it does |
|---|---|---|---|
| 6 | struct `BytesBuf { data: u8_buf, len: int, cap: int }` | |  |
| 13 | `bytes_buf_with_cap(cap0: int) -> BytesBuf` | allocates: buf, BytesBuf | Allocates a `BytesBuf` with at least `cap0` bytes of capacity (minimum 16) |
| 26 | `bytes_buf_new() -> BytesBuf` | allocates: buf, BytesBuf | Allocates a `BytesBuf` with default capacity (64 bytes) |
| 31 | `bytes_buf_len(b: BytesBuf) -> int` | none | Current number of written bytes in `b` |
| 36 | `bytes_buf_cap(b: BytesBuf) -> int` | none | Current allocated capacity in bytes of `b` |
| 41 | `bytes_buf_is_empty(b: BytesBuf) -> int` | none | Returns `1` if `b` has zero bytes, else `0` |
| 47 | `bytes_buf_clear(mut b: BytesBuf) -> int` | none, writes argument | Resets `b.len` to 0 while keeping its backing buffer for zero-alloc reuse |
| 53 | `bytes_buf_reserve(mut b: BytesBuf, extra: int) -> int` | growth only: buf | Ensures space for at least `extra` additional bytes. Returns `0` on success, `-1` on invalid size |
| 75 | `bytes_buf_push_u8(mut b: BytesBuf, byte: int) -> int` | growth only: buf | Appends a single byte (`byte & 255`) |
| 83 | `bytes_buf_push_str(mut b: BytesBuf, s: str) -> int` | growth only: buf | Appends all UTF-8 bytes of `s` |
| 93 | `bytes_buf_push_bytes(mut b: BytesBuf, src: u8_buf, off: int, n: int) -> int` | growth only: buf | Appends `n` bytes from `src[off..off+n]` |
| 103 | `bytes_buf_push_int(mut b: BytesBuf, v: int) -> int` | growth only: buf | Appends the base-10 decimal representation of `v` (including `INT64_MIN`) |
| 110 | `bytes_buf_push_u16_le(mut b: BytesBuf, v: int) -> int` | growth only: buf | Appends a 16-bit little-endian integer |
| 118 | `bytes_buf_push_u32_le(mut b: BytesBuf, v: int) -> int` | growth only: buf | Appends a 32-bit little-endian integer |
| 126 | `bytes_buf_push_u64_le(mut b: BytesBuf, v: int) -> int` | growth only: buf | Appends a 64-bit little-endian integer |
| 134 | `bytes_buf_push_u32_be(mut b: BytesBuf, v: int) -> int` | growth only: buf | Appends a 32-bit big-endian integer |
| 145 | `bytes_buf_data(b: BytesBuf) -> ro u8_buf` | none | Zero-copy view of the backing byte buffer of `b` |
| 150 | `bytes_buf_set_len(mut b: BytesBuf, n: int) -> int` | none, writes argument | Adjusts written length `b.len` within `[0, b.cap]`. Returns `0` on success, `-1` if out of range |
| 157 | `bytes_buf_push_zeros(mut b: BytesBuf, n: int) -> int` | growth only: buf | Appends `n` zero bytes to `b` |
| 176 | `bytes_buf_shift_left(mut b: BytesBuf, n: int) -> int` | none, writes argument | Removes the first `n` bytes from `b`, shifting remaining bytes to index `0` |
| 189 | `bytes_buf_to_str(b: BytesBuf) -> str` | allocates: str | Converts the written portion of `b` into a Rush `str` |
| 194 | `bytes_buf_to_u8(b: BytesBuf) -> u8_buf` | allocates: buf | Copies the written portion of `b` into an exact-sized `u8_buf` |

#### std/collections/codecs.r

| line | item | allocation | what it does |
|---|---|---|---|
| 79 | `base64_encode(src: u8_buf, off: int, n: int) -> str` | allocates: buf, str | Standard RFC 4648 Base64 encoding (`+`, `/`, `=` padding) |
| 84 | `base64url_encode(src: u8_buf, off: int, n: int) -> str` | allocates: buf, str | RFC 4648 Base64URL encoding (`-`, `_`, unpadded) |
| 139 | `base64_decode(s: str, mut dst: u8_buf, dst_off: int) -> int` | allocates: buf | Strict standard RFC 4648 Base64 decoder. Returns decoded byte count or `-1` |
| 144 | `base64url_decode(s: str, mut dst: u8_buf, dst_off: int) -> int` | allocates: buf | RFC 4648 Base64URL decoder (accepts padded or unpadded). Returns byte count or `-1` |
| 181 | `hex_encode(src: u8_buf, off: int, n: int) -> str` | allocates: buf, str | Encodes `src[off..off+n]` as lowercase hexadecimal |
| 186 | `hex_encode_upper(src: u8_buf, off: int, n: int) -> str` | allocates: buf, str | Encodes `src[off..off+n]` as uppercase hexadecimal |
| 192 | `hex_decode(s: str, mut dst: u8_buf, dst_off: int) -> int` | allocates: buf | Decodes even-length hexadecimal string `s` (case-insensitive) into `dst[dst_off..]` |

#### std/collections/csv.r

| line | item | allocation | what it does |
|---|---|---|---|
| 7 | `csv_escape_field(s: str) -> str` | allocates: buf | Escapes `s` per RFC 4180 (quotes and doubles `"` iff `,`, `"`, LF, or CR present) |
| 38 | `csv_field_count(line: str) -> int` | allocates: buf | Counts fields in a single RFC 4180 CSV record line (quote-aware) |
| 89 | `csv_get_field(line: str, idx: int) -> str` | allocates: buf | Extracts the 0-based `idx`-th field from an RFC 4180 CSV line (unquoting `""` -> `"`) |
| 105 | `csv_fields(line: str) -> Vec<str>` | allocates: buf | Splits an RFC 4180 CSV line into all its fields in one pass (unquoting `""` -> `"`) |

#### std/collections/path.r

| line | item | allocation | what it does |
|---|---|---|---|
| 7 | `path_is_abs(p: str) -> int` | allocates: buf | Returns `1` if `p` starts with `'/'` |
| 17 | `path_join(a: str, b: str) -> str` | allocates: buf | Joins two path segments without duplicating `'/'` |
| 34 | `path_dirname(p: str) -> str` | allocates: buf, str | Returns parent directory of `p` (`"/"` for root, `"."` if no `'/'`) |
| 51 | `path_basename(p: str) -> str` | allocates: buf, str | Returns final path component of `p` (`"/"` for root) |
| 65 | `path_extension(p: str) -> str` | allocates: buf, str | Returns extension after the last `'.'` in the basename (ignoring leading dot) |
| 83 | `path_stem(p: str) -> str` | allocates: buf, str | Returns basename without its final `.ext` suffix (preserving leading dot) |
| 100 | `path_normalize(p: str) -> str` | allocates: buf | Lexically normalizes POSIX path `p` (collapses `//`, strips `.`, resolves `..`) |

#### std/collections/cli_url.r

| line | item | allocation | what it does |
|---|---|---|---|
| 7 | `cli_is_flag(arg: str) -> int` | allocates: buf | Returns `1` if `arg` is a short/long CLI flag (`-x`, `--name`, `--k=v`) |
| 18 | `cli_flag_name(arg: str) -> str` | allocates: buf, str | Extracts flag name (`"--port=8080"` -> `"port"`, `"-v"` -> `"v"`, positional -> `""`) |
| 31 | `cli_flag_val(arg: str) -> str` | allocates: buf, str | Extracts flag inline value (`"--port=8080"` -> `"8080"`, otherwise `""`) |
| 59 | `url_encode(s: str) -> str` | allocates: buf | Percent-encodes `s` per RFC 3986 using uppercase `%XX` for non-unreserved bytes |
| 81 | `url_decode(s: str, mut out_ok: i64_buf) -> str` | allocates: buf | Decodes RFC 3986 `%XX` sequences in `s`. Sets `out_ok[0] = 1` on success, `0` on invalid `%` |

#### std/collections/random.r

| line | item | allocation | what it does |
|---|---|---|---|
| 26 | struct `Rng { s0: int, s1: int, s2: int, s3: int }` | |  |
| 34 | `rng_seed(seed: int) -> Rng` | allocates: Rng | Seeds a deterministic Xoshiro256** PRNG using 4 SplitMix64 rounds |
| 49 | `rng_next_u64(mut r: Rng) -> int` | none, writes argument | Advances `r` and returns a pseudo-random 64-bit integer |
| 62 | `rng_range(mut r: Rng, lo: int, hi: int) -> int` | none, writes argument | Returns a pseudo-random integer in `[lo, hi)` (returns `lo` if `hi <= lo`) |
| 76 | `rng_next_f64(mut r: Rng) -> float` | none, writes argument | Returns a uniform pseudo-random float in `[0.0, 1.0)` |
| 82 | `rng_shuffle_i64(mut r: Rng, mut a: i64_buf, n0: int) -> int` | none, writes argument | Shuffles `a[0..n]` in-place using Fisher-Yates |

#### std/collections/bitset_ring.r

| line | item | allocation | what it does |
|---|---|---|---|
| 6 | struct `BitSet { words: i64_buf, nbits: int, nwords: int }` | |  |
| 13 | `bitset_new(nbits0: int) -> BitSet` | allocates: buf, BitSet | Allocates a zero-initialized bitset of `nbits0` bits |
| 28 | `bitset_set(mut bs: BitSet, idx: int) -> int` | none, writes argument | Sets bit `idx` to 1. Returns `1` on valid index, `0` if out of bounds |
| 39 | `bitset_clear(mut bs: BitSet, idx: int) -> int` | none, writes argument | Clears bit `idx` to 0. Returns `1` on valid index, `0` if out of bounds |
| 50 | `bitset_test(bs: BitSet, idx: int) -> int` | none | Returns `1` if bit `idx` is set, else `0` |
| 59 | `bitset_count(bs: BitSet) -> int` | none | Returns total number of set bits across `bs` |
| 74 | `bitset_clear_all(mut bs: BitSet) -> int` | none, writes argument | Clears all bits in `bs` |
| 79 | struct `RingBuf { data: i64_buf, head: int, len: int, cap: int }` | |  |
| 87 | `ring_buf_new(cap0: int) -> RingBuf` | allocates: buf, RingBuf | Allocates a fixed-capacity FIFO ring buffer (minimum capacity 1) |
| 98 | `ring_buf_len(r: RingBuf) -> int` | none |  |
| 99 | `ring_buf_cap(r: RingBuf) -> int` | none |  |
| 100 | `ring_buf_is_empty(r: RingBuf) -> int` | none |  |
| 101 | `ring_buf_is_full(r: RingBuf) -> int` | none |  |
| 104 | `ring_buf_push(mut r: RingBuf, val: int) -> int` | none, writes argument | Pushes `val` to the back of `r`. Returns `1` on success, `0` if full |
| 114 | `ring_buf_pop(mut r: RingBuf, fallback: int) -> int` | none, writes argument | Pops the front value from `r`, or returns `fallback` if empty |
| 125 | `ring_buf_peek(r: RingBuf, fallback: int) -> int` | none | Returns the front value without removing it, or `fallback` if empty |
| 131 | `ring_buf_clear(mut r: RingBuf) -> int` | none, writes argument | Removes all elements from `r` in O(1) |

#### std/linq.r

| line | item | allocation | what it does |
|---|---|---|---|
| 6 | trait `Fn1<A, R> { fn call(self, a: A) -> R }` | | Unary Functor Trait (`Fn1<A, R>`) |
| 21 | trait `Fn2<A, B, R> { fn call(self, a: A, b: B) -> R }` | | Binary Functor Trait (`Fn2<A, B, R>`) |
| 37 | trait `FnMany<T, U> { fn expand(self, a: T) -> Vec<U> }` | | Sequence Expansion Trait (`FnMany<T, U>`) |
| 58 | struct `GroupIter<T> { data: readonly T[], idx: int, len: int, zero: T }` | | Group/Chunk Forward Iterator (`GroupIter<T>`) |
| 68 | `GroupIter.has_next(self) -> int` | none | Returns `1` if more elements remain |
| 80 | `GroupIter.next(mut self) -> T` | none, writes argument | Advances the cursor and returns the next element |
| 97 | struct `Group<K, V> { key: K, data: readonly V[], len: int, zero: V }` | | Keyed Element Group (`Group<K, V>`) |
| 107 | `Group.len(self) -> int` | none | Returns the number of elements in the group |
| 117 | `Group.get(self, i: int) -> V` | none | Reads the element at index `i` (or `self.zero` if out of bounds) |
| 129 | `Group.iter(self) -> GroupIter<V>` | allocates: array, GroupIter | Returns a forward iterator over the elements of `self` |
| 142 | `Group.to_vec(self) -> Vec<V>` | allocates: array | Copies group elements into a new mutable `Vec<V>` |
| 164 | struct `Chunk<T> { data: readonly T[], len: int, zero: T }` | | Fixed-Size Slice Chunk (`Chunk<T>`) |
| 174 | `Chunk.len(self) -> int` | none | Returns the number of elements in the chunk |
| 184 | `Chunk.get(self, i: int) -> T` | none | Reads the element at index `i` (or `self.zero` if out of bounds) |
| 196 | `Chunk.iter(self) -> GroupIter<T>` | allocates: array, GroupIter | Returns a forward iterator over elements in `self` |
| 209 | `Chunk.to_vec(self) -> Vec<T>` | allocates: array | Copies chunk elements into a new mutable `Vec<T>` |
| 230 | struct `KeyCount<K> { key: K, count: int }` | | Key Occurrence Count (`KeyCount<K>`) |
| 239 | struct `KeyAgg<K, A> { key: K, value: A }` | | Keyed Aggregate Result (`KeyAgg<K, A>`) |
| 248 | struct `JoinPair<A, B> { left: A, right: B }` | | Inner Join / Zip Pair (`JoinPair<A, B>`) |
| 257 | struct `LeftJoinPair<A, B> { left: A, right: Option<B> }` | | Left Outer Join Pair (`LeftJoinPair<A, B>`) |
| 266 | struct `RightJoinPair<A, B> { left: Option<A>, right: B }` | | Right Outer Join Pair (`RightJoinPair<A, B>`) |
| 277 | struct `GroupJoinItem<A, B> { left: A, data: readonly B[], len: int, zero: B }` | | Group Join Item (`GroupJoinItem<A, B>`) |
| 287 | `GroupJoinItem.len(self) -> int` | none | Returns the number of matching right elements |
| 297 | `GroupJoinItem.get(self, i: int) -> B` | none | Reads the matching right element at index `i` (or `self.zero` if out of bounds) |
| 309 | `GroupJoinItem.iter(self) -> GroupIter<B>` | allocates: array, GroupIter | Returns a forward iterator over the matching right elements |
| 322 | `GroupJoinItem.to_vec(self) -> Vec<B>` | allocates: array | Copies matching right elements into a new mutable `Vec<B>` |
| 347 | struct `JoinBuilder<A, B> { left: readonly Vec<A>, right: readonly Vec<B> }` | | Join Query Builder (`JoinBuilder<A, B>`) |
| 361 | struct `OrderBuilder<T> { data: T[], ranks: i64_buf, len: int, zero: T }` | | Multi-Key Order Builder (`OrderBuilder<T>`) |
| 370 | struct `IndexedItem<T> { index: int, item: T }` | | Indexed Element (`IndexedItem<T>`) |
| 382 | `where_vec<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Vec<T>` | allocates: array | Filter Elements (`where_vec`) |
| 406 | `select<T, U, F: Fn1<T, U>>(v: Vec<T>, sel: F, mut zero_u: U) -> Vec<U>` | allocates: array | Project Elements (`select`) |
| 429 | `select_many<T, U, F: FnMany<T, U>>(v: Vec<T>, sel: F, mut zero_u: U) -> Vec<U>` | allocates: array | Flatten Projection (`select_many`) |
| 456 | `first<T>(v: Vec<T>) -> Option<T>` | allocates: enum | First Element (`first`) |
| 471 | `first_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Option<T>` | allocates: enum | First Matching Element (`first_where`) |
| 491 | `last<T>(v: Vec<T>) -> Option<T>` | allocates: enum | Last Element (`last`) |
| 506 | `single<T>(v: Vec<T>) -> Option<T>` | allocates: enum | Single Element (`single`) |
| 521 | `element_at<T>(v: Vec<T>, idx: int) -> Option<T>` | allocates: enum | Element At Index (`element_at`) |
| 535 | `any_vec<T>(v: Vec<T>) -> int` | none | Any Element (`any_vec`) |
| 550 | `any_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> int` | none | Any Matching Element (`any_where`) |
| 570 | `all_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> int` | none | All Elements Match (`all_where`) |
| 589 | `count_vec<T>(v: Vec<T>) -> int` | none | Count Elements (`count_vec`) |
| 603 | `count_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> int` | none | Count Matching Elements (`count_where`) |
| 624 | `contains_vec<T>(v: Vec<T>, target: T) -> int` | none | Contains Element (`contains_vec`) |
| 644 | `sequence_equal<T>(a: Vec<T>, b: Vec<T>) -> int` | none | Sequence Equality (`sequence_equal`) |
| 665 | `take<T>(v: Vec<T>, n: int) -> Vec<T>` | allocates: array | Take Prefix (`take`) |
| 690 | `skip<T>(v: Vec<T>, n: int) -> Vec<T>` | allocates: array | Skip Prefix (`skip`) |
| 716 | `take_last<T>(v: Vec<T>, n: int) -> Vec<T>` | allocates: array | Take Suffix (`take_last`) |
| 734 | `skip_last<T>(v: Vec<T>, n: int) -> Vec<T>` | allocates: array | Skip Suffix (`skip_last`) |
| 752 | `take_while<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Vec<T>` | allocates: array | Take While Matching (`take_while`) |
| 776 | `skip_while<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Vec<T>` | allocates: array | Skip While Matching (`skip_while`) |
| 803 | `chunk<T>(v: Vec<T>, size: int) -> Vec<Chunk<T>>` | allocates: array, Chunk | Split Into Chunks (`chunk`) |
| 836 | `reverse<T>(v: Vec<T>) -> Vec<T>` | allocates: array | Reverse Vector (`reverse`) |
| 859 | `concat_vec<T>(a: Vec<T>, b: Vec<T>) -> Vec<T>` | allocates: array | Concatenate Vectors (`concat_vec`) |
| 889 | `append<T>(v: Vec<T>, mut item: T) -> Vec<T>` | allocates: array | Append Item (`append`) |
| 913 | `prepend<T>(v: Vec<T>, mut item: T) -> Vec<T>` | allocates: array | Prepend Item (`prepend`) |
| 937 | `zip<A, B>(a: Vec<A>, b: Vec<B>) -> Vec<JoinPair<A, B>>` | allocates: JoinPair | Zip Sequences (`zip`) |
| 960 | `index<T>(v: Vec<T>) -> Vec<IndexedItem<T>>` | allocates: IndexedItem | Enumerate With Index (`index`) |
| 982 | `range_vec(start: int, count: int) -> Vec<int>` | allocates: array | Integer Range (`range_vec`) |
| 1004 | `repeat_vec<T>(mut item: T, count: int) -> Vec<T>` | allocates: array | Repeat Element (`repeat_vec`) |
| 1025 | `distinct<T>(v: Vec<T>) -> Vec<T>` | allocates: array, buf | Distinct Elements (`distinct`) |
| 1051 | `distinct_by<T, K, F: Fn1<T, K>>(v: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T>` | allocates: array, buf | Distinct By Key (`distinct_by`) |
| 1077 | `union_vec<T>(a: Vec<T>, b: Vec<T>) -> Vec<T>` | allocates: array, buf | Set Union (`union_vec`) |
| 1110 | `intersect<T>(a: Vec<T>, b: Vec<T>) -> Vec<T>` | allocates: array, buf | Set Intersection (`intersect`) |
| 1141 | `except<T>(a: Vec<T>, b: Vec<T>) -> Vec<T>` | allocates: array, buf | Set Difference (`except`) |
| 1174 | `union_by<T, K, F: Fn1<T, K>>(a: Vec<T>, b: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T>` | allocates: array, buf | Keyed Set Union (`union_by`) |
| 1237 | `intersect_by<T, K, F: Fn1<T, K>>(a: Vec<T>, b: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T>` | allocates: array, buf | Keyed Set Intersection (`intersect_by`) |
| 1253 | `except_by<T, K, F: Fn1<T, K>>(a: Vec<T>, b: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T>` | allocates: array, buf | Keyed Set Difference (`except_by`) |
| 1267 | `default_if_empty<T>(v: Vec<T>, mut default_val: T) -> Vec<T>` | allocates: array | Default Fallback Sequence (`default_if_empty`) |
| 1294 | `shuffle<T>(v: Vec<T>, seed: int) -> Vec<T>` | allocates: array | Deterministic Sequence Shuffle (`shuffle`) |
| 1330 | `to_set<T>(v: Vec<T>) -> Set<T>` | allocates: array, buf | Convert Vector To Set (`to_set`) |
| 1353 | `aggregate<T, A, F: Fn2<A, T, A>>(v: Vec<T>, mut seed: A, acc_fn: F) -> A` | none | Fold / Aggregate (`aggregate`) |
| 1373 | `sum_int(v: Vec<int>) -> int` | none | Sum Integers (`sum_int`) |
| 1393 | `sum_float(v: Vec<float>) -> float` | none | Sum Floats (`sum_float`) |
| 1413 | `avg_float(v: Vec<float>) -> float` | none | Average Floats (`avg_float`) |
| 1428 | `min_int(v: Vec<int>) -> Option<int>` | allocates: enum | Minimum Integer (`min_int`) |
| 1450 | `max_int(v: Vec<int>) -> Option<int>` | allocates: enum | Maximum Integer (`max_int`) |
| 1472 | `min_float(v: Vec<float>) -> Option<float>` | allocates: enum | Minimum Float (`min_float`) |
| 1494 | `max_float(v: Vec<float>) -> Option<float>` | allocates: enum | Maximum Float (`max_float`) |
| 1517 | `sum_by_int<T, F: Fn1<T, int>>(v: Vec<T>, sel: F) -> int` | none | Sum Integer Projections (`sum_by_int`) |
| 1538 | `min_by_int<T, F: Fn1<T, int>>(v: Vec<T>, sel: F) -> Option<T>` | allocates: enum | Minimum Element By Integer Key (`min_by_int`) |
| 1566 | `max_by_int<T, F: Fn1<T, int>>(v: Vec<T>, sel: F) -> Option<T>` | allocates: enum | Maximum Element By Integer Key (`max_by_int`) |
| 1673 | `order_by_{int,float}(v, key_fn)` and `order_by_{int,float}_desc` | allocates: Vec |  |
| 1677 | `order_by_{int,float}(v, key_fn)` and `order_by_{int,float}_desc` | allocates: Vec |  |
| 1811 | `then_by_{int,float}(ob, key_fn)` and `then_by_{int,float}_desc` | allocates: OrderBuilder |  |
| 1815 | `then_by_{int,float}(ob, key_fn)` and `then_by_{int,float}_desc` | allocates: OrderBuilder |  |
| 1832 | `order_builder<T>(v: Vec<T>) -> OrderBuilder<T>` | allocates: array, buf, OrderBuilder | Start Multi-Key Order Builder (`order_builder`) |
| 1856 | `order_to_vec<T>(b: OrderBuilder<T>) -> Vec<T>` | allocates: array | Materialize Sorted Builder (`order_to_vec`) |
| 1880 | `group_by<T, K, F: Fn1<T, K>>(v: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<Group<K, T>>` | allocates: array, buf, Group | Group By Key (`group_by`) |
| 1945 | `count_by<T, K, F: Fn1<T, K>>(v: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<KeyCount<K>>` | allocates: KeyCount | Count By Key (.NET 9 `count_by`) |
| 1989 | `aggregate_by<T, K, A, KF: Fn1<T, K>, AF: Fn2<A, T, A>>(v: Vec<T>, key_fn: KF, mut seed: A, acc_fn: AF, mut zero_k: K) -> Vec<KeyAgg<K, A>>` | allocates: KeyAgg | Aggregate By Key (.NET 9 `aggregate_by`) |
| 2046 | `join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<JoinPair<A, B>>` | allocates: buf, JoinPair |  |
| 2085 | `left_join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<LeftJoinPair<A, B>>` | allocates: buf, enum, LeftJoinPair | Left Outer Join (.NET 10 `left_join`) |
| 2135 | `right_join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<RightJoinPair<A, B>>` | allocates: buf, enum, RightJoinPair | Right Outer Join (.NET 10 `right_join`) |
| 2185 | `group_join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<GroupJoinItem<A, B>>` | allocates: array, buf, GroupJoinItem | Group Join (`group_join`) |
| 2246 | `join_with<A, B>(a: Vec<A>, b: Vec<B>) -> JoinBuilder<A, B>` | allocates: JoinBuilder | Start Join Builder (`join_with`) |

#### std/result.r

| line | item | allocation | what it does |
|---|---|---|---|
| 10 | enum `Option<T> { None, Some(T) }` | | Optional Value (`Option<T>`) |
| 24 | `Option.is_some(self) -> int` | none | Returns `1` if `self` holds a `Some` value |
| 38 | `Option.is_none(self) -> int` | none | Returns `1` if `self` is `None` |
| 53 | `Option.unwrap_or(self, fallback: T) -> T` | none | Extracts the contained `Some` value, or returns `fallback` when `None` |
| 68 | `Option.expect(self, msg: str) -> T` | none | Extracts the contained `Some` value, or panics with `msg` when `None` |
| 83 | `Option.unwrap(self) -> T` | none | Extracts the contained `Some` value, panicking with a default message if `None` |
| 95 | enum `Result<T, E> { Ok(T), Err(E) }` | | Result Value (`Result<T, E>`) |
| 109 | `Result.is_ok(self) -> int` | none | Returns `1` if `self` is `Ok` |
| 123 | `Result.is_err(self) -> int` | none | Returns `1` if `self` is `Err` |
| 138 | `Result.unwrap_or(self, fallback: T) -> T` | none | Extracts the `Ok` value, or returns `fallback` when `Err` |
| 153 | `Result.unwrap_err_or(self, fallback: E) -> E` | none | Extracts the `Err` error value, or returns `fallback` when `Ok` |
| 168 | `Result.expect(self, msg: str) -> T` | none | Extracts the `Ok` value, or panics with `msg` when `Err` |
| 183 | `Result.unwrap(self) -> T` | none | Extracts the `Ok` value, panicking with a default message if `Err` |
| 195 | `Result.expect_err(self, msg: str) -> E` | none | Extracts the `Err` value, or panics with `msg` when `Ok` |
| 210 | `Result.unwrap_err(self) -> E` | none | Extracts the `Err` value, panicking with a default message if `Ok` |
| 218 | trait `Error { fn kind(self) -> str fn message(self) -> str fn code(self) -> int { return 0 } }` | | Error Contract (`Error`) |
| 254 | `opt_ok_or<T, E>(o: Option<T>, err: E) -> Result<T, E>` | allocates: enum | Converts `Option<T>` into `Result<T, E>`, mapping `None` to `Err(err)` |
| 262 | `res_ok<T, E>(r: Result<T, E>) -> Option<T>` | allocates: enum | Converts `Result<T, E>` into `Option<T>`, discarding the error value |
| 270 | `res_err<T, E>(r: Result<T, E>) -> Option<E>` | allocates: enum | Converts `Result<T, E>` into `Option<E>`, discarding the success value |
| 278 | `opt_or<T>(a: Option<T>, b: Option<T>) -> Option<T>` | none | Returns `a` if it is `Some`, otherwise returns `b` |
| 286 | `res_or<T, E>(a: Result<T, E>, b: Result<T, E>) -> Result<T, E>` | none | Returns `a` if it is `Ok`, otherwise returns `b` |
| 294 | `opt_and<T, U>(a: Option<T>, b: Option<U>) -> Option<U>` | none | Returns `b` if `a` is `Some`, otherwise `None` |
| 302 | `res_and<T, U, E>(a: Result<T, E>, b: Result<U, E>) -> Result<U, E>` | allocates: enum | Returns `b` if `a` is `Ok`, otherwise propagates `Err(e)` |

#### std/json.r

| line | item | allocation | what it does |
|---|---|---|---|
| 60 | `json_str(s: str) -> str` | allocates: buf, str |  |
| 96 | `json_int(n: int) -> str` | allocates: buf, str | Formats integer `n` as a JSON number string |
| 109 | `json_bool(b: int) -> str` | none | Formats integer boolean flag `b` as `"true"` or `"false"` |
| 133 | `json_kv_str(k: str, v: str) -> str` | allocates: buf, str | Builds a JSON object property `"k":"v"` with string value |
| 145 | `json_kv_int(k: str, v: int) -> str` | allocates: buf, str | Builds a JSON object property `"k":n` with integer value |
| 157 | `json_kv_raw(k: str, raw: str) -> str` | allocates: buf, str | Builds a JSON object property `"k":raw` with a pre-encoded JSON fragment |
| 169 | `json_obj2(kv1: str, kv2: str) -> str` | allocates: buf, str | Combines two `"k":v` fragments into a JSON object `{kv1,kv2}` |
| 190 | `json_obj3(kv1: str, kv2: str, kv3: str) -> str` | allocates: buf, str | Combines three `"k":v` fragments into a JSON object `{kv1,kv2,kv3}` |
| 215 | struct `JsonBuilder { buf: u8_buf, len: int, cap: int, count: int, is_arr: int }` | | Fluent JSON Builder (`JsonBuilder`) |
| 326 | `json_obj() -> JsonBuilder` | allocates: buf, JsonBuilder | Starts a fluent JSON object builder (`{...}`) |
| 334 | `json_arr() -> JsonBuilder` | allocates: buf, JsonBuilder | Starts a fluent JSON array builder (`[...]`) |
| 340 | `json_field_{str,int,bool,raw}(builder, key, value)` | allocates: JsonBuilder |  |
| 350 | `json_push_{str,int,bool,raw}(builder, value)` | allocates: JsonBuilder |  |
| 376 | `json_build(mut b: JsonBuilder) -> str` | allocates: buf, str | Finalizes `b` into a closed JSON object or array string |
| 438 | `json_has_key(json: str, key: str) -> int` | allocates: buf | Checks whether a JSON object string contains a property named `key` |
| 523 | `json_get_str(json: str, key: str) -> str` | allocates: buf | Extracts and unescapes the string value associated with `key` in `json` |
| 538 | `json_get_int(json: str, key: str) -> int` | allocates: buf | Extracts the integer value associated with `key` in `json` |
| 550 | `json_null() -> str` | none | Returns the JSON literal `"null"` |
| 555 | `json_kv_bool(k: str, b: int) -> str` | allocates: buf, str | Builds a JSON object property `"k":true` or `"k":false` |
| 560 | `json_kv_null(k: str) -> str` | allocates: buf, str | Builds a JSON object property `"k":null` |
| 565 | `json_get_bool(json: str, key: str) -> int` | allocates: buf | Reads boolean property `key` from `json`. Returns `1` (`true`), `0` (`false`), or `-1` (missing/other) |
| 577 | `json_get_int_or(json: str, key: str, fallback: int) -> int` | allocates: buf | Reads integer property `key` from `json`, or returns `fallback` if missing or non-numeric |
| 585 | `json_get_str_or(json: str, key: str, fallback: str) -> str` | allocates: buf | Reads string property `key` from `json`, or returns `fallback` if missing or not a string |

#### std/math.r

| line | item | allocation | what it does |
|---|---|---|---|
| 13 | struct `Vec2 {x: float, y: float}` | | 2D Vector |
| 23 | struct `Vec3 {x: float, y: float, z: float}` | | 3D Vector |
| 34 | struct `Vec4 {x: float, y: float, z: float, w: float}` | | 4D Vector |
| 40 | `pi() -> float` | none | Returns the mathematical constant pi (`3.141592653589793`) |
| 49 | `radians(degrees: float) -> float` | none | Converts an angle from degrees to radians |
| 58 | `degrees(angle: float) -> float` | none | Converts an angle from radians to degrees |
| 69 | `clamp(x: float, lo: float, hi: float) -> float` | none | Clamps `x` to the inclusive range `[lo, hi]` |
| 84 | `lerp(a: float, b: float, t: float) -> float` | none | Linearly interpolates between `a` and `b` at factor `t` |
| 94 | `vec2(x: float, y: float) -> Vec2` | allocates: Vec2 | Constructs a 2D vector `(x, y)` |
| 105 | `vec3(x: float, y: float, z: float) -> Vec3` | allocates: Vec3 | Constructs a 3D vector `(x, y, z)` |
| 117 | `vec4(x: float, y: float, z: float, w: float) -> Vec4` | allocates: Vec4 | Constructs a 4D vector `(x, y, z, w)` |
| 127 | `add2(a: Vec2, b: Vec2) -> Vec2` | allocates: vec | Returns the vector sum `a + b` in 2D |
| 137 | `sub2(a: Vec2, b: Vec2) -> Vec2` | allocates: vec | Returns the vector difference `a - b` in 2D |
| 147 | `scale2(a: Vec2, k: float) -> Vec2` | allocates: vec | Scales 2D vector `a` by scalar `k` |
| 157 | `dot2(a: Vec2, b: Vec2) -> float` | none | Returns the 2D dot product `a . b` |
| 166 | `length2(v: Vec2) -> float` | none | Returns the Euclidean length of 2D vector `v` |
| 175 | `unit2(v: Vec2) -> Vec2` | allocates: vec | Returns unit-length direction of 2D vector `v` |
| 189 | `rotate2(v: Vec2, angle: float) -> Vec2` | allocates: vec | Rotates 2D vector `v` counter-clockwise by `angle` radians |
| 203 | `add3(a: Vec3, b: Vec3) -> Vec3` | allocates: vec | Returns the vector sum `a + b` in 3D |
| 213 | `sub3(a: Vec3, b: Vec3) -> Vec3` | allocates: vec | Returns the vector difference `a - b` in 3D |
| 223 | `scale3(a: Vec3, k: float) -> Vec3` | allocates: vec | Scales 3D vector `a` by scalar `k` |
| 233 | `dot3(a: Vec3, b: Vec3) -> float` | none | Returns the 3D dot product `a . b` |
| 242 | `length3(v: Vec3) -> float` | none | Returns the Euclidean length of 3D vector `v` |
| 251 | `unit3(v: Vec3) -> Vec3` | allocates: vec | Returns unit-length direction of 3D vector `v` |
| 265 | `cross(a: Vec3, b: Vec3) -> Vec3` | allocates: vec | Returns the 3D right-handed cross product `a x b` |
| 280 | struct `Matrix {rows: int, cols: int, data: f64_buf}` | | Dense Row-Major Matrix (`Matrix`) |
| 289 | `matrix_valid(m: Matrix) -> int` | none | Checks whether matrix dimensions are positive and `len(m.data) == rows * cols` |
| 305 | `matrix(rows: int, cols: int, mut data: f64_buf) -> Matrix` | allocates: buf, Matrix | Wraps `data` as a `rows x cols` row-major `Matrix` |
| 323 | `matvec_into(m: Matrix, v: f64_buf, mut out: f64_buf) -> int` | none, writes argument | Multiplies matrix `m` by vector `v` into non-aliasing buffer `out` |
| 339 | `matvec(m: Matrix, v: f64_buf) -> f64_buf` | allocates: buf | Allocates and returns the matrix-vector product `m * v` |
| 358 | `matmul_into(a: Matrix, b: Matrix, mut out: Matrix) -> int` | none, writes argument | Computes matrix product `a * b` into non-aliasing `out` |
| 376 | `matmul(a: Matrix, b: Matrix) -> Matrix` | allocates: buf, Matrix | Allocates and returns the matrix product `a * b` |
| 397 | `transpose(a: Matrix) -> Matrix` | allocates: buf, Matrix | Allocates and returns the transpose of matrix `a` |
| 440 | `solve(a: Matrix, b: f64_buf) -> f64_buf` | allocates: buf | Solves square linear system `a * x = b` via Gaussian elimination with partial pivoting |
| 496 | `finite(x: float) -> int` | none | Checks whether scalar `x` is finite (neither `NaN` nor `+/-infinity`) |
| 508 | `Vec2.dot(self, b: Vec2) -> float` | none | Returns the 2D dot product between `self` and `b` |
| 517 | `Vec2.length(self) -> float` | none | Returns the Euclidean length of `self` |
| 526 | `Vec2.normalize(self) -> Vec2` | allocates: vec | Returns the unit vector along `self` (or zero vector if zero length) |
| 536 | `Vec2.scale(self, s: float) -> Vec2` | allocates: vec | Scales `self` by scalar factor `s` |
| 546 | `Vec2.rotate(self, angle: float) -> Vec2` | allocates: vec | Rotates `self` counter-clockwise by `angle` radians |
| 559 | `Vec3.dot(self, b: Vec3) -> float` | none | Returns the 3D dot product between `self` and `b` |
| 569 | `Vec3.cross(self, b: Vec3) -> Vec3` | allocates: vec | Returns the 3D cross product `self x b` |
| 578 | `Vec3.length(self) -> float` | none | Returns the Euclidean length of `self` |
| 587 | `Vec3.normalize(self) -> Vec3` | allocates: vec | Returns the unit vector along `self` (or zero vector if zero length) |
| 597 | `Vec3.scale(self, s: float) -> Vec3` | allocates: vec | Scales `self` by scalar factor `s` |
| 610 | `Vec4.dot(self, b: Vec4) -> float` | none | Returns the 4D dot product between `self` and `b` |
| 619 | `Vec4.length(self) -> float` | none | Returns the Euclidean length of `self` |
| 628 | `Vec4.normalize(self) -> Vec4` | allocates: vec | Returns the unit vector along `self` (or zero vector if zero length) |
| 642 | `Vec4.scale(self, s: float) -> Vec4` | allocates: vec | Scales `self` by scalar factor `s` |
| 657 | `min_i64(a: int, b: int) -> int` | none | Returns the smaller of two 64-bit integers |
| 670 | `max_i64(a: int, b: int) -> int` | none | Returns the larger of two 64-bit integers |
| 682 | `abs_i64(x: int) -> int` | none | Returns the absolute value of `x` |
| 696 | `clamp_i64(x: int, lo: int, hi: int) -> int` | none | Clamps integer `x` to the inclusive range `[lo, hi]` |
| 710 | `gcd(a0: int, b0: int) -> int` | none | Computes the greatest common divisor of `a0` and `b0` |
| 732 | `lcm(a: int, b: int) -> int` | none | Computes the least common multiple of `a` and `b` (0 if either is 0) |
| 744 | `is_pow2(x: int) -> int` | none | Returns `1` if `x` is a positive power of two, else `0` |
| 756 | `next_pow2(x: int) -> int` | none | Returns the smallest power of two greater than or equal to `x` (minimum 1) |
| 775 | `inverse_lerp(a: float, b: float, v: float) -> float` | none | Returns normalized interpolation parameter `t` such that `lerp(a, b, t) == v` |
| 790 | `smoothstep(edge0: float, edge1: float, x: float) -> float` | none | Evaluates cubic Hermite smoothstep interpolation on `[edge0, edge1]` |
| 804 | `approx_eq(a: float, b: float, eps: float) -> int` | none | Returns `1` if `\|a - b\| <= eps`, else `0` |
| 821 | `is_nan(x: float) -> int` | none | Returns `1` if `x` is NaN, else `0` |
| 833 | `is_inf(x: float) -> int` | none | Returns `1` if `x` is positive or negative infinity, else `0` |

#### std/tensor.r

| line | item | allocation | what it does |
|---|---|---|---|
| 16 | struct `Tensor {data: f64_buf, shape: i64_buf, stride: i64_buf, offset: int, count: int}` | | Strided Tensor (`Tensor`) |
| 22 | `invalid_tensor() -> Tensor` | allocates: buf, Tensor | Returns an empty invalid `Tensor` sentinel (`count == 0`) |
| 36 | `shape_count(shape: i64_buf) -> int` | none | Validates a tensor `shape` (rank 1..8) and computes total element count |
| 54 | `tensor_valid(t: Tensor) -> int` | none | Validates `t`'s shape, signed strides, offset, and backing buffer bounds |
| 87 | `tensor_view(mut data: f64_buf, shape: i64_buf, offset: int) -> Tensor` | allocates: buf, Tensor | Creates a row-major `Tensor` view borrowing `data` at element `offset` |
| 126 | `tensor(mut data: f64_buf, shape: i64_buf) -> Tensor` | allocates: buf, Tensor |  |
| 140 | `tensor2(mut data: f64_buf, a: int, b: int) -> Tensor` | allocates: buf, Tensor | Convenience constructor for a 2D `a x b` tensor borrowing `data` |
| 158 | `tensor3(mut data: f64_buf, a: int, b: int, c: int) -> Tensor` | allocates: buf, Tensor | Convenience constructor for a 3D `a x b x c` tensor borrowing `data` |
| 179 | `tensor4(mut data: f64_buf, a: int, b: int, c: int, d: int) -> Tensor` | allocates: buf, Tensor | Convenience constructor for a 4D `a x b x c x d` tensor borrowing `data` |
| 202 | `tensor_offset(t: Tensor, indices: i64_buf) -> int` | none | Computes linear buffer offset into `t.data` for multi-dimensional `indices` |
| 220 | `is_contiguous(t: Tensor) -> int` | none | Checks whether `t` has standard dense row-major strides |
| 236 | `reshape(mut t: Tensor, shape: i64_buf) -> Tensor` | allocates: buf, Tensor | Returns a zero-copy view of contiguous tensor `t` with a new `shape` |
| 251 | `copy_layout(mut t: Tensor) -> Tensor` | allocates: buf, Tensor | Clones `t`'s shape and stride metadata while sharing the underlying `data` buffer |
| 272 | `swap_axes(mut t: Tensor, a: int, b: int) -> Tensor` | allocates: buf, Tensor | Returns a zero-copy transposed view with axes `a` and `b` swapped |
| 294 | `slice_axis(mut t: Tensor, axis: int, first: int, limit: int) -> Tensor` | allocates: Tensor | Returns a zero-copy slice along `axis` restricted to half-open range `[first, limit)` |
| 315 | `reverse_axis(mut t: Tensor, axis: int) -> Tensor` | allocates: Tensor | Returns a zero-copy view with `axis` reversed using a negative stride |
| 334 | `pack_tensor(t: Tensor) -> Tensor` | allocates: buf | Materializes a fresh contiguous `Tensor` copy from any valid strided view `t` |
| 390 | `tensor_matrix(mut t: Tensor) -> Matrix` | allocates: buf, Matrix | Converts a rank-2 tensor `t` into a `Matrix`, packing non-contiguous data if needed |

#### std/pipe.r

| line | item | allocation | what it does |
|---|---|---|---|
| 14 | struct `CancelToken {cancelled: int, budget_bytes: int, used_bytes: int, parent: CancelToken, has_parent: int, deadline_ns: int}` | | Hierarchical Cancellation Token (`CancelToken`) |
| 30 | struct `PipeQueue {data: f64_buf, head: int, count: int, cap: int, limit: int, policy: int, pushed: int, popped: int, dropped: int}` | | Bounded Pipeline Queue (`PipeQueue`) |
| 39 | `cancel_token(budget_bytes: int) -> CancelToken` | allocates: CancelToken | Creates a root cancellation token with an optional byte budget |
| 52 | `cancel_child(mut parent: CancelToken, budget_bytes: int) -> CancelToken` | allocates: CancelToken | Creates a child cancellation token linked to `parent` with its own byte budget |
| 64 | `cancel_timeout(ms: int) -> CancelToken` | allocates: CancelToken | Creates a cancellation token that automatically expires after `ms` milliseconds |
| 78 | `cancel_after(mut parent: CancelToken, ms: int) -> CancelToken` | allocates: CancelToken | Creates a child token linked to `parent` that expires after `ms` milliseconds |
| 92 | `cancel_trigger(mut t: CancelToken) -> int` | none, writes argument | Manually triggers cancellation on token `t` |
| 104 | `cancel_check(t: CancelToken) -> int` | none | Checks whether `t` or any ancestor (up to depth 32) is cancelled, over budget, or expired |
| 134 | `cancel_can_charge(mut t: CancelToken, bytes: int) -> int` | none, writes argument | Checks if charging `bytes` fits within `t` and all ancestor budgets (cancels overflowing node) |
| 158 | `cancel_apply_charge(mut t: CancelToken, bytes: int) -> int` | none, writes argument | Adds `bytes` to `used_bytes` on `t` and every ancestor token |
| 186 | `cancel_charge(mut t: CancelToken, bytes: int) -> int` | none, writes argument | Verifies status and budget then atomically charges `bytes` across `t` and its ancestors |
| 210 | `cancel_budget(t: CancelToken) -> int` | none | Returns the configured byte budget on `t` (`0` means unlimited) |
| 223 | `cancel_set_budget(mut t: CancelToken, budget_bytes: int) -> int` | none, writes argument | Updates the byte budget on `t` when `budget_bytes >= 0` |
| 236 | `cancel_used(t: CancelToken) -> int` | none | Returns the total bytes currently charged to `t` |
| 251 | `pipe_queue(cap: int, policy: int) -> PipeQueue` | allocates: buf, PipeQueue | Allocates a bounded `PipeQueue` with capacity `cap` and overflow `policy` (`0..2`) |
| 272 | `pipe_len(q: PipeQueue) -> int` | none | Returns the current number of buffered elements in `q` |
| 284 | `pipe_cap(q: PipeQueue) -> int` | none | Returns the backing ring-buffer capacity of `q` |
| 293 | `pipe_limit(q: PipeQueue) -> int` | none | Returns the active soft high-water limit (`<= cap`) of `q` |
| 306 | `pipe_set_limit(mut q: PipeQueue, limit: int) -> int` | none, writes argument | Sets the soft high-water `limit` (`1..cap`) on `q` |
| 319 | `pipe_policy(q: PipeQueue) -> int` | none | Returns the active overflow policy (`0`, `1`, or `2`) of `q` |
| 332 | `pipe_set_policy(mut q: PipeQueue, policy: int) -> int` | none, writes argument | Updates the overflow `policy` (`0..2`) on `q` |
| 345 | `pipe_pushed(q: PipeQueue) -> int` | none | Returns total items accepted into `q` |
| 354 | `pipe_popped(q: PipeQueue) -> int` | none | Returns total items popped from `q` |
| 363 | `pipe_dropped(q: PipeQueue) -> int` | none | Returns total items dropped by `q` overflow policies |
| 372 | `pipe_stats(q: PipeQueue) -> i64_buf` | allocates: buf | Returns a unified counters snapshot of `q` as `[pushed, popped, dropped, queued]` |
| 392 | `pipe_push(mut q: PipeQueue, value: float) -> int` | none, writes argument | Pushes `value` into `q`, enforcing high-water `limit` and overflow policy |
| 427 | `pipe_push_ct(mut q: PipeQueue, value: float, ct: CancelToken) -> int` | none, writes argument | Pushes `value` into `q` only if cancellation token `ct` is still active |
| 444 | `pipe_pop_into(mut q: PipeQueue, mut out: f64_buf, pos: int) -> int` | none, writes argument | Pops the oldest value from `q` into `out[pos]` |
| 464 | struct `PipeQueueBuilder { cap: int, policy: int, limit: int }` | | Pipeline Queue Builder (`PipeQueueBuilder`) |
| 473 | `pipe_builder(cap: int) -> PipeQueueBuilder` | allocates: PipeQueueBuilder | Starts a fluent `PipeQueue` builder with ring capacity `cap` |
| 494 | struct `CancelBuilder { budget: int, timeout: int }` | | Cancellation Token Builder (`CancelBuilder`) |
| 500 | `cancel_builder() -> CancelBuilder` | allocates: CancelBuilder | Starts a fluent `CancelToken` builder |

#### packages/gfx/src/gfx2d.r

| line | item | allocation | what it does |
|---|---|---|---|
| 14 | struct `Canvas {width: int, height: int, pixels: u8_buf}` | | 2D RGBA8 Canvas (`Canvas`) |
| 27 | `canvas(width: int, height: int) -> Canvas` | allocates: buf, Canvas | Allocates a blank RGBA8 `Canvas` of dimensions `width x height` |
| 42 | `canvas_valid(c: Canvas) -> int` | none | Checks whether `c` has valid dimensions and `len(c.pixels) == 4 * width * height` |
| 53 | `color_byte(x: int) -> int` | none | Clamps an integer color channel value `x` to `[0, 255]` |
| 69 | `rgba(r: int, g: int, b: int, a: int) -> int` | none | Packs clamped `(r, g, b, a)` channels into a little-endian RGBA8 `int` |
| 82 | `rgb(r: int, g: int, b: int) -> int` | none | Packs clamped opaque `(r, g, b)` channels with alpha `255` |
| 95 | `clear(mut c: Canvas, color: int) -> int` | none, writes argument | Fills the entire canvas `c` with `color` using exponential doubling copies |
| 120 | `pixel(c: Canvas, x: int, y: int) -> int` | none | Reads the packed RGBA8 pixel at `(x, y)` |
| 138 | `put_pixel(mut c: Canvas, x: int, y: int, color: int) -> int` | none, writes argument | Alpha-blends `color` onto canvas `c` at `(x, y)` with bounds clipping |
| 174 | `line(mut c: Canvas, a: Vec2, b: Vec2, color: int) -> int` | none, writes argument | Clips and rasterizes a 2D line segment from `a` to `b` onto canvas `c` |
| 225 | `fill_rect(mut c: Canvas, origin: Vec2, size: Vec2, color: int) -> int` | none, writes argument | Fills an axis-aligned rectangle `(origin, size)` onto canvas `c`, clipped to bounds |
| 261 | `fill_circle(mut c: Canvas, center: Vec2, radius: float, color: int) -> int` | none, writes argument | Fills a rasterized circle centered at `center` with `radius` onto canvas `c` |
| 322 | `png_be32(mut data: u8_buf, p: int, x: int) -> int` | none, writes argument | Writes 32-bit unsigned integer `x` in big-endian byte order at `data[p..p+4]` |
| 340 | `png_chunk(mut data: u8_buf, p: int, n: int) -> int` | none, writes argument | Finalizes a PNG chunk starting at offset `p` with payload length `n` and CRC32 |
| 356 | `png_bytes(c: Canvas) -> u8_buf` | allocates: buf | Encodes valid canvas `c` into an uncompressed lossless RGBA PNG byte buffer |
| 414 | `save_png(c: Canvas, path: str) -> int` | allocates: buf | Encodes canvas `c` and writes a new PNG file at `path` (requires `--io`) |
| 495 | `png_bytes_compressed(c: Canvas) -> u8_buf` | allocates: buf |  |
| 621 | `save_png_compressed(c: Canvas, path: str) -> int` | allocates: buf | Encodes canvas `c` with zlib deflate + PNG Sub filter and writes a new PNG file at `path` |

#### packages/gfx/src/gfx3d.r

| line | item | allocation | what it does |
|---|---|---|---|
| 19 | struct `Camera3 { eye: Vec3, forward: Vec3, right: Vec3, up: Vec3, focal: float, near: float, far: float, valid: int }` | | Perspective Camera (`Camera3`) |
| 32 | struct `Projected3 {xy: Vec2, depth: float, visible: int}` | | Projected Screen Point (`Projected3`) |
| 42 | struct `Ray3 {origin: Vec3, dir: Vec3, valid: int}` | | 3D Picking Ray (`Ray3`) |
| 56 | `look_at(eye: Vec3, target: Vec3, up: Vec3, fov_y: float, near: float, far: float) -> Camera3` | allocates: Camera3, vec | Builds a perspective camera at `eye` looking toward `target` |
| 74 | `rotate_y(v: Vec3, angle: float) -> Vec3` | allocates: vec | Rotates a 3D vector around the Y axis by `angle` radians |
| 88 | `view3(camera: Camera3, p: Vec3) -> Vec3` | allocates: vec | Transforms world point `p` into camera view space (`z` along view forward) |
| 102 | `screen3(c: Canvas, camera: Camera3, v: Vec3) -> Vec2` | allocates: vec | Maps view-space point `v` (`v.z > 0`) onto 2D pixel coordinates on canvas `c` |
| 116 | `project3(c: Canvas, camera: Camera3, p: Vec3) -> Projected3` | allocates: Projected3, vec | Projects world point `p` into canvas coordinates, depth `[0, 1]`, and visibility flag |
| 141 | `line3(mut c: Canvas, camera: Camera3, a: Vec3, b: Vec3, color: int) -> int` | allocates: vec | Draws a 3D world-space segment from `a` to `b` clipped against `[near, far]` and canvas `c` |
| 172 | `ray3(c: Canvas, camera: Camera3, sx: float, sy: float) -> Ray3` | allocates: Ray3, vec | Casts a world-space picking ray through canvas pixel `(sx, sy)` |
| 197 | `ray_triangle3(ray: Ray3, a: Vec3, b: Vec3, c: Vec3) -> float` | allocates: vec | Computes Moller-Trumbore ray-triangle hit distance |

#### packages/gfx/src/transform3.r

| line | item | allocation | what it does |
|---|---|---|---|
| 15 | struct `Quat {x: float, y: float, z: float, w: float}` | | Unit Quaternion (`Quat`) |
| 27 | struct `Transform3 {x: Vec3, y: Vec3, z: Vec3, origin: Vec3, valid: int}` | | 3D Affine Transform (`Transform3`) |
| 36 | `finite3(p: Vec3) -> int` | none | Checks whether all three components of `p` are finite |
| 51 | `quat(x: float, y: float, z: float, w: float) -> Quat` | allocates: Quat | Constructs a normalized unit quaternion from `(x, y, z, w)` |
| 64 | `quat_valid(q: Quat) -> int` | none | Checks whether quaternion `q` has unit norm within tolerance `1e-12` |
| 80 | `axis_angle(axis: Vec3, angle: float) -> Quat` | allocates: Quat | Builds a rotation quaternion around `axis` by `angle` radians |
| 98 | `quat_mul(a: Quat, b: Quat) -> Quat` | allocates: Quat | Multiplies two unit quaternions (`a` applied after `b`) |
| 117 | `rotate3(q: Quat, v: Vec3) -> Vec3` | allocates: vec | Rotates 3D vector `v` by unit quaternion `q` |
| 134 | `basis3(x: Vec3, y: Vec3, z: Vec3, origin: Vec3) -> Transform3` | allocates: Transform3 | Builds a `Transform3` directly from basis column vectors and `origin` |
| 143 | `identity3() -> Transform3` | allocates: vec | Returns the 3D identity transform |
| 151 | `invalid_transform3() -> Transform3` | allocates: Transform3 | Returns an invalid `Transform3` sentinel (`valid == 0`) |
| 167 | `transform3(position: Vec3, rotation: Quat, scale: Vec3) -> Transform3` | allocates: vec | Constructs a TRS `Transform3` from `position`, `rotation` quaternion, and non-uniform `scale` |
| 181 | `transform_direction3(t: Transform3, v: Vec3) -> Vec3` | allocates: vec | Transforms direction vector `v` by the linear 3x3 part of `t` (ignoring translation) |
| 195 | `transform_point3(t: Transform3, p: Vec3) -> Vec3` | allocates: vec | Applies full affine transform `t` to point `p` |
| 210 | `compose3(a: Transform3, b: Transform3) -> Transform3` | allocates: Transform3 | Composes transforms `a` and `b` (`a * b`, applying `b` first then `a`) |
| 226 | `inverse3(t: Transform3) -> Transform3` | allocates: vec | Computes the inverse of affine transform `t` |
| 248 | `transform_normal3(t: Transform3, normal: Vec3) -> Vec3` | allocates: vec | Transforms and re-normalizes a surface normal vector using the inverse transpose of `t` |
| 264 | `camera_transform3(camera: Camera3) -> Transform3` | allocates: vec | Builds the world-to-view rigid transform for `camera` |
| 288 | `transform_points3_into(t: Transform3, src: f64_buf, mut out: f64_buf) -> int` | none, writes argument | Transforms packed `[x, y, z, ...]` triples from `src` into `out` (in-place allowed) |

#### packages/gfx/src/mesh.r

| line | item | allocation | what it does |
|---|---|---|---|
| 15 | struct `Mesh3 {positions: f64_buf, indices: i64_buf, vertices: int, triangles: int}` | | Indexed Triangle Mesh (`Mesh3`) |
| 25 | struct `Bounds3 {min: Vec3, max: Vec3, valid: int}` | | 3D Bounding Box (`Bounds3`) |
| 34 | struct `Frame3 {color: Canvas, depth: f64_buf}` | | Software 3D Render Target (`Frame3`) |
| 43 | struct `Light3 {toward: Vec3, ambient: float}` | | Directional Light (`Light3`) |
| 52 | `mesh_valid(m: Mesh3) -> int` | none | Validates vertex/index buffer lengths, finiteness, and index bounds on `m` |
| 71 | `mesh3(mut positions: f64_buf, mut indices: i64_buf) -> Mesh3` | allocates: Mesh3 | Builds a `Mesh3` borrowing `positions` (`3*V`) and `indices` (`3*T`) |
| 86 | `mesh_tensor3(mut t: Tensor, mut indices: i64_buf) -> Mesh3` | allocates: buf | Builds a `Mesh3` from an `N x 3` vertex position tensor `t` and triangle `indices` |
| 101 | `bounds3(m: Mesh3) -> Bounds3` | allocates: Bounds3, vec | Computes the axis-aligned bounding box of `m` |
| 133 | `quad_indices(mut ids: i64_buf, p: int, a: int, b: int, c: int, d: int) -> int` | none, writes argument | Writes two triangle index triples `(a, b, c)` and `(a, c, d)` at `ids[p..p+6]` |
| 150 | `box3(size: Vec3) -> Mesh3` | allocates: buf | Generates a centered axis-aligned box `Mesh3` of dimensions `size` |
| 175 | `frame3(mut c: Canvas) -> Frame3` | allocates: buf, Frame3 | Creates a `Frame3` wrapping canvas `c` with a cleared depth buffer (`2.0`) |
| 192 | `frame_valid(f: Frame3) -> int` | none | Checks whether `f.color` is valid and `f.depth` matches its pixel count |
| 207 | `clear3(mut f: Frame3, color: int) -> int` | none, writes argument | Clears `f.color` with `color` and resets `f.depth` to `2.0` |
| 221 | `light3(toward: Vec3, ambient: float) -> Light3` | allocates: Light3 | Constructs a normalized directional `Light3` with clamped `[0, 1]` ambient term |
| 232 | `clip_vertices3() -> Vec3[]` | allocates: array, vec | Allocates a 6-vertex scratch polygon array for near/far plane triangle clipping |
| 252 | `clip_plane3(src: Vec3[], n: int, mut dst: Vec3[], z: float, near: int) -> int` | allocates: vec | Sutherland-Hodgman clips polygon `src[0..n)` against plane `z` |
| 286 | `smallest3(a: float, b: float, c: float) -> float` | none | Returns the minimum of three floats `a`, `b`, and `c` |
| 300 | `largest3(a: float, b: float, c: float) -> float` | none | Returns the maximum of three floats `a`, `b`, and `c` |
| 316 | `raster3(mut f: Frame3, a: Vec3, b: Vec3, c: Vec3, color: int) -> int` | none, writes argument | Rasterizes a screen-space triangle `(a, b, c)` into `f` with depth testing |
| 382 | `shade3(a: Vec3, b: Vec3, c: Vec3, toward: Vec3, ambient: float, color: int) -> int` | none | Computes flat Lambert + ambient shaded RGBA color for triangle `(a, b, c)` |
| 404 | struct `ClipScratch3 {a: Vec3[], b: Vec3[]}` | | Triangle Clip Scratch Buffers (`ClipScratch3`) |
| 410 | `clip_scratch3() -> ClipScratch3` | allocates: ClipScratch3 | Allocates a reusable pair of 6-vertex clip scratch polygons |
| 431 | `draw_mesh3_with_clip(mut f: Frame3, camera: Camera3, m: Mesh3, t: Transform3, color: int, light: Light3, mut scratch: f64_buf, mut clip: ClipScratch3) -> int` | allocates: vec | Transforms, clips, shades, and rasterizes mesh `m` using caller-supplied vertex and clip buffers |
| 490 | `draw_mesh3_into(mut f: Frame3, camera: Camera3, m: Mesh3, t: Transform3, color: int, light: Light3, mut scratch: f64_buf) -> int` | allocates: ClipScratch3 | Transforms, clips, shades, and rasterizes mesh `m` using caller-supplied `scratch` buffer |
| 507 | `draw_mesh3(mut f: Frame3, camera: Camera3, m: Mesh3, t: Transform3, color: int, light: Light3) -> int` | allocates: buf | Transforms, shades, clips, and rasterizes mesh `m` into `f` using a temporary vertex buffer |

#### packages/llm/src/llm.r

| line | item | allocation | what it does |
|---|---|---|---|
| 16 | `argmax(scores: f64_buf) -> int` | none | Finds the index of the maximum finite element in `scores` |
| 37 | `softmax_into(scores: f64_buf, mut out: f64_buf) -> int` | none, writes argument | Computes numerically stable softmax of `scores` into `out` (in-place allowed) |
| 62 | `softmax(scores: f64_buf) -> f64_buf` | allocates: buf | Allocates and returns softmax probabilities for `scores` |
| 75 | `silu(x: float) -> float` | none | Evaluates the SiLU (Swish) activation `x * sigmoid(x)` |
| 94 | `rms_norm_into(x: f64_buf, weight: f64_buf, epsilon: float, mut out: f64_buf) -> int` | none, writes argument | Applies RMSNorm (`weight * x / rms(x, epsilon)`) writing into `out` |
| 129 | `rms_norm(x: f64_buf, weight: f64_buf, epsilon: float) -> f64_buf` | allocates: buf | Allocates and returns the RMSNorm output for `x` |
| 148 | `rope_into(mut x: f64_buf, pos: int, base: float) -> int` | none, writes argument | Applies rotary positional embedding (RoPE) in place at sequence index `pos` |
| 180 | `swiglu_into(gate: f64_buf, up: f64_buf, mut out: f64_buf) -> int` | none, writes argument | Computes `silu(gate) * up` element-wise into `out` |
| 206 | `top_tokens(logits: f64_buf, k: int) -> i64_buf` | allocates: buf | Selects the top `k` token indices by score in `logits` (ties break toward lower IDs) |
| 239 | `attention(query: f64_buf, keys: Matrix, values: Matrix, visible: int) -> f64_buf` | allocates: buf | Evaluates single-head scaled dot-product attention over the first `visible` rows |
| 272 | `gelu(x: float) -> float` | none | Evaluates exact Gaussian Error Linear Unit `0.5 * x * (1 + erf(x / sqrt(2)))` |
| 283 | `gelu_tanh(x: float) -> float` | none | Evaluates the tanh GELU approximation `0.5 * x * (1 + tanh(sqrt(2/pi) * (x + 0.044715 * x^3)))` |
| 302 | `layer_norm_into(x: f64_buf, weight: f64_buf, bias: f64_buf, epsilon: float, mut out: f64_buf) -> int` | none, writes argument | Applies LayerNorm `((x - mean) / sqrt(var + epsilon)) * weight + bias` into `out` (in-place allowed) |
| 340 | `layer_norm(x: f64_buf, weight: f64_buf, bias: f64_buf, epsilon: float) -> f64_buf` | allocates: buf | Allocates and returns LayerNorm output for `x` |
| 358 | `embedding_lookup_into(table: Matrix, token_id: int, mut out: f64_buf) -> int` | none, writes argument | Copies embedding row `token_id` from `[vocab, dim]` `table` into `out` |
| 382 | `vec_add_into(a: f64_buf, b: f64_buf, mut out: f64_buf) -> int` | none, writes argument | Computes element-wise vector sum `a + b` into `out` (in-place allowed) |
| 407 | `rope_neox_into(mut x: f64_buf, n_heads: int, head_dim: int, pos: int, base: float) -> int` | none, writes argument | Applies NeoX split-half RoPE `(i, i + head_dim/2)` in place across `n_heads` heads |
| 443 | `rope_heads_into(mut x: f64_buf, n_heads: int, head_dim: int, pos: int, base: float) -> int` | none, writes argument | Applies interleaved pair RoPE `(2*i, 2*i + 1)` in place across `n_heads` heads |
| 471 | struct `LlmRng {state: int}` | | LLM Sampling PRNG |
| 480 | `llm_rng(seed: int) -> LlmRng` | allocates: LlmRng | Initializes a deterministic 48-bit sampling PRNG from `seed` |
| 491 | `llm_rng_next(mut rng: LlmRng) -> float` | none, writes argument | Advances `rng` and returns a pseudo-random uniform scalar in `[0.0, 1.0)` |
| 508 | `apply_repetition_penalty_into(mut logits: f64_buf, recent_tokens: i64_buf, penalty: float) -> int` | allocates: buf | Applies Ctrl-style repetition penalty in place across unique token IDs in `recent_tokens` |
| 546 | `sample_token(logits: f64_buf, temperature: float, top_k: int, top_p: float, min_p: float, mut rng: LlmRng) -> int` | allocates: buf | Samples a token ID from `logits` using temperature, `min_p`, `top_k`, and nucleus `top_p` |
| 730 | `f32_argmax(scores: ro f32_buf) -> int` | none | Returns the index of the maximum finite element in an `f32_buf`, or `-1` on invalid input |
| 741 | `linear_q_f32(w_f32: ro f32_buf, w_bytes: ro u8_buf, qtype: int, x: ro f32_buf, mut out: f32_buf, rows: int, cols: int) -> int` | none, writes argument | Linear projection `out = W * x` dispatching on GGML type (`0=F32`, `8=Q8_0`, `2=Q4_0`) |
| 749 | `f32_sample_token(logits: ro f32_buf, temperature: float, top_k: int, top_p: float, min_p: float, mut rng: LlmRng) -> int` | allocates: buf | Samples a token ID from `f32_buf` logits using temperature, `min_p`, `top_k`, and `top_p` |

#### packages/llm/src/kv.r

| line | item | allocation | what it does |
|---|---|---|---|
| 20 | struct `KVCache { readonly keys: Tensor, readonly values: Tensor, readonly scores: f64_buf, readonly capacity: int, length: int, readonly heads: int, readonly key_dim: int, reado` | | KV Cache |
| 38 | `kv_cache(capacity: int, heads: int, key_dim: int, value_dim: int) -> KVCache` | allocates: buf, KVCache | Allocates a KV cache for up to `capacity` tokens with `heads` KV heads |
| 66 | `kv_layout(t: Tensor, capacity: int, heads: int, width: int) -> int` | none | Validates that `t` matches a contiguous 3D `[capacity, heads, width]` KV buffer layout |
| 78 | `kv_valid(c: KVCache) -> int` | none | Validates `KVCache` invariants, tensor layouts, and non-aliasing backing buffers |
| 93 | `kv_private(c: KVCache, v: f64_buf) -> int` | none | Checks whether buffer `v` aliases internal `KVCache` storage (`keys`, `values`, or `scores`) |
| 109 | `kv_push(mut c: KVCache, key: f64_buf, value: f64_buf) -> int` | none, writes argument | Appends one finite key/value token step across all KV heads |
| 132 | `kv_truncate(mut c: KVCache, keep: int) -> int` | none, writes argument | Shrinks active prefix length of `c` to `keep` tokens and zeros freed slots |
| 153 | `kv_reset(mut c: KVCache) -> int` | none, writes argument | Clears all cached tokens in `c` (`keep = 0`) without reallocating backing buffers |
| 172 | `kv_scores(mut c: KVCache, query: f64_buf, q_start: int, kv_head: int, scale: float) -> int` | none, writes argument | Computes scaled softmax attention weights for one query head over `0..c.length` in `c.scores` |
| 207 | `kv_output_size(c: KVCache, query: f64_buf) -> int` | none | Computes the required output buffer length for `query` against `c` |
| 233 | `kv_attention_into(mut c: KVCache, query: f64_buf, mut out: f64_buf) -> int` | none, writes argument | Runs grouped-query attention over live cache tokens writing results into `out` |
| 258 | `kv_attention_into_ct(mut c: KVCache, query: f64_buf, mut out: f64_buf, ct: CancelToken) -> int` | none, writes argument | Runs grouped-query attention into `out`, checking `ct` before each query head |
| 294 | `kv_attention(mut c: KVCache, query: f64_buf) -> f64_buf` | allocates: buf | Allocates and returns grouped-query attention output for `query` against `c` |
| 314 | `kv_step_into(mut c: KVCache, query: f64_buf, key: f64_buf, value: f64_buf, mut out: f64_buf) -> int` | none, writes argument | Appends `(key, value)` and runs attention into `out`, rolling back `c.length` on failure |
| 324 | `kv_step_into_ct(mut c: KVCache, query: f64_buf, key: f64_buf, value: f64_buf, mut out: f64_buf, ct: CancelToken) -> int` | none, writes argument | Appends `(key, value)` and runs attention unless `ct` (`CancelToken`) is cancelled |
| 351 | `kv_evict_prefix(mut c: KVCache, drop_tokens: int, sink_tokens: int) -> int` | none, writes argument | Evicts `drop_tokens` oldest non-sink tokens starting at `sink_tokens`, shifting later keys and values left |
| 378 | `kv_push_sliding(mut c: KVCache, key: f64_buf, value: f64_buf, sink_tokens: int) -> int` | none, writes argument | Appends `(key, value)` to `c`, evicting one oldest non-sink token if the cache is already at capacity |
| 404 | `kv_prefill_into(mut c: KVCache, queries: Matrix, keys: Matrix, values: Matrix, mut out: Matrix) -> int` | allocates: buf | Runs causal batched prefill across `seq` rows of `queries`, `keys`, and `values`, writing outputs into `out` |
| 453 | struct `TransformerWeights { norm_attn: f64_buf, wq: Matrix, wk: Matrix, wv: Matrix, wo: Matrix, norm_ffn: f64_buf, w_gate: Matrix, w_up: Matrix, w_down: Matrix }` | | Transformer Layer Weights |
| 471 | struct `TransformerScratch { readonly xb: f64_buf, readonly q: f64_buf, readonly k: f64_buf, readonly v: f64_buf, readonly attn_out: f64_buf, readonly proj: f64_buf, readonly gat` | | Transformer Layer Scratch |
| 487 | `transformer_scratch(dim: int, n_heads: int, n_kv_heads: int, head_dim: int, hidden_dim: int) -> TransformerScratch` | allocates: buf, TransformerScratch | Allocates reusable scratch buffers for one transformer layer decode step |
| 520 | `transformer_layer_into(mut x: f64_buf, w: TransformerWeights, mut kv: KVCache, mut sc: TransformerScratch, pos: int, rope_base: float, eps: float) -> int` | none, writes argument | Executes one pre-norm decoder layer step in place on `x` using `w`, updating `kv` at position `pos` |
| 563 | struct `KVCacheF32 { capacity: int, used: int, heads: int, head_dim: int, keys: f32_buf, values: f32_buf }` | | Float32 KV Cache (Online Softmax GQA) |
| 566 | `kv_f32_cache(capacity: int, heads: int, head_dim: int) -> KVCacheF32` | allocates: buf, KVCacheF32 | Allocates a float32 KV cache for `capacity` tokens with `heads` KV heads of width `head_dim` |
| 575 | `kv_f32_reset(mut c: KVCacheF32) -> int` | none, writes argument | Resets the float32 KV cache position to zero without freeing storage |
| 581 | `kv_f32_push(mut c: KVCacheF32, key: ro f32_buf, value: ro f32_buf) -> int` | none, writes argument | Appends one `[heads * head_dim]` key/value token slice to `c` |
| 592 | `kv_f32_attention_into(c: KVCacheF32, query: ro f32_buf, n_heads: int, mut out: f32_buf) -> int` | allocates: slice | Computes single-pass online-softmax grouped-query attention in `f32_buf` (0 heap allocations) |
| 635 | struct `QuantWeight { qtype: int, rows: int, cols: int, f32_data: readonly f32_buf, q_data: readonly u8_buf }` | | Quantized Matrix Weight (`0=F32`, `8=Q8_0`, `2=Q4_0`) |
| 638 | `qw_f32(w: ro f32_buf, rows: int, cols: int) -> QuantWeight` | allocates: buf, QuantWeight | Wraps an `f32_buf` matrix `[rows, cols]` as a `QuantWeight` |
| 643 | `qw_q8_0(w: ro u8_buf, rows: int, cols: int) -> QuantWeight` | allocates: buf, QuantWeight | Wraps a GGML `Q8_0` byte buffer `[rows, cols]` as a `QuantWeight` |
| 648 | `qw_q4_0(w: ro u8_buf, rows: int, cols: int) -> QuantWeight` | allocates: buf, QuantWeight | Wraps a GGML `Q4_0` byte buffer `[rows, cols]` as a `QuantWeight` |
| 653 | struct `TransformerWeightsF32 { dim: int, n_heads: int, n_kv_heads: int, head_dim: int, hidden_dim: int, norm_attn: readonly f32_buf, norm_ffn: readonly f32_buf, wq: QuantWeight,` | | Float32 / Quantized Transformer Layer Weights |
| 656 | struct `TransformerScratchF32 { readonly xb: f32_buf, readonly q: f32_buf, readonly k: f32_buf, readonly v: f32_buf, readonly attn_out: f32_buf, readonly proj: f32_buf, readonly ` | | Float32 Transformer Layer Scratch Buffers |
| 659 | `transformer_scratch_f32(dim: int, n_heads: int, n_kv_heads: int, head_dim: int, hidden_dim: int) -> TransformerScratchF32` | allocates: buf, TransformerScratchF32 | Allocates reusable `f32_buf` scratch space for `transformer_layer_f32_into` |
| 673 | `transformer_layer_f32_into(mut x: f32_buf, w: TransformerWeightsF32, mut kv: KVCacheF32, mut sc: TransformerScratchF32, pos: int, rope_base: float, eps: float) -> int` | allocates: slice | Runs one `f32`/quantized pre-norm GQA + RoPE + SwiGLU decoder layer step in place on `x` |

#### packages/llm/src/gguf.r

| line | item | allocation | what it does |
|---|---|---|---|
| 6 | struct `GgufFile { valid: int, version: int, tensor_count: int, kv_count: int, alignment: int, data_offset: int, buf: readonly u8_buf, kv_name_off: i64_buf, kv_name_len: i64_buf,` | | Parsed GGUF File Index |
| 11 | struct `GgufConfig { valid: int, block_count: int, embedding_length: int, head_count: int, head_count_kv: int, feed_forward_length: int, context_length: int, vocab_size: int, rop` | | Parsed GGUF Model Hyperparameters |
| 142 | `gguf_parse(buf: ro u8_buf) -> GgufFile` | allocates: buf, GgufFile | Parses a GGUF v2/v3 header, metadata index, and tensor directory without copying weights |
| 182 | `gguf_find_kv(g: GgufFile, key: str) -> int` | none | Finds the index of metadata key `key` in `g`, or `-1` if absent |
| 191 | `gguf_meta_u64(g: GgufFile, key: str, fallback: int) -> int` | none | Reads an integer GGUF metadata value by key, returning `fallback` if missing |
| 198 | `gguf_meta_f32(g: GgufFile, key: str, fallback: float) -> float` | none | Reads an IEEE-754 float32 (or float64/integer) GGUF metadata value by key |
| 217 | `gguf_meta_str(g: GgufFile, key: str) -> str` | allocates: str | Reads a string GGUF metadata value by key, returning `""` if missing |
| 228 | `gguf_config(g: GgufFile) -> GgufConfig` | allocates: str+, GgufConfig | Extracts standard LLM transformer hyperparameters from a parsed GGUF file |
| 249 | `gguf_find_tensor(g: GgufFile, name: str) -> int` | none | Finds the tensor index matching `name`, or `-1` if not found |
| 258 | `gguf_tensor_nelems(g: GgufFile, idx: int) -> int` | none | Computes total element count of tensor `idx` |
| 271 | `gguf_tensor_nbytes(g: GgufFile, idx: int) -> int` | none | Computes exact byte length of tensor `idx` for supported GGML tensor types |
| 313 | `gguf_tensor_bytes(g: GgufFile, idx: int) -> ro u8_buf` | allocates: slice | Returns a zero-copy `readonly u8_buf` slice over tensor `idx`'s raw payload bytes |
| 323 | `gguf_tensor_f32(g: GgufFile, idx: int) -> ro f32_buf` | none | Returns a zero-copy `readonly f32_buf` view over an `F32` (`t_type == 0`) tensor |

#### packages/rand/src/bits.r

| line | item | allocation | what it does |
|---|---|---|---|
| 4 | `rand_u64(hi32: int, lo32: int) -> int` | none |  |
| 9 | `rand_lshr64(x: int, k: int) -> int` | none |  |
| 16 | `rand_rotl64(x: int, k: int) -> int` | none |  |
| 23 | `rand_rotr32(x: int, k: int) -> int` | none |  |
| 31 | `rand_u64_to_f64_unit(u: int) -> float` | none |  |
| 36 | `rand_u64_to_f64_open(u: int) -> float` | none |  |
| 40 | `rand_le_u32(b: u8_buf, off: int) -> int` | none |  |
| 44 | `rand_st_le_u32(mut b: u8_buf, off: int, v: int) -> int` | none, writes argument |  |
| 49 | `rand_le_u64(b: u8_buf, off: int) -> int` | none |  |
| 53 | `rand_st_le_u64(mut b: u8_buf, off: int, v: int) -> int` | none, writes argument |  |
| 60 | `rand_unbiased_limit63(bound: int) -> int` | none |  |
| 67 | `rand_u64_ge(a: int, b: int) -> int` | none |  |

#### packages/rand/src/prng.r

| line | item | allocation | what it does |
|---|---|---|---|
| 8 | struct `SplitMix64 { state: int }` | |  |
| 12 | `splitmix64_new(seed: int) -> SplitMix64` | allocates: SplitMix64 |  |
| 16 | `splitmix64_next_u64(mut rng: SplitMix64) -> int` | none, writes argument |  |
| 31 | struct `Xoshiro256pp { s0: int, s1: int, s2: int, s3: int }` | |  |
| 38 | `xoshiro_new(seed: int) -> Xoshiro256pp` | allocates: Xoshiro256pp |  |
| 47 | `xoshiro_from_state(s0: int, s1: int, s2: int, s3: int) -> Xoshiro256pp` | allocates: Xoshiro256pp |  |
| 54 | `xoshiro_next_u64(mut rng: Xoshiro256pp) -> int` | none, writes argument |  |
| 98 | `xoshiro_jump(mut rng: Xoshiro256pp) -> int` | none, writes argument |  |
| 109 | `xoshiro_long_jump(mut rng: Xoshiro256pp) -> int` | none, writes argument |  |
| 120 | `xoshiro_fork(mut rng: Xoshiro256pp) -> Xoshiro256pp` | allocates: Xoshiro256pp |  |
| 126 | `xoshiro_fill_bytes(mut rng: Xoshiro256pp, mut dst: u8_buf, off: int, n: int) -> int` | none, writes argument |  |
| 149 | struct `Pcg32 { state: int, inc: int }` | |  |
| 154 | `pcg32_next_u32(mut rng: Pcg32) -> int` | none, writes argument |  |
| 163 | `pcg32_new(seed: int, stream: int) -> Pcg32` | allocates: Pcg32 |  |
| 171 | `pcg32_next_u64(mut rng: Pcg32) -> int` | none, writes argument |  |
| 181 | `rng_new(seed: int) -> Xoshiro256pp` | allocates: Xoshiro256pp |  |
| 185 | `rng_next_u64(mut rng: Xoshiro256pp) -> int` | none, writes argument |  |
| 189 | `rng_next_u32(mut rng: Xoshiro256pp) -> int` | none, writes argument |  |
| 193 | `rng_bool(mut rng: Xoshiro256pp) -> int` | none, writes argument |  |
| 197 | `rng_f64(mut rng: Xoshiro256pp) -> float` | none, writes argument |  |
| 201 | `rng_f64_open(mut rng: Xoshiro256pp) -> float` | none, writes argument |  |
| 205 | `rng_f64_range(mut rng: Xoshiro256pp, lo: float, hi: float) -> float` | none, writes argument |  |
| 209 | `rng_bernoulli(mut rng: Xoshiro256pp, p: float) -> int` | none, writes argument |  |
| 218 | `rng_below(mut rng: Xoshiro256pp, bound: int) -> int` | none, writes argument |  |
| 230 | `rng_range(mut rng: Xoshiro256pp, lo: int, hi: int) -> int` | none, writes argument |  |
| 244 | `rng_range_inclusive(mut rng: Xoshiro256pp, lo: int, hi: int) -> int` | none, writes argument |  |
| 257 | `rng_fill_bytes(mut rng: Xoshiro256pp, mut dst: u8_buf, off: int, n: int) -> int` | none, writes argument |  |
| 261 | `rng_jump(mut rng: Xoshiro256pp) -> int` | none, writes argument |  |
| 265 | `rng_fork(mut rng: Xoshiro256pp) -> Xoshiro256pp` | allocates: Xoshiro256pp |  |

#### packages/rand/src/csprng.r

| line | item | allocation | what it does |
|---|---|---|---|
| 4 | struct `ChaCha20Rng { key: i64_buf, nonce: i64_buf, counter: int, buf: u8_buf, pos: int }` | |  |
| 103 | `csprng_from_key_nonce(key32: u8_buf, nonce12: u8_buf, counter: int) -> ChaCha20Rng` | allocates: buf, ChaCha20Rng |  |
| 124 | `csprng_from_seed(seed32: u8_buf) -> ChaCha20Rng` | allocates: buf |  |
| 129 | `csprng_from_u64(seed: int) -> ChaCha20Rng` | allocates: buf |  |
| 142 | `csprng_fill_bytes(mut rng: ChaCha20Rng, mut dst: u8_buf, off: int, n: int) -> int` | none, writes argument |  |
| 160 | `csprng_reseed(mut rng: ChaCha20Rng, seed32: u8_buf) -> int` | allocates: buf |  |
| 176 | `csprng_next_u32(mut rng: ChaCha20Rng) -> int` | none, writes argument |  |
| 195 | `csprng_next_u64(mut rng: ChaCha20Rng) -> int` | none, writes argument |  |
| 214 | `csprng_f64(mut rng: ChaCha20Rng) -> float` | none, writes argument |  |
| 218 | `csprng_below(mut rng: ChaCha20Rng, bound: int) -> int` | none, writes argument |  |
| 228 | `csprng_range(mut rng: ChaCha20Rng, lo: int, hi: int) -> int` | none, writes argument |  |
| 239 | `csprng_zeroize(mut rng: ChaCha20Rng) -> int` | none, writes argument |  |

#### packages/rand/src/os.r

| line | item | allocation | what it does |
|---|---|---|---|
| 3 | `rand_os_bytes(mut dst: u8_buf, off: int, n: int) -> int` | none, writes argument |  |
| 9 | `rand_os_u64() -> int` | allocates: buf |  |
| 18 | `rand_os_u32() -> int` | allocates: buf |  |
| 28 | `rand_os_below(bound: int) -> int` | allocates: buf |  |
| 44 | `rand_os_range(lo: int, hi: int) -> int` | allocates: buf |  |
| 61 | `rand_os_f64() -> float` | allocates: buf |  |
| 65 | `rand_os_hex(n_bytes: int) -> str` | allocates: buf |  |
| 83 | `rand_os_token_urlsafe(n_bytes: int) -> str` | allocates: buf, str |  |
| 112 | `rand_os_alnum(length: int) -> str` | allocates: buf, str |  |
| 145 | `rng_from_os() -> Xoshiro256pp` | allocates: buf, Xoshiro256pp |  |
| 162 | `csprng_from_os() -> ChaCha20Rng` | allocates: buf |  |

#### packages/rand/src/dist.r

| line | item | allocation | what it does |
|---|---|---|---|
| 4 | `rand_normal_std(mut rng: Xoshiro256pp) -> float` | none, writes argument |  |
| 16 | `rand_normal(mut rng: Xoshiro256pp, mean: float, stddev: float) -> float` | none, writes argument |  |
| 20 | `rand_log_normal(mut rng: Xoshiro256pp, mu: float, sigma: float) -> float` | none, writes argument |  |
| 24 | `rand_exponential(mut rng: Xoshiro256pp, lambda: float) -> float` | none, writes argument |  |
| 30 | `rand_gamma(mut rng: Xoshiro256pp, shape: float, scale: float) -> float` | none, writes argument |  |
| 56 | `rand_beta(mut rng: Xoshiro256pp, alpha: float, beta: float) -> float` | none, writes argument |  |
| 65 | `rand_cauchy(mut rng: Xoshiro256pp, loc: float, scale: float) -> float` | none, writes argument |  |
| 84 | `rand_poisson(mut rng: Xoshiro256pp, lambda: float) -> int` | none, writes argument |  |
| 104 | `rand_geometric(mut rng: Xoshiro256pp, p: float) -> int` | none, writes argument |  |
| 115 | `rand_binomial(mut rng: Xoshiro256pp, n: int, p: float) -> int` | none, writes argument |  |
| 144 | `rand_pareto(mut rng: Xoshiro256pp, scale: float, shape: float) -> float` | none, writes argument |  |
| 149 | `rand_triangular(mut rng: Xoshiro256pp, lo: float, hi: float, mode: float) -> float` | none, writes argument |  |

#### packages/rand/src/sample.r

| line | item | allocation | what it does |
|---|---|---|---|
| 7 | `rand_shuffle_i64(mut rng: Xoshiro256pp, mut buf: i64_buf, off: int, n: int) -> int` | none, writes argument |  |
| 20 | `rand_shuffle_f64(mut rng: Xoshiro256pp, mut buf: f64_buf, off: int, n: int) -> int` | none, writes argument |  |
| 33 | `rand_shuffle_u8(mut rng: Xoshiro256pp, mut buf: u8_buf, off: int, n: int) -> int` | none, writes argument |  |
| 52 | `rand_sample_indices(mut rng: Xoshiro256pp, n: int, k: int, mut out: i64_buf) -> int` | none, writes argument |  |
| 69 | `rand_reservoir_i64(mut rng: Xoshiro256pp, src: i64_buf, n: int, k: int, mut out: i64_buf) -> int` | none, writes argument |  |
| 88 | `rand_weighted_index(mut rng: Xoshiro256pp, weights: f64_buf, n: int) -> int` | none, writes argument |  |
| 113 | struct `AliasTable { prob: f64_buf, alias: i64_buf, n: int, valid: int }` | |  |
| 121 | `rand_alias_new(weights: f64_buf, n: int) -> AliasTable` | allocates: buf, AliasTable |  |
| 186 | `rand_alias_sample(mut rng: Xoshiro256pp, tab: AliasTable) -> int` | none, writes argument |  |
| 204 | `rand_bytes_to_hex(src: u8_buf, off: int, n: int) -> str` | allocates: buf, str |  |
| 217 | `rand_hex(mut rng: Xoshiro256pp, n_bytes: int) -> str` | allocates: buf |  |
| 224 | `rand_from_alphabet(mut rng: Xoshiro256pp, alphabet: str, length: int) -> str` | allocates: buf, str |  |
| 243 | `rand_alnum(mut rng: Xoshiro256pp, length: int) -> str` | allocates: buf, str |  |
