// rirc: everything behind the front end as a program of its own. Reads RIR as text (docs/ir.md).
//
//   rirc verify FILE...                 says nothing when the modules are in order
//   rirc run FILE                       compiles into memory and runs main; its result is the exit status, 101 after a failed check.
//                                       A main with other results than one i64 prints them as "= value"
//   rirc build FILE OUT                 writes an executable
//   rirc opt FILE                       the module behind the optimiser, as text
//   rirc asm FILE [FUNCTION...]         machine code: addresses, words, places in the text
//   rirc size FILE...                   instructions of every function, before and behind the optimiser
//   rirc corpus FILE...                 runs every program in the interpreter, before and behind the optimiser, and as machine code of the
//                                       module as it is, of level 0 and of level 1, each in a process of its own. Compares what they write
//                                       and how they end, with each other and with the comments at the top of the file (docs/ir.md)
// Options: --interp runs in the interpreter, --strict lets it look for broken promises and unwritten memory, --steps N ends endless loops;
// --raw, --O0, --O1 (the default) choose the level of the optimiser; --check verifies the module after every pass; --jobs N: so many
// programs of the corpus at a time

struct Rirc {
    level: int, interp: bool, strict: bool, check: bool, linux: bool, steps: int, jobs: int,
    files: Ints,                        // numbers of the arguments that are no options; the first is the command
    h: Host
}

fn main() -> int {
    mut t = Rirc { level: 1, interp: false, strict: false, check: false, linux: false, steps: 1 << 62, jobs: 1, files: ints_new(16), h: host_new() }
    if !rirc_options(t) || t.files.n < 2 { return rirc_usage() }
    let what = io_arg(t.files.d[0])
    if same_str(what, "corpus") { return corpus_all(t) }
    if same_str(what, "verify") { return rirc_verify(t) }
    if same_str(what, "size") { return rirc_size(t) }
    mut m = ir_new()
    if !rirc_read(t, m, io_arg(t.files.d[1])) { return rirc_fail(m) }
    if same_str(what, "run") { return rirc_run(t, m) }
    if same_str(what, "build") { return rirc_build(t, m) }
    if same_str(what, "opt") { return rirc_opt(t, m) }
    if same_str(what, "asm") { return rirc_asm(t, m) }
    return rirc_usage()
}

fn rirc_usage() -> int {
    mut b = bytes_new(200)
    put_str(b, "usage: rirc verify|run|build|opt|asm|size|corpus FILE... [--interp --strict --steps N --raw --O0 --O1 --check --linux], see compiler/rirc.r")
    put(b, 10)
    write_out(2, b)
    return 2
}

fn same_str(s: str, t: str) -> bool {
    if len(s) != len(t) { return false }
    for i in irange(0, len(s)) { if s[i] != t[i] { return false } }
    return true
}

fn str_number(s: str) -> int {
    mut x = 0
    for i in irange(0, len(s)) { x = x * 10 + s[i] - 48 }
    return x
}

fn rirc_options(mut t: Rirc) -> bool {
    mut i = 0
    while i < io_argc() {
        let s = io_arg(i)
        if len(s) < 2 || s[0] != 45 { ints_push(t.files, i) }
        else if same_str(s, "--interp") { t.interp = true }
        else if same_str(s, "--strict") { t.strict = true }
        else if same_str(s, "--check") { t.check = true }
        else if same_str(s, "--linux") { t.linux = true }
        else if same_str(s, "--raw") { t.level = 0 - 1 }
        else if same_str(s, "--O0") { t.level = 0 }
        else if same_str(s, "--O1") { t.level = 1 }
        else if same_str(s, "--steps") && i + 1 < io_argc() {
            i += 1
            t.steps = str_number(io_arg(i))
        }
        else if same_str(s, "--jobs") && i + 1 < io_argc() {
            i += 1
            t.jobs = max2(1, str_number(io_arg(i)))
        }
        else { return false }
        i += 1
    }
    return true
}

fn rirc_fail(mut m: Ir) -> int {
    put(m.msg, 10)
    write_out(2, m.msg)
    return 2
}

// ---- reading ---------------------------------------------------------------------------------------------------------------
// The text has only the numbers of checks: their rows get the place and the line of the instruction that has the number first
fn rirc_read(t: Rirc, mut m: Ir, path: str) -> bool {
    let text = read_file(path)
    if text.n < 0 {
        m.bad = 1
        put_str(m.msg, path)
        put_str(m.msg, " cannot be read")
        return false
    }
    m.pos = pos_make(name_of_str(m.names, path), 0, 0)
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return false }
    mut lines = ints_new(1024)
    ints_push(lines, 0)
    for i in irange(0, text.n) { if text.d[i] == 10 { ints_push(lines, i + 1) } }
    ints_push(lines, text.n + 1)
    let left = name_of_str(m.names, "left")
    let right = name_of_str(m.names, "right")
    for v in irange(0, m.ins.n) {
        let kind = check_kind(m.ins.op[v])
        if kind != 0 && m.ins.x[v] < 1 << 20 {
            let s = m.ins.x[v]
            while m.sites.kind.n <= s { site_new(m, 0, 0, 0, 0, 0) }
            if m.sites.kind.d[s] == 0 {
                let line = pos_line(m.ins.pos[v])
                let at = lines.d[line - 1] + pos_col(m.ins.pos[v]) - 1
                m.sites.kind.d[s] = kind
                m.sites.file.d[s] = pos_file(m.ins.pos[v])
                m.sites.line.d[s] = line
                m.sites.col.d[s] = pos_col(m.ins.pos[v])
                ints_set(m.sites.text, s, name_of(m.names, text.d, at, lines.d[line] - 1 - at))
                m.sites.left.d[s] = left
                m.sites.right.d[s] = right
            }
            if m.ins.op[v] == O_CHK() { site_comparison(m, m.ins.a[v], s) }
        }
    }
    return true
}

// Kind of the check an instruction stands for (docs/ir.md, section 3), 0 = it is none
fn check_kind(op: int) -> int {
    if op == O_CHKIDX() { return TK_INDEX() }
    if op == O_SADDT() || op == O_UADDT() { return TK_ADD() }
    if op == O_SSUBT() || op == O_USUBT() { return TK_SUB() }
    if op == O_SMULT() || op == O_UMULT() { return TK_MUL() }
    if op == O_CHK() || op == O_CHKQC() { return TK_ASSERT() }
    return if op == O_TRAP() { TK_UNREACH() } else { 0 }
}

// A function () -> i64 that calls main and prints its results; main itself when it is one already
fn rirc_entry(mut m: Ir, always: bool) -> int {
    let main_name = name_of_str(m.names, "main")
    let f = fun_find(m, main_name)
    if f < 0 || m.fun.nparams[f] != 0 {
        m.bad = 1
        put_str(m.msg, "there is no function main without parameters")
        return 0 - 1
    }
    let n = m.fun.nrets[f]
    let list = m.fun.rets[f]
    if !always && n == 1 { if m.pool.d[list] == T_I64() { return main_name } }
    let entry = name_of_str(m.names, "rirc$entry")
    let types = ints_push(m.pool, T_I64())
    fun_new(m, entry, types, 0, types, 1, A_EXPORT())
    let b = blk_new(m)
    blk_place(m, b)
    m.cur = b
    mut results = ints_new(8)
    let call = emit(m, O_CALL(), if n > 0 { m.pool.d[list] } else { T_NONE() }, m.pool.n, 0, 0 - 1, main_name, 0)
    if n > 0 { ints_push(results, call) }
    for i in irange(1, n) { ints_push(results, emit(m, O_PROJ(), m.pool.d[list + i], call, 0 - 1, 0 - 1, i, 0)) }
    for i in irange(0, n) { rirc_print(m, results.d[i], m.pool.d[list + i]) }
    let zero = ir_const(m, T_I64(), 0)
    emit(m, O_RET(), T_NONE(), ints_push(m.pool, zero), 1, 0 - 1, 0, 0)
    return entry
}

fn rirc_print(mut m: Ir, v: int, ty: int) {
    if ty == T_V() {
        rirc_print(m, emit(m, O_VEXT(), T_I64(), v, 0 - 1, 0 - 1, 1, 3), T_I64())
        rirc_print(m, emit(m, O_VEXT(), T_I64(), v, 0 - 1, 0 - 1, 0, 3), T_I64())
        return
    }
    mut x = v
    if ty == T_I32() { x = ir_un(m, O_SEXT(), T_I64(), v) }
    if ty == T_F64() { x = emit(m, O_BITS(), T_I64(), v, 0 - 1, 0 - 1, 0, T_F64()) }
    if ty == T_F32() { x = ir_un(m, O_ZEXT(), T_I64(), emit(m, O_BITS(), T_I32(), v, 0 - 1, 0 - 1, 0, T_F32())) }
    emit(m, O_CALLX(), T_NONE(), ints_push(m.pool, x), 1, 0 - 1, name_of_str(m.names, "rt_test_print"), 0)
}

// ---- commands ----------------------------------------------------------------------------------------------------------------
fn rirc_verify(t: Rirc) -> int {
    mut status = 0
    for i in irange(1, t.files.n) {
        mut m = ir_new()
        if !rirc_read(t, m, io_arg(t.files.d[i])) {
            mut b = bytes_new(200)
            put_str(b, io_arg(t.files.d[i]))
            put_str(b, ": ")
            put_slice(b, m.msg.d, 0, m.msg.n)
            put(b, 10)
            write_out(2, b)
            status = 1
        }
    }
    return status
}

fn rirc_run(mut t: Rirc, mut m: Ir) -> int {
    let entry = rirc_entry(m, false)
    if entry < 0 { return rirc_fail(m) }
    if t.interp {
        mut vm = vm_new(m)
        vm_strict(vm, m, t.strict)
        vm.steps = t.steps
        return back_interp(vm, t.h, m, fun_find(m, entry))
    }
    mut o = obj_new()
    o.linux = t.linux
    if !back_code(m, o, t.level, t.check) { return rirc_fail(m) }
    mut l = link_new(t.h)
    mut g = image_load(t.h, l, m, o, entry)
    if l.bad != 0 { return rirc_fail_link(l) }
    return back_start(t.h, g)
}

fn rirc_fail_link(mut l: Link) -> int {
    put(l.msg, 10)
    write_out(2, l.msg)
    return 2
}

fn rirc_build(mut t: Rirc, mut m: Ir) -> int {
    if t.files.n != 3 { return rirc_usage() }
    let entry = rirc_entry(m, false)
    if entry < 0 { return rirc_fail(m) }
    mut o = obj_new()
    o.linux = t.linux
    if !back_code(m, o, t.level, t.check) { return rirc_fail(m) }
    return if image_file(t.h, m, o, back_runtime(t.h, t.linux, false), entry, io_arg(t.files.d[2])) { 0 } else { rirc_fail(m) }
}

fn rirc_opt(t: Rirc, mut m: Ir) -> int {
    mut p = opt_new()
    p.check = b2i(t.check)
    if t.level >= 0 { opt_run(m, p, t.level) }
    if m.bad != 0 { return rirc_fail(m) }
    mut b = bytes_new(65536)
    put_ir(b, m)
    write_out(1, b)
    return 0
}

fn rirc_asm(t: Rirc, mut m: Ir) -> int {
    mut o = obj_new()
    o.linux = t.linux
    if !back_code(m, o, t.level, t.check) { return rirc_fail(m) }
    mut b = bytes_new(65536)
    for i in irange(0, o.funs.name.n) {
        mut wanted = t.files.n < 3
        for k in irange(2, t.files.n) { if name_is(m.names, o.funs.name.d[i], io_arg(t.files.d[k])) { wanted = true } }
        if wanted { back_words(b, m, o, i) }
    }
    write_out(1, b)
    return 0
}

fn rirc_size(t: Rirc) -> int {
    mut b = bytes_new(4096)
    for i in irange(1, t.files.n) {
        mut m = ir_new()
        mut m2 = ir_new()
        if !rirc_read(t, m, io_arg(t.files.d[i])) { return rirc_fail(m) }
        rirc_read(t, m2, io_arg(t.files.d[i]))
        mut o = obj_new()
        mut o2 = obj_new()
        if !back_code(m, o, 0 - 1, false) { return rirc_fail(m) }
        if !back_code(m2, o2, 1, false) { return rirc_fail(m2) }
        put_str(b, io_arg(t.files.d[i]))
        put(b, 32)
        put_int(b, o.text.n / 4)
        put(b, 32)
        put_int(b, o2.text.n / 4)
        put(b, 10)
    }
    write_out(1, b)
    return 0
}

// ---- comparing all ways to run a program ---------------------------------------------------------------------------------------
struct Corpus {
    bad: int, ran: int, skipped: int, traps: int, other: int,
    out: Bytes, status: int,            // of the last child
    want: Bytes, want_status: int,      // of the interpreter
    say: Bytes
}

fn corpus_all(mut t: Rirc) -> int {
    mut c = Corpus { bad: 0, ran: 0, skipped: 0, traps: 0, other: 0, out: bytes_new(4096), status: 0, want: bytes_new(4096), want_status: 0, say: bytes_new(4096) }
    if t.steps == 1 << 62 { t.steps = 20000000 }
    mut started = ints_new(16)
    for w in irange(0, t.jobs) {
        let ch = child_start(t.h)
        if ch.pid == 0 {
            corpus_part(t, c, w)
            child_exit(t.h, 0)
        }
        ints_push(started, ch.pid)
        ints_push(started, ch.from)
    }
    for w2 in irange(0, t.jobs) {
        let ended = Child { pid: started.d[2 * w2], from: started.d[2 * w2 + 1] }
        c.out.n = 0
        child_read(t.h, ended, c.out)
        if child_end(t.h, ended) != 0 || c.out.n < 40 { die("a part of the comparison ended early") }
        c.out.n -= 40
        write_out(1, c.out)
        c.ran += get_u64(c.out, c.out.n)
        c.traps += get_u64(c.out, c.out.n + 8)
        c.skipped += get_u64(c.out, c.out.n + 16)
        c.other += get_u64(c.out, c.out.n + 24)
        c.bad += get_u64(c.out, c.out.n + 32)
    }
    put_int(c.say, c.ran)
    put_str(c.say, " programs in five ways, ")
    put_int(c.say, c.traps)
    put_str(c.say, " end with a failed check, ")
    put_int(c.say, c.skipped)
    put_str(c.say, " skipped, ")
    put_int(c.say, c.other)
    put_str(c.say, " with another message behind the optimiser, ")
    put_int(c.say, c.bad)
    put_str(c.say, " wrong")
    put(c.say, 10)
    write_out(1, c.say)
    return b2i(c.bad > 0)
}

// The files of one of the t.jobs processes. Behind what it says come its five numbers
fn corpus_part(mut t: Rirc, mut c: Corpus, w: int) {
    for i in irange(1, t.files.n) { if i % t.jobs == w { corpus_one(t, c, io_arg(t.files.d[i])) } }
    put_u64(c.say, c.ran)
    put_u64(c.say, c.traps)
    put_u64(c.say, c.skipped)
    put_u64(c.say, c.other)
    put_u64(c.say, c.bad)
    write_out(1, c.say)
}

// Ways to run a program. The first one gives what the others are compared with
fn WAY_INTERP() -> int { return 0 }
fn WAY_OPTIMISED() -> int { return 1 }      // the module behind the optimiser, verified after every pass, in the interpreter
fn WAY_RAW() -> int { return 2 }            // machine code of the module as it is, of level 0, of level 1
fn WAY_LEVEL() -> int { return 3 }
fn WAYS() -> int { return 5 }

fn way_name(way: int) -> str {
    if way == WAY_INTERP() { return "in the interpreter" }
    if way == WAY_OPTIMISED() { return "optimised, in the interpreter" }
    if way == WAY_RAW() { return "machine code as it is" }
    return if way == WAY_LEVEL() { "machine code, level 0" } else { "machine code, level 1" }
}

fn CORPUS_DONE() -> int { return 0 }
fn CORPUS_WRONG() -> int { return 99 }      // exit status: the comments promise something else
fn CORPUS_MISUSE() -> int { return 98 }     // the program has a mistake, and the interpreter found the one that the comments tell

fn corpus_one(mut t: Rirc, mut c: Corpus, path: str) {
    corpus_child(t, c, path, WAY_INTERP())
    if c.status == CORPUS_MISUSE() { c.ran += 1 ; return }
    if c.status == 2 || c.status == FAILED_COMPILER() {
        c.skipped += 1
        put_str(c.say, "skipped ")
        put_str(c.say, path)
        put_str(c.say, ": ")
        put_slice(c.say, c.out.d, 0, c.out.n)
        return
    }
    c.ran += 1
    c.want.n = 0
    if c.status != CORPUS_DONE() && c.status != FAILED_CHECK() {
        c.bad += 1
        corpus_tell(c, path, WAY_INTERP())
        return
    }
    if c.status == FAILED_CHECK() { c.traps += 1 }
    put_slice(c.want, c.out.d, 0, c.out.n)
    c.want_status = c.status
    for way in irange(1, WAYS()) {
        corpus_child(t, c, path, way)
        let how = corpus_same(c, way == WAY_OPTIMISED() || way > WAY_LEVEL())
        if how == 1 { c.other += 1 }
        if how == 2 {
            c.bad += 1
            corpus_tell(c, path, way)
        }
    }
}

fn corpus_tell(mut c: Corpus, path: str, way: int) {
    put_str(c.say, "FAILED ")
    put_str(c.say, path)
    put_str(c.say, ", ")
    put_str(c.say, way_name(way))
    if c.status != CORPUS_WRONG() {
        put_str(c.say, ": status ")
        put_int(c.say, c.status)
        put_str(c.say, ", wanted ")
        put_int(c.say, c.want_status)
    }
    put(c.say, 10)
    corpus_lines(c.say, "  got    ", c.out)
    corpus_lines(c.say, "  wanted ", c.want)
}

// At most twelve lines, the last ones: there stands the message
fn corpus_lines(mut o: Bytes, head: str, b: Bytes) {
    mut from = b.n
    mut n = 0
    while from > 0 && n < 12 {
        from -= 1
        while from > 0 && b.d[from - 1] != 10 { from -= 1 }
        n += 1
    }
    while from < b.n {
        put_str(o, head)
        while from < b.n && b.d[from] != 10 {
            put(o, b.d[from])
            from += 1
        }
        put(o, 10)
        from += 1
    }
}

// 0 = the same, 1 = the same up to the message, 2 = wrong. moved: the optimiser was there, so another check may fail first
// The interpreter writes four messages, one behind the other: with both operands, with the right one, the left one, with none
fn corpus_same(c: Corpus, moved: bool) -> int {
    if c.status != c.want_status { return 2 }
    if c.status != FAILED_CHECK() { return if c.out.n == c.want.n && corpus_equal(c.out, 0, c.want, 0, c.out.n) { 0 } else { 2 } }
    let at = corpus_message(c.want, 0)
    if corpus_message(c.out, 0) != at || !corpus_equal(c.out, 0, c.want, 0, at) { return 2 }
    mut from = at
    while from < c.want.n {
        let to = corpus_message(c.want, from + 1)
        // The optimiser puts functions into their callers
        if moved { if corpus_alike(c.out, at, corpus_callers(c.out, at, c.out.n), c.want, from, corpus_callers(c.want, from, to)) { return 0 } }
        else if corpus_alike(c.out, at, c.out.n, c.want, from, to) { return 0 }
        from = to
    }
    if moved { return 1 }
    // Where memory or the stack end differs from machine to machine
    if corpus_has(c.want, at, "error: out of memory") && corpus_has(c.out, at, "error: out of memory") { return 0 }
    if corpus_has(c.want, at, "error: stack overflow") && corpus_has(c.out, at, "error: stack overflow") { return 0 }
    return 2
}

fn corpus_has(b: Bytes, at: int, s: str) -> bool {
    if at + len(s) > b.n { return false }
    for i in irange(0, len(s)) { if b.d[at + i] != s[i] { return false } }
    return true
}

// Where the next message begins, from `from` on: a line with "error: "
fn corpus_message(b: Bytes, from: int) -> int {
    mut i = from
    while i < b.n {
        if i == 0 { if corpus_has(b, i, "error: ") { return i } }
        else if b.d[i - 1] == 10 && corpus_has(b, i, "error: ") { return i }
        i += 1
    }
    return b.n
}

// Where the list of callers begins in a message
fn corpus_callers(b: Bytes, at: int, end: int) -> int {
    mut i = at
    while i < end {
        if b.d[i] == 10 && corpus_has(b, i + 1, "  called from ") { return i + 1 }
        i += 1
    }
    return end
}

fn corpus_equal(a: Bytes, from: int, b: Bytes, at: int, n: int) -> bool {
    if from + n > a.n || at + n > b.n { return false }
    for i in irange(0, n) { if a.d[from + i] != b.d[at + i] { return false } }
    return true
}

// Equal, a number of callers in "and N more callers" left out
fn corpus_alike(a: Bytes, from: int, to: int, b: Bytes, at: int, end: int) -> bool {
    mut i = from
    mut k = at
    while i < to && k < end {
        if a.d[i] != b.d[k] { return false }
        i += 1
        k += 1
        if i - from > 6 && corpus_has(a, i - 7, "  and ") && corpus_has(b, k - 7, "  and ") {
            while i < to && a.d[i] >= 48 && a.d[i] <= 57 { i += 1 }
            while k < end && b.d[k] >= 48 && b.d[k] <= 57 { k += 1 }
        }
    }
    return i == to && k == end
}

// Runs a program in a child. What it writes stands in c.out, how it ended in c.status
fn corpus_child(mut t: Rirc, mut c: Corpus, path: str, way: int) {
    c.out.n = 0
    let ch = child_start(t.h)
    if ch.pid == 0 {
        child_limit(t.h, 60)
        child_exit(t.h, corpus_run(t, path, way))
    }
    child_read(t.h, ch, c.out)
    c.status = child_end(t.h, ch)
}

fn corpus_run(mut t: Rirc, path: str, way: int) -> int {
    mut m = ir_new()
    if !rirc_read(t, m, path) { return rirc_fail(m) }
    if way == WAY_INTERP() {
        let promised = corpus_promised(t, m, path)
        if promised != CORPUS_DONE() { return promised }
    }
    let entry = rirc_entry(m, true)
    if entry < 0 { return rirc_fail(m) }
    if way == WAY_OPTIMISED() {
        mut p = opt_new()
        p.check = 1
        opt_run(m, p, 1)
        if m.bad == 0 { verify_ir(m) }
        if m.bad != 0 { return rirc_fail(m) }
    }
    if way < WAY_RAW() {
        mut vm = vm_new(m)
        vm_strict(vm, m, t.strict)
        vm.steps = t.steps
        return corpus_messages(t, vm, m, vm_run(vm, m, fun_find(m, entry)), way)
    }
    mut o = obj_new()
    o.linux = t.linux
    if !back_code(m, o, way - WAY_LEVEL(), t.check) { return rirc_fail(m) }
    mut l = link_new(t.h)
    mut g = image_load(t.h, l, m, o, entry)
    if l.bad != 0 { return rirc_fail_link(l) }
    return back_start(t.h, g)
}

// Writes the output of a run and its message; for the first way all forms of the message, see corpus_same
fn corpus_messages(mut t: Rirc, vm: Vm, m: Ir, how: int, way: int) -> int {
    mut b = bytes_new(1024)
    put_slice(b, vm.out.d, 0, vm.out.n)
    if how == 1 { for k in irange(0, if way == WAY_INTERP() { 4 } else { 1 }) { trap_text(b, t.h, vm, m, 3 - k, true) } }
    if how == 2 {
        put_slice(b, vm.msg.d, 0, vm.msg.n)
        put(b, 10)
    }
    write_out(1, b)
    if how == 1 { return FAILED_CHECK() }
    return if how == 0 { CORPUS_DONE() } else { FAILED_COMPILER() }
}

// Runs main as it stands in the file and compares with the comments: `out`, `expect`, `trap`, `misuse`
fn corpus_promised(mut t: Rirc, mut m: Ir, path: str) -> int {
    let text = read_file(path)
    mut want = bytes_new(4096)
    mut misuse = bytes_new(100)
    mut any = false
    mut i = 0
    while i < text.n && text.d[i] == 59 {
        mut end = i
        while end < text.n && text.d[end] != 10 { end += 1 }
        if corpus_has(text, i, "; out:") { corpus_line(want, "", text, i + 6, end) }
        if corpus_has(text, i, "; expect: ") { corpus_line(want, "= ", text, i + 9, end) }
        if corpus_has(text, i, "; misuse: ") { put_slice(misuse, text.d, i + 10, end - i - 10) }
        if corpus_has(text, i, "; trap: any") { any = true ; corpus_line(want, "trap", text, end, end) }
        else if corpus_has(text, i, "; trap: kind") { corpus_line(want, "trap ", text, i + 7, end) }
        else if corpus_has(text, i, "; trap: ") { corpus_line(want, "trap site ", text, i + 7, end) }
        i = end + 1
    }
    let f = fun_find(m, name_of_str(m.names, "main"))
    if f < 0 { return CORPUS_DONE() }
    mut vm = vm_new(m)
    vm_strict(vm, m, t.strict)
    vm.steps = t.steps
    let how = vm_run(vm, m, f)
    if misuse.n > 0 {
        if how == 2 && bytes_find(vm.msg, misuse) { return CORPUS_MISUSE() }
        put_str(vm.out, "a message was wanted with: ")
        put_slice(vm.out, misuse.d, 0, misuse.n)
        put(vm.out, 10)
        put_slice(vm.out, vm.msg.d, 0, vm.msg.n)
        put(vm.out, 10)
        write_out(1, vm.out)
        return CORPUS_WRONG()
    }
    if how == 2 {
        put(vm.msg, 10)
        write_out(1, vm.msg)
        return FAILED_COMPILER()
    }
    if how == 0 { corpus_results(vm.out, m, f, vm.ret) }
    if how == 1 {
        put_str(vm.out, if any { "trap" } else if vm.kind != 0 { "trap kind " } else { "trap site " })
        if !any { put_int(vm.out, if vm.kind != 0 { vm.kind } else { vm.site }) }
        put(vm.out, 10)
    }
    if vm.out.n == want.n && corpus_equal(vm.out, 0, want, 0, want.n) { return CORPUS_DONE() }
    corpus_lines(vm.out, "  the comments promise ", want)
    write_out(1, vm.out)
    return CORPUS_WRONG()
}

// Integers in decimal, floating point numbers and vectors as their bits, as the tools of the back end write them
fn corpus_results(mut b: Bytes, m: Ir, f: int, ret: i64_buf) {
    for i in irange(0, m.fun.nrets[f]) {
        let ty = m.pool.d[m.fun.rets[f] + i]
        put_str(b, "= ")
        if ty == T_V() { put_hex(b, ret[2 * i + 1], 16) }
        if ty <= T_I64() { put_int(b, ret[2 * i]) } else { put_hex(b, ret[2 * i], if ty == T_F32() { 8 } else { 16 }) }
        put(b, 10)
    }
}

// A line: head, then the text from `at` on without its first blank
fn corpus_line(mut b: Bytes, head: str, text: Bytes, at: int, end: int) {
    put_str(b, head)
    let from = if at < end && text.d[at] == 32 { at + 1 } else { at }
    put_slice(b, text.d, from, max2(end - from, 0))
    put(b, 10)
}

fn bytes_find(b: Bytes, what: Bytes) -> bool {
    mut i = 0
    while i + what.n <= b.n {
        if corpus_equal(b, i, what, 0, what.n) { return true }
        i += 1
    }
    return false
}
