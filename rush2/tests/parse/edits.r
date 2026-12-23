// Repairs with several places are written together or not at all; the outer one of two forms that begin together stands outside
fn main() -> int {
    mut f = front_new()
    mut x = lexer_new(f)
    mut p = parser_new(f)
    mut b = bytes_new(100)
    put_str(b, "fn main() { let y = a as f32 as f64 }") ; put(b, 10)
    put_str(b, "fn g(q: int) { }") ; put(b, 10)
    let file = file_add(f, name_of_str(f.nm, "a.rush"), b)
    lex_file(f, x, file)
    let s = f.src.starts.d[file]
    // inner form first, as a parser reads it: a as f32
    let d = err(f, 1521, s + 20, s + 28)
    say(f, "inner")
    fix(f, d, s + 20, s + 20, 1) ; say(f, "f32(")
    fix_also(f, s + 21, s + 28) ; say(f, ")")
    let e = err(f, 1521, s + 20, s + 35)
    say(f, "outer")
    fix(f, e, s + 20, s + 20, 1) ; say(f, "f64(")
    fix_also(f, s + 28, s + 35) ; say(f, ")")
    // one of its places lies inside of another repair: it is left out as a whole
    let g = err(f, 500, s + 41, s + 42)
    say(f, "torn")
    fix(f, g, s + 3, s + 7, 1) ; say(f, "MAIN")
    fix_also(f, s + 24, s + 26) ; say(f, "XX")
    let h = err(f, 501, s + 41, s + 42)
    say(f, "whole")
    fix(f, h, s + 41, s + 42, 1) ; say(f, "h")
    fix_also(f, s + 43, s + 44) ; say(f, "r")
    mut o = bytes_new(1000)
    put_int(o, fixes_apply(f, file, 1, o)) ; put(o, 10)
    diags_text(f, o)
    diags_json(f, o) ; put(o, 10)
    write_out(1, o)
    return 0
}
