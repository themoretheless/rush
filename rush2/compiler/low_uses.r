// Bounds of `uses` behind a signature that hold for what is computed (spec 5.1; docs/system.md section 3, "Bounds"). The checker compares what it
// can read; everything that is opened while the function runs is compared with this record by std/door.rush. The record stands in the frame:
// word 0 is of the runtime, word 1 the number of rights, then address and bytes of each as it is written on the command line.
fn ENDS_USES() -> int { return 1 << 40 }    // added to the slot in g.s.ends: this is a bound and no scope for tasks

fn put_effect(mut o: Bytes, bit: int) {
    mut k = 0
    mut b = bit
    while b > 1 { b = b >> 1 ; k += 1 }
    let s = effect_words()
    mut i = 0
    while k > 0 { if s[i] == 32 { k -= 1 } ; i += 1 }
    while i < len(s) && s[i] != 32 { put(o, s[i]) ; i += 1 }
}

// Has declaration d a bound with a place in it, or `uses none`? Without one the checker knows everything: only kinds are named
fn bounds_places(mut f: Front, d: int) -> bool {
    if d == 0 { return false }
    let cl = clause_uses(f, d)
    if cl == 0 { return false }
    mut out = ints_new(4)
    let list = f.ast.c.d[cl]
    if list_len(f.ast, list) == 0 { return true }
    for i in irange(0, list_len(f.ast, list)) {
        let bit = right_named(f, d, list_at(f.ast, list, i), out)
        if outer_bit(bit) && out.d[0] == RT_TEXT() { return true }
    }
    return false
}

// From now on it holds, until control passes the present level of g.s.ends
fn uses_open(mut f: Front, mut g: Low, d: int) {
    if g.dead == 1 { return }
    let list = f.ast.c.d[clause_uses(f, d)]
    mut out = ints_new(4)
    let at = slot_new(g, 16 + 16 * list_len(f.ast, list), 16)
    mut n = 0
    for i in irange(0, list_len(f.ast, list)) {
        let bit = right_named(f, d, list_at(f.ast, list, i), out)
        if outer_bit(bit) {
            mut b = bytes_new(64)
            put_effect(b, bit)
            // A place that only a parameter names is any place: the caller has it
            if out.d[0] == RT_TEXT() { put(b, 58) ; put_name(b, f.nm, out.d[1]) }
            let v = text_const(g, b, 0, b.n)
            put_store(g, at, 0 - 1, 16 + 16 * n, M_I64(), part(g, v, 0))
            put_store(g, at, 0 - 1, 24 + 16 * n, M_I64(), part(g, v, 1))
            n += 1
        }
    }
    put_store(g, at, 0 - 1, 8, M_I64(), num(g, n))
    rt_call1(g, "rt_uses_begin", at)
    ints_push(g.s.ends, 0 - 1 - at - ENDS_USES())
}
