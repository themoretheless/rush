// `rush worker HOME OUTER USERHOME`: the processes that compile and run. Descriptor 3 leads to the server.
//
// The first one, the zygote, reads the library, prepares the lock and forks heads when the server asks. A head locks itself and
// then takes requests; it can be split by a fork (with a token of the server), which is how the next cell of a session begins
// with the values of the last one. What it knows about programs is in the service (svc_* functions).

struct Worker { s: Sys, j: Json, q: Json, b: Bytes, got: Ints, o: Bytes, t: Bytes, iso: int, locked: int, print: Bytes, printed: int, once: Ints, svc: Service }

fn worker_new(mut s: Sys) -> Worker {
    mut r = bytes_new(16)
    put_random(s, r, 16)
    mut j = json_new()
    j.key = bor(le32(r.d, 8) & 1073741823, 1)
    return Worker { s: s, j: j, q: json_new(), b: bytes_new(65536), got: ints_new(4), o: bytes_new(65536), t: bytes_new(4096), iso: 0, locked: 0, print: bytes_new(4096), printed: 0, once: ints_new(4),
                    svc: svc_new(le64(r.d, 0) & 4611686018427387903) }
}

// ---- messages ------------------------------------------------------------------------------------------
// Reads one message: its kind, 0 at the end. The bytes stand in v.b, descriptors that came along in v.got. Descriptors belong to the
// first bytes of a message, so its head is read alone
fn next_frame(mut v: Worker) -> int {
    v.b.n = 0
    v.got.n = 0
    mut lost = false
    while v.b.n < 5 {
        let k = fd_receive(v.s, 3, v.b, 5 - v.b.n)
        if k == 0 - 3 { lost = true }
        if k == 0 || k == 0 - 1 { return 0 }
        for i in irange(0, v.s.got.n) { ints_push(v.got, v.s.got.d[i]) }
    }
    let kind = v.b.d[0]
    let size = le32(v.b.d, 1)
    v.b.n = 0
    while v.b.n < size {
        let k = fd_read(v.s, 3, v.b, size - v.b.n)
        if k == 0 || k == 0 - 1 { return 0 }
    }
    if lost { frame_lost(v) }
    return kind
}
// An answer whose descriptors found no room
fn frame_lost(mut v: Worker) {
    v.b.n = 0
    v.got.n = 0
    put_str(v.b, "Limit") ; put(v.b, 0) ; put_str(v.b, "this cell has 256 open files and connections: close some first") ; put(v.b, 0) ; put_int(v.b, 24)
}

// Sends the JSON in `b`
fn tell_server(mut v: Worker, kind: int, b: Bytes) {
    mut head = bytes_new(8)
    put(head, kind)
    put_u32(head, b.n)
    fd_write_all(v.s, 3, head.d, 0, 5)
    fd_write_all(v.s, 3, b.d, 0, b.n)
}

fn tell_hello(mut v: Worker) {
    v.t.n = 0
    j_obj(v.t)
    j_kstr(v.t, "op", "hello")
    j_kbool(v.t, "locked", v.locked == 1)
    j_end(v.t)
    mut m = bytes_new(v.t.n)
    put_slice(m, v.t.d, 0, v.t.n)
    tell_server(v, 74, m)
}

fn tell_ended(mut v: Worker, pid: int, status: int) {
    mut m = bytes_new(64)
    j_obj(m)
    j_kstr(m, "op", "ended")
    j_kint(m, "pid", pid)
    j_kint(m, "status", status)
    j_end(m)
    tell_server(v, 74, m)
}

// To the server: the descriptors have arrived, and whether there is a new process
fn tell_forked(mut v: Worker, serial: int, ok: bool) {
    mut m = bytes_new(64)
    j_obj(m)
    j_kstr(m, "op", "forked")
    j_kint(m, "n", serial)
    j_kbool(m, "ok", ok)
    j_end(m)
    tell_server(v, 74, m)
}

// Collects a child: R, u32 number, 1 when the server wants to know how it ended
fn reap_ended(mut v: Worker) {
    let pid = le32(v.b.d, 0)
    let wants = v.b.d[4] == 1
    if pid <= 1 { return }
    // It was told to end already, or is just ending. One that only shut its socket is stopped: by us if we may, by the server otherwise
    mut k = proc_reap(v.s, pid, false)
    if k == 0 {
        if !proc_wait(v.s, pid, 50) { proc_kill(v.s, pid, 9) ; proc_wait(v.s, pid, 50) }
        k = proc_reap(v.s, pid, false)
    }
    if wants { if k == pid { tell_ended(v, pid, v.s.status) } else { tell_ended(v, pid, 0 - 1) } }
}

// ---- the first process ---------------------------------------------------------------------------------------
fn worker_main() -> int {
    mut s = sys_new()
    sysi(s, C_SIGNAL(), 13, 1, 0, 0)
    // A core file would hold what the user has
    proc_limit(s, L_CORE(), 0, 0)
    mut v = worker_new(s)
    mut home = bytes_new(256)
    put_str(home, io_arg(1))
    svc_library(v, home)
    // The tests of the server run cells of their own evaluator, which can try what no program can
    if io_arg(4)[0] != 49 {
        mut most = bytes_new(32)
        put_str(most, io_arg(5))
        whole_library(v, home, text_number(most))
    }
    if lock_outer(v.s) { v.iso = 3 } else { v.iso = lock_prepare(v.s) }
    if v.iso == 3 && outer_holds(v.s, io_arg(3)) { v.iso = 4 }
    v.t.n = 0
    mut m = bytes_new(256)
    j_obj(m)
    j_kstr(m, "op", "hello")
    j_kint(m, "iso", v.iso)
    j_kall(m, "class", v.s.class)
    j_end(m)
    tell_server(v, 74, m)
    mut cold = v.svc.w.real && io_arg(4)[0] != 50
    mut p = polls_new()
    while true {
        if cold {
            // The server asks for the first processes now. When it has been quiet for a moment there is time for the library
            polls_clear(p)
            polls_add(p, 3, 1, 0)
            if polls_wait(v.s, p, 150) == 0 { cold = false ; warm_begin(v, home) ; continue }
        }
        let kind = next_frame(v)
        if kind == 0 { break }
        if kind == 82 { reap_ended(v) }
        if kind == 72 && v.got.n == 2 {
            let serial = le32(v.b.d, 0)
            let pid = proc_fork(v.s)
            if pid == 0 {
                // The first process has only the front end that all share
                if v.svc.w.real { whole_begin(v.svc) }
                head_begin(v, true)
                worker_loop(v)
                // Not a return: the end of the runtime belongs to the process that began it
                proc_exit(v.s, 0)
            }
            fd_close(v.s, v.got.d[0])
            fd_close(v.s, v.got.d[1])
            tell_forked(v, serial, pid > 0)
        }
    }
    family_end(v)
    return 0
}

fn warm_begin(mut v: Worker, home: Bytes) {
    mut text = bytes_new(4096)
    svc_file(v, home, "agent/cell/warm.rush", text)
    if text.n == 0 { return }
    mut m = bytes_new(64)
    j_obj(m) ; j_kstr(m, "op", "warming") ; j_end(m)
    tell_server(v, 74, m)
    m.n = 0
    // A compiler that comes to no end must not take the process from which all cells come
    sysi(v.s, C_ALARM(), 120, 0, 0, 0)
    let good = warm_make(v, text)
    whole_rest(v)
    sysi(v.s, C_ALARM(), 0, 0, 0, 0)
    j_obj(m)
    j_kstr(m, "op", "warm")
    j_kint(m, "n", if good { v.svc.w.warm.key.n } else { 0 })
    j_end(m)
    tell_server(v, 74, m)
}

// The server has gone: everybody who comes from us ends. They are in our session of processes
fn family_end(mut v: Worker) {
    let me = proc_id(v.s)
    let sid = sysi(v.s, C_GETSID(), 0, 0, 0, 0)
    mut list = ints_new(8192)
    // Twice, because a process may fork while we look
    for round in irange(0, 3) {
        proc_list(v.s, 4, sysi(v.s, C_GETUID(), 0, 0, 0, 0), list)
        for i in irange(0, list.n) {
            let pid = list.d[i]
            if pid > 1 && pid != me {
                if sysi(v.s, C_GETSID(), pid, 0, 0, 0) == sid { proc_kill(v.s, pid, 9) }
            }
        }
    }
}

// Inside of another sandbox our lock is impossible. The outer one is good enough if it refuses what matters: the home folder of the
// user, connections to this machine, files outside of the project
fn outer_holds(mut s: Sys, home: str) -> bool {
    let h = c_str(s, home)
    let a = sysi(s, C_OPEN(), h, 0, 0, 0)
    if a >= 0 { fd_close(s, a) ; return false }
    if !refused(s) { return false }
    let fd = sysi(s, C_SOCKET(), 2, 1, 0, 0)
    if fd >= 0 {
        mut own = bytes_new(4)
        put(own, 127) ; put(own, 0) ; put(own, 0) ; put(own, 1)
        let size = put_sockaddr(s, own, 9)
        let r = sysi(s, C_CONNECT(), fd, host_addr(s.b), size, 0)
        let no = refused(s)
        fd_close(s, fd)
        if r == 0 || !no { return false }
    }
    mut t = bytes_new(64)
    put_str(t, "/private/tmp/rush-outer-")
    mut r8 = bytes_new(8)
    put_random(s, r8, 8)
    put_hexes(t, r8.d, 0, 8)
    let f = fd_open_at(s, 0 - 2, t, 2562, 384)
    if f < 0 { return refused(s) }
    fd_close(s, f)
    let c = c_text(s, t)
    sysi(s, C_UNLINKAT(), 0 - 2, c, 0, 0)
    return false
}
fn refused(mut s: Sys) -> bool { let e = sys_errno(s) ; return e == 1 || e == 13 }

// ---- a head -------------------------------------------------------------------------------------------------------
// In a new child: the descriptors that came with the request become 3 and 1, 2. The first of a chain closes everything else; the
// others keep what cells before them have opened, as they keep their values
fn head_begin(mut v: Worker, first: bool) {
    let sock = v.got.d[0]
    let out = v.got.d[1]
    sysi(v.s, C_DUP2(), sock, 3, 0, 0)
    sysi(v.s, C_DUP2(), out, 1, 0, 0)
    sysi(v.s, C_DUP2(), out, 2, 0, 0)
    if first { for fd in irange(4, 256) { sysi(v.s, C_CLOSE(), fd, 0, 0, 0) } } else {
        if sock > 3 { fd_close(v.s, sock) }
        if out > 3 { fd_close(v.s, out) }
    }
    v.printed = 0
    v.print.n = 0
    if first {
        proc_limit(v.s, L_OPEN(), 256, 256)
        proc_limit(v.s, L_FILE(), 1073741824, 1073741824)
        proc_limit(v.s, L_CPU(), 7200, 7200)
        limit_family(v)
        if v.iso == 1 || v.iso == 2 { v.locked = b2i(lock_apply(v.s)) }
        if v.iso == 4 { v.locked = 1 }
    }
    tell_hello(v)
}

// If a cell gets around the lock and around the server, its forks may take half of the processes the user has left, not all
fn limit_family(mut v: Worker) {
    let most = proc_limit_now(v.s, L_PROCS())
    mut list = ints_new(8192)
    proc_list(v.s, 4, sysi(v.s, C_GETUID(), 0, 0, 0, 0), list)
    if most <= list.n { return }
    let n = list.n + (most - list.n) / 2
    proc_limit(v.s, L_PROCS(), n, n)
}

fn worker_loop(mut v: Worker) -> int {
    while true {
        let kind = next_frame(v)
        if kind == 0 { return 0 }
        if kind == 82 { reap_ended(v) }
        if kind == 70 || kind == 71 || kind == 79 { svc_source(v, kind) }
        if kind == 75 { split(v) }
        if kind == 74 { work(v) }
    }
    return 0
}

// A fork of this process, which then has its values
fn split(mut v: Worker) {
    if v.got.n != 2 { return }
    // What was sent since the last request is read once, not once in every child; the same holds for the library
    // Values stay here, the front end of the cell does not: a session keeps four of these processes
    let rest = v.svc.w.real && v.svc.w.used
    if rest { whole_rest(v) } else { svc_ready(v) }
    let serial = le32(v.b.d, 0)
    v.t.n = 0
    put_slice(v.t, v.b.d, 4, v.b.n - 4)
    let handle = fork_open(v.s, v.t)
    let pid = proc_fork(v.s)
    if pid == 0 {
        fork_shut(v.s, handle)
        if rest { whole_begin(v.svc) ; svc_ready(v) }
        head_begin(v, false)
        return
    }
    if pid < 0 { fork_shut(v.s, handle) }
    fd_close(v.s, v.got.d[0])
    fd_close(v.s, v.got.d[1])
    tell_forked(v, serial, pid > 0)
}

fn work(mut v: Worker) {
    // The server stops a cell after ten minutes; this is for the case that the server has gone
    sysi(v.s, C_ALARM(), 660, 0, 0, 0)
    if !json_load(v.j, v.b.d, 0, v.b.n) { return }
    let op = js_get(v.j, 0, "op")
    let args = js_get(v.j, 0, "args")
    v.o.n = 0
    j_obj(v.o)
    j_kstr(v.o, "op", "done")
    j_key(v.o, "r")
    let at = v.o.n
    if js_is(v.j, op, "run") { svc_run(v, args) }
    if js_is(v.j, op, "check") { svc_check(v, args) }
    if js_is(v.j, op, "search") { svc_search(v, args) }
    if js_is(v.j, op, "edit") { svc_edit(v, args) }
    if js_is(v.j, op, "test") { svc_test(v, args) }
    if js_is(v.j, op, "prove") { svc_prove(v, args) }
    if js_is(v.j, op, "doc") { svc_doc(v, args) }
    if js_is(v.j, op, "bench") && v.svc.w.real { svc_bench(v, args) }
    if js_is(v.j, op, "why") && v.svc.w.real { svc_why(v, args, false) }
    if js_is(v.j, op, "allocs") && v.svc.w.real { svc_why(v, args, true) }
    if js_is(v.j, op, "outline") { svc_outline(v, args) }
    if v.o.n == at { j_obj(v.o) ; j_kstr(v.o, "error", "The compiler does not know this request.") ; j_end(v.o) }
    j_end(v.o)
    print_flush(v)
    once_end(v)
    mut head = bytes_new(8)
    put(head, 74)
    put_u32(head, v.o.n)
    fd_write_all(v.s, 3, head.d, 0, 5)
    fd_write_all(v.s, 3, v.o.d, 0, v.o.n)
    sysi(v.s, C_ALARM(), 0, 0, 0, 0)
}

// Files that were opened with a right for this cell end with it. Their numbers stay taken by an end of a pipe that nobody reads:
// reading and writing fail there, and no file that is opened later gets the number a value of the session still holds
fn once_end(mut v: Worker) {
    if v.once.n == 0 || !fd_pipe(v.s) { return }
    let dead = v.s.got.d[1]
    fd_close(v.s, v.s.got.d[0])
    for i in irange(0, v.once.n) { if v.once.d[i] > 3 && v.once.d[i] != dead { sysi(v.s, C_DUP2(), dead, v.once.d[i], 0, 0) } }
    fd_close(v.s, dead)
    v.once.n = 0
}

// ---- what a program can do through the server --------------------------------------------------------------------------
fn print_flush(mut v: Worker) {
    if v.print.n > 0 { fd_write_all(v.s, 1, v.print.d, 0, v.print.n) }
    v.printed += v.print.n
    v.print.n = 0
}

// Sends a question (fields with zero bytes between them) and waits for the answer: fields in v.b, descriptors in v.got. True for "ok"
fn ask_door(mut v: Worker, q: Bytes) -> bool {
    tell_server(v, 81, q)
    let kind = next_frame(v)
    if kind != 65 { proc_exit(v.s, 3) }
    if frame_is(v.b, "later") && v.got.n == 1 {
        let from = v.got.d[0]
        let ok = later_frame(v, from)
        fd_close(v.s, from)
        if !ok { v.b.n = 0 ; put_str(v.b, "Closed") ; put(v.b, 0) ; put_str(v.b, "no answer came") }
    }
    if !frame_is(v.b, "ok") { return false }
    if v.got.n > 0 {
        // A number that comes again was closed by the program
        mut k = 0
        for i in irange(0, v.once.n) {
            mut here = false
            for g in irange(0, v.got.n) { if v.got.d[g] == v.once.d[i] { here = true } }
            if !here { v.once.d[k] = v.once.d[i] ; k += 1 }
        }
        v.once.n = k
        if v.b.n > 5 && ends_once(v.b) { for i in irange(0, v.got.n) { ints_push(v.once, v.got.d[i]) } }
    }
    return true
}
fn ends_once(b: Bytes) -> bool { return b.d[b.n - 5] == 0 && run_is(b.d, b.n - 4, b.n, "once") }

// The first field of an answer
fn frame_is(b: Bytes, s: str) -> bool {
    if b.n < len(s) || !run_is(b.d, 0, b.n, s) { return false }
    return b.n == len(s) || b.d[len(s)] == 0
}

fn later_frame(mut v: Worker, from: int) -> bool {
    v.b.n = 0
    v.got.n = 0
    mut lost = false
    while v.b.n < 5 {
        let k = fd_receive(v.s, from, v.b, 5 - v.b.n)
        if k == 0 - 3 { lost = true }
        if k == 0 || k == 0 - 1 { return false }
        for i in irange(0, v.s.got.n) { ints_push(v.got, v.s.got.d[i]) }
    }
    let size = le32(v.b.d, 1)
    v.b.n = 0
    while v.b.n < size {
        let k = fd_read(v.s, from, v.b, size - v.b.n)
        if k == 0 || k == 0 - 1 { return false }
    }
    if lost { frame_lost(v) }
    return true
}

// Field k of an answer
fn answer_field(v: Worker, k: int, mut o: Bytes) {
    mut n = 0
    mut from = 0
    for i in irange(0, v.b.n) {
        if v.b.d[i] == 0 {
            if n == k { put_slice(o, v.b.d, from, i - from) ; return }
            n += 1
            from = i + 1
        }
    }
    if n == k { put_slice(o, v.b.d, from, v.b.n - from) }
}

// Says before the run what the cell will open; the server asks the user if something is missing. The answer lists what is still
// missing
// The rights were asked for before the code was made: now the program begins
fn tell_starts(mut v: Worker, said: Bytes) {
    mut m = bytes_new(said.n + 64)
    j_obj(m)
    j_kstr(m, "op", "starts")
    j_key(m, "said") ; put_slice(m, said.d, 0, said.n)
    j_end(m)
    tell_server(v, 74, m)
}

// Before the first instruction of the program: the rights it needs, and what the compiler has to say (said: a JSON object). Later
// messages are those of a process in which the program runs, so the server does not take the words of the compiler from them
fn tell_needs(mut v: Worker, list: Bytes, said: Bytes) {
    mut m = bytes_new(list.n + said.n + 64)
    j_obj(m)
    j_kstr(m, "op", "needs")
    if said.n > 0 { j_key(m, "said") ; put_slice(m, said.d, 0, said.n) }
    j_key(m, "list")
    put(m, 91)
    put_slice(m, list.d, 0, list.n)
    put(m, 93)
    j_end(m)
    tell_server(v, 74, m)
    if next_frame(v) != 65 { proc_exit(v.s, 3) }
}
