// What agents see: six tools, resources, prompts, completion. The definitions of the tools are in agent/tools.json and are used
// three times: for the client, to check arguments, to shape answers.

fn T_SEARCH() -> int { return 1 }
fn T_RUN() -> int { return 2 }
fn T_CHECK() -> int { return 3 }
fn T_EDIT() -> int { return 4 }
fn T_TEST() -> int { return 5 }
fn T_PROVE() -> int { return 6 }
fn T_DOC() -> int { return 7 }       // not a tool: a resource whose text a worker makes

fn T_MEASURE() -> int { return 8 }   // not a tool: dev.bench and dev.why

fn CODE_MAX() -> int { return 262144 }

// Settings and counters. outer: cells may run without a lock of our own; json: the command line prints structured answers
// role: 0 everything, 1 read (no edit, nothing outside but reading the project), 2 prove (edits change bodies, lemmas and clauses of loops
// only), 9 `rush mcp add` is looking at a server. conf: mark of the file of the user; code: exit status of the command line; helper: row + 1
// of hp for calls from a cell; misses: text with names that do not exist
// wrong: its first message; asked: the last question and what became of it. tried: text of the last cell that was rejected; late: the last cell declared tests and was rejected, so they do not exist
struct Opts { outer: int, debug: int, cores: int, order: int, kept: int, json: int, kq: int, role: int, conf: int, code: int, helper: int, misses: int, mem: int, time: int, disk: int, play: int, all: int, told: int, hurry: int, late: int, benches: int, tried: int, wrong: int, asked: int }

// The tool with this number in tools.json
fn tool_node(s: Json, tool: int) -> int {
    let list = js_get(s, 0, "tools")
    mut k = list + 2
    for i in irange(1, tool) { k = js_next(s, k) }
    return k
}
fn tool_number(sv: Server, name: int) -> int {
    for t in irange(1, 7) {
        let n = js_get(sv.sch, tool_node(sv.sch, t), "name")
        if js_size(sv.sch, n) == js_size(sv.q, name) {
            if same_run(sv.sch.d.d, js_at(sv.sch, n), sv.q.d.d, js_at(sv.q, name), js_size(sv.q, name)) { return t }
        }
    }
    return 0
}

// The definitions as clients get them: compact, references replaced
fn tool_texts(mut sv: Server) {
    let list = js_get(sv.sch, 0, "tools")
    sv.tx.tools.n = 0
    j_arr(sv.tx.tools)
    mut k = list + 2
    while k < js_next(sv.sch, list) {
        sc_inline(sv.sch, k, sv.tx.tools)
        k = js_next(sv.sch, k)
    }
    j_shut(sv.tx.tools)
}

// ---- the card inside of other texts -------------------------------------------------------------------
// {card NAME} in instructions and descriptions stands for a part of spec/card.md, so the text exists once. first: the first
// paragraph, code: the example, table: the rows of the table, any other name: the paragraph that begins with **NAME.**
fn card_part(card: Bytes, name: Bytes, mut o: Bytes) {
    mut from = 0 - 1
    mut head = bytes_new(32)
    put_str(head, "**") ; put_slice(head, name.d, 0, name.n) ; put_str(head, ".**")
    let first = name_eq(name, "first")
    let code = name_eq(name, "code")
    let table = name_eq(name, "table")
    for i in irange(0, card.n) {
        if i == 0 || card.d[max2(i - 1, 0)] == 10 {
            if from < 0 {
                if first && i > 0 && card.d[i] != 10 { from = i }
                if code && run_is(card.d, i, card.n, "```rush") { from = i }
                if table && run_is(card.d, i, card.n, "| ---") { mut z = i ; while z < card.n && card.d[z] != 10 { z += 1 } ; from = z + 1 }
                if !first && !code && !table && i + head.n < card.n { if same_run(card.d, i, head.d, 0, head.n) { from = i } }
            } else {
                mut ends = i > from && (card.d[i] == 10 || run_is(card.d, i, card.n, "**"))
                if code { ends = i > from && run_is(card.d, i, card.n, "```") }
                if table { ends = i >= from && card.d[i] != 124 }
                if ends {
                    if code { put_slice(o, card.d, from, i + 3 - from) } else { put_slice(o, card.d, from, i - 1 - from) }
                    return
                }
            }
        }
    }
    if from >= 0 { put_slice(o, card.d, from, card.n - from) }
    while o.n > 0 && o.d[o.n - 1] == 10 { o.n -= 1 }
}

// json: the text is inside of a JSON text
fn card_fill(card: Bytes, t: Bytes, json: bool, mut o: Bytes) {
    mut i = 0
    while i < t.n {
        if t.d[i] == 123 && run_is(t.d, i, t.n, "{card ") {
            mut z = i
            while z < t.n && t.d[z] != 125 { z += 1 }
            mut name = bytes_new(32)
            mut part = bytes_new(1024)
            put_slice(name, t.d, i + 6, z - i - 6)
            card_part(card, name, part)
            if json {
                mut q = bytes_new(part.n + 64)
                j_quote(q, part.d, 0, part.n)
                put_slice(o, q.d, 1, q.n - 2)
            } else { put_slice(o, part.d, 0, part.n) }
            i = z + 1
        } else { put(o, t.d[i]) ; i += 1 }
    }
}

// An empty object at the end of the tape, for arguments that were left out
fn js_none(mut j: Json) -> int {
    let at = j.t.n
    ints_push(j.t, 7 + ((at + 2) << 4))
    ints_push(j.t, 0)
    return at
}

// ---- calling a tool ----------------------------------------------------------------------------------
fn tool_call(mut sv: Server, era: int, p: int) {
    let name = js_get(sv.q, p, "name")
    let id = sv.net.id
    if js_kind(sv.q, name) != 5 { rpc_fail(sv, id, 0 - 32602, "name of the tool is missing") ; return }
    let tool = tool_number(sv, name)
    if tool == 0 {
        sv.x.n = 0
        js_text(sv.q, name, sv.x)
        rpc_fail_with(sv, id, 0 - 32602, "Unknown tool: ", sv.x)
        return
    }
    mut args = js_get(sv.q, p, "arguments")
    if args < 0 { args = js_none(sv.q) }
    mut e = bytes_new(256)
    if sv.q.half > 0 {
        put_str(e, "The arguments contain half of a surrogate pair. Send the text as UTF-8, or write both halves.")
        tool_error(sv, era, id, e)
        return
    }
    // One edit without the brackets of a list, or the list written as a text
    if tool == T_EDIT() {
        let edits = js_get(sv.q, args, "edits")
        if js_kind(sv.q, edits) == 7 || js_kind(sv.q, edits) == 5 { if edits_listed(sv, p, args, edits) { tool_call(sv, era, 0) ; return } }
    }
    mut path = bytes_new(64)
    if !sc_check(sv.sch, js_get(sv.sch, tool_node(sv.sch, tool), "inputSchema"), sv.q, args, path, e) {
        put_str(e, ". Correct the arguments and call again.")
        tool_error(sv, era, id, e)
        return
    }
    if js_size(sv.q, js_get(sv.q, args, "code")) > CODE_MAX() {
        put_str(e, "`code` is longer than 256 KiB. Long text belongs into `input` or into a file of the project.")
        tool_error(sv, era, id, e)
        return
    }
    if era != 3 { conf_again(sv) }
    if js_get(sv.q, args, "cell") >= 0 || js_get(sv.q, args, "fix") >= 0 {
        // The choice of a repair: the arguments of the call that offered it are used again
        if tool_again(sv, tool, p, args, e) { tool_work(sv, era, tool, 0, js_get(sv.q, 0, "arguments")) } else { tool_error(sv, era, id, e) }
        return
    }
    tool_work(sv, era, tool, p, args)
}

// The call again in sv.q with `edits` as a list; false: it is none
fn edits_listed(mut sv: Server, p: int, args: int, edits: int) -> bool {
    mut list = bytes_new(1024)
    if js_kind(sv.q, edits) == 7 { put(list, 91) ; js_write(sv.q, edits, list) ; put(list, 93) } else {
        mut t = bytes_new(1024)
        js_text(sv.q, edits, t)
        if !json_load(sv.a, t.d, 0, t.n) { return false }
        if js_kind(sv.a, 0) == 7 { put(list, 91) ; js_write(sv.a, 0, list) ; put(list, 93) } else if js_kind(sv.a, 0) == 6 { js_write(sv.a, 0, list) } else { return false }
    }
    mut o = bytes_new(list.n + 1024)
    j_obj(o)
    j_key(o, "name") ; js_write(sv.q, js_get(sv.q, p, "name"), o)
    keep_field(sv, p, "_meta", o)
    keep_field(sv, p, "requestState", o)
    keep_field(sv, p, "inputResponses", o)
    j_key(o, "arguments")
    j_obj(o)
    mut i = args + 2
    while i < js_next(sv.q, args) {
        js_write(sv.q, i, o) ; put(o, 58)
        if js_is(sv.q, i, "edits") { put_slice(o, list.d, 0, list.n) } else { js_write(sv.q, i + 2, o) }
        i = js_next(sv.q, i + 2)
    }
    j_end(o)
    j_end(o)
    return json_load(sv.q, o.d, 0, o.n)
}

// The row of keep with the id of an answer, -1 = none
fn keep_find(sv: Server, id: Bytes) -> int {
    for k in irange(0, sv.keep.n) { if tb(sv.keep, k, 0) != 0 { if st_is(sv.st, tb(sv.keep, k, 1), id) { return k } } }
    return 0 - 1
}

// Puts the whole call together in sv.q: the arguments that were kept, those that are given now, and the list of all choices so far
fn tool_again(mut sv: Server, tool: int, p: int, args: int, mut e: Bytes) -> bool {
    let fix = js_get(sv.q, args, "fix")
    mut id = bytes_new(32)
    js_text(sv.q, js_get(sv.q, args, "cell"), id)
    if id.n == 0 || js_count(sv.q, fix) <= 0 || js_get(sv.q, args, "code") >= 0 || js_get(sv.q, args, "edits") >= 0 || js_get(sv.q, args, "tries") >= 0 {
        put_str(e, "`cell` and `fix` belong together and replace the text: the `cell` of the answer that offered the repairs, and their ids, for example fix: [")
        put(e, 34) ; put_str(e, "F1") ; put(e, 34) ; put_str(e, "].")
        return false
    }
    let k = keep_find(sv, id)
    mut kept = bytes_new(1024)
    if k >= 0 { st_get(sv.st, tb(sv.keep, k, 5), kept) }
    mut good = kept.n > 0
    if good { good = tb(sv.keep, k, 4) == tool }
    if good { good = json_load(sv.a, kept.d, 0, kept.n) }
    if !good {
        put_str(e, "No text of this tool is kept under `cell` ") ; put_plain(e, id.d, 0, min2(id.n, 40)) ; put_str(e, ". Send the text again, with the repair made.")
        return false
    }
    mut o = bytes_new(kept.n + 256)
    j_obj(o)
    j_key(o, "name") ; js_write(sv.q, js_get(sv.q, p, "name"), o)
    keep_field(sv, p, "_meta", o)
    keep_field(sv, p, "requestState", o)
    keep_field(sv, p, "inputResponses", o)
    j_key(o, "arguments")
    j_obj(o)
    mut i = 2
    while i < js_next(sv.a, 0) {
        if !js_starts(sv.a, i, 0, "fixes") && js_find(sv.q, args, sv.a.d.d, js_at(sv.a, i), js_size(sv.a, i)) < 0 {
            js_write(sv.a, i, o)
            put(o, 58)
            js_write(sv.a, i + 2, o)
        }
        i = js_next(sv.a, i + 2)
    }
    i = args + 2
    while i < js_next(sv.q, args) {
        if !js_is(sv.q, i, "cell") && !js_is(sv.q, i, "fix") {
            js_write(sv.q, i, o)
            put(o, 58)
            js_write(sv.q, i + 2, o)
        }
        i = js_next(sv.q, i + 2)
    }
    j_key(o, "fixes")
    j_arr(o)
    let old = js_get(sv.a, 0, "fixes")
    if js_kind(sv.a, old) == 6 { i = old + 2 ; while i < js_next(sv.a, old) { js_write(sv.a, i, o) ; i = js_next(sv.a, i) } }
    js_write(sv.q, fix, o)
    j_shut(o)
    j_end(o)
    j_end(o)
    return json_load(sv.q, o.d, 0, o.n)
}
fn keep_field(sv: Server, p: int, key: str, mut o: Bytes) {
    let i = js_get(sv.q, p, key)
    if i >= 0 { j_key(o, key) ; js_write(sv.q, i, o) }
}

fn tool_work(mut sv: Server, era: int, tool: int, p: int, args: int) {
    if tool == T_RUN() { tool_run(sv, era, p, args) ; return }
    pj_scan(sv, false)
    if tool == T_EDIT() { tool_edit(sv, era, p, args) ; return }
    let r = rq_new(sv, era, tool, p)
    let u = run_new(sv, r, tool)
    tb_set(sv.rq, r, R_WAIT(), sv.now + 100000000000)
    run_message(sv, u, tool, args)
    if tool == T_TEST() || tool == T_PROVE() { edit_cells(sv, u) }
}

// The request for the worker: {"op": NAME, "args": {...}}
fn run_message(mut sv: Server, u: int, tool: int, args: int) {
    sv.t.n = 0
    j_obj(sv.t)
    j_key(sv.t, "op")
    let n = js_get(sv.sch, tool_node(sv.sch, tool), "name")
    j_bytes(sv.t, sv.sch.d.d, js_at(sv.sch, n), js_size(sv.sch, n))
    j_key(sv.t, "args")
    js_write(sv.q, args, sv.t)
    if sv.op.role == 2 { j_kstr(sv.t, "role", "prove") }
    j_end(sv.t)
    st_add(sv.st, tb(sv.run, u, U_MSG()), sv.t)
    run_args(sv, u, args)
}

// The arguments of a call, for the case that its answer offers repairs
fn run_args(mut sv: Server, u: int, args: int) {
    sv.x.n = 0
    js_write(sv.q, args, sv.x)
    tb_set(sv.run, u, U_ARGS(), st_of(sv.st, sv.x))
}

fn blank_text(j: Json, i: int) -> bool {
    let at = js_at(j, i)
    for k in irange(at, at + js_size(j, i)) {
        if j.d.d[k] != 32 && j.d.d[k] != 10 && j.d.d[k] != 9 && j.d.d[k] != 13 { return false }
    }
    return true
}

fn tool_run(mut sv: Server, era: int, p: int, args: int) {
    let id = sv.net.id
    mut e = bytes_new(256)
    let state = js_get(sv.q, p, "requestState")
    let wait = js_int(sv.q, js_get(sv.q, args, "wait_ms"), 10000)
    let until = sv.now + min2(max2(wait, 0), 110000) * 1000000
    mut dig = bytes_new(64)
    args_digest(sv, args, dig)
    if js_kind(sv.q, state) == 5 && era == 1 { tool_resume(sv, p, state, dig, until) ; return }
    // The session
    mut se = 0 - 1
    let name = js_get(sv.q, args, "session")
    if js_size(sv.q, name) > 0 {
        sv.y.n = 0
        js_text(sv.q, name, sv.y)
        se = se_find(sv, sv.y)
        if se < 0 {
            put_str(e, "Unknown or expired session `") ; put_slice(e, sv.y.d, 0, min2(sv.y.n, 40))
            put_str(e, "`. Sessions end after 30 minutes without use, when many others are used, and with the server. Send the cell again without `session`, together with the definitions it needs.")
            tool_error(sv, era, id, e)
            return
        }
    }
    let code = js_get(sv.q, args, "code")
    if js_size(sv.q, js_get(sv.q, args, "stop")) > 0 {
        sv.y.n = 0
        js_text(sv.q, js_get(sv.q, args, "stop"), sv.y)
        if !tool_stop(sv, era, p, blank_text(sv.q, code)) { return }
    }
    if blank_text(sv.q, code) { tool_wait(sv, era, p, se, until) ; return }
    // What the model asks for
    mut lines = bytes_new(256)
    let allow = js_get(sv.q, args, "allow")
    if js_kind(sv.q, allow) == 6 {
        mut k = allow + 2
        mut n = 0
        while k < js_next(sv.q, allow) {
            mut one = bytes_new(128)
            put_str(e, "`allow[") ; put_int(e, n) ; put_str(e, "]`: ")
            if !door_wish(sv, sv.q.d.d, js_at(sv.q, k), js_at(sv.q, k) + js_size(sv.q, k), one, e) || n >= 32 {
                put_str(e, ". Correct the right and call again.")
                tool_error(sv, era, id, e)
                return
            }
            e.n = 0
            put_slice(lines, one.d, 0, one.n)
            put(lines, 10)
            k = js_next(sv.q, k)
            n += 1
        }
    }
    pj_scan(sv, false)
    if se < 0 { se = se_new(sv) } else { se_unblock(sv, se) }
    let r = rq_new(sv, era, T_RUN(), p)
    let u = run_new(sv, r, T_RUN())
    tb_set(sv.rq, r, R_WAIT(), until)
    tb_set(sv.run, u, U_SE(), se + 1)
    tb_set(sv.run, u, U_DIG(), st_of(sv.st, dig))
    tb_set(sv.run, u, U_SENT(), b2i(js_size(sv.q, name) > 0))
    st_add(sv.st, tb(sv.run, u, U_ALLOW()), lines)
    tb_set(sv.se, se, S_USED(), sv.now)
    sv.y.n = 0
    js_text(sv.q, code, sv.y)
    tb_set(sv.run, u, U_CODE(), st_of(sv.st, sv.y))
    sv.t.n = 0
    j_obj(sv.t)
    j_kstr(sv.t, "op", "run")
    j_key(sv.t, "args")
    j_obj(sv.t)
    j_kall(sv.t, "code", sv.y)
    if js_get(sv.q, args, "input") >= 0 { j_key(sv.t, "input") ; js_write(sv.q, js_get(sv.q, args, "input"), sv.t) }
    if js_get(sv.q, args, "fixes") >= 0 { j_key(sv.t, "fixes") ; js_write(sv.q, js_get(sv.q, args, "fixes"), sv.t) }
    j_kint(sv.t, "cell", tb(sv.se, se, S_CELLS()) + 1)
    j_end(sv.t)
    j_end(sv.t)
    st_add(sv.st, tb(sv.run, u, U_MSG()), sv.t)
    run_args(sv, u, args)
}

// Digest of the arguments: a question belongs to exactly this call
fn args_digest(mut sv: Server, args: int, mut o: Bytes) {
    sv.t.n = 0
    js_canon(sv.q, args, sv.t)
    mut d = bytes_new(32)
    sha256(sv.s, sv.t.d, 0, sv.t.n, d)
    put_hexes(o, d.d, 0, 16)
}

// A cell of this session waits for an answer of the user, but the client goes on with another one: the old question is dropped
fn se_unblock(mut sv: Server, se: int) {
    let b = tb(sv.se, se, S_BUSY()) - 1
    if b >= 0 {
        if tb(sv.run, b, 0) == 3 && tb(sv.run, b, U_RQ()) == 0 { run_stop(sv, b) }
    }
}

// The client brings the answer of the user (new revision)
fn tool_resume(mut sv: Server, p: int, state: int, dig: Bytes, until: int) {
    mut t = bytes_new(256)
    js_text(sv.q, state, t)
    let u = state_run(sv, t, dig)
    if u < 0 {
        mut e = bytes_new(256)
        put_str(e, "This question was already answered, is too old, or belongs to another call. Send the call again without `requestState`: the user is asked again.")
        tool_error(sv, 1, sv.net.id, e)
        return
    }
    let r = rq_new(sv, 1, T_RUN(), p)
    tb_set(sv.rq, r, R_RUN(), u + 1)
    tb_set(sv.rq, r, R_WAIT(), until)
    tb_set(sv.run, u, U_RQ(), r + 1)
    run_answered(sv, u, js_get(sv.q, js_get(sv.q, p, "inputResponses"), "grant"))
}

// An empty cell waits for the job of the session
// Ends the job whose id is in sv.y. True: the cell that came with it goes on
fn tool_stop(mut sv: Server, era: int, p: int, only: bool) -> bool {
    let u = run_find(sv, sv.y)
    if u < 0 {
        mut e = bytes_new(200)
        put_str(e, "There is no job `") ; put_plain(e, sv.y.d, 0, min2(sv.y.n, 40)) ; put_str(e, "`: it has ended and its result was fetched, or it never began. dev.jobs() lists those that run.")
        tool_error(sv, era, sv.net.id, e)
        return false
    }
    let ended = tb(sv.run, u, 0) == 4
    if !ended { run_halt(sv, u) }
    if !only { return true }
    let r = rq_new(sv, era, T_RUN(), p)
    sv.t.n = 0
    j_obj(sv.t)
    j_kstr(sv.t, "status", "ok")
    if ended { j_kstr(sv.t, "note", "It had ended by itself; its result waits: `run` with an empty `code` and its session, or dev.job(id).") } else { j_kstr(sv.t, "note", "Stopped. The values of its session are as before it.") }
    j_end(sv.t)
    answer_send(sv, r, T_RUN(), 0)
    rq_free(sv, r)
    return false
}

fn tool_wait(mut sv: Server, era: int, p: int, se: int, until: int) {
    mut u = 0 - 1
    if se >= 0 {
        for i in irange(0, sv.run.n) {
            if tb(sv.run, i, 0) != 0 && tb(sv.run, i, U_SE()) == se + 1 && tb(sv.run, i, U_RQ()) == 0 && tb(sv.run, i, 0) != 3 { u = i }
        }
    }
    if u < 0 {
        mut e = bytes_new(128)
        if se < 0 { put_str(e, "`code` is missing. (An empty cell waits for the job of a session: give its `session`.)") } else { put_str(e, "Nothing is running in this session, and there is no result that you have not seen.") }
        tool_error(sv, era, sv.net.id, e)
        return
    }
    let r = rq_new(sv, era, tb(sv.run, u, U_TOOL()), p)
    tb_set(sv.rq, r, R_WAIT(), until)
    tb_set(sv.rq, r, R_RUN(), u + 1)
    run_fetch(sv, u, r)
}

// Connects a request with a run that nobody waits for; an answer that is there already is sent at once
fn run_fetch(mut sv: Server, u: int, r: int) {
    tb_set(sv.run, u, U_RQ(), r + 1)
    if tb(sv.run, u, 0) != 4 { return }
    sv.t.n = 0
    st_get(sv.st, tb(sv.run, u, U_RES()), sv.t)
    answer_send(sv, r, tb(sv.run, u, U_TOOL()), tb(sv.run, u, U_BLOB()))
    rq_free(sv, r)
    run_free(sv, u)
}

// ---- resources ---------------------------------------------------------------------------------------------
fn LANGS() -> str { return "rust python swift typescript cpp cuda metal" }

// Calls for each word of a text: the word number i goes to o; false behind the last one
fn word_at(s: str, i: int, mut o: Bytes) -> bool {
    mut k = 0
    mut at = 0
    let n = len(s)
    while at < n {
        mut z = at
        while z < n && s[z] != 32 { z += 1 }
        if k == i {
            for c in irange(at, z) { put(o, s[c]) }
            return true
        }
        k += 1
        at = z + 1
    }
    return false
}

fn home_file(mut sv: Server, name: str, mut o: Bytes) -> bool {
    mut n = bytes_new(64)
    put_str(n, name)
    return home_read(sv, n, o)
}
// A file that belongs to the toolchain
fn home_read(mut sv: Server, name: Bytes, mut o: Bytes) -> bool {
    mut t = bytes_new(256)
    put_slice(t, sv.tx.home.d, 0, sv.tx.home.n)
    put(t, 47)
    put_slice(t, name.d, 0, name.n)
    return tool_file(sv.s, t, o)
}

fn resource_line(mut sv: Server, uri: str, name: str, title: str, about: str, prio: str) {
    j_obj(sv.o)
    j_kstr(sv.o, "uri", uri)
    resource_facts(sv, name, title, about, prio)
}
fn resource_facts(mut sv: Server, name: str, title: str, about: str, prio: str) {
    j_kstr(sv.o, "name", name)
    j_kstr(sv.o, "title", title)
    j_kstr(sv.o, "description", about)
    j_kstr(sv.o, "mimeType", "text/markdown")
    if len(prio) > 0 {
        j_key(sv.o, "annotations")
        j_obj(sv.o)
        j_key(sv.o, "audience") ; j_arr(sv.o) ; j_str(sv.o, "assistant") ; j_shut(sv.o)
        j_key(sv.o, "priority") ; put_str(sv.o, prio)
        j_end(sv.o)
    }
    j_end(sv.o)
}

fn resources_list(mut sv: Server, era: int) {
    rpc_answer(sv, era, sv.net.id)
    j_key(sv.o, "resources")
    j_arr(sv.o)
    resource_line(sv, "rush://card", "card", "Rush in one page", "The language and what differs from Rust, Swift, C++ and Python. Read it before the first line of code.", "1.0")
    resource_line(sv, "rush://card/library", "card-library", "The large parts of the library", "3D, language models, HTTP, SQL, command line, tensors: a short program for each. Read the section you need before you write one.", "0.9")
    for i in irange(0, 16) {
        mut w = bytes_new(16)
        if !word_at(LANGS(), i, w) { break }
        mut uri = bytes_new(64)
        put_str(uri, "rush://card/from/") ; put_slice(uri, w.d, 0, w.n)
        j_obj(sv.o)
        j_kall(sv.o, "uri", uri)
        mut name = bytes_new(32)
        put_str(name, "from-") ; put_slice(name, w.d, 0, w.n)
        j_kall(sv.o, "name", name)
        name.n = 0
        put_str(name, "Coming from ") ; put_slice(name, w.d, 0, w.n)
        j_kall(sv.o, "title", name)
        j_kstr(sv.o, "description", "Habits that fail in Rush and what to write instead")
        j_kstr(sv.o, "mimeType", "text/markdown")
        j_end(sv.o)
    }
    resource_line(sv, "rush://grammar", "grammar", "Grammar", "The complete syntax", "")
    resource_line(sv, "rush://project", "project", "Project", "Files, modules and the present revision", "0.5")
    resource_line(sv, "rush://rights", "rights", "Rights", "What cells may do without a question, and what the user has allowed", "")
    j_shut(sv.o)
    rpc_keep(sv, era, 3600000, true)
    rpc_done(sv, era)
}

fn template_line(mut sv: Server, uri: str, name: str, title: str, about: str) {
    j_obj(sv.o)
    j_kstr(sv.o, "uriTemplate", uri)
    resource_facts(sv, name, title, about, "")
}

fn templates_list(mut sv: Server, era: int) {
    rpc_answer(sv, era, sv.net.id)
    j_key(sv.o, "resourceTemplates")
    j_arr(sv.o)
    template_line(sv, "rush://card/from/{language}", "card-from", "Coming from another language", "Habits that fail in Rush and what to write instead")
    template_line(sv, "rush://std/{module}", "std-module", "Module of the library", "Every public signature with one line of documentation")
    template_line(sv, "rush://diag/{code}", "diagnostic", "Explanation of an error code", "What is wrong, an example, the repair")
    template_line(sv, "rush://def/{name}", "definition", "Source of a definition", "A function or type of the project or the library, as written")
    template_line(sv, "rush://session/{id}", "session", "Cells of a session", "The code that was run, in order")
    template_line(sv, "rush://run/{id}/{part}", "run-part", "Complete text of an answer", "Part `out` or `value` of an answer that was cut")
    j_shut(sv.o)
    rpc_keep(sv, era, 3600000, true)
    rpc_done(sv, era)
}

fn resource_send(mut sv: Server, era: int, id: int, uri: Bytes, mime: str, text: Bytes, open: bool) {
    rpc_answer(sv, era, id)
    j_key(sv.o, "contents")
    j_arr(sv.o)
    j_obj(sv.o)
    j_kall(sv.o, "uri", uri)
    j_kstr(sv.o, "mimeType", mime)
    j_key(sv.o, "text")
    plain_quote(sv.o, text.d, 0, text.n)
    j_end(sv.o)
    j_shut(sv.o)
    if open { rpc_keep(sv, era, 3600000, true) } else { rpc_keep(sv, era, 0, false) }
    rpc_done(sv, era)
}

fn resource_read(mut sv: Server, era: int, p: int) {
    let u = js_get(sv.q, p, "uri")
    if js_kind(sv.q, u) != 5 { rpc_fail(sv, sv.net.id, 0 - 32602, "uri is missing") ; return }
    mut uri = bytes_new(64)
    js_text(sv.q, u, uri)
    mut o = bytes_new(4096)
    if run_is(uri.d, 0, uri.n, "rush://std/") || run_is(uri.d, 0, uri.n, "rush://def/") {
        // A worker writes this text
        pj_scan(sv, false)
        let r = rq_new(sv, era, T_DOC(), p)
        let w = run_new(sv, r, T_DOC())
        tb_set(sv.rq, r, R_WAIT(), sv.now + 60000000000)
        sv.t.n = 0
        j_obj(sv.t)
        j_kstr(sv.t, "op", "doc")
        j_key(sv.t, "args")
        j_obj(sv.t)
        j_kall(sv.t, "uri", uri)
        j_end(sv.t)
        j_end(sv.t)
        st_add(sv.st, tb(sv.run, w, U_MSG()), sv.t)
        tb_set(sv.run, w, U_CODE(), st_of(sv.st, uri))
        return
    }
    if resource_fixed(sv, uri, o) { resource_send(sv, era, sv.net.id, uri, "text/markdown", o, true) ; return }
    if resource_ours(sv, uri, o) { resource_send(sv, era, sv.net.id, uri, "text/plain", o, false) ; return }
    resource_missing(sv, sv.net.id, uri)
}

fn resource_missing(mut sv: Server, id: int, uri: Bytes) {
    mut m = bytes_new(32)
    put_str(m, "Resource not found")
    rpc_fail_begin(sv, id, 0 - 32602, m)
    j_key(sv.o, "data")
    j_obj(sv.o)
    j_kall(sv.o, "uri", uri)
    j_end(sv.o)
    rpc_fail_end(sv)
}

// Texts of the toolchain
fn resource_fixed(mut sv: Server, uri: Bytes, mut o: Bytes) -> bool {
    mut t = bytes_new(32)
    put_str(t, "rush://card")
    if buf_same(uri, t) { return home_file(sv, "spec/card.md", o) }
    t.n = 0
    put_str(t, "rush://card/library")
    if buf_same(uri, t) { return home_file(sv, "spec/card-library.md", o) }
    t.n = 0
    put_str(t, "rush://grammar")
    if buf_same(uri, t) {
        // Tokens and grammar, the first two sections of the chapter about syntax
        if !home_file(sv, "spec/01-syntax.md", o) { return false }
        for i in irange(1, o.n) { if o.d[i - 1] == 10 && run_is(o.d, i, o.n, "## 1.3") { o.n = i ; break } }
        return true
    }
    if run_is(uri.d, 0, uri.n, "rush://card/from/") {
        for i in irange(17, uri.n) {
            if !word_sign(uri.d[i]) { return false }
        }
        t.n = 0
        put_str(t, "agent/from/") ; put_slice(t, uri.d, 17, uri.n - 17) ; put_str(t, ".md")
        return home_read(sv, t, o)
    }
    if run_is(uri.d, 0, uri.n, "rush://diag/") {
        mut book = bytes_new(4096)
        if !home_file(sv, "agent/diag.md", book) { return false }
        return book_part(book, uri.d, 12, uri.n, o)
    }
    return false
}

// `## E0401 to E0406 ...` is about E0403 too
fn book_range(book: Bytes, p: int, d: u8_buf, at: int, n: int) -> bool {
    if p + 2 * n + 4 >= book.n || !run_is(book.d, p + n, book.n, " to ") { return false }
    for i in irange(0, n) { if book.d[p + i] != d[at + i] { if book.d[p + i] > d[at + i] { return false } ; break } }
    for k in irange(0, n) { if book.d[p + n + 4 + k] != d[at + k] { return book.d[p + n + 4 + k] > d[at + k] } }
    return true
}

// The chapter "## CODE ..." of a book
fn book_part(book: Bytes, d: u8_buf, at: int, last: int, mut o: Bytes) -> bool {
    let n = last - at
    if n < 2 || n > 12 { return false }
    mut from = 0
    for i in irange(0, book.n) {
        if i == 0 || book.d[max2(i - 1, 0)] == 10 { from = i }
        if from == i && run_is(book.d, i, book.n, "## ") {
            if i + 3 + n < book.n {
                if (same_run(book.d, i + 3, d, at, n) && !word_sign(book.d[i + 3 + n])) || book_range(book, i + 3, d, at, n) {
                    mut z = i + 3
                    while z < book.n && !(book.d[z - 1] == 10 && run_is(book.d, z, book.n, "## ")) { z += 1 }
                    put_slice(o, book.d, i + 1, z - i - 1)
                    return true
                }
            }
        }
    }
    return false
}

// Texts about this project and this server
fn resource_ours(mut sv: Server, uri: Bytes, mut o: Bytes) -> bool {
    if uri.n == 14 && run_is(uri.d, 0, uri.n, "rush://project") { pj_scan(sv, false) ; put_project(sv, o) ; return true }
    if uri.n == 13 && run_is(uri.d, 0, uri.n, "rush://rights") { put_rights(sv, o) ; return true }
    mut id = bytes_new(32)
    if run_is(uri.d, 0, uri.n, "rush://session/") {
        put_slice(id, uri.d, 15, uri.n - 15)
        let e = se_find(sv, id)
        if e < 0 { return false }
        mut log = bytes_new(1024)
        st_get(sv.st, tb(sv.se, e, S_LOG()), log)
        mut from = 0
        mut n = 0
        for i in irange(0, log.n) {
            if log.d[i] == 0 {
                n += 1
                put_str(o, "// cell ") ; put_int(o, n) ; put(o, 10)
                put_slice(o, log.d, from, i - from)
                from = i + 1
            }
        }
        if n == 0 { put_str(o, "// no cell has succeeded yet") }
        return true
    }
    if run_is(uri.d, 0, uri.n, "rush://run/") {
        mut z = 11
        while z < uri.n && uri.d[z] != 47 { put(id, uri.d[z]) ; z += 1 }
        let k = keep_find(sv, id)
        if k < 0 { return false }
        mut h = 0
        if run_is(uri.d, z, uri.n, "/out") && uri.n == z + 4 { h = tb(sv.keep, k, 2) }
        if run_is(uri.d, z, uri.n, "/value") && uri.n == z + 6 { h = tb(sv.keep, k, 3) }
        if h == 0 { return false }
        st_get(sv.st, h, o)
        return true
    }
    return false
}

fn put_project(mut sv: Server, mut o: Bytes) {
    if sv.pj.on == 0 { put_str(o, "No project: the server was not started in a project folder. Cells work, files are named with absolute paths.") ; return }
    put_str(o, "folder ") ; put_plain(o, sv.pl.root.d, 0, sv.pl.root.n) ; put(o, 10)
    put_str(o, "revision ") ; put_slice(o, sv.pj.rev.d, 0, sv.pj.rev.n) ; put(o, 10)
    mut n = 0
    for f in irange(0, sv.pj.f.n) {
        if tb(sv.pj.f, f, 0) == 1 {
            n += 1
            if n <= 2000 {
                mut t = bytes_new(128)
                st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), t)
                put_plain(o, t.d, 0, t.n)
                put(o, 32) ; put_int(o, tb(sv.pj.f, f, P_SIZE())) ; put(o, 10)
            }
        }
    }
    if n == 0 { put_str(o, "no source files yet: `edit` with op create makes the first one") }
}

fn put_rights(mut sv: Server, mut o: Bytes) {
    put_str(o, "Without a question: time, random numbers, the GPU, printing, a private folder (fs.temp_dir())")
    if sv.pj.on == 1 { put_str(o, ", reading the files of the project except names that begin with a dot") }
    put(o, 46) ; put(o, 10)
    if sv.tx.grants.n > 0 { put_str(o, "Allowed by the user for this project:") ; put(o, 10) }
    mut from = 0
    for i in irange(0, sv.tx.grants.n) {
        if sv.tx.grants.d[i] == 10 {
            put_right(sv.pl, sv.tx.grants.d, from, i, o)
            put(o, 10)
            from = i + 1
        }
    }
    if sv.tx.bad.n > 0 { put_str(o, "The file of the user (rights.toml) is not used: ") ; put_plain(o, sv.tx.bad.d, 0, sv.tx.bad.n) ; put(o, 10) }
    if sv.op.role == 1 { put_str(o, "This server was started with --role read: nothing else is possible.") ; put(o, 10) ; return }
    if sv.op.role == 2 { put_str(o, "This server was started with --role prove: edits change only bodies, lemmas and clauses of loops.") ; put(o, 10) }
    put_str(o, "Everything else is asked for before the cell runs. For good: rush allow RIGHT, in a terminal.") ; put(o, 10)
}

// ---- prompts --------------------------------------------------------------------------------------------------------
fn prompts_list(mut sv: Server, era: int) {
    rpc_answer(sv, era, sv.net.id)
    j_key(sv.o, "prompts")
    j_arr(sv.o)
    let list = js_get(sv.tx.prompts, 0, "prompts")
    mut k = list + 2
    while k < js_next(sv.tx.prompts, list) {
        j_obj(sv.o)
        let node = k
        j_key(sv.o, "name") ; js_write(sv.tx.prompts, js_get(sv.tx.prompts, node, "name"), sv.o)
        j_key(sv.o, "title") ; js_write(sv.tx.prompts, js_get(sv.tx.prompts, node, "title"), sv.o)
        j_key(sv.o, "description") ; js_write(sv.tx.prompts, js_get(sv.tx.prompts, node, "description"), sv.o)
        j_key(sv.o, "arguments") ; js_write(sv.tx.prompts, js_get(sv.tx.prompts, node, "arguments"), sv.o)
        j_end(sv.o)
        k = js_next(sv.tx.prompts, k)
    }
    j_shut(sv.o)
    rpc_keep(sv, era, 3600000, true)
    rpc_done(sv, era)
}

fn prompt_find(sv: Server, name: int) -> int {
    let list = js_get(sv.tx.prompts, 0, "prompts")
    mut k = list + 2
    while k < js_next(sv.tx.prompts, list) {
        let n = js_get(sv.tx.prompts, k, "name")
        if js_kind(sv.q, name) == 5 && js_size(sv.q, name) == js_size(sv.tx.prompts, n) {
            if same_run(sv.q.d.d, js_at(sv.q, name), sv.tx.prompts.d.d, js_at(sv.tx.prompts, n), js_size(sv.tx.prompts, n)) { return k }
        }
        k = js_next(sv.tx.prompts, k)
    }
    return 0 - 1
}

fn prompts_get(mut sv: Server, era: int, p: int) {
    let name = js_get(sv.q, p, "name")
    let k = prompt_find(sv, name)
    if k < 0 { sv.x.n = 0 ; js_text(sv.q, name, sv.x) ; rpc_fail_with(sv, sv.net.id, 0 - 32602, "Unknown prompt: ", sv.x) ; return }
    let given = js_get(sv.q, p, "arguments")
    let want = js_get(sv.tx.prompts, k, "arguments")
    mut a = want + 2
    while a < js_next(sv.tx.prompts, want) {
        let an = js_get(sv.tx.prompts, a, "name")
        let v = js_find(sv.q, given, sv.tx.prompts.d.d, js_at(sv.tx.prompts, an), js_size(sv.tx.prompts, an))
        if js_kind(sv.q, v) != 5 && js_true(sv.tx.prompts, js_get(sv.tx.prompts, a, "required")) {
            sv.x.n = 0
            js_text(sv.tx.prompts, an, sv.x)
            rpc_fail_with(sv, sv.net.id, 0 - 32602, "Missing argument: ", sv.x)
            return
        }
        a = js_next(sv.tx.prompts, a)
    }
    // {name} in the text stands for an argument
    let text = js_get(sv.tx.prompts, k, "text")
    mut t = bytes_new(1024)
    let last = js_at(sv.tx.prompts, text) + js_size(sv.tx.prompts, text)
    mut i = js_at(sv.tx.prompts, text)
    while i < last {
        let c = sv.tx.prompts.d.d[i]
        mut z = i
        if c == 123 { while z < last && sv.tx.prompts.d.d[z] != 125 { z += 1 } }
        if z > i && z < last {
            js_text(sv.q, js_find(sv.q, given, sv.tx.prompts.d.d, i + 1, z - i - 1), t)
            i = z + 1
        } else {
            put(t, c)
            i += 1
        }
    }
    rpc_answer(sv, era, sv.net.id)
    j_key(sv.o, "description") ; js_write(sv.tx.prompts, js_get(sv.tx.prompts, k, "description"), sv.o)
    j_key(sv.o, "messages")
    j_arr(sv.o)
    j_obj(sv.o)
    j_kstr(sv.o, "role", "user")
    j_key(sv.o, "content")
    j_obj(sv.o)
    j_kstr(sv.o, "type", "text")
    j_kall(sv.o, "text", t)
    j_end(sv.o)
    j_end(sv.o)
    j_shut(sv.o)
    rpc_done(sv, era)
}

// ---- completion -----------------------------------------------------------------------------------------------------------
// module.name of every line that begins with a definition
fn defs_in(sv: Server, f: int, mut o: Bytes) {
    mut home = bytes_new(64)
    mut text = bytes_new(4096)
    st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), home)
    st_get(sv.pj.st, tb(sv.pj.f, f, P_TEXT()), text)
    home.n = max2(home.n - 5, 0)
    for i in irange(0, home.n) { if home.d[i] == 47 { home.d[i] = 46 } }
    mut p = 0
    while p < text.n {
        mut at = p
        if run_is(text.d, at, text.n, "pub ") { at += 4 }
        let skip = if run_is(text.d, at, text.n, "fn ") { 3 } else if run_is(text.d, at, text.n, "enum ") { 5 } else if run_is(text.d, at, text.n, "const ") || run_is(text.d, at, text.n, "trait ") { 6 } else if run_is(text.d, at, text.n, "struct ") { 7 } else { 0 }
        if skip > 0 {
            put_slice(o, home.d, 0, home.n) ; put(o, 46)
            at += skip
            while at < text.n && word_sign(text.d[at]) { put(o, text.d[at]) ; at += 1 }
            put(o, 10)
        }
        while p < text.n && text.d[p] != 10 { p += 1 }
        p += 1
    }
}

// All candidates as lines
fn complete_from(mut sv: Server, ref: int, arg: int, mut o: Bytes) {
    let uri = js_get(sv.q, ref, "uri")
    if js_is(sv.q, js_get(sv.q, ref, "type"), "ref/prompt") {
        let k = prompt_find(sv, js_get(sv.q, ref, "name"))
        if k < 0 { return }
        if js_is(sv.q, arg, "from") { put_words(LANGS(), o) }
        if js_is(sv.q, arg, "path") {
            for f in irange(0, sv.pj.f.n) {
                if tb(sv.pj.f, f, 0) == 1 { st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), o) ; put(o, 10) }
            }
        }
        return
    }
    if js_is(sv.q, uri, "rush://card/from/{language}") { put_words(LANGS(), o) }
    if js_is(sv.q, uri, "rush://std/{module}") {
        mut names = bytes_new(1024)
        std_modules(sv, names)
        put_slice(o, names.d, 0, names.n)
    }
    if js_is(sv.q, uri, "rush://diag/{code}") {
        mut book = bytes_new(4096)
        if home_file(sv, "agent/diag.md", book) {
            for i in irange(0, book.n) {
                if (i == 0 || book.d[max2(i - 1, 0)] == 10) && run_is(book.d, i, book.n, "## ") {
                    mut z = i + 3
                    while z < book.n && word_sign(book.d[z]) { z += 1 }
                    put_slice(o, book.d, i + 3, z - i - 3)
                    put(o, 10)
                }
            }
        }
    }
    // The server does not read programs, but a definition begins a line
    if js_is(sv.q, uri, "rush://def/{name}") { for f in irange(0, sv.pj.f.n) { if tb(sv.pj.f, f, 0) == 1 { defs_in(sv, f, o) } } }
    if js_is(sv.q, uri, "rush://session/{id}") {
        for e in irange(0, sv.se.n) {
            if tb(sv.se, e, 0) != 0 { st_get(sv.st, tb(sv.se, e, S_ID()), o) ; put(o, 10) }
        }
    }
    if js_is(sv.q, uri, "rush://run/{id}/{part}") {
        if js_is(sv.q, arg, "part") { put_words("out value", o) } else {
            for k in irange(0, sv.keep.n) {
                if tb(sv.keep, k, 0) != 0 && tb(sv.keep, k, 2) + tb(sv.keep, k, 3) > 0 { st_get(sv.st, tb(sv.keep, k, 1), o) ; put(o, 10) }
            }
        }
    }
}

fn put_words(s: str, mut o: Bytes) {
    for i in irange(0, 64) {
        if !word_at(s, i, o) { return }
        put(o, 10)
    }
}

// Names of the modules of the library, in order
fn std_modules(mut sv: Server, mut o: Bytes) {
    mut t = bytes_new(128)
    put_slice(t, sv.tx.home.d, 0, sv.tx.home.n) ; put_str(t, "/spec/api")
    mut names = bytes_new(1024)
    tool_folder(sv.s, t, names)
    mut lines = bytes_new(1024)
    mut from = 0
    for i in irange(0, names.n) {
        if names.d[i] == 0 {
            if i - from > 6 { if run_is(names.d, i - 5, i, ".rush") {
                mut file = bytes_new(32)
                put_str(file, "spec/api/") ; put_slice(file, names.d, from + 1, i - from - 1)
                mut text = bytes_new(32768)
                if home_read(sv, file, text) { module_names(text, lines) }
            } }
            from = i + 1
        }
    }
    lines_sorted(lines, o)
}

// The names in lines `// module NAME: ...`
fn module_names(text: Bytes, mut lines: Bytes) {
    for i in irange(0, text.n) {
        if i == 0 || text.d[max2(i - 1, 0)] == 10 {
            if run_is(text.d, i, text.n, "// module ") {
                mut z = i + 10
                while z < text.n && (word_sign(text.d[z]) || text.d[z] == 46) { z += 1 }
                put_slice(lines, text.d, i + 10, z - i - 10)
                put(lines, 10)
            }
        }
    }
}

// Lines in the order of their bytes; few lines, so the smallest is looked for each time
fn lines_sorted(lines: Bytes, mut o: Bytes) {
    mut at = ints_new(64)
    mut from = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 { ints_push(at, from) ; from = i + 1 }
    }
    for i in irange(0, at.n) {
        mut best = i
        for k in irange(i + 1, at.n) {
            if line_before(lines, at.d[k], at.d[best]) { best = k }
        }
        let t = at.d[best]
        at.d[best] = at.d[i]
        at.d[i] = t
        mut z = t
        while lines.d[z] != 10 { put(o, lines.d[z]) ; z += 1 }
        put(o, 10)
    }
}
fn line_before(b: Bytes, p: int, q: int) -> bool {
    mut i = 0
    while b.d[p + i] == b.d[q + i] && b.d[p + i] != 10 { i += 1 }
    return b.d[p + i] < b.d[q + i]
}

fn mcp_complete(mut sv: Server, era: int, p: int) {
    let ref = js_get(sv.q, p, "ref")
    let arg = js_get(sv.q, p, "argument")
    let name = js_get(sv.q, arg, "name")
    let value = js_get(sv.q, arg, "value")
    if js_kind(sv.q, ref) != 7 || js_kind(sv.q, name) != 5 || js_kind(sv.q, value) != 5 { rpc_fail(sv, sv.net.id, 0 - 32602, "ref and argument with name and value are needed") ; return }
    mut all = bytes_new(1024)
    complete_from(sv, ref, name, all)
    rpc_answer(sv, era, sv.net.id)
    j_key(sv.o, "completion")
    j_obj(sv.o)
    j_key(sv.o, "values")
    j_arr(sv.o)
    mut from = 0
    mut n = 0
    for i in irange(0, all.n) {
        if all.d[i] == 10 {
            let k = js_size(sv.q, value)
            if i - from >= k {
                if same_run(all.d, from, sv.q.d.d, js_at(sv.q, value), k) {
                    if n < 100 { j_bytes(sv.o, all.d, from, i - from) }
                    n += 1
                }
            }
            from = i + 1
        }
    }
    j_shut(sv.o)
    j_kint(sv.o, "total", n)
    j_kbool(sv.o, "hasMore", n > 100)
    j_end(sv.o)
    rpc_done(sv, era)
}
