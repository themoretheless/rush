# Rush 2: specification (draft D)

Files: 00 overview, 01 syntax, 02 types, 03 values and memory, 04 failures, contracts, proofs, 05 effects and
concurrency, 06 data parallelism, GPU, tensors, 07 compile time, modules, tests, 08 diagnostics and agents, 09 library, 10 3D, 11 language models;
`api/*.rush`: every declaration of the library, `api/aliases.txt`: the other names; `card.md`: what a model reads, `card-library.md`: its second page.
`[1]` = in the first implementation, `[2]` = designed, implemented later. No mark = `[1]`.

## The language in ten sentences

1. **Values.** Every variable holds a value of its own; nothing that happens to one variable is visible through another.
   The compiler shares, moves or copies behind this picture and reports each copy that costs something. There is no
   borrow checker error for data, no lifetime, no reference counting, no garbage collector.
2. **Regions.** Memory comes from regions that belong to functions, loop rounds and tasks. The compiler decides which one;
   the author writes nothing. Allocation is a pointer increment, freeing is one step for a whole region.
3. **`mut` is the only way to change something**, visible in the declaration, in the parameter and at the call.
4. **Checks are proved, kept or refuted.** Index, overflow, division, conversion, contract: a proved one costs nothing,
   a kept one costs a compare and ends the task with a precise message, one that always fails is a compile error with the values.
5. **Effects are inferred and are the permissions.** Files, network, processes, time, randomness, GPU: a program that needs
   more than it was granted does not start.
6. **The plain loop is the fast loop.** What a loop adds up is defined with 32 lanes, so the same source is scalar code, vector code, with `par` many cores and with `par(gpu)` a kernel, always with the same bits.
7. **Tensors have shapes with names** and are written in index notation; where the machine has one memory, CPU and GPU share it without copies.
8. **One language at both times**: constants, tables, format strings, JSON decoders and shaders are made by ordinary functions
   that run while compiling.
9. **The parser understands foreign spellings** (Rust, Python, Swift, TypeScript, Go, C) and rewrites them; anything with one
   safe repair is repaired, reported and executed in the same step.
10. **The compiler is a library and an MCP server.** Everything a person can ask on the command line, a model can call as a typed
    function from a program that runs in a sandbox.

## What the author never writes

imports of the library, lifetimes, reference counts, `free`, `clone` for correctness, `derive`, header files, build scripts,
`async`, `unsafe`, type annotations inside functions (except for empty containers that are never filled there), vector intrinsics
for reductions and maps, shader files, bindings between CPU and GPU structures.

## Machines

ARM64 (Apple M1 and later, Armv8.2 and later) and x86-64 from level v3 on (AVX2, FMA, BMI2). Systems: macOS first, then Linux on ARM64 `[2]`, because there the cards of NVIDIA share their memory with the processor (Grace, DGX Spark, Jetson) and `par(gpu)` becomes CUDA. On an older processor a program ends at its start with this reason: without `fma` in the hardware the results that this text defines would cost 20 to 50 cycles for each step.

## Principles for decisions

- Familiar beats short. The name of a function is the one that people and models write without looking (9.1). Where the meaning is the same as in Rust, the spelling is that of Rust. Where the meaning differs, the
  spelling differs from every known language.
- One canonical way; the formatter writes it.
- Cost is visible: `rush check` lists copies, allocations in loops and kept checks as notes, never as errors.
- Everything is deterministic: iteration order of maps, parallel reductions, budgets of the prover (in steps), tests (seeds).
- Every rejection carries a repair. A rejection without a repair text is a bug of the compiler.
