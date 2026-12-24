// x86-64 back end: every function of a module with a body becomes machine code.
// x64_module(m, o) is all that others need.

fn x64_new(mut m: Ir) -> X64 {
    let trap = name_of_str(m.names, "rt_trapped")
    let move = name_of_str(m.names, "memmove")
    let set = name_of_str(m.names, "memset")
    mut c = X64 {
        s: xi_new(1024), p: xi_new(1024),
        sp: Spans { at: ints_new(64), n: ints_new(64), block: ints_new(64), cnt: 0, full: 0 },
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
        at: XAt { space: 0, base: 0, index: 0, scale: 0, off: 0, ref: 0 },
        ar: XArg { mem: 0, reg: 0 },
        cm: XCmp { a: 0, b: 0, sf: 0, cc: 0, konst: 0, imm: 0, orig: 0, fp: 0, flip: 0, via: 0 },
        mg: Magic { mul: 0, shift: 0, more: 0 },
        lit: ints_new(64), work: ints_new(1024), sink: ints_new(16), near: ints_new(128), ploc: ints_new(16), chain: ints_new(64), hold: ints_new(256),
        sel: XSel { fun: 0, cur: 0, val: 0, home: 0, lo: 0, term: 0, calls: 0, nm_trap: trap, nm_move: move, nm_set: set, last: 0, qc: 0, wide: 0, clob: ints_new(64), here: ints_new(64), y: xpair_new() },
        frame: xframe_new(), ra: ra_new(), out: xout_new(),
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

fn x64_module(mut m: Ir, mut o: Obj) {
    mut c = x64_new(m)
    c.frame.below = b2i(!o.windows)
    let order = call_order(m)
    mut i = 0
    while i < order.n {
        let f = order.d[i]
        c.frame.width.n = 0
        c.frame.off.n = 0
        xl_function(c, m, f)
        xpair_function(c, m)
        xra_function(c)
        xout_function(c, m, o, f)
        i += 1
    }
    obj_data(o, m)
}
