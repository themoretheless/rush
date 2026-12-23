// The rest of play.r: what goes through the door, cells, tests.

// ---- functions with a path -----------------------------------------------------------------------------
fn play_text(v: Worker, h: int, i: int, mut o: Bytes) {
    if i < v.svc.ev.ln.d[h] { let at = v.svc.ev.ls.d[h] + i * 2 ; put_value(v.svc.ev, v.svc.ev.lk.d[at], v.svc.ev.lk.d[at + 1], 0, o) }
}
fn play_int(v: Worker, h: int, i: int) -> int {
    if i < v.svc.ev.ln.d[h] { return v.svc.ev.lk.d[v.svc.ev.ls.d[h] + i * 2 + 1] }
    return 0
}

// The door said no: an error value with its name and sentence
fn give_refusal(mut v: Worker) {
    mut t = bytes_new(128)
    answer_field(v, 0, t)
    put_str(t, ": ")
    answer_field(v, 1, t)
    let h = text_new(v.svc.ev, t.d, 0, t.n)
    give(v, 6, h)
}
fn door_ask(mut v: Worker, q: Bytes) -> bool {
    if ask_door(v, q) { return true }
    give_refusal(v)
    return false
}
fn ask2(op: str, a: Bytes) -> Bytes {
    mut q = bytes_new(a.n + 16)
    put_str(q, op) ; put(q, 0) ; put_slice(q, a.d, 0, a.n)
    return q
}

fn call_path(mut v: Worker, n: int, path: Bytes, args: int, h: int) {
    mut a = bytes_new(128)
    mut b = bytes_new(128)
    play_text(v, h, 0, a)
    play_text(v, h, 1, b)
    if run_is(path.d, 0, path.n, "fs.") { call_fs(v, n, path, a, b) ; return }
    if run_is(path.d, 0, path.n, "mcp.") || run_is(path.d, 0, path.n, "dev.") { call_remote(v, n, path, args, h) ; return }
    if run_is(path.d, 0, path.n, "probe.") { probe_call(v, n, path, h) ; return }
    if name_eq(path, "env.get") {
        if door_ask(v, ask2("env", a)) { mut t = bytes_new(64) ; answer_field(v, 1, t) ; give_text(v, t) }
        return
    }
    if name_eq(path, "time.sleep") { print_flush(v) ; sysi(v.s, C_POLL(), 0, 0, play_int(v, h, 0), 0) ; give(v, 0, 0) ; return }
    if name_eq(path, "time.now") { let t = now_ns(v.s) / 1000 ; give(v, 1, t) ; return }
    if name_eq(path, "net.talk") || name_eq(path, "net.connect") { call_net(v, a, b, h, name_eq(path, "net.talk")) ; return }
    if name_eq(path, "proc.run") { call_proc(v, h) ; return }
    play_trap(v, n, "name", "there is no function `")
    put_slice(v.svc.ev.msg, path.d, 0, path.n) ; put(v.svc.ev.msg, 96)
}

fn call_fs(mut v: Worker, n: int, path: Bytes, a: Bytes, b: Bytes) {
    mut q = bytes_new(128)
    if name_eq(path, "fs.read_text") {
        put_str(q, "open") ; put(q, 0) ; put_str(q, "r") ; put(q, 0) ; put_slice(q, a.d, 0, a.n)
        if !door_ask(v, q) { return }
        let fd = v.got.d[0]
        mut t = bytes_new(4096)
        fd_all(v.s, fd, 268435456, t)
        fd_close(v.s, fd)
        give_text(v, t)
        return
    }
    if name_eq(path, "fs.append_text") || name_eq(path, "fs.create") {
        put_str(q, "open") ; put(q, 0)
        if name_eq(path, "fs.append_text") { put_str(q, "a") } else { put_str(q, "x") }
        put(q, 0) ; put_slice(q, a.d, 0, a.n)
        if !door_ask(v, q) { return }
        let fd = v.got.d[0]
        fd_write_all(v.s, fd, b.d, 0, b.n)
        fd_close(v.s, fd)
        give(v, 0, 0)
        return
    }
    if name_eq(path, "fs.write_text") {
        if !door_ask(v, ask2("replace", a)) { return }
        let fd = v.got.d[0]
        mut id = bytes_new(16)
        answer_field(v, 1, id)
        fd_write_all(v.s, fd, b.d, 0, b.n)
        fd_close(v.s, fd)
        if door_ask(v, ask2("commit", id)) { give(v, 0, 0) }
        return
    }
    if name_eq(path, "fs.temp_dir") { if door_ask(v, ask2("temp", b)) { mut t = bytes_new(64) ; answer_field(v, 1, t) ; give_text(v, t) } ; return }
    // The library gives values of type Entry here; the stand-in gives the fields of the answer as texts
    if name_eq(path, "fs.read_dir") || name_eq(path, "fs.metadata") {
        if name_eq(path, "fs.read_dir") { put_str(q, "list") } else { put_str(q, "stat") }
        put(q, 0) ; put_slice(q, a.d, 0, a.n)
        if !door_ask(v, q) { return }
        let l = list_new(v.svc.ev, 8)
        for i in irange(1, 100000) {
            mut t = bytes_new(64)
            answer_field(v, i, t)
            if t.n == 0 { break }
            let x = text_new(v.svc.ev, t.d, 0, t.n)
            list_push(v.svc.ev, l, 3, x)
        }
        give(v, 4, l)
        return
    }
    mut known = false
    if name_eq(path, "fs.remove") { put_str(q, "remove") ; known = true }
    if name_eq(path, "fs.create_dir") { put_str(q, "mkdir") ; known = true }
    if name_eq(path, "fs.rename") { put_str(q, "rename") ; known = true }
    if name_eq(path, "fs.mmap") { put_str(q, "map") ; known = true }
    if !known { play_trap(v, n, "name", "there is no such function in fs") ; return }
    put(q, 0) ; put_slice(q, a.d, 0, a.n)
    if name_eq(path, "fs.rename") { put(q, 0) ; put_slice(q, b.d, 0, b.n) }
    if !door_ask(v, q) { return }
    for i in irange(0, v.got.n) { fd_close(v.s, v.got.d[i]) }
    give(v, 0, 0)
}

// Connects, sends the third argument, returns everything that comes back
fn call_net(mut v: Worker, host: Bytes, port: Bytes, h: int, talk: bool) {
    mut q = bytes_new(64)
    put_str(q, "connect") ; put(q, 0) ; put_slice(q, host.d, 0, host.n) ; put(q, 0) ; put_slice(q, port.d, 0, port.n)
    if !door_ask(v, q) { return }
    let fd = v.got.d[0]
    if !talk { give(v, 1, fd) ; return }
    mut t = bytes_new(1024)
    play_text(v, h, 2, t)
    fd_write_all(v.s, fd, t.d, 0, t.n)
    t.n = 0
    fd_all(v.s, fd, 16777216, t)
    fd_close(v.s, fd)
    give_text(v, t)
}

// Runs a program and returns what it printed
fn call_proc(mut v: Worker, h: int) {
    mut q = bytes_new(128)
    put_str(q, "spawn") ; put(q, 0)
    play_text(v, h, 0, q) ; put(q, 0)
    for i in irange(1, v.svc.ev.ln.d[h]) { put(q, 0) ; play_text(v, h, i, q) }
    if !door_ask(v, q) { return }
    if v.got.n != 4 { give(v, 5, 0) ; return }
    let fin = v.got.d[0]
    let fout = v.got.d[1]
    let ferr = v.got.d[2]
    let fend = v.got.d[3]
    fd_close(v.s, fin)
    mut t = bytes_new(1024)
    fd_all(v.s, fout, 16777216, t)
    fd_close(v.s, fout)
    fd_close(v.s, ferr)
    later_frame(v, fend)
    fd_close(v.s, fend)
    give_text(v, t)
}

// mcp.SERVER.TOOL(name: value) and dev.NAME(name: value): the arguments as JSON
fn call_remote(mut v: Worker, n: int, path: Bytes, args: int, h: int) {
    mut q = bytes_new(256)
    mut dots = 0
    // mcp.SERVER.TOOL has three parts, dev.session.undo two
    mut most = 2
    if run_is(path.d, 0, path.n, "dev.") { most = 1 }
    for i in irange(0, path.n) { if path.d[i] == 46 && dots < most { put(q, 0) ; dots += 1 } else { put(q, path.d[i]) } }
    put(q, 0)
    mut j = bytes_new(256)
    j_obj(j)
    for i in irange(0, list_len(v.svc.f.ast, args)) {
        let name = v.svc.f.ast.b.d[list_at(v.svc.f.ast, args, i)]
        mut k = bytes_new(32)
        if name != 0 { put_name(k, v.svc.f.nm, name) } else {
            if name_eq(path, "dev.search") { put_str(k, "query") } else { if name_eq(path, "dev.job") { put_str(k, "id") } else { put_str(k, "code") } }
        }
        j_sep(j)
        j_quote(j, k.d, 0, k.n) ; put(j, 58)
        let at = v.svc.ev.ls.d[h] + i * 2
        j_value(v.svc.ev, v.svc.ev.lk.d[at], v.svc.ev.lk.d[at + 1], j)
    }
    j_end(j)
    put_slice(q, j.d, 0, j.n)
    print_flush(v)
    if !door_ask(v, q) { return }
    mut t = bytes_new(256)
    answer_field(v, 1, t)
    // A text comes as JSON; other values stay as they are, this evaluator knows no structures
    if t.n > 1 {
        if t.d[0] == 34 { if json_load(v.q, t.d, 0, t.n) { t.n = 0 ; js_text(v.q, 0, t) } }
    }
    give_text(v, t)
}

// ---- what a cell will open ------------------------------------------------------------------------------------------
// Walks over a body and the functions it calls; a place that is written as a constant becomes a right. Arguments that are computed
// are left out: the cell has to name them with `uses`
fn needs_of(mut v: Worker, n: int, depth: int) {
    if n == 0 || depth > 200 { return }
    if v.svc.f.ast.k.d[n] == N_CALL() { needs_call(v, n, depth) }
    mut w = ints_new(16)
    kids(v.svc.f.ast, w, n)
    for i in irange(0, w.n) { needs_of(v, w.d[i], depth + 1) }
}

fn needs_call(mut v: Worker, n: int, depth: int) {
    let a = v.svc.f.ast.a.d[n]
    let args = v.svc.f.ast.b.d[n]
    if v.svc.f.ast.k.d[a] == N_NAME() {
        let d = fn_find(v.svc, v.svc.f.ast.a.d[a])
        if d == 0 { return }
        for i in irange(0, v.svc.ev.seen.n) { if v.svc.ev.seen.d[i] == d { return } }
        ints_push(v.svc.ev.seen, d)
        needs_of(v, dec(v.svc.f.ast, d, R_BODY()), depth + 1)
        return
    }
    mut path = bytes_new(32)
    if !play_callee(v, a, path) { return }
    mut right = bytes_new(64)
    mut need = 1
    if name_eq(path, "fs.read_text") || name_eq(path, "fs.read_dir") || name_eq(path, "fs.metadata") || name_eq(path, "fs.mmap") { put_str(right, "fs.read:") }
    if name_eq(path, "fs.write_text") || name_eq(path, "fs.append_text") || name_eq(path, "fs.create") || name_eq(path, "fs.remove") || name_eq(path, "fs.create_dir") { put_str(right, "fs.write:") }
    if name_eq(path, "env.get") { put_str(right, "env:") }
    if name_eq(path, "proc.run") { put_str(right, "proc:") }
    if name_eq(path, "net.talk") || name_eq(path, "net.connect") { put_str(right, "net:") ; need = 2 }
    if run_is(path.d, 0, path.n, "mcp.") { put_str(right, "mcp:") ; put_slice(right, path.d, 4, path.n - 4) ; need = 0 }
    if name_eq(path, "dev.edit") || name_eq(path, "dev.undo") || name_eq(path, "dev.fmt") { put_str(right, "edit") ; need = 0 }
    if right.n == 0 { return }
    for i in irange(0, need) {
        if i >= list_len(v.svc.f.ast, args) { return }
        let x = v.svc.f.ast.a.d[list_at(v.svc.f.ast, args, i)]
        if i > 0 { put(right, 58) }
        if v.svc.f.ast.k.d[x] == N_STR() { put_slice(right, v.svc.f.src.lits.d, v.svc.f.ast.a.d[x], v.svc.f.ast.b.d[x]) } else {
            if v.svc.f.ast.k.d[x] == N_INT() { put_int(right, v.svc.f.ast.a.d[x]) } else { return }
        }
    }
    need_line(v, right, n)
}

fn need_line(mut v: Worker, right: Bytes, n: int) {
    j_obj(v.svc.ev.needs)
    j_kall(v.svc.ev.needs, "right", right)
    mut why = bytes_new(64)
    put_spot(v.svc, v.svc.f.ast.at.d[n], why)
    j_kall(v.svc.ev.needs, "why", why)
    j_end(v.svc.ev.needs)
}

// uses fs.write("out/"), net("host", 80) in the first line
fn needs_uses(mut v: Worker, clause: int) {
    let list = v.svc.f.ast.c.d[clause]
    for i in irange(0, list_len(v.svc.f.ast, list)) {
        let e = list_at(v.svc.f.ast, list, i)
        mut right = bytes_new(64)
        mut head = e
        if v.svc.f.ast.k.d[e] == N_CALL() { head = v.svc.f.ast.a.d[e] }
        for c in irange(v.svc.f.ast.at.d[head], v.svc.f.ast.to.d[head]) { put(right, v.svc.f.src.text.d[c]) }
        if v.svc.f.ast.k.d[e] == N_CALL() {
            let args = v.svc.f.ast.b.d[e]
            for k in irange(0, list_len(v.svc.f.ast, args)) {
                let x = v.svc.f.ast.a.d[list_at(v.svc.f.ast, args, k)]
                put(right, 58)
                if v.svc.f.ast.k.d[x] == N_STR() { put_slice(right, v.svc.f.src.lits.d, v.svc.f.ast.a.d[x], v.svc.f.ast.b.d[x]) }
                if v.svc.f.ast.k.d[x] == N_INT() { put_int(right, v.svc.f.ast.a.d[x]) }
            }
        }
        mut word = bytes_new(8)
        put_str(word, "uses")
        need_line(v, right, e)
    }
}

// ---- a cell -------------------------------------------------------------------------------------------------------------
fn svc_run(mut v: Worker, args: int) {
    let t0 = now_ns(v.s)
    svc_ready(v)
    v.svc.input.n = 0
    js_text(v.j, js_get(v.j, args, "input"), v.svc.input)
    v.svc.code.n = 0
    js_text(v.j, js_get(v.j, args, "code"), v.svc.code)
    if v.svc.w.real && !cell_plays(v.svc.code) { real_run(v, args) ; return }
    let was = v.svc.w.real
    v.svc.w.real = false
    svc_play(v, args, t0)
    v.svc.w.real = was
}
fn svc_play(mut v: Worker, args: int, t0: int) {
    mut name = bytes_new(16)
    put_str(name, "cell")
    let list = code_chosen(v.svc, v.j, args, name, true, false)
    if list < 0 { j_obj(v.o) ; j_kstr(v.o, "status", "rejected") ; j_kint(v.o, "note", 1) ; j_end(v.o) ; return }
    if count_errors(v.svc.f) > 0 { fixes_try(v.svc, name, true) ; cell_rejected(v) ; return }
    let old = v.svc.ev.fns.n
    mut script = 0
    v.svc.ev.needs.n = 0
    v.svc.ev.seen.n = 0
    for i in irange(0, list_len(v.svc.f.ast, list)) {
        let d = list_at(v.svc.f.ast, list, i)
        let k = v.svc.f.ast.k.d[d]
        if k == D_CLAUSE() { needs_uses(v, d) }
        if k == D_FN() { if dec_has(v.svc.f.ast, d, RF_SCRIPT()) { script = d } else { ints_push(v.svc.ev.fns, d) } }
    }
    mut body = 0
    if script != 0 { body = dec(v.svc.f.ast, script, R_BODY()) ; needs_of(v, body, 0) }
    let t1 = now_ns(v.s)
    mut m = bytes_new(v.svc.ev.needs.n)
    put_slice(m, v.svc.ev.needs.d, 0, v.svc.ev.needs.n)
    mut said = bytes_new(256)
    j_obj(said)
    if v.svc.fixed.n > 0 { j_key(said, "fixed") ; repairs_put(v.svc, said) ; j_kall(said, "code", v.svc.code) }
    j_end(said)
    tell_needs(v, m, said)
    let t2 = now_ns(v.s)
    v.svc.ev.flow = 0
    v.svc.ev.depth = 0
    v.svc.ev.base = 0
    if body != 0 { eval_cell(v, body) } else { give(v, 0, 0) }
    let t3 = now_ns(v.s)
    if v.svc.ev.flow == 4 || v.svc.ev.flow == 5 { v.svc.ev.fns.n = old }
    cell_answer(v, (t1 - t0) / 1000, (t3 - t2) / 1000)
}

// Like a block, but its names stay for the next cell
fn eval_cell(mut v: Worker, n: int) {
    let list = v.svc.f.ast.a.d[n]
    let last = v.svc.f.ast.b.d[n]
    give(v, 0, 0)
    for i in irange(0, list_len(v.svc.f.ast, list)) {
        if v.svc.ev.flow != 0 { return }
        eval(v, list_at(v.svc.f.ast, list, i))
    }
    if v.svc.ev.flow == 0 { if last != 0 { eval(v, last) } else { give(v, 0, 0) } }
}

fn cell_rejected(mut v: Worker) {
    j_obj(v.o)
    j_kstr(v.o, "status", "rejected")
    j_key(v.o, "diags")
    put_diags(v.svc, 0, 0, v.o)
    if v.svc.fixed.n > 0 { j_key(v.o, "fixed") ; repairs_put(v.svc, v.o) ; if v.svc.f.src.was.n == 0 { j_kint(v.o, "note", 2) } }
    j_end(v.o)
}

fn cell_answer(mut v: Worker, compile: int, run: int) {
    let e = v.svc.ev.flow
    j_obj(v.o)
    if e == 4 || e == 5 {
        j_kstr(v.o, "status", "trap")
        j_key(v.o, "trap")
        j_obj(v.o)
        if e == 5 { j_kstr(v.o, "kind", "error") } else { j_kall(v.o, "kind", v.svc.ev.kind) }
        mut at = bytes_new(32)
        put_str(at, "cell:")
        put_author(v.svc, v.svc.f.ast.at.d[v.svc.ev.at] - v.svc.f.src.starts.d[file_of(v.svc.f, v.svc.f.ast.at.d[v.svc.ev.at])], at)
        j_kall(v.o, "at", at)
        if e == 5 { mut t = bytes_new(64) ; if v.svc.ev.k == 6 { get_text(v.svc.ev, v.svc.ev.p, t) } else { put_str(t, "there is no value") } ; j_kall(v.o, "msg", t) } else { j_kall(v.o, "msg", v.svc.ev.msg) }
        j_end(v.o)
    } else {
        j_kstr(v.o, "status", "ok")
        if v.svc.ev.k != 0 {
            j_key(v.o, "value")
            j_value(v.svc.ev, v.svc.ev.k, v.svc.ev.p, v.o)
            mut t = bytes_new(32)
            put_value_type(v.svc.ev, v.svc.ev.k, v.svc.ev.p, t)
            j_kall(v.o, "type", t)
        }
    }
    j_key(v.o, "cost")
    j_obj(v.o)
    j_kint(v.o, "compile_us", compile)
    j_kint(v.o, "run_us", run)
    j_end(v.o)
    j_end(v.o)
}

// ---- tests ------------------------------------------------------------------------------------------------------------------
fn svc_test(mut v: Worker, args: int) {
    let t0 = now_ns(v.s)
    svc_ready(v)
    mut only = bytes_new(32)
    js_text(v.j, js_get(v.j, args, "only"), only)
    if name_eq(only, "all") || name_eq(only, "failed") { only.n = 0 }
    if only.n > 1 { if only.d[only.n - 1] == 42 { only.n -= 1 ; if only.d[only.n - 1] == 46 { only.n -= 1 } } }
    if v.svc.w.real { real_test(v, only) ; return }
    if count_errors(v.svc.f) > 0 {
        j_obj(v.o)
        j_kstr(v.o, "status", "rejected") ; j_kint(v.o, "passed", 0) ; j_kint(v.o, "failed", 0) ; j_kint(v.o, "skipped", 0)
        j_key(v.o, "fails") ; j_arr(v.o) ; j_shut(v.o)
        j_key(v.o, "diags") ; put_diags(v.svc, 0, 0, v.o)
        j_end(v.o)
        return
    }
    mut none = bytes_new(8)
    mut said = bytes_new(8)
    put_str(said, "{}")
    tell_needs(v, none, said)
    let t1 = now_ns(v.s)
    mut fails = bytes_new(256)
    j_arr(fails)
    mut passed = 0
    mut failed = 0
    mut w = ints_new(8)
    mut t = bytes_new(64)
    walk_start(w)
    while walk_next(v.svc, w) {
        let d = w.d[5]
        if v.svc.f.ast.k.d[d] != D_TEST() || tb(v.svc.files, w.d[3], 0) != 1 { continue }
        t.n = 0
        put_def(v.svc, w.d[3], 0, d, t)
        if only.n > 0 { if !low_find(t, 0, only, 0, only.n) { continue } }
        v.svc.ev.flow = 0
        v.svc.ev.depth = 0
        v.svc.ev.base = v.svc.ev.names.n
        eval(v, dec(v.svc.f.ast, d, R_BODY()))
        if v.svc.ev.flow == 0 || v.svc.ev.flow == 3 { passed += 1 } else {
            failed += 1
            j_obj(fails)
            j_kall(fails, "name", t)
            t.n = 0
            put_spot(v.svc, v.svc.f.ast.at.d[v.svc.ev.at], t)
            j_kall(fails, "at", t)
            if v.svc.ev.flow == 5 { j_kstr(fails, "msg", "the test ended with an error") } else { j_kall(fails, "msg", v.svc.ev.msg) }
            j_end(fails)
        }
    }
    j_shut(fails)
    let t2 = now_ns(v.s)
    j_obj(v.o)
    if failed == 0 { j_kstr(v.o, "status", "pass") } else { j_kstr(v.o, "status", "fail") }
    j_kint(v.o, "passed", passed)
    j_kint(v.o, "failed", failed)
    j_kint(v.o, "skipped", 0)
    j_key(v.o, "fails")
    put_slice(v.o, fails.d, 0, fails.n)
    j_key(v.o, "cost")
    j_obj(v.o)
    j_kint(v.o, "compile_us", (t1 - t0) / 1000)
    j_kint(v.o, "run_us", (t2 - t1) / 1000)
    j_end(v.o)
    if passed + failed == 0 { j_kint(v.o, "note", 3) }
    j_end(v.o)
}
