// tool_loops print FILE [loop|vec]...   the module after the passes over loops
// tool_loops check FILE...              runs the passes, verifies after each one, prints nothing when all is well
fn tool_fail(mut m: Ir, what: str, path: str) -> int {
    mut o = bytes_new(256)
    put_str(o, path)
    put_str(o, ": ")
    put_str(o, what)
    put_str(o, ": ")
    put_slice(o, m.msg.d, 0, m.msg.n)
    put(o, 10)
    write_out(2, o)
    return 1
}

fn str_is(a: str, b: str) -> bool {
    if len(a) != len(b) { return false }
    mut i = 0
    while i < len(a) {
        if a[i] != b[i] { return false }
        i += 1
    }
    return true
}

fn did_name(i: int) -> str {
    if i == LD_ROTATE() { return "test at the end" }
    if i == LD_HOIST() { return "moved in front" }
    if i == LD_EASE() { return "checks known" }
    if i == LD_CHECK() { return "checks in front" }
    if i == LD_CELL() { return "cells in registers" }
    if i == LD_UNSWITCH() { return "conditions in front" }
    if i == LD_PEEL() { return "first round apart" }
    if i == LD_WRITE_OUT() { return "written out" }
    if i == LD_DELETE() { return "removed" }
    if i == LD_VECTOR() { return "vector loops" }
    if i == LD_UNROLL() { return "unrolled" }
    if i == LD_POINTER() { return "pointers" }
    if i == LD_TURN() { return "checks for a whole turn" }
    if i == LD_TWIN() { return "two rounds side by side" }
    if i == LD_COUNTS() { return "bytes counted in tables" }
    if i == LD_RUNNING() { return "running sums by fours" }
    if i == LD_SAMPLES() { return "private maps sampled" }
    if i == LD_QUADRATIC() { return "exact polynomial indices" }
    if i == LD_ROUNDS() { return "repeated interval updates" }
    if i == LD_FILTER() { return "record filters" }
    if i == LD_CHANNEL() { return "grouped channel transfers" }
    if i == LD_SWEEPS() { return "grouped pointwise updates" }
    if i == LD_TEXT() { return "UTF-8 across byte edits" }
    if i == LD_CHAIN() { return "reversed chains" }
    if i == LD_BISECT() { return "batched binary search" }
    if i == LD_DELTA() { return "incremental exact sums" }
    if i == LD_SYMBOLS() { return "symbols out of a table" }
    return "other"
}

fn tool_report(m: Ir, mut g: Cfg) {
    lp_room(g.w.did, LD_LAST())
    mut o = bytes_new(256)
    mut n = 0
    while n < g.w.x.notes.n {
        put_str(o, "loop in ")
        put_name(o, m.names, m.fun.name[g.w.x.notes.d[n]])
        put_str(o, ": ")
        if g.w.x.notes.d[n + 2] != 0 { put_str(o, vec_reason(g.w.x.notes.d[n + 2])) } else {
            put_int(o, g.w.x.notes.d[n + 3])
            put_str(o, " rounds in a vector, ")
            put_int(o, g.w.x.notes.d[n + 4])
            put_str(o, " vectors in a turn")
        }
        put(o, 10)
        n += VEC_NOTE()
    }
    mut i = 0
    while i < LD_LAST() {
        if g.w.did.d[i] > 0 {
            put_str(o, did_name(i))
            put_str(o, ": ")
            put_int(o, g.w.did.d[i])
            put(o, 10)
        }
        i += 1
    }
    write_out(2, o)
}

// Runs the passes named by the letters: l = loop_opt, v = vec_opt; s reports what was done
fn tool_run(mut m: Ir, letters: str, path: str) -> int {
    mut g = cfg_new()
    mut i = 0
    while i < len(letters) {
        mut f = 0
        if letters[i] == 115 {
            tool_report(m, g)
            return 0
        }
        while f < m.fun.n {
            if m.fun.first[f] >= 0 { if letters[i] == 108 { loop_opt(m, g, f) } else { vec_opt(m, g, f) } }
            f += 1
        }
        if !verify_ir(m) { return tool_fail(m, if letters[i] == 108 { "after loop_opt" } else { "after vec_opt" }, path) }
        i += 1
    }
    return 0
}

fn tool_one(path: str, letters: str, out: str) -> int {
    let text = read_file(path)
    if text.n < 0 { die("cannot read the file") }
    mut m = ir_new()
    read_ir(m, text)
    if m.bad == 0 { verify_ir(m) }
    if m.bad != 0 { return tool_fail(m, "input", path) }
    if tool_run(m, letters, path) != 0 { return 1 }
    mut o = bytes_new(65536)
    put_ir(o, m)
    if len(out) == 0 { return write_out(1, o) }
    let fd = io_open(out, 1)
    if fd < 0 { die("cannot write the result") }
    // Opening keeps what an older file holds behind the new text
    if io_truncate(fd, 0) != 0 { die("cannot write the result") }
    let code = write_out(fd, o)
    io_close(fd)
    return code
}

// tool_loops LETTERS FILE...    each FILE.rir gives FILE.opt; one file alone goes to standard output
fn main() -> int {
    if io_argc() < 2 { die("usage: tool_loops lv FILE.rir...") }
    let letters = io_arg(0)
    if io_argc() == 2 { return tool_one(io_arg(1), letters, "") }
    mut code = 0
    mut i = 1
    while i < io_argc() {
        code = max2(code, tool_one(io_arg(i), letters, io_arg(i + 1)))
        i += 2
    }
    return code
}
