// tool_gpuref FILE.rir...
//   runs GPU test cases (gpu_case.r) in the interpreter of RIR. For each file: "case FILE", one line for every buffer
//   (name, bytes in hex), the failed check if there was one. Exit code 1 when a `; trap` line says something else.

fn main() -> int {
    mut o = bytes_new(65536)
    mut code = 0
    mut i = 0
    while i < io_argc() {
        put_str(o, "case ")
        put_str(o, io_arg(i))
        put(o, 10)
        code = max2(code, ref_file(io_arg(i), o))
        i += 1
    }
    write_out(1, o)
    return code
}

fn ref_file(path: str, mut o: Bytes) -> int {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 { return ref_problem(o, m.msg, "cannot read the file") }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return ref_problem(o, m.msg, "") }
    mut c = case_new()
    case_read(c, m, text)
    if c.bad != 0 { return ref_problem(o, c.msg, "") }
    mut r = ref_new(m)
    vm_strict(r.vm, m, true)
    if ref_run(r, m, c) != 0 { return ref_problem(o, r.msg, "") }
    case_print(o, c, m, r.mem)
    case_print_trap(o, r.trap)
    if c.trap.n == 0 { return 0 }
    return if case_compare(o, c, m, r.mem, c.trap, r.mem, r.trap) { 0 } else { 1 }
}

fn ref_problem(mut o: Bytes, msg: Bytes, what: str) -> int {
    put_str(o, "  ")
    put_slice(o, msg.d, 0, msg.n)
    put_str(o, what)
    put(o, 10)
    return 2
}
