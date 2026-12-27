# The front end: from text to RIR

Contract between the parts of the front end. The language is defined in `spec/` (files 00..09); tables are defined in
`compiler/ast.r`, `compiler/types.r`, `compiler/prog.r`. Everything is written in the subset described at the top of
`compiler/base.r`. One `Front` holds all tables and is passed as `mut f: Front`.

## 1. Passes and files

| file | entry points | does |
| --- | --- | --- |
| `lex.r` | `file_add(mut f, name: int, text: Bytes) -> int`, `lex_file(mut f, file: int)` | tokens, comments, literals; f-strings become tokens of their parts |
| `parse.r` `parse_item.r` `parse_stmt.r` `parse_expr.r` `parse_type.r` `foreign.r` `foreign_expr.r` `foreign_text.r` `foreign_item.r` `words.r` | `parser_new(mut f) -> Parser`, `parse_file(mut f, mut p, file: int) -> int`, `parse_cell(mut f, mut p, file: int) -> int` | tree, error recovery, foreign spellings (1.1) |
| `treetext.r` `asttest.r` | `tree_file(f, list, mut t: Tree)`; `asttest FILE tree` | the tree as text, for tests |
| `format.r` `format_*.r` | `format_file(mut f, list, file, mut o) -> bool`, `format_node(mut f, n, mut o) -> bool` | canonical text; `list` is what `parse_file` gave; formatting twice changes nothing; no comment is lost; false and the source as it is when the file has errors of syntax |
| `diag.r` | `say_type(mut f, ty)`, `diags_text(mut f, mut o)`, `diags_colour(mut f, mut o)`, `diags_json(mut f, mut o)`, `fixes_apply(mut f, file, only_safe, mut o) -> int` | messages and repairs (1.2) |
| `decl.r` | `collect(mut f)`, `sig(mut f, d)`, `type_node(mut f, n, d) -> ty`, `name_find(mut f, mod, name, at) -> ref` | modules, declarations, signatures on demand (state 0 → 1 → 2; meeting state 1 again is a cycle) |
| `infer.r` | `unify(mut f, a, b) -> bool`, `impl_find(mut f, trait, self) -> impl`, `method_find(mut f, self, name, mut out: Ints) -> int`, `bound_ok(mut f, ty, trait) -> bool` | equality of types, search of implementations |
| `check.r` `check_call.r` `check_pat.r` | `check_body(mut f, d)`, `check_expr(mut f, mut c: Check, n, want) -> ty` | types of all nodes, resolution, conversions |
| `secret.r` | `secret_check(mut f)` | nothing whose time shows depends on a secret (9.3): runs behind the checker when there is no mistake |
| `flow.r` | `flow_group(mut f, …)` | places, homes, copies, summaries, effects (spec 03, 05) |
| `prove.r` `oblig.r` | `prove_body(mut f, d)` | obligations and their outcomes |
| `lower*.r` | `lower_program(mut f, roots, mut m: Mod)` | RIR of every function instance that is needed |
| `consts.r` | `const_eval(mut f, d)` | constants: lower, interpret (`interp.r`), keep the bytes |
| `msl.r` | `msl_kernel(mut f, …, mut o: Bytes)` | Metal text of a `par(gpu)` body |
| `rush.r` | `main` | command line |

Work on demand: signatures when something refers to them, bodies of the package always, bodies of the library only when they are reachable from
something that is compiled. The library is ordinary source in `std/`, read at each start, so lexer and parser must stay above ten million
bytes per second.

### 1.1 The parser

```rush
mut f = front_new()
mut x = lexer_new(f)
mut p = parser_new(f)                 // directly after lexer_new: both give fixed numbers to names
let file = file_add(f, name, text)    // all files of a package first, then lex_file for all of them
lex_file(f, x, file)
let list = parse_file(f, p, file)     // list (f.ast) of declarations
```

- The files of a package go through the lexer before the first one is parsed: a name that is declared anywhere in it is never taken for a spelling of another language. `p.own` is the first file of the package; the files before it are the library.
- `uses fs.read("data/")` in the first line of a file is a `D_CLAUSE` (`CL_USES`) in front of the declarations.
- Statements outside of functions become the body of a function `main` with the flag `RF_SCRIPT`; its last expression is the value of a cell. In a cell that declares `main` itself the function is called `cell`.
- Declarations inside of functions stand in the list too, behind the others.
- Words of the language that are ordinary names elsewhere have fixed numbers `NM_…` (`words.r`): `NM_SELF`, `NM_RESULT`, `NM_SOME`, `NM_INT` …
- Every node covers exactly its text. An expression in parentheses has no node; its parent begins before it.
- `p.open = 1`: the text may stop anywhere; what is missing becomes `N_HOLE` and is no error.
- After a syntax error the tree holds `N_ERROR`, `Y_ANY` or `P_WILD` at the place; the message is given already and nothing else should be said about these nodes.
- The tree is at most about 900 nodes high, so a pass may call itself for the children of a node.
- `.circle(2.0)` is `N_FIELD` with a = 0, in patterns as well: a variant of the enum that is wanted.
- `sum[k in 0..n](e)` is `N_REDUCE` for the names of 06 §6.4 whenever the form fits. The parser does not know variables: a variable with such a name is left to the checker.
- `strict for`: `L_PAR` = `L_STRICT()`.
- Spellings of other languages: `foreign.r` (state, notes with repairs, statements, loops), `foreign_expr.r`, `foreign_text.r` (macros, formats), `foreign_item.r` (declarations, types, patterns). Codes N503 to N560, each with one certain repair, often with several places (`ed`, `ed_node`, `foreign_tell`). The driver writes them and parses again before anything is checked: the tree of a text with such notes is only good enough to go on reading. The parser rewrites forms; names (`HashMap`, `.append`) belong to the checker.
- Marks for the checker: `L_PAIR` in the record of a loop (`for a, b in e`); `N_CALL` with c = 2 (`x as u8`: `u8(x)`, `u8.wrapping(x)` or `u8.saturating(x)`, by the type of x).
- `a // b`, a comment behind a value that is nothing but a number or a name with a value above: the parser refuses it (E0148) with both divisions as repairs.

### 1.2 Messages

- `d = err(f, code, at, to)` begins one, `say…` write its text, `why(f, d, at)` a reason with its place, `fix(f, d, at, to, safe)` a repair whose text follows, `fix_title(f)` the words that describe the repair written before. `fix_also(f, at, to)` after `fix` + text: a further place that the same repair changes, with its own text, in the order of the source; all places are written, or none. Codes below 1000 are errors.
- `f.dg.want.d[d]`, `f.dg.got.d[d]`: types; the printer writes them itself, with their files when both have the same text. A reason that begins with `near: ` is a relative (a signature).
- `f.dg.xnode.d[x] = n`: the repair writes the canonical text of node `n` instead of a text.
- A repair is a complete edit of the source. `safe` = 1 only when it cannot change the meaning of a correct program and nothing else could be meant; a message with exactly one such repair is repaired by the driver in memory.
- `fixes_apply` writes the outer one of two overlapping repairs, the driver parses the new text and asks again. `f.dg.edits` holds what was replaced; `place_before(edits, at)` leads from the new text back to the older one.
- Printed repairs are numbered `F1`, `F2` … over the whole answer; `f.dg.shown` holds them. `fixes_take(mut f, file, picks, mut o)` writes those with the numbers in `picks`. The driver tries every repair on a copy and says what is left: `fix_then(f, x)` + text.
- `type_text(mut f, ty, mut o)` and `shown(mut o, d, at, to, most, lines)` for other output: everything that comes from a source goes through `shown`, which makes control characters and signs that change the direction visible.

## 2. Tokens

`tk` kind, `ts te` range in `src.text`, `tv` value, `tnl` 1 if a line end stands before it. Kinds: `TK_END 0`, `TK_NAME 1` (tv = name), `TK_INT 2` (tv = value), `TK_FLOAT 3` (tv = bits of the f64),
`TK_CHAR 4`, `TK_STR 5` (tv = start in lits; the length is the next number of `lits`' index list, see `lit_new`), `TK_BYTES 6`, `TK_FOPEN 7` (f" begins), `TK_FTEXT 8` (literal part), `TK_FEXPR 9` ({), `TK_FSPEC 10` (: and the text of the format),
`TK_FEND 11` (}), `TK_FCLOSE 12`, `TK_DOC 13`, `TK_KEY 14..63` (hard keywords, one kind each), punctuation from 64 on (one kind for each operator of the grammar, longest match). Contextual words are `TK_NAME`; the parser compares with
names interned at the start in a fixed order (`NM_USES`…).

## 3. The checker

**Names** (`compiler/decl.r`, spec 7.2). `name_find` looks in this order: declarations of the own module; declarations of the other modules of the package together with the names that are known everywhere, where two hits are E0203 with both spellings; built-in types; modules; variants (the only one of the own module, then of the package, then of the library).
- Known everywhere: `pub` names of the modules in `std/core`, and what has `@prelude`. Not those of `mem`, `decimal` and `unicode`, which are written `mem.alloc`. A helper type of the core is not `pub`, otherwise it takes its name away from programs with several modules.
- Inside of the library a name known everywhere goes first, then the module in the same folder. A name with several meanings in front of a dot is the module.
- `@alias("other")` at functions, types, parts of structures and parameters: the other name is reported once, with a certain repair, and the check goes on as if the real name stood there.
- `mut c` in the head of a loop, alone or in front of a chain, asks the container for `iter_mut()` (conversion `PLACES`, docs/checked.md). It gives a `Seq` or `Iter` whose elements are of type `mut T`, or tuples with such a part. A container that wants to be changed in a loop needs this function and nothing else.

- Direction: `check_expr(f, c, n, want)` gets the wanted type (0 = none) and returns the type of the node before conversion; `coerce(f, c, n, have, want)` appends to `cv` and reports `E0308` when nothing fits. The order of conversions is in spec 02.
- Unknowns: constants get `VC_INT`, `VC_FLOAT`, empty containers `VC_ANY`. At the end of a body all types are completed (`ty_full`), constants default to `int` and `f64`, everything still unknown is `E0320`.
- Generic code is checked once: `K_PAR` types unify only with themselves, their methods come from their bounds. Type arguments of a call are written into `xt` (list in `f.ty`): first those of the impl, then those of the function.
- A trait method called on a `K_PAR` or found through a trait keeps `rf` = the function of the trait; the lowering finds the implementation for the concrete type with `impl_find`.
- Traits with parameters (`Seq<T>`, `Iter<T>`, `Mul<B>`): when exactly one impl fits the known part, its parameters become known.
- **A call**, in this order: (a) the function is found by its name; (b) each type parameter becomes an unknown part, except those that are written; (c) the receiver, then arguments by position, then by name; what is missing has a default; (d) all arguments that are no closures, from left to right, each with the type of its parameter as far as it is known;
  parameters that are one type parameter alone are looked at together (common type, spec 2.6); (e) if parts are still unknown and a type is wanted from the call, the type of the result fills them where it fits; (f) the closures, from left to right: their parameters have the types known by now, their results fill in the rest;
  (g) a bound with arguments (`S: Seq<T>`) fills T as soon as S is known (spec 2.4); (h) a type parameter that is still unknown takes its default; (i) the result is converted.
- The wanted type goes down into parentheses, the last expression of a block, all arms, `Some Ok Err`, the parts of literals, tuples, structures and variants, the body of a closure, the right side of `??`, and into an operation on constants. Then the value is converted.
- Two kinds of unknown parts exist: *anything* (elements of an empty container, the value of `None`, an unknown type argument) and *some float* (spec 2.6, rule 3). A part is filled in once, by the first line that says it. At the end of the body *some float* becomes `f64`; every other unknown part is an error at the declaration that made it. No integer constant is open longer than its statement.
- A closure without a wanted type (`let f = |x| x + k`) is read at its first use, with the types that this use gives and the names that are visible where it stands. One that is never used is not read: note.
- A circle of constants or statics that need each other is an error that shows it.
- Local functions, closures and variables get numbers in `f.lo`. `rf` of a name is `RK_LOCAL + number`.
- What the checker leaves in the tree is described node by node in `docs/checked.md`. `cv` holds up to four conversions and, in its upper 32 bits, the type after them.
- Nothing in the checker knows the names `List`, `Map`… except through `f.lang`, the table of language items (`LANG_LIST`, `LANG_STRING`, `LANG_MAP`, `LANG_OPTION`, `LANG_RESULT`, `LANG_RANGE`, `LANG_SEQ`, `LANG_ITER`, `LANG_EQ`, `LANG_ORD`, `LANG_ADD`…),
  filled from the attribute `@lang("list")` in the library.

## 4. Raw memory in trusted modules

`Ptr<T>` is an address. Operations of the compiler (`RK_BUILTIN`): `p.load(i)`, `p.store(i, v)`, `p.at(i) -> mut T` (place), `p.add(n)`, `Ptr.of(mut place)`, `mem.alloc<T>(r: Region, n) -> Ptr<T>`, `mem.copy(to, from, n)`, `mem.move(to, from, n)`, `mem.fill(p, byte, n)`, `mem.give(r, p, n)` (memory goes back to the region),
`region_of(place) -> Region` (home of the place, spec 03), `mem.owned<T>() -> bool` (T has owned parts), `mem.cells<T>(n)` (n values of T are made next; the cells of atomic numbers lie side by side), `T.copy_to(x, r) -> T` (deep copy), `T.give(x, r)`. The containers of the library are written with them. For the memory analysis a `Ptr` inside a structure belongs to the place that holds
the structure: `self.ptr.store(i, v)` writes `self[*]` and keeps v there, `self.ptr.load(i)` is an alias of `self[*]`. An append is a change like every other (spec 3.4); what the solver may still keep, it sees from `mt_append` in the trace, so there is no attribute for it.

## 5. The lowering

One recursive walk over the checked tree with a current block. It is a partial evaluator: whatever is known while compiling stays out of the code.

**Layout.** `lay(ty)` for a concrete type: size, alignment, list of scalars (offset, memory format, RIR type), number of integer and float scalars. Structure = scalars of its fields. Enum = tag plus one set of scalars shared by the variants, position by position within each class (integer, f32, f64, vector). `T?` of views, owned containers and boxes: no
tag, first scalar 0 = `None`. A type with more than 16 scalars or with an in-place array is a memory type: its value is the address of a slot.

**Values.** `vals` table: a value is a type and a run of parts; a part is an RIR value, or a negative number naming a compile-time thing (closure, function, type, region choice). Structures that contain closures therefore exist only while compiling, which is how chains of `map` and `filter` cost nothing.

**Variables.** `cur[]` holds the present part values of every local variable. Assignments go through `cur_set`, which writes a journal while a branch is open; joins look only at journal entries. A variable lives in memory only when its type is a memory type or its address is needed by a call that is not expanded.
Loop headers get phis for the variables that the body may assign (walk over the body, including closures reachable from the environment); useless phis are removed when the loop is closed.

**Joins.** `if`, `match`, `break v`, `return` inside an expanded function, `?`, `??` all use one object: a block to be, with recorded edges (block, journal, value parts). When the consumer of an expanded call is a `match`, `if let`, `while let`, `for`, `?` or `??`, the join is split by variant: an edge whose tag is known goes directly to the arm. So
`while let Some(x) = it.next()` compiles to the plain loop.

**Calls.** Expanded in place when an argument contains a closure, when the function is `@inline`, or when its body is small (up to 40 nodes) and the depth is below 24 and it is not already on the stack of expansions; otherwise an instance (function, concrete type arguments) with a name `module.name$7`. Parameters: up to four scalars in registers, larger types by address of
memory that nobody changes; `mut` parameters by address (for scalar types up to four parts: in and out by value). Results: up to eight parts in registers, otherwise the caller passes an address. Hidden last parameter: the region `D` when the summary says `fresh`.

**Regions.** `flow.r` tells the home of every allocation: `D`, `P_i` (read from the container), `F`, loop, task. `F` is a slot of 48 bytes, cleared at the entry, freed at every return; an expanded function uses the region of the function it is expanded into. A loop region is reset at the end of each round only if something was allocated (inline test).

**Checks.** One function `check(kind, node, cond)`: proved → nothing (or `assume` for the optimiser), otherwise the RIR check with a site (kind, position, text of the expression, names of operands).

**Iteration.** `for p in e`: `Range` → counted loop; `Seq` → counted loop over `len()` with `at(i)` expanded and its `requires 0 <= i < len` known; `Iter` → loop over `next()` with split join. The loop variable of a counted loop gets no overflow check.

**Lanes.** Float reductions over a `Seq` try vector mode first: the same walk runs with values that stand for 32 lanes (8 registers of 4 f32, 16 of 2 f64). Arithmetic, comparisons, `if` on plain values (both sides evaluated, then selected), conversions, loads at `base + i` and at constant strides 2, 3, 4 are supported. Anything else gives up:
the block list is cut back to the mark and the scalar form with 32 scalar lanes is made. The rest below 32 elements enters a copy of the unrolled body by a jump. Below 16 rounds the loop runs in order.

**Loops for the optimiser.** Reductions, also those of integers, and loops with checked arithmetic on narrow numbers: docs/lanes.md. The loop optimiser of RIR gets the other maps and copies, with the facts `independent`, `ro`, `tag`.

**Names.** Generated functions carry the name of the source function for reports; closures `f.closure@12`, tests `test "…"`.

## 6. Errors inside the compiler

A state that should not happen calls `ice(f, "text", node)`: message with position, exit status 70. No pass may loop for ever or read out of range on any input; the parser and checker are fuzzed with damaged programs.
