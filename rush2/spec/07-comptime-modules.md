# 7. Compile time, modules, tests

## 7.1 Running at compile time

`const NAME = expr` is evaluated while compiling; the expression may call every function without effects. Result values become read-only data. A trap at compile time is a compile error with its trace.
A step is one operation, one call, one instruction made by unrolling, or 16 bytes that are allocated, copied, filled or compared. All constants of a program together, `by exhaust` included, have one billion steps, those of a cell or of `check` one hundred million; `@steps(n)` in the root package
changes this for one constant. The optimiser evaluates a call with constant arguments early for at most 10,000 steps, otherwise the call stays.

A function marked `@comptime` runs only while compiling; its arguments must be constants: `Color.hex("#d9482b")`, `re("[a-z]+")`. A wrong constant is a compile error at its place.

Types can be asked: `size_of<T>()`, `T.name`, `T.qualified_name`, `T.is_struct`, `T.is_enum`, `T.attr("name") -> str?`, `fields_of<T>()`, `variants_of<T>()`. In `for f in fields_of<T>() { … }` the loop is unrolled while compiling; `f.name`, `f.index`, `f.doc` (several lines are joined by line ends, without the blank behind `///`), `f.Type`, `f.get(x)`, `f.at(mut x)`, `f.has_default`, `f.default()`, `f.attr("name") -> str?` (the text of an attribute `@name("…")` in front of it);

`T.name` gives a short type name. `T.qualified_name` includes the logical module path of named types, including those inside type arguments, arrays and tuples. A standard library type has a `std.` prefix, for example `std.nn.ReLU`. The name is independent of the absolute source directory. Renaming the defining module changes the qualified name. It identifies a type in a project, without identifying the version of its implementation.
`variants_of<T>()` has `v.name v.index v.doc v.fields v.attr(…) v.is(x) v.partial()`. `Partial<T>()` builds a structure field by field: `set(f, value)`, `has(f)`, `finish() -> T ! Error`, whose error names the first field that is missing and has no default; `v.partial()` does the same for a variant.
**Functions** can be asked too. For a function f with the type F, `Args<F>` is the structure made of its parameters, with their names, types, defaults and documentation; `F.name F.doc F.Result`; `f(..a)` calls f with the fields of `a: Args<F>`. Generic bodies are checked once for all types: where F is a type parameter its parameters have no names there, they are reached with `fields_of<Args<F>>()` and `Partial<Args<F>>()`, as the fields of a T are; `Args<scale>(x: 4)` is written where the function is known. So `tool(f)`, subcommands and `rush mcp serve` are ordinary functions of the library.
 `if const cond { … }` compiles only the chosen branch. JSON, command-line arguments, table layouts, tool schemas, property tests and `print` are ordinary
library functions made with this; there are no macros. Details: docs/consts.md.

`embed("file.bin")` gives `[u8]` of a file below the folder of its own package, `embed_text(…)` a `str`. The server opens it by the rules of the door (5.1): no link out of the folder, no name that begins with a dot, in a dependency only files that its hash in `rush.lock` covers, at most 64 MiB.

## 7.2 Modules and packages

A file is a module; its path is its name: `world/terrain.rush` is `world.terrain`. A single file without `rush.toml` sees the files beside it and below: only modules that it names are read, and mistakes in others do not stop it. A source file ends with `.rush` or `.r`; the language is the same. The main file decides: beside `main.r` the modules may have either ending, beside `main.rush` files with `.r` are no part of the program, because they may be of Rush 1 or of another language. A file with `.r` that is named runs in any case. Two files of one module (`geo.r` and `geo.rush`) are an error. Everything in a package sees everything else in it: own module directly, other modules as `terrain.area(m)` or `world.terrain.area(m)`.
**A bare name** is the first of these:

1. a variable, parameter or name from a pattern, the innermost block first; a new `let` hides what was there;
2. a type parameter or number parameter of the function or its `impl`;
3. a name with a capital letter: a variant of the enum that is wanted, also inside of `T?` and `T ! E`;
4. a declaration of its own module, `use … as` included. So a file may have its own `Color` or `max`, and no other file notices;
5. a declaration of another module of the package, or a name that is known everywhere (9.1). When there are two of them, that is an error with both spellings (`terrain.max`, `std.max`); `std.NAME` always means the library;
6. a module of the package, a dependency, a module of the library, in front of a dot. When a variable has the name of a module and no such member (`let json = json.parse(t)?` and later `json.stringify(x)`), the module is meant;
7. a variant: when only one enum of its own module has it, otherwise only one of the package, otherwise only one of the library. So `Left` is the one of the program although the library has `Key.Left`, and a new enum of the library breaks no program;
8. otherwise it is an error with the nearest names. The formatter completes nothing: a bare name stays as it is written.

A type is found by 2, 4, 5 and 6. All declarations of a module share one space of names, so a type and a function cannot have the same name. Nothing declared inside of a function body, a function included (1.3), is visible outside. `use world.terrain as wt` gives a short name. `pub` marks what other packages may use.
The library is always there: `json.parse`, `math.sin`, `fs.read_text`; its most used types and functions are known without a module name (list in 9.1).

`rush.toml`: `name`, `version`, `[deps] name = { git = "https://…", rev = "…" }` (also `ssh://`) or `{ path = "…" }`, `[effects]`, `[mcp]`: wishes, not rights (5.1). `rush.lock` holds hashes, effects and exported contracts of every dependency.
Only `rush deps` fetches; `check`, `run` and `test` never do. A package or a file cannot have the name of a module of the library (error with the name to choose); the root file of a program has no name as a module, so `json.rush` may be run and still use `json.parse`. Nothing of a package runs when it is fetched or built.

## 7.3 Tests

```rush
test "area of a unit circle" { assert (area(Circle(1.0)) - PI).abs() < 1e-6 }
test "sorting twice changes nothing" for xs: [int] { assert xs.sorted().sorted() == xs.sorted() }
bench "matmul 512" { A.matmul(B) }
```

- `assert a == b` prints both sides and the first difference. Property tests make 256 inputs from a fixed seed (`rush test --cases N --seed N`), shrink a failure and print it as code. `test "…" for a: u8, b: u8 requires a < b { … }` takes only inputs that fulfil the clause; when fewer than one of 40 do, the test fails and says so.
- Examples in documentation comments (three backquotes) are tests.
- `rush test` runs only what depends on changed definitions, unless `--all`.
- `bench` (`dev.bench` in a cell) reports time, instructions, cycles, memory and the change since the last time; runs that are stored are `[2]`.
- Tests, benches, fuzzing and the examples in comments run like cells: in the locked child, with the rights a cell has without a question, and they never ask. A test that needs more says so,
  `test "x" uses net("localhost", 8080) { … }`, and is reported as skipped, with the missing right, unless a person gives it: `rush test --allow net:localhost:8080`.

## 7.4 Foreign functions

```rush
@trusted("wrappers of the runtime, runtime/arm64/sys.S")
extern fn rt_open(path: Ptr<u8>, bytes: int, flags: int, mode: int) -> int uses fs.read, fs.write
```

- `extern fn` has no body; its name is the symbol, `@symbol("name")` gives another one. It is native code (5.1): only in the library and in accepted packages, in a file or on a declaration with `@trusted("reason")`. `uses` is required (`uses none` when it has no effect).
- Arguments and result are integers, floats, `Ptr<T>`; they follow the C convention of the machine. Functions with a variable number of arguments are called through a wrapper in assembly.
- What the function does with memory is stated by attributes: `@reads(p)`, `@writes(p)`, `@keeps(p)`; without them a pointer argument is taken as written and not kept.
- The library uses only functions of its own runtime, which gives errors as negative numbers of the system. Frameworks (Metal, network) are opened at run time, so a program depends on nothing but the system library.

## 7.5 Limits

The compiler ends on every input. Every limit is a count, so the answer is the same on every machine. Whoever reaches one gets an error that names the limit and the place.

| amount | limit |
| --- | --- |
| text of a cell / of a file; length of a name / digits of a number | 256 KiB / 16 MiB; 255 bytes / 1,000 |
| depth of the tree: brackets, operators, `else if`, types, patterns, comments | 900, counted while the tree is built |
| size of a type; numbers and addresses in one type; depth of type arguments | 1 GiB; 65,536; 32 |
| instances of a program; instructions made by expansion in one function | 100,000; 50,000, then calls stay calls |
| search for an `impl`; cases of a `match` | depth 32; 100,000 steps, then `_` is demanded |
| events of the memory analysis | 60,000, then everything is copied |
| prover | 2,000 pairs for a goal; 200 for each instruction of the function, at least 20,000 |
| constants | steps as in 7.1; 512 MiB while they run, 64 MiB for one result |
| messages; rounds of repairs | 10 shown, 1,000 collected, 500 characters each; 8 |

Inference never tries alternatives; every expression gets its type once (2.6).
