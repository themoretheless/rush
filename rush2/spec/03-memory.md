# 3. Values and memory

## 3.1 What the author knows

1. A variable is a value. `let b = a` makes `b` equal to `a` now; what happens to `a` later does not change `b`.
2. `let` never changes; `mut` may change. A `let` that the text changes (`x = 1`, `xs[0] = 5`, `xs.push(4)`, a function with `mut self`) is repaired to `mut`: a safe repair (8.1). Parameters are read-only; `mut` parameters change the variable of the caller, who writes `f(mut x)`.
   The variable of a `for` is a new value in every round. A change of it is an error and nothing runs, because in other languages it would skip rounds; repairs: `mut j = i` as the first line of the body, or a `while` loop.
3. `let p = mut x.items[i]` gives a second name to a place; until the last use of `p`, `x.items` cannot be used otherwise.
4. Data may be returned, stored and captured freely. The compiler places it so that it lives long enough.
5. A resource (file, socket, task, lock) exists once: it moves, it is never copied, it closes when its variable ends or with `close()`.

There is nothing else to know for a correct program. For a fast one: `rush check` notes each copy it had to insert, with the reason and the line that causes it.

## 3.2 Kinds of types

- **plain**: numbers, `bool`, `char`, `simd`, handles, and tuples, structures, enums, arrays of plain types. Copying copies the bits.
- **views**: contain `str`, `[T]`, `dyn fn` or `dyn Trait` parameters. Copying copies the address; the data does not change while it can be seen.
- **owned**: contain `String`, `List`, `Map`, `Set`, `SortedMap`, `SortedSet`, `Deque`, `MinHeap`, `MaxHeap`, `Pool`, `Tensor`, boxed recursion, stored `dyn Trait`. Exactly one place owns each buffer.
- **resources**: contain `File`, `Socket`, `Listener`, `Child`, `Task`, `Secret`, `Channel`, `Mutex`, `Atomic`, `Once`. The last four, and structures whose only resources are these (a `Db`), may be used by several tasks at the same time.

## 3.3 Regions

A region is a set of memory chunks that is freed as a whole. Regions form a tree:

- `static`: constants and memory that lives as long as the program;
- `D`: the region the caller chose for the results of the running function (a hidden parameter, present only when results own or see new memory);
- `P_i`: the region of the data behind parameter i;
- `F`: the region of the running function; `L1, L2…`: regions of the loops around the current place, emptied after every round; `B`: a `region { }` block;
- `T`: the region of a task; its result is handed to the region of the waiter when the task is awaited. No task and no worker of a `par for` takes memory from a region of the function that waits: what it allocates for places outside (`names[i] = f"{i}"`) lies in a stand-in region of its own, which is joined to the real one when the work is done, in the order of the rounds;
- `S`: the region of a shared value. Every `Mutex`, `Channel`, `Once` and `static` has its own. What it holds is made there or copied into it, and the region is used only while the lock of the value is held.
  What leaves it (the result of `lock`, a store into an outer variable, `recv`) is copied out while the lock is still held, unless it is plain.
  Large values are not copied: one above 4 KiB that is not used again after `send(x)`, or after it was stored in a `Mutex` as a whole, is made in a region of its own; `send` hands this region over and `recv` joins it to the region of the receiver. This is done only when nothing that is used later owns or sees memory of this region, and when the value sees nothing outside of it; otherwise it is copied.

`static` lives longer than everything; `D` and every `P_i` live longer than `F`; `F` longer than `L1`, `L1` longer than `L2`. How `D` and the `P_i` relate is known to the caller only: where a function needs one of them to live as long as another,
its summary says so (3.5) and the caller chooses the homes accordingly. In `main` all regions can be compared, so there is always an answer.

A region costs nothing until it is used: its record is in the frame, the first chunk may be too. A function without allocations has none.

**Where a new object goes.** Every variable has a home. It begins with the region of the scope that declares it. When a variable with a longer life sees its memory, its home moves out to the home of that variable; when its value moves there, both have the same home from then on.
A new object is made at once in the home of the place it goes to. Homes only move outwards, so the computation ends. Two cases copy instead:

- a store that only some paths of a round make: `if !seen.contains(key) { seen.insert(key) }` copies the new keys and does not keep the others;
- a part of a local value that leaves the function once: a function that returns the title of a document does not keep the document.

**Giving back.** An owned value that was not moved gives its memory back when its variable ends, when it is overwritten or removed, on every path, unless a view of it is still in use. So a queue or a map that is filled and emptied for months does not grow without bound.
When a list grows, its old buffer goes back to the region in the same way. Containers do not remember a region; the compiler knows the home of every place, for data behind a `mut` parameter it passes the region along as a hidden parameter.
Views (`str`, `[T]`) stored in a container own nothing and give nothing back; storing short-lived text in a long-lived container that also loses entries is noted ("texts put into `cache` stay until `main` ends; use `Map<String, …>`").

**Resources.** A resource closes when the variable or element that holds it ends: at the end of its block, when it is overwritten or removed, when its container ends; the last one first, also when the task fails. `close()` does it earlier; closing twice does nothing.
A place that holds a resource cannot change while another name for it is alive (`E0401`), because it cannot be copied.

## 3.4 The rule of exclusive change

A *place* is a variable or a path below it: `x`, `x.f`, `x.f[*]` (all elements of a container count as one place, except where 3.6 separates them). Two places overlap when one is a prefix of the other.
An *alias* is a variable, a temporary or a part of one that refers to memory owned by a place; the set of places it may refer to is its *origin*. It is *alive* at a point when a variable that holds it may be used later on some path, further rounds of loops included.
The result, `mut` parameters and statics are used at the end of the function, arguments until the call returns, what a task uses until it was awaited or its scope has ended. An assignment through a second name uses the name.

- `let v = x.items[2..5]`, `let t = line.trim()`, `let e = x.items[i]` (owned element), `for e in xs`: shared aliases.
- `let p = mut x.items[i]`, `for p in mut xs`, `mut` arguments and `mut self` during the call: exclusive aliases.

**Rule S** (shared). When a place changes while a shared alias with an overlapping origin is alive, the alias is replaced by a copy, with a note. Every assignment, every append and every `mut` use is a change.
The copy is made when the alias is created; when one local variable is its only holder it may be made later, just in front of the change on its path, never in a loop that does not contain the alias. The note `N1` stands at the change, because it is the reason of the copy, and names the place of the other name.
An append in the same function (`xs.push(x)`, `s += t`) needs no copy of `xs` itself or of parts of its elements that are in use: they go on seeing the old buffer, which is not reused then.

**Rule X** (exclusive). While an exclusive alias is alive, its place and everything overlapping it is used only through it; another use is an error `E0401` that shows both places and offers: end the first use earlier, use `split_at(k)`,
`swap(i, j)`, `pair_mut(i, j)`, or work with indices. An alias that was made before falls under rule S. The alias of `mut self` and of a `mut` argument begins when the call starts, after all arguments were evaluated: `xs.push(xs.len())`. A `mut` result names a place below the first `mut` parameter of the function; `let p = mut …` names one place.

**Rule M** (one owner). An owned value is moved when the source owns it (a second name stands for the place it names), when the source is not read again before it gets a new value, and when no alias of it is alive afterwards or among the other arguments of the call. Otherwise it is copied, with a note.
An element `x[i]` can be moved out only when `x[i]` is assigned next, `x` is not used otherwise and `i` does not change in between: `x[i] = f(x[i])` moves the value out and the result in, and the exchange of two elements, with a third variable or as `(x[i], x[j]) = (x[j], x[i])`, moves both.
A `for` over a container that is not used after the loop moves each element out in its round: `for t in tasks { sum += t.join() }`. When the container is used again the element is copied; a resource cannot be copied, so that is an error `E0402` that shows both places.
A `mut` variable that is only replaced as a whole and never changed in part (`mut at = list`, then `at = node.next` in a loop) is a shared alias like a `let`: nothing is copied. A resource that is used again after it was moved is an error `E0402` that shows where it went.

**Rule V** (no view of itself). A value never contains a view of memory that it owns; such a view is copied when it is stored. The note names the two ways out: make the owner a view too (`struct Doc { text: str, words: List<str> }`: nobody owns the text, it lives in the region, nothing is copied), or store positions.

**Rule C** (lost change). A `mut` copy of an element or field that is changed and never read afterwards is an error `E0403`, because the author expected a reference. A `mut` argument is a change, and a name in a pattern (`Some(mut l)`) is a copy like any other.
The repair puts `mut` in front of the place: `let p = mut xs[i]`, `match mut n.left { … }`, `if let Some(l) = mut n.left { … }`, `for p in mut xs`. The same repair is offered, and `Some(mut l)` is not, when a name of a pattern that may not change is given to a `mut` parameter (`E0404`).
Behind a call that gives a copy and no place the repair names the place itself: `if m.contains(k) { m[k].count += 1 }` for `if let Some(mut e) = m.get(k)`, `if !xs.is_empty() { xs[^1].hi = 9 }` for `xs.last()`.

## 3.5 Summaries of functions

For each function the compiler infers, bottom-up over the call graph:

| fact | meaning | used by the caller |
| --- | --- | --- |
| `writes(i, path)` | memory behind parameter i changes at this path, appends included | rules S and X |
| `sets(i)` | the whole value of a `mut` parameter is replaced | parts of tensors (6.4) |
| `news(i)` | new memory is stored in `mut` parameter i | the hidden region; whoever sees it later raises its home |
| `keeps(i -> j, path)`, *owned* or *seen* | data behind i is stored in parameter j. Never memory that a `mut` parameter owns: that is copied. What it only sees may be kept | origin and home of j |
| `takes(i)` | an owned value i is stored, or changed after storing | rule M |
| `sees(i, path)`, *owned* or *seen* | the result refers to memory behind i | origin of the result |
| `names(i, path)` | the result is a second name for this place (`-> mut T`) | rule X |
| `fresh` | the result has new memory | the hidden parameter `D` |
| `over(a, b)` | hidden region a has to live as long as hidden region b | raises homes |
| effects, `alloc`, `trap`, `total` | | reports and promises |

Inside a recursion group the search starts from "nothing" and repeats until nothing changes; facts are only added, and a copy that was decided stays decided. Paths deeper than 3 steps, or more than 8 for one parameter, are cut to their common prefix, which stands for everything below; so the sets are finite.
A call through `dyn` uses a summary made from its type alone: it may change every `mut` parameter, its result may see every parameter, it keeps and takes nothing; a function that becomes a `dyn` value copies what it keeps. So a new implementation somewhere never changes the copies elsewhere. Extern functions state their facts.

## 3.6 Disjoint parts

`xs.split_at(k)` gives two exclusive runs; `xs.chunks(n)` in `for c in mut xs.chunks(n)` gives disjoint runs; `xs.pair_mut(i, j)` checks `i != j` (kind 8). Different fields never overlap.
`x[i]` and `x[i - 1]`, the same variable with different constants, never overlap as long as the variable does not change, so `let prev = dp[i - 1]` stays valid while `dp[i][j]` is written; other elements `x[i]` and `x[j]` count as different when the prover shows `i != j`. Columns of a `Soa` are different places; `ps.f` and `ps[i].f` are the same place.

## 3.7 Why this is safe

Claim: no program reads or writes memory after its region is freed or its buffer is reused, reads memory that another name is changing, or makes two owners of one buffer. The compiler keeps six statements true after every step of the program:

1. memory that a variable owns lies in its home, and it is the only owner;
2. memory that a variable sees lies in a region that ends no earlier than its home;
3. when a place changes, no variable that is used later sees it, except through the name that changes it;
4. memory is given back only by its owner, when no variable that is used later sees it;
5. no value sees memory that it owns itself;
6. a region is used by one thread at a time.

Creation keeps 1 and 2 because memory is made in the home. A store keeps 1 by rule M, 2 because homes are raised or the value is copied, 5 by rule V. A change keeps 3 by rules S and X. A call keeps them because its summary contains every store and every change behind its parameters,
and because what the caller cannot arrange is copied inside. The end of a scope keeps 4. Tasks keep 3 because what they use is alive until they end, and 6 because they have regions of their own, which end only after the tasks they started (4.1).

Approximations (paths joined at `[*]`, the union of the origins of a variable over a function) only make more copies or more `E0401`, never fewer. The rules are tested with random programs against a machine that knows the meaning (`tests/flow`); they are not proved.

## 3.8 Reports and promises

`rush check` lists for each function: allocations and in which region, copies with reasons, kept checks. `noalloc` after a signature promises that nothing is allocated here or in a callee,
`notrap` that every check is proved, `total` that it also ends (4.2). Breaking a promise is an error that shows the chain of calls down to the reason.
`rush run --allocs` counts at run time. Loops whose rounds add to a longer-lived region are noted ("grows with the loop").

`region { … }` frees early what its block made; its value moves or is copied out.

## 3.9 Graphs, shared state, long life

- `Pool<T>` owns objects, `Handle<T>` (index and generation, 8 bytes, plain) names one: `let a = pool.insert(Node(…))`, `pool[a].next = b`. A stale handle ends the task or gives `None` with `get`.
- Trees and syntax trees are ordinary recursive enums. A recursive type whose values are changed inside nowhere in the program is copied by copying its address (inside of one region); its parts then belong to the region and go with it. Nothing moves out of such a value: a part that is taken out is copied, one level deep.
- State shared by tasks: `Mutex<T>` (`m.lock(|mut v| v += 1)`), `Atomic<T>`, `Channel<T>`.
- A program that runs for months keeps state in owned containers; their memory is reused by size inside the region of `main`.
