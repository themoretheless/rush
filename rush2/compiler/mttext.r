// Text form of memory traces, for tests: one line for each call of mt.r. Contract: docs/flow.md
//
//     fn 0 main                   an instance; `closed` behind the name: mt_closed
//     param mut owned 3           kind (read, mut), class (plain, view, owned, resource), node
//     result owned 3              further variables: `var local owned 4`; kinds local, temp, static, shared. Numbers count from 0
//     at 0                        block; `edge 0 1`; `enter loop 5` (loop, region, task, lock); `leave`
//     new 2 . own 4               variable, path (`.` the whole, `0.*.1`), flags (names joined by +, or a number), node
//     get 3 . 2 0.* own+each 5    destination, source, flags, node
//     use 3 . 5 ; write 3 0.* 0 5 ; append 3 . 5 ; set 3 . 5 ; drop 3 5 ; finish 3 . 5 ; return 6
//     excl 3 0.* 5                aliases have the numbers x0, x1 … ; `apart x1`
//     call 1 4 own 7 : 3 . own , x0 1 mut , -      callee, result or -, flags, node, arguments
//     end
//     extern 5 name 2             instance without a body, number of parameters; then `fact KIND i p j q flags` or `open i flags 0|1`
//     off 8                       rules that are switched off (tests of the tests)
//     ---                         end of the program

struct MtText { d: Bytes, at: int, line: int, from: int, to: int, bad: int }

fn mtx_word(mut x: MtText) -> bool {
    while x.at < x.d.n && (x.d.d[x.at] == 32 || x.d.d[x.at] == 9) { x.at += 1 }
    x.from = x.at
    while x.at < x.d.n && x.d.d[x.at] > 32 { x.at += 1 }
    x.to = x.at
    return x.to > x.from
}
fn mtx_is(x: MtText, s: str) -> bool {
    if x.to - x.from != len(s) { return false }
    for i in irange(0, len(s)) { if x.d.d[x.from + i] != s[i] { return false } }
    return true
}
// Rest of a line, and the line feed
fn mtx_line(mut x: MtText) {
    while x.at < x.d.n && x.d.d[x.at] != 10 { x.at += 1 }
    x.at += 1
    x.line += 1
}
fn mtx_num(mut x: MtText, a: int, b: int) -> int {
    mut v = 0
    mut i = a
    mut sign = 1
    if i < b && x.d.d[i] == 45 { sign = 0 - 1 ; i += 1 }
    if i >= b { x.bad = x.line }
    while i < b {
        let c = x.d.d[i] - 48
        if c < 0 || c > 9 { x.bad = x.line ; return 0 }
        v = v * 10 + c
        i += 1
    }
    return v * sign
}
fn mtx_int(mut x: MtText) -> int {
    mtx_word(x)
    return mtx_num(x, x.from, x.to)
}

fn mtx_flag(x: MtText) -> int {
    if mtx_is(x, "own") { return MV_OWN() }
    if mtx_is(x, "see") { return MV_SEE() }
    if mtx_is(x, "res") { return MV_RES() }
    if mtx_is(x, "look") { return MF_LOOK() }
    if mtx_is(x, "thru") { return MF_THRU() }
    if mtx_is(x, "each") { return MF_EACH() }
    if mtx_is(x, "out") { return MF_OUT() }
    if mtx_is(x, "addr") { return MF_ADDR() }
    if mtx_is(x, "keep") { return MF_KEEP() }
    if mtx_is(x, "below") { return MF_BELOW() }
    if mtx_is(x, "mut") { return MF_MUT() }
    if mtx_is(x, "part") { return MF_PART() }
    if mtx_is(x, "flat") { return MF_FLAT() }
    if mtx_is(x, "short") { return MF_SHORT() }
    if mtx_is(x, "task") { return MF_TASK() }
    if mtx_is(x, "only") { return MF_ONLY() }
    return 0 - 1
}
fn mtx_flags(mut x: MtText) -> int {
    mtx_word(x)
    if x.d.d[x.from] <= 57 { return mtx_num(x, x.from, x.to) }
    let end = x.to
    mut all = 0
    mut i = x.from
    while i < end {
        mut j = i
        while j < end && x.d.d[j] != 43 { j += 1 }
        x.from = i
        x.to = j
        let one = mtx_flag(x)
        if one < 0 { x.bad = x.line } else { all = bor(all, one) }
        i = j + 1
    }
    return all
}

// A variable, or an exclusive alias
fn mtx_who(mut x: MtText) -> int {
    mtx_word(x)
    if x.d.d[x.from] == 120 { return MT_ALIAS() + mtx_num(x, x.from + 1, x.to) }
    return mtx_num(x, x.from, x.to)
}
fn mtx_path(mut t: Mt, mut x: MtText) -> int {
    mtx_word(x)
    if x.d.d[x.from] == 46 { return 0 }
    let end = x.to
    mut p = 0
    mut i = x.from
    while i < end {
        mut j = i
        while j < end && x.d.d[j] != 46 { j += 1 }
        if x.d.d[i] == 42 { p = mt_elem(t, p) } else if x.d.d[i] == 94 { p = path_step(t.pa, p, PS_BELOW()) } else { p = mt_field(t, p, mtx_num(x, i, j)) }
        i = j + 1
    }
    return p
}
fn mtx_class(mut x: MtText) -> int {
    mtx_word(x)
    if mtx_is(x, "plain") { return MC_PLAIN() }
    if mtx_is(x, "view") { return MC_VIEW() }
    if mtx_is(x, "owned") { return MC_OWNED() }
    if mtx_is(x, "resource") { return MC_RESOURCE() }
    x.bad = x.line
    return 0
}

fn mtx_call(mut t: Mt, mut x: MtText) {
    let c = mt_call(t, mtx_int(x))
    mtx_word(x)
    let res = if x.d.d[x.from] == 45 { 0 - 1 } else { mtx_num(x, x.from, x.to) }
    let fl = mtx_flags(x)
    let node = mtx_int(x)
    mtx_word(x)
    while mtx_word(x) {
        if x.d.d[x.from] == 44 { continue }
        if x.d.d[x.from] == 45 { mt_arg(t, c, 0 - 1, 0, 0) ; continue }
        x.at = x.from
        let v = mtx_who(x)
        let p = mtx_path(t, x)
        mt_arg(t, c, v, p, mtx_flags(x))
    }
    mt_called(t, c, res, fl, node)
}

fn mtx_kind(x: MtText) -> int {
    if mtx_is(x, "local") { return MK_LOCAL() }
    if mtx_is(x, "temp") { return MK_TEMP() }
    if mtx_is(x, "static") { return MK_STATIC() }
    return MK_SHARED()
}
fn mtx_scope(x: MtText) -> int {
    if mtx_is(x, "loop") { return MS_LOOP() }
    if mtx_is(x, "region") { return MS_REGION() }
    if mtx_is(x, "task") { return MS_TASK() }
    return MS_LOCK()
}

// One line inside of an instance
fn mtx_event(mut t: Mt, mut x: MtText) {
    if mtx_is(x, "get") {
        let v = mtx_who(x)
        let p = mtx_path(t, x)
        let w = mtx_who(x)
        let q = mtx_path(t, x)
        let fl = mtx_flags(x)
        mt_get(t, v, p, w, q, fl, mtx_int(x))
        return
    }
    if mtx_is(x, "use") { let a = mtx_who(x) ; let ap = mtx_path(t, x) ; mt_use(t, a, ap, mtx_int(x)) ; return }
    if mtx_is(x, "new") { let b = mtx_who(x) ; let bp = mtx_path(t, x) ; let bf = mtx_flags(x) ; mt_new_as(t, b, bp, bf, mtx_int(x)) ; return }
    if mtx_is(x, "write") { let c = mtx_who(x) ; let cp = mtx_path(t, x) ; let cf = mtx_flags(x) ; mt_write(t, c, cp, cf, mtx_int(x)) ; return }
    if mtx_is(x, "append") { let d = mtx_who(x) ; let dp = mtx_path(t, x) ; mt_append(t, d, dp, mtx_int(x)) ; return }
    if mtx_is(x, "set") { let e = mtx_who(x) ; let ep = mtx_path(t, x) ; mt_set(t, e, ep, mtx_int(x)) ; return }
    if mtx_is(x, "finish") { let g = mtx_who(x) ; let gp = mtx_path(t, x) ; mt_finish(t, g, gp, mtx_int(x)) ; return }
    if mtx_is(x, "excl") { let h = mtx_who(x) ; let hp = mtx_path(t, x) ; mt_excl(t, h, hp, mtx_int(x)) ; return }
    if mtx_is(x, "at") { mt_at(t, mtx_int(x)) ; return }
    if mtx_is(x, "edge") { let from = mtx_int(x) ; mt_edge(t, from, mtx_int(x)) ; return }
    if mtx_is(x, "var") {
        mtx_word(x)
        let k = mtx_kind(x)
        let cl = mtx_class(x)
        mt_var(t, k, cl, mtx_int(x), 0)
        return
    }
    if mtx_is(x, "call") { mtx_call(t, x) ; return }
    if mtx_is(x, "drop") { let i = mtx_who(x) ; mt_drop(t, i, mtx_int(x)) ; return }
    if mtx_is(x, "return") { mt_return(t, mtx_int(x)) ; return }
    if mtx_is(x, "enter") { mtx_word(x) ; let s = mtx_scope(x) ; mt_enter(t, s, mtx_int(x)) ; return }
    if mtx_is(x, "leave") { mt_leave(t) ; return }
    if mtx_is(x, "apart") { mt_apart(t, mtx_who(x), 1) ; return }
    if mtx_is(x, "param") {
        mtx_word(x)
        let is_mut = mtx_is(x, "mut")
        let pc = mtx_class(x)
        mt_param(t, if is_mut { MK_MUT() } else { MK_READ() }, pc, mtx_int(x), 0)
        return
    }
    if mtx_is(x, "result") { let rc = mtx_class(x) ; mt_result(t, rc, mtx_int(x)) ; return }
    x.bad = x.line
}

fn mtx_extern(mut t: Mt, mut x: MtText) -> int {
    let inst = mtx_int(x)
    mtx_word(x)
    mt_extern(t, inst, 0, x.line, mtx_int(x))
    return inst
}
fn mtx_fact(mut t: Mt, mut x: MtText, inst: int) {
    let k = mtx_int(x)
    let i = mtx_int(x)
    let p = mtx_path(t, x)
    let j = mtx_int(x)
    let q = mtx_path(t, x)
    mt_fact(t, inst, k, i, p, j, q, mtx_flags(x))
}

// Reads one program up to `---` or the end. off: rules to switch off. 0 = nothing was there
fn mtx_program(mut t: Mt, mut x: MtText, mut off: Ints) -> int {
    mut some = 0
    mut inst = 0
    while x.at < x.d.n {
        if !mtx_word(x) { mtx_line(x) ; continue }
        if mtx_is(x, "---") { mtx_line(x) ; return 1 }
        if x.d.d[x.from] == 35 { mtx_line(x) ; continue }
        some = 1
        if mtx_is(x, "fn") {
            inst = mtx_int(x)
            mtx_word(x)
            if mtx_word(x) { if mtx_is(x, "closed") { mt_closed(t, inst) } else if mtx_is(x, "once") { mt_closed(t, inst) ; mt_once(t, inst) } }
            mt_begin(t, inst, 0, x.line, 1)
        } else if mtx_is(x, "end") { mt_end(t) } else if mtx_is(x, "extern") { inst = mtx_extern(t, x) } else if mtx_is(x, "fact") { mtx_fact(t, x, inst) } else if mtx_is(x, "open") {
            let i = mtx_int(x)
            let bits = mtx_flags(x)
            mt_open(t, inst, i, bits, mtx_int(x))
        } else if mtx_is(x, "off") { off.d[0] = mtx_int(x) } else { mtx_event(t, x) }
        mtx_line(x)
    }
    return some
}

// All tables empty again, the memory stays
fn mtx_reset(mut t: Mt) {
    t.iv.state.n = 0 ; t.iv.name.n = 0 ; t.iv.node.n = 0 ; t.iv.flags.n = 0 ; t.iv.vfirst.n = 0 ; t.iv.vn.n = 0 ; t.iv.npar.n = 0 ; t.iv.res.n = 0
    t.iv.sfirst.n = 0 ; t.iv.sn.n = 0 ; t.iv.efirst.n = 0 ; t.iv.en.n = 0 ; t.iv.pfirst.n = 0 ; t.iv.pn.n = 0 ; t.iv.afirst.n = 0 ; t.iv.an.n = 0
    t.iv.bfirst.n = 0 ; t.iv.bn.n = 0 ; t.iv.cfirst.n = 0 ; t.iv.cn.n = 0 ; t.iv.fact.n = 0
    t.va.kind.n = 0 ; t.va.class.n = 0 ; t.va.sc.n = 0 ; t.va.node.n = 0 ; t.va.name.n = 0
    t.sc.kind.n = 0 ; t.sc.up.n = 0 ; t.sc.node.n = 0 ; t.sc.head.n = 0
    t.ev.op.n = 0 ; t.ev.a.n = 0 ; t.ev.b.n = 0 ; t.ev.pt.n = 0 ; t.ev.at.n = 0 ; t.ev.pl.n = 0 ; t.ev.sorted.n = 0
    t.dp.kind.n = 0 ; t.dp.node.n = 0 ; t.dp.how.n = 0 ; t.dp.reg.n = 0 ; t.dp.giv.n = 0 ; t.dp.tmp.n = 0 ; t.dp.clr.n = 0
    t.al.a.n = 0 ; t.al.up.n = 0 ; t.al.node.n = 0 ; t.al.flags.n = 0
    t.ca.to.n = 0 ; t.ca.first.n = 0 ; t.ca.n.n = 0 ; t.ca.res.n = 0 ; t.ca.pt.n = 0 ; t.ca.flags.n = 0 ; t.ca.a.n = 0 ; t.ca.af.n = 0 ; t.ca.ax.n = 0
    t.bl.id.n = 0 ; t.bl.sc.n = 0 ; t.bl.efirst.n = 0 ; t.bl.en.n = 0 ; t.bl.sfirst.n = 0 ; t.bl.sn.n = 0 ; t.bl.succ.n = 0 ; t.bl.edges.n = 0
    for i in irange(0, t.bl.stamp.n) { t.bl.stamp.d[i] = 0 - 1 }
    t.su.kind.n = 0 ; t.su.i.n = 0 ; t.su.p.n = 0 ; t.su.j.n = 0 ; t.su.q.n = 0 ; t.su.flags.n = 0 ; t.su.next.n = 0
}

// ---- answers as text ------------------------------------------------------------------------------------------------------------
fn put_steps(mut o: Bytes, t: Mt, p: int) {
    if p == 0 { put(o, 46) ; return }
    let u = t.pa.up.d[p]
    if u != 0 { put_steps(o, t, u) ; put(o, 46) }
    let s = t.pa.step.d[p]
    if s == PS_ELEM() { put(o, 42) } else if s == PS_BELOW() { put(o, 94) } else { put_int(o, s) }
}
fn put_region(mut o: Bytes, r: int) {
    if r >= 0 { put(o, 70) ; put_int(o, r) ; return }
    if r == MR_TASK() { put(o, 84) ; return }
    if r == MR_STATIC() { put_str(o, "static") ; return }
    if r == MR_D() { put(o, 68) ; return }
    if r <= MR_S(0) { put(o, 83) ; put_int(o, MR_S(0) - r) ; return }
    if r <= MR_P(0) { put(o, 82) ; put_int(o, MR_P(0) - r) ; return }
    put_str(o, "given")
}

// For machines: `a instance points wants-D wants-R(bits)`, then a line for each point: how region give region-d clear
fn mtx_answers(mut o: Bytes, t: Mt) {
    for i in irange(0, t.iv.state.n) {
        if t.iv.state.d[i] != 2 { continue }
        put(o, 97) ; put(o, 32) ; put_int(o, i) ; put(o, 32) ; put_int(o, t.iv.pn.d[i]) ; put(o, 32) ; put_int(o, b2i(mt_wants_d(t, i))) ; put(o, 32)
        mut bits = 0
        for j in irange(0, t.iv.npar.d[i]) { if mt_wants_r(t, i, j) { bits += 1 << j } }
        put_int(o, bits)
        put(o, 10)
        for s in irange(t.iv.pfirst.d[i], t.iv.pfirst.d[i] + t.iv.pn.d[i]) {
            put_int(o, t.dp.how.d[s]) ; put(o, 32) ; put_int(o, t.dp.reg.d[s]) ; put(o, 32) ; put_int(o, t.dp.giv.d[s]) ; put(o, 32)
            put_int(o, t.dp.tmp.d[s]) ; put(o, 32) ; put_int(o, t.dp.clr.d[s]) ; put(o, 10)
        }
    }
}

fn put_flags(mut o: Bytes, fl: int) {
    mut some = false
    for i in irange(0, 16) {
        if ((fl >> i) & 1) == 0 { continue }
        if some { put(o, 43) }
        some = true
        put_str(o, if i == 0 { "own" } else if i == 1 { "see" } else if i == 2 { "res" } else if i == 3 { "look" } else if i == 4 { "thru" } else if i == 5 { "each" } else if i == 6 { "out" } else if i == 7 { "addr" } else { "" })
        if i > 7 { put_str(o, if i == 8 { "keep" } else if i == 9 { "below" } else if i == 10 { "mut" } else if i == 11 { "part" } else if i == 12 { "flat" } else if i == 13 { "short" } else if i == 14 { "task" } else { "only" }) }
    }
    if !some { put(o, 48) }
}

// For people: the facts of an instance
fn mtx_facts(mut o: Bytes, t: Mt, inst: int) {
    mut f = t.iv.fact.d[inst]
    while f >= 0 {
        let k = t.su.kind.d[f]
        put_str(o, "  ")
        put_str(o, if k == MU_FRESH() { "fresh" } else if k == MU_NEWS() { "news" } else if k == MU_WRITES() { "writes" } else if k == MU_APPENDS() { "appends" } else if k == MU_TAKES() { "takes" } else if k == MU_FLOWS() { "flows" } else if k == MU_ALLOC() { "alloc" } else { "over" })
        if k != MU_FRESH() && k != MU_ALLOC() {
            put(o, 32)
            put_int(o, t.su.i.d[f])
            if k == MU_WRITES() || k == MU_APPENDS() || k == MU_FLOWS() { put(o, 32) ; put_steps(o, t, t.su.p.d[f]) }
        }
        if k == MU_OVER() || k == MU_FLOWS() { put_str(o, " -> ") ; put_int(o, t.su.j.d[f]) }
        if k == MU_FLOWS() { put(o, 32) ; put_steps(o, t, t.su.q.d[f]) }
        if t.su.flags.d[f] != 0 { put(o, 32) ; put_flags(o, t.su.flags.d[f]) }
        put(o, 10)
        f = t.su.next.d[f]
    }
}

// Node of the second place of an error: an event, or -1 - number of an exclusive alias
fn mtx_second(t: Mt, f: FlState, e: int) -> int {
    let x = f.er.d[e + 3]
    if x >= 0 { return t.ev.at.d[x] & 4294967295 }
    return t.al.node.d[t.iv.afirst.d[f.er.d[e + 1]] - 1 - x]
}

// For people: one event, as in the text form
fn put_who(mut o: Bytes, t: Mt, a: int, via: int, flags: int) {
    put(o, 32) ; put_int(o, place_var(a)) ; put(o, 32) ; put_steps(o, t, place_path(a))
    if via > 0 { put_str(o, " x") ; put_int(o, via - 1) }
    if flags >= 0 { put(o, 32) ; put_flags(o, flags) }
}
fn mtx_line_of(mut o: Bytes, t: Mt, e: int) {
    let op = t.ev.op.d[e]
    let k = op & 255
    put_str(o, if k == ME_USE() { "use" } else if k == ME_NEW() { "new" } else if k == ME_GET() { "get" } else if k == ME_SET() { "set" } else if k == ME_APPEND() { "append" } else if k == ME_WRITE() { "write" } else if k == ME_DROP() { "drop" } else if k == ME_EXCL() { "excl" } else if k == ME_CALL() { "call" } else if k == ME_RETURN() { "return" } else if k == ME_DEF() { "var" } else { "finish" })
    if k == ME_CALL() {
        let c = t.ev.pt.d[e]
        put(o, 32) ; put_int(o, t.ca.to.d[c]) ; put_str(o, " -> ") ; put_int(o, t.ca.res.d[c]) ; put(o, 32) ; put_flags(o, t.ca.flags.d[c]) ; put_str(o, " :")
        for i in irange(t.ca.first.d[c], t.ca.first.d[c] + t.ca.n.d[c]) {
            if t.ca.a.d[i] < 0 { put_str(o, " -") } else { put_who(o, t, t.ca.a.d[i], t.ca.ax.d[i], t.ca.af.d[i]) }
            put(o, 44)
        }
        return
    }
    if k == ME_RETURN() { return }
    put_who(o, t, t.ev.a.d[e], (op >> 24) & 1048575, if k == ME_GET() || k == ME_WRITE() { (op >> 8) & 65535 } else { 0 - 1 })
    if k == ME_GET() { put_who(o, t, t.ev.b.d[e], (op >> 44) & 1048575, 0 - 1) }
    if k == ME_EXCL() { put_str(o, " = x") ; put_int(o, t.ev.pt.d[e]) }
    else if k == ME_NEW() || k == ME_GET() || k == ME_SET() || k == ME_APPEND() || k == ME_DROP() {
        let s = t.iv.pfirst.d[t.inst] + t.ev.pt.d[e]
        put_str(o, "   #") ; put_int(o, t.ev.pt.d[e])
        if k == ME_GET() { put_str(o, if t.dp.how.d[s] == 0 { " bits" } else if t.dp.how.d[s] == 1 { " COPY" } else { " DEEP" }) }
        put(o, 32) ; put_region(o, t.dp.reg.d[s])
        if t.dp.giv.d[s] == 1 { put_str(o, " give") }
        if t.dp.clr.d[s] == 1 { put_str(o, " clear") }
    }
}

// For people: each point with its node
fn mtx_show(mut o: Bytes, t: Mt, f: FlState) {
    for i in irange(0, t.iv.state.n) {
        if t.iv.state.d[i] == 0 { continue }
        put_str(o, "instance ") ; put_int(o, i) ; put(o, 10)
        mtx_facts(o, t, i)
        if t.iv.state.d[i] != 2 { continue }
        for s in irange(t.iv.pfirst.d[i], t.iv.pfirst.d[i] + t.iv.pn.d[i]) {
            put_str(o, "  ") ; put_int(o, s - t.iv.pfirst.d[i]) ; put_str(o, " line ") ; put_int(o, t.dp.node.d[s]) ; put(o, 32)
            let k = t.dp.kind.d[s]
            put_str(o, if k == ME_NEW() { "new" } else if k == ME_GET() { "get" } else if k == ME_APPEND() { "append" } else if k == ME_SET() { "set" } else if k == ME_DROP() { "drop" } else { "call" })
            if k == ME_GET() || k == ME_CALL() { put_str(o, if t.dp.how.d[s] == 0 { " bits" } else if t.dp.how.d[s] == 1 { " COPY" } else { " DEEP" }) }
            put(o, 32) ; put_region(o, t.dp.reg.d[s])
            if k == ME_CALL() || (k == ME_GET() && t.dp.giv.d[s] == 1) { put_str(o, " d=") ; put_region(o, t.dp.tmp.d[s]) }
            if t.dp.giv.d[s] == 1 { put_str(o, " give") }
            if t.dp.clr.d[s] == 1 { put_str(o, " clear") }
            put(o, 10)
        }
    }
    mut e = 0
    while e < f.er.n {
        put_str(o, "  error ") ; put_int(o, f.er.d[e]) ; put_str(o, " instance ") ; put_int(o, f.er.d[e + 1])
        put_str(o, " line ") ; put_int(o, t.ev.at.d[f.er.d[e + 2]] & 4294967295) ; put_str(o, " and ") ; put_int(o, mtx_second(t, f, e)) ; put(o, 10)
        e += 4
    }
}

// For machines: `e kind instance node node`, then a dot
fn mtx_errors(mut o: Bytes, t: Mt, f: FlState) {
    mut e = 0
    while e < f.er.n {
        put(o, 101) ; put(o, 32) ; put_int(o, f.er.d[e]) ; put(o, 32) ; put_int(o, f.er.d[e + 1]) ; put(o, 32)
        put_int(o, t.ev.at.d[f.er.d[e + 2]] & 4294967295) ; put(o, 32) ; put_int(o, mtx_second(t, f, e)) ; put(o, 10)
        e += 4
    }
    put(o, 46) ; put(o, 10)
}
