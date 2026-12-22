// Non-blocking async logger with two-phase deferred stack-trace symbolication.
// Main thread: capture raw u64 PCs + try_recv free slot + short copy into slot + send ready slot
// (no symbolication, no formatting, no I/O, never blocks on full queue or slow sink).
// Background worker: copies slot out under ~50ns lock, then runs PC-hash cache lookup, symbolication,
// JSON/text formatting, and batched fd/memory writes completely outside any lock.

struct AsyncLogArena {
    slot_meta: i64_buf,
    slot_text: u8_buf,
    slot_pcs: i64_buf,
}

// slot_meta stride 8:
//   [0]=level, [1]=time_ms, [2]=msg_len, [3]=trace_len, [4]=span_len, [5]=pc_count, [6]=with_stack, [7]=reserved
// slot_text stride 1024:
//   [0..511]=msg, [512..575]=trace_id, [576..639]=span_id
// slot_pcs stride 24: raw u64 PCs

struct AsyncLogger {
    service: str,
    min_level: int,
    fmt: int,
    fd: int,
    cap: int,
    flush_ms: int,
    free_ch: chan,
    ready_ch: chan,
    arena: Mutex<AsyncLogArena>,
    out_buf: Mutex<u8_buf>,
    out_cap: int,
    out_len: atomic_i64,
    dropped: atomic_i64,
    emitted: atomic_i64,
    cache_hits: atomic_i64,
    closed: atomic_i64,
    flush_req: atomic_i64,
    flush_done: atomic_i64,
    worker_done: atomic_i64,
}

fn _al_level_name(level: int) -> str {
    if level >= 21 { return "FATAL" }
    if level >= 17 { return "ERROR" }
    if level >= 13 { return "WARN" }
    if level >= 9 { return "INFO" }
    if level >= 5 { return "DEBUG" }
    return "TRACE"
}

fn _al_pc_hash(pcs: i64_buf, base: int, count: int) -> int {
    mut h = 1469598103934665603
    mut i = 0
    while i < count {
        h = (h ^ pcs[base + i]) * 1099511628211
        i += 1
    }
    if h == 0 { h = 1 }
    return h
}

fn _al_flush_batch(al: AsyncLogger, batch: u8_buf, blen: int) -> int {
    if blen <= 0 { return 0 }
    if al.fd >= 0 {
        mut sent = 0
        while sent < blen {
            let wn = io_write(al.fd, batch, sent, blen - sent)
            if wn <= 0 { break }
            sent += wn
        }
    } else {
        let cur = al.out_len.load()
        if cur + blen <= al.out_cap {
            al.out_buf.lock(ob => {
                buf_copy(ob, cur, batch, 0, blen)
                0
            })
            al.out_len.store(cur + blen)
        }
    }
    return 0
}

fn _al_resolve_stack(
    al: AsyncLogger,
    pcs: i64_buf,
    pc_count: int,
    mut chash: i64_buf,
    mut clen: i64_buf,
    mut cbuf: u8_buf,
    mut tmp_out: u8_buf
) -> int {
    if pc_count <= 0 { return 0 }
    let h = _al_pc_hash(pcs, 0, pc_count)
    let cidx = h & 63
    if chash[cidx] == h && clen[cidx] > 0 {
        let n = clen[cidx]
        buf_copy(tmp_out, 0, cbuf, cidx * 1024, n)
        al.cache_hits.add(1)
        return n
    }
    let n = symbolicate_pcs(pcs, 0, pc_count, tmp_out, 0, 1024)
    if n > 0 {
        chash[cidx] = h
        clen[cidx] = n
        buf_copy(cbuf, cidx * 1024, tmp_out, 0, n)
    }
    return n
}

fn _al_append_str(mut dst: u8_buf, p: int, cap: int, s: str) -> int {
    let n = len(s)
    if n <= 0 || p + n >= cap { return p }
    u8_write_str(dst, p, s)
    return p + n
}

fn _al_append_slice(mut dst: u8_buf, p: int, cap: int, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 || p + n >= cap { return p }
    buf_copy(dst, p, src, off, n)
    return p + n
}

fn _al_format_local(
    al: AsyncLogger,
    loc_meta: i64_buf,
    loc_text: u8_buf,
    st_buf: u8_buf,
    st_len: int,
    mut jw: JsonWriter,
    mut dst: u8_buf,
    cap: int
) -> int {
    let level = loc_meta[0]
    let time_ms = loc_meta[1]
    let msg_len = loc_meta[2]
    let tr_len = loc_meta[3]
    let sp_len = loc_meta[4]

    if al.fmt == 1 {
        jw_reset(jw)
        jw_begin_obj(jw)
        jw_key_raw(jw, "time_ms"); jw_i64(jw, time_ms)
        jw_key_raw(jw, "level"); jw_str(jw, _al_level_name(level))
        jw_key_raw(jw, "severity"); jw_i64(jw, level)
        jw_key_raw(jw, "service"); jw_str(jw, al.service)
        if tr_len > 0 {
            jw_key_raw(jw, "trace_id"); jw_str_bytes(jw, loc_text, 512, tr_len)
        }
        if sp_len > 0 {
            jw_key_raw(jw, "span_id"); jw_str_bytes(jw, loc_text, 576, sp_len)
        }
        jw_key_raw(jw, "message"); jw_str_bytes(jw, loc_text, 0, msg_len)
        if st_len > 0 {
            jw_key_raw(jw, "fields")
            jw_begin_obj(jw)
            jw_key_raw(jw, "exception.stacktrace"); jw_str_bytes(jw, st_buf, 0, st_len)
            jw_end_obj(jw)
        }
        jw_end_obj(jw)
        jw_newline(jw)
        if jw_err(jw) != 0 { return 0 }
        let n = jw_len(jw)
        if n > cap { return 0 }
        buf_copy(dst, 0, jw.buf, 0, n)
        return n
    }

    mut p = 0
    if p + 4 >= cap { return 0 }
    dst[p] = 91; p += 1
    if p + 24 < cap { p += u8_write_int(dst, p, time_ms) }
    if p + 2 < cap { dst[p] = 93; dst[p + 1] = 32; p += 2 }
    p = _al_append_str(dst, p, cap, _al_level_name(level))
    if len(al.service) > 0 {
        if p + 1 < cap { dst[p] = 32; p += 1 }
        p = _al_append_str(dst, p, cap, al.service)
    }
    if tr_len > 0 || sp_len > 0 {
        p = _al_append_str(dst, p, cap, " [trace=")
        p = _al_append_slice(dst, p, cap, loc_text, 512, tr_len)
        if sp_len > 0 {
            p = _al_append_str(dst, p, cap, " span=")
            p = _al_append_slice(dst, p, cap, loc_text, 576, sp_len)
        }
        p = _al_append_str(dst, p, cap, "]")
    }
    if p + 1 < cap { dst[p] = 32; p += 1 }
    p = _al_append_slice(dst, p, cap, loc_text, 0, msg_len)
    if st_len > 0 {
        p = _al_append_str(dst, p, cap, " stacktrace=")
        p = _al_append_slice(dst, p, cap, st_buf, 0, st_len)
    }
    // One record per line: CR and LF from the message, ids or stack text become spaces.
    mut li = 0
    while li < p {
        let ch = dst[li]
        if ch == 10 || ch == 13 { dst[li] = 32 }
        li += 1
    }
    if p < cap { dst[p] = 10; p += 1 }
    return p
}

fn _async_log_worker(al: AsyncLogger) -> int {
    mut chash = i64_buf(64)
    mut clen = i64_buf(64)
    mut cbuf = u8_buf(64 * 1024)
    mut loc_meta = i64_buf(8)
    mut loc_text = u8_buf(1024)
    mut loc_pcs = i64_buf(24)
    mut tmp_out = u8_buf(1024)
    mut line = u8_buf(4096)
    mut batch = u8_buf(16384)
    mut jw = jw_new(4096, 16)
    mut blen = 0
    mut done = 0
    mut flush_seen = 0
    mut idle_ms = 0

    while done == 0 {
        let msg = al.ready_ch.try_recv()
        if msg == -1 {
            if al.closed.load() != 0 && al.ready_ch.chan_len() == 0 {
                done = 1
                continue
            }
            if blen > 0 && idle_ms >= al.flush_ms {
                _al_flush_batch(al, batch, blen)
                blen = 0
                idle_ms = 0
            }
            io_sleep(1)
            idle_ms += 1
            continue
        }
        idle_ms = 0

        if msg == -10 {
            done = 1
            continue
        }
        if msg == -20 {
            if blen > 0 {
                _al_flush_batch(al, batch, blen)
                blen = 0
            }
            flush_seen += 1
            al.flush_done.store(flush_seen)
            continue
        }
        if msg < 0 || msg >= al.cap {
            continue
        }

        let slot = msg
        // Brief copy out of slot under lock, then immediately release slot to producer.
        al.arena.lock(a => {
            let mb = slot * 8
            mut k = 0
            while k < 8 {
                loc_meta[k] = a.slot_meta[mb + k]
                k += 1
            }
            let mn = loc_meta[2]
            if mn > 0 { buf_copy(loc_text, 0, a.slot_text, slot * 1024, mn) }
            let tn = loc_meta[3]
            if tn > 0 { buf_copy(loc_text, 512, a.slot_text, slot * 1024 + 512, tn) }
            let sn = loc_meta[4]
            if sn > 0 { buf_copy(loc_text, 576, a.slot_text, slot * 1024 + 576, sn) }
            let pcn = loc_meta[5]
            mut pi = 0
            while pi < pcn {
                loc_pcs[pi] = a.slot_pcs[slot * 24 + pi]
                pi += 1
            }
            0
        })
        al.free_ch.send(slot)

        mut st_len = 0
        if loc_meta[6] != 0 && loc_meta[5] > 0 {
            st_len = _al_resolve_stack(al, loc_pcs, loc_meta[5], chash, clen, cbuf, tmp_out)
        }
        let n = _al_format_local(al, loc_meta, loc_text, tmp_out, st_len, jw, line, 4096)
        if n > 0 {
            if blen + n > 16384 {
                _al_flush_batch(al, batch, blen)
                blen = 0
            }
            if n <= 16384 {
                buf_copy(batch, blen, line, 0, n)
                blen += n
            } else {
                _al_flush_batch(al, line, n)
            }
            al.emitted.add(1)
        }
        if blen >= 8192 {
            _al_flush_batch(al, batch, blen)
            blen = 0
        }
    }

    if blen > 0 {
        _al_flush_batch(al, batch, blen)
    }
    al.worker_done.store(1)
    return 0
}

pub fn async_logger_start(service: str, min_level: int, fmt: int, fd: int, cap0: int, flush_ms: int) -> AsyncLogger {
    mut cap = cap0
    if cap < 8 { cap = 8 }
    if cap > 256 { cap = 256 }
    mut fms = flush_ms
    if fms < 5 { fms = 5 }
    let out_cap = 131072
    let free_ch = chan(cap + 8)
    let ready_ch = chan(cap + 32)
    mut i = 0
    while i < cap {
        free_ch.send(i)
        i += 1
    }
    let arena = mutex(AsyncLogArena {
        slot_meta: i64_buf(cap * 8),
        slot_text: u8_buf(cap * 1024),
        slot_pcs: i64_buf(cap * 24),
    })
    let out_buf = mutex(u8_buf(out_cap))
    let out_len = atomic_i64(0)
    let dropped = atomic_i64(0)
    let emitted = atomic_i64(0)
    let cache_hits = atomic_i64(0)
    let closed = atomic_i64(0)
    let flush_req = atomic_i64(0)
    let flush_done = atomic_i64(0)
    let worker_done = atomic_i64(0)
    spawn _async_log_worker(AsyncLogger {
        service: service,
        min_level: min_level,
        fmt: fmt,
        fd: fd,
        cap: cap,
        flush_ms: fms,
        free_ch: free_ch,
        ready_ch: ready_ch,
        arena: arena,
        out_buf: out_buf,
        out_cap: out_cap,
        out_len: out_len,
        dropped: dropped,
        emitted: emitted,
        cache_hits: cache_hits,
        closed: closed,
        flush_req: flush_req,
        flush_done: flush_done,
        worker_done: worker_done,
    })
    return AsyncLogger {
        service: service,
        min_level: min_level,
        fmt: fmt,
        fd: fd,
        cap: cap,
        flush_ms: fms,
        free_ch: free_ch,
        ready_ch: ready_ch,
        arena: arena,
        out_buf: out_buf,
        out_cap: out_cap,
        out_len: out_len,
        dropped: dropped,
        emitted: emitted,
        cache_hits: cache_hits,
        closed: closed,
        flush_req: flush_req,
        flush_done: flush_done,
        worker_done: worker_done,
    }
}

// u8_write_str writes the entire string. A long input must stop at
// this field's boundary even when there is room in the next slot.
fn _al_store_text(mut dst: u8_buf, off: int, cap: int, s: str) -> int {
    let n = len(s)
    if n <= cap {
        if n > 0 { u8_write_str(dst, off, s) }
        return n
    }
    mut i = 0
    while i < cap {
        dst[off + i] = s[i]
        i += 1
    }
    return cap
}

// Non-blocking producer emit. Never blocks on full queue or slow I/O.
// Returns 1 if enqueued, 0 if filtered/closed/dropped (incrementing dropped on full queue).
pub fn async_log_emit(al: AsyncLogger, level: int, msg: str, trace_id: str, span_id: str, with_stack: int) -> int {
    if level < al.min_level { return 0 }
    if al.closed.load() != 0 { return 0 }
    let slot = al.free_ch.try_recv()
    if slot < 0 {
        al.dropped.add(1)
        return 0
    }
    // A lock is a stack-walk boundary on x86_64. Capture first, then
    // copy into the reserved slot before publishing it to the consumer.
    mut pc_n = 0
    if with_stack != 0 {
        region {
            mut pcs = i64_buf(24)
            pc_n = capture_pcs(pcs, 0, 24)
            al.arena.lock(a => {
                mut pi = 0
                while pi < pc_n {
                    a.slot_pcs[slot * 24 + pi] = pcs[pi]
                    pi += 1
                }
                0
            })
        }
    }
    let now_ms = io_now_ms()
    al.arena.lock(a => {
        let tb = slot * 1024
        let mn = _al_store_text(a.slot_text, tb, 512, msg)
        let tn = _al_store_text(a.slot_text, tb + 512, 64, trace_id)
        let sn = _al_store_text(a.slot_text, tb + 576, 64, span_id)
        let mb = slot * 8
        a.slot_meta[mb + 0] = level
        a.slot_meta[mb + 1] = now_ms
        a.slot_meta[mb + 2] = mn
        a.slot_meta[mb + 3] = tn
        a.slot_meta[mb + 4] = sn
        a.slot_meta[mb + 5] = pc_n
        a.slot_meta[mb + 6] = with_stack
        a.slot_meta[mb + 7] = 0
        0
    })
    al.ready_ch.send(slot)
    return 1
}

pub fn async_log_info(al: AsyncLogger, msg: str) -> int {
    return async_log_emit(al, 9, msg, "", "", 0)
}

pub fn async_log_warn(al: AsyncLogger, msg: str) -> int {
    return async_log_emit(al, 13, msg, "", "", 0)
}

pub fn async_log_error(al: AsyncLogger, msg: str) -> int {
    return async_log_emit(al, 17, msg, "", "", 1)
}

pub fn async_log_error_traced(al: AsyncLogger, msg: str, trace_id: str, span_id: str) -> int {
    return async_log_emit(al, 17, msg, trace_id, span_id, 1)
}

pub fn async_logger_dropped(al: AsyncLogger) -> int { return al.dropped.load() }
pub fn async_logger_emitted(al: AsyncLogger) -> int { return al.emitted.load() }
pub fn async_logger_cache_hits(al: AsyncLogger) -> int { return al.cache_hits.load() }
pub fn async_logger_out_len(al: AsyncLogger) -> int { return al.out_len.load() }

pub fn async_logger_copy_out(al: AsyncLogger, mut dst: u8_buf, off: int, cap: int) -> int {
    let n = al.out_len.load()
    mut cp = n
    if cp > cap { cp = cap }
    if cp <= 0 { return 0 }
    al.out_buf.lock(ob => {
        buf_copy(dst, off, ob, 0, cp)
        0
    })
    return cp
}

pub fn async_logger_flush(al: AsyncLogger, timeout_ms: int) -> int {
    if al.closed.load() != 0 { return 0 }
    let target = al.flush_req.add(1) + 1
    al.ready_ch.send(-20)
    mut waited = 0
    while al.flush_done.load() < target && waited < timeout_ms {
        io_sleep(1)
        waited += 1
    }
    if al.flush_done.load() >= target { return 1 }
    return 0
}

pub fn async_logger_close(al: AsyncLogger) -> int {
    if al.closed.swap(1) != 0 { return 0 }
    al.ready_ch.send(-10)
    mut waited = 0
    while al.worker_done.load() == 0 && waited < 3000 {
        io_sleep(1)
        waited += 1
    }
    return 1
}
