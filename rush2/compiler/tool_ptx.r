// tool_ptx FILE.rir KERNEL ENV DIMS [TARGET]
//   prints the PTX text of one kernel; ENV = bytes of its environment, DIMS = 1, 2 or 3, TARGET = 80 and up

fn main() -> int {
    mut m = ir_new()
    if io_argc() < 4 {
        put_str(m.msg, "usage: tool_ptx FILE.rir KERNEL ENV DIMS [TARGET]")
        return tool_fail(m.msg)
    }
    let text = read_file(io_arg(0))
    if text.n < 0 {
        put_str(m.msg, "cannot read the file")
        return tool_fail(m.msg)
    }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return tool_fail(m.msg) }
    let name = name_of_str(m.names, io_arg(1))
    let from = fun_find(m, name)
    if from < 0 {
        put_str(m.msg, "there is no function with this name")
        return tool_fail(m.msg)
    }
    mut k = gpu_new()
    gpu_expand(k, m, from)
    gpu_tidy(k, m)
    if k.bad != 0 { return tool_fail(k.msg) }
    mut p = ptx_new(if io_argc() > 4 { tool_int(io_arg(4)) } else { 80 })
    mut o = bytes_new(65536)
    if !ptx_kernel(p, m, k.f, name, tool_int(io_arg(2)), tool_int(io_arg(3)), o) { return tool_fail(m.msg) }
    write_out(1, o)
    return 0
}

fn tool_fail(msg: Bytes) -> int {
    mut o = bytes_new(msg.n + 1)
    put_slice(o, msg.d, 0, msg.n)
    put(o, 10)
    write_out(2, o)
    return 2
}

fn tool_int(s: str) -> int {
    let n = len(s)
    mut x = 0
    mut i = 0
    while i < n {
        if s[i] >= 48 && s[i] <= 57 { x = x * 10 + s[i] - 48 }
        i += 1
    }
    return x
}
