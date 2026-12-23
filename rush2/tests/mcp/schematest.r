// Reads tools.json and lines "TOOL<TAB>in|out<TAB>JSON"; answers "ok JSON" or "no ADVICE"
fn main() {
    mut file = read_file(io_arg(0))
    mut s = json_new()
    if !json_load(s, file.d, 0, file.n) { mut w = bytes_new(64) ; json_why(s, w) ; write_out(1, w) ; return }
    mut lines = read_file(io_arg(1))
    mut v = json_new()
    mut o = bytes_new(4096)
    mut e = bytes_new(256)
    mut path = bytes_new(64)
    mut from = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            mut a = from
            while lines.d[a] != 9 { a += 1 }
            mut b = a + 1
            while lines.d[b] != 9 { b += 1 }
            let tools = js_get(s, 0, "tools")
            mut t = tools + 2
            while t < js_next(s, tools) {
                let nm = js_get(s, t, "name")
                if js_size(s, nm) == a - from {
                    if same_run(s.d.d, js_at(s, nm), lines.d, from, a - from) { break }
                }
                t = js_next(s, t)
            }
            mut sch = js_get(s, t, "inputSchema")
            if lines.d[a + 1] == 111 { sch = js_get(s, t, "outputSchema") }
            path.n = 0
            e.n = 0
            mut line = bytes_new(256)
            if !json_load(v, lines.d, b + 1, i - b - 1) { put_str(line, "bad json") } else {
                if sc_check(s, sch, v, 0, path, e) { put_str(line, "ok ") ; mut c = bytes_new(256) ; sc_copy(s, sch, v, 0, c) ; put_slice(line, c.d, 0, c.n) }
                else { put_str(line, "no ") ; put_slice(line, e.d, 0, e.n) }
            }
            put(line, 10)
            put_slice(o, line.d, 0, line.n)
            from = i + 1
        }
    }
    write_out(1, o)
}
