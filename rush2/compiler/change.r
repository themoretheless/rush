// Drafts, repairs and edits by name, in the worker. Everything happens in memory; the server writes the files.

// ---- a text with its repairs -------------------------------------------------------------------------
// Parses v.svc.code under a name
fn code_parse(mut s: Service, name: Bytes, cell: bool, open: bool) -> int {
    let file = file_add(s.f, name_of(s.f.nm, name.d, 0, name.n), s.code)
    lex_file(s.f, s.x, file)
    s.file = file
    s.p.open = b2i(open)
    mut list = 0
    if cell { list = parse_cell(s.f, s.p, file) } else { list = parse_file(s.f, s.p, file) }
    s.p.open = 0
    return list
}

// Takes the text and applies the certain repairs until none is left. Result: its declarations
fn code_repair(mut s: Service, name: Bytes, cell: bool, open: bool) -> int {
    s.w.on = false
    s.w.trans.n = 0
    s.w.drop.n = 0
    if s.w.used { whole_begin(s) ; files_read(s) }
    s.author.n = 0
    put_slice(s.author, s.code.d, 0, s.code.n)
    s.maps.n = 0
    s.fixed.n = 0
    return code_rounds(s, name, cell, open)
}

fn code_rounds(mut s: Service, name: Bytes, cell: bool, open: bool) -> int {
    mut list = 0
    for round in irange(0, 8) {
        diags_drop(s.f, 0)
        list = code_parse(s, name, cell, open)
        if open { break }
        mut o = bytes_new(s.code.n + 64)
        if fixes_apply(s.f, s.file, 1, o) == 0 { break }
        code_change(s, o)
    }
    if !s.w.real || open || count_errors(s.f) > 0 { return list }
    // The types, with the certain repairs of the checker; every round needs a new front end
    for turn in irange(0, 8) {
        if s.w.used {
            whole_begin(s)
            files_read(s)
            list = code_parse(s, name, cell, open)
        }
        code_whole(s, list, cell)
        s.w.testing = cell
        list = code_parse(s, name, cell, open)
        list = whole_check(s, list, s.file, cell)
        if count_errors(s.f) == 0 && cell { if keep_closures(s) { clean_back(s) ; continue } }
        if count_errors(s.f) == 0 {
            if cell { if picture_last(s) { whole_begin(s) ; files_read(s) ; list = code_parse(s, name, cell, open) ; list = whole_check(s, list, s.file, cell) } }
            break
        }
        if keep_failed(s) { clean_back(s) ; continue }
        if !whole_repair(s) { break }
    }
    whole_told(s)
    return list
}

// The same for a call that chooses repairs by number (`fixes`: a list for each answer that was answered this way). -1: there is no
// repair with that number
fn code_chosen(mut s: Service, j: Json, args: int, name: Bytes, cell: bool, open: bool) -> int {
    mut list = code_repair(s, name, cell, open)
    let all = js_get(j, args, "fixes")
    if js_kind(j, all) != 6 { return list }
    mut k = all + 2
    while k < js_next(j, all) {
        if !code_choose(s, j, k) { return 0 - 1 }
        list = code_rounds(s, name, cell, open)
        k = js_next(j, k)
    }
    return list
}

// The new text takes the place of the old one; each change becomes a line in `fixed`
fn code_change(mut s: Service, o: Bytes) {
    mut shift = 0
    mut i = 0
    while i + 2 < s.f.dg.edits.n {
        let from = s.f.dg.edits.d[i]
        let to = s.f.dg.edits.d[i + 1]
        let size = s.f.dg.edits.d[i + 2]
        put_author(s, from, s.fixed)
        put_str(s.fixed, ": `") ; shown(s.fixed, s.code.d, from, to, 60, 0)
        put_str(s.fixed, "` -> `") ; shown(s.fixed, o.d, from + shift, from + shift + size, 60, 0) ; put(s.fixed, 96)
        put(s.fixed, 10)
        shift += size - (to - from)
        i += 3
    }
    ints_push(s.maps, s.f.dg.edits.n)
    for k in irange(0, s.f.dg.edits.n) { ints_push(s.maps, s.f.dg.edits.d[k]) }
    s.code.n = 0
    put_slice(s.code, o.d, 0, o.n)
}

// The repairs for a reader: one step as it is, a line of the author with several steps as the text it has become
fn repairs_put(s: Service, mut o: Bytes) {
    let text = if s.w.on { s.w.clean } else { s.code }
    mut done = bytes_new(64)
    j_arr(o)
    mut from = 0
    mut n = 0
    for i in irange(0, s.fixed.n) {
        if s.fixed.d[i] != 10 { continue }
        let line = line_number(s.fixed, from)
        mut steps = 0
        mut q = 0
        for k in irange(0, s.fixed.n) { if s.fixed.d[k] == 10 { if line_number(s.fixed, q) == line { steps += 1 } ; q = k + 1 } }
        mut key = bytes_new(8)
        put_int(key, line)
        if steps == 1 {
            // `3:7: `old` -> `new``: what was only taken away or only added is said in words
            mut t1 = bytes_new(128)
            let gone = run_is(s.fixed.d, i - 6, i, " -> ``")
            mut q1 = from
            while q1 < i && s.fixed.d[q1] != 96 { q1 += 1 }
            if gone { put_slice(t1, s.fixed.d, from, q1 - from) ; put_str(t1, "removed ") ; put_slice(t1, s.fixed.d, q1, i - 6 - q1) }
            else if run_is(s.fixed.d, q1, i, "`` -> ") { put_slice(t1, s.fixed.d, from, q1 - from) ; put_str(t1, "added ") ; put_slice(t1, s.fixed.d, q1 + 6, i - q1 - 6) }
            else { put_slice(t1, s.fixed.d, from, i - from) }
            if n < 20 { j_all(o, t1) }
            n += 1
        }
        else if !has_name(done, key) {
            put_slice(done, key.d, 0, key.n) ; put(done, 10)
            mut t = bytes_new(128)
            put_slice(t, key.d, 0, key.n) ; put_str(t, " is now `")
            mut at = 0
            mut some = false
            while at < text.n {
                mut z = at
                while z < text.n && text.d[z] != 10 { z += 1 }
                mut spot = bytes_new(16)
                put_spot_of(s, at, true, spot)
                if line_number(spot, 0) == line {
                    if some { put_str(t, "; ") }
                    some = true
                    mut b = at
                    while b < z && text.d[b] == 32 { b += 1 }
                    shown(t, text.d, b, z, 200, 0)
                }
                at = z + 1
            }
            put(t, 96)
            if n < 20 { j_all(o, t) }
            n += 1
        }
        from = i + 1
    }
    j_shut(o)
}
fn line_number(b: Bytes, at: int) -> int {
    mut n = 0
    mut p = at
    while p < b.n && is_num(b.d[p]) { n = n * 10 + b.d[p] - 48 ; p += 1 }
    return n
}

// line:column in the text as it came, for a place in the present one
fn put_author(s: Service, place: int, mut o: Bytes) { put_spot_of(s, place, false, o) }
fn put_spot_of(s: Service, place: int, clean: bool, mut o: Bytes) {
    mut starts = ints_new(8)
    mut i = 0
    // The last map holds our own additions: places in the clean text do not know them
    let last = if s.w.on && clean { s.maps.n - s.w.trans.n - 1 } else { s.maps.n }
    while i < last { ints_push(starts, i) ; i += s.maps.d[i] + 1 }
    mut at = place
    while starts.n > 0 {
        let from = ints_pop(starts)
        mut e = ints_new(32)
        for k in irange(0, s.maps.d[from]) { ints_push(e, s.maps.d[from + 1 + k]) }
        at = place_before(e, at)
    }
    mut line = 1
    mut col = 1
    for k in irange(0, min2(at, s.author.n)) { if s.author.d[k] == 10 { line += 1 ; col = 1 } else { col += 1 } }
    put_int(o, line) ; put(o, 58) ; put_int(o, col)
}

fn count_errors(f: Front) -> int {
    mut n = 0
    for d in irange(0, f.dg.code.n) { if !diag_note(f, d) { n += 1 } }
    return n
}

// ---- messages with numbered repairs ------------------------------------------------------------------------
// Writes the messages about the text from..to (places in the source; to = 0: everything). Repairs get the numbers F1, F2, ...
fn put_diags(mut s: Service, from: int, to: int, mut o: Bytes) {
    say_end(s.f)
    s.w.blamed = false
    s.fixes.n = 0
    j_arr(o)
    for kind in irange(0, 2) {
        let list = diag_order(s.f, kind == 1)
        mut n = 0
        mut left = 0
        for i in irange(0, list.n) { let at = s.f.dg.at.d[list.d[i]] ; if to == 0 || (at >= from && at <= to) { left += 1 } }
        for i in irange(0, list.n) {
            let d = list.d[i]
            let at = s.f.dg.at.d[d]
            if n < 10 && (to == 0 || (at >= from && at <= to)) {
                n += 1
                mut more = 0
                if n == 10 { more = left - 10 }
                put_one_diag(s, d, more, o)
            }
        }
    }
    j_shut(o)
}

fn put_one_diag(mut s: Service, d: int, more: int, mut o: Bytes) {
    // Somebody who writes a program cannot repair the library: one line says what happened
    if s.w.used && file_of(s.f, s.f.dg.at.d[d]) < s.w.job.lib {
        if diag_note(s.f, d) || s.w.blamed { return }
        s.w.blamed = true
        mut code = bytes_new(8)
        put_code(code, s.f.dg.code.d[d])
        j_obj(o)
        j_kall(o, "code", code)
        mut spot = bytes_new(64)
        put_spot(s, s.f.dg.at.d[d], spot)
        j_kall(o, "at", spot)
        mut t = bytes_new(200)
        put_str(t, "a mistake of the library or the compiler, not of your code: ")
        put_slice(t, s.f.dg.text.d, s.f.dg.msg.d[d], min2(s.f.dg.msgn.d[d], 160))
        put_str(t, ". Do this step without that function, or tell the user")
        j_kall(o, "msg", t)
        j_end(o)
        return
    }
    mut b = bytes_new(512)
    diag_json(s.f, d, more, b)
    mut j = json_new()
    if !json_load(j, b.d, 0, b.n) { return }
    let fixes = diag_fixes(s.f, d)
    j_obj(o)
    mut k = 2
    while k < js_next(j, 0) {
        let val = k + 2
        if js_starts(j, k, 0, "fix") && js_size(j, k) == 3 {
            j_key(o, "fix")
            j_arr(o)
            mut x = val + 2
            mut n = 0
            while x < js_next(j, val) {
                ints_push(s.fixes, fixes.d[n])
                j_obj(o)
                mut id = bytes_new(8)
                put(id, 70) ; put_int(id, s.fixes.n)
                j_kall(o, "id", id)
                j_key(o, "title")
                if js_get(j, x, "title") >= 0 { js_write(j, js_get(j, x, "title"), o) } else { put_own(s, j, js_get(j, x, "line"), o) }
                j_key(o, "line") ; put_own(s, j, js_get(j, x, "line"), o)
                choice_then(s, s.fixes.n, o)
                j_end(o)
                x = js_next(j, x)
                n += 1
            }
            j_shut(o)
        } else {
            js_write(j, k, o)
            put(o, 58)
            js_write(j, val, o)
        }
        k = js_next(j, val)
    }
    j_end(o)
}

// Tries every repair of the text in hand on a copy, before the messages are written: `then` says what is left after it
fn fixes_try(mut s: Service, name: Bytes, cell: bool) {
    if s.w.used { return }
    mut dummy = bytes_new(1024)
    let own = s.file
    put_diags(s, s.f.src.starts.d[own], file_end(s.f, own), dummy)
    let n = s.fixes.n
    s.tries.n = 0
    s.words.n = 0
    for k in irange(0, min2(n, 12)) {
        let x = s.fixes.d[k]
        let start = s.f.src.starts.d[own]
        let from = s.f.dg.xat.d[x] - start
        let to = s.f.dg.xto.d[x] - start
        mut t = bytes_new(s.code.n + 64)
        put_slice(t, s.code.d, 0, from)
        fix_text(s.f, x, t)
        put_slice(t, s.code.d, to, s.code.n - to)
        let mark = diags_mark(s.f)
        let file = file_add(s.f, name_of(s.f.nm, name.d, 0, name.n), t)
        lex_file(s.f, s.x, file)
        if cell { parse_cell(s.f, s.p, file) } else { parse_file(s.f, s.p, file) }
        say_end(s.f)
        mut first = 0 - 1
        for d in irange(mark, s.f.dg.code.n) {
            if !diag_note(s.f, d) { if first < 0 { first = d } else { if diag_before(s.f, d, first) { first = d } } }
        }
        ints_push(s.tries, x)
        ints_push(s.tries, s.words.n)
        if first < 0 { put_str(s.words, "no error is left") } else {
            put_code(s.words, s.f.dg.code.d[first]) ; put(s.words, 32)
            put_slice(s.words, s.f.dg.text.d, s.f.dg.msg.d[first], min2(s.f.dg.msgn.d[first], 200))
        }
        ints_push(s.tries, s.words.n)
        diags_drop(s.f, mark)
    }
}

// What is left after a repair. For repairs of the checker a mark stands here first, which thens_fill replaces
fn choice_then(s: Service, number: int, mut o: Bytes) {
    if s.w.used {
        if number <= THENS_MOST() { j_key(o, "then") ; put(o, 34) ; put(o, 1) ; put(o, 64 + number) ; put(o, 34) }
        return
    }
    let x = s.fixes.d[number - 1]
    mut i = 0
    while i + 2 < s.tries.n {
        if s.tries.d[i] == x { j_key(o, "then") ; j_shown(o, s.words.d, s.tries.d[i + 1], s.tries.d[i + 2], 200) ; return }
        i += 3
    }
}

fn THENS_MOST() -> int { return 8 }

// Tries the repairs of the checker one by one, each with a front end of its own, for half a second at most, and writes what is left into
// the answer in v.o. This is the last thing that is done with the present tables
fn thens_fill(mut v: Worker, name: Bytes, cell: bool) {
    if !v.svc.w.used { fixes_weigh(v) ; return }
    let end = now_ns(v.s) + 500000000
    let start = v.svc.f.src.starts.d[v.svc.file]
    mut texts = bytes_new(1024)
    mut at = ints_new(16)
    mut wheres = ints_new(16)
    for k in irange(0, min2(v.svc.fixes.n, THENS_MOST())) {
        ints_push(at, texts.n)
        let x = v.svc.fixes.d[k]
        ints_push(wheres, text_line(v.svc.f, v.svc.f.dg.xat.d[x]))
        if file_of(v.svc.f, v.svc.f.dg.xat.d[x]) != v.svc.file { continue }
        let from = place_before(v.svc.w.trans, v.svc.f.dg.xat.d[x] - start)
        let to = place_before(v.svc.w.trans, v.svc.f.dg.xto.d[x] - start)
        let text = if v.svc.w.on { v.svc.w.clean } else { v.svc.code }
        if to < from || to > text.n { continue }
        put_slice(texts, text.d, 0, from)
        fix_text(v.svc.f, x, texts)
        put_slice(texts, text.d, to, text.n - to)
        put(texts, 10)
    }
    ints_push(at, texts.n)
    mut left = bytes_new(256)
    mut from2 = ints_new(16)
    for k2 in irange(0, at.n - 1) {
        ints_push(from2, left.n)
        if at.d[k2 + 1] == at.d[k2] || now_ns(v.s) > end { continue }
        v.svc.code.n = 0
        put_slice(v.svc.code, texts.d, at.d[k2], at.d[k2 + 1] - at.d[k2] - 1)
        code_repair(v.svc, name, cell, false)
        // The line of the repair in the text of the author stays the same: repairs do not add lines in front of themselves
        then_put(v.svc, v.svc.file, wheres.d[k2], left)
    }
    ints_push(from2, left.n)
    thens_write(v, left, from2)
}

// What is left after a repair: `N|no error is left`, `N|E0308 text`, or `!` when the first message stands at the place that was repaired. N is
// the number of errors; fixes_weigh takes it away again
fn then_put(mut s: Service, file: int, line: int, mut left: Bytes) {
    let n = count_errors(s.f)
    if n == 0 { put_str(left, "0|no error is left") ; return }
    let list = diag_order(s.f, false)
    for i in irange(0, list.n) {
        let at = s.f.dg.at.d[list.d[i]]
        if file_of(s.f, at) == file && text_line(s.f, at) == line { put(left, 33) ; return }
    }
    let d = list.d[0]
    put_int(left, n) ; put(left, 124)
    put_code(left, s.f.dg.code.d[d]) ; put(left, 32)
    put_slice(left, s.f.dg.text.d, s.f.dg.msg.d[d], min2(s.f.dg.msgn.d[d], 200))
}
fn text_line(f: Front, at: int) -> int {
    mut n = 1
    for i in irange(f.src.starts.d[file_of(f, at)], at) { if f.src.text.d[i] == 10 { n += 1 } }
    return n
}

// The same for repairs in the files of a project: each is tried in its file, all others stay as they are
fn thens_edit(mut v: Worker) {
    let end = now_ns(v.s) + 1500000000
    let count = min2(v.svc.fixes.n, THENS_MOST())
    mut texts = bytes_new(4096)
    mut at = ints_new(16)
    mut rows = ints_new(16)
    mut wheres = ints_new(16)
    for k in irange(0, count) {
        ints_push(at, texts.n)
        let x = v.svc.fixes.d[k]
        let file = file_of(v.svc.f, v.svc.f.dg.xat.d[x])
        mut row = 0 - 1
        for r in irange(0, v.svc.files.n) { if tb(v.svc.files, r, 0) == 1 && tb(v.svc.files, r, SF_FILE()) == file + 1 { row = r } }
        ints_push(rows, row)
        ints_push(wheres, text_line(v.svc.f, v.svc.f.dg.xat.d[x]))
        if row < 0 { continue }
        let start = v.svc.f.src.starts.d[file]
        put_slice(texts, v.svc.f.src.text.d, start, v.svc.f.dg.xat.d[x] - start)
        fix_text(v.svc.f, x, texts)
        put_slice(texts, v.svc.f.src.text.d, v.svc.f.dg.xto.d[x], file_end(v.svc.f, file) - v.svc.f.dg.xto.d[x])
    }
    ints_push(at, texts.n)
    mut left = bytes_new(256)
    mut from2 = ints_new(16)
    for k2 in irange(0, count) {
        ints_push(from2, left.n)
        if rows.d[k2] < 0 || now_ns(v.s) > end { continue }
        let r2 = rows.d[k2]
        let old = tb(v.svc.files, r2, SF_WORDS())
        mut t = bytes_new(at.d[k2 + 1] - at.d[k2])
        put_slice(t, texts.d, at.d[k2], at.d[k2 + 1] - at.d[k2])
        tb_set(v.svc.files, r2, SF_WORDS(), st_of(v.svc.st, t))
        v.svc.w.used = true
        project_types(v.svc)
        then_put(v.svc, tb(v.svc.files, r2, SF_FILE()) - 1, wheres.d[k2], left)
        st_free(v.svc.st, tb(v.svc.files, r2, SF_WORDS()))
        tb_set(v.svc.files, r2, SF_WORDS(), old)
    }
    ints_push(from2, left.n)
    v.svc.w.used = true
    thens_write(v, left, from2)
}

fn thens_write(mut v: Worker, left: Bytes, from2: Ints) {
    mut o = bytes_new(v.o.n + left.n + 64)
    mut p = 0
    while p < v.o.n {
        // ,"then":"MARK"
        if run_is(v.o.d, p, v.o.n, ",") && p + 12 < v.o.n {
            if v.o.d[p + 9] == 1 {
                let n = v.o.d[p + 10] - 65
                if n + 1 < from2.n { if from2.d[n + 1] > from2.d[n] { j_key(o, "then") ; j_shown(o, left.d, from2.d[n], from2.d[n + 1], 200) } }
                p += 12
                continue
            }
        }
        put(o, v.o.d[p])
        p += 1
    }
    v.o.n = 0
    put_slice(v.o, o.d, 0, o.n)
    fixes_weigh(v)
}

// Repairs that lead to an error at their own place are left out, the others stand in the order of what they leave. Their numbers stay
fn fixes_weigh(mut v: Worker) {
    let from = answer_begin(v.o)
    if from == 0 || !json_load(v.q, v.o.d, from, v.o.n - from) { return }
    mut o = bytes_new(v.o.n)
    j_obj(o)
    mut k = 2
    while k < js_next(v.q, 0) {
        js_write(v.q, k, o) ; put(o, 58)
        if js_is(v.q, k, "diags") && js_kind(v.q, k + 2) == 6 {
            j_arr(o)
            mut d = k + 4
            while d < js_next(v.q, k + 2) { diag_weigh(v.q, d, o) ; d = js_next(v.q, d) }
            j_shut(o)
        } else { js_write(v.q, k + 2, o) }
        k = js_next(v.q, k + 2)
    }
    j_end(o)
    v.o.n = from
    put_slice(v.o, o.d, 0, o.n)
}
fn diag_weigh(j: Json, d: int, mut o: Bytes) {
    if js_kind(j, d) != 7 { js_write(j, d, o) ; return }
    j_obj(o)
    mut k = d + 2
    while k < js_next(j, d) {
        if js_is(j, k, "fix") && js_kind(j, k + 2) == 6 {
            // Pairs: errors that are left, the repair
            mut list = ints_new(8)
            mut x = k + 4
            while x < js_next(j, k + 2) {
                mut t = bytes_new(64)
                js_text(j, js_get(j, x, "then"), t)
                mut n = 100000
                if t.n > 0 { n = 0 ; for i in irange(0, t.n) { if !is_num(t.d[i]) { break } ; n = n * 10 + t.d[i] - 48 } }
                // What nobody has tried is not offered
                if t.n > 0 && !(t.n == 1 && t.d[0] == 33) { ints_push(list, n) ; ints_push(list, x) }
                x = js_next(j, x)
            }
            if list.n > 0 {
                j_key(o, "fix")
                j_arr(o)
                for turn in irange(0, list.n / 2) {
                    mut best = 0
                    for q in irange(1, list.n / 2) { if list.d[2 * q] < list.d[2 * best] { best = q } }
                    fix_plain(j, list.d[2 * best + 1], o)
                    list.d[2 * best] = 1 << 40
                }
                j_shut(o)
            }
        } else { js_write(j, k, o) ; put(o, 58) ; js_write(j, k + 2, o) }
        k = js_next(j, k + 2)
    }
    j_end(o)
}
fn fix_plain(j: Json, x: int, mut o: Bytes) {
    j_obj(o)
    mut k = x + 2
    while k < js_next(j, x) {
        js_write(j, k, o) ; put(o, 58)
        if js_is(j, k, "then") {
            mut t = bytes_new(64)
            js_text(j, k + 2, t)
            mut at = 0
            while at < t.n && is_num(t.d[at]) { at += 1 }
            if at < t.n && at > 0 { if t.d[at] == 124 { at += 1 } else { at = 0 } }
            j_bytes(o, t.d, at, t.n - at)
        } else { js_write(j, k + 2, o) }
        k = js_next(j, k + 2)
    }
    j_end(o)
}

// The numbers in `fix` of a request: "F1" is 1. 0 behind the last one
fn fix_number(j: Json, list: int, k: int) -> int {
    if js_kind(j, list) != 6 || k >= js_count(j, list) { return 0 }
    mut i = list + 2
    for n in irange(0, k) { i = js_next(j, i) }
    let at = js_at(j, i)
    mut v = 0
    for p in irange(1, js_size(j, i)) { v = v * 10 + (j.d.d[at + p] & 15) }
    if js_kind(j, i) != 5 || j.d.d[at] != 70 || js_size(j, i) < 2 || js_size(j, i) > 4 { return 0 - 1 }
    return v
}

// Applies the repairs that were chosen by number to the text in hand. false: there is no such repair
fn code_choose(mut s: Service, j: Json, list: int) -> bool {
    mut o = bytes_new(16)
    put_diags(s, s.f.src.starts.d[s.file], file_end(s.f, s.file), o)
    clean_back(s)
    mut picks = ints_new(8)
    for k in irange(0, 64) {
        let n = fix_number(j, list, k)
        if n == 0 { break }
        if n < 0 || n > s.fixes.n { return false }
        let x = s.fixes.d[n - 1]
        mut i = ints_push(picks, x)
        while i > 0 && edit_before(s.f, x, picks.d[i - 1]) { picks.d[i] = picks.d[i - 1] ; i -= 1 }
        picks.d[i] = x
    }
    let start = s.f.src.starts.d[s.file]
    mut t = bytes_new(s.code.n + 64)
    mut p = 0
    s.f.dg.edits.n = 0
    for i in irange(0, picks.n) {
        let from = place_before(s.w.trans, s.f.dg.xat.d[picks.d[i]] - start)
        let to = place_before(s.w.trans, s.f.dg.xto.d[picks.d[i]] - start)
        if from < p { continue }
        put_slice(t, s.code.d, p, from - p)
        let before = t.n
        fix_text(s.f, picks.d[i], t)
        p = to
        ints_push(s.f.dg.edits, from)
        ints_push(s.f.dg.edits, to)
        ints_push(s.f.dg.edits, t.n - before)
    }
    put_slice(t, s.code.d, p, s.code.n - p)
    code_change(s, t)
    return true
}

// ---- check -----------------------------------------------------------------------------------------------------
fn svc_check(mut v: Worker, args: int) {
    if v.svc.w.used { whole_begin(v.svc) }
    svc_ready(v)
    let code = js_get(v.j, args, "code")
    let target = js_get(v.j, args, "target")
    let tries = js_get(v.j, args, "tries")
    let open = js_true(v.j, js_get(v.j, args, "open"))
    mut name = bytes_new(64)
    mut e = bytes_new(128)
    js_text(v.j, target, name)
    if js_kind(v.j, code) != 5 && js_count(v.j, tries) <= 0 { check_project(v, name) ; return }
    v.svc.code.n = 0
    js_text(v.j, code, v.svc.code)
    mut file = bytes_new(64)
    put_str(file, "code")
    // Where a try goes: the whole draft, a definition, or a hole
    mut from = 0
    mut to = v.svc.code.n
    if name.n > 0 && name.d[0] != 63 {
        if !draft_place(v.svc, name, js_kind(v.j, code) == 5, file, e) { j_obj(v.o) ; j_kall(v.o, "error", e) ; j_end(v.o) ; return }
        from = v.svc.maps.d[0]
        to = v.svc.maps.d[1]
    }
    if js_count(v.j, tries) > 0 { check_tries(v, tries, name, file, from, to) ; return }
    if code_chosen(v.svc, v.j, args, file, false, open) < 0 { j_obj(v.o) ; j_kstr(v.o, "error", "That answer offered no repair with this number.") ; j_end(v.o) ; return }
    if !open { cell_record_check(v.svc) }
    fixes_try(v.svc, file, false)
    check_answer(v, v.svc.f.src.starts.d[v.svc.file], file_end(v.svc.f, v.svc.file))
    thens_fill(v, file, false)
}

// Puts the draft in s.code into the place of its target: a file (then it stands behind it), or a definition that it replaces. Without a
// draft s.code becomes the file. s.maps gets the place of the target; false: e says what is wrong
fn draft_place(mut s: Service, name: Bytes, draft: bool, mut file: Bytes, mut e: Bytes) -> bool {
    mut row = file_row(s, 1, name)
    mut t = bytes_new(4096)
    mut from = 0
    mut to = 0
    if row >= 0 {
        st_get(s.st, tb(s.files, row, SF_WORDS()), t)
        from = t.n
        to = t.n
    } else {
        mut it = ints_new(8)
        mut near = bytes_new(128)
        let n = def_find(s, name, 1, it, near)
        if n != 1 { target_why(n, name, near, e) ; return false }
        row = it.d[3]
        st_get(s.st, tb(s.files, row, SF_WORDS()), t)
        let base = s.f.src.starts.d[tb(s.files, row, SF_FILE()) - 1]
        from = def_start(s, it.d[5]) - base
        to = s.f.ast.to.d[it.d[5]] - base
    }
    mut o = bytes_new(t.n + s.code.n + 2)
    put_slice(o, t.d, 0, from)
    if draft { if from == t.n && t.n > 0 { put(o, 10) } ; put_slice(o, s.code.d, 0, s.code.n) } else { put_slice(o, t.d, from, to - from) }
    let end = o.n
    put_slice(o, t.d, to, t.n - to)
    s.code.n = 0
    put_slice(s.code, o.d, 0, o.n)
    s.maps.n = 0
    ints_push(s.maps, from)
    ints_push(s.maps, end)
    file.n = 0
    st_get(s.st, tb(s.files, row, SF_PATH()), file)
    return true
}

fn target_why(n: int, name: Bytes, near: Bytes, mut e: Bytes) {
    put_str(e, "`") ; put_slice(e, name.d, 0, name.n)
    if n == 0 { put_str(e, "` is no definition and no file of the project. Find its name with `search`, scope project.") } else {
        put_str(e, "` fits ") ; put_int(e, n) ; put_str(e, " definitions: ") ; put_slice(e, near.d, 0, near.n) ; put_str(e, ". Write the name with its module.")
    }
}

fn check_project(mut v: Worker, name: Bytes) {
    mut from = 0
    mut to = 0
    if name.n > 0 {
        mut e = bytes_new(128)
        let row = file_row(v.svc, 1, name)
        if row >= 0 {
            let file = tb(v.svc.files, row, SF_FILE()) - 1
            from = v.svc.f.src.starts.d[file]
            to = file_end(v.svc.f, file)
        } else {
            mut it = ints_new(8)
            mut near = bytes_new(128)
            let n = def_find(v.svc, name, 1, it, near)
            if n != 1 { target_why(n, name, near, e) ; j_obj(v.o) ; j_kall(v.o, "error", e) ; j_end(v.o) ; return }
            from = v.svc.f.ast.at.d[it.d[5]]
            to = v.svc.f.ast.to.d[it.d[5]]
        }
    }
    v.svc.fixed.n = 0
    if v.svc.w.real && count_errors(v.svc.f) == 0 { if !v.svc.w.used { whole_check(v.svc, 0, 0 - 1, false) } }
    cell_record_check(v.svc)
    check_answer(v, from, to)
    v.svc.fixes.n = 0
    thens_fill(v, name, false)
}

fn check_answer(mut v: Worker, from: int, to: int) {
    mut errors = 0
    mut notes = 0
    mut holes = false
    for d in irange(0, v.svc.f.dg.code.n) {
        let at = v.svc.f.dg.at.d[d]
        if to == 0 || (at >= from && at <= to) {
            if diag_note(v.svc.f, d) { notes += 1 } else { errors += 1 }
            if v.svc.f.dg.code.d[d] == 350 { holes = true }
        }
    }
    j_obj(v.o)
    j_kbool(v.o, "ok", errors == 0)
    j_kint(v.o, "errors", errors)
    j_kint(v.o, "notes", notes)
    j_key(v.o, "diags")
    put_diags(v.svc, from, to, v.o)
    if holes { check_holes(v.svc.f, from, to, v.o) }
    if v.svc.fixed.n > 0 { j_key(v.o, "fixed") ; repairs_put(v.svc, v.o) }
    if !v.svc.w.real { j_kstr(v.o, "note", "Only the syntax was checked: this server runs without the compiler.") }
    j_end(v.o)
}

// Only checked expressions carry a scope. A parser recovery node or a diagnostic
// discarded during inference must not leak into the answer for the new draft.
fn check_holes(mut f: Front, from: int, to: int, mut o: Bytes) {
    mut count = 0
    for n in irange(1, f.ast.k.n) {
        if f.ast.k.d[n] != N_HOLE() { continue }
        let at = f.ast.at.d[n]
        if to != 0 && (at < from || at > to) { continue }
        let d = f.ast.d.d[n] - 1
        if d < 0 || d >= f.dg.code.n || f.dg.at.d[d] != at || f.dg.code.d[d] != 350 || f.dg.want.d[d] == 0 { continue }
        if count == 0 { j_key(o, "holes") ; j_arr(o) }
        j_obj(o)
        j_key(o, "id") ; j_shown(o, f.src.text.d, at, f.ast.to.d[n], MOST_TYPE())
        j_place(o, f, "at", at, 0 - 1)
        j_key(o, "want") ; j_type(o, f, f.dg.want.d[d], false)
        for side in irange(0, 2) {
            let list = if side == 0 { f.ast.b.d[n] } else { f.ast.c.d[n] }
            j_key(o, if side == 0 { "scope" } else { "fits" })
            j_arr(o)
            for i in irange(0, list_len(f.ast, list)) {
                let v = list_at(f.ast, list, i)
                mut text = bytes_new(64)
                put_shown_name(text, f, f.lo.name.d[v], MOST_TYPE())
                if side == 0 { put_str(text, ": ") ; type_text(f, f.lo.ty.d[v], text) }
                j_all(o, text)
            }
            j_shut(o)
        }
        j_end(o)
        count += 1
        if count == MOST_SHOWN() { break }
    }
    if count > 0 { j_shut(o) }
}

// Find the exact expression in the original draft, before repairs move its offsets.
// Question marks in strings, comments and postfix operators never become N_HOLE.
fn draft_hole(mut s: Service, file: Bytes, name: Bytes) -> int {
    let first = s.f.ast.k.n
    code_parse(s, file, false, false)
    mut found = 0
    for n in irange(first, s.f.ast.k.n) {
        if s.f.ast.k.d[n] != N_HOLE() || s.f.ast.at.d[n] == s.f.ast.to.d[n] { continue }
        if name.n > 0 {
            let at = s.f.ast.at.d[n]
            if name.n != s.f.ast.to.d[n] - at || !same_run(s.f.src.text.d, at, name.d, 0, name.n) { continue }
        }
        if found != 0 { return 0 - 1 }
        found = n
    }
    return found
}

// Each try in the place of a hole, a definition or the whole draft
fn check_tries(mut v: Worker, tries: int, name: Bytes, file: Bytes, from: int, to: int) {
    mut a = from
    mut z = to
    if name.n == 0 || name.d[0] == 63 {
        let hole = draft_hole(v.svc, file, name)
        if hole < 0 { j_obj(v.o) ; j_kstr(v.o, "error", "More than one hole matches. Give each a different name and set target to one of them.") ; j_end(v.o) ; return }
        if hole == 0 && name.n > 0 { j_obj(v.o) ; j_kstr(v.o, "error", "The code has no such hole. To try a whole definition, name it as target.") ; j_end(v.o) ; return }
        if hole > 0 {
            let base = v.svc.f.src.starts.d[v.svc.file]
            a = v.svc.f.ast.at.d[hole] - base
            z = v.svc.f.ast.to.d[hole] - base
        }
    }
    mut base = bytes_new(v.svc.code.n)
    put_slice(base, v.svc.code.d, 0, v.svc.code.n)
    j_obj(v.o)
    j_key(v.o, "tries")
    j_arr(v.o)
    mut k = tries + 2
    mut n = 0
    mut good = 0
    while k < js_next(v.j, tries) && n < 16 {
        v.svc.code.n = 0
        put_slice(v.svc.code, base.d, 0, a)
        js_text(v.j, k, v.svc.code)
        put_slice(v.svc.code, base.d, z, base.n - z)
        code_repair(v.svc, file, false, false)
        cell_record_check(v.svc)
        let errors = count_errors(v.svc.f)
        if errors == 0 { good += 1 }
        j_obj(v.o)
        j_kint(v.o, "i", n)
        j_kbool(v.o, "ok", errors == 0)
        j_kint(v.o, "errors", errors)
        if errors > 0 {
            let first = diag_order(v.svc.f, false).d[0]
            mut t = bytes_new(200)
            put_code(t, v.svc.f.dg.code.d[first]) ; put(t, 32)
            put_slice(t, v.svc.f.dg.text.d, v.svc.f.dg.msg.d[first], v.svc.f.dg.msgn.d[first])
            j_kall(v.o, "first", t)
        }
        j_end(v.o)
        k = js_next(v.j, k)
        n += 1
    }
    j_shut(v.o)
    j_kbool(v.o, "ok", good > 0)
    j_kint(v.o, "errors", n - good)
    j_kint(v.o, "notes", 0)
    j_key(v.o, "diags") ; j_arr(v.o) ; j_shut(v.o)
    j_kstr(v.o, "note", "`errors` counts the tries that do not fit.")
    j_end(v.o)
}

// ---- edits -----------------------------------------------------------------------------------------------------------
// Answer to the server: status, files with their whole new text, messages. Nothing is written here
fn svc_edit(mut v: Worker, args: int) {
    svc_ready(v)
    diags_drop(v.svc.f, 0)
    let edits = js_get(v.j, args, "edits")
    mut touched = ints_new(16)
    let frozen = js_is(v.j, js_get(v.j, 0, "role"), "prove")
    mut before = bytes_new(1024)
    if frozen { put_frozen(v.svc, before) }
    mut olds = ints_new(16)
    texts_take(v.svc, olds)
    mut why = bytes_new(256)
    mut contracts = bytes_new(256)
    mut status = 0
    mut k = edits + 2
    mut n = 0
    while k < js_next(v.j, edits) && status == 0 {
        if js_is(v.j, js_get(v.j, k, "op"), "keep") { status = edit_keep(v, k, js_get(v.j, args, "cells"), touched, why, contracts) } else { status = edit_one(v, k, touched, why, contracts) }
        if status != 0 {
            mut t = bytes_new(256)
            put_str(t, "edits[") ; put_int(t, n) ; put_str(t, "]: ") ; put_slice(t, why.d, 0, why.n)
            why = t
        }
        k = js_next(v.j, k)
        n += 1
    }
    mut errors = 0
    if status == 0 && v.svc.w.real { edit_settle(v.svc, touched, frozen) }
    if status == 0 && !rows_chosen(v.svc, v.j, args, touched) { status = 1 ; put_str(why, "That answer offered no repair with this number.") }
    if status == 0 {
        for d in irange(0, v.svc.f.dg.code.n) {
            if !diag_note(v.svc.f, d) && (v.svc.w.used || diag_in(v.svc, d, touched)) { errors += 1 }
        }
        // A project with mistakes may keep them, but an edit must not add any
        if errors > 0 && v.svc.w.used { if errors <= errors_of(v.svc, olds) { status = 3 } }
        if errors > 0 && status != 3 { status = 1 ; put_str(why, "Nothing was written: the project would have more mistakes than before. Take a repair by its number (`cell`, `fix`), or send all edits again, with the changes that belong to them in the same call.") }
    }
    let kept = status == 3
    if kept { status = 0 }
    if status == 0 && frozen {
        mut after = bytes_new(1024)
        put_frozen(v.svc, after)
        if !buf_same(before, after) { status = 1 ; put_str(why, "Nothing was written: this server was started with --role prove, so only bodies, lemmas and clauses of loops may change. Signatures, contracts, types and tests stay as they are.") }
    }
    if status == 0 && !frozen && !v.svc.w.real { files_neat(v.svc, touched) }
    j_obj(v.o)
    if status == 0 { j_kstr(v.o, "status", "applied") } else { if status == 2 { j_kstr(v.o, "status", "conflict") } else { j_kstr(v.o, "status", "refused") } }
    j_key(v.o, "files")
    j_arr(v.o)
    if status == 0 {
        for i in irange(0, touched.n) {
            let r = touched.d[i]
            mut t = bytes_new(64)
            st_get(v.svc.st, tb(v.svc.files, r, SF_PATH()), t)
            j_obj(v.o)
            j_kall(v.o, "path", t)
            if tb(v.svc.files, r, 0) == 1 {
                t.n = 0
                st_get(v.svc.st, tb(v.svc.files, r, SF_WORDS()), t)
                j_kall(v.o, "text", t)
            } else { j_kbool(v.o, "gone", true) }
            j_end(v.o)
        }
    }
    j_shut(v.o)
    if status == 0 && errors == 0 && v.svc.w.real { costs_put(v, olds, touched) }
    j_key(v.o, "diags")
    if (status == 1 || kept) && errors > 0 { put_diags(v.svc, 0, 0, v.o) } else { j_arr(v.o) ; j_shut(v.o) }
    if contracts.n > 0 { j_key(v.o, "contracts") ; j_lines(v.o, contracts, 20) }
    if why.n > 0 { j_kall(v.o, "note", why) }
    j_end(v.o)
    if errors > 0 { thens_edit(v) }
    if status == 0 && errors == 0 && v.svc.w.real && !js_is(v.j, js_get(v.j, args, "test"), "none") { edit_tests(v, js_is(v.j, js_get(v.j, args, "test"), "all"), touched) }
}

// Texts of the project before the edits: pairs of row and text
fn texts_take(mut s: Service, mut o: Ints) {
    for r in irange(0, s.files.n) {
        if tb(s.files, r, 0) != 1 { continue }
        mut t = bytes_new(1024)
        st_get(s.st, tb(s.files, r, SF_WORDS()), t)
        ints_push(o, r)
        ints_push(o, st_of(s.st, t))
    }
}
// Puts them in, the present ones come out
fn texts_swap(mut s: Service, mut o: Ints) {
    mut now = ints_new(16)
    texts_take(s, now)
    for i in irange(0, now.n / 2) { tb_set(s.files, now.d[2 * i], 0, 5) }
    for k in irange(0, o.n / 2) {
        let r = o.d[2 * k]
        tb_set(s.files, r, 0, 1)
        tb_set(s.files, r, SF_WORDS(), o.d[2 * k + 1])
    }
    for q in irange(0, now.n / 2) { if tb(s.files, now.d[2 * q], 0) == 5 { tb_set(s.files, now.d[2 * q], 0, 1) ; let empty = bytes_new(8) ; tb_set(s.files, now.d[2 * q], SF_WORDS(), st_of(s.st, empty)) } }
    o.n = 0
    for z in irange(0, now.n) { ints_push(o, now.d[z]) }
    s.w.used = true
}
// How many mistakes the project had before; everything is as it was afterwards
fn errors_of(mut s: Service, mut olds: Ints) -> int {
    texts_swap(s, olds)
    project_types(s)
    let n = count_errors(s.f)
    texts_swap(s, olds)
    project_types(s)
    return n
}

// The canonical layout, then the types with the certain repairs, which are written as well
fn edit_settle(mut s: Service, mut touched: Ints, frozen: bool) {
    if count_errors(s.f) > 0 { return }
    if !frozen { files_neat(s, touched) }
    for turn in irange(0, 8) {
        if project_types(s) { return }
        mut some = false
        for i in irange(0, touched.n) {
            let r = touched.d[i]
            if tb(s.files, r, 0) != 1 { continue }
            mut o = bytes_new(4096)
            if fixes_apply(s.f, tb(s.files, r, SF_FILE()) - 1, 1, o) == 0 { continue }
            st_free(s.st, tb(s.files, r, SF_WORDS()))
            tb_set(s.files, r, SF_WORDS(), st_of(s.st, o))
            some = true
        }
        if !some { return }
        s.w.used = true
    }
}

// The answer goes first: afterwards code of the project has run in this process, and the server believes nothing more about the files
fn edit_tests(mut v: Worker, all: bool, touched: Ints) {
    mut g = low_new(v.svc.f)
    mut o = obj_new()
    mut why = bytes_new(64)
    mut every = ints_new(8)
    if !whole_lower(v.svc, g, 0, every, true, why) { return }
    warm_use(v.svc.w.warm, g.m)
    if !whole_code(g, o, 1, why) { return }
    // v.o holds the head of the message and the answer
    let at = answer_begin(v.o)
    mut said = bytes_new(v.o.n)
    put_slice(said, v.o.d, at, v.o.n - at)
    tell_starts(v, said)
    mut none = bytes_new(8)
    mut fails = bytes_new(256)
    mut count = ints_new(8)
    mut rows = ints_new(8)
    if !all { for i in irange(0, touched.n) { ints_push(rows, touched.d[i]) } }
    tests_go(v, g, o, none, rows, fails, count)
    v.o.n = at
    tests_put(v, count, fails)
}
// passed, failed, and what the first ten that failed say
fn tests_put(mut v: Worker, count: Ints, fails: Bytes) {
    j_obj(v.o)
    j_kint(v.o, "passed", count.d[0]) ; j_kint(v.o, "failed", count.d[1])
    if count.d[1] > 0 {
        if json_load(v.q, fails.d, 0, fails.n) {
            j_key(v.o, "fails")
            j_arr(v.o)
            mut k = 2
            mut n = 0
            while k < js_next(v.q, 0) && n < 10 {
                mut t = bytes_new(256)
                mut msg = bytes_new(256)
                js_text(v.q, js_get(v.q, k, "name"), t)
                put_str(t, ": ")
                js_text(v.q, js_get(v.q, k, "msg"), msg)
                // On one line: what failed, where, the values
                mut space = false
                for i in irange(0, min2(msg.n, 400)) {
                    if msg.d[i] <= 32 { space = true ; continue }
                    if space { put(t, 32) }
                    space = false
                    put(t, msg.d[i])
                }
                j_all(v.o, t)
                n += 1
                k = js_next(v.q, k)
            }
            j_shut(v.o)
        }
    }
    j_end(v.o)
}
// Behind `{"op":"done","r":`
fn answer_begin(o: Bytes) -> int {
    for i in irange(0, min2(o.n, 64)) { if run_is(o.d, i, o.n, ":{") { return i + 1 } }
    return 0
}

// Repairs chosen by number in the files of an edit
fn rows_chosen(mut s: Service, j: Json, args: int, mut touched: Ints) -> bool {
    let all = js_get(j, args, "fixes")
    if js_kind(j, all) != 6 { return true }
    mut k = all + 2
    while k < js_next(j, all) {
        mut o = bytes_new(1024)
        put_diags(s, 0, 0, o)
        mut picks = ints_new(8)
        for i in irange(0, 64) {
            let n = fix_number(j, k, i)
            if n == 0 { break }
            if n < 0 || n > s.fixes.n { return false }
            ints_push(picks, s.fixes.d[n - 1])
        }
        for r in irange(0, s.files.n) {
            if tb(s.files, r, 0) != 1 { continue }
            let file = tb(s.files, r, SF_FILE()) - 1
            mut t = bytes_new(1024)
            let some = file_chosen(s, file, picks, t)
            if some { file_again(s, r, t, touched) ; break }
        }
        if s.w.real { s.w.used = true ; edit_settle(s, touched, false) }
        k = js_next(j, k)
    }
    return true
}

// The text of a file with some of the repairs; false: none of them belongs to it
fn file_chosen(mut s: Service, file: int, picks: Ints, mut o: Bytes) -> bool {
    let start = s.f.src.starts.d[file]
    let end = file_end(s.f, file)
    mut p = start
    mut some = false
    while true {
        // The next one in the order of the text
        mut best = 0 - 1
        for i in irange(0, picks.n) {
            let x = picks.d[i]
            if s.f.dg.xat.d[x] >= p && s.f.dg.xto.d[x] <= end && !(some && s.f.dg.xat.d[x] == p && s.f.dg.xto.d[x] == p) {
                if best < 0 { best = x } else { if edit_before(s.f, x, best) { best = x } }
            }
        }
        if best < 0 { break }
        some = true
        put_slice(o, s.f.src.text.d, p, s.f.dg.xat.d[best] - p)
        fix_text(s.f, best, o)
        p = s.f.dg.xto.d[best]
    }
    put_slice(o, s.f.src.text.d, p, end - p)
    return some
}

// Everything of the project that may not change under --role prove: all but bodies and lemmas, without blanks at the ends of lines
fn put_frozen(s: Service, mut o: Bytes) {
    mut w = ints_new(8)
    walk_start(w)
    while walk_next(s, w) {
        let d = w.d[5]
        let kind = s.f.ast.k.d[d]
        if tb(s.files, w.d[3], 0) != 1 || dec_has(s.f.ast, d, RF_LEMMA()) { continue }
        let at = s.f.ast.at.d[d]
        mut to = s.f.ast.to.d[d]
        if kind == D_FN() { to = max2(dec(s.f.ast, d, R_HEAD_TO()), at) }
        // What stands inside comes by itself
        if kind == D_IMPL() || kind == D_TRAIT() { to = at ; while to < s.f.ast.to.d[d] && s.f.src.text.d[to] != 123 { to += 1 } }
        put_home(s, w.d[3], o)
        put(o, 32)
        for i in irange(at, to) { let c = s.f.src.text.d[i] ; if c > 32 { put(o, c) } }
        put(o, 10)
    }
}

// keep NAME: the newest definition of the last session moves into the project. A type comes with its impls. The definition of the
// same name in the project is replaced; a new one goes to the end of the file `text`
fn edit_keep(mut v: Worker, e: int, cells: int, mut touched: Ints, mut why: Bytes, mut contracts: Bytes) -> int {
    mut full = bytes_new(64)
    js_text(v.j, js_get(v.j, e, "target"), full)
    mut z = full.n
    while z > 0 && full.d[z - 1] != 46 { z -= 1 }
    let name = name_of(v.svc.f.nm, full.d, z, full.n - z)
    mut text = bytes_new(1024)
    mut impls = bytes_new(1024)
    if js_kind(v.j, cells) == 6 {
        mut k = cells + 2
        while k < js_next(v.j, cells) {
            v.svc.code.n = 0
            js_text(v.j, k, v.svc.code)
            mut cell = bytes_new(8)
            put_str(cell, "cell")
            let list = code_repair(v.svc, cell, true, false)
            for i in irange(0, list_len(v.svc.f.ast, list)) {
                let d = list_at(v.svc.f.ast, list, i)
                let kind = v.svc.f.ast.k.d[d]
                if dec_has(v.svc.f.ast, d, RF_SCRIPT()) || kind > D_ALIAS() { continue }
                if kind == D_IMPL() {
                    mut own = bytes_new(32)
                    put_type_name(v.svc, d, own)
                    if own.n != full.n - z || text.n == 0 { continue }
                    if !same_run(own.d, 0, full.d, z, own.n) { continue }
                    put(impls, 10) ; put(impls, 10)
                    put_slice(impls, v.svc.f.src.text.d, def_start(v.svc, d), v.svc.f.ast.to.d[d] - def_start(v.svc, d))
                } else {
                    if v.svc.f.ast.b.d[d] != name { continue }
                    text.n = 0
                    impls.n = 0
                    put_slice(text, v.svc.f.src.text.d, def_start(v.svc, d), v.svc.f.ast.to.d[d] - def_start(v.svc, d))
                }
            }
            k = js_next(v.j, k)
        }
    }
    diags_drop(v.svc.f, 0)
    if text.n == 0 {
        put_str(why, "no cell of the last session defines `") ; put_slice(why, full.d, 0, full.n) ; put_str(why, "` (`rush://session/ID` has its cells)")
        return 1
    }
    put_slice(text, impls.d, 0, impls.n)
    mut it = ints_new(8)
    mut near = bytes_new(64)
    let n = def_find(v.svc, full, 1, it, near)
    if n > 1 { target_why(n, full, near, why) ; return 1 }
    if n == 1 {
        let r = it.d[3]
        let d = it.d[5]
        mut t = bytes_new(4096)
        st_get(v.svc.st, tb(v.svc.files, r, SF_WORDS()), t)
        let base = v.svc.f.src.starts.d[tb(v.svc.files, r, SF_FILE()) - 1]
        put_contract(v.svc, r, it.d[4], d, contracts)
        mut o = bytes_new(t.n + text.n)
        put_slice(o, t.d, 0, def_start(v.svc, d) - base)
        put_slice(o, text.d, 0, text.n)
        put_slice(o, t.d, v.svc.f.ast.to.d[d] - base, t.n - (v.svc.f.ast.to.d[d] - base))
        file_again(v.svc, r, o, touched)
        contract_after(v.svc, full, contracts)
        return 0
    }
    // A new one: the named file, or the only one there is
    mut path = bytes_new(64)
    js_text(v.j, js_get(v.j, e, "text"), path)
    if path.n == 0 {
        mut only = 0 - 1
        mut count = 0
        for r in irange(0, v.svc.files.n) { if tb(v.svc.files, r, 0) == 1 { count += 1 ; only = r } }
        if count == 1 { st_get(v.svc.st, tb(v.svc.files, only, SF_PATH()), path) } else { put_str(why, "this definition is new in the project: name its file in `text`") ; return 1 }
    }
    if !pj_path_ok(path) { put_str(why, "a file is named by its path from the project folder and ends with .rush") ; return 1 }
    let row = file_row(v.svc, 1, path)
    mut t2 = bytes_new(4096)
    if row >= 0 { st_get(v.svc.st, tb(v.svc.files, row, SF_WORDS()), t2) }
    while t2.n > 0 && t2.d[t2.n - 1] == 10 { t2.n -= 1 }
    if t2.n > 0 { put(t2, 10) ; put(t2, 10) }
    put_slice(t2, text.d, 0, text.n)
    put(t2, 10)
    if row < 0 { file_put(v.svc, 1, path, t2) }
    file_again(v.svc, file_row(v.svc, 1, path), t2, touched)
    return 0
}

fn diag_in(s: Service, d: int, rows: Ints) -> bool {
    let file = file_of(s.f, s.f.dg.at.d[d])
    for i in irange(0, rows.n) { if tb(s.files, rows.d[i], SF_FILE()) == file + 1 { return true } }
    return false
}

// Gives a file a new text and reads it again
// The text of a file in the canonical layout; false when it cannot be made
fn file_neat(mut s: Service, r: int, mut o: Bytes) -> bool {
    if tb(s.files, r, 0) != 1 || tb(s.files, r, SF_FRESH()) != 1 { return false }
    return format_file(s.f, tb(s.files, r, SF_LIST()), tb(s.files, r, SF_FILE()) - 1, o)
}

// A file that was in the canonical layout stays in it, and a new one begins so. In others an edit changes only what it says.
// The new layout has to be a program as well, otherwise the text stays as it was sent
fn files_neat(mut s: Service, mut touched: Ints) {
    let rows = touched.n
    for i in irange(0, rows) {
        let r = touched.d[i]
        if tb(s.files, r, SF_NEAT()) != 1 { continue }
        mut old = bytes_new(4096)
        mut o = bytes_new(4096)
        st_get(s.st, tb(s.files, r, SF_WORDS()), old)
        if !file_neat(s, r, o) || buf_same(o, old) { continue }
        file_again(s, r, o, touched)
        if count_errors(s.f) > 0 { file_again(s, r, old, touched) }
    }
}

// The new text of a file is parsed
fn file_again(mut s: Service, r: int, text: Bytes, mut touched: Ints) {
    mut there = false
    for i in irange(0, touched.n) { if touched.d[i] == r { there = true } }
    if !there {
        mut old = bytes_new(4096)
        mut o = bytes_new(4096)
        st_get(s.st, tb(s.files, r, SF_WORDS()), old)
        if old.n == 0 || tb(s.files, r, SF_FRESH()) != 1 { tb_set(s.files, r, SF_NEAT(), 1) } else {
            tb_set(s.files, r, SF_NEAT(), 0)
            if file_neat(s, r, o) { tb_set(s.files, r, SF_NEAT(), b2i(buf_same(o, old))) }
        }
    }
    st_free(s.st, tb(s.files, r, SF_WORDS()))
    tb_set(s.files, r, SF_WORDS(), st_of(s.st, text))
    mut path = bytes_new(64)
    st_get(s.st, tb(s.files, r, SF_PATH()), path)
    // Messages about the text before this edit
    diags_drop(s.f, 0)
    let file = file_add(s.f, name_of(s.f.nm, path.d, 0, path.n), text)
    lex_file(s.f, s.x, file)
    tb_set(s.files, r, SF_FILE(), file + 1)
    tb_set(s.files, r, SF_LIST(), parse_file(s.f, s.p, file))
    tb_set(s.files, r, SF_FRESH(), 1)
    if !there { ints_push(touched, r) }
}

// One edit. 0 done, 1 refused, 2 conflict; why holds the sentence
fn edit_one(mut v: Worker, e: int, mut touched: Ints, mut why: Bytes, mut contracts: Bytes) -> int {
    let op = js_get(v.j, e, "op")
    mut name = bytes_new(64)
    mut text = bytes_new(256)
    js_text(v.j, js_get(v.j, e, "target"), name)
    js_text(v.j, js_get(v.j, e, "text"), text)
    let has_text = js_kind(v.j, js_get(v.j, e, "text")) == 5
    mut row = file_row(v.svc, 1, name)
    // `bank` and `shop.bank` are files too when nothing else has this name
    if row < 0 && !js_is(v.j, op, "undo") && !js_is(v.j, op, "keep") && !js_is(v.j, op, "rename") {
        mut near0 = bytes_new(16)
        mut it0 = ints_new(8)
        let full = svc_path(v.svc, name)
        if name.n > 0 && source_end(name.d, 0, name.n) == 0 {
            if file_row(v.svc, 1, full) >= 0 || js_is(v.j, op, "create") { if def_find(v.svc, name, 1, it0, near0) == 0 { name.n = 0 ; put_slice(name, full.d, 0, full.n) ; row = file_row(v.svc, 1, name) } }
        }
    }
    if js_is(v.j, op, "fmt") { return edit_fmt(v, name, row, touched, why) }
    // Something for a file that is not there yet makes it
    if js_is(v.j, op, "create") || (js_is(v.j, op, "insert") && row < 0 && source_end(name.d, 0, name.n) > 0) {
        if !pj_path_ok(name) { put_str(why, "a file is named by its path from the project folder and ends with .rush") ; return 1 }
        if source_end(name.d, 0, name.n) == 2 && !svc_dotr(v.svc) && !name_is_main_r(name) { put_str(why, "files that end with .r belong to a project whose main file is main.r; here a file ends with .rush") ; return 1 }
        if row >= 0 { put_str(why, "this file exists: use replace, insert or within") ; return 1 }
        file_put(v.svc, 1, name, text)
        file_again(v.svc, file_row(v.svc, 1, name), text, touched)
        return 0
    }
    if js_is(v.j, op, "delete") && row >= 0 {
        tb_set(v.svc.files, row, 0, 5)
        ints_push(touched, row)
        return 0
    }
    if js_is(v.j, op, "insert") && row >= 0 {
        mut t = bytes_new(4096)
        st_get(v.svc.st, tb(v.svc.files, row, SF_WORDS()), t)
        if t.n > 0 { if t.d[t.n - 1] != 10 { put(t, 10) } ; put(t, 10) }
        put_slice(t, text.d, 0, text.n)
        if t.d[t.n - 1] != 10 { put(t, 10) }
        file_again(v.svc, row, t, touched)
        return 0
    }
    if row >= 0 && js_is(v.j, op, "within") { return edit_within(v, e, row, 0, st_size(v.svc.st, tb(v.svc.files, row, SF_WORDS())), text, touched, why) }
    if row >= 0 && js_is(v.j, op, "replace") && has_text { file_again(v.svc, row, text, touched) ; return 0 }
    mut it = ints_new(8)
    mut near = bytes_new(128)
    let n = def_find(v.svc, name, 1, it, near)
    if n != 1 { target_why(n, name, near, why) ; return 1 }
    if edit_stale(v.svc, name, it) { put_str(why, "`") ; put_slice(why, name.d, 0, name.n) ; put_str(why, "` was changed by somebody else since this `rev`. Read it again (`search` with detail body) and repeat the edit without `rev`.") ; return 2 }
    let r = it.d[3]
    let d = it.d[5]
    mut t = bytes_new(4096)
    st_get(v.svc.st, tb(v.svc.files, r, SF_WORDS()), t)
    let base = v.svc.f.src.starts.d[tb(v.svc.files, r, SF_FILE()) - 1]
    mut from = def_start(v.svc, d) - base
    let to = v.svc.f.ast.to.d[d] - base
    mut o = bytes_new(t.n + text.n + 16)
    if js_is(v.j, op, "within") { return edit_within(v, e, r, from, to, text, touched, why) }
    if !has_text && !js_is(v.j, op, "delete") { put_str(why, "`text` is missing") ; return 1 }
    if js_is(v.j, op, "rename") { return edit_rename(v, d, name, text, touched, why) }
    if js_is(v.j, op, "insert") {
        put_slice(o, t.d, 0, to) ; put(o, 10) ; put(o, 10)
        put_slice(o, text.d, 0, text.n)
        put_slice(o, t.d, to, t.n - to)
    } else {
        if js_is(v.j, op, "delete") {
            mut z = to
            while z < t.n && t.d[z] <= 32 && t.d[z] != 10 { z += 1 }
            if z < t.n && t.d[z] == 10 { z += 1 }
            put_slice(o, t.d, 0, from)
            put_slice(o, t.d, z, t.n - z)
        } else {
            if !js_is(v.j, op, "replace") { put_str(why, "this op is not possible for a definition") ; return 1 }
            // The documentation stays unless the new text brings its own
            if !run_is(text.d, 0, text.n, "///") { from = v.svc.f.ast.at.d[d] - base }
            put_contract(v.svc, r, it.d[4], d, contracts)
            put_slice(o, t.d, 0, from)
            put_slice(o, text.d, 0, text.n)
            put_slice(o, t.d, to, t.n - to)
        }
    }
    file_again(v.svc, r, o, touched)
    if js_is(v.j, op, "replace") { contract_after(v.svc, name, contracts) }
    return 0
}

// dev.fmt: one file, or all of them
fn edit_fmt(mut v: Worker, name: Bytes, row: int, mut touched: Ints, mut why: Bytes) -> int {
    if name.n > 0 && row < 0 { put_str(why, "no file of the project has this path") ; return 1 }
    for r in irange(0, v.svc.files.n) {
        if (r == row || name.n == 0) && tb(v.svc.files, r, 0) == 1 {
            mut old = bytes_new(4096)
            mut o = bytes_new(4096)
            st_get(v.svc.st, tb(v.svc.files, r, SF_WORDS()), old)
            // What cannot be read stays as it is; its errors are those of `check`
            if file_neat(v.svc, r, o) && !buf_same(o, old) { file_again(v.svc, r, o, touched) ; tb_set(v.svc.files, r, SF_NEAT(), 1) }
        }
    }
    return 0
}

// Was the definition another one in the revision the client knows?
fn edit_stale(s: Service, name: Bytes, it: Ints) -> bool {
    mut path = bytes_new(64)
    st_get(s.st, tb(s.files, it.d[3], SF_PATH()), path)
    let old = file_row(s, 3, path)
    if old < 0 { return false }
    mut b = ints_new(8)
    mut near = bytes_new(64)
    if def_find(s, name, 3, b, near) != 1 { return true }
    let a1 = def_start(s, it.d[5])
    let b1 = def_start(s, b.d[5])
    let n = s.f.ast.to.d[it.d[5]] - a1
    if n != s.f.ast.to.d[b.d[5]] - b1 { return true }
    return !same_run(s.f.src.text.d, a1, s.f.src.text.d, b1, n)
}

fn edit_within(mut v: Worker, e: int, r: int, from: int, to: int, text: Bytes, mut touched: Ints, mut why: Bytes) -> int {
    mut old = bytes_new(128)
    mut t = bytes_new(4096)
    st_get(v.svc.st, tb(v.svc.files, r, SF_WORDS()), t)
    js_text(v.j, js_get(v.j, e, "old"), old)
    if old.n == 0 { put_str(why, "`old` is missing: the text that is replaced, copied exactly") ; return 1 }
    mut at = 0 - 1
    mut n = 0
    for i in irange(from, to - old.n + 1) { if same_run(t.d, i, old.d, 0, old.n) { n += 1 ; if at < 0 { at = i } } }
    if n != 1 {
        if n == 0 { put_str(why, "`old` does not stand in the target. Read it with `search`, detail body, and copy the text exactly") } else { put_str(why, "`old` stands there ") ; put_int(why, n) ; put_str(why, " times: take a longer piece") }
        return 1
    }
    mut o = bytes_new(t.n + text.n)
    put_slice(o, t.d, 0, at)
    put_slice(o, text.d, 0, text.n)
    put_slice(o, t.d, at + old.n, t.n - at - old.n)
    file_again(v.svc, r, o, touched)
    return 0
}

// Until the checker says what each name means, only a name that is declared once in the project can be changed
fn edit_rename(mut v: Worker, d: int, name: Bytes, to: Bytes, mut touched: Ints, mut why: Bytes) -> int {
    let id = v.svc.f.ast.b.d[d]
    for i in irange(0, to.n) { if !word_sign(to.d[i]) || (i == 0 && is_num(to.d[0])) { put_str(why, "the new name is not a name") ; return 1 } }
    if to.n == 0 || to.n > 200 { put_str(why, "`text` is the new name") ; return 1 }
    mut w = ints_new(8)
    mut n = 0
    walk_start(w)
    while walk_next(v.svc, w) { if tb(v.svc.files, w.d[3], 0) == 1 && v.svc.f.ast.b.d[w.d[5]] == id { n += 1 } }
    if n != 1 { put_str(why, "several definitions have this name; the part of the compiler that tells their uses apart is not connected yet") ; return 1 }
    for r in irange(0, v.svc.files.n) {
        if tb(v.svc.files, r, 0) != 1 { continue }
        let file = tb(v.svc.files, r, SF_FILE()) - 1
        let base = v.svc.f.src.starts.d[file]
        mut o = bytes_new(1024)
        mut p = 0
        for i in irange(v.svc.f.src.ft.d[file], v.svc.f.src.tk.n) {
            if v.svc.f.src.tk.d[i] == TK_END() { break }
            if v.svc.f.src.tk.d[i] == TK_NAME() && v.svc.f.src.tv.d[i] == id {
                let at = v.svc.f.src.ts.d[i] - base
                put_slice(o, v.svc.f.src.text.d, base + p, at - p)
                put_slice(o, to.d, 0, to.n)
                p = v.svc.f.src.te.d[i] - base
            }
        }
        if p > 0 {
            let end = file_end(v.svc.f, file) - base
            put_slice(o, v.svc.f.src.text.d, base + p, end - p)
            file_again(v.svc, r, o, touched)
        }
    }
    return 0
}

// The signature and the clauses of a function, before and after an edit
fn put_contract(s: Service, r: int, own: int, d: int, mut o: Bytes) {
    if s.f.ast.k.d[d] != D_FN() { return }
    put_str(o, "was: ")
    put_sig(s, own, d, o)
    put(o, 10)
}
fn contract_after(s: Service, name: Bytes, mut o: Bytes) {
    mut it = ints_new(8)
    mut near = bytes_new(64)
    if o.n == 0 || def_find(s, name, 1, it, near) != 1 { return }
    // The last line is the one before the edit
    mut from = o.n - 1
    while from > 0 && o.d[from - 1] != 10 { from -= 1 }
    mut t = bytes_new(256)
    put_str(t, "was: ")
    put_sig(s, it.d[4], it.d[5], t)
    put(t, 10)
    if same_signs(o, from, t) { o.n = from ; return }
    put_str(o, "now: ") ; put_slice(o, t.d, 5, t.n - 5)
}
// The same text from o[from] on, whatever blanks stand between the signs? Those inside of quotes count
fn same_signs(o: Bytes, from: int, t: Bytes) -> bool {
    mut i = from
    mut k = 0
    mut inside = false
    while true {
        while !inside && i < o.n && o.d[i] <= 32 { i += 1 }
        while !inside && k < t.n && t.d[k] <= 32 { k += 1 }
        if i == o.n || k == t.n { return i == o.n && k == t.n }
        if o.d[i] != t.d[k] { return false }
        if o.d[i] == 34 { inside = !inside }
        i += 1
        k += 1
    }
    return false
}

// ---- proofs --------------------------------------------------------------------------------------------------------------
fn svc_prove(mut v: Worker, args: int) {
    svc_ready(v)
    mut name = bytes_new(64)
    mut e = bytes_new(128)
    js_text(v.j, js_get(v.j, args, "target"), name)
    if v.svc.w.real { real_prove(v, args, name) ; return }
    mut it = ints_new(8)
    mut near = bytes_new(128)
    let n = def_find(v.svc, name, 0, it, near)
    j_obj(v.o)
    if n != 1 { target_why(n, name, near, e) ; j_kall(v.o, "error", e) ; j_end(v.o) ; return }
    j_kstr(v.o, "verdict", "open")
    j_key(v.o, "goals")
    j_arr(v.o) ; j_shut(v.o)
    j_key(v.o, "assumed")
    j_arr(v.o) ; j_shut(v.o)
    j_kint(v.o, "steps", 0)
    j_kstr(v.o, "note", "The prover is not connected to this server yet: nothing was tried.")
    j_end(v.o)
}

fn name_is_main_r(name: Bytes) -> bool { return name.n == 6 && run_is(name.d, 0, name.n, "main.r") }
