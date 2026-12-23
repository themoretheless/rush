// Other servers that speak the protocol, as modules of a program: mcp.github.list_issues(owner: "acme"). Which servers there are, what
// they may be told and which of their tools need a question stands in the file of the user (rights.toml), never in a project.
// They are ordinary programs of the user and are started when the first cell calls them, in the home folder: a project must not be
// able to put its own program into their way.

// State: 1 known, 2 starting, 3 ready, 4 stopped by us (its tools are not those the user has accepted)
fn M_NAME() -> int { return 1 }      // text: as the user wrote it
fn M_IDENT() -> int { return 2 }     // text: as programs write it
fn M_NODE() -> int { return 3 }      // its table in sv.cfg
fn M_PID() -> int { return 4 }
fn M_FD() -> int { return 5 }        // its standard input
fn M_OUT() -> int { return 6 }       // its standard output
fn M_IN() -> int { return 7 }        // text: bytes that are no whole line yet
fn M_OB() -> int { return 8 }        // text: bytes that did not fit into the pipe
fn M_ERA() -> int { return 9 }       // 1 revision 2026-07-28, 0 the one before
fn M_STEP() -> int { return 10 }     // 1 discover was sent, 2 initialize, 3 the list of tools is on its way, 4 done
fn M_TOOLS() -> int { return 11 }    // text: JSON list of its tools
fn M_WHY() -> int { return 12 }      // text: why it cannot be used
fn M_T0() -> int { return 13 }       // end of the time for the present step
fn M_TEXT() -> int { return 14 }     // text: the module for programs
fn M_STAMP() -> int { return 15 }    // stamp of the project from which on workers have to get it
fn M_COLS() -> int { return 16 }

// ---- what the user has configured -------------------------------------------------------------------------
// Reads the servers from sv.cfg. Their tools come from the list that was accepted; no server has to run for that
fn im_load(mut sv: Server) {
    let all = js_get(sv.cfg, 0, "mcp")
    if js_kind(sv.cfg, all) != 7 { return }
    mut k = all + 2
    while k < js_next(sv.cfg, all) {
        let node = k + 2
        if js_kind(sv.cfg, node) == 7 && js_size(sv.cfg, k) > 0 && js_size(sv.cfg, k) < 60 {
            let m = tb_row(sv.im, 1)
            mut name = bytes_new(64)
            mut ident = bytes_new(64)
            js_text(sv.cfg, k, name)
            gen_name(name.d, 0, name.n, ident)
            tb_set(sv.im, m, M_NAME(), st_of(sv.st, name))
            tb_set(sv.im, m, M_IDENT(), st_of(sv.st, ident))
            tb_set(sv.im, m, M_NODE(), node)
            tb_set(sv.im, m, M_FD(), 0 - 1)
            tb_set(sv.im, m, M_OUT(), 0 - 1)
            tb_set(sv.im, m, M_IN(), st_new(sv.st))
            tb_set(sv.im, m, M_OB(), st_new(sv.st))
            tb_set(sv.im, m, M_WHY(), st_new(sv.st))
            if im_taken(ident) {
                mut why = bytes_new(128)
                put_str(why, "`connect` and `serve` are functions of the module mcp: give this server another name in the file of the rights")
                im_fail(sv, m, 4, why)
            } else { im_accepted(sv, m, name) }
        }
        k = js_next(sv.cfg, node)
    }
}

// Names that mcp has itself
fn im_taken(name: Bytes) -> bool { return name_eq(name, "connect") || name_eq(name, "serve") }

// The file beside rights.toml with the tools of a server as the user saw them when he accepted it
fn put_tools_path(sv: Server, name: Bytes, mut o: Bytes) {
    put_slice(o, sv.pl.conf.d, 0, sv.pl.conf.n)
    put_str(o, "/tools-")
    for i in irange(0, name.n) { if word_sign(name.d[i]) { put(o, name.d[i]) } else { put(o, 45) } }
    put_str(o, ".json")
}

fn im_accepted(mut sv: Server, m: int, name: Bytes) {
    mut path = bytes_new(128)
    put_tools_path(sv, name, path)
    let fd = fd_open_at(sv.s, 0 - 2, path, 4, 0)
    if fd < 0 { return }
    mut text = bytes_new(16384)
    let ok = fd_all(sv.s, fd, 16777216, text)
    fd_close(sv.s, fd)
    if !ok { return }
    if !json_load(sv.a, text.d, 0, text.n) { return }
    mut dig = bytes_new(80)
    tools_digest(sv, dig)
    // The list is used only if it is the accepted one
    if !js_is_bytes(sv.cfg, js_get(sv.cfg, tb(sv.im, m, M_NODE()), "tools"), dig) { return }
    im_tools(sv, m, text)
}

fn js_is_bytes(j: Json, i: int, b: Bytes) -> bool {
    if js_kind(j, i) != 5 || js_size(j, i) != b.n { return false }
    return same_run(j.d.d, js_at(j, i), b.d, 0, b.n)
}

// Takes over a list of tools, which is in sv.a too, and writes the module
fn im_tools(mut sv: Server, m: int, text: Bytes) {
    st_free(sv.st, tb(sv.im, m, M_TOOLS()))
    st_free(sv.st, tb(sv.im, m, M_TEXT()))
    tb_set(sv.im, m, M_TOOLS(), st_of(sv.st, text))
    mut ident = bytes_new(64)
    mut o = bytes_new(4096)
    st_get(sv.st, tb(sv.im, m, M_IDENT()), ident)
    gen_module(sv.a, 0, ident, o)
    tb_set(sv.im, m, M_TEXT(), st_of(sv.st, o))
    sv.pj.stamp += 1
    tb_set(sv.im, m, M_STAMP(), sv.pj.stamp)
}

// What the user accepts: names, descriptions and schemas, in the order of the names. The list is in sv.a
fn tools_digest(mut sv: Server, mut o: Bytes) {
    mut rows = ints_new(64)
    mut k = 2
    while k < js_next(sv.a, 0) {
        if js_kind(sv.a, k) == 7 { ints_push(rows, k) }
        k = js_next(sv.a, k)
    }
    mut t = bytes_new(4096)
    for i in irange(0, rows.n) {
        mut best = i
        for j in irange(i + 1, rows.n) { if name_before(sv.a, rows.d[j], rows.d[best]) { best = j } }
        let r = rows.d[best]
        rows.d[best] = rows.d[i]
        rows.d[i] = r
        put_pinned(sv.a, r, "name", t)
        put_pinned(sv.a, r, "description", t)
        put_pinned(sv.a, r, "inputSchema", t)
        put_pinned(sv.a, r, "outputSchema", t)
    }
    mut d = bytes_new(32)
    sha256(sv.s, t.d, 0, t.n, d)
    put_str(o, "sha256:")
    put_hexes(o, d.d, 0, 32)
}
fn put_pinned(j: Json, t: int, key: str, mut o: Bytes) {
    let i = js_get(j, t, key)
    if i >= 0 { js_canon(j, i, o) }
    put(o, 10)
}
fn name_before(j: Json, a: int, b: int) -> bool {
    let x = js_get(j, a, "name")
    let y = js_get(j, b, "name")
    for i in irange(0, min2(js_size(j, x), js_size(j, y))) {
        let c = j.d.d[js_at(j, x) + i]
        let d = j.d.d[js_at(j, y) + i]
        if c != d { return c < d }
    }
    return js_size(j, x) < js_size(j, y)
}

// ---- starting -----------------------------------------------------------------------------------------------
fn im_fail(mut sv: Server, m: int, state: int, why: Bytes) {
    tb_set(sv.im, m, 0, state)
    st_clear(sv.st, tb(sv.im, m, M_WHY()))
    st_add(sv.st, tb(sv.im, m, M_WHY()), why)
    im_stop(sv, m)
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) != 0 && tb(sv.hp, h, H_KIND()) == 4 && tb(sv.hp, h, H_IM()) == m + 1 {
            if tb(sv.hp, h, 0) == 1 { help_not(sv, h, "Failed", why) }
        }
    }
}

fn im_stop(mut sv: Server, m: int) {
    let pid = tb(sv.im, m, M_PID())
    fd_close(sv.s, tb(sv.im, m, M_FD()))
    fd_close(sv.s, tb(sv.im, m, M_OUT()))
    tb_set(sv.im, m, M_FD(), 0 - 1)
    tb_set(sv.im, m, M_OUT(), 0 - 1)
    tb_set(sv.im, m, M_PID(), 0)
    tb_set(sv.im, m, M_T0(), 0)
    st_clear(sv.st, tb(sv.im, m, M_IN()))
    st_clear(sv.st, tb(sv.im, m, M_OB()))
    if pid > 0 {
        proc_kill(sv.s, 0 - pid, 9)
        proc_kill(sv.s, pid, 9)
        proc_reap(sv.s, pid, true)
    }
}

fn im_name(sv: Server, m: int, mut o: Bytes) { st_get(sv.st, tb(sv.im, m, M_NAME()), o) }

fn im_start(mut sv: Server, m: int) {
    let node = tb(sv.im, m, M_NODE())
    let command = js_get(sv.cfg, node, "command")
    mut why = bytes_new(256)
    if js_count(sv.cfg, command) <= 0 {
        if js_get(sv.cfg, node, "url") >= 0 { put_str(why, "servers with an address (url) need TLS, which this build of the toolchain does not have yet") } else { put_str(why, "rights.toml names no command for this server") }
        im_fail(sv, m, 1, why)
        return
    }
    mut args = bytes_new(256)
    mut path = bytes_new(256)
    mut k = command + 2
    while k < js_next(sv.cfg, command) { js_text(sv.cfg, k, args) ; put(args, 0) ; k = js_next(sv.cfg, k) }
    let first = js_size(sv.cfg, command + 2)
    if args.d[0] == 47 { put_slice(path, args.d, 0, first) } else {
        if !program_find(sv, args.d, 0, first, path) {
            put_str(why, "there is no program `") ; put_plain(why, args.d, 0, first) ; put_str(why, "` in PATH")
            im_fail(sv, m, 1, why)
            return
        }
    }
    mut env = bytes_new(1024)
    prog_env(sv, env)
    // Secrets of this server come from our own environment and go to nobody else
    let secrets = js_get(sv.cfg, node, "secrets")
    if js_kind(sv.cfg, secrets) == 6 {
        k = secrets + 2
        while k < js_next(sv.cfg, secrets) {
            mut name = bytes_new(32)
            mut value = bytes_new(128)
            js_text(sv.cfg, k, name)
            if env_get(sv.s, name, value) { put_slice(env, name.d, 0, name.n) ; put(env, 61) ; put_slice(env, value.d, 0, value.n) ; put(env, 0) }
            k = js_next(sv.cfg, k)
        }
    }
    if !im_spawn(sv, m, path, args, env) { put_str(why, "the program of this server does not start") ; im_fail(sv, m, 1, why) ; return }
    tb_set(sv.im, m, 0, 2)
    tb_set(sv.im, m, M_STEP(), 1)
    tb_set(sv.im, m, M_ERA(), 1)
    tb_set(sv.im, m, M_T0(), sv.now + 5000000000)
    mut o = bytes_new(256)
    im_begin(o, 1, "server/discover")
    im_meta(o)
    im_send(sv, m, o)
}

fn im_spawn(mut sv: Server, m: int, path: Bytes, args: Bytes, env: Bytes) -> bool {
    if !fd_pipe(sv.s) { return false }
    let his_in = sv.s.got.d[0]
    let my_in = sv.s.got.d[1]
    if !fd_pipe(sv.s) { fd_close(sv.s, his_in) ; fd_close(sv.s, my_in) ; return false }
    let my_out = sv.s.got.d[0]
    let his_out = sv.s.got.d[1]
    mut dir = bytes_new(128)
    put_slice(dir, sv.pl.home.d, 0, sv.pl.home.n)
    if dir.n == 0 { put(dir, 47) }
    sv.l.n = 0
    ints_push(sv.l, his_in)
    ints_push(sv.l, his_out)
    if sv.op.debug == 1 { ints_push(sv.l, 2) } else { ints_push(sv.l, 0 - 1) }
    let pid = proc_spawn(sv.s, path, args, env, sv.l, dir, 1024)
    fd_close(sv.s, his_in)
    fd_close(sv.s, his_out)
    if pid < 0 { fd_close(sv.s, my_in) ; fd_close(sv.s, my_out) ; return false }
    fd_flags(sv.s, my_in, true)
    fd_flags(sv.s, my_out, true)
    tb_set(sv.im, m, M_PID(), pid)
    tb_set(sv.im, m, M_FD(), my_in)
    tb_set(sv.im, m, M_OUT(), my_out)
    kq_watch(sv.s, sv.op.kq, pid)
    return true
}

// ---- messages --------------------------------------------------------------------------------------------------
fn im_begin(mut o: Bytes, id: int, method: str) {
    j_obj(o)
    j_kstr(o, "jsonrpc", "2.0")
    if id > 0 { j_kint(o, "id", id) }
    j_kstr(o, "method", method)
    j_key(o, "params")
    j_obj(o)
}
// The facts every request of the new revision carries. No abilities: such a server cannot ask the user or the model anything
fn im_meta(mut o: Bytes) {
    j_key(o, "_meta")
    j_obj(o)
    j_mcp(o, "protocolVersion") ; put(o, 34) ; put_str(o, "2026-07-28") ; put(o, 34)
    j_mcp(o, "clientInfo")
    rpc_info(o)
    j_mcp(o, "clientCapabilities")
    j_obj(o) ; j_end(o)
    j_end(o)
}
// Ends the two objects that im_begin has opened and sends the line
fn im_send(mut sv: Server, m: int, mut o: Bytes) {
    j_end(o)
    j_end(o)
    im_line(sv, m, o)
}
fn im_line(mut sv: Server, m: int, mut o: Bytes) {
    put(o, 10)
    st_add(sv.st, tb(sv.im, m, M_OB()), o)
    im_flush(sv, m)
}
fn im_flush(mut sv: Server, m: int) {
    let ob = tb(sv.im, m, M_OB())
    while st_size(sv.st, ob) > 0 && tb(sv.im, m, M_FD()) >= 0 {
        let k = fd_write(sv.s, tb(sv.im, m, M_FD()), sv.st.m.d, sv.st.at.d[ob], min2(st_size(sv.st, ob), 65536))
        if k == 0 - 2 { return }
        if k < 0 { st_clear(sv.st, ob) } else { st_drop(sv.st, ob, k) }
    }
}

fn im_polls(mut sv: Server) {
    for m in irange(0, sv.im.n) {
        if tb(sv.im, m, 0) == 2 || tb(sv.im, m, 0) == 3 {
            polls_add(sv.p, tb(sv.im, m, M_OUT()), 1, TAG_IM() + m * 2)
            if st_size(sv.st, tb(sv.im, m, M_OB())) > 0 { polls_add(sv.p, tb(sv.im, m, M_FD()), 4, TAG_IM() + m * 2 + 1) }
        }
    }
}

fn im_event(mut sv: Server, tag: int, seen: int) {
    let m = tag / 2
    if tb(sv.im, m, 0) != 2 && tb(sv.im, m, 0) != 3 { return }
    if (tag & 1) == 1 { im_flush(sv, m) ; return }
    mut b = bytes_new(65536)
    let k = fd_read(sv.s, tb(sv.im, m, M_OUT()), b, 262144)
    if k == 0 - 2 { return }
    if k <= 0 { im_gone(sv, m, "its process has ended") ; return }
    let h = tb(sv.im, m, M_IN())
    let had = st_size(sv.st, h)
    st_add(sv.st, h, b)
    // Whole lines
    mut from = had
    while tb(sv.im, m, 0) == 2 || tb(sv.im, m, 0) == 3 {
        let at = sv.st.at.d[h]
        let n = st_size(sv.st, h)
        let z = line_stop(sv.st.m.d, at + from, at + n) - at
        if z >= n { break }
        let good = json_load(sv.a, sv.st.m.d, at, z)
        st_drop(sv.st, h, z + 1)
        from = 0
        // A line that is no message is what a careless program prints: it is passed over
        if good { im_message(sv, m) }
    }
    if tb(sv.im, m, 0) == 2 || tb(sv.im, m, 0) == 3 { if st_size(sv.st, h) > LINE_MAX() { im_gone(sv, m, "it sent more than 16 MB in one message") } }
}

fn im_gone(mut sv: Server, m: int, text: str) {
    mut why = bytes_new(128)
    put_str(why, "the server `") ; im_name(sv, m, why) ; put_str(why, "` stopped: ") ; put_str(why, text)
    im_fail(sv, m, 1, why)
}

// The kernel says that a process has ended (help.r knows nothing about it)
fn im_ended(mut sv: Server, pid: int, status: int) {
    for m in irange(0, sv.im.n) {
        if tb(sv.im, m, 0) != 0 && tb(sv.im, m, M_PID()) == pid { tb_set(sv.im, m, M_PID(), 0) ; im_gone(sv, m, "its process has ended") }
    }
}

fn im_end(mut sv: Server) {
    for m in irange(0, sv.im.n) { if tb(sv.im, m, 0) != 0 { im_stop(sv, m) } }
}

// Steps that take too long. The result is the time to the next one in ms, -1 = none
fn im_next(mut sv: Server) -> int {
    mut next = 0 - 1
    for m in irange(0, sv.im.n) {
        if tb(sv.im, m, 0) == 2 {
            let left = tb(sv.im, m, M_T0()) - sv.now
            if left <= 0 {
                if tb(sv.im, m, M_STEP()) == 1 { im_initialize(sv, m) } else { im_gone(sv, m, "it did not answer within 30 seconds") }
                next = 0
            } else { next = sooner(next, left / 1000000 + 1) }
        }
    }
    return next
}

// The handshake of the older revision
fn im_initialize(mut sv: Server, m: int) {
    tb_set(sv.im, m, M_ERA(), 0)
    tb_set(sv.im, m, M_STEP(), 2)
    tb_set(sv.im, m, M_T0(), sv.now + 30000000000)
    mut o = bytes_new(256)
    im_begin(o, 2, "initialize")
    j_kstr(o, "protocolVersion", "2025-11-25")
    j_key(o, "capabilities") ; j_obj(o) ; j_end(o)
    j_key(o, "clientInfo")
    rpc_info(o)
    im_send(sv, m, o)
}

fn im_list(mut sv: Server, m: int, cursor: int) {
    mut o = bytes_new(256)
    im_begin(o, 3, "tools/list")
    if cursor >= 0 { j_key(o, "cursor") ; js_write(sv.a, cursor, o) }
    if tb(sv.im, m, M_ERA()) == 1 { im_meta(o) }
    if cursor < 0 { st_clear(sv.st, tb(sv.im, m, M_WHY())) }
    tb_set(sv.im, m, M_STEP(), 3)
    tb_set(sv.im, m, M_T0(), sv.now + 30000000000)
    im_send(sv, m, o)
}

// One message of the server, in sv.a
fn im_message(mut sv: Server, m: int) {
    if js_kind(sv.a, 0) != 7 { return }
    let id = js_get(sv.a, 0, "id")
    let method = js_get(sv.a, 0, "method")
    let res = js_get(sv.a, 0, "result")
    if js_kind(sv.a, method) == 5 {
        if id < 0 {
            if js_is(sv.a, method, "notifications/tools/list_changed") && tb(sv.im, m, 0) == 3 { tb_set(sv.im, m, 0, 2) ; im_list(sv, m, 0 - 1) }
            return
        }
        // It asks us. Only ping gets an answer: questions to the user or the model are not passed on
        mut o = bytes_new(256)
        j_obj(o)
        j_kstr(o, "jsonrpc", "2.0")
        j_key(o, "id") ; js_write(sv.a, id, o)
        if js_is(sv.a, method, "ping") { j_key(o, "result") ; j_obj(o) ; j_end(o) } else {
            j_key(o, "error")
            j_obj(o)
            j_kint(o, "code", 0 - 32601)
            j_kstr(o, "message", "This client passes no questions on to its user or its model")
            j_end(o)
        }
        j_end(o)
        im_line(sv, m, o)
        return
    }
    let n = js_int(sv.a, id, 0)
    if n > 3 { im_result(sv, m, n, res) ; return }
    let step = tb(sv.im, m, M_STEP())
    if step == 1 && n == 1 {
        mut new = false
        let list = js_get(sv.a, res, "supportedVersions")
        if js_kind(sv.a, list) == 6 {
            mut k = list + 2
            while k < js_next(sv.a, list) { if js_is(sv.a, k, "2026-07-28") { new = true } ; k = js_next(sv.a, k) }
        }
        if new { im_list(sv, m, 0 - 1) } else { im_initialize(sv, m) }
        return
    }
    if step == 2 && n == 2 {
        if js_kind(sv.a, res) != 7 { im_gone(sv, m, "it refused the handshake") ; return }
        mut o = bytes_new(128)
        im_begin(o, 0, "notifications/initialized")
        im_send(sv, m, o)
        im_list(sv, m, 0 - 1)
        return
    }
    if step == 3 && n == 3 { im_listed(sv, m, res) }
}

// A page of the list of tools. M_WHY collects them until the last one
fn im_listed(mut sv: Server, m: int, res: int) {
    let list = js_get(sv.a, res, "tools")
    if js_kind(sv.a, list) != 6 { im_gone(sv, m, "it gave no list of its tools") ; return }
    let h = tb(sv.im, m, M_WHY())
    mut t = bytes_new(4096)
    // The writer puts the commas between the tools of a page
    mut k = list + 2
    while k < js_next(sv.a, list) { k = js_write(sv.a, k, t) }
    if st_size(sv.st, h) > 0 && t.n > 0 { st_byte(sv.st, h, 44) }
    if st_size(sv.st, h) > 16000000 { im_gone(sv, m, "its list of tools is longer than 16 MB") ; return }
    st_add(sv.st, h, t)
    let cursor = js_get(sv.a, res, "nextCursor")
    if js_size(sv.a, cursor) > 0 { im_list(sv, m, cursor) ; return }
    t.n = 0
    put(t, 91)
    st_get(sv.st, h, t)
    put(t, 93)
    st_clear(sv.st, h)
    if !json_load(sv.a, t.d, 0, t.n) { im_gone(sv, m, "its list of tools cannot be read") ; return }
    tb_set(sv.im, m, M_T0(), 0)
    tb_set(sv.im, m, M_STEP(), 4)
    mut dig = bytes_new(80)
    tools_digest(sv, dig)
    if sv.op.role == 9 {
        // `rush mcp add`: the user is looking at the list now
        im_tools(sv, m, t)
        tb_set(sv.im, m, 0, 3)
        return
    }
    if !js_is_bytes(sv.cfg, js_get(sv.cfg, tb(sv.im, m, M_NODE()), "tools"), dig) {
        mut why = bytes_new(512)
        put_str(why, "the tools of `") ; im_name(sv, m, why) ; put_str(why, "` are not those the user has accepted")
        im_difference(sv, m, why)
        put_str(why, ". Nothing was called. Only the user can accept them, in a terminal: rush mcp accept ") ; im_name(sv, m, why)
        im_fail(sv, m, 4, why)
        return
    }
    if tb(sv.im, m, M_TEXT()) == 0 { im_tools(sv, m, t) }
    tb_set(sv.im, m, 0, 3)
    for c in irange(0, sv.hp.n) {
        if tb(sv.hp, c, 0) == 1 && tb(sv.hp, c, H_KIND()) == 4 && tb(sv.hp, c, H_IM()) == m + 1 && tb(sv.hp, c, H_PID()) == 0 { im_go(sv, c) }
    }
}

// Names that came, went or changed: the new list is in sv.a, the accepted one in M_TOOLS
fn im_difference(mut sv: Server, m: int, mut o: Bytes) {
    if tb(sv.im, m, M_TOOLS()) == 0 { return }
    mut old = json_new()
    mut t = bytes_new(4096)
    st_get(sv.st, tb(sv.im, m, M_TOOLS()), t)
    if !json_load(old, t.d, 0, t.n) { return }
    mut n = 0
    for side in irange(0, 2) {
        mut k = 2
        let last = js_next_of(sv.a, old, side)
        while k < last && n < 10 {
            mut name = bytes_new(64)
            mut verdict = 0
            if side == 0 {
                js_text(sv.a, js_get(sv.a, k, "name"), name)
                verdict = tool_same(sv.a, k, old, name)
                k = js_next(sv.a, k)
            } else {
                js_text(old, js_get(old, k, "name"), name)
                if tool_same(old, k, sv.a, name) == 1 { verdict = 3 }
                k = js_next(old, k)
            }
            if verdict > 0 {
                if n == 0 { put_str(o, ": ") } else { put_str(o, ", ") }
                n += 1
                if verdict == 1 { put_str(o, "new ") }
                if verdict == 2 { put_str(o, "changed ") }
                if verdict == 3 { put_str(o, "gone ") }
                put_plain(o, name.d, 0, min2(name.n, 60))
            }
        }
    }
}
fn js_next_of(a: Json, b: Json, side: int) -> int { if side == 0 { return js_next(a, 0) } ; return js_next(b, 0) }

// Compares the tool k of a with the one of the same name in b: 0 equal, 1 b has none, 2 different
fn tool_same(a: Json, k: int, b: Json, name: Bytes) -> int {
    let i = tool_find(b, name)
    if i < 0 { return 1 }
    mut x = bytes_new(1024)
    mut y = bytes_new(1024)
    put_pinned(a, k, "description", x) ; put_pinned(a, k, "inputSchema", x) ; put_pinned(a, k, "outputSchema", x)
    put_pinned(b, i, "description", y) ; put_pinned(b, i, "inputSchema", y) ; put_pinned(b, i, "outputSchema", y)
    if buf_same(x, y) { return 0 }
    return 2
}
// The tool with this name in a list, -1 = none
fn tool_find(j: Json, name: Bytes) -> int {
    mut k = 2
    while k < js_next(j, 0) {
        if js_is_bytes(j, js_get(j, k, "name"), name) { return k }
        k = js_next(j, k)
    }
    return 0 - 1
}

// ---- calls ---------------------------------------------------------------------------------------------------------
// The server a program means, -1 = none
fn im_find(sv: Server, ident: Bytes) -> int {
    for m in irange(0, sv.im.n) { if tb(sv.im, m, 0) != 0 { if st_is(sv.st, tb(sv.im, m, M_IDENT()), ident) { return m } } }
    return 0 - 1
}

// mcp SERVER TOOL JSON
fn im_call(mut sv: Server, q: Ask) {
    mut ident = bytes_new(64)
    mut tool = bytes_new(64)
    mut json = bytes_new(256)
    ask_put(q, 1, ident)
    ask_put(q, 2, tool)
    ask_put(q, 3, json)
    let m = im_find(sv, ident)
    if m < 0 || ident.n > 60 || tool.n > 200 {
        mut e = bytes_new(128)
        put_str(e, "no server `") ; put_plain(e, ident.d, 0, min2(ident.n, 60)) ; put_str(e, "` is configured. The user adds one in a terminal: rush mcp add NAME -- COMMAND")
        door_not(sv, q, "NotFound", e, 2)
        return
    }
    if sv.op.role != 0 { door_no(sv, q, "Denied", "this server was started with a role that calls no other servers", 1) ; return }
    if tb(sv.run, q.u, U_TOOL()) != T_RUN() { door_no(sv, q, "Denied", "tests call no other servers", 1) ; return }
    if !json_load(sv.a, json.d, 0, json.n) { door_no(sv, q, "Invalid", "the arguments are no JSON", 22) ; return }
    if js_kind(sv.a, 0) != 7 { door_no(sv, q, "Invalid", "the arguments are no object", 22) ; return }
    mut full = bytes_new(128)
    put_slice(full, ident.d, 0, ident.n) ; put(full, 46) ; put_slice(full, tool.d, 0, tool.n)
    mut wish = bytes_new(128)
    put_str(wish, "mcp:") ; put_slice(wish, full.d, 0, full.n)
    if !door_bounds(sv, q, wish) { return }
    if tb(sv.im, m, 0) == 4 { mut why = bytes_new(256) ; st_get(sv.st, tb(sv.im, m, M_WHY()), why) ; door_not(sv, q, "Denied", why, 1) ; return }
    let h = help_new(sv, q.u, 4, full)
    tb_set(sv.hp, h, H_IM(), m + 1)
    tb_set(sv.hp, h, H_ARGS(), st_of(sv.st, json))
    tb_set(sv.hp, h, H_T0(), sv.now + 120000000000)
    if !help_later(sv, q, h) { return }
    if tb(sv.im, m, 0) == 1 { im_start(sv, m) ; return }
    if tb(sv.im, m, 0) == 3 { im_go(sv, h) }
}

// The server is ready: look for the tool, ask the user if his file says so, send the call
fn im_go(mut sv: Server, h: int) {
    let m = tb(sv.hp, h, H_IM()) - 1
    let u = tb(sv.hp, h, H_RUN()) - 1
    mut full = bytes_new(128)
    mut name = bytes_new(64)
    st_get(sv.st, tb(sv.hp, h, H_NAME()), full)
    if !im_tool(sv, m, full, name) {
        mut e = bytes_new(128)
        put_str(e, "there is no tool `") ; put_plain(e, full.d, 0, full.n) ; put_str(e, "`; `search` with scope mcp lists them")
        help_not(sv, h, "NotFound", e)
        return
    }
    if u < 0 { help_no(sv, h, "Closed", "the cell has ended") ; return }
    im_words(sv, h, full)
    let node = tb(sv.im, m, M_NODE())
    if !js_has(sv.cfg, js_get(sv.cfg, node, "allow"), name) || js_has(sv.cfg, js_get(sv.cfg, node, "ask"), name) {
        // The question shows what will be sent, not what was announced
        sv.y.n = 0
        put_str(sv.y, "Rush: the model wants to call the tool ") ; put_plain(sv.y, full.d, 0, full.n) ; put_str(sv.y, " with")
        mut args = bytes_new(256)
        st_get(sv.st, tb(sv.hp, h, H_ARGS()), args)
        put_arguments(sv, args)
        put(sv.y, 10)
        put_str(sv.y, "Allow this call?")
        mut wish = bytes_new(128)
        mut why = bytes_new(32)
        put_str(wish, "mcp:") ; put_slice(wish, full.d, 0, full.n)
        put_str(why, "called while it ran")
        st_clear(sv.st, tb(sv.run, u, U_NEED()))
        need_put(sv, u, wish, why)
        tb_set(sv.hp, h, 0, 4)
        tb_set(sv.run, u, U_ASKS(), 2)
        run_ask(sv, u)
        return
    }
    im_tell(sv, h, name)
}

// Is the text one of a list?
fn js_has(j: Json, list: int, name: Bytes) -> bool {
    if js_kind(j, list) != 6 { return false }
    mut k = list + 2
    while k < js_next(j, list) { if js_is_bytes(j, k, name) { return true } ; k = js_next(j, k) }
    return false
}

// The arguments (JSON in args) as lines of the question in sv.y, each cut at 200 characters
fn put_arguments(mut sv: Server, args: Bytes) {
    if !json_load(sv.a, args.d, 0, args.n) { return }
    mut k = 2
    mut n = 0
    if js_count(sv.a, 0) == 0 { put_str(sv.y, " no arguments") }
    while k < js_next(sv.a, 0) {
        if n == 12 { put(sv.y, 10) ; put_str(sv.y, "  and ") ; put_int(sv.y, js_count(sv.a, 0) - 12) ; put_str(sv.y, " more arguments") ; return }
        n += 1
        mut t = bytes_new(256)
        js_write(sv.a, k + 2, t)
        put(sv.y, 10) ; put_str(sv.y, "  ")
        put_plain(sv.y, sv.a.d.d, js_at(sv.a, k), min2(js_size(sv.a, k), 60))
        put_str(sv.y, ": ")
        let z = cut_at(t.d, 0, t.n, 200)
        put_plain(sv.y, t.d, 0, z)
        if z < t.n { put_str(sv.y, " [") ; put_int(sv.y, t.n - z) ; put_str(sv.y, " more bytes]") }
        k = js_next(sv.a, k + 2)
    }
}

// The name the server uses for the tool `full` (server.tool as programs write it); the list of its tools is in sv.b afterwards
fn im_tool(mut sv: Server, m: int, full: Bytes, mut name: Bytes) -> bool {
    let k = im_tool_at(sv, m, full)
    if k >= 0 { js_text(sv.b, js_get(sv.b, k, "name"), name) }
    return k >= 0
}
fn im_tool_at(mut sv: Server, m: int, full: Bytes) -> int {
    mut t = bytes_new(4096)
    st_get(sv.st, tb(sv.im, m, M_TOOLS()), t)
    if !json_load(sv.b, t.d, 0, t.n) { return 0 - 1 }
    mut dot = 0
    while dot < full.n && full.d[dot] != 46 { dot += 1 }
    return tool_named(sv.b, 0, full.d, dot + 1, full.n - dot - 1)
}

// The arguments of a call in the words of its server: this is what the question shows and what is sent
fn im_words(mut sv: Server, h: int, full: Bytes) {
    let k = im_tool_at(sv, tb(sv.hp, h, H_IM()) - 1, full)
    mut args = bytes_new(256)
    mut o = bytes_new(256)
    st_get(sv.st, tb(sv.hp, h, H_ARGS()), args)
    if k < 0 || !json_load(sv.a, args.d, 0, args.n) { return }
    gen_words(sv.b, js_get(sv.b, k, "inputSchema"), sv.a, 0, true, 0 - 1, o)
    st_free(sv.st, tb(sv.hp, h, H_ARGS()))
    tb_set(sv.hp, h, H_ARGS(), st_of(sv.st, o))
}

fn im_tell(mut sv: Server, h: int, name: Bytes) {
    let m = tb(sv.hp, h, H_IM()) - 1
    mut args = bytes_new(256)
    st_get(sv.st, tb(sv.hp, h, H_ARGS()), args)
    mut o = bytes_new(args.n + 256)
    im_begin(o, tb(sv.hp, h, H_ID()) + 3, "tools/call")
    j_kall(o, "name", name)
    j_key(o, "arguments")
    put_slice(o, args.d, 0, args.n)
    if tb(sv.im, m, M_ERA()) == 1 { im_meta(o) }
    im_send(sv, m, o)
    // A row whose call is out has a number here, so that it is not sent again
    tb_set(sv.hp, h, H_PID(), 0 - 1)
    mut line = bytes_new(256)
    put_str(line, "called ") ; st_get(sv.st, tb(sv.hp, h, H_NAME()), line)
    let u = tb(sv.hp, h, H_RUN()) - 1
    if u >= 0 {
        did_line(sv, u, line)
        mut from = bytes_new(128)
        put_str(from, "answers of ") ; st_get(sv.st, tb(sv.hp, h, H_NAME()), from)
        door_was_read(sv, u, from)
    }
}

// The user has answered the question about a call
fn im_decided(mut sv: Server, u: int, yes: bool) {
    st_clear(sv.st, tb(sv.run, u, U_NEED()))
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) == 4 && tb(sv.hp, h, H_RUN()) == u + 1 {
            tb_set(sv.hp, h, 0, 1)
            tb_set(sv.hp, h, H_T0(), sv.now + 120000000000)
            if !yes { help_no(sv, h, "Denied", "the user said no to this call") ; return }
            let m = tb(sv.hp, h, H_IM()) - 1
            if tb(sv.im, m, 0) != 3 { help_no(sv, h, "Failed", "the server has ended in the meantime") ; return }
            mut full = bytes_new(128)
            mut name = bytes_new(64)
            st_get(sv.st, tb(sv.hp, h, H_NAME()), full)
            if im_tool(sv, m, full, name) { im_tell(sv, h, name) } else { help_no(sv, h, "NotFound", "the tool has gone") }
            return
        }
    }
}

// Nobody waits for this call any more
fn im_forget(mut sv: Server, h: int) {
    let m = tb(sv.hp, h, H_IM()) - 1
    if tb(sv.hp, h, H_PID()) != 0 - 1 || tb(sv.hp, h, 0) != 1 || m < 0 { return }
    if tb(sv.im, m, 0) != 3 { return }
    mut o = bytes_new(128)
    im_begin(o, 0, "notifications/cancelled")
    j_kint(o, "requestId", tb(sv.hp, h, H_ID()) + 3)
    im_send(sv, m, o)
}

// The answer to a call: structured content if there is some, otherwise its text (as JSON if it is JSON)
fn im_result(mut sv: Server, m: int, id: int, res: int) {
    for h in irange(0, sv.hp.n) {
        if tb(sv.hp, h, 0) == 1 && tb(sv.hp, h, H_KIND()) == 4 && tb(sv.hp, h, H_IM()) == m + 1 && tb(sv.hp, h, H_ID()) + 3 == id {
            tb_set(sv.hp, h, H_PID(), 0)
            mut t = bytes_new(1024)
            if js_kind(sv.a, res) != 7 {
                let msg = js_get(sv.a, js_get(sv.a, 0, "error"), "message")
                put_str(t, "the server refused the call: ")
                put_quoted(t, sv.a.d.d, js_at(sv.a, msg), js_size(sv.a, msg))
                help_not(sv, h, "Failed", t)
                return
            }
            if js_is(sv.a, js_get(sv.a, res, "resultType"), "input_required") { help_no(sv, h, "Denied", "this tool wants to ask the user or the model something; other servers may not do that") ; return }
            let content = js_get(sv.a, res, "content")
            let shaped = js_get(sv.a, res, "structuredContent")
            if js_kind(sv.a, content) == 6 {
                mut k = content + 2
                while k < js_next(sv.a, content) {
                    if js_is(sv.a, js_get(sv.a, k, "type"), "text") { if t.n > 0 { put(t, 10) } ; js_text(sv.a, js_get(sv.a, k, "text"), t) }
                    k = js_next(sv.a, k)
                }
            }
            if js_true(sv.a, js_get(sv.a, res, "isError")) {
                mut said = bytes_new(256)
                st_get(sv.st, tb(sv.hp, h, H_NAME()), said) ; put_str(said, " says: ")
                put_quoted(said, t.d, 0, t.n)
                help_not(sv, h, "Failed", said)
                return
            }
            mut o = bytes_new(t.n + 64)
            mut full = bytes_new(128)
            st_get(sv.st, tb(sv.hp, h, H_NAME()), full)
            let k = im_tool_at(sv, m, full)
            let shape = js_get(sv.b, k, "outputSchema")
            if shaped >= 0 { gen_words(sv.b, shape, sv.a, shaped, false, 0, o) } else {
                mut is_json = false
                if t.n > 1 { if t.d[0] == 123 || t.d[0] == 91 { is_json = json_load(sv.a, t.d, 0, t.n) } }
                if is_json { gen_words(sv.b, shape, sv.a, 0, false, 0, o) } else { j_all(o, t) }
            }
            help_ok(sv, h, o)
            return
        }
    }
}

// Words of others inside of a message of ours: in quotes, 200 bytes at most
fn put_quoted(mut o: Bytes, d: u8_buf, at: int, n: int) {
    put(o, 34)
    let z = cut_at(d, at, n, 200)
    put_plain(o, d, at, z)
    if z < n { put_str(o, "...") }
    put(o, 34)
}

// Searching needs no server: its module is among the files of the worker. What is missing there is said here
fn im_search_begin(mut sv: Server, u: int, args: int) { }
fn im_search(mut sv: Server, u: int) { }
