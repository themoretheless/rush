// What stands behind the RIR, for the programs that use it (rirc.r, rush.r): the optimiser and the code generator, programs in memory and
// in files, the interpreter. A failure in the interpreter is told in the words of the runtime (runtime/arm64/text.S), so whoever reads it
// need not know how the program ran.

fn FAILED_CHECK() -> int { return 101 }     // exit status after a failed check
fn FAILED_COMPILER() -> int { return 70 }   // and after a mistake of the compiler

// ---- machine code ------------------------------------------------------------------------------------------------------------------
// From RIR to machine code. level: -1 = the module as it is, 0 = only what has to be done, 1 = everything.
// check: the module is verified after every pass
fn back_code(mut m: Ir, mut o: Obj, level: int, check: bool) -> bool {
    if level >= 0 {
        mut p = opt_new()
        p.check = b2i(check)
        opt_run(m, p, level)
        if m.bad != 0 { return false }
    }
    a64_module(m, o)
    return m.bad == 0
}

// Runs the entry of a loaded program and writes what it leaves: its exit status
fn back_start(mut h: Host, mut g: Image) -> int {
    image_start(h, g)
    image_flush(h, g)
    if g.state == 2 { return g.value & 255 }
    mut b = bytes_new(1024)
    image_message(h, g, b)
    write_out(2, b)
    return FAILED_CHECK()
}

fn RSHZ_MAGIC() -> int { return 0x313030305a485352 }        // RSHZ0001 (LE)

// Bytes that stand inside of this program between two symbols (tools/inside.S); none when it was built without them.
// Transparently decompresses RSHZ0001 blobs via macOS libcompression when present.
fn back_inside(mut h: Host, first: str, last: str) -> Bytes {
    mut b = bytes_new(16)
    let from = host_named(h, first)
    let to = host_named(h, last)
    if from == 0 || to <= from { return b }
    let packed = to - from
    if packed >= 16 && (from & 7) == 0 {
        mut w = i64_buf(1)
        mut win = i64_buf(2)
        win[0] = from
        win[1] = 2
        host_window_i(w, win)
        let magic = w[0]
        let meta = w[1]
        host_window_i(w, win)
        if magic == RSHZ_MAGIC() {
            let algo = meta & 0xffffffff
            let raw_len = lsr(meta, 32)
            assert(raw_len >= 0 && raw_len < (1 << 30), "bad compressed blob length")
            if raw_len > 0 {
                bytes_room(b, raw_len)
                let got = host_c6(h, "compression_decode_buffer", host_addr(b.d), raw_len, from + 16, packed - 16, 0, algo)
                assert(got == raw_len, "embedded blob decompression failed")
            }
            b.n = raw_len
            return b
        }
    }
    bytes_room(b, packed)
    mut v = i64_buf(3)
    v[0] = host_addr(b.d)
    v[1] = from
    v[2] = packed
    host_copy(v)
    b.n = packed
    return b
}

// Compresses raw bytes with macOS libcompression into RSHZ0001 format (or keeps raw if not smaller).
fn back_pack(mut h: Host, algo: int, raw: Bytes, mut out: Bytes) {
    mut got = 0
    mut tmp = bytes_new(16)
    if raw.n > 0 {
        let cap = raw.n + 65536
        tmp = bytes_new(cap)
        got = host_c6(h, "compression_encode_buffer", host_addr(tmp.d), cap, host_addr(raw.d), raw.n, 0, algo)
    }
    if got <= 0 || 16 + got >= raw.n {
        put_slice(out, raw.d, 0, raw.n)
        return
    }
    put_u64(out, RSHZ_MAGIC())
    put_u64(out, bor(algo, raw.n << 32))
    put_slice(out, tmp.d, 0, got)
}

// The runtime as an archive, for executables
fn back_runtime(mut h: Host, linux: bool, windows: bool) -> Bytes {
    return if windows { back_inside(h, "rush_runtime_windows", "rush_runtime_windows_end") } else if linux { back_inside(h, "rush_runtime_linux", "rush_runtime_linux_end") } else { back_inside(h, "rush_runtime", "rush_runtime_end") }
}

// Machine code of function i: offset, word, then what a reader wants to know: the symbol, the place of a call, the check
fn back_words(mut b: Bytes, m: Ir, o: Obj, i: int) {
    put_name(b, m.names, o.funs.name.d[i])
    put(b, 58)
    put(b, 10)
    let from = o.funs.start.d[i]
    let end = from + o.funs.size.d[i]
    mut r = row_at(o.rels.at, from)
    mut l = row_at(o.lines.at, from)
    mut c = row_at(o.traps.at, from)
    mut at = from
    while at < end {
        put_str(b, "    ")
        put_hex(b, at - from, 5)
        put_str(b, "  ")
        put_hex(b, get_u32(o.text, at), 8)
        while r < o.rels.at.n && o.rels.sect.d[r] == S_TEXT() && o.rels.at.d[r] == at {
            put_str(b, "  ")
            put_name(b, m.names, o.rels.name.d[r])
            r += 1
        }
        at += 4
        while l < o.lines.at.n && o.lines.at.d[l] == at {
            put_str(b, "  at ")
            trap_place(b, m, pos_file(o.lines.pos.d[l]), pos_line(o.lines.pos.d[l]), pos_col(o.lines.pos.d[l]))
            l += 1
        }
        while c < o.traps.at.n && o.traps.at.d[c] == at {
            let s = o.traps.site.d[c]
            put_str(b, "  check ")
            put_int(b, s)
            if s < m.sites.kind.n {
                put_str(b, " at ")
                trap_place(b, m, m.sites.file.d[s], m.sites.line.d[s], m.sites.col.d[s])
            }
            c += 1
        }
        put(b, 10)
    }
}

// The first row whose number is not below x; the numbers grow
fn row_at(list: Ints, x: int) -> int {
    mut lo = 0
    mut hi = list.n
    while lo < hi {
        let mid = (lo + hi) / 2
        if list.d[mid] < x { lo = mid + 1 } else { hi = mid }
    }
    return lo
}

// ---- processes --------------------------------------------------------------------------------------------------------------------------
struct Child { pid: int, from: int }        // a process and the end of the pipe into which it writes; pid 0 = this is the new one

// Starts a copy of this process. What the copy writes to 1 and 2 goes into the pipe
fn child_start(mut h: Host) -> Child {
    mut ends = i64_buf(8)
    host_c(h, "pipe", host_addr_i(ends), 0, 0, 0)
    let from = ends[0] & 0xFFFFFFFF
    let to = (ends[0] >> 32) & 0xFFFFFFFF
    let pid = (host_c(h, "fork", 0, 0, 0, 0) << 32) >> 32
    if pid < 0 { die("no process can be started") }
    if pid == 0 {
        host_c(h, "dup2", to, 1, 0, 0)
        host_c(h, "dup2", to, 2, 0, 0)
        host_c(h, "close", from, 0, 0, 0)
    }
    host_c(h, "close", to, 0, 0, 0)
    return Child { pid: pid, from: from }
}

// Everything that the process still writes
fn child_read(mut h: Host, c: Child, mut b: Bytes) {
    while true {
        bytes_room(b, 65536)
        let n = io_read(c.from, b.d, b.n, 65536)
        if n <= 0 { break }
        b.n += n
    }
    host_c(h, "close", c.from, 0, 0, 0)
}

// Waits for its end: the exit status, or 1000 + the number of the signal that ended it
fn child_end(mut h: Host, c: Child) -> int {
    mut how = i64_buf(8)
    host_c(h, "waitpid", c.pid, host_addr_i(how), 0, 0)
    let s = how[0] & 0xFFFF
    return if (s & 127) == 0 { s >> 8 } else { 1000 + (s & 127) }
}

// Ends this process after so many seconds of work, however busy the machine is, and after twenty times as many in any case
fn child_limit(mut h: Host, seconds: int) {
    mut most = i64_buf(8)
    most[0] = seconds
    most[1] = seconds
    host_c(h, "setrlimit", 0, host_addr_i(most), 0, 0)
    host_c(h, "alarm", 20 * seconds, 0, 0, 0)
}

fn child_exit(mut h: Host, status: int) { host_c(h, "_exit", status, 0, 0, 0) }

// ---- the interpreter ----------------------------------------------------------------------------------------------------------------
// Runs a function () -> i64 and writes what it leaves: the exit status of the program
fn back_interp(mut vm: Vm, mut h: Host, m: Ir, fun: int) -> int {
    let how = vm_run(vm, m, fun)
    write_out(1, vm.out)
    if how == 0 { return vm.ret[0] & 255 }
    if how == 3 { return vm.site & 255 }                    // the program has called exit
    mut b = bytes_new(1024)
    if how == 1 { trap_text(b, h, vm, m, 3, true) }
    else {
        put_str(b, "error: ")
        put_slice(b, vm.msg.d, 0, vm.msg.n)
        put(b, 10)
    }
    write_out(2, b)
    return if how == 1 { FAILED_CHECK() } else { FAILED_COMPILER() }
}

// ---- messages of the interpreter ------------------------------------------------------------------------------------------------------
fn TRAP_INNER() -> int { return 24 }        // so many callers are listed from the inside, so many from the outside
fn TRAP_OUTER() -> int { return 8 }

// The kinds of docs/ir.md section 3
fn TK_INDEX() -> int { return 1 }
fn TK_ADD() -> int { return 2 }
fn TK_SUB() -> int { return 3 }
fn TK_MUL() -> int { return 4 }
fn TK_ZERO() -> int { return 5 }
fn TK_FIT() -> int { return 6 }
fn TK_ASSERT() -> int { return 7 }
fn TK_CLAUSE() -> int { return 8 }
fn TK_UNREACH() -> int { return 9 }
fn TK_SLICE() -> int { return 10 }
fn TK_NEG() -> int { return 11 }
fn TK_SHIFT() -> int { return 12 }
fn TK_MEMORY() -> int { return 13 }
fn TK_STACK() -> int { return 14 }
fn TK_NONE() -> int { return 15 }
fn TK_OTHER() -> int { return 16 }

// An operand of the failed check: its value is known, a float is told by its bits (as f64)
struct TrapSide { known: bool, float: bool, value: int }

// The message of the last run, which ended with a failed check. know: 1 = with the left operand, 2 = with the right one, 3 = both:
// machine code does not always have them. callers: with the list of callers
fn trap_text(mut b: Bytes, mut h: Host, vm: Vm, m: Ir, know: int, callers: bool) {
    let v = vm.c.d[vm.s.pc + 7]
    let has_site = vm.site >= 0 && vm.site < m.sites.kind.n
    let kind = if has_site { m.sites.kind.d[vm.site] } else if vm.kind != 0 { vm.kind } else { TK_OTHER() }
    mut left = TrapSide { known: false, float: false, value: 0 }
    mut right = TrapSide { known: false, float: false, value: 0 }
    trap_sides(vm, m, v, left, right)
    if (know & 1) == 0 { left.known = false }
    if (know & 2) == 0 { right.known = false }
    put_str(b, "error: ")
    if kind == TK_OTHER() && vm.msg.n > 0 { put_slice(b, vm.msg.d, 0, vm.msg.n) }
    else { trap_head(b, h, kind, left, right) }
    mut who = ints_new(1)
    let author = trap_author(vm, m, if has_site { m.sites.file.d[vm.site] } else if v >= 0 { pos_file(m.ins.pos[v]) } else { 0 }, who)
    if author != 0 {
        // The line of the program first, then the one of the library
        next_line(b, "  --> ")
        trap_place(b, m, pos_file(author), pos_line(author), pos_col(author))
        put_str(b, " in ")
        trap_owner(b, m, author, who.d[0])
        next_line(b, "  in ")
        if has_site { trap_place(b, m, m.sites.file.d[vm.site], m.sites.line.d[vm.site], m.sites.col.d[vm.site]) }
        else { let own = m.ins.pos[v] ; trap_place(b, m, pos_file(own), pos_line(own), pos_col(own)) }
    }
    else if has_site {
        next_line(b, "  --> ")
        trap_place(b, m, m.sites.file.d[vm.site], m.sites.line.d[vm.site], m.sites.col.d[vm.site])
        put_str(b, " in ")
        trap_owner(b, m, if v >= 0 { m.ins.pos[v] } else { 0 }, vm.s.fun)
        let text = m.sites.text.d[vm.site]
        if m.names.size.d[text] > 0 {
            next_line(b, "   |  ")
            put_name(b, m.names, text)
        }
        let l = trap_operand(b, h, m, m.sites.left.d[vm.site], left, 0)
        trap_operand(b, h, m, m.sites.right.d[vm.site], right, l)
    }
    else if v >= 0 {
        let pos = m.ins.pos[v]
        next_line(b, if pos != 0 { "  --> " } else { "  in " })
        if pos != 0 { trap_place(b, m, pos_file(pos), pos_line(pos), pos_col(pos)) ; put_str(b, " in ") ; trap_owner(b, m, pos, vm.s.fun) }
        else { put_name(b, m.names, m.fun.name[vm.s.fun]) }
    }
    if callers {
        if v >= 0 { trap_contexts(b, m, m.ins.pos[v], vm.s.fun) }
        trap_callers(b, vm, m)
    }
    put(b, 10)
}

fn next_line(mut b: Bytes, s: str) {
    put(b, 10)
    put_str(b, s)
}

fn trap_place(mut b: Bytes, m: Ir, file: int, line: int, col: int) {
    put_name(b, m.names, file)
    put(b, 58)
    put_int(b, line)
    put(b, 58)
    put_int(b, col)
}

// Name = value. The number of operands written so far
fn trap_operand(mut b: Bytes, mut h: Host, m: Ir, name: int, s: TrapSide, before: int) -> int {
    if name == 0 || !s.known { return before }
    if before == 0 { next_line(b, "   = ") } else { put_str(b, ", ") }
    put_name(b, m.names, name)
    put_str(b, " = ")
    trap_value(b, h, s)
    return before + 1
}

fn trap_value(mut b: Bytes, mut h: Host, s: TrapSide) { if s.float { put_float(b, h, s.value) } else { put_int(b, s.value) } }

// Shortest text that gives the same number again, with a point: what %.*g of C writes with 15 to 17 digits
fn put_float(mut b: Bytes, mut h: Host, bits: int) {
    mut fmt = bytes_new(16)
    put_str(fmt, "%.*g")
    put(fmt, 0)
    mut list = i64_buf(4)
    mut t = u8_buf(64)
    let own = host_number(bits, t)
    if own > 0 {
        put_slice(b, t, 0, own)
        return
    }
    mut digits = 15
    while digits <= 17 {
        list[0] = digits
        list[1] = bits
        // A list of variable arguments is their address on this machine
        host_c(h, "vsnprintf", host_addr(t), 64, host_addr(fmt.d), host_addr_i(list))
        host_c(h, "strtod", host_addr(t), 0, 0, 0)
        if h.args[11] == bits { break }
        digits += 1
    }
    mut i = 0
    mut plain = true
    while i < 63 && t[i] != 0 {
        if t[i] != 45 && (t[i] < 48 || t[i] > 57) { plain = false }
        put(b, t[i])
        i += 1
    }
    if plain { put_str(b, ".0") }
}

// The first line without "error: "
fn trap_head(mut b: Bytes, mut h: Host, kind: int, l: TrapSide, r: TrapSide) {
    if kind == TK_INDEX() || kind == TK_SLICE() || kind == TK_SHIFT() {
        put_str(b, if kind == TK_INDEX() { "index " } else if kind == TK_SLICE() { "slice bound " } else { "shift count " })
        if !l.known { put_str(b, "out of range") ; return }
        trap_value(b, h, l)
        if !r.known { put_str(b, " is out of range") ; return }
        put_str(b, if kind == TK_SLICE() { " is outside 0..=" } else { " is outside 0.." })
        trap_value(b, h, r)
        return
    }
    if kind >= TK_ADD() && kind <= TK_MUL() {
        put_str(b, if kind == TK_ADD() { "addition" } else if kind == TK_SUB() { "subtraction" } else { "multiplication" })
        put_str(b, " overflows")
        if !l.known || !r.known { return }
        put_str(b, ": ")
        trap_value(b, h, l)
        put_str(b, if kind == TK_ADD() { " + " } else if kind == TK_SUB() { " - " } else { " * " })
        trap_value(b, h, r)
        return
    }
    if kind == TK_FIT() {
        if l.known { trap_value(b, h, l) } else { put_str(b, "a number") }
        put_str(b, " does not fit the target type")
        return
    }
    if kind == TK_NEG() {
        put_str(b, "negation overflows")
        if l.known {
            put_str(b, ": ")
            trap_value(b, h, l)
            put_str(b, " has no positive counterpart")
        }
        return
    }
    if kind == TK_MEMORY() {
        put_str(b, "out of memory")
        if !l.known { return }
        put_str(b, ": ")
        trap_value(b, h, l)
        put_str(b, " bytes were requested")
        if r.known && r.value != 0 {
            put_str(b, ", the limit is ")
            trap_value(b, h, r)
        }
        return
    }
    put_str(b, trap_words(kind))
}

fn trap_words(kind: int) -> str {
    if kind == TK_ZERO() { return "division by zero" }
    if kind == TK_ASSERT() { return "assertion failed" }
    if kind == TK_CLAUSE() { return "contract not met" }
    if kind == TK_UNREACH() { return "code marked as unreachable was reached" }
    if kind == TK_STACK() { return "stack overflow" }
    if kind == TK_NONE() { return "there is no value" }
    return "check failed"
}

// The operands of check v, or of the comparison it looks at
fn trap_sides(vm: Vm, m: Ir, v: int, mut l: TrapSide, mut r: TrapSide) {
    if v < 0 { return }
    let op = m.ins.op[v]
    if op == O_CHKIDX() || (op >= O_SADDT() && op <= O_UMULT()) {
        trap_side(vm, m, m.ins.a[v], l)
        trap_side(vm, m, m.ins.b[v], r)
        // x * 2 as x + x, see sl_checked
        if (op == O_SADDT() || op == O_UADDT()) && m.ins.a[v] == m.ins.b[v] && m.ins.x[v] < m.sites.kind.n { if m.sites.kind.d[m.ins.x[v]] == TK_MUL() { r.value = 2 } }
    }
    if op == O_CHK() {
        mut c = m.ins.a[v]
        while m.ins.op[c] == O_TRUNC() || m.ins.op[c] == O_ZEXT() || m.ins.op[c] == O_ZEXT8() { c = m.ins.a[c] }
        if m.ins.op[c] == O_ICMP() || m.ins.op[c] == O_FCMP() {
            trap_side(vm, m, m.ins.a[c], l)
            trap_side(vm, m, m.ins.b[c], r)
            let how = site_bound(m, c, m.ins.x[v])
            r.value += (how >> 1) - 1
            if (how & 1) == 1 {
                let bound = r.value
                r.value = l.value
                l.value = bound
            }
        }
    }
}

fn trap_side(vm: Vm, m: Ir, v: int, mut s: TrapSide) {
    let ty = m.ins.ty[v]
    if ty == T_V() || ty == T_NONE() { return }
    let x = vm.r[vm.s.fp + vm.c.place.d[v]]
    s.known = true
    s.float = ty == T_F32() || ty == T_F64()
    s.value = x
    if ty == T_F32() {
        mut f = i64_buf(8)
        f[0] = 48
        f[1] = x
        s.value = host_float(f)
    }
}

// A failure in a file of the library is one of the call that led there: the innermost call in a file of the program, 0 = there is none
// who gets the function whose code holds that place
fn trap_author(vm: Vm, m: Ir, file: int, mut who: Ints) -> int {
    if !of_library(m, file) { return 0 }
    // Calls that were expanded into the code come before the callers
    let v = vm.c.d[vm.s.pc + 7]
    ints_push(who, vm.s.fun)
    if v >= 0 {
        let near = trap_program(m, m.ins.pos[v], true)
        if near != 0 { return near }
    }
    let n = vm.s.calls.n / 8 - 1
    for i in irange(0, min2(n, TRAP_INNER())) {
        let at = trap_caller(vm, i, n)
        if at >= 0 {
            who.d[0] = vm.s.calls.d[(n - i) * 8 + 2]
            let far = trap_program(m, m.ins.pos[at], false)
            if far != 0 { return far }
        }
    }
    return 0
}

// Name of the function that pos belongs to; fun = the one whose code holds it
fn trap_owner(mut b: Bytes, m: Ir, pos: int, fun: int) { put_name(b, m.names, if pos_context(pos) == 0 { m.fun.name[fun] } else { context_name(m, pos_context(pos)) }) }

// A line for each call that was expanded around pos
fn trap_contexts(mut b: Bytes, m: Ir, pos: int, fun: int) {
    mut p = trap_around(m, pos)
    while p != 0 {
        next_line(b, "  called from ")
        trap_owner(b, m, p, fun)
        // Code that nobody wrote has calls without a place
        if pos_line(p) != 0 { put_str(b, " at ") ; trap_place(b, m, pos_file(p), pos_line(p), pos_col(p)) }
        p = trap_around(m, p)
    }
}

// The callers, equal ones in a row as one line with their number
fn trap_callers(mut b: Bytes, vm: Vm, m: Ir) {
    // The first row belongs to whoever started the run
    let n = vm.s.calls.n / 8 - 1
    mut i = 0
    while i < n {
        if i == TRAP_INNER() && n > TRAP_INNER() + TRAP_OUTER() {
            let gap = n - TRAP_INNER() - TRAP_OUTER()
            next_line(b, "  and ")
            put_int(b, gap)
            put_str(b, if gap == 1 { " more caller" } else { " more callers" })
            i += gap
        }
        let at = trap_caller(vm, i, n)
        mut same = 1
        while i + same < n && !(i + same == TRAP_INNER() && n > TRAP_INNER() + TRAP_OUTER()) && trap_caller(vm, i + same, n) == at { same += 1 }
        next_line(b, "  called from ")
        let fun = vm.s.calls.d[(n - i) * 8 + 2]
        let pos = if at >= 0 { m.ins.pos[at] } else { 0 }
        trap_owner(b, m, pos, fun)
        if pos_line(pos) != 0 {
            put_str(b, " at ")
            trap_place(b, m, pos_file(pos), pos_line(pos), pos_col(pos))
        }
        if same > 1 {
            put_str(b, " (")
            put_int(b, same)
            put_str(b, " times)")
        }
        trap_contexts(b, m, pos, fun)
        i += same
    }
}

// The instruction of call number i from the inside
fn trap_caller(vm: Vm, i: int, n: int) -> int { return vm.s.calls.d[(n - i) * 8 + 6] }
