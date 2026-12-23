// tool_msl LEVEL FILE.rir...
//   prints the Metal text of the kernel in each test case (gpu_case.r) for a level: 2, 1, 0, or b for the first one whose
//   launch rows hold. Fields of the environment get the names of the buffers.

fn main() -> int {
    mut o = bytes_new(65536)
    mut code = 0
    mut x = msl_new()
    let level = if io_arg(0)[0] == 98 { 0 - 1 } else { io_arg(0)[0] - 48 }
    msl_head(o)
    for i in irange(1, io_argc()) { code = max2(code, show_file(x, io_arg(i), level, o)) }
    write_out(1, o)
    return code
}

fn show_say(mut o: Bytes, path: str, msg: Bytes, what: str) -> int {
    put_str(o, "// ")
    put_str(o, path)
    put_str(o, ": ")
    put_str(o, what)
    put_slice(o, msg.d, 0, msg.n)
    put(o, 10)
    return 1
}

fn show_file(mut x: Msl, path: str, want: int, mut o: Bytes) -> int {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 { return show_say(o, path, m.msg, "cannot read the file") }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return show_say(o, path, m.msg, "") }
    mut c = case_new()
    case_read(c, m, text)
    if c.bad != 0 { return show_say(o, path, c.msg, "") }
    while m.sites.kind.n < 1000 { site_new(m, 0, 0, 0, 0, 0) }
    mut places = ints_new(8)
    x.names.n = 0
    mut i = 0
    while i < c.rel.n {
        ints_push(places, c.rel.d[i])
        msl_label(x, c.rel.d[i], c.buf.d[c.rel.d[i + 1]])
        i += 3
    }
    mut g = gpu_range_new()
    mut scratch = ints_new(64)
    mut level = if want < 0 { 2 } else { want }
    while level >= 0 {
        mut k = gpu_new()
        gpu_prepare(g, k, m, c.fun, places, level, 16777216)
        if k.bad != 0 { return show_say(o, path, k.msg, "") }
        if k.f >= 0 {
            if want >= 0 || gpu_rows_hold(g.rows, g.count, c.env, c.nx, c.ny, c.nz, scratch) {
                msl_text(x, g, k, m, o)
                if k.bad != 0 { return show_say(o, path, k.msg, "") }
                return 0
            }
        }
        level -= 1
    }
    return show_say(o, path, m.msg, "no level fits")
}
