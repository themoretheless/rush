# Coming from C++

`std::vector`, `nullptr`, `auto x`, `x++`, `#include` and `for (int i = 0; …)` are repaired for you. What follows is different in meaning.

- **No pointers, no references, no destructors to write.** Values are passed and returned as they are; the compiler shares or moves. A parameter that is changed is `mut x: T`, called `f(mut x)`.
- **No undefined behaviour.** An index out of range, an overflow and a division by zero stop the program with the place and the values. Wrap on purpose with `+% -% *%`.
- **`int` has 64 bits and a sign**, also `xs.len()`. Smaller types are for storage; `u8(x)` checks, `u8.wrapping(x)` does not.
- **No headers, no templates to specialise**: `fn largest<T: Ord>(xs: [T]) -> T?`, traits instead of virtual functions, `dyn Trait` for different types in one list.
- **Resources close by themselves** when their variable ends; no `delete`, no smart pointers. Trees are plain enums or structures, graphs a `Pool`.
- **Operators by trait**: `impl Add for V { … }`.
- **Loops over data** become vector code without intrinsics; `par for` uses all cores, `par(gpu) for` the GPU, with the same result.

```rush
struct Vec2 { x: f32, y: f32 }
impl Add for Vec2 { fn add(self, o: Vec2) -> Vec2 { Vec2(self.x + o.x, self.y + o.y) } }

fn largest<T: Ord>(xs: [T]) -> T? {
    if xs.is_empty() { return None }
    mut best = xs[0]
    for x in xs { if x > best { best = x } }
    Some(best)
}

fn scale(mut xs: [f32], k: f32) { for x in mut xs { x *= k } }

test "values" {
    mut xs: List<f32> = [1.0, 2.0]
    scale(mut xs, 2.0)
    assert xs == [2.0, 4.0] && largest(xs) == Some(4.0)
    assert (Vec2(1.0, 2.0) + Vec2(1.0, 1.0)).y == 3.0
}
```
