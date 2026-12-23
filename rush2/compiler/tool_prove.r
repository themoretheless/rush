// tool_prove [-v] [-d] [-i] [-s] [-t] FILE...   proves the obligations of a program and prints for every function what is left
//   -v  also what is proved
//   -d  also every goal with the facts that are known at its place
//   -i  what was tried for the heads of loops
//   -s  goals that are left as statements for compiler/provetest.r
//   -l  the functions of the library that the program uses as well, -n with the name of each function before it is walked
//   -q  as `rush check`: proofs only where the author has said something, a quick walk everywhere else
//   -x  proves nothing: what the work before the proofs costs
//   -t  compares with the remarks in the program: `//~ kept index, refuted assert` at the end of a line names the answers of the obligations on this
//       line that are not proved. Prints the differences and one line with counts; the status is 1 when something differs
// Files whose names begin with std/ are the library.

fn pt_read(mut f: Front, first: int) {
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    for i in irange(first, io_argc()) {
        let text = read_file(io_arg(i))
        if text.n < 0 { die("cannot read a file") }
        file_add(f, name_of_str(f.nm, io_arg(i)), text)
    }
    for j in irange(0, f.src.starts.n) { lex_file(f, lx, j) }
    for k in irange(0, f.src.starts.n) {
        ints_push(f.mods, parse_file(f, p, k))
        ints_push(f.modfile, k)
    }
}

// ---- remarks -------------------------------------------------------------------------------------------------------------
// The number of the word at `at` among the outcomes (kind = false) or kinds of goals, 0 = none of them
fn pt_word(f: Front, at: int, to: int, kind: bool) -> int {
    for k in irange(1, if kind { 21 } else { 8 }) {
        let w = if kind { go_word(k) } else { outcome_word(k) }
        let n = len(w)
        if n == to - at {
            mut same = true
            for i in irange(0, n) { if f.src.text.d[at + i] != w[i] { same = false } }
            if same { return k }
        }
    }
    return 0
}

fn pt_end(f: Front, at: int, end: int) -> int {
    mut p = at
    while p < end && ((f.src.text.d[p] >= 97 && f.src.text.d[p] <= 122) || f.src.text.d[p] == 95) { p += 1 }
    return p
}

// All remarks of the text from `at` to `end`: 256 * line + 32 * outcome + kind
fn pt_remarks(mut f: Front, at: int, end: int, mut out: Ints) {
    mut p = at
    while p + 2 < end {
        if f.src.text.d[p] == 47 && f.src.text.d[p + 1] == 47 && f.src.text.d[p + 2] == 126 {
            let line = line_of(f, p)
            p += 3
            while p < end && f.src.text.d[p] != 10 {
                let q = pt_end(f, p, end)
                if q > p {
                    let a = pt_word(f, p, q, false)
                    let r = pt_end(f, q + 1, end)
                    let b = pt_word(f, q + 1, r, true)
                    if a == 0 || b == 0 { ints_push(out, line * 256) } else { ints_push(out, line * 256 + a * 32 + b) }
                    p = r
                } else { p += 1 }
            }
        }
        p += 1
    }
}

fn pt_sort(mut a: Ints) {
    for i in irange(1, a.n) {
        let x = a.d[i]
        mut j = i
        while j > 0 && a.d[max2(j - 1, 0)] > x { a.d[j] = a.d[j - 1] ; j -= 1 }
        a.d[j] = x
    }
    mut n = 0
    for k in irange(0, a.n) { if n == 0 || a.d[max2(n - 1, 0)] != a.d[k] { a.d[n] = a.d[k] ; n += 1 } }
    a.n = n
}

fn pt_difference(mut b: Bytes, x: int, text: str) {
    put_str(b, "  line ") ; put_int(b, x / 256) ; put_str(b, text)
    if x % 256 == 0 { put_str(b, "a remark nobody can read") } else { put_str(b, outcome_word(x / 32 % 8)) ; put(b, 32) ; put_str(b, go_word(x % 32)) }
    put(b, 10)
}

fn pt_compare(mut b: Bytes, mut f: Front, o: Ob) -> int {
    mut want = ints_new(64)
    mut got = ints_new(64)
    let last = f.src.starts.n - 1
    pt_remarks(f, f.src.starts.d[last], f.src.text.n, want)
    for i in irange(0, o.go.key.n) {
        let at = f.ast.at.d[o.go.key.d[i] / 32]
        let out = o.go.val.d[i]
        let k = o.go.key.d[i] & 31
        // Three kinds are called requires
        let named = if k == GO_OWED() || k == GO_MUST() { GO_REQUIRES() } else { k }
        // Proved with the help of clauses that nobody tests: open for everybody else
        let shown = if out == OUT_IF() { OUT_OPEN() } else { out }
        if out != OUT_PROVED() && out != OUT_TRUSTED() && !(out == OUT_IF() && k == GO_INV()) && at >= f.src.starts.d[last] { ints_push(got, line_of(f, at) * 256 + shown * 32 + named) }
    }
    pt_sort(want)
    pt_sort(got)
    mut i = 0
    mut j = 0
    mut bad = 0
    while i < want.n || j < got.n {
        let x = if i < want.n { want.d[i] } else { 1 << 60 }
        let y = if j < got.n { got.d[j] } else { 1 << 60 }
        if x == y { i += 1 ; j += 1 } else {
            bad += 1
            if x < y { pt_difference(b, x, ": expected ") ; i += 1 } else { pt_difference(b, y, ": found ") ; j += 1 }
        }
    }
    return bad
}

fn main() -> int {
    mut f = front_new()
    mut first = 0
    mut all = false
    mut deep = false
    mut texts = false
    mut test = false
    mut loops = false
    mut lib = false
    mut quick = false
    mut nothing = false
    mut names = false
    while first < io_argc() && io_arg(first)[0] == 45 {
        let a = io_arg(first)[1]
        if a == 118 { all = true }
        if a == 100 { deep = true }
        if a == 105 { loops = true }
        if a == 115 { texts = true ; test = true }
        if a == 116 { test = true }
        if a == 108 { lib = true }
        if a == 113 { quick = true }
        if a == 120 { nothing = true }
        if a == 110 { lib = true ; names = true }
        first += 1
    }
    pt_read(f, first)
    collect(f)
    sig_all(f, 0)
    check_program(f, false)
    say_end(f)
    mut b = bytes_new(65536)
    mut e = bytes_new(4096)
    if f.dg.code.n > 0 { diags_text(f, e) ; write_out(2, e) }
    let told = f.dg.errors.n
    mut o = ob_new(f)
    if quick { o.sm.full = 0 }
    mut bodies = 0
    mut steps = 0
    for d in irange(1, if nothing { 1 } else { f.de.kind.n }) {
        if (pkg_of(f, d) != 1 || lib && f.de.state.d[d] >= 4) && (f.de.kind.d[d] == D_FN() || f.de.kind.d[d] == D_TEST() || f.de.kind.d[d] == D_BENCH()) {
            if names { obs_fn_name(b, f, d) ; put(b, 10) ; write_out(2, b) ; b.n = 0 }
            let from = o.go.key.n
            prove_body(f, o, d)
            bodies += 1
            steps += ST_BODY() - o.x.steps
            if o.go.key.n > from && !test {
                obs_fn_name(b, f, d)
                put(b, 10)
                obs_answers(b, f, o, from, all)
            }
            if texts { for h in irange(0, o.go.n.n) { if o.go.out.d[h] != OUT_PROVED() { obs_statement(b, f, o, h) } } }
            if loops { obs_loops(b, f, o) }
            if deep { for g in irange(0, o.go.n.n) { obs_all(b, f, o, g) } }
        }
    }
    mut bad = 0
    if test && !texts {
        bad = pt_compare(b, f, o)
        if told > 0 { bad += 1 ; put_str(b, "  the program has errors") ; put(b, 10) }
        put_int(b, bodies) ; put_str(b, " bodies, ") ; put_int(b, o.go.key.n) ; put_str(b, " obligations, ") ; put_int(b, bad) ; put_str(b, " differences, ") ; put_int(b, steps) ; put_str(b, " steps") ; put(b, 10)
    }
    write_out(1, b)
    if told < f.dg.errors.n && !test {
        say_end(f)
        e.n = 0
        diags_text(f, e)
        write_out(1, e)
    }
    return b2i(bad > 0)
}
