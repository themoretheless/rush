use math

// ---------------------------------------------------------------------------
// 2b. Zero-Alloc `HttpCts` & Read-Only `HttpToken` (Instant io_shutdown, link2, Budgets, TryReset)
// ---------------------------------------------------------------------------

struct HttpCts {
    active_flag: atomic_i64,    // 0 = inert no_cts fast-path, 1 = active CTS
    state: atomic_i64,          // 0=none, 1=manual, 2=timeout, 3=byte_budget, 4=attempt_budget
    deadline_ns: atomic_i64,    // 0=none, else monotonic clock_ns deadline
    byte_budget: atomic_i64,    // 0=unlimited
    used_bytes: atomic_i64,
    attempt_budget: atomic_i64, // 0=unlimited
    used_attempts: atomic_i64,
    fd_mu: Mutex<i64_buf>,      // 16-slot active socket table (-1 = empty)
    has_p1: atomic_i64,
    has_p2: atomic_i64,
    has_native: atomic_i64,
    native_ct: CancelToken,
    p1: HttpCts,
    p2: HttpCts
}

struct HttpToken {
    cts: HttpCts
}

fn http_cts_make_internal(active: int) -> HttpCts {
    mut fds = i64_buf(16)
    mut i = 0
    while i < 16 { fds[i] = -1; i += 1 }
    return HttpCts {
        active_flag: atomic_i64(active),
        state: atomic_i64(0),
        deadline_ns: atomic_i64(0),
        byte_budget: atomic_i64(0),
        used_bytes: atomic_i64(0),
        attempt_budget: atomic_i64(0),
        used_attempts: atomic_i64(0),
        fd_mu: mutex(fds),
        has_p1: atomic_i64(0),
        has_p2: atomic_i64(0),
        has_native: atomic_i64(0),
        native_ct: cancel_token(0)
    }
}

pub fn http_cts_new() -> HttpCts {
    return http_cts_make_internal(1)
}

pub fn http_cts_new_timeout(ms: int) -> HttpCts {
    mut fds = i64_buf(16)
    mut i = 0
    while i < 16 { fds[i] = -1; i += 1 }
    mut st = 0
    mut dl = 0
    if ms <= 0 {
        st = 2
    } else {
        dl = clock_ns() + ms * 1000000
    }
    return HttpCts {
        active_flag: atomic_i64(1),
        state: atomic_i64(st),
        deadline_ns: atomic_i64(dl),
        byte_budget: atomic_i64(0),
        used_bytes: atomic_i64(0),
        attempt_budget: atomic_i64(0),
        used_attempts: atomic_i64(0),
        fd_mu: mutex(fds),
        has_p1: atomic_i64(0),
        has_p2: atomic_i64(0),
        has_native: atomic_i64(0),
        native_ct: cancel_token(0)
    }
}

pub fn http_cts_cancel_after(cts: HttpCts, ms: int) -> int {
    if atomic_load(cts.active_flag) == 0 { return 0 }
    if ms <= 0 {
        http_cts_cancel_with_reason(cts, 2)
        return 1
    }
    atomic_store(cts.deadline_ns, clock_ns() + ms * 1000000)
    return 0
}

pub fn http_cts_set_byte_budget(cts: HttpCts, max_bytes: int) -> int {
    mut cap = max_bytes
    if cap < 0 { cap = 0 }
    atomic_store(cts.byte_budget, cap)
    return 0
}

pub fn http_cts_set_attempt_budget(cts: HttpCts, max_attempts: int) -> int {
    mut cap = max_attempts
    if cap < 0 { cap = 0 }
    atomic_store(cts.attempt_budget, cap)
    return 0
}

pub fn http_cts_link(mut child: HttpCts, mut p1: HttpCts) -> int {
    child.p1 = p1
    atomic_store(child.has_p1, 1)
    return 0
}

pub fn http_cts_link2(mut child: HttpCts, mut p1: HttpCts, mut p2: HttpCts) -> int {
    child.p1 = p1
    child.p2 = p2
    atomic_store(child.has_p1, 1)
    atomic_store(child.has_p2, 1)
    return 0
}

pub fn http_cts_link_native(mut cts: HttpCts, mut nct: CancelToken) -> int {
    cts.native_ct = nct
    atomic_store(cts.has_native, 1)
    return 0
}

pub fn http_cts_token(mut cts: HttpCts) -> HttpToken {
    return HttpToken { cts: cts }
}

fn http_cts_shutdown_fds(cts: HttpCts) -> int {
    if atomic_load(cts.active_flag) == 0 { return 0 }
    return cts.fd_mu.lock(fds => {
        mut i = 0
        while i < 16 {
            let fd = fds[i]
            if fd >= 0 {
                let _rc = io_shutdown(fd, 2)
                fds[i] = -1
            }
            i += 1
        }
        0
    })
}

fn http_cts_cancel_with_reason(cts: HttpCts, reason: int) -> int {
    if atomic_load(cts.active_flag) == 0 { return 0 }
    let _sw = atomic_cas(cts.state, 0, reason)
    http_cts_shutdown_fds(cts)
    return 1
}

pub fn http_cts_cancel(cts: HttpCts) -> int {
    return http_cts_cancel_with_reason(cts, 1)
}

fn http_cts_reason_depth(cts: HttpCts, depth: int) -> int {
    if depth > 8 || atomic_load(cts.active_flag) == 0 { return 0 }
    let st = atomic_load(cts.state)
    if st != 0 { return st }

    let dl = atomic_load(cts.deadline_ns)
    if dl > 0 && clock_ns() >= dl {
        http_cts_cancel_with_reason(cts, 2)
        return 2
    }

    let bb = atomic_load(cts.byte_budget)
    if bb > 0 && atomic_load(cts.used_bytes) > bb {
        http_cts_cancel_with_reason(cts, 3)
        return 3
    }

    let ab = atomic_load(cts.attempt_budget)
    if ab > 0 && atomic_load(cts.used_attempts) > ab {
        http_cts_cancel_with_reason(cts, 4)
        return 4
    }

    if atomic_load(cts.has_native) != 0 && cts.native_ct.cancel_check() {
        http_cts_cancel_with_reason(cts, 1)
        return 1
    }

    if atomic_load(cts.has_p1) != 0 {
        let r1 = http_cts_reason_depth(cts.p1, depth + 1)
        if r1 != 0 { return r1 }
    }
    if atomic_load(cts.has_p2) != 0 {
        let r2 = http_cts_reason_depth(cts.p2, depth + 1)
        if r2 != 0 { return r2 }
    }
    return 0
}

pub fn http_cts_reason(cts: HttpCts) -> int {
    return http_cts_reason_depth(cts, 0)
}

pub fn http_cts_is_cancelled(cts: HttpCts) -> int {
    if http_cts_reason_depth(cts, 0) != 0 { return 1 }
    return 0
}

fn http_cts_attach_fd_depth(cts: HttpCts, fd: int, depth: int) -> int {
    if fd < 0 || depth > 4 || atomic_load(cts.active_flag) == 0 { return 0 }
    let r = http_cts_reason_depth(cts, 0)
    if r != 0 {
        let _rc = io_shutdown(fd, 2)
        return r
    }
    cts.fd_mu.lock(fds => {
        mut i = 0
        while i < 16 {
            if fds[i] < 0 {
                fds[i] = fd
                break
            }
            i += 1
        }
        0
    })
    let r2 = http_cts_reason_depth(cts, 0)
    if r2 != 0 {
        http_cts_shutdown_fds(cts)
        return r2
    }
    if atomic_load(cts.has_p1) != 0 {
        let rc1 = http_cts_attach_fd_depth(cts.p1, fd, depth + 1)
        if rc1 != 0 { return rc1 }
    }
    if atomic_load(cts.has_p2) != 0 {
        let rc2 = http_cts_attach_fd_depth(cts.p2, fd, depth + 1)
        if rc2 != 0 { return rc2 }
    }
    return 0
}

fn http_cts_detach_fd_depth(cts: HttpCts, fd: int, depth: int) -> int {
    if fd < 0 || depth > 4 || atomic_load(cts.active_flag) == 0 { return 0 }
    cts.fd_mu.lock(fds => {
        mut i = 0
        while i < 16 {
            if fds[i] == fd { fds[i] = -1 }
            i += 1
        }
        0
    })
    if atomic_load(cts.has_p1) != 0 { http_cts_detach_fd_depth(cts.p1, fd, depth + 1) }
    if atomic_load(cts.has_p2) != 0 { http_cts_detach_fd_depth(cts.p2, fd, depth + 1) }
    return 0
}

fn http_cts_charge_bytes_depth(cts: HttpCts, n: int, depth: int) -> int {
    if n <= 0 || depth > 4 || atomic_load(cts.active_flag) == 0 { return 0 }
    let prev = atomic_add(cts.used_bytes, n)
    let bb = atomic_load(cts.byte_budget)
    if bb > 0 && prev + n > bb {
        http_cts_cancel_with_reason(cts, 3)
        return 3
    }
    if atomic_load(cts.has_p1) != 0 {
        let r1 = http_cts_charge_bytes_depth(cts.p1, n, depth + 1)
        if r1 != 0 { return r1 }
    }
    if atomic_load(cts.has_p2) != 0 {
        let r2 = http_cts_charge_bytes_depth(cts.p2, n, depth + 1)
        if r2 != 0 { return r2 }
    }
    return 0
}

fn http_cts_charge_attempt_depth(cts: HttpCts, depth: int) -> int {
    if depth > 4 || atomic_load(cts.active_flag) == 0 { return 0 }
    let prev = atomic_add(cts.used_attempts, 1)
    let ab = atomic_load(cts.attempt_budget)
    if ab > 0 && prev + 1 > ab {
        http_cts_cancel_with_reason(cts, 4)
        return 4
    }
    if atomic_load(cts.has_p1) != 0 {
        let r1 = http_cts_charge_attempt_depth(cts.p1, depth + 1)
        if r1 != 0 { return r1 }
    }
    if atomic_load(cts.has_p2) != 0 {
        let r2 = http_cts_charge_attempt_depth(cts.p2, depth + 1)
        if r2 != 0 { return r2 }
    }
    return 0
}

pub fn http_cts_try_reset(cts: HttpCts) -> int {
    if atomic_load(cts.active_flag) == 0 { return 0 }
    let busy = cts.fd_mu.lock(fds => {
        mut b = 0
        mut i = 0
        while i < 16 {
            if fds[i] >= 0 { b = 1; break }
            i += 1
        }
        b
    })
    if busy != 0 { return 0 }
    atomic_store(cts.state, 0)
    atomic_store(cts.deadline_ns, 0)
    atomic_store(cts.used_bytes, 0)
    atomic_store(cts.used_attempts, 0)
    atomic_store(cts.has_p1, 0)
    atomic_store(cts.has_p2, 0)
    atomic_store(cts.has_native, 0)
    return 1
}

pub fn http_cts_used_bytes(cts: HttpCts) -> int { return atomic_load(cts.used_bytes) }
pub fn http_cts_used_attempts(cts: HttpCts) -> int { return atomic_load(cts.used_attempts) }

pub fn http_tok_is_cancelled(tok: HttpToken) -> int { return http_cts_is_cancelled(tok.cts) }
pub fn http_tok_reason(tok: HttpToken) -> int { return http_cts_reason_depth(tok.cts, 0) }
pub fn http_tok_used_bytes(tok: HttpToken) -> int { return atomic_load(tok.cts.used_bytes) }
pub fn http_tok_used_attempts(tok: HttpToken) -> int { return atomic_load(tok.cts.used_attempts) }

