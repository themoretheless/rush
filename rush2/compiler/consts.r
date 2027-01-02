// Values that are known while compiling (docs/consts.md): constants, and what else the language computes before the program runs.
//
// An expression becomes a function without parameters in a module of its own (struct Eval), the interpreter runs it, and its value is copied out of
// the simulated memory as a blob: bytes, and the places of the addresses inside of them (consts_data.r). The module of the program and the one that
// runs here use a value in the same way: kv_use.
//
// No walk can stop in the middle to compute something. A walk that meets an expression without a value notes it in `want` and goes on with undefined
// values; whoever began the walk throws it away, computes what was noted, and walks again (lower.r, kv_build).

// Part of every Low
struct Consts {
    run: int,                           // 1 = the functions of this module run while compiling
    want: Ints,                         // what the present walk lacks: row of f.va, node that asked for it
    fail: int,                          // 1 = it met a value whose computation has failed; the message was made
    name: Ints,                         // by blob: its name in this module + 1
    list: Ints, made: int,              // the blobs with a name, in order; how many of them are data of the module
    of: Imap,                           // name of such data to its blob + 1
    near: Ints,                         // function of an expression: its activation, then loop variables around it and their rows
    w: Ints                             // scratch: nodes
}
fn consts_new() -> Consts { return Consts { run: 0, want: ints_new(16), fail: 0, name: ints_new(16), list: ints_new(16), made: 0, of: imap_new(16), near: ints_new(16), w: ints_new(16) } }

// ---- the table of computed expressions -------------------------------------------------------------------------------------------------
fn kv_hash(d: int, xt: int, node: int, env: int) -> int { return key_mix((node << 31) ^ (xt << 12) ^ (env * 40503) ^ d) }

// The row of expression `node` of declaration d for the types xt. env: what else was known around it. ty: type of the value
fn kv_row(mut f: Front, d: int, xt: int, node: int, env: int, ty: int) -> int {
    if f.va.d.n * 2 >= f.va.slot.n { kv_rows_grow(f) }
    let mask = f.va.slot.n - 1
    mut p = kv_hash(d, xt, node, env) & mask
    while f.va.slot.d[p] != 0 {
        let r = f.va.slot.d[p] - 1
        if f.va.node.d[r] == node && f.va.d.d[r] == d && f.va.xt.d[r] == xt && f.va.env.d[r] == env { return r }
        p = (p + 1) & mask
    }
    ints_push(f.va.xt, xt)
    ints_push(f.va.node, node)
    ints_push(f.va.env, env)
    ints_push(f.va.ty, ty)
    ints_push(f.va.state, 0)
    ints_push(f.va.val, 0)
    let made = ints_push(f.va.d, d)
    f.va.slot.d[p] = made + 1
    return made
}

fn kv_rows_grow(mut f: Front) {
    let n = max2(64, f.va.slot.n * 2)
    ints_fill(f.va.slot, n, 0)
    for r in irange(0, f.va.d.n) {
        mut p = kv_hash(f.va.d.d[r], f.va.xt.d[r], f.va.node.d[r], f.va.env.d[r]) & (n - 1)
        while f.va.slot.d[p] != 0 { p = (p + 1) & (n - 1) }
        f.va.slot.d[p] = r + 1
    }
}

// ---- constants -----------------------------------------------------------------------------------------------------------------------------
// The type that expression `node` of declaration d has for the types xt, after its conversions
fn kv_type(mut f: Front, d: int, xt: int, node: int) -> int {
    let cv = f.ast.cv.d[node]
    mut t = if cv == 0 { f.ast.ty.d[node] } else { cv >> 32 }
    if (f.ty.flags.d[t] & 3) != 0 { t = if xt == 0 { ty_head(f.ty, t) } else { ty_subst(f.ty, t, fn_pars(f, d), xt) } }
    // A function that gives a place: the value there
    if cv == 0 && f.ty.kind.d[t] == K_MUT() { t = ty_head(f.ty, f.ty.a.d[t]) }
    return t
}

// A number, a text or a truth value as it is written: nothing has to be computed
fn kv_plain(f: Front, n: int) -> bool {
    mut x = n
    if f.ast.k.d[x] == N_UN() && f.ast.a.d[x] == OP_NEG() && f.ast.cv.d[x] == 0 { x = f.ast.b.d[x] }
    let k = f.ast.k.d[x]
    if k != N_INT() && k != N_FLOAT() && k != N_STR() && k != N_BYTES() && k != N_BOOL() && k != N_CHAR() { return false }
    let cv = f.ast.cv.d[x] & 4294967295
    return cv == 0 || cv == CV_LITERAL()
}

// The row of constant d for the types xt; -1 = its expression is walked where the constant is used
fn kv_const(mut f: Front, mut g: Low, d: int, xt: int) -> int {
    body_need(f, g, d)
    let x = dec(f.ast, f.de.node.d[d], R_BODY())
    if x == 0 || kv_plain(f, x) { return 0 - 1 }
    let ty = kv_type(f, d, xt, x)
    // Functions as values are known by their text only
    if (row_of_bits(f, g, ty) & LB_CT()) != 0 { return 0 - 1 }
    let r = kv_row(f, d, xt, x, 0, ty)
    if f.va.state.d[r] == 0 && xt == 0 { kept_take(f, r, d) }
    return r
}

// The value of constant d with the types xt, wanted as type ty, for node n
fn const_value(mut f: Front, mut g: Low, d: int, xt: int, ty: int, n: int) -> int {
    if g.dead == 1 { return none_of(f, g, ty) }
    let r = kv_const(f, g, d, xt)
    if r < 0 { return kv_here(f, g, d, xt, ty, n) }
    // It holds a closure
    if f.va.state.d[r] == 4 { return kv_here(f, g, d, xt, ty, n) }
    if !kv_ready(f, g, r, n) { return none_of(f, g, ty) }
    return kv_fit(f, g, kv_use(f, g, f.va.val.d[r], f.va.ty.d[r], n), f.va.ty.d[r], ty, n)
}

// The start value of static d as parts that are the same at each use: numbers and addresses of its cells, which are data of the program that
// may be written (consts_data.r)
fn static_value(mut f: Front, mut g: Low, d: int, n: int) -> int {
    let r = kv_static(f, g, d)
    if g.dead == 1 { return none_of(f, g, f.va.ty.d[r]) }
    if !kv_ready(f, g, r, n) { return none_of(f, g, f.va.ty.d[r]) }
    return kv_use(f, g, f.va.val.d[r], f.va.ty.d[r], n)
}
fn kv_static(mut f: Front, mut g: Low, d: int) -> int {
    body_need(f, g, d)
    let x = dec(f.ast, f.de.node.d[d], R_BODY())
    return kv_row(f, d, 0, x, 0, kv_type(f, d, 0, x))
}

// A number without a written type is as exact as its use asks for
fn kv_fit(mut f: Front, mut g: Low, v: int, from: int, ty: int, n: int) -> int {
    if g.dead == 0 && from != ty && from <= TY_F64() && ty <= TY_F64() { return val1(g, num_conv(f, g, n, from, ty, part(g, v, 0))) }
    return v
}

// The expression of the constant as if it stood at node n
fn kv_here(mut f: Front, mut g: Low, d: int, xt: int, ty: int, n: int) -> int {
    let body = dec(f.ast, f.de.node.d[d], R_BODY())
    if act_count(g, d, 9) > 8 { ice(f, g, "a constant that needs itself", n) ; return none_of(f, g, ty) }
    let a = act_new(f, g, d, xt, 0, 0 - 1)
    g.s.ac.at.d[a] = n
    let old = act_enter(g, a)
    let v = ex(f, g, body)
    let from = ty_after(f, g, body)
    act_enter(g, old)
    if g.dead == 1 { return none_of(f, g, ty) }
    return kv_fit(f, g, v, from, ty, n)
}

// Has row r a value? If not, control ends here for this walk
fn kv_ready(mut f: Front, mut g: Low, r: int, n: int) -> bool {
    let s = f.va.state.d[r]
    if s == 2 { return true }
    g.dead = 1
    if s >= 3 { g.s.ext.consts.fail = 1 ; return false }
    let first = g.s.ext.consts.want.n == 0
    ints_push(g.s.ext.consts.want, r)
    ints_push(g.s.ext.consts.want, n)
    if first && g.s.act >= 0 { kv_also(f, g, g.s.ac.d.d[g.s.act]) }
    return false
}

// The other constants that declaration d names, so that one more walk is enough. What stands inside of `if const` may never be needed
fn kv_also(mut f: Front, mut g: Low, d: int) {
    let from = g.s.ext.consts.w.n
    decl_kids(f, g.s.ext.consts.w, d)
    while g.s.ext.consts.w.n > from {
        let x = ints_pop(g.s.ext.consts.w)
        let k = f.ast.k.d[x]
        if k == N_CONST_IF() { continue }
        if (k == N_NAME() || k == N_FIELD() || k == P_BIND()) && rk(f.ast.rf.d[x]) == RK_DECL() {
            let c = rnum(f.ast.rf.d[x])
            if f.de.kind.d[c] == D_CONST() && f.de.own.d[c] == 0 {
                let r = kv_const(f, g, c, 0)
                if r >= 0 { if f.va.state.d[r] == 0 { ints_push(g.s.ext.consts.want, r) ; ints_push(g.s.ext.consts.want, x) } }
            }
        }
        if k != N_NAME() { kids(f.ast, g.s.ext.consts.w, x) }
    }
}

// ---- a value where it is used ----------------------------------------------------------------------------------------------------------------
// Blob b as a value of type ty. Up to eight numbers and addresses are constants of the function, more are read from the data when they are needed
fn kv_use(mut f: Front, mut g: Low, b: int, ty: int, n: int) -> int {
    let r = row(f, g, ty)
    let np = lay_parts(g, r)
    if np == 0 { return no_val() }
    // Memory that nobody frees or changes: whoever only looks at it keeps it, whoever owns such a thing gets a copy when he changes it
    let who = if !traced(f, g, ty) { 0 - 1 } else if mem_class(f, g, ty) == MC_VIEW() { 0 - 1 } else { mem_static(g, n) }
    if g.l.r.mem.d[r] == 1 {
        let c = val1(g, kv_address(f, g, b))
        hold_set(g, c, who, 0, bor(WAY_RO(), MF_ADDR()))
        return c
    }
    if np > 8 || kv_lanes(g, r) {
        let p = place_at(g, kv_address(f, g, b), 0 - 1, 0, MF_RO(), r, ty)
        place_hold(g, p, who, 0, WAY_RO())
        return place_read(g, p)
    }
    let v = val_new(g, np)
    for i in irange(0, np) {
        let x = kv_part(f, g, b, 0, g.l.r.at.d[r] + i)
        part_set(g, v, i, x)
    }
    hold_set(g, v, who, 0, WAY_RO())
    return v
}
fn kv_lanes(g: Low, r: int) -> bool {
    for i in irange(0, lay_parts(g, r)) { if g.l.st.d[g.l.r.at.d[r] + i] == T_V() { return true } }
    return false
}

fn kv_address(mut f: Front, mut g: Low, b: int) -> int {
    if f.va.size.d[b] == 0 { return num(g, 16) }
    return addr_of(g, kv_name(f, g, b))
}

// Scalar s of the layouts at offset `from` of blob b
fn kv_part(mut f: Front, mut g: Low, b: int, from: int, s: int) -> int {
    let off = from + g.l.so.d[s]
    let to = kv_leads(f, b, off)
    if to >= 0 { return addr_of(g, kv_name(f, g, to)) }
    return kst(g, g.l.st.d[s], kv_bits(f, f.va.at.d[b] + off, g.l.sf.d[s]))
}

// The blob whose address stands at offset `off` of blob b, -1 = there is a number
fn kv_leads(f: Front, b: int, off: int) -> int {
    mut a = 0
    mut z = f.va.nrel.d[b]
    let first = f.va.rel.d[b]
    while a < z {
        let m = (a + z) / 2
        let x = f.va.rels.d[2 * (first + m)]
        if x == off { return f.va.rels.d[2 * (first + m) + 1] }
        if x < off { a = m + 1 } else { z = m }
    }
    return 0 - 1
}

// The number at place `at` of the bytes of all blobs, as a register holds it
fn kv_bits(f: Front, at: int, fmt: int) -> int {
    let n = fmt_size(fmt)
    mut x = 0
    for i in irange(0, n) { x = bor(x, f.va.bytes.d[at + i] << (8 * i)) }
    if fmt == M_I8() || fmt == M_I16() || fmt == M_I32() { return (x << (64 - 8 * n)) >> (64 - 8 * n) }
    if fmt == M_F16() { return half_bits(x) }
    if fmt == M_BF16() { return x << 16 }
    return x
}

// A half as an f32: 1 bit sign, 5 bits exponent, 10 bits
fn half_bits(h: int) -> int {
    let sign = (h >> 15) << 31
    let e = (h >> 10) & 31
    mut m = h & 1023
    if e == 31 { return bor(sign, bor(255 << 23, m << 13)) }
    if e > 0 { return bor(sign, bor((e + 112) << 23, m << 13)) }
    if m == 0 { return sign }
    // Below the normal halves an f32 is still normal
    mut k = 113
    while (m & 1024) == 0 {
        m = m << 1
        k -= 1
    }
    return bor(sign, bor(k << 23, (m & 1023) << 13))
}

fn kv_name(mut f: Front, mut g: Low, b: int) -> int {
    if b >= TAB_BASE() { return kv_table_name(f, g, b) }
    upto(g.s.ext.consts.name, b + 1)
    if g.s.ext.consts.name.d[b] != 0 { return g.s.ext.consts.name.d[b] - 1 }
    let made = kv_name_new(g, b)
    kv_tables_in(f, g, b)
    return made
}
fn kv_name_new(mut g: Low, b: int) -> int {
    mut o = bytes_new(24)
    put_str(o, "const$")
    put_int(o, b)
    let name = name_of(g.m.names, o.d, 0, o.n)
    g.s.ext.consts.name.d[b] = name + 1
    ints_push(g.s.ext.consts.list, b)
    imap_put(g.s.ext.consts.of, name + 1, b + 1)
    return name
}

// The value at a place inside of a constant whose offset is known: the number itself. 0 = it has to be read
fn kv_seen(mut f: Front, mut g: Low, p: int) -> int {
    if g.s.ext.consts.list.n == 0 || g.dead == 1 || g.s.pl.b.d[p] >= 0 || g.s.pl.m.d[p] >= 0 { return 0 }
    let base = g.s.pl.a.d[p]
    if base < 0 { return 0 }
    if g.m.ins.op[base] != O_ADDR() { return 0 }
    let b = imap_get(g.s.ext.consts.of, g.m.ins.x[base] + 1) - 1
    if b < 0 { return 0 }
    // A cell changes while the program runs
    if f.va.soft.d[b] == 1 { return 0 }
    let r = g.s.pl.row.d[p]
    let np = lay_parts(g, r)
    let from = g.s.pl.c.d[p]
    if np == 0 || np > 8 || kv_lanes(g, r) || from < 0 || from + g.l.r.size.d[r] > f.va.size.d[b] { return 0 }
    let v = val_new(g, np)
    for i in irange(0, np) {
        let x = kv_part(f, g, b, from, g.l.r.at.d[r] + i)
        part_set(g, v, i, x)
    }
    hold_set(g, v, g.s.pl.who.d[p], g.s.pl.path.d[p], g.s.pl.way.d[p])
    return v
}

// The blobs that have a name become data of the module. Their addresses stand in m.pool, so no walk that may be thrown away can be under way
fn kv_data(mut f: Front, mut g: Low) {
    while g.s.ext.consts.made < g.s.ext.consts.list.n {
        let b = g.s.ext.consts.list.d[g.s.ext.consts.made]
        g.s.ext.consts.made += 1
        let align = f.va.align.d[b]
        while g.m.bytes.n % align != 0 { put(g.m.bytes, 0) }
        let start = g.m.bytes.n
        put_slice(g.m.bytes, f.va.bytes.d, f.va.at.d[b], f.va.size.d[b])
        dat_add(g.m, kv_name(f, g, b), align, start, f.va.size.d[b], f.va.soft.d[b])
        let first = f.va.rel.d[b]
        for i in irange(first, first + f.va.nrel.d[b]) {
            let to = kv_name(f, g, f.va.rels.d[2 * i + 1])
            dat_ptr(g.m, f.va.rels.d[2 * i], to)
        }
    }
}

// ---- computing --------------------------------------------------------------------------------------------------------------------------------------
struct Eval {
    g: Low, vm: Vm,
    on: int,                            // 1 = the interpreter knows the module
    todo: Ints,                         // what is being computed: row, node that asked for it; a row in state 1 needs those above it
    inst: Ints, known: int,             // name of g.m to its instance + 1; how many instances are entered
    first: Ints, many: Ints, calls: Ints,       // by instance: the instances whose code it names
    seen: Ints, turn: int, whole: Ints, // by instance: when it was reached; 1 = everything it can reach is lowered
    w: Ints,
    tabs: Ints, tabof: Ints, tknown: int,       // tables of dyn values: their rows in the data of g.m; name to table + 1, how many are entered
    tseen: Ints, tw: Ints, tdone: Ints, // by table: when it was reached; those of the present computation; 1 = one before needed it
    c: Copier                           // consts_data.r
}

fn eval_new(mut f: Front) -> Eval {
    let m = ir_new()
    mut e = Eval { g: low_new(f), vm: vm_new(m), on: 0, todo: ints_new(16), inst: ints_new(64), known: 0, first: ints_new(64), many: ints_new(64), calls: ints_new(64),
                   seen: ints_new(64), turn: 0, whole: ints_new(64), w: ints_new(64), tabs: ints_new(8), tabof: ints_new(8), tknown: 0, tseen: ints_new(8), tw: ints_new(8), tdone: ints_new(8), c: copier_new() }
    // Every function is walked once. Without answers of the memory analysis every copy is made and goes to the region of the task
    e.g.s.me.phase = 2
    e.g.s.me.safe = 1
    e.g.s.ext.consts.run = 1
    return e
}

fn MOST_MEMORY() -> int { return 536870912 }   // bytes that one computation may take

// Computes what the last walk of g lacked
fn kv_answer(mut f: Front, mut g: Low, mut e: Eval) {
    let n = g.s.ext.consts.want.n / 2
    for i in irange(0, n) { kv_solve(f, e, g.s.ext.consts.want.d[2 * i], g.s.ext.consts.want.d[2 * i + 1]) }
    g.s.ext.consts.want.n = 0
    kv_owed(f, e)
}
// Assertions in functions that ran while compiling
fn kv_owed(mut f: Front, mut e: Eval) {
    mut i = 0
    while i < f.va.owed.n {
        kv_solve(f, e, f.va.owed.d[i], f.va.node.d[f.va.owed.d[i]])
        i += 1
    }
    f.va.owed.n = 0
}

// All constants of the program, also those that nobody uses: a mistake in them is told
fn kv_all(mut f: Front, mut e: Eval) {
    let n = f.de.kind.n
    for d in irange(1, n) {
        let k = f.de.kind.d[d]
        if (k == D_CONST() || k == D_STATIC()) && f.de.own.d[d] == 0 {
            if pkg_of(f, d) != 1 {
                let r = if k == D_CONST() { kv_const(f, e.g, d, 0) } else { kv_static(f, e.g, d) }
                if r >= 0 { kv_solve(f, e, r, 0) }
            }
        }
    }
    kv_owed(f, e)
}

// Row r0 and everything it needs, without recursion: constants may form long chains
fn kv_solve(mut f: Front, mut e: Eval, r0: int, n0: int) {
    let base = e.todo.n
    ints_push(e.todo, r0)
    ints_push(e.todo, n0)
    while e.todo.n > base {
        let r = e.todo.d[e.todo.n - 2]
        if f.va.state.d[r] >= 2 { e.todo.n -= 2 } else {
            f.va.state.d[r] = 1
            if kv_lowered(f, e, r) { kv_run(f, e, r) }
        }
    }
}

// Lowers the function of row r and all that it can reach. false: something has to be computed before (it is on e.todo now), or r has failed
fn kv_lowered(mut f: Front, mut e: Eval, r: int) -> bool {
    e.turn += 1
    e.w.n = 0
    e.tw.n = 0
    kv_reach(e, kv_inst(f, e, r))
    mut i = 0
    while i < e.w.n {
        let y = e.w.d[i]
        i += 1
        if e.g.s.ist.state.d[y] != 2 { if !kv_build(f, e, y, r) { return false } }
        for k in irange(e.first.d[y], e.first.d[y] + e.many.d[y]) { if e.calls.d[k] >= 0 { kv_reach(e, e.calls.d[k]) } else { kv_reach_table(e, 0 - e.calls.d[k] - 1) } }
        if i == e.w.n { kv_reach_tables(f, e) }
    }
    for j in irange(0, e.w.n) { e.whole.d[e.w.d[j]] = 1 }
    kv_tables_done(e)
    return true
}
fn kv_inst(mut f: Front, mut e: Eval, r: int) -> int { return inst_of(f, e.g, f.va.d.d[r], r, IK_CONST()) }
fn kv_reach(mut e: Eval, y: int) {
    upto(e.seen, y + 1)
    upto(e.whole, y + 1)
    if e.seen.d[y] == e.turn || e.whole.d[y] == 1 { return }
    e.seen.d[y] = e.turn
    ints_push(e.w, y)
}

// Walks instance y, which the computation of row r needs
fn kv_build(mut f: Front, mut e: Eval, y: int, r: int) -> bool {
    let ins = e.g.m.ins.n
    let blk = e.g.m.blk.n
    let pool = e.g.m.pool.n
    let fun = e.g.m.fun.n
    let mark = diags_mark(f)
    // The second walk without a first one: the slow answers (mt.r)
    if writes_copy(f, e.g, y) { e.g.s.me.safe = 2 }
    inst_build(f, e.g, y, if e.g.s.ist.kind.d[y] < IK_EQ() { 2 } else { 1 })
    e.g.s.me.safe = 1
    e.g.t.bad = 0
    let wants = e.g.s.ext.consts.want.n
    if wants == 0 && e.g.s.ext.consts.fail == 0 && e.g.s.bad == 0 {
        e.g.s.ist.state.d[y] = 2
        kv_calls(f, e, y, ins)
        return true
    }
    e.g.m.ins.n = ins
    e.g.m.blk.n = blk
    e.g.m.pool.n = pool
    e.g.m.fun.n = fun
    e.g.s.bad = 0
    e.g.s.ext.consts.fail = 0
    // What cannot be computed, or cannot be lowered, was told
    if wants == 0 { f.va.state.d[r] = 3 ; return false }
    diags_drop(f, mark)
    for i in irange(0, wants / 2) {
        let w = e.g.s.ext.consts.want.d[2 * i]
        if f.va.state.d[w] == 1 { kv_circle(f, e, w, e.g.s.ext.consts.want.d[2 * i + 1]) ; break }
        ints_push(e.todo, w)
        ints_push(e.todo, e.g.s.ext.consts.want.d[2 * i + 1])
    }
    e.g.s.ext.consts.want.n = 0
    return false
}

// Which instances does the code of instance y name? Its instructions begin at `from`
fn kv_calls(mut f: Front, mut e: Eval, y: int, from: int) {
    kv_known(e)
    kv_calls_of(f, e, y, from)
}
fn kv_known(mut e: Eval) {
    while e.known < e.g.s.ist.d.n {
        let name = e.g.s.ist.name.d[e.known]
        upto(e.inst, name + 1)
        e.known += 1
        e.inst.d[name] = e.known
    }
}
fn kv_calls_of(mut f: Front, mut e: Eval, y: int, from: int) {
    upto(e.first, y + 1)
    upto(e.many, y + 1)
    e.first.d[y] = e.calls.n
    for v in irange(from, e.g.m.ins.n) {
        let op = e.g.m.ins.op[v]
        if (op == O_CALL() || op == O_ADDR()) && e.g.m.ins.blk[v] >= 0 {
            let name = e.g.m.ins.x[v]
            if name < e.inst.n { if e.inst.d[name] != 0 { ints_push(e.calls, e.inst.d[name] - 1) } }
            if op == O_ADDR() { kv_table_names(f, e, name) }
        }
    }
    e.many.d[y] = e.calls.n - e.first.d[y]
}

// The body of the function that computes row r: it gives the address of the value
fn kv_body(mut f: Front, mut g: Low, r: int) {
    let a = act_new(f, g, f.va.d.d[r], f.va.xt.d[r], 0, 0 - 1)
    act_enter(g, a)
    let env = f.va.env.d[r]
    g.s.ext.consts.near.n = 0
    kv_env_enter(f, g, a, env)
    // An expression of a function: the value of the call itself, conversions belong to the place where it stands
    let node = f.va.node.d[r]
    if f.ast.k.d[node] == N_ASSERT() { kv_proof_body(f, g, node) ; g.s.ext.consts.near.n = 0 ; return }
    let v = if env != 0 && f.ast.k.d[node] == N_CALL() { call_plain(f, g, node) } else { ex(f, g, node) }
    g.s.ext.consts.near.n = 0
    if g.dead == 1 { return }
    let ty = f.va.ty.d[r]
    let w = row(f, g, ty)
    if lay_parts(g, w) == 0 { ret1(g, num(g, 16)) ; return }
    if g.l.r.mem.d[w] == 1 { ret1(g, part(g, v, 0)) ; return }
    let p = mem_alloc(f, g, region_task(g), num(g, g.l.r.size.d[w]))
    place_put(g, place_at(g, p, 0 - 1, 0, 0, w, ty), v)
    ret1(g, p)
}

fn kv_run(mut f: Front, mut e: Eval, r: int) {
    let own = kv_steps(f, r)
    // Invalid limits are already diagnosed. Do not run the initializer
    // under the shared billion-step budget or consume it for later constants.
    if own < 0 { f.va.state.d[r] = 3 ; return }
    // Somebody has used up the steps of all, and was told
    if own == 0 && f.va.left <= 0 { f.va.state.d[r] = 3 ; return }
    kv_data(f, e.g)
    kv_tables_data(f, e)
    if e.on == 0 {
        e.on = 1
        vm_renew(e.vm, e.g.m)
        if f.va.strict == 1 { vm_strict(e.vm, e.g.m, true) }
    } else { vm_more(e.vm, e.g.m) }
    e.vm.args.n = 0
    e.vm.limit = MOST_MEMORY()
    e.vm.steps = if own > 0 { own } else { f.va.left }
    let first = kv_inst(f, e, r)
    let how = vm_run_more(e.vm, e.g.m, fun_find(e.g.m, e.g.s.ist.name.d[first]))
    if own == 0 { f.va.left = max2(e.vm.s.steps, 0) }
    if how == 0 { if f.ast.k.d[f.va.node.d[r]] == N_ASSERT() { kv_proof_take(f, e, r, e.vm.ret[0]) } else { kv_take(f, e, r, e.vm.ret[0]) } ; return }
    if how == 1 && e.g.s.ist.whole == 0 && f.va.told < 10 { if kv_again(f, r) { return } }
    f.va.state.d[r] = 3
    if how == 1 { kv_trapped(f, e, r) } else if how == 3 { kv_left(f, e, r) } else if e.vm.tired { kv_tired(f, e, r, own) } else { kv_wrong(f, e, r) }
}

// The computation that has failed once more, without expanding functions: only then every call can be told. true: it was told
fn kv_again(mut f: Front, r: int) -> bool {
    mut e = eval_new(f)
    e.g.s.ist.whole = 1
    let left = f.va.left
    f.va.left = 100000000
    f.va.told += 1
    f.va.state.d[r] = 0
    let mark = diags_mark(f)
    kv_solve(f, e, r, f.va.node.d[r])
    f.va.left = left
    if f.va.state.d[r] == 3 && f.dg.code.n > mark { if f.dg.code.d[mark] == 520 { return true } }
    diags_drop(f, mark)
    return false
}

// The steps that `@steps(n)` gives constant r of the program itself, 0 = shared, -1 = invalid
fn kv_steps(mut f: Front, r: int) -> int {
    let d = f.va.d.d[r]
    if f.de.kind.d[d] != D_CONST() || pkg_of(f, d) != 0 { return 0 }
    let a = attr_find(f, d, word(f, WD_ATTR() + AT_STEPS()))
    if a == 0 { return 0 }
    mut out = ints_new(2)
    ints_push(out, 0)
    ints_push(out, 0)
    let mark = diags_mark(f)
    let args = f.ast.b.d[a]
    let good = if list_len(f.ast, args) == 1 { const_int(f, f.ast.a.d[list_at(f.ast, args, 0)], d, f.de.mod.d[d], out) } else { false }
    if good && out.d[0] > 0 { return out.d[0] }
    diags_drop(f, mark)
    let x = err(f, 524, f.ast.at.d[a], f.ast.to.d[a])
    say(f, "`@steps(n)` gives the number of steps that this constant may take while compiling")
    why(f, x, f.ast.at.d[a])
    say(f, "n is a number above 0, or a constant")
    return 0 - 1
}
