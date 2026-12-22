// Unit tests for codegen (returns 0 on success, non-zero error code on failure).

fn test_buf_nl(s: str) -> u8_buf {
    let n = len(s)
    mut b = u8_buf(n + 8)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        if b[i] == 94 { b[i] = 10 }
        i += 1
    }
    return b
}

fn test_parse_structs_and_defaults() -> int {
    let schema = "// Schema^struct Addr { host: str, port: int }^struct Event {^  id: int,^  ok: bool,^  score: f64,^  nums: i64_buf,^  vals: f64_buf,^  addr: Addr^}^"
    let sb = test_buf_nl(schema)
    mut sc = cg_schema_new(64, 512)
    if cg_parse_structs(sb, 0, len(schema), sc) != cg_ok() { return 101 }
    if cg_schema_structs(sc) != 2 || cg_schema_fields(sc) != 8 { return 102 }
    if cg_schema_err(sc) != 0 { return 103 }
    // One type of field after another gives back the number of that type
    let every = "struct T { a: int, b: float, c: f64, d: bool, e: str, f: i64_buf, g: f64_buf, h: T }"
    let eb = test_buf_nl(every)
    mut es = cg_schema_new(8, 64)
    if cg_parse_structs(eb, 0, len(every), es) != 0 || cg_schema_err_pos(es) != 0 { return 108 }
    let want = i64_buf[cg_ty_int(), cg_ty_float(), cg_ty_f64(), cg_ty_bool(), cg_ty_str(), cg_ty_i64_buf(), cg_ty_f64_buf(), cg_ty_struct()]
    for i in irange(0, 8) { if es.f_kind[i] != want[i] { return 109 } }

    mut out = u8_buf(16384)
    let n = cg_emit_defaults(sb, sc, out, 16384)
    if n <= 0 { return 104 }
    if u8_find(out, 0, n, "pub fn Addr_default() -> Addr") < 0 { return 105 }
    if u8_find(out, 0, n, "pub fn Event_default() -> Event") < 0 { return 106 }
    if u8_find(out, 0, n, "addr: Addr_default()") < 0 { return 107 }
    return 0
}

fn test_out_and_errors() -> int {
    mut b = u8_buf(64)
    mut o = cg_out_new(b, 32)
    if cg_emit_str(o, "hello ") != 0 { return 201 }
    if cg_emit_int(o, 42) != 0 { return 202 }
    if cg_out_len(o) != 8 || cg_out_err(o) != 0 { return 203 }
    if cg_emit_str(o, "0123456789abcdef0123456789abcdef") != cg_err_cap() { return 204 }
    if cg_out_err(o) != cg_err_cap() { return 205 }

    mut lines = cg_out_new(b, 4)
    if cg_emit_line(lines, "abc") != 0 || cg_out_len(lines) != 4 || b[3] != 10 { return 211 }
    if cg_emit_line(lines, "") != cg_err_cap() || cg_out_len(lines) != 4 { return 212 }

    mut sc = cg_schema_new(4, 16)
    let bad_ty = "struct Bad { f: UnknownType }"
    let bt = test_buf_nl(bad_ty)
    if cg_parse_structs(bt, 0, len(bad_ty), sc) != cg_err_type() { return 206 }

    let bad_syn = "struct Broken { x }"
    let bs = test_buf_nl(bad_syn)
    if cg_parse_structs(bs, 0, len(bad_syn), sc) != cg_err_syntax() { return 207 }

    let cap_in = "struct A { a: int } struct B { b: int } struct C { c: int } struct D { d: int } struct E { e: int }"
    let bc = test_buf_nl(cap_in)
    if cg_parse_structs(bc, 0, len(cap_in), sc) != cg_err_cap() { return 208 }

    mut tiny = u8_buf(8)
    let ok_in = "struct T { x: int }"
    let bo = test_buf_nl(ok_in)
    if cg_parse_structs(bo, 0, len(ok_in), sc) != 0 { return 209 }
    if cg_emit_defaults(bo, sc, tiny, 8) != -8 { return 210 }
    return 0
}

fn run_tests() -> int {
    mut rc = test_parse_structs_and_defaults()
    if rc != 0 { return rc }
    rc = test_out_and_errors()
    if rc != 0 { return rc }
    return 0
}

run_tests()
