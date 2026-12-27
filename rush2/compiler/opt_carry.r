// Fields that travel with the calls: the position of a parser, the state of a scanner
//
//     fn value(s: address) { .. at = s.at ; .. s.at = at ; value(s) ; at = s.at .. }
//
// Functions that hand one record on to each other keep its fields in memory. A number that every one of them reads, changes and leaves for
// the next one waits for its own store again and again. Here such a field becomes a parameter and a result:
//
//     fn value(s: address, at) -> at { .. at = value(s, at) .. }
//
// Every function gets a slot for the field, which the passes behind this one turn into values. The function that owns the record reads
// the field in front of a call and writes it back behind it, so for it nothing changes.
//
// This is right only when nobody else can reach the field. The record has to be a slot whose address goes nowhere but into accesses and
// into parameters of the same kind, and no call may get it twice. What belongs together by calls is one group; one address that
// escapes spoils all of it. Only x86-64, where it was measured (docs/x64.md).

fn TV_CELLS() -> int { return 48 }      // different fields of a group that are looked at
fn TV_MOST() -> int { return 2 }        // fields that travel for one parameter
fn TV_PARAMS() -> int { return 6 }      // what fits into registers
fn TV_RESULTS() -> int { return 5 }

// A node is a parameter or a slot. first: function to the node of its parameter 0; row: node to its instruction, -1 = the parameter is not read;
// of: value to its node + 1; up: node to another one of its group; bad: group; in, off: fields: group, offset; touch, write, real: node to
// the fields it (or who gets it from there) reads or writes, writes, reads for more than to change them; cell: two for each node: slots of the fields in the function
struct Carry { first: Ints, row: Ints, fun: Ints, of: Ints, up: Ints, bad: Ints, group: Ints, off: Ints, spoilt: Ints, touch: Ints, write: Ints, real: Ints, pick: Ints, cell: Ints }

fn tv_new() -> Carry {
    return Carry { first: ints_new(64), row: ints_new(256), fun: ints_new(256), of: ints_new(4096), up: ints_new(256), bad: ints_new(256), group: ints_new(64), off: ints_new(64), spoilt: ints_new(64), touch: ints_new(256), write: ints_new(256), real: ints_new(256), pick: ints_new(256), cell: ints_new(512) }
}

fn tv_top(c: Carry, n: int) -> int {
    mut x = n
    while c.up.d[x] != x { x = c.up.d[x] }
    return x
}

fn tv_node(mut c: Carry, f: int, row: int) -> int {
    let n = c.up.n
    ints_push(c.up, n)
    ints_push(c.row, row)
    ints_push(c.fun, f)
    ints_push(c.bad, 0)
    if row >= 0 { c.of.d[row] = n + 1 }
    return n
}

// Parameters of private functions and slots
fn tv_nodes(mut m: Ir, o: Opt, mut c: Carry) {
    ints_fill(c.of, m.ins.n, 0)
    for f in irange(0, m.fun.n) {
        ints_push(c.first, 0 - 1)
        if m.fun.first[f] < 0 { continue }
        if is_private(m, o, f) {
            c.first.d[f] = c.up.n
            for i in irange(0, m.fun.nparams[f]) { tv_node(c, f, param_row(m, f, i)) }
        }
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                if m.ins.op[v] == O_SLOT() { tv_node(c, f, v) }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
}

fn tv_at(m: Ir, c: Carry, v: int) -> int { return if v < 0 { 0 - 1 } else { c.of.d[live(m, v)] - 1 } }
fn tv_spoil(m: Ir, mut c: Carry, v: int) {
    let n = tv_at(m, c, v)
    if n >= 0 { c.bad.d[tv_top(c, n)] = 1 }
}
fn tv_is_param(m: Ir, c: Carry, n: int) -> bool {
    let row = c.row.d[n]
    return row < 0 || m.ins.op[max2(row, 0)] == O_PARAM()
}

// Who gets an address from whom, and what lets one escape
fn tv_uses(m: Ir, mut c: Carry, v: int) {
    let op = m.ins.op[v]
    if is_access(op) {
        let n = tv_at(m, c, m.ins.a[v])
        if n >= 0 && m.ins.b[v] >= 0 && tv_is_param(m, c, n) { tv_spoil(m, c, m.ins.a[v]) }
        tv_spoil(m, c, m.ins.b[v])
        if op == O_STORE() { tv_spoil(m, c, m.ins.c[v]) }
        return
    }
    let g = called_fun(m, v)
    let known = g >= 0 && c.first.d[max2(g, 0)] >= 0
    let count = n_uses(m, v)
    for i in irange(0, count) {
        let n = tv_at(m, c, use_at(m, v, i))
        if !known {
            if n >= 0 { c.bad.d[tv_top(c, n)] = 1 }
            continue
        }
        if i >= m.fun.nparams[g] {
            if n >= 0 { c.bad.d[tv_top(c, n)] = 1 }
            continue
        }
        let to = c.first.d[g] + i
        if n < 0 {
            c.bad.d[tv_top(c, to)] = 1
            continue
        }
        for j in irange(0, i) { if tv_at(m, c, use_at(m, v, j)) == n { c.bad.d[tv_top(c, n)] = 1 } }
        let x = tv_top(c, n)
        let y = tv_top(c, to)
        if x != y {
            c.up.d[y] = x
            c.bad.d[x] = bor(c.bad.d[x], c.bad.d[y])
        }
    }
}

// The field of a group at an offset, a new one if there is room, else -1
fn tv_field(mut c: Carry, group: int, off: int, make: bool) -> int {
    mut own = 0
    for i in irange(0, c.group.n) {
        if c.group.d[i] == group {
            if c.off.d[i] == off { return i }
            own += 1
        }
    }
    if !make || own >= TV_CELLS() || c.group.n >= 4096 { return 0 - 1 }
    ints_push(c.group, group)
    ints_push(c.off, off)
    ints_push(c.spoilt, 0)
    return c.group.n - 1
}

// The bit of a field in the masks of its group
fn tv_bit(c: Carry, i: int) -> int {
    mut n = 0
    for j in irange(0, i) { if c.group.d[j] == c.group.d[i] { n += 1 } }
    return 1 << n
}

fn tv_is_whole(m: Ir, v: int) -> bool {
    let ty = if m.ins.op[v] == O_STORE() { m.ins.ty[m.ins.c[v]] } else { m.ins.ty[v] }
    return ty == T_I64() && gv_size(m, v) == 8
}

// Is the load only there for a sum that goes back to the same place? Nothing waits for such a field
fn tv_is_count(m: Ir, o: Opt, v: int) -> bool {
    if o.uses.d[v] != 1 { return false }
    mut w = m.ins.nx[v]
    mut sum = 0 - 1
    while w >= 0 {
        if sum < 0 {
            for i in irange(0, n_uses(m, w)) { if use_at(m, w, i) == v { sum = w } }
            if sum >= 0 { if o.uses.d[sum] != 1 { return false } }
        } else if m.ins.op[w] == O_STORE() {
            if m.ins.c[w] == sum { return m.ins.a[w] == m.ins.a[v] && m.ins.b[w] < 0 && m.ins.x[w] == m.ins.x[v] }
        }
        w = m.ins.nx[w]
    }
    return false
}

// All instructions of the module; turn 0: addresses, 1: fields
fn tv_walk(m: Ir, o: Opt, mut c: Carry, turn: int) {
    for f in irange(0, m.fun.n) {
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                if turn == 0 { tv_uses(m, c, v) } else if is_access(m.ins.op[v]) { tv_access(m, o, c, v) }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
}

fn tv_access(m: Ir, o: Opt, mut c: Carry, v: int) {
    let n = tv_at(m, c, m.ins.a[v])
    if n < 0 { return }
    let g = tv_top(c, n)
    if c.bad.d[g] != 0 || !tv_is_param(m, c, n) { return }
    let off = m.ins.x[v]
    if !tv_is_whole(m, v) {
        // Everything it covers stays in memory
        for k in irange(off - 7, off + gv_size(m, v)) {
            let i = tv_field(c, g, k, true)
            if i >= 0 { c.spoilt.d[i] = 1 } else { c.bad.d[g] = 1 }
        }
        return
    }
    let i = tv_field(c, g, off, true)
    if i < 0 { c.bad.d[g] = 1 ; return }
    for k in irange(off - 7, off + 8) {
        let j = if k == off { 0 - 1 } else { tv_field(c, g, k, false) }
        if j >= 0 {
            c.spoilt.d[i] = 1
            c.spoilt.d[j] = 1
        }
    }
    let bit = tv_bit(c, i)
    c.touch.d[n] = bor(c.touch.d[n], bit)
    if m.ins.op[v] == O_STORE() { c.write.d[n] = bor(c.write.d[n], bit) } else if !tv_is_count(m, o, v) { c.real.d[n] = bor(c.real.d[n], bit) }
}

// Does something in front of the call write these 8 bytes of the slot? What was never written must not become an argument
fn tv_is_set(m: Ir, o: Opt, slot: int, off: int, call: int) -> bool {
    let to = m.ins.blk[call]
    mut b = m.fun.first[m.blk.fun[to]]
    while b >= 0 {
        if b == to || dominates(o.g, b, to) {
            mut v = m.blk.first[b]
            while v >= 0 && v != call {
                if m.ins.op[v] == O_STORE() { if m.ins.a[v] == slot && m.ins.b[v] < 0 && m.ins.x[v] <= off && m.ins.x[v] + gv_size(m, v) >= off + 8 { return true } }
                v = m.ins.nx[v]
            }
        }
        b = m.blk.nx[b]
    }
    return false
}

// What a function gets for its callees: the masks travel up the calls
fn tv_spread(m: Ir, o: Opt, mut c: Carry) {
    mut again = true
    while again {
        again = false
        for e in irange(0, o.cg.site.n) {
            let v = o.cg.site.d[e]
            let g = o.cg.who.d[e]
            if c.first.d[g] < 0 { continue }
            for i in irange(0, m.fun.nparams[g]) {
                let n = tv_at(m, c, use_at(m, v, i))
                if n < 0 { continue }
                let to = c.first.d[g] + i
                let t = bor(c.touch.d[n], c.touch.d[to])
                let w = bor(c.write.d[n], c.write.d[to])
                if t != c.touch.d[n] || w != c.write.d[n] {
                    c.touch.d[n] = t
                    c.write.d[n] = w
                    again = true
                }
            }
        }
    }
}

// The fields that pay: one function reads the field, hands the record on and gets the field back changed
fn tv_choose(mut m: Ir, mut o: Opt, mut c: Carry) -> bool {
    mut any = false
    for e in irange(0, o.cg.site.n) {
        let v = o.cg.site.d[e]
        let g = o.cg.who.d[e]
        if c.first.d[g] < 0 { continue }
        for i in irange(0, m.fun.nparams[g]) {
            let n = tv_at(m, c, use_at(m, v, i))
            if n < 0 { continue }
            if c.bad.d[tv_top(c, n)] != 0 || !tv_is_param(m, c, n) { continue }
            let to = c.first.d[g] + i
            c.pick.d[tv_top(c, n)] = bor(c.pick.d[tv_top(c, n)], c.real.d[n] & c.write.d[to])
        }
    }
    for i in irange(0, c.group.n) {
        let g = c.group.d[i]
        let bit = tv_bit(c, i)
        if (c.pick.d[g] & bit) == 0 { continue }
        mut before = 0
        for j in irange(0, i) { if c.group.d[j] == g && (c.pick.d[g] & tv_bit(c, j)) != 0 { before += 1 } }
        if c.spoilt.d[i] != 0 || before >= TV_MOST() { c.pick.d[g] -= bit }
    }
    // Records whose field has no value yet in front of a call
    mut graph = 0 - 1
    for e in irange(0, o.cg.site.n) {
        let v = o.cg.site.d[e]
        let g = o.cg.who.d[e]
        if c.first.d[g] < 0 { continue }
        for i in irange(0, m.fun.nparams[g]) {
            let n = tv_at(m, c, use_at(m, v, i))
            if n < 0 { continue }
            if tv_is_param(m, c, n) { continue }
            let top = tv_top(c, n)
            if c.bad.d[top] != 0 || c.pick.d[top] == 0 { continue }
            if graph != c.fun.d[n] {
                graph = c.fun.d[n]
                rebuild(m, o, graph)
                o.fresh = 0
            }
            for j in irange(0, c.group.n) {
                let bit = if c.group.d[j] == top { tv_bit(c, j) } else { 0 }
                if (c.pick.d[top] & c.touch.d[c.first.d[g] + i] & bit) != 0 { if !tv_is_set(m, o, c.row.d[n], c.off.d[j], v) { c.pick.d[top] -= bit } }
            }
        }
    }
    // Everything has to stay in registers
    for f in irange(0, m.fun.n) {
        if c.first.d[f] < 0 { continue }
        mut np = m.fun.nparams[f]
        mut nr = m.fun.nrets[f]
        for i in irange(0, m.fun.nparams[f]) {
            let n = c.first.d[f] + i
            let top = tv_top(c, n)
            if c.bad.d[top] != 0 { continue }
            np += popcnt64(c.pick.d[top] & c.touch.d[n])
            nr += popcnt64(c.pick.d[top] & c.write.d[n])
        }
        if np > TV_PARAMS() || nr > TV_RESULTS() {
            for i in irange(0, m.fun.nparams[f]) { c.pick.d[tv_top(c, c.first.d[f] + i)] = 0 }
        }
    }
    for n in irange(0, c.up.n) { if c.bad.d[tv_top(c, n)] == 0 && c.pick.d[tv_top(c, n)] != 0 { any = true } }
    return any
}

// The fields that node n carries, as numbers in c.group, into o.list; written ones only when `back`
fn tv_list(mut o: Opt, c: Carry, n: int, back: bool) {
    let top = tv_top(c, n)
    o.list.n = 0
    if c.bad.d[top] != 0 || c.pick.d[top] == 0 { return }
    let mask = c.pick.d[top] & (if back { c.write.d[n] } else { c.touch.d[n] })
    for i in irange(0, c.group.n) { if c.group.d[i] == top { if (mask & tv_bit(c, i)) != 0 { ints_push(o.list, i) } } }
}

// The place of field i in the function that has node n: its slot there, or -1 for the record itself
fn tv_cell(c: Carry, n: int, i: int) -> int {
    for k in irange(0, c.cell.n / 3) { if c.cell.d[3 * k] == n && c.cell.d[3 * k + 1] == i { return c.cell.d[3 * k + 2] } }
    return 0 - 1
}

// New parameters stand behind the old ones, each one goes into a slot at once
fn tv_enter(mut m: Ir, mut o: Opt, mut c: Carry, f: int) {
    let entry = m.blk.first[m.fun.first[f]]
    let np = m.fun.nparams[f]
    let nr = m.fun.nrets[f]
    let params = m.pool.n
    for i in irange(0, np) { ints_push(m.pool, m.pool.d[m.fun.params[f] + i]) }
    m.pos = m.ins.pos[entry]
    mut more = 0
    for i in irange(0, np) {
        let n = c.first.d[f] + i
        tv_list(o, c, n, false)
        for j in irange(0, o.list.n) {
            let p = put_in(m, entry, O_PARAM(), T_I64(), 0 - 1, 0 - 1, np + more, 0)
            let s = put_in(m, entry, O_SLOT(), T_I64(), 0 - 1, 0 - 1, 8, 8)
            let w = put_in(m, entry, O_STORE(), 0, s, 0 - 1, 0, M_I64())
            m.ins.c[w] = p
            ints_push(c.cell, n)
            ints_push(c.cell, o.list.d[j])
            ints_push(c.cell, s)
            ints_push(m.pool, T_I64())
            more += 1
        }
    }
    let rets = m.pool.n
    for i in irange(0, nr) { ints_push(m.pool, m.pool.d[m.fun.rets[f] + i]) }
    mut back = 0
    for i in irange(0, np) {
        tv_list(o, c, c.first.d[f] + i, true)
        for j in irange(0, o.list.n) {
            ints_push(m.pool, T_I64())
            back += 1
        }
    }
    m.fun.params[f] = params
    m.fun.nparams[f] = np + more
    m.fun.rets[f] = rets
    m.fun.nrets[f] = nr + back
}

fn tv_return(mut m: Ir, mut o: Opt, c: Carry, f: int, v: int, old: int) {
    m.pos = m.ins.pos[v]
    o.work.n = 0
    for i in irange(0, m.ins.b[v]) { ints_push(o.work, use_at(m, v, i)) }
    for i in irange(0, old) {
        let n = c.first.d[f] + i
        tv_list(o, c, n, true)
        for j in irange(0, o.list.n) { ints_push(o.work, put_in(m, v, O_LOAD(), T_I64(), tv_cell(c, n, o.list.d[j]), 0 - 1, 0, M_I64())) }
    }
    m.ins.a[v] = m.pool.n
    m.ins.b[v] = o.work.n
    for i in irange(0, o.work.n) { ints_push(m.pool, o.work.d[i]) }
}

// old: parameters and results that function g had
fn tv_call(mut m: Ir, mut o: Opt, c: Carry, v: int, g: int, old: int, results: int) {
    m.pos = m.ins.pos[v]
    o.work.n = 0
    for i in irange(0, old) { ints_push(o.work, use_at(m, v, i)) }
    mut last = v
    while m.ins.op[max2(m.ins.nx[last], 0)] == O_PROJ() && m.ins.nx[last] >= 0 { last = m.ins.nx[last] }
    let behind = m.ins.nx[last]
    mut r = results
    for i in irange(0, old) {
        let n = tv_at(m, c, use_at(m, v, i))
        if n < 0 { continue }
        tv_list(o, c, c.first.d[g] + i, false)
        for j in irange(0, o.list.n) {
            let own = tv_cell(c, n, o.list.d[j])
            let at = if own >= 0 { own } else { c.row.d[n] }
            let off = if own >= 0 { 0 } else { c.off.d[o.list.d[j]] }
            ints_push(o.work, put_in(m, v, O_LOAD(), T_I64(), at, 0 - 1, off, M_I64()))
        }
        tv_list(o, c, c.first.d[g] + i, true)
        for j in irange(0, o.list.n) {
            let own = tv_cell(c, n, o.list.d[j])
            let at = if own >= 0 { own } else { c.row.d[n] }
            let off = if own >= 0 { 0 } else { c.off.d[o.list.d[j]] }
            mut x = v
            if r == 0 { m.ins.ty[v] = T_I64() } else {
                x = ins_free(m, O_PROJ(), T_I64(), v, 0 - 1, 0 - 1, r, 0)
                ins_link_after(m, x, last)
                last = x
            }
            let w = put_in(m, behind, O_STORE(), 0, at, 0 - 1, off, M_I64())
            m.ins.c[w] = x
            r += 1
        }
    }
    m.ins.a[v] = m.pool.n
    m.ins.b[v] = o.work.n
    for i in irange(0, o.work.n) { ints_push(m.pool, o.work.d[i]) }
}

fn tv_change(mut m: Ir, mut o: Opt, mut c: Carry) {
    let rows = m.ins.n
    mut params = ints_new(64)
    mut results = ints_new(64)
    for f in irange(0, m.fun.n) {
        ints_push(params, m.fun.nparams[f])
        ints_push(results, m.fun.nrets[f])
        if c.first.d[f] < 0 { continue }
        mut any = false
        for i in irange(0, params.d[f]) {
            tv_list(o, c, c.first.d[f] + i, false)
            if o.list.n > 0 { any = true }
        }
        if any {
            tv_enter(m, o, c, f)
            o.cg.redo.d[f] = 1
        }
    }
    ints_to(c.of, m.ins.n, 0)
    for f in irange(0, m.fun.n) {
        let mine = o.cg.redo.d[f] == 1
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                let next = m.ins.nx[v]
                let op = m.ins.op[v]
                if v < rows {
                    let g = called_fun(m, v)
                    if g >= 0 {
                        if m.fun.nparams[g] != params.d[g] {
                            tv_call(m, o, c, v, g, params.d[g], results.d[g])
                            o.cg.redo.d[f] = 1
                        }
                    } else if mine && op == O_RET() {
                        if m.fun.nrets[f] != results.d[f] { tv_return(m, o, c, f, v, params.d[f]) }
                    } else if mine && is_access(op) {
                        let n = tv_at(m, c, m.ins.a[v])
                        if n >= 0 { tv_move(m, o, c, v, n) }
                    }
                    ints_to(c.of, m.ins.n, 0)
                }
                v = next
            }
            b = m.blk.nx[b]
        }
    }
    // What was promised about loops did not know of the slots
    for f in irange(0, m.fun.n) {
        if o.cg.redo.d[f] == 1 {
            mut b = m.fun.first[f]
            while b >= 0 {
                m.blk.facts[b] = 0
                b = m.blk.nx[b]
            }
        }
    }
    ints_to(o.uses, m.ins.n, 1)
}

// An access to a field that travels goes to its slot
fn tv_move(mut m: Ir, mut o: Opt, c: Carry, v: int, n: int) {
    if !tv_is_param(m, c, n) || !tv_is_whole(m, v) { return }
    tv_list(o, c, n, false)
    for j in irange(0, o.list.n) {
        if c.off.d[o.list.d[j]] == m.ins.x[v] {
            m.ins.a[v] = tv_cell(c, n, o.list.d[j])
            m.ins.x[v] = 0
            m.ins.k[v] = M_I64()
            return
        }
    }
}

// o.cg.redo marks the functions that have to be optimised once more
fn carry(mut m: Ir, mut o: Opt) -> bool {
    if m.ops.flags[O_NO_RECORDS()] == 0 || m.bad != 0 { return false }
    for h in irange(0, m.fun.n) { gather_projs(m, h) }
    cg_build(m, o)
    count_all(m, o)
    ints_fill(o.cg.redo, m.fun.n, 0)
    mut c = tv_new()
    tv_nodes(m, o, c)
    tv_walk(m, o, c, 0)
    ints_fill(c.touch, c.up.n, 0)
    ints_fill(c.write, c.up.n, 0)
    ints_fill(c.real, c.up.n, 0)
    ints_fill(c.pick, c.up.n, 0)
    tv_walk(m, o, c, 1)
    tv_spread(m, o, c)
    if !tv_choose(m, o, c) { return false }
    tv_change(m, o, c)
    o.changed += 1
    return true
}
