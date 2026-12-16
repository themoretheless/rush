use json

fn run_code_mode() -> int {
    // 1. JSON serialization helpers
    mut raw = u8_buf(5)
    raw[0] = 97; raw[1] = 34; raw[2] = 92; raw[3] = 10; raw[4] = 98
    let q = json_str(str_from_u8(raw, 0, 5))
    if len(q) != 10 { return 1 }
    mut qchk = u8_buf(10)
    u8_write_str(qchk, 0, q)
    if qchk[0] != 34 || qchk[2] != 92 || qchk[3] != 34 || qchk[4] != 92 || qchk[5] != 92 || qchk[6] != 92 || qchk[7] != 110 || qchk[9] != 34 { return 1 }
    if !str_eq(json_int(-42), "-42") { return 2 }
    if !str_eq(json_bool(1), "true") || !str_eq(json_bool(0), "false") { return 3 }

    let obj = json_obj3(json_kv_str("tool", "search"), json_kv_int("limit", 12), json_kv_raw("ok", json_bool(1)))
    if !json_has_key(obj, "tool") || !json_has_key(obj, "limit") || json_has_key(obj, "missing") { return 4 }
    if !str_eq(json_get_str(obj, "tool"), "search") { return 5 }
    if json_get_int(obj, "limit") != 12 { return 6 }

    // 2. tool_input() from RUSH_CODE_INPUT
    let inp = tool_input()
    if !str_eq(json_get_str(inp, "user"), "alex") { return 7 }
    if json_get_int(inp, "limit") != 42 { return 8 }

    // 3. call_tool() bridge (uses RUSH_TOOL_MOCK when running CLI standalone)
    let req = json_obj2(json_kv_str("q", "rush"), json_kv_int("max", 5))
    let resp = call_tool("search", req)
    if !str_eq(json_get_str(resp, "status"), "ok") { return 9 }
    if json_get_int(resp, "count") != 7 { return 10 }

    return 1337
}

run_code_mode()
