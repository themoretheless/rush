// Exhaust the single bit truth table at every position in both words.
// The random blank-bit test may not try the one combination that changes
// the result when two independent unknown inputs are both set.
fn logic_value(op: int, bits: int) -> int {
    let x = bits & 1
    let y = (bits >> 1) & 1
    let z = (bits >> 2) & 1
    if op == O_VAND() { return x & y }
    if op == O_VOR() { return bor(x, y) }
    if op == O_VXOR() { return x ^ y }
    return if x != 0 { y } else { z }
}

fn changes(op: int, value: int, blank: int) -> bool {
    for flip in irange(0, 8) {
        if (flip & ~blank) == 0 && logic_value(op, value) != logic_value(op, value ^ flip) { return true }
    }
    return false
}

fn main() -> int {
    mut m = ir_new()
    for i in irange(0, 3) { ins_free(m, O_PARAM(), T_V(), 0 - 1, 0 - 1, 0 - 1, i, 0) }
    let v = ins_free(m, O_VAND(), T_V(), 0, 1, 2, 0, 0)
    mut vm = vm_new(m)
    vm.s.fp = 0
    vm.c.place = ints_new(4)
    for i in irange(0, 3) { ints_push(vm.c.place, 2 * i + 1) }
    mut count = 0
    for op in irange(O_VAND(), O_VBSL() + 1) {
        if op != O_VNOT() {
            m.ins.op[v] = op
            let limit = if op == O_VBSL() { 8 } else { 4 }
            for bits in irange(0, limit) {
                for mask in irange(0, limit) {
                    let unknown = changes(op, bits, mask)
                    for at in irange(0, 128) {
                        let bit = 1 << (at & 63)
                        for j in irange(0, 6) {
                            let k = 1 << (j >> 1)
                            let chosen = (j & 1) == (at >> 6)
                            vm.r[1 + j] = if chosen && (bits & k) != 0 { bit } else { 0 }
                            vm.s.l.w[j] = if chosen && (mask & k) != 0 { bit } else { 0 }
                        }
                        vm_blank_bits(vm.s, vm.r, vm.c, m, v)
                        let expected = if unknown { bit } else { 0 }
                        if vm.s.l.w[6 + (at >> 6)] != expected || vm.s.l.w[7 - (at >> 6)] != 0 { return 1 }
                        for j in irange(0, 6) { vm.s.l.w[j] = vm.r[1 + j] }
                        vm_v_bits(vm.s.l.w, op)
                        let data = if logic_value(op, bits) != 0 { bit } else { 0 }
                        if vm.s.l.w[6 + (at >> 6)] != data || vm.s.l.w[7 - (at >> 6)] != 0 { return 1 }
                        count += 1
                    }
                }
            }
        }
    }
    mut out = bytes_new(128)
    put_int(out, count)
    put_str(out, " bit masks checked")
    put(out, 10)
    write_out(1, out)
    return if count == 14336 { 0 } else { 1 }
}
