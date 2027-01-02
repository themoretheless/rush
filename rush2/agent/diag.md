# Explanations of errors

The message itself has the place, the reason and often a repair by number. Here stands what the rule is for and what usually helps.

## E0115 the statement should end here

Two statements stand on one line, or a sign of another language is in the text. A line ends a statement; `;` separates two on one line.

```rush
let a = 1
let b = 2; print(a + b)
```

## E0201 a name is not known

The name is declared nowhere, or in a block that has ended, or it needs its module: functions of the library are called `fs.read_text`, types need no module. `search` finds the right name; a closure of an earlier cell does not stay, a function does.

```wrong E0201
fn f() -> int { totl + 1 }
```

## E0203 a name means several things

Several modules have it. Write the module in front.

## E0204 a name is declared twice

In one file every function, type and constant has its own name; there is no overloading. Parameters with a default, or a type parameter, often do what an overload would.

```wrong E0204
fn size(x: int) -> int { x }
fn size(x: str) -> int { x.len() }
```

```rush
trait Sized { fn size(self) -> int }
impl Sized for int { fn size(self) -> int { self } }
impl Sized for str { fn size(self) -> int { self.len() } }
print(3.size() + "abc".size())
```

## E0206 a value has no such method or field

`near` shows what the type has. A method of another type often needs a conversion first: `x.to_string()`, `xs.collect()` behind a chain, `f64(n)`.

```wrong E0206
let n = 5
n.push(1)
```

## E0314 the number of arguments is wrong

The signature stands in the message. Fields and options are given by name: `Item(name: "tea", price: 2.5)`.

```wrong E0314
fn add(a: int, b: int) -> int { a + b }
add(1)
```

## E0308 the types do not fit

`want` is what the place needs, `got` what stands there. Nothing converts by itself where something could be lost: `f64(n)`, `int(x)`, `u8(x)`, `f"{x}"`. The last expression of a function is its result.

```wrong E0308
fn half(n: int) -> f64 { "no" }
```

```rush
fn half(n: int) -> f64 { f64(n) / 2 }
print(half(5))
```

## E0320 nothing says which type this is

An empty container or `None` gets its type from the first line that uses it. If there is none, write it: `List<int>()`, `Map<str, int>()`.

```wrong E0320
let xs = []
print("done")
```

## E0326 the question mark has nothing to do, or nowhere to go

`?` stands behind a value that can fail (`T ! E` or `T?`), inside of a function that can fail in the same way. To turn an option into an error: `x ?? return Err("why")`.

```rush
fn first(xs: [int]) -> int ! Error { let x = xs.first() ?? return Err("no elements"); x }
print(first([7])?)
```

## E0342 a condition with let is joined by && only

Behind `||` nobody knows whether the name has a value. Test without a name (`x is Some(_)`) or use `match`.

## E0350 a missing expression

Write `?body` in a draft when you know where an expression belongs. The checker shows its expected type and the names in scope. A candidate can have the right type and still compute the wrong answer. Choose the expression and test the result.

```wrong E0350
fn twice(n: int) -> int { ?body }
```

```rush
fn twice(n: int) -> int { n * 2 }
test "double" { assert twice(21) == 42 }
```

For the message `cannot be recorded`, automatic differentiation cannot record the indicated operation. Follow the reason in the diagnostic.

## E0401 to E0406 two places at once

A value is changed while something else still looks at a part of it, or a part of it is changed twice in one call. Take what you need first (`let n = xs.len()`), or work on a copy (`mut own = xs`).

## E0502 this place allows no effects

Constants, contracts and the first value of a `static` are computed while compiling: no files, no time, no printing.

## E0604 it fails in every run

The compiler has found that the check fails whenever the program comes here: an index behind the end, an `assert` that is false. In code that should show this, use a value that is computed at run time, or `attempt { … }`.

```wrong E0604
let xs = [1, 2, 3]
xs[7]
```

## E0702 a parallel loop cannot be left

Its rounds run at the same time, so `break`, `return` and `?` have no meaning. Collect a result for each round and look at them behind the loop.

```wrong E0702
par for i in 0..10 { if i == 5 { break } }
```

## E0801 native code

`extern`, raw memory and attributes that the compiler believes are possible only in the library and in packages the user has accepted.

## E0900 a mistake of the compiler

Not of your code. Write the step in another way, and tell the user: the smallest program that shows it helps.
