// solve < traces        solves the memory traces of many programs (compiler/mttext.r) and prints the answers for tests/flow/model.c
// solve -v < traces     prints them for people
fn read_input() -> Bytes {
    mut b = bytes_new(65536)
    while true {
        bytes_room(b, 65536)
        let k = io_read(0, b.d, b.n, 65536)
        if k <= 0 { break }
        b.n += k
    }
    return b
}

fn main() -> int {
    mut x = MtText { d: read_input(), at: 0, line: 1, from: 0, to: 0, bad: 0 }
    mut t = mt_make()
    mut f = flow_make()
    mut o = bytes_new(65536)
    mut off = ints_new(8)
    ints_fill(off, 1, 0)
    let show = io_argc() > 0
    while true {
        mtx_reset(t)
        off.d[0] = 0
        if mtx_program(t, x, off) == 0 { break }
        if x.bad != 0 {
            put_str(o, "bad line ") ; put_int(o, x.bad) ; put(o, 10)
            write_out(1, o)
            return 1
        }
        f.off = off.d[0]
        f.er.n = 0
        f.cp.n = 0
        flow_solve(t, f)
        if show { mtx_show(o, t, f) ; put_str(o, "---") ; put(o, 10) } else {
            mtx_answers(o, t)
            mtx_errors(o, t, f)
        }
        if o.n > 60000 { write_out(1, o) ; o.n = 0 }
    }
    write_out(1, o)
    return 0
}
