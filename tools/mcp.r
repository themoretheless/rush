// Native pure-Rush MCP Code Mode stdio server (`rush mcp`).
// Zero-dependency replacement for tools/rush_mcp.c, compiled AOT via --io --status --emit-asm.

struct Buf {
    data: u8_buf,
    len: int,
    cap: int
}

fn buf_new(cap0: int) -> Buf {
    mut cap = cap0
    if cap < 64 { cap = 64 }
    return Buf { data: u8_buf(cap), len: 0, cap: cap }
}

fn buf_grow(mut b: Buf, need: int) {
    let want = b.len + need
    if want <= b.cap { return 0 }
    mut nc = b.cap
    if nc < 64 { nc = 64 }
    while nc < want { nc = nc * 2 }
    mut nd = u8_buf(nc)
    if b.len > 0 { buf_copy(nd, 0, b.data, 0, b.len) }
    b.data = nd
    b.cap = nc
    return 0
}

fn buf_byte(mut b: Buf, ch: int) {
    buf_grow(b, 1)
    b.data[b.len] = ch
    b.len = b.len + 1
    return 0
}

fn buf_str(mut b: Buf, s: str) {
    let n = len(s)
    if n <= 0 { return 0 }
    buf_grow(b, n)
    u8_write_str(b.data, b.len, s)
    b.len = b.len + n
    return 0
}

fn buf_q(mut b: Buf, s: str) {
    buf_byte(b, 34)
    buf_str(b, s)
    buf_byte(b, 34)
    return 0
}

fn buf_line(mut b: Buf, s: str) {
    buf_str(b, s)
    buf_byte(b, 10)
    return 0
}

fn buf_cstr(mut b: Buf, s: str) {
    buf_str(b, s)
    buf_byte(b, 0)
    return 0
}

fn buf_cstr_no_nul(mut b: Buf, src: u8_buf, n: int) {
    mut k = 0
    while k < n && src[k] != 0 {
        buf_byte(b, src[k])
        k = k + 1
    }
    buf_byte(b, 0)
    return 0
}

fn buf_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    if n <= 0 { return 0 }
    buf_grow(b, n)
    buf_copy(b.data, b.len, src, off, n)
    b.len = b.len + n
    return 0
}

fn buf_int(mut b: Buf, val0: int) {
    buf_grow(b, 24)
    b.len = b.len + u8_write_int(b.data, b.len, val0)
    return 0
}

fn buf_hex_byte(mut b: Buf, val: int) {
    let hi = (val >> 4) & 15
    let lo = val & 15
    if hi < 10 { buf_byte(b, 48 + hi) } else { buf_byte(b, 87 + hi) }
    if lo < 10 { buf_byte(b, 48 + lo) } else { buf_byte(b, 87 + lo) }
    return 0
}

fn buf_to_str(b: Buf) -> str {
    if b.len <= 0 { return "" }
    return io_string(b.data, 0, b.len)
}

fn buf_eq_str(b: Buf, s: str) -> int {
    let n = len(s)
    if b.len != n { return 0 }
    if n == 0 { return 1 }
    return u8_eq(b.data, 0, n, s)
}

fn buf_json_esc_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    buf_byte(b, 34)
    mut run_start = 0
    mut i = 0
    while i < n {
        let c = src[off + i] & 255
        if c == 34 || c == 92 || c < 32 {
            if i > run_start {
                buf_slice(b, src, off + run_start, i - run_start)
            }
            if c == 34 {
                buf_byte(b, 92); buf_byte(b, 34)
            } else if c == 92 {
                buf_byte(b, 92); buf_byte(b, 92)
            } else if c == 8 {
                buf_byte(b, 92); buf_byte(b, 98)
            } else if c == 12 {
                buf_byte(b, 92); buf_byte(b, 102)
            } else if c == 10 {
                buf_byte(b, 92); buf_byte(b, 110)
            } else if c == 13 {
                buf_byte(b, 92); buf_byte(b, 114)
            } else if c == 9 {
                buf_byte(b, 92); buf_byte(b, 116)
            } else {
                buf_byte(b, 92); buf_byte(b, 117)
                buf_byte(b, 48); buf_byte(b, 48)
                buf_hex_byte(b, c)
            }
            run_start = i + 1
        }
        i = i + 1
    }
    if n > run_start {
        buf_slice(b, src, off + run_start, n - run_start)
    }
    buf_byte(b, 34)
    return 0
}

fn buf_json_str(mut b: Buf, s: str) {
    let n = len(s)
    if n <= 0 {
        buf_byte(b, 34)
        buf_byte(b, 34)
        return 0
    }
    mut tmp = u8_buf(n)
    u8_write_str(tmp, 0, s)
    buf_json_esc_slice(b, tmp, 0, n)
    return 0
}

fn write_all(fd: int, data: u8_buf, n: int) {
    mut done = 0
    while done < n {
        let put = io_write(fd, data, done, n - done)
        if put <= 0 { return -1 }
        done = done + put
    }
    return 0
}

fn write_buf_stdout(b: Buf) {
    return write_all(1, b.data, b.len)
}

// ---------------- Minimal strict JSON navigator ----------------

fn is_json_ws(ch: int) -> int {
    if ch == 32 || ch == 9 || ch == 10 || ch == 13 { return 1 }
    return 0
}

fn is_any_ws(ch: int) -> int {
    if ch == 32 || ch == 9 || ch == 10 || ch == 13 || ch == 11 || ch == 12 { return 1 }
    return 0
}

fn is_digit(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return 1 }
    return 0
}

fn hex_val(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return ch - 48 }
    if ch >= 97 && ch <= 102 { return ch - 87 }
    if ch >= 65 && ch <= 70 { return ch - 55 }
    return -1
}

fn to_lower(ch: int) -> int {
    if ch >= 65 && ch <= 90 { return ch + 32 }
    return ch
}

fn skip_ws(src: u8_buf, pos0: int, end: int) -> int {
    mut p = pos0
    while p < end && is_json_ws(src[p]) != 0 {
        p = p + 1
    }
    return p
}

fn skip_str_raw(src: u8_buf, pos0: int, end: int) -> int {
    if pos0 >= end || src[pos0] != 34 { return pos0 }
    mut p = pos0 + 1
    while p < end {
        let c = src[p]
        if c == 92 && p + 1 < end {
            p = p + 2
        } else if c == 34 {
            return p + 1
        } else {
            p = p + 1
        }
    }
    return p
}

fn skip_val(src: u8_buf, pos0: int, end: int) -> int {
    mut p = skip_ws(src, pos0, end)
    if p >= end { return p }
    let first = src[p]
    if first == 34 { return skip_str_raw(src, p, end) }
    if first == 123 || first == 91 {
        let open_ch = first
        let close_ch = if open_ch == 123 { 125 } else { 93 }
        mut depth = 1
        p = p + 1
        while p < end && depth > 0 {
            let c = src[p]
            if c == 34 {
                p = skip_str_raw(src, p, end)
            } else {
                if c == open_ch { depth = depth + 1 }
                else if c == close_ch { depth = depth - 1 }
                p = p + 1
            }
        }
        return p
    }
    while p < end {
        let c = src[p]
        if c == 44 || c == 125 || c == 93 || is_any_ws(c) != 0 {
            break
        }
        p = p + 1
    }
    return p
}

fn decode_unicode_escape(src: u8_buf, p: int, end: int, mut out: Buf) -> int {
    if p + 4 >= end {
        buf_byte(out, 117)
        return p + 1
    }
    mut code = 0
    mut ok = 1
    for k in irange(1, 5) {
        let hv = hex_val(src[p + k])
        if hv < 0 {
            ok = 0
            break
        }
        code = (code << 4) + hv
    }
    if ok == 0 {
        buf_byte(out, 117)
        return p + 1
    }
    if code < 128 {
        buf_byte(out, code)
    } else if code < 2048 {
        buf_byte(out, 192 + (code >> 6))
        buf_byte(out, 128 + (code & 63))
    } else {
        buf_byte(out, 224 + (code >> 12))
        buf_byte(out, 128 + ((code >> 6) & 63))
        buf_byte(out, 128 + (code & 63))
    }
    return p + 5
}

fn decode_json_str(src: u8_buf, pos0: int, end: int, mut out: Buf) -> int {
    mut p = skip_ws(src, pos0, end)
    if p >= end || src[p] != 34 { return -1 }
    p = p + 1
    while p < end && src[p] != 34 {
        let c = src[p]
        if c == 92 && p + 1 < end {
            p = p + 1
            let esc = src[p]
            if esc == 34 { buf_byte(out, 34); p = p + 1 }
            else if esc == 92 { buf_byte(out, 92); p = p + 1 }
            else if esc == 47 { buf_byte(out, 47); p = p + 1 }
            else if esc == 98 { buf_byte(out, 8); p = p + 1 }
            else if esc == 102 { buf_byte(out, 12); p = p + 1 }
            else if esc == 110 { buf_byte(out, 10); p = p + 1 }
            else if esc == 114 { buf_byte(out, 13); p = p + 1 }
            else if esc == 116 { buf_byte(out, 9); p = p + 1 }
            else if esc == 117 { p = decode_unicode_escape(src, p, end, out) }
            else { buf_byte(out, esc); p = p + 1 }
        } else {
            buf_byte(out, c)
            p = p + 1
        }
    }
    if p < end && src[p] == 34 { p = p + 1 }
    return p
}

fn find_obj_field(src: u8_buf, pos0: int, end: int, target_key: str) -> int {
    mut p = skip_ws(src, pos0, end)
    if p >= end || src[p] != 123 { return -1 }
    p = p + 1
    mut key_buf = buf_new(64)
    while p < end {
        p = skip_ws(src, p, end)
        if p >= end || src[p] == 125 { break }
        if src[p] == 44 {
            p = p + 1
        } else if src[p] != 34 {
            break
        } else {
            key_buf.len = 0
            let after_key = decode_json_str(src, p, end, key_buf)
            if after_key < 0 { break }
            p = skip_ws(src, after_key, end)
            if p >= end || src[p] != 58 { break }
            p = skip_ws(src, p + 1, end)
            if buf_eq_str(key_buf, target_key) != 0 { return p }
            p = skip_val(src, p, end)
        }
    }
    return -1
}

fn extract_raw_val(src: u8_buf, val_pos: int, end: int, mut out: Buf) -> int {
    if val_pos < 0 { return 0 }
    let s = skip_ws(src, val_pos, end)
    let e = skip_val(src, s, end)
    if e <= s { return 0 }
    buf_slice(out, src, s, e - s)
    return 1
}

fn get_obj_str(src: u8_buf, obj_pos: int, end: int, key: str, mut out: Buf) -> int {
    let v = find_obj_field(src, obj_pos, end, key)
    if v < 0 { return 0 }
    if decode_json_str(src, v, end, out) < 0 { return 0 }
    return 1
}

fn get_obj_int(src: u8_buf, obj_pos: int, end: int, key: str, def_val: int) -> int {
    let v0 = find_obj_field(src, obj_pos, end, key)
    if v0 < 0 { return def_val }
    mut p = skip_ws(src, v0, end)
    if p >= end { return def_val }
    mut neg = 0
    if src[p] == 45 {
        neg = 1
        p = p + 1
    }
    if p >= end || is_digit(src[p]) == 0 { return def_val }
    mut acc = 0
    while p < end && is_digit(src[p]) != 0 {
        acc = acc * 10 + (src[p] - 48)
        p = p + 1
    }
    if neg != 0 { return 0 - acc }
    return acc
}

// ---------------- Rush binary resolution & sandbox execution ----------------

fn is_executable_file(path: str) -> int {
    if len(path) == 0 { return 0 }
    let real = io_realpath(path)
    if len(real) == 0 { return 0 }
    let mode = io_stat(real, 1)
    if mode < 0 { return 0 }
    if (mode & 61440) != 32768 { return 0 }
    if (mode & 73) == 0 { return 0 }
    return 1
}

fn dirname_join(path: str, suffix: str) -> str {
    let n = len(path)
    if n <= 0 { return "" }
    mut tb = u8_buf(n)
    u8_write_str(tb, 0, path)
    mut slash = -1
    mut i = n - 1
    while i >= 0 {
        if tb[i] == 47 {
            slash = i
            break
        }
        i = i - 1
    }
    mut out = buf_new(n + len(suffix) + 4)
    if slash < 0 {
        buf_str(out, ".")
    } else if slash > 0 {
        buf_slice(out, tb, 0, slash)
    }
    buf_str(out, suffix)
    return buf_to_str(out)
}

fn resolve_rush_bin() -> str {
    let env_bin = io_env("RUSH_BIN")
    if is_executable_file(env_bin) != 0 {
        return env_bin
    }
    let self_path = io_source()
    if len(self_path) > 0 {
        let c1 = dirname_join(self_path, "/../bin/rush")
        if is_executable_file(c1) != 0 { return io_realpath(c1) }
        let c2 = dirname_join(self_path, "/../../bin/rush")
        if is_executable_file(c2) != 0 { return io_realpath(c2) }
        let c3 = dirname_join(self_path, "/../rush")
        if is_executable_file(c3) != 0 { return io_realpath(c3) }
        let c4 = dirname_join(self_path, "/rush")
        if is_executable_file(c4) != 0 { return io_realpath(c4) }
    }
    // The working directory is the project being served, not a trusted install location,
    // so no binary is ever picked up relative to it.
    return "rush"
}

fn make_temp_path() -> str {
    mut rb = u8_buf(8)
    io_random(rb, 0, 8)
    mut p = buf_new(128)
    buf_str(p, "/tmp/rush_mcp_")
    buf_int(p, io_now_ms())
    buf_byte(p, 95)
    buf_int(p, io_serial())
    buf_byte(p, 95)
    for i in irange(0, 8) {
        buf_hex_byte(p, rb[i])
    }
    buf_str(p, ".out")
    return buf_to_str(p)
}

fn run_rush_code_mode(rush_bin: str, code: Buf, has_input: int, input_json: Buf, timeout0: int, mut out: Buf) -> int {
    mut timeout_ms = timeout0
    if timeout_ms < 10 { timeout_ms = 10 }
    if timeout_ms > 60000 { timeout_ms = 60000 }

    mut cmd = buf_new(code.len + input_json.len + 256)
    buf_cstr(cmd, "/usr/bin/env")
    if has_input != 0 {
        // Note: BSD /usr/bin/env treats "--" after NAME=VALUE as the command name.
        buf_str(cmd, "RUSH_CODE_INPUT=")
        buf_cstr_no_nul(cmd, input_json.data, input_json.len)
    } else {
        buf_cstr(cmd, "-u")
        buf_cstr(cmd, "RUSH_CODE_INPUT")
    }
    buf_cstr(cmd, rush_bin)
    buf_cstr(cmd, "--code-mode")
    buf_cstr(cmd, "--timeout-ms")
    buf_int(cmd, timeout_ms)
    buf_byte(cmd, 0)
    buf_cstr(cmd, "-e")
    buf_cstr_no_nul(cmd, code.data, code.len)

    if cmd.len > 262144 {
        buf_str(out, "{")
        buf_q(out, "ok"); buf_str(out, ":false,")
        buf_q(out, "error"); buf_str(out, ":")
        buf_q(out, "code_or_input_too_large")
        buf_str(out, "}")
        return 1
    }

    let tmp_path = make_temp_path()
    let fd = io_open(tmp_path, 2)
    if fd < 0 {
        buf_str(out, "{")
        buf_q(out, "ok"); buf_str(out, ":false,")
        buf_q(out, "error"); buf_str(out, ":")
        buf_q(out, "pipe_failed")
        buf_str(out, "}")
        return 1
    }
    // Unlink immediately so no temp file ever leaks on crash or signal.
    io_unlink(tmp_path)

    let rc = io_run(cmd.data, cmd.len, fd, fd)
    if rc < 0 {
        io_close(fd)
        buf_str(out, "{")
        buf_q(out, "ok"); buf_str(out, ":false,")
        buf_q(out, "error"); buf_str(out, ":")
        buf_q(out, "fork_failed")
        buf_str(out, "}")
        return 1
    }

    let sz = io_seek(fd, 0, 2)
    io_seek(fd, 0, 0)
    if sz > 0 {
        buf_grow(out, sz)
        mut done = 0
        while done < sz {
            let got = io_read(fd, out.data, out.len + done, sz - done)
            if got <= 0 { break }
            done = done + got
        }
        out.len = out.len + done
    }
    io_close(fd)

    while out.len > 0 {
        let last = out.data[out.len - 1]
        if last == 10 || last == 13 {
            out.len = out.len - 1
        } else {
            break
        }
    }
    return rc
}

// ---------------- Built-in Rush Code Mode catalog for `search` ----------------

fn buf_contains_ci(hay: Buf, needle: Buf) -> int {
    if needle.len == 0 { return 1 }
    if needle.len == 1 && needle.data[0] == 42 { return 1 }
    if needle.len > hay.len { return 0 }
    let lim = hay.len - needle.len + 1
    for i in irange(0, lim) {
        mut ok = 1
        for j in irange(0, needle.len) {
            if to_lower(hay.data[i + j]) != to_lower(needle.data[j]) {
                ok = 0
                break
            }
        }
        if ok != 0 { return 1 }
    }
    return 0
}

fn fill_catalog_entry(idx: int, mut topic: Buf, mut summary: Buf) {
    topic.len = 0
    summary.len = 0
    if idx == 0 {
        buf_str(topic, "code_mode builtins")
        buf_line(summary, "tool_input() -> str              // reads RUSH_CODE_INPUT JSON payload")
        buf_line(summary, "call_tool(name: str, args: str) -> str // invokes host tool (JSON in/out)")
        buf_line(summary, "str_from_u8(buf: u8_buf, off: int, len: int) -> str // byte slice -> str")
        buf_str(summary, "Sandbox: --io and asm() are disabled; --timeout-ms enforces execution limit.")
    } else if idx == 1 {
        buf_str(topic, "use json")
        buf_line(summary, "json_str(s: str) -> str          // escaped JSON string literal")
        buf_line(summary, "json_int(n: int) -> str          // decimal integer string")
        buf_str(summary, "json_bool(b: int) -> str         // ")
        buf_q(summary, "true")
        buf_str(summary, " / ")
        buf_q(summary, "false")
        buf_byte(summary, 10)
        buf_line(summary, "json_kv_str(k: str, v: str) -> str / json_kv_int / json_kv_raw")
        buf_line(summary, "json_obj2(a, b) -> str / json_obj3(a, b, c) -> str")
        buf_str(summary, "json_has_key(json, key) -> int / json_get_str(json, key) -> str / json_get_int(json, key) -> int")
    } else if idx == 2 {
        buf_str(topic, "use result")
        buf_line(summary, "Option<T> { None, Some(T) }: is_some, is_none, unwrap, unwrap_or, expect, `?` operator, `dyn as? T`")
        buf_line(summary, "Result<T, E> { Ok(T), Err(E) }: is_ok, is_err, unwrap, unwrap_or, unwrap_err, unwrap_err_or, expect, expect_err, `?` operator")
        buf_str(summary, "trait Error { fn kind(self) -> str, fn message(self) -> str, fn code(self) -> int = 0 } + `err is Type` / `err as Type` / `err as? Type`")
    } else if idx == 3 {
        buf_str(topic, "use linq")
        buf_line(summary, "Fn1<A, R> / Fn2<A, B, R> monomorphized functors + pipe-friendly .NET 11 LINQ over Vec<T>:")
        buf_line(summary, "where_vec, select, select_many, first, first_where, last, single, element_at, any_vec, any_where, all_where, count_vec, count_where, contains_vec, sequence_equal")
        buf_line(summary, "take, skip, take_last, skip_last, take_while, skip_while, chunk, reverse, concat_vec, append, prepend, zip, index, range_vec, repeat_vec")
        buf_line(summary, "distinct, distinct_by, union_vec, intersect, except, to_set, aggregate, sum_int, sum_float, avg_float, min_int, max_int, min_float, max_float, sum_by_int, min_by_int, max_by_int")
        buf_str(summary, "order_by_int, order_by_int_desc, group_by, count_by, aggregate_by, join, left_join, right_join")
    } else if idx == 4 {
        buf_str(topic, "use collections")
        buf_line(summary, "Vec<T>: vec_new(zero), push, pop, get, set, len, clear, v[i], for x in v")
        buf_line(summary, "Map<K, V>: map_new(zk, zv), insert, get, get_or, contains, remove, keys, values, m[k], for e in m")
        buf_line(summary, "Set<T>: set_new(zero), insert, contains, remove, values, len, for x in s")
        buf_line(summary, "Deque<T>: deque_new(zero), push_back, push_front, pop_back, pop_front, front, back, for x in d")
        buf_line(summary, "Heap<T>: heap_new(zero), push, peek, pop, len, is_empty")
        buf_str(summary, "SyncMap<K, V>: sync_map_new(zk, zv), insert, get, get_or, contains, remove, len")
    } else if idx == 5 {
        buf_str(topic, "use math / tensor / pipe / packages")
        buf_line(summary, "math: Vec2/Vec3/Vec4 (+,-,*, dot, cross, length, normalize), Matrix, matmul, solve")
        buf_line(summary, "tensor: Tensor views, tensor2/3/4, reshape, swap_axes, slice_axis, pack_tensor")
        buf_line(summary, "pipe: PipeQueue (bounded ring buffer), CancelToken (budgets & deadlines)")
        buf_str(summary, "Workspace packages (via rush pkg): llm, gfx, airbug, log, otlp, hub, http, json, yaml, serde")
    } else {
        buf_str(topic, "traits / generics / concurrency")
        buf_line(summary, "Traits: trait Name { type Item; fn ... }, trait B: A + C (supertraits), dyn Trait")
        buf_line(summary, "Standard traits (use collections): Iterator, Hash, Display, Eq<T>, Clone<T>")
        buf_line(summary, "Loops: for i in irange(a, b), for x in arr, for x in vec/map/set/deque/iter")
        buf_str(summary, "Concurrency: spawn { ... }, await t, par_for(n, i => ...), mutex(val), m.lock(x => ...)")
    }
    return 0
}

// ---------------- JSON-RPC / MCP handlers ----------------

fn emit_resp_prefix(mut resp: Buf, id_raw: Buf) {
    buf_str(resp, "{")
    buf_q(resp, "jsonrpc"); buf_str(resp, ":"); buf_q(resp, "2.0")
    buf_str(resp, ",")
    buf_q(resp, "id"); buf_str(resp, ":")
    buf_slice(resp, id_raw.data, 0, id_raw.len)
    return 0
}

fn emit_content_text_resp(id_raw: Buf, text: Buf, is_err: int) {
    mut resp = buf_new(text.len + 160)
    emit_resp_prefix(resp, id_raw)
    buf_str(resp, ","); buf_q(resp, "result"); buf_str(resp, ":{")
    buf_q(resp, "content"); buf_str(resp, ":[{")
    buf_q(resp, "type"); buf_str(resp, ":"); buf_q(resp, "text")
    buf_str(resp, ","); buf_q(resp, "text"); buf_str(resp, ":")
    buf_json_esc_slice(resp, text.data, 0, text.len)
    buf_str(resp, "}],"); buf_q(resp, "isError"); buf_str(resp, ":")
    if is_err != 0 { buf_str(resp, "true") } else { buf_str(resp, "false") }
    buf_str(resp, "}}")
    buf_byte(resp, 10)
    write_buf_stdout(resp)
    return 0
}

fn send_json_error(id_raw: Buf, code: int, msg: str) {
    mut resp = buf_new(192)
    buf_str(resp, "{")
    buf_q(resp, "jsonrpc"); buf_str(resp, ":"); buf_q(resp, "2.0")
    buf_str(resp, ","); buf_q(resp, "id"); buf_str(resp, ":")
    if id_raw.len > 0 {
        buf_slice(resp, id_raw.data, 0, id_raw.len)
    } else {
        buf_str(resp, "null")
    }
    buf_str(resp, ","); buf_q(resp, "error"); buf_str(resp, ":{")
    buf_q(resp, "code"); buf_str(resp, ":"); buf_int(resp, code)
    buf_str(resp, ","); buf_q(resp, "message"); buf_str(resp, ":")
    buf_json_str(resp, msg)
    buf_str(resp, "}}")
    buf_byte(resp, 10)
    write_buf_stdout(resp)
    return 0
}

fn handle_initialize(id_raw: Buf) {
    mut resp = buf_new(256)
    emit_resp_prefix(resp, id_raw)
    buf_str(resp, ","); buf_q(resp, "result"); buf_str(resp, ":{")
    buf_q(resp, "protocolVersion"); buf_str(resp, ":"); buf_q(resp, "2024-11-05")
    buf_str(resp, ","); buf_q(resp, "capabilities"); buf_str(resp, ":{"); buf_q(resp, "tools"); buf_str(resp, ":{}}")
    buf_str(resp, ","); buf_q(resp, "serverInfo"); buf_str(resp, ":{")
    buf_q(resp, "name"); buf_str(resp, ":"); buf_q(resp, "rush-code-mode")
    buf_str(resp, ","); buf_q(resp, "version"); buf_str(resp, ":"); buf_q(resp, "0.1.0")
    buf_str(resp, "}}}")
    buf_byte(resp, 10)
    write_buf_stdout(resp)
    return 0
}

fn handle_ping(id_raw: Buf) {
    mut resp = buf_new(96)
    emit_resp_prefix(resp, id_raw)
    buf_str(resp, ","); buf_q(resp, "result"); buf_str(resp, ":{}}")
    buf_byte(resp, 10)
    write_buf_stdout(resp)
    return 0
}

fn emit_schema_prop(mut r: Buf, name: str, ty: str, desc: str) {
    buf_q(r, name); buf_str(r, ":{")
    buf_q(r, "type"); buf_str(r, ":"); buf_q(r, ty)
    buf_str(r, ","); buf_q(r, "description"); buf_str(r, ":"); buf_q(r, desc)
    buf_str(r, "}")
    return 0
}

fn handle_tools_list(id_raw: Buf) {
    mut r = buf_new(1024)
    emit_resp_prefix(r, id_raw)
    buf_str(r, ","); buf_q(r, "result"); buf_str(r, ":{"); buf_q(r, "tools"); buf_str(r, ":[")

    // search tool
    buf_str(r, "{")
    buf_q(r, "name"); buf_str(r, ":"); buf_q(r, "search")
    buf_str(r, ","); buf_q(r, "description"); buf_str(r, ":")
    buf_q(r, "Search Rush Code Mode builtins, core stdlib modules (json, collections, linq, result, math, tensor, pipe), and language syntax.")
    buf_str(r, ","); buf_q(r, "inputSchema"); buf_str(r, ":{")
    buf_q(r, "type"); buf_str(r, ":"); buf_q(r, "object")
    buf_str(r, ","); buf_q(r, "properties"); buf_str(r, ":{")
    emit_schema_prop(r, "query", "string", "Keyword to filter catalog (empty string returns everything)")
    buf_str(r, "},"); buf_q(r, "required"); buf_str(r, ":["); buf_q(r, "query"); buf_str(r, "]}}")

    buf_str(r, ",")

    // execute tool
    buf_str(r, "{")
    buf_q(r, "name"); buf_str(r, ":"); buf_q(r, "execute")
    buf_str(r, ","); buf_q(r, "description"); buf_str(r, ":")
    buf_q(r, "Compile and run a sandboxed Rush script in ARM64 JIT --code-mode with timeout enforcement (blocks file/network --io and inline asm). Returns JSON {ok,result} or structured compiler/runtime error.")
    buf_str(r, ","); buf_q(r, "inputSchema"); buf_str(r, ":{")
    buf_q(r, "type"); buf_str(r, ":"); buf_q(r, "object")
    buf_str(r, ","); buf_q(r, "properties"); buf_str(r, ":{")
    emit_schema_prop(r, "code", "string", "Rush source code to compile and evaluate")
    buf_str(r, ",")
    emit_schema_prop(r, "input_json", "string", "Optional JSON payload passed to tool_input()")
    buf_str(r, ",")
    emit_schema_prop(r, "timeout_ms", "integer", "Execution timeout in ms (10..60000, default 5000)")
    buf_str(r, "},"); buf_q(r, "required"); buf_str(r, ":["); buf_q(r, "code"); buf_str(r, "]}}")

    buf_str(r, "]}}")
    buf_byte(r, 10)
    write_buf_stdout(r)
    return 0
}

fn handle_search(id_raw: Buf, line: u8_buf, args_pos: int, line_end: int) {
    mut query = buf_new(64)
    mut has_query = 0
    if args_pos >= 0 {
        has_query = get_obj_str(line, args_pos, line_end, "query", query)
    }
    mut txt = buf_new(2048)
    mut topic = buf_new(128)
    mut summary = buf_new(1024)
    mut matched = 0
    for i in irange(0, 7) {
        fill_catalog_entry(i, topic, summary)
        if has_query == 0 || buf_contains_ci(topic, query) != 0 || buf_contains_ci(summary, query) != 0 {
            if matched > 0 {
                buf_byte(txt, 10)
                buf_byte(txt, 10)
            }
            buf_str(txt, "## ")
            buf_slice(txt, topic.data, 0, topic.len)
            buf_byte(txt, 10)
            buf_slice(txt, summary.data, 0, summary.len)
            matched = matched + 1
        }
    }
    if matched == 0 {
        buf_str(txt, "No matching Rush Code Mode entries. Try empty query ")
        buf_byte(txt, 34); buf_byte(txt, 34)
        buf_str(txt, " for full catalog.")
    }
    emit_content_text_resp(id_raw, txt, 0)
    return 0
}

fn handle_execute(rush_bin: str, id_raw: Buf, line: u8_buf, args_pos: int, line_end: int) {
    mut code = buf_new(256)
    mut has_code = 0
    if args_pos >= 0 {
        has_code = get_obj_str(line, args_pos, line_end, "code", code)
    }
    if has_code == 0 {
        mut err_txt = buf_new(64)
        buf_str(err_txt, "{")
        buf_q(err_txt, "ok"); buf_str(err_txt, ":false,")
        buf_q(err_txt, "error"); buf_str(err_txt, ":")
        buf_q(err_txt, "missing_code_argument")
        buf_str(err_txt, "}")
        emit_content_text_resp(id_raw, err_txt, 1)
        return 0
    }
    mut input_json = buf_new(256)
    let has_input = get_obj_str(line, args_pos, line_end, "input_json", input_json)
    let timeout_ms = get_obj_int(line, args_pos, line_end, "timeout_ms", 5000)

    mut output = buf_new(1024)
    let rc = run_rush_code_mode(rush_bin, code, has_input, input_json, timeout_ms, output)
    if output.len == 0 {
        if rc == 0 {
            buf_str(output, "{")
            buf_q(output, "ok"); buf_str(output, ":true,")
            buf_q(output, "result"); buf_str(output, ":null}")
        } else {
            buf_str(output, "{")
            buf_q(output, "ok"); buf_str(output, ":false,")
            buf_q(output, "error"); buf_str(output, ":")
            buf_q(output, "execution_failed")
            buf_str(output, "}")
        }
    }
    let is_err = if rc == 0 { 0 } else { 1 }
    emit_content_text_resp(id_raw, output, is_err)
    return 0
}

fn process_line(rush_bin: str, line: u8_buf, start0: int, end: int) {
    let p = skip_ws(line, start0, end)
    if p >= end { return 0 }

    mut id_raw = buf_new(64)
    let id_ptr = find_obj_field(line, p, end, "id")
    if extract_raw_val(line, id_ptr, end, id_raw) == 0 {
        // Notification (no id): ignore silently per JSON-RPC 2.0
        return 0
    }

    mut method = buf_new(64)
    if get_obj_str(line, p, end, "method", method) == 0 {
        send_json_error(id_raw, -32600, "Invalid Request")
        return 0
    }

    if buf_eq_str(method, "initialize") != 0 {
        handle_initialize(id_raw)
    } else if buf_eq_str(method, "ping") != 0 {
        handle_ping(id_raw)
    } else if buf_eq_str(method, "tools/list") != 0 {
        handle_tools_list(id_raw)
    } else if buf_eq_str(method, "tools/call") != 0 {
        let params_pos = find_obj_field(line, p, end, "params")
        mut tname = buf_new(64)
        mut has_name = 0
        mut targs = -1
        if params_pos >= 0 {
            has_name = get_obj_str(line, params_pos, end, "name", tname)
            targs = find_obj_field(line, params_pos, end, "arguments")
        }
        if has_name != 0 && buf_eq_str(tname, "search") != 0 {
            handle_search(id_raw, line, targs, end)
        } else if has_name != 0 && buf_eq_str(tname, "execute") != 0 {
            handle_execute(rush_bin, id_raw, line, targs, end)
        } else {
            send_json_error(id_raw, -32601, "Unknown tool")
        }
    } else {
        send_json_error(id_raw, -32601, "Method not found")
    }
    return 0
}

fn main_loop() -> int {
    let rush_bin = resolve_rush_bin()
    mut chunk = u8_buf(8192)
    mut pending = buf_new(8192)

    loop {
        let n = io_read(0, chunk, 0, 8192)
        if n <= 0 {
            if pending.len > 0 {
                io_region(1)
                process_line(rush_bin, pending.data, 0, pending.len)
                io_region(0)
                io_reset(1)
            }
            break
        }
        buf_slice(pending, chunk, 0, n)

        mut consumed = 0
        while consumed < pending.len {
            let nl = u8_find_byte(pending.data, consumed, pending.len, 10)
            if nl < 0 { break }
            io_region(1)
            process_line(rush_bin, pending.data, consumed, nl)
            io_region(0)
            io_reset(1)
            consumed = nl + 1
        }
        if consumed > 0 {
            let rem = pending.len - consumed
            if rem > 0 {
                buf_copy(pending.data, 0, pending.data, consumed, rem)
            }
            pending.len = rem
        }
    }
    return 0
}

main_loop()
