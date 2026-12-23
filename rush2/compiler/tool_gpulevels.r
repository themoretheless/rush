// tool_gpulevels FILE.rir...
//   checks gpu_range.r and gpu_narrow.r: the kernel of each test case (gpu_case.r) runs in the interpreter as it is and as it
//   is prepared for the levels 2, 1 and 0. Where the rows of the launch hold, memory and failed check have to be the same.
//   Prints one line for each file: for every level "rows, checks left, 64-bit operations left", "-" where the rows fail;
//   "trap" at the end if a check of the kernel fails.
//   With the first argument -p LEVEL the prepared module of the file that follows is printed instead.

fn main() -> int {
    mut o = bytes_new(65536)
    mut code = 0
    mut i = 0
    mut show = 0 - 1
    if io_argc() > 2 {
        let s = io_arg(0)
        if s[0] == 45 {
            show = io_arg(1)[0] - 48
            i = 2
        }
    }
    while i < io_argc() {
        if show < 0 {
            put_str(o, io_arg(i))
            put_str(o, ":")
        }
        code = max2(code, levels_file(io_arg(i), show, o))
        i += 1
    }
    write_out(1, o)
    return code
}

fn levels_say(mut o: Bytes, msg: Bytes, what: str) -> int {
    put_str(o, what)
    put_slice(o, msg.d, 0, msg.n)
    put(o, 10)
    return 1
}

fn levels_file(path: str, show: int, mut o: Bytes) -> int {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 { return levels_say(o, m.msg, " cannot read the file") }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return levels_say(o, m.msg, " ") }
    mut c = case_new()
    case_read(c, m, text)
    if c.bad != 0 { return levels_say(o, c.msg, " ") }
    mut r = ref_new(m)
    vm_strict(r.vm, m, true)
    if ref_run(r, m, c) != 0 { return levels_say(o, r.msg, " ") }
    // The text does not say what its sites are; new ones must have other numbers
    while m.sites.kind.n < 1000 { site_new(m, 0, 0, 0, 0, 0) }
    let sites = m.sites.kind.n
    mut places = ints_new(8)
    mut i = 0
    while i < c.rel.n {
        ints_push(places, c.rel.d[i])
        i += 3
    }
    let fun = c.fun
    mut level = if show >= 0 { show } else { 2 }
    mut g = gpu_range_new()
    while level >= 0 {
        mut k = gpu_new()
        gpu_prepare(g, k, m, fun, places, level, 16777216)
        if k.bad != 0 { return levels_say(o, k.msg, " ") }
        verify_ir(m)
        if m.bad != 0 {
            put_str(o, " level ")
            put_int(o, level)
            put(o, 32)
            return levels_say(o, m.msg, "")
        }
        if show >= 0 {
            put_fun(o, m, k.f)
            levels_rows(o, g.rows, g.count)
            return 0
        }
        put_str(o, "  ")
        put_int(o, g.count)
        put(o, 32)
        levels_count(o, k, m)
        if gpu_rows_hold(g.rows, g.count, c.env, c.nx, c.ny, c.nz, places_scratch()) {
            c.fun = k.f
            mut q = ref_new(m)
            vm_strict(q.vm, m, true)
            if ref_run(q, m, c) != 0 {
                put_str(o, " level ")
                put_int(o, level)
                return levels_say(o, q.msg, ": ")
            }
            mut same = true
            if q.trap.n > 0 { if q.trap.d[0] >= sites { put_str(o, " too many rounds") ; same = false } }
            if same {
                if !case_compare(o, c, m, r.mem, r.trap, q.mem, q.trap) {
                    put_str(o, " DIFFERENT at level ")
                    put_int(o, level)
                    put(o, 10)
                    return 1
                }
            }
        } else {
            put_str(o, " -")
        }
        level -= 1
    }
    if r.trap.n > 0 { put_str(o, " trap") }
    put(o, 10)
    return 0
}

fn places_scratch() -> Ints { return ints_new(256) }

// Checks and 64-bit operations that are left, without the forms that cost nothing
fn levels_count(mut o: Bytes, k: Gpu, m: Ir) {
    mut checks = 0
    mut wide = 0
    mut b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            if op == O_CHK() || op == O_CHKIDX() || (op >= O_SADDT() && op <= O_UMULT()) { checks += 1 }
            if m.ins.ty[v] == T_I64() && op != O_SEXT() && op != O_ZEXT() && op != O_PARAM() && op != O_CONST() { wide += 1 }
            if op == O_ICMP() { if (m.ins.k[v] >> 8) == T_I64() { wide += 1 } }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    put_int(o, checks)
    put(o, 32)
    put_int(o, wide)
}

fn levels_rows(mut o: Bytes, rows: Bytes, count: int) {
    mut i = 0
    while i < count {
        put_str(o, "; row ")
        put_int(o, i)
        put_str(o, ": op ")
        put_int(o, gpu_rows_word(rows, 16 * i, 2))
        put_str(o, " a ")
        put_int(o, gpu_rows_word(rows, 16 * i + 2, 2))
        put_str(o, " b ")
        put_int(o, gpu_rows_word(rows, 16 * i + 4, 2))
        put_str(o, " x ")
        put_int(o, gpu_rows_word(rows, 16 * i + 8, 8))
        put(o, 10)
        i += 1
    }
}
