// Programs in the text form of the IR through the back end, the image writer and the runtime, to
// test these parts together. What the text form does not say is made up: check N of a program
// stands in line N, column 1, instruction N of the module in line N, column 2.
//
//   tool_rir run FILE.rir [TIMES]              loads and runs it, that often
//   tool_rir each FILE.rir NAME...             loads it once and runs functions () -> i64 one after
//                                              the other, also after a check has failed
//   tool_rir write OUT FILE.rir RUNTIME.a      writes a program
//   tool_rir library OUT FILE.rir RUNTIME.a    writes a library with the exported functions
//
// Exit status of run: the result of main as in a file, 101 after a failed check, 2 when it cannot
// be compiled or linked

fn arg_is(i: int, s: str) -> bool {
    let a = io_arg(i)
    if len(a) != len(s) { return false }
    for k in irange(0, len(s)) {
        if a[k] != s[k] { return false }
    }
    return true
}

fn tell(mut b: Bytes) -> int {
    put(b, 10)
    write_out(2, b)
    return 2
}

// Kind of the failed check an instruction stands for (docs/ir.md, section 3)
fn check_kind(op: int) -> int {
    if op == O_CHKIDX() { return 1 }
    if op == O_SADDT() || op == O_UADDT() { return 2 }
    if op == O_SSUBT() || op == O_USUBT() { return 3 }
    if op == O_SMULT() || op == O_UMULT() { return 4 }
    if op == O_CHK() || op == O_CHKQC() { return 7 }
    return if op == O_TRAP() { 9 } else { 0 }
}

fn add_places(mut m: Ir) {
    let file = name_of_str(m.names, "test.rir")
    let text = name_of_str(m.names, "left ? right")
    let left = name_of_str(m.names, "left")
    let right = name_of_str(m.names, "right")
    mut v = 0
    while v < m.ins.n {
        m.ins.pos[v] = pos_make(file, v, 2)
        let kind = check_kind(m.ins.op[v])
        while kind != 0 && m.sites.kind.n <= m.ins.x[v] {
            site_new(m, 0, file, m.sites.kind.n, 1, text)
        }
        if kind != 0 {
            let s = m.ins.x[v]
            m.sites.kind.d[s] = kind
            m.sites.left.d[s] = left
            m.sites.right.d[s] = right
        }
        v += 1
    }
}

// true = the module is compiled
fn compile(mut m: Ir, mut o: Obj, file: int) -> bool {
    let text = read_file(io_arg(file))
    if text.n < 0 {
        m.bad = 1
        put_str(m.msg, "cannot read the program")
        return false
    }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return false }
    add_places(m)
    a64_module(m, o)
    return true
}

// Writes what the program has put out, then how it ended: the exit status
fn finish(mut h: Host, g: Image) -> int {
    image_flush(h, g)
    if g.state == 2 { return g.value & 255 }
    mut b = bytes_new(1024)
    image_message(h, g, b)
    write_out(2, b)
    return 101
}

fn tool_run(mut h: Host, mut m: Ir, mut o: Obj) -> int {
    let entry = name_of_str(m.names, "main")
    if io_argc() < 3 {
        let g = image_run(h, m, o, entry)
        return if m.bad != 0 { tell(m.msg) } else { finish(h, g) }
    }
    mut times = 0
    let a = io_arg(2)
    for k in irange(0, len(a)) { times = times * 10 + a[k] - 48 }
    mut l = link_new(h)
    mut status = 0
    while times > 0 && status != 101 {
        mut g = image_load(h, l, m, o, entry)
        if l.bad != 0 { return tell(l.msg) }
        image_start(h, g)
        status = finish(h, g)
        image_unload(h, l, g)
        times -= 1
    }
    return status
}

fn tool_each(mut h: Host, mut m: Ir, o: Obj) -> int {
    mut l = link_new(h)
    mut g = image_load(h, l, m, o, 0 - 1)
    if l.bad != 0 { return tell(l.msg) }
    mut b = bytes_new(100)
    for i in irange(2, io_argc()) {
        if !image_select(g, o, name_of_str(m.names, io_arg(i))) { die("there is no such function") }
        image_start(h, g)
        let status = finish(h, g)
        b.n = 0
        put_str(b, io_arg(i))
        put(b, 32)
        put_int(b, status)
        put(b, 10)
        write_out(1, b)
    }
    image_unload(h, l, g)
    return 0
}

fn tool_library(mut h: Host, mut m: Ir, o: Obj, runtime: Bytes) -> int {
    mut l = link_new(h)
    link_file(l, runtime, "the runtime", true)
    l.opts.dylib = true
    return if link_write(h, l, m, o, 0 - 1, io_arg(1)) { 0 } else { tell(l.msg) }
}

fn main() -> int {
    mut m = ir_new()
    mut o = obj_new()
    let memory = arg_is(0, "run") || arg_is(0, "each")
    if io_argc() < 2 || (!memory && io_argc() != 4) { die("usage: tool_rir run | each | write | library, see tool_rir.r") }
    if !compile(m, o, if memory { 1 } else { 2 }) { return tell(m.msg) }
    mut h = host_new()
    if arg_is(0, "run") { return tool_run(h, m, o) }
    if arg_is(0, "each") { return tool_each(h, m, o) }
    let runtime = read_file(io_arg(3))
    if arg_is(0, "library") { return tool_library(h, m, o, runtime) }
    if image_file(h, m, o, runtime, name_of_str(m.names, "main"), io_arg(1)) { return 0 }
    return tell(m.msg)
}
