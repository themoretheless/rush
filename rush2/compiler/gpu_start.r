// What stands around a kernel: `par(gpu) for` asks the launcher first and runs here when it says no. Contract: docs/gpu.md
//
//   gpu_spans(f, g, n, first)                  the lowering, in front of loop n: how long the memory is that the loop reaches
//   gpu_starts(f, m, rows, spans, out)         after the lowering: every loop in rows (Tasks.gpu) that can be a kernel is started; the kernels are data
//                                              of the module afterwards. out: a line for each loop that stays on the processor, with the reason
//
// The loop itself stays: it runs when there is no GPU, or when the launch is not worth it.
//
//        was in front                    Q: environment, rows of a launch, rt_gpu_loop(...)
//             |                            launched /                      \ no
//           loop        becomes          G: rt_gpu_wait()                   H: loop
//             |                                      \                     /
//        what follows                                     J: what follows

fn name_part(b: Bytes, from: int, s: str) -> bool {
    for i in irange(from, b.n - len(s) + 1) {
        mut same = true
        for j in irange(0, len(s)) { if b.d[i + j] != s[j] { same = false ; break } }
        if same { return true }
    }
    return false
}
// dry: nothing is started, only the mistakes are told: they are the same on every device
fn gpu_starts(mut f: Front, mut m: Ir, rows: Ints, mut spans: Ints, mut out: Bytes, dry: bool) {
    // Values that the lowering has replaced since it wrote the rows
    for z in irange(0, spans.n / GS_SPAN()) {
        spans.d[GS_SPAN() * z + 1] = resolve(m, spans.d[GS_SPAN() * z + 1])
        if spans.d[GS_SPAN() * z + 4] == 1 && spans.d[GS_SPAN() * z + 2] > 0 - 2 { spans.d[GS_SPAN() * z + 3] = resolve(m, spans.d[GS_SPAN() * z + 3]) }
    }
    mut o = gpu_out_new()
    o.dry = dry
    for r in irange(0, rows.n / 5) { gpu_idle_regions(m, rows.d[5 * r]) }
    for i in irange(0, rows.n / 5) {
        let n = rows.d[5 * i + 4]
        mut again = 0
        for j in irange(0, i) { if rows.d[5 * j + 4] == n { again += 1 } }
        let from = out.n
        kernel_place(out, f, n)
        put_str(out, ": note: this loop runs on the processor: ")
        if gpu_start(f, m, o, rows, 5 * i, kernel_name(f, m, n, again), spans, out) { out.n = from ; continue }
        // What the language forbids is a mistake of the program; everything else is a limit of ours
        let what = if o.fresh { 713 } else if o.stored { 712 } else if name_part(out, from, "f64 has no arithmetic") { 711 } else if name_part(out, from, "a call through an address") { 712 } else if name_part(out, from, " calls itself; a GPU") { 714 } else { 0 }
        if what == 0 { if dry { out.n = from } else { put(out, 10) } ; continue }
        out.n = from
        let d = err_at(f, what, n)
        if what == 711 {
            say(f, "a kernel does not compute with `f64`")
            why_node(f, d, n)
            say(f, "convert in front of the loop, `let ys = xs.map(|x| f32(x))`, and write numbers of the loop as `f32`, or use `par for`")
        } else if what == 714 {
            say(f, "a round of `par(gpu)` calls a function that calls itself")
            why_node(f, d, n)
            say(f, "a GPU has no stack for that: write the function as a loop with a list of fixed size, `[0; 64]`, for what still waits, or use `par for`")
        } else if what == 713 {
            say(f, "a round of `par(gpu)` takes memory: it makes a list or a text, or adds to one")
            why_node(f, d, n)
            say(f, "use an array of fixed size, `[0.0; 16]`, or a list made in front of the loop where every round has its part, or `par for`")
        } else {
            say(f, "a round of `par(gpu)` reaches a value through an address that lies in memory: a list of lists, a boxed value or `dyn`")
            why_node(f, d, n)
            say(f, "keep all elements in one flat list, and in a second one where each part begins and ends")
        }
    }
    if !dry { gpu_waits(m, o.seen) }
}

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

fn gst_doubles(m: Ir, fun: int) -> bool {
    mut b = m.fun.first[fun]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            let ty = m.ins.ty[v]
            let from = if op == O_FCMP() { m.ins.k[v] >> 8 } else if op >= O_SITOF() && op <= O_FTOUI() { m.ins.k[v] } else { ty }
            if (op >= O_FADD() && op <= O_FCUT() || op == O_FCMP()) && (ty == T_F64() || from == T_F64() || op == O_FCUT()) { return true }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    return false
}

// Whose texts: programs for Linux and Windows take CUDA, all others what the runtime says that stands in this compiler
fn gpu_is_cuda(f: Front) -> bool {
    if (f.va.target & 6) != 0 { return true }
    mut h = host_new()
    return host_named(h, "rt_gpu_maker") != 0 && host_c(h, "rt_gpu_maker", 0, 0, 0, 0) == GPU_CUDA()
}

// false: out says why
fn gpu_start(mut f: Front, mut m: Ir, mut o: GpuOut, rows: Ints, at: int, name: int, spans: Ints, mut out: Bytes) -> bool {
    let n = rows.d[at + 4]
    let fun0 = gpu_out(o, m, rows.d[at], rows.d[at + 1], rows.d[at + 2], rows.d[at + 3], name)
    if fun0 < 0 { put_slice(out, o.msg.d, 0, o.msg.n) ; return false }
    mut e = gpu_whole(o, m, fun0, spans, rows.d[at + 1])
    let fun = if e.bad == 0 { e.f } else { fun0 }
    mut bytes = ints_new(16)
    if e.bad == 0 { gst_check(o, m, rows.d[at], spans, rows.d[at + 1], bytes) }
    if e.bad != 0 || o.bad {
        if o.bad { put_slice(out, o.msg.d, 0, o.msg.n) } else { put_slice(out, e.msg.d, 0, e.msg.n) }
        gst_drop(m, fun)
        return false
    }
    mut ks = gpu_kernels_new()
    gpu_out_table(o, ks, fun)
    ks.always.d[0] = gst_arg(f, n, "gpu")
    let rounds = gst_arg(f, n, "rounds")
    if rounds > 0 { ks.rounds.d[0] = rounds }
    // Metal has no f64, and the language is the same on every GPU
    if gpu_is_cuda(f) { if gst_doubles(m, fun) { put_str(out, "f64 has no arithmetic in a kernel") ; gst_drop(m, fun) ; return false } }
    let k = if gpu_is_cuda(f) { ptx_kernels(ks, m) } else { msl_kernels(ks, m) }
    if k.bad != 0 {
        put_slice(out, k.msg.d, 0, k.msg.n)
        gst_drop(m, fun)
        return false
    }
    if o.dry { return true }
    // The block for the threads: from now on the way goes past the launch
    mut other = 0 - 1
    o.again = false
    for j in irange(0, spans.n / GS_SPAN()) {
        if spans.d[GS_SPAN() * j] == rows.d[at + 1] && spans.d[GS_SPAN() * j + 2] == 0 - 2 {
            other = spans.d[GS_SPAN() * j + 3]
            o.again = spans.d[GS_SPAN() * j + 4] == 1
            let c = spans.d[GS_SPAN() * j + 1]
            m.ins.op[c] = O_CONST()
            m.ins.a[c] = 0 - 1
            m.ins.b[c] = 0 - 1
            m.ins.x[c] = 1
        }
    }
    gst_wrap(o, m, rows.d[at], bytes, gpu_name_with(m, name, "$launch"), n, other)
    return true
}
// The kernel with all its calls in one function, which takes its name; o.how is known then. A structure in the memory of the function around holds the
// addresses of its lists: those are read before the launch and become fields
fn gpu_whole(mut o: GpuOut, mut m: Ir, fun: int, spans: Ints, first: int) -> Gpu {
    mut e = gpu_new()
    gpu_expand(e, m, fun)
    if e.bad != 0 { if e.f >= 0 { gst_drop(m, e.f) } ; return e }
    gpu_tidy(e, m)
    mut turns = 0
    while turns < 20 {
        turns += 1
        gpu_out_fields(o, m, e)
        if o.wish.n == 0 || o.bad { break }
        mut some = false
        for i in irange(0, o.wish.n) { if gst_head(o, m, e, o.wish.d[i], spans, first) { some = true } }
        if !some {
            gk_fail(o, "a round follows an address that lies in memory, as in a list of lists; keep all elements in one list and where each part begins in another")
            o.stored = true
            break
        }
    }
    let name = m.fun.name[fun]
    m.fun_of.d[m.fun.name[e.f]] = 0
    gst_drop(m, fun)
    m.fun.name[e.f] = name
    m.fun_of.d[name] = e.f + 1
    return e
}
// Load v reads from a variable of the function around, at a place that is fixed and that no round writes: a field takes its place
fn gst_head(mut o: GpuOut, mut m: Ir, e: Gpu, v: int, spans: Ints, first: int) -> bool {
    if m.ins.op[v] != O_LOAD() || m.ins.b[v] >= 0 || m.ins.ty[v] != T_I64() { return false }
    mut off = m.ins.x[v]
    mut p = m.ins.a[v]
    while m.ins.op[p] == O_ADD() {
        let c = m.ins.b[p]
        if m.ins.op[c] != O_CONST() { return false }
        off += m.ins.x[c]
        p = m.ins.a[p]
    }
    if m.ins.op[p] != O_LOAD() || m.ins.b[p] >= 0 { return false }
    if m.ins.op[m.ins.a[p]] != O_PARAM() { return false }
    let i = m.ins.x[p] / 8
    if i >= o.src.n || o.at.d[i] >= 0 || (o.how.d[i] & 4) != 0 { return false }
    let u = o.src.d[i]
    mut size = if m.ins.op[u] == O_SLOT() { m.ins.x[u] } else { 0 }
    let j = gst_span(m, spans, first, u, 0 - 1)
    if j >= 0 { if spans.d[j + 4] == 0 { size = max2(size, spans.d[j + 3]) } }
    if off < 0 || off + 8 > size { return false }
    mut to = 0 - 1
    for k in irange(0, o.src.n) { if o.src.d[k] == u && o.at.d[k] == off { to = k } }
    if to < 0 {
        to = ints_push(o.src, u)
        ints_push(o.at, off)
        ints_push(o.how, 0)
    }
    // The parameter stands in the entry; the field is read where the address was read
    m.ins.a[v] = m.ins.a[p]
    m.ins.x[v] = 8 * to
    m.ins.k[v] = M_I64()
    return true
}
// Nobody compiles the function for the processor
fn gst_drop(mut m: Ir, fun: int) {
    m.fun_of.d[m.fun.name[fun]] = 0
    m.fun.first[fun] = 0 - 1
    m.fun.last[fun] = 0 - 1
}

// Can the launch stand in front of the loop? bytes: three numbers for each address: field, bytes, 1 = that is a value
fn gst_check(mut o: GpuOut, m: Ir, fn1: int, spans: Ints, first: int, mut bytes: Ints) {
    for d in irange(0, o.from.n) {
        if gst_inside(o, m, o.from.d[d]) || gst_inside(o, m, o.to.d[d]) { gk_fail(o, "the end of a range is computed inside of the range around it; compute it in front of the loop") }
    }
    for i in irange(0, o.src.n) {
        if gst_inside(o, m, o.src.d[i]) { gk_fail(o, "a value of the loop is computed between its ranges; compute it in front of the loop or in the round") }
        if (o.how.d[i] & 1) == 0 { continue }
        let j = gst_span(m, spans, first, o.src.d[i], o.at.d[i])
        ints_push(bytes, i)
        if j >= 0 {
            ints_push(bytes, spans.d[j + 3])
            ints_push(bytes, spans.d[j + 4])
        } else if o.at.d[i] < 0 && m.ins.op[o.src.d[i]] == O_SLOT() {
            ints_push(bytes, m.ins.x[o.src.d[i]])
            ints_push(bytes, 0)
        } else { gk_fail(o, "it reaches memory whose size is not known in front of it; use the list or run itself in the loop") }
    }
    // Nothing behind the loop asks for a value of the loop, the number of the last round included
    for b in irange(0, m.blk.n) {
        if m.blk.fun[b] != fn1 || o.g.num.d[b] < 0 || o.mark.d[b] == 1 || o.mark.d[b] == 4 { continue }
        // The way to a failed assert is not behind the loop
        if o.mark.d[b] == 3 { if gk_ends(o, m, b) { continue } }
        mut v = m.blk.first[b]
        while v >= 0 {
            for u in irange(0, n_uses(m, v)) { let x = use_at(m, v, u) ; if x >= 0 { if gst_inside(o, m, x) { gk_fail(o, "a value of the loop is used behind it") } } }
            v = m.ins.nx[v]
        }
    }
}
fn gst_inside(o: GpuOut, m: Ir, v: int) -> bool { let b = m.ins.blk[v] ; return b >= 0 && b < o.mark.n && (o.mark.d[b] == 1 || o.mark.d[b] == 4) }

// The row of spans for the address u, or for the one that lies in memory at u + at. -1 = nobody has written it down
fn gst_span(m: Ir, spans: Ints, first: int, u0: int, at0: int) -> int {
    let u = gst_plain(m, u0)
    let at = if at0 < 0 { at0 } else { at0 + gst_more(m, u0) }
    mut j = spans.n - GS_SPAN()
    while j >= 0 {
        if spans.d[j] == first && spans.d[j + 2] > 0 - 2 {
            let v = spans.d[j + 1]
            let off = spans.d[j + 2]
            if at < 0 && off < 0 && gst_plain(m, v) == u && gst_more(m, v) == gst_more(m, u0) { return j }
            if at >= 0 && off >= 0 && gst_plain(m, v) == u && off + gst_more(m, v) == at { return j }
        }
        j -= GS_SPAN()
    }
    // A load of the address that stands in front of the loop
    if at < 0 && gst_more(m, u0) == 0 && m.ins.op[u] == O_LOAD() && m.ins.b[u] < 0 && m.ins.x[u] >= 0 { return gst_span(m, spans, first, m.ins.a[u], m.ins.x[u]) }
    return 0 - 1
}
// v without the constants that were added to it, and their sum
fn gst_plain(m: Ir, v0: int) -> int {
    mut v = v0
    while m.ins.op[v] == O_ADD() {
        if m.ins.op[m.ins.b[v]] != O_CONST() { return v }
        v = m.ins.a[v]
    }
    return v
}
fn gst_more(m: Ir, v0: int) -> int {
    mut v = v0
    mut x = 0
    while m.ins.op[v] == O_ADD() {
        if m.ins.op[m.ins.b[v]] != O_CONST() { return x }
        x += m.ins.x[m.ins.b[v]]
        v = m.ins.a[v]
    }
    return x
}

// ---- the new blocks ------------------------------------------------------------------------------------------------------------------------
fn gst_slot(mut m: Ir, fn1: int, bytes: int, pos: int) -> int {
    let entry = m.fun.first[fn1]
    m.pos = pos
    let v = ins_free(m, O_SLOT(), T_I64(), 0 - 1, 0 - 1, 0 - 1, bytes, 16)
    ins_link_before(m, v, m.blk.last[entry])
    return v
}
fn gst_call(mut m: Ir, ty: int, args: Ints, name: str) -> int {
    let at = m.pool.n
    for i in irange(0, args.n) { ints_push(m.pool, args.d[i]) }
    return emit(m, O_CALLX(), ty, at, args.n, 0 - 1, name_of_str(m.names, name), 0)
}
fn gst_block(mut m: Ir, fn1: int, after: int) -> int {
    let old = m.curfn
    m.curfn = fn1
    let b = blk_new(m)
    m.curfn = old
    blk_place_after(m, b, after)
    return b
}
// Jumps of block b to `was` go to `to` instead
fn gst_target(mut m: Ir, b: int, was: int, to: int) {
    let t = m.blk.last[b]
    let op = m.ins.op[t]
    if op == O_JMP() { if m.ins.b[t] == was { m.ins.b[t] = to } }
    else if op == O_BR() {
        if m.ins.b[t] == was { m.ins.b[t] = to }
        if m.ins.c[t] == was { m.ins.c[t] = to }
    } else if op == O_SWITCH() {
        if m.ins.c[t] == was { m.ins.c[t] = to }
        for i in irange(0, m.ins.x[t]) { if m.pool.d[m.ins.b[t] + 2 * i + 1] == was { m.pool.d[m.ins.b[t] + 2 * i + 1] = to } }
    }
}
fn gst_phis(mut m: Ir, b: int, was: int, to: int) {
    mut v = m.blk.first[b]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        for i in irange(0, m.ins.b[v]) { if m.pool.d[m.ins.a[v] + 2 * i] == was { m.pool.d[m.ins.a[v] + 2 * i] = to } }
        v = m.ins.nx[v]
    }
}

fn gst_wrap(mut o: GpuOut, mut m: Ir, fn1: int, bytes: Ints, record: int, pos: int, other: int) {
    let h = m.ins.blk[o.phi.d[0]]
    mut before = 0 - 1
    for k in irange(0, n_preds(o.g, h)) { let p = pred_at(o.g, h, k) ; if !dominates(o.g, h, p) { before = p } }
    let exit = m.ins.c[m.blk.last[h]]
    let env = gst_slot(m, fn1, max2(8 * o.src.n, 8), pos)
    let table = gst_slot(m, fn1, max2(8 * bytes.n, 8), pos)
    let q = gst_block(m, fn1, before)
    let here = gst_block(m, fn1, q)
    let gone = gst_block(m, fn1, m.blk.pv[exit])
    let join = gst_block(m, fn1, gone)
    gst_target(m, before, h, q)
    if other < 0 { gst_phis(m, h, before, here) }
    gst_target(m, h, exit, join)
    gst_phis(m, exit, h, join)
    m.cur = q
    m.pos = pos
    mut none1 = ints_new(1)
    // What failed has to be this launch
    if o.again { gst_call(m, T_NONE(), none1, "rt_gpu_wait") }
    for r0 in irange(0, bytes.n / 3) {
        let s = gwt_slot(m, o.src.d[bytes.d[3 * r0]])
        if s >= 0 && o.at.d[bytes.d[3 * r0]] < 0 { ints_push(o.seen, s) ; ints_push(o.seen, o.how.d[bytes.d[3 * r0]]) }
    }
    for i in irange(0, o.src.n) {
        let u = o.src.d[i]
        let ty = if o.at.d[i] < 0 { m.ins.ty[u] } else { T_I64() }
        let x = if o.at.d[i] < 0 { u } else { ir_load(m, T_I64(), u, 0 - 1, o.at.d[i], M_I64()) }
        ir_store(m, env, 0 - 1, x, 8 * i, gk_format(ty))
    }
    for r in irange(0, bytes.n / 3) {
        let field = bytes.d[3 * r]
        let how = o.how.d[field]
        ir_store(m, table, 0 - 1, ir_const(m, T_I64(), 8 * field), 24 * r, M_I64())
        ir_store(m, table, 0 - 1, if bytes.d[3 * r + 2] == 1 { bytes.d[3 * r + 1] } else { ir_const(m, T_I64(), bytes.d[3 * r + 1]) }, 24 * r + 8, M_I64())
        ir_store(m, table, 0 - 1, ir_const(m, T_I64(), b2i((how & 2) != 0) + 2 * b2i((how & 4) != 0)), 24 * r + 16, M_I64())
    }
    mut args = ints_new(8)
    ints_push(args, emit(m, O_ADDR(), T_I64(), 0 - 1, 0 - 1, 0 - 1, record, 0))
    ints_push(args, env)
    ints_push(args, ir_const(m, T_I64(), 8 * o.src.n))
    ints_push(args, table)
    ints_push(args, ir_const(m, T_I64(), bytes.n / 3))
    // The innermost range is x
    for a in irange(0, 3) {
        let d = o.from.n - 1 - a
        ints_push(args, if d < 0 { ir_const(m, T_I64(), 1) } else { ir_bin(m, O_SUB(), T_I64(), o.to.d[d], o.from.d[d]) })
    }
    let yes = gst_call(m, T_I64(), args, "rt_gpu_loop")
    let no = ir_const(m, T_I64(), 0)
    let c = emit(m, O_ICMP(), T_I32(), yes, no, 0 - 1, 0, C_NE() + (T_I64() << 8))
    ir_br(m, c, gone, here)
    m.cur = here
    // Without the threads the loop itself
    ir_jmp(m, if other >= 0 { other } else { h })
    m.cur = gone
    args.n = 0
    if o.again {
        // After any failure the processor does it once more and tells it
        ints_push(args, gst_slot(m, fn1, 56, pos))
        m.pos = pos
        let bad = gst_call(m, T_I64(), args, "rt_gpu_status")
        let none = ir_const(m, T_I64(), 0)
        ir_br(m, emit(m, O_ICMP(), T_I32(), bad, none, 0 - 1, 0, C_NE() + (T_I64() << 8)), other, join)
    } else { ir_jmp(m, join) }              // gpu_wait.r writes the waits
    m.cur = join
    ir_jmp(m, exit)
}
