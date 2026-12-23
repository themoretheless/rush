# Coming from Swift

`var`, `func`, `nil`, `x!`, `"\\(x)"` in simple cases and `.count` are repaired for you. What follows is different in meaning.

- **Everything is a value**, there are no classes and no reference counting. What a class would share lives in a `Pool` or is passed as `mut`.
- **`inout` is `mut`**: `fn grow(mut s: Shape)`, called `grow(mut s)`. A method that changes its value has `mut self`.
- **No argument labels** that differ from the names; fields and options may be named: `Point(x: 1, y: 2)`.
- **`guard let` is `let Some(x) = f() else { return }`**; `if let Some(x) = f() { … }`.
- **`throws` is `! Error`** in the signature, `try` is a `?` behind the call; there is no `do … catch`, use `match`.
- **Protocols are traits**: `impl Draw for Shape { … }`; a list of different types is `List<dyn Draw>`.
- **Actors and `async` do not exist**: `spawn work(a)` gives a task, `t.join()` its value; `Mutex` and `Channel` share.
- Enum cases with data: `Circle(r: f64)`, in patterns `Circle(r) => …`.

```rush
enum Shape { Circle(r: f64), Rect(w: f64, h: f64) }

impl Shape {
    fn area(self) -> f64 { match self { Circle(r) => PI * r * r, Rect(w, h) => w * h } }
    fn grow(mut self, k: f64) {
        self = match self { Circle(r) => Circle(r * k), Rect(w, h) => Rect(w * k, h * k) }
    }
}

test "grow" {
    mut s = Shape.Rect(2.0, 3.0)
    s.grow(2.0)
    assert s.area() == 24.0
}
```
