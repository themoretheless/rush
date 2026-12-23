// decltest [-q] [-l] [-s] FILE...   declarations with their full types, answers to questions, messages.
// Files whose names begin with std/ are the library. -q: only counts and messages; -l: the library is printed too; -s: its signatures are read
// and its impls compared with their traits.
//
// Questions are functions without a body worth reading, told by their names:
//   has_N(a: T, t: dyn Trait)     has T the trait? The impl and its arguments
//   call_NAME(a: T)               which functions a.NAME() can mean; static_NAME(a: T) the same for T.NAME, alias_NAME for @alias
//   path_N() { a.b.c }            what the path means
//   same_N(a: T, b: U)            the types unified, generic parameters of the function being unknown; bind_N the same with the result printed

fn read_all(mut f: Front, first: int) {
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    let base = f.src.starts.n
    for i in irange(first, io_argc()) {
        let text = read_file(io_arg(i))
        if text.n < 0 { die("cannot read a file") }
        file_add(f, name_of_str(f.nm, io_arg(i)), text)
    }
    for j in irange(base, f.src.starts.n) { lex_file(f, lx, j) }
    for k in irange(base, f.src.starts.n) {
        ints_push(f.mods, parse_file(f, p, k))
        ints_push(f.modfile, k)
    }
}

fn put_line(mut o: Bytes) { put(o, 10) }

fn put_ref(mut o: Bytes, f: Front, d: int) {
    let own = f.de.own.d[d]
    let node = f.ix.mnode.d[f.de.mod.d[d]]
    if node > 1 { put_module(o, f, node) ; put(o, 46) }
    if own != 0 {
        if f.de.kind.d[own] == D_IMPL() {
            if info(f, own, I_TRAIT()) != 0 { put_type(o, f, info(f, own, I_TRAIT())) ; put_str(o, " for ") }
            put_type(o, f, info(f, own, I_SELF()))
        } else { put_name(o, f.nm, f.de.name.d[own]) }
        put(o, 46)
    }
    if f.de.kind.d[d] == D_IMPL() { put_decl(o, f, d) } else { put_name(o, f.nm, f.de.name.d[d]) }
}

fn print_decl(mut o: Bytes, f: Front, d: int, deep: int) {
    for i in irange(0, deep) { put_str(o, "    ") }
    if is_pub(f, d) { put_str(o, "pub ") }
    put_decl(o, f, d)
    if lang_no(f, d) != 0 { put_str(o, "   @lang ") ; put_name(o, f.nm, word(f, WD_LANG() + lang_no(f, d))) }
    if builtin_no(f, d) != 0 { put_str(o, "   @builtin ") ; put_name(o, f.nm, word(f, WD_BUILTIN() + builtin_no(f, d))) }
    if has_flag(f, d, DF_NUMBER()) { put_str(o, "   number") }
    put_line(o)
    out_full(o)
}

// Texts of types stop at 4000 bytes, so the output is written early
fn out_full(mut o: Bytes) { if o.n > 2000 { write_out(1, o) ; o.n = 0 } }

fn print_all(mut o: Bytes, f: Front, lib: bool) {
    mut m = 0 - 1
    for d in irange(1, f.de.kind.n) {
        if f.de.own.d[d] == 0 && (lib || pkg_of(f, d) != 1) {
            if f.de.mod.d[d] != m {
                m = f.de.mod.d[d]
                put_str(o, "module ")
                put_module(o, f, f.ix.mnode.d[m])
                put_line(o)
            }
            print_decl(o, f, d, 1)
            let list = info(f, d, I_MEMBERS())
            for j in irange(0, pool_len(f, list)) { print_decl(o, f, pool_at(f, list, j), 2) }
        }
    }
}

// ---- questions --------------------------------------------------------------------------------------
fn how_name(r: int) -> str {
    if r == IMPL_AUTO() { return "by its parts" }
    if r == IMPL_BUILTIN() { return "the machine" }
    if r == IMPL_BOUND() { return "a bound" }
    if r == IMPL_DYN() { return "the table of the dyn" }
    if r == IMPL_MANY() { return "several" }
    if r == IMPL_LATER() { return "later" }
    return "no"
}

// Generic parameters of the question become unknowns
fn ask_type(mut f: Front, d: int, i: int, args: int) -> int {
    return ty_subst(f.ty, tl_at(f.ty, info(f, d, I_PARAMS()), i), info(f, d, I_GENS()), args)
}

fn begins(f: Front, name: int, s: str) -> bool {
    if f.nm.size.d[name] <= len(s) { return false }
    for i in irange(0, len(s)) { if f.nm.text.d[f.nm.start.d[name] + i] != s[i] { return false } }
    return true
}

fn rest_name(mut f: Front, name: int, cut: int) -> int {
    mut b = bytes_new(64)
    put_slice(b, f.nm.text.d, f.nm.start.d[name] + cut, f.nm.size.d[name] - cut)
    return name_of(f.nm, b.d, 0, b.n)
}

// What the path in the body of d means
fn ask_path(mut o: Bytes, mut f: Front, d: int) {
    let body = dec(f.ast, f.de.node.d[d], R_BODY())
    let n = f.ast.b.d[body]
    if n == 0 { return }
    let r = path_find(f, n, d)
    put_source(o, f, n)
    put_str(o, " is ")
    if r <= 0 { put_str(o, "nothing") } else {
        if rk(r) == RK_DECL() { put_ref(o, f, rnum(r)) }
        if rk(r) == RK_MODULE() { put_str(o, "module ") ; put_module(o, f, rnum(r)) }
        if rk(r) == RK_TYPE() { put_type(o, f, rnum(r)) }
        if rk(r) == RK_VARIANT() { put_str(o, "variant of ") ; put_ref(o, f, variant_decl(rnum(r))) }
    }
    put_line(o)
}

fn ask(mut o: Bytes, mut f: Front, d: int) {
    let name = f.de.name.d[d]
    if begins(f, name, "path_") { ask_path(o, f, d) ; return }
    if info(f, d, I_NPAR()) == 0 { return }
    f.ix.env = d
    f.ix.at = decl_at(f, d)
    let args = args_unknown(f, info(f, d, I_GENS()), 0)
    let a = ask_type(f, d, 0, args)
    mut out = ints_new(8)
    if begins(f, name, "has_") && info(f, d, I_NPAR()) == 2 {
        let t = ask_type(f, d, 1, args)
        if f.ty.kind.d[t] != K_DYN() { return }
        let r = impl_find(f, f.ty.a.d[t], a, out)
        put_type(o, f, a) ; put_str(o, " : ") ; put_type(o, f, f.ty.a.d[t]) ; put_str(o, " = ")
        if r > 0 {
            put_decl(o, f, r)
            put_str(o, " [")
            for i in irange(0, out.n) { if i > 0 { put_str(o, ", ") } ; put_type(o, f, out.d[i]) }
            put(o, 93)
        } else { put_str(o, how_name(r)) }
        put_line(o)
        return
    }
    if begins(f, name, "same_") && info(f, d, I_NPAR()) == 2 {
        let b = ask_type(f, d, 1, args)
        let ok = unify(f, a, b)
        put_type(o, f, a) ; if ok { put_str(o, " == ") } else { put_str(o, " != ") } ; put_type(o, f, b)
        put_line(o)
        return
    }
    mut n = 0 - 1
    if begins(f, name, "call_") { n = method_find(f, a, rest_name(f, name, 5), out) }
    if begins(f, name, "static_") { n = assoc_find(f, a, rest_name(f, name, 7), out) }
    if begins(f, name, "alias_") {
        put_type(o, f, a) ; put(o, 46) ; put_name(o, f.nm, rest_name(f, name, 6)) ; put_str(o, " is ") ; put_name(o, f.nm, alias_find(f, a, rest_name(f, name, 6)))
        put_line(o)
        return
    }
    if begins(f, name, "near_") { member_unknown(f, a, rest_name(f, name, 5), decl_at(f, d), decl_to(f, d), 1) ; return }
    if n >= 0 { ask_methods(o, f, a, n, out) }
}

fn ask_methods(mut o: Bytes, mut f: Front, a: int, n: int, out: Ints) {
    put_type(o, f, a)
    put_str(o, " -> ")
    if n == 0 { put_str(o, "nothing") }
    for i in irange(0, n) {
        let g = out.d[i * 3]
        let list = out.d[i * 3 + 1]
        if i > 0 { put_str(o, " or ") }
        mut cv = out.d[i * 3 + 2]
        while cv > 0 {
            if (cv & 255) == CV_FREEZE() { put_str(o, "freeze ") }
            if (cv & 255) == CV_ITER() { put_str(o, "iter ") }
            cv = cv >> 8
        }
        put_ref(o, f, g)
        put(o, 40)
        let pars = fn_pars(f, g)
        if f.de.kind.d[g] == D_FN() {
            for j in irange(0, info(f, g, I_NPAR())) {
                if j > 0 { put_str(o, ", ") }
                put_type(o, f, ty_subst(f.ty, tl_at(f.ty, info(f, g, I_PARAMS()), j), pars, list))
            }
        }
        put(o, 41)
        put_str(o, " -> ")
        put_type(o, f, ty_subst(f.ty, info(f, g, I_RESULT()), pars, list))
    }
    put_line(o)
}

// ---- messages ------------------------------------------------------------------------------------------
fn put_place(mut o: Bytes, f: Front, at: int) {
    put_name(o, f.nm, f.src.names.d[file_of(f, at)])
    put(o, 58) ; put_int(o, line_of(f, at)) ; put(o, 58) ; put_int(o, column_of(f, at)) ; put(o, 32)
}

fn put_messages(mut o: Bytes, mut f: Front) {
    say_end(f)
    for d in irange(0, f.dg.code.n) {
        put_place(o, f, f.dg.at.d[d])
        if f.dg.code.d[d] < 1000 { put_str(o, "E") } else { put_str(o, "N") }
        put_int(o, f.dg.code.d[d]) ; put_str(o, ": ")
        put_slice(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msgn.d[d])
        put_line(o)
        mut w = f.dg.wfirst.d[d]
        while w >= 0 {
            put_str(o, "    ") ; put_place(o, f, f.dg.wat.d[w])
            put_slice(o, f.dg.text.d, f.dg.wmsg.d[w], f.dg.wmsgn.d[w])
            put_line(o)
            w = f.dg.wnext.d[w]
        }
        mut x = f.dg.xfirst.d[d]
        while x >= 0 {
            put_str(o, "    ") ; put_int(o, line_of(f, f.dg.xat.d[x])) ; put(o, 58) ; put_int(o, column_of(f, f.dg.xat.d[x]))
            if f.dg.xsafe.d[x] == 1 { put_str(o, " certain: ") } else { put_str(o, " maybe: ") }
            put_slice(o, f.src.text.d, f.dg.xat.d[x], f.dg.xto.d[x] - f.dg.xat.d[x])
            put_str(o, " => ")
            put_slice(o, f.dg.text.d, f.dg.xtext.d[x], f.dg.xtextn.d[x])
            put_line(o)
            x = f.dg.xnext.d[x]
        }
        out_full(o)
    }
}

fn main() {
    mut f = front_new()
    mut quiet = false
    mut lib = false
    mut sigs = false
    mut first = 0
    while first < io_argc() && io_arg(first)[0] == 45 {
        let c = io_arg(first)[1]
        if c == 113 { quiet = true }
        if c == 108 { lib = true ; sigs = true }
        if c == 115 { sigs = true }
        first += 1
    }
    read_all(f, first)
    collect(f)
    if sigs { sig_all(f, 1) }
    sig_all(f, 0)
    mut o = bytes_new(65536)
    if !quiet { print_all(o, f, lib) }
    for d in irange(1, f.de.kind.n) { if f.de.kind.d[d] == D_FN() && f.de.own.d[d] == 0 && pkg_of(f, d) == 0 { ask(o, f, d) ; out_full(o) } }
    put_messages(o, f)
    if quiet { put_int(o, f.de.kind.n) ; put_str(o, " declarations, ") ; put_int(o, f.dg.code.n) ; put_str(o, " messages") ; put_line(o) }
    write_out(1, o)
}
