# The image writer: programs in memory and in files

An object of a back end (`compiler/obj.r`) becomes a program, either in the memory of the compiler or as a Mach-O file. Nothing of the
system's tools takes part: no assembler, no `ld`, no `codesign`. What is linked, the layout, the references and the tables for messages are the same
code for both ways, so a program behaves the same.

| file | |
| --- | --- |
| `compiler/image.r` | sections and pieces, what is reached, layout, references, information block; programs in memory |
| `compiler/macho.r` | object files, archives, libraries (read); programs and libraries (written) |
| `compiler/elf.r`, `compiler/elf_names.r` | the same for Linux on ARM64: ELF files; versions of the names of glibc |
| `compiler/pe.r`, `compiler/pe_names.r` | programs for Windows on x86-64: PE files; the functions of Windows and the libraries that export them |
| `compiler/tool_image.r`, `compiler/objtext.r` | a tool for tests without a back end |
| `compiler/tool_pe.r` | programs for Windows from the text form of the IR |
| `compiler/tool_rir.r` | a tool for tests with the back end and the runtime |
| `tools/sha256_arm64.S` | digests of pages with the SHA instructions |

## 1. Use

All state is in a `Link`; `link_new(h)` makes one, `link_reset(l)` empties it for the next program with other files and options. `l.bad != 0` means failure, `l.msg` says why; after the
first problem nothing else is reported (only missing symbols are listed together).

| | |
| --- | --- |
| `image_run(h, m, o, entry) -> Image` | loads and runs once; `m.bad`, `m.msg` tell why it could not be loaded |
| `image_file(h, m, o, runtime, entry, path) -> bool` | writes a program; `runtime` is an object file or an archive |
| `link_file(l, bytes, label, runtime)` | adds an object file or an archive; `runtime` = true lets the module win over symbols of the same name |
| `link_library(h, l, path)` | adds a library: a path, `Metal.framework`, `libz.dylib` or only `z`; symbols are bound to the first library that exports them, the system comes last |
| `link_write(h, l, m, o, entry, path)` | writes the program, or a library when `l.opts.dylib` |
| `link_make(h, l, m, o, entry, name)` | the same into `l.out` |
| `image_load(h, l, m, o, entry) -> Image` | puts it into memory; `entry` = name of a function `() -> i64`, -1 = none |
| `image_start(h, g) -> 0 or 1` | runs the entry as a task: 0 = finished, `g.value` is the result; 1 = a check failed |
| `image_message(h, g, b)`, `image_flush(h, g)` | text of the failure; writes what the runtime still holds of the output |
| `image_select(g, o, name)` | the function `image_start` runs from now on, for a file with many tests |
| `image_publish(l, g)` | images loaded later find the exported functions of this one |
| `image_unload(h, l, g)` | nobody may be running code of the image or call into it afterwards |

Options (`l.opts`): `dylib`; `names` = false leaves out the names of functions; `share`: a program exports the symbols of its object files; `install` = name of the library for
others (else the path it is written to); `rpaths`; `os`, `sdk` = versions.

An entry that is -1 with an empty module: `_main` of the object files starts the program, as in C.

## 2. What is linked

Files are divided into pieces, one per symbol, when they say `.subsections_via_symbols`. A piece stays when the entry, an exported symbol, an initialiser or another piece that stays refers to it. The assembler
resolves some references between local labels silently; pieces connected like that stay together (`obj_glue`), also where `ld -dead_strip` drops one of them.
Members of archives are read when somebody asks for a symbol they define.

A symbol nobody defines is looked for in the libraries: their own tables of exports are read from the process, no SDK is needed. For a program in memory the runtime comes first
(`rt_symbol`), then the libraries, then the system.

| segment | sections in order |
| --- | --- |
| code (`__TEXT`) | code, jumps to far symbols (`__stubs`), constants without addresses, information block, tables for exceptions |
| constants (`__DATA_CONST`) | addresses of symbols (`__got`), constants with addresses: read only as soon as they are filled in |
| data (`__DATA`) | data, thread variables, zeros; the zeros of the module come last, whatever their size is |

## 3. Files

arm64 macOS, position independent, chained fixups, exports as a tree, starts of functions, symbols, signature "linker-signed" (SHA-256 of each page). `codesign --verify --strict` accepts them, `strip`, `codesign -f` and
`install_name_tool` (32 free bytes behind the load commands, as `ld` leaves) work on them, `lldb`, `atos` and Instruments show the names of functions and callers. The same input gives the same bytes; the UUID is a digest of the contents. A file is written next to its destination, gets mode 755 and
takes the place of the old one in one step: a running program keeps its file.

Exceptions, thread variables, initialisers and Objective-C classes of object files work: the tests link C, C++, Objective-C and assembly and compare with the
linker of the system.

**Linux (`l.opts.linux = true` directly after `link_new`; the object says `o.linux`).** A position independent program for `/lib/ld-linux-aarch64.so.1`, segments aligned to 64 KiB, nothing that
can be written and executed, everything bound at the start and then read-only (RELRO), `DT_HASH`, a build id. Each name of glibc gets the version of its first appearance on ARM64 from `elf_names.r` (made by
`tools/glibc_names.rush` from glibc 2.28), and the library it stood in then, `libpthread.so.0` and `libdl.so.2` too: later versions of glibc keep these for old programs, so one file runs everywhere.
A section of an object file is a piece. Thread variables become offsets from the thread pointer in programs. Missing: priorities of `.init_array.N`, exceptions of C++, copy relocations, thread variables in memory images.

**Windows (`link_windows(l)` directly after `link_new`; the object says `o.x64` and `o.windows`; `pe_make(l, m, o, entry)` instead of `link_make`).** A position independent program for x86-64 with a list of the places that hold addresses, nothing that can be
written and executed. Object files are ELF, assembled for `x86_64-linux-gnu`. A name `__imp_NAME` that nobody defines is the cell with the address of `NAME`; the library comes from `pe_names.r`. Only object files may name functions of Windows: for the program itself such a name is missing. The image takes at most 0x77000000 bytes in memory, more Windows 11 does not start. Missing: libraries, programs in memory, names of functions for debuggers.

## 4. Memory

Code stands in memory the system calls `MAP_JIT`: a thread can write to it or execute it, never both. Constants are read only when the program starts, data can never be executed. A compiler that is
signed with a hardened runtime needs the entitlement `com.apple.security.cs.allow-jit`. Other threads run code of images without preparation.

The image is linked where it will run: `l.out` shows the memory itself (`host_window`), every byte is written once.

## 5. Files that are damaged or made to do harm

Every number read from a file is checked before it serves as a place or a count; the answer is an error with the name of the file. `tool_image.dbg fuzz` links damaged copies of object files, archives and
libraries for a file, a library and the memory. The initialisers of object files run when a program is loaded: whoever adds an object file trusts it as much as the program.

## 6. Costs

Apple M4 Max, compiled by the seed. 941 KB of code, 10,001 functions, 40,099 references, 40,000 rows of tables:

| | |
| --- | --- |
| load into memory | 0.72 to 0.74 ms (best of 60 in a process), 0.9 to 1.1 ms the first time in a process; 0.16 ms of it are page faults of `MAP_JIT` memory, 2.7 µs for each 16 KB |
| unload | 0.04 ms |
| make the file | 2.4 ms, write it 0.4 ms (2.1 MB) |
| a program of ten lines | load 9 µs, the first time 40 µs |
| start of a program | as long as the same program from clang (1.3 ms); the first start of any new file takes about 190 ms, because the system examines it, which a program in memory avoids |

Fewer references make loading faster: a back end can resolve calls to functions it has already written, and let the checks of a module share one jump to `rt_trapped`.

## 7. What is not there

x86-64 for macOS and Linux; `.tbd` files (a library must exist in the process or on the disk); re-exports of a library on the disk; debug information (DWARF) of object files; exceptions through functions that only DWARF describes; equal strings of several files are
kept several times; libraries an object file asks for by itself (`LC_LINKER_OPTION`) have to be named. Object files in a program in memory cannot have thread variables or Objective-C classes
(an error), and exceptions cannot pass through them.

## 8. Tests

`tests/image/run.rush` needs only the seed and clang, `tests/image/rir.rush` the back end and the runtime. Both run the tool the seed made and the one with bounds checks, and compare what they write byte by byte. Programs for Windows: docs/windows.md.
