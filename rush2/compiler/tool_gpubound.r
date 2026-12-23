// tool_gpubound ROUNDS FILE.rir...
//   checks gpu_bound.r: the kernel of each test case (gpu_case.r) runs in the interpreter as it is and with counted
//   loops. Both have to do the same, unless a thread needs more than ROUNDS rounds. Prints one line for each file.

fn main() -> int {
    mut o = bytes_new(65536)
    mut code = 0
    mut rounds = 0
    let s = io_arg(0)
    mut i = 0
    while i < len(s) {
        rounds = rounds * 10 + s[i] - 48
        i += 1
    }
    i = 1
    while i < io_argc() {
        put_str(o, io_arg(i))
        put_str(o, ": ")
        code = max2(code, bound_file(io_arg(i), rounds, o))
        i += 1
    }
    write_out(1, o)
    return code
}

fn bound_say(mut o: Bytes, msg: Bytes, what: str) -> int {
    put_str(o, what)
    put_slice(o, msg.d, 0, msg.n)
    put(o, 10)
    return 1
}

fn bound_file(path: str, rounds: int, mut o: Bytes) -> int {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 { return bound_say(o, m.msg, "cannot read the file") }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return bound_say(o, m.msg, "") }
    mut c = case_new()
    case_read(c, m, text)
    if c.bad != 0 { return bound_say(o, c.msg, "") }
    mut r = ref_new(m)
    if ref_run(r, m, c) != 0 { return bound_say(o, r.msg, "") }
    mut k = gpu_new()
    gpu_expand(k, m, c.fun)
    gpu_tidy(k, m)
    let none = ints_new(8)
    // The text does not say what its sites are; the new ones must have other numbers
    while m.sites.kind.n < 1000 { site_new(m, 0, 0, 0, 0, 0) }
    let before = m.sites.kind.n
    gpu_bound(k, m, none, rounds)
    gpu_tidy(k, m)
    if k.bad != 0 { return bound_say(o, k.msg, "") }
    verify_ir(m)
    if m.bad != 0 { return bound_say(o, m.msg, "after gpu_bound: ") }
    c.fun = k.f
    mut q = ref_new(m)
    if ref_run(q, m, c) != 0 { return bound_say(o, q.msg, "after gpu_bound: ") }
    if q.trap.n > 0 {
        if q.trap.d[0] >= before {
            put_str(o, "too many rounds, ")
            case_print_trap(o, q.trap)
            return 0
        }
    }
    put_int(o, m.sites.kind.n - before)
    if case_compare(o, c, m, r.mem, r.trap, q.mem, q.trap) {
        put_str(o, " loops counted, the same results")
        put(o, 10)
        return 0
    }
    return 1
}
