// The nodes below a node, for walks over the bodies of functions.

fn kid(mut w: Ints, x: int) { if x != 0 { ints_push(w, x) } }
fn kid_list(t: Ast, mut w: Ints, list: int) {
    if list == 0 { return }
    for i in irange(0, list_len(t, list)) { ints_push(w, list_at(t, list, i)) }
}

// Invariants of a loop (their expressions) and the arguments of par
fn kid_loop(t: Ast, mut w: Ints, rec: int) {
    if rec == 0 { return }
    let inv = loop_rec(t, rec, L_INV())
    for i in irange(0, list_len(t, inv)) {
        let c = list_at(t, inv, i)
        if t.k.d[c] == D_CLAUSE() { kid(w, t.c.d[c]) } else { kid(w, c) }
    }
    kid_list(t, w, loop_rec(t, rec, L_ARGS()))
}

fn kid_one(k: int) -> bool {
    return k == N_ARG() || k == N_FIELD() || k == N_TUPAT() || k == N_INST() || k == N_MUT() || k == N_TRY() || k == N_FROMEND() || k == N_DO() || k == N_RETURN() ||
           k == N_DEFER() || k == N_SPAWN() || k == N_ATTEMPT() || k == N_REGION() || k == N_OLD() || k == N_CPAR() || k == P_LIT()
}

// Appends the expressions, statements and patterns directly below n to w, in the order in which they are evaluated
fn kids(t: Ast, mut w: Ints, n: int) {
    let k = t.k.d[n]
    let a = t.a.d[n]
    let b = t.b.d[n]
    let c = t.c.d[n]
    let d = t.d.d[n]
    if kid_one(k) { kid(w, a) ; return }
    if k == N_CALL() || k == N_INDEX() { kid(w, a) ; kid_list(t, w, b) ; return }
    if k == N_BIN() { kid(w, b) ; kid(w, c) ; return }
    if k == N_BLOCK() { kid_list(t, w, a) ; kid(w, b) ; return }
    if k == N_LET() { kid(w, c) ; kid(w, d) ; kid(w, a) ; return }
    if k == N_IF() || k == N_CONST_IF() || k == N_ARM() { kid(w, a) ; kid(w, b) ; kid(w, c) ; return }
    if k == N_ASSIGN() { kid(w, a) ; kid(w, c) ; return }
    if k == N_WHILE() { kid(w, a) ; kid_loop(t, w, b) ; kid(w, c) ; return }
    if k == N_FOR() { kid(w, b) ; kid_loop(t, w, d) ; kid(w, a) ; kid(w, c) ; return }
    if k == N_LOOP() { kid_loop(t, w, b) ; kid(w, a) ; return }
    if k == N_UN() || k == N_BREAK() || k == P_BIND() { kid(w, b) ; return }
    if k == N_LETCOND() { kid(w, b) ; kid(w, a) ; return }
    if k == N_IS() || k == N_PAIR() || k == N_REPEAT() || k == N_RANGE() || k == N_ASSERT() || k == P_RANGE() { kid(w, a) ; kid(w, b) ; return }
    if k == N_MATCH() { kid(w, a) ; kid_list(t, w, b) ; return }
    if k == N_SCOPE() { kid_list(t, w, b) ; kid(w, a) ; return }
    if k == N_CLOSURE() { kid_list(t, w, a) ; kid(w, c) ; return }
    if k == N_ARRAY() || k == N_TUPLE() || k == N_FSTR() || k == N_MAP() || k == P_TUPLE() || k == P_OR() { kid_list(t, w, a) ; return }
    if k == N_CHAIN() {
        mut i = 0
        while i < list_len(t, a) { kid(w, list_at(t, a, i)) ; i += 2 }
        return
    }
    if k == N_FMT() {
        kid(w, a)
        if b != 0 { kid(w, t.pool.d[b + F_WIDTH()]) ; kid(w, t.pool.d[b + F_PREC()]) }
        return
    }
    if k == P_CTOR() { kid_list(t, w, b) ; return }
    if k == P_RUN() { kid_list(t, w, a) ; kid_list(t, w, b) ; return }
    if k == N_TLET() || k == N_REDUCE() { kid_list(t, w, b) ; kid(w, c) ; return }
    if k == N_QUANT() { kid(w, c) ; kid(w, d) }
}
