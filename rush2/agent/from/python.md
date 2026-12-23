# Coming from Python

`len(xs)`, `x.append(y)`, `None`, `and`, `elif`, comprehensions and `for i in range(n)` are repaired for you. What follows is different in meaning.

- **Blocks have braces**; an indentation alone is an error.
- **Types stand in signatures**, everything inside is found out: `fn f(x: int, names: [str]) -> f64`.
- **A list is a value.** `let b = a` is a list of its own. A function that should change the list of its caller says `mut xs: List<int>`, and the call says `f(mut xs)`.
- **`7 / 2` is 3.** For a float: `f64(a) / b`. There is no `**`: `x.pow(2)`. `^` is bitwise.
- **`xs[-1]` is `xs[^1]`**, `s[i]` of a text is `s.byte_at(i)` or `s.chars().nth(i)`; `s.len()` counts bytes.
- **A missing key stops the program.** `m.get(k)` gives an option, `m.get(k) ?? 0` a default, `m.entry(k, 0) += 1` counts.
- **Errors are values, not exceptions.** A function that can fail returns `T ! Error`; `?` hands the error on; `match` or `??` handles it.
- **Texts with values**: `f"{x:.2}"`; `"{x}"` without `f` is just that text.
- No default arguments that are shared, no global variables: pass values.

```rush
fn count_words(text: str) -> Map<str, int> {
    mut counts = Map<str, int>()
    for word in text.to_lowercase().split_whitespace() { counts.entry(word, 0) += 1 }
    counts
}

fn mean(xs: [f64]) -> f64 ! Error {
    if xs.is_empty() { return Err("the mean of nothing") }
    xs.sum() / f64(xs.len())
}

test "words" { assert count_words("a b A")["a"] == 2 }
test "mean" { assert mean([1.0, 2.0])? == 1.5 && mean([]).is_err() }
```
