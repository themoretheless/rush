# Coming from Rust

Spelling is repaired for you (`let mut`, `&x`, `Vec::new()`, `println!`, `.iter()`, `.clone()`). What follows is different in meaning.

- **No borrowing.** Every variable is a value. `let b = a` is independent of `a`, and cheap: the compiler copies only when one of them changes later. There is nothing like `Rc`, `Arc`, `RefCell`, `Cow` or a lifetime.
- **A parameter does not change**, unless it says `mut`, and the call says it too: `sort_in(mut xs)`. A receiver needs no `mut` at the call.
- **A copy of an element is a copy.** `mut p = xs[i]` changes `p` alone. For the element: `xs[i].x = 1`, `let p = mut xs[i]`, `for p in mut xs`.
- **One integer.** Count and index with `int` (64 bit, signed). `u8` to `u64` are for storage; `xs.len()` is an `int`, so `xs.len() - 1` may be -1.
- **Overflow stops the program** in every build. Wrap on purpose with `+% -% *%`.
- **No macros, no `use`, no `mod`, no derive.** `==`, `<`, printing, hashing, JSON exist for every type. A module is a file; its functions are `file.name`.
- **Errors**: `T ! E`; plain `Error` takes any text. `Ok(…)` around the last expression is optional.
- **Graphs**: `Pool<Node>` with handles instead of `Rc<RefCell<Node>>`.

```rush
struct Account { owner: str, cents: int }

fn pay(mut a: Account, cents: int) -> int ! Error {
    if cents > a.cents { return Err(f"{a.owner} lacks {cents - a.cents}") }
    a.cents -= cents
    a.cents
}

test "pay changes the account of the caller" {
    mut a = Account(owner: "Ada", cents: 100)
    let before = a
    assert pay(mut a, 30)? == 70
    assert before.cents == 100 && a.cents == 70
}
```

```rush
struct Node { name: str, next: Handle<Node>? = None }

test "a cycle" {
    mut pool = Pool<Node>()
    let a = pool.insert(Node(name: "a"))
    let b = pool.insert(Node(name: "b", next: Some(a)))
    pool[a].next = Some(b)
    assert pool[pool[a].next ?? a].name == "b"
}
```
