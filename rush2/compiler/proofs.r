// The tool `prove`: the obligations of one definition, their outcomes and what is known at those that are open (oblig.r). Code that is tried
// stands in the text of the file in memory, never on the disk.

// Everything is read and checked again after a change of a text; false: there are errors
fn project_types(mut s: Service) -> bool {
    if s.w.used { whole_begin(s) }
    files_read(s)
    if count_errors(s.f) == 0 { s.w.on = false ; s.w.testing = true ; whole_check(s, 0, 0 - 1, false) ; s.w.testing = false }
    return count_errors(s.f) == 0
}

// Places of the project in the present front end: the definition with this name; it as in def_find
fn target_find(mut v: Worker, name: Bytes, mut it: Ints) -> bool {
    mut near = bytes_new(128)
    mut e = bytes_new(128)
    let n = def_find(v.svc, name, 1, it, near)
    if n == 1 { if v.svc.f.ast.k.d[it.d[5]] == D_FN() { return true } }
    if n == 1 { put_str(e, "`") ; put_slice(e, name.d, 0, name.n) ; put_str(e, "` is no function: name the function whose contracts matter.") } else { target_why(n, name, near, e) }
    j_obj(v.o) ; j_kall(v.o, "error", e) ; j_end(v.o)
    return false
}

fn is_proved(out: int) -> bool { return out == OUT_PROVED() || out == OUT_TRUSTED() || out == OUT_IF() }

// index xs[mid], #2 for the second of the same words
fn goal_id(mut s: Service, o: Ob, from: int, i: int, mut b: Bytes) {
    goal_words(s, o, i, b)
    mut n = 1
    for j in irange(from, i) {
        mut t = bytes_new(64)
        goal_words(s, o, j, t)
        if buf_same(t, b) { n += 1 }
    }
    if n > 1 { put_str(b, "#") ; put_int(b, n) }
}
fn goal_words(s: Service, o: Ob, i: int, mut b: Bytes) {
    put_str(b, go_word(o.go.key.d[i] & 31)) ; put(b, 32)
    obs_piece(b, s.f, o.go.key.d[i] / 32)
}

// One goal: id, at, want and at most `most` facts, the last ones learnt first
fn goal_put(mut s: Service, mut o: Ob, from: int, i: int, most: int, mut to: Bytes) {
    let n = o.go.key.d[i] / 32
    let g = o.go.who.d[i]
    mut t = bytes_new(64)
    j_obj(to)
    goal_id(s, o, from, i, t)
    j_kall(to, "id", t)
    t.n = 0
    put_spot(s, s.f.ast.at.d[n], t)
    j_kall(to, "at", t)
    t.n = 0
    if g < 0 { obs_piece(t, s.f, n) } else {
        let names = obs_names(s.f, o, false)
        pv_put_term(t, o.p, o.go.f.d[g], names)
        j_kall(to, "want", t)
        j_key(to, "facts")
        j_arr(to)
        mut x = o.go.at.d[g]
        mut k = 0
        while x > 0 && k < most {
            if o.fc.f.d[x] >= 0 {
                mut b = bytes_new(64)
                if o.fc.g.d[x] != f_true(o.p) { pv_put_term(b, o.p, o.fc.g.d[x], names) ; put_str(b, " ==> ") }
                pv_put_term(b, o.p, o.fc.f.d[x], names)
                if b.n <= 160 && b.n > 0 { j_all(to, b) ; k += 1 }
            }
            x = o.fc.up.d[x]
        }
        j_shut(to)
        mut hint = bytes_new(128)
        let hkind = er_hint(s.f, o, g, hint)
        if hkind > 0 {
            mut full = bytes_new(160)
            put_str(full, if hkind == 1 { "requires " } else { "invariant " })
            put_slice(full, hint.d, 0, hint.n)
            j_kall(to, "hint", full)
        }
        j_end(to)
        return
    }
    j_kall(to, "want", t)
    j_key(to, "facts") ; j_arr(to) ; j_shut(to)
    j_end(to)
}

// The first goal that is not proved, or -1; `from`: the first answer about this definition
fn goal_first(o: Ob, from: int) -> int {
    for i in irange(from, o.go.key.n) { if !is_proved(o.go.val.d[i]) { return i } }
    return 0 - 1
}

fn prove_target(mut s: Service, mut o: Ob, d: int) -> int {
    prove_body(s.f, o, d)
    return o.sm.from
}

fn real_prove(mut v: Worker, args: int, name: Bytes) {
    let mode = js_get(v.j, args, "mode")
    if !project_cells(v, true) { j_obj(v.o) ; j_kstr(v.o, "error", "The project does not compile, so nothing can be proved: call `check` first.") ; j_end(v.o) ; return }
    mut it = ints_new(8)
    if !target_find(v, name, it) { return }
    if js_is(v.j, mode, "try") { prove_tries(v, args, name) ; return }
    let d = rnum(v.svc.f.ast.rf.d[it.d[5]])
    mut o = ob_new(v.svc.f)
    let from = prove_target(v.svc, o, d)
    mut wanted = bytes_new(64)
    js_text(v.j, js_get(v.j, args, "goal"), wanted)
    mut open = 0
    mut refuted = 0 - 1
    mut goals = bytes_new(1024)
    mut assumed = bytes_new(64)
    j_arr(goals)
    j_arr(assumed)
    for i in irange(from, o.go.key.n) {
        let out = o.go.val.d[i]
        if out == OUT_TRUSTED() { mut a = bytes_new(64) ; goal_words(v.svc, o, i, a) ; j_all(assumed, a) }
        if is_proved(out) { continue }
        open += 1
        if out == OUT_REFUTED() && refuted < 0 { refuted = i }
        mut id = bytes_new(64)
        goal_id(v.svc, o, from, i, id)
        if wanted.n > 0 { if !buf_same(id, wanted) { continue } }
        if open <= 12 || wanted.n > 0 { goal_put(v.svc, o, from, i, if js_is(v.j, mode, "goal") { 24 } else { 8 }, goals) }
    }
    j_shut(goals)
    j_shut(assumed)
    j_obj(v.o)
    j_kstr(v.o, "verdict", if refuted >= 0 { "refuted" } else if open > 0 { "open" } else { "proved" })
    j_key(v.o, "goals") ; put_slice(v.o, goals.d, 0, goals.n)
    if refuted >= 0 {
        // The checker says it with the values
        j_key(v.o, "cex")
        j_arr(v.o)
        say_end(v.svc.f)
        for k in irange(0, v.svc.f.dg.code.n) {
            if diag_note(v.svc.f, k) { continue }
            mut t = bytes_new(128)
            put_slice(t, v.svc.f.dg.text.d, v.svc.f.dg.msg.d[k], v.svc.f.dg.msgn.d[k])
            j_all(v.o, t)
        }
        j_shut(v.o)
    }
    j_key(v.o, "assumed") ; put_slice(v.o, assumed.d, 0, assumed.n)
    j_kint(v.o, "steps", ST_BODY() - o.x.steps)
    if open > 12 && wanted.n == 0 { j_kstr(v.o, "note", "Only the first 12 goals are shown.") }
    if js_is(v.j, mode, "refute") && refuted < 0 && open > 0 { j_kstr(v.o, "note", "No value that breaks a contract is known; a property test (`test \"name\" for x: int { ... }`) searches with random values.") }
    j_end(v.o)
}

// ---- lines that are tried -----------------------------------------------------------------------------------------------------
// Where a line goes: a clause in front of the body of the loop around the goal, or of the function; a statement in front of the one with the goal
fn try_place(s: Service, d: int, n: int, line: Bytes) -> int {
    let clause = run_is(line.d, 0, line.n, "invariant") || run_is(line.d, 0, line.n, "decreases")
    let at = s.f.ast.at.d[n]
    let to = s.f.ast.to.d[n]
    mut best = 0
    mut size = 1 << 60
    for i in irange(1, s.f.ast.k.n) {
        let a = s.f.ast.at.d[i]
        let z = s.f.ast.to.d[i]
        if a > at || z < to || z - a >= size { continue }
        let k = s.f.ast.k.d[i]
        if clause {
            // The smallest loop around it: its body is the last block
            if !(run_is(s.f.src.text.d, a, z, "while ") || run_is(s.f.src.text.d, a, z, "for ") || run_is(s.f.src.text.d, a, z, "loop ")) || k == N_BLOCK() { continue }
            best = i
            size = z - a
        } else if k == N_BLOCK() { best = i ; size = z - a }
    }
    if best == 0 {
        if !clause { return 0 - 1 }
        // The goal stands outside of loops: the first loop of the function
        let body = dec(s.f.ast, s.f.de.node.d[d], R_BODY())
        for i2 in irange(1, s.f.ast.k.n) {
            let a2 = s.f.ast.at.d[i2]
            if a2 < s.f.ast.at.d[body] || s.f.ast.to.d[i2] > s.f.ast.to.d[body] || (best != 0 && a2 >= s.f.ast.at.d[best]) { continue }
            if run_is(s.f.src.text.d, a2, s.f.ast.to.d[i2], "while ") || run_is(s.f.src.text.d, a2, s.f.ast.to.d[i2], "for ") { best = i2 }
        }
        if best == 0 { return 0 - 1 }
    }
    if clause {
        // The brace that begins the body: the last block that ends with the loop
        for b in irange(1, s.f.ast.k.n) { if s.f.ast.k.d[b] == N_BLOCK() && s.f.ast.to.d[b] == s.f.ast.to.d[best] && s.f.ast.at.d[b] > s.f.ast.at.d[best] { return s.f.ast.at.d[b] } }
        return 0 - 1
    }
    let list = s.f.ast.a.d[best]
    for q in irange(0, list_len(s.f.ast, list)) { let x = list_at(s.f.ast, list, q) ; if s.f.ast.at.d[x] <= at && s.f.ast.to.d[x] >= to { return s.f.ast.at.d[x] } }
    return at
}

fn prove_tries(mut v: Worker, args: int, name: Bytes) {
    let tries = js_get(v.j, args, "tries")
    mut wanted = bytes_new(64)
    js_text(v.j, js_get(v.j, args, "goal"), wanted)
    mut good = 0
    mut out = bytes_new(256)
    j_arr(out)
    mut k = tries + 2
    mut n = 0
    while js_kind(v.j, tries) == 6 && k < js_next(v.j, tries) && n < 16 {
        mut line = bytes_new(128)
        js_text(v.j, k, line)
        mut first = bytes_new(256)
        if n > 0 { project_types(v.svc) }
        let word = try_one(v, name, wanted, line, first)
        if run_is(word.d, 0, word.n, "proved") { good += 1 }
        j_obj(out)
        j_kint(out, "i", n) ; j_kall(out, "verdict", word)
        if first.n > 0 { j_kall(out, "first", first) }
        j_end(out)
        k = js_next(v.j, k)
        n += 1
    }
    j_shut(out)
    j_obj(v.o)
    j_kstr(v.o, "verdict", if good > 0 { "proved" } else { "open" })
    j_key(v.o, "goals") ; j_arr(v.o) ; j_shut(v.o)
    j_key(v.o, "tries") ; put_slice(v.o, out.d, 0, out.n)
    j_key(v.o, "assumed") ; j_arr(v.o) ; j_shut(v.o)
    j_kint(v.o, "steps", 0)
    j_kstr(v.o, "note", "No file was changed: write the line that helped with `edit`.")
    j_end(v.o)
}

// The verdict with one more line: proved (the goal, or all of them), open with the first goal that is left, or the error of the line
fn try_one(mut v: Worker, name: Bytes, wanted: Bytes, line: Bytes, mut first: Bytes) -> Bytes {
    mut word = bytes_new(16)
    mut it = ints_new(8)
    mut near = bytes_new(64)
    def_find(v.svc, name, 1, it, near)
    let d = rnum(v.svc.f.ast.rf.d[it.d[5]])
    mut o = ob_new(v.svc.f)
    let from = prove_target(v.svc, o, d)
    mut goal = goal_first(o, from)
    for i in irange(from, o.go.key.n) {
        mut id = bytes_new(64)
        goal_id(v.svc, o, from, i, id)
        if wanted.n > 0 && buf_same(id, wanted) { goal = i }
    }
    if goal < 0 { put_str(word, "proved") ; put_str(first, "Nothing was open.") ; return word }
    let place = try_place(v.svc, d, o.go.key.d[goal] / 32, line)
    if place < 0 { put_str(word, "error") ; put_str(first, "There is no place for this line: a clause needs a loop.") ; return word }
    // The text with the line, for this one check
    let r = it.d[3]
    let base = v.svc.f.src.starts.d[tb(v.svc.files, r, SF_FILE()) - 1]
    mut old = bytes_new(4096)
    mut t = bytes_new(4096)
    st_get(v.svc.st, tb(v.svc.files, r, SF_WORDS()), old)
    put_slice(t, old.d, 0, place - base)
    put_slice(t, line.d, 0, line.n)
    put(t, 10)
    put_slice(t, old.d, place - base, old.n - (place - base))
    st_free(v.svc.st, tb(v.svc.files, r, SF_WORDS()))
    tb_set(v.svc.files, r, SF_WORDS(), st_of(v.svc.st, t))
    tb_set(v.svc.files, r, SF_FRESH(), 0)
    v.svc.w.used = true
    if !project_types(v.svc) {
        put_str(word, "error")
        let e = diag_order(v.svc.f, false).d[0]
        put_code(first, v.svc.f.dg.code.d[e]) ; put(first, 32)
        put_slice(first, v.svc.f.dg.text.d, v.svc.f.dg.msg.d[e], v.svc.f.dg.msgn.d[e])
    } else {
        def_find(v.svc, name, 1, it, near)
        mut p = ob_new(v.svc.f)
        let from2 = prove_target(v.svc, p, rnum(v.svc.f.ast.rf.d[it.d[5]]))
        mut left = goal_first(p, from2)
        if wanted.n > 0 {
            left = 0 - 1
            for i2 in irange(from2, p.go.key.n) {
                mut id2 = bytes_new(64)
                goal_id(v.svc, p, from2, i2, id2)
                // The line itself has to hold as well
                let own = v.svc.f.ast.at.d[p.go.key.d[i2] / 32] - base
                if !is_proved(p.go.val.d[i2]) && left < 0 && (buf_same(id2, wanted) || (own >= place - base && own < place - base + line.n)) { left = i2 }
            }
        }
        if left < 0 { put_str(word, "proved") } else { put_str(word, "open") ; goal_words(v.svc, p, left, first) }
    }
    st_free(v.svc.st, tb(v.svc.files, r, SF_WORDS()))
    tb_set(v.svc.files, r, SF_WORDS(), st_of(v.svc.st, old))
    tb_set(v.svc.files, r, SF_FRESH(), 0)
    v.svc.w.used = true
    return word
}
