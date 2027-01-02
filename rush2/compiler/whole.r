// The compiler behind the service: from the text of a cell, a draft or the project to messages with types and to a program that runs in this
// process. The front end is used up by one compilation; a new one with the library costs about 50 ms, so the first process
// prepares one and its forks have it at once.

// real: the library is inside of this program. on: the text in hand has our additions. testing: what a test asserts is found out by running it. called: 1 = the text of a cell calls its `main`. job: the texts of the library. used: the front end has seen a program. trans: what was added to the text of a cell, as triples like those of
// a repair; edits: scratch. old: declarations of earlier cells of the session.
// clean: the text without our additions. vars, next, kept, drop, tail, end: vars.r; next: number of the next variable
// pure, read: the front end as it is when the library has been read and nothing else; resting: it is the one in hand
struct Whole { pure: Front, read: bool, resting: bool, real: bool, on: bool, job: Job, warm: Warm, used: bool, testing: bool, blamed: bool, called: int, trans: Ints, old: Bytes, clean: Bytes,
               vars: Bytes, next: int, kept: Bytes, drop: Bytes, told: Bytes, newer: Bytes, lost: bool, tail: int, end: int, mine: int }

fn whole_new() -> Whole {
    return Whole { pure: front_new(), read: false, resting: false, real: false, on: false, job: job_new(), warm: warm_new(), used: false, testing: false, blamed: false, called: 0, trans: ints_new(16), old: bytes_new(1024), clean: bytes_new(1024),
                   vars: bytes_new(256), next: 0, kept: bytes_new(256), drop: bytes_new(64), told: bytes_new(64), newer: bytes_new(64), lost: false, tail: 0, end: 0, mine: 0 }
}

// ---- the front end -----------------------------------------------------------------------------------------------------------
// A front end that knows the library and nothing else
fn whole_begin(mut s: Service) {
    if !s.w.read {
        s.f = front_keyed(s.seed)
        whole_fill(s)
        s.w.pure = s.f
        s.w.read = true
    }
    // A copy (tools/front_copy.py) takes a tenth of the time of reading the library
    s.f = copy_of_Front(s.w.pure)
    s.w.resting = false
    s.x = lexer_new(s.f)
    s.p = parser_new(s.f)
    whole_fresh(s)
}
// Nobody compiles in this process for a while: its front end goes, what is left is the one that all share
fn whole_rest(mut v: Worker) {
    // resting: s.f is the shared one, which must stay
    if !v.svc.w.resting { release_Front(v.svc.w.job.h, v.svc.f) }
    v.svc.w.resting = true
    v.svc.f = v.svc.w.pure
    v.svc.x = lexer_new(v.svc.f)
    v.svc.p = parser_new(v.svc.f)
    v.svc.w.used = true
}
fn whole_fresh(mut s: Service) {
    s.p.own = s.w.job.lib
    for r in irange(0, s.files.n) { if tb(s.files, r, 0) != 0 { tb_set(s.files, r, SF_FRESH(), 0) } }
    s.w.used = false
}
fn whole_fill(mut s: Service) {
    s.f.va.lenient = 1
    s.x = lexer_new(s.f)
    s.p = parser_new(s.f)
    job_read(s.w.job, s.f, s.x, s.p, 0, s.w.job.lib)
    collect(s.f)
    diags_drop(s.f, 0)
    whole_fresh(s)
}

fn text_number(b: Bytes) -> int {
    mut n = 0
    for i in irange(0, min2(b.n, 18)) { if is_num(b.d[i]) { n = n * 10 + b.d[i] - 48 } }
    return n
}

// most: bytes a cell may take; the runtime of the program holds it by itself, the server looks from outside as well
fn whole_library(mut v: Worker, home: Bytes, most: int) -> bool {
    mut none = bytes_new(8)
    if !job_library(v.svc.w.job, none, true) { return false }
    // The modules of the toolchain exist only in cells
    cell_module(v, home, "std/dev.rush")
    cell_module(v, home, "std/dev/session.rush")
    cell_module(v, home, "std/dev/mcp.rush")
    v.svc.w.job.lib = v.svc.w.job.nfrom.n
    whole_ready(v.svc, most)
    whole_rest(v)
    return true
}
fn cell_module(mut v: Worker, home: Bytes, name: str) {
    mut path = bytes_new(256)
    mut own = bytes_new(32)
    mut text = bytes_new(4096)
    put_slice(path, home.d, 0, home.n) ; put_str(path, "/agent/cell/") ; put_str(path, name)
    put_str(own, name)
    svc_read(v, path, text)
    if text.n > 0 { job_file(v.svc.w.job, own, text) }
}
fn whole_ready(mut s: Service, most: int) {
    s.w.real = true
    // The runtime asks the system what machine this is; behind the lock it gets no answer
    host_c(s.w.job.h, "rt_threads", 0, 0, 0, 0)
    host_c(s.w.job.h, "rt_memory_limit", max2(most, 67108864), 0, 0, 0)
    whole_begin(s)
}

// Types, effects and proofs of the project and of the text that was parsed last (list; file -1 = only the project). The result: its
// declarations, which are others when lengths in types had to be computed first and everything was read once more
fn whole_check(mut s: Service, list: int, file: int, cell: bool) -> int {
    mut now = list
    for turn in irange(0, 4) {
        whole_types(s, now, if turn == 0 { file } else if file < 0 { file } else { s.file }, cell)
        if !lens_more(s.f) { break }
        mut name = bytes_new(64)
        if file >= 0 { put_name(name, s.f.nm, s.f.src.names.d[file]) }
        s.f = lens_front(s.f)
        whole_fill(s)
        files_read(s)
        if file >= 0 { now = code_parse(s, name, cell, false) }
    }
    whole_contracts(s.f, s.w.testing)
    return now
}

fn whole_contracts(mut f: Front, testing: bool) {
    if f.dg.errors.n > 0 { return }
    mut o = ob_new(f)
    for d in irange(1, f.de.kind.n) {
        let k2 = f.de.kind.d[d]
        if (k2 == D_FN() || !testing && (k2 == D_TEST() || k2 == D_BENCH())) && pkg_of(f, d) != 1 { prove_body(f, o, d) }
    }
    say_end(f)
}

fn whole_types(mut s: Service, list: int, file: int, cell: bool) {
    s.w.used = true
    mut own = bytes_new(64)
    if file >= 0 { put_name(own, s.f.nm, s.f.src.names.d[file]) }
    // A cell that names no module of the project does not suffer from its mistakes
    mut wanted = !s.w.on || s.w.clean.n == 0 || !cell
    for m in irange(0, s.files.n) {
        if tb(s.files, m, 0) != 1 && tb(s.files, m, 0) != 4 { continue }
        mut home = bytes_new(64)
        put_home(s, m, home)
        for z in irange(0, home.n) { if home.d[z] == 46 { home.n = z ; break } }
        if home.n > 0 { if text_names(s.code, home) { wanted = true } }
    }
    for r in irange(0, s.files.n) {
        let k = tb(s.files, r, 0)
        if !wanted { break }
        // A draft of a file stands for the file; modules of other servers have nobody who runs them yet
        if k == 4 || k == 1 && !st_is(s.st, tb(s.files, r, SF_PATH()), own) {
            ints_push(s.f.mods, tb(s.files, r, SF_LIST()))
            ints_push(s.f.modfile, tb(s.files, r, SF_FILE()) - 1)
        }
    }
    if file >= 0 { ints_push(s.f.mods, list) ; ints_push(s.f.modfile, file) }
    whole_validate(s.f)
}

fn whole_validate(mut f: Front) {
    collect(f)
    sig_all(f, 0)
    check_program(f, false)
    if f.dg.errors.n == 0 { sums_check(f) }
    if f.dg.errors.n == 0 { secret_check(f) }
    say_end(f)
}

// The certain repairs of the last check, carried back into the text without our additions. false: there was none
fn whole_repair(mut s: Service) -> bool {
    mut o = bytes_new(s.code.n + 64)
    if fixes_apply(s.f, s.file, 1, o) == 0 { return false }
    mut t = bytes_new(s.w.clean.n + 64)
    mut e = ints_new(16)
    mut p = 0
    mut shift = 0
    mut i = 0
    while i + 2 < s.f.dg.edits.n {
        let from = s.f.dg.edits.d[i]
        let to = s.f.dg.edits.d[i + 1]
        let size = s.f.dg.edits.d[i + 2]
        let a = place_before(s.w.trans, from)
        let z = max2(place_before(s.w.trans, to), a)
        // What was changed in our own additions has no place in the text of the author
        if a >= p && a <= s.w.clean.n && z - a <= to - from {
            put_slice(t, s.w.clean.d, p, a - p)
            put_slice(t, o.d, from + shift, size)
            ints_push(e, a) ; ints_push(e, z) ; ints_push(e, size)
            p = z
        }
        shift += size - (to - from)
        i += 3
    }
    if e.n == 0 { return false }
    put_slice(t, s.w.clean.d, p, s.w.clean.n - p)
    clean_back(s)
    s.f.dg.edits.n = 0
    for k in irange(0, e.n) { ints_push(s.f.dg.edits, e.d[k]) }
    code_change(s, t)
    return true
}

// ---- the text of a cell ---------------------------------------------------------------------------------------------------------
fn trans_put(mut w: Whole, mut o: Bytes, p: int, at: int, text: Bytes) -> int {
    put_slice(o, w.clean.d, p, at - p)
    ints_push(w.trans, at) ; ints_push(w.trans, at) ; ints_push(w.trans, text.n)
    put_slice(o, text.d, 0, text.n)
    return at
}

fn script_of(s: Service, list: int) -> int {
    mut script = 0
    for i in irange(0, list_len(s.f.ast, list)) {
        let d = list_at(s.f.ast, list, i)
        if s.f.ast.k.d[d] == D_FN() { if dec_has(s.f.ast, d, RF_SCRIPT()) { script = d } }
    }
    return script
}

// s.code becomes the text that is compiled: the value of the last expression is shown, declarations of earlier cells stand behind it
fn code_whole(mut s: Service, list: int, cell: bool) {
    s.w.clean.n = 0
    put_slice(s.w.clean, s.code.d, 0, s.code.n)
    s.w.trans.n = 0
    s.w.on = true
    if !cell { ints_push(s.maps, 0) ; return }
    mut o = bytes_new(s.code.n + s.w.old.n + 256)
    mut p = 0
    let base = s.f.src.starts.d[s.file]
    let script = script_of(s, list)
    s.w.kept.n = 0
    s.w.newer.n = 0
    s.w.lost = false
    if script == 0 { types_newer(s, list) }
    if script != 0 {
        let body = dec(s.f.ast, script, R_BODY())
        let last = s.f.ast.b.d[body]
        mut fresh = bytes_new(128)
        mut head = bytes_new(256)
        bound_all(s, body, fresh)
        types_newer(s, list)
        vars_put(s.w, fresh, head)
        // The first line may be `uses ...`: ours stands in front of the first statement, on its line
        if head.n > 0 { p = trans_put(s.w, o, p, s.f.ast.at.d[script] - base, head) }
        if last != 0 {
            mut t = bytes_new(32)
            put_str(t, "incell.show(")
            p = trans_put(s.w, o, p, s.f.ast.at.d[last] - base, t)
            t.n = 0
            put(t, 41)
            p = trans_put(s.w, o, p, s.f.ast.to.d[last] - base, t)
        }
    }
    mut tail = bytes_new(s.w.old.n + 16)
    put(tail, 10)
    s.w.tail = o.n + s.w.clean.n - p
    keep_put(s.w, tail)
    s.w.end = s.w.tail + tail.n
    // A `main` with a result: that is the value of the cell
    s.w.called = b2i(main_named(s))
    if script == 0 {
        mut none = ints_new(8)
        s.w.on = false
        let m = cell_main(s, list, none)
        s.w.on = true
        if m != 0 { if main_gives(s, m) { put_str(tail, "incell.show(main())") ; put(tail, 10) ; s.w.called = 1 } }
    }
    old_put(s, list, tail)
    trans_put(s.w, o, p, s.w.clean.n, tail)
    ints_push(s.maps, s.w.trans.n)
    for m in irange(0, s.w.trans.n) { ints_push(s.maps, s.w.trans.d[m]) }
    s.code.n = 0
    put_slice(s.code, o.d, 0, o.n)
}

// Has the function a result other than ()? `fn main() ! Error` has none
fn main_gives(s: Service, m: int) -> bool {
    let to = s.f.ast.at.d[dec(s.f.ast, m, R_BODY())]
    for i in irange(s.f.ast.at.d[m], to) { if run_is(s.f.src.text.d, i, to, "->") { return !run_is(s.f.src.text.d, i, to, "-> ()") } }
    return false
}

fn main_named(s: Service) -> bool {
    for i in irange(5, s.code.n - 4) { if run_is(s.code.d, i, s.code.n, "main(") && !run_is(s.code.d, i - 3, s.code.n, "fn ") && !word_sign(s.code.d[i - 1]) { return true } }
    return s.code.n > 4 && run_is(s.code.d, 0, s.code.n, "main(")
}

// Takes our additions out of the text in hand
fn clean_back(mut s: Service) {
    if !s.w.on { s.w.trans.n = 0 ; return }
    s.w.on = false
    s.code.n = 0
    put_slice(s.code, s.w.clean.d, 0, s.w.clean.n)
    s.maps.n -= s.w.trans.n + 1
}

// A line of the text in hand for a reader: without our call around the last expression
fn put_own(s: Service, j: Json, i: int, mut o: Bytes) {
    mut t = bytes_new(128)
    js_text(j, i, t)
    if s.w.on && js_kind(j, i) == 5 {
        for p in irange(0, t.n - 11) {
            if !run_is(t.d, p, t.n, "incell.show(") { continue }
            mut b = bytes_new(t.n)
            put_slice(b, t.d, 0, p)
            mut z = t.n
            while z > p + 12 && t.d[z - 1] != 41 { z -= 1 }
            if z == p + 12 { z = t.n + 1 }
            put_slice(b, t.d, p + 12, z - p - 13)
            if z < t.n { put_slice(b, t.d, z, t.n - z) }
            j_all(o, b)
            return
        }
    }
    js_write(j, i, o)
}

// Declarations of earlier cells whose names this one does not declare again. s.w.old: for each a line `name bytes`, then its text
fn old_put(s: Service, list: int, mut o: Bytes) {
    mut own = bytes_new(256)
    put(own, 10)
    for i in irange(0, if list == 0 { 0 } else { list_len(s.f.ast, list) }) {
        let d = list_at(s.f.ast, list, i)
        let k = s.f.ast.k.d[d]
        if k >= D_FN() && k <= D_BENCH() && k != D_IMPL() { put_name(own, s.f.nm, s.f.ast.b.d[d]) ; put(own, 10) }
    }
    mut p = 0
    while p < s.w.old.n {
        mut name = bytes_new(32)
        while s.w.old.d[p] != 32 { put(name, s.w.old.d[p]) ; p += 1 }
        p += 1
        mut size = 0
        while s.w.old.d[p] != 10 { size = size * 10 + s.w.old.d[p] - 48 ; p += 1 }
        p += 1
        if name.n == 1 && name.d[0] == 45 { put_slice(o, s.w.old.d, p, size) ; put(o, 10) } else { if !has_name(own, name) { put_slice(o, s.w.old.d, p, size) ; put(o, 10) } }
        p += size
    }
}

// The cell was run: its declarations stay for the next one, without its `main`, which belongs to it alone, and without its tests
fn old_keep(mut s: Service) {
    old_join(s, s.f.mods.d[s.f.mods.n - 1], s.code.n - s.w.trans.d[s.w.trans.n - 1], false)
}

// The declarations of a list in s.code join s.w.old; `most`: those from there on were taken over from it
fn old_join(mut s: Service, list: int, most: int, tests: bool) {
    mut o = bytes_new(s.w.old.n + 256)
    mut own = bytes_new(256)
    let base = s.f.src.starts.d[s.file]
    mut fresh = bytes_new(256)
    for i in irange(0, list_len(s.f.ast, list)) {
        let d = list_at(s.f.ast, list, i)
        let k = s.f.ast.k.d[d]
        if k < D_FN() || k > D_BENCH() || ((k == D_BENCH() || k == D_TEST()) && !tests) || dec_has(s.f.ast, d, RF_SCRIPT()) { continue }
        if k == D_FN() && s.f.ast.b.d[d] == NM_MAIN() { continue }
        let from = def_start(s, d) - base
        if from >= most { continue }
        if k == D_IMPL() { put(fresh, 45) } else {
            mut name = bytes_new(32)
            if k == D_TEST() { put_str(name, "test:") }
            if k == D_BENCH() { put_str(name, "bench:") }
            put_name(name, s.f.nm, s.f.ast.b.d[d])
            for c in irange(0, name.n) { if name.d[c] <= 32 { name.d[c] = 95 } }
            put_slice(fresh, name.d, 0, name.n)
            put_slice(own, name.d, 0, name.n) ; put(own, 10)
        }
        let size = s.f.ast.to.d[d] - base - from
        put(fresh, 32) ; put_int(fresh, size) ; put(fresh, 10)
        put_slice(fresh, s.code.d, from, size)
    }
    mut p = 0
    while p < s.w.old.n {
        let at = p
        mut name2 = bytes_new(32)
        while s.w.old.d[p] != 32 { put(name2, s.w.old.d[p]) ; p += 1 }
        p += 1
        mut size2 = 0
        while s.w.old.d[p] != 10 { size2 = size2 * 10 + s.w.old.d[p] - 48 ; p += 1 }
        p += 1 + size2
        if !has_name(own, name2) { put_slice(o, s.w.old.d, at, p - at) }
    }
    put_slice(o, fresh.d, 0, fresh.n)
    s.w.old = o
}

// Declarations and tests of the last session as a file of the project, for the tool `test`
fn cells_file(mut v: Worker, cells: int) {
    if js_kind(v.j, cells) != 6 { return }
    mut name = bytes_new(16)
    put_str(name, "cell")
    v.svc.w.old.n = 0
    mut k = cells + 2
    while k < js_next(v.j, cells) {
        v.svc.code.n = 0
        js_text(v.j, k, v.svc.code)
        diags_drop(v.svc.f, 0)
        let list = code_parse(v.svc, name, true, false)
        if count_errors(v.svc.f) == 0 { old_join(v.svc, list, v.svc.code.n, true) }
        k = js_next(v.j, k)
    }
    mut text = bytes_new(v.svc.w.old.n + 16)
    let none = 0
    old_put(v.svc, none, text)
    v.svc.w.old.n = 0
    name.n = 0
    put_str(name, "session.rush")
    if text.n > 0 { file_put(v.svc, 1, name, text) }
    v.svc.w.used = true
}

// `main` without parameters of a cell, 0 = it has none; the tests that it declares go to `tests`
fn cell_main(s: Service, list: int, mut tests: Ints) -> int {
    mut found = 0
    let base = s.f.src.starts.d[s.file]
    let most = if s.w.on { s.w.tail } else { s.code.n }
    for i in irange(0, list_len(s.f.ast, list)) {
        let d = list_at(s.f.ast, list, i)
        if s.f.ast.at.d[d] - base >= most { continue }
        if s.f.ast.k.d[d] == D_TEST() { ints_push(tests, d) }
        if s.f.ast.k.d[d] == D_FN() && s.f.ast.b.d[d] == NM_MAIN() && !dec_has(s.f.ast, d, RF_SCRIPT()) { if list_len(s.f.ast, dec(s.f.ast, d, R_PARAMS())) == 0 { found = d } }
    }
    return found
}

// ---- code --------------------------------------------------------------------------------------------------------------------
// RIR of everything that `start` reaches, or of the tests: false = there is a message, or `why` says what is wrong with the compiler
// tests: those that are compiled as well; every: all of the project instead
fn whole_lower(mut s: Service, mut g: Low, start: int, tests: Ints, every: bool, mut why: Bytes) -> bool {
    for q in irange(0, tests.n) { inst_of(s.f, g, rnum(s.f.ast.rf.d[tests.d[q]]), 0, IK_TEST()) }
    if every {
        g.s.dbg = 1
        for d in irange(1, s.f.de.kind.n) { if s.f.de.kind.d[d] == D_TEST() && pkg_of(s.f, d) == 0 { inst_of(s.f, g, d, 0, IK_TEST()) } }
    }
    g.s.ext.tabs.persist = s.w.on && s.w.testing && s.w.kept.n > 0
    if g.s.ext.tabs.persist { g.s.ext.tabs.copied = 1 }
    mut traits = ints_new(4)
    if g.s.ext.tabs.persist { cell_record_traits(s.f, traits) }
    if traits.n > 0 || record_calls(s.f, s.w.job.lib) { return cell_record_lower(s, g, start, traits, why) }
    return whole_generate(s.f, g, start, why)
}

// Constructing a model and differentiating it can happen in two different
// cells. Its tables need their recorded call slot from the first cell on.
fn cell_record_traits(f: Front, mut traits: Ints) {
    for t in irange(1, f.ty.kind.n) {
        if f.ty.kind.d[t] != K_DYN() { continue }
        let d = f.ty.a.d[f.ty.a.d[t]]
        if !rec_opted(f, d) { continue }
        mut known = false
        for i in irange(0, traits.n) { if traits.d[i] == d { known = true } }
        if !known { ints_push(traits, d) }
    }
}

// The session keeps its own declarations, source positions and closure types.
// Run the same recording pass as a file build on a private set of texts. In
// particular, never add generated slots to the shared library or to s.w.old.
fn cell_record_files(mut j: Job, mut f: Front, lib: int, traits: Ints) -> bool {
    j.lib = lib
    // whole_told may have appended the author's text after the checked files.
    let count = if f.src.was.n == 0 { f.src.starts.n } else { f.src.was.n }
    mut name = bytes_new(64)
    mut text = bytes_new(65536)
    for i in irange(0, count) {
        name.n = 0
        text.n = 0
        put_name(name, f.nm, f.src.names.d[i])
        put_slice(text, f.src.text.d, f.src.starts.d[i], file_end(f, i) - f.src.starts.d[i])
        job_file(j, name, text)
    }
    mut r = recs_new(f)
    for i in irange(0, traits.n) { rec_request(r, traits.d[i]) }
    return job_record_with(j, f, r)
}

// A draft can shadow a file. A cell can omit unrelated modules. Reuse
// exactly the selection that passed whole_types, including the cell parser.
fn cell_record_parse(mut j: Job, old: Front, mut f: Front, cell: int) {
    f.va.lenient = 1
    mut x = lexer_new(f)
    mut p = parser_new(f)
    job_read(j, f, x, p, 0, j.lib)
    collect(f)
    p.own = j.lib
    mut text = bytes_new(65536)
    for i in irange(j.lib, j.nfrom.n) {
        text.n = 0
        put_slice(text, j.text.d, j.tfrom.d[i], j.tsize.d[i])
        file_add(f, name_of(f.nm, j.name.d, j.nfrom.d[i], j.nsize.d[i]), text)
    }
    for m in irange(j.lib, old.modfile.n) { lex_file(f, x, old.modfile.d[m]) }
    for m in irange(j.lib, old.modfile.n) {
        let i = old.modfile.d[m]
        let list = if i == cell { parse_cell(f, p, i) } else { parse_file(f, p, i) }
        ints_push(f.mods, list)
        ints_push(f.modfile, i)
    }
    whole_validate(f)
}

// The recorder can insert library declarations and methods in the middle
// of a trait. Corresponding functions and tests still have the same start
// in the original module, even when several tests have the same name.
fn cell_record_key(f: Front, d: int, edits: bool) -> int {
    let at = f.ast.at.d[f.de.node.d[d]]
    let pos = if edits { place_told(f, at) } else { at }
    return ((f.de.mod.d[d] + 1) << 32) + pos - f.src.starts.d[file_of(f, pos)]
}
fn cell_record_ids(old: Front, f: Front, mut into: Ints, mut back: Ints) {
    mut index = imap_new(64)
    upto(into, old.de.kind.n)
    upto(back, f.de.kind.n)
    for d in irange(1, old.de.kind.n) {
        let k = old.de.kind.d[d]
        if (k == D_FN() || k == D_TEST()) && pkg_of(old, d) != 1 {
            imap_put(index, cell_record_key(old, d, false), d)
        }
    }
    for d in irange(1, f.de.kind.n) {
        let k = f.de.kind.d[d]
        if (k == D_FN() || k == D_TEST()) && pkg_of(f, d) != 1 {
            let src = imap_get(index, cell_record_key(f, d, true))
            if src > 0 && old.de.kind.d[src] == k && into.d[src] == 0 {
                into.d[src] = d
                back.d[d] = src
            }
        }
    }
}

// place_told follows edits backwards. Edits made for the cell precede
// recording, so a stack trace still names a line in the author's text.
fn cell_record_places(old: Front, mut f: Front) {
    if old.src.was.n == 0 { return }
    let rows = f.src.wrows
    f.src.wrows = ints_new(rows.n + old.src.wrows.n + 1)
    for i in irange(0, old.src.wrows.n) {
        let adjust = if i % 3 == 1 { f.src.wedits.n } else { 0 }
        ints_push(f.src.wrows, old.src.wrows.d[i] + adjust)
    }
    for i in irange(0, rows.n) { ints_push(f.src.wrows, rows.d[i]) }
    for i in irange(0, old.src.wedits.n) { ints_push(f.src.wedits, old.src.wedits.d[i]) }
    for i in irange(0, old.src.was.n) {
        let a = old.src.was.d[i]
        if a == 0 { continue }
        mut text = bytes_new(256)
        put_slice(text, old.src.text.d, old.src.starts.d[a], file_end(old, a) - old.src.starts.d[a])
        f.src.was.d[i] = file_add(f, f.src.names.d[i], text)
    }
}

fn cell_record_front(mut j: Job, s: Service, cell: int) -> Front {
    mut f = front_keyed(s.seed)
    for turn in irange(0, 4) {
        cell_record_parse(j, s.f, f, cell)
        if !lens_more(f) || turn == 3 { break }
        f = lens_front(f)
    }
    whole_contracts(f, s.w.testing)
    job_told(j, f)
    return f
}

// A complete draft must be differentiable before check can accept it.
// Keep the original front for target ranges, holes, repairs and later tries.
fn cell_record_check(mut s: Service) {
    if !s.w.real || s.f.dg.errors.n > 0 || !record_calls(s.f, s.w.job.lib) { return }
    mut j = job_new()
    let none = ints_new(4)
    if !cell_record_files(j, s.f, s.w.job.lib, none) { say_end(s.f) ; return }
    let f = cell_record_front(j, s, 0 - 1)
    // Refusals by the recorder are already in s.f. A type or contract
    // error in a generated copy is reported at the corresponding source.
    for i in irange(0, f.dg.errors.n) {
        let d = f.dg.errors.d[i]
        let file = file_of(f, f.dg.at.d[d])
        let at = place_told(f, f.dg.at.d[d])
        let offset = at - f.src.starts.d[file_of(f, at)]
        let pos = min2(s.f.src.starts.d[file] + offset, file_end(s.f, file))
        err(s.f, f.dg.code.d[d], pos, pos)
        put_slice(s.f.dg.text, f.dg.text.d, f.dg.msg.d[d], f.dg.msgn.d[d])
    }
    say_end(s.f)
}

fn cell_record_lower(mut s: Service, mut g: Low, start: int, traits: Ints, mut why: Bytes) -> bool {
    mut j = job_new()
    if !cell_record_files(j, s.f, s.w.job.lib, traits) { say_end(s.f) ; return false }
    let cell = if s.w.on && s.w.testing { s.file } else { 0 - 1 }
    mut f = cell_record_front(j, s, cell)
    mut into = ints_new(64)
    mut back = ints_new(64)
    if f.dg.errors.n == 0 { cell_record_ids(s.f, f, into, back) }
    cell_record_places(s.f, f)
    if f.dg.errors.n == 0 {
        if cell_record_code(g, f, start, into, back, why) { return true }
    }
    if f.dg.errors.n > 0 { s.f = f }
    return false
}

fn cell_record_code(mut g: Low, mut f: Front, start: int, into: Ints, back: Ints, mut why: Bytes) -> bool {
    // All roots requested by the service are concrete, with no type arguments.
    mut fresh = low_new(f)
    fresh.s.dbg = g.s.dbg
    fresh.s.ext.tabs.persist = g.s.ext.tabs.persist
    fresh.s.ext.tabs.copied = g.s.ext.tabs.copied
    for x in irange(0, g.s.ist.d.n) {
        let d = into.d[g.s.ist.d.d[x]]
        if d == 0 || g.s.ist.args.d[x] != 0 { put_str(why, "missing recorded declaration") ; return false }
        inst_of(f, fresh, d, 0, g.s.ist.kind.d[x])
    }
    if start != 0 && into.d[start] == 0 { put_str(why, "missing recorded entry point") ; return false }
    if !whole_generate(f, fresh, into.d[start], why) { return false }
    // The session, bench runner and test selector refer to original declarations.
    for x in irange(0, fresh.s.ist.d.n) {
        let d = fresh.s.ist.d.d[x]
        let orig = if d > 0 && d < back.n { back.d[d] } else { 0 }
        if orig == 0 && fresh.s.ist.kind.d[x] == IK_TEST() { put_str(why, "missing source test") ; return false }
        fresh.s.ist.d.d[x] = orig
    }
    g.m = fresh.m
    g.s = fresh.s
    return true
}

fn whole_generate(mut f: Front, mut g: Low, start: int, mut why: Bytes) -> bool {
    mut e = eval_new(f)
    mut good = lower_first(f, g, e, start)
    if good {
        mut w = flow_make()
        let blind = g.t.lost == 1
        if !blind { flow_solve(g.t, w) }
        if w.er.n > 0 { put_str(why, "the memory analysis cannot read what the lowering tells it") ; return false }
        good = lower_second(f, g, e, b2i(blind))
    }
    say_end(f)
    if f.dg.errors.n > 0 { return false }
    if !good { put_str(why, "the lowering stopped without a message") ; return false }
    verify_ir(g.m)
    if g.m.bad != 0 { put_slice(why, g.m.msg.d, 0, g.m.msg.n) ; return false }
    // Nobody calls a test: beside a main the optimiser would drop it
    for x in irange(0, g.s.ist.d.n) {
        if g.s.ist.kind.d[x] != IK_TEST() { continue }
        let t = fun_find(g.m, g.s.ist.name.d[x])
        if t >= 0 { g.m.fun.attr[t] = bor(g.m.fun.attr[t], A_EXPORT()) }
    }
    return true
}

fn whole_code(mut g: Low, mut o: Obj, level: int, mut why: Bytes) -> bool {
    if back_code(g.m, o, level, false) { return true }
    put_slice(why, g.m.msg.d, 0, g.m.msg.n)
    return false
}

fn cell_names(mut h: Host, mut l: Link) {
    // It lies in this program, where the linker does not look
    link_known(l, name_of_str(l.names, "_rt_cell_show"), host_named(h, "rt_cell_show"))
    link_known(l, name_of_str(l.names, "_rt_cell_view"), host_named(h, "rt_cell_view"))
    link_known(l, name_of_str(l.names, "_rt_cell_hold"), host_named(h, "rt_cell_hold"))
    link_known(l, name_of_str(l.names, "_rt_cell_region"), host_named(h, "rt_cell_region"))
    link_known(l, name_of_str(l.names, "_rt_cell_new"), host_named(h, "rt_cell_new"))
    link_known(l, name_of_str(l.names, "_rt_cell_old"), host_named(h, "rt_cell_old"))
}

// A cell runs once. As long as the library is not ready (warm.r), a program that brings much of it is only made correct, not fast
fn cell_level(s: Service, m: Ir) -> int {
    if s.w.warm.key.n > 0 { return 1 }
    mut n = 0
    for f in irange(0, m.fun.n) {
        mut b = m.fun.first[f]
        while b >= 0 { mut v = m.blk.first[b] ; while v >= 0 { n += 1 ; v = m.ins.nx[v] } ; b = m.blk.nx[b] }
    }
    return if n > 6000 { 0 } else { 1 }
}

// Runs a function of the program: 0 it has ended (value: what it gave), 1 a check failed (said: the message), 2 it cannot be loaded
fn whole_run(mut h: Host, w: Warm, g: Low, o: Obj, entry: int, mut value: Ints, mut said: Bytes) -> int {
    mut l = link_new(h)
    cell_names(h, l)
    warm_link(w, g.m, l)
    host_c(h, "rt_cell_begin", 0, 0, 0, 0)
    mut im = image_load(h, l, g.m, o, entry)
    if l.bad != 0 { put_slice(said, l.msg.d, 0, l.msg.n) ; return 2 }
    host_c(h, "rt_channel", 3, 0, 0, 0)
    let failed = image_start(h, im)
    image_flush(h, im)
    value.d[0] = im.value
    if im.state == 2 { return 0 }
    image_message(h, im, said)
    return 1
}

// ---- a cell ---------------------------------------------------------------------------------------------------------------------
// What the tests of the lock try exists only in the evaluator (play.r)
fn cell_plays(b: Bytes) -> bool {
    for i in irange(0, b.n - 4) {
        if i > 0 { if word_sign(b.d[i - 1]) || b.d[i - 1] == 46 { continue } }
        if run_is(b.d, i, b.n, "probe.") { return true }
    }
    return false
}

// The text of the author joins the tables, so that messages name places in it
fn whole_told(mut s: Service) {
    if s.maps.n == 0 { return }
    for i in irange(0, s.f.src.names.n) { ints_push(s.f.src.was, 0) }
    mut t = bytes_new(s.author.n + 8)
    put_slice(t, s.author.d, 0, s.author.n)
    s.f.src.was.d[s.file] = file_add(s.f, s.f.src.names.d[s.file], t)
    mut i2 = 0
    while i2 < s.maps.n {
        ints_push(s.f.src.wrows, s.file)
        ints_push(s.f.src.wrows, s.f.src.wedits.n)
        ints_push(s.f.src.wrows, s.maps.d[i2] / 3)
        for k in irange(0, s.maps.d[i2]) { ints_push(s.f.src.wedits, s.maps.d[i2 + 1 + k]) }
        i2 += s.maps.d[i2] + 1
    }
}

// The rights that the text names, as the server wants them: what is computed is asked for when it is opened
fn whole_needs(mut v: Worker, d: int, mut o: Bytes) {
    let list = info(v.svc.f, d, I_RIGHTS())
    if list == 0 { return }
    for i in irange(0, v.svc.f.de.pool.d[list]) {
        let r = list + 1 + 4 * i
        let bit = v.svc.f.de.pool.d[r]
        if v.svc.f.de.pool.d[r + 1] != RT_TEXT() { continue }
        let from = v.svc.f.dg.text.n
        say_effect(v.svc.f, bit)
        put(v.svc.f.dg.text, 58)
        say_name(v.svc.f, v.svc.f.de.pool.d[r + 2])
        mut t = bytes_new(64)
        put_slice(t, v.svc.f.dg.text.d, from, v.svc.f.dg.text.n - from)
        v.svc.f.dg.text.n = from
        j_obj(o)
        j_kall(o, "right", t)
        mut why = bytes_new(64)
        let n = v.svc.f.de.pool.d[r + 3]
        if n > 0 { put_spot(v.svc, v.svc.f.ast.at.d[n], why) }
        j_kall(o, "why", why)
        j_end(o)
    }
}

fn real_run(mut v: Worker, args: int) {
    let t0 = now_ns(v.s)
    mut name = bytes_new(16)
    put_str(name, "cell")
    svc_ready(v)
    let list = code_chosen(v.svc, v.j, args, name, true, false)
    probe_compile(v)
    if list < 0 { j_obj(v.o) ; j_kstr(v.o, "status", "rejected") ; j_kint(v.o, "note", 1) ; j_end(v.o) ; return }
    if count_errors(v.svc.f) > 0 { fixes_try(v.svc, name, true) ; cell_rejected(v) ; thens_fill(v, name, true) ; return }
    let node = script_of(v.svc, list)
    mut tests = ints_new(8)
    let own_main = cell_main(v.svc, list, tests)
    mut start = 0
    mut why = bytes_new(200)
    mut said = bytes_new(1024)
    mut value = ints_new(8)
    ints_push(value, 0)
    mut needs = bytes_new(256)
    mut good = true
    mut o = obj_new()
    mut g = low_new(v.svc.f)
    if node != 0 || own_main != 0 || tests.n > 0 {
        // A cell that is a whole program is run like one
        start = if node != 0 { rnum(v.svc.f.ast.rf.d[node]) } else if own_main != 0 { rnum(v.svc.f.ast.rf.d[own_main]) } else { 0 }
        if start != 0 { whole_needs(v, start, needs) }
        let early = bytes_new(8)
        if needs.n > 0 { tell_needs(v, needs, early) }
        good = whole_lower(v.svc, g, start, tests, false, why)
        if v.svc.f.dg.errors.n > 0 { cell_rejected(v) ; thens_fill(v, name, true) ; return }
        if good { warm_use(v.svc.w.warm, g.m) ; good = whole_code(g, o, cell_level(v.svc, g.m), why) }
        if !good { cell_broken(v, why) ; return }
    }
    let t1 = now_ns(v.s)
    mut told = bytes_new(256)
    j_obj(told)
    if v.svc.fixed.n > 0 { j_key(told, "fixed") ; repairs_put(v.svc, told) ; j_kall(told, "code", v.svc.w.clean) }
    j_end(told)
    if needs.n > 0 { tell_starts(v, told) } else { tell_needs(v, needs, told) }
    let t2 = now_ns(v.s)
    mut how = 0
    if start != 0 { how = whole_run(v.svc.w.job.h, v.svc.w.warm, g, o, name_of_str(g.m.names, "main"), value, said) }
    let t3 = now_ns(v.s)
    if how == 2 { cell_broken(v, said) ; return }
    j_obj(v.o)
    if how == 1 || value.d[0] != 0 {
        j_kstr(v.o, "status", "trap")
        j_key(v.o, "trap")
        if how == 1 { trap_json(v, said) } else {
            j_obj(v.o)
            j_kstr(v.o, "kind", "error") ; j_kstr(v.o, "at", "cell") ; j_kstr(v.o, "msg", "an error left the cell; its text stands in `out`")
            j_end(v.o)
        }
    } else {
        j_kstr(v.o, "status", "ok")
        real_value(v)
        if node != 0 || v.svc.w.newer.n > 0 { vars_keep(v.svc) }
        if v.svc.w.lost { j_kint(v.o, "note", 6) }
        old_keep(v.svc)
        if node != 0 && own_main != 0 && v.svc.w.called == 0 { j_kint(v.o, "note", 4) } else if node == 0 && own_main == 0 {
            for q in irange(0, list_len(v.svc.f.ast, list)) { if v.svc.f.ast.k.d[list_at(v.svc.f.ast, list, q)] == D_BENCH() { j_kint(v.o, "note", 5) ; break } }
        }
        if tests.n > 0 {
            mut fails = bytes_new(256)
            mut count = ints_new(8)
            mut none = bytes_new(8)
            mut every = ints_new(8)
            tests_go(v, g, o, none, every, fails, count)
            j_key(v.o, "tests")
            tests_put(v, count, fails)
        }
    }
    j_key(v.o, "cost")
    j_obj(v.o)
    j_kint(v.o, "compile_us", (t1 - t0) / 1000) ; j_kint(v.o, "run_us", (t3 - t2) / 1000)
    j_end(v.o)
    j_end(v.o)
}

// A mistake of the compiler is no mistake of the author
fn cell_broken(mut v: Worker, why: Bytes) {
    j_obj(v.o)
    j_kstr(v.o, "status", "trap")
    j_key(v.o, "trap")
    j_obj(v.o)
    j_kstr(v.o, "kind", "compiler")
    j_kstr(v.o, "at", "cell")
    mut t = bytes_new(256)
    put_str(t, "a mistake of the compiler, not of the code: ") ; put_slice(t, why.d, 0, why.n)
    j_kall(v.o, "msg", t)
    j_end(v.o)
    j_end(v.o)
}

// error: index 7 is outside 0..3 / --> cell:2:1 / | text / = operands / called from ...
fn trap_json(mut v: Worker, said: Bytes) {
    mut msg = bytes_new(256)
    mut at = bytes_new(64)
    mut vars = bytes_new(256)
    mut trace = bytes_new(256)
    j_arr(vars) ; j_arr(trace)
    mut p = 0
    mut row = 0
    while p < said.n {
        mut q = p
        while q < said.n && said.d[q] != 10 { q += 1 }
        while p < q && said.d[p] == 32 { p += 1 }
        mut t = bytes_new(128)
        if row == 0 { let skip = if run_is(said.d, p, q, "error: ") { 7 } else { 0 } ; put_slice(msg, said.d, p + skip, q - p - skip) }
        else if run_is(said.d, p, q, "--> ") { trap_spot(v.svc, said, p + 4, spot_ends(said, p + 4, q), at) }
        else if run_is(said.d, p, q, "= ") { j_bytes(vars, said.d, p + 2, q - p - 2) }
        // That a cell began is no news
        else if run_is(said.d, p, q, "called from main at cell:") { }
        else if run_is(said.d, p, q, "called from ") { trap_spot(v.svc, said, p + 12, q, t) ; j_all(trace, t) }
        p = q + 1
        row += 1
    }
    j_shut(vars) ; j_shut(trace)
    j_obj(v.o)
    j_kstr(v.o, "kind", trap_kind(msg))
    if at.n == 0 { put_str(at, "cell") }
    j_kall(v.o, "at", at)
    j_kall(v.o, "msg", msg)
    if vars.n > 2 { j_key(v.o, "vars") ; put_slice(v.o, vars.d, 0, vars.n) }
    if trace.n > 2 { j_key(v.o, "trace") ; put_slice(v.o, trace.d, 0, trace.n) }
    j_end(v.o)
}

// The place in `geo.rush:5:3 in shop.area` ends in front of the name of the function
fn spot_ends(b: Bytes, from: int, to: int) -> int {
    for i in irange(from, to) { if b.d[i] == 10 || run_is(b.d, i, to, " in ") { return i } }
    return to
}

fn trap_kind(m: Bytes) -> str {
    if run_is(m.d, 0, m.n, "index") { return "index" }
    if run_is(m.d, 0, m.n, "slice") { return "slice" }
    if run_is(m.d, 0, m.n, "assert") { return "assert" }
    if run_is(m.d, 0, m.n, "stack") { return "stack" }
    if run_is(m.d, 0, m.n, "out of memory") { return "memory" }
    if m.n > 9 { if run_is(m.d, m.n - 9, m.n, "overflows") { return "overflow" } }
    for i in irange(0, m.n) { if run_is(m.d, i, m.n, "overflows:") { return "overflow" } }
    return "check"
}

// `main at cell:3:14` with the place in the text of the author
fn trap_spot(s: Service, d: Bytes, from: int, to: int, mut o: Bytes) {
    mut c = to
    while c > from && d.d[c - 1] != 58 { c -= 1 }
    mut l = c - 1
    while l > from && d.d[l - 1] != 58 { l -= 1 }
    mut own = l - 5 >= from
    if own { own = run_is(d.d, l - 5, to, "cell:") && (l - 5 == from || d.d[l - 6] == 32) }
    if !own { put_slice(o, d.d, from, to - from) ; return }
    put_slice(o, d.d, from, l - from)
    mut line = 0
    for i in irange(l, c - 1) { line = line * 10 + d.d[i] - 48 }
    mut col = 0
    for k in irange(c, to) { col = col * 10 + d.d[k] - 48 }
    mut at = 0
    while line > 1 && at < s.code.n { if s.code.d[at] == 10 { line -= 1 } ; at += 1 }
    put_author(s, at + col - 1, o)
}

// The text the cell has shown, as JSON where it is JSON, and its type
// Our call around the last expression, 0 = there is none
fn show_call(s: Service) -> int {
    let base = s.f.src.starts.d[s.file]
    mut last = 0
    for i in irange(1, s.f.ast.k.n) {
        if s.f.ast.k.d[i] != N_CALL() || s.f.ast.at.d[i] < base { continue }
        let at = s.f.ast.at.d[i]
        if run_is(s.f.src.text.d, at, s.f.ast.to.d[i], "incell.show(") || run_is(s.f.src.text.d, at, s.f.ast.to.d[i], "incell.view(") { last = i }
    }
    return last
}

// The type of the last expression is known now: a picture is shown and not printed. True: the text has changed, by names of one length
fn picture_last(mut s: Service) -> bool {
    let last = show_call(s)
    if last == 0 { return false }
    mut t = bytes_new(64)
    type_text(s.f, s.f.ast.ty.d[s.f.ast.a.d[list_at(s.f.ast, s.f.ast.b.d[last], 0)]], t)
    if !(run_is(t.d, 0, t.n, "Image<Rgba8>") || run_is(t.d, 0, t.n, "Image<Color>") || run_is(t.d, 0, t.n, "Tensor<Rgba8,") || run_is(t.d, 0, t.n, "Tensor<Color,")) || t.d[t.n - 1] != 62 { return false }
    let at = s.f.ast.at.d[last] - s.f.src.starts.d[s.file]
    if at + 12 > s.code.n || !run_is(s.code.d, at, s.code.n, "incell.show(") { return false }
    let word = "view"
    for i in irange(0, 4) { s.code.d[at + 7 + i] = word[i] }
    return true
}

fn real_value(mut v: Worker) {
    let last = show_call(v.svc)
    if last == 0 { return }
    let picture = run_is(v.svc.f.src.text.d, v.svc.f.ast.at.d[last], v.svc.f.ast.to.d[last], "incell.view(")
    let x = v.svc.f.ast.a.d[list_at(v.svc.f.ast, v.svc.f.ast.b.d[last], 0)]
    let ty = v.svc.f.ast.ty.d[x]
    mut t = bytes_new(64)
    type_text(v.svc.f, ty, t)
    if name_eq(t, "()") || t.n == 0 { return }
    mut words = i64_buf(8)
    let at = host_c(v.svc.w.job.h, "rt_cell_shown", 0, 0, 0, 0)
    words[0] = host_addr_i(words) + 32
    words[1] = at
    words[2] = 24
    host_copy(words)
    let n = words[5]
    if words[4] == 0 { return }
    mut b = bytes_new(n + 8)
    words[0] = host_addr(b.d)
    words[1] = words[4]
    words[2] = n
    host_copy(words)
    b.n = n
    if picture {
        // The picture itself, then its size from the head of the file as the value
        if n < 24 { return }
        tell_server(v, 66, b)
        mut size = bytes_new(32)
        put_int(size, (b.d[18] << 8) + b.d[19]) ; put_str(size, " x ") ; put_int(size, (b.d[22] << 8) + b.d[23]) ; put_str(size, " pixels, shown")
        j_kall(v.o, "value", size)
        j_kall(v.o, "type", t)
        return
    }
    mut plain = n > 0
    if plain { plain = json_load(v.q, b.d, 0, b.n) }
    if name_eq(t, "str") || name_eq(t, "String") || name_eq(t, "char") { plain = false }
    j_key(v.o, "value")
    if plain { js_write(v.q, 0, v.o) } else { j_all(v.o, b) }
    j_kall(v.o, "type", t)
}

// ---- tests ------------------------------------------------------------------------------------------------------------------------
// Are all errors goals that were not proved (E0600 to E0609)?
fn only_goals(s: Service) -> bool {
    for d in irange(0, s.f.dg.code.n) { if !diag_note(s.f, d) && (s.f.dg.code.d[d] < 600 || s.f.dg.code.d[d] > 609) { return false } }
    return true
}

// The project with what the last session has declared; false: there are errors. open: goals that are not proved are none
fn project_cells(mut v: Worker, open: bool) -> bool {
    let cells = js_get(v.j, js_get(v.j, 0, "args"), "cells")
    cells_file(v, cells)
    if project_types(v.svc) || (open && only_goals(v.svc)) { return true }
    if cells < 0 { return false }
    // What does not fit any more in the session must not hide the project
    mut own = bytes_new(16)
    put_str(own, "session.rush")
    let r = file_row(v.svc, 1, own)
    if r < 0 { return false }
    tb_drop(v.svc.files, r)
    v.svc.w.used = true
    return project_types(v.svc) || (open && only_goals(v.svc))
}

fn real_test(mut v: Worker, only: Bytes) {
    let t0 = now_ns(v.s)
    svc_ready(v)
    project_cells(v, false)
    let args = js_get(v.j, 0, "args")
    let cases = js_int(v.j, js_get(v.j, args, "cases"), 0)
    let seed = js_int(v.j, js_get(v.j, args, "seed"), 0)
    if cases > 0 || seed > 0 { test_options(v.svc.f, if cases > 0 { min2(cases, 1000000) } else { 256 }, if seed > 0 { seed } else { 20250101 }) }
    mut why = bytes_new(200)
    mut o = obj_new()
    mut g = low_new(v.svc.f)
    mut good = count_errors(v.svc.f) == 0
    mut every = ints_new(8)
    if good { good = whole_lower(v.svc, g, 0, every, true, why) }
    if good { warm_use(v.svc.w.warm, g.m) ; good = whole_code(g, o, 1, why) }
    if !good {
        j_obj(v.o)
        j_kstr(v.o, "status", "rejected") ; j_kint(v.o, "passed", 0) ; j_kint(v.o, "failed", 0) ; j_kint(v.o, "skipped", 0)
        j_key(v.o, "fails") ; j_arr(v.o)
        if why.n > 0 { j_obj(v.o) ; j_kstr(v.o, "name", "the compiler") ; j_kstr(v.o, "at", "") ; j_kall(v.o, "msg", why) ; j_end(v.o) }
        j_shut(v.o)
        j_key(v.o, "diags") ; put_diags(v.svc, 0, 0, v.o)
        j_end(v.o)
        return
    }
    let t1 = now_ns(v.s)
    mut none = bytes_new(8)
    mut said = bytes_new(8)
    put_str(said, "{}")
    tell_needs(v, none, said)
    mut fails = bytes_new(256)
    mut count = ints_new(8)
    tests_go(v, g, o, only, every, fails, count)
    let passed = count.d[0]
    let failed = count.d[1]
    let t2 = now_ns(v.s)
    j_obj(v.o)
    if failed == 0 { j_kstr(v.o, "status", "pass") } else { j_kstr(v.o, "status", "fail") }
    j_kint(v.o, "passed", passed) ; j_kint(v.o, "failed", failed) ; j_kint(v.o, "skipped", 0)
    j_key(v.o, "fails") ; put_slice(v.o, fails.d, 0, fails.n)
    j_key(v.o, "cost")
    j_obj(v.o)
    j_kint(v.o, "compile_us", (t1 - t0) / 1000) ; j_kint(v.o, "run_us", (t2 - t1) / 1000)
    j_end(v.o)
    if passed + failed == 0 { j_kint(v.o, "note", 3) }
    j_end(v.o)
}

// Runs tests one after the other: those whose name contains `only`, in files of `rows` (none = all). count: passed, failed
fn tests_go(mut v: Worker, g: Low, o: Obj, only: Bytes, rows: Ints, mut fails: Bytes, mut count: Ints) {
    j_arr(fails)
    mut passed = 0
    mut failed = 0
    for x in irange(0, g.s.ist.d.n) {
        if g.s.ist.kind.d[x] != IK_TEST() { continue }
        let d = g.s.ist.d.d[x]
        let n = v.svc.f.de.node.d[d]
        mut t = bytes_new(64)
        test_name(v.svc, n, t)
        if only.n > 0 { if !low_find(t, 0, only, 0, only.n) { continue } }
        if rows.n > 0 {
            let file = file_of(v.svc.f, v.svc.f.ast.at.d[n]) + 1
            mut here = false
            for q in irange(0, rows.n) { if tb(v.svc.files, rows.d[q], SF_FILE()) == file { here = true } }
            if !here { continue }
        }
        mut value = ints_new(8)
        ints_push(value, 0)
        mut text = bytes_new(1024)
        if whole_run(v.svc.w.job.h, v.svc.w.warm, g, o, g.s.ist.name.d[x], value, text) == 0 && value.d[0] == 0 { passed += 1 ; continue }
        failed += 1
        j_obj(fails)
        j_kall(fails, "name", t)
        mut z = 0
        while z < text.n && text.d[z] != 10 { z += 1 }
        mut spot = bytes_new(64)
        mut p = z + 1
        while p < text.n && text.d[p] == 32 { p += 1 }
        if run_is(text.d, p, text.n, "--> ") { p += 4 ; let e = spot_ends(text, p, text.n) ; while p < e && text.d[p] != 10 { put(spot, text.d[p]) ; p += 1 } } else { put_spot(v.svc, v.svc.f.ast.at.d[n], spot) }
        j_kall(fails, "at", spot)
        if text.n == 0 { put_str(text, "the test ended with an error") ; z = text.n }
        // A test with inputs has said everything on its first line
        if run_is(text.d, 0, text.n, "error: the test fails for ") { text.n = z }
        j_key(fails, "msg") ; j_shown(fails, text.d, min2(7 * b2i(run_is(text.d, 0, text.n, "error: ")), z), text.n, 1000)
        j_end(fails)
    }
    j_shut(fails)
    count.n = 0
    ints_push(count, passed)
    ints_push(count, failed)
}

// geo.test area
fn test_name(s: Service, n: int, mut o: Bytes) {
    let file = file_of(s.f, s.f.ast.at.d[n])
    for r in irange(0, s.files.n) { if tb(s.files, r, 0) == 1 && tb(s.files, r, SF_FILE()) == file + 1 { put_def(s, r, 0, n, o) ; return } }
    put_str(o, "test ") ; put_name(o, s.f.nm, s.f.ast.b.d[n])
}
