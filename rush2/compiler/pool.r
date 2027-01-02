// The processes below the server. The server starts one zygote; a base is a locked child of it that has read the project; every
// piece of work gets a fork of the base, or of the process that holds the values of its session.
//
// Messages in both directions: one byte for the kind, four for the length, the bytes. Kinds to a worker: H new head (zygote),
// K fork with a token, F a file of the project, G a file that is gone, J a request, A an answer of the door, R how did a child end.
// Kinds from a worker: J a message, Q a question to the door, B a picture. Nothing of it is believed.

// ---- workers --------------------------------------------------------------------------------------
fn W_STATE() -> int { return 0 }     // 1 forked, has not spoken; 2 ready; 3 works for a run; 4 holds the values of a session; 5 ended, its parent is asked why
fn W_PID() -> int { return 1 }
fn W_UID() -> int { return 2 }       // the number of the process that is never used again
fn W_SOCK() -> int { return 3 }
fn W_OUT() -> int { return 4 }       // where its printed text arrives
fn W_IN() -> int { return 5 }        // text: bytes that are no whole message yet
fn W_OB() -> int { return 6 }        // text: bytes that did not fit into the socket
fn W_RUN() -> int { return 7 }       // run + 1
fn W_PAR() -> int { return 8 }       // the worker it was forked from + 1, 0 = the zygote, -1 = that one is gone
fn W_SE() -> int { return 9 }        // session + 1 whose next cell it will run, or whose values it holds
fn W_SEEN() -> int { return 10 }     // stamp of the project it has read
fn W_SER() -> int { return 11 }      // number of this use of the row
fn W_T0() -> int { return 12 }
fn W_HELD() -> int { return 13 }     // the end of a pair of sockets that was sent to it. The system throws away what is in a local socket that is
                                     // on its way and that nobody else holds (its search for lost sockets forgets where it is going), so we
                                     // hold it until the worker has spoken again
fn W_COLS() -> int { return 14 }

fn WHY_CANCEL() -> int { return 1 }
fn WHY_TIME() -> int { return 2 }
fn WHY_MEMORY() -> int { return 3 }
fn WHY_BROKEN() -> int { return 4 }
fn WHY_FLOOD() -> int { return 5 }
fn WHY_DISK() -> int { return 6 }
fn WHY_FORK() -> int { return 7 }
fn WHY_ALL() -> int { return 8 }     // all together took too much, and this was the largest

fn WHY_COMPILE() -> int { return 9 } // the compiler came to no end
fn WHY_ALONE() -> int { return 10 }  // a job that nobody asked about, and others wait for its place
fn WHY_LAST() -> int { return 11 }  // it had the place for short work

fn MAX_WORKERS() -> int { return 60 }
// Limits of a cell unless the person who starts the server gives others
fn CELL_MEMORY() -> int { return 2147483648 }
fn ALL_MEMORY() -> int { return 17179869184 }       // all cells, sessions and programs of cells together, or a quarter of the machine if that is less
fn CELL_DISK() -> int { return 4294967296 }        // what a cell may write; a quarter of it in the private folder
fn CELL_TIME() -> int { return 600000000000 }

// state: 0 none, 1 starting, 2 ready. iso: 0 workers cannot be locked, 1 lock with the older way of forks, 2 lock, 3 an outer sandbox that
// leaves something open, 4 an outer sandbox that is as good as ours. base: worker + 1, deltas: files the base was sent since it began.
// ever: numbers of all our processes in order (a number is never used again), from: the number of the parent of each, kq: tells of forks, forked: when the last one was seen that
// was not looked at yet, looked: when we looked for processes that nobody asked for, failed: forks in a row that did not work,
// left: numbers of processes that were asked for a fork which was not wanted any more before it spoke
struct Zygote { sock: int, pid: int, uid: int, state: int, iso: int, class: Bytes, b: Bytes, t0: int, starts: int, base: int, serial: int, deltas: int, ever: Ints, from: Ints, kq: int, forked: int, looked: int, failed: int, retry: int, left: Ints, none: bool, warm: int }

fn zygote_new() -> Zygote {
    return Zygote { sock: 0 - 1, pid: 0, uid: 0, state: 0, iso: 0, class: bytes_new(64), b: bytes_new(4096), t0: 0, starts: 0, base: 0, serial: 0, deltas: 0, ever: ints_new(64), from: ints_new(64), kq: 0 - 1, forked: 0, looked: 0, failed: 0, retry: 0, left: ints_new(8), none: false, warm: 0 }
}

// Starts the zygote: the same program with a clean environment, its own session, nothing but its socket
fn zy_start(mut sv: Server) {
    // Given up; every two seconds a request may try once more
    if sv.zy.starts >= 8 && sv.now - sv.zy.t0 < 2000000000 { return }
    sv.zy.starts = min2(sv.zy.starts + 1, 8)
    sv.zy.t0 = sv.now
    sv.zy.none = true
    if !fd_pair(sv.s) { sv.zy.starts = 8 ; return }
    let mine = sv.s.got.d[0]
    let his = sv.s.got.d[1]
    fd_flags(sv.s, mine, true)
    mut args = bytes_new(256)
    put_str(args, "rush") ; put(args, 0)
    put_str(args, "worker") ; put(args, 0)
    put_slice(args, sv.tx.home.d, 0, sv.tx.home.n) ; put(args, 0)
    put_int(args, sv.op.outer) ; put(args, 0)
    put_slice(args, sv.pl.home.d, 0, sv.pl.home.n) ; put(args, 0)
    if sv.zy.warm == 3 { put_int(args, 2) } else { put_int(args, sv.op.play) }
    put(args, 0)
    put_int(args, sv.op.mem) ; put(args, 0)
    mut env = bytes_new(64)
    put_str(env, "PATH=/usr/bin:/bin") ; put(env, 0)
    mut dir = bytes_new(16)
    put(dir, 47)
    sv.l.n = 0
    ints_push(sv.l, 0 - 1)
    ints_push(sv.l, 0 - 1)
    if sv.op.debug == 1 { ints_push(sv.l, 2) } else { ints_push(sv.l, 0 - 1) }
    ints_push(sv.l, his)
    let pid = proc_spawn(sv.s, sv.tx.me, args, env, sv.l, dir, 1024)
    fd_close(sv.s, his)
    if pid < 0 { fd_close(sv.s, mine) ; sv.zy.starts = 8 ; return }
    sv.zy.none = false
    sv.zy.sock = mine
    sv.zy.pid = pid
    sv.zy.state = 1
    sv.zy.b.n = 0
    sv.zy.base = 0
    sv.zy.uid = 0
    if proc_unique(sv.s, pid) { sv.zy.uid = sv.s.w[2] ; ever_add(sv.zy, sv.zy.uid, 0) }
}

fn zy_lost(mut sv: Server) {
    // It ended while it compiled the library ahead (worker.r has a limit for that): the next one does without
    if sv.zy.warm == 1 { sv.zy.warm = 3 ; log_line(sv, "the library cannot be compiled ahead; cells that use much of it begin slower", sv.tx.bad) }
    fd_close(sv.s, sv.zy.sock)
    proc_kill(sv.s, sv.zy.pid, 9)
    proc_reap(sv.s, sv.zy.pid, true)
    sv.zy.sock = 0 - 1
    sv.zy.state = 0
    sv.zy.iso = 0
    wk_orphans(sv, 0)
}

// A process that made others has gone (par: worker + 1, 0 = the zygote): nobody can say how they ended. One that was asked for and
// has not spoken may never have been made; without our copy of its socket we hear the end of it
fn wk_orphans(mut sv: Server, par: int) {
    for c in irange(0, sv.wk.n) {
        if tb(sv.wk, c, 0) != 0 && tb(sv.wk, c, W_PAR()) == par {
            tb_set(sv.wk, c, W_PAR(), 0 - 1)
            if tb(sv.wk, c, 0) == 1 { wk_hold(sv, c, 0 - 1) }
            if tb(sv.wk, c, 0) == 5 { wk_ended(sv, c, 0 - 1) }
        }
    }
}

fn zy_read(mut sv: Server) {
    let k = fd_read(sv.s, sv.zy.sock, sv.zy.b, 65536)
    if k == 0 - 2 { return }
    if k <= 0 { zy_lost(sv) ; return }
    mut at = 0
    while sv.zy.b.n - at >= 5 {
        let size = le32(sv.zy.b.d, at + 1)
        if size > 65536 { zy_lost(sv) ; return }
        if sv.zy.b.n - at < 5 + size { break }
        if json_load(sv.w, sv.zy.b.d, at + 5, size) { zy_message(sv) }
        if sv.zy.state == 0 { return }
        at += 5 + size
    }
    let left = sv.zy.b.n - at
    if at > 0 && left > 0 { buf_copy(sv.zy.b.d, 0, sv.zy.b.d, at, left) }
    sv.zy.b.n = left
}

fn zy_message(mut sv: Server) {
    let op = js_get(sv.w, 0, "op")
    if js_is(sv.w, op, "hello") {
        sv.zy.state = 2
        sv.zy.iso = js_int(sv.w, js_get(sv.w, 0, "iso"), 0)
        if sv.zy.iso == 3 && sv.op.outer == 1 { sv.zy.iso = 4 }
        sv.zy.class.n = 0
        js_text(sv.w, js_get(sv.w, 0, "class"), sv.zy.class)
        sv.zy.starts = max2(sv.zy.starts - 1, 0)
        return
    }
    if js_is(sv.w, op, "forked") { wk_forked(sv, 0 - 1) ; return }
    // What the library needs is compiled: a new base, and forks of it, take the place of those that do not know it
    if js_is(sv.w, op, "warming") { sv.zy.warm = 1 ; return }
    if js_is(sv.w, op, "warm") {
        sv.zy.warm = 2
        if js_int(sv.w, js_get(sv.w, 0, "n"), 0) > 0 {
            mut n = bytes_new(8)
            put_int(n, js_int(sv.w, js_get(sv.w, 0, "n"), 0))
            if sv.op.debug == 1 { log_line(sv, "the library is ready, functions: ", n) }
            for w in irange(0, sv.wk.n) { if tb(sv.wk, w, 0) == 2 && tb(sv.wk, w, W_SE()) == 0 { wk_drop(sv, w) } }
        }
        return
    }
    if js_is(sv.w, op, "ended") { wk_told(sv, 0 - 1, js_int(sv.w, js_get(sv.w, 0, "pid"), 0), js_int(sv.w, js_get(sv.w, 0, "status"), 0 - 1)) }
}

// Why this work cannot be done here, empty = it can. Without a lock no code of a project runs; check, search, edit and prove go on
fn pool_refuses(sv: Server, tool: int) -> str {
    if sv.zy.failed >= 20 { return "The system gives no new process, so nothing can run: check the limits on open files, processes and memory. Try again later." }
    if sv.zy.state == 0 && sv.zy.none { return "The system refuses to start the process that compiles and runs code: this happens inside of some sandboxes, and when the user has too many processes. Try again later, or start the server elsewhere." }
    if sv.zy.state == 0 && sv.zy.starts >= 8 { return "The process that compiles and runs code does not start. Look at the log of the server (start it with --debug)." }
    if sv.zy.state != 2 || (tool != T_RUN() && tool != T_TEST()) { return "" }
    if sv.zy.iso == 0 { return "This system cannot lock the process that would run the code, so nothing is run (check, search and edit work). Restart the server; if that does not help, report it with the version of the system." }
    return ""
}

// Is everything closed that needs a right? Under --role read, and when only an outer sandbox with holes is around the cells
fn rights_closed(sv: Server) -> bool { return sv.op.role == 1 || sv.zy.iso == 3 }
fn closed_why(sv: Server) -> str {
    if sv.op.role == 1 { return "This server was started with --role read: cells read the project and nothing else." }
    return "This server runs inside of another sandbox that leaves the home folder, the network or other folders open, so cells cannot be locked: they read the project and nothing else. Start the server outside of that sandbox, or with --trust-outer if the outer sandbox alone is enough for you."
}

// ---- messages to workers -----------------------------------------------------------------------------
fn frame_begin(mut o: Bytes, kind: int) -> int {
    put(o, kind)
    put_u32(o, 0)
    return o.n
}
fn frame_end(mut o: Bytes, at: int) { set_u32(o, at - 4, o.n - at) }

// Sends the frames in sv.t, later if the socket is full
fn wk_send(mut sv: Server, w: int) {
    let ob = tb(sv.wk, w, W_OB())
    mut done = 0
    if st_size(sv.st, ob) == 0 {
        while done < sv.t.n {
            let k = fd_write(sv.s, tb(sv.wk, w, W_SOCK()), sv.t.d, done, sv.t.n - done)
            if k < 0 { break }
            done += k
        }
    }
    if done < sv.t.n { st_put(sv.st, ob, sv.t.d, done, sv.t.n - done) }
}

fn wk_flush(mut sv: Server, w: int) {
    let ob = tb(sv.wk, w, W_OB())
    while st_size(sv.st, ob) > 0 {
        let k = fd_write(sv.s, tb(sv.wk, w, W_SOCK()), sv.st.m.d, sv.st.at.d[ob], min2(st_size(sv.st, ob), 1048576))
        if k == 0 - 2 { return }
        if k < 0 { st_clear(sv.st, ob) ; return }
        st_drop(sv.st, ob, k)
    }
}

// The files of the project that this worker has not seen yet
fn wk_load(mut sv: Server, w: int) {
    let seen = tb(sv.wk, w, W_SEEN())
    if seen == sv.pj.stamp { return }
    sv.t.n = 0
    mut count = 0
    // Tools of other servers are modules without a file
    for m in irange(0, sv.im.n) {
        if tb(sv.im, m, 0) != 0 && tb(sv.im, m, M_TEXT()) > 0 && tb(sv.im, m, M_STAMP()) > seen {
            let from = frame_begin(sv.t, 70)
            put_str(sv.t, "mcp:")
            st_get(sv.st, tb(sv.im, m, M_IDENT()), sv.t)
            put(sv.t, 0)
            st_get(sv.st, tb(sv.im, m, M_TEXT()), sv.t)
            frame_end(sv.t, from)
            count += 1
        }
    }
    for f in irange(0, sv.pj.f.n) {
        if tb(sv.pj.f, f, 0) != 0 && tb(sv.pj.f, f, P_STAMP()) > seen {
            mut kind = 70
            if tb(sv.pj.f, f, 0) == 2 { kind = 71 }
            let at = frame_begin(sv.t, kind)
            st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), sv.t)
            if kind == 70 {
                put(sv.t, 0)
                st_get(sv.pj.st, tb(sv.pj.f, f, P_TEXT()), sv.t)
            }
            frame_end(sv.t, at)
            count += 1
        }
    }
    if sv.t.n > 0 { wk_send(sv, w) }
    if sv.zy.base == w + 1 && seen > 0 { sv.zy.deltas += count }
    tb_set(sv.wk, w, W_SEEN(), sv.pj.stamp)
}

// Without a socket or a pipe no child will be started and no reply will
// wake us. Count a failed attempt only when somebody is waiting for work.
fn wk_no_channel(mut sv: Server) -> int {
    if runs_in(sv, 1) > 0 {
        sv.zy.failed += 1
        // A thousand queued calls still count as a single attempt.
        sv.zy.retry = sv.now + 50000000
    }
    return 0 - 1
}

// Asks for a new process: a fork of a worker, or of the zygote (parent -1). -1: not possible now
fn wk_new(mut sv: Server, parent: int) -> int {
    if sv.zy.state != 2 || sv.wk.live >= MAX_WORKERS() + 4 { return 0 - 1 }
    if parent >= 0 {
        if st_size(sv.st, tb(sv.wk, parent, W_OB())) > 0 { return 0 - 1 }
    }
    if sv.now < sv.zy.retry { return 0 - 1 }
    if !fd_pair(sv.s) { return wk_no_channel(sv) }
    let mine = sv.s.got.d[0]
    let his = sv.s.got.d[1]
    if !fd_pipe(sv.s) { fd_close(sv.s, mine) ; fd_close(sv.s, his) ; return wk_no_channel(sv) }
    sv.zy.retry = 0
    let rd = sv.s.got.d[0]
    let wr = sv.s.got.d[1]
    fd_flags(sv.s, mine, true)
    fd_flags(sv.s, rd, true)
    sv.l.n = 0
    ints_push(sv.l, his)
    ints_push(sv.l, wr)
    sv.t.n = 0
    mut sock = sv.zy.sock
    mut kind = 72
    if parent >= 0 { kind = 75 ; sock = tb(sv.wk, parent, W_SOCK()) }
    let at = frame_begin(sv.t, kind)
    put_u32(sv.t, sv.zy.serial + 1)
    if parent >= 0 { lock_token(sv.s, sv.zy.class, sv.t) }
    frame_end(sv.t, at)
    let k = fd_send_all(sv.s, sock, sv.t.d, 0, sv.t.n, sv.l)
    fd_close(sv.s, wr)
    if k != sv.t.n {
        fd_close(sv.s, his)
        fd_close(sv.s, mine)
        fd_close(sv.s, rd)
        // Half of a message cannot be taken back
        if k > 0 && parent >= 0 { wk_kill(sv, parent, WHY_BROKEN()) }
        return 0 - 1
    }
    let w = tb_row(sv.wk, 1)
    sv.zy.serial += 1
    tb_set(sv.wk, w, W_SER(), sv.zy.serial)
    tb_set(sv.wk, w, W_SOCK(), mine)
    tb_set(sv.wk, w, W_HELD(), his)
    tb_set(sv.wk, w, W_OUT(), rd)
    tb_set(sv.wk, w, W_IN(), st_new(sv.st))
    tb_set(sv.wk, w, W_OB(), st_new(sv.st))
    tb_set(sv.wk, w, W_PAR(), parent + 1)
    tb_set(sv.wk, w, W_T0(), sv.now)
    if parent >= 0 { tb_set(sv.wk, w, W_SEEN(), tb(sv.wk, parent, W_SEEN())) }
    return w
}

// A parent says whether the fork has worked. From now on it holds nothing of the new process, so neither do we: if that process dies
// before it speaks, its socket ends
fn wk_forked(mut sv: Server, par: int) {
    let n = js_int(sv.w, js_get(sv.w, 0, "n"), 0)
    for w in irange(0, sv.wk.n) {
        if tb(sv.wk, w, 0) != 0 && tb(sv.wk, w, W_SER()) == n && tb(sv.wk, w, W_PAR()) == par + 1 {
            wk_hold(sv, w, 0 - 1)
            if tb(sv.wk, w, 0) == 1 && !js_true(sv.w, js_get(sv.w, 0, "ok")) { wk_none(sv, w) }
            return
        }
    }
}

// The process of this row never came to life
fn wk_none(mut sv: Server, w: int) {
    sv.zy.failed += 1
    wk_unlink(sv, w)
    wk_drop(sv, w)
}

// Who was asked for a fork and says nothing for 30 seconds is not worth waiting for. Returns the time to the next look
fn wk_watch(mut sv: Server) -> int {
    mut next = 0 - 1
    if sv.zy.retry > 0 {
        if sv.zy.retry <= sv.now { sv.zy.retry = 0 }
        else if runs_in(sv, 1) > 0 { next = sv.zy.retry - sv.now }
    }
    for w in irange(0, sv.wk.n) {
        if tb(sv.wk, w, 0) == 1 {
            let left = tb(sv.wk, w, W_T0()) + 30000000000 - sv.now
            if left <= 0 {
                let par = tb(sv.wk, w, W_PAR()) - 1
                wk_none(sv, w)
                if par >= 0 { wk_kill(sv, par, WHY_BROKEN()) } else { zy_lost(sv) }
            } else { next = sooner(next, left) }
        }
    }
    return next
}

// Removes a worker. Its process is stopped at once; whoever forked it collects what is left
fn wk_drop(mut sv: Server, w: int) {
    if tb(sv.wk, w, 0) == 0 { return }
    let was = tb(sv.wk, w, 0)
    let pid = tb(sv.wk, w, W_PID())
    let par = tb(sv.wk, w, W_PAR()) - 1
    if pid > 0 && was != 5 { wk_signal(sv, w) }
    if was == 1 && par >= 0 { if tb(sv.wk, par, 0) != 0 { ints_push(sv.zy.left, tb(sv.wk, par, W_UID())) } }
    fd_close(sv.s, tb(sv.wk, w, W_SOCK()))
    fd_close(sv.s, tb(sv.wk, w, W_HELD()))
    fd_close(sv.s, tb(sv.wk, w, W_OUT()))
    st_free(sv.st, tb(sv.wk, w, W_IN()))
    st_free(sv.st, tb(sv.wk, w, W_OB()))
    if sv.zy.base == w + 1 { sv.zy.base = 0 }
    tb_drop(sv.wk, w)
    if pid > 0 && was != 5 { wk_collect(sv, par, pid, false) }
    wk_orphans(sv, w + 1)
}

// Kill, but only if the number still belongs to the process we know
fn wk_signal(mut sv: Server, w: int) {
    let pid = tb(sv.wk, w, W_PID())
    if proc_unique(sv.s, pid) {
        if sv.s.w[2] == tb(sv.wk, w, W_UID()) { proc_kill(sv.s, pid, 9) }
    }
}

// Asks the process that forked `pid` to collect it; tell: we want to know how it ended
fn wk_collect(mut sv: Server, par: int, pid: int, tell: bool) -> bool {
    if par < 0 - 1 { return false }
    mut o = bytes_new(32)
    let at = frame_begin(o, 82)
    put_u32(o, pid)
    put(o, b2i(tell))
    frame_end(o, at)
    if par < 0 {
        if sv.zy.state != 2 { return false }
        return fd_write(sv.s, sv.zy.sock, o.d, 0, o.n) == o.n
    }
    if tb(sv.wk, par, 0) == 0 || tb(sv.wk, par, 0) == 5 { return false }
    sv.t.n = 0
    put_slice(sv.t, o.d, 0, o.n)
    wk_send(sv, par)
    return true
}

// Stops the work of a worker for a reason of ours
fn wk_kill(mut sv: Server, w: int, why: int) {
    let u = tb(sv.wk, w, W_RUN()) - 1
    if u >= 0 { wk_out(sv, w) }
    wk_unlink(sv, w)
    wk_drop(sv, w)
    if u >= 0 { run_died(sv, u, why, 0 - 1) }
}

// The sessions forget the worker
fn wk_unlink(mut sv: Server, w: int) {
    for e in irange(0, sv.se.n) {
        if tb(sv.se, e, 0) != 0 {
            if tb(sv.se, e, S_NEXT()) == w + 1 { tb_set(sv.se, e, S_NEXT(), 0) }
            if tb(sv.se, e, S_WK()) == w + 1 {
                // The fork for its next cell has the same values
                let n = tb(sv.se, e, S_NEXT()) - 1
                tb_set(sv.se, e, S_WK(), n + 1)
                tb_set(sv.se, e, S_NEXT(), 0)
                if n < 0 { tb_set(sv.se, e, S_LOST(), 1) } else { if tb(sv.wk, n, 0) == 2 { tb_set(sv.wk, n, 0, 4) } }
            }
            for i in irange(0, 3) {
                if tb(sv.se, e, S_P1() + i) == w + 1 { tb_set(sv.se, e, S_P1() + i, 0) }
            }
        }
    }
}

// The socket of a worker has ended: the process is gone or going
fn wk_lost(mut sv: Server, w: int) {
    let u = tb(sv.wk, w, W_RUN()) - 1
    if u < 0 {
        wk_unlink(sv, w)
        wk_drop(sv, w)
        return
    }
    wk_out(sv, w)
    let par = tb(sv.wk, w, W_PAR()) - 1
    let pid = tb(sv.wk, w, W_PID())
    // It may have shut only its socket; nothing of it may go on
    tb_set(sv.wk, w, 0, 5)
    if !wk_collect(sv, par, pid, true) { wk_ended(sv, w, 0 - 1) }
}

// A parent says how its child ended
fn wk_told(mut sv: Server, par: int, pid: int, status: int) {
    for w in irange(0, sv.wk.n) {
        if tb(sv.wk, w, 0) == 5 && tb(sv.wk, w, W_PAR()) == par + 1 && tb(sv.wk, w, W_PID()) == pid { wk_ended(sv, w, status) ; return }
    }
}

fn wk_ended(mut sv: Server, w: int, status: int) {
    let u = tb(sv.wk, w, W_RUN()) - 1
    wk_signal(sv, w)
    wk_unlink(sv, w)
    wk_drop(sv, w)
    if u >= 0 { run_died(sv, u, 0, status) }
}

// ---- what workers print ---------------------------------------------------------------------------------
// Reads what is there; the first megabyte is kept, the rest is counted
fn wk_out(mut sv: Server, w: int) {
    let u = tb(sv.wk, w, W_RUN()) - 1
    for round in irange(0, 32) {
        if tb(sv.wk, w, W_OUT()) < 0 { return }
        sv.z.n = 0
        let k = fd_read(sv.s, tb(sv.wk, w, W_OUT()), sv.z, 65536)
        if k == 0 || k == 0 - 1 {
            fd_close(sv.s, tb(sv.wk, w, W_OUT()))
            tb_set(sv.wk, w, W_OUT(), 0 - 1)
            return
        }
        if k < 0 { return }
        if u >= 0 {
            let have = st_size(sv.st, tb(sv.run, u, U_OUT()))
            if have < 1048576 { st_put(sv.st, tb(sv.run, u, U_OUT()), sv.z.d, 0, min2(k, 1048576 - have)) }
            tb_add(sv.run, u, U_OUTN(), k)
        }
    }
}

// ---- messages from workers ---------------------------------------------------------------------------------
fn wk_read(mut sv: Server, w: int) {
    let serial = tb(sv.wk, w, W_SER())
    sv.z.n = 0
    // An ordinary read: descriptors that a worker tries to hand over are thrown away by the system
    let k = fd_read(sv.s, tb(sv.wk, w, W_SOCK()), sv.z, 262144)
    if k == 0 - 2 { return }
    if k <= 0 { wk_lost(sv, w) ; return }
    st_add(sv.st, tb(sv.wk, w, W_IN()), sv.z)
    while true {
        let h = tb(sv.wk, w, W_IN())
        let have = st_size(sv.st, h)
        if have < 5 { return }
        let at = sv.st.at.d[h]
        let kind = sv.st.m.d[at]
        let size = le32(sv.st.m.d, at + 1)
        mut most = 4194304
        if kind == 66 { most = 16777216 }
        if size > most || (kind != 74 && kind != 81 && kind != 66) { wk_kill(sv, w, WHY_BROKEN()) ; return }
        if have < 5 + size { return }
        sv.y.n = 0
        put_slice(sv.y, sv.st.m.d, at + 5, size)
        st_drop(sv.st, h, 5 + size)
        wk_frame(sv, w, kind)
        if tb(sv.wk, w, 0) == 0 || tb(sv.wk, w, 0) == 5 || tb(sv.wk, w, W_SER()) != serial { return }
    }
}

fn wk_hold(mut sv: Server, w: int, fd: int) {
    fd_close(sv.s, tb(sv.wk, w, W_HELD()))
    tb_set(sv.wk, w, W_HELD(), fd)
}

// One message, its bytes are in sv.y
fn wk_frame(mut sv: Server, w: int, kind: int) {
    wk_hold(sv, w, 0 - 1)
    let state = tb(sv.wk, w, 0)
    let u = tb(sv.wk, w, W_RUN()) - 1
    if kind == 81 {
        if state == 3 && u >= 0 { door_question(sv, w, u) } else { wk_kill(sv, w, WHY_BROKEN()) }
        return
    }
    if kind == 66 {
        if state == 3 && u >= 0 { run_picture(sv, u) } else { wk_kill(sv, w, WHY_BROKEN()) }
        return
    }
    if !json_load(sv.w, sv.y.d, 0, sv.y.n) {
        if sv.op.debug == 1 { mut why = bytes_new(1024) ; json_why(sv.w, why) ; put(why, 32) ; put_slice(why, sv.y.d, 0, min2(sv.y.n, 800)) ; log_line(sv, "a worker sent no JSON: ", why) }
        wk_kill(sv, w, WHY_BROKEN())
        return
    }
    let op = js_get(sv.w, 0, "op")
    if js_is(sv.w, op, "hello") && state == 1 { wk_hello(sv, w) ; return }
    if js_is(sv.w, op, "forked") && state != 1 { wk_forked(sv, w) ; return }
    if js_is(sv.w, op, "ended") && state != 1 {
        wk_told(sv, w, js_int(sv.w, js_get(sv.w, 0, "pid"), 0), js_int(sv.w, js_get(sv.w, 0, "status"), 0 - 1))
        return
    }
    if state == 3 && u >= 0 {
        // `needs` asks for rights, before code is made if there are any to ask for; `said` tells that the program begins
        let needs = js_is(sv.w, op, "needs")
        if needs || js_is(sv.w, op, "starts") {
            let i = js_get(sv.w, 0, "said")
            if tb(sv.run, u, U_SAID()) == 0 && (i >= 0 || !needs) {
                mut said = bytes_new(64)
                if js_kind(sv.w, i) == 7 { js_write(sv.w, i, said) } else { put_str(said, "{}") }
                tb_set(sv.run, u, U_SAID(), st_of(sv.st, said))
            }
            if needs { run_needs(sv, u, js_get(sv.w, 0, "list")) }
            return
        }
        if js_is(sv.w, op, "step") {
            let n = min2(max2(js_int(sv.w, js_get(sv.w, 0, "n"), 0), 0), 1000000000)
            rpc_progress(sv, tb(sv.run, u, U_RQ()) - 1, n + 1, 0, "working")
            return
        }
        if js_is(sv.w, op, "done") && js_kind(sv.w, js_get(sv.w, 0, "r")) == 7 { run_done(sv, u, js_get(sv.w, 0, "r")) ; return }
    }
    wk_kill(sv, w, WHY_BROKEN())
}

// The first message. Who is speaking is asked from the system, not from the message
fn wk_hello(mut sv: Server, w: int) {
    let pid = fd_peer(sv.s, tb(sv.wk, w, W_SOCK()))
    let par = tb(sv.wk, w, W_PAR()) - 1
    mut want = sv.zy.uid
    if par >= 0 { want = tb(sv.wk, par, W_UID()) }
    let locked = js_true(sv.w, js_get(sv.w, 0, "locked"))
    if pid <= 1 || !proc_unique(sv.s, pid) { wk_none(sv, w) ; return }
    // A process that is not a child of the one we asked for a fork is not ours
    if par >= 0 - 1 && want != 0 && sv.s.w[3] != want { wk_unlink(sv, w) ; wk_drop(sv, w) ; return }
    tb_set(sv.wk, w, W_PID(), pid)
    tb_set(sv.wk, w, W_UID(), sv.s.w[2])
    ever_add(sv.zy, sv.s.w[2], sv.s.w[3])
    // The lock was possible and has failed: from now on nothing runs
    if !locked && (sv.zy.iso == 1 || sv.zy.iso == 2) { sv.zy.iso = 0 ; wk_unlink(sv, w) ; wk_drop(sv, w) ; return }
    let e = tb(sv.wk, w, W_SE()) - 1
    mut state = 2
    if e >= 0 { if tb(sv.se, e, S_WK()) == w + 1 { state = 4 } }
    tb_set(sv.wk, w, 0, state)
    sv.zy.failed = 0
    kq_forks(sv.s, sv.zy.kq, pid)
}

// ---- processes that nobody asked for ----------------------------------------------------------------------------------
// A cell that broke out of the language could fork while the right is open for a neighbour, or with a token it has seen. The system
// tells us of every fork of a worker. One that runs a cell is never asked for a fork, so it is stopped at once. After every fork we
// look at all processes whose first parent was one of ours: a child that we do not know is stopped, and with it who made it. The
// system remembers the first parent even when a process has left it.

fn forks_seen(mut sv: Server) {
    while true {
        let pid = kq_forked(sv.s, sv.zy.kq)
        if pid <= 0 { return }
        if sv.zy.forked == 0 { sv.zy.forked = sv.now }
        for w in irange(0, sv.wk.n) {
            if tb(sv.wk, w, 0) == 3 && tb(sv.wk, w, W_PID()) == pid {
                sv.zy.looked = 0
                stray_note(sv, tb(sv.wk, w, W_UID()))
                wk_kill(sv, w, WHY_FORK())
            }
        }
    }
}

// Remembers a process of ours and the one it was forked from; the oldest of many are forgotten
fn ever_add(mut z: Zygote, own: int, from: int) {
    if z.ever.n >= 4096 {
        for i in irange(0, 2048) { z.ever.d[i] = z.ever.d[i + 2048] ; z.from.d[i] = z.from.d[i + 2048] }
        z.ever.n = 2048
        z.from.n = 2048
    }
    mut i = ints_push(z.ever, own)
    ints_push(z.from, from)
    while i > 0 {
        if z.ever.d[i - 1] <= own { break }
        z.ever.d[i] = z.ever.d[i - 1]
        z.from.d[i] = z.from.d[i - 1]
        i -= 1
    }
    z.ever.d[i] = own
    z.from.d[i] = from
}
// The place of a process in the list, -1 = it is not ours
fn ever_at(z: Zygote, own: int) -> int {
    mut lo = 0
    mut hi = z.ever.n
    while lo < hi {
        let mid = (lo + hi) / 2
        if z.ever.d[mid] < own { lo = mid + 1 } else { hi = mid }
    }
    if lo >= z.ever.n { return 0 - 1 }
    if z.ever.d[lo] != own { return 0 - 1 }
    return lo
}
// Is this process the other one, or does it come from it? What it knows is then a copy of what the other one knew
fn comes_from(z: Zygote, own: int, old: int) -> bool {
    mut v = own
    for i in irange(0, 5000) {
        if v == old { return true }
        let at = ever_at(z, v)
        if at < 0 { return false }
        v = z.from.d[at]
    }
    return false
}

// Returns the time to the next look in ns, -1 = none is due
fn strays(mut sv: Server) -> int {
    if sv.zy.forked == 0 || sv.zy.state != 2 { return 0 - 1 }
    let rest = sv.zy.looked + 100000000 - sv.now
    if rest > 0 { return rest }
    // A fork that is being made is unknown until it has spoken; the look waits for it, 200 ms at most
    mut young = false
    for w in irange(0, sv.wk.n) { if tb(sv.wk, w, 0) == 1 { young = true } }
    if young && sv.now - sv.zy.forked < 200000000 { return 10000000 }
    sv.zy.forked = 0
    sv.zy.looked = sv.now
    proc_list(sv.s, 4, sysi(sv.s, C_GETUID(), 0, 0, 0, 0), sv.l)
    mut found = 1
    for round in irange(0, 4) {
        if found == 0 { break }
        found = 0
        for i in irange(0, sv.l.n) {
            let pid = sv.l.d[i]
            if pid > 1 && proc_unique(sv.s, pid) {
                let own = sv.s.w[2]
                let first = sv.s.w[3]
                if ever_at(sv.zy, first) >= 0 && ever_at(sv.zy, own) < 0 && proc_memory(sv.s, pid) > 0 {
                    // What was found may have made more: we look again
                    sv.zy.forked = sv.now
                    if !stray_young(sv, first) {
                        proc_kill(sv.s, pid, 9)
                        ever_add(sv.zy, own, first)
                        found += 1
                        stray_parent(sv, first)
                    }
                }
            }
        }
    }
    return 0 - 1
}

// Is a fork of this process under way that was asked for?
fn stray_young(sv: Server, first: int) -> bool {
    for w in irange(0, sv.wk.n) {
        if tb(sv.wk, w, 0) == 1 {
            let p = tb(sv.wk, w, W_PAR()) - 1
            if p < 0 { if first == sv.zy.uid { return true } } else { if tb(sv.wk, p, W_UID()) == first { return true } }
        }
    }
    return false
}

fn stray_note(mut sv: Server, from: int) {
    mut o = bytes_new(16)
    put_int(o, from)
    log_line(sv, "a process that nobody asked for was stopped; it came from process ", o)
}

// Who made it holds the values of a session or runs a cell: it is not ours any more. Unless we asked for the fork and lost interest
fn stray_parent(mut sv: Server, first: int) {
    for i in irange(0, sv.zy.left.n) {
        if sv.zy.left.d[i] == first {
            sv.zy.left.n -= 1
            sv.zy.left.d[i] = sv.zy.left.d[sv.zy.left.n]
            return
        }
    }
    stray_note(sv, first)
    // Its children that we did ask for are copies of it, and what they hold is not to be trusted either
    for w in irange(0, sv.wk.n) {
        let state = tb(sv.wk, w, 0)
        if state > 1 && state != 5 { if comes_from(sv.zy, tb(sv.wk, w, W_UID()), first) { wk_kill(sv, w, WHY_FORK()) } }
    }
    // The right to fork may have stayed open in this family. New cells get a new one, with a lock of its own
    sv.zy.deltas = 1000
}

// ---- which process does the work --------------------------------------------------------------------------------
// The base has read the project and nothing else; it never runs code of a cell
fn base_ready(mut sv: Server) -> int {
    if sv.zy.state != 2 { return 0 - 1 }
    if sv.zy.base == 0 {
        let w = wk_new(sv, 0 - 1)
        if w >= 0 { sv.zy.base = w + 1 }
        return 0 - 1
    }
    let b = sv.zy.base - 1
    if tb(sv.wk, b, 0) != 2 { return 0 - 1 }
    // Older versions of files stay in its memory: after a while a new base is cheaper
    if sv.zy.deltas > 50 && runs_going(sv) == 0 { sv.zy.deltas = 0 ; wk_drop(sv, b) ; return 0 - 1 }
    wk_load(sv, b)
    return b
}

// Forks of the base that are being made (state 1) or wait for work (state 2)
fn spare(sv: Server, state: int) -> int {
    mut n = 0
    for w in irange(0, sv.wk.n) {
        if tb(sv.wk, w, 0) == state && tb(sv.wk, w, W_SE()) == 0 && sv.zy.base != w + 1 { n += 1 }
    }
    return n
}

fn spare_take(sv: Server) -> int {
    for w in irange(0, sv.wk.n) {
        if tb(sv.wk, w, 0) == 2 && tb(sv.wk, w, W_SE()) == 0 && sv.zy.base != w + 1 { return w }
    }
    return 0 - 1
}

// The worker for a run, or -1 after a fork was asked for
fn worker_for(mut sv: Server, u: int) -> int {
    let e = tb(sv.run, u, U_SE()) - 1
    if e >= 0 {
        if tb(sv.se, e, S_WK()) > 0 {
            let next = tb(sv.se, e, S_NEXT()) - 1
            if next < 0 { se_ahead(sv, e) ; return 0 - 1 }
            if tb(sv.wk, next, 0) != 2 { return 0 - 1 }
            tb_set(sv.se, e, S_NEXT(), 0)
            return next
        }
    }
    let w = spare_take(sv)
    if w >= 0 { return w }
    let b = base_ready(sv)
    if b < 0 { return 0 - 1 }
    if spare(sv, 1) < min2(runs_in(sv, 1), sv.op.cores) { wk_new(sv, b) }
    return 0 - 1
}

// Forks the process that holds the values of a session, for its next cell
fn se_ahead(mut sv: Server, e: int) {
    let state = tb(sv.se, e, S_WK()) - 1
    if state < 0 || tb(sv.se, e, S_NEXT()) != 0 { return }
    let w = wk_new(sv, state)
    if w < 0 { return }
    tb_set(sv.wk, w, W_SE(), e + 1)
    tb_set(sv.se, e, S_NEXT(), w + 1)
}

fn runs_in(sv: Server, state: int) -> int {
    mut n = 0
    for u in irange(0, sv.run.n) {
        if tb(sv.run, u, 0) == state { n += 1 }
    }
    return n
}

// Runs that use a processor: a cell that waits for a tool, a host or the toolchain does not (what it waits for may need the place)
fn runs_going(sv: Server) -> int {
    mut n = 0
    for u in irange(0, sv.run.n) {
        if tb(sv.run, u, 0) == 2 && !run_waits(sv, u) { n += 1 }
    }
    return n
}

// The oldest run that waits, behind the order `last`; -1 = none
fn run_oldest(sv: Server, last: int) -> int {
    mut best = 0 - 1
    for u in irange(0, sv.run.n) {
        if tb(sv.run, u, 0) == 1 && tb(sv.run, u, U_ORDER()) > last {
            if best < 0 { best = u } else {
                if tb(sv.run, u, U_ORDER()) < tb(sv.run, best, U_ORDER()) { best = u }
            }
        }
    }
    return best
}

// Values of idle sessions give way until so many bytes are free for cells that run. Not those of the session of run u
fn room_make(mut sv: Server, u: int, need: int) {
    for round in irange(0, 64) {
        mut sum = need
        mut held = 16777216
        mut idle = 0 - 1
        for e in irange(0, sv.se.n) {
            let w = tb(sv.se, e, S_WK()) - 1
            if tb(sv.se, e, 0) == 0 || w < 0 || e == tb(sv.run, u, U_SE()) - 1 { continue }
            let n = max2(proc_memory(sv.s, tb(sv.wk, w, W_PID())), 0)
            sum += n
            if tb(sv.se, e, S_BUSY()) == 0 && n > held { held = n ; idle = e }
        }
        if sum <= sv.op.all || idle < 0 { return }
        se_mark(sv)
        se_sleep(sv, idle)
    }
}

// So many runs work at the same time. Each cell may use its whole limit at once, faster than anybody can look: only so many begin as fit
// together
fn places(sv: Server) -> int { return min2(sv.op.cores, max2(sv.op.all / sv.op.mem, 1)) }

// Gives work to processes, in the order of arrival
fn pump(mut sv: Server) {
    let waits = runs_in(sv, 1)
    if sv.zy.state == 0 && (waits > 0 || sv.net.eof == 0) { zy_start(sv) }
    if waits > 0 { runs_refuse(sv) }
    if sv.zy.failed >= 20 { sv.zy.failed = 10 }
    if sv.zy.state != 2 { return }
    mut going = runs_going(sv)
    mut last = 0
    let most = places(sv)
    while waits > 0 && going < most {
        let u = run_oldest(sv, last)
        if u < 0 { break }
        last = tb(sv.run, u, U_ORDER())
        if run_may_start(sv, u) {
            let w = worker_for(sv, u)
            if w >= 0 { going += 1 ; room_make(sv, u, going * sv.op.mem) ; run_start(sv, u, w) ; tb_set(sv.run, u, U_LAST(), b2i(going >= most && most > 1)) }
        }
    }
    // Two forks of the base wait for the next request
    if sv.net.eof == 0 && going < sv.op.cores && sv.wk.live < MAX_WORKERS() - 8 {
        let b = base_ready(sv)
        if b >= 0 && spare(sv, 1) + spare(sv, 2) < 2 { wk_new(sv, b) }
    }
}
