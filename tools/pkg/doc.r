// Built-in `rush doc [--md|--json|--html] <file.r> [symbol]` command (Variant A doc comments).

fn doc_ch(c: int) -> int {
    mut b = u8_buf(1)
    b[0] = c
    return io_write(1, b, 0, 1)
}

fn doc_str(s: str) -> int {
    mut b = u8_buf(len(s))
    u8_write_str(b, 0, s)
    return io_write(1, b, 0, len(s))
}

fn doc_span(buf: u8_buf, start: int, end: int) -> int {
    if end <= start { return 0 }
    return io_write(1, buf, start, end - start)
}

fn doc_json_esc(buf: u8_buf, start: int, end: int) -> int {
    mut i = start
    while i < end {
        let c = buf[i]
        if c == 34 { doc_ch(92); doc_ch(34) }
        else if c == 92 { doc_ch(92); doc_ch(92) }
        else if c == 10 { doc_ch(92); doc_ch(110) }
        else if c == 13 { }
        else { io_write(1, buf, i, 1) }
        i += 1
    }
    return 0
}

fn doc_starts(buf: u8_buf, pos: int, end: int, pat: str) -> int {
    let plen = len(pat)
    if end - pos < plen { return 0 }
    return u8_eq(buf, pos, plen, pat)
}

fn doc_ws(buf: u8_buf, pos: int, end: int) -> int {
    mut i = pos
    while i < end && (buf[i] == 32 || buf[i] == 9) { i += 1 }
    return i
}

fn doc_eol(buf: u8_buf, pos: int, end: int) -> int {
    mut i = pos
    while i < end && buf[i] != 10 { i += 1 }
    return i
}

fn doc_trim_cr(buf: u8_buf, start: int, end: int) -> int {
    mut e = end
    if e > start && buf[e - 1] == 13 { e -= 1 }
    return e
}

fn doc_is_decl(buf: u8_buf, pos: int, end: int) -> int {
    if doc_starts(buf, pos, end, "fn ") { return 1 }
    if doc_starts(buf, pos, end, "struct ") { return 1 }
    if doc_starts(buf, pos, end, "readonly struct ") { return 1 }
    if doc_starts(buf, pos, end, "enum ") { return 1 }
    if doc_starts(buf, pos, end, "trait ") { return 1 }
    if doc_starts(buf, pos, end, "impl ") { return 1 }
    if doc_starts(buf, pos, end, "impl<") { return 1 }
    if doc_starts(buf, pos, end, "pub fn ") { return 1 }
    if doc_starts(buf, pos, end, "pub struct ") { return 1 }
    if doc_starts(buf, pos, end, "pub readonly struct ") { return 1 }
    if doc_starts(buf, pos, end, "pub enum ") { return 1 }
    if doc_starts(buf, pos, end, "pub trait ") { return 1 }
    if doc_starts(buf, pos, end, "async fn ") { return 1 }
    return 0
}

fn doc_sig_end(buf: u8_buf, start: int, end: int) -> int {
    mut i = start
    while i < end && buf[i] != 123 { i += 1 }
    while i > start && (buf[i - 1] == 32 || buf[i - 1] == 9) { i -= 1 }
    return i
}

fn doc_match_sym(buf: u8_buf, start: int, end: int, sym: str) -> int {
    if len(sym) == 0 { return 1 }
    mut p = start
    if doc_starts(buf, p, end, "pub ") { p += 4 }
    if doc_starts(buf, p, end, "async ") { p += 6 }
    if doc_starts(buf, p, end, "readonly ") { p += 9 }
    if doc_starts(buf, p, end, "fn ") { p += 3 }
    else if doc_starts(buf, p, end, "struct ") { p += 7 }
    else if doc_starts(buf, p, end, "enum ") { p += 5 }
    else if doc_starts(buf, p, end, "trait ") { p += 6 }
    else if doc_starts(buf, p, end, "impl ") { p += 5 }
    p = doc_ws(buf, p, end)
    let slen = len(sym)
    if end - p < slen { return 0 }
    if !u8_eq(buf, p, slen, sym) { return 0 }
    if p + slen == end { return 1 }
    let next = buf[p + slen]
    let is_id = (next >= 65 && next <= 90) || (next >= 97 && next <= 122) || (next >= 48 && next <= 57) || next == 95
    return !is_id
}

fn cmd_doc(start: int) -> int {
    if io_argc() <= start {
        doc_str("Usage: rush doc [--md|--json|--html] <file.r> [symbol]"); doc_ch(10)
        return 1
    }
    mut mode = 0
    mut path = io_arg(start)
    mut sym = ""
    if io_argc() >= start + 2 {
        let f = io_arg(start)
        if same(f, "--json") { mode = 1; path = io_arg(start + 1); if io_argc() >= start + 3 { sym = io_arg(start + 2) } }
        else if same(f, "--html") { mode = 2; path = io_arg(start + 1); if io_argc() >= start + 3 { sym = io_arg(start + 2) } }
        else if same(f, "--md") { mode = 0; path = io_arg(start + 1); if io_argc() >= start + 3 { sym = io_arg(start + 2) } }
        else { sym = io_arg(start + 1) }
    }

    let fd = io_open(path, 0)
    if fd < 0 {
        doc_str("rush doc: cannot open file"); doc_ch(10)
        return 1
    }
    mut buf = u8_buf(1048576)
    mut total = 0
    while total < 1048576 {
        let n = io_read(fd, buf, total, 1048576 - total)
        if n <= 0 { break }
        total += n
    }
    io_close(fd)

    if mode == 1 {
        doc_str("{"); doc_ch(34); doc_str("file"); doc_ch(34); doc_str(":"); doc_ch(34)
        doc_str(path)
        doc_ch(34); doc_str(","); doc_ch(34); doc_str("items"); doc_ch(34); doc_str(":[")
    } else if mode == 2 {
        doc_str("<!doctype html><html><head><meta charset=utf-8><title>Rush Hub — Docs</title>")
        doc_str("<style>body{background:#0d1117;color:#e6edf3;font:14px/1.6 -apple-system,sans-serif;max-width:900px;margin:24px auto;padding:0 20px}pre{background:#161b22;border:1px solid #30363d;border-radius:8px;padding:12px;overflow:auto}.card{background:#161b22;border:1px solid #30363d;border-radius:10px;padding:16px 20px;margin:14px 0}h1,h2{color:#58a6ff}</style></head><body><h1>Rush Hub — ")
        doc_str(path)
        doc_str("</h1>"); doc_ch(10)
    } else {
        doc_str("# `"); doc_str(path); doc_str("`"); doc_ch(10); doc_ch(10)
    }

    mut pos = 0
    mut doc_start = -1
    mut doc_end = -1
    mut item_count = 0

    while pos < total {
        let eol = doc_eol(buf, pos, total)
        let lend = doc_trim_cr(buf, pos, eol)
        let s = doc_ws(buf, pos, lend)

        if doc_starts(buf, s, lend, "//!") {
            mut c = s + 3
            if c < lend && buf[c] == 32 { c += 1 }
            if mode == 0 { doc_span(buf, c, lend); doc_ch(10) }
            else if mode == 2 { doc_str("<p>"); doc_span(buf, c, lend); doc_str("</p>"); doc_ch(10) }
        } else if doc_starts(buf, s, lend, "///") {
            if doc_start < 0 { doc_start = pos }
            doc_end = eol
        } else if doc_is_decl(buf, s, lend) && doc_start >= 0 {
            let sig_end = doc_sig_end(buf, s, lend)
            if doc_match_sym(buf, s, sig_end, sym) {
                if mode == 1 {
                    if item_count > 0 { doc_str(",") }
                    doc_str("{"); doc_ch(34); doc_str("signature"); doc_ch(34); doc_str(":"); doc_ch(34)
                    doc_json_esc(buf, s, sig_end)
                    doc_ch(34); doc_str(","); doc_ch(34); doc_str("doc"); doc_ch(34); doc_str(":"); doc_ch(34)
                    mut dp = doc_start
                    mut first_ln = 1
                    while dp < doc_end {
                        let deol = doc_eol(buf, dp, doc_end)
                        let dlend = doc_trim_cr(buf, dp, deol)
                        let ds = doc_ws(buf, dp, dlend)
                        if doc_starts(buf, ds, dlend, "///") {
                            mut dc = ds + 3
                            if dc < dlend && buf[dc] == 32 { dc += 1 }
                            if !first_ln { doc_ch(92); doc_ch(110) }
                            doc_json_esc(buf, dc, dlend)
                            first_ln = 0
                        }
                        dp = deol + 1
                    }
                    doc_ch(34); doc_str("}")
                } else if mode == 2 {
                    doc_str("<div class=card><pre>")
                    doc_span(buf, s, sig_end)
                    doc_str("</pre><pre>")
                    mut dp = doc_start
                    while dp < doc_end {
                        let deol = doc_eol(buf, dp, doc_end)
                        let dlend = doc_trim_cr(buf, dp, deol)
                        let ds = doc_ws(buf, dp, dlend)
                        if doc_starts(buf, ds, dlend, "///") {
                            mut dc = ds + 3
                            if dc < dlend && buf[dc] == 32 { dc += 1 }
                            doc_span(buf, dc, dlend)
                            doc_ch(10)
                        }
                        dp = deol + 1
                    }
                    doc_str("</pre></div>"); doc_ch(10)
                } else {
                    doc_ch(10); doc_str("```rush"); doc_ch(10)
                    doc_span(buf, s, sig_end)
                    doc_ch(10); doc_str("```"); doc_ch(10)
                    mut dp = doc_start
                    while dp < doc_end {
                        let deol = doc_eol(buf, dp, doc_end)
                        let dlend = doc_trim_cr(buf, dp, deol)
                        let ds = doc_ws(buf, dp, dlend)
                        if doc_starts(buf, ds, dlend, "///") {
                            mut dc = ds + 3
                            if dc < dlend && buf[dc] == 32 { dc += 1 }
                            doc_span(buf, dc, dlend)
                            doc_ch(10)
                        }
                        dp = deol + 1
                    }
                }
                item_count += 1
            }
            doc_start = -1
            doc_end = -1
        } else if s < lend {
            doc_start = -1
            doc_end = -1
        }
        pos = eol + 1
    }

    if mode == 1 { doc_str("]}"); doc_ch(10) }
    else if mode == 2 { doc_str("</body></html>"); doc_ch(10) }
    return 0
}
