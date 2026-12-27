// tool_cuda LIBRARY OPTIONS FILE.rir...
//   launches GPU test cases (gpu_case.r) through ptx.r and cuda.r and compares memory and failed check with the
//   interpreter of RIR. LIBRARY is the imitation of the driver (tests/gpu/fakecuda), its settings stand in FAKECUDA.
//   Prints a line for every file that is wrong and one with the counts; exit code 1 when something is wrong.
//
//   OPTIONS   one word of letters and numbers, "-" = none:
//     l2 l1 l0     only this level of gpu_prepare (all three by default)
//     m1 .. m9     where the buffers lie: 1 together, 2 apart, 3 outside of blocks, more = by chance
//     b            the launches of a file are all pending at once, each belongs to another task
//     k            memory that a kernel does not change is kept on the card
//     t90          target of the text
//     r3           every launch three times
//     f            the files are damaged: whatever is refused, does not end soon or depends on the order of the rounds or on
//                  an address is left out, the others have to agree as always
//     g            through the blob of ptx_kernels and cuda_loop: the launcher takes the level; checks are found in the blob
//     p            prints the text of the kernel, no launch; p2 = with a line in front as ptxi_check -cases wants it.
//                  A kernel that cannot be translated is no mistake then
//     w            writes every launch with text, memory before and after, for tests/gpu/card/check.rush

struct Tool {
    lib: str, level: int, place: int, batch: bool, keep: bool, target: int, again: int, print: int, loose: bool, whole: bool, write: bool,
    host: Host, addr: Ints, block: Ints, made: Ints, w: i64_buf, job: i64_buf, rel: i64_buf, env: Bytes, mem: Bytes, trap: Ints,
    site: Ints, from: int, blobs: CudaBlobs,        // site of every check of the texts so far, where those of the last text begin
    runs: int, bad: int, skipped: int, traps: int
}
struct ToolCase { c: Case, r: Ref, places: Ints, path: str, level: int }

fn main() -> int {
    mut o = bytes_new(65536)
    if io_argc() < 3 {
        put_str(o, "usage: tool_cuda LIBRARY OPTIONS FILE.rir...")
        put(o, 10)
        write_out(2, o)
        return 2
    }
    mut t = Tool {
        lib: io_arg(0), level: 0 - 1, place: 1, batch: false, keep: false, target: 80, again: 1, print: 0, loose: false, whole: false, write: false,
        host: host_new(), addr: ints_new(8), block: ints_new(8), made: ints_new(8), w: i64_buf(8), job: i64_buf(8), rel: i64_buf(1536),
        env: bytes_new(4096), mem: bytes_new(4096), trap: ints_new(8),
        site: ints_new(64), from: 0, blobs: cuda_blobs_new(),
        runs: 0, bad: 0, skipped: 0, traps: 0
    }
    tool_options(t, io_arg(1))
    mut c = cuda_new()
    if t.print == 0 && !t.write {
        if !cuda_open(c, t.lib) {
            put_slice(o, c.msg.d, 0, c.msg.n)
            put(o, 10)
            write_out(2, o)
            return 2
        }
        cuda_hooks(c, tool_find(c, t, "fake_block_of"), tool_find(c, t, "fake_now"), 0)
    }
    mut i = 2
    while i < io_argc() {
        tool_file(t, c, io_arg(i), o)
        i += 1
    }
    if t.print == 0 && !t.write {
        cuda_close(c)
        tool_leaks(t, c, o)
        tool_count(o, io_argc() - 2, " files, ")
        tool_count(o, t.runs, " launches compared, ")
        tool_count(o, t.traps, " with a failed check, ")
        tool_count(o, t.skipped, " levels not possible, ")
        tool_count(o, t.bad, " wrong")
        put(o, 10)
    }
    write_out(1, o)
    if t.print == 2 || t.write { return b2i(t.write && t.bad > 0) }
    return if t.bad > 0 || (t.runs == 0 && t.print == 0) { 1 } else { 0 }
}

fn tool_count(mut o: Bytes, n: int, what: str) {
    put_int(o, n)
    put_str(o, what)
}

fn tool_options(mut t: Tool, s: str) {
    let n = len(s)
    mut i = 0
    while i < n {
        let ch = s[i]
        mut x = 0
        i += 1
        while i < n && s[i] >= 48 && s[i] <= 57 {
            x = x * 10 + s[i] - 48
            i += 1
        }
        if ch == 108 { t.level = x }
        if ch == 109 { t.place = x }
        if ch == 98 { t.batch = true }
        if ch == 107 { t.keep = true }
        if ch == 116 { t.target = x }
        if ch == 114 { t.again = x }
        if ch == 112 { t.print = max2(x, 1) }
        if ch == 102 { t.loose = true }
        if ch == 103 { t.whole = true }
        if ch == 119 { t.write = true }
    }
}

// The library is open already, so this only gives access to the helpers of the imitation
fn tool_find(mut c: Cuda, t: Tool, name: str) -> int { return cuda_symbol(c, cuda_library(c, t.lib), name) }

fn tool_leaks(mut t: Tool, mut c: Cuda, mut o: Bytes) {
    let count = tool_find(c, t, "fake_count")
    mut i = 5
    while i < 10 {
        cuda_c(c, count, i, 0, 0, 0, 0)
        if c.h[9] != 0 {
            put_str(o, "left behind after the end: ")
            put_int(o, c.h[9])
            put_str(o, if i == 5 { " objects" } else if i == 6 { " modules" } else if i == 7 { " streams" } else if i == 8 { " contexts" } else { " bytes of the card" })
            put(o, 10)
            t.bad += 1
        }
        i += 1
    }
}

fn tool_say(mut t: Tool, mut o: Bytes, path: str, level: int, msg: Bytes, what: str) {
    if t.print == 2 || t.loose && level < 0 { return }
    put_str(o, path)
    if level >= 0 {
        put_str(o, " level ")
        put_int(o, level)
    }
    put_str(o, ": ")
    put_str(o, what)
    put_slice(o, msg.d, 0, msg.n)
    put(o, 10)
    t.bad += 1
}

// @name$ref for @name$gpu, -1 = there is none
fn tool_twin(mut m: Ir, f: int) -> int {
    mut b = bytes_new(64)
    put_name(b, m.names, m.fun.name[f])
    if b.n < 4 { return 0 - 1 }
    b.n -= 3
    put_str(b, "ref")
    return fun_find(m, name_of(m.names, b.d, 0, b.n))
}

// Does the kernel not end soon, or does its result depend on the order of the rounds or on an address?
fn tool_order(mut q: ToolCase, m: Ir) -> bool {
    if q.c.nx > 10000 || q.c.ny > 10000 || q.c.nz > 10000 || q.c.nx * q.c.ny * q.c.nz > 10000 { return true }
    q.r.fuel = 200000
    if ref_run(q.r, m, q.c) != 0 { return true }
    mut other = bytes_new(q.r.mem.n + 1)
    put_slice(other, q.r.mem.d, 0, q.r.mem.n)
    mut trap = ints_new(8)
    for i in irange(0, q.r.trap.n) { ints_push(trap, q.r.trap.d[i]) }
    q.r.fuel = 200000
    q.r.back = true
    let e = ref_run(q.r, m, q.c)
    q.r.back = false
    q.r.fuel = 0
    if e != 0 || trap.n != q.r.trap.n { return true }
    for i in irange(0, trap.n) { if trap.d[i] != q.r.trap.d[i] { return true } }
    for i in irange(0, other.n) { if other.d[i] != q.r.mem.d[i] { return true } }
    return false
}

fn tool_file(mut t: Tool, mut c: Cuda, path: str, mut o: Bytes) {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 {
        tool_say(t, o, path, 0 - 1, m.msg, "cannot read the file")
        return
    }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 {
        tool_say(t, o, path, 0 - 1, m.msg, "")
        return
    }
    mut q = ToolCase { c: case_new(), r: ref_new(m), places: ints_new(8), path: path, level: if t.level >= 0 { t.level } else { 2 } }
    case_read(q.c, m, text)
    if q.c.bad != 0 {
        tool_say(t, o, path, 0 - 1, q.c.msg, "")
        return
    }
    if t.print == 0 {
        vm_strict(q.r.vm, m, true)
        // The function NAME$ref, when there is one, does the same with operations that the interpreter knows
        let kernel = q.c.fun
        let twin = tool_twin(m, kernel)
        if twin >= 0 && t.loose { return }
        if twin >= 0 { q.c.fun = twin }
        if t.loose && tool_order(q, m) { return }
        let e = ref_run(q.r, m, q.c)
        q.c.fun = kernel
        if e != 0 {
            tool_say(t, o, path, 0 - 1, q.r.msg, "")
            return
        }
    }
    // Sites that gpu_bound adds must be told apart from those of the file, which have no rows
    while m.sites.kind.n < 1000 { site_new(m, 0, 0, m.sites.kind.n, 0, 0) }
    mut i = 0
    while i < q.c.rel.n {
        ints_push(q.places, q.c.rel.d[i])
        i += 3
    }
    let last = if t.level >= 0 { t.level } else { 0 }
    mut g = gpu_range_new()
    t.addr.n = 0
    t.block.n = 0
    t.made.n = 0
    t.site.n = 0
    if t.whole {
        tool_whole(t, c, m, q, o)
        q.level = last - 1
    }
    while q.level >= last {
        if !tool_level(t, c, m, q, g, o) { break }
        q.level -= 1
    }
    // Pending launches, the last one asks first
    i = t.made.n / 4 - 1
    while i >= 0 && t.batch {
        q.level = t.made.d[4 * i]
        tool_judge(t, c, m, q, i, o)
        i -= 1
    }
    if t.print == 0 && !t.write { tool_end(t, c) }
}

// One level of the kernel: text, launch, comparison. false = the others are not worth trying
fn tool_level(mut t: Tool, mut c: Cuda, mut m: Ir, mut q: ToolCase, mut g: GpuRange, mut o: Bytes) -> bool {
    mut k = gpu_new()
    gpu_prepare(g, k, m, q.c.fun, q.places, q.level, 16777216)
    if k.bad != 0 {
        if !t.loose { tool_say(t, o, q.path, q.level, k.msg, "") }
        return false
    }
    if k.f < 0 {
        t.skipped += 1
        return true
    }
    mut p = ptx_new(t.target)
    mut text = bytes_new(65536)
    let dims = if q.c.nz > 1 { 3 } else if q.c.ny > 1 { 2 } else { 1 }
    if !ptx_kernel(p, m, k.f, m.fun.name[q.c.fun], q.c.env.n, dims, text) {
        if !t.loose { tool_say(t, o, q.path, q.level, m.msg, "") }
        return false
    }
    if t.print > 0 {
        if t.print == 2 {
            put_str(o, "==! valid")
            put(o, 10)
        }
        put_slice(o, text.d, 0, text.n)
        return true
    }
    mut vals = ints_new(256)
    if !gpu_rows_hold(g.rows, g.count, q.c.env, q.c.nx, q.c.ny, q.c.nz, vals) {
        t.skipped += 1
        return true
    }
    if t.write {
        tool_write(t, q, m, text, p.t.site, o)
        return true
    }
    let kernel = cuda_kernel(c, text)
    if kernel < 0 {
        tool_say(t, o, q.path, q.level, c.msg, "")
        return true
    }
    t.from = t.site.n
    for i in irange(0, p.t.site.n) { ints_push(t.site, p.t.site.d[i]) }
    mut n = 0
    while n < t.again {
        tool_launch(t, c, m, q, kernel, o)
        n += 1
    }
    return true
}

fn tool_hex(mut o: Bytes, b: Bytes, from: int, n: int) {
    put(o, 32)
    for i in irange(0, n) { put_hex(o, b.d[from + i], 2) }
    if n == 0 { put(o, 45) }
}
fn tool_numbers(mut o: Bytes, what: str, x: Ints) {
    put_str(o, what)
    for i in irange(0, x.n) { put(o, 32) ; put_int(o, x.d[i]) }
    put(o, 10)
}

// Lines of words; the text of the kernel stands behind its line, which has its number of bytes
fn tool_write(t: Tool, q: ToolCase, m: Ir, text: Bytes, sites: Ints, mut o: Bytes) {
    put_str(o, "case ") ; put_str(o, q.path) ; put(o, 32) ; put_int(o, q.level)
    put(o, 32) ; put_int(o, q.c.nx) ; put(o, 32) ; put_int(o, q.c.ny) ; put(o, 32) ; put_int(o, q.c.nz) ; put(o, 10)
    put_str(o, "env") ; tool_hex(o, q.c.env, 0, q.c.env.n) ; put(o, 10)
    for i in irange(0, q.c.rel.n / 3) { put_str(o, "address ") ; put_int(o, q.c.rel.d[3 * i]) ; put(o, 32) ; put_int(o, q.c.rel.d[3 * i + 1]) ; put(o, 32) ; put_int(o, q.c.rel.d[3 * i + 2]) ; put(o, 10) }
    for b in irange(0, q.c.buf.n) {
        let n = q.c.count.d[b] * case_size(q.c.fmt.d[b])
        put_str(o, "memory ") ; put_int(o, q.c.fmt.d[b])
        tool_hex(o, q.c.mem, q.c.start.d[b], n)
        tool_hex(o, q.r.mem, q.c.start.d[b], n)
        put(o, 10)
    }
    tool_numbers(o, "sites", sites)
    tool_numbers(o, "failed", q.r.trap)
    put_str(o, "text ") ; put_int(o, text.n) ; put(o, 10)
    put_slice(o, text.d, 0, text.n)
    put(o, 10)
}

// The kernel as a program has it
fn tool_whole(mut t: Tool, mut c: Cuda, mut m: Ir, mut q: ToolCase, mut o: Bytes) {
    mut ks = gpu_kernels_new()
    gpu_kernel_add(ks, q.c.fun, 1, 0)
    for i in irange(0, q.places.n) { gpu_kernel_field(ks, q.places.d[i], 0, 1) }
    if q.c.env.n >= 8 { gpu_kernel_field(ks, q.c.env.n - 8, 0, 0) }
    let k = ptx_kernels(ks, m)
    if k.bad != 0 {
        if !t.loose { tool_say(t, o, q.path, q.level, k.msg, "") }
        return
    }
    // The blob and the record of the launch are the last data of the module
    let d = m.dat.size.n - 2
    mut data = bytes_new(m.dat.size.d[d] + 1)
    put_slice(data, m.bytes.d, m.dat.start.d[d], m.dat.size.d[d])
    if m.fun.first[q.c.fun] >= 0 || get_u32(m.bytes, m.dat.start.d[d + 1] + 16) != data.n || get_u32(m.bytes, m.dat.start.d[d + 1] + 24) != 1 {
        tool_say(t, o, q.path, q.level, c.msg, "the record of the launch is wrong")
        return
    }
    let kernel = cuda_blob(c, t.blobs, data)
    if kernel < 0 {
        tool_say(t, o, q.path, q.level, c.msg, "")
        return
    }
    for n in irange(0, t.again) { tool_launch(t, c, m, q, kernel, o) }
}

fn tool_copy(mut t: Tool, to: int, from: int, n: int) {
    t.w[0] = to
    t.w[1] = from
    t.w[2] = n
    host_copy(t.w)
}

// Memory for the buffers of the case with their first contents. How it lies: t.place
fn tool_memory(mut t: Tool, mut c: Cuda, q: ToolCase) {
    let make = tool_find(c, t, "fake_block_new")
    let size = q.c.mem.n + 64
    mut whole = 0
    mut i = 0
    while i < q.c.buf.n {
        let n = q.c.count.d[i] * case_size(q.c.fmt.d[i])
        mut how = t.place
        if how > 3 { how = 1 + (how * 7 + i * 5 + t.runs) % 3 }
        if how == 1 && whole == 0 {
            cuda_c(c, make, size, 0, 0, 0, 0)
            whole = c.h[9]
            ints_push(t.block, whole)
        }
        mut at = whole + q.c.start.d[i]
        if how == 2 {
            cuda_c(c, make, n, 0, 0, 0, 0)
            at = c.h[9]
            ints_push(t.block, at)
        }
        if how == 3 { at = host_c(t.host, "malloc", max2(n, 16), 0, 0, 0) }
        ints_push(t.addr, at)
        tool_copy(t, at, host_addr(q.c.mem.d) + q.c.start.d[i], n)
        i += 1
    }
}

// Does the kernel leave the buffer as it is?
fn tool_same(q: ToolCase, b: int) -> bool {
    mut i = q.c.start.d[b]
    let end = i + q.c.count.d[b] * case_size(q.c.fmt.d[b])
    while i < end {
        if q.c.mem.d[i] != q.r.mem.d[i] { return false }
        i += 1
    }
    return true
}

// The environment with addresses, and the rows of relocations. A pointer into the middle of a buffer gets everything
// behind it
fn tool_env(mut t: Tool, mut c: Cuda, q: ToolCase, first: int) {
    t.env.n = 0
    put_slice(t.env, q.c.env.d, 0, q.c.env.n)
    while (t.env.n & 7) != 0 { put(t.env, 0) }
    mut i = 0
    while i < q.c.rel.n {
        let b = q.c.rel.d[i + 1]
        let n = q.c.count.d[b] * case_size(q.c.fmt.d[b])
        t.w[4] = t.addr.d[first + b] + q.c.rel.d[i + 2]
        tool_copy(t, host_addr(t.env.d) + q.c.rel.d[i], host_addr_i(t.w) + 32, 8)
        t.rel[i] = q.c.rel.d[i]
        t.rel[i + 1] = max2(n - q.c.rel.d[i + 2], 0)
        t.rel[i + 2] = if tool_same(q, b) { 1 } else { 2 + (t.runs + i) % 2 }
        if t.keep && t.rel[i + 2] == 1 { cuda_keep(c, t.addr.d[first + b], n) }
        i += 3
    }
    t.job[0] = host_addr(t.env.d)
    t.job[1] = t.env.n
    t.job[2] = host_addr_i(t.rel)
    t.job[3] = q.c.rel.n / 3
    t.job[4] = q.c.nx
    t.job[5] = q.c.ny
    t.job[6] = q.c.nz
}

fn tool_launch(mut t: Tool, mut c: Cuda, m: Ir, mut q: ToolCase, kernel: int, mut o: Bytes) {
    let first = t.addr.n
    if t.whole {
        // A loop with one small round stays on the processor when nobody insists
        t.job[4] = 1
        t.job[5] = 1
        t.job[6] = 1
        t.job[1] = 0
        t.job[3] = 0
        t.job[7] = 0
        if cuda_loop(c, t.blobs, kernel, t.job, false) != 0 && t.blobs.cost < 500000 { tool_say(t, o, q.path, q.level, c.msg, "a loop with one round was launched") }
        cuda_wait(c, 0)
    }
    let number = t.made.n / 4
    tool_memory(t, c, q)
    tool_env(t, c, q, first)
    t.job[7] = 100 + number
    t.runs += 1
    ints_push(t.made, q.level)
    ints_push(t.made, if t.whole { cuda_loop(c, t.blobs, kernel, t.job, true) & 2 } else { cuda_launch(c, kernel, t.job) })
    ints_push(t.made, c.s.cut)
    ints_push(t.made, t.from)
    if !t.batch { tool_judge(t, c, m, q, number, o) }
}

fn tool_judge(mut t: Tool, mut c: Cuda, m: Ir, mut q: ToolCase, number: int, mut o: Bytes) {
    mut status = t.made.d[4 * number + 1]
    if status == 0 { status = cuda_wait(c, 100 + number) }
    if status > 1 {
        tool_say(t, o, q.path, q.level, c.msg, "")
        cuda_c(c, tool_find(c, t, "fake_why"), 0, 0, 0, 0, 0)
        cuda_say(c, "    ")
        cuda_say_c(c, c.h[9])
        put_slice(o, c.msg.d, 0, c.msg.n)
        put(o, 10)
        return
    }
    t.trap.n = 0
    mut i = 0
    while status == 1 && i < 6 {
        ints_push(t.trap, c.rec[i])
        i += 1
    }
    if status == 1 {
        if t.whole {
            t.trap.d[0] = get_u32(t.blobs.data, cuda_site(c, t.blobs) + 8)
        } else {
            t.trap.d[0] = t.site.d[t.made.d[4 * number + 3] + c.rec[0]]
        }
    }
    t.traps += status
    t.mem.n = 0
    put_slice(t.mem, q.c.mem.d, 0, q.c.mem.n)
    i = 0
    while i < q.c.buf.n {
        tool_copy(t, host_addr(t.mem.d) + q.c.start.d[i], t.addr.d[number * q.c.buf.n + i], q.c.count.d[i] * case_size(q.c.fmt.d[i]))
        i += 1
    }
    if t.made.d[4 * number + 2] == 1 { tool_forgive(t, q) }
    mut said = bytes_new(1024)
    if !case_compare(said, q.c, m, q.r.mem, q.r.trap, t.mem, t.trap) { tool_say(t, o, q.path, q.level, said, "different ") }
}

// Parts behind one with a failed check do not run: there an element may still have its old value
fn tool_forgive(mut t: Tool, q: ToolCase) {
    mut b = 0
    while b < q.c.buf.n {
        let size = case_size(q.c.fmt.d[b])
        let end = q.c.start.d[b] + q.c.count.d[b] * size
        mut i = q.c.start.d[b]
        while i < end {
            mut old = true
            for j in irange(i, i + size) { if t.mem.d[j] != q.c.mem.d[j] { old = false } }
            if old { for j in irange(i, i + size) { t.mem.d[j] = q.r.mem.d[j] } }
            i += size
        }
        b += 1
    }
}

// The blocks go away as the runtime would do it
fn tool_end(mut t: Tool, mut c: Cuda) {
    let find = tool_find(c, t, "fake_block_of")
    let drop = tool_find(c, t, "fake_block_free")
    mut i = 0
    while i < t.block.n {
        cuda_c(c, find, t.block.d[i], host_addr_i(t.w) + 32, 0, 0, 0)
        t.w[7] = 0
        tool_copy(t, host_addr_i(t.w) + 56, t.w[6], 8)
        if t.w[7] != 0 { cuda_forget(c, t.w[7], t.w[4], t.w[5]) }
        cuda_c(c, drop, t.block.d[i], 0, 0, 0, 0)
        i += 1
    }
}
