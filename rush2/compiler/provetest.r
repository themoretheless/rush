// Tests of the solver and the checker. Reads statements from a text file:
//
//     name | expected outcome | facts |- goal
//
// Facts are separated by ;  Unknown names are unknown numbers, a name before [ or in len(..) is a run, a name before ( is
// a function. let y = .. gives a name to a term or run, var x lo..hi and run r lo..hi set limits.
//
// The outcome "hint a, len(b): a <= len(b)" asks for the weakest condition over these terms that closes the goal, or "none".
//
// Loops are written as facts, too:
//     head i = 0, s = 0       control arrives at a head with these values; from now on i and s are its unknowns
//     want f                  f has to be proved here
//     { f ; .. }              a branch: facts inside hold only there
//     next i = i + 1          control goes back to the innermost head; names that are not mentioned keep their value
//     inv f, bad f            the author says that f is an invariant of the innermost loop: right, wrong
//     done                    back to the head, for what follows the loop
//
//     provetest FILE          checks the expected outcomes, prints one line for each mistake and a summary
//     provetest FILE -v       prints every outcome with steps and size of the certificate
//     provetest FILE -t       the same with times
//     provetest FILE .. STORE takes certificates from this file and writes those that were used

struct Reader { d: u8_buf, at: int, end: int, nm: Names, kind: Ints, node: Ints, lens: Ints, err: int, zero: int, vars: Ints, stack: Ints,
                words: Ints, loops: Ints, all: Ints, wants: Ints, invs: Ints }

fn rd_blank(mut r: Reader) { while r.at < r.end && (r.d[r.at] == 32 || r.d[r.at] == 9 || r.d[r.at] == 10) { r.at += 1 } }

fn rd_is(mut r: Reader, s: str) -> bool {
    rd_blank(r)
    let n = len(s)
    if r.at + n > r.end { return false }
    mut i = 0
    while i < n {
        if r.d[r.at + i] != s[i] { return false }
        i += 1
    }
    return true
}

fn rd_take(mut r: Reader, s: str) -> bool {
    if !rd_is(r, s) { return false }
    r.at += len(s)
    return true
}

fn rd_want(mut r: Reader, s: str) { if !rd_take(r, s) { if r.err == 0 { r.err = r.at + 1 } } }

fn rd_letter(c: int) -> bool { return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95 || (c >= 48 && c <= 57) || c == 39 }

// A word, 0 if there is none
fn rd_word(mut r: Reader) -> int {
    rd_blank(r)
    let from = r.at
    while r.at < r.end && rd_letter(r.d[r.at]) { r.at += 1 }
    if r.at == from { return 0 }
    let w = name_of(r.nm, r.d, from, r.at - from)
    while r.kind.n <= w {
        ints_push(r.kind, 0)
        ints_push(r.node, 0)
        ints_push(r.lens, 0)
    }
    return w
}

fn rd_key(mut r: Reader, s: str) -> bool {
    if !rd_is(r, s) { return false }
    if r.at + len(s) < r.end { if rd_letter(r.d[r.at + len(s)]) { return false } }
    r.at += len(s)
    return true
}

fn rd_run(mut r: Reader, mut p: Prover, w: int) -> int {
    if r.node.d[w] == 0 {
        r.lens.d[w] = t_var(p, w, r.zero, t_pow2(p, 47))
        ints_set(r.node, w, t_run(p, w, 0, 0, r.lens.d[w]))
        r.kind.d[w] = 2
        // names of the text stand for one value, also when they are seen inside of a loop first
        pv_born(p, r.lens.d[w], 0)
        pv_born(p, r.node.d[w], 0)
    }
    return r.node.d[w]
}

fn rd_formula(p: Prover, n: int) -> bool { return p.t.k.d[n] >= X_LE() }
fn rd_bool(mut r: Reader, p: Prover, n: int) -> int {
    if !rd_formula(p, n) && r.err == 0 { r.err = r.at + 1 }
    if rd_formula(p, n) { return n }
    return p.yes
}
fn rd_num(mut r: Reader, p: Prover, n: int) -> int {
    if !rd_formula(p, n) && n != 0 { return n }
    if r.err == 0 { r.err = r.at + 1 }
    return r.zero
}

// a ==> b, a <=> b
fn rd_expr(mut r: Reader, mut p: Prover) -> int {
    let a = rd_or(r, p)
    if rd_take(r, "==>") {
        let b = rd_expr(r, p)
        return f_implies(p, rd_bool(r, p, a), rd_bool(r, p, b))
    }
    if rd_take(r, "<=>") {
        let c = rd_expr(r, p)
        return f_iff(p, rd_bool(r, p, a), rd_bool(r, p, c))
    }
    return a
}

fn rd_or(mut r: Reader, mut p: Prover) -> int {
    mut a = rd_and(r, p)
    while rd_take(r, "||") {
        let b = rd_and(r, p)
        a = f_or(p, rd_bool(r, p, a), rd_bool(r, p, b))
    }
    return a
}

fn rd_and(mut r: Reader, mut p: Prover) -> int {
    mut a = rd_not(r, p)
    while rd_take(r, "&&") {
        let b = rd_not(r, p)
        a = f_and(p, rd_bool(r, p, a), rd_bool(r, p, b))
    }
    return a
}

fn rd_not(mut r: Reader, mut p: Prover) -> int {
    if rd_is(r, "!") && !rd_is(r, "!=") {
        r.at += 1
        let a = rd_not(r, p)
        return f_not(p, rd_bool(r, p, a))
    }
    let all = rd_key(r, "forall")
    if all || rd_key(r, "exists") {
        let w = rd_word(r)
        rd_want(r, "in")
        let from = rd_num(r, p, rd_sum(r, p))
        rd_want(r, "..")
        let to = rd_num(r, p, rd_sum(r, p))
        rd_want(r, ":")
        let old = r.node.d[w]
        let kind = r.kind.d[w]
        let x = t_idx(p, w)
        r.node.d[w] = x
        r.kind.d[w] = 1
        let body = rd_expr(r, p)
        r.node.d[w] = old
        r.kind.d[w] = kind
        let b = rd_bool(r, p, body)
        return if all { f_all(p, x, from, to, b) } else { f_any(p, x, from, to, b) }
    }
    mut a = rd_sum(r, p)
    mut f = 0
    // chains: 0 <= i < n
    while !rd_is(r, "<=>") && !rd_is(r, "==>") {
        mut op = 0
        if rd_take(r, "<=") { op = 1 } else { if rd_take(r, ">=") { op = 2 } else { if rd_take(r, "==") { op = 3 } else { if rd_take(r, "!=") { op = 4 } } } }
        if op == 0 { if rd_take(r, "<") { op = 5 } else { if rd_take(r, ">") { op = 6 } } }
        if op == 0 { break }
        let x = rd_num(r, p, a)
        let y = rd_num(r, p, rd_sum(r, p))
        mut g = 0
        if op == 1 { g = f_le(p, x, y) }
        if op == 2 { g = f_ge(p, x, y) }
        if op == 3 { g = f_eq(p, x, y) }
        if op == 4 { g = f_ne(p, x, y) }
        if op == 5 { g = f_lt(p, x, y) }
        if op == 6 { g = f_gt(p, x, y) }
        f = if f == 0 { g } else { f_and(p, f, g) }
        a = y
    }
    if f != 0 { return f }
    return a
}

fn rd_sum(mut r: Reader, mut p: Prover) -> int {
    mut a = rd_product(r, p)
    while true {
        if rd_take(r, "+") {
            let b = rd_num(r, p, rd_product(r, p))
            a = t_add(p, rd_num(r, p, a), b)
        } else {
            if !rd_is(r, "-") { break }
            r.at += 1
            let c = rd_num(r, p, rd_product(r, p))
            a = t_sub(p, rd_num(r, p, a), c)
        }
    }
    return a
}

fn rd_product(mut r: Reader, mut p: Prover) -> int {
    mut a = rd_unary(r, p)
    while true {
        mut op = 0
        if rd_take(r, "*") { op = 1 } else { if rd_take(r, "/") { op = 2 } else { if rd_take(r, "%") { op = 3 } else { if rd_take(r, "<<") { op = 4 } else { if rd_take(r, ">>") { op = 5 } } } } }
        if op == 0 && rd_is(r, "&") && !rd_is(r, "&&") {
            r.at += 1
            op = 6
        }
        if op == 0 { break }
        let x = rd_num(r, p, a)
        let y = rd_num(r, p, rd_unary(r, p))
        if op == 1 { a = t_mul(p, x, y) }
        if op == 2 { a = t_div(p, x, y) }
        if op == 3 { a = t_mod(p, x, y) }
        if op == 4 { a = if t_is_int(p, y) { t_shl(p, x, t_number(p, y)) } else { 0 } }
        if op == 5 { a = if t_is_int(p, y) { t_shr(p, x, t_number(p, y)) } else { 0 } }
        if op == 6 { a = t_band(p, x, y) }
    }
    return a
}

fn rd_unary(mut r: Reader, mut p: Prover) -> int {
    if rd_is(r, "-") {
        r.at += 1
        return t_neg(p, rd_num(r, p, rd_unary(r, p)))
    }
    mut a = rd_atom(r, p)
    while rd_take(r, "[") {
        if p.t.k.d[a] != X_FUN() && (p.t.k.d[a] < X_PICK() || p.t.k.d[a] > X_PART()) {
            if r.err == 0 { r.err = r.at }
            return r.zero
        }
        let i = rd_num(r, p, rd_sum(r, p))
        if rd_take(r, ":=") {
            let v = rd_num(r, p, rd_sum(r, p))
            a = t_store(p, a, i, v)
        } else {
            if rd_take(r, "..") {
                let to = rd_num(r, p, rd_sum(r, p))
                a = t_part(p, a, i, t_sub(p, to, i))
            } else { a = t_at(p, a, i) }
        }
        rd_want(r, "]")
    }
    return a
}

fn rd_digits(mut r: Reader, mut p: Prover) -> int {
    mut h = 0
    mut l = 0
    while r.at < r.end && r.d[r.at] >= 48 && r.d[r.at] <= 57 {
        if h < 1000000000 {
            // (h * 2^62 + l) * 10 + digit
            let low = (l & NU_LOW31()) * 10 + r.d[r.at] - 48
            let high = (l >> 31) * 10 + (low >> 31)
            h = h * 10 + (high >> 31)
            l = ((high & NU_LOW31()) << 31) + (low & NU_LOW31())
        }
        r.at += 1
    }
    return t_big(p, h, l)
}

fn rd_two(mut r: Reader, mut p: Prover) -> int {
    let a = rd_num(r, p, rd_sum(r, p))
    rd_want(r, ",")
    ints_push(r.stack, a)
    let b = rd_num(r, p, rd_sum(r, p))
    rd_want(r, ")")
    return b
}

fn rd_atom(mut r: Reader, mut p: Prover) -> int {
    if rd_take(r, "(") {
        let a = rd_expr(r, p)
        rd_want(r, ")")
        return a
    }
    rd_blank(r)
    if r.at < r.end && r.d[r.at] >= 48 && r.d[r.at] <= 57 { return rd_digits(r, p) }
    if rd_key(r, "true") { return p.yes }
    if rd_key(r, "false") { return p.no }
    if rd_key(r, "if") {
        let c = rd_bool(r, p, rd_expr(r, p))
        rd_want(r, "{")
        let x = rd_sum(r, p)
        rd_want(r, "}")
        rd_want(r, "else")
        rd_want(r, "{")
        let y = rd_sum(r, p)
        rd_want(r, "}")
        let run = p.t.k.d[x] == X_FUN() || (p.t.k.d[x] >= X_PICK() && p.t.k.d[x] <= X_PART())
        return if run { t_pick(p, c, x, y) } else { t_if(p, c, rd_num(r, p, x), rd_num(r, p, y)) }
    }
    let from = r.at
    let w = rd_word(r)
    if w == 0 {
        if r.err == 0 { r.err = r.at + 1 }
        r.at += 1
        return r.zero
    }
    if rd_is(r, "[") && r.kind.d[w] == 0 { return rd_run(r, p, w) }
    if rd_is(r, "(") && r.kind.d[w] == 0 { return rd_call(r, p, w, from) }
    if rd_take(r, "(") {
        let a = rd_num(r, p, rd_sum(r, p))
        if rd_take(r, ",") {
            let b = rd_num(r, p, rd_sum(r, p))
            rd_want(r, ")")
            return t_app2(p, r.node.d[w], a, b)
        }
        rd_want(r, ")")
        return t_app1(p, r.node.d[w], a)
    }
    if r.kind.d[w] == 0 {
        r.kind.d[w] = 1
        ints_set(r.node, w, t_var(p, w, 0, 0))
        pv_born(p, r.node.d[w], 0)
        ints_push(r.vars, w)
    }
    return r.node.d[w]
}

fn rd_call(mut r: Reader, mut p: Prover, w: int, from: int) -> int {
    r.at = from
    if rd_key(r, "len") {
        rd_want(r, "(")
        let x = rd_sum(r, p)
        mut run = x
        if p.t.k.d[x] == X_VAR() {
            let name = p.t.a.d[x]
            r.node.d[name] = 0
            run = rd_run(r, p, name)
        }
        rd_want(r, ")")
        return t_len(p, run)
    }
    if rd_key(r, "abs") {
        rd_want(r, "(")
        let y = rd_num(r, p, rd_sum(r, p))
        rd_want(r, ")")
        return t_abs(p, y)
    }
    let at = r.stack.n
    mut op = 0
    if rd_key(r, "min") { op = 1 }
    if op == 0 && rd_key(r, "max") { op = 2 }
    if op == 0 && rd_key(r, "quot") { op = 3 }
    if op == 0 && rd_key(r, "rem") { op = 4 }
    if op == 0 && rd_key(r, "or") { op = 5 }
    if op == 0 && rd_key(r, "xor") { op = 6 }
    if op == 0 && rd_key(r, "truth") {
        rd_want(r, "(")
        let f = rd_bool(r, p, rd_expr(r, p))
        rd_want(r, ")")
        return t_truth(p, f)
    }
    if op != 0 {
        rd_want(r, "(")
        let b = rd_two(r, p)
        let a = r.stack.d[at]
        r.stack.n = at
        if op == 1 { return t_min(p, a, b) }
        if op == 2 { return t_max(p, a, b) }
        if op == 3 { return t_quot(p, a, b) }
        if op == 4 { return t_rem(p, a, b) }
        if op == 5 { return t_bor(p, a, b) }
        return t_bxor(p, a, b)
    }
    let name = rd_word(r)
    r.kind.d[name] = 3
    ints_set(r.node, name, t_fun(p, name, 0, 0))
    pv_born(p, r.node.d[name], 0)
    r.at = from
    return rd_atom(r, p)
}

fn rd_is_run(p: Prover, n: int) -> bool { return p.t.k.d[n] == X_FUN() || (p.t.k.d[n] >= X_PICK() && p.t.k.d[n] <= X_PART()) }

// head a = .., b = ..: new unknowns, the present values go along the first edge
fn rd_head(mut r: Reader, mut p: Prover) {
    let l = pv_loop(p)
    let from = r.words.n
    mut vars = ints_new(8)
    mut next = ints_new(8)
    while r.err == 0 {
        let w = rd_word(r)
        rd_want(r, "=")
        let v = rd_sum(r, p)
        ints_push(r.words, w)
        ints_push(next, v)
        if rd_is_run(p, v) { ints_push(next, t_len(p, v)) }
        if !rd_take(r, ",") { break }
    }
    mut i = from
    mut j = 0
    while i < r.words.n {
        let w = r.words.d[i]
        let v = next.d[j]
        if rd_is_run(p, v) {
            mut q = v
            while p.t.k.d[q] != X_FUN() { q = if p.t.k.d[q] == X_PICK() { p.t.b.d[q] } else { p.t.a.d[q] } }
            let size = t_var(p, 0, r.zero, t_pow2(p, 47))
            ints_set(r.node, w, t_run(p, w, p.t.b.d[q], p.t.c.d[q], size))
            r.kind.d[w] = 2
            ints_push(vars, r.node.d[w])
            ints_push(vars, size)
            j += 2
        } else {
            ints_set(r.node, w, t_var(p, w, 0, 0))
            r.kind.d[w] = 1
            ints_push(vars, r.node.d[w])
            ints_push(r.vars, w)
            j += 1
        }
        i += 1
    }
    pv_vars(p, l, vars)
    pv_edge(p, l, next)
    pv_head(p, l, p.yes)
    ints_push(r.loops, l)
    ints_push(r.loops, from)
    ints_push(r.loops, pv_here(p))
    ints_push(r.all, l)
}

fn rd_next(mut r: Reader, mut p: Prover) {
    let from = r.loops.d[r.loops.n - 2]
    mut val = ints_new(8)
    mut i = from
    while i < r.words.n {
        ints_push(val, r.node.d[r.words.d[i]])
        i += 1
    }
    while r.err == 0 {
        let w = rd_word(r)
        if w == 0 { break }
        rd_want(r, "=")
        let v = rd_sum(r, p)
        i = from
        while i < r.words.n {
            if r.words.d[i] == w { val.d[i - from] = v }
            i += 1
        }
        if !rd_take(r, ",") { break }
    }
    mut next = ints_new(8)
    i = 0
    while i < val.n {
        ints_push(next, val.d[i])
        if rd_is_run(p, val.d[i]) { ints_push(next, t_len(p, val.d[i])) }
        i += 1
    }
    pv_edge(p, r.loops.d[r.loops.n - 3], next)
}

// A keyword of loops: something follows that can begin a fact, so it is not a name in a comparison
fn rd_verb(mut r: Reader, s: str) -> bool {
    let at = r.at
    if !rd_key(r, s) { return false }
    rd_blank(r)
    if r.at < r.end { if rd_letter(r.d[r.at]) || r.d[r.at] == 40 { return true } }
    r.at = at
    return false
}

fn rd_loop(mut r: Reader, mut p: Prover) -> bool {
    if rd_verb(r, "head") {
        rd_head(r, p)
        return true
    }
    if rd_verb(r, "want") {
        let f = rd_bool(r, p, rd_expr(r, p))
        ints_push(r.wants, pv_want(p, f))
        return true
    }
    if r.loops.n == 0 { return false }
    if rd_verb(r, "next") {
        rd_next(r, p)
        return true
    }
    if rd_is(r, "done;") || rd_is(r, "done ;") || rd_is(r, "done |-") || rd_is(r, "done }") {
        r.at += 4
        pv_goto(p, r.loops.d[r.loops.n - 1])
        r.words.n = r.loops.d[r.loops.n - 2]
        r.loops.n -= 3
        return true
    }
    let good = rd_verb(r, "inv")
    if good || rd_verb(r, "bad") {
        let f = rd_bool(r, p, rd_expr(r, p))
        ints_push(r.invs, pv_guess(p, r.loops.d[r.loops.n - 3], f) * 2 + b2i(good))
        return true
    }
    return false
}

// One fact or declaration
fn rd_fact(mut r: Reader, mut p: Prover) {
    if rd_take(r, "{") {
        ints_push(r.stack, pv_here(p))
        rd_fact(r, p)
        return
    }
    if rd_take(r, "}") {
        if r.stack.n > 0 { pv_goto(p, ints_pop(r.stack)) } else { r.err = r.at }
        return
    }
    if rd_loop(r, p) { return }
    if rd_key(r, "let") {
        let w = rd_word(r)
        rd_want(r, "=")
        let v = rd_expr(r, p)
        r.node.d[w] = v
        r.kind.d[w] = if p.t.k.d[v] == X_FUN() || (p.t.k.d[v] >= X_PICK() && p.t.k.d[v] <= X_PART()) { 2 } else { 1 }
        return
    }
    let run = rd_key(r, "run")
    let fun = rd_key(r, "fun")
    if run || fun || rd_key(r, "var") {
        let u = rd_word(r)
        let lo = rd_sum(r, p)
        rd_want(r, "..")
        let hi = rd_sum(r, p)
        if run {
            r.lens.d[u] = t_var(p, u, r.zero, t_pow2(p, 47))
            ints_set(r.node, u, t_run(p, u, lo, hi, r.lens.d[u]))
            r.kind.d[u] = 2
        } else {
            if fun {
                ints_set(r.node, u, t_fun(p, u, lo, hi))
                r.kind.d[u] = 3
            } else {
                ints_set(r.node, u, t_var(p, u, lo, hi))
                r.kind.d[u] = 1
                ints_push(r.vars, u)
            }
        }
        return
    }
    let f = rd_expr(r, p)
    pv_assume(p, rd_bool(r, p, f))
}

struct Tally { lines: int, bad: int, proved: int, refuted: int, unknown: int, budget: int, bytes: int, most: int, steps: int, times: Ints, refused: int }

fn te_word(k: int) -> str {
    if k == PV_PROVED() { return "proved" }
    if k == PV_REFUTED() { return "refuted" }
    if k == PV_UNKNOWN() { return "unknown" }
    if k == PV_BUDGET() { return "budget" }
    return "error"
}

fn te_why(k: int) -> str {
    if k == UN_LINEAR() { return " (not linear)" }
    if k == UN_QUANT() { return " (quantifier)" }
    if k == UN_DEEP() { return " (too many cases)" }
    if k == UN_WIDE() { return " (too wide)" }
    if k == UN_REFUSED() { return " (CERTIFICATE REFUSED)" }
    return ""
}

fn te_now(mut h: Host) -> int { return host_c(h, "clock_gettime_nsec_np", 8, 0, 0, 0) }

fn te_clock(how: int) -> int {
    if how != 2 { return 0 }
    mut h = host_new()
    return te_now(h)
}

fn te_pad(mut o: Bytes, from: int, width: int) { while o.n < from + width { put(o, 32) } }

// Reads facts and goal; returns the goal
fn te_read(mut p: Prover, mut r: Reader) -> int {
    prover_reset(p)
    mut i = 0
    while i < r.kind.n {
        r.kind.d[i] = 0
        r.node.d[i] = 0
        i += 1
    }
    r.vars.n = 0
    r.stack.n = 0
    r.words.n = 0
    r.loops.n = 0
    r.all.n = 0
    r.wants.n = 0
    r.invs.n = 0
    r.err = 0
    r.zero = t_int(p, 0)
    while !rd_is(r, "|-") && r.err == 0 && r.at < r.end {
        rd_fact(r, p)
        if !rd_take(r, ";") && !rd_is(r, "}") { break }
    }
    rd_want(r, "|-")
    let goal = rd_bool(r, p, rd_expr(r, p))
    rd_blank(r)
    if r.at < r.end && r.err == 0 { r.err = r.at + 1 }
    return goal
}

// The store of certificates knows names by their text; name 0 is the statement
fn te_names(mut p: Prover, r: Reader, own: int) {
    if !p.ce.past.on { return }
    pv_name(p, 0, own)
    mut i = 1
    while i < r.nm.hash.n {
        pv_name(p, i, r.nm.hash.d[i])
        i += 1
    }
}

// name | expected | facts |- goal
fn te_line(mut p: Prover, mut r: Reader, mut o: Bytes, mut t: Tally, mut h: Host, how: int, steps: int) {
    let name = r.at
    while r.at < r.end && r.d[r.at] != 124 { r.at += 1 }
    mut name_end = r.at
    while name_end > name && r.d[name_end - 1] == 32 { name_end -= 1 }
    r.at += 1
    rd_blank(r)
    let want = r.at
    while r.at < r.end && r.d[r.at] != 124 { r.at += 1 }
    mut want_end = r.at
    while want_end > want && r.d[want_end - 1] == 32 { want_end -= 1 }
    r.at += 1
    let body = r.at
    let own = hash_bytes(r.d, name, name_end - name, 1)
    mut goal = te_read(p, r)
    te_names(p, r, own)
    t.lines += 1
    if r.err != 0 {
        put_str(o, "syntax error in ")
        put_slice(o, r.d, name, name_end - name)
        put_str(o, " before: ")
        put_slice(o, r.d, r.err - 1, min2(40, max2(0, r.end - r.err + 1)))
        put(o, 10)
        t.bad += 1
        return
    }
    if want_end - want > 5 && r.d[want] == 104 {
        if !te_hint(p, r, o, how, goal, want, want_end) { t.bad += 1 }
        return
    }
    mut best = 1 << 60
    mut k = 0
    mut round = 0
    mut spent = 0
    mut missed = 0
    mut wrong = 0
    mut i = 0
    while round < (if how == 2 { 9 } else { 1 }) {
        if round > 0 && r.all.n > 0 {
            r.at = body
            goal = te_read(p, r)
            te_names(p, r, own)
        }
        let t0 = if how == 2 { te_now(h) } else { 0 }
        k = 0
        spent = 0
        missed = 0
        if r.all.n > 0 {
            i = 0
            while i < r.all.n {
                pv_templates(p, r.all.d[i])
                i += 1
            }
            pv_solve(p, r.all.d[0], steps * 4)
            i = 0
            while i < r.wants.n && k == 0 {
                if pv_got(p, r.wants.d[i]) != PV_PROVED() {
                    k = pv_got(p, r.wants.d[i])
                    missed = i + 1
                }
                i += 1
            }
        }
        if k == 0 { k = pv_ask(p, goal, steps) }
        spent += p.spent
        if how == 2 { best = min2(best, te_now(h) - t0) }
        round += 1
    }
    i = 0
    while i < r.invs.n && wrong == 0 {
        if (pv_dead(p, r.invs.d[i] / 2) < 0) != (r.invs.d[i] % 2 == 1) { wrong = i + 1 }
        i += 1
    }
    let bytes = if k == PV_PROVED() { pv_size(p, p.cert) } else { 0 }
    if k == PV_PROVED() { t.proved += 1 }
    if k == PV_REFUTED() { t.refuted += 1 }
    if k == PV_UNKNOWN() { t.unknown += 1 }
    if k == PV_BUDGET() { t.budget += 1 }
    if p.why == UN_REFUSED() { t.refused += 1 }
    t.bytes += bytes
    t.most = max2(t.most, bytes)
    t.steps += spent
    ints_push(t.times, best)
    let word = te_word(k)
    mut right = want_end - want == len(word)
    i = 0
    while i < len(word) && right {
        if r.d[want + i] != word[i] { right = false }
        i += 1
    }
    if want_end - want == 1 { if r.d[want] == 45 { right = true } }
    if wrong != 0 { right = false }
    if !right { t.bad += 1 }
    if right && how == 0 { return }
    let at = o.n
    put_slice(o, r.d, name, name_end - name)
    te_pad(o, at, 48)
    put(o, 32)
    put_str(o, word)
    te_pad(o, at, 57)
    if k != PV_PROVED() && k != PV_REFUTED() { put_str(o, te_why(p.why)) }
    if how > 0 {
        put_str(o, " steps ")
        put_int(o, spent)
        te_pad(o, at, 71)
        put_str(o, " bytes ")
        put_int(o, bytes)
        if how == 2 {
            te_pad(o, at, 83)
            put_str(o, " ns ")
            put_int(o, best)
        }
    }
    if k == PV_REFUTED() {
        put_str(o, "  ")
        pv_put_model(o, p, r.nm)
    }
    if missed != 0 {
        put_str(o, "  want ")
        put_int(o, missed)
    }
    if wrong != 0 {
        put_str(o, "  invariant ")
        put_int(o, wrong)
    }
    if !right {
        put_str(o, "   EXPECTED ")
        put_slice(o, r.d, want, want_end - want)
    }
    put(o, 10)
    if how == 1 { te_alive(o, p, r) }
}

// Expected outcome "hint a, b: a <= b": the weakest condition over a and b that closes the goal
fn te_hint(mut p: Prover, mut r: Reader, mut o: Bytes, how: int, goal: int, want: int, want_end: int) -> bool {
    mut keep = ints_new(8)
    r.at = want + 5
    while r.at < want_end {
        if rd_key(r, "len") {
            rd_want(r, "(")
            ints_push(keep, t_len(p, r.node.d[rd_word(r)]))
            rd_want(r, ")")
        } else { ints_push(keep, r.node.d[rd_word(r)]) }
        if !rd_take(r, ",") { break }
    }
    rd_want(r, ":")
    rd_blank(r)
    if r.err != 0 { return false }
    let t0 = te_clock(how)
    let f = pv_project(p, goal, keep, 3000)
    let took = te_clock(how) - t0
    mut out = bytes_new(64)
    if f == 0 || f == p.yes { put_str(out, if f == 0 { "none" } else { "true" }) } else { pv_put_term(out, p, f, r.nm) }
    let from = r.at
    mut right = want_end - from == out.n
    mut i = 0
    while i < out.n && right {
        if r.d[from + i] != out.d[i] { right = false }
        i += 1
    }
    if !right || how > 0 {
        put_str(o, "hint ")
        put_slice(o, out.d, 0, out.n)
        if how == 2 {
            put_str(o, "  ns ")
            put_int(o, took)
        }
        if !right {
            put_str(o, "   EXPECTED ")
            put_slice(o, r.d, from, want_end - from)
        }
        put(o, 10)
    }
    return right
}

fn te_alive(mut o: Bytes, mut p: Prover, r: Reader) {
    mut v = ints_new(16)
    mut i = 0
    while i < r.all.n {
        v.n = 0
        pv_alive(p, r.all.d[i], v)
        if v.n > 0 { put_str(o, "        invariants: ") }
        while v.n > 0 {
            pv_put_term(o, p, ints_pop(v), r.nm)
            if v.n > 0 { put_str(o, "; ") } else { put(o, 10) }
        }
        i += 1
    }
}

fn te_sort(mut v: Ints) {
    mut i = 1
    while i < v.n {
        let x = v.d[i]
        mut j = i
        while j > 0 {
            if v.d[j - 1] <= x { break }
            v.d[j] = v.d[j - 1]
            j -= 1
        }
        v.d[j] = x
        i += 1
    }
}

fn te_file(mut p: Prover, text: Bytes, mut o: Bytes, how: int, steps: int) -> int {
    mut h = host_new()
    mut copy = u8_buf(text.n + 64)
    buf_copy(copy, 0, text.d, 0, text.n)
    mut r = Reader { d: copy, at: 0, end: 0, nm: names_new(), kind: ints_new(64), node: ints_new(64), lens: ints_new(64), err: 0, zero: 0, vars: ints_new(16), stack: ints_new(16),
                     words: ints_new(16), loops: ints_new(16), all: ints_new(16), wants: ints_new(16), invs: ints_new(16) }
    mut t = Tally { lines: 0, bad: 0, proved: 0, refuted: 0, unknown: 0, budget: 0, bytes: 0, most: 0, steps: 0, times: ints_new(64), refused: 0 }
    mut at = 0
    while at < text.n {
        mut end = at
        while end < text.n && text.d[end] != 10 { end += 1 }
        // a line that begins with a blank continues the one before
        while end + 1 < text.n && text.d[end + 1] == 32 {
            end += 1
            while end < text.n && text.d[end] != 10 { end += 1 }
        }
        if end > at && text.d[at] != 35 {
            r.at = at
            r.end = end
            te_line(p, r, o, t, h, how, steps)
        }
        at = end + 1
    }
    put_int(o, t.lines)
    put_str(o, " statements: ")
    put_int(o, t.proved)
    put_str(o, " proved, ")
    put_int(o, t.refuted)
    put_str(o, " refuted, ")
    put_int(o, t.unknown)
    put_str(o, " unknown, ")
    put_int(o, t.budget)
    put_str(o, " out of budget; ")
    put_int(o, t.bad)
    put_str(o, " not as expected, certificates ")
    put_int(o, t.bytes / max2(t.proved, 1))
    put_str(o, " bytes on average, at most ")
    put_int(o, t.most)
    put_str(o, ", refused ")
    put_int(o, t.refused)
    put(o, 10)
    if how == 2 {
        te_sort(t.times)
        put_str(o, "times in ns: median ")
        put_int(o, t.times.d[t.times.n / 2])
        put_str(o, ", 90 percent ")
        put_int(o, t.times.d[t.times.n * 9 / 10])
        put_str(o, ", 95 percent ")
        put_int(o, t.times.d[t.times.n * 95 / 100])
        put_str(o, ", most ")
        put_int(o, t.times.d[t.times.n - 1])
        put(o, 10)
    }
    return t.bad + t.refused
}

// provetest FILE [-v | -t] [STORE]: certificates are read from and written to the file STORE
fn main() -> int {
    mut o = bytes_new(4096)
    mut p = prover_new()
    if io_argc() < 1 {
        put_str(o, "usage: provetest FILE [-v | -t] [STORE]")
        put(o, 10)
        write_out(1, o)
        return 2
    }
    mut how = 0
    mut store = 0
    if io_argc() > 1 { if io_arg(1)[0] == 45 { how = if io_arg(1)[1] == 116 { 2 } else { 1 } } else { store = 1 } }
    if io_argc() > 2 { store = 2 }
    let text = read_file(io_arg(0))
    if text.n < 0 {
        put_str(o, "cannot read the file")
        put(o, 10)
        write_out(2, o)
        return 2
    }
    if store > 0 { pv_load(p, read_file(io_arg(store))) }
    let bad = te_file(p, text, o, how, 20000)
    if store > 0 {
        mut keep = bytes_new(4096)
        pv_save(p, keep)
        let fd = io_open(io_arg(store), 1)
        if fd >= 0 {
            write_out(fd, keep)
            io_close(fd)
        }
        put_str(o, "store: ")
        put_int(o, p.ce.past.hits)
        put_str(o, " questions answered from it, ")
        put_int(o, p.ce.past.lost)
        put_str(o, " searched, now ")
        put_int(o, keep.n)
        put_str(o, " bytes")
        put(o, 10)
    }
    write_out(1, o)
    return if bad == 0 { 0 } else { 1 }
}
