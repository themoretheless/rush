// Places inside of values: `mut T` and `mut [T]` as the result of an expansion, in an option or a tuple. The address is a plain number for
// the machine, but the memory analysis has to know which place it stands for: what is written through it changes the container it came from.
//
// A row says: the part `at` of variable x came from the place (who, path). Reading through such a part follows the rows back to the origin.

struct Lent {
    head: Ints,                         // by variable of the trace: newest row + 1
    next: Ints, at: Ints, who: Ints, path: Ints, way: Ints,
    kind: Ints,                         // by type: 1 = no place in it, 2 = one or more, 3 = bare addresses of what belongs to somebody else
    ptr: Ints,                          // by type: 1 = Ptr<T>, 2 = `mut [T]`
    raw: Ints,                          // by variable: 1 = keeps bare addresses, no row yet, 2 = a row or known to have no origin, 3 = parameter,
                                        // 4 = an address in it has several origins: it is a view of all of them
    got: int                            // how the place that lent_find gave is reached
}

fn lent_new() -> Lent { return Lent { head: ints_new(64), next: ints_new(16), at: ints_new(16), who: ints_new(16), path: ints_new(16), way: ints_new(16), kind: ints_new(256),
                         ptr: ints_new(256), raw: ints_new(64), got: 0 } }
fn lent_begin(mut g: Low) { g.s.me.fresh = 0 - 1 ; g.s.me.lent.head.n = 0 ; g.s.me.lent.next.n = 0 ; g.s.me.lent.at.n = 0 ; g.s.me.lent.who.n = 0 ; g.s.me.lent.path.n = 0 ; g.s.me.lent.way.n = 0 ; g.s.me.lent.raw.n = 0 }

// Is a place in a value of type t0 that others can change through it?
fn lends(mut f: Front, mut g: Low, t0: int) -> bool { return lent_kind(f, g, t0) == 2 }
// Can the result of a call be a place, or a sequence that keeps the address of one, like Places<T>?
fn lends_out(mut f: Front, mut g: Low, t0: int) -> bool {
    let k = lent_kind(f, g, t0)
    if k != 3 { return k == 2 }
    // A bare handle (an address and plain indices) borrows its origin.
    // A value which also packages views, buffers or closures needs a
    // result variable of its own. Otherwise a stored closure can keep
    // the address of data in the callee's local region after its return.
    let ty = ty_head(f.ty, t0)
    if !lends_raw(f, g, ty) || (mem_bits(f, g, ty) & (MV_OWN() + MV_RES())) != 0 { return false }
    let base = g.s.me.w.n
    push_inner(f, g.s.me.w, ty)
    mut handle = true
    for i in irange(base, g.s.me.w.n) {
        if mem_bits(f, g, g.s.me.w.d[i]) != 0 { handle = false ; break }
    }
    g.s.me.w.n = base
    return handle
}

// `@trusted("..") struct`: what its addresses lead to stays until the program ends, like the buffers of the compiler. So nobody has to follow them
fn for_ever(f: Front, ty: int) -> bool { return f.ty.kind.d[ty] == K_NOM() && f.de.kind.d[f.ty.a.d[ty]] == D_STRUCT() && has_flag(f, f.ty.a.d[ty], DF_TRUSTED()) }
fn lent_kind(mut f: Front, mut g: Low, t0: int) -> int {
    let ty = ty_head(f.ty, t0)
    if ty <= TY_LAST_FIXED() { return 1 }
    upto(g.s.me.lent.kind, ty + 1)
    if g.s.me.lent.kind.d[ty] != 0 { return g.s.me.lent.kind.d[ty] }
    let k = f.ty.kind.d[ty]
    // A type that contains itself adds nothing
    g.s.me.lent.kind.d[ty] = 1
    mut r = if k == K_MUT() || k == K_MRUN() { 2 } else if k == K_PTR() { 3 } else { 1 }
    // What a container keeps behind its addresses is its own
    let own = of_lang(f, ty, LANG_LIST()) || of_lang(f, ty, LANG_STRING()) || copy_impl(f, g, ty) != 0
    if (k == K_TUPLE() || k == K_NOM()) && !own && !for_ever(f, ty) {
        let w = g.s.me.w.n
        push_inner(f, g.s.me.w, ty)
        mut at = w
        while at < g.s.me.w.n && r != 2 {
            let one = lent_kind(f, g, g.s.me.w.d[at])
            if one > r || one == 2 { r = one }
            at += 1
        }
        g.s.me.w.n = w
    }
    g.s.me.lent.kind.d[ty] = r
    if k == K_PTR() { upto(g.s.me.lent.ptr, ty + 1) ; g.s.me.lent.ptr.d[ty] = 1 }
    if k == K_MRUN() { upto(g.s.me.lent.ptr, ty + 1) ; g.s.me.lent.ptr.d[ty] = 2 }
    return r
}
fn is_ptr(g: Low, ty: int) -> bool { if ty >= g.s.me.lent.ptr.n { return false } ; return g.s.me.lent.ptr.d[ty] == 1 }
fn raw_var(g: Low, x: int) -> int { if x < 0 || x >= g.s.me.lent.raw.n { return 0 } ; return g.s.me.lent.raw.d[x] }
fn raw_mark(mut g: Low, x: int, how: int) { if x >= 0 { upto(g.s.me.lent.raw, x + 1) ; g.s.me.lent.raw.d[x] = how } }

// The address v goes into variable x, which the trace follows: x looks at what the address leads to. Nobody can copy that
fn raw_loan(mut f: Front, mut g: Low, x: int, path: int, v: int, ty: int, n: int) {
    mem_at(g)
    mt_get(g.t, x, path, holder(g, v), hold_path(g, v), raw_flags(f, g, v, ty) + MF_RAW(), n)
}
// How v, an address, looks at the place it came from: a container owns what lies there, a view or another address only sees it
fn raw_flags(mut f: Front, mut g: Low, v: int, ty: int) -> int {
    if (hold_way(g, v) & MF_THRU()) != 0 || !is_ptr(g, ty) { return MV_SEE() }
    let inner = mem_bits(f, g, ty_head(f.ty, f.ty.a.d[ty_head(f.ty, ty)]))
    return MF_LOOK() + inner + (if inner == 0 { MF_FLAT() } else { 0 })
}
// Does the solver want a copy where there is only an address (MF_RAW)? Then everything is copied. The answer: node of the place, 0 = no
fn raw_refused(g: Low) -> int {
    for x in irange(0, g.t.iv.state.n) {
        if g.t.iv.state.d[x] != 2 { continue }
        let p0 = g.t.iv.pfirst.d[x]
        for e in irange(g.t.iv.efirst.d[x], g.t.iv.efirst.d[x] + g.t.iv.en.d[x]) {
            let op = g.t.ev.op.d[e]
            let node = max2(g.t.ev.at.d[e] & 4294967295, 1)
            if (op & 255) == ME_GET() && ((op >> 8) & MF_RAW()) != 0 { if g.t.dp.how.d[p0 + g.t.ev.pt.d[e]] != MH_BITS() { return node } }
            if (op & 255) != ME_CALL() { continue }
            let c = g.t.ev.pt.d[e]
            let n = g.t.ca.n.d[c]
            for i in irange(0, n) { if (g.t.ca.af.d[g.t.ca.first.d[c] + i] & MF_RAW()) != 0 { if g.t.dp.how.d[p0 + g.t.ca.pt.d[c] + i] != MH_BITS() { return node } } }
            // Without a variable for the result there is no answer about it
            if g.t.ca.res.d[c] >= 0 && (g.t.ca.flags.d[c] & MF_RAW()) != 0 { if g.t.dp.how.d[p0 + g.t.ca.pt.d[c] + n] != MH_BITS() { return node } }
        }
    }
    return 0
}
// A value with memory goes to a place behind an address whose owner is not known here: a parameter, or one of several
fn raw_change(mut g: Low, who: int, path: int, way: int) {
    if (way & MF_THRU()) == 0 || who < 0 || g.t.pass != 1 { return }
    if raw_var(g, lent_base(g, who, path) & 4294967295) >= 3 { copy_all(g, 1) }
}

// Value v, a place or something with one, is held by the part `at` of variable x from now on
fn lent_note(mut g: Low, x0: int, at0: int, v: int, kind: int) {
    if kind == 1 || x0 < 0 || g.dead == 1 { return }
    let base = lent_base(g, x0, at0)
    let x = base & 4294967295
    let at = base >> 32
    if x >= MT_ALIAS() || g.dead == 1 || v == no_val() { return }
    // A container keeps what it owns: only who keeps addresses of others has rows for them
    if kind == 3 && raw_var(g, x) == 0 { return }
    if kind == 3 && raw_var(g, x) == 1 { raw_mark(g, x, 2) }
    let w = holder(g, v)
    let q = hold_path(g, v)
    if w < 0 || (w == x && q == at) { return }
    upto(g.s.me.lent.head, x + 1)
    mut many = false
    mut e = g.s.me.lent.head.d[x] - 1
    while e >= 0 {
        if g.s.me.lent.at.d[e] == at {
            if kind != 3 { lent_meet(g, e, w, q) ; return }
            let a = lent_find(g, g.s.me.lent.who.d[e], g.s.me.lent.path.d[e])
            if a == lent_find(g, w, q) { return }
            many = true
        }
        e = g.s.me.lent.next.d[e]
    }
    if many { raw_mark(g, x, 4) }
    ints_push(g.s.me.lent.next, g.s.me.lent.head.d[x] - 1)
    ints_push(g.s.me.lent.at, at)
    ints_push(g.s.me.lent.path, q)
    ints_push(g.s.me.lent.way, if kind == 3 { way_mt(hold_way(g, v)) } else { 0 })
    g.s.me.lent.head.d[x] = ints_push(g.s.me.lent.who, w) + 1
}

// Two ways lead to row e: what both places have in common, and anything below it. The analysis has no word for "one of these variables": then
// the program is lowered with copies
fn lent_meet(mut g: Low, e: int, w: int, q: int) {
    // The second walk has the numbers of the first one and needs only to know that somebody holds it
    if g.t.pass != 1 { return }
    let old = lent_find(g, g.s.me.lent.who.d[e], g.s.me.lent.path.d[e])
    let new = lent_find(g, w, q)
    if old == new { return }
    let a = mt_place(g.t, old & 4294967295, old >> 32)
    let b = mt_place(g.t, new & 4294967295, new >> 32)
    if (a & 4294967295) != (b & 4294967295) { copy_all(g, 2) ; return }
    mut p = a >> 32
    mut r = b >> 32
    while p != r { if g.t.pa.depth.d[p] >= g.t.pa.depth.d[r] { p = g.t.pa.up.d[p] } else { r = g.t.pa.up.d[r] } }
    g.s.me.lent.who.d[e] = a & 4294967295
    g.s.me.lent.path.d[e] = mt_below(g.t, p)
}

// The variable that alias `who` was made of, with the path there; variable + path << 32
fn lent_base(mut g: Low, who: int, path: int) -> int {
    if who < MT_ALIAS() { return who + (path << 32) }
    let i = g.t.iv.afirst.d[g.t.inst] + who - MT_ALIAS()
    if i >= g.t.al.a.n { return who + (path << 32) }
    let a = g.t.al.a.d[i]
    return (a & 4294967295) + (path_join(g.t.pa, a >> 32, path) << 32)
}

// The origin of what stands at (who, path): variable + path << 32
fn lent_find(mut g: Low, who: int, path: int) -> int {
    if who >= MT_ALIAS() {
        // An alias of a variable that has a place in it
        let a = lent_base(g, who, path)
        // Nobody knows what it was made of: a walk without a trace, for a constant
        if (a & 4294967295) == who { return a }
        let r = lent_find(g, a & 4294967295, a >> 32)
        return if r == a { who + (path << 32) } else { r }
    }
    mut w = who
    mut q = path
    mut steps = 0
    g.s.me.lent.got = 0
    while steps < 64 && w < g.s.me.lent.head.n {
        mut e = g.s.me.lent.head.d[w] - 1
        mut found = 0 - 1
        mut more = 0
        while e >= 0 && (found < 0 || raw_var(g, w) == 4) {
            if lent_over(g, g.s.me.lent.at.d[e], q) { more += 1 ; if found < 0 { found = e } }
            e = g.s.me.lent.next.d[e]
        }
        if found < 0 && g.t.pa.step.d[q] == PS_BELOW() { return lent_all(g, w, q) }
        if found < 0 {
            // A gap in the trace
            if raw_var(g, w) == 1 && g.t.pass == 1 { copy_all(g, 3) }
            return w + (q << 32)
        }
        // One of several: the variable itself is a view of all
        if more > 1 { g.s.me.lent.got = MF_THRU() ; return w + (q << 32) }
        g.s.me.lent.got = g.s.me.lent.way.d[found]
        q = lent_path(g, g.s.me.lent.path.d[found], g.s.me.lent.at.d[found], q)
        w = g.s.me.lent.who.d[found]
        if w >= MT_ALIAS() { return lent_find(g, w, q) }
        steps += 1
    }
    return w + (q << 32)
}
// Anything below path q of variable w, which keeps several addresses: what their origins have in common, and anything below that
fn lent_all(mut g: Low, w: int, q: int) -> int {
    let top = g.t.pa.up.d[q]
    mut all = 0 - 1
    mut e = g.s.me.lent.head.d[w] - 1
    while e >= 0 {
        if lent_over(g, top, g.s.me.lent.at.d[e]) {
            let r = lent_find(g, g.s.me.lent.who.d[e], g.s.me.lent.path.d[e])
            all = if all < 0 { (r & 4294967295) + (mt_below(g.t, r >> 32) << 32) } else { lent_common(g, all, r) }
        }
        e = g.s.me.lent.next.d[e]
    }
    return if all < 0 { w + (q << 32) } else { all }
}
// Two places in one: what they have in common, and anything below it
fn lent_common(mut g: Low, x: int, y: int) -> int {
    if x == y || g.t.pass != 1 { return x }
    let a = mt_place(g.t, x & 4294967295, x >> 32)
    let b = mt_place(g.t, y & 4294967295, y >> 32)
    if (a & 4294967295) != (b & 4294967295) { copy_all(g, 4) ; return x }
    mut p = a >> 32
    mut r = b >> 32
    while p != r { if g.t.pa.depth.d[p] >= g.t.pa.depth.d[r] { p = g.t.pa.up.d[p] } else { r = g.t.pa.up.d[r] } }
    return (a & 4294967295) + (mt_below(g.t, p) << 32)
}

// Is path p the same as q or above it?
fn lent_over(g: Low, p: int, q: int) -> bool {
    mut r = q
    while g.t.pa.depth.d[r] > g.t.pa.depth.d[p] { r = g.t.pa.up.d[r] }
    return r == p
}
// Path `to`, continued by what q has behind p
fn lent_path(mut g: Low, to: int, p: int, q: int) -> int {
    if p == q { return to }
    return path_step(g.t.pa, lent_path(g, to, p, g.t.pa.up.d[q]), g.t.pa.step.d[q])
}

// v is a place itself, `mut T` or `mut [T]`: its holder is the origin from now on
// v was read from a part of type `mut [T]` of a value: it is the name that was put in there. Whoever looks at the elements through it uses that
// name, and the owner cannot change them while it lives (rule X)
fn lent_name(mut g: Low, v: int, ty: int) {
    if ty >= g.s.me.lent.ptr.n || holder(g, v) < 0 || g.s.me.lent.who.n == 0 { return }
    if g.s.me.lent.ptr.d[ty] != 2 { return }
    let r = lent_find(g, holder(g, v), hold_path(g, v))
    if r == holder(g, v) + (hold_path(g, v) << 32) || g.s.me.lent.got != 0 { return }
    hold_set(g, v, r & 4294967295, r >> 32, bor(way_keep(hold_way(g, v)), MF_LOOK()))
}
fn lent_seen(mut g: Low, v: int) {
    if v == no_val() || holder(g, v) < 0 || g.s.me.lent.who.n == 0 { return }
    let r = lent_find(g, holder(g, v), hold_path(g, v))
    if r == holder(g, v) + (hold_path(g, v) << 32) { return }
    hold_set(g, v, r & 4294967295, r >> 32, way_keep(hold_way(g, v)) + g.s.me.lent.got)
}

// The result of a call lies somewhere in what the function got as `mut`: a second name for that
fn lent_hold(mut f: Front, mut g: Low, c: int, v: int, rty: int, n: int) {
    if g.dead == 1 || v == no_val() { return }
    mut who = 0 - 1
    mut path = 0
    mut from = 0
    for i in irange(0, cl_np(g, c)) {
        let x = cl_get(g, c, i)
        let place = cl_kind(g, c, i) == 2
        if place || (lends(f, g, cl_ty(g, c, i)) && x != no_val()) {
            let w = if place { g.s.pl.who.d[x] } else { holder(g, x) }
            if w >= 0 {
                who = w
                path = if place { g.s.pl.path.d[x] } else { hold_path(g, x) }
                from += 1
            }
        }
    }
    if who < 0 { return }
    if from > 1 { copy_all(g, 5) }
    mem_at(g)
    let below = mt_below(g.t, path)
    hold_set(g, v, share_name(g, mt_excl(g.t, who, below, n), who), 0, if ty_kind(f, rty) == K_MRUN() { MF_LOOK() } else { 0 })
}
