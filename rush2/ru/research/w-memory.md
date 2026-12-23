# Memory safety with zero allocations and without lifetime annotations

Research report for the design of a new systems language, 2026-12-22. All pages were read on that day unless another date is given.

Marks: **[M]** measured today on this machine (Apple M4 Max, 16 cores, 128 GiB, macOS 27.3, 16 KiB pages) while other agents kept the load average between 20 and 190, so the best of many trials is given. **[T]** tested today with the reference checker of section 5. **[P]** primary source. **[O]** own design proposal. Prices of the design are in section 11, unconfirmed points in section 15.

---

## 0. The answer in one page

**Recommended model: loans on places.** Two sentences describe it:

1. A value either owns everything it needs, or it leans on places (a variable, a part of it, an arena, a GPU buffer). The compiler knows which places; the author names them only in signatures, and only as names of parameters.
2. While something that leans on a place can still be used, that place cannot be changed, moved, reset or released; if the view is a `mut` view, the place cannot be touched at all.

Views, iterators, by-reference closures, values in an arena, parallel branches and running GPU jobs are all handled by this one mechanism. There are no lifetime names, no region variables in types, no reference counts and no run-time borrow flags. Three things cost at run time: bounds checks, one compare per use of a graph id, and the bump of an arena pointer.

```
fn longest(a: str, b: str) -> str from a, b { ... }        // the result may lean on a and b
fn index(text: str, mut out: List<str>) keeps out <- text  // after the call out leans on text
fn tokenize(src: str, in a: Arena) -> List<str> from src   // storage in a, contents point into src

fn frame(mut w: World, in mem: Arena) noheap {             // checked: no path reaches the heap
    let draws = visible(w)                                 // allocated in mem, leans on w and mem
    for d in draws { submit(d) }
}                                                          // the caller resets mem: one store
```

Why this one:

- **No existing model gives all six properties you asked for** (table in section 1). Rust gives safety but needs lifetime names and says nothing about allocation. OxCaml has the best allocation check but keeps a garbage collector. Second-class references need no annotations but cannot return or store a view. Generational references cost 11% and find errors only at run time.
- **It is small.** The reference checker written for this report has about 1280 lines of Python, parser included **[T]**. It accepts the 22 programs of section 6, which include every hard case of the task, and rejects the 37 wrong programs of section 7 with the messages printed there.
- **It was attacked, and the first version fell.** 80,000 random programs, run on a model machine that notices any use of freed or changed memory, found nothing wrong with it. Hand-written attacks and systematic combinations then found 21 kinds of hole, most of them gaps in the rules themselves, and one of them, a data race through a view made before a parallel block, after I had already declared the rules final. All are corrected in section 4. The corrected version gives the right verdict on all 352 attacks and all 21,185 combinations, and none of the 8,146 programs that it accepted out of 20,000 new random ones failed **[T]**. Treat the rules as tested, not as proved, and build these tests before the compiler (section 5).
- **It accepts code that Rust rejects**: a map lookup followed by an insert (rejected by Rust 1.98.1 and 1.99 beta, accepted by nightly 1.102 of 2026-12-10; the current stable 1.100.1 was not installed here, and its release notes list no such change), reading an owner while a read view from a `mut` call lives (rejected by all three), text together with a tree that points into it (rejected by all three) **[M]**.

What it costs in expressiveness: an owned struct cannot hold a view of itself (use a region), a struct of views has one combined source set instead of one per field, and there is no shared mutable aliasing (use ids). Section 11 lists the workarounds.

Honest expectation of speed: in code dominated by allocation, ids or an arena are 3.9 to 4.8 times faster than idiomatic Rust boxes on this Mac **[M]**. On whole programs with a good allocator, the best published study found at most 15% **[P]**. The gain comes from defaults, not from something Rust cannot do by hand.

---

## 1. Which model gives what

(a) no use after free, double free, data race or dangling view. (b) most programs without heap allocation, with a compile-time guarantee and a readable reason. (c) no lifetime parameters in signatures. (d) bulk release. (e) GPU buffers shared without copies, with exclusive access checked statically. (f) long-lived mutable graphs through handles.

| Model | (a) safety | (b) allocation | (c) signatures | (d) bulk release | (e) GPU | (f) graphs |
|---|---|---|---|---|---|---|
| Rust, stable | yes, static | no language guarantee | **no**: `<'a>` | library arenas, which bring a lifetime | libraries (cuTile), Metal by hand | id libraries |
| Swift 6.4 | yes, partly at run time | whole-module flag of the embedded mode | parameter names, still experimental | no | by convention | classes with reference counts |
| Mojo 1.3 | yes, until a wildcard origin is used | no | origins, required on `ref` results | no | kernels, host side by convention | by hand |
| Hylo | by design; not ready for use | no | yes | no | no | ids |
| C# `ref struct` | yes, on a collected heap | no | **yes** | collector | no | collector |
| Second-class references (Rue, Milo) | yes, young | no | **yes** | arena handles in Milo | no | handles |
| OxCaml modes | yes, on a collected heap | **yes, the best that exists** | modes instead of lifetimes | stack regions only | no | collector |
| Cyclone | yes, one thread | no | region variables with good defaults | **yes** | no | collector or counts |
| MLKit, ReML | yes | inferred, not promised | inferred or explicit | **yes**, but leaks in loops | no | needs copying or a collector |
| Verona regions | **yes, with races** | no | capabilities | **yes, per region** | no | **inside one region** |
| Vale | at run time | no | yes | planned | no | **yes, checked at run time** |
| Koka `fip` | yes, counted | yes, if the argument is unique | yes | no | no | counted, cycles leak |
| Austral | yes | explicit | region names in borrows | no | no | by hand |
| Zig, Odin | **no** (checks in debug builds) | visible by convention | yes | **yes** | by hand | by convention |
| **Loans on places** (this report) | yes, static; stale ids at run time | **yes** | **yes** | **yes** | **yes** | **yes**, ids |

Read by columns, the table says where each part comes from: (a) and flow-sensitive loans from Rust and Polonius; (b) from OxCaml's `zero_alloc`; (c) from C# and Swift's parameter-named dependencies; (d) from Cyclone and Verona; (e) from cuTile's exclusive loan of buffers; (f) from the id pools that every fast engine already uses.

---

## 2. What memory costs on Apple Silicon

I found no published numbers for `malloc`, page faults or arenas on M-series chips (two searches, one of them today), so these are my own **[M]**. The programs are small C, Rust and Objective-C files; best of many trials.

| Operation | Cost |
|---|---|
| `malloc` + `free`, hot pair, 16 to 512 bytes | 13.4 to 14.8 ns |
| the same, 1 KiB / 2 to 4 KiB / 16 to 32 KiB | 16.5 / 13.2 / 16.2 ns |
| the same, 64 KiB to 1 MiB / 4 to 16 MiB | about 70 / about 42 ns |
| the same with 1, 2, 4, 8 threads (64 bytes) | 13.9, 14.1, 13.8, 15.3 ns: the allocator scales |
| 10,000 live objects of 64 bytes, `malloc` and touch / `free` | 6.5 / 6.2 ns |
| 10,000 live objects of 1 KiB | 8.2 / 17.4 ns |
| arena: bump and touch, 16 / 64 / 256 / 1024 bytes | 0.38 / 0.63 / 0.82 / 0.88 ns |
| arena: release of everything | one store |
| first write to a fresh 16 KiB page | 608 ns, against 4.8 ns for the second write |
| `memset` of 64 MiB, fresh / warm | 22.1 / 123.9 GB/s |
| give pages back (`MADV_FREE_REUSABLE`) and write again | 50 + 403 ns per page |
| `munmap` | 77 ns per page |
| reserve address space: 1 GiB / 16 GiB / 256 GiB / 1 TiB | 0.6 us / 5.9 us / 108 us / 504 us |
| reference count, increment and decrement, no contention | 3.5 ns |
| the same counter from 2 / 4 / 8 threads | 15 / 48 / 315 ns per pair and thread |

Another agent measured the same pair today: 57 cycles for `malloc` and `free` of 48 bytes, 6.9 cycles for a bump with limit check and store (report `w-speed.md`).

Links between objects, in ns per step:

| Data size | Dependent chain: pointer / index with check / id with generation in the slot / generation in a side array | Independent reads, same order |
|---|---|---|
| 31 KiB | 0.75 / 1.51 / 1.43 / 1.54 | 0.12 / 0.25 / 0.38 / 0.33 |
| 625 KiB | 5.46 / 6.49 / 6.29 / 6.94 | 0.52 / 0.50 / 0.68 / 0.83 |
| 9.4 MiB | 11.72 / 11.39 / 10.91 / 15.17 | 0.62 / 0.70 / 0.88 / 1.17 |
| 125 MB | 103.1 / 103.5 / 103.8 / 106.5 | 2.91 / 3.13 / 4.75 / 4.39 |

Whole tasks, same compiler (rustc 1.102 nightly), best of 7 to 40 runs:

| Task | Idiomatic Rust | Ids or arena | Gain |
|---|---|---|---|
| tree of 1,048,575 nodes: build + sum + release, ns per node | `Box`: 10.13 + 1.74 + 7.71 = 19.6 | `Vec` with `u32` ids: 2.62 + 1.47 + 0 = 4.1; bump arena with pointers: 3.28 + 1.77 + 0 = 5.1 | 4.8x; 3.9x |
| 400,000 tokens, ns per token | `Vec<String>` 28.4; `Vec<&str>` 10.4 | `u32` spans into a reused buffer 6.1 (the scan alone is 5.8) | 4.7x; 1.7x |
| 2,000 rows of 64 `f32`, ns per row | `Vec<Vec<f32>>` 18.5 | one reused block 2.4 | 7.7x |

Metal on this Mac (`hasUnifiedMemory` = 1, largest buffer 80.6 GiB):

| Operation | 16 KiB | 1 MiB | 16 MiB | 256 MiB |
|---|---|---|---|---|
| wrap existing memory, `newBufferWithBytesNoCopy` | 1.7 us | 1.8 us | 3.4 us | 20.5 us |
| new empty buffer | 2.0 us | 2.1 us | 3.4 us | 12.5 us |
| new buffer with a copy | 3.1 us | 50 us | 837 us | 15,139 us |

An empty command buffer costs 13.6 us from commit to completion; a kernel that fills 64 KiB, read back by the processor through the original pointer, costs 112 us, and the data was correct every time.

What follows for the design:

1. An arena bump is 17 to 35 times cheaper than a `malloc` and `free` pair, and the release is free.
2. The expensive thing is a **fresh page**: 608 ns is more than 40 `malloc` calls. Arenas must keep their pages warm across resets, chunks must return to a per-thread cache, and nothing may call `munmap` on a hot path.
3. Reserve at most about 1 GiB of address space per arena; terabyte reservations cost up to a millisecond.
4. The generation check of an id costs less than 1 ns in cache and disappears in memory-bound code, if the generation sits inside the slot.
5. Shared reference counts cost up to 315 ns under contention. Counting must be a library type that somebody asks for.
6. Wrapping memory for the GPU costs microseconds and does not depend much on size; copying does. Buffers that the GPU will see should be allocated page-aligned from the start.

How far this carries: van Kempen and Berger compared regions with modern allocators in May 2026 (https://arxiv.org/abs/2605.17119, ISMM 2026) **[P]**. On a clean heap regions beat mimalloc by at most 15% (mudlle 15%, geometry_nodes 14%, 197.parser 7.1%, vpr and Clang equal). Their real advantage was immunity to fragmentation, where glibc lost up to a factor of two. Promise the 4x only where allocation dominates.

---

## 3. The models, one by one

For each: what is checked statically, what costs at run time, what the author writes, what language models get wrong, what it cannot express, and what we take.

### 3.1 Rust: lifetimes, NLL, Polonius

```rust
struct Lexer<'src> { src: &'src str, at: usize }
impl<'src> Lexer<'src> {
    fn next(&mut self) -> Option<&'src str> { /* 'src, not the lifetime of &mut self */ }
}
fn longest<'a>(a: &'a str, b: &'a str) -> &'a str { if a.len() > b.len() { a } else { b } }
```

- **Static**: everything, including data races through `Send` and `Sync`. **Run time**: bounds checks, `RefCell` flags where the checker is not enough.
- **Author writes**: lifetime parameters on every struct that holds a reference and on every signature with more than one candidate; variance and outlives bounds appear in libraries.
- **State of the checker** **[P]**: Polonius Alpha is on by default on nightly since 2026-08-04 (https://blog.rust-lang.org/2026/08/04/enabling-polonius-alpha-on-nightly). It is flow-sensitive and accepts get-or-insert; some conditional walks over linked lists are still rejected; the worst compile-time regressions were 2 to 3 times; stabilisation was planned for the end of 2026. The current stable release is 1.100.1 (2026-11-27); the release notes for 1.98 to 1.100.1 do not mention the change (https://doc.rust-lang.org/stable/releases.html), and the goal page gives neither a version nor a date and still lists open work, among it a soundness problem with opaque types (https://goals.rust-lang.org/2026/polonius.html). Both were read today. Place-based lifetimes, view types and self-references are future work in the 2026 roadmap (https://rust-lang.github.io/goals/2026/roadmap-borrow-checker-within.html).
- **Checked here** **[M]**: get-or-insert gives two E0499 on 1.98.1 and on 1.99 beta, and compiles on nightly 1.102 (2026-12-10). `let v = grow_peek(&mut s); s.len(); v.len()` gives E0502 on all three, because the result keeps the exclusive borrow although it is a read view. A struct with a `String` and slices of it gives E0505 and E0515 on all three.
- **Models get wrong**: section 3.17. For strong models lifetimes are not the main problem; for small ones they are the errors that feedback does not repair.
- **Cannot express**: owner and view in one struct, a shared view out of an exclusive call, promises about allocation.
- **Take**: loans until the last use, flow-sensitive. Leave: named lifetimes, variance, `RefCell`.

Rust's own direction points the same way. Matsakis' experiment Dada replaces lifetimes by places (`ref[list] String`), lets fields borrow from siblings and updates types on moves (https://smallcultfollowing.com/babysteps/blog/2026/02/27/dada-internal-references/, 2026-02-27) **[P]**; inference is unsolved and the compiler does not work yet.

### 3.2 Swift: `inout`, exclusivity, nonescapable types

```swift
struct Tokens: ~Escapable {
    var rest: Span<UInt8>
    @_lifetime(copy rest)  init(_ rest: Span<UInt8>) { self.rest = rest }   // needs an experimental flag
    @_lifetime(copy self)  mutating func next() -> Span<UInt8>? { /* ... */ }
}
```

- **Static**: nonescapable values cannot leave the scope they depend on; region-based isolation for threads. **Run time**: exclusivity checks for class properties, globals and escaping closures (https://swift.org/blog/swift-5-exclusivity/), a forum report puts them at up to 75% of some loops (https://forums.swift.org/t/managedbuffer-header-and-exclusivity/55013); reference counts; copy-on-write.
- **State** **[P]** (index of proposals, https://download.swift.org/swift-evolution/v1/evolution.json, generated 2026-12-21): nonescapable types and `Span` since 6.2, borrowing accessors (SE-0507), `UniqueBox`, `Ref` and `MutableRef` (SE-0519) in 6.4. The **annotation of dependencies is still not accepted**: third pitch on 2026-02-25 (https://forums.swift.org/t/pitch-3-compile-time-lifetime-dependency-annotations/84968), usable only as `@_lifetime` behind a flag. Its limit is one dependency per value; per-field and nested dependencies are future work.
- **Useful rules** **[P]**: the default when there is one candidate; `borrow x` against `copy x` (lean on the variable, or on what it points to). SE-0507 returns an address instead of running a coroutine, which is cheaper and lets the view leave the function, but only for stored values. SE-0527 names the two unpredictable costs of Swift's array: copy on write and hidden growth. SE-0538 exists because the "may be sent" property is lost when a value is stored.
- **Models get wrong**: `@_lifetime` spellings from different snapshots; several reported errors were compiler bugs (forum thread 85617).
- **Cannot express**: an allocation promise below the level of a whole module (`-no-allocations`), independent dependencies per field.
- **Take**: dependencies on parameter names, the default for one candidate, address-returning projections, the distinction between "leans on x" and "leans on what x points to". Leave: classes, dynamic exclusivity, implicit copies.

### 3.3 Mojo: argument conventions and origins

```mojo
def longest(ref a: String, ref b: String) -> ref [a, b] String: ...
def scale(mut xs: List[Float32], k: Float32): ...
def keep(var name: String): ...          # called as keep(name^)
```

- **Static** (docs of 1.3.0, https://mojolang.org/docs/) **[P]**: two arguments may not overlap if one is `mut`; `ref` results carry an *origin* that names variables; a union of origins is mutable only if all parts are. **Run time**: nothing; values are destroyed after their last use.
- **Author writes**: conventions `imm` (default), `mut`, `var`, `ref`, `out`, `deinit`, and explicit origins on `ref` results and in structs.
- **Models get wrong**: the clearest evidence of all. Modular ships an official skill whose first section is a table of 30 or so removed spellings: `borrowed`, `inout`, `owned`, `fn`, `let`, `alias`, `read` and others were renamed one by one, and the file warns that a model will write `fn` by reflex and that this is always an error (https://github.com/modular/skills, `mojo-syntax/SKILL.md`, read 2026-12-22) **[P]**.
- **Cannot express**: nothing about allocation; the wildcard origin switches the checks off.
- **Take**: names of variables as sources. Leave: renaming after release. Freeze the words before the first public version.

### 3.4 Hylo: mutable value semantics

```hylo
subscript longest(_ a: String, _ b: String): String {
  if a.count() > b.count() { yield a } else { yield b }
}
```

- **Static** (https://docs.hylo-lang.org/language-tour/subscripts, /bindings) **[P]**: there are no references at all; a subscript lends a part of a value for the duration of its use (`let`, `inout`, `set`, `sink`), with exactly one `yield` on each path. **Run time**: a coroutine unless inlined. **Author writes**: no annotations.
- **Cannot express**: a projection stored in a structure of the same standing as any other value; iterators are awkward. The new compiler (https://github.com/hylo-lang/hylo-new) has about 1,012 commits, no release and is not ready for use.
- **Take**: value semantics as the way to explain the language: two names never see each other's changes. Leave: coroutines as the only way to project.

### 3.5 C#: the deployed proof that views need no lifetime names

```csharp
ref struct Lexer { ReadOnlySpan<char> src; int at; public ReadOnlySpan<char> Next() { /* ... */ } }
static Span<int> Tail(Span<int> xs) => xs[1..];       // no annotation
static Span<int> Pick(Span<int> a, scoped Span<int> b) => a;
```

- **Static** (language specification, section 16.8.15, page updated 2026-12-15, https://learn.microsoft.com/en-us/dotnet/csharp/language-reference/language-specification/structs) **[P]**: each value has one of four safe contexts; a call result gets the narrowest context of its arguments; `scoped` takes a parameter out of that rule.
- **Take**: the reversed default. C# assumes that every argument flows into the result and lets the author opt out; millions of lines work with it. We ask for a `from` clause only when there are several candidates, and the compiler prints the clause. **Leave**: only four contexts, which cannot say which argument it was.

### 3.6 Second-class references: Rue, Milo, Nim, and their critics

```
fn update(inout cache: Cache, borrow key: Str) { ... }   // Rue style: references exist only as parameters
```

- Rue (interview 2026-01-26, https://infoq.com/news/2026/01/steve-klabnik-rue-language-ai/) has affine values, `borrow` and `inout`, no lifetimes; its iterators cannot borrow containers. Milo (https://milo-language.github.io/milo/) allows references only as parameters and returns indexes, spans, copies or arena handles; its speed claims are self-reported. Nim lets a returned reference derive only from the first parameter (https://nim-lang.org/docs/var_t_return.html) **[P]**.
- Borretti shows that three simple checks are enough for soundness, and what is lost: stored iterators and returned references (http://borretti.me/article/second-class-references). Baxter argues that first-class stored references need lifetime parameters (https://safecpp.org/draft-lifetimes.html) **[P]**.
- **Take**: the simplicity, as long as views may also be returned, bound to names and put into other views. The recommended model is exactly this extension. It stays without parameters because views never enter owned types.

### 3.7 Group borrowing: Valen, Ante

- **Idea** (https://verdagon.dev/blog/group-borrowing, August 2025; https://verdagon.dev/blog/valen-group-borrowing, 2026-10-11) **[P]**: references carry a path such as `&Entity in world.entities[]`; many `mut` aliases may coexist; a change invalidates only references that point *into* the changed path. Ante (https://verdagon.dev/blog/ante-blending-borrowing-rc, 2026-06-28) separates shape-stable shared mutation from a temporary unique mode.
- **Gain**: an entity may attack itself, observers may point at each other. **Price**: signatures must say what they change, `noalias` facts get weaker, and neither description works out closures and threads.
- **Decision**: not in version one. Ids and `pair_mut` cover the 3D cases at the measured cost below 1 ns. Keep the door open: our loans already contain paths, so "loan on the shape" and "loan on the value" can be split later.

### 3.8 OxCaml: modes, stack allocation, `exclave_`, `[@zero_alloc]`

```ocaml
let[@zero_alloc] find_first (buf @ local) c = (* the whole call tree is checked *) ...
let[@zero_alloc] split buf = exclave_ stack_ (left, right)   (* allocated in the caller's region *)
```

- **Static** (https://oxcaml.org/documentation/stack-allocation/intro/, .../reference/, .../pitfalls/, .../miscellaneous-extensions/zero_alloc_check/) **[P]**: a `local` value cannot leave its region (function or loop body); `stack_` forces the stack; `exclave_` allocates in the caller's region and must be in tail position; mutable fields and array elements must be global.
- **`zero_alloc`** checks the whole call tree with summaries in the object files (under 0.5% larger), treats every unknown indirect call as allocating, and lists every offending instruction with its position. Two weak points: it runs after inlining, so the answer depends on optimisation flags, and by default it ignores paths that end in an exception.
- **Author writes**: `@ local`, `stack_`, `exclave_`, and interface files, because inference stops at the file.
- **Models get wrong**: the community skill file spends its space on exactly these points: a local value stored or returned, `exclave_` not in tail position, using a value twice in a `unique` position (https://www.skills.lc/avsm/oxmono/avsm-oxmono-claude-skills-oxcaml-skill-md).
- **Cannot express**: arenas that live longer than one call and shorter than the program, borrowing separate from stack placement (a planned split).
- **Take**: summaries, attributes, the full list of witnesses. **Change**: check before optimisation, include all paths, name the place (`in a`) instead of `exclave_`.

### 3.9 Region types: Cyclone, MLKit and ReML, Spegion, arenas of 2026, Capybara

```c
struct Req<`r> { char ?`r path; };                       // Cyclone: region variables in types
void handle(region_t<`r> h, struct Req<`r> *`r q) { char ?`r s = rnew(h) ...; }
```

- **Cyclone** **[P]**: porting C changed about 8% of the lines, and only 6% of those changes were region annotations, 124 in more than 18,000 lines; the default annotations were right 50 to 60% of the time in library code (PLDI 2002, https://www.cs.umd.edu/projects/cyclone/papers/cyclone-regions.pdf). The later system with unique pointers and dynamic regions ran a web server within 2% of C and compute-heavy programs at 1.06 to 1.66 times the time of C, with up to 23 times less memory than under the collector; moving one program to reference counts changed 22% of its code, and doubly linked lists do not fit unique pointers (2006, https://www.cs.umd.edu/projects/PL/cyclone/scp.pdf).
- **MLKit** infers regions for all values. The weakness is old and still there: values that live across a loop end up in a region that is never released. A 2026 master's thesis had to rework a chat service by hand from a 34 MiB peak to 150 KiB, and added explicit resets and run-time inspection to do it (https://elsman.com/mlkit/pdf/willen-thesis-2026.pdf) **[P]**. ReML makes the effects explicit (POPL 2024).
- **Spegion** (ECOOP 2025, https://arxiv.org/abs/2506.02182) makes regions non-lexical and splittable through effects. **When Lifetimes Liberate** (OOPSLA 2026, https://arxiv.org/abs/2509.04253, v3 March 2026) keeps one reference type for three placements (own, in an arena, in a scope), allows cycles inside an arena and is mechanised in Rocq. **System Capybara** (https://arxiv.org/abs/2607.09383, 2026-07-10) puts separation checking into Scala 3 with a soundness proof in Lean 4 that covers use after free and data races **[P]**.
- **Models get wrong**: no data for these languages; my expectation is that region variables fail like lifetimes do.
- **Take**: bulk release, one type for every placement (the 2026 result says this can be sound), defaults instead of region variables. **Reject**: invisible inference of regions. The author must see where memory goes.

### 3.10 Verona and Vale: regions as units of isolation

- **Verona, Reggio** (OOPSLA 2023, https://arxiv.org/abs/2309.02983) **[P]**: memory is a forest of regions, each reached through one `iso` reference; one region is open for change at a time; each region has its own strategy (arena, counts, collector); a region can be merged, frozen or sent to another thread. Opening a region through a field needs one dynamic check. The paper has no performance numbers. A dynamic version for Python followed in 2025.
- **Vale** (https://verdagon.dev/blog/generational-references) **[P]**: every reference carries a generation that is compared at each use; one benchmark went from 43.82 s unsafe to 48.57 s (+10.8%), against 54.90 s for counting. Region borrowing would remove many checks, but only the first part was prototyped.
- **Take**: a region with one root as a movable, owned value; a graph may do what it likes inside. **Reject**: generations on every reference; 11% everywhere and errors at run time. Generations belong into ids of long-lived graphs only.

### 3.11 Handles, pools, append-only tables

```
let id = pool.add(node)          // Id<Node>: 32-bit index, 32-bit generation
pool[id].next = other            // bounds check and generation compare, traps when stale
if let n = pool.get(id) { ... }  // or: optional view
```

- **Static**: only the type (`Id<Node>` is not `Id<Edge>`). **Run time**: one compare more than an index; see section 2. **Cost at the first use only**: take one view, then work on it without checks.
- **Models get wrong**: nothing special; ids look like integers in any language. The mistake to expect is keeping an id after `remove`, which the generation catches at run time.
- **Cannot express**: a compile-time proof that an id is alive. A contract can (`requires id in pool`).
- **Take**: `Pool<T>` with `Id<T>` where things are removed, `Table<T>` with a 4-byte `Row<T>` where things are only added. No generation is needed there.

### 3.12 Koka: `fip` and reuse of cells

```koka
fip fun reverse-acc( xs : list<a>, acc : list<a> ) : list<a>
  match xs
    Cons(x, xx) -> reverse-acc( xx, Cons(x, acc) )     // the cell of xs is reused
    Nil         -> acc
```

- **Static** (ICFP 2023, https://www.microsoft.com/en-us/research/uploads/prod/2023/05/fip-tr-v2.pdf) **[P]**: `fip` functions neither allocate nor free and use constant stack; `fbip` may free; `fip(n)` may allocate n cells. Parameters must be used exactly once and constructor sizes must match. **Run time**: counts and a uniqueness test; if the argument is shared, the function silently allocates. Reuse gave 1.59 to 2.47 times over the version without it. Static reuse with `malloc` as baseline gave 0.81 to 2.95 times (TFP 2026, https://tomasp.net/academic/papers/stafip/tfp26.pdf), and the gain shrinks with a bump allocator.
- **Take**: the idea of a *number* in the promise (`allocs <= n`). Leave the rest: with `mut` parameters the author updates in place directly.

### 3.13 Austral: linear types

```
borrow! file as f in R do write(f, "x"); end;    -- f: &![File, R]
close(file);                                     -- forgetting this is a compile error
```

- **Static** (https://austral-lang.org/spec/spec.html) **[P]**: a linear value is used exactly once on every path, never inside a loop that began after it; there are no exceptions. **Author writes**: every destruction, on every path.
- **Models get wrong**: no data. Forced explicit calls on every path are verbose, but the compiler finds each omission.
- **Take**: linearity for the few types where forgetting is a bug: a running GPU job, a file whose close can fail, a transaction. Everything else is released automatically. The next item explains why.

The Bun team gave the best evidence for automatic release **[P]**: of 150 merged fixes in 705,000 lines of Zig, 108 were near memory safety, and the largest group, 50, was missing cleanup on error paths; 19 were use after free, 18 bounds or overflow, 15 races or re-entrancy, 6 uninitialised or confused types (https://github.com/oven-sh/bun, `docs/rust-rewrite-plan.md` at commit eeb4d9f). After the move to Rust about 4% of 780,000 lines are in `unsafe` (https://bun.com/blog/bun-in-rust, 2026-07-08).

### 3.14 Zig and Odin: allocators as a habit

```zig
var arena = std.heap.ArenaAllocator.init(gpa);
defer arena.deinit();
const toks = try tokenize(arena.allocator(), text);
_ = arena.reset(.retain_capacity);          // toks now dangles; nothing says so
```

- **Static**: Zig 0.16 rejects returning the address of a local; nothing else. **Run time**: the safe allocator detects some errors in debug builds. **Author writes**: an allocator parameter on every allocating function (Zig), or nothing, because Odin passes `context.allocator` implicitly (https://odin-lang.org/docs/overview/).
- Zig 0.16 made the arena lock-free, gives `main` an arena and a general allocator, and prefers containers that do not store their allocator (https://ziglang.org/download/0.16.0/release-notes.html) **[P]**.
- **Models get wrong**: version drift. A 2026 study of 5,888 programs reports 1.4 to 8.7 times more tokens for Zig than for other languages for that reason (SSRN 7695922, only the abstract was readable).
- **Take**: allocation is visible in signatures; `reset` that keeps the pages. **Change**: the compiler knows what lives in the arena.
- Go went the other way: its arena package is on hold because the parameter spreads through every interface for a gain of 10 to 15% (https://go.googlesource.com/proposal/+/master/design/70257-memory-regions.md) **[P]**. This is why `in a` may be left out at calls inside an `arena` block (rule 16).

### 3.15 GPU: who may touch the buffer now

- **cuTile Rust** (https://arxiv.org/abs/2606.15991, June 2026) **[P]**: outputs are split into disjoint tiles before launch, by move or by exclusive borrow; the host cannot reach them until the kernel completes; the paper proves freedom from races. An equivalent Python program with a mistake changed 17 to 35% of its outputs between runs. Matrix multiplication reached 96.4% of cuBLAS; a launch costs 7.3 us, 0.8 us when a recorded graph is replayed.
- **NVIDIA CUDA Rust** (https://github.com/NVlabs/cuda-oxide, 2026-09-08) has `DisjointSlice`; shared memory still needs `unsafe`; early alpha **[P]**.
- **CUDA unified memory** (https://docs.nvidia.com/cuda/cuda-programming-guide/04-special-topics/unified-memory.html) **[P]**: where `concurrentManagedAccess` is 0 (Windows, WSL, Tegra), touching *any* managed memory from the processor while *any* kernel runs is a crash. The loan must then cover the whole managed heap.
- **Metal** **[P]**: `makeBuffer(bytesNoCopy:)` needs a page-aligned pointer and length; in shared mode the order of processor and GPU access is up to the program; Apple's sample rotates three buffers with a semaphore.
- **Take**: a launch borrows its buffers, read or `mut`; the job is a must-use value; the loan ends when it is waited for.

### 3.16 Rattle (Anthropic, 2026-12-17)

Rust syntax with contracts and proofs (https://github.com/anthropics/rattle) **[P]**. For this topic: values are linear unless they implement `Drop`; a panic aborts; allocation is fallible (`try_push`); a fixed arena has a `reset` that ends a lifetime it owns; bounds checks disappear behind `requires`. Two things to learn from its papers: its borrow checker is Polonius-like and its README lists dozens of lifetime corner cases, which our model avoids by not having lifetimes; and it names an open problem, no way to rule out stack or heap exhaustion. `noalloc` with a stack bound answers that. Its skill for agents says that missing imports are the most common error and tells the agent never to guess a name, because the tool prints it.

### 3.17 What language models get wrong

| Evidence | Finding |
|---|---|
| 86,726 failing Rust samples, 7 small and mid-size models (https://arxiv.org/abs/2608.00661, 2026-08-01) **[P]** | compile errors: 43.4% parameter types, 20.5% missing imports, 16.7% ownership and lifetimes, 6.1% trait bounds. After feedback only 12.9% of the ownership errors were fully fixed; in 53.5% the message went away and the tests failed |
| C to Rust translation (https://arxiv.org/abs/2505.10708) **[P]** | borrow errors repaired in 74.2% of cases, trait errors in 58.7% |
| Agents on real repositories (https://arxiv.org/abs/2602.22764, 2026) **[P]** | names and imports 43.7%, types and traits 32.6%; borrow errors not among the listed groups |
| 5,888 programs, nine models (SSRN 7695922, abstract only) | agents rarely tripped over the Rust compiler; Zig cost 1.4 to 8.7 times the tokens because of version drift |
| Official Mojo skill **[P]** | the first job of the file is to undo renamed keywords |

Conclusions for us, partly inference:

1. For strong agents the borrow checker is not the bottleneck. Unknown names, types and drifting spelling are. The language should stay close to spellings that models know, never rename, and print exact names.
2. Where ownership errors do happen, agents tend to silence the message and break the program. Messages must therefore state the *fact* ("`v1` still points into `s2`") and offer a repair that keeps the meaning, with its cost.
3. Removing lifetime parameters removes the one class of ownership errors that needs a change in many files at once.

### 3.18 The five questions in one table

"No data" means that I found nothing published about models and this language.

| Model | Checked statically | Costs at run time | The author writes | Models get wrong | Cannot express |
|---|---|---|---|---|---|
| Rust | uses, moves, races | bounds; `RefCell` flags | lifetimes on structs and signatures | lifetimes and double borrows; measured above | owner with its views; promises about allocation |
| Swift | nonescapable scopes, task isolation, exclusivity of structs | counts, copy on write, exclusivity of classes | `@_lifetime` behind a flag | attribute spellings of different snapshots | allocation promise per function; two dependencies in one value |
| Mojo | overlap of arguments, origins | nothing for references | conventions, origins on `ref` results | removed keywords | allocation promise; safety after a wildcard origin |
| Hylo | projections, exclusivity | coroutine unless inlined | nothing extra | no data | stored projections |
| C# | four contexts per value | collector | `ref struct`, `scoped` | no data | which argument a view came from; views inside heap objects |
| Rue, Milo | references exist only as parameters | bounds | `borrow`, `inout` | no data | stored references; in Rue borrowing iterators |
| Valen, Ante | paths, invalidation by change | nothing | what each function changes | no data | closures and threads are open |
| OxCaml | locality, uniqueness, sharing, allocation | collector for the rest | modes in interfaces, `exclave_` | escaping locals, tail position, double use | arenas that outlive a call |
| Cyclone | region variables, unique pointers | bounds, counts | region annotations, 6% of the porting changes | no data | doubly linked lists with unique pointers |
| MLKit, ReML | all regions | copying to empty a region | nothing, or explicit regions | no data | bounded memory in long loops without rework |
| Verona | isolation, capabilities | one check on entering through a field | capabilities, `enter` | no data | links between regions except through the root |
| Vale | owners | a compare at each use, +10.8% | little | no data | a compile-time guarantee |
| Koka | `fip` conditions | counts, uniqueness test | `fip`, owned parameters | no data | update of shared values without a copy; cycles leak |
| Austral | exactly one use | nothing | every destruction | no data | outside values consumed inside a loop |
| Zig, Odin | almost nothing | checks in debug builds | allocators, `defer` | version drift; forgotten cleanup on error paths | any guarantee |
| cuTile | tiles are disjoint, the host stays out | 0.8 to 7.3 us per launch | a partition per output | no data | tensors above rank 3, control below the tile |
| **Loans on places** | everything except staleness of ids | bounds, id compare, bump | `from`, `keeps`, `in`, `mut` at calls | expected: Rust habits (section 13) | section 11 |

---

## 4. The recommended model: complete rules

Everything in this section is **[O]**. Rules marked (T) are enforced by the reference checker; the others are specified here and not yet tested.

### 4.1 Types

| Class | Members | Copied by | May lean on places |
|---|---|---|---|
| plain | numbers, `bool`, ids, `copy struct` of plain fields, string literals | plain use | never |
| owned | `String`, `List<T>`, `Map<K, V>`, `Pool<T>`, `Box<T>`, structs and enums of owned and plain parts, `GpuBuf<T>` | `.copy()`, written out | only through an arena it was made in |
| view | `str`, `[]T`, `[]mut T`, `ref T`, `ref mut T`, `fn(...)`, `view struct`, any generic type with a view argument such as `List<str>` | read views copy freely, `mut` views move | always |

**R1 (T).** The class follows from the fields. A struct with a view field must be declared `view struct`; otherwise error M0100. The word is redundant for the compiler. It is there for the reader: such a value cannot go into a long-lived place. A `copy struct` may only have fields that are copied by plain use (M0123).

Every value is complete before it is used: a struct literal names all fields (E0018), a function returns a result on every path (E0019), a `match` covers every case (E0020).

**R2 (T).** Assignment and passing move an owned value. Using a moved value is an error, also when the move happens in the previous round of a loop. Copies of owned values are calls, so that every allocation has a place in the text. `.copy()` does not exist for a value that contains an exclusive view or a duty (M0123).

**R3 (T).** Binding a read view of a small copyable value copies it: `if let id = map.get(key)` gives an `Id`, not a `ref Id`. This removes the most common useless loan. `match x` and `if let` on a place bind the other parts as views. To move the parts out, write `match take x { ... }`; `x` is gone afterwards (specified, not yet in the checker).

**R4 (T).** `must view struct` and `must struct` are values that have to be finished by a call that takes them (`job.wait()`, `file.close()?`). Everything else is released automatically at the end of its scope. The duty cannot get lost (M0114): a struct, enum, tuple, box or list that contains such a value inherits it, until every part is finished or handed on; overwriting an unfinished value is an error; a function that takes one has to finish it; an arena does not accept it; a `move` closure cannot take it over, because nobody knows whether the closure will be called.

### 4.2 Parameters

| Mode | Meaning | At the call | The callee may |
|---|---|---|---|
| `x: T` | read | `f(x)` | read; not change, keep or give away. Copyable values arrive by value, others by address; the address itself has no meaning |
| `mut x: T` | exclusive | `f(mut x)` | change, replace |
| `take x: T` | ownership | `f(x)` | anything; the caller cannot use `x` afterwards |
| `in a: Arena` | a place for new memory | `f(..., in a)` or left out, see R16 | allocate there |

**R5 (T).** `mut` is repeated at the call (M0122, fixed automatically). Receivers are not marked: `xs.push(1)`.

**R6 (T).** In one call, a `mut` argument may not overlap any other argument, nor anything the other arguments lean on (M0103). Arguments are evaluated from left to right; the exclusive access begins at the call, so `xs.push(xs.len())` is fine.

**R7 (T).** Everything is constant unless it says otherwise: `let`, read parameters and read views cannot be changed (M0120, M0121). This holds for everything behind them: a `mut` view that is reached through something readable can only be read.

### 4.3 Places and loans

A *place* is a variable and a path: `w`, `w.pos`, `w.pos[..]`, `p.*`. All indexes are one step `[..]`, because the compiler cannot tell `i` from `j`. Two places overlap when one path is the beginning of the other. Different fields never overlap.

Making a view of a place creates a *loan*: read or `mut`.

| While this loan can still be used | read the place | change it or pass it as `mut` | move, reset, reassign or release it |
|---|---|---|---|
| read loan | allowed | error | error |
| `mut` loan | error | error | error |

**R8 (T).** A loan lasts until the last use of any value that holds it, on each path separately. That is the rule of Polonius, computed without lifetime variables (section 8). A lookup that returns early leaves no loan on the other path.

**R9 (T).** A read view that comes out of a `mut` call holds only a read loan. Rust keeps the exclusive loan; the difference is sound here because a read view cannot change anything. Exception (not tested): when the source type contains a `Mutex` or an atomic, the loan keeps the mode of the parameter.

**R10 (T).** A store through memory is a use of that memory: `xs[i] = v` and `v.f = x` need `xs` and `v` to be valid. A store into a plain field of a local struct does not.

**R11 (T).** Taking a view through another view: from a read view, the new one leans on the same places as the old one and does not lock the old one. From a `mut` view, the old one is locked while the new one lives.

An owned value in a place that expects a view is **viewed, never moved in**: `print(s)` with a `String`, `words.push(s)` into a `List<str>`, a field, a result. A temporary lives until the end of its statement, the blocks of an `if` or `match` included. So `print(String.from("x"))` is fine, and storing or returning such a view is M0101. My first version did not state this rule, and the hole was real (section 5).

### 4.4 What a value leans on: its memory and its contents

Every value has two sets of places, known only to the compiler: where its **own memory** is, and what its **contents** lean on. This distinction is what makes temporary arenas usable: a list of words lives in the scratch arena, the words live in the source text, and a word may leave.

| Operation | Own memory of the result | Contents of the result |
|---|---|---|
| `ref x.f`, `x[a..b]` where `x` is owned | the place | everything `x` leans on |
| slice or copy of a view | as before | as before |
| `mut v[a..b]` from a `mut` view `v` | `v.*`, and as before | as before |
| `List<T>(in a)`, `String.from(s, in a)` | `a` | nothing (for owned element types also `a`) |
| copy or take an element out of a list, slice or `ref` | the contents of the container | the contents of the container |
| `S{ f: v }`, `list.push(v)`, `x.f = v` | unchanged | plus everything `v` leans on |
| read a field out of a struct | everything the struct leans on | the same |
| call | by the signature, 4.5 | by the signature |

**R12 (T).** A store through a `mut` view also reaches the places the view may point to: after `let r = mut out; r.push(v)`, `out` leans on whatever `v` leans on (program 25 of section 7). Two limits keep this rule from rejecting good programs: the store reaches only what the view pointed to *before* it, and only what the type of that place can hold. Numbers hold nothing, and an owned value holds no view, only memory of an arena. Without these limits a list of exclusive slices is impossible, and that is the normal work list of tensor and rendering code: `jobs.push(Job{ from: a[..], into: mut b[..] })`, then `par for j in mut jobs`.

**R13 (T).** A struct has one combined set for all its fields. Tuples keep their parts separate until they are stored. For that reason **a value cannot point into itself** (M0115): a struct that owns a text cannot also hold slices of that text, and a struct that owns an arena cannot hold lists made in it. Use ranges or ids, or a region (4.7).

### 4.5 Signatures

```
fn name<T>(a: str, mut out: List<str>, take s: String, in m: Arena) -> View
    from a, m           // the result may lean on these
    keeps out <- a      // after the call, out may lean on a
    noalloc | noheap    // promises, 4.12
    grows out           // which containers of the caller may grow, needed with noheap
```

**R14 (T).** The clauses speak only about parameter names, and only views need them:

- One candidate: write nothing. `fn first_word(s: str) -> str` leans on `s`.
- Several candidates: the clause is required, and the error message contains it ready to paste (M0106).
- Type parameters carry their own facts: `fn push(mut self: List<T>, take x: T)` moves whatever `T` leans on into the list, with no clause. This covers all containers.
- For a parameter that is itself a view, `from p` means what `p` points to. A result that points into the parameter variable itself, for example into a buffer inside the iterator, says `from ref self`. That is a lending iterator. The same clause is required when the result is a piece of something that the parameter holds *exclusively*: otherwise two calls would hand out the same exclusive piece (M0106). A read view inside the parameter, such as the source text of a lexer, needs only `from self`.
- With `in m`, the own memory of the result is in `m` without a clause. If contents are there too, `from ..., m` says so.
- A clause wider than needed is allowed, a narrower one is an error. Callers rely on the clause and never on the body.

**R15 (T).** What happens to the parts of an *owned* parameter is inferred and never written by the author: whether they end up in the result, in another parameter, or in a long-lived place. It matters only for values that were made in an arena, so an error can appear only at a call that passes such a value (program 28 of section 7). In a published interface the tool prints the inferred clauses. A function type has no room for `keeps` or for these facts, so a function that has any cannot be given as a value (M0124).

### 4.6 Where new memory comes from

**R16 (T).** A function that allocates for its caller has an `in` parameter. If a call leaves it out, the place is the first of: the innermost `arena` block around the call in the same function; the function's own `in` parameter; the heap. This is decided by looking at the text of one function; nothing dynamic is passed around. The compiler and the editor show the chosen place on request.

Rejected forms: a hidden allocator in a context (Odin) hides the cost from the reader; an extra argument that spreads through every interface is what stopped the arena proposal of Go.

**R17 (T).** `arena name(size) { ... }` opens an arena for a block and makes it the default place. `Arena(size)` is a value for arenas that are reset. For the checker an arena is a variable and allocation is a read loan on it. All rules about arenas follow without a special case:

- it cannot be reset or released while a value in it can still be used (M0107, M0108);
- an inner arena may hold values that lean on an outer one, not the other way round;
- in `par`, each branch that allocates gets its own part of the arena, and the parts are joined to it when the block ends. A list that grows in a branch takes new memory from the branch's part. This keeps the bump free of atomics; it is specified here and not tested.

**R18.** Containers remember where they live: one bit of the capacity marks arena storage, and the arena is found through the header of the 64 KiB chunk. `push` grows a list where it already is. Releasing a value in an arena does nothing.

**R19.** Release of an arena runs no code. Values with a duty (`must` types, or parts that own heap memory) therefore cannot be handed over to an arena. An owned list that lives in an arena and holds heap strings is still released normally at the end of its scope; if the compiler can show that no element owns heap memory, it skips the loop. The allocation report tells which case applies.

**R20 (T).** `freeze` turns a finished `String` or `List<T>` into `str` or `[]T` and gives the memory to the arena: no copy if it already lives there. This is how parsers build trees of slices. Without an arena or region as the place it is an error (M0125), because nobody would release the memory.

**R21 (T).** `arena name(size) fixed { ... }` is part of the stack frame. It never grows, a full arena is reported by the `_within` operations and traps in the others, and it is allowed under `noalloc`.

### 4.7 Regions: owner and views in one value

**R22 (T).** `region r { ...; value }` is an expression of type `Region<T>`. `value` may lean only on `r` (M0109), and nothing outside may still lean on `r` when the block ends (M0107). The result is an owned value: it can be stored in a struct, sent to another thread and released at once. Its memory does not move when the value moves.

`d.root()` gives the `T` as a view of `d`. `d.edit(|mut root, r| ...)` allows changes and new memory in `r`; since `r` has no name outside, nothing can leave, and what comes in has to be copied into `r`. A region costs one chunk, so use it for documents, scenes and messages, not for small objects.

Regions nest by merging, not by pointing: `r.adopt(d)` takes a finished region `d`, links its chunks into `r` without copying, and returns the root as a value that lives in `r`. Workers can so build parts of a scene that the main thread joins into one. (`edit` and `adopt` are not in the reference checker.)

This replaces self-referential structs, `Pin` and macros that build such structs.

### 4.8 Graphs, caches, trees with parents

**R23 (T for types, run time for staleness).** Long-lived links are ids.

| | `Pool<T>` with `Id<T>` | `Table<T>` with `Row<T>` |
|---|---|---|
| Id | 8 bytes: index and generation | 4 bytes |
| Remove one element | yes | no, only all |
| Check at use | bounds and generation, in the slot | bounds |
| Stale id | `pool[id]` traps, `pool.get(id)` gives none | cannot happen before `clear` |
| Several `mut` at once | `pair_mut(a, b)`, one test, traps when they are the same | the same |

A slot whose generation runs out is retired. Ids are plain values: they can be stored anywhere, compared, saved and sent. A contract `requires id in pool` lets a proof remove the check. The check is paid once per visit: `let t = tasks.get_mut(id) else { continue }`, then a plain view.

### 4.9 Closures

**R24 (T).** A closure given as an argument (`fn(...)` parameter) captures by reference. It is a view: captured places are on loan until its last use, and calling it is a use. It never allocates. What it stores into a captured container counts from the moment the closure is made.

A call of a `fn(...)` value is a **change** of that value, because it may change what it captured. Two parallel branches can therefore not call the same one (M0112), and it moves instead of being copied. `fn(...) parallel` is the type of functions that change nothing outside; those can be called from several threads and copied. The result of a call through a function value leans on every argument and on everything the function captured.

**R25 (T).** A stored callback has type `Fn(...)`. It must be written with `move`, captures only values that own everything they hold (ids, numbers, strings, shared data), treats its captures as constants (which makes it safe to call from several threads), and keeps its captures inline up to a size fixed in the type (`Fn(...; 32)`, default 32 bytes; larger is an error that suggests `Box`). What it needs besides, for example the application, comes as a parameter at each call. Capturing by reference is error M0110.

### 4.10 Threads

**R26 (T).** `par { a; b }` runs the statements at the same time and ends when all have ended. The branches may use local variables freely, as long as no place is changed by one branch and touched by another (M0112). **Views made before the block count too:** whatever a branch uses, directly or through a view, a closure or a GPU job, stays on loan during all the other branches, whatever their order in the text. Checking the branches one after the other is not enough, because a loan would then end inside the first branch (program 34 of section 7). `par for part in xs.chunks_mut(n)` does the same for iterations; a change of anything except the iteration's own element is an error, and the message offers a reduction. The iterator of a `par for` must not hand out pieces of its own buffer (`from ref self`), because its next step would overwrite them (program 35). Each statement of `par` is a branch with its own scope; statements that belong together go into a block. `return`, `?`, `break` and `continue` cannot leave a branch while the others still run (M0112): each branch stores its result, and the function looks at the results after the block. The threads exist from the start of the program, so `par` allocates nothing.

**R27 (T).** `spawn`, channels and `Shared<T>` accept only values that lean on nothing (M0111). Such a value may cross threads, with no marker to write, except types declared `thread_bound` (window handles, an open arena, thread-local caches).

**R28 (T for the closure).** Shared changeable state exists in three library types only: `Mutex<T>` with `m.with(|s| ...)`, atomics, and channels. The closure form needs no guard object, so there is nothing to keep too long or drop too early. `with` gives back what the closure gives back, and that value must not be or contain a view (M0126, program 36): return a number or a copy. `Shared<T>` is an immutable value with an atomic count. Without a `Mutex` inside it cannot form a cycle; with one it can, which leaks memory but never dangles, and the compiler can warn about types that reach themselves that way.

### 4.11 GPU

**R29 (T).** Buffers are `GpuBuf<T>`: page-aligned, unified, visible to the processor as `[]T`. `gpu.run(kernel, a, mut out)` returns a `Job` that leans on `a` with a read loan and on `out` with a `mut` loan. Until `job.wait()`, the processor may read `a` and may not touch `out` (M0113). `Job` is a `must` value (M0114), also on the path of a `?`.

**R30 (T).** For several frames in flight the loan would have to live in a struct, so ownership moves instead: `gpu.submit(buf)` takes the buffer and returns an owned `Ticket`, `ticket.wait()` gives the buffer back (program 20). A ticket that is released without `wait` waits first, because the card still uses the memory (not tested).

**R31.** On CUDA systems without concurrent managed access, a running job leans on the managed heap as a whole; the target description decides, the source text stays the same. A discrete card gets explicit copies through the same `Job` type.

### 4.12 Promises about allocation

**R32 (T).** The compiler computes for every function the set of places it may allocate from: own arenas, the `in` parameter, the places of `mut` parameters that may grow, the heap. The set is computed on typed code **before** optimisation, over all paths including error paths. An optimiser may remove allocations; it never changes the answer. `noheap` still allows an arena to map a page the first time; a frame loop that must never fault calls `mem.warm(bytes)` once.

| Promise | Allowed |
|---|---|
| `noalloc` | nothing, except `fixed` arenas |
| `noheap` | own arenas, the `in` parameter, growth of containers named in `grows` |
| `noalloc stack <= 4.kib` | the same with a bound on the stack; recursion needs a measure |

**R33 (T).** A call through a function value counts as "may use the heap" unless its type says `noalloc` (M0203). A local closure in a `let` is not such a value: its body is known. The promise is checked where a function is given for such a type: a closure or a named function that may allocate is rejected there (M0204).

**R34 (T).** The report lists every site with the chain of calls and the place, not only the first one. Section 9 shows the format.

### 4.13 Errors and traps

**R35 (T).** Failures are values: `T ! E`, `?` returns early. Every exit releases the same things in the same order; the author writes nothing. `must` values are the exception and the compiler finds each path that forgets them (programs 15 and 27).

**R36.** Traps (index out of range, stale id, failed assertion, overflow) do not unwind and run no destructors. In a program they end the process. In a server or a tool host the unit is a *task* with its own region: a trap ends the task and releases its region as a whole, after waiting for its GPU jobs, because the card may still write into the memory. A `Mutex` that was open at that moment is marked broken, and later users get an error.

### 4.14 Growth

**R37 (T).** `push` is a `mut` access. No view of the list can be alive, so growth can move the elements and iterators cannot be invalidated. Loops hold a loan on what they walk over.

**R38.** Four ways to avoid growth: `reserve` and then `push_within` (reports a full list, allowed under `noalloc`); `List<T, N>` with inline storage; growth in place when the list is the last thing in its arena, which is the usual case for one list being built; `Table<T>` in chunks, whose elements never move.

### 4.15 What may be stored where

| Destination | Accepts |
|---|---|
| local variable, `view struct`, element of a local container | everything; the container then leans on it |
| field of an owned struct | no view types (M0100); values from an arena are accepted while the struct is a local, which then leans on the arena |
| through a `mut` parameter | values that lean on nothing; others need `keeps` (M0105) |
| `Region` root | only what was made in the region (M0109) |
| `Shared`, `Mutex`, channel, spawned thread, `Fn` captures, `Ticket` | only values that lean on nothing (M0110, M0111, M0119) |
| arena | everything except values with a duty |
| global constants | plain data and literals; there are no changeable globals |

### 4.16 Escape hatch

`unsafe` blocks exist in the standard library and in bindings to C. The package manifest must allow them, and a tool lists all of them with the reason text that each block requires. Ordinary programs, including all of section 6, need none.

---

## 5. How the rules were tested, and what the tests missed

All files are in `<work>/lab/w-memory/viewck/` (temporary folder).

1. **A reference checker** (`check.py`, `syntax.py`, `std.v`): lexer, parser, types, a graph of small operations, liveness, source sets, conflicts, allocation summaries, messages in text and JSON. It implements the rules marked (T). It needs 0.07 s of Python for the 22 programs (417 lines, 1,074 operations); a compiled version should need well under a millisecond, which I have not measured.
2. **Programs**: 22 correct ones and 37 wrong ones (sections 6 and 7). The programs of section 6 are the files that were checked, and the messages of section 7 are the output of the checker; nothing there was typed by hand. The allocation reports of section 6 are regrouped to save space.
3. **Random programs against a model machine** (`fuzz.py`). The generator writes programs with strings, slices, lists of both, view structs, views of views, arenas with resets, loops, branches, moves and calls to 17 library functions with all kinds of clauses. The machine executes them with random branches and stops at any use of memory that was freed, moved or changed since the view was made. A program that the checker accepts and the machine stops is a hole in the rules, or a mistake of the machine.
4. **Attacks** (`adv.py`): 352 short programs written to break the rules, each with its verdict written down before the first run. 61 of them are correct programs, to notice rules that are too strict.
5. **Combinations** (`matrix.py`, 214 lines): programs built from tables, so that the verdict is known by construction. Most wrong programs have a correct sibling that is built from the same parts, for example with the use before the change instead of after it.

| Table | What is combined | Wrong programs | Correct programs |
|---|---|---|---|
| views | 22 ways to hold a view, 10 kinds of source, every way to end the source, 8 contexts: straight, loop, one path, closure, parallel branches in both orders, parallel loop, inner block | 4,078 | 2,934 |
| two places at once | 7 kinds of root, 36 pairs of paths, 14 ways to use both at the same time | 1,873 | 1,766 |
| results | 7 argument types, 5 result types, 12 bodies, 4 `from` clauses, what the caller does next | 3,010 | 1,050 |
| stores | 7 argument types, 8 containers, 9 bodies, 4 `keeps` clauses, what the caller does next | 3,437 | 1,617 |
| values in an arena | 11 kinds of value, 13 ways out | 134 | 99 |
| duties | a job and an open file, 7 holders, 25 ways to lose them | 338 | 33 |
| promises | 14 allocating sites and 3 harmless ones, 12 ways to reach them, `noalloc` and `noheap`, direct or one call away | 672 | 144 |
| together | | 13,542 | 7,643 |

6. **Broken rules** (`mutants.py`): drop one rule from the checker and see whether 3, 4 and 5 notice.
7. **Repairs** (`repairs.py`): apply every repair that a message offers, as printed, and check the result.
8. **False alarms** (`fresh/`): twelve ordinary programs written after eight rounds of attacks (word count, scene update, ring buffer, line iterator, matrix product, undo stack, map with a closure, two GPU steps, producer and consumer, merge, configuration parser, task queue). Eleven were accepted at the first attempt. The undo stack was rejected: it has to move a text out of a local enum, and `match` only binds views. That is why R3 now has `match take`. I wrote these programs knowing the rules, so they say little about how often a newcomer or a model would be stopped.

**The order of events is the most useful result.** The first version went through 80,000 random programs. It accepted 38,111 of them and none failed; a draft of this report already called such numbers strong evidence. Then I applied the printed repairs, and two results that should have been rejected were accepted. Rounds of attacks followed, each against the corrected checker:

| Step | Programs | Wrongly accepted | Kinds of hole |
|---|---|---|---|
| repairs | 44 | 2 | (1) an owned temporary where a view is expected |
| attacks, round 1 | 58 | 4 | (2) calling a closure was not a use of it; (3) a value left a region through an outer list; (4) an exclusive view behind something readable could be changed |
| round 2 | 40 | 4 | (5) what a closure stores was forgotten when it was called directly; (6) a running job lost by overwriting it, by a function that forgets it, in an arena |
| reading the code | | | (7) a variable first bound to a literal was not tracked when it later held a view |
| round 3 | 26 | 0 | one correction of round 2 was incomplete |
| round 4 | 36 | 6 | (8) `noalloc` bypassed by an allocating callback; (9) one closure that changes a list called from two parallel branches |
| round 5 | 26 | 14 | (10) a struct that points into itself; (11) the same exclusive piece handed out twice; (12) copies of exclusive views; (13) leaving a parallel branch early, or using a variable of another branch |
| round 6 | 23 | 9 | (14) calls through function values lost what the result leans on, `keeps`, and the inferred facts; (15) a duty hidden in a struct or enum |
| round 7 | 24 | 6 | (16) missing fields, results and cases; (17) `freeze` without an arena |
| round 8 | 24 | 0 | here I declared the rules final |
| round 9, lists of exclusive views | 25 | 0 | but 7 correct programs were rejected |
| round 10, views made before `par` | 21 | 13 | (18) **a data race**: a view used in one branch did not protect its source from the other |
| round 11, everything else that overlaps in time | 31 | 0 | |
| probes | 9 | 5 | (19) a parallel loop over an iterator that reuses its buffer; (20) a duty lost inside a `move` closure |
| combinations | 21,185 | 6 | (21) a closure stored a view that it made through an exclusive view |

Every kind is corrected in section 4 and in the checker. Fourteen of the 21 were gaps in the written rules; the others were slips in the checker or loose wording. Seven concern closures and function values, four concern things that overlap in time.

Hole 18 is the one to learn from. It is a textbook race, it contradicts the first requirement of this report, and it survived 80,000 random programs and eight rounds of attacks. No random program contained a parallel block. None of the wrong programs in the attacks made a view before the block. The first one that did, in round 9, was rejected for a different and wrong reason, so its verdict looked right; the race showed only after that false alarm was repaired. And round 9 itself happened only because I looked into a strange extra message in a program that was rejected correctly.

What follows for the real compiler:

- **Build the combinations first.** They need few lines, they cover everything that is in their tables, and the correct siblings measure false alarms at the same time. Run against the version that I had declared final, they show 842 wrongly accepted and 177 wrongly rejected programs at once; against the first version, 1,821 wrongly accepted ones.
- **Check the reason of a rejection, not only the verdict.** A false alarm can hide a hole.
- Random programs show only that the shapes which the generator writes are safe. When a rule is added, first check that the test fails without it.
- More holes are likely where features meet that share no table: regions with threads, tables with jobs, generic code with duties.

**Results for the corrected version [T].** All 352 attacks and all 21,185 combinations get the right verdict; none of the 7,643 correct combinations is rejected. 20,000 new random programs, now with the shapes that had been missing (owned values and temporaries in view slots, stores into elements, closures, structs that own a text and hold views, lists of exclusive views, parallel branches): 8,146 accepted, 11,854 rejected. Of the accepted ones **0** failed in 25 random executions each (the machine could not finish 36 programs). Of the rejected ones, 9,497 really fail in one of 25 runs; for 2,357 (20%) no failing run was found. Two alarms on the way were mistakes of the model machine, not of the rules: it captured a whole struct where the closure reads one field, and it did not know `for x in mut list`.

Dropping one rule at a time (1,000 random programs with a new seed, all attacks, a sample of 693 wrong combinations):

| Rule dropped | Wrong random programs that then pass | Attacks | Combinations |
|---|---|---|---|
| stores through `mut` views reach their target | 2 | 19 | 21 |
| a store into an element uses the container | 0 | 9 | 0 |
| a value in an arena is tied to it | 11 | 13 | 10 |
| no view outlives its variable | 34 | 51 | 19 |
| no assignment while viewed | 27 | 12 | 24 |
| `keeps` is applied at the call | 2 | 3 | 82 |
| generic parameters carry sources | 10 | 60 | 153 |
| `from` ties the result to the argument | 28 | 31 | 31 |
| a moved value cannot be used | 84 | 9 | 0 |
| `reset` needs the arena for itself | 3 | 7 | 13 |
| change needs exclusive access | 33 | 33 | 207 |
| contents of owned parameters reach other parameters | 4 | 1 | 0 |
| contents of owned parameters reach long-lived places | 0 | 2 | 0 |
| a value kept forever owns everything | 1 | 7 | 1 |
| liveness follows loops | 0 | 2 | 24 |
| an owned value in a slot for a view is viewed, not moved in | 24 | 5 | 0 |
| calling a closure is a use of it | 35 | 9 | 34 |
| what a closure stores counts from its creation | 0 | 6 | 21 |
| a value cannot point into itself | 1 | 5 | 0 |
| a view behind something readable is only readable | 0 | 3 | 0 |
| nothing outside leans on a closed region | 0 | 1 | 0 |
| a piece of an exclusive view stays on loan from its holder | 0 | 2 | 0 |
| the result of a function value leans on arguments and captures | 0 | 2 | 0 |
| calling a function value that may change its captures is a change | 0 | 4 | 0 |
| a function that keeps something is not a value | 0 | 3 | 0 |
| `noalloc` is checked where a function is given | 0 | 3 | 0 |
| a duty is not lost by overwriting | 0 | 1 | 0 |
| a duty is not lost in a parameter | 0 | 3 | 1 |
| a duty is inherited by what contains it | 0 | 4 | 1 |
| exclusive views and duties are not copied | 0 | 1 | 0 |
| nothing leaves a parallel branch early | 0 | 4 | 0 |
| what one parallel branch uses is protected in the others | 5 | 14 | 55 |
| a parallel loop cannot use an iterator that lends its own buffer | 0 | 2 | 0 |
| a closure cannot take over a duty | 0 | 2 | 2 |
| a closure's store counts also for views made through an exclusive view | 0 | 1 | 0 |
| the result of a lock owns what it holds | 0 | 3 | 0 |
| none, the checker as it is | 0 | 0 | 0 |

Of the 36 rules, the random programs notice 16, the attacks all, the sample of combinations 17. A zero means that the shape is not written, or too rarely for this number of programs. The attacks were written with these rules in mind, so their column shows that each rule is needed, not that the list is complete.

What the tests do not cover: GPU jobs and spawned threads are checked by the rules but not executed; the machine runs the statements of parallel branches in random order, one at a time; `Region`, `Pool`, `Map` and `match` appear only in attacks and combinations; the machine checks memory, not values. A machine-checked proof is still needed. The two proofs of 2026 for neighbouring systems (section 3.9) suggest that it is feasible.

---

## 6. Twenty-two programs that are accepted

Each program was checked by the tool; the lines under "allocates" are its report. `HEAP` means the general heap, `place of x` means wherever the caller put `x`.

### 6.1 Parameter modes and a promise

Slices are made at the call (`mut v` becomes `[]mut f32`).

```
fn sum(xs: []f32) -> f32 noalloc {
    var s = 0.0
    for x in xs { s += x }
    return s
}
fn scale(xs: []mut f32, k: f32) noalloc {
    for x in mut xs { x *= k }
}
fn main() noheap {
    var v = [1.0, 2.0]
    scale(mut v, 2.0)
    let half = v[0..1]
    show(half.len())
}
```
```
no allocation: sum, scale, main
```

### 6.2 Returning a view into an argument

`title` cannot be changed while `w` is used. With a single candidate the clause is left out.

```
// A result that is a view names the parameters it may point into. Nothing else is written.
fn longest(a: str, b: str) -> str from a, b {
    if a.len() > b.len() { return a }
    return b
}
fn first_word(s: str) -> str {          // one candidate: the clause may be left out
    if let i = s.find(" ") { return s[0..i] }
    return s
}
fn main() {
    let title = String.from("the long title")
    let w = longest(title, "short")
    print(first_word(w))
    print(title)
}
```
```
allocates:
  main:
    line 11  HEAP               String.from
no allocation: longest, first_word
```

### 6.3 Parser that returns slices of the input

`Json` is a tree of slices. `items.freeze()` gives the list's memory to `a` without a copy. The clause says that the tree leans on the text (`lx`) and on the arena. `Lexer.next` returns pieces of the text, not of the lexer, so the lexer can move on while old tokens are in use.

```
// Tokens and tree are slices of the input; the storage lives where the caller says.
view enum Json { Text(str), Array([]Json) }
view struct Lexer { src: str, at: int }

fn Lexer.next(mut self) -> ?str from self {              // one character per token, to keep it short
    if self.at >= self.src.len() { return none }
    let start = self.at
    self.at += 1
    return self.src[start..self.at]
}
fn parse(mut lx: Lexer, in a: Arena) -> Json ! int from lx, a {
    var items = List<Json>()
    while let t = lx.next() {
        if t == "]" { break }
        if t == "[" { items.push(parse(mut lx)?) } else { items.push(Json.Text(t)) }
    }
    return Json.Array(items.freeze())
}
fn main() -> int ! int noheap {
    arena load(64.kib) {
        let text = read_all("a.json")?
        var lx = Lexer{ src: text, at: 0 }
        let tree = parse(mut lx)?
        match tree {
            Array(xs) => { return xs.len() }
            Text(t) => { return t.len() }
        }
    }
}
```
```
allocates:
  parse:
    line 15  place of a         List.push
    line 15  place of a         List.push
    line 17  place of a         List.freeze
  main:
    line 21  arena load         read_all
    line 23  arena load         parse -> List.push
no allocation: Lexer.next
```

### 6.4 Text and tree in one value

Rust rejects this shape (E0505, E0515). `Region<Doc>` is an owned value: store it, send it, drop it.

```
// Text and the tree that points into it travel together, as one owned value.
view struct Doc { text: str, words: List<str> }
fn load(path: str) -> Region<Doc> ! int {
    let d = region r {
        let text = read_all(path)?.freeze()     // the bytes now belong to `r`
        var words = List<str>()
        for w in text.words() { words.push(w) }
        Doc{ text, words }
    }
    return d
}
fn main() -> int ! int {
    let d = load("a.txt")?
    let doc = d.root()                          // a view into `d`
    for w in doc.words { print(w) }
    return doc.words.len()
}
```
```
allocates:
  load:
    line 5   region r (heap)    String.freeze
    line 5   region r (heap)    read_all
    line 7   region r (heap)    List.push
  main:
    line 13  HEAP               load -> read_all
```

### 6.5 Look up, else insert

Accepted because the loan of `v` ends on the path that does not return it. `keeps m <- a` says that the new strings come from the caller's arena.

```
// Rust needs Polonius for this one (problem case 3).
fn entry(mut m: Map<int, String>, k: int, in a: Arena) -> ref mut String from m grows m keeps m <- a {
    if let v = m.get_mut(k) { return v }
    m.insert(k, String.new())
    return m.get_mut(k)?
}
fn main() {
    var m = Map<int, String>()
    let e = entry(mut m, 7)
    e.push("hello")
    let f = entry(mut m, 8)
    f.push("again")
}
```
```
allocates:
  entry:
    line 4   place of m         Map.insert
  main:
    line 9   HEAP               entry -> Map.insert
    line 10  HEAP               String.push
    line 11  HEAP               entry -> Map.insert
    line 12  HEAP               String.push
```

### 6.6 Graph with cycles

Ids make cycles harmless; the pool releases everything at once. `reach` promises `noheap` and names the one container that may grow.

```
// Links are ids; the graph may contain any cycle, and it is released as a whole.
struct Node { name: String, out: List<Id<Node>>, seen: bool }
struct Graph { nodes: Pool<Node> }

fn Graph.link(mut self, a: Id<Node>, b: Id<Node>) grows self {
    self.nodes[a].out.push(b)
    self.nodes[b].out.push(a)
}
fn Graph.reach(mut self, from_: Id<Node>, mut todo: List<Id<Node>>) -> int noheap grows todo {
    var n = 0
    todo.push(from_)
    while let id = todo.pop() {
        if self.nodes[id].seen { continue }
        self.nodes[id].seen = true
        n += 1
        for next in self.nodes[id].out { todo.push(next) }
    }
    return n
}
fn main() {
    var g = Graph{ nodes: Pool<Node>() }
    let a = g.nodes.add(Node{ name: String.from("a"), out: List(), seen: false })
    let b = g.nodes.add(Node{ name: String.from("b"), out: List(), seen: false })
    g.link(a, b)
    arena tmp(64.kib) {
        var todo = List<Id<Node>>()
        show(g.reach(a, mut todo))
    }
}
```
```
allocates:
  Graph.link:
    line 6   place of self      List.push
    line 7   place of self      List.push
  Graph.reach:
    line 11  place of todo      List.push
    line 16  place of todo      List.push
  main:
    line 22  HEAP               Pool.add
    line 22  HEAP               String.from
    line 23  HEAP               Pool.add
    line 23  HEAP               String.from
    line 24  HEAP               Graph.link -> List.push
    line 27  arena tmp          Graph.reach -> List.push
```

### 6.7 Changing a list while walking over it

The three correct ways: swap out by index, append with a fixed bound, change in place. The wrong way is program 3 of section 7.

```
// The right ways to change a list while walking over it.
fn drop_negative(mut xs: List<int>) noalloc {
    var i = 0
    while i < xs.len() {
        if xs[i] < 0 { xs.swap_remove(i) } else { i += 1 }
    }
}
fn double_positive(mut xs: List<int>) grows xs {
    let n = xs.len()
    for i in 0..n {
        let x = xs[i]
        if x > 0 { xs.push(x * 2) }
    }
}
fn bump(mut xs: List<int>) noalloc {
    for x in mut xs { x += 1 }
}
```
```
allocates:
  double_positive:
    line 12  place of xs        List.push
no allocation: drop_negative, bump
```

### 6.8 LRU cache

All operations are proved free of allocation. The value is returned as a view of the cache. The map holds ids, the pool holds the entries, the order is a chain of ids.

```
// Recently used order as links between pool slots. After `new` nothing allocates.
struct Entry { key: int, value: int, prev: ?Id<Entry>, next: ?Id<Entry> }
struct Lru { by_key: Map<int, Id<Entry>>, entries: Pool<Entry>, head: ?Id<Entry>, tail: ?Id<Entry>, cap: int }

fn Lru.new(cap: int, in a: Arena) -> Lru {          // the only function that allocates
    var by_key = Map<int, Id<Entry>>()
    var entries = Pool<Entry>()
    by_key.reserve(cap)
    entries.reserve(cap)
    return Lru{ by_key, entries, head: none, tail: none, cap }
}

fn Lru.unlink(mut self, id: Id<Entry>) noalloc {
    let p = self.entries[id].prev
    let n = self.entries[id].next
    if let p2 = p { self.entries[p2].next = n } else { self.head = n }
    if let n2 = n { self.entries[n2].prev = p } else { self.tail = p }
}
fn Lru.push_front(mut self, id: Id<Entry>) noalloc {
    self.entries[id].prev = none
    self.entries[id].next = self.head
    if let h = self.head { self.entries[h].prev = id } else { self.tail = id }
    self.head = id
}
fn Lru.touch(mut self, id: Id<Entry>) noalloc {
    self.unlink(id)
    self.push_front(id)
}
fn Lru.get(mut self, key: int) -> ?ref int from self noalloc {
    let id = self.by_key.get(key) else { return none }
    self.touch(id)
    return ref self.entries[id].value
}
fn Lru.put(mut self, key: int, value: int) noalloc {
    if let id = self.by_key.get(key) {
        self.entries[id].value = value
        self.touch(id)
        return
    }
    if self.entries.len() == self.cap {
        let old = self.tail else { return }
        self.unlink(old)
        self.by_key.remove(self.entries[old].key)
        self.entries.remove(old)
    }
    if let id = self.entries.add_within(Entry{ key, value, prev: none, next: none }) {
        self.by_key.insert_within(key, id)
        self.push_front(id)
    }
}
```
```
allocates:
  Lru.new:
    line 8   place of a         Map.reserve
    line 9   place of a         Pool.reserve
no allocation: Lru.unlink, Lru.push_front, Lru.touch, Lru.get, Lru.put
```

### 6.9 Intrusive list

The links are fields of the task, one task can sit in several lists, and removing it does not search. `get_mut` checks once, the rest of the block uses a plain view.

```
// One task sits in two lists at once; both links are part of the task, no list node is allocated.
struct Link { prev: ?Id<Task>, next: ?Id<Task> }
struct Task { name: String, run: Link, wait: Link, budget: int }
struct Queue { head: ?Id<Task>, tail: ?Id<Task> }

fn Queue.push_run(mut self, mut tasks: Pool<Task>, id: Id<Task>) noalloc {
    tasks[id].run = Link{ prev: self.tail, next: none }
    if let t = self.tail { tasks[t].run.next = id } else { self.head = id }
    self.tail = id
}
fn Queue.pop_run(mut self, mut tasks: Pool<Task>) -> ?Id<Task> noalloc {
    let id = self.head else { return none }
    let next = tasks[id].run.next
    self.head = next
    if let n = next { tasks[n].run.prev = none } else { self.tail = none }
    return id
}
fn tick(mut q: Queue, mut tasks: Pool<Task>) noalloc {
    while let id = q.pop_run(mut tasks) {
        let t = tasks.get_mut(id) else { continue }     // one check, then a plain view
        t.budget -= 1
        if t.budget > 0 { q.push_run(mut tasks, id) }
    }
}
```
```
no allocation: Queue.push_run, Queue.pop_run, tick
```

### 6.10 Splitting a mutable array between threads

`split` returns two views that are known to be different parts; `par` compares what its branches touch. Recursion works without any annotation.

```
// Two halves go to two threads. The compiler sees that the halves are different parts.
fn merge(a: []int, b: []int, out: []mut int) noalloc {
    var i = 0
    var j = 0
    for x in mut out {
        if j >= b.len() || (i < a.len() && a[i] <= b[j]) { x = a[i]
            i += 1 } else { x = b[j]
            j += 1 }
    }
}
fn sort(xs: []mut int, tmp: []mut int) noalloc {
    if xs.len() <= 1 { return }
    let mid = xs.len() / 2
    let (l, r) = xs.split(mid)
    let (tl, tr) = tmp.split(mid)
    par {
        sort(l, tl)
        sort(r, tr)
    }
    merge(l, r, tmp)
    xs.copy_from(tmp)
}
fn fill(xs: []mut f32, k: f32) noalloc {
    par for part in xs.chunks_mut(1024) {
        for x in mut part { x = k }
    }
}
fn main() {
    var xs = List<int>()
    for i in 0..100 { xs.push(100 - i) }
    var tmp = xs.copy()
    sort(mut xs, mut tmp)
}
```
```
allocates:
  main:
    line 30  HEAP               List.push
    line 31  HEAP               List.copy
no allocation: merge, sort, fill
```

### 6.11 Arena reset between frames

`frame_mem` is only read by allocation and needs `mut` for `reset`; if a draw list were still alive at the reset, the program would not compile.

```
// Everything a frame needs is released with one store; the pages stay warm for the next frame.
struct World { pos: List<f32>, frame_no: int }
view struct Draw { mesh: int, xs: []f32 }

fn visible(w: World, in a: Arena) -> List<Draw> from w {
    var out = List<Draw>()
    for i in 0..w.pos.len() { out.push(Draw{ mesh: i, xs: w.pos[i..i + 1] }) }
    return out
}
fn frame(mut w: World, in a: Arena) noheap {
    w.frame_no += 1
    let draws = visible(w)
    for d in draws { show(d.mesh) }
}
fn main() {
    var w = World{ pos: List<f32>(), frame_no: 0 }
    var frame_mem = Arena(64.kib)
    for i in 0..1000 {
        frame(mut w, in frame_mem)
        frame_mem.reset()
    }
}
```
```
allocates:
  visible:
    line 7   place of a         List.push
  frame:
    line 12  place of a         visible -> List.push
  main:
    line 17  HEAP               Arena.new
    line 19  place of frame_mem frame -> visible -> List.push
```

### 6.12 Callback stored for later

The callback keeps an id and gets the application when it is called. It is copied out before the call, because it lives inside the value it changes.

```
// A stored callback owns what it captures (here an id) and receives the rest when it is called.
struct Button { label: String, on_click: Fn(mut App, int) }
struct App { buttons: List<Button>, clicks: int, last: Id<Item>, items: Pool<Item> }
struct Item { count: int }

fn build(mut app: App, item: Id<Item>) grows app {
    app.buttons.push(Button{ label: String.from("ok"), on_click: move |a, x| {
        a.clicks += 1
        a.items[item].count += x
    } })
}
fn click(mut app: App, i: int) {
    let f = app.buttons[i].on_click.copy()
    f(mut app, 1)
}
```
```
allocates:
  build:
    line 7   HEAP               String.from
    line 7   place of app       List.push
  click:
    line 14  HEAP? (callback without noalloc) f
```

### 6.13 Tree with links to parents

The document-tree case. After `remove`, old ids are stale: `tag_of` returns none, and a parent that still lists the id skips it the same way.

```
// A tree with links to the parent; removing a subtree makes old ids stale, never dangling.
struct Elem { tag: String, parent: ?Id<Elem>, kids: List<Id<Elem>> }
struct Dom { nodes: Pool<Elem>, root: Id<Elem> }

fn Dom.append(mut self, parent: Id<Elem>, take tag: String) -> Id<Elem> grows self {
    let id = self.nodes.add(Elem{ tag, parent, kids: List() })
    self.nodes[parent].kids.push(id)
    return id
}
fn Dom.remove(mut self, id: Id<Elem>, in a: Arena) {
    var todo = List<Id<Elem>>()
    todo.push(id)
    while let n = todo.pop() {
        let e = self.nodes.remove(n) else { continue }
        for k in e.kids { todo.push(k) }
    }
}
fn Dom.depth(self, id: Id<Elem>) -> int noalloc {
    var n = 0
    var at = id
    while let p = self.nodes[at].parent { at = p
        n += 1 }
    return n
}
fn Dom.tag_of(self, id: Id<Elem>) -> ?str from self noalloc {
    let e = self.nodes.get(id) else { return none }
    return e.tag
}
```
```
allocates:
  Dom.append:
    line 6   place of self      Pool.add
    line 7   place of self      List.push
  Dom.remove:
    line 12  place of a         List.push
    line 15  place of a         List.push
no allocation: Dom.depth, Dom.tag_of
```

### 6.14 GPU buffer on loan

While the job runs, `x` may be read and `y` may not be touched. No copy is made.

```
// The job holds the loan: until `wait` the CPU may read `x` and may not touch `y`.
fn step(gpu: Gpu, x: GpuBuf<f32>, mut y: GpuBuf<f32>) -> f32 noalloc {
    let job = gpu.saxpy(2.0, x, mut y)
    let first = x.cpu()[0]                  // reading an input is fine
    job.wait()
    return y.cpu()[0] + first
}
fn main() {
    let gpu = open_gpu()
    var a = GpuBuf<f32>(1024)
    var b = GpuBuf<f32>(1024)
    for x in mut a.cpu_mut() { x = 1.0 }
    show_f(step(gpu, a, mut b))
}
```
```
allocates:
  main:
    line 10  HEAP               GpuBuf.new
    line 11  HEAP               GpuBuf.new
no allocation: step
```

### 6.15 One step of a language model

Weights are read by three branches at once, each writes its own buffer, nothing allocates. The key-value cache is a list with reserved capacity.

```
// One token of a language model: weights are read, the cache and the scratch are changed, nothing is allocated.
struct Weights { q: List<f32>, k: List<f32>, v: List<f32> }
struct Cache { keys: List<f32>, vals: List<f32>, used: int }
struct Scratch { q: List<f32>, logits: List<f32> }

fn matvec(m: []f32, x: []f32, out: []mut f32) noalloc {        // the arithmetic is shortened
    par for row in out.chunks_mut(16) {
        for y in mut row { y = m[0] * x[0] }
    }
}
fn decode(w: Weights, mut c: Cache, mut s: Scratch, x: []f32) -> int noalloc {
    let at = c.used
    par {
        matvec(w.q, x, mut s.q)
        matvec(w.k, x, mut c.keys[at..at + 1])
        matvec(w.v, x, mut c.vals[at..at + 1])
    }
    c.used += 1
    matvec(c.vals[0..c.used], s.q, mut s.logits)
    return best(s.logits)
}
fn best(xs: []f32) -> int noalloc {
    var b = 0
    for i in 0..xs.len() { if xs[i] > xs[b] { b = i } }
    return b
}
```
```
no allocation: matvec, decode, best
```

### 6.16 Cleanup when something fails

`write_all` may fail, and the file is still closed by an explicit call that can fail as well. The wrong order is program 27 of section 7.

```
// Every early exit releases everything; closing can fail, so it is a call that must be written.
fn save(path: str, parts: []String) -> int ! int noheap {
    var f = open(path)?
    let r = write_all(mut f, parts)
    f.close()?
    return r
}
fn write_all(mut f: File, parts: []String) -> int ! int noheap {
    var n = 0
    for p in parts { n += f.write(p)? }
    return n
}
```
```
no allocation: save, write_all
```

### 6.17 Two elements at once

One comparison of the ids, then two plain `mut` views. Different fields of one struct need no help.

```
// Two elements of one container, both changeable: one check that they differ, then plain views.
struct Body { v: f32, m: f32 }
fn collide(a: ref mut Body, b: ref mut Body) noalloc {
    let t = a.v
    a.v = b.v
    b.v = t
}
fn step(mut bodies: Pool<Body>, i: Id<Body>, j: Id<Body>) noalloc {
    let (a, b) = bodies.pair_mut(i, j)
    collide(a, b)
}
fn fields(mut b: Body) noalloc {        // different fields need no help
    bump(mut b.v, mut b.m)
}
fn bump(mut x: f32, mut y: f32) noalloc { x += 1.0
    y += 1.0 }
```
```
no allocation: collide, step, fields, bump
```

### 6.18 Region built by a worker

The mesh is built in the worker's region and arrives as one value. Nothing is copied and nothing is shared.

```
// A worker builds a region; the main thread receives it as one value, nothing is copied.
struct Scene { mesh: Region<Mesh> }
view struct Mesh { xs: []f32 }
fn build(n: int) -> Region<Mesh> {
    let m = region r {
        var xs = List<f32>()
        for i in 0..n { xs.push(1.0) }
        Mesh{ xs: xs.freeze() }
    }
    return m
}
fn main() {
    let (tx, rx) = channel<Region<Mesh>>(4)
    spawn(move || { tx.send(build(1000)) })
    let scene = Scene{ mesh: rx.recv() }
    show(scene.mesh.root().xs.len())
}
```
```
allocates:
  build:
    line 7   region r (heap)    List.push
    line 8   region r (heap)    List.freeze
  main:
    line 13  HEAP               channel
    line 14  HEAP               Sender.send
    line 14  HEAP               build -> List.push
    line 14  HEAP               spawn
```

### 6.19 Scratch arena

The case that needs the split into own memory and contents: the list dies with `tmp`, the word leaves.

```
// The list of words lives in the scratch arena, the words themselves live in `src`: the result may leave.
fn tokenize(src: str, in a: Arena) -> List<str> from src {
    var out = List<str>()
    for w in src.words() { out.push(w) }
    return out
}
fn first_long(src: str) -> ?str {
    arena tmp(16.kib) {
        for w in tokenize(src) { if w.len() > 5 { return w } }
        let last = tokenize(src).pop()
        return last
    }
}
```
```
allocates:
  tokenize:
    line 4   place of a         List.push
  first_long:
    line 9   arena tmp          tokenize -> List.push
    line 10  arena tmp          tokenize -> List.push
```

### 6.20 Frames in flight

Three buffers rotate. The type `Slot` makes every state visible; a buffer that the GPU uses is inside its ticket and out of reach.

```
// Three buffers take turns. A submitted buffer belongs to its ticket; waiting gives it back.
enum Slot { Empty, Idle(GpuBuf<f32>), Busy(Ticket<GpuBuf<f32>>) }
struct Ring { slots: [Slot; 3], at: int }

fn Ring.next(mut self) -> GpuBuf<f32> noalloc {
    self.at = (self.at + 1) % 3
    match replace(mut self.slots[self.at], Slot.Empty) {
        Idle(b) => { return b }
        Busy(t) => { return t.wait() }
        Empty => { return trap("a slot was taken twice") }
    }
}
fn frame(mut ring: Ring, gpu: Gpu, xs: []f32) noalloc {
    var buf = ring.next()
    buf.cpu_mut().copy_from(xs)
    let at = ring.at
    ring.slots[at] = Slot.Busy(gpu.submit(buf))
}
```
```
no allocation: Ring.next, frame
```

### 6.21 Tree of owned nodes

The classic owned tree also works; recursion through `mut` views needs no annotation.

```
// An owned tree, changed in place through nested `mut` views.
struct Node { key: int, left: ?Box<Node>, right: ?Box<Node> }
fn insert(mut at: ?Box<Node>, key: int) {
    if let n = mut at {
        if key < n.key { insert(mut n.left, key) } else { insert(mut n.right, key) }
        return
    }
    at = Box(Node{ key, left: none, right: none })
}
fn contains(at: ?Box<Node>, key: int) -> bool noalloc {
    let n = at else { return false }
    if n.key == key { return true }
    if key < n.key { return contains(n.left, key) }
    return contains(n.right, key)
}
```
```
allocates:
  insert:
    line 8   HEAP               Box.new
no allocation: contains
```

### 6.22 Shared state

The lock exists only inside the closure.

```
// Shared state is changed inside a short closure; there is no guard object that could be kept or dropped too early.
struct Stats { hits: int, misses: int }
fn count(m: Mutex<Stats>, hit: bool) noalloc {
    m.with(|s| { if hit { s.hits += 1 } else { s.misses += 1 } })
}
fn both(m: Mutex<Stats>) {
    par {
        count(m, true)
        count(m, false)
    }
}
```
```
no allocation: count, both
```


---

## 7. Thirty-seven wrong programs and what the compiler must print

The texts below are the output of the reference checker. Rules for messages, taken from what models and people get wrong (section 3.17):

- The first line states the fact about this program, with its names. The code in brackets is only for lookup, and the word "lifetime" never appears.
- Three places are shown when they exist: where the view starts, what conflicts, and where the view is used later. Without the third one, neither people nor models see why the compiler complains.
- The `fix` line is text that can be applied as it is, or a choice of repairs that keep the meaning. A repair that costs something says so by its form (`.copy(in heap)`).
- One cause gives one message. A missing clause is not reported next to a wrong move in the same expression.
- Rust spellings get their own messages with the right spelling, because models will write them.
- **Every printed repair is applied in the test suite.** In my first version the messages of 7 of the 28 programs then written offered a repair that was wrong: five did not compile (one told a `noalloc` function to open an ordinary arena, one said `take` where taking does not help), and two passed only because of a hole in the rules. An agent would have followed them into a second error. All 57 repairs that the messages below offer now give accepted programs **[T]**.

**1. returns a local**

```
error[M0101]: a view of `s` is returned, but `s` ends with this function
 --> bad/01_returns_a_local.v:3:12
  |
2 |     let s = String.from("user")
  |         - `s` belongs to this function
3 |     return s[0..4]
  |            ^^^^^^^
  = fix: return the owned value, or take `s` as a parameter
```

**2. push while viewed**

```
error[M0102]: cannot change `xs` while `first` points into it
 --> bad/02_push_while_viewed.v:5:5
  |
4 |     let first = ref xs[0]
  |                 --------- the view starts here
5 |     xs.push(String.from("b"))
  |     ^^
6 |     first.len()
  |     ----- `first` is still used here
  = fix: finish with `first` first, or keep an index or a copy instead of a view
```

**3. iterator invalidation**

```
error[M0102]: cannot change `xs` while the loop over `xs` points into it
 --> bad/03_iterator_invalidation.v:3:20
  |
2 |     for x in xs {
  |     ----------- and it is used here
  |              -- the view starts here
3 |         if x > 0 { xs.push(x * 2) }
  |                    ^^
  = fix: collect the changes and apply them after the loop, or loop over indexes
```

**4. same thing twice**

```
error[M0103]: `bodies[..]` is passed twice, and one of the two is `mut`
 --> bad/04_same_thing_twice.v:4:28
  |
4 |     collide(mut bodies[i], mut bodies[j])
  |                            ^^^^^^^^^^^^^
  |             ------------- it is already passed here
  = why: the compiler cannot know that two indexes differ; `pair_mut` checks it once
  = fix: take both at once: `let (x, y) = bodies.pair_mut(i, j)`
```

**5. use after take**

```
error[M0104]: `name` was given away and cannot be used
 --> bad/05_use_after_take.v:5:35
  |
5 |     for i in 0..3 { store(mut db, name) }
  |                                   ^^^^
  |                                   ---- ownership moved here
  |                                   ---- the loop comes back here with the value gone
  = fix: give a copy instead: `name.copy()`
```

**6. silent keep**

```
error[M0105]: `out` keeps a view of `text`, and the signature does not say so
 --> bad/06_silent_keep.v:1:10
  |
1 | fn index(text: str, mut out: List<str>) {
  |          ^^^^^^^^^
  |                     ------------------ kept in this parameter
  = fix: keeps out <- text
```

**7. two sources**

```
error[M0106]: the result may point into `a` and `b`; the signature must say so
 --> bad/07_two_sources.v:2:23
  |
1 | fn pick(a: str, b: str, first: bool) -> str {
  |         ------ one source
  |                 ------ one source
2 |     if first { return a }
  |                       ^
  = why: write it after the result type; callers then know what the result keeps busy
  = fix: from a, b
```

**8. arena escape**

```
error[M0107]: a value that lives in `tmp` is returned
 --> bad/08_arena_escape.v:5:16
  |
3 |         var s = String.from(name)
  |                 ----------------- it was allocated from `tmp` here
...
5 |         return s
  |                ^
  = fix: allocate it with `in heap`, or add an `in a` parameter and use `in a`

error[M0107]: `best` lives in `tmp` and cannot outlive it
  --> bad/08_arena_escape.v:11:17
   |
10 |     arena tmp(64.kib) {
   |           --- `tmp` is released at the end of its block
11 |         let s = read_all(path)?
   |                 ^^^^^^^^
....
14 |     return best.len()
   |            ---- `best` is still used here
   = fix: make it outside: `in heap`, or copy the part you keep: `.copy(in heap)`
```

**9. reset while live**

```
error[M0108]: cannot reset `frame` while `label` lives in it
 --> bad/09_reset_while_live.v:4:5
  |
3 |     let label = String.from("fps", in frame)
  |                                    -------- `label` was allocated from `frame` here
4 |     frame.reset()
  |     ^^^^^
5 |     print(label)
  |           ----- `label` is still used here
  = fix: use `label` before the reset, or `label.copy(in heap)`
```

**10. region leak in**

```
error[M0109]: the region `r` may only hold what was made in it
 --> bad/10_region_leak_in.v:2:9
  |
2 | fn wrap(text: str) -> Region<Doc> {
  |         ^^^^^^^^^
3 |     let d = region r { Doc{ text } }
  |                        ----------- this result still points into `text`
  = fix: copy it into the region: `text.copy(in r).freeze()`
```

**11. callback by reference**

```
error[M0110]: a stored callback cannot capture by reference
 --> bad/11_callback_by_reference.v:3:30
  |
3 |     return Button{ on_click: |x| { total += x } }
  |                              ^^^^^^^^^^^^^^^^^^
  |                                    ----- `total` is captured by reference here
  = fix: write `move |...|` and capture ids, numbers or copies; receive the rest as parameters when it is called
```

**12. thread with a view**

```
error[M0111]: a value sent to another thread must own everything it holds; it holds a view of `text[..]`
 --> bad/12_thread_with_a_view.v:4:11
  |
3 |     let part = text[0..2]
  |                ---------- the tie starts here
4 |     spawn(move || { print(part) })
  |           ^^^^^^^^^^^^^^^^^^^^^^^
  = fix: copy it: `.copy(in heap)`; or run the work in a `par` block, which ends before the view does
```

**13. parallel overlap**

```
error[M0112]: two parallel branches reach `xs[..]`, and one of them changes it
 --> bad/13_parallel_overlap.v:5:14
  |
4 |         sort(mut xs[0..6])
  |              ------------ the other branch reaches it here
5 |         sort(mut xs[5..9])
  |              ^^^^^^^^^^^^
  = fix: split it first: `let (left, right) = xs.split(n)`, or give each branch its own field

error[M0112]: every parallel iteration would change `n`
  --> bad/13_parallel_overlap.v:10:34
   |
10 |     par for x in xs { if x > 0 { n += 1 } }
   |                                  ^
   |     --------------------------------------- iterations of this loop run at the same time
   = fix: write into the iteration's own element, or reduce: `par_sum(xs, |x| ...)`
```

**14. buffer on loan**

```
error[M0113]: `y` is on loan to the GPU until `job` is finished
 --> bad/14_buffer_on_loan.v:3:5
  |
2 |     let job = gpu.saxpy(2.0, x, mut y)
  |                                 ----- lent for writing here
3 |     y.cpu_mut()[0] = 1.0
  |     ^
4 |     job.wait()
  |     --- `job` is still used here
  = fix: call `job.wait()` first
```

**15. job dropped**

```
error[M0114]: `job` must be finished before it goes out of scope
 --> bad/15_job_dropped.v:2:9
  |
2 |     let job = gpu.saxpy(2.0, x, mut y)
  |         ^^^
3 |     let extra = read_all("a.txt")?
  |                 ------------------ still open here (this `?` can leave early)
  = fix: call `job.wait()` before this `?`
```

**16. view in owned struct**

```
error[M0100]: `User` owns its data, but the field `name` is a view (`str`)
 --> bad/16_view_in_owned_struct.v:1:15
  |
1 | struct User { name: str, tags: []int }
  |               ^^^^^^^^^
  = fix: own the data: `String`; or keep a range or an id; or, if it is only used locally, `view struct User`

error[M0100]: `User` owns its data, but the field `tags` is a view (`[]int`)
 --> bad/16_view_in_owned_struct.v:1:26
  |
1 | struct User { name: str, tags: []int }
  |                          ^^^^^^^^^^^
  = fix: own the data: `List<int>`; or keep a range or an id; or, if it is only used locally, `view struct User`
```

**17. move out of element**

```
error[M0118]: cannot move `us[0].name` out of `us`: that would leave a hole in it
 --> bad/17_move_out_of_element.v:3:12
  |
2 | fn steal(mut us: List<User>) -> String {
  |          ------------------ borrowed here
3 |     return us[0].name
  |            ^^^^^^^^^^
  = fix: `us[0].name.copy()`, or leave something in its place: `replace(mut us[0].name, new)`, or take the element out of the list first: `swap_remove(i)`
```

**18. frame value kept**

```
error[M0119]: `add` keeps `name`, so it needs a value that owns everything it holds; it lives in `a`
 --> bad/18_frame_value_kept.v:5:13
  |
4 |     let s = String.from("fps")
  |             ------------------ the tie starts here
5 |     app.add(s)
  |             ^
  = fix: copy it: `.copy(in heap)`, or make it with `in heap`
```

**19. change without mut**

```
error[M0121]: `p` is a read parameter and cannot be changed
 --> bad/19_change_without_mut.v:2:17
  |
2 | fn zero(p: P) { p.x = 0 }
  |                 ^^^
  |         ---- declared here
  = fix: write `mut p` in the signature and at the calls

error[M0121]: `xs` cannot be changed
 --> bad/19_change_without_mut.v:5:5
  |
4 |     let xs = List<int>()
  |         -- declared with `let` here
5 |     xs.push(1)
  |     ^^
  = fix: declare it with `var xs`

error[M0120]: `v` is seen through a read view and cannot be changed
 --> bad/19_change_without_mut.v:8:5
  |
7 |     let v = ref ys
  |         - `v` is `ref List<int>`
8 |     v.push(2)
  |     ^
  = fix: ask for a `mut` view where the view is made

error[M0122]: `fill` changes this argument: say so at the call
 --> bad/19_change_without_mut.v:9:10
  |
9 |     fill(ys)
  |          ^^
  = fix: mut ys
```

**20. noalloc broken**

```
error[M0201]: `frame` is `noalloc`, but `String.from` allocates from the heap
 --> bad/20_noalloc_broken.v:5:21
  |
1 | fn label(n: int) -> String { return String.from("n") }
  |                                     ---------------- `label` calls `String.from`
2 | fn draw(n: int) { let t = label(n)
  |                           ----- `draw` calls `label`
...
5 |     for i in 0..n { draw(i) }
  |                     ^^^^
  = fix: let the caller choose the place: add `in a: Arena` to `draw` and `label`, and open `arena tmp(4.kib) fixed { ... }` around the call
```

**21. push in noalloc**

```
error[M0202]: `collect` is `noalloc`, but `List.push` may grow `out`
 --> bad/21_push_in_noalloc.v:2:30
  |
2 |     for x in xs { if x > 0 { out.push(x) } }
  |                              ^^^^^^^^^^^
  = fix: reserve room first, then use `push_within`, which reports a full list

error[M0203]: `each` is `noalloc`, but it calls `f`, and nothing says that this callback does not allocate
 --> bad/21_push_in_noalloc.v:5:19
  |
5 |     for x in xs { f(x) }
  |                   ^
  = fix: put `noalloc` after the callback's type
```

**22. rust spelling**

```
error[E0003]: there are no lifetime names in this language
 --> bad/22_rust_spelling.v:1:10
  |
1 | fn first<'a>(xs: &'a [int]) -> &'a int { return &xs[0] }
  |          ^^
  = fix: delete it; when a result is a view, write `from param` after the result type
```

**23. rust reference**

```
error[E0004]: `&mut` is Rust spelling
 --> bad/23_rust_reference.v:1:14
  |
1 | fn first(xs: &mut List<int>) -> int { return xs[0] }
  |              ^^^^^^^^^^^^^^
  = fix: a parameter: `mut name: List<int>`; a view kept in a variable or a result: `ref mut List<int>`
```

**24. temporary**

```
error[M0101]: `w` would point into a temporary value after it is gone
 --> bad/24_temporary.v:2:13
  |
2 |     let w = String.from("a b").trim()
  |             ^^^^^^^^^^^^^^^^^^
  |     --------------------------------- the temporary ends with this statement
3 |     print(w)
  |           - `w` is still used here
  = fix: give the temporary a name with `let` on its own line
```

**25. hidden flow**

```
error[M0101]: `out` would point into `text[..]` after it is gone
 --> bad/25_hidden_flow.v:6:16
  |
6 |         r.push(text[0..1])
  |                ^^^^^^^^^^
7 |     }
  |     - `text` ends here
8 |     for w in out { print(w) }
  |              --- `out` is still used here
  = fix: move `text` out to the longer-lived scope, or keep owned values there: `String` and `.copy()` instead of `str`
```

**26. lending**

```
error[M0106]: the result points into the parameter `self` itself, not at what it points to
 --> bad/26_lending.v:3:12
  |
2 | fn Reader.line(mut self) -> []u8 from self {
  |                -------- the parameter
3 |     return self.buf[0..4]
  |            ^^^^^^^^^^^^^^
  = fix: from ref self
```

**27. file left open**

```
error[M0114]: `f` must be finished before it goes out of scope
 --> bad/27_file_left_open.v:2:9
  |
2 |     var f = open(path)?
  |         ^
3 |     f.write("a")?
  |     ------------- still open here (this `?` can leave early)
  = fix: keep the result, finish, then look at it: `let r = f.write("a")`, `f.close()?`, `r?`
```

**28. parts sent away**

```
error[M0119]: `start` keeps `queue`, so it needs a value that owns everything it holds; it lives in `tmp` (`start` hands parts of it to something that lives longer)
  --> bad/28_parts_sent_away.v:10:15
   |
 8 |         var queue = List<Work>()
   |                     ---------- the tie starts here
....
10 |         start(mut queue, tx)
   |               ^^^^^^^^^
   = fix: make `queue` and what you put into it with `in heap`
```

**29. points into itself**

```
error[M0115]: `d` would point into itself
 --> bad/29_points_into_itself.v:4:5
  |
4 |     d.words.push(d.text[0..1])
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^
  |                  ------------ this lives in `d.text[..]`
  = fix: keep ranges or ids instead of views; or build it in a `region`, which owns both
```

**30. callback in parallel**

```
error[M0112]: parallel iterations call `f`, which may change what it captured
 --> bad/30_callback_in_parallel.v:2:23
  |
2 |     par for x in xs { f(x) }
  |                       ^
  |     ------------------------ iterations of this loop run at the same time
  = fix: say so in its type: `f: fn(int) parallel`; callers can then give only functions that change nothing outside
```

**31. allocating callback**

```
error[M0204]: `fn(int) noalloc` is asked for, but this function calls `List.push`, which may allocate
 --> bad/31_allocating_callback.v:5:14
  |
5 |     each(xs, |x| { out.push(x) })
  |              ^^^^^^^^^^^^^^^^^^^
  |                    ----------- it can allocate here
  = fix: let it write into something that has room already: `push_within`, a `fixed` arena; or drop `noalloc` from the type
```

**32. piece given twice**

```
error[M0106]: the result is a piece of what `self` holds exclusively, so `self` has to stay locked while it is used
 --> bad/32_piece_given_twice.v:3:12
  |
2 | fn Cursor.head(mut self) -> []mut int from self {
  |                -------- the parameter
3 |     return mut self.rest[0..1]
  |            ^^^^^^^^^^^^^^^^^^^
  = fix: from ref self
```

**33. leaving a branch**

```
error[M0112]: `?` would leave a parallel branch while the others still run
 --> bad/33_leaving_a_branch.v:3:14
  |
2 |     par {
  |     --- the branches of this block run at the same time
3 |         show(read_all(a)?.len())
  |              ^^^^^^^^^^^^
  = fix: let each branch store its result in a variable of its own, and look at it after the block

error[M0112]: `?` would leave a parallel branch while the others still run
 --> bad/33_leaving_a_branch.v:4:14
  |
2 |     par {
  |     --- the branches of this block run at the same time
...
4 |         show(read_all(b)?.len())
  |              ^^^^^^^^^^^^
  = fix: let each branch store its result in a variable of its own, and look at it after the block
```

**34. view before par**

```
error[M0112]: one parallel branch changes `xs[..]` while another uses `first`, which points into it
 --> bad/34_view_before_par.v:8:11
  |
5 |     let first = xs[0..1]
  |                 -------- the view was made here
...
7 |         show(first[0])
  |              -------- the other branch uses it here
8 |         { xs[1] = 5 }
  |           ^^^^^
  = fix: run the two one after the other; or split before the block, and give each branch its part: `let (left, right) = xs.split(n)`
```

**35. parallel reader**

```
error[M0112]: the items of this loop live inside the iterator, and its next step overwrites them while other iterations still run
  --> bad/35_parallel_reader.v:10:18
   |
10 |     par for l in r { print(l) }
   |                  ^
   = fix: drop `par`; or collect owned copies first and loop over the list
```

**36. view out of a lock**

```
error[M0126]: the result of `with` may point into what the lock protects, and the lock is open again when it is used
 --> bad/36_view_out_of_a_lock.v:2:13
  |
2 |     let t = m.with(|s| s[0..4])
  |             ^^^^^^^^^^^^^^^^^^^
  = fix: return a number or an owned value from the closure: `.copy()`
```

**37. duty in a closure**

```
error[M0114]: `file` must be finished, and a closure cannot take that over: nobody knows whether it will be called
 --> bad/37_duty_in_a_closure.v:3:29
  |
2 |     var file = open(path)?
  |         ---- made here
3 |     spawn(move || { let f = ref file })
  |                             ^^^^^^^^
  = fix: finish `file` before, or give it to a function that takes it
```


The same message for an agent, one JSON object per line:

```json
{"code": "M0106", "message": "the result may point into `a` and `b`; the signature must say so", "file": "bad/07_two_sources.v", "at": [2, 23], "to": [2, 24], "because": [{"at": [1, 9], "to": [1, 15], "note": "one source"}, {"at": [1, 17], "to": [1, 23], "note": "one source"}], "why": "write it after the result type; callers then know what the result keeps busy", "fix": "from a, b"}
```

---

## 8. How to build the checker into the compiler

**Operations.** Each function becomes a graph of six kinds of small operations: `access(read | change | move | allocate, place)`, `use(value)`, `set(value, loans, taken from which values)`, `add(value, ...)` for stores, `end(variable)`, `return(value)`. Calls are one group of accesses, so that all arguments are compared with each other.

**Passes**, all before optimisation:

1. Lowering, one walk over the typed tree.
2. Liveness, backwards, one bit per variable.
3. Sources, forwards: union at joins, repeated in loops until stable. A store adds to the variable, and to every place its `mut` loans pointed to before the store, as far as the type of that place can hold the value.
4. One walk that compares each access with the loans held by live values, then builds the message. For a parallel block it also collects the loans of everything each branch uses, and compares every access with the loans of the other branches; liveness alone would end a loan inside the first branch.
5. Facts about owned parameters (R15) and allocation sets travel over the call graph, bottom up, repeated inside recursive groups.

There are no region variables, no variance, no subtyping between lifetimes and no solver. Loans of one function are numbered, so a source set is one or two machine words in almost every function. In the 22 programs 417 lines gave 1,074 operations, the forward pass ran 1,579 steps (including the second round that confirms the inferred facts), and at most 55 loans were held at one moment, temporaries included **[T]**.

**Incremental use.** The result of a function depends on its text and on the signatures and inferred facts of its callees. Hash those, cache the verdict, and an edit rechecks one function and, if its facts changed, its callers.

**What later passes gain.** Every pointer parameter is read-only or exclusive, `mut` pieces from `split` are known to be disjoint, and `end` gives exact lifetimes of stack slots. No alias analysis is needed.

**Memory layout** (proposal):

- `List<T>`, `String`: pointer, length, capacity; 24 bytes; one bit of the capacity means "in an arena". `str` and `[]T`: pointer and length in two registers. `ref T`: one register. `Id<T>`: 8 bytes. `?T` of pointers and ids needs no extra word.
- `Arena`: current, end, first chunk, high-water mark. The fast path is `add`, `cmp`, `b.hi`, with current and end kept in registers inside loops. The heap is an arena whose current and end are zero, so the same code falls into the slow path and calls the allocator; a function compiled once serves every place.
- Chunks of 64 KiB and 1 MiB come from a cache per thread, are aligned to their size, carry the arena in their header and are never unmapped while the task runs. Larger requests get their own mapping with a 16-byte prefix.
- `reset` moves to the first chunk and keeps pages up to the high-water mark. In debug builds it fills the memory with a pattern; that is a check of the compiler, not of the program.
- `GpuBuf<T>` is page-aligned (16 KiB) and wrapped once for the GPU, 1.7 to 20 us **[M]**.

---

## 9. Two questions an agent can ask

**"Why does it allocate?"** Every site, the place, the chain of calls. From program 6 and program 18:

```
Graph.link:
  line 6   place of self      List.push
  line 7   place of self      List.push
Graph.reach:
  line 11  place of todo      List.push
  line 16  place of todo      List.push
main:
  line 22  HEAP               Pool.add
  line 22  HEAP               String.from
  line 23  HEAP               Pool.add
  line 23  HEAP               String.from
  line 24  HEAP               Graph.link -> List.push
  line 27  arena tmp          Graph.reach -> List.push
```

```
build:
  line 7   region r (heap)    List.push
  line 8   region r (heap)    List.freeze
main:
  line 13  HEAP               channel
  line 14  HEAP               Sender.send
  line 14  HEAP               build -> List.push
  line 14  HEAP               spawn
```

As data, one row is `{"fn": "main", "line": 24, "place": "heap", "chain": ["Graph.link", "List.push"], "per": "call"}`. The full tool should add the size when it is known, whether the site is inside a loop, and the cheapest repair (reserve, arena, `fixed` arena, reuse).

**"What does this name point to here?"** The checker has the answer for each line; it is the fact that agents otherwise have to guess before they move code. From programs 11 and 14:

```
frame, line 13: for d in draws { show(d.mesh) }
  draws: List<Draw>
    memory:   arena `a`
    contents: `w`
    so:       `a` cannot be reset, `w` cannot be changed until the last use of `draws`
```

```
step, line 4: let first = x.cpu()[0]                  // reading an input is fine
  job: Job
    contents: `x`, `y`
    so:       `x` cannot be changed, `y` cannot be touched until the last use of `job`
```

Both belong into the MCP server as functions of the code mode (`why_alloc(fn)`, `loans(file, line)`), together with `check(file)` that returns the JSON of section 7.

---

## 10. Why it is sound, and where the argument is thin

**Claim.** In a checked program without `unsafe`, no view is used after its place was changed, moved, reset or released, and no two threads reach one place while one of them changes it.

**Sketch.** Three invariants hold at each operation:

1. *Coverage.* If running the program could make value `v` point into place `p`, then `v`'s source set contains a loan on `p` or on a place that contains `p`. It holds when a view is made (R11), is kept by copies and joins (union), by stores through views (R12), and by calls, because the callee was checked against the same clauses the caller uses (R14, R15).
2. *Live means protected.* If `v` can still be used, no operation that conflicts with one of its loans is accepted (R8). Coverage turns this into "the memory is still there and unchanged".
3. *Disjoint branches.* Parallel branches are compared as if they were arguments of one call, and what crosses into a longer-lived thread leans on nothing.

Leaking cannot break it. In Rust, a job guard that is forgotten lets the borrow end while the thread still runs, which once made an early scoped-thread interface unsound. Here a `must` value cannot be forgotten: there is no `forget`, whatever contains it inherits the duty, it cannot be overwritten, a function that takes it has to finish it, a closure cannot take it over (R4), arenas refuse it (R19), and `Shared` cannot hold it. The first version of the checker missed five of these conditions (inheritance, overwriting, functions that forget, closures, arenas), and each gap was a way to touch a buffer while the card writes it.

**Thin spots**, in the order in which I would attack them:

- the split into own memory and contents (4.4). It is the newest part, it was corrected twice while testing, and the rule for calls that return views of views is easy to get wrong;
- `Region.edit`, `Mutex.with` and other library functions with `unsafe` inside: their signatures are trusted;
- closures and function values: a function type hides what the function does, and seven of the 21 kinds of hole were there;
- everything that overlaps in time (`par`, `par for`, jobs, locks): the analysis follows one order of the text, and each construct needs its own argument why other orders are covered. Four kinds of hole were there;
- the inferred facts about owned parameters under recursion;
- arenas used by several branches of a `par` block (R17), which need a run-time mechanism;
- traps in the middle of a change: safe only because the whole task disappears;
- the GPU: the checker trusts that the kernel's declared read and write sets are true. Kernels written in the language can be checked, foreign shader text cannot.

Before 1.0: write the calculus down, prove the three invariants in a proof assistant, and keep the combinations, the attacks and the random tester in the test suite of the compiler, extended to regions and jobs.

---

## 11. What cannot be written, and what to write instead

| Program | Status | Write this |
|---|---|---|
| struct that owns a text and holds slices of it | rejected (M0115) | `Region<Doc>` (program 4), or ranges instead of slices |
| doubly linked list with pointers | not expressible | ids in a pool (programs 6, 9) |
| two `mut` views of elements `i` and `j` | rejected | `pair_mut`, `split`, `swap` |
| iterator over a container stored in an owned struct | rejected | store the position (an index or an id); or make the struct a `view struct` and use it locally |
| view struct whose two fields come from different sources, one of which must change while the other is used | rejected: one set per struct (R13) | keep them in two variables, or pass a tuple |
| element copied out of a list by a function, while the list is changed later: `fn head(xs: List<str>) -> str` | the caller sees the list as locked | read the element in the caller, or return an index. A clause such as `from xs[..]` could be added later |
| observers that change each other through shared references | not expressible | ids and a queue of events; or `Mutex` per object |
| callback that captures a local by reference and outlives it | rejected | capture ids, receive the rest as parameters (program 12) |
| views given to a closure parameter and kept outside the call | rejected | a `for` loop |
| a function that keeps an argument, passed as a value | rejected (M0124) | call it by its name, or return the value and store it at the call |
| early return out of a parallel block | rejected (M0112) | each branch stores its result; look at it after the block |
| a container of running jobs | cannot be ended, so it is rejected | tickets that own their buffer (program 20) |
| a value from an arena sent to another thread | rejected | build a `Region` and send it (program 18), or copy |

How conservative is it in practice? In the random programs, 20% of the rejected ones never failed in 25 runs. This is an upper bound for false alarms, because many failures need a rare path.

---

## 12. Speed compared with Rust, without wishful thinking

Where this model can be faster than idiomatic Rust:

| Cause | Size of the effect |
|---|---|
| temporaries go to an arena by default instead of `malloc` | 3.9x on build, walk and release of a tree, 7.7x on small rows, 1.7 to 4.7x on token lists **[M]** (section 2); at most 15% on whole programs against a good allocator **[P]** |
| ids of 4 or 8 bytes instead of 8-byte pointers, or counted pointers with a 16-byte header | denser data; the walk over ids took 16% less time than over boxes **[M]** |
| pages stay warm between frames and tasks | 5.6x on the first write **[M]** |
| no landing pads for unwinding | code size; I know of no reliable run-time number |
| facts for the back end (no overlap between arguments) | about equal to Rust's `noalias` |

Where it cannot be faster: loops over arrays that already live in one block (same machine code), memory-bound pointer chasing (103 ns per step with any link type), and Rust programs that already use arenas and indexes. Report those as ties, with the reason.

Costs that Rust does not have: 8 bytes instead of 4 for a pool id where the Rust code uses bare `u32` indexes; one compare per use of an id; one test of the arena bit when a list grows or is released.

---

## 13. For agents: what to write instead of Rust

This table is meant for the skill file. It lists only what a model trained on Rust would get wrong.

| Rust habit | Here |
|---|---|
| `fn f(x: &T)`, `f(&x)` | `fn f(x: T)`, `f(x)` |
| `fn f(x: &mut T)`, `f(&mut x)` | `fn f(mut x: T)`, `f(mut x)` |
| `fn f(x: T)` that consumes | `fn f(take x: T)`, `f(x)` |
| `let mut x` | `var x` |
| `&'a str`, `&[T]`, `&mut [T]` | `str`, `[]T`, `[]mut T` |
| `fn f<'a>(a: &'a str, b: &'a str) -> &'a str` | `fn f(a: str, b: str) -> str from a, b` |
| `struct P<'a> { s: &'a str }` | `view struct P { s: str }` |
| `Vec::new()` with a bump allocator | `List<T>()` inside `arena tmp(64.kib) { }` |
| `Rc<RefCell<Node>>` | `Pool<Node>` and `Id<Node>` |
| `Arc<Mutex<T>>`, `lock().unwrap()` | `Shared<Mutex<T>>`, `m.with(|x| ...)`; the closure returns a number or a copy, never a view |
| `Box<dyn Fn(E)>` | `Fn(E)`, written with `move` |
| `impl FnMut(T)` | `fn(T)` |
| `impl Fn(T) + Sync` | `fn(T) parallel` |
| `thread::scope`, `rayon::join` | `par { a; b }` |
| `split_at_mut(i)` | `split(i)` |
| `mem::replace(&mut x, y)` | `replace(mut x, y)` |
| `impl Drop` for a guard | `must struct` and an explicit end, or a closure (`with`) |

---

## 14. Decisions

| Decision | From | Verdict | Reason |
|---|---|---|---|
| Loans on places, flow-sensitive, no names | Polonius, Dada, Mojo, C# | adopt | one mechanism for views, arenas, closures, threads and GPU jobs; tested here |
| `from a, b` with parameter names, default for one candidate | Swift pitch, C# | adopt | Swift's third pitch (2026-02-25) arrived at names of parameters too |
| `keeps out <- a` | own; Futhark and C# solve parts of it | adopt | the only other flow a signature must show |
| Own memory and contents as two sets | OOPSLA 2026 arenas, own | adopt, prove first | without it no word may leave a scratch arena |
| `mut` at the call | Swift, Hylo, Mojo | adopt | local reading, cheap repair |
| One type for every placement | OOPSLA 2026, OxCaml | adopt | no second library for arena containers |
| `in a` parameter, lexical default at the call | Zig, changed after the Go experience | adapt | visible in signatures, silent in blocks |
| `arena` blocks, `reset` with warm pages | Cyclone, Zig | adopt | bulk release, 608 ns per fresh page avoided |
| `Region<T>` with one root | Verona | adopt | replaces self-references and pinning |
| Pools with generations, tables without | Vale's check, engine practice | adopt | below 1 ns, only where links are long-lived |
| `noalloc`, `noheap`, full witness list, before optimisation | OxCaml, changed | adapt | the answer must not depend on flags or on exceptions |
| `must` values for jobs, files, transactions | Austral, cuTile | adapt | linear only where forgetting is a bug |
| Automatic release on every exit | Rust; the Bun numbers | adopt | 50 of 108 memory-related fixes were missing cleanup on error paths |
| GPU launch as a loan | cuTile, CUDA Rust | adopt | the race becomes a compile error |
| Function values are exclusive, `fn(...) parallel` for several threads | Rust's `FnMut` and `Fn`, without traits | adopt | otherwise one closure can change a list from two branches; found by attack |
| Combinations with known verdicts first, then attacks and random programs, all checked against broken rules | own | adopt | 80,000 random programs had missed 21 kinds of hole, a data race among them |
| Loans held during all parallel branches | own correction | adopt | with branches checked one after the other, a view made before the block does not protect its source |
| Stores spread only into places whose type can hold them | own correction | adopt | otherwise lists of exclusive slices are rejected |
| Every printed repair applied in the test suite | own | adopt | 7 of the first 28 programs got a wrong repair |
| Address-returning projections | Swift SE-0507 | adopt | cheaper than coroutines, views may leave |
| Traps end a task and release its region | Verona, Rattle | adopt | no unwinding, still usable for a server |
| Lifetime parameters, variance | Rust | reject | goal (c) |
| Generations on every reference | Vale | reject | 11%, errors at run time |
| Reference counting by default, dynamic exclusivity | Swift | reject | up to 315 ns under contention; errors at run time |
| Invisible region inference | MLKit | reject | regions that never end; nobody can see why |
| Hidden allocator in a context | Odin | reject | the cost is invisible |
| Group borrowing | Valen, Ante | later | threads and closures are open, `noalias` weakens |
| Reuse of dead cells | Koka | reject for the core | `mut` does the same directly; silent fallback to allocation |

**Order of construction**: 1. owned and plain types, moves, modes, M0104, M0121, M0122. 2. Loans and views inside functions. 3. Clauses. 4. Arenas, places, own memory and contents. 5. Allocation summaries. 6. Pools, tables. 7. `par`, `spawn`. 8. Regions. 9. `must` values and GPU jobs. The combinations and the random tester start with step 2.

**Questions for the owner of the design**

1. Is the word `take` at the call worth writing? I left it out: a wrong use is found by the compiler, and the text stays short.
2. Should a public function be allowed to rely on inferred `from` clauses inside one package? It saves text and makes the interface depend on the body. I would say no.
3. Should `arena` blocks be the default place for the body of `main` in short scripts? It would remove nearly all heap use in tools, at the price of memory that grows until the end.

---

## 15. Not confirmed

- Whether the current stable Rust, 1.100.1 of 2026-11-27, still rejects the lookup-then-insert program. I tested 1.98.1 and 1.99 beta, which are two releases behind. The release notes up to 1.100.1 list no such change, so I expect the same result, but I did not run it. 1.101 is due on 2026-12-24 by the six-week rhythm and was not examined.
- The SSRN study of 5,888 programs (7695922): access was refused, only search excerpts were read.
- Official notes for Zig 0.17: not read; the installed sources of 0.17.1 were.
- Speed claims of Milo are its author's. Mojo's release date and licence state come from secondary sources.
- No published cost of `malloc`, page faults or arenas on Apple Silicon was found. My numbers were taken under heavy load; medians on an idle machine will differ, minima should not differ much.
- Verona has no published performance results that I could find; Vale's regions exist only in part; Valen does not specify closures and threads; Hylo, Ante and Dada are unfinished.
- What models do wrong in OxCaml, Cyclone, Austral, Koka and Swift lifetimes is inferred from documentation, skill files and forum threads, not measured.
- That a compiled checker needs less than a millisecond for programs of this size is an estimate.
- Soundness is tested, not proved. I declared the rules final once and was wrong: a data race was still accepted. The last tests are clean, more holes are likely where features meet (section 5).

---

## 16. Sources

Read on 2026-12-22. Dates are those of the pages where known.

Rust: enabling Polonius Alpha, 2026-08-04, https://blog.rust-lang.org/2026/08/04/enabling-polonius-alpha-on-nightly · goal page, https://goals.rust-lang.org/2026/polonius.html · release notes up to 1.100.1, 2026-11-27, https://doc.rust-lang.org/stable/releases.html · roadmap for places, view types and self-references, 2026, https://rust-lang.github.io/goals/2026/roadmap-borrow-checker-within.html · Dada, internal references, 2026-02-27, https://smallcultfollowing.com/babysteps/blog/2026/02/27/dada-internal-references/

Swift: index of proposals, 2026-12-21, https://download.swift.org/swift-evolution/v1/evolution.json · third pitch on lifetime dependencies, 2026-02-25, https://forums.swift.org/t/pitch-3-compile-time-lifetime-dependency-annotations/84968, text https://raw.githubusercontent.com/atrick/swift-evolution/lifetime-dependency/proposals/NNNN-lifetime-dependency.md, open pull request https://github.com/swiftlang/swift-evolution/pull/3145 · borrow accessors, https://github.com/swiftlang/swift-evolution/blob/main/proposals/0507-borrow-accessors.md · exclusivity at run time, https://swift.org/blog/swift-5-exclusivity/ and https://forums.swift.org/t/managedbuffer-header-and-exclusivity/55013

Mojo: documentation of 1.3.0, https://mojolang.org/docs/ · official skill for agents, https://github.com/modular/skills (`mojo-syntax/SKILL.md`)

OxCaml: https://oxcaml.org/documentation/stack-allocation/intro/ , `/reference/`, `/pitfalls/`, `/uniqueness/`, `/parallelism/`, `/miscellaneous-extensions/zero_alloc_check/` · community skill, https://www.skills.lc/avsm/oxmono/avsm-oxmono-claude-skills-oxcaml-skill-md

Hylo: https://docs.hylo-lang.org/language-tour/subscripts · https://github.com/hylo-lang/hylo-new (activity until 2026-10-25)

C#: language specification, structs, 2026-12-15, https://learn.microsoft.com/en-us/dotnet/csharp/language-reference/language-specification/structs · Nim: https://nim-lang.org/docs/var_t_return.html

Second-class references: Rue, 2026-01-26, https://infoq.com/news/2026/01/steve-klabnik-rue-language-ai/ · Milo, https://milo-language.github.io/milo/ · Borretti, http://borretti.me/article/second-class-references · Baxter, https://safecpp.org/draft-lifetimes.html

Vale and relatives: https://verdagon.dev/blog/generational-references · https://verdagon.dev/blog/group-borrowing, August 2025 · https://verdagon.dev/blog/valen-group-borrowing, 2026-10-11 · Ante, https://verdagon.dev/blog/ante-blending-borrowing-rc, 2026-06-28

Regions: Cyclone, PLDI 2002, https://www.cs.umd.edu/projects/cyclone/papers/cyclone-regions.pdf · Cyclone, 2006, https://www.cs.umd.edu/projects/PL/cyclone/scp.pdf · Reggio, OOPSLA 2023, https://arxiv.org/abs/2309.02983 · ReML, POPL 2024, https://melsman.github.io/pdf/popl24-final.pdf · thesis on explicit regions, 2026, https://elsman.com/mlkit/pdf/willen-thesis-2026.pdf · Spegion, ECOOP 2025, https://arxiv.org/abs/2506.02182 · When Lifetimes Liberate, OOPSLA 2026, https://arxiv.org/abs/2509.04253 · System Capybara, 2026-07-10, https://arxiv.org/abs/2607.09383

Koka and reuse: ICFP 2023 report, https://www.microsoft.com/en-us/research/uploads/prod/2023/05/fip-tr-v2.pdf · StaFip, TFP 2026, https://tomasp.net/academic/papers/stafip/tfp26.pdf · Austral: https://austral-lang.org/spec/spec.html

Allocators: regions against modern allocators, 2026-05-16, https://arxiv.org/abs/2605.17119 · Zig 0.16, https://ziglang.org/download/0.16.0/release-notes.html · Odin, https://odin-lang.org/docs/overview/ · Go regions, https://go.googlesource.com/proposal/+/master/design/70257-memory-regions.md · Clang function effects, https://clang.llvm.org/docs/FunctionEffectAnalysis.html

GPU: cuTile Rust, June 2026, https://arxiv.org/abs/2606.15991 · CUDA Rust, 2026-09-08, https://github.com/NVlabs/cuda-oxide · CUDA unified memory, https://docs.nvidia.com/cuda/cuda-programming-guide/04-special-topics/unified-memory.html · Metal `makeBuffer(bytesNoCopy:)`, https://developer.apple.com/documentation/metal/mtldevice

Models and practice: https://arxiv.org/abs/2608.00661, 2026-08-01 · https://arxiv.org/abs/2505.10708 · https://arxiv.org/abs/2602.22764, 2026 · Bun rewrite plan, https://github.com/oven-sh/bun/blob/eeb4d9fdf6e9a7bdd45388d7f3a03dcf570839ad/docs/rust-rewrite-plan.md · Bun in Rust, 2026-07-08, https://bun.com/blog/bun-in-rust · Rattle, 2026-12-17, https://github.com/anthropics/rattle

Own measurements and tools: `<work>/lab/w-memory/` (`mem.c`, `handles.c`, `nocopy.m`, `tree.rs`, `rs/*.rs`, `viewck/`).
