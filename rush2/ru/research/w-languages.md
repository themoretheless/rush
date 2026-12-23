# New and fashionable languages, December 2026: what to adopt

State of the facts: 2026-12-22. Goals, in order: safety, zero allocations, speed (faster than Rust), 3D, language models, unified memory, CUDA, tensors, optional machine-checked proofs, and above all comfortable control by an AI agent through a complete MCP server with code mode. The compiler emits ARM64 machine code itself, links only the system library, starts in milliseconds.

How to read this file.

- Grade of evidence: **[P]** primary source (official docs, release notes, paper, repository). **[S]** secondary source. **[I]** my inference. Vendor or author measurements are marked "author-run".
- Cost for a small compiler (my estimate, no measurement): **S** under 500 lines, **M** 500 to 2,000, **L** 2,000 to 8,000, **XL** more than that or open research.
- Decision: **ADOPT** as is, **ADAPT** a changed form, **REJECT**.
- Syntax under "ours" is a proposal, only there to show that the parts fit in one grammar.

---

## 0. The answer in ten lines

1. No language is fast by identity. On an Apple M4 Pro, hand-optimised Rust, Zig and Mojo tie on 6 of 7 kernels; on three of the seven, ordinary code differs by 2 to 4 times, which the author traces to auto-vectorisation. "Faster than Rust" must therefore mean: ordinary code gets vectors, tiles, threads and good memory layout without hand work. Room between idiomatic Rust and the best version on that machine: 1.9 to 37 times, threads included (section 2).
2. The strongest new idea of 2026 is **places with invalidation** instead of lifetimes. Mojo 1.3 (17 Dec), Ante (19 Oct), Valen (1 Oct), Flix 0.82 (17 Dec) and Rust's Polonius Alpha (4 Aug) all moved in that direction in the same half year. Adopt it as the one analysis under safety, race freedom, `noalias`, kernels and proof frames.
3. Zero allocation must be a checked property that the compiler infers, stores in the interface and shows (OxCaml), not a style.
4. Authority must be a parameter (Zig 0.16 `Io`), not a global and not an effect handler.
5. Kernels: sequential meaning first, parallel marks checked against it (Exo-GPU, Sept 2026), schedules as library functions (Exo 2, Halide, Mojo).
6. Unified memory is a named memory space, never a hidden default: automatic placement cost Futhark three orders of magnitude on one real program.
7. Proofs: contracts with three visible states (proved, checked at run time, assumed) and replayable proof files. Never drop a check without a proof.
8. For agents, the compiler's channel matters more than the syntax: stable codes, repair plans, bounded answers, a guide inside the binary, a sandboxed script mode, the same operations in CLI and MCP.
9. Keep the surface close to Rust and Python. Token-minimal syntax, JSON as source and hex as source all failed or pivoted in 2026.
10. Reject: effect handlers, implicit context allocator, refcounting as the default, unwinding, textual macros, interaction nets, whole-program automatic GPU placement.

---

## 1. State of the languages

| Language | State in December 2026 | What is new and relevant | Source |
|---|---|---|---|
| Mojo | 1.0.0 on 2026-08-11; 1.3.0 on 2026-12-17; compiler open source (Apache 2.0 with LLVM exceptions) | Conventions `imm`, `mut`, `ref`, `var`, `out`, `deinit`; interior origins across std; `enum`, `union`, `guard`, several typed `except`; list literal is a stack array; `parallelize`, layouts and accelerator API moved out of std into `max`; async, dynamic traits, private access and "mutable aliasing" not finished | [P] mojolang.org/releases/v1.3.0, mojolang.org/project/roadmap, modular.com/blog/modular-26-5-mojo-1-0-is-here |
| Zig | 0.16.0 on 2026-04-13, 0.17.0 on 2026-10-01, 0.17.1 on 2026-11-02, 0.18 in development | `std.Io` as a parameter, error sets with `Canceled`, incremental rebuild of the compiler in 65 ms, build server protocol, partial operator precedence in master (24 Oct); self-hosted aarch64 backend and Mach-O linker still to come | [P] ziglang.org/download/index.json, release notes, ziglang.org/devlog/2026 |
| Swift | 6.4 on 2026-09-15 | `borrow`/`mutate` accessors, `Ref`, `MutableRef`, `UniqueBox`, `UniqueArray`, borrowing `Iterable`, scratch buffers, cancellation shields; lifetime annotation still `@_lifetime`, experimental | [P] swift.org/blog/swift-6.4-released |
| Rust | 1.100.0 on 2026-11-12, 1.100.1 on 2026-11-27 | `Allocator` for `Vec` and `Box`, `DropGuard`, never type, Cargo cooldown; 1.98: algebraic floats, `format_into`; nightly: Polonius Alpha, new trait solver, parallel front end | [P] blog.rust-lang.org |
| Hylo | No numbered release; `hylo-new` pushed 2026-12-22, uses LLVM 23 | Value semantics, `let/inout/set/sink`, subscripts that yield | [P] hylo-lang.org, github.com/hylo-lang/hylo-new |
| Carbon | 0.1 not before the end of 2026 by its roadmap; none found | Memory-safety design follows Rust | [P] docs.carbon-lang.dev/docs/project/roadmap.html |
| Odin | dev-2026-12 | Large `#soa` work, `#no_alias` on slices, faster escape analysis | [P] odin-lang.org/news/newsletter-2026-12 |
| Jai | Closed beta, no public compiler | `#run`, `#insert`, SoA defaults; one million lines per second is a target | [S] mrphilgames.com/blog/jai-in-2026 |
| C3 | 0.8.0 to 0.8.7 in 2026 | Signed sizes, contracts, separate static analysis pass, declared feature flags | [P] c3-lang.org/blog |
| Vale, now Valen | Revival announced 2026-09-17, group borrowing working 2026-10-01 | Mutable aliasing with static invalidation; generational references "temporarily" off; calls generic Rust directly | [P] verdagon.dev/blog/golden-spike-reviving-vale-valen, /blog/boundary-memory-safety |
| Ante | Post of 2026-10-19 | "Places over lifetimes", unstable places, `Mutate` effect | [P] antelang.org/blog/safe_cyclic_mutability |
| Austral | Last push 2025-07-28 | Linear types, capability security | [P] api.github.com/repos/austral/austral |
| Inko | 0.21.1 on 2026-07-21 | Single ownership, processes; LLVM backend | [P] inko-lang.org/news |
| Gleam | 1.19.0 on 2026-10-05 | Growing language server; no longer emits Erlang source | [P] gleam.run/news |
| Roc | 0.1.0 on 2026-11-30, first numbered release, compiler rewritten in Zig | Purity inference with `!` names, static dispatch, automatic compile-time evaluation, cached tests, platforms | [P] rtfeldman.com/roc-0.1.0 |
| Koka | 3.2.9 on 2026-09-18 | Perceus, `fip`, `fbip` | [P] github.com/koka-lang/koka, koka-lang.github.io/koka/doc/book.html |
| Effekt | 0.90.0 on 2026-12-21 | Lexical handlers as capabilities; LLVM backend with constant-time one-shot capture | [P] effekt-lang.org/evolution |
| Flix | 0.82.3 on 2026-12-21 | 0.82.0 (17 Dec) replaces region effects by `Read[r]` and `Write[r]` | [P] github.com/flix/flix/releases |
| Unison | 1.0 on 2025-11-25, 1.1.0 on 2026-01-29 | Content-addressed definitions, abilities, MCP server in the tool | [P] unison-lang.org/blog/ucm110 |
| MoonBit | 1.0 release candidate, full 1.0 planned for 2027-02-18 | "Agent code mode" scripts, `moon prove` (experimental), macros run in WebAssembly, `moon fix` | [P] moonbitlang.com/blog/moonbit-1-0-rc |
| Lean 4 | 4.37.0 on 2026-12-14 | New compiler since 4.22, `grind`, `vcgen` for `do` programs, one-line failure messages | [P] lean-lang.org/doc/reference/latest/releases |
| Bend | Bend 2, moved to `bendlang/bend`, snapshot 2026-12-04 | Affine dependent types, `law` and `def`, C, Metal and CUDA output; **no interaction nets any more** | [P] github.com/bendlang/bend, paper BendRT |
| Futhark | 0.30.1 on 2026-12-14; 1.0 being prepared | Full flattening (31 Jul), `#[cpu_function]` (2 Oct), WebGPU backend | [P] futhark-lang.org/blog |
| Dex | Research, last push 2026-01-05 | Typed index sets | [P] github.com/google-research/dex-lang |
| Triton | 3.9.0 on 2026-10-27 | Block pointers removed in favour of tensor descriptors; implicit FMA fusion will be off by default in 3.10; Tile IR backend is a separate project | [P] github.com/triton-lang/triton/releases/tag/v3.9.0 |
| Halide | 22.1.0 on 2026-10-31 | Algorithm and schedule stay separate | [P] github.com/halide/Halide/releases |
| Exo | Exo 2 (ASPLOS 2025), Exo-GPU paper 2026-09-14 | Schedules in user libraries; checked GPU synchronisation | [P] arxiv.org/abs/2411.07211, arxiv.org/abs/2609.16389 |
| Taichi | Successor "Quadrants" forked June 2025, compiles to CUDA, Metal, Vulkan, AMD, CPU | Register-resident 16x16 and 32x32 tiles, layout per tensor | [P] github.com/Genesis-Embodied-AI/quadrants |
| Chapel | 2.11 on 2026-12-10 | Parallelism and locality stay separate concepts; rejects a dynamic library built with a different configuration | [P] chapel-lang.org/blog/posts/announcing-chapel-2.11 |
| Elixir | 1.20 on 2026-06-03 | Type inference for the whole language without annotations; reports only bugs that are certain | [P] elixir-lang.org/blog/2026/06/03/elixir-v1-20-0-released |
| OxCaml | 5.4.0+ox9 | Modes, `[@zero_alloc]`, unboxed records, `or_null`; no upstreaming plan found | [P] oxcaml.org/documentation |
| Verse | Inside Unreal Engine; UE6 early access planned for the end of 2027 | Every function is a transaction; `sync`, `race`, `rush`, `branch` | [S] |
| Cangjie | 1.1.3 (LTS 1.0.5); 1.2.1 STS on its site | Garbage collected; agent DSL; effect handlers experimental | [S] en.wikipedia.org/wiki/Cangjie_(programming_language), cangjie-lang.cn |
| Rue | Trunk of 2026-12-19 | No LLVM, direct x86-64 and ARM64 code; 995 of 1,003 spec rules traced to tests; written mostly by models | [P] rue-lang.dev |
| Rattle | Repository created 2026-12-17, research preview | Rust-like, proof obligations instead of run-time checks, proofs down to executable bytes, x86-64 Linux only | [P] github.com/anthropics/rattle |
| Truss | 2026-11-30, prototype | Contract and provider split, replayed proofs, ARM64 macOS | [P] github.com/finiteloop/truss |

---

## 2. Evidence about speed (use these numbers when you set targets)

**2.1 The three-language ladder.** One author, one Apple M4 Pro (8P+4E), 2026-08-20, Mojo 1.0.0, rustc 1.95.0, Zig 0.16.0, seven kernels, five effort levels ([P] github.com/lunebit/mojo-rust-zig-bench). Times in ms.

| Kernel | Rust idiomatic | Zig idiomatic | Mojo idiomatic | Best of the three, hand-optimised | Rust: idiomatic over its own best |
|---|---:|---:|---:|---:|---:|
| polynomial, no memory | 11.33 | 23.99 | 92.67 | 0.62 (Mojo) | 15x |
| memory bandwidth | 4.40 | 9.26 | 9.51 | 2.23 (Mojo) | 1.9x |
| reductions with f64 accumulator | 21.00 | 20.37 | 20.54 | 1.08 (Mojo) | 18x |
| 4096x4096 transpose | 73.47 | 73.27 | 73.98 | 1.98 (Mojo) | 37x |
| 1024 matmul | 65.68 | 274.19 | 276.66 | 10.25 (Mojo) | 5.9x |
| Mandelbrot | 502.86 | 503.68 | 474.73 | 17.63 (Rust) | 29x |

What follows for the design:

- The compilers tie at the top. A new code generator cannot beat Rust there by much; where it ties, report a tie and say why (same instructions, memory bound).
- The gap that a language can close is the last column. It needs: data-parallel loops that split over threads, reductions that may reassociate, a tiled transpose and matmul in the library, SoA layout, padding away from power-of-two strides.
- Mojo wins two kernels through a hidden default: fused multiply-add across statements. With strict floats its polynomial goes from 0.62 to 1.17 ms (slower than Rust's 0.75), and its Mandelbrot iteration total differs from the exact one by 4,090 out of 283 million. So speed from relaxed floats must be visible in the source.
- Zig 0.16 emitted no NEON for plain loops. Its release notes confirm that LLVM loop vectorisation is off in 0.16 and 0.17 because of a miscompilation and returns in 0.18 ([P] ziglang.org/download/0.17.0/release-notes.html). Lesson: keep a test that counts vector instructions in key loops.
- A matrix 8 columns wider than 4,096 transposes 2.3 times faster (cache-set conflicts). Odin found the same for SoA columns: staggering them made an 18-column sum 4 times faster ([P] odin newsletter, Dec 2026).

**2.2 Rust against OxCaml, same algorithm** ([P] chief.sc/rust-vs-oxcaml, 2026-10-08, author-run, 18-core Xeon). OxCaml led by 15 to 30 percent until Rust adopted the same table pre-sizing; then Rust was 20 to 28 percent faster than before and led on large sizes. The design choice mattered more than the language. Rehashing under growth was the cost, not lock contention. Consequence: `with_capacity` hints and size prediction belong in the standard containers.

**2.3 Pure functional languages approach C but do not pass it with the same algorithm.** Roc's DEFLATE has a median slowdown against libdeflate of 2.6 percent on an M1 and 8.9 percent on a Ryzen 3900X; its Redis client reaches 91 to 96 percent of redis-rs; one Roc web platform reaches 73 to 96 percent of axum ([P] rtfeldman.com/roc-0.1.0, 2026-11-30, community-run). Bend 2 runs within 0.8 to 1.5 times of C on twelve benchmarks on an Apple M4 Max ([P] BendRT paper, 2026-08-31, author-run); a later hashmap test was 4.4 times slower ([S] ai.satyajit.si/articles/bend-2, 2026-12-07). Refcount reuse is a fine default for a friendly language and the wrong default for "faster than Rust".

**2.4 GPU on the same class of machine as ours (M4 Max, Metal).** Bend 2, seconds: n-body 4.89 on one thread, 0.43 on sixteen, 0.08 on the GPU; Game of Life 5.46, 0.48, 0.08; n-queens 5.51, 0.46, **1.24**; symbolic regression 3.31, 0.29, **0.54**. So the integrated GPU is 5 to 6 times faster than sixteen threads on uniform work and 2 to 3 times slower on divergent work. The library must choose the processor per algorithm and must say so.

**2.5 Compile speed is part of speed.** Zig with its own linker: 14 s first build of the compiler, then 65 ms per edit ([P] 0.16.0 notes). Rust's parallel front end cuts `check` by up to 44 percent at 8 threads but makes the order of diagnostics nondeterministic ([P] blog.rust-lang.org/2026/11/16). Polonius Alpha costs up to 2 to 3 times more on borrow-heavy crates ([P] blog.rust-lang.org/2026/08/04).

---

## 3. Feature catalogue

### 3.1 Types and data layout

#### T1. Struct-of-arrays as a layout of the array type
- **Origin**: Jai, Odin `#soa`; Taichi and Quadrants (layout per tensor); Zig 0.17 returns reflection data in this form.
- **Problem**: hot loops read two fields of a twenty-field record; 3D scenes, particles, token batches.
- **Syntax**: Odin `ps: #soa[dynamic]Particle`, then `ps[i].pos`. Ours: `ps: soa[Particle]`, same element syntax as a normal array.
- **Run time**: zero if the header is read once per loop and columns are staggered.
- **Compiler cost**: M. Layout in the type, `a[i].f` becomes a column access, no address for a whole element.
- **Interaction**: a reference to a whole element does not exist (O2 must reject it or build a row view); each column is a clean GPU buffer (G5); reflection gives the columns (M3).
- **Evidence**: Odin dev-2026-12, author-run: 4x from staggering, 12x faster append, 2.7 to 3.6x from vectorising across elements, 4.4 to 5.9x from reading the header once ([P] github.com/odin-lang/Odin/releases/tag/dev-2026-12).
- **Decision**: **ADOPT**, with staggered columns from the first version.

#### T2. SIMD vectors as ordinary values
- **Origin**: Mojo `SIMD[DType, N]`, Zig `@Vector`, Rust portable SIMD (no stabilisation in the notes of 1.93 to 1.100), Rattle `Simd<T, N>`.
- **Problem**: auto-vectorisation is fragile; intrinsics are not portable.
- **Syntax**: Mojo `SIMD[.float32, 8](0)`. Ours: `simd[f32, 8]`, `lanes(f32)` at compile time, `v.sum()`, masks as `mask[8]`.
- **Run time**: zero, passed in vector registers.
- **Compiler cost**: M to L. Splitting widths that the processor lacks, masks, shuffles; NEON, then SME, then AVX2 and AVX-512.
- **Interaction**: the unit of G4 tiles and of T1 column loops; generic functions over `N` need M4.
- **Evidence**: at the "explicit vector" level the three languages of section 2.1 are within 6 percent of each other in 5 of 6 kernels, while naive code differed by up to 20 times. Counter-evidence: Zig turned one hand-written shuffle transpose into scalar code and lost 36 percent, so lowering needs instruction-count tests.
- **Decision**: **ADAPT**. Take the type. Do not copy "every scalar is a one-lane vector": it leaks into messages and inference.

#### T3. Literals give fixed arrays; heap containers are spelled out
- **Origin**: Mojo 1.0, Swift `InlineArray` (6.2).
- **Problem**: `[1, 2, 3]` silently allocates.
- **Syntax**: `let a = [1, 2, 3]` has type `[3]i32`; `List.of(a, in: arena)` allocates.
- **Run time**: removes an allocation. **Compiler cost**: S.
- **Evidence**: Mojo made this breaking change at 1.0 to remove implicit allocation ([P] mojolang.org/releases/v1.0.0, 2026-08-11).
- **Decision**: **ADOPT**.

#### T4. Bounds-carrying views that cannot escape
- **Origin**: Swift `Span`, `MutableSpan`, `RawSpan`; Rust slices; Odin slices.
- **Problem**: pointer plus length passed separately; views that outlive their owner.
- **Syntax**: `fn sum(xs: [f32]) -> f32`. A view is pointer and length in two registers.
- **Run time**: one compare per access, removed by loop analysis or by a contract.
- **Compiler cost**: S for the type, M for check elimination.
- **Evidence**: Swift 6.4 adds safe loads on `RawSpan` and bridges `Span` to C++20 `std::span` ([P] 2026-09-15). C3 0.8.7 passes slices as pointer and length across the C boundary ([P] c3-lang.org/blog/archive/2026).
- **Decision**: **ADOPT**.

#### T5. An honest number model
- **Origin**: C3 0.8 (signed sizes), Mojo 1.0 (platform-sized integers banned in kernels), Rust 1.98 (algebraic methods), Triton 3.9 and 3.10 (fusion).
- **Problem**: silent widening, unsigned underflow, host and device disagreeing on `int`, floats changed by a build flag.
- **Syntax**: strict by default, `fma(a, b, c)` explicit, relaxed only in a marked place:
```
let s = fast(reassoc, contract) { sum(xs[i] * ys[i] for i in 0..n) }
```
- **Run time**: strict code pays up to 1.9x on small polynomial kernels (section 2.1), so the relaxed form must be easy to reach. Library reductions use it and say so in their docs.
- **Compiler cost**: S to M (flags on operations; the vectoriser asks for them).
- **Evidence**: Rust 1.98 made reorderable operations that never cause undefined behaviour ([P] 2026-08-20). Triton 3.10 will switch implicit fusion off ([P] 3.9.0 notes, 2026-10-27). C3 called unsigned sizes a mistake that lasted five years ([P] c3-lang.org/blog/0_8_0).
- **Decision**: **ADOPT**: strict default, scoped relaxation, signed 64-bit sizes, fixed widths only in kernels, no implicit conversions.

#### T6. Options without a tag word
- **Origin**: OxCaml `or_null`, Rust niches.
- **Syntax**: `?Handle`, `?ref T` use an invalid bit pattern. **Run time**: negative (smaller). **Compiler cost**: S for pointers and handles, M for general niches.
- **Evidence**: unboxed values are what let the OxCaml web server parse without allocating ([P] anil.recoil.org/notes/oxcaml-httpz).
- **Decision**: **ADAPT**: pointers, handles, enums; no general niche search at first.

#### T7. Tagged unions, exhaustive `match`, `guard`
- **Origin**: ML family; Mojo added `match` in 1.2, `enum`, `union`, `guard` in 1.3.
- **Syntax**: `match shape { .circle(r) => ..., .rect(w, h) => ... }`, `guard let x = y else { return }`.
- **Run time**: one jump. **Compiler cost**: M (exhaustiveness, payload layout).
- **Interaction**: a payload reference is an interior place (O2). A missing case has an obvious repair plan (A1).
- **Decision**: **ADOPT**.

#### T8. Generational handles
- **Origin**: Vale; game engines; the agent language With uses handles instead of stored pointers.
- **Problem**: graphs, scenes and caches need long-lived links, and O2 forbids stored references.
- **Syntax**: `meshes: Pool[Mesh]`, `h: Handle[Mesh]` (32-bit index, 32-bit generation), `meshes[h]` fails with a typed error if stale.
- **Run time**: one load and compare per access, hoistable out of loops.
- **Compiler cost**: S, it is library code.
- **Evidence**: against using it for every pointer: Vale's successor switched it off and made static group borrowing the main model ([P] 2026-09-17).
- **Decision**: **ADAPT**: a library type, not the reference model.

#### T9. Set-theoretic types
- **Origin**: Elixir 1.20. **Decision**: **REJECT** for a static language: unions of arbitrary types need run-time tags and heavy inference. Take one rule for lints: report only what is certain to fail, because false alarms teach agents to ignore the tool ([P] elixir-lang.org, 2026-06-03).

### 3.2 Ownership and mutation

#### O1. Parameter conventions with marks at the call
- **Origin**: Hylo, Swift, Mojo.
- **Problem**: the reader (human or model) must know who changes what without opening the callee; copies must be visible.
- **Syntax**: Mojo `def f(mut x: Int)`, `def g(var s: String)`, `def h(out p: Int)`. Ours:
```
fn scale(xs: mut [f32], k: f32)          // read is the default
fn send(ch: Channel, msg: own Message)
fn decode(src: [u8], dst: out Header) ! {Truncated}
scale(mut buf, 2.0);  send(ch, move msg);  decode(bytes, out h)
```
- **Run time**: zero; `mut` and `out` are addresses, small `read` values travel in registers.
- **Compiler cost**: M. `out` needs definite initialisation on every path.
- **Interaction**: base for O2, C3, G2 and P1 (frame conditions).
- **Evidence**: Mojo renamed and settled these for 1.0. Swift and Hylo mark mutation at the call with `&`. An essay on languages for agents asks for exactly this kind of local reasoning ([P] lucumr.pocoo.org/2026/2/9/a-language-for-agents).
- **Decision**: **ADOPT**.

#### O2. Places with invalidation, instead of lifetimes
- **Origin**: Nick Smith's group borrowing (described 2025-08-28), Mojo interior origins, Ante unstable places, Valen, Polonius.
- **Problem**: `ref e = list[0]; list.append(x); use(e)` reads freed memory; Rust's answer (lifetimes plus "shared or mutable") rejects many correct programs and needs annotations.
- **Rule**: every reference knows the set of places it may point into. Mutating a place kills references to things that the place **owns through a pointer or a union payload**, and nothing else. Errors name the mutation that killed the reference.
- **Syntax**: inside a function nothing is written. A signature names a parameter, not a lifetime:
```
fn first[T](xs: read List[T]) -> ref(xs) T          // interior of xs, dies when xs changes
fn longest(a: str, b: str) -> ref(a, b) str
```
- **Run time**: zero, no run-time checks.
- **Compiler cost**: M to L: a flow analysis on place sets. Ante's author describes the core as a few lines plus effects for calls.
- **Interaction**: structs may not store references, except view types that cannot escape; closures count as mutation of what they capture; loops need a fixed point.
- **Evidence**: the Mojo 1.3 notes say that code of this kind used to compile and read released memory, so origins without invalidation were not enough ([P] 2026-12-17). Zig answers the same bug with a run-time `lockPointers` check ([P] devlog 2026). Ante accepts the pattern that Rust needs Polonius for (`get`, else `insert`, then `get`), and Valen removes the repeated map lookups that Rust forces in entity code.
- **Decision**: **ADOPT**. This is the central decision.

#### O3. Exclusive by default, aliasing on request
- **Origin**: Valen `attacker &Entity in g, defender &Entity in g`, Ante `mut` places.
- **Problem**: an entity may attack itself; Rust forces repeated map lookups or index juggling.
- **Syntax**: `fn attack(a: mut Entity in g, d: mut Entity in g)`. Without `in g`, two `mut` parameters must not overlap.
- **Run time**: exclusive parameters give the optimiser no-overlap facts; grouped ones do not.
- **Compiler cost**: S on top of O2.
- **Evidence**: the group-borrowing author names lost `noalias` as the possible price and exclusivity as the good default ([P] verdagon.dev/blog/group-borrowing). Odin added `#no_alias` for the same reason in Dec 2026.
- **Decision**: **ADAPT**: exclusive default in version one, `in g` later when 3D code asks for it.

#### O4. Projections that return an address
- **Origin**: Hylo subscripts (`yield` exactly once), Swift `borrow` and `mutate` accessors.
- **Problem**: `matrix[row: 1]` or `map[key]` must give in-place access without a copy.
- **Syntax**: `fn row(m: mut Matrix, i: i64) -> mut(m) [f32]`.
- **Run time**: zero. A yielding accessor needs a coroutine: extra frame space, several calls, and the result cannot outlive the caller.
- **Compiler cost**: S with O2. Coroutine accessors would be L.
- **Evidence**: Swift had yielding accessors and in 6.4 added the address-returning form for exactly these reasons ([P] SE-0507).
- **Decision**: **ADAPT**: address-returning only. Use a scoped callback for the rare "write back" case.

#### O5. Affine values, must-consume types, two moments of destruction
- **Origin**: Austral, Mojo (`not Deinitable else "call unlock()"`), Swift `~Copyable`, Valen "higher RAII", Rattle.
- **Problem**: forgotten commit, unlock, GPU fence, file close with an error that nobody reads.
- **Syntax**: `must struct Transaction { ... }`, ended by a consuming method; the compiler prints the author's hint when one is dropped.
- **Run time**: zero, no drop flags if a move on one branch must be matched on the other.
- **Compiler cost**: M.
- **Interaction**: works only without unwinding (R2). Mojo destroys plain values right after the last use, which frees memory early and shortens arenas; for guards that would be a bug, so guards are `must` types with an explicit end.
- **Evidence**: both big neighbours added help for cleanup in 2026: Rust `DropGuard` (library, 1.100) and Mojo's author-written message for values that must not be dropped.
- **Decision**: **ADOPT**. Memory-only values die at last use, `must` values end explicitly or by `defer`.

#### O6. Reuse of dead cells (Perceus, `fip`)
- **Origin**: Koka, Lean, Roc. **Problem**: pure code that updates in place.
- **Run time**: reference counts on shared data. **Compiler cost**: L.
- **Evidence**: Koka's tree insert is within 10 percent of `std::map` ([P] Microsoft Research, 2020); Roc within 2.6 to 27 percent of C or Rust (section 2.3), ahead only where the algorithm differs (its regex engine).
- **Decision**: **REJECT** as the memory model. Keep the idea of a checked annotation: `noalloc` (E2) plays the role of `fip`.

#### O7. Arenas are places
- **Origin**: Zig arenas, Odin temp allocator, OxCaml `stack_`, Swift `withTemporaryAllocation`, Flix regions.
- **Problem**: request, frame and token lifetimes; freeing one by one is slow and error-prone.
- **Syntax**:
```
arena frame(16.mb, from: sys.heap) {
    let verts = frame.list[Vertex](cap: 4096)
}   // everything gone, no per-object free
```
- **Run time**: pointer bump, one release. **Compiler cost**: S with O2, because a value in `frame` simply has place `frame`.
- **Evidence**: the OxCaml server httpz aims to keep the whole life of a connection in the call stack ([P] anil.recoil.org/notes/oxcaml-httpz). Zig's containers without a stored allocator won over the ones with it ([P] 0.16.0 notes).
- **Decision**: **ADOPT**: the allocator is an argument of operations that allocate.

### 3.3 Effects and capabilities

#### E1. Authority as ordinary parameters
- **Origin**: Austral, Zig 0.16 `Io`, the first version of Zero (`World`), Effekt's `io` capability.
- **Problem**: any library can open a socket; tests cannot replace the clock.
- **Syntax**: Zig `var f = io.async(work, .{io}); try f.await(io);`. Ours: `fn main(sys: System)`, with `sys.fs`, `sys.net`, `sys.clock`, `sys.rng`, `sys.gpu`, `sys.heap`; a callee can receive a narrowed one: `sys.fs.dir("data").readonly()`.
- **Run time**: one pointer; an indirect call per system operation, invisible next to a system call.
- **Compiler cost**: S (library and `main`); the ban on global access is the real work.
- **Interaction**: replaces async colouring (C1), effect handlers (E3) and mocks; makes package audits possible (E4).
- **Evidence**: Zig moved files, network, time, entropy, processes and locks behind `Io`, and removed global access to arguments and environment ([P] 0.16.0). Its event-driven implementations are still experimental with an unexplained slowdown ([P] devlog 2026-02-13).
- **Decision**: **ADOPT**. One exception: `debug.print`, removed in release builds and not counted as authority.

#### E2. Inferred effects, checked guarantees
- **Origin**: OxCaml `[@zero_alloc]`, Rattle `#[never_panics]` and `#[total]`, Roc purity inference, Flix, Koka.
- **Problem**: "this loop does not allocate" is lost at the next edit.
- **Syntax**: the compiler infers a set from `alloc, io, block, panic, nondet, foreign, gpu, mut(places)`. The author writes only guarantees: `fn mix(...) noalloc nopanic`, `pure fn hash(...)`, and bounds on function values: `f: fn(T) -> U noalloc`.
- **Run time**: zero. **Compiler cost**: M: a summary per function, stored in the interface, a fixed point over recursive groups.
- **Interaction**: function values and dynamic calls need the bound in their type; error paths count as allocating only in the strict form (OxCaml's default ignores them).
- **Evidence**: OxCaml checks whole call trees and reports the reason; indirect calls count as allocating ([P] oxcaml.org zero_alloc page). Roc makes effects visible in names (`exists!`) and uses purity to allow evaluation at compile time and test caching ([P] 2026-11-30). Odin's December release still fixes library procedures that silently used the implicit context allocator ([P]), which is what happens without a check.
- **Decision**: **ADOPT**. The failure message must print the call chain that allocates.

#### E3. Effect handlers
- **Origin**: Koka, Effekt, Flix, Unison, OCaml 5, Jacquard, Cangjie (experimental).
- **Run time**: capture of the rest of the computation; needs segmented or heap stacks. Effekt reached constant time for one-shot capture in 2025, and its evolution page (undated) still calls the LLVM backend significantly slower than the older whole-program pipeline ([P] effekt-lang.org/evolution).
- **Compiler cost**: XL together with ownership: a handler that resumes twice duplicates affine values.
- **Decision**: **REJECT**. E1 covers replacement of the outside world, C2 covers concurrency, R1 covers early exit.

#### E4. Authority in the package manifest
- **Origin**: Jacquard (effect row as run-time grant), MoonBit (macros in WebAssembly), Roc platforms.
- **Syntax**: `grants = ["net"]` in the manifest, computed by the compiler and compared at update time.
- **Run time**: zero. **Compiler cost**: S once E2 exists.
- **Evidence**: Jacquard's `diff` lists authority gained by a change ([S] agentlanguages.dev/languages/jacquard).
- **Decision**: **ADOPT**. A JSON parser that starts to need `net` stops the build.

#### E5. Modes and transactions
- OxCaml's nine mode axes: **ADAPT** to two bits, "may leave this scope" (from O2) and "may cross threads" (C3). The full lattice has too many words for authors.
- Verse transactions for every function: **REJECT**. Every write is logged; reported slowdown up to 4 times ([S]), plus a special compiler for all C++ that is called.

### 3.4 Errors

#### R1. Typed error sets as a second return
- **Origin**: Zig, Mojo `raises E`, Sweat `fails`, Roc.
- **Syntax**: `fn load(path: str) -> Mesh ! {NotFound, BadFormat(line: i32)}`; `try load(p)`; `load(p) catch |e| match e { ... }`.
- **Run time**: one branch after the call, payload in registers.
- **Compiler cost**: M. Sets are inferred for private functions and written for public ones; the fixer writes them.
- **Interaction**: `match` over an error set is exhaustive; a new error is an API change that the compiler reports; generic code over a function that cannot fail compiles without the branch (Mojo's `Never`).
- **Evidence**: Mojo 1.3 needed several typed `except` clauses after shipping one ([P]); Zig removed the capture form of `errdefer` as unneeded ([P] 0.17.0).
- **Decision**: **ADOPT**.

#### R2. No unwinding
- **Origin**: Zig, Swift traps, Rattle (panic aborts).
- **Rule**: a failed check stops the process, or the isolate if the program runs as one; there is no `catch` for it.
- **Run time**: removes landing pads and unwind tables. **Compiler cost**: negative.
- **Interaction**: O5 becomes sound and simple. A code-mode script runs in a separate process, so a trap there cannot hurt the MCP server.
- **Decision**: **ADOPT**.

#### R3. Error traces without allocation
- **Origin**: Zig error return traces. **Ours**: a fixed ring of return addresses per task, on in debug builds.
- **Run time**: one store per propagated error, zero when off. **Compiler cost**: S.
- **Decision**: **ADAPT**.

### 3.5 Concurrency

#### C1. Concurrency through `Io`, no async colouring
- **Origin**: Zig 0.16. `io.async` may run at once and cannot fail; `io.concurrent` promises overlap and may fail with `ConcurrencyUnavailable`.
- **Run time**: depends on the implementation: threads first, kqueue or GCD later. **Compiler cost**: S for threads, XL for stack switching.
- **Decision**: **ADOPT** the interface with a thread implementation. Do not build stackful coroutines before a measurement asks for them.

#### C2. Structured tasks, cancellation as an error
- **Origin**: Swift task groups, Zig `Group` with `error.Canceled`, Verse `sync` and `race`.
- **Syntax**:
```
scope s in io {
    let a = s.spawn(fetch, io, url1)
    let b = s.spawn(fetch, io, url2)
    use(try a.join(), try b.join())
}   // leaving early cancels and joins the rest
```
- **Run time**: one join, frames for tasks from the scope's arena. **Compiler cost**: M.
- **Interaction**: a task may borrow from outside because the scope outlives it (O2); `Canceled` is in the error set (R1); cleanup that must finish needs a shield (Swift 6.4, SE-0504).
- **Decision**: **ADOPT**.

#### C3. Race freedom from the ownership rules
- **Origin**: Rust `Send` and `Sync`, OxCaml portability and contention, Hylo.
- **Rule**: a task captures `own` values, `read` borrows of data without interior mutation, or disjoint `mut` pieces. Shared mutation goes through `Atomic`, `Mutex` or a channel. One derived property, `sendable`, marks what may cross.
- **Run time**: zero. **Compiler cost**: S after O1 and O2.
- **Evidence**: OxCaml's compiler rejected a real mistake in the counting program of section 2.2, a worker's buffer passed into a lock callback ([P]). Flow-based race freedom without annotations is described at tarides.com/blog/2026-07-15.
- **Decision**: **ADOPT**.

#### C4. Data-parallel loops as the normal way to use cores
- **Origin**: Chapel `forall`, Mojo `parallelize`, Bend's even-split contract.
- **Syntax**: `par for chunk in mut xs.chunks(4096) { ... }`; `par` needs a `sendable` body without order dependence.
- **Run time**: a persistent pool; chunks handed out dynamically because fast and slow cores differ.
- **Compiler cost**: M (outlining, disjointness from O2).
- **Evidence**: on 8P+4E cores Rust and Zig still gained from 8 to 12 threads on the branchy kernel (not on the pure arithmetic one), Mojo's pool of 8 did not, and oversubscribing it cost 27 to 31 percent ([P] section 2.1 source). Bend's static even split loses its parallelism silently on skewed work ([P] BendRT). Starting threads per layer cost Rust its lead on small layers (section 2.2).
- **Decision**: **ADOPT**: dynamic chunks, one pool, `Mutex`-free reductions.

Actors, green-thread runtimes and processes (Swift actors, Inko, Cangjie): **REJECT** in the core, possible as libraries.

### 3.6 Compile-time execution

#### M1. One language at both times
- **Origin**: Zig, Mojo, Jai `#run`.
- **Syntax**: `comptime let table = crc_table()`, `fn dot[N: comptime int](a: [N]f32, b: [N]f32)`, `comptime if`, `comptime assert(cond, "message")`.
- **Run time**: moves work to the build. **Compiler cost**: L.
- **Interaction**: needs E2: only `pure` functions may run, so there is no I/O, no clock, no foreign call.
- **Evidence**: Mojo 1.3 added a mode that runs heavy compile-time work as compiled code ([P]), which shows that a plain interpreter becomes the bottleneck. Mojo and Zig both forbid I/O there.
- **Decision**: **ADOPT**, with our advantage: the compiler makes machine code in milliseconds, so hot compile-time functions can be compiled and run in a child process with fuel and memory limits. Start with an interpreter for small work.

#### M2. Evaluate pure expressions without being asked
- **Origin**: Roc: `Ok(re) = Regex.compile("...")` fails in `roc check` if the pattern is wrong.
- **Run time**: negative. **Compiler cost**: S after M1.
- **Risk**: build time that nobody chose.
- **Decision**: **ADAPT**: automatic only for literals passed to functions marked `const_check` (regex, format strings, SQL, shader names, tensor shapes); everything else needs `comptime`.

#### M3. Typed reflection instead of token macros
- **Origin**: Zig 0.16 (`@Struct`, `@Enum`, `@Fn` replaced the general `@Type`), Mojo `Reflected`.
- **Syntax**: `comptime for f in fields(T) { ... }`, `Struct(fields: [...])`.
- **Compiler cost**: M. **Interaction**: a generated definition has an identity and a location that A3 queries can show.
- **Evidence against macros**: agents do badly with them ([P] Ronacher, 2026-02-09); MoonBit had to put macros into WebAssembly to limit what a dependency can touch ([P] 1.0 RC).
- **Decision**: **ADOPT** reflection, **REJECT** textual insertion (Jai `#insert`, procedural macros, Cangjie macros).

#### M4. Generics checked at the definition
- **Origin**: Swift, Rust, Carbon, Mojo `where cond else "message"`; Rattle passes witness tables and uses monomorphisation only as an optimisation.
- **Problem**: Zig-style duck typing reports errors inside the callee; full monomorphisation slows builds.
- **Syntax**: `fn max[T: Ordered](a: T, b: T) -> T`.
- **Run time**: zero when specialised. **Compiler cost**: L.
- **Evidence**: C3 needed a limit of 4,096 on implicit generic instances ([P] 0.8.7). Rust's new trait solver took years.
- **Decision**: **ADAPT**: declared bounds, no overlapping implementations, specialise in release builds, dictionary passing in debug builds for fast compile.

### 3.7 Arrays and GPU

#### G1. Shapes in types
- **Origin**: Futhark size types, Dex index sets.
- **Syntax**: Futhark `def dot [n] (xs: [n]f32) (ys: [n]f32) : f32`. Ours: `fn matmul[m, k, n](a: Tensor[f32, (m, k)], b: Tensor[f32, (k, n)]) -> Tensor[f32, (m, n)]`; named axes allowed: `(batch, seq, dim)`.
- **Run time**: removes shape checks inside; one check where a run-time size enters.
- **Compiler cost**: M if sizes are only equal or constant; L with arithmetic. Keep to equality, constants, and linear forms with a run-time check as fallback.
- **Evidence**: Futhark's author names size types as the advantage that earlier flattening work lacked ([P] 2026-07-31).
- **Decision**: **ADOPT** in the restricted form.

#### G2. A kernel is a sequential program with checked parallel marks
- **Origin**: Exo-GPU; same spirit in Chapel `forall`.
- **Problem**: races and missing barriers in CUDA and Metal; four classes of bugs named in the paper.
- **Syntax**: Exo-GPU `for t in cuda_threads(0, 128, unit=cuda_thread): buf[t] = g[t]` then `Fence(...)`. Ours:
```
kernel fn blur(src: Tensor[f32, (h, w)] in shared, dst: mut Tensor[f32, (h, w)] in shared) {
    par for y, x in dst.indices() groups (8, 8) {
        dst[y, x] = (src.at(y, x-1) + src[y, x] + src.at(y, x+1)) * 0.333
    }
}
```
- **Meaning**: run it in order and you get the answer; the compiler proves that the parallel version gives the same one, or rejects the mark.
- **Run time**: zero. **Compiler cost**: M for independent iterations (O2 disjointness), L for groups with barriers and shared local memory.
- **Interaction**: tests run the same function on the CPU; proofs (P1) speak about the sequential meaning; an agent can debug without a GPU.
- **Evidence**: matrix kernels on an H100 above 80 percent of peak, in some cases ahead of CUBLAS, with every step checked ([P] arxiv.org/abs/2609.16389, 2026-09-14). Triton keeps an interpreter that must match compiled kernels for the same reason ([P] 3.9.0).
- **Decision**: **ADOPT**, independent loops first.

#### G3. Schedules are library functions
- **Origin**: Halide `blur.tile(...).vectorize(...).parallel(...)`, Exo 2 cursors, Mojo `vectorize`, `tile`.
- **Problem**: one algorithm, many machines.
- **Syntax**: `tile(dst.indices(), (32, 32), |t| vectorize(t, lanes(f32), body))`: ordinary functions over compile-time closures that inline fully.
- **Run time**: zero after inlining. **Compiler cost**: S once M1 and inlining work; a separate schedule language with rewrite rules would be XL.
- **Evidence**: Exo 2 moved scheduling into user libraries for more than 80 kernels with ten times less scheduling code and competitive speed ([P] arXiv 2411.07211). Mojo moved `parallelize` and layouts from the standard library to a separate package at 1.0 ([P]).
- **Decision**: **ADAPT**: library, not language.

#### G4. A tile that lives in registers
- **Origin**: Triton tiles, CUDA Tile IR, Quadrants `Tile16x16`.
- **Syntax**: `tile[f32, 16, 16]` with `load`, `store`, `matmul`.
- **Run time**: maps to SME on the M4 processor, to simdgroup matrices or tensor operations on the Apple GPU, to tensor cores under CUDA.
- **Compiler cost**: M per target. **Evidence**: Quadrants reports 5 times on blocked linear algebra against shared-memory tiles ([P] README, author-run).
- **Decision**: **ADOPT** as a second step after T2.

#### G5. Memory spaces are named; `shared` is one of them
- **Origin**: Chapel locales, Exo-GPU `@ CudaRmem`, Futhark's correction.
- **Syntax**: `Tensor[f32, (n)] in shared | device | host | threadgroup`.
- **Run time**: `shared` needs no copy on Apple silicon; on a discrete card it means managed pages or an explicit copy, and the compiler says which.
- **Compiler cost**: M (space in the type, no implicit crossing).
- **Evidence**: Futhark put every array on the GPU; a sequential loop then read element by element, a few microseconds each, and the program became about a thousand times slower. The fix was an explicit `#[cpu_function]` ([P] 2026-10-02). Bend 2 wraps the host heap in one zero-copy Metal buffer, 2 GB by default because it cannot grow under a running kernel, and uses managed pages on CUDA ([P] BendRT).
- **Decision**: **ADOPT**. `shared` is the default on Apple targets only because the type says so.

#### G6. One source, text output for the vendors' compilers
- **Origin**: Bend 2 (C, Metal, CUDA), Mojo, Zig SPIR-V.
- **Run time**: zero; pipelines cached by content hash. **Compiler cost**: M per target for Metal Shading Language text and for PTX text.
- **Limits known from Mojo's Apple port**: no 64-bit floats and no release ordering on Metal ([P] v1.0.0b1). These become compile errors with a stable code.
- **Decision**: **ADOPT**: Metal text now, PTX text second, no SPIR-V until someone needs Vulkan.

#### G7. Failure on the device is a protocol
- **Origin**: BendRT: a device cannot abort.
- **Ours**: a failed bounds check writes kernel, index and location into a small shared record and ends the thread; the host returns a typed error.
- **Run time**: one compare per unproven access. **Compiler cost**: S.
- **Decision**: **ADOPT**. It keeps "safe by default" true on the GPU.

Rejected here:
- **Automatic parallelism by interaction nets**: the author dropped it in Bend 2; ownership replaced it, with native sequential speed as the gain ([P] BendRT section 11).
- **Full flattening of nested parallelism**: Futhark needed years, and speed on irregular programs is still open research ([P] 2026-07-31). Offer segmented scan and reduce in the library.
- **Automatic differentiation in the language**: **later**, as a compile-time transformation of `pure` kernels.

### 3.8 Tooling, packages and control by agents

#### A1. Diagnostics with stable codes and repair plans
- **Origin**: Zero 0.1.1 (`zero fix --plan --json`), MoonBit `moon fix`, qq, Sweat, Rust.
- **Shape**: `{code, span, message, notes, places, fixes: [{title, edits, certain: bool}]}`; one line in text form.
- **Compiler cost**: M, but it touches everything; do it from the first error.
- **Evidence**: a compiler in the loop raised compile success by 5.3 to 79.4 points over 16 models, with 75 percent fewer syntax errors ([P] arxiv.org/abs/2601.12146, 2026-01-17). Lean 4.37 cut failure messages to one line and found that collecting the long ones took about 38 percent of the time on easy failing goals ([P] 2026-12-14). A small pilot found that schemas reduce misuse of the interface but not wrong decisions ([P] arxiv.org/abs/2603.13404). I found no study that isolates JSON against plain text.
- **Decision**: **ADOPT**. Short by default, details on request, every certain fix applicable by one call.

#### A2. The guide lives in the binary
- **Origin**: Zero `skills get`, Bend `bend guide`, Unison docs tool, Mojo skills and Markdown docs.
- **Evidence**: ilo's 16,000-token spec cost more than its dense syntax saved, against 4,300 for Zero ([S] agentlanguages.dev/languages/ilo). qq ships a primer of about 2,000 tokens with the ten most common mistakes ([S]). VeraBench: with one skill file in context an unknown language reached 98.7 percent, Python 96.7, TypeScript 99.7 ([S], author-run, 60 problems, one run).
- **Decision**: **ADOPT**: core guide under 3,000 tokens, topics on request, every example compiled in CI, version equal to the compiler.

#### A3. Bounded questions to the compiler
- **Origin**: qq (`qq x square -b 512`), SEMAPRAX (byte and node budgets), Lume.
- **Syntax**: `lang ask def mesh.load --callers --budget 2000`; the answer says what was cut.
- **Compiler cost**: M over the same index that incremental compile needs.
- **Decision**: **ADOPT**.

#### A4. Edits by identity, bound to a revision
- **Origin**: SEMAPRAX, Vera's `proposeEdit`, Unison.
- **Rule**: an edit names a definition and the hash that the agent saw; if the file moved on, it fails and returns the new version. Text in Git stays the truth.
- **Compiler cost**: M. **Evidence**: several agents already edit the owner's tree at the same time [I]; outside evidence is by design only, no measurement found.
- **Decision**: **ADAPT**: hash of the definition, no `@id` in the source. Public renames keep an alias for one release.

#### A5. Code mode: small sandboxed programs
- **Origin**: MoonBit `.mbtx` scripts.
- **Evidence**: agents that face an unfamiliar language write generators in Python, and forbidding it causes large drops; helper code raised weaker models sharply, prose guidance did not ([P] arxiv.org/abs/2606.10933, 2026-06-09).
- **Shape**: `lang run -` reads one file, compiles in milliseconds, runs in a child process with the grants given on the command line (E1, E4), a time and memory limit, and typed access to the compiler's own index.
- **Compiler cost**: M. **Decision**: **ADOPT**. The compiler API is a normal library of the language, so one script can query, edit, build, test and measure in one round trip.

#### A6. The same operations in CLI and MCP
- **Origin**: Unison `ucm mcp` (about 16 tools such as `typecheck-code`, `search-by-type`, `list-definition-dependents`), Sweat, SEMAPRAX.
- **Evidence**: on 176 matched settings, models that are good with a shell worked as well with only a shell and at lower cost; predefined tools helped the weaker ones ([P] arxiv.org/abs/2609.20804, 2026-09-17).
- **Decision**: **ADOPT**: few tools (`ask`, `check`, `edit`, `run`, `bench`), each equal to a CLI command, plus code mode.

#### A7. Hashes for caches, affected tests only
- **Origin**: Unison, Roc (cached tests), Truss `test --affected`, Jacquard.
- **Rule**: hash the typed definition with the hashes of what it calls; pure tests whose hash did not change are not run.
- **Compiler cost**: M. **Decision**: **ADOPT** for caches, proofs and approvals; **REJECT** a database instead of files (Unison), because every agent and reviewer works with text and Git.

#### A8. Incremental by construction
- **Origin**: Zig 0.16: an acyclic dependency graph made rebuilds of the compiler go to 65 ms.
- **Rule**: no import cycles, signatures decide dependencies, errors sorted by position so that parallel checking stays deterministic.
- **Compiler cost**: L if added late, M if designed in. **Decision**: **ADOPT**.

#### A9. A specification that is tested
- **Origin**: Rue (995 of 1,003 rules traced to 4,307 test cases), Zig 0.17 (formal grammar, fuzzed against a generated parser), Zig partial precedence.
- **Evidence**: only 353 lines of a million-line code base needed new parentheses ([P] devlog 2026-10-24).
- **Compiler cost**: S. **Decision**: **ADOPT** all three: numbered rules, fuzzed grammar, `a & b == c` is an error with a fix.

#### A10. Packages
- **Origin**: Cargo 1.100 `min-publish-age`, Zig's rule that a version conflict in the tree needs an explicit decision (devlog 2026-12-04), SBOM in Swift 6.4, MoonBit's sandboxed macros.
- **Rule**: new versions wait some days (with an override that names an advisory), one version per package in a build, no code runs at install, build steps get no network, authority diff on update (E4).
- **Compiler cost**: M. **Decision**: **ADOPT**.

### 3.9 Proofs

#### P1. Contracts with a visible state
- **Origin**: Eiffel, SPARK; now C3, Vera, qq, Sweat, MoonBit `moon prove`, Rattle, Truss.
- **Syntax**:
```
fn replace(xs: mut [u64], i: i64, v: u64) -> u64
    requires 0 <= i < xs.len
    ensures  result == old(xs[i]) and xs == old(xs).with(i, v)
```
- **States**: `proved`, `checked` (at run time), `assumed` (with a reason). The report counts all three. qq reports success even with unresolved ones and leaves the counting to the reader; ours fails in `--strict`.
- **Run time**: a proved clause removes its check (Sweat does this); others cost a compare.
- **Compiler cost**: M for run-time checks, L for linear arithmetic, XL beyond.
- **Decision**: **ADOPT**. A safe operation never loses its check without a proof. Rattle's own dialect removes checks and relies on proofs; its Rust dialect keeps them.

#### P2. Find once, replay always
- **Origin**: Truss `package.proof`, Rattle, Lean.
- **Evidence**: replay is about ten times cheaper than search in Truss ([P] 2026-11-30, author's figure). Lean 4.37 made kernel checking of arithmetic proofs 38 to 46 percent cheaper ([P]).
- **Compiler cost**: L. **Decision**: **ADOPT**: search with any tool or model, check with a small trusted checker, store the proof keyed by the definition hash (A7).

#### P3. Size of what must be trusted
- Bend's parser, elaborator and checker are 3,734 lines, but its Lean model does not yet match them ([S] 2026-12-07). Rattle proves its back ends down to bytes, for x86-64 Linux only, with a bootstrap of hours ([P]). Millipede's author reports slow code after 60,000 lines of Lean ([P]).
- **Decision**: small proof checker **ADOPT**; verified code generator **REJECT** for now, use differential testing between interpreter, ARM64 and x86-64.

---

## 4. Languages made for models: what is concrete

75 projects are listed at agentlanguages.dev on 2026-12-21 ([S]; one curator). Results that carry a lesson:

| Claim | Result | Lesson |
|---|---|---|
| Fewer tokens in the syntax | ilo: 13 scripted agents on a small model, 1 success, 1 partial, 11 failures (Aug 2026) | Familiar syntax wins |
| JSON AST as source | X07 archived in July 2026; Edict still exists | Text stays the truth, structure is a view |
| Machine code as source | Zero turned from a language with repair plans into verified hex bytes; no results published | Too early to follow |
| Mandatory contracts | Vera about equal to Python on 60 small problems with one skill file | An unknown language is learnable from one short file |
| Structured, revision-bound edits | SEMAPRAX, Vera | Sound idea, no measurement |
| Cost by language | Output tokens against Python at equal difficulty: OCaml 1.28 to 1.69x, Rust 1.07 to 1.57x, Java 0.85 to 1.34x ([P] arxiv.org/abs/2607.22807, 2026-07-24) | Staying near Rust and Python syntax is worth real money |
| Agents fix working code | The same paper: after the first correct answer one open model spent a median of 7,312 further tokens in Rust; frontier models only 42 to 136 | Weaker agents need a clear "done" signal: `check` returns `ok: true` and nothing else to improve |

The closest relatives of this project are Rue (no LLVM, ARM64 macOS, spec tracing), Sweat (self-hosted, no libc, Mach-O ARM64, MCP server, contracts that remove checks) and qq (compact, two-phase borrows, friction log). Rue is a year old, the other two were first seen in December 2026, and none has a tensor or CUDA story.

---

## 5. The coherent subset: twenty features

One analysis carries most of them: **places and effect summaries**. For every function the compiler knows which places it reads, changes, allocates and returns into. That single table answers: is this reference still alive (safety), do these two tasks collide (races), may these loads move (vectorising), are these iterations independent (kernels), what is unchanged (proof frames), who is affected by this edit (agents). Ante's `Mutate 'p`, Valen's `mut(g)`, Flix's `Read[r]`/`Write[r]`, Truss's `effects { read(x), write(x) }` and Exo-GPU's access histories are the same table in five costumes.

| # | Feature | Entries | Needs |
|---|---|---|---|
| 1 | Parameter conventions with marks at the call | O1 | |
| 2 | Places with invalidation, exclusive by default | O2, O3 | 1 |
| 3 | Address-returning projections | O4 | 2 |
| 4 | Affine values, `must` types, no unwinding | O5, R2 | 1 |
| 5 | Arenas as places, allocator as argument | O7 | 2 |
| 6 | Inferred effects, checked `noalloc`, `nopanic`, `pure` | E2 | |
| 7 | Capabilities from `main`, grants in the manifest | E1, E4 | 6 |
| 8 | Typed error sets, `try`, `guard`, small traces | R1, R3 | 4 |
| 9 | Structured tasks over `Io`, cancellation as an error | C1, C2 | 2, 7, 8 |
| 10 | Race freedom by one derived property; `par for` | C3, C4 | 2 |
| 11 | Fixed arrays, views, `soa` | T1, T3, T4 | 2 |
| 12 | `simd[T, N]`, strict floats with scoped relaxation | T2, T5 | |
| 13 | Tagged unions, exhaustive match, compact options, handles in a pool | T6, T7, T8 | 2 |
| 14 | Typed compile time with fuel, typed reflection | M1, M2, M3 | 6 |
| 15 | Generics checked at the definition | M4 | |
| 16 | Shapes in tensor types, named memory spaces | G1, G5 | 14 |
| 17 | Kernels with sequential meaning, Metal and PTX text, device faults as errors | G2, G6, G7 | 2, 6, 16 |
| 18 | Tiles and schedules as library code | G3, G4 | 12, 14 |
| 19 | Contracts with three states, replayed proofs | P1, P2 | 2, 6 |
| 20 | One index for incremental builds, affected tests, bounded questions, revision-bound edits, repair plans, code mode, CLI equal to MCP | A1 to A10 | 6, 7 |

Order of construction that keeps every step useful: 1, 4, 8, 6 (small, no flow analysis on references), then 2, 3, 5, then 11, 12, 10, then 14, 15, 16, 17, 18, then 19. Row 20 starts on day one with stable codes and definition hashes, because they are expensive to add later.

### How it looks together (sketch)

```
struct Body { pos: simd[f32, 3], vel: simd[f32, 3], mass: f32 }

pure fn pull(a: simd[f32, 3], b: simd[f32, 3], m: f32) -> simd[f32, 3] {
    let d = b - a
    let r2 = fast(reassoc) { dot(d, d) } + 1e-3
    return d * (m * rsqrt(r2) / r2)
}

// sequential meaning; the compiler checks that iterations do not touch each other
kernel fn step[n](old: soa[Body, n] in shared, new: mut soa[Body, n] in shared, dt: f32)
    noalloc
    requires dt > 0
{
    par for i in 0..n {
        var acc = simd[f32, 3](0)
        for j in 0..n { acc += pull(old[i].pos, old[j].pos, old[j].mass) }
        new[i].vel = old[i].vel + acc * dt
        new[i].pos = old[i].pos + new[i].vel * dt
        new[i].mass = old[i].mass
    }
}

fn load(fs: read Dir, path: str, into: mut Arena) -> [u8] in into ! {NotFound, Canceled} {
    let f = try fs.open(path)          // File is a `must` type
    defer f.close()
    return try f.read_all(mut into)
}

fn main(sys: System) ! {NotFound, Canceled, Gpu} {
    arena scratch(256.mb, from: sys.heap) {
        let raw = try load(sys.fs.dir("scenes").readonly(), "a.bin", mut scratch)
        var old = try parse_bodies[4096](raw)
        var new = old
        try sys.gpu.run(step, old, mut new, 0.01)
    }
}
```

---

## 6. Pairs that conflict, and the choice

| Pair | Why they conflict | Choice |
|---|---|---|
| References stored in structs, and places without lifetime names | A stored reference needs a name for its place in the type | No stored references; handles (T8), arenas, non-escaping views |
| Free mutable aliasing, and `noalias` for the vectoriser | Aliased writes force reloads | Exclusive by default, `in g` on request |
| Yielding accessors, and returning a view to the caller | The coroutine must finish first | Address-returning projections |
| Effect handlers, and affine values without a runtime | Resuming twice duplicates owners; capture needs heap stacks | Capabilities plus structured tasks |
| Implicit context allocator, and checked `noalloc` | The allocation is invisible at the call | Allocator as argument |
| Unwinding, and `must` types | A panic would drop what must not be dropped | Abort; isolation by process |
| Destruction at last use, and lock guards | The guard would unlock too early | Guards are `must` types with an explicit end |
| No ambient authority, and quick debugging | Every print would change signatures | `debug.print` outside the effect system, removed in release |
| Duck-typed compile time, and checked generics | Errors appear in the callee | Declared bounds; `comptime` for values and layout |
| Automatic evaluation at build time, and predictable builds | Nobody chose the cost | Only for marked literal checks, with fuel |
| Specialising everything, and fast builds | Code grows with instances | Dictionaries in debug, specialisation in release |
| Relaxed floats, and equal results on processor, GPU and in proofs | Different order gives different bits | Strict default; `fast` blocks are excluded from equality claims and compared with a tolerance |
| `soa`, and references to whole elements | There is no such address | Field references and copies only |
| Implicit placement, and predictable speed | One element read can cost microseconds | Space in the type, crossing is a visible call |
| Even static splits, and skewed work | Parallelism is lost silently | Dynamic chunks |
| Proofs that remove checks, and builds before the proof exists | Unchecked and unproved code would run | The check stays until the proof is replayed |
| Parallel checking, and stable diagnostics | Order depends on timing | Sort by position before printing |
| Content-addressed store, and Git | Reviewers and other tools need text | Text is the truth, hashes serve caches |
| Dense syntax, and models trained on other languages | Saved tokens return as failed attempts | Familiar words, one form per idea |
| Many MCP tools, and context budget | Descriptions are paid in every session | Five tools and code mode |
| Update cooldown, and urgent security fixes | The fix waits too | Override that names an advisory, logged |

---

## 7. Fashion that did not hold in 2026

- Interaction nets for general programs: dropped by their main promoter (Bend 2).
- Generational references for every pointer: switched off in Valen.
- Coroutine accessors everywhere: Swift added the plain form.
- Unsigned sizes: C3 reversed them.
- Token-minimal and JSON-only languages for agents: weak or abandoned.
- Everything on the GPU by default: Futhark needed an escape hatch.
- Event-driven I/O by stack switching as a free win: Zig's versions remain experimental and slower for unknown reasons.
- Automatic speed from a young language: Mojo's idiomatic scalar code was 8 times slower than Rust's in the benchmark of section 2.1 until rewritten by hand.

---

## 8. Not confirmed

- Verse: the "up to 4 times slower" figure and the transaction details come from secondary pages; Epic's pages answered 403.
- The purchase of Modular by Qualcomm (closed 2026-07-29) and the exact date of Mojo's open sourcing (2026-08-18) are from the press only. That the compiler is open source is confirmed by the official FAQ and roadmap.
- Carbon 0.1, a Hylo release, a public Jai compiler: not found.
- Taichi: the fork calls it unmaintained, yet the original repository was pushed on 2026-10-05.
- Cangjie: version numbers differ between its site (1.2.1) and Wikipedia (1.1.3).
- Rattle's "10 times faster debug builds" is a goal; its zlib figure (about 1.5 times libdeflate, with AVX-512) is preliminary and from its authors.
- Bend's CUDA path is described as not measured by its own paper.
- Swift's lifetime annotation has no accepted stable spelling; whether that changes in 6.5 is unknown.
- No study was found that compares JSON diagnostics with plain text for repair success, and none that measures revision-bound edits.
- Facts about Zero 0.1.1, qq, SEMAPRAX, Jacquard, Vera, ilo and Sweat come from one catalogue, not from their repositories.
- Implementation costs in this file are estimates. No code was written or measured for this report.

---

## 9. Sources

Primary: mojolang.org/releases (v1.0.0b1 to v1.3.0), mojolang.org/project/roadmap, modular.com/blog/modular-26-5-mojo-1-0-is-here, ziglang.org/download/0.16.0/release-notes.html, ziglang.org/download/0.17.0/release-notes.html, ziglang.org/devlog/2026, swift.org/blog/swift-6.4-released, github.com/swiftlang/swift-evolution (0446, 0465, 0507), github.com/swiftlang/swift/blob/main/docs/ReferenceGuides/LifetimeAnnotation.md, blog.rust-lang.org (1.94 to 1.100.1, 2026-08-04, 2026-11-16), goals.rust-lang.org/2026/highlights.html, hylo-lang.org/docs, docs.carbon-lang.dev, odin-lang.org/news/newsletter-2026-12, c3-lang.org/blog, verdagon.dev/blog (group-borrowing 2025-08-28, golden-spike 2026-09-17, boundary-memory-safety 2026-10-01), antelang.org/blog/safe_cyclic_mutability (2026-10-19), rtfeldman.com/roc-0.1.0, effekt-lang.org/evolution, flix.dev, koka-lang.github.io, unison-lang.org (unison-1-0, ucm110, mcp-setup), moonbitlang.com/blog/moonbit-1-0-rc, lean-lang.org/doc/reference/latest/releases, github.com/bendlang/bend (README, paper/BendRT.pdf), futhark-lang.org/blog (2026-07-31, 08-26, 10-02), github.com/triton-lang/triton/releases/tag/v3.9.0, github.com/Genesis-Embodied-AI/quadrants, chapel-lang.org/blog, elixir-lang.org/blog/2026/06/03, oxcaml.org/documentation, tarides.com/blog/2026-07-15, anil.recoil.org/notes/oxcaml-httpz, chief.sc/rust-vs-oxcaml, github.com/lunebit/mojo-rust-zig-bench, rue-lang.dev, github.com/anthropics/rattle, github.com/finiteloop/truss, github.com/graydon/millipede, lucumr.pocoo.org/2026/2/9.
Papers: arXiv 2411.07211 (Exo 2), 2609.16389 (Exo-GPU), 2607.22807 (token cost by language), 2606.10933 (agents in unfamiliar languages), 2601.12146 (compiler in the loop), 2603.13404 (schemas for tools), 2609.20804 (agent harness).
Secondary: agentlanguages.dev, ai.satyajit.si/articles/bend-2, mrphilgames.com/blog/jai-in-2026, en.wikipedia.org.
