use collections

struct Button {
    label: str,
    on_click: fn(int) -> int,
}

struct Signal<T> {
    val: T,
    subs: Vec<fn(T) -> int>,
}

fn signal_int(init: int) -> Signal<int> {
    return Signal<int> {
        val: init,
        subs: vec_new<fn(int) -> int>((x: int) => 0),
    }
}

impl<T> Signal<T> {
    fn get(self) -> T { return self.val }

    fn subscribe(mut self, cb: fn(T) -> int) -> int {
        return self.subs.push(cb)
    }

    fn set(mut self, mut next: T) -> int {
        self.val = next
        mut i = 0
        let n = self.subs.len()
        while i < n {
            let cb = self.subs.get(i)
            cb(next)
            i += 1
        }
        return 0
    }
}

fn apply_del(x: int, cb: fn(int) -> int) -> int {
    return cb(x)
}

fn run_tests() -> int {
    // 1. Reassignable delegate variable (non-capturing + capturing)
    let mut cb: fn(int) -> int = (x: int) => x + 1
    if cb(10) != 11 { return 1 }

    let factor = 3
    cb = (x: int) => x * factor
    if cb(10) != 30 { return 2 }

    if apply_del(7, (x: int) => x + factor) != 10 { return 3 }

    // 2. 0-param delegate `fn() -> int`
    let mut thunk: fn() -> int = () => 77
    if thunk() != 77 { return 4 }

    let k = 5
    thunk = () => k + 15
    if thunk() != 20 { return 5 }

    // 3. 2-param delegate `fn(int, int) -> int` and float return `fn(int) -> float`
    let add2: fn(int, int) -> int = (a: int, b: int) => a + b
    if add2(19, 23) != 42 { return 6 }

    let half: fn(int) -> float = (x: int) => float(x) * 0.5
    let hval = half(9)
    if hval < 4.49 || hval > 4.51 { return 7 }

    // 4. Struct field delegate (`btn.on_click(42)`)
    let btn = Button {
        label: "Save",
        on_click: (id: int) => id * 2 + 1,
    }
    if btn.on_click(42) != 85 { return 8 }

    // 5. Vec of delegates + postfix call `(handlers.get(1))(10)`
    mut handlers = vec_new<fn(int) -> int>((x: int) => x)
    handlers.push((x: int) => x + 100)
    handlers.push((x: int) => x * k)
    if (handlers.get(0))(10) != 110 { return 9 }
    if (handlers.get(1))(10) != 50 { return 10 }

    // 6. Reactive Signal<int> for Forma UI
    mut sig = signal_int(0)
    let doubled = atomic_i64(0)
    let renders = atomic_i64(0)

    sig.subscribe((v: int) => {
        doubled.store(v * 2)
        return 0
    })
    sig.subscribe((v: int) => {
        renders.add(1)
        return 0
    })

    sig.set(10)
    if sig.get() != 10 || doubled.load() != 20 || renders.load() != 1 { return 11 }

    sig.set(25)
    if sig.get() != 25 || doubled.load() != 50 || renders.load() != 2 { return 12 }

    return 1337
}

run_tests()
