// ---------------------------------------------------------------------------
// 3. Zero-Allocation Reusable `HttpExchange` (`fasthttp` + `ArrayPool` style)
// ---------------------------------------------------------------------------

struct HttpExchange {
    req_buf: u8_buf,
    resp_buf: u8_buf,
    custom_hdrs: u8_buf,
    ci_scratch: u8_buf,
    hdr_noff: i64_buf,
    hdr_nlen: i64_buf,
    hdr_voff: i64_buf,
    hdr_vlen: i64_buf,
    // meta[0]=status, meta[1]=err, meta[2]=body_off, meta[3]=body_len,
    // meta[4]=hdr_count, meta[5]=custom_hdr_len, meta[6]=was_reused,
    // meta[7]=attempts, meta[8]=latency_ns, meta[9]=server_close,
    // meta[10]=total_read, meta[11]=content_length, meta[12]=is_chunked,
    // meta[13]=retry_after_ms, meta[14]=req_body_off, meta[15]=req_body_len,
    // meta[16]=hedged_win, meta[17]=fallback_used, meta[18]=last_delay_ms,
    // meta[19]=cancel_reason, meta[20]=attempt_deadline_ns
    meta: i64_buf,
    lease_tmp: i64_buf,
    exec_tmp: i64_buf,
    rel_tmp: i64_buf,
    q_tmp: i64_buf,
    no_ct: CancelToken,
    no_cts: HttpCts,
    req_cap: int,
    resp_cap: int,
    custom_hdr_cap: int,
    max_hdrs: int
}

pub fn http_exchange_new(req_cap: int, resp_cap: int, max_hdrs: int) -> HttpExchange {
    return HttpExchange {
        req_buf: u8_buf(req_cap),
        resp_buf: u8_buf(resp_cap),
        custom_hdrs: u8_buf(4096),
        ci_scratch: u8_buf(256),
        hdr_noff: i64_buf(max_hdrs),
        hdr_nlen: i64_buf(max_hdrs),
        hdr_voff: i64_buf(max_hdrs),
        hdr_vlen: i64_buf(max_hdrs),
        meta: i64_buf(24),
        lease_tmp: i64_buf(8),
        exec_tmp: i64_buf(4),
        rel_tmp: i64_buf(8),
        q_tmp: i64_buf(16),
        no_ct: cancel_token(0),
        no_cts: http_cts_make_internal(0),
        req_cap: req_cap,
        resp_cap: resp_cap,
        custom_hdr_cap: 4096,
        max_hdrs: max_hdrs
    }
}

pub fn http_exchange_reset(mut ex: HttpExchange) -> int {
    ex.meta[0] = 0
    ex.meta[1] = 0
    ex.meta[2] = 0
    ex.meta[3] = 0
    ex.meta[4] = 0
    ex.meta[6] = 0
    ex.meta[7] = 0
    ex.meta[8] = 0
    ex.meta[9] = 0
    ex.meta[10] = 0
    ex.meta[11] = -1
    ex.meta[12] = 0
    ex.meta[13] = -1
    ex.meta[16] = 0
    ex.meta[17] = 0
    ex.meta[18] = 0
    ex.meta[19] = 0
    ex.meta[20] = 0
    return 0
}

pub fn http_req_clear_headers(mut ex: HttpExchange) -> int {
    ex.meta[5] = 0
    return 0
}

pub fn http_req_add_header(mut ex: HttpExchange, name: str, val: str) -> int {
    let nlen = len(name)
    let vlen = len(val)
    if nlen <= 0 || vlen < 0 { return http_err_proto() }
    if http_has_ctl_or_sp(name) != 0 || http_has_ctl(val) != 0 { return http_err_proto() }
    let p = ex.meta[5]
    if p < 0 || nlen > ex.custom_hdr_cap - p || vlen > ex.custom_hdr_cap - p - nlen - 4 { return http_err_cap() }
    let w1 = u8_write_str(ex.custom_hdrs, p, name)
    if u8_find_byte(ex.custom_hdrs, p, p + w1, 58) >= 0 { return http_err_proto() }
    ex.custom_hdrs[p + w1] = 58
    ex.custom_hdrs[p + w1 + 1] = 32
    let w2 = u8_write_str(ex.custom_hdrs, p + w1 + 2, val)
    ex.meta[5] = http_write_crlf(ex.custom_hdrs, p + w1 + 2 + w2)
    return 0
}

pub fn http_resp_status(ex: HttpExchange) -> int { return ex.meta[0] }
pub fn http_resp_err(ex: HttpExchange) -> int { return ex.meta[1] }
pub fn http_resp_body_off(ex: HttpExchange) -> int { return ex.meta[2] }
pub fn http_resp_body_len(ex: HttpExchange) -> int { return ex.meta[3] }
pub fn http_resp_header_count(ex: HttpExchange) -> int { return ex.meta[4] }
pub fn http_resp_was_reused(ex: HttpExchange) -> int { return ex.meta[6] }
pub fn http_resp_attempts(ex: HttpExchange) -> int { return ex.meta[7] }
pub fn http_resp_latency_ns(ex: HttpExchange) -> int { return ex.meta[8] }
pub fn http_resp_retry_after_ms(ex: HttpExchange) -> int { return ex.meta[13] }
pub fn http_resp_hedged_win(ex: HttpExchange) -> int { return ex.meta[16] }
pub fn http_resp_fallback_used(ex: HttpExchange) -> int { return ex.meta[17] }
pub fn http_resp_cancel_reason(ex: HttpExchange) -> int { return ex.meta[19] }

pub fn http_resp_body_eq(ex: HttpExchange, target: str) -> int {
    return u8_eq(ex.resp_buf, ex.meta[2], ex.meta[3], target)
}

pub fn http_resp_body_copy(ex: HttpExchange, mut dst: u8_buf, dst_off: int) -> int {
    let blen = ex.meta[3]
    if blen <= 0 { return 0 }
    return buf_copy(dst, dst_off, ex.resp_buf, ex.meta[2], blen)
}

pub fn http_resp_body_str(ex: HttpExchange) -> str {
    let blen = ex.meta[3]
    if blen <= 0 { return "" }
    return str_from_u8(ex.resp_buf, ex.meta[2], blen)
}

pub fn http_resp_header_find(mut ex: HttpExchange, lower_name: str) -> int {
    let cnt = ex.meta[4]
    mut i = 0
    while i < cnt {
        if http_ascii_eq_ci_buf(ex.resp_buf, ex.hdr_noff[i], ex.hdr_nlen[i], ex.ci_scratch, lower_name) != 0 {
            return i
        }
        i += 1
    }
    return -1
}

pub fn http_resp_header_val_eq(ex: HttpExchange, hdr_idx: int, val: str) -> int {
    if hdr_idx < 0 || hdr_idx >= ex.meta[4] { return 0 }
    return u8_eq(ex.resp_buf, ex.hdr_voff[hdr_idx], ex.hdr_vlen[hdr_idx], val)
}

pub fn http_resp_header_copy(ex: HttpExchange, hdr_idx: int, mut dst: u8_buf, dst_off: int) -> int {
    if hdr_idx < 0 || hdr_idx >= ex.meta[4] { return 0 }
    let n = ex.hdr_vlen[hdr_idx]
    if n <= 0 { return 0 }
    return buf_copy(dst, dst_off, ex.resp_buf, ex.hdr_voff[hdr_idx], n)
}

