# Programs for Windows

A Rush 2 program becomes one `.exe` for Windows on x86-64: no C library, no other files, nothing to install. It needs a processor of
level x86-64-v3 (2013 and later; an older one gets a message and status 134) and was tested on Windows 11 only.

The compiler runs there too: `rush.exe` is written in Rush 2 and compiled by itself. `rush FILE`, `check`, `test`, `build`, `fmt`, `fix` work as elsewhere. On another system `rush build --target windows-x86_64 FILE` makes
the program; this way round has not been tried.

## 1. Parts

| part | files | text |
| --- | --- | --- |
| front end | as everywhere; `rushc -x -w` | `std.target` names `x86_64`, `windows` |
| machine code | `compiler/x64*.r` | docs/x64.md |
| image | `compiler/pe.r`, functions of Windows and their libraries: `compiler/pe_names.r` | docs/image.md, section 3 |
| runtime | `runtime/x64`, records shared with ARM64: `runtime/layout.inc` | docs/runtime.md, at the end |

- `runtime/x64` is assembled as ELF (`clang --target=x86_64-linux-gnu`) and packed into `build/runtime_windows.a`; `tools/inside.S` puts it into the compiler. `pe.r` reads these objects and
  writes the program; no linker takes part.
- Compiled code and the runtime use one convention on all systems. Only `windows.S` and `windows_*.S` call Windows, through the table of imports: `KERNEL32.dll`, `api-ms-win-core-synch-l1-2-0.dll` and `bcryptprimitives.dll` in a small program.
- The entry of the image aligns the stack and calls `rt_start(information block, entry)`.
- `tool_pe OUT.exe raw|0|1 FILE.rir build/runtime_windows.a` (`make pe`) makes a program from the text form of the IR.
- Files: `windows_files.S`, `windows_door.S` (paths that are compared with the rights). Processes: `windows_proc.S`. Waiting for several of them: `windows_wait.S`. Threads: `windows_threads.S`; the scheduler above it is `pool.S`, `scope.S`,
  `task.S`, `lock.S`, `ring.S`, `par.S`, `stall.S`.

### TCP for training workers

`runtime/x64/windows_net.S` implements nonblocking TCP streams for numeric IPv4 and IPv6 endpoints and `localhost`. The usual `net` and `listen` rights apply. Winsock handles carry bit 61 and go through [closesocket](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-closesocket). Each listener or stream keeps one [Winsock reference](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsastartup). The wait loop in `windows_wait.S` uses [select](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-select) and checks `SO_ERROR` after a pending connection. A listener requests [exclusive use of its address](https://learn.microsoft.com/en-us/windows/win32/winsock/using-so-reuseaddr-and-so-exclusiveaddruse).

[The TCP test](../tests/windows/tcp.rush) covers the listener, data in both directions, EOF, timeouts, a refused connection and permission checks. [The training launcher test](../tests/llm_ranks.rush) requires a fresh `RUSH_DDP_KEY` in the environment. The new TCP and training paths were tested with x86-64 executables under Wine. Native Windows hardware remains unverified for these paths.

### The compiler on Windows

`build/rush.exe tools/make.rush`, with `--allow fs.read --allow fs.write --allow proc --allow env`, makes a new `build/rush.exe` from the sources in about 50 s. It needs clang and llvm-ar (`CLANG`, `AR`, or LLVM in its usual folder) for the runtime, 7 GB of memory, and a
`rush.exe` that is there already (`RUSH_BIN`). The first one has to come from outside: the seed runs on macOS only. From there `tools/make.rush self FOLDER` and `rush build --target windows-x86_64 --std FOLDER/std FOLDER/c` should make it.

- `rush FILE` writes the program as `program.exe` into a private folder below the one for temporary files, starts it and removes it (`compiler/rush_windows.r`). A compiler that is ended by force leaves the folder behind. `rush test` makes one program for each test.
- `par(gpu)` runs on the processor.
- Not there: `rush mcp`, `rush asm` for Windows, `--sandbox` (it says so and does not start the program).

## 2. What works

Integers with all checks, floats, texts, lists, maps and the other collections, structures, closures, traits, `std.math`, formatting, `print` and `eprint`, `attempt`, clocks, random numbers, `env`, `exit`; files, folders, `fs.mmap`, `term.lines`;
other programs with pipes, time limits and `kill`; rights; tasks, scopes, `par`, channels, `Mutex`, `RwLock`, `Once`, `log`. A failed check gives its message with the place, the
operands and the callers, and status 101; so do an exhausted stack and exhausted memory. Text goes to a console as UTF-16, to files and pipes as UTF-8.

Status: 0 to 255, higher bits are cut as on the other systems. 1: `main` gave an error, or the output could not be written. 141: nobody reads the output any more. After a fault of the machine the code of Windows, such as `0xC0000005`.

What differs from the other systems:

- Paths are given and shown with `/`, a drive as `C:/a`; `\` is understood in the arguments of `rush`. A `:` behind anything but the letter of a drive is refused with `BadName`: Windows would open a hidden stream of the file.
- `fs.mmap` reads the whole file, because the disk makes no copies that share their blocks, and says so once.
- `proc.run` starts `.exe` and `.com`, never a script: `cmd /c` is written out. Arguments arrive as they were written, unless the program takes its line apart by rules of its own, as `cmd` and the tools of MSYS do.
- At most 900 threads beside the first one (elsewhere 1024), and each one takes its whole stack of 8 MB from the memory that Windows promises: 600 sleeping tasks need 5.3 GB of it.

## 3. What is missing

Calls with no runtime implementation are rejected at link time. A TCP connection to a host requiring DNS and a request for TLS via `net.connect` return `Unsupported` on Windows.

- DNS, UDP, Unix domain sockets, `http` (including `rt_head_fields`) and TLS
- `sql`, `window`, the graphics card
- calls of C functions from IR written by hand (`sin`, `exp` ...); only `memmove`, `memset`, `fmod`, `fmodf` are there

Not made either: libraries (`.dll`), running in memory, names of functions for debuggers.

Known faults of messages:

- At level 1 a check of an index in a counted loop is made in front of the loop for the first and the last round. When it fails, the message names the last round, not the first one that is wrong, and it comes before other failures of earlier rounds.
  docs/ir.md, section 3, allows this; spec 4.3 promises the exact round. All systems have it.
- `x * x` that overflows shows no operands. `-(lowest number)` shows the number next to it behind the optimiser.
- `expect("text")` that `attempt` catches says only that there is no value; the text stands in the line of the source.

## 4. Tests

- `tests/windows/run.rush [NAME...]` builds the programs of `tests/windows`, runs them on Windows and compares output, error output and status with the comments at their top. `--exe DIR` takes programs that are built already; elsewhere they are only built, or started
  with `--with wine`.
- `tests/lang/run.rush` with `--cmd 'build/rush.exe {}' --test-cmd 'build/rush.exe test {}' --check-cmd 'build/rush.exe check --copies {}' --fmt-cmd 'build/rush.exe fix --show {}'`.

On Windows 11, with a `rush.exe` that compiled itself:

| what | result |
| --- | --- |
| a compiler made by this one | the same, byte for byte |
| `tests/windows` | 57 of 57 at level 1 |
| `tests/lang` | 1117 of 1150; 2 where the specification is open |
| `rush test` of every module of the library | all but `http`, `http/wire` |
| `tests/core` | as expected, 49 with the same text; 4 end with a failed check that is meant, or with `exit` |
| `tests/rir` against the interpreter, by the back end alone | 487 of 488 at raw, 0 and 1; `call_math` calls functions of C |
| the 12 programs with tasks, 400 runs each at levels 0 and 1 | all right |

The 31 of `tests/lang`:

- 9 need the network, and `gpu/rounds_that_do_not_end` expects the limit of a graphics card.
- 2 are about `echo`, for which Windows has no program; the one of Git was found, which expands `*` itself.
- 19 look independent of Windows, but only two were compared with a front end built another way (`foreign/character_tests`, `contracts/decreases_of_a_recursion`): repairs to a spelling the compiler does not write (`foreign`, `lexical/type_name_small`), notes that
  do not come (N1, N2, N3), packages with dependencies, and `decreases` of a recursion, which is not tested at run time; at level 1 that recursion becomes a loop without an end.

Not tested: `make pe` and `make bootstrap`; the changed `tools/make.rush` on macOS; other versions of Windows; a processor below v3; typing at a console; a full disk; paths on other machines (`//machine/share`); more than 64 processors.

## 5. Numbers

Level 1, Windows 11, one machine:

| program | bytes |
| --- | --- |
| nothing at all | 22016 |
| hello world | 30208 |
| primes with a list | 31744 |
| fizzbuzz with formatting | 33792 |
| words counted with a map | 43520 |

The other three were measured before tasks and files came. Starting, running and ending a small one takes 5.5 ms (median of 100, seen from Python); `rush FILE` for hello world 72 ms, `rush check` 29 ms. An image takes at most 1904 MiB of memory, code and zeros included.
