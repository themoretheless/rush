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
| `rush card [library \| grammar \| from LANGUAGE]` | bundled language card, library examples, grammar or migration guide for `rust python swift typescript cpp cuda metal` |
| `rush search TEXT [--json]`, `rush docs NAME [--json]` | find signatures by name, pasted call or type. `docs` requests documentation too |
| `rush explain E0308` | read the bundled explanation of a common diagnostic |
| `rush new NAME`, `rush audit` | a project; all `@trusted` places and effects of dependencies |

`--allow EFFECT[:WHAT]`, `--only-allow EFFECT[:WHAT]` (the same, and the program does not get what every program has, `fs.read:./`), `--deny`, `--threads N`, `--no-gpu`, `--time` (milliseconds of each step), `--allocs`, `--json`. Exit status: 0, 1 (errors of the program or of `main`), 2 (wrong use), 101 (trap).

### Looking up types

`rush docs nn.Layer` searches the current project as well as the library. For a library lookup in a large directory, use `rush mcp --no-project docs nn.Layer` or `rush mcp --no-project docs gguf.Network --json`. These commands return one answer and exit. Closing standard input after the last MCP request still allows the server to finish writing its replies.

### Running a program with test inputs

Place these flags before the file name. The [69-program run](../tests/llm_integration/verify_programs.py) uses them to exercise programs in their original form.

| Option | Behaviour |
| --- | --- |
| `run --entry NAME` or `build --entry NAME` | Select one top-level function with a body, no parameters, type parameters or preconditions. For example, `build --entry film tests/programs/2-game.rush` selects the off-screen renderer. |
| `run --replay-window` | Read a JSON object with the window `title` and a nonempty `frames` array of [input records](../std/window.rush) on stdin. A native window presents the images. Each line of stdout gives `frame`, the one-based index, width, height and the SHA-256 of the encoded PNG. Set `RUSH_WINDOW=hidden` on macOS to keep the window off the desktop. |
| `run --llm-loopback PORT` | Route the default `llm.remote` endpoints to `http://127.0.0.1:PORT/v1/` and omit provider credentials. Explicit URLs keep their normal behaviour. The program still needs the network right for that port. |
| `run --expect-http 'GET http://127.0.0.1:8080/path 404'` | Repeat once for every response in order. The in-process native driver checks the method, exact loopback URL and status, including missing or extra responses. It grants no network access. Without the option, an HTTP error still ends the ordinary client request with an error. |

### Checking a draft

`rush check --json -e 'fn twice(n: int) -> int { ?body }'` prints a diagnostic array and exits with status 1 for the missing expression. `rush explain E0350` shows a complete example. Use the full compiler for the bundled pages and tools.

```sh
rush search 'fs.readText(path)?'
rush search --json '{"query":"Map::get","scope":"std","limit":1}'
rush mcp --no-project check --json '{"code":"fn twice(n: int) -> int { ?body }"}'
rush mcp --no-project check --json '{"code":"fn twice(n: int) -> int { ?body }","tries":["n * 2","true"]}'
```

`rush mcp check --json` prints a tool result object. A successful tool call can report errors in the program, so inspect `ok`, `diags` and the individual `tries`. Supply a JSON object on standard input by omitting the argument after `--json`. Use `--no-project` after `mcp` to skip loading the current project and its grants. Omit the flag for drafts that refer to project definitions. These calls leave project files unchanged.

## 3. Machines

ARM64: Apple M1 and later, Armv8.2 and later. x86-64: level v3 (AVX2, FMA, BMI2, LZCNT, MOVBE). The start routine of an executable and the compiler itself look at the processor once; an older one ends with status 1 and the text "this program needs a processor with AVX2 and FMA (x86-64-v3)".
Under Rosetta `cpuid` does not tell the truth: measured on macOS 27.3, it announces neither AVX nor AVX2, FMA, BMI or LZCNT (and no OSXSAVE, so `xgetbv` must not be used), but all of them run with the right results; the variable `ROSETTA_ADVERTISE_AVX=1` makes it announce them. So the test is: `cpuid` has v3, or `sysctl.proc_translated` is 1 and `kern.osproductversion` is 15 or later.

**Linux on ARM64**: `rush build --target linux-arm64 FILE` writes a program for it on macOS; `check` and `asm` know the target too, `std.target` names it. It needs glibc 2.17 or later, a processor of ARMv8.2 with dot
products and encryption (tested at the start, with a message), and Linux 5.3 for waiting for other programs. The compiler has the runtime for both systems inside (`build/runtime.a`, `build/runtime_linux.a`).

**Windows on x86-64**: `rush build --target windows-x86_64 FILE` writes `FILE.exe` for it, without a C library; `check` knows the target too, `asm` does not. `std.target` names `"windows"` and `"x86_64"`. The runtime for it is `runtime/x64`
(`build/runtime_windows.a`): output, texts, regions, failed checks and `attempt`, files, processes, tasks and locks. Network, `sql`, `window` and the GPU are missing there: a program that reaches one of them is not linked, and the message names the
missing routines; `par(gpu)` runs on the processor. The compiler itself runs on Windows too and has this target there without being asked. What works, what is missing, tests: docs/windows.md.

## 4. Goals

A program of ten lines: under 10 ms from start to output with the whole library. A module of 10,000 lines: under 150 ms with optimiser, under 60 ms for `check`. The time of each step is part of the test suite (steps counted in instructions, not in seconds).

## Rights of a program that `rush` starts

`rush run` and `rush mcp serve` call `rt_rights_set(text, n)` once before any code of the program runs (docs/system.md section 3): one fact in each line, `home PATH`, `root PATH`, `conf PATH`, `allow RIGHT`, with real paths (`rt_real_path`) and rights in the normal form of `compiler/rights.r`. Cells and tests get `rt_channel(3)` instead.
An executable from `rush build` says `all` by itself.
