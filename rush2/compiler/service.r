// What a worker knows about programs: the files of the library and the project as trees, and the requests that need only them
// (search, source of definitions, edits by name, check of the syntax). Cells and tests: play.r until the compiler is connected.

// code: the text in hand (a cell, a draft) with the repairs so far, author: as it came, maps: what each round of repairs changed,
// fixed: a line for each repair, fixes: the repairs that are offered as F1, F2 ..., tries: triples repair, start and end in `words` of
// what is left after it
struct Service { f: Front, x: Lexer, p: Parser, st: Store, files: Rows, book: Bytes, ev: Play, input: Bytes, cell: int, code: Bytes, author: Bytes, maps: Ints, fixed: Bytes, fixes: Ints, file: int,
                 tries: Ints, words: Bytes, kn: Known, w: Whole, seed: int }

fn SF_STATE() -> int { return 0 }     // 1 project, 2 library, 3 an older version of a file of the project, 4 module of an imported server
fn SF_PATH() -> int { return 1 }      // text
fn SF_WORDS() -> int { return 2 }      // text
fn SF_FILE() -> int { return 3 }      // number of the file in the front end + 1
fn SF_LIST() -> int { return 4 }      // its declarations
fn SF_FRESH() -> int { return 5 }     // 1: the tree belongs to the text
fn SF_NEAT() -> int { return 6 }      // 1: an edit that touches it writes it in the canonical layout

fn svc_new(seed: int) -> Service {
    mut f = front_keyed(seed)
    mut x = lexer_new(f)
    mut p = parser_new(f)
    return Service { f: f, x: x, p: p, st: store_new(65536), files: tb_new(6), book: bytes_new(1024), ev: play_new(), input: bytes_new(16), cell: 0,
                     code: bytes_new(1024), author: bytes_new(1024), maps: ints_new(64), fixed: bytes_new(256), fixes: ints_new(16), file: 0,
                     tries: ints_new(16), words: bytes_new(256), kn: known_new(), w: whole_new(), seed: seed }
}

// Reads what belongs to the toolchain, before the lock closes
fn svc_library(mut v: Worker, home: Bytes) {
    svc_file(v, home, "agent/diag.md", v.svc.book)
    put(v.svc.book, 10)
    mut words = bytes_new(16384)
    svc_file(v, home, "agent/language.md", words)
    put_slice(v.svc.book, words.d, 0, words.n)
    // The declarations of the library in the order of their names, then the functions of the toolchain
    mut dir = bytes_new(256)
    put_slice(dir, home.d, 0, home.n) ; put_str(dir, "/spec/api")
    mut names = bytes_new(1024)
    tool_folder(v.s, dir, names)
    mut last = bytes_new(16)
    while true {
        mut best = bytes_new(64)
        next_name(names, last, best)
        if best.n == 0 { break }
        last.n = 0
        put_slice(last, best.d, 0, best.n)
        if !run_is(best.d, max2(best.n - 5, 0), best.n, ".rush") { continue }
        mut path = bytes_new(256)
        put_slice(path, dir.d, 0, dir.n) ; put(path, 47) ; put_slice(path, best.d, 0, best.n)
        mut text = bytes_new(65536)
        svc_read(v, path, text)
        known_add(v.svc.kn, text)
    }
    mut own = bytes_new(4096)
    svc_file(v, home, "agent/dev.rush", own)
    known_add(v.svc.kn, own)
    mut others = bytes_new(32768)
    svc_file(v, home, "spec/api/aliases.txt", others)
    known_alias(v.svc.kn, others)
    others.n = 0
    svc_file(v, home, "agent/words.txt", others)
    known_words(v.svc.kn, others)
}

fn svc_file(mut v: Worker, home: Bytes, name: str, mut o: Bytes) {
    mut path = bytes_new(256)
    put_slice(path, home.d, 0, home.n) ; put(path, 47) ; put_str(path, name)
    svc_read(v, path, o)
}
fn svc_read(mut v: Worker, path: Bytes, mut o: Bytes) {
    tool_file(v.s, path, o)
}

// The smallest name of a list (dir_names) behind `last`
fn next_name(names: Bytes, last: Bytes, mut o: Bytes) {
    mut from = 0
    for i in irange(0, names.n) {
        if names.d[i] == 0 {
            mut one = bytes_new(64)
            put_slice(one, names.d, from + 1, i - from - 1)
            if names.d[from] == 102 && bytes_less(last, one) && (o.n == 0 || bytes_less(one, o)) { o.n = 0 ; put_slice(o, one.d, 0, one.n) }
            from = i + 1
        }
    }
}
fn bytes_less(a: Bytes, b: Bytes) -> bool {
    for i in irange(0, min2(a.n, b.n)) { if a.d[i] != b.d[i] { return a.d[i] < b.d[i] } }
    return a.n < b.n
}

fn file_row(s: Service, state: int, path: Bytes) -> int {
    for r in irange(0, s.files.n) {
        if tb(s.files, r, 0) == state { if st_is(s.st, tb(s.files, r, SF_PATH()), path) { return r } }
    }
    return 0 - 1
}

fn file_put(mut s: Service, state: int, path: Bytes, text: Bytes) -> int {
    mut r = file_row(s, state, path)
    if r < 0 {
        r = tb_row(s.files, state)
        tb_set(s.files, r, SF_PATH(), st_of(s.st, path))
    } else { st_free(s.st, tb(s.files, r, SF_WORDS())) }
    tb_set(s.files, r, SF_WORDS(), st_of(s.st, text))
    tb_set(s.files, r, SF_FRESH(), 0)
    return r
}

// A file from the server (F: path, zero, text), one that has gone (G: path), or an older version (O)
fn svc_source(mut v: Worker, kind: int) {
    mut z = 0
    while z < v.b.n && v.b.d[z] != 0 { z += 1 }
    mut path = bytes_new(z + 1)
    put_slice(path, v.b.d, 0, z)
    mut state = 1
    if kind == 79 { state = 3 }
    if run_is(path.d, 0, path.n, "mcp:") { state = 4 }
    if kind == 71 {
        let r = file_row(v.svc, state, path)
        if r >= 0 { st_free(v.svc.st, tb(v.svc.files, r, SF_PATH())) ; st_free(v.svc.st, tb(v.svc.files, r, SF_WORDS())) ; tb_drop(v.svc.files, r) }
        return
    }
    mut text = bytes_new(max2(v.b.n - z, 1))
    if z < v.b.n { put_slice(text, v.b.d, z + 1, v.b.n - z - 1) }
    file_put(v.svc, state, path, text)
}

// Reads the texts that are new. All files go through the lexer before the first is parsed
fn svc_ready(mut v: Worker) { files_read(v.svc) }
fn files_read(mut s: Service) {
    mut some = false
    for r in irange(0, s.files.n) {
        if tb(s.files, r, 0) != 0 && tb(s.files, r, SF_FRESH()) == 0 { some = true }
    }
    if !some { return }
    // Messages of the old texts would stay behind
    diags_drop(s.f, 0)
    for r in irange(0, s.files.n) { if tb(s.files, r, 0) == 1 { tb_set(s.files, r, SF_FRESH(), 0) } }
    mut text = bytes_new(4096)
    mut path = bytes_new(128)
    for r in irange(0, s.files.n) {
        if tb(s.files, r, 0) != 0 && tb(s.files, r, SF_FRESH()) == 0 {
            text.n = 0
            path.n = 0
            st_get(s.st, tb(s.files, r, SF_WORDS()), text)
            st_get(s.st, tb(s.files, r, SF_PATH()), path)
            // The module mcp.NAME
            if tb(s.files, r, 0) == 4 { path.d[3] = 47 ; put_str(path, ".rush") }
            let name = name_of(s.f.nm, path.d, 0, path.n)
            let file = file_add(s.f, name, text)
            lex_file(s.f, s.x, file)
            tb_set(s.files, r, SF_FILE(), file + 1)
        }
    }
    for r in irange(0, s.files.n) {
        if tb(s.files, r, 0) != 0 && tb(s.files, r, SF_FRESH()) == 0 {
            tb_set(s.files, r, SF_LIST(), parse_file(s.f, s.p, tb(s.files, r, SF_FILE()) - 1))
            tb_set(s.files, r, SF_FRESH(), 1)
        }
    }
}

// ---- names ------------------------------------------------------------------------------------------------
// Does the project keep its modules in files that end with .r?
fn svc_dotr(s: Service) -> bool {
    mut name = bytes_new(8)
    put_str(name, "main.r")
    return file_row(s, 1, name) >= 0
}

// A module of the project as a path: shop.bank is shop/bank.rush, or shop/bank.r when that is there
fn svc_path(s: Service, name: Bytes) -> Bytes {
    mut p = bytes_new(name.n + 8)
    for i in irange(0, name.n) { put(p, if name.d[i] == 46 { 47 } else { name.d[i] }) }
    put_str(p, ".r")
    if file_row(s, 1, p) < 0 { put_str(p, "ush") }
    return p
}

// geo/mesh.rush is the module geo.mesh; std/fs.rush is fs
fn put_home(s: Service, r: int, mut o: Bytes) {
    mut p = bytes_new(128)
    st_get(s.st, tb(s.files, r, SF_PATH()), p)
    mut from = 0
    if run_is(p.d, 0, p.n, "std/") || run_is(p.d, 0, p.n, "mcp:") || run_is(p.d, 0, p.n, "src/") { from = 4 }
    mut z = p.n
    z = p.n - source_end(p.d, 0, p.n)
    if tb(s.files, r, 0) == 4 { put_str(o, "mcp.") }
    for i in irange(from, z) { if p.d[i] == 47 { put(o, 46) } else { put(o, p.d[i]) } }
}

// module.Type.name of a declaration; own: the declaration it stands in, 0 = none
fn put_def(s: Service, r: int, own: int, d: int, mut o: Bytes) {
    let kind = s.f.ast.k.d[d]
    put_home(s, r, o)
    if own != 0 { put(o, 46) ; put_type_name(s, own, o) }
    if kind == D_IMPL() { put(o, 46) ; put_type_name(s, d, o) ; return }
    put(o, 46)
    if kind == D_TEST() || kind == D_BENCH() { put_str(o, "test ") }
    put_name(o, s.f.nm, s.f.ast.b.d[d])
}

// The name of a structure, or of the type of an impl
fn put_type_name(s: Service, d: int, mut o: Bytes) {
    if s.f.ast.k.d[d] != D_IMPL() { put_name(o, s.f.nm, s.f.ast.b.d[d]) ; return }
    let y = dec(s.f.ast, d, R_SELF())
    mut z = s.f.ast.at.d[y]
    while z < s.f.ast.to.d[y] && (word_sign(s.f.src.text.d[z]) || s.f.src.text.d[z] == 46) { put(o, s.f.src.text.d[z]) ; z += 1 }
}

// The next declaration of all files, with those inside of types and impls. it: 0 row, 1 place in the list, 2 place inside, then the
// result: 3 row, 4 declaration around, 5 declaration
fn walk_start(mut it: Ints) { ints_fill(it, 6, 0) }
fn walk_next(s: Service, mut it: Ints) -> bool {
    while it.d[0] < s.files.n {
        let r = it.d[0]
        let list = tb(s.files, r, SF_LIST())
        if tb(s.files, r, 0) == 0 || tb(s.files, r, SF_FRESH()) == 0 || it.d[1] >= list_len(s.f.ast, list) { it.d[0] += 1 ; it.d[1] = 0 ; it.d[2] = 0 ; continue }
        let d = list_at(s.f.ast, list, it.d[1])
        let kind = s.f.ast.k.d[d]
        it.d[3] = r
        if it.d[2] == 0 {
            it.d[4] = 0
            it.d[5] = d
            if kind == D_STRUCT() || kind == D_ENUM() || kind == D_TRAIT() || kind == D_IMPL() { it.d[2] = 1 } else { it.d[1] += 1 }
            if kind >= D_FN() && kind <= D_BENCH() && kind != D_IMPL() { return true }
            continue
        }
        let inside = dec(s.f.ast, d, R_ITEMS())
        if it.d[2] > list_len(s.f.ast, inside) { it.d[1] += 1 ; it.d[2] = 0 ; continue }
        let m = list_at(s.f.ast, inside, it.d[2] - 1)
        it.d[2] += 1
        if s.f.ast.k.d[m] == D_FN() || s.f.ast.k.d[m] == D_CONST() { it.d[4] = d ; it.d[5] = m ; return true }
    }
    return false
}

// The definition with this name, written with as many parts in front as wanted: `area`, `Mesh.area`, `geo.Mesh.area`. state: 0 = every
// file of project and library. it gets row, around, definition as in walk_next. Result: how many fit; their names go to `near`
fn def_find(s: Service, name: Bytes, state: int, mut it: Ints, mut near: Bytes) -> int {
    mut w = ints_new(8)
    walk_start(w)
    mut n = 0
    mut t = bytes_new(128)
    ints_fill(it, 6, 0)
    while walk_next(s, w) {
        let st = tb(s.files, w.d[3], 0)
        if (state == 0 && st != 3) || st == state {
            t.n = 0
            put_def(s, w.d[3], w.d[4], w.d[5], t)
            if tail_is(t, name) {
                n += 1
                if n == 1 { for i in irange(0, 6) { it.d[i] = w.d[i] } }
                if n <= 8 { if near.n > 0 { put_str(near, ", ") } ; put_slice(near, t.d, 0, t.n) }
            }
        }
    }
    return n
}

// Is b the end of a, beginning at a whole name?
fn tail_is(a: Bytes, b: Bytes) -> bool {
    if b.n == 0 || a.n < b.n { return false }
    if a.n > b.n { if a.d[a.n - b.n - 1] != 46 { return false } }
    return same_run(a.d, a.n - b.n, b.d, 0, b.n)
}

// ---- texts of definitions -------------------------------------------------------------------------------------
// The text from at to `to` on one line, cut at `most`
fn put_flat(s: Service, at: int, to: int, most: int, mut o: Bytes) {
    let base = o.n
    mut space = false
    for i in irange(at, to) {
        let c = s.f.src.text.d[i]
        if c <= 32 { space = o.n > base } else {
            if space { put(o, 32) }
            space = false
            put(o, c)
        }
        if o.n - base > most { o.n = base + cut_at(o.d, base, o.n - base, most) ; put_str(o, " ...") ; return }
    }
}

fn put_sig(s: Service, own: int, d: int, mut o: Bytes) {
    let kind = s.f.ast.k.d[d]
    let at = s.f.ast.at.d[d]
    if kind == D_FN() || kind == D_TRAIT() {
        if own != 0 { put_type_name(s, own, o) ; put_str(o, ": ") }
        put_flat(s, at, max2(dec(s.f.ast, d, R_HEAD_TO()), at), 600, o)
        return
    }
    if kind == D_TEST() || kind == D_BENCH() { put_str(o, "test ") ; put(o, 34) ; put_name(o, s.f.nm, s.f.ast.b.d[d]) ; put(o, 34) ; return }
    put_flat(s, at, s.f.ast.to.d[d], 600, o)
}

// The documentation without its slashes; first: only the first sentence
fn put_doc(s: Service, d: int, first: bool, mut o: Bytes) {
    let at = dec(s.f.ast, d, R_DOC())
    let to = dec(s.f.ast, d, R_DOC() + 1)
    if to <= at { return }
    mut i = at
    let base = o.n
    while i < to {
        while i < to && (s.f.src.text.d[i] <= 32 || s.f.src.text.d[i] == 47) { i += 1 }
        let from = i
        while i < to && s.f.src.text.d[i] != 10 { i += 1 }
        if first && i == from { return }
        if o.n > base && i > from { put(o, 32) }
        put_slice(o, s.f.src.text.d, from, i - from)
        if o.n - base > 400 { o.n = base + cut_at(o.d, base, o.n - base, 400) ; return }
        if first && o.n > base { if o.d[o.n - 1] == 46 { return } }
    }
}

// Where a definition begins with its documentation
fn def_start(s: Service, d: int) -> int {
    let at = dec(s.f.ast, d, R_DOC())
    if dec(s.f.ast, d, R_DOC() + 1) > at { return at }
    return s.f.ast.at.d[d]
}

fn put_spot(s: Service, at: int, mut o: Bytes) { put_place(o, s.f, at, 0 - 1) }

fn text_hash(d: u8_buf, at: int, to: int, mut o: Bytes) {
    mut h = 146959810393466
    for i in irange(at, to) { h = ((h ^ d[i]) * 16777619) & 281474976710655 }
    put_hex(o, h, 12)
}

// ---- search ----------------------------------------------------------------------------------------------------------
fn svc_search(mut v: Worker, args: int) {
    svc_ready(v)
    mut query = bytes_new(128)
    js_text(v.j, js_get(v.j, args, "query"), query)
    let limit = min2(max2(js_int(v.j, js_get(v.j, args, "limit"), 8), 1), 50)
    let where_ = js_get(v.j, args, "scope")
    let detail = js_get(v.j, args, "detail")
    mut state = 0
    if js_is(v.j, where_, "std") { state = 2 }
    if js_is(v.j, where_, "project") { state = 1 }
    if js_is(v.j, where_, "mcp") { state = 4 }
    let docs = js_is(v.j, where_, "docs")
    // Hits as rows of score, row, around, definition; the best first
    mut hits = ints_new(256)
    if !docs { search_defs(v.svc, query, state, hits) }
    let dev = js_is(v.j, where_, "dev")
    if dev || state == 2 || (state == 0 && !docs) { known_search(v.svc.kn, query, dev, hits) ; hits_once(v.svc.kn, hits) }
    mut chapters = ints_new(16)
    if docs || state == 0 { search_book(v.svc, query, chapters) }
    hits_cut(hits)
    let n = hits.n / 4
    let shown = min2(n, limit)
    j_obj(v.o)
    j_key(v.o, "hits")
    j_arr(v.o)
    mut texts = bytes_new(256)
    j_arr(texts)
    for k in irange(0, min2(chapters.n / 2, 4)) { hit_book(v.svc, chapters.d[k * 2], chapters.d[k * 2 + 1], v.o) }
    for i in irange(0, shown) {
        mut best = i
        for k in irange(i + 1, n) { if hits.d[k * 4] > hits.d[best * 4] { best = k } }
        for c in irange(0, 4) { let t = hits.d[i * 4 + c] ; hits.d[i * 4 + c] = hits.d[best * 4 + c] ; hits.d[best * 4 + c] = t }
        if hits.d[i * 4 + 1] < 0 { known_hit(v, hits.d[i * 4 + 3], detail, texts) } else { search_hit(v, hits.d[i * 4 + 1], hits.d[i * 4 + 2], hits.d[i * 4 + 3], detail, texts) }
    }
    j_shut(v.o)
    j_shut(texts)
    j_kint(v.o, "more", n - shown)
    j_key(v.o, "texts")
    put_slice(v.o, texts.d, 0, texts.n)
    if n == 0 && chapters.n == 0 { j_kstr(v.o, "note", "Nothing has this name. Try a part of it, a type like `([f32]) -> f32`, or words for what it should do.") }
    j_end(v.o)
}

fn search_hit(mut v: Worker, r: int, own: int, d: int, detail: int, mut texts: Bytes) {
    let kind = v.svc.f.ast.k.d[d]
    let foreign = tb(v.svc.files, r, 0) == 4
    mut t = bytes_new(256)
    j_obj(v.o)
    put_def(v.svc, r, own, d, t)
    j_kall(v.o, "name", t)
    j_key(v.o, "kind")
    if kind == D_FN() { if foreign { j_str(v.o, "tool") } else { j_str(v.o, "fn") } } else {
        if kind == D_CONST() || kind == D_STATIC() { j_str(v.o, "const") } else { if kind == D_TEST() || kind == D_BENCH() { j_str(v.o, "test") } else { j_str(v.o, "type") } }
    }
    mut sig = bytes_new(256)
    put_sig(v.svc, own, d, sig)
    j_kall(v.o, "sig", sig)
    mut at = bytes_new(128)
    put_spot(v.svc, v.svc.f.ast.at.d[d], at)
    j_kall(v.o, "at", at)
    let deep = !js_is(v.j, detail, "sig") && detail >= 0
    if deep || foreign {
        mut doc = bytes_new(256)
        put_doc(v.svc, d, !deep, doc)
        // What a foreign server says about its tools is a quotation, not our documentation
        if doc.n > 0 && foreign {
            j_kall(v.o, "quote", doc)
            mut who = bytes_new(32)
            put_home(v.svc, r, who)
            j_kall(v.o, "from", who)
        } else { if doc.n > 0 { j_kall(v.o, "doc", doc) } }
    }
    if js_is(v.j, detail, "body") {
        mut uri = bytes_new(128)
        put_str(uri, "rush://def/") ; put_slice(uri, t.d, 0, t.n)
        for i in irange(0, uri.n) { if uri.d[i] <= 32 || uri.d[i] >= 127 || uri.d[i] == 34 { uri.d[i] = 95 } }
        j_kall(v.o, "src", uri)
        let from = def_start(v.svc, d)
        mut h = bytes_new(16)
        text_hash(v.svc.f.src.text.d, from, v.svc.f.ast.to.d[d], h)
        j_kall(v.o, "hash", h)
        j_obj(texts)
        j_kall(texts, "uri", uri)
        j_key(texts, "text")
        j_bytes(texts, v.svc.f.src.text.d, from, v.svc.f.ast.to.d[d] - from)
        j_end(texts)
    }
    if js_is(v.j, detail, "refs") { put_refs(v.svc, v.svc.f.ast.b.d[d], 100, v.o) }
    j_end(v.o)
}

// Hits that are much worse than the best one only take room: the list ends where the points drop
fn hits_cut(mut hits: Ints) {
    mut best = 0
    for i in irange(0, hits.n / 4) { best = max2(best, hits.d[i * 4] >> 3) }
    mut to = 0
    for i in irange(0, hits.n / 4) {
        if (hits.d[i * 4] >> 3) * 4 < best * 3 { continue }
        for c in irange(0, 4) { hits.d[to * 4 + c] = hits.d[i * 4 + c] }
        to += 1
    }
    hits.n = to * 4
}

// A declaration of the library: its line of documentation is short, so it always comes along
// What a run can do a List can do as well: a function that both declare with the same words is one hit, that of the run
fn hits_once(k: Known, mut hits: Ints) {
    mut to = 0
    for i in irange(0, hits.n / 4) {
        mut twice = false
        let a = hits.d[i * 4 + 3]
        if hits.d[i * 4 + 1] < 0 {
            if text_is(k, a, "List") { for j in irange(0, hits.n / 4) { if hits.d[j * 4 + 1] < 0 && !twice { twice = text_is(k, hits.d[j * 4 + 3], "[T]") && same_words(k, a, hits.d[j * 4 + 3]) } } }
        }
        if twice { hits.d[i * 4] = 0 - 1 }
    }
    for i in irange(0, hits.n / 4) {
        if hits.d[i * 4] < 0 { continue }
        for c in irange(0, 4) { hits.d[to * 4 + c] = hits.d[i * 4 + c] }
        to += 1
    }
    hits.n = to * 4
}
fn text_is(k: Known, i: int, owner: str) -> bool {
    mut t = bytes_new(32)
    put_known_name(k, i, t)
    return run_is(t.d, 0, t.n, owner) && t.n > len(owner) && t.d[min2(len(owner), t.n - 1)] == 46
}
fn same_words(k: Known, a: int, b: int) -> bool {
    mut x = bytes_new(128)
    mut y = bytes_new(128)
    put_known_sig(k, a, x)
    put_known_sig(k, b, y)
    mut p = 0
    mut q = 0
    while p + 1 < x.n && !(x.d[p] == 58 && x.d[p + 1] == 32) { p += 1 }
    while q + 1 < y.n && !(y.d[q] == 58 && y.d[q + 1] == 32) { q += 1 }
    return x.n - p == y.n - q && same_run(x.d, p, y.d, q, x.n - p)
}

fn known_hit(mut v: Worker, i: int, detail: int, mut texts: Bytes) {
    mut o = bytes_new(512)
    let k = v.svc.kn
    j_obj(o)
    mut t = bytes_new(128)
    put_known_name(k, i, t)
    j_kall(o, "name", t)
    let kind = kn(k, i, KN_KIND()) & 15
    j_key(o, "kind")
    if kind == 1 { j_str(o, "fn") } else { if kind == 2 { j_str(o, "type") } else { j_str(o, "const") } }
    t.n = 0
    put_known_sig(k, i, t)
    j_kall(o, "sig", t)
    t.n = 0
    put_known_doc(k, i, t)
    let body = js_is(v.j, detail, "body")
    let d = if body || (t.n == 0 && v.svc.w.real) { lib_find(v.svc, k, i) } else { 0 }
    if t.n == 0 && d != 0 { put_doc(v.svc, d, true, t) }
    if t.n > 0 { j_kall(o, "doc", t) }
    if body && d != 0 {
        mut name = bytes_new(64)
        mut uri = bytes_new(128)
        put_known_name(k, i, name)
        put_str(uri, "rush://def/") ; put_slice(uri, name.d, 0, name.n)
        for c in irange(0, uri.n) { if uri.d[c] <= 32 || uri.d[c] >= 127 || uri.d[c] == 34 { uri.d[c] = 95 } }
        j_kall(o, "src", uri)
        let from = def_start(v.svc, d)
        j_obj(texts)
        j_kall(texts, "uri", uri)
        j_key(texts, "text")
        j_bytes(texts, v.svc.f.src.text.d, from, v.svc.f.ast.to.d[d] - from)
        j_end(texts)
    }
    j_end(o)
    j_raw(v.o, o.d, 0, o.n)
}

// The declaration in the text of the library, 0 = it is not found. A function of a type stands in an impl of this type or in a trait
fn lib_find(s: Service, k: Known, i: int) -> int {
    let kind = kn(k, i, KN_KIND()) & 15
    let name = kn(k, i, KN_NAME())
    let size = kn(k, i, KN_NAME() + 1) - name
    let own = kn(k, i, KN_OWN())
    let owns = kn(k, i, KN_OWN() + 1) - own
    let m = kn(k, i, KN_MOD()) * KN_WIDE()
    if s.w.job.lib < 1 { return 0 }
    let end = s.f.src.starts.d[min2(s.w.job.lib, s.f.src.starts.n - 1)]
    mut best = 0
    for n in irange(1, s.f.ast.k.n) {
        let q = s.f.ast.k.d[n]
        if q < D_FN() || q > D_BENCH() || s.f.ast.at.d[n] >= end { continue }
        if kind == 1 && q != D_FN() || kind == 2 && q != D_STRUCT() && q != D_ENUM() && q != D_TRAIT() && q != D_ALIAS() || kind == 3 && q != D_CONST() { continue }
        let id = s.f.ast.b.d[n]
        if id <= 0 { continue }
        if s.f.nm.size.d[id] != size { continue }
        if !same_run(s.f.nm.text.d, s.f.nm.start.d[id], k.text.d, name, size) { continue }
        // The place: the innermost impl or trait around it, and the name of the file
        mut around = 0
        for a in irange(1, s.f.ast.k.n) {
            let w = s.f.ast.k.d[a]
            if (w == D_IMPL() || w == D_TRAIT() || w == D_STRUCT() || w == D_ENUM()) && a != n && s.f.ast.at.d[a] < s.f.ast.at.d[n] && s.f.ast.to.d[a] >= s.f.ast.to.d[n] { around = a }
        }
        mut score = 1
        if owns == 0 && around != 0 || owns > 0 && around == 0 { continue }
        if owns > 0 {
            let body = s.f.ast.at.d[around]
            for p in irange(body, min2(body + 200, s.f.ast.to.d[around])) {
                if s.f.src.text.d[p] == 123 { break }
                if run_same(s.f.src.text.d, p, k.text.d, own, owns) && !word_sign(s.f.src.text.d[p + owns]) { score = 3 ; break }
            }
        }
        mut path = bytes_new(64)
        put_name(path, s.f.nm, s.f.src.names.d[file_of(s.f, s.f.ast.at.d[n])])
        let mod = k.mod.d[m]
        let mods = k.mod.d[m + 1] - mod
        for c in irange(0, path.n - mods + 1) { if same_run(path.d, c, k.text.d, mod, mods) { score += 1 ; break } }
        if owns > 0 && score < 3 && (kn(k, i, KN_KIND()) & 16) == 0 { continue }
        if best == 0 { best = n * 8 + score } else if score > (best & 7) { best = n * 8 + score }
    }
    return best >> 3
}
fn run_same(a: u8_buf, p: int, b: u8_buf, q: int, n: int) -> bool {
    for i in irange(0, n) { if a[p + i] != b[q + i] { return false } }
    return true
}

// Every place where a name stands, with the line
fn put_refs(s: Service, name: int, most: int, mut o: Bytes) {
    j_key(o, "refs")
    j_arr(o)
    mut n = 0
    for i in irange(0, s.f.src.tk.n) {
        if s.f.src.tk.d[i] == TK_NAME() && s.f.src.tv.d[i] == name && n < most {
            let at = s.f.src.ts.d[i]
            if file_live(s, file_of(s.f, at)) {
                mut t = bytes_new(160)
                put_spot(s, at, t)
                put_str(t, " ")
                let from = s.f.src.lines.d[line_row(s.f, at)]
                mut z = from
                while s.f.src.text.d[z] != 10 && s.f.src.text.d[z] != 0 { z += 1 }
                put_flat(s, from, z, 120, t)
                j_all(o, t)
                n += 1
            }
        }
    }
    j_shut(o)
}

// Does the file still belong to the project or the library?
fn file_live(s: Service, file: int) -> bool {
    for r in irange(0, s.files.n) {
        if tb(s.files, r, SF_FILE()) == file + 1 && (tb(s.files, r, 0) == 1 || tb(s.files, r, 0) == 2) { return true }
    }
    return false
}

fn search_defs(s: Service, query: Bytes, state: int, mut hits: Ints) {
    mut w = ints_new(8)
    mut t = bytes_new(128)
    mut sig = bytes_new(256)
    walk_start(w)
    while walk_next(s, w) && hits.n < 40000 {
        let st = tb(s.files, w.d[3], 0)
        if st == 3 || (state != 0 && st != state) { continue }
        t.n = 0
        sig.n = 0
        put_def(s, w.d[3], w.d[4], w.d[5], t)
        put_sig(s, w.d[4], w.d[5], sig)
        put_str(sig, " ")
        put_doc(s, w.d[5], false, sig)
        let score = search_score(t, sig, query)
        if score > 0 {
            ints_push(hits, score * 8 + (2 - b2i(st == 2)) + b2i(s.f.ast.k.d[w.d[5]] == D_FN()))
            ints_push(hits, w.d[3])
            ints_push(hits, w.d[4])
            ints_push(hits, w.d[5])
        }
    }
}

// The best score of the parts of a query between ` | `
fn search_score(name: Bytes, text: Bytes, query: Bytes) -> int {
    mut best = 0
    mut from = 0
    for i in irange(0, query.n + 1) {
        mut ends = i == query.n
        if !ends { ends = query.d[i] == 124 }
        if ends {
            mut a = from
            mut z = i
            while a < z && query.d[a] <= 32 { a += 1 }
            while z > a && query.d[z - 1] <= 32 { z -= 1 }
            if z > a { best = max2(best, score_one(name, text, query, a, z)) }
            from = i + 1
        }
    }
    return best
}

fn score_one(name: Bytes, text: Bytes, q: Bytes, a: int, z: int) -> int {
    mut last = name.n
    while last > 0 && name.d[last - 1] != 46 { last -= 1 }
    if name.n - last == z - a || name.n == z - a { if low_run(name, name.n - (z - a), q, a, z - a) { return 100 } }
    if name.n > z - a { if name.d[name.n - (z - a) - 1] == 46 && low_run(name, name.n - (z - a), q, a, z - a) { return 98 } }
    if name.n - last > z - a { if low_run(name, last, q, a, z - a) { return 80 } }
    if low_find(name, last, q, a, z) { return 60 }
    // A type: all of it has to stand in the signature
    if q.d[a] == 40 { if low_find(text, 0, q, a, z) { return 50 } ; return 0 }
    // Words: each that is found counts
    mut words = 0
    mut found = 0
    mut i = a
    while i < z {
        mut k = i
        while k < z && word_sign(q.d[k]) { k += 1 }
        if k - i > 1 {
            words += 1
            if low_find(name, 0, q, i, k) { found += 2 } else { if low_find(text, 0, q, i, k) { found += 1 } }
        }
        i = k + 1
    }
    if words == 0 || found < words { return 0 }
    return 10 + found * 20 / words
}
fn low_run(a: Bytes, p: int, b: Bytes, q: int, n: int) -> bool {
    if p < 0 || p + n > a.n { return false }
    for i in irange(0, n) { if low(a.d[p + i]) != low(b.d[q + i]) { return false } }
    return true
}
fn low_find(a: Bytes, from: int, b: Bytes, q: int, z: int) -> bool {
    let c = low(b.d[q])
    for i in irange(from, a.n - (z - q) + 1) { if low(a.d[i]) == c { if low_run(a, i, b, q, z - q) { return true } } }
    return false
}

fn is_code(name: Bytes) -> bool { return name.n == 5 && name.d[0] == 69 && is_num(name.d[1]) }
// Is one of the queries (between bars) made of words that stand in front of the colon of this heading?
fn book_words(b: Bytes, at: int, q: Bytes) -> bool {
    mut z = at
    while z < b.n && b.d[z] != 58 && b.d[z] != 10 { z += 1 }
    if z >= b.n || b.d[z] != 58 { return false }
    mut words = 0
    mut fits = true
    mut p = 0
    while p <= q.n {
        if p == q.n || q.d[p] == 124 { if words > 0 && fits { return true } ; words = 0 ; fits = true ; p += 1 ; continue }
        if !word_sign(q.d[p]) { p += 1 ; continue }
        mut e = p
        while e < q.n && word_sign(q.d[e]) { e += 1 }
        mut there = false
        for i in irange(at, z - (e - p) + 1) {
            if (i == at || b.d[i - 1] == 32) && low_run(b, i, q, p, e - p) && !word_sign(b.d[i + e - p]) { there = true ; break }
        }
        words += 1
        // `fn` alone is no question
        if !there || (words == 1 && e - p == 2 && e == q.n) { fits = false }
        p = e
    }
    return false
}

// Chapters of the books of messages and of the language whose number, title or text fits
fn search_book(s: Service, query: Bytes, mut out: Ints) {
    mut from = 0 - 1
    mut t = bytes_new(1024)
    mut name = bytes_new(64)
    for i in irange(0, s.book.n + 1) {
        mut head = i == s.book.n
        if !head && (i == 0 || s.book.d[max2(i - 1, 0)] == 10) { head = run_is(s.book.d, i, s.book.n, "## ") }
        if head {
            if from >= 0 && out.n < 16 {
                t.n = 0
                name.n = 0
                put_slice(t, s.book.d, from, i - from)
                mut z = from + 3
                while z < i && word_sign(s.book.d[z]) { put(name, s.book.d[z]) ; z += 1 }
                if book_words(s.book, from + 3, query) || (is_code(name) && search_score(name, t, query) >= 60) { ints_push(out, from) ; ints_push(out, i) }
            }
            from = i
        }
    }
}
fn hit_book(s: Service, from: int, to: int, mut o: Bytes) {
    mut z = from + 3
    while z < to && word_sign(s.book.d[z]) { z += 1 }
    mut e = z
    while e < to && s.book.d[e] != 10 { e += 1 }
    j_obj(o)
    j_key(o, "name") ; j_bytes(o, s.book.d, from + 3, z - from - 3)
    j_kstr(o, "kind", if s.book.d[from + 3] == 69 && is_num(s.book.d[from + 4]) { "diag" } else { "doc" })
    j_key(o, "sig") ; j_bytes(o, s.book.d, min2(z + 1, e), max2(e - z - 1, 0))
    j_key(o, "doc") ; j_bytes(o, s.book.d, min2(e + 1, to), cut_at(s.book.d, min2(e + 1, to), max2(to - e - 1, 0), 1500))
    j_end(o)
}

// ---- resources ----------------------------------------------------------------------------------------------------------
fn svc_doc(mut v: Worker, args: int) {
    svc_ready(v)
    mut uri = bytes_new(128)
    js_text(v.j, js_get(v.j, args, "uri"), uri)
    mut name = bytes_new(128)
    mut o = bytes_new(4096)
    if run_is(uri.d, 0, uri.n, "rush://def/") {
        put_slice(name, uri.d, 11, uri.n - 11)
        mut it = ints_new(8)
        mut near = bytes_new(128)
        if def_find(v.svc, name, 0, it, near) > 0 {
            let d = it.d[5]
            let from = def_start(v.svc, d)
            put_slice(o, v.svc.f.src.text.d, from, v.svc.f.ast.to.d[d] - from)
        }
    }
    if run_is(uri.d, 0, uri.n, "rush://std/") {
        put_slice(name, uri.d, 11, uri.n - 11)
        put_known_module(v.svc.kn, name, o)
    }
    j_obj(v.o)
    if o.n > 0 { j_kall(v.o, "text", o) }
    j_kstr(v.o, "kind", "doc")
    j_end(v.o)
}


