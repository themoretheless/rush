// mail/sieve — Sieve Mail Filtering Language Evaluator (RFC 5228 / RFC 5232)
// & ManageSieve Client (RFC 5804).

// Case-insensitive glob matcher supporting '*' and '?' for Sieve `:matches`
fn sieve_glob_match_ci(pat: u8_buf, p0: int, pn: int, txt: u8_buf, t0: int, tn: int) -> int {
    mut pi = p0
    mut ti = t0
    mut star_p = -1
    mut star_t = -1
    while ti < tn {
        if pi < pn && ((pat[pi] & 255) == 63 || mail_ascii_lower(pat[pi]) == mail_ascii_lower(txt[ti])) {
            pi += 1
            ti += 1
        } else if pi < pn && (pat[pi] & 255) == 42 {
            star_p = pi
            star_t = ti
            pi += 1
        } else if star_p >= 0 {
            pi = star_p + 1
            star_t += 1
            ti = star_t
        } else {
            return 0
        }
    }
    while pi < pn && (pat[pi] & 255) == 42 { pi += 1 }
    if pi == pn { return 1 }
    return 0
}

pub fn sieve_matches_ci(value: str, pattern: str) -> int {
    mut pb = mail_str_to_buf(pattern)
    mut tb = mail_str_to_buf(value)
    return sieve_glob_match_ci(pb.data, 0, pb.len, tb.data, 0, tb.len)
}

fn sieve_cmp_value(val: str, key: str, mode: int) -> int {
    // mode: 0=is, 1=contains, 2=matches
    if mode == 0 { return mail_str_eq_ci(val, key) }
    if mode == 1 { return mail_str_contains_ci(val, key) }
    return sieve_matches_ci(val, key)
}

// Sieve token types: 1=ident, 2=str, 3=tag(:foo), 4=num, 5=punct(;,(){}[])
struct SieveToks {
    pool: MailBuf,
    // stride 4: kind, off, len, num_val
    meta: i64_buf,
    count: int,
    cap: int,
}

fn sieve_toks_new() -> SieveToks {
    let cap = 128
    return SieveToks { pool: mail_buf_new(512), meta: i64_buf(cap * 4), count: 0, cap: cap }
}

fn sieve_toks_push(mut t: SieveToks, kind: int, s: str, nval: int) {
    if t.count >= t.cap {
        let nc = t.cap * 2
        mut nm = i64_buf(nc * 4)
        mut i = 0
        while i < t.count * 4 { nm[i] = t.meta[i]; i += 1 }
        t.meta = nm
        t.cap = nc
    }
    let b = t.count * 4
    t.meta[b] = kind
    t.meta[b + 1] = t.pool.len
    t.meta[b + 2] = len(s)
    t.meta[b + 3] = nval
    if len(s) > 0 { mail_buf_push_str(t.pool, s) }
    t.count += 1
    return 0
}

fn sieve_tok_kind(t: SieveToks, idx: int) -> int {
    if idx < 0 || idx >= t.count { return 0 }
    return t.meta[idx * 4]
}

fn sieve_tok_str(t: SieveToks, idx: int) -> str {
    if idx < 0 || idx >= t.count { return "" }
    let b = idx * 4
    let n = t.meta[b + 2]
    if n <= 0 { return "" }
    return str_from_u8(t.pool.data, t.meta[b + 1], n)
}

fn sieve_tok_num(t: SieveToks, idx: int) -> int {
    if idx < 0 || idx >= t.count { return 0 }
    return t.meta[idx * 4 + 3]
}

fn sieve_tokenize(script: str) -> SieveToks {
    mut t = sieve_toks_new()
    mut sb = mail_str_to_buf(script)
    mut p = 0
    while p < sb.len {
        let c = sb.data[p] & 255
        if c == 32 || c == 9 || c == 13 || c == 10 { p += 1; continue }
        // '#' line comment
        if c == 35 {
            while p < sb.len && (sb.data[p] & 255) != 10 { p += 1 }
            continue
        }
        // '/* ... */' block comment
        if c == 47 && p + 1 < sb.len && (sb.data[p + 1] & 255) == 42 {
            p += 2
            while p + 1 < sb.len && ((sb.data[p] & 255) != 42 || (sb.data[p + 1] & 255) != 47) { p += 1 }
            p += 2
            continue
        }
        // Punctuation: ; , ( ) { } [ ]
        if c == 59 || c == 44 || c == 40 || c == 41 || c == 123 || c == 125 || c == 91 || c == 93 {
            sieve_toks_push(t, 5, str_from_u8(sb.data, p, 1), 0)
            p += 1
            continue
        }
        // Quoted string
        if c == 34 {
            p += 1
            mut out = mail_buf_new(64)
            while p < sb.len {
                let ch = sb.data[p] & 255
                if ch == 92 && p + 1 < sb.len {
                    mail_buf_push(out, sb.data[p + 1] & 255)
                    p += 2
                } else if ch == 34 {
                    p += 1
                    break
                } else {
                    mail_buf_push(out, ch)
                    p += 1
                }
            }
            sieve_toks_push(t, 2, mail_buf_to_str(out), 0)
            continue
        }
        // Tag :ident
        if c == 58 {
            let s0 = p + 1
            mut e = s0
            while e < sb.len && (mail_ascii_is_alnum(sb.data[e]) != 0 || (sb.data[e] & 255) == 95 || (sb.data[e] & 255) == 45) { e += 1 }
            sieve_toks_push(t, 3, mail_str_lower(str_from_u8(sb.data, s0, e - s0)), 0)
            p = e
            continue
        }
        // Number with optional K/M/G quantifier
        if mail_ascii_is_digit(c) != 0 {
            let s0 = p
            while p < sb.len && mail_ascii_is_digit(sb.data[p]) != 0 { p += 1 }
            mut val = mail_parse_uint(sb.data, s0, p - s0)
            if p < sb.len {
                let u = mail_ascii_upper(sb.data[p])
                if u == 75 { val = val * 1024; p += 1 }
                else if u == 77 { val = val * 1048576; p += 1 }
                else if u == 71 { val = val * 1073741824; p += 1 }
            }
            sieve_toks_push(t, 4, "", val)
            continue
        }
        // Identifier or `text:` multiline string
        if mail_ascii_is_alpha(c) != 0 || c == 95 {
            let s0 = p
            while p < sb.len && (mail_ascii_is_alnum(sb.data[p]) != 0 || (sb.data[p] & 255) == 95) { p += 1 }
            let id = mail_str_lower(str_from_u8(sb.data, s0, p - s0))
            if mail_str_eq(id, "text") != 0 && p < sb.len && (sb.data[p] & 255) == 58 {
                // Skip to end of line, read until single `.` line
                while p < sb.len && (sb.data[p] & 255) != 10 { p += 1 }
                if p < sb.len { p += 1 }
                mut body = mail_buf_new(128)
                while p < sb.len {
                    mut eol = u8_find_byte(sb.data, p, sb.len, 10)
                    mut next_p = sb.len
                    if eol >= 0 { next_p = eol + 1 } else { eol = sb.len }
                    mut ceol = eol
                    if ceol > p && (sb.data[ceol - 1] & 255) == 13 { ceol -= 1 }
                    if ceol - p == 1 && (sb.data[p] & 255) == 46 {
                        p = next_p
                        break
                    }
                    if ceol > p { mail_buf_push_slice(body, sb.data, p, ceol - p) }
                    mail_buf_push_crlf(body)
                    p = next_p
                }
                sieve_toks_push(t, 2, mail_buf_to_str(body), 0)
            } else {
                sieve_toks_push(t, 1, id, 0)
            }
            continue
        }
        p += 1
    }
    return t
}

fn sieve_read_str_list(t: SieveToks, mut cur: i64_buf) -> MailStrList {
    mut list = mail_str_list_new(4)
    if sieve_tok_kind(t, cur[0]) == 2 {
        mail_str_list_push(list, sieve_tok_str(t, cur[0]))
        cur[0] += 1
        return list
    }
    if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), "[") != 0 {
        cur[0] += 1
        while cur[0] < t.count {
            if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), "]") != 0 {
                cur[0] += 1
                break
            }
            if sieve_tok_kind(t, cur[0]) == 2 {
                mail_str_list_push(list, sieve_tok_str(t, cur[0]))
            }
            cur[0] += 1
        }
    }
    return list
}

struct SieveEvalResult {
    action: str,   // "keep" | "discard" | "fileinto" | "redirect" | "reject"
    target: str,
    flags: str,
    implicit_keep: int,
    stopped: int,
    err: int,
}

struct SieveCtx {
    hdrs: MailHeaders,
    env_from: str,
    env_to: str,
    msg_size: int,
    action: str,
    target: str,
    flags: str,
    implicit_keep: int,
    stopped: int,
}

fn sieve_extract_addr_part(addr_raw: str, part: int) -> str {
    // part: 0=all, 1=localpart, 2=domain
    let a = mail_parse_addr(addr_raw)
    if a.valid == 0 { return addr_raw }
    if part == 1 { return a.local }
    if part == 2 { return a.domain }
    return a.addr
}

fn sieve_eval_test(t: SieveToks, mut cur: i64_buf, ctx: SieveCtx, depth: int) -> int {
    if depth > 16 || cur[0] >= t.count { return 0 }
    let kw = sieve_tok_str(t, cur[0])
    cur[0] += 1
    if mail_str_eq(kw, "true") != 0 { return 1 }
    if mail_str_eq(kw, "false") != 0 { return 0 }
    if mail_str_eq(kw, "not") != 0 {
        if sieve_eval_test(t, cur, ctx, depth + 1) != 0 { return 0 }
        return 1
    }
    if mail_str_eq(kw, "allof") != 0 || mail_str_eq(kw, "anyof") != 0 {
        mut is_all = 0
        if mail_str_eq(kw, "allof") != 0 { is_all = 1 }
        mut res = is_all
        if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), "(") != 0 {
            cur[0] += 1
            while cur[0] < t.count {
                if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), ")") != 0 {
                    cur[0] += 1
                    break
                }
                if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), ",") != 0 {
                    cur[0] += 1
                    continue
                }
                let sub = sieve_eval_test(t, cur, ctx, depth + 1)
                if is_all != 0 && sub == 0 { res = 0 }
                if is_all == 0 && sub != 0 { res = 1 }
            }
        }
        return res
    }
    if mail_str_eq(kw, "exists") != 0 {
        let names = sieve_read_str_list(t, cur)
        mut i = 0
        while i < names.count {
            if mail_headers_get_all_count(ctx.hdrs, mail_str_list_get(names, i)) == 0 { return 0 }
            i += 1
        }
        return 1
    }
    if mail_str_eq(kw, "size") != 0 {
        mut is_over = 1
        if sieve_tok_kind(t, cur[0]) == 3 {
            if mail_str_eq(sieve_tok_str(t, cur[0]), "under") != 0 { is_over = 0 }
            cur[0] += 1
        }
        let lim = sieve_tok_num(t, cur[0])
        cur[0] += 1
        if is_over != 0 {
            if ctx.msg_size > lim { return 1 }
            return 0
        }
        if ctx.msg_size < lim { return 1 }
        return 0
    }
    if mail_str_eq(kw, "header") != 0 || mail_str_eq(kw, "address") != 0 || mail_str_eq(kw, "envelope") != 0 {
        mut mode = 0 // 0=is, 1=contains, 2=matches
        mut part = 0 // 0=all, 1=localpart, 2=domain
        while sieve_tok_kind(t, cur[0]) == 3 {
            let tag = sieve_tok_str(t, cur[0])
            cur[0] += 1
            if mail_str_eq(tag, "is") != 0 { mode = 0 }
            else if mail_str_eq(tag, "contains") != 0 { mode = 1 }
            else if mail_str_eq(tag, "matches") != 0 { mode = 2 }
            else if mail_str_eq(tag, "localpart") != 0 { part = 1 }
            else if mail_str_eq(tag, "domain") != 0 { part = 2 }
            else if mail_str_eq(tag, "all") != 0 { part = 0 }
            else if mail_str_eq(tag, "comparator") != 0 { cur[0] += 1 }
        }
        let names = sieve_read_str_list(t, cur)
        let keys = sieve_read_str_list(t, cur)
        mut ni = 0
        while ni < names.count {
            let nm = mail_str_list_get(names, ni)
            mut val = ""
            if mail_str_eq(kw, "header") != 0 {
                val = mail_rfc2047_decode(mail_headers_get_unfolded(ctx.hdrs, nm))
            } else if mail_str_eq(kw, "address") != 0 {
                val = sieve_extract_addr_part(mail_headers_get_unfolded(ctx.hdrs, nm), part)
            } else {
                if mail_str_eq_ci(nm, "from") != 0 { val = sieve_extract_addr_part(ctx.env_from, part) }
                else { val = sieve_extract_addr_part(ctx.env_to, part) }
            }
            mut ki = 0
            while ki < keys.count {
                if sieve_cmp_value(val, mail_str_list_get(keys, ki), mode) != 0 { return 1 }
                ki += 1
            }
            ni += 1
        }
        return 0
    }
    return 0
}

fn sieve_skip_block(t: SieveToks, mut cur: i64_buf) {
    if sieve_tok_kind(t, cur[0]) != 5 || mail_str_eq(sieve_tok_str(t, cur[0]), "{") == 0 { return 0 }
    mut depth = 0
    while cur[0] < t.count {
        if sieve_tok_kind(t, cur[0]) == 5 {
            let p = sieve_tok_str(t, cur[0])
            if mail_str_eq(p, "{") != 0 { depth += 1 }
            else if mail_str_eq(p, "}") != 0 {
                depth -= 1
                cur[0] += 1
                if depth == 0 { return 0 }
                continue
            }
        }
        cur[0] += 1
    }
    return 0
}

fn sieve_exec_block(t: SieveToks, mut cur: i64_buf, mut ctx: SieveCtx, in_braces: int, depth: int) {
    if depth > 16 { return 0 }
    while cur[0] < t.count && ctx.stopped == 0 {
        if in_braces != 0 && sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), "}") != 0 {
            cur[0] += 1
            return 0
        }
        if sieve_tok_kind(t, cur[0]) != 1 { cur[0] += 1; continue }
        let cmd = sieve_tok_str(t, cur[0])
        cur[0] += 1
        if mail_str_eq(cmd, "require") != 0 {
            let _reqs = sieve_read_str_list(t, cur)
        } else if mail_str_eq(cmd, "stop") != 0 {
            ctx.stopped = 1
        } else if mail_str_eq(cmd, "keep") != 0 {
            ctx.action = "keep"
            ctx.implicit_keep = 0
        } else if mail_str_eq(cmd, "discard") != 0 {
            ctx.action = "discard"
            ctx.implicit_keep = 0
        } else if mail_str_eq(cmd, "fileinto") != 0 {
            let targets = sieve_read_str_list(t, cur)
            ctx.action = "fileinto"
            if targets.count > 0 { ctx.target = mail_str_list_get(targets, 0) }
            ctx.implicit_keep = 0
        } else if mail_str_eq(cmd, "redirect") != 0 {
            let targets = sieve_read_str_list(t, cur)
            ctx.action = "redirect"
            if targets.count > 0 { ctx.target = mail_str_list_get(targets, 0) }
            ctx.implicit_keep = 0
        } else if mail_str_eq(cmd, "reject") != 0 {
            let targets = sieve_read_str_list(t, cur)
            ctx.action = "reject"
            if targets.count > 0 { ctx.target = mail_str_list_get(targets, 0) }
            ctx.implicit_keep = 0
        } else if mail_str_eq(cmd, "addflag") != 0 || mail_str_eq(cmd, "setflag") != 0 {
            let fl = sieve_read_str_list(t, cur)
            mut fb = mail_buf_new(64)
            if mail_str_eq(cmd, "addflag") != 0 && len(ctx.flags) > 0 {
                mail_buf_push_str(fb, ctx.flags)
                mail_buf_push(fb, 32)
            }
            mut fi = 0
            while fi < fl.count {
                if fi > 0 { mail_buf_push(fb, 32) }
                mail_buf_push_str(fb, mail_str_list_get(fl, fi))
                fi += 1
            }
            ctx.flags = mail_buf_to_str(fb)
        } else if mail_str_eq(cmd, "if") != 0 {
            mut matched = sieve_eval_test(t, cur, ctx, depth + 1)
            mut took = 0
            if matched != 0 {
                took = 1
                if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), "{") != 0 {
                    cur[0] += 1
                    sieve_exec_block(t, cur, ctx, 1, depth + 1)
                }
            } else {
                sieve_skip_block(t, cur)
            }
            while cur[0] < t.count && sieve_tok_kind(t, cur[0]) == 1 {
                let nxt = sieve_tok_str(t, cur[0])
                if mail_str_eq(nxt, "elsif") != 0 {
                    cur[0] += 1
                    let em = sieve_eval_test(t, cur, ctx, depth + 1)
                    if took == 0 && em != 0 {
                        took = 1
                        if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), "{") != 0 {
                            cur[0] += 1
                            sieve_exec_block(t, cur, ctx, 1, depth + 1)
                        }
                    } else {
                        sieve_skip_block(t, cur)
                    }
                } else if mail_str_eq(nxt, "else") != 0 {
                    cur[0] += 1
                    if took == 0 {
                        if sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), "{") != 0 {
                            cur[0] += 1
                            sieve_exec_block(t, cur, ctx, 1, depth + 1)
                        }
                    } else {
                        sieve_skip_block(t, cur)
                    }
                    break
                } else {
                    break
                }
            }
        }
        // Skip trailing ';'
        if cur[0] < t.count && sieve_tok_kind(t, cur[0]) == 5 && mail_str_eq(sieve_tok_str(t, cur[0]), ";") != 0 {
            cur[0] += 1
        }
    }
    return 0
}

pub fn sieve_eval(script: str, env_from: str, env_to: str, raw_msg: u8_buf, off: int, n: int) -> SieveEvalResult {
    mut bo = i64_buf(2)
    mut hdrs = mail_headers_parse(raw_msg, off, n, bo)
    mut ctx = SieveCtx {
        hdrs: hdrs, env_from: env_from, env_to: env_to, msg_size: n,
        action: "keep", target: "", flags: "", implicit_keep: 1, stopped: 0,
    }
    let toks = sieve_tokenize(script)
    mut cur = i64_buf(2)
    sieve_exec_block(toks, cur, ctx, 0, 0)
    return SieveEvalResult {
        action: ctx.action, target: ctx.target, flags: ctx.flags,
        implicit_keep: ctx.implicit_keep, stopped: ctx.stopped, err: 0,
    }
}

// ---------------------------------------------------------------------------
// ManageSieve Client (RFC 5804, default port 4190)
// ---------------------------------------------------------------------------
struct ManageSieveClient {
    conn: MailConn,
    caps_sieve: str,
    sasl_mechs: str,
    has_starttls: int,
    tls_active: int,
    err: int,
}

fn msieve_client_err(err: int) -> ManageSieveClient {
    return ManageSieveClient { conn: mail_conn_empty(err), caps_sieve: "", sasl_mechs: "", has_starttls: 0, tls_active: 0, err: err }
}

fn msieve_read_caps(mut c: ManageSieveClient) -> int {
    c.caps_sieve = ""
    c.sasl_mechs = ""
    c.has_starttls = 0
    mut line = mail_buf_new(256)
    while 1 {
        mail_buf_clear(line)
        let ln = mail_conn_read_line(c.conn, line, 8192)
        if ln < 0 { return ln }
        let s = mail_buf_to_str(line)
        if mail_str_starts_ci(s, "OK") != 0 { return 0 }
        if mail_str_starts_ci(s, "NO") != 0 || mail_str_starts_ci(s, "BYE") != 0 { return mail_err_server() }
        if mail_str_starts_ci(s, mail_cat2(mail_qt(), "STARTTLS")) != 0 {
            c.has_starttls = 1
        } else if mail_str_starts_ci(s, mail_cat2(mail_qt(), "SIEVE")) != 0 {
            mut sb = mail_str_to_buf(s)
            let q2 = u8_find_byte(sb.data, 1, sb.len, 34)
            if q2 > 0 && q2 + 2 < sb.len {
                c.caps_sieve = mail_addr_unquote(mail_str_trim(str_from_u8(sb.data, q2 + 1, sb.len - (q2 + 1))))
            }
        } else if mail_str_starts_ci(s, mail_cat2(mail_qt(), "SASL")) != 0 {
            mut sb = mail_str_to_buf(s)
            let q2 = u8_find_byte(sb.data, 1, sb.len, 34)
            if q2 > 0 && q2 + 2 < sb.len {
                c.sasl_mechs = mail_str_upper(mail_addr_unquote(mail_str_trim(str_from_u8(sb.data, q2 + 1, sb.len - (q2 + 1)))))
            }
        }
    }
    return mail_err_proto()
}

pub fn msieve_connect(host: str, port: int, tls_mode: int, verify_mode: int, ca_pem: str, ca_is_mem: int, timeout_ms: int) -> ManageSieveClient {
    mut conn = mail_conn_dial(host, port, timeout_ms)
    if conn.err != 0 { return msieve_client_err(conn.err) }
    mut c = ManageSieveClient { conn: conn, caps_sieve: "", sasl_mechs: "", has_starttls: 0, tls_active: 0, err: 0 }
    let rc = msieve_read_caps(c)
    if rc != 0 { c.err = rc; mail_conn_close(c.conn); return c }
    if tls_mode == mail_tls_starttls() {
        if c.has_starttls == 0 { c.err = mail_err_tls(); mail_conn_close(c.conn); return c }
        let _w = mail_conn_write_line(c.conn, "STARTTLS")
        mut l = mail_buf_new(128)
        let ln = mail_conn_read_line(c.conn, l, 4096)
        if ln < 0 || mail_str_starts_ci(mail_buf_to_str(l), "OK") == 0 {
            c.err = mail_err_tls(); mail_conn_close(c.conn); return c
        }
        let trc = mail_conn_starttls(c.conn, verify_mode, ca_pem, ca_is_mem, host)
        if trc != 0 { c.err = trc; mail_conn_close(c.conn); return c }
        c.tls_active = 1
        let rc2 = msieve_read_caps(c)
        if rc2 != 0 { c.err = rc2; mail_conn_close(c.conn); return c }
    }
    return c
}

fn msieve_expect_ok(mut c: ManageSieveClient) -> int {
    mut l = mail_buf_new(256)
    let ln = mail_conn_read_line(c.conn, l, 8192)
    if ln < 0 { return ln }
    if mail_str_starts_ci(mail_buf_to_str(l), "OK") != 0 { return 0 }
    return mail_err_server()
}

pub fn msieve_authenticate(mut c: ManageSieveClient, mech: int, user: str, pass: str) -> int {
    let mname = sasl_mech_name(mech)
    if mech == sasl_mech_plain() {
        let ir = sasl_plain_encode("", user, pass)
        let _w = mail_conn_write_line(c.conn, mail_cat4("AUTHENTICATE ", imap_quote_str(mname), " ", imap_quote_str(ir)))
        return msieve_expect_ok(c)
    }
    if mech == sasl_mech_external() {
        let ir = sasl_external_encode(user)
        let _w = mail_conn_write_line(c.conn, mail_cat4("AUTHENTICATE ", imap_quote_str(mname), " ", imap_quote_str(ir)))
        return msieve_expect_ok(c)
    }
    if mech == sasl_mech_scram_sha256() {
        mut sc = sasl_scram_sha256_init(user, pass, "", "")
        let cf = sasl_scram_client_first(sc)
        let _w0 = mail_conn_write_line(c.conn, mail_cat4("AUTHENTICATE ", imap_quote_str(mname), " ", imap_quote_str(cf)))
        mut l = mail_buf_new(512)
        let ln0 = mail_conn_read_line(c.conn, l, 4096)
        if ln0 < 0 { return ln0 }
        let sf = mail_addr_unquote(mail_buf_to_str(l))
        let cfin = sasl_scram_client_final(sc, sf)
        if sc.err != 0 { return sc.err }
        let _w1 = mail_conn_write_line(c.conn, imap_quote_str(cfin))
        mail_buf_clear(l)
        let ln1 = mail_conn_read_line(c.conn, l, 4096)
        if ln1 < 0 { return ln1 }
        // RFC 5802: success counts only together with a verified server signature. RFC 5804
        // carries it either as a last challenge string or inside `OK (SASL "...")`.
        if ln1 > 0 && (l.data[0] & 255) == 34 {
            if sasl_scram_verify_server_final(sc, mail_addr_unquote(mail_buf_to_str(l))) == 0 { return mail_err_security() }
            let _w2 = mail_conn_write_line(c.conn, imap_quote_str(""))
            mail_buf_clear(l)
            let ln2 = mail_conn_read_line(c.conn, l, 4096)
            if ln2 < 0 { return ln2 }
            if mail_str_starts_ci(mail_buf_to_str(l), "OK") != 0 { return 0 }
            return mail_err_auth()
        }
        if mail_str_starts_ci(mail_buf_to_str(l), "OK") != 0 {
            mut sfin = ""
            if mail_str_starts_ci(mail_buf_to_str(l), "OK (SASL ") != 0 && ln1 > 10 && (l.data[9] & 255) == 34 {
                let q2 = u8_find_byte(l.data, 10, ln1, 34)
                if q2 > 10 { sfin = str_from_u8(l.data, 10, q2 - 10) }
            }
            if sasl_scram_verify_server_final(sc, sfin) == 0 { return mail_err_security() }
            return 0
        }
        return mail_err_auth()
    }
    return mail_err_unsupported()
}

pub fn msieve_listscripts(mut c: ManageSieveClient) -> MailStrList {
    mut list = mail_str_list_new(8)
    let _w = mail_conn_write_line(c.conn, "LISTSCRIPTS")
    mut l = mail_buf_new(256)
    while 1 {
        mail_buf_clear(l)
        let ln = mail_conn_read_line(c.conn, l, 4096)
        if ln < 0 { break }
        let s = mail_buf_to_str(l)
        if mail_str_starts_ci(s, "OK") != 0 || mail_str_starts_ci(s, "NO") != 0 { break }
        if (l.data[0] & 255) == 34 {
            let q2 = u8_find_byte(l.data, 1, ln, 34)
            if q2 > 1 { mail_str_list_push(list, str_from_u8(l.data, 1, q2 - 1)) }
        }
    }
    return list
}

pub fn msieve_getscript(mut c: ManageSieveClient, name: str, mut out: MailBuf) -> int {
    if mail_has_ctl(name) != 0 { return mail_err_injection() }
    let _w = mail_conn_write_line(c.conn, mail_cat2("GETSCRIPT ", imap_quote_str(name)))
    mut l = mail_buf_new(256)
    let ln = mail_conn_read_line(c.conn, l, 4096)
    if ln < 0 { return ln }
    let s = mail_buf_to_str(l)
    if mail_str_starts_ci(s, "NO") != 0 { return mail_err_server() }
    if ln >= 3 && (l.data[0] & 255) == 123 && (l.data[ln - 1] & 255) == 125 {
        let sz = mail_parse_uint(l.data, 1, ln - 2)
        if sz > 0 {
            let rn = mail_conn_read_exact(c.conn, out, sz)
            if rn < 0 { return rn }
        }
        mail_buf_clear(l)
        let _nl = mail_conn_read_line(c.conn, l, 64)
    }
    return msieve_expect_ok(c)
}

pub fn msieve_putscript(mut c: ManageSieveClient, name: str, script: str) -> int {
    if mail_has_ctl(name) != 0 { return mail_err_injection() }
    mut sb = mail_str_to_buf(script)
    mut cmd = mail_buf_new(len(name) + 32)
    mail_buf_push_str(cmd, "PUTSCRIPT ")
    mail_buf_push_str(cmd, imap_quote_str(name))
    mail_buf_push_str(cmd, " {")
    mail_buf_push_int(cmd, sb.len)
    mail_buf_push_str(cmd, "+}")
    let _w1 = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    let _w2 = mail_conn_write_all(c.conn, sb.data, 0, sb.len)
    let _w3 = mail_conn_write_line(c.conn, "")
    return msieve_expect_ok(c)
}

pub fn msieve_checkscript(mut c: ManageSieveClient, script: str) -> int {
    mut sb = mail_str_to_buf(script)
    mut cmd = mail_buf_new(32)
    mail_buf_push_str(cmd, "CHECKSCRIPT {")
    mail_buf_push_int(cmd, sb.len)
    mail_buf_push_str(cmd, "+}")
    let _w1 = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    let _w2 = mail_conn_write_all(c.conn, sb.data, 0, sb.len)
    let _w3 = mail_conn_write_line(c.conn, "")
    return msieve_expect_ok(c)
}

pub fn msieve_setactive(mut c: ManageSieveClient, name: str) -> int {
    if mail_has_ctl(name) != 0 { return mail_err_injection() }
    let _w = mail_conn_write_line(c.conn, mail_cat2("SETACTIVE ", imap_quote_str(name)))
    return msieve_expect_ok(c)
}

pub fn msieve_deletescript(mut c: ManageSieveClient, name: str) -> int {
    if mail_has_ctl(name) != 0 { return mail_err_injection() }
    let _w = mail_conn_write_line(c.conn, mail_cat2("DELETESCRIPT ", imap_quote_str(name)))
    return msieve_expect_ok(c)
}

pub fn msieve_havespace(mut c: ManageSieveClient, name: str, size: int) -> int {
    if mail_has_ctl(name) != 0 { return mail_err_injection() }
    mut cmd = mail_buf_new(len(name) + 32)
    mail_buf_push_str(cmd, "HAVESPACE ")
    mail_buf_push_str(cmd, imap_quote_str(name))
    mail_buf_push(cmd, 32)
    mail_buf_push_int(cmd, size)
    let _w = mail_conn_write_line(c.conn, mail_buf_to_str(cmd))
    return msieve_expect_ok(c)
}

pub fn msieve_logout(mut c: ManageSieveClient) -> int {
    let _w = mail_conn_write_line(c.conn, "LOGOUT")
    let _rc = msieve_expect_ok(c)
    mail_conn_close(c.conn)
    return 0
}
