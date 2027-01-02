// Interpreter of RIR: the judge of the optimiser and of the back ends. What it must do is written in docs/ir.md.
//
//   mut vm = vm_new(m)                    the module must have passed verify_ir
//   let how = vm_run(vm, m, fun)          0 = finished, 1 = a check failed, 2 = the program is wrong, 3 = it has called exit, vm.site = status
//   vm.ret, vm.out, vm.site, vm.msg       results, printed text, the failed check, the message
//
// A module that grows between the runs (constants, consts.r) is told with vm_more, and vm_run_more runs it: what was decoded and the data
// that lies in memory stay.
//
// A function is decoded into rows of eight numbers when it is called for the first time. Values live in one long
// buffer of registers, every call has a frame in it. An i32 is kept sign extended, an f32 as its bits with zeros above,
// a vector takes two places, the low half first. Place 0 of a frame is always 0.
//
// Memory is simulated. Every object (data, slot, block of the heap) has an address range of its own with 2^30 numbers
// between the objects, so no index error reaches another object, and its address is a multiple of the alignment that
// was asked for and of nothing more.
//
// vm_strict adds what a machine cannot notice: reading bytes that were never written, and promises that are not kept:
// `pure`, `reads`, `total`, `noret` of functions and calls, `ro`, `nt`, `any` and `tag` of loads and stores,
// `independent` of loops. It also takes the general way for every operation, which checks the short ways of the loop.
// (`keeps` speaks of registers, which do not exist here.)

// ---- rows of decoded code: operation, result, a, b, x, k, c, value -----------------------------------------------
fn VM_RARE() -> int { return 0 }        // everything vm_rare does; it looks at the instruction itself
fn VM_MOVE() -> int { return 1 }
fn VM_JUMP() -> int { return 2 }        // x = row, k = steps from there to the next jump
fn VM_BACK() -> int { return 3 }        // the same towards an earlier row, where the steps are looked at
fn VM_BRANCH() -> int { return 4 }      // a = condition, x = row if true, k = row if false; result and c = steps of these ways
fn VM_CHK() -> int { return 5 }         // x = site
fn VM_CHKIDX() -> int { return 6 }
fn VM_TAKE() -> int { return 7 }        // x = place in the results of the last call
fn VM_ADD() -> int { return 8 }         // the pairs are i64 and i32
fn VM_ADDW() -> int { return 9 }
fn VM_SUB() -> int { return 10 }
fn VM_SUBW() -> int { return 11 }
fn VM_MUL() -> int { return 12 }
fn VM_MULW() -> int { return 13 }
fn VM_AND() -> int { return 14 }
fn VM_OR() -> int { return 15 }
fn VM_XOR() -> int { return 16 }
fn VM_SHL() -> int { return 17 }        // k = mask of the count
fn VM_SHLW() -> int { return 18 }
fn VM_SAR() -> int { return 19 }
fn VM_SHR() -> int { return 20 }
fn VM_ZEXT() -> int { return 21 }
fn VM_TRUNC() -> int { return 22 }
fn VM_EQ() -> int { return 23 }
fn VM_NE() -> int { return 24 }
fn VM_LT() -> int { return 25 }
fn VM_LE() -> int { return 26 }
fn VM_ULT() -> int { return 27 }
fn VM_ULE() -> int { return 28 }
fn VM_SELECT() -> int { return 29 }     // c = condition
fn VM_LOAD() -> int { return 30 }       // x = offset, k = log2 of scale + (bytes << 8), c = mask of the result
fn VM_STORE() -> int { return 31 }      // result = place of the value, c = mask of the value
fn VM_FLOAT() -> int { return 32 }      // x = operation of host_float
fn VM_FCMP() -> int { return 33 }       // k = bit for every outcome that makes the comparison true

// ---- how a row ends -------------------------------------------------------------------------------------------------
fn VM_NEXT() -> int { return 0 }
fn VM_GO() -> int { return 1 }          // go on at s.pc in the frame s.fp
fn VM_DONE() -> int { return 2 }
fn VM_TRAPPED() -> int { return 3 }
fn VM_WRONG() -> int { return 4 }
fn VM_LEFT() -> int { return 7 }        // rt_proc_exit: the program has ended itself, status in s.site
fn VM_AGAIN() -> int { return 5 }       // something must be made first (s.want), then the same row again
fn VM_CLOSER() -> int { return 0 - 2 }  // call out of a failed root frame, without a callx instruction

fn VM_WANT_CODE() -> int { return 1 }   // s.need = function
fn VM_WANT_REGS() -> int { return 2 }   // s.need = registers

// ---- kinds of objects -----------------------------------------------------------------------------------------------
fn VM_K_NONE() -> int { return 0 }
fn VM_K_DATA() -> int { return 1 }      // number = row in m.dat
fn VM_K_SLOT() -> int { return 2 }      // number = value of the slot
fn VM_K_HEAP() -> int { return 3 }      // number = bytes
fn VM_K_CHUNK() -> int { return 4 }     // number = bytes
fn VM_K_LEFT() -> int { return 5 }      // a slot of a call that has returned
fn VM_K_FREED() -> int { return 6 }
fn VM_K_CODE() -> int { return 7 }
fn VM_K_ENTRY() -> int { return 8 }     // entry of a resource, number = bytes with the private part
fn VM_K_ENDED() -> int { return 9 }     // an entry that was given back

fn VM_MAX_WORDS() -> int { return 1 << 26 }     // 512 MiB of simulated memory
fn VM_MAX_REGS() -> int { return 1 << 26 }
fn VM_MAX_CALLS() -> int { return 400000 }      // what fits on a stack of 8 MiB with small frames

struct VmMem {
    w: i64_buf, used: int, clean: int,  // contents; words in use; words from here on were never used and are zero
    strict: bool, seen: u8_buf,         // strict: a bit for every byte that was written
    gone: u8_buf, gave: bool,           // strict: 1 for every word that was given back to its region; are there any?
    obj: i64_buf, mask: int,            // first address, end, end for writing, distance from an address to its bytes in w
    kind: i64_buf,                      // kind, its number, creation clock, unwind rank for a slot
    heap: int, slots: int,              // the last object of each sort: even numbers for the heap, odd ones for slots
    turn: int,                          // moves addresses that are used again
    part: int, top: int,                // storage of slots: number of the part, next free word
    part_at: Ints, part_end: Ints,
    spare: Ints,                        // freed chunks: object, word, bytes
    limit: int, taken: int,             // bytes of regions
    far: Ints,                          // pieces in the free lists of a region they were not taken from: address, record of that region
    clock: int,                         // calls, objects and rounds of independent loops so far, in all runs
    facts: bool,                        // strict, and the module has loads or stores with ro or tag. For every byte:
    fact_at: i64_buf,                   // per word: zero, negative shared slot, or first of eight byte slots
    fact_next: int,
    wrote: i64_buf,                     //   the clock when it was written last
    marked: i64_buf,                    //   the outermost call that read it with ro, see vm_mark_of
    tagged: i64_buf                     //   the last access with a tag: call << 24, tag << 1, written
}

struct VmCode {
    d: i64_buf, n: int,
    pool: Ints,                         // lists: arguments, constants, slots, cases of a switch
    fun: Ints,                          // eight numbers for a function, see VF_*
    place: Ints,                        // value to its place in the frame, 0 = none
    row: Ints,                          // block to its first row, 0 = not yet
    fix: Ints,                          // numbers in d (or in the pool, as -1 - n) that hold a block instead of a row
    data: Ints,                         // name to the address of its data, 0 = none
    move_to: Ints, move_from: Ints, mark: Ints,
    projs: Ints,                        // further results of calls in this function
    graph: Cfg,
    name: Bytes,                        // of a C function, with a zero behind it
    words: int,                         // size of the frame so far
    v: int,                             // the instruction that is decoded
    plain: bool,                        // strict: no short ways
    facts: bool, blank: bool,           // strict: there are loads or stores with ro or tag; loads with any
    cost: Ints,                         // scratch: steps from a row of this function to the next jump
    loops: Ints,                        // strict: headers of the independent loops of this function, outer ones first
    inside: Ints,                       //   for each of them and each block in order: 1 = the block belongs to the loop
    early: Ints, early_next: Ints,      // strict: value to an access with nt that waits for it, access to the next one
    bad: int, msg: Bytes
}
fn VF_ROW() -> int { return 0 }         // first row, 0 = not decoded
fn VF_WORDS() -> int { return 1 }       // size of a frame
fn VF_CONST() -> int { return 2 }       // pool start and number of (place, value) pairs
fn VF_CONSTS() -> int { return 3 }
fn VF_SLOT() -> int { return 4 }        // pool start and number of (place, value of the slot) pairs
fn VF_SLOTS() -> int { return 5 }
fn VF_COST() -> int { return 6 }        // steps from the first row to the first jump

struct VmLanes { a: i64_buf, b: i64_buf, c: i64_buf, d: i64_buf, w: i64_buf, dot: i64_buf, full: int }

struct VmTurns {
    open: Ints,                         // for each independent loop that runs: the clock when it was entered, when this round began
    key: i64_buf, used: int,            // open addressing: address and loop, 0 = free. Since that loop was entered,
    put: i64_buf, got: i64_buf          //   the clock at the first write and at the first read
}

struct VmBlank {
    on: bool,                           // strict, and the module has loads with any
    r: i64_buf, from: i64_buf,          // for every register: its blank bits, see vm_blank, and the load that met them
    ret: i64_buf,                       // the same two numbers for every result of the last return
    w: i64_buf,                         // operands of an operation: three values, then the blank bits of each
    last: int,                          // the load behind the blank bits that were looked at last
    full: int                           // the load behind the sticky flag if that depends on blank bits, else -1
}

// Tasks whose records are still live: record, VM_T_*, scope, flags
// (1 = detached, 2 = cancelled), parent, inherited deadline, pending
// join. Open scopes hold pairs of effective deadline and scope address.
fn VM_TASK_FIELDS() -> int { return 7 }
struct VmCrew { task: Ints, open: Ints, io: VmSystem, fib: VmFibers, failure: VmFailure, kernel: int, kernel_fp: int, kernel_site: int }

struct VmRun {
    pc: int, fp: int, fun: int,         // where the program stands while the loop is not running
    b: int, c: int,                     // second and third operand of the row that vm_rare works on
    calls: Ints,                        // eight numbers for a call that has not returned, see vm_enter
    ret: i64_buf,                       // results of the last return, two numbers each
    op: i64_buf,                        // operands of host_float
    l: VmLanes,
    want: int, need: int,
    site: int, kind: int,               // the failed check; kind is set when there is no site (13 memory, 14 stack)
    runs: Ints,                         // tasks and pieces of loops that run: VM_RUN numbers for each, see vm_run_begin
    crew: VmCrew,
    regs: Ints, held: Ints,             // while one runs: regions that got memory, shared values that are locked
    home: int, own: int,                // region of the task, 0 = not made yet; the one rt_region_use has named, 0 = none
    steps: int, cost: int,              // steps that are left: rows of code and 16 bytes of a block; those of the row that vm_rare did
    sticky: int,                        // 0 clear, 1 set, 2 not known
    strict: bool,
    call: int,                          // strict: the clock when the running function was called; what it must not touch:
    no_read: int, no_write: int,        //   objects made before these times (0 = everything is allowed)
    total: int,                         //   not 0 = a caller has promised that no check fails
    past: Ints,                         //   the four numbers above for every call that has not returned
    turns: VmTurns, blank: VmBlank,
    out: Bytes, msg: Bytes
}

struct Vm {
    args: Ints,                         // for the next run: arguments, two numbers for a vector
    steps: int, strict: bool,           // steps that are allowed, see VmRun; set strict with vm_strict
    limit: int, tired: bool,            // bytes of regions that are allowed; did the last run end because its steps were used up?
    ret: i64_buf,                       // of the last run: results, two numbers each
    out: Bytes, msg: Bytes,             // what it printed; why the program is wrong
    site: int, kind: int,               // the failed check; kind is set when it has no site (13 memory, 14 stack)
    placed: int, heap: int, used: int,  // data of the module that lies in memory; the last object and the words behind it
    soft: Ints,                         // those of them that a program may change
    s: VmRun, mem: VmMem, c: VmCode, r: i64_buf
}

// ---- integers -----------------------------------------------------------------------------------------------------------
fn vm_s32(x: int) -> int { return (x << 32) >> 32 }
fn vm_u32(x: int) -> int { return x & 4294967295 }
fn vm_fit(ty: int, x: int) -> int { if ty == T_I32() { return (x << 32) >> 32 } ; return x }
fn vm_mask(bits: int) -> int { if bits >= 64 { return 0 - 1 } ; return (1 << bits) - 1 }

fn vm_lsr(x: int, n: int) -> int {
    if n == 0 { return x }
    return (x >> n) & ((1 << (64 - n)) - 1)
}

fn vm_ult(a: int, b: int) -> bool { return (a ^ (1 << 63)) < (b ^ (1 << 63)) }

// Upper half of the product of two unsigned numbers
fn vm_umulh(a: int, b: int) -> int {
    let al = vm_u32(a)
    let ah = vm_lsr(a, 32)
    let bl = vm_u32(b)
    let bh = vm_lsr(b, 32)
    let t = ah * bl + vm_lsr(al * bl, 32)
    let u = al * bh + vm_u32(t)
    return ah * bh + vm_lsr(t, 32) + vm_lsr(u, 32)
}

fn vm_smulh(a: int, b: int) -> int {
    mut h = vm_umulh(a, b)
    if a < 0 { h = h - b }
    if b < 0 { h = h - a }
    return h
}

// Unsigned, b is not 0
fn vm_udiv(a: int, b: int) -> int {
    if b < 0 { return b2i(!vm_ult(a, b)) }
    if a >= 0 { return a / b }
    let q = (vm_lsr(a, 1) / b) << 1
    return q + b2i(!vm_ult(a - q * b, b))
}

fn vm_popcnt(x: int) -> int {
    mut n = 0
    mut y = x
    while y != 0 {
        y = y & (y - 1)
        n += 1
    }
    return n
}

fn vm_clz(x: int) -> int {
    if x == 0 { return 64 }
    mut n = 0
    mut y = x
    while y > 0 {
        y = y << 1
        n += 1
    }
    return n
}

fn vm_ctz(x: int) -> int {
    if x == 0 { return 64 }
    return vm_popcnt((x & (0 - x)) - 1)
}

fn vm_bswap(x: int) -> int {
    mut y = 0
    mut i = 0
    while i < 8 {
        y = (y << 8) + ((x >> (8 * i)) & 255)
        i += 1
    }
    return y
}

fn vm_rbit(x: int) -> int {
    mut y = 0
    mut i = 0
    while i < 64 {
        y = (y << 1) + ((x >> i) & 1)
        i += 1
    }
    return y
}

fn vm_divide(op: int, ty: int, a: int, b: int) -> int {
    let rest = op == O_SREM() || op == O_UREM()
    if b == 0 { return if rest { a } else { 0 } }
    if op == O_SDIV() || op == O_SREM() {
        // The smallest number divided by -1 wraps
        if b == 0 - 1 { return if rest { 0 } else { vm_fit(ty, 0 - a) } }
        return if rest { a % b } else { a / b }
    }
    let x = if ty == T_I32() { vm_u32(a) } else { a }
    let y = if ty == T_I32() { vm_u32(b) } else { b }
    let q = vm_udiv(x, y)
    return vm_fit(ty, if rest { x - q * y } else { q })
}

fn vm_shift(op: int, ty: int, a: int, count: int) -> int {
    let w = if ty == T_I32() { 32 } else { 64 }
    let n = count & (w - 1)
    if op == O_SHL() { return vm_fit(ty, a << n) }
    if op == O_SAR() { return a >> n }
    let x = if w == 32 { vm_u32(a) } else { a }
    if op == O_SHR() || n == 0 { return vm_fit(ty, vm_lsr(x, n)) }
    return vm_fit(ty, bor(vm_lsr(x, n), x << (w - n)))
}

fn vm_int2(op: int, ty: int, a: int, b: int) -> int {
    if op == O_ADD() { return vm_fit(ty, a + b) }
    if op == O_SUB() { return vm_fit(ty, a - b) }
    if op == O_MUL() { return vm_fit(ty, a * b) }
    if op == O_AND() { return a & b }
    if op == O_OR() { return bor(a, b) }
    if op == O_XOR() { return a ^ b }
    if op <= O_ROR() { return vm_shift(op, ty, a, b) }
    if op <= O_UREM() { return vm_divide(op, ty, a, b) }
    if op == O_SMULH() {
        if ty == T_I32() { return (a * b) >> 32 }
        return vm_smulh(a, b)
    }
    if op == O_UMULH() {
        if ty == T_I32() { return (vm_u32(a) * vm_u32(b)) >> 32 }
        return vm_umulh(a, b)
    }
    // Sign extended numbers are in the right order for unsigned comparisons as well
    if op == O_SMIN() { return if a < b { a } else { b } }
    if op == O_SMAX() { return if a > b { a } else { b } }
    if op == O_UMIN() { return if vm_ult(a, b) { a } else { b } }
    return if vm_ult(b, a) { a } else { b }
}

fn vm_int1(op: int, ty: int, a: int) -> int {
    let w = if ty == T_I32() { 32 } else { 64 }
    if op == O_NEG() { return vm_fit(ty, 0 - a) }
    if op == O_NOT() { return ~a }
    if op == O_CLZ() { return if w == 32 { vm_clz(vm_u32(a)) - 32 } else { vm_clz(a) } }
    if op == O_CTZ() { return min2(vm_ctz(a), w) }
    if op == O_POPCNT() { return vm_popcnt(a & vm_mask(w)) }
    if op == O_BSWAP() { return vm_fit(ty, vm_lsr(vm_bswap(a), 64 - w)) }
    if op == O_RBIT() { return vm_fit(ty, vm_lsr(vm_rbit(a), 64 - w)) }
    if op == O_ABS() { return if a < 0 { vm_fit(ty, 0 - a) } else { a } }
    if op == O_SEXT8() { return (a << 56) >> 56 }
    if op == O_SEXT16() { return (a << 48) >> 48 }
    if op == O_ZEXT8() { return a & 255 }
    if op == O_ZEXT16() { return a & 65535 }
    if op == O_ZEXT() { return vm_u32(a) }
    if op == O_TRUNC() { return vm_s32(a) }
    return a                            // sext: an i32 is kept sign extended
}

// Does the exact result of a checked operation fit?
fn vm_fits(op: int, ty: int, a: int, b: int) -> bool {
    if ty == T_I32() {
        let x = if op >= O_UADDT() { vm_u32(a) } else { a }
        let y = if op >= O_UADDT() { vm_u32(b) } else { b }
        if op == O_SADDT() { return vm_s32(x + y) == x + y }
        if op == O_SSUBT() { return vm_s32(x - y) == x - y }
        if op == O_SMULT() { return vm_s32(x * y) == x * y }
        if op == O_USUBT() { return x >= y }
        if op == O_UADDT() { return vm_u32(x + y) == x + y }
        return vm_lsr(x * y, 32) == 0
    }
    if op == O_SADDT() { return ((a ^ (a + b)) & (b ^ (a + b))) >= 0 }
    if op == O_SSUBT() { return ((a ^ b) & (a ^ (a - b))) >= 0 }
    if op == O_SMULT() { return vm_smulh(a, b) == ((a * b) >> 63) }
    if op == O_UADDT() { return !vm_ult(a + b, a) }
    if op == O_USUBT() { return !vm_ult(a, b) }
    return vm_umulh(a, b) == 0
}

fn vm_compare(cond: int, a: int, b: int) -> bool {
    if cond == C_EQ() { return a == b }
    if cond == C_NE() { return a != b }
    if cond == C_LT() { return a < b }
    if cond == C_LE() { return a <= b }
    if cond == C_GT() { return a > b }
    if cond == C_GE() { return a >= b }
    if cond == C_ULT() { return vm_ult(a, b) }
    if cond == C_ULE() { return !vm_ult(b, a) }
    if cond == C_UGT() { return vm_ult(b, a) }
    return !vm_ult(a, b)
}

// ---- floating point ----------------------------------------------------------------------------------------------------
// Number of an operation for host_float
fn vm_float_op(op: int, ty: int) -> int { return (op - O_FADD()) * 2 + b2i(ty == T_F64()) }

// sitof uitof ftosi ftoui
fn vm_convert_op(op: int, int_ty: int, float_ty: int) -> int {
    return 32 + (op - O_SITOF()) * 4 + b2i(float_ty == T_F64()) + 2 * b2i(int_ty == T_I64())
}

// A bit for every outcome of a comparison (0 equal, 1 less, 2 greater, 3 not ordered) that makes the condition true
fn vm_outcomes(cond: int) -> int {
    if cond == C_EQ() { return 1 }
    if cond == C_NE() { return 14 }
    if cond == C_LT() { return 2 }
    if cond == C_LE() { return 3 }
    if cond == C_GT() { return 4 }
    return 5
}

fn vm_float1(mut o: i64_buf, op: int, a: int) -> int {
    o[0] = op
    o[1] = a
    return host_float(o)
}

fn vm_float3(mut o: i64_buf, op: int, a: int, b: int, c: int) -> int {
    o[0] = op
    o[1] = a
    o[2] = b
    o[3] = c
    return host_float(o)
}

fn vm_bf16_of(x: int) -> int {
    let upper = x >> 16
    if (x & 2147483647) > 2139095040 { return bor(upper, 64) }          // NaN stays one, made quiet
    let rest = x & 65535
    if rest > 32768 || (rest == 32768 && (upper & 1) == 1) { return upper + 1 }
    return upper
}

// ---- memory ------------------------------------------------------------------------------------------------------------
fn vm_mem_new() -> VmMem {
    return VmMem {
        w: i64_buf(65536), used: 0, clean: 0, strict: false, seen: u8_buf(16), gone: u8_buf(16), gave: false,
        obj: i64_buf(1024), mask: 255, kind: i64_buf(1024), heap: 0, slots: 0 - 1, turn: 0,
        part: 0, top: 0, part_at: ints_new(16), part_end: ints_new(16),
        spare: ints_new(64), limit: 1 << 62, taken: 0, far: ints_new(16),
        clock: 0, facts: false, fact_at: i64_buf(16), fact_next: 1, wrote: i64_buf(16), marked: i64_buf(16), tagged: i64_buf(16)
    }
}

fn vm_mem_reset(mut mem: VmMem, strict: bool, facts: bool) {
    mem.strict = strict
    mem.facts = facts
    vm_shadows(mem)
    mem.used = 0
    mut i = 0
    while i <= max2(mem.heap, mem.slots) {
        mem.obj[i * 4] = 0
        mem.obj[i * 4 + 1] = 0
        mem.obj[i * 4 + 2] = 0
        mem.kind[i * 4] = VM_K_NONE()
        i += 1
    }
    mem.heap = 0
    mem.slots = 0 - 1
    mem.turn = 0
    mem.part = 0
    mem.part_at.n = 0
    mem.part_end.n = 0
    mem.spare.n = 0
    mem.limit = 1 << 62
    mem.taken = 0
    mem.far.n = 0
    mem.gave = false
    ints_push(mem.part_at, vm_words(mem, 8192))
    ints_push(mem.part_end, 8192)
    mem.top = 0
}

// Everything goes that was made after the object `heap` and the first `used` words
fn vm_mem_back(mut mem: VmMem, heap: int, used: int) {
    // Slots of frames have odd numbers, everything else even ones
    mut i = 1
    while i <= mem.slots {
        vm_close(mem, i, VM_K_NONE())
        i += 2
    }
    i = heap + 2
    while i <= mem.heap {
        vm_close(mem, i, VM_K_NONE())
        i += 2
    }
    mem.heap = heap
    mem.slots = 0 - 1
    mem.turn = 0
    mem.part = 0
    mem.part_at.n = 1
    mem.part_end.n = 1
    mem.top = 0
    mem.spare.n = 0
    mem.taken = 0
    mem.far.n = 0
    mem.gave = false
    mem.used = used
}

// Words of storage; -1 when the simulated memory is full. They are zero, and never written for the strict mode
fn vm_words(mut mem: VmMem, n: int) -> int {
    let at = mem.used
    let end = at + n
    if end > len(mem.w) {
        // Frames and freed chunks count too
        if end > VM_MAX_WORDS() || end * 8 - mem.limit > mem.limit / 2 { return 0 - 1 }
        mut cap = len(mem.w) * 2
        while cap < end { cap = cap * 2 }
        mem.w = wider(mem.w, cap)
        vm_shadows(mem)
    }
    mem.used = end
    vm_wipe(mem, at, min2(end, mem.clean))
    mem.clean = max2(mem.clean, end)
    return at
}

// What the strict mode knows about every byte needs room for every byte. Numbers of the clock never come again, so
// nothing has to be cleared
fn vm_shadows(mut mem: VmMem) {
    let n = len(mem.w)
    if mem.strict && len(mem.seen) < n {
        mut seen = u8_buf(n)
        buf_copy(seen, 0, mem.seen, 0, len(mem.seen))
        mem.seen = seen
        mut gone = u8_buf(n)
        buf_copy(gone, 0, mem.gone, 0, len(mem.gone))
        mem.gone = gone
    }
    if mem.facts && len(mem.fact_at) < n { mem.fact_at = wider(mem.fact_at, n) }
}

// Whole-word accesses share a record until the first partial access.
// Splitting preserves the history of every byte, including untouched ones.
fn vm_fact_slot(mut mem: VmMem, i: int, remaining: int) -> int {
    let word = i >> 3
    let old = mem.fact_at[word]
    if old > 0 { return old + (i & 7) }
    let whole = (i & 7) == 0 && remaining >= 8
    if whole && old < 0 { return old }
    let base = mem.fact_next
    mem.fact_next += if whole { 1 } else { 8 }
    if mem.fact_next > len(mem.wrote) {
        let size = 2 * len(mem.wrote)
        mem.wrote = wider(mem.wrote, size)
        mem.marked = wider(mem.marked, size)
        mem.tagged = wider(mem.tagged, size)
    }
    if whole {
        mem.fact_at[word] = 0 - base
        return 0 - base
    }
    if old < 0 {
        mut j = base
        while j < base + 8 {
            mem.wrote[j] = mem.wrote[0 - old]
            mem.marked[j] = mem.marked[0 - old]
            mem.tagged[j] = mem.tagged[0 - old]
            j += 1
        }
    }
    mem.fact_at[word] = base
    return base + (i & 7)
}

fn vm_wipe(mut mem: VmMem, from: int, to: int) {
    mut i = from
    while i < to {
        mem.w[i] = 0
        i += 1
    }
    if mem.strict {
        i = from
        while i < to {
            mem.seen[i] = 0
            mem.gone[i] = 0
            i += 1
        }
    }
}

fn vm_table(mut mem: VmMem, id: int) {
    if id <= mem.mask { return }
    let n = (mem.mask + 1) * 2
    mem.obj = wider(mem.obj, n * 4)
    mem.kind = wider(mem.kind, n * 4)
    mem.mask = n - 1
}

// Gives an object its addresses: a multiple of `align` and not of twice as much, so nobody relies on more
fn vm_object(mut mem: VmMem, id: int, word: int, bytes: int, align: int, writable: bool) -> int {
    let low = if align < 4096 { 4096 + align } else { align }
    let turn = if low + bytes < 2097152 { (mem.turn & 255) << 21 } else { 0 }
    let p = (id << 30) + low + turn
    mem.obj[id * 4] = p
    mem.obj[id * 4 + 1] = p + bytes
    mem.obj[id * 4 + 2] = if writable { p + bytes } else { 0 }
    mem.obj[id * 4 + 3] = word * 8 + (p & 7) - p
    return p
}

fn vm_kind(mut mem: VmMem, id: int, kind: int, number: int) {
    mem.clock += 1
    mem.kind[id * 4] = kind
    mem.kind[id * 4 + 1] = number
    mem.kind[id * 4 + 2] = mem.clock
}

// Nobody may use the object from now on
fn vm_close(mut mem: VmMem, id: int, kind: int) {
    mem.obj[id * 4] = 0
    mem.obj[id * 4 + 1] = 0
    mem.obj[id * 4 + 2] = 0
    mem.kind[id * 4] = kind
}

// A new object of the heap: its address, 0 when the memory is full
fn vm_heap(mut mem: VmMem, bytes: int, align: int, writable: bool, kind: int, number: int) -> int {
    let word = vm_words(mem, (bytes + 15) >> 3)
    if word < 0 { return 0 }
    mem.heap += 2
    vm_table(mem, mem.heap)
    vm_kind(mem, mem.heap, kind, number)
    return vm_object(mem, mem.heap, word, bytes, align, writable)
}

// Place of n bytes at address p in the storage, -1 when they are not all inside one object
fn vm_find(mem: VmMem, p: int, n: int, write: bool) -> int {
    let t = ((p >> 30) & mem.mask) * 4
    let end = if write { mem.obj[t + 2] } else { mem.obj[t + 1] }
    if p >= mem.obj[t] && p <= end - n { return p + mem.obj[t + 3] }
    return 0 - 1
}

// n bytes, 8 at most, from place q of the storage
fn vm_read(mem: VmMem, q: int, n: int) -> int {
    let i = q >> 3
    let at = (q & 7) * 8
    mut x = vm_lsr(mem.w[i], at)
    if at + n * 8 > 64 { x = bor(x, mem.w[i + 1] << (64 - at)) }
    return x & vm_mask(n * 8)
}

fn vm_write(mut mem: VmMem, q: int, n: int, x: int) {
    let i = q >> 3
    let at = (q & 7) * 8
    let mask = vm_mask(n * 8)
    mem.w[i] = bor(mem.w[i] & ~(mask << at), (x & mask) << at)
    if at + n * 8 > 64 {
        let rest = vm_lsr(mask, 64 - at)
        mem.w[i + 1] = bor(mem.w[i + 1] & ~rest, vm_lsr(x & mask, 64 - at))
    }
    if mem.strict { vm_mark(mem, q, n) }
}

fn vm_mark(mut mem: VmMem, q: int, n: int) {
    mut i = q
    while i < q + n {
        mem.seen[i >> 3] = bor(mem.seen[i >> 3], 1 << (i & 7))
        i += 1
    }
}

// First byte of n that was never written, n when there is none
fn vm_unseen(mem: VmMem, q: int, n: int) -> int {
    mut i = 0
    while i < n {
        if ((mem.seen[(q + i) >> 3] >> ((q + i) & 7)) & 1) == 0 { return i }
        i += 1
    }
    return n
}

// ---- messages -----------------------------------------------------------------------------------------------------------
fn vm_wrong(mut s: VmRun, m: Ir, v: int, what: str) -> int {
    s.msg.n = 0
    vm_where(s.msg, m, v)
    put_str(s.msg, what)
    vm_quote(s.msg, m, v)
    return VM_WRONG()
}

fn vm_where(mut o: Bytes, m: Ir, v: int) {
    if v < 0 { return }
    put_str(o, "function ")
    put_name(o, m.names, m.fun.name[m.blk.fun[m.ins.blk[v]]])
    put_str(o, ", value ")
    put_val(o, v)
    put_str(o, ": ")
}

fn vm_quote(mut o: Bytes, m: Ir, v: int) {
    if v < 0 { return }
    put(o, 10)
    put_ins(o, m, v)
    o.n -= 1                            // without the end of the line
}

// An access of n bytes at p that is not inside an object, or to bytes that may not be written or never were
fn vm_outside(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int, write: bool) -> int {
    let why = if vm_find(mem, p, n, false) < 0 { "" } else if write { ", which is read only" } else { ", which were never written" }
    return vm_misuse(s, mem, m, v, p, n, write, why)
}

fn vm_misuse(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int, write: bool, why: str) -> int {
    s.msg.n = 0
    vm_where(s.msg, m, v)
    put_str(s.msg, if write { "writing " } else { "reading " })
    put_int(s.msg, n)
    put_str(s.msg, " bytes ")
    vm_describe(s.msg, mem, m, p)
    put_str(s.msg, why)
    vm_quote(s.msg, m, v)
    return VM_WRONG()
}

fn vm_describe(mut o: Bytes, mem: VmMem, m: Ir, p: int) {
    let id = p >> 30
    let kind = if id > 0 && id <= mem.mask { mem.kind[id * 4] } else { VM_K_NONE() }
    if kind == VM_K_NONE() || kind == VM_K_CODE() {
        put_str(o, if kind == VM_K_CODE() { "at the address of code: " } else { "at an address of nothing: " })
        put_int(o, p)
        return
    }
    let number = mem.kind[id * 4 + 1]
    if kind == VM_K_LEFT() {
        put_str(o, "in a slot of a call that has returned, slot ")
        put_val(o, number)
        return
    }
    if kind == VM_K_FREED() {
        put_str(o, "in a chunk of a region that was freed, bytes ")
        put_int(o, number)
        return
    }
    if kind == VM_K_ENDED() {
        put_str(o, "in the entry of a resource that has ended")
        return
    }
    put_str(o, "at offset ")
    put_int(o, p - mem.obj[id * 4])
    if kind == VM_K_DATA() {
        put_str(o, " of data ")
        put_at(o, m, m.dat.name.d[number])
    } else if kind == VM_K_SLOT() {
        put_str(o, " of slot ")
        put_val(o, number)
    } else {
        put_str(o, if kind == VM_K_HEAP() { " of a block" } else if kind == VM_K_ENTRY() { " of the entry of a resource" } else { " of a chunk of a region" })
    }
    put_str(o, " with ")
    put_int(o, mem.obj[id * 4 + 1] - mem.obj[id * 4])
    put_str(o, " bytes")
}

// ---- loads, stores, atomics ----------------------------------------------------------------------------------------------
fn vm_format_bytes(f: int) -> int {
    if f <= M_I8() { return 1 }
    if f <= M_I16() || f == M_F16() || f == M_BF16() { return 2 }
    if f <= M_I32() || f == M_F32() { return 4 }
    if f == M_V() { return 16 }
    return 8
}

// Has a part of the n bytes from place q been given back to its region?
fn vm_is_gone(mem: VmMem, q: int, n: int) -> bool {
    if !mem.gave { return false }
    mut i = q >> 3
    while i <= (q + n - 1) >> 3 {
        if mem.gone[i] != 0 { return true }
        i += 1
    }
    return false
}

// Field number `field` of the records that load v reads: every record has x lanes in a row. The results behind the first one stand directly
// behind the load, so memory is still the same for them
fn vm_loadn(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int, field: int) -> int {
    let size = 1 << (m.ins.k[v] & 3)
    let from = vm_readable(s, mem, m, v, r[s.fp + c.place.d[m.ins.a[v]]], 16 * m.ins.x[v])
    if from < 0 { return VM_WRONG() }
    r[d] = 0
    r[d + 1] = 0
    mut lo = 0
    mut hi = 0
    for i in irange(0, 16 / size) {
        let at = from + (i * m.ins.x[v] + field) * size
        let x = vm_read(mem, at, size)
        let half = i * size / 8
        r[d + half] = bor(r[d + half], x << (i * size * 8 & 63))
        if s.blank.on && (m.ins.k[v] & MF_ANY()) != 0 {
            let bits = vm_blank_bytes(mem, at, size) << (i * size * 8 & 63)
            if half == 0 { lo = bor(lo, bits) } else { hi = bor(hi, bits) }
        }
    }
    if s.blank.on {
        s.blank.last = v
        vm_set_blank(s.blank, d, lo)
        vm_set_blank(s.blank, d + 1, hi)
    }
    return VM_NEXT()
}
fn vm_storen(mut s: VmRun, mut mem: VmMem, r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    let size = 1 << m.ins.k[v]
    let n = m.ins.b[v] - 1
    let to = vm_writable(s, mem, m, v, r[s.fp + c.place.d[use_at(m, v, 0)]], 16 * n)
    if to < 0 { return VM_WRONG() }
    for j in irange(0, n) { for i in irange(0, 16 / size) {
        let src = s.fp + c.place.d[use_at(m, v, j + 1)] + i * size / 8
        let dst = to + (i * n + j) * size
        let shift = i * size * 8 & 63
        vm_write(mem, dst, size, (r[src] >> shift) & vm_mask(8 * size))
        if s.blank.on {
            let blank = vm_blank(s.blank, src)
            if blank != 0 {
                for k in irange(0, size) {
                    if ((blank >> (shift + k * 8)) & 255) != 0 { vm_wipe_marks(mem, dst + k, 1) }
                }
            }
        }
    } }
    return VM_NEXT()
}

// c[i][j] is a chain from +0: it adds a[i][l] * b[l][j] for l = 0, 1, .. with one rounding each. The record: m, n, k, a, lda, b, ldb, c, ldc
fn vm_product(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, at: int, size: int) -> int {
    let from = vm_readable(s, mem, m, v, at, 88)
    if from < 0 { return VM_WRONG() }
    let rows = vm_read(mem, from, 8)
    let cols = vm_read(mem, from + 8, 8)
    let steps = vm_read(mem, from + 16, 8)
    let code = vm_float_op(O_FMA(), if size == 4 { T_F32() } else { T_F64() })
    for i in irange(0, rows) { for j in irange(0, cols) {
        let z = vm_writable(s, mem, m, v, vm_read(mem, from + 56, 8) + (i * vm_read(mem, from + 64, 8) + j) * size, size)
        if z < 0 { return VM_WRONG() }
        mut sum = if vm_read(mem, from + 80, 8) != 0 { vm_read(mem, z, size) } else { 0 }
        for l in irange(0, steps) {
            let x = vm_readable(s, mem, m, v, vm_read(mem, from + 24, 8) + (i * vm_read(mem, from + 32, 8) + l) * size, size)
            if x < 0 { return VM_WRONG() }
            let y = vm_readable(s, mem, m, v, vm_read(mem, from + 40, 8) + (l * vm_read(mem, from + 48, 8) + j) * size, size)
            if y < 0 { return VM_WRONG() }
            sum = vm_float3(s.op, code, vm_read(mem, x, size), vm_read(mem, y, size), sum)
        }
        vm_write(mem, z, size, sum)
    } }
    return VM_NEXT()
}
fn vm_product_t(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, at: int) -> int {
    let from = vm_readable(s, mem, m, v, at, 96)
    if from < 0 { return VM_WRONG() }
    let rows = vm_read(mem, from, 8)
    let cols = vm_read(mem, from + 8, 8)
    let steps = vm_read(mem, from + 16, 8)
    let turned = vm_read(mem, from + 88, 8)
    let ta = (turned & 1) != 0
    let tb = (turned & 2) != 0
    let code = vm_float_op(O_FMA(), T_F32())
    for i in irange(0, rows) { for j in irange(0, cols) {
        let z = vm_writable(s, mem, m, v, vm_read(mem, from + 56, 8) + (i * vm_read(mem, from + 64, 8) + j) * 4, 4)
        if z < 0 { return VM_WRONG() }
        mut sum = if vm_read(mem, from + 80, 8) != 0 { vm_read(mem, z, 4) } else { 0 }
        for l in irange(0, steps) {
            let aidx = if ta { l * vm_read(mem, from + 32, 8) + i } else { i * vm_read(mem, from + 32, 8) + l }
            let bidx = if tb { j * vm_read(mem, from + 48, 8) + l } else { l * vm_read(mem, from + 48, 8) + j }
            let x = vm_readable(s, mem, m, v, vm_read(mem, from + 24, 8) + aidx * 4, 4)
            if x < 0 { return VM_WRONG() }
            let y = vm_readable(s, mem, m, v, vm_read(mem, from + 40, 8) + bidx * 4, 4)
            if y < 0 { return VM_WRONG() }
            sum = vm_float3(s.op, code, vm_read(mem, x, 4), vm_read(mem, y, 4), sum)
        }
        vm_write(mem, z, 4, sum)
    } }
    return VM_NEXT()
}
fn vm_gemv(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, at: int, size: int) -> int {
    let from = vm_readable(s, mem, m, v, at, 48)
    if from < 0 { return VM_WRONG() }
    let rows = vm_read(mem, from, 8)
    let cols = vm_read(mem, from + 8, 8)
    let lda = vm_read(mem, from + 24, 8)
    let code = vm_float_op(O_FMA(), if size == 4 { T_F32() } else { T_F64() })
    let add = vm_float_op(O_FADD(), if size == 4 { T_F32() } else { T_F64() })
    let lanes = cols >= 32 && cols <= 16384
    for i in irange(0, rows) {
        let z = vm_writable(s, mem, m, v, vm_read(mem, from + 40, 8) + i * size, size)
        if z < 0 { return VM_WRONG() }
        mut sum = 0
        if lanes { for j in irange(0, 32) { s.l.dot[j] = if size == 4 { 1 << 31 } else { 1 << 63 } } }
        for l in irange(0, cols) {
            let x = vm_readable(s, mem, m, v, vm_read(mem, from + 16, 8) + (i * lda + l) * size, size)
            if x < 0 { return VM_WRONG() }
            let y = vm_readable(s, mem, m, v, vm_read(mem, from + 32, 8) + l * size, size)
            if y < 0 { return VM_WRONG() }
            let previous = if lanes { s.l.dot[l & 31] } else { sum }
            sum = vm_float3(s.op, code, vm_read(mem, x, size), vm_read(mem, y, size), previous)
            if lanes { s.l.dot[l & 31] = sum }
        }
        if lanes {
            mut step = 16
            while step != 0 {
                for j in irange(0, step) { s.l.dot[j] = vm_float3(s.op, add, s.l.dot[j], s.l.dot[j + step], 0) }
                step = step / 2
            }
            sum = s.l.dot[0]
        }
        vm_write(mem, z, size, sum)
    }
    return VM_NEXT()
}

fn vm_vec_axpy(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, xp: int, size: int) -> int {
    let yp = s.b
    let n = s.c
    let abits = s.op[0]
    if n <= 0 { return VM_NEXT() }
    let bytes = n * size
    let rx = vm_readable(s, mem, m, v, xp, bytes)
    if rx < 0 { return VM_WRONG() }
    let wy = vm_writable(s, mem, m, v, yp, bytes)
    if wy < 0 { return VM_WRONG() }
    let code = vm_float_op(O_FMA(), if size == 4 { T_F32() } else { T_F64() })
    for i in irange(0, n) {
        let off = i * size
        let res = vm_float3(s.op, code, abits, vm_read(mem, rx + off, size), vm_read(mem, wy + off, size))
        vm_write(mem, wy + off, size, res)
    }
    return VM_NEXT()
}
fn vm_vec_scale(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, xp: int, size: int) -> int {
    let op = s.b
    let n = s.c
    let abits = s.op[0]
    if n <= 0 { return VM_NEXT() }
    let bytes = n * size
    let rx = vm_readable(s, mem, m, v, xp, bytes)
    if rx < 0 { return VM_WRONG() }
    let wo = vm_writable(s, mem, m, v, op, bytes)
    if wo < 0 { return VM_WRONG() }
    let code = vm_float_op(O_FMUL(), if size == 4 { T_F32() } else { T_F64() })
    for i in irange(0, n) {
        let off = i * size
        let res = vm_float3(s.op, code, abits, vm_read(mem, rx + off, size), 0)
        vm_write(mem, wo + off, size, res)
    }
    return VM_NEXT()
}
fn vm_vec_dot_lanes(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, xp: int, size: int) -> int {
    let yp = s.b
    let n = s.c
    let lp = s.op[0]
    if n <= 0 { return VM_NEXT() }
    let bytes = n * size
    let rx = vm_readable(s, mem, m, v, xp, bytes)
    if rx < 0 { return VM_WRONG() }
    let ry = vm_readable(s, mem, m, v, yp, bytes)
    if ry < 0 { return VM_WRONG() }
    let wl = vm_writable(s, mem, m, v, lp, 32 * size)
    if wl < 0 { return VM_WRONG() }
    let code = vm_float_op(O_FMA(), if size == 4 { T_F32() } else { T_F64() })
    for i in irange(0, n) {
        let lo = (i & 31) * size
        let res = vm_float3(s.op, code, vm_read(mem, rx + i * size, size), vm_read(mem, ry + i * size, size), vm_read(mem, wl + lo, size))
        vm_write(mem, wl + lo, size, res)
    }
    return VM_NEXT()
}
fn vm_vec_exp_sub_lanes(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, xp: int) -> int {
    let op = s.b
    let n = s.c
    let top = s.op[0]
    let lp = s.op[1]
    if n <= 0 { return VM_NEXT() }
    let bytes = n * 4
    let rx = vm_readable(s, mem, m, v, xp, bytes)
    if rx < 0 { return VM_WRONG() }
    let wo = vm_writable(s, mem, m, v, op, bytes)
    if wo < 0 { return VM_WRONG() }
    let wl = vm_writable(s, mem, m, v, lp, 32 * 4)
    if wl < 0 { return VM_WRONG() }
    let sub_c = vm_float_op(O_FSUB(), T_F32())
    let add_c = vm_float_op(O_FADD(), T_F32())
    for i in irange(0, n) {
        let off = i * 4
        let lo = (i & 31) * 4
        let d = vm_float3(s.op, sub_c, vm_read(mem, rx + off, 4), top, 0)
        let ev = vm_u32(vm_float3(s.op, 54, d, 0, 0))
        vm_write(mem, wo + off, 4, ev)
        vm_write(mem, wl + lo, 4, vm_float3(s.op, add_c, vm_read(mem, wl + lo, 4), ev, 0))
    }
    return VM_NEXT()
}

// Place of memory that is read; -1 after a message
fn vm_readable(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int) -> int {
    let q = vm_find(mem, p, n, false)
    if q >= 0 && vm_is_gone(mem, q, n) {
        vm_misuse(s, mem, m, v, p, n, false, ", which were given back to the region")
        return 0 - 1
    }
    let any = (m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_LOADN()) && (m.ins.k[v] & MF_ANY()) != 0
    if q < 0 || (s.strict && !any && vm_unseen(mem, q, n) < n) {
        vm_outside(s, mem, m, v, p, n, false)
        return 0 - 1
    }
    if s.no_read > 0 && !vm_may_read(s, mem, m, v, p, n) { return 0 - 1 }
    return q
}

fn vm_writable(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, p: int, n: int) -> int {
    let q = vm_find(mem, p, n, true)
    if q < 0 {
        vm_outside(s, mem, m, v, p, n, true)
        return 0 - 1
    }
    if vm_is_gone(mem, q, n) {
        vm_misuse(s, mem, m, v, p, n, true, ", which were given back to the region")
        return 0 - 1
    }
    if s.no_write > 0 && mem.kind[(p >> 30) * 4 + 2] < s.no_write {
        vm_misuse(s, mem, m, v, p, n, true, ", in a call of a function that is `pure` or only `reads`")
        return 0 - 1
    }
    if mem.facts && !vm_note_write(s, mem, m, v, p, q, n) { return 0 - 1 }
    return q
}

// ---- promises, looked at in the strict mode ------------------------------------------------------------------------------
// A pure function may read what never changes and what was made since it was called
fn vm_may_read(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int) -> bool {
    let id = p >> 30
    if mem.kind[id * 4 + 2] >= s.no_read { return true }
    if mem.kind[id * 4] == VM_K_DATA() && mem.obj[id * 4 + 2] == 0 { return true }
    vm_misuse(s, mem, m, v, p, n, false, ", in a call of a function that is `pure`")
    return false
}

// A call is named by its clock and the number of calls around it
fn vm_mark_of(s: VmRun) -> int { return (s.call << 20) + s.calls.n / 8 }

fn vm_mark_active(s: VmRun, mark: int) -> bool {
    if mark == 0 { return false }
    let depth = mark & 1048575
    let call = mark >> 20
    if depth * 8 == s.calls.n { return s.call == call }
    return depth * 8 < s.calls.n && s.past.d[4 * depth] == call
}

// n bytes at p (place q) are written: nobody who still runs may have called them read only
fn vm_note_write(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, p: int, q: int, n: int) -> bool {
    mut i = q
    while i < q + n {
        let slot = vm_fact_slot(mem, i, q + n - i)
        let at = if slot < 0 { 0 - slot } else { slot }
        if vm_mark_active(s, mem.marked[at]) {
            vm_misuse(s, mem, m, v, p, n, true, ", which a function that still runs has read with `ro`")
            return false
        }
        mem.wrote[at] = mem.clock
        i += if slot < 0 { 8 } else { 1 }
    }
    return true
}

// The flags ro and tag of a load or store of n bytes at p (place q)
fn vm_flags(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, p: int, q: int, n: int, write: bool) -> bool {
    let k = m.ins.k[v]
    let tag = k >> 16
    if tag == 0 && (k & MF_RO()) == 0 { return true }
    mut i = q
    while i < q + n {
        let slot = vm_fact_slot(mem, i, q + n - i)
        let at = if slot < 0 { 0 - slot } else { slot }
        if (k & MF_RO()) != 0 {
            if mem.wrote[at] >= s.call {
                vm_misuse(s, mem, m, v, p, n, false, ", which was written since the function was called, with `ro`")
                return false
            }
            if !vm_mark_active(s, mem.marked[at]) { mem.marked[at] = vm_mark_of(s) }
        }
        if tag != 0 {
            let last = mem.tagged[at]
            let same = (last >> 24) == s.call
            if same && ((last >> 1) & 8388607) != tag && (write || (last & 1) == 1) {
                vm_misuse(s, mem, m, v, p, n, write, ", which the function has reached under another `tag`")
                return false
            }
            mem.tagged[at] = (s.call << 24) + (tag << 1) + b2i(write || (same && (last & 1) == 1))
        }
        i += if slot < 0 { 8 } else { 1 }
    }
    return true
}

fn vm_turns_new() -> VmTurns { return VmTurns { open: ints_new(16), key: i64_buf(1024), used: 0, put: i64_buf(1024), got: i64_buf(1024) } }

// Row of a key. A table that is half full is copied to one of twice the size, without what older loops have left
fn vm_turn_row(mut t: VmTurns, key: int) -> int {
    if t.used * 2 >= len(t.key) {
        let old = t.key
        let put = t.put
        let got = t.got
        t.key = i64_buf(2 * len(old))
        t.put = i64_buf(2 * len(old))
        t.got = i64_buf(2 * len(old))
        t.used = 0
        mut i = 0
        while i < len(old) {
            if put[i] >= t.open.d[0] || got[i] >= t.open.d[0] {
                // growcheck: the old table is what is read here
                let to = vm_turn_row(t, old[i])
                t.put[to] = put[i]
                t.got[to] = got[i]
            }
            i += 1
        }
    }
    let mask = len(t.key) - 1
    mut i = ((key * 7046029254386353131) >> 24) & mask
    while t.key[i] != key {
        if t.key[i] == 0 {
            t.key[i] = key
            t.used += 1
            return i
        }
        i = (i + 1) & mask
    }
    return i
}

// Two rounds of an independent loop must not meet: no byte that one of them writes is read or written by another one
fn vm_apart(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int, write: bool) -> bool {
    let made = mem.kind[(p >> 30) * 4 + 2]      // what happened to an older object at this address does not count
    let last = (p + n) * 256                    // the loop is the lowest byte of the key; one does not look deeper than 200
    let loops = min2(s.turns.open.n / 2, 200)
    mut k = 0
    while k < loops {
        let start = max2(s.turns.open.d[2 * k], made)
        let round = s.turns.open.d[2 * k + 1]
        mut key = p * 256 + k + 1
        while key < last {
            let at = vm_turn_row(s.turns, key)
            let put = s.turns.put[at]
            let got = s.turns.got[at]
            if (put >= start && put < round) || (write && got >= start && got < round) {
                vm_misuse(s, mem, m, v, p, n, write, if put >= start && put < round { ", which another round of an `independent` loop has written" } else { ", which another round of an `independent` loop has read" })
                return false
            }
            if write && put < start { s.turns.put[at] = mem.clock }
            if !write && got < start { s.turns.got[at] = mem.clock }
            key += 256
        }
        k += 1
    }
    return true
}

// Leaves `left` independent loops. turn: 1 = the next round of the one around the block, 2 = enters another one
fn vm_turn(mut s: VmRun, mut mem: VmMem, left: int, turn: int) -> int {
    mem.clock += 1
    s.turns.open.n -= 2 * left
    if turn == 1 { s.turns.open.d[s.turns.open.n - 1] = mem.clock }
    if turn == 2 {
        ints_push(s.turns.open, mem.clock)
        ints_push(s.turns.open, mem.clock)
    }
    return VM_NEXT()
}

// The operands of an access with nt are known, from now on it may happen at any time
fn vm_early(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int) -> int {
    let n = vm_format_bytes(m.ins.k[v] & 15)
    let write = m.ins.op[v] == O_STORE()
    if vm_find(mem, p, n, write) >= 0 { return VM_NEXT() }
    return vm_misuse(s, mem, m, v, p, n, write, ", as soon as the operands are known: this is what `nt` allows")
}

// The statement that b elements of x bytes from p on are valid memory
fn vm_extent(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, b: int) -> int {
    let size = m.ins.x[v]
    if b == 0 { return VM_NEXT() }
    if b < 0 || b > (1 << 48) / size { return vm_wrong(s, m, v, "an extent of an impossible size") }
    if vm_find(mem, p, b * size, false) >= 0 { return VM_NEXT() }
    return vm_misuse(s, mem, m, v, p, b * size, false, ", which an `extent` calls valid")
}

fn vm_load(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, m: Ir, v: int, d: int, p: int) -> int {
    let f = m.ins.k[v] & 15
    let n = vm_format_bytes(f)
    let q = vm_readable(s, mem, m, v, p, n)
    if q < 0 || (mem.facts && !vm_flags(s, mem, m, v, p, q, n, false)) { return VM_WRONG() }
    if s.turns.open.n > 0 && !vm_apart(s, mem, m, v, p, n, false) { return VM_WRONG() }
    if f == M_V() {
        r[d] = vm_read(mem, q, 8)
        r[d + 1] = vm_read(mem, q + 8, 8)
        return VM_NEXT()
    }
    let x = vm_read(mem, q, n)
    r[d] = if f == M_F16() { vm_float1(s.op, 52, x) } else if f == M_BF16() { x << 16 } else { vm_widened(f, m.ins.ty[v], x) }
    return VM_NEXT()
}

// A number in memory as it stands in a register
fn vm_widened(f: int, ty: int, x: int) -> int {
    if f == M_I8() { return (x << 56) >> 56 }
    if f == M_I16() { return (x << 48) >> 48 }
    if f == M_I32() { return vm_s32(x) }
    if f == M_U32() { return vm_fit(ty, x) }
    return x
}

fn vm_store(mut s: VmRun, mut mem: VmMem, r: i64_buf, m: Ir, v: int, from: int, p: int) -> int {
    let f = m.ins.k[v] & 15
    let n = vm_format_bytes(f)
    let q = vm_writable(s, mem, m, v, p, n)
    if q < 0 || (mem.facts && !vm_flags(s, mem, m, v, p, q, n, true)) { return VM_WRONG() }
    if s.turns.open.n > 0 && !vm_apart(s, mem, m, v, p, n, true) { return VM_WRONG() }
    let x = r[from]
    if f == M_V() {
        vm_write(mem, q, 8, x)
        vm_write(mem, q + 8, 8, r[from + 1])
    }
    else if f == M_F16() { vm_write(mem, q, 2, vm_float1(s.op, 53, x)) }
    else if f == M_BF16() { vm_write(mem, q, 2, vm_bf16_of(x)) }
    else { vm_write(mem, q, n, x) }
    return VM_NEXT()
}

fn vm_mcopy(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, to: int, from: int, n: int) -> int {
    s.cost += max2(n, 0) >> 4
    if n < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
    if n == 0 { return VM_NEXT() }
    // Bytes that were never written may be copied, they stay unwritten
    let a = vm_find(mem, from, n, false)
    if a < 0 { return vm_outside(s, mem, m, v, from, n, false) }
    if s.no_read > 0 && !vm_may_read(s, mem, m, v, from, n) { return VM_WRONG() }
    let b = vm_writable(s, mem, m, v, to, n)
    if b < 0 { return VM_WRONG() }
    if s.turns.open.n > 0 && !(vm_apart(s, mem, m, v, from, n, false) && vm_apart(s, mem, m, v, to, n, true)) { return VM_WRONG() }
    if mem.strict { vm_copy_marks(mem, b, a, n) }
    let strict = mem.strict
    mem.strict = false                  // the marks are done
    mut i = 0
    if b <= a {
        while i < n {
            let k = min2(8, n - i)
            vm_write(mem, b + i, k, vm_read(mem, a + i, k))
            i += k
        }
    } else {
        i = n
        while i > 0 {
            let k = min2(8, i)
            i -= k
            vm_write(mem, b + i, k, vm_read(mem, a + i, k))
        }
    }
    mem.strict = strict
    return VM_NEXT()
}

fn vm_copy_marks(mut mem: VmMem, to: int, from: int, n: int) {
    let step = if to <= from { 1 } else { 0 - 1 }
    mut i = if to <= from { 0 } else { n - 1 }
    while i >= 0 && i < n {
        let bit = (mem.seen[(from + i) >> 3] >> ((from + i) & 7)) & 1
        let at = (to + i) >> 3
        mem.seen[at] = (mem.seen[at] & ~(1 << ((to + i) & 7))) + (bit << ((to + i) & 7))
        i += step
    }
}

fn vm_mfill(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, to: int, byte: int, n: int) -> int {
    s.cost += max2(n, 0) >> 4
    if n < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
    if n == 0 { return VM_NEXT() }
    let q = vm_writable(s, mem, m, v, to, n)
    if q < 0 || (s.turns.open.n > 0 && !vm_apart(s, mem, m, v, to, n, true)) { return VM_WRONG() }
    let x = (byte & 255) * 72340172838076673    // the byte eight times
    mut i = 0
    while i < n {
        let k = min2(8, n - i)
        vm_write(mem, q + i, k, x)
        i += k
    }
    return VM_NEXT()
}

// The operands behind the address stand in s.b and s.c
fn vm_atomic(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, m: Ir, v: int, d: int, p: int) -> int {
    let op = m.ins.op[v]
    let ty = if op == O_ASTORE() { m.ins.ty[m.ins.b[v]] } else { m.ins.ty[v] }
    let n = if ty == T_I32() { 4 } else { 8 }
    if (p & (n - 1)) != 0 { return vm_wrong(s, m, v, "the address of an atomic operation is not a multiple of its size") }
    if op != O_ASTORE() && vm_readable(s, mem, m, v, p, n) < 0 { return VM_WRONG() }
    if op == O_ALOAD() {
        r[d] = vm_fit(ty, vm_read(mem, vm_find(mem, p, n, false), n))
        return VM_NEXT()
    }
    let q = vm_writable(s, mem, m, v, p, n)
    if q < 0 { return VM_WRONG() }
    if op == O_ASTORE() {
        vm_write(mem, q, n, s.b)
        return VM_NEXT()
    }
    let old = vm_fit(ty, vm_read(mem, q, n))
    mut x = s.b
    if op == O_AADD() { x = old + x }
    else if op == O_AAND() { x = old & x }
    else if op == O_AOR() { x = bor(old, x) }
    else if op == O_AXOR() { x = old ^ x }
    else if op == O_ACAS() { x = if old == x { s.c } else { old } }
    vm_write(mem, q, n, x)
    r[d] = old
    return VM_NEXT()
}

// ---- vectors, lane by lane -------------------------------------------------------------------------------------------------
// l.w holds the operands as words: a in 0 and 1, b in 2 and 3, c in 4 and 5; the result goes to 6 and 7.
// l.a, l.b, l.c and l.d hold lanes, sign extended; l.full is set when a saturating operation had to cut.
fn vm_lanes_new() -> VmLanes { return VmLanes { a: i64_buf(16), b: i64_buf(16), c: i64_buf(16), d: i64_buf(16), w: i64_buf(8), dot: i64_buf(32), full: 0 } }

fn vm_split(mut t: i64_buf, w: i64_buf, at: int, k: int) {
    let bits = 8 << k
    let half = 8 >> k
    mut i = 0
    while i < half {
        let up = 64 - bits - i * bits
        t[i] = (w[at] << up) >> (64 - bits)
        t[half + i] = (w[at + 1] << up) >> (64 - bits)
        i += 1
    }
}

fn vm_join(mut w: i64_buf, t: i64_buf, k: int) {
    let bits = 8 << k
    let half = 8 >> k
    let mask = vm_mask(bits)
    mut lo = 0
    mut hi = 0
    mut i = 0
    while i < half {
        lo += (t[i] & mask) << (i * bits)
        hi += (t[half + i] & mask) << (i * bits)
        i += 1
    }
    w[6] = lo
    w[7] = hi
}

fn vm_vector(mut l: VmLanes, mut o: i64_buf, m: Ir, v: int) {
    let op = m.ins.op[v]
    let k = m.ins.k[v] & 3
    let x = m.ins.x[v]
    if op >= O_VAND() && op <= O_VBSL() {
        vm_v_bits(l.w, op)
        return
    }
    if op == O_VSPLAT() {
        mut i = 0
        while i < 16 {
            l.d[i] = l.w[0]
            i += 1
        }
        vm_join(l.w, l.d, k)
        return
    }
    if op == O_VSDOT() || op == O_VUDOT() {
        vm_v_dot(l, op)
        return
    }
    if op >= O_VSXTL() && op <= O_VSHRN() || op >= O_VSQXTN() && op <= O_VSQXTUN() {
        vm_v_width(l, op, k, x)
        return
    }
    if op == O_VFEXT() || op == O_VFCUT() {
        vm_v_fwidth(l, o, op, x)
        return
    }
    if op >= O_VSMULL() && op <= O_VUADALP() {
        vm_v_wide(l, op, k, x)
        return
    }
    vm_split(l.a, l.w, 0, k)
    vm_split(l.b, l.w, 2, k)
    if op == O_VEXT() {
        l.w[6] = if m.ins.ty[v] == T_I32() { vm_s32(l.a[x] & vm_mask(8 << k)) } else { l.a[x] & vm_mask(8 << k) }
        return
    }
    if op >= O_VADDV() && op <= O_VUMAXV() {
        l.w[6] = vm_v_across(l.a, op, k)
        return
    }
    if op >= O_VTBL() && op <= O_VUZP2() || op == O_VREV() || op == O_VEXTQ() || op == O_VADDP() {
        vm_v_move(l, op, k, x)
    } else if op == O_VINS() {
        buf_copy(l.d, 0, l.a, 0, 16)
        l.d[x] = l.w[2]
    } else if op >= O_VFADDV() && op <= O_VFMAXV() {
        vm_v_facross(l, o, op, k)
        return
    } else {
        vm_split(l.c, l.w, 4, k)
        if op >= O_VFADD() && op <= O_VFTOUI() { vm_v_float(l, o, op, k) } else { vm_v_lanes(l, op, k, x) }
    }
    vm_join(l.w, l.d, k)
}

fn vm_v_bits(mut w: i64_buf, op: int) {
    mut i = 0
    while i < 2 {
        let a = w[i]
        let b = w[2 + i]
        if op == O_VAND() { w[6 + i] = a & b }
        else if op == O_VOR() { w[6 + i] = bor(a, b) }
        else if op == O_VXOR() { w[6 + i] = a ^ b }
        else if op == O_VNOT() { w[6 + i] = ~a }
        else { w[6 + i] = (a & b) + (~a & w[4 + i]) }
        i += 1
    }
}

fn vm_v_lanes(mut l: VmLanes, op: int, k: int, x: int) {
    let n = 16 >> k
    mut i = 0
    while i < n {
        if op >= O_VSQADD() && op != O_VMULW() { l.d[i] = vm_saturated(l, op, k, l.a[i], l.b[i]) }
        else if op == O_VMLA() { l.d[i] = l.a[i] * l.b[i] + l.c[i] }
        else { l.d[i] = vm_lane(op, k, x, l.a[i], l.b[i]) }
        i += 1
    }
}

// One lane of an integer operation; a and b are sign extended, the result is cut later
fn vm_lane(op: int, k: int, x: int, a: int, b: int) -> int {
    if op == O_VADD() { return a + b }
    if op == O_VSUB() { return a - b }
    if op == O_VMUL() { return a * b }
    if op == O_VMULW() { return (a & vm_mask(32)) * (b & vm_mask(32)) }
    if op == O_VSHL() { return a << x }
    if op == O_VSHR() { return vm_lsr(a & vm_mask(8 << k), x) }
    if op == O_VSAR() { return a >> x }
    if op == O_VCMEQ() { return 0 - b2i(a == b) }
    if op == O_VCMGT() { return 0 - b2i(a > b) }
    if op == O_VCMGE() { return 0 - b2i(a >= b) }
    if op == O_VCMHI() { return 0 - b2i(vm_ult(b, a)) }
    if op == O_VCMHS() { return 0 - b2i(!vm_ult(a, b)) }
    if op == O_VSMIN() { return if a < b { a } else { b } }
    if op == O_VSMAX() { return if a > b { a } else { b } }
    if op == O_VUMIN() { return if vm_ult(a, b) { a } else { b } }
    if op == O_VUMAX() { return if vm_ult(b, a) { a } else { b } }
    if op == O_VNEG() { return 0 - a }
    if op == O_VABS() { return if a < 0 { 0 - a } else { a } }
    return vm_popcnt(a & 255)           // vcnt
}

fn vm_saturated(mut l: VmLanes, op: int, k: int, a: int, b: int) -> int {
    let mask = vm_mask(8 << k)
    if op == O_VUQADD() {
        let r = (a + b) & mask
        if !vm_ult(r, a & mask) { return r }
        l.full = 1
        return mask
    }
    if op == O_VUQSUB() {
        if !vm_ult(a, b) { return a - b }
        l.full = 1
        return 0
    }
    let r = if op == O_VSQADD() { a + b } else { a - b }
    let top = vm_mask((8 << k) - 1)     // the largest number of a lane
    let cut = if k < 3 { r > top || r < 0 - top - 1 } else { !vm_fits(if op == O_VSQADD() { O_SADDT() } else { O_SSUBT() }, T_I64(), a, b) }
    if !cut { return r }
    l.full = 1
    return if a < 0 { 0 - top - 1 } else { top }
}

fn vm_v_across(a: i64_buf, op: int, k: int) -> int {
    let n = 16 >> k
    let bits = 8 << k
    mut x = a[0]
    mut i = 1
    while i < n {
        if op == O_VADDV() { x = x + a[i] }
        else { x = vm_int2(if op == O_VSMINV() { O_SMIN() } else if op == O_VSMAXV() { O_SMAX() } else if op == O_VUMINV() { O_UMIN() } else { O_UMAX() }, T_I64(), x, a[i]) }
        i += 1
    }
    if op == O_VSMINV() || op == O_VSMAXV() || k == 3 { return x }
    if k == 2 { return vm_s32(x) }
    return x & vm_mask(bits)
}

// Operations that only move lanes, and the pairwise sum
fn vm_v_move(mut l: VmLanes, op: int, k: int, x: int) {
    let n = 16 >> k
    let half = n >> 1
    mut i = 0
    while i < n {
        mut from = 0                    // a lane of a, or of b when it is n and above
        if op == O_VTBL() {
            let at = l.b[i] & 255
            l.d[i] = if at < 16 { l.a[at & 15] } else { 0 }
        } else if op == O_VADDP() {
            let at = (2 * i) & (n - 1)
            l.d[i] = if i < half { l.a[at] + l.a[at + 1] } else { l.b[at] + l.b[at + 1] }
        } else {
            if op == O_VZIP1() { from = (i >> 1) + (i & 1) * n }
            else if op == O_VZIP2() { from = half + (i >> 1) + (i & 1) * n }
            else if op == O_VUZP1() { from = 2 * i }
            else if op == O_VUZP2() { from = 2 * i + 1 }
            else if op == O_VEXTQ() { from = x + i }
            else { from = i ^ (x / (8 << k) - 1) }                  // vrev
            l.d[i] = if from < n { l.a[from & (n - 1)] } else { l.b[from & (n - 1)] }
        }
        i += 1
    }
}

// Products and sums of neighbours with twice the width. k is the shape of what they are made of
fn vm_v_wide(mut l: VmLanes, op: int, k: int, x: int) {
    let half = 8 >> k
    let adds = op >= O_VSADALP()
    let mask = if op == O_VUMULL() || op == O_VUADALP() { vm_mask(8 << k) } else { 0 - 1 }
    vm_split(l.a, l.w, 0, k + b2i(adds))
    vm_split(l.b, l.w, 2, k)
    mut i = 0
    while i < half {
        l.d[i] = if adds { l.a[i] + (l.b[2 * i] & mask) + (l.b[2 * i + 1] & mask) } else { (l.a[i + x * half] & mask) * (l.b[i + x * half] & mask) }
        i += 1
    }
    vm_join(l.w, l.d, k + 1)
}

// Lanes that become wider or narrower. k is the shape of the source for the first two, of the result for the others
fn vm_v_width(mut l: VmLanes, op: int, k: int, x: int) {
    if op == O_VSXTL() || op == O_VUXTL() {
        vm_split(l.a, l.w, 0, k)
        let half = 8 >> k
        mut i = 0
        while i < half {
            let y = l.a[i + x * half]
            l.d[i] = if op == O_VUXTL() { y & vm_mask(8 << k) } else { y }
            i += 1
        }
        vm_join(l.w, l.d, k + 1)
        return
    }
    vm_split(l.a, l.w, 0, k + 1)
    vm_split(l.b, l.w, 2, k + 1)
    let half = 8 >> k
    mut i = 0
    while i < half {
        l.d[i] = vm_narrow(l, op, k, x, l.a[i])
        l.d[half + i] = if op == O_VSHRN() { 0 } else { vm_narrow(l, op, k, x, l.b[i]) }
        i += 1
    }
    vm_join(l.w, l.d, k)
}

fn vm_narrow(mut l: VmLanes, op: int, k: int, x: int, a: int) -> int {
    let bits = 8 << k
    if op == O_VXTN() { return a }
    if op == O_VSHRN() { return a >> x }                // the bits that would differ from vshr are cut
    let least = if op == O_VSQXTN() { 0 - (1 << (bits - 1)) } else { 0 }
    let most = if op == O_VSQXTN() { (1 << (bits - 1)) - 1 } else { (1 << bits) - 1 }
    let y = if op == O_VUQXTN() { a & vm_mask(2 * bits) } else { a }
    if y >= least && y <= most { return y }
    l.full = 1
    // An unsigned number of 64 bits may look negative, but it is large
    if y < least && op != O_VUQXTN() { return least }
    return most
}

fn vm_v_dot(mut l: VmLanes, op: int) {
    vm_split(l.a, l.w, 0, 0)
    vm_split(l.b, l.w, 2, 0)
    vm_split(l.c, l.w, 4, 2)
    mut i = 0
    while i < 4 {
        mut x = l.c[i]
        mut j = 4 * i
        while j < 4 * i + 4 {
            if op == O_VUDOT() { x += (l.a[j] & 255) * (l.b[j] & 255) } else { x += l.a[j] * l.b[j] }
            j += 1
        }
        l.d[i] = x
        i += 1
    }
    vm_join(l.w, l.d, 2)
}

fn vm_v_float(mut l: VmLanes, mut o: i64_buf, op: int, k: int) {
    let n = 16 >> k
    let ty = if k == 3 { T_F64() } else { T_F32() }
    let mask = vm_mask(8 << k)
    mut code = 0
    mut wanted = 0                      // outcomes for a comparison
    if op >= O_VSITOF() { code = vm_convert_op(op - O_VSITOF() + O_SITOF(), if k == 3 { T_I64() } else { T_I32() }, ty) }
    else if op >= O_VFCMEQ() && op <= O_VFCMGE() {
        code = 50 + b2i(k == 3)
        wanted = vm_outcomes(if op == O_VFCMEQ() { C_EQ() } else if op == O_VFCMGT() { C_GT() } else { C_GE() })
    } else { code = vm_float_op(vm_v_scalar(op), ty) }
    mut i = 0
    while i < n {
        let x = vm_float3(o, code, l.a[i] & mask, l.b[i] & mask, l.c[i] & mask)
        l.d[i] = if wanted > 0 { 0 - ((wanted >> x) & 1) } else { x }
        i += 1
    }
}

// The scalar operation a lane of a floating point operation does
fn vm_v_scalar(op: int) -> int {
    if op <= O_VFDIV() { return op - O_VFADD() + O_FADD() }
    if op == O_VFMA() { return O_FMA() }
    if op == O_VFNMA() { return O_FNMA() }
    if op <= O_VFSQRT() { return op - O_VFNEG() + O_FNEG() }
    if op == O_VFMIN() || op == O_VFMINV() { return O_FMIN() }
    if op == O_VFMAX() || op == O_VFMAXV() { return O_FMAX() }
    if op == O_VFADDV() { return O_FADD() }
    return op - O_VFFLOOR() + O_FFLOOR()
}

// Pairwise: (l0 + l1) + (l2 + l3)
fn vm_v_facross(mut l: VmLanes, mut o: i64_buf, op: int, k: int) {
    let mask = vm_mask(8 << k)
    let code = vm_float_op(vm_v_scalar(op), if k == 3 { T_F64() } else { T_F32() })
    let x = vm_float3(o, code, l.a[0] & mask, l.a[1] & mask, 0)
    l.w[6] = if k == 3 { x } else { vm_float3(o, code, x, vm_float3(o, code, l.a[2] & mask, l.a[3] & mask, 0), 0) }
}

fn vm_v_fwidth(mut l: VmLanes, mut o: i64_buf, op: int, x: int) {
    if op == O_VFEXT() {
        l.w[6] = vm_float1(o, 48, vm_u32(l.w[x]))
        l.w[7] = vm_float1(o, 48, vm_lsr(l.w[x], 32))
        return
    }
    l.w[6] = vm_float1(o, 49, l.w[0]) + (vm_float1(o, 49, l.w[1]) << 32)
    l.w[7] = vm_float1(o, 49, l.w[2]) + (vm_float1(o, 49, l.w[3]) << 32)
}

// ---- blank bits, for the strict mode ---------------------------------------------------------------------------------------
// A load with `any` may meet bytes that were never written, as long as nobody uses the value. The bits of a register that
// come from such bytes are blank. They may be moved, stored (the bytes stay unwritten), handed on and computed with, which
// makes blank what depends on them. A branch, a check, an address or an effect that depends on a blank bit is reported.
// Masks, selections and comparisons are followed bit by bit, so what they take away does not count.
fn vm_blank_new() -> VmBlank {
    return VmBlank { on: false, r: i64_buf(16), from: i64_buf(16), ret: i64_buf(128), w: i64_buf(8), last: 0 - 1, full: 0 - 1 }
}

// As much room as there is for n registers
fn vm_blank_room(mut k: VmBlank, n: int) {
    if k.on && len(k.r) < n {
        k.r = wider(k.r, n)
        k.from = wider(k.from, n)
    }
}

// The blank bits of the register `at`
fn vm_blank(mut k: VmBlank, at: int) -> int {
    if k.r[at] != 0 { k.last = k.from[at] }
    return k.r[at]
}

fn vm_set_blank(mut k: VmBlank, at: int, x: int) {
    k.r[at] = x
    k.from[at] = k.last
}

fn vm_blank_used(mut s: VmRun, m: Ir, v: int) -> int {
    vm_wrong(s, m, v, "this depends on bytes that were never written")
    put(s.msg, 10)
    vm_where(s.msg, m, s.blank.last)
    put_str(s.msg, "here they were read")
    vm_quote(s.msg, m, s.blank.last)
    return VM_WRONG()
}

// Everything a value of this type can hold
fn vm_blank_all(ty: int) -> int { if ty == T_F32() { return 4294967295 } ; return 0 - 1 }

// Is it open whether the register is 0?
fn vm_blank_zero(mut k: VmBlank, r: i64_buf, at: int) -> bool { return vm_blank(k, at) != 0 && (r[at] & ~k.r[at]) == 0 }

// Operands that must be known, whatever happens to the result: 1 = a, 2 = b, 4 = c
fn vm_blank_needs(op: int) -> int {
    if op == O_LOADN() || op == O_STOREN() { return 1 }
    if op >= O_SADDT() && op <= O_UMULT() { return 3 }
    if op == O_MCOPY() || op == O_ACAS() { return 7 }
    if op == O_MFILL() { return 5 }
    if op >= O_LOAD() && op <= O_CHKIDX() { return 3 }
    return 0
}

// Only the branch that asks whether to retry a vector turn as a scalar
// turn may use an incomplete comparison mask (docs/ir.md). A vuminv of
// arbitrary data, or the same reduction returned as data, is still blank.
fn vm_vector_probe(m: Ir, test: int) -> bool {
    if m.ins.op[test] != O_ICMP() || (m.ins.k[test] & 255) > C_NE() { return false }
    let a = m.ins.a[test]
    let b = m.ins.b[test]
    let min = if m.ins.op[a] == O_CONST() { b } else { a }
    let value = if min == a { b } else { a }
    if m.ins.op[value] != O_CONST() || (vm_s32(m.ins.x[value]) != 0 && vm_s32(m.ins.x[value]) != 0 - 1) { return false }
    if m.ins.op[min] != O_VUMINV() || m.ins.k[min] != 2 { return false }
    return vm_compare_mask(m, m.ins.a[min], 128) >= 0
}
// Return the remaining node budget, or -1 for a value not built out
// of comparisons. Bound the work even when both sides share a subtree.
fn vm_compare_mask(m: Ir, v: int, left: int) -> int {
    if left <= 0 { return 0 - 1 }
    let op = m.ins.op[v]
    if (op >= O_VCMEQ() && op <= O_VCMHS()) || (op >= O_VFCMEQ() && op <= O_VFCMGE()) { return left - 1 }
    if op == O_VNOT() { return vm_compare_mask(m, m.ins.a[v], left - 1) }
    if op != O_VAND() && op != O_VOR() && op != O_VXOR() { return 0 - 1 }
    let n = vm_compare_mask(m, m.ins.a[v], left - 1)
    return vm_compare_mask(m, m.ins.b[v], n)
}

// In front of instruction v: may it use its operands, and what is blank in its result?
fn vm_blank_step(mut s: VmRun, r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    // The record operations have an address, not a vector, as operand
    // zero. vm_loadn and vm_storen move the marks with each field.
    if op >= O_VSPLAT() && vm_blank_needs(op) == 1 {
        return if vm_blank(s.blank, s.fp + c.place.d[use_at(m, v, 0)]) != 0 { vm_blank_used(s, m, v) } else { VM_NEXT() }
    }
    if op >= O_VSPLAT() { return vm_blank_vector(s, r, c, m, v) }
    if op == O_BR() || op == O_CHK() {
        let test = m.ins.a[v]
        if !vm_blank_zero(s.blank, r, s.fp + c.place.d[test]) { return VM_NEXT() }
        if op == O_BR() && vm_vector_probe(m, test) { return VM_NEXT() }
        return vm_blank_used(s, m, v)
    }
    if op == O_SWITCH() || op == O_CALLP() {
        let u = if op == O_CALLP() { use_at(m, v, 0) } else { m.ins.a[v] }
        return if vm_blank(s.blank, s.fp + c.place.d[u]) != 0 { vm_blank_used(s, m, v) } else { VM_NEXT() }
    }
    if op == O_SELECT() { return vm_blank_select(s, r, c, m, v) }
    mut any = 0
    mut i = 0
    while i < 3 {
        let at = s.fp + vm_place(c, if i == 0 { m.ins.a[v] } else if i == 1 { m.ins.b[v] } else { m.ins.c[v] })
        let x = vm_blank(s.blank, at)
        if x != 0 && ((vm_blank_needs(op) >> i) & 1) != 0 { return vm_blank_used(s, m, v) }
        s.blank.w[i] = r[at]
        s.blank.w[3 + i] = x
        any = bor(any, x)
        i += 1
    }
    if m.ins.ty[v] != T_NONE() { vm_set_blank(s.blank, s.fp + c.place.d[v], if any != 0 { vm_blank_result(s.blank.w, m, v) } else { 0 }) }
    return VM_NEXT()
}

// The blank bits of a scalar result; w holds three operands and the blank bits of each. Registers keep them like the
// values: those of an i32 are sign extended
fn vm_blank_result(w: i64_buf, m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let a = w[3]
    let b = w[4]
    if op == O_AND() { return vm_blank_and(w[0], w[1], a, b) }
    if op == O_OR() { return vm_blank_and(~w[0], ~w[1], a, b) }
    if op == O_XOR() || op == O_NOT() { return bor(a, b) }
    if op == O_ADD() || op == O_SUB() || op == O_NEG() { return vm_fit(ty, vm_blank_up(bor(a, b))) }
    if op == O_MUL() {
        // Zeros at the low end of a known factor move the blank bits up, a factor 0 takes them away
        if a == 0 { return vm_fit(ty, vm_blank_up(b * (w[0] & (0 - w[0])))) }
        if b == 0 { return vm_fit(ty, vm_blank_up(a * (w[1] & (0 - w[1])))) }
        return vm_fit(ty, vm_blank_up(bor(a, b)))
    }
    if op >= O_SHL() && op <= O_ROR() && (b & (if ty == T_I32() { 31 } else { 63 })) == 0 { return vm_shift(op, ty, a, w[1]) }
    if op == O_BSWAP() || op == O_RBIT() || (op >= O_SEXT8() && op <= O_TRUNC()) { return vm_int1(op, ty, a) }
    if op == O_BITS() { return if ty == T_F32() { vm_u32(a) } else { vm_fit(ty, a) } }
    if op == O_ICMP() { return b2i(vm_blank_compare(m.ins.k[v] & 255, w[0], w[1], a, b)) }
    if op == O_FCMP() { return 1 }
    return vm_blank_all(ty)
}

// x & y with the blank bits a and b: a known 0 on one side makes the result known
fn vm_blank_and(x: int, y: int, a: int, b: int) -> int { return bor(a & bor(y, b), b & x) }

// A sum or product depends on the bits at its own place and below
fn vm_blank_up(x: int) -> int { return bor(x, 0 - x) }

// Is the outcome open? a and b are the blank bits of x and y
fn vm_blank_compare(cond: int, x: int, y: int, a: int, b: int) -> bool {
    if cond == C_EQ() || cond == C_NE() { return ((x ^ y) & ~bor(a, b)) == 0 }
    let signed = cond < C_ULT()
    let top = if signed { 1 << 63 } else { 0 }      // with this bit turned, signed numbers stand in the order of unsigned ones
    let p = x ^ top
    let q = y ^ top
    let way = if signed { cond + C_ULT() - C_LT() } else { cond }
    // The least x against the largest y, then the other way round
    return vm_compare(way, p & ~a, bor(q, b)) != vm_compare(way, bor(p, a), q & ~b)
}

fn vm_blank_select(mut s: VmRun, r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    let cond = s.fp + c.place.d[m.ins.a[v]]
    let open = vm_blank_zero(s.blank, r, cond)
    mut i = 0
    while i < vm_places(m.ins.ty[v]) {
        let yes = s.fp + c.place.d[m.ins.b[v]] + i
        let no = s.fp + c.place.d[m.ins.c[v]] + i
        let x = if open { bor(r[yes] ^ r[no], bor(vm_blank(s.blank, yes), vm_blank(s.blank, no))) } else { vm_blank(s.blank, if r[cond] != 0 { yes } else { no }) }
        vm_set_blank(s.blank, s.fp + c.place.d[v] + i, x)
        i += 1
    }
    return VM_NEXT()
}

// A mathematical function may get blank bits, every other routine has an effect
fn vm_blank_callx(mut s: VmRun, c: VmCode, m: Ir, v: int, id: int) -> int {
    mut any = 0
    mut i = 0
    while i < m.ins.b[v] {
        any = bor(any, vm_blank(s.blank, s.fp + c.place.d[use_at(m, v, i)]))
        i += 1
    }
    if any != 0 && id != VM_X_C() { return vm_blank_used(s, m, v) }
    s.blank.ret[0] = 0                  // for rt_entry_close when the resource is closed already
    if m.ins.ty[v] != T_NONE() { vm_set_blank(s.blank, s.fp + c.place.d[v], if any != 0 { vm_blank_all(m.ins.ty[v]) } else { 0 }) }
    return VM_NEXT()
}

// A new frame of n registers: only arguments can be blank
fn vm_blank_enter(mut s: VmRun, c: VmCode, pass: bool, n: int, to: int) {
    mut i = 0
    while i < n {
        s.blank.r[to + i] = 0
        i += 1
    }
    i = 0
    while pass && i < c.d[s.pc + 5] {
        vm_set_blank(s.blank, to + 1 + i, vm_blank(s.blank, s.fp + c.pool.d[c.d[s.pc + 4] + i]))
        i += 1
    }
}

// The n results of a function go to its caller. What the program as a whole gives must be known
fn vm_blank_leave(mut s: VmRun, c: VmCode, m: Ir, list: int, n: int) -> bool {
    if 2 * n > len(s.blank.ret) { s.blank.ret = i64_buf(4 * n) }
    mut i = 0
    while i < n {
        s.blank.ret[2 * i] = vm_blank(s.blank, s.fp + c.pool.d[list + i])
        s.blank.ret[2 * i + 1] = s.blank.last
        if s.calls.n == 8 && s.blank.ret[2 * i] != 0 {
            vm_blank_used(s, m, c.d[s.pc + 7])
            return false
        }
        i += 1
    }
    return true
}

// Behind a load with any, a store or an mfill, which has found its memory: bits go to the register, bytes become unwritten
fn vm_blank_memory(mut s: VmRun, mut mem: VmMem, r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    let a = r[s.fp + vm_place(c, m.ins.a[v])]
    let b = s.fp + vm_place(c, m.ins.b[v])
    if op == O_MFILL() {
        let n = r[s.fp + vm_place(c, m.ins.c[v])]
        if n > 0 && (vm_blank(s.blank, b) & 255) != 0 { vm_wipe_marks(mem, vm_find(mem, a, n, true), n) }
        return VM_NEXT()
    }
    let f = m.ins.k[v] & 15
    let n = vm_format_bytes(f)
    let q = vm_find(mem, a + (r[b] << ((m.ins.k[v] >> 4) & 15)) + m.ins.x[v], n, false)
    if op == O_LOAD() {
        let d = s.fp + c.place.d[v]
        let x = vm_blank_bytes(mem, q, min2(n, 8))
        s.blank.last = v
        vm_set_blank(s.blank, d, if f == M_F16() || f == M_BF16() { if x != 0 { vm_blank_all(T_F32()) } else { 0 } } else { vm_widened(f, m.ins.ty[v], x) })
        if f == M_V() { vm_set_blank(s.blank, d + 1, vm_blank_bytes(mem, q + 8, 8)) }
        return VM_NEXT()
    }
    let from = s.fp + c.place.d[m.ins.c[v]]
    let cut = f == M_F16() || f == M_BF16()         // rounding looks at every bit
    mut i = 0
    while i < n {
        let x = vm_blank(s.blank, from + i / 8)
        if (cut && x != 0) || (vm_lsr(x, 8 * (i & 7)) & 255) != 0 { vm_wipe_marks(mem, q + i, 1) }
        i += 1
    }
    return VM_NEXT()
}

// The blank bits of a number of n bytes at place q of the storage
fn vm_blank_bytes(mem: VmMem, q: int, n: int) -> int {
    mut x = 0
    mut i = 0
    while i < n {
        if ((mem.seen[(q + i) >> 3] >> ((q + i) & 7)) & 1) == 0 { x += 255 << (8 * i) }
        i += 1
    }
    return x
}

fn vm_wipe_marks(mut mem: VmMem, q: int, n: int) {
    mut i = q
    while i < q + n {
        mem.seen[i >> 3] = mem.seen[i >> 3] & ~(1 << (i & 7))
        i += 1
    }
}

// The blank bits of the operands stand in l.w like operands, so an operation that only moves bits is done with them
fn vm_blank_vector(mut s: VmRun, r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    let op = m.ins.op[v]
    if op == O_QCCLR() { s.blank.full = 0 - 1 }
    if op == O_CHKQC() && s.blank.full >= 0 {
        s.blank.last = s.blank.full
        return vm_blank_used(s, m, v)
    }
    if op == O_QCGET() {
        if s.blank.full >= 0 { s.blank.last = s.blank.full }
        vm_set_blank(s.blank, s.fp + c.place.d[v], b2i(s.blank.full >= 0))
        return VM_NEXT()
    }
    if op == O_QCCLR() || op == O_CHKQC() || op == O_PREFETCH() { return VM_NEXT() }
    mut any = 0
    mut i = 0
    while i < 3 {
        let u = if i == 0 { m.ins.a[v] } else if i == 1 { m.ins.b[v] } else { m.ins.c[v] }
        let at = s.fp + vm_place(c, u)
        s.l.w[2 * i] = vm_blank(s.blank, at)
        s.l.w[2 * i + 1] = if vm_type_of(m, u) == T_V() { vm_blank(s.blank, at + 1) } else { 0 }
        any = bor(any, bor(s.l.w[2 * i], s.l.w[2 * i + 1]))
        i += 1
    }
    s.l.w[6] = 0
    s.l.w[7] = 0
    if any != 0 {
        if op >= O_VAND() && op <= O_VBSL() { vm_blank_bits(s, r, c, m, v) }
        else if op == O_VTBL() { vm_blank_table(s, r, s.fp + c.place.d[m.ins.b[v]], m, v) }
        else if op <= O_VINS() || (op >= O_VSHL() && op <= O_VSAR()) || (op >= O_VZIP1() && op <= O_VREV()) || (op >= O_VEXTQ() && op <= O_VSHRN()) { vm_vector(s.l, s.op, m, v) }
        else { vm_blank_lanes(s.l, s.op, m, v) }
        if op >= O_VSQADD() && op <= O_VSQXTUN() && bor(s.l.w[6], s.l.w[7]) != 0 { s.blank.full = s.blank.last }
    }
    vm_set_blank(s.blank, s.fp + c.place.d[v], s.l.w[6])
    if m.ins.ty[v] == T_V() { vm_set_blank(s.blank, s.fp + c.place.d[v] + 1, s.l.w[7]) }
    return VM_NEXT()
}

fn vm_blank_bits(mut s: VmRun, r: i64_buf, c: VmCode, m: Ir, v: int) {
    let op = m.ins.op[v]
    mut i = 0
    while i < 2 {
        let x = r[s.fp + vm_place(c, m.ins.a[v]) + i]
        let y = r[s.fp + vm_place(c, m.ins.b[v]) + i]
        let a = s.l.w[i]
        let b = s.l.w[2 + i]
        let e = s.l.w[4 + i]
        s.l.w[6 + i] = if op == O_VAND() { vm_blank_and(x, y, a, b) }
            else if op == O_VOR() { vm_blank_and(~x, ~y, a, b) }
            else if op == O_VBSL() { bor(bor(x & b, ~x & e), a & bor(y ^ r[s.fp + c.place.d[m.ins.c[v]] + i], bor(b, e))) }
            else { bor(a, b) }
        i += 1
    }
}

// A byte is blank when it is so in the table, or when its place there is not known
fn vm_blank_table(mut s: VmRun, r: i64_buf, places: int, m: Ir, v: int) {
    vm_blank_fill(s.l.w, 2, 0)
    let lo = s.l.w[2]
    let hi = s.l.w[3]
    s.l.w[2] = r[places]
    s.l.w[3] = r[places + 1]
    vm_vector(s.l, s.op, m, v)
    s.l.w[6] = bor(s.l.w[6], lo)
    s.l.w[7] = bor(s.l.w[7], hi)
}

// Lanes that are computed: a lane of the result is blank as a whole when one of those it is made from has a blank bit
fn vm_blank_lanes(mut l: VmLanes, mut o: i64_buf, m: Ir, v: int) {
    let op = m.ins.op[v]
    let k = m.ins.k[v] & 3
    if (op >= O_VADDV() && op <= O_VUMAXV()) || (op >= O_VFADDV() && op <= O_VFMAXV()) {
        l.w[6] = vm_blank_all(m.ins.ty[v])
        return
    }
    if op == O_VSMULL() || op == O_VUMULL() {
        // First collect both sources of a product. Only the chosen half
        // participates, and its marks must extend to twice the lane width.
        l.w[0] = bor(l.w[0], l.w[2])
        l.w[1] = bor(l.w[1], l.w[3])
        vm_blank_fill(l.w, 0, k)
        vm_v_width(l, O_VSXTL(), k, m.ins.x[v])
        return
    }
    if op == O_VMULW() {
        // The high 32 bits of each operand are ignored.
        for j in irange(0, 2) { l.w[6 + j] = if (bor(l.w[j], l.w[2 + j]) & vm_mask(32)) != 0 { 0 - 1 } else { 0 } }
        return
    }
    let narrows = op == O_VFCUT() || op >= O_VSQXTN() && op <= O_VSQXTUN()
    let pairs = op == O_VSADALP() || op == O_VUADALP()
    let lane = if op == O_VSDOT() || op == O_VUDOT() { 2 } else if narrows || pairs { k + 1 } else { k }
    mut i = 0
    while i < 6 {
        vm_blank_fill(l.w, i, lane)
        i += 2
    }
    if narrows { vm_v_width(l, O_VXTN(), k, 0) }
    else if op == O_VFEXT() { vm_v_width(l, O_VSXTL(), k, m.ins.x[v]) }
    else if op == O_VADDP() {
        vm_vector(l, o, m, v)           // sums of two lanes that are 0 or -1
        vm_blank_fill(l.w, 6, k)
    } else {
        l.w[6] = bor(l.w[0], bor(l.w[2], l.w[4]))
        l.w[7] = bor(l.w[1], bor(l.w[3], l.w[5]))
    }
}

// Every lane of the vector at w[at] that has a bit gets all of them
fn vm_blank_fill(mut w: i64_buf, at: int, k: int) {
    let bits = 8 << k
    mut i = 0
    while i < 128 {
        let word = at + i / 64
        let lane = vm_mask(bits) << (i & 63)
        if (w[word] & lane) != 0 { w[word] = bor(w[word], lane) }
        i += bits
    }
}

// ---- decoding ----------------------------------------------------------------------------------------------------------------
fn vm_code_new() -> VmCode {
    return VmCode {
        d: i64_buf(4096), n: 8, pool: ints_new(256), fun: ints_new(64), place: ints_new(1024), row: ints_new(256),
        fix: ints_new(64), data: ints_new(256), move_to: ints_new(64), move_from: ints_new(64), mark: ints_new(256),
        projs: ints_new(64), graph: cfg_new(), name: bytes_new(64), words: 0, v: 0 - 1, plain: false, facts: false, blank: false,
        loops: ints_new(16), inside: ints_new(64), early: ints_new(16), early_next: ints_new(16),
        bad: 0, msg: bytes_new(256), cost: ints_new(256)
    }
}

// The pool begins with the places of the arguments of vm_first_call, so that many short runs do not make it longer
fn VM_FEW() -> int { return 64 }

// Forgets everything that was decoded
fn vm_code_reset(mut c: VmCode, m: Ir, plain: bool) {
    c.n = 8
    c.pool.n = 0
    while c.pool.n < VM_FEW() { ints_push(c.pool, c.pool.n + 1) }
    c.bad = 0
    c.plain = plain
    c.facts = plain && vm_has_flags(m, bor(MF_RO(), 0 - 65536))
    c.blank = plain && vm_has_flags(m, MF_ANY())
    c.d[7] = 0 - 1                      // row 0 ends the program: the first function returns to it
    ints_fill(c.fun, (m.fun.n + 1) * 8, 0)
    ints_fill(c.place, m.ins.n, 0)
    ints_fill(c.row, m.blk.n, 0)
    if plain {
        ints_fill(c.early, m.ins.n + 1, 0 - 1)
        ints_fill(c.early_next, m.ins.n, 0 - 1)
    }
}

// Is there a load or store with one of these bits? The tag stands above the lowest 16
fn vm_has_flags(m: Ir, bits: int) -> bool {
    mut v = 0
    while v < m.ins.n {
        if (m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_STORE() || m.ins.op[v] == O_LOADN()) && (m.ins.k[v] & bits) != 0 { return true }
        v += 1
    }
    return false
}

fn vm_malformed(mut c: VmCode, m: Ir, v: int, what: str) {
    if c.bad != 0 { return }
    c.bad = 1
    c.msg.n = 0
    vm_where(c.msg, m, v)
    put_str(c.msg, what)
    vm_quote(c.msg, m, v)
}

fn vm_row(mut c: VmCode, op: int, d: int, a: int, b: int, x: int, k: int, e: int) -> int {
    let at = c.n
    if at + 8 > len(c.d) { c.d = wider(c.d, len(c.d) * 2) }
    c.d[at] = op
    c.d[at + 1] = d
    c.d[at + 2] = a
    c.d[at + 3] = b
    c.d[at + 4] = x
    c.d[at + 5] = k
    c.d[at + 6] = e
    c.d[at + 7] = c.v
    c.n = at + 8
    return at
}

fn vm_place(c: VmCode, v: int) -> int { if v < 0 { return 0 } ; return c.place.d[v] }
fn vm_places(ty: int) -> int { if ty == T_V() { return 2 } ; return 1 }

// The address a name stands for: data, a function, or a C symbol that can only be passed around
fn vm_symbol(c: VmCode, m: Ir, name: int) -> int {
    if name < c.data.n && c.data.d[name] != 0 { return c.data.d[name] }
    let f = fun_find(m, name)
    if f >= 0 { return VM_CODE_AT() + 16 * f }
    return VM_CODE_AT() + (1 << 28) + 16 * name
}
fn VM_CODE_AT() -> int { return (2 << 30) + 65536 }

// Every value of a function gets a place in the frame. Constants and addresses are written when a call starts
fn vm_give_places(mut c: VmCode, m: Ir, f: int) {
    c.words = 1
    c.projs.n = 0
    mut i = 0
    while i < m.fun.nparams[f] {
        c.words += vm_places(m.pool.d[m.fun.params[f] + i])
        i += 1
    }
    c.fun.d[f * 8 + VF_CONST()] = c.pool.n
    i = 0
    while i < c.graph.order.n {
        mut v = m.blk.first[c.graph.order.d[i]]
        while v >= 0 {
            vm_give_place(c, m, f, v)
            v = m.ins.nx[v]
        }
        i += 1
    }
    c.fun.d[f * 8 + VF_CONSTS()] = (c.pool.n - c.fun.d[f * 8 + VF_CONST()]) / 2
}

fn vm_give_place(mut c: VmCode, m: Ir, f: int, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    vm_check(c, m, f, v)
    if op == O_PARAM() {
        // Values never change, so the argument itself is the value
        mut at = 1
        mut i = 0
        while i < m.ins.x[v] && i < m.fun.nparams[f] {
            at += vm_places(m.pool.d[m.fun.params[f] + i])
            i += 1
        }
        c.place.d[v] = at
        return
    }
    if ty == T_NONE() { return }
    c.place.d[v] = c.words
    c.words += vm_places(ty)
    if op == O_CONST() { vm_pair(c, c.place.d[v], if ty == T_F32() { vm_u32(m.ins.x[v]) } else { vm_fit(ty, m.ins.x[v]) }) }
    else if op == O_PROJ() { if m.ins.op[m.ins.a[v]] != O_LOADN() { ints_push(c.projs, v) } }
    else if op == O_ADDR() { vm_pair(c, c.place.d[v], vm_symbol(c, m, m.ins.x[v])) }
    else if op == O_UNDEF() {
        // A number nobody would choose, another one for every undef
        let x = 7595718147998050665 + v * 1000003
        vm_pair(c, c.place.d[v], if ty == T_F32() { vm_u32(x) } else { vm_fit(ty, x) })
        if ty == T_V() { vm_pair(c, c.place.d[v] + 1, ~x) }
    }
}

fn vm_pair(mut c: VmCode, a: int, b: int) {
    ints_push(c.pool, a)
    ints_push(c.pool, b)
}

fn vm_give_slots(mut c: VmCode, m: Ir, f: int) {
    c.fun.d[f * 8 + VF_SLOT()] = c.pool.n
    mut i = 0
    while i < c.graph.order.n {
        mut v = m.blk.first[c.graph.order.d[i]]
        while v >= 0 {
            if m.ins.op[v] == O_SLOT() { vm_pair(c, c.place.d[v], v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    c.fun.d[f * 8 + VF_SLOTS()] = (c.pool.n - c.fun.d[f * 8 + VF_SLOT()]) / 2
}

fn vm_decode(mut c: VmCode, m: Ir, f: int) {
    if m.fun.first[f] < 0 {
        vm_malformed(c, m, 0 - 1, "a function without a body is called: ")
        put_name(c.msg, m.names, m.fun.name[f])
        return
    }
    cfg_build(c.graph, m, f)
    if n_preds(c.graph, m.fun.first[f]) > 0 { vm_malformed(c, m, m.blk.first[m.fun.first[f]], "a jump leads to the first block") }
    vm_give_places(c, m, f)
    vm_give_slots(c, m, f)
    let first = c.n
    if c.plain {
        vm_find_loops(c, m)
        vm_find_early(c, m)
        vm_plain_early(c, m, m.ins.n)
    }
    let base = c.words
    c.fix.n = 0
    mut i = 0
    while i < c.graph.order.n && c.bad == 0 {
        let b = c.graph.order.d[i]
        c.row.d[b] = c.n
        mut v = m.blk.first[b]
        while v >= 0 {
            c.v = v
            if c.blank { vm_plain_blank(c, m, v, VM_BEFORE()) }
            if is_term(m, v) { vm_end_block(c, m, b, v, base, if i + 1 < c.graph.order.n { c.graph.order.d[i + 1] } else { 0 - 1 }) }
            else { vm_plain(c, m, v) }
            if c.blank { vm_plain_blank(c, m, v, VM_BEHIND()) }
            if c.plain { vm_plain_early(c, m, v) }
            v = m.ins.nx[v]
        }
        i += 1
    }
    if c.bad != 0 { return }
    i = 0
    while i < c.fix.n {
        let at = c.fix.d[i]
        if at >= 0 { c.d[at] = c.row.d[c.d[at]] } else { c.pool.d[0 - 1 - at] = c.row.d[c.pool.d[0 - 1 - at]] }
        i += 1
    }
    vm_costs(c, m, first)
    c.fun.d[f * 8 + VF_WORDS()] = c.words
    c.fun.d[f * 8 + VF_COST()] = c.cost.d[0]
    c.fun.d[f * 8 + VF_ROW()] = first
}

// Every jump pays for the rows from its target to the next jump, so each row that runs is counted once and only jumps count
fn vm_costs(mut c: VmCode, m: Ir, first: int) {
    ints_fill(c.cost, (c.n - first) / 8, 1)
    mut at = c.n - 8
    while at >= first {
        if !vm_is_jump(c, m, at) && at + 8 < c.n { c.cost.d[(at - first) / 8] = 1 + c.cost.d[(at - first) / 8 + 1] }
        at -= 8
    }
    at = first
    while at < c.n {
        let op = c.d[at]
        if op == VM_JUMP() || op == VM_BACK() { c.d[at + 5] = c.cost.d[(c.d[at + 4] - first) / 8] }
        else if op == VM_BRANCH() {
            c.d[at + 1] = c.cost.d[(c.d[at + 4] - first) / 8]
            c.d[at + 6] = c.cost.d[(c.d[at + 5] - first) / 8]
        } else if op == VM_RARE() && c.d[at + 7] >= 0 {
            if m.ins.op[c.d[at + 7]] == O_SWITCH() {
                c.d[at + 1] = c.cost.d[(c.d[at + 6] - first) / 8]
                mut i = 0
                while i < c.d[at + 5] {
                    let p = c.d[at + 4] + 3 * i
                    c.pool.d[p + 2] = c.cost.d[(c.pool.d[p + 1] - first) / 8]
                    i += 1
                }
            }
        }
        at += 8
    }
}

fn vm_is_jump(c: VmCode, m: Ir, at: int) -> bool {
    let op = c.d[at]
    if op == VM_JUMP() || op == VM_BACK() || op == VM_BRANCH() { return true }
    if op != VM_RARE() || c.d[at + 7] < 0 { return false }
    return is_term(m, c.d[at + 7])
}

// ---- what the strict mode looks at beside the instructions: rows whose value is -2 - v, x tells what to do
fn VM_TURN() -> int { return 0 }        // k = loops that are left + ((1 next round, 2 enters a loop, 0 neither) << 20)
fn VM_EARLY() -> int { return 1 }       // the access v could happen from here on; its own row follows
fn VM_BEFORE() -> int { return 2 }      // blank bits: what v needs and what it makes of them. k = routine of a callx
fn VM_BEHIND() -> int { return 3 }      //   the bytes that v has read or written
fn VM_MOVED() -> int { return 4 }       //   of the register a go to the register of the result
fn VM_TAKEN() -> int { return 5 }       //   of number k among the results of the last call go there

// Rows beside those of the instruction, for what belongs to the instruction alone
fn vm_aside(mut c: VmCode, what: int, d: int, a: int, k: int) {
    let v = c.v
    c.v = 0 - 2 - v
    vm_row(c, VM_RARE(), d, a, 0, what, k, 0)
    c.v = v
}

fn vm_plain_blank(mut c: VmCode, m: Ir, v: int, what: int) {
    let op = m.ins.op[v]
    if what == VM_BEHIND() {
        if op == O_STORE() || op == O_MFILL() || (op == O_LOAD() && (m.ins.k[v] & MF_ANY()) != 0) { vm_aside(c, what, 0, 0, 0) }
        return
    }
    if op <= O_UNDEF() || op == O_CALL() || op == O_FENCE() || op == O_PREFETCH() { return }
    if op >= O_JMP() && op <= O_UNREACH() && op != O_SWITCH() { return }        // what a function returns is looked at by vm_leave
    vm_aside(c, what, 0, 0, if op == O_CALLX() { vm_known(m, m.ins.x[v]) & 255 } else { 0 })
}

fn vm_move(mut c: VmCode, to: int, from: int) {
    vm_row(c, VM_MOVE(), to, from, 0, 0, 0, 0)
    if c.blank { vm_aside(c, VM_MOVED(), to, from, 0) }
}

fn vm_find_loops(mut c: VmCode, m: Ir) {
    c.loops.n = 0
    c.inside.n = 0
    mut i = 0
    while i < c.graph.order.n {
        let h = c.graph.order.d[i]
        if (m.blk.facts[h] & 1) != 0 && c.graph.header.d[h] == h { vm_find_inside(c, h) }
        i += 1
    }
}

// The natural loop of header h: what leads to a jump back to h without passing h
fn vm_find_inside(mut c: VmCode, h: int) {
    let at = c.inside.n
    mut i = 0
    while i < c.graph.order.n {
        ints_push(c.inside, 0)
        i += 1
    }
    ints_push(c.loops, h)
    c.inside.d[at + c.graph.num.d[h]] = 1
    c.graph.stack.n = 0
    vm_push_preds(c.graph, h, true)
    while c.graph.stack.n > 0 {
        let b = ints_pop(c.graph.stack)
        if c.inside.d[at + c.graph.num.d[b]] == 0 {
            c.inside.d[at + c.graph.num.d[b]] = 1
            vm_push_preds(c.graph, b, false)
        }
    }
}

fn vm_push_preds(mut g: Cfg, b: int, back: bool) {
    mut i = 0
    while i < n_preds(g, b) {
        let p = pred_at(g, b, i)
        if !back || dominates(g, b, p) { ints_push(g.stack, p) }
        i += 1
    }
}

// What the edge does to independent loops: how many it leaves + (what it begins << 20)
fn vm_crossing(c: VmCode, from: int, to: int) -> int {
    mut left = 0
    mut turn = 0
    mut i = 0
    while i < c.loops.n {
        let row = i * c.graph.order.n
        let was = c.inside.d[row + c.graph.num.d[from]] != 0
        if was && c.inside.d[row + c.graph.num.d[to]] == 0 { left += 1 }
        if c.loops.d[i] == to { turn = if was { 1 } else { 2 } }
        i += 1
    }
    return left + (turn << 20)
}

// An access with nt waits for the operand of its address that is known last; place m.ins.n stands for the start of the function
fn vm_find_early(mut c: VmCode, m: Ir) {
    c.early.d[m.ins.n] = 0 - 1
    mut i = 0
    while i < c.graph.order.n {
        mut v = m.blk.first[c.graph.order.d[i]]
        while v >= 0 {
            if (m.ins.op[v] == O_LOAD() || m.ins.op[v] == O_STORE()) && (m.ins.k[v] & MF_NT()) != 0 {
                let u = vm_later(c, m, m.ins.a[v], m.ins.b[v])
                c.early_next.d[v] = c.early.d[u]
                c.early.d[u] = v
            }
            v = m.ins.nx[v]
        }
        i += 1
    }
}

// These have their values from the start, wherever they stand
fn vm_is_fixed(m: Ir, v: int) -> bool {
    if v < 0 { return true }
    let op = m.ins.op[v]
    return op == O_CONST() || op == O_PARAM() || op == O_SLOT() || op == O_ADDR() || op == O_UNDEF()
}

// Of two operands of one instruction: the one that is defined behind the other. Both dominate it, so one dominates the other
fn vm_later(c: VmCode, m: Ir, u: int, w: int) -> int {
    if vm_is_fixed(m, w) { return if vm_is_fixed(m, u) { m.ins.n } else { u } }
    if vm_is_fixed(m, u) { return w }
    let x = c.graph.num.d[m.ins.blk[u]]
    let y = c.graph.num.d[m.ins.blk[w]]
    if x != y { return if x > y { u } else { w } }
    mut v = m.ins.nx[u]
    while v >= 0 {
        if v == w { return w }
        v = m.ins.nx[v]
    }
    return u
}

fn vm_plain_early(mut c: VmCode, m: Ir, v: int) {
    mut w = c.early.d[v]
    while w >= 0 {
        c.v = 0 - 2 - w
        vm_row(c, VM_RARE(), 0, vm_place(c, m.ins.a[w]), vm_place(c, m.ins.b[w]), VM_EARLY(), (m.ins.k[w] >> 4) & 15, 0)
        w = c.early_next.d[w]
    }
    c.v = v
}

// ---- edges
// Fills c.move_to and c.move_from with the places the phis of block `to` copy when it is entered from `from`
fn vm_moves(mut c: VmCode, m: Ir, from: int, to: int) {
    c.move_to.n = 0
    c.move_from.n = 0
    mut v = m.blk.first[to]
    while v >= 0 {
        if m.ins.op[v] != O_PHI() { return }
        mut found = 0 - 1
        mut i = 0
        while i < m.ins.b[v] {
            if m.pool.d[m.ins.a[v] + 2 * i] == from {
                let u = m.pool.d[m.ins.a[v] + 2 * i + 1]
                if found >= 0 && !vm_same_value(m, u, found) { vm_malformed(c, m, v, "two edges from the same block carry different values") }
                found = u
            }
            i += 1
        }
        if found < 0 {
            vm_malformed(c, m, v, "a phi has no value for an edge")
            return
        }
        i = 0
        while i < vm_places(m.ins.ty[v]) {
            ints_push(c.move_to, c.place.d[v] + i)
            ints_push(c.move_from, c.place.d[found] + i)
            i += 1
        }
        v = m.ins.nx[v]
    }
}

// The reader makes a constant for every literal, so two constants may be one value
fn vm_same_value(m: Ir, u: int, w: int) -> bool {
    return u == w || (m.ins.op[u] == O_CONST() && m.ins.op[w] == O_CONST() && m.ins.x[u] == m.ins.x[w])
}

// All copies of an edge happen at once: a source that an earlier copy would overwrite is saved behind the frame first
fn vm_edge(mut c: VmCode, m: Ir, from: int, to: int, base: int) {
    vm_moves(c, m, from, to)
    if c.bad != 0 { return }
    let turn = if c.plain { vm_crossing(c, from, to) } else { 0 }
    if turn != 0 { vm_aside(c, VM_TURN(), 0, 0, turn) }
    while c.mark.n < base { ints_push(c.mark, 0) }
    mut spare = base
    mut i = 0
    while i < c.move_to.n {
        if c.mark.d[c.move_from.d[i]] != 0 {
            vm_move(c, spare, c.move_from.d[i])
            c.move_from.d[i] = spare
            spare += 1
        }
        c.mark.d[c.move_to.d[i]] = 1
        i += 1
    }
    c.words = max2(c.words, spare)
    i = 0
    while i < c.move_to.n {
        c.mark.d[c.move_to.d[i]] = 0
        if c.move_to.d[i] != c.move_from.d[i] { vm_move(c, c.move_to.d[i], c.move_from.d[i]) }
        i += 1
    }
}

fn vm_jump(mut c: VmCode, to: int) {
    if c.row.d[to] != 0 {
        vm_row(c, VM_BACK(), 0, 0, 0, c.row.d[to], 0, 0)
    } else {
        let at = vm_row(c, VM_JUMP(), 0, 0, 0, to, 0, 0)
        ints_push(c.fix, at + 4)
    }
}

// Where a branch out of `from` goes: the number c.d[at] (or of the pool) becomes the row of the block, or of copies on the way
fn vm_way(mut c: VmCode, m: Ir, from: int, to: int, base: int, at: int) {
    let first = m.blk.first[to]
    let row = if c.row.d[to] != 0 || m.ins.op[first] == O_PHI() || (c.plain && vm_crossing(c, from, to) != 0) { c.n } else { 0 }
    if at >= 0 { c.d[at] = if row != 0 { row } else { to } } else { c.pool.d[0 - 1 - at] = if row != 0 { row } else { to } }
    if row == 0 {
        ints_push(c.fix, at)
        return
    }
    vm_edge(c, m, from, to, base)
    vm_jump(c, to)
}

fn vm_end_block(mut c: VmCode, m: Ir, b: int, v: int, base: int, next: int) {
    let op = m.ins.op[v]
    if op == O_JMP() {
        let to = m.ins.b[v]
        vm_edge(c, m, b, to, base)
        if to != next { vm_jump(c, to) }
    } else if op == O_BR() {
        let at = vm_row(c, VM_BRANCH(), 0, vm_place(c, m.ins.a[v]), 0, 0, 0, 0)
        vm_way(c, m, b, m.ins.b[v], base, at + 4)
        vm_way(c, m, b, m.ins.c[v], base, at + 5)
    } else if op == O_SWITCH() {
        let n = m.ins.x[v]
        let list = c.pool.n
        mut i = 0
        while i < n {
            vm_pair(c, m.pool.d[m.ins.b[v] + 2 * i], 0)
            ints_push(c.pool, 0)
            i += 1
        }
        let at = vm_row(c, VM_RARE(), 0, vm_place(c, m.ins.a[v]), 0, list, n, 0)
        i = 0
        while i < n {
            vm_way(c, m, b, m.pool.d[m.ins.b[v] + 2 * i + 1], base, 0 - 1 - (list + 3 * i + 1))
            i += 1
        }
        vm_way(c, m, b, m.ins.c[v], base, at + 6)
    } else if op == O_RET() {
        let list = c.pool.n
        mut i = 0
        while i < m.ins.b[v] {
            vm_give_words(c, m, use_at(m, v, i), 2)
            i += 1
        }
        vm_row(c, VM_RARE(), 0, 0, 0, list, 2 * m.ins.b[v], 0)
    } else {
        vm_row(c, VM_RARE(), 0, 0, 0, 0, 0, 0)
    }
}

// The places of a value go to the pool, filled up to n with the place that is always 0
fn vm_give_words(mut c: VmCode, m: Ir, v: int, n: int) {
    let have = vm_places(m.ins.ty[v])
    mut i = 0
    while i < max2(n, have) {
        ints_push(c.pool, if i < have { c.place.d[v] + i } else { 0 })
        i += 1
    }
}

// ---- the rest of a block
// The row of the loop for an integer operation or comparison, 0 = there is none
fn vm_quick(op: int, ty: int) -> int {
    let w = b2i(ty == T_I32())
    if op == O_ADD() { return VM_ADD() + w }
    if op == O_SUB() { return VM_SUB() + w }
    if op == O_MUL() { return VM_MUL() + w }
    if op == O_AND() { return VM_AND() }
    if op == O_OR() { return VM_OR() }
    if op == O_XOR() { return VM_XOR() }
    if op == O_SHL() { return VM_SHL() + w }
    if op == O_SAR() { return VM_SAR() }
    if op == O_SHR() && w == 0 { return VM_SHR() }
    if op == O_SEXT() { return VM_MOVE() }
    if op == O_ZEXT() { return VM_ZEXT() }
    if op == O_TRUNC() { return VM_TRUNC() }
    return 0
}

fn vm_plain(mut c: VmCode, m: Ir, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    if op == O_PROJ() { if m.ins.op[m.ins.a[v]] == O_LOADN() { vm_row(c, VM_RARE(), vm_place(c, v), 0, 0, 0, 0, 0) ; return } }
    if op <= O_UNDEF() || op == O_FENCE() || op == O_PREFETCH() { return }
    if op >= O_CALL() && op <= O_CALLX() {
        vm_plain_call(c, m, v)
        return
    }
    let d = vm_place(c, v)
    if op == O_LOADN() || op == O_STOREN() { vm_row(c, VM_RARE(), if op == O_LOADN() { d } else { 0 }, 0, 0, 0, 0, 0) ; return }
    if op == O_QCCLR() || op == O_CHKQC() || op == O_QCGET() {
        vm_row(c, VM_RARE(), if op == O_QCGET() { d } else { 0 }, 0, 0, 0, 0, 0)
        return
    }
    let a = vm_place(c, m.ins.a[v])
    let b = vm_place(c, m.ins.b[v])
    let e = vm_place(c, m.ins.c[v])
    if op == O_LOAD() || op == O_STORE() { vm_plain_access(c, m, v, if op == O_LOAD() { d } else { e }, a, b) }
    else if op >= O_FADD() && op <= O_BITS() || op == O_FCMP() { vm_plain_float(c, m, v) }
    else if op == O_SELECT() {
        vm_row(c, VM_SELECT(), d, b, e, 0, 0, a)
        if ty == T_V() { vm_row(c, VM_SELECT(), d + 1, b + 1, e + 1, 0, 0, a) }
    }
    else if op == O_CHK() { vm_row(c, VM_CHK(), 0, a, 0, m.ins.x[v], 0, 0) }
    else if op == O_CHKIDX() { vm_row(c, if c.plain { VM_RARE() } else { VM_CHKIDX() }, 0, a, b, m.ins.x[v], 0, 0) }
    else if op == O_ICMP() && !c.plain { vm_plain_compare(c, m.ins.k[v] & 255, d, a, b) }
    else {
        // Checked numbers of 64 bits are the usual ones: the row of the unchecked operation, x = 1
        let sure = !c.plain && ty == T_I64() && (op == O_SADDT() || op == O_SSUBT() || op == O_SMULT())
        let q = if c.plain { 0 } else { vm_quick(if sure { op - O_SADDT() + O_ADD() } else { op }, ty) }
        vm_row(c, q, d, a, b, b2i(sure), if ty == T_I32() { 31 } else { 63 }, e)
    }
}

fn vm_plain_compare(mut c: VmCode, cond: int, d: int, a: int, b: int) {
    if cond == C_EQ() { vm_row(c, VM_EQ(), d, a, b, 0, 0, 0) }
    else if cond == C_NE() { vm_row(c, VM_NE(), d, a, b, 0, 0, 0) }
    else if cond == C_LT() { vm_row(c, VM_LT(), d, a, b, 0, 0, 0) }
    else if cond == C_LE() { vm_row(c, VM_LE(), d, a, b, 0, 0, 0) }
    else if cond == C_GT() { vm_row(c, VM_LT(), d, b, a, 0, 0, 0) }
    else if cond == C_GE() { vm_row(c, VM_LE(), d, b, a, 0, 0, 0) }
    else if cond == C_ULT() { vm_row(c, VM_ULT(), d, a, b, 0, 0, 0) }
    else if cond == C_ULE() { vm_row(c, VM_ULE(), d, a, b, 0, 0, 0) }
    else if cond == C_UGT() { vm_row(c, VM_ULT(), d, b, a, 0, 0, 0) }
    else { vm_row(c, VM_ULE(), d, b, a, 0, 0, 0) }
}

// The loop itself moves numbers of up to eight bytes, vm_load and vm_store do the rest and everything that fails
fn vm_plain_access(mut c: VmCode, m: Ir, v: int, value: int, a: int, b: int) {
    let f = m.ins.k[v] & 15
    let n = vm_format_bytes(f)
    let special = c.plain || f == M_F16() || f == M_BF16() || f == M_V()
    let load = m.ins.op[v] == O_LOAD()
    let signed = f == M_I8() || f == M_I16() || f == M_I32() || (f == M_U32() && m.ins.ty[v] == T_I32())
    let mask = if load && signed { 0 - 1 } else { vm_mask(8 * n) }
    vm_row(c, if special { VM_RARE() } else if load { VM_LOAD() } else { VM_STORE() }, value, a, b, m.ins.x[v], ((m.ins.k[v] >> 4) & 15) + (n << 8), mask)
}

fn vm_plain_float(mut c: VmCode, m: Ir, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let k = m.ins.k[v]
    let d = vm_place(c, v)
    let a = vm_place(c, m.ins.a[v])
    let b = vm_place(c, m.ins.b[v])
    if op == O_FCMP() {
        vm_row(c, VM_FCMP(), d, a, b, 50 + b2i((k >> 8) == T_F64()), vm_outcomes(k & 255), 0)
    } else if op == O_BITS() {
        vm_row(c, if ty == T_I32() { VM_TRUNC() } else if ty == T_F32() { VM_ZEXT() } else { VM_MOVE() }, d, a, 0, 0, 0, 0)
    } else if op == O_FEXT() || op == O_FCUT() {
        vm_row(c, VM_FLOAT(), d, a, 0, if op == O_FEXT() { 48 } else { 49 }, 0, 0)
    } else if op >= O_SITOF() && op <= O_UITOF() {
        vm_row(c, VM_FLOAT(), d, a, 0, vm_convert_op(op, k, ty), 0, 0)
    } else if op >= O_FTOSI() {
        vm_row(c, VM_FLOAT(), d, a, 0, vm_convert_op(op, ty, k), 0, 0)
        if ty == T_I32() { vm_row(c, VM_TRUNC(), d, d, 0, 0, 0, 0) }
    } else {
        vm_row(c, VM_FLOAT(), d, a, b, vm_float_op(op, ty), 0, vm_place(c, m.ins.c[v]))
    }
}

fn vm_plain_call(mut c: VmCode, m: Ir, v: int) {
    let op = m.ins.op[v]
    let list = c.pool.n
    mut i = b2i(op == O_CALLP())        // the address is not an argument
    while i < m.ins.b[v] {
        vm_give_words(c, m, use_at(m, v, i), 1)
        i += 1
    }
    let n = c.pool.n - list
    if op == O_CALLX() {
        let known = vm_known(m, m.ins.x[v])
        vm_check_callx(c, m, v, known)
        let extra_c = if (known & 255) == VM_X_C() { vm_c_address(c, m, m.ins.x[v]) } else if (known & 255) == VM_X_EXP_SUB_LANES32() { vm_c_expf(c) } else { 0 }
        vm_row(c, VM_RARE(), vm_place(c, v), 0, 0, list, n + ((known & 255) << 8), extra_c)
        if (known & 255) == VM_X_SHUT() { vm_take(c, m, v, 0) }     // it is the result of a function of the module
        return
    }
    vm_row(c, VM_RARE(), 0, if op == O_CALLP() { vm_place(c, use_at(m, v, 0)) } else { 0 }, 0, list, n, if op == O_CALL() { fun_find(m, m.ins.x[v]) } else { 0 })
    vm_take(c, m, v, 0)
    i = 0
    while i < c.projs.n {
        let p = c.projs.d[i]
        if m.ins.a[p] == v { vm_take(c, m, p, m.ins.x[p]) }
        i += 1
    }
}

// Copies result i of the call that has just returned to its place
fn vm_take(mut c: VmCode, m: Ir, v: int, i: int) {
    if m.ins.ty[v] == T_NONE() { return }
    mut j = 0
    while j < vm_places(m.ins.ty[v]) {
        vm_row(c, VM_TAKE(), c.place.d[v] + j, 0, 0, 2 * i + j, 0, 0)
        if c.blank { vm_aside(c, VM_TAKEN(), c.place.d[v] + j, 0, 2 * i + j) }
        j += 1
    }
}

// ---- functions outside the module --------------------------------------------------------------------------------------------
fn VM_X_PRINT() -> int { return 1 }
fn VM_X_PRINT_F64() -> int { return 2 }
fn VM_X_ALLOC() -> int { return 3 }
fn VM_X_OUT() -> int { return 4 }
fn VM_X_FLUSH() -> int { return 5 }
fn VM_X_MORE() -> int { return 6 }
fn VM_X_FREE() -> int { return 7 }
fn VM_X_RESET() -> int { return 8 }
fn VM_X_JOIN() -> int { return 9 }
fn VM_X_CLOSE() -> int { return 10 }
fn VM_X_LIMIT() -> int { return 11 }
fn VM_X_C() -> int { return 12 }        // a mathematical function of C
fn VM_X_GIVE() -> int { return 13 }
fn VM_X_GROW() -> int { return 14 }
fn VM_X_HAND() -> int { return 15 }
fn VM_X_SHUT() -> int { return 16 }     // rt_entry_close, this one and all behind it take an entry
fn VM_X_END() -> int { return 17 }
fn VM_X_MOVE() -> int { return 18 }
fn VM_X_PANIC() -> int { return 19 }
fn VM_X_UTF8() -> int { return 72 }      // rk_utf8_check
fn VM_X_PAGE() -> int { return 75 }      // rt_ring_page
fn VM_X_GROUP() -> int { return 73 }     // optional group of channel transfers
fn VM_X_MEMCMP() -> int { return 20 }
fn VM_X_EXIT() -> int { return 24 }
fn VM_X_MEMMOVE() -> int { return 21 }
fn VM_X_RANDOM() -> int { return 22 }
fn VM_X_MAP_SEED() -> int { return 76 } // fixed-size Map seed in native-target RIR
fn VM_X_ERR() -> int { return 23 }        // text to standard error
fn VM_X_LOCK() -> int { return 25 }     // rt_lock, rt_lock_reset, rt_unlock: docs/runtime.md 4
fn VM_X_RELOCK() -> int { return 26 }
fn VM_X_UNLOCK() -> int { return 27 }
fn VM_X_WAIT() -> int { return 28 }     // rt_wait, rt_wake: words that tasks wait on
fn VM_X_WAKE() -> int { return 29 }
fn VM_X_OWN() -> int { return 30 }      // rt_region_own, rt_region_use
fn VM_X_USE() -> int { return 31 }
fn VM_X_RUN() -> int { return 32 }      // rt_run: code whose failure is a value
fn VM_X_PAR() -> int { return 33 }      // rt_par
fn VM_X_TEXT() -> int { return 34 }     // rt_trap_text
fn VM_X_PASS() -> int { return 35 }     // rt_trap_pass
fn VM_X_PRODUCT() -> int { return 36 }  // rt_product_f32
fn VM_X_PRODUCT8() -> int { return 37 } // rt_product_f64
fn VM_X_NOWORK() -> int { return 38 }   // their work memory: none is needed here
fn VM_X_PRODUCT_T() -> int { return 69 } // rt_product_f32_t
fn VM_X_GEMV32() -> int { return 70 }   // rt_product_gemv_f32
fn VM_X_GEMV64() -> int { return 71 }   // rt_product_gemv_f64
fn VM_X_NO_KERNEL() -> int { return 74 } // optional native kernel, use the library fallback
fn VM_X_GPU_STATS() -> int { return 77 } // no native submissions in the interpreter
fn VM_X_AXPY32() -> int { return 60 }   // rt_axpy_f32
fn VM_X_AXPY64() -> int { return 61 }   // rt_axpy_f64
fn VM_X_SCALE32() -> int { return 62 }  // rt_scale_f32
fn VM_X_SCALE64() -> int { return 63 }  // rt_scale_f64
fn VM_X_DOT_LANES32() -> int { return 64 } // rt_dot_add_f32_lanes
fn VM_X_DOT_LANES64() -> int { return 65 } // rt_dot_add_f64_lanes
fn VM_X_EXP_SUB_LANES32() -> int { return 66 } // rt_exp_sub_lanes_f32
fn VM_X_BYTE() -> int { return 67 }
fn VM_X_PAIR() -> int { return 68 }
fn VM_X_NEW() -> int { return 40 }      // rt_task_new and the other routines for tasks, see vm_crew
fn VM_X_SPAWN() -> int { return 41 }
fn VM_X_AWAIT() -> int { return 42 }    // rt_join
fn VM_X_DROP() -> int { return 43 }
fn VM_X_OPEN() -> int { return 44 }     // rt_scope_begin, rt_scope_end
fn VM_X_DONE() -> int { return 45 }
fn VM_X_OVER() -> int { return 46 }     // rt_is_finished
fn VM_X_CANCEL() -> int { return 47 }
fn VM_X_ASKED() -> int { return 48 }    // rt_cancelled
fn VM_X_NOW() -> int { return 49 }
fn VM_X_SAID() -> int { return 50 }     // rt_trap_message, rt_trap_place
fn VM_X_WHERE() -> int { return 51 }
fn VM_X_DEAL() -> int { return 52 }     // rt_region_deal: only saves memory, nothing is done here
fn VM_X_SPIN() -> int { return 53 }
fn VM_X_RING() -> int { return 54 }     // and the five behind it: rt_ring_*, vm_ring
fn VM_X_PARS() -> int { return 39 }     // rt_par_regions
fn VM_MIXED() -> int { return 15 }      // in vm_routine: the arguments have different types, which nobody compares

// Number of the routine + (arguments << 8) + (their type << 12) + (type of the result << 16), 0 = not known here
fn vm_known(m: Ir, name: int) -> int {
    if name_is(m.names, name, "rt_vm_kernel") { return vm_routine(VM_X_KERNEL(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_test_print") { return vm_routine(VM_X_PRINT(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_test_print_f64") { return vm_routine(VM_X_PRINT_F64(), 1, T_F64(), T_NONE()) }
    if name_is(m.names, name, "rt_test_alloc") { return vm_routine(VM_X_ALLOC(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_out") { return vm_routine(VM_X_OUT(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_flush") { return vm_routine(VM_X_FLUSH(), 0, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_region_more") { return vm_routine(VM_X_MORE(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_region_free") { return vm_routine(VM_X_FREE(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_region_reset") { return vm_routine(VM_X_RESET(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_region_join") { return vm_routine(VM_X_JOIN(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_region_hand") { return vm_routine(VM_X_HAND(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_region_close") { return vm_routine(VM_X_CLOSE(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_region_own") { return vm_routine(VM_X_OWN(), 0, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_region_use") { return vm_routine(VM_X_USE(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_run") { return vm_routine(VM_X_RUN(), 3, T_I64(), T_I32()) }
    if name_is(m.names, name, "rt_par") { return vm_routine(VM_X_PAR(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_par_regions") { return vm_routine(VM_X_PARS(), 7, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_task_new") { return vm_routine(VM_X_NEW(), 0, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_spawn") { return vm_routine(VM_X_SPAWN(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_join") { return vm_routine(VM_X_AWAIT(), 1, T_I64(), T_I32()) }
    if name_is(m.names, name, "rt_task_drop") { return vm_routine(VM_X_DROP(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_scope_begin") { return vm_routine(VM_X_OPEN(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_scope_end") { return vm_routine(VM_X_DONE(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_is_finished") { return vm_routine(VM_X_OVER(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_cancel") { return vm_routine(VM_X_CANCEL(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_cancelled") { return vm_routine(VM_X_ASKED(), 0, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_deadline") { return vm_routine(VM_X_DEADLINE(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_now") { return vm_routine(VM_X_NOW(), 0, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_trap_message") { return vm_routine(VM_X_SAID(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_trap_place") { return vm_routine(VM_X_WHERE(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_trap_text") { return vm_routine(VM_X_TEXT(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_trap_pass") { return vm_routine(VM_X_PASS(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_region_deal") { return vm_routine(VM_X_DEAL(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_ring_write_span") || name_is(m.names, name, "rt_ring_read_span") { return vm_routine(VM_X_GROUP(), 4, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_ring_write128") || name_is(m.names, name, "rt_ring_read128") { return vm_routine(VM_X_GROUP(), 2, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_ring_guard") { return vm_routine(VM_X_GROUP(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_ring_reuse") { return vm_routine(VM_X_GROUP(), 2, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_ring_page") { return vm_routine(VM_X_PAGE(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_ring_put") { return vm_routine(VM_X_RING(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_ring_take") { return vm_routine(VM_X_RING() + 1, 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_ring_look") { return vm_routine(VM_X_RING() + 2, 2, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_ring_close") { return vm_routine(VM_X_RING() + 3, 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_ring_leave") { return vm_routine(VM_X_RING() + 5, 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_ring_len") { return vm_routine(VM_X_RING() + 4, 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_spin") { return vm_routine(VM_X_SPIN(), 0, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_region_give") { return vm_routine(VM_X_GIVE(), 3, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_region_grow") { return vm_routine(VM_X_GROW(), 4, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_entry_close") { return vm_routine(VM_X_SHUT(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_entry_end") { return vm_routine(VM_X_END(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_entry_hand") { return vm_routine(VM_X_MOVE(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_entry_move") { return vm_routine(VM_X_MOVE(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_memory_limit") { return vm_routine(VM_X_LIMIT(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_panic") { return vm_routine(VM_X_PANIC(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_proc_exit") { return vm_routine(VM_X_EXIT(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rk_find_byte") { return vm_routine(VM_X_BYTE(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rk_find_pair") { return vm_routine(VM_X_PAIR(), 5, T_I64(), T_I64()) }
    if name_is(m.names, name, "rk_utf8_check") { return vm_routine(VM_X_UTF8(), 2, T_I64(), T_I64()) }
    if name_is(m.names, name, "memcmp") { return vm_routine(VM_X_MEMCMP(), 3, T_I64(), T_I32()) }
    if name_is(m.names, name, "rt_err") { return vm_routine(VM_X_ERR(), 2, T_I64(), T_NONE()) }
    // RIR made for a native target can contain the two platform paths
    // of core.map. Use the same VM semantics as the interpreter target.
    if name_is(m.names, name, "rt_random") || name_is(m.names, name, "arc4random_buf") { return vm_routine(VM_X_RANDOM(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_map_seed") { return vm_routine(VM_X_MAP_SEED(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "memmove") || name_is(m.names, name, "memcpy") { return vm_routine(VM_X_MEMMOVE(), 3, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_lock") { return vm_routine(VM_X_LOCK(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_lock_reset") { return vm_routine(VM_X_RELOCK(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_unlock") { return vm_routine(VM_X_UNLOCK(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_wait") { return vm_routine(VM_X_WAIT(), 3, VM_MIXED(), T_I64()) }
    if name_is(m.names, name, "rt_wake") { return vm_routine(VM_X_WAKE(), 2, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_product_f32") { return vm_routine(VM_X_PRODUCT(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_product_f64") { return vm_routine(VM_X_PRODUCT8(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_product_f32_t") { return vm_routine(VM_X_PRODUCT_T(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_product_gemv_f32") { return vm_routine(VM_X_GEMV32(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_product_gemv_f64") { return vm_routine(VM_X_GEMV64(), 1, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_axpy_f32") { return vm_routine(VM_X_AXPY32(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_axpy_f64") { return vm_routine(VM_X_AXPY64(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_scale_f32") { return vm_routine(VM_X_SCALE32(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_scale_f64") { return vm_routine(VM_X_SCALE64(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_dot_add_f32_lanes") { return vm_routine(VM_X_DOT_LANES32(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_dot_add_f64_lanes") { return vm_routine(VM_X_DOT_LANES64(), 4, T_I64(), T_NONE()) }
    if name_is(m.names, name, "rt_exp_sub_lanes_f32") { return vm_routine(VM_X_EXP_SUB_LANES32(), 5, T_I64(), T_NONE()) }
    // Tensor.matmul and matvec try the native accelerator first. Their checked
    // Rush loops handle a nonzero return without exposing VM pointers to C.
    if name_is(m.names, name, "rt_rk_gemm_f32") || name_is(m.names, name, "rt_rk_gemm_f64") || name_is(m.names, name, "rt_amx_sgemm") {
        return vm_routine(VM_X_NO_KERNEL(), 1, T_I64(), T_I64())
    }
    if name_is(m.names, name, "rt_rk_gemv_f32") || name_is(m.names, name, "rt_rk_gemv_f64") ||
       name_is(m.names, name, "rt_rk_gemv_f16") || name_is(m.names, name, "rt_rk_gemv_bf16") {
        return vm_routine(VM_X_NO_KERNEL(), 6, T_I64(), T_I64())
    }
    if name_is(m.names, name, "rt_rk_unpack_quant") { return vm_routine(VM_X_NO_KERNEL(), 4, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_rk_unpack_q5_0") || name_is(m.names, name, "rt_rk_gemv_q5_0") {
        return vm_routine(VM_X_NO_KERNEL(), 5, T_I64(), T_I64())
    }
    if name_is(m.names, name, "rt_rk_gemv_quant") { return vm_routine(VM_X_NO_KERNEL(), 7, T_I64(), T_I64()) }
    // Recorded matmul and attention can contain both CPU and Metal paths.
    // The VM cannot give its addresses to a device. Report the capability
    // as absent and return ENOTSUP for direct accelerator requests.
    if name_is(m.names, name, "rt_mps_available") || name_is(m.names, name, "rt_rk_features") || name_is(m.names, name, "rt_amx_available") ||
       name_is(m.names, name, "rt_cublas_available") || name_is(m.names, name, "rt_cudnn_available") || name_is(m.names, name, "rt_nccl_available") {
        return vm_routine(VM_X_NOWORK(), 0, T_I64(), T_I64())
    }
    if name_is(m.names, name, "rt_mps_matmul") || name_is(m.names, name, "rt_metal_flash_attn") || name_is(m.names, name, "rt_metal_simdgroup_gemm") { return vm_routine(VM_X_NO_KERNEL(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_mps_softmax") { return vm_routine(VM_X_NO_KERNEL(), 5, T_I64(), T_I64()) }
    // A zero return asks for the original checked loops.
    if name_is(m.names, name, "rt_shifted_sum_f64") { return vm_routine(VM_X_NOWORK(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_product_f32_work") || name_is(m.names, name, "rt_product_f64_work") || name_is(m.names, name, "rt_product_f32_t_work") { return vm_routine(VM_X_NOWORK(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_gpu_keep") { return vm_routine(VM_X_NOWORK(), 2, T_I64(), T_NONE()) }
    // CPU-emulated kernels are not a device. Report no devices even
    // when the host compiler itself has a native GPU backend.
    if name_is(m.names, name, "rt_gpu_open") { return vm_routine(VM_X_NO_KERNEL(), 0, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_gpu_info") { return vm_routine(VM_X_NO_KERNEL(), 1, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_gpu_name") { return vm_routine(VM_X_NOWORK(), 2, T_I64(), T_I64()) }
    if name_is(m.names, name, "rt_gpu_stats") { return vm_routine(VM_X_GPU_STATS(), 1, T_I64(), T_NONE()) }
    let one = vm_c1(m, name)
    if one != 0 { return vm_routine(VM_X_C(), 1, one, one) }
    let two = vm_c2(m, name)
    if two != 0 { return vm_routine(VM_X_C(), 2, two, two) }
    return vm_sys_known(m, name)
}

fn vm_routine(id: int, args: int, ty: int, result: int) -> int { return id + (args << 8) + (ty << 12) + (result << 16) }

// The type a mathematical function works on when `name` is `base` (f64) or `base` with an f (f32), else 0
fn vm_c_type(m: Ir, name: int, base: str) -> int {
    if name_is(m.names, name, base) { return T_F64() }
    let n = len(base)
    let at = m.names.start.d[name]
    if m.names.size.d[name] != n + 1 { return 0 }
    mut i = 0
    while i < n {
        if m.names.text.d[at + i] != base[i] { return 0 }
        i += 1
    }
    return if m.names.text.d[at + n] == 102 { T_F32() } else { 0 }
}

fn vm_c1(m: Ir, name: int) -> int {
    mut t = vm_c_type(m, name, "sin")
    if t == 0 { t = vm_c_type(m, name, "cos") }
    if t == 0 { t = vm_c_type(m, name, "tan") }
    if t == 0 { t = vm_c_type(m, name, "asin") }
    if t == 0 { t = vm_c_type(m, name, "acos") }
    if t == 0 { t = vm_c_type(m, name, "atan") }
    if t == 0 { t = vm_c_type(m, name, "sinh") }
    if t == 0 { t = vm_c_type(m, name, "cosh") }
    if t == 0 { t = vm_c_type(m, name, "tanh") }
    if t == 0 { t = vm_c_type(m, name, "exp") }
    if t == 0 { t = vm_c_type(m, name, "exp2") }
    if t == 0 { t = vm_c_type(m, name, "expm1") }
    if t == 0 { t = vm_c_type(m, name, "log") }
    if t == 0 { t = vm_c_type(m, name, "log2") }
    if t == 0 { t = vm_c_type(m, name, "log10") }
    if t == 0 { t = vm_c_type(m, name, "log1p") }
    if t == 0 { t = vm_c_type(m, name, "cbrt") }
    if t == 0 { t = vm_c_type(m, name, "sqrt") }
    if t == 0 { t = vm_c_type(m, name, "floor") }
    if t == 0 { t = vm_c_type(m, name, "ceil") }
    if t == 0 { t = vm_c_type(m, name, "trunc") }
    if t == 0 { t = vm_c_type(m, name, "round") }
    return t
}

fn vm_c2(m: Ir, name: int) -> int {
    mut t = vm_c_type(m, name, "pow")
    if t == 0 { t = vm_c_type(m, name, "atan2") }
    if t == 0 { t = vm_c_type(m, name, "fmod") }
    if t == 0 { t = vm_c_type(m, name, "hypot") }
    if t == 0 { t = vm_c_type(m, name, "fmin") }
    if t == 0 { t = vm_c_type(m, name, "fmax") }
    return t
}

fn vm_c_address(mut c: VmCode, m: Ir, name: int) -> int {
    c.name.n = 0
    put_name(c.name, m.names, name)
    put(c.name, 0)
    return host_find(c.name.d)
}

fn vm_c_expf(mut c: VmCode) -> int {
    c.name.n = 0
    put(c.name, 101)
    put(c.name, 120)
    put(c.name, 112)
    put(c.name, 102)
    put(c.name, 0)
    return host_find(c.name.d)
}

fn vm_check_callx(mut c: VmCode, m: Ir, v: int, known: int) {
    if known == 0 {
        vm_malformed(c, m, v, "the interpreter does not know this C function")
        return
    }
    if m.ins.b[v] != ((known >> 8) & 15) { vm_malformed(c, m, v, "wrong number of arguments") }
    if (m.ins.k[v] >> 16) != 0 { vm_malformed(c, m, v, "the function is not variadic") }
    mut i = 0
    while i < m.ins.b[v] {
        if ((known >> 12) & 15) != VM_MIXED() && m.ins.ty[use_at(m, v, i)] != ((known >> 12) & 15) { vm_malformed(c, m, v, "an argument has the wrong type") }
        i += 1
    }
    if m.ins.ty[v] != T_NONE() && m.ins.ty[v] != (known >> 16) { vm_malformed(c, m, v, "the function gives another type") }
    i = 0
    while i < c.projs.n {
        if m.ins.a[c.projs.d[i]] == v { vm_malformed(c, m, v, "the function has one result") }
        i += 1
    }
}

// ---- what verify_ir does not look at: types, shapes and numbers of single operations ---------------------------------------
fn vm_is_int(ty: int) -> bool { return ty == T_I32() || ty == T_I64() }
fn vm_is_float(ty: int) -> bool { return ty == T_F32() || ty == T_F64() }
fn vm_is_power(x: int) -> bool { return x > 0 && (x & (x - 1)) == 0 }
fn vm_type_of(m: Ir, v: int) -> int { if v < 0 { return T_NONE() } ; return m.ins.ty[v] }

fn vm_check(mut c: VmCode, m: Ir, f: int, v: int) {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let ok = if op >= O_VSPLAT() { vm_check_vector(m, v) } else if op >= O_LOAD() { vm_check_memory(m, v) } else if op < O_ADD() { vm_check_source(m, f, v) } else { vm_check_number(op, ty, m.ins.k[v]) }
    if !ok { vm_malformed(c, m, v, "the operation does not exist in this form") }
}

fn vm_check_source(m: Ir, f: int, v: int) -> bool {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let x = m.ins.x[v]
    if op == O_CONST() { return vm_is_int(ty) || vm_is_float(ty) }
    if op == O_PARAM() { return x >= 0 && x < m.fun.nparams[f] && m.pool.d[m.fun.params[f] + x] == ty }
    if op == O_PROJ() {
        let call = m.ins.op[m.ins.a[v]]
        return (call >= O_CALL() && call <= O_CALLX() || call == O_LOADN() && ty == T_V()) && x >= 1 && ty != T_NONE()
    }
    if op == O_SLOT() { return ty == T_I64() && x >= 0 && vm_is_power(m.ins.k[v]) }
    if op == O_ADDR() { return ty == T_I64() }
    return op > 0 && ty != T_NONE()     // phi, undef
}

fn vm_check_number(op: int, ty: int, k: int) -> bool {
    if op == O_SEXT() || op == O_ZEXT() { return ty == T_I64() }
    if op == O_TRUNC() { return ty == T_I32() }
    if op <= O_UMULT() { return vm_is_int(ty) }
    if op <= O_FNMA() { return vm_is_float(ty) }
    if op == O_SITOF() || op == O_UITOF() { return vm_is_float(ty) && vm_is_int(k) }
    if op == O_FTOSI() || op == O_FTOUI() { return vm_is_int(ty) && vm_is_float(k) }
    if op == O_FEXT() { return ty == T_F64() }
    if op == O_FCUT() { return ty == T_F32() }
    if op == O_BITS() { return (ty == T_I32() && k == T_F32()) || (ty == T_F32() && k == T_I32()) || (ty == T_I64() && k == T_F64()) || (ty == T_F64() && k == T_I64()) }
    if op == O_ICMP() { return ty == T_I32() && vm_is_int(k >> 8) && (k & 255) <= C_UGE() }
    if op == O_FCMP() { return ty == T_I32() && vm_is_float(k >> 8) && (k & 255) <= C_GE() }
    return op == O_SELECT() && ty != T_NONE()
}

fn vm_check_memory(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let f = m.ins.k[v] & 15
    if op == O_LOAD() {
        if f <= M_I32() { return vm_is_int(ty) }
        if f == M_I64() { return ty == T_I64() }
        if f <= M_F32() { return ty == T_F32() }
        if f == M_F64() { return ty == T_F64() }
        return f == M_V() && ty == T_V()
    }
    if op >= O_ALOAD() && op <= O_ACAS() {
        let b = vm_type_of(m, m.ins.b[v])
        if op == O_ALOAD() { return vm_is_int(ty) }
        if op == O_ASTORE() { return ty == T_NONE() && vm_is_int(b) }
        return vm_is_int(ty) && b == ty && (op != O_ACAS() || vm_type_of(m, m.ins.c[v]) == ty)
    }
    if op == O_CALL() || op == O_CALLP() || op == O_CALLX() { return op != O_CALLP() || (m.ins.b[v] > 0 && m.ins.ty[use_at(m, v, 0)] == T_I64()) }
    if op == O_STORE() && (m.ins.k[v] & MF_RO()) != 0 { return false }
    if op == O_EXTENT() { return ty == T_NONE() && m.ins.x[v] > 0 }
    if op == O_STORE() && f <= M_I32() { return ty == T_NONE() && vm_is_int(m.ins.ty[m.ins.c[v]]) }
    return ty == T_NONE()
}

// Shapes of an operation: 1 = 16b, 2 = 8h, 4 = 4s, 8 = 2d
fn vm_shapes(op: int) -> int {
    if op == O_VTBL() || op == O_VCNT() || op == O_VEXTQ() { return 1 }
    if op == O_VSDOT() || op == O_VUDOT() || op == O_VFEXT() || op == O_VFCUT() { return 4 }
    if op >= O_VFADD() && op <= O_VFTOUI() { return 12 }
    if op == O_VMUL() { return 15 }
    if op == O_VMULW() { return 8 }
    if op == O_VMLA() || op == O_VREV() { return 7 }
    if op >= O_VSMIN() && op <= O_VUMAX() || op >= O_VSMINV() && op <= O_VUMAXV() { return 7 }
    if op >= O_VSXTL() && op <= O_VSHRN() || op >= O_VSQXTN() && op <= O_VSQXTUN() || op >= O_VSMULL() { return 7 }
    return 15
}

fn vm_check_vector(m: Ir, v: int) -> bool {
    let op = m.ins.op[v]
    let ty = m.ins.ty[v]
    let k = m.ins.k[v]
    let x = m.ins.x[v]
    if op == O_QCCLR() || op == O_CHKQC() || op == O_PREFETCH() { return ty == T_NONE() }
    if op == O_QCGET() { return ty == T_I32() }
    if op == O_LOADN() { return ty == T_V() && k >= 0 && (k & (0 - 1 - MF_ANY())) <= 3 && x >= 2 && x <= 4 }
    if op == O_STOREN() { return ty == T_NONE() && k >= 0 && k <= 3 && m.ins.b[v] >= 3 && m.ins.b[v] <= 5 }
    if op > O_VSQXTUN() && op < O_VSMULL() || op > O_VUADALP() && op != O_VMULW() || k < 0 || k > 3 { return false }
    let bits = 8 << k
    if ((vm_shapes(op) >> k) & 1) == 0 { return false }
    if op == O_VMUL() && k == 3 && m.ops.flags[O_NO_RECORDS()] == 0 { return false }
    if op == O_VSPLAT() { return ty == T_V() && vm_check_lane(k, vm_type_of(m, m.ins.a[v])) }
    if op == O_VINS() { return ty == T_V() && vm_check_lane(k, vm_type_of(m, m.ins.b[v])) && x >= 0 && x < 16 >> k }
    if op == O_VEXT() { return vm_check_lane(k, ty) && x >= 0 && x < 16 >> k }
    if op >= O_VADDV() && op <= O_VUMAXV() { return ty == if k == 3 { T_I64() } else { T_I32() } }
    if op >= O_VFADDV() && op <= O_VFMAXV() { return ty == if k == 3 { T_F64() } else { T_F32() } }
    if ty != T_V() { return false }
    if op == O_VSHL() || op == O_VSHR() || op == O_VSAR() { return x >= 0 && x < bits }
    if op == O_VSHRN() { return x >= 1 && x <= bits }
    if op == O_VREV() { return x <= 64 && vm_is_power(x) && x > bits }
    if op == O_VEXTQ() { return x >= 0 && x < 16 }
    if op == O_VSXTL() || op == O_VUXTL() || op == O_VFEXT() || op == O_VSMULL() || op == O_VUMULL() { return x == 0 || x == 1 }
    return true
}

// Can a scalar of this type be a lane of shape k?
fn vm_check_lane(k: int, ty: int) -> bool {
    if ty == T_I32() { return k < 3 }
    if ty == T_F32() { return k == 2 }
    if ty == T_F64() { return k == 3 }
    return ty == T_I64()
}

// ---- running -------------------------------------------------------------------------------------------------------------------
fn vm_run_new() -> VmRun {
    return VmRun {
        pc: 0, fp: 0, fun: 0, b: 0, c: 0, calls: ints_new(1024), ret: i64_buf(64), op: i64_buf(8), l: vm_lanes_new(),
        want: 0, need: 0, site: 0, kind: 0, runs: ints_new(64), crew: VmCrew { task: ints_new(16), open: ints_new(16), io: vm_system_new(), fib: vm_fibers_new(), failure: vm_failure(), kernel: 0 - 1, kernel_fp: 0, kernel_site: 0 }, regs: ints_new(64), held: ints_new(8), home: 0, own: 0, steps: 0, cost: 0, sticky: 0, strict: false, call: 0, no_read: 0, no_write: 0, total: 0,
        past: ints_new(64), turns: vm_turns_new(), blank: vm_blank_new(), out: bytes_new(4096), msg: bytes_new(256)
    }
}

// Match the kernel's flush-to-zero arithmetic, keeping the sign of a zero.
// The conversion codes 32..39 take an integer, 40..47 produce one.
fn vm_ftz(x: int) -> int { return if (x & 2139095040) == 0 { x & 2147483648 } else { x } }
fn vm_kernel_float(mut w: i64_buf) -> int {
    let code = w[0]
    if (code & 1) == 0 && (code < 32 || code >= 40) {
        w[1] = vm_ftz(w[1])
        w[2] = vm_ftz(w[2])
        w[3] = vm_ftz(w[3])
    }
    let x = host_float(w)
    return if (code < 40 && (code & 1) == 0) || code == 49 { vm_ftz(x) } else { x }
}

fn vm_loop(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, code: i64_buf, c: VmCode, m: Ir) -> int {
    mut pc = s.pc
    mut fp = s.fp
    mut left = s.steps
    mut st = 0
    while st == 0 {
        let op = code[pc]
        let d = fp + code[pc + 1]
        let a = r[fp + code[pc + 2]]
        let b = r[fp + code[pc + 3]]
        if op < 16 {
            if op < 8 {
                if op < 4 {
                    if op < 2 {
                        if op == 1 {
                            r[d] = a
                            pc += 8
                        } else {
                            let how = vm_rare(s, mem, r, c, m, pc, fp)
                            left -= s.cost
                            s.cost = 0
                            if how == 0 { pc += 8 }
                            else if how == 1 {
                                pc = s.pc
                                fp = s.fp
                                if left < 0 { st = 6 }
                            }
                            else { st = how }
                        }
                    } else {
                        left -= code[pc + 5]
                        pc = code[pc + 4]
                        if op == 3 {
                            // Loops in a called helper have no inline round marker.
                            if s.crew.kernel >= 0 && fp > s.crew.kernel_fp { st = vm_kernel_step(s) }
                            if left < 0 && st == 0 { st = 6 }
                        }
                    }
                } else if op < 6 {
                    if op == 4 {
                        if a != 0 {
                            left -= code[pc + 1]
                            pc = code[pc + 4]
                        } else {
                            left -= code[pc + 6]
                            pc = code[pc + 5]
                        }
                    } else {
                        if a == 0 { st = 3 } else { pc += 8 }
                    }
                } else if op == 6 {
                    if a < 0 || a >= b { st = 3 } else { pc += 8 }
                } else {
                    r[d] = s.ret[code[pc + 4]]
                    pc += 8
                }
            } else {
                if op < 12 {
                    if op < 10 {
                        if op == 8 {
                            let x1 = a + b
                            r[d] = x1
                            if code[pc + 4] != 0 { if ((a ^ x1) & (b ^ x1)) < 0 { st = 3 ; pc -= 8 } }
                        } else { r[d] = ((a + b) << 32) >> 32 }
                    } else {
                        if op == 10 {
                            r[d] = a - b
                            if code[pc + 4] != 0 { if ((a ^ b) & (a ^ (a - b))) < 0 { st = 3 ; pc -= 8 } }
                        } else { r[d] = ((a - b) << 32) >> 32 }
                    }
                } else if op < 14 {
                    if op == 12 {
                        r[d] = a * b
                        if code[pc + 4] != 0 { if !vm_fits(O_SMULT(), T_I64(), a, b) { st = 3 ; pc -= 8 } }
                    } else { r[d] = ((a * b) << 32) >> 32 }
                } else {
                    if op == 14 { r[d] = a & b } else { r[d] = (a ^ b) ^ (a & b) }
                }
                pc += 8
            }
        } else if op < 30 {
            if op < 23 {
                if op < 19 {
                    if op == 16 { r[d] = a ^ b }
                    else if op == 17 { r[d] = a << (b & 63) }
                    else { r[d] = ((a << (b & 31)) << 32) >> 32 }
                } else if op < 21 {
                    if op == 19 { r[d] = a >> (b & code[pc + 5]) }
                    else {
                        let n = b & 63
                        if n == 0 { r[d] = a } else { r[d] = (a >> n) & ((1 << (64 - n)) - 1) }
                    }
                } else {
                    if op == 21 { r[d] = a & 4294967295 } else { r[d] = (a << 32) >> 32 }
                }
            } else if op < 27 {
                if op < 25 {
                    if op == 23 {
                        if a == b { r[d] = 1 } else { r[d] = 0 }
                    } else {
                        if a != b { r[d] = 1 } else { r[d] = 0 }
                    }
                } else {
                    if op == 25 {
                        if a < b { r[d] = 1 } else { r[d] = 0 }
                    } else {
                        if a <= b { r[d] = 1 } else { r[d] = 0 }
                    }
                }
            } else if op < 29 {
                let x = a ^ (1 << 63)
                let y = b ^ (1 << 63)
                if op == 27 {
                    if x < y { r[d] = 1 } else { r[d] = 0 }
                } else {
                    if x <= y { r[d] = 1 } else { r[d] = 0 }
                }
            } else {
                if r[fp + code[pc + 6]] != 0 { r[d] = a } else { r[d] = b }
            }
            pc += 8
        } else if op < 32 {
            let k = code[pc + 5]
            let p = a + (b << (k & 255)) + code[pc + 4]
            let n = k >> 8
            let t = ((p >> 30) & mem.mask) * 4
            let q = p + mem.obj[t + 3]
            let at = (q & 7) * 8
            // The end for writing stands behind the end for reading
            if p >= mem.obj[t] && p <= mem.obj[t + op - 29] - n && at + n * 8 <= 64 {
                if op == 30 { r[d] = ((mem.w[q >> 3] << (64 - n * 8 - at)) >> (64 - n * 8)) & code[pc + 6] }
                else {
                    let mask = code[pc + 6]
                    mem.w[q >> 3] = (mem.w[q >> 3] & ~(mask << at)) + ((r[d] & mask) << at)
                }
                pc += 8
            } else {
                let how = vm_rare(s, mem, r, c, m, pc, fp)
                if how == 0 { pc += 8 } else { st = how }
            }
        } else {
            s.op[0] = code[pc + 4]
            s.op[1] = a
            s.op[2] = b
            s.op[3] = r[fp + code[pc + 6]]
            let x = if s.crew.kernel >= 0 { vm_kernel_float(s.op) } else { host_float(s.op) }
            if op == 32 { r[d] = x } else { r[d] = (code[pc + 5] >> x) & 1 }
            pc += 8
        }
    }
    s.pc = pc
    s.fp = fp
    s.steps = left
    // rt_trap_pass already restored the child's site. A call's x field
    // names a routine, not a replacement index into the sites table.
    if st == VM_TRAPPED() && s.kind == 0 && s.site < 0 { s.site = m.ins.x[code[pc + 7]] }
    return st
}

// Everything the loop does not do itself
fn vm_rare(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, pc: int, fp: int) -> int {
    s.pc = pc
    s.fp = fp
    let v = c.d[pc + 7]
    if v == 0 - 1 { return VM_DONE() }
    if v < 0 { return vm_beside(s, mem, r, c, m, 0 - 2 - v, c.d[pc + 4]) }
    let op = m.ins.op[v]
    let d = fp + c.d[pc + 1]
    let a = r[fp + c.d[pc + 2]]
    if op == O_LOADN() { return vm_loadn(s, mem, r, c, m, v, d, 0) }
    if op == O_PROJ() { return vm_loadn(s, mem, r, c, m, m.ins.a[v], d, m.ins.x[v]) }
    if op == O_STOREN() { return vm_storen(s, mem, r, c, m, v) }
    if op >= O_VSPLAT() { return vm_rare_vector(s, r, c, m, v, d) }
    if op >= O_BR() { return vm_rare_end(s, mem, r, c, m, v, a) }
    if op == O_CALL() { return vm_enter(s, mem, r, c, m, v, c.d[pc + 6], pc + 8) }
    if op == O_CALLP() {
        let f = vm_callee(s, r, c, m, v, a)
        if f < 0 { return VM_WRONG() }
        return vm_enter(s, mem, r, c, m, v, f, pc + 8)
    }
    if op == O_CALLX() { return vm_rare_callx(s, mem, r, c, m, v, d) }
    s.b = r[fp + c.d[pc + 3]]
    if op == O_LOAD() || op == O_STORE() {
        let p = a + (s.b << (c.d[pc + 5] & 255)) + c.d[pc + 4]
        if op == O_LOAD() { return vm_load(s, mem, r, m, v, d, p) }
        return vm_store(s, mem, r, m, v, d, p)
    }
    if op == O_CHKIDX() {
        if s.b < 0 { return vm_wrong(s, m, v, "the length is negative") }
        return if a < 0 || a >= s.b { VM_TRAPPED() } else { VM_NEXT() }
    }
    s.c = r[fp + c.d[pc + 6]]
    if op == O_MCOPY() { return vm_mcopy(s, mem, m, v, a, s.b, s.c) }
    if op == O_MFILL() { return vm_mfill(s, mem, m, v, a, s.b, s.c) }
    if op == O_EXTENT() { return vm_extent(s, mem, m, v, a, s.b) }
    if op >= O_ALOAD() { return vm_atomic(s, mem, r, m, v, d, a) }
    let ty = m.ins.ty[v]
    if op == O_ICMP() {
        r[d] = b2i(vm_compare(m.ins.k[v] & 255, a, s.b))
        return VM_NEXT()
    }
    if op >= O_SADDT() {
        // The unchecked operations stand in the same order
        r[d] = vm_int2(if op >= O_UADDT() { op - O_UADDT() + O_ADD() } else { op - O_SADDT() + O_ADD() }, ty, a, s.b)
        return if vm_fits(op, ty, a, s.b) { VM_NEXT() } else { VM_TRAPPED() }
    }
    r[d] = if op <= O_UMAX() { vm_int2(op, ty, a, s.b) } else { vm_int1(op, ty, a) }
    return VM_NEXT()
}

// The rows of the strict mode beside an instruction
fn vm_beside(mut s: VmRun, mut mem: VmMem, r: i64_buf, c: VmCode, m: Ir, v: int, what: int) -> int {
    let k = c.d[s.pc + 5]
    let d = s.fp + c.d[s.pc + 1]
    let a = s.fp + c.d[s.pc + 2]
    if what == VM_TURN() { return vm_turn(s, mem, k & 1048575, k >> 20) }
    if what == VM_EARLY() { return vm_early(s, mem, m, v, r[a] + (r[s.fp + c.d[s.pc + 3]] << k) + m.ins.x[v]) }
    if what == VM_BEFORE() { return if m.ins.op[v] == O_CALLX() { vm_blank_callx(s, c, m, v, k) } else { vm_blank_step(s, r, c, m, v) } }
    if what == VM_BEHIND() { return vm_blank_memory(s, mem, r, c, m, v) }
    if what == VM_MOVED() { vm_set_blank(s.blank, d, vm_blank(s.blank, a)) }
    else {
        s.blank.last = s.blank.ret[2 * k + 1]
        vm_set_blank(s.blank, d, s.blank.ret[2 * k])
    }
    return VM_NEXT()
}

fn vm_rare_end(mut s: VmRun, mut mem: VmMem, r: i64_buf, c: VmCode, m: Ir, v: int, a: int) -> int {
    let op = m.ins.op[v]
    if op == O_RET() { return vm_leave(s, mem, r, c, m) }
    if op == O_SWITCH() {
        let list = c.d[s.pc + 4]
        let n = c.d[s.pc + 5]
        mut i = 0
        while i < n {
            if c.pool.d[list + 3 * i] == a {
                s.cost += c.pool.d[list + 3 * i + 2]
                s.pc = c.pool.d[list + 3 * i + 1]
                return VM_GO()
            }
            i += 1
        }
        s.cost += c.d[s.pc + 1]
        s.pc = c.d[s.pc + 6]
        return VM_GO()
    }
    if op == O_TRAP() { return VM_TRAPPED() }
    return vm_wrong(s, m, v, "code that was called unreachable is reached")
}

fn vm_rare_vector(mut s: VmRun, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int) -> int {
    let op = m.ins.op[v]
    if op == O_QCCLR() {
        s.sticky = 0
        return VM_NEXT()
    }
    if op == O_CHKQC() {
        if s.sticky == 2 { return vm_wrong(s, m, v, "the sticky flag was not cleared after the last call") }
        return if s.sticky == 1 { VM_TRAPPED() } else { VM_NEXT() }
    }
    if op == O_QCGET() {
        if s.sticky == 2 { return vm_wrong(s, m, v, "the sticky flag was not cleared after the last call") }
        r[d] = s.sticky
        return VM_NEXT()
    }
    mut i = 0
    while i < 3 {
        let u = if i == 0 { m.ins.a[v] } else if i == 1 { m.ins.b[v] } else { m.ins.c[v] }
        let at = s.fp + c.d[s.pc + 2 + i + b2i(i == 2) * 2]
        s.l.w[2 * i] = r[at]
        s.l.w[2 * i + 1] = if vm_type_of(m, u) == T_V() { r[at + 1] } else { 0 }
        i += 1
    }
    s.l.full = 0
    vm_vector(s.l, s.op, m, v)
    if s.l.full != 0 && s.sticky == 0 { s.sticky = 1 }
    r[d] = s.l.w[6]
    if m.ins.ty[v] == T_V() { r[d + 1] = s.l.w[7] }
    return VM_NEXT()
}

// ---- calls ---------------------------------------------------------------------------------------------------------------------
// A call that has not returned: row to go on with, frame and function of the caller, slots, part and top of their
// storage before the call, value of the call
fn vm_enter(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, f: int, back: int) -> int {
    let row = c.fun.d[f * 8 + VF_ROW()]
    if row == 0 {
        s.want = VM_WANT_CODE()
        s.need = f
        return VM_AGAIN()
    }
    let fp = s.fp + c.fun.d[s.fun * 8 + VF_WORDS()]
    let end = fp + c.fun.d[f * 8 + VF_WORDS()]
    if end >= len(r) || s.calls.n + 8 > len(s.calls.d) {
        if end >= VM_MAX_REGS() || s.calls.n >= 8 * VM_MAX_CALLS() { return vm_fault(s, 14) }
        ints_room(s.calls, 8)
        if end >= len(r) {
            s.want = VM_WANT_REGS()
            s.need = end + 1
            return VM_AGAIN()
        }
    }
    let at = s.calls.n
    s.calls.d[at] = back
    s.calls.d[at + 1] = s.fp
    s.calls.d[at + 2] = s.fun
    s.calls.d[at + 3] = mem.slots
    s.calls.d[at + 4] = mem.part
    s.calls.d[at + 5] = mem.top
    s.calls.d[at + 6] = v
    s.calls.d[at + 7] = s.crew.fib.slots.n
    s.calls.n = at + 8
    // The arguments stand in the frame of the caller, except for a resource that is closed: there it is s.b
    r[fp] = 0
    let closer = v == VM_CLOSER() || (v >= 0 && m.ins.op[v] == O_CALLX())
    if closer { r[fp + 1] = s.b } else { vm_pass(r, c, s.pc, s.fp, fp) }
    vm_constants(r, c, f, fp)
    if s.blank.on { vm_blank_enter(s, c, !closer, c.fun.d[f * 8 + VF_WORDS()], fp) }
    if s.strict { vm_promise(s, mem, m, v, f) }
    s.fp = fp
    s.fun = f
    s.pc = row
    s.sticky = 2
    s.cost += c.fun.d[f * 8 + VF_COST()]
    if c.fun.d[f * 8 + VF_SLOTS()] > 0 { return vm_slots(s, mem, r, c, m, f) }
    return VM_GO()
}

// What the attributes of a function and of its call v promise, for the strict mode
fn vm_promise(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, f: int) {
    ints_push(s.past, s.call)
    ints_push(s.past, s.no_read)
    ints_push(s.past, s.no_write)
    ints_push(s.past, s.total)
    mem.clock += 1
    s.call = mem.clock
    let attrs = vm_attrs(m, v, f)
    if (attrs & A_PURE()) != 0 { s.no_read = s.call }
    if (attrs & (A_PURE() + A_READS())) != 0 { s.no_write = s.call }
    if (attrs & A_TOTAL()) != 0 { s.total = s.call }
}

fn vm_attrs(m: Ir, v: int, f: int) -> int {
    if v < 0 || m.ins.op[v] == O_CALLX() { return m.fun.attr[f] }
    return bor(m.fun.attr[f], m.ins.k[v] & 65535)
}

fn vm_pass(mut r: i64_buf, c: VmCode, pc: int, from: int, to: int) {
    let list = c.d[pc + 4]
    let n = c.d[pc + 5]
    mut i = 0
    while i < n {
        r[to + 1 + i] = r[from + c.pool.d[list + i]]
        i += 1
    }
}

fn vm_constants(mut r: i64_buf, c: VmCode, f: int, fp: int) {
    let list = c.fun.d[f * 8 + VF_CONST()]
    let n = c.fun.d[f * 8 + VF_CONSTS()]
    mut i = 0
    while i < n {
        r[fp + c.pool.d[list + 2 * i]] = c.pool.d[list + 2 * i + 1]
        i += 1
    }
}

// New objects for the slots of a function
fn vm_slots(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, f: int) -> int {
    let list = c.fun.d[f * 8 + VF_SLOT()]
    let n = c.fun.d[f * 8 + VF_SLOTS()]
    // A newer frame unwinds first, then its slots from low to high.
    // Fibers can reuse heap ids, so compare the frame and slot order
    // rather than the simulated object addresses across different slots.
    let last = mem.clock + n
    mem.turn += 1
    mut i = 0
    while i < n {
        let v = c.pool.d[list + 2 * i + 1]
        let bytes = m.ins.x[v]
        if s.crew.fib.active != 0 {
            let p = vm_child_slot(s, mem, v, bytes, m.ins.k[v])
            if p == 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
            mem.kind[(p >> 30) * 4 + 3] = last - i
            r[s.fp + c.pool.d[list + 2 * i]] = p
            i += 1
            continue
        }
        let word = vm_slot_words(mem, (bytes + 15) >> 3)
        if word < 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
        mem.slots += 2
        vm_table(mem, mem.slots)
        vm_kind(mem, mem.slots, VM_K_SLOT(), v)
        mem.kind[mem.slots * 4 + 3] = last - i
        r[s.fp + c.pool.d[list + 2 * i]] = vm_object(mem, mem.slots, word, bytes, m.ins.k[v], true)
        i += 1
    }
    return VM_GO()
}

// Storage of slots grows and shrinks in parts, each at least twice as big as the one before
fn vm_slot_words(mut mem: VmMem, n: int) -> int {
    while mem.top + n > mem.part_end.d[mem.part] {
        if mem.part + 1 == mem.part_at.n {
            let size = max2(n, 2 * mem.part_end.d[mem.part])
            let word = vm_words(mem, size)
            if word < 0 { return 0 - 1 }
            ints_push(mem.part_at, word)
            ints_push(mem.part_end, size)
        }
        mem.part += 1
        mem.top = 0
    }
    let at = mem.part_at.d[mem.part] + mem.top
    mem.top += n
    // The strict mode must not take what an earlier call has left for written
    if mem.strict { vm_wipe(mem, at, at + n) }
    return at
}

// The function that a call through an address reaches; -1 after a message
fn vm_callee(mut s: VmRun, r: i64_buf, c: VmCode, m: Ir, v: int, p: int) -> int {
    let f = (p - VM_CODE_AT()) >> 4
    if ((p - VM_CODE_AT()) & 15) != 0 || f < 0 || f >= m.fun.n {
        vm_wrong(s, m, v, "a call through an address that is not a function of this module")
        return 0 - 1
    }
    mut same = m.ins.b[v] - 1 == m.fun.nparams[f]
    mut i = 0
    while same && i < m.fun.nparams[f] {
        if m.ins.ty[use_at(m, v, i + 1)] != m.pool.d[m.fun.params[f] + i] { same = false }
        i += 1
    }
    if m.ins.ty[v] != T_NONE() && (m.fun.nrets[f] == 0 || m.pool.d[m.fun.rets[f]] != m.ins.ty[v]) { same = false }
    if !same {
        vm_wrong(s, m, v, "the function behind the address has other parameters or results")
        return 0 - 1
    }
    return f
}

fn vm_leave(mut s: VmRun, mut mem: VmMem, r: i64_buf, c: VmCode, m: Ir) -> int {
    if s.strict && (vm_attrs(m, s.calls.d[s.calls.n - 2], s.fun) & A_NORET()) != 0 { return vm_wrong(s, m, c.d[s.pc + 7], "a function that is `noret` returns") }
    let list = c.d[s.pc + 4]
    let n = c.d[s.pc + 5]
    if n > len(s.ret) { s.ret = i64_buf(2 * n) }
    mut i = 0
    while i < n {
        s.ret[i] = r[s.fp + c.pool.d[list + i]]
        i += 1
    }
    if s.blank.on && !vm_blank_leave(s, c, m, list, n) { return VM_WRONG() }
    s.calls.n -= 8
    let at = s.calls.n
    vm_slots_end(s, mem, s.calls.d[at + 7], s.calls.d[at + 3], s.calls.d[at + 4], s.calls.d[at + 5])
    s.pc = s.calls.d[at]
    s.fp = s.calls.d[at + 1]
    s.fun = s.calls.d[at + 2]
    s.sticky = 2
    if s.strict {
        s.past.n -= 4
        s.call = s.past.d[s.past.n]
        s.no_read = s.past.d[s.past.n + 1]
        s.no_write = s.past.d[s.past.n + 2]
        s.total = s.past.d[s.past.n + 3]
    }
    return VM_GO()
}

// A failure without a site
fn vm_fault(mut s: VmRun, kind: int) -> int {
    s.kind = kind
    s.site = 0 - 1
    return VM_TRAPPED()
}

// ---- routines of the runtime -----------------------------------------------------------------------------------------------------
// The ring of a channel (runtime/arm64/ring.S). id: 0 = put, 1 = take, 2 = look, 3 = close, 4 = len, 5 = leave; s.b, s.c = the other arguments
fn vm_ring(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, m: Ir, v: int, d: int, id: int) -> int {
    let ring = s.op[0]
    let q = vm_writable(s, mem, m, v, ring, 384)
    if q < 0 { return VM_WRONG() }
    let word = vm_read(mem, q, 8)
    let shut = (word >> 62) & 1
    let comes = word & 4611686018427387903
    let goes = vm_read(mem, q + 128, 8)
    let mask = vm_read(mem, q + 256, 8)
    if id == 2 { r[d] = 0 ; return VM_NEXT() }
    if id == 3 { vm_write(mem, q, 8, bor(word, 1 << 62)) ; return VM_NEXT() }
    if id == 4 { r[d] = comes - goes ; return VM_NEXT() }
    if s.c == 3 { s.c = 0 } // initial transfer, no spinning in the VM
    let mine = q + (if id == 0 || id == 5 && s.b != 0 { 280 } else { 272 })
    if id == 5 { vm_ring_on(mem, mine) ; return VM_NEXT() }
    // The low half: who waits, the high half: wakes on their way
    if s.c == 1 { vm_write(mem, mine, 4, vm_read(mem, mine, 4) + 1) }
    if s.c == 2 && vm_read(mem, mine + 4, 4) > 0 { vm_write(mem, mine + 4, 4, vm_read(mem, mine + 4, 4) - 1) }
    let n = if id == 0 { comes } else { goes }
    if id == 0 && shut == 1 || id == 1 && comes == goes && shut == 1 {
        if s.c != 0 { vm_ring_on(mem, mine) }
        r[d] = if id == 1 && vm_read(mem, mine, 4) > 0 { 7 } else { 3 }
        return VM_NEXT()
    }
    if id == 0 && comes - goes >= vm_read(mem, q + 264, 8) || id == 1 && comes == goes { r[d] = 2 ; return VM_NEXT() }
    // IR can come from the native compiler. A zero width field
    // selects ordinary interleaved words, also used by older IR.
    let block = vm_read(mem, q + 296, 8) & 255
    let short = block != 0 && mask < 255
    mut i = if short { n % (mask + 1) } else { n & mask }
    mut origin = ring + 384
    if (vm_read(mem, q + 296, 8) & 256) != 0 {
        let page = i >> 13
        let entry = vm_readable(s, mem, m, v, origin + page * 8, 8)
        if entry < 0 { return VM_WRONG() }
        origin = vm_read(mem, entry, 8)
        if origin == 0 {
            if id != 0 { return vm_wrong(s, m, v, "a queued value has no page") }
            if s.c == 1 { vm_ring_on(mem, mine) }
            r[d] = ~(n >> 13)
            return VM_NEXT()
        }
        i = i & 8191
    }
    let inside = if short { if i <= block { i } else { i - block - 1 } } else { i & block }
    let gap = (if short && i > block { mask - block } else { block + 1 }) * 8
    let pad = if short && (block == mask || i > block) { vm_read(mem, q + 304, 8) & 15 } else { 0 }
    let cell = vm_writable(s, mem, m, v, origin + i * 16 + (pad - inside) * 8, gap + 8)
    if cell < 0 { return VM_WRONG() }
    if vm_read(mem, cell, 8) != n + id { return vm_wrong(s, m, v, "the turn of a place in a ring is damaged") }
    mut more = false
    if id == 0 {
        vm_write(mem, cell + gap, 8, s.b)
        vm_write(mem, cell, 8, n + 1)
        vm_write(mem, q, 8, n + 1)
        more = n + 1 - goes < vm_read(mem, q + 264, 8)
    } else {
        let to = vm_writable(s, mem, m, v, s.b, 8)
        if to < 0 { return VM_WRONG() }
        vm_write(mem, to, 8, vm_read(mem, cell + gap, 8))
        vm_write(mem, cell, 8, n + mask + 1)
        vm_write(mem, q + 128, 8, n + 1)
        more = n + 1 < comes || shut == 1
    }
    if s.c != 0 { vm_ring_on(mem, mine) }
    mut got = vm_ring_wake(mem, q + 552 - (mine - q))
    if more { got += 4 * vm_ring_wake(mem, mine) }
    r[d] = got
    return VM_NEXT()
}
fn vm_ring_on(mut mem: VmMem, q: int) {
    vm_write(mem, q, 4, vm_read(mem, q, 4) - 1)
    if vm_read(mem, q + 4, 4) > 0 { vm_write(mem, q + 4, 4, vm_read(mem, q + 4, 4) - 1) }
}
fn vm_ring_wake(mut mem: VmMem, q: int) -> int {
    let sent = vm_read(mem, q + 4, 4)
    if vm_read(mem, q, 4) <= sent { return 0 }
    vm_write(mem, q + 4, 4, sent + 1)
    return 1
}
// The interpreter used by the driver can call the runtime. IR tools
// and constant evaluation never enable these operations. The table is a
// closed ABI, not a way to invoke arbitrary symbols or pass VM addresses
// to C. Each signature has one byte per argument, after a result marker.
// i = integer, r/w = input/output bytes (length follows), W = filled,
// I/P/A = fixed info/pipe/address result, a = address input, D = directory,
// E/N/F = event/address/header arrays, x = output word, p = text result,
// T = process description, s/b = opaque stream/bell handles.
fn VM_X_SYSTEM() -> int { return 80 }
fn VM_X_KERNEL() -> int { return 81 }
fn VM_X_DEADLINE() -> int { return 82 }
fn vm_kernel_step(mut s: VmRun) -> int {
    if s.crew.kernel == 0 {
        s.site = s.crew.kernel_site
        put_str(s.msg, "the round exceeded its limit on inner iterations")
        return VM_TRAPPED()
    }
    s.crew.kernel -= 1
    return VM_NEXT()
}
struct VmSystem {
    on: bool, host: Host, bounds: Ints, handles: Ints, scratch: i64_buf,
    piece: i64_buf, args: i64_buf, vars: i64_buf, proc: i64_buf
}
fn vm_system_new() -> VmSystem {
    return VmSystem { on: false, host: host_new(), bounds: ints_new(8), handles: ints_new(16), scratch: i64_buf(40),
                      piece: i64_buf(2), args: i64_buf(16), vars: i64_buf(16), proc: i64_buf(11) }
}

fn vm_sys_spec(m: Ir, name: int) -> str {
    if name_is(m.names, name, "rt_error_text") { return "=iwi" }
    if name_is(m.names, name, "rt_fd_read") { return "=iwi" }
    if name_is(m.names, name, "rt_fd_write") { return "=iri" }
    if name_is(m.names, name, "rt_fd_read_at") { return "=iwii" }
    if name_is(m.names, name, "rt_file_map_into") { return "=iiix" }
    if name_is(m.names, name, "rt_fd_write_at") { return "=irii" }
    if name_is(m.names, name, "rt_fd_seek") { return "=iii" }
    if name_is(m.names, name, "rt_fd_cut") { return "=ii" }
    if name_is(m.names, name, "rt_fd_sync") { return "=ii" }
    if name_is(m.names, name, "rt_fd_mode") { return "=ii" }
    if name_is(m.names, name, "rt_fd_info") { return "=iI" }
    if name_is(m.names, name, "rt_fd_path") { return "=iwi" }
    if name_is(m.names, name, "rt_fd_is_term") { return "=i" }
    if name_is(m.names, name, "rt_fd_limit") { return "=i" }
    if name_is(m.names, name, "rt_fd_adopt") { return "=i" }
    if name_is(m.names, name, "rt_pipe") { return "=P" }
    if name_is(m.names, name, "rt_fd_close") { return "=i" }
    if name_is(m.names, name, "rt_stream_new") { return "=ii" }
    if name_is(m.names, name, "rt_stream_put") { return "=sri" }
    if name_is(m.names, name, "rt_stream_flush") { return "=si" }
    if name_is(m.names, name, "rt_stream_fd") { return "=s" }
    if name_is(m.names, name, "rt_stream_close") { return "=s" }
    if name_is(m.names, name, "rt_name_open") { return "=iriii" }
    if name_is(m.names, name, "rt_name_info") { return "=iriI" }
    if name_is(m.names, name, "rt_name_make") { return "=irii" }
    if name_is(m.names, name, "rt_name_remove") { return "=irii" }
    if name_is(m.names, name, "rt_name_rename") { return "=iriirii" }
    if name_is(m.names, name, "rt_name_clone") { return "=iiri" }
    if name_is(m.names, name, "rt_dir_read") { return "=iDi" }
    if name_is(m.names, name, "rt_path_open") { return "=irii" }
    if name_is(m.names, name, "rt_any_open") { return "=riii" }
    if name_is(m.names, name, "rt_any_info") { return "=riIi" }
    if name_is(m.names, name, "rt_real_path") { return "=riwi" }
    if name_is(m.names, name, "rt_here") { return "=wi" }
    if name_is(m.names, name, "rt_file_clone") { return "=i" }
    if name_is(m.names, name, "rt_private_dir") { return "=wii" }
    if name_is(m.names, name, "rt_rights") { return "=p" }
    if name_is(m.names, name, "rt_http_match") { return "=ri" }
    if name_is(m.names, name, "rt_channel_is") { return "=" }
    if name_is(m.names, name, "rt_bound") { return "=iip" }
    if name_is(m.names, name, "rt_uses_begin") { return "!i" }
    if name_is(m.names, name, "rt_uses_end") { return "!i" }
    if name_is(m.names, name, "rt_wall") { return "=" }
    if name_is(m.names, name, "rt_clock_cpu") { return "=i" }
    if name_is(m.names, name, "rt_random") || name_is(m.names, name, "arc4random_buf") { return "!Wi" }
    if name_is(m.names, name, "rt_zone_read") { return "=riwi" }
    if name_is(m.names, name, "rt_zone_local") { return "=wi" }
    if name_is(m.names, name, "rt_env_text") { return "=rip" }
    if name_is(m.names, name, "rt_env_at") { return "=ip" }
    if name_is(m.names, name, "rt_argc") { return "=" }
    if name_is(m.names, name, "rt_argv") { return "=i" }
    if name_is(m.names, name, "rt_term_size") { return "=i" }
    if name_is(m.names, name, "rt_err") { return "!ri" }
    if name_is(m.names, name, "rt_in") { return "=wi" }
    if name_is(m.names, name, "rt_fd_ready") { return "=iii" }
    if name_is(m.names, name, "rt_io_read") { return "=iwii" }
    if name_is(m.names, name, "rt_io_recv") { return "=iwi" }
    if name_is(m.names, name, "rt_io_put") { return "=iri" }
    if name_is(m.names, name, "rt_io_write2") { return "=iririi" }
    if name_is(m.names, name, "rt_queue_new") { return "=" }
    if name_is(m.names, name, "rt_queue_watch") { return "=iiii" }
    if name_is(m.names, name, "rt_queue_forget") { return "=iii" }
    if name_is(m.names, name, "rt_queue_wake") { return "=i" }
    if name_is(m.names, name, "rt_queue_signal") { return "=iii" }
    if name_is(m.names, name, "rt_queue_wait") { return "=iEii" }
    if name_is(m.names, name, "rt_bell_new") { return "=i" }
    if name_is(m.names, name, "rt_bell_scope") { return "=b" }
    if name_is(m.names, name, "rt_scope_back") { return "=i" }
    if name_is(m.names, name, "rt_bell_end") { return "=b" }
    if name_is(m.names, name, "rt_net_socket") { return "=ii" }
    if name_is(m.names, name, "rt_net_connect") { return "=iai" }
    if name_is(m.names, name, "rt_net_bind") { return "=ia" }
    if name_is(m.names, name, "rt_net_listen") { return "=ii" }
    if name_is(m.names, name, "rt_net_accept") { return "=iAi" }
    if name_is(m.names, name, "rt_net_send_to") { return "=iriai" }
    if name_is(m.names, name, "rt_net_read_from") { return "=iwiAi" }
    if name_is(m.names, name, "rt_net_local") { return "=iA" }
    if name_is(m.names, name, "rt_net_peer") { return "=iA" }
    if name_is(m.names, name, "rt_net_shut") { return "=ii" }
    if name_is(m.names, name, "rt_net_option") { return "=iii" }
    if name_is(m.names, name, "rt_net_blocking") { return "=ii" }
    if name_is(m.names, name, "rt_net_unix") { return "=riii" }
    if name_is(m.names, name, "rt_net_lookup") { return "=riNii" }
    if name_is(m.names, name, "rt_tls_open") { return "=riiLii" }
    if name_is(m.names, name, "rt_ssl") { return "=iiiii" }
    if name_is(m.names, name, "rt_ssl_wait") { return "=iii" }
    if name_is(m.names, name, "rt_ssl_read") { return "=twi" }
    if name_is(m.names, name, "rt_ssl_write") { return "=tri" }
    if name_is(m.names, name, "rt_head_fields") { return "=riiFix" }
    if name_is(m.names, name, "rt_program_find") { return "=riwi" }
    if name_is(m.names, name, "rt_proc_start") { return "=T" }
    if name_is(m.names, name, "rt_proc_watch") { return "=i" }
    if name_is(m.names, name, "rt_proc_wait") { return "=ii" }
    if name_is(m.names, name, "rt_proc_signal") { return "=ii" }
    if name_is(m.names, name, "rt_proc_end") { return "=i" }
    if name_is(m.names, name, "rt_proc_id") { return "=" }
    if name_is(m.names, name, "rt_proc_exit") { return "!i" }
    if name_is(m.names, name, "rt_secret_new") { return "=ri" }
    if name_is(m.names, name, "rt_wipe") { return "!Wi" }
    if name_is(m.names, name, "rt_secret_close") { return "=i" }
    return ""
}
fn vm_sys_known(m: Ir, name: int) -> int {
    let spec = vm_sys_spec(m, name)
    if len(spec) == 0 { return 0 }
    return vm_routine(VM_X_SYSTEM(), len(spec) - 1, T_I64(), if spec[0] == 33 { T_NONE() } else { T_I64() })
}

// The two forms of a runtime call that refer to the innermost uses
// declarations. Keep these records in VM memory even while a task yields.
fn vm_bound(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, address: int, start: bool) -> int {
    if start {
        let q = vm_readable(s, mem, m, v, address + 8, 8)
        if q < 0 { return VM_WRONG() }
        let n = vm_read(mem, q, 8)
        if n < 0 || n > 1048576 { return vm_wrong(s, m, v, "invalid number of rights in a bound") }
        if vm_readable(s, mem, m, v, address + 8, 8 + 16 * n) < 0 { return VM_WRONG() }
        ints_push(s.crew.io.bounds, address)
    } else {
        let i = s.crew.io.bounds.n - 1
        if i < 0 || s.crew.io.bounds.d[i] != address { return vm_wrong(s, m, v, "the wrong uses bound ended") }
        s.crew.io.bounds.n = i
    }
    return VM_NEXT()
}
fn vm_bound_get(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, i: int, k: int, out: int) -> int {
    if i < 0 || i >= s.crew.io.bounds.n { return 0 - 1 }
    let p = s.crew.io.bounds.d[s.crew.io.bounds.n - 1 - i]
    let q = vm_readable(s, mem, m, v, p + 8, 8)
    if q < 0 { return 0 - 2 }
    if k < 0 || k >= vm_read(mem, q, 8) { return 0 }
    if vm_mcopy(s, mem, m, v, out, p + 16 + k * 16, 16) != VM_NEXT() { return 0 - 2 }
    return 1
}

// A virtual address is valid only for the duration of this call: the next
// allocation can move mem.w. No va_list or pointer-containing structure is
// ever forwarded without converting its components.
fn vm_sys_bytes(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int) -> int {
    if n == 0 { return 0 }
    if n < 0 || n > 1 << 30 { return 0 - 1 }
    let at = vm_readable(s, mem, m, v, p, n)
    if at < 0 { return 0 - 1 }
    return host_addr_i(mem.w) + at
}
fn vm_sys_strings(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int, mut out: i64_buf) -> bool {
    if n == 0 { return true }
    if n < 0 || n > 1048576 || len(out) < 2 * n { return false }
    let q = vm_readable(s, mem, m, v, p, 16 * n)
    if q < 0 { return false }
    for i in irange(0, n) {
        let bytes = vm_read(mem, q + 16 * i + 8, 8)
        let address = vm_sys_bytes(s, mem, m, v, vm_read(mem, q + 16 * i, 8), bytes)
        if address < 0 { return false }
        out[2 * i] = address
        out[2 * i + 1] = bytes
    }
    return true
}
fn vm_sys_start(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int) -> int {
    let q = vm_readable(s, mem, m, v, p, 88)
    if q < 0 { return 0 - 1 }
    mut b = s.crew.io.proc
    for i in irange(0, 11) { b[i] = vm_read(mem, q + 8 * i, 8) }
    b[0] = vm_sys_bytes(s, mem, m, v, b[0], b[1])
    if b[0] < 0 || b[3] < 0 || b[3] > 1048576 || b[5] < 0 - 1 || b[5] > 1048576 { return 0 - 1 }
    if 2 * b[3] > len(s.crew.io.args) { s.crew.io.args = i64_buf(2 * b[3]) }
    if 2 * b[5] > len(s.crew.io.vars) { s.crew.io.vars = i64_buf(2 * b[5]) }
    mut args = s.crew.io.args
    mut vars = s.crew.io.vars
    if !vm_sys_strings(s, mem, m, v, b[2], b[3], args) { return 0 - 1 }
    if b[5] > 0 && !vm_sys_strings(s, mem, m, v, b[4], b[5], vars) { return 0 - 1 }
    b[2] = host_addr_i(args)
    b[4] = host_addr_i(vars)
    return host_addr_i(b)
}

fn vm_sys_text(mut mem: VmMem, p: int, n: int) -> int {
    if n < 0 || n > 1 << 30 || (p == 0 && n > 0) { return 0 }
    let result = vm_heap(mem, max2(n, 1), 8, true, VM_K_HEAP(), n)
    if result == 0 { return 0 }
    let q = vm_find(mem, result, n, true)
    if n > 0 {
        mut cp = i64_buf(3)
        cp[0] = host_addr_i(mem.w) + q
        cp[1] = p
        cp[2] = n
        host_copy(cp)
        if mem.strict { vm_mark(mem, q, n) }
    }
    return result
}

fn vm_sys_unit(k: int) -> int {
    if k == 69 { return 32 }
    if k == 78 { return 40 }
    if k == 70 { return 16 }
    return 1
}

fn vm_sys_pointer(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, k: int, i: int) -> int {
    let a = s.crew.io.host.args
    let p = a[i]
    if k == 105 { return p }
    if k == 115 || k == 98 || k == 116 {
        if p <= 0 || p > s.crew.io.handles.n / 2 { return 0 - 1 }
        if s.crew.io.handles.d[2 * p - 2] != k { return 0 - 1 }
        return s.crew.io.handles.d[2 * p - 1]
    }
    if k == 84 { return vm_sys_start(s, mem, m, v, p) }
    if k == 76 {
        let count = a[i + 1]
        if count < 0 || count > (1 << 30) / 40 { return 0 - 1 }
        return vm_sys_bytes(s, mem, m, v, p, count * 40)
    }
    if k == 114 || k == 97 { return vm_sys_bytes(s, mem, m, v, p, if k == 97 { 40 } else { a[i + 1] }) }
    mut n = a[i + 1]
    if k == 73 { n = 104 } else if k == 65 { n = 40 } else if k == 80 || k == 112 { n = 16 } else if k == 120 { n = 8 }
    if n < 0 || n > (1 << 30) / vm_sys_unit(k) { return 0 - 1 }
    n *= vm_sys_unit(k)
    if n == 0 { return 0 }
    let q = vm_writable(s, mem, m, v, p, n)
    if q < 0 { return 0 - 1 }
    s.crew.io.scratch[i] = q
    s.crew.io.scratch[8 + i] = n
    if k == 112 { return host_addr_i(s.crew.io.piece) }
    return host_addr_i(mem.w) + q
}

fn vm_sys_written(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, k: int, i: int, result: int) -> bool {
    let q = s.crew.io.scratch[i]
    let n = s.crew.io.scratch[8 + i]
    if n == 0 { return true }
    if k == 112 {
        if result < 0 { return true }
        let len0 = s.crew.io.piece[1]
        let p = vm_sys_text(mem, s.crew.io.piece[0], len0)
        if p == 0 { return false }
        vm_write(mem, q, 8, p)
        vm_write(mem, q + 8, 8, len0)
        return true
    }
    if !mem.strict { return true }
    if k == 119 || k == 69 || k == 78 || k == 70 {
        if result <= 0 { return true }
        if result > n / vm_sys_unit(k) { return false }
        vm_mark(mem, q, result * vm_sys_unit(k))
    } else if k == 68 {
        // rt_dir_read returns a count, not the byte length.
        mut at = q
        for h in irange(0, max2(0, result)) {
            if at > q + n - 40 { return false }
            let size = vm_read(mem, at + 32, 8)
            if size < 0 || size > q + n - at - 40 { return false }
            vm_mark(mem, at, 40 + size)
            at += 40 + ((size + 7) & ~7)
            if at > q + n { return false }
        }

    } else if k == 87 || result >= 0 { vm_mark(mem, q, n) }
    return true
}

// Keep a distinct VM allocation for each secret. A close wipes the
// allocation before invalidating it, and must use its exact base.
fn vm_private(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, p: int, n: int) -> int {
    if n < 0 || n > 1 << 30 { return 0 }
    let address = vm_heap(mem, max2(n, 1), 16, true, 10, n)
    if address == 0 { return 0 }
    if n > 0 && vm_mcopy(s, mem, m, v, address, p, n) != VM_NEXT() { return 0 }
    return address
}

fn vm_sys_closer(m: Ir, addr: int) -> int {
    let p = addr - VM_CODE_AT() - (1 << 28)
    let name = p >> 4
    if (p & 15) != 0 || name < 0 || name >= m.names.size.n { return 0 }
    if name_is(m.names, name, "rt_fd_close") { return 1 }
    if name_is(m.names, name, "rt_stream_close") { return 2 }
    if name_is(m.names, name, "rt_proc_end") { return 3 }
    if name_is(m.names, name, "rt_secret_close") { return 4 }
    if name_is(m.names, name, "rt_bell_end") { return 5 }
    if name_is(m.names, name, "rt_ssl_free_ssl") { return 6 }
    return 0
}

fn vm_sys_close(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, kind: int, p: int) -> int {
    if !s.crew.io.on { return vm_wrong(s, m, v, "the system runtime is disabled") }
    if kind == 1 { s.ret[0] = host_c(s.crew.io.host, "rt_fd_close", p, 0, 0, 0) }
    else if kind == 6 {
        // Plain sockets own the null TLS handle. A non-null handle
        // must have been issued by a supported TLS operation.
        if p != 0 { return vm_wrong(s, m, v, "invalid TLS handle") }
        s.ret[0] = host_c(s.crew.io.host, "rt_ssl_free_ssl", 0, 0, 0, 0)
    }
    else if kind == 3 { s.ret[0] = host_c(s.crew.io.host, "rt_proc_end", p, 0, 0, 0) }
    else if kind == 4 {
        let id = p >> 30
        if id <= 0 || id > mem.heap || mem.obj[id * 4] != p || mem.kind[id * 4] != 10 { return vm_wrong(s, m, v, "invalid private allocation") }
        let n = mem.kind[id * 4 + 1]
        let at = vm_find(mem, p, n, true)
        if at < 0 { return vm_wrong(s, m, v, "invalid private allocation size") }
        host_c(s.crew.io.host, "rt_wipe", host_addr_i(mem.w) + at, n, 0, 0)
        vm_close(mem, id, VM_K_FREED())
        s.ret[0] = 0
    } else {
        let k = if kind == 2 { 115 } else { 98 }
        if p <= 0 || p > s.crew.io.handles.n / 2 || s.crew.io.handles.d[2 * p - 2] != k { return vm_wrong(s, m, v, "invalid resource handle") }
        let address = s.crew.io.handles.d[2 * p - 1]
        s.crew.io.handles.d[2 * p - 2] = 0
        s.crew.io.handles.d[2 * p - 1] = 0
        s.ret[0] = if k == 115 { host_c(s.crew.io.host, "rt_stream_close", address, 0, 0, 0) } else { 0 }
    }
    return VM_NEXT()
}

// Bell scopes belong to the VM. Only their descriptor queue lives on
// the host. Closing a bell wakes that queue before joining its tasks.
fn vm_bell_wait(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, p: int) -> int {
    if p <= 0 || p > s.crew.io.handles.n / 2 || s.crew.io.handles.d[2 * p - 2] != 98 { return vm_wrong(s, m, v, "invalid bell") }
    let queue = s.crew.io.handles.d[2 * p - 1]
    if host_c(s.crew.io.host, "rt_queue_wake", queue, 0, 0, 0) < 0 { return vm_wrong(s, m, v, "cannot wake a queue") }
    let row = vm_crew_next(s, 0 - p)
    if row >= 0 { return vm_crew_start(s, mem, r, c, m, v, row) }
    mut i = 0
    while i < s.crew.task.n {
        if s.crew.task.d[i + 2] == 0 - p && s.crew.task.d[i + 1] == VM_T_FAILED() {
            s.crew.task.d[i + 1] = VM_T_JOINED()
            return vm_trap_pass(s, mem, m, v, s.crew.task.d[i] + 80)
        }
        i += VM_TASK_FIELDS()
    }
    return VM_NEXT()
}

fn vm_poll_arg(m: Ir, name: int) -> int {
    if name_is(m.names, name, "rt_queue_wait") || name_is(m.names, name, "rt_io_read") { return 4 }
    if name_is(m.names, name, "rt_net_accept") || name_is(m.names, name, "rt_fd_ready") { return 3 }
    if name_is(m.names, name, "rt_net_read_from") { return 5 }
    return 0
}

// fs.mmap supplies a private snapshot descriptor. Read it into the requested
// VM region with positioned reads, without exposing a host pointer or changing
// the descriptor's cursor. Publish the run only when every byte is present.
fn vm_file_map(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, m: Ir, v: int, d: int) -> int {
    let a = s.crew.io.host.args
    let addr = a[1]
    let fd = a[2]
    let n = a[3]
    let out = vm_writable(s, mem, m, v, a[4], 8)
    if out < 0 { return VM_WRONG() }
    let home = vm_record(s, mem, m, v, addr)
    if home < 0 { return VM_WRONG() }
    if n <= 0 { r[d] = 0 - 22 ; return VM_NEXT() }
    if n > 8 * VM_MAX_WORDS() { return vm_fault(s, 13) }
    vm_region_note(s, mem, home, addr)
    let p = vm_region_take(mem, home, (n + 15) & ~15)
    if p <= 0 { return vm_region_full(s, m, v, p) }
    let q = vm_writable(s, mem, m, v, p, n)
    if q < 0 { return VM_WRONG() }
    s.cost += n >> 4
    mut at = 0
    while at < n {
        let step = min2(n - at, 1 << 20)
        let k = host_c(s.crew.io.host, "rt_fd_read_at", fd, host_addr_i(mem.w) + q + at, step, at)
        if k <= 0 { r[d] = if k == 0 { 0 - 5 } else { k } ; return VM_NEXT() }
        if k > step { return vm_wrong(s, m, v, "file read returned too many bytes") }
        at += k
    }
    if mem.strict { vm_mark(mem, q, n) }
    vm_write(mem, out, 8, p)
    r[d] = 0
    return VM_NEXT()
}

fn vm_sys_call(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int) -> int {
    if !s.crew.io.on { return vm_wrong(s, m, v, "the system runtime is disabled outside program execution") }
    let name = m.ins.x[v]
    let spec = vm_sys_spec(m, name)
    let n = c.d[s.pc + 5] & 255
    if len(spec) != n + 1 || n > 8 { return vm_wrong(s, m, v, "invalid runtime call") }
    let list = c.d[s.pc + 4]
    mut a = s.crew.io.host.args
    for i in irange(1, 9) {
        a[i] = if i <= n { r[s.fp + c.pool.d[list + i - 1]] } else { 0 }
        s.crew.io.scratch[i + 8] = 0
    }
    if name_is(m.names, name, "rt_uses_begin") || name_is(m.names, name, "rt_uses_end") {
        return vm_bound(s, mem, m, v, a[1], name_is(m.names, name, "rt_uses_begin"))
    }
    if name_is(m.names, name, "rt_bound") {
        let b = vm_bound_get(s, mem, m, v, a[1], a[2], a[3])
        if b < 0 - 1 { return VM_WRONG() }
        r[d] = b
        return VM_NEXT()
    }
    if name_is(m.names, name, "rt_proc_exit") { s.site = a[1] ; return VM_LEFT() }
    if name_is(m.names, name, "rt_file_map_into") { return vm_file_map(s, mem, r, m, v, d) }
    if name_is(m.names, name, "rt_bell_new") {
        if a[1] < 0 { return vm_wrong(s, m, v, "invalid queue") }
        ints_push(s.crew.io.handles, 98)
        ints_push(s.crew.io.handles, a[1])
        r[d] = s.crew.io.handles.n / 2
        return VM_NEXT()
    }
    if name_is(m.names, name, "rt_bell_scope") {
        let p = a[1]
        if p <= 0 || p > s.crew.io.handles.n / 2 || s.crew.io.handles.d[2 * p - 2] != 98 { return vm_wrong(s, m, v, "invalid bell") }
        r[d] = s.crew.open.n
        vm_scope_begin(s, 0 - p, vm_scope_limit(s))
        return VM_NEXT()
    }
    if name_is(m.names, name, "rt_scope_back") {
        if s.crew.open.n == 0 || s.crew.open.n != a[1] + 2 || s.crew.open.d[s.crew.open.n - 1] >= 0 { return vm_wrong(s, m, v, "the wrong bell scope ended") }
        s.crew.open.n -= 2
        if m.ins.ty[v] != T_NONE() { r[d] = 0 }
        return VM_NEXT()
    }
    if name_is(m.names, name, "rt_ssl") {
        // Only the error-queue operation takes no host pointers. Do not
        // forward unchecked integers to the external library.
        if a[1] != 26 { return vm_wrong(s, m, v, "this TLS operation is unavailable in the interpreter") }
        for i in irange(2, 6) { if a[i] != 0 { return vm_wrong(s, m, v, "unexpected TLS argument") } }
    }
    if name_is(m.names, name, "rt_secret_new") {
        let sec = vm_private(s, mem, m, v, a[1], a[2])
        if sec == 0 { return vm_wrong(s, m, v, "cannot allocate private bytes") }
        r[d] = sec
        return VM_NEXT()
    }
    let kind = vm_sys_closer(m, VM_CODE_AT() + (1 << 28) + 16 * name)
    if kind != 0 {
        if kind == 5 {
            let wait = vm_bell_wait(s, mem, r, c, m, v, a[1])
            if wait != VM_NEXT() { return wait }
        }
        let how = vm_sys_close(s, mem, m, v, kind, a[1])
        if m.ins.ty[v] != T_NONE() { r[d] = s.ret[0] }
        return how
    }
    for i in irange(1, n + 1) {
        // The resource entry contains -1 once closed. The runtime
        // defines the result for this sentinel (including a second flush).
        if spec[i] == 115 && a[i] == 0 - 1 { continue }
        let value = vm_sys_pointer(s, mem, m, v, spec[i], i)
        if value < 0 && spec[i] != 105 {
            if s.msg.n > 0 { return VM_WRONG() }
            return vm_wrong(s, m, v, "invalid runtime buffer or resource")
        }
        a[i] = value
    }
    // Poll once whenever another interpreted task can make progress.
    // Retry the same instruction with its original absolute deadline.
    let limit = vm_poll_arg(m, name)
    let next = if limit > 0 { vm_crew_next(s, 0) } else { 0 - 1 }
    // The host cannot see the guest task's cancellation or scope. As in
    // rt__wait_fd, READY_SURE (bit 6) explicitly opts out of cancellation.
    let aware = limit > 0 && !(name_is(m.names, name, "rt_fd_ready") && (a[2] & 64) != 0)
    let asked = aware && vm_task_cancelled(s)
    let scope_end = if aware { vm_scope_limit(s) } else { vm_lsr(0 - 1, 1) }
    let deadline = if limit > 0 { min2(a[limit], scope_end) } else { 0 }
    let poll = deadline > 0 && (asked || next >= 0 || s.crew.fib.active != 0)
    if limit > 0 { a[limit] = if poll { 0 } else { deadline } }
    s.crew.io.host.name.n = 0
    put_name(s.crew.io.host.name, m.names, name)
    put(s.crew.io.host.name, 0)
    a[0] = host_find(s.crew.io.host.name.d)
    if a[0] == 0 { return vm_wrong(s, m, v, "the host has no such runtime service") }
    mut result = host_call(a)
    if limit > 0 && result == 0 - 60 {
        let now = vm_task_now(s, mem)
        if asked || now >= scope_end { result = 0 - 89 }
        else if poll && now < deadline {
            if s.crew.fib.active != 0 { return vm_park(s, mem, r, c) }
            return vm_crew_start(s, mem, r, c, m, v, next)
        }
    }
    for i in irange(1, n + 1) {
        if !vm_sys_written(s, mem, m, v, spec[i], i, result) { return vm_wrong(s, m, v, "invalid length returned by the runtime") }
    }
    if result > 0 && name_is(m.names, name, "rt_stream_new") {
        ints_push(s.crew.io.handles, 115)
        ints_push(s.crew.io.handles, result)
        result = s.crew.io.handles.n / 2
    } else if result != 0 && name_is(m.names, name, "rt_argv") {
        let size = host_c(s.crew.io.host, "strlen", result, 0, 0, 0)
        result = vm_sys_text(mem, result, size + 1)
        if result == 0 { return vm_wrong(s, m, v, "cannot read the program argument") }
    }
    if m.ins.ty[v] != T_NONE() { r[d] = result }
    return VM_NEXT()
}

fn vm_rare_callx(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int) -> int {
    if s.crew.fib.active != 0 && s.calls.n == 0 && s.runs.n == VM_RUN() {
        return vm_fiber_end(s, mem, r, c, m, v)
    }
    let id = c.d[s.pc + 5] >> 8
    let list = c.d[s.pc + 4]
    let n = c.d[s.pc + 5] & 255
    let a = if n > 0 { r[s.fp + c.pool.d[list]] } else { 0 }
    s.b = if n > 1 { r[s.fp + c.pool.d[list + 1]] } else { 0 }
    s.c = if n > 2 { r[s.fp + c.pool.d[list + 2]] } else { 0 }
    s.sticky = 2
    if id == VM_X_SYSTEM() { return vm_sys_call(s, mem, r, c, m, v, d) }
    if id == VM_X_DEADLINE() { r[d] = min2(a, vm_scope_limit(s)) ; return VM_NEXT() }
    if id == VM_X_KERNEL() {
        if a == 0 - 1 && s.crew.kernel >= 0 { return vm_kernel_step(s) }
        if a < 0 || s.b < 0 { return vm_wrong(s, m, v, "invalid kernel round") }
        s.crew.kernel = if a == 0 { 0 - 1 } else { a }
        s.crew.kernel_fp = s.fp
        s.crew.kernel_site = s.b
        return VM_NEXT()
    }
    // The routines of regions change only the record and what belongs to it, which is looked at like every store
    if s.no_write > 0 && (id <= VM_X_FLUSH() || id == VM_X_LIMIT()) { return vm_wrong(s, m, v, "an effect in a call of a function that is `pure` or only `reads`") }
    if id == VM_X_PRINT() {
        put_int(s.out, a)
        put(s.out, 10)
        return VM_NEXT()
    }
    if id == VM_X_PRINT_F64() {
        put_hex(s.out, a, 16)
        put(s.out, 10)
        return VM_NEXT()
    }
    if id == VM_X_C() {
        s.op[4] = c.d[s.pc + 6]
        let x = vm_float3(s.op, 54, a, s.b, 0)
        if m.ins.ty[v] != T_NONE() { r[d] = if m.ins.ty[v] == T_F32() { vm_u32(x) } else { x } }
        return VM_NEXT()
    }
    if id == VM_X_FLUSH() {
        mut status = 0
        if s.crew.io.on {
            if s.out.n != 0 {
                host_c(s.crew.io.host, "rt_out", host_addr(s.out.d), s.out.n, 0, 0)
                s.out.n = 0
            }
            status = host_c(s.crew.io.host, "rt_flush", 0, 0, 0, 0)
        }
        if m.ins.ty[v] != T_NONE() { r[d] = status }
        return VM_NEXT()
    }
    if id == VM_X_OUT() { return vm_out(s, mem, m, v, a, s.b) }
    if id == VM_X_LIMIT() {
        mem.limit = a
        return VM_NEXT()
    }
    if id == VM_X_ALLOC() {
        if a < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
        let p = vm_heap(mem, a, 16, true, VM_K_HEAP(), a)
        if p == 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
        if m.ins.ty[v] != T_NONE() { r[d] = p }
        return VM_NEXT()
    }
    if id == VM_X_PANIC() { return vm_panic(s, mem, m, v, a, s.b) }
    if id == VM_X_EXIT() {
        s.site = a
        return VM_LEFT()
    }
    if id == VM_X_BYTE() || id == VM_X_PAIR() {
        let gap = if id == VM_X_PAIR() { r[s.fp + c.pool.d[list + 4]] } else { 0 }
        let last = if id == VM_X_PAIR() { r[s.fp + c.pool.d[list + 3]] } else { s.c }
        if gap < 0 || s.b < 0 { return vm_wrong(s, m, v, "negative byte search span") }
        mut found = 0 - 1
        if gap < s.b {
            let q = vm_readable(s, mem, m, v, a, s.b)
            if q < 0 { return VM_WRONG() }
            s.cost += s.b >> 4
            for i in irange(0, s.b - gap) {
                if vm_read(mem, q + i, 1) == s.c && vm_read(mem, q + i + gap, 1) == last { found = i ; break }
            }
        }
        r[d] = found
        return VM_NEXT()
    }
    if id == VM_X_MEMCMP() || id == VM_X_MEMMOVE() {
        let how = if id == VM_X_MEMCMP() { vm_memcmp(s, mem, m, v, a) } else { vm_mcopy(s, mem, m, v, a, s.b, s.c) }
        if how == VM_NEXT() && m.ins.ty[v] != T_NONE() { r[d] = if id == VM_X_MEMCMP() { s.op[0] } else { a } }
        return how
    }
    if id == VM_X_UTF8() {
        if s.b < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
        if s.b == 0 { r[d] = 0 - 1 ; return VM_NEXT() }
        let q = vm_readable(s, mem, m, v, a, s.b)
        if q < 0 { return VM_WRONG() }
        s.cost += s.b >> 4
        r[d] = vm_utf8_check(mem, q, s.b)
        return VM_NEXT()
    }
    if id == VM_X_PRODUCT() || id == VM_X_PRODUCT8() { return vm_product(s, mem, m, v, a, if id == VM_X_PRODUCT() { 4 } else { 8 }) }
    if id == VM_X_PRODUCT_T() { return vm_product_t(s, mem, m, v, a) }
    if id == VM_X_GEMV32() || id == VM_X_GEMV64() { return vm_gemv(s, mem, m, v, a, if id == VM_X_GEMV32() { 4 } else { 8 }) }
    if id == VM_X_AXPY32() || id == VM_X_AXPY64() {
        s.op[0] = if n > 3 { r[s.fp + c.pool.d[list + 3]] } else { 0 }
        return vm_vec_axpy(s, mem, m, v, a, if id == VM_X_AXPY32() { 4 } else { 8 })
    }
    if id == VM_X_SCALE32() || id == VM_X_SCALE64() {
        s.op[0] = if n > 3 { r[s.fp + c.pool.d[list + 3]] } else { 0 }
        return vm_vec_scale(s, mem, m, v, a, if id == VM_X_SCALE32() { 4 } else { 8 })
    }
    if id == VM_X_DOT_LANES32() || id == VM_X_DOT_LANES64() {
        s.op[0] = if n > 3 { r[s.fp + c.pool.d[list + 3]] } else { 0 }
        return vm_vec_dot_lanes(s, mem, m, v, a, if id == VM_X_DOT_LANES32() { 4 } else { 8 })
    }
    if id == VM_X_EXP_SUB_LANES32() {
        s.op[0] = if n > 3 { r[s.fp + c.pool.d[list + 3]] } else { 0 }
        s.op[1] = if n > 4 { r[s.fp + c.pool.d[list + 4]] } else { 0 }
        s.op[4] = c.d[s.pc + 6]
        return vm_vec_exp_sub_lanes(s, mem, m, v, a)
    }
    if id == VM_X_GPU_STATS() {
        let p = vm_writable(s, mem, m, v, a, 40)
        if p < 0 { return VM_WRONG() }
        for i in irange(0, 5) { vm_write(mem, p + i * 8, 8, 0) }
        return VM_NEXT()
    }
    if id == VM_X_NO_KERNEL() {
        if m.ins.ty[v] != T_NONE() { r[d] = 0 - 95 } // -ENOTSUP, as in runtime/arm64/accel.S
        return VM_NEXT()
    }
    if id == VM_X_NOWORK() {
        if m.ins.ty[v] != T_NONE() { r[d] = 0 }
        return VM_NEXT()
    }
    if id == VM_X_ERR() {
        let from = if s.b > 0 { vm_readable(s, mem, m, v, a, s.b) } else { 0 }
        if from < 0 { return VM_WRONG() }
        mut t = bytes_new(s.b + 8)
        for i in irange(0, s.b) { put(t, vm_read(mem, from + i, 1)) }
        write_out(2, t)
        return VM_NEXT()
    }
    if id == VM_X_RANDOM() || id == VM_X_MAP_SEED() {
        // Program execution uses the checked runtime buffer interface. The
        // reference IR runner and constant evaluation have no host effects
        // and need the same bytes on both sides of an optimisation.
        if id == VM_X_RANDOM() && s.crew.io.on {
            if s.b <= 0 { return VM_NEXT() }
            return vm_sys_call(s, mem, r, c, m, v, d)
        }
        let count = if id == VM_X_MAP_SEED() { 16 } else { s.b }
        let to = if count > 0 { vm_writable(s, mem, m, v, a, count) } else { 0 }
        if to < 0 { return VM_WRONG() }
        for i in irange(0, count) { vm_write(mem, to + i, 1, (i * 167 + 13) & 255) }
        return VM_NEXT()
    }
    if id >= VM_X_LOCK() && id <= VM_X_UNLOCK() { return vm_lock(s, mem, r, c, m, v, id, a) }
    if id == VM_X_PAGE() {
        let q = vm_writable(s, mem, m, v, a, 8)
        if q < 0 { return VM_WRONG() }
        vm_write(mem, q, 8, s.b)
        return VM_NEXT()
    }
    if id == VM_X_GROUP() { r[d] = 0 ; return VM_NEXT() } // use the ordinary single-transfer path
    if id >= VM_X_RING() && id <= VM_X_RING() + 5 { s.op[0] = a ; return vm_ring(s, mem, r, m, v, d, id - VM_X_RING()) }
    if id == VM_X_WAKE() { vm_wait_wake(s.crew.fib.waits, a, s.b != 0) ; return VM_NEXT() }
    if id == VM_X_DEAL() || id == VM_X_SPIN() { return VM_NEXT() }
    if id == VM_X_RUN() || id == VM_X_PAR() || id == VM_X_PARS() { return vm_task(s, mem, r, c, m, v, d, a) }
    if id == VM_X_TEXT() || id == VM_X_SAID() || id == VM_X_WHERE() { return vm_trap_text(s, mem, r, c, m, v, d, a) }
    if id == VM_X_PASS() { return vm_trap_pass(s, mem, m, v, a) }
    if id == VM_X_OWN() {
        let p = if s.own != 0 { s.own } else { vm_home(s, mem) }
        if p == 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
        if m.ins.ty[v] != T_NONE() { r[d] = p }
        return VM_NEXT()
    }
    if id == VM_X_USE() {
        if a != 0 && vm_record(s, mem, m, v, a) < 0 { return VM_WRONG() }
        if m.ins.ty[v] != T_NONE() { r[d] = s.own }
        s.own = a
        return VM_NEXT()
    }
    if id == VM_X_WAIT() { return vm_word_wait(s, mem, r, c, m, v, d, a) }
    if id >= VM_X_NEW() && id <= VM_X_NOW() { return vm_crew(s, mem, r, c, m, v, d, a) }
    if id >= VM_X_SHUT() { return vm_entries(s, mem, r, c, m, v, a) }
    return vm_region(s, mem, r, c, m, v, d, a)
}

// The task ends with the n bytes of text at p, which stand in s.msg afterwards
fn vm_panic(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int) -> int {
    if n < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
    let q = if n > 0 { vm_readable(s, mem, m, v, p, n) } else { 0 }
    if q < 0 { return VM_WRONG() }
    // The runtime keeps so many bytes, without a part of a character at the end
    mut k = min2(n, VM_PANIC_MAX())
    while k > 0 && k < n && (vm_read(mem, q + k, 1) & 192) == 128 { k -= 1 }
    s.msg.n = 0
    for i in irange(0, k) { put(s.msg, vm_read(mem, q + i, 1)) }
    return vm_fault(s, 16)
}
fn VM_PANIC_MAX() -> int { return 540 }         // TRAP_TEXT_MAX of the runtime

// First byte of the first ill-formed sequence, or -1. Check the
// narrower second-byte ranges for E0, ED, F0 and F4 explicitly.
fn vm_utf8_check(mem: VmMem, q: int, n: int) -> int {
    mut i = 0
    while i < n {
        let a = vm_read(mem, q + i, 1)
        if a < 128 { i += 1 ; continue }
        if a < 194 || a > 244 { return i }
        let size = if a < 224 { 2 } else if a < 240 { 3 } else { 4 }
        if i + size > n { return i }
        let b = vm_read(mem, q + i + 1, 1)
        if (b & 192) != 128 { return i }
        if (a == 224 && b < 160) || (a == 237 && b >= 160) { return i }
        if (a == 240 && b < 144) || (a == 244 && b >= 144) { return i }
        for j in irange(2, size) { if (vm_read(mem, q + i + j, 1) & 192) != 128 { return i } }
        i += size
    }
    return 0 - 1
}

// Compares s.c bytes at a and at s.b: -1, 0 or 1 in s.op[0]
fn vm_memcmp(mut s: VmRun, mem: VmMem, m: Ir, v: int, a: int) -> int {
    s.op[0] = 0
    s.cost += max2(s.c, 0) >> 4
    if s.c < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
    if s.c == 0 { return VM_NEXT() }
    let q1 = vm_readable(s, mem, m, v, a, s.c)
    if q1 < 0 { return VM_WRONG() }
    let q2 = vm_readable(s, mem, m, v, s.b, s.c)
    if q2 < 0 { return VM_WRONG() }
    for i in irange(0, s.c) {
        let x = vm_read(mem, q1 + i, 1)
        let y = vm_read(mem, q2 + i, 1)
        if x != y {
            s.op[0] = if x < y { 0 - 1 } else { 1 }
            return VM_NEXT()
        }
    }
    return VM_NEXT()
}

fn vm_out(mut s: VmRun, mem: VmMem, m: Ir, v: int, p: int, n: int) -> int {
    if n < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
    if n == 0 { return VM_NEXT() }
    let q = vm_readable(s, mem, m, v, p, n)
    if q < 0 || (s.turns.open.n > 0 && !vm_apart(s, mem, m, v, p, n, false)) { return VM_WRONG() }
    mut i = 0
    while i < n {
        put(s.out, vm_read(mem, q + i, 1))
        i += 1
    }
    return VM_NEXT()
}

// ---- regions, docs/runtime.md ------------------------------------------------------------------------------------------------------
// Record: cur 0, end 8, chunk 16, fins 24, total 32 (bit 0 = the region of a shared value), first 40. A chunk starts with
// 32 bytes of its own: the older chunk and its size.
fn vm_field(mem: VmMem, q: int, at: int) -> int { return vm_read(mem, q + at, 8) }
fn vm_set_field(mut mem: VmMem, q: int, at: int, x: int) { vm_write(mem, q + at, 8, x) }

// The region of the task, made when somebody asks for it: 0 when the simulated memory is full
fn vm_home(mut s: VmRun, mut mem: VmMem) -> int {
    if s.home != 0 { return s.home }
    let p = vm_heap(mem, 48, 16, true, VM_K_HEAP(), 48)
    if p == 0 { return 0 }
    let q = vm_find(mem, p, 48, true)
    for i in irange(0, 6) { vm_set_field(mem, q, 8 * i, 0) }
    s.home = p
    return p
}

// Place of the record of a region; -1 after a message
fn vm_record(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, p: int) -> int {
    if vm_writable(s, mem, m, v, p, 48) < 0 || vm_readable(s, mem, m, v, p, 48) < 0 { return 0 - 1 }
    if (p & 15) != 0 {
        vm_wrong(s, m, v, "the address of the region is not a multiple of 16")
        return 0 - 1
    }
    return vm_find(mem, p, 48, true)
}

fn vm_region(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int, a: int) -> int {
    let id = c.d[s.pc + 5] >> 8
    let q = vm_record(s, mem, m, v, a)
    if q < 0 { return VM_WRONG() }
    if id != VM_X_FREE() { vm_region_note(s, mem, q, a) }
    if id == VM_X_MORE() {
        if s.b < 0 || !vm_is_power(s.c) { return vm_wrong(s, m, v, "size or alignment is wrong") }
        s.cost += s.b >> 4
        let p = vm_region_more(mem, q, s.b, max2(s.c, 16))
        if p <= 0 { return vm_region_full(s, m, v, p) }
        if m.ins.ty[v] != T_NONE() { r[d] = p }
        return VM_NEXT()
    }
    if id == VM_X_GIVE() { return vm_region_give(s, mem, m, v, q, s.b, s.c) }
    if id == VM_X_GROW() {
        let p = vm_region_grow(s, mem, m, v, q, r[s.fp + c.pool.d[c.d[s.pc + 4] + 3]])
        if p < 0 { return VM_WRONG() }
        if s.kind != 0 { return VM_TRAPPED() }
        if m.ins.ty[v] != T_NONE() { r[d] = p }
        return VM_NEXT()
    }
    if id == VM_X_CLOSE() {
        if !vm_closes(s, m, v, s.b) { return VM_WRONG() }
        let p = vm_entry_new(mem, q, a, s.b, s.c)
        if p == 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
        if m.ins.ty[v] != T_NONE() { r[d] = p }
        return VM_NEXT()
    }
    if id == VM_X_HAND() && (vm_field(mem, q, 40) != 0 || vm_field(mem, q, 24) != 0 || vm_field(mem, q, 16) != 0) {
        return vm_wrong(s, m, v, "the region that takes over is not empty")
    }
    if id == VM_X_JOIN() || id == VM_X_HAND() { return vm_region_join(s, mem, m, v, q, a) }
    let how = vm_region_closing(s, mem, r, c, m, v, q)
    if how != VM_NEXT() { return how }
    if mem.far.n > 0 { if vm_region_late(mem, q) { return vm_wrong(s, m, v, "memory of this region, which ends here, is in the free lists of a region that goes on") } }
    if id == VM_X_RESET() { vm_region_reset(mem, q) }
    else {
        // A closer can itself trap. Keep this region on the unwind list until all have run.
        let start = if s.runs.n > 0 { s.runs.d[s.runs.n - VM_RUN() + 9] } else { 0 }
        vm_forget(s.regs, start, a)
        vm_region_free(mem, q)
    }
    return VM_NEXT()
}

fn vm_region_full(mut s: VmRun, m: Ir, v: int, p: int) -> int {
    if p < 0 { return vm_fault(s, 13) }
    return vm_wrong(s, m, v, "the simulated memory is full")
}

// Memory of the runtime, first what has come back, at a new address: 0 when the simulated memory is full
fn vm_piece(mut mem: VmMem, bytes: int, kind: int) -> int {
    mut i = mem.spare.n - 3
    while i >= 0 {
        if mem.spare.d[i + 2] == bytes {
            let id = mem.spare.d[i]
            let word = mem.spare.d[i + 1]
            buf_copy(mem.spare.d, i, mem.spare.d, i + 3, mem.spare.n - i - 3)
            mem.spare.n -= 3
            mem.turn += 1
            if mem.strict { vm_wipe(mem, word, word + ((bytes + 15) >> 3)) }
            vm_kind(mem, id, kind, bytes)
            return vm_object(mem, id, word, bytes, 16, true)
        }
        i -= 3
    }
    return vm_heap(mem, bytes, 16, true, kind, bytes)
}

// The piece at p comes back, `kind` is what its address means from now on
fn vm_piece_free(mut mem: VmMem, p: int, kind: int) {
    let id = p >> 30
    ints_push(mem.spare, id)
    ints_push(mem.spare, (p + mem.obj[id * 4 + 3]) >> 3)
    ints_push(mem.spare, mem.kind[id * 4 + 1])
    vm_close(mem, id, kind)
}

// A chunk of memory: its address, 0 when the simulated memory is full, -1 above the limit
fn vm_chunk(mut mem: VmMem, bytes: int) -> int {
    if mem.taken + bytes > mem.limit { return 0 - 1 }
    mem.taken += bytes
    return vm_piece(mem, bytes, VM_K_CHUNK())
}

fn vm_region_more(mut mem: VmMem, q: int, size: int, align: int) -> int {
    if size > 1 << 47 || align > 1 << 47 { return 0 - 1 }
    let old = vm_field(mem, q, 16)
    mut bytes = 4096
    if old != 0 { bytes = min2(1 << 20, 2 * mem.kind[(old >> 30) * 4 + 1]) }
    let need = 32 + size + align
    if bytes < need { bytes = (need + 4095) & ~4095 }
    let chunk = vm_chunk(mem, bytes)
    if chunk <= 0 { return chunk }
    let at = vm_find(mem, chunk, 32, true)
    vm_set_field(mem, at, 0, old)
    vm_set_field(mem, at, 8, bytes)
    let p = (chunk + 32 + align - 1) & ~(align - 1)
    vm_set_field(mem, q, 0, p + ((size + 15) & ~15))
    vm_set_field(mem, q, 8, chunk + bytes)
    vm_set_field(mem, q, 16, chunk)
    vm_set_field(mem, q, 32, vm_field(mem, q, 32) + bytes)
    return p
}

// What compiled code does in line: the next bytes of the chunk, or more memory. size is a multiple of 16
fn vm_region_take(mut mem: VmMem, q: int, size: int) -> int {
    let p = vm_field(mem, q, 0)
    if p == 0 || size > vm_field(mem, q, 8) - p { return vm_region_more(mem, q, size, 16) }
    vm_set_field(mem, q, 0, p + size)
    return p
}

// Is the object at p a chunk of the region, or the memory of the frame it began with?
fn vm_region_owns(mem: VmMem, q: int, p: int) -> bool {
    let first = vm_field(mem, q, 40)
    if first != 0 && p >> 30 == first >> 30 { return true }
    mut chunk = vm_field(mem, q, 16)
    while chunk != 0 {
        if chunk >> 30 == p >> 30 { return true }
        chunk = vm_field(mem, vm_find(mem, chunk, 32, false), 0)
    }
    return false
}

// The last piece can be taken again at once. Everything else could be, here it stays unused until the region ends
fn vm_region_give(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, q: int, p: int, size: int) -> int {
    if size < 0 { return vm_wrong(s, m, v, "the number of bytes is negative") }
    let n = (size + 15) & ~15
    if n == 0 { return VM_NEXT() }
    let at = vm_writable(s, mem, m, v, p, n)
    if at < 0 { return VM_WRONG() }
    if (p & 15) != 0 { return vm_wrong(s, m, v, "the memory was not taken from this region") }
    if !vm_region_owns(mem, q, p) {
        if (vm_field(mem, q, 32) & 2) != 0 { return VM_NEXT() }                  // the mark: it may be memory of another region, and is left alone
        // A function that takes an argument may put its old buffer into a region of its own, which ends first (docs/flow.md), and a round of a
        // parallel loop gives what it has replaced to the region that stands in for the outer one and becomes part of it. The other way
        // round is a mistake: then the list keeps memory that is gone, see vm_region_late
        let k = mem.kind[(p >> 30) * 4]
        if k != VM_K_CHUNK() && k != VM_K_SLOT() { return vm_wrong(s, m, v, "the memory was not taken from this region") }
        ints_push(mem.far, p)
        ints_push(mem.far, q)
    }
    let last = p + n == vm_field(mem, q, 0)
    if last { vm_set_field(mem, q, 0, p) }
    if mem.strict {
        vm_wipe(mem, at >> 3, (at + n) >> 3)
        mut i = at >> 3
        while !last && i < (at + n) >> 3 {
            mem.gone[i] = 1
            i += 1
        }
        mem.gave = true
    }
    return VM_NEXT()
}

// The piece at s.b of s.c bytes gets `size` bytes: its address, -1 after a message; s.kind is set when there is no memory
fn vm_region_grow(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, q: int, size: int) -> int {
    let p = s.b
    let have = (s.c + 15) & ~15
    if s.c < 0 || size < 0 {
        vm_wrong(s, m, v, "the number of bytes is negative")
        return 0 - 1
    }
    let want = if size > 1 << 47 { size } else { (size + 15) & ~15 }
    if have > 0 {
        if want <= have {
            if vm_region_give(s, mem, m, v, q, p + want, have - want) != VM_NEXT() { return 0 - 1 }
            return p
        }
        if vm_writable(s, mem, m, v, p, have) < 0 { return 0 - 1 }
        if p + have == vm_field(mem, q, 0) && want <= vm_field(mem, q, 8) - p {
            vm_set_field(mem, q, 0, p + want)
            return p
        }
    }
    let to = vm_region_take(mem, q, want)
    if to <= 0 {
        if vm_region_full(s, m, v, to) == VM_WRONG() { return 0 - 1 }
        return 0
    }
    if have > 0 && (vm_mcopy(s, mem, m, v, to, p, have) != VM_NEXT() || vm_region_give(s, mem, m, v, q, p, have) != VM_NEXT()) { return 0 - 1 }
    return to
}

// Region q ends: its free lists are gone. Does another region that goes on have memory of q in its lists?
fn vm_region_late(mut mem: VmMem, q: int) -> bool {
    mut n = 0
    mut late = false
    mut i = 0
    while i < mem.far.n {
        if mem.far.d[i + 1] != q {
            if vm_region_owns(mem, q, mem.far.d[i]) { late = true }
            mem.far.d[n] = mem.far.d[i]
            mem.far.d[n + 1] = mem.far.d[i + 1]
            n += 2
        }
        i += 2
    }
    mem.far.n = n
    return late
}

fn vm_region_chunks_free(mut mem: VmMem, first: int) {
    mut p = first
    while p != 0 {
        let older = vm_field(mem, vm_find(mem, p, 32, false), 0)
        mem.taken -= mem.kind[(p >> 30) * 4 + 1]
        vm_piece_free(mem, p, VM_K_FREED())
        p = older
    }
}

fn vm_region_free(mut mem: VmMem, q: int) {
    vm_region_chunks_free(mem, vm_field(mem, q, 16))
    let first = vm_field(mem, q, 40)
    if first != 0 && mem.gave {
        // The memory of the frame belongs to the function again, all of it
        let at = vm_find(mem, first, 1, true)
        mut j = at >> 3
        while j < (at + mem.obj[(first >> 30) * 4 + 1] - first) >> 3 {
            mem.gone[j] = 0
            j += 1
        }
    }
    mut i = 0
    while i < 48 {
        vm_set_field(mem, q, i, 0)
        i += 8
    }
}

fn vm_region_reset(mut mem: VmMem, q: int) {
    let p = vm_field(mem, q, 16)
    if p == 0 {
        let first = vm_field(mem, q, 40)
        if first != 0 && mem.strict {
            let from = vm_find(mem, first, 1, true)
            vm_wipe(mem, from >> 3, (from + vm_field(mem, q, 8) - first) >> 3)
        }
        vm_set_field(mem, q, 0, first)
        return
    }
    let at = vm_find(mem, p, 32, false)
    let bytes = vm_field(mem, at, 8)
    vm_region_chunks_free(mem, vm_field(mem, at, 0))
    if mem.strict { vm_wipe(mem, at >> 3, (at + bytes + 7) >> 3) }
    vm_set_field(mem, at, 0, 0)
    vm_set_field(mem, at, 8, bytes)
    vm_set_field(mem, q, 0, p + 32)
    vm_set_field(mem, q, 8, p + bytes)
    vm_set_field(mem, q, 32, bytes + (vm_field(mem, q, 32) & 3))
}

// Everything of the child (its record is at s.b) goes to the parent (at `parent`), whose newest chunk stays the newest
fn vm_region_join(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, q: int, parent: int) -> int {
    let k = vm_record(s, mem, m, v, s.b)
    if k < 0 { return VM_WRONG() }
    if k == q { return vm_wrong(s, m, v, "a region cannot join itself") }
    mut i = 0
    while i < mem.far.n { if mem.far.d[i + 1] == k { mem.far.d[i + 1] = q } ; i += 2 }
    if vm_field(mem, k, 40) != 0 { return vm_wrong(s, m, v, "a region that begins with memory of a frame cannot be handed over") }
    if !vm_entries_join(mem, q, k, parent) { return vm_list_damaged(s, m, v) }
    let chunk = vm_field(mem, k, 16)
    let own = vm_field(mem, q, 16)
    if chunk != 0 && own != 0 {
        let at = vm_find(mem, own, 32, true)
        let older = vm_field(mem, at, 0)
        vm_set_field(mem, at, 0, chunk)
        mut last = vm_find(mem, chunk, 32, true)
        while vm_field(mem, last, 0) != 0 { last = vm_find(mem, vm_field(mem, last, 0), 32, true) }
        vm_set_field(mem, last, 0, older)
    } else if chunk != 0 {
        vm_set_field(mem, q, 0, vm_field(mem, k, 0))
        vm_set_field(mem, q, 8, vm_field(mem, k, 8))
        vm_set_field(mem, q, 16, chunk)
    }
    // Bit 0 marks the region of a shared value, each keeps its own
    let mark = vm_field(mem, k, 32) & 3
    vm_set_field(mem, q, 32, vm_field(mem, q, 32) + vm_field(mem, k, 32) - mark)
    vm_set_field(mem, k, 16, 0)
    vm_region_free(mem, k)
    vm_set_field(mem, k, 32, mark)
    return VM_NEXT()
}

// ---- resources of a region -----------------------------------------------------------------------------------------------------------
// Compiled code sees the first 8 bytes of an entry, the value. The rest belongs to the runtime, the object ends in front of it
fn VM_E_OLDER() -> int { return 8 }
fn VM_E_FN() -> int { return 16 }       // 0 = closed
fn VM_E_REGION() -> int { return 24 }   // address of the record
fn VM_E_BYTES() -> int { return 48 }

fn vm_entry_new(mut mem: VmMem, q: int, record: int, close: int, value: int) -> int {
    let p = vm_piece(mem, VM_E_BYTES(), VM_K_ENTRY())
    if p == 0 { return 0 }
    mem.obj[(p >> 30) * 4 + 1] = p + 8
    mem.obj[(p >> 30) * 4 + 2] = p + 8
    let e = vm_find(mem, p, 8, true)
    vm_set_field(mem, e, 0, value)
    vm_set_field(mem, e, VM_E_FN(), close)
    vm_entry_link(mem, q, record, p, e)
    return p
}

fn vm_entry_link(mut mem: VmMem, q: int, record: int, p: int, e: int) {
    vm_set_field(mem, e, VM_E_REGION(), record)
    vm_set_field(mem, e, VM_E_OLDER(), vm_field(mem, q, 24))
    vm_set_field(mem, q, 24, p)
}

// Takes the entry out of the list of its region; false when the region is not there any more
fn vm_entry_unlink(mut mem: VmMem, p: int, e: int) -> bool {
    let q = vm_find(mem, vm_field(mem, e, VM_E_REGION()), 48, true)
    if q < 0 { return false }
    mut at = q + 24
    while vm_read(mem, at, 8) != p {
        let newer = vm_entry_at(mem, vm_read(mem, at, 8))
        if newer < 0 { return false }
        at = newer + VM_E_OLDER()
    }
    vm_write(mem, at, 8, vm_field(mem, e, VM_E_OLDER()))
    return true
}

// Place of the entry with the address p, -1 when there is none
fn vm_entry_at(mem: VmMem, p: int) -> int {
    let e = vm_find(mem, p, 8, true)
    return if e >= 0 && mem.kind[(p >> 30) * 4] == VM_K_ENTRY() { e } else { 0 - 1 }
}

// The resources of the child are younger than those of the parent: they are closed first. False when a list is damaged
fn vm_entries_join(mut mem: VmMem, q: int, k: int, parent: int) -> bool {
    mut p = vm_field(mem, k, 24)
    if p == 0 { return true }
    let older = vm_field(mem, q, 24)
    vm_set_field(mem, q, 24, p)
    while p != 0 {
        let e = vm_entry_at(mem, p)
        if e < 0 { return false }
        vm_set_field(mem, e, VM_E_REGION(), parent)
        p = vm_field(mem, e, VM_E_OLDER())
        if p == 0 { vm_set_field(mem, e, VM_E_OLDER(), older) }
    }
    return true
}

// Only a copy of a record, which is not a region, leads here
fn vm_list_damaged(mut s: VmRun, m: Ir, v: int) -> int { return vm_wrong(s, m, v, "the list of resources of the region is damaged") }

fn vm_entries(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, p: int) -> int {
    let id = c.d[s.pc + 5] >> 8
    if vm_writable(s, mem, m, v, p, 8) < 0 { return VM_WRONG() }
    let e = vm_entry_at(mem, p)
    if e < 0 { return vm_wrong(s, m, v, "the address is not the entry of a resource") }
    let open = vm_field(mem, e, VM_E_FN()) != 0
    if id == VM_X_SHUT() {
        if open { return vm_entry_shut(s, mem, r, c, m, v, e, s.pc + 8) }
        s.ret[0] = 0
        return VM_NEXT()
    }
    // The call returns to this row, which then finds the entry closed
    if id == VM_X_END() && open { return vm_entry_shut(s, mem, r, c, m, v, e, s.pc) }
    let to = if id == VM_X_MOVE() { vm_record(s, mem, m, v, s.b) } else { 0 }
    if to < 0 { return VM_WRONG() }
    if id == VM_X_MOVE() { vm_region_note(s, mem, to, s.b) }
    if !vm_entry_unlink(mem, p, e) { return vm_wrong(s, m, v, "the region of the resource is not there any more") }
    if id == VM_X_MOVE() { vm_entry_link(mem, to, s.b, p, e) } else { vm_piece_free(mem, p, VM_K_ENDED()) }
    return VM_NEXT()
}

// Can the function behind the address close resources? Says why not
fn vm_lets_go(m: Ir, address: int) -> bool {
    let name = (address - VM_CODE_AT() - (1 << 28)) >> 4
    return name >= 0 && name < m.names.size.n && name_is(m.names, name, "rt_task_drop")
}
fn vm_closes(mut s: VmRun, m: Ir, v: int, address: int) -> bool {
    if vm_lets_go(m, address) { return true }
    if s.crew.io.on && vm_sys_closer(m, address) != 0 { return true }
    let p = address - VM_CODE_AT()
    let f = p >> 4
    if (p & 15) != 0 || f < 0 || f >= m.fun.n {
        vm_wrong(s, m, v, "the function that closes a resource does not belong to this module")
        return false
    }
    if m.fun.nparams[f] != 1 || m.pool.d[m.fun.params[f]] != T_I64() {
        vm_wrong(s, m, v, "a function that closes a resource takes one i64")
        return false
    }
    if m.fun.nrets[f] > 1 || (m.fun.nrets[f] == 1 && m.pool.d[m.fun.rets[f]] != T_I64()) {
        vm_wrong(s, m, v, "a function that closes a resource gives one i64 or nothing")
        return false
    }
    return true
}

// Calls the function of an open entry, which is closed from then on. The function returns to row `back`
fn vm_entry_shut(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, e: int, back: int) -> int {
    let kind = vm_sys_closer(m, vm_field(mem, e, VM_E_FN()))
    if kind != 0 {
        if kind == 5 {
            let wait = vm_bell_wait(s, mem, r, c, m, v, vm_field(mem, e, 0))
            if wait != VM_NEXT() { return wait }
        }
        let done = vm_sys_close(s, mem, m, v, kind, vm_field(mem, e, 0))
        if done != VM_NEXT() { return done }
        vm_set_field(mem, e, 0, 0 - 1)
        vm_set_field(mem, e, VM_E_FN(), 0)
        s.pc = back
        return VM_GO()
    }
    if vm_lets_go(m, vm_field(mem, e, VM_E_FN())) {
        // The task of this entry: the row runs again until its region is empty
        let done = vm_crew_drop(s, mem, r, c, m, v, vm_field(mem, e, 0))
        if done != VM_NEXT() { return done }
        vm_set_field(mem, e, 0, 0 - 1)
        vm_set_field(mem, e, VM_E_FN(), 0)
        s.ret[0] = 0
        s.pc = back
        return VM_GO()
    }
    let f = (vm_field(mem, e, VM_E_FN()) - VM_CODE_AT()) >> 4
    if v >= 0 && m.ins.ty[v] != T_NONE() && m.fun.nrets[f] == 0 { return vm_wrong(s, m, v, "the function that closes this resource gives no result") }
    s.b = vm_field(mem, e, 0)
    let how = vm_enter(s, mem, r, c, m, v, f, back)
    if how == VM_GO() {
        vm_set_field(mem, e, 0, 0 - 1)
        vm_set_field(mem, e, VM_E_FN(), 0)
    }
    return how
}

// Closes the resources of a region, the newest first, and gives their entries back. The calls return to this row
fn vm_region_closing(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, q: int) -> int {
    while vm_field(mem, q, 24) != 0 {
        let p = vm_field(mem, q, 24)
        let e = vm_entry_at(mem, p)
        if e < 0 { return vm_list_damaged(s, m, v) }
        if vm_field(mem, e, VM_E_FN()) != 0 { return vm_entry_shut(s, mem, r, c, m, v, e, s.pc) }
        vm_set_field(mem, q, 24, vm_field(mem, e, VM_E_OLDER()))
        vm_piece_free(mem, p, VM_K_ENDED())
    }
    return VM_NEXT()
}

// ---- the machine as a whole ------------------------------------------------------------------------------------------------------------
// Shared values: lock at 0, 1 = a task failed while it held it at 4, region of the content at 32. One task runs here, so a lock that is
// taken belongs to it
fn vm_lock(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, id: int, p: int) -> int {
    let q = vm_writable(s, mem, m, v, p, 80)
    if q < 0 { return VM_WRONG() }
    let held = vm_read(mem, q, 4) != 0
    if id == VM_X_UNLOCK() {
        if !held { return vm_wrong(s, m, v, "the lock is given back by a task that does not hold it") }
        vm_write(mem, q, 4, 0)
        vm_held_drop(s, p)
        return VM_NEXT()
    }
    if held && id == VM_X_LOCK() { return vm_raise(s, "this task holds the lock of the value already") }
    if id == VM_X_LOCK() {
        if vm_read(mem, q + 4, 4) != 0 { return vm_raise(s, "a task failed while it changed this value") }
        vm_write(mem, q, 4, 1)
        ints_push(s.held, p)
        return VM_NEXT()
    }
    // This row runs again after each resource of the content that it closes
    let how = vm_region_closing(s, mem, r, c, m, v, q + 32)
    if how != VM_NEXT() { return how }
    vm_region_reset(mem, q + 32)
    vm_write(mem, q + 4, 4, 0)
    if !held { ints_push(s.held, p) }
    vm_write(mem, q, 4, 1)
    return VM_NEXT()
}
// ---- code whose failure is a value: rt_run, and the pieces of rt_par ------------------------------------------------------------------
// The row of the call runs again each time the code under it has returned or failed, and finds its entry in s.runs:
// 0 calls below, 1 address of the record, 2 row, 3 VM_R_*, 4 own and 5 home from before, 6 .. 8 slots, part and top before,
// 9 regions and 10 locks noted before, 11 open loops, 12 the next piece ends here, 13 start of the lowest piece that failed, -1 = none, 14 open scopes
fn VM_RUN() -> int { return 17 }
fn VM_R_RUNS() -> int { return 0 }
fn VM_R_FAILED() -> int { return 1 }
fn VM_R_NEW() -> int { return 2 }       // its code is not entered yet, the row may run again first

fn vm_task(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int, a: int) -> int {
    let many = (c.d[s.pc + 5] >> 8) != VM_X_RUN()
    let at = s.runs.n - VM_RUN()
    mut back = false
    if at >= 0 { back = s.runs.d[at] == s.calls.n && s.runs.d[at + 2] == s.pc }
    if !back {
        if many && s.c <= 0 { return VM_NEXT() }
        mut task = a
        if many { task = vm_heap(mem, 1008, 16, true, VM_K_HEAP(), 1008) }
        if task == 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
        if (task & 15) != 0 { return vm_wrong(s, m, v, "the address of the task is not a multiple of 16") }
        if !many && vm_writable(s, mem, m, v, task, 1008) < 0 { return VM_WRONG() }
        vm_run_begin(s, mem, task, s.c, 0 - 1)
        return vm_task_enter(s, mem, r, c, m, v, a)
    }
    if s.runs.d[at + 3] == VM_R_NEW() { return vm_task_enter(s, mem, r, c, m, v, a) }
    let how = vm_task_end(s, mem, r, c, m, v, at)
    if how != VM_NEXT() { return how }
    if many && s.runs.d[at + 12] <= 0 && s.runs.d[at + 13] >= 0 && (c.d[s.pc + 5] >> 8) == VM_X_PARS() {
        let done = vm_stands_end(s, mem, r, c, m, v)
        if done != VM_NEXT() { return done }
    }
    let failed = s.runs.d[at + 3] == VM_R_FAILED()
    let next = s.runs.d[at + 12]
    let bad = s.runs.d[at + 13]
    let record = s.runs.d[at + 1]
    s.own = s.runs.d[at + 4]
    s.home = s.runs.d[at + 5]
    s.runs.n = at
    if many && next > 0 {
        vm_run_begin(s, mem, record, next, bad)
        return vm_task_enter(s, mem, r, c, m, v, a)
    }
    if many { if bad >= 0 { return vm_trap_pass(s, mem, m, v, record + 80) } ; return VM_NEXT() }
    vm_write(mem, vm_find(mem, record, 1008, true) + 48, 4, 2 + b2i(failed))
    if m.ins.ty[v] != T_NONE() { r[d] = b2i(failed) }
    return VM_NEXT()
}
// A round has failed: the regions of the pieces end, nobody will join them. The row runs again after each resource that is closed
fn vm_stands_end(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    let list = c.d[s.pc + 4]
    let row = r[s.fp + c.pool.d[list + 5]]
    for i in irange(0, r[s.fp + c.pool.d[list + 6]]) {
        let q = vm_find(mem, row + 48 * i, 48, true)
        if q < 0 { return vm_wrong(s, m, v, "the row of regions is shorter than its count") }
        if vm_field(mem, q, 32) != 0 {
            let how = vm_region_closing(s, mem, r, c, m, v, q)
            if how != VM_NEXT() { return how }
            vm_region_free(mem, q)
        }
    }
    return VM_NEXT()
}
// The code of the newest entry of s.runs begins; a = first argument of the row
fn vm_task_enter(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, a: int) -> int {
    let at = s.runs.n - VM_RUN()
    let how = if (c.d[s.pc + 5] >> 8) != VM_X_RUN() { vm_task_piece(s, mem, r, c, m, v, a) } else { vm_task_go(s, mem, r, c, m, v, s.b) }
    if how == VM_GO() { s.runs.d[at + 3] = VM_R_RUNS() }
    else if how != VM_AGAIN() { s.runs.n = at }
    return how
}
// The function at p gets the environment
fn vm_task_go(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, p: int) -> int {
    let at = s.runs.n - VM_RUN()
    if !vm_task_code(m, p, 1) { return vm_wrong(s, m, v, "the address is not a function with one i64 and no result") }
    s.b = s.c
    let how = vm_enter(s, mem, r, c, m, v, (p - VM_CODE_AT()) >> 4, s.pc)
    if how != VM_GO() { return how }
    vm_write(mem, vm_find(mem, s.runs.d[at + 1], 1008, true) + 48, 4, 1)
    s.home = s.runs.d[at + 1]
    s.own = 0
    return how
}
// The last piece of the rounds that are left. Pieces come in falling order here and have different sizes: whoever relies on more than
// the runtime promises finds out
fn vm_task_piece(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, p: int) -> int {
    let at = s.runs.n - VM_RUN()
    if !vm_task_code(m, p, 3) { return vm_wrong(s, m, v, "the address is not a function with three i64 and no result") }
    let grain = max2(r[s.fp + c.pool.d[c.d[s.pc + 4] + 3]] & ((1 << 62) - 1), 1)
    let to = s.runs.d[at + 12]
    let units = (to - 1) / grain + 1
    let from = max2(units - 1 - units % 3, 0) * grain
    let env = s.b
    let how = vm_enter(s, mem, r, c, m, v, (p - VM_CODE_AT()) >> 4, s.pc)
    if how != VM_GO() { return how }
    r[s.fp + 1] = env
    r[s.fp + 2] = from
    r[s.fp + 3] = to
    s.runs.d[at + 12] = from
    s.own = 0
    return how
}
fn vm_task_code(m: Ir, p: int, n: int) -> bool {
    let f = (p - VM_CODE_AT()) >> 4
    if ((p - VM_CODE_AT()) & 15) != 0 || f < 0 || f >= m.fun.n { return false }
    if m.fun.nparams[f] != n || m.fun.nrets[f] != 0 { return false }
    for i in irange(0, n) { if m.pool.d[m.fun.params[f] + i] != T_I64() { return false } }
    return true
}
// left = rounds that a loop still has to do, bad = start of its lowest piece that has failed
fn vm_run_begin(mut s: VmRun, mem: VmMem, record: int, left: int, bad: int) {
    ints_push(s.runs, s.calls.n)
    ints_push(s.runs, record)
    ints_push(s.runs, s.pc)
    ints_push(s.runs, VM_R_NEW())
    ints_push(s.runs, s.own)
    ints_push(s.runs, s.home)
    ints_push(s.runs, mem.slots)
    ints_push(s.runs, mem.part)
    ints_push(s.runs, mem.top)
    ints_push(s.runs, s.regs.n)
    ints_push(s.runs, s.held.n)
    ints_push(s.runs, s.turns.open.n)
    ints_push(s.runs, left)
    ints_push(s.runs, bad)
    ints_push(s.runs, s.crew.open.n)
    ints_push(s.runs, s.crew.fib.slots.n)
    ints_push(s.runs, s.crew.io.bounds.n)
}
// An operand of the failed check: its value is known, a float is told by its bits (as f64)
struct TrapSide { known: bool, float: bool, value: int }
struct VmFailure { left: TrapSide, right: TrapSide }
fn vm_unknown_side() -> TrapSide { return TrapSide { known: false, float: false, value: 0 } }
fn vm_failure() -> VmFailure { return VmFailure { left: vm_unknown_side(), right: vm_unknown_side() } }
fn vm_copy_sides(pair: VmFailure, mut l: TrapSide, mut r: TrapSide) {
    l.known = pair.left.known ; l.float = pair.left.float ; l.value = pair.left.value
    r.known = pair.right.known ; r.float = pair.right.float ; r.value = pair.right.value
}

// The operands of check v, or of the comparison it looks at
fn trap_sides(vm: Vm, m: Ir, v: int, mut l: TrapSide, mut r: TrapSide) {
    let pair = vm.s.crew.failure
    if pair.left.known || pair.right.known {
        vm_copy_sides(pair, l, r)
        return
    }
    if v < 0 { return }
    let op = m.ins.op[v]
    if op == O_CHKIDX() || (op >= O_SADDT() && op <= O_UMULT()) {
        trap_side(vm, m, m.ins.a[v], l)
        trap_side(vm, m, m.ins.b[v], r)
        // x * 2 as x + x, see sl_checked
        if (op == O_SADDT() || op == O_UADDT()) && m.ins.a[v] == m.ins.b[v] && m.ins.x[v] < m.sites.kind.n { if m.sites.kind.d[m.ins.x[v]] == 4 { r.value = 2 } }
    }
    if op == O_CHK() {
        mut c = m.ins.a[v]
        while m.ins.op[c] == O_TRUNC() || m.ins.op[c] == O_ZEXT() || m.ins.op[c] == O_ZEXT8() { c = m.ins.a[c] }
        if m.ins.op[c] == O_ICMP() || m.ins.op[c] == O_FCMP() {
            trap_side(vm, m, m.ins.a[c], l)
            trap_side(vm, m, m.ins.b[c], r)
            let how = site_bound(m, c, m.ins.x[v])
            r.value += (how >> 1) - 1
            if (how & 1) == 1 {
                let bound = r.value
                r.value = l.value
                l.value = bound
            }
        }
    }
}

fn trap_side(vm: Vm, m: Ir, v: int, mut s: TrapSide) {
    let ty = m.ins.ty[v]
    if ty == T_V() || ty == T_NONE() { return }
    let x = vm.r[vm.s.fp + vm.c.place.d[v]]
    s.known = true
    s.float = ty == T_F32() || ty == T_F64()
    s.value = x
    if ty == T_F32() {
        mut f = i64_buf(8)
        f[0] = 48
        f[1] = x
        s.value = host_float(f)
    }
}

// Capture the values before the child frame goes away. The two low bits
// of the failure record say which operands it contains.
fn vm_failure_save(mut mem: VmMem, q: int, pair: VmFailure) {
    let a = pair.left
    let b = pair.right
    vm_write(mem, q + 4, 4, b2i(a.known) + 2 * b2i(b.known) + 4 * b2i(a.float) + 8 * b2i(b.float))
    vm_write(mem, q + 16, 8, a.value)
    vm_write(mem, q + 24, 8, b.value)
}
fn vm_failure_get(mem: VmMem, q: int) -> VmFailure {
    let k = vm_read(mem, q + 4, 4)
    return VmFailure { left: TrapSide { known: (k & 1) != 0, float: (k & 4) != 0, value: if (k & 1) != 0 { vm_read(mem, q + 16, 8) } else { 0 } },
                       right: TrapSide { known: (k & 2) != 0, float: (k & 8) != 0, value: if (k & 2) != 0 { vm_read(mem, q + 24, 8) } else { 0 } } }
}

// A check has failed under the innermost entry: its record is written, the calls above are gone, their slots stay until the resources
// in them are closed. What fails while they are closed ends only that
fn vm_catch(mut s: VmRun, mut mem: VmMem, m: Ir, pair: VmFailure) {
    let at = s.runs.n - VM_RUN()
    vm_region_order(s.regs, mem, s.runs.d[at + 9])
    let base = s.runs.d[at]
    let q = vm_find(mem, s.runs.d[at + 1] + 80, 848, true)
    if s.runs.d[at + 3] == VM_R_RUNS() && q >= 0 {
        vm_write(mem, q, 4, if s.kind != 0 { s.kind } else if s.site < m.sites.kind.n { m.sites.kind.d[s.site] } else { 16 })
        vm_failure_save(mem, q, pair)
        vm_write(mem, q + 8, 8, if s.kind != 0 { 0 } else { s.site + 1 })
        let n = if s.kind == 16 { min2(s.msg.n, VM_PANIC_MAX()) } else { 0 }
        vm_write(mem, q + 304, 4, n)
        for i in irange(0, n) { vm_write(mem, q + 308 + i, 1, s.msg.d[i]) }
        if s.runs.d[at + 1] != s.home { s.runs.d[at + 13] = s.runs.d[at + 12] }
        s.runs.d[at + 3] = VM_R_FAILED()
        vm_crew_cut(s, s.runs.d[at + 14])
        s.crew.io.bounds.n = s.runs.d[at + 16]
        while s.held.n > s.runs.d[at + 10] {
            let p = vm_find(mem, ints_pop(s.held), 80, true)
            if p >= 0 { vm_write(mem, p, 4, 0) ; vm_write(mem, p + 4, 4, 1) }
        }
    }
    s.pc = s.calls.d[base]
    s.fp = s.calls.d[base + 1]
    s.fun = s.calls.d[base + 2]
    s.calls.n = base
    if s.strict {
        s.past.n = base / 2
        s.call = s.past.d[s.past.n]
        s.no_read = s.past.d[s.past.n + 1]
        s.no_write = s.past.d[s.past.n + 2]
        s.total = s.past.d[s.past.n + 3]
    }
    s.turns.open.n = s.runs.d[at + 11]
    s.crew.failure = vm_failure()
    s.crew.kernel = 0 - 1
    s.sticky = 2
    s.kind = 0
    s.site = 0 - 1
    s.msg.n = 0
}
// Everything that code left behind goes: nothing when it returned
fn vm_task_end(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, at: int) -> int {
    if s.runs.d[at + 3] != VM_R_FAILED() {
        s.regs.n = s.runs.d[at + 9]
        if s.held.n > s.runs.d[at + 10] { return vm_wrong(s, m, v, "a task has ended and still holds a lock") }
        return VM_NEXT()
    }
    while s.regs.n > s.runs.d[at + 9] {
        let q = vm_find(mem, s.regs.d[s.regs.n - 1], 48, true)
        if q >= 0 {
            let how = vm_region_closing(s, mem, r, c, m, v, q)
            if how != VM_NEXT() { return how }
            vm_region_free(mem, q)
        }
        s.regs.n -= 1
    }
    vm_slots_end(s, mem, s.runs.d[at + 15], s.runs.d[at + 6], s.runs.d[at + 7], s.runs.d[at + 8])
    return VM_NEXT()
}
// ---- tasks of rt_spawn ----------------------------------------------------------------------------------------------------------------------------------
// A task can yield at a wait or a blocking host operation. The heap,
// output, decoded code and step budget are shared. Each suspended task
// keeps its registers, checks, rights and stack allocations. Parents are
// resumed in LIFO order, suspended tasks by their task record.
struct VmFibers {
    active: int, parents: Ints, saved: Ints, slots: Ints, inherited: Ints,
    cursor: int, waits: Ints, nap: i64_buf, elapsed: int
}
fn vm_fibers_new() -> VmFibers {
    return VmFibers { active: 0, parents: ints_new(64), saved: ints_new(64), slots: ints_new(16), inherited: ints_new(16),
                       cursor: 0, waits: ints_new(16), nap: i64_buf(1), elapsed: 0 }
}

fn vm_push_words(mut into: Ints, words: i64_buf, n: int) {
    ints_room(into, n + 1)
    buf_copy(into.d, into.n, words, 0, n)
    into.n += n
    ints_push(into, n)
}
fn vm_pop_words(mut src: Ints, mut words: i64_buf) {
    let n = ints_pop(src)
    src.n -= n
    buf_copy(words, 0, src.d, src.n, n)
}
fn vm_pop_list(mut src: Ints, mut out: Ints) {
    out.n = 0
    ints_room(out, src.d[src.n - 1])
    out.n = src.d[src.n - 1]
    vm_pop_words(src, out.d)
}
fn vm_pack(s: VmRun, r: i64_buf, c: VmCode, mut t: Ints) {
    let at = t.n
    let n = s.fp + c.fun.d[s.fun * 8 + VF_WORDS()]
    vm_push_words(t, r, n)
    vm_push_words(t, s.ret, len(s.ret))
    if s.blank.on {
        vm_push_words(t, s.blank.r, n)
        vm_push_words(t, s.blank.from, n)
        vm_push_words(t, s.blank.ret, len(s.blank.ret))
    }
    ints_push(t, s.blank.full)
    ints_push(t, s.blank.last)
    ints_push(t, s.pc)
    ints_push(t, s.fp)
    ints_push(t, s.fun)
    ints_push(t, s.own)
    ints_push(t, s.home)
    ints_push(t, s.sticky)
    ints_push(t, s.call)
    ints_push(t, s.no_read)
    ints_push(t, s.no_write)
    ints_push(t, s.total)
    ints_push(t, s.site)
    ints_push(t, s.kind)
    vm_push_words(t, s.calls.d, s.calls.n)
    vm_push_words(t, s.past.d, s.past.n)
    vm_push_words(t, s.turns.open.d, s.turns.open.n)
    vm_push_words(t, s.runs.d, s.runs.n)
    vm_push_words(t, s.regs.d, s.regs.n)
    vm_push_words(t, s.held.d, s.held.n)
    vm_push_words(t, s.crew.open.d, s.crew.open.n)
    vm_push_words(t, s.crew.io.bounds.d, s.crew.io.bounds.n)
    vm_push_words(t, s.crew.fib.slots.d, s.crew.fib.slots.n)
    ints_push(t, s.crew.fib.active)
    ints_push(t, t.n - at + 1)
}
fn vm_unpack(mut s: VmRun, mut r: i64_buf, mut t: Ints) {
    t.n -= 1
    s.crew.fib.active = ints_pop(t)
    vm_pop_list(t, s.crew.fib.slots)
    vm_pop_list(t, s.crew.io.bounds)
    vm_pop_list(t, s.crew.open)
    vm_pop_list(t, s.held)
    vm_pop_list(t, s.regs)
    vm_pop_list(t, s.runs)
    vm_pop_list(t, s.turns.open)
    vm_pop_list(t, s.past)
    vm_pop_list(t, s.calls)
    s.kind = ints_pop(t)
    s.site = ints_pop(t)
    s.total = ints_pop(t)
    s.no_write = ints_pop(t)
    s.no_read = ints_pop(t)
    s.call = ints_pop(t)
    s.sticky = ints_pop(t)
    s.home = ints_pop(t)
    s.own = ints_pop(t)
    s.fun = ints_pop(t)
    s.fp = ints_pop(t)
    s.pc = ints_pop(t)
    s.blank.last = ints_pop(t)
    s.blank.full = ints_pop(t)
    if s.blank.on {
        vm_pop_words(t, s.blank.ret)
        vm_pop_words(t, s.blank.from)
        vm_pop_words(t, s.blank.r)
    }
    vm_pop_words(t, s.ret)
    vm_pop_words(t, r)
    s.cost += 1
}

// Unpack only pops words. Keep the cursor separate from the state it restores.
fn vm_unpack_parent(mut s: VmRun, mut r: i64_buf) {
    mut cursor = Ints { d: s.crew.fib.parents.d, n: s.crew.fib.parents.n }
    vm_unpack(s, r, cursor)
    s.crew.fib.parents.n = cursor.n
}

fn vm_resume(mut s: VmRun, mut r: i64_buf, p: int) -> bool {
    let end = s.crew.fib.saved.n
    mut at = end
    while at > 0 {
        if s.crew.fib.saved.d[at - 2] == p {
            mut cursor = Ints { d: s.crew.fib.saved.d, n: at }
            vm_unpack(s, r, cursor)
            let to = cursor.n
            if at < end { buf_copy(s.crew.fib.saved.d, to, s.crew.fib.saved.d, at, end - at) }
            s.crew.fib.saved.n = to + end - at
            return true
        }
        at -= s.crew.fib.saved.d[at - 1]
    }
    return false
}

// The normal stack uses an arena and odd object ids. Frames of a child
// can outlive the blocking call. Their slots are individual VM objects
// and are released on exactly the same return and unwind paths.
fn vm_child_slot(mut s: VmRun, mut mem: VmMem, v: int, bytes: int, align: int) -> int {
    let raw = vm_piece(mem, bytes, VM_K_SLOT())
    if raw == 0 { return 0 }
    let word = vm_find(mem, raw, bytes, true) >> 3
    let p = vm_object(mem, raw >> 30, word, bytes, align, true)
    mem.kind[(p >> 30) * 4 + 1] = v
    ints_push(s.crew.fib.slots, p)
    return p
}
fn vm_slots_end(mut s: VmRun, mut mem: VmMem, until: int, slots: int, part: int, top: int) {
    if s.crew.fib.active != 0 {
        while s.crew.fib.slots.n > until {
            let p = ints_pop(s.crew.fib.slots)
            let k = (p >> 30) * 4
            mem.kind[k + 1] = mem.obj[k + 1] - p
            vm_piece_free(mem, p, VM_K_LEFT())
        }
        return
    }
    while mem.slots > slots { vm_close(mem, mem.slots, VM_K_LEFT()) ; mem.slots -= 2 }
    mem.part = part
    mem.top = top
}

// Snapshot the bounds at spawn, not at join. A caller may leave a frame
// before its child runs. The strings in the records are static constants.
fn vm_inherit(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, p: int) -> int {
    if s.crew.io.bounds.n == 0 { return VM_NEXT() }
    ints_push(s.crew.fib.inherited, p)
    ints_push(s.crew.fib.inherited, s.crew.io.bounds.n)
    for i in irange(0, s.crew.io.bounds.n) {
        let from = s.crew.io.bounds.d[i] + 8
        let at = vm_readable(s, mem, m, v, from, 8)
        if at < 0 { return VM_WRONG() }
        let len0 = vm_read(mem, at, 8)
        if len0 < 0 || len0 > 1048576 { return vm_wrong(s, m, v, "invalid number of rights") }
        let n = 16 + 16 * len0
        let to = vm_heap(mem, n, 16, true, VM_K_HEAP(), n)
        if to == 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
        if vm_mcopy(s, mem, m, v, to + 8, from, n - 8) != VM_NEXT() { return VM_WRONG() }
        ints_push(s.crew.fib.inherited, to)
    }
    return VM_NEXT()
}
fn vm_child_bounds(mut s: VmRun, p: int) {
    s.crew.io.bounds.n = 0
    mut i = 0
    while i < s.crew.fib.inherited.n {
        let n = s.crew.fib.inherited.d[i + 1]
        if s.crew.fib.inherited.d[i] == p {
            for k in irange(0, n) { ints_push(s.crew.io.bounds, s.crew.fib.inherited.d[i + 2 + k]) }
            let left = s.crew.fib.inherited.n - i - 2 - n
            buf_copy(s.crew.fib.inherited.d, i, s.crew.fib.inherited.d, i + 2 + n, left)
            s.crew.fib.inherited.n = i + left
            return
        }
        i += n + 2
    }
}

fn vm_park(mut s: VmRun, mem: VmMem, mut r: i64_buf, c: VmCode) -> int {
    let p = s.crew.fib.active
    vm_pack(s, r, c, s.crew.fib.saved)
    vm_crew_state(s, mem, p, VM_T_WAITS())
    vm_unpack_parent(s, r)
    return VM_GO()
}

fn vm_fiber_end(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    if s.runs.d[3] == VM_R_NEW() { return vm_crew_enter(s, mem, r, c, m, v) }
    let how = vm_task_end(s, mem, r, c, m, v, 0)
    if how != VM_NEXT() { return how }
    let failed = s.runs.d[3] == VM_R_FAILED()
    let p = s.crew.fib.active
    let q = vm_find(mem, p, 1008, true)
    if q < 0 { return vm_wrong(s, m, v, "the record of a running task is gone") }
    vm_write(mem, q + 48, 4, 2 + b2i(failed))
    vm_crew_state(s, mem, p, if failed { VM_T_FAILED() } else { VM_T_DONE() })
    let i = vm_crew_find(s, p)
    if i >= 0 && !failed && (s.crew.task.d[i + 3] & 1) != 0 {
        let done = vm_crew_drop(s, mem, r, c, m, v, p)
        if done != VM_NEXT() { return done }
    }
    vm_unpack_parent(s, r)
    return VM_GO()
}

fn VM_T_MADE() -> int { return 0 }
fn VM_T_WAITS() -> int { return 1 }     // in the queue
fn VM_T_RUNS() -> int { return 2 }
fn VM_T_DONE() -> int { return 3 }
fn VM_T_FAILED() -> int { return 4 }    // nobody has asked for it yet
fn VM_T_JOINED() -> int { return 5 }

fn vm_crew_find(s: VmRun, p: int) -> int {
    mut i = 0
    while i < s.crew.task.n {
        if s.crew.task.d[i] == p { return i }
        i += VM_TASK_FIELDS()
    }
    return 0 - 1
}
fn vm_scope_limit(s: VmRun) -> int {
    if s.crew.open.n != 0 { return s.crew.open.d[s.crew.open.n - 2] }
    if s.crew.fib.active != 0 {
        let i = vm_crew_find(s, s.crew.fib.active)
        if i >= 0 { return s.crew.task.d[i + 5] }
    }
    return vm_lsr(0 - 1, 1)
}
fn vm_scope_begin(mut s: VmRun, id: int, deadline: int) {
    let limit = min2(deadline, vm_scope_limit(s))
    ints_push(s.crew.open, limit)
    ints_push(s.crew.open, id)
}
fn vm_task_cancelled(s: VmRun) -> bool {
    if s.crew.fib.active == 0 { return false }
    let i = vm_crew_find(s, s.crew.fib.active)
    return i >= 0 && (s.crew.task.d[i + 3] & 2) != 0
}
// Parents are inserted first and removal preserves this order.
fn vm_cancel_tree(mut s: VmRun, row: int) {
    s.crew.task.d[row + 3] = bor(s.crew.task.d[row + 3], 2)
    mut i = row + VM_TASK_FIELDS()
    while i < s.crew.task.n {
        let parent = vm_crew_find(s, s.crew.task.d[i + 4])
        if parent >= 0 && (s.crew.task.d[parent + 3] & 2) != 0 {
            s.crew.task.d[i + 3] = bor(s.crew.task.d[i + 3], 2)
        }
        i += VM_TASK_FIELDS()
    }
}
fn vm_crew_state(mut s: VmRun, mem: VmMem, p: int, state: int) {
    let i = vm_crew_find(s, p)
    if i >= 0 { s.crew.task.d[i + 1] = state }
}
fn vm_crew_remove(mut s: VmRun, i: int) {
    let p = s.crew.task.d[i]
    vm_wait_forget(s.crew.fib.waits, p)
    mut j = 0
    while j < s.crew.task.n {
        if s.crew.task.d[j + 4] == p { s.crew.task.d[j + 4] = s.crew.task.d[i + 4] }
        if s.crew.task.d[j + 6] == p { s.crew.task.d[j + 6] = 0 }
        j += VM_TASK_FIELDS()
    }
    for k in irange(i, s.crew.task.n - VM_TASK_FIELDS()) { s.crew.task.d[k] = s.crew.task.d[k + VM_TASK_FIELDS()] }
    s.crew.task.n -= VM_TASK_FIELDS()
}
// The next task in the queue, of one scope or (0) of any, -1 = none
fn vm_crew_next(s: VmRun, only: int) -> int {
    mut n = 0
    while n < s.crew.task.n {
        let i = (s.crew.fib.cursor + n) % s.crew.task.n
        if s.crew.task.d[i + 1] == VM_T_WAITS() && (only == 0 || s.crew.task.d[i + 2] == only) { return i }
        n += VM_TASK_FIELDS()
    }
    return 0 - 1
}
// Code has failed: the scopes it has opened are gone, what waits in them never runs
fn vm_crew_cut(mut s: VmRun, scopes: int) {
    mut i = s.crew.task.n - VM_TASK_FIELDS()
    while i >= 0 {
        mut gone1 = false
        mut k = scopes + 1
        while k < s.crew.open.n {
            if s.crew.open.d[k] == s.crew.task.d[i + 2] { gone1 = true }
            k += 2
        }
        if gone1 { vm_crew_remove(s, i) }
        i -= VM_TASK_FIELDS()
    }
    if s.crew.open.n > scopes { s.crew.open.n = scopes }
}
// A wait survives a task switch. Each row holds the active task (zero
// for the outer program), guest address, expected u32 or -1 after a wake,
// and the absolute expiry in nanoseconds (-1 for an unbounded wait).
fn vm_wait_at(w: Ints, p: int) -> int {
    mut i = w.n - 4
    while i >= 0 {
        if w.d[i] == p { return i }
        i -= 4
    }
    return 0 - 1
}
fn vm_wait_forget(mut w: Ints, p: int) {
    let i = vm_wait_at(w, p)
    if i >= 0 {
        w.n -= 4
        for j in irange(0, 4) { w.d[i + j] = w.d[w.n + j] }
    }
}
fn vm_wait_wake(mut w: Ints, address: int, all: bool) {
    mut i = 0
    while i < w.n {
        if w.d[i + 1] == address && w.d[i + 2] >= 0 {
            w.d[i + 2] = 0 - 1
            if !all { return }
        }
        i += 4
    }
}
fn vm_wait_deadline(now: int, ns: int) -> int {
    let last = vm_lsr(0 - 1, 1)
    if ns < 0 { return 0 - 1 }
    return if last - now < ns { last } else { now + ns }
}
fn vm_task_now(mut s: VmRun, mem: VmMem) -> int {
    if s.crew.io.on { return host_c(s.crew.io.host, "rt_now", 0, 0, 0, 0) }
    return vm_wait_deadline(s.crew.fib.elapsed, mem.clock * 1000)
}
fn vm_wait_ready(s: VmRun, mem: VmMem, row: int, now: int) -> bool {
    let child = s.crew.task.d[row + 6]
    if child != 0 {
        let other = vm_crew_find(s, child)
        if other >= 0 && s.crew.task.d[other + 1] < VM_T_DONE() { return false }
    }
    if (s.crew.task.d[row + 3] & 2) != 0 { return true }
    let i = vm_wait_at(s.crew.fib.waits, s.crew.task.d[row])
    if i < 0 { return true }
    let end = s.crew.fib.waits.d[i + 3]
    if end >= 0 && end <= now { return true }
    let q = vm_find(mem, s.crew.fib.waits.d[i + 1], 4, false)
    return q < 0 || vm_read(mem, q, 4) != s.crew.fib.waits.d[i + 2]
}
fn vm_wait_next(s: VmRun, mem: VmMem, now: int) -> int {
    mut n = 0
    while n < s.crew.task.n {
        let i = (s.crew.fib.cursor + n) % s.crew.task.n
        if s.crew.task.d[i + 1] == VM_T_WAITS() && vm_wait_ready(s, mem, i, now) { return i }
        n += VM_TASK_FIELDS()
    }
    return 0 - 1
}
// No runnable task. Stop at the first deadline, or poll again for an
// external event. A host wait only sees a private word, never a guest
// address. The standalone RIR runner advances its deterministic clock.
fn vm_wait_idle(mut s: VmRun, m: Ir, v: int, now: int, poll: bool) -> int {
    mut left = if poll { 1000000 } else { 0 - 1 }
    mut i = 3
    while i < s.crew.fib.waits.n {
        let end = s.crew.fib.waits.d[i]
        if end >= 0 && (left < 0 || end - now < left) { left = end - now }
        i += 4
    }
    if left < 0 { return vm_wrong(s, m, v, "every task waits for another one, nobody can go on") }
    if left > 0 {
        if s.crew.io.on {
            s.crew.fib.nap[0] = 0
            let code = host_c(s.crew.io.host, "rt_wait", host_addr_i(s.crew.fib.nap), 0, left, 0)
            if code < 0 { return vm_wrong(s, m, v, "no host clock wait is available") }
        } else { s.crew.fib.elapsed = vm_wait_deadline(s.crew.fib.elapsed, left) }
    }
    return VM_GO()
}
fn vm_word_wait(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int, a: int) -> int {
    let q = vm_readable(s, mem, m, v, a, 4)
    if q < 0 { return VM_WRONG() }
    let p = s.crew.fib.active
    let i = vm_wait_at(s.crew.fib.waits, p)
    let now = vm_task_now(s, mem)
    let limit = vm_scope_limit(s)
    let end = if i < 0 { vm_wait_deadline(now, s.c) } else { s.crew.fib.waits.d[i + 3] }
    let until = if limit < vm_lsr(0 - 1, 1) && (end < 0 || end > limit) { limit } else { end }
    mut status = 0
    if vm_read(mem, q, 4) == vm_u32(s.b) {
        if vm_task_cancelled(s) || now >= limit { status = 2 }
        else if i >= 0 && s.crew.fib.waits.d[i + 2] < 0 { status = 0 }
        else if until >= 0 && now >= until { status = 1 }
        else {
            if i < 0 {
                ints_push(s.crew.fib.waits, p)
                ints_push(s.crew.fib.waits, a)
                ints_push(s.crew.fib.waits, vm_u32(s.b))
                ints_push(s.crew.fib.waits, until)
            }
            if p != 0 { return vm_park(s, mem, r, c) }
            let next = vm_wait_next(s, mem, now)
            if next >= 0 { return vm_crew_run(s, mem, r, c, m, v, next) }
            return vm_wait_idle(s, m, v, now, false)
        }
    }
    if i >= 0 { vm_wait_forget(s.crew.fib.waits, p) }
    if m.ins.ty[v] != T_NONE() { r[d] = status }
    return VM_NEXT()
}

// The row of the program runs again when the task has ended or yielded.
fn vm_crew_start(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, i: int) -> int {
    if s.crew.fib.waits.n > 0 || s.crew.task.d[i + 6] != 0 {
        let now = vm_task_now(s, mem)
        if !vm_wait_ready(s, mem, i, now) {
            if s.crew.fib.active != 0 {
                let parent = vm_crew_find(s, s.crew.fib.active)
                if parent >= 0 { s.crew.task.d[parent + 6] = s.crew.task.d[i] }
                return vm_park(s, mem, r, c)
            }
            let awake = vm_wait_next(s, mem, now)
            if awake >= 0 { return vm_crew_run(s, mem, r, c, m, v, awake) }
            return vm_wait_idle(s, m, v, now, (c.d[s.pc + 5] >> 8) == VM_X_SYSTEM())
        }
    }
    return vm_crew_run(s, mem, r, c, m, v, i)
}
fn vm_crew_run(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, i: int) -> int {
    let p = s.crew.task.d[i]
    vm_pack(s, r, c, s.crew.fib.parents)
    s.crew.fib.cursor = i + VM_TASK_FIELDS()
    s.crew.task.d[i + 1] = VM_T_RUNS()
    s.crew.task.d[i + 6] = 0
    if vm_resume(s, r, p) { return VM_GO() }
    s.crew.fib.active = p
    s.crew.fib.slots.n = 0
    s.calls.n = 0
    s.past.n = 0
    s.turns.open.n = 0
    s.regs.n = 0
    s.held.n = 0
    s.runs.n = 0
    s.crew.open.n = 0
    vm_child_bounds(s, p)
    s.home = 0
    s.own = 0
    s.fp = 0
    s.site = 0 - 1
    s.kind = 0
    s.no_read = 0
    s.no_write = 0
    s.total = 0
    s.call = 0
    vm_run_begin(s, mem, p, 0, 0 - 1)
    return vm_crew_enter(s, mem, r, c, m, v)
}
fn vm_crew_enter(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int) -> int {
    let at = s.runs.n - VM_RUN()
    let p = s.runs.d[at + 1]
    let q = vm_find(mem, p, 1008, true)
    let code = vm_field(mem, q, 56)
    if !vm_task_code(m, code, 1) { return vm_wrong(s, m, v, "the address in the record of the task is not a function with one i64 and no result") }
    s.b = vm_field(mem, q, 64)
    let how = vm_enter(s, mem, r, c, m, v, (code - VM_CODE_AT()) >> 4, s.pc)
    if how == VM_GO() {
        s.runs.d[at + 3] = VM_R_RUNS()
        vm_write(mem, q + 48, 4, 1)
        s.home = p
        s.own = 0
    } else if how != VM_AGAIN() { s.runs.n = at }
    return how
}
// Nobody holds the task at p any more
fn vm_crew_drop(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, p: int) -> int {
    let i = vm_crew_find(s, p)
    if i < 0 { return VM_NEXT() }
    let state = s.crew.task.d[i + 1]
    if state != VM_T_DONE() && state != VM_T_JOINED() { s.crew.task.d[i + 3] = bor(s.crew.task.d[i + 3], 1) ; return VM_NEXT() }
    let q = vm_find(mem, p, 1008, true)
    let how = vm_region_closing(s, mem, r, c, m, v, q)
    if how != VM_NEXT() { return how }
    vm_region_free(mem, q)
    vm_crew_remove(s, vm_crew_find(s, p))
    return VM_NEXT()
}
// The routines for tasks.
fn vm_crew(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int, a: int) -> int {
    let id = c.d[s.pc + 5] >> 8
    s.ret[0] = 0
    if id == VM_X_NEW() {
        let p = vm_heap(mem, 1008, 16, true, VM_K_HEAP(), 1008)
        if p == 0 { return vm_wrong(s, m, v, "the simulated memory is full") }
        let q = vm_find(mem, p, 1008, true)
        for k in irange(0, 10) { vm_set_field(mem, q, 8 * k, 0) }
        let end = vm_scope_limit(s)
        let flags = if vm_task_cancelled(s) { 2 } else { 0 }
        ints_push(s.crew.task, p)
        ints_push(s.crew.task, VM_T_MADE())
        ints_push(s.crew.task, if s.crew.open.n > 0 { s.crew.open.d[s.crew.open.n - 1] } else { 0 })
        ints_push(s.crew.task, flags)
        ints_push(s.crew.task, s.crew.fib.active)
        ints_push(s.crew.task, end)
        ints_push(s.crew.task, 0)
        r[d] = p
        return VM_NEXT()
    }
    if id == VM_X_NOW() {
        r[d] = vm_task_now(s, mem)
        return VM_NEXT()
    }
    if id == VM_X_ASKED() {
        r[d] = b2i(vm_task_cancelled(s) || vm_task_now(s, mem) >= vm_scope_limit(s))
        return VM_NEXT()
    }
    if id == VM_X_OPEN() { vm_scope_begin(s, a, s.b) ; return VM_NEXT() }
    if id == VM_X_DONE() {
        if s.crew.open.n == 0 { return vm_wrong(s, m, v, "a scope ends that was not begun") }
        if s.crew.open.d[s.crew.open.n - 1] != a { return vm_wrong(s, m, v, "a scope ends that is not the innermost one") }
        let next = vm_crew_next(s, a)
        if next >= 0 { return vm_crew_start(s, mem, r, c, m, v, next) }
        s.crew.open.n -= 2
        mut i = 0
        while i < s.crew.task.n {
            if s.crew.task.d[i + 2] == a {
                s.crew.task.d[i + 2] = 0
                if s.crew.task.d[i + 1] == VM_T_FAILED() { s.crew.task.d[i + 1] = VM_T_JOINED() ; return vm_trap_pass(s, mem, m, v, s.crew.task.d[i] + 80) }
            }
            i += VM_TASK_FIELDS()
        }
        return VM_NEXT()
    }
    let row = vm_crew_find(s, a)
    if id == VM_X_DROP() { return vm_crew_drop(s, mem, r, c, m, v, a) }
    if row < 0 { return vm_wrong(s, m, v, "the address is not the record of a task") }
    let state = s.crew.task.d[row + 1]
    if id == VM_X_SPAWN() {
        s.crew.task.d[row + 1] = VM_T_WAITS()
        return vm_inherit(s, mem, m, v, a)
    }
    if id == VM_X_CANCEL() { vm_cancel_tree(s, row) ; return VM_NEXT() }
    if id == VM_X_OVER() && state == VM_T_WAITS() && !vm_wait_ready(s, mem, row, vm_task_now(s, mem)) {
        r[d] = 0
        return VM_NEXT()
    }
    if state == VM_T_WAITS() { return vm_crew_start(s, mem, r, c, m, v, row) }
    if id == VM_X_OVER() { r[d] = b2i(state >= VM_T_DONE()) ; return VM_NEXT() }
    if state == VM_T_RUNS() { return vm_wrong(s, m, v, "a task waits for one that waits for it") }
    r[d] = b2i(vm_read(mem, vm_find(mem, a, 1008, true) + 48, 4) == 3)
    s.crew.task.d[row + 1] = VM_T_JOINED()
    return VM_NEXT()
}

// Region p, record at q, may get memory or a resource now: a failure has to give it back. The regions of shared values belong to no task
fn vm_region_note(mut s: VmRun, mem: VmMem, q: int, p: int) {
    if vm_field(mem, q, 16) != 0 || vm_field(mem, q, 24) != 0 || (vm_field(mem, q, 32) & 1) != 0 { return }
    if s.regs.n > 0 { if s.regs.d[s.regs.n - 1] == p { return } }
    ints_push(s.regs, p)
}
// The last element is next to close. In a slot, lower addresses close
// first. Only reorder the failed task's part of the list.
fn vm_region_order(mut regs: Ints, mem: VmMem, start: int) {
    for i in irange(start + 1, regs.n) {
        let p = regs.d[i]
        let t = (p >> 30) * 4
        let rank = if mem.kind[t] == VM_K_SLOT() { mem.kind[t + 3] } else { 0 }
        mut j = i
        while j > start {
            let prev = regs.d[j - 1]
            let k = (prev >> 30) * 4
            if mem.kind[k] != VM_K_SLOT() || mem.kind[k + 3] < rank { break }
            if mem.kind[k + 3] == rank && prev >= p { break }
            regs.d[j] = prev
            j -= 1
        }
        regs.d[j] = p
    }
}
fn vm_held_drop(mut s: VmRun, p: int) { vm_forget(s.held, 0, p) }
fn vm_forget(mut list: Ints, start: int, p: int) {
    mut i = list.n - 1
    while i >= start {
        if list.d[i] == p {
            for k in irange(i, list.n - 1) { list.d[k] = list.d[k + 1] }
            list.n -= 1
            return
        }
        i -= 1
    }
}

// The failure in the record at p happens again, to this task
fn vm_trap_pass(mut s: VmRun, mut mem: VmMem, m: Ir, v: int, p: int) -> int {
    // Not every field of a record is written
    let q = vm_find(mem, p, 848, false)
    if q < 0 { return vm_wrong(s, m, v, "the address is not the record of a failure") }
    let site = vm_read(mem, q + 8, 8)
    if site < 0 { return vm_wrong(s, m, v, "the record of the failure is damaged") }
    let n = max2(min2(vm_read(mem, q + 304, 4), VM_PANIC_MAX()), 0)
    s.msg.n = 0
    for i in irange(0, n) { put(s.msg, vm_read(mem, q + 308 + i, 1)) }
    s.site = site - 1
    s.crew.failure = vm_failure_get(mem, q)
    s.kind = if site > 0 { 0 } else { vm_read(mem, q, 4) }
    return VM_TRAPPED()
}
// The report of the failure at p, s.c bytes at s.b at most: its first line without the values, and the place
fn vm_trap_text(mut s: VmRun, mut mem: VmMem, mut r: i64_buf, c: VmCode, m: Ir, v: int, d: int, p: int) -> int {
    // Not every field of a record is written
    let q = vm_find(mem, p, 848, false)
    if q < 0 { return vm_wrong(s, m, v, "the address is not the record of a failure") }
    let site = vm_read(mem, q + 8, 8)
    if site < 0 || s.c < 0 { return vm_wrong(s, m, v, "the record of the failure is damaged") }
    // A program that was read from its text comes without the table of places
    let known = site > 0 && site <= m.sites.kind.n
    let n = max2(min2(vm_read(mem, q + 304, 4), VM_PANIC_MAX()), 0)
    s.msg.n = 0
    let part = c.d[s.pc + 5] >> 8
    if part == VM_X_TEXT() { put_str(s.msg, "error: ") }
    for i in irange(0, n) { put(s.msg, vm_read(mem, q + 308 + i, 1)) }
    let text = if known { m.sites.text.d[site - 1] } else { 0 }
    let kind = vm_read(mem, q, 4)
    // The text of a panic stands for the sentence of its kind, that of an assertion or a contract behind it
    let own = part != VM_X_SAID() || kind == 16
    if n == 0 && (text == 0 || !own) {
        if known && m.sites.shape.d[site - 1] != 0 { put_str(s.msg, "tensor dimensions differ") }
        else { put_str(s.msg, vm_kind_text(kind)) }
    }
    if n == 0 && text != 0 && !own && (kind == 7 || kind == 8) { put_str(s.msg, ": ") }
    if n == 0 && text != 0 && (own || kind == 7 || kind == 8) { put_name(s.msg, m.names, text) }
    if part == VM_X_WHERE() { s.msg.n = 0 }
    if known && part != VM_X_SAID() {
        if part == VM_X_TEXT() { put(s.msg, 10) ; put_str(s.msg, "  --> ") }
        put_name(s.msg, m.names, m.sites.file.d[site - 1])
        put(s.msg, 58)
        put_int(s.msg, m.sites.line.d[site - 1])
        if part == VM_X_TEXT() { put(s.msg, 58) ; put_int(s.msg, m.sites.col.d[site - 1]) }
    }
    if part == VM_X_TEXT() { put(s.msg, 10) }
    let k = min2(s.msg.n, s.c)
    let w = if k > 0 { vm_writable(s, mem, m, v, s.b, k) } else { 0 }
    if w < 0 { return VM_WRONG() }
    for j in irange(0, k) { vm_write(mem, w + j, 1, s.msg.d[j]) }
    if m.ins.ty[v] != T_NONE() { r[d] = s.msg.n }
    s.msg.n = 0
    return VM_NEXT()
}
fn vm_kind_text(k: int) -> str {
    if k == 1 { return "index out of range" }
    if k == 2 { return "addition overflows" }
    if k == 3 { return "subtraction overflows" }
    if k == 4 { return "multiplication overflows" }
    if k == 5 { return "division by zero" }
    if k == 6 { return "a number does not fit the target type" }
    if k == 7 { return "assertion failed" }
    if k == 8 { return "contract not met" }
    if k == 9 { return "code marked as unreachable was reached" }
    if k == 10 { return "slice bound out of range" }
    if k == 11 { return "negation overflows" }
    if k == 12 { return "shift count out of range" }
    if k == 13 { return "out of memory" }
    if k == 14 { return "stack overflow" }
    if k == 15 { return "there is no value" }
    if k == 17 { return "memory fault" }
    return "check failed"
}

fn vm_raise(mut s: VmRun, text: str) -> int {
    s.msg.n = 0
    put_str(s.msg, text)
    return vm_fault(s, 16)
}

fn vm_new(m: Ir) -> Vm {
    mut vm = Vm {
        args: ints_new(16), steps: 1 << 62, strict: false, limit: 1 << 62, tired: false, ret: i64_buf(64), out: bytes_new(4096), msg: bytes_new(256),
        site: 0 - 1, kind: 0, placed: 0, heap: 0, used: 0, soft: ints_new(16), s: vm_run_new(), mem: vm_mem_new(), c: vm_code_new(), r: i64_buf(65536)
    }
    vm_code_reset(vm.c, m, false)
    return vm
}

// The module has changed or is another one
fn vm_renew(mut vm: Vm, m: Ir) {
    vm.placed = 0
    vm_code_reset(vm.c, m, vm.strict)
}

// Functions, data and names were added behind those the module had, nothing else has changed
fn vm_more(mut vm: Vm, m: Ir) {
    // The row behind the last function belonged to the caller of the first one
    let old = vm.c.fun.n - 8
    while vm.c.fun.n < (m.fun.n + 1) * 8 { ints_push(vm.c.fun, 0) }
    for i in irange(0, 8) { vm.c.fun.d[old + i] = 0 }
    while vm.c.place.n < m.ins.n { ints_push(vm.c.place, 0) }
    while vm.c.row.n < m.blk.n { ints_push(vm.c.row, 0) }
    if vm.strict {
        while vm.c.early.n < m.ins.n + 1 { ints_push(vm.c.early, 0 - 1) }
        while vm.c.early_next.n < m.ins.n { ints_push(vm.c.early_next, 0 - 1) }
        vm.c.facts = vm_has_flags(m, bor(MF_RO(), 0 - 65536))
        vm.c.blank = vm_has_flags(m, MF_ANY())
    }
}

// Reports what a machine would not notice as well
fn vm_strict(mut vm: Vm, m: Ir, on: bool) {
    vm.strict = on
    vm.placed = 0
    vm_code_reset(vm.c, m, on)
}

// Puts the data of the module into memory, behind the first vm.placed ones, which lie there. Of these only what may change is written anew
fn vm_data(mut vm: Vm, m: Ir) -> bool {
    let had = vm.placed
    if had == 0 { vm.c.data.n = 0 }
    while vm.c.data.n < m.names.start.n { ints_push(vm.c.data, 0) }
    mut i = had
    while i < m.dat.name.n {
        let size = m.dat.size.d[i]
        let p = vm_heap(vm.mem, size, m.dat.align.d[i], m.dat.mode.d[i] != 0, VM_K_DATA(), i)
        if p == 0 { return false }
        vm.c.data.d[m.dat.name.d[i]] = p
        i += 1
    }
    // Most data of a module that grows are constants: a run costs nothing for them
    if had == 0 { vm.soft.n = 0 }
    let old = vm.soft.n
    for k in irange(0, old) { vm_data_bytes(vm.mem, m, vm.soft.d[k], vm.c.data.d[m.dat.name.d[vm.soft.d[k]]], true) }
    for i2 in irange(had, m.dat.name.n) {
        vm_data_bytes(vm.mem, m, i2, vm.c.data.d[m.dat.name.d[i2]], false)
        if m.dat.mode.d[i2] != 0 { ints_push(vm.soft, i2) }
    }
    for k2 in irange(0, old) { if !vm_data_links(vm, m, vm.soft.d[k2]) { return false } }
    for i3 in irange(had, m.dat.name.n) { if !vm_data_links(vm, m, i3) { return false } }
    vm.placed = m.dat.name.n
    vm.heap = vm.mem.heap
    vm.used = vm.mem.used
    return true
}

// The addresses inside of data i
fn vm_data_links(mut vm: Vm, m: Ir, i: int) -> bool {
    for j in irange(0, m.dat.nrel.d[i]) {
        let at = m.dat.rel.d[i] + 2 * j
        let q = vm_find(vm.mem, vm.c.data.d[m.dat.name.d[i]] + m.pool.d[at], 8, false)
        if q < 0 { return false }
        vm_write(vm.mem, q, 8, vm_symbol(vm.c, m, m.pool.d[at + 1]))
    }
    return true
}

fn vm_data_bytes(mut mem: VmMem, m: Ir, i: int, p: int, again: bool) {
    let size = m.dat.size.d[i]
    let q = p + mem.obj[(p >> 30) * 4 + 3]
    if m.dat.mode.d[i] == 2 {
        if mem.strict { vm_mark(mem, q, size) }
        if again {
            mut z = 0
            while z < size {
                vm_write(mem, q + z, 1, 0)
                z += 1
            }
        }
        return
    }
    let start = m.dat.start.d[i]
    mut j = 0
    while j < size {
        vm_write(mem, q + j, 1, m.bytes.d[start + j])
        j += 1
    }
}

// Runs one function from a fresh state with vm.args as its arguments
fn vm_run(mut vm: Vm, m: Ir, fun: int) -> int {
    vm.placed = 0
    return vm_run_more(vm, m, fun)
}

// The same behind vm_more: the data that lies in memory stays there. The first run of a module is vm_run
fn vm_run_more(mut vm: Vm, m: Ir, fun: int) -> int {
    vm.s.out.n = 0
    vm.s.msg.n = 0
    vm.s.strict = vm.strict
    vm.s.steps = vm.steps
    vm.s.cost = 0
    if vm.placed == 0 {
        vm_mem_reset(vm.mem, vm.strict, vm.c.facts)
        vm.mem.heap = 2
        vm_kind(vm.mem, 2, VM_K_CODE(), 0)
    } else {
        vm.mem.facts = vm.c.facts
        vm_shadows(vm.mem)
        vm_mem_back(vm.mem, vm.heap, vm.used)
    }
    vm.mem.limit = vm.limit
    vm.tired = false
    let how = vm_begin(vm, m, fun)
    vm.site = vm.s.site
    vm.kind = vm.s.kind
    vm.out.n = 0
    put_slice(vm.out, vm.s.out.d, 0, vm.s.out.n)
    vm.msg.n = 0
    put_slice(vm.msg, vm.s.msg.d, 0, vm.s.msg.n)
    if len(vm.ret) < len(vm.s.ret) { vm.ret = i64_buf(len(vm.s.ret)) }
    buf_copy(vm.ret, 0, vm.s.ret, 0, len(vm.s.ret))
    return how
}

fn vm_begin(mut vm: Vm, m: Ir, fun: int) -> int {
    // The same data gets the same addresses in every run, so functions that are decoded stay valid
    if !vm_data(vm, m) {
        put_str(vm.s.msg, "the data does not fit into the simulated memory, or an address in it is outside")
        return 2
    }
    if vm.args.n != vm_arg_words(m, fun) {
        put_str(vm.s.msg, "the number of arguments does not fit the function")
        return 2
    }
    vm_first_call(vm, m, fun)
    if !vm_ready(vm, m, fun) { return 2 }
    let how = vm_enter(vm.s, vm.mem, vm.r, vm.c, m, 0 - 1, fun, 0)
    if how != VM_GO() { return vm_outcome(vm, how) }
    return vm_go(vm, m)
}

// The number in n bytes of memory, 8 at most, after a run. vm_holds tells whether they exist
fn vm_peek(vm: Vm, p: int, n: int) -> int { return vm_read(vm.mem, vm_find(vm.mem, p, n, false), n) }
fn vm_holds(vm: Vm, p: int, n: int) -> bool { return vm_find(vm.mem, p, n, false) >= 0 }

// The instruction where the program stands after a failed check, its operand i (0 or 1), and the instructions of the calls around it:
// number 0 is the innermost; -1 behind the outermost
fn vm_at(vm: Vm) -> int { return vm.c.d[vm.s.pc + 7] }
fn vm_operand(vm: Vm, i: int) -> int { return vm.r[vm.s.fp + vm.c.d[vm.s.pc + 2 + i]] }
fn vm_caller(vm: Vm, i: int) -> int {
    let at = vm.s.calls.n - 8 * (i + 1)
    if at < 0 { return 0 - 1 }
    return vm.s.calls.d[at + 6]
}

fn vm_arg_words(m: Ir, fun: int) -> int {
    mut n = 0
    mut i = 0
    while i < m.fun.nparams[fun] {
        n += vm_places(m.pool.d[m.fun.params[fun] + i])
        i += 1
    }
    return n
}

// The arguments stand in a frame of their own at the start of the registers, as if row 0 had made the call
// Nothing is left of a run that ended in the middle
fn vm_first_call(mut vm: Vm, m: Ir, fun: int) {
    vm.s.calls.n = 0
    vm.s.past.n = 0
    vm.s.turns.open.n = 0
    vm.s.no_read = 0
    vm.s.no_write = 0
    vm.s.total = 0
    vm.s.runs.n = 0
    vm.s.crew.task.n = 0
    vm.s.crew.open.n = 0
    vm.s.crew.fib.active = 0
    vm.s.crew.fib.saved.n = 0
    vm.s.crew.fib.parents.n = 0
    vm.s.crew.fib.inherited.n = 0
    vm.s.crew.fib.slots.n = 0
    vm.s.crew.fib.cursor = 0
    vm.s.crew.fib.waits.n = 0
    vm.s.crew.fib.elapsed = 0
    vm.s.crew.io.bounds.n = 0
    vm.s.crew.io.handles.n = 0
    vm.s.crew.failure = vm_failure()
    vm.s.crew.kernel = 0 - 1
    vm.s.regs.n = 0
    vm.s.held.n = 0
    vm.s.home = 0
    vm.s.own = 0
    vm.s.kind = 0
    vm.s.site = 0 - 1
    vm.s.sticky = 2
    vm.s.blank.on = vm.c.blank
    vm.s.blank.full = 0 - 1
    vm_blank_room(vm.s.blank, len(vm.r))
    vm.s.pc = 0
    vm.s.fp = 0
    vm.s.fun = m.fun.n
    vm.c.fun.d[m.fun.n * 8 + VF_WORDS()] = vm.args.n + 1
    let few = vm.args.n <= VM_FEW()
    vm.c.d[4] = if few { 0 } else { vm.c.pool.n }
    vm.c.d[5] = vm.args.n
    vm.r[0] = 0
    mut i = 0
    while i < vm.args.n {
        vm.r[1 + i] = vm.args.d[i]
        if vm.s.blank.on { vm.s.blank.r[1 + i] = 0 }
        if !few { ints_push(vm.c.pool, 1 + i) }
        i += 1
    }
}

fn vm_ready(mut vm: Vm, m: Ir, f: int) -> bool {
    if vm.c.fun.d[f * 8 + VF_ROW()] != 0 { return true }
    vm_decode(vm.c, m, f)
    if vm.c.bad == 0 { return true }
    vm.s.msg.n = 0
    put_slice(vm.s.msg, vm.c.msg.d, 0, vm.c.msg.n)
    return false
}

fn vm_go(mut vm: Vm, m: Ir) -> int {
    let how = vm_drive(vm, m)
    if how == VM_TRAPPED() && vm.s.regs.n > 0 && (vm.s.total == 0 || vm.s.kind != 0) {
        return vm_outcome(vm, vm_root_end(vm, m))
    }
    return vm_outcome(vm, how)
}

fn vm_extend(mut vm: Vm, m: Ir) -> bool {
    if vm.s.want == VM_WANT_CODE() { return vm_ready(vm, m, vm.s.need) }
    mut cap = len(vm.r) * 2
    while cap < vm.s.need { cap = cap * 2 }
    vm.r = wider(vm.r, cap)
    vm_blank_room(vm.s.blank, cap)
    return true
}

fn vm_drive(mut vm: Vm, m: Ir) -> int {
    while true {
        let how = vm_loop(vm.s, vm.mem, vm.r, vm.c.d, vm.c, m)
        if how == VM_TRAPPED() && vm.s.runs.n > 0 && (vm.s.total == 0 || vm.s.kind != 0) {
            mut pair = vm_failure()
            trap_sides(vm, m, vm.c.d[vm.s.pc + 7], pair.left, pair.right)
            vm_catch(vm.s, vm.mem, m, pair)
            continue
        }
        if how != VM_AGAIN() { return how }
        if !vm_extend(vm, m) { return VM_WRONG() }
    }
    return VM_WRONG()
}

// A standalone RIR entry has no enclosing rt_run to catch its failure.
// Keep its slots alive and put its diagnostic aside. Finish each closer
// on a fresh stack, sharing memory, output and the remaining step budget.
// As in rt__region_end, a failed closer does not replace the first trap.
fn vm_root_end(mut vm: Vm, m: Ir) -> int {
    mut saved = ints_new(128)
    vm_pack(vm.s, vm.r, vm.c, saved)
    mut failure = vm_failure()
    vm_copy_sides(vm.s.crew.failure, failure.left, failure.right)
    mut message = bytes_new(vm.s.msg.n)
    put_slice(message, vm.s.msg.d, 0, vm.s.msg.n)
    vm_region_order(vm.s.regs, vm.mem, 0)
    while vm.s.regs.n > 0 {
        let p = vm.s.regs.d[vm.s.regs.n - 1]
        let q = vm_find(vm.mem, p, 48, true)
        if q < 0 || vm_field(vm.mem, q, 24) == 0 {
            vm.s.regs.n -= 1
            continue
        }
        vm.s.pc = 0
        vm.s.fp = 0
        vm.s.fun = m.fun.n
        vm.s.calls.n = 0
        vm.s.past.n = 0
        vm.s.turns.open.n = 0
        vm.s.no_read = 0
        vm.s.no_write = 0
        vm.s.total = 0
        vm.s.site = 0 - 1
        vm.s.kind = 0
        vm.s.crew.failure = vm_failure()
        vm.s.msg.n = 0
        let how = vm_region_closing(vm.s, vm.mem, vm.r, vm.c, m, VM_CLOSER(), q)
        if how == VM_AGAIN() {
            if !vm_extend(vm, m) { return VM_WRONG() }
        } else if how == VM_GO() {
            let done = vm_drive(vm, m)
            if done != VM_DONE() && (done != VM_TRAPPED() || (vm.s.total != 0 && vm.s.kind == 0)) { return done }
            if done == VM_TRAPPED() { vm_region_order(vm.s.regs, vm.mem, 0) }
        } else if how != VM_NEXT() { return how }
    }
    vm_unpack(vm.s, vm.r, saved)
    vm_copy_sides(failure, vm.s.crew.failure.left, vm.s.crew.failure.right)
    vm.s.msg.n = 0
    put_slice(vm.s.msg, message.d, 0, message.n)
    return VM_TRAPPED()
}

fn vm_outcome(mut vm: Vm, how: int) -> int {
    if how == VM_DONE() { return 0 }
    if how == VM_LEFT() { return 3 }
    if how == VM_TRAPPED() && (vm.s.total == 0 || vm.s.kind != 0) { return 1 }
    if how == VM_TRAPPED() {
        vm.s.msg.n = 0
        put_str(vm.s.msg, "a check fails in a call of a function that is `total`, site ")
        put_int(vm.s.msg, vm.s.site)
    }
    if how == 6 {
        vm.tired = true
        vm.s.msg.n = 0
        put_str(vm.s.msg, "the program runs too long")
    }
    return 2
}
