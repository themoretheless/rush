// jsontest FILE [canon | bench N]: every line of FILE is one JSON text; prints it again, or why it is refused
fn main() -> int {
    let text = read_file(io_arg(0))
    mut j = json_new()
    mut o = bytes_new(65536)
    if io_argc() == 2 && io_arg(1) == "bench" {
        mut total = 0
        for r in irange(0, 20) {
            if json_load(j, text.d, 0, text.n) { total += j.t.n }
        }
        put_int(o, total) ; put(o, 10)
        write_out(1, o)
        return 0
    }
    mut from = 0
    for p in irange(0, text.n) {
        if text.d[p] == 10 {
            if json_load(j, text.d, from, p - from) {
                if io_argc() == 2 { js_canon(j, 0, o) } else { js_write(j, 0, o) }
                if j.half > 0 { put_str(o, " half") }
            } else {
                put_str(o, "bad: ")
                json_why(j, o)
            }
            put(o, 10)
            from = p + 1
        }
    }
    write_out(1, o)
    return 0
}
