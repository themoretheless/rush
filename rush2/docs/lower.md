# The lowering: annotated tree to RIR

One recursive walk over the checked tree. It is a partial evaluator: closures, types, tags and constants that are known while compiling
never reach the machine code. Section 5 of front.md is the summary, this file the design. Files: `lay.r` (layout), `low.r` (state, values, variables, joins),
`low_expr.r`, `low_place.r`, `low_call.r`, `low_match.r`, `low_loop.r`, `low_text.r` (texts, formats, messages), `low_mem.r` (regions, copies), `low_env.r`
(bodies as functions of their own), `low_acc.r` (what loops add up), `low_task.r`, `low_dyn.r`, `low_par.r` (attempt, spawn, dyn, par), `low_lanes.r` (vector mode),
`low_tensor.r`, `consts.r`. Section 9 is the interface between these files.

## 1. State

- **Function being built**: one RIR function, a current block, `dead` = the current place cannot be reached (nothing is emitted, no edges are recorded).
- **Activation**: one per function body that is being walked, the root or an expansion: declaration, generic parameters and their concrete arguments, base of its variables, parent activation (closures: the activation that made them), return destination,
  region choice, depth. A local number of the checker (`f.lo`) becomes `base + number - first`. Bases are never reused inside one RIR function, so a closure may outlive the activation that made it.
  A closure keeps the parts that the variables it only reads have when it is made (RIR values, so this costs nothing), and the numbers of the variables that it changes: `mut n = 1; let f = |x| x + n; n = 5; f(1)` is 2.
- **Variables**: type; either parts in `cur[first..]` or an address. In memory: memory types, and variables whose address is handed to a call that is not expanded (found by a walk before the body is lowered: `mut` arguments and `mut self` of calls that will not be expanded; when unsure the variable is written to a slot before the call and read back after it).
- **Value**: type and parts. A part >= 0 is an RIR value, a negative one names an entry of the table of compile-time things: closure (node, activation), function (declaration, type arguments), type.
- **Journal**: every change of `cur` after a mark is recorded (index, old value). Going back to a mark restores the values.

## 2. Destinations

`lower(n, dst)` gets told what happens with the value:

| destination | meaning |
| --- | --- |
| `VALUE` | give the parts back |
| `NONE` | only effects matter |
| `JOIN j` | store the parts in join j and jump there |
| `COND t f` | a truth value: jump to join t or f. `&&`, `||`, `!`, comparisons, constants, `is`, `let` conditions branch directly |
| `SPLIT s` | an enum, option or result: one join for each variant (parts = the fields of the variant), one for "any other" |

A **join** is a future block with recorded edges: (block it comes from, values of the variables that changed since the join was opened, parts of the value). Closing it makes the block, a phi for each variable or part that differs between edges, none when there is one edge.
All of `if`, `match`, `?`, `??`, `let else`, `break v`, `return` in an expansion, `while let` are joins, therefore

- `match f(x) { Some(v) => A, None => B }` with f expanded: each `return Some(e)` in f jumps straight to A, no tag is ever built;
- `if it.next() is Some(_)`, `x?` in a chain of expanded calls: the same.

A value with an unknown tag that meets a `SPLIT` becomes a compare or `switch`.

## 3. Loops

The variables that the body can assign get phis at the header: assignments, `mut` arguments, `mut self` calls on them, in the body and in all closures that are visible in the present activation. Phis that turn out useless (all inputs equal or itself) are replaced when the loop is closed.
`break` and `continue` are edges to joins (exit, next round).

**Internal iteration.** `for x in e { body }` is lowered as `e.visit(|x| { body; true })`, where `visit` is an ordinary method of the traits:

```rush
trait Iter<T> { fn next(mut self) -> T?
    fn visit(mut self, f: fn(T) -> bool) -> bool { loop { let Some(x) = self.next() else { return true }; if !f(x) { return false } } } }
trait Seq<T> { fn len(self) -> int; fn at(self, i: int) -> T
    fn visit(self, f: fn(T) -> bool) -> bool { for i in 0..self.len() { if !f(self.at(i)) { return false } } true } }
impl … Filter { fn visit(mut self, f) -> bool { self.source.visit(|x| if (self.keep)(x) { f(x) } else { true }) } }
impl … Map    { fn visit(mut self, f) -> bool { self.source.visit(|x| f((self.change)(x))) } }
impl … FlatMap{ fn visit(mut self, f) -> bool { self.source.visit(|x| (self.make)(x).visit(f)) } }
```

Because everything is expanded and truth values travel through `COND`, a chain becomes the nest of plain loops one would write by hand: `continue` jumps to the next round, `break` out of all loops of the chain. `next` is used where two sources advance together (`zip` of sources without positions) or the author calls it.
Counted loops over `Range` are built directly: `i` from a to b, no overflow check on the step, `a <= i < b` known.

## 4. Calls

Expanded when an argument (or the receiver) contains a compile-time thing, with `@inline`, for closures called where they are known, and for small bodies (up to 40 nodes, depth below 24, not already on the stack) and for functions with a single call site. Otherwise an instance: (declaration, concrete type arguments) interned to a number, name `module.name` or
`module.name$NUMBER`, put into the queue. A function with closure parameters that is on the stack already (recursion) gets a copy per closure identity, at most 8 deep, then an error that asks for `dyn fn`.

Parameters of an instance: read parameters up to four parts in registers, larger ones by address (the caller keeps the memory unchanged: `ro` loads); `mut` parameters by address, except values of at most four parts without address use, which go in and come back as extra results; results up to eight parts in registers, larger through an address given by the caller as the
last parameter but one; region `D` last. All loads and stores through read parameters carry `ro`; exclusive parameters carry different `tag` numbers.

Arguments are evaluated from left to right, then defaults. Arithmetic on constants folds at once (`rir` builders), so conditions on constants choose their branch while lowering.

## 5. Memory

Without the analysis of `flow.r` every allocation goes to the region of the task: always correct. With it: section 3.3 and 3.5 of the language. `mem.alloc<T>(r, n)` is the inline bump: `p = cur; q = p + bytes; if q <= end { cur = q } else { p = rt_region_more(r, bytes, align) }`, with the region record addressed as memory; when the record is a slot
of this function its fields may be promoted by the optimiser. Counts from a program (`[x; n]`, `with_capacity`, `resize`, `repeat`, shapes): the count is compared once, unsigned, with 2^47 divided by the size of an element (kind 13); this covers negative counts and the product and disappears when it is proved.
Slots of one function have at most 64 KiB together; larger arrays lie in the region of the function. The values inside of a `Mutex`, `Channel`, `Once` or `static` use the region of the shared value (`region_of` of a place below it), loaded and stored under the lock, never kept in a register across it.

Local containers live as parts (address, length, capacity): `push` expanded = compare, store, add; the slow path is a cold call that returns the new address and capacity in registers.
A counted reduction over `0..n` that appends exactly once per round to an otherwise unused local numeric list can reserve its buffer before the loop (`low_fill.r`). The fast path checks for zero length and capacity, at least 16 rounds, at most one block of 16384 rounds and at most 64 KiB of storage. Capacity doubles just as in `mem.grow`. With each store at a known position, the vectoriser can process the loop body including inlined mathematical functions. The scalar tail and the vector part use the same expressions. Other sizes and nonempty lists keep the ordinary growing loop.

A list of a length that is known here, `mut a = [x; 32]`, whose elements own nothing, has them in a slot of the frame when its home is the scope that makes it, up to 4 KiB for a list and 16 KiB with the arrays of the function (`mem_list_room`). Its capacity is 0, as for a constant: the memory is
nobody's, so it is never given back, and a list that grows moves to its region. A function that takes a number apart with `mut d = [0; 20]` takes half the time on x86-64 (107 to 54 million cycles for a million calls), rays and meshes of the library 2 to 5 percent less.
The region of a function begins with 256 bytes in its frame when the frame is below 4 KiB and the region is not handed out; the first chunk has 4 KiB.
Storing an element of an inner list cannot change the address or the length of any list: tags follow the steps of a path (header of the outer container, headers of the elements, content), so the headers of rows stay in registers.
`a + b + c` on texts is one allocation; a first part that is a `String` at its last use is extended in place.

**Bodies that run as tasks** (`low_task.r`, `low_par.r`). All of them are functions with a record of the variables around them (`low_env.r`).
Memory that lives as long as the task comes from `region_task(g)`: every function asks the runtime once (`rt_region_own`), so it is the region of the task that runs, or of its piece of a parallel loop.

- `attempt`: `rt_run`; the record holds addresses (`ENV_LEND`), the result is copied out before the region of the task is freed.
- `spawn`: `rt_task_new`, a record with snapshots of what the body uses, in the region of the task. A read-only numeric slice parameter used only for indexing and lengths can share its data when the function waits for its tasks. Mutable slices get a deep copy. Cells (`Mutex`, `Atomic`, `Channel`) stay where they are, because the task that made them waits. The value `Task<T>` is an entry of the runtime that lets go of the task; `join` copies the result out and closes it.
  A function that starts tasks begins a scope of the runtime; it stands in `g.s.ends` as a number below 0, so it ends on every way out, like a variable. `scope { }` is the same with a shorter life.
- `par for`: at most 128 units of rounds, `rt_par_regions`. Each unit has a row of region records: the first stands in for the region of the task, one more for each variable whose region an answer names in the body (`mt_wants_r` of the instance). They are joined in the order of the units.
  A loop goes to several threads only when its text shows that no two rounds touch the same place (`par_fits`): it goes through ranges or the elements of a variable, writes only elements whose index is the variable of the loop (or `for x in mut xs`) and uses what it writes in no other way, changes nothing else outside, calls nothing with an effect other than `shared`. Every other loop runs on the calling thread and has the same result.
- Totals of integers begin with 0 in every unit; the caller adds what the units leave with 128 bits and tests once.
- Not yet: totals of floats, the greatest and its place, `push` to a list outside, printing and proved indices like `out[i * w + j]` on several threads; the memory analysis does not see what a task shares, so everything is copied; a program with a task that takes a resource along is lowered with copies.

## 6. Numbers and checks

**Products that are added** (spec 2.1 rule 5). `x + y`, `x - y`, `x += y`, `x -= y` on floats: when exactly one side is a product in the tree (parentheses are looked through; a name or a conversion around the product makes it an ordinary value), one `fma`, `fms` or `fnma`; with none or two products separate operations. This is decided here, on the tree, and nowhere else. For operators of structures `low_fused.r` compares the text of both bodies with the two shapes of the rule and computes field by field; the prover takes the value of such an expression for unknown (`ob_fuses`), because the bodies tell what two roundings give.
**Accumulators**: docs/lanes.md section 1. The scalar form belongs to `low_loop.r` from the beginning, because it defines results; the vector form comes with `low_lanes.r`.
Clauses with the outcome `KEPT` are tested where they stand in every build, `OPEN` ones only with the option of `rush test`.


`check_index(i, n, node)`, `check_arith(op, a, b, node)`… ask `outcome(node)`: proved → nothing; otherwise the RIR operation with a site made from the node: kind, position, source text of the expression (at most 80 bytes), operand names (source text of the operands when they are names or fields).
Narrow storage types are loaded as `i64`; `u32 u16 u8 i32` arithmetic that stays in the type (`+% ^ <<`…) is done in `i32` operations with the needed zero or sign extension at the end, so loops over narrow types keep their vector width: the front end emits `add.i32` for `u32 +%`, and for checked `int` arithmetic on widened narrow operands the plain 64-bit form.
Loops from narrow numbers to narrow numbers are made in vector mode (docs/lanes.md section 2, "Loops from numbers to numbers"), because only the front end knows the ranges and can compute a block again.

## 7. What the lowering expects of the library (`std/core`)

- `T?` is `@lang("option") enum Option<T> { None, Some(T) }`, `T ! E` is `@lang("result") enum Result<T, E> { Ok(T), Err(E) }`: types of kind `K_NOM` like every other enum.
- `@lang("list") struct List<T>` and `@lang("string") struct String` have the fields `ptr: Ptr<T>` (`Ptr<u8>`), `len: int`, `cap: int`, in this order. The first two are the run they become with `CV_FREEZE`.
  They carry no region (`flow.md`): a method that needs memory for its container asks `region_of(self)`, which is known while compiling.
- An address is never 0: `Ptr<T>` has the unused value 0, that is how an option of a list, run or text needs no tag. Empty containers begin with `Ptr.empty<T>()` (address 16) and `cap` 0. A pointer that may be missing is a `Ptr<T>?`.
- `@lang("range") struct Range { from: int, to: int }`; `a..=b` is made with `to = b + 1`.
- Traits `Seq` and `Iter` have `visit` as in section 3. Adaptors define it by calling `visit` of their sources.
- Slow paths (growing) are functions of their own with `@cold`; they take and give only what changes: `let (p, c) = grow(self.ptr, self.len, self.cap, …)`, so that the length stays in its register in the loop around `push`.

## 8. Order of construction

1. Layout, values, variables, blocks, arithmetic, calls between functions, `if`, `while`, returns: `fib` runs.
2. Joins and splits, `match`, options, results, `?`, loops of all kinds, closures, expansion.
3. Places, runs, lists, texts, raw memory, structures in memory, `mut` parameters.
4. Constants and data, f-text, print, sites, tests, `main` with errors.
5. `dyn`, stored closures, statics, `attempt`, `spawn`, `par for`.
6. Lanes, tensors, `simd`.

## 9. Interface between the files

`f: Front` is the program, `g: Low` the lowering; `g.s` is the state of the walk (`struct Walk`), `g.m` the module that is written. Every function may be called at any time while a body is walked; when `g.dead == 1` nothing
can be reached: writers do nothing, and whoever gives a value back gives `none_of(f, g, ty)`. Names are unique over all files of the compiler.

**Parts and values** (`low.r`). A part is a number: `>= 0` an RIR value, `-1` undefined, other negative ones a load that waits for its use or a thing that exists only while compiling (`is_thing`, `thing_row`, kinds `CT_*`: closure = node, activation, kept
variables; function = declaration, types; description of a field; round of a loop). `real(g, p)` gives the RIR value of a part. A value is a row in `g.vp`: `val1 val2 val_new(g, n)`, `part(g, v, i)`, `part_set`, `no_val()` without parts. It remembers which
variable of the memory trace it refers to: `holder hold_path hold_way hold_set hold_as`. How many parts a type has, their registers and their places in memory: `row(f, g, ty)`, then `g.l.r` (`lay.r`); `lay_parts(g, r)`; `g.l.r.mem.d[r] == 1`:
the type lives in memory, its value is one part, the address.
Constants and roots: `num(g, x)` (i64), `kst(g, rty, bits)`, `truth(g, b)`, `undef`, `addr_of(g, name)`, `slot_new(g, bytes, align)` (at most 64 KiB in one function, larger things through `mem_block`). Operations: `iop iun icmp choose must trap` and the arithmetic of the language `ar_bin ar_cmp …` in `low_ar.r`; `put_load put_store put_conv`, `emit` for everything else.

**Types.** `ty_of(f, g, n)` = type of node n before its conversions, `ty_after` behind them, both with the types of the present activation in place of the generic ones; `cty(f, g, t)`, `ctl(f, g, list)` do that for any type or list.

**Walking.** `ex(f, g, n)` = value of expression n with its conversions; `st(f, g, n)` a statement; `go(f, g, n, d)` = the value goes to destination d (0 = only the effects matter), `no_val()` comes back; `go_body(f, g, body, d, n)` for bodies of functions.
`pl(f, g, n)` = place of n. Destinations (`low_dest.r`): `dest_join(f, g, ty, n)` … `dest_close(g, d)` collects a value from several ways; `leave(f, g, d, v, ty, n)` sends a value there; `ret_out(g)` is where `return` goes, also out of loops whose totals are open.

**Joins and loops** (`low.r`). `j = join_open(g, row)` (row of the layout of the value that is collected, 0 = none), `edge_to(g, j, v)`, `edge_pair(g, cond, yes, no)`, `join_close(g, j)` gives the value and goes on there. Variables that differ between the edges get phis by
themselves: everything that changes while the program runs lives in `g.cur`: `at = cur_new(g, n)`, read `g.cur.d[at]`, write `cur_set(g, at, part)`. **Make a `cur` before the joins that shall know it are opened.** A loop: push the numbers of all `cur` that change in its body to `g.w`, `r = head_open(g, w)`, …, `head_close(g, r)`.
`low_loop.r` does this for the loops of the language; the order there: `round_new`, `round_sums`, `scope_open`, `loop_vars` (pushes what the tree assigns), `head_open`, `round_begin`, body, `round_end`, `loop_end`, `round_total`.

**Accumulators** (`low_acc.r`). The functions `acc_*` are called at these places, the head of the file says when. `acc_counts` = 2 has the loop written twice, for fewer than 16 rounds and for more (`twice_open` …). A way out from the middle carries the accumulators in the
destination: `DK_EXIT` with b = number of the first one + 1; `break`, `continue`, `return` and `?` do that by themselves.

**Places** (`low_place.r`). `PW_CUR` parts in `g.cur`, `PW_VAL` a value nobody changes, `PW_MEM` memory. `place_at(g, base, index, offset, flags, row, ty)`, `place_val(g, v, row, ty)`, `part_place(f, g, p, i)` = field i, `place_elem`; `place_read(g, p)` reads, `place_get(f, g, p, n)` the same
for a value that lives on, `place_put(g, p, v)` writes the bits, `place_set(f, g, p, v, ty, n)` stores with the rules of the language (copies, regions). Variables: `var_make`, `var_alias`, `var_row(f, g, v)` as the present activation sees them, `g.s.vr.pl.d[row]` = place.

**Activations** (`low_walk.r`). One for every body that is being walked: `act_new(f, g, d, args, clo, up)`, `old = act_enter(g, a)` … `act_enter(g, old)`. d = declaration, args = its types, clo = closure whose variables it has, up = activation that made the closure;
`ac.snap` = variables that were kept (a list of pairs in `g.s.caps`), `ac.ret`, `ac.rty` = destination and type of `return`. `site_at(f, g, kind, n)` = site of a check, at the call in the program of the author when the code belongs to the library.

**Calls** (`low_call.r`). `c = cl_open(f, g, d, args, n)`, `cl_val(f, g, c, i, v, ty, n)` or `cl_place(g, c, i, p, n)` for each parameter, `cl_go(f, g, c, d)`: expanded or called, the value when d is -1. `call_with(f, g, d, args, v, ty, w, tw)` is the short form for one or two values. Functions of traits first
through `fn_real(f, g, d, types)` (its types are in `g.s.real` then, below 0: `IMPL_*`), `trait_member(f, g, LANG_X(), "name", types)` finds them by name.

**Instances** (`low_call.r`, `low_inst.r`). `inst_of(f, g, d, args, kind)` = number of a function that is made later, once for the same arguments. Each is walked twice (docs/flow.md): the walk must do the same both times and may ask for the pass only through `mem_answers(g)`.
How parameters travel follows from their types alone (`WY_*`): up to four parts in registers, larger ones by address; `mut` parameters of up to four parts go in and come back as further results; then the address for a large result, the region for the result (D), those of `mut` parameters (R_i).
A new kind `IK_*` with a signature of its own needs a line in `special_head` and in `special_body`.

**Bodies with an environment** (`low_env.r`). A closure, block or expression as a function of its own:

```
let e = env_new(f, g, n, ENV_LEND())            // which outer variables node n uses, and how each one travels. env_value(f, g, t, how): for a closure value, row t of the things
let base = slot_new(g, max2(env_size(f, g, e), 8), 16)       // or memory of a region
env_fill(f, g, e, base, who, n)                 // directly behind env_new; who = variable of the trace that owns the record, -1 = none
let x = body_inst(f, g, n, e, fty)              // the function; fty = K_FN: its parameters and result. inst_addr(g, x) = its address
let v = cl_address(f, g, c, fty, code, base)    // calls it: c = record of the arguments (cl_*), code = a part
```

What is known while compiling (constants, texts, functions, closures with their own variables) does not travel. `ENV_LEND`: the creator waits, large variables travel by address and may be changed inside. `ENV_COPY`: the record, a tuple of type `env_type(g, e)`, owns copies; a variable that the
closure changes is its field. `+ ENV_OUT`: the function has the record as its only hidden parameter and gives nothing back; its result goes to the address in field 0, which the creator stores through `env_word(f, g, e, base)`.
The RIR parameters are: record, the parameters of fty by the ordinary ways, address of a large result, D when the result is not plain, R_i for every `mut` parameter that is not plain. `address_inst(f, g, d, args, fty, me)` makes a function with the same signature that calls declaration d; me = 1: its first argument is what stands at the address of the record (methods in tables of `dyn Trait`).
`env_trace` tells the memory analysis about a body that runs here and now. `rushc -b` calls every closure this way, which is how the tests use it.

**Constants** (`consts.r`). `const_value(f, g, d, types, ty, n)` = value of constant d; until it computes, the expression stands where the constant is used and the folding of `low_ar.r` does the rest. An expression as a function of its own: `inst_of(f, g, d, types, IK_CONST())`.

**State.** Each of the three parts keeps what it needs in a structure of its own inside of `g.s.ext` (`Sums`, `Tasks`, `Consts`, `Envs`), made by `*_new`, emptied for every function by `*_begin`. What must survive the function that is being made (tables, environments) must not name RIR values, activations or rows of variables.
