// The sources of the project as the server knows them: read when something changed, sent to the workers, written only by `edit`.
// The server does not understand them.

// on: there is a project. stamp grows with every change that was seen; sum: XOR of the digests of all files, the revision is made of it
struct Project { on: int, st: Store, f: Rows, h: Rows, r: Rows, stamp: int, sum: int, mark: int, rev: Bytes, list: Bytes, over: int, read: int, dotr: bool }

fn P_PATH() -> int { return 1 }     // text: from the project folder
fn P_TEXT() -> int { return 2 }
fn P_TIME() -> int { return 3 }
fn P_SIZE() -> int { return 4 }
fn P_INODE() -> int { return 5 }
fn P_STAMP() -> int { return 6 }    // stamp of the last change
fn P_MARK() -> int { return 7 }     // the scan that saw it last
fn P_SUM() -> int { return 8 }

// h: old contents: 0 state, 1 file, 2 text (0 = there was no file), 3 the stamp at which this content ended
// r: revisions: 0 state, 1 text, 2 stamp; an edit also has 3 stamp before, 4 its own stamp
fn project_new() -> Project {
    return Project { on: 0, st: store_new(65536), f: tb_new(9), h: tb_new(4), r: tb_new(5), stamp: 1, sum: 0, mark: 0, rev: bytes_new(32), list: bytes_new(4096), over: 0, read: 0 - 1, dotr: false }
}

fn name_eq(b: Bytes, s: str) -> bool { return b.n == len(s) && run_is(b.d, 0, b.n, s) }

fn buf_same(a: Bytes, b: Bytes) -> bool {
    if a.n != b.n { return false }
    return same_run(a.d, 0, b.d, 0, a.n)
}

// Finds the project: the nearest folder upwards with a rush.toml, otherwise the folder we were started in.
// The home folder, the folders above it and the root of the disk are never a project
fn pj_find(mut sv: Server, start: Bytes) {
    sv.pl.root.n = 0
    sv.pj.on = 0
    mut dir = bytes_new(256)
    mut t = bytes_new(256)
    if start.n > 0 { put_slice(t, start.d, 0, start.n) } else {
        if sys(sv.s, C_GETCWD(), host_addr(sv.s.b), 4096, 0, 0) != 0 { put_c(sv.s, t, host_addr(sv.s.b), 1024) }
    }
    while t.n > 1 && t.d[t.n - 1] == 47 { t.n -= 1 }
    if t.n == 0 { return }
    if t.d[0] != 47 { return }
    put_real(sv.s, t, dir)
    mut n = dir.n
    while n > 1 {
        t.n = 0
        put_slice(t, dir.d, 0, n)
        if !pj_allowed(sv, t) { break }
        put_str(t, "/rush.toml")
        let fd = fd_open_at(sv.s, 0 - 2, t, 536870912 + 4, 0)
        if fd >= 0 {
            fd_close(sv.s, fd)
            put_slice(sv.pl.root, dir.d, 0, n)
            sv.pj.on = 1
            return
        }
        n -= 1
        while n > 0 && dir.d[n] != 47 { n -= 1 }
    }
    if pj_allowed(sv, dir) {
        put_slice(sv.pl.root, dir.d, 0, dir.n)
        sv.pj.on = 1
    }
}

fn pj_allowed(sv: Server, dir: Bytes) -> bool {
    if dir.n < 2 { return false }
    mut t = bytes_new(dir.n + 1)
    put_slice(t, dir.d, 0, dir.n)
    put(t, 47)
    return !path_below(t, sv.pl.home.d, 0, sv.pl.home.n)
}

// Folders that hold what programs make, not what people write
fn dir_skipped(d: u8_buf, at: int, n: int) -> bool {
    if d[at] == 46 { return true }
    if n == 5 { return run_is(d, at, at + n, "build") }
    if n == 6 { return run_is(d, at, at + n, "target") }
    if n == 12 { return run_is(d, at, at + n, "node_modules") }
    return false
}

// Looks at the files again. One look serves all calls that had arrived before it, never a later one: a result must not belong to a
// text that the caller has already replaced
fn pj_scan(mut sv: Server, force: bool) {
    if sv.pj.on == 0 { return }
    if !force && sv.pj.read == sv.net.reads { return }
    sv.pj.read = sv.net.reads
    sv.pj.mark += 1
    mut changes = 0
    // Files that end with .r belong to the project when its main file is main.r, as in job.r
    sv.pj.dotr = pj_root_has(sv, "/main.r") && !pj_root_has(sv, "/main.rush")
    // Folders that are still to be read: paths with a zero byte behind each
    mut todo = bytes_new(1024)
    mut names = bytes_new(4096)
    mut path = bytes_new(256)
    mut seen = 0
    put(todo, 0)
    mut at = 0
    while at < todo.n && seen < 20000 {
        mut z = at
        while todo.d[z] != 0 { z += 1 }
        path.n = 0
        put_slice(path, sv.pl.root.d, 0, sv.pl.root.n)
        if z > at { put(path, 47) ; put_slice(path, todo.d, at, z - at) }
        let fd = fd_open_at(sv.s, 0 - 2, path, 537919488, 0)
        names.n = 0
        if fd >= 0 { dir_names(sv.s, fd, 20000, names) }
        mut from = 0
        for i in irange(0, names.n) {
            if names.d[i] == 0 {
                let kind = names.d[from]
                let size = i - from - 1
                path.n = 0
                if z > at { put_slice(path, todo.d, at, z - at) ; put(path, 47) }
                put_slice(path, names.d, from + 1, size)
                if kind == 100 && !dir_skipped(names.d, from + 1, size) && path.n < 800 { put_slice(todo, path.d, 0, path.n) ; put(todo, 0) }
                let end = if kind == 102 && names.d[from + 1] != 46 { source_end(names.d, from + 1, i) } else { 0 }
                if end == 5 || (end == 2 && sv.pj.dotr) {
                    seen += 1
                    if pj_file(sv, path) { changes += 1 }
                }
                from = i + 1
            }
        }
        at = z + 1
    }
    for f in irange(0, sv.pj.f.n) {
        if tb(sv.pj.f, f, 0) == 1 && tb(sv.pj.f, f, P_MARK()) != sv.pj.mark {
            changes += 1
            pj_gone(sv, f)
        }
    }
    if changes > 0 || sv.pj.rev.n == 0 { pj_revision(sv) }
}

fn pj_root_has(mut sv: Server, name: str) -> bool {
    mut full = bytes_new(sv.pl.root.n + 16)
    put_slice(full, sv.pl.root.d, 0, sv.pl.root.n)
    put_str(full, name)
    if !name_stat(sv.s, 0 - 2, full) { return false }
    return sv.s.w[0] == 1
}

fn pj_row(sv: Server, path: Bytes) -> int {
    for f in irange(0, sv.pj.f.n) {
        if tb(sv.pj.f, f, 0) != 0 {
            if st_is(sv.pj.st, tb(sv.pj.f, f, P_PATH()), path) { return f }
        }
    }
    return 0 - 1
}

// One file of the project; true when it changed
fn pj_file(mut sv: Server, path: Bytes) -> bool {
    let f = pj_row(sv, path)
    mut full = bytes_new(path.n + sv.pl.root.n + 1)
    put_slice(full, sv.pl.root.d, 0, sv.pl.root.n)
    put(full, 47)
    put_slice(full, path.d, 0, path.n)
    if f >= 0 {
        if name_stat(sv.s, 0 - 2, full) {
            if tb(sv.pj.f, f, 0) == 1 && sv.s.w[2] == tb(sv.pj.f, f, P_TIME()) && sv.s.w[1] == tb(sv.pj.f, f, P_SIZE()) && sv.s.w[4] == tb(sv.pj.f, f, P_INODE()) {
                tb_set(sv.pj.f, f, P_MARK(), sv.pj.mark)
                return false
            }
        }
    }
    let fd = fd_open_at(sv.s, 0 - 2, full, 536870916, 0)
    if fd < 0 { return false }
    if !fd_stat(sv.s, fd) { fd_close(sv.s, fd) ; return false }
    let kind = sv.s.w[0]
    let size = sv.s.w[1]
    let time = sv.s.w[2]
    let inode = sv.s.w[4]
    mut text = bytes_new(size + 16)
    mut ok = false
    if kind == 1 && size <= 16777216 { ok = fd_all(sv.s, fd, 16777216, text) }
    fd_close(sv.s, fd)
    if !ok { return false }
    return pj_put(sv, path, text, time, size, inode)
}

// Records the content of a file; true when it is another one than before
fn pj_put(mut sv: Server, path: Bytes, text: Bytes, time: int, size: int, inode: int) -> bool {
    mut f = pj_row(sv, path)
    if f < 0 {
        f = tb_row(sv.pj.f, 2)
        tb_set(sv.pj.f, f, P_PATH(), st_of(sv.pj.st, path))
    }
    tb_set(sv.pj.f, f, P_MARK(), sv.pj.mark)
    tb_set(sv.pj.f, f, P_TIME(), time)
    tb_set(sv.pj.f, f, P_SIZE(), size)
    tb_set(sv.pj.f, f, P_INODE(), inode)
    if tb(sv.pj.f, f, 0) == 1 {
        if st_is(sv.pj.st, tb(sv.pj.f, f, P_TEXT()), text) { return false }
    }
    pj_step(sv)
    pj_old(sv, f)
    tb_set(sv.pj.f, f, 0, 1)
    tb_set(sv.pj.f, f, P_TEXT(), st_of(sv.pj.st, text))
    tb_set(sv.pj.f, f, P_STAMP(), sv.pj.stamp)
    // The digest of path and content
    sv.pj.list.n = 0
    put_slice(sv.pj.list, path.d, 0, path.n)
    put(sv.pj.list, 0)
    put_slice(sv.pj.list, text.d, 0, text.n)
    mut dig = bytes_new(32)
    sha256(sv.s, sv.pj.list.d, 0, sv.pj.list.n, dig)
    let sum = le64(dig.d, 0) ^ (le64(dig.d, 8) << 1)
    sv.pj.sum = sv.pj.sum ^ sum
    tb_set(sv.pj.f, f, P_SUM(), sum)
    return true
}

// All changes of one scan or one edit share a stamp; pj_revision ends it
fn pj_step(mut sv: Server) {
    if sv.pj.over == 0 { sv.pj.stamp += 1 ; sv.pj.over = 1 }
}

// Keeps the content that a file is about to lose
fn pj_old(mut sv: Server, f: int) {
    let h = tb_row(sv.pj.h, 1)
    tb_set(sv.pj.h, h, 1, f)
    if tb(sv.pj.f, f, 0) == 1 {
        tb_set(sv.pj.h, h, 2, tb(sv.pj.f, f, P_TEXT()))
        sv.pj.sum = sv.pj.sum ^ tb(sv.pj.f, f, P_SUM())
    }
    tb_set(sv.pj.h, h, 3, sv.pj.stamp)
    tb_set(sv.pj.f, f, P_TEXT(), 0)
}

fn pj_gone(mut sv: Server, f: int) {
    pj_step(sv)
    pj_old(sv, f)
    tb_set(sv.pj.f, f, 0, 2)
    tb_set(sv.pj.f, f, P_STAMP(), sv.pj.stamp)
}

// Gives the present state its name and forgets what is older than 200 revisions
fn pj_revision(mut sv: Server) {
    sv.pj.over = 0
    sv.pj.rev.n = 0
    put(sv.pj.rev, 114)
    put_hex(sv.pj.rev, sv.pj.sum & 281474976710655, 12)
    let r = tb_row(sv.pj.r, 1)
    tb_set(sv.pj.r, r, 1, st_of(sv.pj.st, sv.pj.rev))
    tb_set(sv.pj.r, r, 2, sv.pj.stamp)
    if sv.pj.r.live > 200 {
        mut old = r
        for k in irange(0, sv.pj.r.n) {
            if tb(sv.pj.r, k, 0) != 0 && tb(sv.pj.r, k, 2) < tb(sv.pj.r, old, 2) { old = k }
        }
        let gone = tb(sv.pj.r, old, 2)
        st_free(sv.pj.st, tb(sv.pj.r, old, 1))
        tb_drop(sv.pj.r, old)
        for k in irange(0, sv.pj.h.n) {
            if tb(sv.pj.h, k, 0) != 0 && tb(sv.pj.h, k, 3) <= gone { st_free(sv.pj.st, tb(sv.pj.h, k, 2)) ; tb_drop(sv.pj.h, k) }
        }
    }
    sv.x.n = 0
    put_str(sv.x, "rush://project")
    rpc_changed(sv)
}

// The newest revision with this name, -1 when it is not known any more
fn pj_rev_find(sv: Server, name: Bytes) -> int {
    mut best = 0 - 1
    for r in irange(0, sv.pj.r.n) {
        if tb(sv.pj.r, r, 0) != 0 {
            if st_is(sv.pj.st, tb(sv.pj.r, r, 1), name) {
                if best < 0 { best = r } else { if tb(sv.pj.r, r, 2) > tb(sv.pj.r, best, 2) { best = r } }
            }
        }
    }
    return best
}

// The content of a file when the stamp was s: -1 = no file, otherwise the text
fn pj_text_at(sv: Server, f: int, s: int) -> int {
    mut best = 0 - 1
    for h in irange(0, sv.pj.h.n) {
        if tb(sv.pj.h, h, 0) != 0 && tb(sv.pj.h, h, 1) == f && tb(sv.pj.h, h, 3) > s {
            if best < 0 { best = h } else { if tb(sv.pj.h, h, 3) < tb(sv.pj.h, best, 3) { best = h } }
        }
    }
    if best >= 0 {
        if tb(sv.pj.h, best, 2) == 0 { return 0 - 1 }
        return tb(sv.pj.h, best, 2)
    }
    if tb(sv.pj.f, f, 0) != 1 { return 0 - 1 }
    return tb(sv.pj.f, f, P_TEXT())
}

// ---- writing ------------------------------------------------------------------------------------------
// Is this the path of a source file that `edit` may write? Relative, no dots in front of names, ends with .rush or .r
fn pj_path_ok(p: Bytes) -> bool {
    if p.n < 3 || p.n > 800 || p.d[0] == 47 { return false }
    let end = source_end(p.d, 0, p.n)
    if end == 0 { return false }
    if p.d[p.n - end - 1] == 47 { return false }
    if has_dot_name(p.d, 0, p.n) { return false }
    for i in irange(0, p.n) {
        if p.d[i] < 32 || p.d[i] == 127 || p.d[i] == 92 { return false }
        if p.d[i] == 47 && p.d[i - 1] == 47 { return false }
    }
    return true
}

// Opens the folder of a file of the project, makes missing folders; the name of the file goes to `name`. -1: not possible
fn pj_folder(mut sv: Server, path: Bytes, make: bool, mut name: Bytes) -> int {
    mut dir = fd_open_at(sv.s, 0 - 2, sv.pl.root, 537919488, 0)
    mut from = 0
    for i in irange(0, path.n) {
        if path.d[i] == 47 && dir >= 0 {
            name.n = 0
            put_slice(name, path.d, from, i - from)
            mut next = fd_open_at(sv.s, dir, name, 1048832, 0)
            if next < 0 && make {
                let c = c_text(sv.s, name)
                sysi(sv.s, C_MKDIRAT(), dir, c, 493, 0)
                next = fd_open_at(sv.s, dir, name, 1048832, 0)
            }
            fd_close(sv.s, dir)
            dir = next
            from = i + 1
        }
    }
    name.n = 0
    put_slice(name, path.d, from, path.n - from)
    return dir
}

// Writes a file as a whole: a new one beside it, then a change of the name, so nobody ever sees half of it
fn pj_write(mut sv: Server, path: Bytes, text: Bytes) -> bool {
    mut name = bytes_new(128)
    let dir = pj_folder(sv, path, true, name)
    if dir < 0 { return false }
    mut mode = 420
    let old = fd_open_at(sv.s, dir, name, 260, 0)
    if old >= 0 {
        if fd_stat(sv.s, old) { mode = le16(sv.s.b, 4) & 511 }
        fd_close(sv.s, old)
    }
    mut tmp = bytes_new(160)
    put_str(tmp, ".rush-")
    mut r = bytes_new(8)
    put_random(sv.s, r, 8)
    put_hexes(tmp, r.d, 0, 8)
    let fd = fd_open_at(sv.s, dir, tmp, 2817, mode)
    if fd < 0 { fd_close(sv.s, dir) ; return false }
    mut ok = fd_write_all(sv.s, fd, text.d, 0, text.n)
    if ok { sysi(sv.s, C_FCHMOD(), fd, mode, 0, 0) }
    fd_close(sv.s, fd)
    if ok { ok = name_change(sv.s, dir, tmp, dir, name) }
    if !ok { let c = c_text(sv.s, tmp) ; sysi(sv.s, C_UNLINKAT(), dir, c, 0, 0) }
    fd_close(sv.s, dir)
    return ok
}

fn name_change(mut s: Sys, dir: int, a: Bytes, dir2: int, b: Bytes) -> bool {
    mut two = bytes_new(a.n + b.n + 2)
    put_slice(two, a.d, 0, a.n) ; put(two, 0)
    put_slice(two, b.d, 0, b.n) ; put(two, 0)
    return sysi(s, C_RENAMEAT(), dir, host_addr(two.d), dir2, host_addr(two.d) + a.n + 1) == 0
}

fn pj_remove(mut sv: Server, path: Bytes) -> bool {
    mut name = bytes_new(128)
    let dir = pj_folder(sv, path, false, name)
    if dir < 0 { return false }
    let c = c_text(sv.s, name)
    let r = sysi(sv.s, C_UNLINKAT(), dir, c, 0, 0)
    fd_close(sv.s, dir)
    return r == 0
}
