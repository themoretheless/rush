// Messages about patterns, and the missing cases of a match as arms that can be inserted.

fn msg_pattern(mut f: Front, mut c: Check, p: int, t: int, v: int, u: int) {
    let d = err_at(f, 321, p)
    f.dg.want.d[d] = t
    f.dg.got.d[d] = u
    if u == 0 { say(f, "this pattern does not fit") } else { say(f, "this pattern is for ") ; tell_a(f, u) }
    say(f, ", the value is ")
    tell_a(f, t)
    if v != 0 { why_node(f, d, v) ; say(f, "the value") }
    if is_opt(f, t) || is_res(f, t) {
        let inner = nom_arg(f, t, 0)
        mut fits = u != 0
        if fits { fits = ty_head(f.ty, u) == inner || (is_number(f, inner) && is_number(f, u)) }
        if fits {
            fix_node(f, d, p, 0)
            if is_opt(f, t) { say(f, "Some(") } else { say(f, "Ok(") }
            say_node(f, p)
            say(f, ")")
            return
        }
    }
    if is_text(f, t) && u == TY_CHAR() && f.ast.k.d[p] == P_LIT() {
        fix_node(f, d, p, 1)
        say_quote(f)
        say_source(f, f.ast.at.d[p] + 1, f.ast.to.d[p] - 1)
        say_quote(f)
        return
    }
    if f.ast.k.d[p] == P_LIT() && f.ty.kind.d[t] == K_NOM() {
        let x = f.ast.a.d[p]
        if f.ast.k.d[x] == N_STR() {
            // "gpu" => … on an enum with a variant Gpu
            let i = variant_like(f, f.ty.a.d[t], name_of(f.nm, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]))
            if i >= 0 { fix_node(f, d, p, 1) ; say_name(f, f.de.pool.d[variant_rec(f, f.ty.a.d[t], i) + VI_NAME()]) ; return }
        }
    }
    if f.ty.kind.d[t] == K_NOM() { why(f, d, decl_at(f, f.ty.a.d[t])) ; say_decl(f, f.ty.a.d[t]) }
    fix_node(f, d, p, 0)
    say(f, "_")
}

// [a, b] for a [T; 3]
fn msg_pat_size(mut f: Front, mut c: Check, p: int, t: int, count: int, size: int) {
    let d = err_at(f, 321, p)
    f.dg.want.d[d] = t
    say(f, "this pattern is for ")
    say_count(f, count, "element")
    say(f, ", ")
    tell_a(f, t)
    say(f, " has ")
    say_int(f, size)
    let to = f.ast.to.d[p] - 1
    if count > size { fix_node(f, d, p, 0) ; say(f, "[..]") ; return }
    fix(f, d, to, to, 0)
    if count > 0 { say(f, ", ") }
    say(f, "..")
}

fn msg_or_types(mut f: Front, mut c: Check, p: int, old: int, want: int, t: int) {
    let d = err_at(f, 324, p)
    f.dg.want.d[d] = want
    f.dg.got.d[d] = t
    tell_name(f, f.lo.name.d[old])
    say(f, " is ")
    tell_a(f, t)
    say(f, " here and ")
    tell_a(f, want)
    say(f, " in the first alternative; behind the pattern it can have only one type")
    why_node(f, d, f.lo.node.d[old])
    say(f, "the first alternative")
}

fn msg_or_names(mut f: Front, mut c: Check, p: int, name: int) {
    let d = err_at(f, 324, p)
    tell_name(f, name)
    say(f, " has no value when the first alternative matches: all alternatives give the same names")
    fix_node(f, d, p, 0)
    say(f, "_")
}

// Alternative q does not bind the variable x of the first one
fn msg_or_missing(mut f: Front, mut c: Check, q: int, first: int, x: int) {
    let d = err_at(f, 324, q)
    say(f, "this alternative gives no value to ")
    tell_name(f, f.lo.name.d[x])
    say(f, ": all alternatives give the same names")
    why_node(f, d, f.lo.node.d[x])
    say(f, "it gets one in the first alternative")
    fix_node(f, d, f.lo.node.d[x], 0)
    say(f, "_")
}

fn msg_bound_twice(mut f: Front, mut c: Check, p: int, name: int, old: int) {
    let d = err_at(f, 325, p)
    tell_name(f, name)
    say(f, " stands twice in this pattern; a pattern does not compare")
    why_node(f, d, f.lo.node.d[old])
    say(f, "the first one; for equal values take another name and add `if ")
    tell_name(f, name)
    say(f, " == other`")
    fix_node(f, d, p, 0)
    say(f, "?other")
}

// Circle where Circle(r) is needed
fn msg_pat_fields(mut f: Front, mut c: Check, p: int, decl: int, i: int) {
    let d = err_at(f, 322, p)
    let r = variant_rec(f, decl, i)
    tell_name(f, f.de.pool.d[r + VI_NAME()])
    say(f, " has ")
    say_count(f, f.de.pool.d[r + VI_NFIELDS()], "part")
    why_node(f, d, f.de.pool.d[r + VI_NODE()])
    say(f, "declared here")
    fix_behind(f, d, p, 1)
    say(f, "(..)")
}

fn msg_no_variant(mut f: Front, mut c: Check, p: int, name: int, decl: int, at: int) {
    let to = at + f.nm.size.d[name]
    let like = variant_like(f, decl, name)
    if like < 0 { for i in irange(0, info(f, decl, I_NFIELDS())) { near_try(f, name, f.de.pool.d[variant_rec(f, decl, i) + VI_NAME()], 0, 0) } }
    let d = err(f, 322, at, to)
    tell_name(f, f.de.name.d[decl])
    say(f, " has no variant ")
    tell_name(f, name)
    why(f, d, decl_at(f, decl))
    say_decl(f, decl)
    if like >= 0 { fix(f, d, at, to, 1) ; say_name(f, f.de.pool.d[variant_rec(f, decl, like) + VI_NAME()]) ; return }
    near_say(f, d, at, to)
}

// "a" where a char is wanted
fn msg_char_text(mut f: Front, mut c: Check, x: int) {
    let d = err_at(f, 308, x)
    f.dg.want.d[d] = TY_CHAR()
    f.dg.got.d[d] = TY_STR()
    say(f, "a single character is written between single quotes")
    let at = f.ast.at.d[x]
    let to = f.ast.to.d[x]
    if f.src.text.d[at] != 34 || f.src.text.d[to - 1] != 34 || to - at < 3 { fix_node(f, d, x, 0) ; say(f, "?char") ; return }
    fix_node(f, d, x, 1)
    put(f.dg.text, 39)
    if to - at == 3 && f.src.text.d[at + 1] == 39 { put(f.dg.text, 92) }
    say_source(f, at + 1, to - 1)
    put(f.dg.text, 39)
}

fn msg_pat_tuple(mut f: Front, mut c: Check, p: int, t: int, v: int, n: int) {
    let d = err_at(f, 321, p)
    f.dg.want.d[d] = t
    if f.ty.kind.d[t] != K_TUPLE() {
        say(f, "this pattern takes ")
        say_int(f, n)
        say(f, " parts from a tuple, the value is ")
        tell_a(f, t)
    } else {
        say(f, "the tuple has ")
        say_count(f, tl_len(f.ty, f.ty.a.d[t]), "part")
        say(f, ", the pattern ")
        say_int(f, n)
    }
    if v != 0 { why_node(f, d, v) ; say(f, "the value, ") ; tell_a(f, t) }
    if f.ty.kind.d[t] != K_TUPLE() { fix_node(f, d, p, 0) ; say(f, "?name") ; return }
    let list = f.ast.a.d[p]
    fix_node(f, d, p, 0)
    say(f, "(")
    for i in irange(0, tl_len(f.ty, f.ty.a.d[t])) {
        if i > 0 { say(f, ", ") }
        if i < n { say_node(f, list_at(f.ast, list, i)) } else { say(f, "_") }
    }
    say(f, ")")
}

fn msg_pat_field(mut f: Front, mut c: Check, a: int, name: int, t: int, fields: int, nf: int) -> int {
    let at = f.ast.at.d[a]
    let to = at + f.nm.size.d[name]
    let k = part_renamed(f, fields, nf, name, at)
    if k >= 0 { return k }
    for i in irange(0, nf) { near_try(f, name, f.de.pool.d[fields + i * FI_SIZE() + FI_NAME()], 0, 0) }
    let d = err(f, 322, at, to)
    tell_ty(f, t)
    say(f, " has no part ")
    tell_name(f, name)
    if f.ty.kind.d[t] == K_NOM() { why(f, d, decl_at(f, f.ty.a.d[t])) ; say_decl(f, f.ty.a.d[t]) }
    near_say(f, d, at, to)
    return 0 - 1
}

// Too many patterns, or parts nobody mentions; c.pm.seen from `from` on says which parts are there
fn msg_pat_count(mut f: Front, mut c: Check, p: int, decl: int, fields: int, nf: int, from: int) {
    let args = f.ast.b.d[p]
    let n = list_len(f.ast, args)
    let d = err_at(f, 322, p)
    let inferred = f.ast.a.d[p] == 0
    if inferred { tell_name(f, f.de.name.d[decl]) } else { tell_node(f, f.ast.a.d[p]) }
    say(f, " has ")
    say_count(f, nf, "part")
    say(f, ", the pattern ")
    say_int(f, n)
    why(f, d, decl_at(f, decl))
    say_decl(f, decl)
    if n < nf {
        // The rest does not matter
        let end = f.ast.to.d[p] - 1
        if n == 0 && inferred { fix_node(f, d, p, 0) ; say(f, "{ .. }") ; return }
        if n == 0 { fix_node(f, d, p, 1) ; say_node(f, f.ast.a.d[p]) ; say(f, "(..)") ; return }
        let x = fix(f, d, end, end, 0)
        say(f, ", ..")
        fix_title(f, x)
        say(f, "the other parts do not matter")
        let y = fix(f, d, end, end, 0)
        for i in irange(0, nf) {
            if c.pm.seen.d[from + i] == 0 {
                say(f, ", ")
                let name = f.de.pool.d[fields + i * FI_SIZE() + FI_NAME()]
                if name != 0 { say_name(f, name) } else { say(f, "_") }
            }
        }
        fix_title(f, y)
        say(f, "all parts")
        return
    }
    fix(f, d, f.ast.to.d[list_at(f.ast, args, max2(nf - 1, 0))], f.ast.to.d[list_at(f.ast, args, n - 1)], 0)
}

// ---- match ----------------------------------------------------------------------------------------------------------------
fn msg_match_large(mut f: Front, mut c: Check, n: int) {
    let d = err(f, 323, f.ast.at.d[n], f.ast.at.d[n] + 5)
    say(f, "the arms of this match have too many combinations to find out whether a case is missing")
    let to = arm_place(f, n)
    fix(f, d, to, to, 0)
    say_arm_front(f, n)
    say(f, "_ => ?otherwise")
}

// Where a further arm goes: behind the last one
fn arm_place(f: Front, n: int) -> int {
    let arms = f.ast.b.d[n]
    let count = list_len(f.ast, arms)
    if count == 0 { return f.ast.to.d[n] - 1 }
    mut to = f.ast.to.d[list_at(f.ast, arms, count - 1)]
    // a comma that is there already
    mut p = to
    while p < f.ast.to.d[n] && f.src.text.d[p] == 32 { p += 1 }
    if f.src.text.d[p] == 44 { to = p + 1 }
    return to
}

// A new line with the indentation of the last arm, or a comma
fn say_arm_front(mut f: Front, n: int) {
    let arms = f.ast.b.d[n]
    let count = list_len(f.ast, arms)
    if count == 0 { say(f, " ") ; return }
    let last = f.ast.at.d[list_at(f.ast, arms, count - 1)]
    mut p = last - 1
    while p >= 0 && f.src.text.d[p] == 32 { p -= 1 }
    if p >= 0 && f.src.text.d[p] == 10 {
        put(f.dg.text, 10)
        for i in irange(p + 1, last) { put(f.dg.text, 32) }
        return
    }
    if f.src.text.d[arm_place(f, n) - 1] == 44 { say(f, " ") } else { say(f, ", ") }
}

// Rows of one pattern in c.pm.wit are the cases nobody catches
fn msg_missing(mut f: Front, mut c: Check, n: int, t: int, found: int) {
    let d = err(f, 323, f.ast.at.d[n], f.ast.at.d[n] + 5)
    f.dg.want.d[d] = t
    mut rest = false
    mut shown = 0
    for i in irange(0, found) { if pat_open(f, c.pm, c.pm.wit.d[i]) { rest = true } else { shown += 1 } }
    if shown == 0 {
        say(f, "this match has no arm for all the other values of ")
        tell_ty(f, t)
    } else {
        say(f, "this match has no arm for ")
        mut said = 0
        for j in irange(0, found) {
            if !pat_open(f, c.pm, c.pm.wit.d[j]) && said < 8 {
                if said > 0 { say(f, ", ") }
                said += 1
                say_pat(f, c.pm, c.pm.wit.d[j], 0)
            }
        }
        if shown > said || rest { say(f, " and more") }
    }
    if f.ty.kind.d[ty_head(f.ty, t)] == K_NOM() { why(f, d, decl_at(f, f.ty.a.d[ty_head(f.ty, t)])) ; say_decl(f, f.ty.a.d[ty_head(f.ty, t)]) }
    let at = arm_place(f, n)
    if shown > 0 {
        let x = fix(f, d, at, at, 0)
        for k in irange(0, found) {
            let w = c.pm.wit.d[k]
            if !pat_open(f, c.pm, w) {
                say_arm_front(f, n)
                say_pat(f, c.pm, w, 1)
                say(f, " => ?")
                say_arm_name(f, c.pm, w)
                if f.src.text.d[at - 1] == 44 && f.dg.text.n > 0 { say(f, ",") }
            }
        }
        if rest { say_arm_front(f, n) ; say(f, "_ => ?otherwise") }
        fix_title(f, x)
        say(f, "the missing arms")
    }
    if shown != 1 || rest {
        let y = fix(f, d, at, at, 0)
        say_arm_front(f, n)
        say(f, "_ => ?otherwise")
        fix_title(f, y)
        say(f, "one arm for the rest")
    }
}

// A name for the hole of an arm: the variant in small letters
fn say_arm_name(mut f: Front, m: Pats, x: int) {
    let ty = m.ty.d[x]
    if m.k.d[x] == PK_CON() && f.ty.kind.d[ty] == K_NOM() {
        let d = f.ty.a.d[ty]
        if f.de.kind.d[d] == D_ENUM() {
            let name = f.de.pool.d[variant_rec(f, d, m.a.d[x]) + VI_NAME()]
            for i in irange(0, f.nm.size.d[name]) { put(f.dg.text, small(f.nm.text.d[f.nm.start.d[name] + i])) }
            return
        }
    }
    say(f, "value")
}

// Is the case better written as `_`? Texts and numbers have too many values
fn pat_open(f: Front, m: Pats, x: int) -> bool {
    let k = m.k.d[x]
    if k == PK_WILD() || k == PK_VALUE() { return true }
    if k == PK_RANGE() {
        let t = m.ty.d[x]
        return m.a.d[x] == int_low(t) || m.b.d[x] == int_high(t)
    }
    return false
}

// A pattern of the table as text. names = 1: names for the parts that nobody looked at
fn say_pat(mut f: Front, m: Pats, x: int, names: int) {
    let k = m.k.d[x]
    let ty = m.ty.d[x]
    if k == PK_WILD() || k == PK_VALUE() { say(f, "_") ; return }
    if k == PK_RANGE() { say_pat_range(f, m.a.d[x], m.b.d[x], ty) ; return }
    let b = m.b.d[x]
    let n = m.n.d[x]
    if k == PK_OR() { for i in irange(0, n) { if i > 0 { say(f, " | ") } ; say_pat(f, m, m.args.d[b + i], names) } ; return }
    if k == PK_RUN() {
        say(f, "[")
        for j in irange(0, n) { if j > 0 { say(f, ", ") } ; say_pat(f, m, m.args.d[b + j], names) }
        if m.a.d[x] >= 0 { if n > 0 { say(f, ", ") } ; say(f, "..") }
        say(f, "]")
        return
    }
    if ty == TY_BOOL() { if m.a.d[x] == 1 { say(f, "true") } else { say(f, "false") } ; return }
    if f.ty.kind.d[ty] == K_NOM() {
        let d = f.ty.a.d[ty]
        mut first = info(f, d, I_FIELDS())
        if f.de.kind.d[d] == D_ENUM() {
            let r = variant_rec(f, d, m.a.d[x])
            say_name(f, f.de.pool.d[r + VI_NAME()])
            first = f.de.pool.d[r + VI_FIELDS()]
            if n == 0 { return }
        } else { say_name(f, f.de.name.d[d]) }
        say_pat_parts(f, m, x, first, names)
        return
    }
    say(f, "(")
    for q in irange(0, n) { if q > 0 { say(f, ", ") } ; say_pat(f, m, m.args.d[b + q], names) }
    say(f, ")")
}

fn say_pat_parts(mut f: Front, m: Pats, x: int, first: int, names: int) {
    let b = m.b.d[x]
    let n = m.n.d[x]
    mut blank = true
    for i in irange(0, n) { if m.k.d[m.args.d[b + i]] != PK_WILD() { blank = false } }
    if blank && (names == 0 || n > 4) { say(f, "(..)") ; return }
    say(f, "(")
    for j in irange(0, n) {
        if j > 0 { say(f, ", ") }
        let p = m.args.d[b + j]
        let name = f.de.pool.d[first + j * FI_SIZE() + FI_NAME()]
        if m.k.d[p] == PK_WILD() && names == 1 && name != 0 { say_name(f, name) } else { say_pat(f, m, p, 0) }
    }
    say(f, ")")
}

fn say_pat_range(mut f: Front, a: int, b: int, ty: int) {
    if a == int_low(ty) && b == int_high(ty) { say(f, "_") ; return }
    say_pat_value(f, a, ty)
    if a == b { return }
    say(f, "..=")
    say_pat_value(f, b, ty)
}

fn say_pat_value(mut f: Front, v: int, ty: int) {
    if ty == TY_CHAR() {
        if v > 32 && v < 127 && v != 39 && v != 92 { put(f.dg.text, 39) ; put(f.dg.text, v) ; put(f.dg.text, 39) ; return }
        put(f.dg.text, 39)
        put(f.dg.text, 92)
        put(f.dg.text, 117)
        put(f.dg.text, 123)
        mut digits = 2
        while digits < 6 && (v >> (digits * 4)) != 0 { digits += 1 }
        put_hex(f.dg.text, v, digits)
        put(f.dg.text, 125)
        put(f.dg.text, 39)
        return
    }
    if ty == TY_U64() {
        // u64 is kept shifted by 2^63
        let u = v ^ (1 << 63)
        if u < 0 { say(f, "0x") ; put_hex(f.dg.text, u, 16) } else { say_int(f, u) }
        return
    }
    say_int(f, v)
}

// `x is Some(v)`: names bound here would have no value when the answer is no
fn msg_is_names(mut f: Front, mut c: Check, n: int, from: int) {
    let v = f.lo.node.d[from]
    let d = err_at(f, 322, v)
    say(f, "`is` only asks; ")
    tell_name(f, f.lo.name.d[from])
    say(f, " would have no value when the answer is no")
    let x = fix_node(f, d, v, 0)
    say(f, "_")
    fix_title(f, x)
    say(f, "only ask")
    let y = fix_node(f, d, n, 0)
    say(f, "let ")
    say_node(f, f.ast.b.d[n])
    say(f, " = ")
    say_node(f, f.ast.a.d[n])
    fix_title(f, y)
    say(f, "in the condition of an `if` or `while`: the names have values in its block")
}

// n = the let, for or closure, p = its pattern, which does not match every value of type t
fn msg_refutable(mut f: Front, mut c: Check, n: int, p: int, t: int) {
    if ty_head(f.ty, t) == TY_ERR() || f.ast.ty.d[p] == TY_ERR() { return }
    let d = err_at(f, 325, p)
    say(f, "this pattern does not match every ")
    tell_ty(f, t)
    if f.ast.k.d[n] == N_LET() {
        let x = fix_behind(f, d, n, 0)
        say(f, " else { return }")
        fix_title(f, x)
        say(f, "what happens for the others; the block must leave")
        return
    }
    why_node(f, d, p)
    if f.ast.k.d[n] == N_FOR() { say(f, "write a name here and a `match` or `if let` in the loop") } else { say(f, "write a name here and a `match` in the closure") }
    fix_node(f, d, p, 0)
    say(f, "value")
}
