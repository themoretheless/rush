// Sessions and runs. A run is one piece of work for a worker; a request waits for it, or the client comes back later (a job).
// A session is a chain of processes: the last one holds the values, a cell runs in a fork of it. If the cell succeeds the fork
// becomes the new end of the chain, otherwise it is stopped and nothing has happened.

// ---- runs -------------------------------------------------------------------------------------------
fn U_STATE() -> int { return 0 }     // 1 waits for a worker, 2 works, 3 waits for the user, 4 ended, its answer waits to be fetched
fn U_TOOL() -> int { return 1 }
fn U_RQ() -> int { return 2 }        // request + 1 that waits for it
fn U_WK() -> int { return 3 }
fn U_SE() -> int { return 4 }        // session + 1
fn U_ID() -> int { return 5 }        // text
fn U_MSG() -> int { return 6 }       // text: the request for the worker
fn U_ALLOW() -> int { return 7 }     // lines: rights the model asks for
fn U_ONCE() -> int { return 8 }      // lines: rights the user gave for this run
fn U_NEED() -> int { return 9 }      // lines: rights that are missing, TAB, what needs them
fn U_DIG() -> int { return 10 }      // text: digest of tool and arguments
fn U_T0() -> int { return 11 }
fn U_JOB() -> int { return 12 }      // 1: "running" was answered
fn U_RES() -> int { return 13 }      // text: the answer that nobody has fetched yet
fn U_OUT() -> int { return 14 }      // text: what it printed
fn U_OUTN() -> int { return 15 }     // how much that was altogether
fn U_DID() -> int { return 16 }      // lines: what was done outside
fn U_EXP() -> int { return 17 }      // end of the time for an answer of the user
fn U_ORDER() -> int { return 18 }
fn U_ASIDE() -> int { return 19 }    // 1: runs beside a job of its session and leaves nothing
fn U_BLOB() -> int { return 20 }     // text: pictures as content of the answer, JSON
fn U_ASKS() -> int { return 21 }     // what the question is about: 1 the start, 2 the call of a tool
fn U_ASKED() -> int { return 22 }    // questions so far
fn U_UNDO() -> int { return 23 }     // steps back when this cell has ended
fn U_CODE() -> int { return 24 }     // text: the cell
fn U_WAITER() -> int { return 25 }   // helper + 1 the worker is waiting for
fn U_TEMP() -> int { return 26 }     // text: private folder of a run without a session
fn U_BASED() -> int { return 27 }    // stamp of the revision an edit is based on, 0 = the present one
fn U_DRY() -> int { return 28 }      // 1: an edit that is only tried
fn U_KEPT() -> int { return 29 }     // 1: the worker lives on as the end of the session
fn U_DISK() -> int { return 30 }     // bytes on the disk, of files whose descriptors are closed already
fn U_ARGS() -> int { return 31 }     // text: the arguments of the call
fn U_SENT() -> int { return 32 }     // 1: the client named the session
fn U_FILES() -> int { return 33 }    // files and folders it made or wrote
fn U_SAID() -> int { return 34 }     // text: what the compiler said before the program began (JSON), 0 = it has not begun
fn U_CAME() -> int { return 35 }     // moment of the call
fn U_ALONE() -> int { return 36 }    // moment since when nobody waits for it
fn U_LAST() -> int { return 37 }     // 1: it got the last place, which is for short work when others wait
fn U_COLS() -> int { return 38 }

// ---- sessions ------------------------------------------------------------------------------------------
fn S_ID() -> int { return 1 }        // text
fn S_WK() -> int { return 2 }        // worker + 1 that holds the values
fn S_P1() -> int { return 3 }        // and the three before it, for undo
fn S_USED() -> int { return 6 }
fn S_BUSY() -> int { return 7 }      // run + 1
fn S_NEXT() -> int { return 8 }      // worker + 1, forked ahead for the next cell
fn S_GRANT() -> int { return 9 }     // lines: rights the user gave for this session
fn S_LOG() -> int { return 10 }      // text: its cells
fn S_CELLS() -> int { return 11 }
fn S_LOST() -> int { return 12 }     // 1: the process with the values has gone
fn S_READ() -> int { return 13 }     // lines: what it has read, for questions
fn S_TEMP() -> int { return 14 }     // text: its private folder
fn S_DISK() -> int { return 15 }     // bytes in the private folder, of cells that have ended
fn S_CALLS() -> int { return 16 }    // set by se_mark: 1 a call or job of it waits, works or asks, 2 only an answer waits to be fetched
fn S_COLS() -> int { return 17 }

// Not to be guessed, and never the one of an earlier server: a client that still has an old id is told that it is unknown
fn put_id(mut s: Sys, head: int, mut o: Bytes) {
    put(o, head)
    put(o, 95)
    mut r = bytes_new(16)
    put_random(s, r, 10)
    let letters = "0123456789abcdefghjkmnpqrstvwxyz"
    for i in irange(0, 10) { put(o, letters[r.d[i] & 31]) }
}

fn se_new(mut sv: Server) -> int {
    if se_awake(sv) >= 40 { se_oldest_out(sv) }
    // Texts of sessions without values are small, but not nothing
    if sv.se.live >= 240 {
        se_mark(sv)
        mut old = 0 - 1
        for i in irange(0, sv.se.n) {
            if tb(sv.se, i, 0) != 0 && se_asleep(sv, i) && tb(sv.se, i, S_CALLS()) == 0 { if old < 0 { old = i } else { if tb(sv.se, i, S_USED()) < tb(sv.se, old, S_USED()) { old = i } } }
        }
        if old >= 0 { se_free(sv, old) }
    }
    let e = tb_row(sv.se, 1)
    sv.x.n = 0
    put_id(sv.s, 115, sv.x)
    tb_set(sv.se, e, S_ID(), st_of(sv.st, sv.x))
    tb_set(sv.se, e, S_GRANT(), st_new(sv.st))
    tb_set(sv.se, e, S_LOG(), st_new(sv.st))
    tb_set(sv.se, e, S_READ(), st_new(sv.st))
    tb_set(sv.se, e, S_USED(), sv.now)
    return e
}

fn se_find(sv: Server, id: Bytes) -> int {
    for e in irange(0, sv.se.n) {
        if tb(sv.se, e, 0) != 0 {
            if st_is(sv.st, tb(sv.se, e, S_ID()), id) { return e }
        }
    }
    return 0 - 1
}

// Drops the worker whose number + 1 stands in a column of the session
fn se_let_go(mut sv: Server, e: int, col: int) {
    let w = tb(sv.se, e, col) - 1
    tb_set(sv.se, e, col, 0)
    if w >= 0 { wk_drop(sv, w) }
}

fn se_free(mut sv: Server, e: int) {
    if tb(sv.se, e, 0) == 0 { return }
    se_let_go(sv, e, S_NEXT())
    se_let_go(sv, e, S_WK())
    for i in irange(0, 3) { se_let_go(sv, e, S_P1() + i) }
    door_forget(sv, 0, e + 1, false)
    if tb(sv.se, e, S_TEMP()) > 0 {
        sv.x.n = 0
        st_get(sv.st, tb(sv.se, e, S_TEMP()), sv.x)
        folder_remove(sv.s, sv.x, 0)
    }
    st_free(sv.st, tb(sv.se, e, S_ID()))
    st_free(sv.st, tb(sv.se, e, S_GRANT()))
    st_free(sv.st, tb(sv.se, e, S_LOG()))
    st_free(sv.st, tb(sv.se, e, S_READ()))
    st_free(sv.st, tb(sv.se, e, S_TEMP()))
    tb_drop(sv.se, e)
}

// Ends the processes of a session. Its cells can still be read, and whoever goes on with it is told what happened
fn se_sleep(mut sv: Server, e: int) {
    if tb(sv.se, e, S_CELLS()) == 0 && tb(sv.se, e, S_CALLS()) == 0 { se_free(sv, e) ; return }
    se_let_go(sv, e, S_NEXT())
    se_let_go(sv, e, S_WK())
    for i in irange(0, 3) { se_let_go(sv, e, S_P1() + i) }
    door_forget(sv, 0, e + 1, false)
    if tb(sv.se, e, S_TEMP()) > 0 {
        sv.x.n = 0
        st_get(sv.st, tb(sv.se, e, S_TEMP()), sv.x)
        folder_remove(sv.s, sv.x, 0)
        st_free(sv.st, tb(sv.se, e, S_TEMP()))
        tb_set(sv.se, e, S_TEMP(), 0)
    }
    st_clear(sv.st, tb(sv.se, e, S_GRANT()))
    tb_set(sv.se, e, S_LOST(), 1)
}
// Which sessions have calls. One that waits for a processor is not idle, although nothing works for it yet
fn se_mark(mut sv: Server) {
    for e in irange(0, sv.se.n) { tb_set(sv.se, e, S_CALLS(), 0) }
    for u in irange(0, sv.run.n) {
        let e = tb(sv.run, u, U_SE()) - 1
        if tb(sv.run, u, 0) == 0 || e < 0 { continue }
        if tb(sv.run, u, 0) < 4 { tb_set(sv.se, e, S_CALLS(), 1) } else { if tb(sv.se, e, S_CALLS()) == 0 { tb_set(sv.se, e, S_CALLS(), 2) } }
    }
}
fn se_asleep(sv: Server, e: int) -> bool { return tb(sv.se, e, S_LOST()) == 1 && tb(sv.se, e, S_WK()) == 0 && tb(sv.se, e, S_BUSY()) == 0 }
fn se_awake(sv: Server) -> int {
    mut n = 0
    for e in irange(0, sv.se.n) { if tb(sv.se, e, 0) != 0 && !se_asleep(sv, e) { n += 1 } }
    return n
}

// The session that was idle for the longest time, among those that have something in a column (0 = all with values). One that was
// never continued counts as idle eight times as long: most of them are single questions
fn se_oldest(mut sv: Server, col: int) -> int {
    se_mark(sv)
    mut best = 0 - 1
    mut most = 0 - 1
    for e in irange(0, sv.se.n) {
        if tb(sv.se, e, 0) == 0 || tb(sv.se, e, S_BUSY()) != 0 || se_asleep(sv, e) { continue }
        if col != 0 { if tb(sv.se, e, col) == 0 { continue } }
        if tb(sv.se, e, S_CALLS()) == 1 { continue }
        mut idle = max2(sv.now - tb(sv.se, e, S_USED()), 0)
        if tb(sv.se, e, S_CELLS()) < 2 { idle = idle * 8 }
        if idle > most { most = idle ; best = e }
    }
    return best
}
fn se_oldest_out(mut sv: Server) {
    let e = se_oldest(sv, 0)
    if e >= 0 { se_sleep(sv, e) }
}

// Keeps the number of processes small: first the old values go, then forks that were made ahead, then whole sessions
fn se_trim(mut sv: Server) {
    while sv.wk.live > MAX_WORKERS() - 12 {
        mut e = se_oldest(sv, S_P1() + 2)
        if e >= 0 { se_let_go(sv, e, S_P1() + 2) } else {
            e = se_oldest(sv, S_P1() + 1)
            if e >= 0 { se_let_go(sv, e, S_P1() + 1) } else {
                e = se_oldest(sv, S_P1())
                if e >= 0 { se_let_go(sv, e, S_P1()) } else {
                    e = se_oldest(sv, S_NEXT())
                    if e >= 0 { se_let_go(sv, e, S_NEXT()) } else {
                        e = se_oldest(sv, 0)
                        if e < 0 { return }
                        se_sleep(sv, e)
                    }
                }
            }
        }
    }
}

// The worker becomes the end of the chain
fn se_keep(mut sv: Server, e: int, w: int) {
    se_let_go(sv, e, S_P1() + 2)
    tb_set(sv.se, e, S_P1() + 2, tb(sv.se, e, S_P1() + 1))
    tb_set(sv.se, e, S_P1() + 1, tb(sv.se, e, S_P1()))
    tb_set(sv.se, e, S_P1(), tb(sv.se, e, S_WK()))
    tb_set(sv.se, e, S_WK(), w + 1)
    tb_set(sv.wk, w, 0, 4)
    tb_set(sv.wk, w, W_RUN(), 0)
    tb_set(sv.wk, w, W_SE(), e + 1)
    fd_close(sv.s, tb(sv.wk, w, W_OUT()))
    tb_set(sv.wk, w, W_OUT(), 0 - 1)
}

// Steps back in the chain
fn se_back(mut sv: Server, e: int, steps: int) {
    se_let_go(sv, e, S_NEXT())
    for k in irange(0, steps) {
        se_let_go(sv, e, S_WK())
        tb_set(sv.se, e, S_WK(), tb(sv.se, e, S_P1()))
        tb_set(sv.se, e, S_P1(), tb(sv.se, e, S_P1() + 1))
        tb_set(sv.se, e, S_P1() + 1, tb(sv.se, e, S_P1() + 2))
        tb_set(sv.se, e, S_P1() + 2, 0)
        if tb(sv.se, e, S_CELLS()) > 0 { tb_add(sv.se, e, S_CELLS(), 0 - 1) }
    }
}

// ---- the life of a run --------------------------------------------------------------------------------------
fn run_new(mut sv: Server, r: int, tool: int) -> int {
    let u = tb_row(sv.run, 1)
    sv.op.order += 1
    tb_set(sv.run, u, U_ORDER(), sv.op.order)
    tb_set(sv.run, u, U_TOOL(), tool)
    tb_set(sv.run, u, U_RQ(), r + 1)
    tb_set(sv.run, u, U_CAME(), sv.now)
    sv.x.n = 0
    put_id(sv.s, 106, sv.x)
    tb_set(sv.run, u, U_ID(), st_of(sv.st, sv.x))
    tb_set(sv.run, u, U_MSG(), st_new(sv.st))
    tb_set(sv.run, u, U_ALLOW(), st_new(sv.st))
    tb_set(sv.run, u, U_ONCE(), st_new(sv.st))
    tb_set(sv.run, u, U_NEED(), st_new(sv.st))
    tb_set(sv.run, u, U_OUT(), st_new(sv.st))
    tb_set(sv.run, u, U_DID(), st_new(sv.st))
    tb_set(sv.run, u, U_BLOB(), st_new(sv.st))
    if r >= 0 { tb_set(sv.rq, r, R_RUN(), u + 1) }
    return u
}

fn run_free(mut sv: Server, u: int) {
    if tb(sv.run, u, 0) == 0 { return }
    let e = tb(sv.run, u, U_SE()) - 1
    if e >= 0 {
        if tb(sv.se, e, S_BUSY()) == u + 1 { tb_set(sv.se, e, S_BUSY(), 0) }
        tb_set(sv.se, e, S_USED(), sv.now)
    }
    door_forget(sv, u + 1, 0, tb(sv.run, u, U_KEPT()) == 1)
    if tb(sv.run, u, U_TEMP()) > 0 {
        sv.x.n = 0
        st_get(sv.st, tb(sv.run, u, U_TEMP()), sv.x)
        folder_remove(sv.s, sv.x, 0)
        st_free(sv.st, tb(sv.run, u, U_TEMP()))
    }
    st_free(sv.st, tb(sv.run, u, U_ID()))
    st_free(sv.st, tb(sv.run, u, U_MSG()))
    st_free(sv.st, tb(sv.run, u, U_ALLOW()))
    st_free(sv.st, tb(sv.run, u, U_ONCE()))
    st_free(sv.st, tb(sv.run, u, U_NEED()))
    st_free(sv.st, tb(sv.run, u, U_DIG()))
    st_free(sv.st, tb(sv.run, u, U_RES()))
    st_free(sv.st, tb(sv.run, u, U_OUT()))
    st_free(sv.st, tb(sv.run, u, U_DID()))
    st_free(sv.st, tb(sv.run, u, U_BLOB()))
    st_free(sv.st, tb(sv.run, u, U_CODE()))
    st_free(sv.st, tb(sv.run, u, U_ARGS()))
    st_free(sv.st, tb(sv.run, u, U_SAID()))
    tb_drop(sv.run, u)
}

// May this run begin? The cells of one session run one after the other; beside a job a cell sees the values from before it
fn run_may_start(mut sv: Server, u: int) -> bool {
    if tb(sv.run, u, U_TOOL()) == T_EDIT() {
        // One edit after the other: each sees the files the one before has written
        for i in irange(0, sv.run.n) { if tb(sv.run, i, 0) == 2 && tb(sv.run, i, U_TOOL()) == T_EDIT() { return false } }
    }
    // Two that measure would disturb each other
    if tb(sv.run, u, U_TOOL()) == T_MEASURE() { for i2 in irange(0, sv.run.n) { if tb(sv.run, i2, 0) == 2 && tb(sv.run, i2, U_TOOL()) == T_MEASURE() { return false } } }
    let e = tb(sv.run, u, U_SE()) - 1
    if e < 0 { return true }
    let b = tb(sv.se, e, S_BUSY()) - 1
    if b < 0 || b == u || tb(sv.run, u, U_TOOL()) == T_MEASURE() { return true }
    return tb(sv.run, b, U_JOB()) == 1 && tb(sv.run, b, 0) == 2
}

fn run_start(mut sv: Server, u: int, w: int) {
    let e = tb(sv.run, u, U_SE()) - 1
    if e >= 0 {
        if tb(sv.se, e, S_BUSY()) == 0 || tb(sv.se, e, S_BUSY()) == u + 1 { tb_set(sv.se, e, S_BUSY(), u + 1) } else { tb_set(sv.run, u, U_ASIDE(), 1) }
    }
    tb_set(sv.wk, w, 0, 3)
    tb_set(sv.wk, w, W_RUN(), u + 1)
    tb_set(sv.wk, w, W_SE(), 0)
    tb_set(sv.run, u, U_WK(), w + 1)
    tb_set(sv.run, u, 0, 2)
    tb_set(sv.run, u, U_T0(), sv.now)
    if e >= 0 {
        // Cells before may have removed what they wrote into the private folder
        if tb(sv.se, e, S_DISK()) > 268435456 {
            sv.x.n = 0
            st_get(sv.st, tb(sv.se, e, S_TEMP()), sv.x)
            tb_set(sv.se, e, S_DISK(), folder_blocks(sv.s, sv.x, 2147483648, 0))
        }
    }
    wk_load(sv, w)
    edit_older(sv, u, w)
    sv.t.n = 0
    let at = frame_begin(sv.t, 74)
    st_get(sv.st, tb(sv.run, u, U_MSG()), sv.t)
    frame_end(sv.t, at)
    wk_send(sv, w)
    st_clear(sv.st, tb(sv.run, u, U_MSG()))
    rpc_progress(sv, tb(sv.run, u, U_RQ()) - 1, 1, 0, "working")
}

// The client gave up, or the server ends
fn run_stop(mut sv: Server, u: int) {
    tb_set(sv.run, u, U_RQ(), 0)
    let w = tb(sv.run, u, U_WK()) - 1
    if w >= 0 {
        tb_set(sv.wk, w, W_RUN(), 0)
        wk_unlink(sv, w)
        wk_drop(sv, w)
    }
    run_free(sv, u)
}

fn runs_refuse(mut sv: Server) {
    for u in irange(0, sv.run.n) {
        if tb(sv.run, u, 0) == 1 {
            sv.y.n = 0
            put_str(sv.y, pool_refuses(sv, tb(sv.run, u, U_TOOL())))
            // Never as if nothing had happened: the cell counts on names that are not there any more
            let e = tb(sv.run, u, U_SE()) - 1
            if e >= 0 && sv.y.n == 0 {
                if tb(sv.se, e, S_LOST()) == 1 && tb(sv.se, e, S_WK()) == 0 {
                    put_str(sv.y, "The process with the values of this session has gone, so the cell did not run. The resource rush://session/")
                    st_get(sv.st, tb(sv.se, e, S_ID()), sv.y)
                    put_str(sv.y, " holds its cells: send again what you need, without `session`.")
                }
            }
            if sv.y.n > 0 { run_error(sv, u) }
        }
    }
}

// Ends a run with a sentence (in sv.y) instead of an answer
fn run_error(mut sv: Server, u: int) {
    let r = tb(sv.run, u, U_RQ()) - 1
    if r >= 0 {
        if tb(sv.run, u, U_TOOL()) == T_DOC() { rpc_fail_with(sv, tb(sv.rq, r, R_ID()), 0 - 32603, "", sv.y) } else { tool_error(sv, tb(sv.rq, r, R_ERA()), tb(sv.rq, r, R_ID()), sv.y) }
        rq_free(sv, r)
    }
    run_free(sv, u)
}

// Takes the run away from its worker, which ends unless it is kept
fn run_leave(mut sv: Server, u: int) -> int {
    let w = tb(sv.run, u, U_WK()) - 1
    tb_set(sv.run, u, U_WK(), 0)
    if w >= 0 { tb_set(sv.wk, w, W_RUN(), 0) }
    return w
}

// Puts what the compiler said before the program began into sv.a
fn run_said(mut sv: Server, u: int) {
    mut t = bytes_new(256)
    st_get(sv.st, tb(sv.run, u, U_SAID()), t)
    if t.n == 0 { put_str(t, "{}") }
    json_load(sv.a, t.d, 0, t.n)
}

// The worker has answered; its answer is the value r of sv.w
fn run_done(mut sv: Server, u: int, r: int) {
    let w = tb(sv.run, u, U_WK()) - 1
    wk_out(sv, w)
    let e = tb(sv.run, u, U_SE()) - 1
    run_leave(sv, u)
    if tb(sv.run, u, U_TOOL()) != T_RUN() {
        wk_drop(sv, w)
        if tb(sv.run, u, U_TOOL()) == T_EDIT() { edit_done(sv, u, r) ; return }
        answer_tool(sv, u, r)
        return
    }
    let ok = js_is(sv.w, js_get(sv.w, r, "status"), "ok")
    sv.op.late = 0
    if ok { st_free(sv.st, sv.op.tried) ; sv.op.tried = 0 ; st_free(sv.st, sv.op.wrong) ; sv.op.wrong = 0 }
    if js_is(sv.w, js_get(sv.w, r, "status"), "rejected") {
        sv.x.n = 0
        st_get(sv.st, tb(sv.run, u, U_CODE()), sv.x)
        // `prove` is asked about what could not be proved yet
        st_free(sv.st, sv.op.tried)
        sv.op.tried = st_of(sv.st, sv.x)
        mut first = bytes_new(256)
        let d = js_get(sv.w, r, "diags") + 2
        if js_kind(sv.w, d - 2) == 6 && js_count(sv.w, d - 2) > 0 {
            js_text(sv.w, js_get(sv.w, d, "code"), first) ; put(first, 32)
            js_text(sv.w, js_get(sv.w, d, "msg"), first)
        }
        st_free(sv.st, sv.op.wrong)
        mut clean = bytes_new(256)
        put_plain(clean, first.d, 0, cut_at(first.d, 0, first.n, 200))
        sv.op.wrong = st_of(sv.st, clean)
        for i in irange(0, sv.x.n) { if (i == 0 || sv.x.d[max2(i - 1, 0)] == 10) && run_is(sv.x.d, i, sv.x.n, "test ") { sv.op.late = 1 } }
    }
    if ok && e >= 0 && tb(sv.run, u, U_ASIDE()) == 0 {
        if tb(sv.run, u, U_UNDO()) > 0 {
            wk_drop(sv, w)
            se_back(sv, e, tb(sv.run, u, U_UNDO()))
        } else {
            se_let_go(sv, e, S_NEXT())
            se_keep(sv, e, w)
            tb_set(sv.run, u, U_KEPT(), 1)
            tb_add(sv.se, e, S_CELLS(), 1)
            tb_set(sv.se, e, S_LOST(), 0)
            if st_size(sv.st, tb(sv.se, e, S_LOG())) < 262144 {
                // With the repairs, so that it can be sent again
                sv.x.n = 0
                run_said(sv, u)
                let ran = js_get(sv.a, 0, "code")
                if js_size(sv.a, ran) > 0 && js_size(sv.a, ran) <= CODE_MAX() * 2 { js_text(sv.a, ran, sv.x) } else { st_get(sv.st, tb(sv.run, u, U_CODE()), sv.x) }
                for i in irange(0, sv.x.n) { if sv.x.d[i] == 0 { sv.x.d[i] = 32 } }
                put(sv.x, 10)
                put(sv.x, 0)
                st_add(sv.st, tb(sv.se, e, S_LOG()), sv.x)
            }
        }
    } else {
        wk_drop(sv, w)
    }
    if e >= 0 { tb_set(sv.se, e, S_USED(), sv.now) }
    answer_cell(sv, u, r, "")
    if e >= 0 {
        if tb(sv.se, e, 0) != 0 && tb(sv.se, e, S_WK()) > 0 { se_ahead(sv, e) }
    }
    se_trim(sv)
}

fn signal_name(n: int) -> str {
    if n == 4 { return "ILL" }
    if n == 5 { return "TRAP" }
    if n == 6 { return "ABRT" }
    if n == 8 { return "FPE" }
    if n == 9 { return "KILL" }
    if n == 10 { return "BUS" }
    if n == 11 { return "SEGV" }
    if n == 12 { return "SYS" }
    if n == 13 { return "PIPE" }
    if n == 14 { return "ALRM" }
    if n == 24 { return "XCPU" }
    if n == 25 { return "XFSZ" }
    return ""
}

// The process of a run has ended without an answer. why: the reason if we stopped it; status: how it ended, -1 = unknown
fn run_died(mut sv: Server, u: int, why: int, status: int) {
    run_leave(sv, u)
    mut kind = why
    if status == 256 + 24 || status == 256 + 14 { kind = WHY_TIME() }
    if status == 256 + 25 { kind = WHY_DISK() }
    if tb(sv.run, u, U_TOOL()) == T_EDIT() && tb(sv.run, u, U_SAID()) > 0 && why != WHY_CANCEL() { edit_done(sv, u, 0 - 1) ; return }
    if tb(sv.run, u, U_TOOL()) != T_RUN() {
        sv.y.n = 0
        if why_place_end(kind, sv.y) { } else if kind == WHY_TIME() { put_str(sv.y, "The work took longer than its limit and was stopped. Ask for less at once (a target, fewer cases), or run it as a cell.") } else {
            if kind == WHY_ALL() { put_str(sv.y, "All work together needed more than ") ; put_int(sv.y, sv.op.all / 1048576) ; put_str(sv.y, " MB of memory, and this was the largest part, so it was stopped. Run less at the same time.") } else { if kind == WHY_MEMORY() { put_str(sv.y, "The work needed more than ") ; put_int(sv.y, sv.op.mem / 1048576) ; put_str(sv.y, " MB of memory and was stopped. Ask for less at once.") } else {
                put_str(sv.y, "The compiler process ended without an answer")
                put_end(status, sv.y)
                put_str(sv.y, ". That is a mistake of the toolchain, not of your code; nothing was changed. Repeat the call; if it fails again, make the input smaller.")
            } }
        }
        run_error(sv, u)
        return
    }
    sv.y.n = 0
    if why_place_end(kind, sv.y) { answer_cell(sv, u, 0 - 1, "timeout") ; return }
    if kind == WHY_TIME() {
        put_str(sv.y, "The cell was stopped at its limit of ") ; put_int(sv.y, sv.op.time / 1000000000) ; put_str(sv.y, " seconds; the values of the session are as before it. Do less in one cell, or keep results in the session step by step.")
        answer_cell(sv, u, 0 - 1, "timeout")
        return
    }
    // A trap for the answer: kind, place, text
    j_obj(sv.y)
    mut msg = bytes_new(256)
    if kind == WHY_MEMORY() || kind == WHY_ALL() {
        j_kstr(sv.y, "kind", "memory")
        if kind == WHY_ALL() { put_str(msg, "all cells, sessions and programs together used more than ") ; put_int(msg, sv.op.all / 1048576) ; put_str(msg, " MB of memory; this one was the largest and was stopped") }
        else { put_str(msg, "the cell and its programs used more than ") ; put_int(msg, sv.op.mem / 1048576) ; put_str(msg, " MB of memory and was stopped") }
    } else {
        if kind == WHY_FLOOD() {
            j_kstr(sv.y, "kind", "output")
            put_str(msg, "the cell printed more than 1 GB and was stopped")
        } else {
            mut word = "crash"
            mut text = "the process of the cell ended without an answer"
            if kind == WHY_DISK() { word = "disk" ; text = "the cell wrote too much and was stopped" }
            if kind == WHY_BROKEN() { word = "broken" ; text = "the process of the cell sent something that is no message and was stopped" }
            if kind == WHY_FORK() { word = "fork" ; text = "the process of the cell made another process, which no cell may do; both were stopped. Programs start with proc.run" }
            j_kstr(sv.y, "kind", word)
            put_str(msg, text)
            if kind == WHY_DISK() { put_str(msg, ": the limits are ") ; put_int(msg, sv.op.disk / 1048576) ; put_str(msg, " MB, of them ") ; put_int(msg, sv.op.disk / 4194304) ; put_str(msg, " MB in fs.temp_dir(), and 1 GB for a file") }
            if kind < WHY_BROKEN() { put_end(status, msg) }
        }
    }
    j_kstr(sv.y, "at", "cell")
    j_kall(sv.y, "msg", msg)
    j_end(sv.y)
    answer_cell(sv, u, 0 - 1, "trap")
}

// Reasons that are not the fault of the code
fn why_place_end(kind: int, mut o: Bytes) -> bool {
    if kind == WHY_COMPILE() { put_str(o, "The compiler did not finish: 20 seconds of processor time. That is a mistake of the toolchain, not of your code; nothing ran and nothing was changed. Say the step in another way: shorter functions, types written down, fewer calls inside of each other.") ; return true }
    if kind == WHY_ALONE() { put_str(o, "This job was stopped: nobody had asked about it for a minute, and other calls waited for its place. The values of its session are as before it.") ; return true }
    if kind == WHY_LAST() { put_str(o, "This work was stopped after 20 seconds: all other places were taken, and the last one is for short work while others wait. The values of its session are as before it. `dev.jobs()` lists what runs; `run` with `stop` ends one.") ; return true }
    return false
}

fn put_end(status: int, mut o: Bytes) {
    if status < 0 { return }
    if status >= 256 {
        put_str(o, " (signal ")
        if len(signal_name(status - 256)) > 0 { put_str(o, signal_name(status - 256)) } else { put_int(o, status - 256) }
        put(o, 41)
        return
    }
    put_str(o, " (exit ") ; put_int(o, status) ; put(o, 41)
}

// ---- time and memory -----------------------------------------------------------------------------------------------
// What a run has taken: its own process and the programs it has started, with what these have started
fn run_memory(mut sv: Server, u: int, w: int) -> int {
    mut sum = max2(proc_memory(sv.s, tb(sv.wk, w, W_PID())), 0)
    for h in irange(0, sv.hp.n) { if tb(sv.hp, h, 0) != 0 && tb(sv.hp, h, H_KIND()) == 3 && tb(sv.hp, h, H_RUN()) == u + 1 { sum += group_memory(sv, tb(sv.hp, h, H_PID())) } }
    return sum
}
fn group_memory(mut sv: Server, group: int) -> int {
    if group <= 1 { return 0 }
    proc_list(sv.s, 2, group, sv.l)
    mut sum = 0
    for i in irange(0, sv.l.n) { if sv.l.d[i] > 1 { sum += max2(proc_memory(sv.s, sv.l.d[i]), 0) } }
    return sum
}

// Everybody below the server together. Who holds values and does nothing gives way first, then the largest cell
fn all_watch(mut sv: Server) {
    for round in irange(0, 64) {
        mut sum = max2(proc_memory(sv.s, sv.zy.pid), 0)
        mut most = 0 - 1
        mut worst = 0 - 1
        mut idle = 0 - 1
        mut held = 0 - 1
        for w in irange(0, sv.wk.n) {
            let state = tb(sv.wk, w, 0)
            if state == 0 || tb(sv.wk, w, W_PID()) <= 0 { continue }
            let n = max2(proc_memory(sv.s, tb(sv.wk, w, W_PID())), 0)
            sum += n
            if state == 3 && n > most { most = n ; worst = w }
            if state == 4 && n > held {
                for e in irange(0, sv.se.n) { if tb(sv.se, e, 0) != 0 && tb(sv.se, e, S_WK()) == w + 1 && tb(sv.se, e, S_BUSY()) == 0 { held = n ; idle = e } }
            }
        }
        for h in irange(0, sv.hp.n) {
            if tb(sv.hp, h, 0) == 0 || tb(sv.hp, h, H_KIND()) != 3 { continue }
            let n2 = group_memory(sv, tb(sv.hp, h, H_PID()))
            sum += n2
            let u = tb(sv.hp, h, H_RUN()) - 1
            if n2 > most { most = n2 ; worst = if u >= 0 { tb(sv.run, u, U_WK()) - 1 } else { 0 - 2 - h } }
        }
        if sum <= sv.op.all { return }
        // An idle session of a few megabytes does not help
        if idle >= 0 && held > 16777216 { se_mark(sv) ; se_sleep(sv, idle) } else {
            if worst == 0 - 1 { return }
            // A program that outlives its cell
            if worst < 0 { help_drop(sv, 0 - 2 - worst) } else { wk_kill(sv, worst, WHY_ALL()) }
        }
    }
}

// Looks at everything that has a limit. Returns the moment of the next look in ns from now, -1 = nothing to watch
fn run_watch(mut sv: Server) -> int {
    mut next = 0 - 1
    for u in irange(0, sv.run.n) {
        let state = tb(sv.run, u, 0)
        let r = tb(sv.run, u, U_RQ()) - 1
        if (state == 1 || state == 2) && r >= 0 {
            let left = tb(sv.rq, r, R_WAIT()) - sv.now
            if left <= 0 {
                answer_running(sv, u)
                // Non-cell requests end here, including their worker.
                if tb(sv.run, u, 0) == 0 { continue }
            } else { next = sooner(next, left) }
        }
        if state == 2 {
            let w = tb(sv.run, u, U_WK()) - 1
            let age = sv.now - tb(sv.run, u, U_T0())
            if age > sv.op.time { wk_kill(sv, w, WHY_TIME()) } else if age > COMPILE_TIME() / sv.op.hurry && run_hangs(sv, u, w) { wk_kill(sv, w, WHY_COMPILE()) } else {
                if run_memory(sv, u, w) > sv.op.mem { wk_kill(sv, w, WHY_MEMORY()) } else {
                    if tb(sv.run, u, U_OUTN()) > 1073741824 { wk_kill(sv, w, WHY_FLOOD()) } else {
                        if disk_full(sv, u) { wk_kill(sv, w, WHY_DISK()) } else { next = sooner(next, 10000000) }
                    }
                }
            }
        }
        if state == 3 {
            let rest = tb(sv.run, u, U_EXP()) - sv.now
            if rest <= 0 { run_silent(sv, u) } else { next = sooner(next, rest) }
        }
        if state == 4 && sv.now - tb(sv.run, u, U_EXP()) > 0 { run_free(sv, u) }
    }
    for e in irange(0, sv.se.n) {
        if tb(sv.se, e, 0) != 0 && tb(sv.se, e, S_BUSY()) == 0 && sv.now - tb(sv.se, e, S_USED()) > 1800000000000 && !se_asleep(sv, e) {
            se_mark(sv)
            if tb(sv.se, e, S_CALLS()) != 1 { se_sleep(sv, e) }
        }
    }
    mut programs = false
    for h in irange(0, sv.hp.n) { if tb(sv.hp, h, 0) != 0 && tb(sv.hp, h, H_KIND()) == 3 { programs = true } }
    if programs || runs_in(sv, 2) > 0 { all_watch(sv) ; next = sooner(next, 10000000) }
    if sv.se.live > 0 { next = sooner(next, 60000000000) }
    places_watch(sv)
    return next
}

// Processor time of the compiler for one call. A proof is asked for with a budget and has the time of its call
fn COMPILE_TIME() -> int { return 20000000000 }
fn run_hangs(mut sv: Server, u: int, w: int) -> bool {
    return tb(sv.run, u, U_SAID()) == 0 && tb(sv.run, u, U_TOOL()) != T_PROVE() && proc_cpu(sv.s, tb(sv.wk, w, W_PID())) > COMPILE_TIME() / sv.op.hurry
}

// When all places are taken and somebody waits: a job that nobody has asked about for a minute gives way, then the run in the last place
// after 20 seconds; and when everybody who works is at it for 10 seconds, who waits is told so instead of being kept
fn places_watch(mut sv: Server) {
    if runs_in(sv, 1) == 0 || runs_going(sv) < places(sv) { return }
    let second = 1000000000 / sv.op.hurry
    mut waits = false
    mut alone = 0 - 1
    mut last = 0 - 1
    mut young = false
    for u in irange(0, sv.run.n) {
        let state = tb(sv.run, u, 0)
        if state == 1 && run_may_start(sv, u) { waits = true }
        if state != 2 || run_waits(sv, u) { continue }
        let age = sv.now - tb(sv.run, u, U_T0())
        if age < 10 * second { young = true }
        if tb(sv.run, u, U_LAST()) == 1 && age > 20 * second { last = u }
        if tb(sv.run, u, U_JOB()) == 1 && tb(sv.run, u, U_RQ()) == 0 && sv.now - tb(sv.run, u, U_ALONE()) > 60 * second {
            if alone < 0 { alone = u } else if tb(sv.run, u, U_ALONE()) < tb(sv.run, alone, U_ALONE()) { alone = u }
        }
    }
    if !waits { return }
    if alone >= 0 { wk_kill(sv, tb(sv.run, alone, U_WK()) - 1, WHY_ALONE()) ; return }
    if last >= 0 { wk_kill(sv, tb(sv.run, last, U_WK()) - 1, WHY_LAST()) ; return }
    if young { return }
    for k in irange(0, sv.run.n) {
        if tb(sv.run, k, 0) == 1 && tb(sv.run, k, U_RQ()) > 0 && run_may_start(sv, k) { sv.y.n = 0 ; put_busy(sv, sv.y) ; run_error(sv, k) }
    }
}

// Who takes the places, and how one becomes free
fn put_busy(mut sv: Server, mut o: Bytes) {
    put_str(o, "The server is busy and nothing of this call ran: its ") ; put_int(o, places(sv)) ; put_str(o, " places are taken by ")
    mut n = 0
    mut id = bytes_new(16)
    for u in irange(0, sv.run.n) {
        if tb(sv.run, u, 0) != 2 || run_waits(sv, u) { continue }
        if n > 0 { put_str(o, ", ") }
        n += 1
        id.n = 0
        st_get(sv.st, tb(sv.run, u, U_ID()), id)
        put(o, 96) ; put_slice(o, id.d, 0, id.n) ; put(o, 96) ; put_str(o, " (") ; put_int(o, (sv.now - tb(sv.run, u, U_T0())) / 1000000000) ; put_str(o, " s")
        if tb(sv.run, u, U_SAID()) == 0 { put_str(o, ", still compiling") }
        put(o, 41)
    }
    put_str(o, ". End one with `run` and `stop: ") ; put(o, 34) ; put_slice(o, id.d, 0, id.n) ; put(o, 34) ; put_str(o, "`, or repeat the call when one has ended.")
}

// The run with this id, -1 = none
fn run_find(sv: Server, id: Bytes) -> int {
    for u in irange(0, sv.run.n) { if tb(sv.run, u, 0) != 0 { if st_is(sv.st, tb(sv.run, u, U_ID()), id) { return u } } }
    return 0 - 1
}

// Somebody asked for the end of a run. Who waits for it is told; the values of its session are as before it
fn run_halt(mut sv: Server, u: int) {
    let r = tb(sv.run, u, U_RQ()) - 1
    if r >= 0 {
        sv.y.n = 0
        put_str(sv.y, "This work was stopped by another call (`stop`). The values of its session are as before it.")
        tool_error(sv, tb(sv.rq, r, R_ERA()), tb(sv.rq, r, R_ID()), sv.y)
        rq_free(sv, r)
    }
    run_stop(sv, u)
}

fn sooner(a: int, b: int) -> int {
    if a < 0 { return b }
    if b < 0 { return a }
    return min2(a, b)
}

// Nobody answered the question
fn run_silent(mut sv: Server, u: int) {
    let r = tb(sv.run, u, U_RQ()) - 1
    if r >= 0 {
        tb_set(sv.rq, r, 0, 1)
        run_denied(sv, u, "Nobody answered the question.")
        return
    }
    run_stop(sv, u)
}

// ---- rights before the start ------------------------------------------------------------------------------------------
// The worker says what the cell is going to open. It only decides what is asked
fn run_needs(mut sv: Server, u: int, list: int) {
    st_clear(sv.st, tb(sv.run, u, U_NEED()))
    mut wish = bytes_new(256)
    mut why = bytes_new(128)
    if js_kind(sv.w, list) == 6 {
        mut k = list + 2
        mut n = 0
        while k < js_next(sv.w, list) && n < 64 {
            let t = js_get(sv.w, k, "right")
            sv.x.n = 0
            js_text(sv.w, t, sv.x)
            wish.n = 0
            why.n = 0
            // Tools of other servers are asked for when they are called, with what they get
            if !run_is(sv.x.d, 0, sv.x.n, "mcp") && door_wish(sv, sv.x.d, 0, sv.x.n, wish, why) {
                why.n = 0
                js_text(sv.w, js_get(sv.w, k, "why"), why)
                if !why_place(why) { why.n = 0 }
                need_put(sv, u, wish, why)
            }
            k = js_next(sv.w, k)
            n += 1
        }
    }
    if tb(sv.run, u, U_TOOL()) != T_RUN() {
        // Tests never ask: what is missing is skipped
        run_go_on(sv, u)
        return
    }
    // What the model asks for is asked for too: a path that is known only at run time is named there
    sv.z.n = 0
    st_get(sv.st, tb(sv.run, u, U_ALLOW()), sv.z)
    mut from = 0
    for i in irange(0, sv.z.n) {
        if sv.z.d[i] == 10 {
            wish.n = 0
            why.n = 0
            put_slice(wish, sv.z.d, from, i - from)
            if right_kind(wish.d, 0, wish.n) != RK_MCP() { need_put(sv, u, wish, why) }
            from = i + 1
        }
    }
    if st_size(sv.st, tb(sv.run, u, U_NEED())) == 0 { run_go_on(sv, u) ; return }
    if rights_closed(sv) { run_denied(sv, u, closed_why(sv)) ; return }
    // More than eight places are not read by anybody
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_NEED()), sv.x)
    mut places = 0
    for i in irange(0, sv.x.n) { if sv.x.d[i] == 10 { places += 1 } }
    if places > 8 { run_denied(sv, u, "A question to the user has at most eight places, and this cell needs more. Name a folder instead of its files, or divide the work.") ; return }
    tb_set(sv.run, u, U_ASKS(), 1)
    run_ask(sv, u)
}

// Is this a place in a text, as cell:3:14 or geo.rush:7:1? What a worker says is shown to a person, so nothing else is taken over
fn why_place(d: Bytes) -> bool {
    mut colons = 0
    mut digits = 0
    if d.n == 0 || d.n > 60 { return false }
    for i in irange(0, d.n) {
        let c = d.d[i]
        if c == 58 { if i == 0 || (colons > 0 && digits == 0) { return false } ; colons += 1 ; digits = 0 } else {
            if colons == 0 { if !word_sign(c) && c != 46 && c != 47 && c != 45 { return false } } else { if !is_num(c) { return false } ; digits += 1 }
        }
    }
    return colons >= 1 && colons <= 2 && digits > 0
}

// Adds a right to the missing ones unless it is given or is there already
fn need_put(mut sv: Server, u: int, wish: Bytes, why: Bytes) {
    if door_granted(sv, u, wish) { return }
    let h = tb(sv.run, u, U_NEED())
    mut t = bytes_new(256)
    st_get(sv.st, h, t)
    mut from = 0
    for i in irange(0, t.n) {
        if t.d[i] == 10 { from = i + 1 }
        if t.d[i] == 9 && i - from == wish.n {
            if same_run(t.d, from, wish.d, 0, wish.n) { return }
        }
    }
    if t.n > 16384 { return }
    t.n = 0
    put_slice(t, wish.d, 0, wish.n)
    put(t, 9)
    put_slice(t, why.d, 0, why.n)
    put(t, 10)
    st_add(sv.st, h, t)
}

// Tells the worker to go on; the missing rights stand behind the "ok"
fn run_go_on(mut sv: Server, u: int) {
    let w = tb(sv.run, u, U_WK()) - 1
    tb_set(sv.run, u, 0, 2)
    tb_set(sv.run, u, U_ASKS(), 0)
    sv.t.n = 0
    let at = frame_begin(sv.t, 65)
    put_str(sv.t, "ok")
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_NEED()), sv.x)
    mut field = true
    for i in irange(0, sv.x.n) {
        if field && (i == 0 || sv.x.d[i - 1] == 10) { put(sv.t, 0) }
        if sv.x.d[i] == 9 { field = false }
        if field { put(sv.t, sv.x.d[i]) }
        if sv.x.d[i] == 10 { field = true }
    }
    frame_end(sv.t, at)
    wk_send(sv, w)
}

// The question to the user, from our own records
fn put_question(mut sv: Server, u: int, mut o: Bytes) {
    put_str(o, "Rush: the model wants to run a program that")
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_NEED()), sv.x)
    mut from = 0
    mut tab = 0
    mut out = false
    for i in irange(0, sv.x.n) {
        if sv.x.d[i] == 9 { tab = i }
        if sv.x.d[i] == 10 {
            put(o, 10)
            put_str(o, "  ")
            let k = right_kind(sv.x.d, from, tab)
            put_wish(sv, k, sv.x.d, from, tab, o)
            if i > tab + 1 { put_str(o, "  (") ; put_slice(o, sv.x.d, tab + 1, i - tab - 1) ; put(o, 41) }
            if k >= 2 && k <= 7 && k != 6 { out = true }
            from = i + 1
        }
    }
    let e = tb(sv.run, u, U_SE()) - 1
    if e >= 0 && out {
        if st_size(sv.st, tb(sv.se, e, S_READ())) > 0 {
            sv.x.n = 0
            st_get(sv.st, tb(sv.se, e, S_READ()), sv.x)
            put(o, 10)
            put_str(o, "In this session it has read: ")
            put_commas(sv.x, 12, o)
            put(o, 10)
            put_str(o, "It can send what it has read to these places.")
        }
    }
    put(o, 10)
    put_str(o, "Allow?")
}

// The first `most` lines of a text, separated by commas
fn put_commas(lines: Bytes, most: int, mut o: Bytes) {
    mut from = 0
    mut n = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            if n < most {
                if n > 0 { put_str(o, ", ") }
                put_plain(o, lines.d, from, i - from)
            }
            n += 1
            from = i + 1
        }
    }
    if n > most { put_str(o, " and ") ; put_int(o, n - most) ; put_str(o, " more") }
}

// What a right allows, as part of a sentence
fn put_wish(mut sv: Server, k: int, d: u8_buf, at: int, last: int, mut o: Bytes) {
    let a = at + len(right_word(k)) + 1
    mut t = bytes_new(128)
    if a < last { put_right(sv.pl, d, at, last, t) }
    let folder = d[last - 1] == 47
    let from = len(right_word(k)) + 1
    if k == 1 && folder { put_str(o, "reads files below ") }
    if k == 1 && !folder { put_str(o, "reads ") }
    if k == 2 && folder { put_str(o, "writes files below ") }
    if k == 2 && !folder { put_str(o, "writes ") }
    if k == 3 { put_str(o, "connects to ") }
    if k == 4 { put_str(o, "accepts connections on port ") }
    if k == 5 { put_str(o, "starts the program ") }
    if k == 6 { put_str(o, "reads the environment variable ") }
    if k == 7 { put_str(o, "calls the tool ") }
    if k == 8 { put_str(o, "changes source files of the project") }
    if k == 9 { put_str(o, "changes the packages of the project") }
    if k < 8 { put_slice(o, t.d, from, t.n - from) }
    if k == 5 { put_str(o, ", which can do everything you can do") }
    if k == 6 { put_str(o, " (the model will see its value)") }
}

fn need_has(mut sv: Server, u: int, kind: int) -> bool {
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_NEED()), sv.x)
    mut from = 0
    for i in irange(0, sv.x.n) {
        if sv.x.d[i] == 9 { if right_kind(sv.x.d, from, i) == kind { return true } }
        if sv.x.d[i] == 10 { from = i + 1 }
    }
    return false
}

// Programs and packages are allowed for one cell only, whatever a client answers
fn need_brief(mut sv: Server, u: int) -> bool { return need_has(sv, u, RK_PROC()) || need_has(sv, u, RK_DEPS()) }

// Puts the question before the user; its text is in sv.y. brief: "for this session" is no possible answer
fn run_ask(mut sv: Server, u: int) {
    let r = tb(sv.run, u, U_RQ()) - 1
    if rights_closed(sv) { run_denied(sv, u, closed_why(sv)) ; return }
    if r < 0 { run_denied(sv, u, "Nobody waits for this cell, so nobody can be asked.") ; return }
    if tb(sv.rq, r, R_ASK()) == 0 { run_denied(sv, u, "This client cannot ask the user.") ; return }
    if tb(sv.run, u, U_ASKED()) >= 4 { run_denied(sv, u, "There were already four questions for this cell.") ; return }
    mut brief = false
    if tb(sv.run, u, U_ASKS()) == 1 {
        sv.y.n = 0
        put_question(sv, u, sv.y)
        brief = need_brief(sv, u)
        mut asked = bytes_new(400)
        for c in irange(0, min2(sv.y.n, 400)) { if sv.y.d[c] == 10 { put_str(asked, "; ") } else if !(sv.y.d[c] == 32 && c > 0 && sv.y.d[max2(c - 1, 0)] <= 32) { put(asked, sv.y.d[c]) } }
        st_free(sv.st, sv.op.asked)
        sv.op.asked = st_of(sv.st, asked)
    } else { brief = true }
    tb_add(sv.run, u, U_ASKED(), 1)
    tb_set(sv.run, u, 0, 3)
    tb_set(sv.run, u, U_EXP(), sv.now + 600000000000)
    let id = tb(sv.rq, r, R_ID())
    if tb(sv.rq, r, R_ERA()) == 1 {
        rpc_answer(sv, 1, id)
        j_kstr(sv.o, "resultType", "input_required")
        j_key(sv.o, "inputRequests")
        j_obj(sv.o)
        j_key(sv.o, "grant")
        j_obj(sv.o)
        put_form(sv, brief)
        j_end(sv.o)
        j_end(sv.o)
        j_key(sv.o, "requestState")
        mut state = bytes_new(256)
        put_state(sv, u, state)
        j_quote(sv.o, state.d, 0, state.n)
        j_key(sv.o, "_meta")
        j_obj(sv.o)
        j_mcp(sv.o, "serverInfo")
        rpc_info(sv.o)
        j_end(sv.o)
        j_end(sv.o)
        j_end(sv.o)
        rpc_send(sv)
        rq_free(sv, r)
        tb_set(sv.run, u, U_RQ(), 0)
        return
    }
    if tb(sv.rq, r, R_ERA()) == 2 { cli_ask(sv, u, brief) ; return }
    sv.net.srv += 1
    tb_set(sv.rq, r, R_SRV(), sv.net.srv)
    tb_set(sv.rq, r, 0, 2)
    sv.o.n = 0
    j_obj(sv.o)
    j_kstr(sv.o, "jsonrpc", "2.0")
    mut name = bytes_new(32)
    put_str(name, "srv-") ; put_int(name, sv.net.srv)
    j_kall(sv.o, "id", name)
    put_form(sv, brief)
    j_end(sv.o)
    rpc_send(sv)
}

// method and params of a question whose text is in sv.y
fn put_form(mut sv: Server, brief: bool) {
    j_kstr(sv.o, "method", "elicitation/create")
    j_key(sv.o, "params")
    j_obj(sv.o)
    j_kstr(sv.o, "mode", "form")
    j_kall(sv.o, "message", sv.y)
    j_key(sv.o, "requestedSchema")
    j_obj(sv.o)
    j_kstr(sv.o, "type", "object")
    j_key(sv.o, "properties")
    j_obj(sv.o)
    j_key(sv.o, "grant")
    j_obj(sv.o)
    j_kstr(sv.o, "type", "string")
    j_kstr(sv.o, "title", "Allow?")
    j_key(sv.o, "enum")
    j_arr(sv.o)
    j_str(sv.o, "no")
    j_str(sv.o, "once")
    if !brief { j_str(sv.o, "for this session") }
    j_shut(sv.o)
    j_kstr(sv.o, "default", "no")
    j_end(sv.o)
    j_end(sv.o)
    j_key(sv.o, "required")
    j_arr(sv.o) ; j_str(sv.o, "grant") ; j_shut(sv.o)
    j_end(sv.o)
    j_end(sv.o)
}

// v1.RUN.EXPIRY.DIGEST.MAC: the client carries it back unchanged. The digest binds it to the arguments of the call
fn put_state(mut sv: Server, u: int, mut o: Bytes) {
    put_str(o, "v1.")
    st_get(sv.st, tb(sv.run, u, U_ID()), o)
    put(o, 46)
    put_int(o, tb(sv.run, u, U_EXP()) / 1000000)
    put(o, 46)
    st_get(sv.st, tb(sv.run, u, U_DIG()), o)
    put(o, 46)
    put_int(o, tb(sv.run, u, U_ASKED()))
    mut mac = bytes_new(32)
    hmac256(sv.s, sv.tx.key, o.d, 0, o.n, mac)
    put(o, 46)
    put_hexes(o, mac.d, 0, 16)
}

// The run that waits for the answer to the question of this state, -1 when the state is forged, too old or used
fn state_run(mut sv: Server, state: Bytes, dig: Bytes) -> int {
    for u in irange(0, sv.run.n) {
        if tb(sv.run, u, 0) == 3 && tb(sv.run, u, U_RQ()) == 0 && sv.now < tb(sv.run, u, U_EXP()) {
            mut want = bytes_new(256)
            put_state(sv, u, want)
            // Every byte is compared, so the time says nothing
            mut diff = want.n ^ state.n
            for i in irange(0, want.n) { diff = bor(diff, want.d[i] ^ state.d[i % max2(state.n, 1)]) }
            if diff == 0 && st_is(sv.st, tb(sv.run, u, U_DIG()), dig) { return u }
        }
    }
    return 0 - 1
}

// The answer of the user: the value `res` of sv.q, { action, content }
fn run_answered(mut sv: Server, u: int, res: int) {
    if u < 0 { return }
    if tb(sv.run, u, 0) != 3 { return }
    let g = js_get(sv.q, js_get(sv.q, res, "content"), "grant")
    mut yes = 0
    if js_is(sv.q, js_get(sv.q, res, "action"), "accept") {
        if js_is(sv.q, g, "once") { yes = 1 }
        if js_is(sv.q, g, "for this session") { yes = 2 }
    }
    run_decided(sv, u, yes)
}

// yes: 0 no, 1 once, 2 for the session
fn run_decided(mut sv: Server, u: int, yes: int) {
    if tb(sv.run, u, U_ASKS()) == 2 { tb_set(sv.run, u, 0, 2) ; tb_set(sv.run, u, U_ASKS(), 0) ; im_decided(sv, u, yes > 0) ; return }
    if yes == 0 { run_denied(sv, u, "The user said no. Do not ask for the same again; go on without it or explain why it is needed.") ; return }
    let e = tb(sv.run, u, U_SE()) - 1
    mut to = tb(sv.run, u, U_ONCE())
    if yes == 2 && e >= 0 && !need_brief(sv, u) { to = tb(sv.se, e, S_GRANT()) }
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_NEED()), sv.x)
    mut from = 0
    for i in irange(0, sv.x.n) {
        if sv.x.d[i] == 9 { st_put(sv.st, to, sv.x.d, from, i - from) ; st_byte(sv.st, to, 10) }
        if sv.x.d[i] == 10 { from = i + 1 }
    }
    st_clear(sv.st, tb(sv.run, u, U_NEED()))
    run_go_on(sv, u)
}

// Ends a cell that may not run; its missing rights are in U_NEED
fn run_denied(mut sv: Server, u: int, why: str) {
    let w = run_leave(sv, u)
    if w >= 0 { wk_unlink(sv, w) ; wk_drop(sv, w) }
    sv.y.n = 0
    if need_has(sv, u, RK_WRITE()) { put_str(sv.y, "A picture or a text needs no file and no right to reach you: make it the value of the cell (its last expression), for example `img`. ") }
    put_str(sv.y, why)
    answer_cell(sv, u, 0 - 1, "denied")
}
