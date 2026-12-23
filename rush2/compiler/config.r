// The file of the user, ~/.config/rush/rights.toml: the only place that grants something for longer than a session or says which
// programs are started as servers. It is written by `rush allow` and `rush mcp add`, which ask a person at a terminal.
// What a project says (rush.toml) grants nothing and starts nothing.

fn conf_path(sv: Server, mut o: Bytes) { put_slice(o, sv.pl.conf.d, 0, sv.pl.conf.n) ; put_str(o, "/rights.toml") }

// Time, size and number of the file in one number, 0 = there is none
fn conf_mark(mut sv: Server) -> int {
    mut p = bytes_new(128)
    conf_path(sv, p)
    if !name_stat(sv.s, 0 - 2, p) { return 0 }
    return max2((sv.s.w[2] ^ (sv.s.w[1] << 40) ^ (sv.s.w[4] << 20)) & 4611686018427387903, 1)
}

// Reads the file into sv.cfg. A file that cannot be read grants nothing; e says why
fn conf_read(mut sv: Server, mut e: Bytes) -> bool {
    mut p = bytes_new(128)
    mut text = bytes_new(1024)
    mut json = bytes_new(1024)
    conf_path(sv, p)
    sv.op.conf = conf_mark(sv)
    let fd = fd_open_at(sv.s, 0 - 2, p, 4, 0)
    if fd >= 0 {
        // Nobody else may be able to write it, or to put another one in its place
        let me = sysi(sv.s, C_GETUID(), 0, 0, 0, 0)
        let good = fd_stat(sv.s, fd) && sv.s.w[0] == 1 && (le16(sv.s.b, 4) & 18) == 0 && (le32(sv.s.b, 16) == me || le32(sv.s.b, 16) == 0)
        let safe = name_stat(sv.s, 0 - 2, sv.pl.conf) && (le16(sv.s.b, 4) & 18) == 0 && (le32(sv.s.b, 16) == me || le32(sv.s.b, 16) == 0)
        if good && safe { fd_all(sv.s, fd, 1048576, text) } else {
            if good { put_str(e, "other users can write its folder, so it is not used: chmod 700") } else { put_str(e, "other users can write this file, so it is not used: chmod 600") }
        }
        fd_close(sv.s, fd)
    }
    let ok = e.n == 0 && toml_json(text, json, e)
    if !ok { json.n = 0 ; put_str(json, "{}") }
    json_load(sv.cfg, json.d, 0, json.n)
    return ok
}

// Rights of this project and servers of the user, at the start and whenever the file has changed
fn conf_load(mut sv: Server) {
    mut e = bytes_new(128)
    if !conf_read(sv, e) { log_line(sv, "rights.toml grants nothing: ", e) }
    sv.tx.grants.n = 0
    sv.tx.bad.n = 0
    put_slice(sv.tx.bad, e.d, 0, e.n)
    im_end(sv)
    tb_clear(sv.im)
    im_load(sv)
    if sv.pj.on == 0 { return }
    project_wishes(sv)
    mut node = js_find(sv.cfg, 0, sv.pl.root.d, 0, sv.pl.root.n)
    if js_kind(sv.cfg, node) != 7 {
        // With a slash at its end the name means the same folder
        mut slash = bytes_new(128)
        put_slice(slash, sv.pl.root.d, 0, sv.pl.root.n) ; put(slash, 47)
        node = js_find(sv.cfg, 0, slash.d, 0, slash.n)
    }
    if js_kind(sv.cfg, node) != 7 { return }
    // A new folder at the same place starts without rights
    let folder = js_get(sv.cfg, node, "folder")
    if folder >= 0 {
        mut root = bytes_new(128)
        put_slice(root, sv.pl.root.d, 0, sv.pl.root.n)
        if !name_stat(sv.s, 0 - 2, root) { return }
        if js_int(sv.cfg, folder, 0) != sv.s.w[4] { put_str(sv.tx.bad, "the folder of this project is not the one the rights were given for") ; return }
    }
    let list = js_get(sv.cfg, node, "allow")
    if js_kind(sv.cfg, list) != 6 { return }
    mut k = list + 2
    while k < js_next(sv.cfg, list) {
        mut one = bytes_new(128)
        mut t = bytes_new(128)
        e.n = 0
        js_text(sv.cfg, k, t)
        if door_norm(sv, t.d, 0, t.n, true, one, e) { put_slice(sv.tx.grants, one.d, 0, one.n) ; put(sv.tx.grants, 10) } else { log_line(sv, "a right in rights.toml is not used: ", e) }
        k = js_next(sv.cfg, k)
    }
}

// A project cannot give itself rights or servers. When its rush.toml tries, that is said once, so that nobody wonders
fn project_wishes(mut sv: Server) {
    mut p = bytes_new(128)
    mut text = bytes_new(1024)
    mut json = bytes_new(1024)
    mut e = bytes_new(128)
    put_slice(p, sv.pl.root.d, 0, sv.pl.root.n) ; put_str(p, "/rush.toml")
    let fd = fd_open_at(sv.s, 0 - 2, p, 536870912 + 4, 0)
    if fd < 0 { return }
    if fd_stat(sv.s, fd) { if sv.s.w[0] == 1 { fd_all(sv.s, fd, 1048576, text) } }
    fd_close(sv.s, fd)
    if !toml_json(text, json, e) { return }
    if !json_load(sv.a, json.d, 0, json.n) { return }
    if js_get(sv.a, 0, "mcp") < 0 && js_get(sv.a, 0, "rights") < 0 && js_get(sv.a, 0, "allow") < 0 { return }
    p.n = 0
    put_str(p, "a project cannot give itself rights or servers: `rush allow` and `rush mcp add` in a terminal do that")
    log_line(sv, "rush.toml: [mcp], [rights] and allow are not used: ", p)
}

fn conf_again(mut sv: Server) {
    if conf_mark(sv) == sv.op.conf { return }
    for h in irange(0, sv.hp.n) { if tb(sv.hp, h, 0) != 0 && tb(sv.hp, h, H_KIND()) == 4 { return } }
    conf_load(sv)
}

// ---- writing the file ------------------------------------------------------------------------------------------
// The value i with the value at `path` (names with a zero byte between them) replaced by the JSON text val, or removed
fn js_with(j: Json, i: int, path: Bytes, at: int, val: Bytes, mut o: Bytes) {
    if at > path.n { put_slice(o, val.d, 0, val.n) ; return }
    mut z = at
    while z < path.n && path.d[z] != 0 { z += 1 }
    mut there = false
    j_obj(o)
    if js_kind(j, i) == 7 {
        mut k = i + 2
        while k < js_next(j, i) {
            mut same = js_size(j, k) == z - at
            if same { same = same_run(j.d.d, js_at(j, k), path.d, at, z - at) }
            if same { there = true }
            if !same || z < path.n || val.n > 0 {
                js_write(j, k, o)
                put(o, 58)
                if same { js_with(j, k + 2, path, z + 1, val, o) } else { js_write(j, k + 2, o) }
            }
            k = js_next(j, k + 2)
        }
    }
    if !there && val.n > 0 {
        j_sep(o)
        j_quote(o, path.d, at, z - at)
        put(o, 58)
        js_with(j, 0 - 1, path, z + 1, val, o)
    }
    j_end(o)
}

fn toml_quote(mut o: Bytes, d: u8_buf, at: int, n: int) {
    put(o, 34)
    for i in irange(at, at + n) {
        let c = d[i]
        if c == 34 || c == 92 { put(o, 92) ; put(o, c) } else {
            if c == 10 { put(o, 92) ; put(o, 110) } else { if c >= 32 && c != 127 { put(o, c) } }
        }
    }
    put(o, 34)
}
fn toml_name(mut o: Bytes, j: Json, k: int) {
    mut bare = js_size(j, k) > 0
    for i in irange(js_at(j, k), js_at(j, k) + js_size(j, k)) { if !(word_sign(j.d.d[i]) || j.d.d[i] == 45) || j.d.d[i] > 127 { bare = false } }
    if bare { js_text(j, k, o) } else { toml_quote(o, j.d.d, js_at(j, k), js_size(j, k)) }
}
fn toml_of(j: Json, i: int, mut o: Bytes) {
    let kind = js_kind(j, i)
    if kind == 5 { toml_quote(o, j.d.d, js_at(j, i), js_size(j, i)) ; return }
    if kind == 6 {
        put(o, 91)
        mut k = i + 2
        while k < js_next(j, i) { if k > i + 2 { put_str(o, ", ") } ; toml_of(j, k, o) ; k = js_next(j, k) }
        put(o, 93)
        return
    }
    if kind == 7 {
        put_str(o, "{ ")
        mut k = i + 2
        while k < js_next(j, i) { if k > i + 2 { put_str(o, ", ") } ; toml_name(o, j, k) ; put_str(o, " = ") ; toml_of(j, k + 2, o) ; k = js_next(j, k + 2) }
        put_str(o, " }")
        return
    }
    mut t = bytes_new(32)
    js_write(j, i, t)
    put_slice(o, t.d, 0, t.n)
}

// [section] with its lines; tables inside of it become sections of their own
fn toml_section(j: Json, i: int, head: Bytes, mut o: Bytes) {
    mut lines = bytes_new(256)
    mut k = i + 2
    while k < js_next(j, i) {
        if js_kind(j, k + 2) != 7 { toml_name(lines, j, k) ; put_str(lines, " = ") ; toml_of(j, k + 2, lines) ; put(lines, 10) }
        k = js_next(j, k + 2)
    }
    if lines.n > 0 { put(o, 10) ; put(o, 91) ; put_slice(o, head.d, 0, head.n) ; put(o, 93) ; put(o, 10) ; put_slice(o, lines.d, 0, lines.n) }
    k = i + 2
    while k < js_next(j, i) {
        if js_kind(j, k + 2) == 7 {
            mut h = bytes_new(64)
            put_slice(h, head.d, 0, head.n)
            put(h, 46)
            toml_name(h, j, k)
            toml_section(j, k + 2, h, o)
        }
        k = js_next(j, k + 2)
    }
}

// Puts one value into the file of the user. path: names with zero bytes between them; val: JSON
fn conf_set(mut sv: Server, path: Bytes, val: Bytes) -> bool {
    mut t = bytes_new(1024)
    js_with(sv.cfg, 0, path, 0, val, t)
    if !json_load(sv.cfg, t.d, 0, t.n) { return false }
    mut o = bytes_new(1024)
    put_str(o, "# Rights that were given for good. Written by `rush allow` and `rush mcp`; remarks are not kept.") ; put(o, 10)
    mut k = 2
    while k < js_next(sv.cfg, 0) {
        if js_kind(sv.cfg, k + 2) == 7 {
            mut h = bytes_new(64)
            toml_name(h, sv.cfg, k)
            toml_section(sv.cfg, k + 2, h, o)
        }
        k = js_next(sv.cfg, k + 2)
    }
    mut name = bytes_new(16)
    put_str(name, "rights.toml")
    return conf_write(sv, name, o)
}

// Writes a file of the folder with the settings: a new one beside it, then a change of the name
fn conf_write(mut sv: Server, name: Bytes, text: Bytes) -> bool {
    folders_make(sv.s, sv.pl.conf)
    let dir = fd_open_at(sv.s, 0 - 2, sv.pl.conf, 1048580, 0)
    if dir < 0 { return false }
    mut tmp = bytes_new(32)
    put_str(tmp, ".new-")
    mut r = bytes_new(8)
    put_random(sv.s, r, 8)
    put_hexes(tmp, r.d, 0, 8)
    let fd = fd_open_at(sv.s, dir, tmp, 2817, 384)
    mut ok = fd >= 0
    if ok { ok = fd_write_all(sv.s, fd, text.d, 0, text.n) ; fd_close(sv.s, fd) }
    if ok { ok = name_change(sv.s, dir, tmp, dir, name) }
    fd_close(sv.s, dir)
    return ok
}

// Makes a folder and those above it, for the user alone
fn folders_make(mut s: Sys, path: Bytes) {
    mut t = bytes_new(path.n + 1)
    for i in irange(0, path.n + 1) {
        mut ends = i == path.n
        if !ends { ends = path.d[i] == 47 && i > 0 }
        if ends {
            t.n = 0
            put_slice(t, path.d, 0, i)
            let c = c_text(s, t)
            sysi(s, C_MKDIRAT(), 0 - 2, c, 448, 0)
        }
    }
}

// ---- at the terminal ----------------------------------------------------------------------------------------------
fn person_here(mut s: Sys) -> bool { return sysi(s, C_ISATTY(), 0, 0, 0, 0) == 1 && sysi(s, C_ISATTY(), 2, 0, 0, 0) == 1 }

fn tell_person(mut s: Sys, b: Bytes) { fd_write_all(s, 2, b.d, 0, b.n) }

// Asks and reads one line: 1 for y or yes, 2 for s (session), 0 for everything else
fn person_says(mut s: Sys, question: Bytes) -> int {
    tell_person(s, question)
    mut line = bytes_new(64)
    while line.n < 1000 {
        let k = fd_read(s, 0, line, 1)
        if k <= 0 { break }
        if line.d[line.n - 1] == 10 { break }
    }
    if line.n == 0 { return 0 }
    if low(line.d[0]) == 121 { return 1 }
    if low(line.d[0]) == 115 { return 2 }
    return 0
}

fn cli_fail(mut sv: Server, text: str) -> int {
    mut o = bytes_new(256)
    put_str(o, "rush: ") ; put_str(o, text) ; put(o, 10)
    tell_person(sv.s, o)
    return 2
}

// rush allow RIGHT...
fn allow_main(mut sv: Server, first: int) -> int {
    if io_argc() <= first { return cli_fail(sv, "usage: rush allow RIGHT ..., for example fs.write:out/ net:api.github.com env:LANG proc:git") }
    if sv.pj.on == 0 { return cli_fail(sv, "rights belong to a project: go to its folder first") }
    if !person_here(sv.s) { return cli_fail(sv, "only a person at a terminal can give rights for good") }
    mut o = bytes_new(512)
    mut list = bytes_new(256)
    let node = js_find(sv.cfg, 0, sv.pl.root.d, 0, sv.pl.root.n)
    let old = js_get(sv.cfg, node, "allow")
    j_arr(list)
    if js_kind(sv.cfg, old) == 6 { mut k = old + 2 ; while k < js_next(sv.cfg, old) { js_write(sv.cfg, k, list) ; k = js_next(sv.cfg, k) } }
    put_str(o, "Programs that the model runs for ") ; put_plain(o, sv.pl.root.d, 0, sv.pl.root.n) ; put_str(o, " may from now on, without a question:")
    for i in irange(first, io_argc()) {
        mut t = bytes_new(128)
        mut one = bytes_new(128)
        mut e = bytes_new(128)
        put_str(t, io_arg(i))
        if !door_norm(sv, t.d, 0, t.n, true, one, e) { put_str(e, " (") ; put_plain(e, t.d, 0, min2(t.n, 100)) ; put(e, 41) ; put(e, 10) ; tell_person(sv.s, e) ; return 2 }
        put(o, 10) ; put_str(o, "  ")
        put_wish(sv, right_kind(one.d, 0, one.n), one.d, 0, one.n, o)
        t.n = 0
        put_right(sv.pl, one.d, 0, one.n, t)
        j_all(list, t)
    }
    j_shut(list)
    put(o, 10) ; put_str(o, "Agreed? [y/N] ")
    if person_says(sv.s, o) != 1 { return cli_fail(sv, "nothing was changed") }
    mut path = bytes_new(128)
    put_slice(path, sv.pl.root.d, 0, sv.pl.root.n) ; put(path, 0) ; put_str(path, "allow")
    mut root = bytes_new(128)
    put_slice(root, sv.pl.root.d, 0, sv.pl.root.n)
    mut ok = conf_set(sv, path, list)
    if ok && name_stat(sv.s, 0 - 2, root) {
        path.n = root.n + 1
        put_str(path, "folder")
        mut number = bytes_new(32)
        put_int(number, sv.s.w[4])
        ok = conf_set(sv, path, number)
    }
    if !ok { return cli_fail(sv, "the file of the rights cannot be written") }
    return 0
}

// rush mcp add NAME [--secret VARIABLE] [--allow TOOL] -- COMMAND ARGUMENT...
fn mcp_add_main(mut sv: Server, first: int) -> int {
    if !person_here(sv.s) { return cli_fail(sv, "only a person at a terminal can add a server") }
    if io_argc() <= first { return cli_fail(sv, "usage: rush mcp add NAME [--secret VARIABLE] [--allow TOOL] -- COMMAND ARGUMENT ...") }
    mut name = bytes_new(64)
    put_str(name, io_arg(first))
    for i in irange(0, name.n) { if !word_sign(name.d[i]) && name.d[i] != 45 { return cli_fail(sv, "the name of a server has letters, digits, _ and - only") } }
    if name.n == 0 || name.n > 59 { return cli_fail(sv, "the name of a server has 1 to 59 letters") }
    if im_taken(name) { return cli_fail(sv, "connect and serve are functions of the module mcp: choose another name for the server") }
    mut command = bytes_new(256)
    mut secrets = bytes_new(64)
    mut allow = bytes_new(64)
    j_arr(command) ; j_arr(secrets) ; j_arr(allow)
    mut i = first + 1
    mut inside = false
    while i < io_argc() {
        mut a = bytes_new(128)
        put_str(a, io_arg(i))
        if inside { j_all(command, a) } else {
            if name_eq(a, "--") { inside = true } else {
                mut b = bytes_new(64)
                if i + 1 < io_argc() { put_str(b, io_arg(i + 1)) }
                if name_eq(a, "--secret") { j_all(secrets, b) } else { if name_eq(a, "--allow") { j_all(allow, b) } else { return cli_fail(sv, "the command stands behind --") } }
                i += 1
            }
        }
        i += 1
    }
    j_shut(command) ; j_shut(secrets) ; j_shut(allow)
    if command.n < 3 { return cli_fail(sv, "the command is missing: rush mcp add NAME -- COMMAND ARGUMENT ...") }
    mut entry = bytes_new(512)
    j_obj(entry)
    j_key(entry, "command") ; put_slice(entry, command.d, 0, command.n)
    if secrets.n > 2 { j_key(entry, "secrets") ; put_slice(entry, secrets.d, 0, secrets.n) }
    if allow.n > 2 { j_key(entry, "allow") ; put_slice(entry, allow.d, 0, allow.n) }
    j_end(entry)
    mut path = bytes_new(64)
    put_str(path, "mcp") ; put(path, 0) ; put_slice(path, name.d, 0, name.n)
    mut t = bytes_new(1024)
    js_with(sv.cfg, 0, path, 0, entry, t)
    json_load(sv.cfg, t.d, 0, t.n)
    return mcp_accept(sv, name)
}

// Starts the server, shows its tools and writes down which list the person has agreed to
fn mcp_accept(mut sv: Server, name: Bytes) -> int {
    if !person_here(sv.s) { return cli_fail(sv, "only a person at a terminal can accept the tools of a server") }
    im_end(sv)
    tb_clear(sv.im)
    im_load(sv)
    mut m = 0 - 1
    for k in irange(0, sv.im.n) { if tb(sv.im, k, 0) != 0 { if st_is(sv.st, tb(sv.im, k, M_NAME()), name) { m = k } } }
    if m < 0 { return cli_fail(sv, "no server with this name is configured") }
    mut old = bytes_new(1024)
    st_get(sv.st, tb(sv.im, m, M_TOOLS()), old)
    sv.op.role = 9
    sv.now = now_ns(sv.s)
    im_start(sv, m)
    while tb(sv.im, m, 0) == 2 {
        let ms = im_next(sv)
        polls_clear(sv.p)
        im_polls(sv)
        polls_wait(sv.s, sv.p, ms)
        sv.now = now_ns(sv.s)
        for i in irange(0, sv.p.n) { let seen = polls_seen(sv.p, i) ; if seen != 0 { im_event(sv, sv.p.tag.d[i] - TAG_IM(), seen) } }
    }
    if tb(sv.im, m, 0) != 3 {
        mut why = bytes_new(256)
        put_str(why, "rush: ") ; st_get(sv.st, tb(sv.im, m, M_WHY()), why) ; put(why, 10)
        tell_person(sv.s, why)
        return 1
    }
    mut tools = bytes_new(4096)
    st_get(sv.st, tb(sv.im, m, M_TOOLS()), tools)
    json_load(sv.a, tools.d, 0, tools.n)
    mut o = bytes_new(1024)
    put_str(o, "The server `") ; put_slice(o, name.d, 0, name.n) ; put_str(o, "` says it has these tools (its own words):")
    mut k = 2
    while k < js_next(sv.a, 0) {
        put(o, 10) ; put_str(o, "  ")
        let n = js_get(sv.a, k, "name")
        put_plain(o, sv.a.d.d, js_at(sv.a, n), min2(js_size(sv.a, n), 60))
        if js_has_at(sv, m, "allow", n) { put_str(o, " [without a question]") }
        let about = js_get(sv.a, k, "description")
        if about >= 0 {
            put_str(o, "  ")
            let z = cut_at(sv.a.d.d, js_at(sv.a, about), js_size(sv.a, about), 100)
            mut line = bytes_new(128)
            put_plain(line, sv.a.d.d, js_at(sv.a, about), z)
            for c in irange(0, line.n) { if line.d[c] == 10 { put(o, 32) } else { put(o, line.d[c]) } }
        }
        k = js_next(sv.a, k)
    }
    if old.n > 0 {
        st_free(sv.st, tb(sv.im, m, M_TOOLS()))
        tb_set(sv.im, m, M_TOOLS(), st_of(sv.st, old))
        put(o, 10) ; put_str(o, "Compared with the list that was accepted before")
        let at = o.n
        im_difference(sv, m, o)
        if o.n == at { put_str(o, ": the same") }
    }
    put(o, 10)
    put_str(o, "It runs as you, outside of any lock. Tools without a mark ask you at every call. Accept? [y/N] ")
    let yes = person_says(sv.s, o) == 1
    im_end(sv)
    if !yes { return cli_fail(sv, "nothing was changed") }
    mut dig = bytes_new(80)
    mut val = bytes_new(80)
    mut path = bytes_new(128)
    json_load(sv.a, tools.d, 0, tools.n)
    tools_digest(sv, dig)
    j_all(val, dig)
    put_tools_path(sv, name, path)
    mut file = bytes_new(64)
    mut z = path.n
    while path.d[z - 1] != 47 { z -= 1 }
    put_slice(file, path.d, z, path.n - z)
    if !conf_write(sv, file, tools) { return cli_fail(sv, "the list of tools cannot be written") }
    path.n = 0
    put_str(path, "mcp") ; put(path, 0) ; put_slice(path, name.d, 0, name.n) ; put(path, 0) ; put_str(path, "tools")
    if !conf_set(sv, path, val) { return cli_fail(sv, "the file of the rights cannot be written") }
    return 0
}

fn js_has_at(sv: Server, m: int, key: str, n: int) -> bool {
    mut name = bytes_new(64)
    js_text(sv.a, n, name)
    return js_has(sv.cfg, js_get(sv.cfg, tb(sv.im, m, M_NODE()), key), name)
}
