// accumtest FILE: which numbers each loop adds up, and how. Names are bound here in a simple way: the last declaration
// with the same name in front of the use; other names are constants. Every value is an f64, every function belongs to the
// library except `noisy`
fn LANG_ITER() -> int { return 39 }

fn local(mut f: Front, name: int, n: int) {
    ints_push(f.lo.name, name)
    ints_push(f.lo.node, n)
    ints_push(f.lo.kind, 0)
}

fn is_method(f: Front, n: int, name: str) -> bool {
    if f.ast.k.d[n] != N_CALL() { return false }
    let c = f.ast.a.d[n]
    return f.ast.k.d[c] == N_FIELD() && name_is(f.nm, f.ast.b.d[c], name)
}

// The declaration of the function with this name
fn function(mut f: Front, name: int) -> int {
    for d in irange(1, f.de.name.n) { if f.de.name.d[d] == name && f.de.kind.d[d] == D_FN() { return d } }
    let d = decl_new(f.de, D_FN(), 0, 0, name, 0)
    if name_is(f.nm, name, "noisy") { f.de.mod.d[d] = 1 }
    return d
}

fn bind(mut f: Front, constant: int, iter: int) {
    let count = f.ast.k.n
    mut names = ints_new(64)
    mut from = ints_new(64)
    for n in irange(1, count) {
        let k = f.ast.k.d[n]
        if k == P_BIND() || k == D_PARAM() {
            f.ast.rf.d[n] = RK_LOCAL() + 16 * names.n
            ints_push(names, f.ast.a.d[n])
            ints_push(from, f.ast.at.d[n])
            local(f, f.ast.a.d[n], n)
        }
        f.ast.ty.d[n] = TY_F64()
    }
    for n in irange(1, count) {
        let k = f.ast.k.d[n]
        if k == N_NAME() {
            mut best = 0 - 1
            for i in irange(0, names.n) {
                if names.d[i] == f.ast.a.d[n] && from.d[i] <= f.ast.at.d[n] { if best < 0 || from.d[i] > from.d[best] { best = i } }
            }
            if best >= 0 { f.ast.rf.d[n] = RK_LOCAL() + 16 * best } else { f.ast.rf.d[n] = RK_DECL() + 16 * constant }
        }
        if k == N_FIELD() { f.ast.rf.d[n] = RK_FIELD() + 16 * f.ast.b.d[n] }
        if k == N_TUPAT() { f.ast.rf.d[n] = RK_FIELD() + 16 * f.ast.b.d[n] }
    }
    // The names of sum[k](...) and let c[i, j] are variables of their own
    for n in irange(1, count) {
        if f.ast.k.d[n] == N_REDUCE() || f.ast.k.d[n] == N_TLET() {
            let list = f.ast.b.d[n]
            for i in irange(0, list_len(f.ast, list)) {
                let g = list_at(f.ast, list, i)
                f.ast.rf.d[g] = RK_LOCAL() + 16 * names.n
                for m in irange(1, count) {
                    if f.ast.k.d[m] == N_NAME() && f.ast.a.d[m] == f.ast.b.d[g] && f.ast.at.d[m] >= f.ast.at.d[n] && f.ast.to.d[m] <= f.ast.to.d[n] { f.ast.rf.d[m] = f.ast.rf.d[g] }
                }
                ints_push(names, f.ast.b.d[g])
                ints_push(from, f.ast.at.d[g])
                local(f, f.ast.b.d[g], g)
            }
        }
        if f.ast.k.d[n] == N_CALL() {
            let c = f.ast.a.d[n]
            if f.ast.k.d[c] == N_FIELD() { f.ast.rf.d[n] = RK_METHOD() + 16 * function(f, f.ast.b.d[c]) } else { f.ast.rf.d[n] = RK_DECL() + 16 * function(f, f.ast.a.d[c]) }
        }
        if f.ast.k.d[n] == N_FOR() {
            let s = f.ast.b.d[n]
            if is_method(f, s, "chars") || is_method(f, s, "words") { f.ast.rf.d[n] = RK_DECL() + 16 * iter }
        }
    }
}

fn say_row(f: Front, a: Accum, r: int, mut o: Bytes) {
    let place = a.rows.d[r + AC_PLACE()]
    put(o, 32)
    put_slice(o, f.src.text.d, f.ast.at.d[place], f.ast.to.d[place] - f.ast.at.d[place])
    let op = a.rows.d[r + AC_OP()]
    put(o, 32)
    if op < OPA_MIN() { put_op(o, op) }
    if op == OPA_MIN() { put_str(o, "min") }
    if op == OPA_MAX() { put_str(o, "max") }
    if op == OPA_GT() { put_str(o, "greatest, first") }
    if op == OPA_GE() { put_str(o, "greatest, last") }
    if op == OPA_LT() { put_str(o, "least, first") }
    if op == OPA_LE() { put_str(o, "least, last") }
    if op == OPA_WITH() { put_str(o, "with it") }
    let order = a.rows.d[r + AC_ORDER()]
    if order == 0 { put_str(o, " in lanes") }
    if order == 1 { put_str(o, " in order") }
    if order == 2 { put_str(o, " as written") }
    if !ac_holds(a, r, TY_F64()) { put_str(o, " (integers)") }
    if a.rows.d[r + AC_ONE()] != 0 { put_str(o, " (one)") }
    put(o, 59)
}

fn main() -> int {
    mut f = front_new()
    mut x = lexer_new(f)
    mut p = parser_new(f)
    let text = read_file(io_arg(0))
    if text.n < 0 { die("the file cannot be read") }
    let file = file_add(f, name_of_str(f.nm, "cases"), text)
    lex_file(f, x, file)
    parse_file(f, p, file)
    mut o = bytes_new(4096)
    if f.dg.code.n > 0 { diags_text(f, o) ; write_out(2, o) ; return 1 }
    ints_fill(f.lang, 64, 0)
    let constant = decl_new(f.de, D_CONST(), 0, 0, name_of_str(f.nm, "constant"), 0)
    let iter = decl_new(f.de, D_TRAIT(), 0, 0, name_of_str(f.nm, "Iter"), 0)
    f.lang.d[LANG_ITER()] = iter
    ints_push(f.ix.mpkg, 1)
    ints_push(f.ix.mpkg, 0)
    bind(f, constant, iter)
    mut a = accum_new()
    // By line, not by node: the order in which a reader sees them
    let end = f.src.text.n
    mut at = 0
    while at < end {
        for n in irange(1, f.ast.k.n) {
            if f.ast.at.d[n] != at { continue }
            if f.ast.k.d[n] == N_FOR() || f.ast.k.d[n] == N_WHILE() || f.ast.k.d[n] == N_LOOP() {
                put_int(o, line_of(f, at)) ; put(o, 58)
                let rows = accum_scan(f, a, n)
                for i in irange(0, rows) { say_row(f, a, i * AC_SIZE(), o) }
                if rows == 0 { put_str(o, " nothing") }
                put(o, 10)
            }
            if f.ast.k.d[n] == N_REDUCE() {
                put_int(o, line_of(f, at)) ; put_str(o, ": ") ; put_name(o, f.nm, f.ast.a.d[n])
                if reduce_order(f, a, n) { put_str(o, " chain") } else { put_str(o, " lanes") }
                put(o, 10)
            }
        }
        at += 1
    }
    write_out(1, o)
    return 0
}
