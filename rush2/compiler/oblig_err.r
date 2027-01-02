// Messages about obligations: what fails in every run that reaches it, and what a `prove fn` or the caller of one leaves open.
// Everything else that is not proved is tested where it stands and only counted.

fn ob_errors(mut f: Front, mut o: Ob, d: int) {
    // Of the library only what its author has promised (notrap, total, prove): tests/std.sh
    if pkg_of(f, d) == 1 && !ob_is_strict(f, d) { return }
    let strict = ob_is_strict(f, d)
    for i in irange(o.sm.from, o.go.key.n) {
        let n = o.go.key.d[i] / 32
        let k = o.go.key.d[i] & 31
        let out = o.go.val.d[i]
        // What nobody could show for a par loop is no mistake: it runs on one thread
        if k != GO_APART() && out != OUT_PROVED() && (out != OUT_IF() || strict || k == GO_MUST()) && out != OUT_TRUSTED() {
            // 1 = inside of `attempt`, 2 = in a test, which then fails by its name
            let tried = if er_tried(f, o, n) { 1 } else if f.de.kind.d[d] == D_TEST() { 2 } else { 0 }
            if out == OUT_KEPT() && k == GO_INDEX() && !strict && tried == 0 { er_kept_index(f, o, d, n, o.go.who.d[i]) }
            if out == OUT_REFUTED() && k != GO_DEC() && k != GO_WORD() && k != GO_CALM() { er_refuted(f, o, n, k, o.go.who.d[i], tried) } else if tried != 1 {
                if k == GO_WORD() { er_word(f, o, n, o.go.who.d[i]) } else if k == GO_CALM() { er_calm(f, o, n) } else if k == GO_MUST() { er_must(f, o, n, o.go.who.d[i]) } else { if strict || k == GO_DEC() && out == OUT_REFUTED() { er_open(f, o, n, k, o.go.who.d[i]) } }
            }
        }
    }
}

// Show the boundary at which a fixed index into a run parameter would fail.
fn er_kept_index(mut f: Front, mut o: Ob, d: int, n: int, g: int) {
    if g < 0 || f.ast.k.d[n] != N_INDEX() || o.go.vn.d[g] != 2 || f.de.kind.d[d] != D_FN() { return }
    let a = f.ast.a.d[n]
    let ref1 = f.ast.rf.d[a]
    if f.ast.k.d[a] != N_NAME() || rk(ref1) != RK_LOCAL() { return }
    let par = rnum(ref1) - info(f, d, I_LOCALS())
    if par < 0 || par >= info(f, d, I_NPAR()) || f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[a])] != K_RUN() { return }
    let at = o.go.va.d[g]
    if o.go.vs.d[at] != VW_INDEX() || o.go.vs.d[at + 3] != VW_LENGTH() { return }
    let t = o.go.vs.d[at + 2]
    if !t_is_int(o.p, t) || o.p.t.k.d[o.go.vs.d[at + 5]] == X_INT() { return }
    let i = t_number(o.p, t)
    if nu_sign(o.p.w, i) < 0 { return }
    err_at(f, 1301, n)
    er_words(f, o, n, GO_INDEX(), g)
    say(f, " keeps its bounds check. Index ")
    nu_put(f.dg.text, o.p.w, i)
    say(f, " is out of bounds if the length is ")
    nu_put(f.dg.text, o.p.w, i)
}

// What fails inside of `attempt` is a value there: only a note
fn er_tried(f: Front, o: Ob, n: int) -> bool {
    for i in irange(0, o.sm.tries.n) {
        let c = o.sm.tries.d[i]
        if f.ast.at.d[n] >= f.ast.at.d[c] && f.ast.to.d[n] <= f.ast.to.d[c] { return true }
    }
    return false
}

// The words of goal g at node n: for `requires` those of the clause, otherwise those of the program
fn er_words(mut f: Front, o: Ob, n: int, k: int, g: int) {
    let c = if g >= 0 { o.go.cl.d[g] } else { 0 }
    let from = f.dg.text.n
    put(f.dg.text, 96)
    let e = if c != 0 && (k == GO_REQUIRES() || k == GO_OWED() || k == GO_MUST() || k == GO_INV()) { f.ast.c.d[c] } else { n }
    obs_piece(f.dg.text, f, e)
    for i in irange(from + 1, f.dg.text.n) { if f.dg.text.d[i] < 32 { f.dg.text.d[i] = 32 } }
    put(f.dg.text, 96)
}

fn er_refuted(mut f: Front, mut o: Ob, n: int, k: int, g: int, tried: int) {
    // A clause fails at a `return`, an edge of a loop or a call: there stands what is wrong
    let there = g >= 0 && (k == GO_ENSURES() || k == GO_INV())
    let d = err_at(f, if tried != 0 { 1405 } else { 604 }, if there { o.go.pos.d[g] } else { n })
    er_words(f, o, n, k, g)
    let clause = ob_is_clause(k) || k == GO_REQUIRES() || k == GO_ASSERT()
    say(f, if clause { " is false in every run that comes here" } else { " fails in every run that comes here" })
    let told = er_values(f, o, g)
    if k == GO_REQUIRES() || k == GO_OWED() || k == GO_MUST() { say(f, " at the call `") ; er_piece(f, n) ; say(f, "`") }
    if !told {
        if k == GO_INDEX() { say(f, ": the index is outside of the run") }
        if k == GO_SLICE() || k == GO_CUT() { say(f, ": the part does not lie inside of the run") }
        if k == GO_OVER() || k == GO_CONVERT() { say(f, ": the number does not fit into its type") }
        if k == GO_SHIFT() { say(f, ": the shift is negative or as wide as the type") }
        if k == GO_COUNT() { say(f, ": the count is negative or too large") }
    }
    if k == GO_DIV0() { say(f, ": the right side is 0") }
    if k == GO_UNWRAP() { say(f, ": there is no value") }
    if k == GO_REACH() { say(f, ": nobody may come here") }
    if tried == 1 { say(f, "; `attempt` makes an error of it") }
    if tried == 2 { say(f, "; so the test fails here") }
    if k == GO_INDEX() && g >= 0 { er_last(f, o, d, n, g) }
    if g >= 0 { if o.go.cl.d[g] != 0 && (k == GO_REQUIRES() || k == GO_OWED() || k == GO_MUST()) { why(f, d, f.ast.at.d[o.go.cl.d[g]]) ; say(f, "it is said here") } }
    if there { why(f, d, f.ast.at.d[n]) ; say(f, "it is said here") }
    er_facts(f, o, d, g, told)
}

// xs[xs.len()]: the last element was meant
fn er_last(mut f: Front, o: Ob, d: int, n: int, g: int) {
    let list = f.ast.b.d[n]
    if o.go.vn.d[g] != 2 || f.ast.k.d[n] != N_INDEX() || list_len(f.ast, list) != 1 { return }
    let at = o.go.va.d[g]
    if o.go.vs.d[at] != VW_INDEX() || o.go.vs.d[at + 2] != o.go.vs.d[at + 5] { return }
    fix_node(f, d, list_at(f.ast, list, 0), 0)
    say(f, "^1")
}

// ": index 7, length 3", ": n = 0". false = there is nothing that helps
fn er_values(mut f: Front, mut o: Ob, g: int) -> bool {
    if g < 0 { return false }
    let names = obs_names(f, o, false)
    mut b = bytes_new(64)
    mut told = 0
    for i in irange(0, o.go.vn.d[g]) {
        let at = o.go.va.d[g] + 3 * i
        let w = o.go.vs.d[at]
        let n = o.go.vs.d[at + 1]
        let t = o.go.vs.d[at + 2]
        b.n = 0
        er_put(b, o, t, names)
        // A name that is only itself says nothing
        let same = n != 0 && w == VW_NAME() && b.n == f.ast.to.d[n] - f.ast.at.d[n] && o.p.t.k.d[t] != X_INT()
        let own = (w == VW_LEN() || w == VW_LEFT() || w == VW_RIGHT()) && o.p.t.k.d[t] != X_INT()
        if b.n <= 60 && er_plain(b) && !same && !own {
            say(f, if told == 0 { ": " } else { ", " })
            if w == VW_INDEX() { say(f, "index ") }
            if w == VW_LENGTH() { say(f, "length ") }
            if w == VW_VALUE() { say(f, "the value is ") }
            if w == VW_LEFT() { say(f, "left ") }
            if w == VW_RIGHT() { say(f, "right ") }
            if w == VW_FROM() { say(f, "from ") }
            if w == VW_TO() { say(f, "to ") }
            if n != 0 { er_piece(f, n) ; say(f, if w == VW_LEN() { ".len() = " } else { " = " }) }
            put_slice(f.dg.text, b.d, 0, b.n)
            told += 1
        }
    }
    return told > 0
}
fn er_piece(mut f: Front, n: int) {
    let from = f.dg.text.n
    obs_piece(f.dg.text, f, n)
    for i in irange(from, f.dg.text.n) { if f.dg.text.d[i] < 32 { f.dg.text.d[i] = 32 } }
}

fn er_must(mut f: Front, mut o: Ob, n: int, g: int) {
    let d = err_at(f, 605, n)
    say(f, "nobody tests ")
    er_words(f, o, n, GO_MUST(), g)
    say(f, " here: the caller of a `prove fn` has to know it. Prove it before the call (`assert` or `if` with this condition), or call a function that tests its `requires`")
    if g >= 0 { if o.go.cl.d[g] != 0 { why(f, d, f.ast.at.d[o.go.cl.d[g]]) ; say(f, "it is said here") } }
    er_facts(f, o, d, g, false)
}

fn er_word(mut f: Front, mut o: Ob, n: int, g: int) {
    let d = err_at(f, 607, n)
    if f.ast.k.d[n] == D_CLAUSE() {
        say(f, "this demands more than the function of the trait: whoever calls through the trait knows only what stands there")
    } else {
        say(f, "nothing shows that this keeps the promise of its trait, ")
        er_words(f, o, n, GO_MUST(), g)
        say(f, "; an `ensures` of its own that says at least as much, or an `assert` in front of the result, would")
    }
    if g >= 0 { if o.go.cl.d[g] != 0 && f.ast.k.d[n] != D_CLAUSE() { why(f, d, f.ast.at.d[o.go.cl.d[g]]) ; say(f, "the trait says it here") } }
    er_facts(f, o, d, g, false)
}
fn er_calm(mut f: Front, mut o: Ob, n: int) {
    let d = err_at(f, 606, n)
    say(f, "`notrap` holds in everything that is called, and ")
    er_words(f, o, n, GO_CALM(), 0 - 1)
    say(f, " may fail: not every check in it is proved. Mark that function `notrap` too, and its checks are told one by one")
}

fn er_open(mut f: Front, mut o: Ob, n: int, k: int, g: int) {
    let d = err_at(f, 606, n)
    if k == GO_DEC() {
        say(f, "nothing shows that this ends, and what does not end proves nothing: write `decreases` with a number that is never negative and shrinks every time (")
        er_words(f, o, n, k, g)
        say(f, ")")
        return
    }
    say(f, "not proved: ")
    say(f, go_word(k))
    say(f, " ")
    er_words(f, o, n, k, g)
    er_facts(f, o, d, g, false)
    if g >= 0 && g < o.go.at.n {
        mut hint = bytes_new(128)
        let hkind = er_hint(f, o, g, hint)
        if hkind > 0 {
            let at = f.ast.at.d[o.go.pos.d[g]]
            why(f, d, at)
            say(f, if hkind == 1 { "try: requires " } else { "try: invariant " })
            put_slice(f.dg.text, hint.d, 0, hint.n)
        }
    }
}

// Push term t into keep if it is an X_VAR and not already present
fn er_keep_var(o: Ob, mut keep: Ints, t: int) {
    if t <= 0 || t >= o.p.t.k.n { return }
    if o.p.t.k.d[t] != X_VAR() { return }
    for i in irange(0, keep.n) { if keep.d[i] == t { return } }
    ints_push(keep, t)
}

// Project the missing condition onto entry parameters (1 = requires) or loop head vars (2 = invariant). 0 = none.
fn er_hint(mut f: Front, mut o: Ob, g: int, mut out: Bytes) -> int {
    out.n = 0
    if g < 0 || g >= o.go.at.n || o.sm.lean != 0 || o.x.top <= 0 { return 0 }
    let gk = o.go.k.d[g]
    if gk == GO_DEC() || gk == GO_WORD() || gk == GO_CALM() { return 0 }
    if f.de.kind.d[o.x.top] != D_FN() { return 0 }
    let part = er_part(o, g)
    if part <= 0 || part >= o.p.t.k.n { return 0 }
    let saved_here = o.p.fc.here
    let saved_olds = o.sm.olds
    let saved_on = o.p.ce.past.on
    o.p.ce.past.on = false
    mut keep = ints_new(16)
    let np = info(f, o.x.top, I_NPAR())
    for i in irange(0, np) {
        if i < o.ent.n {
            let v = o.ent.d[i]
            if v > 0 && v < o.v.ty.n {
                let sh = ob_shape(f, o, o.v.ty.d[v])
                if sh == SH_INT() { er_keep_var(o, keep, ob_term(f, o, v)) }
                else if sh == SH_RUN() { er_keep_var(o, keep, ob_len(f, o, v)) }
            }
        }
    }
    mut kind = 0
    mut loop_id = 0 - 1
    mut c = o.go.at.d[g]
    while c > 0 {
        if o.fc.f.d[c] < 0 { loop_id = 0 - 1 - o.fc.f.d[c] ; break }
        c = o.fc.up.d[c]
    }
    if keep.n > 0 && loop_id < 0 {
        ob_goto(o, o.go.at.d[g])
        let h = pv_project(o.p, part, keep, 3000)
        if h != 0 && h != f_true(o.p) && h != f_false(o.p) {
            o.sm.olds = 0
            let names = obs_names(f, o, false)
            er_put(out, o, h, names)
            if out.n > 0 && out.n <= 120 && er_plain(out) { kind = 1 } else { out.n = 0 }
        }
    }
    if kind == 0 && loop_id > 0 && loop_id < o.p.fc.hd.vat.n {
        let vat = o.p.fc.hd.vat.d[loop_id]
        let vn = o.p.fc.hd.vn.d[loop_id]
        for j in irange(0, vn) { er_keep_var(o, keep, o.p.fc.hd.vars.d[vat + j]) }
        if keep.n > 0 {
            ob_goto(o, o.go.at.d[g])
            let h2 = pv_project(o.p, part, keep, 3000)
            if h2 != 0 && h2 != f_true(o.p) && h2 != f_false(o.p) {
                o.sm.olds = 0
                let names2 = obs_names(f, o, false)
                er_put(out, o, h2, names2)
                if out.n > 0 && out.n <= 120 && er_plain(out) { kind = 2 } else { out.n = 0 }
            }
        }
    }
    o.p.ce.past.on = saved_on
    o.sm.olds = saved_olds
    o.p.fc.here = saved_here
    return kind
}

// ---- what is known at the place of a goal -------------------------------------------------------------------------------------------------
// At most eight facts that share an unknown with the goal, the nearest ones first
fn er_facts(mut f: Front, mut o: Ob, d: int, g: int, told0: bool) {
    if g < 0 || g >= o.go.at.n { return }
    o.sm.olds = b2i(o.go.k.d[g] == GO_ENSURES() || o.go.k.d[g] == GO_INV())
    let names = obs_names(f, o, false)
    o.sm.olds = 0
    mut have = i64_buf(o.p.t.k.n + 1)
    mut stack = ints_new(64)
    let part = er_part(o, g)
    // Numbers only: the values are told already
    if !er_unknowns(o, part, have, stack, true) { return }
    let at = f.ast.at.d[o.go.pos.d[g]]
    mut b = bytes_new(256)
    er_put(b, o, part, names)
    if b.n > 160 || er_plain(b) == false { return }
    why(f, d, at)
    say(f, "needed: ")
    put_slice(f.dg.text, b.d, 0, b.n)
    mut c = o.go.at.d[g]
    mut told = 0
    mut left = 400
    while c > 0 && told < 8 && left > 0 {
        left -= 1
        if o.fc.f.d[c] > 0 && o.fc.g.d[c] == f_true(o.p) {
            if er_unknowns(o, o.fc.f.d[c], have, stack, false) {
                b.n = 0
                er_put(b, o, o.fc.f.d[c], names)
                if b.n <= 120 && er_plain(b) {
                    why(f, d, at)
                    say(f, "known: ")
                    put_slice(f.dg.text, b.d, 0, b.n)
                    told += 1
                }
            }
        }
        c = o.fc.up.d[c]
    }
    if told == 0 && !told0 { why(f, d, at) ; say(f, "nothing is known about it at this place") }
}
// The first part of the goal that is not proved
fn er_part(mut o: Ob, g: int) -> int {
    if o.go.count.d[g] == 0 { return o.go.f.d[g] }
    ob_goto(o, o.go.at.d[g])
    for i in irange(0, min2(o.go.count.d[g], 12)) {
        let x = o.go.parts.d[o.go.first.d[g] + 4 * i]
        if ob_ask(o, x, ST_QUICK()) != PV_PROVED() { return x }
    }
    return o.go.parts.d[o.go.first.d[g]]
}
fn er_put(mut b: Bytes, mut o: Ob, x: int, names: Names) { pv_put_term(b, o.p, x, names) }

// Texts with unknowns that have no name in the program help nobody
fn er_plain(b: Bytes) -> bool {
    for i in irange(0, b.n - 4) {
        if b.d[i] == 118 && b.d[i + 1] == 97 && b.d[i + 2] == 108 && b.d[i + 3] == 117 && b.d[i + 4] == 101 { return false }
    }
    return true
}

// Marks the unknowns of term x (mark), or tells whether it has a marked one
fn er_unknowns(o: Ob, x: int, mut have: i64_buf, mut stack: Ints, mark: bool) -> bool {
    stack.n = 0
    ints_push(stack, x)
    mut found = false
    mut left = 2000
    while stack.n > 0 && left > 0 {
        left -= 1
        stack.n -= 1
        let t = stack.d[stack.n]
        if t > 0 && t < o.p.t.k.n {
            let k = o.p.t.k.d[t]
            if k == X_VAR() || k == X_FUN() {
                if mark { have[t] = 1 ; found = true } else { if have[t] == 1 { found = true } }
            } else {
                if k != X_INT() && k != X_IDX() { ints_push(stack, o.p.t.a.d[t]) ; ints_push(stack, o.p.t.b.d[t]) ; ints_push(stack, o.p.t.c.d[t]) ; ints_push(stack, o.p.t.d.d[t]) }
            }
        }
    }
    return found
}
