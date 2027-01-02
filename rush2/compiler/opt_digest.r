// Recognise one complete SHA-256 compression as defined by FIPS 180-4.
// Work on scalar SSA before inlining. The names and source language of
// the functions do not participate. Require the exact read-only round
// table, every input, state transition and output, all loop bounds and
// no other effects. The normal caller still computes padding and owns
// both buffers. The kernel reads both in full before writing the state.
//
// Compare the complete table, not a fingerprint. Words are printed here
// in the usual order and stored little-endian in the object.
fn sd_constants(row: int) -> str {
    if row == 0 { return "428a2f9871374491b5c0fbcfe9b5dba53956c25b59f111f1923f82a4ab1c5ed5" }
    if row == 1 { return "d807aa9812835b01243185be550c7dc372be5d7480deb1fe9bdc06a7c19bf174" }
    if row == 2 { return "e49b69c1efbe47860fc19dc6240ca1cc2de92c6f4a7484aa5cb0a9dc76f988da" }
    if row == 3 { return "983e5152a831c66db00327c8bf597fc7c6e00bf3d5a7914706ca635114292967" }
    if row == 4 { return "27b70a852e1b21384d2c6dfc53380d13650a7354766a0abb81c2c92e92722c85" }
    if row == 5 { return "a2bfe8a1a81a664bc24b8b70c76c51a3d192e819d6990624f40e3585106aa070" }
    if row == 6 { return "19a4c1161e376c082748774c34b0bcb5391c0cb34ed8aa4a5b9cca4f682e6ff3" }
    return "748f82ee78a5636f84c878148cc7020890befffaa4506cebbef9a3f7c67178f2"
}

fn sd_table(m: Ir, o: Opt, v: int) -> bool {
    let d = dat_find(m, o, m.ins.x[v])
    if d < 0 || m.dat.mode.d[d] != 0 || m.dat.nrel.d[d] != 0 || m.dat.size.d[d] != 256 { return false }
    for i in irange(0, 8) {
        let row = sd_constants(i)
        for j in irange(0, 32) {
            let b = m.bytes.d[m.dat.start.d[d] + 32 * i + (j ^ 3)]
            if row[2 * j] != hex_digit(b >> 4) || row[2 * j + 1] != hex_digit(b & 15) { return false }
        }
    }
    return true
}

// Each part accounts for every memory operation. All other operations
// in these blocks are total, ordinary integer operations.
fn sd_scalar(op: int) -> bool {
    if op == O_PHI() || op == O_ICMP() || op == O_ADD() || op == O_ROR() || op == O_SHR() { return true }
    return op == O_XOR() || op == O_AND() || op == O_NOT() || op == O_BSWAP() || op == O_TRUNC()
}

fn sd_effects(m: Ir, b: int, reads: int, writes: int) -> bool {
    mut loads = 0
    mut stores = 0
    mut v = m.blk.first[b]
    while v != m.blk.last[b] {
        let op = m.ins.op[v]
        if op == O_LOAD() || op == O_STORE() {
            if lp_mem_fmt(m, v) != M_U32() || (m.ins.k[v] & (MF_ANY() + MF_FREE())) != 0 { return false }
            if op == O_LOAD() { loads += 1 } else { stores += 1 }
        } else if !sd_scalar(op) { return false }
        v = m.ins.nx[v]
    }
    return loads == reads && stores == writes
}

struct DigestLoop { pre: int, head: int, body: int, next: int, iv: int }

fn sd_loop(m: Ir, pre: int, start: int, limit: int, mut l: DigestLoop) -> bool {
    let enter = m.blk.last[pre]
    if m.ins.op[enter] != O_JMP() { return false }
    l.pre = pre
    l.head = m.ins.b[enter]
    let end = m.blk.last[l.head]
    if m.ins.op[end] != O_BR() || !sd_effects(m, l.head, 0, 0) { return false }
    l.body = m.ins.b[end]
    l.next = m.ins.c[end]
    let back = m.blk.last[l.body]
    if m.ins.op[back] != O_JMP() || m.ins.b[back] != l.head { return false }
    let test = m.ins.a[end]
    if m.ins.op[test] != O_ICMP() || m.ins.k[test] != C_LT() + (T_I64() << 8) || !lp_const_is(m, m.ins.b[test], limit) { return false }
    l.iv = m.ins.a[test]
    if !lp_is_phi(m, l.iv) || m.ins.blk[l.iv] != l.head || m.ins.b[l.iv] != 2 || !lp_const_is(m, lp_phi_of(m, l.iv, pre), start) { return false }
    let step = lp_phi_of(m, l.iv, l.body)
    return step >= 0 && m.ins.op[step] == O_ADD() && m.ins.a[step] == l.iv && lp_const_is(m, m.ins.b[step], 1)
}

fn sd_access(m: Ir, b: int, op: int, base: int, index: int, off: int) -> int {
    mut v = m.blk.first[b]
    while v >= 0 {
        if m.ins.op[v] == op && m.ins.a[v] == base && m.ins.b[v] == index && m.ins.x[v] == off {
            if index < 0 || lp_mem_scale(m, v) == 2 { return v }
        }
        v = m.ins.nx[v]
    }
    return 0 - 1
}

fn sd_put(m: Ir, b: int, base: int, i: int, off: int, val: int) -> bool {
    let v = sd_access(m, b, O_STORE(), base, i, off)
    return v >= 0 && val >= 0 && m.ins.c[v] == val
}

// A missing expression is -1. It cannot participate in any match.
fn sd_un(m: Ir, b: int, op: int, x: int, shift: int) -> int {
    if x < 0 { return 0 - 1 }
    mut v = m.blk.first[b]
    while v >= 0 {
        if m.ins.op[v] == op && m.ins.ty[v] == T_I32() && m.ins.a[v] == x {
            if shift < 0 || lp_const_is(m, m.ins.b[v], shift) { return v }
        }
        v = m.ins.nx[v]
    }
    return 0 - 1
}

fn sd_pair(m: Ir, b: int, op: int, x: int, y: int) -> int {
    if x < 0 || y < 0 { return 0 - 1 }
    mut v = m.blk.first[b]
    while v >= 0 {
        if m.ins.op[v] == op && m.ins.ty[v] == T_I32() && has_operands(m, v, x, y) { return v }
        v = m.ins.nx[v]
    }
    return 0 - 1
}

fn sd_sum(m: Ir, b: int, x: int, y: int) -> int { return sd_pair(m, b, O_ADD(), x, y) }
fn sd_xor(m: Ir, b: int, x: int, y: int) -> int { return sd_pair(m, b, O_XOR(), x, y) }
fn sd_and(m: Ir, b: int, x: int, y: int) -> int { return sd_pair(m, b, O_AND(), x, y) }

fn sd_sigma(m: Ir, b: int, x: int, p: int, q: int, last: int, r: int) -> int {
    let s = sd_xor(m, b, sd_un(m, b, O_ROR(), x, p), sd_un(m, b, O_ROR(), x, q))
    return sd_xor(m, b, s, sd_un(m, b, last, x, r))
}

fn sd_input(m: Ir, l: DigestLoop, data: int, w: int) -> bool {
    if !sd_effects(m, l.body, 1, 1) || !sd_effects(m, l.next, 0, 0) { return false }
    mut x = sd_access(m, l.body, O_LOAD(), data, l.iv, 0)
    if x < 0 { return false }
    if m.ins.ty[x] == T_I64() { x = sd_un(m, l.body, O_TRUNC(), x, 0 - 1) }
    return sd_put(m, l.body, w, l.iv, 0, sd_un(m, l.body, O_BSWAP(), x, 0 - 1))
}

fn sd_schedule(m: Ir, l: DigestLoop, w: int) -> bool {
    let b = l.body
    if !sd_effects(m, b, 4, 1) || !sd_effects(m, l.next, 8, 0) { return false }
    let x = sd_access(m, b, O_LOAD(), w, l.iv, 0 - 60)
    let y = sd_access(m, b, O_LOAD(), w, l.iv, 0 - 8)
    let a = sd_sum(m, b, sd_access(m, b, O_LOAD(), w, l.iv, 0 - 64), sd_sigma(m, b, x, 7, 18, O_SHR(), 3))
    let c = sd_sum(m, b, a, sd_access(m, b, O_LOAD(), w, l.iv, 0 - 28))
    return sd_put(m, b, w, l.iv, 0, sd_sum(m, b, c, sd_sigma(m, b, y, 17, 19, O_SHR(), 10)))
}

// Bind by the original load address, not the order of the phis. Each
// final word must come from the corresponding phi at the loop exit.
fn sd_words(m: Ir, l: DigestLoop, state: int, out: int, mut words: Ints) -> bool {
    if !sd_effects(m, l.body, 2, 0) || !sd_effects(m, l.next, 0, 8) { return false }
    for i in irange(0, 8) {
        let start = sd_access(m, l.pre, O_LOAD(), state, 0 - 1, 4 * i)
        if start < 0 { return false }
        mut p = m.blk.first[l.head]
        while lp_is_phi(m, p) {
            if lp_phi_of(m, p, l.pre) == start { break }
            p = m.ins.nx[p]
        }
        if !lp_is_phi(m, p) || m.ins.ty[p] != T_I32() || m.ins.b[p] != 2 { return false }
        if !sd_put(m, l.next, out, 0 - 1, 4 * i, p) { return false }
        if i != 0 && i != 4 && lp_phi_of(m, p, l.body) != words.d[i - 1] { return false }
        ints_push(words, p)
    }
    return true
}

fn sd_round(m: Ir, l: DigestLoop, w: int, table: int, words: Ints) -> bool {
    let b = l.body
    let x = words.d[4]
    let y = words.d[5]
    let z = words.d[6]
    let ch = sd_xor(m, b, sd_and(m, b, x, y), sd_and(m, b, sd_un(m, b, O_NOT(), x, 0 - 1), z))
    let hi = sd_sum(m, b, words.d[7], sd_sigma(m, b, x, 6, 11, O_ROR(), 25))
    let k = sd_access(m, b, O_LOAD(), table, l.iv, 0)
    let t = sd_sum(m, b, sd_sum(m, b, sd_sum(m, b, hi, ch), k), sd_access(m, b, O_LOAD(), w, l.iv, 0))
    let next = sd_sum(m, b, words.d[3], t)
    if next < 0 || lp_phi_of(m, x, b) != next { return false }
    let a = words.d[0]
    let second = words.d[1]
    let third = words.d[2]
    let pair = sd_xor(m, b, sd_and(m, b, a, second), sd_and(m, b, a, third))
    let maj = sd_xor(m, b, pair, sd_and(m, b, second, third))
    let lo = sd_sigma(m, b, a, 2, 13, O_ROR(), 22)
    let sum = lp_phi_of(m, a, b)
    // Addition of words is modulo 2^32, so both associations agree.
    return sum >= 0 && (sum == sd_sum(m, b, sd_sum(m, b, t, lo), maj) || sum == sd_sum(m, b, t, sd_sum(m, b, lo, maj)))
}

fn sd_feed(m: Ir, l: DigestLoop, state: int, out: int) -> bool {
    let b = l.body
    if !sd_effects(m, b, 2, 1) || m.blk.first[l.next] != m.blk.last[l.next] || m.ins.op[m.blk.last[l.next]] != O_RET() { return false }
    let x = sd_access(m, b, O_LOAD(), state, l.iv, 0)
    let y = sd_access(m, b, O_LOAD(), out, l.iv, 0)
    return sd_put(m, b, state, l.iv, 0, sd_sum(m, b, x, y))
}

fn sd_match(m: Ir, o: Opt, f: int, data: int, state: int) -> bool {
    let entry = m.fun.first[f]
    mut w = 0 - 1
    mut out = 0 - 1
    mut table = 0 - 1
    mut v = m.blk.first[entry]
    while v != m.blk.last[entry] {
        let op = m.ins.op[v]
        if op == O_SLOT() {
            if m.ins.x[v] == 256 && w < 0 { w = v }
            else if m.ins.x[v] == 32 && out < 0 { out = v }
            else { return false }
        } else if op == O_ADDR() && table < 0 { table = v }
        else if op == O_STORE() {
            // Only initialisation of the private schedule may be dropped.
            if w < 0 || m.ins.a[v] != w || m.ins.b[v] >= 0 || lp_mem_fmt(m, v) != M_I64() { return false }
            if m.ins.x[v] < 0 || m.ins.x[v] > 248 || !lp_const_is(m, m.ins.c[v], 0) { return false }
        } else if op != O_CONST() && v != data && v != state { return false }
        v = m.ins.nx[v]
    }
    if w < 0 || out < 0 || table < 0 || !sd_table(m, o, table) { return false }
    mut l = DigestLoop { pre: 0, head: 0, body: 0, next: 0, iv: 0 }
    if !sd_loop(m, entry, 0, 16, l) || !sd_input(m, l, data, w) { return false }
    if !sd_loop(m, l.next, 16, 64, l) || !sd_schedule(m, l, w) { return false }
    mut words = ints_new(8)
    if !sd_loop(m, l.next, 0, 64, l) || !sd_words(m, l, state, out, words) || !sd_round(m, l, w, table, words) { return false }
    return sd_loop(m, l.next, 0, 8, l) && sd_feed(m, l, state, out)
}

fn digest_block(mut m: Ir, o: Opt, f: int) -> bool {
    // Four counted loops with single-block bodies. Nothing left to do
    // before, between or after them except the operations checked above.
    if o.g.order.n != 13 || m.dense != 0 || m.fun.nparams[f] != 2 || m.fun.nrets[f] != 0 { return false }
    mut state = param_row(m, f, 0)
    mut data = param_row(m, f, 1)
    if state < 0 || data < 0 || m.ins.ty[state] != T_I64() || m.ins.ty[data] != T_I64() { return false }
    if !sd_match(m, o, f, data, state) {
        let t = state
        state = data
        data = t
        if !sd_match(m, o, f, data, state) { return false }
    }
    let name = name_of_str(m.names, "rk_sha256_blocks")
    if fun_find(m, name) >= 0 || dat_find(m, o, name) >= 0 { return false }
    m.curfn = f
    m.cur = m.fun.first[f]
    m.pos = m.ins.pos[m.blk.last[m.cur]]
    mut b = m.cur
    while b >= 0 {
        let after = m.blk.nx[b]
        mut v = m.blk.first[b]
        while v >= 0 {
            let nx = m.ins.nx[v]
            if v != state && v != data { ins_remove(m, v) }
            v = nx
        }
        if b != m.cur { blk_unlink(m, b) }
        b = after
    }
    let at = ints_push(m.pool, state)
    ints_push(m.pool, data)
    ints_push(m.pool, ir_const(m, T_I64(), 1))
    emit(m, O_CALLX(), T_NONE(), at, 3, 0 - 1, name, A_TOTAL())
    emit(m, O_RET(), T_NONE(), m.pool.n, 0, 0 - 1, 0, 0)
    return true
}

// Consecutive full blocks in a counted loop. The state is a fresh
// allocation before the loop, so delaying its stores until the last
// block cannot change any input byte. No other effect or live-out.
fn sd_batch(mut m: Ir, mut g: Cfg, r: int) -> bool {
    if g.w.t.count.d[r] != 1 || g.w.t.pre.d[r] < 0 { return false }
    let h = g.w.t.head.d[r]
    let pre = g.w.t.pre.d[r]
    let br = m.blk.last[h]
    if m.ins.op[br] != O_BR() || m.ins.b[br] != h || m.ins.c[br] == h { return false }
    let iv = m.blk.first[h]
    if !lp_is_phi(m, iv) || m.ins.ty[iv] != T_I64() || m.ins.b[iv] != 2 || !lp_const_is(m, lp_phi_of(m, iv, pre), 0) { return false }
    let offset = m.ins.nx[iv]
    if m.ins.op[offset] != O_SHL() || m.ins.a[offset] != iv || !lp_const_is(m, m.ins.b[offset], 6) { return false }
    let ptr = m.ins.nx[offset]
    if m.ins.op[ptr] != O_ADD() || m.ins.b[ptr] != offset { return false }
    let base = m.ins.a[ptr]
    if m.ins.blk[base] == h || m.ins.blk[base] == pre { return false }
    let call = m.ins.nx[ptr]
    if m.ins.op[call] != O_CALLX() || m.ins.b[call] != 3 || m.ins.ty[call] != T_NONE() || !name_is(m.names, m.ins.x[call], "rk_sha256_blocks") { return false }
    let state = use_at(m, call, 0)
    let alloc = m.ins.blk[state]
    if alloc != pre && (n_preds(g, pre) != 1 || pred_at(g, pre, 0) != alloc) { return false }
    if m.ins.blk[base] == alloc || !dominates(g, m.ins.blk[base], alloc) || !rc_more(m, state) || !lp_const_is(m, use_at(m, state, 1), 32) { return false }
    if use_at(m, call, 1) != ptr || !lp_const_is(m, use_at(m, call, 2), 1) { return false }
    let next = m.ins.nx[call]
    if m.ins.op[next] != O_ADD() || m.ins.a[next] != iv || !lp_const_is(m, m.ins.b[next], 1) || lp_phi_of(m, iv, h) != next { return false }
    let cmp = m.ins.nx[next]
    if m.ins.op[cmp] != O_ICMP() || m.ins.k[cmp] != C_LT() + (T_I64() << 8) || m.ins.a[cmp] != next || m.ins.nx[cmp] != br || m.ins.a[br] != cmp { return false }
    let limit = m.ins.b[cmp]
    if m.ins.blk[limit] == h || lp_is_phi(m, m.blk.first[m.ins.c[br]]) { return false }
    lp_far_uses(m, g, r)
    if g.w.z.n != 0 { return false }
    // A rotated loop executes at least once, even for a nonpositive limit.
    let count = put_in(m, call, O_SMAX(), T_I64(), limit, m.ins.b[next], 0, 0)
    set_use(m, call, 1, base)
    set_use(m, call, 2, count)
    lp_settle_branch(m, h, m.ins.c[br], h)
    return true
}
