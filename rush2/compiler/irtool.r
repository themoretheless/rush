fn main() -> int {
    let text = read_file(io_arg(0))
    if text.n < 0 { die("cannot read the file") }
    mut m = ir_new()
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 {
        put(m.msg, 10)
        write_out(2, m.msg)
        return 1
    }
    mut o = bytes_new(1024)
    put_ir(o, m)
    write_out(1, o)
    return 0
}
