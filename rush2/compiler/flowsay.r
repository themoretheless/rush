// What the memory analysis has to tell the author: E0401, two names that can change the same place. Contract: docs/flow.md, section 4, step 3;
// texts: spec 3.4, rule X

// Is node n in the program, not in the library?
fn fs_own(f: Front, n: int) -> bool {
    if n <= 0 { return false }
    let file = file_of(f, f.ast.at.d[n])
    for m in irange(0, f.modfile.n) { if f.modfile.d[m] == file { return f.ix.mpkg.d[m] == 0 } }
    return false
}
// The innermost function of the program around a place in the text, 0 = none
fn fs_fn(f: Front, at: int) -> int {
    mut best = 0
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] != D_FN() && f.de.kind.d[d] != D_TEST() { continue }
        let n = f.de.node.d[d]
        if n > 0 { if f.ast.at.d[n] <= at && at < f.ast.to.d[n] { if best == 0 { best = d } else if f.ast.at.d[n] > f.ast.at.d[f.de.node.d[best]] { best = d } } }
    }
    return best
}
// Where the author sees event e, which disturbs the name made at node x: the node itself, or the call that was expanded when it lies in the
// library or in another function than x
fn fs_node(f: Front, t: Mt, e: int, x: int) -> int {
    let at = t.ev.at.d[e]
    let n = at & 4294967295
    let site = at >> 32
    if fs_own(f, n) {
        if x == 0 || !fs_own(f, site) { return n }
        if fs_fn(f, f.ast.at.d[n]) == fs_fn(f, f.ast.at.d[x]) { return n }
    }
    return if fs_own(f, site) { site } else { 0 }
}
// The name of the variable that place `a` begins with, 0 = it has none
fn fs_name(t: Mt, inst: int, a: int) -> int { return if a < 0 { 0 } else { t.va.name.d[t.iv.vfirst.d[inst] + place_var(a)] } }

// Messages for the errors that the author can repair, one for each variable: the first place where two names meet. How many errors are left
fn flow_say(mut f: Front, t: Mt, w: FlState) -> int {
    mut left = 0
    mut e = 0
    while e < w.er.n {
        let n = fs_place(f, t, w, e)
        if n == 0 { left += 1 ; e += 4 ; continue }
        mut first = true
        mut o = 0
        while o < w.er.n && first {
            if o != e && w.er.d[o + 1] == w.er.d[e + 1] && fs_var(t, w, o) == fs_var(t, w, e) {
                let m = fs_place(f, t, w, o)
                if m > 0 { if f.ast.at.d[m] < f.ast.at.d[n] || (f.ast.at.d[m] == f.ast.at.d[n] && o < e) { first = false } }
            }
            o += 4
        }
        if first && w.er.d[e] == 3 { fs_again(f, t, w.er.d[e + 1], w.er.d[e + 3], n) } else if first { fs_exclusive(f, t, w.er.d[e + 1], w.er.d[e + 2], w.er.d[e + 3], n) }
        e += 4
    }
    return left
}
// Where the author sees event e from outside: the call that was expanded, otherwise the node itself
fn fs_out(f: Front, t: Mt, e: int) -> int {
    let site = t.ev.at.d[e] >> 32
    if fs_own(f, site) { return site }
    let n = t.ev.at.d[e] & 4294967295
    return if fs_own(f, n) { n } else { 0 }
}
// The next place in the text that uses the source of get e again, 0 = none: then a loop comes back to it
fn fs_later(f: Front, t: Mt, inst: int, e: int) -> int {
    let from = fs_out(f, t, e)
    let place = t.ev.b.d[e]
    if from == 0 { return 0 }
    mut best = 0
    for x in irange(t.iv.efirst.d[inst], t.iv.efirst.d[inst] + t.iv.en.d[inst]) {
        let k = t.ev.op.d[x] & 255
        mut hit = k == ME_GET() && ax_overlap(t, t.ev.b.d[x], place) || k == ME_USE() && ax_overlap(t, t.ev.a.d[x], place)
        if k == ME_CALL() {
            let c = t.ev.pt.d[x]
            for i in irange(t.ca.first.d[c], t.ca.first.d[c] + t.ca.n.d[c]) { if t.ca.a.d[i] >= 0 { if ax_overlap(t, t.ca.a.d[i], place) { hit = true } } }
        }
        if !hit { continue }
        let n = fs_out(f, t, x)
        if n == 0 { continue }
        if f.ast.at.d[n] >= f.ast.to.d[from] { if best == 0 { best = n } else if f.ast.at.d[n] < f.ast.at.d[best] { best = n } }
    }
    return best
}
// Does event e stand in a loop?
fn fs_loops(t: Mt, inst: int, e: int) -> bool {
    let b0 = t.iv.bfirst.d[inst]
    for b in irange(b0, b0 + t.iv.bn.d[inst]) {
        for x in irange(t.bl.efirst.d[b], t.bl.efirst.d[b] + t.bl.en.d[b]) {
            if t.ev.sorted.d[x] != e { continue }
            mut s = t.bl.sc.d[b]
            while s > 0 {
                if t.sc.kind.d[t.iv.sfirst.d[inst] + s] == MS_LOOP() { return true }
                s = t.sc.up.d[t.iv.sfirst.d[inst] + s]
            }
            return false
        }
    }
    return false
}
// E0402: rule M. link = the get whose source is used again
fn fs_again(mut f: Front, t: Mt, inst: int, link: int, n: int) {
    let name = fs_name(t, inst, t.ev.b.d[link])
    let from = fs_out(f, t, link)
    // One for each place, and nothing about rounds when a message about the same call says more
    for i in irange(0, f.dg.code.n) { if f.dg.code.d[i] == 402 && (f.dg.at.d[i] == f.ast.at.d[n] || n == from && f.dg.at.d[i] <= f.ast.at.d[n] && f.ast.at.d[n] < f.dg.to.d[i]) { return } }
    let d = err_at(f, 402, n)
    if name != 0 { tell_name(f, name) } else { say(f, "this value") }
    if n == from {
        say(f, if fs_loops(t, inst, link) { " is taken here in every round, but there is only one" } else { " is taken inside of this expression and used again after that: a task or a file has one owner and cannot be copied" })
        return
    }
    say(f, " is used here again, but it has moved away before")
    why_node(f, d, from)
    say(f, "it was taken here: a task or a file has one owner and cannot be copied. Use it before, or keep the result")
}

// The variable the names stand for
fn fs_var(t: Mt, w: FlState, e: int) -> int {
    let second = w.er.d[e + 3]
    return if second < 0 { place_var(t.al.a.d[t.iv.afirst.d[w.er.d[e + 1]] - 1 - second]) } else { 0 - 1 - w.er.d[e + 2] }
}
fn fs_place(f: Front, t: Mt, w: FlState, e: int) -> int {
    if w.er.d[e] == 3 { let l = fs_later(f, t, w.er.d[e + 1], w.er.d[e + 3]) ; return if l == 0 { fs_out(f, t, w.er.d[e + 3]) } else { l } }
    if w.er.d[e] != 2 { return 0 }
    let second = w.er.d[e + 3]
    return fs_node(f, t, w.er.d[e + 2], if second < 0 { t.al.node.d[t.iv.afirst.d[w.er.d[e + 1]] - 1 - second] } else { 0 })
}

fn fs_exclusive(mut f: Front, t: Mt, inst: int, ev: int, second: int, n: int) {
    for i in irange(0, f.dg.code.n) { if f.dg.code.d[i] == 401 && f.dg.at.d[i] == f.ast.at.d[n] { return } }
    mut place = if (t.ev.op.d[ev] & 255) == ME_CALL() { 0 - 1 } else { t.ev.a.d[ev] }
    if second < 0 { place = t.al.a.d[t.iv.afirst.d[inst] - 1 - second] }
    let name = fs_name(t, inst, place)
    if second >= 0 { twice_say(f, n) ; return }
    let d = err_at(f, 401, n)
    if (t.ev.op.d[ev] & 255) == ME_DROP() {
        if name != 0 { tell_name(f, name) } else { say(f, "this variable") }
        say(f, " ends here, but a task that is still running changes it")
    } else {
        if name != 0 { tell_name(f, name) } else { say(f, "this place") }
        say(f, " is used here while a second name that can change it is still in use")
    }
    let x = t.al.node.d[t.iv.afirst.d[inst] - 1 - second]
    if fs_own(f, x) {
        why_node(f, d, x)
        say(f, "this name for it is used again later: use only that name until then, end its use earlier, or work with an index")
    }
}

// Two `mut` arguments of call n overlap
fn twice_say(mut f: Front, n: int) {
    for i in irange(0, f.dg.code.n) { if f.dg.code.d[i] == 401 && f.dg.at.d[i] == f.ast.at.d[n] { return } }
    err_at(f, 401, n)
    say(f, "two `mut` arguments of this call are the same place, or one is a part of the other: each could change what the other one stands for. Give two variables, or two parts that `split_at`, `pair_mut` or two fields keep apart")
}

// An error that no author can repair: message for the maker of the compiler, with the place in the library or the program
fn flow_stop(mut f: Front, t: Mt, w: FlState) {
    mut e = 0
    while e < w.er.n {
        if (fs_place(f, t, w, e) == 0 || w.er.d[e] == 1 || w.er.d[e] == 4) {
            let at = t.ev.at.d[w.er.d[e + 2]]
            err_at(f, 900, max2(at & 4294967295, 1))
            say(f, "mistake in the compiler: the memory analysis finds no answer here (kind ")
            say_int(f, w.er.d[e])
            say(f, if w.er.d[e] == 1 { ": a change of something that others still see and that cannot be copied)" } else if w.er.d[e] == 2 { ": two names that can change the same place, in the library)" } else if w.er.d[e] == 3 { ": a resource that is used after it was taken, in the library)" } else { ": memory that cannot live long enough)" })
            let site = at >> 32
            if fs_own(f, site) { why_node(f, f.dg.code.n - 1, site) ; say(f, "called from here") }
            return
        }
        e += 4
    }
}

// ---- copy-avoidance notes (N101..N107) ------------------------------------------------------------------------------------------
// Bounds-checked variable name for place `a`, 0 = none
fn fs_name_safe(t: Mt, inst: int, a: int) -> int {
    if a < 0 { return 0 }
    let v = place_var(a)
    if v < 0 || v >= t.iv.vn.d[inst] { return 0 }
    return t.va.name.d[t.iv.vfirst.d[inst] + v]
}

fn fs_is_dyn_ev(t: Mt, e: int) -> bool {
    if e < 0 { return false }
    if (t.ev.op.d[e] & 255) != ME_CALL() { return false }
    let c = t.ev.pt.d[e]
    if c < 0 || c >= t.ca.to.n { return false }
    let to = t.ca.to.d[c]
    if to < 0 || to >= t.iv.flags.n { return false }
    return (t.iv.flags.d[to] & MI_DYN()) != 0
}

fn fs_in_lock(t: Mt, inst: int, e: int) -> bool {
    if e < 0 { return false }
    if (t.ev.op.d[e] & 255) == ME_CALL() && (((t.ev.op.d[e] >> 8) & 65535) & MF_TASK()) != 0 { return true }
    mut s = t.ev.pl.d[e] >> 32
    let base = t.iv.sfirst.d[inst]
    while s > 0 {
        let sk = t.sc.kind.d[base + s]
        if sk == MS_LOCK() || sk == MS_TASK() { return true }
        s = t.sc.up.d[base + s]
    }
    return false
}

fn fs_has_copy_note(f: Front, n: int) -> bool {
    let at = f.ast.at.d[n]
    for i in irange(0, f.dg.code.n) {
        let c = f.dg.code.d[i]
        if c >= 1101 && c <= 1107 && f.dg.at.d[i] == at { return true }
    }
    return false
}

fn fs_copy_src_name(t: Mt, inst: int, gev: int) -> int {
    if gev < 0 { return 0 }
    let k = t.ev.op.d[gev] & 255
    if k == ME_GET() { return fs_name_safe(t, inst, t.ev.b.d[gev]) }
    return 0
}

fn flow_say_copies(mut f: Front, t: Mt, w: FlState) {
    mut i = 0
    while i < w.cp.n {
        let kind = w.cp.d[i]
        let inst = w.cp.d[i + 1]
        let gev = w.cp.d[i + 2]
        let cev = w.cp.d[i + 3]
        let fl = w.cp.d[i + 4]
        i += 5
        if kind == FC_COARSE() {
            let node = t.iv.node.d[inst]
            if node <= 0 || !fs_own(f, node) || fs_has_copy_note(f, node) { continue }
            err_at(f, 1107, node)
            say(f, "copied by solver fallback — split the function so memory analysis can eliminate copies")
            continue
        }
        mut n = if gev >= 0 { fs_out(f, t, gev) } else { 0 }
        if n == 0 && cev >= 0 { n = fs_out(f, t, cev) }
        if n == 0 { continue }
        let is_dyn = ((fl & 2) != 0 && (fl & 8) == 0) || fs_is_dyn_ev(t, gev) || fs_is_dyn_ev(t, cev)
        mut code = 1105
        if is_dyn && kind != FC_SOFT() && kind != FC_COMPLEX() { code = 1104 }
        else if kind == FC_CHANGE() { code = 1101 }
        else if kind == FC_NEED() { code = if fs_in_lock(t, inst, gev) || fs_in_lock(t, inst, cev) { 1105 } else { 1102 } }
        else if kind == FC_SELF() { code = 1103 }
        else if kind == FC_HOME() { code = 1105 }
        else if kind == FC_SOFT() { code = 1106 }
        else if kind == FC_COMPLEX() { code = 1107 }
        let in_loop = (fl & 4) != 0
        let name = fs_copy_src_name(t, inst, gev)
        mut cause_node = 0
        mut later = 0
        if code == 1101 {
            if cev >= 0 { cause_node = fs_out(f, t, cev) }
        } else if code == 1102 {
            if gev >= 0 && (t.ev.op.d[gev] & 255) == ME_GET() {
                later = fs_later(f, t, inst, gev)
                cause_node = later
            }
            if cause_node == 0 && cev >= 0 { cause_node = fs_out(f, t, cev) }
        } else {
            if cev >= 0 { cause_node = fs_out(f, t, cev) }
        }
        let has_cause = cause_node > 0 && cause_node != n
        // Rule S (`3.4): the write is the actionable site. Keep both
        // positions in the structured diagnostic, including the old name.
        let change = code == 1101 && has_cause
        let site = if change { cause_node } else { n }
        if fs_has_copy_note(f, site) { continue }
        let d = err_at(f, code, site)
        if name != 0 { tell_name(f, name) } else { say(f, "this value") }
        say(f, if in_loop { " is copied in loop" } else { " is copied" })
        if code == 1101 {
            say(f, " because its source changes")
            if has_cause {
                say(f, " at line ") ; say_int(f, line_of(f, f.ast.at.d[cause_node]))
                say(f, " (other name at line ") ; say_int(f, line_of(f, f.ast.at.d[n])) ; say(f, ")")
            }
            say(f, ": finish reading it before the change, or use `mut` / `split_at` to avoid the copy")
        } else if code == 1102 {
            if later > 0 {
                say(f, " because it is used again")
                if has_cause { say(f, " at line ") ; say_int(f, line_of(f, f.ast.at.d[cause_node])) }
                say(f, ": make this the last use to move it, or pass a view (`[T]` / `str`)")
            } else if gev >= 0 && fs_loops(t, inst, gev) {
                say(f, ": pass a view (`[T]` / `str`) or mutate in place with `mut`")
            } else {
                say(f, ": make this the last use to move it, or pass a view (`[T]` / `str`)")
            }
        } else if code == 1103 {
            say(f, ": a value cannot hold a view of memory it owns — store a view (`str` / `[T]`) or indices instead")
        } else if code == 1104 {
            say(f, " at a `dyn` boundary — use a generic (`<T: Trait>` / `fn(...)`) or `enum` to avoid the copy")
        } else if code == 1105 {
            if (fl & 8) != 0 || fs_in_lock(t, inst, gev) || fs_in_lock(t, inst, cev) {
                say(f, " across a task/lock boundary")
            } else {
                say(f, " because its region ends earlier — allocate in an outer scope or pass `mut out`")
            }
        } else if code == 1106 {
            say(f, " to avoid keeping a larger local or loop region alive (use `mut` / pre-allocated buffer if hot)")
        } else {
            say(f, " by solver fallback — split the function so memory analysis can eliminate copies")
        }
        if has_cause {
            why_node(f, d, cause_node)
            if code == 1101 {
                say(f, "changed here")
                why_node(f, d, n)
                say(f, "other name introduced here")
            }
            else if code == 1102 { say(f, "used again here") }
            else { say(f, "caused here") }
        }
    }
}
