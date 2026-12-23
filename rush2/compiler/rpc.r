// The protocol for agents (MCP): JSON-RPC 2.0, one message per line on standard input and output.
// Two revisions at the same time: 2026-07-28 (version and abilities of the client stand in _meta of every request)
// and 2025-11-25 (one handshake for the connection). era: 1 the new one, 0 the old one, 2 the command line, 3 a cell (dev.*).
//
// Nothing here waits. Work that takes time belongs to a run (pool.r); a request waits for a run and is answered once.

// The connection to the host. old: 0 no handshake, 1 or 2 after initialize; ask: this client can put a form before the user
struct Net { fin: int, fout: int, buf: Bytes, at: int, seen: int, skip: int, eof: int, o: Bytes, sent: int, broken: int, old: int, ask: int, srv: int, id: int, reads: int }

// Texts that are read once at the start
// home: folder of the toolchain; me: this program; key: signs the state of questions; grants: rights the user gave for this project, as lines;
// bad: why his file is not used
struct Texts { tools: Bytes, instr: Bytes, prompts: Json, home: Bytes, me: Bytes, key: Bytes, grants: Bytes, bad: Bytes }

struct Server { s: Sys, net: Net, st: Store, p: Polls, q: Json, w: Json, a: Json, b: Json, sch: Json, cfg: Json, tx: Texts, pj: Project, pl: RightPlaces, op: Opts, zy: Zygote,
                rq: Rows, run: Rows, wk: Rows, se: Rows, sub: Rows, im: Rows, hp: Rows, fds: Rows, keep: Rows,
                o: Bytes, x: Bytes, y: Bytes, z: Bytes, t: Bytes, l: Ints, now: int }

// ---- requests that wait for an answer ----------------------------------------------------------
fn R_STATE() -> int { return 0 }      // 1 waits for its run, 2 the host was asked (old revision)
fn R_ID() -> int { return 1 }         // text: the id as it came
fn R_ERA() -> int { return 2 }
fn R_TOOL() -> int { return 3 }
fn R_PROG() -> int { return 4 }       // text: the token for progress
fn R_LAST() -> int { return 5 }       // the last progress that was sent
fn R_RUN() -> int { return 6 }        // run + 1
fn R_WAIT() -> int { return 7 }       // moment at which "running" is answered
fn R_ASK() -> int { return 8 }        // the client can ask the user
fn R_SRV() -> int { return 9 }        // number of our question
fn R_COLS() -> int { return 10 }

fn LINE_MAX() -> int { return 16777216 }

fn net_new() -> Net {
    return Net { fin: 0, fout: 1, buf: bytes_new(65536), at: 0, seen: 0, skip: 0, eof: 0, o: bytes_new(65536), sent: 0, broken: 0, old: 0, ask: 0, srv: 0, id: 0, reads: 0 }
}

// ---- names of the protocol ---------------------------------------------------------------
fn MCP_PREFIX() -> str { return "io.modelcontextprotocol/" }
fn j_mcp(mut o: Bytes, name: str) {
    j_sep(o)
    put(o, 34) ; put_str(o, MCP_PREFIX()) ; put_str(o, name) ; put(o, 34) ; put(o, 58)
}

// The value of a key that begins with the prefix of the protocol
fn js_mcp(j: Json, i: int, name: str) -> int {
    if js_kind(j, i) != 7 { return 0 - 1 }
    let last = j.t.d[i] >> 4
    let n = len(name) + 24
    mut k = i + 2
    while k < last {
        if j.t.d[k + 1] == n {
            if js_starts(j, k, 0, MCP_PREFIX()) {
                if js_starts(j, k, 24, name) { return k + 2 }
            }
        }
        k = js_next(j, k + 2)
    }
    return 0 - 1
}

// ---- answers --------------------------------------------------------------------------------
fn rpc_send(mut sv: Server) {
    put(sv.o, 10)
    put_slice(sv.net.o, sv.o.d, 0, sv.o.n)
}

// Begins the answer to the id in the text `id`: the caller writes the fields of the result and calls rpc_done
fn rpc_answer(mut sv: Server, era: int, id: int) {
    sv.o.n = 0
    j_obj(sv.o)
    j_kstr(sv.o, "jsonrpc", "2.0")
    j_key(sv.o, "id")
    st_get(sv.st, id, sv.o)
    j_key(sv.o, "result")
    j_obj(sv.o)
}

fn rpc_done(mut sv: Server, era: int) {
    if era == 1 {
        j_kstr(sv.o, "resultType", "complete")
        j_key(sv.o, "_meta")
        j_obj(sv.o)
        j_mcp(sv.o, "serverInfo")
        rpc_info(sv.o)
        j_end(sv.o)
    }
    j_end(sv.o)
    j_end(sv.o)
    rpc_send(sv)
}

fn rpc_info(mut o: Bytes) {
    j_obj(o)
    j_kstr(o, "name", "rush")
    j_kstr(o, "title", "Rush toolchain")
    j_kstr(o, "version", "2.0.0")
    j_end(o)
}

// How long the host may keep the result; what belongs to the project may not be shared between users
fn rpc_keep(mut sv: Server, era: int, ms: int, open: bool) {
    if era != 1 { return }
    j_kint(sv.o, "ttlMs", ms)
    if open { j_kstr(sv.o, "cacheScope", "public") } else { j_kstr(sv.o, "cacheScope", "private") }
}

// An error of the protocol; id 0 = null. After it the error object is open for one more field: rpc_fail_end closes it
fn rpc_fail_begin(mut sv: Server, id: int, code: int, msg: Bytes) {
    sv.o.n = 0
    j_obj(sv.o)
    j_kstr(sv.o, "jsonrpc", "2.0")
    j_key(sv.o, "id")
    if id > 0 { st_get(sv.st, id, sv.o) } else { put_str(sv.o, "null") }
    j_key(sv.o, "error")
    j_obj(sv.o)
    j_kint(sv.o, "code", code)
    j_key(sv.o, "message")
    plain_quote(sv.o, msg.d, 0, cut_at(msg.d, 0, msg.n, 400))
}
fn rpc_fail_end(mut sv: Server) {
    j_end(sv.o)
    j_end(sv.o)
    rpc_send(sv)
}
fn rpc_fail(mut sv: Server, id: int, code: int, msg: str) {
    mut m = bytes_new(128)
    put_str(m, msg)
    rpc_fail_begin(sv, id, code, m)
    rpc_fail_end(sv)
}
// The message is `msg` followed by x
fn rpc_fail_with(mut sv: Server, id: int, code: int, msg: str, x: Bytes) {
    mut m = bytes_new(256)
    put_str(m, msg)
    put_slice(m, x.d, 0, x.n)
    rpc_fail_begin(sv, id, code, m)
    rpc_fail_end(sv)
}

// Begins a message that has no answer; the caller writes params and calls rpc_note_end
fn rpc_note(mut sv: Server, method: str) {
    sv.o.n = 0
    j_obj(sv.o)
    j_kstr(sv.o, "jsonrpc", "2.0")
    j_kstr(sv.o, "method", method)
    j_key(sv.o, "params")
    j_obj(sv.o)
}
fn rpc_note_end(mut sv: Server) {
    j_end(sv.o)
    j_end(sv.o)
    rpc_send(sv)
}

// ---- reading and writing --------------------------------------------------------------------------
fn net_read(mut sv: Server) {
    let k = fd_read(sv.s, sv.net.fin, sv.net.buf, 262144)
    if k == 0 || k == 0 - 1 { sv.net.eof = 1 }
    sv.net.reads += 1
    net_lines(sv)
}

fn net_lines(mut sv: Server) {
    while sv.net.seen < sv.net.buf.n {
        let p = line_stop(sv.net.buf.d, sv.net.seen, sv.net.buf.n)
        sv.net.seen = p
        if p == sv.net.buf.n { break }
        sv.net.seen = p + 1
        let from = sv.net.at
        sv.net.at = p + 1
        if sv.net.skip == 1 { sv.net.skip = 0 } else { rpc_line(sv, from, p - from) }
    }
    let rest = sv.net.buf.n - sv.net.at
    if sv.net.eof == 1 && rest > 0 && sv.net.skip == 0 {
        let start = sv.net.at
        sv.net.at = sv.net.buf.n
        rpc_line(sv, start, rest)
        return
    }
    if rest > LINE_MAX() || sv.net.skip == 1 {
        if sv.net.skip == 0 { rpc_fail(sv, 0, 0 - 32700, "Parse error: message longer than 16 MB") }
        sv.net.skip = 1
        sv.net.at = sv.net.buf.n
    }
    // The rest of an unfinished line moves to the front
    if sv.net.at > 0 {
        let left = sv.net.buf.n - sv.net.at
        if left > 0 { buf_copy(sv.net.buf.d, 0, sv.net.buf.d, sv.net.at, left) }
        sv.net.seen -= sv.net.at
        sv.net.buf.n = left
        sv.net.at = 0
    }
}

fn line_stop(d: u8_buf, from: int, last: int) -> int {
    mut p = from
    while p < last {
        if d[p] == 10 { return p }
        p += 1
    }
    return p
}

fn net_write(mut sv: Server) {
    while sv.net.sent < sv.net.o.n {
        let k = fd_write(sv.s, sv.net.fout, sv.net.o.d, sv.net.sent, min2(sv.net.o.n - sv.net.sent, 1048576))
        if k == 0 - 2 { return }
        if k < 0 { sv.net.broken = 1 ; sv.net.sent = sv.net.o.n } else { sv.net.sent += k }
    }
    sv.net.o.n = 0
    sv.net.sent = 0
}

// ---- one message ----------------------------------------------------------------------------------
fn rpc_line(mut sv: Server, at: int, n: int) {
    if json_blank(sv.net.buf.d, sv.q.cls, at) >= at + n { return }
    st_clear(sv.st, sv.net.id)
    if !json_load(sv.q, sv.net.buf.d, at, n) {
        sv.x.n = 0
        json_why(sv.q, sv.x)
        rpc_fail_with(sv, 0, 0 - 32700, "Parse error: ", sv.x)
        return
    }
    if js_kind(sv.q, 0) == 6 { rpc_fail(sv, 0, 0 - 32600, "Invalid request: this protocol has no batches, send one message per line") ; return }
    if js_kind(sv.q, 0) != 7 { rpc_fail(sv, 0, 0 - 32600, "Invalid request: an object is expected") ; return }
    let id = js_get(sv.q, 0, "id")
    let kind = js_kind(sv.q, id)
    if kind >= 0 && kind != 5 && kind != 3 { rpc_fail(sv, 0, 0 - 32600, "Invalid request: id must be a text or an integer") ; return }
    mut own = 0
    if id >= 0 {
        sv.x.n = 0
        js_write(sv.q, id, sv.x)
        st_add(sv.st, sv.net.id, sv.x)
        own = sv.net.id
    }
    if !js_is(sv.q, js_get(sv.q, 0, "jsonrpc"), "2.0") { rpc_fail(sv, own, 0 - 32600, "Invalid request: jsonrpc must be 2.0") ; return }
    let m = js_get(sv.q, 0, "method")
    if js_kind(sv.q, m) != 5 {
        if own > 0 && (js_get(sv.q, 0, "result") >= 0 || js_get(sv.q, 0, "error") >= 0) { rpc_reply(sv, id) ; return }
        rpc_fail(sv, own, 0 - 32600, "Invalid request: method is missing")
        return
    }
    let p = js_get(sv.q, 0, "params")
    if p >= 0 && js_kind(sv.q, p) != 7 {
        if own > 0 { rpc_fail(sv, own, 0 - 32602, "params must be an object") }
        return
    }
    if own == 0 { rpc_notified(sv, m, p) ; return }
    if rq_by_id(sv) >= 0 || sub_by_id(sv) >= 0 { rpc_fail(sv, own, 0 - 32600, "Invalid request: this id belongs to a request that is still running") ; return }
    rpc_request(sv, m, p)
}

// The revision of a request: 0 or 1, or -1 when it was answered with an error
fn rpc_era(mut sv: Server, p: int) -> int {
    let meta = js_get(sv.q, p, "_meta")
    let v = js_mcp(sv.q, meta, "protocolVersion")
    if js_kind(sv.q, v) == 5 {
        if !js_is(sv.q, v, "2026-07-28") {
            mut m = bytes_new(64)
            put_str(m, "Unsupported protocol version")
            rpc_fail_begin(sv, sv.net.id, 0 - 32022, m)
            j_key(sv.o, "data")
            j_obj(sv.o)
            j_key(sv.o, "supported")
            put_versions(sv.o)
            j_key(sv.o, "requested")
            js_write(sv.q, v, sv.o)
            j_end(sv.o)
            rpc_fail_end(sv)
            return 0 - 1
        }
        if js_kind(sv.q, js_mcp(sv.q, meta, "clientCapabilities")) != 7 {
            rpc_fail(sv, sv.net.id, 0 - 32602, "_meta must hold io.modelcontextprotocol/clientCapabilities")
            return 0 - 1
        }
        return 1
    }
    if sv.net.old > 0 { return 0 }
    rpc_fail(sv, sv.net.id, 0 - 32602, "_meta must hold io.modelcontextprotocol/protocolVersion; a client of revision 2025-11-25 begins with initialize")
    return 0 - 1
}

fn put_versions(mut o: Bytes) {
    j_arr(o)
    j_str(o, "2026-07-28")
    j_str(o, "2025-11-25")
    j_shut(o)
}

// Can the client put a form before the user?
fn can_ask(j: Json, caps: int) -> int {
    let e = js_get(j, caps, "elicitation")
    if js_kind(j, e) != 7 { return 0 }
    // An empty object is the older way to say "forms"
    if js_count(j, e) == 0 || js_get(j, e, "form") >= 0 { return 1 }
    return 0
}

fn rpc_request(mut sv: Server, m: int, p: int) {
    if js_is(sv.q, m, "initialize") { rpc_initialize(sv, p) ; return }
    if js_is(sv.q, m, "ping") && sv.net.old > 0 {
        rpc_answer(sv, 0, sv.net.id)
        rpc_done(sv, 0)
        return
    }
    let era = rpc_era(sv, p)
    if era < 0 { return }
    if js_is(sv.q, m, "tools/call") { tool_call(sv, era, p) ; return }
    if js_is(sv.q, m, "server/discover") { rpc_discover(sv, era) ; return }
    if rpc_lists(sv, m, p, era) { return }
    if js_is(sv.q, m, "completion/complete") { mcp_complete(sv, era, p) ; return }
    if js_is(sv.q, m, "subscriptions/listen") && era == 1 { sub_listen(sv, p) ; return }
    if js_is(sv.q, m, "logging/setLevel") && era == 0 {
        mut level = bytes_new(16)
        js_text(sv.q, js_get(sv.q, p, "level"), level)
        if js_kind(sv.q, js_get(sv.q, p, "level")) != 5 || !(name_eq(level, "debug") || name_eq(level, "info") || name_eq(level, "notice") || name_eq(level, "warning") || name_eq(level, "error") || name_eq(level, "critical") || name_eq(level, "alert") || name_eq(level, "emergency")) { rpc_fail(sv, sv.net.id, 0 - 32602, "level is one of debug info notice warning error critical alert emergency") ; return }
        rpc_answer(sv, 0, sv.net.id)
        rpc_done(sv, 0)
        return
    }
    sv.x.n = 0
    js_text(sv.q, m, sv.x)
    rpc_fail_with(sv, sv.net.id, 0 - 32601, "Method not found: ", sv.x)
}

fn rpc_lists(mut sv: Server, m: int, p: int, era: int) -> bool {
    if js_is(sv.q, m, "tools/list") {
        if !one_page(sv, p) { return true }
        rpc_answer(sv, era, sv.net.id)
        j_key(sv.o, "tools")
        put_slice(sv.o, sv.tx.tools.d, 0, sv.tx.tools.n)
        rpc_keep(sv, era, 3600000, true)
        rpc_done(sv, era)
        return true
    }
    if js_is(sv.q, m, "prompts/list") { if one_page(sv, p) { prompts_list(sv, era) } ; return true }
    if js_is(sv.q, m, "prompts/get") { prompts_get(sv, era, p) ; return true }
    if js_is(sv.q, m, "resources/list") { if one_page(sv, p) { resources_list(sv, era) } ; return true }
    if js_is(sv.q, m, "resources/templates/list") { if one_page(sv, p) { templates_list(sv, era) } ; return true }
    if js_is(sv.q, m, "resources/read") { resource_read(sv, era, p) ; return true }
    if era == 0 && js_is(sv.q, m, "resources/subscribe") { sub_old(sv, p, true) ; return true }
    if era == 0 && js_is(sv.q, m, "resources/unsubscribe") { sub_old(sv, p, false) ; return true }
    return false
}

// Every list fits on one page, so no cursor was ever given out; the empty one means the beginning
fn one_page(mut sv: Server, p: int) -> bool {
    let c = js_get(sv.q, p, "cursor")
    if c < 0 { return true }
    if js_kind(sv.q, c) == 5 && js_size(sv.q, c) == 0 { return true }
    rpc_fail(sv, sv.net.id, 0 - 32602, "Invalid cursor")
    return false
}

fn rpc_abilities(mut o: Bytes, era: int) {
    j_key(o, "capabilities")
    j_obj(o)
    j_key(o, "tools") ; j_obj(o) ; j_end(o)
    j_key(o, "resources") ; j_obj(o) ; j_kbool(o, "subscribe", true) ; j_end(o)
    j_key(o, "prompts") ; j_obj(o) ; j_end(o)
    j_key(o, "completions") ; j_obj(o) ; j_end(o)
    if era == 0 { j_key(o, "logging") ; j_obj(o) ; j_end(o) }
    j_end(o)
}

fn rpc_discover(mut sv: Server, era: int) {
    rpc_answer(sv, era, sv.net.id)
    j_key(sv.o, "supportedVersions")
    put_versions(sv.o)
    rpc_abilities(sv.o, 1)
    j_kall(sv.o, "instructions", sv.tx.instr)
    rpc_keep(sv, era, 3600000, true)
    rpc_done(sv, era)
}

fn rpc_initialize(mut sv: Server, p: int) {
    let v = js_get(sv.q, p, "protocolVersion")
    if js_kind(sv.q, v) != 5 { rpc_fail(sv, sv.net.id, 0 - 32602, "protocolVersion is missing") ; return }
    sv.net.old = 1
    sv.net.ask = can_ask(sv.q, js_get(sv.q, p, "capabilities"))
    rpc_answer(sv, 0, sv.net.id)
    // 2025-06-18 differs from 2025-11-25 only in fields that such a client ignores. Everybody else gets our newest old version
    if js_is(sv.q, v, "2025-06-18") { j_kstr(sv.o, "protocolVersion", "2025-06-18") } else { j_kstr(sv.o, "protocolVersion", "2025-11-25") }
    rpc_abilities(sv.o, 0)
    j_key(sv.o, "serverInfo")
    rpc_info(sv.o)
    j_kall(sv.o, "instructions", sv.tx.instr)
    rpc_done(sv, 0)
}

// ---- requests that take time ---------------------------------------------------------------------------
fn rq_new(mut sv: Server, era: int, tool: int, p: int) -> int {
    let r = tb_row(sv.rq, 1)
    sv.x.n = 0
    st_get(sv.st, sv.net.id, sv.x)
    tb_set(sv.rq, r, R_ID(), st_of(sv.st, sv.x))
    tb_set(sv.rq, r, R_ERA(), era)
    tb_set(sv.rq, r, R_TOOL(), tool)
    let meta = js_get(sv.q, p, "_meta")
    let token = js_get(sv.q, meta, "progressToken")
    if js_kind(sv.q, token) == 5 || js_kind(sv.q, token) == 3 {
        sv.x.n = 0
        js_write(sv.q, token, sv.x)
        tb_set(sv.rq, r, R_PROG(), st_of(sv.st, sv.x))
    }
    if era == 1 { tb_set(sv.rq, r, R_ASK(), can_ask(sv.q, js_mcp(sv.q, meta, "clientCapabilities"))) }
    if era == 0 { tb_set(sv.rq, r, R_ASK(), sv.net.ask) }
    if era == 2 { tb_set(sv.rq, r, R_ASK(), 1) }
    if era == 3 { tb_set(sv.rq, r, R_SRV(), sv.op.helper) }
    return r
}

fn rq_free(mut sv: Server, r: int) {
    if tb(sv.rq, r, 0) == 0 { return }
    st_free(sv.st, tb(sv.rq, r, R_ID()))
    st_free(sv.st, tb(sv.rq, r, R_PROG()))
    tb_drop(sv.rq, r)
}

// The running request with the id of the present message, -1 = none
fn rq_by_id(mut sv: Server) -> int {
    if sv.rq.live == 0 { return 0 - 1 }
    sv.x.n = 0
    st_get(sv.st, sv.net.id, sv.x)
    for r in irange(0, sv.rq.n) {
        if tb(sv.rq, r, 0) != 0 {
            if st_is(sv.st, tb(sv.rq, r, R_ID()), sv.x) { return r }
        }
    }
    return 0 - 1
}

// Progress is sent only to those who gave a token, and the value always grows
fn rpc_progress(mut sv: Server, r: int, value: int, total: int, msg: str) {
    if r < 0 { return }
    if tb(sv.rq, r, R_PROG()) == 0 || value <= tb(sv.rq, r, R_LAST()) { return }
    tb_set(sv.rq, r, R_LAST(), value)
    rpc_note(sv, "notifications/progress")
    j_key(sv.o, "progressToken")
    st_get(sv.st, tb(sv.rq, r, R_PROG()), sv.o)
    j_kint(sv.o, "progress", value)
    if total > 0 { j_kint(sv.o, "total", total) }
    j_kstr(sv.o, "message", msg)
    rpc_note_end(sv)
}

// ---- messages without an answer ---------------------------------------------------------------------------
fn rpc_notified(mut sv: Server, m: int, p: int) {
    if js_is(sv.q, m, "notifications/initialized") {
        if sv.net.old == 1 { sv.net.old = 2 }
        return
    }
    if !js_is(sv.q, m, "notifications/cancelled") { return }
    let id = js_get(sv.q, p, "requestId")
    if js_kind(sv.q, id) != 5 && js_kind(sv.q, id) != 3 { return }
    st_clear(sv.st, sv.net.id)
    sv.x.n = 0
    js_write(sv.q, id, sv.x)
    st_add(sv.st, sv.net.id, sv.x)
    let r = rq_by_id(sv)
    if r >= 0 {
        // The client gave up: the work stops and nothing is sent for this id any more
        let u = tb(sv.rq, r, R_RUN()) - 1
        rq_free(sv, r)
        if u >= 0 { run_stop(sv, u) }
        return
    }
    let g = sub_by_id(sv)
    if g >= 0 { sub_free(sv, g) }
}

// An answer to a question of ours (old revision)
fn rpc_reply(mut sv: Server, id: int) {
    if !js_starts(sv.q, id, 0, "srv-") { return }
    mut n = 0
    let at = js_at(sv.q, id)
    if js_size(sv.q, id) > 14 { return }
    for i in irange(4, js_size(sv.q, id)) { n = n * 10 + (sv.q.d.d[at + i] - 48) }
    for r in irange(0, sv.rq.n) {
        if tb(sv.rq, r, 0) == 2 && tb(sv.rq, r, R_SRV()) == n {
            tb_set(sv.rq, r, 0, 1)
            tb_set(sv.rq, r, R_SRV(), 0)
            run_answered(sv, tb(sv.rq, r, R_RUN()) - 1, js_get(sv.q, 0, "result"))
            return
        }
    }
}

// ---- subscriptions -------------------------------------------------------------------------------------------
// Columns: 0 state, 1 text: the id (0 = the connection of the old revision), 2 text: one address per line
fn sub_free(mut sv: Server, u: int) {
    st_free(sv.st, tb(sv.sub, u, 1))
    st_free(sv.st, tb(sv.sub, u, 2))
    tb_drop(sv.sub, u)
}

fn sub_by_id(mut sv: Server) -> int {
    if sv.sub.live == 0 { return 0 - 1 }
    sv.x.n = 0
    st_get(sv.st, sv.net.id, sv.x)
    for u in irange(0, sv.sub.n) {
        if tb(sv.sub, u, 0) != 0 && tb(sv.sub, u, 1) > 0 {
            if st_is(sv.st, tb(sv.sub, u, 1), sv.x) { return u }
        }
    }
    return 0 - 1
}

// Resources that can change while somebody looks at them
fn can_watch(j: Json, i: int) -> bool {
    if js_starts(j, i, 0, "rush://project") || js_starts(j, i, 0, "rush://session/") || js_starts(j, i, 0, "rush://rights") { return js_size(j, i) < 200 }
    return false
}

fn sub_listen(mut sv: Server, p: int) {
    let want = js_get(sv.q, p, "notifications")
    if js_kind(sv.q, want) != 7 { rpc_fail(sv, sv.net.id, 0 - 32602, "notifications is missing") ; return }
    if sv.sub.live >= 64 { rpc_fail(sv, sv.net.id, 0 - 32602, "Too many subscriptions: end one first") ; return }
    let u = tb_row(sv.sub, 1)
    sv.x.n = 0
    st_get(sv.st, sv.net.id, sv.x)
    tb_set(sv.sub, u, 1, st_of(sv.st, sv.x))
    let lines = st_new(sv.st)
    tb_set(sv.sub, u, 2, lines)
    let list = js_get(sv.q, want, "resourceSubscriptions")
    if js_kind(sv.q, list) == 6 {
        mut k = list + 2
        while k < js_next(sv.q, list) {
            if can_watch(sv.q, k) && st_size(sv.st, lines) < 65536 {
                sv.x.n = 0
                js_text(sv.q, k, sv.x)
                put(sv.x, 10)
                st_add(sv.st, lines, sv.x)
            }
            k = js_next(sv.q, k)
        }
    }
    // Only what we really send is confirmed: the lists of tools, prompts and resources never change
    rpc_note(sv, "notifications/subscriptions/acknowledged")
    j_key(sv.o, "notifications")
    j_obj(sv.o)
    j_key(sv.o, "resourceSubscriptions")
    j_arr(sv.o)
    sv.x.n = 0
    st_get(sv.st, lines, sv.x)
    mut from = 0
    for e in irange(0, sv.x.n) {
        if sv.x.d[e] == 10 {
            j_bytes(sv.o, sv.x.d, from, e - from)
            from = e + 1
        }
    }
    j_shut(sv.o)
    j_end(sv.o)
    sub_meta(sv, u)
    rpc_note_end(sv)
}

fn sub_meta(mut sv: Server, u: int) {
    if tb(sv.sub, u, 1) == 0 { return }
    j_key(sv.o, "_meta")
    j_obj(sv.o)
    j_mcp(sv.o, "subscriptionId")
    st_get(sv.st, tb(sv.sub, u, 1), sv.o)
    j_end(sv.o)
}

fn sub_old(mut sv: Server, p: int, add: bool) {
    let uri = js_get(sv.q, p, "uri")
    if js_kind(sv.q, uri) != 5 { rpc_fail(sv, sv.net.id, 0 - 32602, "uri is missing") ; return }
    mut u = 0
    while u < sv.sub.n && (tb(sv.sub, u, 0) == 0 || tb(sv.sub, u, 1) != 0) { u += 1 }
    if u == sv.sub.n {
        u = tb_row(sv.sub, 1)
        tb_set(sv.sub, u, 2, st_new(sv.st))
    }
    let lines = tb(sv.sub, u, 2)
    sv.x.n = 0
    js_text(sv.q, uri, sv.x)
    put(sv.x, 10)
    st_unline(sv.st, lines, sv.x, sv.y)
    if add && can_watch(sv.q, uri) && st_size(sv.st, lines) < 65536 { st_add(sv.st, lines, sv.x) }
    rpc_answer(sv, 0, sv.net.id)
    rpc_done(sv, 0)
}

// b stands in a at the place `at`
fn buf_is_at(a: Bytes, at: int, b: Bytes) -> bool {
    if at + b.n > a.n { return false }
    return same_run(a.d, at, b.d, 0, b.n)
}

// The place of a whole line (b ends with a line end) in the lines a, -1 when it is not there
fn line_is(lines: Bytes, s: str) -> bool {
    mut from = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            if i - from == len(s) && run_is(lines.d, from, i, s) { return true }
            from = i + 1
        }
    }
    return false
}

fn line_find(a: Bytes, b: Bytes) -> int {
    mut from = 0
    for e in irange(0, a.n) {
        if a.d[e] == 10 {
            if e + 1 - from == b.n {
                if buf_is_at(a, from, b) { return from }
            }
            from = e + 1
        }
    }
    return 0 - 1
}

// Removes the line from a text that consists of lines. t: scratch
fn st_unline(mut st: Store, h: int, line: Bytes, mut t: Bytes) {
    t.n = 0
    st_get(st, h, t)
    let at = line_find(t, line)
    if at < 0 { return }
    st_clear(st, h)
    st_put(st, h, t.d, 0, at)
    st_put(st, h, t.d, at + line.n, t.n - at - line.n)
}

// Tells everybody who watches the resource with the address in sv.x
fn rpc_changed(mut sv: Server) {
    if sv.sub.live == 0 { return }
    put(sv.x, 10)
    for u in irange(0, sv.sub.n) {
        if tb(sv.sub, u, 0) != 0 {
            sv.y.n = 0
            st_get(sv.st, tb(sv.sub, u, 2), sv.y)
            if line_find(sv.y, sv.x) >= 0 {
                rpc_note(sv, "notifications/resources/updated")
                j_key(sv.o, "uri")
                j_quote(sv.o, sv.x.d, 0, sv.x.n - 1)
                sub_meta(sv, u)
                rpc_note_end(sv)
            }
        }
    }
    sv.x.n -= 1
}

// At the end of the server open subscriptions get their result
fn subs_close(mut sv: Server) {
    for u in irange(0, sv.sub.n) {
        if tb(sv.sub, u, 0) != 0 && tb(sv.sub, u, 1) > 0 {
            rpc_answer(sv, 1, tb(sv.sub, u, 1))
            j_kstr(sv.o, "resultType", "complete")
            sub_meta(sv, u)
            j_end(sv.o)
            j_end(sv.o)
            rpc_send(sv)
            sub_free(sv, u)
        }
    }
}
