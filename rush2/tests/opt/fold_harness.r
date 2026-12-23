// Prints what opt_fold.r computes for all pairs of edge values; tests/opt/fold_check.c
// computes the same in C, tests/opt/run.sh compares the two.
fn edge_count() -> int { return 34 }
fn edge(i: int) -> int {
    if i < 12 { return i - 4 }
    if i == 12 { return 31 }
    if i == 13 { return 32 }
    if i == 14 { return 33 }
    if i == 15 { return 63 }
    if i == 16 { return 64 }
    if i == 17 { return 65 }
    if i == 18 { return 127 }
    if i == 19 { return 128 }
    if i == 20 { return 255 }
    if i == 21 { return 32768 }
    if i == 22 { return 65535 }
    if i == 23 { return 2147483647 }
    if i == 24 { return 0 - 2147483648 }
    if i == 25 { return 2147483648 }
    if i == 26 { return 4294967295 }
    if i == 27 { return 4294967296 }
    if i == 28 { return MAX64() }
    if i == 29 { return MIN64() }
    if i == 30 { return MIN64() + 1 }
    if i == 31 { return MAX64() - 1 }
    if i == 32 { return 81985529216486895 }
    return 0 - 81985529216486896
}

fn main() -> int {
    mut o = bytes_new(1 << 20)
    for ty in irange(1, 3) {
        for i in irange(0, edge_count()) {
            let a = norm(ty, edge(i))
            for op in irange(O_NEG(), O_TRUNC() + 1) {
                if !(ty == 1 && (op == O_SEXT() || op == O_ZEXT())) && !(ty == 2 && op == O_TRUNC()) {
                    let x = if op == O_SEXT() || op == O_ZEXT() { sx32(a) } else if op == O_TRUNC() { edge(i) } else { a }
                    put_hex(o, fold_un(op, ty, x), if ty == 1 { 8 } else { 16 })
                    put(o, 10)
                }
            }
            for j in irange(0, edge_count()) {
                let b = norm(ty, edge(j))
                for op in irange(O_ADD(), O_UMAX() + 1) {
                    put_hex(o, fold_bin(op, ty, a, b), if ty == 1 { 8 } else { 16 })
                    put(o, 32)
                }
                for op in irange(O_SADDT(), O_UMULT() + 1) { put_int(o, b2i(fold_fits(op, ty, a, b))) }
                for cc in irange(0, 10) {
                    put_int(o, b2i(cond_holds(cc, a, b)))
                    put_int(o, b2i(!cond_holds(cond_not(cc), a, b)))
                    put_int(o, b2i(cond_holds(cond_swap(cc), b, a)))
                }
                put(o, 10)
            }
        }
    }
    write_out(1, o)
    return 0
}
