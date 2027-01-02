// In front of a loop with par(gpu): how long the memory is that it reaches. gpu_start.r reads it when the loop has become a kernel.
//
// A row of spans: first block of the loop, value, offset, number of bytes (a value), 1. The address is the value itself when the offset is -1, else it
// lies in memory at value + offset; -2: the condition of gpu_for, behind it the block of the threads. A last field 0 means that the number of bytes stands behind it as a plain number, not as a value.
fn GS_SPAN() -> int { return 5 }

// always and rounds of par(gpu: always, rounds: n)
fn gst_arg(f: Front, n: int, what: str) -> int {
    let list = loop_rec(f.ast, f.ast.d.d[n], L_ARGS())
    if list == 0 { return 0 }
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let x = f.ast.a.d[a]
        if x == 0 || f.ast.b.d[a] == 0 || !name_is(f.nm, f.ast.b.d[a], what) { continue }
        return if f.ast.k.d[x] == N_INT() { f.ast.a.d[x] } else { 1 }
    }
    return 0
}

// The VM executes the processor version after the same kernel validation.
// Each outer iteration has its own budget, shared by all loops inside.
fn gpu_vm_round(mut f: Front, mut g: Low, n: int) {
    if g.dead != 0 { return }
    let kernel = g.s.ext.tasks.kernel
    if kernel == 0 { return }
    if n == kernel {
        let limit = gst_arg(f, n, "rounds")
        rt_call2(g, "rt_vm_kernel", num(g, if limit > 0 { limit } else { 1 << 24 }), num(g, site_at(f, g, K_OTHER(), n)))
    } else { rt_call2(g, "rt_vm_kernel", num(g, 0 - 1), num(g, 0)) }
}

fn gpu_vm_end(mut g: Low) {
    rt_call2(g, "rt_vm_kernel", num(g, 0), num(g, 0))
    g.s.ext.tasks.kernel = 0
}

// A loop with par(gpu). It is written twice when its rounds may run on several threads: once in order, which the kernel is cut out of, and once for the
// threads. In front stands a condition that is 0; gpu_start.r makes it 1 when there is a kernel, and lets its launch go to the threads when it says no
fn gpu_for(mut f: Front, mut g: Low, n: int) {
    let dims = par_dims(f, n)
    if total_fits(f, g, n, dims) { total_for(f, g, n, dims) ; return }
    mut threads = g.s.ext.tasks.inside == 0 && g.s.ext.consts.run == 0 && dims != 0
    if threads { threads = par_fits(f, g, n, dims) }
    if threads { threads = g.s.ext.tasks.floats == 0 || dims <= 1 }
    let vm = (f.va.target & 8) != 0 && g.s.ext.tasks.kernel == 0 && g.s.ext.consts.run == 0
    if !threads && !vm {
        let first = g.m.blk.n
        gpu_look(f, g, n, first)
        for_go(f, g, n)
        if g.s.me.phase == 2 { gpu_note(f, g, n, first) }
        return
    }
    let zero = truth(g, false)
    let c = emit(g.m, O_ADD(), T_I32(), zero, zero, 0 - 1, 0, 0)
    let one = join_open(g, 0)
    let many = join_open(g, 0)
    let end = join_open(g, 0)
    edge_pair(g, c, one, many)
    join_close(g, one)
    let first2 = g.m.blk.n
    gpu_look(f, g, n, first2)
    for_go(f, g, n)
    if g.s.me.phase == 2 { gpu_note(f, g, n, first2) }
    edge_to(g, end, no_val())
    join_close(g, many)
    if g.s.me.phase == 2 { gpu_span_row(g, first2, c, 0 - 2, g.m.cur, 0) }
    if threads { par_go(f, g, n) } else {
        g.s.ext.tasks.kernel = n
        for_go(f, g, n)
        gpu_vm_end(g)
    }
    edge_to(g, end, no_val())
    join_close(g, end)
}
fn gpu_look(mut f: Front, mut g: Low, n: int, first: int) { if g.s.me.phase == 2 { if !gpu_refused(f, g, n) { gpu_spans(f, g, n, first) } } }

fn gpu_spans(mut f: Front, mut g: Low, n: int, first: int) {
    if g.dead == 1 { return }
    while g.s.ext.tasks.spans.n > 0 { if g.s.ext.tasks.spans.d[g.s.ext.tasks.spans.n - GS_SPAN()] < first { break } ; g.s.ext.tasks.spans.n -= GS_SPAN() }
    let w = g.w.n
    outer_vars(f, g, n, OV_WORK())
    let m = g.w.n
    for i in irange(w, m) {
        let p = g.s.vr.pl.d[var_row(f, g, g.w.d[i])]
        if p >= 0 { if (g.l.r.bits.d[g.s.pl.row.d[p]] & LB_CT()) == 0 { gpu_span(f, g, p, first, 0) } }
    }
    g.w.n = w
}
fn gpu_span_row(mut g: Low, first: int, value: int, off: int, bytes: int, is_value: int) {
    if value < 0 { return }
    ints_push(g.s.ext.tasks.spans, first)
    ints_push(g.s.ext.tasks.spans, value)
    ints_push(g.s.ext.tasks.spans, off)
    ints_push(g.s.ext.tasks.spans, bytes)
    ints_push(g.s.ext.tasks.spans, is_value)
}
fn gpu_span(mut f: Front, mut g: Low, p0: int, first: int, depth: int) {
    let p = place_open(g, p0)
    let r = g.s.pl.row.d[p]
    let ty = g.s.pl.ty.d[p]
    let memory = g.s.pl.k.d[p] == PW_MEM() && g.s.pl.b.d[p] < 0
    // The bytes of the variable itself
    if memory && depth == 0 { gpu_span_row(g, first, g.s.pl.a.d[p], 0 - 1, g.s.pl.c.d[p] + g.l.r.size.d[r], 0) }
    let k = ty_kind(f, ty)
    if k == K_RUN() || k == K_MRUN() || of_lang(f, ty, LANG_LIST()) {
        let size = row_of_size(f, g, run_elem(f, ty))
        let at = real(g, place_part(g, p, 0))
        let bytes = real(g, iop(g, O_MUL(), T_I64(), place_part(g, p, 1), num(g, size)))
        gpu_span_row(g, first, at, 0 - 1, bytes, 1)
        if memory { gpu_span_row(g, first, g.s.pl.a.d[p], g.s.pl.c.d[p] + g.l.so.d[place_scalar(g, p, 0)], bytes, 1) }
        return
    }
    if g.l.r.kind.d[r] != LK_STRUCT() || depth > 6 || lay_seal(f, ty) != 0 { return }
    for i in irange(0, g.l.r.nf.d[r]) { if g.l.f.box.d[g.l.r.fs.d[r] + i] == 0 { gpu_span(f, g, part_place(f, g, p, i), first, depth + 1) } }
}


// ---- what a round may not do ---------------------------------------------------------------------------------------------------------------
// Files, output, time, other tasks: a GPU has none of them, so the loop is refused on every machine (spec 6.5)
fn gpu_refused(mut f: Front, mut g: Low, n: int) -> bool {
    let w = g.s.fa.w.n
    ints_push(g.s.fa.w, f.ast.c.d[n])
    mut bad = 0
    while g.s.fa.w.n > w && bad == 0 {
        let x = ints_pop(g.s.fa.w)
        if gpu_effect(f, g, x) != 0 { bad = x } else if f.ast.k.d[x] > N_UNIT() && f.ast.k.d[x] != N_NAME() { kids(f.ast, g.s.fa.w, x) }
    }
    g.s.fa.w.n = w
    if bad == 0 { return false }
    let e = err_at(f, 710, bad)
    say(f, "a round of `par(gpu)` cannot do this: ")
    let k = f.ast.k.d[bad]
    if k == N_SPAWN() || k == N_SCOPE() { say(f, "it starts a task") } else {
        let ef = gpu_effect(f, g, bad)
        say(f, if (ef & (EF_FS_READ() + EF_FS_WRITE())) != 0 { "it uses files" } else if (ef & EF_TERM()) != 0 { "it prints or reads the terminal" } else if (ef & (EF_TIME() + EF_RAND())) != 0 { "it asks the system for the time or for random numbers" }
            else if (ef & EF_GPU()) != 0 { "it uses the GPU itself" } else if (ef & EF_WAITS()) != 0 { "it may wait for another task" } else { "it uses the system" })
    }
    why_node(f, e, n)
    say(f, "the loop begins here; do it in front of the loop and keep the results in a list, or write `par for`")
    return true
}
fn gpu_effect(mut f: Front, mut g: Low, x: int) -> int {
    let k = f.ast.k.d[x]
    if k == N_SPAWN() || k == N_SCOPE() { return EF_WAITS() }
    let rf = f.ast.rf.d[x]
    if rk(rf) != RK_METHOD() && !(rk(rf) == RK_DECL() && k == N_CALL()) { return 0 }
    let d0 = rnum(rf)
    if f.de.kind.d[d0] != D_FN() { return 0 }
    let d = fn_real(f, g, d0, ctl(f, g, f.ast.xt.d[x]))
    if d <= 0 { return 0 }
    return info(f, d, I_EFFECTS()) & ~(EF_SHARED() + EF_ALLOC() + EF_TRAP() + EF_LOOP())
}

// Lower gpu.keep<T>(x): emit rt_gpu_keep(ptr, bytes) for every backing buffer reachable in value `p0`
fn gpu_keep_emit(mut f: Front, mut g: Low, p0: int, depth: int) {
    if g.dead == 1 { return }
    let p = place_open(g, p0)
    let r = g.s.pl.row.d[p]
    let ty = g.s.pl.ty.d[p]
    let k = ty_kind(f, ty)
    if k == K_RUN() || k == K_MRUN() || of_lang(f, ty, LANG_LIST()) || ty == TY_STR() {
        let elem = if ty == TY_STR() { TY_U8() } else { run_elem(f, ty) }
        let size = row_of_size(f, g, elem)
        let at = real(g, place_part(g, p, 0))
        let bytes = real(g, iop(g, O_MUL(), T_I64(), real(g, place_part(g, p, 1)), num(g, size)))
        rt_call2(g, "rt_gpu_keep", at, bytes)
        return
    }
    if g.l.r.kind.d[r] != LK_STRUCT() || depth > 6 || lay_seal(f, ty) != 0 { return }
    for i in irange(0, g.l.r.nf.d[r]) {
        if g.l.f.box.d[g.l.r.fs.d[r] + i] == 0 {
            gpu_keep_emit(f, g, part_place(f, g, p, i), depth + 1)
        }
    }
}
