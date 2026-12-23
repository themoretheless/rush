// Programs on Windows: `rush FILE` and `rush test`. A compiler that runs on macOS puts the machine code into its own process
// (image.r); here a program becomes a file in the private folder of this process (rt_private_dir: it goes when the compiler
// ends) and runs in a process of its own, with the input, the output and the errors of this one.
//
// What it may do and how many threads it has cannot be told from outside: a function in front of its entry says it, before
// any code of the program runs.

fn RUN_SECONDS() -> int { return 60 }               // so long may a test run
fn WAIT_FOREVER() -> int { return 0x7FFFFFFFFFFFFFFF }

// A function () -> i64 that calls rt_rights_set and rt_threads_set, then `entry`: its name. rights = name of the data with the text
fn windows_entry(mut m: Ir, entry: int, rights: int, bytes: int, threads: int) -> int {
    mut t = bytes_new(64)
    put_str(t, "rush$enter$")
    put_int(t, entry)
    let name = name_of(m.names, t.d, 0, t.n)
    let rets = m.pool.n
    ints_push(m.pool, T_I64())
    m.pos = 0
    fun_new(m, name, rets, 0, rets, 1, A_EXPORT())
    let b = blk_new(m)
    blk_place(m, b)
    m.cur = b
    mut args = ints_new(4)
    ints_push(args, emit(m, O_ADDR(), T_I64(), 0 - 1, 0 - 1, 0 - 1, rights, 0))
    ints_push(args, ir_const(m, T_I64(), bytes))
    gst_call(m, T_NONE(), args, "rt_rights_set")
    if threads > 0 {
        args.n = 0
        ints_push(args, ir_const(m, T_I64(), threads))
        gst_call(m, T_NONE(), args, "rt_threads_set")
    }
    let v = emit(m, O_CALL(), T_I64(), m.pool.n, 0, 0 - 1, entry, 0)
    let at = ints_push(m.pool, v)
    emit(m, O_RET(), T_NONE(), at, 1, 0 - 1, 0, 0)
    return name
}

// The text of the rights as data of the program: its name
fn windows_rights(mut m: Ir, rights: Bytes) -> int {
    let name = name_of_str(m.names, "rush$rights")
    let at = m.bytes.n
    put_slice(m.bytes, rights.d, 0, rights.n)
    put(m.bytes, 0)
    dat_add(m, name, 8, at, rights.n + 1, 0)
    return name
}

// Links the program with `entry` in front and writes it to the private folder; empty when something failed, which is said already
fn windows_file(mut h: Host, m: Ir, o: Obj, entry: int, name: str, number: int) -> Bytes {
    mut path = bytes_new(4096)
    let n = host_c(h, "rt_private_dir", host_addr(path.d), 4000, 1, 0)
    if n <= 0 {
        mut b = bytes_new(200)
        put_str(b, "error: there is no folder for the program: ")
        put_error(b, h, n)
        put(b, 10)
        write_out(2, b)
        path.n = 0
        return path
    }
    path.n = n
    put(path, 47)
    put_str(path, name)
    if number >= 0 { put_int(path, number) }
    put_str(path, ".exe")
    mut l = link_new(h)
    link_windows(l)
    link_file(l, back_runtime(h, false, true), "the runtime", true)
    if !pe_make(l, m, o, entry) { put(l.msg, 10) ; write_out(2, l.msg) ; path.n = 0 ; return path }
    let how = file_write(h, path, l.out, 493)
    if how != 0 {
        mut e = bytes_new(300)
        put_str(e, "error: ")
        put_slice(e, path.d, 0, path.n)
        put_str(e, " cannot be written: ")
        put_error(e, h, how)
        put(e, 10)
        write_out(2, e)
        path.n = 0
    }
    return path
}

// Starts the file with the arguments of the command line from `first` on; out: -2 = it writes where we do, else the descriptor for its
// output and errors. The process, or minus the number of an error (START_* of runtime/system.inc)
fn windows_start(mut h: Host, path: Bytes, first: int, out: int) -> int {
    let n = max2(0, io_argc() - first)
    mut text = bytes_new(4096)
    mut at = ints_new(16)
    for i in irange(0, n) { ints_push(at, text.n) ; put_str(text, io_arg(first + i)) }
    ints_push(at, text.n)
    mut args = i64_buf(2 * n + 2)
    for k in irange(0, n) { args[2 * k] = host_addr(text.d) + at.d[k] ; args[2 * k + 1] = at.d[k + 1] - at.d[k] }
    mut s = i64_buf(16)
    s[0] = host_addr(path.d)
    s[1] = path.n
    s[2] = host_addr_i(args)
    s[3] = n
    s[5] = 0 - 1                                    // the variables and the folder of this process
    s[6] = 0 - 1
    s[7] = 0 - 2
    s[8] = out
    s[9] = if out == 0 - 2 { 0 - 2 } else { 0 - 3 }
    return host_c(h, "rt_proc_start", host_addr_i(s), 0, 0, 0)
}

fn windows_failed(mut h: Host, path: Bytes, how: int) -> int {
    mut b = bytes_new(300)
    put_str(b, "error: ")
    put_slice(b, path.d, 0, path.n)
    put_str(b, " cannot be started: ")
    put_error(b, h, how)
    put(b, 10)
    write_out(2, b)
    return FAILED_COMPILER()
}

// Runs the program: its exit status
fn windows_run(r: Rush, mut j: Job, mut m: Ir, entry: int, rights: Bytes) -> int {
    let front = windows_entry(m, entry, windows_rights(m, rights), rights.n, r.threads)
    mut o = obj_new()
    o.windows = true
    if !rush_code(r, m, o) { rush_broken(m) ; return FAILED_COMPILER() }
    job_step(j, "machine code")
    let path = windows_file(j.h, m, o, front, "program", 0 - 1)
    if path.n == 0 { return FAILED_COMPILER() }
    job_step(j, "write")
    rush_times(r, j)
    let p = windows_start(j.h, path, r.rest, 0 - 2)
    if p < 0 { return windows_failed(j.h, path, p) }
    let status = host_c(j.h, "rt_proc_wait", p, WAIT_FOREVER(), 0, 0)
    host_c(j.h, "rt_proc_end", p, 0, 0, 0)
    return if status < 0 { FAILED_COMPILER() } else { status & 255 }
}

// ---- tests ---------------------------------------------------------------------------------------------------------------------------------------------
// Starts test `entry` as program `number`; what it writes comes from c.from. pid < 0 = it does not run, which is said already
fn windows_test(mut h: Host, m: Ir, o: Obj, entry: int, number: int) -> Child {
    mut c = Child { pid: 0 - 1, from: 0 - 1 }
    let path = windows_file(h, m, o, entry, "test", number)
    if path.n == 0 { return c }
    mut ends = i64_buf(2)
    let made = host_c(h, "rt_pipe", host_addr_i(ends), 0, 0, 0)
    if made < 0 { windows_failed(h, path, made) ; return c }
    c.from = ends[0]
    c.pid = windows_start(h, path, io_argc(), ends[1])
    host_c(h, "rt_fd_close", ends[1], 0, 0, 0)
    if c.pid < 0 { windows_failed(h, path, c.pid) }
    return c
}

// Everything it writes until it ends, and its exit status; 1009 when it ran too long
fn windows_ended(mut h: Host, c: Child, mut b: Bytes) -> int {
    if c.pid < 0 {
        if c.from >= 0 { host_c(h, "rt_fd_close", c.from, 0, 0, 0) }
        return FAILED_COMPILER()
    }
    let late = host_c(h, "rt_now", 0, 0, 0, 0) + RUN_SECONDS() * 1000000000
    while true {
        let ready = host_c(h, "rt_fd_ready", c.from, 1, late, 0)
        if ready <= 0 { host_c(h, "rt_proc_signal", c.pid, 9, 0, 0) ; break }
        bytes_room(b, 65536)
        let n = io_read(c.from, b.d, b.n, 65536)
        if n <= 0 { break }
        b.n += n
    }
    host_c(h, "rt_fd_close", c.from, 0, 0, 0)
    let how = host_c(h, "rt_proc_wait", c.pid, WAIT_FOREVER(), 0, 0)
    host_c(h, "rt_proc_end", c.pid, 0, 0, 0)
    return if how < 0 { FAILED_COMPILER() } else if how > 255 { 1000 + (how & 127) } else { how }
}
