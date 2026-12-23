# The command line and the steps of a compilation

Code: `compiler/rush.r`. The same functions serve the MCP server (`svc_*`, docs/agents.md).

## 1. Steps

```
files -> lex, parse -> collect -> check bodies -> effects, memory (flow) -> obligations -> lower -> optimise -> machine code -> run in memory | executable
            ^                          |
            └── certain repairs are applied to the text in memory, up to 8 rounds ──┘
```

- Library: `std/` lies inside of the executable (one read-only block with an index); `--std DIR` reads it from a folder. Its declarations are collected at every start; signatures and bodies are read when something reaches them, so a mistake in a module refuses only programs that use the part with the mistake. `tests/std.rush` (`rush check --library --all`) reads everything; `tests/std.txt` holds the owner of each module and how many mistakes it may still have.
- A repair changes text in memory only. All positions in messages are translated back to the text of the author (table of edits per file). `rush fix` and `rush fmt` write files.
- Only functions that something reaches are lowered: `main`, tests, benches, exported ones. An error in a function of the program is reported even when nobody calls it.
- After an error in one function the others are still checked; nothing runs.

## 2. Commands

| command | does |
| --- | --- |
| `rush FILE [args]`, `rush run FILE [args]` | compiles into memory and runs; statements at top level are the program when there is no `main` |
| `rush run -e 'code'`, `rush -` | code from the command line or standard input |
| `rush check [FILE]` | messages, copies, kept checks; `--json` |
| `rush build FILE [-o OUT]` | executable; `--lib` a library with the exported functions; `--release` is the default, `--debug` tests all clauses |
| `rush test [FILE] [name]`, `rush bench` | tests run in groups in child processes, a trap ends one test only |
| `rush fmt`, `rush fix` | canonical text; certain repairs |
| `rush prove [name]`, `rush asm [name]` | outcomes, machine code with source lines |
| `rush kernel FILE [name] --target metal\|cuda\|rir` | what the loops with `par(gpu)` become (`rush_kernel.r`): fields of the environment, checks that stay, text; `--all`: also the texts for unusual launches. Status 1 when a loop cannot run on a GPU |
| `rush mcp`, `rush mcp serve FILE` | server for agents; a program with `@tool` functions as a server |
| `rush search TEXT`, `rush explain CODE`, `rush docs NAME`, `rush card` | the same answers a model gets |
| `rush new NAME`, `rush audit` | a project; all `@trusted` places and effects of dependencies |

`--allow EFFECT[:WHAT]`, `--only-allow EFFECT[:WHAT]` (the same, and the program does not get what every program has, `fs.read:./`), `--deny`, `--threads N`, `--no-gpu`, `--time` (milliseconds of each step), `--allocs`, `--json`. Exit status: 0, 1 (errors of the program or of `main`), 2 (wrong use), 101 (trap).

## 3. Machines

ARM64: Apple M1 and later, Armv8.2 and later. x86-64: level v3 (AVX2, FMA, BMI2, LZCNT, MOVBE). The start routine of an executable and the compiler itself look at the processor once; an older one ends with status 1 and the text "this program needs a processor with AVX2 and FMA (x86-64-v3)".
Under Rosetta `cpuid` does not tell the truth: measured on macOS 27.3, it announces neither AVX nor AVX2, FMA, BMI or LZCNT (and no OSXSAVE, so `xgetbv` must not be used), but all of them run with the right results; the variable `ROSETTA_ADVERTISE_AVX=1` makes it announce them. So the test is: `cpuid` has v3, or `sysctl.proc_translated` is 1 and `kern.osproductversion` is 15 or later.

**Linux on ARM64**: `rush build --target linux-arm64 FILE` writes a program for it on macOS; `check` and `asm` know the target too, `std.target` names it. It needs glibc 2.17 or later, a processor of ARMv8.2 with dot
products and encryption (tested at the start, with a message), and Linux 5.3 for waiting for other programs. The compiler has the runtime for both systems inside (`build/runtime.a`, `build/runtime_linux.a`).

**Windows on x86-64**: `rush build --target windows-x86_64 FILE` writes `FILE.exe` for it, without a C library; `check` knows the target too, `asm` does not. `std.target` names `"windows"` and `"x86_64"`. The runtime for it is `runtime/x64`
(`build/runtime_windows.a`): output, texts, regions, failed checks and `attempt`, files, processes, tasks and locks. Network, the matrix product (`a @ b`), `sql`, `window` and the GPU are missing there: a program that reaches one of them is not linked, and the message names the
missing routines; `par(gpu)` runs on the processor. The compiler itself runs on Windows too and has this target there without being asked. What works, what is missing, tests: docs/windows.md.

## 4. Goals

A program of ten lines: under 10 ms from start to output with the whole library. A module of 10,000 lines: under 150 ms with optimiser, under 60 ms for `check`. The time of each step is part of the test suite (steps counted in instructions, not in seconds).

## Rights of a program that `rush` starts

`rush run` and `rush mcp serve` call `rt_rights_set(text, n)` once before any code of the program runs (docs/system.md section 3): one fact in each line, `home PATH`, `root PATH`, `conf PATH`, `allow RIGHT`, with real paths (`rt_real_path`) and rights in the normal form of `compiler/rights.r`. Cells and tests get `rt_channel(3)` instead.
An executable from `rush build` says `all` by itself.
