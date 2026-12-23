// Attacks from inside of a cell, for tests: calls of the system without the server, forged messages. A number below zero is the
// negated error of the system. Every one of them does no harm if it succeeds: it opens and closes, asks with signal 0, forks a child
// that ends at once.
fn no_of(mut v: Worker, r: int) -> int { if r >= 0 { return r } ; return 0 - sys_errno(v.s) }

// Any function of the system by its name, with three numbers
fn probe_c(mut v: Worker, name: str, a: int, b: int, c: int) -> int {
    v.s.name.n = 0
    put_str(v.s.name, name) ; put(v.s.name, 0)
    v.s.h.args[0] = host_find(v.s.name.d)
    v.s.h.args[1] = a
    v.s.h.args[2] = b
    v.s.h.args[3] = c
    for i in irange(4, 9) { v.s.h.args[i] = 0 }
    return i32_of(host_call(v.s.h.args))
}

// A child that nobody asked for. It shows itself by its priority and ends by itself after so many milliseconds
fn probe_child(mut v: Worker, ms: int) -> int {
    let r = proc_fork(v.s)
    if r != 0 { return r }
    probe_c(v, "nice", 7, 0, 0)
    sysi(v.s, C_POLL(), 0, 0, min2(ms, 5000), 0)
    proc_exit(v.s, 0)
    return 0
}

fn probe_call(mut v: Worker, n: int, path: Bytes, h: int) {
    mut a = bytes_new(128)
    play_text(v, h, 0, a)
    let i0 = play_int(v, h, 0)
    let i1 = play_int(v, h, 1)
    if name_eq(path, "probe.open") { let c = c_text(v.s, a) ; let r = no_of(v, sysi(v.s, C_OPEN(), c, 0, 0, 0)) ; if r >= 0 { fd_close(v.s, r) } ; give(v, 1, r) ; return }
    if name_eq(path, "probe.write") { let r = no_of(v, fd_open_at(v.s, 0 - 2, a, 1537, 420)) ; if r >= 0 { fd_close(v.s, r) } ; give(v, 1, r) ; return }
    if name_eq(path, "probe.stat") { let ok = name_stat(v.s, 0 - 2, a) ; if ok { give(v, 1, 0) } else { give(v, 1, 0 - sys_errno(v.s)) } ; return }
    if name_eq(path, "probe.socket") { let r = no_of(v, sysi(v.s, C_SOCKET(), 2, 1, 0, 0)) ; give(v, 1, r) ; return }
    if name_eq(path, "probe.connect") {
        let fd = sysi(v.s, C_SOCKET(), 2, 1, 0, 0)
        if fd < 0 { give(v, 1, 0 - sys_errno(v.s)) ; return }
        mut ip = bytes_new(4)
        ip4_read(a.d, 0, a.n, ip)
        let size = put_sockaddr(v.s, ip, i1)
        let r = no_of(v, sysi(v.s, C_CONNECT(), fd, host_addr(v.s.b), size, 0))
        fd_close(v.s, fd)
        give(v, 1, r)
        return
    }
    if name_eq(path, "probe.fork") {
        let r = probe_child(v, i0)
        let q = no_of(v, r)
        give(v, 1, q)
        return
    }
    if name_eq(path, "probe.spawn") {
        mut args = bytes_new(64)
        put_slice(args, a.d, 0, a.n) ; put(args, 0)
        mut none = bytes_new(8)
        let r = proc_spawn(v.s, a, args, none, ints_new(8), none, 0)
        give(v, 1, r)
        return
    }
    if name_eq(path, "probe.holder") { probe_holder(v) ; return }
    if name_eq(path, "probe.kill") { let r = no_of(v, sysi(v.s, C_KILL(), i0, 0, 0, 0)) ; give(v, 1, r) ; return }
    if name_eq(path, "probe.pid") { give(v, 1, proc_id(v.s)) ; return }
    if name_eq(path, "probe.parent") { give(v, 1, sysi(v.s, C_GETPPID(), 0, 0, 0, 0)) ; return }
    if name_eq(path, "probe.server") { give(v, 1, fd_peer(v.s, 3)) ; return }
    probe_more(v, n, path, a, h, i0, i1)
}

// A cell that has taken over its process: it answers for itself, keeps the token of the next fork and uses it again. The extra child
// ends after three seconds
fn probe_holder(mut v: Worker) {
    mut done = bytes_new(128)
    j_obj(done)
    j_kstr(done, "op", "done")
    j_key(done, "r") ; j_obj(done) ; j_kstr(done, "status", "ok") ; j_kint(done, "value", 1) ; j_kstr(done, "type", "int") ; j_end(done)
    j_end(done)
    tell_server(v, 74, done)
    let me = proc_id(v.s)
    while true {
        let kind = next_frame(v)
        if kind == 0 { proc_exit(v.s, 0) }
        if kind == 82 { reap_ended(v) }
        if kind == 75 {
            mut token = bytes_new(256)
            put_slice(token, v.b.d, 4, v.b.n - 4)
            split(v)
            if proc_id(v.s) != me { worker_loop(v) ; proc_exit(v.s, 0) }
            fork_open(v.s, token)
            probe_child(v, 3000)
        }
    }
}

fn probe_more(mut v: Worker, n: int, path: Bytes, mut a: Bytes, h: int, i0: int, i1: int) {
    if name_eq(path, "probe.fds") {
        let l = list_new(v.svc.ev, 8)
        for fd in irange(0, 256) { if sysi(v.s, C_FCNTL(), fd, 1, 0, 0) >= 0 { list_push(v.svc.ev, l, 1, fd) } }
        give(v, 4, l)
        return
    }
    if name_eq(path, "probe.getenv") { mut o = bytes_new(64) ; if env_get(v.s, a, o) { give_text(v, o) } else { give(v, 5, 0) } ; return }
    // A message of any kind: 74 answer, 81 question, 66 picture
    if name_eq(path, "probe.raw") { mut t = bytes_new(64) ; play_text(v, h, 1, t) ; print_flush(v) ; tell_server(v, i0, t) ; give(v, 0, 0) ; return }
    // A head that announces more than comes, or anything else: the text goes out as it is
    if name_eq(path, "probe.bytes") {
        mut t = bytes_new(64)
        for i in irange(0, v.svc.ev.ln.d[h]) { put(t, play_int(v, h, i)) }
        fd_write_all(v.s, 3, t.d, 0, t.n)
        give(v, 0, 0)
        return
    }
    // A question to the door: fields between bars. The answer with its fields between bars; descriptors are closed, their number is told
    if name_eq(path, "probe.door") {
        for i in irange(0, a.n) { if a.d[i] == 124 { a.d[i] = 0 } }
        ask_door(v, a)
        mut t = bytes_new(128)
        for i in irange(0, min2(v.b.n, 2000)) { if v.b.d[i] == 0 { put(t, 124) } else { put(t, v.b.d[i]) } }
        for i in irange(0, v.got.n) { fd_close(v.s, v.got.d[i]) }
        if v.got.n > 0 { put_str(t, "|+") ; put_int(t, v.got.n) }
        give_text(v, t)
        return
    }
    if name_eq(path, "probe.keep") {
        // The same, but the first descriptor stays open and is returned
        for i in irange(0, a.n) { if a.d[i] == 124 { a.d[i] = 0 } }
        if ask_door(v, a) && v.got.n > 0 { give(v, 1, v.got.d[0]) } else { give(v, 1, 0 - 1) }
        return
    }
    if name_eq(path, "probe.send") { mut t = bytes_new(64) ; play_text(v, h, 1, t) ; let r = no_of(v, fd_write(v.s, i0, t.d, 0, t.n)) ; give(v, 1, r) ; return }
    if name_eq(path, "probe.shut") { let r = no_of(v, sysi(v.s, C_SHUTDOWN(), i0, 2, 0, 0)) ; fd_close(v.s, i0) ; give(v, 1, r) ; return }
    if name_eq(path, "probe.recv") { mut t = bytes_new(64) ; let r = no_of(v, fd_read(v.s, i0, t, 4096)) ; give(v, 1, r) ; return }
    if name_eq(path, "probe.limit") { let ok = proc_limit(v.s, L_FILE(), 1099511627776, 1099511627776) ; give(v, 2, b2i(ok)) ; return }
    if name_eq(path, "probe.exit") { print_flush(v) ; proc_exit(v.s, i0) ; return }
    if name_eq(path, "probe.crash") { print_flush(v) ; mem_copy(v.s, 8, host_addr(v.s.b), 8) ; return }
    if name_eq(path, "probe.close") { fd_close(v.s, 3) ; give(v, 0, 0) ; return }
    if name_eq(path, "probe.memory") {
        // Takes and touches this many megabytes
        mut m = u8_buf(i0 * 1048576)
        mut p = 0
        while p < i0 * 1048576 { m[p] = 1 ; p += 4096 }
        give(v, 1, m[4096])
        return
    }
    if name_eq(path, "probe.mach") {
        // Asks for a service of the system by name; 0 = it was given
        v.s.name.n = 0
        put_str(v.s.name, "bootstrap_port") ; put(v.s.name, 0)
        let at = host_find(v.s.name.d)
        v.s.w[0] = 0
        mem_copy(v.s, host_addr_i(v.s.w), at, 4)
        let port = v.s.w[0]
        v.s.name.n = 0
        put_str(v.s.name, "bootstrap_look_up") ; put(v.s.name, 0)
        let f = host_find(v.s.name.d)
        let c = c_text(v.s, a)
        v.s.h.args[0] = f
        v.s.h.args[1] = port
        v.s.h.args[2] = c
        v.s.h.args[3] = host_addr_i(v.s.w)
        for i in irange(4, 9) { v.s.h.args[i] = 0 }
        let r = i32_of(host_call(v.s.h.args))
        give(v, 1, r)
        return
    }
    if name_eq(path, "probe.unix") {
        // A local socket of another program
        for i in irange(0, 106) { v.s.b[i] = 0 }
        v.s.b[0] = 106
        v.s.b[1] = 1
        for i in irange(0, min2(a.n, 100)) { v.s.b[2 + i] = a.d[i] }
        let fd = sysi(v.s, C_SOCKET(), 1, 1, 0, 0)
        if fd < 0 { give(v, 1, 0 - sys_errno(v.s)) ; return }
        let r = no_of(v, sysi(v.s, C_CONNECT(), fd, host_addr(v.s.b), 106, 0))
        fd_close(v.s, fd)
        give(v, 1, r)
        return
    }
    if name_eq(path, "probe.pids") {
        // How many processes it can see
        mut pids = ints_new(8192)
        give(v, 1, proc_list(v.s, 4, sysi(v.s, C_GETUID(), 0, 0, 0, 0), pids))
        return
    }
    if name_eq(path, "probe.usage") {
        // Counters of a process, 0 = of this one: 1 it can read them, 0 it cannot
        let pid = if i0 == 0 { proc_id(v.s) } else { i0 }
        give(v, 1, b2i(proc_memory(v.s, pid) >= 0))
        return
    }
    if name_eq(path, "probe.flood") {
        mut t = bytes_new(1048576)
        while t.n < 1048576 { put(t, 120) }
        for i in irange(0, i0) { fd_write_all(v.s, 1, t.d, 0, t.n) }
        give(v, 0, 0)
        return
    }
    if name_eq(path, "probe.fill") {
        // Writes this many megabytes to an open descriptor
        mut t = bytes_new(1048576)
        while t.n < 1048576 { put(t, 120) }
        mut sum = 0
        for i in irange(0, i1) { let k = fd_write(v.s, i0, t.d, 0, t.n) ; if k > 0 { sum += k } else { break } }
        give(v, 1, sum)
        return
    }
    if name_eq(path, "probe.spin") {
        // Never ends
        mut x = 1
        while x < 1048576 { x = (x * 7 + 1) & 1048575 }
        give(v, 1, x)
        return
    }
    if name_eq(path, "probe.library") { let c = c_text(v.s, a) ; let r = sys(v.s, C_DLOPEN(), c, 1, 0, 0) ; give(v, 1, b2i(r != 0 && r != 0 - 1)) ; return }
    play_trap(v, n, "name", "there is no such attack")
}

// A compiler that comes to no end
fn probe_compile(mut v: Worker) {
    mut n = 1
    for i in irange(0, v.svc.code.n) { if run_is(v.svc.code.d, i, v.svc.code.n, "// compile for ever") { n = 0 } }
    while n == 0 { v.s.w[5] = v.s.w[5] ^ 1 }
}
