// The system below the server for agents: descriptors, processes, limits, digests, the lock (Seatbelt).
// Every call goes to libSystem by name; an address is looked up once (a look-up costs two microseconds).
// C functions with a variable number of arguments cannot be called this way (they read the stack), so open and fcntl
// are reached through the plain system call stubs __open, __openat, __fcntl.

// w: words for small C structures, each function uses its own places; b: 16 KB for larger ones; got: descriptors that arrived
struct Sys { h: Host, fs: i64_buf, w: i64_buf, b: u8_buf, pv: Ints, name: Bytes, text: Bytes, got: Ints, status: int, lockp: int, lockt: Bytes, class: Bytes }

fn sys_new() -> Sys {
    return Sys { h: host_new(), fs: i64_buf(128), w: i64_buf(64), b: u8_buf(16384), pv: ints_new(256), name: bytes_new(64), text: bytes_new(4200), got: ints_new(8), status: 0, lockp: 0,
                 lockt: bytes_new(256), class: bytes_new(64) }
}

fn C_READ() -> int { return 1 }
fn C_WRITE() -> int { return 2 }
fn C_CLOSE() -> int { return 3 }
fn C_POLL() -> int { return 4 }
fn C_SENDMSG() -> int { return 5 }
fn C_RECVMSG() -> int { return 6 }
fn C_SOCKETPAIR() -> int { return 7 }
fn C_PIPE() -> int { return 8 }
fn C_FORK() -> int { return 9 }
fn C_EXIT() -> int { return 10 }
fn C_KILL() -> int { return 11 }
fn C_WAITPID() -> int { return 12 }
fn C_CLOCK() -> int { return 13 }
fn C_ERRNO() -> int { return 14 }
fn C_OPEN() -> int { return 15 }
fn C_OPENAT() -> int { return 16 }
fn C_FCNTL() -> int { return 17 }
fn C_FSTAT() -> int { return 18 }
fn C_SHA256() -> int { return 19 }
fn C_HMAC() -> int { return 20 }
fn C_RANDOM() -> int { return 21 }
fn C_RUSAGE() -> int { return 22 }
fn C_LISTPIDS() -> int { return 23 }
fn C_PIDINFO() -> int { return 24 }
fn C_SETRLIMIT() -> int { return 25 }
fn C_SIGNAL() -> int { return 26 }
fn C_SETPGID() -> int { return 27 }
fn C_GETPGID() -> int { return 28 }
fn C_GETSID() -> int { return 29 }
fn C_GETPID() -> int { return 30 }
fn C_SBCHECK() -> int { return 31 }
fn C_SBAPPLY() -> int { return 32 }
fn C_SBCOMPILE() -> int { return 33 }
fn C_SBINIT() -> int { return 34 }
fn C_DLOPEN() -> int { return 35 }
fn C_EXTISSUE() -> int { return 36 }
fn C_EXTCONSUME() -> int { return 37 }
fn C_EXTRELEASE() -> int { return 38 }
fn C_SPAWN() -> int { return 39 }
fn C_FAINIT() -> int { return 40 }
fn C_FADUP2() -> int { return 41 }
fn C_FAOPEN() -> int { return 42 }
fn C_FAFREE() -> int { return 43 }
fn C_SAINIT() -> int { return 44 }
fn C_SAFLAGS() -> int { return 45 }
fn C_SAFREE() -> int { return 46 }
fn C_EXEPATH() -> int { return 47 }
fn C_ENVIRON() -> int { return 48 }
fn C_KQUEUE() -> int { return 49 }
fn C_KEVENT() -> int { return 50 }
fn C_RENAMEAT() -> int { return 51 }
fn C_UNLINKAT() -> int { return 52 }
fn C_MKDIRAT() -> int { return 53 }
fn C_FTRUNCATE() -> int { return 54 }
fn C_FSYNC() -> int { return 55 }
fn C_FCHMOD() -> int { return 56 }
fn C_OPENDIR() -> int { return 57 }
fn C_READDIR() -> int { return 58 }
fn C_CLOSEDIR() -> int { return 59 }
fn C_LSEEK() -> int { return 60 }
fn C_GETUID() -> int { return 61 }
fn C_GETADDRINFO() -> int { return 62 }
fn C_SOCKET() -> int { return 63 }
fn C_CONNECT() -> int { return 64 }
fn C_GETSOCKOPT() -> int { return 65 }
fn C_VSNPRINTF() -> int { return 66 }
fn C_STRTOD() -> int { return 67 }
fn C_GETCWD() -> int { return 68 }
fn C_REALPATH() -> int { return 69 }
fn C_ISATTY() -> int { return 70 }
fn C_DUP() -> int { return 71 }
fn C_FLOCK() -> int { return 72 }
fn C_SETSID() -> int { return 73 }
fn C_GETPPID() -> int { return 74 }
fn C_FSTATAT() -> int { return 75 }
fn C_FACHDIR() -> int { return 76 }
fn C_SASIGDEF() -> int { return 77 }
fn C_FREE() -> int { return 78 }
fn C_GETNAMEINFO() -> int { return 79 }
fn C_DUP2() -> int { return 80 }
fn C_ALARM() -> int { return 81 }
fn C_SYSCONF() -> int { return 82 }
fn C_SHUTDOWN() -> int { return 83 }
fn C_FREEADDRINFO() -> int { return 84 }
fn C_BIND() -> int { return 85 }
fn C_LISTEN() -> int { return 86 }
fn C_SETSOCKOPT() -> int { return 87 }
fn C_FCLONE() -> int { return 88 }
fn C_LSTAT() -> int { return 89 }
fn C_MKDTEMP() -> int { return 90 }
fn C_GETSOCKNAME() -> int { return 91 }
fn C_GETRLIMIT() -> int { return 92 }
fn C_SEND() -> int { return 93 }
fn C_TIMEBASE() -> int { return 94 }

fn sys_name(i: int) -> str {
    if i < 20 {
        if i == 1 { return "read" }
        if i == 2 { return "write" }
        if i == 3 { return "close" }
        if i == 4 { return "poll" }
        if i == 5 { return "sendmsg" }
        if i == 6 { return "recvmsg" }
        if i == 7 { return "socketpair" }
        if i == 8 { return "pipe" }
        if i == 9 { return "fork" }
        if i == 10 { return "_exit" }
        if i == 11 { return "kill" }
        if i == 12 { return "waitpid" }
        if i == 13 { return "clock_gettime_nsec_np" }
        if i == 14 { return "__error" }
        if i == 15 { return "__open" }
        if i == 16 { return "__openat" }
        if i == 17 { return "__fcntl" }
        if i == 18 { return "fstat" }
        return "CC_SHA256"
    }
    if i < 40 { return sys_name2(i) }
    return sys_name3(i)
}

fn sys_name2(i: int) -> str {
    if i == 20 { return "CCHmac" }
    if i == 21 { return "arc4random_buf" }
    if i == 22 { return "proc_pid_rusage" }
    if i == 23 { return "proc_listpids" }
    if i == 24 { return "proc_pidinfo" }
    if i == 25 { return "setrlimit" }
    if i == 26 { return "signal" }
    if i == 27 { return "setpgid" }
    if i == 28 { return "getpgid" }
    if i == 29 { return "getsid" }
    if i == 30 { return "getpid" }
    if i == 31 { return "sandbox_check" }
    if i == 32 { return "sandbox_apply" }
    if i == 33 { return "sandbox_compile_string" }
    if i == 34 { return "sandbox_init" }
    if i == 35 { return "dlopen" }
    if i == 36 { return "sandbox_extension_issue_generic" }
    if i == 37 { return "sandbox_extension_consume" }
    if i == 38 { return "sandbox_extension_release" }
    return "posix_spawn"
}

fn sys_name3(i: int) -> str {
    if i == 40 { return "posix_spawn_file_actions_init" }
    if i == 41 { return "posix_spawn_file_actions_adddup2" }
    if i == 42 { return "posix_spawn_file_actions_addopen" }
    if i == 43 { return "posix_spawn_file_actions_destroy" }
    if i == 44 { return "posix_spawnattr_init" }
    if i == 45 { return "posix_spawnattr_setflags" }
    if i == 46 { return "posix_spawnattr_destroy" }
    if i == 47 { return "_NSGetExecutablePath" }
    if i == 48 { return "_NSGetEnviron" }
    if i == 49 { return "kqueue" }
    if i == 50 { return "kevent" }
    if i == 51 { return "renameat" }
    if i == 52 { return "unlinkat" }
    if i == 53 { return "mkdirat" }
    if i == 54 { return "ftruncate" }
    if i == 55 { return "fsync" }
    if i == 56 { return "fchmod" }
    if i == 57 { return "fdopendir" }
    if i == 58 { return "readdir" }
    if i == 59 { return "closedir" }
    if i == 60 { return "lseek" }
    if i == 61 { return "getuid" }
    if i == 62 { return "getaddrinfo" }
    if i == 63 { return "socket" }
    if i == 64 { return "connect" }
    if i == 65 { return "getsockopt" }
    if i == 66 { return "vsnprintf" }
    if i == 67 { return "strtod" }
    if i == 68 { return "getcwd" }
    if i == 69 { return "realpath" }
    if i == 70 { return "isatty" }
    if i == 71 { return "dup" }
    if i == 72 { return "flock" }
    if i == 73 { return "setsid" }
    if i == 74 { return "getppid" }
    if i == 75 { return "fstatat" }
    if i == 76 { return "posix_spawn_file_actions_addchdir_np" }
    if i == 77 { return "posix_spawnattr_setsigdefault" }
    if i == 78 { return "free" }
    if i == 79 { return "getnameinfo" }
    if i == 80 { return "dup2" }
    if i == 81 { return "alarm" }
    if i == 82 { return "sysconf" }
    if i == 83 { return "shutdown" }
    if i == 84 { return "freeaddrinfo" }
    if i == 85 { return "bind" }
    if i == 86 { return "listen" }
    if i == 87 { return "setsockopt" }
    if i == 88 { return "fclonefileat" }
    if i == 89 { return "lstat" }
    if i == 90 { return "mkdtemp" }
    if i == 91 { return "getsockname" }
    if i == 92 { return "getrlimit" }
    if i == 94 { return "mach_timebase_info" }
    return "send"
}

// Address of a function of the table, 0 when this system has none of that name
fn sys_find(mut s: Sys, f: int) -> int {
    if s.fs[f] == 0 {
        s.name.n = 0
        put_str(s.name, sys_name(f))
        put(s.name, 0)
        let at = host_find(s.name.d)
        s.fs[f] = at
    }
    return s.fs[f]
}

// The 64 bits of the result; -1 when the function does not exist
fn sys6(mut s: Sys, f: int, a: int, b: int, c: int, d: int, e: int, g: int) -> int {
    let at = sys_find(s, f)
    if at == 0 { return 0 - 1 }
    s.h.args[0] = at
    s.h.args[1] = a
    s.h.args[2] = b
    s.h.args[3] = c
    s.h.args[4] = d
    s.h.args[5] = e
    s.h.args[6] = g
    s.h.args[7] = 0
    s.h.args[8] = 0
    return host_call(s.h.args)
}

fn sys(mut s: Sys, f: int, a: int, b: int, c: int, d: int) -> int { return sys6(s, f, a, b, c, d, 0, 0) }

fn i32_of(x: int) -> int { return ((x & 4294967295) ^ 2147483648) - 2147483648 }

// For functions whose result is a C int: only its low half is defined
fn sysi(mut s: Sys, f: int, a: int, b: int, c: int, d: int) -> int { return i32_of(sys6(s, f, a, b, c, d, 0, 0)) }

fn sysi6(mut s: Sys, f: int, a: int, b: int, c: int, d: int, e: int) -> int { return i32_of(sys6(s, f, a, b, c, d, e, 0)) }

fn sys_errno(mut s: Sys) -> int {
    let p = sys(s, C_ERRNO(), 0, 0, 0, 0)
    s.w[60] = 0
    mem_copy(s, host_addr_i(s.w) + 480, p, 4)
    return s.w[60]
}

// Copies n bytes between addresses
fn mem_copy(mut s: Sys, to: int, from: int, n: int) {
    s.h.args[0] = to
    s.h.args[1] = from
    s.h.args[2] = n
    host_copy(s.h.args)
}

fn le16(d: u8_buf, at: int) -> int { return d[at] + (d[at + 1] << 8) }
fn le32(d: u8_buf, at: int) -> int { return d[at] + (d[at + 1] << 8) + (d[at + 2] << 16) + (d[at + 3] << 24) }
fn le64(d: u8_buf, at: int) -> int { return le32(d, at) + (le32(d, at + 4) << 32) }
fn set16(mut d: u8_buf, at: int, v: int) { d[at] = v & 255 ; d[at + 1] = (v >> 8) & 255 }
fn set32(mut d: u8_buf, at: int, v: int) {
    d[at] = v & 255
    d[at + 1] = (v >> 8) & 255
    d[at + 2] = (v >> 16) & 255
    d[at + 3] = (v >> 24) & 255
}

// The text with a zero byte behind it, for C; the address is good until the next c_text or c_str
fn c_text(mut s: Sys, b: Bytes) -> int {
    s.text.n = 0
    put_slice(s.text, b.d, 0, b.n)
    put(s.text, 0)
    return host_addr(s.text.d)
}
fn c_str(mut s: Sys, x: str) -> int {
    s.text.n = 0
    put_str(s.text, x)
    put(s.text, 0)
    return host_addr(s.text.d)
}

// Appends the C string at an address, at most `most` bytes
fn put_c(mut s: Sys, mut o: Bytes, p: int, most: int) {
    if p == 0 { return }
    mut at = p
    mut left = most
    while left > 0 {
        // Never across a border of 64 bytes: the page behind the end may not exist
        let k = min2(left, 64 - (at & 63))
        mem_copy(s, host_addr(s.b) + 8192, at, k)
        for i in irange(0, k) {
            if s.b[8192 + i] == 0 { return }
            put(o, s.b[8192 + i])
        }
        at += k
        left -= k
    }
}

// ---- time -------------------------------------------------------------------------------
// Monotonic, stands still while the machine sleeps
fn now_ns(mut s: Sys) -> int { return sys(s, C_CLOCK(), 8, 0, 0, 0) }
fn wall_ms(mut s: Sys) -> int { return sys(s, C_CLOCK(), 0, 0, 0, 0) / 1000000 }

// 2026-12-22T10:30:00Z from milliseconds since 1970
fn put_time(mut o: Bytes, ms: int) {
    let sec = ms / 1000
    let days = sec / 86400
    let rest = sec % 86400
    // Days from civil, Howard Hinnant's method: eras of 400 years that begin on the first of March
    let z = days + 719468
    let era = z / 146097
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    mut month = mp + 3
    if month > 12 { month -= 12 }
    mut year = yoe + era * 400
    if month <= 2 { year += 1 }
    put_int(o, year) ; put(o, 45)
    put_two(o, month) ; put(o, 45)
    put_two(o, doy - (153 * mp + 2) / 5 + 1) ; put(o, 84)
    put_two(o, rest / 3600) ; put(o, 58)
    put_two(o, (rest / 60) % 60) ; put(o, 58)
    put_two(o, rest % 60) ; put(o, 90)
}
fn put_two(mut o: Bytes, v: int) { put(o, 48 + v / 10) ; put(o, 48 + v % 10) }

// ---- descriptors --------------------------------------------------------------------------
fn fd_close(mut s: Sys, fd: int) { if fd >= 0 { sysi(s, C_CLOSE(), fd, 0, 0, 0) } }

// Appends up to `most` bytes to b: how many, 0 at the end, -1 for an error, -2 when nothing is there yet
fn fd_read(mut s: Sys, fd: int, mut b: Bytes, most: int) -> int {
    bytes_room(b, most)
    let k = sys(s, C_READ(), fd, host_addr(b.d) + b.n, most, 0)
    if k > 0 { b.n += k ; return k }
    if k == 0 { return 0 }
    let e = sys_errno(s)
    if e == 35 || e == 4 { return 0 - 2 }
    return 0 - 1
}

// Bytes written, -1 for an error, -2 when the reader is not ready
fn fd_write(mut s: Sys, fd: int, d: u8_buf, at: int, n: int) -> int {
    let k = sys(s, C_WRITE(), fd, host_addr(d) + at, n, 0)
    if k >= 0 { return k }
    let e = sys_errno(s)
    if e == 35 || e == 4 { return 0 - 2 }
    return 0 - 1
}

// Everything, waiting where needed. For processes that have only one partner
fn fd_write_all(mut s: Sys, fd: int, d: u8_buf, at: int, n: int) -> bool {
    mut done = 0
    while done < n {
        let k = fd_write(s, fd, d, at + done, n - done)
        if k == 0 - 1 { return false }
        if k == 0 - 2 { fd_wait(s, fd, 4, 0 - 1) } else { done += k }
    }
    return true
}

// Waits until fd can be read (1) or written (4); false when the time is over
fn fd_wait(mut s: Sys, fd: int, what: int, ms: int) -> bool {
    s.w[56] = (fd & 4294967295) + (what << 32)
    return sysi(s, C_POLL(), host_addr_i(s.w) + 448, 1, ms, 0) != 0
}

fn fd_flags(mut s: Sys, fd: int, nonblock: bool) {
    sysi(s, C_FCNTL(), fd, 2, 1, 0)
    if nonblock {
        let old = sysi(s, C_FCNTL(), fd, 3, 0, 0)
        sysi(s, C_FCNTL(), fd, 4, bor(old, 4), 0)
    }
}

// Two connected sockets: s.got[0], s.got[1]
fn fd_pair(mut s: Sys) -> bool {
    s.got.n = 0
    s.w[0] = 0
    if sysi(s, C_SOCKETPAIR(), 1, 1, 0, host_addr_i(s.w)) != 0 { return false }
    ints_push(s.got, s.w[0] & 4294967295)
    ints_push(s.got, (s.w[0] >> 32) & 4294967295)
    fd_flags(s, s.got.d[0], false)
    fd_flags(s, s.got.d[1], false)
    return true
}

// Sends n bytes and, when fd >= 0, a descriptor; fd2 likewise. The words of s.w from 8 on hold the C structures
fn fd_send(mut s: Sys, sock: int, d: u8_buf, at: int, n: int, fd: int, fd2: int) -> int {
    let w = host_addr_i(s.w)
    s.w[8] = 0
    s.w[9] = 0
    s.w[10] = w + 160                   // iovec
    s.w[11] = 1
    s.w[12] = 0
    s.w[13] = 0
    s.w[20] = host_addr(d) + at
    s.w[21] = n
    if fd >= 0 {
        mut size = 16
        if fd2 >= 0 { size = 20 }
        s.w[12] = w + 192
        s.w[13] = size
        s.w[24] = size + (65535 << 32)  // length, SOL_SOCKET
        s.w[25] = 1 + (fd << 32)        // SCM_RIGHTS
        s.w[26] = fd2 & 4294967295
    }
    let k = sys(s, C_SENDMSG(), sock, w + 64, 0, 0)
    if k >= 0 { return k }
    let e = sys_errno(s)
    if e == 35 || e == 4 || e == 55 { return 0 - 2 }
    return 0 - 1
}

// The same with a list of descriptors, 4 at most
fn fd_send_all(mut s: Sys, sock: int, d: u8_buf, at: int, n: int, fds: Ints) -> int {
    if fds.n == 0 { return fd_send(s, sock, d, at, n, 0 - 1, 0 - 1) }
    let w = host_addr_i(s.w)
    s.w[8] = 0
    s.w[9] = 0
    s.w[10] = w + 160
    s.w[11] = 1
    s.w[12] = w + 192
    s.w[13] = 12 + fds.n * 4
    s.w[20] = host_addr(d) + at
    s.w[21] = n
    s.w[24] = 12 + fds.n * 4 + (65535 << 32)
    s.w[25] = 1 + (fds.d[0] << 32)
    s.w[26] = 0
    s.w[27] = 0
    for i in irange(1, fds.n) {
        if ((i + 3) & 1) == 1 { s.w[24 + (i + 3) / 2] += fds.d[i] << 32 } else { s.w[24 + (i + 3) / 2] = fds.d[i] }
    }
    let k = sys(s, C_SENDMSG(), sock, w + 64, 0, 0)
    if k >= 0 { return k }
    let e = sys_errno(s)
    if e == 35 || e == 4 || e == 55 { return 0 - 2 }
    return 0 - 1
}

// A pipe: s.got[0] to read, s.got[1] to write
fn fd_pipe(mut s: Sys) -> bool {
    s.got.n = 0
    s.w[0] = 0
    if sysi(s, C_PIPE(), host_addr_i(s.w), 0, 0, 0) != 0 { return false }
    ints_push(s.got, s.w[0] & 4294967295)
    ints_push(s.got, (s.w[0] >> 32) & 4294967295)
    fd_flags(s, s.got.d[0], false)
    fd_flags(s, s.got.d[1], false)
    return true
}

// The process that used the other end of a pair of sockets last, as the system knows it; -1 when it is gone
fn fd_peer(mut s: Sys, sock: int) -> int {
    s.w[0] = 0
    s.w[1] = 4
    if sysi6(s, C_GETSOCKOPT(), sock, 0, 2, host_addr_i(s.w), host_addr_i(s.w) + 8) != 0 { return 0 - 1 }
    return i32_of(s.w[0])
}

// Like fd_read; descriptors that came along stand in s.got
fn fd_receive(mut s: Sys, sock: int, mut b: Bytes, most: int) -> int {
    let w = host_addr_i(s.w)
    bytes_room(b, most)
    s.got.n = 0
    s.w[8] = 0
    s.w[9] = 0
    s.w[10] = w + 160
    s.w[11] = 1
    s.w[12] = w + 192
    s.w[13] = 64
    s.w[20] = host_addr(b.d) + b.n
    s.w[21] = most
    s.w[24] = 0
    s.w[25] = 0
    let k = sys(s, C_RECVMSG(), sock, w + 64, 0, 0)
    if k < 0 {
        let e = sys_errno(s)
        if e == 35 || e == 4 { return 0 - 2 }
        // No number is free for a descriptor in this message. The system has closed it; the bytes come with the next call
        if e == 24 || e == 40 { return 0 - 3 }
        return 0 - 1
    }
    if (s.w[13] & 4294967295) >= 16 && (s.w[24] >> 32) == 65535 && (s.w[25] & 4294967295) == 1 {
        // 12 bytes of head, then 4 for each descriptor
        let size = s.w[24] & 4294967295
        for i in irange(0, (size - 12) / 4) {
            mut v = s.w[24 + (i + 3) / 2]
            if ((i + 3) & 1) == 1 { v = v >> 32 }
            ints_push(s.got, v & 4294967295)
        }
        for i in irange(0, s.got.n) { fd_flags(s, s.got.d[i], false) }
    }
    if k > 0 { b.n += k }
    return k
}

// ---- names in the file system ----------------------------------------------------------------------
// What is behind a descriptor; the facts are in s.w[0..5]: kind (1 file, 2 folder, 3 link, 0 something else), size, moment of the
// last change in nanoseconds, number of names, inode, device
fn fd_stat(mut s: Sys, fd: int) -> bool {
    if sysi(s, C_FSTAT(), fd, host_addr(s.b), 0, 0) != 0 { return false }
    stat_words(s)
    return true
}
// The same for a name in an open folder; a link is not followed
fn name_stat(mut s: Sys, dir: int, name: Bytes) -> bool {
    let c = c_text(s, name)
    if sysi(s, C_FSTATAT(), dir, c, host_addr(s.b), 32) != 0 { return false }
    stat_words(s)
    return true
}
fn stat_words(mut s: Sys) {
    let kind = le16(s.b, 4) & 61440
    s.w[0] = 0
    if kind == 32768 { s.w[0] = 1 }
    if kind == 16384 { s.w[0] = 2 }
    if kind == 40960 { s.w[0] = 3 }
    s.w[1] = le64(s.b, 96)
    s.w[2] = le64(s.b, 48) * 1000000000 + le64(s.b, 56)
    s.w[3] = le16(s.b, 6)
    s.w[4] = le64(s.b, 8)
    s.w[5] = le32(s.b, 0)
}

// The path of an open file as the system knows it: real letters, no links
fn fd_path(mut s: Sys, fd: int, mut o: Bytes) -> bool {
    if sysi(s, C_FCNTL(), fd, 50, host_addr(s.b), 0) != 0 { return false }
    put_c(s, o, host_addr(s.b), 1024)
    return true
}

// The real path of the longest part of a path that exists, followed by the rest. path: absolute, without a slash at the end
fn put_real(mut s: Sys, path: Bytes, mut o: Bytes) {
    mut n = path.n
    mut t = bytes_new(path.n + 1)
    while n > 0 {
        t.n = 0
        put_slice(t, path.d, 0, n)
        let c = c_text(s, t)
        let r = sys(s, C_REALPATH(), c, host_addr(s.b), 0, 0)
        if r != 0 && r != 0 - 1 {
            let base = o.n
            put_c(s, o, host_addr(s.b), 1024)
            if o.n - base == 1 && n < path.n { o.n = base }
            put_slice(o, path.d, n, path.n - n)
            return
        }
        n -= 1
        while n > 0 && path.d[n] != 47 { n -= 1 }
    }
    if path.n == 0 { put(o, 47) } else { put_slice(o, path.d, 0, path.n) }
}

// Opens a name in a folder (dir -2: the path is absolute). flags as for open; mode 420 = rw-r--r--
fn fd_open_at(mut s: Sys, dir: int, name: Bytes, flags: int, mode: int) -> int {
    let c = c_text(s, name)
    return sysi(s, C_OPENAT(), dir, c, bor(flags, 16777216), mode)
}

// The names in an open folder: each as one letter for its kind (f file, d folder, l link, o something else), the name, a zero byte.
// The descriptor is used up
fn dir_names(mut s: Sys, fd: int, most: int, mut o: Bytes) -> int {
    let d = sys(s, C_OPENDIR(), fd, 0, 0, 0)
    if d == 0 || d == 0 - 1 { fd_close(s, fd) ; return 0 - 1 }
    mut n = 0
    while n < most {
        let e = sys(s, C_READDIR(), d, 0, 0, 0)
        if e == 0 { break }
        mem_copy(s, host_addr(s.b), e, 21)
        let size = min2(le16(s.b, 18), 1023)
        let kind = s.b[20]
        mem_copy(s, host_addr(s.b), e + 21, size)
        if !(s.b[0] == 46 && (size == 1 || (size == 2 && s.b[1] == 46))) {
            mut k = 111
            if kind == 8 { k = 102 }
            if kind == 4 { k = 100 }
            if kind == 10 { k = 108 }
            put(o, k)
            put_slice(o, s.b, 0, size)
            put(o, 0)
            n += 1
        }
    }
    sysi(s, C_CLOSEDIR(), d, 0, 0, 0)
    return n
}

// The whole content of an open file; false when it is longer than `most` or cannot be read
fn fd_all(mut s: Sys, fd: int, most: int, mut o: Bytes) -> bool {
    let base = o.n
    // One byte more than the file has, so that the second read finds the end
    mut step = 262144
    if fd_stat(s, fd) { if s.w[0] == 1 && s.w[1] < step { step = s.w[1] + 1 } }
    while true {
        let k = fd_read(s, fd, o, step)
        if k == 0 { return true }
        if k == 0 - 1 || o.n - base > most { return false }
    }
    return true
}

// ---- waiting for many descriptors -------------------------------------------------------------
struct Polls { b: i64_buf, tag: Ints, n: int }

fn polls_new() -> Polls { return Polls { b: i64_buf(1024), tag: ints_new(1024), n: 0 } }
fn polls_clear(mut p: Polls) { p.n = 0 ; p.tag.n = 0 }

// what: 1 readable, 4 writable, 0 only its end
fn polls_add(mut p: Polls, fd: int, what: int, tag: int) {
    if fd < 0 || p.n == len(p.b) { return }
    p.b[p.n] = (fd & 4294967295) + (what << 32)
    p.n += 1
    ints_push(p.tag, tag)
}
fn polls_wait(mut s: Sys, mut p: Polls, ms: int) -> int { return sysi(s, C_POLL(), host_addr_i(p.b), p.n, ms, 0) }
fn polls_seen(p: Polls, i: int) -> int { return (p.b[i] >> 48) & 65535 }

// ---- processes ------------------------------------------------------------------------------
fn proc_fork(mut s: Sys) -> int { return sysi(s, C_FORK(), 0, 0, 0, 0) }
fn proc_exit(mut s: Sys, code: int) { sysi(s, C_EXIT(), code, 0, 0, 0) }
fn proc_kill(mut s: Sys, pid: int, sig: int) -> int {
    // 0, -1 and 1 would hit our own group, everybody, launchd
    if pid == 0 || pid == 1 || pid == 0 - 1 { return 0 - 1 }
    return sysi(s, C_KILL(), pid, sig, 0, 0)
}
fn proc_id(mut s: Sys) -> int { return sysi(s, C_GETPID(), 0, 0, 0, 0) }

// Collects one ended child: its number, 0 when none has ended. s.status: exit code, or 256 + signal
fn proc_reap(mut s: Sys, pid: int, wait: bool) -> int {
    s.w[0] = 0
    mut how = 1
    if wait { how = 0 }
    let k = sysi(s, C_WAITPID(), pid, host_addr_i(s.w), how, 0)
    if k > 0 {
        let v = s.w[0] & 4294967295
        if (v & 127) == 0 { s.status = (v >> 8) & 255 } else { s.status = 256 + (v & 127) }
    }
    return k
}

fn proc_limit(mut s: Sys, what: int, soft: int, hard: int) -> bool {
    s.w[0] = soft
    s.w[1] = hard
    return sysi(s, C_SETRLIMIT(), what, host_addr_i(s.w), 0, 0) == 0
}
// Raises the soft limit as far as the hard one allows, at most to `want`
fn proc_limit_up(mut s: Sys, what: int, want: int) -> int {
    s.w[0] = 0
    s.w[1] = 0
    if sysi(s, C_GETRLIMIT(), what, host_addr_i(s.w), 0, 0) != 0 { return 0 }
    let most = s.w[1]
    if s.w[0] >= want { return s.w[0] }
    mut to = want
    if most >= 0 && most < want { to = most }
    if proc_limit(s, what, to, most) { return to }
    return 0
}
// The present limit, 0 = not known
fn proc_limit_now(mut s: Sys, what: int) -> int {
    s.w[0] = 0
    s.w[1] = 0
    if sysi(s, C_GETRLIMIT(), what, host_addr_i(s.w), 0, 0) != 0 { return 0 }
    return max2(s.w[0], 0)
}
fn L_CPU() -> int { return 0 }
fn L_FILE() -> int { return 1 }
fn L_CORE() -> int { return 4 }
fn L_PROCS() -> int { return 7 }
fn L_OPEN() -> int { return 8 }

// Bytes of memory the process is charged for, -1 when it is gone. s.w[2], s.w[3]: user and system time
// Of the whole machine
fn machine_memory(mut s: Sys) -> int {
    let pages = sysi(s, C_SYSCONF(), 200, 0, 0, 0)
    return max2(pages, 65536) * 16384
}
fn proc_memory(mut s: Sys, pid: int) -> int {
    if sysi(s, C_RUSAGE(), pid, 4, host_addr(s.b), 0) != 0 { return 0 - 1 }
    s.w[2] = le64(s.b, 16)
    s.w[3] = le64(s.b, 24)
    return le64(s.b, 72)
}

// Nanoseconds that a processor has worked for the process, -1 when it is gone. The system counts in ticks of its own
fn proc_cpu(mut s: Sys, pid: int) -> int {
    if proc_memory(s, pid) < 0 { return 0 - 1 }
    let ticks = s.w[2] + s.w[3]
    if sysi(s, C_TIMEBASE(), host_addr(s.b), 0, 0, 0) != 0 { return ticks }
    return ticks / 1000 * le32(s.b, 0) / max2(le32(s.b, 4), 1) * 1000
}

// Processes by kind: 2 of a group, 4 of a user. The numbers go to `out`
fn proc_list(mut s: Sys, kind: int, of: int, mut out: Ints) -> int {
    out.n = 0
    ints_room(out, 8192)
    let k = sysi(s, C_LISTPIDS(), kind, of, host_addr_i(out.d), 8192 * 4) / 4
    if k <= 0 { return 0 }
    // They arrive as pairs of 32 bits; spread them from the end, so that nothing is overwritten before it is read
    mut i = k - 1
    while i >= 0 {
        mut v = out.d[i >> 1]
        if (i & 1) == 1 { v = v >> 32 }
        out.d[i] = v & 4294967295
        i -= 1
    }
    out.n = k
    return k
}

// Who a process is: s.w[2] its unique number, s.w[3] that of the process that made it (stays when that one has ended).
// Neither is ever used again, unlike process numbers
fn proc_unique(mut s: Sys, pid: int) -> bool {
    if sysi6(s, C_PIDINFO(), pid, 17, 0, host_addr(s.b), 56) != 56 { return false }
    s.w[2] = le64(s.b, 16)
    s.w[3] = le64(s.b, 24)
    return true
}

// Starts a program. args, env: texts, each with a zero byte behind it. fds: what becomes 0, 1, 2 (and 3 when there are four;
// -1 = nothing, /dev/null). dir: working directory, may be empty. The child gets no other descriptor. Result: its number or -1
fn proc_spawn(mut s: Sys, path: Bytes, args: Bytes, env: Bytes, fds: Ints, dir: Bytes, flags: int) -> int {
    let w = host_addr_i(s.w)
    s.pv.n = 0
    pointers(s.pv, args)
    let first_env = s.pv.n
    pointers(s.pv, env)
    let table = host_addr_i(s.pv.d)
    s.w[32] = 0
    s.w[33] = 0
    s.w[34] = 0
    if sysi(s, C_FAINIT(), w + 256, 0, 0, 0) != 0 { return 0 - 1 }
    sysi(s, C_SAINIT(), w + 264, 0, 0, 0)
    // Close every descriptor that is not named here; standard meaning of all signals
    sysi(s, C_SAFLAGS(), w + 264, bor(bor(16384, 4), flags), 0, 0)
    s.w[35] = 0 - 1
    sysi(s, C_SASIGDEF(), w + 264, w + 280, 0, 0)
    for i in irange(0, fds.n) {
        if fds.d[i] >= 0 {
            sysi(s, C_FADUP2(), w + 256, fds.d[i], i, 0)
        } else {
            let null = c_str(s, "/dev/null")
            sys6(s, C_FAOPEN(), w + 256, i, null, 2, 0, 0)
        }
    }
    if dir.n > 0 {
        let d = c_text(s, dir)
        sysi(s, C_FACHDIR(), w + 256, d, 0, 0)
    }
    let p = c_text(s, path)
    let r = i32_of(sys6(s, C_SPAWN(), w + 272, p, w + 256, w + 264, table, table + first_env * 8))
    sysi(s, C_FAFREE(), w + 256, 0, 0, 0)
    sysi(s, C_SAFREE(), w + 264, 0, 0, 0)
    if r != 0 { return 0 - 1 }
    return s.w[34] & 4294967295
}

fn pointers(mut v: Ints, texts: Bytes) {
    mut from = 0
    for i in irange(0, texts.n) {
        if texts.d[i] == 0 {
            ints_push(v, host_addr(texts.d) + from)
            from = i + 1
        }
    }
    ints_push(v, 0)
}

fn put_exe_path(mut s: Sys, mut o: Bytes) {
    s.w[0] = 4096
    if sysi(s, C_EXEPATH(), host_addr(s.b), host_addr_i(s.w), 0, 0) != 0 { return }
    put_c(s, o, host_addr(s.b), 4096)
}

// Value of a variable of the environment
fn env_get(mut s: Sys, name: Bytes, mut o: Bytes) -> bool {
    let pp = sys(s, C_ENVIRON(), 0, 0, 0, 0)
    mem_copy(s, host_addr_i(s.w), pp, 8)
    let table = s.w[0]
    mut one = bytes_new(64)
    for i in irange(0, 4096) {
        mem_copy(s, host_addr_i(s.w), table + i * 8, 8)
        let p = s.w[0]
        if p == 0 { return false }
        one.n = 0
        put_c(s, one, p, name.n + 1)
        if one.n == name.n + 1 && one.d[name.n] == 61 && bytes_begin(one, name) {
            put_c(s, o, p + name.n + 1, 65536)
            return true
        }
    }
    return false
}

fn bytes_begin(b: Bytes, head: Bytes) -> bool {
    if b.n < head.n { return false }
    for i in irange(0, head.n) {
        if b.d[i] != head.d[i] { return false }
    }
    return true
}

// ---- the end of processes that are not our children ----------------------------------------
// A kernel queue tells when a process ends, and how. The queue itself can be waited for with poll
fn kq_new(mut s: Sys) -> int { return sysi(s, C_KQUEUE(), 0, 0, 0, 0) }

fn kq_watch(mut s: Sys, kq: int, pid: int) -> bool {
    s.w[40] = pid
    s.w[41] = 65531 + (17 << 16) + (2214592512 << 32)      // EVFILT_PROC, EV_ADD + EV_ONESHOT, NOTE_EXIT + NOTE_EXITSTATUS
    s.w[42] = 0
    s.w[43] = 0
    return i32_of(sys6(s, C_KEVENT(), kq, host_addr_i(s.w) + 320, 1, 0, 0, 0)) == 0
}

// The next ended process, 0 when there is none. s.status as in proc_reap
fn kq_next(mut s: Sys, kq: int) -> int {
    s.w[44] = 0
    s.w[45] = 0
    let k = i32_of(sys6(s, C_KEVENT(), kq, 0, 0, host_addr_i(s.w) + 320, 1, host_addr_i(s.w) + 352))
    if k != 1 { return 0 }
    let v = s.w[42] & 65535
    if (v & 127) == 0 { s.status = (v >> 8) & 255 } else { s.status = 256 + (v & 127) }
    return s.w[40]
}

// Tells when a process forks; it need not be a child of ours
fn kq_forks(mut s: Sys, kq: int, pid: int) -> bool {
    s.w[40] = pid
    s.w[41] = 65531 + (33 << 16) + (1073741824 << 32)      // EVFILT_PROC, EV_ADD + EV_CLEAR, NOTE_FORK
    s.w[42] = 0
    s.w[43] = 0
    return i32_of(sys6(s, C_KEVENT(), kq, host_addr_i(s.w) + 320, 1, 0, 0, 0)) == 0
}

// The next process that has forked, 0 when there is none
fn kq_forked(mut s: Sys, kq: int) -> int {
    s.w[44] = 0
    s.w[45] = 0
    let k = i32_of(sys6(s, C_KEVENT(), kq, 0, 0, host_addr_i(s.w) + 320, 1, host_addr_i(s.w) + 352))
    if k != 1 { return 0 }
    return s.w[40]
}

// ---- digests and random numbers -----------------------------------------------------------------
fn put_random(mut s: Sys, mut o: Bytes, n: int) {
    bytes_room(o, n)
    sys(s, C_RANDOM(), host_addr(o.d) + o.n, n, 0, 0)
    o.n += n
}

fn sha256(mut s: Sys, d: u8_buf, at: int, n: int, mut o: Bytes) {
    bytes_room(o, 32)
    sys(s, C_SHA256(), host_addr(d) + at, n, host_addr(o.d) + o.n, 0)
    o.n += 32
}

fn hmac256(mut s: Sys, key: Bytes, d: u8_buf, at: int, n: int, mut o: Bytes) {
    bytes_room(o, 32)
    sys6(s, C_HMAC(), 2, host_addr(key.d), key.n, host_addr(d) + at, n, host_addr(o.d) + o.n)
    o.n += 32
}

fn put_hexes(mut o: Bytes, d: u8_buf, at: int, n: int) {
    for i in irange(0, n) {
        put(o, hex_digit(d[at + i] >> 4))
        put(o, hex_digit(d[at + i] & 15))
    }
}

// ---- the lock ------------------------------------------------------------------------------------
// A locked process can compute, use the descriptors it has, and nothing else: no file, no network, no program, no signal,
// no message to a service. The profile is compiled once and applied in microseconds; the lock cannot be taken off.
//
// A session needs forks of a process that has run code of the agent, so the profile allows a fork to a process that holds
// an extension of our class. Only the server can issue it. It is consumed right before a fork and released in the child
// before anything else runs, so a cell that broke out of the language cannot multiply.

// 1 = this process is in a sandbox already (a second lock is then impossible)
fn lock_outer(mut s: Sys) -> bool { return sysi(s, C_SBCHECK(), proc_id(s), 0, 0, 0) == 1 }

// Compiles the profile: 2 = forks need the extension, 1 = the older way without extensions, 0 = no lock is possible
fn lock_prepare(mut s: Sys) -> int {
    let lib = c_str(s, "/usr/lib/libsandbox.1.dylib")
    sys(s, C_DLOPEN(), lib, 10, 0, 0)
    s.class.n = 0
    put_str(s.class, "rush.fork.")
    mut r = bytes_new(16)
    put_random(s, r, 8)
    put_hexes(s.class, r.d, 0, 8)
    if sys_find(s, C_EXTISSUE()) != 0 && sys_find(s, C_EXTCONSUME()) != 0 && sys_find(s, C_EXTRELEASE()) != 0 {
        // Another version of the system may not know every word
        for less in irange(0, 3) {
            lock_text(s, less)
            put_str(s.lockt, "(allow process-fork (extension ")
            put(s.lockt, 34) ; put_slice(s.lockt, s.class.d, 0, s.class.n) ; put(s.lockt, 34)
            put_str(s.lockt, "))")
            s.lockp = lock_compile(s)
            if s.lockp != 0 { return 2 }
        }
    }
    s.class.n = 0
    lock_text(s, 2)
    put_str(s.lockt, "(allow process-fork)")
    s.lockp = lock_compile(s)
    if s.lockp != 0 || sys_find(s, C_SBINIT()) != 0 { return 1 }
    return 0
}

// `deny default` leaves some things open (measured with sandbox_check): the list of all processes with their names, variables of the
// firmware, whether a path exists, bootstrap ports. less: how much of that is left out of the text
fn lock_text(mut s: Sys, less: int) {
    s.lockt.n = 0
    put_str(s.lockt, "(version 1)(deny default)")
    if less == 2 { return }
    // A process may read its own counters (dev.bench), nobody else's
    put_str(s.lockt, "(deny process-info*)(allow process-info-rusage (target self))(deny nvram*)(deny file-test-existence)")
    if less == 1 { return }
    put_str(s.lockt, "(deny file-map-executable)(deny file-clone)(deny file-link)(deny darwin-notification-post)(deny iokit-get-properties)(deny socket-ioctl)")
    put_str(s.lockt, "(deny mach-bootstrap)(deny mach-derive-port)(deny mach-task-special-port*)(deny mach-cross-domain-lookup)")
    put_str(s.lockt, "(deny system-privilege)(deny system-memorystatus-control)(deny system-necp-client-action)(deny necp-client-open)")
}

fn lock_compile(mut s: Sys) -> int {
    if sys_find(s, C_SBCOMPILE()) == 0 || sys_find(s, C_SBAPPLY()) == 0 { return 0 }
    s.w[0] = 0
    let text = c_text(s, s.lockt)
    return sys(s, C_SBCOMPILE(), text, 0, host_addr_i(s.w), 0)
}

// Locks this process for good and makes sure of it. false: nothing of the agent may run here
fn lock_apply(mut s: Sys) -> bool {
    mut r = 0 - 1
    if s.lockp != 0 {
        r = sysi(s, C_SBAPPLY(), s.lockp, 0, 0, 0)
    } else {
        s.w[0] = 0
        let text = c_text(s, s.lockt)
        r = sysi(s, C_SBINIT(), text, 0, host_addr_i(s.w), 0)
    }
    if r != 0 { return false }
    return lock_holds(s)
}

// Tries what must fail
fn lock_holds(mut s: Sys) -> bool {
    if !lock_outer(s) { return false }
    let root = c_str(s, "/")
    let a = sysi(s, C_OPEN(), root, 0, 0, 0)
    if a >= 0 { fd_close(s, a) ; return false }
    let hosts = c_str(s, "/private/etc/hosts")
    let b = sysi(s, C_OPEN(), hosts, 0, 0, 0)
    if b >= 0 { fd_close(s, b) ; return false }
    if s.class.n > 0 {
        let k = proc_fork(s)
        if k == 0 { proc_exit(s, 0) }
        if k > 0 { return false }
    }
    return true
}

// A token that opens the fork for a class; empty when this system has no extensions
fn lock_token(mut s: Sys, class: Bytes, mut o: Bytes) {
    if class.n == 0 { return }
    let c = c_text(s, class)
    let p = sys(s, C_EXTISSUE(), c, 0, 0, 0)
    if p == 0 || p == 0 - 1 { return }
    put_c(s, o, p, 1024)
    sys(s, C_FREE(), p, 0, 0, 0)
}

// Waits until a child has ended, `ms` at most. true: it has, and can be collected without waiting
fn proc_wait(mut s: Sys, pid: int, ms: int) -> bool {
    let kq = kq_new(s)
    if kq < 0 { return false }
    if !kq_watch(s, kq, pid) { fd_close(s, kq) ; return true }
    s.w[44] = ms / 1000
    s.w[45] = (ms % 1000) * 1000000
    let k = i32_of(sys6(s, C_KEVENT(), kq, 0, 0, host_addr_i(s.w) + 320, 1, host_addr_i(s.w) + 352))
    fd_close(s, kq)
    return k == 1
}

// The extension belongs to the whole family of a locked process, because all of them share one lock. It is counted: each one that was
// taken is given back once, by the child as the first thing it does (by the parent only when the fork has failed), otherwise a
// neighbour loses the one it has just taken. A token can be taken again by who has seen it, so it is a hurdle and not the wall:
// the server hears of every fork and stops what it did not ask for (see strays in pool.r)
fn fork_open(mut s: Sys, token: Bytes) -> int {
    if token.n == 0 { return 0 }
    let t = c_text(s, token)
    return sys(s, C_EXTCONSUME(), t, 0, 0, 0)
}
fn fork_shut(mut s: Sys, handle: int) { if handle > 0 { sysi(s, C_EXTRELEASE(), handle, 0, 0, 0) } }

// Escape a path for a Seatbelt string literal: escape backslash and double-quote
fn sb_put_escaped(mut o: Bytes, d: u8_buf, from: int, to: int) {
    for i in irange(from, to) {
        let c = d[i]
        if c == 92 || c == 34 { put(o, 92) }
        put(o, c)
    }
}

fn sb_put_path_rule(mut o: Bytes, op: str, d: u8_buf, from: int, to: int) {
    if to <= from {
        put_str(o, "(allow ") ; put_str(o, op) ; put_str(o, ")")
        return
    }
    let is_dir = d[to - 1] == 47
    let end = if is_dir && to - from > 1 { to - 1 } else { to }
    put_str(o, "(allow ") ; put_str(o, op)
    put_str(o, if is_dir { " (subpath " } else { " (literal " })
    put(o, 34)
    sb_put_escaped(o, d, from, end)
    put(o, 34)
    put_str(o, "))")
}

// Apply an OS-level macOS Seatbelt sandbox derived from `rights_text` before executing user code.
// Returns false if already sandboxed or kernel refuses the profile.
fn rush_os_sandbox(rights_text: Bytes) -> bool {
    mut s = sys_new()
    if lock_outer(s) { return false }
    let lib = c_str(s, "/usr/lib/libsandbox.1.dylib")
    sys(s, C_DLOPEN(), lib, 10, 0, 0)
    mut prof = bytes_new(1024)
    put_str(prof, "(version 1)(deny default)")
    put_str(prof, "(deny process-info*)(allow process-info-rusage (target self))(deny nvram*)")
    put_str(prof, "(deny mach-bootstrap)(deny mach-derive-port)(deny mach-task-special-port*)(deny mach-cross-domain-lookup)")
    put_str(prof, "(deny system-privilege)(deny system-memorystatus-control)")
    put_str(prof, "(allow sysctl-read)")
    mut home = bytes_new(128)
    mut has_net = false
    mut has_listen = false
    mut has_proc = false
    mut i = 0
    while i < rights_text.n {
        mut e = i
        while e < rights_text.n && rights_text.d[e] != 10 { e += 1 }
        if e - i > 5 && run_is(rights_text.d, i, e, "home ") {
            home.n = 0
            put_slice(home, rights_text.d, i + 5, e - i - 5)
        } else if e - i >= 13 && run_is(rights_text.d, i, e, "allow fs.read") {
            if e - i == 13 { sb_put_path_rule(prof, "file-read*", rights_text.d, e, e) }
            else if rights_text.d[i + 13] == 58 { sb_put_path_rule(prof, "file-read*", rights_text.d, i + 14, e) }
        } else if e - i >= 14 && run_is(rights_text.d, i, e, "allow fs.write") {
            if e - i == 14 { sb_put_path_rule(prof, "file-write*", rights_text.d, e, e) }
            else if rights_text.d[i + 14] == 58 { sb_put_path_rule(prof, "file-write*", rights_text.d, i + 15, e) }
        } else if e - i >= 9 && run_is(rights_text.d, i, e, "allow net") {
            has_net = true
        } else if e - i >= 12 && run_is(rights_text.d, i, e, "allow listen") {
            has_listen = true
        } else if e - i >= 10 && run_is(rights_text.d, i, e, "allow proc") {
            has_proc = true
        }
        i = e + 1
    }
    if has_net {
        put_str(prof, "(allow network-outbound)(allow system-socket)")
        put_str(prof, "(allow mach-lookup (global-name ")
        put(prof, 34) ; put_str(prof, "com.apple.mDNSResponder") ; put(prof, 34)
        put_str(prof, "))")
    }
    if has_listen { put_str(prof, "(allow network-bind network-inbound)") }
    if has_proc { put_str(prof, "(allow process-exec* process-fork)") }
    // Explicit final denials (Seatbelt: last matching rule wins)
    if home.n > 0 {
        put_str(prof, "(deny file-read* file-write* (subpath ")
        put(prof, 34)
        sb_put_escaped(prof, home.d, 0, home.n)
        put_str(prof, "/.config/rush")
        put(prof, 34)
        put_str(prof, "))")
        put_str(prof, "(deny file-read* file-write* (subpath ")
        put(prof, 34)
        sb_put_escaped(prof, home.d, 0, home.n)
        put_str(prof, "/Library")
        put(prof, 34)
        put_str(prof, "))")
    }
    s.lockt.n = 0
    put_slice(s.lockt, prof.d, 0, prof.n)
    s.lockp = lock_compile(s)
    mut r = 0 - 1
    if s.lockp != 0 {
        r = sysi(s, C_SBAPPLY(), s.lockp, 0, 0, 0)
    } else if sys_find(s, C_SBINIT()) != 0 {
        s.w[0] = 0
        let text = c_text(s, s.lockt)
        r = sysi(s, C_SBINIT(), text, 0, host_addr_i(s.w), 0)
    }
    if r != 0 { return false }
    return lock_outer(s)
}
