// mail/mime — RFC 2045-2049 MIME Transfer Encodings, RFC 3676 format=flowed, Structured Params (RFC 2183/2231) & Recursive MIME Tree Parser.

// Quoted-Printable Encoder (RFC 2045 §6.7)
pub fn mime_qp_encode(src: u8_buf, off: int, n: int, mut out: MailBuf) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return mail_err_syntax() }
    let start_len = out.len
    mut line_len = 0
    mut i = 0
    while i < n {
        let c = src[off + i] & 255
        if c == 13 && i + 1 < n && (src[off + i + 1] & 255) == 10 {
            mail_buf_push_crlf(out)
            line_len = 0
            i += 2
            continue
        }
        if c == 10 {
            mail_buf_push_crlf(out)
            line_len = 0
            i += 1
            continue
        }
        mut is_trailing_wsp = 0
        if c == 32 || c == 9 {
            if i + 1 >= n || (src[off + i + 1] & 255) == 13 || (src[off + i + 1] & 255) == 10 {
                is_trailing_wsp = 1
            }
        }
        mut need_enc = 0
        if c == 61 || c < 32 || c > 126 || is_trailing_wsp != 0 {
            if c != 9 && c != 32 { need_enc = 1 }
            else if is_trailing_wsp != 0 { need_enc = 1 }
        }
        mut tok_len = 1
        if need_enc != 0 { tok_len = 3 }
        // Reserve 1 char for soft line break '=' if wrapping
        if line_len + tok_len >= 76 {
            mail_buf_push(out, 61)
            mail_buf_push_crlf(out)
            line_len = 0
        }
        if need_enc != 0 {
            mail_buf_push(out, 61)
            mail_buf_push_hex_byte(out, c)
            line_len += 3
        } else {
            mail_buf_push(out, c)
            line_len += 1
        }
        i += 1
    }
    return out.len - start_len
}

// Quoted-Printable Decoder (RFC 2045 §6.7)
pub fn mime_qp_decode(src: u8_buf, off: int, n: int, mut out: MailBuf) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return mail_err_syntax() }
    let start_len = out.len
    let end = off + n
    mut i = off
    while i < end {
        let c = src[i] & 255
        if c == 61 {
            // Soft line break: =\r\n or =\n or =[WSP]\r\n
            mut j = i + 1
            while j < end && ((src[j] & 255) == 32 || (src[j] & 255) == 9) { j += 1 }
            if j < end && (src[j] & 255) == 13 && j + 1 < end && (src[j + 1] & 255) == 10 {
                i = j + 2
                continue
            }
            if j < end && (src[j] & 255) == 10 {
                i = j + 1
                continue
            }
            if i + 2 < end {
                let hi = mail_hex_val(src[i + 1])
                let lo = mail_hex_val(src[i + 2])
                if hi >= 0 && lo >= 0 {
                    mail_buf_push(out, ((hi << 4) + lo) & 255)
                    i += 3
                    continue
                }
            }
            mail_buf_push(out, c)
            i += 1
        } else {
            mail_buf_push(out, c)
            i += 1
        }
    }
    return out.len - start_len
}

// MIME Base64 Encoder (RFC 2045 §6.8, wrapped at 76 chars with CRLF)
pub fn mime_b64_encode(src: u8_buf, off: int, n: int, mut out: MailBuf) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return mail_err_syntax() }
    if n == 0 { return 0 }
    let start_len = out.len
    let raw_len = ((n + 2) / 3) * 4
    mut tmp = u8_buf(raw_len + 4)
    let enc_n = pem_b64_encode_into(src, off, n, tmp, 0)
    if enc_n < 0 { return enc_n }
    mut pos = 0
    while pos < enc_n {
        mut chunk = 76
        if pos + chunk > enc_n { chunk = enc_n - pos }
        mail_buf_push_slice(out, tmp, pos, chunk)
        mail_buf_push_crlf(out)
        pos += chunk
    }
    return out.len - start_len
}

// Lenient MIME Base64 Decoder (ignores CR/LF/SP/TAB, handles unpadded tails gracefully)
pub fn mime_b64_decode(src: u8_buf, off: int, n: int, mut out: MailBuf) -> int {
    if n < 0 || off < 0 || off + n > len(src) { return mail_err_syntax() }
    if n == 0 { return 0 }
    let start_len = out.len
    mail_buf_grow(out, (n / 4 + 2) * 3)
    let dn = pem_b64_decode_into(src, off, n, out.data, out.len)
    if dn >= 0 {
        out.len += dn
        return dn
    }
    // Fallback lenient decoder (skips invalid whitespace / handles missing '=' padding)
    mut q = i64_buf(4)
    mut qn = 0
    mut i = off
    let end = off + n
    while i < end {
        let ch = src[i] & 255
        i += 1
        mut v = -1
        if ch >= 65 && ch <= 90 { v = ch - 65 }
        else if ch >= 97 && ch <= 122 { v = ch - 71 }
        else if ch >= 48 && ch <= 57 { v = ch + 4 }
        else if ch == 43 { v = 62 }
        else if ch == 47 { v = 63 }
        else if ch == 61 { break }
        else { continue }
        q[qn] = v
        qn += 1
        if qn == 4 {
            mail_buf_push(out, ((q[0] << 2) + (q[1] >> 4)) & 255)
            mail_buf_push(out, (((q[1] & 15) << 4) + (q[2] >> 2)) & 255)
            mail_buf_push(out, (((q[2] & 3) << 6) + q[3]) & 255)
            qn = 0
        }
    }
    if qn == 2 {
        mail_buf_push(out, ((q[0] << 2) + (q[1] >> 4)) & 255)
    } else if qn == 3 {
        mail_buf_push(out, ((q[0] << 2) + (q[1] >> 4)) & 255)
        mail_buf_push(out, (((q[1] & 15) << 4) + (q[2] >> 2)) & 255)
    }
    return out.len - start_len
}

// RFC 3676 format=flowed; delsp=yes
pub fn mime_flowed_encode(text: str, max_col0: int, delsp: int) -> str {
    mut max_col = max_col0
    if max_col < 20 { max_col = 72 }
    let n = len(text)
    if n <= 0 { return "" }
    mut sb = u8_buf(n + 4)
    let _w = u8_write_str(sb, 0, text)
    mut out = mail_buf_new(n + 64)

    mut p = 0
    while p <= n {
        mut eol = mail_find_crlf(sb, p, n)
        mut next_p = n + 1
        if eol >= 0 {
            next_p = eol + 2
        } else {
            let lf = u8_find_byte(sb, p, n, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1 }
            else { eol = n }
        }
        let ll = eol - p
        // Count leading '>' quote depth
        mut qdepth = 0
        while qdepth < ll && (sb[p + qdepth] & 255) == 62 { qdepth += 1 }
        mut content_s = p + qdepth
        if content_s < eol && (sb[content_s] & 255) == 32 && qdepth > 0 {
            content_s += 1
        }
        let is_sig = (ll == 3 && qdepth == 0 && u8_eq(sb, p, 3, "-- ") != 0)
        if is_sig {
            mail_buf_push_str(out, "-- ")
            mail_buf_push_crlf(out)
            p = next_p
            continue
        }
        // Space-stuff lines starting with SP, 'From ', or '>' (when unquoted)
        mut stuff = 0
        if qdepth == 0 && eol > content_s {
            let fc = sb[content_s] & 255
            if fc == 32 { stuff = 1 }
            else if eol - content_s >= 5 && u8_eq(sb, content_s, 5, "From ") != 0 { stuff = 1 }
        }
        mut cur = content_s
        while cur <= eol {
            // Emit quote prefix
            mut qi = 0
            while qi < qdepth { mail_buf_push(out, 62); qi += 1 }
            if qdepth > 0 { mail_buf_push(out, 32) }
            else if stuff != 0 { mail_buf_push(out, 32) }

            let avail = max_col - qdepth - 2
            let rem = eol - cur
            if rem <= avail || avail < 8 {
                if rem > 0 { mail_buf_push_slice(out, sb, cur, rem) }
                mail_buf_push_crlf(out)
                break
            }
            // Wrap at last space within avail, else hard wrap with delsp
            mut brk = -1
            mut k = cur + avail
            while k > cur {
                if (sb[k] & 255) == 32 { brk = k; break }
                k -= 1
            }
            if brk > cur {
                mail_buf_push_slice(out, sb, cur, brk - cur + 1) // include trailing SP (flowed)
                if delsp != 0 { mail_buf_push(out, 32) } // RFC 3676 §4.1: extra soft-break SP deleted on decode
                mail_buf_push_crlf(out)
                cur = brk + 1
            } else if delsp != 0 {
                mail_buf_push_slice(out, sb, cur, avail)
                mail_buf_push(out, 32) // soft break SP deleted on decode
                mail_buf_push_crlf(out)
                cur += avail
            } else {
                mail_buf_push_slice(out, sb, cur, avail)
                mail_buf_push_crlf(out)
                cur += avail
            }
        }
        p = next_p
    }
    return mail_buf_to_str(out)
}

pub fn mime_flowed_decode(text: str, delsp: int) -> str {
    let n = len(text)
    if n <= 0 { return "" }
    mut sb = u8_buf(n + 4)
    let _w = u8_write_str(sb, 0, text)
    mut out = mail_buf_new(n + 8)
    mut p = 0
    mut prev_flowed = 0
    mut prev_qdepth = -1

    while p < n {
        mut eol = mail_find_crlf(sb, p, n)
        mut next_p = n
        if eol >= 0 { next_p = eol + 2 }
        else {
            let lf = u8_find_byte(sb, p, n, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1 }
            else { eol = n }
        }
        // Count '>' quote markers
        mut qdepth = 0
        mut pos = p
        while pos < eol && (sb[pos] & 255) == 62 {
            qdepth += 1
            pos += 1
        }
        // Space-unstuffing: remove single leading SP after quote markers or at BOL
        if pos < eol && (sb[pos] & 255) == 32 { pos += 1 }
        mut is_sig = 0
        if qdepth == 0 && eol - pos == 3 && u8_eq(sb, pos, 3, "-- ") != 0 {
            is_sig = 1
        }
        mut is_flowed = 0
        if is_sig == 0 && eol > pos && (sb[eol - 1] & 255) == 32 {
            is_flowed = 1
        }

        if prev_flowed != 0 && prev_qdepth == qdepth && is_sig == 0 {
            // Continuation of previous flowed line — no quote prefix repeated
        } else {
            mut qi = 0
            while qi < qdepth { mail_buf_push(out, 62); qi += 1 }
            if qdepth > 0 { mail_buf_push(out, 32) }
        }

        mut content_end = eol
        if is_flowed != 0 && delsp != 0 {
            content_end -= 1
        }
        if content_end > pos {
            mail_buf_push_slice(out, sb, pos, content_end - pos)
        }
        if is_flowed == 0 {
            mail_buf_push_crlf(out)
        }
        prev_flowed = is_flowed
        prev_qdepth = qdepth
        p = next_p
    }
    return mail_buf_to_str(out)
}

// Structured Content-Type / Content-Disposition Parameter Parser (with RFC 2231 continuations)
struct MimeMediaType {
    full: str,
    kind: str,
    subtype: str,
    charset: str,
    boundary: str,
    name: str,
    format: str,
    delsp: int,
    protocol: str,
    micalg: str,
    report_type: str,
}

struct MimeDisposition {
    kind: str,
    filename: str,
    size: int,
}

fn mime_split_params(val: str, mut out_main: MailBuf, mut keys: MailStrList, mut vals: MailStrList) {
    let unf = mail_header_unfold(val)
    let n = len(unf)
    if n <= 0 { return 0 }
    mut b = u8_buf(n + 4)
    let _w = u8_write_str(b, 0, unf)
    mut i = 0
    mut in_q = 0
    mut first_semi = -1
    while i < n {
        let c = b[i] & 255
        if in_q != 0 {
            if c == 92 && i + 1 < n { i += 2; continue }
            if c == 34 { in_q = 0 }
        } else {
            if c == 34 { in_q = 1 }
            else if c == 59 { first_semi = i; break }
        }
        i += 1
    }
    if first_semi < 0 {
        mail_buf_push_str(out_main, mail_str_trim(unf))
        return 0
    }
    mail_buf_push_str(out_main, mail_str_trim(str_from_u8(b, 0, first_semi)))
    mut p = first_semi + 1
    while p < n {
        mut semi = -1
        in_q = 0
        i = p
        while i < n {
            let c = b[i] & 255
            if in_q != 0 {
                if c == 92 && i + 1 < n { i += 2; continue }
                if c == 34 { in_q = 0 }
            } else {
                if c == 34 { in_q = 1 }
                else if c == 59 { semi = i; break }
            }
            i += 1
        }
        if semi < 0 { semi = n }
        let eq = u8_find_byte(b, p, semi, 61)
        if eq > p {
            let k = mail_str_lower(mail_str_trim(str_from_u8(b, p, eq - p)))
            let v_raw = mail_str_trim(str_from_u8(b, eq + 1, semi - (eq + 1)))
            let v = mail_addr_unquote(v_raw)
            mail_str_list_push(keys, k)
            mail_str_list_push(vals, v)
        }
        p = semi + 1
    }
    return 0
}

// Resolves parameter `target` honoring RFC 2231 (`target*=`, `target*0*=`, `target*1*=`, `target*0=`, `target=`).
fn mime_get_param_rfc2231(keys: MailStrList, vals: MailStrList, target: str) -> str {
    // RFC 2231 names contain a `*`. Without one there is nothing to put together.
    if u8_find_byte(keys.pool.data, 0, keys.pool.len, 42) < 0 {
        let i = mail_str_list_find_ci(keys, target)
        if i < 0 { return "" }
        return mail_rfc2047_decode(mail_str_list_get(vals, i))
    }
    let ext_key = mail_cat2(target, "*")
    let ei = mail_str_list_find_ci(keys, ext_key)
    if ei >= 0 {
        return mail_rfc2231_decode_value(mail_str_list_get(vals, ei))
    }
    // Check continuations: target*0*, target*1*, ... or target*0, target*1, ...
    mut cont = mail_buf_new(128)
    mut found_cont = 0
    mut is_encoded = 0
    mut idx = 0
    while idx < 32 {
        mut sb = mail_buf_new(32)
        mail_buf_push_str(sb, target)
        mail_buf_push(sb, 42)
        mail_buf_push_int(sb, idx)
        let k_plain = mail_buf_to_str(sb)
        mail_buf_push(sb, 42)
        let k_enc = mail_buf_to_str(sb)
        let i_enc = mail_str_list_find_ci(keys, k_enc)
        if i_enc >= 0 {
            found_cont = 1
            if idx == 0 { is_encoded = 1 }
            mail_buf_push_str(cont, mail_str_list_get(vals, i_enc))
            idx += 1
            continue
        }
        let i_pl = mail_str_list_find_ci(keys, k_plain)
        if i_pl >= 0 {
            found_cont = 1
            mail_buf_push_str(cont, mail_str_list_get(vals, i_pl))
            idx += 1
            continue
        }
        break
    }
    if found_cont != 0 {
        let joined = mail_buf_to_str(cont)
        if is_encoded != 0 { return mail_rfc2231_decode_value(joined) }
        return joined
    }
    let pi = mail_str_list_find_ci(keys, target)
    if pi >= 0 {
        return mail_rfc2047_decode(mail_str_list_get(vals, pi))
    }
    return ""
}

pub fn mime_parse_content_type(val: str) -> MimeMediaType {
    mut main_b = mail_buf_new(64)
    mut keys = mail_str_list_new(8)
    mut vals = mail_str_list_new(8)
    mime_split_params(val, main_b, keys, vals)
    mut full = mail_str_lower(mail_buf_to_str(main_b))
    if len(full) == 0 { full = "text/plain" }
    mut kind = full
    mut subtype = ""
    mut fb = u8_buf(len(full) + 2)
    let _w = u8_write_str(fb, 0, full)
    let sl = u8_find_byte(fb, 0, len(full), 47)
    if sl > 0 {
        kind = mail_str_trim(str_from_u8(fb, 0, sl))
        subtype = mail_str_trim(str_from_u8(fb, sl + 1, len(full) - (sl + 1)))
    }
    let delsp_s = mail_str_lower(mime_get_param_rfc2231(keys, vals, "delsp"))
    mut delsp = 0
    if mail_str_eq(delsp_s, "yes") != 0 { delsp = 1 }
    return MimeMediaType {
        full: full,
        kind: kind,
        subtype: subtype,
        charset: mail_str_lower(mime_get_param_rfc2231(keys, vals, "charset")),
        boundary: mime_get_param_rfc2231(keys, vals, "boundary"),
        name: mime_get_param_rfc2231(keys, vals, "name"),
        format: mail_str_lower(mime_get_param_rfc2231(keys, vals, "format")),
        delsp: delsp,
        protocol: mail_str_lower(mime_get_param_rfc2231(keys, vals, "protocol")),
        micalg: mail_str_lower(mime_get_param_rfc2231(keys, vals, "micalg")),
        report_type: mail_str_lower(mime_get_param_rfc2231(keys, vals, "report-type")),
    }
}

pub fn mime_parse_disposition(val: str) -> MimeDisposition {
    if len(val) == 0 {
        return MimeDisposition { kind: "", filename: "", size: -1 }
    }
    mut main_b = mail_buf_new(32)
    mut keys = mail_str_list_new(8)
    mut vals = mail_str_list_new(8)
    mime_split_params(val, main_b, keys, vals)
    let kind = mail_str_lower(mail_buf_to_str(main_b))
    let fn_s = mime_get_param_rfc2231(keys, vals, "filename")
    let sz_s = mime_get_param_rfc2231(keys, vals, "size")
    mut sz = -1
    if len(sz_s) > 0 { sz = mail_str_parse_uint(sz_s) }
    return MimeDisposition { kind: kind, filename: fn_s, size: sz }
}

// Recursive MIME Tree Arena (guards against MIME bomb DoS: max depth 32, max parts 512)
struct MimePartInfo {
    parent_idx: int,
    depth: int,
    media: MimeMediaType,
    disp: MimeDisposition,
    content_id: str,
    cte: str,
    body_off: int,
    body_len: int,
    is_multipart: int,
}

struct MimeTree {
    // per-part spans in `meta` (stride 10)
    // [0]=parent, [1]=depth, [2]=is_mp, [3]=body_off, [4]=body_len, [5]=hdr_off, [6]=hdr_len, [7]=cid_off, [8]=cid_len, [9]=dec_slot
    meta: i64_buf,
    dec_pool: MailBuf,
    // per-part decoded spans (stride 2: off, len)
    dec_spans: i64_buf,
    // per-part strings pool for content-type, disp, cte, cid, filename
    str_pool: MailBuf,
    // stride 10: ct_o, ct_l, cd_o, cd_l, cte_o, cte_l, cid_o, cid_l, fn_o, fn_l
    str_spans: i64_buf,
    count: int,
    cap: int,
    err: int,
}

fn mime_tree_new() -> MimeTree {
    let cap = 64
    return MimeTree {
        meta: i64_buf(cap * 10),
        dec_pool: mail_buf_new(1024),
        dec_spans: i64_buf(cap * 2),
        str_pool: mail_buf_new(1024),
        str_spans: i64_buf(cap * 10),
        count: 0,
        cap: cap,
        err: 0,
    }
}

fn mime_tree_grow(mut t: MimeTree) {
    if t.count < t.cap { return 0 }
    let nc = t.cap * 2
    mut nm = i64_buf(nc * 10)
    mut nd = i64_buf(nc * 2)
    mut ns = i64_buf(nc * 10)
    mut i = 0
    while i < t.count * 10 { nm[i] = t.meta[i]; ns[i] = t.str_spans[i]; i += 1 }
    i = 0
    while i < t.count * 2 { nd[i] = t.dec_spans[i]; i += 1 }
    t.meta = nm
    t.dec_spans = nd
    t.str_spans = ns
    t.cap = nc
    return 0
}

fn mime_tree_put_s(mut t: MimeTree, s: str, base: int, slot: int) {
    t.str_spans[base + slot * 2] = t.str_pool.len
    t.str_spans[base + slot * 2 + 1] = len(s)
    mail_buf_push_str(t.str_pool, s)
    return 0
}

fn mime_tree_get_s(t: MimeTree, idx: int, slot: int) -> str {
    if idx < 0 || idx >= t.count { return "" }
    let base = idx * 10
    let n = t.str_spans[base + slot * 2 + 1]
    if n <= 0 { return "" }
    return str_from_u8(t.str_pool.data, t.str_spans[base + slot * 2], n)
}

fn mime_strip_angle(s: str) -> str {
    let t = mail_str_trim(s)
    let n = len(t)
    if n >= 2 {
        mut b = u8_buf(n + 2)
        let _w = u8_write_str(b, 0, t)
        if (b[0] & 255) == 60 && (b[n - 1] & 255) == 62 {
            return str_from_u8(b, 1, n - 2)
        }
    }
    return t
}

fn mime_decode_body(raw: u8_buf, off: int, n: int, cte: str, mut out: MailBuf) {
    if n <= 0 { return 0 }
    if mail_str_eq_ci(cte, "quoted-printable") != 0 {
        let _r = mime_qp_decode(raw, off, n, out)
        return 0
    }
    if mail_str_eq_ci(cte, "base64") != 0 {
        let _r = mime_b64_decode(raw, off, n, out)
        return 0
    }
    mail_buf_push_slice(out, raw, off, n)
    return 0
}

fn mime_buf_eq(a: u8_buf, aoff: int, b: u8_buf, boff: int, n: int) -> int {
    mut i = 0
    while i + 8 <= n {
        if u8_le(a, aoff + i, 8) != u8_le(b, boff + i, 8) { return 0 }
        i += 8
    }
    while i < n {
        if a[aoff + i] != b[boff + i] { return 0 }
        i += 1
    }
    return 1
}

fn mime_find_boundary_line(src: u8_buf, start: int, end: int, bmark: u8_buf, blen: int, mut out_next: i64_buf) -> int {
    // Searches for `--<boundary>` at beginning of line.
    // Returns start offset of `--<boundary>`, sets out_next[0] = offset of next line (after CRLF/LF),
    // sets out_next[1] = 1 if closing `--<boundary>--`, else 0.
    mut p = start
    while p < end {
        mut eol = mail_find_crlf(src, p, end)
        mut next_p = end
        if eol >= 0 { next_p = eol + 2 }
        else {
            let lf = u8_find_byte(src, p, end, 10)
            if lf >= 0 { eol = lf; next_p = lf + 1 }
            else { eol = end }
        }
        let ll = eol - p
        if ll >= blen && mime_buf_eq(src, p, bmark, 0, blen) != 0 {
            mut after = p + blen
            mut is_close = 0
            if after + 1 < eol && (src[after] & 255) == 45 && (src[after + 1] & 255) == 45 {
                is_close = 1
                after += 2
            }
            // Only linear transport padding (SP/TAB) allowed after boundary
            mut ok = 1
            while after < eol {
                let c = src[after] & 255
                if c != 32 && c != 9 { ok = 0; break }
                after += 1
            }
            if ok != 0 {
                out_next[0] = next_p
                out_next[1] = is_close
                return p
            }
        }
        p = next_p
    }
    return -1
}

fn mime_parse_part_rec(mut t: MimeTree, raw: u8_buf, off: int, n: int, parent_idx: int, depth: int) -> int {
    if t.err != 0 { return t.err }
    if depth > 32 { t.err = mail_err_too_deep(); return t.err }
    if t.count >= 512 { t.err = mail_err_too_deep(); return t.err }

    mut bo = i64_buf(2)
    let hdrs = mail_headers_parse(raw, off, n, bo)
    let body_rel = bo[0]
    let body_off = off + body_rel
    mut body_len = n - body_rel
    if body_len < 0 { body_len = 0 }

    let ct_raw = mail_headers_get(hdrs, "Content-Type")
    let media = mime_parse_content_type(ct_raw)
    let cd_raw = mail_headers_get(hdrs, "Content-Disposition")
    let disp = mime_parse_disposition(cd_raw)
    let cte = mail_str_lower(mail_str_trim(mail_headers_get_unfolded(hdrs, "Content-Transfer-Encoding")))
    let cid = mime_strip_angle(mail_headers_get_unfolded(hdrs, "Content-ID"))
    mut fname = disp.filename
    if len(fname) == 0 { fname = media.name }

    let is_mp = (mail_str_eq(media.kind, "multipart") != 0 && len(media.boundary) > 0)
    mut is_mp_i = 0
    if is_mp { is_mp_i = 1 }

    mime_tree_grow(t)
    let idx = t.count
    t.count += 1
    let mb = idx * 10
    t.meta[mb] = parent_idx
    t.meta[mb + 1] = depth
    t.meta[mb + 2] = is_mp_i
    t.meta[mb + 3] = body_off
    t.meta[mb + 4] = body_len
    t.meta[mb + 5] = off
    t.meta[mb + 6] = body_rel
    mime_tree_put_s(t, media.full, mb, 0)
    mime_tree_put_s(t, disp.kind, mb, 1)
    mime_tree_put_s(t, cte, mb, 2)
    mime_tree_put_s(t, cid, mb, 3)
    mime_tree_put_s(t, fname, mb, 4)

    // Store decoded body for leaf parts
    t.dec_spans[idx * 2] = t.dec_pool.len
    if is_mp_i == 0 && body_len > 0 {
        mut tmp = mail_buf_new(body_len + 8)
        mime_decode_body(raw, body_off, body_len, cte, tmp)
        // Un-flow RFC 3676 text/plain; format=flowed if requested
        if mail_str_eq(media.full, "text/plain") != 0 && mail_str_eq(media.format, "flowed") != 0 {
            let unf = mime_flowed_decode(mail_buf_to_str(tmp), media.delsp)
            mail_buf_push_str(t.dec_pool, unf)
        } else {
            mail_buf_push_slice(t.dec_pool, tmp.data, 0, tmp.len)
        }
    }
    t.dec_spans[idx * 2 + 1] = t.dec_pool.len - t.dec_spans[idx * 2]

    // Recurse into multipart children
    if is_mp_i != 0 {
        mut bmark_b = mail_buf_new(len(media.boundary) + 4)
        mail_buf_push_str(bmark_b, "--")
        mail_buf_push_str(bmark_b, media.boundary)
        let bend = body_off + body_len
        mut next_info = i64_buf(4)
        let first_b = mime_find_boundary_line(raw, body_off, bend, bmark_b.data, bmark_b.len, next_info)
        if first_b >= 0 && next_info[1] == 0 {
            mut part_start = next_info[0]
            while part_start < bend {
                let nb = mime_find_boundary_line(raw, part_start, bend, bmark_b.data, bmark_b.len, next_info)
                if nb < 0 { break }
                // Strip the CRLF (or LF) immediately preceding the boundary delimiter
                mut part_end = nb
                if part_end >= part_start + 2 && (raw[part_end - 2] & 255) == 13 && (raw[part_end - 1] & 255) == 10 {
                    part_end -= 2
                } else if part_end >= part_start + 1 && (raw[part_end - 1] & 255) == 10 {
                    part_end -= 1
                }
                if part_end > part_start {
                    let rc = mime_parse_part_rec(t, raw, part_start, part_end - part_start, idx, depth + 1)
                    if rc != 0 { return rc }
                }
                if next_info[1] != 0 { break }
                part_start = next_info[0]
            }
        }
    }
    // Also recurse into embedded message/rfc822 or message/global
    else if mail_str_eq(media.full, "message/rfc822") != 0 || mail_str_eq(media.full, "message/global") != 0 {
        let doff = t.dec_spans[idx * 2]
        let dlen = t.dec_spans[idx * 2 + 1]
        if dlen > 0 {
            let rc = mime_parse_part_rec(t, t.dec_pool.data, doff, dlen, idx, depth + 1)
            if rc != 0 { return rc }
        }
    }
    return 0
}

pub fn mime_parse_tree(raw: u8_buf, off: int, n: int) -> MimeTree {
    mut t = mime_tree_new()
    if n <= 0 || off < 0 || off + n > len(raw) {
        t.err = mail_err_syntax()
        return t
    }
    let _rc = mime_parse_part_rec(t, raw, off, n, -1, 0)
    return t
}

pub fn mime_tree_count(t: MimeTree) -> int { return t.count }
pub fn mime_tree_err(t: MimeTree) -> int { return t.err }
pub fn mime_tree_depth(t: MimeTree, idx: int) -> int { return t.meta[idx * 10 + 1] }
pub fn mime_tree_is_multipart(t: MimeTree, idx: int) -> int { return t.meta[idx * 10 + 2] }
pub fn mime_tree_content_type(t: MimeTree, idx: int) -> str { return mime_tree_get_s(t, idx, 0) }
pub fn mime_tree_disposition(t: MimeTree, idx: int) -> str { return mime_tree_get_s(t, idx, 1) }
pub fn mime_tree_cte(t: MimeTree, idx: int) -> str { return mime_tree_get_s(t, idx, 2) }
pub fn mime_tree_content_id(t: MimeTree, idx: int) -> str { return mime_tree_get_s(t, idx, 3) }
pub fn mime_tree_filename(t: MimeTree, idx: int) -> str { return mime_tree_get_s(t, idx, 4) }

pub fn mime_tree_body_bytes(t: MimeTree, idx: int, mut out: MailBuf) -> int {
    if idx < 0 || idx >= t.count { return 0 }
    let doff = t.dec_spans[idx * 2]
    let dlen = t.dec_spans[idx * 2 + 1]
    if dlen > 0 { mail_buf_push_slice(out, t.dec_pool.data, doff, dlen) }
    return dlen
}

pub fn mime_tree_body_str(t: MimeTree, idx: int) -> str {
    if idx < 0 || idx >= t.count { return "" }
    let doff = t.dec_spans[idx * 2]
    let dlen = t.dec_spans[idx * 2 + 1]
    if dlen <= 0 { return "" }
    return str_from_u8(t.dec_pool.data, doff, dlen)
}
