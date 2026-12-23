// ARM64 back end: every function of a module with a body becomes machine code.
// a64_module(m, o) is all that others need.

fn a64_new(mut m: Ir) -> A64 {
    let trap = name_of_str(m.names, "rt_trapped")
    let move = name_of_str(m.names, "memmove")
    let set = name_of_str(m.names, "memset")
    mut c = A64 {
        s: mi_new(1024), p: mi_new(1024),
        sp: Spans { at: ints_new(64), n: ints_new(64), block: ints_new(64), cnt: 0, full: 0 },
        fl: Flags { on: 0, w: 0, n: 0, m: 0 },
        t: Vregs { kind: ints_new(64), own: ints_new(64) },
        k: mir_consts_new(),
        l: Moves { dst: ints_new(64), src: ints_new(64), ty: ints_new(64) },
        c: Calls { list: ints_new(16), count: ints_new(16), clob: ints_new(16), name: ints_new(16), area: ints_new(16) },
        q: Checks { site: ints_new(16), lside: ints_new(16), lform: ints_new(16), lval: ints_new(16), rside: ints_new(16), rform: ints_new(16), rval: ints_new(16), undo: ints_new(16) },
        z: Slots { size: ints_new(16), align: ints_new(16), off: ints_new(16) },
        b: mb_new(),
        h: Phis { v: ints_new(64), reg: ints_new(64), at: ints_new(64), arg: ints_new(64) },
        v: MirVals { vr: i64_buf(m.ins.n), uses: i64_buf(m.ins.n), addrs: i64_buf(m.ins.n), flat: i64_buf(m.ins.n), form: i64_buf(m.ins.n), mate: i64_buf(m.ins.n), next: i64_buf(m.ins.n) },
        g: cfg_new(),
        at: Place { slot: 0, n: 0, m: 0, off: 0, ext: 0, scaled: 0 },
        fo: Fold { form: 0, val: 0, how: 0, count: 0, src: 0, lsb: 0, width: 0, to: 0 },
        cm: Cmp { a: 0, b: 0, sf: 0, cc: 0, konst: 0, imm: 0, orig: 0, fp: 0, flip: 0, via: 0 },
        te: Test { w: 0, f: 0, d: 0, n: 0, m: 0 },
        mg: Magic { mul: 0, shift: 0, more: 0 },
        tab: neon_table(),
        work: ints_new(1024), sink: ints_new(16), near: ints_new(128), ploc: ints_new(16),
        sel: Sel { fun: 0, cur: 0, val: 0, home: 0, lo: 0, term: 0, check: 0, calls: 0, nm_trap: trap, nm_move: move, nm_set: set, clob: ints_new(64), here: ints_new(64), linux: false },
        frame: frame_new(), ra: ra_new(), out: out_new(),
        lv: Live { lin: ints_new(64), lout: ints_new(64), lref: ints_new(64), mark: ints_new(64), held: 0 - 1, phiat: ints_new(64), argat: ints_new(64) },
        bo: Bounds { next: ints_new(64), dst: ints_new(64), src: ints_new(64), ty: ints_new(64), start: ints_new(64), ends: ints_new(64), early: ints_new(64) },
        pa: moves_new(), lay: lay_new()
    }
    ints_fill(c.sel.clob, m.fun.n, 0)
    ints_fill(c.sel.here, m.names.start.n, 0)
    mut i = 0
    while i < m.fun.n {
        if m.fun.first[i] >= 0 { c.sel.here.d[m.fun.name[i]] = 1 }
        i += 1
    }
    i = 0
    while i < m.dat.name.n {
        c.sel.here.d[m.dat.name.d[i]] = 1
        i += 1
    }
    return c
}

// Functions with bodies, called ones before their callers: then a call knows which
// registers it really changes
fn call_order(m: Ir) -> Ints {
    mut at = ints_new(m.fun.n + 1)      // by function: its first row in callee
    mut callee = ints_new(256)
    mut f = 0
    while f < m.fun.n {
        ints_push(at, callee.n)
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                if m.ins.op[v] == O_CALL() {
                    let to = fun_find(m, m.ins.x[v])
                    if to >= 0 { ints_push(callee, to) }
                }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
        f += 1
    }
    ints_push(at, callee.n)
    mut order = ints_new(m.fun.n + 1)
    mut state = ints_new(m.fun.n + 1)   // next row to visit + 1, 0 = not seen
    ints_fill(state, m.fun.n, 0)
    mut stack = ints_new(64)
    f = 0
    while f < m.fun.n {
        if state.d[f] == 0 {
            state.d[f] = at.d[f] + 1
            ints_push(stack, f)
        }
        while stack.n > 0 {
            let u = stack.d[stack.n - 1]
            let row = state.d[u] - 1
            if row < at.d[u + 1] {
                state.d[u] = row + 2
                let to = callee.d[row]
                if state.d[to] == 0 {
                    state.d[to] = at.d[to] + 1
                    ints_push(stack, to)
                }
            } else {
                ints_pop(stack)
                if m.fun.first[u] >= 0 { ints_push(order, u) }
            }
        }
        f += 1
    }
    return order
}

fn a64_module(mut m: Ir, mut o: Obj) {
    a64_prepare(m)
    mut c = a64_new(m)
    c.sel.linux = o.linux
    let order = call_order(m)
    mut i = 0
    while i < order.n {
        let f = order.d[i]
        c.frame.width.n = 0
        c.frame.off.n = 0
        sl_function(c, m, f)
        ra_function(c)
        out_function(c, m, o, f)
        i += 1
    }
    obj_data(o, m)
}
