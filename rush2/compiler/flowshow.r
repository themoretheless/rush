// The trace of a program with the lines of its source and the answers of the memory analysis: `rushc -M`, `rush ... -M`

// The events of the trace with their lines; those of an expanded function have the line of the call around it as well
fn events_show(mut f: Front, mut g: Low, mut o: Bytes) {
    for i in irange(0, g.t.iv.state.n) {
        if g.t.iv.state.d[i] != 2 { continue }
        g.t.inst = i
        put_str(o, "trace of ") ; put_int(o, i) ; put(o, 32) ; put_name(o, f.nm, g.s.ist.name.d[i]) ; put(o, 10)
        for e in irange(g.t.iv.efirst.d[i], g.t.iv.efirst.d[i] + g.t.iv.en.d[i]) {
            let at = f.ast.at.d[g.t.ev.at.d[e] & 4294967295]
            put_str(o, "  b") ; put_int(o, g.t.ev.pl.d[e] & 4294967295) ; put_str(o, " F") ; put_int(o, g.t.ev.pl.d[e] >> 32) ; put(o, 32)
            put_name(o, f.nm, f.src.names.d[file_of(f, at)]) ; put(o, 58) ; put_int(o, line_of(f, at)) ; put(o, 9)
            mtx_line_of(o, g.t, e)
            put(o, 10)
        }
    }
}

fn trace_show(mut f: Front, mut g: Low, w: FlState) {
    mut o = bytes_new(65536)
    events_show(f, g, o)
    mtx_show(o, g.t, w)
    write_out(2, o)
}
