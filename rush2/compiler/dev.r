// Functions of the toolchain that a cell calls (dev.*), and the same functions on the command line.
// dev.check(code: "...") from a cell is the tool `check`: the same arguments, the same answer, as JSON.

// dev NAME JSON
fn dev_call(mut sv: Server, q: Ask) {
    mut name = bytes_new(32)
    mut json = bytes_new(256)
    ask_put(q, 1, name)
    ask_put(q, 2, json)
    if tb(sv.run, q.u, U_TOOL()) != T_RUN() { door_no(sv, q, "Denied", "only cells of `run` call functions of the toolchain", 1) ; return }
    if name.n == 0 || name.n > 60 || json.n > 1048576 { door_no(sv, q, "Invalid", "the name or the arguments are too long", 22) ; return }
    if !json_load(sv.a, json.d, 0, json.n) { door_no(sv, q, "Invalid", "the arguments are no JSON", 22) ; return }
    if js_kind(sv.a, 0) != 7 { door_no(sv, q, "Invalid", "the arguments are no object", 22) ; return }
    let writes = name_eq(name, "edit") || name_eq(name, "undo") || name_eq(name, "fmt") || name_eq(name, "rename")
    if writes {
        mut wish = bytes_new(8)
        put_str(wish, "edit")
        if !door_granted(sv, q.u, wish) { door_denied(sv, q, wish) ; return }
        if !door_bounds(sv, q, wish) { return }
    }
    mut o = bytes_new(256)
    if dev_now(sv, q, name, o) { let at = door_ok(sv) ; put(sv.t, 0) ; put_slice(sv.t, o.d, 0, o.n) ; door_send(sv, q.w, at) ; return }
    if name_eq(name, "job") { dev_job(sv, q) ; return }
    if name_eq(name, "bench") || name_eq(name, "why") || name_eq(name, "allocs") || name_eq(name, "outline") { dev_measure(sv, q, name) ; return }
    let tool = dev_tool(name)
    if tool == 0 {
        o.n = 0
        put_str(o, "there is no function dev.") ; put_plain(o, name.d, 0, name.n) ; put_str(o, " in this build; `search` with scope dev lists what there is")
        door_not(sv, q, "NotFound", o, 2)
        return
    }
    // As if the client had called the tool; the answer goes to the cell
    let h = help_new(sv, q.u, 5, name)
    tb_set(sv.hp, h, H_T0(), sv.now + 600000000000)
    if !help_later(sv, q, h) { return }
    st_clear(sv.st, sv.net.id)
    st_add(sv.st, sv.net.id, name)
    o.n = 0
    j_obj(o)
    j_key(o, "name") ; dev_tool_name(tool, o)
    j_key(o, "arguments")
    let fmt = name_eq(name, "fmt")
    if name_eq(name, "rename") {
        j_obj(o)
        j_key(o, "edits") ; j_arr(o) ; j_obj(o)
        j_kstr(o, "op", "rename")
        j_key(o, "target") ; js_write(sv.a, js_get(sv.a, 0, "name"), o)
        j_key(o, "text") ; js_write(sv.a, js_get(sv.a, 0, "to"), o)
        j_end(o) ; j_shut(o) ; j_end(o)
    } else if fmt || name_eq(name, "undo") {
        // dev.undo(rev: "...") and dev.fmt("a.rush") are edits
        mut of = js_get(sv.a, 0, "path")
        if of < 0 { of = js_get(sv.a, 0, "code") }
        if !fmt { of = js_get(sv.a, 0, "rev") }
        j_obj(o)
        j_key(o, "edits") ; j_arr(o) ; j_obj(o)
        if fmt { j_kstr(o, "op", "fmt") } else { j_kstr(o, "op", "undo") }
        j_key(o, "target")
        if js_kind(sv.a, of) == 5 { js_write(sv.a, of, o) } else { j_str(o, "") }
        j_end(o) ; j_shut(o) ; j_end(o)
    } else {
        // Every parameter of the function comes along: empty ones were not given
        j_obj(o)
        mut k = 2
        while k < js_next(sv.a, 0) {
            let v = k + 2
            let empty = (js_kind(sv.a, v) == 5 && js_size(sv.a, v) == 0) || (js_kind(sv.a, v) == 6 && js_count(sv.a, v) == 0) || js_kind(sv.a, v) == 0
            if !empty { js_write(sv.a, k, o) ; put(o, 58) ; js_write(sv.a, v, o) }
            k = js_next(sv.a, v)
        }
        j_end(o)
    }
    j_end(o)
    if !json_load(sv.q, o.d, 0, o.n) { help_no(sv, h, "Invalid", "the arguments cannot be read") ; return }
    sv.op.helper = h + 1
    // A cell that has run for a while asks again: the files may be others now
    sv.net.reads += 1
    if fmt { tool_edit(sv, 3, 0, js_get(sv.q, 0, "arguments")) } else { tool_call(sv, 3, 0) }
    sv.op.helper = 0
}

// A worker measures or explains; its text goes to the cell
fn dev_measure(mut sv: Server, q: Ask, name: Bytes) {
    let h = help_new(sv, q.u, 5, name)
    tb_set(sv.hp, h, H_T0(), sv.now + 600000000000)
    if !help_later(sv, q, h) { return }
    st_clear(sv.st, sv.net.id)
    st_add(sv.st, sv.net.id, name)
    sv.net.reads += 1
    pj_scan(sv, false)
    let r = rq_new(sv, 3, T_MEASURE(), 0 - 1)
    tb_set(sv.rq, r, R_SRV(), h + 1)
    let u = run_new(sv, r, T_MEASURE())
    // A fork of the session has its values; it leaves nothing
    tb_set(sv.run, u, U_SE(), tb(sv.run, q.u, U_SE()))
    tb_set(sv.run, u, U_ASIDE(), 1)
    tb_set(sv.rq, r, R_WAIT(), sv.now + 110000000000)
    sv.t.n = 0
    j_obj(sv.t)
    j_kall(sv.t, "op", name)
    j_key(sv.t, "args")
    j_obj(sv.t)
    mut k = 2
    while k < js_next(sv.a, 0) {
        if js_kind(sv.a, k + 2) == 5 { js_write(sv.a, k, sv.t) ; put(sv.t, 58) ; js_write(sv.a, k + 2, sv.t) }
        k = js_next(sv.a, k + 2)
    }
    put_benches(sv, sv.t)
    j_end(sv.t)
    j_end(sv.t)
    st_add(sv.st, tb(sv.run, u, U_MSG()), sv.t)
    edit_cells(sv, u)
}

fn dev_tool(name: Bytes) -> int {
    if name_eq(name, "search") { return T_SEARCH() }
    if name_eq(name, "check") { return T_CHECK() }
    if name_eq(name, "rename") { return T_EDIT() }
    if name_eq(name, "edit") || name_eq(name, "undo") || name_eq(name, "fmt") { return T_EDIT() }
    if name_eq(name, "test") { return T_TEST() }
    if name_eq(name, "prove") { return T_PROVE() }
    return 0
}
fn dev_tool_name(tool: int, mut o: Bytes) {
    if tool == T_SEARCH() { j_str(o, "search") }
    if tool == T_CHECK() { j_str(o, "check") }
    if tool == T_EDIT() { j_str(o, "edit") }
    if tool == T_TEST() { j_str(o, "test") }
    if tool == T_PROVE() { j_str(o, "prove") }
}

// Functions the server answers at once. The result goes to o as JSON
fn dev_now(mut sv: Server, q: Ask, name: Bytes, mut o: Bytes) -> bool {
    let e = tb(sv.run, q.u, U_SE()) - 1
    if name_eq(name, "jobs") {
        j_arr(o)
        for u in irange(0, sv.run.n) {
            if tb(sv.run, u, 0) != 0 && tb(sv.run, u, U_JOB()) == 1 {
                mut id = bytes_new(16)
                st_get(sv.st, tb(sv.run, u, U_ID()), id)
                j_obj(o)
                j_kall(o, "id", id)
                if tb(sv.run, u, 0) == 4 { j_kstr(o, "status", "done") } else { j_kstr(o, "status", "running") }
                j_kint(o, "ms", (sv.now - tb(sv.run, u, U_T0())) / 1000000)
                j_end(o)
            }
        }
        j_shut(o)
        return true
    }
    if name_eq(name, "job_stop") {
        mut id2 = bytes_new(32)
        js_text(sv.a, js_get(sv.a, 0, "id"), id2)
        let k = run_find(sv, id2)
        let there = k >= 0 && k != q.u
        if there { if tb(sv.run, k, 0) != 4 { run_halt(sv, k) } }
        j_obj(o) ; j_kbool(o, "ok", there) ; j_end(o)
        return true
    }
    if name_eq(name, "diff") {
        mut t = bytes_new(1024)
        dev_diff(sv, t)
        j_all(o, t)
        return true
    }
    if name_eq(name, "rights") { mut t = bytes_new(512) ; put_rights(sv, t) ; j_all(o, t) ; return true }
    if name_eq(name, "session.undo") {
        let steps = js_int(sv.a, js_get(sv.a, 0, "steps"), 1)
        mut have = 0
        if e >= 0 { for i in irange(0, 3) { if tb(sv.se, e, S_P1() + i) > 0 && have == i { have = i + 1 } } }
        if e >= 0 && have < 3 && tb(sv.se, e, S_CELLS()) == have + 1 { have += 1 }
        if steps < 1 || steps > have {
            // Said as an error value: the cell goes on
            j_obj(o) ; j_kbool(o, "ok", false) ; j_kint(o, "possible", have) ; j_end(o)
            return true
        }
        tb_set(sv.run, q.u, U_UNDO(), steps)
        j_obj(o) ; j_kbool(o, "ok", true) ; j_kint(o, "steps", steps) ; j_end(o)
        return true
    }
    if name_eq(name, "mcp.servers") {
        j_arr(o)
        for m in irange(0, sv.im.n) {
            if tb(sv.im, m, 0) != 0 {
                mut t = bytes_new(64)
                im_name(sv, m, t)
                j_obj(o)
                j_kall(o, "name", t)
                let state = tb(sv.im, m, 0)
                if state == 4 { j_kstr(o, "status", "stopped") } else { if state == 3 { j_kstr(o, "status", "running") } else { j_kstr(o, "status", "starts when it is called") } }
                t.n = 0
                st_get(sv.st, tb(sv.im, m, M_WHY()), t)
                if t.n > 0 && state != 2 { j_kall(o, "why", t) }
                j_end(o)
            }
        }
        j_shut(o)
        return true
    }
    if name_eq(name, "mcp.tools") { dev_tools(sv, o) ; return true }
    if name_eq(name, "mcp.drift") { dev_drift(sv, o) ; return true }
    if name_eq(name, "misses") { mut t = bytes_new(512) ; st_get(sv.st, sv.op.misses, t) ; j_lines(o, t, 100) ; return true }
    if name_eq(name, "recap") { mut t = bytes_new(1024) ; put_recap(sv, e, t) ; j_all(o, t) ; return true }
    return false
}

// The argument `server` as the user or as programs write it. -1: there is none with this name, and o says so
fn dev_server(mut sv: Server, mut o: Bytes) -> int {
    mut t = bytes_new(64)
    js_text(sv.a, js_get(sv.a, 0, "server"), t)
    if t.n == 0 { js_text(sv.a, js_get(sv.a, 0, "code"), t) }
    for m in irange(0, sv.im.n) {
        if tb(sv.im, m, 0) != 0 { if st_is(sv.st, tb(sv.im, m, M_IDENT()), t) || st_is(sv.st, tb(sv.im, m, M_NAME()), t) { return m } }
    }
    j_obj(o)
    j_kstr(o, "error", "there is no server with this name; dev.mcp.servers() lists them")
    j_end(o)
    return 0 - 1
}

// Where b stands in a, -1 = nowhere
fn text_at(a: Bytes, b: Bytes) -> int {
    for i in irange(0, a.n - b.n + 1) { if a.d[i] == b.d[0] { if same_run(a.d, i, b.d, 0, b.n) { return i } } }
    return 0 - 1
}

// Its tools from the list the user has accepted: how to call them, which right that is, and whether each call is shown first
fn dev_tools(mut sv: Server, mut o: Bytes) {
    let m = dev_server(sv, o)
    if m < 0 { return }
    mut text = bytes_new(4096)
    mut tools = bytes_new(4096)
    mut who = bytes_new(64)
    st_get(sv.st, tb(sv.im, m, M_TEXT()), text)
    st_get(sv.st, tb(sv.im, m, M_TOOLS()), tools)
    st_get(sv.st, tb(sv.im, m, M_IDENT()), who)
    j_arr(o)
    if tools.n > 0 { json_load(sv.a, tools.d, 0, tools.n) }
    let node = tb(sv.im, m, M_NODE())
    mut k = 2
    while tools.n > 0 && k < js_next(sv.a, 0) {
        let n = js_get(sv.a, k, "name")
        mut real = bytes_new(64)
        mut call = bytes_new(128)
        mut sig = bytes_new(256)
        js_text(sv.a, n, real)
        put_str(sig, "pub fn ") ; gen_name(real.d, 0, real.n, sig) ; put(sig, 40)
        put_str(call, "mcp.") ; put_slice(call, who.d, 0, who.n) ; put(call, 46) ; gen_name(real.d, 0, real.n, call)
        j_obj(o)
        j_kall(o, "call", call)
        let at = text_at(text, sig)
        if at >= 0 { mut z = at ; while z < text.n && text.d[z] != 10 && text.d[z] != 123 { z += 1 } ; while z > at && text.d[z - 1] <= 32 { z -= 1 } ; j_key(o, "sig") ; j_bytes(o, text.d, at + 4, z - at - 4) }
        call.d[3] = 58
        j_kall(o, "right", call)
        j_kbool(o, "asks", !js_has(sv.cfg, js_get(sv.cfg, node, "allow"), real) || js_has(sv.cfg, js_get(sv.cfg, node, "ask"), real))
        j_end(o)
        k = js_next(sv.a, k)
    }
    j_shut(o)
}

// What changed in the lists of tools since the user accepted them. A server is looked at when it is first called
fn dev_drift(mut sv: Server, mut o: Bytes) {
    mut only = 0 - 1
    if js_count(sv.a, 0) > 0 { only = dev_server(sv, o) ; if only < 0 { return } }
    j_arr(o)
    for m in irange(0, sv.im.n) {
        if tb(sv.im, m, 0) == 0 || (only >= 0 && m != only) { continue }
        mut t = bytes_new(256)
        st_get(sv.st, tb(sv.im, m, M_NAME()), t)
        j_obj(o)
        j_kall(o, "server", t)
        t.n = 0
        if tb(sv.im, m, 0) == 3 { j_kstr(o, "status", "same") } else {
            if tb(sv.im, m, 0) == 4 { j_kstr(o, "status", "stopped") ; st_get(sv.st, tb(sv.im, m, M_WHY()), t) ; j_kall(o, "why", t) } else { j_kstr(o, "status", "not looked at yet: this happens when one of its tools is called") }
        }
        j_end(o)
    }
    j_shut(o)
}

// What is different now from the project at a revision; without one, from the project when the server began
fn dev_diff(mut sv: Server, mut o: Bytes) {
    mut rev = bytes_new(32)
    js_text(sv.a, js_get(sv.a, 0, "rev"), rev)
    pj_scan(sv, false)
    mut stamp = 0
    if rev.n > 0 {
        let r = pj_rev_find(sv, rev)
        if r < 0 { put_str(o, "There is no revision with this name, or it is too old.") ; return }
        stamp = tb(sv.pj.r, r, 2)
    } else { for k in irange(0, sv.pj.r.n) { if tb(sv.pj.r, k, 0) != 0 && (stamp == 0 || tb(sv.pj.r, k, 2) < stamp) { stamp = tb(sv.pj.r, k, 2) } } }
    mut files = bytes_new(64)
    j_arr(files)
    for f in irange(0, sv.pj.f.n) {
        if tb(sv.pj.f, f, 0) == 0 || o.n > 12000 { continue }
        let a = pj_text_at(sv, f, stamp)
        let b = if tb(sv.pj.f, f, 0) == 1 { tb(sv.pj.f, f, P_TEXT()) } else { 0 - 1 }
        if a == b { continue }
        mut path = bytes_new(64)
        mut old = bytes_new(1024)
        mut now = bytes_new(1024)
        st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), path)
        if a > 0 { st_get(sv.pj.st, a, old) }
        if b > 0 { st_get(sv.pj.st, b, now) }
        if !buf_same(old, now) { diff_text(path, old, now, files, o) }
    }
    if o.n == 0 { put_str(o, "Nothing has changed.") }
}

// What a model needs that has lost its memory: 1,600 characters at most
fn put_recap(mut sv: Server, e: int, mut o: Bytes) {
    if e >= 0 {
        mut log = bytes_new(1024)
        st_get(sv.st, tb(sv.se, e, S_LOG()), log)
        put_str(o, "Session ") ; st_get(sv.st, tb(sv.se, e, S_ID()), o) ; put_str(o, ", ") ; put_int(o, tb(sv.se, e, S_CELLS()))
        if tb(sv.se, e, S_CELLS()) == 0 { put_str(o, " cells") } else { put_str(o, " cells. The last ones:") }
        put(o, 10)
        mut starts = ints_new(16)
        ints_push(starts, 0)
        for i in irange(0, log.n) { if log.d[i] == 0 { ints_push(starts, i + 1) } }
        for k in irange(max2(starts.n - 6, 0), starts.n - 1) {
            let n = starts.d[k + 1] - starts.d[k] - 1
            let z = cut_at(log.d, starts.d[k], n, 160)
            put_str(o, "  ")
            for c in irange(starts.d[k], starts.d[k] + z) { if log.d[c] == 10 { if c + 1 < starts.d[k] + z { put_str(o, " ; ") } } else { put(o, log.d[c]) } }
            if z < n { put_str(o, " ...") }
            put(o, 10)
        }
    }
    if sv.pj.on == 1 {
        put_str(o, "Project ") ; put_plain(o, sv.pl.root.d, 0, sv.pl.root.n) ; put_str(o, ", revision ") ; put_slice(o, sv.pj.rev.d, 0, sv.pj.rev.n)
        mut n = 0
        for f in irange(0, sv.pj.f.n) {
            if tb(sv.pj.f, f, 0) != 0 && tb(sv.pj.f, f, P_STAMP()) > 2 && n < 12 {
                if n == 0 { put_str(o, ". Changed since the server started: ") } else { put_str(o, ", ") }
                st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), o)
                n += 1
            }
        }
        put(o, 10)
    }
    if sv.op.wrong > 0 { put_str(o, "The last cell was rejected: ") ; st_get(sv.st, sv.op.wrong, o) ; put(o, 10) }
    if sv.op.asked > 0 { put_str(o, "The last question to the user: ") ; st_get(sv.st, sv.op.asked, o) ; put(o, 10) }
    if st_size(sv.st, sv.op.misses) > 0 {
        mut t = bytes_new(512)
        st_get(sv.st, sv.op.misses, t)
        put_str(o, "Names that do not exist: ")
        put_commas(t, 10, o)
        put(o, 10)
    }
    o.n = cut_at(o.d, 0, o.n, 1600)
}

// dev.job(id): the answer of a job, when it is there
fn dev_job(mut sv: Server, q: Ask) {
    mut id = bytes_new(32)
    js_text(sv.a, js_get(sv.a, 0, "id"), id)
    mut u = 0 - 1
    for k in irange(0, sv.run.n) { if tb(sv.run, k, 0) != 0 && k != q.u { if st_is(sv.st, tb(sv.run, k, U_ID()), id) { u = k } } }
    if u < 0 { door_no(sv, q, "NotFound", "there is no job with this id, or its result was fetched already", 2) ; return }
    if tb(sv.run, u, U_RQ()) != 0 { door_no(sv, q, "Exists", "somebody else waits for this job", 17) ; return }
    let h = help_new(sv, q.u, 5, id)
    tb_set(sv.hp, h, H_T0(), sv.now + 600000000000)
    if !help_later(sv, q, h) { return }
    st_clear(sv.st, sv.net.id)
    st_add(sv.st, sv.net.id, id)
    let r = rq_new(sv, 3, tb(sv.run, u, U_TOOL()), 0 - 1)
    tb_set(sv.rq, r, R_SRV(), h + 1)
    tb_set(sv.rq, r, R_WAIT(), sv.now + 600000000000)
    tb_set(sv.rq, r, R_RUN(), u + 1)
    run_fetch(sv, u, r)
}

// A name that was tried and does not exist (E02..): kept until the server ends
fn miss_note(mut sv: Server, msg: Bytes) {
    if sv.op.misses == 0 { sv.op.misses = st_new(sv.st) }
    if st_size(sv.st, sv.op.misses) > 8192 { return }
    mut t = bytes_new(512)
    mut line = bytes_new(128)
    put_plain(line, msg.d, 0, cut_at(msg.d, 0, msg.n, 120)) ; put(line, 10)
    st_get(sv.st, sv.op.misses, t)
    if line_find(t, line) < 0 { st_add(sv.st, sv.op.misses, line) }
}

// ---- the command line ----------------------------------------------------------------------------------------------
// The short forms use the search tool, including its scope, limits and quoting of project text.
fn cli_search(mut sv: Server, first: int, query: Bytes, docs: bool) -> int {
    let count = io_argc() - first - 1
    mut flag = bytes_new(16)
    if count == 2 { put_str(flag, io_arg(first + 2)) }
    if query.n == 0 || name_eq(query, "--json") || (count != 1 && !name_eq(flag, "--json")) {
        return cli_fail(sv, "usage: rush search TEXT [--json] | rush docs NAME [--json] | rush search --json [ARGUMENTS]")
    }
    mut name = bytes_new(16)
    put_str(name, "search")
    mut args = bytes_new(query.n + 64)
    j_obj(args)
    j_kall(args, "query", query)
    if docs { j_kstr(args, "detail", "doc") }
    j_end(args)
    return cli_call(sv, name, args, count == 2)
}

// rush NAME --json [ARGUMENTS]: the tool with this name; the arguments as JSON, from standard input if they are missing.
// Exit status: 0 done, 1 the call could not be done
fn cli_tool(mut sv: Server, first: int) -> int {
    mut name = bytes_new(32)
    mut args = bytes_new(4096)
    put_str(name, io_arg(first))
    if io_argc() > first + 2 { put_str(args, io_arg(first + 2)) } else { fd_all(sv.s, 0, 16777216, args) }
    if args.n == 0 { put_str(args, "{}") }
    return cli_call(sv, name, args, true)
}

fn cli_call(mut sv: Server, name: Bytes, args: Bytes, json: bool) -> int {
    mut o = bytes_new(args.n + 64)
    j_obj(o)
    j_kall(o, "name", name)
    j_key(o, "arguments")
    put_slice(o, args.d, 0, args.n)
    j_end(o)
    if !json_load(sv.q, o.d, 0, o.n) { return cli_fail(sv, "the arguments are no JSON") }
    st_add(sv.st, sv.net.id, name)
    sv.op.json = b2i(json)
    sv.op.code = 0
    sv.net.eof = 1
    sv.now = now_ns(sv.s)
    tool_call(sv, 2, 0)
    while sv.rq.live > 0 { server_round(sv, 0 - 1) }
    server_end(sv)
    return sv.op.code
}

fn cli_result(mut sv: Server, tool: int) {
    if sv.op.json == 0 { sv.y.n = 0 ; tell_result(sv.a, tool, sv.y) }
    put(sv.y, 10)
    fd_write_all(sv.s, 1, sv.y.d, 0, sv.y.n)
}
fn cli_error(mut sv: Server, text: Bytes) {
    mut o = bytes_new(text.n + 16)
    put_plain(o, text.d, 0, text.n)
    put(o, 10)
    fd_write_all(sv.s, 2, o.d, 0, o.n)
    sv.op.code = 1
}

// The question of a cell at a terminal; its text is in sv.y
fn cli_ask(mut sv: Server, u: int, brief: bool) {
    if !person_here(sv.s) { run_denied(sv, u, "Nobody can be asked here.") ; return }
    mut t = bytes_new(1024)
    put_plain(t, sv.y.d, 0, sv.y.n)
    put_str(t, " [y/N] ")
    let yes = person_says(sv.s, t)
    sv.now = now_ns(sv.s)
    run_decided(sv, u, b2i(yes > 0))
}
