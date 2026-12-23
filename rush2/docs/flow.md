# Memory analysis: regions, moves, shares, copies

Language side: spec/03-memory.md. This file says how the compiler decides where an object lives and whether a value is shared, moved or copied.
Files: `compiler/mt.r` (the trace and its writer), `compiler/mtrir.r` (edges from the RIR), `compiler/mttext.r` (text form of traces, for tests), the solver: `compiler/flowset.r` (one instance as a list of ops, life, valid gets), `flowrule.r` (owners, aliases, changes), `flowhome.r` (homes), `flow.r` (rounds, answers, summaries, order of the instances; `flow_solve(t, f)`), `compiler/flowsay.r` (errors, notes, reports), `tests/flow/` (model machine, random programs).

## 1. Shape: the function is lowered twice

The lowering (docs/lower.md) expands closures, small functions and chains. Only there it is visible which loop really runs and which value outlives a round. Therefore the analysis works on what the lowering walks over, not on the source tree:

1. **Pass 1** lowers a function instance and records a *trace*: which variables hold memory, where memory is made, handed on, changed, used. The trace hangs on the control flow graph of the RIR function that pass 1 makes; the RIR itself is thrown away.
2. **The solver** (`flow.r`) reads the traces of all instances in the order callees before callers (groups of recursive functions together, repeated until the summaries do not change) and answers every *decision point*.
3. **Pass 2** lowers again with the answers. Decision points are numbered in the order in which the walk meets them; nothing in the walk may depend on an answer, so both passes meet the same points. `mt.r` compares number, kind and node of each point with pass 1; when they differ `mt_end` gives 0 and the lowering stops with `ice`.

An instance whose trace is empty (`mt_end` gives 0 in pass 1) keeps the RIR of pass 1. `rush check` runs pass 1 and the solver for every function of the package; type parameters of generic functions stand for an owned type of 16 bytes without known structure.
Until the solver has run every answer is "deep copy into the region of the task": slow and always correct. So programs run before the solver is there.

The solver knows nothing about syntax or types. That makes it testable alone: section 7.

## 2. The trace

`compiler/mt.r` has one function for each event; the same calls are made in both passes. A function that gives a number gives a decision point `s`; in pass 2 `mt_how(t, s)`, `mt_region(t, s)`, `mt_give(t, s)` read the answers.

**Variables.** Every local variable, parameter and temporary whose type is not plain gets a number from `mt_local`, `mt_temp`, `mt_param` (all parameters in order, plain ones too), `mt_result`. Kinds `MK_*`, classes `MC_*`. A variable is made where its declaration is executed: each round of a loop around it begins it anew.
A value on its way through an expression is held by a temporary; what comes out of an `if` or `match` by one that is made in front of the branches.

**Paths.** Interned: `mt_field(t, p, f)` a field (fields of all variants of an enum numbered through), `mt_elem(t, p)` all elements of a container or run, or the content of a box. Path 0 is the whole variable. A *place* is (variable, path). The elements behind a `Ptr` field f of a place p are at `mt_elem(mt_field(p, f))`; a list in a variable `xs` has them at field 0, element.
A path ends at a view: what lies behind a `str` or a run is reached with the mark `MF_THRU`.

**Exclusive aliases** (`let p = mut x.items[i]`, `for p in mut xs`, `mut` parameters and `mut self` of expanded functions): `mt_excl(t, w, q)` gives a number that is used like a variable, with paths that begin at it. `mt.r` puts the place in its stead and remembers through which alias it was reached.
`split_at`, `chunks`, `pair_mut`: first an alias of the container, then one alias of its elements for each part, made from the first one and marked with `mt_apart`: marked aliases with the same origin do not disturb each other.

**Scopes.** `mt_enter` and `mt_leave` around the rounds of a loop, `region { }`, the body of a task or parallel loop, the time a lock is held. Scope 0 is the function. A block belongs to the scope that is current when `mt_at` names it first: `mt_enter` stands in front of the first block of a loop, `mt_leave` in front of the block behind it.

**Blocks.** `mt_at(t, blk)` whenever the current block of the RIR changes; the first one is the entry. At the end `mt_edges(t, m, f)` (`mtrir.r`), then `mt_end(t)`. Edges that the RIR does not have (into the outlined body of a parallel loop and back) with `mt_edge`.

| call | when | answers |
| --- | --- | --- |
| `mt_use(v, p)` | memory behind the place is read: an element, bytes, printing, comparing. Length and other parts that lie in registers need no event | |
| `mt_new(v, p) -> s` | new memory for the place: containers with content, boxes, text made by an f-text, constants that become a `String` or `List`. An empty container has no memory and needs no event. When the variable is a structure with owned parts and views, `mt_new_as` says which it is: `MV_OWN` the place owns the memory, `MV_SEE` it is a view of it. It ends nothing: what the place had before ends with `mt_set` or with the variable, so it may also announce the block of a result after `mt_called` | region |
| `mt_get(v, p, w, q, flags) -> s` | (v, p) gets the value at (w, q) | how, region |
| `mt_set(v, p) -> s` | (v, p) had a value and gets another one; the event that brings it follows (none for a constant). The new value is evaluated before, and when it stands in the same variable (`xs[i] = xs[j]`) it goes into a temporary first | give back the old value, region |
| `mt_append(v, p) -> s` | the container at the place grows, or asks for `region_of` its place. For `push(x)`: `mt_append(xs, 0)`, then `mt_get` or `mt_new` for the element | region of the new buffer; may the old buffer go back |
| `mt_write(v, p, flags)` | the bits at the place change: `xs[i] = 5`, `ps[i].x = 1.0`. A container that gets shorter (`pop clear truncate remove`): the path of its elements, `MF_SHORT`. `MF_BELOW`: somewhere at or below the place | |
| `mt_drop(v) -> s` | the variable ends: end of a round for what the round declared, end of a block. Not needed in front of `return` | give back, region |
| `mt_excl(w, q) -> number` | an exclusive alias begins | |
| `mt_call`, `mt_arg`…, `mt_called(res, flags) -> s` | an instance is called. All arguments are evaluated first; nothing stands between the three. `flags`: `MV_*` of the result, and `MF_FLAT` when the result is one block of plain data (`str`, `String`, `[f32]`): then a small part of an argument is copied instead of keeping the whole argument alive. `res` -1 when nobody uses the result; a callee that wants `D` gets a region all the same. One point for each argument (s + i) and one for the result (s + number of arguments) | see below |
| `mt_return()` | at every return, after `mt_get(result, …)` | |
| `mt_finish(v, p)` | the resource at the place is closed or awaited | |

`how`: `MH_BITS` copy the parts, the value is shared or moved; `MH_COPY` copy the memory it owns, views inside stay as they are; `MH_DEEP` copy everything it refers to. Copies go into `mt_region`.

**The solver, not the lowering, decides who owns a value.** `mt_get` is the same for `let b = a`, for storing into a container, for a field of a new structure and for a result. The lowering tells from the types what the value is made of and how it is reached:

| source and destination | flags |
| --- | --- |
| `let b = a`, `out.push(a)`, `S(tags: a)`, a: `List<int>` | `MV_OWN` |
| `let e = items[i]`, items: `List<Item>`, `Item` has a `String` and a `str` | `MV_OWN + MV_SEE` |
| `let t = line[a..b]`, line: `String`; a `List` where a run is wanted (`CV_FREEZE`) | `MF_LOOK` + `MV_*` of the elements |
| `let t = words[i]`, words: `List<str>`; `let r = run[a..b]`, run: `[T]` | `MV_SEE` |
| `let e = run[i]`, run: `[Item]` | `MF_THRU` + `MV_*` of `Item` |
| a resource | `MV_RES`, together with `MV_OWN` when it has memory: never copied. `let g = f`, storing and returning it: also `MF_KEEP`, it moves. As a read argument it is only used |

Further marks from the type and the expression: `MF_FLAT` the memory the value has is one block of plain data (`String`, `List<int>`; `str` and `[f32]` behind `MF_LOOK`), so copying it is one `memcpy`; `MF_PART` only a slice of what is there (`s[a..b]`, `trim`); `MF_ONLY` no other part of the source variable has memory (`tok.text` of a structure with one text and numbers).
Marks added by the circumstances: `MF_EACH` the element that a loop over a container visits, each at most once; `MF_OUT` the element leaves its container here (`pop`, `remove`, `swap_remove`, sorting that moves elements): the library says so with `p.take(i)` instead of `p.load(i)`;
`MF_ADDR` the destination is the address of the place and not a copy of its parts (large structures passed or bound by address); `MF_KEEP` the destination has to own the value for a reason that no event shows.

**Whole assignments** `x = e`: evaluate e into a temporary or a fresh value, `mt_set(x, 0)`, `mt_get(x, 0, temporary…)`.
**End of a function**: a `mt_drop` of the owned variables in front of `return` is not needed for correctness. It has a use when a variable has moved out to `D` or `R_i` and does not leave the function on this path (`return Err(…)`): `mt_give` says so.

**Arrays and large values in the frame** whose address is taken (frozen to a run, passed by address and kept): they are memory like a container. `mt_new(v, 0)` where they begin; when its region is the scope that declares them a slot of the frame will do, otherwise they lie in that region.

**Arguments.** Read parameters: flags as for `mt_get`, with `MF_ADDR` when the address of the place is passed. Points: how and region of a copy made before the call. `mut` parameters: the place, `MF_MUT`; `mt_region` is `R_i` for the hidden parameter. Result: `mt_region_d` is the region handed over as `D`; then `mt_how` and `mt_region` say whether the result is copied once more.
`res` is a fresh temporary. `mt_clear(s)` for an argument: the marking (below) happens after the call.
Foreign functions: an instance made with `mt_extern`, its facts from the attributes with `mt_fact`. Dynamic calls (`dyn fn`, methods of a `dyn Trait`): `mt_extern`, then `mt_open(t, inst, i, bits, is_mut)` for each parameter whose type is not plain and with i = -1 when the result is not plain: the summary that follows from the type.
What is called that way is a closed instance (5): `mt_closed(t, inst)` before its first walk. The body of `spawn` is closed too, and `mt_once(t, inst)` says that it runs once and owns what it gets along (copies in the region of the task): it may move it on, change it in place and take its resources, once. Closed is also every function that gets a part of a locked value as `mut` argument, and inside of a closed instance every callee with two or more `mut` parameters that are not plain.

**Marking.** `mt_clear(s)` for a get: the value was handed over, but on some paths it is still in the source when the source ends or gets another value. After taking it mark the source as empty (capacity 0, address 0 of a box or an entry); giving back an empty value does nothing.
**Resources** (`MV_RES`): when `mt_region(s)` and `mt_region_d(s)` differ, the entry moves from the second region to the first one (`rt_entry_move`). `MH_DEEP` for a value with resources and memory: its memory is copied, its resources move. `mt_give` of a `mt_drop` closes the resources of the value.

**Bare addresses** (`Ptr<T>`, only in the library; `compiler/low_lent.r`). An address belongs to nobody, but the place it was taken from has to be known, because changes, uses and homes concern that place.
- A structure with a field of type `Ptr` owns what lies there when it has a `copy` of its own (`Map`, `Deque`, `Pool`; `List` and `String` too). Every other one only lends (`Places`, `ChunksMut`, `EntriesMut`), is a view for the trace, and keeps rows: which part of the variable came from which place, and how it is reached.
- Reading an address leads back to its origin, through variables, tuples, structures, joins and expansions. With several origins (`let (a, b) = if over { (q, p) } else { (p, q) }`) the variable itself is a view of all of them. Memory from `alloc` and constants have none.
- An address that is kept, handed to a function or given back is a `mt_get` or an argument with `MF_RAW`: it counts for life, for homes and for giving back, but a change of the origin does not break it: the library promises that such changes go through the address. When elements have changed or a container got shorter it says so (`mem.touch`).
- Nobody can copy an address. When the answers want that at a point with `MF_RAW`, when a value with memory is assigned through an address whose owner is not known, or when an origin is lost, `copy_all` lowers the whole program with copies. `rushc -M` prints the reason as its last line. No program of tests/core and tests/lower needs it.
- The written `copy` of a container is walked in the first walk, although only the answers ask for it, so that the solver knows it; it is lowered only when somebody calls it.
- Both walks have to make the same events. A value that was copied keeps its variable; a call that may be missing in one of the walks is no event.

**Tasks.** `spawn f(x)`: `mt_called` with `MF_TASK`, `res` the variable of the task (class resource): it holds what the task uses. a value that is passed by address lies in the record of the task (its words, not its memory), because the variable it came from may end before; a `mut` argument is an exclusive alias (`mt_excl`) that is used again where the task is awaited; tasks without a name are awaited before the variables of the function end; `mt_use(task)` where it is awaited and at the latest at the end of the scope it belongs to; the value of the task is its field 0 and is moved out by `join`.
A `spawn` in a loop whose task may outlive the round: what the task uses from the round is copied (`DEEP`), so the homes of the round stay where they are. Copies of arguments of a `MF_TASK` call go into the region of the new task, whatever `mt_region` says.
Body of a parallel loop: a scope `MS_TASK` in the trace of the function around it, with `mt_edge` from the block in front to its first block, from its last block back to the first one and on to the block behind.
Answers inside of it may name regions outside. No thread may take memory from a region of the function that waits, so each piece has a stand-in for every region outside that some answer in the body names, the region of the task included, also in the functions it calls; when all pieces are done, the caller joins them in the order of the rounds (`rt_region_join`).

**Shared values** (`lock` of a `Mutex`, `send` and `recv` of a `Channel`, `Once`, `static`). `mt_enter(MS_LOCK)` when the lock is taken, then `mt_var(MK_SHARED, …)` for the content; `mt_write(content, 0, MF_BELOW)` when the lock is given back, because others may change it from then on, and `mt_leave`.
What is made for the content while the lock is held is made in its own region, `MR_S(content)`. Everything else that goes in is copied into this region, also a value that was made for nothing else, because nobody may take memory from the region without the lock. What is still in use when the lock is given back is copied out before.
An element that leaves by a copy (`recv`): `MF_OUT`, and `mt_give(s)` says that the original goes back to `mt_region_d(s)`; without that a channel would grow for ever.
**Large messages** (a later step; until then everything is copied, which is right and only slower). An owned variable whose last use is `send(x)`, or that is stored in a `Mutex` as a whole, gets a home of its own: a region that is never borrowed from the frame. At `send` the runtime looks at its size: up to 4 KiB the value is copied as above and the region is freed, above that the region itself goes into the slot of the message (`rt_region_hand`) and `recv` joins it to the home of the receiver (`rt_region_join`). The solver answers `MR_HAND` for the home; nothing else changes.

**What is made below an expansion** is reported at the call the author wrote: `t.site` = node in the function being built while an expansion is walked, otherwise 0.

**Giving up** a part of the walk (vector mode): `mt_mark`, then `mt_cut` or `mt_keep`.

## 3. Regions are known while compiling

- Containers do not remember their region: a `List<T>` is address, length, capacity. The region of a place is the home of its variable; for data behind a parameter it is a hidden parameter.
- **Hidden parameters** of an instance, after the solver has run: `D` when `mt_wants_d(t, inst)`, `R_i` for each `mut` parameter i with `mt_wants_r(t, inst, i)`. They follow the ordinary parameters, `D` first. Closed instances and dynamic calls have all that their type permits: `D` when the result is not plain, `R_i` for every `mut` parameter whose type is not plain.
- Numbers of regions: >= 0 a scope of the trace, `MR_D`, `MR_P(i)`, `MR_STATIC`, `MR_S(v)` (the region inside of the shared value whose content is variable v; two locks may be held at once), `MR_TASK`. Only scopes that some answer names need a region record.
- `region_of(place)` in the library is `mt_append` of the place.
- Resources: the value is the address of an entry of the runtime (docs/runtime.md 1), which hangs in the list of the region of its home. `mt_drop` of a variable that surely holds one closes it (a flag where paths have met); a move into another region is `rt_entry_move`.
- Shared kinds (`Mutex`, `Channel`, `Once`, `static`): home of everything inside is `S`, the region of the shared value. `S` lives longer than every region of a function but cannot be compared with them: what goes in is moved only when it was made there while the lock was held, otherwise copied (`DEEP`); what comes out of `lock` or `recv` is copied into the home of the receiver, unless it is plain.
- Invariant: memory that a variable *owns* lies in its home; memory that it *sees* lies in a region that ends no earlier than its home. So a buffer is always given to the free lists of the home of the variable that owns it. A `String` with capacity 0 refers to a constant and is never given back.

## 4. The solver

The algorithm of the review (SP/critique/memory.md section 6, reference in Python: SP/critique/memory-lab/model.py, mode `cfg,rel`), in the words of this file. It was run on more than 700,000 random programs without a failure; each rule below was switched off once and then failed.

**Data of one instance.** Events in the order of the blocks. Paths have a parent, so "prefix of" is a walk of at most 3 steps. `live[b]`: a bit set of places for each block. `loan[l]` = (w, q, decision point). `held[v]`: a bit set of loans. `how[s]`: `BITS < COPY < DEEP`, only goes up.
`same[v]`: union-find of the variables that share a home; `home[class]`. `over`: pairs of hidden regions.
New memory that a *view* refers to (`mt_new_as` with `MV_SEE`: f-text, a copied text) gets a variable of its own, a **cell**: it has a home and can be the origin of a loan, but no name and no owner.

1. **Calls.** Replace each call by the events of the summary, in this order: `ME_USE` of all arguments; `writes`; `news(j)` = a new cell in the class of argument j, seen by argument j; `keeps`, `takes`; the result: `fresh` = a new cell in the class of the result, seen by it, then `sees`, `names`; once more `ME_USE` of all arguments except those that the callee takes. `over(a, b)` goes to the list of wishes.
2. **Life.** Backward over the graph. At every `mt_return` the result, all `mut` parameters and all statics are used. `ME_SET` at a path without an element step ends the places at and below it, unless it goes through an exclusive alias: then it uses the alias. An element step never ends anything. What a task uses is used until it is awaited or its scope ends.
3. **Rule X.** An event on (w, p) that is not made through alias x while x is alive: `E0401`. Two `mut` arguments of one call that overlap: `E0401`. An alias made before the exclusive one falls under 6. Report after step 9 only, because an alias that became a copy no longer disturbs.
4. **Loans.** `held` = least solution over the events with `how[s] = BITS`, and the views inside of values with `COPY`. A store through an exclusive alias goes to its place.
5. **Rule V.** Each loan in `held[v]` on a place of `v` itself is broken, whether v is written or not.
6. **Rule S.** At every `ME_WRITE`, `ME_SET`, `ME_APPEND` on (v, p): each loan on an overlapping place that is held by a variable alive after the event, or by an argument of the same call, is broken. One exception, only for `ME_APPEND` events of this trace (never for those of a summary): loans on (v, p) itself and below it stay, and the old buffer is then not given back.
   *To break a loan*: `DEEP` at its decision point. It comes from `sees` or `keeps` of a call with a shared argument of flat memory (`MF_FLAT`): a copy of that argument in front of the call instead (one copy, not one for each view). A decision point inside of a callee: `DEEP` of the result, or of the argument for `keeps` from a shared argument.
   If 5 or 6 broke anything: back to 4. Each round breaks a loan for good.
7. **Rule M.** `ME_TAKE v ← w.q`: first replace a second name by the place it names, when it can name exactly one; otherwise `COPY`. `MOVE` when w owns the value (not a shared parameter of a closed function, 5; not below a still type), q has no element step (or the event is marked `MF_OUT`; or `MF_EACH` and the container ends with the loop; or the element is overwritten next, "Finer steps"),
   no place overlapping (w, q) is alive after the event (a place that this statement assigns does not count), and no loan on it is held by a variable that is alive after the event or by an argument of the same call. Otherwise `COPY`; for resources `E0402`. A shared parameter that is moved from becomes `takes(i)`.
   After a `MOVE` the classes of v and w are joined; when that is impossible (`S`, a task) it is a `COPY`.
8. **Homes.** `home[class]` starts as the scope of the variable; joined classes have the outer one, two loops side by side meet at the innermost region around both. Repeat until nothing changes:
   - each loan (w, q) held by h: w is a shared parameter: fact `sees` or `keeps`; w is a `mut` parameter and owns the place, h another parameter: the loan is broken, back to 4 (what it only sees may be kept); otherwise `home[w] := outer(home[w], home[h])`;
   - each wish `over(a, b)` of a call: the class of a is raised to the home of the class of b;
   - `outer(a, b)` of two different hidden regions is a, and `over(a, b)` goes into the summary (for a move both pairs);
   - `S`, or the region of another task: the loan is broken;
   - a loan or move out of a round of a loop on some paths of the round only: `DEEP` for a view, `COPY` or `MOVE` with the give-back on the other paths for an owned value; the same for a part of a local value that leaves `F` once.
9. **Give back.** An owned value gives its memory back at `ME_SET`, `ME_DROP`, `ME_APPEND` on every path on which it was not moved (a flag of the frame where paths have met), when no variable that is alive afterwards holds a loan on it, and when it can pay: the event stands in a loop below the home, or the home is `D`, `P_i`, `static`. Resources close there in every case.
10. **Summary**: old facts and new ones. In a group repeat 1 to 10 for all members until no summary grows; `how` is kept between the rounds.
11. **Rule C** and notes: `flowsay.r`.

It ends: loans are only broken, classes only joined, homes only move outwards, facts and wishes are only added, paths are cut.

**What the first version may leave out** (only more copies or longer life): the exception in 6; `keeps`, `takes`, `over` by treating every function as closed (5); moves out of fields and elements; the finer steps; raising homes (new memory in the region of its scope, a store outwards `DEEP`); giving memory back; paths in facts.
Never: the uses in 1 and 2, step 5, all three kinds of change in 6, the owner and the aliases in 7, `news` and `fresh` as origins, regions of their own for tasks.

**Limits.** Above 60,000 events or 20,000 variables in one instance the solver answers without analysis: every share, view and take is `DEEP` into the task region; a note says so.

## 5. Summary of an instance

`reads(i)`, `writes(i, path)*` (appends included), `sets(i)`, `news(i)`, `keeps(i → j, path)*` and `sees(i, path)*` with the marks *owned* or *seen*, `takes(i)`, `names(i, path)`, `fresh`, `over(a, b)*`, effects, `allocates`. Paths deeper than 3 steps or more than 8 paths for one parameter are cut to their common prefix. Extern functions: attributes in the declaration.

**In the tables** (`MU_*` in mt.r, printed by mttext.r) this becomes eight kinds of facts: `FRESH`; `NEWS(i)`; `WRITES(i, p)`; `APPENDS(i, p)`; `TAKES(i)`; `FLOWS(i, p -> j, q)`, which is `keeps`, `sees` and `names` in one, j = -1 is the result; `ALLOC`; `OVER(a, b)`. `MF_OUT` is a promise about time or place and may never be assumed:
- `APPENDS` with `MF_OUT`: the old buffer is not given back. The caller must own the container nevertheless, otherwise two owners append into the same free space behind one buffer.
- `FLOWS` with `MF_OUT`: the `mut` parameter it came from has got another value since, so the result does not see later changes of it.
- `TAKES` orders nothing in the caller; it says that the value has left. Copies follow from who is alive, as for every other get.
Memory made in the callee may be reachable from the result only once, through moves as well as through second names: the caller takes everything in a result for its own, and no fact could tell it about two ways to one block.

**Closed functions.** A function that becomes a `dyn` value (a method of a type that is turned into `dyn`, a closure or named function used as `dyn fn`, the body of `spawn`) gets an instance whose summary follows from its type alone: it writes and replaces every `mut` parameter and stores new memory in each (`writes`, `sets`, `news`), its result is new and sees every parameter (`fresh`, `sees`), it keeps and takes nothing. So inside of it what goes into `mut` parameter j is copied into `R_j`,
and a read parameter that is stored or changed is copied. The caller uses this summary; nothing depends on which implementations exist. A function that is also called directly has a second instance with its own summary.
Effects are not part of this: a function has an effect when its text names a function that has it, in a call, as a value, in a closure, or as a method of a type that it turns into `dyn`; calling a function value adds nothing. For a generic function the effects of the methods of its type arguments are added for each instance.

## 6. What pass 2 emits

`DEEP`/`COPY`: a call of the copy routine of the type (one per type and flavour, generated on demand; plain types: nothing; `str`: allocate and copy bytes, length stays the same value). Regions: the record of `F` or of a loop is a slot; `rt_region_begin` is three stores, `rt_region_end` an inline test and a cold call. The end of a round resets the region of the loop with an inline test "anything allocated?".
`mem.give(region, address, bytes)`: when the memory is the last piece of the current chunk, `cur` goes back; otherwise `rt_region_give` puts it into a list by size class, which only the slow path of an allocation looks at.
A growing buffer that is the last piece of its chunk is extended in place.

## 7. How the solver is tested

`tests/flow/`: a generator of random traces (as programs of a small language with lists, texts, views, structures, nested containers, loops with break, branches, calls with summaries computed by the solver itself, tasks), and a *model machine* that runs each program twice:
- **meaning**: every value is a tree, every share, view and take copies the whole tree; prints everything that is used;
- **answers**: memory is a set of regions with numbered cells; the machine follows the answers of the solver; a cell that is given back or whose region has ended is poisoned; reading poison, writing to a cell that somebody else can see, two owners of one cell, or an output that differs from the meaning, is a mistake of the solver.
Every rule of section 4 is switched off once ("mutants": the switches of `model.py`): the test must notice each. The rarest ones need 50,000 programs, so the 14 programs of SP/critique/memory-lab/examples.py run each time as well. The same comparison is repeated later with whole programs through the lowering and the interpreter of RIR (every value deep-copied into the task region against the answers of the solver, regions poisoned at their end).

## Finer steps (second step of the solver)

- **Elements with an index.** `mt_elem_at(t, p, base, c)`: the element at `base + c`, base = the RIR value of a variable, c a constant. Two such steps with the same base and different constants do not overlap; every other pair does. A loan whose step has a base defined in a loop becomes `mt_elem` (any index) when it is alive at the end of a round of that loop.
  So `let prev = dp[i - 1]` needs no copy while `dp[i][j]` is written, and `let row = mut dp[i]` goes with reading `dp[i - 1][j]`.
- **Overwritten places.** `ME_TAKE v ← w.q` with an element step is `MOVE` when on every path the next event on w is a set of the same element (same base and constant), or the sequence is the exchange `t ← x[a]; x[a] ← x[b]; x[b] ← t` (also written as a tuple); the set gives nothing back. The bits stay in the place meanwhile, so `a == b` is harmless, and a failure ends the task.
- **Copies on their path.** A loan broken by rule S may be copied just before the first change that breaks it instead of at its creation, when it is held by the variable of its decision point only (not inside of a container, not by a parameter or a second variable) and that change is not in a loop that does not contain the alias.
- **Columns.** A path into a `Soa` always has the element step first: `ps.pos.x` is `ps[*].pos.x`, so a column and an element overlap.
- **Parts of tensors.** A callee with `sets(i)` gets a temporary when argument i is a part of a tensor; its elements are stored into the part after the call (same shape, kind 9).
- **Recursive types are held by address** (spec 2.3): one part, `Node?` uses address 0. Taking the inside of `Some(node)` is a move of the address.
- **Still types.** A recursive type for which no function of the program has an assignment, a `mut` argument or an exclusive alias at or below its inside is copied by its address inside of one region. `ME_TAKE` from below such a value is `COPY` (one level deep), and neither its boxes nor anything they own is given back before their region ends. Not in sessions, where a later cell may add a change.
