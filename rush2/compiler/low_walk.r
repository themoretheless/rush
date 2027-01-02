// State of the walk over the tree: activations, variables, the types of the present instance, trap sites, messages. Design: docs/lower.md
//
// An activation is one body that is being walked: the function that is made, a function or closure expanded into it, a constant.
// Every variable of an activation has a row in `vr`; what stands there is a place (low_place.r): its parts in g.cur, or another
// place it is a second name for.

struct Vars { ty: Ints, pl: Ints }      // concrete type; place, -1 = not declared yet

struct Acts {
    d: Ints,                            // declaration the body belongs to
    clo: Ints,                          // node of the closure or 0
    pars: Ints, args: Ints,             // generic parameters and the types in their place (lists of f.ty)
    up: Ints,                           // closures: the activation that made them, otherwise -1
    snap: Ints,                         // closures: variables whose values were kept when it was made: start in caps, 0 = none
    base: Ints,                         // first of its variables
    ret: Ints, rty: Ints,               // destination and type of its result
    from: Ints, depth: Ints,            // activation of the caller, number of expansions around it
    at: Ints,                           // node of the call
    acc: Ints,                          // accumulators of the loops around it: low_acc.r
    ctx: Ints,                          // its context (rir.r) + 1, 0 = not made yet
    seg: Ints                           // pairs: from this instruction on that activation is walked
}

// From one number to another; no key is 0
struct Imap { key: i64_buf, val: i64_buf, n: int }

struct Walk {
    vr: Vars, ac: Acts, pl: PlaceRows, ds: Dests, sp: Splits, lp: Rounds, fa: Facts, ist: Insts, me: Mem,
    act: int, pars: int, args: int,     // the present activation and its types
    mode: int,                          // 0 = scalars; other forms of a value (lanes) are made by the same functions
    dbg: int,                           // 1 = clauses are tested
    tc: Ints,                           // remembered substitutions
    caps: Ints,                         // see Acts.snap: number of pairs, then (variable, row)
    ends: Ints,                         // variables (rows of vr) of the blocks that are open, for the event at their end
    ar: Ints,                           // arguments of the calls that are being prepared
    kept: Ints,                         // values computed before their turn: node, activation, value
    w2: Ints, wk: Ints,                 // scratch
    out: Ints, real: int,               // answers of trait_call: see fn_real
    lib: Ints,                          // functions of the library: LF_* in low_eq.r
    ck: Check,                          // the checker, for bodies of the library that nobody has asked for yet
    pmut: int,                          // 1 = names of patterns are second names for places
    stat: int,                          // variable of the trace for constant memory, -1 = none yet
    sites: Imap, texts: Imap, ndata: int,   // trap sites by node and kind; data by literal; number of the last data name
    bad: int,                           // 1 = something that must not happen was reported
    ext: Ext                            // state of the parts with files of their own
}

struct Ext { sums: Sums, tasks: Tasks, consts: Consts, env: Envs, tabs: DynTabs, shares: Shares, say: Says, lanes: SimdState,
             sizes: Ints,             // dimensions bound on entry: activation, parameter, axis, size, name
             written: Ints,           // place, expression (0 for a containing layer, -type for a mutable parameter)
             shapes: Imap }                                      // low_simd.r, low_acc.r, low_task.r, consts.r, low_env.r, low_dyn.r, low_res.r, low_clause.r; low_fused.r: function and types, 1 = another shape, 2 = field by field

fn key_mix(key: int) -> int {
    let h = ((key & 2147483647) * 40503) ^ (((key >> 31) & 2147483647) * 2654435)
    return (h ^ (h >> 17)) & 1152921504606846975
}
fn imap_new(cap: int) -> Imap { return Imap { key: i64_buf(cap), val: i64_buf(cap), n: 0 } }

fn imap_slot(t: Imap, key: int) -> int {
    let mask = len(t.key) - 1
    mut p = key_mix(key) & mask
    while t.key[p] != 0 && t.key[p] != key { p = (p + 1) & mask }
    return p
}
fn imap_get(t: Imap, key: int) -> int { return t.val[imap_slot(t, key)] }        // 0 = not there
fn imap_put(mut t: Imap, key: int, val: int) {
    if t.n * 2 >= len(t.key) { imap_grow(t) }
    let p = imap_slot(t, key)
    if t.key[p] == 0 { t.n += 1 }
    t.key[p] = key
    t.val[p] = val
}
fn imap_grow(mut t: Imap) {
    mut u = imap_new(len(t.key) * 2)
    mut i = 0
    while i < len(t.key) {
        if t.key[i] != 0 {
            let p = imap_slot(u, t.key[i])
            u.key[p] = t.key[i]
            u.val[p] = t.val[i]
        }
        i += 1
    }
    t.key = u.key
    t.val = u.val
}

fn acts_new() -> Acts {
    return Acts { d: ints_new(64), clo: ints_new(64), pars: ints_new(64), args: ints_new(64), up: ints_new(64), snap: ints_new(64), base: ints_new(64),
                  ret: ints_new(64), rty: ints_new(64), from: ints_new(64), depth: ints_new(64), at: ints_new(64), acc: ints_new(64), ctx: ints_new(64), seg: ints_new(64) }
}

fn walk_new(mut f: Front) -> Walk {
    mut w = Walk {
        vr: Vars { ty: ints_new(256), pl: ints_new(256) }, ac: acts_new(), pl: places_new(), ds: dests_new(), sp: splits_new(), lp: rounds_new(),
        fa: facts_new(), ist: insts_new(), me: mem_new(),
        act: 0 - 1, pars: 0, args: 0, mode: 0, dbg: 0, tc: ints_new(12288), caps: ints_new(64), ends: ints_new(16), ar: ints_new(64),
        kept: ints_new(64), w2: ints_new(256), wk: ints_new(256), out: ints_new(8), real: 0, lib: ints_new(8), ck: check_new(f), pmut: 0, stat: 0 - 1,
        sites: imap_new(1024), texts: imap_new(256), ndata: 0, bad: 0, ext: Ext { sums: sums_new(), tasks: tasks_new(), consts: consts_new(), env: envs_new(), tabs: dtabs_new(), shares: shares_new(), say: says_new(f), lanes: simd_state(), sizes: ints_new(32), written: ints_new(16), shapes: imap_new(64) } }
    ints_fill(w.tc, 12288, 0)
    ints_push(w.caps, 0)
    return w
}

fn low_new(mut f: Front) -> Low {
    return Low { m: ir_new(), l: lays_new(), vp: ints_new(1024), cur: ints_new(256), jr: ints_new(1024), js: ints_new(256), jtop: 0 - 1,
                 j: joins_new(), lo: loops_new(), th: things_new(), lz: lazy_new(), ro: roots_new(), dead: 0, seen: ints_new(256), stamp: 0,
                 w: ints_new(1024), from: 0, moved: 0, t: mt_make(), s: walk_new(f) }
}

// The tables that belong to one function are empty again
fn walk_begin(mut g: Low) {
    simd_begin(g)
    g.s.vr.ty.n = 0 ; g.s.vr.pl.n = 0
    g.s.ac.d.n = 0 ; g.s.ac.clo.n = 0 ; g.s.ac.pars.n = 0 ; g.s.ac.args.n = 0 ; g.s.ac.up.n = 0 ; g.s.ac.snap.n = 0 ; g.s.ac.base.n = 0
    g.s.ac.ret.n = 0 ; g.s.ac.rty.n = 0 ; g.s.ac.from.n = 0 ; g.s.ac.depth.n = 0 ; g.s.ac.at.n = 0 ; g.s.ac.acc.n = 0 ; g.s.ac.ctx.n = 0 ; g.s.ac.seg.n = 0
    g.s.act = 0 - 1
    g.s.pars = 0
    g.s.args = 0
    g.s.caps.n = 1
    g.s.ends.n = 0
    g.s.ar.n = 0
    g.s.kept.n = 0
    g.s.ext.sizes.n = 0
    g.s.ext.written.n = 0
    g.s.w2.n = 0
    g.s.wk.n = 0
    g.s.pmut = 0
    g.s.stat = 0 - 1
    places_begin(g)
    splits_begin(g)
    rounds_begin(g)
    sums_begin(g)
    tasks_begin(g)
    shares_begin(g)
    envs_begin(g)
}

// ---- mistakes of the compiler ---------------------------------------------------------------------------------------
// Something that the passes before must have excluded. The walk goes on with values that mean nothing; the driver stops
fn ice(mut f: Front, mut g: Low, s: str, n: int) {
    if g.s.bad == 1 { return }
    g.s.bad = 1
    err(f, 900, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "mistake in the compiler: ")
    say(f, s)
}

// Something the author can repair but only the lowering sees
fn low_err(mut f: Front, mut g: Low, code: int, n: int) -> int {
    g.s.bad = 1
    return err(f, code, f.ast.at.d[n], f.ast.to.d[n])
}

// ---- types ----------------------------------------------------------------------------------------------------------------
// A type of the tree as it is in the present instance
fn cty(mut f: Front, mut g: Low, ty0: int) -> int {
    mut ty = ty0
    if (f.ty.flags.d[ty] & TF_VAR()) != 0 {
        // A constant that nothing gave a type, like the 2 in [0.0; 2 * H]: int or f64
        ty = ty_head(f.ty, ty)
        if f.ty.kind.d[ty] == K_VAR() { return if f.ty.vclass.d[f.ty.a.d[ty]] == VC_FLOAT() { TY_F64() } else { TY_INT() } }
    }
    if (f.ty.flags.d[ty] & 3) == 0 { return ty }
    if g.s.args == 0 { return ty_head(f.ty, ty) }
    let p = ((ty * 31 + g.s.args * 7) & 4095) * 3
    if g.s.tc.d[p] == ty && g.s.tc.d[p + 1] == g.s.args { return g.s.tc.d[p + 2] }
    let r = ty_subst(f.ty, ty, g.s.pars, g.s.args)
    g.s.tc.d[p] = ty
    g.s.tc.d[p + 1] = g.s.args
    g.s.tc.d[p + 2] = r
    return r
}
fn ctl(mut f: Front, mut g: Low, list: int) -> int {
    if list == 0 || g.s.args == 0 { return list }
    return tl_subst(f.ty, list, g.s.pars, g.s.args)
}

// The type a node makes, and the type its parent sees
fn ty_of(mut f: Front, mut g: Low, n: int) -> int { return cty(f, g, f.ast.ty.d[n]) }
fn ty_after(mut f: Front, mut g: Low, n: int) -> int {
    let v = f.ast.cv.d[n]
    if v == 0 { return ty_made(f, g, n) }
    return cty(f, g, v >> 32)
}
// A call may give a place (`-> mut T`); what is around it sees the T there. Where a type parameter stands for `mut T`, the value stays an address
fn gives_place(f: Front, n: int) -> bool { return f.ast.k.d[n] == N_CALL() && f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[n])] == K_MUT() }
fn ty_made(mut f: Front, mut g: Low, n: int) -> int {
    let ty = cty(f, g, f.ast.ty.d[n])
    if gives_place(f, n) { return ty_head(f.ty, f.ty.a.d[ty]) }
    return ty
}

// The row of the layout of a concrete type
fn row(mut f: Front, mut g: Low, ty: int) -> int {
    if ty < g.l.row.n { if g.l.row.d[ty] > 0 { return g.l.row.d[ty] } }
    let r = lay(f, g.l, ty)
    // x.d[row(f, g, ty)] finds the address of the table before this function runs. So tables grow here, ahead of time and with the new row in the
    // old one, whose address may be what the caller holds
    if g.l.r.ty.n + 2048 > len(g.l.r.ty.d) { lays_room(g.l, 4096) }
    if g.l.bad != 0 {
        if g.s.bad == 0 {
            let at = if g.s.act >= 0 { f.de.node.d[g.s.ac.d.d[g.s.act]] } else { 0 }
            if g.l.bad < 0 { ice(f, g, "an array still has a symbolic length when computing its layout", at) }
            else {
                low_err(f, g, 510, at)
                say(f, "the type ")
                say_ty(f, g.l.bad)
                say(f, " has no end: each value would contain another, larger one")
            }
        }
        g.l.bad = 0
    }
    return r
}
// A table is read only when the row is made: x.d[row(f, g, ty)] would take the table from before (tools/growcheck.py)
fn row_of_align(mut f: Front, mut g: Low, ty: int) -> int { let r = row(f, g, ty) ; return g.l.r.align.d[r] }
fn row_of_at(mut f: Front, mut g: Low, ty: int) -> int { let r = row(f, g, ty) ; return g.l.r.at.d[r] }
fn row_of_bits(mut f: Front, mut g: Low, ty: int) -> int { let r = row(f, g, ty) ; return g.l.r.bits.d[r] }
fn row_of_fs(mut f: Front, mut g: Low, ty: int) -> int { let r = row(f, g, ty) ; return g.l.r.fs.d[r] }
fn row_of_mem(mut f: Front, mut g: Low, ty: int) -> int { let r = row(f, g, ty) ; return g.l.r.mem.d[r] }
fn row_of_nf(mut f: Front, mut g: Low, ty: int) -> int { let r = row(f, g, ty) ; return g.l.r.nf.d[r] }
fn row_of_size(mut f: Front, mut g: Low, ty: int) -> int { let r = row(f, g, ty) ; return g.l.r.size.d[r] }
fn row_of(mut f: Front, mut g: Low, n: int) -> int { return row(f, g, ty_of(f, g, n)) }

fn ty_kind(f: Front, ty: int) -> int { return f.ty.kind.d[ty] }
fn ty_arg(f: Front, ty: int, i: int) -> int { return tl_at(f.ty, f.ty.b.d[ty], i) }
fn of_lang(f: Front, ty: int, item: int) -> bool { return f.ty.kind.d[ty] == K_NOM() && f.ty.a.d[ty] == lang_of(f, item) && lang_of(f, item) != 0 }

// ---- activations --------------------------------------------------------------------------------------------------------------
fn upto(mut v: Ints, n: int) { while v.n < n { ints_push(v, 0) } }

// A new activation of declaration d with the types `args`; it is not entered yet. clo, up: for closures
fn act_new(mut f: Front, mut g: Low, d: int, args: int, clo: int, up: int) -> int {
    let a = ints_push(g.s.ac.d, d)
    ints_push(g.s.ac.clo, clo)
    ints_push(g.s.ac.args, args)
    ints_push(g.s.ac.pars, if up >= 0 { g.s.ac.pars.d[up] } else if d == 0 { 0 } else { fn_pars(f, d) })
    ints_push(g.s.ac.up, up)
    ints_push(g.s.ac.snap, 0)
    ints_push(g.s.ac.base, g.s.vr.ty.n)
    ints_push(g.s.ac.ret, 0)
    ints_push(g.s.ac.rty, TY_UNIT())
    ints_push(g.s.ac.from, g.s.act)
    ints_push(g.s.ac.depth, if g.s.act >= 0 { g.s.ac.depth.d[g.s.act] + 1 } else { 0 })
    ints_push(g.s.ac.at, 0)
    ints_push(g.s.ac.ctx, 0)
    ints_push(g.s.ac.acc, acc_mark(g))
    scan_need(f, g, d)
    let n = if clo == 0 { g.s.fa.nloc.d[d] } else { g.s.fa.nclo.d[f.ast.d.d[clo]] }
    for i in irange(0, n) {
        ints_push(g.s.vr.ty, 0)
        ints_push(g.s.vr.pl, 0 - 1)
    }
    return a
}

// Makes activation a the present one; the answer goes to act_back later
fn act_enter(mut g: Low, a: int) -> int {
    let old = g.s.act
    g.s.act = a
    ints_push(g.s.ac.seg, g.m.ins.n)
    ints_push(g.s.ac.seg, a)
    g.s.pars = if a >= 0 { g.s.ac.pars.d[a] } else { 0 }
    g.s.args = if a >= 0 { g.s.ac.args.d[a] } else { 0 }
    return old
}

// ---- variables --------------------------------------------------------------------------------------------------------------------
// Who owns the variables of activation a: 0 = its declaration, or 0 - number of a closure
fn act_key(f: Front, g: Low, a: int) -> int {
    let c = g.s.ac.clo.d[a]
    return if c == 0 { 0 } else { 0 - f.ast.d.d[c] }
}

// The row of variable v as the present activation sees it
fn var_row(mut f: Front, mut g: Low, v: int) -> int {
    if g.s.ext.consts.near.n > 0 {
        let known = kv_near(g, v)
        if known >= 0 { return known }
    }
    let own = f.lo.own.d[v]
    mut a = g.s.act
    mut k = act_key(f, g, a)
    while k != own {
        let s = g.s.ac.snap.d[a]
        if s != 0 {
            for i in irange(0, g.s.caps.d[s]) { if g.s.caps.d[s + 1 + 2 * i] == v { return g.s.caps.d[s + 2 + 2 * i] } }
        }
        a = g.s.ac.up.d[a]
        if a < 0 {
            ice(f, g, "a variable is used outside of its function", f.lo.node.d[v])
            return g.s.ac.base.d[g.s.act]
        }
        k = act_key(f, g, a)
    }
    return g.s.ac.base.d[a] + g.s.fa.slot.d[v]
}

// A new row that belongs to no local name: a variable kept for a closure, a hidden one
fn var_extra(mut g: Low, ty: int, pl: int) -> int {
    ints_push(g.s.vr.ty, ty)
    return ints_push(g.s.vr.pl, pl)
}

// Declares variable v of type ty with parts of its own, undefined at first
// Where the parts of a variable are: registers, or a slot when somebody takes its address
fn var_room(mut g: Low, v: int, w: int, ty: int) -> int {
    if has_addr(g, v) && !row_mem(g, w) && g.dead == 0 { return place_at(g, slot_new(g, max2(g.l.r.size.d[w], 8), max2(g.l.r.align.d[w], 8)), 0 - 1, 0, 0, w, ty) }
    return place_cur(g, cur_new(g, lay_parts(g, w)), w, ty)
}
fn row_mem(g: Low, w: int) -> bool { return g.l.r.mem.d[w] == 1 }

fn var_make(mut f: Front, mut g: Low, v: int, ty: int, n: int) -> int {
    let r = var_row(f, g, v)
    g.s.vr.ty.d[r] = ty
    let w = row(f, g, ty)
    let p = var_room(g, v, w, ty)
    let x = mem_var(f, g, MK_LOCAL(), ty, n, f.lo.name.d[v])
    mem_turns(g, x, 1)
    place_hold(g, p, x, 0, 0)
    g.s.vr.pl.d[r] = p
    if x >= 0 { ints_push(g.s.ends, r) }
    return p
}

// Declares variable v as another name for place p
fn var_alias(mut f: Front, mut g: Low, v: int, ty: int, p: int) {
    let r = var_row(f, g, v)
    g.s.vr.ty.d[r] = ty
    g.s.vr.pl.d[r] = p
}

// ---- trap sites and positions ---------------------------------------------------------------------------------------------------------
// Position in the form of the back end: file (a name of g.m), line, column
fn pos_of(mut f: Front, mut g: Low, place: int) -> int {
    let at = place_told(f, place)
    let l = line_row(f, at)
    let i = file_of(f, at)
    let nm = f.src.names.d[i]
    let file = name_of(g.m.names, f.nm.text.d, f.nm.start.d[nm], f.nm.size.d[nm])
    return pos_make(file, l - f.src.lf.d[i] + 1, min2(at - f.src.lines.d[l] + 1, 65535))
}

fn src_name(mut f: Front, mut g: Low, n: int) -> int {
    let at = f.ast.at.d[n]
    return name_of(g.m.names, f.src.text.d, at, max2(0, min2(f.ast.to.d[n] - at, 80)))
}

// Where the author sees node n: a mistake inside of the library is one of the call that led there
fn node_seen(mut f: Front, g: Low, n: int) -> int {
    mut x = n
    mut a = g.s.act
    while a >= 0 {
        if pkg_of(f, g.s.ac.d.d[a]) != 1 || g.s.ac.at.d[a] == 0 { return x }
        x = g.s.ac.at.d[a]
        a = g.s.ac.from.d[a]
    }
    return x
}

// The site of a check of a certain kind at node n; the same one for all copies of the code
fn site_at(mut f: Front, mut g: Low, kind: int, n0: int) -> int {
    let n = node_seen(f, g, n0)
    // A check that is proved and kept all the same has a place of its own
    let sure = b2i(g.s.ext.say.sure == n0 * 32 + goal_of(kind) + 1)
    g.s.ext.say.sure = 0
    let key = n * 32 + kind + 1 + (sure << 44)
    let old = imap_get(g.s.sites, key)
    if old != 0 { return old - 1 }
    let s = site_made(f, g, kind, n, src_name(f, g, n))
    if n == n0 { site_names(f, g, s, n) }
    if sure == 1 { ints_push(g.s.ext.say.sites, s) }
    imap_put(g.s.sites, key, s + 1)
    return s
}
// A failure with a text of its own (a name of g.m) in the place of the source
fn site_text(mut f: Front, mut g: Low, kind: int, n0: int, text: int) -> int {
    let n = node_seen(f, g, n0)
    let key = (1 << 61) + ((n * 32 + kind) << 28) + text
    let old = imap_get(g.s.sites, key)
    if old != 0 { return old - 1 }
    let s = site_made(f, g, kind, n, text)
    imap_put(g.s.sites, key, s + 1)
    return s
}
fn site_made(mut f: Front, mut g: Low, kind: int, n: int, text: int) -> int {
    let p = pos_of(f, g, f.ast.at.d[n])
    return site_new(g.m, kind, pos_file(p), pos_line(p), pos_col(p), text)
}

// The operands of a check that are names or fields: the message tells their values
fn site_names(mut f: Front, mut g: Low, s: int, n: int) {
    let k = f.ast.k.d[n]
    if k == N_BIN() {
        g.m.sites.left.d[s] = plain_name(f, g, f.ast.b.d[n])
        g.m.sites.right.d[s] = plain_name(f, g, f.ast.c.d[n])
    }
    if k == N_INDEX() {
        let list = f.ast.b.d[n]
        if list_len(f.ast, list) == 1 { g.m.sites.left.d[s] = plain_name(f, g, list_at(f.ast, list, 0)) }
        let o = plain_name(f, g, f.ast.a.d[n])
        if o != 0 {
            mut b = bytes_new(64)
            put_name(b, g.m.names, o)
            put_str(b, ".len")
            g.m.sites.right.d[s] = name_of(g.m.names, b.d, 0, b.n)
        }
    }
}
fn plain_name(mut f: Front, mut g: Low, n: int) -> int {
    mut x = n
    while f.ast.k.d[x] == N_FIELD() || f.ast.k.d[x] == N_TUPAT() { x = f.ast.a.d[x] }
    if f.ast.k.d[x] != N_NAME() { return 0 }
    return src_name(f, g, n)
}

// Context of the code of activation a: the calls it was expanded from. 0 = it is the function itself
fn act_context(mut f: Front, mut g: Low, a: int) -> int {
    if a < 0 { return 0 }
    if g.s.ac.ctx.d[a] != 0 { return g.s.ac.ctx.d[a] - 1 }
    let n = g.s.ac.at.d[a]
    let from = g.s.ac.from.d[a]
    mut c = 0
    if n != 0 && from >= 0 {
        let up = act_context(f, g, from)
        let d = g.s.ac.d.d[a]
        c = context_new(g.m, pos_within(pos_of(f, g, f.ast.at.d[n]), up), name_of(g.m.names, f.nm.text.d, f.nm.start.d[f.de.name.d[d]], f.nm.size.d[f.de.name.d[d]]))
    }
    g.s.ac.ctx.d[a] = c + 1
    return c
}

// While a function is walked, the position of an instruction is the number of a node. Only calls, checks and heads of loops need a
// real one, with the calls from which the code was expanded
fn pos_fix(mut f: Front, mut g: Low) {
    mut last = 0
    mut place = 0
    mut act = 0 - 1
    mut was = 0 - 2
    mut s = 0
    for v in irange(g.from, g.m.ins.n) {
        while s < g.s.ac.seg.n && g.s.ac.seg.d[s] <= v { act = g.s.ac.seg.d[s + 1] ; s += 2 }
        mut n = g.m.ins.pos[v]
        if n != 0 {
            let op = g.m.ins.op[v]
            let head = op == O_PHI() && (f.ast.k.d[n] == N_FOR() || f.ast.k.d[n] == N_WHILE() || f.ast.k.d[n] == N_LOOP())
            mut a = act
            // The site of a check in the library is that of the call in the program (node_seen)
            if op < O_CALL() || op > O_CALLX() {
                while a >= 0 {
                    if pkg_of(f, g.s.ac.d.d[a]) != 1 || g.s.ac.at.d[a] == 0 { break }
                    n = g.s.ac.at.d[a]
                    a = g.s.ac.from.d[a]
                }
            }
            if op >= O_CALL() && op <= O_CALLX() || op >= O_SADDT() && op <= O_UMULT() || op == O_CHKIDX() || op == O_CHK() || op == O_TRAP() || op == O_CHKQC() || head || g.m.dense == 1 {
                if n != last || a != was {
                    last = n
                    was = a
                    place = pos_within(pos_of(f, g, f.ast.at.d[n]), act_context(f, g, a))
                }
                g.m.ins.pos[v] = place
            } else { g.m.ins.pos[v] = 0 }
        }
    }
}
