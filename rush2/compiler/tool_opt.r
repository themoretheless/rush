// Development tool of the optimiser.
//   tool run FILE.rir [OPTION]..      optimises and runs; prints like tool_interp
//   tool print FILE.rir [OPTION]..    the optimised module as text
//   tool compare FILE.rir..           runs every program as it is and optimised, tells where the outcomes differ
//                                     and which pass is the first that changes it
//   tool time FILE.rir..              optimises and prints nothing; "tool read" stops in front of the optimiser
//   tool count FILE.rir [OPTION]..    a line for every function: name, instructions, then how many the program executes:
//                                     all, loads, stores, branches, checks, calls
// Options: --level N (0 or 1), --passes N stops after N passes, --fast does not verify after every pass,
// --notes writes to standard error what became of every loop, and the reason when it stays scalar,
// --strict looks for broken promises and unwritten memory while running, --steps N ends endless loops

struct Tool { notes: bool, level: int, passes: int, check: int, steps: int, files: int, first: Bytes, second: Bytes, vm: Vm }

fn main() -> int {
    if io_argc() < 2 { die("usage: tool run|print|compare|time|read|count FILE.rir..") }
    mut t = Tool { notes: false, level: 1, passes: 1 << 62, check: 1, steps: 1 << 62, files: io_argc(), first: bytes_new(4096), second: bytes_new(4096), vm: vm_new(ir_new()) }
    tool_options(t)
    let what = io_arg(0)
    if tool_same(what, "compare") { return tool_compare(t) }
    if tool_same(what, "read") { return tool_time(t, false) }
    if tool_same(what, "time") { return tool_time(t, true) }
    mut m = tool_read(t, io_arg(1))
    if m.bad != 0 { return tool_fail(m) }
    tool_optimise(m, t, t.passes)
    if m.bad != 0 { return tool_fail(m) }
    if tool_same(what, "count") { return tool_count(m, t) }
    if tool_same(what, "print") { put_ir(t.first, m) }
    let code = if tool_same(what, "run") { tool_run(m, t, t.first) } else { 0 }
    write_out(1, t.first)
    if code == 2 {
        put(t.vm.s.msg, 10)
        write_out(2, t.vm.s.msg)
        return 2
    }
    return 0
}

fn tool_time(mut t: Tool, optimised: bool) -> int {
    t.check = 0
    mut i = 1
    while i < t.files {
        mut m = tool_read(t, io_arg(i))
        if m.bad == 0 && optimised { tool_optimise(m, t, t.passes) }
        if m.bad != 0 { return tool_fail(m) }
        i += 1
    }
    return 0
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

fn tool_number(s: str) -> int {
    mut x = 0
    mut i = 0
    while i < len(s) {
        x = x * 10 + s[i] - 48
        i += 1
    }
    return x
}

// Options stand behind the files
fn tool_options(mut t: Tool) {
    mut i = 1
    while i < io_argc() {
        let s = io_arg(i)
        if tool_same(s, "--fast") {
            t.files = min2(t.files, i)
            t.check = 0
        } else if tool_same(s, "--notes") {
            t.files = min2(t.files, i)
            t.notes = true
        } else if tool_same(s, "--strict") {
            t.files = min2(t.files, i)
            t.vm.strict = true
        } else if tool_same(s, "--level") || tool_same(s, "--passes") || tool_same(s, "--steps") {
            t.files = min2(t.files, i)
            let n = tool_number(io_arg(i + 1))
            if s[2] == 108 { t.level = n } else if s[2] == 112 { t.passes = n } else { t.steps = n }
            i += 1
        }
        i += 1
    }
}

fn tool_fail(mut m: Ir) -> int {
    put(m.msg, 10)
    write_out(2, m.msg)
    return 2
}

fn tool_read(mut t: Tool, path: str) -> Ir {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 {
        m.bad = 1
        put_str(m.msg, "cannot read the file")
        return m
    }
    read_ir(m, text)
    if m.bad == 0 && t.check != 0 { verify_ir(m) }
    return m
}

// The number of passes that ran
fn tool_optimise(mut m: Ir, t: Tool, passes: int) -> int {
    mut o = opt_new()
    o.check = t.check
    o.left = passes
    opt_run(m, o, t.level)
    if m.bad == 0 && t.check != 0 { verify_ir(m) }
    if t.notes { tool_notes(m, o.g) }
    return passes - o.left
}

fn tool_notes(m: Ir, g: Cfg) {
    mut o = bytes_new(256)
    for i in irange(0, g.w.x.notes.n / VEC_NOTE()) {
        put_str(o, "loop in ") ; put_name(o, m.names, m.fun.name[g.w.x.notes.d[VEC_NOTE() * i]]) ; put_str(o, ", line ") ; put_int(o, (g.w.x.notes.d[VEC_NOTE() * i + 1] >> 16) & 16777215) ; put_str(o, ": ")
        if g.w.x.notes.d[VEC_NOTE() * i + 2] != 0 { put_str(o, vec_reason(g.w.x.notes.d[VEC_NOTE() * i + 2])) }
        else { put_int(o, g.w.x.notes.d[VEC_NOTE() * i + 3]) ; put_str(o, " rounds in a vector, ") ; put_int(o, g.w.x.notes.d[VEC_NOTE() * i + 4]) ; put_str(o, " vectors in a turn") }
        put(o, 10)
    }
    write_out(2, o)
}

// Runs @main; the output goes to `to`. 0 = finished, 1 = trap, 2 = misuse or malformed
fn tool_run(mut m: Ir, mut t: Tool, mut to: Bytes) -> int {
    let fun = fun_find(m, name_of_str(m.names, "main"))
    if fun < 0 {
        put_str(t.vm.s.msg, "there is no function main")
        return 2
    }
    vm_renew(t.vm, m)
    t.vm.steps = t.steps
    let how = vm_run(t.vm, m, fun)
    put_slice(to, t.vm.s.out.d, 0, t.vm.s.out.n)
    if how == 1 {
        put_str(to, if t.vm.s.kind != 0 { "trap kind " } else { "trap site " })
        put_int(to, if t.vm.s.kind != 0 { t.vm.s.kind } else { t.vm.s.site })
        put(to, 10)
    }
    if how == 0 { tool_results(to, m, fun, t.vm.s.ret) }
    return how
}

// Integers in decimal, floating point numbers and vectors as their bits
fn tool_results(mut to: Bytes, m: Ir, fun: int, ret: i64_buf) {
    mut i = 0
    while i < m.fun.nrets[fun] {
        let ty = m.pool.d[m.fun.rets[fun] + i]
        put_str(to, "= ")
        if ty == T_V() { put_hex(to, ret[2 * i + 1], 16) }
        if ty <= T_I64() { put_int(to, ret[2 * i]) } else { put_hex(to, ret[2 * i], if ty == T_F32() { 8 } else { 16 }) }
        put(to, 10)
        i += 1
    }
}

// Is the outcome the same? The text differs in the site when both end with a trap
fn tool_agrees(t: Tool, how1: int, how2: int) -> bool {
    if how1 != how2 { return false }
    mut n = t.first.n
    mut k = t.second.n
    if how1 == 1 {
        n = last_line(t.first)
        k = last_line(t.second)
    }
    if n != k { return false }
    mut i = 0
    while i < n {
        if t.first.d[i] != t.second.d[i] { return false }
        i += 1
    }
    return true
}

fn last_line(b: Bytes) -> int {
    mut n = b.n - 1
    while n > 0 && b.d[n - 1] != 10 { n -= 1 }
    return n
}

fn tool_compare(mut t: Tool) -> int {
    mut wrong = 0
    mut traps = 0
    mut skipped = 0
    mut i = 1
    while i < t.files {
        t.first.n = 0
        mut m = tool_read(t, io_arg(i))
        let how = if m.bad == 0 { tool_run(m, t, t.first) } else { 2 }
        if m.bad != 0 || how == 2 {
            put(t.second, 10)
            t.second.n = 0
            put_str(t.second, io_arg(i))
            put_str(t.second, ": skipped, ")
            put_slice(t.second, if m.bad != 0 { m.msg.d } else { t.vm.s.msg.d }, 0, if m.bad != 0 { m.msg.n } else { t.vm.s.msg.n })
            put(t.second, 10)
            write_out(1, t.second)
            skipped += 1
        } else {
            traps += b2i(how == 1)
            if !tool_try(t, m, i, how) { wrong += 1 }
        }
        i += 1
    }
    t.first.n = 0
    put_int(t.first, t.files - 1)
    put_str(t.first, " programs, ")
    put_int(t.first, traps)
    put_str(t.first, " end with a trap, ")
    put_int(t.first, skipped)
    put_str(t.first, " skipped, ")
    put_int(t.first, wrong)
    put_str(t.first, " wrong")
    put(t.first, 10)
    write_out(1, t.first)
    // Without a program nothing was compared: the options stand behind the files
    return b2i(wrong > 0 || t.files < 2)
}

// Optimises m, which ended with `how` and the text in t.first, and compares
fn tool_try(mut t: Tool, mut m: Ir, file: int, how: int) -> bool {
    let n = tool_optimise(m, t, 1 << 62)
    t.second.n = 0
    if m.bad == 0 {
        t.vm.s.msg.n = 0
        let now = tool_run(m, t, t.second)
        if tool_agrees(t, how, now) { return true }
    }
    mut lo = 0
    mut hi = n
    if m.bad == 0 {
        // The first pass after which the outcome is another one
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if tool_good(t, file, how, mid) { lo = mid } else { hi = mid }
        }
    }
    mut last = tool_read(t, io_arg(file))
    mut o = opt_new()
    o.check = 1
    o.left = hi
    opt_run(last, o, t.level)
    t.second.n = 0
    put_str(t.second, io_arg(file))
    put_str(t.second, ": wrong after pass ")
    put_int(t.second, hi - o.left)
    put(t.second, 32)
    put_str(t.second, pass_name(o.last))
    if last.bad != 0 {
        put_str(t.second, ": ")
        put_slice(t.second, last.msg.d, 0, last.msg.n)
    }
    put(t.second, 10)
    write_out(1, t.second)
    return false
}

fn tool_good(mut t: Tool, file: int, how: int, passes: int) -> bool {
    mut m = tool_read(t, io_arg(file))
    tool_optimise(m, t, passes)
    if m.bad != 0 { return false }
    t.second.n = 0
    let now = tool_run(m, t, t.second)
    return tool_agrees(t, how, now)
}

// ---- counting --------------------------------------------------------------------------------------
fn CLASSES() -> int { return 6 }

// Which counter an instruction belongs to besides the first one: 1 loads, 2 stores, 3 branches, 4 checks, 5 calls; -1 = costs nothing
fn tool_class(m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if cost_of(m, v) == 0 || op == O_PROJ() || op == O_ADDR() { return 0 - 1 }
    if op == O_LOAD() { return 1 }
    if op == O_STORE() { return 2 }
    if op == O_BR() || op == O_SWITCH() { return 3 }
    if (m.ops.flags[op] & 32) != 0 { return 4 }
    if op_is_call(op) { return 5 }
    return 0
}

// Every block adds what is in it to the counters of its function, which lie in a piece of data
fn tool_count(mut m: Ir, mut t: Tool) -> int {
    let name = name_of_str(m.names, "counters of the tool")
    dat_add(m, name, 8, m.bytes.n, 8 * CLASSES() * m.fun.n, 2)
    mut sizes = ints_new(m.fun.n)
    mut in_block = ints_new(8)
    mut f = 0
    while f < m.fun.n {
        ints_push(sizes, 0)
        mut b = m.fun.first[f]
        while b >= 0 {
            tool_count_block(m, f, b, name, sizes, in_block)
            b = m.blk.nx[b]
        }
        f += 1
    }
    if tool_run(m, t, t.second) == 2 { return 2 }
    f = 0
    while f < m.fun.n {
        if m.fun.first[f] >= 0 {
            put_name(t.first, m.names, m.fun.name[f])
            put(t.first, 32)
            put_int(t.first, sizes.d[f])
            mut i = 0
            while i < CLASSES() {
                put(t.first, 32)
                put_int(t.first, vm_read(t.vm.mem, vm_find(t.vm.mem, t.vm.c.data.d[name] + 8 * (f * CLASSES() + i), 8, false), 8))
                i += 1
            }
            put(t.first, 10)
        }
        f += 1
    }
    write_out(1, t.first)
    return 0
}

fn tool_count_block(mut m: Ir, f: int, b: int, name: int, mut sizes: Ints, mut in_block: Ints) {
    ints_fill(in_block, CLASSES(), 0)
    mut v = m.blk.first[b]
    while v >= 0 {
        let c = tool_class(m, v)
        if c >= 0 { in_block.d[0] += 1 }
        if c > 0 { in_block.d[c] += 1 }
        v = m.ins.nx[v]
    }
    sizes.d[f] += in_block.d[0]
    mut at = m.blk.first[b]
    while m.ins.op[at] == O_PHI() || m.ins.op[at] == O_PARAM() { at = m.ins.nx[at] }
    let p = put_in(m, at, O_ADDR(), T_I64(), 0 - 1, 0 - 1, name, 0)
    mut i = 0
    while i < CLASSES() {
        if in_block.d[i] > 0 {
            let x = put_in(m, at, O_LOAD(), T_I64(), p, 0 - 1, 8 * (f * CLASSES() + i), M_I64())
            let y = put_in(m, at, O_ADD(), T_I64(), x, put_number(m, at, T_I64(), in_block.d[i]), 0, 0)
            let w = put_in(m, at, O_STORE(), 0, p, 0 - 1, 8 * (f * CLASSES() + i), M_I64())
            m.ins.c[w] = y
        }
        i += 1
    }
}
