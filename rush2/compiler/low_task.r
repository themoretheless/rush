// attempt, spawn, scope, Task.join: bodies that run as tasks of their own. Language: spec 4.1, 5.3; runtime: docs/runtime.md 2 and 3.
//
// attempt runs on the thread that is there and sees the variables around it through their addresses. A task of spawn may run at any time, so it gets
// a record of its own in the region of the task. This holds snapshots, with read-only slice data shared only while the caller waits (task_reads). Its result stays there until the
// join copies it out. Cells (Mutex, Atomic, Channel) are not copied, they live as long as the task that made them, and that one waits: a function
// that starts tasks has a scope of the runtime, which ends on every way out like a variable of its body (a number below 0 in g.s.ends).

// own: of the loop that is looked at, pairs (variable whose elements its rounds write, which index is that of the round); more: fields for further
// ranges in the record that is made; inside: this function is a piece of a parallel loop
// starts: by declaration, 1 = no task is started in its body, 2 = there is one
// sums, floats: totals of that loop, and those of floats; round, unit, vals, how: in a piece, its loop, the addresses where the totals of integers and of
// floats go, PM_*
// wide: par_totals takes min max & | ^ too; thread: 1 = the text is that of one thread of the GPU (low_total.r); base: accumulators around its loop
// gpu: loops with par(gpu) for gpu_out.r, five numbers for each: row of the function, its blocks from .. to, number of ranges, node
// spans: how long the memory is that they reach, gpu_start.r
struct Tasks { on: Ints, own: Ints, more: int, inside: int, starts: Ints, sums: int, round: int, unit: int, gpu: Ints, spans: Ints, floats: int, vals: int, how: int, wide: int, thread: int, base: int, kernel: int }
fn tasks_new() -> Tasks { return Tasks { on: ints_new(8), own: ints_new(8), more: 0, inside: 0, starts: ints_new(256), sums: 0, round: 0, unit: 0, gpu: ints_new(8), spans: ints_new(8), floats: 0, vals: 0, how: 0, wide: 0, thread: 0, base: 0, kernel: 0 } }
fn tasks_begin(mut g: Low) { g.s.ext.tasks.on.n = 0 ; g.s.ext.tasks.inside = 0 ; g.s.ext.tasks.round = 0 ; g.s.ext.tasks.thread = 0 ; g.s.ext.tasks.base = 0 ; g.s.ext.tasks.kernel = 0 }       // a new function

fn static_place(mut f: Front, mut g: Low, d: int, n: int) -> int {
    let v = static_value(f, g, d, n)
    let sr = kv_static(f, g, d)
    let ty = f.va.ty.d[sr]
    return place_val(g, v, row(f, g, ty), ty)
}


// ---- attempt ------------------------------------------------------------------------------------------------------------------------------
fn TASK_SIZE() -> int { return 1008 }
fn TASK_TRAP_AT() -> int { return 80 }

// attempt { B }: B is a function with the result T ! Error that the runtime calls as a task on this thread. It sees the variables around it
// through their addresses, for they live until it has ended. What it makes lies in the region of that task; its result is copied out before the
// region goes. A failure becomes the error
fn go_attempt(mut f: Front, mut g: Low, n: int, d: int) {
    if g.dead == 1 { return }
    let ty = ty_of(f, g, n)
    let block = f.ast.a.d[n]
    let e = env_new(f, g, block, ENV_LEND() + ENV_OUT())
    let x = body_inst(f, g, block, e, ty_make(f.ty, K_FN(), 0, ty))
    let base = slot_new(g, max2(env_size(f, g, e), 8), 16)
    let out = slot_new(g, max2(row_of_size(f, g, ty), 8), 16)
    let task = task_record(g)
    env_fill(f, g, e, base, 0 - 1, n)
    place_put(g, env_word(f, g, e, base), val1(g, out))
    let res = if traced(f, g, ty) { mem_temp(f, g, ty, n) } else { 0 - 1 }
    let point = env_trace(f, g, e, x, res, if res < 0 { 0 } else { mem_bits(f, g, ty) }, n) + g.s.ext.env.vn.d[e]
    let status = task_call(g, "rt_run", T_I32(), task, inst_addr(g, x), base)
    let good = join_open(g, 0)
    let bad = join_open(g, 0)
    let all = if d == 0 { join_open(g, 0) } else { 0 - 1 }
    edge_pair(g, icmp(g, C_EQ(), T_I32(), status, kst(g, T_I32(), 0)), good, bad)
    join_close(g, bad)
    let to = lib_fn(f, g, LF_TRAPPED())
    if g.dead == 0 && to != 0 {
        let c = cl_open(f, g, to, 0, n)
        cl_val(f, g, c, 0, val1(g, iop(g, O_ADD(), T_I64(), task, num(g, TASK_TRAP_AT()))), 0, n)
        let ety = cl_result(f, g, c)
        let v = cl_go(f, g, c, 0 - 1)
        if d == 0 { edge_to(g, all, no_val()) } else { leave(f, g, d, variant_value(f, g, ty, RES_ERR(), variant_of(f, g, ty, RES_ERR(), v, ety, n)), ty, n) }
    }
    g.dead = 1
    join_close(g, good)
    if g.dead == 0 {
        let w = task_result(f, g, out, task, ty, res, point, n)
        if d == 0 { edge_to(g, all, no_val()) } else { leave(f, g, d, w, ty, n) }
    }
    g.dead = 1
    if d == 0 { join_close(g, all) }
}

// The record of a task in the frame, with an empty region
fn task_record(mut g: Low) -> int {
    let task = slot_new(g, TASK_SIZE(), 16)
    emit(g.m, O_MFILL(), T_NONE(), task, num(g, 0), num(g, REGION_SIZE()), 0, 0)
    return task
}
fn task_call(mut g: Low, routine: str, ty: int, x: int, y: int, z: int) -> int {
    let at = ints_push(g.m.pool, real(g, x))
    ints_push(g.m.pool, real(g, y))
    ints_push(g.m.pool, real(g, z))
    return emit(g.m, O_CALLX(), ty, at, 3, 0 - 1, name_of_str(g.m.names, routine), 0)
}

// The value of type ty that a task has left at the address `out` moves here, then the region of the task goes. res, point: variable of the
// trace for the value and its answer
fn task_result(mut f: Front, mut g: Low, out: int, task: int, ty: int, res: int, point: int, n: int) -> int {
    let use = res >= 0 && mem_answers(g)
    let reg = if res < 0 { 0 - 1 } else { region_part(g, if use { mt_region_d(g.t, point) } else { MR_TASK() }) }
    let v = task_value(f, g, out, ty, res, reg, n)
    let keeps = res >= 0 && (mem_bits(f, g, ty) & MV_RES()) != 0
    // Mutex, Atomic and what is made of them stand behind an address in the region of the task: there it lives on
    region_two(g, if keeps { "rt_region_join" } else { "rt_region_free" }, if keeps { region_task(g) } else { task }, if keeps { task } else { 0 - 1 })
    if res < 0 { return v }
    hold_set(g, v, res, 0, 0)
    if use {
        let how = mt_how(g.t, point)
        if how != MH_BITS() { return copy_value(f, g, v, ty, how, region_part(g, mt_region(g.t, point)), n) }
    }
    return v
}
fn region_two(mut g: Low, routine: str, a: int, b: int) {
    let at = ints_push(g.m.pool, real(g, a))
    if b >= 0 { ints_push(g.m.pool, real(g, b)) }
    emit(g.m, O_CALLX(), T_NONE(), at, 1 + b2i(b >= 0), 0 - 1, name_of_str(g.m.names, routine), 0)
}

// Something the language has and the lowering does not know yet
fn later(mut f: Front, mut g: Low, what: str, n: int) {
    if g.dead == 1 { return }
    g.dead = 1
    if g.s.bad == 1 { return }
    let m = low_err(f, g, 901, n)
    say(f, "`")
    say(f, what)
    say(f, "` cannot be compiled yet")
}

// ---- scopes ---------------------------------------------------------------------------------------------------------------------------------
fn TASK_FN_AT() -> int { return 56 }
fn TASK_ENV_AT() -> int { return 64 }
fn SCOPE_SIZE() -> int { return 48 }

// Tasks that are started from now on have ended when control passes the present level of g.s.ends
fn tasks_open(mut g: Low, deadline: int) {
    if g.dead == 1 { return }
    let at = slot_new(g, SCOPE_SIZE(), 16)
    rt_call2(g, "rt_scope_begin", at, deadline)
    ints_push(g.s.ends, 0 - 1 - at)
}
// Also the end of a bound of low_uses.r
fn tasks_shut(mut g: Low, mark: int) {
    let at = 0 - 1 - mark
    if at >= ENDS_USES() { rt_call1(g, "rt_uses_end", at - ENDS_USES()) } else { rt_call1(g, "rt_scope_end", at) }
}

// Does a value of this type hold a task? The function that gives it, like http.start, does not wait for its tasks: they end with their holder,
// at the latest with the function that called it (5.3)
fn holds_task(mut f: Front, mut g: Low, t0: int) -> bool {
    if (mem_bits(f, g, ty_head(f.ty, t0)) & MV_RES()) == 0 { return false }
    g.s.me.stamp += 1
    let w = g.s.me.w.n
    ints_push(g.s.me.w, t0)
    mut found = false
    while g.s.me.w.n > w && !found {
        let ty = ty_head(f.ty, ints_pop(g.s.me.w))
        if ty <= TY_LAST_FIXED() { continue }
        upto(g.s.me.seen, ty + 1)
        if g.s.me.seen.d[ty] == g.s.me.stamp { continue }
        g.s.me.seen.d[ty] = g.s.me.stamp
        let k = f.ty.kind.d[ty]
        if of_lang(f, ty, LANG_TASK()) { found = true }
        else if k == K_ARR() { ints_push(g.s.me.w, f.ty.a.d[ty]) }
        else if of_lang(f, ty, LANG_LIST()) { ints_push(g.s.me.w, ty_arg(f, ty, 0)) }
        else if (k == K_TUPLE() || k == K_NOM()) && lay_seal(f, ty) == 0 { push_inner(f, g.s.me.w, ty) }
    }
    g.s.me.w.n = w
    return found
}

// Does the body of declaration d start a task that belongs to it? Those of attempt and scope have a frame of their own
fn starts_tasks(mut f: Front, mut g: Low, d: int, body: int) -> bool {
    upto(g.s.ext.tasks.starts, d + 1)
    if d != 0 && g.s.ext.tasks.starts.d[d] != 0 { return g.s.ext.tasks.starts.d[d] == 2 }
    let w = g.s.fa.w.n
    if body != 0 { ints_push(g.s.fa.w, body) }
    mut found = false
    while g.s.fa.w.n > w && !found {
        let x = ints_pop(g.s.fa.w)
        let k = f.ast.k.d[x]
        if k == N_SPAWN() { found = true }
        else if k > N_UNIT() && k != N_NAME() && k != N_ATTEMPT() && k != N_SCOPE() { kids(f.ast, g.s.fa.w, x) }
    }
    g.s.fa.w.n = w
    if d != 0 { g.s.ext.tasks.starts.d[d] = if found { 2 } else { 1 } }
    return found
}

// scope { B }, scope(timeout: t) { B }
fn go_scope(mut f: Front, mut g: Low, n: int, d: int) {
    if g.dead == 1 { return }
    let list = f.ast.b.d[n]
    mut end = num(g, MAX64())
    if list != 0 { if list_len(f.ast, list) > 0 {
        // From now on, but not beyond the end of time
        let t = real(g, part(g, ex(f, g, f.ast.a.d[list_at(f.ast, list, 0)]), 0))
        if g.dead == 1 { return }
        let now = emit(g.m, O_CALLX(), T_I64(), g.m.pool.n, 0, 0 - 1, name_of_str(g.m.names, "rt_now"), 0)
        end = choose(g, icmp(g, C_GT(), T_I64(), t, iop(g, O_SUB(), T_I64(), num(g, MAX64()), now)), num(g, MAX64()), iop(g, O_ADD(), T_I64(), now, t))
    } }
    let level = g.s.ends.n
    tasks_open(g, end)
    go(f, g, f.ast.a.d[n], if d == 0 { 0 } else { dest_new(g, DK_EXIT(), level, 0, d) })
    if g.dead == 0 { ends_run(f, g, level, n) }
    g.s.ends.n = level
}

// Read-only numeric slice parameters outlive the function's task scope.
// Require a real parameter of this activation, not an inlined argument,
// a closure capture, or a local that can disappear at a loop boundary.
// A function returning a task does not wait on every return.
fn task_reads(mut f: Front, mut g: Low, v: int, r: int, p: int, ty: int) -> bool {
    let a = g.s.act
    let x = g.s.ist.now
    if a < 0 || g.s.ac.depth.d[a] != 0 || g.s.ist.kind.d[x] != IK_FN() { return false }
    let d = g.s.ist.d.d[x]
    let i = r - g.s.ac.base.d[a]
    if i < 0 || i >= info(f, d, I_NPAR()) || v != info(f, d, I_LOCALS()) + i { return false }
    if f.lo.kind.d[v] != LK_PARAM() || param_mut(f, d, i) || (g.s.pl.way.d[p] & WAY_RO()) == 0 { return false }
    let elem = ty_head(f.ty, f.ty.a.d[ty])
    if elem < TY_I8() || elem > TY_F64() || holds_task(f, g, g.s.ac.rty.d[a]) { return false }
    if !starts_tasks(f, g, d, dec(f.ast, f.de.node.d[d], R_BODY())) { return false }

    // Only individual elements and lengths leave the slice, including
    // inside nested bodies. A slice, pointer or alias must keep its copy.
    let start = g.s.fa.w.n
    decl_kids(f, g.s.fa.w, d)
    mut ok = true
    while g.s.fa.w.n > start && ok {
        let n = ints_pop(g.s.fa.w)
        let k = f.ast.k.d[n]
        let rf = f.ast.rf.d[n]
        if k == N_NAME() {
            if rk(rf) == RK_LOCAL() && rnum(rf) == v { ok = false }
        } else if k == N_CLOSURE() {
            // A closure could capture the descriptor and leave the scope.
            ok = false
        } else if k == N_INDEX() && rf == 0 && task_name(f, f.ast.a.d[n], v) {
            let args = f.ast.b.d[n]
            if list_len(f.ast, args) != 1 || index_part(f, n) || ty_head(f.ty, f.ast.ty.d[n]) != elem { ok = false }
            else { kid_list(f.ast, g.s.fa.w, args) }
        } else if k == N_CALL() && rk(rf) == RK_METHOD() && builtin_no(f, rnum(rf)) == B_LEN() && task_name(f, f.ast.a.d[callee(f, n)], v) {
            if list_len(f.ast, f.ast.b.d[n]) != 0 { ok = false }
        } else { kids(f.ast, g.s.fa.w, n) }
    }
    g.s.fa.w.n = start
    return ok
}

fn task_local(f: Front, n: int) -> bool {
    return f.ast.k.d[n] == N_NAME() && rk(f.ast.rf.d[n]) == RK_LOCAL() && f.ast.cv.d[n] == 0
}

fn task_name(f: Front, n: int, v: int) -> bool {
    return task_local(f, n) && rnum(f.ast.rf.d[n]) == v
}

// Neighbouring channel cells help only if the same two tasks pass
// messages in both directions. Sharing a line between two unrelated
// producers can be more expensive than a separate ring.
struct RingPlan { bind: int, first: int, second: int, init: int, used: bool }

fn ring_plan() -> RingPlan { return RingPlan { bind: 0, first: 0, second: 0, init: 0 - 1, used: false } }

fn core_inherent(f: Front, d: int, item: int, module_name: str) -> bool {
    if d == 0 { return false }
    let own = f.de.own.d[d]
    if own == 0 || f.de.kind.d[own] != D_IMPL() || info(f, own, I_TRAIT()) != 0 { return false }
    let ty = ty_head(f.ty, info(f, own, I_SELF()))
    return of_lang(f, ty, item) && in_module(f, d, module_name)
}

// A direct use of a local channel as the receiver of an inherent
// method in core.task. Only the producer may close the slot.
fn ring_method(f: Front, d: int) -> int {
    if !core_inherent(f, d, LANG_CHANNEL(), "task") { return 0 }
    let name = f.de.name.d[d]
    if name_is(f.nm, name, "send") || name_is(f.nm, name, "try_send") || name_is(f.nm, name, "close") { return 1 }
    if name_is(f.nm, name, "recv") || name_is(f.nm, name, "try_recv") { return 2 }
    return 0
}

// Only ordinary sequential loops. Clause expressions and parallel
// arguments can introduce more users outside the loop body.
fn serial_loop(t: Ast, rec: int) -> bool {
    return loop_rec(t, rec, L_PAR()) == 0 && loop_rec(t, rec, L_ARGS()) == 0 && loop_rec(t, rec, L_INV()) == 0 && loop_rec(t, rec, L_DEC()) == 0
}

// A turn is one blocking send and one successful receive on distinct
// channels. Keep the two name nodes so the full walk below can reject
// every other use, including a second send, a try operation or an alias.
struct RingTurn { put: int, take: int, sends_first: bool }

fn ring_none() -> RingTurn { return RingTurn { put: 0, take: 0, sends_first: false } }

fn ring_call(f: Front, n: int, name: str) -> int {
    if n == 0 || f.ast.k.d[n] != N_CALL() || rk(f.ast.rf.d[n]) != RK_METHOD() || f.ast.k.d[callee(f, n)] != N_FIELD() { return 0 }
    let d = rnum(f.ast.rf.d[n])
    if d == 0 || !name_is(f.nm, f.de.name.d[d], name) { return 0 }
    if f.de.name.d[d] == NM_UNWRAP() {
        if !core_inherent(f, d, LANG_OPTION(), "option") { return 0 }
        return f.ast.a.d[callee(f, n)]
    }
    let x = f.ast.a.d[callee(f, n)]
    return if ring_method(f, d) != 0 && task_local(f, x) { x } else { 0 }
}

// Both operations must be unconditional on every back edge. Only
// follow the right operand of eager operators. In particular &&, ||
// and ?? can skip it. The walk rejects all continues on either side.
fn ring_turn(f: Front, body: int) -> RingTurn {
    if f.ast.k.d[body] != N_BLOCK() { return ring_none() }
    let statements = f.ast.a.d[body]
    mut loop_node = 0
    for i in irange(0, list_len(f.ast, statements)) {
        let n = list_at(f.ast, statements, i)
        if f.ast.k.d[n] == N_FOR() {
            if loop_node != 0 { return ring_none() }
            loop_node = n
        }
    }
    if loop_node == 0 { return ring_none() }
    let seq = f.ast.b.d[loop_node]
    let rf = f.ast.rf.d[loop_node]
    mut take = 0
    if rk(rf) == RK_DECL() && rnum(rf) == lang_of(f, LANG_ITER()) && task_local(f, seq) { take = seq }
    let block = f.ast.c.d[loop_node]
    let list = f.ast.a.d[block]
    let count = list_len(f.ast, list)
    mut put = 0
    mut sends_first = false
    for i in irange(0, count + 1) {
        let n = if i == count { f.ast.b.d[block] } else { list_at(f.ast, list, i) }
        if n == 0 { continue }
        let k = f.ast.k.d[n]
        mut x = n
        if k == N_DO() { x = f.ast.a.d[n] }
        else if k == N_LET() && f.ast.d.d[n] == 0 { x = f.ast.c.d[n] }
        else if k == N_ASSIGN() && f.ast.b.d[n] == 0 && f.ast.k.d[f.ast.a.d[n]] == N_NAME() { x = f.ast.c.d[n] }
        let send = ring_call(f, x, "send")
        if send != 0 {
            if put != 0 { return ring_none() }
            put = send
            sends_first = take == 0
            continue
        }
        while x != 0 && f.ast.k.d[x] == N_BIN() && f.ast.a.d[x] < OP_LAND() { x = f.ast.c.d[x] }
        let recv = ring_call(f, ring_call(f, x, "unwrap"), "recv")
        if recv != 0 {
            if take != 0 { return ring_none() }
            take = recv
        }
    }
    if put == 0 || take == 0 { return ring_none() }
    return RingTurn { put: put, take: take, sends_first: sends_first }
}


// Scan either the parent or its one child. A bare use of v can
// give the channel another name or let it escape. The two sides
// must use opposite ends, with no second task or parallel loop.
fn ring_side(f: Front, mut w: Ints, body: int, v: int, skip: int, turn: RingTurn) -> int {
    let both = turn.put != 0
    let peer = if both { rnum(f.ast.rf.d[turn.take]) } else { v }
    let start = w.n
    kid(w, body)
    mut side = 0
    mut ok = true
    while w.n > start && ok {
        let n = ints_pop(w)
        if n == skip || n == turn.take { continue }
        let k = f.ast.k.d[n]
        let rf = f.ast.rf.d[n]
        if k == N_NAME() {
            if rk(rf) == RK_LOCAL() && (rnum(rf) == v || rnum(rf) == peer) { ok = false }
        } else if k == N_CLOSURE() || k == N_SPAWN() || k == N_TLET() || k == N_REDUCE() || k == N_SCOPE() ||
                  k == N_ATTEMPT() || k == N_DEFER() || k == N_QUANT() || both && k == N_CONTINUE() { ok = false }
        else if k == N_CALL() && rk(rf) == RK_METHOD() && f.ast.k.d[callee(f, n)] == N_FIELD() && task_name(f, f.ast.a.d[callee(f, n)], v) {
            let act = ring_method(f, rnum(rf))
            if act == 0 || side != 0 && side != act { ok = false }
            if both && f.ast.a.d[callee(f, n)] != turn.put && !name_is(f.nm, f.de.name.d[rnum(rf)], "close") { ok = false }
            side = act
            kid_list(f.ast, w, f.ast.b.d[n])
        } else if k == N_FOR() && task_name(f, f.ast.b.d[n], v) {
            // The core iterator only calls recv.
            let rec = f.ast.d.d[n]
            if side == 1 || !serial_loop(f.ast, rec) || rk(rf) != RK_DECL() || rnum(rf) != lang_of(f, LANG_ITER()) { ok = false }
            side = 2
            kid(w, f.ast.a.d[n])
            kid(w, f.ast.c.d[n])
        } else {
            if k == N_FOR() || k == N_LOOP() || k == N_WHILE() {
                let rec = if k == N_FOR() { f.ast.d.d[n] } else { f.ast.b.d[n] }
                if !serial_loop(f.ast, rec) { ok = false }
            }
            kids(f.ast, w, n)
        }
    }
    w.n = start
    return if ok { side } else { 0 }
}

// The two loops run in opposite order. The responder cannot make a
// second reply before the requester has received the first one. Thus
// neither queue can contain two messages, even with arbitrary capacity.
fn ring_pair(f: Front, mut w: Ints, body: int, task: int, v: int) -> bool {
    let a = ring_turn(f, body)
    if a.put == 0 { return false }
    let b = ring_turn(f, f.ast.a.d[task])
    if b.put == 0 || a.sends_first == b.sends_first { return false }
    let p = rnum(f.ast.rf.d[a.put])
    let q = rnum(f.ast.rf.d[b.put])
    if p == q || v != p && v != q || !task_name(f, a.take, q) || !task_name(f, b.take, p) { return false }
    // A parameter or a second name could introduce a third endpoint.
    // The partner must also be a fresh immutable local before the spawn.
    let peer = if v == p { q } else { p }
    if f.lo.mu.d[peer] != 0 { return false }
    let list = f.ast.a.d[body]
    for i in irange(0, list_len(f.ast, list)) {
        let n = list_at(f.ast, list, i)
        let pat = f.ast.a.d[n]
        if f.ast.k.d[n] == N_LET() {
            if f.ast.c.d[n] == task { return false }
            if f.ast.k.d[pat] == P_BIND() && f.ast.b.d[pat] == 0 && rk(f.ast.rf.d[pat]) == RK_LOCAL() && rnum(f.ast.rf.d[pat]) == peer {
                if f.ast.d.d[n] != 0 || ring_ctor(f, f.ast.c.d[n]) == 0 { return false }
                return ring_side(f, w, body, p, task, a) == 1 && ring_side(f, w, f.ast.a.d[task], q, 0, b) == 1
            }
        } else if f.ast.k.d[n] == N_DO() && pat == task { return false }
    }
    return false
}

// One argument for capacity, all private fields fresh.
fn ring_ctor(f: Front, n: int) -> int {
    if n == 0 || f.ast.k.d[n] != N_CALL() || rk(f.ast.rf.d[n]) != RK_NEW() || f.ast.cv.d[n] != 0 { return 0 }
    if !of_lang(f, ty_head(f.ty, f.ast.ty.d[n]), LANG_CHANNEL()) || list_len(f.ast, f.ast.b.d[n]) != 1 { return 0 }
    let a = list_at(f.ast, f.ast.b.d[n], 0)
    if f.ast.c.d[a] != 0 || rnum(f.ast.rf.d[a]) != 0 { return 0 }
    return f.ast.a.d[a]
}


fn ring_single(f: Front, mut g: Low, v: int, pat: int, wide: bool) -> bool {
    let a = g.s.act
    let x = g.s.ist.now
    if a < 0 || g.s.ac.depth.d[a] != 0 || g.s.ist.kind.d[x] != IK_FN() { return false }
    let d = g.s.ist.d.d[x]
    if f.de.kind.d[d] != D_FN() || f.de.node.d[d] == 0 { return false }
    let body = dec(f.ast, f.de.node.d[d], R_BODY())
    if body == 0 || f.ast.k.d[body] != N_BLOCK() { return false }
    // Both the fresh local and the spawn must be statements of this
    // activation. A spawn inside a loop could create many workers.
    let statements = f.ast.a.d[body]
    mut made = false
    mut task = 0
    for i in irange(0, list_len(f.ast, statements)) {
        let n = list_at(f.ast, statements, i)
        let k = f.ast.k.d[n]
        if k == N_LET() && f.ast.a.d[n] == pat { made = true }
        let child = if k == N_LET() { f.ast.c.d[n] } else if k == N_DO() { f.ast.a.d[n] } else { 0 }
        if child != 0 && f.ast.k.d[child] == N_SPAWN() {
            if !made || task != 0 { return false }
            task = child
        }
    }
    if task == 0 { return false }
    if wide { return ring_pair(f, g.s.fa.w, body, task, v) }
    let parent = ring_side(f, g.s.fa.w, body, v, task, ring_none())
    if parent == 0 { return false }
    let other = ring_side(f, g.s.fa.w, f.ast.a.d[task], v, 0, ring_none())
    return other != 0 && parent != other
}

// A fresh immutable local carrying a plain word. For a larger or
// unknown capacity, require the proof of alternating transfers.
fn ring_binding(mut f: Front, mut g: Low, n: int, pat: int) -> int {
    if g.s.me.rings.second != 0 || g.s.lp.st.n != 0 || (f.va.target & 1) != 0 || g.s.ext.consts.run == 1 { return 0 }
    let cap = ring_ctor(f, n)
    if cap == 0 { return 0 }
    let ty = ty_of(f, g, n)
    let wide = f.ast.k.d[cap] != N_INT() || f.ast.b.d[cap] != 0 || f.ast.a.d[cap] > 1
    let v = rnum(f.ast.rf.d[pat])
    if f.lo.mu.d[v] != 0 { return 0 }
    let e = ty_head(f.ty, ty_arg(f, ty, 0))
    if mem_bits(f, g, e) != 0 || row_of_size(f, g, e) > 8 { return 0 }
    // A negative row additionally proves one producer and one consumer.
    let key = var_row(f, g, v) + 1
    if ring_single(f, g, v, pat, wide) { return 0 - key }
    return if wide { 0 } else { key }
}

// Only enable the reservation when a single spawn captures both.
// A separate user, or a repeated spawn, disables it again. The test
// controls placement only. The single-owner proof is independent.
fn ring_capture(mut g: Low, e: int) {
    if g.s.me.rings.init < 0 { return }
    mut a = false
    mut b = false
    for i in irange(0, g.s.ext.env.vn.d[e]) {
        let v = g.s.ext.env.src.d[g.s.ext.env.vs.d[e] + i] + 1
        if v == g.s.me.rings.first { a = true }
        if v == g.s.me.rings.second { b = true }
    }
    if !a && !b { return }
    let together = a && b && !g.s.me.rings.used && g.s.lp.st.n == 0
    g.s.me.rings.used = true
    let flag = num(g, b2i(!together))
    g.m.ins.c[g.s.me.rings.init] = flag
}

// A single slot needs its first two words, its mask, capacity and
// waiter counts. Keep the two capacity-one rings' live words adjacent.
// The other offsets (including the VM's two turns per ring) are disjoint:
//   flags, value and optional direction/close word 0..23 ; goes 128..135 ; header 256..303 ; turns 384..415.
// Single slots never read the block padding at offset 304.
// A gap of 48 means that both active pairs share a 64-byte line. No
// other ring can use the space. A private slot can be installed
// immediately. A shared one still needs the capacity check in make_ring.
fn ring_hint(mut f: Front, mut g: Low) -> int {
    let zero = num(g, 0)
    let single = g.s.me.rings.bind < 0
    let bind = if single { 0 - g.s.me.rings.bind } else { g.s.me.rings.bind }
    if bind == 0 || g.s.me.rings.second != 0 { return zero }
    let task = region_task(g)
    if g.m.ins.op[task] != O_CALLX() || !name_is(g.m.names, g.m.ins.x[task], "rt_region_own") { return zero }
    // A word private to this function. 1 = disabled, 0 = can reserve,
    // a pointer = the other half. Consume it once even if a containing
    // expression is lowered to a loop. The task owns both halves.
    let one = num(g, 1)
    if g.s.me.rings.init < 0 {
        let slot = slot_new(g, 8, 8)
        let init = ins_free(g.m, O_STORE(), T_NONE(), slot, 0 - 1, one, 0, M_I64())
        ins_link_after(g.m, init, slot)
        g.s.me.rings.init = init
        g.s.me.rings.first = bind
    } else { g.s.me.rings.second = bind }
    let slot = g.m.ins.a[g.s.me.rings.init]
    let spare = put_load(g, T_I64(), slot, 0 - 1, 0, M_I64())
    let hit = join_open(g, 0)
    let pair = join_open(g, 0)
    let done = join_open(g, row(f, g, TY_INT()))
    edge_pair(g, icmp(g, C_NE(), T_I64(), spare, zero), hit, pair)
    join_close(g, hit)
    put_store(g, slot, 0 - 1, 0, M_I64(), one)
    edge_to(g, done, val1(g, iop(g, O_AND(), T_I64(), spare, num(g, 0 - 2))))
    join_close(g, pair)
    // Only use a chunk that already has room. Otherwise stay lazy.
    let from = put_load(g, T_I64(), task, 0 - 1, 0, M_I64())
    let end = put_load(g, T_I64(), task, 0 - 1, 8, M_I64())
    let p = iop(g, O_AND(), T_I64(), iop(g, O_ADD(), T_I64(), from, num(g, 63)), num(g, 0 - 64))
    let next = iop(g, O_ADD(), T_I64(), p, num(g, 464))
    let enough = join_open(g, 0)
    let skip = join_open(g, 0)
    edge_pair(g, icmp(g, C_ULT(), T_I64(), next, end), enough, skip)
    join_close(g, skip)
    put_store(g, slot, 0 - 1, 0, M_I64(), one)
    edge_to(g, done, val1(g, zero))
    join_close(g, enough)
    put_store(g, task, 0 - 1, 0, M_I64(), next)
    emit(g.m, O_MFILL(), T_NONE(), p, zero, num(g, 464), 0, 0)
    for i in irange(0, 2) {
        put_store(g, p, 0 - 1, 48 * i + 256, M_I64(), one)
        put_store(g, p, 0 - 1, 48 * i + 264, M_I64(), one)
        put_store(g, p, 0 - 1, 48 * i + 400, M_I64(), one)
    }
    put_store(g, slot, 0 - 1, 0, M_I64(), iop(g, O_ADD(), T_I64(), p, num(g, 48)))
    edge_to(g, done, val1(g, p))
    let pointer = part(g, join_close(g, done), 0)
    if single {
        // Mark only the slot that was actually reserved for this local.
        // Ordinary ring allocations, including the fallback, stay shared.
        let mark = join_open(g, 0)
        let end = join_open(g, 0)
        edge_pair(g, icmp(g, C_NE(), T_I64(), pointer, zero), mark, end)
        join_close(g, mark)
        put_store(g, pointer, 0 - 1, 16, M_I64(), one)
        edge_to(g, end, no_val())
        join_close(g, end)
        return pointer
    }
    return iop(g, O_SUB(), T_I64(), zero, pointer)
}

// ---- spawn and join --------------------------------------------------------------------------------------------------------------------------
fn ex_spawn(mut f: Front, mut g: Low, n: int) -> int {
    let ty = ty_of(f, g, n)
    let task = task_start(f, g, n)
    if g.dead == 1 { return none_of(f, g, ty) }
    let x = mem_temp(f, g, ty, n)
    mem_at(g)
    let s = mt_new(g.t, x, 0, n)
    let v = val1(g, rt_call3(g, "rt_region_close", T_I64(), region_part(g, if mem_answers(g) { mt_region(g.t, s) } else { MR_TASK() }), addr_of(g, name_of_str(g.m.names, "rt_task_drop")), task))
    hold_set(g, v, x, 0, 0)
    return v
}
// The statement `spawn B`: nobody holds the task
fn do_spawn(mut f: Front, mut g: Low, n: int) {
    let task = task_start(f, g, n)
    if g.dead == 0 { rt_call1(g, "rt_task_drop", task) }
}
// Makes the task of node n and hands it to the pool: its record
fn task_start(mut f: Front, mut g: Low, n: int) -> int {
    if g.dead == 1 { return 0 - 1 }
    let rty = ty_arg(f, ty_of(f, g, n), 0)
    let body = f.ast.a.d[n]
    let e = env_new(f, g, body, ENV_COPY() + ENV_OUT())
    ring_capture(g, e)
    let x = body_inst(f, g, body, e, ty_make(f.ty, K_FN(), 0, rty))
    // It runs once and owns its copies: it may join a task that it got
    if g.s.ist.state.d[x] == 0 { mt_once(g.t, x) }
    g.m.pos = n
    let task = emit(g.m, O_CALLX(), T_I64(), g.m.pool.n, 0, 0 - 1, name_of_str(g.m.names, "rt_task_new"), 0)
    let base = mem_alloc(f, g, task, num(g, max2(env_size(f, g, e), 8)))
    let out = mem_alloc(f, g, task, num(g, max2(row_of_size(f, g, rty), 8)))
    // The record in the frame refers to what the variables refer to, the one of the task has copies of all of it in the region of the task
    let here = slot_new(g, max2(env_size(f, g, e), 8), 16)
    for i in irange(0, g.s.ext.env.vn.d[e]) {
        let y = g.s.ext.env.vs.d[e] + i
        let ty = g.s.ext.env.vty.d[y]
        let q = g.s.vr.pl.d[g.s.ext.env.src.d[y]]
        mem_use_place(g, q, n)
        // The resource moves into the task, which owns it from now on: whoever uses the old name afterwards gets E0402
        if has_entry(f, g, ty, 0) {
            if g.s.pl.who.d[q] < 0 { copy_all(g, 0) } else {
                mem_at(g)
                let to = mt_temp(g.t, MC_RESOURCE(), n)
                mt_get(g.t, to, 0, g.s.pl.who.d[q], g.s.pl.path.d[q], bor(way_mt(g.s.pl.way.d[q]), bor(mem_bits(f, g, ty), MF_KEEP())), n)
            }
        }
    }
    env_fill(f, g, e, here, 0 - 1, n)
    if g.dead == 1 { return 0 - 1 }
    place_put(g, env_word(f, g, e, here), val1(g, out))
    copy_call(f, g, env_type(g, e), MH_DEEP(), base, here, task)
    if has_entry(f, g, env_type(g, e), 0) {
        res_call(f, g, base, env_type(g, e), RD_HAND(), task)
        // They belong to the task now: the end of the variables here must not close them
        for i in irange(0, g.s.ext.env.vn.d[e]) {
            let own = g.s.ext.env.vs.d[e] + i
            if has_entry(f, g, g.s.ext.env.vty.d[own], 0) { src_clear(f, g, g.s.vr.pl.d[g.s.ext.env.src.d[own]]) }
        }
    }
    put_store(g, task, 0 - 1, TASK_FN_AT(), M_I64(), inst_addr(g, x))
    put_store(g, task, 0 - 1, TASK_ENV_AT(), M_I64(), base)
    ints_push(g.m.spawns, g.s.ist.name.d[x])
    rt_call1(g, "rt_spawn", task)
    return task
}
// Is there a resource of the runtime in values of this type? Cells of Mutex and Atomic are none
fn has_entry(mut f: Front, mut g: Low, ty: int, deep: int) -> bool {
    if (mem_bits(f, g, ty) & MV_RES()) == 0 { return false }
    let seal = lay_seal(f, ty)
    if seal != 0 { return seal == SB_ENTRY() }
    // A type that contains itself so deep is taken for one
    if deep > 12 { return true }
    let k = f.ty.kind.d[ty]
    if of_lang(f, ty, LANG_LIST()) || k == K_ARR() || k == K_RUN() || k == K_MRUN() { return has_entry(f, g, run_elem(f, ty), deep + 1) }
    let r = row(f, g, ty)
    let kind = g.l.r.kind.d[r]
    if kind == LK_STRUCT() {
        for i in irange(0, g.l.r.nf.d[r]) { if has_entry(f, g, g.l.f.ty.d[g.l.r.fs.d[r] + i], deep + 1) { return true } }
        return false
    }
    if kind != LK_ENUM() && kind != LK_NICHE() && kind != LK_SHARED() && kind != LK_MENUM() { return true }
    for i in irange(0, g.l.r.nf.d[r]) {
        let vr = g.l.r.fs.d[r] + i
        for j in irange(0, g.l.v.nf.d[vr]) { if has_entry(f, g, g.l.f.ty.d[g.l.v.fs.d[vr] + j], deep + 1) { return true } }
    }
    return false
}

// t.join(): entry = the value of t, ty = what the task gives. A failure of the task goes on here
fn task_join(mut f: Front, mut g: Low, n: int, entry: int, ty: int) -> int {
    if g.dead == 1 { return none_of(f, g, ty) }
    let task = put_load(g, T_I64(), entry, 0 - 1, 0, M_I64())
    let at = ints_push(g.m.pool, task)
    let status = emit(g.m, O_CALLX(), T_I32(), at, 1, 0 - 1, name_of_str(g.m.names, "rt_join"), 0)
    let good = join_open(g, 0)
    let bad = join_open(g, 0)
    edge_pair(g, icmp(g, C_EQ(), T_I32(), status, kst(g, T_I32(), 0)), good, bad)
    join_close(g, bad)
    if g.dead == 0 {
        let to = ints_push(g.m.pool, real(g, iop(g, O_ADD(), T_I64(), task, num(g, TASK_TRAP_AT()))))
        emit(g.m, O_CALLX(), T_NONE(), to, 1, 0 - 1, name_of_str(g.m.names, "rt_trap_pass"), bor(A_NORET(), A_COLD()))
        emit(g.m, O_UNREACH(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
        g.dead = 1
    }
    join_close(g, good)
    if g.dead == 0 && ty == TY_NEVER() {
        emit(g.m, O_UNREACH(), T_NONE(), 0 - 1, 0 - 1, 0 - 1, 0, 0)
        g.dead = 1
    }
    if g.dead == 1 { return none_of(f, g, ty) }
    let out = put_load(g, T_I64(), put_load(g, T_I64(), task, 0 - 1, TASK_ENV_AT(), M_I64()), 0 - 1, 0, M_I64())
    let res = if traced(f, g, ty) { mem_temp(f, g, ty, n) } else { 0 - 1 }
    mut reg = 0 - 1
    if res >= 0 {
        mem_at(g)
        let s = mt_new(g.t, res, 0, n)
        reg = region_part(g, if mem_answers(g) { mt_region(g.t, s) } else { MR_TASK() })
    }
    let v = task_value(f, g, out, ty, res, reg, n)
    // Cells and resources: their memory lives on here. Closing the entry lets go of the task
    if res >= 0 && (mem_bits(f, g, ty) & MV_RES()) != 0 { region_two(g, "rt_region_join", region_task(g), task) }
    rt_call1_of(g, "rt_entry_close", entry)
    if res >= 0 { hold_set(g, v, res, 0, 0) }
    return v
}
// The value of type ty at the address `out` with all it refers to, copied into region reg
fn task_value(mut f: Front, mut g: Low, out: int, ty: int, res: int, reg: int, n: int) -> int {
    let rr = row(f, g, ty)
    mut v = no_val()
    if g.l.r.mem.d[rr] == 1 {
        let to = mem_block(f, g, res, 0, g.l.r.size.d[rr], g.l.r.align.d[rr], n)
        if res >= 0 { copy_call(f, g, ty, MH_DEEP(), to, out, reg) } else { bytes_copy(g, to, out, g.l.r.size.d[rr]) }
        v = val1(g, to)
    } else {
        v = place_read(g, place_at(g, out, 0 - 1, 0, 0, rr, ty))
        if res >= 0 { v = copy_value(f, g, v, ty, MH_DEEP(), reg, n) }
    }
    if res >= 0 { res_all(f, g, v, ty, RD_MOVE(), reg) }
    return v
}
