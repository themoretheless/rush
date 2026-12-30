// GPU kernels: what the back ends for Metal and for CUDA have in common. Contract: docs/gpu.md
//
//   mut k = gpu_new()
//   gpu_expand(k, m, fun)      k.f is a copy of the kernel in which every call is expanded
//   gpu_tidy(k, m)             unreachable blocks, useless phis and dead values leave; k.g is its Cfg
//   gpu_spaces(k, m)           which memory an address belongs to: k.kind, k.root, gpu_group
//
// gpu_range.r makes 64-bit arithmetic narrow, gpu_shape.r turns jumps into nested blocks and loops.
//
// The original function is not changed. Every step leaves RIR that verify_ir accepts, so the interpreter can judge
// each of them. The first problem stands in k.msg, its place in the source in k.pos; after it nothing more is done.

struct GpuCopy {
    val: Ints, blk: Ints,               // row of the original to row of the copy
    who: Ints,                          // block of the copy to the call it came from, -1 = the kernel itself
    calls: Ints,                        // pairs: function, call it was called from
    res: Ints,                          // results of expanded calls
    rets: Ints
}

struct Gpu {
    f: int, name: int,                  // the copy, the name of the original
    g: Cfg,
    bad: int, msg: Bytes, pos: int,
    c: GpuCopy,
    mark: Ints, todo: Ints, kid: Ints,  // scratch of one step
    dom: Ints,                          // gpu_dom_order
    kind: Ints, root: Ints, same: Ints  // gpu_spaces
}

// Instructions of a kernel with everything expanded. The vendor's compilers take seconds for more
fn GPU_MAX_INS() -> int { return 100000 }

fn gpu_new() -> Gpu {
    return Gpu {
        f: 0 - 1, name: 0, g: cfg_new(), bad: 0, msg: bytes_new(128), pos: 0,
        c: GpuCopy { val: ints_new(256), blk: ints_new(64), who: ints_new(64), calls: ints_new(16), res: ints_new(16), rets: ints_new(16) },
        mark: ints_new(256), todo: ints_new(256), kid: ints_new(64), dom: ints_new(64), kind: ints_new(256), root: ints_new(256), same: ints_new(256)
    }
}

// Tables with a row for a value or a block, -1 = nothing there
fn gpu_set(mut v: Ints, at: int, x: int) {
    while v.n <= at { ints_push(v, 0 - 1) }
    v.d[at] = x
}
fn gpu_get(v: Ints, at: int) -> int { if at < 0 || at >= v.n { return 0 - 1 } ; return v.d[at] }

// The message begins with the kernel and the line, then says what is wrong and what to do about it
fn gpu_fail(mut k: Gpu, m: Ir, v: int, what: str) {
    if k.bad != 0 { return }
    k.bad = 1
    k.pos = if v >= 0 { m.ins.pos[v] } else { 0 }
    k.msg.n = 0
    put_str(k.msg, "kernel ")
    put_name(k.msg, m.names, k.name)
    if k.pos != 0 {
        put_str(k.msg, ", line ")
        put_int(k.msg, pos_line(k.pos))
    }
    put_str(k.msg, ": ")
    put_str(k.msg, what)
}

fn gpu_fail_name(mut k: Gpu, m: Ir, v: int, what: str, name: int, rest: str) {
    if k.bad != 0 { return }
    gpu_fail(k, m, v, what)
    put_name(k.msg, m.names, name)
    put_str(k.msg, rest)
}

// ---- expansion of calls ------------------------------------------------------------------------------------------------
// Copies the kernel `from` and expands every call in the copy. There are no functions on a GPU that are worth the name:
// both vendors expand calls themselves, and a check can end the round only from the function of the kernel
fn gpu_expand(mut k: Gpu, mut m: Ir, from: int) {
    k.name = m.fun.name[from]
    k.c.calls.n = 0
    k.c.res.n = 0
    if m.fun.first[from] < 0 {
        gpu_fail(k, m, 0 - 1, "the function has no body")
        return
    }
    if m.fun.nparams[from] != 4 || m.fun.nrets[from] != 0 {
        gpu_fail(k, m, 0 - 1, "a kernel has four parameters, x, y, z and the address of the environment, and no result")
        return
    }
    for i in irange(0, 4) { if m.pool.d[m.fun.params[from] + i] != T_I64() { gpu_fail(k, m, 0 - 1, "the parameters of a kernel are i64") } }
    if k.bad != 0 { return }
    mut o = bytes_new(64)
    put_name(o, m.names, k.name)
    put_str(o, "$copy")
    let name = name_of(m.names, o.d, 0, o.n)
    k.f = fun_new(m, name, m.fun.params[from], m.fun.nparams[from], m.fun.rets[from], m.fun.nrets[from], m.fun.attr[from])
    let start = m.ins.n
    gpu_copy(k, m, from, 0 - 1, 0 - 1)
    // Blocks that are made on the way stand at the end of the list, so one walk sees all of them
    mut b = m.fun.first[k.f]
    while b >= 0 && k.bad == 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_CALLP() { gpu_fail(k, m, v, "a call through an address; a GPU cannot do that: call the function by its name or choose with match") }
            if m.ins.n - start > GPU_MAX_INS() { gpu_fail(k, m, v, "too large with all its calls expanded: split the loop") }
            if k.bad != 0 { return }
            let next = m.ins.nx[v]
            if m.ins.op[v] == O_CALL() {
                gpu_expand_call(k, m, b, v)
                v = 0 - 1               // the rest of the block has moved to a new one
            } else {
                v = next
            }
        }
        b = m.blk.nx[b]
    }
    if k.bad != 0 { return }
    gpu_results(k, m)
    gpu_stops(k, m)
    // What stands behind the call of a function that never returns cannot be reached
    cfg_build(k.g, m, k.f)
    gpu_prune(k, m)
}

// Copies the blocks of `from` behind those of k.f and gives the first one. Parameters become the arguments in the pool
// from `args` on; -1 = they stay parameters
fn gpu_copy(mut k: Gpu, mut m: Ir, from: int, who: int, args: int) -> int {
    m.curfn = k.f
    mut b = m.fun.first[from]
    while b >= 0 {
        let nb = blk_new(m)
        blk_place(m, nb)
        m.blk.facts[nb] = m.blk.facts[b]
        gpu_set(k.c.blk, b, nb)
        gpu_set(k.c.who, nb, who)
        b = m.blk.nx[b]
    }
    let first = m.ins.n
    b = m.fun.first[from]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_PARAM() && args >= 0 {
                gpu_set(k.c.val, v, m.pool.d[args + m.ins.x[v]])
            } else if m.ins.op[v] == O_EXTENT() {
                gpu_set(k.c.val, v, 0 - 1)          // tells the vectoriser something, nobody here
            } else {
                let made = gpu_copy_ins(k, m, v, k.c.blk.d[b])
                gpu_set(k.c.val, v, made)
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    // Every value of the original has its copy now, whatever the order of the blocks is
    mut nv = first
    while nv < m.ins.n {
        let n = n_uses(m, nv)
        mut i = 0
        while i < n {
            let u = use_at(m, nv, i)
            if u >= 0 { set_use(m, nv, i, k.c.val.d[u]) }
            i += 1
        }
        nv += 1
    }
    return k.c.blk.d[m.fun.first[from]]
}

fn gpu_copy_list(mut m: Ir, at: int, n: int) -> int {
    let to = m.pool.n
    mut i = 0
    while i < n {
        ints_push(m.pool, m.pool.d[at + i])
        i += 1
    }
    return to
}

// Blocks are renamed at once, operands when all copies exist
fn gpu_copy_ins(mut k: Gpu, mut m: Ir, v: int, nb: int) -> int {
    let op = m.ins.op[v]
    m.pos = m.ins.pos[v]
    let nv = ins_free(m, op, m.ins.ty[v], m.ins.a[v], m.ins.b[v], m.ins.c[v], m.ins.x[v], m.ins.k[v])
    ins_link_last(m, nv, nb)
    if op == O_PHI() {
        let n = m.ins.b[v]
        let at = gpu_copy_list(m, m.ins.a[v], 2 * n)
        m.ins.a[nv] = at
        mut i = 0
        while i < n {
            m.pool.d[at + 2 * i] = k.c.blk.d[m.pool.d[at + 2 * i]]
            i += 1
        }
    } else if op == O_CALL() || op == O_CALLP() || op == O_CALLX() || op == O_RET() {
        let at = gpu_copy_list(m, m.ins.a[v], m.ins.b[v])
        m.ins.a[nv] = at
    } else if op == O_BR() {
        m.ins.b[nv] = k.c.blk.d[m.ins.b[v]]
        m.ins.c[nv] = k.c.blk.d[m.ins.c[v]]
    } else if op == O_JMP() {
        m.ins.b[nv] = k.c.blk.d[m.ins.b[v]]
    } else if op == O_SWITCH() {
        let n = m.ins.x[v]
        let at = gpu_copy_list(m, m.ins.b[v], 2 * n)
        m.ins.b[nv] = at
        m.ins.c[nv] = k.c.blk.d[m.ins.c[v]]
        mut i = 0
        while i < n {
            m.pool.d[at + 2 * i + 1] = k.c.blk.d[m.pool.d[at + 2 * i + 1]]
            i += 1
        }
    }
    return nv
}

// The phis of every block `b` leads to say `to` instead of `b`
fn gpu_edges_move(mut m: Ir, b: int, to: int) {
    let n = n_succ(m, b)
    mut i = 0
    while i < n {
        mut v = m.blk.first[succ_at(m, b, i)]
        while v >= 0 && m.ins.op[v] == O_PHI() {
            mut j = 0
            while j < m.ins.b[v] {
                if m.pool.d[m.ins.a[v] + 2 * j] == b { m.pool.d[m.ins.a[v] + 2 * j] = to }
                j += 1
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// Everything behind v leaves block b for a new block, which takes over the edges
fn gpu_split_after(mut m: Ir, b: int, v: int) -> int {
    let rest = blk_new(m)
    blk_place(m, rest)
    gpu_edges_move(m, b, rest)
    let first = m.ins.nx[v]
    m.blk.first[rest] = first
    m.blk.last[rest] = if first < 0 { 0 - 1 } else { m.blk.last[b] }
    m.blk.last[b] = v
    m.ins.nx[v] = 0 - 1
    if first >= 0 { m.ins.pv[first] = 0 - 1 }
    mut w = first
    while w >= 0 {
        m.ins.blk[w] = rest
        w = m.ins.nx[w]
    }
    return rest
}

fn gpu_expand_call(mut k: Gpu, mut m: Ir, b: int, v: int) {
    let to = fun_find(m, m.ins.x[v])
    if to < 0 {
        gpu_fail_name(k, m, v, "it calls ", m.ins.x[v], ", which is not part of the module of the kernel")
        return
    }
    if m.fun.first[to] < 0 { gpu_fail_name(k, m, v, "it calls ", m.ins.x[v], ", which has no body") }
    let caller = gpu_get(k.c.who, b)
    mut w = caller
    while w >= 0 {
        if k.c.calls.d[2 * w] == to { gpu_fail_name(k, m, v, "", m.ins.x[v], " calls itself; a GPU has no stack for that: write it as a loop") }
        w = k.c.calls.d[2 * w + 1]
    }
    if m.fun.name[to] == k.name { gpu_fail(k, m, v, "it calls itself; a GPU has no stack for that: write it as a loop") }
    if k.bad != 0 { return }
    let who = k.c.calls.n / 2
    ints_push(k.c.calls, to)
    ints_push(k.c.calls, caller)
    m.curfn = k.f
    let rest = gpu_split_after(m, b, v)
    gpu_set(k.c.who, rest, caller)
    let made = m.blk.n
    let entry = gpu_copy(k, m, to, who, m.ins.a[v])
    ins_unlink(m, v)
    m.pos = m.ins.pos[v]
    m.cur = b
    ir_jmp(m, entry)
    gpu_returns(k, m, v, made, rest, to)
}

// Every ret in the blocks from `made` on becomes a jump to `rest`, the results meet there
fn gpu_returns(mut k: Gpu, mut m: Ir, v: int, made: int, rest: int, to: int) {
    k.c.rets.n = 0
    mut b = made
    while b < m.blk.n {
        let t = m.blk.last[b]
        if t >= 0 && m.ins.op[t] == O_RET() {
            ints_push(k.c.rets, t)
            ints_push(k.c.rets, b)
        }
        b += 1
    }
    let row = k.c.res.n
    let results = m.fun.nrets[to]
    let front = m.blk.first[rest]
    mut i = 0
    while i < results {
        let r = gpu_meet(k, m, i, m.pool.d[m.fun.rets[to] + i])
        if m.ins.blk[r] < 0 { ins_link_before(m, r, front) }
        ints_push(k.c.res, r)
        i += 1
    }
    i = 0
    while i < k.c.rets.n {
        ins_remove(m, k.c.rets.d[i])
        m.cur = k.c.rets.d[i + 1]
        ir_jmp(m, rest)
        i += 2
    }
    // The row of the call keeps the place of its results for proj
    m.ins.a[v] = row
    m.ins.b[v] = 0
    if results > 0 && m.ins.ty[v] != T_NONE() { replace_with(m, v, k.c.res.d[row]) }
}

// Result i of all the rets in k.c.rets: the value itself when there is one ret, else a phi that is in no block yet
fn gpu_meet(k: Gpu, mut m: Ir, i: int, ty: int) -> int {
    let n = k.c.rets.n / 2
    if n == 1 { return m.pool.d[m.ins.a[k.c.rets.d[0]] + i] }
    // Without any ret nobody comes here and the value is never seen
    if n == 0 { return ins_free(m, O_UNDEF(), ty, 0 - 1, 0 - 1, 0 - 1, 0, 0) }
    let at = m.pool.n
    mut j = 0
    while j < n {
        ints_push(m.pool, k.c.rets.d[2 * j + 1])
        ints_push(m.pool, m.pool.d[m.ins.a[k.c.rets.d[2 * j]] + i])
        j += 1
    }
    return ins_free(m, O_PHI(), ty, at, n, 0 - 1, 0, 0)
}

// proj of an expanded call becomes the result itself, then every operand is followed to its end
fn gpu_results(mut k: Gpu, mut m: Ir) {
    mut b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let next = m.ins.nx[v]
            if m.ins.op[v] == O_PROJ() && m.ins.op[m.ins.a[v]] == O_CALL() {
                let r = k.c.res.d[m.ins.a[m.ins.a[v]] + m.ins.x[v]]
                ins_unlink(m, v)
                replace_with(m, v, r)
            }
            v = next
        }
        b = m.blk.nx[b]
    }
    gpu_resolve(k, m)
}

fn gpu_resolve(k: Gpu, mut m: Ir) {
    mut b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            resolve_uses(m, v)
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
}

// ---- failing with a text -------------------------------------------------------------------------------------------------------------
// The way from a failing assert to rt_panic puts a text together, which takes memory. A kernel stops there with a check that fails: the message has the
// place, but not the numbers in the text
fn gpu_stops(mut k: Gpu, mut m: Ir) {
    cfg_build(k.g, m, k.f)
    // 1 = the round can end behind this block, 2 = the task can
    ints_fill(k.mark, m.blk.n, 0)
    for way in irange(1, 3) {
        k.todo.n = 0
        for i in irange(0, k.g.order.n) {
            let b = k.g.order.d[i]
            if m.ins.op[m.blk.last[b]] == (if way == 1 { O_RET() } else { O_UNREACH() }) { k.mark.d[b] = bor(k.mark.d[b], way) ; ints_push(k.todo, b) }
        }
        while k.todo.n > 0 {
            let b2 = ints_pop(k.todo)
            for j in irange(0, n_preds(k.g, b2)) {
                let p = pred_at(k.g, b2, j)
                if (k.mark.d[p] & way) == 0 { k.mark.d[p] = bor(k.mark.d[p], way) ; ints_push(k.todo, p) }
            }
        }
    }
    for i2 in irange(0, k.g.order.n) {
        let s = k.g.order.d[i2]
        if k.mark.d[s] != 2 { continue }
        mut first = s == m.fun.first[k.f]
        for j2 in irange(0, n_preds(k.g, s)) { if (k.mark.d[pred_at(k.g, s, j2)] & 1) != 0 { first = true } }
        if !first { continue }
        let site = gpu_stop_site(m, s)
        mut v = m.blk.first[s]
        while v >= 0 {
            let next = m.ins.nx[v]
            ins_remove(m, v)
            v = next
        }
        gpu_stop(m, s, site)
    }
}
// The check that always fails, and the end of the round
fn gpu_stop(mut m: Ir, b: int, site: int) {
    m.cur = b
    m.pos = 0
    let no = emit(m, O_CONST(), T_I32(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
    emit(m, O_CHK(), T_NONE(), no, 0 - 1, 0 - 1, site, 0)
    emit(m, O_RET(), T_NONE(), m.pool.n, 0, 0 - 1, 0, 0)
}
// The place of the first rt_panic that is reached from block s
fn gpu_stop_site(mut m: Ir, s: int) -> int {
    mut seen = ints_new(16)
    ints_push(seen, s)
    mut i = 0
    while i < seen.n && seen.n < 200 {
        let b = seen.d[i]
        i += 1
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_CALLX() && m.ins.c[v] >= 0 { if name_is(m.names, m.ins.x[v], "rt_panic") { return m.ins.c[v] } }
            v = m.ins.nx[v]
        }
        for k in irange(0, n_succ(m, b)) {
            let t = succ_at(m, b, k)
            mut new = true
            for j in irange(0, seen.n) { if seen.d[j] == t { new = false } }
            if new { ints_push(seen, t) }
        }
    }
    return site_new(m, 7, 0, 0, 0, 0)
}

// ---- regions that nobody uses ----------------------------------------------------------------------------------------------------
// The lowering gives a scope with a value that may need memory a region of its own. Most never use it: the record is made empty, asked whether it holds
// something, and closed. The optimiser takes such records away later; a kernel has to lose them before it is cut out, for it has no regions
fn gpu_idle_regions(mut m: Ir, fn1: int) {
    mut busy = ints_new(1024)
    ints_fill(busy, m.ins.n, 0)
    mut b = m.fun.first[fn1]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            for i in irange(0, n_uses(m, v)) {
                let u = use_at(m, v, i)
                if u >= 0 { if m.ins.op[u] == O_SLOT() && !gir_idle(m, v, i) { busy.d[u] = 1 } }
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    let zero = gir_zero(m, fn1)
    b = m.fun.first[fn1]
    while b >= 0 {
        mut w = m.blk.first[b]
        while w >= 0 {
            let next = m.ins.nx[w]
            let op = m.ins.op[w]
            let base = gir_base(m, w)
            if base >= 0 && w < busy.n {
                if m.ins.op[base] == O_SLOT() && busy.d[base] == 0 {
                    if op == O_LOAD() { replace_with(m, w, zero) }
                    ins_remove(m, w)
                }
            }
            w = next
        }
        b = m.blk.nx[b]
    }
    // Uses of the loads
    b = m.fun.first[fn1]
    while b >= 0 {
        mut x = m.blk.first[b]
        while x >= 0 { resolve_uses(m, x) ; x = m.ins.nx[x] }
        b = m.blk.nx[b]
    }
}
// The record that v works on when it is one of the things done with an idle one
fn gir_base(m: Ir, w: int) -> int {
    let op = m.ins.op[w]
    if op == O_CALLX() { return if m.ins.b[w] == 1 { use_at(m, w, 0) } else { 0 - 1 } }
    return if op == O_STORE() || op == O_LOAD() || op == O_MFILL() { m.ins.a[w] } else { 0 - 1 }
}
// Use i of v leaves the record of a region empty
fn gir_idle(m: Ir, v: int, i: int) -> bool {
    let op = m.ins.op[v]
    if op == O_LOAD() { return i == 0 && m.ins.b[v] < 0 && m.ins.ty[v] == T_I64() }
    if op == O_STORE() { return i == 0 && m.ins.b[v] < 0 && (gir_is_zero(m, m.ins.c[v]) || gir_step(m, v)) }
    if op == O_MFILL() { return i == 0 && gir_is_zero(m, m.ins.b[v]) }
    return op == O_CALLX() && m.ins.b[v] == 1 && (name_is(m.names, m.ins.x[v], "rt_region_free") || name_is(m.names, m.ins.x[v], "rt_region_reset"))
}
// Does the store move the free place of a region behind a new block? When no block is taken in the end, nothing looks there
fn gir_step(m: Ir, v: int) -> bool {
    let x = m.ins.c[v]
    if m.ins.x[v] != 0 || x < 0 { return false }
    if m.ins.op[x] != O_ADD() || m.ins.op[m.ins.a[x]] != O_LOAD() { return false }
    return m.ins.a[m.ins.a[x]] == m.ins.a[v] && m.ins.x[m.ins.a[x]] == 0
}
fn gir_is_zero(m: Ir, v: int) -> bool { return v >= 0 && m.ins.op[max2(v, 0)] == O_CONST() && m.ins.x[max2(v, 0)] == 0 }
fn gir_zero(mut m: Ir, fn1: int) -> int {
    let v = ins_free(m, O_CONST(), T_I64(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
    ins_link_before(m, v, m.blk.first[m.fun.first[fn1]])
    return v
}

// ---- blocks of a size that is known ---------------------------------------------------------------------------------------------------
// A large structure copied out of a list lies in a block of a region. When nobody can see the address behind the turn of the loop that took the block, it
// can lie in the frame of the round, one place for all turns. The lowering writes (mem_alloc): the next free bytes if they reach, else rt_region_more, and
// a phi of both
fn gpu_frames(k: Gpu, mut m: Ir) {
    mut found = ints_new(8)
    mut b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if m.ins.op[v] == O_CALLX() && m.ins.b[v] == 3 { if name_is(m.names, m.ins.x[v], "rt_region_more") { ints_push(found, v) } }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    if found.n == 0 { return }
    mut g = cfg_new()
    cfg_build(g, m, k.f)
    mut same = ints_new(1024)
    for i in irange(0, found.n) {
        let c = found.d[i]
        let size = use_at(m, c, 1)
        let j = m.ins.b[m.blk.last[m.ins.blk[c]]]
        if m.ins.op[m.blk.last[m.ins.blk[c]]] != O_JMP() || m.ins.op[size] != O_CONST() || m.ins.op[use_at(m, c, 0)] != O_SLOT() { continue }
        let p = m.blk.first[j]
        if m.ins.op[p] != O_PHI() || m.ins.b[p] != 2 || m.ins.x[size] > 65536 { continue }
        if use_at(m, p, 0) != c && use_at(m, p, 1) != c { continue }
        let other = if use_at(m, p, 0) == c { use_at(m, p, 1) } else { use_at(m, p, 0) }
        if m.ins.op[other] != O_LOAD() || m.ins.a[other] != use_at(m, c, 0) || m.ins.x[other] != 0 { continue }
        if !gpu_stays(m, g, k.f, p, same) { continue }
        let v2 = ins_free(m, O_SLOT(), T_I64(), 0 - 1, 0 - 1, 0 - 1, m.ins.x[size], 16)
        ins_link_before(m, v2, m.blk.first[m.fun.first[k.f]])
        replace_with(m, p, v2)
        ins_remove(m, p)
        ins_remove(m, c)
    }
    b = m.fun.first[k.f]
    while b >= 0 {
        mut x = m.blk.first[b]
        while x >= 0 { resolve_uses(m, x) ; x = m.ins.nx[x] }
        b = m.blk.nx[b]
    }
}
// Is the address p, with everything computed from it, only used to reach the block, and not in the next turn of a loop?
fn gpu_stays(m: Ir, g: Cfg, fn1: int, p: int, mut same: Ints) -> bool {
    ints_fill(same, m.ins.n, 0)
    same.d[p] = 1
    let home = m.ins.blk[p]
    mut more = true
    while more {
        more = false
        mut b = m.fun.first[fn1]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                for i in irange(0, n_uses(m, v)) {
                    let u = use_at(m, v, i)
                    if u < 0 { continue }
                    if same.d[u] == 0 { continue }
                    let op = m.ins.op[v]
                    if op == O_LOAD() || op == O_STORE() { if i != 0 { return false } }
                    else if op == O_MCOPY() { if i > 1 { return false } }
                    else if op == O_MFILL() { if i != 0 { return false } }
                    else if op == O_ICMP() { }
                    else if op == O_ADD() || op == O_SUB() || op == O_PHI() || op == O_SELECT() {
                        if op == O_PHI() && dominates(g, b, home) && b != home {
                            for j in irange(0, n_preds(g, b)) { if dominates(g, b, pred_at(g, b, j)) { return false } }
                        }
                        if same.d[v] == 0 { same.d[v] = 1 ; more = true }
                    } else { return false }
                }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
    return true
}

fn gpu_was_f32(m: Ir, a: int) -> bool { return m.ins.op[a] == O_FEXT() && m.ins.ty[m.ins.a[a]] == T_F32() }
// An f32 that becomes an integer by way of an f64, or is compared as one, gives the same answer directly, and a kernel has no f64
fn gpu_short_ways(mut m: Ir, fn1: int) {
    mut b = m.fun.first[fn1]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let a = m.ins.a[v]
            if (m.ins.op[v] == O_FTOSI() || m.ins.op[v] == O_FTOUI()) && m.ins.k[v] == T_F64() { if gpu_was_f32(m, a) { m.ins.k[v] = T_F32() ; m.ins.a[v] = m.ins.a[a] } }
            if m.ins.op[v] == O_FCUT() && m.ins.op[max2(a, 0)] == O_CONST() {
                // A constant like PI
                let y = m.ins.x[a]
                let ex = (y >> 52) & 2047
                if ex != 0 && ex != 2047 {
                    m.ins.op[v] = O_CONST()
                    m.ins.a[v] = 0 - 1
                    m.ins.k[v] = 0
                    m.ins.x[v] = (b2i(y < 0) << 31) + round_bits((y & 4503599627370495) + 4503599627370496, ex - 1075, 23, 0 - 149, 104)
                }
            }
            if m.ins.op[v] == O_FCMP() && (m.ins.k[v] >> 8) == T_F64() {
                let c = m.ins.b[v]
                if gpu_was_f32(m, a) && gpu_was_f32(m, c) {
                    m.ins.a[v] = m.ins.a[a]
                    m.ins.b[v] = m.ins.a[c]
                    m.ins.k[v] = (m.ins.k[v] & 255) + (T_F32() << 8)
                } else if gpu_was_f32(m, a) && m.ins.op[c] == O_CONST() {
                    // Limits of a conversion to an integer: powers of two
                    let x = m.ins.x[c]
                    let e = ((x >> 52) & 2047) - 1023
                    if (x & 536870911) == 0 && e > 0 - 127 && e < 128 {
                        m.pos = 0
                        let d = ins_free(m, O_CONST(), T_F32(), 0 - 1, 0 - 1, 0 - 1, (b2i(x < 0) << 31) + ((e + 127) << 23) + ((x >> 29) & 8388607), 0)
                        ins_link_before(m, d, v)
                        m.ins.a[v] = m.ins.a[a]
                        m.ins.b[v] = d
                        m.ins.k[v] = (m.ins.k[v] & 255) + (T_F32() << 8)
                    }
                }
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
}

// ---- tidying ---------------------------------------------------------------------------------------------------------------
fn gpu_tidy(mut k: Gpu, mut m: Ir) {
    if k.bad != 0 { return }
    gpu_frames(k, m)
    gpu_idle_regions(m, k.f)
    gpu_short_ways(m, k.f)
    gpu_known_branches(k, m)
    cfg_build(k.g, m, k.f)
    gpu_prune(k, m)
    while gpu_useless_phis(k, m) { gpu_resolve(k, m) }
    gpu_dead(k, m)
}

// The phis of block `to` lose one pair for the edge from block `from`
fn gpu_edge_drop(mut m: Ir, from: int, to: int) {
    mut v = m.blk.first[to]
    while v >= 0 && m.ins.op[v] == O_PHI() {
        let at = m.ins.a[v]
        let n = m.ins.b[v]
        mut i = 0
        while i < n && m.pool.d[at + 2 * i] != from { i += 1 }
        if i < n {
            m.pool.d[at + 2 * i] = m.pool.d[at + 2 * n - 2]
            m.pool.d[at + 2 * i + 1] = m.pool.d[at + 2 * n - 1]
            m.ins.b[v] = n - 1
        }
        v = m.ins.nx[v]
    }
}

fn gpu_one_number(m: Ir, a: int, b: int) -> bool {
    if a < 0 || b < 0 { return false }
    return a == b || m.ins.op[a] == O_CONST() && m.ins.op[b] == O_CONST() && m.ins.x[a] == m.ins.x[b] && m.ins.ty[a] == m.ins.ty[b]
}

// Branches on constants, which the arguments of an expanded call bring, and those with one target
fn gpu_known_branches(k: Gpu, mut m: Ir) {
    mut b = m.fun.first[k.f]
    while b >= 0 {
        let t = m.blk.last[b]
        if t >= 0 && m.ins.op[t] == O_BR() {
            let c = m.ins.a[t]
            let yes = m.ins.b[t]
            let no = m.ins.c[t]
            // A number compared with itself: what is left of a region that nobody uses
            let twin = m.ins.op[c] == O_ICMP() && gpu_one_number(m, m.ins.a[c], m.ins.b[c])
            if m.ins.op[c] == O_CONST() || yes == no || twin {
                let cond = m.ins.k[c] & 255
                let never = if twin { cond == C_NE() || cond == C_LT() || cond == C_GT() || cond == C_ULT() || cond == C_UGT() } else { m.ins.op[c] == O_CONST() && m.ins.x[c] == 0 }
                let taken = if never { no } else { yes }
                gpu_edge_drop(m, b, if taken == yes { no } else { yes })
                m.pos = m.ins.pos[t]
                ins_remove(m, t)
                m.cur = b
                ir_jmp(m, taken)
            }
        }
        b = m.blk.nx[b]
    }
}

fn gpu_prune(k: Gpu, mut m: Ir) {
    mut b = m.fun.first[k.f]
    while b >= 0 {
        let next = m.blk.nx[b]
        if k.g.num.d[b] < 0 {
            blk_unlink(m, b)
        } else {
            mut v = m.blk.first[b]
            while v >= 0 && m.ins.op[v] == O_PHI() {
                let at = m.ins.a[v]
                mut n = 0
                mut i = 0
                while i < m.ins.b[v] {
                    if k.g.num.d[m.pool.d[at + 2 * i]] >= 0 {
                        m.pool.d[at + 2 * n] = m.pool.d[at + 2 * i]
                        m.pool.d[at + 2 * n + 1] = m.pool.d[at + 2 * i + 1]
                        n += 1
                    }
                    i += 1
                }
                m.ins.b[v] = n
                v = m.ins.nx[v]
            }
        }
        b = next
    }
}

// The only value a phi can have, -1 when there are several
fn gpu_only_value(mut m: Ir, v: int) -> int {
    mut one = 0 - 1
    mut i = 0
    while i < m.ins.b[v] {
        let u = resolve(m, use_at(m, v, i))
        if u != v && u != one {
            if one >= 0 { return 0 - 1 }
            one = u
        }
        i += 1
    }
    return one
}

fn gpu_useless_phis(k: Gpu, mut m: Ir) -> bool {
    mut again = false
    mut i = 0
    while i < k.g.order.n {
        mut v = m.blk.first[k.g.order.d[i]]
        while v >= 0 && m.ins.op[v] == O_PHI() {
            let next = m.ins.nx[v]
            let one = gpu_only_value(m, v)
            if one >= 0 {
                ins_unlink(m, v)
                replace_with(m, v, one)
                again = true
            }
            v = next
        }
        i += 1
    }
    return again
}

// Workgroup shared-memory / barrier runtime intrinsics (lowered directly by MSL & PTX backends; CPU fallback in runtime)
// 1=local_id, 2=group_id, 3=group_size, 4=barrier, 5=load_f32, 6=store_f32, 7=load_i32, 8=store_i32, 0=none
fn gpu_is_wg(m: Ir, v: int) -> int {
    if m.ins.op[v] != O_CALLX() { return 0 }
    let name = m.ins.x[v]
    if name_is(m.names, name, "rt_gpu_wg_local_id") { return 1 }
    if name_is(m.names, name, "rt_gpu_wg_group_id") { return 2 }
    if name_is(m.names, name, "rt_gpu_wg_group_size") { return 3 }
    if name_is(m.names, name, "rt_gpu_wg_barrier") { return 4 }
    if name_is(m.names, name, "rt_gpu_wg_load_f32") { return 5 }
    if name_is(m.names, name, "rt_gpu_wg_store_f32") { return 6 }
    if name_is(m.names, name, "rt_gpu_wg_load_i32") { return 7 }
    if name_is(m.names, name, "rt_gpu_wg_store_i32") { return 8 }
    return 0
}

// Does an instruction matter although nobody reads its result?
fn gpu_keeps(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    if op == O_CALLX() {
        let wg = gpu_is_wg(m, v)
        if wg >= 4 { return true }
        return (m.ins.k[v] & A_PURE()) == 0
    }
    if op == O_PARAM() { return false }
    return (m.ops.flags[op] & OF_KEEP()) != 0
}

fn gpu_dead(mut k: Gpu, mut m: Ir) {
    ints_fill(k.mark, m.ins.n, 0)
    k.todo.n = 0
    mut b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            if gpu_keeps(m, v) {
                k.mark.d[v] = 1
                ints_push(k.todo, v)
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    while k.todo.n > 0 {
        let v = ints_pop(k.todo)
        let n = n_uses(m, v)
        mut i = 0
        while i < n {
            let u = use_at(m, v, i)
            if u >= 0 {
                if k.mark.d[u] == 0 {
                    k.mark.d[u] = 1
                    ints_push(k.todo, u)
                }
            }
            i += 1
        }
    }
    b = m.fun.first[k.f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let next = m.ins.nx[v]
            if k.mark.d[v] == 0 { ins_remove(m, v) }
            v = next
        }
        b = m.blk.nx[b]
    }
}

// Positions of the blocks, depth first in the tree of dominators: everything a block dominates follows it at once. All
// edges that do not lead back come from blocks in front, because the children of a block keep the order of k.g
fn gpu_dom_order(mut k: Gpu) {
    let n = k.g.order.n
    ints_fill(k.mark, n, 0 - 1)         // last child
    ints_fill(k.kid, n, 0 - 1)          // the child in front of this one
    k.dom.n = 0
    k.todo.n = 0
    mut i = 1
    while i < n {
        let d = k.g.idom.d[i]
        k.kid.d[i] = k.mark.d[d]
        k.mark.d[d] = i
        i += 1
    }
    if n > 0 { ints_push(k.todo, 0) }
    while k.todo.n > 0 {
        let p = ints_pop(k.todo)
        ints_push(k.dom, p)
        mut c = k.mark.d[p]
        while c >= 0 {
            ints_push(k.todo, c)
            c = k.kid.d[c]
        }
    }
}

// ---- which memory an address belongs to ----------------------------------------------------------------------------------------
fn GS_PLAIN() -> int { return 0 }       // a number, or an address the launcher has translated for the device
fn GS_ENV() -> int { return 1 }         // inside the environment
fn GS_SLOT() -> int { return 2 }        // memory of the thread
fn GS_DATA() -> int { return 3 }        // read only data of the module
fn GS_MIX() -> int { return 4 }         // one of them, nobody knows which before the kernel runs

// k.kind.d[v] for every i64 value, and where it comes from: k.root.d[v] is the param, the slot or the addr. Several data
// give the root -1. Slots whose addresses can meet in one value belong to one group: gpu_group(k, slot)
fn gpu_spaces(mut k: Gpu, m: Ir) {
    ints_fill(k.kind, m.ins.n, 0 - 1)
    ints_fill(k.root, m.ins.n, 0 - 1)
    ints_fill(k.same, m.ins.n, 0 - 1)
    // An address can come back over the edge of a loop, so it goes round until nothing changes
    mut again = k.bad == 0
    while again {
        again = false
        mut i = 0
        while i < k.g.order.n {
            mut v = m.blk.first[k.g.order.d[i]]
            while v >= 0 {
                if m.ins.ty[v] == T_I64() {
                    if gpu_space_of(k, m, v) { again = true }
                } else if m.ins.op[v] == O_ICMP() {
                    gpu_compared(k, m, v)
                }
                v = m.ins.nx[v]
            }
            i += 1
        }
    }
    mut v2 = 0
    while v2 < k.kind.n {
        if k.kind.d[v2] < 0 { k.kind.d[v2] = GS_PLAIN() }
        v2 += 1
    }
}

fn gpu_group(k: Gpu, slot: int) -> int {
    mut s = slot
    while k.same.d[s] >= 0 { s = k.same.d[s] }
    return s
}

fn gpu_one_group(mut k: Gpu, a: int, b: int) {
    let x = gpu_group(k, a)
    let y = gpu_group(k, b)
    if x != y { k.same.d[max2(x, y)] = min2(x, y) }
}

// Comparing the addresses of two slots needs numbers that can be compared
fn gpu_compared(mut k: Gpu, m: Ir, v: int) {
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if k.kind.d[a] == GS_SLOT() && k.kind.d[b] == GS_SLOT() { gpu_one_group(k, k.root.d[a], k.root.d[b]) }
}

// The value gets what operand u brings; true when that is news
fn gpu_space_join(mut k: Gpu, v: int, u: int) -> bool {
    let q = k.kind.d[u]
    if q < 0 || k.kind.d[v] == GS_MIX() { return false }
    if k.kind.d[v] < 0 {
        k.kind.d[v] = q
        k.root.d[v] = k.root.d[u]
        return true
    }
    if k.kind.d[v] != q {
        k.kind.d[v] = GS_MIX()
        return true
    }
    if q == GS_SLOT() { gpu_one_group(k, k.root.d[v], k.root.d[u]) }
    if q == GS_DATA() && k.root.d[v] >= 0 && k.root.d[v] != k.root.d[u] {
        k.root.d[v] = 0 - 1
        return true
    }
    return false
}

fn gpu_space_is(mut k: Gpu, v: int, kind: int, root: int) -> bool {
    if k.kind.d[v] >= 0 { return false }
    k.kind.d[v] = kind
    k.root.d[v] = root
    return true
}

fn gpu_space_of(mut k: Gpu, m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    let a = m.ins.a[v]
    let b = m.ins.b[v]
    if op == O_PARAM() && m.ins.x[v] == 3 { return gpu_space_is(k, v, GS_ENV(), v) }
    if op == O_SLOT() { return gpu_space_is(k, v, GS_SLOT(), v) }
    if op == O_ADDR() { return gpu_space_is(k, v, GS_DATA(), v) }
    // Zero is the address of nothing in every memory
    if op == O_UNDEF() || (op == O_CONST() && m.ins.x[v] == 0) { return false }
    if op == O_PHI() || op == O_SELECT() {
        mut news = false
        mut i = b2i(op == O_SELECT())
        while i < n_uses(m, v) {
            if gpu_space_join(k, v, use_at(m, v, i)) { news = true }
            i += 1
        }
        return news
    }
    if op == O_ADD() || op == O_SUB() || op == O_AND() || op == O_OR() {
        let left = k.kind.d[a] > 0
        let right = k.kind.d[b] > 0
        if left && !right { return gpu_space_join(k, v, a) }
        if right && !left && op != O_SUB() { return gpu_space_join(k, v, b) }
        // A phi that waits for the edge of its loop
        if k.kind.d[a] < 0 || k.kind.d[b] < 0 { return false }
    }
    return gpu_space_is(k, v, GS_PLAIN(), 0 - 1)
}
