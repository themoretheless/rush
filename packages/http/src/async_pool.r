// ---------------------------------------------------------------------------
// 16. `HttpAsyncPool` — Zero-Alloc M:N kqueue Worker Pool, `HttpExchange`-Slots & `batch_get`
// ---------------------------------------------------------------------------
//
// `HttpAsyncState.cfg` (i64_buf(4)):
//   [0]=max_slots, [1]=req_cap, [2]=resp_cap, [3]=max_hdrs
//
// `slot_meta` (max_slots * 24):
//   [0]=state(0=free,1=queued,2=running,3=done,4=awaited), [1]=method,
//   [2]=path_len, [3]=req_body_len, [4]=rc, [5]=status,
//   [6]=resp_body_off, [7]=resp_body_len, [8]=hdr_count, [9]=was_reused,
//   [10]=attempts, [11]=latency_ns, [12]=retry_after_ms, [13]=cancel_reason,
//   [14]=flags(bit0=use_batch_cts, bit1=fail_fast, bit2=use_ext_cts),
//   [15]=resp_total_bytes

struct HttpAsyncState {
    cfg: i64_buf,
    req_arena: u8_buf,
    resp_arena: u8_buf,
    hdr_spans: i64_buf,
    slot_meta: i64_buf,
    work_q: i64_buf,
    done_q: i64_buf,
    ext_cts: HttpCts,
    has_ext_cts: int,
    ci_scratch: u8_buf
}

struct HttpAsyncPool {
    client: HttpClient,
    max_slots: int,
    req_cap: int,
    resp_cap: int,
    max_hdrs: int,
    num_workers: int,
    state: Mutex<HttpAsyncState>,
    batch_cts: HttpCts,
    empty_buf: u8_buf,
    work_cnt: atomic_i64,
    done_cnt: atomic_i64,
    stop_flag: atomic_i64,
    workers_alive: atomic_i64,
    started_flag: atomic_i64
}

fn http_ring_push(mut q: i64_buf, val: int) -> int {
    let tail = q[1]
    let cap = q[2]
    q[3 + (tail % cap)] = val
    q[1] = tail + 1
    return 0
}

fn http_ring_pop(mut q: i64_buf) -> int {
    let head = q[0]
    let tail = q[1]
    if head >= tail { return -1 }
    let cap = q[2]
    let val = q[3 + (head % cap)]
    q[0] = head + 1
    if head + 1 == tail {
        q[0] = 0
        q[1] = 0
    }
    return val
}

fn http_ring_pop_target(mut q: i64_buf, target: int) -> int {
    let head = q[0]
    let tail = q[1]
    let cap = q[2]
    mut i = head
    while i < tail {
        if q[3 + (i % cap)] == target {
            mut j = i
            while j > head {
                q[3 + (j % cap)] = q[3 + ((j - 1) % cap)]
                j -= 1
            }
            q[0] = head + 1
            if head + 1 == tail {
                q[0] = 0
                q[1] = 0
            }
            return 1
        }
        i += 1
    }
    return 0
}

fn http_async_pop_work_locked(
    mut st: HttpAsyncState,
    mut w_body: u8_buf,
    mut w_info: i64_buf
) -> int {
    let sid = http_ring_pop(st.work_q)
    if sid < 0 { return -1 }
    let base = sid * 24
    st.slot_meta[base] = 2
    let req_cap = st.cfg[1]
    let plen = st.slot_meta[base + 2]
    let blen = st.slot_meta[base + 3]
    let flags = st.slot_meta[base + 14]
    w_info[0] = sid
    w_info[1] = st.slot_meta[base + 1]
    w_info[2] = plen
    w_info[3] = blen
    w_info[4] = flags & 1
    w_info[5] = (flags >> 1) & 1
    mut use_ext = (flags >> 2) & 1
    if st.has_ext_cts == 0 { use_ext = 0 }
    w_info[7] = use_ext
    if plen + blen > 0 {
        buf_copy(w_body, 0, st.req_arena, sid * req_cap, plen + blen)
    }
    return sid
}

fn http_async_finish_slot_locked(
    mut st: HttpAsyncState,
    w_ex: HttpExchange,
    w_info: i64_buf
) -> int {
    let sid = w_info[0]
    let base = sid * 24
    let rscap = st.cfg[2]
    let mh = st.cfg[3]
    let boff_src = w_ex.meta[2]
    let blen_src = w_ex.meta[3]

    mut tot = 0
    mut boff_save = 0
    mut blen_save = 0
    mut hc = 0
    if blen_src >= 0 && boff_src >= 0 {
        if boff_src + blen_src <= rscap {
            tot = boff_src + blen_src
            boff_save = boff_src
            blen_save = blen_src
            if tot > 0 {
                buf_copy(st.resp_arena, sid * rscap, w_ex.resp_buf, 0, tot)
            }
            hc = w_ex.meta[4]
            if hc > mh { hc = mh }
            mut h = 0
            while h < hc {
                let hs = (sid * mh + h) * 4
                st.hdr_spans[hs] = w_ex.hdr_noff[h]
                st.hdr_spans[hs + 1] = w_ex.hdr_nlen[h]
                st.hdr_spans[hs + 2] = w_ex.hdr_voff[h]
                st.hdr_spans[hs + 3] = w_ex.hdr_vlen[h]
                h += 1
            }
        } else if blen_src <= rscap {
            tot = blen_src
            boff_save = 0
            blen_save = blen_src
            if blen_src > 0 {
                buf_copy(st.resp_arena, sid * rscap, w_ex.resp_buf, boff_src, blen_src)
            }
        } else {
            tot = rscap
            boff_save = 0
            blen_save = rscap
            buf_copy(st.resp_arena, sid * rscap, w_ex.resp_buf, boff_src, rscap)
        }
    }

    st.slot_meta[base + 4] = w_info[6]
    st.slot_meta[base + 5] = w_ex.meta[0]
    st.slot_meta[base + 6] = boff_save
    st.slot_meta[base + 7] = blen_save
    st.slot_meta[base + 8] = hc
    st.slot_meta[base + 9] = w_ex.meta[6]
    st.slot_meta[base + 10] = w_ex.meta[7]
    st.slot_meta[base + 11] = w_ex.meta[8]
    st.slot_meta[base + 12] = w_ex.meta[13]
    st.slot_meta[base + 13] = w_ex.meta[19]
    st.slot_meta[base + 15] = tot
    st.slot_meta[base] = 3
    http_ring_push(st.done_q, sid)
    return 0
}

fn http_cts_link_p2(mut child: HttpCts, mut p2: HttpCts) -> int {
    child.p2 = p2
    atomic_store(child.has_p2, 1)
    return 0
}

fn http_async_link_ext_locked(mut st: HttpAsyncState, mut w_cts: HttpCts) -> int {
    if st.has_ext_cts != 0 {
        return http_cts_link(w_cts, st.ext_cts)
    }
    return 0
}

fn http_async_worker(pool: HttpAsyncPool, wid: int) -> int {
    mut w_ex = http_exchange_new(pool.req_cap, pool.resp_cap, pool.max_hdrs)
    mut w_cts = http_cts_new()
    mut w_body = u8_buf(pool.req_cap)
    mut w_info = i64_buf(10)
    mut bcts = http_cts_wrap(pool.batch_cts, 0)

    while 1 {
        mut spins = 0
        while atomic_load(pool.work_cnt) == 0 && atomic_load(pool.stop_flag) == 0 {
            if spins < 8192 {
                io_sleep(0)
                spins += 1
            } else {
                io_sleep(1)
            }
        }
        if atomic_load(pool.stop_flag) != 0 { break }

        let sid = pool.state.lock(st => http_async_pop_work_locked(st, w_body, w_info))
        if sid < 0 {
            io_sleep(0)
        } else {
            let _dec = atomic_add(pool.work_cnt, -1)
            let method = w_info[1]
            let plen = w_info[2]
            let blen = w_info[3]
            let use_batch = w_info[4]
            let fail_fast = w_info[5]
            let use_ext = w_info[7]
            let path = str_from_u8(w_body, 0, plen)

            http_exchange_reset(w_ex)
            w_ex.meta[14] = plen
            w_ex.meta[15] = blen
            mut no_ct = w_ex.no_ct

            let _rst = http_cts_try_reset(w_cts)
            if use_ext != 0 {
                let _lc = pool.state.lock(st => http_async_link_ext_locked(st, w_cts))
            }
            if use_batch != 0 {
                let _lp2 = http_cts_link_p2(w_cts, bcts)
            }

            let rc = http_client_send_core(pool.client, method, path, "", w_body, w_ex, no_ct, w_cts)
            w_info[6] = rc
            if fail_fast != 0 && (rc != 0 || w_ex.meta[0] >= 500) {
                let _c = http_cts_cancel(bcts)
            }
            let _rst2 = http_cts_try_reset(w_cts)
            pool.state.lock(st => http_async_finish_slot_locked(st, w_ex, w_info))
            let _inc = atomic_add(pool.done_cnt, 1)
        }
    }
    let _prev = atomic_add(pool.workers_alive, -1)
    return wid & 0
}

pub fn http_async_pool_new(
    mut client: HttpClient,
    num_workers: int,
    max_slots: int,
    req_cap: int,
    resp_cap: int,
    max_hdrs: int
) -> HttpAsyncPool {
    mut nw = num_workers
    if nw <= 0 { nw = 1 }
    mut ms = max_slots
    if ms < nw { ms = nw }
    mut rq_cap = req_cap
    if rq_cap < 256 { rq_cap = 256 }
    mut rs_cap = resp_cap
    if rs_cap < 512 { rs_cap = 512 }
    mut mh = max_hdrs
    if mh < 8 { mh = 8 }

    mut cfg_b = i64_buf(4)
    cfg_b[0] = ms
    cfg_b[1] = rq_cap
    cfg_b[2] = rs_cap
    cfg_b[3] = mh

    let qcap = ms + 4
    mut wq = i64_buf(qcap + 4)
    wq[2] = qcap
    mut dq = i64_buf(qcap + 4)
    dq[2] = qcap
    mut st = HttpAsyncState {
        cfg: cfg_b,
        req_arena: u8_buf(ms * rq_cap),
        resp_arena: u8_buf(ms * rs_cap),
        hdr_spans: i64_buf(ms * mh * 4),
        slot_meta: i64_buf(ms * 24),
        work_q: wq,
        done_q: dq,
        ext_cts: http_cts_make_internal(0),
        has_ext_cts: 0,
        ci_scratch: u8_buf(256)
    }
    mut bcts = http_cts_new()

    return HttpAsyncPool {
        client: client,
        max_slots: ms,
        req_cap: rq_cap,
        resp_cap: rs_cap,
        max_hdrs: mh,
        num_workers: nw,
        state: mutex(st),
        batch_cts: bcts,
        empty_buf: u8_buf(1),
        work_cnt: atomic_i64(0),
        done_cnt: atomic_i64(0),
        stop_flag: atomic_i64(0),
        workers_alive: atomic_i64(0),
        started_flag: atomic_i64(0)
    }
}

fn http_async_ensure_workers(pool: HttpAsyncPool) -> int {
    if atomic_cas(pool.started_flag, 0, 1) == 1 {
        let _wset = atomic_add(pool.workers_alive, pool.num_workers)
        mut i = 0
        while i < pool.num_workers {
            let _w = spawn http_async_worker(pool, i)
            i += 1
        }
    }
    return 0
}

fn http_cts_wrap(c: HttpCts, depth: int) -> HttpCts {
    let h1 = depth < 4 && atomic_load(c.has_p1) != 0
    let h2 = depth < 4 && atomic_load(c.has_p2) != 0
    if h1 && h2 {
        mut w1 = http_cts_wrap(c.p1, depth + 1)
        mut w2 = http_cts_wrap(c.p2, depth + 1)
        return HttpCts {
            active_flag: c.active_flag, state: c.state, deadline_ns: c.deadline_ns,
            byte_budget: c.byte_budget, used_bytes: c.used_bytes,
            attempt_budget: c.attempt_budget, used_attempts: c.used_attempts,
            fd_mu: c.fd_mu, has_p1: c.has_p1, has_p2: c.has_p2,
            has_native: atomic_i64(0), native_ct: cancel_token(0), p1: w1, p2: w2
        }
    }
    if h1 {
        mut w1 = http_cts_wrap(c.p1, depth + 1)
        return HttpCts {
            active_flag: c.active_flag, state: c.state, deadline_ns: c.deadline_ns,
            byte_budget: c.byte_budget, used_bytes: c.used_bytes,
            attempt_budget: c.attempt_budget, used_attempts: c.used_attempts,
            fd_mu: c.fd_mu, has_p1: c.has_p1, has_p2: c.has_p2,
            has_native: atomic_i64(0), native_ct: cancel_token(0), p1: w1
        }
    }
    if h2 {
        mut w2 = http_cts_wrap(c.p2, depth + 1)
        return HttpCts {
            active_flag: c.active_flag, state: c.state, deadline_ns: c.deadline_ns,
            byte_budget: c.byte_budget, used_bytes: c.used_bytes,
            attempt_budget: c.attempt_budget, used_attempts: c.used_attempts,
            fd_mu: c.fd_mu, has_p1: c.has_p1, has_p2: c.has_p2,
            has_native: atomic_i64(0), native_ct: cancel_token(0), p2: w2
        }
    }
    return HttpCts {
        active_flag: c.active_flag, state: c.state, deadline_ns: c.deadline_ns,
        byte_budget: c.byte_budget, used_bytes: c.used_bytes,
        attempt_budget: c.attempt_budget, used_attempts: c.used_attempts,
        fd_mu: c.fd_mu, has_p1: c.has_p1, has_p2: c.has_p2,
        has_native: atomic_i64(0), native_ct: cancel_token(0)
    }
}

fn http_async_set_cts_locked(mut st: HttpAsyncState, mut c: HttpCts, act: int) -> int {
    st.has_ext_cts = act
    st.ext_cts = c
    return 0
}

pub fn http_async_set_cts(pool: HttpAsyncPool, cts: HttpCts) -> int {
    let act = atomic_load(cts.active_flag)
    mut wc = http_cts_wrap(cts, 0)
    return pool.state.lock(st => http_async_set_cts_locked(st, wc, act))
}

pub fn http_async_clear_cts(pool: HttpAsyncPool) -> int {
    return pool.state.lock(st => {
        st.has_ext_cts = 0
        0
    })
}

pub fn http_async_cancel_all(pool: HttpAsyncPool) -> int {
    return http_cts_cancel(pool.batch_cts)
}

fn http_async_init_slot_locked(
    mut st: HttpAsyncState,
    sid: int,
    method: int,
    plen: int,
    blen: int,
    flags: int
) -> int {
    let base = sid * 24
    st.slot_meta[base] = 1
    st.slot_meta[base + 1] = method
    st.slot_meta[base + 2] = plen
    st.slot_meta[base + 3] = blen
    st.slot_meta[base + 4] = 0
    st.slot_meta[base + 5] = 0
    st.slot_meta[base + 6] = 0
    st.slot_meta[base + 7] = 0
    st.slot_meta[base + 8] = 0
    st.slot_meta[base + 9] = 0
    st.slot_meta[base + 10] = 0
    st.slot_meta[base + 11] = 0
    st.slot_meta[base + 12] = -1
    st.slot_meta[base + 13] = 0
    st.slot_meta[base + 14] = flags
    st.slot_meta[base + 15] = 0
    return 0
}

fn http_async_find_free_slot_locked(st: HttpAsyncState) -> int {
    let max_slots = st.cfg[0]
    mut sid = -1
    mut i = 0
    while i < max_slots {
        if st.slot_meta[i * 24] == 0 {
            sid = i
            break
        }
        i += 1
    }
    return sid
}

fn http_async_submit_locked(
    mut st: HttpAsyncState,
    path: str,
    body: u8_buf,
    packed: int,
    blen: int
) -> int {
    let sid = http_async_find_free_slot_locked(st)
    if sid < 0 { return -109 }
    let plen = len(path)
    let method = packed & 255
    let flags = (packed >> 8) & 255
    let boff = packed >> 16
    let req_cap = st.cfg[1]
    http_async_init_slot_locked(st, sid, method, plen, blen, flags)
    let roff = sid * req_cap
    if plen > 0 { let _w = u8_write_str(st.req_arena, roff, path) }
    if blen > 0 { buf_copy(st.req_arena, roff + plen, body, boff, blen) }
    http_ring_push(st.work_q, sid)
    return sid
}

fn http_async_submit_bytes_locked(
    mut st: HttpAsyncState,
    paths_buf: u8_buf,
    poff: int,
    plen: int,
    packed_fo: int
) -> int {
    let req_cap = st.cfg[1]
    if plen > req_cap { return -106 }
    let sid = http_async_find_free_slot_locked(st)
    if sid < 0 { return -109 }
    let flags = packed_fo & 255
    let orig_idx = packed_fo >> 8
    http_async_init_slot_locked(st, sid, 1, plen, 0, flags)
    st.slot_meta[sid * 24 + 16] = orig_idx
    if plen > 0 {
        buf_copy(st.req_arena, sid * req_cap, paths_buf, poff, plen)
    }
    http_ring_push(st.work_q, sid)
    return sid
}

fn http_async_submit_core(
    pool: HttpAsyncPool,
    method: int,
    path: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    flags: int
) -> int {
    if atomic_load(pool.stop_flag) != 0 { return -110 }
    if len(path) + body_len > pool.req_cap { return -106 }
    let _ew = http_async_ensure_workers(pool)
    let packed = method + (flags << 8) + (body_off << 16)
    let sid = pool.state.lock(st => http_async_submit_locked(st, path, body, packed, body_len))
    if sid >= 0 {
        let _inc = atomic_add(pool.work_cnt, 1)
    }
    return sid
}

pub fn http_async_submit_send(
    pool: HttpAsyncPool,
    method: int,
    path: str,
    body: u8_buf,
    body_off: int,
    body_len: int
) -> int {
    return http_async_submit_core(pool, method, path, body, body_off, body_len, 0)
}

pub fn http_async_submit_send_tok(
    pool: HttpAsyncPool,
    method: int,
    path: str,
    body: u8_buf,
    body_off: int,
    body_len: int,
    tok: HttpToken
) -> int {
    let act = atomic_load(tok.cts.active_flag)
    if act != 0 {
        let _sc = http_async_set_cts(pool, tok.cts)
        return http_async_submit_core(pool, method, path, body, body_off, body_len, 4)
    }
    return http_async_submit_core(pool, method, path, body, body_off, body_len, 0)
}

pub fn http_async_submit_get(pool: HttpAsyncPool, path: str) -> int {
    return http_async_submit_core(pool, 1, path, pool.empty_buf, 0, 0, 0)
}

pub fn http_async_submit_get_tok(pool: HttpAsyncPool, path: str, tok: HttpToken) -> int {
    let act = atomic_load(tok.cts.active_flag)
    if act != 0 {
        let _sc = http_async_set_cts(pool, tok.cts)
        return http_async_submit_core(pool, 1, path, pool.empty_buf, 0, 0, 4)
    }
    return http_async_submit_core(pool, 1, path, pool.empty_buf, 0, 0, 0)
}

fn http_async_copy_slot_to_ex_locked(st: HttpAsyncState, sid: int, mut out_ex: HttpExchange) -> int {
    let base = sid * 24
    let rscap = st.cfg[2]
    let mh = st.cfg[3]
    http_exchange_reset(out_ex)

    let tot = st.slot_meta[base + 15]
    let boff = st.slot_meta[base + 6]
    let blen = st.slot_meta[base + 7]
    if tot > 0 {
        if tot <= out_ex.resp_cap {
            buf_copy(out_ex.resp_buf, 0, st.resp_arena, sid * rscap, tot)
            out_ex.meta[2] = boff
            out_ex.meta[3] = blen
            mut nh = st.slot_meta[base + 8]
            if nh > out_ex.max_hdrs { nh = out_ex.max_hdrs }
            mut h = 0
            while h < nh {
                let hs = (sid * mh + h) * 4
                out_ex.hdr_noff[h] = st.hdr_spans[hs]
                out_ex.hdr_nlen[h] = st.hdr_spans[hs + 1]
                out_ex.hdr_voff[h] = st.hdr_spans[hs + 2]
                out_ex.hdr_vlen[h] = st.hdr_spans[hs + 3]
                h += 1
            }
            out_ex.meta[4] = nh
        } else {
            mut cpy = blen
            if cpy > out_ex.resp_cap { cpy = out_ex.resp_cap }
            if cpy > 0 {
                buf_copy(out_ex.resp_buf, 0, st.resp_arena, sid * rscap + boff, cpy)
            }
            out_ex.meta[2] = 0
            out_ex.meta[3] = cpy
            out_ex.meta[4] = 0
        }
    }

    let rc = st.slot_meta[base + 4]
    out_ex.meta[0] = st.slot_meta[base + 5]
    out_ex.meta[1] = rc
    out_ex.meta[6] = st.slot_meta[base + 9]
    out_ex.meta[7] = st.slot_meta[base + 10]
    out_ex.meta[8] = st.slot_meta[base + 11]
    out_ex.meta[13] = st.slot_meta[base + 12]
    out_ex.meta[19] = st.slot_meta[base + 13]
    return rc
}

pub fn http_async_slot_to_exchange(pool: HttpAsyncPool, slot_id: int, mut out_ex: HttpExchange) -> int {
    if slot_id < 0 || slot_id >= pool.max_slots { return -105 }
    return pool.state.lock(st => http_async_copy_slot_to_ex_locked(st, slot_id, out_ex))
}

pub fn http_async_await(pool: HttpAsyncPool, slot_id: int) -> int {
    if slot_id < 0 || slot_id >= pool.max_slots { return -105 }
    mut spins = 0
    while 1 {
        let rc_hit = pool.state.lock(st => {
            mut hit = 0
            if http_ring_pop_target(st.done_q, slot_id) != 0 {
                st.slot_meta[slot_id * 24] = 4
                hit = 2
            } else if st.slot_meta[slot_id * 24] == 4 {
                hit = 1
            }
            hit
        })
        if rc_hit != 0 {
            if rc_hit == 2 { let _dec = atomic_add(pool.done_cnt, -1) }
            return pool.state.lock(st => st.slot_meta[slot_id * 24 + 4])
        }
        if atomic_load(pool.stop_flag) != 0 { return -110 }
        if spins < 8192 {
            io_sleep(0)
            spins += 1
        } else {
            io_sleep(1)
        }
    }
    return -105
}

pub fn http_async_await_into(pool: HttpAsyncPool, slot_id: int, mut out_ex: HttpExchange) -> int {
    if slot_id < 0 || slot_id >= pool.max_slots { return -105 }
    mut spins = 0
    while 1 {
        let hit = pool.state.lock(st => {
            mut ok = 0
            if http_ring_pop_target(st.done_q, slot_id) != 0 {
                let _rc = http_async_copy_slot_to_ex_locked(st, slot_id, out_ex)
                st.slot_meta[slot_id * 24] = 0
                ok = 2
            } else if st.slot_meta[slot_id * 24] == 4 {
                let _rc = http_async_copy_slot_to_ex_locked(st, slot_id, out_ex)
                st.slot_meta[slot_id * 24] = 0
                ok = 1
            }
            ok
        })
        if hit != 0 {
            if hit == 2 { let _dec = atomic_add(pool.done_cnt, -1) }
            return out_ex.meta[1]
        }
        if atomic_load(pool.stop_flag) != 0 { return -110 }
        if spins < 8192 {
            io_sleep(0)
            spins += 1
        } else {
            io_sleep(1)
        }
    }
    return -105
}

pub fn http_async_await_any(pool: HttpAsyncPool) -> int {
    mut spins = 0
    while 1 {
        if atomic_load(pool.done_cnt) > 0 {
            let sid = pool.state.lock(st => {
                let s = http_ring_pop(st.done_q)
                if s >= 0 { st.slot_meta[s * 24] = 4 }
                s
            })
            if sid >= 0 {
                let _dec = atomic_add(pool.done_cnt, -1)
                return sid
            }
        }
        if atomic_load(pool.stop_flag) != 0 { return -1 }
        if spins < 8192 {
            io_sleep(0)
            spins += 1
        } else {
            io_sleep(1)
        }
    }
    return -1
}

pub fn http_async_await_any_into(pool: HttpAsyncPool, mut out_ex: HttpExchange) -> int {
    mut spins = 0
    while 1 {
        if atomic_load(pool.done_cnt) > 0 {
            let sid = pool.state.lock(st => {
                let s = http_ring_pop(st.done_q)
                if s >= 0 {
                    let _rc = http_async_copy_slot_to_ex_locked(st, s, out_ex)
                    st.slot_meta[s * 24] = 0
                }
                s
            })
            if sid >= 0 {
                let _dec = atomic_add(pool.done_cnt, -1)
                return sid
            }
        }
        if atomic_load(pool.stop_flag) != 0 { return -1 }
        if spins < 8192 {
            io_sleep(0)
            spins += 1
        } else {
            io_sleep(1)
        }
    }
    return -1
}

pub fn http_async_rc(pool: HttpAsyncPool, slot_id: int) -> int {
    return pool.state.lock(st => st.slot_meta[slot_id * 24 + 4])
}

pub fn http_async_status(pool: HttpAsyncPool, slot_id: int) -> int {
    return pool.state.lock(st => st.slot_meta[slot_id * 24 + 5])
}

pub fn http_async_body_len(pool: HttpAsyncPool, slot_id: int) -> int {
    return pool.state.lock(st => st.slot_meta[slot_id * 24 + 7])
}

pub fn http_async_header_count(pool: HttpAsyncPool, slot_id: int) -> int {
    return pool.state.lock(st => st.slot_meta[slot_id * 24 + 8])
}

pub fn http_async_cancel_reason(pool: HttpAsyncPool, slot_id: int) -> int {
    return pool.state.lock(st => st.slot_meta[slot_id * 24 + 13])
}

pub fn http_async_attempts(pool: HttpAsyncPool, slot_id: int) -> int {
    return pool.state.lock(st => st.slot_meta[slot_id * 24 + 10])
}

pub fn http_async_latency_ns(pool: HttpAsyncPool, slot_id: int) -> int {
    return pool.state.lock(st => st.slot_meta[slot_id * 24 + 11])
}

pub fn http_async_body_eq(pool: HttpAsyncPool, slot_id: int, target: str) -> int {
    return pool.state.lock(st => {
        let base = slot_id * 24
        let bl = st.slot_meta[base + 7]
        mut eq = 0
        if bl == len(target) {
            let off = slot_id * st.cfg[2] + st.slot_meta[base + 6]
            eq = u8_eq(st.resp_arena, off, bl, target)
        }
        eq
    })
}

pub fn http_async_body_copy(pool: HttpAsyncPool, slot_id: int, mut dst: u8_buf, dst_off: int) -> int {
    return pool.state.lock(st => {
        let base = slot_id * 24
        let bl = st.slot_meta[base + 7]
        if bl > 0 {
            let off = slot_id * st.cfg[2] + st.slot_meta[base + 6]
            buf_copy(dst, dst_off, st.resp_arena, off, bl)
        }
        bl
    })
}

pub fn http_async_header_find(pool: HttpAsyncPool, slot_id: int, lower_name: str) -> int {
    return pool.state.lock(st => {
        let rscap = st.cfg[2]
        let mh = st.cfg[3]
        let hc = st.slot_meta[slot_id * 24 + 8]
        mut found = -1
        mut i = 0
        while i < hc {
            let hs = (slot_id * mh + i) * 4
            if http_ascii_eq_ci_buf(
                st.resp_arena,
                slot_id * rscap + st.hdr_spans[hs],
                st.hdr_spans[hs + 1],
                st.ci_scratch,
                lower_name
            ) != 0 {
                found = i
                break
            }
            i += 1
        }
        found
    })
}

pub fn http_async_header_val_eq(pool: HttpAsyncPool, slot_id: int, hidx: int, val: str) -> int {
    return pool.state.lock(st => {
        let rscap = st.cfg[2]
        let mh = st.cfg[3]
        let hc = st.slot_meta[slot_id * 24 + 8]
        mut eq = 0
        if hidx >= 0 && hidx < hc {
            let hs = (slot_id * mh + hidx) * 4
            let vl = st.hdr_spans[hs + 3]
            if vl == len(val) {
                eq = u8_eq(st.resp_arena, slot_id * rscap + st.hdr_spans[hs + 2], vl, val)
            }
        }
        eq
    })
}

pub fn http_async_header_copy(
    pool: HttpAsyncPool,
    slot_id: int,
    hidx: int,
    mut dst: u8_buf,
    dst_off: int
) -> int {
    return pool.state.lock(st => {
        let rscap = st.cfg[2]
        let mh = st.cfg[3]
        let hc = st.slot_meta[slot_id * 24 + 8]
        mut out = -1
        if hidx >= 0 && hidx < hc {
            let hs = (slot_id * mh + hidx) * 4
            let vl = st.hdr_spans[hs + 3]
            if vl > 0 {
                buf_copy(dst, dst_off, st.resp_arena, slot_id * rscap + st.hdr_spans[hs + 2], vl)
            }
            out = vl
        }
        out
    })
}

pub fn http_async_release(pool: HttpAsyncPool, slot_id: int) -> int {
    if slot_id < 0 || slot_id >= pool.max_slots { return -1 }
    return pool.state.lock(st => { st.slot_meta[slot_id * 24] = 0; 0 })
}

fn http_async_submit_batch_item(
    pool: HttpAsyncPool,
    paths_buf: u8_buf,
    poff: int,
    plen: int,
    packed_fo: int
) -> int {
    let sid = pool.state.lock(st => http_async_submit_bytes_locked(st, paths_buf, poff, plen, packed_fo))
    if sid >= 0 {
        let _inc = atomic_add(pool.work_cnt, 1)
    }
    return sid
}

fn http_async_pop_batch_result_locked(
    mut st: HttpAsyncState,
    mut out_rcs: i64_buf,
    mut out_statuses: i64_buf
) -> int {
    let s = http_ring_pop(st.done_q)
    if s < 0 { return -1 }
    let base = s * 24
    let orig = st.slot_meta[base + 16]
    let rc = st.slot_meta[base + 4]
    let code = st.slot_meta[base + 5]
    out_rcs[orig] = rc
    out_statuses[orig] = code
    st.slot_meta[base] = 0
    if rc == 0 && code < 500 { return 1 }
    return 0
}

fn http_async_batch_get_core(
    pool: HttpAsyncPool,
    paths_buf: u8_buf,
    path_offs: i64_buf,
    path_lens: i64_buf,
    count: int,
    flags: int,
    mut out_rcs: i64_buf,
    mut out_statuses: i64_buf
) -> int {
    if count <= 0 { return 0 }
    if atomic_load(pool.stop_flag) != 0 { return -110 }
    let _ew = http_async_ensure_workers(pool)
    let _rst = http_cts_try_reset(pool.batch_cts)

    mut next_idx = 0
    mut inflight = 0
    mut ok_count = 0

    while next_idx < count && inflight < pool.max_slots {
        let pfo = flags + (next_idx << 8)
        let sid = http_async_submit_batch_item(pool, paths_buf, path_offs[next_idx], path_lens[next_idx], pfo)
        if sid < 0 { break }
        next_idx += 1
        inflight += 1
    }

    mut spins = 0
    while inflight > 0 {
        mut res = -1
        if atomic_load(pool.done_cnt) > 0 {
            res = pool.state.lock(st => http_async_pop_batch_result_locked(st, out_rcs, out_statuses))
        }
        if res >= 0 {
            let _dec = atomic_add(pool.done_cnt, -1)
            ok_count += res
            inflight -= 1
            spins = 0
            if next_idx < count {
                let pfo = flags + (next_idx << 8)
                let nsid = http_async_submit_batch_item(pool, paths_buf, path_offs[next_idx], path_lens[next_idx], pfo)
                if nsid >= 0 {
                    next_idx += 1
                    inflight += 1
                }
            }
        } else {
            if atomic_load(pool.stop_flag) != 0 { break }
            if spins < 8192 {
                io_sleep(0)
                spins += 1
            } else {
                io_sleep(1)
            }
        }
    }
    return ok_count
}

pub fn http_async_batch_get(
    pool: HttpAsyncPool,
    paths_buf: u8_buf,
    path_offs: i64_buf,
    path_lens: i64_buf,
    count: int,
    cancel_on_err: int,
    mut out_rcs: i64_buf,
    mut out_statuses: i64_buf
) -> int {
    mut flags = 1
    if cancel_on_err != 0 { flags = 3 }
    return http_async_batch_get_core(pool, paths_buf, path_offs, path_lens, count, flags, out_rcs, out_statuses)
}

pub fn http_async_batch_get_tok(
    pool: HttpAsyncPool,
    paths_buf: u8_buf,
    path_offs: i64_buf,
    path_lens: i64_buf,
    count: int,
    tok: HttpToken,
    mut out_rcs: i64_buf,
    mut out_statuses: i64_buf
) -> int {
    mut flags = 1
    if atomic_load(tok.cts.active_flag) != 0 {
        let _sc = http_async_set_cts(pool, tok.cts)
        flags = 5
    }
    return http_async_batch_get_core(pool, paths_buf, path_offs, path_lens, count, flags, out_rcs, out_statuses)
}

fn http_async_pop_ex_batch_locked(
    mut st: HttpAsyncState,
    body_wp: int,
    mut out_meta: i64_buf,
    mut out_bodies: u8_buf
) -> int {
    let s = http_ring_pop(st.done_q)
    if s < 0 { return 0 }
    let base = s * 24
    let rscap = st.cfg[2]
    let orig = st.slot_meta[base + 16]
    let rc = st.slot_meta[base + 4]
    let code = st.slot_meta[base + 5]
    let boff = st.slot_meta[base + 6]
    let blen = st.slot_meta[base + 7]
    let hc = st.slot_meta[base + 8]
    let att = st.slot_meta[base + 10]
    let lat = st.slot_meta[base + 11]
    let cr = st.slot_meta[base + 13]

    mut cpy = blen
    let cap = len(out_bodies) - body_wp
    if cpy > cap { cpy = cap }
    if cpy < 0 { cpy = 0 }
    if cpy > 0 {
        buf_copy(out_bodies, body_wp, st.resp_arena, s * rscap + boff, cpy)
    }

    let mo = orig * 8
    out_meta[mo] = rc
    out_meta[mo + 1] = code
    out_meta[mo + 2] = body_wp
    out_meta[mo + 3] = cpy
    out_meta[mo + 4] = hc
    out_meta[mo + 5] = cr
    out_meta[mo + 6] = att
    out_meta[mo + 7] = lat
    st.slot_meta[base] = 0
    if rc == 0 && code < 500 {
        return cpy + 1
    }
    return 0 - (cpy + 1)
}

pub fn http_async_batch_get_ex_tok(
    pool: HttpAsyncPool,
    paths_buf: u8_buf,
    path_offs: i64_buf,
    path_lens: i64_buf,
    count_ff: int,
    tok: HttpToken,
    mut out_meta: i64_buf,
    mut out_bodies: u8_buf
) -> int {
    mut fail_fast = 0
    mut count = count_ff
    if count_ff < 0 {
        fail_fast = 1
        count = 0 - count_ff
    }
    if count <= 0 { return 0 }
    if atomic_load(pool.stop_flag) != 0 { return -110 }
    let _ew = http_async_ensure_workers(pool)
    let _rst = http_cts_try_reset(pool.batch_cts)

    mut flags = 1
    if fail_fast != 0 { flags += 2 }
    if atomic_load(tok.cts.active_flag) != 0 {
        let _sc = http_async_set_cts(pool, tok.cts)
        flags += 4
    }

    mut next_idx = 0
    mut inflight = 0
    mut ok_count = 0
    mut body_wp = 0

    while next_idx < count && inflight < pool.max_slots {
        let pfo = flags + (next_idx << 8)
        let sid = http_async_submit_batch_item(pool, paths_buf, path_offs[next_idx], path_lens[next_idx], pfo)
        if sid < 0 { break }
        next_idx += 1
        inflight += 1
    }

    mut spins = 0
    while inflight > 0 {
        mut tag = 0
        if atomic_load(pool.done_cnt) > 0 {
            tag = pool.state.lock(st => http_async_pop_ex_batch_locked(st, body_wp, out_meta, out_bodies))
        }
        if tag != 0 {
            let _dec = atomic_add(pool.done_cnt, -1)
            if tag > 0 {
                ok_count += 1
                body_wp += tag - 1
            } else {
                body_wp += (0 - tag) - 1
            }
            inflight -= 1
            spins = 0
            if next_idx < count {
                let pfo = flags + (next_idx << 8)
                let nsid = http_async_submit_batch_item(pool, paths_buf, path_offs[next_idx], path_lens[next_idx], pfo)
                if nsid >= 0 {
                    next_idx += 1
                    inflight += 1
                }
            }
        } else {
            if atomic_load(pool.stop_flag) != 0 { break }
            if spins < 8192 {
                io_sleep(0)
                spins += 1
            } else {
                io_sleep(1)
            }
        }
    }
    return ok_count
}

pub fn http_async_fan_out_get(
    pool: HttpAsyncPool,
    paths_buf: u8_buf,
    path_offs: i64_buf,
    path_lens: i64_buf,
    count: int,
    cancel_on_err: int,
    mut out_rcs: i64_buf,
    mut out_statuses: i64_buf
) -> int {
    return http_async_batch_get(pool, paths_buf, path_offs, path_lens, count, cancel_on_err, out_rcs, out_statuses)
}

pub fn http_async_pool_close(pool: HttpAsyncPool) -> int {
    atomic_store(pool.stop_flag, 1)
    let _c = http_cts_cancel(pool.batch_cts)
    while atomic_load(pool.workers_alive) > 0 {
        io_sleep(1)
    }
    return 0
}

