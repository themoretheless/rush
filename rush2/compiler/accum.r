// What a loop adds up (spec 6.1, docs/lanes.md section 1): which numbers are accumulators of a `for`, `while` or `loop`, and
// whether their values are added in the order of the rounds or in lanes. The checker (par loops), the prover (one goal for the
// total) and the lowering ask the same function, so all of them mean the same thing. It reads the tree after the checker.

// A row for each accumulator
fn AC_LOCAL() -> int { return 0 }     // variable, number in f.lo
fn AC_PLACE() -> int { return 1 }     // node of the place at its first change: N_NAME, or fields of one
fn AC_OP() -> int { return 2 }        // OP_ADD (also -=), OP_MUL, OP_AND, OP_OR, OP_XOR, OPA_*
fn AC_ORDER() -> int { return 3 }     // floats: 0 = added in lanes, 1 = in the order of the rounds (chain), 2 = no accumulator: every change happens where it stands.
                                      // Integers: OP_ADD gives the exact total in all three cases, OP_MUL goes in order
fn AC_ONE() -> int { return 4 }       // the only statement that changes it, when it stands outside of inner loops; otherwise 0. OPA_GT to OPA_WITH: the N_IF, wherever it stands
fn AC_SIZE() -> int { return 5 }
fn OPA_MIN() -> int { return 64 }
fn OPA_MAX() -> int { return 65 }
fn OPA_GT() -> int { return 66 }      // if e > v { v = e }
fn OPA_GE() -> int { return 67 }
fn OPA_LT() -> int { return 68 }
fn OPA_LE() -> int { return 69 }
fn OPA_WITH() -> int { return 70 }    // set in the same block as the greatest (at = i): behind its row, with the same AC_ONE. The caller asks whether its type is plain

struct Accum { rows: Ints, uses: Ints, w: Ints,
               inside: Ints,                                 // variables that the loop and everything inside of it introduce
               pairs: Ints, dead: Ints }                     // places and values of a block; N_IF whose group is none

fn accum_new() -> Accum {
    return Accum { rows: ints_new(16), uses: ints_new(64), w: ints_new(64), inside: ints_new(16), pairs: ints_new(16), dead: ints_new(4) }
}

// ---- places ----------------------------------------------------------------------------------------------------------
fn is_step(k: int) -> bool { return k == N_FIELD() || k == N_TUPAT() }

// The variable of a place made of fields only, plus 1; 0 = something else
fn place_root(t: Ast, n: int) -> int {
    mut x = n
    while is_step(t.k.d[x]) {
        if rk(t.rf.d[x]) != RK_FIELD() { return 0 }
        x = t.a.d[x]
    }
    if t.k.d[x] == N_NAME() && rk(t.rf.d[x]) == RK_LOCAL() { return rnum(t.rf.d[x]) + 1 }
    return 0
}

fn place_depth(t: Ast, n: int) -> int {
    mut x = n
    mut d = 0
    while is_step(t.k.d[x]) { x = t.a.d[x] ; d += 1 }
    return d
}

// Two places made of fields overlap: they are equal or one contains the other
fn place_meet(t: Ast, p: int, q: int) -> bool {
    if place_root(t, p) != place_root(t, q) { return false }
    mut x = p
    mut y = q
    mut d = place_depth(t, p) - place_depth(t, q)
    while d > 0 { x = t.a.d[x] ; d -= 1 }
    while d < 0 { y = t.a.d[y] ; d += 1 }
    while is_step(t.k.d[x]) {
        if t.rf.d[x] != t.rf.d[y] { return false }
        x = t.a.d[x]
        y = t.a.d[y]
    }
    return true
}

fn place_same(t: Ast, p: int, q: int) -> bool { return place_depth(t, p) == place_depth(t, q) && place_meet(t, p, q) }

// ---- does something leave the loop before its end? --------------------------------------------------------------------------
fn stays_inside(k: int) -> bool { return k == N_CLOSURE() || k == N_SPAWN() || k == N_ATTEMPT() }

// labels: names of the loop that is looked at and of the loops inside of it around n, 0 for one without a name
fn leaves(t: Ast, mut w: Ints, mut labels: Ints, n: int) -> bool {
    let k = t.k.d[n]
    if k == N_RETURN() || k == N_TRY() { return true }
    if k == N_BREAK() || k == N_CONTINUE() {
        let name = t.a.d[n]
        if name == 0 {
            if k == N_BREAK() && labels.n == 1 { return true }
        } else {
            mut found = false
            for i in irange(b2i(k == N_BREAK()), labels.n) { if labels.d[i] == name { found = true } }
            if !found { return true }
        }
    }
    if stays_inside(k) { return false }
    let mark = labels.n
    if k == N_FOR() { ints_push(labels, loop_rec(t, t.d.d[n], L_LABEL())) }
    if k == N_WHILE() || k == N_LOOP() { ints_push(labels, loop_rec(t, t.b.d[n], L_LABEL())) }
    let from = w.n
    kids(t, w, n)
    let to = w.n
    mut out = false
    for i in irange(from, to) { if !out { out = leaves(t, w, labels, w.d[i]) } }
    w.n = from
    labels.n = mark
    return out
}

// ---- changes and uses ---------------------------------------------------------------------------------------------------
fn ac_group(op: int) -> int {
    if op == OP_SUB() { return OP_ADD() }
    if op == OP_ADD() || op == OP_MUL() || op == OP_AND() || op == OP_OR() || op == OP_XOR() { return op }
    return 0
}

// deep: 0 = in the rounds themselves, 1 = in a loop inside, 2 = in a closure or task
fn ac_change(t: Ast, mut a: Accum, place: int, op: int, n: int, deep: int) {
    mut r = 0
    while r < a.rows.n {
        if place_same(t, a.rows.d[r + AC_PLACE()], place) {
            a.rows.d[r + AC_ONE()] = 0
            if a.rows.d[r + AC_OP()] != op { ints_push(a.uses, place) }
            return
        }
        r += AC_SIZE()
    }
    ints_push(a.rows, place_root(t, place) - 1)
    ints_push(a.rows, place)
    ints_push(a.rows, op)
    ints_push(a.rows, 0)
    if deep == 0 { ints_push(a.rows, n) } else { ints_push(a.rows, 0) }
}

// The declared name of the function that is called, also when one of its other names was written
fn called(f: Front, n: int) -> int {
    let ref = f.ast.rf.d[n]
    if rk(ref) == RK_METHOD() || rk(ref) == RK_DECL() { return f.de.name.d[rnum(ref)] }
    return 0
}

// The other operand of v = v.min(e), v = min(v, e), v = min(e, v); 0 = no such form
fn ac_extreme(f: Front, place: int, value: int) -> int {
    let t = f.ast
    if t.k.d[value] != N_CALL() || t.cv.d[value] != 0 { return 0 }
    let name = called(f, value)
    if name != NM_MIN() && name != NM_MAX() { return 0 }
    let callee = t.a.d[value]
    let args = t.b.d[value]
    let n = list_len(t, args)
    if t.k.d[callee] == N_FIELD() && rk(t.rf.d[value]) == RK_METHOD() {
        if n != 1 || place_root(t, t.a.d[callee]) == 0 { return 0 }
        if place_same(t, place, t.a.d[callee]) { return t.a.d[list_at(t, args, 0)] }
        return 0
    }
    if t.k.d[callee] != N_NAME() || n != 2 { return 0 }
    let x = t.a.d[list_at(t, args, 0)]
    let y = t.a.d[list_at(t, args, 1)]
    if place_root(t, x) != 0 && place_same(t, place, x) { return y }
    if place_root(t, y) != 0 && place_same(t, place, y) { return x }
    return 0
}

// ---- the greatest and what goes with it ---------------------------------------------------------------------------------------
fn ac_plain_number(f: Front, n: int) -> bool {
    let ty = f.ast.ty.d[n]
    return is_int_ty(ty) || ty == TY_F32() || ty == TY_F64()
}

// A function of the library whose arguments are numbers gives the same number when it is called again
fn ac_pure(f: Front, n: int) -> bool {
    let ref = f.ast.rf.d[n]
    if rk(ref) != RK_METHOD() && rk(ref) != RK_DECL() { return false }
    if f.ix.mpkg.d[f.de.mod.d[rnum(ref)]] != 1 { return false }
    let args = f.ast.b.d[n]
    for i in irange(0, list_len(f.ast, args)) { if !ac_plain_number(f, f.ast.a.d[list_at(f.ast, args, i)]) { return false } }
    if rk(ref) == RK_METHOD() { return ac_plain_number(f, f.ast.a.d[f.ast.a.d[n]]) }
    return list_len(f.ast, args) > 0
}

// The same expression without effects: names, fields, elements, constants, arithmetic, functions of the library on numbers
fn ac_same(f: Front, x: int, y: int) -> bool {
    if x == 0 || y == 0 { return x == y }
    let k = f.ast.k.d[x]
    if k != f.ast.k.d[y] || f.ast.cv.d[x] != f.ast.cv.d[y] || f.ast.rf.d[x] != f.ast.rf.d[y] { return false }
    if k == N_NAME() { return f.ast.a.d[x] == f.ast.a.d[y] }
    if k == N_INT() || k == N_FLOAT() || k == N_CHAR() || k == N_BOOL() { return f.ast.a.d[x] == f.ast.a.d[y] && f.ast.b.d[x] == f.ast.b.d[y] }
    if k == N_FIELD() || k == N_TUPAT() || k == N_ARG() { return f.ast.b.d[x] == f.ast.b.d[y] && ac_same(f, f.ast.a.d[x], f.ast.a.d[y]) }
    if k == N_CALL() { return ac_pure(f, x) && ac_same(f, f.ast.a.d[x], f.ast.a.d[y]) && ac_same_list(f, f.ast.b.d[x], f.ast.b.d[y]) }
    if rk(f.ast.rf.d[x]) == RK_METHOD() { return false }
    if k == N_UN() { return f.ast.a.d[x] == f.ast.a.d[y] && ac_same(f, f.ast.b.d[x], f.ast.b.d[y]) }
    if k == N_BIN() { return f.ast.a.d[x] == f.ast.a.d[y] && ac_same(f, f.ast.b.d[x], f.ast.b.d[y]) && ac_same(f, f.ast.c.d[x], f.ast.c.d[y]) }
    if k == N_INDEX() { return ac_same(f, f.ast.a.d[x], f.ast.a.d[y]) && ac_same_list(f, f.ast.b.d[x], f.ast.b.d[y]) }
    return false
}

fn ac_same_list(f: Front, x: int, y: int) -> bool {
    if list_len(f.ast, x) != list_len(f.ast, y) { return false }
    for i in irange(0, list_len(f.ast, x)) { if !ac_same(f, list_at(f.ast, x, i), list_at(f.ast, y, i)) { return false } }
    return true
}

// place = value, also (p, q) = (v, w), goes into `out` as pairs
fn ac_pair(t: Ast, mut out: Ints, place: int, value: int) -> bool {
    if t.k.d[place] == N_TUPLE() && t.k.d[value] == N_TUPLE() {
        let p = t.a.d[place]
        let v = t.a.d[value]
        if list_len(t, p) != list_len(t, v) { return false }
        for i in irange(0, list_len(t, p)) { if !ac_pair(t, out, list_at(t, p, i), list_at(t, v, i)) { return false } }
        return true
    }
    if place_root(t, place) == 0 { return false }
    ints_push(out, place)
    ints_push(out, value)
    return true
}

// The pairs of a block that does nothing but set places
fn ac_block(t: Ast, mut out: Ints, block: int) -> bool {
    out.n = 0
    if t.k.d[block] != N_BLOCK() || t.b.d[block] != 0 { return false }
    let list = t.a.d[block]
    for i in irange(0, list_len(t, list)) {
        let s = list_at(t, list, i)
        if t.k.d[s] != N_ASSIGN() || t.b.d[s] != 0 { return false }
        if !ac_pair(t, out, t.a.d[s], t.c.d[s]) { return false }
    }
    return out.n > 0
}

// The pair that sets v to e, or -1
fn ac_head(f: Front, a: Accum, e: int, v: int) -> int {
    if place_root(f.ast, v) == 0 || f.ast.cv.d[v] != 0 { return 0 - 1 }
    mut i = 0
    while i < a.pairs.n {
        if place_same(f.ast, a.pairs.d[i], v) && ac_same(f, e, a.pairs.d[i + 1]) { return i }
        i += 2
    }
    return 0 - 1
}

fn ac_row(t: Ast, mut a: Accum, place: int, op: int, n: int) {
    ints_push(a.rows, place_root(t, place) - 1)
    ints_push(a.rows, place)
    ints_push(a.rows, op)
    ints_push(a.rows, 0)
    ints_push(a.rows, n)
}

// if e > v { v = e ; at = i }: v keeps the greatest value, the others go with it. Also (v, at) = (e, i), and v < e
fn ac_best(f: Front, mut a: Accum, n: int) -> bool {
    let c = f.ast.a.d[n]
    if f.ast.c.d[n] != 0 || f.ast.k.d[c] != N_BIN() || ac_own(f, c) { return false }
    let op = f.ast.a.d[c]
    if op != OP_LT() && op != OP_LE() && op != OP_GT() && op != OP_GE() { return false }
    if !ac_block(f.ast, a.pairs, f.ast.b.d[n]) { return false }
    mut e = f.ast.b.d[c]
    mut head = ac_head(f, a, e, f.ast.c.d[c])
    mut kind = OPA_GT()
    if op == OP_GE() { kind = OPA_GE() }
    if op == OP_LT() { kind = OPA_LT() }
    if op == OP_LE() { kind = OPA_LE() }
    if head < 0 {
        e = f.ast.c.d[c]
        head = ac_head(f, a, e, f.ast.b.d[c])
        if head < 0 { return false }
        kind = OPA_LT()
        if op == OP_GE() { kind = OPA_LE() }
        if op == OP_LT() { kind = OPA_GT() }
        if op == OP_LE() { kind = OPA_GE() }
    }
    ac_row(f.ast, a, a.pairs.d[head], kind, n)
    mut i = 0
    while i < a.pairs.n {
        if i != head { ac_row(f.ast, a, a.pairs.d[i], OPA_WITH(), n) }
        i += 2
    }
    // What the condition and the other values read is used
    let from = a.w.n
    ints_push(a.w, e)
    i = 1
    while i < a.pairs.n { if i != head + 1 { ints_push(a.w, a.pairs.d[i]) } ; i += 2 }
    let to = a.w.n
    for j in irange(from, to) { ac_walk(f, a, a.w.d[j], 2) }
    a.w.n = from
    return true
}

// ---- names that are introduced --------------------------------------------------------------------------------------------
fn bound_here(t: Ast, n: int, mut out: Ints) {
    let k = t.k.d[n]
    if (k == P_BIND() || k == P_RUN() || k == N_QUANT()) && rk(t.rf.d[n]) == RK_LOCAL() { ints_push(out, rnum(t.rf.d[n])) }
    if k == N_REDUCE() || k == N_TLET() {
        let list = t.b.d[n]
        for i in irange(0, list_len(t, list)) {
            let g = list_at(t, list, i)
            if rk(t.rf.d[g]) == RK_LOCAL() { ints_push(out, rnum(t.rf.d[g])) }
        }
    }
}

fn bound_below(t: Ast, mut w: Ints, n: int, mut out: Ints) {
    bound_here(t, n, out)
    let from = w.n
    kids(t, w, n)
    let to = w.n
    for i in irange(from, to) { bound_below(t, w, w.d[i], out) }
    w.n = from
}

// The operator of n is a function of its type. In generic code it is one of a trait, and the type may turn out to be a number: ac_holds
fn ac_own(f: Front, n: int) -> bool {
    let ref = f.ast.rf.d[n]
    if rk(ref) != RK_METHOD() { return false }
    let own = f.de.own.d[rnum(ref)]
    return own == 0 || f.de.kind.d[own] != D_TRAIT()
}

fn ac_walk(f: Front, mut a: Accum, n: int, deep: int) {
    let k = f.ast.k.d[n]
    if k <= N_UNIT() { return }
    bound_here(f.ast, n, a.inside)
    if k == N_IF() && deep < 2 { if ac_best(f, a, n) { return } }
    if k == N_ASSIGN() && deep < 2 && !ac_own(f, n) {
        let place = f.ast.a.d[n]
        let op = ac_group(f.ast.b.d[n])
        if place_root(f.ast, place) != 0 {
            if op != 0 {
                ac_change(f.ast, a, place, op, n, deep)
                ac_walk(f, a, f.ast.c.d[n], deep)
                return
            }
            if f.ast.b.d[n] == 0 {
                let e = ac_extreme(f, place, f.ast.c.d[n])
                if e != 0 {
                    if called(f, f.ast.c.d[n]) == NM_MIN() { ac_change(f.ast, a, place, OPA_MIN(), n, deep) } else { ac_change(f.ast, a, place, OPA_MAX(), n, deep) }
                    ac_walk(f, a, e, deep)
                    return
                }
            }
        }
    }
    if place_root(f.ast, n) != 0 { ints_push(a.uses, n) ; return }
    mut below = deep
    if deep == 0 && (k == N_FOR() || k == N_WHILE() || k == N_LOOP()) { below = 1 }
    if stays_inside(k) { below = 2 }
    let from = a.w.n
    kids(f.ast, a.w, n)
    let to = a.w.n
    for i in irange(from, to) { ac_walk(f, a, a.w.d[i], below) }
    a.w.n = from
}

// ---- in order or in lanes --------------------------------------------------------------------------------------------------
fn bound_local(t: Ast, p: int) -> int {
    if p != 0 && t.k.d[p] == P_BIND() && rk(t.rf.d[p]) == RK_LOCAL() { return rnum(t.rf.d[p]) + 1 }
    return 0
}

// The variable of the loop that counts, of several the last one, plus 1; 0 = none
fn counting_var(f: Front, lp: int) -> int {
    let t = f.ast
    let p = t.a.d[lp]
    mut x = t.b.d[lp]
    mut more = true
    while more {
        more = false
        if t.k.d[x] == N_CALL() && t.k.d[t.a.d[x]] == N_FIELD() {
            let name = called(f, x)
            if name == NM_REV() || name == NM_STEP() || name == NM_SKIP() || name == NM_TAKE() {
                x = t.a.d[t.a.d[x]]
                more = true
            }
            if name == NM_ENUMERATE() {
                if t.k.d[p] == P_TUPLE() && list_len(t, t.a.d[p]) == 2 { return bound_local(t, list_at(t, t.a.d[p], 0)) }
                return 0
            }
        }
    }
    if t.k.d[x] == N_RANGE() { return bound_local(t, p) }
    if t.k.d[x] == N_TUPLE() && t.k.d[p] == P_TUPLE() {
        let n = list_len(t, t.a.d[p])
        if n > 0 { return bound_local(t, list_at(t, t.a.d[p], n - 1)) }
    }
    return 0
}

fn is_var(t: Ast, n: int, v: int) -> bool { return t.k.d[n] == N_NAME() && rk(t.rf.d[n]) == RK_LOCAL() && rnum(t.rf.d[n]) + 1 == v }

// v stands in the index e itself, not in brackets or calls inside of it
fn stands_in(t: Ast, e: int, v: int) -> bool {
    if e == 0 { return false }
    let k = t.k.d[e]
    if k == N_BIN() { return stands_in(t, t.b.d[e], v) || stands_in(t, t.c.d[e], v) }
    if k == N_UN() { return stands_in(t, t.b.d[e], v) }
    if k == N_RANGE() { return stands_in(t, t.a.d[e], v) || stands_in(t, t.b.d[e], v) }
    if k == N_FROMEND() { return stands_in(t, t.a.d[e], v) }
    return is_var(t, e, v)
}

fn stands_in_list(t: Ast, list: int, v: int) -> bool {
    for i in irange(0, list_len(t, list)) { if stands_in(t, list_at(t, list, i), v) { return true } }
    return false
}

// Variable u runs through the values of something around the loop: of a `for` or a closure (the parser marks their
// patterns), or it is an index of a definition
fn runs_around(f: Front, inside: Ints, u: int) -> bool {
    for i in irange(0, inside.n) { if inside.d[i] == u { return false } }
    let p = f.lo.node.d[u]
    return f.ast.k.d[p] == N_ARG() || (f.ast.k.d[p] == P_BIND() && f.ast.d.d[p] == 1)
}

fn multiplies(t: Ast, e: int) -> bool {
    let op = t.a.d[e]
    return t.k.d[e] == N_BIN() && (op == OP_MUL() || op == OP_WMUL() || op == OP_SHL())
}

// A variable from around the loop stands in the index e itself; v > 0: outside of the products that contain v
fn around_in(f: Front, inside: Ints, e: int, v: int) -> bool {
    if e == 0 { return false }
    let k = f.ast.k.d[e]
    if v > 0 && multiplies(f.ast, e) && stands_in(f.ast, e, v) { return false }
    if k == N_BIN() { return around_in(f, inside, f.ast.b.d[e], v) || around_in(f, inside, f.ast.c.d[e], v) }
    if k == N_UN() { return around_in(f, inside, f.ast.b.d[e], v) }
    if k == N_RANGE() { return around_in(f, inside, f.ast.a.d[e], v) || around_in(f, inside, f.ast.b.d[e], v) }
    if k == N_FROMEND() { return around_in(f, inside, f.ast.a.d[e], v) }
    return k == N_NAME() && rk(f.ast.rf.d[e]) == RK_LOCAL() && runs_around(f, inside, rnum(f.ast.rf.d[e]))
}

// v is multiplied in the index e
fn scaled(t: Ast, e: int, v: int) -> bool {
    if e == 0 { return false }
    let k = t.k.d[e]
    if multiplies(t, e) && stands_in(t, e, v) { return true }
    if k == N_BIN() { return scaled(t, t.b.d[e], v) || scaled(t, t.c.d[e], v) }
    if k == N_UN() { return scaled(t, t.b.d[e], v) }
    if k == N_RANGE() { return scaled(t, t.a.d[e], v) || scaled(t, t.b.d[e], v) }
    if k == N_FROMEND() { return scaled(t, t.a.d[e], v) }
    return false
}

// Somewhere below n the variable v walks across rows once for each value of a variable from around the loop: that one stands
// behind v, in the same bracket or a later one of the same path, or is added to a product with v
fn across_rows(f: Front, inside: Ints, mut w: Ints, n: int, v: int) -> bool {
    let k = f.ast.k.d[n]
    if k == N_INDEX() {
        mut seen = false
        mut x = f.ast.a.d[n]
        while is_step(f.ast.k.d[x]) || f.ast.k.d[x] == N_INDEX() {
            if f.ast.k.d[x] == N_INDEX() { if stands_in_list(f.ast, f.ast.b.d[x], v) { seen = true } }
            x = f.ast.a.d[x]
        }
        let list = f.ast.b.d[n]
        for i in irange(0, list_len(f.ast, list)) {
            let e = list_at(f.ast, list, i)
            if seen && around_in(f, inside, e, 0) { return true }
            if stands_in(f.ast, e, v) { seen = true }
            if scaled(f.ast, e, v) && around_in(f, inside, e, v) { return true }
        }
    }
    let from = w.n
    kids(f.ast, w, n)
    let to = w.n
    mut out = false
    for i in irange(from, to) { if !out { out = across_rows(f, inside, w, w.d[i], v) } }
    w.n = from
    return out
}

// ---- the questions ------------------------------------------------------------------------------------------------------------
// Fills a.rows with the accumulators of an N_FOR, N_WHILE or N_LOOP; the number of rows is the result. A row is only an
// accumulator when its type is right: ac_holds, for generic code after the parameters are replaced
fn accum_scan(f: Front, mut a: Accum, lp: int) -> int {
    a.rows.n = 0
    a.uses.n = 0
    a.inside.n = 0
    a.dead.n = 0
    let k = f.ast.k.d[lp]
    mut rec = f.ast.b.d[lp]
    mut body = f.ast.c.d[lp]
    if k == N_FOR() { rec = f.ast.d.d[lp] }
    if k == N_LOOP() { body = f.ast.a.d[lp] }
    mut order = 2
    if k == N_FOR() && loop_rec(f.ast, rec, L_PAR()) != L_STRICT() {
        ints_push(a.inside, loop_rec(f.ast, rec, L_LABEL()))
        if !leaves(f.ast, a.w, a.inside, body) { order = 0 }
        a.inside.n = 0
    }
    // The names of the loop itself, the condition, invariants: reading there is a use
    let from = a.w.n
    if k != N_LOOP() { ints_push(a.w, f.ast.a.d[lp]) }
    kid_loop(f.ast, a.w, rec)
    let to = a.w.n
    for i in irange(from, to) { ac_walk(f, a, a.w.d[i], 2) }
    a.w.n = from
    ac_walk(f, a, body, 0)
    if order == 0 {
        let ref = f.ast.rf.d[lp]
        let v = counting_var(f, lp)
        if rk(ref) == RK_DECL() && f.lang.d[LANG_ITER()] == rnum(ref) { order = 1 }
        if v != 0 { if across_rows(f, a.inside, a.w, body, v) { order = 1 } }
    }
    // Rows whose place is used in another way disappear, and with one of a group the whole group
    a.pairs.n = 0
    mut r = 0
    while r < a.rows.n {
        let good = ac_alone(f.ast, a, r)
        ints_push(a.pairs, b2i(good))
        if !good && a.rows.d[r + AC_OP()] >= OPA_GT() { ints_push(a.dead, a.rows.d[r + AC_ONE()]) }
        r += AC_SIZE()
    }
    mut out = 0
    r = 0
    while r < a.rows.n {
        mut good = a.pairs.d[r / AC_SIZE()] == 1
        if a.rows.d[r + AC_OP()] >= OPA_GT() {
            for i in irange(0, a.dead.n) { if a.dead.d[i] == a.rows.d[r + AC_ONE()] { good = false } }
        }
        if good {
            a.rows.d[r + AC_ORDER()] = order
            for i in irange(0, AC_SIZE()) { a.rows.d[out + i] = a.rows.d[r + i] }
            out += AC_SIZE()
        }
        r += AC_SIZE()
    }
    a.rows.n = out
    return out / AC_SIZE()
}

// Row r names a variable from outside of the loop whose place is only changed, and only in this way
fn ac_alone(t: Ast, a: Accum, r: int) -> bool {
    for i in irange(0, a.inside.n) { if a.inside.d[i] == a.rows.d[r] { return false } }
    let place = a.rows.d[r + AC_PLACE()]
    for i in irange(0, a.uses.n) { if place_meet(t, place, a.uses.d[i]) { return false } }
    mut q = 0
    while q < a.rows.n {
        if q != r { if place_meet(t, place, a.rows.d[q + AC_PLACE()]) { return false } }
        q += AC_SIZE()
    }
    return true
}

// Is row r an accumulator when its place has type ty? f16 and bf16 are only storage; for OPA_WITH ask whether the type is plain
fn ac_holds(a: Accum, r: int, ty: int) -> bool {
    let op = a.rows.d[r + AC_OP()]
    if op == OP_AND() || op == OP_OR() || op == OP_XOR() { return ty == TY_BOOL() || is_int_ty(ty) }
    if is_int_ty(ty) { return true }
    if ty != TY_F32() && ty != TY_F64() { return false }
    return a.rows.d[r + AC_ORDER()] != 2 || (op != OP_ADD() && op != OP_MUL())
}

// ---- sum[k](e) ----------------------------------------------------------------------------------------------------------------
// The variables from around the sum in the brackets below n; the result tells whether v stands in one of them
fn index_vars(f: Front, inside: Ints, mut w: Ints, n: int, v: int, mut out: Ints) -> bool {
    mut seen = false
    if f.ast.k.d[n] == N_INDEX() {
        let list = f.ast.b.d[n]
        for i in irange(0, list_len(f.ast, list)) {
            let e = list_at(f.ast, list, i)
            if stands_in(f.ast, e, v) { seen = true }
            vars_in(f, inside, e, out)
        }
    }
    let from = w.n
    kids(f.ast, w, n)
    let to = w.n
    for i in irange(from, to) { if index_vars(f, inside, w, w.d[i], v, out) { seen = true } }
    w.n = from
    return seen
}

fn vars_in(f: Front, inside: Ints, e: int, mut out: Ints) {
    if e == 0 { return }
    let k = f.ast.k.d[e]
    if k == N_BIN() { vars_in(f, inside, f.ast.b.d[e], out) ; vars_in(f, inside, f.ast.c.d[e], out) ; return }
    if k == N_UN() { vars_in(f, inside, f.ast.b.d[e], out) ; return }
    if k == N_RANGE() { vars_in(f, inside, f.ast.a.d[e], out) ; vars_in(f, inside, f.ast.b.d[e], out) ; return }
    if k == N_NAME() && rk(f.ast.rf.d[e]) == RK_LOCAL() { if runs_around(f, inside, rnum(f.ast.rf.d[e])) { ints_push(out, rnum(f.ast.rf.d[e])) } }
}

fn has_other(x: Ints, y: Ints) -> bool {
    for i in irange(0, x.n) {
        mut found = false
        for j in irange(0, y.n) { if y.d[j] == x.d[i] { found = true } }
        if !found { return true }
    }
    return false
}

// The factors of a product, from left to right
fn factors(t: Ast, e: int, mut out: Ints) {
    if t.k.d[e] == N_BIN() && t.a.d[e] == OP_MUL() {
        factors(t, t.b.d[e], out)
        factors(t, t.c.d[e], out)
        return
    }
    ints_push(out, e)
}

// Is the sum of an N_REDUCE a chain? It is the loop of accum_scan, and a product of matrices is always one: two of its
// factors have k in a bracket and each has a variable from around the sum that the other one has not
fn reduce_order(f: Front, mut a: Accum, n: int) -> bool {
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    if count == 0 { return false }
    let v = rnum(f.ast.rf.d[list_at(f.ast, list, count - 1)]) + 1
    let e = f.ast.c.d[n]
    a.inside.n = 0
    bound_below(f.ast, a.w, n, a.inside)
    if across_rows(f, a.inside, a.w, e, v) { return true }
    a.pairs.n = 0
    factors(f.ast, e, a.pairs)
    for i in irange(0, a.pairs.n) {
        a.rows.n = 0
        if !index_vars(f, a.inside, a.w, a.pairs.d[i], v, a.rows) { continue }
        for j in irange(i + 1, a.pairs.n) {
            a.uses.n = 0
            if index_vars(f, a.inside, a.w, a.pairs.d[j], v, a.uses) && has_other(a.rows, a.uses) && has_other(a.uses, a.rows) { return true }
        }
    }
    return false
}

// ---- the sum of floats in an invariant (6.1) ---------------------------------------------------------------------------------------------
// Added in lanes it has no value between two rounds, so a clause that reads it says nothing. `strict for` adds in the order of the rounds
fn sums_check(mut f: Front) {
    if f.lang.d[LANG_ITER()] == 0 { return }
    mut a = accum_new()
    let last = f.ast.k.n
    for lp in irange(1, last) {
        if f.ast.k.d[lp] != N_FOR() { continue }
        let rec = f.ast.d.d[lp]
        let clauses = loop_rec(f.ast, rec, L_INV())
        if list_len(f.ast, clauses) == 0 || loop_rec(f.ast, rec, L_PAR()) != 0 { continue }
        // What the loop adds up without its clauses
        f.ast.pool.d[rec + L_INV()] = 0
        let n = accum_scan(f, a, lp)
        f.ast.pool.d[rec + L_INV()] = clauses
        for r in irange(0, n) { sum_in_clause(f, a, lp, clauses, r * AC_SIZE()) }
    }
}
fn sum_in_clause(mut f: Front, mut a: Accum, lp: int, clauses: int, r: int) {
    let op = a.rows.d[r + AC_OP()]
    let place = a.rows.d[r + AC_PLACE()]
    let ty = ty_head(f.ty, f.ast.ty.d[place])
    if a.rows.d[r + AC_ORDER()] != 0 || !is_float_ty(ty) || (op != OP_ADD() && op != OP_MUL()) { return }
    let from = a.w.n
    for i in irange(0, list_len(f.ast, clauses)) {
        let c = list_at(f.ast, clauses, i)
        ints_push(a.w, if f.ast.k.d[c] == D_CLAUSE() { f.ast.c.d[c] } else { c })
    }
    mut hit = 0
    while a.w.n > from {
        let x = ints_pop(a.w)
        if place_root(f.ast, x) != 0 { if place_meet(f.ast, x, place) { hit = x } }
        if !is_step(f.ast.k.d[x]) { kids(f.ast, a.w, x) }
    }
    if hit == 0 { return }
    let d = err_at(f, 614, hit)
    tell_node(f, hit)
    say(f, " is a sum of floats that is added in several lanes at once, so it has no value between two rounds; `strict for` adds in the order of the rounds")
    why_node(f, d, place)
    say(f, "added here")
    // The word `for`, behind a label if there is one
    mut at = f.ast.at.d[lp]
    let to = f.ast.at.d[f.ast.a.d[lp]]
    while at < to && !(f.src.text.d[at] == 102 && f.src.text.d[at + 1] == 111 && f.src.text.d[at + 2] == 114 && f.src.text.d[at + 3] <= 32) { at += 1 }
    if at < to { fix(f, d, at, at, 0) ; say(f, "strict ") }
}
