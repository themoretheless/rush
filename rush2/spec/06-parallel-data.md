# 6. Vectors, tensors, GPU

## 6.1 What a loop adds up

The plain loop is the fast loop. A number that the body of a loop changes only by `v += e` or `v -= e` (or only by `*=`, or `v = v.min(e)`, `v = v.max(e)`, `&= |= ^=`) and uses nowhere else is an **accumulator**. It is a variable, or a field of one that the body does not use as a whole.

- **Integers**, in every loop, also in `while`, `loop` and one that is left early: the total is exact and has to fit when the loop ends, on whatever way, not in between (kind 6 for a narrow variable, 2 beyond `int`); each product inside of it is checked (kind 4). `product` and `*=` go from left to right.
  A clause of the loop is no use of the variable, there it is the exact sum so far; the condition of a `while` is one. The sum of floats cannot stand in an `invariant` (error with the repair `strict for`).
- **Floats**, in a `for` that no `break`, `return` or `?` leaves: every round has one value: what it adds, several terms from left to right, an inner loop counts as one term, `-0.0` when it adds nothing. The values of all rounds are then added to `v`, *in order* or *in lanes*:

```rush
fn add_up(v: f32, x: [f32]) -> f32 {                        // `v` behind the loop; x: the values of the rounds; f64: the same rule
    if x.len() < 16 { mut s = v; strict for e in x { s += e }; return s }                       // short: in order
    v + add_up(-0.0, x.chunks(16384).map(|c| in_lanes(c)).collect())
}
fn in_lanes(c: [f32]) -> f32 {
    mut l = [f32(-0.0); 32]
    strict for i in 0..c.len() { l[i % 32] += c[i] }
    for w in [16, 8, 4, 2, 1] { for j in 0..w { l[j] += l[j + w] } }
    l[0]
}
```

- **In order** (a *chain*), whatever the number of rounds, when the text shows that the loop walks across rows once for each column: in the bracket of the counting variable (of several the last one) or in a later bracket of the same path, behind it, stands the variable of a `for`, a closure or a definition *around* this loop (`b[k, j]`, `rows[k][j]`), or the counting variable is multiplied there and such a variable is added (`b[k * n + j]`).
  `p[i, 0]`, `logp[i, label[i]]`, `x[3 * i]` and `b[k, col]` with a parameter or a `let` named `col` are no such walk. The names decide, never the sizes.
  So every way to write the product of two matrices has the same bits: the three loops in any nesting with `c[i, j] += a[i, k] * b[k, j]`, a local `s += a[i, k] * b[k, j]`, and `sum[k](a[i, k] * b[k, j])`; and all of them use the kernels of 6.4.
- A single `v += a * b` outside of inner loops goes to its lane or chain with one rounding (2.1). `*=` has the same definition with `1.0` and `*`; `min max & | ^` do not depend on the order. `v.sum()` of a `simd` uses the tree above. Sign and payload of a NaN are not part of a result.
- `xs.product()` of floats is `mut p = 1.0` with `for x in xs { p *= x }`, in lanes like a sum. `v.sum()` of integer lanes below 64 bits is an `int`.
- `xs.sum()` is `mut s = 0.0` with `for x in xs { s += x }`, so the sum of integers below 64 bits is an `int` and their `mean()` an `f64`; `x.dot(y)` the loop with `s += x[i] * y[i]`, `xs.mean()` is `xs.sum() / n`, `x.norm()` is `x.dot(x).sqrt()`. With and without `par`, on the CPU and on the GPU, for scalar code, NEON, AVX, Metal and CUDA and any number of threads the bits are the same.
- **The greatest and its place.** `if e > v { v = e }`, also with `< >= <=`, and with other plain variables that the same block sets and the loop uses nowhere else (`at = i`), means what it says, in the order of the rounds: with `>` the first of equal ones stays, and NaN never wins. It runs in lanes all the same and is allowed in `par for`.
- `filter` and `filter_map` in front of a reduction keep the positions: an element that fails is a round that adds nothing. Over an `Iter`, whose elements have no positions, the values are added in order.
- `strict for` adds floats in the order in which they are written, and so do `while`, `loop`, `fold`, and every loop that is left early or uses its sum inside. `xs.sum_strict()` adds from left to right, `xs.sum_exact()` rounds the exact sum once. Changes of elements (`c[i, j] += a[i, k] * b[k, j]`) always happen in the order of the loop.

Loops and chains (`map`, `zip`, comparisons with `if`/`else` on plain values, conversions, calls of functions made of these) become vector code when the source is a `Seq`. `rush asm --why f` says for each loop what it became and what prevented more.

## 6.2 Explicit vectors

`simd<f32, 4>`, also `f32x4 u8x16 i32x4 f64x2`…; a width the machine does not have is made of several registers.

```text
f32x4.splat(0.5)   f32x4.from([1, 2, 3, 4])   f32x4.load(xs, i)   v.store(mut ys, i)   v[i]
let [r, g, b] = u8x16.load_interleaved<3>(xs, i)   u8x16.store_interleaved([r, g, b], mut ys, i)      // neighbours of 2, 3 or 4 taken apart and put together
v * 2.0 + w    v & 0x0f    v >> 4    v +% w    v +| w       // lane by lane, a number goes with all lanes; `+ - *` on integers are exact or the task ends
fma(v, a, b)   v.sqrt()   v.abs()   v.min(w)   v.max(w)     // functions of numbers, lane by lane
v.sum()   v.reduce_min()   v.reduce_max()
let m = v < 0.0    m & n    !m    m.any()    m.all()    m.count()    m.first_true() -> int?    m[i] -> bool    m.select(a, b)  // a where m holds, else b
a.shuffle(b, [0, 4, 1, 5])                                   // constant lanes: first those of a, then those of b
t.table_lookup(index)                                        // t: 16, 32, 48 or 64 bytes; as many results as the index has lanes, an index outside gives 0
v.widen() -> (low, high)    a.narrow_saturating(b)    a.dot4(b, c)    u32x4.from_bits(v)       // dot4: a + the products of b and c, four bytes to a lane
for v in xs.simd_chunks<8>() { … }    for x in xs.remainder(8) { … }
```

## 6.3 Vectors and matrices of geometry

`Vec2 Vec3 Vec4 Quat Mat3 Mat4 Affine3 Color` are ordinary structures of `f32` in the library with all operators; a `[Vec3]` has 12 bytes per element. `Vec4`, `Quat`, `Color` and the columns of `Mat4` are marked `@simd` and travel in one vector register;
the attribute works for every structure of 2 to 16 equal numbers with 16 bytes. `Soa<T>` stores each field of T in its own column. It has the methods of a `List<T>` and is a `Seq<T>`; `ps[i].pos.x` and `for p in mut ps` work as usual, `ps.pos.x` is the column as `[f32]`. A parameter `ps: Soa<T>` takes it, a `[T]` does not.

## 6.4 Tensors

```rush
fn attention<b, n, h, d>(q: Tensor<f32, [b, h, n, d]>, k: Tensor<f32, [b, h, n, d]>, v: Tensor<f32, [b, h, n, d]>, mask: Tensor<bool, [n, n]>) -> Tensor<f32, [b, h, n, d]> {
    let scale = f32(d).rsqrt()
    let score[s, t, i, j]  = sum[c](q[s, t, i, c] * k[s, t, j, c]) * scale
    let masked[s, t, i, j] = if mask[i, j] { score[s, t, i, j] } else { -f32.INFINITY }
    let weight[s, t, i, j] = softmax[j](masked[s, t, i, j])
    let out[s, t, i, c]    = sum[j](weight[s, t, i, j] * v[s, t, j, c])
    out
}
```

- A tensor owns `product of dimensions` elements, row by row; new large ones start at a multiple of 16384. Dimensions in the type are numbers, lower-case parameters or `_` (nobody needs a name for it; an expression with a parameter, `[n + 1]`, is an error with this repair); a parameter in the place of the whole list is a shape of any rank (2.4).
  A shape or an order that decides about a type is written as a literal in brackets: `zeros([n, m])`, `reshape([b, _, d])` (one `_` is computed), `permute([1, 0, 2])`. It has one entry for each dimension of the result; a dimension of the type is the number or parameter that stands there, otherwise `_`.
  The result of `permute` has the dimensions in the order of the list; that of `concat` has `_` as its first one, and the others must be equal; `Tensor.from([[1, 2], [3, 4]])` has the shape of the literal. Equal names must be equal:
  known unequal sizes are a type error. For runtime sizes an unconditional occurrence in an argument binds the size on entry. The compiler can read through receivers, structure fields and tuples. Each further occurrence must agree, including both axes of `Mat<d, d>`, a named result on an early return, and fields that share a dimension when a structure is made or updated. A whole shape parameter is compared axis by axis. A failed comparison has kind 10 and names the dimension, its source and the field or axis being checked. A dimension parameter is a number in the body, as in `for i in 0..n`. `t.shape` is the `[int; N]` of the dimensions.
  When all occurrences are conditional, the first present axis supplies the size. All elements of each sequence and all fields of the active enum variant participate. Empty sequences and absent values supply no size. Reading a dynamic dimension as a number when no input supplies it fails with kind 15. A known zero extent is a size.
  Refining runtime sizes to constants checks the actual tensor values, including fields of structures, tuples, the active payload of an option or enum and each element of a list. A mutable argument must meet the parameter type on entry and its original type on return. A tensor's shape is read-only. A copy of the shape is an ordinary array and can be edited before calling `reshape`, which checks the element count.
- **Names.** The names in the brackets on the left are new `int` variables that live in this definition; so is the index of `sum[k](…)` inside of its parentheses. A name that is already visible is an error (`E0202`) with a repair, and nothing runs: `y[i] = …` for one element may have been meant.
- **Ranges.** A written range holds, also where the index stands alone in a bracket: `let y[i in 0..3] = x[i] + x[i + 1]`; the bounds of `x[i]` are ordinary obligations then. Without one an index runs over the dimension where it stands alone; if it does so in several places the sizes must be equal. An index that stands alone nowhere needs a written range:
  `let y[i in 0..n - m + 1] = sum[s](x[i + s] * w[s])`. Bounds of index expressions are ordinary obligations: proved, hoisted or kept.
- **Reductions** over an index stand in every expression: `sum[k](…) mean min max argmin argmax count any all product logsumexp`, `sum[k, l](…)` over all pairs, the last one fastest. `softmax[j](e)` keeps its index: `j` also stands on the left; on a run it is `softmax(xs)`. There are no axis numbers.
  Over an empty range `sum` and `count` are 0, `product` 1, `any` false, `all` true, `mean` of floats NaN; `min max argmin argmax` end the task (kind 15). `argmin` and `argmax` give the first of equal elements, NaN never wins. `mean[k](e)` is `sum[k](e) / n`, for integers an `f64`.
  `logsumexp[k](e)` is `m + ln(sum[k](exp(e - m)))` and `softmax[j](e)` is `exp(e - m) * (1 / sum[j](exp(e - m)))`, both with `m = max[k](e)`: one division for each run, and since the sum is at least 1, its reciprocal is always an ordinary number.
- **Meaning.** `let t[i, j in 0..m] = e`: the sizes are taken from the dimensions where the names stand alone and compared once, before anything runs (kind 10); a written range begins at 0 (error with the repair to move the index into `e`); then every element is `e`, whose type is the type of the elements, with `i` and `j` as `int`.
  `e` has no effects. When several elements fail, the first one in the order of the loops is reported.
- **Sums.** `sum[k](e)` is the loop `mut s = 0.0` with `for k in … { s += e }` of 6.1, with one addition: a product of matrices is always a chain, also when k stands last in both (`q[i, k] * p[j, k]`: two factors with k in a bracket, each with an index from around the sum that the other one has not). A sum down the columns is a chain, a matrix with a vector is one `dot` for each row; `mean[k]` and `softmax[j]` follow the same rule. NEON, the matrix unit, Metal and CUDA compute exactly this: neither size nor machine
  nor number of threads changes a bit, and a session alone gives the bits of the same session in a batch. A kernel of the vendor is used only where the library's own test found the same bits on this machine; `tensor.matmul(a, b, mut out, order: Any)` allows the others. `a.matmul(b)` is the same as the definition.
- **Where it runs.** NEON up to about 64, above that the matrix unit where the machine has one; everything else is vectorised over the last index, in tiles of 16 x 16 elements when a source has its indices in another order than the result. Without `par` a definition runs on the calling thread and the matrix unit next to it. `par let c[i, j] = …` uses all cores and matrix units.
  Only `par(gpu) let c[i, j] = …` uses the GPU and has the effect `gpu`.
- **What is stored.** A definition that only one other definition uses is not stored as a whole: the loops over the first indices that both have in common are joined (above: s, t, i), and only a tile of 32 rows is kept (4 where only NEON computes), in memory that the next tile uses again. The bits do not change, because every element has
  its own definition. The others are values like all others (3.3); `rush check` lists what is stored with its bytes. The memory of a tensor that is not used again may become the result only if each element is computed from the old element at the same place alone.
  A product into memory that exists is a loop: `for (i, j) in (0..m, 0..n) { out[i, j] = sum[k](a[i, k] * b[k, j]) }`; it goes to the same kernels unless `out` is also read.
- `t[i]` is the part with the first index fixed, `t[a..b]` a range of rows. A `Tensor` parameter takes such parts, and tensors inside of a mapped file, without a copy: kernels need only the alignment of one element. When a function replaces a `mut` tensor as a whole (`x = …`, `swap`) and the argument is a part, the elements are copied into the part; the shape has to be the same (kind 10). `t.reshape([n, h, d])`, `t.flatten() -> [T]`; `t.permute([1, 0, 2])` makes a new tensor.
- Operators and functions on whole tensors (`a * 0.5 + b`, `t.exp()`) work by element and need equal shapes; a number goes with every shape. There is no other broadcasting: the message has the definition in index notation as its repair (`let r[i, j] = a[i, j] - m[j]`). They are definitions like the ones above, so inner results are not stored.
- **Quantised.** Elements are numbers, `bool` or a packed format: `Tensor<K, [rows, cols]>` with K = `f16 bf16 q8_0 q4_0 q5_0 q4_k q5_k q6_k mxfp4 i8`, the formats of the files, which are used where they lie (11.1). `w[i, j]` reads one element as `f32` by the formula of the format,
  and a product has this meaning in every kernel. The last dimension is a multiple of `K.block()` (32, for the `_k` formats 256, for `f16 bf16 i8` 1), proved or tested at the entry. Elements cannot be written; `t.quantize<q8_0>()` and `t.dequantize()` make new tensors. `tensor.matmul_i8(w, x)` `[2]`, which first rounds `x` to 8 bits
  per block as other programs do, is another function with its own definition.

## 6.5 GPU

```rush
let flat = scene.flatten()                               // one list of triangles, ranges into it
par(gpu) for (y, x) in (0..h, 0..w) {                    // every pair, x is the fastest
    img[y, x] = shade(camera.ray(x + 0.5, y + 0.5, w, h), flat)        // img: Image<Color>, which is Tensor<Color, [_, _]>
}
```

The body may call every function without allocation, files, recursion and `dyn`. The compiler makes text for the vendor's compiler: Metal shading language on Apple devices, PTX for NVIDIA. The same body runs on CPU threads when there is no GPU, when the loop is small, or with `rush run --no-gpu`, and gives the same bits.

- **Data.** What a kernel reads and writes must be reachable without an address stored in memory: numbers, and runs, lists, texts and tensors of plain elements, directly or as fields of a structure. The launch translates these addresses; constants and arrays of the frame are copied into the argument block.
  A list of lists, a boxed recursive value or `dyn` is error `E0712` with the repair: one flat list and ranges into it. `Mesh`, `Bvh` and `Sdf` have this form; `scene.flatten()` gives it for a scene.
- **Numbers.** Integers as everywhere; an `int` whose range is proved to fit is computed in 32 bits, and a running total is tested once, after the loop. `rush kernel f` lists every check that stayed inside of a loop. A subnormal `f32` counts as zero in a kernel, wherever it runs, also on CPU threads. The functions of `math` (`exp ln sin cos tanh pow`…) are Rush code made of `+ * / fma` and conversions, and a kernel contains the same code, not that of the vendor.
  A kernel does not read or compute with `f64`, on any device: `E0711` with the repairs `let ys = xs.map(|x| f32(x))` before the loop, or `par for`. Constants without a type and `PI` are `f32` there; `f64` fields may be copied.
- **Memory.** On a machine with one memory (Apple, Grace, Jetson) nothing is copied. On a card with its own memory `[2]` the compiler copies exactly the ranges that a loop names: to the card before the launch if the card has an older version, not at all when the loop overwrites the whole range;
  back before the first statement that reads or changes them on the CPU or hands them on. No page faults, no managed memory. `gpu.keep(x)` holds a value that nobody changes any more on the card (weights). A copy inside of a loop is a note.
- **Checks** of all kinds as in 4.3. A round that fails a check ends at once and changes nothing more; the others finish. After the launch the task ends with the failing round that has the smallest number, its expression and values.
- **End.** Where the compiler cannot bound the rounds of a kernel before the launch, each thread counts them, all its loops together; after 2^24 the round fails in the same way; `par(gpu, rounds: n)` changes the number. A launch that would take longer than about 100 ms is cut into parts, so that it can be stopped in between.
- **Order.** `par(gpu)` statements that follow each other are sent as one launch when nothing between them needs their results on the CPU. The program waits before the first statement that needs one or that changes what a launch still reads, before the next effect, and before memory that a launch uses is given back. Nobody can observe this;
  `rush kernel f` shows where it waits. If several kernels fail, the first one in the order of the program is reported.
- **Where.** `par(gpu)` goes to the GPU when the number of rounds times the cost of the body (counted from its code, never measured) is worth a launch of about 50 microseconds; otherwise the same kernel runs on CPU threads. `par(gpu: always)` forces it.
- Reductions and counting as in 5.2. `Atomic` elements for the rest. `workgroup` memory `[2]` begins as zero; in a loop with barriers every check must be proved or hoisted.
- `rush kernel f` shows the text of the shader, bytes read, written and copied, places where the program waits, estimated operations per byte.
