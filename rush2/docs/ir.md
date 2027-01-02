# RIR: the intermediate representation of Rush 2

Contract between the front end (typed tree to RIR), the optimiser, the back ends, the image writer and the
runtime. `compiler/rir.r` (store and builders), `compiler/rirtext.r` (text form) and `compiler/cfg.r`
(order, dominators, loops, verifier) are the authority; this file explains what they mean.

## 1. Values and types

| type | meaning | register |
| --- | --- | --- |
| `i32` | 32 bits; the upper half of the register is not defined; booleans are `i32` 0 or 1 | W |
| `i64` | 64 bits; addresses are `i64` | X |
| `f32`, `f64` | IEEE binary32, binary64 | S, D |
| `v` | 16 bytes; the lane shape belongs to the operation: `16b 8h 4s 2d` | Q |

Signedness belongs to the operation. Memory formats (`u8 i8 u16 i16 u32 i32 i64 f16 bf16 f32 f64 v`) exist
only in loads and stores. Structures and enums do not exist here: the front end splits them into scalars;
what does not fit lives in a `slot`.

SSA form: a value is defined once and dominates its uses. Phis stand first in a block.
Every operation is total: no input makes the machine misbehave (addresses of loads and stores excepted).

## 2. Text form, by example

```
data @msg align 1 "hello\0a"                      ; read only bytes, \HH is one byte in hex
data @tab align 16 x"0001ff"                      ; the same in hex
data @state align 64 rw zero 4096                 ; writable, zero at start
data @table align 8 x"00000000000000000000000000000000" ptr 0 @f ptr 8 @g   ; addresses inside data

func @dot(i64, i64, i64) -> (f64) reads {         ; types of parameters and results, attributes
b0:                                               ; the first block is the entry and has no predecessors
  %0 = param.i64 0
  %1 = param.i64 1
  %2 = param.i64 2
  %4 = const.f64 0                                ; a float constant is written as the integer of its bits
  jmp b1
b1: independent                                   ; fact about the loop with this header
  %5 = phi.i64 [b0 0] [b2 %12]                    ; literals become constants
  %6 = phi.f64 [b0 %4] [b2 %11]
  %7 = icmp.lt.i64 %5, %2
  br %7, b2, b3
b2:
  %8 = load.f64 %0[%5*8+0] ro                     ; base[index*scale+offset] flags
  %9 = load.f64 %1[%5*8] ro tag 3
  %11 = fma.f64 %8, %9, %6
  %12 = add.i64 %5, 1
  jmp b1
b3:
  ret %6
}
```

Numbers in a file are only names. `;` starts a comment. A literal may stand for any operand and becomes a constant of the type the
operation takes: `sitof.f64.i64 5` converts an `i64`, `sext.i64 -3` an `i32`; floating point literals are the integers of their bits.

| form | operations |
| --- | --- |
| `%r = op.ty %a, %b` | `add sub mul and or xor shl shr sar ror sdiv udiv srem urem smulh umulh smin smax umin umax`; `fadd fsub fmul fdiv fmin fmax` |
| `%r = op.ty %a` | `neg not clz ctz popcnt bswap rbit abs sext8 sext16 zext8 zext16`; `sext.i64 zext.i64 trunc.i32`; `fneg fabs fsqrt ffloor fceil ftrunc fround`; `fext.f64 fcut.f32` |
| `%r = op.ty %a, %b, %c` | `fma` = a*b+c, `fms` = a*b-c, `fnma` = c-a*b (one rounding); `select.ty %cond, %a, %b` |
| `%r = op.ty %a, %b, site N` | `saddt ssubt smult uaddt usubt umult`: trap when the exact result does not fit |
| `%r = op.to.from %a` | `sitof.f64.i64 uitof.f32.i32 ftosi.i64.f64 ftoui.i32.f32 bits.i64.f64` |
| `%r = icmp.cc.ty %a, %b` | `eq ne lt le gt ge ult ule ugt uge`, result `i32`; `fcmp` with `eq ne lt le gt ge` |
| `%r = load.fmt %a[...]` | narrow integers give `i64` (`load.u8.i32` gives `i32`), `f16` and `bf16` give `f32` |
| `store.fmt %v, %a[...]` | narrow integers take the low bits of `i32` or `i64` |
| `mcopy %to, %from, %n`, `mfill %to, %byte, %n` | `n` is `i64`; `mcopy` works for overlapping areas |
| `%r = aload.ty %a`, `astore %a, %v`, `%r = aadd.ty %a, %v` | also `aand aor axor aswap`, `acas %a, %expected, %new` gives the old value; `fence` |
| `chkidx %i, %n, site N` | traps unless 0 <= i < n |
| `extent %p, %n, SIZE` | a statement without code: the `n` elements of `SIZE` bytes from `p` on are valid memory; see below |
| `chk %c, site N` | traps when `c` is 0 |
| `%r = slot.i64 BYTES align N` | address of an area in the frame, always the same one |
| `%r = addr.i64 @name` | address of data or a function; a name the module does not define is a C symbol |
| `%r = call.ty @f(%a, %b) attrs` | first result; `%s = proj.ty %r, 1` gives the second and so on; no result: `call @f(...)` |
| `%r = callp.ty(%address, %a, %b)` | Rush convention through an address; the `proj` of all further results up to the last one that is needed stand directly behind it, in order, used or not: they tell the types and with them the registers |
| `%r = callx.ty @c_name(%a, %b) attrs vararg N` | C convention; N = number of fixed arguments of a variadic function |
| `br %c, bT, bF` · `jmp b` · `ret %a, %b` · `switch %x, bDefault [0 b1] [7 b2]` · `trap site N` · `unreachable` | ends of blocks |

Exact meaning where machines differ:

- A condition (`br`, `select`, `chk`) is an `i32`; every value but 0 is true. Comparisons give 0 or 1.
- Shift counts are taken modulo the width. `clz(0)` and `ctz(0)` are the width.
- `sdiv`: x/0 = 0, MIN/-1 = MIN. `srem`: x%0 = x, MIN%-1 = 0. `udiv`, `urem` in the same way. They never trap.
- `add sub mul neg abs` wrap.
- `ftosi`, `ftoui` round towards zero, saturate, NaN gives 0. `sitof`, `uitof`, `fcut` round to nearest even.
- `fmin`, `fmax`: IEEE minNum and maxNum (a number wins over a quiet NaN; -0 < +0). `fround`: ties to even.
- `fcmp.ne` is true for NaN, all others are false.
- No operation is contracted, reassociated or flushed to zero (exception: functions marked `ftz`). NaN payloads are not specified.
  The front end writes every `fma` that the language defines; no pass makes or splits one.
- `undef` is any value, the same at every use.
- The length of a `chkidx` is never negative, so one unsigned comparison decides.
- `select` and `undef` exist for `v`, `const` does not: a constant vector is a `vsplat` or read only data.

Phis have one pair per incoming edge. If a block leads twice to the same place, both pairs carry the same value (or equal constants).
Blocks that cannot be reached may stay in a function; their edges do not count, no phi has a pair for them.

Vectors (`%r = op.v.SHAPE ...`):

| operations | notes |
| --- | --- |
| `vsplat` | from `i32` or `i64` (low bits) for 16b 8h 4s, `i64` for 2d, `f32` for 4s, `f64` for 2d |
| `vext.TY.SHAPE %v, LANE` | TY `i32` or `i64` (zero extended), `f32` for 4s, `f64` for 2d; lanes count from 0, the lowest bytes |
| `vins.v.SHAPE %v, %scalar, LANE` | the scalar as for `vsplat` |
| `vadd vsub vmul vmla vand vor vxor vnot vneg vabs vbsl` | `vmla` = a*b+c; `vmla` not for 2d, `vmul` for 2d only on x86-64 (see `ve_wide_products` in `compiler/opt_vec.r`); `vbsl %mask, %set, %clear` |
| `vshl vshr vsar %v, COUNT` | COUNT is a number from 0 to the width of a lane - 1 |
| `vcmeq vcmgt vcmge vcmhi vcmhs` | lanes of ones or zeros; hi, hs are unsigned |
| `vsmin vsmax vumin vumax` | not for 2d |
| `vaddv vsminv vsmaxv vuminv vumaxv` | across the lanes into `i32` (`i64` for 2d `vaddv`); sum modulo the lane width; `vsminv` and `vsmaxv` sign extended, the others zero extended; not for 2d except `vaddv` |
| `vtbl %table, %index` | 16b; index above 15 gives 0 |
| `vzip1 vzip2 vuzp1 vuzp2 vaddp` | |
| `vrev.v.SHAPE %v, WIDTH` | reverses lanes inside groups of 16, 32 or 64 bits (wider than a lane) |
| `vextq.v.16b %a, %b, N` | bytes N.. of a followed by b, N from 0 to 15 |
| `vcnt` | 16b |
| `vsxtl vuxtl %v, UPPER` | SHAPE is the source; UPPER 0 or 1 selects the half |
| `vxtn vsqxtn vuqxtn vsqxtun vfcut %a, %b` | SHAPE is the result; lower half from a, upper from b, or zero when b is `none` |
| `vshrn.v.SHAPE %a, COUNT` | SHAPE is the result, upper half zero; COUNT from 1 to the width of its lanes |
| `vsdot vudot %a, %b, %c` | 4s result: c + sums of four byte products |
| `vfadd vfsub vfmul vfdiv vfma vfnma vfneg vfabs vfsqrt vfmin vfmax vffloor vfceil vftrunc vfround` | 4s, 2d; `vfma` = a*b+c, `vfnma` = c-a*b |
| `vfcmeq vfcmgt vfcmge` | |
| `vfaddv vfminv vfmaxv` | pairwise: (l0+l1)+(l2+l3) |
| `vsitof vuitof vftosi vftoui` | same width; saturating like the scalar forms |
| `vfext.v.4s %v, UPPER` | 4s to 2d |
| `vsqadd vsqsub vuqadd vuqsub`, `qcclr`, `chkqc site N` | saturating forms set a sticky flag, and so do `vsqxtn vuqxtn vsqxtun`; `qcclr` clears it, `chkqc` traps when it is set, `%r = qcget.i32` gives 0 or 1. Nothing that could touch the flag may stand between, calls and saturation that is wanted included; at the start of a function and after a call it is not defined. Reading it costs about 10 cycles: once behind the loop or for blocks of 256 elements and more |
| `prefetch %address` | no effect on results |

Flags of a memory access: `ro` (loads only) nobody writes this memory from the call of the function to its return, the
function itself included; `nt` the address is valid as soon as its operands have their values, wherever the access stands, so
the access cannot fault and may be executed early (an element of an array behind a check or a loop test is not `nt`: its index
is known before the test). A pass that replaces an operand because of what is known only behind a check or a branch
(`and %i, 7` by `%i` behind `chkidx %i, 8`) takes `nt` away; `any` (loads only) some of the bytes may never have been written, and then
nobody uses the value (a part that not every variant of an enum has, read before the tag is looked at). One use is allowed: `vuminv.i32.4s` of a comparison may
decide whether a turn of a vector loop is left, when the scalar loop then does the whole turn again, so a wrong yes changes no result; the strict interpreter takes its result as written; `tag N` in one run of the function an
access that writes and any other access with another tag
(both non-zero) never touch the same byte.

`extent` tells what no single access can tell: how far a run of elements goes. It holds from its own place on, in the rest of its block and
in all blocks that this one dominates, wherever an address made from `p` is used. It may be copied, moved down and dropped, but moved up only
to a place from which it is certain to be reached. So a pass that puts an equal value in the place of `p` or `n` (the argument of an inlined
call, what a phi is on one way, what a branch has shown) need not think about it: on other ways, where that value stands for another run, the
statement does not count. `n` is not negative, and a run has at most 2^48 bytes. A load that stays inside is valid wherever the statement holds;
only this lets the loop optimiser read the next rounds of a loop that is left early or has checks of its own (`for x in xs { if x == t
{ return true } }`), and read or write back elements that a condition skips. The front end writes one for every run that is indexed in a loop,
in front of the loop. The vectoriser removes them; whoever meets one ignores it.

An address computed from the address of one object never reaches another object. While a function runs that stores into an object, no other
task uses the object, so a value that was just read may be stored back where a condition skips the store.

Multiplications and shifts by a constant below 2^32 that lead to the address of an access which runs do not wrap as signed numbers: the
number of an element times its size is a distance in memory. So fields at different places of elements of one size never meet, whatever the
numbers of the elements are.

Fact of a loop header: `independent` from the moment the loop is entered until it is left no round writes a byte that another
round reads or writes, calls included. Values may be carried by phis, and atomics do not count. A slot of the function that every
round uses for its own purposes breaks the promise.

The optimiser can group consecutive sweeps of `y[i] = fma(a, x[i], y[i])` on disjoint runs. The first
sweep establishes the access range. Before grouping, both runs and each coefficient must be finite.
A sample used between sweeps is replayed with all preceding multiply-adds on its original cell.
Checks run before a group writes anything. A failed check returns to the first ordinary sweep of the group,
so the original code reports the failure and its site. All cells receive every multiply-add in order.

On ARM64, a reduction into a 128-bit integer can add pairs of 32-bit loads directly into 64-bit
lanes, respecting the signedness of the load. A stage takes at most 2^30 elements. Its exact sum
fits in a signed doubleword, which is added to the previous 128-bit total before the next stage.

A private list of 64-bit integers passed to a task can store unsigned 32-bit words in the first
half of its buffer. The optimiser checks the origin of the allocation, all stores including later
updates, and the whole path through one capture to a single indexed load. A parallel loop also
needs a separate calculation of the starting byte offset for each worker. The new stride applies
to that calculation as well. Any other observation of the buffer or an unproved value keeps the
original layout. The allocation size, growth, copying, index checks and the public list type stay
unchanged. This transformation relies on information from lowering and runs only on ARM64.

A repeated floating reduction into 32 private lanes can keep the lanes across a single element update.
For a dot product the factors must cover identical or disjoint runs. Shifted overlap can invalidate two lanes.
The changed lane starts again at its original seed and uses the original operand order. A NaN in that lane
returns the dot product to the full scan, preserving the target's choice of NaN payload. The reduction tree
and all scans that flush intermediate sums stay intact.

On arm64 a nested vector loop that maps each value through a long, pure expression can reuse a previous
result. Every operand after the key must be derived from that key and constants. All bits of every key in
a group must match, including zero signs and NaN payloads. Loads precede stores only when the two ranges
within the group are disjoint. Stores and any lane additions still run in order. A nonrecursive function
with at most 16 KiB of existing slots can get one pair of 16 KiB buffers and a size field in its frame.
Only a completed traversal validates that many bytes. A traversal with no hits after validation switches
back to the ordinary loop for 30 traversals. Overlapping groups and larger maps take the ordinary path.

A native Apple ARM64 matrix-vector product can compute a strided subset of its rows if the result
has exactly one reader, a loop over every second to every 256th row starting at zero. The stride
must be constant. The compiler verifies the private allocation, the kernel argument record, the
replay test and the loop bounds. The kernel writes the selected rows contiguously, with the original
dot product order. The allocation and index checks retain their original sizes. A shape mismatch,
a NaN or a negative zero in the selected rows takes the original full scalar path. The pass is
restricted to calls emitted by the tensor lowering step.

The native Apple ARM64 compiler can lower a complete scalar SHA-256 compression function to one
block of the runtime's `rk_sha256_blocks`. It matches the four counted loops, the private schedule,
every byte of the immutable FIPS 180-4 table and every state update on the SSA graph. Any extra memory
operation, check or call keeps the scalar implementation. The caller still handles padding. The
interpreter, standalone RIR tools and other targets retain the source computation.

A private record can stay in registers when a single conditional call to a `cold` function needs
its address. The caller must initialize the fields before that branch. Both bodies can access the
record only through fixed, disjoint integer fields. Passing its address twice, retaining it or
observing it in any other way prevents the split. The call gets a temporary slot with those fields.
On return only fields the callee could write are copied back. Padding is never read.

For a fresh local `Map<int, int>` immediately followed by a loop over `0..n`, lowering can
use `with_capacity` for a nonnegative literal or immutable bound up to the map limit of 2^31. The loop
must contain exactly one indexed assignment, insertion or addition to a new zero
entry. The key must be the loop variable, optionally transformed by XOR, wrapping
addition or subtraction of a fixed integer, wrapping multiplication by a
literal, or a literal left shift. The lowest differing bit can move up by
each shift and by the trailing zeros of each multiplier. If the total is
`k`, reserve only when `k < 64` and `n <= 2^(64-k)`, so no two
iterations insert the same key. The index initially skips those `k` low
bits, which cannot vary in the loop. Later inserts still compare keys
and check for collisions. The value is a literal or an immutable local.
With no lost low bits, the key can also pass through a checked
non-generic function of one integer. Every statement must keep the
argument or replace it with a permutation of all 64 bits. The proof
accepts fixed XOR, wrapping addition or subtraction, odd wrapping
multiplication, bit-preserving conversions between `int` and `u64`
and XOR with a copy shifted by 1 through 63 bits. Only unsigned
right shifts qualify. The shifted XOR can be undone from the end
whose bits are unchanged. The resulting keys can still collide in
the index, so the ordinary collision checks remain necessary.

For `i % d` or `(i ^ salt) % d`, optionally passed through the same permutation,
a full block of `w` indices yields exactly `d` distinct keys. Here `d` is a
positive integer literal greater than 16 and `w` is the smallest
power of two at least `d`. XOR with a fixed word permutes an aligned block
of `w` consecutive integers of one sign. In a prefix of that block the first
`w/2` keys are distinct, and the total number of duplicates is at most
`w - d`. This bounds the number of distinct keys even in an incomplete block.

For a positive bound, reserve for `min(n, d)` entries. An explicit
`with_capacity(n)` using the same immutable local as the loop bound
retains its argument and checks, even for `n > d`. Let `s` be the usual
power of two covering the reservation, at least 2. Use `s` slots for
`d <= s` and `2s` otherwise. The entry array holds exactly
the reservation. A later insertion can grow it to the full slot count
without increasing the index size.

For `d <= 2s`, two different remainders of one sign have distinct low
slot bits. For `d > 2s`, the XOR inputs lie in one aligned interval of
length `s`. Its remainders are consecutive or wrap once at a multiple
of `d`. In the latter case one piece is inside `[-s, s)` and the other
is outside. Keep the low bits of the remainder and append one bit for
this distinction. The boundary stays fixed if the index grows. A further
permutation can cause collisions, so the map always checks the real key.
Repeated additions must use the index or a literal in `0..=2147483648` so their
sum fits an integer.

A negative or excessive bound skips automatic reservation. Every original insertion
and its usual checks still run.

A local integer map can use the argument of a common permutation as its
private key. Two such keys compare equal exactly when their arguments do.
Starting from the outside, remove one common permutation at a time.
Each step must be the same proven function, XOR, wrapping addition,
wrapping subtraction or wrapping multiplication by an odd literal.
For XOR, addition and subtraction, the fixed operand can be a literal or
an immutable integer bound earlier in the same block as the map.
Require the same binding or literal on the same side at every access.
A name bound inside a loop can have a different value on each iteration,
even when immutable. Stop at the first differing expression and keep
all remaining operations. Estimate the space from the resulting private key.
The compiler checks every use in the rest of the block. The map can report
its size, get, test, insert, remove or update an entry. If the program
also walks the map directly by value, only the outer call of a proven
permutation may be removed. Apply the function to the stored key as
each pair reaches the loop pattern. The iterator keeps the original
insertion order and the map still uses private keys during and after
the loop. Mutable iteration, explicit iterators, indexing with a possible
missing-key diagnostic, aliases, closures or disagreement on the outer
operation keep the original keys. Argument expressions still execute
once, in order. An explicit capacity is preserved.

On arm64 the lowering of two local channels captured by one spawn may reserve adjacent
single slots. For each handle separately, a fresh immutable binding and a single top-level
spawn allow a check of both bodies. One side can only send and close, the other only
receive or iterate. Aliases, escapes, additional tasks and parallel loops rule out this
one-way protocol. For capacity zero or one the proof for this handle suffices.
For a larger or unknown capacity, require two fresh handles and opposite turns.
Each side uses one sequential loop with one blocking send and one successful
receive on the other handle, in reverse order on the two sides. A channel
iterator or an unconditional `recv().unwrap()` establishes the receive.
A continue could skip it and is rejected. Before either side can send again,
the other side must have taken the previous value. This bounds each queue at
one live message without changing its declared capacity. If the reservation
fails, the ordinary shared ring still works.

On arm64 a loop of consecutive sends or a fold over a channel can claim several positions at once.
The compiler passes the maximum number of words it can process. The runtime
checks the position and returns a whole block with its length and release turn.
This also covers two blocks of unequal length on a short ring. Only a standard
channel recognised during lowering qualifies. The fast path must be a chain of total
integer operations with no intervening effects or exits. The sending loop leaves at least its last round
to the original code. A receive can stop only on the ordinary path. A successful claim is followed
by all transfers in order and one release store to the final turn (see `docs/runtime.md`). Failure,
including the interpreter declining the claim, leads back to the original single operation.

A send with a 64-bit operand whose high 32 bits are provably zero can store
the word in four bytes. The proof accepts zero extension, nonnegative
constants below `2^32`, AND with such a mask and logical right shifts by
32 to 63. Keep all loop variables and calculations at their original width.
A receiver checks the width returned by each successful claim. It zero
extends a narrow load before using it. Scalar transfers and blocks from
other senders can still contain arbitrary 64-bit words.

A single wrapping 64-bit recurrence of the form `h = h * k + word` with a constant `k`
can accumulate four residue classes separately. Each advances by `k^4`. The old `h`
starts the fourth class, then the four results combine in order modulo `2^64`.
A short block need not be a multiple of four. Its last one to three transfers follow the
original chain of dependencies before the release. Checked arithmetic and observable
operations keep their original evaluation order.

Attributes of functions and calls: `pure` depends on the arguments only, neither reads nor writes memory;
`reads` may read memory, writes nothing; both have no output. The slots of the function itself, memory it takes after the call
begins, and read only data do not count as memory here. `total` always returns (no trap, no endless loop); `noret`; `cold`;
`inline` must be inlined; `noinline`; `export`; `ftz` (kernels: entered only while the processor flushes subnormal `f32` to zero; every `f32` operation treats a subnormal operand as zero and gives zero for a subnormal result, sign kept; folding does the same or leaves the operation alone; such a function is never put into one without the mark);
`ct` (works on a secret: no pass makes a branch, a table or a trap out of a `select`, a comparison or a mask). On `callx` also `keeps`: the callee changes only its argument
registers x0..x3, its results and x16, x17, x30, flags.

## 3. Traps

A failed check ends the task; nothing is unwound. The number N of `site N` is a row of `m.sites`
(kind, file, line, column, text of the expression, names of the operands). The file, like the text and the operands, is a
name of `m.names`, 0 = unknown; so it is in the position of an instruction (`pos_make`).

Traps are imprecise with respect to ordinary memory in one direction only: a check may move **up**, above loads, stores
and other checks, and out of a loop that is certain to reach it; several may be merged, at the place of the first, into one
that fails when any of them would. A check never moves below a load or a store that follows it (it may guard it; the
verifier refuses this after every pass, in tests).
Accesses with `nt` and loads inside an `extent` that holds may be executed before a check that stood above them. `chkqc` guards values: none of them is
used in an address or a length before it. It must not cross a call that is neither `pure` nor `reads`, an atomic, or a `ret`. The overflow
check of a sum that nothing else in its loop looks at guards values in the same way: it may be made for many rounds at once, behind them.
A check may disappear only if it cannot fail, or if another check that has already passed implies it; an unused result is no reason.

Kinds of sites: 1 index, 2 addition, 3 subtraction, 4 multiplication, 5 division by zero, 6 conversion,
7 assertion, 8 contract, 9 unreachable code, 10 slice bounds, 11 negation or absolute value, 12 shift count,
13 out of memory, 14 stack, 15 missing value (`unwrap`), 16 other.

## 4. Convention of Rush functions on ARM64

- Parameters: `i32` and `i64` in x0..x7, `f32 f64 v` in v0..v7, each kind counted on its own, the rest on the
  stack in slots of 8 bytes (16 for `v`, aligned) in order. The caller owns the area.
- Results: the same registers, up to 8 + 8; the front end never asks for more.
- Kept by the callee: x19..x28, the low half of v8..v15. x18 is never touched. x16, x17 are scratch for the code
  generator and for branches between images. x29 and x30 form a frame record in every function that calls.
- `callp` and exported functions always follow this. A direct `call` may use what is known about the callee
  (registers it really changes).
- `callx`: Apple ARM64 C convention. Arguments on the stack are packed by their own size; variadic arguments all
  go on the stack in 8 byte slots. `proj` on `callx` gives x1 or v1.. for structures returned in registers.

## 5. Object

`compiler/obj.r` holds the result of a back end: bytes of code, relocations, tables. The image writer turns it
into a Mach-O file or into memory for immediate execution (docs/image.md).

- `R_CALL` reaches any symbol. When it lies too far away or in a library, the image writer puts a jump in between, which changes
  x17 and nothing else. So the operands of a failed check never stand in x17, nor in x16 when it holds the return address.
- `R_LOW` may stand in `add` and in a load or store of any size whose offset counts in that size; then the address is a multiple of it.
- `R_PAGE` and `R_LOW` reach what the module itself defines. The address of everything else, the runtime included, is loaded with
  `R_GOTPAGE` and `R_GOTLOW`: a program in memory may stand more than 4 GB away from it.
- `export` makes a function visible to C and to images that are loaded later. A function of the module may have the name of
  one in a library (`write`): the runtime goes on using the one of the library.

## 6. Names of the runtime

Assembly routines are C symbols with the prefix `rt_` (`callx @rt_print_i64(...)` calls the symbol `_rt_print_i64`).

## 7. What must agree

For every module: interpreter = optimised module in the interpreter = machine code = optimised machine code, in
results, printed output and in whether it traps. Which of several failing checks is reported may differ.

## 8. Programs that test the IR

`tests/rir/*.rir` is the corpus; `tests/run_rir.rush TOOL...` runs it through one or more tools and compares. A tool is called as
`TOOL run FILE`. It runs the function `main`, which has no parameters, and writes to standard output what the program prints, then one
line `= VALUE` for each result: integers in decimal with their sign, `f32` and `f64` as 8 and 16 hexadecimal digits of their bits,
`v` as 32 digits with the highest byte first. A failed check ends the output with the line `trap site N` instead, or `trap kind N` when
the failure has no site (13 memory, 14 stack). The exit code is 0 in both cases, 2 when the file is malformed or the program misuses memory.

Comments at the top of a file tell the outcome: `; out: LINE` for every printed line, then `; expect: N` or `; trap: N` (`any` when several
checks fail together); `; needs: WORD` names what a tool may lack: `math`, `region`, `stack`.

Programs may call `rt_test_print(i64)` (decimal, line end), `rt_test_print_f64(f64)` (16 lower case hexadecimal digits of the bits, line
end), `rt_test_alloc(bytes)` (aligned to 16, not cleared, never freed), `rt_out`, `rt_flush`, `rt_memory_limit`, the routines of regions
`rt_region_more free reset join hand close give grow` and of their resources `rt_entry_close end move`, and `sin cos tan asin acos atan sinh
cosh tanh exp exp2 expm1 log log2 log10 log1p cbrt pow atan2 fmod hypot` with their forms for `f32`, `memcmp memmove memcpy`, and
`rt_panic(text, bytes)`, which ends the task with this text (kind 16). All output appears in the order of the
calls. The interpreter refuses every other C function. NaN has no fixed bits, so programs replace it by one pattern before they print it or
look at its bits.

The runtime routine `rk_utf8_check(p, n)` reads exactly the indicated byte range or a prefix of it. It returns -1 for
valid UTF-8 and the start of the first invalid sequence otherwise. In a loop over a private copy the optimiser can keep
a successful result across checked, single-byte ASCII-to-ASCII writes. It reads the old byte only after the index check
and a successful validation. A change involving a non-ASCII byte requires a new scan. An unknown write, a call or
a barrier disables reuse along that path for the rest of the loop. An error position is never reused.

The interpreter (`tool_interp`) is the reference. With `--strict` it also refuses programs that read bytes nobody wrote or break a promise:
`pure`, `reads`, `total`, `noret`, `ro`, `nt`, `tag`, `independent`. Programs for `tests/rir` pass it, and so should what an optimiser makes
of them. `tools/rirgen.rush` makes random programs that keep these rules, `tools/rirfuzz.rush` runs them through several tools.

For an exact comparison, build `make interp rirc` with both release and debug tools. Run
`build/rush --allow fs.read --allow fs.write --allow proc --allow env tools/rirfuzz.rush 1 20 --corpus --regions`
on Apple Silicon. Omit `--regions` for the ordinary generator. `--corpus` runs the C translation with Clang and
requires both strict interpreters and any extra `--tool` to match the entire output, including the trap site.
It adds the resulting expectations to separate copies for `rirc corpus --strict --check`. Both builds must
finish all five ways with no skips or changes to diagnostics. Failures leave the inputs in `build/fuzz/corpus-*`.

It counts steps: every instruction that it runs, and one more for each 16 bytes that `mcopy`, `mfill` or a region get. `--steps N` ends a program at a jump backwards
or a call once N steps are over. A module may grow between two runs (constants, docs/consts.md): `vm_more` tells what was added, `vm_run_more` runs it, and only data
that programs may change is written again.

## Second round of operations

Wanted by the lowering once the first back end is merged; each needs builder, text form, verifier, interpreter, ARM64 encoding and a test:

| operation | meaning |
| --- | --- |
| `fround_away.ty`, `vfround_away` | halves away from zero (`frinta`), the `round` of the language |
| `vsqrshrn vuqrshrn vsqrshrun.v.SHAPE %a, COUNT` | rounding shift, narrowed with saturation; sets the sticky flag |
| `vtbl2 vtbl3 vtbl4 %t0, %t1…, %index` | tables of 32 to 64 bytes |
| attributes `ftz`, `ct` | above |

Done, with all of these parts for ARM64: `qcget.i32`, `vsmull vumull.v.SHAPE %a, %b, UPPER` (SHAPE 16b, 8h or 4s is the source; products of the
lower or, with 1, the upper half, twice as wide) and `vsadalp vuadalp.v.SHAPE %acc, %v` (SHAPE 16b, 8h or 4s is the shape of `v`; the sums of
neighbours, twice as wide, are added to `acc` and wrap). x86-64 has them too.

`vmulw.v.2d %a, %b`: products of the lower 32 bits of the lanes, taken as numbers without a sign. x86-64 uses `vpmuludq`. AArch64 narrows the operands with `xtn` and multiplies with `umull`.

Records of 2 to 4 lanes in a row (`ld2` .. `st4`), SHAPE 16b, 8h, 4s or 2d, no alignment needed:

    %2 = loadn.v.4s %address, 3        ; 48 bytes: the first number of each of four records
    %3 = proj.v %2, 1                  ; the second ones; the projs stand directly behind the load
    %4 = proj.v %2, 2
    storen.4s %address, %2, %3, %4     ; 2 to 4 vectors, written back in turns

A load of this kind is never merged, moved or removed; no pass may put anything between it and its projs.

Peepholes that totals need: `add`, `icmp.ult` of the sum with an operand, `zext`, `add` = `adds`, `adc`.
