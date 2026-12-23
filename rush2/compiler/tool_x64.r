// tool_x64 pack LEVEL FILE.rir...   compiles programs for x86-64 and writes them to standard output for tests/x64/loader.c, which
//                                   runs them; LEVEL = raw (the program as it is), 0 or 1 (behind the optimiser)
// tool_x64 words LEVEL FILE.rir     size of every function in bytes

fn main() -> int {
    if io_argc() < 3 { die("usage: tool_x64 pack|words raw|0|1 FILE.rir...") }
    mut b = bytes_new(1 << 20)
    let words = io_arg(0)[0] == 119
    mut i = 2
    while i < io_argc() {
        tx_program(b, io_arg(1)[0], io_arg(i), words)
        i += 1
    }
    write_out(1, b)
    return 0
}

fn tx_program(mut b: Bytes, level: int, path: str, words: bool) {
    mut m = ir_new()
    let text = read_file(path)
    if text.n < 0 { die("cannot read the file") }
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad == 0 && level != 114 {
        mut p = opt_new()
        m.ops.flags[O_NO_RECORDS()] = 1
        opt_run(m, p, level - 48)
    }
    if !words {
        put_u64(b, 0x3436585253555221)
        put_u64(b, len(path))
        put_str(b, path)
        put_u64(b, m.bad)
    }
    if m.bad != 0 {
        if !words {
            put_u64(b, m.msg.n)
            put_slice(b, m.msg.d, 0, m.msg.n)
        }
        return
    }
    mut o = obj_new()
    x64_module(m, o)
    if words {
        mut i = 0
        while i < o.funs.name.n {
            put_name(b, m.names, o.funs.name.d[i])
            put(b, 32)
            put_int(b, o.funs.size.d[i])
            put(b, 10)
            i += 1
        }
        return
    }
    tx_image(b, m, o)
}

fn tx_part(mut b: Bytes, p: Bytes) {
    put_u64(b, p.n)
    put_slice(b, p.d, 0, p.n)
}

fn tx_image(mut b: Bytes, mut m: Ir, o: Obj) {
    let f = fun_find(m, name_of_str(m.names, "main"))
    // Without main there is nothing to run, but the code can still be looked at
    let rets = if f < 0 { 0 } else { m.fun.nrets[f] }
    put_u64(b, if f < 0 { 0 } else { o.syms.off.d[m.fun.name[f]] })
    put_u64(b, rets)
    mut i = 0
    while i < rets {
        put_u64(b, m.pool.d[m.fun.rets[f] + i])
        i += 1
    }
    tx_part(b, o.text)
    tx_part(b, o.ro)
    tx_part(b, o.data)
    put_u64(b, o.zero)
    put_u64(b, o.traps.at.n)
    i = 0
    while i < o.traps.at.n {
        put_u64(b, o.traps.at.d[i])
        put_u64(b, o.traps.site.d[i])
        put_u64(b, o.traps.left.d[i])
        put_u64(b, o.traps.right.d[i])
        put_u64(b, o.traps.leaf.d[i])
        i += 1
    }
    put_u64(b, o.rels.at.n)
    i = 0
    while i < o.rels.at.n {
        let name = o.rels.name.d[i]
        put_u64(b, o.rels.sect.d[i])
        put_u64(b, o.rels.at.d[i])
        put_u64(b, o.rels.kind.d[i])
        put_u64(b, o.rels.add.d[i])
        let sect = if name < o.syms.sect.n { o.syms.sect.d[name] } else { 0 }
        put_u64(b, sect)
        if sect != 0 { put_u64(b, o.syms.off.d[name]) } else {
            mut t = bytes_new(64)
            put_name(t, m.names, name)
            put(t, 0)
            tx_part(b, t)
        }
        i += 1
    }
}
