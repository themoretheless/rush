// dev.bench and dev.why: what a program costs, measured by the counters of the processor, and why, from what the optimiser has left behind.
//
// A bench becomes a test in the text in memory: `bench "n" { A }` is compiled as `test "bench: n" { incell.hold({ A }) }`. rt_cell_repeat
// (tools/cell_arm64.S) calls it as often as is said in front of each sample. Zero rounds tell what the rest costs.

// The project with the session, the text of `code` behind it, benches as tests. False: v.o has the reason
fn measure_types(mut v: Worker) -> bool {
    let args = js_get(v.j, 0, "args")
    cells_file(v, js_get(v.j, args, "cells"))
    mut own = bytes_new(16)
    put_str(own, "session.rush")
    mut code = bytes_new(1024)
    js_text(v.j, js_get(v.j, args, "code"), code)
    if code.n > 0 {
        mut all = bytes_new(4096)
        let r = file_row(v.svc, 1, own)
        if r >= 0 { st_get(v.svc.st, tb(v.svc.files, r, SF_WORDS()), all) }
        v.svc.w.mine = 1
        for c in irange(0, all.n) { if all.d[c] == 10 { v.svc.w.mine += 1 } }
        mut whole = false
        for i in irange(0, code.n) { if (i == 0 || code.d[max2(i - 1, 0)] == 10) && run_is(code.d, i, code.n, "bench ") { whole = true } }
        if !whole { put_str(all, "bench ") ; put(all, 34) ; put_str(all, "code") ; put(all, 34) ; put_str(all, " { ")
            // The variables of the session that the work names
            mut fresh = bytes_new(8)
            v.svc.w.clean.n = 0
            put_slice(v.svc.w.clean, code.d, 0, code.n)
            v.svc.w.kept.n = 0
            vars_put(v.svc.w, fresh, all)
            v.svc.w.kept.n = 0
        }
        put_slice(all, code.d, 0, code.n)
        if !whole { put(all, 10) ; put(all, 125) }
        put(all, 10)
        file_put(v.svc, 1, own, all)
    }
    v.svc.w.used = true
    whole_begin(v.svc)
    files_read(v.svc)
    if count_errors(v.svc.f) == 0 {
        for q in irange(0, v.svc.files.n) { if tb(v.svc.files, q, 0) == 1 { bench_rows(v.svc, q) } }
        v.svc.w.used = true
        if project_types(v.svc) { return true }
    }
    mut none = bytes_new(8)
    measure_fails(v, none)
    return false
}

// Rewrites the benches of a file. Everything stays on its line
fn bench_rows(mut s: Service, r: int) {
    let list = tb(s.files, r, SF_LIST())
    let base = s.f.src.starts.d[tb(s.files, r, SF_FILE()) - 1]
    mut t = bytes_new(4096)
    st_get(s.st, tb(s.files, r, SF_WORDS()), t)
    mut o = bytes_new(t.n + 256)
    mut p = 0
    for i in irange(0, list_len(s.f.ast, list)) {
        let d = list_at(s.f.ast, list, i)
        if s.f.ast.k.d[d] != D_BENCH() { continue }
        let at = s.f.ast.at.d[d] - base
        let body = s.f.ast.at.d[dec(s.f.ast, d, R_BODY())] - base
        let to = s.f.ast.to.d[d] - base
        mut quote = at
        while quote < body && t.d[quote] != 34 { quote += 1 }
        if quote >= body || at < p || t.d[to - 1] != 125 { continue }
        put_slice(o, t.d, p, at - p)
        put_str(o, "test ") ; put(o, 34) ; put_str(o, "bench: ")
        put_slice(o, t.d, quote + 1, body - quote - 1)
        put_str(o, "{ incell.hold({")
        put_slice(o, t.d, body + 1, to - body - 2)
        put_str(o, "}) }")
        p = to
    }
    if p == 0 { return }
    put_slice(o, t.d, p, t.n - p)
    mut path = bytes_new(64)
    st_get(s.st, tb(s.files, r, SF_PATH()), path)
    file_put(s, 1, path, o)
}

// The benches that were asked for, as declarations
fn benches_of(s: Service, name: Bytes, mut out: Ints) {
    mut t = bytes_new(64)
    for d in irange(1, s.f.de.kind.n) {
        if s.f.de.kind.d[d] != D_TEST() || pkg_of(s.f, d) != 0 { continue }
        t.n = 0
        put_name(t, s.f.nm, s.f.ast.b.d[s.f.de.node.d[d]])
        if !run_is(t.d, 0, t.n, "bench: ") { continue }
        if name.n > 0 { if !low_find(t, 7, name, 0, name.n) { continue } }
        ints_push(out, d)
    }
}

// Lowers only these declarations; tests: benches, otherwise functions
fn measure_lower(mut s: Service, mut g: Low, list: Ints, benches: bool, mut why: Bytes) -> bool {
    for i in irange(0, list.n) { inst_of(s.f, g, list.d[i], 0, if benches { IK_TEST() } else { IK_FN() }) }
    mut none = ints_new(8)
    if !whole_lower(s, g, 0, none, false, why) { return false }
    for x in irange(0, g.s.ist.d.n) {
        for q in irange(0, list.n) {
            if g.s.ist.d.d[x] != list.d[q] { continue }
            let t = fun_find(g.m, g.s.ist.name.d[x])
            if t >= 0 { g.m.fun.attr[t] = bor(g.m.fun.attr[t], A_EXPORT()) }
        }
    }
    return true
}

fn measure_fails(mut v: Worker, why: Bytes) {
    mut t = bytes_new(256)
    if why.n > 0 { put_str(t, "A mistake of the compiler, not of your code: ") ; put_slice(t, why.d, 0, why.n) } else {
        put_str(t, "Nothing was measured, the code or the project has mistakes (`check` shows them with repairs):")
        say_end(v.svc.f)
        let order = diag_order(v.svc.f, false)
        for i in irange(0, min2(order.n, 8)) {
            let k = order.d[i]
            put(t, 10) ; put_code(t, v.svc.f.dg.code.d[k]) ; put(t, 32)
            put_spot(v.svc, v.svc.f.dg.at.d[k], t)
            put_str(t, ": ")
            put_slice(t, v.svc.f.dg.text.d, v.svc.f.dg.msg.d[k], v.svc.f.dg.msgn.d[k])
        }
    }
    j_obj(v.o)
    j_kall(v.o, "text", t)
    j_end(v.o)
}

// ---- dev.bench ----------------------------------------------------------------------------------------------------------------
// The counters now: nanoseconds, instructions, cycles, greatest memory of regions
fn counters(mut v: Worker, mut c: Ints) {
    c.n = 0
    ints_push(c, now_ns(v.s))
    let ins = work_done(v.svc.w.job.h, v.svc.w.job.info)
    ints_push(c, ins)
    ints_push(c, if ins > 0 { v.svc.w.job.info[32] } else { 0 })
    ints_push(c, host_c(v.svc.w.job.h, "rt_memory", 1, 0, 0, 0))
}

fn svc_bench(mut v: Worker, args: int) {
    mut name = bytes_new(64)
    js_text(v.j, js_get(v.j, args, "name"), name)
    if !measure_types(v) { return }
    mut list = ints_new(8)
    benches_of(v.svc, name, list)
    if js_size(v.j, js_get(v.j, args, "code")) > 0 { bench_mine(v.svc, list) }
    if list.n == 0 {
        j_obj(v.o)
        if name.n > 0 { j_kstr(v.o, "text", "No bench has this name. Write one in a cell or a file, `bench NAME { work(x) }` with the name in quotes, or give the work itself: dev.bench with the argument code: work(x) as a text") } else { j_kstr(v.o, "text", "There is no bench. Write one in a cell or a file, `bench NAME { work(x) }` with the name in quotes, or give the work itself: dev.bench with the argument code: work(x) as a text") }
        j_end(v.o)
        return
    }
    mut why = bytes_new(200)
    mut g = low_new(v.svc.f)
    mut o = obj_new()
    mut good = measure_lower(v.svc, g, list, true, why)
    if good { warm_use(v.svc.w.warm, g.m) ; good = whole_code(g, o, 1, why) }
    if !good { measure_fails(v, why) ; return }
    mut none = bytes_new(8)
    mut said = bytes_new(8)
    put_str(said, "{}")
    tell_needs(v, none, said)
    mut text = bytes_new(1024)
    mut rows = bytes_new(256)
    j_arr(rows)
    for i in irange(0, min2(list.n, 32)) { bench_one(v, g, o, list.d[i], js_get(v.j, args, "last"), text, rows) }
    if list.n > 32 { put_str(text, "Only the first 32 benches were measured: name one.") }
    j_shut(rows)
    while text.n > 0 && text.d[text.n - 1] == 10 { text.n -= 1 }
    j_obj(v.o)
    j_kall(v.o, "text", text)
    j_key(v.o, "rows") ; put_slice(v.o, rows.d, 0, rows.n)
    j_end(v.o)
}

// Runs the loaded bench once with n rounds: what it took goes to c. False: it has failed
fn bench_run(mut v: Worker, mut im: Image, f: int, n: int, mut c: Ints) -> bool {
    mut a = ints_new(8)
    host_c(v.svc.w.job.h, "rt_cell_rounds", n, f, 0, 0)
    counters(v, a)
    image_start(v.svc.w.job.h, im)
    counters(v, c)
    if im.state != 2 { return false }
    for i in irange(0, 4) { c.d[i] -= a.d[i] }
    return im.value == 0
}

// So many rounds take ten milliseconds, 0 = the work has failed
fn rounds_for(mut v: Worker, mut im: Image, f: int, mut c: Ints) -> int {
    mut n = 1
    while true {
        if !bench_run(v, im, f, n, c) { return 0 }
        if c.d[0] >= 10000000 || n >= 1000000000 { return n }
        n = if c.d[0] < 100000 { n * 50 } else { max2(n * 11000000 / max2(c.d[0], 1), n + 1) }
    }
    return n
}

fn bench_one(mut v: Worker, g: Low, o: Obj, d: int, last: int, mut text: Bytes, mut rows: Bytes) {
    mut entry = 0
    for x in irange(0, g.s.ist.d.n) { if g.s.ist.kind.d[x] == IK_TEST() && g.s.ist.d.d[x] == d { entry = g.s.ist.name.d[x] } }
    mut name = bytes_new(64)
    let node = v.svc.f.de.node.d[d]
    put_name(name, v.svc.f.nm, v.svc.f.ast.b.d[node])
    put_str(text, "bench ") ; put(text, 34) ; put_plain(text, name.d, 7, max2(name.n - 7, 0)) ; put(text, 34)
    mut l = link_new(v.svc.w.job.h)
    cell_names(v.svc.w.job.h, l)
    warm_link(v.svc.w.warm, g.m, l)
    host_c(v.svc.w.job.h, "rt_cell_begin", 0, 0, 0, 0)
    mut im = image_load(v.svc.w.job.h, l, g.m, o, entry)
    if l.bad != 0 { put_str(text, ": it cannot be loaded: ") ; put_slice(text, l.msg.d, 0, l.msg.n) ; put(text, 10) ; return }
    host_c(v.svc.w.job.h, "rt_channel", 3, 0, 0, 0)
    mut c = ints_new(8)
    mut empty = ints_new(8)
    let f = im.entry
    im.entry = host_named(v.svc.w.job.h, "rt_cell_repeat")
    // The first run touches everything once
    mut good = bench_run(v, im, f, 1, c)
    let memory = if good { c.d[3] } else { 0 }
    for i in irange(0, 5) { if good { good = bench_run(v, im, f, 0, c) ; bench_least(empty, c, i == 0) } }
    // As many rounds as take ten milliseconds, then eleven samples; at most a second in all
    mut n = 1
    if good { n = rounds_for(v, im, f, c) ; good = n > 0 ; n = max2(n, 1) }
    mut least = ints_new(8)
    let begun = now_ns(v.s)
    for i2 in irange(0, 11) { if good && (i2 < 3 || now_ns(v.s) - begun < 1000000000) { good = bench_run(v, im, f, n, c) ; bench_least(least, c, i2 == 0) } }
    image_flush(v.svc.w.job.h, im)
    if !good {
        mut said = bytes_new(256)
        if im.state != 2 { image_message(v.svc.w.job.h, im, said) } else { put_str(said, "an error left it") }
        put_str(text, " has failed: ") ; put_plain(text, said.d, 0, cut_at(said.d, 0, said.n, 500)) ; put(text, 10)
        return
    }
    // For one round: picoseconds, thousandths of instructions and cycles
    let ps = max2(least.d[0] - empty.d[0], 0) * 1000 / n
    let ins = max2(least.d[1] - empty.d[1], 0) * 1000 / n
    let cyc = max2(least.d[2] - empty.d[2], 0) * 1000 / n
    put_str(text, ": ") ; put_span(text, ps)
    if ins > 0 {
        put_str(text, ", ") ; put_thousandth(text, ins) ; put_str(text, " instructions, ") ; put_thousandth(text, cyc) ; put_str(text, " cycles")
        if cyc > 0 { put_str(text, " (") ; put_thousandth(text, ins * 1000 / cyc) ; put_str(text, " in a cycle)") }
    }
    if memory > 0 { put_str(text, ", memory ") ; put_int(text, (memory + 1023) / 1024) ; put_str(text, " KiB") }
    put_str(text, "; ") ; put_int(text, n) ; put_str(text, if n == 1 { " round" } else { " rounds" }) ; put_str(text, " in a sample")
    // Another work under the same name is not compared
    put(name, 32)
    text_hash(v.svc.f.src.text.d, v.svc.f.ast.at.d[node], v.svc.f.ast.to.d[node], name)
    bench_before(v, name, last, ps, ins, text)
    put(text, 10)
    j_obj(rows)
    j_kall(rows, "name", name) ; j_kint(rows, "ps", ps) ; j_kint(rows, "ins", ins) ; j_kint(rows, "cyc", cyc)
    j_end(rows)
}

// Other work on the machine only ever adds
fn bench_least(mut to: Ints, c: Ints, first: bool) {
    if first { to.n = 0 ; for i in irange(0, 4) { ints_push(to, c.d[i]) } ; return }
    for k in irange(0, 4) { to.d[k] = min2(to.d[k], c.d[k]) }
}

fn bench_before(v: Worker, name: Bytes, last: int, ps: int, ins: int, mut text: Bytes) {
    if js_kind(v.j, last) != 6 { return }
    mut k = last + 2
    while k < js_next(v.j, last) {
        mut t = bytes_new(64)
        js_text(v.j, js_get(v.j, k, "name"), t)
        if buf_same(t, name) {
            let was = js_int(v.j, js_get(v.j, k, "ps"), 0)
            let did = js_int(v.j, js_get(v.j, k, "ins"), 0)
            put(text, 10) ; put_str(text, "  the last time: ") ; put_span(text, was) ; put_change(text, ps, was)
            if did > 0 { put_str(text, ", ") ; put_thousandth(text, did) ; put_str(text, " instructions") ; put_change(text, ins, did) }
        }
        k = js_next(v.j, k)
    }
}
fn put_change(mut o: Bytes, now: int, was: int) {
    if was <= 0 { return }
    let part = (now - was) * 1000 / was
    put_str(o, " (now ") ; put_str(o, if part < 0 { "-" } else { "+" })
    let size = if part < 0 { 0 - part } else { part }
    put_int(o, size / 10) ; put(o, 46) ; put_int(o, size % 10) ; put_str(o, " %)")
}

// x thousandths: three digits that count
fn put_thousandth(mut o: Bytes, x: int) {
    put_int(o, x / 1000)
    if x < 100000 && x % 1000 != 0 { put(o, 46) ; put_int(o, x % 1000 / 100) ; if x < 10000 { put_int(o, x % 100 / 10) } }
}
fn put_span(mut o: Bytes, ps: int) {
    if ps < 1000000 { put_thousandth(o, ps) ; put_str(o, " ns") ; return }
    if ps < 1000000000 { put_thousandth(o, ps / 1000) ; put_str(o, " us") ; return }
    if ps < 1000000000000 { put_thousandth(o, ps / 1000000) ; put_str(o, " ms") ; return }
    put_thousandth(o, ps / 1000000000) ; put_str(o, " s")
}

// ---- dev.why ------------------------------------------------------------------------------------------------------------------
// memory: only the places that take memory (dev.allocs)
fn svc_why(mut v: Worker, args: int, memory: bool) {
    mut target = bytes_new(64)
    js_text(v.j, js_get(v.j, args, "target"), target)
    if !measure_types(v) { return }
    mut list = ints_new(8)
    let own = js_size(v.j, js_get(v.j, args, "code")) > 0
    mut benches = own
    mut timed = 0
    if own { mut code = bytes_new(8) ; benches_of(v.svc, code, list) ; bench_mine(v.svc, list) ; if list.n > 0 { timed = list.d[0] } } else {
        mut it = ints_new(8)
        mut near = bytes_new(64)
        mut node = 0
        if target.n > 0 { if def_find(v.svc, target, 1, it, near) == 1 { if v.svc.f.ast.k.d[it.d[5]] == D_FN() { node = it.d[5] } } }
        if node == 0 {
            benches_of(v.svc, target, list)
            benches = list.n > 0 && target.n > 0
            if !benches { if !target_find(v, target, it) { return } ; node = it.d[5] } else { timed = list.d[0] }
        }
        if !benches {
            list.n = 0
            if list_len(v.svc.f.ast, dec(v.svc.f.ast, node, R_GENS())) > 0 {
                j_obj(v.o) ; j_kstr(v.o, "text", "This function has type parameters, so there is no single code for it: give a call, dev.why with the argument code, for example f([1, 2, 3]) as a text") ; j_end(v.o)
                return
            }
            timed = bench_for(v.svc, node)
            ints_push(list, rnum(v.svc.f.ast.rf.d[node]))
        }
    }
    mut why = bytes_new(200)
    mut g = low_new(v.svc.f)
    if !measure_lower(v.svc, g, list, benches, why) { measure_fails(v, why) ; return }
    mut p = opt_new()
    opt_run(g.m, p, 1)
    if g.m.bad != 0 { measure_fails(v, g.m.msg) ; return }
    mut text = bytes_new(1024)
    if memory {
        why_memory(v.svc, g.m, text)
        if text.n == 0 { put_str(text, "This takes no memory.") }
    } else {
        if timed != 0 { why_time(v, timed, text) }
        why_loops(v.svc, g.m, p, text)
        why_checks(v.svc, g.m, text)
        why_memory(v.svc, g.m, text)
    }
    if text.n == 0 { put_str(text, "No loop, no check that stayed, no memory taken: what this costs is its own arithmetic. dev.bench measures it.") }
    while text.d[text.n - 1] == 10 { text.n -= 1 }
    j_obj(v.o)
    j_kall(v.o, "text", text)
    j_end(v.o)
}

// Only the benches of the text that was given: those of session.rush
fn bench_mine(s: Service, mut list: Ints) {
    mut own = bytes_new(16)
    put_str(own, "session.rush")
    let file = tb(s.files, file_row(s, 1, own), SF_FILE()) - 1
    // The text of the caller stands behind that of the session
    mut to = 0
    for i in irange(0, list.n) {
        let at = s.f.ast.at.d[s.f.de.node.d[list.d[i]]]
        if file_of(s.f, at) == file && why_line(s, file, at - s.f.src.starts.d[file]) >= s.w.mine { list.d[to] = list.d[i] ; to += 1 }
    }
    list.n = to
}

// In a file of the project or of the session, not of the library
fn why_mine(s: Service, m: Ir, name: int) -> bool {
    mut t = bytes_new(64)
    put_name(t, m.names, name)
    return file_row(s, 1, t) >= 0
}
// What was expanded from the library costs where the author called it
fn why_home(s: Service, m: Ir, pos: int) -> int {
    mut p = pos
    for depth in irange(0, 64) {
        if p == 0 || pos_context(p) == 0 || why_mine(s, m, pos_file(p)) { break }
        p = m.at.d[2 * (pos_context(p) - 1)]
    }
    return if p != 0 && why_mine(s, m, pos_file(p)) { pos_within(p, 0) } else { pos_within(pos, 0) }
}
fn why_spot(s: Service, m: Ir, pos: int, mut o: Bytes) { why_row(s, m, pos_file(pos), pos_line(pos), o) }

// `for x in xs {` (geo.rush:3). The declarations of a session stand in one text that nobody has seen, so there the line says it alone
fn why_row(s: Service, m: Ir, file: int, line: int, mut o: Bytes) {
    mut t = bytes_new(64)
    put_name(t, m.names, file)
    let r = file_row(s, 1, t)
    if r < 0 { put_slice(o, t.d, 0, t.n) ; put(o, 58) ; put_int(o, line) ; return }
    mut text = bytes_new(1024)
    st_get(s.st, tb(s.files, r, SF_WORDS()), text)
    mut p = 0
    mut n = 1
    while n < line && p < text.n { if text.d[p] == 10 { n += 1 } ; p += 1 }
    while p < text.n && text.d[p] == 32 { p += 1 }
    mut z = p
    while z < text.n && text.d[z] != 10 { z += 1 }
    // A bench as the author wrote it
    mut own = bytes_new(128)
    while p < z {
        if run_is(text.d, p, z, "bench: ") && own.n == 6 { own.n = 0 ; put_str(own, "bench ") ; put(own, 34) ; p += 7 ; continue }
        if run_is(text.d, p, z, "incell.hold({ ") { p += 14 ; continue }
        if run_is(text.d, p, z, " }) }") && z - p == 5 { p += 3 ; continue }
        put(own, text.d[p])
        p += 1
    }
    put(o, 96) ; put_slice(o, own.d, 0, cut_at(own.d, 0, own.n, 80)) ; if own.n > 80 { put_str(o, "...") } ; put(o, 96)
    if name_eq(t, "session.rush") { return }
    put_str(o, " (") ; put_slice(o, t.d, 0, t.n) ; put(o, 58) ; put_int(o, line) ; put(o, 41)
}

// A bench whose work names this function, 0 = none
fn bench_for(s: Service, node: int) -> int {
    mut name = bytes_new(32)
    put_name(name, s.f.nm, s.f.ast.b.d[node])
    mut all = bytes_new(8)
    mut list = ints_new(8)
    benches_of(s, all, list)
    for i in irange(0, list.n) {
        let b = s.f.de.node.d[list.d[i]]
        mut t = bytes_new(256)
        let from = s.f.ast.at.d[dec(s.f.ast, b, R_BODY())]
        put_slice(t, s.f.src.text.d, from, s.f.ast.to.d[b] - from)
        if text_names(t, name) { return list.d[i] }
    }
    return 0
}

// Where the time of a bench goes: it runs for half a second, and a timer looks where the processor is
fn why_time(mut v: Worker, d: int, mut text: Bytes) {
    mut why = bytes_new(100)
    mut g = low_new(v.svc.f)
    mut o = obj_new()
    mut list = ints_new(4)
    ints_push(list, d)
    g.m.dense = 1
    if !measure_lower(v.svc, g, list, true, why) { return }
    if !whole_code(g, o, 1, why) { return }
    mut entry = 0
    for x in irange(0, g.s.ist.d.n) { if g.s.ist.kind.d[x] == IK_TEST() && g.s.ist.d.d[x] == d { entry = g.s.ist.name.d[x] } }
    mut l = link_new(v.svc.w.job.h)
    cell_names(v.svc.w.job.h, l)
    mut none = bytes_new(8)
    mut said = bytes_new(8)
    put_str(said, "{}")
    tell_needs(v, none, said)
    host_c(v.svc.w.job.h, "rt_cell_begin", 0, 0, 0, 0)
    mut im = image_load(v.svc.w.job.h, l, g.m, o, entry)
    if l.bad != 0 { return }
    host_c(v.svc.w.job.h, "rt_channel", 3, 0, 0, 0)
    let f = im.entry
    im.entry = host_named(v.svc.w.job.h, "rt_cell_repeat")
    mut c = ints_new(8)
    mut n = rounds_for(v, im, f, c)
    if n == 0 { return }
    n = min2(max2(n * 50, 1), 1000000000)
    if c.d[0] > 10000000 { n = max2(500000000 / max2(c.d[0] / max2(n / 50, 1), 1), 1) }
    host_c(v.svc.w.job.h, "rt_cell_profile", 500, 0, 0, 0)
    let good = bench_run(v, im, f, n, c)
    let at = host_c(v.svc.w.job.h, "rt_cell_profile", 0, 0, 0, 0)
    image_flush(v.svc.w.job.h, im)
    if !good || at == 0 { return }
    mut buf = i64_buf(8200)
    mut words = i64_buf(3)
    words[0] = host_addr_i(buf) ; words[1] = at ; words[2] = 65544
    host_copy(words)
    let total = min2(buf[0], 8192)
    if total < 20 { return }
    // Pairs: place, how often
    mut rows = ints_new(64)
    mut outside = 0
    for i in irange(0, total) {
        let off = buf[1 + i] - im.code
        mut place = 0
        if off >= 0 && off < o.text.n {
            let fun = row_at(o.funs.start, off + 1) - 1
            let row = row_at(o.lines.at, off + 1) - 1
            if fun >= 0 && row >= 0 { if o.lines.at.d[row] >= o.funs.start.d[fun] { place = why_home(v.svc, g.m, o.lines.pos.d[row]) } }
        }
        if place == 0 || !why_mine(v.svc, g.m, pos_file(place)) { outside += 1 ; continue }
        let key = pos_make(pos_file(place), pos_line(place), 0)
        mut found = false
        for k in irange(0, rows.n / 2) { if rows.d[2 * k] == key { rows.d[2 * k + 1] += 1 ; found = true } }
        if !found { ints_push(rows, key) ; ints_push(rows, 1) }
    }
    mut name = bytes_new(64)
    put_name(name, v.svc.f.nm, v.svc.f.ast.b.d[v.svc.f.de.node.d[d]])
    put_str(text, "the time of bench ") ; put(text, 34) ; put_plain(text, name.d, 7, max2(name.n - 7, 0)) ; put(text, 34) ; put(text, 58) ; put(text, 10)
    for turn in irange(0, 6) {
        mut best = 0 - 1
        for q in irange(0, rows.n / 2) { if best < 0 { best = q } else if rows.d[2 * q + 1] > rows.d[2 * best + 1] { best = q } }
        if best < 0 { break }
        if rows.d[2 * best + 1] * 100 < total * 3 { break }
        put_str(text, "  ") ; put_int(text, rows.d[2 * best + 1] * 100 / total) ; put_str(text, " % ")
        why_row(v.svc, g.m, pos_file(rows.d[2 * best]), pos_line(rows.d[2 * best]), text) ; put(text, 10)
        rows.d[2 * best + 1] = 0
    }
    if outside * 100 >= total * 3 { put_str(text, "  ") ; put_int(text, outside * 100 / total) ; put_str(text, " % in the runtime: memory, and what belongs to no line") ; put(text, 10) }
}

// ---- advice, only where the text of the loop shows that it fits ---------------------------------------------------------------
// The loop of the author that begins on this line, 0 = there is none: a call of the library is no loop of his
fn loop_node(s: Service, m: Ir, pos: int) -> int {
    mut t = bytes_new(64)
    put_name(t, m.names, pos_file(pos))
    let r = file_row(s, 1, t)
    if r < 0 { return 0 }
    let id = tb(s.files, r, SF_FILE()) - 1
    for n in irange(1, s.f.ast.k.n) {
        let k = s.f.ast.k.d[n]
        if k != N_FOR() && k != N_WHILE() && k != N_LOOP() { continue }
        if file_of(s.f, s.f.ast.at.d[n]) != id { continue }
        let at = s.f.ast.at.d[n] - s.f.src.starts.d[id]
        if why_line(s, id, at) != pos_line(pos) { continue }
        mut col = 1
        while at - col >= 0 { if s.f.src.text.d[s.f.src.starts.d[id] + at - col] == 10 { break } ; col += 1 }
        if col == pos_col(pos) { return n }
    }
    return 0
}

// Is there a node of kind k inside of the loop?
fn loop_has(s: Service, loop_: int, k: int) -> int {
    for n in irange(1, s.f.ast.k.n) {
        if s.f.ast.k.d[n] != k || n == loop_ { continue }
        if s.f.ast.at.d[n] >= s.f.ast.at.d[loop_] && s.f.ast.to.d[n] <= s.f.ast.to.d[loop_] { return n }
    }
    return 0
}
fn loop_divides(s: Service, loop_: int) -> bool {
    for n in irange(1, s.f.ast.k.n) {
        if s.f.ast.k.d[n] != N_BIN() || s.f.ast.at.d[n] < s.f.ast.at.d[loop_] || s.f.ast.to.d[n] > s.f.ast.to.d[loop_] { continue }
        if (s.f.ast.a.d[n] == OP_DIV() || s.f.ast.a.d[n] == OP_REM()) && is_int_ty(s.f.ast.ty.d[n]) { return true }
    }
    return false
}

fn hint_put(s: Service, m: Ir, no: int, pos: int, mut o: Bytes) {
    let n = loop_node(s, m, pos)
    if n == 0 { return }
    mut t = bytes_new(128)
    let ranged = s.f.ast.k.d[n] == N_FOR()
    if no == NO_EXITS() && (loop_has(s, n, N_BREAK()) != 0 || loop_has(s, n, N_RETURN()) != 0) { put_str(t, "two loops: one that finds the place, one that works up to it") }
    if no == NO_COUNT() && !ranged { put_str(t, "`for i in a..b` when the number of rounds can be computed before the loop") }
    if no == NO_CALL() && loop_divides(s, n) { put_str(t, "no division of integers in the loop: a shift for a power of two, a table for few values") }
    if no == NO_GUARD() && loop_has(s, n, N_IF()) != 0 && loop_has(s, n, N_ASSIGN()) != 0 && loop_has(s, n, N_BREAK()) == 0 && loop_has(s, n, N_RETURN()) == 0 { put_str(t, "the element read in front of the `if`, and one of two values chosen: `out[i] = if c { a } else { b }`") }
    if no == NO_ORDER() && loop_has(s, n, N_INDEX()) != 0 { put_str(t, "the result in a second list instead of the one that is read") }
    if no == NO_WATCH() { put_str(t, "elements of `i32`, or an `invariant` about the size of the sum") }
    if no == NO_LANES() { put_str(t, "`i32`, `u32` or `f32` when the numbers fit") }
    if no == NO_ADDRESS() { let x = loop_has(s, n, N_INDEX()) ; if x != 0 { if list_len(s.f.ast, s.f.ast.b.d[x]) > 1 { put_str(t, "the last index of the matrix in the innermost loop") } } }
    if t.n > 0 { put(o, 10) ; put_str(o, "  faster with: ") ; put_slice(o, t.d, 0, t.n) }
}

// `for s in 0..64 { for x in xs { if x.sensor == s ...` goes over the same data once for each s
fn hint_again(s: Service, m: Ir, pos: int, mut o: Bytes) {
    let own = loop_node(s, m, pos)
    if own == 0 { return }
    // The optimiser may have made one loop of both: those inside of it are looked at as well
    for n in irange(1, s.f.ast.k.n) {
        if s.f.ast.k.d[n] == N_FOR() && s.f.ast.at.d[n] >= s.f.ast.at.d[own] && s.f.ast.to.d[n] <= s.f.ast.to.d[own] { if again_put(s, n, o) { return } }
    }
}
fn again_put(s: Service, n: int, mut o: Bytes) -> bool {
    // The loop around it
    mut up = 0
    for k in irange(1, s.f.ast.k.n) {
        if s.f.ast.k.d[k] != N_FOR() || k == n || s.f.ast.at.d[k] >= s.f.ast.at.d[n] || s.f.ast.to.d[k] < s.f.ast.to.d[n] { continue }
        if up == 0 { up = k } else if s.f.ast.at.d[k] > s.f.ast.at.d[up] { up = k }
    }
    if up == 0 { return false }
    let pat = s.f.ast.a.d[up]
    if s.f.ast.k.d[pat] != P_BIND() || s.f.ast.k.d[s.f.ast.b.d[up]] != N_RANGE() { return false }
    mut name = bytes_new(32)
    put_name(name, s.f.nm, s.f.ast.a.d[pat])
    mut head = bytes_new(64)
    let seq = s.f.ast.b.d[n]
    put_slice(head, s.f.src.text.d, s.f.ast.at.d[seq], s.f.ast.to.d[seq] - s.f.ast.at.d[seq])
    if text_names(head, name) { return false }
    for q in irange(1, s.f.ast.k.n) {
        if s.f.ast.k.d[q] != N_BIN() || s.f.ast.at.d[q] < s.f.ast.at.d[seq] || s.f.ast.to.d[q] > s.f.ast.to.d[n] { continue }
        if s.f.ast.a.d[q] != OP_EQ() { continue }
        mut other = 0
        if node_is(s, s.f.ast.c.d[q], name) { other = s.f.ast.b.d[q] }
        if node_is(s, s.f.ast.b.d[q], name) { other = s.f.ast.c.d[q] }
        if other == 0 { continue }
        put(o, 10) ; put_str(o, "  this goes over `") ; put_slice(o, head.d, 0, head.n) ; put_str(o, "` again for each `") ; put_slice(o, name.d, 0, name.n) ; put_str(o, "` of `")
        let r = s.f.ast.b.d[up]
        put_flat(s, s.f.ast.at.d[r], s.f.ast.to.d[r], 60, o)
        put_str(o, "`: one pass with a list that is indexed by `") ; put_flat(s, s.f.ast.at.d[other], s.f.ast.to.d[other], 60, o) ; put_str(o, "` does the same")
        return true
    }
    return false
}
fn node_is(s: Service, n: int, name: Bytes) -> bool {
    if s.f.ast.k.d[n] != N_NAME() || s.f.ast.to.d[n] - s.f.ast.at.d[n] != name.n { return false }
    return same_run(s.f.src.text.d, s.f.ast.at.d[n], name.d, 0, name.n)
}

fn why_loops(s: Service, m: Ir, p: Opt, mut o: Bytes) {
    mut told = 0
    for own in irange(0, 2) {
        for i in irange(0, p.g.w.x.notes.n / VEC_NOTE()) {
            let at = why_home(s, m, p.g.w.x.notes.d[VEC_NOTE() * i + 1])
            // A loop is looked at several times: the last word counts
            mut again = false
            for k in irange(i + 1, p.g.w.x.notes.n / VEC_NOTE()) { if why_home(s, m, p.g.w.x.notes.d[VEC_NOTE() * k + 1]) == at { again = true } }
            if again || at == 0 || b2i(why_mine(s, m, pos_file(at))) == own { continue }
            told += 1
            if told > 16 { continue }
            put_str(o, "loop at ") ; why_spot(s, m, at, o)
            if own == 1 { put_str(o, " (library)") }
            let no = p.g.w.x.notes.d[VEC_NOTE() * i + 2]
            if no == 0 {
                put_str(o, ": vectors, ") ; put_int(o, p.g.w.x.notes.d[VEC_NOTE() * i + 3]) ; put_str(o, " rounds in one, ") ; put_int(o, p.g.w.x.notes.d[VEC_NOTE() * i + 4]) ; put_str(o, " of them at a time")
                if p.g.w.x.notes.d[VEC_NOTE() * i + 5] != 0 {
                    put_str(o, ". A group with an early exit runs again, one round after the other, up to the first exit")
                }
            } else {
                put_str(o, ": one round after the other, ") ; put_str(o, vec_reason(no))
                if own == 0 { hint_put(s, m, no, at, o) }
            }
            if own == 0 { hint_again(s, m, at, o) }
            put(o, 10)
        }
    }
    if told > 16 { put_int(o, told - 16) ; put_str(o, " more loops") ; put(o, 10) }
}

// The place of a check or of an instruction lies inside of a loop of the text
fn why_inside(s: Service, m: Ir, file: int, line: int) -> bool {
    mut t = bytes_new(64)
    put_name(t, m.names, file)
    let r = file_row(s, 1, t)
    if r < 0 { return false }
    let id = tb(s.files, r, SF_FILE()) - 1
    for n in irange(1, s.f.ast.k.n) {
        let k = s.f.ast.k.d[n]
        if k != N_FOR() && k != N_WHILE() && k != N_LOOP() { continue }
        if file_of(s.f, s.f.ast.at.d[n]) != id { continue }
        let base = s.f.src.starts.d[id]
        if why_line(s, id, s.f.ast.at.d[n] - base) <= line && why_line(s, id, s.f.ast.to.d[n] - base) >= line { return true }
    }
    return false
}
fn why_line(s: Service, file: int, at: int) -> int {
    mut n = 1
    for i in irange(s.f.src.starts.d[file], s.f.src.starts.d[file] + at) { if s.f.src.text.d[i] == 10 { n += 1 } }
    return n
}

// Checks that are still in the code, each once, those in loops first
fn why_checks(s: Service, m: Ir, mut o: Bytes) {
    mut seen = ints_new(64)
    for f in irange(0, m.fun.n) {
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                let op = m.ins.op[v]
                if op == O_TRAP() || op == O_CHKQC() || (m.ops.flags[op] & 160) == 160 {
                    let at = m.ins.x[v]
                    if at >= 0 && at < m.sites.kind.n {
                        mut twice = false
                        for i in irange(0, seen.n) { let q = seen.d[i] ; if m.sites.kind.d[q] == m.sites.kind.d[at] && m.sites.line.d[q] == m.sites.line.d[at] && m.sites.col.d[q] == m.sites.col.d[at] && m.sites.file.d[q] == m.sites.file.d[at] { twice = true } }
                        if !twice && why_mine(s, m, m.sites.file.d[at]) { ints_push(seen, at) }
                    }
                }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
    mut told = 0
    for turn in irange(0, 2) {
        for i2 in irange(0, seen.n) {
            let x = seen.d[i2]
            if b2i(why_inside(s, m, m.sites.file.d[x], m.sites.line.d[x])) == turn { continue }
            told += 1
            if told > 16 { continue }
            put_str(o, if turn == 0 { "check in a loop at " } else { "check at " })
            why_row(s, m, m.sites.file.d[x], m.sites.line.d[x], o)
            put_str(o, ": ") ; put_str(o, vm_kind_text(m.sites.kind.d[x])) ; put(o, 10)
        }
    }
    if told > 16 { put_int(o, told - 16) ; put_str(o, " more checks") ; put(o, 10) }
    if told > 0 { put_str(o, "  a check goes away when it is proved: the tool `prove` with mode goal says what is missing") ; put(o, 10) }
}

// Where memory is taken
fn why_memory(s: Service, m: Ir, mut o: Bytes) {
    mut seen = ints_new(64)
    for f in irange(0, m.fun.n) {
        mut b = m.fun.first[f]
        while b >= 0 {
            mut v = m.blk.first[b]
            while v >= 0 {
                let op = m.ins.op[v]
                if op == O_CALLX() || op == O_CALL() {
                    mut t = bytes_new(64)
                    put_name(t, m.names, m.ins.x[v])
                    if run_is(t.d, 0, t.n, "rt_region_more") || run_is(t.d, 0, t.n, "core.mem.grow") {
                        let at = why_home(s, m, m.ins.pos[v])
                        mut twice = at == 0 || !why_mine(s, m, pos_file(at))
                        for i in irange(0, seen.n) { if pos_line(seen.d[i]) == pos_line(at) && pos_file(seen.d[i]) == pos_file(at) { twice = true } }
                        if !twice { ints_push(seen, at) }
                    }
                }
                v = m.ins.nx[v]
            }
            b = m.blk.nx[b]
        }
    }
    for i2 in irange(0, min2(seen.n, 16)) {
        let inside = why_inside(s, m, pos_file(seen.d[i2]), pos_line(seen.d[i2]))
        put_str(o, if inside { "memory in a loop at " } else { "memory at " }) ; why_spot(s, m, seen.d[i2], o)
        if inside { memory_hint(s, m, seen.d[i2], o) }
        put(o, 10)
    }
}

// A container that is made anew in every round, or one that grows and could have had its size from the beginning
fn memory_hint(s: Service, m: Ir, pos: int, mut o: Bytes) {
    mut t = bytes_new(256)
    why_row(s, m, pos_file(pos), pos_line(pos), t)
    mut made = false
    mut grows = false
    mut sized = false
    for i in irange(0, t.n) {
        if run_is(t.d, i, t.n, "List<") || run_is(t.d, i, t.n, "Map<") || run_is(t.d, i, t.n, "Set<") || run_is(t.d, i, t.n, "= []") || run_is(t.d, i, t.n, "String(") { made = true }
        if run_is(t.d, i, t.n, ".push(") { grows = true }
        if run_is(t.d, i, t.n, "with_capacity") { sized = true }
    }
    if made { put(o, 10) ; put_str(o, "  faster with: made once in front of the loop and emptied with `clear()`") ; return }
    if !grows || sized { return }
    mut text = bytes_new(1024)
    mut own = bytes_new(64)
    put_name(own, m.names, pos_file(pos))
    let r = file_row(s, 1, own)
    if r < 0 { return }
    st_get(s.st, tb(s.files, r, SF_WORDS()), text)
    for k in irange(0, text.n) { if run_is(text.d, k, text.n, "with_capacity") { return } }
    put(o, 10) ; put_str(o, "  faster with: `with_capacity(n)` where the list is made, when its size is known")
}

// ---- what an edit has made more expensive ----------------------------------------------------------------------------------------
// For each function in these files that has no type parameters a line `name checks places-of-memory loops-without-vectors`: what stands in its
// machine code. False: the project cannot be lowered
fn cost_lines(mut s: Service, rows: Ints, mut o: Bytes) -> bool {
    mut list = ints_new(32)
    mut names = bytes_new(256)
    mut w = ints_new(8)
    ints_fill(w, 6, 0)
    while walk_next(s, w) {
        mut mine = false
        for i in irange(0, rows.n) { if rows.d[i] == w.d[3] { mine = true } }
        let d = w.d[5]
        if !mine || s.f.ast.k.d[d] != D_FN() || list.n >= 64 { continue }
        if list_len(s.f.ast, dec(s.f.ast, d, R_GENS())) > 0 || dec(s.f.ast, d, R_BODY()) == 0 { continue }
        if w.d[4] != 0 { if list_len(s.f.ast, dec(s.f.ast, w.d[4], R_GENS())) > 0 || s.f.ast.k.d[w.d[4]] == D_TRAIT() { continue } }
        ints_push(list, rnum(s.f.ast.rf.d[d]))
        put_def(s, w.d[3], w.d[4], d, names) ; put(names, 10)
    }
    if list.n == 0 { return true }
    mut g = low_new(s.f)
    mut why = bytes_new(64)
    if !measure_lower(s, g, list, false, why) { return false }
    mut p = opt_new()
    opt_run(g.m, p, 1)
    if g.m.bad != 0 { return false }
    mut from = 0
    mut n = 0
    for i2 in irange(0, names.n) {
        if names.d[i2] != 10 { continue }
        mut f = 0 - 1
        for x in irange(0, g.s.ist.d.n) { if g.s.ist.d.d[x] == list.d[n] && g.s.ist.kind.d[x] == IK_FN() { f = fun_find(g.m, g.s.ist.name.d[x]) } }
        n += 1
        if f >= 0 {
            put_slice(o, names.d, from, i2 - from)
            put(o, 32) ; put_int(o, body_counts(g.m, f, true)) ; put(o, 32) ; put_int(o, body_counts(g.m, f, false))
            mut slow = 0
            for q in irange(0, p.g.w.x.notes.n / VEC_NOTE()) {
                if p.g.w.x.notes.d[VEC_NOTE() * q] != f || p.g.w.x.notes.d[VEC_NOTE() * q + 2] == 0 { continue }
                mut again = false
                for q2 in irange(q + 1, p.g.w.x.notes.n / VEC_NOTE()) { if p.g.w.x.notes.d[VEC_NOTE() * q2] == f && p.g.w.x.notes.d[VEC_NOTE() * q2 + 1] == p.g.w.x.notes.d[VEC_NOTE() * q + 1] { again = true } }
                if !again { slow += 1 }
            }
            put(o, 32) ; put_int(o, slow) ; put(o, 10)
        }
        from = i2 + 1
    }
    return true
}
// Checks, or calls that take memory, in the code of a function
fn body_counts(m: Ir, f: int, checks: bool) -> int {
    mut n = 0
    mut seen = ints_new(16)
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 {
            let op = m.ins.op[v]
            if checks && (op == O_TRAP() || op == O_CHKQC() || (m.ops.flags[op] & 160) == 160) {
                mut twice = false
                for i in irange(0, seen.n) { if seen.d[i] == m.ins.x[v] { twice = true } }
                if !twice { ints_push(seen, m.ins.x[v]) ; n += 1 }
            }
            if !checks && (op == O_CALLX() || op == O_CALL()) {
                mut t = bytes_new(64)
                put_name(t, m.names, m.ins.x[v])
                if run_is(t.d, 0, t.n, "rt_region_more") || run_is(t.d, 0, t.n, "core.mem.grow") { n += 1 }
            }
            v = m.ins.nx[v]
        }
        b = m.blk.nx[b]
    }
    return n
}

// The functions that were there before and cost more now. The project is as it was afterwards
fn costs_put(mut v: Worker, mut olds: Ints, touched: Ints) {
    mut now = bytes_new(256)
    if !cost_lines(v.svc, touched, now) || now.n == 0 { v.svc.w.used = true ; project_types(v.svc) ; return }
    mut before = bytes_new(256)
    texts_swap(v.svc, olds)
    let good = project_types(v.svc) && cost_lines(v.svc, touched, before)
    texts_swap(v.svc, olds)
    project_types(v.svc)
    if !good { return }
    mut o = bytes_new(256)
    mut n = 0
    mut from = 0
    for i in irange(0, now.n) {
        if now.d[i] != 10 { continue }
        mut z = from
        while now.d[z] != 32 { z += 1 }
        mut p = 0
        while p < before.n {
            mut e = p
            while before.d[e] != 10 { e += 1 }
            if z - from < e - p && same_run(before.d, p, now.d, from, z - from) && before.d[p + z - from] == 32 {
                mut t = bytes_new(100)
                cost_more(t, "checks", cost_at(before, p, 1), cost_at(now, from, 1))
                cost_more(t, "places that take memory", cost_at(before, p, 2), cost_at(now, from, 2))
                cost_more(t, "loops without vectors", cost_at(before, p, 3), cost_at(now, from, 3))
                if t.n > 0 && n < 20 {
                    mut line = bytes_new(128)
                    put_slice(line, now.d, from, z - from) ; put_str(line, ": ") ; put_slice(line, t.d, 0, t.n)
                    if n == 0 { j_key(v.o, "costs") ; j_arr(v.o) }
                    j_all(v.o, line)
                    n += 1
                }
            }
            p = e + 1
        }
        from = i + 1
    }
    if n > 0 { j_shut(v.o) }
}
fn cost_at(b: Bytes, from: int, k: int) -> int {
    mut p = from
    for i in irange(0, k) { while b.d[p] != 32 { p += 1 } ; p += 1 }
    return inside_number(b, p)
}
fn cost_more(mut o: Bytes, what: str, was: int, now: int) {
    if now <= was { return }
    if o.n > 0 { put_str(o, ", ") }
    put_str(o, what) ; put(o, 32) ; put_int(o, was) ; put_str(o, " -> ") ; put_int(o, now)
}

// ---- dev.outline, dev.allocs --------------------------------------------------------------------------------------------------------
// The definitions of a file of the project, or of all, with their signatures and first lines of documentation
fn svc_outline(mut v: Worker, args: int) {
    svc_ready(v)
    mut path = bytes_new(64)
    js_text(v.j, js_get(v.j, args, "path"), path)
    if path.n > 0 && source_end(path.d, 0, path.n) == 0 {
        let p = svc_path(v.svc, path)
        path.n = 0
        put_slice(path, p.d, 0, p.n)
    }
    let row = if path.n > 0 { file_row(v.svc, 1, path) } else { 0 - 1 }
    mut o = bytes_new(1024)
    if path.n > 0 && row < 0 { put_str(o, "No file of the project has this path.") } else {
        mut w = ints_new(8)
        ints_fill(w, 6, 0)
        while walk_next(v.svc, w) {
            if tb(v.svc.files, w.d[3], 0) != 1 || (row >= 0 && w.d[3] != row) || o.n > 14000 { continue }
            put_def(v.svc, w.d[3], w.d[4], w.d[5], o) ; put_str(o, ": ")
            put_sig(v.svc, w.d[4], w.d[5], o)
            mut doc = bytes_new(100)
            put_doc(v.svc, w.d[5], true, doc)
            if doc.n > 0 { put_str(o, "  // ") ; put_slice(o, doc.d, 0, cut_at(doc.d, 0, doc.n, 120)) }
            put(o, 10)
        }
        if o.n == 0 { put_str(o, "There are no definitions.") }
    }
    j_obj(v.o)
    j_kall(v.o, "text", o)
    j_end(v.o)
}
