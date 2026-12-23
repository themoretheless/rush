// What the text of a program shows of the places that it opens (spec 5.1, 8.2): constants also behind a `let`, an f-string up to its first
// computed part. The first line `uses …` of a file or cell is a request: it names what cannot be seen. `uses none` stays a bound.

// The value of the variable v when it is made by `let v = value`, 0 = it changes or comes from somewhere else
fn let_value(f: Front, v: int) -> int {
    if f.lo.kind.d[v] != LK_VAR() || f.lo.mu.d[v] != 0 { return 0 }
    let p = f.lo.node.d[v]
    if f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 { return 0 }
    // The let stands behind its pattern and its value
    for x in irange(p + 1, min2(p + 3000, f.ast.k.n)) { if f.ast.k.d[x] == N_LET() { if f.ast.a.d[x] == p { return f.ast.c.d[x] } } }
    return 0
}

// Appends the text of x as far as it is known; true = all of it
fn text_seen(mut f: Front, d: int, x: int, mut o: Bytes, depth: int) -> bool {
    if x == 0 || depth > 12 { return false }
    let k = f.ast.k.d[x]
    if k == N_STR() { put_slice(o, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]) ; return true }
    if k == N_INT() { put_int(o, f.ast.a.d[x]) ; return true }
    let r = f.ast.rf.d[x]
    if k == N_NAME() && rk(r) == RK_LOCAL() { return text_seen(f, d, let_value(f, rnum(r)), o, depth + 1) }
    if rk(r) == RK_DECL() && (k == N_NAME() || k == N_FIELD()) {
        if f.de.kind.d[rnum(r)] != D_CONST() { return false }
        return text_seen(f, d, dec(f.ast, f.de.node.d[rnum(r)], R_BODY()), o, depth + 1)
    }
    if k == N_BLOCK() && f.ast.a.d[x] == 0 { return text_seen(f, d, f.ast.b.d[x], o, depth + 1) }
    if k == N_BIN() && f.ast.a.d[x] == OP_ADD() && r == 0 {
        if !text_seen(f, d, f.ast.b.d[x], o, depth + 1) { return false }
        return text_seen(f, d, f.ast.c.d[x], o, depth + 1)
    }
    if k == N_FSTR() {
        let list = f.ast.a.d[x]
        for i in irange(0, list_len(f.ast, list)) {
            let p = list_at(f.ast, list, i)
            if f.ast.k.d[p] == N_FMT() {
                if f.ast.b.d[p] != 0 { return false }
                if !text_seen(f, d, f.ast.a.d[p], o, depth + 1) { return false }
            } else { put_slice(o, f.src.lits.d, f.ast.a.d[p], f.ast.b.d[p]) }
        }
        return true
    }
    return false
}

fn outer_bit(bit: int) -> bool { return (bit & EF_OUTER()) != 0 && bit != EF_NATIVE() }

// The part of the known beginning `val` that is a place of its own: the folder of a path, the host of an address. False: nothing is
fn place_seen(f: Front, bit: int, val: int, mut o: Bytes) -> bool {
    if val == 0 { return false }
    let s = f.nm.start.d[val]
    let n = f.nm.size.d[val]
    if bit == EF_FS_READ() || bit == EF_FS_WRITE() {
        mut to = n
        while to > 0 && f.nm.text.d[s + to - 1] != 47 { to -= 1 }
        // The root of the system is no place that a repair names
        if to < 2 { return false }
        put_slice(o, f.nm.text.d, s, to)
        return true
    }
    if bit == EF_NET() {
        mut from = 0
        for i in irange(0, n - 2) { if from == 0 && f.nm.text.d[s + i] == 58 && f.nm.text.d[s + i + 1] == 47 && f.nm.text.d[s + i + 2] == 47 { from = i + 3 } }
        mut end = from
        while end < n && f.nm.text.d[s + end] != 47 && f.nm.text.d[s + end] != 63 { end += 1 }
        if from == 0 || end >= n || end == from { return false }
        put_slice(o, f.nm.text.d, s + from, end - from)
        return true
    }
    return false
}

fn hole_name(bit: int) -> str {
    if bit == EF_NET() { return "host" }
    if bit == EF_LISTEN() { return "port" }
    if bit == EF_PROC() { return "program" }
    if bit == EF_ENV() { return "name" }
    return "path"
}

// One entry of the line: net("api.x.com"), fs.write("out/") or, where the text shows nothing, net(?host)
fn say_place(mut f: Front, bit: int, kind: int, val: int) {
    mut b = bytes_new(64)
    if kind == RT_TEXT() { say_right(f, 0, bit, kind, val) ; return }
    say_effect(f, bit)
    say(f, "(")
    if place_seen(f, bit, val, b) { put(f.dg.text, 34) ; put_slice(f.dg.text, b.d, 0, b.n) ; put(f.dg.text, 34) } else { say(f, "?") ; say(f, hole_name(bit)) }
    say(f, ")")
}

// Does the line `cl` name a place for a computed right of this kind?
fn line_covers(mut f: Front, cl: int, bit: int, mut out: Ints) -> bool {
    if cl == 0 { return false }
    let list = f.ast.c.d[cl]
    for i in irange(0, list_len(f.ast, list)) { if right_named(f, 0, list_at(f.ast, list, i), out) == bit { return true } }
    return false
}

// A cell whose places are computed names them in its first line; one repair has the whole line
fn cell_line(mut f: Front, mut e: Effects, d: int, cl: int, mut out: Ints) {
    mut missing = 0
    mut r = e.rhead.d[d]
    while r != 0 {
        let bit = e.rbit.d[r]
        if e.rkind.d[r] != RT_TEXT() && outer_bit(bit) && bit != EF_FS_READ() && bit != EF_EDIT() && bit != EF_DEPS() { if !line_covers(f, cl, bit, out) { missing = r } }
        r = e.rnext.d[r]
    }
    if missing == 0 { return }
    let n = e.rnode.d[missing]
    mut x = 0
    if n > 0 { x = err_at(f, 501, n) } else { let at = thing_place(f, n) ; x = err(f, 501, at, at + 1) }
    say(f, "this place is known only while the cell runs, so its first line has to name it: ")
    say_effect(f, e.rbit.d[missing])
    line_fix(f, e, x, d, cl)
}

// The line with everything: what it says already and every computed place
fn line_fix(mut f: Front, mut e: Effects, x: int, d: int, cl: int) {
    if cl != 0 { fix(f, x, f.ast.at.d[cl], f.ast.to.d[cl], 0) } else {
        let top = list_at(f.ast, f.mods.d[f.de.mod.d[d]], 0)
        let at = f.src.starts.d[f.modfile.d[f.de.mod.d[d]]]
        fix(f, x, min2(at, f.ast.at.d[top]), min2(at, f.ast.at.d[top]), 0)
    }
    say(f, "uses ")
    mut first = true
    if cl != 0 {
        let list = f.ast.c.d[cl]
        for i in irange(0, list_len(f.ast, list)) {
            let p = list_at(f.ast, list, i)
            // An entry without an argument is what the repair replaces
            if f.ast.k.d[p] == N_CALL() { if !first { say(f, ", ") } ; first = false ; say_node(f, p) }
        }
    }
    let from = f.dg.text.n
    mut out = ints_new(8)
    mut known = bytes_new(64)
    mut r = e.rhead.d[d]
    while r != 0 {
        let bit = e.rbit.d[r]
        // A place that the line names already is compared with what is computed; a hole beside it says nothing
        let told = line_covers(f, cl, bit, out) && !place_seen(f, bit, e.rval.d[r], known)
        if e.rkind.d[r] != RT_TEXT() && outer_bit(bit) && bit != EF_FS_READ() && !told {
            // The same place twice is written once
            let before = f.dg.text.n
            if !first { say(f, ", ") }
            let at2 = f.dg.text.n
            say_place(f, bit, e.rkind.d[r], e.rval.d[r])
            if said_before(f, from, before, at2) { f.dg.text.n = before } else { first = false }
        }
        r = e.rnext.d[r]
    }
    if cl == 0 { put(f.dg.text, 10) }
}

// Stands the entry at at2..end already in from..before?
fn said_before(f: Front, from: int, before: int, at2: int) -> bool {
    let n = f.dg.text.n - at2
    mut i = from
    while i + n <= before {
        mut same = true
        for j in irange(0, n) { if same && f.dg.text.d[i + j] != f.dg.text.d[at2 + j] { same = false } }
        if same { return true }
        i += 1
    }
    return false
}

// `uses net` without an argument in the first line: only a person gives such a right. The places that the text shows stand in the repair
fn bound_bare(mut f: Front, mut e: Effects, m: int, cl: int, mut out: Ints) {
    let list = f.ast.c.d[cl]
    for i in irange(0, list_len(f.ast, list)) {
        let p = list_at(f.ast, list, i)
        if f.ast.k.d[p] != N_CALL() && f.ast.k.d[p] != N_ERROR() {
            let bit = effect_bit(f, p)
            if outer_bit(bit) && bit != EF_MCP() && bit != EF_EDIT() && bit != EF_DEPS() {
                let x = err_at(f, 501, p)
                say(f, "the first line names places; everything of a kind is a right that only a person gives, on the command line")
                fix_node(f, x, p, 0)
                let from = f.dg.text.n
                mut first = true
                for d in irange(1, e.base) {
                    mut r = 0
                    if f.de.mod.d[d] == m { r = e.rhead.d[d] }
                    while r != 0 {
                        if e.rbit.d[r] == bit && e.rkind.d[r] != RT_PARAM() {
                            let before = f.dg.text.n
                            if !first { say(f, ", ") }
                            let at2 = f.dg.text.n
                            say_place(f, bit, e.rkind.d[r], e.rval.d[r])
                            if said_before(f, from, before, at2) { f.dg.text.n = before } else { first = false }
                        }
                        r = e.rnext.d[r]
                    }
                }
                if first { say_place(f, bit, RT_OPEN(), 0) }
            }
        }
    }
}

// The host of an address, with its port: https://api.x.com/notes is api.x.com, http://x.com is x.com:80, because a right without a port is one
// for 443. whole: the text is known to its end. 0 = val is no address, or its host is not known completely
fn url_host(mut f: Front, val: int, whole: bool) -> int {
    let s = f.nm.start.d[val]
    let n = f.nm.size.d[val]
    mut from = 0
    for i in irange(0, n - 2) { if from == 0 && f.nm.text.d[s + i] == 58 && f.nm.text.d[s + i + 1] == 47 && f.nm.text.d[s + i + 2] == 47 { from = i + 3 } }
    if from == 0 { return 0 }
    mut end = from
    mut port = false
    while end < n && f.nm.text.d[s + end] != 47 && f.nm.text.d[s + end] != 63 && f.nm.text.d[s + end] != 35 { if f.nm.text.d[s + end] == 58 { port = true } ; end += 1 }
    if end == from || (end >= n && !whole) { return 0 }
    mut b = bytes_new(64)
    put_slice(b, f.nm.text.d, s + from, end - from)
    // http, ws: four and two letters in front of ://
    if !port && (from == 7 || from == 5) { put_str(b, ":80") }
    return name_of(f.nm, b.d, 0, b.n)
}
