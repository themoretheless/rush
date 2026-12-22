// Unit tests for serde (requires codegen/src/lib.r prepended; returns 0 on success).

fn test_serde_buf_nl(s: str) -> u8_buf {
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

fn test_runtime_mask_helpers() -> int {
    if serde_ok() != 0 { return 101 }
    let full3 = serde_mask_all(3)
    if full3 != 7 { return 102 }
    if serde_has_field(full3, 0) != 1 || serde_has_field(full3, 2) != 1 || serde_has_field(full3, 3) != 0 {
        return 103
    }
    if serde_has_field(-1, 0) != 0 || serde_has_field(full3, -1) != 0 || serde_has_field(full3, 62) != 0 {
        return 104
    }
    if serde_require_all(full3, 3) != 0 { return 105 }
    if serde_require_all(5, 3) != serde_err_missing_field() { return 106 }
    if serde_require_mask(-9, full3) != -9 { return 107 }
    if serde_require_mask(5, 5) != 0 { return 108 }
    return 0
}

fn test_emit_json_yaml_and_cross() -> int {
    let schema = "// Header comment^struct Addr { host: str, port: int }^struct Event {^  id: int,^  ok: bool,^  score: float,^  vals: i64_buf,^  addr: Addr^}^"
    let sb = test_serde_buf_nl(schema)
    mut sc = cg_schema_new(64, 512)
    if cg_parse_structs(sb, 0, len(schema), sc) != 0 { return 201 }

    mut out = u8_buf(65536)
    let n = serde_emit(sb, sc, out, 65536, serde_flag_all())
    if n <= 0 { return 202 }

    if u8_find(out, 0, n, "pub fn Addr_default() -> Addr") < 0 { return 203 }
    if u8_find(out, 0, n, "pub fn Event_to_json(") < 0 { return 204 }
    if u8_find(out, 0, n, "pub fn Event_from_json_mask(") < 0 { return 205 }
    if u8_find(out, 0, n, "pub fn Event_from_json_into(") < 0 { return 206 }
    if u8_find(out, 0, n, "pub fn Event_from_json_tape(") < 0 { return 207 }
    if u8_find(out, 0, n, "pub fn Event_to_yaml(") < 0 { return 208 }
    if u8_find(out, 0, n, "pub fn Event_from_yaml_mask(") < 0 { return 209 }
    if u8_find(out, 0, n, "pub fn Event_from_yaml_tape(") < 0 { return 210 }
    if u8_find(out, 0, n, "pub fn Event_json_to_yaml(") < 0 { return 211 }
    if u8_find(out, 0, n, "pub fn Event_yaml_to_json(") < 0 { return 212 }
    if u8_find(out, 0, n, "klen == 5 && jr_key_eq(") < 0 { return 213 }
    return 0
}

fn test_emit_flags_and_overflow() -> int {
    let schema = "struct Tiny { x: int, y: bool }"
    let sb = test_serde_buf_nl(schema)
    mut sc = cg_schema_new(16, 64)
    if cg_parse_structs(sb, 0, len(schema), sc) != 0 { return 301 }

    mut out = u8_buf(16384)
    let nj = serde_emit(sb, sc, out, 16384, serde_flag_json())
    if nj <= 0 { return 302 }
    if u8_find(out, 0, nj, "Tiny_to_json") < 0 { return 303 }
    if u8_find(out, 0, nj, "Tiny_to_yaml") >= 0 { return 304 }
    if u8_find(out, 0, nj, "Tiny_json_to_yaml") >= 0 { return 305 }

    let ny = serde_emit(sb, sc, out, 16384, serde_flag_yaml())
    if ny <= 0 { return 306 }
    if u8_find(out, 0, ny, "Tiny_to_yaml") < 0 { return 307 }
    if u8_find(out, 0, ny, "Tiny_to_json") >= 0 { return 308 }

    mut tiny = u8_buf(32)
    if serde_emit(sb, sc, tiny, 32, serde_flag_all()) != serde_err_cap() { return 309 }
    return 0
}

fn run_tests() -> int {
    mut rc = test_runtime_mask_helpers()
    if rc != 0 { return rc }
    rc = test_emit_json_yaml_and_cross()
    if rc != 0 { return rc }
    rc = test_emit_flags_and_overflow()
    if rc != 0 { return rc }
    if serde_flag_json() + serde_flag_yaml() + serde_flag_cross() != serde_flag_all() { return 901 }
    return 0
}

run_tests()
