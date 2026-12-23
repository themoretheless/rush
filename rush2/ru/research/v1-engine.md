# v1 engine: can the generation 2 compiler be written in Rush v1?

Everything here was measured on the clone `$S/v1` (S = `<work>`), Apple M4 Max, macOS 27.3, rustc 1.102.0-nightly (e25a27c33), Apple clang 21. Programs, patches and logs are in `$S/work-engine` (W below). The machine was shared: load average 11 to 340. Instruction and cycle counts are minimums over 4 to 9 runs of `/usr/bin/time -l` and do not depend on load; wall times are minimums and are quoted with the load. "Steady state" = (11 repeats minus 1 repeat) / 10, so start-up and page faults are out. File references are relative to `$S/v1`.

## 0. Verdict

Yes. It was tried, not estimated:

* `W/jit/minicc.r` (869 lines of v1) is a complete small compiler: lexer, symbol table, Pratt parser, scope resolver, ARM64 generator, call fixups, W^X commit, execution. Compiled ahead of time by the **untouched** v1, linked with one 90-line assembly file (`W/jit/jitrt.S`), it links only libSystem.
* On 1.06 MB / 36,394 lines of input it writes 213,216 ARM64 instructions in lex 3.94 + parse 2.61 + generate 1.98 + commit 0.28 = **8.8 ms, 4.1 M lines/s** on one core (load 111). The generated program gives the same result as the tree walker and as the Rust version, and runs 46 times faster than the walker (51 us against 2.39 ms per pass).
* 40 random programs gave the same answer in four builds (v1, v1 with the patch of section 1.4, Rust, generated machine code): 0 differences.
* A 19,470 line compiler-like v1 program compiles in 20 ms, and the AOT path (v1 + clang as assembler + link) takes about 130 ms. No limit was hit.

Costs to know before deciding:

* v1 code is **1.7x (lexer) to 2.9x (parser) more instructions than Rust -O** on the same algorithm, 1.8x to 3.2x more cycles. The reason is one thing: v1 only optimizes loops. A 60 line patch that sends whole function bodies through the existing SSA backend brings this to 1.28x / 2.06x / 1.40x (section 1.4). It passes the v1 test suites.
* While testing that, **a miscompile was found in the unmodified v1** (loop backend, spilling). It is silent. Fix and reproduction in section 8.
* v1 has no multi-file programs, no bitwise OR, no character literals, no string escapes, no top-level constants visible in functions, 64 locals per function and 26 arms per `match`. All have a cheap way around (section 2.3).
* On x86-64 the v1 backend is 4x to 10x more instructions than Rust. Use v1 on ARM64 only as the bootstrap; let generation 2 cross-compile itself to x86-64.

## 1. Lexer + Pratt parser + tree walker, v1 against Rust

Files: `W/minic.r` (633 lines), `W/minic.rs` (same algorithm, safe Rust, `Vec<i64>`/`Vec<u8>`), `W/gen_src.py` (input generator), `W/big.mc` (1,058,581 bytes, 36,394 lines, 247,029 tokens, 131,421 nodes, 2,107 functions, 370,127 walker steps). The AST is an arena of ints: `nd[4*id .. 4*id+3]` plus a `next` list. Phase 1 = lex, 2 = parse, 3 = walk.

```sh
cd $W && ./build.sh minic && rustc -O -C target-cpu=native minic.rs -o minic_rs
./minic_v1 big.mc 3 1 ; ./minic_rs big.mc 3 1            # identical first line of output
./meas.sh 9 ./minic_v1 big.mc 2 11                       # min instructions, cycles, peak memory
```

### 1.1 Steady state per pass over 1.06 MB, ARM64

| Phase | v1 insn | v1 cycles | Rust insn | Rust cycles | insn ratio | cycle ratio |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| lex | 55.04 M | 12.20 M | 32.19 M | 6.83 M | 1.71 | 1.79 |
| parse | 32.55 M | 8.01 M | 11.08 M | 2.52 M | 2.94 | 3.18 |
| walk | 42.12 M | 8.70 M | 16.58 M | 4.20 M | 2.54 | 2.07 |

Lexer: 11.5 cycles per byte against 6.5. Parser: 61 cycles per node against 19. Walker: 114 instructions per step against 45.

Wall time, minimum, load about 72: v1 lex 3.8 ms, parse 2.5 ms, walk 2.6 ms; Rust 2.4, 1.1, 1.3 ms. Peak footprint after lexing 7.70 MB (Rust 8.25), after parsing 12.72 MB (Rust 13.34). The assembly lexer of v1 itself is exposed to programs as `io_tokens(src, n, out_i64)` (`src/compiler/tokens.S`): same file, 247,030 tokens, 2.11 ms, 30.0 M instructions, 9.05 M cycles, which is on par with Rust. It accepts at most 16 MiB and packs a token as offset:32, length:24, newline:1, kind:7.

### 1.2 x86-64 (native x86-64 toolchain, run under Rosetta, so only the ratio means something)

`make -j4 ARCH=x86_64 all` in a clone (`W/v1x`, 2.1 s). `minic.r` compiles unchanged and gives the same results in JIT and AOT.

| Phase | v1 x86-64 insn / cycles | Rust x86-64 insn / cycles | ratio insn / cycles |
| --- | ---: | ---: | ---: |
| lex | 198.0 M / 30.9 M | 46.8 M / 10.5 M | 4.2 / 2.9 |
| parse | 157.6 M / 23.3 M | 14.8 M / 3.4 M | 10.6 / 6.9 |
| walk | 146.8 M / 24.5 M | 26.0 M / 5.7 M | 5.6 / 4.3 |

This backend has no SSA graph (`docs/design/rush-x64-loops.md`), and every buffer element takes eight bytes there, `u8_buf` included (same document; peak 17.3 MB against 7.7 MB). The ARM64 CLI cannot produce x86-64 for `--io` programs: `rush --target=x86_64 --io --emit-asm minic.r` answers `rush: unsupported x86_64 option combination`. No Intel machine has ever run it (`docs/audit/rush/x86_64-cross.md`).

### 1.3 Where v1 loses

`--disasm` prints most words without operands, so use `python3 $W/dis.py file.r function` (objdump over the AOT words; needs the function table that `W/v1dev` adds). `rush --io --disasm file.r | grep "loop at"` names every loop that fell back.

1. **Code outside loops comes straight from the tokens.** x0 is an accumulator, operands go through `str x0,[sp,#-16]!` / `ldr x1,[sp],#16`, and every `c.nd[i]` reloads the struct field, the data pointer and the length. `node()` (allocate an id, store four ints) is 84 words, about 81 executed.
2. **Every function saves and restores x19..x26, x29, x30**: 7 + 7 words, also in leaf functions (`src/compiler/jit/specialization.inc`; the 7-word prologue is a contract with tasks, the debugger and hot patching).
3. **No inlining outside loops.** Inside loops only one-expression functions up to 48 tokens. Constant functions (`fn T_INT() -> int { return 1 }`) do fold to an immediate, and each still leaves a dead 16-word body.
4. If-chains stay chains, `match` is a chain of compares as well (`src/compiler/enum.inc:1251` onwards), while LLVM makes a jump table of the walker's `eval`.
5. In AOT mode **a string literal inside a loop sends the whole loop back to the first pass** (`src/compiler/ir/leaf.inc:78`, `COMP_AOT` test in `.Lirp_literal`). `W/t/strloop.r`: 46 instructions per iteration in JIT, 69 in AOT, same source.

The loops themselves are good: hoisted headers, no redundant checks beyond null tests, sensible registers.

### 1.4 What the existing SSA backend gives when it may compile whole functions

`W/v1dev.patch` (229 lines with context). `.Lir_loop` in `src/compiler/ir/driver.inc` gets a second entry, `.Lir_body`, called from `specialization.inc` instead of `.Lparse_body`. A body whose every path returns is compiled by the first pass as before and then, like a loop, recompiled as one graph. Bodies under 24 tokens are skipped so that the constant folding of calls still sees its shapes. `CALL_HINTS` went from 512 to 4096.

| Phase | v1 | v1 + bodies | Rust | remaining ratio insn / cycles |
| --- | ---: | ---: | ---: | ---: |
| lex | 55.04 M | 41.20 M | 32.19 M | 1.28 / 1.23 |
| parse | 32.55 M | 22.80 M | 11.08 M | 2.06 / 1.87 |
| walk | 42.12 M | 23.27 M | 16.58 M | 1.40 / 1.44 |

(`minic_t.r`: the same program with three `x = if a {..} else {..}` rewritten as statements, because the graph builder does not take an `if` expression with calls in its arms. Without that edit the gain is only in the parser.)

It costs compile time: 366 M instructions instead of 250 M for the 19,470 line program. The patched compiler passes `make test` (12/12 and the scripts), `test-loops`, `test-loop-registers` (400 random programs), `test-std`, `test-aot` (30/30), `test-async`, `test-const` (153), `test-diagnostics` (140), `test-generics` (46), `test-region` (34), `test-enum` (25), `test-concurrency-mut` (24), `test-impl-ops` (22), `test-traits` (18), `test-tuple`, `test-record`, `test-debug`, `test-parsers`, `test-lexer`, `test-callback`.

What is left is the 14 words of frame per call and the missing inliner. This also says something for the design of generation 2: one SSA pipeline for everything, no second "quick" generator whose code survives into release builds.

## 2. Big programs: limits and compile speed

### 2.1 Speed

| Program | Lines | `--check` instructions | net wall, min of 15 | lines per second |
| --- | ---: | ---: | ---: | ---: |
| `big/gen_big.py 900` (simple functions) | 20,974 | 132.0 M | 8.4 ms | 2.5 M |
| `big/gen_big.py 3600` | 83,884 | 478.3 M | 32.5 ms | 2.6 M |
| `big/copies.py 33` (33 renamed copies of the real `minic`) | 19,470 | 249.8 M | 18.3 ms | 1.06 M |

Linear in size (5,500 to 5,650 instructions per line at 10 k, 21 k, 42 k and 84 k lines; 12,000 for the dense program). Peak footprint 8.6 to 8.9 MB for 20 k lines. AOT for the dense program: emit 20.0 ms, `clang -c` of the 3.19 MB text 80 ms, link 32 ms, binary 1,454,136 bytes, 185,637 words of code (9.5 words per line). `--check` generates all code, so it costs the same as a run.

**No limit stops an ordinary 20,000 line program.** The 33-copy program and the 83,884 line one compile and give the right result; the first wall for many functions is 8,192 functions (163,104 lines of the generator).

### 2.2 Limits, each found by bisection (`python3 $W/big/limits.py v1 <name>`)

Every row answers `error[E000]: compilation failed` at some token and never names the limit, except where noted.

| Limit | Largest that works | Constant, file | Raised in `W/v1big`? |
| --- | ---: | --- | --- |
| locals per function, parameters included | 64 | `MAX_LOCALS`, `jit/data.inc:85` | no: masks of 64 bits everywhere (declared, moved, live) |
| `match` arms, ints or enum | 25 + `_`, 26 | literal `#26`, `enum.inc:1041` and `:1251` | yes, 400 |
| enum variants | 32 | `MAX_SFIELDS` and 32-bit masks (`SDEF_VPAY_MASK_OFF`, `seen_mask`) | no |
| fields per struct | 32 | `MAX_SFIELDS`, `jit/data.inc:107` (2,048-byte table entry) | no: needs `SDEF_SIZE` 4096 and 19 shifts by 11 |
| parameters | 8 | x0..x7; the ninth gives a misleading E010 | no |
| `return` per function | 127 | `MAX_RETURNS`, `defs.inc:143` | yes, 480 |
| `break` per loop / `continue` per loop | 31 / 32 | `LF_MAX_PATCHES`, `jit/data.inc:35` | yes, 128 |
| code of top-level statements | 65,536 words, about 12,285 statements | `FN_REGION_START_WORD`, `jit/data.inc:263` | yes, 262,144 |
| functions / compiled specializations | 8,192 | `MAX_FNS`, `MAX_SPECS`, `jit/data.inc:60,73` | not tried, fixed table offsets behind them |
| plain calls | 65,535 | `MAX_RELOCS`, `defs.inc:142` | not tried |
| AOT: runtime calls + literals | 65,535 | `aot.inc:25`, index is the low 16 bits of a marker word | not tried |
| structs / generic structs / traits | 512 / 256 / 64 | `jit/data.inc:96,240` | not tried |
| first-call chain | 1,739 functions deep, then E002 | 3,632-byte frame per nested compile, 8 MB stack | |
| nested parentheses | 10,125, then E002 | stack | |
| all code | 16 MiB | `MAP_JIT_BYTES`, `jit/data.inc:265` | |
| one loop nest in the SSA backend | 4,096 nodes, 1,024 blocks, 128 loops, 512 calls, 96 parallel moves, 64 spill slots | `ir/data.inc:90-100`, `ir/spill.inc` | no error: the loop keeps its slow first version |
| one buffer | under 1 GiB | arena | **silent**: `len(i64_buf(134217728))` is 0 |

No limit found: tokens, `else if` chains (20,000), nested `if` (5,000), statements in one function (400,000), and branches over far code are right (an `if` body of 400,000 statements was checked against Python).

`W/v1big.patch` raises five of them with about 20 changed lines and passes `make test`.

**Locals are counted by name, not by scope.** A name used again in another block shares its slot, a new name takes a new one for the rest of the function, and **every `for` loop takes one more slot for good** (the hidden end value). 62 sequential `for` loops in one function do not compile; the same with `while` is unlimited. A 1,000 line `parse_primary` with varied names will hit this first.

### 2.3 What the language lacks for writing a compiler, tested

| Missing | Evidence | Way around used in `minicc.r` |
| --- | --- | --- |
| multi-file programs | `use` takes only math, collections, json, result, linq; `rush pkg bundle` is a Rust program (`tools/pkg/Cargo.toml`) | `cat src/*.r > all.r`; order of functions does not matter |
| bitwise OR | `\|` is the pipeline operator | `(x & y) + (x ^ y)`, or `+` when bits cannot overlap |
| global constants | `let A = 5` is not visible in functions (E010), `const` does not exist | `fn A() -> int { return 5 }`, folded at the call |
| character literals, string escapes | `len("a\tb\n")` is 6 | numbers |
| 16/32-bit buffers | only i64, f64, f32, u8 | `i64_buf`, or `u8_put_le` / `u8_le` |
| unsigned shift right | `>>>` does not exist | mask after `>>` |
| more than one error per compile | first error only | |

**Precedence is that of C, not of Rust**: `6 & 2 == 2` is 0. This cost an endless loop in the test compiler, because it is not reported.
Out-of-range reads give 0 and writes are dropped without a word, so a wrong index in a compiler becomes a wrong instruction, not a crash.

Helpful: `io_mmap`, `u8_find`, `u8_eq`, `u8_hash`, `u8_ht_lookup`, `io_tokens`, `clock_ns`, structs passed by reference, `assert_eq`, `spawn`/`await` (8 tasks: 3.6x on the loaded machine, 21 ns for one spawn + await). `par_for` bodies may not write captured buffers (E012), so parallel code generation means one `spawn` per chunk with its own buffer.

## 3. Executing generated machine code from an AOT v1 program

All examples run and print the expected value. Sources in `W/jit`.

### 3.1 Mechanism A: untouched v1, marker word + `sed` + one more object. The simplest

`asm("text", a, b)` puts a in x0 and b in x1 (an int as is, a buffer as a pointer to its header), and takes the result from x0 (`src/compiler/jit/builtins.inc:115-175`, `src/compiler/jit/inline_asm.inc:122`). `.word 0x...` is passed on verbatim, and AOT output is assembler text, one `.long` per instruction. So a v1 program calls a new routine like this:

1. In v1: `fn jit_map(bytes: int) -> int { return asm(".word 0x0BAD0001", bytes) }`
2. In assembly: `.globl _rt_jit_map`, AAPCS64, arguments x0 and x1, result x0, x19..x28 and d8..d15 preserved.
3. Build: `rush --io --emit-asm prog.r | sed 's/\.long 0x0bad0001/bl _rt_jit_map/' > prog.s` (lower case in the output)
4. Link: `clang -arch arm64 prog.s jitrt.S $S/v1/build/obj/aot_main.o $S/v1/build/librush_asm.a -o prog`

More than two arguments travel in an `i64_buf` whose header is x0 or x1: data pointer at +0, length at +8, element size at +16.

```sh
cd $W/jit && ./build_a.sh demo_a && ./demo_a      # 46998 = 47000 - 10 + 8
```

`demo_a.r` maps 16 KiB with MAP_JIT, writes `madd x0,x0,x1,x2; ret`, calls it with (6, 7, 5) and gets 47, rewrites the same address with `sub x0,x0,x1; ret` and gets -1. The three routines in `jitrt.S`:

| Routine | Does |
| --- | --- |
| `_rt_jit_map(bytes)` | `mmap(0, bytes, 7, 0x1802, -1, 0)`; 0x1802 = MAP_PRIVATE, MAP_ANON, MAP_JIT |
| `_rt_jit_commit(dst, words_hdr, n)` | `pthread_jit_write_protect_np(0)`, copy one i64 element to one 32-bit word, `pthread_jit_write_protect_np(1)`, `sys_icache_invalidate(dst, 4n)` |
| `_rt_jit_call(code, args_hdr)` | loads x0..x7 from the buffer, `br code` |

Cost: 120 ns per commit (two switches and the flush, two instructions of code), 1.8 ns per `_rt_jit_call`, 277 us to commit 853 KB. Write protection is per thread: a worker that runs generated code needs `pthread_jit_write_protect_np(1)` itself (the v1 pool does it, `src/runtime/worker_pool.inc:10`).

Works on ARM64 only: `asm()` of the x86-64 backend accepts a handful of fixed texts (`incq %rax`), not `.byte`, `nop` or `callq`.

### 3.2 Mechanism B: one table row per routine. Works in JIT too, and is typed

`W/v1io.patch`, 3 rows in `src/compiler/io_builtins.inc` plus the object in `LIB_SRCS` of the Makefile:

```
    IO_ENTRY jit_map,   10, 1, 0,     TY_INT     // name, length of "io_<name>", arguments, 4-bit types, result
    IO_ENTRY jit_commit,13, 3, 0x050, TY_INT     // int, i64_buf, int
    IO_ENTRY jit_call,  11, 2, 0x50,  TY_INT
```

The symbol is `_rush_io_<name>`, arguments x0..x7, types per nibble from the right: 0 int, 1 float (bits in a general register), 5 i64_buf, 6 f64_buf, 7 u8_buf, 8 str, 10 f32_buf. `IO_ENTRY_W` adds a mask of the buffers that get written, which the mutability check uses. Rebuild takes 0.3 s. `rush --io demo_b.r` and the AOT build both print 46998. For x86-64 the row goes to `src/native/x86_64/io_signatures.inc`.

### 3.3 Other directions

* **Call through a pointer**, no extra object: `asm(".word 0xD63F0020", arg, fn_ptr)` is `blr x1` with x0 = arg. 2.0 ns, tested (`cost.r`).
* **Raw memory read**: `asm(".word 0xF8617800", p, i)` is `ldr x0,[x0,x1,lsl #3]`. So a routine that returns the address of a table of runtime entry points is enough to give generated code its helpers.
* **Assembly calling back a v1 function**: works once the function has a symbol. `W/v1dev` prints `; fn name start end` (byte offsets from `Lrush_entry`) in AOT output, `awk` turns that into `_rushfn_name = Lrush_entry + start`. `cb.r` + `cb_rt.S` print the expected 330012. Arguments x0..x7, x19 (task group) must hold what the caller of the assembly had.
* `src/runtime/host_lib.S` (`_rush_host_library`) opens any dylib by absolute path and fills a name table; not callable from v1 programs without a row in the table.

## 4. The standalone binary

`rush --io --emit-asm p.r > p.s && clang -arch arm64 p.s build/obj/aot_main.o build/librush_asm.a -o p`. AOT output is a text of `.long` words, `bl _rush_...` for runtime calls, `adrp/add` for literals and a descriptor `_rush_aot_program`. `aot_main.S` stores argv, calls `_rush_asm_exec`, prints the value of the last statement and stops the pool.

* `otool -L`: only `/usr/lib/libSystem.B.dylib`. 105 imported symbols.
* Size and start-up:

| Program | Bytes | Instructions | Cycles | Wall, min of 60, load 140 |
| --- | ---: | ---: | ---: | ---: |
| hello, C | 16,840 | 9.76 M | 4.48 M | 1.14 ms |
| hello, Rust | 469,576 | 13.88 M | 6.44 M | 1.90 ms |
| hello, v1 AOT | 694,568 | 15.72 M | 5.66 M | 1.73 ms |
| `rush -e 1` | | 16.2 M | 6.0 M | 1.82 ms |
| only the v1 runtime (`W/t/rtonly.S`) | 145,944 | 13.71 M | 4.74 M | |

* **Every AOT binary contains the whole compiler** (403 KB of `jit_compiler.o`), because `_rush_asm_exec` lives in that object. `-dead_strip` saves 256 bytes: the objects have no `.subsections_via_symbols`. The x86-64 build keeps `exec.o` apart and gets 134,312 bytes for `minic`.
* The runtime does not need the compiler: the closure of `runtime.o` is 12 objects (`aot`, compiler, debugger are not among them), and a program linked against `librush_asm.a` that calls only runtime routines has 48.8 KB of text. Generation 2 can link the v1 runtime objects as they are.
* 37 MB of zero-filled bss (arena slab) cost nothing until used: peak footprint of hello 1.31 MB.

## 5. Debugging a v1 program

| Situation | JIT | AOT |
| --- | --- | --- |
| compile error | code, line, column, source line, help; first error only; `--error-format json` and `--ai` give one JSON object with expected and got; `--explain E020` | same |
| `assert(a == 3)` | `assertion failed at line 2: a == 3` | same |
| `assert_eq(a, 3)` | also prints left and right | same |
| `dbg(x)` | `[line 1] a * 2 = 42` | same |
| `panic("...")` | names of the functions on the stack, but the line is where the function starts | raw addresses |
| division by zero | `runtime error: integer division by zero`, **no line** | same |
| index out of range | nothing: read gives 0, write is dropped, exit 0 | same |
| endless recursion | exit 139 without a message | same |
| `--debug`, `--debug-json` | break, step, next, finish, locals, set, eval in the frame, replace a function live, reload | not available |
| `lldb`, `sample` | no symbols | no symbols; with the 28-line change to `aot.inc` in `W/v1dev` plus `awk`, `breakpoint set -n rushfn_check` and `bt` work |

For a 20,000 line compiler this is enough only with habits: `assert` on every index into an arena, an own error routine that prints phase and node, and a build with exported names. In JIT mode `--debug` is good, but mechanism A does not work there; use mechanism B for development.

## 6. What can be reused from the runtime

Layout classes: **raw** = plain pointers and ints, any language can call it. **buf** = takes the 24-byte header `{ data, len, element size }`; a generation 2 slice of the same three words fits, otherwise build one on the stack. **x19** = refuses to work, or changes behaviour, when x19 (the task group of the running v1 program) is not zero; the caller must set it to 0. All routines are AAPCS64 and keep d8..d15.

Speeds marked (m) were measured now with `W/kern/ka.r, kb.r, kc.r, sha.r`, `--threads 1`, minimum of 160, load 45 to 65; (R) is `README.md:380-385`, loaded machine.

### 6.1 Memory

| Symbol | C signature | What it does, speed | Class |
| --- | --- | --- | --- |
| `_rush_asm_arena_alloc` | `void *(size_t)` | zeroed bump allocation, per-thread chunks of 4 to 256 KiB, larger than 256 KiB goes to calloc, about 1 GiB per request; struct 3.7 ns, 4-element buffer 5.2 ns including the call (m) | raw |
| `_rush_asm_arena_reset` | `void(void)` | clears what was used | raw |
| `_rush_region_struct_alloc`, `_rush_region_buf_alloc`, `_rush_region_reset`, `_rush_region_destroy` | region = 24 bytes { primary, used, extra } | serial arenas, 1 MiB primary slab (`region.inc:4`) | region in x19 for the allocators |
| `_rush_scoped_region_enter/leave` | | nested regions of a v1 task, thread keys | v1 only |
| `_rush_io_region`, `_reset`, `_rewind`, `_lease`, `_release`, `_used` | `int64_t(int64_t id)` | up to 2,047 numbered regions with leases | x19 |
| `_rush_io_mmap` / `_rush_io_map` | `Buf *(Str *path)` / `Buf *(fd, off, size)` | read-only / shared mapping | buf, x19 |

### 6.2 Threads, tasks, channels, events

| Symbol | C signature | What it does, speed | Class |
| --- | --- | --- | --- |
| `_rush_pool_submit` | `void(void (*fn)(void *), void *arg)` | Chase-Lev deques + shared queue, up to 128 workers, workers sleep | raw |
| `_rush_pool_help_one`, `_rush_set_threads`, `_rush_num_threads`, `_rush_worker_id`, `_rush_pool_shutdown` | | | raw |
| `_rush_deque_push/pop/steal` | `bool(Deque *, fn, arg)` / `bool(Deque *, Job *out)` | LSE atomics, 4,096 slots | raw |
| `_rush_par_range_exec` | `int64_t(group, chunk_fn, env, start, end, kind)` | splits a range; `par_sum` of 1 M: 0.00154 ms against 0.00317 ms sequential (R) | raw, group of 64 bytes |
| `_rush_group_init/begin/end/cancel/drain` | `void(Group *)` | structured concurrency | raw |
| `_rush_jit_spawn` / `_rush_jit_await` | `Task *(group, fn, a0..a3)` / `int64_t(Task *)` | task of 128 bytes; 21 ns for spawn + await (m) | raw, runs code of a v1 calling convention = AAPCS64 |
| `_rush_chan_create/send/recv/close/free`, `_ct` variants | `Chan *(size_t)`, `int64_t(Chan *, int64_t)`, `int64_t(Chan *, int64_t *out, int64_t block)` | Vyukov MPMC, int64 payload; 112 M messages/s 4P/4C (R) | raw |
| `_rush_mutex_alloc/lock/unlock` | value protected by the lock | | raw |
| `_rush_fiber_alloc/switch/park/yield/free`, `_rush_fiber_resume_job` | `void(Ctx *from, Ctx *to)` | 160 KiB fibers with guard page, pool of 64 | raw |
| `_rush_io_wait`, `_rush_io_sleep`, `_rush_io_net_read/write/accept/dial` | `int64_t(fd, events, timeout_ms)` ... | kqueue reactor; parks the fiber, blocks outside one | raw; the `net_` ones buf |

### 6.3 Bytes, hashes, files

| Symbol | C signature | Speed | Class |
| --- | --- | --- | --- |
| `_rush_crc32_hash` | `uint64_t(const char *, size_t)` | 10.7 GB/s at 64 KiB as `u8_hash` (m) | raw |
| `_rush_simd_skip_ws`, `_rush_simd_scan_ident` | `size_t(const char *src, size_t len, size_t pos)` | 16 bytes per step | raw |
| `_rush_lex` | `int(const char *, size_t, Tok **, size_t *)` | 0.50 GB/s, 32-byte tokens, malloc | raw, v1 token kinds |
| `_rush_asm_u8_crc32c`, `_crc32` | `int64_t(Buf *, off, len, seed)` | 10.7 GB/s (m), 9.74 GiB/s (R) | buf |
| `_rush_asm_u8_find_byte` | `int64_t(Buf *, start, end, byte)` | 63 GB/s (m) | buf |
| `_rush_asm_u8_find` | `int64_t(Buf *, start, end, Str *)` | 59 GB/s without a match (m) | buf, str |
| `_rush_asm_u8_eq`, `_str_eq`, `_u8_ht_lookup` | | | buf, str |
| `_rush_asm_buf_copy` / `_buf_fill_u8` | | 85 / 128 GB/s in cache (m) | buf |
| `_rush_asm_u8_write_str`, `_u8_write_int` | `int64_t(Buf *, off, value)` -> bytes | | buf |
| `_rush_io_format`, `_shortest`, `_parse` | float to and from text through libSystem `snprintf`, `strtod` | | buf |
| `_rush_io_mask64`, `_compact64`, `_rush_asm_buf_gather`, `_gather2`, `_f64_scatter_add`, `_f64_filter_gt`, `_u8_gram_add` | columnar kernels, checked spans | | buf |
| `_rush_io_open/read/write/pread/seek/stat/listdir/rename/unlink/mkdir`, `_rush_io_spawn/reap/run/poll/random` | | | str, buf |
| `_rush_write_buf/cstr/u64/i64/f64/hex32/json_str/terminal_text`, `_rush_read_file`, `_rush_read_stdin`, `_rush_now_ns` | | | raw |

`_rush_now_ns` and `clock_ns()` tick in microseconds; use `_rush_io_ticks` (cntvct) for short intervals.

### 6.4 Numbers

All `buf`, all check shapes and aliasing and return 1, or 0 for a refused call.

| Symbol | Arguments | One thread (m) |
| --- | --- | ---: |
| `_rush_asm_f32_matmul` | a, b, out, m, k, n | 31.4 GFLOP/s at 256 |
| `_rush_asm_f64_matmul` | a, b, out, rows, inner, cols | 28.7 GFLOP/s at 256 |
| `_rush_asm_f32_matvec` | w, x, out, rows, cols | 32.8 GFLOP/s at 2048 (65 GB/s of weights) |
| `_rush_asm_q8_0_matvec` / `_q4_0_matvec` | GGML blocks of 34 / 18 bytes, x, out, rows, cols | 33.3 / 29.3 GFLOP/s at 2048 |
| `_rush_asm_f32_dot` | a, b | 21.6 GFLOP/s at 2048 |
| `_rush_asm_f32_softmax` | x, out | 1.56 G elements/s, 4-wide `expf` macro `NEON_EXPF_4S` |
| `_rush_asm_f32_swiglu` | gate, up, out | 2.13 G elements/s |
| `_rush_asm_f32_rms_norm` | x, w, eps bits, out | 6.2 G elements/s |
| `_rush_asm_f32_axpy` | dst, x, alpha bits | 22.7 G elements/s |
| `_rush_asm_f32_rope` | x, heads, head_dim, pos, base bits, neox | 4.45 G elements/s |
| `_rush_simd_vec4_dot`, `_dot4`, `_dot_many`, `_add`, `_fma` | raw `double *` | 0.751 ns per dot (R) |
| `_rush_io_matvec8`, `_tile8`, `_tile8x4`, `_dot32`, `_doti8`, `_unit8`, `_pack_i8`, `_normalize32`, `_top64`, `_sparse_tile8` | embedding search, i8 with SDOT | not measured |

The f32 kernels are far from the machine: a 4.5 GHz core with four 128-bit FMA units peaks near 144 GFLOP/s, so matmul uses about a fifth. Signatures and tests are worth keeping, the inner loops are not the target to match. There is no `expf` symbol, no AMX/SME, no convolution, no f16 or bf16.

### 6.5 System and foreign libraries, all opened at first use, none linked

| File | Loads | Note |
| --- | --- | --- |
| `kernels/metal.S`, `metal_commands.inc` | `/usr/lib/libobjc.A.dylib`, Foundation, Metal | open, compile source, buffer, shared views (i64, f64, u8), run, async dispatch, wait; at most 2,048 handles, 31 bindings, 256 MiB per buffer, 1 GiB in total; x19 must be 0 |
| `kernels/ort.S` | `/opt/homebrew/lib/libonnxruntime.1.dylib` | API v24 slots, CPU, rank-2 int64 in, one f32 out; not usable without Homebrew |
| `net/tls.S`, `net/quic.S` | OpenSSL 3 from Homebrew (`/opt/homebrew/opt/openssl@3`, `/usr/local/...`) | not a system library |
| `net/aead.S` | libsodium from Homebrew | ChaCha20-Poly1305, 0.71 GB/s (m) |
| `net/digest.S` | CommonCrypto inside libSystem | SHA-256 2.97 GB/s (m), HMAC |
| `net/compression.S` | `/usr/lib/libz.1.dylib`; zstd from Homebrew | |
| `runtime/lazy_imports.S` | libSystem, 45 names | saves binding at start |

**There is no AES and no SHA code in v1** (no `aese`, no `sha256h` in `src`). A generation 2 without foreign code has to write TLS 1.3, AES-GCM and SHA itself or use Network.framework and Security.framework.

## 7. Code quality outside loops: five small functions

`W/five/five.r`, `five.rs`, `m5.py`, `tak.r`. Results equal in all builds. Per iteration, start-up subtracted. "no inline" = Rust with `#[inline(never)]` on the functions, which compares bodies only.

| Case | v1 insn / cycles | v1 + bodies | Rust -O | Rust, no inline | insn ratio to Rust -O |
| --- | ---: | ---: | ---: | ---: | ---: |
| call-heavy, `tak`, per call | 34.8 / 7.4 | 25.2 / 4.1 | 15.7 / 2.1 | | 2.2 |
| branchy, `classify` | 78.7 / 13.4 | 56.6 / 9.4 | 30.2 / 3.9 | 33.3 / 6.2 | 2.6 |
| struct-heavy, `advance` with V3 values | 515 / 98 | 376 / 74 | 17.0 / 12.1 | 103 / 21 | **30** |
| string-heavy, `message` | 1003 / 152 | 938 / 149 | 537 / 87 | 622 / 90 | 1.9 |
| hash map get | 111.9 / 17.8 | 101.8 / 15.4 | 20.8 / 4.5 | 53.1 / 11.9 | 5.4 |

* `fib` is not in the table on purpose: **v1 turns `f(n-a) + f(n-b)` recurrences into a closed form** (`src/compiler/recurrence.inc`), so `fib(30)` costs 0.0 instructions per call. Any "faster than Rust on fib" is that rule, not the call sequence.
* Struct values are the worst case. Every `V3 { }` is a heap object from the arena: one million `advance` calls left **123.6 MB** behind, Rust none. For 3D and tensors this is the first thing generation 2 must change: value structs in registers and in place.

## 8. Bugs and traps found on the way

1. **Miscompile in the loop backend of v1, unpatched, silent.** When a nest runs out of registers and the spilled value is read by one compare that is used as a value in one block and as a branch in another, the branch keeps reading the reload of the first block, which does not dominate it. `rush --io $W/t/lexwrap.r -- $W/small.mc 1 1` counts 790 tokens; the first pass alone (`W/v1io/build/loops-off/rush`), the fixed compiler and Rust count 688. `t/reduced_lex.r` cuts the function to 70 lines: 801 against 699. Cause: `.Lsp_block` in `src/compiler/ir/spill.inc` rewrites operand A or B of a compare that other blocks share. Fix, 60 lines, tested: `W/spillfix.patch` (every far reader gets its own copy of the compare first). `make test-loop-registers` (400 random programs, five registers) passes on the unpatched v1, so its fuzzer does not find it. It needs a nest of depth two or more and high pressure, which is what a big lexer or optimizer loop is. Check: `rush --disasm` says `keeps some values on the stack`.
2. SHA-256, AEAD, gzip, zstd, Metal, ONNX and TLS refuse to work in any program that has a task group (`cbnz x19` in those files), and a call of a parallel kernel anywhere in the program is enough to give it one. `W/t/sha1.r`: `io_sha256` returns 0; `t/sha2.r`, the same plus one `f32_matmul` at the end: it returns -22 and writes nothing.
3. Memory is never freed outside regions, and a request of 1 GiB returns an empty buffer.
4. `len` of literals and `u8_write_str` see raw bytes, there are no escapes.
5. `break`-heavy state machines hit 31 patches per loop.
6. The first compile error hides the rest, and all table overflows look like syntax errors.

## 9. Recommended path

1. Keep v1 frozen as the seed compiler, ARM64 only, with three small patches: `spillfix.patch` (needed), whole bodies through the SSA backend (`v1dev.patch`, optional, 1.4x to 1.7x fewer cycles), names in AOT output (28 lines, for lldb and Instruments). Use the limits patch only when a limit is hit.
2. Write the generation 2 compiler in the subset v1 and generation 2 share, or in v1 with constants as functions, `while` instead of `for`, functions under 200 lines, arenas of ints in `i64_buf`, an `assert` on every arena index, no struct allocated per node.
3. Runtime of the seed: about 100 lines of assembly (`jitrt.S`) plus the v1 runtime objects, which link without the compiler.
4. Stage 1 = built by v1, 1.7x to 3x slower than Rust would be, still several million lines per second. Stage 2 = generation 2 compiled by itself; from there v1 is not needed, and x86-64 comes from cross-compiling, not from the v1 x86-64 backend.
5. Compare stage 2 and stage 3 output byte for byte: with a seed that can miscompile silently this is the real test.
6. Write Mach-O directly: 80 of the 130 ms of today's AOT path is clang reading `.long` lines.

## 10. Files

| Path under `$S/work-engine` | What |
| --- | --- |
| `minic.r`, `minic_t.r`, `minic.rs`, `gen_src.py`, `big.mc`, `small.mc` | experiment 1 |
| `build.sh`, `buildx.sh`, `meas.sh`, `dis.py` | AOT build with v1, with v1dev, measuring, disassembly |
| `big/gen_big.py`, `big/copies.py`, `big/limits.py` | experiment 2 |
| `jit/jitrt.S`, `demo_a.r`, `demo_b.r`, `build_a.sh`, `minicc.r`, `cb.r`, `cb_rt.S`, `cost.r` | experiment 3 |
| `dbg/d_*.r`, `five/`, `kern/`, `t/` | experiments 5, 7, 6 and probes |
| `spillfix.patch`, `v1dev.patch`, `v1big.patch`, `v1io.patch` | changes, each against `$S/v1/src` |
| `v1dev`, `v1big`, `v1io`, `v1x` | clones built with them; `v1x` is the native x86-64 build |
