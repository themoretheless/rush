// A private List<int> can be filled once or by pushes and read in tasks.
// When all writes fit in a word, keep the words together at the front
// of the very same buffer. Its capacity, allocation and checked index
// operations do not change. grow still copies the old number of bytes,
// which includes the entire prefix and possibly unused bytes after it.
//
// Run after inlining, before the final passes over loops. The only other
// reader may be a task with one private environment and one launch site.
// Check the whole use graph of the pointers and the captured field
// before changing either function.

fn cp_cell(m: Ir, v: int) -> bool {
    return m.ins.x[v] == 0 && m.ins.b[v] >= 0 && (m.ins.k[v] & 255) == M_I64() + (3 << 4)
}

// A par loop adds the start of the assigned part to the pointer before
// indexing it. Only a separate, single-use shift may change along with it.
fn cp_part(m: Ir, mut o: Opt, f: int, ptr: int) -> int {
    let bad = 0 - 1
    let from = param_row(m, f, 1)
    if from < 0 { return bad }
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_ADD() && m.ins.a[v] == ptr {
                let step = m.ins.b[v]
                if !one_use(o, v) || !one_use(o, step) || !is_opc(m, step, O_SHL()) { return bad }
                if m.ins.a[step] != from || right_num(m, step) != 3 { return bad }
                ints_push(o.work, step)
                return v
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    return bad
}

// All uses of the environment are whole, separate fields. Exactly one
// is the pointer. Neither the record nor the pointer may go elsewhere.
fn cp_reader(m: Ir, mut o: Opt, addr: int, off: int, params: int) -> int {
    let bad = 0 - 1
    if m.ins.op[addr] != O_ADDR() || !one_use(o, addr) || !lp_has(m.spawns, m.ins.x[addr]) { return bad }
    let f = fun_find(m, m.ins.x[addr])
    if f < 0 || m.fun.first[f] < 0 || (m.fun.attr[f] & A_EXPORT()) != 0 || !cp_unique(m, addr) { return bad }
    if m.fun.nparams[f] != params || m.fun.nrets[f] != 0 { return bad }
    let arg = param_row(m, f, 0)
    if arg < 0 { return bad }
    mut ptr = bad
    mut left = o.uses.d[arg]
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if rc_field(m, v, O_LOAD(), arg, m.ins.x[v]) && (m.ins.x[v] & 7) == 0 {
                left -= 1
                if m.ins.x[v] == off {
                    if ptr >= 0 { return bad }
                    ptr = v
                }
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    if left != 0 || ptr < 0 || !one_use(o, ptr) { return bad }
    if params == 3 {
        ptr = cp_part(m, o, f, ptr)
        if ptr < 0 { return bad }
    }
    b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_LOAD() && m.ins.a[v] == ptr && cp_cell(m, v) && (m.ins.k[v] & MF_RO()) != 0 { return v }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    return bad
}

// The same source body may have been inlined at several sites with
// different arguments. A single address in the parent is not sufficient.
fn cp_unique(m: Ir, address: int) -> bool {
    let name = m.ins.x[address]
    for i in irange(0, m.dat.name.n) {
        for j in irange(0, m.dat.nrel.d[i]) { if m.pool.d[m.dat.rel.d[i] + 2 * j + 1] == name { return false } }
    }
    for i in irange(0, m.fun.n) {
        mut b = m.fun.first[i]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                let op = m.ins.op[v]
                if v != address && (op == O_ADDR() || op == O_CALL() || op == O_CALLX()) && m.ins.x[v] == name { return false }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
    return true
}

// A par loop fills a stack slot in the block of the call. Check every
// store, including fields written before the pointer, and the sole call.
fn cp_regions(m: Ir, mut o: Opt, store: int, env: int) -> int {
    let bad = 0 - 1
    mut left = o.uses.d[env]
    mut fields = 0
    mut v = m.blk.first[m.ins.blk[store]]
    while v >= 0 {
        if rc_field(m, v, O_STORE(), env, m.ins.x[v]) {
            let off = m.ins.x[v]
            if off < 0 || off >= 512 || off + 8 > m.ins.x[env] || (off & 7) != 0 { return bad }
            let bit = 1 << (off >> 3)
            if (fields & bit) != 0 { return bad }
            fields = bor(fields, bit)
            left -= 1
        } else if m.ins.op[v] == O_CALLX() && m.ins.b[v] == 7 && use_at(m, v, 1) == env {
            if left != 1 || !name_is(m.names, m.ins.x[v], "rt_par_regions") { return bad }
            return cp_reader(m, o, use_at(m, v, 0), m.ins.x[store], 3)
        }
        v = m.ins.nx[v]
    }
    return bad
}

// task_start puts the ordered fields into the first allocation of
// rt_task_new, followed immediately by task.fn, task.env and rt_spawn.
fn cp_capture(m: Ir, mut o: Opt, store: int) -> int {
    let bad = 0 - 1
    let env = m.ins.a[store]
    if m.ins.op[env] == O_SLOT() { return cp_regions(m, o, store, env) }
    let off = m.ins.x[store]
    if off < 8 || off % 8 != 0 || !is_fresh(m, env) { return bad }
    let a = use_at(m, env, 0)
    let d = use_at(m, env, 1)
    let more = if rc_more(m, a) { a } else { d }
    let free = if more == a { d } else { a }
    if !rc_more(m, more) || !one_use(o, more) { return bad }
    let task = use_at(m, more, 0)
    if m.ins.op[task] != O_CALLX() || !name_is(m.names, m.ins.x[task], "rt_task_new") { return bad }
    if !rc_field(m, free, O_LOAD(), task, 0) || o.uses.d[free] != 2 { return bad }

    mut v = store
    mut pos = off
    while pos > 0 {
        v = m.ins.pv[v]
        pos -= 8
        if !rc_field(m, v, O_STORE(), env, pos) { return bad }
    }
    while rc_field(m, v, O_STORE(), env, pos) { pos += 8 ; v = m.ins.nx[v] }
    if o.uses.d[env] != pos / 8 + 1 || !rc_field(m, v, O_STORE(), task, 56) { return bad }
    let addr = m.ins.c[v]
    let send = m.ins.nx[v]
    if !rc_field(m, send, O_STORE(), task, 64) || m.ins.c[send] != env { return bad }
    let run = m.ins.nx[send]
    if m.ins.op[run] != O_CALLX() || !name_is(m.names, m.ins.x[run], "rt_spawn") || m.ins.b[run] != 1 || use_at(m, run, 0) != task { return bad }

    return cp_reader(m, o, addr, off, 1)
}

// The phi in the header holds the empty pointer or the one from the
// preceding iteration. The second phi chooses it or a fresh allocation.
fn cp_other(m: Ir, p: int, arg: int) -> int {
    if lp_is_phi(m, p) && m.ins.b[p] == 2 {
        for i in irange(0, 2) { if use_at(m, p, i) == arg { return use_at(m, p, 1 - i) } }
    }
    return 0 - 1
}

fn cp_word(m: Ir, x: int) -> bool {
    if m.ins.ty[x] != T_I64() { return false }
    if is_constant(m, x) { return m.ins.x[x] >= 0 && m.ins.x[x] <= 4294967295 }
    if m.ins.op[x] == O_ZEXT() { return true }
    if is_opc(m, x, O_SHR()) { return (right_num(m, x) & 63) >= 32 }
    return is_opc(m, x, O_AND()) && right_num(m, x) >= 0 && right_num(m, x) <= 4294967295
}

// All addresses must be accounted for. The allocation and its length
// stay as they were, including on the slow path through grow.
fn cp_access(mut m: Ir, mut o: Opt, ptr: int, next: int, uses: int) {
    let parent = m.blk.fun[m.ins.blk[ptr]]
    mut b = m.fun.first[parent]
    mut left = uses
    mut send = 0 - 1
    mut writes = 0
    o.work.n = 0
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_STORE() && (m.ins.a[v] == ptr || m.ins.a[v] == next) {
                if !cp_cell(m, v) || !cp_word(m, m.ins.c[v]) { return }
                writes += 1
                ints_push(o.work, v)
                left -= 1
            } else if op == O_STORE() && m.ins.c[v] == ptr {
                if send >= 0 || m.ins.b[v] >= 0 || lp_mem_fmt(m, v) != M_I64() { return }
                send = v
                left -= 1
            } else if op == O_EXTENT() && m.ins.a[v] == ptr && m.ins.x[v] == 8 {
                ints_push(o.work, v)
                left -= 1
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    if left != 0 || send < 0 || writes == 0 { return }
    let read = cp_capture(m, o, send)
    if read < 0 { return }
    ints_push(o.work, read)
    for i in irange(0, o.work.n) {
        let v = o.work.d[i]
        if m.ins.op[v] == O_EXTENT() { m.ins.x[v] = 4 }
        else if m.ins.op[v] == O_SHL() {
            m.pos = m.ins.pos[v]
            let shift = put_number(m, v, T_I64(), 2)
            m.ins.b[v] = shift
        } else { m.ins.k[v] = (m.ins.k[v] & (0 - 256)) + M_U32() + (2 << 4) }
    }
    o.changed += 1
    if o.check != 0 { pass_check(m, o, parent) ; pass_check(m, o, m.blk.fun[m.ins.blk[read]]) }
}

fn cp_try(mut m: Ir, mut o: Opt, ptr: int, next: int) {
    // Besides the two phis, grow is the only allowed use as an argument.
    let empty = cp_other(m, ptr, next)
    let grow = cp_other(m, next, ptr)
    if empty < 0 || grow < 0 || !lp_const_is(m, empty, 16) || m.ins.blk[ptr] < 0 { return }
    let gf = called_fun(m, grow)
    if gf < 0 || gf >= m.grows.n || m.grows.d[gf] != 8 { return }
    let proj = m.ins.nx[grow]
    if o.uses.d[grow] != 2 || proj < 0 || m.ins.op[proj] != O_PROJ() || m.ins.a[proj] != grow { return }
    if m.ins.b[grow] < 5 || use_at(m, grow, m.ins.b[grow] - 4) != ptr { return }
    cp_access(m, o, ptr, next, o.uses.d[ptr] + o.uses.d[next] - 3)
}

// When allocating a list of known length, a specialised grow takes the
// region and length only. It must return a fresh pointer with no other
// use in grow, in particular no copy from a previous list.
fn cp_fresh(m: Ir, o: Opt, call: int) -> bool {
    let f = called_fun(m, call)
    if f < 0 || f >= m.grows.n || m.grows.d[f] != 8 { return false }
    if !one_use(o, call) || m.fun.nparams[f] != 2 || m.fun.nrets[f] != 1 { return false }
    mut seen = false
    mut b = m.fun.first[f]
    while b >= 0 {
        let v = m.blk.last[b]
        if m.ins.op[v] == O_RET() {
            let ptr = use_at(m, v, 0)
            if seen || !is_fresh(m, ptr) || !one_use(o, ptr) { return false }
            seen = true
        }
        b = m.blk.nx[b]
    }
    return seen
}

fn cp_fills(mut m: Ir, mut o: Opt) {
    for f in irange(0, m.fun.n) {
        if m.bad != 0 { return }
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 && lp_is_phi(m, v) {
                if m.ins.b[v] == 2 && o.uses.d[v] >= 2 {
                    let a = use_at(m, v, 0)
                    let d = use_at(m, v, 1)
                    if (lp_const_is(m, a, 16) && cp_fresh(m, o, d)) || (lp_const_is(m, d, 16) && cp_fresh(m, o, a)) {
                        cp_access(m, o, v, 0 - 1, o.uses.d[v])
                    }
                }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
}

fn compact_captures(mut m: Ir, mut o: Opt) {
    if m.bad != 0 || m.ops.flags[O_NO_RECORDS()] != 0 { return }
    o.last = P_COMPACT()
    o.left -= 1
    count_all(m, o)
    cp_fills(m, o)
    mut i = 0
    while i < m.pushes.n && m.bad == 0 {
        cp_try(m, o, m.pushes.d[i], m.pushes.d[i + 1])
        i += 2
    }
}

// A function containing the fill can itself disappear into its caller.
// Carry only pairs whose phis were both copied in this expansion.
fn cp_clones(mut m: Ir, o: Opt, g: int, from: int) {
    for i in irange(0, m.pushes.n / 2) {
        let p = m.pushes.d[2 * i]
        let q = m.pushes.d[2 * i + 1]
        if p >= from || q >= from || m.ins.blk[p] < 0 || m.ins.blk[q] < 0 { continue }
        if m.blk.fun[m.ins.blk[p]] != g || m.blk.fun[m.ins.blk[q]] != g { continue }
        let a = o.fl.map.d[p]
        let b = o.fl.map.d[q]
        if a >= from && b >= from && a < m.ins.n && b < m.ins.n && lp_is_phi(m, a) && lp_is_phi(m, b) {
            ints_push(m.pushes, a)
            ints_push(m.pushes, b)
        }
    }
}
