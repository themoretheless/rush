# 1. Syntax

## 1.1 Text and tokens

Source is UTF-8, extension `.rush` or `.r` (7.2); anything else is an error at its position, and so are control characters (except tabs and line ends, which are `\n` and `\r\n`; a lone `\r` is an error) and characters that change the direction of text, unless they are written as an escape. Comments `// line`, `/* nested */`; `/// text` documents the next declaration, `//! text`
the file. Names: letter or `_`, then letters, digits, `_` (ASCII; other letters are an error with position).
Types, traits, type parameters, variants and constants begin with a capital letter, except the built-in types; a name that does not is repaired everywhere. Lower-case names in generic parameters are numbers or shapes (2.4).

Hard keywords: `fn let mut const static struct enum trait impl if else match for in while loop break continue return true false
self Self pub as is`. Behind a dot, in front of a `:` and behind `fn` they are names too (`mcp.shop.search(in: "title")`). Words with a meaning only in their position (usable as names elsewhere): `uses requires ensures
invariant decreases old result forall exists assert prove lemma by exhaust total noalloc notrap par gpu scope spawn attempt region test
bench where type use trusted extern dyn never strict`.

| literal | |
| --- | --- |
| `42 1_000 0xff 0b1010 0o17` | integer constant; takes the type the context wants, otherwise `int`; a constant that does not fit is an error |
| `1.5 1e-3 1_000.0` | float constant; context type `f32`, `f16`..., otherwise `f64`. An integer constant is accepted where a float is wanted. The point belongs to the number only when a digit follows: `1..5`, `1.max(2)`, `t.0.1` |
| `'a' '\n' '"' '\'' '\\' '\0' '\u{1F600}'` | `char`, with the escapes of a text; where a `u8` is wanted and the code is below 128 it is a `u8`. More than one character in single quotes is a text: the quotes are repaired |
| `"text"` | `str`; escapes `\n \t \r \0 \\ \" \' \xHH` (up to `\x7f`; `b"…"` takes every byte) `\u{H}`; `"""` for several lines: the indentation of the closing quotes is removed, the line end behind the opening quotes does not count, the one before the closing quotes does; in front of the closing quotes stand only blanks (`E01`) |
| `f"x = {x:.2} {name}"` | text with values, see below; `{{` and `}}` are braces; `{x=}` prints `x=5` |
| `b"bytes"`, `r"no \escapes"` | `[u8]`, `str` |
| `true false`, `None`, `()` | |
| `[1, 2]`, `[0; n]`, `{"a": 1, "b": 2}` | runs and lists (2.2); `Map`, `SortedMap` or `Json`, whichever is wanted; otherwise a `Map`, and a `Json` when the values have different types |
| `{}` | behind `=`, as an argument, an element or a part of a value an empty map (`mut count = {}`). As the body of a function, loop, branch, arm or closure an empty block, unless a map or a `Json` is wanted there |

A placeholder in an f-string is `{` expression `=`? (`:` format)? `}`. The expression is ordinary source, quotes included: `f"{m["k"]} {a + b:>6}"`; the format begins at the first `:` outside of
brackets and quotes; `\"` inside is read as `"`. format = (fill? (`<` `>` `^`))? `+`? `#`? `0`? width? (`.` digits)? (`x X b o e ?`)?. Width and digits are numbers or `{name}`. Digits count the
places after the point; values are rounded exactly, halves to the even digit. Without a side numbers stand right, everything else left. `{n:.2}` of an integer gives `5.00`, `{s:.3}` cuts a text to 3 characters, `{:x}` of a negative number is `-ff`, `{:e}` is `1.5e3`; `0` fills numbers only;
width counts characters, and an odd blank of `^` stands on the right. The endings `f`, `d`, `s` of Python are accepted and dropped.

**Templates.** Where a `Template` is wanted, an f-string is not put together: the function gets the pieces of text, the source of each value as its name, and the values (9.3). `db.query<Note>(f"select … where id = {id}")` binds `id`, `log.info(f"started on {port}")` keeps `port` as a field.
A constant text is accepted too; a `str` that was computed is an error ("written in place, so that no text of a user becomes SQL").

**Lines.** The end of a line ends a statement, a declaration, an arm, a field or a part of a map; `;` does the same and is removed. It is ignored

1. inside of `( )` and `[ ]`; the innermost open bracket decides, so lines count again inside of a block that stands in an argument;
2. where the grammar cannot end: behind an operator with two sides, `,` `=` `->` `=>` `.` `:`, and in front of a `{` that a head still needs;
3. when the next line begins with something that only stands in the middle: `.` `??` `&&` `||` `+` `/` `%` `+%` `-%` `*%` `+|` `-|` `*|` `==` `!=` `<` `<=` `>` `>=` `<<` `>>` `^` `..` `..=` `=` and the other signs of assignment, `as` `is` `else` `->` `=>`; or with `-` `*` `&` `|` **and a blank behind it**;
4. behind a signature or the head of a loop when the next line begins with one of its clauses (`where requires ensures uses noalloc notrap total decreases invariant`).

A line that begins with `(` `[` `{` `?` `!` `~`, or with `-` `*` `&` `|` and no blank behind it, begins a statement: `(a, b) = (b, a)`, `-1`, `|x| x + 1`. A closure without parameters as the last line of a block is written in parentheses, because `||` continues the line above.

```text
let total = subtotal          let y = x
    + tax                     -1                  // a statement of its own: the value of the block
    - discount                                    // the line begins with `-` and a blank: total = subtotal + tax - discount
```

## 1.2 Grammar

Every text has one reading; the grammar was tested with a tool that finds all of them.

```
'x'  this token     NAME INT FLOAT CHAR STRING FSTRING BYTES     LABEL  a NAME of a loop around this place     BAR  '|' in an expression
WORD any NAME or word of the language     END  line end, ';', or in front of '}' and of the end of the text
x*  x?  x+    x,*  list inside of brackets, a comma behind the last part is allowed    x,+  at least one, no comma behind the last
~x  x stands on the same line     ^x  no blank in front of x     !x  what follows is not x, &x  what follows is x (nothing is read)
h(x)  head: inside of x a '{' is not read, it opens the body     free(x)  ends this inside of brackets     [no h]  not in a head
A token without ~ may stand on the next line. '>' is always one token; '>>' '>=' '>>=' are '>' with ^.
```

```
file      = ( rights END )? ( item | stmt END )*                             // declarations and statements in any order, 1.3
rights    = 'uses' ~effect,+
effect    = path ( ^'(' free( expr,* ) ')' )?                                // fs.read("data/"), net("api.github.com"), none, 5.1
item      = attr* 'pub'? ( ( use | alias | const | static | newtype | extern ) END | ( fn | struct | enum | trait | impl | test | bench ) END? )
attr      = '@' NAME ( ^'(' arg,* ')' )?
use       = 'use' ~path ( ~'as' NAME | '.' '{' NAME,* '}' )?
alias     = 'type' ~NAME generics? '=' type
const     = 'const' NAME ( ':' type )? '=' expr
static    = 'static' NAME ( ':' type )? '=' expr                             // only Mutex, Atomic, Once, Channel
test      = 'test' ~STRING ( 'for' param,+ )? clause* block                  // parameters make it a property test
bench     = 'bench' ~STRING block

extern    = 'extern' ~fnhead !clauseword                                     // in trusted code, 7.4
fn        = fnhead block | ( 'prove' | 'lemma' ) ~fnhead block
fnhead    = 'fn' WORD generics? ^'(' param,* ')' ( '->' type | ~'!' ~error? )? clause*
param     = attr* 'mut'? NAME,+ ':' type ( '=' expr )? | 'mut'? 'self'
generics  = ^'<' ( NAME ( ':' bounds )? ( '=' type )? ),* '>'                // a default counts when nothing else says what the type is
bounds    = bound ( '+' bound )*
bound     = path targs?
clause    = where | 'uses' effect,+ | 'noalloc' | 'notrap' | 'total' | 'decreases' h( or ),+
          | ( 'requires' | 'ensures' ) ( NAME ':' )? h( fact )
where     = 'where' ( type ':' bounds ),+
clauseword = 'where' | 'uses' | 'noalloc' | 'notrap' | 'total' | 'decreases' | 'requires' | 'ensures' | 'invariant'

struct    = 'struct' NAME generics? '{' ( ( field | rule ) sep | fn sep? )* '}'
newtype   = 'struct' NAME generics? ^'(' ( 'pub'? type ),* ')'
field     = attr* 'pub'? ( NAME ',' NAME,+ | WORD ) ':' type ( '=' expr )?
rule      = 'invariant' ( NAME ':' )? fact
enum      = 'enum' NAME generics? ( ':' type )? '{' ( attr* variant sep )* '}'
variant   = NAME ( ^'(' ( ( WORD ':' )? type ),* ')' )? ( '=' expr )?
trait     = 'trait' NAME generics? ( ':' bounds )? '{' ( attr* ( fnhead ( block END? | !clauseword END ) | 'const' NAME ':' type END ) )* '}'
impl      = 'impl' generics? ( bound 'for' )? type where? '{' ( attr* 'pub'? ( fn END? | const END ) )* '}'
sep       = ',' | END

type      = 'dyn'? fntype | base ( ^'?' | ^'??' )* ( ~'!' ~error? )?         // T?  option, T ! E  result, T !  result with the general Error
error     = !clauseword base
base      = path targs? | 'Self' | '[' type ( ';' expr )? ']' | '(' type,* ')' | 'dyn' ~path targs?
          | 'mut' base                                                       // only in a parameter and in a result, also under `?` and in a tuple of the result
fntype    = 'fn' '(' type,* ')' ( '->' type | ~'!' ~error? )?
targs     = ^'<' targ,* '>'
targ      = type !( '+' | '-' | '*' | '/' ) | !( type ( ',' | '>' ) | '[' ) add | !( '[' type ']' ) '[' ( '_' | add ),* ']'       // the last form: dimensions
path      = NAME ( '.' NAME )*

block     = '{' free( ( stmt END )* ) '}'                                    // the last expression is the value, 1.3
stmt      = fn | let | lettensor | par | loops | NAME ':' loops | NAME ':' loop | assert | simple
let       = ( 'let' | 'mut' ) ( pat ( ':' type )? '=' expr ( 'else' block )? | NAME ( ':' type )? )
lettensor = 'let' NAME ~'[' ( NAME ( 'in' expr )? ),+ ']' '=' expr           // tensor in index notation, 6.4
par       = 'par' ( ^'(' arg,* ')' )? ~( for | lettensor )
loops     = for | while
for       = ( 'strict' ~'for' | 'for' ) pat 'in' ( h( expr ) | h( els ) '..' ) loopclause* block
while     = 'while' cond loopclause* block
loopclause = 'invariant' ( NAME ':' )? h( fact ) | 'decreases' h( or ),+
assert    = 'assert' fact ( 'by' 'exhaust' )? ( ',' expr )?
simple    = !( 'mut' | '||' | '.' ) action
action    = or ( ( '=' | opassign ) expr )? | jump | quant | closure
opassign  = '+=' | '-=' | '*=' | '/=' | '%=' | '&=' | '|=' | '^=' | '<<=' | '>' ^'>' ^'=' | ( '+%' | '-%' | '*%' | '+|' | '-|' | '*|' ) ^'='

cond      = h( condand ( '||' and )* )
condand   = condpart ( '&&' condpart )*
condpart  = 'let' pattern '=' cmp | cmp

fact      = quant | or
expr      = jump | quant | closure | or
jump      = 'return' ~expr? | 'break' ( ~LABEL | !LABEL ~expr )? | 'continue' ~LABEL?
quant     = ( 'forall' | 'exists' ) ( NAME 'in' rng | NAME ':' type ),+ ':' expr              // only in clauses and in assert
closure   = ( '|' ( pat ( ':' type )? ),* '|' | '||' ) ( '->' type block | action )
or        = and ( '||' and )*
and       = cmp ( '&&' cmp )*
cmp       = rng ( ( cmpop rng )+ | 'is' pattern )?                           // a <= b < c means a <= b && b < c, each part evaluated once
cmpop     = '==' | '!=' | !( targs ( '(' | '.' ) ) '<' | '<=' | '>' !( ^'>' | ^'=' ) | '>' ^'='
rng       = els ( ( '..' | '..=' ) els | '..' &( ')' | ']' | ',' ) )?
els       = bor ( '??' bor )* ( '??' jump )?
bor       = bxor ( BAR bxor )*
bxor      = band ( '^' band )*
band      = shift ( ~'&' shift )*
shift     = add ( ( '<<' | '>' ^'>' !( ^'=' ) ) add )*
add       = mul ( ( '+' | ~'-' | '+%' !( ^'=' ) | '-%' !( ^'=' ) | '+|' !( ^'=' ) | '-|' !( ^'=' ) ) mul )*
mul       = cast ( ( ~'*' | '/' | '%' | '*%' !( ^'=' ) | '*|' !( ^'=' ) ) cast )*
cast      = prefix ( 'as' base )*
prefix    = ( '-' | '!' | '~' | 'mut' ) prefix | 'spawn' post | post
post      = primary postfix*
postfix   = '.' WORD | '.' INT | ~'(' free( arg,* ) ')' | ~'[' free( index,* ) ']' | ^'?' | targs &( '(' | '.' )
primary   = INT | FLOAT | CHAR | STRING | FSTRING | BYTES | 'true' | 'false' | NAME | 'self' | 'Self' | '.' ^NAME | hole
          | '(' free( expr,* ) ')' | '[' free( expr,* ) ']' | '[' free( expr ';' expr ) ']'
          | if | match | loop | braces
braces [no h] = block | map | ( 'attempt' | 'region' ) ~block | 'scope' ( ^'(' free( arg,* ) ')' )? ~block
map       = '{' free( key ':' expr ( sep or ':' expr )* sep ) '}'            // `{}`: 1.1
key       = STRING | FSTRING | num | 'true' | 'false'
hole      = '?' ^NAME | '?' !( ^NAME )
index     = expr | NAME 'in' expr | els ( '..' | '..=' ) '^' els             // ^1 is the last position
          | '^' els ( '..' &( ',' | ']' ) | ( '..' | '..=' ) '^'? els )? | ( '..' | '..=' ) '^'? els | '..' &( ',' | ']' )
arg       = ( WORD ':' )? expr | NAME ':' | '..' expr
if        = 'if' 'const'? cond block ( 'else' ( if | block ) | !'else' )
loop      = 'loop' loopclause* block
match     = 'match' h( expr ) '{' free( arm* ) '}'
arm       = pattern ( 'if' or )? '=>' ( block ','? | !block simple sep )

pattern   = pat ( '|' pat )*
pat       = '_' | lit | num ( '..' | '..=' ) num | num '..' !num | ( '..' | '..=' ) num | path ( ^'(' patpart,* ')' )?
          | '{' ( WORD ':' pattern | NAME ':'? | '..' ),* '}'
          | NAME '@' pat | 'mut' NAME | '(' pattern,* ')' | '[' ( pattern | '..' NAME? ),* ']'
patpart   = ( WORD ':' )? pattern | NAME ':' | '..'
num       = '-'? ( INT | FLOAT ) | CHAR
lit       = num !( '..' | '..=' ) | STRING | 'true' | 'false'
```

- Left of `=` stands a variable, a field, an element, a part of a run (`xs[a..b] = ys`), a tuple of these, or a call that gives `mut T` (`m.entry(k, 0) += 1`). An assignment is a statement, never a value.
- `<` opens type arguments only without a blank in front of it and when `(` or `.` follows the matching `>`; everything else is a comparison (`f(a < b, c > (a))`).
- `NAME[…](…)` is a reduction of 6.4 when NAME is one of its names and no variable.
- `is`, `if let`, `match` take a value that ends before `&&` and `||`: `if let Some(x) = a && b` tests `a` and then `b`.

Precedence, tight to loose; operators of one row are left associative:

| | |
| --- | --- |
| postfix | `x.f  x(…)  x[…]  x?` |
| prefix | `-x  !x  ~x  mut x` |
| | `as` |
| | `*  /  %  *%  *|` |
| | `+  -  +%  -%  +|  -|` |
| | `<<  >>` |
| | `&` |
| | `^` |
| | `|` |
| | `??` |
| | `..  ..=` |
| comparison | `==  !=  <  <=  >  >=  is`; a chain `a <= b < c` means `a <= b && b < c`, each part evaluated once |
| | `&&` |
| | `||` |

Evaluation is left to right; section 1.5 says what happens in each form.

## 1.3 Meaning of the less common forms

- `struct Point { x, y: int = 0 }` declares two fields in order. A group needs an explicit type. A leading `pub`, documentation and descriptive annotations apply to each field. An external name (`@name`) or an argument alias (`@alias`) belongs on an individual declaration. Each omitted value gets its own evaluation of the default. The same grouping works in a parameter list, where `mut` applies to every name in the group. A receiver `self` stands separately.
- In a call or constructor `Point(y:, x:)` means `Point(y: y, x: x)`. Names are resolved in scope. Position, evaluation order, access and duplicate argument checks are unchanged. The short form ends at a comma or closing parenthesis.
- `let { x, y: height } = point` infers the structure from the value. `let Point(y:, x: width) = point` gives its name. Fields can be nested and reordered. Each named part must be visible and occur once. Write `..` once to omit the remaining fields. These patterns also work in closures, loops, matches and inside other patterns.
- A value with a visible method `fn call(self, …)` can be called as `layer(x)`. This evaluates the receiver once and resolves `layer.call(x)`, including type arguments, default parameters, trait dispatch and the rules for `mut self`. This applies to fields and indexed values too. A static function without `self` does not make a type callable.

- `f(x, mut y)`: `y` may be changed by the call; the argument is a place. A call without the `mut` gets it by itself when the type owns memory (`List`, `String`, `Map`). A parameter `mut n: int` changes the number of the caller; that is not what `mut n` means in most languages, so the call is an error there with two repairs:
  `n: int` in the head and `mut n = n` as the first line of the function, or `digits(mut x)`. `let p = mut ps[i]`: `p` is a second name for the place `ps[i]` until its last use; meanwhile `ps` cannot be used in another way. `mut p = ps[i]` is a changeable copy.
- `for p in mut ps { p.x += 1.0 }` changes the elements in place. Behind `mut` stands a container, or one followed by `enumerate() rev() filter(f) skip(n) take(n) step_by(n) chunks(n) array_chunks<n>() zip(d)`: `for (i, p) in mut ps.enumerate()`, `for (k, v) in mut m`.
  The elements that arrive in the pattern are second names for their places; positions, keys and the elements of `d` are values. Anything else behind `mut` is an error.
- `x ?? y`: value of an option or result, otherwise `y`. `x?`: value, or return `None` / the error from the function. On an option in a function that gives a result it is an error with the repair `x ?? return Err("…")`; in a function without a result the repair adds `! Error` to its head.
- `let Some(x) = e else { return }`; the block must leave.
- `e is Pattern`, `e is A | B`: `bool`, without names in the pattern.
- In a pattern of `match`, `is`, `if let`, `let … else`, and inside of any other pattern, a name with a capital letter is a variant of the type of the value or a constant, otherwise an error with the nearest one. A name with a small letter is a new variable.
  Alternatives stand anywhere in a pattern and have the same names (`Some(1 | 2)`). An arm that can never be reached is an error. A simple `let A = …`, a parameter and a loop variable may have any name.
- A name may be declared again, also in the same block and for a parameter (`mut n = n`); the new variable hides the old one. A variable declared without a value (`let x: int`) gets it on every path before its first use (`E0408`), a `let` exactly once.
- `S(a: 1, b: 2)` makes a structure; positions are allowed in the order of the declaration (`Vec3(1, 2, 3)`); a variable given by position that has the name of another part is noted (N4).
  `S(..old, a: 1)` copies the rest.
- `xs[^1]` is the last element, `xs[a..b]`, `xs[..n]`, `xs[n..]` are parts. An index may have any integer type, `u64` too.
- `T.f(x)` calls a function of a type. `Shape.Circle(2.0)`, or `Circle(2.0)` where the name is unique or the expected type is known. Where a type of choices is wanted, in a pattern for one, and beside one in `==` and `!=`, `.circle`, `"circle"` and other
  cases of the letters are repaired to the name of the variant (`req.method == "GET"` to `req.method == Get`).
- The last expression of a block is its value only where a value is wanted. Elsewhere it is dropped, and the branches of an `if` or `match` may have different types. Two things nobody uses are errors: a
  `T ! E` (repairs `?` and `.ignore()`), and the value of an expression that changes nothing (`s.trim()`, `mesh.translate(v)`, `x == 1`, `a + b` on a line of its own; repair `s = s.trim()` where `s` is a `mut` variable); a chain with a closure that has effects gets `.for_each`.
- **A function inside of a body** is an ordinary function whose name is visible in this body only, in front of its declaration too; it may call itself. It sees no variable of the function around it: a use of one is an error (`E02`) with the closure as repair (`let add = |x| x + n`).
- **Statements outside of functions.** Declarations and statements stand in any order. The statements are the body of `fn main() ! Error`, so `?` is allowed. Declarations do not see their variables (error with the repair to add a parameter). A file with `fn main` has no statements outside of functions; only the root file of a program and a cell have any.
- `+%` wraps, `+|` saturates, `+` is exact or the task ends.
- `?name` or `?` is a hole: legal for `check`, which tells type, values in scope and candidates; not legal for `run` and `build`.

## 1.4 Foreign spellings

The left side is accepted, the formatter writes the right side; the answer of every tool lists what was rewritten. Spellings that are known by their form are rewritten by the parser. Entries that are members of
a value (`x.count`, `.iter()`, `.items()`, `.clone()`, `.append(x)`, `.toLowerCase()` and the like) are rewritten by the checker, and only when the type of `x` has no member of that name. Other names of the library (`fs.list` for `fs.read_dir`) work in the same way; they are not listed here but in `api/aliases.txt` (9.1).
In the head of `if`, `while`, `for` and `match` a `{` always opens the body; `S { a: 1 }` is read as a structure everywhere else.

| written | canonical | | written | canonical |
| --- | --- | --- | --- | --- |
| `let mut x`, `var x`, `x := 1` | `mut x` / `let x` | | `println!("{} {x}", a)`, `println(x)`, `console.log(x)` | `print(f"{a} {x}")` |
| `val x`, `const x` in a function | `let x` | | `format!("..", a)` | `f"..{a}"` |
| `def f(a: int) -> int:`, `func f`, `function f` | `fn f(…)` | | `vec![1, 2]`, `vec![0; n]` | `[1, 2]`, `[0; n]` |
| `&x`, `&mut x`, `*x` | `x`, `mut x`, `x` | | `panic!("…")`, `todo!()`, `assert!(c)`, `assert_eq!(a, b)` | `panic("…")`, `todo()`, `assert c`, `assert a == b` |
| `&str`, `&[T]`, `&mut [T]`, `&T`, `&mut T` | `str`, `[T]`, `mut [T]`, `T`, `mut T` | | `Vec<T>`, `HashMap<K,V>`, `BTreeMap`, `HashSet`, `VecDeque`, `BinaryHeap` | `List<T>`, `Map<K,V>`, `SortedMap`, `Set`, `Deque`, `MaxHeap` |
| `Option<T>`, `Result<T, E>`, `Box<T>` | `T?`, `T ! E`, `T` | | `i64`, `isize`, `usize`, `double`, `float`, `boolean`, `string` | `int`, `int`, `int`, `f64`, `f64`, `bool`, `str` |
| `Type::new()`, `Shape::Circle(1.0)`, `a::b` | `Type.new()`, `Shape.Circle(1.0)`, `a.b` | | `f::<int>(x)`, `f[int](x)`, `Vec::<int>::new()`, `Map[str, int]()` | `f<int>(x)`, `f<int>(x)`, `List<int>()`, `Map<str, int>()` |
| `S { a: 1, b }`, `S { a: 1, ..old }` | `S(a: 1, b: b)`, `S(..old, a: 1)` | | `new S(1)`; `S.new(1)` where S has no `new` | `S(1)` |
| `x as f32`, `float(x)`, `x.into()`; `x as u8` | `f32(x)`, `f64(x)`, conversion by context; the value of Rust: `u8(x)` where nothing can be lost, `u8.wrapping(x)` from an integer, `u8.saturating(x)` from a float | | `1u8`, `2.0f32`, `1.0f` | `u8(1)`, `f32(2.0)` |
| `size_of(T)`, `json.schema(Point)`, `json.parse(text, Point)`: a type where no parameter takes one | `size_of<T>()`, `json.schema<Point>()`, `json.parse<Point>(text)` | | `Duration::from_secs(5)`, `Duration(seconds: 5)` | `Duration.from_secs(5)` |
| `f(a=1)`, `f(a = 1)` | `f(a: 1)` | | `5.seconds`, `5.s`, `5s`, `100ms` | `Duration.from_secs(5)`, `Duration.from_millis(100)` |
| `x => x + 1`, `(a, b) => a + b`, `lambda x: x + 1`, `move |x|` | `|x| x + 1` | | `and`, `or`, `not`, `===`, `!==` | `&&`, `||`, `!`, `==`, `!=` |
| `(x: int): int => x + 1` with a type on the first parameter | `\|x: int\| -> int { x + 1 }` | | `console.log(x)` when a local `console` is visible | unchanged |
| `elif`, `elsif`, `else if` | `else if` | | `null`, `nil`, `none`, `undefined`, `nullptr` | `None` |
| `while (c) {`, `if (c) {`, `for (x of xs) {` | without parentheses | | `for (let i = 0; i < n; i++) {` | `for i in 0..n {` |
| `for i, x in enumerate(xs)`, `for i, x in xs`, `for k, v in d.items()` | `for (i, x) in xs.enumerate()`, `for (k, v) in d`; see below | | `for i in range(n)`, `range(a, b)` | `for i in 0..n`, `a..b` |
| `x++`, `x--` | `x += 1`, `x -= 1` | | `c ? a : b`, `a if c else b` | `if c { a } else { b }` |
| `x!` , `x!!`, `x.unwrap()`, `x.expect("…")` | `x.unwrap()`, `x.expect("…")` | | `x.unwrap_or(y)`, `a ?: b` | `x ?? y` |
| `.iter()`, `.iter_mut()`, `.into_iter()`, `.copied()`, `.cloned()` | dropped, or `mut xs` | | `.clone()`, `.to_owned()`, `.to_vec()` | dropped where the compiler copies by itself, otherwise `.copy()` |
| `len(x)`, `x.length`, `x.size()`, `x.count`, `x.len` | `x.len()`, after a chain `.count()` | | `str(x)`, `x.toString()`, `String(x)` | `x.to_string()`, which is `f"{x}"` |
| `xs.append(x)`, `xs.push_back(x)`, `xs.add(x)` | `xs.push(x)` | | `d.items()`, `m.iter()` | `m` |
| `struct S { … }` and behind the brace, before the next declaration, lines `invariant …` | inside, before the `}` | | | |
| `requires …`, `ensures …`, `decreases …` as the first lines of the body of a function, `invariant …`, `decreases …` as the first lines of the body of a loop | in front of the brace | | `use std::…;`, `import …`, `#include …` | removed |
| `#[derive(…)]`, `#[inline]`, `#[test] fn t() {` | removed, `@inline`, `test "t" {` | | `throw e`, `raise e` | `return Err(e)` |
| `"a text` that goes on below and ends there `"`, when the end of the line or `; , . ) ] }` follows | the same in one line with `\n` | | `forall i in a, forall j in b: …` | `forall i in a, j in b: …` |
| `defer f.close()` | removed: resources close by themselves (other `defer`: error with the end of the block as repair) | | `{a: 1}` when no `a` is visible, `dict(a=1)`, `HashMap::from([("a", 1)])` | `{"a": 1}` |
| `try { a } catch (e) { b }` | error with the matching form | | `async fn`, `await x`, `x.await` | `fn`, `x` |
| `type Item = T` in an `impl`, `Self::Item` | dropped, `T` | | `'text'`; `a ==> b`, `a implies b` in a clause | `"text"`; `!a || b` |
| `m[k] += v` where `m` began empty in this function and gets no entry elsewhere | `m.entry(k, 0) += v` | | `impl<T> S<T> {`, `where T: Ord` | same |
| `m[k, default: d]`, `m.setdefault(k, d)`, `m.entry(k).or_insert(d)`; `m.get(k, d)`, `m.getOrDefault(k, d)` | `m.entry(k, d)`; `m.get(k) ?? d` | | `x.fma(b, c)`, `x.mul_add(b, c)`, `a @ b` | `fma(x, b, c)`, `a.matmul(b)` |
| `xs[1:3]`, `xs[:n]`, `xs[n:]`, `xs[:-1]` | `xs[1..3]`, `xs[..n]`, `xs[n..]`, `xs[..^1]` | | `x in xs`, `k in m`, `x not in xs` (as a condition) | `xs.contains(x)`, `m.contains(k)`, `!xs.contains(x)` |
| `[x * 2 for x in xs if x > 0]` | `xs.filter(|x| x > 0).map(|x| x * 2).collect()` | | `print(a, b)` with several values | `print(f"{a} {b}")` |
| `bisect_left(xs, k)`, `bisect_right(xs, k)` | `xs.lower_bound(k)`, `xs.upper_bound(k)` | | `chunks_exact(n)`, `as_chunks::<3>()` | `array_chunks<3>()` with `remainder(3)` |
| `m.entry(k, d) = v`, `m.set(k, v)`, `m.put(k, v)` | `m[k] = v` | | `-> () ! E`, `-> ()`, `-> void`, a last `Ok(())` | `! E`, nothing, nothing, dropped |
| `x.lower()`, `x.to_lower()`, `x.toLowerCase()`; the same for upper | `x.to_lowercase()`, `x.to_uppercase()` | | `int.max`, `int.min`, `INT64_MAX`, `INT64_MIN`, `i64::MAX`, `math.inf`, `float("inf")` | `int.MAX`, `int.MIN`, `f64.INFINITY` |
| `isalpha is_alpha isLetter`, `isdigit isDigit is_ascii_digit`, `isalnum`, `isspace` | `is_alphabetic`, `is_digit`, `is_alphanumeric`, `is_whitespace`. `is_numeric` covers Unicode numbers on `char` and reduces to `is_digit` for ASCII literals and bytes. | | `(0, 1, 0)`, `[0, 1, 0]` where a `Vec3` is wanted | `Vec3(0, 1, 0)` |
| `img.save("a.png")`, `mesh.export("a.stl")` | `fs.write_bytes("a.png", png.encode(img))?`, `…("a.stl", stl.encode(mesh))?` | | `s.chars().peekable()`, `iter(xs)` | `s.chars()`, `xs` |
| `List<Shape>` with a trait `Shape`, `&dyn Shape`, `Box<dyn Shape>`, `impl Shape` | `List<dyn Shape>`, `dyn Shape` | | `fs.read_to_string(p)`, `fs.write(p, x)`, `open(p).read()` | `fs.read_text(p)`, `fs.write_text(p, x)` or `write_bytes`, `fs.read_text(p)` |
| `xs.sort(key=f)`, `sorted(xs, key=f)`, `xs.max(key=f)` | `xs.sort_by_key(f)`, `xs.sorted_by_key(f)`, `xs.max_by_key(f)` | | `x.append(y)` / `popleft()` / `shift()` on a `Deque` | `push_back(y)`, `pop_front()` |
| `P => for x in xs { … }`, `P => while c { … }`; the same behind `|x|` | `P => { for x in xs { … } }` | | `x * DEG` where no `DEG` is visible (the product alone: `a + 90 * DEG` is `a + radians(90)`) | `radians(x)` |

A text in plain quotes that goes on over several lines (Rust) becomes one with `\n` and the same blanks when the quote that closes it is followed by the end of the line or by `; , . ) ] }`; otherwise the quote is missing at the end of its line.
`for a, b in e` is decided by the checker: `for (a, b) in e` when `e` is a map or ends with `.items()`, `.enumerate()`, `enumerate(…)` or `.zip(…)`; `for (a, b) in e.enumerate()` when the elements are no pairs. Another container of pairs can mean both (Python takes the pair apart, Go counts): nothing runs, two repairs.
Three forms are errors that show the head in its right form, because a repair would have to guess: `switch` (its `break` would leave the loop around it), a `for (…; …; …)` whose body changes the counter or the limit, and a body by indentation.

A spelling whose meaning differs is not rewritten silently: `{a: 1}` when a variable `a` is visible (the key is `"a"` in one language and the value of `a` in another), `xs[-1]` (index from the end: repair `xs[^1]`), `a / b` of two integers stored in a
float (repair `f64(a) / b`), `"a" + 1` (repair with an f-string), integer `^` used as a power (`x ^ 2`: note), `==` between values of
different types (not a constant text beside an enum, 1.3), `a // b` (a comment behind a value that consists of nothing but a number or a visible name: repairs `a.div_floor(b)`, `a / b`), a text without `f` that contains `{name}` of a visible name (note N6 with the repair `f"…"`).

## 1.5 What the statements mean

Every form below is the program on the right. Names that begin with `_` are seen by nobody else. "Once" means: evaluated at this place, one time. Unless said otherwise parts are evaluated in the order in which they are written.

**Loops**

```text
while c { B }                    loop { if c { B } else { break } }                       // names of `let P = e` in c are visible in B; c is evaluated anew for each round
for P in a..b { B }              let (mut _n, _end) = (a, b)                              // bounds once, in their common type
                                 while _n < _end { let P = _n; _n += 1; B }
for P in a..=b { B }             let (mut _n, _end) = (a, b); mut _more = _n <= _end      // ends for every b, int.MAX too
                                 while _more { let P = _n; _more = _n < _end; if _more { _n += 1 }; B }
for P in s { B }     s: Seq      let _s = s; let _len = _s.len(); mut _i = 0              // the elements s has now; what B does to s is not seen (rule S)
                                 while _i < _len { let P = _s.at(_i); _i += 1; B }
for P in s { B }     s: Iter     mut _s = s                                               // a copy: a chain moved by hand goes on where it is, and stays there
                                 while let Some(P) = _s.next() { B }                      // to move `it` itself:  while let Some(c) = it.next() { … }
for P in mut c { B }             let _len = c.len(); mut _i = 0                           // behind `mut` stands what 1.3 lists; the names in P are places
                                 while _i < _len { let P = mut c[_i]; _i += 1; B }
for (y, x) in (r, s) { B }       let (_r, _s) = (r, s); _all: for y in _r { for x in _s { B } }     // `break` leaves both loops, `continue` goes on with the next pair
```

This gives the rounds and their order; how a `for` adds up floats is said in 6.1. A type with `Seq` and `Iter` is walked as a `Seq`. A pattern behind `for` must fit every element; otherwise error with the repair `for _x in e { if let P = _x { … } }`.
`continue` goes to the next round of the `while` on the right, so a counter cannot be forgotten. `loop` has the common type (2.6) of its `break`s as value; `break` without a value, and every `while` and `for`, has none. `break name`: `name` is a label when a loop around it has it, otherwise a value.

**Options, results, patterns**

```text
e?                               match e { Some(_v) => _v, None => return None }          // e: T?, in a function that gives an option
                                 match e { Ok(_v) => _v, Err(_e) => return Err(_e) }      // e: T ! E; the error is converted by 2.6. In a closure, `attempt`, `spawn`: `return` ends that block
x ?? y                           match x { Some(_v) => _v, None => y }                    // or Ok(_v), Err(_): y runs only when it is needed. a ?? b ?? c is (a ?? b) ?? c
let P = e else { B }             let (names of P) = match e { P => (names of P), _ => { B } }          // B has to leave (type never)
if let P = e && c { A } else { B }      _if: { if P fits e, then names of P; if c { A; leave _if } }; B  // from left to right; names are visible in later parts and in A, not in B
e is P                           match e { P => true, _ => false }                        // names in P: error with the repair `if let`
a <= b < c                       { let _a = a; let _b = b; _a <= _b && _b < c }           // c does not run when the first part is false
```

`match e`: e once; arms from top to bottom, the condition behind `if` after its pattern fits; the first arm that fits runs. Names in a pattern are values; behind `match mut place`, `if let P = mut place` and `for … in mut c` they are second names for the parts of the place.
A condition with `let` is joined by `&&` only; `||` beside it is an error (`E0342`). An `if` without `else` has no value.

**Assignments**

```text
place = e                        index and argument expressions inside of place; e, converted to the type of the place; then the place is looked up, checked, changed
place op= e                      the same with `place op e`: indices once, e, then the old value is read; the result is converted back with its check (kind 6)
(p, q) = e                       let (_a, _b) = e; p = _a; q = _b                         // so (a, b) = (b, a) swaps, and (i, xs[i]) = (2, 9) changes xs[2]
m[k] = v                         inserts or replaces
m[k] op= v, m[k]                 the key must be there (kind 15); the message offers `m.entry(k, 0) op= v`, `m.get(k)`
xs[a..b] = ys                    the elements of ys as they were before; lengths equal (kind 10)
```

**Values**

```text
f(x, b: y)                       the receiver or f, arguments as written, then defaults in the order of the declaration (they do not see the parameters);
                                 then owned arguments are taken, `mut` ones begin, `requires` is tested
S(..old, a: x)                   parts as written, then defaults; then the invariant. `..old` stands first or last and gives what is not named
[x; n]                           x once, then n; also for n = 0
f"{a} and {b:{w}.2}"             { let (_a, _b, _w) = (a, b, w); mut _t = ""; _t += text of _a; _t += " and "; … }    // `print(f"…")` writes the pieces without building the text, after all values are there
assert c, t                      if !c { panic(t) }  (kind 7)                              // t runs only when c is false; calls in c run always. The message shows t and below it c as it is written, for a comparison the values of both sides
spawn f(a, b)                    let (_a, _b) = (a, b), here; the call runs in the task
attempt { B }                    a closure without parameters that is called at once, as a task (4.1)
a && b, a || b                   b runs only when it decides
xs[^i], xs[a..^b]                xs[_len - i], xs[a.._len - b] with `_len = xs.len()` after the index expressions
```

Definitions of tensors: 6.4.
