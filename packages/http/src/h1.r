// ---------------------------------------------------------------------------
// 5. Wire I/O, Request Builder, Zero-Copy Header & Chunked Body Parser
// ---------------------------------------------------------------------------

fn http_cts_cancel_reason_with_native(cts: HttpCts, mut ct: CancelToken) -> int {
    if ct.cancel_check() { return 1 }
    return http_cts_reason_depth(cts, 0)
}

fn http_wire_write_ex_ct(
    fd: int,
    tls: int,
    mut ex: HttpExchange,
    n: int,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    let deadline_ns = ex.meta[20]
    mut sent = 0
    while sent < n {
        let cr = http_cts_cancel_reason_with_native(cts, ct)
        if cr != 0 { ex.meta[19] = cr; return http_err_cancelled() }
        let rem_ms = (deadline_ns - clock_ns()) / 1000000
        if rem_ms <= 0 { return http_err_timeout() }
        mut sl = rem_ms
        if sl > 25 { sl = 25 }
        mut wn = 0
        if tls > 0 {
            wn = io_tls_net(tls, 2, ex.req_buf, sent, n - sent, sl)
        } else {
            wn = io_net_write(fd, ex.req_buf, sent, n - sent, sl)
        }
        if wn > 0 {
            sent += wn
        } else if wn != -60 {
            let cr2 = http_cts_cancel_reason_with_native(cts, ct)
            if cr2 != 0 { ex.meta[19] = cr2; return http_err_cancelled() }
            if wn == 0 { return -32 }
            return wn
        }
    }
    return sent
}

fn http_wire_read_ex_ct(
    fd: int,
    tls: int,
    mut ex: HttpExchange,
    off: int,
    cap: int,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    let deadline_ns = ex.meta[20]
    while 1 {
        let cr = http_cts_cancel_reason_with_native(cts, ct)
        if cr != 0 { ex.meta[19] = cr; return http_err_cancelled() }
        let rem_ms = (deadline_ns - clock_ns()) / 1000000
        if rem_ms <= 0 { return http_err_timeout() }
        mut sl = rem_ms
        if atomic_load(cts.active_flag) != 0 && atomic_load(cts.has_native) == 0 && atomic_load(cts.deadline_ns) == 0 {
            if sl > 200 { sl = 200 }
        } else if sl > 25 {
            sl = 25
        }
        mut nr = 0
        if tls > 0 {
            nr = io_tls_net(tls, 1, ex.resp_buf, off, cap, sl)
        } else {
            nr = io_net_read(fd, ex.resp_buf, off, cap, sl)
        }
        if nr > 0 {
            if !ct.cancel_charge(nr) { ex.meta[19] = 3; return http_err_cancelled() }
            let br = http_cts_charge_bytes_depth(cts, nr, 0)
            if br != 0 { ex.meta[19] = br; return http_err_cancelled() }
            return nr
        }
        if nr != -60 {
            let cr2 = http_cts_cancel_reason_with_native(cts, ct)
            if cr2 != 0 { ex.meta[19] = cr2; return http_err_cancelled() }
            return nr
        }
    }
    return http_err_read()
}

fn http_sleep_cts(ms: int, mut ct: CancelToken, cts: HttpCts) -> int {
    if ms <= 0 {
        return http_cts_cancel_reason_with_native(cts, ct)
    }
    let end_ns = clock_ns() + ms * 1000000
    while 1 {
        let r1 = http_cts_cancel_reason_with_native(cts, ct)
        if r1 != 0 { return r1 }
        let rem = (end_ns - clock_ns()) / 1000000
        if rem <= 0 { return 0 }
        mut sl = rem
        if sl > 5 { sl = 5 }
        io_sleep(sl)
        let r2 = http_cts_cancel_reason_with_native(cts, ct)
        if r2 != 0 { return r2 }
    }
    return 0
}

fn http_method_str(method: int) -> str {
    if method == 1 { return "GET " }
    if method == 2 { return "POST " }
    if method == 3 { return "PUT " }
    if method == 4 { return "DELETE " }
    if method == 5 { return "HEAD " }
    if method == 7 { return "OPTIONS " }
    if method == 8 { return "TRACE " }
    if method == 9 { return "CONNECT " }
    return "PATCH "
}

fn http_build_request(
    c: HttpClient,
    method: int,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange
) -> int {
    let mstr = http_method_str(method)
    if http_has_ctl_or_sp(path) != 0 || http_has_ctl_or_sp(c.cfg.host) != 0 { return http_err_proto() }
    if http_has_ctl(c.cfg.user_agent) != 0 || http_has_ctl(c.cfg.proxy.auth) != 0 || http_has_ctl(content_type) != 0 { return http_err_proto() }
    let plen = len(path)
    let hlen = len(c.cfg.host)
    let ualen = len(c.cfg.user_agent)
    let chlen = ex.meta[5]
    let ctlen = len(content_type)
    let need_cl = body_len > 0 || method == 2 || method == 3 || method == 6
    let use_fwd_proxy = c.cfg.is_tls == 0 && len(c.cfg.proxy.host) > 0 && c.cfg.proxy.port > 0
    mut proxy_extra = 0
    if use_fwd_proxy { proxy_extra = hlen + len(c.cfg.proxy.auth) + 64 }
    let header_est = len(mstr) + plen + hlen + ualen + chlen + ctlen + proxy_extra + 160
    if header_est + body_len > ex.req_cap { return http_err_cap() }

    mut p = u8_write_str(ex.req_buf, 0, mstr)
    if use_fwd_proxy {
        p += u8_write_str(ex.req_buf, p, "http://")
        p += u8_write_str(ex.req_buf, p, c.cfg.host)
        if c.cfg.port != 80 {
            ex.req_buf[p] = 58
            p += 1 + u8_write_int(ex.req_buf, p + 1, c.cfg.port)
        }
    }
    if plen == 0 {
        ex.req_buf[p] = 47; p += 1
    } else {
        p += u8_write_str(ex.req_buf, p, path)
    }
    p += u8_write_str(ex.req_buf, p, " HTTP/1.1")
    p = http_write_crlf(ex.req_buf, p)

    p += u8_write_str(ex.req_buf, p, "Host: ")
    p += u8_write_str(ex.req_buf, p, c.cfg.host)
    if (c.cfg.is_tls == 0 && c.cfg.port != 80) || (c.cfg.is_tls != 0 && c.cfg.port != 443) {
        ex.req_buf[p] = 58
        p += 1 + u8_write_int(ex.req_buf, p + 1, c.cfg.port)
    }
    p = http_write_crlf(ex.req_buf, p)

    p += u8_write_str(ex.req_buf, p, "Connection: keep-alive")
    p = http_write_crlf(ex.req_buf, p)

    if use_fwd_proxy && len(c.cfg.proxy.auth) > 0 {
        p += u8_write_str(ex.req_buf, p, "Proxy-Authorization: ")
        p += u8_write_str(ex.req_buf, p, c.cfg.proxy.auth)
        p = http_write_crlf(ex.req_buf, p)
    }

    if ualen > 0 {
        p += u8_write_str(ex.req_buf, p, "User-Agent: ")
        p += u8_write_str(ex.req_buf, p, c.cfg.user_agent)
        p = http_write_crlf(ex.req_buf, p)
    }

    if chlen > 0 {
        buf_copy(ex.req_buf, p, ex.custom_hdrs, 0, chlen)
        p += chlen
    }

    if need_cl {
        if ctlen > 0 {
            p += u8_write_str(ex.req_buf, p, "Content-Type: ")
            p += u8_write_str(ex.req_buf, p, content_type)
            p = http_write_crlf(ex.req_buf, p)
        }
        p += u8_write_str(ex.req_buf, p, "Content-Length: ")
        p += u8_write_int(ex.req_buf, p, body_len)
        p = http_write_crlf(ex.req_buf, p)
    }

    p = http_write_crlf(ex.req_buf, p)
    if body_len > 0 {
        buf_copy(ex.req_buf, p, body, body_off, body_len)
        p += body_len
    }
    return p
}


fn http_parse_response_headers(mut ex: HttpExchange, hdr_end: int) -> int {
    let st = http_parse_status(ex.resp_buf, hdr_end)
    if st < 0 { return http_err_proto() }
    ex.meta[0] = st
    ex.meta[11] = -1
    ex.meta[12] = 0
    ex.meta[9] = 0
    ex.meta[13] = -1

    // HTTP/1.0 defaults to Connection: close unless explicitly keep-alive
    mut is_http10 = 0
    if hdr_end >= 8 && u8_eq(ex.resp_buf, 0, 8, "HTTP/1.0") != 0 {
        is_http10 = 1
        ex.meta[9] = 1
    }

    let first_eol = http_find_crlf(ex.resp_buf, 0, hdr_end)
    if first_eol < 0 {
        ex.meta[4] = 0
        return 0
    }
    mut p = first_eol + 2
    mut cnt = 0

    while p < hdr_end {
        mut nl = http_find_crlf(ex.resp_buf, p, hdr_end)
        if nl < 0 { nl = hdr_end }
        let colon = u8_find_byte(ex.resp_buf, p, nl, 58)
        if colon > p {
            let nlen = colon - p
            mut v0 = colon + 1
            while v0 < nl && (ex.resp_buf[v0] == 32 || ex.resp_buf[v0] == 9) { v0 += 1 }
            mut v1 = nl
            while v1 > v0 && (ex.resp_buf[v1 - 1] == 32 || ex.resp_buf[v1 - 1] == 9) { v1 -= 1 }
            let vlen = v1 - v0
            if cnt < ex.max_hdrs {
                ex.hdr_noff[cnt] = p
                ex.hdr_nlen[cnt] = nlen
                ex.hdr_voff[cnt] = v0
                ex.hdr_vlen[cnt] = vlen
                cnt += 1
            }
            if http_ascii_eq_ci_buf(ex.resp_buf, p, nlen, ex.ci_scratch, "content-length") != 0 {
                let cl = http_parse_uint(ex.resp_buf, v0, vlen)
                if cl >= 0 { ex.meta[11] = cl }
            } else if http_ascii_eq_ci_buf(ex.resp_buf, p, nlen, ex.ci_scratch, "transfer-encoding") != 0 {
                if http_ascii_contains_ci_buf(ex.resp_buf, v0, vlen, ex.ci_scratch, "chunked") != 0 {
                    ex.meta[12] = 1
                }
            } else if http_ascii_eq_ci_buf(ex.resp_buf, p, nlen, ex.ci_scratch, "retry-after") != 0 {
                let ra_s = http_parse_uint(ex.resp_buf, v0, vlen)
                if ra_s >= 0 {
                    mut ra_ms = ra_s * 1000
                    if ra_ms > 600000 { ra_ms = 600000 }
                    ex.meta[13] = ra_ms
                } else {
                    let dt_ms = http_parse_date_ms(ex.resp_buf, v0, vlen)
                    if dt_ms >= 0 {
                        mut ra_ms = dt_ms - io_now_ms()
                        if ra_ms < 0 { ra_ms = 0 }
                        if ra_ms > 600000 { ra_ms = 600000 }
                        ex.meta[13] = ra_ms
                    }
                }
            } else if http_ascii_eq_ci_buf(ex.resp_buf, p, nlen, ex.ci_scratch, "connection") != 0 {
                if http_ascii_contains_ci_buf(ex.resp_buf, v0, vlen, ex.ci_scratch, "close") != 0 {
                    ex.meta[9] = 1
                } else if is_http10 != 0 && http_ascii_contains_ci_buf(ex.resp_buf, v0, vlen, ex.ci_scratch, "keep-alive") != 0 {
                    ex.meta[9] = 0
                }
            }
        }
        p = nl + 2
    }
    ex.meta[4] = cnt
    return 0
}

fn http_rem_timeout_ms(deadline_ns: int, attempt_ms: int) -> int {
    let rem_ms = (deadline_ns - clock_ns()) / 1000000
    if rem_ms <= 0 { return 0 }
    if rem_ms < attempt_ms { return rem_ms }
    return attempt_ms
}

// In-place zero-alloc HTTP/1.1 Transfer-Encoding: chunked decoder with CancelToken + HttpCts support.
// Reads wire bytes into `ex.resp_buf`, validates each `<hex>\r\n<data>\r\n`, and compacts
// decoded bytes via overlap-safe SIMD `buf_copy` (`memmove`) starting at `body_start`.
fn http_read_chunked_inplace_ct(
    fd: int,
    tls: int,
    mut ex: HttpExchange,
    body_start: int,
    initial_total: int,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    mut avail = initial_total
    mut rp = body_start
    mut wp = body_start

    while 1 {
        let cr = http_cts_cancel_reason_with_native(cts, ct)
        if cr != 0 { ex.meta[19] = cr; return http_err_cancelled() }
        // Ensure we have `<hex>\r\n` size line at `rp`
        mut sz_eol = http_find_crlf(ex.resp_buf, rp, avail)
        while sz_eol < 0 {
            if avail >= ex.resp_cap {
                if wp < rp && avail > rp {
                    let tail = avail - rp
                    buf_copy(ex.resp_buf, wp, ex.resp_buf, rp, tail)
                    rp = wp
                    avail = wp + tail
                }
                if avail >= ex.resp_cap { return http_err_cap() }
            }
            let nr = http_wire_read_ex_ct(fd, tls, ex, avail, ex.resp_cap - avail, ct, cts)
            if nr == http_err_cancelled() || nr == http_err_timeout() { return nr }
            if nr < 0 { return http_err_read() }
            if nr == 0 { return http_err_proto() }
            avail += nr
            sz_eol = http_find_crlf(ex.resp_buf, rp, avail)
        }

        let chunk_sz = http_parse_hex_line(ex.resp_buf, rp, sz_eol - rp)
        if chunk_sz < 0 { return http_err_proto() }
        rp = sz_eol + 2

        if chunk_sz == 0 {
            while 1 {
                if avail - rp >= 2 && ex.resp_buf[rp] == 13 && ex.resp_buf[rp + 1] == 10 {
                    ex.meta[2] = body_start
                    ex.meta[3] = wp - body_start
                    return 0
                }
                let tr_end = http_find_crlfcrlf(ex.resp_buf, rp, avail)
                if tr_end >= 0 {
                    // RFC 9112 Section 7.1.2: parse trailer fields into ex.hdr_*
                    mut tp = rp
                    mut cnt = ex.meta[4]
                    while tp < tr_end {
                        mut tnl = http_find_crlf(ex.resp_buf, tp, tr_end)
                        if tnl < 0 { tnl = tr_end }
                        let col = u8_find_byte(ex.resp_buf, tp, tnl, 58)
                        if col > tp && cnt < ex.max_hdrs {
                            mut v0 = col + 1
                            while v0 < tnl && (ex.resp_buf[v0] == 32 || ex.resp_buf[v0] == 9) { v0 += 1 }
                            mut v1 = tnl
                            while v1 > v0 && (ex.resp_buf[v1 - 1] == 32 || ex.resp_buf[v1 - 1] == 9) { v1 -= 1 }
                            ex.hdr_noff[cnt] = tp
                            ex.hdr_nlen[cnt] = col - tp
                            ex.hdr_voff[cnt] = v0
                            ex.hdr_vlen[cnt] = v1 - v0
                            cnt += 1
                        }
                        tp = tnl + 2
                    }
                    ex.meta[4] = cnt
                    ex.meta[2] = body_start
                    ex.meta[3] = wp - body_start
                    return 0
                }
                if avail >= ex.resp_cap { return http_err_cap() }
                let nr = http_wire_read_ex_ct(fd, tls, ex, avail, ex.resp_cap - avail, ct, cts)
                if nr == http_err_cancelled() || nr == http_err_timeout() { return nr }
                if nr <= 0 { return http_err_proto() }
                avail += nr
            }
        }

        mut remaining = chunk_sz
        while remaining > 0 {
            let have = avail - rp
            if have > 0 {
                mut take = remaining
                if have < take { take = have }
                if wp != rp { buf_copy(ex.resp_buf, wp, ex.resp_buf, rp, take) }
                wp += take
                rp += take
                remaining -= take
            }
            if remaining > 0 {
                rp = wp
                avail = wp
                let space = ex.resp_cap - avail
                if space <= 0 { return http_err_cap() }
                let nr = http_wire_read_ex_ct(fd, tls, ex, avail, space, ct, cts)
                if nr == http_err_cancelled() || nr == http_err_timeout() { return nr }
                if nr < 0 { return http_err_read() }
                if nr == 0 { return http_err_proto() }
                avail += nr
            }
        }

        while avail - rp < 2 {
            if avail >= ex.resp_cap { return http_err_cap() }
            let nr = http_wire_read_ex_ct(fd, tls, ex, avail, ex.resp_cap - avail, ct, cts)
            if nr == http_err_cancelled() || nr == http_err_timeout() { return nr }
            if nr <= 0 { return http_err_proto() }
            avail += nr
        }
        if ex.resp_buf[rp] != 13 || ex.resp_buf[rp + 1] != 10 { return http_err_proto() }
        rp += 2
    }
    return 0
}

fn http_wire_write_span_ct(
    fd: int,
    tls: int,
    mut src: u8_buf,
    packed_on: int,
    mut ex: HttpExchange,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    let off = packed_on >> 32
    let n = packed_on & 4294967295
    let deadline_ns = ex.meta[20]
    mut sent = 0
    while sent < n {
        let cr = http_cts_cancel_reason_with_native(cts, ct)
        if cr != 0 { ex.meta[19] = cr; return http_err_cancelled() }
        let rem_ms = (deadline_ns - clock_ns()) / 1000000
        if rem_ms <= 0 { return http_err_timeout() }
        mut sl = rem_ms
        if sl > 25 { sl = 25 }
        mut wn = 0
        if tls > 0 {
            wn = io_tls_net(tls, 2, src, off + sent, n - sent, sl)
        } else {
            wn = io_net_write(fd, src, off + sent, n - sent, sl)
        }
        if wn > 0 {
            sent += wn
        } else if wn == -60 {
            // retry slice
        } else if wn == 0 {
            return -32
        } else {
            return http_err_write()
        }
    }
    return sent
}

fn http_has_expect_100(mut ex: HttpExchange) -> int {
    let chlen = ex.meta[5]
    if chlen <= 0 { return 0 }
    mut p = 0
    while p < chlen {
        mut nl = http_find_crlf(ex.custom_hdrs, p, chlen)
        if nl < 0 { nl = chlen }
        let col = u8_find_byte(ex.custom_hdrs, p, nl, 58)
        if col > p && http_ascii_eq_ci_buf(ex.custom_hdrs, p, col - p, ex.ci_scratch, "expect") != 0 {
            mut v0 = col + 1
            while v0 < nl && (ex.custom_hdrs[v0] == 32 || ex.custom_hdrs[v0] == 9) { v0 += 1 }
            mut v1 = nl
            while v1 > v0 && (ex.custom_hdrs[v1 - 1] == 32 || ex.custom_hdrs[v1 - 1] == 9) { v1 -= 1 }
            if http_ascii_eq_ci_buf(ex.custom_hdrs, v0, v1 - v0, ex.ci_scratch, "100-continue") != 0 {
                return 1
            }
        }
        p = nl + 2
    }
    return 0
}

// Single wire round-trip on an already-leased (or freshly-dialed) connection.
// Expects ex.meta[20] = total_deadline on entry; updates ex.meta[20] = attempt_deadline.
// Sets ex.exec_tmp[0] = keep_alive_ok (1/0), ex.exec_tmp[1] = pre_response_fail (1/0)
fn http_execute_attempt_ct(
    c: HttpClient,
    fd: int,
    tls: int,
    method: int,
    req_len: int,
    mut ex: HttpExchange,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    ex.exec_tmp[0] = 0
    ex.exec_tmp[1] = 0
    let total_deadline = ex.meta[20]
    mut attempt_deadline = clock_ns() + c.cfg.attempt_timeout_ms * 1000000
    if total_deadline < attempt_deadline { attempt_deadline = total_deadline }
    ex.meta[20] = attempt_deadline

    mut total = 0
    mut hdr_end = -1
    if ex.meta[21] != 0 && ex.meta[15] > 0 && req_len > ex.meta[15] {
        let blen = ex.meta[15]
        let hdr_part = req_len - blen
        let wn0 = http_wire_write_ex_ct(fd, tls, ex, hdr_part, ct, cts)
        if wn0 < 0 {
            if wn0 == http_err_cancelled() { return http_err_cancelled() }
            ex.exec_tmp[1] = 1
            if wn0 == http_err_timeout() { return http_err_timeout() }
            return http_err_write()
        }
        mut wait_100 = clock_ns() + 1000000000
        if attempt_deadline < wait_100 { wait_100 = attempt_deadline }
        ex.meta[20] = wait_100
        mut send_body = 1
        while 1 {
            if total >= ex.resp_cap { ex.meta[20] = attempt_deadline; return http_err_cap() }
            let nr = http_wire_read_ex_ct(fd, tls, ex, total, ex.resp_cap - total, ct, cts)
            if nr == http_err_cancelled() { ex.meta[20] = attempt_deadline; return http_err_cancelled() }
            if nr == http_err_timeout() { break }
            if nr < 0 { ex.meta[20] = attempt_deadline; return http_err_read() }
            if nr == 0 {
                ex.meta[20] = attempt_deadline
                if total == 0 { ex.exec_tmp[1] = 1; return http_err_read() }
                return http_err_proto()
            }
            mut sf = total - 3
            if sf < 0 { sf = 0 }
            total += nr
            hdr_end = http_find_crlfcrlf(ex.resp_buf, sf, total)
            if hdr_end >= 0 {
                let st0 = http_parse_status(ex.resp_buf, hdr_end)
                if st0 == 100 {
                    let rem0 = total - (hdr_end + 4)
                    if rem0 > 0 { buf_copy(ex.resp_buf, 0, ex.resp_buf, hdr_end + 4, rem0) }
                    total = rem0
                    hdr_end = -1
                    break
                } else if st0 >= 100 && st0 < 200 && st0 != 101 {
                    let rem0 = total - (hdr_end + 4)
                    if rem0 > 0 { buf_copy(ex.resp_buf, 0, ex.resp_buf, hdr_end + 4, rem0) }
                    total = rem0
                    hdr_end = -1
                } else {
                    send_body = 0
                    break
                }
            }
        }
        ex.meta[20] = attempt_deadline
        if send_body != 0 {
            let wn1 = http_wire_write_span_ct(fd, tls, ex.req_buf, (hdr_part << 32) + blen, ex, ct, cts)
            if wn1 < 0 {
                if wn1 == http_err_cancelled() { return http_err_cancelled() }
                if wn1 == http_err_timeout() { return http_err_timeout() }
                return http_err_write()
            }
        }
    } else {
        let wn = http_wire_write_ex_ct(fd, tls, ex, req_len, ct, cts)
        if wn < 0 {
            if wn == http_err_cancelled() { return http_err_cancelled() }
            ex.exec_tmp[1] = 1
            if wn == http_err_timeout() { return http_err_timeout() }
            return http_err_write()
        }
    }

    while 1 {
        if hdr_end < 0 {
            if total > 0 { hdr_end = http_find_crlfcrlf(ex.resp_buf, 0, total) }
            while hdr_end < 0 {
                if total >= ex.resp_cap { return http_err_cap() }
                let nr = http_wire_read_ex_ct(fd, tls, ex, total, ex.resp_cap - total, ct, cts)
                if nr < 0 {
                    if nr == http_err_cancelled() { return http_err_cancelled() }
                    if total == 0 { ex.exec_tmp[1] = 1 }
                    if nr == http_err_timeout() { return http_err_timeout() }
                    return http_err_read()
                }
                if nr == 0 {
                    if total == 0 { ex.exec_tmp[1] = 1; return http_err_read() }
                    return http_err_proto()
                }
                mut scan_from = total - 3
                if scan_from < 0 { scan_from = 0 }
                total += nr
                hdr_end = http_find_crlfcrlf(ex.resp_buf, scan_from, total)
            }
        }
        let st_chk = http_parse_status(ex.resp_buf, hdr_end)
        if st_chk >= 100 && st_chk < 200 && st_chk != 101 {
            let consumed = hdr_end + 4
            let rem = total - consumed
            if rem > 0 { buf_copy(ex.resp_buf, 0, ex.resp_buf, consumed, rem) }
            total = rem
            hdr_end = -1
        } else {
            break
        }
    }

    let perr = http_parse_response_headers(ex, hdr_end)
    if perr != 0 { return perr }

    let st = ex.meta[0]
    let body_start = hdr_end + 4
    let is_bodyless = method == 5 || st == 204 || st == 304 || (st >= 100 && st < 200)

    if is_bodyless {
        ex.meta[2] = body_start
        ex.meta[3] = 0
        if ex.meta[9] == 0 { ex.exec_tmp[0] = 1 }
        return 0
    }

    if ex.meta[12] != 0 {
        let cerr = http_read_chunked_inplace_ct(fd, tls, ex, body_start, total, ct, cts)
        if cerr != 0 { return cerr }
        if ex.meta[9] == 0 { ex.exec_tmp[0] = 1 }
        return 0
    }

    let cl = ex.meta[11]
    if cl >= 0 {
        if body_start + cl > ex.resp_cap { return http_err_cap() }
        while total < body_start + cl {
            let nr = http_wire_read_ex_ct(fd, tls, ex, total, ex.resp_cap - total, ct, cts)
            if nr == http_err_cancelled() || nr == http_err_timeout() { return nr }
            if nr < 0 { return http_err_read() }
            if nr == 0 { return http_err_proto() }
            total += nr
        }
        ex.meta[2] = body_start
        ex.meta[3] = cl
        if ex.meta[9] == 0 { ex.exec_tmp[0] = 1 }
        return 0
    }

    while total < ex.resp_cap {
        let nr = http_wire_read_ex_ct(fd, tls, ex, total, ex.resp_cap - total, ct, cts)
        if nr == http_err_cancelled() || nr == http_err_timeout() { return nr }
        if nr < 0 { return http_err_read() }
        if nr == 0 { break }
        total += nr
    }
    ex.meta[2] = body_start
    ex.meta[3] = total - body_start
    ex.meta[9] = 1
    ex.exec_tmp[0] = 0
    return 0
}

fn http_is_retryable_status(c: HttpClient, st: int) -> int {
    if st == 408 || st == 429 || st == 502 || st == 503 || st == 504 { return 1 }
    if st == 500 && c.cfg.retry_on_500 != 0 { return 1 }
    return 0
}

fn http_can_retry_method(c: HttpClient, method: int) -> int {
    if http_is_idempotent(method) != 0 || c.cfg.retry_non_idempotent != 0 { return 1 }
    return 0
}

// ---------------------------------------------------------------------------
// 6. Client Request Execution API (CT, Keep-Alive, Backoff/Jitter, CB, RateLimit, Bulkhead)
// ---------------------------------------------------------------------------

fn http_proxy_connect_tunnel(
    proxy: HttpProxyConfig,
    target_host: str,
    target_port: int,
    timeout_ms: int
) -> int {
    // The target host and proxy credentials are written into the CONNECT request as given.
    if len(target_host) == 0 || http_has_ctl_or_sp(target_host) != 0 || http_has_ctl(proxy.auth) != 0 { return http_err_proto() }
    mut tmo = timeout_ms
    if tmo <= 0 { tmo = 5000 }
    let fd = io_net_dial(proxy.host, proxy.port, tmo)
    if fd < 0 { return http_err_dial() }

    mut req = u8_buf(len(target_host) * 2 + len(proxy.auth) + 128)
    mut p = u8_write_str(req, 0, "CONNECT ")
    p += u8_write_str(req, p, target_host)
    req[p] = 58; p += 1
    p += u8_write_int(req, p, target_port)
    p += u8_write_str(req, p, " HTTP/1.1")
    p = http_write_crlf(req, p)
    p += u8_write_str(req, p, "Host: ")
    p += u8_write_str(req, p, target_host)
    req[p] = 58; p += 1
    p += u8_write_int(req, p, target_port)
    p = http_write_crlf(req, p)
    if len(proxy.auth) > 0 {
        p += u8_write_str(req, p, "Proxy-Authorization: ")
        p += u8_write_str(req, p, proxy.auth)
        p = http_write_crlf(req, p)
    }
    p = http_write_crlf(req, p)

    mut sent = 0
    while sent < p {
        let wn = io_net_write(fd, req, sent, p - sent, tmo)
        if wn <= 0 { io_close(fd); return http_err_write() }
        sent += wn
    }

    // Read 1 byte at a time until "\r\n\r\n" so zero TLS handshake bytes are over-consumed
    mut rb = u8_buf(2048)
    mut rp = 0
    while rp < 2048 {
        let nr = io_net_read(fd, rb, rp, 1, tmo)
        if nr <= 0 { io_close(fd); return http_err_read() }
        rp += nr
        if rp >= 4 && rb[rp - 4] == 13 && rb[rp - 3] == 10 && rb[rp - 2] == 13 && rb[rp - 1] == 10 {
            break
        }
    }
    let st = http_parse_status(rb, rp)
    if st < 200 || st >= 300 {
        io_close(fd)
        return http_err_dial()
    }
    return fd
}

fn http_dial_origin_or_proxy(c: HttpClient, cmo: int) -> int {
    if len(c.cfg.proxy.host) > 0 && c.cfg.proxy.port > 0 {
        if c.cfg.is_tls != 0 {
            return http_proxy_connect_tunnel(c.cfg.proxy, c.cfg.host, c.cfg.port, cmo)
        }
        return io_net_dial(c.cfg.proxy.host, c.cfg.proxy.port, cmo)
    }
    return io_net_dial(c.cfg.host, c.cfg.port, cmo)
}

fn http_client_send_inner(
    c: HttpClient,
    method: int,
    path: str,
    content_type: str,
    body: u8_buf,
    mut ex: HttpExchange,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    let body_off = ex.meta[14]
    let body_len = ex.meta[15]
    ex.meta[21] = 0
    if body_len > 0 && http_has_expect_100(ex) != 0 { ex.meta[21] = 1 }
    let t_start = clock_ns()
    let total_deadline = t_start + c.cfg.total_timeout_ms * 1000000

    let req_len = http_build_request(c, method, path, content_type, body, body_off, body_len, ex)
    if req_len < 0 {
        ex.meta[1] = req_len
        ex.meta[8] = clock_ns() - t_start
        return req_len
    }

    mut attempts = 0
    mut attempt_idx = 0
    mut stale_retried = 0
    mut count_first_req = 1

    mut lease_out = ex.lease_tmp
    mut rel_out = ex.rel_tmp
    while 1 {
        let cr0 = http_cts_cancel_reason_with_native(cts, ct)
        if cr0 != 0 {
            http_record_metric(c.factory, 14)
            ex.meta[1] = http_err_cancelled()
            ex.meta[19] = cr0
            ex.meta[7] = attempts
            ex.meta[8] = clock_ns() - t_start
            return http_err_cancelled()
        }
        let now = clock_ns()
        if now >= total_deadline {
            ex.meta[1] = http_err_timeout()
            ex.meta[7] = attempts
            ex.meta[8] = now - t_start
            return http_err_timeout()
        }

        let wait_deadline = now + c.cfg.connect_timeout_ms * 1000000
        mut lease_rc = -1
        while 1 {
            let cr1 = http_cts_cancel_reason_with_native(cts, ct)
            if cr1 != 0 {
                http_record_metric(c.factory, 14)
                ex.meta[1] = http_err_cancelled()
                ex.meta[19] = cr1
                ex.meta[7] = attempts
                ex.meta[8] = clock_ns() - t_start
                return http_err_cancelled()
            }
            let lnow = clock_ns()
            lease_rc = c.factory.pool.lock(st => http_pool_lease_step_locked(st, c, lnow, count_first_req, lease_out))
            count_first_req = 0
            if lease_rc == 2 {
                http_close_conn(ex.lease_tmp[0], ex.lease_tmp[1])
            } else if lease_rc == -1 {
                let wnow = clock_ns()
                if wnow >= wait_deadline || wnow >= total_deadline {
                    mut wait_err = http_err_pool_busy()
                    if wnow >= total_deadline { wait_err = http_err_timeout() }
                    ex.meta[1] = wait_err
                    ex.meta[7] = attempts
                    ex.meta[8] = wnow - t_start
                    return wait_err
                }
                io_sleep(1)
            } else {
                break
            }
        }

        if lease_rc == -2 {
            ex.meta[1] = http_err_circuit_open()
            ex.meta[7] = attempts
            ex.meta[8] = clock_ns() - t_start
            return http_err_circuit_open()
        }

        mut fd = ex.lease_tmp[0]
        mut tls = ex.lease_tmp[1]
        let created_ns = ex.lease_tmp[2]
        let was_reused = lease_rc == 1
        if was_reused { ex.meta[6] = 1 } else { ex.meta[6] = 0 }

        // Enforce HttpCts shared attempt budget before dispatching or dialing
        let att_ovr = http_cts_charge_attempt_depth(cts, 0)
        mut err = 0
        if att_ovr != 0 {
            ex.meta[19] = att_ovr
            err = http_err_cancelled()
        } else if fd < 0 {
            let cmo = http_rem_timeout_ms(total_deadline, c.cfg.connect_timeout_ms)
            if cmo <= 0 {
                err = http_err_timeout()
            } else {
                fd = http_dial_origin_or_proxy(c, cmo)
                if fd < 0 {
                    err = http_err_dial()
                } else {
                    let ar0 = http_cts_attach_fd_depth(cts, fd, 0)
                    if ar0 != 0 {
                        ex.meta[19] = ar0
                        err = http_err_cancelled()
                    } else if c.cfg.is_tls != 0 {
                        if c.factory.tls_ctx <= 0 {
                            err = http_err_tls()
                        } else {
                            tls = io_tls_start(c.factory.tls_ctx, fd, c.cfg.host)
                            if tls <= 0 {
                                err = http_err_tls()
                            } else {
                                let hmo = http_rem_timeout_ms(total_deadline, c.cfg.connect_timeout_ms)
                                let hs = io_tls_net(tls, 0, ex.req_buf, 0, 0, hmo)
                                if hs != 1 { err = http_err_tls() }
                                if err == 0 && http_verify_tls_pin(tls, c.factory.pin_sha256) == 0 { err = http_err_tls() }
                                if err == 0 {
                                    let cr_tls = http_cts_cancel_reason_with_native(cts, ct)
                                    if cr_tls != 0 { ex.meta[19] = cr_tls; err = http_err_cancelled() }
                                }
                            }
                        }
                    }
                }
            }
        } else {
            let ar1 = http_cts_attach_fd_depth(cts, fd, 0)
            if ar1 != 0 {
                ex.meta[19] = ar1
                err = http_err_cancelled()
            }
        }

        if err != http_err_cancelled() { attempts += 1 }
        if err == 0 {
            ex.meta[20] = total_deadline
            err = http_execute_attempt_ct(c, fd, tls, method, req_len, ex, ct, cts)
        } else {
            ex.exec_tmp[0] = 0
            ex.exec_tmp[1] = 0
        }
        if fd >= 0 {
            http_cts_detach_fd_depth(cts, fd, 0)
        }

        let cr_post = http_cts_cancel_reason_with_native(cts, ct)
        let is_cancelled = err == http_err_cancelled() || cr_post != 0
        if is_cancelled {
            err = http_err_cancelled()
            if ex.meta[19] == 0 {
                if cr_post != 0 { ex.meta[19] = cr_post } else { ex.meta[19] = 1 }
            }
        }
        let is_stale_retry = !is_cancelled && err != 0 && was_reused && ex.exec_tmp[1] != 0 && stale_retried == 0 && http_can_retry_method(c, method) != 0
        let keep_alive = !is_cancelled && err == 0 && ex.exec_tmp[0] != 0
        mut cb_out = 0
        if is_cancelled || is_stale_retry {
            cb_out = 2
        } else if err != 0 || http_is_retryable_status(c, ex.meta[0]) != 0 {
            cb_out = 1
        }

        mut keep_i = 0
        if keep_alive { keep_i = 1 }
        rel_out[0] = fd
        rel_out[1] = tls
        rel_out[2] = created_ns
        rel_out[3] = clock_ns()
        rel_out[4] = keep_i
        rel_out[5] = cb_out
        c.factory.pool.lock(st => http_pool_release_locked(st, c, rel_out))
        if rel_out[0] >= 0 || rel_out[1] > 0 {
            http_close_conn(rel_out[0], rel_out[1])
        }

        if is_cancelled {
            http_record_metric(c.factory, 14)
            ex.meta[1] = http_err_cancelled()
            ex.meta[7] = attempts
            ex.meta[8] = clock_ns() - t_start
            return http_err_cancelled()
        }

        if is_stale_retry {
            stale_retried = 1
            http_record_metric(c.factory, 6)
        } else {
            let transient_fail = err != 0 || http_is_retryable_status(c, ex.meta[0]) != 0
            if transient_fail == 0 {
                ex.meta[1] = 0
                ex.meta[7] = attempts
                ex.meta[8] = clock_ns() - t_start
                return 0
            }

            let can_retry = http_can_retry_method(c, method) != 0 && err != http_err_cap() && err != http_err_proto() && attempt_idx < c.cfg.max_retries
            let rnow = clock_ns()
            if can_retry == 0 || rnow >= total_deadline {
                ex.meta[1] = err
                ex.meta[7] = attempts
                ex.meta[8] = rnow - t_start
                return err
            }

            // Google SRE / Envoy Retry Budget check before spending a retry
            let rb_cfg = c.cfg.retry_budget
            if rb_cfg.ratio_pct > 0 {
                let rb_ok = c.factory.pool.lock(st => http_rb_try_consume_locked(st, c))
                if rb_ok == 0 {
                    ex.meta[1] = err
                    ex.meta[7] = attempts
                    ex.meta[8] = clock_ns() - t_start
                    return err
                }
            }

            http_record_metric(c.factory, 7)
            let rem_now = clock_ns()
            let rem_ms = (total_deadline - rem_now) / 1000000
            if rem_ms <= 0 {
                ex.meta[1] = err
                ex.meta[7] = attempts
                ex.meta[8] = rem_now - t_start
                return err
            }

            mut delay = 0
            if c.cfg.respect_retry_after != 0 && ex.meta[13] >= 0 {
                delay = ex.meta[13]
                http_record_metric(c.factory, 15)
            } else {
                delay = http_compute_retry_delay_ms(
                    c.cfg.retry_backoff_mode,
                    c.cfg.retry_jitter_mode,
                    c.cfg.retry_base_ms,
                    c.cfg.retry_max_delay_ms,
                    attempt_idx,
                    ex.meta[18],
                    clock_ns()
                )
            }
            ex.meta[18] = delay
            mut sl = delay
            if rem_ms < sl { sl = rem_ms }
            let sl_cr = http_sleep_cts(sl, ct, cts)
            if sl_cr != 0 {
                http_record_metric(c.factory, 14)
                ex.meta[1] = http_err_cancelled()
                ex.meta[19] = sl_cr
                ex.meta[7] = attempts
                ex.meta[8] = clock_ns() - t_start
                return http_err_cancelled()
            }
            attempt_idx += 1
        }
    }
    return 0
}

fn http_client_send_core(
    c: HttpClient,
    method: int,
    path: str,
    content_type: str,
    body: u8_buf,
    mut ex: HttpExchange,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    http_exchange_reset(ex)
    let pre_cr = http_cts_cancel_reason_with_native(cts, ct)
    if pre_cr != 0 {
        http_record_metric(c.factory, 14)
        ex.meta[1] = http_err_cancelled()
        ex.meta[19] = pre_cr
        return http_err_cancelled()
    }

    mut gate_held = 0
    let ac_cfg = c.cfg.aimd
    let rb_cfg = c.cfg.retry_budget
    let need_gate = c.cfg.rate_limit_rps > 0 || c.cfg.bulkhead_max_concurrent > 0 || ac_cfg.enabled != 0 || rb_cfg.ratio_pct > 0
    if need_gate {
        let rl_deadline = clock_ns() + c.cfg.rate_limit_wait_ms * 1000000
        while 1 {
            let cr = http_cts_cancel_reason_with_native(cts, ct)
            if cr != 0 {
                http_record_metric(c.factory, 14)
                ex.meta[1] = http_err_cancelled()
                ex.meta[19] = cr
                return http_err_cancelled()
            }
            let rnow = clock_ns()
            let gate = c.factory.pool.lock(st => http_resilience_enter_locked(st, c, rnow))
            if gate == 0 {
                if c.cfg.bulkhead_max_concurrent > 0 || ac_cfg.enabled != 0 { gate_held = 1 }
                break
            }
            if gate == http_err_bulkhead() {
                ex.meta[1] = http_err_bulkhead()
                return http_err_bulkhead()
            }
            if c.cfg.rate_limit_wait_ms <= 0 || rnow >= rl_deadline {
                http_record_metric(c.factory, 12)
                ex.meta[1] = http_err_rate_limited()
                return http_err_rate_limited()
            }
            let sl_cr = http_sleep_cts(5, ct, cts)
            if sl_cr != 0 {
                http_record_metric(c.factory, 14)
                ex.meta[1] = http_err_cancelled()
                ex.meta[19] = sl_cr
                return http_err_cancelled()
            }
        }
    }

    let rc = http_client_send_inner(c, method, path, content_type, body, ex, ct, cts)
    if gate_held != 0 {
        mut info = ex.exec_tmp
        info[0] = rc
        info[1] = ex.meta[0]
        info[2] = ex.meta[8]
        c.factory.pool.lock(st => http_resilience_finish_locked(st, c, info))
    }
    return rc
}

// --- HttpToken (`*_tok`) API with instant io_shutdown, link2, causes & budgets ---

pub fn http_client_send_tok(
    c: HttpClient,
    method: int,
    path: str,
    content_type: str,
    body: u8_buf,
    body_len: int,
    mut ex: HttpExchange,
    tok: HttpToken
) -> int {
    ex.meta[14] = 0
    ex.meta[15] = body_len
    mut no_ct = ex.no_ct
    return http_client_send_core(c, method, path, content_type, body, ex, no_ct, tok.cts)
}

pub fn http_client_get_tok(c: HttpClient, path: str, mut ex: HttpExchange, tok: HttpToken) -> int {
    ex.meta[14] = 0
    ex.meta[15] = 0
    mut no_ct = ex.no_ct
    return http_client_send_core(c, 1, path, "", ex.req_buf, ex, no_ct, tok.cts)
}

pub fn http_client_head_tok(c: HttpClient, path: str, mut ex: HttpExchange, tok: HttpToken) -> int {
    ex.meta[14] = 0
    ex.meta[15] = 0
    mut no_ct = ex.no_ct
    return http_client_send_core(c, 5, path, "", ex.req_buf, ex, no_ct, tok.cts)
}

pub fn http_client_delete_tok(c: HttpClient, path: str, mut ex: HttpExchange, tok: HttpToken) -> int {
    ex.meta[14] = 0
    ex.meta[15] = 0
    mut no_ct = ex.no_ct
    return http_client_send_core(c, 4, path, "", ex.req_buf, ex, no_ct, tok.cts)
}

pub fn http_client_post_bytes_tok(
    c: HttpClient,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange,
    tok: HttpToken
) -> int {
    ex.meta[14] = body_off
    ex.meta[15] = body_len
    mut no_ct = ex.no_ct
    return http_client_send_core(c, 2, path, content_type, body, ex, no_ct, tok.cts)
}

pub fn http_client_put_bytes_tok(
    c: HttpClient,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange,
    tok: HttpToken
) -> int {
    ex.meta[14] = body_off
    ex.meta[15] = body_len
    mut no_ct = ex.no_ct
    return http_client_send_core(c, 3, path, content_type, body, ex, no_ct, tok.cts)
}

// --- Native Rush CancelToken (`*_ct`) API ---

pub fn http_client_send_ct(
    c: HttpClient,
    method: int,
    path: str,
    content_type: str,
    body: u8_buf,
    body_len: int,
    mut ex: HttpExchange,
    mut ct: CancelToken
) -> int {
    ex.meta[14] = 0
    ex.meta[15] = body_len
    return http_client_send_core(c, method, path, content_type, body, ex, ct, ex.no_cts)
}

pub fn http_client_get_ct(c: HttpClient, path: str, mut ex: HttpExchange, mut ct: CancelToken) -> int {
    ex.meta[14] = 0
    ex.meta[15] = 0
    return http_client_send_core(c, 1, path, "", ex.req_buf, ex, ct, ex.no_cts)
}

pub fn http_client_head_ct(c: HttpClient, path: str, mut ex: HttpExchange, mut ct: CancelToken) -> int {
    ex.meta[14] = 0
    ex.meta[15] = 0
    return http_client_send_core(c, 5, path, "", ex.req_buf, ex, ct, ex.no_cts)
}

pub fn http_client_delete_ct(c: HttpClient, path: str, mut ex: HttpExchange, mut ct: CancelToken) -> int {
    ex.meta[14] = 0
    ex.meta[15] = 0
    return http_client_send_core(c, 4, path, "", ex.req_buf, ex, ct, ex.no_cts)
}

pub fn http_client_post_bytes_ct(
    c: HttpClient,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange,
    mut ct: CancelToken
) -> int {
    ex.meta[14] = body_off
    ex.meta[15] = body_len
    return http_client_send_core(c, 2, path, content_type, body, ex, ct, ex.no_cts)
}

pub fn http_client_put_bytes_ct(
    c: HttpClient,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange,
    mut ct: CancelToken
) -> int {
    ex.meta[14] = body_off
    ex.meta[15] = body_len
    return http_client_send_core(c, 3, path, content_type, body, ex, ct, ex.no_cts)
}

pub fn http_client_send(
    c: HttpClient,
    method: int,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange
) -> int {
    ex.meta[14] = body_off
    ex.meta[15] = body_len
    mut no_ct = ex.no_ct
    return http_client_send_core(c, method, path, content_type, body, ex, no_ct, ex.no_cts)
}

pub fn http_client_get(c: HttpClient, path: str, mut ex: HttpExchange) -> int {
    return http_client_send(c, 1, path, "", ex.req_buf, 0, 0, ex)
}

pub fn http_client_head(c: HttpClient, path: str, mut ex: HttpExchange) -> int {
    return http_client_send(c, 5, path, "", ex.req_buf, 0, 0, ex)
}

pub fn http_client_delete(c: HttpClient, path: str, mut ex: HttpExchange) -> int {
    return http_client_send(c, 4, path, "", ex.req_buf, 0, 0, ex)
}

pub fn http_client_post_bytes(
    c: HttpClient,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange
) -> int {
    return http_client_send(c, 2, path, content_type, body, body_off, body_len, ex)
}

pub fn http_client_put_bytes(
    c: HttpClient,
    path: str,
    content_type: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange
) -> int {
    return http_client_send(c, 3, path, content_type, body, body_off, body_len, ex)
}

// ---------------------------------------------------------------------------
// 7. Polly Hedging & Fallback Strategies
// ---------------------------------------------------------------------------

struct HttpHedgeRunner {
    m_ex1: Mutex<HttpExchange>,
    m_ex2: Mutex<HttpExchange>
}

struct HttpHedgeArg {
    path: str,
    worker_id: int,
    m_ex: Mutex<HttpExchange>,
    tok: HttpToken
}

pub fn http_hedge_runner_new(req_cap: int, resp_cap: int, max_hdrs: int) -> HttpHedgeRunner {
    return HttpHedgeRunner {
        m_ex1: mutex(http_exchange_new(req_cap, resp_cap, max_hdrs)),
        m_ex2: mutex(http_exchange_new(req_cap, resp_cap, max_hdrs))
    }
}

fn http_exchange_copy_req_hdrs(src: HttpExchange, mut dst: HttpExchange) -> int {
    let chlen = src.meta[5]
    dst.meta[5] = chlen
    if chlen > 0 && chlen <= dst.custom_hdr_cap {
        buf_copy(dst.custom_hdrs, 0, src.custom_hdrs, 0, chlen)
    }
    return 0
}

fn http_exchange_copy_resp(src: HttpExchange, mut dst: HttpExchange) -> int {
    mut bytes_end = src.meta[2] + src.meta[3]
    if bytes_end > dst.resp_cap { bytes_end = dst.resp_cap }
    if bytes_end > 0 {
        buf_copy(dst.resp_buf, 0, src.resp_buf, 0, bytes_end)
    }
    mut hc = src.meta[4]
    if hc > dst.max_hdrs { hc = dst.max_hdrs }
    mut i = 0
    while i < hc {
        dst.hdr_noff[i] = src.hdr_noff[i]
        dst.hdr_nlen[i] = src.hdr_nlen[i]
        dst.hdr_voff[i] = src.hdr_voff[i]
        dst.hdr_vlen[i] = src.hdr_vlen[i]
        i += 1
    }
    buf_copy(dst.meta, 0, src.meta, 0, 20)
    dst.meta[4] = hc
    return 0
}

fn http_hedge_worker_tok(c: HttpClient, arg: HttpHedgeArg, ch) -> int {
    let rc = arg.m_ex.lock(ex => http_client_get_tok(c, arg.path, ex, arg.tok))
    let st = arg.m_ex.lock(ex => ex.meta[0])
    if rc == 0 && st < 500 {
        ch.send(arg.worker_id)
    } else {
        ch.send(10 + arg.worker_id)
    }
    return rc
}

pub fn http_client_get_hedged_tok(
    c: HttpClient,
    path: str,
    runner: HttpHedgeRunner,
    mut ex_out: HttpExchange,
    mut tok: HttpToken
) -> int {
    let r0 = http_tok_reason(tok)
    if r0 != 0 {
        http_record_metric(c.factory, 14)
        ex_out.meta[1] = http_err_cancelled()
        ex_out.meta[19] = r0
        return http_err_cancelled()
    }
    runner.m_ex1.lock(s => http_exchange_copy_req_hdrs(ex_out, s))
    let ch = chan(4)

    mut p_cts = tok.cts
    mut cts1 = http_cts_new()
    http_cts_link(cts1, p_cts)
    mut tok1 = http_cts_token(cts1)
    mut m1 = runner.m_ex1
    let arg1 = HttpHedgeArg { path: path, worker_id: 1, m_ex: m1, tok: tok1 }
    let t1 = spawn http_hedge_worker_tok(c, arg1, ch)

    mut wait_delay = c.cfg.hedge_delay_ms
    if wait_delay < 0 { wait_delay = 0 }
    let wait_deadline = clock_ns() + wait_delay * 1000000
    mut first = -2
    mut spins = 0
    while 1 {
        let cr = http_tok_reason(tok)
        if cr != 0 {
            http_cts_cancel(cts1)
            let _r1 = await t1
            http_record_metric(c.factory, 14)
            ex_out.meta[1] = http_err_cancelled()
            ex_out.meta[19] = cr
            ch.close()
            return http_err_cancelled()
        }
        let v = ch.try_recv()
        if v != -1 {
            first = v
            break
        }
        if clock_ns() >= wait_deadline { break }
        spins = http_idle_step(spins)
    }

    if first == 1 {
        let rc1 = await t1
        runner.m_ex1.lock(s => http_exchange_copy_resp(s, ex_out))
        ex_out.meta[16] = 0
        ch.close()
        return rc1
    }

    // Launch hedged second attempt with instant io_shutdown cancellation of slower branch
    mut pending = 1
    if first == 11 { pending = 0 }
    http_record_metric(c.factory, 17)
    runner.m_ex2.lock(s => http_exchange_copy_req_hdrs(ex_out, s))
    mut cts2 = http_cts_new()
    http_cts_link(cts2, p_cts)
    mut tok2 = http_cts_token(cts2)
    mut m2 = runner.m_ex2
    let arg2 = HttpHedgeArg { path: path, worker_id: 2, m_ex: m2, tok: tok2 }
    let t2 = spawn http_hedge_worker_tok(c, arg2, ch)
    pending += 1

    mut winner = 0
    spins = 0
    while pending > 0 && winner == 0 {
        let cr = http_tok_reason(tok)
        if cr != 0 {
            http_cts_cancel(cts1)
            http_cts_cancel(cts2)
            let _a1 = await t1
            let _a2 = await t2
            http_record_metric(c.factory, 14)
            ex_out.meta[1] = http_err_cancelled()
            ex_out.meta[19] = cr
            ch.close()
            return http_err_cancelled()
        }
        let msg = ch.try_recv()
        if msg == -1 {
            spins = http_idle_step(spins)
        } else if msg == 1 {
            winner = 1
            http_cts_cancel(cts2)
        } else if msg == 2 {
            winner = 2
            http_cts_cancel(cts1)
        } else {
            pending -= 1
        }
    }

    let rc1 = await t1
    let rc2 = await t2
    ch.close()

    if winner == 2 {
        runner.m_ex2.lock(s => http_exchange_copy_resp(s, ex_out))
        ex_out.meta[16] = 1
        http_record_metric(c.factory, 18)
        return rc2
    }
    if winner == 1 {
        runner.m_ex1.lock(s => http_exchange_copy_resp(s, ex_out))
        ex_out.meta[16] = 0
        return rc1
    }

    runner.m_ex2.lock(s => http_exchange_copy_resp(s, ex_out))
    ex_out.meta[16] = 0
    return rc2
}

pub fn http_client_get_hedged_ct(
    c: HttpClient,
    path: str,
    runner: HttpHedgeRunner,
    mut ex_out: HttpExchange,
    mut ct: CancelToken
) -> int {
    mut bridge = http_cts_new()
    http_cts_link_native(bridge, ct)
    mut tok = http_cts_token(bridge)
    return http_client_get_hedged_tok(c, path, runner, ex_out, tok)
}

pub fn http_client_get_with_fallback_tok(
    primary: HttpClient,
    fallback: HttpClient,
    path: str,
    mut ex: HttpExchange,
    tok: HttpToken
) -> int {
    let rc1 = http_client_get_tok(primary, path, ex, tok)
    if rc1 == 0 && http_resp_status(ex) < 500 {
        ex.meta[17] = 0
        return 0
    }
    let cr = http_tok_reason(tok)
    if rc1 == http_err_cancelled() || cr != 0 {
        ex.meta[1] = http_err_cancelled()
        if ex.meta[19] == 0 && cr != 0 { ex.meta[19] = cr }
        return http_err_cancelled()
    }
    http_record_metric(primary.factory, 19)
    let rc2 = http_client_get_tok(fallback, path, ex, tok)
    if rc2 == 0 { ex.meta[17] = 1 }
    return rc2
}

pub fn http_client_get_with_fallback_ct(
    primary: HttpClient,
    fallback: HttpClient,
    path: str,
    mut ex: HttpExchange,
    mut ct: CancelToken
) -> int {
    let rc1 = http_client_get_ct(primary, path, ex, ct)
    if rc1 == 0 && http_resp_status(ex) < 500 {
        ex.meta[17] = 0
        return 0
    }
    if rc1 == http_err_cancelled() || ct.cancel_check() {
        ex.meta[1] = http_err_cancelled()
        return http_err_cancelled()
    }
    http_record_metric(primary.factory, 19)
    let rc2 = http_client_get_ct(fallback, path, ex, ct)
    if rc2 == 0 { ex.meta[17] = 1 }
    return rc2
}

