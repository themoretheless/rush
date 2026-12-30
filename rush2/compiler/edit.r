// The tool `edit`: a worker makes the new texts, the server writes them. Failures trigger rollback. Report any paths that could not be restored. Every edit is a revision, and
// can be taken back as long as nobody changed its files again.

fn tool_edit(mut sv: Server, era: int, p: int, args: int) {
    mut e = bytes_new(256)
    let id = sv.net.id
    if sv.pj.on == 0 { put_str(e, "There is no project here: start the server in the folder of the project (or with --root). Code that need not be saved goes to `run`.") ; tool_error(sv, era, id, e) ; return }
    if sv.op.role == 1 { put_str(e, "This server was started with --role read: it changes nothing.") ; tool_error(sv, era, id, e) ; return }
    let edits = js_get(sv.q, args, "edits")
    if js_get(sv.q, args, "fix") < 0 && js_count(sv.q, edits) <= 0 { put_str(e, "`edits` is empty.") ; tool_error(sv, era, id, e) ; return }
    // undo is work of the server alone
    let first = edits + 2
    if js_count(sv.q, edits) == 1 && js_is(sv.q, js_get(sv.q, first, "op"), "undo") { edit_undo(sv, era, js_get(sv.q, first, "target"), js_true(sv.q, js_get(sv.q, args, "dry"))) ; return }
    mut based = 0
    let rev = js_get(sv.q, args, "rev")
    if js_size(sv.q, rev) > 0 {
        mut name = bytes_new(32)
        js_text(sv.q, rev, name)
        let r = pj_rev_find(sv, name)
        if r < 0 { put_str(e, "Revision `") ; put_slice(e, name.d, 0, min2(name.n, 40)) ; put_str(e, "` is not known any more. Read the definitions again (`search`, detail body) and send the edits without `rev`.") ; tool_error(sv, era, id, e) ; return }
        based = tb(sv.pj.r, r, 2)
    }
    let r = rq_new(sv, era, T_EDIT(), p)
    let u = run_new(sv, r, T_EDIT())
    tb_set(sv.rq, r, R_WAIT(), sv.now + 100000000000)
    tb_set(sv.run, u, U_BASED(), based)
    tb_set(sv.run, u, U_DRY(), b2i(js_true(sv.q, js_get(sv.q, args, "dry"))))
    run_message(sv, u, T_EDIT(), args)
    // `keep` needs the cells of the session that was used last
    mut keeps = false
    mut k = edits + 2
    while js_kind(sv.q, edits) == 6 && k < js_next(sv.q, edits) { if js_is(sv.q, js_get(sv.q, k, "op"), "keep") { keeps = true } ; k = js_next(sv.q, k) }
    if keeps { edit_cells(sv, u) }
}

// Adds the cells to the request: its two closing braces are opened again
fn edit_cells(mut sv: Server, u: int) {
    mut best = 0 - 1
    for s in irange(0, sv.se.n) {
        if tb(sv.se, s, 0) != 0 && st_size(sv.st, tb(sv.se, s, S_LOG())) > 0 {
            if best < 0 { best = s } else { if tb(sv.se, s, S_USED()) > tb(sv.se, best, S_USED()) { best = s } }
        }
    }
    // dev.bench and dev.why speak about the session of the cell that asks
    if tb(sv.run, u, U_TOOL()) == T_MEASURE() && tb(sv.run, u, U_SE()) > 0 { best = tb(sv.run, u, U_SE()) - 1 }
    let tried = tb(sv.run, u, U_TOOL()) == T_PROVE() && sv.op.tried > 0
    if best < 0 && !tried { return }
    mut log = bytes_new(1024)
    mut o = bytes_new(1024)
    if best >= 0 { st_get(sv.st, tb(sv.se, best, S_LOG()), log) }
    if tried { st_get(sv.st, sv.op.tried, log) ; put(log, 0) }
    st_get(sv.st, tb(sv.run, u, U_MSG()), o)
    // The request ends with args and, under a role, one more field
    mut msg = json_new()
    if !json_load(msg, o.d, 0, o.n) { return }
    mut t = bytes_new(o.n + log.n + 64)
    j_obj(t)
    j_key(t, "op") ; js_write(msg, js_get(msg, 0, "op"), t)
    if js_get(msg, 0, "role") >= 0 { j_key(t, "role") ; js_write(msg, js_get(msg, 0, "role"), t) }
    j_key(t, "args")
    j_obj(t)
    let args = js_get(msg, 0, "args")
    mut i = args + 2
    while i < js_next(msg, args) { js_write(msg, i, t) ; put(t, 58) ; js_write(msg, i + 2, t) ; i = js_next(msg, i + 2) }
    j_key(t, "cells")
    j_arr(t)
    mut from = 0
    for c in irange(0, log.n) { if log.d[c] == 0 { j_bytes(t, log.d, from, c - from) ; from = c + 1 } }
    j_shut(t)
    j_end(t)
    j_end(t)
    st_clear(sv.st, tb(sv.run, u, U_MSG()))
    st_add(sv.st, tb(sv.run, u, U_MSG()), t)
}

// The older texts of files that changed since the revision an edit is based on
fn edit_older(mut sv: Server, u: int, w: int) {
    let based = tb(sv.run, u, U_BASED())
    if based == 0 { return }
    sv.t.n = 0
    for f in irange(0, sv.pj.f.n) {
        if tb(sv.pj.f, f, 0) == 1 && tb(sv.pj.f, f, P_STAMP()) > based {
            let old = pj_text_at(sv, f, based)
            if old > 0 {
                let at = frame_begin(sv.t, 79)
                st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), sv.t)
                put(sv.t, 0)
                st_get(sv.pj.st, old, sv.t)
                frame_end(sv.t, at)
            }
        }
    }
    if sv.t.n > 0 { wk_send(sv, w) }
}

// The worker has made the texts: value r of sv.w. Paths and sizes are tested here, whatever it says
// tests: what came after it when tests were run: numbers and a text, nothing else is taken from there
fn edit_done(mut sv: Server, u: int, r0: int) {
    mut r = r0
    mut tests = bytes_new(64)
    if tb(sv.run, u, U_SAID()) > 0 {
        let good = js_kind(sv.w, js_get(sv.w, r, "passed")) == 3
        if r >= 0 && good {
            j_obj(tests)
            j_kint(tests, "passed", max2(js_int(sv.w, js_get(sv.w, r, "passed"), 0), 0)) ; j_kint(tests, "failed", max2(js_int(sv.w, js_get(sv.w, r, "failed"), 0), 0))
            if js_kind(sv.w, js_get(sv.w, r, "fails")) == 6 { j_key(tests, "fails") ; copy_cut(sv.w, js_get(sv.w, r, "fails"), 500, 10, tests) }
            j_end(tests)
        }
        run_said(sv, u)
        mut t = bytes_new(4096)
        js_write(sv.a, 0, t)
        json_load(sv.w, t.d, 0, t.n)
        r = 0
    }
    mut note = bytes_new(256)
    js_text(sv.w, js_get(sv.w, r, "note"), note)
    note.n = min2(note.n, 1000)
    if tb(sv.run, u, U_SAID()) > 0 && tests.n == 0 { put_str(note, "The tests did not come to their end; the edit itself is good. Run `test` to see why.") }
    let err = js_get(sv.w, r, "error")
    if js_kind(sv.w, err) == 5 { sv.y.n = 0 ; js_text(sv.w, err, sv.y) ; sv.y.n = min2(sv.y.n, 2000) ; run_error(sv, u) ; return }
    let list = js_get(sv.w, r, "files")
    mut status = 0
    if js_is(sv.w, js_get(sv.w, r, "status"), "conflict") { status = 2 }
    if js_is(sv.w, js_get(sv.w, r, "status"), "refused") { status = 1 }
    if js_kind(sv.w, list) != 6 && status == 0 { status = 1 }
    // Somebody else may have written while the worker was thinking
    let stamp = sv.pj.stamp
    pj_scan(sv, true)
    mut paths = bytes_new(128)
    mut starts = ints_new(16)
    mut k = list + 2
    while status == 0 && k < js_next(sv.w, list) {
        mut path = bytes_new(64)
        js_text(sv.w, js_get(sv.w, k, "path"), path)
        if !pj_path_ok(path) || starts.n >= 200 { status = 1 ; note.n = 0 ; put_str(note, "The worker named a file that is no source file of the project; nothing was written.") ; break }
        let f = pj_row(sv, path)
        if f >= 0 { if tb(sv.pj.f, f, P_STAMP()) > stamp { status = 2 ; note.n = 0 ; put_plain(note, path.d, 0, path.n) ; put_str(note, " was changed on the disk at the same moment. Send the edit again.") } }
        ints_push(starts, k)
        put_slice(paths, path.d, 0, path.n) ; put(paths, 10)
        k = js_next(sv.w, k)
    }
    mut files = bytes_new(256)
    mut diff = bytes_new(1024)
    let dry = tb(sv.run, u, U_DRY()) == 1
    j_arr(files)
    if status == 0 { if !edit_write(sv, starts, dry, files, diff, note) { status = 1 } }
    j_shut(files)
    sv.t.n = 0
    j_obj(sv.t)
    j_key(sv.t, "status")
    if status == 2 { j_str(sv.t, "conflict") }
    if status == 1 { j_str(sv.t, "refused") }
    if status == 0 { if dry { j_str(sv.t, "dry") } else { j_str(sv.t, "applied") } }
    j_kall(sv.t, "rev", sv.pj.rev)
    j_key(sv.t, "files")
    if status == 0 { put_slice(sv.t, files.d, 0, files.n) } else { j_arr(sv.t) ; j_shut(sv.t) }
    if js_kind(sv.w, js_get(sv.w, r, "diags")) == 6 { take(sv, r, "diags", 500, 10) } else { j_key(sv.t, "diags") ; j_arr(sv.t) ; j_shut(sv.t) }
    take(sv, r, "contracts", 600, 20)
    take(sv, r, "costs", 300, 20)
    if tests.n > 0 && status == 0 { j_key(sv.t, "tests") ; put_slice(sv.t, tests.d, 0, tests.n) }
    if status == 1 { answer_choice(sv, u, r) }
    if diff.n > 0 && status == 0 && (dry || diff.n <= 1500) { j_kall(sv.t, "diff", diff) }
    if note.n > 0 { j_kall(sv.t, "note", note) }
    j_end(sv.t)
    answer_give(sv, u)
}

// Writes the files whose values begin at `starts` in sv.w; when one cannot be written those before it are put back
fn edit_write(mut sv: Server, starts: Ints, dry: bool, mut files: Bytes, mut diff: Bytes, mut note: Bytes) -> bool {
    let before = sv.pj.stamp
    mut path = bytes_new(64)
    mut old = bytes_new(4096)
    mut text = bytes_new(4096)
    mut paths = ints_new(8)
    mut texts = ints_new(8)
    for i in irange(0, starts.n) {
        path.n = 0
        old.n = 0
        text.n = 0
        js_text(sv.w, js_get(sv.w, starts.d[i], "path"), path)
        js_text(sv.w, js_get(sv.w, starts.d[i], "text"), text)
        let gone = js_true(sv.w, js_get(sv.w, starts.d[i], "gone"))
        let f = pj_row(sv, path)
        mut there = false
        if f >= 0 { there = tb(sv.pj.f, f, 0) == 1 ; if there { st_get(sv.pj.st, tb(sv.pj.f, f, P_TEXT()), old) } }
        diff_text(path, old, text, files, diff)
        if dry { continue }
        if gone && !there { continue }
        ints_push(paths, st_of(sv.pj.st, path))
        if gone { ints_push(texts, 0) } else { ints_push(texts, st_of(sv.pj.st, text)) }
    }
    if !edit_apply(sv, paths, texts, note) { return false }
    if dry || sv.pj.over == 0 { return true }
    let own = sv.pj.stamp
    pj_revision(sv)
    // For undo: what was before
    for k in irange(0, sv.pj.r.n) { if tb(sv.pj.r, k, 0) != 0 && tb(sv.pj.r, k, 2) == own { tb_set(sv.pj.r, k, 3, before) ; tb_set(sv.pj.r, k, 4, own) } }
    return true
}

// Remembers a file that we have written, with the facts by which the next look recognises it
fn pj_wrote(mut sv: Server, path: Bytes, text: Bytes) {
    mut full = bytes_new(path.n + sv.pl.root.n + 1)
    put_slice(full, sv.pl.root.d, 0, sv.pl.root.n) ; put(full, 47) ; put_slice(full, path.d, 0, path.n)
    if name_stat(sv.s, 0 - 2, full) { let size = sv.s.w[1] ; let time = sv.s.w[2] ; let inode = sv.s.w[4] ; pj_put(sv, path, text, time, size, inode) }
}

// Keep the project snapshot unchanged until the entire batch has reached disk.
// This preserves the original revision and its undo history on a successful rollback.
// Paths and replacement texts are owned by this call. A zero text means deletion.
fn edit_apply(mut sv: Server, paths: Ints, texts: Ints, mut note: Bytes) -> bool {
    mut path = bytes_new(64)
    mut text = bytes_new(4096)
    mut done = 0
    while done < paths.n {
        path.n = 0
        text.n = 0
        st_get(sv.pj.st, paths.d[done], path)
        let h = texts.d[done]
        mut ok = false
        if h == 0 { ok = pj_remove(sv, path) } else {
            st_get(sv.pj.st, h, text)
            ok = pj_write(sv, path, text)
        }
        if !ok {
            put_str(note, " Cannot update ") ; put_plain(note, path.d, 0, path.n)
            break
        }
        done += 1
    }
    let complete = done == paths.n
    for i in irange(0, done) {
        path.n = 0
        text.n = 0
        st_get(sv.pj.st, paths.d[i], path)
        let f = pj_row(sv, path)
        if complete {
            if texts.d[i] == 0 { pj_gone(sv, f) } else {
                st_get(sv.pj.st, texts.d[i], text)
                pj_wrote(sv, path, text)
            }
        } else {
            mut ok = false
            if f < 0 || tb(sv.pj.f, f, 0) != 1 { ok = pj_remove(sv, path) } else {
                st_get(sv.pj.st, tb(sv.pj.f, f, P_TEXT()), text)
                ok = pj_write(sv, path, text)
            }
            if !ok { put_str(note, " Rollback failed for ") ; put_plain(note, path.d, 0, path.n) }
        }
    }
    for i in irange(0, paths.n) {
        st_free(sv.pj.st, paths.d[i])
        if texts.d[i] != 0 { st_free(sv.pj.st, texts.d[i]) }
    }
    if !complete { pj_scan(sv, true) }
    return complete
}

// Takes back the edit that made a revision
fn edit_undo(mut sv: Server, era: int, target: int, dry: bool) {
    mut name = bytes_new(32)
    mut e = bytes_new(256)
    js_text(sv.q, target, name)
    pj_scan(sv, true)
    let r = pj_rev_find(sv, name)
    if r < 0 { put_str(e, "There is no edit with this `rev`, or it is too old. `rev` stands in the answer of the edit.") ; tool_error(sv, era, sv.net.id, e) ; return }
    let own = tb(sv.pj.r, r, 4)
    let before = tb(sv.pj.r, r, 3)
    if own == 0 { put_str(e, "This revision was not made by `edit`, so there is nothing to take back.") ; tool_error(sv, era, sv.net.id, e) ; return }
    mut files = bytes_new(128)
    mut diff = bytes_new(1024)
    mut clash = bytes_new(64)
    mut old = bytes_new(4096)
    mut now = bytes_new(4096)
    mut path = bytes_new(64)
    mut rows = ints_new(8)
    j_arr(files)
    for f in irange(0, sv.pj.f.n) {
        if tb(sv.pj.f, f, 0) == 0 { continue }
        let a = pj_text_at(sv, f, before)
        let b = pj_text_at(sv, f, own)
        if a == b { continue }
        path.n = 0
        st_get(sv.pj.st, tb(sv.pj.f, f, P_PATH()), path)
        if tb(sv.pj.f, f, P_STAMP()) > own { if clash.n > 0 { put_str(clash, ", ") } ; put_plain(clash, path.d, 0, path.n) ; continue }
        ints_push(rows, f)
        old.n = 0
        now.n = 0
        if a > 0 { st_get(sv.pj.st, a, old) }
        if b > 0 { st_get(sv.pj.st, b, now) }
        diff_text(path, now, old, files, diff)
    }
    j_shut(files)
    if clash.n == 0 && !dry {
        let stamp = sv.pj.stamp
        mut paths = ints_new(8)
        mut texts = ints_new(8)
        for i in irange(0, rows.n) {
            path.n = 0
            old.n = 0
            st_get(sv.pj.st, tb(sv.pj.f, rows.d[i], P_PATH()), path)
            ints_push(paths, st_of(sv.pj.st, path))
            let a = pj_text_at(sv, rows.d[i], before)
            if a < 0 { ints_push(texts, 0) } else {
                st_get(sv.pj.st, a, old)
                ints_push(texts, st_of(sv.pj.st, old))
            }
        }
        if !edit_apply(sv, paths, texts, e) { tool_error(sv, era, sv.net.id, e) ; return }
        if sv.pj.over == 1 {
            let done = sv.pj.stamp
            pj_revision(sv)
            for k in irange(0, sv.pj.r.n) { if tb(sv.pj.r, k, 0) != 0 && tb(sv.pj.r, k, 2) == done { tb_set(sv.pj.r, k, 3, stamp) ; tb_set(sv.pj.r, k, 4, done) } }
        }
    }
    let q = rq_new(sv, era, T_EDIT(), 0 - 1)
    sv.t.n = 0
    j_obj(sv.t)
    if clash.n > 0 { j_kstr(sv.t, "status", "conflict") } else { if dry { j_kstr(sv.t, "status", "dry") } else { j_kstr(sv.t, "status", "applied") } }
    j_kall(sv.t, "rev", sv.pj.rev)
    j_key(sv.t, "files")
    if clash.n > 0 { j_arr(sv.t) ; j_shut(sv.t) } else { put_slice(sv.t, files.d, 0, files.n) }
    j_key(sv.t, "diags") ; j_arr(sv.t) ; j_shut(sv.t)
    if diff.n > 0 && clash.n == 0 { j_kall(sv.t, "diff", diff) }
    if clash.n > 0 {
        mut t = bytes_new(128)
        put_str(t, "Changed again since then: ") ; put_slice(t, clash.d, 0, clash.n) ; put_str(t, ". Take the later edits back first.")
        j_kall(sv.t, "note", t)
    }
    j_end(sv.t)
    answer_send(sv, q, T_EDIT(), 0)
    rq_free(sv, q)
}

// ---- differences ---------------------------------------------------------------------------------------------------
// Adds { path, added, removed } to files and the changed lines to diff. The lines in common at both ends are left out; between them the
// longest common part is searched when the texts are small
fn diff_text(path: Bytes, a: Bytes, b: Bytes, mut files: Bytes, mut diff: Bytes) {
    mut la = ints_new(64)
    mut lb = ints_new(64)
    lines_of(a, la)
    lines_of(b, lb)
    let na = la.n - 1
    let nb = lb.n - 1
    mut from = 0
    while from < na && from < nb && same_line(a, la, from, b, lb, from) { from += 1 }
    mut za = na
    mut zb = nb
    while za > from && zb > from && same_line(a, la, za - 1, b, lb, zb - 1) { za -= 1 ; zb -= 1 }
    let n = za - from
    let m = zb - from
    mut added = m
    mut removed = n
    // keep[i] = line of b that is line i of a, or -1
    mut keep = ints_new(n + 1)
    ints_fill(keep, n, 0 - 1)
    if n > 0 && m > 0 && n * m <= 250000 {
        mut t = ints_new((n + 1) * (m + 1))
        ints_fill(t, (n + 1) * (m + 1), 0)
        mut i = n - 1
        while i >= 0 {
            mut j = m - 1
            while j >= 0 {
                if same_line(a, la, from + i, b, lb, from + j) { t.d[i * (m + 1) + j] = t.d[(i + 1) * (m + 1) + j + 1] + 1 } else { t.d[i * (m + 1) + j] = max2(t.d[(i + 1) * (m + 1) + j], t.d[i * (m + 1) + j + 1]) }
                j -= 1
            }
            i -= 1
        }
        mut x = 0
        mut y = 0
        while x < n && y < m {
            if same_line(a, la, from + x, b, lb, from + y) { keep.d[x] = y ; x += 1 ; y += 1 ; added -= 1 ; removed -= 1 } else {
                if t.d[(x + 1) * (m + 1) + y] >= t.d[x * (m + 1) + y + 1] { x += 1 } else { y += 1 }
            }
        }
    }
    j_obj(files)
    j_kall(files, "path", path)
    j_kint(files, "added", added)
    j_kint(files, "removed", removed)
    j_end(files)
    put_str(diff, "--- ") ; put_slice(diff, path.d, 0, path.n) ; put(diff, 58) ; put_int(diff, from + 1) ; put(diff, 10)
    mut y = 0
    for x in irange(0, n) {
        if keep.d[x] < 0 { diff_line(diff, 45, a, la, from + x) ; continue }
        while y < keep.d[x] { diff_line(diff, 43, b, lb, from + y) ; y += 1 }
        diff_line(diff, 32, b, lb, from + y)
        y += 1
    }
    while y < m { diff_line(diff, 43, b, lb, from + y) ; y += 1 }
}

fn lines_of(b: Bytes, mut l: Ints) {
    ints_push(l, 0)
    for i in irange(0, b.n) { if b.d[i] == 10 { ints_push(l, i + 1) } }
    if l.d[l.n - 1] != b.n { ints_push(l, b.n + 1) }
}
fn same_line(a: Bytes, la: Ints, i: int, b: Bytes, lb: Ints, j: int) -> bool {
    let n = la.d[i + 1] - la.d[i]
    if n != lb.d[j + 1] - lb.d[j] { return false }
    return same_run(a.d, la.d[i], b.d, lb.d[j], n - 1)
}
fn diff_line(mut o: Bytes, sign: int, b: Bytes, l: Ints, i: int) {
    if o.n > 20000 { return }
    put(o, sign)
    put_slice(o, b.d, l.d[i], l.d[i + 1] - l.d[i] - 1)
    put(o, 10)
}
