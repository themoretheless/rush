// The variables of a session. A cell is compiled as a program of its own; its first line takes the variables of the session that it
// names from numbered places (std/incell.rush), its last lines put back what is new or may have changed. The types are written as text, so the
// next cell needs nothing of the tables of this one.
//
// w.vars: a line `number mut name type` for each variable (mut: 1 or 0). w.kept: what this cell puts back, lines `number name`.
// w.drop: lines with names it cannot put back. w.tail .. w.end: where our last lines stand in the text.

fn VARS_MOST() -> int { return 1024 }

// Every name that a pattern binds, a line for each
fn bound_put(s: Service, n: int, mut o: Bytes) {
    if n == 0 { return }
    let k = s.f.ast.k.d[n]
    let a = s.f.ast.a.d[n]
    let b = s.f.ast.b.d[n]
    if k == P_BIND() { put_name(o, s.f.nm, a) ; put(o, 10) ; bound_put(s, b, o) }
    if k == P_TUPLE() || k == P_OR() || k == P_RUN() { for i in irange(0, list_len(s.f.ast, a)) { bound_put(s, list_at(s.f.ast, a, i), o) } }
    if k == P_RUN() { for j in irange(0, list_len(s.f.ast, b)) { bound_put(s, list_at(s.f.ast, b, j), o) } }
    if k == P_CTOR() { for q in irange(0, list_len(s.f.ast, b)) { bound_put(s, s.f.ast.a.d[list_at(s.f.ast, b, q)], o) } }
}

// Is the name one of the lines?
fn has_name(b: Bytes, name: Bytes) -> bool {
    mut from = 0
    for i in irange(0, b.n) {
        if b.d[i] != 10 { continue }
        if i - from == name.n { if same_run(b.d, from, name.d, 0, name.n) { return true } }
        from = i + 1
    }
    return false
}

// The names that the statements of a cell declare for the whole cell
fn bound_all(s: Service, body: int, mut o: Bytes) {
    let list = s.f.ast.a.d[body]
    for i in irange(0, list_len(s.f.ast, list)) {
        let x = list_at(s.f.ast, list, i)
        if s.f.ast.k.d[x] != N_LET() { continue }
        // A closure keeps names of its own cell: it does not stay, a function does
        let v = s.f.ast.c.d[x]
        if v != 0 { if s.f.ast.k.d[v] == N_CLOSURE() { continue } }
        bound_put(s, s.f.ast.a.d[x], o)
    }
}

// Does the text name it, other than behind a dot?
fn text_names(b: Bytes, name: Bytes) -> bool {
    for i in irange(0, b.n - name.n + 1) {
        if b.d[i] != name.d[0] || !same_run(b.d, i, name.d, 0, name.n) { continue }
        if i > 0 {
            if word_sign(b.d[i - 1]) { continue }
            // `..name` is a range, `.name` a field
            if b.d[i - 1] == 46 { if i < 2 || b.d[max2(i - 2, 0)] != 46 { continue } }
        }
        if i + name.n < b.n { if word_sign(b.d[i + name.n]) { continue } }
        return true
    }
    return false
}

// One field of a line up to a blank, the last one up to the end of the line; returns the place behind it
fn var_field(b: Bytes, from: int, last: bool, mut o: Bytes) -> int {
    o.n = 0
    mut p = from
    while p < b.n && b.d[p] != 10 && (last || b.d[p] != 32) { put(o, b.d[p]) ; p += 1 }
    return p + 1
}

fn kept_add(mut w: Whole, number: Bytes, name: Bytes) {
    if has_name(w.drop, name) { return }
    put_slice(w.kept, number.d, 0, number.n) ; put(w.kept, 32) ; put_slice(w.kept, name.d, 0, name.n) ; put(w.kept, 10)
}
fn kept_number(w: Whole, name: Bytes) -> int {
    mut number = bytes_new(8)
    mut one = bytes_new(32)
    mut p = 0
    while p < w.kept.n {
        p = var_field(w.kept, p, false, number)
        p = var_field(w.kept, p, true, one)
        if buf_same(one, name) { return text_number(number) }
    }
    return 0 - 1
}

// The variables of the session that this cell names become variables of it. fresh: the names it declares itself. w.kept gets what stays
// Types that this cell declares in another form than an earlier one, and all types that have such a part, go to s.w.newer. A value of the old
// form is not one of the new: its variable does not stay, and this cell does not get it
fn types_newer(mut s: Service, list: int) {
    s.w.newer.n = 0
    let base = s.f.src.starts.d[s.file]
    for i in irange(0, list_len(s.f.ast, list)) {
        let d = list_at(s.f.ast, list, i)
        let k = s.f.ast.k.d[d]
        if k != D_STRUCT() && k != D_ENUM() && k != D_ALIAS() { continue }
        mut name = bytes_new(32)
        put_name(name, s.f.nm, s.f.ast.b.d[d])
        let from = def_start(s, d) - base
        let old = old_text(s.w, name)
        if old < 0 { continue }
        let size = s.f.ast.to.d[d] - base - from
        mut same = false
        if old + size <= s.w.old.n { same = same_run(s.w.old.d, old, s.code.d, from, size) && old_size(s.w, name) == size }
        if !same { put_slice(s.w.newer, name.d, 0, name.n) ; put(s.w.newer, 10) }
    }
    if s.w.newer.n == 0 { return }
    // A type with a part of such a type is another one as well
    for turn in irange(0, 32) {
        let before = s.w.newer.n
        mut p = 0
        while p < s.w.old.n {
            mut name = bytes_new(32)
            while s.w.old.d[p] != 32 { put(name, s.w.old.d[p]) ; p += 1 }
            p += 1
            mut size = 0
            while s.w.old.d[p] != 10 { size = size * 10 + s.w.old.d[p] - 48 ; p += 1 }
            p += 1
            mut text = bytes_new(size)
            put_slice(text, s.w.old.d, p, size)
            p += size
            mut kind = false
            for c in irange(0, min2(size, 400)) { if run_is(text.d, c, size, "struct ") || run_is(text.d, c, size, "enum ") || run_is(text.d, c, size, "type ") { kind = true } }
            if kind && !has_name(s.w.newer, name) { if names_newer(s.w, text) { put_slice(s.w.newer, name.d, 0, name.n) ; put(s.w.newer, 10) } }
        }
        if s.w.newer.n == before { break }
    }
}
fn names_newer(w: Whole, text: Bytes) -> bool {
    mut from = 0
    for i in irange(0, w.newer.n) {
        if w.newer.d[i] != 10 { continue }
        mut one = bytes_new(32)
        put_slice(one, w.newer.d, from, i - from)
        if text_names(text, one) { return true }
        from = i + 1
    }
    return false
}
// Where the declaration with this name begins in w.old, -1 = there is none
fn old_text(w: Whole, name: Bytes) -> int {
    mut p = 0
    while p < w.old.n {
        let at = p
        while w.old.d[p] != 32 { p += 1 }
        let hit = p - at == name.n && same_run(w.old.d, at, name.d, 0, name.n)
        p += 1
        mut size = 0
        while w.old.d[p] != 10 { size = size * 10 + w.old.d[p] - 48 ; p += 1 }
        p += 1
        if hit { return p }
        p += size
    }
    return 0 - 1
}
fn old_size(w: Whole, name: Bytes) -> int {
    let at = old_text(w, name)
    if at < 0 { return 0 }
    mut p = at - 2
    mut n = 0
    mut ten = 1
    while p > 0 && is_num(w.old.d[p]) { n += (w.old.d[p] - 48) * ten ; ten = ten * 10 ; p -= 1 }
    return n
}

fn vars_put(mut w: Whole, fresh: Bytes, mut o: Bytes) {
    mut number = bytes_new(8)
    mut mu = bytes_new(8)
    mut name = bytes_new(32)
    mut ty = bytes_new(64)
    mut p = 0
    while p < w.vars.n {
        p = var_field(w.vars, p, false, number)
        p = var_field(w.vars, p, false, mu)
        p = var_field(w.vars, p, false, name)
        p = var_field(w.vars, p, true, ty)
        let again = has_name(fresh, name)
        if names_newer(w, ty) { if again { kept_add(w, number, name) } ; continue }
        if text_names(w.clean, name) {
            put_str(o, if mu.d[0] == 49 { "mut " } else { "let " })
            put_slice(o, name.d, 0, name.n) ; put_str(o, " = incell.take<") ; put_slice(o, ty.d, 0, ty.n) ; put_str(o, ">(") ; put_slice(o, number.d, 0, number.n) ; put_str(o, "); ")
            if mu.d[0] == 49 && !again { kept_add(w, number, name) }
        }
        if again { kept_add(w, number, name) }
    }
    mut from = 0
    mut next = w.next
    for i in irange(0, fresh.n) {
        if fresh.d[i] != 10 { continue }
        name.n = 0
        put_slice(name, fresh.d, from, i - from)
        from = i + 1
        if name.n == 0 || name.d[0] == 95 || next >= VARS_MOST() { continue }
        if kept_number(w, name) >= 0 { continue }
        number.n = 0
        put_int(number, next)
        next += 1
        kept_add(w, number, name)
    }
}

fn keep_put(w: Whole, mut o: Bytes) {
    mut number = bytes_new(8)
    mut name = bytes_new(32)
    mut p = 0
    while p < w.kept.n {
        p = var_field(w.kept, p, false, number)
        p = var_field(w.kept, p, true, name)
        put_str(o, "incell.keep(") ; put_slice(o, number.d, 0, number.n) ; put_str(o, ", ") ; put_slice(o, name.d, 0, name.n) ; put(o, 41) ; put(o, 10)
    }
}

// A variable whose type has a closure in it, a chain that nobody has collected for example, cannot be kept: its type cannot be written.
// True: such names went to w.drop, and the text has to be made again without them
fn keep_closures(mut s: Service) -> bool {
    if s.w.kept.n == 0 { return false }
    let base = s.f.src.starts.d[s.file]
    mut some = false
    for n in irange(1, s.f.ast.k.n) {
        if s.f.ast.k.d[n] != N_NAME() || s.f.ast.at.d[n] < base + s.w.tail || s.f.ast.at.d[n] >= base + s.w.end { continue }
        if rk(s.f.ast.rf.d[n]) != RK_LOCAL() { continue }
        let v = rnum(s.f.ast.rf.d[n])
        mut ty = bytes_new(64)
        type_text(s.f, s.f.lo.ty.d[v], ty)
        let closed = ty_closed(s.f, s.f.lo.ty.d[v], 0)
        if closed { put_name(s.w.drop, s.f.nm, s.f.lo.name.d[v]) ; put(s.w.drop, 10) ; some = true }
    }
    return some
}

// A closure somewhere in the type
fn ty_closed(f: Front, ty: int, depth: int) -> bool {
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    if k == K_FN() || k == K_ITEM() || k == K_META() { return true }
    if depth > 5 || k != K_NOM() && k != K_TUPLE() { return false }
    if k == K_NOM() {
        let d = f.ty.a.d[t]
        if f.de.kind.d[d] == D_STRUCT() {
            let first = info(f, d, I_FIELDS())
            for q in irange(0, info(f, d, I_NFIELDS())) { if ty_closed(f, f.de.pool.d[first + q * FI_SIZE() + FI_TYPE()], depth + 1) { return true } }
        }
    }
    let list = if k == K_NOM() { f.ty.b.d[t] } else { f.ty.a.d[t] }
    for i in irange(0, tl_len(f.ty, list)) { if ty_closed(f, tl_at(f.ty, list, i), depth + 1) { return true } }
    return false
}

// Is every error in our last lines? Then those variables have been moved away or cannot be copied: they do not stay
fn keep_failed(mut s: Service) -> bool {
    if s.w.kept.n == 0 { return false }
    let base = s.f.src.starts.d[s.file]
    mut some = false
    for i in irange(0, s.f.dg.code.n) {
        if diag_note(s.f, i) { continue }
        let at = s.f.dg.at.d[i] - base
        if at < s.w.tail || at >= s.w.end { return false }
        mut from = at
        while from > 0 && s.code.d[from - 1] != 10 { from -= 1 }
        mut to = from
        while to < s.code.n && s.code.d[to] != 10 { to += 1 }
        while from < to && s.code.d[from] != 32 { from += 1 }
        if to - from < 3 { return false }
        put_slice(s.w.drop, s.code.d, from + 1, to - from - 2) ; put(s.w.drop, 10)
        some = true
    }
    return some
}

// After a cell that has ended well: its variables join those of the session
// `let n = 41` is a name for the number: the checker has put the number in the place of the name in our last line. The next cell gets a
// variable of the type that the number has here
fn number_keep(mut s: Service, n: int, base: int, mut o: Bytes) {
    let at = s.f.ast.at.d[n] - base
    if at < 2 || !word_sign(s.code.d[at]) || is_num(s.code.d[at]) || s.code.d[at - 1] != 32 || s.code.d[at - 2] != 44 { return }
    mut z = at
    while z < s.code.n && word_sign(s.code.d[z]) { z += 1 }
    mut name = bytes_new(32)
    put_slice(name, s.code.d, at, z - at)
    let i = kept_number(s.w, name)
    if i < 0 || has_name(s.w.told, name) { return }
    mut ty = bytes_new(32)
    type_text(s.f, s.f.ast.ty.d[n], ty)
    if !name_eq(ty, "int") && !name_eq(ty, "f64") { return }
    // The parts of a longer number stand at the same place: once is enough
    put_slice(s.w.told, name.d, 0, name.n) ; put(s.w.told, 10)
    put_int(o, i) ; put_str(o, " 0 ") ; put_slice(o, name.d, 0, name.n) ; put(o, 32) ; put_slice(o, ty.d, 0, ty.n) ; put(o, 10)
    s.w.next = max2(s.w.next, i + 1)
}

fn vars_keep(mut s: Service) {
    s.w.told.n = 0
    host_c(s.w.job.h, "rt_cell_commit", 0, 0, 0, 0)
    mut number = bytes_new(8)
    mut mu = bytes_new(8)
    mut name = bytes_new(32)
    mut ty = bytes_new(64)
    mut o = bytes_new(s.w.vars.n + 256)
    mut p = 0
    while p < s.w.vars.n {
        let from = p
        p = var_field(s.w.vars, p, false, number)
        p = var_field(s.w.vars, p, false, mu)
        p = var_field(s.w.vars, p, false, name)
        p = var_field(s.w.vars, p, true, ty)
        if names_newer(s.w, ty) { s.w.lost = true ; continue }
        if kept_number(s.w, name) < 0 && !has_name(s.w.drop, name) { put_slice(o, s.w.vars.d, from, p - from) }
    }
    // Our last lines name each variable once, and the checker has written its type there
    let base = s.f.src.starts.d[s.file]
    for n in irange(1, s.f.ast.k.n) {
        if s.f.ast.at.d[n] < base + s.w.tail || s.f.ast.at.d[n] >= base + s.w.end { continue }
        if s.f.ast.k.d[n] != N_NAME() { number_keep(s, n, base, o) ; continue }
        if rk(s.f.ast.rf.d[n]) != RK_LOCAL() { continue }
        let v = rnum(s.f.ast.rf.d[n])
        name.n = 0
        ty.n = 0
        put_name(name, s.f.nm, s.f.lo.name.d[v])
        type_text(s.f, s.f.lo.ty.d[v], ty)
        let i = kept_number(s.w, name)
        // The type of a closure cannot be written
        mut plain = i >= 0 && ty.n > 0
        for c in irange(0, ty.n) { if ty.d[c] == 124 || ty.d[c] == 10 { plain = false } }
        if !plain { continue }
        put_int(o, i) ; put(o, 32) ; put(o, 48 + b2i(s.f.lo.mu.d[v] != 0)) ; put(o, 32) ; put_slice(o, name.d, 0, name.n) ; put(o, 32) ; put_slice(o, ty.d, 0, ty.n) ; put(o, 10)
        s.w.next = max2(s.w.next, i + 1)
    }
    s.w.vars = o
}
