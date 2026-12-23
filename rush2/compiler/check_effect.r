// Effects (spec 5.1): what a function does besides its result, found from the functions its text names.
//
// While bodies are read, use_decl leaves an edge for every name of a function: who names it, what, where, inside of which closure.
// Functions with type parameters count for every set of types that is put in: instances() follows the calls of generic functions and
// reads the bodies of the library that are reached through traits; f.ix.se.links tells which instance calls which.
// Then the bits run backwards over edges and links, from the functions that begin an effect to everybody who names them, and the rights
// (outer effects with their argument: a constant, a parameter, something computed) run the same way as lists.
//
// Results: I_EFFECTS of every function that was read, bits EF_*. I_RIGHTS: start of a list in de.pool, count and then quadruples
// (bit, RT_*, text as a name or number of the parameter, node).

fn RT_ALL() -> int { return 0 }        // no argument: everything of its kind
fn RT_TEXT() -> int { return 1 }       // a constant
fn RT_PARAM() -> int { return 2 }      // the value of a parameter
fn RT_OPEN() -> int { return 3 }       // computed: compared when it is opened

fn EDGE_SIZE() -> int { return 4 }     // caller, callee, node, closure * 2 + 1 inside of a clause of a contract
fn DROP_SIZE() -> int { return 6 }     // node, declaration around it, edges from..to and closures from..to of the whole expression

struct Effects {
    bits: Ints, cut: Ints,             // of each declaration, behind them of each instance; bits that do not come in from outside
    head: Ints, enext: Ints, efrom: Ints, eto: Ints, eat: Ints, // edges that lead to a thing: first one, next one, who names it, what, node (or 0 - 1 - number of the link)
    vhead: Ints, vnext: Ints, vbits: Ints, vedge: Ints, // for each thing the edges through which its bits came first
    work: Ints, waits: Ints,           // things whose bits have changed; 1 = it is in `work`
    rhead: Ints, rnext: Ints, rbit: Ints, rkind: Ints, rval: Ints, rnode: Ints, // rights of declarations, from 1 on
    base: int                          // number of declarations
}

fn eff_new(n: int, base: int) -> Effects {
    mut e = Effects { bits: ints_new(n + 8), cut: ints_new(n + 8), head: ints_new(n + 8), enext: ints_new(1024), efrom: ints_new(1024), eto: ints_new(1024), eat: ints_new(1024),
                      vhead: ints_new(n + 8), vnext: ints_new(256), vbits: ints_new(256), vedge: ints_new(256),
                      work: ints_new(256), waits: ints_new(n + 8), rhead: ints_new(base + 8), rnext: ints_new(64), rbit: ints_new(64), rkind: ints_new(64),
                      rval: ints_new(64), rnode: ints_new(64), base: base }
    for i in irange(0, n + 1) { ints_push(e.bits, 0) ; ints_push(e.cut, 0) ; ints_push(e.head, 0 - 1) ; ints_push(e.vhead, 0 - 1) ; ints_push(e.waits, 0) }
    for j in irange(0, base + 1) { ints_push(e.rhead, 0) }
    ints_push(e.rnext, 0) ; ints_push(e.rbit, 0) ; ints_push(e.rkind, 0) ; ints_push(e.rval, 0) ; ints_push(e.rnode, 0)
    return e
}

// ---- names of effects ---------------------------------------------------------------------------------------------------------
// Words of effects in the order of their bits
fn effect_words() -> str { return "fs.read fs.write net proc env time rand term gpu shared listen mcp edit deps waits native" }

fn say_effect(mut f: Front, bit: int) {
    mut k = 0
    mut b = bit
    while b > 1 { b = b >> 1 ; k += 1 }
    let s = effect_words()
    mut i = 0
    while k > 0 && i < len(s) { if s[i] == 32 { k -= 1 } ; i += 1 }
    while i < len(s) && s[i] != 32 { put(f.dg.text, s[i]) ; i += 1 }
}

// The bit of the effect that the path p names, 0 = there is none of this name
fn effect_bit(mut f: Front, p: int) -> int {
    let at = f.ast.at.d[p]
    let size = f.ast.to.d[p] - at
    let s = effect_words()
    if size > 4 && f.src.text.d[at] == 109 && f.src.text.d[at + 1] == 99 && f.src.text.d[at + 2] == 112 && f.src.text.d[at + 3] == 46 { return EF_MCP() }
    mut i = 0
    mut bit = 1
    while i < len(s) {
        mut j = 0
        while i + j < len(s) && s[i + j] != 32 && j < size { if f.src.text.d[at + j] == s[i + j] { j += 1 } else { break } }
        mut end = i + j >= len(s)
        if !end { end = s[i + j] == 32 }
        if end && j == size { return bit }
        while i < len(s) && s[i] != 32 { i += 1 }
        i += 1
        bit = bit * 2
    }
    return 0
}

fn clause_uses(f: Front, d: int) -> int {
    let k = f.de.kind.d[d]
    if k != D_FN() && k != D_TEST() && k != D_BENCH() { return 0 }
    let list = dec(f.ast, f.de.node.d[d], R_CLAUSES())
    for i in irange(0, list_len(f.ast, list)) { if f.ast.a.d[list_at(f.ast, list, i)] == CL_USES() { return list_at(f.ast, list, i) } }
    return 0
}

// ---- rights -----------------------------------------------------------------------------------------------------------------------
// One more right of declaration d; false = it has it already. More than 60 of a kind: they are computed
fn right_add(mut e: Effects, d: int, bit: int, kind: int, val: int, node: int) -> bool {
    mut r = e.rhead.d[d]
    mut n = 0
    while r != 0 {
        if e.rbit.d[r] == bit {
            if e.rkind.d[r] == kind && (e.rval.d[r] == val || kind == RT_ALL() || (kind == RT_OPEN() && val == 0)) { return false }
            n += 1
        }
        r = e.rnext.d[r]
    }
    if n >= 60 && kind != RT_OPEN() { return right_add(e, d, bit, RT_OPEN(), 0, node) }
    ints_push(e.rnext, e.rhead.d[d])
    ints_push(e.rbit, bit)
    ints_push(e.rkind, kind)
    ints_push(e.rval, val)
    ints_push(e.rnode, node)
    e.rhead.d[d] = e.rnext.n - 1
    return true
}

// What the expression x of a body or clause of d is for a right: RT_* + 4 * (text as a name | parameter)
fn right_value(mut f: Front, d: int, x: int) -> int {
    let k = f.ast.k.d[x]
    if k == N_STR() { return RT_TEXT() + 4 * name_of(f.nm, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]) }
    let r = f.ast.rf.d[x]
    if k == N_NAME() && r == 0 {
        // In a clause: a parameter by its name
        for i in irange(0, info(f, d, I_NPAR())) { if f.ast.a.d[param_node(f, d, i)] == f.ast.a.d[x] { return RT_PARAM() + 4 * i } }
    }
    if k == N_NAME() && rk(r) == RK_LOCAL() {
        let v = rnum(r)
        let i2 = v - info(f, d, I_LOCALS())
        if f.lo.kind.d[v] == LK_PARAM() && f.lo.mu.d[v] == 0 && i2 >= 0 && i2 < info(f, d, I_NPAR()) { return RT_PARAM() + 4 * i2 }
    }
    // Constants, names of texts, f-strings. What is known of a computed text is its beginning
    mut b = bytes_new(64)
    let whole = text_seen(f, d, x, b, 0)
    if whole { return RT_TEXT() + 4 * name_of(f.nm, b.d, 0, b.n) }
    if b.n > 0 { return RT_OPEN() + 4 * name_of(f.nm, b.d, 0, b.n) }
    return RT_OPEN()
}

// The effect that a clause of d names in x: bit, and in `out` kind and value. A host and a port are one text
// The right for the host v at the port w. Two parameters are kept as host + 1024 * (port + 1); where only one of the two is known the place is
// computed, and compared when it is opened
fn right_port(mut f: Front, v: int, w: int) -> int {
    let known = (w & 3) == RT_TEXT()
    if known { if name_is(f.nm, w >> 2, "443") { return v } }
    if (v & 3) == RT_PARAM() && (w & 3) == RT_PARAM() { return v + 4096 * ((w >> 2) + 1) }
    if (v & 3) != RT_TEXT() || !known { return RT_OPEN() }
    mut b = bytes_new(64)
    put_name(b, f.nm, v >> 2)
    put(b, 58)
    put_name(b, f.nm, w >> 2)
    return RT_TEXT() + 4 * name_of(f.nm, b.d, 0, b.n)
}

fn right_named(mut f: Front, d: int, x: int, mut out: Ints) -> int {
    mut p = x
    mut list = 0
    if f.ast.k.d[x] == N_CALL() { p = f.ast.a.d[x] ; list = f.ast.b.d[x] }
    let bit = effect_bit(f, p)
    out.n = 0
    if bit == EF_MCP() && f.ast.to.d[p] - f.ast.at.d[p] > 4 {
        ints_push(out, RT_TEXT())
        ints_push(out, name_of(f.nm, f.src.text.d, f.ast.at.d[p] + 4, f.ast.to.d[p] - f.ast.at.d[p] - 4))
        return bit
    }
    let count = list_len(f.ast, list)
    if count == 0 { ints_push(out, RT_ALL()) ; ints_push(out, 0) ; return bit }
    mut v = right_value(f, d, f.ast.a.d[list_at(f.ast, list, 0)])
    if count > 1 { v = right_port(f, v, right_value(f, d, f.ast.a.d[list_at(f.ast, list, 1)])) }
    ints_push(out, v & 3)
    ints_push(out, v >> 2)
    return bit
}

// The argument for parameter i in the call n of g, 0 = it is not written there
fn arg_for(f: Front, n: int, i: int) -> int {
    if f.ast.k.d[n] != N_CALL() { return 0 }
    let h = f.ast.a.d[n]
    if rk(f.ast.rf.d[n]) == RK_METHOD() && i == 0 { return f.ast.a.d[h] }
    let list = f.ast.b.d[n]
    for j in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, j)
        if f.ast.rf.d[a] == ref_make(RK_FIELD(), i) { return f.ast.a.d[a] }
    }
    return 0
}

// What the call n of g in d gives to parameter i, its default when nothing is written there
fn right_passed(mut f: Front, d: int, g: int, n: int, i: int) -> int {
    if n <= 0 { return RT_OPEN() }
    mut x = arg_for(f, n, i)
    if x == 0 && f.ast.k.d[n] == N_CALL() { x = f.ast.c.d[param_node(f, g, i)] }
    if x == 0 { return RT_OPEN() }
    return right_value(f, d, x)
}

// The rights of g reach d, whose text names g in node n. true = d has a new one
fn rights_pass(mut f: Front, mut e: Effects, d: int, g: int, n: int) -> bool {
    mut r = e.rhead.d[g]
    mut fresh1 = false
    while r != 0 {
        mut kind = e.rkind.d[r]
        mut val = e.rval.d[r]
        if kind == RT_PARAM() {
            let port = val / 1024
            mut v = right_passed(f, d, g, n, val & 1023)
            if port > 0 { v = right_port(f, v, right_passed(f, d, g, n, port - 1)) }
            kind = v & 3
            val = v >> 2
        }
        if e.rbit.d[r] == EF_NET() && val != 0 && (kind == RT_TEXT() || kind == RT_OPEN()) {
            let host = url_host(f, val, kind == RT_TEXT())
            if host > 0 { kind = RT_TEXT() ; val = host }
        }
        if right_add(e, d, e.rbit.d[r], kind, val, n) { fresh1 = true }
        r = e.rnext.d[r]
    }
    return fresh1
}

// ---- where effects begin ---------------------------------------------------------------------------------------------------------------
// Native code says what it does, and is believed; what a program writes behind `uses` is a promise that is tested
fn effect_begin(mut f: Front, mut e: Effects, d: int, mut out: Ints) {
    if f.de.kind.d[d] != D_FN() { return }
    let p = pkg_of(f, d)
    let ext = dec_has(f.ast, f.de.node.d[d], RF_EXTERN())
    let cl = clause_uses(f, d)
    if cl == 0 {
        if ext && p != 1 { e.bits.d[d] = EF_NATIVE() ; right_add(e, d, EF_NATIVE(), RT_ALL(), 0, f.de.node.d[d]) }
        return
    }
    if !ext && !is_native(f, p) { return }
    e.cut.d[d] = EF_OUTER()
    let list = f.ast.c.d[cl]
    mut bits = 0
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        let bit = right_named(f, d, x, out)
        bits = bor(bits, bit)
        if (bit & EF_OUTER()) != 0 { right_add(e, d, bit, out.d[0], out.d[1], x) }
    }
    e.bits.d[d] = bits
}

fn EF_OUTER() -> int { return 48159 }   // fs.read fs.write net proc env listen mcp edit deps native

// ---- the way back from a function to those who name it --------------------------------------------------------------------------
fn edge_add(mut e: Effects, to: int, from: int, at: int) {
    ints_push(e.enext, e.head.d[to])
    ints_push(e.efrom, from)
    ints_push(e.eto, to)
    e.head.d[to] = ints_push(e.eat, at)
}

fn eff_push(mut e: Effects, x: int) {
    if e.waits.d[x] != 0 { return }
    e.waits.d[x] = 1
    ints_push(e.work, x)
}

fn effects_run(mut f: Front, mut e: Effects, c: Check) {
    mut i = 0
    while i < c.us.edges.n {
        let g = c.us.edges.d[i + 1]
        // A function of a trait stands for that of the type: a link leads there
        if f.de.kind.d[f.de.own.d[g]] != D_TRAIT() || f.de.own.d[g] == 0 { edge_add(e, g, c.us.edges.d[i], c.us.edges.d[i + 2]) }
        i += EDGE_SIZE()
    }
    i = 0
    while i < f.ix.se.links.n {
        let up = f.ix.se.links.d[i]
        let ti = f.ix.se.links.d[i + 3]
        mut from = f.ix.se.links.d[i + 1]
        if up >= 0 { from = e.base + up / 4 }
        mut to = f.ix.se.links.d[i + 2]
        if ti >= 0 { to = e.base + ti / 4 }
        edge_add(e, to, from, 0 - 1 - i / 5)
        i += 5
    }
    // An instance has what the text of its function has
    i = 0
    while i < f.ix.se.inst.n {
        edge_add(e, f.ix.se.inst.d[i], e.base + i / 4, 0)
        i += 4
    }
    mut out = ints_new(8)
    for d in irange(1, e.base) {
        effect_begin(f, e, d, out)
        if e.bits.d[d] != 0 { eff_push(e, d) }
    }
    while e.work.n > 0 {
        e.work.n -= 1
        let x = e.work.d[e.work.n]
        e.waits.d[x] = 0
        effect_spread(f, e, x)
    }
}

fn effect_spread(mut f: Front, mut e: Effects, x: int) {
    let bits = e.bits.d[x]
    mut k = e.head.d[x]
    while k >= 0 {
        let from = e.efrom.d[k]
        let now = bor(e.bits.d[from], bits - (bits & e.cut.d[from]))
        mut changed = now != e.bits.d[from]
        if changed {
            ints_push(e.vnext, e.vhead.d[from])
            ints_push(e.vbits, now - e.bits.d[from])
            e.vhead.d[from] = ints_push(e.vedge, k)
            e.bits.d[from] = now
        }
        if from < e.base && (bits & EF_OUTER()) != 0 && e.cut.d[from] == 0 {
            if x < e.base { if rights_pass(f, e, from, x, e.eat.d[k]) { changed = true } } else {
                // Through a function with type parameters: which file it is about is lost
                mut left = bits & EF_OUTER()
                mut bit = 1
                while left > 0 {
                    if (left & 1) == 1 { if !right_has(e, from, bit) { right_add(e, from, bit, RT_OPEN(), 0, e.eat.d[k]) ; changed = true } }
                    left = left >> 1
                    bit = bit * 2
                }
            }
        }
        if changed { eff_push(e, from) }
        k = e.enext.d[k]
    }
}

fn right_has(e: Effects, d: int, bit: int) -> bool {
    mut r = e.rhead.d[d]
    while r != 0 {
        if e.rbit.d[r] == bit { return true }
        r = e.rnext.d[r]
    }
    return false
}

// ---- instances -------------------------------------------------------------------------------------------------------------------
// Follows the calls of generic functions from code without parameters, and reads the bodies they lead to
fn instances(mut f: Front, mut c: Check) {
    needs_open(f)
    mut k = f.ix.se.idone
    mut seen = 0
    while true {
        while seen < f.ix.se.links.n {
            let h = f.ix.se.links.d[seen + 2]
            seen += 5
            if f.de.state.d[h] < 3 { check_body(f, c, h) ; check_used(f, c) ; needs_open(f) }
        }
        if k >= f.ix.se.inst.n { break }
        inst_test(f, k)
        k += 4
        f.ix.se.idone = k
    }
    needs_plain(f)
}

// Bits of the function g that is named in node n: of the instance when all types are known
fn bits_at(mut f: Front, e: Effects, g: int, n: int, mut out: Ints) -> int {
    mut h = g
    mut args = 0
    if n > 0 { if rnum(f.ast.rf.d[n]) == g { args = f.ast.xt.d[n] } }
    let own = f.de.own.d[g]
    if args != 0 && (list_flags(f.ty, args) & 7) != 0 { args = 0 }
    if own != 0 {
        if f.de.kind.d[own] == D_TRAIT() {
            if args == 0 { return 0 }
            h = trait_call(f, g, args, out)
            if h <= 0 { return 0 }
            args = out.d[0]
        }
    }
    if h >= e.base { return 0 }
    mut bits = e.bits.d[h]
    if args != 0 && fn_pars(f, h) != 0 {
        let i = tab_first(f.ix.tab, KT_INST(h), args)
        if i >= 0 { let k = f.ix.tab.val.d[i] / 4 ; if e.base + k < e.bits.n { bits = bor(bits, e.bits.d[e.base + k]) } }
    }
    return bits
}

// ---- after all bodies ---------------------------------------------------------------------------------------------------------------
fn check_effects(mut f: Front, mut c: Check) {
    mut e = eff_new(f.de.kind.n + f.ix.se.inst.n / 4, f.de.kind.n)
    effects_run(f, e, c)
    for d in irange(1, e.base) {
        if e.bits.d[d] != 0 {
            info_set(f, d, I_EFFECTS(), e.bits.d[d])
            if e.rhead.d[d] != 0 { rights_store(f, e, d) }
        }
    }
    mut out = ints_new(16)
    effects_edges(f, e, c, out)
    for d2 in irange(1, e.base) { if pkg_of(f, d2) != 1 { effects_of(f, e, c, d2, out) } }
    effects_files(f, e, c, out)
    mut i = 0
    while i < c.us.holds.n {
        effect_hold(f, e, c, i, out)
        i += DROP_SIZE()
    }
    i = 0
    while i < c.us.drops.n {
        effect_drop(f, e, c, i, out)
        i += DROP_SIZE()
    }
}

fn rights_store(mut f: Front, e: Effects, d: int) {
    let at = ints_push(f.de.pool, 0)
    mut r = e.rhead.d[d]
    mut n = 0
    while r != 0 {
        ints_push(f.de.pool, e.rbit.d[r])
        ints_push(f.de.pool, e.rkind.d[r])
        ints_push(f.de.pool, e.rval.d[r])
        ints_push(f.de.pool, e.rnode.d[r])
        n += 1
        r = e.rnext.d[r]
    }
    f.de.pool.d[at] = n
    info_set(f, d, I_RIGHTS(), at)
}

// Clauses of contracts, constants, statics: nothing with an effect. `with`: no waiting inside
fn ints_has(xs: Ints, v: int) -> bool {
    for i in irange(0, xs.n) { if xs.d[i] == v { return true } }
    return false
}

fn effects_edges(mut f: Front, mut e: Effects, c: Check, mut out: Ints) {
    mut i = 0
    while i < c.us.edges.n {
        let d = c.us.edges.d[i]
        let g = c.us.edges.d[i + 1]
        let n = c.us.edges.d[i + 2]
        let k = f.de.kind.d[d]
        let clause1 = (c.us.edges.d[i + 3] & 1) == 1
        let lazy = c.us.mp.quiet.n > 0 && ints_has(c.us.mp.quiet, c.us.edges.d[i + 3] >> 1)
        i += EDGE_SIZE()
        if (clause1 || lazy || k == D_CONST() || k == D_STATIC()) && n > 0 && pkg_of(f, d) != 1 {
            let bits = bits_at(f, e, g, n, out)
            if bits != 0 { if lazy { msg_template_acts(f, n, c.us.edges.d[i - 1] >> 1) } else { msg_effect_here(f, e, d, g, n, bits) } }
        }
    }
}

// The bound that a function, its file or a test writes behind `uses`
fn effects_of(mut f: Front, mut e: Effects, c: Check, d: int, mut out: Ints) {
    let k = f.de.kind.d[d]
    if k != D_FN() && k != D_TEST() && k != D_BENCH() { return }
    let own = f.de.own.d[d]
    if own != 0 && (e.bits.d[d]) != 0 {
        // Equality, order, hash and copy are used where nobody writes a call
        if f.de.kind.d[own] == D_IMPL() {
            let tr = info(f, own, I_TRAIT())
            if tr != 0 {
                let item = lang_no(f, f.ty.a.d[tr])
                if item == LANG_EQ() || item == LANG_ORD() || item == LANG_HASH() || item == LANG_COPY() { msg_effect_basic(f, d, e.bits.d[d]) }
            }
        }
    }
    let cl = clause_uses(f, d)
    if cl != 0 { bound_names(f, d, cl, out) ; bound_keep(f, e, c, d, d, cl, 0, out) }
}

// `uses` in the first line of files. First what the text of their functions names, then what comes through a function with type parameters:
// that is often the same thing, and it is told once
fn effects_files(mut f: Front, mut e: Effects, c: Check, mut out: Ints) {
    mut told = ints_new(f.mods.n + 8)
    mut any1 = false
    for m in irange(0, f.mods.n) {
        mut cl = clause_file(f, m)
        if cl != 0 {
            // A line with places is a request: it adds what the text cannot show. Only `uses none` forbids something
            if list_len(f.ast, f.ast.c.d[cl]) != 0 { bound_names(f, 0, cl, out) ; bound_bare(f, e, m, cl, out) ; cl = 0 }
        }
        ints_push(told, cl)
        if cl != 0 { any1 = true ; bound_names(f, 0, cl, out) }
    }
    for d0 in irange(1, e.base) {
        if f.de.kind.d[d0] == D_FN() && e.rhead.d[d0] != 0 {
            if dec_has(f.ast, f.de.node.d[d0], RF_CELL()) { cell_line(f, e, d0, clause_file(f, f.de.mod.d[d0]), out) }
        }
    }
    if !any1 { return }
    for m2 in irange(0, f.mods.n) { ints_push(told, 0) }
    for turn in irange(0, 2) {
        for d in irange(1, e.base) {
            if e.rhead.d[d] != 0 {
                let m3 = f.de.mod.d[d]
                if m3 < f.mods.n {
                    if told.d[m3] != 0 {
                        let more = bound_keep(f, e, c, d, 0, told.d[m3], turn * EF_ANY() + told.d[f.mods.n + m3], out)
                        told.d[f.mods.n + m3] = bor(told.d[f.mods.n + m3], more)
                    }
                }
            }
        }
    }
}

fn EF_ANY() -> int { return 65536 }

// `uses` in the first line of the file of module m, 0 = there is none
fn clause_file(f: Front, m: int) -> int {
    let list = f.mods.d[m]
    let n = list_len(f.ast, list)
    for i in irange(0, min2(n, 2)) {
        let x = list_at(f.ast, list, i)
        if f.ast.k.d[x] == D_CLAUSE() { if f.ast.a.d[x] == CL_USES() { return x } }
    }
    return 0
}

// Every name in the clause is that of an effect
fn bound_names(mut f: Front, d: int, cl: int, mut out: Ints) {
    let list = f.ast.c.d[cl]
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        mut p = x
        if f.ast.k.d[x] == N_CALL() { p = f.ast.a.d[x] }
        if f.ast.k.d[p] != N_ERROR() { if effect_bit(f, p) == 0 { msg_no_effect(f, p) } }
    }
}

// Has d a right that the clause cl of `by` (0 = its file) does not allow? Returns the bits that were reported.
// said: bits that are reported already; + EF_ANY() for the second turn over a file
fn bound_keep(mut f: Front, mut e: Effects, c: Check, d: int, by: int, cl: int, said: int, mut out: Ints) -> int {
    mut r = e.rhead.d[d]
    mut told = 0
    let second = said >= EF_ANY()
    if second { told = said - EF_ANY() }
    while r != 0 {
        let bit = e.rbit.d[r]
        let n = e.rnode.d[r]
        if (told & bit) == 0 && (by != 0 || (n < 0) == second) {
            if !bound_allows(f, by, cl, bit, e.rkind.d[r], e.rval.d[r], out) {
                mut inner = false
                let g = named_in(f, n)
                if by == 0 && g != 0 { inner = f.de.mod.d[g] == f.de.mod.d[d] }
                // Functions of the same file say it themselves
                if !inner { msg_effect_bound(f, e, c, d, by, cl, r) ; told = bor(told, bit) }
            }
        }
        r = e.rnext.d[r]
    }
    if second { return told - (told & said) }
    return told
}

// The function that is named in node n, or called through link 0 - 1 - n
fn named_in(f: Front, n: int) -> int {
    if n < 0 { return f.ix.se.links.d[5 * (0 - 1 - n) + 2] }
    if n == 0 { return 0 }
    let r = f.ast.rf.d[n]
    if rk(r) == RK_DECL() || rk(r) == RK_METHOD() { return rnum(r) }
    return 0
}

fn bound_allows(mut f: Front, by: int, cl: int, bit: int, kind: int, val: int, mut out: Ints) -> bool {
    let list = f.ast.c.d[cl]
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        let b = right_named(f, by, x, out)
        if b == bit {
            if kind != RT_TEXT() || out.d[0] != RT_TEXT() { return true }
            if out.d[1] == val { return true }
            if right_near(f, bit, out.d[1], val) { return true }
        }
    }
    return false
}

// Does the right for the text a cover the text b? Where only the system can tell, the answer is yes: it is compared when it is opened
fn right_near(f: Front, bit: int, a: int, b: int) -> bool {
    let sa = f.nm.start.d[a]
    let sb = f.nm.start.d[b]
    let na = f.nm.size.d[a]
    let nb = f.nm.size.d[b]
    if na == 0 || nb == 0 { return true }
    if bit == EF_FS_READ() || bit == EF_FS_WRITE() {
        mut pa = sa
        mut pb = sb
        while pa + 1 < sa + na && f.nm.text.d[pa] == 46 && f.nm.text.d[pa + 1] == 47 { pa += 2 }
        while pb + 1 < sb + nb && f.nm.text.d[pb] == 46 && f.nm.text.d[pb + 1] == 47 { pb += 2 }
        let ra = sa + na - pa
        let rb = sb + nb - pb
        // Another beginning (absolute, home) or .. : only the system knows
        if ra == 0 { return f.nm.text.d[pb] != 47 && f.nm.text.d[pb] != 126 }
        if (f.nm.text.d[pa] == 47) != (f.nm.text.d[pb] == 47) || (f.nm.text.d[pa] == 126) != (f.nm.text.d[pb] == 126) { return true }
        for i in irange(0, rb - 1) { if f.nm.text.d[pb + i] == 46 && f.nm.text.d[pb + i + 1] == 46 { return true } }
        if f.nm.text.d[pa + ra - 1] == 47 {
            // A folder and what is in it, also written without its slash
            if rb + 1 == ra { return text_equal(f, pa, pb, rb) }
            return rb >= ra && text_equal(f, pa, pb, ra)
        }
        return ra == rb && text_equal(f, pa, pb, ra)
    }
    if bit == EF_NET() || bit == EF_LISTEN() {
        // *.name covers what ends with .name; port 443 may be missing
        if f.nm.text.d[sa] == 42 && na > 2 { return nb >= na && text_equal(f, sa + 1, sb + nb - na + 1, na - 1) }
        if bit == EF_NET() && na == nb + 4 { return text_equal(f, sa, sb, nb) && f.nm.text.d[sa + nb] == 58 && f.nm.text.d[sa + nb + 1] == 52 && f.nm.text.d[sa + nb + 2] == 52 && f.nm.text.d[sa + nb + 3] == 51 }
        if bit == EF_NET() && nb == na + 4 { return text_equal(f, sa, sb, na) && f.nm.text.d[sb + na] == 58 && f.nm.text.d[sb + na + 1] == 52 && f.nm.text.d[sb + na + 2] == 52 && f.nm.text.d[sb + na + 3] == 51 }
        return false
    }
    if bit == EF_PROC() { return (f.nm.text.d[sa] == 47) != (f.nm.text.d[sb] == 47) }
    if bit == EF_MCP() { return nb > na && text_equal(f, sa, sb, na) && f.nm.text.d[sb + na] == 46 }
    return false
}

fn text_equal(f: Front, a: int, b: int, n: int) -> bool {
    for i in irange(0, n) { if f.nm.text.d[a + i] != f.nm.text.d[b + i] { return false } }
    return true
}

// ---- results nobody uses -----------------------------------------------------------------------------------------------------------------
// The call in record i of c.us.drops gives something and nobody uses it: a mistake when the call does nothing else
fn effect_drop(mut f: Front, mut e: Effects, mut c: Check, i: int, mut out: Ints) {
    let n = c.us.drops.d[i]
    let d = c.us.drops.d[i + 1]
    if pkg_of(f, d) == 1 { return }
    let t = ty_head(f.ty, seen_type(f, n))
    if t == TY_ERR() || t == TY_UNIT() || t == TY_NEVER() { return }
    let r = f.ast.rf.d[n]
    let k = rk(r)
    if k == RK_CALLVAL() || r == 0 { return }
    // F.Result: what the function does is known only for each instance
    if f.ty.kind.d[t] == K_NOM() { if f.ty.a.d[t] == f.ty.res_d && f.ty.res_d != 0 { return } }
    mut g = 0
    if k == RK_DECL() || k == RK_METHOD() {
        g = rnum(r)
        if bits_at(f, e, g, n, out) != 0 { return }
        if dec_has(f.ast, f.de.node.d[g], RF_EXTERN()) && pkg_of(f, g) != 1 { return }
        for p in irange(0, info(f, g, I_NPAR())) { if param_mut(f, g, p) { return } }
        // A function that is handed on as a value may do anything
        let list = f.ast.b.d[n]
        for a in irange(0, list_len(f.ast, list)) {
            let x = f.ast.a.d[list_at(f.ast, list, a)]
            let xk = f.ty.kind.d[ty_head(f.ty, f.ast.ty.d[x])]
            if (xk == K_FN() || xk == K_DFN()) && f.ast.k.d[x] != N_CLOSURE() { return }
        }
    }
    // Does a closure in it do something?
    mut active = false
    for q in irange(c.us.drops.d[i + 4], c.us.drops.d[i + 5]) { if f.lo.kind.d[q] == LK_CLOSURE() && f.lo.mu.d[q] == 1 { active = true } }
    mut j = c.us.drops.d[i + 2]
    while j < c.us.drops.d[i + 3] {
        if c.us.edges.d[j] == d && c.us.edges.d[j + 3] > 1 { if bits_at(f, e, c.us.edges.d[j + 1], c.us.edges.d[j + 2], out) != 0 { active = true } }
        j += EDGE_SIZE()
    }
    if active {
        if g != 0 { if is_chain(f, g, t) { msg_chain_unused(f, c, n, g, t) } }
        return
    }
    if g != 0 { msg_pure_call(f, n, g, t) } else { msg_unused_value(f, c, n) }
}

// Is the result of g a chain that nobody runs?
fn is_chain(mut f: Front, g: int, t: int) -> bool {
    let it = f.lang.d[LANG_ITER()]
    let own = f.de.own.d[g]
    if it == 0 || pkg_of(f, g) != 1 || own == 0 { return false }
    if own != it && own != f.lang.d[LANG_SEQ()] { return false }
    let mark = trail_open(f)
    mut yes = trait_of(f, it, t) != 0
    if !yes { yes = trait_of(f, f.lang.d[LANG_SEQ()], t) != 0 }
    trail_close(f, mark, false)
    return yes
}

// ---- messages -----------------------------------------------------------------------------------------------------------------------------
fn say_right(mut f: Front, d: int, bit: int, kind: int, val: int) {
    say_effect(f, bit)
    if kind == RT_TEXT() {
        if bit == EF_MCP() { say(f, ".") ; say_name(f, val) ; return }
        say(f, "(")
        put(f.dg.text, 34)
        say_name(f, val)
        put(f.dg.text, 34)
        say(f, ")")
    }
    if kind == RT_PARAM() && d != 0 { say(f, "(") ; say_name(f, f.ast.a.d[param_node(f, d, val & 1023)]) ; if val > 1023 { say(f, ", ") ; say_name(f, f.ast.a.d[param_node(f, d, val / 1024 - 1)]) } ; say(f, ")") }
}

// The lowest bit of several, those of rights first
fn first_bit(bits: int) -> int {
    mut b = bits & EF_OUTER()
    if b == 0 { b = bits }
    mut one = 1
    while one < 65536 { if (b & one) != 0 { return one } ; one = one * 2 }
    return 0
}

// The way from thing t (a declaration, or an instance behind them) to where the effect begins, as reasons of message x
fn why_effect(mut f: Front, e: Effects, x: int, t: int, bit: int) {
    mut at = t
    for steps in irange(0, 6) {
        mut v = e.vhead.d[at]
        while v >= 0 { if (e.vbits.d[v] & bit) != 0 { break } ; v = e.vnext.d[v] }
        let g = thing_fn(f, e, at)
        if v < 0 || e.cut.d[at] != 0 {
            why(f, x, decl_at(f, g))
            say_decl(f, g)
            say(f, " uses ")
            say_effect(f, bit)
            return
        }
        let k = e.vedge.d[v]
        let n = e.eat.d[k]
        let h = thing_fn(f, e, e.eto.d[k])
        // An instance is told together with its function
        if h != g {
            if n > 0 { why_node(f, x, n) } else { why(f, x, thing_place(f, n)) }
            tell_fn(f, g)
            say(f, " uses ")
            tell_fn(f, h)
            say(f, " here")
        }
        at = e.eto.d[k]
    }
}

fn thing_fn(f: Front, e: Effects, t: int) -> int {
    if t < e.base { return t }
    return f.ix.se.inst.d[4 * (t - e.base)]
}

// Position of a call: node, or link 0 - 1 - n
fn thing_place(f: Front, n: int) -> int {
    if n > 0 { return f.ast.at.d[n] }
    if n == 0 { return 0 }
    return f.ix.se.links.d[5 * (0 - 1 - n) + 4]
}

// What node or link n of declaration d leads to: the instance when there is one that has the effect
fn thing_of(f: Front, e: Effects, n: int, g: int, bit: int) -> int {
    if n < 0 {
        let i = f.ix.se.links.d[5 * (0 - 1 - n) + 3]
        if i >= 0 { return e.base + i / 4 }
    }
    if (e.bits.d[g] & bit) == 0 {
        // Only some instance of g has it
        mut j = 0
        while j < f.ix.se.inst.n {
            if f.ix.se.inst.d[j] == g && (e.bits.d[e.base + j / 4] & bit) != 0 { return e.base + j / 4 }
            j += 4
        }
    }
    return g
}

// Node n names g, which has an effect, where nothing with an effect may stand
fn msg_effect_here(mut f: Front, e: Effects, d: int, g: int, n: int, bits: int) {
    let k = f.de.kind.d[d]
    let bit = first_bit(bits)
    mut code = 603
    if k == D_CONST() || k == D_STATIC() { code = 502 }
    let x = err_at(f, code, n)
    if x < 0 { return }
    tell_name(f, f.de.name.d[g])
    say(f, " uses ")
    say_effect(f, bit)
    if k == D_CONST() { say(f, "; a constant is computed while the program is compiled, from values alone") }
    if k == D_STATIC() { say(f, "; the first value of a `static` is computed while the program is compiled, from values alone") }
    if code == 603 { say(f, "; a clause of a contract only looks at values: it may be proved and never run") }
    why_effect(f, e, x, thing_of(f, e, n, g, bit), bit)
    if k != D_STATIC() { return }
    let v = dec(f.ast, f.de.node.d[d], R_BODY())
    if v == 0 || f.lang.d[LANG_ONCE()] == 0 { return }
    fix_node(f, x, v, 0)
    say(f, "Once(|| ")
    say_node(f, v)
    say(f, ")")
}

fn msg_effect_basic(mut f: Front, d: int, bits: int) {
    let at = decl_at(f, d)
    let x = err(f, 505, at, at + f.nm.size.d[f.de.name.d[d]])
    tell_fn(f, d)
    say(f, " uses ")
    say_effect(f, first_bit(bits))
    say(f, "; values are compared, copied and hashed where nobody writes a call, so this does nothing else")
    why(f, x, decl_at(f, f.de.own.d[d]))
    say_decl(f, f.de.own.d[d])
}

fn msg_no_effect(mut f: Front, p: int) {
    let at = f.ast.at.d[p]
    let to = f.ast.to.d[p]
    mut w = ints_new(24)
    words_of(f.nm, "fs.read fs.write net proc env time rand term gpu shared listen edit deps waits none", w)
    let name = name_of(f.nm, f.src.text.d, at, to - at)
    for i in irange(0, w.n) { near_try(f, name, w.d[i], 0, 0) }
    let s = "fs=fs.read file=fs.read files=fs.read disk=fs.read io=fs.read read=fs.read write=fs.write network=net http=net internet=net socket=net exec=proc process=proc shell=proc run=proc print=term console=term stdout=term stdin=term clock=time now=time random=rand mutex=shared atomic=shared nothing=none pure=none"
    let from = foreign_at(f, s, name)
    let near = f.ix.near.n
    let x = err(f, 504, at, to)
    say(f, "there is no effect ")
    say_source(f, at, to)
    why(f, x, at)
    say(f, "rights: fs.read(path) fs.write(path) net(host, port) listen(port) proc(program) env(name) mcp.server.tool edit deps; `none` for no right")
    if from >= 0 {
        f.ix.near.n = 0
        fix(f, x, at, to, 0)
        mut i = from
        while i < len(s) && s[i] != 32 { put(f.dg.text, s[i]) ; i += 1 }
        return
    }
    if near > 0 { near_say(f, x, at, to) }
}

// Where the call that begins at `at` in the body of d ends, 0 = it is not found
fn call_end(f: Front, c: Check, d: int, at: int) -> int {
    mut i = 0
    mut to = 0
    while i < c.us.edges.n {
        let n = c.us.edges.d[i + 2]
        if c.us.edges.d[i] == d && n > 0 { if f.ast.at.d[n] == at { to = max2(to, f.ast.to.d[n]) } }
        i += EDGE_SIZE()
    }
    return to
}

// d has the right in record r, and the clause cl does not allow it. by = 0: the clause stands in the first line of the file
fn msg_effect_bound(mut f: Front, e: Effects, c: Check, d: int, by: int, cl: int, r: int) {
    let n = e.rnode.d[r]
    let bit = e.rbit.d[r]
    mut x = 0
    let g = named_in(f, n)
    if n > 0 { x = err_at(f, 501, n) } else {
        let at = thing_place(f, n)
        x = err(f, 501, at, max2(at + 1, call_end(f, c, d, at)))
    }
    if g != 0 { tell_name(f, f.de.name.d[g]) } else { say(f, "this") }
    say(f, " uses ")
    say_right(f, d, bit, e.rkind.d[r], e.rval.d[r])
    let list = f.ast.c.d[cl]
    let none = list_len(f.ast, list) == 0
    if by != 0 { say(f, ", which the signature of ") ; tell_fn(f, d) } else { say(f, ", which the first line of the file") }
    say(f, " does not allow")
    why_node(f, x, cl)
    say(f, "the bound is written here")
    if g != 0 { why_effect(f, e, x, thing_of(f, e, n, g, bit), bit) }
    if none { fix_node(f, x, cl, 0) ; say(f, "uses ") } else { fix(f, x, f.ast.to.d[cl], f.ast.to.d[cl], 0) ; say(f, ", ") }
    if by == 0 { say_place(f, bit, e.rkind.d[r], e.rval.d[r]) } else { say_right(f, by, bit, e.rkind.d[r], e.rval.d[r]) }
}

// [1, 2].map(|x| print(x)) on a line of its own: nobody asks for the elements, so nothing is printed
fn msg_chain_unused(mut f: Front, mut c: Check, n: int, g: int, t: int) {
    let d = err_at(f, 327, n)
    f.dg.got.d[d] = t
    say(f, "nobody asks for the elements of this chain, so its closure never runs")
    why(f, d, decl_at(f, g))
    say_decl(f, g)
    let h = f.ast.a.d[n]
    let list = f.ast.b.d[n]
    if name_is(f.nm, f.de.name.d[g], "map") && list_len(f.ast, list) == 1 && f.ast.k.d[h] == N_FIELD() {
        if f.ast.k.d[f.ast.a.d[list_at(f.ast, list, 0)]] == N_CLOSURE() {
            fix(f, d, name_at(f, h), f.ast.to.d[h], 1)
            say(f, "for_each")
            return
        }
    }
    fix_behind(f, d, n, 1)
    say(f, ".for_each(|_| ())")
}

// A closure given to `with` holds the value for itself alone: record i of c.us.holds
fn effect_hold(mut f: Front, mut e: Effects, c: Check, i: int, mut out: Ints) {
    let n = c.us.holds.d[i]
    let d = c.us.holds.d[i + 1]
    if pkg_of(f, d) == 1 { return }
    mut j = c.us.holds.d[i + 2]
    while j < c.us.holds.d[i + 3] {
        let q = c.us.edges.d[j + 3] / 2
        if c.us.edges.d[j] == d && q >= c.us.holds.d[i + 4] && q < c.us.holds.d[i + 5] && c.us.edges.d[j + 2] > 0 {
            let g = c.us.edges.d[j + 1]
            if (bits_at(f, e, g, c.us.edges.d[j + 2], out) & EF_WAITS()) != 0 {
                let x = err_at(f, 703, c.us.edges.d[j + 2])
                tell_name(f, f.de.name.d[g])
                say(f, " may wait for another task, and that one may wait for the value that is held here")
                why_node(f, x, f.ast.a.d[n])
                say(f, "the value is held until this closure ends; take out what is needed, and wait behind it")
                why_effect(f, e, x, thing_of(f, e, c.us.edges.d[j + 2], g, EF_WAITS()), EF_WAITS())
                return
            }
        }
        j += EDGE_SIZE()
    }
}
