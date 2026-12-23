// Runs cells and tests until the compiler can: walks over the tree with values made of two numbers. It knows int, bool, text, lists,
// functions, loops and what goes through the door, enough to use and to attack the server. Everything else ends with a clear message.
// To be deleted when the compiler is connected; the four functions the worker needs are svc_run, svc_test and what they call.

// Kinds of values: 0 (), 1 int, 2 bool, 3 text (its number), 4 list (its number), 5 None, 6 error (number of its text)
// flow: 0 goes on, 1 break, 2 continue, 3 return, 4 trap, 5 an error that leaves the function
struct Play { k: int, p: int, flow: int, names: Ints, vk: Ints, vp: Ints, base: int, heap: Bytes, ta: Ints, tn: Ints, lk: Ints, ls: Ints, ln: Ints, lc: Ints,
              fns: Ints, kind: Bytes, msg: Bytes, at: int, depth: int, needs: Bytes, seen: Ints }

fn play_new() -> Play {
    return Play { k: 0, p: 0, flow: 0, names: ints_new(256), vk: ints_new(256), vp: ints_new(256), base: 0, heap: bytes_new(16384), ta: ints_new(256), tn: ints_new(256),
                  lk: ints_new(1024), ls: ints_new(64), ln: ints_new(64), lc: ints_new(64), fns: ints_new(64), kind: bytes_new(32), msg: bytes_new(256), at: 0, depth: 0,
                  needs: bytes_new(256), seen: ints_new(64) }
}

fn give(mut v: Worker, k: int, p: int) { v.svc.ev.k = k ; v.svc.ev.p = p }

fn text_new(mut e: Play, d: u8_buf, at: int, n: int) -> int {
    let h = ints_push(e.ta, e.heap.n)
    ints_push(e.tn, n)
    put_slice(e.heap, d, at, n)
    return h
}
fn give_text(mut v: Worker, b: Bytes) { let h = text_new(v.svc.ev, b.d, 0, b.n) ; give(v, 3, h) }
fn get_text(e: Play, h: int, mut o: Bytes) { put_slice(o, e.heap.d, e.ta.d[h], e.tn.d[h]) }

fn list_new(mut e: Play, cap: int) -> int {
    let h = ints_push(e.ls, e.lk.n)
    ints_push(e.ln, 0)
    ints_push(e.lc, max2(cap, 4))
    ints_room(e.lk, max2(cap, 4) * 2)
    e.lk.n += max2(cap, 4) * 2
    return h
}
fn list_push(mut e: Play, h: int, k: int, p: int) {
    if e.ln.d[h] == e.lc.d[h] {
        let cap = e.lc.d[h] * 2
        let from = e.ls.d[h]
        ints_room(e.lk, cap * 2)
        let to = e.lk.n
        for i in irange(0, e.ln.d[h] * 2) { e.lk.d[to + i] = e.lk.d[from + i] }
        e.lk.n += cap * 2
        e.ls.d[h] = to
        e.lc.d[h] = cap
    }
    let at = e.ls.d[h] + e.ln.d[h] * 2
    e.lk.d[at] = k
    e.lk.d[at + 1] = p
    e.ln.d[h] += 1
}
// Lists are values: whoever keeps one gets his own
fn list_copy(mut e: Play, h: int) -> int {
    let n = e.ln.d[h]
    let c = list_new(e, n)
    for i in irange(0, n) {
        let at = e.ls.d[h] + i * 2
        mut p = e.lk.d[at + 1]
        let k = e.lk.d[at]
        if k == 4 { p = list_copy(e, p) }
        list_push(e, c, k, p)
    }
    return c
}

fn play_trap(mut v: Worker, n: int, kind: str, msg: str) {
    if v.svc.ev.flow == 4 { return }
    v.svc.ev.flow = 4
    v.svc.ev.at = n
    v.svc.ev.kind.n = 0
    v.svc.ev.msg.n = 0
    put_str(v.svc.ev.kind, kind)
    put_str(v.svc.ev.msg, msg)
}
fn trap_no(mut v: Worker, n: int) { play_trap(v, n, "unknown", "this form cannot be run yet: the compiler is not connected to this server") }

// ---- names -----------------------------------------------------------------------------------------------
fn var_find(e: Play, name: int) -> int {
    mut i = e.names.n - 1
    while i >= e.base { if e.names.d[i] == name { return i } ; i -= 1 }
    return 0 - 1
}
fn var_push(mut e: Play, name: int, k: int, p: int) { ints_push(e.names, name) ; ints_push(e.vk, k) ; ints_push(e.vp, p) }
fn vars_cut(mut e: Play, n: int) { e.names.n = n ; e.vk.n = n ; e.vp.n = n }

fn fn_find(s: Service, name: int) -> int {
    mut i = s.ev.fns.n - 1
    while i >= 0 { if s.f.ast.b.d[s.ev.fns.d[i]] == name { return s.ev.fns.d[i] } ; i -= 1 }
    mut w = ints_new(8)
    walk_start(w)
    while walk_next(s, w) {
        if tb(s.files, w.d[3], 0) == 1 && w.d[4] == 0 && s.f.ast.k.d[w.d[5]] == D_FN() && s.f.ast.b.d[w.d[5]] == name { return w.d[5] }
    }
    return 0
}

// The play_callee as it is written, when it begins with something that is no variable: fs.read_text
fn play_callee(v: Worker, n: int, mut o: Bytes) -> bool {
    mut a = n
    while v.svc.f.ast.k.d[a] == N_FIELD() { a = v.svc.f.ast.a.d[a] }
    if v.svc.f.ast.k.d[a] != N_NAME() || a == n { return false }
    if var_find(v.svc.ev, v.svc.f.ast.a.d[a]) >= 0 { return false }
    for i in irange(v.svc.f.ast.at.d[n], v.svc.f.ast.to.d[n]) { let c = v.svc.f.src.text.d[i] ; if c > 32 { put(o, c) } }
    return true
}

// ---- expressions ---------------------------------------------------------------------------------------------
fn eval(mut v: Worker, n: int) {
    if v.svc.ev.flow != 0 { return }
    let k = v.svc.f.ast.k.d[n]
    let a = v.svc.f.ast.a.d[n]
    let b = v.svc.f.ast.b.d[n]
    let c = v.svc.f.ast.c.d[n]
    if k == N_INT() { give(v, 1, a) ; return }
    if k == N_BOOL() { give(v, 2, a) ; return }
    if k == N_CHAR() { give(v, 1, a) ; return }
    if k == N_NONE() { give(v, 5, 0) ; return }
    if k == N_UNIT() || n == 0 { give(v, 0, 0) ; return }
    if k == N_STR() { let h = text_new(v.svc.ev, v.svc.f.src.lits.d, a, b) ; give(v, 3, h) ; return }
    if k == N_NAME() {
        let i = var_find(v.svc.ev, a)
        if i < 0 {
            play_trap(v, n, "name", "there is no variable `")
            put_name(v.svc.ev.msg, v.svc.f.nm, a) ; put(v.svc.ev.msg, 96)
            return
        }
        give(v, v.svc.ev.vk.d[i], v.svc.ev.vp.d[i])
        return
    }
    if k == N_BIN() { eval_bin(v, n, a, b, c) ; return }
    if k == N_UN() { eval(v, b) ; eval_un(v, n, a) ; return }
    if k == N_CALL() { eval_call(v, n, a, b) ; return }
    if k == N_IF() {
        eval(v, a)
        if v.svc.ev.flow != 0 { return }
        if v.svc.ev.p == 1 { eval(v, b) } else { if c != 0 { eval(v, c) } else { give(v, 0, 0) } }
        return
    }
    if k == N_BLOCK() { eval_block(v, n) ; return }
    if k == N_CHAIN() { eval_chain(v, n, a) ; return }
    if k == N_FSTR() { eval_fstr(v, a) ; return }
    if k == N_ARRAY() { eval_array(v, a) ; return }
    if k == N_REPEAT() { eval_repeat(v, n, a, b) ; return }
    if k == N_INDEX() { eval_index(v, n, a, b) ; return }
    if k == N_TRY() {
        eval(v, a)
        if v.svc.ev.flow == 0 && (v.svc.ev.k == 6 || v.svc.ev.k == 5) { v.svc.ev.flow = 5 ; v.svc.ev.at = n }
        return
    }
    eval_statement(v, n, k, a, b, c)
}

fn eval_statement(mut v: Worker, n: int, k: int, a: int, b: int, c: int) {
    if k == N_DO() { eval(v, a) ; give(v, 0, 0) ; return }
    if k == N_LET() {
        if c != 0 { eval(v, c) } else { give(v, 0, 0) }
        if v.svc.ev.flow != 0 { return }
        if v.svc.f.ast.k.d[a] != P_BIND() { trap_no(v, n) ; return }
        let kind = v.svc.ev.k
        mut p = v.svc.ev.p
        if kind == 4 { p = list_copy(v.svc.ev, p) }
        var_push(v.svc.ev, v.svc.f.ast.a.d[a], kind, p)
        give(v, 0, 0)
        return
    }
    if k == N_ASSIGN() { eval_assign(v, n, a, b, c) ; return }
    if k == N_WHILE() || k == N_LOOP() { eval_while(v, k, a, c) ; return }
    if k == N_FOR() { eval_for(v, n, a, b, c) ; return }
    if k == N_BREAK() { v.svc.ev.flow = 1 ; return }
    if k == N_CONTINUE() { v.svc.ev.flow = 2 ; return }
    if k == N_RETURN() { eval(v, a) ; if v.svc.ev.flow == 0 { v.svc.ev.flow = 3 } ; return }
    if k == N_ASSERT() {
        eval(v, a)
        if v.svc.ev.flow != 0 || v.svc.ev.p == 1 { give(v, 0, 0) ; return }
        mut why = bytes_new(64)
        if b != 0 { eval(v, b) ; if v.svc.ev.k == 3 { get_text(v.svc.ev, v.svc.ev.p, why) } }
        play_trap(v, n, "assert", "the assertion does not hold")
        if why.n > 0 { v.svc.ev.msg.n = 0 ; put_slice(v.svc.ev.msg, why.d, 0, why.n) }
        return
    }
    trap_no(v, n)
}

fn eval_block(mut v: Worker, n: int) {
    let list = v.svc.f.ast.a.d[n]
    let last = v.svc.f.ast.b.d[n]
    let mark = v.svc.ev.names.n
    for i in irange(0, list_len(v.svc.f.ast, list)) {
        if v.svc.ev.flow != 0 { break }
        eval(v, list_at(v.svc.f.ast, list, i))
    }
    if v.svc.ev.flow == 0 { if last != 0 { eval(v, last) } else { give(v, 0, 0) } }
    vars_cut(v.svc.ev, mark)
}

fn eval_while(mut v: Worker, k: int, a: int, c: int) {
    mut rounds = 0
    while v.svc.ev.flow == 0 {
        if k == N_WHILE() {
            eval(v, a)
            if v.svc.ev.flow != 0 || v.svc.ev.p != 1 { break }
            eval(v, c)
        } else { eval(v, a) }
        if v.svc.ev.flow == 1 { v.svc.ev.flow = 0 ; break }
        if v.svc.ev.flow == 2 { v.svc.ev.flow = 0 }
        rounds += 1
    }
    if v.svc.ev.flow == 0 { give(v, 0, 0) }
}

fn eval_for(mut v: Worker, n: int, a: int, b: int, c: int) {
    if v.svc.f.ast.k.d[a] != P_BIND() { trap_no(v, n) ; return }
    let name = v.svc.f.ast.a.d[a]
    mut from = 0
    mut to = 0
    mut list = 0 - 1
    if v.svc.f.ast.k.d[b] == N_RANGE() {
        eval(v, v.svc.f.ast.a.d[b])
        from = v.svc.ev.p
        eval(v, v.svc.f.ast.b.d[b])
        to = v.svc.ev.p + v.svc.f.ast.c.d[b]
    } else {
        eval(v, b)
        if v.svc.ev.k != 4 && v.svc.ev.flow == 0 { trap_no(v, n) }
        if v.svc.ev.flow == 0 { list = v.svc.ev.p ; to = v.svc.ev.ln.d[list] }
    }
    mut i = from
    let mark = v.svc.ev.names.n
    while i < to && v.svc.ev.flow == 0 {
        if list < 0 { var_push(v.svc.ev, name, 1, i) } else {
            let at = v.svc.ev.ls.d[list] + i * 2
            let vk = v.svc.ev.lk.d[at]
            let vp = v.svc.ev.lk.d[at + 1]
            var_push(v.svc.ev, name, vk, vp)
        }
        eval(v, c)
        vars_cut(v.svc.ev, mark)
        if v.svc.ev.flow == 1 { v.svc.ev.flow = 0 ; break }
        if v.svc.ev.flow == 2 { v.svc.ev.flow = 0 }
        i += 1
    }
    if v.svc.ev.flow == 0 { give(v, 0, 0) }
}

fn eval_un(mut v: Worker, n: int, op: int) {
    if v.svc.ev.flow != 0 { return }
    if op == OP_NOT() { v.svc.ev.p = 1 - v.svc.ev.p ; return }
    if op == OP_NEG() { v.svc.ev.p = 0 - v.svc.ev.p ; return }
    trap_no(v, n)
}

fn eval_bin(mut v: Worker, n: int, op: int, b: int, c: int) {
    eval(v, b)
    if v.svc.ev.flow != 0 { return }
    let k1 = v.svc.ev.k
    let p1 = v.svc.ev.p
    if op == OP_LAND() { if p1 == 1 { eval(v, c) } ; return }
    if op == OP_LOR() { if p1 == 0 { eval(v, c) } ; return }
    if op == OP_ELSE() { if k1 == 5 { eval(v, c) } ; return }
    eval(v, c)
    if v.svc.ev.flow != 0 { return }
    binary(v, n, op, k1, p1, v.svc.ev.k, v.svc.ev.p)
}

fn binary(mut v: Worker, n: int, op: int, k1: int, p1: int, k2: int, p2: int) {
    if op >= OP_EQ() && op <= OP_GE() { play_compare(v, n, op, k1, p1, k2, p2) ; return }
    if k1 == 3 && k2 == 3 && op == OP_ADD() {
        mut t = bytes_new(64)
        get_text(v.svc.ev, p1, t)
        get_text(v.svc.ev, p2, t)
        give_text(v, t)
        return
    }
    if k1 != 1 || k2 != 1 { play_trap(v, n, "type", "these two values cannot be combined") ; return }
    mut r = 0
    mut bad = false
    if op == OP_ADD() { r = p1 + p2 ; bad = ((p1 ^ r) & (p2 ^ r)) < 0 }
    if op == OP_SUB() { r = p1 - p2 ; bad = ((p1 ^ p2) & (p1 ^ r)) < 0 }
    if op == OP_MUL() { r = p1 * p2 ; if p1 != 0 { bad = r / p1 != p2 } }
    if op == OP_WADD() { r = p1 + p2 }
    if op == OP_WSUB() { r = p1 - p2 }
    if op == OP_WMUL() { r = p1 * p2 }
    if op == OP_DIV() || op == OP_REM() {
        if p2 == 0 { play_trap(v, n, "division", "division by zero") ; return }
        if op == OP_DIV() { r = p1 / p2 } else { r = p1 % p2 }
    }
    if op == OP_AND() { r = p1 & p2 }
    if op == OP_OR() { r = bor(p1, p2) }
    if op == OP_XOR() { r = p1 ^ p2 }
    if op == OP_SHL() { r = p1 << p2 }
    if op == OP_SHR() { r = p1 >> p2 }
    if bad { play_trap(v, n, "overflow", "the result does not fit into an int") ; return }
    give(v, 1, r)
}

fn play_compare(mut v: Worker, n: int, op: int, k1: int, p1: int, k2: int, p2: int) {
    mut d = p1 - p2
    if p1 > p2 { d = 1 }
    if p1 < p2 { d = 0 - 1 }
    if k1 != k2 { d = 2 } else {
        if k1 == 3 {
            mut a = bytes_new(64)
            mut b = bytes_new(64)
            get_text(v.svc.ev, p1, a)
            get_text(v.svc.ev, p2, b)
            d = 0
            for i in irange(0, min2(a.n, b.n)) { if a.d[i] != b.d[i] { d = a.d[i] - b.d[i] ; break } }
            if d == 0 { d = a.n - b.n }
        }
        if k1 == 4 {
            mut a = bytes_new(64)
            mut b = bytes_new(64)
            put_value(v.svc.ev, k1, p1, 1, a)
            put_value(v.svc.ev, k2, p2, 1, b)
            d = b2i(!buf_same(a, b))
        }
    }
    mut r = false
    if op == OP_EQ() { r = d == 0 }
    if op == OP_NE() { r = d != 0 }
    if op == OP_LT() { r = d < 0 }
    if op == OP_LE() { r = d <= 0 }
    if op == OP_GT() { r = d > 0 }
    if op == OP_GE() { r = d >= 0 }
    give(v, 2, b2i(r))
}

fn eval_chain(mut v: Worker, n: int, list: int) {
    mut i = 0
    eval(v, list_at(v.svc.f.ast, list, 0))
    while i + 2 < list_len(v.svc.f.ast, list) && v.svc.ev.flow == 0 {
        let k1 = v.svc.ev.k
        let p1 = v.svc.ev.p
        eval(v, list_at(v.svc.f.ast, list, i + 2))
        if v.svc.ev.flow != 0 { return }
        let k2 = v.svc.ev.k
        let p2 = v.svc.ev.p
        play_compare(v, n, list_at(v.svc.f.ast, list, i + 1), k1, p1, k2, p2)
        if v.svc.ev.p == 0 { return }
        if i + 4 < list_len(v.svc.f.ast, list) { give(v, k2, p2) }
        i += 2
    }
}

fn eval_fstr(mut v: Worker, list: int) {
    mut o = bytes_new(64)
    for i in irange(0, list_len(v.svc.f.ast, list)) {
        let x = list_at(v.svc.f.ast, list, i)
        if v.svc.f.ast.k.d[x] == N_STR() { put_slice(o, v.svc.f.src.lits.d, v.svc.f.ast.a.d[x], v.svc.f.ast.b.d[x]) } else {
            eval(v, v.svc.f.ast.a.d[x])
            if v.svc.ev.flow != 0 { return }
            put_value(v.svc.ev, v.svc.ev.k, v.svc.ev.p, 0, o)
        }
    }
    give_text(v, o)
}

fn eval_array(mut v: Worker, list: int) {
    let h = list_new(v.svc.ev, list_len(v.svc.f.ast, list))
    for i in irange(0, list_len(v.svc.f.ast, list)) {
        eval(v, list_at(v.svc.f.ast, list, i))
        if v.svc.ev.flow != 0 { return }
        let k = v.svc.ev.k
        let p = v.svc.ev.p
        list_push(v.svc.ev, h, k, p)
    }
    give(v, 4, h)
}
fn eval_repeat(mut v: Worker, n: int, a: int, b: int) {
    eval(v, a)
    let k = v.svc.ev.k
    let p = v.svc.ev.p
    eval(v, b)
    if v.svc.ev.flow != 0 { return }
    let count = v.svc.ev.p
    if count < 0 { play_trap(v, n, "length", "a length is not negative") ; return }
    let h = list_new(v.svc.ev, count)
    for i in irange(0, count) { list_push(v.svc.ev, h, k, p) }
    give(v, 4, h)
}

fn eval_index(mut v: Worker, n: int, a: int, b: int) {
    eval(v, a)
    if v.svc.ev.flow != 0 { return }
    let k = v.svc.ev.k
    let h = v.svc.ev.p
    eval(v, list_at(v.svc.f.ast, b, 0))
    if v.svc.ev.flow != 0 { return }
    if k != 4 || v.svc.ev.k != 1 { trap_no(v, n) ; return }
    let i = v.svc.ev.p
    if i < 0 || i >= v.svc.ev.ln.d[h] { trap_index(v, n, i, v.svc.ev.ln.d[h]) ; return }
    let at = v.svc.ev.ls.d[h] + i * 2
    give(v, v.svc.ev.lk.d[at], v.svc.ev.lk.d[at + 1])
}
fn trap_index(mut v: Worker, n: int, i: int, len_: int) {
    play_trap(v, n, "index", "index ")
    put_int(v.svc.ev.msg, i) ; put_str(v.svc.ev.msg, " is not in 0..") ; put_int(v.svc.ev.msg, len_)
}

fn eval_assign(mut v: Worker, n: int, a: int, op: int, c: int) {
    eval(v, c)
    if v.svc.ev.flow != 0 { return }
    let k2 = v.svc.ev.k
    let p2 = v.svc.ev.p
    if op != 0 {
        eval(v, a)
        if v.svc.ev.flow != 0 { return }
        binary(v, n, op, v.svc.ev.k, v.svc.ev.p, k2, p2)
        if v.svc.ev.flow != 0 { return }
    }
    let k = v.svc.ev.k
    let p = v.svc.ev.p
    if v.svc.f.ast.k.d[a] == N_NAME() {
        let i = var_find(v.svc.ev, v.svc.f.ast.a.d[a])
        if i < 0 { eval(v, a) ; return }
        v.svc.ev.vk.d[i] = k
        v.svc.ev.vp.d[i] = p
        give(v, 0, 0)
        return
    }
    if v.svc.f.ast.k.d[a] == N_INDEX() {
        eval(v, v.svc.f.ast.a.d[a])
        let h = v.svc.ev.p
        let is_list = v.svc.ev.k == 4
        eval(v, list_at(v.svc.f.ast, v.svc.f.ast.b.d[a], 0))
        if v.svc.ev.flow != 0 { return }
        if !is_list { trap_no(v, n) ; return }
        let i = v.svc.ev.p
        if i < 0 || i >= v.svc.ev.ln.d[h] { trap_index(v, n, i, v.svc.ev.ln.d[h]) ; return }
        let at = v.svc.ev.ls.d[h] + i * 2
        v.svc.ev.lk.d[at] = k
        v.svc.ev.lk.d[at + 1] = p
        give(v, 0, 0)
        return
    }
    trap_no(v, n)
}

// ---- calls ---------------------------------------------------------------------------------------------------------
fn eval_call(mut v: Worker, n: int, a: int, args: int) {
    let kind = v.svc.f.ast.k.d[a]
    // Arguments go to a list, with their names beside
    if kind == N_FIELD() {
        mut path = bytes_new(32)
        if play_callee(v, a, path) {
            let h = eval_args(v, args)
            if v.svc.ev.flow == 0 { call_path(v, n, path, args, h) }
            return
        }
        let obj = v.svc.f.ast.a.d[a]
        eval(v, obj)
        if v.svc.ev.flow != 0 { return }
        let ok = v.svc.ev.k
        let op = v.svc.ev.p
        let h = eval_args(v, args)
        if v.svc.ev.flow == 0 { play_method(v, n, v.svc.f.ast.b.d[a], ok, op, h) }
        return
    }
    if kind != N_NAME() { trap_no(v, n) ; return }
    let h = eval_args(v, args)
    if v.svc.ev.flow != 0 { return }
    mut name = bytes_new(32)
    put_name(name, v.svc.f.nm, v.svc.f.ast.a.d[a])
    let d = fn_find(v.svc, v.svc.f.ast.a.d[a])
    if d != 0 { play_call(v, n, d, args, h) ; return }
    if name_eq(name, "print") {
        for i in irange(0, v.svc.ev.ln.d[h]) {
            if i > 0 { put(v.print, 32) }
            let at = v.svc.ev.ls.d[h] + i * 2
            put_value(v.svc.ev, v.svc.ev.lk.d[at], v.svc.ev.lk.d[at + 1], 0, v.print)
        }
        put(v.print, 10)
        if v.print.n > 4000 { print_flush(v) }
        give(v, 0, 0)
        return
    }
    if name_eq(name, "panic") {
        play_trap(v, n, "panic", "")
        if v.svc.ev.ln.d[h] > 0 { let at = v.svc.ev.ls.d[h] ; put_value(v.svc.ev, v.svc.ev.lk.d[at], v.svc.ev.lk.d[at + 1], 0, v.svc.ev.msg) }
        return
    }
    if name_eq(name, "input") { mut t = bytes_new(64) ; put_slice(t, v.svc.input.d, 0, v.svc.input.n) ; give_text(v, t) ; return }
    play_trap(v, n, "name", "there is no function `")
    put_slice(v.svc.ev.msg, name.d, 0, name.n) ; put(v.svc.ev.msg, 96)
}

fn eval_args(mut v: Worker, args: int) -> int {
    let n = list_len(v.svc.f.ast, args)
    let h = list_new(v.svc.ev, n)
    for i in irange(0, n) {
        eval(v, v.svc.f.ast.a.d[list_at(v.svc.f.ast, args, i)])
        if v.svc.ev.flow != 0 { return h }
        let k = v.svc.ev.k
        let p = v.svc.ev.p
        list_push(v.svc.ev, h, k, p)
    }
    return h
}

fn play_call(mut v: Worker, n: int, d: int, args: int, h: int) {
    if v.svc.ev.depth > 400 { play_trap(v, n, "stack", "the calls are nested too deeply") ; return }
    let params = dec(v.svc.f.ast, d, R_PARAMS())
    let mark = v.svc.ev.names.n
    let base = v.svc.ev.base
    for i in irange(0, list_len(v.svc.f.ast, params)) {
        let q = list_at(v.svc.f.ast, params, i)
        if i < v.svc.ev.ln.d[h] {
            let at = v.svc.ev.ls.d[h] + i * 2
            let k = v.svc.ev.lk.d[at]
            mut p = v.svc.ev.lk.d[at + 1]
            if k == 4 && v.svc.f.ast.d.d[q] == 0 { p = list_copy(v.svc.ev, p) }
            var_push(v.svc.ev, v.svc.f.ast.a.d[q], k, p)
        } else {
            if v.svc.f.ast.c.d[q] == 0 { play_trap(v, n, "arguments", "an argument is missing") ; vars_cut(v.svc.ev, mark) ; return }
            eval(v, v.svc.f.ast.c.d[q])
            let k3 = v.svc.ev.k
            let p3 = v.svc.ev.p
            var_push(v.svc.ev, v.svc.f.ast.a.d[q], k3, p3)
        }
    }
    v.svc.ev.base = mark
    v.svc.ev.depth += 1
    eval(v, dec(v.svc.f.ast, d, R_BODY()))
    v.svc.ev.depth -= 1
    v.svc.ev.base = base
    vars_cut(v.svc.ev, mark)
    // `return` and an error passed on end here
    if v.svc.ev.flow == 3 || v.svc.ev.flow == 5 { v.svc.ev.flow = 0 }
}

fn play_method(mut v: Worker, n: int, name: int, k: int, p: int, h: int) {
    mut m = bytes_new(32)
    put_name(m, v.svc.f.nm, name)
    let args = v.svc.ev.ln.d[h]
    let at = v.svc.ev.ls.d[h]
    if name_eq(m, "len") {
        if k == 4 { give(v, 1, v.svc.ev.ln.d[p]) ; return }
        if k == 3 { give(v, 1, v.svc.ev.tn.d[p]) ; return }
    }
    if k == 4 && name_eq(m, "push") && args == 1 { let vk = v.svc.ev.lk.d[at] ; let vp = v.svc.ev.lk.d[at + 1] ; list_push(v.svc.ev, p, vk, vp) ; give(v, 0, 0) ; return }
    if k == 3 && name_eq(m, "repeat") && args == 1 {
        mut t = bytes_new(64)
        mut o = bytes_new(64)
        get_text(v.svc.ev, p, t)
        for i in irange(0, v.svc.ev.lk.d[at + 1]) { put_slice(o, t.d, 0, t.n) }
        give_text(v, o)
        return
    }
    if name_eq(m, "is_err") { give(v, 2, b2i(k == 6)) ; return }
    play_trap(v, n, "name", "there is no method `")
    put_slice(v.svc.ev.msg, m.d, 0, m.n) ; put(v.svc.ev.msg, 96)
}

// ---- values as text ------------------------------------------------------------------------------------------------------
fn put_value(e: Play, k: int, p: int, quoted: int, mut o: Bytes) {
    if k == 0 { put_str(o, "()") }
    if k == 1 { put_int(o, p) }
    if k == 2 { if p == 1 { put_str(o, "true") } else { put_str(o, "false") } }
    if k == 5 { put_str(o, "None") }
    if k == 3 {
        if quoted == 1 { put(o, 34) }
        get_text(e, p, o)
        if quoted == 1 { put(o, 34) }
    }
    if k == 6 { put_str(o, "Err(") ; get_text(e, p, o) ; put(o, 41) }
    if k == 4 {
        put(o, 91)
        for i in irange(0, e.ln.d[p]) {
            if i > 0 { put_str(o, ", ") }
            let at = e.ls.d[p] + i * 2
            put_value(e, e.lk.d[at], e.lk.d[at + 1], 1, o)
        }
        put(o, 93)
    }
}
fn put_value_type(e: Play, k: int, p: int, mut o: Bytes) {
    if k == 0 { put_str(o, "()") }
    if k == 1 { put_str(o, "int") }
    if k == 2 { put_str(o, "bool") }
    if k == 3 { put_str(o, "str") }
    if k == 5 { put_str(o, "int?") }
    if k == 6 { put_str(o, "Error") }
    if k == 4 {
        put(o, 91)
        if e.ln.d[p] > 0 { put_value_type(e, e.lk.d[e.ls.d[p]], e.lk.d[e.ls.d[p] + 1], o) } else { put_str(o, "int") }
        put(o, 93)
    }
}
fn j_value(e: Play, k: int, p: int, mut o: Bytes) {
    j_sep(o)
    if k == 0 || k == 5 { put_str(o, "null") ; return }
    if k == 1 || k == 2 { put_value(e, k, p, 0, o) ; return }
    if k == 4 {
        put(o, 91)
        for i in irange(0, e.ln.d[p]) { let at = e.ls.d[p] + i * 2 ; j_value(e, e.lk.d[at], e.lk.d[at + 1], o) }
        put(o, 93)
        return
    }
    mut t = bytes_new(64)
    get_text(e, p, t)
    j_quote(o, t.d, 0, t.n)
}
