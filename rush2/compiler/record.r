// nn.value_and_grad, nn.grad, nn.check_grad (docs/grad.md): the program is written anew with recorded copies of what they call.
//
// After a program was checked without a mistake, record_write looks for these calls. The function that is handed over, and every function of
// the program that it calls with something that depends on the parameters, gets a second form, in which a tensor of f32 is a `record.Rec`,
// and so is a number that was computed from one. Structures with tensors get a second form as well, and a function that turns the
// first into the second. All of it is text at the end of the file; the calls name the second forms. Then everything is read again, so the
// types of the copies are checked like those of any other code, and nothing behind the checker knows about it.
//
// Three words: an expression is TOUCHED when a variable that holds something recorded stands in it. It is RECORDED when it is touched and its
// type is f32 or holds tensors of f32. A tensor that is not touched becomes a constant of the tape where it meets the recorded ones (`rec_t.lift`).
// What a Rec cannot do is refused here, with the expression as the author wrote it (E0350).

struct Recs {
    at: Ints, to: Ints, from: Ints, size: Ints, text: Bytes,    // edits of the copy that is being made, positions in f.src.text
    out: Bytes, outfile: int, home: int,                         // what goes to the end of the file outfile; the file of a call, for types that no file declares
    fns: Ints,                                                   // copies of functions: declaration, bits of the f32 parameters that are recorded, name; done as far as `made`
    made: int,
    tys: Ints, tmade: int,                                       // types with an enter function: type
    var: Ints,                                                   // by local: 1 = holds something recorded
    want: int, d: int,                                           // 1 = the function gives a recorded number; its declaration
    self: int,                                                   // 1 = inside of a copy of a method: self has another name
    file: Ints, start: Ints, len: Ints, all: Bytes,              // texts for the ends of files
    bad: int
}

fn recs_new() -> Recs {
    return Recs { at: ints_new(64), to: ints_new(64), from: ints_new(64), size: ints_new(64), text: bytes_new(1024), out: bytes_new(1024), outfile: 0, home: 0, fns: ints_new(16), made: 0,
                  tys: ints_new(16), tmade: 0, var: ints_new(256), want: 0, d: 0, self: 0, file: ints_new(8), start: ints_new(8), len: ints_new(8), all: bytes_new(4096), bad: 0 }
}

// ---- edits -------------------------------------------------------------------------------------------------------------------------------
// The text that is said between edit_open and edit_close stands in the place of at..to
fn rec_open(mut r: Recs, at: int, to: int) {
    ints_push(r.at, at)
    ints_push(r.to, to)
    ints_push(r.from, r.text.n)
    ints_push(r.size, 0)
}
fn rec_close(mut r: Recs) { r.size.d[r.size.n - 1] = r.text.n - r.from.d[r.from.n - 1] }
fn rec_edit(mut r: Recs, at: int, to: int, s: str) {
    rec_open(r, at, to)
    put_str(r.text, s)
    rec_close(r)
}

// The source from a to b with the edits from `first` on, which are taken away. Edits at one place keep the order in which they were made
fn rec_copy(f: Front, mut r: Recs, mut o: Bytes, first: int, a: int, b: int) {
    mut p = a
    mut last = 0 - 1
    mut lastx = 0 - 1
    while true {
        // the next edit behind (last, lastx) in the order of places, then of numbers
        mut best = 0 - 1
        for x in irange(first, r.at.n) {
            let after = r.at.d[x] > last || (r.at.d[x] == last && x > lastx)
            if after && (best < 0 || r.at.d[x] < r.at.d[best]) { best = x }
        }
        if best < 0 { break }
        if r.at.d[best] >= p {
            put_slice(o, f.src.text.d, p, r.at.d[best] - p)
            p = r.at.d[best]
        }
        put_slice(o, r.text.d, r.from.d[best], r.size.d[best])
        p = max2(p, r.to.d[best])
        last = r.at.d[best]
        lastx = best
    }
    put_slice(o, f.src.text.d, p, b - p)
    r.at.n = first
    r.to.n = first
    r.from.n = first
    r.size.n = first
}

fn rec_refuse(mut f: Front, mut r: Recs, n: int, why: str) {
    if r.bad == 1 { return }
    r.bad = 1
    err(f, 350, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "`")
    say_source(f, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "` cannot be recorded: ")
    say(f, why)
}
// ---- types -------------------------------------------------------------------------------------------------------------------------------
fn is_tensor32(f: Front, ty: int) -> bool {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_NOM() || f.ty.a.d[t] != f.lang.d[LANG_TENSOR()] || f.ty.a.d[t] == 0 { return false }
    return tl_len(f.ty, f.ty.b.d[t]) > 0 && ty_head(f.ty, tl_at(f.ty, f.ty.b.d[t], 0)) == TY_F32()
}

// 1 = f32, 2 = holds tensors of f32, 0 = neither
fn rec_class(mut f: Front, ty: int) -> int {
    if ty_head(f.ty, ty) == TY_F32() { return 1 }
    mut seen = ints_new(16)
    return if holds_tensor(f, ty, seen) { 2 } else { 0 }
}

fn holds_tensor(mut f: Front, ty: int, mut seen: Ints) -> bool {
    let t = ty_head(f.ty, ty)
    if t <= TY_LAST_FIXED() { return false }
    for i in irange(0, seen.n) { if seen.d[i] == t { return false } }
    ints_push(seen, t)
    let k = f.ty.kind.d[t]
    let a = f.ty.a.d[t]
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() || k == K_MUT() { return holds_tensor(f, a, seen) }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, a)) { if holds_tensor(f, tl_at(f.ty, a, i), seen) { return true } }
        return false
    }
    if k != K_NOM() { return false }
    if is_tensor32(f, t) { return true }
    for i in irange(0, tl_len(f.ty, f.ty.b.d[t])) { if holds_tensor(f, tl_at(f.ty, f.ty.b.d[t], i), seen) { return true } }
    if f.de.kind.d[a] != D_STRUCT() || pkg_of(f, a) == 1 { return false }
    for i in irange(0, info(f, a, I_NFIELDS())) { if holds_tensor(f, field_type(f, t, a, field_rec(f, a, i)), seen) { return true } }
    return false
}

// A structure of the program that holds tensors: it has a second form
fn rec_struct(mut f: Front, ty: int) -> bool {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_NOM() { return false }
    let d = f.ty.a.d[t]
    return f.de.kind.d[d] == D_STRUCT() && pkg_of(f, d) != 1 && rec_class(f, t) == 2
}

fn put_second(mut o: Bytes, f: Front, d: int) {
    put_name(o, f.nm, f.de.name.d[d])
    put_str(o, "_recorded_")
    put_int(o, d)
}

// put_type cuts what stands behind the first 4,000 bytes of its buffer
fn put_whole_type(mut o: Bytes, f: Front, ty: int) {
    mut b = bytes_new(64)
    put_type(b, f, ty)
    put_slice(o, b.d, 0, b.n)
}

// The second form of a type
fn put_rec_type(mut o: Bytes, mut f: Front, ty: int) {
    let t = ty_head(f.ty, ty)
    if t == TY_F32() || rec_class(f, t) == 0 { put_whole_type(o, f, t) ; return }
    let k = f.ty.kind.d[t]
    let a = f.ty.a.d[t]
    let b = f.ty.b.d[t]
    if is_tensor32(f, t) {
        put_str(o, "record.Rec<")
        put_whole_type(o, f, tl_at(f.ty, b, 1))
        put(o, 62)
        return
    }
    if rec_struct(f, t) { put_second(o, f, a) ; return }
    if k == K_TUPLE() {
        put(o, 40)
        for i in irange(0, tl_len(f.ty, a)) { if i > 0 { put_str(o, ", ") } ; put_rec_type(o, f, tl_at(f.ty, a, i)) }
        put(o, 41)
        return
    }
    if k == K_RUN() || k == K_ARR() {
        put(o, 91)
        put_rec_type(o, f, a)
        if k == K_ARR() { put_str(o, "; ") ; put_whole_type(o, f, b) }
        put(o, 93)
        return
    }
    if k == K_NOM() {
        put_name(o, f.nm, f.de.name.d[a])
        put(o, 60)
        for i in irange(0, tl_len(f.ty, b)) { if i > 0 { put_str(o, ", ") } ; put_rec_type(o, f, tl_at(f.ty, b, i)) }
        put(o, 62)
        return
    }
    put_whole_type(o, f, t)
}

// The number of the function that brings values of this type onto the tape
fn rec_enter(mut r: Recs, f: Front, ty: int) -> int {
    let t = ty_head(f.ty, ty)
    for i in irange(0, r.tys.n) { if r.tys.d[i] == t { return i } }
    return ints_push(r.tys, t)
}

// The value `what` of type ty on the tape, as an expression; depth: names of the closures
fn put_entered(mut o: Bytes, mut f: Front, mut r: Recs, ty: int, what: Bytes, depth: int) {
    let t = ty_head(f.ty, ty)
    if rec_class(f, t) != 2 { put_slice(o, what.d, 0, what.n) ; return }
    let k = f.ty.kind.d[t]
    let a = f.ty.a.d[t]
    let b = f.ty.b.d[t]
    if is_tensor32(f, t) || rec_struct(f, t) {
        if is_tensor32(f, t) { put_str(o, "rec_t.enter(") } else {
            put_str(o, "enter_recorded_")
            put_int(o, rec_enter(r, f, t))
            put_str(o, "(rec_t, ")
        }
        put_slice(o, what.d, 0, what.n)
        put_str(o, ", leaf)")
        return
    }
    mut v = bytes_new(32)
    if k == K_TUPLE() || k == K_ARR() {
        let n = if k == K_TUPLE() { tl_len(f.ty, a) } else { f.ty.a.d[ty_head(f.ty, b)] }
        put(o, if k == K_TUPLE() { 40 } else { 91 })
        for i in irange(0, min2(n, 256)) {
            if i > 0 { put_str(o, ", ") }
            v.n = 0
            put_slice(v, what.d, 0, what.n)
            put(v, if k == K_TUPLE() { 46 } else { 91 })
            put_int(v, i)
            if k == K_ARR() { put(v, 93) }
            put_entered(o, f, r, if k == K_TUPLE() { tl_at(f.ty, a, i) } else { a }, v, depth)
        }
        put(o, if k == K_TUPLE() { 41 } else { 93 })
        return
    }
    // lists and options: element by element
    let inner = if k == K_NOM() { tl_at(f.ty, b, 0) } else { a }
    put_slice(o, what.d, 0, what.n)
    put_str(o, ".map(|v")
    put_int(o, depth)
    put_str(o, "| ")
    put(v, 118)
    put_int(v, depth)
    put_entered(o, f, r, inner, v, depth + 1)
    put(o, 41)
    if k != K_NOM() || a != f.lang.d[LANG_OPTION()] {
        put_str(o, ".collect<List<")
        put_rec_type(o, f, inner)
        put_str(o, ">>()")
    }
}

// ---- which variables and expressions are recorded -----------------------------------------------------------------------------------------
fn rec_is(r: Recs, x: int) -> bool { return x < r.var.n && r.var.d[x] == 1 }
fn rec_mark(mut r: Recs, x: int) { while r.var.n <= x { ints_push(r.var, 0) } ; r.var.d[x] = 1 }

fn touched(f: Front, r: Recs, n: int) -> bool {
    if n == 0 { return false }
    if f.ast.k.d[n] == N_NAME() { return rk(f.ast.rf.d[n]) == RK_LOCAL() && rec_is(r, rnum(f.ast.rf.d[n])) }
    mut w = ints_new(8)
    kids(f.ast, w, n)
    for i in irange(0, w.n) { if touched(f, r, w.d[i]) { return true } }
    return false
}
fn recorded(mut f: Front, r: Recs, n: int) -> bool {
    if n == 0 { return false }
    let class = rec_class(f, f.ast.ty.d[n])
    if class == 0 || !touched(f, r, n) || gives_plain(f, r, n) { return false }
    return class == 2 || number_from(f, r, n)
}
// A call that gets nothing recorded gives nothing recorded, also when an argument was read from a shape: Tensor.full([x.shape[0]], 3.0)
fn gives_plain(mut f: Front, r: Recs, n: int) -> bool {
    if f.ast.k.d[n] != N_CALL() { return false }
    let kind = rk(f.ast.rf.d[n])
    if kind != RK_DECL() && kind != RK_METHOD() { return false }
    if kind == RK_METHOD() { if recorded(f, r, f.ast.a.d[f.ast.a.d[n]]) { return false } }
    return !rec_any_arg(f, r, f.ast.b.d[n])
}
// Is the number n computed from something recorded? A field of a structure never is: `self.gain * 2`
fn number_from(mut f: Front, r: Recs, n: int) -> bool {
    if n == 0 { return false }
    let k = f.ast.k.d[n]
    if k == N_NAME() { return touched(f, r, n) }
    if k == N_FIELD() { return rec_class(f, f.ast.ty.d[n]) == 2 && touched(f, r, n) }
    if k == N_BLOCK() { return number_from(f, r, f.ast.b.d[n]) }
    if k == N_IF() || k == N_CONST_IF() { return number_from(f, r, f.ast.b.d[n]) || number_from(f, r, f.ast.c.d[n]) }
    if k == N_ARG() { return number_from(f, r, f.ast.a.d[n]) }
    if k == N_ARM() { return number_from(f, r, f.ast.c.d[n]) }
    if k == N_MATCH() {
        for i in irange(0, list_len(f.ast, f.ast.b.d[n])) { if number_from(f, r, list_at(f.ast, f.ast.b.d[n], i)) { return true } }
        return false
    }
    if rec_class(f, f.ast.ty.d[n]) != 1 { return recorded(f, r, n) }
    if k == N_CALL() { if rk(f.ast.rf.d[n]) == RK_METHOD() { if recorded(f, r, f.ast.a.d[f.ast.a.d[n]]) { return true } } }
    if k == N_TUPAT() { return touched(f, r, n) }
    mut w = ints_new(8)
    kids(f.ast, w, n)
    for i in irange(0, w.n) { if number_from(f, r, w.d[i]) { return true } }
    return false
}

// Marks every variable below n that holds tensors, then numbers that get something recorded, until nothing new is found
fn rec_vars(mut f: Front, mut r: Recs, n: int) {
    mut more = true
    rec_tensors(f, r, n)
    while more { more = rec_numbers(f, r, n) }
}
fn rec_tensors(mut f: Front, mut r: Recs, n: int) {
    if (f.ast.k.d[n] == P_BIND() || f.ast.k.d[n] == P_RUN()) && rk(f.ast.rf.d[n]) == RK_LOCAL() {
        let x = rnum(f.ast.rf.d[n])
        if rec_class(f, f.lo.ty.d[x]) == 2 { rec_mark(r, x) }
    }
    mut w = ints_new(8)
    kids(f.ast, w, n)
    for i in irange(0, w.n) { rec_tensors(f, r, w.d[i]) }
}
fn rec_numbers(mut f: Front, mut r: Recs, n: int) -> bool {
    mut found = false
    let k = f.ast.k.d[n]
    if k == N_LET() && f.ast.c.d[n] != 0 { found = rec_bind(f, r, f.ast.a.d[n], f.ast.c.d[n]) }
    if k == N_ASSIGN() && f.ast.k.d[f.ast.a.d[n]] == N_NAME() {
        let a = f.ast.a.d[n]
        if rk(f.ast.rf.d[a]) == RK_LOCAL() && !rec_is(r, rnum(f.ast.rf.d[a])) && rec_class(f, f.ast.ty.d[a]) == 1 && recorded(f, r, f.ast.c.d[n]) { rec_mark(r, rnum(f.ast.rf.d[a])) ; found = true }
    }
    mut w = ints_new(8)
    kids(f.ast, w, n)
    for i in irange(0, w.n) { if rec_numbers(f, r, w.d[i]) { found = true } }
    return found
}
// let p = e: the numbers in p are recorded where the parts of e are
fn rec_bind(mut f: Front, mut r: Recs, p: int, e: int) -> bool {
    let k = f.ast.k.d[p]
    if k == P_BIND() && rk(f.ast.rf.d[p]) == RK_LOCAL() {
        let x = rnum(f.ast.rf.d[p])
        if rec_is(r, x) || rec_class(f, f.lo.ty.d[x]) != 1 || !touched(f, r, e) { return false }
        if rec_class(f, f.ast.ty.d[e]) == 1 { if !recorded(f, r, e) { return false } }
        rec_mark(r, x)
        return true
    }
    if k != P_TUPLE() { return false }
    mut found = false
    let same = f.ast.k.d[e] == N_TUPLE()
    for i in irange(0, list_len(f.ast, f.ast.a.d[p])) {
        if rec_bind(f, r, list_at(f.ast, f.ast.a.d[p], i), if same { list_at(f.ast, f.ast.a.d[e], i) } else { e }) { found = true }
    }
    return found
}

// ---- expressions and statements ------------------------------------------------------------------------------------------------------------
// Makes the edits for node n. want = 1: a number that is not recorded has to become one
fn rec_node(mut f: Front, mut r: Recs, n: int, want: int) {
    if n == 0 || r.bad == 1 { return }
    let k = f.ast.k.d[n]
    let at = f.ast.at.d[n]
    let to = f.ast.to.d[n]
    let class = if k < N_RETURN() || k == N_BLOCK() { rec_class(f, f.ast.ty.d[n]) } else { 0 }
    if k == N_ARG() { rec_node(f, r, f.ast.a.d[n], want) ; return }
    // Blocks and branches hand the wish on
    if k == N_BLOCK() {
        for i in irange(0, list_len(f.ast, f.ast.a.d[n])) { rec_node(f, r, list_at(f.ast, f.ast.a.d[n], i), 0) }
        rec_node(f, r, f.ast.b.d[n], want)
        return
    }
    if k == N_IF() || k == N_CONST_IF() {
        let w = if want == 1 || (class == 1 && recorded(f, r, n)) { 1 } else { 0 }
        rec_node(f, r, f.ast.a.d[n], 0)
        rec_node(f, r, f.ast.b.d[n], w)
        rec_node(f, r, f.ast.c.d[n], w)
        return
    }
    if k == N_MATCH() {
        let w = if want == 1 || (class == 1 && recorded(f, r, n)) { 1 } else { 0 }
        rec_node(f, r, f.ast.a.d[n], 0)
        for i in irange(0, list_len(f.ast, f.ast.b.d[n])) {
            let arm = list_at(f.ast, f.ast.b.d[n], i)
            rec_node(f, r, f.ast.b.d[arm], 0)
            rec_node(f, r, f.ast.c.d[arm], w)
        }
        return
    }
    if k == N_RETURN() { rec_node(f, r, f.ast.a.d[n], r.want) ; return }
    if k == N_LET() { rec_let(f, r, n) ; return }
    if k == N_ASSIGN() { rec_assign(f, r, n) ; return }
    if k == N_CLOSURE() && touched(f, r, n) {
        for i in irange(0, list_len(f.ast, f.ast.a.d[n])) { rec_written(f, r, f.ast.b.d[list_at(f.ast, f.ast.a.d[n], i)], 0) }
        rec_node(f, r, f.ast.c.d[n], 0)
        return
    }
    if k >= P_WILD() && k <= P_OR() { return }
    if !touched(f, r, n) {
        if class == 2 { rec_lift(f, r, n) ; return }
        if k == N_TUPLE() && want == 1 { for i in irange(0, list_len(f.ast, f.ast.a.d[n])) { rec_node(f, r, list_at(f.ast, f.ast.a.d[n], i), 1) } ; return }
        if class == 1 && want == 1 {
            rec_edit(r, at, at, "rec_t.number(")
            rec_edit(r, to, to, ")")
            return
        }
        // Statements around something that is recorded inside of a variable of its own have been looked at by now
        if k == N_FOR() || k == N_WHILE() || k == N_LOOP() || k == N_DO() { rec_kids(f, r, n) }
        return
    }
    // It is touched, and yet a plain number: a field with a factor
    if class == 1 && want == 1 && !recorded(f, r, n) {
        rec_edit(r, at, at, "rec_t.number(")
        rec_node(f, r, n, 0)
        rec_edit(r, to, to, ")")
        return
    }
    if class == 2 && gives_plain(f, r, n) {
        rec_lift(f, r, n)
        rec_inside(f, r, n)
        return
    }
    if k == N_TUPLE() { for i in irange(0, list_len(f.ast, f.ast.a.d[n])) { rec_node(f, r, list_at(f.ast, f.ast.a.d[n], i), want) } ; return }
    if k == N_NAME() {
        if r.self == 1 && name_is(f.nm, f.ast.a.d[n], "self") { rec_edit(r, at, to, "self_r") }
        return
    }
    if k == N_BIN() { rec_binary(f, r, n) ; return }
    if k == N_CHAIN() {
        for i in irange(0, list_len(f.ast, f.ast.a.d[n])) {
            if i % 2 == 0 && recorded(f, r, list_at(f.ast, f.ast.a.d[n], i)) { rec_refuse(f, r, n, "a comparison has no derivative") }
        }
        rec_kids(f, r, n)
        return
    }
    if k == N_UN() {
        if class > 0 && f.ast.a.d[n] != OP_NEG() { rec_refuse(f, r, n, "only `-` stands in front of a tensor") }
        rec_kids(f, r, n)
        return
    }
    if k == N_FIELD() || k == N_TUPAT() {
        let kind = rk(f.ast.rf.d[n])
        let shape = is_tensor32(f, seen_type(f, f.ast.a.d[n]))
        if kind != RK_FIELD() && !(kind == RK_BUILTIN() && shape) { rec_refuse(f, r, n, "nn.value_and_grad does not know this member") }
        if shape && !(k == N_FIELD() && name_is(f.nm, f.ast.b.d[n], "shape")) { rec_refuse(f, r, n, "of a tensor only `shape` is known") }
        rec_node(f, r, f.ast.a.d[n], 0)
        return
    }
    if k == N_INDEX() { rec_index(f, r, n) ; return }
    if k == N_CALL() {
        if want == 1 && rk(f.ast.rf.d[n]) == RK_VARIANT() { for i in irange(0, list_len(f.ast, f.ast.b.d[n])) { rec_node(f, r, list_at(f.ast, f.ast.b.d[n], i), 1) } ; return }
        rec_call(f, r, n)
        return
    }
    if k == N_FMT() {
        if recorded(f, r, f.ast.a.d[n]) { rec_refuse(f, r, n, "it has no text while it is recorded; print the loss that value_and_grad gives") }
        rec_kids(f, r, n)
        return
    }
    if k == N_TLET() || k == N_REDUCE() { rec_refuse(f, r, n, "index notation has no recorded form yet; use the functions of whole tensors and those of nn") ; return }
    if k == N_ARRAY() || k == N_FOR() || k == N_WHILE() || k == N_LOOP() || k == N_DO() || k == N_ASSERT() || k == N_FSTR() || k == N_TRY() || k == N_MUT() ||
       k == N_IS() || k == N_LETCOND() || k == N_RANGE() || k == N_FROMEND() || k == N_BREAK() || k == N_CPAR() { rec_kids(f, r, n) ; return }
    rec_refuse(f, r, n, "nn.value_and_grad knows + - * /, functions of whole tensors, the functions of nn, loops over lists and ranges, and functions made of these")
}

fn rec_kids(mut f: Front, mut r: Recs, n: int) {
    mut w = ints_new(8)
    kids(f.ast, w, n)
    for i in irange(0, w.n) { rec_node(f, r, w.d[i], 0) }
}

// A value that nothing recorded stands in goes onto the tape as a constant
fn rec_lift(mut f: Front, mut r: Recs, n: int) {
    let t = ty_head(f.ty, seen_type(f, n))
    if f.ast.k.d[n] == N_NONE() { return }
    let at = f.ast.at.d[n]
    if is_tensor32(f, t) { rec_edit(r, at, at, "rec_t.lift(") } else {
        rec_open(r, at, at)
        put_str(r.text, "enter_recorded_")
        put_int(r.text, rec_enter(r, f, t))
        put_str(r.text, "(rec_t, ")
        rec_close(r)
    }
    rec_edit(r, f.ast.to.d[n], f.ast.to.d[n], if is_tensor32(f, t) { ")" } else { ", false)" })
}

fn rec_binary(mut f: Front, mut r: Recs, n: int) {
    let a = f.ast.b.d[n]
    let b = f.ast.c.d[n]
    let op = f.ast.a.d[n]
    if recorded(f, r, a) || recorded(f, r, b) {
        if op != OP_ADD() && op != OP_SUB() && op != OP_MUL() && op != OP_DIV() {
            rec_refuse(f, r, n, if op >= OP_EQ() && op <= OP_GE() { "a comparison has no derivative" } else { "only + - * / are known" })
        }
        let x = rec_class(f, seen_type(f, a))
        let y = rec_class(f, seen_type(f, b))
        if (x == 1 && y == 2 && recorded(f, r, a)) || (x == 2 && y == 1 && recorded(f, r, b)) { rec_refuse(f, r, n, "a number that depends on the parameters goes with numbers only, not with a whole tensor") }
    }
    rec_node(f, r, a, 0)
    rec_node(f, r, b, 0)
}

fn rec_let(mut f: Front, mut r: Recs, n: int) {
    let p = f.ast.a.d[n]
    let is_var = f.ast.k.d[p] == P_BIND() && rk(f.ast.rf.d[p]) == RK_LOCAL() && rec_is(r, rnum(f.ast.rf.d[p]))
    let ty = f.ast.b.d[n]
    if is_var && ty != 0 {
        if rec_class(f, f.lo.ty.d[rnum(f.ast.rf.d[p])]) == 1 { rec_edit(r, f.ast.at.d[ty], f.ast.to.d[ty], "record.Rec<[1]>") } else { rec_written(f, r, ty, 0) }
    }
    let number = is_var && rec_class(f, f.lo.ty.d[rnum(f.ast.rf.d[p])]) == 1
    rec_node(f, r, f.ast.c.d[n], b2i(number))
    rec_node(f, r, f.ast.d.d[n], 0)
}

fn rec_assign(mut f: Front, mut r: Recs, n: int) {
    let a = f.ast.a.d[n]
    let c = f.ast.c.d[n]
    if !recorded(f, r, a) {
        if recorded(f, r, c) { rec_refuse(f, r, n, "something recorded goes into a place that is not") }
        rec_node(f, r, a, 0)
        rec_node(f, r, c, 0)
        return
    }
    let op = f.ast.b.d[n]
    if op != 0 && op != OP_ADD() && op != OP_SUB() && op != OP_MUL() && op != OP_DIV() { rec_refuse(f, r, n, "only + - * / are known") }
    if op != 0 {
        rec_open(r, f.ast.to.d[a], f.ast.at.d[c])
        put_str(r.text, " = ")
        put_slice(r.text, f.src.text.d, f.ast.at.d[a], f.ast.to.d[a] - f.ast.at.d[a])
        put_str(r.text, if op == OP_ADD() { " + (" } else if op == OP_SUB() { " - (" } else if op == OP_MUL() { " * (" } else { " / (" })
        rec_close(r)
    }
    rec_node(f, r, c, b2i(rec_class(f, f.ast.ty.d[a]) == 1))
    if op != 0 { rec_edit(r, f.ast.to.d[c], f.ast.to.d[c], ")") }
}

fn rec_index(mut f: Front, mut r: Recs, n: int) {
    let a = f.ast.a.d[n]
    let list = f.ast.b.d[n]
    rec_node(f, r, a, 0)
    if !is_tensor32(f, seen_type(f, a)) {
        for i in irange(0, list_len(f.ast, list)) { rec_node(f, r, list_at(f.ast, list, i), 0) }
        return
    }
    let x = list_at(f.ast, list, 0)
    if list_len(f.ast, list) != 1 || f.ast.k.d[x] != N_RANGE() || f.ast.c.d[x] == 1 { rec_refuse(f, r, n, "of a tensor only whole parts t[a..b] have a recorded form yet") ; return }
    let from = f.ast.a.d[x]
    let end = f.ast.b.d[x]
    if from != 0 { if f.ast.k.d[from] == N_FROMEND() { rec_refuse(f, r, n, "a part is written t[a..b], counted from the front") } }
    if end != 0 { if f.ast.k.d[end] == N_FROMEND() { rec_refuse(f, r, n, "a part is written t[a..b], counted from the front") } }
    rec_edit(r, f.ast.to.d[a], if from != 0 { f.ast.at.d[from] } else { f.ast.at.d[x] }, ".part(")
    if from != 0 { rec_node(f, r, from, 0) } else { rec_edit(r, f.ast.at.d[x], f.ast.at.d[x], "0") }
    rec_edit(r, if from != 0 { f.ast.to.d[from] } else { f.ast.at.d[x] }, if end != 0 { f.ast.at.d[end] } else { f.ast.to.d[x] }, ", ")
    if end != 0 { rec_node(f, r, end, 0) } else {
        if f.ast.k.d[a] != N_NAME() { rec_refuse(f, r, n, "write the end of this part, or give the tensor a name") }
        rec_open(r, f.ast.to.d[x], f.ast.to.d[x])
        put_slice(r.text, f.src.text.d, f.ast.at.d[a], f.ast.to.d[a] - f.ast.at.d[a])
        put_str(r.text, ".shape[0]")
        rec_close(r)
    }
    rec_edit(r, f.ast.to.d[n] - 1, f.ast.to.d[n], ")")
}

// ---- calls ---------------------------------------------------------------------------------------------------------------------------------
fn in_module(f: Front, d: int, name: str) -> bool {
    if pkg_of(f, d) != 1 { return false }
    mut b = bytes_new(32)
    put_module(b, f, f.ix.mnode.d[f.de.mod.d[d]])
    let n = name_len_at(b, name)
    return n
}
// Does the path in b end with this name?
fn name_len_at(b: Bytes, name: str) -> bool {
    let n = len(name)
    if b.n < n { return false }
    for i in irange(0, n) { if b.d[b.n - n + i] != name[i] { return false } }
    return b.n == n || b.d[b.n - n - 1] == 46
}

fn one_of_words(f: Front, name: int, words: str) -> bool {
    mut at = 0
    mut b = bytes_new(32)
    put_name(b, f.nm, name)
    while at < len(words) {
        mut to = at
        while to < len(words) && words[to] != 32 { to += 1 }
        if to - at == b.n {
            mut same = true
            for i in irange(0, b.n) { if words[at + i] != b.d[i] { same = false } }
            if same { return true }
        }
        at = to + 1
    }
    return false
}

fn rec_args(mut f: Front, mut r: Recs, list: int) {
    for i in irange(0, list_len(f.ast, list)) { rec_node(f, r, list_at(f.ast, list, i), 0) }
}
// A number that is recorded among the arguments
fn rec_number_arg(mut f: Front, r: Recs, list: int) -> bool {
    for i in irange(0, list_len(f.ast, list)) {
        let x = f.ast.a.d[list_at(f.ast, list, i)]
        if recorded(f, r, x) && rec_class(f, f.ast.ty.d[x]) == 1 { return true }
    }
    return false
}
fn rec_any_arg(mut f: Front, r: Recs, list: int) -> bool {
    for i in irange(0, list_len(f.ast, list)) { if recorded(f, r, f.ast.a.d[list_at(f.ast, list, i)]) { return true } }
    return false
}

fn rec_call(mut f: Front, mut r: Recs, n: int) {
    let what = f.ast.a.d[n]
    let list = f.ast.b.d[n]
    let ref = f.ast.rf.d[n]
    let kind = rk(ref)
    let d = rnum(ref)
    if kind == RK_NEW() {
        if rec_number_arg(f, r, list) { rec_refuse(f, r, n, "a field of the type f32 cannot hold a number that is recorded") }
        if rec_struct(f, f.ast.ty.d[n]) {
            rec_open(r, f.ast.at.d[what], f.ast.to.d[what])
            put_second(r.text, f, f.ty.a.d[ty_head(f.ty, f.ast.ty.d[n])])
            rec_close(r)
        }
        rec_args(f, r, list)
        return
    }
    if kind == RK_VARIANT() || kind == RK_CALLVAL() { rec_args(f, r, list) ; return }
    if kind != RK_DECL() && kind != RK_METHOD() {
        if rec_any_arg(f, r, list) { rec_refuse(f, r, n, "nn.value_and_grad does not know this operation") }
        rec_kids(f, r, n)
        return
    }
    let obj = if kind == RK_METHOD() { f.ast.a.d[what] } else { 0 }
    if pkg_of(f, d) != 1 {
        if recorded(f, r, obj) || rec_any_arg(f, r, list) { rec_call_own(f, r, n, d, obj, list) } else { rec_inside(f, r, n) }
        return
    }
    let name = f.de.name.d[d]
    if obj == 0 {
        if !rec_any_arg(f, r, list) { rec_args(f, r, list) ; return }
        if !in_module(f, d, "nn") || !one_of_words(f, name, "embedding rms_norm layer_norm softmax log_softmax rope attention cross_entropy conv2d") {
            rec_refuse(f, r, n, "this function of the library has no recorded form")
            return
        }
        if rec_number_arg(f, r, list) { rec_refuse(f, r, n, "this number may not depend on the parameters") }
        rec_open(r, f.ast.at.d[what], f.ast.to.d[what])
        put_str(r.text, "record.")
        put_name(r.text, f.nm, name)
        rec_close(r)
        rec_args(f, r, list)
        return
    }
    let of = seen_type(f, obj)
    if is_tensor32(f, of) || (rec_class(f, of) == 1 && recorded(f, r, obj)) {
        if !one_of_words(f, name, "exp ln sqrt rsqrt tanh sigmoid silu gelu relu softplus sin cos abs sum mean matmul transpose reshape len") || (rec_class(f, of) == 1 && one_of_words(f, name, "sum mean matmul transpose reshape len")) {
            rec_refuse(f, r, n, "this function has no recorded form")
            return
        }
    } else if rec_number_arg(f, r, list) { rec_refuse(f, r, n, "a number that is recorded cannot go in there") }
    rec_node(f, r, obj, 0)
    rec_args(f, r, list)
}

// A function of the program: its copy is called, with the tape in front
fn rec_call_own(mut f: Front, mut r: Recs, n: int, d: int, obj: int, list: int) {
    mut mask = 0
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        if rk(f.ast.rf.d[x]) == RK_FIELD() && rec_class(f, f.ast.ty.d[f.ast.a.d[x]]) == 1 && recorded(f, r, f.ast.a.d[x]) { mask = bor(mask, 1 << min2(rnum(f.ast.rf.d[x]), 60)) }
    }
    if obj != 0 && rec_class(f, seen_type(f, obj)) == 1 && recorded(f, r, obj) { mask = bor(mask, 1) }
    let c = rec_fn(r, d, mask)
    let count = list_len(f.ast, list)
    let first = if count > 0 { f.ast.at.d[list_at(f.ast, list, 0)] } else { f.ast.to.d[n] - 1 }
    if obj != 0 {
        rec_open(r, f.ast.at.d[n], f.ast.at.d[n])
        put_clone(r.text, f, r, c)
        put_str(r.text, "(rec_t, ")
        rec_close(r)
        rec_node(f, r, obj, 0)
        rec_edit(r, f.ast.to.d[obj], first, if count > 0 { ", " } else { "" })
    } else {
        rec_open(r, f.ast.at.d[n], first)
        put_clone(r.text, f, r, c)
        put_str(r.text, if count > 0 { "(rec_t, " } else { "(rec_t" })
        rec_close(r)
    }
    rec_args(f, r, list)
}

// The receiver and the arguments of a call that stays as it is
fn rec_inside(mut f: Front, mut r: Recs, n: int) {
    if rk(f.ast.rf.d[n]) == RK_METHOD() { rec_node(f, r, f.ast.a.d[f.ast.a.d[n]], 0) }
    rec_args(f, r, f.ast.b.d[n])
}

// The number of the copy of function d
fn rec_fn(mut r: Recs, d: int, mask: int) -> int {
    for i in irange(0, r.fns.n / 2) { if r.fns.d[2 * i] == d && r.fns.d[2 * i + 1] == mask { return i } }
    ints_push(r.fns, d)
    return ints_push(r.fns, mask) / 2
}
fn put_clone(mut o: Bytes, f: Front, r: Recs, c: int) {
    put_name(o, f.nm, f.de.name.d[r.fns.d[2 * c]])
    put_str(o, "_recorded_")
    put_int(o, r.fns.d[2 * c])
    if r.fns.d[2 * c + 1] != 0 { put(o, 95) ; put_int(o, r.fns.d[2 * c + 1]) }
}

// ---- written types -------------------------------------------------------------------------------------------------------------------------
// Edits that turn a written type into its second form
// result: 1 = numbers become recorded ones too: what a function gives
fn rec_written(mut f: Front, mut r: Recs, y: int, result: int) {
    if y == 0 { return }
    let k = f.ast.k.d[y]
    if k == Y_NAME() {
        let args = f.ast.b.d[y]
        let t = type_node(f, y, r.d)
        if result == 1 && ty_head(f.ty, t) == TY_F32() { rec_edit(r, f.ast.at.d[y], f.ast.to.d[y], "record.Rec<[1]>") ; return }
        if is_tensor32(f, t) {
            if list_len(f.ast, args) == 2 { rec_edit(r, f.ast.at.d[y], f.ast.at.d[list_at(f.ast, args, 1)], "record.Rec<") } else {
                rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
                put_rec_type(r.text, f, t)
                rec_close(r)
            }
            return
        }
        if rec_struct(f, t) {
            rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
            put_second(r.text, f, f.ty.a.d[ty_head(f.ty, t)])
            rec_close(r)
            return
        }
        for i in irange(0, list_len(f.ast, args)) {
            let x = list_at(f.ast, args, i)
            if f.ast.k.d[x] >= Y_NAME() && f.ast.k.d[x] <= Y_SELF() { rec_written(f, r, x, 0) }
        }
        return
    }
    if k == Y_SELF() {
        rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
        put_rec_type(r.text, f, type_node(f, y, r.d))
        rec_close(r)
        return
    }
    if k == Y_RUN() || k == Y_ARR() || k == Y_OPT() || k == Y_RES() || k == Y_MUT() { rec_written(f, r, f.ast.a.d[y], result) }
    if k == Y_TUPLE() { for i in irange(0, list_len(f.ast, f.ast.a.d[y])) { rec_written(f, r, list_at(f.ast, f.ast.a.d[y], i), result) } }
}

fn put_written(mut o: Bytes, mut f: Front, mut r: Recs, y: int, result: int) {
    let first = r.at.n
    rec_written(f, r, y, result)
    rec_copy(f, r, o, first, f.ast.at.d[y], f.ast.to.d[y])
}

fn put_rec_gens(mut o: Bytes, f: Front, list: int, mut some: int) -> int {
    for i in irange(0, list_len(f.ast, list)) {
        let g = list_at(f.ast, list, i)
        put_str(o, if some == 0 { "<" } else { ", " })
        put_slice(o, f.src.text.d, f.ast.at.d[g], f.ast.to.d[g] - f.ast.at.d[g])
        some = 1
    }
    return some
}

// The copy number c of a function
fn rec_write_fn(mut f: Front, mut r: Recs, c: int) {
    let d = r.fns.d[2 * c]
    let mask = r.fns.d[2 * c + 1]
    let node = f.de.node.d[d]
    let own = f.de.own.d[d]
    let params = dec(f.ast, node, R_PARAMS())
    r.d = d
    r.var.n = 0
    r.self = 0
    r.out.n = 0
    r.outfile = file_of(f, f.ast.at.d[node])
    let lo = info(f, d, I_LOCALS())
    for i in irange(0, info(f, d, I_NPAR())) {
        let class = rec_class(f, tl_at(f.ty, info(f, d, I_PARAMS()), i))
        if class == 2 || (class == 1 && ((mask >> min2(i, 60)) & 1) == 1) { rec_mark(r, lo + i) }
    }
    if dec(f.ast, node, R_BODY()) == 0 { rec_refuse(f, r, node, "it has no body") ; return }
    rec_vars(f, r, dec(f.ast, node, R_BODY()))
    put_str(r.out, "pub fn ")
    put_clone(r.out, f, r, c)
    mut some = 0
    if own != 0 { if f.de.kind.d[own] == D_IMPL() { some = put_rec_gens(r.out, f, dec(f.ast, f.de.node.d[own], R_GENS()), some) } }
    some = put_rec_gens(r.out, f, dec(f.ast, node, R_GENS()), some)
    if some == 1 { put(r.out, 62) }
    put_str(r.out, "(rec_t: record.Recorder")
    for i in irange(0, list_len(f.ast, params)) {
        let p = list_at(f.ast, params, i)
        put_str(r.out, ", ")
        if f.ast.d.d[p] == 1 {
            if rec_is(r, lo + i) { rec_refuse(f, r, p, "a function that changes a tensor in its place has no recorded form") ; return }
            put_str(r.out, "mut ")
        }
        if f.ast.b.d[p] == 0 {
            put_str(r.out, "self_r: ")
            put_rec_type(r.out, f, tl_at(f.ty, info(f, d, I_PARAMS()), i))
            r.self = 1
            continue
        }
        put_name(r.out, f.nm, f.ast.a.d[p])
        put_str(r.out, ": ")
        if rec_is(r, lo + i) && rec_class(f, tl_at(f.ty, info(f, d, I_PARAMS()), i)) == 1 { put_str(r.out, "record.Rec<[1]>") ; continue }
        put_written(r.out, f, r, f.ast.b.d[p], 0)
        let init = f.ast.c.d[p]
        if init != 0 && !rec_is(r, lo + i) {
            put_str(r.out, " = ")
            put_slice(r.out, f.src.text.d, f.ast.at.d[init], f.ast.to.d[init] - f.ast.at.d[init])
        }
    }
    put(r.out, 41)
    let result = dec(f.ast, node, R_RESULT())
    r.want = 0
    if result != 0 {
        put_str(r.out, " -> ")
        put_written(r.out, f, r, result, 1)
        r.want = 1
    }
    put(r.out, 32)
    let body = dec(f.ast, node, R_BODY())
    let first = r.at.n
    rec_node(f, r, body, r.want)
    rec_copy(f, r, r.out, first, f.ast.at.d[body], f.ast.to.d[body])
    put(r.out, 10)
    rec_keep(r)
}

// What was written goes to the end of its file
fn rec_keep(mut r: Recs) {
    ints_push(r.file, r.outfile)
    ints_push(r.start, r.all.n)
    ints_push(r.len, r.out.n)
    put_slice(r.all, r.out.d, 0, r.out.n)
}

// The function that brings type number x onto the tape, and the second form of a structure
fn rec_write_enter(mut f: Front, mut r: Recs, x: int) {
    let t = r.tys.d[x]
    r.out.n = 0
    put_str(r.out, "pub fn enter_recorded_")
    put_int(r.out, x)
    put_str(r.out, "(rec_t: record.Recorder, x: ")
    put_whole_type(r.out, f, t)
    put_str(r.out, ", leaf: bool) -> ")
    put_rec_type(r.out, f, t)
    put_str(r.out, " { ")
    mut v = bytes_new(32)
    if !rec_struct(f, t) {
        put_str(v, "x")
        put_entered(r.out, f, r, t, v, 0)
        r.outfile = r.home
        put_str(r.out, " }") ; put(r.out, 10)
        rec_keep(r)
        return
    }
    let d = f.ty.a.d[t]
    let node = f.de.node.d[d]
    r.d = d
    r.outfile = file_of(f, f.ast.at.d[node])
    let fields = dec(f.ast, node, R_FIELDS())
    if list_len(f.ast, dec(f.ast, node, R_GENS())) > 0 { rec_refuse(f, r, node, "a structure with parameters has no recorded form yet") ; return }
    let bare = dec_has(f.ast, node, RF_TUPLE())
    put_second(r.out, f, d)
    put(r.out, 40)
    for i in irange(0, list_len(f.ast, fields)) {
        let p = list_at(f.ast, fields, i)
        if i > 0 { put_str(r.out, ", ") }
        v.n = 0
        put_str(v, "x.")
        if bare { put_int(v, i) } else {
            put_name(r.out, f.nm, f.ast.a.d[p])
            put_str(r.out, ": ")
            put_name(v, f.nm, f.ast.a.d[p])
        }
        put_entered(r.out, f, r, field_type(f, t, d, field_rec(f, d, i)), v, 0)
    }
    put_str(r.out, ") }") ; put(r.out, 10)
    // the structure itself
    put_str(r.out, "pub struct ")
    put_second(r.out, f, d)
    put_str(r.out, if bare { "(" } else { " { " })
    for i in irange(0, list_len(f.ast, fields)) {
        let p = list_at(f.ast, fields, i)
        if i > 0 { put_str(r.out, ", ") }
        put_str(r.out, "pub ")
        if !bare { put_name(r.out, f.nm, f.ast.a.d[p]) ; put_str(r.out, ": ") }
        put_written(r.out, f, r, f.ast.b.d[p], 0)
        let init = f.ast.c.d[p]
        if init != 0 { if rec_class(f, field_type(f, t, d, field_rec(f, d, i))) == 0 || f.ast.k.d[init] == N_NONE() {
            put_str(r.out, " = ")
            put_slice(r.out, f.src.text.d, f.ast.at.d[init], f.ast.to.d[init] - f.ast.at.d[init])
        } }
    }
    put_str(r.out, if bare { ")" } else { " }" })
    put(r.out, 10)
    rec_keep(r)
}

// ---- the calls of nn ------------------------------------------------------------------------------------------------------------------------
// Which function of nn is called at n: 1 value_and_grad, 2 grad, 3 check_grad, 0 another one
fn rec_entry(f: Front, n: int) -> int {
    if f.ast.k.d[n] != N_CALL() || rk(f.ast.rf.d[n]) != RK_DECL() { return 0 }
    let d = rnum(f.ast.rf.d[n])
    if pkg_of(f, d) != 1 || f.de.own.d[d] != 0 { return 0 }
    let name = f.de.name.d[d]
    let k = if name_is(f.nm, name, "value_and_grad") { 1 } else if name_is(f.nm, name, "grad") { 2 } else if name_is(f.nm, name, "check_grad") { 3 } else { 0 }
    if k == 0 { return 0 }
    return if in_module(f, d, "nn") { k } else { 0 }
}

// The argument for parameter i
fn rec_arg(f: Front, n: int, i: int) -> int {
    let list = f.ast.b.d[n]
    for j in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, j)
        if rk(f.ast.rf.d[x]) == RK_FIELD() && rnum(f.ast.rf.d[x]) == i { return x }
    }
    return 0
}

fn rec_site(mut f: Front, mut r: Recs, n: int, which: int) {
    let what = f.ast.a.d[n]
    let fa = rec_arg(f, n, 0)
    let xa = rec_arg(f, n, 1)
    if fa == 0 || xa == 0 { return }
    let fun = f.ast.a.d[fa]
    let x = f.ast.a.d[xa]
    rec_edit(r, f.ast.at.d[what], f.ast.to.d[what], if which == 1 { "record.value_and_grad" } else if which == 2 { "record.grad" } else { "record.check_grad" })
    r.self = 0
    r.want = 1
    r.var.n = 0
    if f.ast.k.d[fun] == N_CLOSURE() {
        // Only what is declared inside is recorded; what the closure sees outside is a constant
        rec_vars(f, r, fun)
        let pars = f.ast.a.d[fun]
        if list_len(f.ast, pars) == 0 { rec_refuse(f, r, fun, "it takes the parameters") ; return }
        let p = list_at(f.ast, pars, 0)
        rec_edit(r, f.ast.at.d[p], f.ast.at.d[p], "rec_t, ")
        // The type of the parameter comes from the parameters, which are read later
        if f.ast.b.d[p] != 0 { rec_written(f, r, f.ast.b.d[p], 0) } else {
            rec_open(r, f.ast.to.d[p], f.ast.to.d[p])
            put_str(r.text, ": ")
            put_rec_type(r.text, f, seen_type(f, x))
            rec_close(r)
        }
        rec_node(f, r, f.ast.c.d[fun], 1)
    } else {
        let ref = f.ast.rf.d[fun]
        if rk(ref) != RK_DECL() || pkg_of(f, rnum(ref)) == 1 { rec_refuse(f, r, fun, "the function has to stand here itself: a closure, or the name of a function of the program") ; return }
        rec_open(r, f.ast.at.d[fun], f.ast.to.d[fun])
        put_str(r.text, "|rec_t, rec_v| ")
        put_clone(r.text, f, r, rec_fn(r, rnum(ref), 0))
        put_str(r.text, "(rec_t, rec_v)")
        rec_close(r)
    }
    if which == 3 { let s = rec_arg(f, n, 2) ; if s != 0 { if f.ast.b.d[s] == 0 { rec_edit(r, f.ast.at.d[s], f.ast.at.d[s], "step: ") } } }
    let close = f.ast.to.d[n] - 1
    rec_open(r, close, close)
    put_str(r.text, ", enter: |rec_t, rec_v| ")
    let t = seen_type(f, x)
    if rec_class(f, t) != 2 { rec_refuse(f, r, x, "it holds no tensor of f32, so there is nothing to derive by") }
    mut v = bytes_new(16)
    if is_tensor32(f, t) { put_str(r.text, "rec_t.enter(rec_v, true)") } else {
        put_str(r.text, "enter_recorded_")
        put_int(r.text, rec_enter(r, f, t))
        put_str(r.text, "(rec_t, rec_v, true)")
    }
    if which == 3 {
        put_str(r.text, ", plain: ")
        put_slice(r.text, f.src.text.d, f.ast.at.d[fun], f.ast.to.d[fun] - f.ast.at.d[fun])
    }
    rec_close(r)
}

// Is there a call to be written anew? Only files from `first` on belong to the program
fn record_calls(f: Front, first: int) -> bool {
    if first >= f.src.starts.n { return false }
    let from = f.src.starts.d[first]
    for n in irange(1, f.ast.k.n) { if f.ast.at.d[n] >= from { if rec_entry(f, n) != 0 { return true } } }
    return false
}

// The new text of file i; edits: triples as fixes_write leaves them. false: nothing changes in it
fn record_file(mut f: Front, mut r: Recs, i: int, mut o: Bytes, mut edits: Ints) -> bool {
    let from = f.src.starts.d[i]
    let end = file_end(f, i)
    edits.n = 0
    mut sites = ints_new(8)
    for n in irange(1, f.ast.k.n) { if f.ast.at.d[n] >= from && f.ast.to.d[n] <= end { if rec_entry(f, n) != 0 { ints_push(sites, n) } } }
    mut order = ints_new(8)
    mut last = 0 - 1
    for s in irange(0, sites.n) {
        mut best = 0 - 1
        for t in irange(0, sites.n) { if f.ast.at.d[sites.d[t]] > last { if best < 0 || f.ast.at.d[sites.d[t]] < f.ast.at.d[best] { best = sites.d[t] } } }
        if best < 0 { break }
        ints_push(order, best)
        last = f.ast.at.d[best]
    }
    mut p = from
    for s in irange(0, order.n) {
        let n = order.d[s]
        if f.ast.at.d[n] < p { rec_refuse(f, r, n, "a derivative inside of a function whose derivative is taken") ; return false }
        let which = rec_entry(f, n)
        put_slice(o, f.src.text.d, p, f.ast.at.d[n] - p)
        let before = o.n
        r.home = i
        rec_site(f, r, n, which)
        rec_copy(f, r, o, 0, f.ast.at.d[n], f.ast.to.d[n])
        p = f.ast.to.d[n]
        ints_push(edits, f.ast.at.d[n] - from)
        ints_push(edits, p - from)
        ints_push(edits, o.n - before)
    }
    put_slice(o, f.src.text.d, p, end - p)
    return order.n > 0
}

// Writes copies of functions and structures until nobody asks for another one
fn record_more(mut f: Front, mut r: Recs) {
    while r.bad == 0 && (r.made < r.fns.n / 2 || r.tmade < r.tys.n) {
        if r.made < r.fns.n / 2 { rec_write_fn(f, r, r.made) ; r.made += 1 } else { rec_write_enter(f, r, r.tmade) ; r.tmade += 1 }
    }
}
