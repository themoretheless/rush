// Answers of tools. The server takes the fields it knows from the message of a worker, cuts them, adds what only it knows (session,
// job, what was printed and done outside, rights that are missing), checks the whole against the output schema of the tool and
// writes it twice: as structured content and as text. Each of the two is complete, because hosts show only one of them.

// ---- complete texts of what was cut ------------------------------------------------------------------
// Columns of keep: 0 state, 1 text: id of the run, 2 text: what it printed, 3 text: its value, 4 tool, 5 text: arguments of the call
fn keep_text(mut sv: Server, u: int, col: int, d: u8_buf, at: int, n: int) {
    mut k = 0 - 1
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_ID()), sv.x)
    for i in irange(0, sv.keep.n) {
        if tb(sv.keep, i, 0) != 0 { if st_is(sv.st, tb(sv.keep, i, 1), sv.x) { k = i } }
    }
    if k < 0 {
        k = sv.op.kept % 64
        sv.op.kept += 1
        while sv.keep.n <= k { tb_row(sv.keep, 1) }
        for c in irange(1, 6) { if c != 4 { st_free(sv.st, tb(sv.keep, k, c)) } ; tb_set(sv.keep, k, c, 0) }
        tb_set(sv.keep, k, 1, st_of(sv.st, sv.x))
    }
    let h = st_new(sv.st)
    st_put(sv.st, h, d, at, n)
    tb_set(sv.keep, k, col, h)
    if col == 5 { tb_set(sv.keep, k, 4, tb(sv.run, u, U_TOOL())) }
}

// If a message (in the answer r of the worker) offers repairs, the arguments are kept and the answer gets the `cell` to name them
fn answer_choice(mut sv: Server, u: int, r: int) {
    let list = js_get(sv.w, r, "diags")
    if js_kind(sv.w, list) != 6 { return }
    mut some = false
    mut k = list + 2
    while k < js_next(sv.w, list) { if js_count(sv.w, js_get(sv.w, k, "fix")) > 0 { some = true } ; k = js_next(sv.w, k) }
    if !some { return }
    mut t = bytes_new(1024)
    st_get(sv.st, tb(sv.run, u, U_ARGS()), t)
    let e = tb(sv.run, u, U_SE()) - 1
    if t.n < 2 { return }
    if e >= 0 && tb(sv.run, u, U_SENT()) == 0 {
        // The session may have been made for this cell
        t.n -= 1
        j_key(t, "session")
        mut id = bytes_new(32)
        st_get(sv.st, tb(sv.se, e, S_ID()), id)
        j_all(t, id)
        put(t, 125)
    }
    keep_text(sv, u, 5, t.d, 0, t.n)
    j_key(sv.t, "cell")
    mut own = bytes_new(32)
    st_get(sv.st, tb(sv.run, u, U_ID()), own)
    j_all(sv.t, own)
}

fn put_link(mut sv: Server, u: int, part: str, mut o: Bytes) {
    j_sep(o)
    put(o, 34)
    put_str(o, "rush://run/")
    st_get(sv.st, tb(sv.run, u, U_ID()), o)
    put(o, 47)
    put_str(o, part)
    put(o, 34)
}

// ---- taking fields over ---------------------------------------------------------------------------------
// Copies a value; texts longer than `most` are cut, lists end after `items`
fn copy_cut(v: Json, j: int, most: int, items: int, mut o: Bytes) {
    let kind = js_kind(v, j)
    if kind == J_NUM() { answer_number(v, j, o) ; return }
    if kind < 5 { js_write(v, j, o) ; return }
    if kind == 5 { cut_quote(o, v.d.d, js_at(v, j), js_size(v, j), most) ; return }
    let last = js_next(v, j)
    mut k = j + 2
    if kind == 6 {
        j_arr(o)
        mut n = 0
        while k < last && n < items { copy_cut(v, k, most, items, o) ; k = js_next(v, k) ; n += 1 }
        j_shut(o)
        return
    }
    j_obj(o)
    while k < last {
        cut_quote(o, v.d.d, js_at(v, k), js_size(v, k), 100)
        put(o, 58)
        copy_cut(v, k + 2, most, items, o)
        k = js_next(v, k + 2)
    }
    j_end(o)
}

// Many clients read a number into 64 bits, or refuse one of thousands of digits: what no f64 holds goes out as a text
fn answer_number(v: Json, j: int, mut o: Bytes) {
    let at = js_at(v, j)
    let n = v.t.d[j + 1]
    mut e = n
    for i in irange(0, n) { if low(v.d.d[at + i]) == 101 { e = i } }
    if n <= 40 && n - e <= 5 { js_write(v, j, o) ; return }
    j_bytes(o, v.d.d, at, min2(n, 8000))
}

fn cut_quote(mut o: Bytes, d: u8_buf, at: int, n: int, most: int) {
    if n <= most { j_bytes(o, d, at, n) ; return }
    let k = cut_at(d, at, n, most)
    mut t = bytes_new(k + 40)
    put_slice(t, d, at, k)
    put_str(t, " [") ; put_int(t, n - k) ; put_str(t, " more bytes]")
    j_all(o, t)
}

// Takes a field of the worker's answer if it is there
fn take(mut sv: Server, r: int, key: str, most: int, items: int) {
    let i = js_get(sv.w, r, key)
    if i < 0 { return }
    j_key(sv.t, key)
    copy_cut(sv.w, i, most, items, sv.t)
}

// Lines of a text as a JSON list, at most `most` lines
fn j_lines(mut o: Bytes, lines: Bytes, most: int) {
    j_arr(o)
    mut from = 0
    mut n = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            if n < most { j_bytes(o, lines.d, from, i - from) }
            n += 1
            from = i + 1
        }
    }
    j_shut(o)
}

// ---- the answer of a cell -----------------------------------------------------------------------------------
// r: the value of the worker's answer in sv.w. Without one (-1) `status` is ours and sv.y holds the trap as JSON, or a note
fn answer_cell(mut sv: Server, u: int, r: int, status: str) {
    mut links = bytes_new(64)
    mut note = bytes_new(256)
    let e = tb(sv.run, u, U_SE()) - 1
    sv.t.n = 0
    j_obj(sv.t)
    j_key(sv.t, "status")
    if r >= 0 {
        let s = js_get(sv.w, r, "status")
        let ran = tb(sv.run, u, U_SAID()) > 0
        // The names of the cell stay, but the first word says that something is wrong
        let failed = js_int(sv.w, js_get(sv.w, js_get(sv.w, r, "tests"), "failed"), 0) > 0
        if failed && js_is(sv.w, s, "ok") { j_str(sv.t, "failed") } else if js_is(sv.w, s, "ok") || (js_is(sv.w, s, "rejected") && !ran) || js_is(sv.w, s, "trap") { js_write(sv.w, s, sv.t) } else { j_str(sv.t, "trap") }
        answer_value(sv, u, r, links)
        take(sv, r, "type", 500, 1)
        if ran {
            run_said(sv, u)
            for k in irange(0, 2) {
                mut key = "diags"
                if k == 1 { key = "fixed" }
                let i = js_get(sv.a, 0, key)
                if i >= 0 { j_key(sv.t, key) ; copy_cut(sv.a, i, 500 - 200 * k, 10 + 10 * k, sv.t) }
            }
        } else {
            take(sv, r, "diags", 500, 10)
            take(sv, r, "fixed", 300, 20)
        }
        take(sv, r, "trap", 500, 12)
        put_tests(sv, r)
        take(sv, r, "cost", 100, 1)
        put_str(note, note_text(js_int(sv.w, js_get(sv.w, r, "note"), 0)))
        if failed && note.n == 0 { put_str(note, "The cell ran and its names stay; a test of it failed.") }
    } else {
        j_str(sv.t, status)
        if js_first(sv.y) == 123 { j_key(sv.t, "trap") ; j_raw(sv.t, sv.y.d, 0, sv.y.n) } else { put_slice(note, sv.y.d, 0, sv.y.n) }
    }
    answer_misses(sv, r)
    answer_isolation(sv)
    answer_out(sv, u, links, note)
    // Rights that were missing, at the start or while it ran
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_NEED()), sv.x)
    if sv.x.n > 0 {
        j_key(sv.t, "needs")
        need_list(sv, sv.t)
        if note.n > 0 { put(note, 32) }
        need_advice(sv, u, note)
    }
    sv.x.n = 0
    door_did(sv, u)
    st_get(sv.st, tb(sv.run, u, U_DID()), sv.x)
    if sv.x.n > 0 { j_key(sv.t, "did") ; j_lines(sv.t, sv.x, 50) }
    if e >= 0 { answer_session(sv, u, e, links, note) }
    if r >= 0 { answer_choice(sv, u, r) }
    if tb(sv.run, u, U_ASIDE()) == 1 {
        if note.n > 0 { put(note, 32) }
        put_str(note, "A job is still running in this session, so this cell used the values from before the job and its names are not kept.")
    }
    if tb(sv.run, u, U_UNDO()) > 0 {
        if note.n > 0 { put(note, 32) }
        put_str(note, "The session has gone back; names and values are as they were.")
    }
    if links.n > 0 { j_key(sv.t, "links") ; put(sv.t, 91) ; put_slice(sv.t, links.d, 0, links.n) ; put(sv.t, 93) }
    if r >= 0 { if js_is(sv.w, js_get(sv.w, r, "status"), "rejected") || js_is(sv.w, js_get(sv.w, r, "status"), "trap") { put_card(sv, u) } }
    if note.n > 0 { j_kall(sv.t, "note", note) }
    j_end(sv.t)
    answer_give(sv, u)
}

// The large parts of the library stand on the second page of the card, which many never open. A cell that fails there brings its section,
// each section once for a connection
fn put_card(mut sv: Server, u: int) {
    mut code = bytes_new(1024)
    st_get(sv.st, tb(sv.run, u, U_CODE()), code)
    let k = card_section(code)
    if k == 0 || (sv.op.told & (1 << k)) != 0 { return }
    mut page = bytes_new(8192)
    if !home_file(sv, "spec/card-library.md", page) { return }
    mut n = 0
    for i in irange(0, page.n) {
        if !(i == 0 || page.d[max2(i - 1, 0)] == 10) || !run_is(page.d, i, page.n, "## ") { continue }
        n += 1
        if n != k { continue }
        mut z = i + 3
        while z < page.n && !(page.d[z - 1] == 10 && run_is(page.d, z, page.n, "## ")) { z += 1 }
        sv.op.told = bor(sv.op.told, 1 << k)
        j_key(sv.t, "card") ; j_bytes(sv.t, page.d, i, z - i)
        return
    }
}
// The number of the section, 0 = none
fn card_section(b: Bytes) -> int {
    for i in irange(0, b.n) {
        if i > 0 { if word_sign(b.d[i - 1]) || b.d[i - 1] == 46 { continue } }
        if b.d[i] < 65 { continue }
        if run_is(b.d, i, b.n, "sdf.") || run_is(b.d, i, b.n, "geo.") || run_is(b.d, i, b.n, "Scene") || run_is(b.d, i, b.n, "render.") || run_is(b.d, i, b.n, "stl.") || run_is(b.d, i, b.n, "glb.") || run_is(b.d, i, b.n, "inspect.") { return 1 }
        if run_is(b.d, i, b.n, "llm.") || run_is(b.d, i, b.n, "gguf.") { return 2 }
        if run_is(b.d, i, b.n, "http.") { return 3 }
        if run_is(b.d, i, b.n, "sql.") { return 4 }
        if run_is(b.d, i, b.n, "cli.") { return 5 }
        if run_is(b.d, i, b.n, "Tensor") || run_is(b.d, i, b.n, "nn.") || run_is(b.d, i, b.n, "tensor.") { return 6 }
    }
    return 0
}

// passed, failed, first: the tests that a cell declares
fn put_tests(mut sv: Server, r: int) {
    let t = js_get(sv.w, r, "tests")
    if js_kind(sv.w, t) != 7 { return }
    j_key(sv.t, "tests")
    j_obj(sv.t)
    j_kint(sv.t, "passed", max2(js_int(sv.w, js_get(sv.w, t, "passed"), 0), 0)) ; j_kint(sv.t, "failed", max2(js_int(sv.w, js_get(sv.w, t, "failed"), 0), 0))
    if js_kind(sv.w, js_get(sv.w, t, "fails")) == 6 { j_key(sv.t, "fails") ; copy_cut(sv.w, js_get(sv.w, t, "fails"), 500, 10, sv.t) }
    j_end(sv.t)
}

// Notes of workers in which a program runs come as numbers: nobody but the toolchain speaks in this field
fn note_text(n: int) -> str {
    if n == 1 { return "That answer offered no repair with this number." }
    if n == 2 { return "Places in `diags` belong to the text after the repairs in `fixed`." }
    if n == 3 { return "No test has this name." }
    if n == 4 { return "The statements of the cell ran, its `main` was not called: call it, or leave the statements out." }
    if n == 5 { return "The cell declares a bench: dev.bench() in the next cell of this session measures it, dev.why(name) says what limits it." }
    if n == 6 { return "A type was declared again in another form: variables with values of the old form are gone. Make them anew." }
    return ""
}

// Only when it is not our own lock
fn answer_isolation(mut sv: Server) {
    if sv.zy.iso == 4 { j_kstr(sv.t, "isolation", "outer") }
    if sv.zy.iso == 3 { j_kstr(sv.t, "isolation", "weak") }
}

// Names that do not exist are remembered for dev.misses
fn answer_misses(mut sv: Server, r: int) {
    if r < 0 { return }
    let list = js_get(sv.w, r, "diags")
    if js_kind(sv.w, list) != 6 { return }
    mut k = list + 2
    while k < js_next(sv.w, list) {
        if js_starts(sv.w, js_get(sv.w, k, "code"), 0, "E02") {
            mut t = bytes_new(128)
            js_text(sv.w, js_get(sv.w, k, "msg"), t)
            miss_note(sv, t)
        }
        k = js_next(sv.w, k)
    }
}

fn js_first(b: Bytes) -> int { if b.n == 0 { return 0 } ; return b.d[0] }

fn answer_session(mut sv: Server, u: int, e: int, mut links: Bytes, mut note: Bytes) {
    if tb(sv.se, e, S_LOST()) == 1 && tb(sv.se, e, S_WK()) == 0 {
        j_kstr(sv.t, "session", "lost")
        put(links, 44 * b2i(links.n > 0) + 32 * b2i(links.n == 0))
        put(links, 34) ; put_str(links, "rush://session/") ; st_get(sv.st, tb(sv.se, e, S_ID()), links) ; put(links, 34)
        if note.n > 0 { put(note, 32) }
        put_str(note, "The process with the values of this session has gone. The link holds its cells: send again what you need, without `session`.")
        return
    }
    j_key(sv.t, "session")
    sv.x.n = 0
    st_get(sv.st, tb(sv.se, e, S_ID()), sv.x)
    j_all(sv.t, sv.x)
}

fn answer_value(mut sv: Server, u: int, r: int, mut links: Bytes) {
    let i = js_get(sv.w, r, "value")
    if i < 0 { return }
    j_key(sv.t, "value")
    let at = sv.t.n
    copy_cut(sv.w, i, 1073741824, 1073741824, sv.t)
    if sv.t.n - at <= 8000 { return }
    // Too long: the beginning as a text, the whole behind a link
    sv.y.n = 0
    if js_kind(sv.w, i) == 5 { js_text(sv.w, i, sv.y) } else { put_slice(sv.y, sv.t.d, at, sv.t.n - at) }
    sv.t.n = at
    cut_quote(sv.t, sv.y.d, 0, sv.y.n, 8000)
    keep_text(sv, u, 3, sv.y.d, 0, sv.y.n)
    put_link(sv, u, "value", links)
}

// What was printed: 3,000 bytes from the beginning and 1,000 from the end
fn answer_out(mut sv: Server, u: int, mut links: Bytes, mut note: Bytes) {
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_OUT()), sv.x)
    if sv.x.n == 0 { return }
    let n = sv.x.n
    j_key(sv.t, "out")
    if n <= 4000 { j_all(sv.t, sv.x) ; return }
    sv.y.n = 0
    put_slice(sv.y, sv.x.d, 0, n)
    mut o = bytes_new(4200)
    let a = cut_at(sv.y.d, 0, n, 3000)
    put_slice(o, sv.y.d, 0, a)
    mut z = n - 1000
    while z < n && (sv.y.d[z] & 192) == 128 { z += 1 }
    put(o, 10) ; put_str(o, "[") ; put_int(o, z - a) ; put_str(o, " bytes left out]") ; put(o, 10)
    put_slice(o, sv.y.d, z, n - z)
    j_all(sv.t, o)
    keep_text(sv, u, 2, sv.y.d, 0, n)
    put_link(sv, u, "out", links)
    let all = tb(sv.run, u, U_OUTN())
    if all > n {
        if note.n > 0 { put(note, 32) }
        put_str(note, "The cell printed ") ; put_int(note, all) ; put_str(note, " bytes; only the first megabyte was kept. Return what you need instead of printing it.")
    }
}

// The missing rights (lines in sv.x) as they are written in `allow`
fn need_list(mut sv: Server, mut o: Bytes) {
    j_arr(o)
    mut from = 0
    mut t = bytes_new(128)
    for i in irange(0, sv.x.n) {
        if sv.x.d[i] == 9 {
            t.n = 0
            put_right(sv.pl, sv.x.d, from, i, t)
            j_all(o, t)
        }
        if sv.x.d[i] == 10 { from = i + 1 }
    }
    j_shut(o)
}

// What to do about missing rights: name them if the cell ran without them, a terminal if nobody could be asked
fn need_advice(mut sv: Server, u: int, mut note: Bytes) {
    let r = tb(sv.run, u, U_RQ()) - 1
    mut ask = 0
    if r >= 0 { ask = tb(sv.rq, r, R_ASK()) }
    if ask == 1 && tb(sv.run, u, U_ASKED()) == 0 {
        put_str(note, "Name these rights in `allow` and the user is asked once before the cell runs.")
        return
    }
    if ask == 1 || sv.op.role == 1 { return }
    put_str(note, "Only the user can give these rights, in a terminal: rush allow")
    mut from = 0
    for i in irange(0, sv.x.n) {
        if sv.x.d[i] == 9 {
            put(note, 32)
            put_right(sv.pl, sv.x.d, from, i, note)
        }
        if sv.x.d[i] == 10 { from = i + 1 }
    }
}

// The work goes on without a request that waits for it
fn answer_running(mut sv: Server, u: int) {
    let r = tb(sv.run, u, U_RQ()) - 1
    let tool = tb(sv.run, u, U_TOOL())
    if tool != T_RUN() && tool != T_TEST() {
        let w = tb(sv.run, u, U_WK()) - 1
        if w >= 0 { wk_kill(sv, w, WHY_TIME()) } else { sv.y.n = 0 ; put_busy(sv, sv.y) ; run_error(sv, u) }
        return
    }
    tb_set(sv.run, u, U_JOB(), 1)
    tb_set(sv.run, u, U_ALONE(), sv.now)
    sv.t.n = 0
    j_obj(sv.t)
    j_kstr(sv.t, "status", "running")
    if tool == T_TEST() {
        j_kint(sv.t, "passed", 0) ; j_kint(sv.t, "failed", 0) ; j_kint(sv.t, "skipped", 0)
        j_key(sv.t, "fails") ; j_arr(sv.t) ; j_shut(sv.t)
    } else {
        mut none = bytes_new(16)
        mut dummy = bytes_new(16)
        answer_out(sv, u, none, dummy)
        let e = tb(sv.run, u, U_SE()) - 1
        if e >= 0 { answer_session(sv, u, e, none, dummy) }
    }
    j_key(sv.t, "job")
    sv.x.n = 0
    st_get(sv.st, tb(sv.run, u, U_ID()), sv.x)
    j_all(sv.t, sv.x)
    if tool == T_TEST() { j_kstr(sv.t, "note", "Still running. `run` with the code dev.job(id) waits for the result, with `stop: id` it ends it.") } else {
        j_kstr(sv.t, "note", "Still running. `run` with an empty `code` and this session waits for the result; other cells of the session see the values from before. `stop` with the id of the job ends it.")
    }
    j_end(sv.t)
    answer_send(sv, r, tool, 0)
    rq_free(sv, r)
    tb_set(sv.run, u, U_RQ(), 0)
}

// ---- the answers of the other tools --------------------------------------------------------------------------------
fn answer_tool(mut sv: Server, u: int, r: int) {
    let tool = tb(sv.run, u, U_TOOL())
    if tool == T_DOC() { answer_doc(sv, u, r) ; return }
    if tool == T_MEASURE() { answer_measure(sv, u, r) ; return }
    // Not for this input: the worker found nothing it could work on
    let err = js_get(sv.w, r, "error")
    if js_kind(sv.w, err) == 5 {
        sv.y.n = 0
        js_text(sv.w, err, sv.y)
        sv.y.n = min2(sv.y.n, 2000)
        run_error(sv, u)
        return
    }
    sv.t.n = 0
    j_obj(sv.t)
    if tool == T_SEARCH() { take(sv, r, "hits", 2000, 50) ; take(sv, r, "more", 0, 0) }
    if tool == T_CHECK() {
        take(sv, r, "ok", 0, 0) ; take(sv, r, "errors", 0, 0) ; take(sv, r, "notes", 0, 0)
        take(sv, r, "diags", 500, 10) ; take(sv, r, "fixed", 300, 20) ; take(sv, r, "holes", 300, 20) ; take(sv, r, "tries", 300, 16)
        answer_choice(sv, u, r)
        answer_misses(sv, r)
        j_kall(sv.t, "rev", sv.pj.rev)
    }
    if tool == T_TEST() {
        // The first word must not speak for tests that nobody has run
        let late = sv.op.late == 1 && js_int(sv.w, js_get(sv.w, r, "failed"), 0) == 0
        if late { j_kstr(sv.t, "status", "rejected") } else { take(sv, r, "status", 20, 0) }
        take(sv, r, "passed", 0, 0) ; take(sv, r, "failed", 0, 0) ; take(sv, r, "skipped", 0, 0)
        take(sv, r, "fails", 1000, 10) ; take(sv, r, "cost", 0, 0)
        if tb(sv.run, u, U_SAID()) == 0 { take(sv, r, "diags", 500, 10) }
        answer_isolation(sv)
    }
    if tool == T_PROVE() {
        take(sv, r, "verdict", 20, 0) ; take(sv, r, "goals", 500, 20) ; take(sv, r, "tries", 300, 16)
        take(sv, r, "cex", 300, 30) ; take(sv, r, "assumed", 300, 30) ; take(sv, r, "steps", 0, 0)
    }
    let words = js_int(sv.w, js_get(sv.w, r, "note"), 0)
    if tool == T_TEST() && sv.op.late == 1 { j_kstr(sv.t, "note", "The last cell was rejected, so its tests do not exist and did not run: correct that cell first. What stands here are the tests of the project and of the cells before it.") } else if words > 0 { j_kstr(sv.t, "note", note_text(words)) }
    if tool != T_TEST() && words == 0 { take(sv, r, "note", 1000, 0) }
    j_end(sv.t)
    if tool == T_SEARCH() { answer_sources(sv, u, r) }
    answer_give(sv, u)
}

// The text of a resource that a worker wrote
fn answer_doc(mut sv: Server, u: int, r: int) {
    let q = tb(sv.run, u, U_RQ()) - 1
    if q >= 0 {
        mut uri = bytes_new(64)
        st_get(sv.st, tb(sv.run, u, U_CODE()), uri)
        let text = js_get(sv.w, r, "text")
        if js_kind(sv.w, text) == 5 {
            sv.y.n = 0
            js_text(sv.w, text, sv.y)
            resource_send(sv, tb(sv.rq, q, R_ERA()), tb(sv.rq, q, R_ID()), uri, "text/markdown", sv.y, run_is(uri.d, 0, uri.n, "rush://std/"))
        } else { resource_missing(sv, tb(sv.rq, q, R_ID()), uri) }
        rq_free(sv, q)
    }
    run_free(sv, u)
}

// dev.bench and dev.why: a text for the cell that asked. The numbers of a bench are kept for the next one of this name
fn answer_measure(mut sv: Server, u: int, r: int) {
    mut t = bytes_new(1024)
    let err = js_get(sv.w, r, "error")
    let bad = js_kind(sv.w, err) == 5
    mut raw = bytes_new(1024)
    js_text(sv.w, if bad { err } else { js_get(sv.w, r, "text") }, raw)
    put_plain(t, raw.d, 0, cut_at(raw.d, 0, raw.n, 16000))
    let q = tb(sv.run, u, U_RQ()) - 1
    if q >= 0 {
        let h = tb(sv.rq, q, R_SRV()) - 1
        if bad { sv.y.n = 0 ; put_slice(sv.y, t.d, 0, t.n) ; tool_error(sv, tb(sv.rq, q, R_ERA()), tb(sv.rq, q, R_ID()), sv.y) } else {
            bench_keep(sv, js_get(sv.w, r, "rows"))
            help_ok(sv, h, t)
        }
        rq_free(sv, q)
    }
    run_free(sv, u)
}

// sv.op.benches: a line `ps ins name` for each bench, the newest last
fn bench_keep(mut sv: Server, rows: int) {
    if js_kind(sv.w, rows) != 6 { return }
    if sv.op.benches == 0 { sv.op.benches = st_new(sv.st) }
    if st_size(sv.st, sv.op.benches) > 65536 { st_clear(sv.st, sv.op.benches) }
    mut k = rows + 2
    mut n = 0
    while k < js_next(sv.w, rows) && n < 32 {
        mut line = bytes_new(64)
        put_int(line, max2(js_int(sv.w, js_get(sv.w, k, "ps"), 0), 0)) ; put(line, 32)
        put_int(line, max2(js_int(sv.w, js_get(sv.w, k, "ins"), 0), 0)) ; put(line, 32)
        mut name = bytes_new(64)
        js_text(sv.w, js_get(sv.w, k, "name"), name)
        put_plain(line, name.d, 0, min2(name.n, 200)) ; put(line, 10)
        st_add(sv.st, sv.op.benches, line)
        n += 1
        k = js_next(sv.w, k)
    }
}
// The last line of each name as the argument `last`
fn put_benches(mut sv: Server, mut o: Bytes) {
    mut t = bytes_new(1024)
    if sv.op.benches > 0 { st_get(sv.st, sv.op.benches, t) }
    j_key(o, "last")
    j_arr(o)
    mut done = bytes_new(256)
    mut to = t.n
    while to > 0 {
        mut from = to - 1
        while from > 0 && t.d[from - 1] != 10 { from -= 1 }
        mut a = from
        mut n = ints_new(4)
        for f in irange(0, 2) { mut x = 0 ; while a < to && is_num(t.d[a]) { x = x * 10 + t.d[a] - 48 ; a += 1 } ; ints_push(n, x) ; a += 1 }
        mut name = bytes_new(64)
        if a < to { put_slice(name, t.d, a, to - 1 - a) }
        if !has_name(done, name) { put_slice(done, name.d, 0, name.n) ; put(done, 10) ; j_obj(o) ; j_kall(o, "name", name) ; j_kint(o, "ps", n.d[0]) ; j_kint(o, "ins", n.d[1]) ; j_end(o) }
        to = from
    }
    j_shut(o)
}

// Source texts travel as resources of the answer, with their line ends
fn answer_sources(mut sv: Server, u: int, r: int) {
    let list = js_get(sv.w, r, "texts")
    if js_kind(sv.w, list) != 6 { return }
    mut k = list + 2
    mut n = 0
    while k < js_next(sv.w, list) && n < 50 {
        let uri = js_get(sv.w, k, "uri")
        let text = js_get(sv.w, k, "text")
        if js_starts(sv.w, uri, 0, "rush://def/") && js_size(sv.w, uri) < 300 && js_kind(sv.w, text) == 5 {
            sv.x.n = 0
            j_obj(sv.x)
            j_kstr(sv.x, "type", "resource")
            j_key(sv.x, "resource")
            j_obj(sv.x)
            j_key(sv.x, "uri")
            j_bytes(sv.x, sv.w.d.d, js_at(sv.w, uri), js_size(sv.w, uri))
            j_kstr(sv.x, "mimeType", "text/x-rush")
            j_key(sv.x, "text")
            cut_plain(sv.x, sv.w.d.d, js_at(sv.w, text), js_size(sv.w, text), 40000)
            j_end(sv.x)
            j_end(sv.x)
            put(sv.x, 10)
            st_add(sv.st, tb(sv.run, u, U_BLOB()), sv.x)
        }
        k = js_next(sv.w, k)
        n += 1
    }
}

fn cut_plain(mut o: Bytes, d: u8_buf, at: int, n: int, most: int) { plain_quote(o, d, at, cut_at(d, at, n, most)) }

// A picture from the worker (bytes in sv.y): kept as content of the answer if it is one
fn run_picture(mut sv: Server, u: int) {
    let h = tb(sv.run, u, U_BLOB())
    if st_size(sv.st, h) > 12582912 { return }
    mut kind = 0
    if sv.y.n > 8 && sv.y.d[0] == 137 && sv.y.d[1] == 80 && sv.y.d[2] == 78 && sv.y.d[3] == 71 { kind = 1 }
    if sv.y.n > 3 && sv.y.d[0] == 255 && sv.y.d[1] == 216 && sv.y.d[2] == 255 { kind = 2 }
    if kind == 0 || sv.y.n > 6291456 { return }
    sv.x.n = 0
    j_obj(sv.x)
    j_kstr(sv.x, "type", "image")
    j_key(sv.x, "data")
    put(sv.x, 34)
    put_base64(sv.x, sv.y.d, 0, sv.y.n)
    put(sv.x, 34)
    if kind == 1 { j_kstr(sv.x, "mimeType", "image/png") } else { j_kstr(sv.x, "mimeType", "image/jpeg") }
    j_end(sv.x)
    put(sv.x, 10)
    st_add(sv.st, h, sv.x)
}

fn base64_sign(v: int) -> int {
    if v < 26 { return 65 + v }
    if v < 52 { return 71 + v }
    if v < 62 { return v - 4 }
    if v == 62 { return 43 }
    return 47
}
fn put_base64(mut o: Bytes, d: u8_buf, at: int, n: int) {
    bytes_room(o, n / 3 * 4 + 8)
    mut i = 0
    while i + 2 < n {
        let v = (d[at + i] << 16) + (d[at + i + 1] << 8) + d[at + i + 2]
        put(o, base64_sign(v >> 18)) ; put(o, base64_sign((v >> 12) & 63)) ; put(o, base64_sign((v >> 6) & 63)) ; put(o, base64_sign(v & 63))
        i += 3
    }
    if n - i == 1 {
        let v = d[at + i] << 16
        put(o, base64_sign(v >> 18)) ; put(o, base64_sign((v >> 12) & 63)) ; put(o, 61) ; put(o, 61)
    }
    if n - i == 2 {
        let v = (d[at + i] << 16) + (d[at + i + 1] << 8)
        put(o, base64_sign(v >> 18)) ; put(o, base64_sign((v >> 12) & 63)) ; put(o, base64_sign((v >> 6) & 63)) ; put(o, 61)
    }
}

// ---- sending -----------------------------------------------------------------------------------------------------------
// The answer in sv.t goes to the request that waits, or is kept until somebody asks for it
fn answer_give(mut sv: Server, u: int) {
    let r = tb(sv.run, u, U_RQ()) - 1
    if r < 0 {
        let e = tb(sv.run, u, U_SE()) - 1
        tb_set(sv.run, u, 0, 4)
        tb_set(sv.run, u, U_RES(), st_of(sv.st, sv.t))
        tb_set(sv.run, u, U_EXP(), sv.now + 1800000000000)
        if e >= 0 {
            if tb(sv.se, e, S_BUSY()) == u + 1 { tb_set(sv.se, e, S_BUSY(), 0) }
            sv.x.n = 0
            put_str(sv.x, "rush://session/")
            st_get(sv.st, tb(sv.se, e, S_ID()), sv.x)
            rpc_changed(sv)
        }
        return
    }
    answer_send(sv, r, tb(sv.run, u, U_TOOL()), tb(sv.run, u, U_BLOB()))
    rq_free(sv, r)
    run_free(sv, u)
}

// Checks the answer in sv.t against the schema of the tool and sends it to the request r. blob: more content, one JSON object per line
fn answer_send(mut sv: Server, r: int, tool: int, blob: int) {
    let era = tb(sv.rq, r, R_ERA())
    let id = tb(sv.rq, r, R_ID())
    let sch = js_get(sv.sch, tool_node(sv.sch, tool), "outputSchema")
    mut path = bytes_new(64)
    mut why = bytes_new(256)
    mut ok = json_load(sv.a, sv.t.d, 0, sv.t.n)
    if ok { ok = sc_check(sv.sch, sch, sv.a, 0, path, why) }
    if !ok {
        log_line(sv, "answer that does not fit its schema: ", why)
        sv.y.n = 0
        put_str(sv.y, "The compiler process gave an answer that is not valid (") ; put_slice(sv.y, why.d, 0, why.n) ; put_str(sv.y, "). That is a mistake of the toolchain, not of your code.")
        tool_error(sv, era, id, sv.y)
        return
    }
    sv.y.n = 0
    sc_copy(sv.sch, sch, sv.a, 0, sv.y)
    if era == 2 { cli_result(sv, tool) ; return }
    if era == 3 { mut b = bytes_new(sv.y.n) ; put_slice(b, sv.y.d, 0, sv.y.n) ; help_ok(sv, tb(sv.rq, r, R_SRV()) - 1, b) ; return }
    sv.x.n = 0
    tell_result(sv.a, tool, sv.x)
    rpc_answer(sv, era, id)
    j_key(sv.o, "content")
    j_arr(sv.o)
    j_obj(sv.o)
    j_kstr(sv.o, "type", "text")
    j_kall(sv.o, "text", sv.x)
    j_end(sv.o)
    if st_size(sv.st, blob) > 0 {
        sv.z.n = 0
        st_get(sv.st, blob, sv.z)
        mut from = 0
        for i in irange(0, sv.z.n) {
            if sv.z.d[i] == 10 { j_raw(sv.o, sv.z.d, from, i - from) ; from = i + 1 }
        }
    }
    j_shut(sv.o)
    j_key(sv.o, "structuredContent")
    put_slice(sv.o, sv.y.d, 0, sv.y.n)
    j_kbool(sv.o, "isError", false)
    rpc_done(sv, era)
}

// The row of hp of a request of a cell, found by the text with its id
fn rq_helper(sv: Server, id: int) -> int {
    for r in irange(0, sv.rq.n) { if tb(sv.rq, r, 0) != 0 && tb(sv.rq, r, R_ID()) == id { return tb(sv.rq, r, R_SRV()) - 1 } }
    return 0 - 1
}

// A call that could not be done, with the advice in `text`: the model reads it and repairs the call
fn tool_error(mut sv: Server, era: int, id: int, text: Bytes) {
    if era == 2 { cli_error(sv, text) ; return }
    if era == 3 { if sv.op.helper > 0 { help_not(sv, sv.op.helper - 1, "Failed", text) } else { help_not(sv, rq_helper(sv, id), "Failed", text) } ; return }
    mut t = bytes_new(text.n + 16)
    put_plain(t, text.d, 0, min2(text.n, 8000))
    rpc_answer(sv, era, id)
    j_key(sv.o, "content")
    j_arr(sv.o)
    j_obj(sv.o)
    j_kstr(sv.o, "type", "text")
    j_kall(sv.o, "text", t)
    j_end(sv.o)
    j_shut(sv.o)
    j_kbool(sv.o, "isError", true)
    rpc_done(sv, era)
}

// ---- answers as text -------------------------------------------------------------------------------------------------------
fn tell(j: Json, i: int, mut o: Bytes) {
    let k = js_kind(j, i)
    if k == 5 { put_plain(o, j.d.d, js_at(j, i), js_size(j, i)) ; return }
    if k >= 0 {
        mut t = bytes_new(64)
        sc_free(j, i, t)
        put_slice(o, t.d, 0, t.n)
    }
}

// "KEY value" on a line of its own, if the field is there
fn tell_field(j: Json, i: int, key: str, name: str, mut o: Bytes) {
    let v = js_get(j, i, key)
    if v < 0 { return }
    put(o, 10)
    put_str(o, name)
    tell(j, v, o)
}

// Each element of a list on a line of its own
fn tell_list(j: Json, i: int, key: str, name: str, mut o: Bytes) {
    let v = js_get(j, i, key)
    if js_kind(j, v) != 6 { return }
    mut k = v + 2
    while k < js_next(j, v) {
        put(o, 10)
        put_str(o, name)
        tell(j, k, o)
        k = js_next(j, k)
    }
}

fn tell_diags(j: Json, i: int, mut o: Bytes) {
    let v = js_get(j, i, "diags")
    if js_kind(j, v) != 6 { return }
    mut k = v + 2
    while k < js_next(j, v) {
        put(o, 10)
        tell(j, js_get(j, k, "code"), o)
        put_str(o, " at ")
        tell(j, js_get(j, k, "at"), o)
        if js_get(j, k, "in") >= 0 { put_str(o, " in ") ; tell(j, js_get(j, k, "in"), o) }
        put_str(o, ": ")
        tell(j, js_get(j, k, "msg"), o)
        tell_field(j, k, "want", "  want ", o)
        tell_field(j, k, "got", "  got ", o)
        tell_list(j, k, "why", "  why ", o)
        tell_list(j, k, "near", "  exists ", o)
        let f = js_get(j, k, "fix")
        if js_kind(j, f) == 6 {
            mut x = f + 2
            while x < js_next(j, f) {
                put(o, 10)
                put_str(o, "  fix ") ; tell(j, js_get(j, x, "id"), o) ; put_str(o, ": ")
                if js_get(j, x, "title") >= 0 { tell(j, js_get(j, x, "title"), o) ; put_str(o, " | ") }
                tell(j, js_get(j, x, "line"), o)
                if js_get(j, x, "then") >= 0 { put_str(o, " | then: ") ; tell(j, js_get(j, x, "then"), o) }
                x = js_next(j, x)
            }
        }
        if js_int(j, js_get(j, k, "more"), 0) > 0 { put_str(o, " (") ; tell(j, js_get(j, k, "more"), o) ; put_str(o, " more follow from it)") }
        k = js_next(j, k)
    }
}

fn tell_us(j: Json, i: int, key: str, name: str, mut o: Bytes) {
    let v = js_get(j, i, key)
    if js_kind(j, v) != 3 { return }
    let us = js_int(j, v, 0)
    put_str(o, name)
    if us < 10000 { put_int(o, us) ; put_str(o, " us") } else { put_int(o, us / 1000) ; put_str(o, " ms") }
}

fn tell_result(j: Json, tool: int, mut o: Bytes) {
    if tool == T_RUN() { tell_run(j, o) }
    if tool == T_SEARCH() { tell_search(j, o) }
    if tool == T_CHECK() { tell_check(j, o) }
    if tool == T_EDIT() { tell_edit(j, o) }
    if tool == T_TEST() { tell_test(j, o) }
    if tool == T_PROVE() { tell_prove(j, o) }
    tell_field(j, 0, "note", "note: ", o)
}

fn tell_run(j: Json, mut o: Bytes) {
    tell(j, js_get(j, 0, "status"), o)
    let v = js_get(j, 0, "value")
    if v >= 0 { put(o, 32) ; tell(j, v, o) }
    let t = js_get(j, 0, "type")
    if t >= 0 { put_str(o, " : ") ; tell(j, t, o) }
    tell_list(j, 0, "fixed", "repaired ", o)
    let p = js_get(j, 0, "trap")
    if p >= 0 {
        put(o, 10)
        put_str(o, "trap ") ; tell(j, js_get(j, p, "kind"), o) ; put_str(o, " at ") ; tell(j, js_get(j, p, "at"), o) ; put_str(o, ": ") ; tell(j, js_get(j, p, "msg"), o)
        tell_list(j, p, "vars", "  ", o)
        tell_list(j, p, "trace", "  from ", o)
    }
    let tests = js_get(j, 0, "tests")
    if tests >= 0 {
        put(o, 10) ; put_str(o, "tests: ") ; tell(j, js_get(j, tests, "passed"), o) ; put_str(o, " passed, ") ; tell(j, js_get(j, tests, "failed"), o) ; put_str(o, " failed")
        tell_list(j, tests, "fails", "  ", o)
    }
    tell_diags(j, 0, o)
    tell_field(j, 0, "card", "", o)
    if js_get(j, 0, "out") >= 0 { put(o, 10) ; put_str(o, "printed:") ; put(o, 10) ; tell(j, js_get(j, 0, "out"), o) }
    tell_list(j, 0, "needs", "needs ", o)
    tell_list(j, 0, "did", "did: ", o)
    tell_list(j, 0, "links", "complete: ", o)
    tell_field(j, 0, "job", "job ", o)
    tell_field(j, 0, "session", "session ", o)
    if js_get(j, 0, "cell") >= 0 { put_str(o, "  cell ") ; tell(j, js_get(j, 0, "cell"), o) }
    let c = js_get(j, 0, "cost")
    if c >= 0 {
        tell_us(j, c, "compile_us", "  compile ", o) ; tell_us(j, c, "run_us", "  run ", o)
        if js_true(j, js_get(j, c, "nan")) { put_str(o, "  a NaN was made") }
    }
}

fn tell_search(j: Json, mut o: Bytes) {
    let v = js_get(j, 0, "hits")
    let more = js_int(j, js_get(j, 0, "more"), 0)
    if js_count(j, v) == 0 { put_str(o, "nothing found") }
    mut k = v + 2
    mut first = true
    while k < js_next(j, v) {
        if !first { put(o, 10) }
        first = false
        // The signature of a module function by itself omits the path needed to call it.
        let name = js_get(j, k, "name")
        for i in irange(js_at(j, name), js_at(j, name) + js_size(j, name)) {
            if j.d.d[i] == 46 { tell(j, name, o) ; put_str(o, "  ") ; break }
        }
        tell(j, js_get(j, k, "sig"), o)
        if js_get(j, k, "at") >= 0 { put_str(o, "  // ") ; tell(j, js_get(j, k, "at"), o) }
        tell_field(j, k, "doc", "  ", o)
        if js_get(j, k, "quote") >= 0 { put(o, 10) ; put_str(o, "  ") ; tell(j, js_get(j, k, "from"), o) ; put_str(o, " says: ") ; tell(j, js_get(j, k, "quote"), o) }
        tell_field(j, k, "example", "  example: ", o)
        tell_field(j, k, "src", "  source: ", o)
        tell_list(j, k, "refs", "  used at ", o)
        k = js_next(j, k)
    }
    if more > 0 { put(o, 10) ; put_int(o, more) ; put_str(o, " more hits: narrow the query or raise `limit`") }
}

fn tell_check(j: Json, mut o: Bytes) {
    if js_true(j, js_get(j, 0, "ok")) { put_str(o, "ok") } else { tell(j, js_get(j, 0, "errors"), o) ; put_str(o, " errors") }
    if js_int(j, js_get(j, 0, "notes"), 0) > 0 { put_str(o, ", ") ; tell(j, js_get(j, 0, "notes"), o) ; put_str(o, " notes") }
    tell_diags(j, 0, o)
    let h = js_get(j, 0, "holes")
    if js_kind(j, h) == 6 {
        mut k = h + 2
        while k < js_next(j, h) {
            put(o, 10)
            tell(j, js_get(j, k, "id"), o) ; put_str(o, " at ") ; tell(j, js_get(j, k, "at"), o) ; put_str(o, " wants ") ; tell(j, js_get(j, k, "want"), o)
            tell_list(j, k, "fits", "  fits ", o)
            tell_list(j, k, "scope", "  in scope ", o)
            k = js_next(j, k)
        }
    }
    tell_list(j, 0, "fixed", "repaired ", o)
    tell_tries(j, "errors", " errors", o)
    tell_field(j, 0, "cell", "cell ", o)
    tell_field(j, 0, "rev", "rev ", o)
}

fn tell_tries(j: Json, key: str, unit: str, mut o: Bytes) {
    let t = js_get(j, 0, "tries")
    if js_kind(j, t) != 6 { return }
    mut k = t + 2
    while k < js_next(j, t) {
        put(o, 10)
        put_str(o, "try ") ; tell(j, js_get(j, k, "i"), o) ; put_str(o, ": ")
        if js_true(j, js_get(j, k, "ok")) { put_str(o, "ok") } else { tell(j, js_get(j, k, key), o) ; put_str(o, unit) }
        if js_get(j, k, "first") >= 0 { put_str(o, ", first: ") ; tell(j, js_get(j, k, "first"), o) }
        k = js_next(j, k)
    }
}

fn tell_edit(j: Json, mut o: Bytes) {
    tell(j, js_get(j, 0, "status"), o)
    let f = js_get(j, 0, "files")
    mut k = f + 2
    while k < js_next(j, f) {
        put(o, 10)
        tell(j, js_get(j, k, "path"), o) ; put_str(o, " +") ; tell(j, js_get(j, k, "added"), o) ; put_str(o, " -") ; tell(j, js_get(j, k, "removed"), o)
        k = js_next(j, k)
    }
    tell_diags(j, 0, o)
    tell_list(j, 0, "contracts", "contract ", o)
    tell_list(j, 0, "costs", "costs more: ", o)
    let t = js_get(j, 0, "tests")
    if t >= 0 {
        put(o, 10)
        put_str(o, "tests: ") ; tell(j, js_get(j, t, "passed"), o) ; put_str(o, " passed, ") ; tell(j, js_get(j, t, "failed"), o) ; put_str(o, " failed")
        tell_list(j, t, "fails", "  ", o)
    }
    if js_get(j, 0, "diff") >= 0 { put(o, 10) ; tell(j, js_get(j, 0, "diff"), o) }
    tell_field(j, 0, "cell", "cell ", o)
    tell_field(j, 0, "rev", "rev ", o)
}

fn tell_test(j: Json, mut o: Bytes) {
    tell(j, js_get(j, 0, "status"), o)
    put_str(o, ": ") ; tell(j, js_get(j, 0, "passed"), o) ; put_str(o, " passed, ") ; tell(j, js_get(j, 0, "failed"), o) ; put_str(o, " failed, ")
    tell(j, js_get(j, 0, "skipped"), o) ; put_str(o, " skipped")
    let f = js_get(j, 0, "fails")
    mut k = f + 2
    while k < js_next(j, f) {
        put(o, 10)
        tell(j, js_get(j, k, "name"), o) ; put_str(o, " at ") ; tell(j, js_get(j, k, "at"), o) ; put_str(o, ": ") ; tell(j, js_get(j, k, "msg"), o)
        tell_field(j, k, "want", "  want ", o)
        tell_field(j, k, "got", "  got ", o)
        tell_field(j, k, "input", "  input ", o)
        tell_field(j, k, "seed", "  seed ", o)
        k = js_next(j, k)
    }
    tell_diags(j, 0, o)
    tell_field(j, 0, "job", "job ", o)
}

fn tell_prove(j: Json, mut o: Bytes) {
    tell(j, js_get(j, 0, "verdict"), o)
    let g = js_get(j, 0, "goals")
    mut k = g + 2
    while k < js_next(j, g) {
        put(o, 10)
        put_str(o, "goal ") ; tell(j, js_get(j, k, "id"), o) ; put_str(o, " at ") ; tell(j, js_get(j, k, "at"), o) ; put_str(o, ": ") ; tell(j, js_get(j, k, "want"), o)
        tell_list(j, k, "facts", "  known ", o)
        tell_list(j, k, "near", "  missing ", o)
        k = js_next(j, k)
    }
    tell_tries(j, "verdict", "", o)
    tell_list(j, 0, "cex", "breaks with ", o)
    tell_list(j, 0, "assumed", "assumed ", o)
    put(o, 10) ; put_str(o, "steps ") ; tell(j, js_get(j, 0, "steps"), o)
}
