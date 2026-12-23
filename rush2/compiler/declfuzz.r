// declfuzz SEED FIRST COUNT WHAT FILE...   damaged programs through the declarations and the search of implementations
//   One file is damaged in each case, the others stay as they are; files whose names begin with std/ are the library.
//   WHAT  run    all cases, one line at the end      trace  prints the number of every case first      show  prints the damaged text

// Questions of all kinds about the types that occur in the program
fn df_ask(mut f: Front, mut z: Fuzz, mut out: Ints, mut o: Bytes) -> int {
    mut asked = 0
    let decls = f.de.kind.n
    for i in irange(0, 24) {
        let d = 1 + fz(z, decls - 1)
        if f.de.kind.d[d] == D_FN() && decls > 1 {
            sig(f, d)
            f.ix.env = d
            f.ix.at = decl_at(f, d)
            for j in irange(0, min2(info(f, d, I_NPAR()), 3)) {
                let t = tl_at(f.ty, info(f, d, I_PARAMS()), j)
                let open = ty_subst(f.ty, t, fn_pars(f, d), args_unknown(f, fn_pars(f, d), 0))
                let g = 1 + fz(z, decls - 1)
                let name = f.de.name.d[g]
                if f.de.kind.d[g] == D_TRAIT() { trait_of(f, g, open) }
                method_find(f, open, name, out)
                assoc_find(f, t, name, out)
                alias_find(f, t, name)
                o.n = 0
                put_type(o, f, open)
                if name > 0 && i < 4 { member_unknown(f, t, name, f.ix.at, f.ix.at + 1, 1) }
                let h = 1 + fz(z, decls - 1)
                if f.de.kind.d[h] == D_FN() {
                    sig(f, h)
                    if info(f, h, I_NPAR()) > 0 { unify(f, open, tl_at(f.ty, info(f, h, I_PARAMS()), 0)) }
                    if xt_right(f, g, out) { need_call(f, out.d[0], out.d[1], f.ix.at) }
                }
                asked += 1
            }
        }
    }
    f.ix.env = 0
    needs_test(f)
    return asked
}

// Is the first answer of assoc_find or method_find a function with complete arguments?
fn xt_right(f: Front, g: int, out: Ints) -> bool {
    if out.n < 2 { return false }
    return out.d[0] > 0 && f.de.kind.d[out.d[0]] == D_FN() && out.d[1] > 0
}

fn main() -> int {
    let seed = arg_int(0)
    let first = arg_int(1)
    let count = arg_int(2)
    let files = io_argc() - 4
    mut f = front_new()
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    mut z = Fuzz { seed: 1, text: bytes_new(65536), from: bytes_new(65536), ts: ints_new(4096), te: ints_new(4096), pick: 0 - 1 }
    mut out = ints_new(16)
    mut o = bytes_new(4096)
    mut line = bytes_new(100)
    mut msgs = 0
    mut clean = 0
    mut asked = 0
    for n in irange(first, first + count) {
        z.seed = (seed * 1000003 + n) * 7919 + 13
        let file = (n / 16) % files
        if file != z.pick {
            z.pick = file
            z.from = read_file(io_arg(4 + file))
            fz_reset(f)
            let whole = file_add(f, 0, z.from)
            lex_file(f, lx, whole)
            z.ts.n = 0
            z.te.n = 0
            for i in irange(0, f.src.tk.n) { ints_push(z.ts, f.src.ts.d[i]) ; ints_push(z.te, f.src.te.d[i]) }
        }
        fz_make(z)
        if arg_is(3, "show") { write_out(1, z.text) ; continue }
        if arg_is(3, "trace") { line.n = 0 ; put_int(line, n) ; put(line, 10) ; write_out(2, line) }
        fz_reset(f)
        df_reset(f)
        for a in irange(0, files) {
            if a == file { file_add(f, name_of_str(f.nm, io_arg(4 + a)), z.text) } else { file_add(f, name_of_str(f.nm, io_arg(4 + a)), read_file(io_arg(4 + a))) }
        }
        for b in irange(0, files) { lex_file(f, lx, b) }
        for c in irange(0, files) { ints_push(f.mods, parse_file(f, p, c)) ; ints_push(f.modfile, c) }
        collect(f)
        sig_all(f, 1)
        sig_all(f, 0)
        asked += df_ask(f, z, out, o)
        say_end(f)
        msgs += f.dg.code.n
        if f.dg.code.n == 0 { clean += 1 }
    }
    line.n = 0
    put_str(line, "cases ") ; put_int(line, count) ; put_str(line, " messages ") ; put_int(line, msgs) ; put_str(line, " without ") ; put_int(line, clean) ; put_str(line, " questions ") ; put_int(line, asked)
    put(line, 10)
    write_out(1, line)
    return 0
}
