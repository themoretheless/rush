# 2. Types

## 2.1 Numbers

| type | role |
| --- | --- |
| `int` | 64-bit signed. The type of counting, indexing and arithmetic. `i64` is another name for it |
| `u64` | 64-bit unsigned: hashes, bits, protocols |
| `i8 i16 i32 u8 u16 u32` | storage in arrays and structures, and modular arithmetic |
| `f64`, `f32` | computing; `f16`, `bf16` | storage, read as `f32` |
| `bool`, `char` | `char` is one Unicode scalar value (stored in 32 bits) |

Rules of arithmetic:

1. `+ - *` and unary `-` give the exact result or the task ends (kinds 2, 3, 4, 11). Operands narrower than 64 bits are widened to `int` first, so `u8 + u8` is an `int`.
   A total is checked at its end: what a loop only adds up (6.1), `sum`, `dot` and `count` are exact, and only the total has to fit when the loop ends.
2. `/` on integers rounds towards zero, `%` has the sign of the left side; a zero on the right ends the task (kind 5), and so does `int.MIN / -1` (kind 11); `int.MIN % -1` is 0. `a.div_floor(b)` and `a.mod_floor(b)` round towards minus infinity, `a.rem_euclid(b)` is never below 0.
   A quotient of two integers that is used as a float is an error ("integer division; write `f64(a) / b`"). `%` of floats is `x - (x / y).trunc() * y`, exact, with the sign of `x`.
3. `+% -% *%` wrap, `+| -| *|` saturate, `& | ^ ~` work on the bits. `>>` keeps the sign of signed types. A shift count outside 0..bits ends the task (kind 12); when it is a constant that is an error with the repair `u32(x) << 16`.
4. The type of an operation on numbers, and of its result:

| operator | type |
| --- | --- |
| `+ - * / %` | a float beside anything: the common type (2.6; `f16 bf16` count as `f32`). Integers: `u64` when one side is a `u64` and the other one unsigned or a constant; `u64` with a signed type is an error with the repairs `int(x)`, `u64(y)`; otherwise `int`. A `char` counts as its number (`c - '0'`). On a type parameter with `Num`: the parameter, and every step has to fit into it |
| `x op= y` | as `x op y`; the result goes back into the type of `x`, checked when that is narrower (kind 6) |
| `+% -% *% +\| -\| *\| & \| ^ ~` | integers: the type that holds both (`u16` for `u8` with `u16`, `u64` for `u64` with `u8`); `i8` with `u8`, `int` with `u64`: error with two repairs. Constants adapt |
| `<< >>` | the type of the left side (a constant: the wanted type, otherwise `int`); the count may be any integer type |
| `== != < <= > >=` | the common type; the result is a `bool`. For `== !=` also `T?` with T; an option with a plain value in `<` is an error with the repair `??` |
| `&& \|\| !`, conditions | `bool` only. An integer becomes `n != 0`, also as the answer of a closure that has to give a `bool`: a safe repair (8.1). For a float, text, list or option the message only offers `x != 0.0`, `!s.is_empty()`, `x.is_some()` |

5. Floats follow IEEE 754, and every result is defined to the last bit on every machine. `a * b + c`, `c + a * b`, `a * b - c`, `c - a * b`, `x += a * b`, `x -= a * b` round once (`fma`): when exactly one side of a `+` or `-` is written as a product.
   With products on both sides each of them is rounded, so `a * b - b * a` is 0; a product with a name is rounded, one in parentheses is still a product (`(a * b) + c` rounds once), one behind a minus is not (`-(a * b) + c`). What a loop adds up has a fixed definition with 32 lanes (6.1), products of matrices one chain for each element (6.4), kernels treat subnormal numbers as zero (6.5). Nothing else is reordered.
   The same six forms round once in every field of a structure, as if the bodies of both operators stood in their place, when the text says that they work field by field:
   the body of `+` or `-` is nothing but one construction in which every field is `self.f + o.f` (`self.f - o.f`) of that field; the body of `*` is nothing but one construction in which every field is a product of two factors, each a parameter or a field of one;
   and all fields are floats, or structures of which the same is true. With a statement in front, a clause (`requires`, `ensures`), an invariant of the structure, another order of `self` and `o`, or a field that is no float, the operators are calls and each rounds for itself. Generic structures follow the same rule, once their types are known.

   ```rush
   struct V { x: f64, y: f64 }
   impl Add for V { fn add(self, o: V) -> V { V(self.x + o.x, self.y + o.y) } }
   impl Mul<f64> for V { fn mul(self, k: f64) -> V { V(self.x * k, self.y * k) } }
   b.vel += acc * dt             // b.vel.x = fma(acc.x, dt, b.vel.x), and y; the same as b.vel = b.vel + acc * dt
   let p = acc * dt; b.vel + p   // p has a name, so it is rounded, and the sum again
   dt * acc + b.vel              // `impl Mul<V> for f64 { … v * self }` is a call and no construction: two roundings
   ```

What a number becomes where another type is wanted stands in 2.6.
Written conversions: `T(x)` checked (`int(3.7)` is 3, `int(-3.7)` is -3, `int(true)` is 1; NaN and values outside end the task), `T.wrapping(x)` (the low bits), `T.saturating(x)` (the nearest value, 0 for NaN), `T.from_bits(x)`
(same bits, between integers and floats of the same size: `u32.from_bits(1.0)`), `T.parse(text) -> T ! Error`, which reads every constant of the language (`42 1_000 0xff 0b1010 0o17 1.5e-3`) with one sign in front, `+` too. An `f64` beyond the limits of a narrower float becomes infinity, `f32(NaN)` is NaN.
`gcd` is never negative (kind 2 when it does not fit). `x.rotate_left(n)` of a number takes n modulo its width, as for a run modulo its length. `str.from_utf8_lossy` writes one U+FFFD for each longest correct beginning of a character that is cut.

The methods of numbers are listed in `api/0-core.rush`. `round` takes halves away from zero, `round_ties_even` to the even neighbour; `sign` of 0.0 is 0.0, `signum` of 0.0 is 1.0 and of -0.0 is -1.0.
`min`, `max` and `clamp` give the number when the other operand is NaN (`clamp` of NaN is its lower limit), so `u8(x.clamp(0.0, 255.0))` needs no check; `clamp(lo, hi)` with `lo > hi` ends the task (kind 8); `-0.0` is below `0.0`; `x.rsqrt()` is `1 / x.sqrt()`. `pow` beyond the type ends the task (kind 4), and so does a negative exponent of integers (kind 8).
Constants `f32.EPSILON f64.INFINITY int.MAX int.MIN PI TAU E`; `PI * r` is an `f32` when `r` is one (2.6).

## 2.2 Text and runs

| type | what it is |
| --- | --- |
| `str` | text that does not change: address and length of valid UTF-8; becomes a `[u8]` where one is wanted |
| `String` | text that grows; becomes a `str` or `[u8]` wherever one is wanted |
| `[T]` | run of elements that does not change: address and length |
| `mut [T]` | exclusive run: elements may change, the length may not. Only as a parameter or a second name (`let r = mut xs[2..5]`) |
| `[T; N]` | N elements in place; becomes a `[T]` wherever one is wanted |
| `List<T>` | grows; becomes a `[T]` wherever one is wanted |

`let xs = [1, 2, 3]` is a `[int; 3]`; `mut xs = [1, 2, 3]`, `mut xs = []`, `mut xs = [0; n]` are a `List<int>`; `let xs = [0; n]` is a `[int]`.
Rows of a literal: under `mut` a row whose length is a constant is an array inside of the list (`mut b = [[0; 9]; 9]` is a `List<[int; 9]>`), every other row is a list (`mut dp = [[0; w]; h]`, `mut g = [[], []]`). Where rows that can grow are needed, the type is written into the declaration (safe repair).
A `mut` variable that begins with a text is a `String`, one that begins with a run a `List<T>` (`mut s = ""`, `mut s = name`, `mut data = s.bytes()`): it can grow. Memory is taken when it first changes in part, not before; `mut s: str = name` stays a view. The element type of an empty container comes from its uses in the same function. In the other direction a `str` where a `String` is wanted and a `[T]` where a `List<T>` is wanted
(a field, an argument, `s = t`) make a new value (note N2 when memory is needed). A run or list where a `[T; N]` is wanted is accepted, its length is checked (kind 10). `xs[a..b] = ys` stores a run of the same length (kind 10). `List<T>()` and `List<T>.new()` are the same for all containers.

A length is never negative. Where a program gives one (`[x; n]`, `with_capacity`, `reserve`, `resize`, `repeat`, shapes), a value below 0 or a size above 2^47 bytes or elements ends the task (kind 13), and so do `take skip nth truncate` below 0; `chunks windows step_by` below 1, `split("")` and `replace("", …)` are kind 8.
Bytes become text through `str.from_utf8(bytes) -> str ! Error`; a `str` always holds valid UTF-8.

Text is measured in bytes: `s.len()`, `s[a..b]` (a cut inside a character ends the task; `s.slice(a, b)` never fails), `s.byte_at(i) -> u8`, `s.bytes() -> [u8]`, `s.chars()` gives `char`s.
`find("")` is 0, `lines` cuts `\n` and `\r\n`, `trim` removes what `is_whitespace` says. `s[i]` is an error with both repairs (`s.byte_at(i)`, `s.chars().nth(i)`). `==`, `<` compare bytes; runs are compared element by element, whatever holds them (`List<T>`, `[T]`, `[T; N]`). `+` joins;
`a + b + c` is joined at once, with one allocation, and when the first part is a `String` that is not used again its buffer is extended: `s = s + t` is `s += t`, which appends a text or a `char`.

A `char` is accepted where a `str` is wanted and is the text of this one character: `s.split(',')`, `s.contains('x')`, `s += 'x'`. Its methods: `is_digit` (0 to 9) `is_numeric` (Unicode numbers) `is_alphabetic is_alphanumeric is_whitespace is_punctuation is_uppercase is_lowercase`,
`to_uppercase() to_lowercase()` (one character to one), `to_digit(radix: 10) -> int?`, `len_utf8()`. A `u8` has the same methods; they look at ASCII.

## 2.3 Structures, enums, tuples

```rush
struct Particle { pos: Vec3, vel: Vec3, mass: f32 = 1.0 }
struct UserId(int)                                   // a new type; .0 reads the value
struct Ring<T> {
    items: List<T?>
    head: int = 0
    count: int = 0
    invariant 0 <= head && head < items.len() && 0 <= count && count <= items.len()        // made with Ring(items: [None; 16])
}
enum Shape { Circle(r: f32), Box(half: Vec3), Named(str, int), Empty }
enum Level: u8 { Low = 1, High = 5 }                 // int(level), Level.from_int(5) -> Level?
```

- One type can describe a group of fields or parameters. `struct Pair<T> { left, right: T }` has the same layout, field order, visibility checks and reflected fields as two declarations. A default is evaluated separately for each missing value. The names also stay separate in named calls and in patterns (1.3).
- A visible method named `call` with a receiver lets a value be called with the same arguments as that method. `layers[i](x)` evaluates `layers[i]` once. Method lookup, type arguments, default values, effects, visibility and the need for a mutable place all follow the ordinary method rules. A function-valued field keeps its function type.
- Where a `fn(A) -> B` or `dyn fn(A) -> B` is expected, a structure with one matching `call(self, …)` can supply the function. The receiver is evaluated once at its position in the argument list. For example, `xs.map(make())` captures one result of `make()`, even when `xs` is empty. The parameter and result types are checked. A `mut` argument of `call` requires a mutable parameter in the function type. Use an explicit closure for `mut self`.
- The same rule applies when `call` is supplied by a visible trait. A generic receiver needs the corresponding trait bound. A `dyn` receiver dispatches through the trait at run time. [Callback examples](../tests/lang/traits/callback_from_bound.rush) cover both cases.
- Fields with a default may be left out. Leaving out another field is an error with the text of the missing part.
- A field that is not `pub` cannot be reached from another package in any way: not by name, by position in `S(…)` or in a pattern, by `S(..old)`, or by `fields_of<T>()`. One exception: the library may ask for the fields of every type
  that is declared neither in the library nor in a native package; that is how `print`, JSON and tool schemas work.
- Fields of a structure with an `invariant` are changed only by functions inside its braces or in an `impl` in the same file.
- Fields are laid out by the compiler (largest alignment first); `@layout(c)` keeps the order. `size_of<T>()`, `align_of<T>()`.
- `int(e)` of an enum is its number, or its position where no number is written. Enums take the smallest tag; an option of a type with unused values (views, references, enums, `bool`, `char`) has no tag of its own.
- A type that contains itself (`enum Expr { Num(f64), Add(Expr, Expr) }`, `struct Node { next: Node? }`) is held by its address, in a variable, a parameter, a result and a field: taking `node` out of `Some(node)` and storing it
  elsewhere moves the address. The author sees only values.
- `==`, `<`, hashing, `print`, f-strings, `.to_string()`, JSON and `.copy()` exist for every type whose parts have them, that is for all types without resources and functions inside. An `impl` replaces one. Tuples, structures and runs
  are compared from left to right, enums by the order of their variants first; `None` is below `Some(x)`. Maps and sets are equal when they have the same pairs, in any order, and have no `<`.
- `print` and f-strings write a value as its source: `Some(10)`, `None`, `Circle(r: 1.5)`, `[1, 2]`, a text inside another value with quotes; a float with the fewest digits that read back and always a point or an
  exponent (`7.0`, `-0.0`, `NaN`, `inf`; with an exponent from `1e16` on and below `1e-4`: `1.5e-7`); a map as `{"a": 1}`, a set as `{1, 2}`, deques like lists, heaps like lists in the order in which `pop` gives the elements, a range as `0..5`, an error as its text, `()` as `()`, a tensor by rows; one with more than 100 elements shows of each dimension longer than 8 the first three, `…` and the last three.
  A `Duration` has one unit: `h` or `min` when their number is whole (`2h`, `90s` is no whole number of minutes), otherwise the largest of `s ms us ns` in which the number is at least 1 and has at most three places behind the point: `1.5s`, `250ms`, `-3s`, `0s`.
- `match` covers every case or has `_`. The message names the missing cases and offers the arms as text.

`T?` is `Some(x)` or `None`; `T ! E` is `Ok(x)` or `Err(e)`. A plain `x` is accepted where `T?` or `T ! E` is wanted. Comparing an option
with a plain value (`map.get(k) == 3`) wraps the plain side. Methods of `T?`: `is_some is_none unwrap expect map and_then filter ok_or take`; of `T ! E`: `is_ok is_err unwrap expect map map_err and_then context ok err ignore`; `??` gives another value.
`?` after a value that cannot fail is removed (safe repair).

## 2.4 Generics and traits

A `dyn` method may take a function argument such as `fn(str, mut [f32])`. The callback borrows its captures for that method invocation. It can update a captured `mut` variable or pass the callback to another synchronous visitor. Storing or returning a closure that retains a borrowed callback is an error (`E0413`). A callable trait may request a reverse pass through a dynamic receiver with `@differentiable` (11.5).

A trailing generic parameter may have a default. It can refer to an earlier parameter, to a parameter of the enclosing implementation or to a constant of the required kind. Examples include `Block<n = 4, m = n>`, `Pair<T = int, U = List<T>>` and `Channels<s, t = s>` for tensor shapes. A reference to the current parameter or a later one is an error. A default is checked at the declaration and substituted at use. A spelled list with omitted trailing arguments uses the defaults. When a call omits the entire list, inference from the arguments and context takes precedence over defaults.

A dimension parameter of a type alias or a structure may have the default `_`. For `type Mat<r = _, c = _> = Tensor<f32, [r, c]>`, `Mat` names a matrix of runtime sizes, `Mat<2>` has two rows and `Mat<_, 4>` has four columns. Each `_` is independent. A repeated parameter such as `d` in `Mat<d, d>` states an equality (6.4). Array lengths and SIMD lane counts still require compile-time sizes.

```rush
trait Area {
    fn area(self) -> f32
    fn label(self) -> str { f"{self.area():.1} m2" }
}
impl Area for Shape { fn area(self) -> f32 { … } }
fn largest<T: Ord>(xs: [T]) -> T? { … }
fn total(shapes: [dyn Area]) -> f32 { shapes.map(|s| s.area()).sum() }
impl<T: Show> Show for Ring<T> { … }
```

- Generic code is checked once at its definition against the bounds and compiled for each use. `Eq Ord Hash Show Copy` need no bound: what the body needs of them belongs to the summary of the function (3.5) and is
  checked where a type is put in; the message names the line that needs it. A written one is accepted.
- `dyn Trait` is the run-time form. A value whose type has the trait is accepted wherever a `dyn Trait` is wanted: argument, field, element of a list or of a literal. It is stored like a boxed part (2.3).
  A `[Circle]` is not a `[dyn Shape]`.
- An `impl` stands in the package of the trait or in the package of the type; the root package may write any. Two implementations of a trait for one type must differ in the arguments of the trait; two that fit one type at the same time are an error that shows both places. `impl<T> Trait for T` serves all types without an implementation of their own.
  Where arguments of a trait are not known, the implementations for the type are looked at: when there is one, its arguments are filled in; of several, those that contradict what is known drop out, and exactly one has to remain, otherwise the message lists them.
- A trait has functions and constants (`T.MAX`), no types: what depends on the type is an argument of the trait (`Seq<T>`, `Mul<B, R>`).
- **Methods.** `x.name(…)` is the first of these: a function of the type of `x` (for a type parameter: of its bounds); one of what `x` is a view of (`String` as `str`, `List<T>` and `[T; N]` as `[T]`); one of a trait that the type or its view has (two traits: error with `Trait.name(x)` for both); for a container the function of the chain over its elements;
  a field that holds a function (repaired to `(x.name)(…)`); then the tables of other names (9.1). The type is not searched through an option or a result: `m.get(k).len()` is an error with the repair `m.get(k)?.len()`, or `.unwrap()` where `?` is not possible.
  A function with `mut self` needs a place that may change; on a value without a name it is allowed when it has a result that is used (`chars().next()`). `x.name` without parentheses is a field; a function of this name is called (safe repair).
- Traits of the language (forms in `api/0-core.rush`): `Eq Ord Hash Show Copy` (automatic) `Default Add Sub Mul Div Rem Neg Index From<T> Seq<T> Iter<T> Order Writer Num Int Float`. The operators have the type of the other side and of the result as arguments, `trait Mul<B, R> { fn mul(self, other: B) -> R }`.
  Arguments of a trait that an `impl` leaves out are read from its functions, so `impl Mul for Vec3 { fn mul(self, k: f32) -> Vec3 { … } }` is complete, and a type may have several (`Vec3 * f32`, `Vec3 * Vec3`). A second `impl` of a trait for the same type with the same arguments is an error (`E02`) at the second one, also when it has other functions. `a op b` takes the implementation for the type of `a` whose argument is the type of `b`; a constant takes the only one whose argument is a number type; otherwise the only one to whose argument `b` can be converted (2.6); otherwise it is an error with the list.
  `a *= k` is `a = a * k`; `2.0 * v` needs an `impl Mul for f32 { fn mul(self, v: Vec3) -> Vec3 { … } }`. A type with `Index` is read with `x[k]`; with `IndexMut`, whose `index_mut` gives a place inside of it, it is changed with `x[k] = v`, `x[k] += v`, `x[k].hp -= 1`. `index_set` is called for a plain `x[k] = v` and may be replaced where a new key is to be inserted.
- A type parameter may have a default, which counts when neither the arguments nor the wanted type say what it is: `fn parse<T = Json>(text: str) -> T ! Error`.
- **Lower-case parameters** are numbers. One that stands in `[T; n]` or `simd<T, n>` is a constant and makes machine code of its own: `fn dot<n>(a: [f32; n], b: [f32; n]) -> f32`; an argument that does not say the number is an error with the repair to write it. One that stands only in dimensions of tensors is known at run time, and one machine code serves all sizes: `fn trace<n>(t: Tensor<f32, [n, n]>) -> f32`.
  In the place of the whole list of dimensions it is a *shape* of any rank, and `Shape<s>` is the type of `t.shape`: `fn rms_norm<s>(x: Tensor<f32, s>) -> Tensor<f32, s>`; each rank makes machine code of its own.
- Closures: a parameter of type `fn(A) -> B` is compiled together with the function it is given to and costs nothing. `return` and `?` end the closure; `break` and `continue` cannot leave it. A closure in a `let` gets the types of its parameters from its first use and has one type. A closure uses the variables of the function around it and may change those declared with `mut`. While it (or a chain made with it) is alive, a variable that it changes
  is used only through it (rule X), and a variable that it only reads is seen as it was when the closure was made (rule S). `dyn fn(A) -> B` can be stored; it owns copies of what it uses, like a closure given to `spawn`; changing an outer variable in one of these is an error. `fn(A) -> B` in a field, an element, a result or behind `static` is repaired to `dyn fn(A) -> B`.

## 2.5 Sequences

`for x in e` works for ranges, tuples of ranges (`for (y, x) in (0..h, 0..w)`: all combinations, the last one fastest), runs, lists, deques, sets and maps (in order of insertion, a map gives pairs), channels and everything with `Seq` or `Iter`.
A range is a value of the type `Range` and has the functions of a chain too: `(0..n).rev()`, `(1..4).map(f)`.

```rush
trait Seq<T>  { fn len(self) -> int; fn at(self, i: int) -> T }     // position known: loops over it become vector code
trait Iter<T> { fn next(mut self) -> T? }                           // one after the other
```

Chains are lazy and cost what the loop costs that one would write by hand:
`map filter filter_map flat_map flatten zip enumerate rev step_by skip take skip_while take_while windows chunks inspect scan chain dedup`, ended by
`sum product min max min_by max_by mean count any all find position fold reduce first last nth collect join for_each group_by partition to_map sorted sorted_by sorted_by_key unzip`.
`collect()` gives a `List`, or the container the context asks for; when results `T ! E` are collected and a `C ! E` is wanted, the first error ends it. A key that comes twice keeps its first place and gets the last value; `group_by` keeps the order in which the keys first appear. `min max min_by max_by first last nth find position reduce` give `T?`; of equal elements `min` and `max` give the first, and a number wins over NaN.
`chunks(n)` gives runs, the last one may be shorter; `array_chunks<3>()` gives `[T; 3]` only and `remainder(3)` the run behind the last whole one. `mean` of nothing is NaN. In a sorted run `binary_search(k)` gives the first of equal elements, `lower_bound(k)` is the first position that is not below k, `upper_bound(k)` the first above it, `partition_point(|x| …)` the first where the condition fails.

**`Chain<T>`** in a signature of the library stands for a type that only this chain has; that is why a chain costs nothing. It cannot be written in a program (error with the repairs): a parameter is `xs: [T]`, or `fn f<S: Iter<T>, T>(s: S)`; a result or a field is a `List<T>`, made with `.collect()`.
Where a sequence of the library wants a `[U]` to walk over it once (`zip chain extend flat_map`), a chain is walked and not stored.

A chain is a value: `let c = xs.map(f)` uses the variables around it like a closure, and every use of `c` begins at its first element. `mut it = s.chars()` can also be moved by hand: `it.next()`, `it.peek()`.
A chain with a name that is used once computes nothing until then and costs nothing in between. Its elements are stored where it is declared (`.collect()`, note N2) when it is used more than once, or in a loop or closure that does not contain the declaration, or by position
(`c[i]`, `sort`, a `[T]` or `List<T>` is wanted), or when one of its closures has an effect or changes a variable (functions of the program are read for that; one that cannot be judged counts as having an effect). `c.len()` counts and stores nothing. Steps that are cheaper than a load are computed again instead; a chain without an end (`0..` without `take`) stays as it is.
Directly after a chain, `s.split(",")[1]` is the element, which must exist, as in a list.

`sort()`, `sort_by(|a, b| a.age < b.age)`, `sort_by_key(|x| x.age)` change a list in place (stable); `sorted…` give a new one. Floats sort in total order, NaN last. The closure of every `_by` answers "does `a` come before `b`?"
with a `bool`, an `Ordering` (`a.cmp(b).then(…)`) or a number below zero (`a - b`): the trait `Order` is implemented for all of them. `sort()` of numbers, `char` and `bool` needs no memory in a `noalloc` function.

## 2.6 Inference

Types are written in signatures, fields and constants, nowhere else. Inside a function every expression gets its type once, in the order of the text; nothing is tried and taken back, and a later line never changes what an earlier one computes. A type that stays unknown is an error that shows where to write it. Function results are never inferred.

**A constant number has no type until it is used.**

1. It takes the type that is wanted, or that of the other operand; otherwise it is an `int` or an `f64`. An integer constant may become a float, a float constant never an integer. A sign in front belongs to it (`-9223372036854775808`). A value that does not fit is an error; when it fits into `u64` only, the repair writes the type (`mut h: u64 = 0xcbf29ce484222325`).
   An operation on constants alone is done in the type that is wanted from the whole, otherwise in `int` or `f64`. The one exception is `/` of two integer constants where a float is wanted: like every quotient of integers used as a float it is an error, with the repairs `1.0 / 3` and `f64(1 / 3)`.
2. `let` and `const` without a type give the number a name: every use is the number again, so `let dt = 0.1` is an `f32` beside an `f32` and an `f64` beside an `f64`.
3. A `mut` variable has one type, and its first line decides it: `mut n = 0` is an `int`, `mut s = 0.0` a float, of the type of the first float that meets it further down (a value assigned or added to it, the other operand, a parameter it is given to, a result, the argument of its own method: `best.max(x)`), otherwise `f64`. The text decides, not what runs: in `if c { s += a } else { s += b }` it is `a`.
   `mut s = 0` that gets a float later is repaired to `mut s = 0.0`; when `s` was also used as an integer (`/ % & | ^ ~ << >>`, index, limit of a range, argument for an integer) that is an error with this repair.
4. Inside of a value (`let xs = [1, 2]`, `Some(1.5)`, a tuple) an integer constant is an `int` unless something else is wanted there, and a float constant a float as in 3: `let data = [0.5, 1.5]` becomes a `[f32; 2]` by `mean(data)`.
5. Empty containers and `None` take their type from the first line that says it.

**What a value becomes where another type is wanted.** A type is wanted by a written type, by the place of an assignment, a parameter, a part of a structure or variant, a result, the element or part of a literal whose type is known, and by an index (`int`). Nothing is wanted from the receiver of a method, from an operand and from a type argument.
The outermost part of the wanted type chooses the line; the first possibility in it that fits is taken. A value of the same type (it fills in what is unknown) and one of type `never` fit everywhere.

| wanted | accepted |
| --- | --- |
| `T?` | `None`; a value that becomes a `T`, as `Some`; a `String?` for `str?`, a `List<T>?` for `[T]?` |
| `T ! E` | `Ok(x)`, `Err(e)`; a `T ! E1`, whose error becomes an `E`; a value that becomes a `T`, as `Ok`. For `! E` alone the last value of the block is dropped, unless it can fail itself: then it is the result |
| an error `E` (in `Err(e)`, `?`) | an `E1` with `impl From<E1> for E`; for `Error` also a text and every other error |
| an integer type | an integer constant that fits; a `char` constant below 128 for `u8`; an integer type all of whose values fit; an `int`, with a check (kind 6); a `char` for `int u64 u32`. Every other integer: the compiler writes `T(x)` into the text (`seed(u64(n))`, `out.push(u8(h & 0xff))`) and reports it (8.1) |
| a float type | a number constant; an integer, rounded to the nearest (a quotient of two integers is an error, 2.1); a narrower float. An `f64` for a narrower float: the compiler writes `f32(x)` |
| `str` | a `String`; a `char` |
| `String` | a `str` or `char` (copied, note N2) |
| `[T]` | a `List<T>`, `[T; N]`, `mut [T]`, a `Tensor<T, [_]>` of one dimension; for `[u8]` a `str` or `String`; a chain, for which the compiler writes `.collect()`; a run of things that become the wanted rows (`List<List<int>>` for `[[int]]`, `List<String>` for `[str]`): a table of the rows is made, 16 bytes for each, note N2 |
| `List<T>` | a `[T]` or `[T; N]` (copied, note N2); a chain as above |
| `[T; N]` | a run or list; its length is checked (kind 10) |
| `Tensor<T, [_]>` of one dimension | a `List<T>`, `[T]`, `[T; N]`, without a copy |
| `Json`; `Template` | by the table of 9.3; an f-string or a constant text |
| `fn() -> Template` | an f-string or a constant text as well: its values are computed when the function asks for them, so they may not change anything (error with the repair to compute them before) |
| `fn(A) -> B` | a function, a closure, a variant or structure used as a function (`xs.map(Circle)`); a closure that does not change its parameter also for `fn(mut A)` |
| `dyn fn(A) -> B` | the same; it owns copies of what it uses |
| `dyn Trait` | a value whose type has the trait |

Conversions look at the value, never at its parts: a `List<u8>` is no `[int]`, a `List<Circle>` no `[dyn Area]`. A literal has no type of its own yet, so its parts take the wanted type: `[1, 2]` for `[f64]`, `[Circle(1), Rect(1, 2)]` for `[dyn Area]`.
The argument of a `mut` parameter has exactly its type; only a `List<T>`, a `[T; N]` or a part (`mut xs[1..]`) becomes a `mut [T]`. So `let v: f64? = 1` is `Some(1.0)`, `let j: Json? = None` is the option without a value, `let j: Json = None` is `null`, and `return 1` in a function `-> f64 ! Error` is `Ok(1.0)`.

**The common type.** Several values that need one type when none is wanted (elements of a literal, keys and values of a map, arms of `if` and `match`, values of `break`, both sides of `??` and of a comparison, arguments whose parameters are the same type parameter alone, as in `max(byte, n)`) get their common type, from left to right:
`never` with T is T; a number constant takes the type of the others (constants alone: `int`, or a float when one of them has a point); two integer types: the one that holds all values of the other, otherwise `int`; `u64` with a signed type: error with the repairs `int(x)`, `u64(y)`; an integer with a float: the float; two floats: the wider;
`String` with `str`: `str`; two of run, list, array with equal elements: `[T]`; T with `None` or with a `T?`: `T?`. Everything else has none: an error that shows both places. In a map literal the values are `Json` then.

In a call the parameters that contain a type parameter inside of something (`xs: [T]`) decide it first, then those that are T alone, constants last: with `fn f<T>(x: T, xs: [T])` the 3 in `f(3, bytes)` is a `u8`.
The order in which a call fills in its type parameters is in docs/front.md.
