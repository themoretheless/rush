// Programs for Windows on x86-64 from the text form of the IR: the optimiser, the back end and the image writer together.
//
//   tool_pe OUT.exe LEVEL FILE.rir RUNTIME.a|OBJECT.o...
//
// LEVEL = raw (the program as it is), 0 or 1 (behind the optimiser). The files behind the program are ELF objects for x86-64 or
// archives of them; one of them defines rt_start. The entry is main() -> i64. The text form has only numbers for checks. What they
// stand for is read from the comments rushc writes, `; site NUMBER KIND FILE:LINE:COLUMN TEXT`; without one the place of a check is its
// place in the text form, its kind that of its instruction.
// Exit status: 0, or 2 when the program cannot be compiled or linked

fn tp_stop(mut b: Bytes) -> int {
    put(b, 10)
    write_out(2, b)
    return 2
}

fn tp_file(i: int) -> Bytes {
    mut b = read_file(io_arg(i))
    if b.n < 0 {
        mut s = bytes_new(100)
        put_str(s, "cannot read ")
        put_str(s, io_arg(i))
        tp_stop(s)
        die("stopped")
    }
    return b
}

// Kind of the failed check an instruction stands for (docs/runtime.md, section 2), 0 = it has none
fn tp_check(op: int) -> int {
    if op == O_CHKIDX() { return 1 }
    if op == O_SADDT() || op == O_UADDT() { return 2 }
    if op == O_SSUBT() || op == O_USUBT() { return 3 }
    if op == O_SMULT() || op == O_UMULT() { return 4 }
    if op == O_CHK() || op == O_CHKQC() { return 7 }
    return if op == O_TRAP() { 9 } else { 0 }
}

fn tp_sites(mut m: Ir) {
    let left = name_of_str(m.names, "left")
    let right = name_of_str(m.names, "right")
    let text = name_of_str(m.names, "left ? right")
    for v in irange(0, m.ins.n) {
        let kind = tp_check(m.ins.op[v])
        if kind != 0 {
            let s = m.ins.x[v]
            while m.sites.kind.n <= s { site_new(m, 0, 0, 0, 0, 0) }
            let pos = m.ins.pos[v]
            m.sites.kind.d[s] = kind
            m.sites.file.d[s] = pos_file(pos)
            m.sites.line.d[s] = pos_line(pos)
            m.sites.col.d[s] = pos_col(pos)
            m.sites.text.d[s] = text
            m.sites.left.d[s] = left
            m.sites.right.d[s] = right
        }
    }
}

// A number at a place of the text; the place behind it, -1 = there is none
fn tp_int(b: Bytes, at: int, end: int, mut out: Ints) -> int {
    mut p = at
    mut v = 0
    while p < end && p < at + 9 {
        let c = b.d[p]
        if c < 48 || c > 57 { break }
        v = v * 10 + c - 48
        p += 1
    }
    ints_push(out, v)
    return if p == at { 0 - 1 } else { p }
}

// The comments about checks
fn tp_comments(mut m: Ir, b: Bytes) {
    mut head = bytes_new(16)
    put_str(head, "; site ")
    mut at = 0
    while at < b.n {
        mut end = at
        while end < b.n && b.d[end] != 10 { end += 1 }
        mut k = 0
        while k < head.n && at + k < end && b.d[at + k] == head.d[k] { k += 1 }
        if k == head.n { tp_comment(m, b, at + k, end) }
        at = end + 1
    }
}

fn tp_comment(mut m: Ir, b: Bytes, from: int, end: int) {
    mut v = ints_new(8)
    let kind = tp_int(b, from, end, v)
    if kind < 0 { return }
    let file = tp_int(b, kind + 1, end, v)
    if file < 0 { return }
    // The text begins behind the next blank; the last two colons in front of it stand before line and column
    mut text = file + 1
    mut colon = 0
    mut before = 0
    while text < end && b.d[text] != 32 {
        if b.d[text] == 58 {
            before = colon
            colon = text
        }
        text += 1
    }
    if before <= file { return }
    tp_int(b, before + 1, end, v)
    tp_int(b, colon + 1, end, v)
    let s = v.d[0]
    while m.sites.kind.n <= s && s < (1 << 20) { site_new(m, 0, 0, 0, 0, 0) }
    if s >= m.sites.kind.n { return }
    m.sites.kind.d[s] = v.d[1]
    m.sites.file.d[s] = name_of(m.names, b.d, file + 1, before - file - 1)
    m.sites.line.d[s] = v.d[2]
    m.sites.col.d[s] = v.d[3]
    m.sites.text.d[s] = name_of(m.names, b.d, min2(text + 1, end), end - min2(text + 1, end))
    m.sites.left.d[s] = 0
    m.sites.right.d[s] = 0
}

// Reads and compiles the program; m.bad and m.msg tell why it did not work
fn tp_compile(mut m: Ir, mut o: Obj, level: int) {
    let text = tp_file(2)
    m.pos = pos_make(name_of_str(m.names, io_arg(2)), 0, 0)
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return }
    tp_sites(m)
    tp_comments(m, text)
    if level != 114 {
        mut p = opt_new()
        m.ops.flags[O_NO_RECORDS()] = 1
        opt_run(m, p, level - 48)
    }
    if m.bad == 0 { x64_module(m, o) }
}

fn main() -> int {
    if io_argc() < 4 { die("usage: tool_pe OUT.exe raw|0|1 FILE.rir RUNTIME.a|OBJECT.o...") }
    mut m = ir_new()
    mut o = obj_new()
    o.x64 = true
    o.windows = true
    tp_compile(m, o, io_arg(1)[0])
    if m.bad != 0 { return tp_stop(m.msg) }
    let entry = name_of_str(m.names, "main")
    let f = fun_find(m, entry)
    mut fits = f >= 0
    if fits { fits = m.fun.nrets[f] == 1 }
    if fits { fits = m.pool.d[m.fun.rets[f]] == T_I64() }
    if !fits { die("the program has no main() -> i64") }
    mut h = host_new()
    mut l = link_new(h)
    link_windows(l)
    for i in irange(3, io_argc()) { link_file(l, tp_file(i), io_arg(i), true) }
    if !pe_write(l, m, o, entry, io_arg(0)) { return tp_stop(l.msg) }
    return 0
}
