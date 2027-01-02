# Runtime of Rush 2: contract with the compiler

The runtime is assembly (`runtime/arm64/*.S`), C symbols with the prefix `rt_`, C calling convention unless a
line says otherwise. Compiled programs call it through `callx`. It uses libSystem and nothing else.
It is linked into the compiler (for programs that run at once) and copied into every executable the compiler writes.

## 1. Regions

Every allocation belongs to a region; a region is freed as a whole. There is no `free` of a single object at this level.

Region record, 48 bytes, 16 aligned, all zero = empty and valid. It lives in the frame of its owner or in a task record.

| offset | field | |
| --- | --- | --- |
| 0 | `cur` | next free byte, 16 aligned |
| 8 | `end` | limit of the current chunk |
| 16 | `chunk` | newest chunk, 0 = none; each chunk links to the older one |
| 24 | `fins` | entries of resources to close, newest first, 0 = none (a double list) |
| 32 | `total` | bytes of all its chunks; bit 0: it belongs to a shared value or stands in for another region; bit 1: compiled code that does not know the owner of a buffer names this region, so `rt_region_give` leaves alone what lies in none of its chunks |
| 40 | `first` | the first chunk may be borrowed memory of the frame: its start, 0 = none |

Compiled code allocates in line: `p = cur; q = p + size; if q <= end (unsigned) { cur = q } else p = rt_region_more(region, size, align)`.
Sizes are rounded up to 16 by the compiler. What fresh memory contains is not defined. An alignment above 16 always goes through `rt_region_more`.

| routine | |
| --- | --- |
| `rt_region_more(region, size, align) -> address` | attribute `keeps` (changes only x0..x3, x16, x17, x30, flags). Takes a new chunk: 4 KiB first, then twice as big up to 1 MiB, at least `size`. Traps with kind 13 when memory or the limit is exhausted |
| `rt_region_free(region)` | closes the resources (newest first), gives the chunks back, clears the record. `keeps` when there is nothing but chunks |
| `rt_region_reset(region)` | for the next round of a loop: closes resources, keeps the newest (largest) chunk, frees the others |
| `rt_region_hand(to, from)` | a message changes hands: everything `from` owns goes to the empty record `to`, which belongs to no task until `rt_region_join` gives it to one |
| `rt_region_join(parent, child)` | everything the child owns now belongs to the parent, entries of resources and free pieces too, also pieces that a round of a parallel loop gave to its stand-in though they are memory of the parent; the child becomes empty. The child must not have a borrowed first chunk: regions of tasks and of pool threads never borrow from a frame |
| `rt_region_close(region, fn, value) -> entry` | registers a resource: `fn(value)` is called when the region is freed. The entry (48 bytes, 16 aligned, from a pool of its own, not from the region) is the value of the resource in compiled code: `value` lies at offset 0, so `f.n` is one load |
| `rt_entry_close(entry) -> result of fn` | runs `fn(value)` once and stores -1 as the value; a second call gives 0 |
| `rt_entry_end(entry)` | the variable that holds the resource ends: closes it if it is still open, takes the entry out of its list, gives it back |
| `rt_entry_move(entry, region)` | the resource moves to a place in another region |
| `rt_entry_hand(entry, region)` | the same when code of another task goes on with it: what it captures, what goes into a channel, the result of a task. A task in the entry gets a new owner, see `rt_task_hand` |
| `rt_region_deal(parent, regions, count, step)` | the free pieces of the parent go to the records of the units of a parallel loop, in turn; joining them brings back what is left. So a list whose elements are replaced in loop after loop does not let its region grow |
| `rt_region_give(region, address, size)` | `keeps`: a whole piece comes back, with the size that was asked for: the last piece of the chunk moves `cur` back, everything else goes into lists by size that only the slow path of `rt_region_more` looks at. An end alone goes back with `rt_region_grow` to a smaller size |
| `rt_region_grow(region, address, old, new) -> address` | a buffer grows: in place when it is the last piece of its chunk and there is room, otherwise new memory, copy, `give` |
| `rt_after_fork()` | in the child of a fork: forgets the threads of the pool, keeps all memory. Fork only outside of parallel loops; of the tasks that nobody has begun the child has those of the thread that called fork |
| `rt_memory_limit(bytes)`, `rt_memory_keep(bytes)`, `rt_memory(what) -> bytes` | the most that is taken from the system for regions, 0 = no limit; how much of it stays when it is free; what = 0 taken now, 1 the most so far, 2 in use by regions, 3 free |
| `rt_block_of(address, out) -> 0, 1`, `rt_block_hook(fn)`, `rt_fail_hook(fn)` | for the GPU library: the block around an address (start, size, address of its word); `fn(word, block, bytes)` is called before a block whose word is not 0 goes back to the system; `fn()` is called on the thread of a task that fails, when its tasks have ended and before its regions go |
| `rt_debug(flags) -> flags before` | 1 = memory is filled with 0xA5 before it is handed out and when it comes back: tests of the compiler find dangling addresses and values that were never written. To be called before other threads run |

**Whose region.** A region is linked to the task that began it, when it takes its first chunk. A task that fails frees the regions it began and no others. The record stands in a frame or is that of the task; the list is sorted by address, so inside of a
frame the records of inner loops lie below those of outer ones, then entering takes one step and resources close in the right order also after a failure. A function frees its regions before it returns. When one is left the process ends with a
message, because the list would lead into a dead frame.
Shared values (`Mutex`, `Channel`, `Once`, `static`) have a region of their own inside of the value; bit 0 of `total` marks it: it is linked to no task, and compiled code uses it only while the lock of the value is held.

**Replacing a map entry.** A typed assignment to the entry lets the compiler preserve live copies and views and return unused buffers to the region.
The native predicate `mem.plain<T>()` normally excludes memory, views and resources. With `allow_memory: true` it still excludes resources anywhere in `T`.
Entries containing a file, channel or task keep their move and drop operations. The two forms of the predicate share the `plain` builtin.
An older compiler gives the stricter answer for either form.

**Sizes.** The compiler compares a count once, unsigned, with 2^47 divided by the size of an element, before it multiplies: this covers negative counts and the product. `rt_region_more` refuses sizes above 2^47 (kind 13) all the same.
Chunks stay warm: a reset or freed chunk goes to the cache of the thread, never back to the system on a hot path (a fresh 16 KiB page costs about 600 ns).

Chunks come from a cache of the thread (last freed first), then from a shared pool, then from the system. Blocks of
1 MiB aligned to 1 MiB are the unit taken from the system, so `address & ~(1 MiB - 1)` finds the header of the block of any
small chunk; larger chunks have a block of their own, also aligned to 1 MiB. On x86-64 a piece of 128 KiB or more does not begin right behind the header (docs/x64.md, "Where large arrays begin"). The header keeps a word for the GPU library
(the object that makes the block visible to the GPU). Memory is kept while the process runs, up to a limit; above it is
returned to the system. A limit for the whole process can be set (`rt_memory_limit(bytes)`).

## 2. Tasks and failures

`rt_run(task, fn, env) -> status` calls `fn(env)` (Rush convention, one address, no result) on the current thread as the
root of a task: 0 = finished, 1 = a check failed. A trap returns to the nearest `rt_run` of the thread; nothing is
unwound in between, the regions of the task are freed by `rt_run`.

Task record, 1008 bytes, 16 aligned:

| offset | field | |
| --- | --- | --- |
| 0 | region | 48 bytes: the region of the task |
| 48 | state | 0 new, 1 running, 2 finished, 3 failed (32 bits, atomic) |
| 52 | waiters | 32 bits, of the runtime |
| 56 | fn, env | what a pool thread calls |
| 72 | next | link of the pool |
| 80 | trap | 848 bytes, record of a failure |
| 928 | | scope, queue, rights: of the runtime |

Record of a failure: u32 kind, u32 forms of the values, u64 address of the site row (0 = none), i64 left, i64 right, u64 pc, u32 number of callers, at 48 return addresses of the inner 24 and the outer 8 callers, at 304 u32 length
and up to 540 bytes of the text of `rt_panic`. It is complete in itself, but the information block of the code must still be known when its text is made.

`rt_run` takes a record in the frame of the caller. A started task is made by `rt_task_new`, so its record lies in its own region and goes with it.

**Scopes.** A task ends before the scope does in which it was started. A scope is a record of 48 bytes, 16 aligned, in the frame of the function; what stood there does not matter. `rt_run` and the pieces of `rt_par` have one of their own.

| routine | |
| --- | --- |
| `rt_scope_begin(scope, deadline)` | tasks that are made from now on belong to this scope. Everything in it is asked to end at the deadline, a time of `rt_now`, the largest `int` = never; it is never later than that of the scope around |
| `rt_scope_end(scope)` | before the function returns or the block ends, and before its regions are freed: waits for all tasks of the scope, running those that nobody has begun. Scopes end in the opposite order of their beginning |
| `rt_task_new() -> task` | a record in the first chunk of its own region, almost 3 KiB of the chunk are left. It belongs to the innermost scope. The caller allocates there what the task gets along, sets `fn` and `env` |
| `rt_spawn(task)` | a thread of the pool will run it. From now on the caller leaves the region alone |
| `rt_join(task) -> status` | waits until it has ended: 0 finished, 1 failed (then `rt_trap_pass(task + 80)`). If nobody has begun it, the caller runs it. The region belongs to the caller now: `rt_region_join(home, task)` takes over the result with its memory |
| `rt_task_drop(task)` | the variable of the task ends: after `rt_join` its memory goes back; before, nobody holds the task any more, and its memory goes back when it ends. A task whose value is never used is dropped at once. A record that an entry of a region names stays until that entry is closed, also when the scope of the task has ended or its code has failed: then the scope waits for the task, and `rt_task_drop` gives the memory back |
| `rt_task_hand(task)` | the caller gives the number of a task it has started to another task, which may join or drop it on any thread. The scope that started it still waits for its end; its memory belongs to the new holder. A failure is reported by `rt_join` of the holder, or in the scope of the one who drops it without a join |
| `rt_is_finished(task) -> 0, 1` | |
| `rt_cancel(task)` | asks it to end, with everything it has started: what it does in `rt_wait` or for a descriptor ends at once, tasks that it has not begun yet still run |
| `rt_cancelled() -> 0, 1` | somebody has asked the running code to end, or a deadline has passed |
| `rt_deadline(time) -> time` | the earlier one of this time and the deadline of the scope, for calls that sleep somewhere else |

So a function with `spawn` begins a scope before the first one and ends it before each `ret`; `scope { … }` is a pair around the block; a loop that starts tasks for ever keeps nothing. A task is no entry of a region.
Only the code that started a task joins or drops it; another task may ask whether it has ended.

**Failure with children.** A task that fails gives its locks back, asks everything in its scopes to end (what has not begun never will), waits for it, closes its resources and frees its regions, in this order. A child never reads memory of a parent that has ended.
When a started task fails and somebody holds it, `rt_join` tells. When nobody does, its scope fails: everything in the scope is asked to end, and the code of the scope fails with the record of the task that was the first, at its next `rt_spawn` or `rt_join` or at the end of the
scope. If the code fails before that because its waiting was ended, the failure of the task is reported all the same: it was the reason.

`rt_region_own() -> region`: where the running code takes memory that lives as long as its task. `rt_region_use(region) -> before` names another one for this
thread, 0 = that of the task: pieces of a parallel loop run for the task that waits, so each has a region of its own. A run frame begins without one and puts the
old one back, also after a failure.

How a check fails: the cold code of the check is `bl _rt_trapped` (in a function without a frame record
`mov x16, x30` stands in front). `rt_trapped` keeps all registers, finds the row of the table by its return address,
reads the operands from the registers the row names, fills the trap record, collects the callers from the chain of frame
records and goes to the nearest `rt_run`. `rt_panic(text, n)` fails with a text, `rt_fail(site, left, right)` like a check with this site row (for checks that ran on the GPU), `rt_trap_pass(trap)` with the
record of another task. Stack overflow is found by 1 MiB of addresses without memory below every stack and a
signal handler with its own stack, kind 14. No frame is larger than 64 KiB (the front end puts larger arrays into the region of the
function), so none can step over them. Every other machine fault ends the process with a message and the status of the signal, also inside of
`attempt`: a rule of the language is already broken then.

`rt_trap_text(trap, buffer, capacity) -> length` writes the message, `rt_trap_message` only `index 12 is outside 0..10`, `rt_trap_place` only `prices.rush:14` (or nothing), for an `Error`. A text that does not fit is cut between two characters.

```
error: index 12 is outside 0..10
  --> prices.rush:14:9 in at
   |  total += prices[i]
   = i = 12, prices.len = 10
  called from report at prices.rush:30:5
  called from main at prices.rush:41:3
```

| kind | first line |
| --- | --- |
| 1 index, 10 slice bounds | `index 3 is outside 0..2`, `slice bound 3 is outside 0..=2` |
| 2, 3, 4 sum, difference, product | `addition overflows: 3 + 2`, `subtraction overflows: 3 - 2`, `multiplication overflows: 3 * 2` |
| 5 division, 6 conversion | `division by zero`, `3 does not fit the target type` |
| 7, 8, 9 | `assertion failed`, `contract not met`, `code marked as unreachable was reached` |
| 11 negation, 12 shift | `negation overflows: 3 has no positive counterpart`, `shift count 3 is outside 0..2` |
| 13, 14 | `out of memory: 3 bytes were requested, the limit is 2`, `stack overflow` |
| 15, 16 | `there is no value`, `check failed`, or the text of `rt_panic` |

**Shared values.** What a `Mutex`, `Channel`, `Once` or `static` holds has a header of 80 bytes in front of it, 16 aligned: 0 lock and 4 a word of the lock, 8 who holds it, 16 link, 24 a word of 32 bits for the library, 28 a word of the lock, 32 the region of the value,
whose `total` begins as 1. All other bytes of a new one are 0.

| routine | |
| --- | --- |
| `rt_lock(value)`, `rt_unlock(value)` | to change the value: nobody else is inside |
| `rt_lock_read(value)`, `rt_unlock_read(value)` | to read it: several tasks may be inside. A writer that waits stops new readers, and readers that wait have their turn after the next writer. When the compiler counts less than about 100 operations in the closure it takes `rt_lock` also for reading: counting readers costs more than that when many meet. One task reads at most 8 values at the same time |
| `rt_lock_reset(value)` | for `m.reset(…)`: as `rt_lock`, also after a failure; the region of the value is empty then, the caller makes a new value and calls `rt_unlock` |

A task that fails inside of `rt_lock` marks the value: every later lock fails with "a task failed while it changed this value" until the reset. One that fails while it reads leaves no mark. A task that is inside already and locks again fails with "this task holds the lock of the value already".
Nobody waits in `rt_wait` or for another task while it is inside. A channel does it like this: `rt_lock; while empty { n = word; rt_unlock; rt_wait(word, n, -1); rt_lock }; take; rt_unlock`, and whoever puts something in adds 1 to the word while it is inside and calls `rt_wake` afterwards.

## 3. Information block

Read-only data the image writer puts next to the code; `rt_image_add(block)` makes it known (1, or 0 = no block or no more room),
`rt_image_remove(block)` forgets it. Little endian; offsets are counted from the start of the block, which stands at a multiple of 8, and so
does every table. Only sites that a trap row refers to are in the block. File 0 is the unknown one, its name is empty.

| offset | |
| --- | --- |
| 0 | u64 magic `RUSHINF1` |
| 8 | i64 distance from the block to the first byte of code |
| 16 | u64 bytes of code |
| 24 | u32 number, u32 offset of the trap rows |
| 32 | u32 number, u32 offset of the line rows |
| 40 | u32 number, u32 offset of the function rows |
| 48 | u32 number, u32 offset of the site rows |
| 56 | u32 number, u32 offset of the file names (u32 string each) |
| 64 | u32 offset, u32 bytes of the strings |

Trap row, 16 bytes, sorted: u32 return address (offset in the code), u32 site + (leaf << 31), u32 left, u32 right (codes `L_*` of `compiler/obj.r`, kind + number << 8; the runtime also knows 7, 8 and 9 = `i32`, `f64` and `f32` at sp + number).
Line row, 16 bytes, sorted: u32 return address, u32 line, u16 column, u16 file, u32 context (0 = none). Checks have one only when their code was expanded.
Context row, 16 bytes: u32 context of the call that was expanded, u32 its line, u16 column, u16 file, u32 name of the function it called. Its table (count, offset) stands behind that of the strings.
Function row, 12 bytes, sorted: u32 start, u32 size, u32 name.
Each 32-byte site row starts with a u16 kind and a u16 flag (1 for a named tensor dimension comparison, otherwise 0).
The following u32 fields are file, line, column, text, name of the left operand, name of the right operand and 0.
The flag changes the message for kind 10 without changing the kind reported to the program. Checks that run
somewhere else have a block without code, as in the data of a GPU kernel; there the last number is the offset of the row in its block.
A string is u32 length and its bytes; a string number is its offset from the start of the strings, 0 = the empty string.

## 4. Threads

A pool of one thread per performance core and one per efficiency core, started at the first use. The environment variable `RUSH_THREADS` sets another number.

| routine | |
| --- | --- |
| `rt_threads() -> n` | threads that work at the same time, the caller included |
| `rt_threads_set(n)` | 1 = loops stay on the calling thread, and tasks run one after the other: when this thread waits for them, or while it sleeps. Only while nobody uses the pool |
| `rt_threads_stop()` | ends the threads of the pool; the next use starts new ones |
| `rt_par_regions(fn, env, n, grain, threads, regions, count)` | `rt_par_on` for rounds that take memory: `regions` is a row of `count` zero records; a piece takes those of its number (`from / grain`), sets bit 0 of their total and names one with `rt_region_use`. The caller joins them behind the loop in the order of the rounds. After a failure they are freed here, resources closed, before the failure goes on |
| `rt_par(fn, env, n, grain)` | calls `fn(env, from, to)` (Rush convention) for pieces that together cover 0..n, each `from` a multiple of `grain`, on several threads; returns when all are done, and the tasks they have started. Inside a piece `rt_par` runs in place. The order of the pieces is not defined. After a failure rounds above it are given up and all below it are still done, so the calling task fails with the first failing round in the order of the loop, whatever the threads did. With bit 62 of `grain` set the threads flush subnormal `f32` to zero while they run pieces (kernels on the CPU) |
| `rt_par_on(fn, env, n, grain, threads)` | the same with at most so many threads, the caller included; 0 = no limit |
| `rt_worker() -> i` | number of the current thread in the loop that runs, 0..rt_threads(), also below `threads`. Two pieces that run at the same time have different numbers: room for one accumulator each. 0 outside of loops |
| `rt_wait(address, expected, nanoseconds) -> 0, 1, 2` | sleeps while the 32 bits at the address are `expected`. 0 = woken, or the value differs, or nothing at all: look again; 1 = time is over; 2 = the task was asked to end. Less than 0 nanoseconds = no limit. A deadline of the scope counts as well |
| `rt_wake(address, all)` | one thread that sleeps there, or all of them |
| `rt_ring_put(ring, value, wait)`, `rt_ring_take(ring, to, wait)` | a value of up to 8 bytes goes into the ring of a channel or out of it. 0 done, 2 full or empty, 10 the same, but somebody who claimed before we asked to be woken is about to change it: sleep for a short time only, 3 closed; + 1: one of the other side has to be woken, + 4: one of the own side. `wait`: 0 the caller does not wait, 1 it will sleep when this fails, 2 it has slept and tries again. On arm64 a first blocking put or take can pass 3 for a bounded poll with no waiter registration. A negative put result names an absent page (complement of the absolute page number). The caller supplies the page and retries with the same wait mode. A shared slot there exchanges its state and value together. Closing it leaves the last value available. Nobody waits for a task of its own side, so with more tasks than cores none is held up longer than the one whose place it needs |
| `rt_ring_write_span(ring, out, min, max)`, `rt_ring_read_span(ring, out, min, max)` | arm64 only. Claim one complete block whose length lies in the inclusive interval. On failure return 0 without changing any cell, position or output word. On success write the release value and word count to `out[0]` and `out[1]` and return the first payload address. The default stride is 8. Narrow transfers use the format below. Store the release value with release ordering 8 bytes before the returned base. No checks, calls or exits can intervene. |
| `rt_ring_look(ring, room)` | The usual polling limit is 50 microseconds. A shared single slot on arm64 uses 3.125 microseconds. On Darwin arm64 a reserved one-way slot polls for up to 100 microseconds, then yields to the scheduler up to 32 times and checks the slot after each yield. A ring with at least 256 physical places there may poll for up to 200 microseconds once both sides have tried group transfers. Return 1 to retry or 0 to sleep |
| `rt_ring_leave(ring, room)` | a task that waited for a value (0) or for room (1) was asked to end |
| `rt_ring_guard(ring, enter)` | arm64, inside the ordinary allocator mutex. With `enter=1` disable moves by group claims. With `enter=0` enable them again. |
| `rt_ring_reuse(ring, first)`, `rt_ring_page(entry, page)` | arm64, under the channel's directory lock. Return the oldest page, reset for `first`, if fully released, or zero. Publish an initialized page at `entry` with a release store. |
| `rt_ring_close(ring)`, `rt_ring_len(ring)` | nothing more is put in; values in it at some moment of the call |
| `rt_yield()`, `rt_spin()` | other work goes first; one round of a loop that waits for a word to change |
| `rt_block_begin()`, `rt_block_end()` | around calls that may sleep: the pool may start another thread meanwhile |
| `rt_stalls(on)` | see below |

An arm64 ring with 2 to 31 places uses one block. From 32 to 255 places,
the first block takes half the capacity rounded down to a multiple of 16.
The second holds the rest. The two blocks start on separate cache lines.
Larger rings round the number of places
up to a power of two and use blocks of 128. The header ends at byte 384.
The low byte at 296 is the first block size minus one. A zero selects
interleaved turns and values, as on x86-64 and in the interpreter.
The interpreter also accepts native IR. Old IR can still ask for the original
16-byte stride. Those optional claims return 0 and use single operations.

Each block stores the turns first and then the values in the same order.
The last turn immediately precedes the first value. The word at byte 304
records how many padding words precede the last block of a short ring.
A single slot never reads this field. Larger rings already have aligned payloads.
On short rings, the receiver waits for the release before prefetching
the payload. Prefetch hints never establish visibility or claim cells.

For capacities above 65,536 through 2^31 on arm64, bit 8 of the word at 296
selects a directory after the header. Each entry points to 8,192 places
in whole blocks. Entries start at zero. A missing page stops a scan and
no claim crosses the page boundary. Only a producer can request a new page.
It has yet to claim its position. While holding the directory lock, it checks
that another producer has not already supplied or retired this page.

The allocator runs under the channel mutex. The word at 320 controls
whether a group can help install a page. Zero leaves the directory with
the allocator, one allows help, two means a producer is moving a page.
A group can change one to two, recheck its position and the missing
entry, and move a released page. It returns the word to one before
retrying or falling back. This path cannot allocate, wait for the other
endpoint or call user code. The allocator disables help before touching
the directory, waiting only for an active move to finish.

The word at 312 holds the absolute start of the oldest live page. Once
every turn there has been released, the page can supply the next missing
one. Check the last release of each complete group or all its individual
turns. The consumer counter alone only proves that values were claimed.
At an absent page producers cannot wrap and claim the old page while it
is being checked. Retire the old pointer, initialize the turns for the new
absolute positions and publish the new pointer. A single release mark
initializes each recycled block. Clear its interior if it was released
individually, as some turns may name positions on a later lap. A whole
block release leaves only older numbers inside. Storage stays in the
channel's region. A stale scan can still read turns but can never claim
a stale counter. Acquiring the counter also orders directory changes
made before earlier claims. An absent logical predecessor has already
been drained. Wider channels keep using the list queue.

A writer must have both physical space and room under the requested capacity.
If the ring has spare places after rounding up, a block must also see completed
reads for the previous logical window. It can span two groups. A single operation
may rely on a completed group for any of its positions. A physical group alone
never grants extra logical room. A failed group attempt keeps the scalar path.

On arm64 the compiler may reserve two single-slot rings together when a single spawned
task captures both local handles. The reservation alone allows multiple senders and
receivers. A task owns the 464-byte block. Its first base
is 64-byte aligned and the second is 48 bytes later. Relative to each base, the state and
value use bytes 0–15, the direction and close word uses 16–23, the VM read counter uses
128–135, and the mask, capacity,
waiter counts, group flags and block width use 256–303. The VM also uses two turns with values at 384–415.
These ranges must stay disjoint between the two bases. Both state pairs are 16-byte aligned.

For a one-way slot, bit 0 at offset 16 is set before publication. Only the producer
can close it, by setting bit 62 there. The producer writes the value before publishing a
full slot at offset 0. The consumer reads it before returning an empty slot. Each transfer
uses release and acquire ordering. After observing close on an empty slot the consumer
checks again for a final publication. On each side the only waiter registers before
rechecking the slot. The other side checks the waiter count after publishing the change.
Both pairs use a release store followed by an acquire load to prevent a missed wake.
Cancellation removes the registration as on shared slots.

A proven one-way slot is installed at construction, before either task can
access it. With a larger or dynamic capacity this requires a proof of
alternating transfers in both directions (see `docs/ir.md`). An ordinary
shared reservation starts with a negated address in `Channel.place`.
The first operation under the creation lock publishes the positive address if the
effective capacity is still one. Otherwise it allocates an ordinary ring. Zero means
no reservation. A failed reservation never forces a new chunk. Ordinary rings have
128-byte alignment.

A claim starts at the first position of a block. The word at byte 288 records which sides
have tried a group, bit 0 for sending and bit 1 for receiving. These are hints. Each successful claim
checks all turns or a group mark and moves the whole counter with a compare and swap. A waiter mark
on that counter forces the original single operation, as does a close on the sending side.

The last turn with bit 63 set publishes a whole group. Individual operations still take one position at
a time. The skipped turns are older than the next turn needed there. The last turn cannot be replaced
until the corresponding side has claimed through the last position, so it remains valid for the suffix.
An ordinary last turn gives no such guarantee. Earlier claims may still be in flight.

**Narrow groups on arm64.** A caller that can handle narrow groups supplies `1 << 62`
as `min`. Older implementations reject this oversized minimum and the caller uses its
single-message path. For a group of `n` words with base `p`, a narrow writer stores
unsigned 32-bit values starting `4*n` bytes after `p`. It sets bit 62 of the published
turn. Full-width groups keep this bit clear. A reader requests both formats and checks
bit 62 of `out[1]` before interpreting the count. The read release always uses the
original turn at `p - 8` (byte offsets). A caller that only accepts full words cannot
claim a narrow group.

The scalar path caches the width with the end of the ready interval. The compare
and swap still claims just one position. With `r` values remaining, including this
one, the word is `4*r` bytes beyond its ordinary address. This is inside its own
slot or a later slot of the same block. A writer must reclaim this position before
it can reclaim a later one on the next lap. That requires the release after the
load. No extra storage, counter transitions or changes to logical capacity are needed.

A thread that waits for a task runs others that belong to it meanwhile, never foreign ones: those could wait for something the thread itself holds.

**When nobody can go on.** If every thread of the process sleeps without a limit in `rt_wait`, `rt_join`, a lock or at the end of a scope for about a second, and nothing can wake one of them any more, the program ends with status 101 and says who waits where:

```
error: every task waits for another one, nobody can go on
task 1 waits for task 2
  --> prices.rush:50:9
task 2 waits
  --> prices.rush:61:5
```

A program that gives functions to other libraries, which may call them from threads of their own at any time, turns this off with `rt_stalls(0)`.

## 5. Start, output, rest

The image writer makes a start routine: x4 = address of the information block, x5 = entry of the program
(`fn() -> i64` in the Rush convention), branch to `_rt_start(argc, argv, envp, apple, info, entry)`.
`rt_start` sets the signal stack, runs the entry as a task, writes the message of a failure to standard error (status 101),
flushes the output, returns the status.

| routine | |
| --- | --- |
| `rt_out(address, n)`, `rt_flush()` | buffered standard output, safe from several threads; flushed at the end, before reading standard input and on a trap |
| `rt_err(address, n)` | standard error, not buffered |
| `rt_in(address, n) -> bytes` | standard input, 0 = its end, negative = minus the number of the error. Writes the output first |
| `rt_argc()`, `rt_argv(i) -> address of a C string`, `rt_env(name)` | |
| `rt_args(count, list)` | what these two say from now on, for programs that the compiler runs in its own process |
| `rt_proc_exit(status)` | the process ends now, the output is written; does not return |
| `rt_now() -> ns` monotonic, `rt_wall() -> ns` since 1970, `rt_cycles()` | |
| `rt_random(address, n)` | from the system, a failure is a trap |
| `arc4random_buf(address, n)` | native macOS map seeds, 8 bytes on a retry or 16 for a new index |
| `rt_map_seed(address)` | native macOS arm64, writes 16 fresh bytes for a new map index |
| `rt_test_print(i64)`, `rt_test_print_f64(f64)`, `rt_test_alloc(bytes) -> address` | used by tests of the IR: a number and a line end; bits of the float in hex |

On macOS arm64 a thread record has room for 32 map seeds. The runtime
fills the buffer with `arc4random_buf` and clears each pair of words when
it is taken. In the child of a fork it clears every inherited buffer.
Without a thread record it asks the system directly. This storage is
separate from the chunk cache and leaves the record size unchanged.

Symbols of the runtime are listed in the section `__DATA,__rt_syms` (address of the name, address of the routine), so
that code made in memory can be bound without the dynamic linker: `rt_symbol(name, length) -> address or 0`, the name without the underscore of C.

The image writer drops what nobody reaches. For that every object file of the runtime needs `.subsections_via_symbols`, which divides it at its
global symbols; local labels belong to the function in front of them, and functions that refer to each other through local labels stay
together. The section `__rt_syms` is dropped as well unless something reaches its borders (`section$start$__DATA$__rt_syms`). Every C function
that is left costs a program about 60,000 instructions of the dynamic linker at its start, whether it is called or not.

## 6. Signals and streaming mode (SME): a safety rule

Measured on macOS 27.3 (SP/research/w-gpu.md, section 4.4): when a signal handler interrupts code in streaming mode,
every Z register comes back with its low 128 bits only; ZA and the predicates survive. Nothing reports it. Apple's own
matrix product returns wrong numbers under a timer signal of 100 Hz. Therefore:

- Threads of the pool block all asynchronous signals for their whole life. Only SIGILL, SIGTRAP, SIGFPE, SIGBUS and
  SIGSEGV stay open.
- Handlers of those faults may be entered in streaming mode: they start with `smstop` when the machine has SME.
- `rt_signals_block(save)` and `rt_signals_restore(save)` (save = 8 bytes) wrap long streaming sections on threads that do
  not belong to the pool. A kernel wraps a whole product, not each block (the pair costs about 0.2 microseconds).
- A streaming section is a leaf: no calls, no traps inside. `smstart` and `smstop` zero all v registers, d8 to d15 included.

Kernel shape that wins on this chip (same report, 4.2 and 4.5): 16 x 64 blocks with one four-register load of the B panel
and four FMOPA per step reach 1875 GFLOPS on one core at depth 1024 and 1124 at depth 64; keep the B panel in the L2 cache
(4 MB); do not store from the core beside the streaming loop; below about 64 x 64 NEON is faster; one SME unit per
cluster, so two threads for the 12 performance cores. f16 and bf16 are not faster than f32, i8 is twice as fast, f64 four
times slower. Byte exact layouts of quantised blocks are in section 5.6 of the report.

## 7. Two systems

One source for macOS and Linux, both on ARM64. Files are written with the names of macOS.

| file | |
| --- | --- |
| `os.inc` | names of the C library, numbers, sections, addresses, the record of a thread, signals: macros and constants with two forms |
| `macos.S`, `linux.S` | what a system does in its own way: errors, sleeping, memory, facts about the machine, clocks, texts of floats |
| `macos_sys.S`, `linux_sys.S` | the same below the system layer: files, queues, programs |

Each of these is empty on the other system. Everywhere else: `ADDRESS reg, name`, `FETCH reg, page, name`, `ZEROS`, `SHARED_ZEROS`, `TEXTS`, `CONSTANTS`, `VARIABLES` instead of the spellings of one assembler; a macro argument
with spaces stands in parentheses; an address has up to 48 bits (`ADDRESS_BITS`). `tests/linux/names.rush` finds names of macOS that are left over.

- **Numbers of errors are those of macOS everywhere.** `rt__errno` and `rt__error_own` translate; an error that macOS does not have is its number + 500.
- Linux: futexes for sleeping and locks; the record of a thread is a thread variable (`rt__own`); a memory block is aligned by mapping more and cutting; signals from outside are blocked in workers but for those glibc needs.
  A waiting worker spins with `isb`, because `wfe` ends there only every 100 microseconds. Fast and slow cores are not told apart. `rt_cycles` gives 0.
- The number of threads is that of the cores this process may use, and not more than its container allows (`cpu.max`); the memory is that of the container.
- Generated code for Linux stores nothing below `sp`, because handlers of signals write there, and passes arguments of variadic C functions in registers.
- Kernels use instructions beyond ARMv8.2 only when `rk_features` found them; `PLAIN_CPU` builds the plain forms for a test on macOS.

**Windows on x86-64** has a source of its own, `runtime/x64`, with the same contract. The records are shared: `runtime/layout.inc`. Arguments are in rdi rsi rdx rcx r8 r9, results in rax, as in compiled code (docs/x64.md); only `windows.S` and `windows_*.S` call functions of
Windows, in their convention. Start: `rt_start(information block, entry)`, without the arguments of C. Network, `sql`, `window` and the GPU are missing there, and a program that asks for them is not linked (docs/windows.md).

- There is no C library: `memmove` and `memset` (`copy.S`), `fmod` and `fmodf` for `%` of floats (`remainder.S`) belong to the runtime. The functions of `std.math` are written in Rush 2 and need nothing else.
- Status: eight bits of what the program gives, as on the other systems; 101 after a failed check, 1 when the output could not be written, 141 without a message when nobody reads it any more, 134 after a fault of the runtime or on a processor
  without x86-64-v3, the code of Windows (`0xC0000005`) after any other fault.
- Whatever takes a lock or calls Windows touches 16 KB of the stack first (`PROBE`), so the stack ends in our own code, where `attempt` can catch it. A stack that still ends inside of Windows ends the process with the message and 101.
- The word of a lock (`lock.S`) counts who waits, readers and writers, 10 bits each, because `WakeByAddress` does not say whether anybody was woken. So there are at most 900 threads beside the first. `tests/rt/lock_model.rush` is about the lock of ARM64 only.
- The stack is there from the start (8 MB). Below it lies an area that nobody may touch; after an overflow the clean-up runs on a stack of its own.
- A program may take three quarters of the memory of the machine, or as many megabytes as `RUSH_MEMORY_MB` says.
