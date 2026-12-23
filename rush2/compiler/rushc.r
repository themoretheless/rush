// The compiler as a program, so far without its back end: reads the library and a program, prints messages, lowers, writes RIR.
//
//   rushc [-t] [-q] [-a] [-b] [-k] [-s] [-p] [-P] LIBRARY.rush.. PROGRAM.rush     the program as RIR text to standard output
//      -t  clauses with loops inside are tested too, tests are lowered instead of main
//      -q  no RIR, only messages and numbers
//      -a  the bodies of the library are checked even when nobody uses them
//      -b  for tests: closures that change nothing are called with a record of their variables, not expanded
//      -k  every value that is taken is a deep copy and only the regions come from the analysis (`rush --copies`); without it values are shared
//          and moved as the analysis answers
//      -c  without the analysis: deep copies in the region of the task
//      -M  the traces and answers of the memory analysis; -N  the same when everything is copied
//      -x, -l, -w  std.target names x86_64, linux, windows; the code is not made for them here
//      -s  code that runs while compiling is watched: memory that is read has to be written before
// Files whose names begin with std/ are the library. Exit status: 0, 1 = errors of the program, 70 = a mistake of the compiler.

fn read_files(mut f: Front, first: int) {
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    for i in irange(first, io_argc()) {
        let text = read_file(io_arg(i))
        if text.n < 0 { die("cannot read a file") }
        file_add(f, name_of_str(f.nm, io_arg(i)), text)
    }
    for j in irange(0, f.src.starts.n) {
        lex_file(f, lx, j)
        ints_push(f.mods, parse_file(f, p, j))
        ints_push(f.modfile, j)
    }
}

// For consts_embed.r. The folder of the program is its package; a link anywhere is refused
fn embed_open(mut f: Front, p: int, name: Bytes, mut to: Bytes) -> int {
    mut h = host_new()
    mut path = bytes_new(256)
    mut link = bytes_new(8)
    let own = io_arg(io_argc() - 1)
    mut z = len(own)
    while z > 0 && own[z - 1] != 47 { z -= 1 }
    for i in irange(0, z) { put(path, own[i]) }
    if p == 1 { path.n = 0 ; put_str(path, "std/") }
    for j in irange(0, name.n + 1) {
        if j == name.n || name.d[j] == 47 {
            bytes_room(path, 1)
            path.d[path.n] = 0
            if host_c(h, "readlink", host_addr(path.d), host_addr(link.d), 1, 0) > 0 { return EO_LINK() }
        }
        if j < name.n { put(path, name.d[j]) }
    }
    if host_c(h, "access", host_addr(path.d), 0, 0, 0) != 0 { return EO_MISSING() }
    let fd = host_c(h, "open", host_addr(path.d), 256, 0, 0) & 4294967295
    if fd > 65535 { return EO_FAILED() }
    mut k = 1
    while k > 0 && to.n <= EMBED_MOST() {
        bytes_room(to, 65536)
        k = host_c(h, "read", fd, host_addr(to.d) + to.n, 65536, 0)
        if k > 0 { to.n += k }
    }
    host_c(h, "close", fd, 0, 0, 0)
    return if k < 0 { EO_FAILED() } else { EO_GOOD() }
}

// main of the last file, 0 = there is none
fn main_find(mut f: Front) -> int {
    let name = name_of_str(f.nm, "main")
    mut found = 0
    for d in irange(1, f.de.kind.n) { if f.de.kind.d[d] == D_FN() && f.de.name.d[d] == name && f.de.own.d[d] == 0 && pkg_of(f, d) != 1 { found = d } }
    return found
}

fn with_answers(mut f: Front, mut g: Low, d: int, show: bool, copies: bool) -> bool {
    mut e = eval_new(f)
    if !lower_first(f, g, e, d) { return false }
    mut w = flow_make()
    if copies { w.off = FL_COPIES() }
    flow_solve(g.t, w)
    if show { trace_show(f, g, w) }
    // With an error no answer counts
    if w.er.n > 0 { if flow_say(f, g.t, w) > 0 { flow_stop(f, g.t, w) } }
    if f.dg.errors.n > 0 { return false }
    let good = lower_second(f, g, e, 0)
    if show && g.s.me.lost == 1 { say_copied(f, g) }
    return good
}

fn tell_all(mut f: Front) {
    mut o = bytes_new(4096)
    say_end(f)
    diags_text(f, o)
    write_out(2, o)
}

// The sites of checks as comments: number, kind, place, text
fn put_sites(mut o: Bytes, m: Ir) {
    for i in irange(0, m.sites.kind.n) {
        put_str(o, "; site ") ; put_int(o, i) ; put(o, 32) ; put_int(o, m.sites.kind.d[i]) ; put(o, 32)
        put_name(o, m.names, m.sites.file.d[i]) ; put(o, 58) ; put_int(o, m.sites.line.d[i]) ; put(o, 58) ; put_int(o, m.sites.col.d[i]) ; put(o, 32)
        let from = o.n
        put_name(o, m.names, m.sites.text.d[i])
        for j in irange(from, o.n) { if o.d[j] < 32 { o.d[j] = 32 } }
        put(o, 10)
    }
}

fn main() -> int {
    mut first = 0
    mut tests = false
    mut quiet = false
    mut all = false
    mut apart = false
    mut solve = 0
    mut strict = 0
    mut arch = 0
    mut os = 0
    mut proofs = 0                      // 1 = proved checks are left out, 2 = they stay and are listed
    while first < io_argc() && io_arg(first)[0] == 45 {
        if io_arg(first)[1] == 116 { tests = true }
        if io_arg(first)[1] == 113 { quiet = true }
        if io_arg(first)[1] == 97 { all = true }
        if io_arg(first)[1] == 98 { apart = true }
        if io_arg(first)[1] == 107 { solve = 1 }
        if io_arg(first)[1] == 99 { solve = 3 }
        if io_arg(first)[1] == 77 { solve = 2 }
        if io_arg(first)[1] == 78 { solve = 4 }
        if io_arg(first)[1] == 115 { strict = 1 }
        if io_arg(first)[1] == 120 { arch = 1 }
        if io_arg(first)[1] == 108 { os = 1 }
        if io_arg(first)[1] == 119 { os = 2 }
        if io_arg(first)[1] == 112 { proofs = 1 }
        if io_arg(first)[1] == 80 { proofs = 2 }
        first += 1
    }
    if first >= io_argc() { die("usage: rushc [-t] [-q] [-a] [-b] [-k] [-s] [-p] [-P] LIBRARY.rush.. PROGRAM.rush") }
    mut f = front_new()
    f.va.strict = strict
    f.va.target = arch + 2 * os
    f.va.lenient = 1
    while true {
        read_files(f, first)
        collect(f)
        sig_all(f, 1)
        sig_all(f, 0)
        check_program(f, all)
        if !lens_more(f) { break }
        f = lens_front(f)
    }
    if f.dg.errors.n > 0 { tell_all(f) ; return 1 }
    mut g = low_new(f)
    g.s.ext.env.apart = b2i(apart)
    if proofs > 0 {
        mut obs = ob_new(f)
        proofs_make(f, obs)
        proofs_give(obs, g, proofs == 2)
        if f.dg.errors.n > 0 { tell_all(f) ; return 1 }
    }
    if tests {
        g.s.dbg = 1
        for d in irange(1, f.de.kind.n) { if f.de.kind.d[d] == D_TEST() && pkg_of(f, d) != 1 { inst_of(f, g, d, 0, IK_TEST()) } }
    }
    let start = main_find(f)
    if start == 0 && !tests { die("the program has no main") }
    let good = if solve == 3 { lower_program(f, g, if tests { 0 } else { start }) } else { with_answers(f, g, if tests { 0 } else { start }, solve == 2 || solve == 4, solve == 1 || solve == 4) }
    if !good || f.dg.errors.n > 0 {
        tell_all(f)
        // From 900 on a message is about the compiler, not about the program
        mut own = true
        for i in irange(0, f.dg.errors.n) { if f.dg.code.d[f.dg.errors.d[i]] >= 900 { own = false } }
        return if own && f.dg.errors.n > 0 { 1 } else { 70 }
    }
    verify_ir(g.m)
    if g.m.bad != 0 {
        put(g.m.msg, 10)
        write_out(2, g.m.msg)
        if quiet { return 70 }
    }
    mut o = bytes_new(65536)
    if quiet {
        put_int(o, g.m.fun.n) ; put_str(o, " functions, ") ; put_int(o, g.m.ins.n) ; put_str(o, " instructions") ; put(o, 10)
    } else { put_ir(o, g.m) ; put_sites(o, g.m) ; proofs_sites(o, g) }
    write_out(1, o)
    return if g.m.bad != 0 { 70 } else { 0 }
}
