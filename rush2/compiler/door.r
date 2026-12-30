// The door: everything a locked process cannot open itself is opened here, after the right was compared (rights.r).
// A question is a list of fields with zero bytes between them; the first is the operation. Groups "+N" and N rights in front of it
// are the `uses` of the function that asks: each group must cover the place too.
// The answer: "ok" and fields, or the name of an error, a sentence for people, the number of the system.

// ---- what is open for a run -------------------------------------------------------------------------
fn FD_RUN() -> int { return 1 }       // run + 1, 0 = belongs to the session
fn FD_SE() -> int { return 2 }        // session + 1
fn FD_FD() -> int { return 3 }        // our second descriptor
fn FD_KIND() -> int { return 4 }      // 1 a file that is written, 2 a connection, 3 a file beside its target (replace)
fn FD_NAME() -> int { return 5 }      // text: as people read it
fn FD_ONCE() -> int { return 6 }      // opened with a right for one cell
fn FD_DIR() -> int { return 7 }       // replace: the folder
fn FD_TMP() -> int { return 8 }       // replace, text: the name beside the target
fn FD_TO() -> int { return 9 }        // replace, text: the name of the target
fn FD_INO() -> int { return 10 }      // a file that is written: its number in the file system,
fn FD_HAD() -> int { return 11 }      // its size on the disk when it was opened,
fn FD_INNER() -> int { return 12 }    // 1: it is in the private folder
fn FD_COLS() -> int { return 13 }

// ---- comparing ---------------------------------------------------------------------------------------------
// The normal form of a right with the real place: links followed, programs looked up. broad: without an argument is allowed
fn door_norm(mut sv: Server, d: u8_buf, at: int, last: int, broad: bool, mut o: Bytes, mut e: Bytes) -> bool {
    mut t = bytes_new(256)
    if !right_norm(sv.pl, d, at, last, broad, t, e) { return false }
    let k = right_kind(t.d, 0, t.n)
    let a = len(right_word(k)) + 1
    if t.n < a || k > 5 || k == 3 || k == 4 { put_slice(o, t.d, 0, t.n) ; return true }
    if k == 5 {
        if t.d[a] == 47 { put_slice(o, t.d, 0, t.n) ; return true }
        put_str(o, "proc:")
        if program_find(sv, t.d, a, t.n, o) { return true }
        put_str(e, "there is no program with this name in PATH")
        return false
    }
    let folder = t.d[t.n - 1] == 47
    mut p = bytes_new(t.n)
    put_slice(p, t.d, a, t.n - a - b2i(folder))
    let from = o.n
    put_slice(o, t.d, 0, a)
    put_real(sv.s, p, o)
    if folder && o.d[o.n - 1] != 47 { put(o, 47) }
    // The real place has to pass the same rules
    mut again = bytes_new(256)
    return right_norm(sv.pl, o.d, from, o.n, broad, again, e)
}
fn door_wish(mut sv: Server, d: u8_buf, at: int, last: int, mut o: Bytes, mut e: Bytes) -> bool { return door_norm(sv, d, at, last, false, o, e) }

fn program_find(mut sv: Server, d: u8_buf, at: int, last: int, mut o: Bytes) -> bool {
    mut path = bytes_new(256)
    mut name = bytes_new(8)
    put_str(name, "PATH")
    if !env_get(sv.s, name, path) { put_str(path, "/usr/bin:/bin") }
    put(path, 58)
    mut t = bytes_new(256)
    mut from = 0
    for i in irange(0, path.n) {
        if path.d[i] == 58 {
            if i > from && path.d[from] == 47 {
                t.n = 0
                put_slice(t, path.d, from, i - from)
                put(t, 47)
                put_slice(t, d, at, last - at)
                let fd = fd_open_at(sv.s, 0 - 2, t, 4, 0)
                if fd >= 0 {
                    let is_file = fd_stat(sv.s, fd) && sv.s.w[0] == 1 && (le16(sv.s.b, 4) & 73) != 0
                    fd_close(sv.s, fd)
                    if is_file { put_slice(o, t.d, 0, t.n) ; return true }
                }
            }
            from = i + 1
        }
    }
    return false
}

// Does one of the lines cover the wish? A right for one name does not cover a folder with everything below
fn lines_cover(lines: Bytes, wish: Bytes) -> bool {
    mut w = bytes_new(wish.n)
    let folder = wish.n > 1 && wish.d[wish.n - 1] == 47
    put_slice(w, wish.d, 0, wish.n - b2i(folder))
    mut r = bytes_new(256)
    mut from = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            r.n = 0
            put_slice(r, lines.d, from, i - from)
            if r.n > 0 && (!folder || r.d[r.n - 1] == 47 || r.n <= 8) {
                if right_covers(r, w) { return true }
            }
            from = i + 1
        }
    }
    return false
}

// Who gave the right: 0 nobody, 1 everybody has it or the file of the user, 2 the session, 3 this run
fn door_giver(mut sv: Server, u: int, wish: Bytes) -> int {
    mut t = bytes_new(256)
    let closed = rights_closed(sv)
    if sv.pj.on == 1 {
        put_str(t, "fs.read:")
        put_slice(t, sv.pl.root.d, 0, sv.pl.root.n)
        put(t, 47) ; put(t, 10)
        if lines_cover(t, wish) { return 1 }
    }
    if !closed && lines_cover(sv.tx.grants, wish) { return 1 }
    let e = tb(sv.run, u, U_SE()) - 1
    if e >= 0 {
        t.n = 0
        st_get(sv.st, tb(sv.se, e, S_GRANT()), t)
        if lines_cover(t, wish) { return 2 }
    }
    t.n = 0
    st_get(sv.st, tb(sv.run, u, U_ONCE()), t)
    if lines_cover(t, wish) { return 3 }
    return 0
}
fn door_granted(mut sv: Server, u: int, wish: Bytes) -> bool { return door_giver(sv, u, wish) > 0 }

// ---- fields and answers ------------------------------------------------------------------------------------------
// The question in hand: b its bytes, f start and end of each field, i the field of the operation
struct Ask { b: Bytes, f: Ints, i: int, w: int, u: int }

fn ask_is(q: Ask, k: int, s: str) -> bool {
    let at = (q.i + k) * 2
    if at >= q.f.n { return false }
    return q.f.d[at + 1] - q.f.d[at] == len(s) && run_is(q.b.d, q.f.d[at], q.f.d[at + 1], s)
}
fn ask_has(q: Ask, k: int) -> bool { return (q.i + k) * 2 < q.f.n }
fn ask_put(q: Ask, k: int, mut o: Bytes) {
    let at = (q.i + k) * 2
    if at < q.f.n { put_slice(o, q.b.d, q.f.d[at], q.f.d[at + 1] - q.f.d[at]) }
}
fn ask_int(q: Ask, k: int) -> int {
    let at = (q.i + k) * 2
    if at >= q.f.n { return 0 - 1 }
    mut v = 0
    if q.f.d[at + 1] == q.f.d[at] || q.f.d[at + 1] - q.f.d[at] > 12 { return 0 - 1 }
    for i in irange(q.f.d[at], q.f.d[at + 1]) {
        if !is_num(q.b.d[i]) { return 0 - 1 }
        v = v * 10 + q.b.d[i] - 48
    }
    return v
}

fn door_question(mut sv: Server, w: int, u: int) {
    mut q = Ask { b: bytes_new(sv.y.n + 1), f: ints_new(32), i: 0, w: w, u: u }
    put_slice(q.b, sv.y.d, 0, sv.y.n)
    mut from = 0
    for i in irange(0, q.b.n) {
        if q.b.d[i] == 0 { ints_push(q.f, from) ; ints_push(q.f, i) ; from = i + 1 }
    }
    ints_push(q.f, from)
    ints_push(q.f, q.b.n)
    // Over the groups of `uses`
    while q.i * 2 < q.f.n && q.b.d[q.f.d[q.i * 2]] == 43 && q.f.d[q.i * 2 + 1] > q.f.d[q.i * 2] {
        mut n = 0
        for i in irange(q.f.d[q.i * 2] + 1, min2(q.f.d[q.i * 2 + 1], q.f.d[q.i * 2] + 6)) { n = n * 10 + (q.b.d[i] & 15) }
        q.i += 1 + n
    }
    if !ask_has(q, 0) { door_no(sv, q, "Invalid", "the question has no operation", 22) ; return }
    if ask_is(q, 0, "open") { door_open(sv, q) ; return }
    if ask_is(q, 0, "stat") { door_stat(sv, q) ; return }
    if ask_is(q, 0, "list") { door_list(sv, q) ; return }
    if ask_is(q, 0, "map") { door_map(sv, q) ; return }
    if ask_is(q, 0, "replace") { door_replace(sv, q) ; return }
    if ask_is(q, 0, "commit") || ask_is(q, 0, "drop") { door_commit(sv, q, ask_is(q, 0, "commit")) ; return }
    if ask_is(q, 0, "mkdir") { door_mkdir(sv, q) ; return }
    if ask_is(q, 0, "remove") { door_remove(sv, q) ; return }
    if ask_is(q, 0, "rename") { door_rename(sv, q) ; return }
    if ask_is(q, 0, "temp") { door_temp(sv, q) ; return }
    if ask_is(q, 0, "env") { door_env(sv, q) ; return }
    if ask_is(q, 0, "connect") || ask_is(q, 0, "tls") || ask_is(q, 0, "listen") { door_net(sv, q) ; return }
    if ask_is(q, 0, "spawn") || ask_is(q, 0, "spawn_piped") { door_spawn(sv, q) ; return }
    if ask_is(q, 0, "kill") { door_kill(sv, q) ; return }
    if ask_is(q, 0, "mcp") { im_call(sv, q) ; return }
    if ask_is(q, 0, "dev") { dev_call(sv, q) ; return }
    door_no(sv, q, "Invalid", "the server does not know this operation", 22)
}

// Sends the frame that was begun in sv.t at `at`, with the descriptors in sv.l
fn door_send(mut sv: Server, w: int, at: int) {
    frame_end(sv.t, at)
    if sv.l.n == 0 { wk_send(sv, w) ; return }
    let k = fd_send_all(sv.s, tb(sv.wk, w, W_SOCK()), sv.t.d, 0, sv.t.n, sv.l)
    // The worker waits for this answer, so its socket is empty; anything else is a worker that does not play by the rules
    if k != sv.t.n || st_size(sv.st, tb(sv.wk, w, W_OB())) > 0 { wk_kill(sv, w, WHY_BROKEN()) }
}

fn door_ok(mut sv: Server) -> int {
    sv.t.n = 0
    sv.l.n = 0
    let at = frame_begin(sv.t, 65)
    put_str(sv.t, "ok")
    return at
}

fn door_no(mut sv: Server, q: Ask, name: str, text: str, no: int) {
    mut t = bytes_new(128)
    put_str(t, text)
    door_not(sv, q, name, t, no)
}
fn door_not(mut sv: Server, q: Ask, name: str, text: Bytes, no: int) {
    sv.t.n = 0
    sv.l.n = 0
    let at = frame_begin(sv.t, 65)
    put_str(sv.t, name) ; put(sv.t, 0)
    put_slice(sv.t, text.d, 0, text.n) ; put(sv.t, 0)
    put_int(sv.t, no)
    door_send(sv, q.w, at)
}

// An error of the system after a call that failed
fn door_failed(mut sv: Server, q: Ask, what: str) {
    let no = sys_errno(sv.s)
    if no == 2 { door_no(sv, q, "NotFound", "there is no file with this name", no) ; return }
    if no == 17 { door_no(sv, q, "Exists", "a file with this name exists already", no) ; return }
    if no == 20 || no == 21 { door_no(sv, q, "Kind", "a file was expected and a folder found, or the other way round", no) ; return }
    if no == 62 { door_no(sv, q, "Link", "a link was put in the way", no) ; return }
    if no == 66 { door_no(sv, q, "Exists", "the folder is not empty", no) ; return }
    door_no(sv, q, "Failed", what, no)
}

// Remembers a right that was missing while the cell ran
fn need_note(mut sv: Server, u: int, wish: Bytes) {
    mut none = bytes_new(16)
    put_str(none, "while it ran")
    need_put(sv, u, wish, none)
}

// May this run open the real place? kind: RK_READ or RK_WRITE. false: the refusal is sent
fn door_check(mut sv: Server, q: Ask, kind: int, real: Bytes) -> bool {
    mut wish = bytes_new(real.n + 16)
    put_str(wish, right_word(kind)) ; put(wish, 58)
    put_slice(wish, real.d, 0, real.n)
    mut never = place_never(sv.pl, real.d, 0, real.n, kind == 2)
    // A right without a path, which only a person can give, covers everything but the file of the rights itself
    if never > 1 && line_is(sv.tx.grants, right_word(kind)) { never = 0 }
    if never != 0 && !in_temp(sv, q.u, real) {
        mut t = bytes_new(128)
        put_right_path(sv.pl, real.d, 0, real.n, t) ; put_str(t, ": ") ; put_str(t, place_why(never))
        door_not(sv, q, "Never", t, 1)
        return false
    }
    if !door_granted(sv, q.u, wish) {
        door_denied(sv, q, wish)
        return false
    }
    return door_bounds(sv, q, wish)
}

fn door_denied(mut sv: Server, q: Ask, wish: Bytes) {
    need_note(sv, q.u, wish)
    mut t = bytes_new(256)
    put_str(t, "this needs the right ")
    put_right(sv.pl, wish.d, 0, wish.n, t)
    put_str(t, ": name it in `allow`")
    door_not(sv, q, "Denied", t, 1)
}

// Each group of `uses` in front of the question has to cover the place as well
fn door_bounds(mut sv: Server, q: Ask, wish: Bytes) -> bool {
    mut k = 0
    mut lines = bytes_new(256)
    mut e = bytes_new(64)
    while k < q.i {
        mut n = 0
        for i in irange(q.f.d[k * 2] + 1, min2(q.f.d[k * 2 + 1], q.f.d[k * 2] + 6)) { n = n * 10 + (q.b.d[i] & 15) }
        lines.n = 0
        for g in irange(k + 1, min2(k + 1 + n, q.f.n / 2)) {
            mut r = bytes_new(128)
            if door_norm(sv, q.b.d, q.f.d[g * 2], q.f.d[g * 2 + 1], true, r, e) { put_slice(lines, r.d, 0, r.n) ; put(lines, 10) }
        }
        if !lines_cover(lines, wish) {
            mut t = bytes_new(256)
            put_str(t, "the function that opens this says with `uses` that it does not need ")
            put_right(sv.pl, wish.d, 0, wish.n, t)
            door_not(sv, q, "Denied", t, 1)
            return false
        }
        k += 1 + n
    }
    return true
}

fn in_temp(mut sv: Server, u: int, real: Bytes) -> bool {
    mut t = bytes_new(128)
    run_temp(sv, u, t)
    return t.n > 1 && place_in(real.d, 0, real.n, t, "")
}

// ---- files -------------------------------------------------------------------------------------------------------------
// Finds the place a path means: field k of the question. Result: a descriptor of its folder; real: the whole path, name: the last
// part; link: a link that stands there is meant itself, not what it leads to. Negative: the refusal is sent. Nothing is opened yet, the caller uses the folder and the name with O_NOFOLLOW
fn door_place(mut sv: Server, q: Ask, k: int, kind: int, mut real: Bytes, mut name: Bytes, link: bool) -> int {
    mut t = bytes_new(256)
    mut full = bytes_new(256)
    mut e = bytes_new(128)
    ask_put(q, k, t)
    if !path_full(sv.pl, t.d, 0, t.n, full, e) { door_not(sv, q, "Invalid", e, 22) ; return 0 - 1 }
    while full.n > 1 && full.d[full.n - 1] == 47 { full.n -= 1 }
    if link {
        mut cut = full.n
        while cut > 1 && full.d[cut - 1] != 47 { cut -= 1 }
        t.n = 0
        put_slice(t, full.d, 0, max2(cut - 1, 1))
        put_real(sv.s, t, real)
        if real.n > 1 { put(real, 47) }
        put_slice(real, full.d, cut, full.n - cut)
    } else { put_real(sv.s, full, real) }
    if real.n < 2 { door_no(sv, q, "Never", "this is the root of the disk", 1) ; return 0 - 1 }
    if !door_check(sv, q, kind, real) { return 0 - 1 }
    mut z = real.n
    while real.d[z - 1] != 47 { z -= 1 }
    put_slice(name, real.d, z, real.n - z)
    mut dir = bytes_new(256)
    put_slice(dir, real.d, 0, max2(z - 1, 1))
    mut fd = fd_open_at(sv.s, 0 - 2, dir, 537919488, 0)
    // The right covers the whole path, so the folders on the way to a new file are made
    if fd < 0 && kind == 2 && !link { if sys_errno(sv.s) == 2 { fd = folders_open(sv.s, dir) } }
    if fd < 0 {
        if sys_errno(sv.s) != 2 { door_failed(sv, q, "the folder of this file cannot be opened") ; return 0 - 1 }
        t.n = 0
        put_str(t, "there is no folder `") ; put_right_path(sv.pl, dir.d, 0, dir.n, t) ; put(t, 96)
        if kind == 2 { put_str(t, "; fs.create_dir makes it") }
        door_not(sv, q, "NotFound", t, 2)
        return 0 - 1
    }
    // The system says where we are; if it uses other letters, that name counts
    mut seen = bytes_new(256)
    fd_path(sv.s, fd, seen)
    if !buf_same(seen, dir) {
        real.n = 0
        put_slice(real, seen.d, 0, seen.n)
        if real.d[real.n - 1] != 47 { put(real, 47) }
        put_slice(real, name.d, 0, name.n)
        if !door_check(sv, q, kind, real) { fd_close(sv.s, fd) ; return 0 - 1 }
    }
    return fd
}

// Opens a folder and makes what is missing of it, name by name below what is open, never through a link
fn folders_open(mut s: Sys, dir: Bytes) -> int {
    mut t = bytes_new(dir.n + 1)
    mut n = dir.n
    mut fd = 0 - 1
    while n > 0 && fd < 0 {
        while n > 1 && dir.d[n - 1] != 47 { n -= 1 }
        if n > 1 { n -= 1 }
        t.n = 0
        put_slice(t, dir.d, 0, n)
        fd = fd_open_at(s, 0 - 2, t, 537919488, 0)
        if fd < 0 && (n == 1 || sys_errno(s) != 2) { return 0 - 1 }
    }
    mut at = if n == 1 { 1 } else { n + 1 }
    while fd >= 0 && at < dir.n {
        mut z = at
        while z < dir.n && dir.d[z] != 47 { z += 1 }
        t.n = 0
        put_slice(t, dir.d, at, z - at)
        let c = c_text(s, t)
        sysi(s, C_MKDIRAT(), fd, c, 493, 0)
        let below = fd_open_at(s, fd, t, 537919488, 0)
        fd_close(s, fd)
        fd = below
        at = z + 1
    }
    return fd
}

// The name under which something was opened, checked again when it differs from what was asked for
fn door_name_ok(mut sv: Server, q: Ask, kind: int, fd: int, mut real: Bytes) -> bool {
    mut seen = bytes_new(256)
    if !fd_path(sv.s, fd, seen) { door_failed(sv, q, "the system does not say what was opened") ; return false }
    if buf_same(seen, real) { return true }
    real.n = 0
    put_slice(real, seen.d, 0, seen.n)
    return door_check(sv, q, kind, real)
}

fn door_open(mut sv: Server, q: Ask) {
    mut real = bytes_new(256)
    mut name = bytes_new(128)
    mut flags = 0
    mut kind = RK_READ()
    if ask_is(q, 1, "w") { flags = 513 ; kind = RK_WRITE() }
    if ask_is(q, 1, "a") { flags = 521 ; kind = RK_WRITE() }
    if ask_is(q, 1, "x") { flags = 2561 ; kind = RK_WRITE() }
    if ask_is(q, 1, "u") { flags = 2 ; kind = RK_WRITE() }
    if kind == 1 && !ask_is(q, 1, "r") { door_no(sv, q, "Invalid", "how a file is opened is one of r w a x u", 22) ; return }
    let dir = door_place(sv, q, 2, kind, real, name, false)
    if dir < 0 { return }
    if flags == 2 && !door_check(sv, q, RK_READ(), real) { fd_close(sv.s, dir) ; return }
    let fd = fd_open_at(sv.s, dir, name, bor(flags, 260), 420)
    fd_close(sv.s, dir)
    if fd < 0 { door_failed(sv, q, "the file cannot be opened") ; return }
    if !fd_stat(sv.s, fd) { fd_close(sv.s, fd) ; door_no(sv, q, "Failed", "the file cannot be read", 5) ; return }
    let what = sv.s.w[0]
    let names = sv.s.w[3]
    if what != 1 {
        fd_close(sv.s, fd)
        if what == 2 { door_no(sv, q, "Kind", "this is a folder: list it", 21) } else { door_no(sv, q, "Kind", "only ordinary files can be opened", 1) }
        return
    }
    if kind == 2 && tb(sv.run, q.u, U_FILES()) >= 2000 { fd_close(sv.s, fd) ; door_no(sv, q, "Limit", "one cell writes at most 2000 files", 24) ; return }
    if kind == 2 && names != 1 { fd_close(sv.s, fd) ; door_no(sv, q, "Never", "this file has a second name somewhere else, so it is not written", 1) ; return }
    if !door_name_ok(sv, q, kind, fd, real) { fd_close(sv.s, fd) ; return }
    if ask_is(q, 1, "w") { sysi(sv.s, C_FTRUNCATE(), fd, 0, 0, 0) }
    door_opened(sv, q, kind, fd, real)
    let at = door_ok(sv)
    put(sv.t, 0)
    put_right_path(sv.pl, real.d, 0, real.n, sv.t)
    if door_once(sv, q.u, kind, real) { put(sv.t, 0) ; put_str(sv.t, "once") }
    ints_push(sv.l, fd)
    door_send(sv, q.w, at)
    fd_close(sv.s, fd)
}

// Was this opened with a right for one cell? Then the worker closes it at the end of the cell: a descriptor that was given away is
// out of our reach
fn door_once(mut sv: Server, u: int, kind: int, real: Bytes) -> bool {
    mut wish = bytes_new(real.n + 16)
    put_str(wish, right_word(kind)) ; put(wish, 58)
    put_slice(wish, real.d, 0, real.n)
    return door_giver(sv, u, wish) == 3
}

// Writes down what was opened: files that are written get a second descriptor, so that we can say how large they became
fn door_opened(mut sv: Server, q: Ask, kind: int, fd: int, real: Bytes) {
    mut t = bytes_new(256)
    put_right_path(sv.pl, real.d, 0, real.n, t)
    if kind == 1 { door_was_read(sv, q.u, t) ; return }
    // A file that is opened again and again is one file
    fd_stat(sv.s, fd)
    let ino = sv.s.w[4]
    for f in irange(0, sv.fds.n) { if tb(sv.fds, f, 0) != 0 && tb(sv.fds, f, FD_RUN()) == q.u + 1 && tb(sv.fds, f, FD_KIND()) == 1 && tb(sv.fds, f, FD_INO()) == ino { return } }
    let own = sysi(sv.s, C_DUP(), fd, 0, 0, 0)
    fd_flags(sv.s, own, false)
    let f2 = door_row(sv, q.u, 1, own, t)
    tb_set(sv.fds, f2, FD_INO(), ino)
    door_counts(sv, q.u, f2, real)
}

// For the limits of the disk: where the file is and how much of it was there before
fn door_counts(mut sv: Server, u: int, f: int, real: Bytes) {
    tb_set(sv.fds, f, FD_HAD(), fd_blocks(sv.s, tb(sv.fds, f, FD_FD())))
    tb_set(sv.fds, f, FD_INNER(), b2i(in_temp(sv, u, real)))
    tb_add(sv.run, u, U_FILES(), 1)
}
fn fd_blocks(mut s: Sys, fd: int) -> int {
    if !fd_stat(s, fd) { return 0 }
    return le64(s.b, 104) * 512
}

// Adds up what a cell has written. Blocks count, not lengths: a file with holes is as small as it is
fn disk_full(mut sv: Server, u: int) -> bool {
    if tb(sv.run, u, U_FILES()) == 0 { return false }
    let e = tb(sv.run, u, U_SE()) - 1
    mut inner = 0
    mut outer = tb(sv.run, u, U_DISK())
    if e >= 0 { inner = tb(sv.se, e, S_DISK()) }
    for f in irange(0, sv.fds.n) {
        if tb(sv.fds, f, 0) != 0 && tb(sv.fds, f, FD_RUN()) == u + 1 && tb(sv.fds, f, FD_KIND()) != 2 {
            let n = max2(fd_blocks(sv.s, tb(sv.fds, f, FD_FD())) - tb(sv.fds, f, FD_HAD()), 0)
            if tb(sv.fds, f, FD_INNER()) == 1 { inner += n } else { outer += n }
        }
    }
    return inner > sv.op.disk / 4 || outer > sv.op.disk
}

// A file is closed: what it has grown by still counts, for the cell or for the private folder of the session
fn disk_note(mut sv: Server, f: int) {
    let u = tb(sv.fds, f, FD_RUN()) - 1
    if u < 0 || tb(sv.fds, f, FD_KIND()) == 2 { return }
    let n = max2(fd_blocks(sv.s, tb(sv.fds, f, FD_FD())) - tb(sv.fds, f, FD_HAD()), 0)
    let e = tb(sv.run, u, U_SE()) - 1
    if tb(sv.fds, f, FD_INNER()) == 1 && e >= 0 { tb_add(sv.se, e, S_DISK(), n) } else { tb_add(sv.run, u, U_DISK(), n) }
}

fn door_row(mut sv: Server, u: int, kind: int, fd: int, name: Bytes) -> int {
    let f = tb_row(sv.fds, 1)
    tb_set(sv.fds, f, FD_RUN(), u + 1)
    tb_set(sv.fds, f, FD_SE(), tb(sv.run, u, U_SE()))
    tb_set(sv.fds, f, FD_FD(), fd)
    tb_set(sv.fds, f, FD_KIND(), kind)
    tb_set(sv.fds, f, FD_NAME(), st_of(sv.st, name))
    return f
}

// For the next question: what this session has seen
fn door_was_read(mut sv: Server, u: int, name: Bytes) {
    let e = tb(sv.run, u, U_SE()) - 1
    if e < 0 { return }
    let h = tb(sv.se, e, S_READ())
    if st_size(sv.st, h) > 4096 { return }
    mut line = bytes_new(name.n + 1)
    put_slice(line, name.d, 0, min2(name.n, 200)) ; put(line, 10)
    mut t = bytes_new(256)
    st_get(sv.st, h, t)
    if line_find(t, line) < 0 { st_add(sv.st, h, line) }
}

fn did_line(mut sv: Server, u: int, line: Bytes) {
    let h = tb(sv.run, u, U_DID())
    if st_size(sv.st, h) > 16384 { return }
    st_add(sv.st, h, line)
    st_byte(sv.st, h, 10)
}

// Closes what is still open and completes the list of what was done. Files beside a target that was never replaced disappear
fn door_did(mut sv: Server, u: int) {
    for f in irange(0, sv.fds.n) {
        if tb(sv.fds, f, 0) != 0 && tb(sv.fds, f, FD_RUN()) == u + 1 {
            if tb(sv.fds, f, FD_KIND()) == 1 {
                mut t = bytes_new(256)
                put_str(t, "wrote ")
                st_get(sv.st, tb(sv.fds, f, FD_NAME()), t)
                if fd_stat(sv.s, tb(sv.fds, f, FD_FD())) { put_str(t, " (") ; put_int(t, sv.s.w[1]) ; put_str(t, " bytes)") }
                did_line(sv, u, t)
                fds_drop(sv, f)
            }
        }
    }
}

fn fds_drop(mut sv: Server, f: int) {
    disk_note(sv, f)
    fd_close(sv.s, tb(sv.fds, f, FD_FD()))
    if tb(sv.fds, f, FD_KIND()) == 3 { fd_close(sv.s, tb(sv.fds, f, FD_DIR())) }
    st_free(sv.st, tb(sv.fds, f, FD_NAME()))
    st_free(sv.st, tb(sv.fds, f, FD_TMP()))
    st_free(sv.st, tb(sv.fds, f, FD_TO()))
    tb_drop(sv.fds, f)
}

// The end of a run (run + 1) or of a session (se + 1): connections that were opened with a right for one cell are shut down,
// for the process of the cell and for every copy it made
fn door_forget(mut sv: Server, run: int, se: int, cell: bool) {
    for f in irange(0, sv.fds.n) {
        if tb(sv.fds, f, 0) != 0 && ((run > 0 && tb(sv.fds, f, FD_RUN()) == run) || (se > 0 && tb(sv.fds, f, FD_SE()) == se)) {
            let kind = tb(sv.fds, f, FD_KIND())
            if kind == 3 {
                mut t = bytes_new(64)
                st_get(sv.st, tb(sv.fds, f, FD_TMP()), t)
                let c = c_text(sv.s, t)
                sysi(sv.s, C_UNLINKAT(), tb(sv.fds, f, FD_DIR()), c, 0, 0)
            }
            if cell && kind == 2 && tb(sv.fds, f, FD_ONCE()) == 0 { tb_set(sv.fds, f, FD_RUN(), 0) } else {
                if kind == 2 { sysi(sv.s, C_SHUTDOWN(), tb(sv.fds, f, FD_FD()), 2, 0, 0) }
                fds_drop(sv, f)
            }
        }
    }
    help_forget(sv, run, se, cell)
}

fn door_stat(mut sv: Server, q: Ask) {
    mut real = bytes_new(256)
    mut name = bytes_new(128)
    let dir = door_place(sv, q, 1, RK_READ(), real, name, false)
    if dir < 0 { return }
    let ok = name_stat(sv.s, dir, name)
    if !ok { door_failed(sv, q, "the file cannot be looked at") ; fd_close(sv.s, dir) ; return }
    fd_close(sv.s, dir)
    let at = door_ok(sv)
    put(sv.t, 0)
    put_kind(sv.t, sv.s.w[0])
    put(sv.t, 0) ; put_int(sv.t, sv.s.w[1])
    put(sv.t, 0) ; put_int(sv.t, sv.s.w[2])
    put(sv.t, 0) ; put_int(sv.t, le64(sv.s.b, 80) * 1000000000 + le64(sv.s.b, 88))
    put(sv.t, 0) ; put_int(sv.t, le16(sv.s.b, 4) & 4095)
    put(sv.t, 0) ; put_int(sv.t, sv.s.w[4])
    put(sv.t, 0) ; put_int(sv.t, sv.s.w[3])
    door_send(sv, q.w, at)
}
fn put_kind(mut o: Bytes, k: int) {
    if k == 1 { put(o, 102) }
    if k == 2 { put(o, 100) }
    if k == 3 { put(o, 108) }
    if k == 0 { put(o, 111) }
}

fn door_list(mut sv: Server, q: Ask) {
    mut real = bytes_new(256)
    mut name = bytes_new(128)
    let dir = door_place(sv, q, 1, RK_READ(), real, name, false)
    if dir < 0 { return }
    let fd = fd_open_at(sv.s, dir, name, 1048836, 0)
    fd_close(sv.s, dir)
    if fd < 0 { door_failed(sv, q, "the folder cannot be opened") ; return }
    if !door_name_ok(sv, q, RK_READ(), fd, real) { fd_close(sv.s, fd) ; return }
    mut names = bytes_new(4096)
    let again = sysi(sv.s, C_DUP(), fd, 0, 0, 0)
    dir_names(sv.s, again, 100000, names)
    mut o = bytes_new(4096)
    mut one = bytes_new(256)
    mut wish = bytes_new(256)
    mut from = 0
    for i in irange(0, names.n) {
        if names.d[i] == 0 {
            one.n = 0
            put_slice(one, names.d, from + 1, i - from - 1)
            mut shown = true
            if one.d[0] == 46 {
                // Names with a dot in front only for whom has a right that writes them
                wish.n = 0
                put_str(wish, "fs.read:") ; put_slice(wish, real.d, 0, real.n) ; put(wish, 47) ; put_slice(wish, one.d, 0, one.n)
                shown = door_granted(sv, q.u, wish)
            }
            if shown && o.n < 3500000 {
                if name_stat(sv.s, fd, one) {
                    put(o, 0)
                    put_kind(o, sv.s.w[0])
                    put(o, 32) ; put_int(o, sv.s.w[1])
                    put(o, 32) ; put_int(o, sv.s.w[2])
                    put(o, 32) ; put_slice(o, one.d, 0, one.n)
                }
            }
            from = i + 1
        }
    }
    fd_close(sv.s, fd)
    mut t = bytes_new(256)
    put_right_path(sv.pl, real.d, 0, real.n, t)
    put(t, 47)
    door_was_read(sv, q.u, t)
    let at = door_ok(sv)
    put_slice(sv.t, o.d, 0, o.n)
    door_send(sv, q.w, at)
}

// A file whose content cannot change any more: a clone without a name
fn door_map(mut sv: Server, q: Ask) {
    mut real = bytes_new(256)
    mut name = bytes_new(128)
    let dir = door_place(sv, q, 1, RK_READ(), real, name, false)
    if dir < 0 { return }
    let fd = fd_open_at(sv.s, dir, name, 260, 0)
    fd_close(sv.s, dir)
    if fd < 0 { door_failed(sv, q, "the file cannot be opened") ; return }
    if !fd_stat(sv.s, fd) { fd_close(sv.s, fd) ; door_no(sv, q, "Failed", "the file cannot be read", 5) ; return }
    if sv.s.w[0] != 1 { fd_close(sv.s, fd) ; door_no(sv, q, "Kind", "only ordinary files can be mapped", 1) ; return }
    if !door_name_ok(sv, q, RK_READ(), fd, real) { fd_close(sv.s, fd) ; return }
    mut temp = bytes_new(128)
    if !run_temp_make(sv, q.u, temp) { fd_close(sv.s, fd) ; door_no(sv, q, "Failed", "there is no private folder", 5) ; return }
    put_str(temp, "/map-")
    mut r = bytes_new(8)
    put_random(sv.s, r, 8)
    put_hexes(temp, r.d, 0, 8)
    let c = c_text(sv.s, temp)
    let ok = sysi(sv.s, C_FCLONE(), fd, 0 - 2, c, 0) == 0
    fd_close(sv.s, fd)
    if !ok { door_no(sv, q, "Kind", "this file system cannot make a clone: read the file into memory", 45) ; return }
    let own = fd_open_at(sv.s, 0 - 2, temp, 536870916, 0)
    let c2 = c_text(sv.s, temp)
    sysi(sv.s, C_UNLINKAT(), 0 - 2, c2, 0, 0)
    if own < 0 { door_no(sv, q, "Failed", "the clone cannot be opened", 5) ; return }
    door_opened(sv, q, RK_READ(), own, real)
    let at = door_ok(sv)
    put(sv.t, 0)
    put_right_path(sv.pl, real.d, 0, real.n, sv.t)
    ints_push(sv.l, own)
    door_send(sv, q.w, at)
    fd_close(sv.s, own)
}

// A new file beside the target; `commit` gives it the name of the target, so nobody sees half of a file
fn door_replace(mut sv: Server, q: Ask) {
    mut real = bytes_new(256)
    mut name = bytes_new(128)
    let dir = door_place(sv, q, 1, RK_WRITE(), real, name, false)
    if dir < 0 { return }
    mut mode = 420
    let old = fd_open_at(sv.s, dir, name, 260, 0)
    if old >= 0 {
        let what = fd_stat(sv.s, old) && sv.s.w[0] == 1
        mode = le16(sv.s.b, 4) & 511
        if !what { fd_close(sv.s, old) ; fd_close(sv.s, dir) ; door_no(sv, q, "Kind", "only ordinary files can be written", 1) ; return }
        let good = door_name_ok(sv, q, RK_WRITE(), old, real)
        fd_close(sv.s, old)
        if !good { fd_close(sv.s, dir) ; return }
    }
    if tb(sv.run, q.u, U_FILES()) >= 2000 { fd_close(sv.s, dir) ; door_no(sv, q, "Limit", "one cell writes at most 2000 files", 24) ; return }
    mut tmp = bytes_new(32)
    put_str(tmp, ".rush-")
    mut r = bytes_new(8)
    put_random(sv.s, r, 8)
    put_hexes(tmp, r.d, 0, 8)
    let fd = fd_open_at(sv.s, dir, tmp, 2817, mode)
    if fd < 0 { door_failed(sv, q, "no file can be made in this folder") ; fd_close(sv.s, dir) ; return }
    mut t = bytes_new(256)
    put_right_path(sv.pl, real.d, 0, real.n, t)
    let own = sysi(sv.s, C_DUP(), fd, 0, 0, 0)
    fd_flags(sv.s, own, false)
    let f = door_row(sv, q.u, 3, own, t)
    tb_set(sv.fds, f, FD_DIR(), dir)
    tb_set(sv.fds, f, FD_TMP(), st_of(sv.st, tmp))
    tb_set(sv.fds, f, FD_TO(), st_of(sv.st, name))
    door_counts(sv, q.u, f, real)
    let at = door_ok(sv)
    put(sv.t, 0)
    put_int(sv.t, f + 1)
    ints_push(sv.l, fd)
    door_send(sv, q.w, at)
    fd_close(sv.s, fd)
}

fn door_commit(mut sv: Server, q: Ask, keep: bool) {
    let f = ask_int(q, 1) - 1
    mut good = f >= 0 && f < sv.fds.n
    if good { good = tb(sv.fds, f, 0) != 0 && tb(sv.fds, f, FD_KIND()) == 3 && tb(sv.fds, f, FD_RUN()) == q.u + 1 }
    if !good { door_no(sv, q, "Invalid", "there is no such unfinished file", 22) ; return }
    mut a = bytes_new(64)
    mut b = bytes_new(128)
    st_get(sv.st, tb(sv.fds, f, FD_TMP()), a)
    st_get(sv.st, tb(sv.fds, f, FD_TO()), b)
    let dir = tb(sv.fds, f, FD_DIR())
    if keep {
        if !name_change(sv.s, dir, a, dir, b) { door_failed(sv, q, "the new file cannot take the place of the old one") ; return }
        mut t = bytes_new(256)
        put_str(t, "wrote ")
        st_get(sv.st, tb(sv.fds, f, FD_NAME()), t)
        if fd_stat(sv.s, tb(sv.fds, f, FD_FD())) { put_str(t, " (") ; put_int(t, sv.s.w[1]) ; put_str(t, " bytes)") }
        did_line(sv, q.u, t)
    } else {
        let c = c_text(sv.s, a)
        sysi(sv.s, C_UNLINKAT(), dir, c, 0, 0)
    }
    fds_drop(sv, f)
    let at = door_ok(sv)
    door_send(sv, q.w, at)
}

fn door_mkdir(mut sv: Server, q: Ask) {
    mut real = bytes_new(256)
    mut name = bytes_new(128)
    let dir = door_place(sv, q, 1, RK_WRITE(), real, name, false)
    if dir < 0 { return }
    if tb(sv.run, q.u, U_FILES()) >= 2000 { fd_close(sv.s, dir) ; door_no(sv, q, "Limit", "one cell makes at most 2000 files and folders", 24) ; return }
    tb_add(sv.run, q.u, U_FILES(), 1)
    let c = c_text(sv.s, name)
    let r = sysi(sv.s, C_MKDIRAT(), dir, c, 493, 0)
    if r != 0 { door_failed(sv, q, "the folder cannot be made") ; fd_close(sv.s, dir) ; return }
    fd_close(sv.s, dir)
    door_done(sv, q, "made the folder ", real)
}

fn door_done(mut sv: Server, q: Ask, what: str, real: Bytes) {
    mut t = bytes_new(256)
    put_str(t, what)
    put_right_path(sv.pl, real.d, 0, real.n, t)
    did_line(sv, q.u, t)
    let at = door_ok(sv)
    door_send(sv, q.w, at)
}

fn door_remove(mut sv: Server, q: Ask) {
    mut real = bytes_new(256)
    mut name = bytes_new(128)
    let dir = door_place(sv, q, 1, RK_WRITE(), real, name, true)
    if dir < 0 { return }
    if !door_same_name(sv, q, dir, name, real) { fd_close(sv.s, dir) ; return }
    mut flag = 0
    if sv.s.w[0] == 2 { flag = 128 }
    let c = c_text(sv.s, name)
    let r = sysi(sv.s, C_UNLINKAT(), dir, c, flag, 0)
    if r != 0 { door_failed(sv, q, "this cannot be removed") ; fd_close(sv.s, dir) ; return }
    fd_close(sv.s, dir)
    door_done(sv, q, "removed ", real)
}

// Looks at a name that will be removed or changed: it must exist, be an ordinary file or folder, and its real letters must be
// covered as well (.GIT is .git). s.w holds what name_stat says
fn door_same_name(mut sv: Server, q: Ask, dir: int, name: Bytes, mut real: Bytes) -> bool {
    if !name_stat(sv.s, dir, name) { door_failed(sv, q, "the file cannot be looked at") ; return false }
    let kind = sv.s.w[0]
    if kind == 0 { door_no(sv, q, "Kind", "only ordinary files and folders", 1) ; return false }
    if kind != 3 {
        let fd = fd_open_at(sv.s, dir, name, 33028, 0)
        if fd < 0 { door_failed(sv, q, "the file cannot be opened") ; return false }
        let ok = door_name_ok(sv, q, RK_WRITE(), fd, real)
        fd_close(sv.s, fd)
        if !ok { return false }
    }
    sv.s.w[0] = kind
    return true
}

fn door_rename(mut sv: Server, q: Ask) {
    mut a = bytes_new(256)
    mut an = bytes_new(128)
    mut b = bytes_new(256)
    mut bn = bytes_new(128)
    let da = door_place(sv, q, 1, RK_WRITE(), a, an, true)
    if da < 0 { return }
    let db = door_place(sv, q, 2, RK_WRITE(), b, bn, true)
    if db < 0 { fd_close(sv.s, da) ; return }
    mut ok = door_same_name(sv, q, da, an, a)
    if ok && sv.s.w[0] == 2 {
        // A folder takes everything below with it, so the right has to cover everything below
        mut wish = bytes_new(256)
        put_str(wish, "fs.write:") ; put_slice(wish, a.d, 0, a.n) ; put(wish, 47)
        if !door_granted(sv, q.u, wish) { door_denied(sv, q, wish) ; ok = false }
        if ok {
            // What may not be written may not move either
            mut left = ints_new(1)
            ints_push(left, 10000)
            let fd = fd_open_at(sv.s, da, an, 537919488, 0)
            if fd >= 0 { ok = folder_plain(sv.s, sv.pl, fd, left, 0) } else { ok = false }
            if !ok { door_no(sv, q, "Never", "this folder contains source or names with a dot in front (or more than 10000 files), so it keeps its name", 1) }
        }
    }
    if ok {
        ok = name_change(sv.s, da, an, db, bn)
        if !ok { door_failed(sv, q, "the name cannot be changed") } else {
            mut t = bytes_new(256)
            put_str(t, "renamed ")
            put_right_path(sv.pl, a.d, 0, a.n, t)
            put_str(t, " to ")
            put_right_path(sv.pl, b.d, 0, b.n, t)
            did_line(sv, q.u, t)
            let at = door_ok(sv)
            door_send(sv, q.w, at)
        }
    }
    fd_close(sv.s, da)
    fd_close(sv.s, db)
}

// Are all names in an open folder and below it names that a cell may write? The descriptor is used up; left: names that may still be read
fn folder_plain(mut s: Sys, p: RightPlaces, fd: int, mut left: Ints, depth: int) -> bool {
    mut names = bytes_new(1024)
    mut one = bytes_new(256)
    mut good = depth < 40
    let again = sysi(s, C_DUP(), fd, 0, 0, 0)
    dir_names(s, again, 20000, names)
    mut from = 0
    for i in irange(0, names.n) {
        if good && names.d[i] == 0 {
            left.d[0] -= 1
            if left.d[0] < 0 || has_dot_name(names.d, from + 1, i) || place_never(p, names.d, from + 1, i, true) != 0 { good = false }
            if good && names.d[from] == 100 {
                one.n = 0
                put_slice(one, names.d, from + 1, i - from - 1)
                let inner = fd_open_at(s, fd, one, 537919488, 0)
                if inner < 0 { good = false } else { good = folder_plain(s, p, inner, left, depth + 1) }
            }
            from = i + 1
        }
    }
    fd_close(s, fd)
    return good
}

// ---- the private folder ------------------------------------------------------------------------------------------------------
fn run_temp(mut sv: Server, u: int, mut o: Bytes) {
    let e = tb(sv.run, u, U_SE()) - 1
    if e >= 0 { st_get(sv.st, tb(sv.se, e, S_TEMP()), o) } else { st_get(sv.st, tb(sv.run, u, U_TEMP()), o) }
}

fn run_temp_make(mut sv: Server, u: int, mut o: Bytes) -> bool {
    run_temp(sv, u, o)
    if o.n > 0 { return true }
    mut t = bytes_new(128)
    mut name = bytes_new(8)
    put_str(name, "TMPDIR")
    if !env_get(sv.s, name, t) { put_str(t, "/private/tmp") }
    while t.n > 1 && t.d[t.n - 1] == 47 { t.n -= 1 }
    mut dir = bytes_new(128)
    put_real(sv.s, t, dir)
    put_str(dir, "/rush-cell-XXXXXXXX")
    put(dir, 0)
    if sys(sv.s, C_MKDTEMP(), host_addr(dir.d), 0, 0, 0) == 0 { return false }
    dir.n -= 1
    put_slice(o, dir.d, 0, dir.n)
    let h = st_of(sv.st, dir)
    let e = tb(sv.run, u, U_SE()) - 1
    mut to = tb(sv.run, u, U_ONCE())
    if e >= 0 { tb_set(sv.se, e, S_TEMP(), h) ; to = tb(sv.se, e, S_GRANT()) } else { tb_set(sv.run, u, U_TEMP(), h) }
    t.n = 0
    put_str(t, "fs.read:") ; put_slice(t, dir.d, 0, dir.n) ; put(t, 47) ; put(t, 10)
    put_str(t, "fs.write:") ; put_slice(t, dir.d, 0, dir.n) ; put(t, 47) ; put(t, 10)
    st_add(sv.st, to, t)
    return true
}

fn door_temp(mut sv: Server, q: Ask) {
    mut t = bytes_new(128)
    if !run_temp_make(sv, q.u, t) { door_no(sv, q, "Failed", "the private folder cannot be made", 5) ; return }
    let at = door_ok(sv)
    put(sv.t, 0)
    put_slice(sv.t, t.d, 0, t.n)
    door_send(sv, q.w, at)
}

// Bytes on the disk of a folder of ours, not more exactly than `most`
fn folder_blocks(mut s: Sys, path: Bytes, most: int, depth: int) -> int {
    let fd = fd_open_at(s, 0 - 2, path, 537919488, 0)
    if fd < 0 || depth > 60 { fd_close(s, fd) ; return 0 }
    mut names = bytes_new(1024)
    mut one = bytes_new(256)
    mut sum = 0
    let again = sysi(s, C_DUP(), fd, 0, 0, 0)
    dir_names(s, again, 100000, names)
    mut from = 0
    for i in irange(0, names.n) {
        if names.d[i] == 0 {
            one.n = 0
            if names.d[from] == 100 {
                put_slice(one, path.d, 0, path.n) ; put(one, 47)
                put_slice(one, names.d, from + 1, i - from - 1)
                if sum < most { sum += folder_blocks(s, one, most - sum, depth + 1) }
            } else {
                put_slice(one, names.d, from + 1, i - from - 1)
                if name_stat(s, fd, one) { sum += le64(s.b, 104) * 512 }
            }
            from = i + 1
        }
    }
    fd_close(s, fd)
    return sum
}

// Removes a folder of ours with everything in it; links are removed, never followed
fn folder_remove(mut s: Sys, path: Bytes, depth: int) {
    if depth > 60 || path.n < 8 { return }
    let fd = fd_open_at(s, 0 - 2, path, 537919488, 0)
    if fd < 0 { return }
    mut names = bytes_new(1024)
    dir_names(s, fd, 1000000, names)
    mut one = bytes_new(256)
    mut from = 0
    for i in irange(0, names.n) {
        if names.d[i] == 0 {
            one.n = 0
            put_slice(one, path.d, 0, path.n) ; put(one, 47)
            put_slice(one, names.d, from + 1, i - from - 1)
            if names.d[from] == 100 { folder_remove(s, one, depth + 1) } else {
                let c = c_text(s, one)
                sysi(s, C_UNLINKAT(), 0 - 2, c, 0, 0)
            }
            from = i + 1
        }
    }
    let c2 = c_text(s, path)
    sysi(s, C_UNLINKAT(), 0 - 2, c2, 128, 0)
}

fn door_env(mut sv: Server, q: Ask) {
    mut t = bytes_new(128)
    mut wish = bytes_new(128)
    mut e = bytes_new(128)
    put_str(t, "env:")
    ask_put(q, 1, t)
    if !door_wish(sv, t.d, 0, t.n, wish, e) { door_not(sv, q, "Invalid", e, 22) ; return }
    if !door_granted(sv, q.u, wish) { door_denied(sv, q, wish) ; return }
    if !door_bounds(sv, q, wish) { return }
    mut name = bytes_new(64)
    ask_put(q, 1, name)
    mut value = bytes_new(256)
    if !env_get(sv.s, name, value) { door_no(sv, q, "NotFound", "there is no variable with this name", 2) ; return }
    door_was_read(sv, q.u, wish)
    let at = door_ok(sv)
    put(sv.t, 0)
    put_slice(sv.t, value.d, 0, value.n)
    door_send(sv, q.w, at)
}
