# Compile time: constants, tables, questions about types

Language side: spec/07-comptime-modules.md. Code: `compiler/consts.r` (evaluation, values as data), a part of the checker (`check_ty.r`: loops over fields) and of the lowering (unrolling).

## 1. What runs while compiling

| written | evaluated |
| --- | --- |
| `const NAME = e`, `static NAME = e`, lengths in types `[T; e]`, numbers of `@steps(e)` | always, on demand; a cycle is an error that shows it |
| a call of a function marked `@comptime` | always; its arguments must be constants (error with the argument that is not) |
| `if const e { … } else { … }`, `for f in fields_of<T>()`, `for v in variants_of<T>()` | the condition and the list, for each instance of a generic function |
| `assert P by exhaust` | all cases |
| `embed("file")`, `embed_text("file")` | the file belongs to the package; its name may not leave the folder. The worker asks the server for the bytes (docs/agents.md) |

Everything evaluated may call every function without effects. A trap is a compile error with the trace of the calls; the budget is counted in steps: one operation, one call, one instruction made by unrolling, or 16 bytes that are allocated, copied, filled or compared (the interpreter adds the length of a block when it enters it). All constants of a program together have one billion, those of a cell or `check` one hundred million; `@steps(n)` in the root package changes it for one constant.

## 2. Evaluation

`const_eval(mut f, d) -> int` (index of a value, or 0 after an error):

1. Lower `fn const$NAME() -> T { e }` and all functions it needs into a small module of its own, without the optimiser. Constants met on the way are evaluated first (state 1 = being evaluated: a cycle).
2. Run it in the interpreter (`interp.r`) with simulated memory. Allocation, checks, regions work as at run time.
3. Copy the result out of the simulated memory, guided by the layout of its type: a **blob** is `bytes, alignment, list of (offset, blob or function)`. Scalars are copied. An address (text, run, `List`, box, `Map`) becomes a blob of its own; equal blobs are stored once (table by content). Padding is zero, so equal values have equal bytes.
   `List` and `String` get capacity 0: their memory is read-only and belongs to nobody. A function value without captured variables becomes the address of its code.
4. The value goes into `f.cval` (type, blob). Results larger than 64 MiB are an error.

Use in the lowering: scalars and values of up to eight scalars become RIR constants; everything else is the address of read-only data (`static` region of the memory analysis: it lives longest, so it may be stored anywhere without a copy; a `mut` variable that begins with it is copied when it changes). `TABLE[3]` with a constant index is the number itself.

`static` values (`Mutex`, `Atomic`, `Once`, `Channel`) are evaluated in the same way and lie in writable data; a `Channel` or `Mutex` with a list inside starts with capacity 0 and takes memory at the first growth.

**Maps.** A constant map records its index mode and seed along with its marks. During constant evaluation it always uses probing with the deterministic seed, including for integer keys. This keeps the entry buffers compatible with the layout copied by `kv_map` in `consts_data.r`.

Runtime maps with integer keys can address a single slot directly while the keys occupy distinct slots. When all keys share a low field, the index can skip it. If that field later varies, it can be folded back above the varying high bits. The lower field can also change first. If earlier differences fit in fewer bits than a slot number, the first new high bit can occupy a separate position. The map checks the dense prefix before changing the shift. A collision that survives growth and these checks switches the table to probing with a fresh seed. For consecutive keys, the first word holds the starting key and the second the entry capacity. There are no slots to initialize. Subtract the starting key with wrapping arithmetic and check the result against the number of entries. A key outside the range can extend it by one or cause the map to build its index. A direct index with slots uses the two seed words for the entry capacity and the rule for choosing a slot. If only two keys collide in a dense index, one extra bit from their difference can distinguish them while preserving every old slot distinction. For a short interval of remainders, the high half of the second word can hold the original half-width of a split index. This boundary stays fixed during growth. Its slots can outnumber those entries. A copy retains the source layout and both words. The deletion flags use one byte per entry. A runtime map first allocates them when a removal leaves a hole. Removing the last entry of a direct table can simply shorten the used prefix. Clearing the map can retain this buffer. Only a table with holes needs to read it. When a direct index stays unchanged and the table owns its buffers in the current region, the map can compact plain entries in place. It moves survivors in order and updates each slot to its new entry number. A constant map always has room for all its flags.

When a machine integer map switches to probing, groups of eight tags precede the array of entry numbers. A tag of zero means free, one means deleted and 2 through 255 require a key comparison on a tag match. The multiplier is made odd whenever the seed changes.

## 3. Questions about types

`size_of<T>()`, `align_of<T>()`, `T.name`, `T.is_struct`, `T.is_enum`, `T.is_number`… are constants of the instance.

`fields_of<T>()` gives for a structure or tuple a list of descriptions. It exists only while compiling and is used in a `for` (unrolled: one copy of the body for each field) or with a constant index. A description `f` has

| member | |
| --- | --- |
| `f.name f.index f.doc` | text, number, first line of the documentation |
| `f.Type` | the type of the field; usable wherever a type is written |
| `f.has_default`, `f.default()` | the value written in the declaration |
| `f.get(x) -> f.Type`, `f.at(mut x) -> mut f.Type` | the field of a value, as a value or place |

Fields that are not `pub` are listed only for code of the same package; the library sees all fields of types that are declared neither in the library nor in a native package. `f.at(mut x)` does not exist for structures with an `invariant`; `Partial<T>.finish()` tests the invariant and gives `Err`.

`variants_of<T>()` does the same for enums: `v.name v.index v.doc`, `v.fields` (list of descriptions as above, `get` needs a value of this variant), `v.is(x) -> bool`, `v.partial()` (a `Partial<T>` for this variant: `set(f, value)`, `has(f)`, `finish()`; a function that does not know the number of fields cannot pass them as arguments).

Checking: the body of such a loop is checked once. `f.Type` is a type of its own that nobody knows; every trait bound asked of it is assumed and written down as a need of the function (like `Eq Ord Hash Show Copy` for type parameters). The need is tested for every field when a concrete type is put in; the message names field, type and trait:
"`Config.socket` cannot be read from JSON: `Socket` has no `ReadJson`".

Building a value field by field: `mut p = Partial<T>()`, `p.set(f, value)`, `p.has(f)`, `p.finish() -> T ! Missing` (takes defaults, names the field that is missing). `Partial<T>` is the memory of a `T` and one bit for each field: no allocation.

`f.attr("name")`, `v.attr("name")` and `T.attr("name")` give the text of `@name("…")` in front of the field, variant or type as `str?`; an attribute without a text gives an empty one. In front of a type only attributes with one text may be unknown to the compiler, so misspelled ones are still found.

`Partial<T>` lies in `std/core/partial.rush`; its layout (`push_partial` in lay.r) is the number of the variant, one bit for each part, then all parts of `T`, of an enum those of all variants. `set`, `has` and the two operations only the library may use (`p.part(f)`, `p.build()`, `v.build(p)`) are done by the lowering, because a description of a field is no value; `finish` is written in Rush.

**General implementations.** `impl<T> ReadJson for T { … }` with `if const T.is_struct { for f in fields_of<T>() … }` serves every type that has no implementation of its own: an implementation for a named type wins over the one for all types. Two implementations of the same rank for the same type stay an error.

With this the library writes JSON, CSV rows, command lines, tool schemas, table layouts, inputs of property tests and `print` without macros. `print` of any value is `Show`, whose general implementation is written this way in `std/core`.

## 4. Functions that run only while compiling

```rush
@comptime fn hex(text: str) -> Color { … panic("a color looks like #d9482b") … }       // Color.hex("#d9482b")
```

A wrong constant is a compile error at the place of the constant with the text of the panic. The library uses it for colors, regular expressions (`re("[a-z]+")` is a finished automaton in read-only data), dates, durations, addresses. The variant for texts that are known only at run time is `parse` and gives a result type.

## 4a. How it is built

`consts.r` holds the table (`f.va`: declaration, types, node, surroundings, state, blob) and the evaluator (`struct Eval`): a second lowering with one module that grows, and the interpreter. A walk that needs a value nobody has computed notes it in `want` and goes on; whoever began the walk throws it away, `kv_answer` computes, and the walk is repeated (`lower_first`, `lower_second`, `kv_build`). The list of what is being computed is a stack, so chains of constants need no recursion, and a constant that is already on it is a circle.
`consts_data.r` copies values out of the simulated memory: a small program for each type tells which bytes count, memory behind an address becomes a blob of its own, equal blobs exist once. `consts_say.r` has the messages (520 a check fails, 521 steps, 522 circle, 523 size, 524 argument of a `@comptime` function, 525 embedded file, 527 condition of `if const`). A computation that fails runs a second time without expanding functions, so that every call can be told.
`consts_expr.r`: conditions of `if const` and calls of `@comptime` functions. The row knows the types and the loop variables over fields around the expression. `consts_embed.r`: names of files; the program around the compiler defines `embed_open(mut f, p, name, mut to)`, which opens the file by the rules of the door.

`consts_proof.r` and `low_quant.r`: `assert P by exhaust` is a row whose function runs through the values of the leading `forall`s and gives those of the first case that fails (526); `forall` and `exists` elsewhere are loops of the lowering. Such an assertion is tried when a walk meets it, so not in a function that nobody calls.
Start values of `static` are rows like constants. The content of a `Mutex` or `Atomic` becomes a cell of its own that the program may write, never shared with an equal blob, for a layout with room for the runtime in front of the value 80 zero bytes further.

`consts_len.r`: a length that is more than arithmetic with numbers and constants, `[u8; twice(4)]` or `[int; N]` with `const N = TABLE.len()`, is noted while types are read, its type stays unknown and nobody reports it. After the check it is computed, and the front end reads everything again with a table of the values by their place in the sources (`lens_more`, `lens_front`; the program around the compiler repeats, as `rushc.r` does, and says so with `f.va.lenient = 1`). What has touched an unknown type while it was computed does not count and waits for a later round; when nothing can go on it is a circle (522). A program with such lengths is read twice, others pay nothing.

`consts_dyn.r`: a dyn value in a constant refers to its table by what the table was made for (type and trait, function, variant, closure that keeps no variable), and every module that uses the constant makes the table again. While something is computed the tables are data of the evaluation that may change, because later computations call more functions through them. A closure that uses variables around it has no such name: a `const` that holds one is computed anew where it is used, a `static` is refused (512).
Maps and sets keep the index created during evaluation. The evaluator's
`rt_random` returns the same byte sequence on every call, so compiling
the same input again preserves the seed. See “Maps” in section 2.

`std/target.rush`: `target.ARCH` and `target.OS` are ordinary constants whose texts the check replaces by those of the build (`f.va.target`, set by the driver before anything is read), so `if const` compiles one side and the other one leaves no name for the linker.

`decl_item.r`, `check_item.r`, `std/core/named.rush`: functions with a name as types. The type parameter F of an argument that names a function, and that stands nowhere else but in `Args<F>` and `F.Result`, becomes a K_ITEM (function, types); a value never has this type. `Args<scale>` is a structure that is declared when it is first named, with the parameters as fields; `ty_make` puts it into the place of `Args<F>` when F becomes known. `f(..a)` is `Named.apply(f, a)`, which `trait_call` answers with the function, so effects and instances go the way of every other call.
`mem.computing()` is true while compiling: the library has a plain way beside its kernels, which the interpreter cannot call.

`consts_kept.r`: the constants of the library are computed once, when the compiler is built: `tools/build_rush.sh` lets the finished program write them (`rush check --constants`), and links it again with them beside the text of the library (`tools/values.sh`). `kv_const` takes a value from there instead of running anything; with a library from a folder (`--std`), a module of the library that is worked on, or another target they are computed as always. Their bodies are checked in every case.

`check_test.r`: a test with inputs is written as `test_inputs(|(xs, n)| { … })` before its body is checked, `requires` as a `return Ok(false)` at its beginning; `std/core/inputs.rush` does the rest. Number and seed of the inputs are constants there whose numbers the driver replaces (`f.opt`).

Not there yet: a constant index into the list of fields.

## 5. Tests

`tests/consts/*.rush`: tables (CRC, sines, primes), nested lists and maps as constants, constants that use each other in any order, a cycle, traps with trace, budget, mutation of a copy of a constant, equality of `const` and run-time evaluation for 1,000 random expressions, loops over fields with nested generic structures, defaults, enums, a type without the needed trait.
