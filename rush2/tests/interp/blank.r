// What the strict interpreter says about bytes that were never written, tested on every form of every operation: when
// blank bits of the operands change, no bit of the result may change that is not blank. For operations that only move or
// mask bits it says exactly that much: every blank bit of the result does change sooner or later.
//   blank FILE.rir ROUNDS
// The functions of the file are tested in the same way (memory, calls, phis), exactly if the name begins with `exact`.
// The result of a function is its last instruction that has one.

struct Blank {
    m: Ir, vm: Vm,
    seed: i64_buf,
    v: Ints, mask: Ints,                // words of the arguments, their blank bits
    ty: Ints,                           // type of the argument that a word belongs to
    r: i64_buf,                         // result: two words, their blank bits, everything that has changed in them
    forms: int, exact: int, runs: int, bad: int,
    o: Bytes
}

fn main() -> int {
    mut t = Blank {
        m: ir_new(), vm: vm_new(ir_new()), seed: i64_buf(1), v: ints_new(16), mask: ints_new(16), ty: ints_new(16), r: i64_buf(8),
        forms: 0, exact: 0, runs: 0, bad: 0, o: bytes_new(4096)
    }
    read_ir(t.m, read_file(io_arg(0)))
    let given = t.m.fun.n
    if t.m.bad == 0 { bl_forms(t.m) }
    if t.m.bad == 0 { verify_ir(t.m) }
    if t.m.bad != 0 {
        write_out(2, t.m.msg)
        return 1
    }
    vm_strict(t.vm, t.m, true)
    // The runs below are rounds that share the memory of this one
    if vm_run(t.vm, t.m, fun_find(t.m, name_of_str(t.m.names, "no_known"))) != 0 || t.vm.ret[0] != 80 { return 1 }
    let rounds = int_of(io_arg(1))
    mut f = 0
    while f < t.m.fun.n {
        if !bl_starts(t.m, t.m.fun.name[f], "no_") { bl_function(t, f, bl_last(t.m, f), rounds, f < given) }
        f += 1
    }
    put_int(t.o, t.forms)
    put_str(t.o, " forms, ")
    put_int(t.o, t.exact)
    put_str(t.o, " of them exact, ")
    put_int(t.o, t.bad)
    put_str(t.o, " WRONG")
    put(t.o, 10)
    write_out(1, t.o)
    return if t.bad == 0 { 0 } else { 1 }
}

fn int_of(s: str) -> int {
    mut x = 0
    for i in irange(0, len(s)) { x = x * 10 + s[i] - 48 }
    return x
}

fn bl_starts(m: Ir, name: int, s: str) -> bool {
    if m.names.size.d[name] < len(s) { return false }
    for i in irange(0, len(s)) {
        if m.names.text.d[m.names.start.d[name] + i] != s[i] { return false }
    }
    return true
}

// ---- a function for every form --------------------------------------------------------------------------------------------
fn bl_forms(mut m: Ir) {
    mut op = O_ADD()
    while op < O_LAST() {
        let scalar = op < O_LOAD()
        if m.ops.shape[op] >= SH_UN() && m.ops.shape[op] <= SH_TER() && (scalar || op >= O_VSPLAT()) {
            mut ty = T_I32()
            while ty <= T_V() {
                bl_kinds(m, op, ty)
                ty += 1
            }
        }
        op += 1
    }
}

fn bl_kinds(mut m: Ir, op: int, ty: int) {
    if op == O_ICMP() || op == O_FCMP() {
        for k in irange(0, 10) {
            for of in irange(T_I32(), T_F64() + 1) { if op == O_ICMP() || k < C_ULT() { bl_form(m, op, ty, 0, k + (of << 8), 0) } }
        }
    } else if (op >= O_SITOF() && op <= O_FTOUI()) || op == O_BITS() {
        for of in irange(T_I32(), T_F64() + 1) { bl_form(m, op, ty, 0, of, 0) }
    } else if op >= O_VSPLAT() {
        for k in irange(0, 4) {
            mut x = 0
            while x == 0 || (x <= 64 && (m.ops.flags[op] & OF_X()) != 0) {
                bl_form(m, op, ty, x, k, 0)
                x += if x < 4 || x == 7 || x == 15 || x == 31 { 1 } else { 3 }
            }
            // The source of the upper half may be missing
            if op == O_VXTN() || op == O_VFCUT() || (op >= O_VSQXTN() && op <= O_VSQXTUN()) { bl_form(m, op, ty, 0, k, 1) }
        }
    } else { bl_form(m, op, ty, 0, 0, 0) }
}

// func (...) { b0: %v = op ...; ret } when the operation exists in this form; the last `without` operands are missing
fn bl_form(mut m: Ir, op: int, ty: int, x: int, k: int, without: int) {
    let v = ins_free(m, op, ty, 0 - 1, 0 - 1, 0 - 1, x, k)
    let n = m.ops.shape[op] - without
    let types = m.pool.n
    mut i = 0
    while i < n {
        let want = want_type(m, v, i)
        let t = if want != 0 { want } else { T_I64() }
        ints_push(m.pool, t)
        set_use(m, v, i, ins_free(m, O_PARAM(), t, 0 - 1, 0 - 1, 0 - 1, i, 0))
        i += 1
    }
    if !(if op >= O_VSPLAT() { vm_check_vector(m, v) } else { vm_check_number(op, ty, k) }) { return }
    fun_new(m, name_of_str(m.names, "form"), types, n, types, 0, 0)
    m.cur = blk_new(m)
    blk_place(m, m.cur)
    i = 0
    while i < n {
        ins_link_last(m, use_at(m, v, i), m.cur)
        i += 1
    }
    ins_link_last(m, v, m.cur)
    emit(m, O_RET(), T_NONE(), m.pool.n, 0, 0 - 1, 0, 0)
}

fn bl_last(m: Ir, f: int) -> int {
    mut v = m.blk.last[m.fun.last[f]]
    while v >= 0 && m.ins.ty[v] == T_NONE() { v = m.ins.pv[v] }
    return v
}

// Operations that only move or mask bits. A count, a condition or a place in a table has to be known for that
fn bl_is_exact(t: Blank, v: int) -> bool {
    let op = t.m.ins.op[v]
    if op >= O_SHL() && op <= O_ROR() { return t.mask.d[1] == 0 }
    if op == O_SELECT() { return t.mask.d[0] == 0 }
    if op == O_VTBL() { return bor(t.mask.d[2], t.mask.d[3]) == 0 }
    return (op >= O_AND() && op <= O_XOR()) || op == O_NOT() || op == O_BSWAP() || op == O_RBIT() || (op >= O_SEXT8() && op <= O_TRUNC()) || op == O_BITS()
        || (op >= O_VSPLAT() && op <= O_VINS()) || (op >= O_VAND() && op <= O_VSAR()) || (op >= O_VZIP1() && op <= O_VREV()) || (op >= O_VEXTQ() && op <= O_VSHRN())
}

// ---- the test of one function -------------------------------------------------------------------------------------------------
fn bl_random(mut t: Blank) -> int {
    t.seed[0] = t.seed[0] * 6364136223846793005 + 1442695040888963407
    let x = t.seed[0]
    return (x ^ vm_lsr(x, 31)) * 7046029254386353131 ^ vm_lsr(x, 17)
}
fn bl_pick(mut t: Blank, n: int) -> int { return vm_lsr(bl_random(t), 8) % n }

fn bl_value(mut t: Blank) -> int {
    let how = bl_pick(t, 8)
    if how < 2 { return bl_random(t) }
    if how == 2 { return bl_pick(t, 9) - 4 }
    if how == 3 { return 0 - bl_pick(t, 2) }
    if how == 4 { return 4602678819172646912 + (bl_pick(t, 4096) << 46) }                          // numbers near 1
    if how == 5 { return (1056964608 + (bl_pick(t, 4096) << 14)) * 4294967297 }                    // the same, twice in f32
    mut x = 0
    for i in irange(0, 8) { x = (x << 8) + (if how == 6 { bl_pick(t, 3) * 127 } else { bl_pick(t, 2) * 255 }) }
    return x
}

fn bl_mask(mut t: Blank, whole: bool) -> int {
    let how = bl_pick(t, 8)
    if how < 2 { return 0 }
    if how == 2 { return 0 - 1 }
    if how == 3 { return 4294967295 << (32 * bl_pick(t, 2)) }
    if how >= 6 || whole {
        mut x = 0
        for i in irange(0, 8) { x = (x << 8) + bl_pick(t, 2) * 255 }
        return x
    }
    if how == 4 { return 1 << bl_pick(t, 64) }
    return bl_random(t) & bl_random(t) & bl_random(t)
}

// As a register keeps a number of this type
fn bl_as(ty: int, x: int) -> int { return if ty == T_F32() { vm_u32(x) } else { vm_fit(ty, x) } }

fn bl_words(mut t: Blank, f: int) {
    t.ty.n = 0
    mut i = 0
    while i < t.m.fun.nparams[f] {
        let ty = t.m.pool.d[t.m.fun.params[f] + i]
        ints_push(t.ty, ty)
        if ty == T_V() { ints_push(t.ty, ty) }
        i += 1
    }
}

// Runs f with t.vm.args; the bits of t.mask are blank in them
fn bl_run(mut t: Blank, f: int) -> int {
    t.runs += 1
    vm_first_call(t.vm, t.m, f)
    mut i = 0
    while i < t.mask.n {
        t.vm.s.blank.r[1 + i] = t.mask.d[i]
        t.vm.s.blank.from[1 + i] = 0
        i += 1
    }
    if !vm_ready(t.vm, t.m, f) || vm_enter(t.vm.s, t.vm.mem, t.vm.r, t.vm.c, t.m, 0 - 1, f, 0) != VM_GO() { return 2 }
    return vm_go(t.vm, t.m)
}

fn bl_function(mut t: Blank, f: int, v: int, rounds: int, given: bool) {
    bl_words(t, f)
    let words = vm_places(t.m.ins.ty[v])
    let checked = !given && vm_blank_needs(t.m.ins.op[v]) != 0      // saddt and the like
    let named = given && bl_starts(t.m, t.m.fun.name[f], "exact")
    mut exact = named
    t.seed[0] = f
    t.forms += 1
    mut round = 0
    while round < rounds {
        t.v.n = 0
        t.mask.n = 0
        mut any = 0
        for i in irange(0, t.ty.n) {
            ints_push(t.v, bl_as(t.ty.d[i], bl_value(t)))
            ints_push(t.mask, bl_as(t.ty.d[i], bl_mask(t, given)))
            any = bor(any, t.mask.d[i])
        }
        if any == 0 { t.mask.d[0] = bl_as(t.ty.d[0], 0 - 1) }
        let how = bl_try(t, f, 0)
        if checked {
            if how != 2 { bl_wrong(t, f, v, "a check does not look at blank bits") }
        } else if how != 0 {
            bl_wrong(t, f, v, "the function does not run")
            return
        } else {
            let tight = if given { named } else { bl_is_exact(t, v) }
            if tight { exact = true }
            bl_compare(t, f, v, words, tight, if given { 0 } else { bl_cases(t.m.ins.op[v]) })
        }
        if t.bad > 20 { return }
        round += 1
    }
    if exact { t.exact += 1 }
}

// Changes blank bits of the arguments: none (0), all (1), some
fn bl_try(mut t: Blank, f: int, way: int) -> int {
    t.vm.args.n = 0
    for i in irange(0, t.v.n) {
        let turn = if way == 0 { 0 } else if way == 1 { 0 - 1 } else { bl_random(t) }
        ints_push(t.vm.args, bl_as(t.ty.d[i], t.v.d[i] ^ (turn & t.mask.d[i])))
    }
    return bl_run(t, f)
}

// All bits of AND, OR, XOR and BSL are independent. In addition to the
// random runs, try every assignment of 0 or 1 to the unknown inputs of
// each output bit. Complementing both operands together misses e.g.
// (0 | 1) -> (1 | 0). This does not advance the random stream.
fn bl_cases(op: int) -> int {
    if op == O_VBSL() { return 8 }
    if (op >= O_AND() && op <= O_XOR()) || (op >= O_VAND() && op <= O_VXOR()) { return 4 }
    return 0
}

fn bl_case(mut t: Blank, f: int, bits: int) -> int {
    t.vm.args.n = 0
    for i in irange(0, t.v.n) {
        let operand = if t.ty.d[i] == T_V() { i >> 1 } else { i }
        let fill = 0 - ((bits >> operand) & 1)
        let value = bor(t.v.d[i] & ~t.mask.d[i], fill & t.mask.d[i])
        ints_push(t.vm.args, bl_as(t.ty.d[i], value))
    }
    return bl_run(t, f)
}

fn bl_compare(mut t: Blank, f: int, v: int, words: int, tight: bool, cases: int) {
    let at = t.v.n + 1 + t.vm.c.place.d[v]          // the first frame holds the arguments and place 0
    for i in irange(0, words) {
        t.r[i] = t.vm.r[at + i]
        t.r[2 + i] = t.vm.s.blank.r[at + i]
        t.r[4 + i] = 0
    }
    mut way = 1
    let samples = if tight { 40 } else { 12 }
    while way < samples + cases {
        let status = if way < samples { bl_try(t, f, way) } else { bl_case(t, f, way - samples) }
        if status != 0 {
            bl_wrong(t, f, v, "the function does not run")
            return
        }
        for i in irange(0, words) {
            t.r[4 + i] = bor(t.r[4 + i], t.vm.r[at + i] ^ t.r[i])
            if (t.r[4 + i] & ~t.r[2 + i]) != 0 {
                bl_wrong(t, f, v, "a bit changes that is called known")
                return
            }
        }
        way += 1
    }
    for i in irange(0, words) {
        if tight && t.r[4 + i] != t.r[2 + i] {
            bl_wrong(t, f, v, "a bit is called blank that never changes")
            return
        }
    }
}

fn bl_wrong(mut t: Blank, f: int, v: int, what: str) {
    t.bad += 1
    put_name(t.o, t.m.names, t.m.fun.name[f])
    put_str(t.o, ": ")
    put_str(t.o, what)
    put(t.o, 10)
    put_ins(t.o, t.m, v)
    for i in irange(0, t.v.n) {
        put_str(t.o, "    argument ")
        put_hex(t.o, t.v.d[i], 16)
        put_str(t.o, " blank ")
        put_hex(t.o, t.mask.d[i], 16)
        put(t.o, 10)
    }
    for i in irange(0, 2) {
        put_str(t.o, "    result ")
        put_hex(t.o, t.r[i], 16)
        put_str(t.o, " blank ")
        put_hex(t.o, t.r[2 + i], 16)
        put_str(t.o, " changed ")
        put_hex(t.o, t.r[4 + i], 16)
        put(t.o, 10)
    }
    if t.vm.s.msg.n > 0 {
        put_slice(t.o, t.vm.s.msg.d, 0, t.vm.s.msg.n)
        put(t.o, 10)
        t.vm.s.msg.n = 0
    }
}
