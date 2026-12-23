// The order in which bodies are proved, and reports (oblig.r).

fn SM_NEW() -> int { return 0 }
fn SM_VISIT() -> int { return 1 }      // the functions it calls are looked at first
fn SM_OPEN() -> int { return 2 }       // being walked; its own promises count for the calls of itself
fn SM_WEAK() -> int { return 3 }       // the same without that
fn SM_DONE() -> int { return 4 }

// Steps of the prover for one body, nodes of other bodies that may be walked for it
fn ST_BODY() -> int { return 400000 }
fn ND_BODY() -> int { return 6000 }

// ---- one body -------------------------------------------------------------------------------------------------------------
fn prove_body(mut f: Front, mut o: Ob, d: int) {
    while o.sm.st.n <= d { ints_push(o.sm.st, 0) }
    if o.sm.st.d[d] != SM_NEW() { return }
    let k = f.de.kind.d[d]
    let body = if k == D_FN() || k == D_TEST() || k == D_BENCH() { dec(f.ast, f.de.node.d[d], R_BODY()) } else { 0 }
    if body == 0 || f.de.state.d[d] < 4 { o.sm.st.d[d] = SM_DONE() ; return }
    if o.sm.full == 0 && o.sm.begun == 0 {
        // Bodies with clauses first, and what they call with them; for all others a quick walk is enough
        o.sm.begun = 1
        ob_said(f, o)
        for e in irange(1, f.de.kind.n) { if (f.de.kind.d[e] == D_FN() || f.de.kind.d[e] == D_TEST()) && f.de.state.d[e] >= 4 && pkg_of(f, e) != 1 { if ob_needs(f, o, e) { prove_body(f, o, e) } } }
        if o.sm.st.d[d] != SM_NEW() { return }
    }
    let lean = o.sm.full == 0 && o.sm.force == 0 && !ob_needs(f, o, d)
    o.sm.st.d[d] = SM_VISIT()
    if !lean {
        let every = o.sm.every
        let force = o.sm.force
        if im_flagged(f, d) { o.sm.every = 1 }
        o.sm.force = 1
        ob_callees(f, o, d, body)
        o.sm.every = every
        o.sm.force = force
    }
    o.sm.lean = b2i(lean)
    o.sm.from = o.go.key.n
    o.sm.own = 0
    o.sm.st.d[d] = SM_OPEN()
    ob_walk(f, o, d, body)
    if o.sm.own != 0 && !ob_keeps_word(f, o, d) {
        // It relied on its own promise, and that is not true for every call: once more without it
        ob_answers_cut(o, o.sm.from)
        o.sm.st.d[d] = SM_WEAK()
        ob_walk(f, o, d, body)
    }
    ob_poisoned(f, o)
    im_note(o, d)
    ob_errors(f, o, d)
    tl_done(f, o, d)
    o.sm.st.d[d] = SM_DONE()
}

// Which parts of the text have such a loop or call? One look at the table of nodes
fn ob_said(f: Front, mut o: Ob) {
    // The library stands in front of the program and is not asked about: its nodes are passed by their places alone
    mut start = f.src.text.n
    for d in irange(1, f.de.kind.n) { if f.de.node.d[d] != 0 { if f.ast.at.d[f.de.node.d[d]] < start { if pkg_of(f, d) != 1 { start = f.ast.at.d[f.de.node.d[d]] } } } }
    for x in irange(1, f.ast.k.n) { if f.ast.at.d[x] >= start {
        let k = f.ast.k.d[x]
        mut has = false
        if k == N_FOR() || k == N_WHILE() || k == N_LOOP() {
            let rec = if k == N_FOR() { f.ast.d.d[x] } else { f.ast.b.d[x] }
            if rec > 0 { has = loop_rec(f.ast, rec, L_INV()) != 0 || loop_rec(f.ast, rec, L_DEC()) != 0 || ob_is_par(f, rec) }
        }
        let rf = f.ast.rf.d[x]
        if rk(rf) == RK_DECL() || rk(rf) == RK_METHOD() { if ob_is_strict(f, rnum(rf)) { has = true } }
        if has {
            let at = f.ast.at.d[x] >> 8
            while o.sm.said.n <= at { ints_push(o.sm.said, 0) }
            o.sm.said.d[at] += 1
        }
    } }
    for i in irange(1, o.sm.said.n) { o.sm.said.d[i] += o.sm.said.d[i - 1] }
}
// How many of them stand in the blocks before the one of place `at`, and in it when `with`
fn ob_said_to(o: Ob, at: int, with: bool) -> int {
    let b = min2((at >> 8) - b2i(!with), o.sm.said.n - 1)
    return if b < 0 { 0 } else { o.sm.said.d[b] }
}

// Does somebody want more from body d than a quick walk? Clauses of its own or of its trait, invariants and measures of loops, and calls of functions
// whose `requires` nobody tests
fn ob_needs(mut f: Front, mut o: Ob, d: int) -> bool {
    if list_len(f.ast, ob_clauses(f, d)) > 0 || ob_is_strict(f, d) { return true }
    let g = im_of(f, d)
    if g != 0 { if list_len(f.ast, ob_clauses(f, g)) > 0 { return true } }
    let body = dec(f.ast, f.de.node.d[d], R_BODY())
    if ob_said_to(o, f.ast.to.d[body], true) == ob_said_to(o, f.ast.at.d[body], false) { return false }
    let base = o.sm.todo.n
    ints_push(o.sm.todo, body)
    mut needs = false
    while o.sm.todo.n > base && !needs {
        o.sm.todo.n -= 1
        let x = o.sm.todo.d[o.sm.todo.n]
        let k = f.ast.k.d[x]
        let rec = if k == N_FOR() { f.ast.d.d[x] } else if k == N_WHILE() || k == N_LOOP() { f.ast.b.d[x] } else { 0 }
        if rec != 0 { needs = loop_rec(f.ast, rec, L_INV()) != 0 || loop_rec(f.ast, rec, L_DEC()) != 0 || ob_is_par(f, rec) }
        let rf = f.ast.rf.d[x]
        if rk(rf) == RK_DECL() || rk(rf) == RK_METHOD() { if ob_is_strict(f, rnum(rf)) { needs = true } }
        kids(f.ast, o.sm.todo, x)
    }
    o.sm.todo.n = base
    return needs
}

// Functions whose promises matter in this body come first. Those that call each other do not rely on promises that are not proved yet
fn ob_callees(mut f: Front, mut o: Ob, d: int, body: int) {
    if o.sm.nest > 400 { return }
    let base = o.sm.todo.n
    ints_push(o.sm.todo, body)
    let mark = o.sm.found.n
    while o.sm.todo.n > base {
        o.sm.todo.n -= 1
        let x = o.sm.todo.d[o.sm.todo.n]
        let rf = f.ast.rf.d[x]
        if rk(rf) == RK_DECL() || rk(rf) == RK_METHOD() {
            let g = rnum(rf)
            if f.de.kind.d[g] == D_FN() { if ob_has_clause(f, g, CL_ENSURES()) || o.sm.every != 0 || tl_wants(f, o, g, d) { ints_push(o.sm.found, g) } }
        }
        kids(f.ast, o.sm.todo, x)
    }
    let end = o.sm.found.n
    o.sm.nest += 1
    for i in irange(mark, end) { prove_body(f, o, o.sm.found.d[i]) }
    o.sm.nest -= 1
    o.sm.found.n = mark
}

fn ob_walk(mut f: Front, mut o: Ob, d: int, body: int) {
    ob_reset(o)
    o.sm.meas = 0 - 1
    if o.p.ce.past.on {
        // Certificates of earlier builds stand under the name of the function
        o.sm.text.n = 0
        obs_fn_name(o.sm.text, f, d)
        pv_name(o.p, 0, hash_bytes(o.sm.text.d, 0, o.sm.text.n, 48271))
    }
    o.x.steps = if o.sm.lean != 0 { ST_BODY() / 100 } else { ST_BODY() }
    o.x.nodes = if o.sm.lean != 0 { ND_BODY() / 6 } else { ND_BODY() }
    o.x.top = d
    o.x.strict = b2i(ob_is_strict(f, d))
    ob_act_enter(o, ob_act_new(f, o, d, 0))
    o.x.rt = ty_head(f.ty, info(f, d, I_RESULT()))
    let first = info(f, d, I_LOCALS())
    let np = if f.de.kind.d[d] == D_FN() { info(f, d, I_NPAR()) } else { list_len(f.ast, dec(f.ast, f.de.node.d[d], R_PARAMS())) }
    for i in irange(0, np) {
        let v = ob_fresh(o, ty_head(f.ty, f.lo.ty.d[first + i]), ob_name(o, NK_LOCAL(), first + i, 0))
        o.cur.d[i] = v
        o.ent.d[i] = v
    }
    im_demands(f, o, d)
    ob_entry(f, o, d)
    o.sm.given = o.x.strict
    for j in irange(0, np) { ob_received(f, o, o.cur.d[j], 3) }
    o.sm.given = 0
    let v = ob_expr(f, o, body)
    if o.x.dead == 0 { ob_leave_fn(f, o, body, if o.x.rt == TY_UNIT() { ob_unit(o) } else { v }) }
}

// What `requires` says holds in the body: tested at the entry, owed by every caller of a prove fn, or known to nobody for sure
fn ob_entry(mut f: Front, mut o: Ob, d: int) {
    let list = ob_clauses(f, d)
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_REQUIRES() {
            let e = f.ast.c.d[c]
            let x = ob_clause(f, o, e)
            if o.x.strict != 0 || ob_cheap(f, o, e) { ob_fact(o, x) } else {
                let claim = ob_claim(f, o, e)
                o.x.own = ob_and(o, o.x.own, claim)
                ob_soft(o, x)
            }
        }
    }
}

// Is every promise of d that nobody tests proved?
fn ob_keeps_word(mut f: Front, mut o: Ob, d: int) -> bool {
    let list = ob_clauses(f, d)
    for i in irange(0, list_len(f.ast, list)) {
        let c = list_at(f.ast, list, i)
        if f.ast.a.d[c] == CL_ENSURES() {
            let out = outcome(o, f.ast.c.d[c], GO_ENSURES())
            if out != OUT_PROVED() && (out != OUT_KEPT() || ob_is_strict(f, d) || (o.sm.tests & BT_ENSURES()) == 0) { return false }
        }
    }
    return true
}

// Takes back the answers from number `from` on
fn ob_answers_cut(mut o: Ob, from: int) {
    while o.go.key.n > from {
        let i = o.go.key.n - 1
        let p = go_slot(o.go, o.go.key.d[i])
        o.go.slots[p] = 0
        o.go.key.n = i
        o.go.val.n = i
        o.go.who.n = i
    }
}

// Closures that could not be walked wherever they run: nothing in them counts as decided
fn ob_poisoned(f: Front, mut o: Ob) {
    for i in irange(0, o.poison.n) {
        let c = o.poison.d[i]
        for j in irange(o.sm.from, o.go.key.n) {
            let n = o.go.key.d[j] / 32
            if f.ast.at.d[n] >= f.ast.at.d[c] && f.ast.to.d[n] <= f.ast.to.d[c] { o.go.val.d[j] = OUT_KEPT() }
        }
    }
}

// ---- words ------------------------------------------------------------------------------------------------------------------------
fn go_word(k: int) -> str {
    if k == GO_INDEX() { return "index" }
    if k == GO_SLICE() { return "slice" }
    if k == GO_CUT() { return "cut" }
    if k == GO_OVER() { return "overflow" }
    if k == GO_DIV0() { return "division" }
    if k == GO_SHIFT() { return "shift" }
    if k == GO_UNWRAP() { return "unwrap" }
    if k == GO_CONVERT() { return "convert" }
    if k == GO_REQUIRES() || k == GO_OWED() || k == GO_MUST() { return "requires" }
    if k == GO_ENSURES() { return "ensures" }
    if k == GO_INV() { return "invariant" }
    if k == GO_DEC() { return "decreases" }
    if k == GO_ASSERT() { return "assert" }
    if k == GO_APART() { return "apart" }
    if k == GO_REACH() { return "unreachable" }
    if k == GO_COUNT() { return "count" }
    if k == GO_CALM() { return "calm" }
    if k == GO_WORD() { return "word" }
    return "?"
}

fn outcome_word(k: int) -> str {
    if k == OUT_PROVED() { return "proved" }
    if k == OUT_IF() { return "proved_if" }
    if k == OUT_HOIST() { return "hoisted" }
    if k == OUT_KEPT() { return "kept" }
    if k == OUT_REFUTED() { return "refuted" }
    if k == OUT_TRUSTED() { return "trusted" }
    if k == OUT_OPEN() { return "open" }
    return "none"
}

fn obs_fn_name(mut b: Bytes, mut f: Front, d: int) {
    let own = f.de.own.d[d]
    if own != 0 {
        if f.de.kind.d[own] == D_IMPL() { type_text(f, info(f, own, I_SELF()), b) } else { put_name(b, f.nm, f.de.name.d[own]) }
        put(b, 46)
    }
    put_name(b, f.nm, f.de.name.d[d])
}

fn obs_piece(mut b: Bytes, f: Front, n: int) {
    mut p = f.ast.at.d[n]
    while p < f.ast.to.d[n] && p < f.ast.at.d[n] + 80 && f.src.text.d[p] != 10 { put(b, f.src.text.d[p]) ; p += 1 }
    if p < f.ast.to.d[n] { put_str(b, "...") }
}

// ---- names of what is unknown ----------------------------------------------------------------------------------------------------
// Does name i belong to the value that a `mut` parameter had at the call? Behind the first change the bare name would mean another one
fn obs_was(f: Front, o: Ob, i: int) -> bool {
    mut r = i
    for t in irange(0, 6) { if r > 0 { if o.nk.d[r] == NK_PART() || o.nk.d[r] == NK_LEN() { r = o.na.d[r] } } }
    if r <= 0 { return false }
    if o.nk.d[r] != NK_LOCAL() { return false }
    let at = o.na.d[r]
    let first = info(f, o.x.top, I_LOCALS())
    return at >= first && at < first + info(f, o.x.top, I_NPAR()) && f.lo.mu.d[at] != 0
}
fn obs_name(mut b: Bytes, mut f: Front, mut o: Ob, i: int, deep: int) {
    let k = o.nk.d[i]
    let a = o.na.d[i]
    let x = o.nb.d[i]
    if k == NK_LOCAL() { put_name(b, f.nm, f.lo.name.d[a]) ; return }
    if k == NK_RESULT() { obs_piece(b, f, a) ; return }
    if k == NK_WAY() { put_str(b, "way") ; return }
    if k == NK_SLOT() { obs_slot(b, f, o, a) ; return }
    if k == NK_FUN() {
        if a == 7 { obs_fn_name(b, f, x) ; return }
        put_str(b, if a == 4 { "is_number" } else { if a == 5 { "rank" } else { "operation" } })
        return
    }
    if k == NK_ROUND() {
        let p = f.ast.a.d[a]
        if f.ast.k.d[p] == P_BIND() { put_name(b, f.nm, f.ast.a.d[p]) } else { put_str(b, "round") ; if x > 0 { put_int(b, x) } }
        return
    }
    if k == 0 || deep == 0 { put_str(b, "value") ; return }
    if a == 0 { put_str(b, "value") } else { obs_name(b, f, o, a, deep - 1) }
    if k == NK_LEN() { put_str(b, ".len()") ; return }
    put(b, 46)
    obs_part(b, f, o, x / 4096, x & 4095)
}

// The name of the variable at a slot
fn obs_slot(mut b: Bytes, mut f: Front, mut o: Ob, slot: int) {
    mut a = o.ac.base.n - 1
    while a > 0 && o.ac.base.d[a] > slot { a -= 1 }
    if a >= 0 {
        let d = o.ac.d.d[a]
        let i = slot - o.ac.base.d[a]
        if i >= 0 && i < info(f, d, I_NLOCALS()) { put_name(b, f.nm, f.lo.name.d[info(f, d, I_LOCALS()) + i]) ; return }
    }
    put_str(b, "value")
}

// The name of part k of a value of type ty
fn obs_part(mut b: Bytes, mut f: Front, mut o: Ob, ty: int, k: int) {
    let s = ob_shape(f, o, ty)
    if s == SH_RUN() { obs_part(b, f, o, ob_elem(f, o, ty), k) ; return }
    if f.ty.kind.d[ty] == K_NOM() {
        let d = f.ty.a.d[ty]
        let first = info(f, d, I_FIELDS())
        if s == SH_PARTS() { put_name(b, f.nm, f.de.pool.d[first + k * FI_SIZE() + FI_NAME()]) ; return }
        if k == 0 { put_str(b, "variant") ; return }
        for u in irange(0, info(f, d, I_NFIELDS())) {
            let at = o.sh.pool.d[o.sh.el.d[ty] + 1 + u]
            let rec = first + u * VI_SIZE()
            if k >= at && k < at + f.de.pool.d[rec + VI_NFIELDS()] { put_name(b, f.nm, f.de.pool.d[f.de.pool.d[rec + VI_FIELDS()] + (k - at) * FI_SIZE() + FI_NAME()]) ; return }
        }
    }
    put_int(b, k)
}

// A table in which name i is the text of the unknown i. numbered: the number stands behind it
fn obs_names(mut f: Front, mut o: Ob, numbered: bool) -> Names {
    mut t = Names { text: bytes_new(4096), start: ints_new(512), size: ints_new(512), hash: ints_new(16), slots: i64_buf(2), key: 1 }
    for i in irange(0, o.nk.n) {
        let at = t.text.n
        let was = o.sm.olds != 0 && obs_was(f, o, i)
        if was { put_str(t.text, "old(") }
        obs_name(t.text, f, o, i, 6)
        if was { put(t.text, 41) }
        if numbered { put(t.text, 39) ; put_int(t.text, i) }
        ints_push(t.start, at)
        ints_push(t.size, t.text.n - at)
    }
    return t
}

// Everything known at the place of goal g, and the goal: for people who work on the prover
fn obs_all(mut b: Bytes, mut f: Front, mut o: Ob, g: int) {
    let names = obs_names(f, o, true)
    let base = o.tmp.n
    mut x = o.go.at.d[g]
    while x > 0 { ints_push(o.tmp, x) ; x = o.fc.up.d[x] }
    mut i = o.tmp.n - 1
    while i >= base {
        let c = o.tmp.d[i]
        if o.fc.f.d[c] >= 0 {
            put_str(b, "    ")
            if o.fc.g.d[c] != f_true(o.p) { pv_put_term(b, o.p, o.fc.g.d[c], names) ; put_str(b, "  ==>  ") }
            pv_put_term(b, o.p, o.fc.f.d[c], names)
            put(b, 10)
        } else { put_str(b, "    head of loop ") ; put_int(b, 0 - 1 - o.fc.f.d[c]) ; put(b, 10) }
        i -= 1
    }
    o.tmp.n = base
    put_str(b, "    |- ")
    pv_put_term(b, o.p, o.go.f.d[g], names)
    put_str(b, "   ") ; put_str(b, outcome_word(o.go.out.d[g])) ; 
    // What the prover says about the goal by itself
    pv_goto(o.p, o.fc.pos.d[o.go.at.d[g]])
    let r = pv_ask(o.p, o.go.f.d[g], 20000)
    put_str(b, if r == PV_PROVED() { "  asked again: proved, " } else { if r == PV_REFUTED() { "  asked again: refuted, " } else { "  asked again: unknown, " } })
    put_int(b, o.p.spent) ; put_str(b, " steps") ; put(b, 10)
}

// What the prover tried for the heads of loops: `=` holds in every round, `x` with the number of the edge that breaks it, `?` nobody needed it
fn obs_loops(mut b: Bytes, mut f: Front, mut o: Ob) {
    let names = obs_names(f, o, true)
    for l in irange(1, o.p.lp.newest.n) {
        put_str(b, "    loop ") ; put_int(b, l) ; put(b, 10)
        mut c = o.p.lp.newest.d[l]
        while c != 0 {
            put_str(b, if o.p.fc.hd.ok.d[c] == 1 { "      =  " } else { if o.p.lp.dead.d[c] != 0 { "      x" } else { "      ?  " } })
            if o.p.fc.hd.ok.d[c] != 1 && o.p.lp.dead.d[c] != 0 { put_int(b, o.p.lp.en.d[o.p.lp.dead.d[c]]) ; put(b, 32) }
            pv_put_term(b, o.p, o.p.fc.hd.cf.d[c], names)
            put(b, 10)
            c = o.p.lp.next.d[c]
        }
    }
}


// Goal g as a statement for compiler/provetest.r, so that somebody can look at it alone
fn obs_statement(mut b: Bytes, mut f: Front, mut o: Ob, g: int) {
    mut names = obs_names(f, o, true)
    // Letters, digits, _ and ' only
    for i in irange(0, names.text.n) {
        let c = names.text.d[i]
        let ok = (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c == 39
        if !ok { names.text.d[i] = 95 }
    }
    let base = o.tmp.n
    mut x = o.go.at.d[g]
    while x > 0 { if o.fc.f.d[x] >= 0 { ints_push(o.tmp, x) } ; x = o.fc.up.d[x] }
    let end = o.tmp.n
    // Unknowns in the terms
    mut stack = ints_new(256)
    mut seen = i64_buf(o.p.t.k.n + 1)
    mut top = 0
    ints_push(stack, o.go.f.d[g])
    for j in irange(base, end) { ints_push(stack, o.fc.f.d[o.tmp.d[j]]) ; ints_push(stack, o.fc.g.d[o.tmp.d[j]]) }
    while stack.n > 0 {
        stack.n -= 1
        let t = stack.d[stack.n]
        if t > 0 && t < o.p.t.k.n {
            if seen[t] == 0 {
                seen[t] = 1
                if t > top { top = t }
                let k = o.p.t.k.d[t]
                if k == X_VAR() || k == X_FUN() { ints_push(stack, o.p.t.b.d[t]) ; ints_push(stack, o.p.t.c.d[t]) ; ints_push(stack, o.p.t.d.d[t]) } else {
                    if k != X_INT() && k != X_IDX() { ints_push(stack, o.p.t.a.d[t]) ; ints_push(stack, o.p.t.b.d[t]) ; ints_push(stack, o.p.t.c.d[t]) ; ints_push(stack, o.p.t.d.d[t]) }
                }
            }
        }
    }
    obs_fn_name(b, f, o.x.d) ; put(b, 95) ; put_int(b, g) ; put_str(b, " | proved | ")
    for t in irange(1, top + 1) {
        if seen[t] == 1 {
            let k = o.p.t.k.d[t]
            if k == X_FUN() || (k == X_VAR() && o.p.t.b.d[t] != 0) {
                put_str(b, if k == X_VAR() { "var " } else { if t_len(o.p, t) != 0 { "run " } else { "fun " } })
                pv_put_term(b, o.p, t, names)
                put(b, 32) ; pv_put_term(b, o.p, o.p.t.b.d[t], names) ; put_str(b, "..")
                if o.p.t.c.d[t] != 0 { pv_put_term(b, o.p, o.p.t.c.d[t], names) } else { put_str(b, "9223372036854775807") }
                put_str(b, " ; ")
                if k == X_FUN() { if t_len(o.p, t) != 0 { put_str(b, "len(") ; pv_put_term(b, o.p, t, names) ; put_str(b, ") == ") ; pv_put_term(b, o.p, t_len(o.p, t), names) ; put_str(b, " ; ") } }
            }
        }
    }
    mut i = end - 1
    while i >= base {
        let c = o.tmp.d[i]
        let h = o.fc.g.d[c]
        if h != f_true(o.p) { put(b, 40) ; pv_put_term(b, o.p, h, names) ; put_str(b, ") ==> (") }
        pv_put_term(b, o.p, o.fc.f.d[c], names)
        if h != f_true(o.p) { put(b, 41) }
        i -= 1
        if i >= base { put_str(b, " ; ") }
    }
    o.tmp.n = base
    put_str(b, " |- ")
    pv_put_term(b, o.p, o.go.f.d[g], names)
    put(b, 10)
}

// The answers of the body that was proved last. all: also those that are proved
fn obs_answers(mut b: Bytes, mut f: Front, o: Ob, from: int, all: bool) {
    for i in irange(from, o.go.key.n) {
        let out = o.go.val.d[i]
        if all || (out != OUT_PROVED() && out != OUT_IF() && out != OUT_TRUSTED()) {
            let n = o.go.key.d[i] / 32
            put_str(b, "  ")
            put_int(b, line_of(f, f.ast.at.d[n]))
            put_str(b, " ")
            put_str(b, outcome_word(out))
            put(b, 32)
            put_str(b, go_word(o.go.key.d[i] & 31))
            put(b, 32)
            obs_piece(b, f, n)
            put(b, 10)
        }
    }
}
