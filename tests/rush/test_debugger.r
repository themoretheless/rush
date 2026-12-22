// Pure Rush replacement for tests/py/test_debugger.py.
// Exercises --debug (batch CLI) and --debug-json (lockstep interactive IPC + live reload).
//
// Usage:
//   build/rush --io tests/rush/test_debugger.r -- <build_dir>

struct Buf { data: u8_buf, len: int, cap: int }

fn buf_new(cap0: int) -> Buf {
    mut cap = cap0
    if cap < 64 { cap = 64 }
    return Buf { data: u8_buf(cap), len: 0, cap: cap }
}

fn buf_grow(mut b: Buf, need: int) {
    let want = b.len + need
    if want <= b.cap { return 0 }
    mut nc = b.cap
    if nc < 64 { nc = 64 }
    while nc < want { nc = nc * 2 }
    mut nd = u8_buf(nc)
    if b.len > 0 { buf_copy(nd, 0, b.data, 0, b.len) }
    b.data = nd
    b.cap = nc
    return 0
}

fn buf_byte(mut b: Buf, ch: int) {
    buf_grow(b, 1)
    b.data[b.len] = ch
    b.len = b.len + 1
    return 0
}

fn buf_str(mut b: Buf, s: str) {
    let n = len(s)
    if n <= 0 { return 0 }
    buf_grow(b, n)
    u8_write_str(b.data, b.len, s)
    b.len = b.len + n
    return 0
}

fn buf_line(mut b: Buf, s: str) {
    buf_str(b, s)
    buf_byte(b, 10)
    return 0
}

fn buf_cstr(mut b: Buf, s: str) {
    buf_str(b, s)
    buf_byte(b, 0)
    return 0
}

fn buf_slice(mut b: Buf, src: u8_buf, off: int, n: int) {
    if n <= 0 { return 0 }
    buf_grow(b, n)
    buf_copy(b.data, b.len, src, off, n)
    b.len = b.len + n
    return 0
}

fn buf_int(mut b: Buf, val0: int) {
    buf_grow(b, 24)
    b.len = b.len + u8_write_int(b.data, b.len, val0)
    return 0
}

fn buf_to_str(b: Buf) -> str {
    if b.len <= 0 { return "" }
    return io_string(b.data, 0, b.len)
}

fn str_eq(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut ba = u8_buf(n)
    u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn str_cat2(a: str, b: str) -> str {
    mut out = buf_new(len(a) + len(b) + 1)
    buf_str(out, a); buf_str(out, b)
    return buf_to_str(out)
}

fn str_contains(hay: str, needle: str) -> int {
    let nh = len(hay)
    let nn = len(needle)
    if nn == 0 { return 1 }
    if nh < nn { return 0 }
    mut b = u8_buf(nh)
    u8_write_str(b, 0, hay)
    return u8_find(b, 0, nh, needle) >= 0
}

fn str_trim(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut lo = 0
    while lo < n && (b[lo] == 32 || b[lo] == 9 || b[lo] == 10 || b[lo] == 13) { lo = lo + 1 }
    mut hi = n
    while hi > lo && (b[hi - 1] == 32 || b[hi - 1] == 9 || b[hi - 1] == 10 || b[hi - 1] == 13) { hi = hi - 1 }
    if hi <= lo { return "" }
    return io_string(b, lo, hi - lo)
}

fn last_line_trimmed(s: str) -> str {
    let t = str_trim(s)
    let n = len(t)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, t)
    mut last = -1
    for i in irange(0, n) { if b[i] == 10 { last = i } }
    if last < 0 { return t }
    return str_trim(io_string(b, last + 1, n - (last + 1)))
}

fn last_token(s: str) -> str {
    let ln = last_line_trimmed(s)
    let n = len(ln)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, ln)
    mut last = -1
    for i in irange(0, n) { if b[i] == 32 || b[i] == 9 { last = i } }
    if last < 0 { return ln }
    return io_string(b, last + 1, n - (last + 1))
}

fn write_all(path: str, s: str) {
    let fd = io_open(path, 5)
    assert(fd >= 0, str_cat2("open failed: ", path))
    assert(io_truncate(fd, 0) == 0, "truncate failed")
    mut b = buf_new(len(s) + 1)
    buf_str(b, s)
    mut pos = 0
    while pos < b.len {
        let w = io_write(fd, b.data, pos, b.len - pos)
        assert(w > 0, "short write")
        pos = pos + w
    }
    assert(io_close(fd) == 0, "close failed")
    return 0
}

fn write_all_fd(fd: int, data: u8_buf, n: int, deadline_ms: int) {
    mut pos = 0
    mut pfd = u8_buf(8)
    while pos < n {
        let w = io_write(fd, data, pos, n - pos)
        if w > 0 {
            pos = pos + w
        } else if w == -35 {
            assert(io_now_ms() < deadline_ms, "write_all_fd timeout")
            u8_put_le(pfd, 0, 4, fd)
            u8_put_le(pfd, 4, 2, 4) // POLLOUT
            u8_put_le(pfd, 6, 2, 0)
            io_poll(pfd, 1, 50)
        } else {
            assert(0, "write_all_fd error")
        }
    }
    return 0
}

fn wait_reap(pid: int, deadline_ms: int) -> int {
    while io_now_ms() < deadline_ms {
        let st = io_reap(pid, 0)
        if st != -35 { return st }
        io_sleep(5)
    }
    io_reap(pid, 1)
    assert(0, "child process timeout")
    return -1
}

fn run_batch(bin: str, arg1: str, arg2: str, arg3: str, stdin_s: str) -> str {
    mut pack = buf_new(1024)
    buf_cstr(pack, bin)
    buf_cstr(pack, arg1)
    buf_cstr(pack, arg2)
    buf_cstr(pack, arg3)
    buf_cstr(pack, "PATH=/usr/bin:/bin")
    let sp = io_spawn(pack.data, pack.len, 4)
    assert(sp >= 0, "io_spawn failed")
    let fd = sp & 4294967295
    let pid = sp >> 32
    let dl = io_now_ms() + 15000

    mut in_b = buf_new(len(stdin_s) + 1)
    buf_str(in_b, stdin_s)
    if in_b.len > 0 { write_all_fd(fd, in_b.data, in_b.len, dl) }
    io_shutdown(fd, 1)

    mut out = buf_new(4096)
    mut tmp = u8_buf(4096)
    mut pfd = u8_buf(8)
    mut eof = 0
    while eof == 0 {
        let r = io_read(fd, tmp, 0, 4096)
        if r > 0 {
            buf_slice(out, tmp, 0, r)
        } else if r == 0 {
            eof = 1
        } else if r == -35 {
            assert(io_now_ms() < dl, "run_batch read timeout")
            u8_put_le(pfd, 0, 4, fd)
            u8_put_le(pfd, 4, 2, 1) // POLLIN
            u8_put_le(pfd, 6, 2, 0)
            io_poll(pfd, 1, 50)
        } else {
            eof = 1
        }
    }
    io_close(fd)
    let st = wait_reap(pid, dl)
    assert(st == 0, "run_batch child exited non-zero")
    return buf_to_str(out)
}

struct LineReader {
    fd: int,
    buf: Buf,
    pos: int,
    dl: int
}

fn lr_read_line(mut lr: LineReader) -> str {
    mut pfd = u8_buf(8)
    mut chunk = u8_buf(4096)
    while 1 {
        if lr.pos < lr.buf.len {
            let nl = u8_find_byte(lr.buf.data, lr.pos, lr.buf.len, 10)
            if nl >= 0 {
                let s = io_string(lr.buf.data, lr.pos, nl - lr.pos)
                lr.pos = nl + 1
                return s
            }
        }
        let r = io_read(lr.fd, chunk, 0, 4096)
        if r > 0 {
            buf_slice(lr.buf, chunk, 0, r)
        } else if r == -35 {
            assert(io_now_ms() < lr.dl, "EOF/timeout waiting for debugger line")
            u8_put_le(pfd, 0, 4, lr.fd)
            u8_put_le(pfd, 4, 2, 1)
            u8_put_le(pfd, 6, 2, 0)
            io_poll(pfd, 1, 50)
        } else {
            assert(0, "unexpected EOF waiting for debugger line")
            return ""
        }
    }
    return ""
}

fn lr_read_event(mut lr: LineReader) -> str {
    while 1 {
        let ln = str_trim(lr_read_line(lr))
        if len(ln) > 0 {
            mut b = u8_buf(len(ln))
            u8_write_str(b, 0, ln)
            if b[0] == 123 { return ln }
        }
    }
    return ""
}

fn send_json_line(fd: int, dl: int, s: str) {
    mut b = buf_new(len(s) + 2)
    buf_str(b, s)
    buf_byte(b, 10)
    write_all_fd(fd, b.data, b.len, dl)
    return 0
}

fn make_json_cmd(cmd: str) -> str {
    mut b = buf_new(64)
    buf_byte(b, 123); buf_byte(b, 34); buf_str(b, "cmd"); buf_byte(b, 34); buf_byte(b, 58)
    buf_byte(b, 34); buf_str(b, cmd); buf_byte(b, 34); buf_byte(b, 125)
    return buf_to_str(b)
}

fn make_json_cmd_line(cmd: str, line_no: int) -> str {
    mut b = buf_new(64)
    buf_byte(b, 123); buf_byte(b, 34); buf_str(b, "cmd"); buf_byte(b, 34); buf_byte(b, 58)
    buf_byte(b, 34); buf_str(b, cmd); buf_byte(b, 34); buf_byte(b, 44)
    buf_byte(b, 34); buf_str(b, "line"); buf_byte(b, 34); buf_byte(b, 58)
    buf_int(b, line_no); buf_byte(b, 125)
    return buf_to_str(b)
}

fn make_json_eval(code: str) -> str {
    mut b = buf_new(128)
    buf_byte(b, 123); buf_byte(b, 34); buf_str(b, "cmd"); buf_byte(b, 34); buf_byte(b, 58)
    buf_byte(b, 34); buf_str(b, "eval"); buf_byte(b, 34); buf_byte(b, 44)
    buf_byte(b, 34); buf_str(b, "code"); buf_byte(b, 34); buf_byte(b, 58)
    buf_byte(b, 34); buf_str(b, code); buf_byte(b, 34); buf_byte(b, 125)
    return buf_to_str(b)
}

fn quoted(s: str) -> str {
    mut b = buf_new(len(s) + 4)
    buf_byte(b, 34); buf_str(b, s); buf_byte(b, 34)
    return buf_to_str(b)
}

fn assert_has(hay: str, needle: str, ctx: str) {
    assert(str_contains(hay, needle) != 0, str_cat2(ctx, str_cat2(" missing: ", needle)))
    return 0
}

fn test_stepping_breakpoints_bt_list(bin: str) {
    mut code = buf_new(256)
    buf_line(code, "fn inner(a) {")
    buf_line(code, "    let b = a * 2")
    buf_line(code, "    breakpoint()")
    buf_line(code, "    return b + 1")
    buf_line(code, "}")
    buf_line(code, "fn outer(x) {")
    buf_line(code, "    let r = inner(x)")
    buf_line(code, "    return r + 10")
    buf_line(code, "}")
    buf_line(code, "mut n = 5")
    buf_line(code, "let res = outer(n)")
    buf_line(code, "res")

    mut cmds = buf_new(128)
    buf_line(cmds, "l")
    buf_line(cmds, "n")
    buf_line(cmds, "s")
    buf_line(cmds, "s")
    buf_line(cmds, "bt")
    buf_line(cmds, "locals")
    buf_line(cmds, "b 8")
    buf_line(cmds, "bl")
    buf_line(cmds, "c")
    buf_line(cmds, "p b")
    buf_line(cmds, "d 8")
    buf_line(cmds, "b 8")
    buf_line(cmds, "f")
    buf_line(cmds, "c")

    let out = run_batch(bin, "--debug", "-e", buf_to_str(code), buf_to_str(cmds))
    assert_has(out, "[rush-dbg] stopped (entry) at <main>:10", "step")
    assert_has(out, "[rush-dbg] stopped (step) at inner:2", "step")
    assert_has(out, "#0 inner (line 2)", "step")
    assert_has(out, "#1 outer (line 7)", "step")
    assert_has(out, "#2 <main> (line 11)", "step")
    assert_has(out, "a: int = 5", "step")
    assert_has(out, "[rush-dbg] stopped (breakpoint) at inner:3", "step")
    assert_has(out, "b = 10", "step")
    assert_has(out, "[rush-dbg] breakpoint deleted at line 8", "step")
    assert_has(out, "[rush-dbg] breakpoint set at line 8", "step")
    assert_has(out, "[rush-dbg] stopped (breakpoint) at outer:8", "step")
    assert(str_eq(last_token(out), "21") != 0, "expected final output 21")
    mut requests = buf_new(128)
    buf_line(requests, make_json_cmd_line("break", 2))
    buf_line(requests, make_json_cmd("continue"))
    buf_line(requests, make_json_cmd("backtrace"))
    buf_line(requests, make_json_cmd("continue"))
    let trace = run_batch(bin, "--debug-json", "-e", buf_to_str(code), buf_to_str(requests))
    mut frames = buf_new(128)
    buf_str(frames, quoted("outer")); buf_byte(frames, 44)
    buf_str(frames, quoted("line")); buf_str(frames, ":7}")
    assert_has(trace, buf_to_str(frames), "outer call site")
    frames.len = 0
    buf_str(frames, quoted("<main>")); buf_byte(frames, 44)
    buf_str(frames, quoted("line")); buf_str(frames, ":11}")
    assert_has(trace, buf_to_str(frames), "main call site")
    return 0
}

fn test_live_set(bin: str) {
    mut code = buf_new(128)
    buf_line(code, "mut x = 10")
    buf_line(code, "mut y = 2.5")
    buf_line(code, "mut flag = 0")
    buf_line(code, "breakpoint()")
    buf_line(code, "let sum = float(x + flag) + y")
    buf_line(code, "sum")

    mut cmds = buf_new(128)
    buf_line(cmds, "c")
    buf_line(cmds, "set x = 40")
    buf_line(cmds, "set y = 1.25")
    buf_line(cmds, "set flag = true")
    buf_line(cmds, "locals")
    buf_line(cmds, "c")

    let out = run_batch(bin, "--debug", "-e", buf_to_str(code), buf_to_str(cmds))
    assert_has(out, "[rush-dbg] set x = 40", "set")
    assert_has(out, "[rush-dbg] set y = 1.25", "set")
    assert_has(out, "[rush-dbg] set flag = 1", "set")
    assert_has(last_line_trimmed(out), "42.25", "set final")
    return 0
}

fn test_live_eval(bin: str) {
    mut code = buf_new(192)
    buf_line(code, "struct Pair { a: int, b: int }")
    buf_line(code, "fn scale(k, m) {")
    buf_line(code, "    return k * m")
    buf_line(code, "}")
    buf_line(code, "mut v = 6")
    buf_line(code, "mut f = 1.5")
    buf_str(code, "let s = "); buf_str(code, quoted("hi")); buf_byte(code, 10)
    buf_line(code, "let p = Pair { a: 3, b: 4 }")
    buf_line(code, "breakpoint()")
    buf_line(code, "v")

    mut cmds = buf_new(128)
    buf_line(cmds, "c")
    buf_line(cmds, "eval scale(v, 7) + 1")
    buf_line(cmds, "eval f * 2.0")
    buf_line(cmds, "eval s")
    buf_line(cmds, "c")

    let out = run_batch(bin, "--debug", "-e", buf_to_str(code), buf_to_str(cmds))
    assert_has(out, "=> 43", "eval")
    assert_has(out, "=> 3", "eval")
    assert_has(out, str_cat2("=> ", quoted("hi")), "eval")
    return 0
}

fn test_live_hotpatch(bin: str) {
    mut code = buf_new(192)
    buf_line(code, "fn step(x) {")
    buf_line(code, "    return x + 1")
    buf_line(code, "}")
    buf_line(code, "mut i = 0")
    buf_line(code, "mut acc = 0")
    buf_line(code, "while i < 4 {")
    buf_line(code, "    acc = acc + step(i)")
    buf_line(code, "    i = i + 1")
    buf_line(code, "}")
    buf_line(code, "acc")

    mut cmds = buf_new(128)
    buf_line(cmds, "b 7")
    buf_line(cmds, "c")
    buf_line(cmds, "c")
    buf_line(cmds, "c")
    buf_line(cmds, "locals")
    buf_line(cmds, "eval fn step(x) { return x + 100 }")
    buf_line(cmds, "d 7")
    buf_line(cmds, "c")

    let out = run_batch(bin, "--debug", "-e", buf_to_str(code), buf_to_str(cmds))
    assert_has(out, "[rush-dbg] patched function step", "hotpatch")
    assert_has(out, "acc: int = 3", "hotpatch")
    assert(str_eq(last_token(out), "208") != 0, "expected final output 208")
    return 0
}

fn test_live_file_reload(bin: str) {
    mut v1 = buf_new(192)
    buf_line(v1, "fn bonus(x) {")
    buf_line(v1, "    return x + 1")
    buf_line(v1, "}")
    buf_line(v1, "mut acc = 0")
    buf_line(v1, "mut i = 0")
    buf_line(v1, "while i < 3 {")
    buf_line(v1, "    acc = acc + bonus(i)")
    buf_line(v1, "    i = i + 1")
    buf_line(v1, "}")
    buf_line(v1, "acc")

    mut v2_bad = buf_new(128)
    buf_line(v2_bad, "fn bonus(x) {")
    buf_line(v2_bad, "    return x + 1")
    buf_line(v2_bad, "}")
    buf_line(v2_bad, "let bad = 1 +")

    mut v2_ok = buf_new(192)
    buf_line(v2_ok, "fn bonus(x) {")
    buf_line(v2_ok, "    return x * 10")
    buf_line(v2_ok, "}")
    buf_line(v2_ok, "mut acc = 0")
    buf_line(v2_ok, "mut i = 0")
    buf_line(v2_ok, "while i < 3 {")
    buf_line(v2_ok, "    acc = acc + bonus(i)")
    buf_line(v2_ok, "    i = i + 1")
    buf_line(v2_ok, "}")
    buf_line(v2_ok, "acc")

    mut path_b = buf_new(128)
    buf_str(path_b, "/tmp/rush_dbg_live_")
    buf_int(path_b, io_now_ms())
    buf_byte(path_b, 95)
    buf_int(path_b, io_serial())
    buf_str(path_b, ".r")
    let path = buf_to_str(path_b)
    write_all(path, buf_to_str(v1))

    mut pack = buf_new(512)
    buf_cstr(pack, bin)
    buf_cstr(pack, "--debug-json")
    buf_cstr(pack, path)
    buf_cstr(pack, "PATH=/usr/bin:/bin")
    let sp = io_spawn(pack.data, pack.len, 3)
    assert(sp >= 0, "io_spawn --debug-json failed")
    let fd = sp & 4294967295
    let pid = sp >> 32
    let dl = io_now_ms() + 15000
    mut lr = LineReader { fd: fd, buf: buf_new(4096), pos: 0, dl: dl }

    let ev0 = lr_read_event(lr)
    assert_has(ev0, quoted("stopped"), "entry")
    assert_has(ev0, quoted("entry"), "entry")

    send_json_line(fd, dl, make_json_cmd_line("break", 7))
    assert_has(lr_read_event(lr), quoted("breakpoint"), "bp")

    send_json_line(fd, dl, make_json_cmd("continue"))
    assert_has(lr_read_event(lr), ":7", "c1")

    send_json_line(fd, dl, make_json_cmd("continue"))
    let ev2 = lr_read_event(lr)
    assert_has(ev2, ":7", "c2")
    mut q_acc = buf_new(64); buf_str(q_acc, quoted("acc")); buf_byte(q_acc, 44); buf_byte(q_acc, 34); buf_str(q_acc, "type"); buf_byte(q_acc, 34); buf_byte(q_acc, 58); buf_byte(q_acc, 34); buf_str(q_acc, "int"); buf_byte(q_acc, 34); buf_byte(q_acc, 44); buf_byte(q_acc, 34); buf_str(q_acc, "value"); buf_byte(q_acc, 34); buf_str(q_acc, ":1")
    mut q_i = buf_new(64); buf_str(q_i, quoted("i")); buf_byte(q_i, 44); buf_byte(q_i, 34); buf_str(q_i, "type"); buf_byte(q_i, 34); buf_byte(q_i, 58); buf_byte(q_i, 34); buf_str(q_i, "int"); buf_byte(q_i, 34); buf_byte(q_i, 44); buf_byte(q_i, 34); buf_str(q_i, "value"); buf_byte(q_i, 34); buf_str(q_i, ":1")
    assert_has(ev2, buf_to_str(q_acc), "locals acc=1")
    assert_has(ev2, buf_to_str(q_i), "locals i=1")

    write_all(path, buf_to_str(v2_bad))
    send_json_line(fd, dl, make_json_cmd("reload"))
    assert_has(lr_read_event(lr), quoted("error"), "reload error")

    write_all(path, buf_to_str(v2_ok))
    send_json_line(fd, dl, make_json_cmd("reload"))
    let ev_rel = lr_read_event(lr)
    assert_has(ev_rel, quoted("reloaded"), "reload ok")
    assert_has(ev_rel, str_cat2(quoted("gen"), ":1"), "reload gen=1")

    send_json_line(fd, dl, make_json_eval("bonus(5)"))
    let ev_ev = lr_read_event(lr)
    assert_has(ev_ev, quoted("eval"), "eval event")
    mut qt_int = buf_new(32); buf_str(qt_int, quoted("type")); buf_byte(qt_int, 58); buf_str(qt_int, quoted("int"))
    assert_has(ev_ev, buf_to_str(qt_int), "eval type")
    assert_has(ev_ev, str_cat2(quoted("value"), ":50"), "eval value=50")

    send_json_line(fd, dl, make_json_cmd("backtrace"))
    let ev_bt = lr_read_event(lr)
    assert_has(ev_bt, quoted("backtrace"), "bt event")
    assert_has(ev_bt, quoted("frames"), "bt frames")

    send_json_line(fd, dl, make_json_cmd_line("delete", 7))
    assert_has(lr_read_event(lr), quoted("deleted"), "delete bp")

    send_json_line(fd, dl, make_json_cmd("continue"))
    let out_ln = str_trim(lr_read_line(lr))
    assert(str_eq(out_ln, "31") != 0, str_cat2("expected 31, got ", out_ln))
    let ev_ex = lr_read_event(lr)
    assert_has(ev_ex, quoted("exited"), "exited")

    io_close(fd)
    let st = wait_reap(pid, dl)
    io_unlink(path)
    assert(st == 0, "debug-json exited non-zero")
    return 0
}

fn test_noop_without_debug(bin: str) {
    mut code = buf_new(64)
    buf_line(code, "let x = 20")
    buf_line(code, "breakpoint()")
    buf_line(code, "x + 22")
    mut tmp_o = buf_new(64)
    buf_str(tmp_o, "/tmp/rush_dbg_noop_"); buf_int(tmp_o, io_now_ms()); buf_byte(tmp_o, 95); buf_int(tmp_o, io_serial())
    let out_p = buf_to_str(tmp_o)
    let ofd = io_open(out_p, 5)
    assert(ofd >= 0, "open noop out failed")
    assert(io_truncate(ofd, 0) == 0, "trunc noop out failed")
    mut cmd = buf_new(256)
    buf_cstr(cmd, bin); buf_cstr(cmd, "-e"); buf_cstr(cmd, buf_to_str(code))
    let rc = io_run(cmd.data, cmd.len, ofd, -1)
    io_close(ofd)
    let st = io_stat(out_p, 0)
    mut b = buf_new(st + 8)
    let rfd = io_open(out_p, 0)
    let got = io_read(rfd, b.data, 0, st)
    io_close(rfd)
    io_unlink(out_p)
    b.len = got
    assert(rc == 0 && str_eq(str_trim(buf_to_str(b)), "42") != 0, "breakpoint noop failed")
    return 0
}

mut build_arg = "build"
if io_argc() >= 1 { build_arg = io_arg(0) }
let build_real = io_realpath(build_arg)
mut bin_b = buf_new(256)
buf_str(bin_b, build_real); buf_str(bin_b, "/rush")
let bin = buf_to_str(bin_b)

test_stepping_breakpoints_bt_list(bin)
test_live_set(bin)
test_live_eval(bin)
test_live_hotpatch(bin)
test_live_file_reload(bin)
test_noop_without_debug(bin)

mut msg = buf_new(128)
buf_line(msg, "live-edit debugger tests passed (6/6, pure Rush)")
io_write(1, msg.data, 0, msg.len)
0
