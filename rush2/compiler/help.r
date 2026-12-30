// Work that would make the server wait: finding a host and connecting, talking TLS, programs, tools of other servers, functions of
// the toolchain. The worker gets "later" and one end of a socket pair; the answer comes over it when it is there.

fn H_RUN() -> int { return 1 }       // run + 1, 0 = belongs to the session
fn H_SE() -> int { return 2 }        // session + 1
fn H_KIND() -> int { return 3 }      // 1 connection, 2 connection with TLS, 3 program, 4 tool of another server, 5 function of the toolchain
fn H_PID() -> int { return 4 }
fn H_SOCK() -> int { return 5 }      // from our helper process
fn H_LATER() -> int { return 6 }     // to the worker
fn H_NAME() -> int { return 7 }      // text: as people read it
fn H_ONCE() -> int { return 8 }      // was allowed for one cell only
fn H_IM() -> int { return 9 }        // imported server + 1
fn H_ID() -> int { return 10 }       // number of the call, or of the program
fn H_T0() -> int { return 11 }       // the end of its time, 0 = none
fn H_IN() -> int { return 12 }       // text: bytes of the helper process that are no whole message yet
fn H_OB() -> int { return 13 }       // text: bytes for the worker that did not fit into the socket
fn H_ARGS() -> int { return 14 }     // text: arguments of the tool as JSON
fn H_COLS() -> int { return 15 }
// State: 1 at work, 2 answered: the last bytes go out, 3 goes on in the background (a program, a TLS stream), 4 waits for the user

fn help_new(mut sv: Server, u: int, kind: int, name: Bytes) -> int {
    let h = tb_row(sv.hp, 1)
    tb_set(sv.hp, h, H_RUN(), u + 1)
    tb_set(sv.hp, h, H_SE(), tb(sv.run, u, U_SE()))
    tb_set(sv.hp, h, H_KIND(), kind)
    tb_set(sv.hp, h, H_SOCK(), 0 - 1)
    tb_set(sv.hp, h, H_LATER(), 0 - 1)
    tb_set(sv.hp, h, H_NAME(), st_of(sv.st, name))
    tb_set(sv.hp, h, H_IN(), st_new(sv.st))
    tb_set(sv.hp, h, H_OB(), st_new(sv.st))
    sv.zy.serial += 1
    tb_set(sv.hp, h, H_ID(), sv.zy.serial)
    return h
}

// Ends a row; its process is stopped with everything it started (it leads a session of its own)
fn help_drop(mut sv: Server, h: int) {
    if tb(sv.hp, h, 0) == 0 { return }
    let pid = tb(sv.hp, h, H_PID())
    if pid > 0 {
        proc_kill(sv.s, 0 - pid, 9)
        proc_kill(sv.s, pid, 9)
        proc_reap(sv.s, pid, true)
    }
    fd_close(sv.s, tb(sv.hp, h, H_SOCK()))
    fd_close(sv.s, tb(sv.hp, h, H_LATER()))
    st_free(sv.st, tb(sv.hp, h, H_NAME()))
    st_free(sv.st, tb(sv.hp, h, H_IN()))
    st_free(sv.st, tb(sv.hp, h, H_OB()))
    st_free(sv.st, tb(sv.hp, h, H_ARGS()))
    tb_drop(sv.hp, h)
}

// Answers the question q with "later" and keeps our end
fn help_later(mut sv: Server, q: Ask, h: int) -> bool {
    if !fd_pair(sv.s) { door_no(sv, q, "Limit", "too many open descriptors", 24) ; help_drop(sv, h) ; return false }
    let mine = sv.s.got.d[0]
    let his = sv.s.got.d[1]
    fd_flags(sv.s, mine, true)
    tb_set(sv.hp, h, H_LATER(), mine)
    sv.t.n = 0
    sv.l.n = 0
    let at = frame_begin(sv.t, 65)
    put_str(sv.t, "later")
    ints_push(sv.l, his)
    // Before the message goes: a worker that breaks the rules is dropped there
    wk_hold(sv, q.w, his)
    door_send(sv, q.w, at)
    return true
}

// The real answer: the frame is in sv.t, descriptors in sv.l. The row ends when the bytes are gone, or goes on in the background
fn help_give(mut sv: Server, h: int, stays: bool) {
    let fd = tb(sv.hp, h, H_LATER())
    let k = fd_send_all(sv.s, fd, sv.t.d, 0, min2(sv.t.n, 4096), sv.l)
    if k < 0 && k != 0 - 2 { if !stays { help_drop(sv, h) } ; return }
    let done = max2(k, 0)
    st_put(sv.st, tb(sv.hp, h, H_OB()), sv.t.d, done, sv.t.n - done)
    if stays { tb_set(sv.hp, h, 0, 3) } else { tb_set(sv.hp, h, 0, 2) }
    help_flush(sv, h)
}

fn help_flush(mut sv: Server, h: int) {
    let ob = tb(sv.hp, h, H_OB())
    while st_size(sv.st, ob) > 0 {
        let k = fd_write(sv.s, tb(sv.hp, h, H_LATER()), sv.st.m.d, sv.st.at.d[ob], min2(st_size(sv.st, ob), 262144))
        if k == 0 - 2 { return }
        if k < 0 { st_clear(sv.st, ob) } else { st_drop(sv.st, ob, k) }
    }
    if tb(sv.hp, h, 0) == 2 { help_drop(sv, h) ; return }
    if tb(sv.hp, h, 0) == 3 && tb(sv.hp, h, H_KIND()) != 3 { fd_close(sv.s, tb(sv.hp, h, H_LATER())) ; tb_set(sv.hp, h, H_LATER(), 0 - 1) }
}

// "ok" and a text
fn help_ok(mut sv: Server, h: int, text: Bytes) {
    sv.t.n = 0
    sv.l.n = 0
    let at = frame_begin(sv.t, 65)
    put_str(sv.t, "ok") ; put(sv.t, 0)
    put_slice(sv.t, text.d, 0, text.n)
    frame_end(sv.t, at)
    help_give(sv, h, false)
}
fn help_not(mut sv: Server, h: int, name: str, text: Bytes) {
    sv.t.n = 0
    sv.l.n = 0
    let at = frame_begin(sv.t, 65)
    put_str(sv.t, name) ; put(sv.t, 0)
    put_plain(sv.t, text.d, 0, min2(text.n, 2000)) ; put(sv.t, 0)
    put_int(sv.t, 0)
    frame_end(sv.t, at)
    help_give(sv, h, false)
}
fn help_no(mut sv: Server, h: int, name: str, text: str) {
    mut t = bytes_new(128)
    put_str(t, text)
    help_not(sv, h, name, t)
}

// Does the worker of this run only wait for us? Then another one may use the processor
fn run_waits(sv: Server, u: int) -> bool {
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, H_RUN()) == u + 1 && (tb(sv.hp, h, 0) == 1 || tb(sv.hp, h, 0) == 4) { return true }
    }
    return false
}

fn help_polls(mut sv: Server) {
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) != 0 {
            if tb(sv.hp, h, 0) == 1 { polls_add(sv.p, tb(sv.hp, h, H_SOCK()), 1, TAG_HP() + h * 2) }
            if tb(sv.hp, h, H_KIND()) != 3 {
                mut what = 1
                if st_size(sv.st, tb(sv.hp, h, H_OB())) > 0 { what = 4 }
                polls_add(sv.p, tb(sv.hp, h, H_LATER()), what, TAG_HP() + h * 2 + 1)
            }
        }
    }
}

fn help_event(mut sv: Server, h: int, worker: bool, seen: int) {
    if tb(sv.hp, h, 0) == 0 { return }
    if worker {
        if (seen & 4) != 0 { help_flush(sv, h) ; return }
        // The worker closed its end: nobody waits for this any more
        if tb(sv.hp, h, H_KIND()) == 4 { im_forget(sv, h) }
        help_drop(sv, h)
        return
    }
    if tb(sv.hp, h, 0) == 1 { help_read(sv, h) }
}

// ---- connections ------------------------------------------------------------------------------------------------
// The connections of this run and its session; all of them when u < 0. Those a program has ended are dropped here: our second
// descriptor alone would keep them open, and the other side would never learn of the end. A write of no bytes tells
fn open_connections(mut sv: Server, u: int) -> int {
    mut n = 0
    mut e = 0
    if u >= 0 { e = tb(sv.run, u, U_SE()) }
    for f in irange(0, sv.fds.n) {
        if tb(sv.fds, f, 0) == 0 || tb(sv.fds, f, FD_KIND()) != 2 { continue }
        if sysi(sv.s, C_SEND(), tb(sv.fds, f, FD_FD()), host_addr(sv.s.b), 0, 0) < 0 {
            if sys_errno(sv.s) == 32 { fds_drop(sv, f) ; continue }
        }
        if u < 0 || tb(sv.fds, f, FD_RUN()) == u + 1 || (e > 0 && tb(sv.fds, f, FD_SE()) == e) { n += 1 }
    }
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) == 1 && tb(sv.hp, h, H_KIND()) <= 2 {
            if u < 0 || tb(sv.hp, h, H_RUN()) == u + 1 || (e > 0 && tb(sv.hp, h, H_SE()) == e) { n += 1 }
        }
    }
    return n
}

// connect HOST PORT, tls HOST PORT, listen ADDRESS PORT
fn door_net(mut sv: Server, q: Ask) {
    mut t = bytes_new(128)
    mut wish = bytes_new(128)
    mut e = bytes_new(128)
    let listens = ask_is(q, 0, "listen")
    if listens { put_str(t, "listen:") } else { put_str(t, "net:") }
    ask_put(q, 1, t)
    put(t, 58)
    ask_put(q, 2, t)
    if !door_wish(sv, t.d, 0, t.n, wish, e) { door_not(sv, q, "Invalid", e, 22) ; return }
    if near_right(wish.d, 0, wish.n) { door_no(sv, q, "Invalid", "a port is a number from 1 to 65535", 22) ; return }
    let who = net_giver(sv, q, wish)
    if who == 0 { door_denied(sv, q, wish) ; return }
    if !door_bounds(sv, q, wish) { return }
    if open_connections(sv, q.u) >= 64 { door_no(sv, q, "Limit", "this session has 64 open connections already: close some first", 24) ; return }
    if open_connections(sv, 0 - 1) >= 512 { door_no(sv, q, "Limit", "there are 512 open connections in all sessions together", 24) ; return }
    t.n = 0
    put_right(sv.pl, wish.d, 0, wish.n, t)
    if listens { net_listen(sv, q, wish, t, who) ; return }
    // Looking up the name and connecting can take seconds: another process does it
    let h = help_new(sv, q.u, 1 + b2i(ask_is(q, 0, "tls")), t)
    tb_set(sv.hp, h, H_ONCE(), b2i(who == 3))
    tb_set(sv.hp, h, H_T0(), sv.now + 60000000000)
    mut args = bytes_new(128)
    put_str(args, "rush") ; put(args, 0)
    put_str(args, "net") ; put(args, 0)
    if ask_is(q, 0, "tls") { put_str(args, "tls") } else { put_str(args, "connect") }
    put(args, 0)
    let from = 4
    mut z = wish.n
    while wish.d[z - 1] != 58 { z -= 1 }
    put_slice(args, wish.d, from, z - 1 - from) ; put(args, 0)
    put_slice(args, wish.d, z, wish.n - z) ; put(args, 0)
    put_int(args, b2i(net_is_local(sv, q, wish))) ; put(args, 0)
    if !fd_pair(sv.s) { help_drop(sv, h) ; door_no(sv, q, "Limit", "too many open descriptors", 24) ; return }
    let mine = sv.s.got.d[0]
    let his = sv.s.got.d[1]
    fd_flags(sv.s, mine, true)
    let pid = help_start(sv, args, his)
    fd_close(sv.s, his)
    tb_set(sv.hp, h, H_SOCK(), mine)
    tb_set(sv.hp, h, H_PID(), max2(pid, 0))
    if pid < 0 { help_drop(sv, h) ; door_no(sv, q, "Failed", "the process that connects does not start", 5) ; return }
    kq_watch(sv.s, sv.op.kq, pid)
    help_later(sv, q, h)
}

// The program itself with other arguments; descriptor 3 leads to us
fn help_start(mut sv: Server, args: Bytes, fd: int) -> int {
    mut env = bytes_new(16)
    mut dir = bytes_new(4)
    put_str(env, "PATH=/usr/bin:/bin") ; put(env, 0)
    put(dir, 47)
    sv.l.n = 0
    ints_push(sv.l, 0 - 1)
    ints_push(sv.l, 0 - 1)
    ints_push(sv.l, 0 - 1)
    ints_push(sv.l, fd)
    return proc_spawn(sv.s, sv.tx.me, args, env, sv.l, dir, 1024)
}

// A host of the own network is reached only with a right that says so
fn net_giver(mut sv: Server, q: Ask, wish: Bytes) -> int {
    let k = door_giver(sv, q.u, wish)
    if k > 0 { return k }
    mut t = bytes_new(wish.n + 8)
    put_slice(t, wish.d, 0, wish.n) ; put_str(t, ":local")
    return door_giver(sv, q.u, t)
}
fn net_is_local(mut sv: Server, q: Ask, wish: Bytes) -> bool {
    mut t = bytes_new(wish.n + 8)
    put_slice(t, wish.d, 0, wish.n) ; put_str(t, ":local")
    return door_giver(sv, q.u, t) > 0
}

// The helper process has said something: one frame with the connection, or with an error
fn help_read(mut sv: Server, h: int) {
    mut b = bytes_new(4096)
    let k = fd_receive(sv.s, tb(sv.hp, h, H_SOCK()), b, 4096)
    if k == 0 - 2 { return }
    mut fd = 0 - 1
    for i in irange(0, sv.s.got.n) {
        if fd < 0 { fd = sv.s.got.d[i] } else { fd_close(sv.s, sv.s.got.d[i]) }
    }
    let name = tb(sv.hp, h, H_NAME())
    if k <= 0 { fd_close(sv.s, fd) ; help_no(sv, h, "Failed", "the process that connects has ended") ; return }
    if b.n < 5 || b.d[0] != 65 || le32(b.d, 1) != b.n - 5 { fd_close(sv.s, fd) ; help_no(sv, h, "Failed", "the process that connects said something else") ; return }
    let u = tb(sv.hp, h, H_RUN()) - 1
    sv.t.n = 0
    sv.l.n = 0
    put_slice(sv.t, b.d, 0, b.n)
    if fd < 0 || !run_is(b.d, 5, b.n, "ok") { fd_close(sv.s, fd) ; help_give(sv, h, false) ; return }
    ints_push(sv.l, fd)
    // Our second descriptor: with it the connection can be ended for every copy
    mut t = bytes_new(128)
    st_get(sv.st, name, t)
    let own = sysi(sv.s, C_DUP(), fd, 0, 0, 0)
    fd_flags(sv.s, own, false)
    if u >= 0 {
        let f = door_row(sv, u, 2, own, t)
        tb_set(sv.fds, f, FD_ONCE(), tb(sv.hp, h, H_ONCE()))
        mut line = bytes_new(128)
        put_str(line, "connected to ")
        put_slice(line, t.d, 4, t.n - 4)
        did_line(sv, u, line)
        door_was_read(sv, u, t)
    } else { fd_close(sv.s, own) }
    help_give(sv, h, tb(sv.hp, h, H_KIND()) == 2)
    fd_close(sv.s, fd)
}

fn net_listen(mut sv: Server, q: Ask, wish: Bytes, name: Bytes, who: int) {
    // The normal form of the address decides, never the text of the program
    mut z = wish.n
    while wish.d[z - 1] != 58 { z -= 1 }
    let a = 7
    mut addr = bytes_new(32)
    mut port = 0
    for i in irange(z, wish.n) { port = port * 10 + wish.d[i] - 48 }
    mut six = false
    if !ip4_read(wish.d, a, z - 1, addr) {
        six = ip6_read(wish.d, a + 1, z - 2, addr)
        if !six { door_no(sv, q, "Invalid", "listen wants an address of this machine", 22) ; return }
    }
    mut fam = 2
    if six { fam = 30 }
    let fd = sysi(sv.s, C_SOCKET(), fam, 1, 0, 0)
    if fd < 0 { door_failed(sv, q, "no socket") ; return }
    fd_flags(sv.s, fd, false)
    sv.s.w[0] = 1
    sysi6(sv.s, C_SETSOCKOPT(), fd, 65535, 4, host_addr_i(sv.s.w), 4)
    let size = put_sockaddr(sv.s, addr, port)
    if sysi(sv.s, C_BIND(), fd, host_addr(sv.s.b), size, 0) != 0 { door_failed(sv, q, "this port is taken, or the address is not ours") ; fd_close(sv.s, fd) ; return }
    if sysi(sv.s, C_LISTEN(), fd, 64, 0, 0) != 0 { door_failed(sv, q, "this port cannot be used") ; fd_close(sv.s, fd) ; return }
    let own = sysi(sv.s, C_DUP(), fd, 0, 0, 0)
    fd_flags(sv.s, own, false)
    let f = door_row(sv, q.u, 2, own, name)
    tb_set(sv.fds, f, FD_ONCE(), b2i(who == 3))
    mut line = bytes_new(128)
    put_str(line, "accepts connections: ")
    put_slice(line, name.d, 0, name.n)
    if port == 0 {
        sv.s.w[0] = 28
        if sysi(sv.s, C_GETSOCKNAME(), fd, host_addr(sv.s.b), host_addr_i(sv.s.w), 0) == 0 { put_str(line, ", the system chose port ") ; put_int(line, sv.s.b[2] * 256 + sv.s.b[3]) }
    }
    did_line(sv, q.u, line)
    let at = door_ok(sv)
    ints_push(sv.l, fd)
    door_send(sv, q.w, at)
    fd_close(sv.s, fd)
}

// The C structure of an address (4 or 16 bytes) and a port at the start of s.b; its size
fn put_sockaddr(mut s: Sys, a: Bytes, port: int) -> int {
    for i in irange(0, 28) { s.b[i] = 0 }
    s.b[2] = port >> 8
    s.b[3] = port & 255
    if a.n == 4 {
        s.b[0] = 16
        s.b[1] = 2
        for i in irange(0, 4) { s.b[4 + i] = a.d[i] }
        return 16
    }
    s.b[0] = 28
    s.b[1] = 30
    for i in irange(0, 16) { s.b[8 + i] = a.d[i] }
    return 28
}

// ---- the helper process that connects ------------------------------------------------------------------------------------
// rush net MODE HOST PORT LOCAL, descriptor 3 leads to the server. LOCAL = 1: the right says that the host is in the own network
fn net_main() -> int {
    mut s = sys_new()
    sysi(s, C_SIGNAL(), 13, 1, 0, 0)
    sysi(s, C_ALARM(), 60, 0, 0, 0)
    mut host = bytes_new(256)
    mut e = bytes_new(256)
    put_str(host, io_arg(2))
    mut port = 0
    let p = io_arg(3)
    for i in irange(0, len(p)) { port = port * 10 + p[i] - 48 }
    let near = io_arg(4)[0] == 49
    mut addrs = bytes_new(256)
    if !net_lookup(s, host, near, addrs, e) { net_say(s, e, 0 - 1) ; return 1 }
    let secure = io_arg(1)[0] == 116
    let fd = if secure { net_secure(host, addrs, port, e) } else { net_connect(s, addrs, port, e) }
    if fd < 0 { net_say(s, e, 0 - 1) ; return 1 }
    // The protected stream runs in this process for as long as somebody uses it: until the server closes its end
    if secure { sysi(s, C_ALARM(), 0, 0, 0, 0) }
    net_say(s, e, fd)
    return 0
}

// The frame in the form the worker will read it
fn net_say(mut s: Sys, e: Bytes, fd: int) {
    mut o = bytes_new(e.n + 16)
    let at = frame_begin(o, 65)
    put_slice(o, e.d, 0, e.n)
    frame_end(o, at)
    fd_send(s, 3, o.d, 0, o.n, fd, 0 - 1)
    // A socket on its way that nobody holds can lose what it has received: wait until the server closes its end
    mut rest = bytes_new(16)
    if fd >= 0 { while fd_read(s, 3, rest, 1) > 0 { rest.n = 0 } }
}

fn net_why(mut e: Bytes, name: str, host: Bytes, text: str, no: int) {
    e.n = 0
    put_str(e, name) ; put(e, 0)
    put_slice(e, host.d, 0, host.n)
    put_str(e, text) ; put(e, 0)
    put_int(e, no)
}

// All addresses of a host: one byte 4 or 16 and the bytes for each. false: there is none, or one of them is not public
fn net_lookup(mut s: Sys, host: Bytes, near: bool, mut o: Bytes, mut e: Bytes) -> bool {
    // An address in the right itself
    mut lit = bytes_new(16)
    if ip4_read(host.d, 0, host.n, lit) { put(o, 4) ; put_slice(o, lit.d, 0, 4) ; return true }
    lit.n = 0
    if host.d[0] == 91 { if ip6_read(host.d, 1, host.n - 1, lit) { put(o, 16) ; put_slice(o, lit.d, 0, 16) ; return true } }
    let own = host.n == 9 && run_is(host.d, 0, 9, "localhost")
    for i in irange(0, 8) { s.w[i] = 0 }
    s.w[1] = 1                                  // SOCK_STREAM
    let c = c_text(s, host)
    let r = sysi(s, C_GETADDRINFO(), c, 0, host_addr_i(s.w), host_addr_i(s.w) + 64)
    if r != 0 { net_why(e, "NotFound", host, ": there is no host with this name, or no network", r) ; return false }
    mut at = s.w[8]
    let first = at
    for n in irange(0, 64) {
        if at == 0 { break }
        mem_copy(s, host_addr_i(s.w), at, 48)
        let fam = (s.w[0] >> 32) & 4294967295
        let sa = s.w[4]
        at = s.w[5]
        lit.n = 0
        if fam == 2 { mem_copy(s, host_addr(s.b), sa, 16) ; put_slice(lit, s.b, 4, 4) }
        if fam == 30 { mem_copy(s, host_addr(s.b), sa, 28) ; put_slice(lit, s.b, 8, 16) }
        if lit.n > 0 {
            let open = ip_public(lit.d, 0, lit.n)
            if own != ip_own(lit) || (!open && !near && !own) {
                net_why(e, "Denied", host, ": this name leads to an address of the own network. The right has to say so (add `:local`), or name the address", 1)
                sysi(s, C_FREEADDRINFO(), first, 0, 0, 0)
                return false
            }
            put(o, lit.n)
            put_slice(o, lit.d, 0, lit.n)
        }
    }
    sysi(s, C_FREEADDRINFO(), first, 0, 0, 0)
    if o.n == 0 { net_why(e, "NotFound", host, ": this name has no address", 0) ; return false }
    return true
}

// 127.0.0.1 and ::1
fn ip_own(a: Bytes) -> bool {
    if a.n == 4 { return a.d[0] == 127 }
    for i in irange(0, 15) { if a.d[i] != 0 { return false } }
    return a.d[15] == 1
}

// TLS by the network framework of the system (runtime/arm64/tls.S), only to the addresses that were compared with the right
fn net_secure(host: Bytes, addrs: Bytes, port: int, mut e: Bytes) -> int {
    mut h = host_new()
    // Rows of 40 bytes: family, port, 16 bytes, scope
    mut rows = u8_buf(33 * 40)
    mut n = 0
    mut at = 0
    while at < addrs.n && n < 32 {
        let size = addrs.d[at]
        rows[n * 40] = if size == 16 { 6 } else { 4 }
        for i in irange(0, size) { rows[n * 40 + 16 + i] = addrs.d[at + 1 + i] }
        at += 1 + size
        n += 1
    }
    let now = host_c(h, "rt_now", 0, 0, 0, 0)
    let fd = host_c6(h, "rt_tls_open", host_addr(host.d), host.n, port, host_addr(rows), n, now + 20000000000)
    if fd >= 0 { e.n = 0 ; put_str(e, "ok") ; put(e, 0) ; put_slice(e, host.d, 0, host.n) ; return fd }
    if fd == 0 - 1005 { net_why(e, "Failed", host, ": the certificate of this host is not accepted, so nothing was sent", 0) } else {
        if fd == 0 - 60 { net_why(e, "Failed", host, " does not answer", 60) } else { net_why(e, "Failed", host, ": no protected connection can be made", max2(0 - fd, 0)) }
    }
    return 0 - 1
}

fn net_connect(mut s: Sys, addrs: Bytes, port: int, mut e: Bytes) -> int {
    mut at = 0
    mut why = 60
    while at < addrs.n {
        let n = addrs.d[at]
        mut a = bytes_new(16)
        put_slice(a, addrs.d, at + 1, n)
        at += 1 + n
        mut fam = 2
        if n == 16 { fam = 30 }
        let fd = sysi(s, C_SOCKET(), fam, 1, 0, 0)
        if fd >= 0 {
            fd_flags(s, fd, true)
            let size = put_sockaddr(s, a, port)
            mut ok = sysi(s, C_CONNECT(), fd, host_addr(s.b), size, 0) == 0
            if !ok {
                why = sys_errno(s)
                if why == 36 {
                    why = 60
                    if fd_wait(s, fd, 4, 10000) {
                        s.w[0] = 0
                        s.w[1] = 4
                        sysi6(s, C_GETSOCKOPT(), fd, 65535, 4103, host_addr_i(s.w), host_addr_i(s.w) + 8)
                        why = s.w[0] & 4294967295
                        ok = why == 0
                    }
                }
            }
            if ok {
                // The worker gets a socket that waits, and no signal when the other side is gone
                sysi(s, C_FCNTL(), fd, 4, 2, 0)
                s.w[0] = 1
                sysi6(s, C_SETSOCKOPT(), fd, 65535, 4130, host_addr_i(s.w), 4)
                e.n = 0
                put_str(e, "ok") ; put(e, 0)
                put_ip(e, a)
                return fd
            }
            fd_close(s, fd)
        }
    }
    mut none = bytes_new(4)
    if why == 61 { net_why(e, "Failed", none, "the host refuses the connection: nothing listens on this port", why) } else {
        if why == 60 { net_why(e, "Failed", none, "the host does not answer (10 seconds for each address)", why) } else { net_why(e, "Failed", none, "the connection cannot be made", why) }
    }
    return 0 - 1
}

fn put_ip(mut o: Bytes, a: Bytes) {
    if a.n == 4 {
        for i in irange(0, 4) { if i > 0 { put(o, 46) } ; put_int(o, a.d[i]) }
        return
    }
    for i in irange(0, 8) { if i > 0 { put(o, 58) } ; put_hex(o, (a.d[i * 2] << 8) + a.d[i * 2 + 1], 1) }
}

// ---- programs --------------------------------------------------------------------------------------------------------------
// spawn PROGRAM DIR ARG...
fn door_spawn(mut sv: Server, q: Ask) {
    mut t = bytes_new(256)
    mut wish = bytes_new(256)
    mut e = bytes_new(128)
    put_str(t, "proc:")
    ask_put(q, 1, t)
    if !door_wish(sv, t.d, 0, t.n, wish, e) { door_not(sv, q, "Invalid", e, 22) ; return }
    let who = door_giver(sv, q.u, wish)
    if who == 0 { door_denied(sv, q, wish) ; return }
    if !door_bounds(sv, q, wish) { return }
    mut dir = bytes_new(256)
    t.n = 0
    ask_put(q, 2, t)
    if t.n > 0 {
        mut full = bytes_new(256)
        if !path_full(sv.pl, t.d, 0, t.n, full, e) { door_not(sv, q, "Invalid", e, 22) ; return }
        while full.n > 1 && full.d[full.n - 1] == 47 { full.n -= 1 }
        put_real(sv.s, full, dir)
    } else { put_slice(dir, sv.pl.root.d, 0, sv.pl.root.n) }
    if dir.n == 0 { put(dir, 47) }
    mut path = bytes_new(256)
    put_slice(path, wish.d, 5, wish.n - 5)
    mut args = bytes_new(1024)
    mut line = bytes_new(256)
    put_str(line, "started ")
    put_slice(line, path.d, 0, path.n)
    put_slice(args, path.d, 0, path.n) ; put(args, 0)
    for k in irange(3, q.f.n / 2 - q.i) {
        ask_put(q, k, args) ; put(args, 0)
        if line.n < 200 { put(line, 32) ; ask_put(q, k, line) }
    }
    if line.n > 300 { line.n = cut_at(line.d, 0, line.n, 300) ; put_str(line, " [cut]") }
    // Pipes for input, output, errors, and one that tells how it ended
    mut ends = ints_new(8)
    for k in irange(0, 4) {
        if !fd_pipe(sv.s) {
            for i in irange(0, ends.n) { fd_close(sv.s, ends.d[i]) }
            door_no(sv, q, "Limit", "too many open descriptors", 24)
            return
        }
        ints_push(ends, sv.s.got.d[0])
        ints_push(ends, sv.s.got.d[1])
    }
    mut env = bytes_new(512)
    prog_env(sv, env)
    sv.l.n = 0
    ints_push(sv.l, ends.d[0])
    ints_push(sv.l, ends.d[3])
    // Keep the four-descriptor reply. The unused error pipe reaches EOF immediately.
    if ask_is(q, 0, "spawn_piped") { ints_push(sv.l, 0 - 1) } else { ints_push(sv.l, ends.d[5]) }
    let pid = proc_spawn(sv.s, path, args, env, sv.l, dir, 1024)
    fd_close(sv.s, ends.d[0])
    fd_close(sv.s, ends.d[3])
    fd_close(sv.s, ends.d[5])
    if pid < 0 {
        fd_close(sv.s, ends.d[1]) ; fd_close(sv.s, ends.d[2]) ; fd_close(sv.s, ends.d[4]) ; fd_close(sv.s, ends.d[6]) ; fd_close(sv.s, ends.d[7])
        door_no(sv, q, "Failed", "the program cannot be started", 8)
        return
    }
    let h = help_new(sv, q.u, 3, path)
    tb_set(sv.hp, h, 0, 3)
    tb_set(sv.hp, h, H_PID(), pid)
    tb_set(sv.hp, h, H_ONCE(), b2i(who == 3))
    fd_flags(sv.s, ends.d[7], true)
    tb_set(sv.hp, h, H_LATER(), ends.d[7])
    kq_watch(sv.s, sv.op.kq, pid)
    did_line(sv, q.u, line)
    door_was_read(sv, q.u, path)
    let at = door_ok(sv)
    put(sv.t, 0)
    put_int(sv.t, tb(sv.hp, h, H_ID()))
    ints_push(sv.l, ends.d[1])
    ints_push(sv.l, ends.d[2])
    ints_push(sv.l, ends.d[4])
    ints_push(sv.l, ends.d[6])
    door_send(sv, q.w, at)
    fd_close(sv.s, ends.d[1]) ; fd_close(sv.s, ends.d[2]) ; fd_close(sv.s, ends.d[4]) ; fd_close(sv.s, ends.d[6])
}

// A program gets the variables that programs need, and none that may hold a secret: its output is read by the model
fn prog_env(mut sv: Server, mut o: Bytes) {
    for i in irange(0, 16) {
        mut name = bytes_new(16)
        if !word_at("PATH HOME USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TMPDIR", i, name) { break }
        mut v = bytes_new(128)
        if env_get(sv.s, name, v) {
            put_slice(o, name.d, 0, name.n) ; put(o, 61)
            put_slice(o, v.d, 0, v.n) ; put(o, 0)
        }
    }
    put_str(o, "TERM=dumb") ; put(o, 0)
}

fn door_kill(mut sv: Server, q: Ask) {
    let id = ask_int(q, 1)
    let sig = ask_int(q, 2)
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) == 3 && tb(sv.hp, h, H_KIND()) == 3 && tb(sv.hp, h, H_ID()) == id && tb(sv.hp, h, H_SE()) == tb(sv.run, q.u, U_SE()) {
            if sig < 1 || sig > 31 { break }
            proc_kill(sv.s, 0 - tb(sv.hp, h, H_PID()), sig)
            let at = door_ok(sv)
            door_send(sv, q.w, at)
            return
        }
    }
    door_no(sv, q, "NotFound", "this program has ended, or it is not one of this session", 3)
}

// Processes that ended, from the queue of the kernel
fn help_ends(mut sv: Server) {
    while true {
        let pid = kq_next(sv.s, sv.op.kq)
        if pid <= 0 { return }
        proc_reap(sv.s, pid, true)
        let status = sv.s.status
        mut found = false
        for h in irange(0, sv.hp.n) {
            if tb(sv.hp, h, 0) != 0 && tb(sv.hp, h, H_PID()) == pid && !found {
                found = true
                tb_set(sv.hp, h, H_PID(), 0)
                if tb(sv.hp, h, H_KIND()) == 3 { prog_ended(sv, h, status) } else {
                    if tb(sv.hp, h, 0) == 1 { help_read(sv, h) } else { if tb(sv.hp, h, 0) == 3 { help_drop(sv, h) } }
                }
            }
        }
        if !found { im_ended(sv, pid, status) }
    }
}

fn prog_ended(mut sv: Server, h: int, status: int) {
    mut o = bytes_new(64)
    let at = frame_begin(o, 65)
    put_str(o, "ok") ; put(o, 0)
    if status >= 256 { put_str(o, "signal") ; put(o, 0) ; put_int(o, status - 256) } else { put_str(o, "exit") ; put(o, 0) ; put_int(o, status) }
    put(o, 0) ; put_int(o, 0)
    put(o, 0) ; put_int(o, 0)
    put(o, 0) ; put_int(o, 0)
    frame_end(o, at)
    fd_write(sv.s, tb(sv.hp, h, H_LATER()), o.d, 0, o.n)
    help_drop(sv, h)
}

// The end of a run or a session
fn help_forget(mut sv: Server, run: int, se: int, kept: bool) {
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) != 0 && ((run > 0 && tb(sv.hp, h, H_RUN()) == run) || (se > 0 && tb(sv.hp, h, H_SE()) == se)) {
            if kept && tb(sv.hp, h, 0) == 3 && tb(sv.hp, h, H_ONCE()) == 0 { tb_set(sv.hp, h, H_RUN(), 0) } else {
                if tb(sv.hp, h, H_KIND()) == 4 { im_forget(sv, h) }
                help_drop(sv, h)
            }
        }
    }
}

fn help_end(mut sv: Server) {
    for h in irange(0, sv.hp.n) { help_drop(sv, h) }
}

// Calls that took too long
fn help_watch(mut sv: Server) -> int {
    mut next = 0 - 1
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) == 1 && tb(sv.hp, h, H_T0()) > 0 {
            let left = tb(sv.hp, h, H_T0()) - sv.now
            if left <= 0 {
                if tb(sv.hp, h, H_KIND()) == 4 { im_forget(sv, h) }
                help_no(sv, h, "Failed", "no answer came in time")
            } else { next = sooner(next, left) }
        }
    }
    return next
}
