// The machinery of low.r called directly: joins, loops, late loads; prints RIR, which the runner verifies and interprets
struct Walk { x: int }

fn low_test_new() -> Low {
    return Low { m: ir_new(), l: lays_new(), vp: ints_new(64), cur: ints_new(64), jr: ints_new(64), js: ints_new(64), jtop: 0 - 1,
                 j: joins_new(), lo: loops_new(), th: things_new(), lz: lazy_new(), ro: roots_new(), dead: 0, seen: ints_new(64), stamp: 0,
                 w: ints_new(64), from: 0, moved: 0, t: mt_make(), s: Walk { x: 0 } }
}

fn begin(mut g: Low, name: str, params: int, rets: int) {
    let at = g.m.pool.n
    for i in irange(0, params + rets) { ints_push(g.m.pool, T_I64()) }
    fun_new(g.m, name_of_str(g.m.names, name), at, params, at + params, rets, 0)
    fn_begin(g)
    for i in irange(0, params) { g.ro.last = emit(g.m, O_PARAM(), T_I64(), 0 - 1, 0 - 1, 0 - 1, i, 0) }
}

fn give(mut g: Low, p: int) {
    if g.dead == 1 { return }
    let v = real(g, p)
    let at = ints_push(g.m.pool, v)
    emit(g.m, O_RET(), 0, at, 1, 0 - 1, 0, 0)
    g.dead = 1
}

fn cmp(mut g: Low, c: int, a: int, b: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let x = real(g, a)
    return ir_cmp(g.m, c, T_I64(), x, real(g, b))
}

// The variables of the tests stand in cur from 0 on
fn main() -> int {
    mut f = front_new()
    mut g = low_test_new()
    let one = lay(f, g.l, TY_INT())
    test_if(g, one)
    test_loop(g, one)
    test_nested(g, one)
    test_late(g)
    test_dead(g)
    begin(g, "main", 0, 1)
    mut sum = num(g, 0)
    let names = name_of_str(g.m.names, "diamond")
    let ns = i64_buf(5)
    for i in irange(0, 4) { sum = put2(g, O_ADD(), T_I64(), put2(g, O_MUL(), T_I64(), sum, num(g, 1000)), callit(g, "diamond", i, 7)) }
    printit(g, sum)
    for i in irange(0, 4) { printit(g, callit(g, "steps", i * 3, 2)) }
    for i in irange(0, 4) { printit(g, callit(g, "nest", i + 1, 3)) }
    printit(g, callit(g, "late", 1, 5))
    printit(g, callit(g, "late", 0, 5))
    printit(g, callit(g, "ends", 9, 5))
    give(g, num(g, 0))
    fn_end(g)
    if !verify_ir(g.m) {
        put(g.m.msg, 10)
        write_out(2, g.m.msg)
    }
    mut o = bytes_new(4096)
    put_ir(o, g.m)
    write_out(1, o)
    return 0
}

fn callit(mut g: Low, name: str, a: int, b: int) -> int {
    let x = num(g, a)
    let y = num(g, b)
    let at = ints_push(g.m.pool, x)
    ints_push(g.m.pool, y)
    return emit(g.m, O_CALL(), T_I64(), at, 2, 0 - 1, name_of_str(g.m.names, name), 0)
}
fn printit(mut g: Low, v: int) {
    let at = ints_push(g.m.pool, v)
    emit(g.m, O_CALLX(), 0, at, 1, 0 - 1, name_of_str(g.m.names, "rt_test_print"), 0)
}

// if a > 1 { x = b } else { y = a; x = b }; x stays without a phi, y gets one, z is not touched
fn test_if(mut g: Low, one: int) {
    begin(g, "diamond", 2, 1)
    let v = cur_new(g, 3)
    cur_set(g, v, num(g, 100))
    cur_set(g, v + 1, num(g, 200))
    cur_set(g, v + 2, num(g, 300))
    let e = join_open(g, one)
    let a = join_open(g, 0)
    let b = join_open(g, 0)
    edge_pair(g, cmp(g, C_GT(), g.from, num(g, 1)), a, b)
    join_close(g, a)
    cur_set(g, v, g.from + 1)
    edge_to(g, e, val1(g, num(g, 5)))
    join_close(g, b)
    cur_set(g, v + 1, g.from)
    cur_set(g, v, g.from + 1)
    edge_to(g, e, val1(g, num(g, 6)))
    let r = join_close(g, e)
    let s = put2(g, O_ADD(), T_I64(), g.cur.d[v], g.cur.d[v + 1])
    give(g, put2(g, O_ADD(), T_I64(), s, put2(g, O_ADD(), T_I64(), part(g, r, 0), g.cur.d[v + 2])))
    fn_end(g)
}

// i = 0; s = 0; k = b (never changed but announced); while i < a { i += 1; if i == 5 { continue }; s += i * k; if s > 40 { break } }
fn test_loop(mut g: Low, one: int) {
    begin(g, "steps", 2, 1)
    let v = cur_new(g, 3)
    cur_set(g, v, num(g, 0))
    cur_set(g, v + 1, num(g, 0))
    cur_set(g, v + 2, g.from + 1)
    let out = join_open(g, 0)
    ints_push(g.w, v) ; ints_push(g.w, v + 1) ; ints_push(g.w, v + 2) ; ints_push(g.w, v)
    let r = head_open(g, 0)
    let nxt = join_open(g, 0)
    let body = join_open(g, 0)
    edge_pair(g, cmp(g, C_LT(), g.cur.d[v], g.from), body, out)
    join_close(g, body)
    cur_set(g, v, put2(g, O_ADD(), T_I64(), g.cur.d[v], num(g, 1)))
    let rest = join_open(g, 0)
    edge_pair(g, cmp(g, C_EQ(), g.cur.d[v], num(g, 5)), nxt, rest)
    join_close(g, rest)
    cur_set(g, v + 1, put2(g, O_ADD(), T_I64(), g.cur.d[v + 1], put2(g, O_MUL(), T_I64(), g.cur.d[v], g.cur.d[v + 2])))
    let go = join_open(g, 0)
    edge_pair(g, cmp(g, C_GT(), g.cur.d[v + 1], num(g, 40)), out, go)
    join_close(g, go)
    edge_to(g, nxt, no_val())
    join_close(g, nxt)
    if head_close(g, r) >= 0 { die("a phi is missing") }
    join_close(g, out)
    give(g, put2(g, O_ADD(), T_I64(), g.cur.d[v + 1], put2(g, O_MUL(), T_I64(), g.cur.d[v + 2], num(g, 1000))))
    fn_end(g)
}

// for i in 0..a { for j in 0..b { s += i ^ j }; t = s }
fn test_nested(mut g: Low, one: int) {
    begin(g, "nest", 2, 1)
    let v = cur_new(g, 4)
    cur_set(g, v, num(g, 0))
    cur_set(g, v + 1, num(g, 0))
    cur_set(g, v + 2, num(g, 0))
    let out = join_open(g, 0)
    ints_push(g.w, v) ; ints_push(g.w, v + 1) ; ints_push(g.w, v + 2)
    let r = head_open(g, 0)
    let nxt = join_open(g, 0)
    let body = join_open(g, 0)
    edge_pair(g, cmp(g, C_LT(), g.cur.d[v], g.from), body, out)
    join_close(g, body)
    let j = cur_new(g, 1)
    cur_set(g, j, num(g, 0))
    let out2 = join_open(g, 0)
    ints_push(g.w, j) ; ints_push(g.w, v + 1)
    let r2 = head_open(g, 0)
    let nxt2 = join_open(g, 0)
    let body2 = join_open(g, 0)
    edge_pair(g, cmp(g, C_LT(), g.cur.d[j], g.from + 1), body2, out2)
    join_close(g, body2)
    cur_set(g, v + 1, put2(g, O_ADD(), T_I64(), g.cur.d[v + 1], put2(g, O_XOR(), T_I64(), g.cur.d[v], g.cur.d[j])))
    edge_to(g, nxt2, no_val())
    join_close(g, nxt2)
    cur_set(g, j, put2(g, O_ADD(), T_I64(), g.cur.d[j], num(g, 1)))
    if head_close(g, r2) >= 0 { die("a phi is missing") }
    join_close(g, out2)
    cur_set(g, v + 2, g.cur.d[v + 1])
    edge_to(g, nxt, no_val())
    join_close(g, nxt)
    cur_set(g, v, put2(g, O_ADD(), T_I64(), g.cur.d[v], num(g, 1)))
    if head_close(g, r) >= 0 { die("a phi is missing") }
    join_close(g, out)
    give(g, put2(g, O_ADD(), T_I64(), g.cur.d[v + 1], put2(g, O_MUL(), T_I64(), g.cur.d[v + 2], num(g, 100))))
    fn_end(g)
}

// A slot is filled, three loads are announced, only two are used, the memory changes in between
fn test_late(mut g: Low) {
    begin(g, "late", 2, 1)
    let s = slot_new(g, 24, 8)
    for i in irange(0, 3) { put_store(g, s, 0 - 1, 8 * i, M_I64(), num(g, 10 + i)) }
    let at = late_place(g)
    let v = cur_new(g, 3)
    for i in irange(0, 3) { cur_set(g, v + i, load_later(g, at, T_I64(), s, 0 - 1, 8 * i, M_I64())) }
    put_store(g, s, 0 - 1, 8, M_I64(), num(g, 99))
    let e = join_open(g, 0)
    let a = join_open(g, 0)
    edge_pair(g, cmp(g, C_NE(), g.from, num(g, 0)), a, e)
    join_close(g, a)
    cur_set(g, v + 2, g.cur.d[v + 1])
    edge_to(g, e, no_val())
    join_close(g, e)
    give(g, put2(g, O_ADD(), T_I64(), g.cur.d[v + 2], g.from + 1))
    fn_end(g)
}

// Code behind a return, a join that nobody reaches, a loop that never comes back
fn test_dead(mut g: Low) {
    begin(g, "ends", 2, 1)
    let v = cur_new(g, 1)
    cur_set(g, v, num(g, 1))
    let out = join_open(g, 0)
    ints_push(g.w, v)
    let r = head_open(g, 0)
    let nxt = join_open(g, 0)
    cur_set(g, v, put2(g, O_ADD(), T_I64(), g.cur.d[v], num(g, 1)))
    edge_to(g, out, no_val())
    let never = join_open(g, 0)
    edge_pair(g, cmp(g, C_NE(), g.from, num(g, 0)), never, nxt)
    join_close(g, never)
    edge_to(g, nxt, no_val())
    join_close(g, nxt)
    if head_close(g, r) >= 0 { die("a phi is missing") }
    join_close(g, out)
    give(g, g.cur.d[v])
    give(g, num(g, 77))
    fn_end(g)
}
