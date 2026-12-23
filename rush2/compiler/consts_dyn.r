// Dyn values in constants. Their tables (low_dyn.r) belong to a module, so a value names its table by what it was made for, and each module
// that uses the value makes the table again.
//
// f.va.tabs: five numbers for a table. 1: type, dyn type. 2: function, its types, type of the call. 3: type, variant, type of the call.
// 4: declaration, its types, type of the call, closure in it that keeps no variable. An address in a blob leads to blob n, or to table
// n - TAB_BASE. Other closures have no name outside of their module.

fn TAB_BASE() -> int { return 1 << 40 }

// Table t of the evaluation as a number for a blob; -2 = nobody else can make it
fn kv_table(mut f: Front, mut e: Eval, t: int) -> int {
    let to = e.g.s.ext.tabs.to.d[t]
    if to != 0 { return kv_table_row(f, 1, e.g.s.ext.tabs.ty.d[t], to, 0, 0) }
    let name = e.g.s.ext.tabs.code.d[e.g.s.ext.tabs.from.d[t]]
    let x = if name >= 0 && name < e.inst.n { e.inst.d[name] - 1 } else { 0 - 1 }
    if x < 0 { return 0 - 2 }
    let r = e.g.s.ist.args.d[x]
    let clo = e.g.s.ext.env.clo.d[r]
    if e.g.s.ist.kind.d[x] == IK_BODY() {
        let n = e.g.s.ext.env.node.d[r]
        if clo != n || e.g.s.ext.env.vn.d[r] != 0 || e.g.s.ext.env.cn.d[r] != 0 { return 0 - 2 }
        return kv_table_row(f, 4, e.g.s.ext.env.d.d[r], e.g.s.ext.env.args.d[r], e.g.s.ext.env.fty.d[r], n)
    }
    if e.g.s.ist.kind.d[x] != IK_CALL() { return 0 - 2 }
    if e.g.s.ext.env.me.d[r] != 0 { return 0 - 2 }
    if clo != 0 { return kv_table_row(f, 3, e.g.s.ext.env.args.d[r], clo - 2, e.g.s.ext.env.fty.d[r], 0) }
    return kv_table_row(f, 2, e.g.s.ext.env.d.d[r], e.g.s.ext.env.args.d[r], e.g.s.ext.env.fty.d[r], 0)
}
// The table at address p of the interpreter, -1 = none
fn kv_table_at(e: Eval, p: int) -> int {
    for t in irange(0, e.g.s.ext.tabs.name.n) {
        let name = e.g.s.ext.tabs.name.d[t]
        if name < e.vm.c.data.n { if e.vm.c.data.d[name] == p { return t } }
    }
    return 0 - 1
}
fn kv_table_row(mut f: Front, k: int, a: int, b: int, c: int, node: int) -> int {
    for i in irange(0, f.va.tabs.n / 5) {
        let q = 5 * i
        if f.va.tabs.d[q] == k && f.va.tabs.d[q + 1] == a && f.va.tabs.d[q + 2] == b && f.va.tabs.d[q + 3] == c && f.va.tabs.d[q + 4] == node { return TAB_BASE() + i }
    }
    ints_push(f.va.tabs, k)
    ints_push(f.va.tabs, a)
    ints_push(f.va.tabs, b)
    ints_push(f.va.tabs, c)
    return TAB_BASE() + ints_push(f.va.tabs, node) / 5
}

// The name of table n in the module of g, which has it from now on
fn kv_table_name(mut f: Front, mut g: Low, n: int) -> int {
    let i = 5 * (n - TAB_BASE())
    let a = f.va.tabs.d[i + 1]
    let b = f.va.tabs.d[i + 2]
    let c = f.va.tabs.d[i + 3]
    if f.va.tabs.d[i] == 1 { return dtab_trait(f, g, a, b) }
    if f.va.tabs.d[i] == 3 { return dtab_fn(g, variant_inst(f, g, a, b, c), TY_UNIT()) }
    if f.va.tabs.d[i] == 4 {
        let key = (5 << 60) + n
        mut e = imap_get(g.s.ext.env.map, key) - 1
        if e < 0 {
            let node = f.va.tabs.d[i + 4]
            e = env_row(g, a, b, node, node)
            g.s.ext.env.how.d[e] = ENV_COPY()
            g.s.ext.env.vs.d[e] = g.s.ext.env.vk.n
            g.s.ext.env.cs.d[e] = g.s.ext.env.ck.n
            g.s.ext.env.main.d[e] = ints_push(g.s.ext.env.pool, 0)
            imap_put(g.s.ext.env.map, key, e + 1)
        }
        return dtab_fn(g, body_inst(f, g, f.va.tabs.d[i + 4], e, c), TY_UNIT())
    }
    return dtab_fn(g, address_inst(f, g, a, b, c, 0), TY_UNIT())
}

// Blob b has a name now: the functions of all tables that it leads to are needed too, so what lies between gets its name at once
fn kv_tables_in(mut f: Front, mut g: Low, b: int) {
    if f.va.tabby.d[b] == 0 { return }
    let from = g.s.ext.consts.w.n
    ints_push(g.s.ext.consts.w, b)
    while g.s.ext.consts.w.n > from {
        let x = ints_pop(g.s.ext.consts.w)
        for i in irange(f.va.rel.d[x], f.va.rel.d[x] + f.va.nrel.d[x]) {
            let to = f.va.rels.d[2 * i + 1]
            if to >= TAB_BASE() { kv_table_name(f, g, to) }
            else if f.va.tabby.d[to] == 1 {
                upto(g.s.ext.consts.name, to + 1)
                if g.s.ext.consts.name.d[to] == 0 { kv_name_new(g, to) ; ints_push(g.s.ext.consts.w, to) }
            }
        }
    }
}

// ---- while something is computed ---------------------------------------------------------------------------------------------------------------
// Which tables does the code name that begins at `from`? In e.calls table t stands as -t - 1
fn kv_table_names(mut f: Front, mut e: Eval, name: int) {
    if e.g.s.ext.tabs.name.n == 0 { return }
    while e.tknown < e.g.s.ext.tabs.name.n {
        let own = e.g.s.ext.tabs.name.d[e.tknown]
        upto(e.tabof, own + 1)
        e.tknown += 1
        e.tabof.d[own] = e.tknown
    }
    if name < e.tabof.n { if e.tabof.d[name] != 0 { ints_push(e.calls, 0 - e.tabof.d[name]) ; return } }
    // A constant with dyn values
    let b = imap_get(e.g.s.ext.consts.of, name + 1) - 1
    if b < 0 { return }
    if f.va.tabby.d[b] == 0 { return }
    let from = e.g.s.ext.consts.w.n
    ints_push(e.g.s.ext.consts.w, b)
    while e.g.s.ext.consts.w.n > from {
        let x = ints_pop(e.g.s.ext.consts.w)
        for i in irange(f.va.rel.d[x], f.va.rel.d[x] + f.va.nrel.d[x]) {
            let to = f.va.rels.d[2 * i + 1]
            if to < TAB_BASE() { if f.va.tabby.d[to] == 1 { ints_push(e.g.s.ext.consts.w, to) } } else {
                let t = kv_table_name(f, e.g, to)
                if t < e.tabof.n { if e.tabof.d[t] != 0 { ints_push(e.calls, 0 - e.tabof.d[t]) } }
            }
        }
    }
}

// The code that is needed names table t
fn kv_reach_table(mut e: Eval, t: int) {
    upto(e.tseen, t + 1)
    if e.tseen.d[t] == e.turn { return }
    e.tseen.d[t] = e.turn
    ints_push(e.tw, t)
}
// Everything that these tables name is needed too, and what was added to the tables of earlier computations. Not the functions of any
// other table: they may need the value that is computed now
fn kv_reach_tables(mut f: Front, mut e: Eval) {
    if e.tw.n == 0 && e.tdone.n == 0 { return }
    dtabs_more(f, e.g)
    kv_known(e)
    for i in irange(0, e.tw.n) { kv_reach_slots(e, e.tw.d[i]) }
    for j in irange(0, e.tdone.n) { if e.tdone.d[j] == 1 { kv_reach_slots(e, j) } }
}
fn kv_reach_slots(mut e: Eval, t: int) {
    kv_reach_name(e, e.g.s.ext.tabs.near.d[t])
    kv_reach_name(e, e.g.s.ext.tabs.deep.d[t])
    let first = e.g.s.ext.tabs.from.d[t]
    for i in irange(first, first + e.g.s.ext.tabs.count.d[t]) { kv_reach_name(e, e.g.s.ext.tabs.code.d[i]) }
}
fn kv_reach_name(mut e: Eval, name: int) {
    if name < 0 || name >= e.inst.n { return }
    if e.inst.d[name] != 0 { kv_reach(e, e.inst.d[name] - 1) }
}
// Everything that the present computation needs is lowered
fn kv_tables_done(mut e: Eval) {
    for i in irange(0, e.tw.n) {
        upto(e.tdone, e.tw.d[i] + 1)
        e.tdone.d[e.tw.d[i]] = 1
    }
}
// Is there code for the function with this name?
fn kv_has_code(e: Eval, name: int) -> bool {
    if name < 0 || name >= e.inst.n { return false }
    if e.inst.d[name] == 0 { return false }
    return e.g.s.ist.state.d[e.inst.d[name] - 1] == 2
}

// The tables as data of the evaluation. They grow: a later computation may call other functions through them, so they are data that may change
fn kv_tables_data(mut f: Front, mut e: Eval) {
    for t in irange(0, e.g.s.ext.tabs.name.n) {
        let n = e.g.s.ext.tabs.count.d[t]
        if t == e.tabs.n {
            while e.g.m.bytes.n % 8 != 0 { put(e.g.m.bytes, 0) }
            let start = e.g.m.bytes.n
            put_u64(e.g.m.bytes, row_of_size(f, e.g, e.g.s.ext.tabs.ty.d[t]))
            for i in irange(1, DT_CODE() / 8 + n) { put_u64(e.g.m.bytes, 0) }
            ints_push(e.tabs, e.g.m.dat.name.n)
            dat_add(e.g.m, e.g.s.ext.tabs.name.d[t], 8, start, DT_CODE() + 8 * n, 1)
        }
        let r = e.tabs.d[t]
        let first = e.g.m.pool.n
        if kv_has_code(e, e.g.s.ext.tabs.near.d[t]) { kv_table_link(e, DT_COPY(), e.g.s.ext.tabs.near.d[t]) }
        if kv_has_code(e, e.g.s.ext.tabs.deep.d[t]) { kv_table_link(e, DT_DEEP(), e.g.s.ext.tabs.deep.d[t]) }
        for j in irange(0, n) {
            let x = e.g.s.ext.tabs.code.d[e.g.s.ext.tabs.from.d[t] + j]
            if kv_has_code(e, x) { kv_table_link(e, DT_CODE() + 8 * j, x) }
        }
        let many = (e.g.m.pool.n - first) / 2
        // Nothing new: the old list stays
        if many == e.g.m.dat.nrel.d[r] { e.g.m.pool.n = first } else {
            e.g.m.dat.rel.d[r] = first
            e.g.m.dat.nrel.d[r] = many
        }
    }
}
fn kv_table_link(mut e: Eval, at: int, name: int) {
    ints_push(e.g.m.pool, at)
    ints_push(e.g.m.pool, name)
}

// A dyn value: the address of its table at p goes to offset `off` of the object, that of its data at q to off2
fn kv_play_dyn(mut f: Front, mut e: Eval, p: int, q: int, off: int, off2: int) {
    let t = kv_table_at(e, kv_word(e, p, 8))
    if t < 0 { if e.c.bad == 0 { e.c.bad = 1 } ; return }
    let to = kv_table(f, e, t)
    if to < 0 { e.c.bad = 4 ; return }
    ints_push(e.c.rel, off)
    ints_push(e.c.rel, to)
    let data = kv_word(e, q, 8)
    if data == 0 { return }
    let o = kv_object(f, e, e.g.s.ext.tabs.ty.d[t], 1, data, kv_below(e))
    ints_push(e.c.rel, off2)
    ints_push(e.c.rel, o)
}
