# Coming from TypeScript

`const`, `===`, `=>`, `console.log`, `null`, `x ? a : b` and `for (const x of xs)` are repaired for you. What follows is different in meaning.

- **Objects are structures** with a declared type: `struct User { name: str, age: int = 0 }`, made with `User(name: "Ada")`. There is no class, no prototype, no `this` but `self`.
- **Arrays and maps are values**: `let b = a` is a copy that costs nothing until one changes. A function that changes its argument takes `mut xs`, called `f(mut xs)`.
- **Two kinds of numbers**: `int` is exact, `f64` is a float. `7 / 2 == 3`. Nothing converts by itself between them: `f64(n) * 1.5`.
- **No `undefined`.** A value that may be missing is `T?`: `x ?? y`, `if let Some(v) = x { … }`. `?.` does not exist.
- **Unions are enums**: `enum Result { Done(int), Failed(str) }` with `match`, which must name every case.
- **No exceptions, no promises.** `T ! Error` and `?`; `spawn work()` and `t.join()?`.
- **Texts are UTF-8**: `s.len()` counts bytes, `s.chars()` gives characters. Text with values: `f"{name}: {n}"`.
- **JSON has types**: `json.parse<User>(text)?`; without a type it is a `Json`: `j["a"][0].as_int()`.

```rush
struct User { name: str, age: int = 0, tags: List<str> = [] }

fn adults(users: [User]) -> List<str> { users.filter(|u| u.age >= 18).map(|u| u.name).collect() }

test "users" {
    let users = json.parse<List<User>>("[{\"name\": \"Ada\", \"age\": 36}, {\"name\": \"Bo\"}]")?
    assert adults(users) == ["Ada"]
}
```
