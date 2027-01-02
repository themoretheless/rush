// Bodies that become functions of their own although they use variables of the function around them (attempt, spawn, par for, stored closures),
// and functions that are called by address. How to use it: docs/lower.md section 9
//
// The environment of a body says for every outer variable where the new function finds it. What is known while compiling (constants, closures,
// functions) is made again inside and does not travel. The rest stands in the record, a tuple whose address is the first parameter: the value,
// or the address of a large one when the creator waits until the body has ended.

struct Envs {
    d: Ints, args: Ints, clo: Ints,     // declaration, its types, closure that the body belongs to
    node: Ints,                         // the body; 0 = a call of d, me: 1 = the record is the first argument
    fty: Ints, rty: Ints,               // type of the function, type of its result when that goes to field 0
    me: Ints, how: Ints,
    ty: Ints,                           // type of the record
    main: Ints,                         // variables that the body itself uses: a list in pool
    vs: Ints, vn: Ints, cs: Ints, cn: Ints,             // its variables and closures: first, number
    vk: Ints, vty: Ints, src: Ints, vp: Ints,           // variable: VK_*, type, row in the function that is made now, list in pool
    ck: Ints, cd: Ints, cargs: Ints, cclo: Ints, cp: Ints,      // closure that is made again: node, declaration, types, closure around, list of variables
    pool: Ints,
    mark: Ints,                         // by row of a variable: environment and number
    fld: Ints, w: Ints,                 // scratch: types of the fields, parts
    map: Imap, sign: Imap,              // by function and place in it; ways by type of function
    next: int,                          // environments of the present walk so far
    wr: Ints,                           // by variable: 1 = the body writes elements of it
    apart: int                          // 1 = for tests: closures that change nothing are called, not expanded
}
fn ENV_LEND() -> int { return 0 }       // the creator waits until the body has ended
fn ENV_COPY() -> int { return 1 }       // the record owns what it holds
fn ENV_CALLBACK() -> int { return 2 }   // synchronous fn across a trait table
fn ENV_OUT() -> int { return 4 }        // added: field 0 is the address for the result, which env_fill leaves to the creator; the function gives nothing back and has
                                        // no other hidden parameters

fn ENV_PAR() -> int { return 8 }        // added: the fields of a parallel loop (PF_* in low_par.r) come first; its body writes elements of the variables tasks.own

fn VK_VALUE() -> int { return 1 }       // list: for each part one of PA_* and a number
fn VK_PLACE() -> int { return 2 }       // the variable is field n of the record
fn VK_ADDR() -> int { return 3 }        // field n of the record is its address

fn PA_NONE() -> int { return 0 }
fn PA_CONST() -> int { return 1 }
fn PA_DATA() -> int { return 2 }        // address of data with this name
fn PA_THING() -> int { return 3 }       // place in pool of kind, a, b, c; a of a closure = its number here
fn PA_FIELD() -> int { return 4 }       // field * 256 + part of it
fn PA_DYN() -> int { return 5 }         // a thing CT_DYN, whose value is this field
fn PA_BORROWED() -> int { return 6 }    // a borrowed callback: pair field and fn type

fn envs_new() -> Envs {
    return Envs { d: ints_new(16), args: ints_new(16), clo: ints_new(16), node: ints_new(16), fty: ints_new(16), rty: ints_new(16), me: ints_new(16), how: ints_new(16),
                  ty: ints_new(16), main: ints_new(16), vs: ints_new(16), vn: ints_new(16), cs: ints_new(16), cn: ints_new(16),
                  vk: ints_new(64), vty: ints_new(64), src: ints_new(64), vp: ints_new(64),
                  ck: ints_new(16), cd: ints_new(16), cargs: ints_new(16), cclo: ints_new(16), cp: ints_new(16),
                  pool: ints_new(256), mark: ints_new(256), fld: ints_new(16), w: ints_new(64), map: imap_new(64), sign: imap_new(64), wr: ints_new(64), next: 0, apart: 0 }
}
fn envs_begin(mut g: Low) { g.s.ext.env.next = 0 }          // a new function

fn env_row(mut g: Low, d: int, args: int, clo: int, node: int) -> int {
    let e = ints_push(g.s.ext.env.d, d)
    ints_push(g.s.ext.env.args, args)
    ints_push(g.s.ext.env.clo, clo)
    ints_push(g.s.ext.env.node, node)
    ints_push(g.s.ext.env.fty, 0)
    ints_push(g.s.ext.env.rty, 0)
    ints_push(g.s.ext.env.me, 0)
    ints_push(g.s.ext.env.how, 0)
    ints_push(g.s.ext.env.ty, TY_UNIT())
    ints_push(g.s.ext.env.main, 0)
    ints_push(g.s.ext.env.vs, 0) ; ints_push(g.s.ext.env.vn, 0)
    ints_push(g.s.ext.env.cs, 0) ; ints_push(g.s.ext.env.cn, 0)
    return e
}

// ---- which variables -------------------------------------------------------------------------------------------------------------
// Where outer_vars puts what it finds: g.s.ext.env.w, g.s.wk, g.w
fn OV_ENV() -> int { return 0 }
fn OV_WALK() -> int { return 1 }
fn OV_WORK() -> int { return 2 }

// The variables used in node n that are declared outside of it, each once, behind what stands in the list `to`
fn outer_vars(mut f: Front, mut g: Low, n: int, to: int) {
    g.s.fa.stamp += 1
    // Like closure_caps, a closure sees the locals allocated before its
    // own number. A bound receiver and its closure share a source span.
    let closure = if f.ast.k.d[n] == N_CLOSURE() { f.ast.d.d[n] } else { 0 }
    let s = g.s.fa.w.n
    ints_push(g.s.fa.w, n)
    while g.s.fa.w.n > s {
        g.s.fa.w.n -= 1
        let x = g.s.fa.w.d[g.s.fa.w.n]
        if f.ast.k.d[x] == N_NAME() {
            if rk(f.ast.rf.d[x]) == RK_LOCAL() {
                let v = rnum(f.ast.rf.d[x])
                let at = f.ast.at.d[f.lo.node.d[v]]
                let outer = if closure != 0 { v < closure } else { at < f.ast.at.d[n] || at >= f.ast.to.d[n] }
                if g.s.fa.seen.d[v] != g.s.fa.stamp && outer {
                    g.s.fa.seen.d[v] = g.s.fa.stamp
                    if to == OV_ENV() { ints_push(g.s.ext.env.w, v) } else if to == OV_WALK() { ints_push(g.s.wk, v) } else { ints_push(g.w, v) }
                }
            }
        } else { kids(f.ast, g.s.fa.w, x) }
    }
}

// The row of variable v for code that belongs to activation a and has kept the variables s
fn var_seen(mut f: Front, mut g: Low, a: int, s: int, v: int) -> int {
    if s != 0 { for i in irange(0, g.s.caps.d[s]) { if g.s.caps.d[s + 1 + 2 * i] == v { return g.s.caps.d[s + 2 + 2 * i] } } }
    let old = act_enter(g, a)
    let r = var_row(f, g, v)
    act_enter(g, old)
    return r
}

// ---- describing ----------------------------------------------------------------------------------------------------------------------
// The environment of the body of node n (a closure, or a block or expression of the present function)
fn env_new(mut f: Front, mut g: Low, n: int, how: int) -> int { return env_make(f, g, n, g.s.act, 0, how) }
// The environment of a closure that is there as a value: row t of the things
fn env_value(mut f: Front, mut g: Low, t: int, how: int) -> int { return env_make(f, g, g.th.a.d[t], g.th.b.d[t], g.th.c.d[t], how) }

// The body n of activation a that has kept the variables s. The second walk makes it anew under the same number, so that the function that uses it
// stays the same one
fn env_make(mut f: Front, mut g: Low, n: int, a: int, s: int, how: int) -> int {
    let clo = if f.ast.k.d[n] == N_CLOSURE() { n } else { g.s.ac.clo.d[a] }
    let key = ((g.s.ist.now + 1) << 24) + g.s.ext.env.next
    g.s.ext.env.next += 1
    mut e = imap_get(g.s.ext.env.map, key) - 1
    // A first walk that lacked the value of a constant is repeated and may meet more bodies than before
    if e >= 0 && g.t.pass == 1 {
        if g.s.ext.env.node.d[e] != n || g.s.ext.env.d.d[e] != g.s.ac.d.d[a] || g.s.ext.env.args.d[e] != g.s.ac.args.d[a] || g.s.ext.env.clo.d[e] != clo { e = 0 - 1 }
    }
    if e < 0 {
        e = env_row(g, g.s.ac.d.d[a], g.s.ac.args.d[a], clo, n)
        imap_put(g.s.ext.env.map, key, e + 1)
    } else if g.s.ext.env.node.d[e] != n { ice(f, g, "the second walk met another body than the first", n) }
    g.s.ext.env.how.d[e] = how
    g.s.ext.env.vs.d[e] = g.s.ext.env.vk.n
    g.s.ext.env.cs.d[e] = g.s.ext.env.ck.n
    g.s.ext.env.fld.n = 0
    if (how & ENV_OUT()) != 0 { ints_push(g.s.ext.env.fld, TY_INT()) }
    if (how & ENV_PAR()) != 0 { for i in irange(0, PF_MORE() + g.s.ext.tasks.more) { ints_push(g.s.ext.env.fld, TY_INT()) } }
    g.s.ext.env.w.n = 0
    let changed = if clo == n { assigned_list(g, n) } else { 0 }
    let list = env_list(f, g, e, n, a, s, changed)
    g.s.ext.env.main.d[e] = list
    g.s.ext.env.vn.d[e] = g.s.ext.env.vk.n - g.s.ext.env.vs.d[e]
    g.s.ext.env.cn.d[e] = g.s.ext.env.ck.n - g.s.ext.env.cs.d[e]
    if g.s.ext.env.fld.n > 0 {
        let base = f.ix.stk.n
        for i in irange(0, g.s.ext.env.fld.n) { ints_push(f.ix.stk, g.s.ext.env.fld.d[i]) }
        g.s.ext.env.ty.d[e] = ty_make(f.ty, K_TUPLE(), stk_list(f, base), 0)
    } else { g.s.ext.env.ty.d[e] = TY_UNIT() }
    return e
}
fn env_owns(g: Low, e: int) -> bool { return (g.s.ext.env.how.d[e] & ENV_COPY()) != 0 }
fn env_type(g: Low, e: int) -> int { return g.s.ext.env.ty.d[e] }
fn env_size(mut f: Front, mut g: Low, e: int) -> int { return row_of_size(f, g, env_type(g, e)) }

// The variables that node n uses, seen from activation a: a list of pairs (variable, number in the environment)
fn env_list(mut f: Front, mut g: Low, e: int, n: int, a: int, s: int, changed: int) -> int {
    let w = g.s.ext.env.w.n
    outer_vars(f, g, n, OV_ENV())
    let m = g.s.ext.env.w.n
    for i in irange(w, m) {
        let v = g.s.ext.env.w.d[i]
        let x = env_var(f, g, e, var_seen(f, g, a, s, v), v, n, in_list(g, changed, v))
        if (g.s.ext.env.how.d[e] & ENV_PAR()) != 0 { if par_owned(g, v) { g.s.ext.env.wr.d[g.s.ext.env.vs.d[e] + x] = 1 } }
        ints_push(g.s.ext.env.w, x)
    }
    let at = ints_push(g.s.ext.env.pool, m - w)
    for j in irange(0, m - w) {
        ints_push(g.s.ext.env.pool, g.s.ext.env.w.d[w + j])
        ints_push(g.s.ext.env.pool, g.s.ext.env.w.d[m + j])
    }
    g.s.ext.env.w.n = w
    return at
}

// The variable in row r; its number, counted inside of the environment
fn env_var(mut f: Front, mut g: Low, e: int, r: int, v: int, n: int, changed: bool) -> int {
    let first = g.s.ext.env.vs.d[e]
    upto(g.s.ext.env.mark, g.s.vr.ty.n)
    let old = g.s.ext.env.mark.d[r] - 1
    if old >= first && old < g.s.ext.env.vk.n { if g.s.ext.env.src.d[old] == r { return old - first } }
    let ty = g.s.vr.ty.d[r]
    let p = g.s.vr.pl.d[r]
    let x = ints_push(g.s.ext.env.vk, VK_VALUE())
    g.s.ext.env.mark.d[r] = x + 1
    ints_push(g.s.ext.env.vty, ty)
    ints_push(g.s.ext.env.src, r)
    ints_push(g.s.ext.env.vp, 0)
    ints_push(g.s.ext.env.wr, 0)
    if p < 0 { ice(f, g, "a body uses a variable that has no value yet", n) ; return x - first }
    let w = g.s.pl.row.d[p]
    let ct = (g.l.r.bits.d[w] & LB_CT()) != 0
    if (changed || g.l.r.mem.d[w] == 1) && !ct {
        let lend = !env_owns(g, e)
        let written = changed && g.s.ext.env.how.d[e] == ENV_CALLBACK()
        if written { g.s.ext.env.wr.d[x] = 1 }
        g.s.ext.env.vk.d[x] = if lend { VK_ADDR() } else { VK_PLACE() }
        g.s.ext.env.vp.d[x] = ints_push(g.s.ext.env.fld, if lend { ty_make(f.ty, K_PTR(), ty, 0) } else { ty })
        if written && traced(f, g, ty) { ints_push(g.s.ext.env.fld, TY_INT()) }
        return x - first
    }
    if changed { later(f, g, "a stored closure that changes a chain or a function it has kept", n) }
    let s = g.s.ext.env.w.n
    let task = g.s.ext.env.how.d[e] == ENV_COPY() + ENV_OUT()
    if task && f.ty.kind.d[ty] == K_MRUN() {
        // A task gets a snapshot, even when its source is a mutable
        // parameter. A mutable alias normally suppresses deep copying.
        env_piece(f, g, e, p, 0, ty_run(f.ty, f.ty.a.d[ty]), n)
    } else if task && f.ty.kind.d[ty] == K_RUN() && task_reads(f, g, v, r, p, ty) {
        // The task owns both descriptor words. Only the data stays in
        // the caller, which waits for this function's scope to end.
        env_code(g, PA_FIELD(), ints_push(g.s.ext.env.fld, TY_INT()) * 256)
        env_code(g, PA_FIELD(), ints_push(g.s.ext.env.fld, TY_INT()) * 256)
    } else { env_piece(f, g, e, p, 0, ty, n) }
    let m = g.s.ext.env.w.n
    g.s.ext.env.vp.d[x] = g.s.ext.env.pool.n
    for i in irange(s, m) { ints_push(g.s.ext.env.pool, g.s.ext.env.w.d[i]) }
    g.s.ext.env.w.n = s
    return x - first
}

// What the parts of a value of type ty are, from part `at` of place p on: pairs behind g.s.ext.env.w
fn env_piece(mut f: Front, mut g: Low, e: int, p: int, at: int, ty: int, n: int) {
    let r = row(f, g, ty)
    let np = lay_parts(g, r)
    if (g.l.r.bits.d[r] & LB_CT()) != 0 {
        if g.l.r.kind.d[r] == LK_STRUCT() {
            for i in irange(0, g.l.r.nf.d[r]) {
                let x = g.l.r.fs.d[r] + i
                env_piece(f, g, e, p, at + g.l.f.part.d[x], g.l.f.ty.d[x], n)
            }
            return
        }
        for i in irange(0, np) {
            let q = env_known(g, p, at + i)
            if q == 0 - 1 && g.l.st.d[g.l.r.at.d[r] + i] != 0 {
                if env_owns(g, e) { later(f, g, "a stored closure that keeps a choice between functions", n) }
                env_code(g, PA_FIELD(), ints_push(g.s.ext.env.fld, scalar_type(g.l.st.d[g.l.r.at.d[r] + i])) * 256)
            } else { env_part(f, g, e, q, n) }
        }
        return
    }
    mut open = 0
    for i in irange(0, np) { if env_known(g, p, at + i) == 0 - 1 { open += 1 } }
    let fld = if open > 0 { ints_push(g.s.ext.env.fld, ty) } else { 0 }
    for i in irange(0, np) {
        let q = env_known(g, p, at + i)
        if q == 0 - 1 { env_code(g, PA_FIELD(), fld * 256 + i) } else { env_part(f, g, e, q, n) }
    }
}
fn scalar_type(rty: int) -> int {
    if rty == T_I32() { return TY_U32() }
    if rty == T_F64() { return TY_F64() }
    if rty == T_F32() { return TY_F32() }
    return TY_INT()
}
fn env_code(mut g: Low, k: int, x: int) { ints_push(g.s.ext.env.w, k) ; ints_push(g.s.ext.env.w, x) }

// Part i of place p when it is known while compiling: the part + 2, 1 = it has no value; -1 = known only while the program runs
fn env_known(g: Low, p: int, i: int) -> int {
    let k = g.s.pl.k.d[p]
    if k == PW_MEM() || k == PW_COL() { return 0 - 1 }
    let at = part_index(g, p, i)
    let x = if k == PW_CUR() { g.cur.d[at] } else { g.vp.d[at] }
    if x == 0 - 1 { return 1 }
    if is_thing(x) { return x * 4 }
    if x >= 0 { if g.m.ins.op[x] == O_CONST() || g.m.ins.op[x] == O_ADDR() { return x + 2 } }
    return 0 - 1
}
fn env_part(mut f: Front, mut g: Low, e: int, q: int, n: int) {
    if q == 1 { env_code(g, PA_NONE(), 0) ; return }
    if q >= 2 {
        let v = q - 2
        if g.m.ins.op[v] == O_CONST() { env_code(g, PA_CONST(), cval(g, v)) } else { env_code(g, PA_DATA(), g.m.ins.x[v]) }
        return
    }
    let t = thing_row(q / 4)
    let k = g.th.k.d[t]
    mut a = g.th.a.d[t]
    if k == CT_CLOSURE() { a = env_closure(f, g, e, t, n) }
    if k == CT_DYN() { env_code(g, PA_DYN(), ints_push(g.s.ext.env.fld, g.th.b.d[t])) ; return }
    if k == CT_BORROWED() {
        if env_owns(g, e) { callback_kept(f, g, n) ; return }
        let field = ints_push(g.s.ext.env.fld, callback_pair(f))
        let key = ints_push(g.s.ext.env.pool, field)
        ints_push(g.s.ext.env.pool, g.th.b.d[t])
        env_code(g, PA_BORROWED(), key)
        return
    }
    if k == CT_ROUND() || k == CT_PLACE() { later(f, g, "a body of its own that uses the loop or place around it", n) }
    let at = ints_push(g.s.ext.env.pool, k)
    ints_push(g.s.ext.env.pool, a)
    ints_push(g.s.ext.env.pool, g.th.b.d[t])
    ints_push(g.s.ext.env.pool, g.th.c.d[t])
    env_code(g, PA_THING(), at)
}

// The closure in row t of the things, with the variables that it uses
fn env_closure(mut f: Front, mut g: Low, e: int, t: int, n: int) -> int {
    let first = g.s.ext.env.cs.d[e]
    let node = g.th.a.d[t]
    let a = g.th.b.d[t]
    let c = ints_push(g.s.ext.env.ck, node)
    ints_push(g.s.ext.env.cd, g.s.ac.d.d[a])
    ints_push(g.s.ext.env.cargs, g.s.ac.args.d[a])
    ints_push(g.s.ext.env.cclo, g.s.ac.clo.d[a])
    ints_push(g.s.ext.env.cp, 0)
    let list = env_list(f, g, e, node, a, g.th.c.d[t], assigned_list(g, node))
    g.s.ext.env.cp.d[c] = list
    return c - first
}

// ---- the record ----------------------------------------------------------------------------------------------------------------------------
// Writes the record of environment e to the address `base`, directly behind env_new. who: variable of the trace that owns it, or -1
fn env_fill(mut f: Front, mut g: Low, e: int, base: int, who: int, n: int) {
    env_fill_at(f, g, e, base, who, n, 0, 0 - 1)
}

fn env_fill_at(mut f: Front, mut g: Low, e: int, base: int, who: int, n: int, saved: int, point: int) {
    let ty = env_type(g, e)
    if ty == TY_UNIT() || g.dead == 1 { return }
    let q = place_at(g, base, 0 - 1, 0, 0, row(f, g, ty), ty)
    place_hold(g, q, who, 0, 0)
    let copy = env_owns(g, e)
    for i in irange(0, g.s.ext.env.vn.d[e]) {
        let x = g.s.ext.env.vs.d[e] + i
        let p = g.s.vr.pl.d[g.s.ext.env.src.d[x]]
        let k = g.s.ext.env.vk.d[x]
        if k == VK_ADDR() && g.s.ext.env.how.d[e] == ENV_CALLBACK() {
            let dest = part_place(f, g, q, g.s.ext.env.vp.d[x])
            // A list grown by the callback must allocate (and recycle)
            // its buffers in the same region as the caller's list.
            if g.s.ext.env.wr.d[x] == 1 && traced(f, g, g.s.ext.env.vty.d[x]) {
                let reg = region_place(g, if mem_answers(g) { mt_region(g.t, point + i) } else { MR_TASK() }, p)
                place_put(g, part_place(f, g, q, g.s.ext.env.vp.d[x] + 1), val1(g, reg))
            }
            if g.s.pl.k.d[p] == PW_MEM() || place_mem(g, p) { env_address(f, g, dest, p, n) }
            else {
                // Register-backed captures go through a stack slot and
                // are read back by the caller just like mut arguments.
                mut slot = 0 - 1
                for j in irange(0, (g.s.w2.n - saved) / 2) {
                    if g.s.w2.d[saved + 2 * j] == p { slot = g.s.w2.d[saved + 2 * j + 1] ; break }
                }
                if slot < 0 {
                    let rowid = g.s.pl.row.d[p]
                    slot = slot_new(g, max2(g.l.r.size.d[rowid], 8), 16)
                    place_put(g, place_at(g, slot, 0 - 1, 0, 0, rowid, g.s.pl.ty.d[p]), place_read(g, p))
                    ints_push(g.s.w2, p)
                    ints_push(g.s.w2, slot)
                }
                place_put(g, dest, val1(g, slot))
            }
        }
        else if k == VK_ADDR() { env_address(f, g, part_place(f, g, q, g.s.ext.env.vp.d[x]), p, n) }
        else if k == VK_PLACE() { place_set(f, g, part_place(f, g, q, g.s.ext.env.vp.d[x]), place_get(f, g, p, n), g.s.ext.env.vty.d[x], n) }
        else { env_store(f, g, g.s.ext.env.vp.d[x], p, q, copy, n) }
    }
}
fn env_address(mut f: Front, mut g: Low, to: int, p: int, n: int) {
    if g.s.pl.k.d[p] != PW_MEM() && !place_mem(g, p) { ice(f, g, "the address of a variable in registers", n) ; return }
    place_put(g, to, val1(g, place_addr(g, p)))
}

// ENV_OUT: the place for the address of the result
fn env_word(mut f: Front, mut g: Low, e: int, base: int) -> int {
    let ty = env_type(g, e)
    return part_place(f, g, place_at(g, base, 0 - 1, 0, 0, row(f, g, ty), ty), 0)
}

// The parts of variable p that travel; each field is written once, as a whole
fn env_store(mut f: Front, mut g: Low, at: int, p: int, q: int, copy: bool, n: int) {
    let np = lay_parts(g, g.s.pl.row.d[p])
    let v = place_get(f, g, p, n)
    mut last = 0 - 1
    for i in irange(0, np) {
        if g.s.ext.env.pool.d[at + 2 * i] == PA_FIELD() {
            let fld = g.s.ext.env.pool.d[at + 2 * i + 1] >> 8
            if fld != last {
                last = fld
                let to = part_place(f, g, q, fld)
                let r = g.s.pl.row.d[to]
                let from = i - (g.s.ext.env.pool.d[at + 2 * i + 1] & 255)
                let u = val_part(g, v, from, lay_parts(g, r))
                if copy { hold_as(g, u, v) ; place_set(f, g, to, u, g.s.pl.ty.d[to], n) } else { place_put(g, to, u) }
            }
        }
        if g.s.ext.env.pool.d[at + 2 * i] == PA_DYN() {
            let to = part_place(f, g, q, g.s.ext.env.pool.d[at + 2 * i + 1])
            let u = g.th.a.d[thing_row(part(g, v, i))]
            if copy { place_set(f, g, to, u, g.s.pl.ty.d[to], n) } else { place_put(g, to, u) }
        }
        if g.s.ext.env.pool.d[at + 2 * i] == PA_BORROWED() {
            let key = g.s.ext.env.pool.d[at + 2 * i + 1]
            let to = part_place(f, g, q, g.s.ext.env.pool.d[key])
            place_put(g, to, g.th.a.d[thing_row(part(g, v, i))])
        }
    }
}

// ---- inside of the new function ----------------------------------------------------------------------------------------------------------------
// The activation of the body, with its variables found through the record at the address `base`
fn env_open(mut f: Front, mut g: Low, e: int, base: int) -> int {
    let ty = env_type(g, e)
    let q = if ty == TY_UNIT() { 0 - 1 } else { place_at(g, base, 0 - 1, 0, 0, row(f, g, ty), ty) }
    // Nobody writes the fields that hold values
    let look = if ty == TY_UNIT() { 0 - 1 } else { place_at(g, base, 0 - 1, 0, MF_RO(), row(f, g, ty), ty) }
    let first = g.s.vr.ty.n
    let vs = g.s.ext.env.vs.d[e]
    let vn = g.s.ext.env.vn.d[e]
    for i in irange(0, vn) { var_extra(g, g.s.ext.env.vty.d[vs + i], 0 - 1) }
    // Closures refer to the variables by their rows, the variables to the closures as things
    let things = g.s.ext.env.w.n
    for i in irange(0, g.s.ext.env.cn.d[e]) {
        let c = g.s.ext.env.cs.d[e] + i
        let a = act_new(f, g, g.s.ext.env.cd.d[c], g.s.ext.env.cargs.d[c], g.s.ext.env.cclo.d[c], 0 - 1)
        ints_push(g.s.ext.env.w, thing_new(g, CT_CLOSURE(), g.s.ext.env.ck.d[c], a, env_kept(g, g.s.ext.env.cp.d[c], first)))
    }
    for i in irange(0, vn) { env_bind(f, g, vs + i, first + i, i, q, look, things) }
    g.s.ext.env.w.n = things
    let b = act_new(f, g, g.s.ext.env.d.d[e], g.s.ext.env.args.d[e], g.s.ext.env.clo.d[e], 0 - 1)
    env_own(f, g, b, g.s.ext.env.main.d[e], first)
    return b
}
// A list of (variable, row) as closures keep them
fn env_kept(mut g: Low, list: int, first: int) -> int {
    let n = g.s.ext.env.pool.d[list]
    if n == 0 { return 0 }
    let s = ints_push(g.s.caps, n)
    for i in irange(0, n) {
        ints_push(g.s.caps, g.s.ext.env.pool.d[list + 1 + 2 * i])
        ints_push(g.s.caps, first + g.s.ext.env.pool.d[list + 2 + 2 * i])
    }
    return s
}
// Variables of the activation itself get their rows, those of others are kept like the variables of a closure
fn env_own(mut f: Front, mut g: Low, b: int, list: int, first: int) {
    g.s.ac.snap.d[b] = env_kept(g, list, first)
    for i in irange(0, g.s.ext.env.pool.d[list]) {
        let v = g.s.ext.env.pool.d[list + 1 + 2 * i]
        if f.lo.own.d[v] == act_key(f, g, b) {
            let r = g.s.ac.base.d[b] + g.s.fa.slot.d[v]
            let x = first + g.s.ext.env.pool.d[list + 2 + 2 * i]
            g.s.vr.ty.d[r] = g.s.vr.ty.d[x]
            g.s.vr.pl.d[r] = g.s.vr.pl.d[x]
        }
    }
}

// The place of variable x of the environments, number i of its function
fn env_bind(mut f: Front, mut g: Low, x: int, at: int, i: int, q: int, look: int, things: int) {
    let ty = g.s.ext.env.vty.d[x]
    let r = row(f, g, ty)
    let k = g.s.ext.env.vk.d[x]
    let who = if traced(f, g, ty) { i } else { 0 - 1 }
    if k == VK_PLACE() {
        let p = part_place(f, g, q, g.s.ext.env.vp.d[x])
        place_hold(g, p, who, 0, 0)
        g.s.vr.pl.d[at] = p
        return
    }
    if k == VK_ADDR() {
        let a = real(g, part(g, place_read(g, part_place(f, g, look, g.s.ext.env.vp.d[x])), 0))
        if g.s.ext.env.wr.d[x] == 1 && g.s.ext.env.how.d[g.s.ist.args.d[g.s.ist.now]] == ENV_CALLBACK() && traced(f, g, ty) {
            let reg = place_read(g, part_place(f, g, look, g.s.ext.env.vp.d[x] + 1))
            upto(g.s.me.rpar, i + 1)
            g.s.me.rpar.d[i] = real(g, part(g, reg, 0)) + 1
        }
        let p = place_at(g, a, 0 - 1, 0, 0, r, ty)
        place_hold(g, p, who, 0, 0)
        g.s.vr.pl.d[at] = p
        return
    }
    let list = g.s.ext.env.vp.d[x]
    let v = val_new(g, lay_parts(g, r))
    for j in irange(0, lay_parts(g, r)) {
        let code = g.s.ext.env.pool.d[list + 2 * j]
        let y = g.s.ext.env.pool.d[list + 2 * j + 1]
        mut b = 0 - 1
        if code == PA_CONST() { b = kst(g, lay_part_type(g, r, j), y) }
        if code == PA_DATA() { b = addr_of(g, y) }
        if code == PA_THING() { b = env_thing(g, y, things) }
        if code == PA_DYN() {
            let z = part_place(f, g, look, y)
            b = thing_new(g, CT_DYN(), place_read(g, z), g.s.pl.ty.d[z], 0)
        }
        if code == PA_BORROWED() {
            let z = part_place(f, g, look, g.s.ext.env.pool.d[y])
            b = thing_new(g, CT_BORROWED(), place_read(g, z), g.s.ext.env.pool.d[y + 1], 0)
        }
        if code == PA_FIELD() { b = place_part(g, part_place(f, g, look, y >> 8), y & 255) }
        g.vp.d[v + j] = b
    }
    hold_set(g, v, who, 0, if g.s.ext.env.wr.d[x] == 1 { 0 } else { WAY_RO() })
    g.s.vr.pl.d[at] = place_val(g, v, r, ty)
}
fn env_thing(mut g: Low, y: int, things: int) -> int {
    if g.s.ext.env.pool.d[y] == CT_CLOSURE() { return g.s.ext.env.w.d[things + g.s.ext.env.pool.d[y + 1]] }
    return thing_new(g, g.s.ext.env.pool.d[y], g.s.ext.env.pool.d[y + 1], g.s.ext.env.pool.d[y + 2], g.s.ext.env.pool.d[y + 3])
}

// ---- functions with a signature by type --------------------------------------------------------------------------------------------------------------
// The function of environment e: its parameters are the record, then those of the type fty
fn body_inst(mut f: Front, mut g: Low, n: int, e: int, fty: int) -> int {
    g.s.ext.env.fty.d[e] = fty
    if (g.s.ext.env.how.d[e] & ENV_OUT()) != 0 {
        g.s.ext.env.rty.d[e] = ty_head(f.ty, f.ty.b.d[fty])
        g.s.ext.env.fty.d[e] = ty_make(f.ty, K_FN(), f.ty.a.d[fty], TY_UNIT())
    }
    return inst_closed(g, inst_of(f, g, g.s.ext.env.d.d[e], e, IK_BODY()))
}
// A function with the same signature that calls declaration d with the types args. me = 1: the first argument of d is what stands at the
// address of the record
fn address_inst(mut f: Front, mut g: Low, d: int, args: int, fty: int, me: int) -> int {
    let key = (1 << 60) + ((d * 2 + me) << 30) + args
    mut one = imap_get(g.s.ext.env.map, key)
    if one == 0 {
        one = g.s.ext.env.map.n + 1
        imap_put(g.s.ext.env.map, key, one)
    }
    let whole = (3 << 60) + (one << 30) + fty
    mut e = imap_get(g.s.ext.env.map, whole) - 1
    if e < 0 {
        e = env_row(g, d, args, 0, 0)
        g.s.ext.env.fty.d[e] = fty
        g.s.ext.env.me.d[e] = me
        imap_put(g.s.ext.env.map, whole, e + 1)
    }
    return inst_closed(g, inst_of(f, g, d, e, IK_CALL()))
}
// Who calls it is not known: it may only do what its type tells
fn inst_closed(mut g: Low, x: int) -> int {
    if g.s.ist.state.d[x] == 0 { mt_closed(g.t, x) }
    return x
}
fn inst_addr(mut g: Low, x: int) -> int { return addr_of(g, g.s.ist.name.d[x]) }

fn sign_type(g: Low, x: int) -> int { return g.s.ext.env.fty.d[g.s.ist.args.d[x]] }
fn body_node(f: Front, g: Low, x: int) -> int {
    let n = g.s.ext.env.node.d[g.s.ist.args.d[x]]
    return if n != 0 { n } else { f.de.node.d[g.s.ist.d.d[x]] }
}
// Parameter i of a type of functions: its type, and whether it is a place of the caller
fn sign_par(mut f: Front, fty: int, i: int) -> int {
    let t = ty_head(f.ty, tl_at(f.ty, f.ty.a.d[fty], i))
    return if f.ty.kind.d[t] == K_MUT() { ty_head(f.ty, f.ty.a.d[t]) } else { t }
}
fn sign_lent(mut f: Front, fty: int, i: int) -> bool { return ty_kind(f, tl_at(f.ty, f.ty.a.d[fty], i)) == K_MUT() }
// Does the result go to the address in field 0? Its type, 0 = no
fn out_type(g: Low, x: int) -> int { return if g.s.ist.kind.d[x] == IK_BODY() { g.s.ext.env.rty.d[g.s.ist.args.d[x]] } else { 0 } }
fn sign_region(mut f: Front, mut g: Low, fty: int, i: int) -> bool { return sign_lent(f, fty, i) && traced(f, g, sign_par(f, fty, i)) }

// The ways of a type of functions
fn ways_type(mut f: Front, mut g: Low, fty: int) -> int {
    let old = imap_get(g.s.ext.env.sign, fty + 1)
    if old != 0 { return old }
    let np = tl_len(f.ty, f.ty.a.d[fty])
    let s = ways_new(g, np)
    imap_put(g.s.ext.env.sign, fty + 1, s)
    ways_result(f, g, s, ty_head(f.ty, f.ty.b.d[fty]))
    for i in irange(0, np) { ways_par(f, g, s, i, sign_par(f, fty, i), sign_lent(f, fty, i)) }
    return s
}

// Everything of such a function between fn_begin and fn_end
fn body_build(mut f: Front, mut g: Low, x: int, s: int, node: int) {
    let e = g.s.ist.args.d[x]
    let np = g.s.ist.ways.d[s]
    let call = g.s.ist.kind.d[x] == IK_CALL()
    let base = fn_param(g, T_I64())
    // The trace: what the record holds, then the parameters
    let kept = if call { g.s.ext.env.me.d[e] } else { g.s.ext.env.vn.d[e] }
    for i in irange(0, kept) { env_traced(f, g, e, i, call) }
    inst_traced(f, g, x, np)
    let c = ints_push(g.s.ar, 0)
    ints_push(g.s.ar, 0)
    ints_push(g.s.ar, np)
    ints_push(g.s.ar, node)
    for i in irange(0, 4 * np) { ints_push(g.s.ar, 0) }
    for i in irange(0, np) {
        let t = inst_pty(f, g, x, i)
        let lent = inst_lent(f, g, x, i)
        let p = inst_param(f, g, way_of(g, s, i), t, kept + i, lent)
        if lent { cl_place(g, c, i, p, node) } else { cl_val(f, g, c, i, place_read(g, p), t, node) }
    }
    inst_hidden(f, g, x, s, kept)
    let out = out_type(g, x)
    if out != 0 { g.s.ist.resa = real(g, place_part(g, env_word(f, g, e, base), 0)) }
    let a = if call { act_new(f, g, 0, 0, 0, 0 - 1) } else { env_open(f, g, e, base) }
    act_enter(g, a)
    mem_at(g)
    region_begin(g, 0)
    let ret = ret_dest(g)
    g.s.ac.ret.d[a] = ret
    g.s.ac.rty.d[a] = if out != 0 { out } else { inst_rty(f, g, x) }
    if call { call_body(f, g, e, base, c, np, ret, node) ; return }
    if f.ast.k.d[node] == N_FOR() { par_piece(f, g, x, e, node, c, ret, base) ; return }
    body_go(f, g, x, e, node, c, ret)
}
fn env_traced(mut f: Front, mut g: Low, e: int, i: int, call: bool) {
    if call {
        let d = g.s.ext.env.d.d[e]
        let me = ty_head(f.ty, inst_type(f, d, g.s.ext.env.args.d[e], tl_at(f.ty, info(f, d, I_PARAMS()), 0)))
        mt_param(g.t, if lent_param(f, d, 0) { MK_MUT() } else { MK_READ() }, if traced(f, g, me) { mem_class(f, g, me) } else { MC_PLAIN() }, 0, 0)
        return
    }
    let t = g.s.ext.env.vty.d[g.s.ext.env.vs.d[e] + i]
    mt_param(g.t, if g.s.ext.env.wr.d[g.s.ext.env.vs.d[e] + i] == 1 { MK_MUT() } else { MK_READ() }, if traced(f, g, t) { mem_class(f, g, t) } else { MC_PLAIN() }, 0, 0)
}

fn body_go(mut f: Front, mut g: Low, x: int, e: int, node: int, c: int, ret: int) {
    if f.ast.k.d[node] != N_CLOSURE() {
        g.s.ar.n = c
        go_body(f, g, node, ret, node)
        return
    }
    closure_params(f, g, f.ast.a.d[node], c, changes_runs(g, f.ast.c.d[node]))
    g.s.pmut = 0
    g.s.ar.n = c
    go_body(f, g, f.ast.c.d[node], ret, node)
}

// The body of address_inst
fn call_body(mut f: Front, mut g: Low, e: int, base: int, c: int, np: int, ret: int, n: int) {
    if g.s.ext.env.clo.d[e] != 0 { variant_body(f, g, e, c, ret, n) ; return }
    // A function of a trait becomes the one of the type; below 0 nobody has written it
    let d0 = g.s.ext.env.d.d[e]
    let d = fn_real(f, g, d0, g.s.ext.env.args.d[e])
    let to = cl_open(f, g, if d > 0 { d } else { d0 }, g.s.real, n)
    let me = g.s.ext.env.me.d[e]
    if me == 1 {
        let t = cl_want(f, g, to, 0)
        let lent = cl_lent(f, g, to, 0)
        let p = place_at(g, base, 0 - 1, 0, if lent { 0 } else { MF_RO() }, row(f, g, t), t)
        place_hold(g, p, if traced(f, g, t) { 0 } else { 0 - 1 }, 0, 0)
        if lent { cl_place(g, to, 0, p, n) } else { cl_val(f, g, to, 0, place_get(f, g, p, n), t, n) }
    }
    for i in irange(0, np) {
        if cl_kind(g, c, i) == 2 { cl_place(g, to, me + i, cl_get(g, c, i), n) }
        else if me == 1 && ty_kind(f, cl_want(f, g, to, me + i)) == K_FN() {
            let ty = ty_head(f.ty, cl_want(f, g, to, me + i))
            let fnv = val1(g, thing_new(g, CT_BORROWED(), cl_get(g, c, i), ty, 0))
            cl_val(f, g, to, me + i, fnv, ty, n)
        } else { cl_val(f, g, to, me + i, cl_get(g, c, i), cl_ty(g, c, i), n) }
    }
    let rty = cl_result(f, g, to)
    if d < 0 { leave(f, g, ret, auto_values(f, g, n, d0, g.s.ext.env.args.d[e], d, to), rty, n) }
    else if rty == TY_UNIT() { cl_go(f, g, to, 0) ; leave_empty(f, g, ret, n) } else { cl_go(f, g, to, ret) }
    g.s.ar.n = c
}

fn CM_NONE() -> int { return 0 - 1 }    // the memory analysis hears nothing of it
fn CM_KEPT() -> int { return 0 }        // the record belongs to value `me`, a `dyn fn`
fn CM_READ() -> int { return 1 }        // it is what the dyn value `me` holds
fn CM_MUT() -> int { return 2 }         // the same, and it may change: `me` is a place

// The instance that stands for such calls: all it may do is what its type permits
fn sign_inst(mut f: Front, mut g: Low, fty: int, how: int, me: int) -> int {
    let n = g.s.ist.d.n
    let x = inst_of(f, g, 0, fty * 4 + how, IK_SIGN())
    if g.s.ist.d.n == n { return x }
    let np = tl_len(f.ty, f.ty.a.d[fty])
    mt_extern(g.t, x, g.s.ist.name.d[x], 0, np + 1)
    mt_open(g.t, x, 0, mem_bits(f, g, me), b2i(how == CM_MUT()))
    for i in irange(0, np) {
        let t = sign_par(f, fty, i)
        if traced(f, g, t) { mt_open(g.t, x, i + 1, mem_bits(f, g, t), b2i(sign_lent(f, fty, i))) }
    }
    if traced(f, g, ty_head(f.ty, f.ty.b.d[fty])) { mt_open(g.t, x, 0 - 1, 0, 0) }
    return x
}

// Calls the function of type fty whose address is the part `code`, with the record at the address `env` and the arguments of c, which is taken off.
// how, me: CM_* and the value or place that the record belongs to
fn cl_address(mut f: Front, mut g: Low, c: int, fty: int, code: int, env: int, how: int, me: int) -> int {
    let n = cl_node(g, c)
    let rty = ty_head(f.ty, f.ty.b.d[fty])
    let s = ways_type(f, g, fty)
    let np = cl_np(g, c)
    let w = g.w.n
    let w2 = g.s.w2.n
    let rr = row(f, g, rty)
    let res = if traced(f, g, rty) { mem_temp(f, g, rty, n) } else { 0 - 1 }
    mut point = 0 - 1
    if how >= 0 {
        // It has parameters of its own from now on, the first one is `me`
        // For the memory every kind of dyn value is the same
        let mty = ty_make(f.ty, K_DFN(), f.ty.a.d[fty], f.ty.b.d[fty])
        let x = sign_inst(f, g, fty, how, mty)
        mem_at(g)
        let t = mt_call(g.t, x)
        if how == CM_MUT() { mt_arg(g.t, t, g.s.pl.who.d[me], g.s.pl.path.d[me], if g.s.pl.who.d[me] < 0 { 0 } else { bor(MF_MUT(), mem_bits(f, g, mty)) }) }
        else { mt_arg(g.t, t, holder(g, me), hold_path(g, me), if holder(g, me) < 0 { 0 } else { mem_flags(f, g, mty, hold_way(g, me)) }) }
        for i in irange(0, np) { cl_trace(f, g, c, i, t) }
        point = mt_called(g.t, t, res, if res < 0 { 0 } else { mem_bits(f, g, rty) }, n)
    }
    let use = point >= 0 && mem_answers(g)
    ints_push(g.w, code)
    ints_push(g.w, env)
    for i in irange(0, np) { cl_pass(f, g, c, i, way_of(g, s, i), if point < 0 { point } else { point + 1 }) }
    mut to = 0 - 1
    if g.s.ist.ways.d[s + 1] == WY_ADDR() {
        to = if g.l.r.mem.d[rr] == 1 { mem_block(f, g, res, 0, g.l.r.size.d[rr], g.l.r.align.d[rr], n) } else { slot_new(g, max2(g.l.r.size.d[rr], 8), 8) }
        ints_push(g.w, to)
    }
    if res >= 0 { ints_push(g.w, region_part(g, if use { mt_region_d(g.t, point + np + 1) } else { MR_TASK() })) }
    if how == CM_MUT() { ints_push(g.w, region_place(g, if use { mt_region(g.t, point) } else { MR_TASK() }, me)) }
    for i in irange(0, np) { if sign_region(f, g, fty, i) { ints_push(g.w, arg_region(g, c, i, if use { mt_region(g.t, point + 1 + i) } else { MR_TASK() })) } }
    let r = address_emit(f, g, n, w, call_rty(g, s, rr, c), rty == TY_NEVER())
    let v = cl_results(f, g, c, s, r, rr, to)
    cl_back(f, g, w2)
    g.w.n = w
    g.s.ar.n = c
    if rty == TY_NEVER() {
        emit(g.m, O_UNREACH(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
        g.dead = 1
        return no_val()
    }
    if res >= 0 { hold_set(g, v, res, 0, 0) }
    if res >= 0 && use {
        let copy = mt_how(g.t, point + np + 1)
        if copy != MH_BITS() { return copy_value(f, g, v, rty, copy, region_part(g, mt_region(g.t, point + np + 1)), n) }
    }
    return v
}
fn address_emit(mut f: Front, mut g: Low, n: int, from: int, ty: int, never: bool) -> int {
    for i in irange(from, g.w.n) { g.w.d[i] = real(g, g.w.d[i]) }
    let at = g.m.pool.n
    for i in irange(from, g.w.n) { ints_push(g.m.pool, g.w.d[i]) }
    g.m.pos = n
    return emit(g.m, O_CALLP(), ty, at, g.w.n - from, 0 - 1, 0, if never { A_NORET() } else { 0 })
}

// For the memory analysis: the body x of environment e runs here and now, like a call. res = variable of the trace for its result or -1.
// The answer: the first decision point, one for each variable of the environment, then one for the result
fn env_trace(mut f: Front, mut g: Low, e: int, x: int, res: int, bits: int, n: int) -> int {
    mem_at(g)
    let t = mt_call(g.t, x)
    for i in irange(0, g.s.ext.env.vn.d[e]) {
        let y = g.s.ext.env.vs.d[e] + i
        let p = g.s.vr.pl.d[g.s.ext.env.src.d[y]]
        let ty = g.s.ext.env.vty.d[y]
        if g.s.pl.who.d[p] < 0 || !traced(f, g, ty) { mt_arg(g.t, t, 0 - 1, 0, 0) }
        else if g.s.ext.env.wr.d[y] == 1 { mt_arg(g.t, t, g.s.pl.who.d[p], g.s.pl.path.d[p], bor(MF_MUT(), mem_bits(f, g, ty))) }
        else { mt_arg(g.t, t, g.s.pl.who.d[p], g.s.pl.path.d[p], mem_flags(f, g, ty, g.s.pl.way.d[p])) }
    }
    return mt_called(g.t, t, res, bits, n)
}

// ---- for tests ----------------------------------------------------------------------------------------------------------------------------------------
// With `apart` every closure that changes nothing is called as a function with an environment instead of being expanded
fn apart_fits(mut f: Front, mut g: Low, t: int, depth: int) -> bool {
    let node = g.th.a.d[t]
    if assigned_list(g, node) != 0 || depth > 8 { return false }
    let w = g.s.wk.n
    outer_vars(f, g, node, OV_WALK())
    let m = g.s.wk.n
    mut good = true
    for i in irange(w, m) {
        let p = g.s.vr.pl.d[var_seen(f, g, g.th.b.d[t], g.th.c.d[t], g.s.wk.d[i])]
        if p >= 0 && good { good = apart_place(f, g, p, depth) }
    }
    g.s.wk.n = w
    return good
}
fn apart_place(mut f: Front, mut g: Low, p: int, depth: int) -> bool {
    for i in irange(0, lay_parts(g, g.s.pl.row.d[p])) {
        let q = env_known(g, p, i)
        if q < 0 - 1 {
            let t = thing_row(q / 4)
            let k = g.th.k.d[t]
            if k == CT_ROUND() || k == CT_PLACE() || k == CT_MIXED() { return false }
            if k == CT_CLOSURE() { if !apart_fits(f, g, t, depth + 1) { return false } }
        } else if q == 0 - 1 && (g.l.r.bits.d[g.s.pl.row.d[p]] & LB_CT()) != 0 && g.s.pl.k.d[p] == PW_MEM() { return false }
    }
    return true
}

fn apart_wanted(mut f: Front, mut g: Low, t: int, c: int, ty: int) -> bool {
    if (row_of_bits(f, g, ty) & LB_CT()) != 0 { return false }
    for i in irange(0, cl_np(g, c)) { if (row_of_bits(f, g, cl_ty(g, c, i)) & LB_CT()) != 0 { return false } }
    return apart_fits(f, g, t, 0)
}
fn apart_call(mut f: Front, mut g: Low, n: int, t: int, c: int) -> int {
    let node = g.th.a.d[t]
    let old = act_enter(g, g.th.b.d[t])
    let fty = cty(f, g, f.lo.ty.d[f.ast.d.d[node]])
    act_enter(g, old)
    let e = env_value(f, g, t, ENV_LEND())
    let base = slot_new(g, max2(env_size(f, g, e), 8), 16)
    env_fill(f, g, e, base, 0 - 1, n)
    return cl_address(f, g, c, fty, inst_addr(g, body_inst(f, g, node, e, fty)), base, CM_NONE(), 0 - 1)
}
