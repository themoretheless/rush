// A record whose only use by address is a conditional call to a cold
// function. Give the call its own copy. Then promote can keep the
// caller's fields in registers, including on the path past the call.
// Only private slots and callees that cannot retain or observe the
// address qualify. Do not copy padding or partially initialized fields.

fn cold_access(m: Ir, v: int, slot: int) -> bool {
    let op = m.ins.op[v]
    return (op == O_LOAD() || op == O_STORE()) && m.ins.a[v] == slot && m.ins.b[v] < 0 && (m.ins.k[v] & 15) <= M_I64() && (m.ins.k[v] & 65280) == 0
}

// A group of disjoint stores that runs before the call, even on a
// back edge. Other uses may change the contents in between.
fn cold_init(m: Ir, g: Cfg, call: int, slot: int, mut fields: Ints) -> bool {
    fields.n = 0
    let b = m.ins.blk[call]
    for i in irange(0, g.tree.n) {
        let p = g.tree.d[i]
        if p == b || !dominates(g, p, b) { continue }
        mut v = m.blk.first[p]
        while v >= 0 {
            if m.ins.op[v] == O_STORE() && cold_access(m, v, slot) {
                mut end = 0
                while v >= 0 && m.ins.op[v] == O_STORE() && cold_access(m, v, slot) {
                    let off = m.ins.x[v]
                    if fields.n == 16 || off < end || off > m.ins.x[slot] - gv_size(m, v) { return false }
                    end = off + gv_size(m, v)
                    ints_push(fields, v)
                    v = m.ins.nx[v]
                }
                return fields.n >= 3
            }
            v = m.ins.nx[v]
        }
    }
    return false
}

fn cold_field(m: Ir, fields: Ints, v: int) -> int {
    for k in irange(0, fields.n) {
        let w = fields.d[k]
        if m.ins.x[w] == m.ins.x[v] && gv_size(m, w) == gv_size(m, v) { return k }
    }
    return 0 - 1
}

// Every use must be a fixed field access, except for *one* argument
// of the direct call. Check both bodies, including stores of the address
// itself. Return the bit set of fields the callee can change, or -1.
fn cold_uses(m: Ir, f: int, param: int, slot: int, call: int, fields: Ints) -> int {
    let bad = 0 - 1
    mut written = 0
    mut reads = 0
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if call < 0 && m.ins.op[v] == O_PARAM() && m.ins.x[v] == param && v != slot { return bad }
            for i in irange(0, n_uses(m, v)) {
                let x = use_at(m, v, i)
                if x < 0 || live(m, x) != slot || (v == call && i == param) { continue }
                if i != 0 || !cold_access(m, v, slot) { return bad }
                let index = cold_field(m, fields, v)
                if index < 0 { return bad }
                if m.ins.op[v] == O_STORE() { written = bor(written, 1 << index) } else { reads += 1 }
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    if call >= 0 && reads < 3 { return bad }
    return written
}

fn cold_move(mut m: Ir, at: int, from: int, to: int, field: int) {
    let off = m.ins.x[field]
    let fmt = pm_format(gv_size(m, field))
    let value = put_in(m, at, O_LOAD(), T_I64(), from, 0 - 1, off, fmt)
    let w = put_in(m, at, O_STORE(), T_NONE(), to, 0 - 1, off, fmt)
    m.ins.c[w] = value
}

fn cold_record(mut m: Ir, mut o: Opt, f: int, c: int, call: int, i: int, slot: int) -> bool {
    let p = param_row(m, c, i)
    if p < 0 || !cold_init(m, o.g, call, slot, o.work) { return false }
    if cold_uses(m, f, i, slot, call, o.work) < 0 { return false }
    let written = cold_uses(m, c, i, p, 0 - 1, o.work)
    if written <= 0 { return false }
    m.pos = m.ins.pos[call]
    let copy = put_in(m, slot, O_SLOT(), T_I64(), 0 - 1, 0 - 1, m.ins.x[slot], m.ins.k[slot])
    let after = m.ins.nx[call]
    for j in irange(0, o.work.n) {
        let field = o.work.d[j]
        cold_move(m, call, slot, copy, field)
        if (written & (1 << j)) != 0 { cold_move(m, after, copy, slot, field) }
    }
    set_use(m, call, i, copy)
    return true
}

fn cold_records(mut m: Ir, mut o: Opt, f: int) -> bool {
    mut any = false
    mut left = 8
    for j in irange(0, o.g.order.n) {
        let b = o.g.order.d[j]
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_CALL() && m.ins.ty[v] == T_NONE() {
                let c = called_fun(m, v)
                if c >= 0 && c != f && is_cold(m, c) && m.fun.nrets[c] == 0 && (bor(m.fun.attr[c], m.ins.k[v]) & A_NORET()) == 0 {
                    for i in irange(0, min2(m.ins.b[v], m.fun.nparams[c])) {
                        let slot = use_at(m, v, i)
                        if m.ins.op[slot] != O_SLOT() || m.ins.x[slot] < 3 || m.ins.x[slot] > 128 { continue }
                        if cold_record(m, o, f, c, v, i, slot) { any = true }
                        left -= 1
                        if left == 0 { return any }
                    }
                }
            }
            v = m.ins.nx[v]
        }
    }
    return any
}
