// ---------------------------------------------------------------------------
// 15. `HttpStream` — Zero-Alloc Streaming Response Reader (CL + Chunked + Keep-Alive)
// ---------------------------------------------------------------------------
//
// `st` i64_buf(16):
//   [0]=fd, [1]=tls, [2]=created_ns, [3]=open(1/0),
//   [4]=mode (0=empty, 1=content-length, 2=chunked, 3=eof),
//   [5]=remaining, [6]=buf_pos, [7]=buf_end, [8]=eof(1/0),
//   [9]=close_conn(1/0), [10]=err, [11]=chunk_state (0=size, 1=data, 2=crlf, 3=done),
//   [12]=total_read, [13]=deadline_ns

struct HttpStream {
    client: HttpClient,
    ex: HttpExchange,
    cts: HttpCts,
    st: i64_buf
}

fn http_stream_err_ret(mut c: HttpClient, mut ex: HttpExchange, err: int) -> HttpStream {
    mut st = i64_buf(16)
    st[0] = -1
    st[3] = 0
    st[8] = 1
    st[10] = err
    ex.meta[1] = err
    mut e_cts = ex.no_cts
    return HttpStream { client: c, ex: ex, cts: e_cts, st: st }
}

fn http_wire_read_into_ct(
    fd: int,
    tls: int,
    mut dst: u8_buf,
    off: int,
    cap: int,
    deadline_ns: int,
    cts: HttpCts
) -> int {
    while 1 {
        let cr = http_cts_reason_depth(cts, 0)
        if cr != 0 { return http_err_cancelled() }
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
            nr = io_tls_net(tls, 1, dst, off, cap, sl)
        } else {
            nr = io_net_read(fd, dst, off, cap, sl)
        }
        if nr > 0 {
            let br = http_cts_charge_bytes_depth(cts, nr, 0)
            if br != 0 { return http_err_cancelled() }
            return nr
        }
        if nr != -60 {
            let cr2 = http_cts_reason_depth(cts, 0)
            if cr2 != 0 { return http_err_cancelled() }
            return nr
        }
    }
    return http_err_read()
}

fn http_stream_open_core(
    mut c: HttpClient,
    method: int,
    path: str,
    body: u8_buf,
    packed_ob: int,
    mut ex: HttpExchange,
    cts: HttpCts,
    mut st: i64_buf
) -> int {
    let body_off = packed_ob >> 24
    let body_len = packed_ob & 16777215
    http_exchange_reset(ex)
    ex.meta[14] = body_off
    ex.meta[15] = body_len
    st[0] = -1
    st[1] = 0
    st[3] = 0
    st[8] = 1
    st[12] = 0
    let req_len = http_build_request(c, method, path, "", body, body_off, body_len, ex)
    if req_len < 0 { st[10] = req_len; ex.meta[1] = req_len; return req_len }

    let t_start = clock_ns()
    let total_deadline = t_start + c.cfg.total_timeout_ms * 1000000
    ex.meta[20] = total_deadline

    let enter_rc = c.factory.pool.lock(pst => http_resilience_enter_locked(pst, c, t_start))
    if enter_rc != 0 { st[10] = enter_rc; ex.meta[1] = enter_rc; return enter_rc }

    mut lease_out = ex.lease_tmp
    mut lease_rc = -1
    let wait_dl = t_start + c.cfg.connect_timeout_ms * 1000000
    mut first_count = 1
    while 1 {
        let cr0 = http_cts_reason_depth(cts, 0)
        if cr0 != 0 {
            mut fin = i64_buf(4); fin[0] = http_err_cancelled()
            c.factory.pool.lock(pst => http_resilience_finish_locked(pst, c, fin))
            st[10] = http_err_cancelled()
            ex.meta[1] = http_err_cancelled()
            ex.meta[19] = cr0
            return http_err_cancelled()
        }
        let lnow = clock_ns()
        lease_rc = c.factory.pool.lock(pst => http_pool_lease_step_locked(pst, c, lnow, first_count, lease_out))
        first_count = 0
        if lease_rc == 2 {
            http_close_conn(ex.lease_tmp[0], ex.lease_tmp[1])
        } else if lease_rc == -1 {
            let dnow = clock_ns()
            if dnow >= wait_dl || dnow >= total_deadline {
                mut fin = i64_buf(4); fin[0] = http_err_pool_busy()
                c.factory.pool.lock(pst => http_resilience_finish_locked(pst, c, fin))
                st[10] = http_err_pool_busy()
                ex.meta[1] = http_err_pool_busy()
                return http_err_pool_busy()
            }
            io_sleep(1)
        } else {
            break
        }
    }

    if lease_rc == -2 {
        mut fin = i64_buf(4); fin[0] = http_err_circuit_open()
        c.factory.pool.lock(pst => http_resilience_finish_locked(pst, c, fin))
        st[10] = http_err_circuit_open()
        ex.meta[1] = http_err_circuit_open()
        return http_err_circuit_open()
    }

    mut fd = ex.lease_tmp[0]
    mut tls = ex.lease_tmp[1]
    let created_ns = ex.lease_tmp[2]
    if lease_rc == 1 { ex.meta[6] = 1 } else { ex.meta[6] = 0 }

    mut err = 0
    if fd < 0 {
        let cmo = http_rem_timeout_ms(total_deadline, c.cfg.connect_timeout_ms)
        if cmo <= 0 {
            err = http_err_timeout()
        } else {
            fd = http_dial_origin_or_proxy(c, cmo)
            if fd < 0 {
                err = http_err_dial()
            } else {
                let ar = http_cts_attach_fd_depth(cts, fd, 0)
                if ar != 0 {
                    err = http_err_cancelled()
                } else if c.cfg.is_tls != 0 {
                    if c.factory.tls_ctx <= 0 { err = http_err_tls() }
                    else {
                        tls = io_tls_start(c.factory.tls_ctx, fd, c.cfg.host)
                        if tls <= 0 { err = http_err_tls() }
                        else {
                            let hmo = http_rem_timeout_ms(total_deadline, c.cfg.connect_timeout_ms)
                            if io_tls_net(tls, 0, ex.req_buf, 0, 0, hmo) != 1 { err = http_err_tls() }
                            else if http_verify_tls_pin(tls, c.factory.pin_sha256) == 0 { err = http_err_tls() }
                        }
                    }
                }
            }
        }
    } else {
        if http_cts_attach_fd_depth(cts, fd, 0) != 0 { err = http_err_cancelled() }
    }

    mut no_ct = ex.no_ct
    if err == 0 {
        let wn = http_wire_write_ex_ct(fd, tls, ex, req_len, no_ct, cts)
        if wn < 0 { err = http_err_write() }
        if wn == http_err_cancelled() || wn == http_err_timeout() { err = wn }
    }

    mut total = 0
    mut hdr_end = -1
    if err == 0 {
        while 1 {
            if total >= ex.resp_cap { err = http_err_cap(); break }
            let nr = http_wire_read_ex_ct(fd, tls, ex, total, ex.resp_cap - total, no_ct, cts)
            if nr == http_err_cancelled() || nr == http_err_timeout() { err = nr; break }
            if nr < 0 { err = http_err_read(); break }
            if nr == 0 { err = http_err_proto(); break }
            mut sf = total - 3
            if sf < 0 { sf = 0 }
            total += nr
            hdr_end = http_find_crlfcrlf(ex.resp_buf, sf, total)
            if hdr_end >= 0 { break }
        }
    }
    if err == 0 {
        if http_parse_response_headers(ex, hdr_end) != 0 { err = http_err_proto() }
    }

    if err != 0 {
        if fd >= 0 { http_cts_detach_fd_depth(cts, fd, 0) }
        mut rel_out = ex.rel_tmp
        rel_out[0] = fd
        rel_out[1] = tls
        rel_out[2] = created_ns
        rel_out[3] = clock_ns()
        rel_out[4] = 0
        rel_out[5] = 1
        c.factory.pool.lock(pst => http_pool_release_locked(pst, c, rel_out))
        if rel_out[0] >= 0 || rel_out[1] > 0 {
            http_close_conn(rel_out[0], rel_out[1])
        }
        mut fin = i64_buf(4); fin[0] = err
        c.factory.pool.lock(pst => http_resilience_finish_locked(pst, c, fin))
        st[10] = err
        ex.meta[1] = err
        return err
    }

    let status = ex.meta[0]
    let body_start = hdr_end + 4
    let cl = ex.meta[11]
    let chunked = ex.meta[12]
    let no_body = method == 5 || status == 204 || status == 304 || (status >= 100 && status < 200)

    mut mode = 3
    mut rem = 0
    mut eof = 0
    if no_body {
        mode = 0
        eof = 1
    } else if chunked != 0 {
        mode = 2
    } else if cl >= 0 {
        mode = 1
        rem = cl
        if rem == 0 { eof = 1 }
    }

    st[0] = fd
    st[1] = tls
    st[2] = created_ns
    st[3] = 1
    st[4] = mode
    st[5] = rem
    st[6] = body_start
    st[7] = total
    st[8] = eof
    st[9] = ex.meta[9]
    st[10] = 0
    st[11] = 0
    st[12] = 0
    st[13] = total_deadline
    return 0
}

pub fn http_stream_open_send_tok(
    mut c: HttpClient,
    method: int,
    path: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    mut ex: HttpExchange,
    mut tok: HttpToken
) -> HttpStream {
    mut cts = tok.cts
    mut st = i64_buf(16)
    let packed = (body_off << 24) + (body_len & 16777215)
    let rc = http_stream_open_core(c, method, path, body, packed, ex, cts, st)
    if rc != 0 {
        return http_stream_err_ret(c, ex, rc)
    }
    return HttpStream { client: c, ex: ex, cts: cts, st: st }
}

pub fn http_stream_open_get_tok(mut c: HttpClient, path: str, mut ex: HttpExchange, mut tok: HttpToken) -> HttpStream {
    return http_stream_open_send_tok(c, 1, path, ex.req_buf, 0, 0, ex, tok)
}

pub fn http_stream_open_get(mut c: HttpClient, path: str, mut ex: HttpExchange) -> HttpStream {
    mut nc = ex.no_cts
    mut tok = HttpToken { cts: nc }
    return http_stream_open_send_tok(c, 1, path, ex.req_buf, 0, 0, ex, tok)
}

fn http_stream_compact_core(mut ex: HttpExchange, mut st: i64_buf) -> int {
    let pos = st[6]
    let end = st[7]
    let avail = end - pos
    if pos > 0 {
        if avail > 0 {
            buf_copy(ex.resp_buf, 0, ex.resp_buf, pos, avail)
        }
        st[6] = 0
        st[7] = avail
    }
    return 0
}

fn http_stream_fill_core(mut ex: HttpExchange, cts: HttpCts, mut st: i64_buf) -> int {
    http_stream_compact_core(ex, st)
    let end = st[7]
    if end >= ex.resp_cap {
        st[10] = http_err_cap()
        return http_err_cap()
    }
    let nr = http_wire_read_into_ct(st[0], st[1], ex.resp_buf, end, ex.resp_cap - end, st[13], cts)
    if nr > 0 {
        st[7] = end + nr
    } else if nr < 0 {
        st[10] = nr
    }
    return nr
}

fn http_stream_read_core(
    mut ex: HttpExchange,
    cts: HttpCts,
    mut st: i64_buf,
    mut dst: u8_buf,
    off: int,
    max_len: int
) -> int {
    if st[3] == 0 { return http_err_proto() }
    if st[10] != 0 { return st[10] }
    if st[8] != 0 { return 0 }
    if max_len <= 0 { return 0 }

    let mode = st[4]
    if mode == 0 {
        st[8] = 1
        return 0
    }

    mut written = 0
    if mode == 1 {
        while written < max_len && st[5] > 0 {
            let avail = st[7] - st[6]
            if avail > 0 {
                mut take = max_len - written
                if take > avail { take = avail }
                if take > st[5] { take = st[5] }
                buf_copy(dst, off + written, ex.resp_buf, st[6], take)
                st[6] = st[6] + take
                st[5] = st[5] - take
                st[12] = st[12] + take
                written += take
                if st[5] == 0 { st[8] = 1; break }
            } else {
                mut want = max_len - written
                if want > st[5] { want = st[5] }
                let nr = http_wire_read_into_ct(st[0], st[1], dst, off + written, want, st[13], cts)
                if nr == http_err_cancelled() || nr == http_err_timeout() { st[10] = nr; return nr }
                if nr < 0 { st[10] = http_err_read(); return http_err_read() }
                if nr == 0 { st[10] = http_err_proto(); return http_err_proto() }
                st[5] = st[5] - nr
                st[12] = st[12] + nr
                written += nr
                if st[5] == 0 { st[8] = 1 }
                break
            }
        }
        return written
    }

    if mode == 3 {
        let avail = st[7] - st[6]
        if avail > 0 {
            mut take = max_len
            if take > avail { take = avail }
            buf_copy(dst, off, ex.resp_buf, st[6], take)
            st[6] = st[6] + take
            st[12] = st[12] + take
            return take
        }
        let nr = http_wire_read_into_ct(st[0], st[1], dst, off, max_len, st[13], cts)
        if nr == http_err_cancelled() || nr == http_err_timeout() { st[10] = nr; return nr }
        if nr < 0 { st[10] = http_err_read(); return http_err_read() }
        if nr == 0 { st[8] = 1; st[9] = 1; return 0 }
        st[12] = st[12] + nr
        return nr
    }

    while written < max_len && st[8] == 0 {
        let cst = st[11]
        if cst == 0 {
            mut eol = http_find_crlf(ex.resp_buf, st[6], st[7])
            while eol < 0 {
                let nr = http_stream_fill_core(ex, cts, st)
                if nr <= 0 {
                    if nr == 0 { st[10] = http_err_proto() }
                    if written > 0 { return written }
                    if st[10] != 0 { return st[10] }
                    return http_err_proto()
                }
                eol = http_find_crlf(ex.resp_buf, st[6], st[7])
            }
            let csz = http_parse_hex_line(ex.resp_buf, st[6], eol - st[6])
            if csz < 0 { st[10] = http_err_proto(); return http_err_proto() }
            st[6] = eol + 2
            if csz == 0 {
                while 1 {
                    mut teol = http_find_crlf(ex.resp_buf, st[6], st[7])
                    while teol < 0 {
                        let nr = http_stream_fill_core(ex, cts, st)
                        if nr <= 0 {
                            if st[10] == 0 { st[10] = http_err_proto() }
                            if written > 0 { return written }
                            return st[10]
                        }
                        teol = http_find_crlf(ex.resp_buf, st[6], st[7])
                    }
                    let line_len = teol - st[6]
                    st[6] = teol + 2
                    if line_len == 0 { break }
                }
                st[11] = 3
                st[8] = 1
                break
            }
            st[5] = csz
            st[11] = 1
        } else if cst == 1 {
            let avail = st[7] - st[6]
            if avail > 0 {
                mut take = max_len - written
                if take > avail { take = avail }
                if take > st[5] { take = st[5] }
                buf_copy(dst, off + written, ex.resp_buf, st[6], take)
                st[6] = st[6] + take
                st[5] = st[5] - take
                st[12] = st[12] + take
                written += take
                if st[5] == 0 { st[11] = 2 }
            } else {
                let nr = http_stream_fill_core(ex, cts, st)
                if nr <= 0 {
                    if nr == 0 { st[10] = http_err_proto() }
                    if written > 0 { return written }
                    if st[10] != 0 { return st[10] }
                    return http_err_proto()
                }
            }
        } else if cst == 2 {
            while st[7] - st[6] < 2 {
                let nr = http_stream_fill_core(ex, cts, st)
                if nr <= 0 {
                    if nr == 0 { st[10] = http_err_proto() }
                    if written > 0 { return written }
                    if st[10] != 0 { return st[10] }
                    return http_err_proto()
                }
            }
            let pos = st[6]
            if ex.resp_buf[pos] != 13 || ex.resp_buf[pos + 1] != 10 {
                st[10] = http_err_proto()
                if written > 0 { return written }
                return http_err_proto()
            }
            st[6] = pos + 2
            st[11] = 0
        } else {
            st[8] = 1
        }
    }
    return written
}

fn http_stream_close_core(
    mut c: HttpClient,
    mut ex: HttpExchange,
    cts: HttpCts,
    mut st: i64_buf
) -> int {
    if st[3] == 0 { return 0 }
    st[3] = 0
    let fd = st[0]
    let tls = st[1]
    if fd >= 0 {
        http_cts_detach_fd_depth(cts, fd, 0)
    }
    let keep = st[8] != 0 && st[9] == 0 && st[10] == 0
    mut keep_i = 0
    if keep { keep_i = 1 }
    mut cb_out = 0
    if st[10] == http_err_cancelled() { cb_out = 2 }
    else if st[10] != 0 || http_is_retryable_status(c, ex.meta[0]) != 0 { cb_out = 1 }

    mut rel_out = ex.rel_tmp
    rel_out[0] = fd
    rel_out[1] = tls
    rel_out[2] = st[2]
    rel_out[3] = clock_ns()
    rel_out[4] = keep_i
    rel_out[5] = cb_out
    c.factory.pool.lock(pst => http_pool_release_locked(pst, c, rel_out))
    if rel_out[0] >= 0 || rel_out[1] > 0 {
        http_close_conn(rel_out[0], rel_out[1])
    }
    mut fin = i64_buf(4)
    fin[0] = st[10]
    fin[1] = ex.meta[0]
    c.factory.pool.lock(pst => http_resilience_finish_locked(pst, c, fin))
    st[0] = -1
    st[1] = 0
    return 0
}

pub fn http_stream_read(mut s: HttpStream, mut dst: u8_buf, off: int, max_len: int) -> int {
    return http_stream_read_core(s.ex, s.cts, s.st, dst, off, max_len)
}

pub fn http_stream_close(mut s: HttpStream) -> int {
    return http_stream_close_core(s.client, s.ex, s.cts, s.st)
}

pub fn http_stream_is_open(s: HttpStream) -> int { return s.st[3] }
pub fn http_stream_status(s: HttpStream) -> int { return s.ex.meta[0] }
pub fn http_stream_err(s: HttpStream) -> int { return s.st[10] }
pub fn http_stream_total_read(s: HttpStream) -> int { return s.st[12] }

