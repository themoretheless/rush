// ---- Filling a local list ----

// A counted loop that only appends to a fresh list can ask for its buffer
// once. Expose a regular indexed store to the loop optimiser, including
// when the loop also reduces the value it just stored. Keep the ordinary
// loop for short, very large and nonempty inputs.

fn fill_target(mut f: Front, n: int) -> int {
    let b = f.ast.c.d[n]
    if f.ast.k.d[b] != N_BLOCK() { return 0 }
    let list = f.ast.a.d[b]
    mut push = 0
    for i in irange(0, list_len(f.ast, list) + 1) {
        mut x = if i < list_len(f.ast, list) { list_at(f.ast, list, i) } else { f.ast.b.d[b] }
        if f.ast.k.d[x] == N_DO() { x = f.ast.a.d[x] }
        if f.ast.k.d[x] != N_CALL() || rk(f.ast.rf.d[x]) != RK_METHOD() { continue }
        let d = rnum(f.ast.rf.d[x])
        if f.de.name.d[d] != NM_PUSH() || pkg_of(f, d) != 1 || info(f, d, I_NPAR()) != 2 || !self_mut(f, d) { continue }
        let owner = f.de.own.d[d]
        if owner == 0 || f.de.kind.d[owner] != D_IMPL() || info(f, owner, I_TRAIT()) != 0 || !is_list(f, info(f, owner, I_SELF())) { continue }
        if push != 0 { return 0 }
        push = x
    }
    return push
}

// One unconditional append, no other use (including through an argument
// or a closure), no way to skip the append or leave the loop early.
fn fill_once(mut f: Front, mut g: Low, n: int, receiver: int, v: int) -> bool {
    let start = g.s.wk.n
    ints_push(g.s.wk, f.ast.c.d[n])
    mut ok = true
    mut left = 64
    while g.s.wk.n > start && ok {
        let x = ints_pop(g.s.wk)
        let k = f.ast.k.d[x]
        left -= 1
        if left < 0 || k == N_RETURN() || k == N_TRY() || k == N_BREAK() || k == N_CONTINUE() || k == N_DEFER() { ok = false }
        else if k == N_FOR() || k == N_WHILE() || k == N_LOOP() || k == N_CLOSURE() || k == N_SPAWN() || k == N_ATTEMPT() || k == N_MUT() || k == N_SCOPE() { ok = false }
        else if k == N_CALL() && rk(f.ast.rf.d[x]) == RK_CALLVAL() { ok = false }
        else if k == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() {
            if x != receiver && rnum(f.ast.rf.d[x]) == v { ok = false }
            let t = ty_head(f.ty, f.ast.ty.d[x])
            if f.ty.kind.d[t] == K_FN() || f.ty.kind.d[t] == K_DFN() { ok = false }
        } else { kids(f.ast, g.s.wk, x) }
    }
    g.s.wk.n = start
    return ok
}

fn fill_loop(mut f: Front, mut g: Low, n: int, from: int, to: int) -> bool {
    if g.dead == 1 || !is_kst(g, from) || cval(g, from) != 0 || loop_rec(f.ast, f.ast.d.d[n], L_PAR()) != 0 { return false }
    if loop_rec(f.ast, f.ast.d.d[n], L_INV()) != 0 || loop_rec(f.ast, f.ast.d.d[n], L_DEC()) != 0 { return false }
    let push = fill_target(f, n)
    if push == 0 { return false }
    let receiver = f.ast.a.d[callee(f, push)]
    if f.ast.k.d[receiver] != N_NAME() || rk(f.ast.rf.d[receiver]) != RK_LOCAL() || f.ast.cv.d[receiver] != 0 { return false }
    let v = rnum(f.ast.rf.d[receiver])
    if f.lo.kind.d[v] != LK_VAR() || f.ast.at.d[f.lo.node.d[v]] >= f.ast.at.d[n] || has_addr(g, v) { return false }
    let r = var_row(f, g, v)
    let p = g.s.vr.pl.d[r]
    if p < 0 || g.s.pl.k.d[p] != PW_CUR() || !is_list(f, g.s.pl.ty.d[p]) || sum_shared(f, g, r) { return false }
    let len = place_part(g, p, 1)
    let room = place_part(g, p, 2)
    if len < 0 || room < 0 { return false }
    let elem = run_elem(f, g.s.pl.ty.d[p])
    if elem < TY_I8() || elem > TY_F64() || !fill_once(f, g, n, receiver, v) { return false }
    let size = row_of_size(f, g, elem)
    let limit = min2(16384, 65536 / size)
    if is_kst(g, to) && (cval(g, to) < 16 || cval(g, to) > limit) { return false }

    let empty = icmp(g, C_EQ(), T_I64(), iop(g, O_OR(), T_I64(), len, room), num(g, 0))
    let small = icmp(g, C_ULE(), T_I64(), iop(g, O_SUB(), T_I64(), to, num(g, 16)), num(g, limit - 16))
    let end = join_open(g, 0)
    let many = join_open(g, 0)
    let other = join_open(g, 0)
    edge_pair(g, iop(g, O_AND(), T_I32(), empty, small), many, other)
    join_close(g, other)
    if g.dead == 0 {
        count_loop(f, g, n, from, to, to, 0, 0)
        edge_to(g, end, no_val())
    }
    join_close(g, many)
    if g.dead == 0 {
        // Match mem.grow, including capacity after the last append.
        let want = if size == 1 { iop(g, O_SMAX(), T_I64(), to, num(g, 32)) } else { to }
        let zeros = iun(g, O_CLZ(), T_I64(), iop(g, O_SUB(), T_I64(), want, num(g, 1)))
        let cap = iop(g, O_SHL(), T_I64(), num(g, 1), iop(g, O_SUB(), T_I64(), num(g, 64), zeros))
        let home = region_of_place(g, p, push)
        let data = mem_array(f, g, part(g, home, 0), cap, size)
        place_put(g, part_place(f, g, p, 0), val1(g, data))
        place_put(g, part_place(f, g, p, 2), val1(g, cap))
        let old = g.s.lp.fill
        let caller = g.s.lp.filler
        g.s.lp.fill = push
        g.s.lp.filler = g.s.act
        count_loop(f, g, n, from, to, to, 2, 0)
        g.s.lp.fill = old
        g.s.lp.filler = caller
        edge_to(g, end, no_val())
    }
    join_close(g, end)
    return true
}

fn fill_push(mut f: Front, mut g: Low, c: int) {
    if g.dead == 1 { return }
    let p = cl_get(g, c, 0)
    let e = run_elem(f, g.s.pl.ty.d[p])
    let i = place_part(g, p, 1)
    mem_use_place(g, p, cl_node(g, c))
    let dest = place_elem(g, place_part(g, p, 0), i, row(f, g, e), e, 0)
    g.s.pl.fl.d[dest] = bor(g.s.pl.fl.d[dest], MF_FREE())
    place_put(g, dest, cl_get(g, c, 1))
    place_put(g, part_place(f, g, p, 1), val1(g, iop(g, O_ADD(), T_I64(), i, num(g, 1))))
}

// ---- Filling a local integer map ----

// An integer local or literal is total and does not change while
// filling a fresh map. Look only at the two adjacent statements.
fn fill_int(mut f: Front, mut g: Low, n: int, index: int) -> bool {
    if n == 0 || f.ast.cv.d[n] != 0 || ty_of(f, g, n) != TY_INT() { return false }
    if f.ast.k.d[n] == N_INT() { return true }
    let rf = f.ast.rf.d[n]
    if f.ast.k.d[n] != N_NAME() || rk(rf) != RK_LOCAL() { return false }
    let x = rnum(rf)
    return x != index && f.lo.mu.d[x] == 0
}

// For a fixed integer operand, only multiplication by an odd
// number has an inverse modulo 2^64. Checked arithmetic can trap.
fn fill_reversible(op: int, x: int) -> bool {
    return op == OP_XOR() || op == OP_WADD() || op == OP_WSUB() || (op == OP_WMUL() && (x & 1) != 0)
}

// An expression that permutes a 64-bit local. A shifted xor is
// invertible from the unchanged end, except for arithmetic right
// shift (which would cancel the sign bit). Keep one live input.
fn fill_perm(f: Front, expr: int, v: int) -> bool {
    mut n = expr
    while n != 0 && f.ast.cv.d[n] == 0 {
        let t = f.ast.ty.d[n]
        if t != TY_INT() && t != TY_U64() { return false }
        let kind = f.ast.k.d[n]
        if kind == N_NAME() { return task_name(f, n, v) }
        if kind == N_CALL() {
            let r = f.ast.rf.d[n]
            if rk(r) != RK_DECL() || builtin_no(f, rnum(r)) != B_WRAP() { return false }
            let args = f.ast.b.d[n]
            if list_len(f.ast, args) != 1 { return false }
            let arg = list_at(f.ast, args, 0)
            if f.ast.b.d[arg] != 0 || f.ast.c.d[arg] != 0 { return false }
            n = f.ast.a.d[arg]
            continue
        }
        if kind != N_BIN() || f.ast.rf.d[n] != 0 { return false }
        let op = f.ast.a.d[n]
        let a = f.ast.b.d[n]
        let b = f.ast.c.d[n]
        let left = f.ast.k.d[a] == N_INT()
        let x = if left { a } else { b }
        if f.ast.k.d[x] == N_INT() {
            if f.ast.cv.d[x] != 0 || !fill_reversible(op, f.ast.a.d[x]) { return false }
            n = if left { b } else { a }
            continue
        }
        if op != OP_XOR() { return false }
        let shift = if task_name(f, a, v) { b } else if task_name(f, b, v) { a } else { 0 }
        if shift == 0 || f.ast.k.d[shift] != N_BIN() || f.ast.cv.d[shift] != 0 || f.ast.rf.d[shift] != 0 { return false }
        let way = f.ast.a.d[shift]
        if way != OP_SHL() && (way != OP_SHR() || t != TY_U64()) { return false }
        let count = f.ast.c.d[shift]
        return task_name(f, f.ast.b.d[shift], v) && f.ast.k.d[count] == N_INT() && f.ast.cv.d[count] == 0 && f.ast.a.d[count] > 0 && f.ast.a.d[count] < 64
    }
    return false
}

// One checked, non-generic function of one integer. Every statement
// transforms the previous value. No calls out, exits or effects.
fn fill_permutation(f: Front, d: int) -> bool {
    if d == 0 || f.de.kind.d[d] != D_FN() || f.de.own.d[d] != 0 || f.de.state.d[d] < 4 || !has_body(f, d) { return false }
    if tl_len(f.ty, info(f, d, I_GENS())) != 0 || info(f, d, I_NPAR()) != 1 || param_mut(f, d, 0) { return false }
    if info(f, d, I_RESULT()) != TY_INT() || tl_at(f.ty, info(f, d, I_PARAMS()), 0) != TY_INT() { return false }
    let node = f.de.node.d[d]
    if list_len(f.ast, dec(f.ast, node, R_CLAUSES())) != 0 { return false }
    let body = dec(f.ast, node, R_BODY())
    if f.ast.k.d[body] != N_BLOCK() || f.ast.cv.d[body] != 0 { return false }
    let all = f.ast.a.d[body]
    mut v = info(f, d, I_LOCALS())
    for i in irange(0, list_len(f.ast, all)) {
        let stmt = list_at(f.ast, all, i)
        let x = f.ast.a.d[stmt]
        let k = f.ast.k.d[stmt]
        if k != N_LET() && k != N_ASSIGN() { return false }
        if !fill_perm(f, f.ast.c.d[stmt], v) { return false }
        if k == N_LET() {
            if f.ast.d.d[stmt] != 0 || f.ast.k.d[x] != P_BIND() || f.ast.b.d[x] != 0 || rk(f.ast.rf.d[x]) != RK_LOCAL() { return false }
            v = rnum(f.ast.rf.d[x])
        } else if f.ast.b.d[stmt] != 0 || !task_name(f, x, v) { return false }
    }
    return fill_perm(f, f.ast.b.d[body], v)
}

// A whole aligned block of indices XORed with a fixed word gives
// another aligned block of the same size, in some order. Its values
// have one sign. If the block covers at least d consecutive integers,
// taking the remainder by d produces exactly d different keys.
fn fill_period(mut f: Front, mut g: Low, n: int, index: int) -> int {
    let b = f.ast.c.d[n]
    if f.ast.k.d[b] != N_INT() || !fill_int(f, g, b, index) { return 0 }
    let d = f.ast.a.d[b]
    if d <= 16 || d > 1 << 31 { return 0 }
    let x = f.ast.b.d[n]
    if task_name(f, x, index) { return d }
    if f.ast.k.d[x] != N_BIN() || f.ast.a.d[x] != OP_XOR() || f.ast.cv.d[x] != 0 || f.ast.rf.d[x] != 0 || ty_of(f, g, x) != TY_INT() { return 0 }
    let i = f.ast.b.d[x]
    let j = f.ast.c.d[x]
    if task_name(f, i, index) && fill_int(f, g, j, index) { return d }
    if task_name(f, j, index) && fill_int(f, g, i, index) { return d }
    return 0
}

// Positive for usable bits in consecutive keys, negative for the
// span of possible remainders, zero without a proof.
// XOR, wrapping + and - preserve the lowest bit where two indices
// differ. A left shift or an even factor moves it up. No key can
// repeat while that bit remains within the word.
fn fill_key(mut f: Front, mut g: Low, key: int, index: int) -> int {
    mut n = key
    // A permutation need not preserve common low bits. Accept it
    // only as the outer step on a full-width word or a remainder.
    let call = f.ast.k.d[n] == N_CALL()
    if call {
        let rf = f.ast.rf.d[n]
        let args = f.ast.b.d[n]
        if f.ast.cv.d[n] != 0 || rk(rf) != RK_DECL() || list_len(f.ast, args) != 1 || !fill_permutation(f, rnum(rf)) { return 0 }
        let arg = list_at(f.ast, args, 0)
        if f.ast.b.d[arg] != 0 || f.ast.c.d[arg] != 0 { return 0 }
        n = f.ast.a.d[arg]
    }
    let outer = n
    mut bits = 64
    while f.ast.k.d[n] == N_BIN() {
        if f.ast.cv.d[n] != 0 || f.ast.rf.d[n] != 0 || ty_of(f, g, n) != TY_INT() { return 0 }
        let op = f.ast.a.d[n]
        let a = f.ast.b.d[n]
        let b = f.ast.c.d[n]
        if op == OP_REM() && n == outer { return 0 - fill_period(f, g, n, index) }
        let left = fill_int(f, g, a, index)
        if !left && !fill_int(f, g, b, index) { return 0 }
        let x = if left { a } else { b }
        if op == OP_WMUL() || op == OP_SHL() {
            if f.ast.k.d[x] != N_INT() { return 0 }
            let v = f.ast.a.d[x]
            if op == OP_SHL() && (left || v < 0 || v >= bits) { return 0 }
            bits -= if op == OP_SHL() { v } else { ctz64(v) }
            if bits <= 0 || (call && bits < 64) { return 0 }
        } else if op != OP_XOR() && op != OP_WADD() && op != OP_WSUB() { return 0 }
        n = if left { b } else { a }
    }
    if !task_name(f, n, index) || ty_of(f, g, n) != TY_INT() { return 0 }
    return bits
}

// One indexed store, insert, or addition to a new zero entry.
// Neither the key nor the value may exit the loop or have effects.
fn fill_put(mut f: Front, mut g: Low, put: int, dest: int, index: int) -> int {
    if put == 0 { return 0 }
    let assign = f.ast.k.d[put] == N_ASSIGN()
    let x = if assign || f.ast.k.d[put] == N_DO() { f.ast.a.d[put] } else { put }
    let k = f.ast.k.d[x]
    if k != N_INDEX() && k != N_CALL() || rk(f.ast.rf.d[x]) != RK_METHOD() { return 0 }
    let method = rnum(f.ast.rf.d[x])
    if method == 0 { return 0 }
    let args = f.ast.b.d[x]
    mut key = 0
    mut value = if assign { f.ast.c.d[put] } else { 0 }
    if k == N_INDEX() {
        if !assign || f.ast.b.d[put] != 0 || !set_takes_value(f, method) || !task_name(f, f.ast.a.d[x], dest) || list_len(f.ast, args) != 1 { return 0 }
        let to = fn_real(f, g, method, ctl(f, g, f.ast.xt.d[x]))
        if to <= 0 || !in_module(f, to, "map") || !name_is(f.nm, f.de.name.d[to], "index_set") { return 0 }
        key = list_at(f.ast, args, 0)
    } else {
        if !in_module(f, method, "map") { return 0 }
        if f.ast.k.d[callee(f, x)] != N_FIELD() || !task_name(f, f.ast.a.d[callee(f, x)], dest) || list_len(f.ast, args) != 2 { return 0 }
        let a = list_at(f.ast, args, 0)
        let b = list_at(f.ast, args, 1)
        if f.ast.b.d[a] != 0 || f.ast.b.d[b] != 0 || f.ast.c.d[a] != 0 || f.ast.c.d[b] != 0 { return 0 }
        key = f.ast.a.d[a]
        let other = f.ast.a.d[b]
        if assign {
            if !name_is(f.nm, f.de.name.d[method], "entry") || f.ast.b.d[put] != OP_ADD() { return 0 }
            if f.ast.k.d[other] != N_INT() || f.ast.a.d[other] != 0 || !fill_int(f, g, other, index) { return 0 }
        } else {
            if !name_is(f.nm, f.de.name.d[method], "insert") { return 0 }
            value = other
        }
    }
    if !fill_int(f, g, value, 0 - 1) { return 0 }
    // Reserve for the same key expression used by the calls.
    let proof = fill_key(f, g, private_key(g, key), index)
    // Addition to a previously visited key needs a bound on the
    // sum. At most 2^31 terms, each at most 2^31, fit a signed int.
    if proof < 0 && assign && k == N_CALL() && !task_name(f, value, index) {
        if f.ast.k.d[value] != N_INT() || f.ast.a.d[value] < 0 || f.ast.a.d[value] > 1 << 31 { return 0 }
    }
    return proof
}

// A key expression, -1 for a size query, 0 for an unknown use.
fn fill_access(f: Front, n: int) -> int {
    let d = rnum(f.ast.rf.d[n])
    if !core_inherent(f, d, LANG_MAP(), "map") { return 0 }
    let name = f.de.name.d[d]
    let args = f.ast.b.d[n]
    let count = list_len(f.ast, args)
    if count == 0 && (name_is(f.nm, name, "len") || name_is(f.nm, name, "is_empty")) { return 0 - 1 }
    let read = name_is(f.nm, name, "get") || name_is(f.nm, name, "contains") || name_is(f.nm, name, "remove")
    let write = name_is(f.nm, name, "insert") || name_is(f.nm, name, "entry")
    if !(read && count == 1 || write && count == 2) { return 0 }
    let arg = list_at(f.ast, args, 0)
    let key = f.ast.a.d[arg]
    if f.ast.b.d[arg] != 0 || f.ast.c.d[arg] != 0 || f.ast.cv.d[key] != 0 { return 0 }
    if rk(f.ast.rf.d[arg]) != RK_FIELD() || rnum(f.ast.rf.d[arg]) != 1 { return 0 }
    return key
}

// An immutable binding made earlier in the same block cannot
// change during the lifetime of the map. A loop index or a let
// inside either loop could have a new value at every access.
fn fill_fixed(f: Front, n: int, list: int, start: int) -> bool {
    if !task_local(f, n) { return false }
    let v = rnum(f.ast.rf.d[n])
    if f.lo.mu.d[v] != 0 { return false }
    let p = f.lo.node.d[v]
    mut i = start - 2
    while i >= 0 && start - i <= 64 {
        let s = list_at(f.ast, list, i)
        if f.ast.k.d[s] == N_LET() && f.ast.a.d[s] == p && f.ast.d.d[s] == 0 { return true }
        i -= 1
    }
    return false
}

fn fill_operand(f: Front, key: int, list: int, start: int) -> int {
    if f.ast.k.d[key] != N_BIN() { return 0 }
    let a = f.ast.b.d[key]
    let b = f.ast.c.d[key]
    if f.ast.k.d[a] == N_INT() { return a }
    if f.ast.k.d[b] == N_INT() { return b }
    if fill_fixed(f, b, list, start) { return b }
    if fill_fixed(f, a, list, start) { return a }
    return 0
}

// Return the input of the common outer permutation. Require the
// same operand on the same side, including for subtraction.
fn fill_input(f: Front, key: int, first: int, fixed: int) -> int {
    let k = f.ast.k.d[key]
    if f.ast.k.d[first] != k || f.ast.cv.d[key] != 0 || f.ast.ty.d[key] != TY_INT() { return 0 }
    if k == N_BIN() {
        let op = f.ast.a.d[key]
        if fixed == 0 || f.ast.rf.d[key] != 0 || op != f.ast.a.d[first] { return 0 }
        let left = f.ast.b.d[first] == fixed
        let x = if left { f.ast.b.d[key] } else { f.ast.c.d[key] }
        let y = if left { f.ast.c.d[key] } else { f.ast.b.d[key] }
        if f.ast.cv.d[x] != 0 || f.ast.ty.d[x] != TY_INT() || f.ast.ty.d[y] != TY_INT() || f.ast.cv.d[y] != 0 { return 0 }
        if f.ast.k.d[fixed] == N_INT() {
            if f.ast.k.d[x] != N_INT() || f.ast.a.d[x] != f.ast.a.d[fixed] || !fill_reversible(op, f.ast.a.d[x]) { return 0 }
        } else if !task_name(f, x, rnum(f.ast.rf.d[fixed])) || !fill_reversible(op, 0) { return 0 }
        return y
    }
    if k != N_CALL() || f.ast.k.d[f.ast.a.d[key]] != N_NAME() || rk(f.ast.rf.d[key]) != RK_DECL() { return 0 }
    let d = rnum(f.ast.rf.d[key])
    if key == first {
        if !fill_permutation(f, d) || has_flag(f, d, DF_COMPTIME()) { return 0 }
    } else if d != rnum(f.ast.rf.d[first]) { return 0 }
    let inner = f.ast.b.d[key]
    if list_len(f.ast, inner) != 1 { return 0 }
    let x = list_at(f.ast, inner, 0)
    if f.ast.b.d[x] != 0 || f.ast.c.d[x] != 0 { return 0 }
    return f.ast.a.d[x]
}

// Only a direct read-only traversal of the core map. The implicit
// conversion to Entries hands each pair to the loop body by value.
fn fill_traversal(f: Front, n: int, seq: int, v: int) -> bool {
    if f.ast.k.d[seq] != N_NAME() || rk(f.ast.rf.d[seq]) != RK_LOCAL() || rnum(f.ast.rf.d[seq]) != v { return false }
    if f.ast.rf.d[n] != ref_make(RK_DECL(), lang_of(f, LANG_ITER())) || (f.ast.cv.d[seq] & 4294967295) != CV_ITER() { return false }
    let it = ty_head(f.ty, f.ast.cv.d[seq] >> 32)
    if f.ty.kind.d[it] != K_NOM() { return false }
    let d = f.ty.a.d[it]
    return in_module(f, d, "map") && name_is(f.nm, f.de.name.d[d], "Entries")
}

// A bijection of all keys cannot affect equality. In a local table
// we can use its argument as the key if every operation agrees and
// every observation of the key can recover the original value.
// Even indexing is excluded: on a miss it can
// include the key in a diagnostic. Check the entire remaining scope.
fn fill_uses(f: Front, mut w: Ints, mut calls: Ints, act: int, block: int, start: int, v: int) {
    let list = f.ast.a.d[block]
    let base = w.n
    let before = calls.n
    mut walks = false
    // Bound the scan even for a generated block with many local maps.
    if list_len(f.ast, list) - start > 4096 { return }
    mut left = 4096
    kid(w, f.ast.b.d[block])
    for i in irange(start, list_len(f.ast, list)) { kid(w, list_at(f.ast, list, i)) }
    mut ok = true
    while w.n > base && ok {
        if left <= 0 || w.n - base > left { ok = false ; break }
        left -= 1
        let n = ints_pop(w)
        let k = f.ast.k.d[n]
        let rf = f.ast.rf.d[n]
        if k == N_NAME() {
            if rk(rf) == RK_LOCAL() && rnum(rf) == v { ok = false }
        } else if k == N_CALL() && rk(rf) == RK_METHOD() && f.ast.k.d[callee(f, n)] == N_FIELD() && task_name(f, f.ast.a.d[callee(f, n)], v) {
            let key = fill_access(f, n)
            if key < 0 { continue }
            if key == 0 { ok = false ; break }
            ints_push(calls, act)
            ints_push(calls, key)
            ints_push(calls, key)
            kid_list(f.ast, w, f.ast.b.d[n])
        } else if k == N_CLOSURE() || k == N_SPAWN() || k == N_SCOPE() || k == N_REDUCE() || k == N_TLET() ||
                  k == N_ATTEMPT() || k == N_QUANT() || k == N_DEFER() || k == N_HOLE() { ok = false }
        else {
            if k == N_FOR() {
                let seq = f.ast.b.d[n]
                if !serial_loop(f.ast, f.ast.d.d[n]) { ok = false ; break }
                if fill_traversal(f, n, seq, v) {
                    walks = true
                    ints_push(calls, act)
                    ints_push(calls, n)
                    ints_push(calls, 0)
                    kid(w, f.ast.a.d[n])
                    kid(w, f.ast.c.d[n])
                    continue
                }
                if rk(rf) == RK_BUILTIN() || f.ast.k.d[seq] != N_RANGE() || f.ast.cv.d[seq] != 0 { ok = false }
            }
            if (k == N_LOOP() || k == N_WHILE()) && !serial_loop(f.ast, f.ast.b.d[n]) { ok = false }
            kids(f.ast, w, n)
        }
    }
    w.n = base
    if !ok { calls.n = before ; return }
    if walks {
        if !fill_walks(f, calls, before) { calls.n = before }
        return
    }
    if calls.n > before {
        fill_chain(f, w, calls, before, list, start)
        if calls.d[before + 1] == calls.d[before + 2] { calls.n = before }
    }
}

// With a traversal, remove at most one call of the same proven
// permutation. Keep that call for each loop, to restore its keys.
fn fill_walks(f: Front, mut calls: Ints, before: int) -> bool {
    mut at = before + 2
    while at < calls.n && calls.d[at] == 0 { at += 3 }
    if at >= calls.n { return false }
    let first = calls.d[at]
    if f.ast.k.d[first] != N_CALL() { return false }
    mut i = before + 2
    while i < calls.n {
        if calls.d[i] == 0 {
            calls.d[i] = first
        } else {
            let input = fill_input(f, calls.d[i], first, 0)
            if input == 0 { return false }
            calls.d[i] = input
        }
        i += 3
    }
    return true
}

// Give the pattern a fresh pair. The map and its iterator keep the
// private key, even if the body visits the map again.
fn fill_pair(mut f: Front, mut g: Low, n: int, q: int) -> int {
    let key = private_key(g, n)
    if key == n { return q }
    let at = g.m.pos
    g.m.pos = n
    let x = val1(g, place_part(g, q, 0))
    let y = place_part(g, q, 1)
    let k = call_with(f, g, rnum(f.ast.rf.d[key]), 0, x, TY_INT(), 0, 0)
    g.m.pos = at
    return place_val(g, val2(g, part(g, k, 0), y), g.s.pl.row.d[q], g.s.pl.ty.d[q])
}

// Check every use before removing a common step. Each successful
// step descends in the AST. Stop at the first differing expression.
fn fill_chain(f: Front, mut w: Ints, mut calls: Ints, before: int, list: int, start: int) {
    let base = w.n
    while true {
        let first = calls.d[before + 2]
        let fixed = fill_operand(f, first, list, start)
        mut i = before + 2
        while i < calls.n {
            let input = fill_input(f, calls.d[i], first, fixed)
            if input == 0 { w.n = base ; return }
            ints_push(w, input)
            i += 3
        }
        for j in irange(0, w.n - base) { calls.d[before + 2 + 3 * j] = w.d[base + j] }
        w.n = base
    }
}

fn private_key(g: Low, n: int) -> int {
    mut i = g.s.lp.keys.n
    while i > 0 {
        i -= 3
        if g.s.lp.keys.d[i] == g.s.act && g.s.lp.keys.d[i + 1] == n { return g.s.lp.keys.d[i + 2] }
    }
    return n
}

// Keep every insert, its checks, order and lifetime. Reserve only
// for a fresh local with a proven key span or distinct count.
fn fill_map(mut f: Front, mut g: Low, n: int, outer: int, block: int, start: int) -> bool {
    if f.ast.k.d[n] != N_LET() || f.ast.d.d[n] != 0 || f.ast.k.d[outer] != N_FOR() || g.s.ext.consts.run == 1 { return false }
    let p = f.ast.a.d[n]
    let src = f.ast.c.d[n]
    if f.ast.k.d[p] != P_BIND() || f.ast.b.d[p] != 0 || rk(f.ast.rf.d[p]) != RK_LOCAL() { return false }
    if src == 0 || f.ast.k.d[src] != N_CALL() || rk(f.ast.rf.d[src]) != RK_DECL() || f.ast.cv.d[src] != 0 { return false }
    let ty = ty_of(f, g, src)
    if !of_lang(f, ty, LANG_MAP()) || ty_arg(f, ty, 0) != TY_INT() || ty_arg(f, ty, 1) != TY_INT() { return false }
    let ctor = rnum(f.ast.rf.d[src])
    if ctor == 0 || !in_module(f, ctor, "map") { return false }
    let arity = list_len(f.ast, f.ast.b.d[src])
    let fresh = arity == 0 && name_is(f.nm, f.de.name.d[ctor], "new")
    if !fresh && (arity != 1 || !name_is(f.nm, f.de.name.d[ctor], "with_capacity")) { return false }
    if method_find(f, ty, f.de.name.d[ctor], g.s.out) != 1 || ctor != g.s.out.d[0] { return false }
    let dest = rnum(f.ast.rf.d[p])
    if f.lo.mu.d[dest] == 0 || cty(f, g, f.lo.ty.d[dest]) != ty { return false }
    // Changing the representation of private keys is independent
    // of the size hint. Never reduce an explicit capacity.
    fill_uses(f, g.s.fa.w, g.s.lp.keys, g.s.act, block, start, dest)
    let index = turned_range(f, g, outer)
    if index < 0 { return false }
    let r = f.ast.b.d[outer]
    let zero = f.ast.a.d[r]
    let end = f.ast.b.d[r]
    if f.ast.k.d[zero] != N_INT() || f.ast.a.d[zero] != 0 || !fill_int(f, g, end, index) { return false }
    if !fresh {
        // Preserve the argument and its check. It must be the same
        // immutable local as the loop bound, without a conversion.
        let arg = list_at(f.ast, f.ast.b.d[src], 0)
        let x = f.ast.a.d[arg]
        if f.ast.b.d[arg] != 0 || f.ast.c.d[arg] != 0 || !task_local(f, end) || !task_name(f, x, rnum(f.ast.rf.d[end])) { return false }
    }
    let proof = fill_put(f, g, only_statement(f, f.ast.c.d[outer]), dest, index)
    if proof == 0 || !fresh && proof > 0 { return false }
    let bits = if proof < 0 { 64 } else { proof }
    let limit = 1 << min2(31, bits)
    // The low 64 - bits are constant throughout the loop. Skip
    // them from the start to avoid rebuilding a half-full index.
    let name = if !fresh { "with_capacity_and_span" } else if proof < 0 { "with_span" } else if bits < 64 { "with_bits" } else { "with_capacity" }
    if method_find(f, ty, name_of_str(f.nm, name), g.s.out) != 1 { return false }
    let d = g.s.out.d[0]
    let args = g.s.out.d[1]
    if !in_module(f, d, "map") { return false }
    g.m.pos = src
    let size = part(g, ex(f, g, end), 0)
    // Exclude negative ends from automatic reservations. The
    // explicit constructor still checks its original argument.
    let bound = if fresh { choose(g, icmp(g, C_ULE(), T_I64(), size, num(g, limit)), size, num(g, 0)) } else { size }
    let hint = if proof < 0 { val1(g, num(g, 0 - proof)) } else if bits < 64 { val1(g, num(g, 64 - bits)) } else { 0 }
    let v = call_with(f, g, d, args, val1(g, bound), TY_INT(), hint, TY_INT())
    if g.dead == 0 { var_bind_new(f, g, dest, v, ty, f.lo.mu.d[dest], n) }
    return true
}
