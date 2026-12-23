// tool_gpu STEP FILE.rir KERNEL
//   runs the steps of the GPU back ends up to STEP on one function of a module and prints the module. The prepared copy
//   takes the name of the kernel, so whoever runs the module runs the copy: it has to do the same as before.
//   STEP: expand, tidy, spaces (which prints the address spaces instead of the module)

fn main() -> int {
    mut m = ir_new()
    if io_argc() < 3 {
        put_str(m.msg, "usage: tool_gpu STEP FILE.rir KERNEL")
        return tool_fail(m.msg)
    }
    let text = read_file(io_arg(1))
    if text.n < 0 {
        put_str(m.msg, "cannot read the file")
        return tool_fail(m.msg)
    }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return tool_fail(m.msg) }
    let name = name_of_str(m.names, io_arg(2))
    let from = fun_find(m, name)
    if from < 0 {
        put_str(m.msg, "there is no function with this name")
        return tool_fail(m.msg)
    }
    mut k = gpu_new()
    gpu_expand(k, m, from)
    if !tool_same(io_arg(0), "expand") { gpu_tidy(k, m) }
    if tool_same(io_arg(0), "spaces") { return tool_spaces(k, m) }
    if k.bad != 0 { return tool_fail(k.msg) }
    // The copy and the original exchange their names
    m.fun.name[from] = m.fun.name[k.f]
    m.fun.name[k.f] = name
    m.fun_of.d[name] = k.f + 1
    m.fun_of.d[m.fun.name[from]] = from + 1
    verify_ir(m)
    if m.bad != 0 { return tool_fail(m.msg) }
    mut o = bytes_new(65536)
    put_ir(o, m)
    write_out(1, o)
    return 0
}

// One line for every value that is an address: value, kind, where it comes from
fn tool_spaces(mut k: Gpu, m: Ir) -> int {
    gpu_spaces(k, m)
    if k.bad != 0 { return tool_fail(k.msg) }
    mut o = bytes_new(4096)
    mut i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 {
            if k.kind.d[v] > 0 {
                put_int(o, k.kind.d[v])
                put(o, 32)
                put_int(o, if k.kind.d[v] == GS_SLOT() { gpu_group(k, k.root.d[v]) } else { k.root.d[v] })
                put_ins(o, m, v)
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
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

fn tool_same(s: str, t: str) -> bool {
    let n = len(s)
    if len(t) != n { return false }
    mut i = 0
    while i < n {
        if s[i] != t[i] { return false }
        i += 1
    }
    return true
}
