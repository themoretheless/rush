// rush kernel [FILE] [NAME] [--target metal|cuda|rir] [--all]: what the loops with par(gpu) become. The text is what the compiler of the vendor gets;
// in front of it stand, as comments, the place, the ranges, what the kernel captures and which checks are left.
// Without --all only the text for the usual launch (32-bit numbers, checks decided before it); with it also those for all others.
// rir: the kernel with all calls expanded, for tools and tests

fn KT_METAL() -> int { return 1 }
fn KT_CUDA() -> int { return 2 }
fn KT_RIR() -> int { return 3 }

fn kernel_line(mut o: Bytes, target: int) { put_str(o, if target == KT_RIR() { "; " } else { "// " }) }

// function$line$gpu; the same loop in several copies of a function gets a number
fn kernel_name(mut f: Front, mut m: Ir, n: int, again: int) -> int {
    mut b = bytes_new(64)
    if !put_inside(b, f, f.ast.at.d[n]) { put_str(b, "main") }
    for i in irange(0, b.n) { if !rd_is_word(b.d[i]) { b.d[i] = 95 } }
    put(b, 36)
    put_int(b, line_of(f, place_told(f, f.ast.at.d[n])))
    if again > 0 { put(b, 36) ; put_int(b, again) }
    put_str(b, "$gpu")
    return name_of(m.names, b.d, 0, b.n)
}

fn kernel_place(mut b: Bytes, f: Front, n: int) {
    let at = place_told(f, f.ast.at.d[n])
    put_shown_name(b, f, f.src.names.d[file_of(f, at)], MOST_TEXT())
    put(b, 58) ; put_int(b, line_of(f, at)) ; put(b, 58) ; put_int(b, column_of(f, at))
}

// The number a value outside has, or nothing: it is known when the program runs
fn kernel_number(mut b: Bytes, m: Ir, v: int) {
    if m.ins.op[v] == O_CONST() && m.ins.ty[v] == T_I64() { put_int(b, m.ins.x[v]) } else { put_str(b, "?") }
}

fn kernel_head(mut b: Bytes, f: Front, m: Ir, o: GpuOut, n: int, target: int) {
    kernel_line(b, target)
    kernel_place(b, f, n)
    put_str(b, "  ")
    for d in irange(0, o.from.n) {
        if d > 0 { put_str(b, " x ") }
        kernel_number(b, m, o.from.d[d]) ; put_str(b, "..") ; kernel_number(b, m, o.to.d[d])
    }
    put(b, 10)
    for i in irange(0, o.src.n) {
        let how = o.how.d[i]
        let u = o.src.d[i]
        kernel_line(b, target)
        put_str(b, "  field ") ; put_int(b, 8 * i) ; put_str(b, "  ")
        if (how & 1) == 0 { put_rtype(b, if o.at.d[i] < 0 { m.ins.ty[u] } else { T_I64() }) } else { put_str(b, "address") }
        if (how & 1) != 0 { put_str(b, if (how & 6) == 6 { ", read and written" } else if (how & 4) != 0 { ", written" } else { ", read" }) }
        if (how & 1) != 0 && o.at.d[i] < 0 && m.ins.op[u] == O_SLOT() { put_str(b, ", ") ; put_int(b, m.ins.x[u]) ; put_str(b, " bytes of the frame") }
        put(b, 10)
    }
}

fn kernel_checks(mut b: Bytes, m: Ir, sites: Ints, target: int) {
    mut told = ints_new(16)
    for i in irange(0, sites.n) {
        let s = sites.d[i]
        mut new = s >= 0 && s < m.sites.kind.n
        for j in irange(0, told.n) { if told.d[j] == s { new = false } }
        if !new { continue }
        ints_push(told, s)
        kernel_line(b, target)
        put_str(b, "  check in every round: ")
        trap_place(b, m, m.sites.file.d[s], m.sites.line.d[s], m.sites.col.d[s])
        put(b, 32)
        let from = b.n
        put_name(b, m.names, m.sites.text.d[s])
        for k in irange(from, b.n) { if b.d[k] < 32 { b.d[k] = 32 } }
        put(b, 10)
    }
}

// One kernel; false = b says why not
fn kernel_show(mut b: Bytes, f: Front, mut m: Ir, mut o: GpuOut, fun: int, n: int, target: int, all: bool) -> bool {
    let mark = gpu_mark(m)
    mut e = gpu_new()
    gpu_expand(e, m, fun)
    if e.bad == 0 {
        gpu_tidy(e, m)
        gpu_out_fields(o, m, e)
        kernel_head(b, f, m, o, n, target)
        if target == KT_RIR() { put_fun(b, m, e.f) }
    }
    gpu_cut(m, mark)
    if e.bad != 0 { put_slice(b, e.msg.d, 0, e.msg.n) ; put(b, 10) ; return false }
    if target == KT_RIR() { return true }
    mut addresses = ints_new(16)
    for i in irange(0, o.src.n) { if (o.how.d[i] & 1) != 0 { ints_push(addresses, 8 * i) } }
    mut r = gpu_range_new()
    mut level = 2
    while level >= 0 {
        mut k = gpu_new()
        mut text = bytes_new(4096)
        gpu_prepare(r, k, m, fun, addresses, level, GPU_ROUNDS())
        let some = k.f >= 0
        let last = r.must.n == 0
        if k.bad == 0 && some {
            if target == KT_CUDA() {
                mut p = ptx_new(80)
                if ptx_kernel(p, m, k.f, m.fun.name[fun], max2(8 * o.src.n, 8), 3, text) { kernel_checks(b, m, p.t.site, target) } else {
                    k.bad = 1
                    k.msg.n = 0
                    put_slice(k.msg, m.msg.d, 0, m.msg.n)
                    m.bad = 0
                }
            } else {
                mut x = msl_new()
                msl_head(text)
                msl_text(x, r, k, m, text)
                if k.bad == 0 { kernel_checks(b, m, x.sites, target) }
            }
        }
        gpu_cut(m, mark)
        if k.bad != 0 { put_slice(b, k.msg.d, 0, k.msg.n) ; put(b, 10) ; return false }
        if some {
            if !last { kernel_line(b, target) ; put_str(b, "  this text is taken when the numbers of the launch allow it, otherwise another one (--all)") ; put(b, 10) }
            put_slice(b, text.d, 0, text.n)
            if last || !all { return true }
        }
        level -= 1
    }
    return true
}

// rows: gpu of low_task.r. wanted: the functions whose names contain it, empty = all. Exit status
fn kernels_show(mut b: Bytes, mut f: Front, mut m: Ir, rows: Ints, spans: Ints, wanted: Bytes, target: int, all: bool) -> int {
    mut o = gpu_out_new()
    mut shown_some = 0
    mut bad = 0
    for r in irange(0, rows.n / 5) { gpu_idle_regions(m, rows.d[5 * r]) }
    for i in irange(0, rows.n / 5) {
        let n = rows.d[5 * i + 4]
        mut again = 0
        for j in irange(0, i) { if rows.d[5 * j + 4] == n { again += 1 } }
        let name = kernel_name(f, m, n, again)
        if wanted.n > 0 { if !name_has(m.names, name, wanted) { continue } }
        shown_some += 1
        mut why = bytes_new(4096)
        mut fun = gpu_out(o, m, rows.d[5 * i], rows.d[5 * i + 1], rows.d[5 * i + 2], rows.d[5 * i + 3], name)
        mut good = fun >= 0
        if good {
            mut e = gpu_whole(o, m, fun, spans, rows.d[5 * i + 1])
            fun = e.f
            if e.bad != 0 { good = false ; gk_fail(o, "") ; o.msg.n = 0 ; put_slice(o.msg, e.msg.d, 0, e.msg.n) } else if o.bad { good = false }
        }
        if good { good = kernel_show(why, f, m, o, fun, n, target, all) } else { put_slice(why, o.msg.d, 0, o.msg.n) ; put(why, 10) }
        if good { put_slice(b, why.d, 0, why.n) ; continue }
        bad += 1
        mut t = bytes_new(200)
        kernel_place(t, f, n)
        put_str(t, ": this loop cannot run on the GPU: ")
        put_slice(t, why.d, 0, why.n)
        write_out(2, t)
    }
    if shown_some == 0 {
        mut t2 = bytes_new(100)
        put_str(t2, "error: the program reaches no loop with par(gpu)")
        put(t2, 10)
        write_out(2, t2)
        return 1
    }
    return b2i(bad > 0)
}
