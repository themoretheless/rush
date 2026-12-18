// Test suite for `airbug` package. Returns 0 on success.

fn t_eq_str(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut ba = u8_buf(n + 2)
    u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn run_all() -> int {
    mut s = ab_probe("airbug_pkg")
    if ab_ok(s, "ok", 1) != 1 { return 101 }
    if ab_eq(s, "eq", 42, 42) != 1 { return 102 }
    if ab_eq(s, "neq", 1, 2) != 0 { return 103 }
    if ab_str_eq(s, "seq", "rush", "rush") != 1 { return 104 }

    mut c = ab_clock(1000)
    if ab_clock_now(c) != 1000 { return 201 }
    if ab_clock_advance(c, 250) != 1250 { return 202 }
    ab_clock_set(c, 5000)
    if ab_clock_now(c) != 5000 { return 203 }

    mut m = ab_mock(1, "calc")
    ab_expect(m, 7, 49, 1, 1)
    if ab_call(m, 7) != 49 { return 301 }
    if ab_verify_mock(s, m) != 1 { return 302 }

    let root = ab_span_start(s, "root")
    let child = ab_span_child(s, root, "child")
    let tp_r = ab_traceparent(root)
    let tp_c = ab_traceparent(child)
    if len(tp_r) != 55 || len(tp_c) != 55 { return 401 }
    if t_eq_str(root.trace_id, child.trace_id) == 0 { return 402 }
    if t_eq_str(child.parent_span_id, root.span_id) == 0 { return 403 }
    ab_span_end(s, child, 1)
    ab_span_end(s, root, 1)
    return 0
}

run_all()
