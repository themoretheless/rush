// tool_gputest OPTIONS FILE.rir...
//   launches GPU test cases (gpu_case.r) through the launcher (runtime/arm64/gpu.S or cuda.S) and compares memory, failed check and the
//   decision of the launcher about the level with the interpreter of RIR. Prints a line for every case that is wrong and one
//   with the counts; exit code 1 when something is wrong.
//
//   OPTIONS   one word of letters and numbers, "-" = none:
//     l2 l1 l0     only this level of gpu_prepare (all three by default)
//     b40          kernels in one text (40 by default): the vendor's compiler takes longer to start than for a kernel
//     a            also the blob of all levels, as a program has it, through rt_gpu_loop
//     f            the buffers lie outside of regions
//     p            prints the texts, no launch
//     c            texts for CUDA, the tool is linked with cuda.S. Each kernel has a text of its own then

struct Test {
    host: Host, w: i64_buf, out: i64_buf, home: i64_buf, rows: i64_buf,
    here: int, own: u8_buf,                     // memory for the buffers of a launch
    blob: GpuBlob, job: Ints, path: Bytes, names: Bytes, text: Bytes, envs: Bytes, prog: Bytes, rel: Ints,
    want: Bytes, first: Bytes, traps: Ints, sites: Ints, have: Bytes, trap: Ints,
    level: int, batch: int, print: bool, outside: bool, all: bool, kernels: int, refused: int,
    runs: int, bad: int, skipped: int, failed: int
}

// Rows of t.job; places are those in t.path, t.names, t.envs, t.rel, t.prog, t.sites, t.want and t.first, t.traps
fn J_PATH() -> int { return 0 }
fn J_LEVEL() -> int { return 1 }
fn J_NAME() -> int { return 2 }
fn J_ENV() -> int { return 3 }
fn J_ENVS() -> int { return 4 }
fn J_REL() -> int { return 5 }
fn J_RELS() -> int { return 6 }
fn J_PROG() -> int { return 7 }
fn J_ROWS() -> int { return 8 }
fn J_SITE() -> int { return 9 }
fn J_SITES() -> int { return 10 }
fn J_WANT() -> int { return 11 }
fn J_BYTES() -> int { return 12 }
fn J_TRAP() -> int { return 13 }        // -1 = no check fails
fn J_X() -> int { return 14 }
fn J_Y() -> int { return 15 }
fn J_Z() -> int { return 16 }
fn J_COST() -> int { return 17 }        // operations of a round, -1 = the conditions of the level do not hold
fn J_TEXT() -> int { return 18 }        // for CUDA: place of the text of its own, its bytes
fn J_TEXTS() -> int { return 19 }
fn J_SIZE() -> int { return 20 }

// The seed knows 32 fields: this one lies behind the region record
fn is_cuda(t: Test) -> bool { return t.home[7] == 1 }
fn TEST_ROOM() -> int { return 64 << 20 }
fn TEST_GUARD() -> int { return 6148914691236517205 }

fn main() -> int {
    mut o = bytes_new(65536)
    if io_argc() < 2 {
        put_str(o, "usage: tool_gputest OPTIONS FILE.rir...")
        put(o, 10)
        write_out(2, o)
        return 2
    }
    mut t = Test {
        host: host_new(), w: i64_buf(12), out: i64_buf(8), home: i64_buf(8), rows: i64_buf(4096),
        here: 0, own: u8_buf(16),
        blob: gpu_blob_new(), job: ints_new(256), path: bytes_new(4096), names: bytes_new(4096), text: bytes_new(1 << 20), envs: bytes_new(4096), prog: bytes_new(4096), rel: ints_new(64),
        want: bytes_new(1 << 20), first: bytes_new(1 << 20), traps: ints_new(64), sites: ints_new(64), have: bytes_new(4096), trap: ints_new(8),
        level: 0 - 1, batch: 40, print: false, all: false, outside: false, kernels: 0, refused: 0, runs: 0, bad: 0, skipped: 0, failed: 0
    }
    test_options(t, io_arg(0))
    if !t.print { if !test_open(t, o) { return 1 } }
    mut x = msl_new()
    test_begin(t)
    for i in irange(1, io_argc()) {
        test_file(t, x, io_arg(i), o)
        if t.kernels >= t.batch { test_go(t, o) }
    }
    test_go(t, o)
    if !t.print {
        put_int(o, io_argc() - 1)
        put_str(o, " files, ")
        put_int(o, t.runs)
        put_str(o, " launches compared, ")
        put_int(o, t.failed)
        put_str(o, " with a failed check, ")
        put_int(o, t.skipped)
        put_str(o, " levels not possible, ")
        put_int(o, t.refused)
        put_str(o, " refused, ")
        put_int(o, t.bad)
        put_str(o, " wrong")
        put(o, 10)
    }
    write_out(1, o)
    return if t.bad > 0 || (t.runs == 0 && !t.print) { 1 } else { 0 }
}

fn test_options(mut t: Test, s: str) {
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
        if ch == 98 { t.batch = x }
        if ch == 112 { t.print = true }
        if ch == 97 { t.all = true }
        if ch == 102 { t.outside = true }
        if ch == 99 { t.home[7] = 1 }
    }
}

fn test_open(mut t: Test, mut o: Bytes) -> bool {
    if host_c(t.host, "rt_gpu_open", 0, 0, 0, 0) != 0 {
        test_note(t, o, "no GPU: ", host_c(t.host, "rt_gpu_why", 0, 0, 0, 0))
        write_out(2, o)
        return false
    }
    if t.outside {
        t.own = u8_buf(TEST_ROOM() + 64)
        t.here = (host_addr(t.own) + 63) & (0 - 64)
    } else {
        t.here = host_c(t.host, "rt_region_more", host_addr_i(t.home), TEST_ROOM(), 64, 0)
    }
    return true
}

fn test_begin(mut t: Test) {
    t.job.n = 0
    t.kernels = 0
    t.path.n = 0
    t.names.n = 0
    t.text.n = 0
    t.envs.n = 0
    t.prog.n = 0
    t.rel.n = 0
    t.want.n = 0
    t.first.n = 0
    t.traps.n = 0
    t.sites.n = 0
    msl_head(t.text)
}

fn test_say(mut t: Test, mut o: Bytes, path: str, level: int, msg: Bytes, what: str) {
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

// A text of C behind some words
fn test_note(mut t: Test, mut o: Bytes, what: str, p: int) {
    let n = host_c(t.host, "strlen", p, 0, 0, 0)
    mut b = bytes_new(n + 8)
    test_copy(t, host_addr(b.d), p, n)
    b.n = n
    test_say(t, o, what, 0 - 1, b, "")
}

fn test_copy(mut t: Test, to: int, from: int, n: int) {
    t.w[0] = to
    t.w[1] = from
    t.w[2] = n
    host_copy(t.w)
}

fn test_put(mut t: Test, at: int, x: int) {
    t.w[4] = x
    test_copy(t, at, host_addr_i(t.w) + 32, 8)
}
fn test_get(mut t: Test, at: int) -> int {
    test_copy(t, host_addr_i(t.w) + 32, at, 8)
    return t.w[4]
}

// ---- cases ---------------------------------------------------------------------------------------------------------------
fn test_file(mut t: Test, mut x: Msl, path: str, mut o: Bytes) {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 {
        test_say(t, o, path, 0 - 1, m.msg, "cannot read the file")
        return
    }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 {
        test_say(t, o, path, 0 - 1, m.msg, "")
        return
    }
    mut c = case_new()
    case_read(c, m, text)
    if c.bad == 0 && c.mem.n + 256 > TEST_ROOM() { case_fail(c, "the buffers are too large for this tool") }
    if c.bad != 0 {
        test_say(t, o, path, 0 - 1, c.msg, "")
        return
    }
    mut r = ref_new(m)
    if !t.print {
        vm_strict(r.vm, m, true)
        if ref_run(r, m, c) != 0 {
            test_say(t, o, path, 0 - 1, r.msg, "")
            return
        }
    }
    test_sites(m)
    mut places = ints_new(8)
    x.names.n = 0
    mut i = 0
    while i < c.rel.n {
        ints_push(places, c.rel.d[i])
        if c.rel.d[i + 2] == 0 { msl_label(x, c.rel.d[i], c.buf.d[c.rel.d[i + 1]]) }
        i += 3
    }
    // What all levels of the case share
    mut j = ints_new(J_SIZE())
    for q in irange(0, J_SIZE()) { ints_push(j, 0) }
    j.d[J_PATH()] = t.path.n
    put_str(t.path, path)
    put(t.path, 0)
    j.d[J_ENV()] = t.envs.n
    j.d[J_ENVS()] = c.env.n
    put_slice(t.envs, c.env.d, 0, c.env.n)
    j.d[J_REL()] = t.rel.n
    j.d[J_RELS()] = c.rel.n / 3
    i = 0
    while i < c.rel.n {
        ints_push(t.rel, c.rel.d[i])
        ints_push(t.rel, c.start.d[c.rel.d[i + 1]] + c.rel.d[i + 2])
        i += 3
    }
    j.d[J_WANT()] = t.want.n
    j.d[J_BYTES()] = c.mem.n
    put_slice(t.want, r.mem.d, 0, r.mem.n)
    put_slice(t.first, c.mem.d, 0, c.mem.n)
    j.d[J_TRAP()] = if r.trap.n > 0 { t.traps.n } else { 0 - 1 }
    if r.trap.n > 0 { for q2 in irange(0, 6) { ints_push(t.traps, r.trap.d[q2]) } }
    j.d[J_X()] = c.nx
    j.d[J_Y()] = c.ny
    j.d[J_Z()] = c.nz
    test_levels(t, x, m, c, places, j, o)
}

// Text of RIR has only the numbers of its checks. Here the lines tell them
fn test_sites(mut m: Ir) {
    while m.sites.kind.n < 1000 { site_new(m, 16, 0, 0, 0, 0) }
    for i in irange(0, m.sites.kind.n) { m.sites.line.d[i] = i }
}

fn test_ptx(mut t: Test, mut m: Ir, mut k: Gpu, env: int, mut sites: Ints, mut j: Ints) {
    mut p = ptx_new(80)
    j.d[J_TEXT()] = t.text.n
    mut text = bytes_new(4096)
    if !ptx_kernel(p, m, k.f, k.name, env, 3, text) { gpu_fail(k, m, 0 - 1, "no text for CUDA") ; m.bad = 0 }
    put_slice(t.text, text.d, 0, text.n)
    j.d[J_TEXTS()] = text.n
    ptx_name(t.names, m.names, k.name)
    sites.n = 0
    for i in irange(0, p.t.site.n) { ints_push(sites, p.t.site.d[i]) }
    t.kernels += 1
}

fn test_levels(mut t: Test, mut x: Msl, mut m: Ir, c: Case, places: Ints, mut j: Ints, mut o: Bytes) {
    mut g = gpu_range_new()
    mut scratch = ints_new(256)
    mut level = if t.level >= 0 { t.level } else { 2 }
    let last = if t.level >= 0 { t.level } else { 0 }
    let mark = gpu_mark(m)
    while level >= last {
        mut k = gpu_new()
        gpu_prepare(g, k, m, c.fun, places, level, 16777216)
        if k.bad == 0 && k.f >= 0 {
            let fits = gpu_rows_hold(g.rows, g.count, c.env, c.nx, c.ny, c.nz, scratch)
            j.d[J_COST()] = if fits { max2(scratch.d[g.count - 1], 1) } else { 0 - 1 }
            j.d[J_NAME()] = t.names.n
            if fits && is_cuda(t) {
                test_ptx(t, m, k, c.env.n, x.sites, j)
            } else if fits {
                put_str(t.text, "namespace n")
                put_int(t.text, t.kernels)
                ml(t.text, " {")
                msl_text(x, g, k, m, t.text)
                ml(t.text, "}")
                put(t.names, 110)
                put_int(t.names, t.kernels)
                put_str(t.names, "::")
                msl_kernel_name(t.names, m, k.name)
                t.kernels += 1
            } else {
                t.skipped += 1
            }
            put(t.names, 0)
            j.d[J_LEVEL()] = level
            j.d[J_PROG()] = t.prog.n
            j.d[J_ROWS()] = g.count
            put_slice(t.prog, g.rows.d, 0, 16 * g.count)
            j.d[J_SITE()] = t.sites.n
            j.d[J_SITES()] = if fits { x.sites.n } else { 0 }
            for i in irange(0, j.d[J_SITES()]) { ints_push(t.sites, x.sites.d[i]) }
            if k.bad == 0 { for i2 in irange(0, J_SIZE()) { ints_push(t.job, j.d[i2]) } }
        } else if k.bad == 0 {
            t.skipped += 1
        }
        gpu_cut(m, mark)
        if k.bad != 0 {
            test_kernel_bad(t, j, level, k, o)
            return
        }
        level -= 1
    }
    if t.all { test_whole(t, x, g, m, c, places, j, o) }
}

fn test_kernel_bad(mut t: Test, j: Ints, level: int, k: Gpu, mut o: Bytes) {
    mut p = test_path(t, j, 0)
    put_str(p, ": ")
    put_slice(p, k.msg.d, 0, k.msg.n)
    test_say(t, o, "", level, p, "")
}

fn test_path(t: Test, j: Ints, at: int) -> Bytes {
    mut path = bytes_new(256)
    mut i = j.d[at + J_PATH()]
    while t.path.d[i] != 0 {
        put(path, t.path.d[i])
        i += 1
    }
    return path
}

// The blob a program has, through the one call that a loop needs
fn test_whole(mut t: Test, mut x: Msl, mut g: GpuRange, mut m: Ir, c: Case, places: Ints, mut j: Ints, mut o: Bytes) {
    let k = if is_cuda(t) { ptx_blob(g, m, c.fun, places, 16777216, c.env.n, t.blob) } else { msl_blob(x, g, m, c.fun, places, 16777216, t.blob) }
    if k.bad != 0 {
        test_kernel_bad(t, j, 0 - 1, k, o)
        return
    }
    if t.print {
        put_slice(o, t.blob.o.d, 0, t.blob.o.n)
        return
    }
    t.w[8 + 0] = 0
    t.w[8 + 1] = host_addr(t.blob.o.d)
    t.w[8 + 2] = t.blob.o.n
    t.w[8 + 3] = 1
    j.d[J_LEVEL()] = 9
    test_memory(t, j, 0)
    if test_launch(t, "rt_gpu_loop", host_addr_i(t.w) + 64, j, 0) != 1 {
        mut p = test_path(t, j, 0)
        test_say(t, o, "not launched", 0 - 1, p, "")
    }
    test_judge(t, j, 0, o)
}

// ---- running and comparing -----------------------------------------------------------------------------------------------
fn test_go(mut t: Test, mut o: Bytes) {
    if t.print {
        put_slice(o, t.text.d, 0, t.text.n)
        test_begin(t)
        return
    }
    mut m = ir_new()
    test_sites(m)
    mut rows = bytes_new(256)
    mut sites = ints_new(16)
    mut name = bytes_new(64)
    mut dummy = bytes_new(16)
    put_str(dummy, "never compiled")
    mut j = 0
    while j < t.job.n {
        let fits = t.job.d[j + J_COST()] >= 0
        rows.n = 0
        put_slice(rows, t.prog.d, t.job.d[j + J_PROG()], 16 * t.job.d[j + J_ROWS()])
        sites.n = 0
        for i in irange(0, t.job.d[j + J_SITES()]) { ints_push(sites, t.sites.d[t.job.d[j + J_SITE()] + i]) }
        name.n = 0
        mut p = t.job.d[j + J_NAME()]
        while t.names.d[p] != 0 {
            put(name, t.names.d[p])
            p += 1
        }
        gpu_blob_begin(t.blob, if is_cuda(t) { GPU_CUDA() } else { GPU_METAL() })
        mut own = bytes_new(16)
        if is_cuda(t) { put_slice(own, t.text.d, t.job.d[j + J_TEXT()], t.job.d[j + J_TEXTS()]) }
        gpu_blob_level(t.blob, if !fits { dummy } else if is_cuda(t) { own } else { t.text }, rows, t.job.d[j + J_ROWS()], sites)
        gpu_blob_end(t.blob, m, name)
        let h = host_c(t.host, "rt_gpu_kernel", host_addr(t.blob.o.d), t.blob.o.n, 0, 0)
        test_plan(t, h, j, o)
        if fits && test_ready(t, h, j, o) {
            test_memory(t, t.job, j)
            test_launch(t, "rt_gpu_launch", h, t.job, j)
            test_judge(t, t.job, j, o)
        }
        j += J_SIZE()
    }
    test_begin(t)
}

// The compiler of the vendor breaks down on some correct texts. That is told, but it is no mistake of ours
fn test_ready(mut t: Test, h: int, j: int, mut o: Bytes) -> bool {
    t.host.args[0] = test_find(t, "rt_gpu_ready")
    t.host.args[1] = h
    t.host.args[2] = host_addr(t.envs.d) + t.job.d[j + J_ENV()]
    t.host.args[3] = t.job.d[j + J_ENVS()]
    t.host.args[4] = t.job.d[j + J_X()]
    t.host.args[5] = t.job.d[j + J_Y()]
    t.host.args[6] = t.job.d[j + J_Z()]
    if host_call(t.host.args) != 0 { return true }
    mut p = test_path(t, t.job, j)
    test_say(t, o, "refused by the compiler of the system", t.job.d[j + J_LEVEL()], p, "")
    t.bad -= 1
    t.refused += 1
    return false
}

fn test_find(mut t: Test, name: str) -> int {
    t.host.name.n = 0
    put_str(t.host.name, name)
    put(t.host.name, 0)
    return host_find(t.host.name.d)
}

// Does the launcher come to the same decision about the level, with the same number of operations?
fn test_plan(mut t: Test, h: int, j: int, mut o: Bytes) {
    t.host.args[0] = test_find(t, "rt_gpu_plan")
    t.host.args[1] = h
    t.host.args[2] = host_addr(t.envs.d) + t.job.d[j + J_ENV()]
    t.host.args[3] = t.job.d[j + J_ENVS()]
    t.host.args[4] = t.job.d[j + J_X()]
    t.host.args[5] = t.job.d[j + J_Y()]
    t.host.args[6] = t.job.d[j + J_Z()]
    t.host.args[7] = host_addr_i(t.out)
    let got = host_call(t.host.args)
    let cost = t.job.d[j + J_COST()]
    if (got == 0) != (cost >= 0) || (cost >= 0 && t.out[0] != cost) {
        mut p = test_path(t, t.job, j)
        put_str(p, ", the launcher says ")
        put_int(p, got)
        put(p, 32)
        put_int(p, t.out[0])
        put_str(p, " instead of ")
        put_int(p, cost)
        test_say(t, o, "conditions", t.job.d[j + J_LEVEL()], p, "")
    }
}

// The first contents of the buffers, with something in front and behind that nobody may change
fn test_memory(mut t: Test, j: Ints, at: int) {
    let n = j.d[at + J_BYTES()]
    test_copy(t, t.here + 64, host_addr(t.first.d) + j.d[at + J_WANT()], n)
    for i in irange(0, 8) {
        test_put(t, t.here + 8 * i, TEST_GUARD())
        test_put(t, t.here + 64 + n + 8 * i, TEST_GUARD())
    }
}

fn test_launch(mut t: Test, how: str, handle: int, j: Ints, at: int) -> int {
    let env = host_addr(t.envs.d) + j.d[at + J_ENV()]
    let n = j.d[at + J_RELS()]
    for i in irange(0, n) {
        let row = j.d[at + J_REL()] + 2 * i
        test_put(t, env + t.rel.d[row], t.here + 64 + t.rel.d[row + 1])
        t.rows[3 * i] = t.rel.d[row]
        t.rows[3 * i + 1] = max2(j.d[at + J_BYTES()] - t.rel.d[row + 1], 0)
        t.rows[3 * i + 2] = 3
    }
    t.host.args[0] = test_find(t, how)
    t.host.args[1] = handle
    t.host.args[2] = env
    t.host.args[3] = j.d[at + J_ENVS()]
    t.host.args[4] = host_addr_i(t.rows)
    t.host.args[5] = n
    t.host.args[6] = j.d[at + J_X()]
    t.host.args[7] = j.d[at + J_Y()]
    t.host.args[8] = j.d[at + J_Z()]
    return host_call(t.host.args)
}

fn test_judge(mut t: Test, j: Ints, at: int, mut o: Bytes) {
    let bytes = j.d[at + J_BYTES()]
    t.runs += 1
    t.trap.n = 0
    let status = host_c(t.host, "rt_gpu_status", host_addr_i(t.out), 0, 0, 0)
    if status == 1 {
        t.failed += 1
        let row = t.out[0]
        ints_push(t.trap, if row == 0 { 0 - 1 } else { test_get(t, row + 8) & 4294967295 })       // the line is the number
        ints_push(t.trap, t.out[3])
        ints_push(t.trap, t.out[4])
        ints_push(t.trap, t.out[5])
        ints_push(t.trap, t.out[1])
        ints_push(t.trap, t.out[2])
    }
    t.have.n = 0
    bytes_room(t.have, bytes)
    test_copy(t, host_addr(t.have.d), t.here + 64, bytes)
    t.have.n = bytes
    let trap = j.d[at + J_TRAP()]
    mut same = (trap < 0) == (t.trap.n == 0) && status < 2
    mut i = 0
    while same && i < t.trap.n {
        same = t.trap.d[i] == t.traps.d[trap + i]
        i += 1
    }
    let want = j.d[at + J_WANT()]
    i = 0
    while same && i < bytes {
        same = t.have.d[i] == t.want.d[want + i]
        i += 1
    }
    mut hurt = status > 1
    for g in irange(0, 8) { if test_get(t, t.here + 8 * g) != TEST_GUARD() || test_get(t, t.here + 64 + bytes + 8 * g) != TEST_GUARD() { hurt = true } }
    if !same || hurt { test_explain(t, j, at, hurt, o) }
}

// The case is read again to say what is different
fn test_explain(mut t: Test, j: Ints, at: int, hurt: bool, mut o: Bytes) {
    mut path = test_path(t, j, at)
    mut m = ir_new()
    read_ir(m, read_path(path))
    mut c = case_new()
    case_read(c, m, read_path(path))
    mut want = bytes_new(4096)
    put_slice(want, t.want.d, j.d[at + J_WANT()], j.d[at + J_BYTES()])
    mut trap = ints_new(8)
    if j.d[at + J_TRAP()] >= 0 { for q in irange(0, 6) { ints_push(trap, t.traps.d[j.d[at + J_TRAP()] + q]) } }
    mut said = bytes_new(1024)
    // Two NaN with other bits are the same, and a case may allow a tolerance
    if case_compare(said, c, m, want, trap, t.have, t.trap) && !hurt { return }
    if hurt { put_str(said, "  the GPU stopped, or memory next to the buffers was changed") }
    put_str(path, ": ")
    put_slice(path, said.d, 0, said.n)
    test_say(t, o, "different", j.d[at + J_LEVEL()], path, "")
}

// read_file takes a str, and the name is in a buffer
fn read_path(path: Bytes) -> Bytes {
    mut n = 0
    while n < io_argc() {
        let s = io_arg(n)
        if len(s) == path.n {
            mut i = 0
            while i < path.n && s[i] == path.d[i] { i += 1 }
            if i == path.n { return read_file(s) }
        }
        n += 1
    }
    return bytes_new(8)
}
