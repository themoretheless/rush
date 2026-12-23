// tool_interp run FILE.rir [--strict] [--steps N] [--memory MB]     MB = what the program may take, 128; the interpreter itself takes up to twelve times that
//   prints what the function main prints, then "= value" for each result or "trap site N"; exit code 0.
//   Exit code 2 and a message: the file cannot be read, the program is malformed or misuses memory.

fn main() -> int {
    mut o = bytes_new(4096)
    let code = tool_main(o)
    write_out(1, o)
    return code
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

// A number of at most 18 digits, or -1
fn tool_number(s: str) -> int {
    let n = len(s)
    if n == 0 || n > 18 { return -1 }
    mut x = 0
    mut i = 0
    while i < n {
        if s[i] < 48 || s[i] > 57 { return -1 }
        x = x * 10 + s[i] - 48
        i += 1
    }
    return x
}

fn tool_fail(mut m: Ir, what: str) -> int {
    if len(what) > 0 { put_str(m.msg, what) }
    put(m.msg, 10)
    write_out(2, m.msg)
    return 2
}

fn tool_main(mut o: Bytes) -> int {
    mut m = ir_new()
    if io_argc() < 2 || !tool_same(io_arg(0), "run") { return tool_fail(m, "usage: tool_interp run FILE.rir [--strict] [--steps N] [--memory MB]") }
    let text = read_file(io_arg(1))
    if text.n < 0 { return tool_fail(m, "cannot read the file") }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return tool_fail(m, "") }
    let fun = fun_find(m, name_of_str(m.names, "main"))
    if fun < 0 { return tool_fail(m, "there is no function main") }
    mut vm = vm_new(m)
    vm.limit = 128 << 20
    mut i = 2
    while i < io_argc() {
        if tool_same(io_arg(i), "--strict") { vm_strict(vm, m, true) }
        else if tool_same(io_arg(i), "--steps") {
            i += 1
            if i < io_argc() { vm.steps = tool_number(io_arg(i)) } else { vm.steps = -1 }
            if vm.steps < 0 { return tool_fail(m, "--steps needs a number") }
        }
        else if tool_same(io_arg(i), "--memory") {
            i += 1
            vm.limit = if i < io_argc() { tool_number(io_arg(i)) << 20 } else { 0 }
            if vm.limit <= 0 { return tool_fail(m, "--memory needs a number of megabytes") }
        }
        else { return tool_fail(m, "unknown option") }
        i += 1
    }
    let how = vm_run(vm, m, fun)
    put_slice(o, vm.out.d, 0, vm.out.n)
    if how == 2 {
        put(vm.msg, 10)
        write_out(2, vm.msg)
        return 2
    }
    if how == 3 {
        put_str(o, "exit ")
        put_int(o, vm.site & 255)
        put(o, 10)
    } else if how == 1 { tool_trap(o, vm.site, vm.kind) } else { tool_results(o, m, fun, vm.ret) }
    return 0
}

fn tool_trap(mut o: Bytes, site: int, kind: int) {
    put_str(o, "trap ")
    if kind != 0 {
        put_str(o, "kind ")
        put_int(o, kind)
    } else {
        put_str(o, "site ")
        put_int(o, site)
    }
    put(o, 10)
}

// Integers in decimal, floating point numbers and vectors as their bits
fn tool_results(mut o: Bytes, m: Ir, fun: int, ret: i64_buf) {
    mut i = 0
    while i < m.fun.nrets[fun] {
        let ty = m.pool.d[m.fun.rets[fun] + i]
        put_str(o, "= ")
        if ty == T_V() { put_hex(o, ret[2 * i + 1], 16) }
        if ty <= T_I64() { put_int(o, ret[2 * i]) } else { put_hex(o, ret[2 * i], if ty == T_F32() { 8 } else { 16 }) }
        put(o, 10)
        i += 1
    }
}
