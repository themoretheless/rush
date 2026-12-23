# The tree after the checker

What `check.r` leaves in `ty`, `cv`, `rf`, `xt` of the nodes of a body; the flow analysis, the prover and the lowering read it.
`check_program(f, all)` reads everything outside of the library and whatever that uses; `all`: the library as well. `build/checktest -t FILE...` prints the tree
(`line:column text type = reference > conversions to type`), `tests/check/cases/*.out` are examples.

## 1. For every expression

- `ty[n]` type of the value the node itself makes, without unknowns. `TY_NEVER`: control does not come out of it. `TY_ERR` only together with a message.
- `cv[n]` what happens to this value before the parent sees it: up to four conversions `CV_*`, one byte each, the first one in the lowest byte, and in the upper 32 bits
  the type after all of them. 0 = nothing happens. `seen_type(f, n)` gives the type the parent sees.
- A block, `if`, `match`, `loop` with a value converts inside: each arm has, after its own conversions, the type of the whole or `TY_NEVER`.
- A body, block, `if` or `match` whose type is `()` drops the value of its last expression, if there is one: arms may have any type then.
- `K_META` as a type: the node names a type (`List` in `List<int>()`, `T` in `size_of(T)`), it has no value.
- `K_MUT(T)`: the node is a place. `N_MUT` around a place, calls that return `mut T`. Where a value is wanted the parent reads it, without a conversion of its own.

| `CV_*` | |
| --- | --- |
| `WIDEN NARROW TOFLOAT FWIDEN` | numbers; `NARROW` is checked (kind 6). `char` to `int` is `WIDEN` |
| `SOME OK` | the value becomes `Some(x)`, `Ok(x)`; `()` to `() ! E` as well |
| `ERROR` | an error (or the error inside of a result) becomes a wider one: `from_find` tells how, without an `impl From` it is `Error` with the text of `Show` |
| `FREEZE` | `List<T>`, `[T; N]`, `mut [T]` seen as `[T]`; `String` as `str`; a text as `[u8]`; `List`, `[T; N]` seen as `mut [T]` where the type after it says so. No copy. Also the receiver of a method and the container under an index |
| `ROWS` | `List<List<T>>`, `[[T; N]; M]`, … seen as `[[T]]`, `List<String>` as `[str]`: a new run with a view of every row, for as long as the value is used |
| `TEXT` | a `char` where a `str` is wanted: a text of its own with this character, as `f"{c}"` makes it: `s.split(',')`, `s.replace('a', "b")` |
| `GROW` | `str` to `String`, `[T]` or `[T; N]` to `List<T>`: a copy unless flow finds it superfluous |
| `EXACT` | run, list or text of bytes where a `[T; N]` is wanted: the length is checked (kind 10) |
| `DYN` | a value of a type with the trait becomes `dyn Trait`; a function becomes `dyn fn` |
| `ITER` | `x.iter()` is called on the value: before a method of `Iter`, and on what a `for` runs over. Often behind `FREEZE` |
| `PLACES` | in the head of a loop, on `mut xs` or on the container in front of a chain (`mut xs.skip(1).rev()`): `iter_mut()` of the container is called, a sequence whose elements are places. For a run that is `RunPlaces<T>`, a `Seq<mut T>` |
| `SHAPE` | a tensor whose sizes are known only at run time where the type names them (`[_, _]` as `[n, n]`): they are compared, kind 10 |
| `TENSOR` | a run seen as a tensor of one dimension, no copy; behind `FREEZE` for a list or an array |
| `JSON` | `Json.from(x)` is called |
| `ITEMS` | a tensor of one dimension as the run of its elements, no copy |
| `NEVER` | control does not get here |

## 2. Names and paths (`N_NAME`, `N_FIELD`, `N_INST`)

| `rf` | meaning |
| --- | --- |
| `RK_LOCAL + number` | variable, `f.lo` |
| `RK_DECL + declaration` | function, constant, static. `xt` = list of type arguments (`f.ty`): first those of the impl, then its own |
| `RK_VARIANT + number` | variant without fields; `ty` is the enum. With fields and used as a function: `ty` is a function type |
| `RK_TYPE` | the name is a type, `ty` = `K_META` of it |
| `RK_TYPE + type number of the K_PAR` | integer parameter used as a value, `ty` = `int` |
| `RK_FIELD + number` | field of the object (`N_FIELD`, `N_TUPAT`). On a `Soa<S>` the column of field `number` as a run. On an index variable or an integer parameter (`i.len`): the number of its values |
| `RK_METHOD + function` | `N_FIELD` of a call that is a method: `ty` = `()`, only the call counts |
| `RK_MODULE + number` | module, only below another `N_FIELD` |
| `RK_BUILTIN + MB_*` or `B_TYPE_NAME` | `T.name T.is_struct T.is_enum T.is_number t.shape`, members of the description of a field or variant (section 7) |

`let dt = 0.1` gives a number a name. Where the name is used the node has become the number, or the operation on numbers, itself (`N_INT`, `N_FLOAT`, `N_UN`, `N_BIN`); its numbers keep
`rf = RK_LOCAL + number of the variable`, for messages only. So a use may have another type than the variable, and closures do not capture such a variable. An operation on floats keeps its name (`let c = a * a`): written in the place of
the name it would be rounded once together with what stands beside it.

`a.b.c` through modules and types is one path: the outermost node that names a thing carries `rf`, the parts below it say `RK_MODULE` or `RK_TYPE`.
A constant without a written type whose value is a number (`DF_NUMBER`) takes the type it is used with: `ty[n]` may be another number type than that of the declaration; the value fits, or the message says so.

Kinds of local names (`f.lo.kind`): 0 variable, 1 parameter (of closures as well), 2 index of a tensor, 3 number of a closure, 4 description of a field or variant, 5 `result` in `ensures`,
6 name behind `forall` and `exists`, 7 a name nobody knows, 9 second name of a place (`let r = mut a.b`, `for p in mut xs`, names of a pattern on `mut x`).

## 3. Calls (`N_CALL`)

| `rf` | meaning |
| --- | --- |
| `RK_DECL + d` | function called by its name or as `T.f(...)`; `xt` = type arguments |
| `RK_METHOD + d` | `a` is an `N_FIELD` whose object is parameter 0; `xt` = type arguments. A method of a trait on a generic parameter, or found through a trait: d is the function of the trait |
| `RK_VARIANT + number` | makes a variant, `ty` is the enum |
| `RK_NEW` | makes a structure, `ty` is the structure; or a vector `simd<T, N>(…)` with one argument for all lanes or one for each |
| `RK_CALLVAL` | `a` has a function type |
| `RK_TYPE` | conversion of a number: `f32(x)`, `int(x)`; one argument, target `ty[n]` |
| `RK_TYPE + type` | `Enum.from(number)`: the type is the option it gives |
| `RK_BUILTIN + MB_*` | section 7 |

- Every `N_ARG` has `rf = RK_FIELD + number` of the parameter (as in `I_PARAMS`, self = 0) or of the field. The arguments are evaluated as written. What is missing takes the default of
  the declaration. `..old` has `rf = 0`. Arguments that are types (`size_of(T)`) have `rf = RK_TYPE`, the types are in `xt`.
- Of a function of a trait `xt` begins with the type that stands for `Self`, then come the arguments of the trait, then its own. So `T.new()` and `x.f()` on a `K_PAR` tell in the same way
  whose implementation is meant; the lowering replaces parameters by types and asks `impl_find`.
- `T(...)` calls `T.new` where the fields are not visible or the arguments cannot be the fields: then `rf = RK_DECL + new`.
- An argument for a `mut` parameter is an `N_MUT` node; the receiver of a `mut self` method is the bare place, or a value without a name.
- The receiver has its conversions in `cv` (a `List` that is used as a run has `CV_FREEZE`).
- A result of type `K_MUT(V)` is a place (`m.entry(k, 0) += 1`).
- After a safe repair of a foreign form the old nodes may stay without types: the program is checked again before anything else reads the tree. `s.split(",")[1]` is legal and rewritten
  into `s.split(",").nth(1).unwrap()`.

## 4. Operators

- `N_BIN`, `rf = 0`: operation of the machine. After their conversions both sides have the type in which it is done (shifts: the left one; the count is any integer type). Comparisons give `bool`.
  `==`, `<` on structures, enums, tuples, runs: part by part, with `impl Eq`, `impl Ord` where one exists. `+` on text gives a new `str`.
- `rf = RK_METHOD + function`: operator of a trait, left = self, right = argument; `xt` as in a call. `N_ASSIGN` with an operator in the same way, `N_UN` for `Neg`.
- `a ?? b`: when the types are numbers, `ty` may be wider than what is inside of the option (`bytes.first() ?? n` is an `int`); the value that is taken out is widened, `b` has its conversion.
- `N_ASSIGN` with an operator on numbers: the operation is done in the type of the right side after its conversions, the result goes back into the type of the place, checked when that is narrower.
- `(a, b) = (b, a)`: the left side is an `N_TUPLE` of places with a tuple type; all values are made before the first place changes.
- `N_CHAIN`: all operands are converted to one common type.
- `??`: the right side is converted to the type of the whole; the left side is an option or a result. Is the right side an option itself, so is the whole: the left value is kept as it is.
- `N_TRY`: `rf = 0` or `RK_DECL + from`: the function that converts the error; the type of the error leaving is in the result type of the function around it. `CV_ERROR` in `cv` means the same for a value.

## 5. Statements, patterns, closures

- Constants have the type they are used with: an `N_INT` with `ty = f32` is a float. `N_STR` may be `String` through `CV_GROW`.
- `N_INDEX`: on a run, array, text, list (converted by `CV_FREEZE`), vector, tensor: `rf = 0`; a part (`N_RANGE`) has the type of a run or `str`. Everything else: `rf = RK_METHOD + function` of
  `Index` (value), `IndexMut.index_set` (the whole element gets a value) or `IndexMut.index_mut` (every other change), `xt` = container, key, element.
- `N_FOR`: `ty` = type of the elements. `rf = 0` for ranges and tuples of ranges, otherwise `RK_DECL + trait` (`Seq` or `Iter`) and `xt` = list with the type arguments of the trait. With `mut xs` the elements are places.
  A range of `char` gives `char`. Containers without `Seq` have `CV_ITER`.
- Patterns: `ty` = type of the value they look at. `P_BIND`: `RK_LOCAL` or, when the name is one, `RK_VARIANT` or `RK_DECL` (constant). `P_CTOR`: `RK_VARIANT` or `RK_NEW`, its `N_ARG` have `RK_FIELD + number`.
  `P_RUN`: `rf` = variable of the middle part.
- `N_CLOSURE`: `d` = its number in `f.lo` (kind 3, type `K_FN`); variables inside have `own = -number`; `xt` = list (`f.ast.pool`) of the outer variables it uses. `N_CPAR` has the type of the parameter.
- Local names of one declaration, those of its closures included, have consecutive numbers from `I_LOCALS` on, parameters first; `I_NLOCALS` is their number. The same for the values of constants,
  statics, tests and for defaults of fields and parameters: whatever is an expression of its own belongs to a declaration with `I_LOCALS`.
- Statements have `ty = TY_NEVER` when control does not go on behind them, otherwise `TY_UNIT`.
- The body of a cell (function `cell`) has the type of its last expression.

### Chains and maps with a name

- `let c = xs.map(f)` whose elements are stored where it is declared (spec 2.5) has a `.collect()` in the tree behind its value, and `c` is a `List<T>` at every use; note N201. That is so when it is used more than once
  or inside of a loop or closure, or when a function it calls changes a variable, is a function of the program or prints. By position: E0329 with the certain repair `.collect()`.
- `mut it = xs.map(f)` is moved by hand: behind the value stands `.iter()`, `it` is the `Cursor` of the chain.
- `N_MAP`: `ty` = `Map<K, V>` or `SortedMap<K, V>`, keys and values have their conversions; `new` and `insert` are among the functions needed. `{}` where a value stands has become an `N_MAP` without entries.
- `CV_JSON`: `Json.from<T>(x)` is called, `T` = the type before it. `{"a": 1}` as a `Json` is a `Map<str, Json>` with `CV_JSON`, `[1, "x"]` a `[Json; 2]` with it, `None` an option with it (it is `null`).

- `for a, b in e` and `x as u8` are gone behind the checker: the loop has the pattern `(a, b)` over a sequence of pairs (`e.enumerate()` where the elements are none), the conversion is `T(x)`, `T.wrapping(x)` or `T.saturating(x)`.
- A function with the result `mut T` whose last expression is a place has an `N_MUT` around it.
- A type parameter with a default (`fn parse<T = Json>`) has it in `xt` when neither the arguments nor the wanted type said something.
- `Tensor.from([[1, 2], [3, 4]])` has two arguments: the elements row by row and the shape.

### Templates

An f-string or a constant text where a `Template` is wanted has become the call `Template(parts, names, values)` (`RK_NEW`) with three array literals; each value is a call of a function of `std/core/template.rush`:
`value_of` for types with `ToValue`, `value_bytes` for bytes, `value_shown` for types that print themselves and for values with a format, `value_json` of `std/json.rush` for everything else. The callee of these calls is an `N_NAME` with the name 0;
its `rf` says what it is. Nothing behind the checker needs to know templates.

Where a `fn() -> Template` is wanted, the text is **an ordinary closure** without parameters (`N_CLOSURE`) around this call, not a conversion. Its values may not have an effect or change a variable (E0606).

## 6. Tensors

- `_` for all dimensions in a signature is `[_; s]`, s the only shape parameter of the function or its impl: as many dimensions, open sizes. A size `_` in the type is `K_NUM` with -1.
- Equal names in the types of the parameters (`[n, n]`) are compared at the entry of the function, because an argument may have open sizes there (kind 10).
- `+ - * / %` with a tensor: `rf = 0`, element by element; both are tensors, whose shapes are compared (kind 10) where the types do not say that they are equal, or one is a number with the type of the elements.
- `w[i, j]` on elements with the trait `Packed`: `rf = RK_METHOD + get`, `xt` = the element type, `ty` = `f32`: element `j % block()` of the block. `block` is among the functions needed.
- `reshape([_, 4])`: the entry `_` is the number -1; the function computes it.
- `N_ARG` of the index list of `N_TLET` and `N_REDUCE`: `rf = RK_LOCAL + number` of the index variable, `ty` = its range as the type of a dimension (`K_NUM`, `K_PAR`; -1 = known only at run time),
  `d` = the `N_INDEX` that gave the range and `xt` = the position in it; `d = 0`: the range is written (`a`).
- `N_TLET`: `rf` = the new variable. `N_REDUCE`: its value after the conversions of the body has the type in which it is computed.
- A name with an index and a call behind it that is no reduction (`handlers[i](x)`) has become an `N_CALL`.

## 7. Loops over the fields of a type

`for f in fields_of<T>()`, `for v in variants_of<T>()` (`fields_of(T)` is read by the rule for types that stand where no parameter takes one), `for f in v.fields`: `rf` of the `N_FOR` is `RK_BUILTIN + MB_FIELDS` or `MB_VARIANTS`, `xt` = list with `T`. The loop variable has kind 4 and the type `K_META` of
`f.Type`, a parameter of kind `PK_FIELD` that the lowering replaces by the type of the field, once for every copy of the body; `K_META` of the enum for variants.
Members are `RK_BUILTIN + MB_NAME MB_INDEX MB_DOC MB_HAS_DEFAULT` at the `N_FIELD`, `MB_GET MB_AT MB_DEFAULT MB_IS MB_MAKE` at the `N_CALL`. Numbers: `check_meta.r`.

## 8. Effects and rights

`info(f, d, I_EFFECTS())` has the bits `EF_*` of a function, `info(f, d, I_RIGHTS())` its outer effects with their places: in `f.de.pool` the number of entries, then for each the bit, `RT_*`, a value and the node that names it.

| `RT_*` | value |
| --- | --- |
| `RT_TEXT` | the name whose text is the place. The text is followed through constants, `let` and f-strings. An address has become its host: `https://api.x.com/a` is `api.x.com`, `http://x.com` is `x.com:80` |
| `RT_PARAM` | number of the parameter; of a host with its port `host + 1024 * (port + 1)` |
| `RT_OPEN` | computed. 0, or the name of the known beginning: `sample/` of `f"{root}/{n}.txt"` with `let root = "sample"` |
| `RT_ALL` | everything of its kind |

A function of the library with `uses …` has these places and none of those of the system layer below it. The first line `uses …` of a file adds places and forbids nothing, except `uses none`; an entry without an argument is E0501. For a cell (`RF_CELL` at the function that
the parser makes of its statements) every computed place other than `fs.read` has to be covered by the line, otherwise E0501 with the whole line as one repair.
