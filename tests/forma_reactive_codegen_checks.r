// Zero-cost Forma UI reactive state via codegen:
// - Flat struct AppState (no per-signal heap allocs, no Vec subscribers)
// - u64 `dirty` bitmask tracks changed inputs
// - Generated `flush` recomputes only dirty derived nodes via direct `bl` calls
// - Non-capturing `fn(int) -> int` delegate on UI boundary compiles to tagged fn_ptr | 1 (0 allocs)

struct AppState {
    count: int,
    price: int,
    total: int,
    badge: int,
    dirty: int,
    recomputes: int,
    renders: int,
}

struct UiToolbar {
    formatter: fn(int) -> int,
}

fn new_app_state(init_count: int, init_price: int) -> AppState {
    let total = init_count * init_price
    return AppState {
        count: init_count,
        price: init_price,
        total: total,
        badge: init_count,
        dirty: 0,
        recomputes: 0,
        renders: 0,
    }
}

fn compute_total(count: int, price: int) -> int {
    return count * price
}

fn set_count(mut s: AppState, v: int) -> int {
    if s.count == v { return 0 }
    s.count = v
    s.dirty |= 1
    return 1
}

fn set_price(mut s: AppState, v: int) -> int {
    if s.price == v { return 0 }
    s.price = v
    s.dirty |= 2
    return 1
}

fn flush(mut s: AppState, bar: UiToolbar) -> int {
    if s.dirty == 0 { return 0 }
    // Derived `total` depends on count (bit 0) | price (bit 1)
    if (s.dirty & 3) != 0 {
        s.total = compute_total(s.count, s.price)
        s.recomputes += 1
    }
    // Derived `badge` depends only on count (bit 0)
    if (s.dirty & 1) != 0 {
        s.badge = bar.formatter(s.count)
    }
    s.renders += 1
    s.dirty = 0
    return 1
}

fn run_tests() -> int {
    mut s = new_app_state(2, 10)
    // Non-capturing lambda -> delegate compiles to tagged fn_ptr | 1 (0 heap allocs)
    let bar = UiToolbar { formatter: (n: int) => n * 100 }

    // Same-value write is a no-op; flush does 0 work
    if set_count(s, 2) != 0 { return 1 }
    if flush(s, bar) != 0 { return 2 }
    if s.renders != 0 || s.recomputes != 0 { return 3 }

    // Change only `price`: recomputes `total`, skips `badge`
    set_price(s, 15)
    flush(s, bar)
    if s.total != 30 || s.badge != 2 || s.recomputes != 1 || s.renders != 1 { return 4 }

    // Batch multiple state writes before a single UI flush
    set_count(s, 4)
    set_price(s, 25)
    flush(s, bar)
    if s.total != 100 || s.badge != 400 || s.recomputes != 2 || s.renders != 2 { return 5 }

    // Tight zero-alloc loop stress test (10k flushes)
    mut i = 0
    while i < 10000 {
        set_count(s, i)
        flush(s, bar)
        i += 1
    }
    if s.count != 9999 || s.total != 9999 * 25 || s.badge != 999900 { return 6 }
    if s.recomputes != 10002 || s.renders != 10002 { return 7 }

    return 1337
}

run_tests()
