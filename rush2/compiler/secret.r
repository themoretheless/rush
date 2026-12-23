// What depends on a secret (spec 9.3). A Secret<T> gives its content only to the library and to native packages, through its field `value`;
// `expose()` ends the secrecy. From this field on the pass follows what is computed: through variables, fields, parameters and results of
// the functions that are called, until nothing new becomes secret. Then it reads the same functions once more and reports what takes a time
// that depends on a secret: a branch, `match`, `&&`, a condition of a loop, an index, a division, the count of a shift, a comparison that
// ends early, a check that stays, a call of a function whose time is not known to be the same.
//
// One bit for each local name, each field of a structure and each result, for all calls together: it may say "secret" too often, never too
// seldom. Lengths are public. So is which variant an option, a result or an enum is: nobody can make it depend on a secret without a branch,
// and that would be reported where it stands. A container of the core has one bit for all of its elements.

fn SC_ERR() -> int { return 506 }
fn SC_NOTE() -> int { return 1506 }
fn SC_EXPOSED() -> int { return 1616 }

struct Sec {
    lo: Ints,                          // by local: 1 = secret
    from: Ints,                        // by local: the node through which it became secret
    alias: Ints,                       // by local: the place it is a second name for
    clo: Ints,                         // by local: the closure it holds
    fi: Ints,                          // by place of a field in de.pool: 1 = secret
    res: Ints,                         // by declaration: 1 = its result is secret
    seen: Ints, todo: Ints,            // by declaration: 1 = in todo; the functions that are read
    told: Ints,                        // by node: 1 = reported
    cres: Ints,                        // by node of a closure: 1 = its value is secret
    fnow: int, clonow: int,            // the function and the closure that are being read
    again: int, tell: int,             // something became secret in this round; 1 = report
    holder: int                        // declaration of Secret, 0 = the program has none
}

// Fresh memory is zero. The table of the nodes has a third of a million rows with the library, and every program comes here
fn sec_zeros(n: int) -> Ints { mut v = ints_new(n + 8) ; v.n = n + 8 ; return v }

// ---- questions --------------------------------------------------------------------------------------------------------------------
fn sec_is(f: Front, d: int, s: str) -> bool { return name_is(f.nm, f.de.name.d[d], s) }

// Is d declared in the core of the library?
fn sec_core(f: Front, d: int) -> bool {
    if pkg_of(f, d) != 1 { return false }
    let up = f.ix.nup.d[f.ix.mnode.d[f.de.mod.d[d]]]
    return up > 1 && name_is(f.nm, f.ix.nname.d[up], "core")
}

fn sec_bare(f: Front, ty: int) -> int {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] == K_MUT() { return ty_head(f.ty, f.ty.a.d[t]) }
    return t
}

// A structure whose fields have a bit each: not one of the core
fn sec_struct(f: Front, ty: int) -> int {
    let t = sec_bare(f, ty)
    if f.ty.kind.d[t] != K_NOM() { return 0 }
    let d = f.ty.a.d[t]
    if f.de.kind.d[d] != D_STRUCT() || sec_core(f, d) { return 0 }
    return d
}

// Does the type have a Secret in it?
fn sec_holds(f: Front, s: Sec, ty: int, depth: int) -> bool {
    let t = sec_bare(f, ty)
    let k = f.ty.kind.d[t]
    if depth > 6 { return false }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() { return sec_holds(f, s, f.ty.a.d[t], depth + 1) }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) { if sec_holds(f, s, tl_at(f.ty, f.ty.a.d[t], i), depth + 1) { return true } }
        return false
    }
    if k != K_NOM() { return false }
    if f.ty.a.d[t] == s.holder { return true }
    for j in irange(0, tl_len(f.ty, f.ty.b.d[t])) { if sec_holds(f, s, tl_at(f.ty, f.ty.b.d[t], j), depth + 1) { return true } }
    return false
}

// Is one of the fields of a structure secret, or one of theirs?
fn sec_fields(f: Front, s: Sec, d: int, depth: int) -> int {
    if depth > 6 || d == s.holder { return 0 }
    for i in irange(0, info(f, d, I_NFIELDS())) {
        let r = field_rec(f, d, i)
        if s.fi.d[r] != 0 { return 1 }
        let t = sec_bare(f, f.de.pool.d[r + FI_TYPE()])
        let inner = sec_struct(f, if f.ty.kind.d[t] == K_ARR() { f.ty.a.d[t] } else { t })
        if inner != 0 { if sec_fields(f, s, inner, depth + 1) != 0 { return 1 } }
    }
    return 0
}

// Numbers: |x| < 2^bits
fn sec_type_bits(ty: int) -> int { if ty == TY_INT() { return 63 } ; if is_int_ty(ty) { return int_bits(ty) } ; return 64 }
fn sec_log(x: int) -> int { return if x < 0 { 63 } else { 64 - clz64(x) } }

// How large the value of x may be, from its operators, masks and types alone, so that the answer is the same in every version
fn sec_bits(f: Front, x: int) -> int {
    let k = f.ast.k.d[x]
    let all = sec_type_bits(sec_bare(f, f.ast.ty.d[x]))
    if k == N_INT() { return if f.ast.b.d[x] == 1 { 64 } else { sec_log(f.ast.a.d[x]) } }
    if k == N_BLOCK() && f.ast.a.d[x] == 0 && f.ast.b.d[x] != 0 { return sec_bits(f, f.ast.b.d[x]) }
    if k == N_CALL() && rk(f.ast.rf.d[x]) == RK_TYPE() && rnum(f.ast.rf.d[x]) == 0 && list_len(f.ast, f.ast.b.d[x]) == 1 {
        return min2(all, sec_bits(f, f.ast.a.d[list_at(f.ast, f.ast.b.d[x], 0)]))
    }
    if (k == N_IF() || k == N_CONST_IF()) && f.ast.c.d[x] != 0 { return max2(sec_bits(f, f.ast.b.d[x]), sec_bits(f, f.ast.c.d[x])) }
    if k != N_BIN() || f.ast.rf.d[x] != 0 { return all }
    let op = f.ast.a.d[x]
    let a = sec_bits(f, f.ast.b.d[x])
    let b = sec_bits(f, f.ast.c.d[x])
    if op == OP_ADD() || op == OP_SUB() { return max2(a, b) + 1 }
    if op == OP_MUL() { return a + b }
    if op == OP_AND() {
        let na = sec_plus(f, f.ast.b.d[x])
        let nb = sec_plus(f, f.ast.c.d[x])
        if na && nb { return min2(a, b) }
        if na { return a }
        if nb { return b }
        return max2(a, b)
    }
    if op == OP_OR() || op == OP_XOR() { return max2(a, b) }
    let count = if f.ast.k.d[f.ast.c.d[x]] == N_INT() { f.ast.a.d[f.ast.c.d[x]] } else { 0 - 1 }
    if op == OP_SHR() && count >= 0 { return max2(a - count, if sec_plus(f, f.ast.b.d[x]) { 0 } else { 1 }) }
    if op == OP_SHL() && count >= 0 { return min2(all, a + count) }
    return all
}

// Is x never below 0?
fn sec_plus(f: Front, x: int) -> bool {
    let k = f.ast.k.d[x]
    let ty = sec_bare(f, f.ast.ty.d[x])
    if k == N_INT() { return f.ast.a.d[x] >= 0 || f.ast.b.d[x] == 1 }
    if is_int_ty(ty) && !is_signed_ty(ty) { return true }
    if k == N_BLOCK() && f.ast.a.d[x] == 0 && f.ast.b.d[x] != 0 { return sec_plus(f, f.ast.b.d[x]) }
    if k == N_CALL() && rk(f.ast.rf.d[x]) == RK_TYPE() && list_len(f.ast, f.ast.b.d[x]) == 1 { return sec_plus(f, f.ast.a.d[list_at(f.ast, f.ast.b.d[x], 0)]) }
    if (k == N_IF() || k == N_CONST_IF()) && f.ast.c.d[x] != 0 { return sec_plus(f, f.ast.b.d[x]) && sec_plus(f, f.ast.c.d[x]) }
    if k != N_BIN() || f.ast.rf.d[x] != 0 { return false }
    let op = f.ast.a.d[x]
    let a = sec_plus(f, f.ast.b.d[x])
    let b = sec_plus(f, f.ast.c.d[x])
    if op == OP_AND() { return a || b }
    if op == OP_ADD() || op == OP_MUL() || op == OP_OR() || op == OP_XOR() || op == OP_SHR() { return a && (b || op == OP_SHR()) }
    return false
}

// ---- messages ------------------------------------------------------------------------------------------------------------------------
fn sec_say(mut f: Front, mut s: Sec, n: int, what: str, way: str) {
    if s.tell == 0 || s.told.d[n] != 0 { return }
    s.told.d[n] = 1
    let x = err(f, SC_ERR(), f.ast.at.d[n], f.ast.to.d[n])
    say(f, what)
    say(f, " depends on a secret, and the time it takes would tell something about it (spec 9.3)")
    // The first name in it that is secret, and where it became so
    for m in irange(max2(1, n - 400), n + 1) {
        if f.ast.k.d[m] == N_NAME() && f.ast.at.d[m] >= f.ast.at.d[n] && f.ast.to.d[m] <= f.ast.to.d[n] && rk(f.ast.rf.d[m]) == RK_LOCAL() {
            let v = rnum(f.ast.rf.d[m])
            if s.lo.d[v] != 0 && s.from.d[v] != 0 {
                why(f, x, f.ast.at.d[s.from.d[v]])
                say(f, "here `") ; say_name(f, f.lo.name.d[v]) ; say(f, "` gets the secret")
                break
            }
        }
    }
    why(f, x, f.ast.at.d[n])
    say(f, way)
}

// ---- what becomes secret ----------------------------------------------------------------------------------------------------------
fn sec_local(mut f: Front, mut s: Sec, v: int, at: int) {
    if s.lo.d[v] != 0 || sec_struct(f, f.lo.ty.d[v]) != 0 { return }
    s.lo.d[v] = 1
    s.from.d[v] = at
    s.again = 1
}
fn sec_field(mut s: Sec, r: int) { if s.fi.d[r] == 0 { s.fi.d[r] = 1 ; s.again = 1 } }

// Something secret is written to the place p
fn sec_write(mut f: Front, mut s: Sec, p: int, at: int) {
    let k = f.ast.k.d[p]
    let r = f.ast.rf.d[p]
    if k == N_NAME() && rk(r) == RK_LOCAL() {
        let v = rnum(r)
        if s.lo.d[v] == 0 {
            sec_local(f, s, v, at)
            if s.alias.d[v] != 0 { sec_write(f, s, s.alias.d[v], at) }
        }
        return
    }
    if k == N_MUT() || k == N_INDEX() { sec_write(f, s, f.ast.a.d[p], at) ; return }
    if k == N_FIELD() || k == N_TUPAT() {
        if rk(r) != RK_FIELD() { return }
        let d = sec_struct(f, f.ast.ty.d[f.ast.a.d[p]])
        if d != 0 { sec_field(s, field_rec(f, d, rnum(r))) } else { sec_write(f, s, f.ast.a.d[p], at) }
        return
    }
    if k == N_TUPLE() { for i in irange(0, list_len(f.ast, f.ast.a.d[p])) { sec_write(f, s, list_at(f.ast, f.ast.a.d[p], i), at) } ; return }
    // A place that a call gives, or an address: what it was made from
    if k == N_CALL() {
        if f.ast.k.d[f.ast.a.d[p]] == N_FIELD() && f.ast.a.d[f.ast.a.d[p]] != 0 { sec_write(f, s, f.ast.a.d[f.ast.a.d[p]], at) }
        for j in irange(0, list_len(f.ast, f.ast.b.d[p])) { sec_write(f, s, f.ast.a.d[list_at(f.ast, f.ast.b.d[p], j)], at) }
    }
}

// The names of a pattern for a value that is secret (or not); x: the value where it is known, else 0
fn sec_bind(mut f: Front, mut s: Sec, p: int, secret: int, x: int) {
    if p == 0 { return }
    let k = f.ast.k.d[p]
    if k == P_BIND() {
        if rk(f.ast.rf.d[p]) == RK_LOCAL() {
            let v = rnum(f.ast.rf.d[p])
            if secret != 0 { sec_local(f, s, v, p) }
            if x != 0 {
                if f.ast.k.d[x] == N_MUT() { s.alias.d[v] = f.ast.a.d[x] }
                if f.ast.k.d[x] == N_CLOSURE() { s.clo.d[v] = x }
            }
        } else { if secret != 0 && rk(f.ast.rf.d[p]) == RK_DECL() { sec_say(f, s, p, "this pattern", "compare with crypto.constant_time_eq") } }
        sec_bind(f, s, f.ast.b.d[p], secret, x)
        return
    }
    if (k == P_LIT() || k == P_RANGE()) && secret != 0 { sec_say(f, s, p, "this pattern", "compare with crypto.constant_time_eq") ; return }
    if k == P_TUPLE() {
        for i in irange(0, list_len(f.ast, f.ast.a.d[p])) {
            let q = list_at(f.ast, f.ast.a.d[p], i)
            if x != 0 && f.ast.k.d[x] == N_TUPLE() { let y = list_at(f.ast, f.ast.a.d[x], i) ; sec_bind(f, s, q, sec_quiet(f, s, y), y) } else { sec_bind(f, s, q, secret, 0) }
        }
        return
    }
    if k == P_OR() { for j in irange(0, list_len(f.ast, f.ast.a.d[p])) { sec_bind(f, s, list_at(f.ast, f.ast.a.d[p], j), secret, 0) } ; return }
    if k == P_CTOR() {
        let d = sec_struct(f, f.ast.ty.d[p])
        for m in irange(0, list_len(f.ast, f.ast.b.d[p])) {
            let a = list_at(f.ast, f.ast.b.d[p], m)
            let one = if d != 0 && rk(f.ast.rf.d[a]) == RK_FIELD() { s.fi.d[field_rec(f, d, rnum(f.ast.rf.d[a]))] } else { secret }
            sec_bind(f, s, f.ast.a.d[a], one, 0)
        }
        return
    }
    if k == P_RUN() {
        for u in irange(0, list_len(f.ast, f.ast.a.d[p])) { sec_bind(f, s, list_at(f.ast, f.ast.a.d[p], u), secret, 0) }
        for w in irange(0, list_len(f.ast, f.ast.b.d[p])) { sec_bind(f, s, list_at(f.ast, f.ast.b.d[p], w), secret, 0) }
        if secret != 0 && rk(f.ast.rf.d[p]) == RK_LOCAL() { sec_local(f, s, rnum(f.ast.rf.d[p]), p) }
    }
}

// The value of x once more, without messages
fn sec_quiet(mut f: Front, mut s: Sec, x: int) -> int {
    let tell = s.tell
    s.tell = 0
    let r = sec_expr(f, s, x)
    s.tell = tell
    return r
}

// The pattern of a loop or closure over the elements of the sequence x: positions are public, pairs have a side each
fn sec_bind_seq(mut f: Front, mut s: Sec, p: int, x: int, secret: int) {
    if f.ast.k.d[p] == P_TUPLE() && list_len(f.ast, f.ast.a.d[p]) == 2 && f.ast.k.d[x] == N_CALL() && rk(f.ast.rf.d[x]) == RK_METHOD() {
        let d = rnum(f.ast.rf.d[x])
        let own = f.ast.a.d[f.ast.a.d[x]]
        let q = list_at(f.ast, f.ast.a.d[p], 0)
        let r = list_at(f.ast, f.ast.a.d[p], 1)
        if sec_core(f, d) && sec_is(f, d, "enumerate") { sec_bind(f, s, q, 0, 0) ; sec_bind_seq(f, s, r, own, sec_quiet(f, s, own)) ; return }
        if sec_core(f, d) && sec_is(f, d, "zip") {
            let other = f.ast.a.d[list_at(f.ast, f.ast.b.d[x], 0)]
            sec_bind_seq(f, s, q, own, sec_quiet(f, s, own))
            sec_bind_seq(f, s, r, other, sec_quiet(f, s, other))
            return
        }
    }
    sec_bind(f, s, p, secret, 0)
}

// ---- calls ---------------------------------------------------------------------------------------------------------------------------
fn sec_word(f: Front, d: int, words: str) -> bool {
    mut i = 0
    let t = f.nm.start.d[f.de.name.d[d]]
    let size = f.nm.size.d[f.de.name.d[d]]
    while i < len(words) {
        mut j = 0
        while i + j < len(words) && words[i + j] != 32 && j < size { if f.nm.text.d[t + j] == words[i + j] { j += 1 } else { break } }
        if j == size { if i + j >= len(words) { return true } ; if words[i + j] == 32 { return true } }
        while i < len(words) && words[i] != 32 { i += 1 }
        i += 1
    }
    return false
}

// Functions of the core whose time depends on lengths only, and those whose answer is public
fn SC_PUBLIC() -> str { return "len is_empty is_some is_none is_ok is_err size_of" }
fn sec_same_time(f: Front, d: int) -> bool {
    return sec_word(f, d, "first last get iter iter_mut enumerate zip rev chunks array_chunks simd_chunks remainder step_by skip take split_at windows collect copy to_vec to_list from new with_capacity") ||
        sec_word(f, d, "push extend append resize truncate clear reserve fill copy_from swap rotate_left rotate_right swap_bytes reverse_bits to_le_bytes to_be_bytes from_le_bytes from_be_bytes") ||
        sec_word(f, d, "wrapping from_bits widening_mul carrying_add borrowing_sub load store splat shuffle table_lookup select to_array map fold unwrap expect bytes run mrun text ptr text_ptr of cast add at xor flatten next len_mut")
}

// A closure gets a value: its own parameters, then its body
fn sec_closure(mut f: Front, mut s: Sec, x: int, secret: int, seq: int) -> int {
    let list = f.ast.a.d[x]
    for i in irange(0, list_len(f.ast, list)) {
        let p = f.ast.a.d[list_at(f.ast, list, i)]
        if seq != 0 && list_len(f.ast, list) == 1 { sec_bind_seq(f, s, p, seq, secret) } else { sec_bind(f, s, p, secret, 0) }
    }
    return sec_body_of(f, s, x)
}
fn sec_body_of(mut f: Front, mut s: Sec, x: int) -> int {
    let old = s.clonow
    s.clonow = x
    let r = sec_expr(f, s, f.ast.c.d[x])
    s.clonow = old
    if r != 0 && s.cres.d[x] == 0 { s.cres.d[x] = 1 ; s.again = 1 }
    return s.cres.d[x]
}

fn sec_reach(mut f: Front, mut s: Sec, d: int) {
    if s.seen.d[d] != 0 { return }
    s.seen.d[d] = 1
    ints_push(s.todo, d)
    s.again = 1
}

fn sec_call(mut f: Front, mut s: Sec, n: int) -> int {
    let r = f.ast.rf.d[n]
    let what = rk(r)
    let list = f.ast.b.d[n]
    let count = list_len(f.ast, list)
    let head = f.ast.a.d[n]
    if what == RK_NEW() || what == RK_VARIANT() {
        let d = if what == RK_NEW() { sec_struct(f, f.ast.ty.d[n]) } else { 0 }
        mut any = 0
        for i in irange(0, count) {
            let a = list_at(f.ast, list, i)
            let one = sec_expr(f, s, f.ast.a.d[a])
            any = bor(any, one)
            if one != 0 && d != 0 && d != s.holder && rk(f.ast.rf.d[a]) == RK_FIELD() {
                if sec_struct(f, f.de.pool.d[field_rec(f, d, rnum(f.ast.rf.d[a])) + FI_TYPE()]) == 0 { sec_field(s, field_rec(f, d, rnum(f.ast.rf.d[a]))) }
            }
        }
        return if d != 0 { 0 } else { any }
    }
    if what == RK_TYPE() {
        // A conversion of a number: the check stays where the value may not fit
        mut any2 = 0
        for i2 in irange(0, count) { any2 = bor(any2, sec_expr(f, s, f.ast.a.d[list_at(f.ast, list, i2)])) }
        if any2 != 0 && count == 1 && rnum(r) == 0 { sec_fits(f, s, n, f.ast.a.d[list_at(f.ast, list, 0)], sec_bare(f, f.ast.ty.d[n])) }
        return any2
    }
    if what == RK_CALLVAL() {
        mut any3 = 0
        mut x = head
        if f.ast.k.d[x] == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() { x = s.clo.d[rnum(f.ast.rf.d[x])] }
        if x != 0 && f.ast.k.d[x] == N_CLOSURE() {
            for i3 in irange(0, count) {
                let y = f.ast.a.d[list_at(f.ast, list, i3)]
                let one3 = sec_expr(f, s, y)
                if i3 < list_len(f.ast, f.ast.a.d[x]) { sec_bind(f, s, f.ast.a.d[list_at(f.ast, f.ast.a.d[x], i3)], one3, y) }
            }
            return s.cres.d[x]
        }
        for i4 in irange(0, count) { any3 = bor(any3, sec_expr(f, s, f.ast.a.d[list_at(f.ast, list, i4)])) }
        if any3 != 0 { sec_say(f, s, n, "a call of a function that is not known here", "call it by its name") }
        return any3
    }
    if what != RK_DECL() && what != RK_METHOD() {
        mut any4 = 0
        for i5 in irange(0, count) { any4 = bor(any4, sec_expr(f, s, f.ast.a.d[list_at(f.ast, list, i5)])) }
        return any4
    }
    let d2 = rnum(r)
    let own = if what == RK_METHOD() && f.ast.k.d[head] == N_FIELD() { f.ast.a.d[head] } else { 0 }
    let core = sec_core(f, d2)
    let inst = f.ast.k.d[head] == N_INST()
    let own2 = if own == 0 && what == RK_METHOD() && inst { f.ast.a.d[f.ast.a.d[head]] } else { own }
    mut any5 = 0
    mut mine = 0
    if own2 != 0 { mine = sec_expr(f, s, own2) ; any5 = mine }
    for i6 in irange(0, count) {
        let y6 = f.ast.a.d[list_at(f.ast, list, i6)]
        if f.ast.k.d[y6] == N_CLOSURE() {
            // What a function of the core gives to a closure are elements
            if sec_closure(f, s, y6, mine, own2) != 0 && core { any5 = 1 }
        } else { any5 = bor(any5, sec_expr(f, s, y6)) }
    }
    if sec_is(f, d2, "expose") && s.holder != 0 && pkg_of(f, d2) == 1 && f.de.mod.d[d2] == f.de.mod.d[s.holder] { return 0 }
    if core && sec_word(f, d2, SC_PUBLIC()) { return 0 }
    let writes = any5 != 0
    if core {
        if any5 == 0 { return 0 }
        if !sec_same_time(f, d2) {
            sec_say(f, s, n, "the time of this function", "it is not one of those whose time is the same for all values: use the operators that wrap, masks, or crypto.constant_time_eq")
            return 1
        }
        // What it changes: the object, and arguments with `mut`
        if own2 != 0 && sec_word(f, d2, "push extend append resize fill copy_from store swap") { sec_write(f, s, own2, n) }
        for i7 in irange(0, count) { let y7 = f.ast.a.d[list_at(f.ast, list, i7)] ; if f.ast.k.d[y7] == N_MUT() && !sec_is(f, d2, "of") { sec_write(f, s, y7, n) } }
        if sec_is(f, d2, "fold") { let y8 = f.ast.a.d[list_at(f.ast, list, 1)] ; if f.ast.k.d[y8] == N_CLOSURE() { sec_closure(f, s, y8, 1, 0) } }
        return 1
    }
    if dec_has(f.ast, f.de.node.d[d2], RF_EXTERN()) {
        // Native code is believed; what it may write is secret behind it
        // An int from native code is an answer: it worked, how much, where. Data has other types
        if writes { for i8 in irange(0, count) { let y9 = f.ast.a.d[list_at(f.ast, list, i8)] ; if f.ty.kind.d[sec_bare(f, seen_type(f, y9))] == K_PTR() { sec_write(f, s, y9, n) } } }
        return if sec_bare(f, f.ast.ty.d[n]) == TY_INT() { 0 } else { any5 }
    }
    // A function of its own: its parameters get the bits, and give back what it wrote
    sec_reach(f, s, d2)
    let first = info(f, d2, I_LOCALS())
    if own2 != 0 {
        if mine != 0 { sec_local(f, s, first, n) }
        if s.lo.d[first] != 0 && f.lo.mu.d[first] != 0 { sec_write(f, s, own2, n) }
    }
    for i9 in irange(0, count) {
        let a9 = list_at(f.ast, list, i9)
        let y10 = f.ast.a.d[a9]
        if rk(f.ast.rf.d[a9]) == RK_FIELD() {
            let v9 = first + rnum(f.ast.rf.d[a9])
            if f.ast.k.d[y10] == N_CLOSURE() { s.clo.d[v9] = y10 } else {
                if sec_quiet(f, s, y10) != 0 { sec_local(f, s, v9, n) }
                if s.lo.d[v9] != 0 && f.ast.k.d[y10] == N_MUT() { sec_write(f, s, y10, n) }
            }
        }
    }
    if sec_struct(f, f.ast.ty.d[n]) != 0 { return 0 }
    // Whether two secrets are equal is what the caller wants to know
    if sec_is(f, d2, "constant_time_eq") && f.de.mod.d[d2] == f.de.mod.d[s.holder] { return 0 }
    return s.res.d[d2]
}

// ---- operators -------------------------------------------------------------------------------------------------------------------------
// The secret number x goes into the type `to`: fine when every value fits
fn sec_fits(mut f: Front, mut s: Sec, n: int, x: int, to: int) {
    if !is_int_ty(to) || !is_int_ty(sec_bare(f, f.ast.ty.d[x])) { return }
    let from = sec_bare(f, f.ast.ty.d[x])
    if from == to && f.ast.k.d[x] != N_BIN() { return }
    let room = if is_signed_ty(to) { int_bits(to) - 1 } else { int_bits(to) }
    if sec_bits(f, x) <= room && (is_signed_ty(to) || sec_plus(f, x)) { return }
    sec_say(f, s, n, "the check of this conversion", "write T.wrapping(x), or a mask that shows that it fits: u8(x & 255)")
}

fn sec_number(f: Front, x: int) -> bool {
    let t = sec_bare(f, seen_type(f, x))
    return is_int_ty(t) || is_float_ty(t) || t == TY_BOOL() || t == TY_CHAR() || f.ty.kind.d[t] == K_SIMD()
}

fn sec_bin(mut f: Front, mut s: Sec, n: int) -> int {
    let op = f.ast.a.d[n]
    let x = f.ast.b.d[n]
    let y = f.ast.c.d[n]
    let a = sec_expr(f, s, x)
    let b = sec_expr(f, s, y)
    if op == OP_LAND() || op == OP_LOR() {
        if a != 0 { sec_say(f, s, n, "whether the right side is computed", "compute both sides and join them with & or |") }
        return bor(a, b)
    }
    if op == OP_ELSE() { return bor(a, b) }
    if bor(a, b) == 0 { return 0 }
    if op >= OP_EQ() && op <= OP_GE() {
        if !sec_number(f, x) || !sec_number(f, y) { sec_say(f, s, n, "where this comparison ends", "compare with crypto.constant_time_eq") }
        return 1
    }
    if op == OP_DIV() || op == OP_REM() { sec_say(f, s, n, "this division", "use shifts and masks, or a product with the inverse") ; return 1 }
    if op == OP_SHL() || op == OP_SHR() { if b != 0 { sec_say(f, s, n, "the count of this shift", "shift by constants and choose with masks") } ; return 1 }
    let t = sec_bare(f, f.ast.ty.d[n])
    if op == OP_ADD() || op == OP_SUB() || op == OP_MUL() {
        if is_int_ty(t) {
            if (t == TY_U64() && (op == OP_SUB() || sec_bits(f, n) > 64)) || (t != TY_U64() && sec_bits(f, n) > 63) {
                sec_say(f, s, n, "the check of this result", "write +% -% *%, which have no check")
            }
        }
        if f.ty.kind.d[t] == K_SIMD() { if is_int_ty(ty_head(f.ty, f.ty.a.d[t])) { sec_say(f, s, n, "the check of this result", "write +% -% *%, which have no check") } }
    }
    return 1
}

fn sec_assign(mut f: Front, mut s: Sec, n: int) {
    let p = f.ast.a.d[n]
    let op = f.ast.b.d[n]
    let x = f.ast.c.d[n]
    if op == 0 && f.ast.k.d[p] == N_TUPLE() && f.ast.k.d[x] == N_TUPLE() {
        for i in irange(0, list_len(f.ast, f.ast.a.d[p])) {
            let q = list_at(f.ast, f.ast.a.d[p], i)
            sec_expr(f, s, q)
            if sec_expr(f, s, list_at(f.ast, f.ast.a.d[x], i)) != 0 { sec_write(f, s, q, n) }
        }
        return
    }
    let old = sec_expr(f, s, p)
    let new = sec_expr(f, s, x)
    if new != 0 { sec_write(f, s, p, n) }
    if op == 0 || bor(old, new) == 0 { return }
    let t = sec_bare(f, f.ast.ty.d[p])
    if (op == OP_ADD() || op == OP_SUB() || op == OP_MUL()) && is_int_ty(t) { sec_say(f, s, n, "the check of this sum", "write x = x +% y, which has no check") }
    if op == OP_DIV() || op == OP_REM() { sec_say(f, s, n, "this division", "use shifts and masks, or a product with the inverse") }
    if (op == OP_SHL() || op == OP_SHR()) && new != 0 { sec_say(f, s, n, "the count of this shift", "shift by constants and choose with masks") }
    if (op == OP_AND() || op == OP_OR() || op == OP_XOR()) && new != 0 { sec_fits(f, s, n, x, t) }
}

// ---- expressions and statements ---------------------------------------------------------------------------------------------------------
fn sec_list(mut f: Front, mut s: Sec, list: int) -> int {
    mut any = 0
    for i in irange(0, list_len(f.ast, list)) { any = bor(any, sec_expr(f, s, list_at(f.ast, list, i))) }
    return any
}

fn sec_condition(mut f: Front, mut s: Sec, x: int, what: str) {
    if sec_expr(f, s, x) != 0 { sec_say(f, s, x, what, "compute both values and choose with a mask: (a & m) | (b & ~m)") }
}

fn sec_expr(mut f: Front, mut s: Sec, n: int) -> int {
    if n == 0 { return 0 }
    let r = sec_plain(f, s, n)
    if r != 0 {
        // Conversions that are checked
        mut cv = f.ast.cv.d[n] & 0xffffffff
        while cv != 0 { if (cv & 255) == CV_NARROW() { sec_fits(f, s, n, n, sec_bare(f, seen_type(f, n))) } ; cv = cv >> 8 }
    }
    return r
}

fn sec_plain(mut f: Front, mut s: Sec, n: int) -> int {
    let k = f.ast.k.d[n]
    let a = f.ast.a.d[n]
    let b = f.ast.b.d[n]
    let c = f.ast.c.d[n]
    let r = f.ast.rf.d[n]
    if k == N_NAME() {
        if rk(r) != RK_LOCAL() { return 0 }
        let d = sec_struct(f, f.lo.ty.d[rnum(r)])
        if d != 0 { return sec_fields(f, s, d, 0) }
        return s.lo.d[rnum(r)]
    }
    if k <= N_UNIT() || k == N_HOLE() || k == N_ERROR() || k == N_INST() || k == N_BREAK() || k == N_CONTINUE() { if k == N_BREAK() { return sec_expr(f, s, b) } ; return 0 }
    if k == N_FIELD() || k == N_TUPAT() {
        if a == 0 || rk(r) != RK_FIELD() { return 0 }
        let d2 = sec_struct(f, f.ast.ty.d[a])
        let base = sec_expr(f, s, a)
        if d2 == 0 { return base }
        let rec = field_rec(f, d2, rnum(r))
        if d2 == s.holder { return b2i(name_is(f.nm, f.de.pool.d[rec + FI_NAME()], "value")) }
        let inner = sec_struct(f, f.ast.ty.d[n])
        if inner != 0 { return sec_fields(f, s, inner, 0) }
        return s.fi.d[rec]
    }
    if k == N_CALL() { return sec_call(f, s, n) }
    if k == N_INDEX() {
        let base2 = sec_expr(f, s, a)
        for i in irange(0, list_len(f.ast, b)) { if sec_expr(f, s, list_at(f.ast, b, i)) != 0 { sec_say(f, s, n, "the place in memory", "read all places and choose with a mask, or look up in a register: v.table_lookup(index)") } }
        return base2
    }
    if k == N_RANGE() { return bor(sec_expr(f, s, a), sec_expr(f, s, b)) }
    if k == N_FROMEND() || k == N_MUT() || k == N_TRY() || k == N_SPAWN() || k == N_ATTEMPT() || k == N_REGION() || k == N_DO() || k == N_DEFER() || k == N_SCOPE() || k == N_ARG() { return sec_expr(f, s, a) }
    if k == N_UN() {
        let one = sec_expr(f, s, b)
        if one != 0 && a == OP_NEG() && is_int_ty(sec_bare(f, f.ast.ty.d[n])) { if sec_bits(f, b) > 62 { sec_say(f, s, n, "the check of this result", "write 0 -% x, which has no check") } }
        return one
    }
    if k == N_BIN() { return sec_bin(f, s, n) }
    if k == N_CHAIN() {
        mut any = 0
        for j in irange(0, list_len(f.ast, a)) { if j % 2 == 0 { any = bor(any, sec_expr(f, s, list_at(f.ast, a, j))) } }
        if any != 0 { sec_say(f, s, n, "whether the right side is computed", "compare one by one and join the answers with &") }
        return any
    }
    if k == N_IS() { sec_bind(f, s, b, sec_expr(f, s, a), 0) ; return 0 }
    if k == N_LETCOND() { sec_bind(f, s, a, sec_expr(f, s, b), 0) ; return 0 }
    if k == N_IF() || k == N_CONST_IF() {
        if k == N_IF() { sec_condition(f, s, a, "this branch") }
        let yes = sec_expr(f, s, b)
        return bor(yes, sec_expr(f, s, c))
    }
    if k == N_MATCH() {
        let v = sec_expr(f, s, a)
        mut any2 = 0
        for m in irange(0, list_len(f.ast, b)) {
            let arm = list_at(f.ast, b, m)
            sec_bind(f, s, f.ast.a.d[arm], v, if f.ast.k.d[a] == N_TUPLE() { a } else { 0 })
            if f.ast.b.d[arm] != 0 { sec_condition(f, s, f.ast.b.d[arm], "this branch") }
            any2 = bor(any2, sec_expr(f, s, f.ast.c.d[arm]))
        }
        return any2
    }
    if k == N_BLOCK() { sec_list(f, s, a) ; return sec_expr(f, s, b) }
    if k == N_CLOSURE() { return sec_body_of(f, s, n) }
    if k == N_ARRAY() || k == N_TUPLE() { return sec_list(f, s, a) }
    if k == N_REPEAT() { if sec_expr(f, s, b) != 0 { sec_say(f, s, n, "this length", "lengths of secrets are public, their content must not decide about one") } ; return sec_expr(f, s, a) }
    if k == N_FSTR() {
        for q in irange(0, list_len(f.ast, a)) { let e = list_at(f.ast, a, q) ; if f.ast.k.d[e] == N_FMT() { if sec_expr(f, s, f.ast.a.d[e]) != 0 { sec_say(f, s, e, "the length of this text", "a secret is not written; expose() gives its value") } } }
        return 0
    }
    if k == N_LOOP() { return sec_expr(f, s, a) }
    if k == N_LET() {
        sec_bind(f, s, a, sec_expr(f, s, c), c)
        sec_expr(f, s, f.ast.d.d[n])
        return 0
    }
    if k == N_ASSIGN() { sec_assign(f, s, n) ; return 0 }
    if k == N_WHILE() { sec_condition(f, s, a, "the number of rounds") ; sec_expr(f, s, c) ; return 0 }
    if k == N_FOR() {
        let one2 = sec_expr(f, s, b)
        if f.ast.k.d[b] == N_RANGE() { if one2 != 0 { sec_say(f, s, b, "the number of rounds", "let the loop run to a public limit") } ; sec_bind(f, s, a, one2, 0) }
        else { sec_bind_seq(f, s, a, if f.ast.k.d[b] == N_MUT() { f.ast.a.d[b] } else { b }, one2) }
        // What the body writes into the elements is written into the sequence
        sec_expr(f, s, c)
        if f.ast.k.d[b] == N_MUT() { if sec_pattern_secret(f, s, a) { sec_write(f, s, f.ast.a.d[b], n) } }
        return 0
    }
    if k == N_RETURN() {
        if sec_expr(f, s, a) != 0 {
            if s.clonow != 0 { if s.cres.d[s.clonow] == 0 { s.cres.d[s.clonow] = 1 ; s.again = 1 } } else { sec_result(s) }
        }
        return 0
    }
    if k == N_ASSERT() { sec_condition(f, s, a, "this assertion") ; return 0 }
    return 0
}

fn sec_result(mut s: Sec) { if s.res.d[s.fnow] == 0 { s.res.d[s.fnow] = 1 ; s.again = 1 } }

// Is one of the names of the pattern secret?
fn sec_pattern_secret(f: Front, s: Sec, p: int) -> bool {
    let k = f.ast.k.d[p]
    if k == P_BIND() && rk(f.ast.rf.d[p]) == RK_LOCAL() { return s.lo.d[rnum(f.ast.rf.d[p])] != 0 }
    if k == P_TUPLE() { for i in irange(0, list_len(f.ast, f.ast.a.d[p])) { if sec_pattern_secret(f, s, list_at(f.ast, f.ast.a.d[p], i)) { return true } } }
    return false
}

// ---- the program ----------------------------------------------------------------------------------------------------------------------------
fn sec_function(mut f: Front, mut s: Sec, d: int) {
    s.fnow = d
    s.clonow = 0
    let node = f.de.node.d[d]
    let list = dec(f.ast, node, R_CLAUSES())
    for i in irange(0, list_len(f.ast, list)) {
        let cl = list_at(f.ast, list, i)
        if f.ast.a.d[cl] == CL_REQUIRES() { sec_condition(f, s, f.ast.c.d[cl], "this condition") }
    }
    if sec_expr(f, s, dec(f.ast, node, R_BODY())) != 0 { sec_result(s) }
}

// Behind the checker, when it found no mistake: every function that takes a Secret, and whatever gets something secret from it
fn secret_check(mut f: Front) {
    mut holder = 0
    for h in irange(1, f.de.kind.n) {
        if f.de.kind.d[h] == D_STRUCT() && pkg_of(f, h) == 1 { if sec_is(f, h, "Secret") && !sec_core(f, h) { holder = h } }
    }
    sec_variable(f)
    if holder == 0 || f.dg.errors.n > 0 { return }
    sec_notes(f, holder)
    let nl = f.lo.name.n
    let nd = f.de.kind.n
    let nn = f.ast.k.n
    mut s = Sec { lo: sec_zeros(nl), from: sec_zeros(nl), alias: sec_zeros(nl), clo: sec_zeros(nl), fi: sec_zeros(f.de.pool.n), res: sec_zeros(nd), seen: sec_zeros(nd), todo: ints_new(64),
                  told: sec_zeros(nn), cres: sec_zeros(nn), fnow: 0, clonow: 0, again: 0, tell: 0, holder: holder }
    for d in irange(1, nd) {
        if f.de.kind.d[d] == D_FN() && f.de.state.d[d] == 4 && dec(f.ast, f.de.node.d[d], R_BODY()) != 0 {
            let pars = info(f, d, I_PARAMS())
            mut takes = false
            for i in irange(0, tl_len(f.ty, pars)) { if sec_holds(f, s, tl_at(f.ty, pars, i), 0) { takes = true } }
            if takes { sec_reach(f, s, d) }
        }
    }
    s.again = 1
    mut rounds = 0
    while s.again != 0 && rounds < 200 {
        s.again = 0
        rounds += 1
        mut j = 0
        while j < s.todo.n { sec_visit(f, s, s.todo.d[j]) ; j += 1 }
    }
    s.tell = 1
    for m in irange(0, s.todo.n) { sec_visit(f, s, s.todo.d[m]) }
    say_end(f)
}

fn sec_visit(mut f: Front, mut s: Sec, d: int) {
    if f.de.state.d[d] != 4 || dec(f.ast, f.de.node.d[d], R_BODY()) == 0 { return }
    // The exception holds for the function itself, not for those that it calls
    let tell = s.tell
    if has_flag(f, d, DF_VARTIME()) { s.tell = 0 }
    sec_function(f, s, d)
    s.tell = tell
}

// The exceptions are shown where a program uses them
fn sec_variable(mut f: Front) {
    for n in irange(f.src.own, f.ast.k.n) {
        if f.ast.k.d[n] == N_CALL() && (rk(f.ast.rf.d[n]) == RK_DECL() || rk(f.ast.rf.d[n]) == RK_METHOD()) {
            let d = rnum(f.ast.rf.d[n])
            if has_flag(f, d, DF_VARTIME()) && sec_file_mine(f, file_of(f, f.ast.at.d[n])) {
                let x = err(f, SC_NOTE(), f.ast.at.d[n], f.ast.to.d[n])
                say(f, "the time of `") ; say_name(f, f.de.name.d[d]) ; say(f, "` depends on its secret: ")
                let a = attr_find(f, d, word(f, WD_ATTR() + AT_VARTIME()))
                if a != 0 { let w = f.ast.a.d[list_at(f.ast, f.ast.b.d[a], 0)] ; put_slice(f.dg.text, f.src.lits.d, f.ast.a.d[w], f.ast.b.d[w]) }
            }
        }
    }
    say_end(f)
}

// Is x derived from `s.expose()`: direct exposure, part/element, single-expr block, arithmetic/bitwise/unop, f-string, conversion, or projection?
fn sec_exposed(f: Front, holder: int, x: int, depth: int) -> bool {
    if x == 0 || depth > 8 { return false }
    let k = f.ast.k.d[x]
    let r = f.ast.rf.d[x]
    if k == N_NAME() && rk(r) == RK_LOCAL() { return sec_exposed(f, holder, let_value(f, rnum(r)), depth + 1) }
    if k == N_INDEX() { return sec_exposed(f, holder, f.ast.a.d[x], depth + 1) }
    if k == N_BLOCK() && f.ast.a.d[x] == 0 { return sec_exposed(f, holder, f.ast.b.d[x], depth + 1) }
    if k == N_UN() { return sec_exposed(f, holder, f.ast.b.d[x], depth + 1) }
    if k == N_BIN() && f.ast.rf.d[x] == 0 {
        return sec_exposed(f, holder, f.ast.b.d[x], depth + 1) || sec_exposed(f, holder, f.ast.c.d[x], depth + 1)
    }
    if k == N_FSTR() {
        for q in irange(0, list_len(f.ast, f.ast.a.d[x])) {
            let e = list_at(f.ast, f.ast.a.d[x], q)
            if f.ast.k.d[e] == N_FMT() && sec_exposed(f, holder, f.ast.a.d[e], depth + 1) { return true }
        }
        return false
    }
    if k != N_CALL() { return false }
    if rk(r) == RK_TYPE() && list_len(f.ast, f.ast.b.d[x]) == 1 {
        return sec_exposed(f, holder, f.ast.a.d[list_at(f.ast, f.ast.b.d[x], 0)], depth + 1)
    }
    if rk(r) != RK_METHOD() || f.ast.k.d[f.ast.a.d[x]] != N_FIELD() { return false }
    let d = rnum(r)
    if sec_is(f, d, "expose") && f.de.mod.d[d] == f.de.mod.d[holder] { return true }
    if sec_word(f, d, "bytes trim to_string to_hex to_base64 clone copy slice first last") {
        return sec_exposed(f, holder, f.ast.a.d[f.ast.a.d[x]], depth + 1)
    }
    return false
}

fn sec_in_test(f: Front, at: int) -> bool {
    for i in irange(0, f.ix.tests.n) { let n = f.de.node.d[f.ix.tests.d[i]] ; if at >= f.ast.at.d[n] && at < f.ast.to.d[n] { return true } }
    return false
}

fn sec_note(mut f: Front, n: int) -> int {
    let x = err(f, SC_EXPOSED(), f.ast.at.d[n], f.ast.to.d[n])
    say(f, "the time tells something about the secret")
    return x
}

fn sec_leak_call(f: Front, n: int, holder: int) -> bool {
    if f.ast.k.d[n] != N_CALL() { return false }
    let r = f.ast.rf.d[n]
    if rk(r) != RK_DECL() && rk(r) != RK_METHOD() { return false }
    let d = rnum(r)
    if !sec_word(f, d, "print eprint panic write_text write_bytes append_text append_bytes") { return false }
    let list = f.ast.b.d[n]
    for i in irange(0, list_len(f.ast, list)) {
        if sec_exposed(f, holder, f.ast.a.d[list_at(f.ast, list, i)], 0) { return true }
    }
    return false
}

// What a program does with the value of a Secret is its own affair, but a comparison, a branch, an index,
// formatting, output sinks, division, shift, and short-circuit operators on exposed secrets get a note
fn sec_notes(mut f: Front, holder: int) {
    for n in irange(f.src.own, f.ast.k.n) {
        let k = f.ast.k.d[n]
        if f.ast.ty.d[n] == TY_ERR() { continue }
        if !sec_file_mine(f, file_of(f, f.ast.at.d[n])) || sec_in_test(f, f.ast.at.d[n]) { continue }
        if k == N_FSTR() {
            for q in irange(0, list_len(f.ast, f.ast.a.d[n])) {
                let e = list_at(f.ast, f.ast.a.d[n], q)
                if f.ast.k.d[e] == N_FMT() && sec_exposed(f, holder, f.ast.a.d[e], 0) {
                    let x = err(f, SC_EXPOSED(), f.ast.at.d[n], f.ast.to.d[n])
                    say(f, "secret value is formatted into text; avoid leaking secrets to logs or strings")
                    break
                }
            }
            continue
        }
        if k == N_CALL() && sec_leak_call(f, n, holder) {
            let x = err(f, SC_EXPOSED(), f.ast.at.d[n], f.ast.to.d[n])
            say(f, "secret value is passed to output or storage; avoid leaking secrets")
            continue
        }
        if k == N_BIN() || k == N_INDEX() || k == N_IF() || k == N_WHILE() || k == N_MATCH() {
            let a = f.ast.a.d[n]
            let b = f.ast.b.d[n]
            let c = f.ast.c.d[n]
            mut shown = false
            if k == N_BIN() && f.ast.rf.d[n] == 0 {
                if a >= OP_EQ() && a <= OP_GE() { shown = sec_exposed(f, holder, b, 0) || sec_exposed(f, holder, c, 0) }
                else if a == OP_DIV() || a == OP_REM() { shown = sec_exposed(f, holder, b, 0) || sec_exposed(f, holder, c, 0) }
                else if a == OP_SHL() || a == OP_SHR() { shown = sec_exposed(f, holder, c, 0) }
                else if a == OP_LAND() || a == OP_LOR() { shown = sec_exposed(f, holder, b, 0) }
            }
            if k == N_INDEX() { for i in irange(0, list_len(f.ast, b)) { if sec_exposed(f, holder, list_at(f.ast, b, i), 0) { shown = true } } }
            if k == N_IF() || k == N_WHILE() || k == N_MATCH() { shown = sec_exposed(f, holder, a, 0) }
            if shown {
                let x = sec_note(f, if k == N_BIN() || k == N_INDEX() { n } else { a })
                if k == N_BIN() && a <= OP_NE() && !sec_number(f, b) && !sec_number(f, c) {
                    say(f, ": `constant_time_eq(a, b)` takes the same time for all values")
                    fix(f, x, f.ast.at.d[n], f.ast.to.d[n], 0)
                    if a == OP_NE() { say(f, "!") }
                    say(f, "crypto.constant_time_eq(")
                    say_source(f, f.ast.at.d[b], f.ast.to.d[b]) ; say(f, ", ") ; say_source(f, f.ast.at.d[c], f.ast.to.d[c]) ; say(f, ")")
                }
            }
        }
    }
    say_end(f)
}

fn sec_file_mine(f: Front, file: int) -> bool {
    for m in irange(0, f.modfile.n) { if f.modfile.d[m] == file { return f.ix.mpkg.d[m] != 1 } }
    return false
}
