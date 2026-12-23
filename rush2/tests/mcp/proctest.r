// What compiler/proc.r promises, one line per promise: "ok name" or "BAD name"
fn told(mut o: Bytes, good: bool, name: str) {
    if good { put_str(o, "ok ") } else { put_str(o, "BAD ") }
    put_str(o, name)
    put(o, 10)
}

fn test_time(mut s: Sys, mut o: Bytes) {
    let a = now_ns(s)
    let b = now_ns(s)
    told(o, a > 0 && b >= a && b - a < 1000000000, "clock")
    mut t = bytes_new(64)
    put_time(t, 1766424600000) ; put(t, 32) ; put_time(t, 0) ; put(t, 32) ; put_time(t, 1709164800000) ; put(t, 32) ; put_time(t, 4102444799000)
    mut w = bytes_new(64)
    put_str(w, "2025-12-22T17:30:00Z 1970-01-01T00:00:00Z 2024-02-29T00:00:00Z 2099-12-31T23:59:59Z")
    told(o, t.n == w.n && bytes_begin(t, w), "calendar")
}

fn test_digest(mut s: Sys, mut o: Bytes) {
    mut x = bytes_new(64)
    put_str(x, "abc")
    mut d = bytes_new(64)
    sha256(s, x.d, 0, 3, d)
    mut h = bytes_new(128)
    put_hexes(h, d.d, 0, 32)
    mut w = bytes_new(128)
    put_str(w, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    told(o, bytes_begin(h, w), "sha256")
    mut k = bytes_new(64)
    put_str(k, "Jefe")
    x.n = 0
    put_str(x, "what do ya want for nothing?")
    d.n = 0
    hmac256(s, k, x.d, 0, x.n, d)
    h.n = 0
    put_hexes(h, d.d, 0, 32)
    w.n = 0
    put_str(w, "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
    told(o, bytes_begin(h, w), "hmac")
    d.n = 0
    put_random(s, d, 16)
    mut e = bytes_new(64)
    put_random(s, e, 16)
    told(o, d.n == 16 && !bytes_begin(d, e), "random")
}

// A locked child gets a file and gives back what it could do
fn locked_child(mut s: Sys, sock: int) {
    mut m = bytes_new(256)
    let good = lock_apply(s)
    put(m, 48 + b2i(good))
    mut b = bytes_new(256)
    let k = fd_receive(s, sock, b, 1)
    put(m, 48 + b2i(k == 1 && s.got.n == 2))
    mut c = bytes_new(256)
    let r = fd_read(s, s.got.d[0], c, 16)
    put(m, 48 + b2i(r > 0))
    put(m, 48 + b2i(proc_kill(s, sysi(s, C_GETPPID(), 0, 0, 0, 0), 0) != 0))
    put(m, 48 + b2i(sysi(s, C_FORK(), 0, 0, 0, 0) < 0))
    // With a token: one fork, and the child gives the right back for both
    b.n = 0
    fd_receive(s, sock, b, 1024)
    let h = fork_open(s, b)
    let kid = proc_fork(s)
    if kid == 0 {
        fork_shut(s, h)
        let again = proc_fork(s)
        if again == 0 { proc_exit(s, 0) }
        mut q = bytes_new(16)
        put(q, 48 + b2i(again < 0))
        fd_write_all(s, sock, q.d, 0, 1)
        proc_exit(s, 0)
    }
    put(m, 48 + b2i(kid > 0))
    proc_reap(s, kid, true)
    put(m, 48 + b2i(proc_fork(s) < 0))
    fd_write_all(s, sock, m.d, 0, m.n)
    proc_exit(s, 7)
}

fn test_lock(mut s: Sys, mut o: Bytes) {
    told(o, !lock_outer(s), "no outer sandbox")
    let a = now_ns(s)
    told(o, lock_prepare(s) == 2, "profile with extension")
    let b = now_ns(s)
    fd_pair(s)
    let mine = s.got.d[0]
    let theirs = s.got.d[1]
    let kid = proc_fork(s)
    if kid == 0 { fd_close(s, mine) ; locked_child(s, theirs) }
    fd_close(s, theirs)
    let path = c_str(s, "/usr/share/dict/words")
    let f = sysi(s, C_OPEN(), path, 0, 0, 0)
    mut x = bytes_new(64)
    put(x, 1)
    told(o, fd_send(s, mine, x.d, 0, 1, f, f) == 1, "send descriptors")
    // The next message must not run into the first one
    let kq = kq_new(s)
    told(o, kq_watch(s, kq, kid), "watch a process")
    mut t = bytes_new(1024)
    lock_token(s, s.class, t)
    told(o, t.n > 20, "token")
    fd_write_all(s, mine, t.d, 0, t.n)
    mut m = bytes_new(256)
    while true {
        let k = fd_read(s, mine, m, 64)
        if k <= 0 && k != 0 - 2 { break }
    }
    m.n = m.n
    mut good = m.n == 8
    for i in irange(0, m.n) { if m.d[i] != 49 { good = false } }
    told(o, good, "locked child: lock, descriptors, read, no signal, no fork, no second fork in the child, one fork, no fork after it")
    if !good { put_slice(o, m.d, 0, m.n) ; put(o, 10) }
    fd_wait(s, kq, 1, 5000)
    told(o, kq_next(s, kq) == kid && s.status == 7, "end of a process with its status")
    proc_reap(s, kid, true)
    told(o, s.status == 7, "reap")
    if io_argc() > 0 {
        put_str(o, "profile us ") ; put_int(o, (b - a) / 1000) ; put(o, 10)
    }
}

fn test_spawn(mut s: Sys, mut o: Bytes) {
    mut path = bytes_new(64)
    put_str(path, "/bin/sh")
    mut args = bytes_new(64)
    put_str(args, "sh") ; put(args, 0) ; put_str(args, "-c") ; put(args, 0)
    put_str(args, "echo $ONE $HOME; pwd; ls /dev/fd | wc -l; exit 3") ; put(args, 0)
    mut env = bytes_new(64)
    put_str(env, "ONE=two") ; put(env, 0) ; put_str(env, "PATH=/usr/bin:/bin") ; put(env, 0)
    mut fds = ints_new(8)
    sysi(s, C_PIPE(), host_addr_i(s.w), 0, 0, 0)
    let r = s.w[0] & 4294967295
    let w = s.w[0] >> 32
    fd_flags(s, r, false) ; fd_flags(s, w, false)
    ints_push(fds, 0 - 1) ; ints_push(fds, w) ; ints_push(fds, 0 - 1)
    mut dir = bytes_new(64)
    put_str(dir, "/usr")
    let pid = proc_spawn(s, path, args, env, fds, dir, 1024)
    fd_close(s, w)
    mut m = bytes_new(256)
    while fd_read(s, r, m, 256) > 0 { fd_close(s, 0 - 1) }
    proc_reap(s, pid, true)
    mut want = bytes_new(64)
    put_str(want, "two") ; put(want, 10) ; put_str(want, "/usr") ; put(want, 10)
    told(o, pid > 0 && s.status == 3 && bytes_begin(m, want), "start a program with its own environment and directory")
    if !bytes_begin(m, want) { put_slice(o, m.d, 0, m.n) }
    mut name = bytes_new(16)
    put_str(name, "PATH")
    mut v = bytes_new(64)
    told(o, env_get(s, name, v) && v.n > 0, "environment")
    put_str(name, "_THAT_DOES_NOT_EXIST")
    told(o, !env_get(s, name, v), "missing variable")
    v.n = 0
    put_exe_path(s, v)
    told(o, v.n > 8 && v.d[0] == 47, "own path")
}

fn test_limits(mut s: Sys, mut o: Bytes) {
    let kid = proc_fork(s)
    if kid == 0 {
        proc_limit(s, L_CPU(), 1, 1)
        while now_ns(s) > 0 { fd_close(s, 0 - 1) }
        proc_exit(s, 0)
    }
    let mem = proc_memory(s, kid)
    told(o, mem > 0, "memory of a process")
    told(o, proc_unique(s, kid) && s.w[2] > s.w[3] && s.w[3] > 0, "unique numbers")
    mut l = ints_new(16)
    let n = proc_list(s, 4, sysi(s, C_GETUID(), 0, 0, 0, 0), l)
    mut found = false
    for i in irange(0, n) { if l.d[i] == kid { found = true } }
    told(o, found, "list of processes")
    proc_reap(s, kid, true)
    told(o, s.status == 256 + 24 || s.status == 256 + 9, "processor time ends")
    told(o, proc_memory(s, kid) < 0, "ended process has no memory")
}

fn main() -> int {
    mut s = sys_new()
    mut o = bytes_new(4096)
    test_time(s, o)
    test_digest(s, o)
    test_lock(s, o)
    test_spawn(s, o)
    test_limits(s, o)
    write_out(1, o)
    return 0
}
