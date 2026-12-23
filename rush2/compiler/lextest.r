// lextest FILE [quiet]   prints the tokens
fn main() -> int {
    mut f = front_new()
    mut x = lexer_new(f)
    let text = read_file(io_arg(0))
    let file = file_add(f, name_of_str(f.nm, io_arg(0)), text)
    lex_file(f, x, file)
    say_end(f)
    mut o = bytes_new(65536)
    if io_argc() < 2 {
        for i in irange(0, f.src.tk.n) {
            put_int(o, f.src.tk.d[i])
            if f.src.tnl.d[i] == 1 { put(o, 42) }
            put(o, 32)
            put_slice(o, f.src.text.d, f.src.ts.d[i], f.src.te.d[i] - f.src.ts.d[i])
            let k = f.src.tk.d[i]
            if k == TK_STR() || k == TK_FTEXT() || k == TK_FSPEC() || k == TK_BYTES() {
                put_str(o, " = [")
                put_slice(o, f.src.lits.d, f.src.ls.d[f.src.tv.d[i]], f.src.ln.d[f.src.tv.d[i]])
                put(o, 93)
            }
            if k == TK_INT() || k == TK_CHAR() || k == TK_BIG() { put_str(o, " = ") ; put_int(o, f.src.tv.d[i]) }
            put(o, 10)
        }
    }
    put_str(o, "tokens ") ; put_int(o, f.src.tk.n) ; put_str(o, " comments ") ; put_int(o, f.src.cs.n) ; put(o, 10)
    for d in irange(0, f.dg.code.n) {
        put_int(o, line_of(f, f.dg.at.d[d])) ; put(o, 58) ; put_int(o, column_of(f, f.dg.at.d[d])) ; put_str(o, " E") ; put_int(o, f.dg.code.d[d]) ; put(o, 32)
        put_slice(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msgn.d[d]) ; put(o, 10)
    }
    write_out(1, o)
    return 0
}
