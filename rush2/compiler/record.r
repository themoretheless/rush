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
    sdone: Ints, tmp: int,                                       // generic struct decls already emitted; counter for index-notation temps
    prefix: Bytes,                                               // private bindings in copies and callbacks
    virtuals: Ints, vmade: int,                                 // layer interfaces that need a recording slot
    origins: Ints, originEnd: Ints,                               // generated ranges and their source, grouped by entry in file
    bad: int
}

fn recs_new(mut f: Front) -> Recs {
    return Recs { at: ints_new(64), to: ints_new(64), from: ints_new(64), size: ints_new(64), text: bytes_new(1024), out: bytes_new(1024), outfile: 0, home: 0, fns: ints_new(16), made: 0,
                  tys: ints_new(16), tmade: 0, var: ints_new(256), want: 0, d: 0, self: 0, file: ints_new(8), start: ints_new(8), len: ints_new(8), all: bytes_new(4096), sdone: ints_new(8), tmp: 0, prefix: rec_prefix(f), virtuals: ints_new(4), vmade: 0, origins: ints_new(64), originEnd: ints_new(16), bad: 0 }
}

// All modules have been read. Choose bindings absent even from captured
// expressions, field patterns and parameters of the functions to be copied.
fn rec_taken(mut f: Front, mut b: Bytes, word: str, limit: int) -> bool {
    let start = b.n
    put_str(b, word)
    let name = name_of(f.nm, b.d, 0, b.n)
    b.n = start
    return name < limit
}
fn rec_prefix(mut f: Front) -> Bytes {
    let limit = f.nm.start.n
    mut b = bytes_new(24)
    mut serial = 0
    while rec_taken(f, b, "rec_t", limit) || rec_taken(f, b, "rec_v", limit) || rec_taken(f, b, "self_r", limit)
       || rec_taken(f, b, "rec_x", limit) || rec_taken(f, b, "rec_leaf", limit) || rec_taken(f, b, "rec_layer", limit) {
        serial += 1
        b.n = 0
        put_str(b, "_ad")
        put_int(b, serial)
        put(b, 95)
    }
    return b
}

// $ in a generator fragment marks a private name. Source bytes from
// the program go directly to put_slice, including strings and comments.
fn rec_fragment(mut o: Bytes, prefix: Bytes, s: str) {
    for i in irange(0, len(s)) {
        if s[i] == 36 { put_slice(o, prefix.d, 0, prefix.n) }
        else { put(o, s[i]) }
    }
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
    rec_fragment(r.text, r.prefix, s)
    rec_close(r)
}

fn rec_origin(mut r: Recs, offset: int, size: int, at: int, to: int) {
    if size <= 0 { return }
    ints_push(r.origins, offset)
    ints_push(r.origins, offset + size)
    ints_push(r.origins, at)
    ints_push(r.origins, to)
}

// The source from a to b with the edits from `first` on, which are taken away. Edits at one place keep the order in which they were made
fn rec_copy(f: Front, mut r: Recs, mut o: Bytes, first: int, a: int, b: int, mapped: bool) {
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
            if mapped { rec_origin(r, o.n, r.at.d[best] - p, p, r.at.d[best]) }
            put_slice(o, f.src.text.d, p, r.at.d[best] - p)
            p = r.at.d[best]
        }
        if mapped { rec_origin(r, o.n, r.size.d[best], r.at.d[best], r.to.d[best]) }
        put_slice(o, r.text.d, r.from.d[best], r.size.d[best])
        p = max2(p, r.to.d[best])
        last = r.at.d[best]
        lastx = best
    }
    if mapped { rec_origin(r, o.n, b - p, p, b) }
    put_slice(o, f.src.text.d, p, b - p)
    r.at.n = first
    r.to.n = first
    r.from.n = first
    r.size.n = first
}

// rec_copy updates the edit list and the output buffer independently.
fn rec_copy_out(f: Front, mut r: Recs, first: int, a: int, b: int, mapped: bool) {
    mut out = r.out
    rec_copy(f, r, out, first, a, b, mapped)
    r.out = out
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

fn rec_opted(f: Front, d: int) -> bool {
    return d > 0 && attr_find(f, d, word(f, WD_ATTR() + AT_DIFF())) != 0
}
fn rec_dynamic(f: Front, ty: int) -> int {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] == K_PAR() {
        let bounds = f.pa.bounds.d[f.ty.a.d[t]]
        for i in irange(0, tl_len(f.ty, bounds)) {
            let b = tl_at(f.ty, bounds, i)
            if f.ty.kind.d[b] == K_TRAIT() && rec_opted(f, f.ty.a.d[b]) { return b }
        }
    }
    if f.ty.kind.d[t] != K_DYN() { return 0 }
    let tr = f.ty.a.d[t]
    return if rec_opted(f, f.ty.a.d[tr]) { tr } else { 0 }
}
fn rec_layer_par(f: Front, d: int, i: int) -> bool {
    let pars = info(f, d, I_GENS())
    return i < tl_len(f.ty, pars) && rec_dynamic(f, tl_at(f.ty, pars, i)) != 0
}

// Rewriting visits type arguments only. A name in a size or shape
// position can be a number parameter, a constant or a dimension list.
fn rec_size_par(f: Front, d: int, i: int) -> bool {
    let pars = info(f, d, I_GENS())
    return i < tl_len(f.ty, pars) && f.ty.b.d[tl_at(f.ty, pars, i)] == PK_NUM()
}
fn rec_request(mut r: Recs, td: int) {
    for i in irange(0, r.virtuals.n) { if r.virtuals.d[i] == td { return } }
    ints_push(r.virtuals, td)
}

// Only an opted-in interface gives an unknown receiver a way to record
// itself. Concrete calls still go straight to the clone of the impl.
fn rec_virtual_call(f: Front, d: int, t: int) -> int {
    let owner = f.de.own.d[d]
    if owner == 0 || f.de.kind.d[owner] != D_TRAIT() || !rec_opted(f, owner) || !name_is(f.nm, f.de.name.d[d], "call") { return 0 }
    let k = f.ty.kind.d[ty_head(f.ty, t)]
    return if k == K_DYN() || k == K_PAR() { owner } else { 0 }
}
fn rec_layer_method(f: Front, d: int) -> bool {
    let owner = f.de.own.d[d]
    if owner == 0 { return false }
    if f.de.kind.d[owner] == D_TRAIT() { return rec_opted(f, owner) && name_is(f.nm, f.de.name.d[d], "call") }
    if f.de.kind.d[owner] != D_IMPL() { return false }
    let t = ty_head(f.ty, info(f, owner, I_SELF()))
    return f.ty.kind.d[t] == K_NOM() && rec_opted(f, f.ty.a.d[t])
}

fn put_slot_name(mut o: Bytes, r: Recs, td: int) {
    rec_fragment(o, r.prefix, "$rec_enter_layer_")
    put_int(o, td)
}
fn put_rec_slot(mut o: Bytes, r: Recs, td: int) {
    put(o, 46)
    put_slot_name(o, r, td)
}

fn put_traced_signature(mut o: Bytes, mut f: Front, d: int, pars: int, args: int) {
    if d <= 0 || info(f, d, I_NPAR()) != 2 { put_str(o, "()") ; return }
    let input = ty_subst(f.ty, tl_at(f.ty, info(f, d, I_PARAMS()), 1), pars, args)
    let output = ty_subst(f.ty, info(f, d, I_RESULT()), pars, args)
    put_str(o, "record.Traced<")
    if is_tensor32(f, input) { put_whole_type(o, f, nom_arg(f, input, 1)) } else { put_str(o, "[1]") }
    put_str(o, ", ")
    if is_tensor32(f, output) { put_whole_type(o, f, nom_arg(f, output, 1)) } else { put_str(o, "[1]") }
    put(o, 62)
}

fn put_traced_type(mut o: Bytes, mut f: Front, tr: int) {
    let td = f.ty.a.d[tr]
    let d = member_find(f, td, name_of_str(f.nm, "call"))
    if d > 0 { sig(f, d) }
    put_traced_signature(o, f, d, info(f, td, I_GENS()), f.ty.b.d[tr])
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
    if k == K_DYN() || k == K_PAR() { return rec_dynamic(f, t) != 0 }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() || k == K_MUT() { return holds_tensor(f, a, seen) }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, a)) { if holds_tensor(f, tl_at(f.ty, a, i), seen) { return true } }
        return false
    }
    if k != K_NOM() { return false }
    if is_tensor32(f, t) { return true }
    for i in irange(0, tl_len(f.ty, f.ty.b.d[t])) { if rec_layer_par(f, a, i) || holds_tensor(f, tl_at(f.ty, f.ty.b.d[t], i), seen) { return true } }
    if f.de.kind.d[a] != D_STRUCT() || (pkg_of(f, a) == 1 && !rec_opted(f, a)) { return false }
    for i in irange(0, info(f, a, I_NFIELDS())) { if holds_tensor(f, field_type(f, t, a, field_rec(f, a, i)), seen) { return true } }
    return false
}

// A structure of the program that holds tensors: it has a second form
fn rec_struct(mut f: Front, ty: int) -> bool {
    let t = ty_head(f.ty, ty)
    if f.ty.kind.d[t] != K_NOM() { return false }
    let d = f.ty.a.d[t]
    return f.de.kind.d[d] == D_STRUCT() && (pkg_of(f, d) != 1 || rec_opted(f, d)) && rec_class(f, t) == 2
}

fn put_record_module(mut o: Bytes, f: Front, d: int) {
    if pkg_of(f, d) == 1 {
        put_module(o, f, f.ix.mnode.d[f.de.mod.d[d]])
        put(o, 46)
    }
}
fn put_second_name(mut o: Bytes, f: Front, d: int) {
    put_name(o, f.nm, f.de.name.d[d])
    put_str(o, "_recorded_")
    put_int(o, d)
}
fn put_second(mut o: Bytes, f: Front, d: int) {
    put_record_module(o, f, d)
    put_second_name(o, f, d)
}
fn put_enter_call(mut o: Bytes, mut f: Front, mut tys: Ints, ty: int) {
    let t = ty_head(f.ty, ty)
    if rec_struct(f, t) { put_record_module(o, f, f.ty.a.d[t]) }
    put_str(o, "enter_recorded_")
    put_int(o, rec_enter(tys, f, t))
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
    if k == K_DYN() || k == K_PAR() { put_traced_type(o, f, rec_dynamic(f, t)) ; return }
    if is_tensor32(f, t) {
        put_str(o, "record.Rec<")
        put_whole_type(o, f, tl_at(f.ty, b, 1))
        put(o, 62)
        return
    }
    if rec_struct(f, t) {
        put_second(o, f, a)
        if tl_len(f.ty, b) > 0 {
            put(o, 60)
            for i in irange(0, tl_len(f.ty, b)) {
                if i > 0 { put_str(o, ", ") }
                let ga = tl_at(f.ty, b, i)
                let gk = f.ty.kind.d[ty_head(f.ty, ga)]
                if gk == K_NUM() || gk == K_DIMS() || rec_layer_par(f, a, i) { put_whole_type(o, f, ga) } else { put_rec_type(o, f, ga) }
            }
            put(o, 62)
        }
        return
    }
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
fn rec_enter(mut tys: Ints, f: Front, ty: int) -> int {
    let t = ty_head(f.ty, ty)
    for i in irange(0, tys.n) { if tys.d[i] == t { return i } }
    return ints_push(tys, t)
}

// The value `what` of type ty on the tape, as an expression; depth: names of the closures
fn put_entered(mut f: Front, mut r: Recs, ty: int, what: Bytes, depth: int) {
    let t = ty_head(f.ty, ty)
    if rec_class(f, t) != 2 { put_slice(r.out, what.d, 0, what.n) ; return }
    let k = f.ty.kind.d[t]
    let a = f.ty.a.d[t]
    let b = f.ty.b.d[t]
    if k == K_DYN() || k == K_PAR() {
        let td = f.ty.a.d[rec_dynamic(f, t)]
        rec_request(r, td)
        put_slice(r.out, what.d, 0, what.n)
        put_rec_slot(r.out, r, td)
        rec_fragment(r.out, r.prefix, "($rec_t, $rec_leaf)")
        return
    }
    if is_tensor32(f, t) || rec_struct(f, t) {
        if is_tensor32(f, t) { rec_fragment(r.out, r.prefix, "$rec_t.enter(") } else {
            put_enter_call(r.out, f, r.tys, t)
            rec_fragment(r.out, r.prefix, "($rec_t, ")
        }
        put_slice(r.out, what.d, 0, what.n)
        rec_fragment(r.out, r.prefix, ", $rec_leaf)")
        return
    }
    mut v = bytes_new(32)
    if k == K_TUPLE() {
        put(r.out, 40)
        for i in irange(0, tl_len(f.ty, a)) {
            if i > 0 { put_str(r.out, ", ") }
            v.n = 0
            put_slice(v, what.d, 0, what.n)
            put(v, 46)
            put_int(v, i)
            put_entered(f, r, tl_at(f.ty, a, i), v, depth)
        }
        put(r.out, 41)
        return
    }
    // Keep an array's length, including a symbolic n. It is not a
    // literal count that we can unroll in this source transformation.
    let inner = if k == K_NOM() { tl_at(f.ty, b, 0) } else { a }
    if k == K_ARR() { put_str(r.out, "record.enter_array(") }
    put_slice(r.out, what.d, 0, what.n)
    put_str(r.out, if k == K_ARR() { ", |v" } else { ".map(|v" })
    put_int(r.out, depth)
    put_str(r.out, "| ")
    put(v, 118)
    put_int(v, depth)
    put_entered(f, r, inner, v, depth + 1)
    put(r.out, 41)
    if k != K_ARR() && (k != K_NOM() || a != f.lang.d[LANG_OPTION()]) {
        put_str(r.out, ".collect<List<")
        put_rec_type(r.out, f, inner)
        put_str(r.out, ">>()")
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
    if kind == RK_METHOD() { if recorded(f, r, f.ast.a.d[callee(f, n)]) { return false } }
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
    if k == N_CALL() { if rk(f.ast.rf.d[n]) == RK_METHOD() { if recorded(f, r, f.ast.a.d[callee(f, n)]) { return true } } }
    if k == N_INDEX() && is_tensor32(f, seen_type(f, f.ast.a.d[n])) { return touched(f, r, f.ast.a.d[n]) }
    if k == N_REDUCE() { return touched(f, r, n) }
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
    if f.ast.k.d[n] == N_TLET() && rk(f.ast.rf.d[n]) == RK_LOCAL() {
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
    if k == N_ARG() { rec_argument(f, r, n, want, f.ast.b.d[n]) ; return }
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
            rec_pattern(f, r, f.ast.a.d[arm])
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
    if k >= P_WILD() && k <= P_OR() { rec_pattern(f, r, n) ; return }
    if !touched(f, r, n) {
        if class == 2 { rec_lift(f, r, n) ; return }
        if k == N_TUPLE() && want == 1 { for i in irange(0, list_len(f.ast, f.ast.a.d[n])) { rec_node(f, r, list_at(f.ast, f.ast.a.d[n], i), 1) } ; return }
        if class == 1 && want == 1 {
            rec_edit(r, at, at, "$rec_t.number(")
            rec_edit(r, to, to, ")")
            return
        }
        // Statements around something that is recorded inside of a variable of its own have been looked at by now
        if k == N_FOR() || k == N_WHILE() || k == N_LOOP() || k == N_DO() { rec_kids(f, r, n) }
        return
    }
    // It is touched, and yet a plain number: a field with a factor
    if class == 1 && want == 1 && !recorded(f, r, n) {
        rec_edit(r, at, at, "$rec_t.number(")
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
        if r.self == 1 && name_is(f.nm, f.ast.a.d[n], "self") { rec_edit(r, at, to, "$self_r") }
        return
    }
    if k == N_BIN() { rec_binary(f, r, n) ; return }
    if k == N_CHAIN() {
        let items = f.ast.a.d[n]
        for i in irange(0, list_len(f.ast, items)) {
            let x = list_at(f.ast, items, i)
            if i % 2 == 0 && recorded(f, r, x) {
                rec_edit(r, f.ast.at.d[x], f.ast.at.d[x], "(")
                rec_node(f, r, x, 0)
                rec_edit(r, f.ast.to.d[x], f.ast.to.d[x], ").item()")
            } else {
                rec_node(f, r, x, 0)
            }
        }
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
    if k == N_TLET() { rec_tlet(f, r, n) ; return }
    if k == N_REDUCE() { rec_reduce(f, r, n, want) ; return }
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
    let tr = rec_dynamic(f, t)
    if tr != 0 {
        rec_request(r, f.ty.a.d[tr])
        rec_open(r, f.ast.to.d[n], f.ast.to.d[n])
        put_rec_slot(r.text, r, f.ty.a.d[tr])
        rec_fragment(r.text, r.prefix, "($rec_t, false)")
        rec_close(r)
        return
    }
    if is_tensor32(f, t) { rec_edit(r, at, at, "$rec_t.lift(") } else {
        rec_open(r, at, at)
        put_enter_call(r.text, f, r.tys, t)
        rec_fragment(r.text, r.prefix, "($rec_t, ")
        rec_close(r)
    }
    rec_edit(r, f.ast.to.d[n], f.ast.to.d[n], if is_tensor32(f, t) { ")" } else { ", false)" })
}

fn rec_binary(mut f: Front, mut r: Recs, n: int) {
    let a = f.ast.b.d[n]
    let b = f.ast.c.d[n]
    let op = f.ast.a.d[n]
    let ra = recorded(f, r, a)
    let rb = recorded(f, r, b)
    if ra || rb {
        // Comparisons use detached primal scalar values so branching / ReLU / clamping work
        if op >= OP_EQ() && op <= OP_GE() {
            if ra {
                rec_edit(r, f.ast.at.d[a], f.ast.at.d[a], "(")
                rec_node(f, r, a, 0)
                rec_edit(r, f.ast.to.d[a], f.ast.to.d[a], ").item()")
            } else { rec_node(f, r, a, 0) }
            if rb {
                rec_edit(r, f.ast.at.d[b], f.ast.at.d[b], "(")
                rec_node(f, r, b, 0)
                rec_edit(r, f.ast.to.d[b], f.ast.to.d[b], ").item()")
            } else { rec_node(f, r, b, 0) }
            return
        }
        if op != OP_ADD() && op != OP_SUB() && op != OP_MUL() && op != OP_DIV() {
            rec_refuse(f, r, n, "only + - * / are known")
            rec_node(f, r, a, 0)
            rec_node(f, r, b, 0)
            return
        }
        let x = rec_class(f, seen_type(f, a))
        let y = rec_class(f, seen_type(f, b))
        let to = ty_head(f.ty, f.ast.ty.d[n])
        if x == 2 && y == 2 && is_tensor32(f, to) && is_tensor32(f, seen_type(f, a)) && is_tensor32(f, seen_type(f, b)) {
            rec_operand(f, r, a, to)
            rec_operand(f, r, b, to)
            return
        }
        // Scalar op Tensor (keep source order: record.scalar_op(a, b))
        if x == 1 && y == 2 && ra {
            rec_edit(r, f.ast.at.d[n], f.ast.at.d[a], if op == OP_ADD() { "record.scalar_add(" } else if op == OP_SUB() { "record.scalar_sub(" } else if op == OP_MUL() { "record.scalar_mul(" } else { "record.scalar_div(" })
            rec_node(f, r, a, 1)
            rec_edit(r, f.ast.to.d[a], f.ast.at.d[b], ", ")
            rec_node(f, r, b, 0)
            rec_edit(r, f.ast.to.d[b], f.ast.to.d[n], ")")
            return
        }
        // Tensor op Scalar
        if x == 2 && y == 1 && rb {
            rec_edit(r, f.ast.at.d[n], f.ast.at.d[a], "(")
            rec_node(f, r, a, 0)
            rec_edit(r, f.ast.to.d[a], f.ast.at.d[b], if op == OP_ADD() { ").scale_add(" } else if op == OP_SUB() { ").scale_sub(" } else if op == OP_MUL() { ").scale_mul(" } else { ").scale_div(" })
            rec_node(f, r, b, 1)
            rec_edit(r, f.ast.to.d[b], f.ast.to.d[n], ")")
            return
        }
    }
    rec_node(f, r, a, 0)
    rec_node(f, r, b, 0)
}

// Tensor arithmetic has already selected one shape for both operands.
// Explicitly ask for that shape before resolving the recorded operator.
// The ordinary parameter conversion checks any formerly open axes.
fn rec_operand(mut f: Front, mut r: Recs, n: int, to: int) {
    if ty_head(f.ty, seen_type(f, n)) == to { rec_node(f, r, n, 0) ; return }
    rec_open(r, f.ast.at.d[n], f.ast.at.d[n])
    put_str(r.text, "record.as_shape<")
    put_whole_type(r.text, f, nom_arg(f, to, 1))
    put_str(r.text, ">(")
    rec_close(r)
    rec_node(f, r, n, 0)
    rec_edit(r, f.ast.to.d[n], f.ast.to.d[n], ")")
}

// A structure on the tape has a different nominal type. Adjust the
// constructor in a pattern too, including nested fields and alternatives.
// The bindings themselves keep their original names.
fn rec_pattern(mut f: Front, mut r: Recs, n: int) {
    if n == 0 { return }
    let k = f.ast.k.d[n]
    if k == P_CTOR() && f.ast.a.d[n] != 0 && rk(f.ast.rf.d[n]) == RK_NEW() {
        let t = ty_head(f.ty, f.ast.ty.d[n])
        if rec_struct(f, t) {
            let path = f.ast.a.d[n]
            rec_open(r, f.ast.at.d[path], f.ast.to.d[path])
            put_second(r.text, f, f.ty.a.d[t])
            rec_close(r)
        }
    }
    if k == P_BIND() { rec_pattern(f, r, f.ast.b.d[n]) ; return }
    if k == N_ARG() { rec_pattern(f, r, f.ast.a.d[n]) ; return }
    if k != P_CTOR() && k != P_RUN() && k != P_OR() && k != P_TUPLE() { return }
    mut parts = ints_new(4)
    kids(f.ast, parts, n)
    for i in irange(0, parts.n) { rec_pattern(f, r, parts.d[i]) }
}

fn rec_let(mut f: Front, mut r: Recs, n: int) {
    let p = f.ast.a.d[n]
    rec_pattern(f, r, p)
    let is_var = f.ast.k.d[p] == P_BIND() && rk(f.ast.rf.d[p]) == RK_LOCAL() && rec_is(r, rnum(f.ast.rf.d[p]))
    let ty = f.ast.b.d[n]
    if ty != 0 && (is_var || rec_class(f, f.ast.ty.d[p]) == 2) {
        if is_var && rec_class(f, f.lo.ty.d[rnum(f.ast.rf.d[p])]) == 1 { rec_edit(r, f.ast.at.d[ty], f.ast.to.d[ty], "record.Rec<[1]>") } else { rec_written(f, r, ty, 0) }
    }
    let number = is_var && rec_class(f, f.lo.ty.d[rnum(f.ast.rf.d[p])]) == 1
    rec_node(f, r, f.ast.c.d[n], b2i(number))
    rec_node(f, r, f.ast.d.d[n], 0)
}

fn rec_assign(mut f: Front, mut r: Recs, n: int) {
    let a = f.ast.a.d[n]
    let c = f.ast.c.d[n]
    let op = f.ast.b.d[n]
    // Element assignment on a recorded tensor: t[i, j] = v  ->  t = t.with_elem([i, j], v)
    if f.ast.k.d[a] == N_INDEX() && is_tensor32(f, seen_type(f, f.ast.a.d[a])) && rec_class(f, f.ast.ty.d[a]) == 1 && touched(f, r, f.ast.a.d[a]) {
        let obj = f.ast.a.d[a]
        let list = f.ast.b.d[a]
        let nidx = list_len(f.ast, list)
        if f.ast.k.d[obj] != N_NAME() || nidx == 0 {
            rec_refuse(f, r, n, "element assignment requires a named tensor variable")
            return
        }
        if op != 0 && op != OP_ADD() && op != OP_SUB() && op != OP_MUL() && op != OP_DIV() {
            rec_refuse(f, r, n, "only + - * / are known")
            return
        }
        let first_idx = list_at(f.ast, list, 0)
        let last_idx = list_at(f.ast, list, nidx - 1)
        let is_self = r.self == 1 && name_is(f.nm, f.ast.a.d[obj], "self")
        rec_open(r, f.ast.at.d[n], f.ast.at.d[first_idx])
        if is_self { rec_fragment(r.text, r.prefix, "$self_r") } else { put_slice(r.text, f.src.text.d, f.ast.at.d[obj], f.ast.to.d[obj] - f.ast.at.d[obj]) }
        put_str(r.text, " = ")
        if is_self { rec_fragment(r.text, r.prefix, "$self_r") } else { put_slice(r.text, f.src.text.d, f.ast.at.d[obj], f.ast.to.d[obj] - f.ast.at.d[obj]) }
        put_str(r.text, ".with_elem([")
        rec_close(r)
        for i in irange(0, nidx) { rec_node(f, r, list_at(f.ast, list, i), 0) }
        rec_open(r, f.ast.to.d[last_idx], f.ast.at.d[c])
        put_str(r.text, "], ")
        if op != 0 {
            if is_self { rec_fragment(r.text, r.prefix, "$self_r") } else { put_slice(r.text, f.src.text.d, f.ast.at.d[obj], f.ast.to.d[obj] - f.ast.at.d[obj]) }
            put_str(r.text, ".elem([")
            put_slice(r.text, f.src.text.d, f.ast.at.d[first_idx], f.ast.to.d[last_idx] - f.ast.at.d[first_idx])
            put_str(r.text, if op == OP_ADD() { "]) + (" } else if op == OP_SUB() { "]) - (" } else if op == OP_MUL() { "]) * (" } else { "]) / (" })
        }
        rec_close(r)
        rec_node(f, r, c, 1)
        rec_edit(r, f.ast.to.d[c], f.ast.to.d[n], if op != 0 { "))" } else { ")" })
        return
    }
    if !recorded(f, r, a) {
        if recorded(f, r, c) { rec_refuse(f, r, n, "something recorded goes into a place that is not") }
        rec_node(f, r, a, 0)
        rec_node(f, r, c, 0)
        return
    }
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
    let nidx = list_len(f.ast, list)
    if nidx == 0 { return }
    let x = list_at(f.ast, list, 0)
    // Single-element indexing: t[i, j, ...] -> t.elem([i, j, ...])
    if rec_class(f, f.ast.ty.d[n]) == 1 {
        rec_edit(r, f.ast.to.d[a], f.ast.at.d[x], ".elem([")
        for i in irange(0, nidx) { rec_node(f, r, list_at(f.ast, list, i), 0) }
        rec_edit(r, f.ast.to.d[n] - 1, f.ast.to.d[n], "])")
        return
    }
    // Single-row indexing on 2D/3D tensor: t[i] -> t.row(i)
    if nidx == 1 && f.ast.k.d[x] != N_RANGE() && is_tensor32(f, f.ast.ty.d[n]) {
        rec_edit(r, f.ast.to.d[a], f.ast.at.d[x], ".row(")
        rec_node(f, r, x, 0)
        rec_edit(r, f.ast.to.d[n] - 1, f.ast.to.d[n], ")")
        return
    }
    if nidx != 1 || f.ast.k.d[x] != N_RANGE() || f.ast.c.d[x] == 1 { rec_refuse(f, r, n, "of a tensor only whole parts t[a..b] or single elements have a recorded form yet") ; return }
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

// ---- index notation lowering for recorded code -----------------------------------------------------------------------------------------------
fn rec_put_idx_end(mut o: Bytes, mut f: Front, r: Recs, a: int) {
    if f.ast.d.d[a] == 0 {
        let span = f.ast.a.d[a]
        let e0 = f.ast.b.d[span]
        if e0 != 0 {
            put_slice(o, f.src.text.d, f.ast.at.d[e0], f.ast.to.d[e0] - f.ast.at.d[e0])
        } else {
            put_str(o, "0")
        }
        return
    }
    let e = f.ast.a.d[f.ast.d.d[a]]
    put(o, 40)
    if r.self == 1 && f.ast.k.d[e] == N_NAME() && name_is(f.nm, f.ast.a.d[e], "self") {
        rec_fragment(o, r.prefix, "$self_r")
    } else {
        put_slice(o, f.src.text.d, f.ast.at.d[e], f.ast.to.d[e] - f.ast.at.d[e])
    }
    put(o, 41)
    if is_tensor(f, seen_type(f, e)) {
        put_str(o, ".shape[")
        put_int(o, f.ast.xt.d[a])
        put(o, 93)
    } else {
        put_str(o, ".len()")
    }
}

// ---- index notation fast paths (whole-tensor matmul / elemwise / reductions) -----------------------------------------------
fn rec_all_inferred(f: Front, list: int, many: int) -> bool {
    if many <= 0 { return false }
    for i in irange(0, many) {
        if f.ast.d.d[list_at(f.ast, list, i)] == 0 { return false }
    }
    return true
}

fn rec_is_simple_tensor(f: Front, obj: int) -> bool {
    if obj == 0 || !is_tensor32(f, seen_type(f, obj)) { return false }
    let k = f.ast.k.d[obj]
    if k == N_NAME() { return f.ast.cv.d[obj] == 0 }
    if k == N_FIELD() {
        let base = f.ast.a.d[obj]
        return base != 0 && (f.ast.k.d[base] == N_NAME() || f.ast.k.d[base] == N_FIELD())
    }
    return false
}

fn rec_put_obj_text(mut o: Bytes, f: Front, r: Recs, obj: int) {
    let k = f.ast.k.d[obj]
    if k == N_NAME() && r.self == 1 && name_is(f.nm, f.ast.a.d[obj], "self") {
        rec_fragment(o, r.prefix, "$self_r")
        return
    }
    if k == N_FIELD() && r.self == 1 {
        let base = f.ast.a.d[obj]
        if f.ast.k.d[base] == N_NAME() && name_is(f.nm, f.ast.a.d[base], "self") {
            rec_fragment(o, r.prefix, "$self_r")
            put_slice(o, f.src.text.d, f.ast.to.d[base], f.ast.to.d[obj] - f.ast.to.d[base])
            return
        }
    }
    put_slice(o, f.src.text.d, f.ast.at.d[obj], f.ast.to.d[obj] - f.ast.at.d[obj])
}

fn rec_put_lifted_obj(mut o: Bytes, f: Front, r: Recs, obj: int) {
    if touched(f, r, obj) {
        rec_put_obj_text(o, f, r, obj)
    } else {
        rec_fragment(o, r.prefix, "$rec_t.lift(")
        rec_put_obj_text(o, f, r, obj)
        put(o, 41)
    }
}

fn rec_factor2(f: Front, x: int, v0: int, v1: int) -> bool {
    if f.ast.k.d[x] != N_INDEX() || rk(f.ast.rf.d[x]) == RK_METHOD() || f.ast.cv.d[x] != 0 { return false }
    let idxs = f.ast.b.d[x]
    if list_len(f.ast, idxs) != 2 { return false }
    if !rec_is_simple_tensor(f, f.ast.a.d[x]) { return false }
    let i0 = list_at(f.ast, idxs, 0)
    let i1 = list_at(f.ast, idxs, 1)
    if f.ast.k.d[i0] != N_NAME() || f.ast.k.d[i1] != N_NAME() { return false }
    return f.ast.rf.d[i0] == ref_make(RK_LOCAL(), v0) && f.ast.rf.d[i1] == ref_make(RK_LOCAL(), v1)
}

fn rec_try_tlet_matmul(mut f: Front, mut r: Recs, n: int) -> bool {
    let list = f.ast.b.d[n]
    let body = f.ast.c.d[n]
    if list_len(f.ast, list) != 2 || !rec_all_inferred(f, list, 2) { return false }
    if f.ast.k.d[body] != N_REDUCE() || f.ast.cv.d[body] != 0 || f.ast.a.d[body] != NM_SUM() { return false }
    let klist = f.ast.b.d[body]
    if list_len(f.ast, klist) != 1 || !rec_all_inferred(f, klist, 1) { return false }
    let x = f.ast.c.d[body]
    if f.ast.k.d[x] != N_BIN() || f.ast.a.d[x] != OP_MUL() || f.ast.rf.d[x] != 0 || f.ast.cv.d[x] != 0 { return false }
    let vi = rnum(f.ast.rf.d[list_at(f.ast, list, 0)])
    let vj = rnum(f.ast.rf.d[list_at(f.ast, list, 1)])
    let vk = rnum(f.ast.rf.d[list_at(f.ast, klist, 0)])
    mut a = f.ast.b.d[x]
    mut b = f.ast.c.d[x]
    mut ta = false
    mut tb = false
    if rec_factor2(f, a, vi, vk) { ta = false }
    else if rec_factor2(f, a, vk, vi) { ta = true }
    else if rec_factor2(f, b, vi, vk) { let tmp = a ; a = b ; b = tmp ; ta = false }
    else if rec_factor2(f, b, vk, vi) { let tmp = a ; a = b ; b = tmp ; ta = true }
    else { return false }
    if rec_factor2(f, b, vk, vj) { tb = false }
    else if rec_factor2(f, b, vj, vk) { tb = true }
    else { return false }
    let obja = f.ast.a.d[a]
    let objb = f.ast.a.d[b]
    if !touched(f, r, obja) && !touched(f, r, objb) { return false }
    let v = rnum(f.ast.rf.d[n])
    let is_mut = f.lo.mu.d[v] != 0
    rec_open(r, f.ast.at.d[n], f.ast.to.d[n])
    put_str(r.text, if is_mut { "mut " } else { "let " })
    put_name(r.text, f.nm, f.lo.name.d[v])
    put_str(r.text, " = ")
    rec_put_lifted_obj(r.text, f, r, obja)
    if ta { put_str(r.text, ".transpose()") }
    put_str(r.text, ".matmul(")
    rec_put_lifted_obj(r.text, f, r, objb)
    if tb { put_str(r.text, ".transpose()") }
    put(r.text, 41)
    rec_close(r)
    return true
}

fn rec_uses_any_idx(f: Front, x: int, list: int, many: int) -> bool {
    if x == 0 { return false }
    if f.ast.k.d[x] == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() {
        for i in irange(0, many) {
            if f.ast.rf.d[x] == f.ast.rf.d[list_at(f.ast, list, i)] { return true }
        }
        return false
    }
    mut w = ints_new(8)
    kids(f.ast, w, x)
    for i in irange(0, w.n) { if rec_uses_any_idx(f, w.d[i], list, many) { return true } }
    return false
}

fn rec_matches_idx_list(f: Front, x: int, list: int, many: int) -> bool {
    if f.ast.k.d[x] != N_INDEX() || rk(f.ast.rf.d[x]) == RK_METHOD() || f.ast.cv.d[x] != 0 { return false }
    let idxs = f.ast.b.d[x]
    if list_len(f.ast, idxs) != many { return false }
    if !rec_is_simple_tensor(f, f.ast.a.d[x]) { return false }
    for i in irange(0, many) {
        let ix = list_at(f.ast, idxs, i)
        if f.ast.k.d[ix] != N_NAME() || f.ast.rf.d[ix] != f.ast.rf.d[list_at(f.ast, list, i)] { return false }
    }
    return true
}

// Returns: 0 = not eligible, 1 = constant/plain tensor expr, 2 = recorded tensor expr
fn rec_elemwise_kind(mut f: Front, r: Recs, x: int, list: int, many: int) -> int {
    if x == 0 || f.ast.cv.d[x] != 0 { return 0 }
    let k = f.ast.k.d[x]
    if k == N_INDEX() {
        if !rec_matches_idx_list(f, x, list, many) { return 0 }
        return if touched(f, r, f.ast.a.d[x]) { 2 } else { 1 }
    }
    if k == N_BIN() {
        let op = f.ast.a.d[x]
        if op != OP_ADD() && op != OP_SUB() && op != OP_MUL() && op != OP_DIV() { return 0 }
        let a = f.ast.b.d[x]
        let b = f.ast.c.d[x]
        let ka = rec_elemwise_kind(f, r, a, list, many)
        let kb = rec_elemwise_kind(f, r, b, list, many)
        if ka > 0 && kb > 0 { return max2(ka, kb) }
        if ka > 0 && rec_class(f, seen_type(f, b)) == 1 && !touched(f, r, b) && !rec_uses_any_idx(f, b, list, many) { return ka }
        if kb > 0 && rec_class(f, seen_type(f, a)) == 1 && !touched(f, r, a) && !rec_uses_any_idx(f, a, list, many) { return kb }
        return 0
    }
    if k == N_UN() && f.ast.a.d[x] == OP_NEG() {
        return rec_elemwise_kind(f, r, f.ast.b.d[x], list, many)
    }
    if k == N_CALL() && rk(f.ast.rf.d[x]) == RK_METHOD() && list_len(f.ast, f.ast.b.d[x]) == 0 {
        let d = rnum(f.ast.rf.d[x])
        if pkg_of(f, d) == 1 && one_of_words(f, f.de.name.d[d], "exp ln sqrt rsqrt tanh sigmoid silu gelu relu softplus sin cos abs") {
            return rec_elemwise_kind(f, r, f.ast.a.d[f.ast.a.d[x]], list, many)
        }
    }
    return 0
}

fn rec_elemwise_edit(mut f: Front, mut r: Recs, x: int, list: int, many: int) {
    let k = f.ast.k.d[x]
    if k == N_INDEX() && rec_matches_idx_list(f, x, list, many) {
        rec_open(r, f.ast.at.d[x], f.ast.to.d[x])
        rec_put_lifted_obj(r.text, f, r, f.ast.a.d[x])
        rec_close(r)
        return
    }
    if k == N_BIN() {
        rec_elemwise_edit(f, r, f.ast.b.d[x], list, many)
        rec_elemwise_edit(f, r, f.ast.c.d[x], list, many)
        return
    }
    if k == N_UN() {
        rec_elemwise_edit(f, r, f.ast.b.d[x], list, many)
        return
    }
    if k == N_CALL() && rk(f.ast.rf.d[x]) == RK_METHOD() {
        rec_elemwise_edit(f, r, f.ast.a.d[f.ast.a.d[x]], list, many)
    }
}

fn rec_tlet(mut f: Front, mut r: Recs, n: int) {
    let list = f.ast.b.d[n]
    let many = list_len(f.ast, list)
    let body = f.ast.c.d[n]
    let v = rnum(f.ast.rf.d[n])
    if !touched(f, r, n) {
        if rec_class(f, f.lo.ty.d[v]) == 2 {
            rec_refuse(f, r, n, "constant index notation inside recorded function: define it before value_and_grad")
        }
        return
    }
    // Fast path 1: 2D matmul -> a[.transpose()].matmul(b[.transpose()])
    if rec_try_tlet_matmul(f, r, n) { return }
    // Fast path 2: elementwise tensor expression -> direct Rec<s> op/method tree
    if rec_all_inferred(f, list, many) && rec_elemwise_kind(f, r, body, list, many) == 2 {
        let is_mut = f.lo.mu.d[v] != 0
        rec_open(r, f.ast.at.d[n], f.ast.at.d[body])
        put_str(r.text, if is_mut { "mut " } else { "let " })
        put_name(r.text, f.nm, f.lo.name.d[v])
        put_str(r.text, " = (")
        rec_close(r)
        rec_elemwise_edit(f, r, body, list, many)
        rec_edit(r, f.ast.to.d[body], f.ast.to.d[n], ")")
        return
    }
    if many == 0 || many > 4 {
        rec_refuse(f, r, n, "index notation supports 1..4 dimensions")
        return
    }
    let id = r.tmp
    r.tmp += 1
    let is_mut = f.lo.mu.d[v] != 0
    rec_open(r, f.ast.at.d[n], f.ast.at.d[body])
    put_str(r.text, if is_mut { "mut " } else { "let " })
    put_name(r.text, f.nm, f.lo.name.d[v])
    put_str(r.text, " = { ")
    for i in irange(0, many) {
        put_str(r.text, "let _d")
        put_int(r.text, i)
        put(r.text, 95)
        put_int(r.text, id)
        put_str(r.text, " = ")
        rec_put_idx_end(r.text, f, r, list_at(f.ast, list, i))
        put_str(r.text, "; ")
    }
    put_str(r.text, "mut _el_")
    put_int(r.text, id)
    put_str(r.text, ": List<record.Rec<[1]>> = []; ")
    for i in irange(0, many) {
        let a = list_at(f.ast, list, i)
        put_str(r.text, "for ")
        put_name(r.text, f.nm, f.lo.name.d[rnum(f.ast.rf.d[a])])
        put_str(r.text, " in 0.._d")
        put_int(r.text, i)
        put(r.text, 95)
        put_int(r.text, id)
        put_str(r.text, " { ")
    }
    put_str(r.text, "_el_")
    put_int(r.text, id)
    put_str(r.text, ".push(")
    rec_close(r)
    rec_node(f, r, body, 1)
    rec_open(r, f.ast.to.d[body], f.ast.to.d[n])
    put_str(r.text, ") ")
    for i in irange(0, many) { put_str(r.text, "} ") }
    rec_fragment(r.text, r.prefix, "$rec_t.from_elems(_el_")
    put_int(r.text, id)
    put_str(r.text, ", [")
    for i in irange(0, many) {
        if i > 0 { put_str(r.text, ", ") }
        put_str(r.text, "_d")
        put_int(r.text, i)
        put(r.text, 95)
        put_int(r.text, id)
    }
    put_str(r.text, "]) }")
    rec_close(r)
}

fn rec_reduce(mut f: Front, mut r: Recs, n: int, want: int) {
    if !touched(f, r, n) {
        if want == 1 {
            rec_edit(r, f.ast.at.d[n], f.ast.at.d[n], "$rec_t.number(")
            rec_edit(r, f.ast.to.d[n], f.ast.to.d[n], ")")
        }
        return
    }
    let kind = f.ast.a.d[n]
    let list = f.ast.b.d[n]
    let many = list_len(f.ast, list)
    let body = f.ast.c.d[n]
    if many == 0 {
        rec_refuse(f, r, n, "empty reduction")
        return
    }
    // Fast path 3: whole-tensor sum/mean/max/min over elementwise expr -> (expr).sum()/mean()/max()/min()
    if (kind == NM_SUM() || kind == NM_MEAN() || kind == NM_MAX() || kind == NM_MIN()) && rec_all_inferred(f, list, many) && rec_elemwise_kind(f, r, body, list, many) == 2 {
        rec_edit(r, f.ast.at.d[n], f.ast.at.d[body], "(")
        rec_elemwise_edit(f, r, body, list, many)
        rec_edit(r, f.ast.to.d[body], f.ast.to.d[n], if kind == NM_SUM() { ").sum()" } else if kind == NM_MEAN() { ").mean()" } else if kind == NM_MAX() { ").max()" } else { ").min()" })
        return
    }
    let id = r.tmp
    r.tmp += 1
    let is_collect = kind == NM_MAX() || kind == NM_MIN() || kind == NM_LOGSUMEXP()
    rec_open(r, f.ast.at.d[n], f.ast.at.d[body])
    if is_collect {
        put_str(r.text, "{ mut _el_")
        put_int(r.text, id)
        put_str(r.text, ": List<record.Rec<[1]>> = []; ")
    } else {
        put_str(r.text, "{ mut _acc_")
        put_int(r.text, id)
        rec_fragment(r.text, r.prefix, if kind == NM_PRODUCT() { " = $rec_t.number(1.0); " } else { " = $rec_t.number(0.0); " })
        if kind == NM_MEAN() {
            put_str(r.text, "mut _cnt_")
            put_int(r.text, id)
            put_str(r.text, " = 0; ")
        }
    }
    for i in irange(0, many) {
        let a = list_at(f.ast, list, i)
        put_str(r.text, "for ")
        put_name(r.text, f.nm, f.lo.name.d[rnum(f.ast.rf.d[a])])
        put_str(r.text, " in 0..")
        rec_put_idx_end(r.text, f, r, a)
        put_str(r.text, " { ")
    }
    if is_collect {
        put_str(r.text, "_el_")
        put_int(r.text, id)
        put_str(r.text, ".push(")
    } else {
        put_str(r.text, "_acc_")
        put_int(r.text, id)
        put_str(r.text, " = _acc_")
        put_int(r.text, id)
        put_str(r.text, if kind == NM_PRODUCT() { " * (" } else { " + (" })
    }
    rec_close(r)
    rec_node(f, r, body, 1)
    rec_open(r, f.ast.to.d[body], f.ast.to.d[n])
    if is_collect {
        put_str(r.text, ") ")
        for i in irange(0, many) { put_str(r.text, "} ") }
        if kind == NM_MAX() {
            rec_fragment(r.text, r.prefix, "$rec_t.from_elems(_el_") ; put_int(r.text, id) ; put_str(r.text, ", [_el_") ; put_int(r.text, id) ; put_str(r.text, ".len()]).max() }")
        } else if kind == NM_MIN() {
            rec_fragment(r.text, r.prefix, "$rec_t.from_elems(_el_") ; put_int(r.text, id) ; put_str(r.text, ", [_el_") ; put_int(r.text, id) ; put_str(r.text, ".len()]).min() }")
        } else {
            rec_fragment(r.text, r.prefix, "record.logsumexp($rec_t.from_elems(_el_") ; put_int(r.text, id) ; put_str(r.text, ", [_el_") ; put_int(r.text, id) ; put_str(r.text, ".len()])) }")
        }
    } else {
        put_str(r.text, "); ")
        if kind == NM_MEAN() { put_str(r.text, "_cnt_") ; put_int(r.text, id) ; put_str(r.text, " += 1; ") }
        for i in irange(0, many) { put_str(r.text, "} ") }
        if kind == NM_MEAN() {
            put_str(r.text, "_acc_") ; put_int(r.text, id) ; put_str(r.text, " / f32(_cnt_") ; put_int(r.text, id) ; put_str(r.text, ") }")
        } else {
            put_str(r.text, "_acc_") ; put_int(r.text, id) ; put_str(r.text, " }")
        }
    }
    rec_close(r)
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

// A captured tensor may need rec_t.lift(name). Keep its label outside
// the wrapped expression. A trait and its impl may name a slot differently.
fn rec_argument(mut f: Front, mut r: Recs, n: int, want: int, label: int) {
    let value = f.ast.a.d[n]
    let at = f.ast.at.d[n]
    let short = f.ast.d.d[n] == 1
    if short || label != f.ast.b.d[n] {
        rec_open(r, at, if short { at } else { at + f.nm.size.d[f.ast.b.d[n]] })
        put_name(r.text, f.nm, label)
        if short { put_str(r.text, ": ") }
        rec_close(r)
    }
    rec_node(f, r, value, want)
    if short { rec_edit(r, f.ast.to.d[value], f.ast.to.d[n], "") }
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
            let sd = f.ty.a.d[ty_head(f.ty, f.ast.ty.d[n])]
            mut end = f.ast.to.d[what]
            for pos in irange(f.ast.at.d[what], f.ast.to.d[what]) {
                if f.src.text.d[pos] == 60 { end = pos ; break }
            }
            rec_open(r, f.ast.at.d[what], end)
            put_second(r.text, f, sd)
            rec_close(r)
            if end < f.ast.to.d[what] && f.ast.k.d[what] == N_INST() {
                let targs = f.ast.b.d[what]
                for i in irange(0, list_len(f.ast, targs)) { rec_written(f, r, list_at(f.ast, targs, i), 0) }
            }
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
    let obj = if kind == RK_METHOD() { f.ast.a.d[callee(f, n)] } else { 0 }
    if pkg_of(f, d) != 1 || rec_layer_method(f, d) {
        if recorded(f, r, obj) || rec_any_arg(f, r, list) {
            // A helper can return its input or a newly recorded constant.
            // The result must refer to our tape in either case.
            let anchor = is_tensor32(f, seen_type(f, n))
            if anchor { rec_edit(r, f.ast.at.d[n], f.ast.at.d[n], "record.on_recording($rec_t, ") }
            rec_call_own(f, r, n, d, obj, list)
            if anchor { rec_edit(r, f.ast.to.d[n], f.ast.to.d[n], ")") }
        } else { rec_inside(f, r, n) }
        return
    }
    let name = f.de.name.d[d]
    if obj == 0 {
        if !rec_any_arg(f, r, list) { rec_args(f, r, list) ; return }
        if in_module(f, d, "nn") && one_of_words(f, name, "apply_layers route_experts embedding add_bias scale_columns frozen_project rms_norm layer_norm softmax log_softmax logsumexp rope attention grouped_attention flash_attention cross_entropy conv2d") {
            if rec_number_arg(f, r, list) { rec_refuse(f, r, n, "this number may not depend on the parameters") }
            rec_open(r, f.ast.at.d[what], f.ast.to.d[what])
            put_str(r.text, "record.")
            put_name(r.text, f.nm, name)
            rec_close(r)
            rec_args(f, r, list)
            return
        }
        // Automatic finite-difference fallback for arbitrary stdlib f32 -> f32 functions without @twin
        if list_len(f.ast, list) == 1 && rec_class(f, f.ast.ty.d[n]) == 1 {
            let a0 = f.ast.a.d[list_at(f.ast, list, 0)]
            if rec_class(f, seen_type(f, a0)) == 1 && recorded(f, r, a0) {
                rec_open(r, f.ast.at.d[n], f.ast.at.d[a0])
                rec_fragment(r.text, r.prefix, "$rec_t.apply_fd(")
                rec_close(r)
                rec_node(f, r, a0, 1)
                rec_open(r, f.ast.to.d[a0], f.ast.to.d[n])
                put_str(r.text, ", |_x| ")
                put_slice(r.text, f.src.text.d, f.ast.at.d[what], f.ast.to.d[what] - f.ast.at.d[what])
                put_str(r.text, "(_x))")
                rec_close(r)
                return
            }
        }
        rec_refuse(f, r, n, "this function of the library has no recorded form")
        return
    }
    let of = seen_type(f, obj)
    if is_tensor32(f, of) || (rec_class(f, of) == 1 && recorded(f, r, obj)) {
        if one_of_words(f, name, "max min") && list_len(f.ast, list) == 1 {
            let a0 = f.ast.a.d[list_at(f.ast, list, 0)]
            let is_max = name_is(f.nm, name, "max")
            let mname = if recorded(f, r, a0) { (if is_max { "max_with" } else { "min_with" }) } else { (if is_max { "max_f32" } else { "min_f32" }) }
            rec_node(f, r, obj, 0)
            rec_edit(r, f.ast.to.d[obj] + 1, f.ast.at.d[list_at(f.ast, list, 0)] - 1, mname)
            rec_args(f, r, list)
            return
        }
        if name_is(f.nm, name, "pow") && list_len(f.ast, list) == 1 {
            let a0 = f.ast.a.d[list_at(f.ast, list, 0)]
            rec_node(f, r, obj, 0)
            if recorded(f, r, a0) {
                rec_edit(r, f.ast.to.d[obj] + 1, f.ast.at.d[list_at(f.ast, list, 0)] - 1, "pow_rec")
            }
            rec_args(f, r, list)
            return
        }
        if !one_of_words(f, name, "exp ln sqrt rsqrt tanh sigmoid silu gelu relu softplus sin cos abs sum mean max min clamp pow matmul matmul_transposed transpose reshape len") || (rec_class(f, of) == 1 && one_of_words(f, name, "sum mean matmul matmul_transposed transpose reshape len")) {
            // Automatic finite-difference fallback for arbitrary f32 -> f32 methods without @twin
            if rec_class(f, of) == 1 && list_len(f.ast, list) == 0 && rec_class(f, f.ast.ty.d[n]) == 1 {
                rec_edit(r, f.ast.at.d[n], f.ast.at.d[obj], "$rec_t.apply_fd(")
                rec_node(f, r, obj, 1)
                rec_open(r, f.ast.to.d[obj], f.ast.to.d[n])
                put_str(r.text, ", |_x| _x.")
                put_name(r.text, f.nm, name)
                put_str(r.text, "())")
                rec_close(r)
                return
            }
            rec_refuse(f, r, n, "this function has no recorded form")
            return
        }
    } else if rec_number_arg(f, r, list) { rec_refuse(f, r, n, "a number that is recorded cannot go in there") }
    rec_node(f, r, obj, 0)
    rec_args(f, r, list)
}

// A function of the program: its copy is called, with the tape in front
// A method's own parameters come first on its copy. Receiver parameters
// follow them and are inferred from the receiver as on the original call.
// In particular a number used only in the body cannot be inferred anew.
fn rec_callee(mut f: Front, mut r: Recs, n: int, c: int) {
    put_clone(r.text, f, r, c)
    let ref = f.ast.a.d[n]
    if f.ast.k.d[ref] != N_INST() { return }
    let args = f.ast.b.d[ref]
    put(r.text, 60)
    for i in irange(0, list_len(f.ast, args)) {
        if i > 0 { put_str(r.text, ", ") }
        let x = list_at(f.ast, args, i)
        let t = f.ast.ty.d[x]
        if f.ast.k.d[x] >= Y_NAME() && t != 0 && rec_class(f, t) == 2 { put_rec_type(r.text, f, t) }
        else { put_slice(r.text, f.src.text.d, f.ast.at.d[x], f.ast.to.d[x] - f.ast.at.d[x]) }
    }
    put(r.text, 62)
}

// A method call is checked against the trait's signature. For a known
// receiver, record the same implementation that lowering will execute.
// A method with only a bound or a vtable has no single body to copy.
fn rec_target(mut f: Front, mut r: Recs, n: int, d: int) -> int {
    let owner = f.de.own.d[d]
    if owner == 0 || f.de.kind.d[owner] != D_TRAIT() { return d }
    let xt = f.ast.xt.d[n]
    if xt != 0 && (list_flags(f.ty, xt) & 7) == 0 {
        mut out = ints_new(2)
        let body = trait_call(f, d, xt, out)
        if body > 0 { return body }
    }
    // The size in Score<n> can remain generic when the impl itself is
    // known. Ask for the trait with the exact arguments of this call.
    if xt != 0 && (list_flags(f.ty, xt) & 7) == TF_PAR() {
        let me = tl_at(f.ty, xt, 0)
        if f.ty.kind.d[me] == K_NOM() {
            let top = f.ix.stk.n
            for i in irange(0, tl_len(f.ty, info(f, owner, I_GENS()))) { ints_push(f.ix.stk, tl_at(f.ty, xt, i + 1)) }
            let tr = ty_make(f.ty, K_TRAIT(), owner, stk_list(f, top))
            let mark = trail_open(f)
            let resolved = impl_get(f, tr, me)
            trail_close(f, mark, false)
            if resolved > 0 {
                let body = member_find(f, resolved, f.de.name.d[d])
                if body > 0 { return body }
            }
        }
    }
    rec_refuse(f, r, n, "a recorded trait method needs a concrete implementation at this call")
    return 0
}

fn rec_call_own(mut f: Front, mut r: Recs, n: int, d: int, obj: int, list: int) {
    if obj != 0 {
        let t = seen_type(f, obj)
        let td = rec_virtual_call(f, d, t)
        if td != 0 {
            rec_request(r, td)
            rec_node(f, r, obj, 0)
            if f.ty.kind.d[ty_head(f.ty, t)] == K_PAR() && rec_dynamic(f, t) == 0 {
                rec_open(r, f.ast.to.d[obj], f.ast.to.d[obj])
                put_rec_slot(r.text, r, td)
                rec_fragment(r.text, r.prefix, "($rec_t, false)")
                rec_close(r)
            }
            for i in irange(0, list_len(f.ast, list)) {
                let a = list_at(f.ast, list, i)
                rec_argument(f, r, a, 0, if f.ast.b.d[a] == 0 { 0 } else { name_of_str(f.nm, "x") })
            }
            return
        }
    }
    let target = rec_target(f, r, n, d)
    if target == 0 { return }
    mut mask = 0
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        if rk(f.ast.rf.d[x]) == RK_FIELD() && rec_class(f, f.ast.ty.d[f.ast.a.d[x]]) == 1 && recorded(f, r, f.ast.a.d[x]) { mask = bor(mask, 1 << min2(rnum(f.ast.rf.d[x]), 60)) }
    }
    if obj != 0 && rec_class(f, seen_type(f, obj)) == 1 && recorded(f, r, obj) { mask = bor(mask, 1) }
    let c = rec_fn(r, target, mask)
    let count = list_len(f.ast, list)
    let first = if count > 0 { f.ast.at.d[list_at(f.ast, list, 0)] } else { f.ast.to.d[n] - 1 }
    if obj != 0 {
        rec_open(r, f.ast.at.d[n], f.ast.at.d[n])
        rec_callee(f, r, n, c)
        rec_fragment(r.text, r.prefix, "($rec_t, ")
        rec_close(r)
        rec_node(f, r, obj, 0)
        rec_edit(r, f.ast.to.d[obj], first, if count > 0 { ", " } else { "" })
    } else {
        rec_open(r, f.ast.at.d[n], first)
        rec_callee(f, r, n, c)
        rec_fragment(r.text, r.prefix, if count > 0 { "($rec_t, " } else { "($rec_t" })
        rec_close(r)
    }
    for i in irange(0, count) {
        let a = list_at(f.ast, list, i)
        mut label = f.ast.b.d[a]
        if target != d && label != 0 && rk(f.ast.rf.d[a]) == RK_FIELD() {
            let slot = rnum(f.ast.rf.d[a])
            if slot < info(f, target, I_NPAR()) { label = f.ast.a.d[param_node(f, target, slot)] }
        }
        rec_argument(f, r, a, 0, label)
    }
}

// The receiver and the arguments of a call that stays as it is
fn rec_inside(mut f: Front, mut r: Recs, n: int) {
    if rk(f.ast.rf.d[n]) == RK_METHOD() { rec_node(f, r, f.ast.a.d[callee(f, n)], 0) }
    rec_args(f, r, f.ast.b.d[n])
}

// The number of the copy of function d
fn rec_fn(mut r: Recs, d: int, mask: int) -> int {
    for i in irange(0, r.fns.n / 2) { if r.fns.d[2 * i] == d && r.fns.d[2 * i + 1] == mask { return i } }
    ints_push(r.fns, d)
    return ints_push(r.fns, mask) / 2
}
fn put_clone(mut o: Bytes, f: Front, r: Recs, c: int) {
    put_record_module(o, f, r.fns.d[2 * c])
    put_clone_name(o, f, r, c)
}
fn put_clone_name(mut o: Bytes, f: Front, r: Recs, c: int) {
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
    if k == Y_DYN() {
        let dt = type_node(f, y, r.d)
        if rec_dynamic(f, dt) != 0 {
            rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
            put_rec_type(r.text, f, dt)
            rec_close(r)
        }
        return
    }
    if k == Y_NAME() {
        let args = f.ast.b.d[y]
        let t = type_node(f, y, r.d)
        if rec_dynamic(f, t) != 0 {
            rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
            put_rec_type(r.text, f, t)
            rec_close(r)
            return
        }
        if result == 1 && ty_head(f.ty, t) == TY_F32() { rec_edit(r, f.ast.at.d[y], f.ast.to.d[y], "record.Rec<[1]>") ; return }
        if is_tensor32(f, t) {
            // Only Tensor itself has the shape in argument two. In an
            // alias like Matrix<rows, cols> both arguments are dimensions.
            if list_len(f.ast, args) == 2 && last_name(f, f.ast.a.d[y]) == f.de.name.d[f.lang.d[LANG_TENSOR()]] {
                rec_edit(r, f.ast.at.d[y], f.ast.at.d[list_at(f.ast, args, 1)], "record.Rec<")
            } else {
                rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
                put_rec_type(r.text, f, t)
                rec_close(r)
            }
            return
        }
        // A type alias changes the argument list, even when both sides
        // have one argument (Stack<w> = Sequential<[_, w]>). Recorded
        // declarations also need any omitted defaults spelled out.
        let base = ty_head(f.ty, t)
        if rec_class(f, base) == 2 && !is_par(f, base) {
            let td = type_decl(f, f.ast.a.d[y], r.d)
            if td > 0 && (f.de.kind.d[td] == D_ALIAS() || list_len(f.ast, args) != tl_len(f.ty, info(f, td, I_GENS()))) {
                rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
                put_rec_type(r.text, f, base)
                rec_close(r)
                return
            }
        }
        if rec_struct(f, t) {
            let sd = f.ty.a.d[ty_head(f.ty, t)]
            if list_len(f.ast, args) > 0 {
                mut lt = f.ast.at.d[list_at(f.ast, args, 0)]
                while lt > f.ast.at.d[y] && f.src.text.d[lt] != 60 { lt -= 1 }
                rec_open(r, f.ast.at.d[y], lt)
                put_second(r.text, f, sd)
                rec_close(r)
                for i in irange(0, list_len(f.ast, args)) {
                    let x = list_at(f.ast, args, i)
                    if rec_size_par(f, sd, i) || rec_layer_par(f, sd, i) { continue }
                    if f.ast.k.d[x] >= Y_NAME() && f.ast.k.d[x] <= Y_SELF() { rec_written(f, r, x, 0) }
                }
            } else {
                rec_open(r, f.ast.at.d[y], f.ast.to.d[y])
                put_second(r.text, f, sd)
                rec_close(r)
            }
            return
        }
        for i in irange(0, list_len(f.ast, args)) {
            let x = list_at(f.ast, args, i)
            if f.ty.kind.d[t] == K_NOM() && rec_size_par(f, f.ty.a.d[t], i) { continue }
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

fn put_written(mut f: Front, mut r: Recs, y: int, result: int) {
    let first = r.at.n
    rec_written(f, r, y, result)
    rec_copy_out(f, r, first, f.ast.at.d[y], f.ast.to.d[y], false)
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
        // Even a parameterless layer can read configuration from self.
        // Its clone is a free function, so all such reads need the new name.
        let receiver = i == 0 && f.ast.b.d[param_node(f, d, i)] == 0
        if receiver || class == 2 || (class == 1 && ((mask >> min2(i, 60)) & 1) == 1) { rec_mark(r, lo + i) }
    }
    if dec(f.ast, node, R_BODY()) == 0 { rec_refuse(f, r, node, "it has no body") ; return }
    rec_vars(f, r, dec(f.ast, node, R_BODY()))
    put_str(r.out, "pub fn ")
    put_clone_name(r.out, f, r, c)
    mut some = 0
    some = put_rec_gens(r.out, f, dec(f.ast, node, R_GENS()), some)
    if own != 0 { if f.de.kind.d[own] == D_IMPL() { some = put_rec_gens(r.out, f, dec(f.ast, f.de.node.d[own], R_GENS()), some) } }
    if some == 1 { put(r.out, 62) }
    rec_fragment(r.out, r.prefix, "($rec_t: record.Recorder")
    for i in irange(0, list_len(f.ast, params)) {
        let p = list_at(f.ast, params, i)
        put_str(r.out, ", ")
        if f.ast.d.d[p] == 1 {
            put_str(r.out, "mut ")
        }
        if f.ast.b.d[p] == 0 {
            rec_fragment(r.out, r.prefix, "$self_r: ")
            put_rec_type(r.out, f, tl_at(f.ty, info(f, d, I_PARAMS()), i))
            r.self = 1
            continue
        }
        put_name(r.out, f.nm, f.ast.a.d[p])
        put_str(r.out, ": ")
        if rec_is(r, lo + i) && rec_class(f, tl_at(f.ty, info(f, d, I_PARAMS()), i)) == 1 { put_str(r.out, "record.Rec<[1]>") ; continue }
        put_written(f, r, f.ast.b.d[p], 0)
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
        put_written(f, r, result, 1)
        r.want = 1
    }
    put(r.out, 32)
    let body = dec(f.ast, node, R_BODY())
    let first = r.at.n
    rec_node(f, r, body, r.want)
    rec_origin(r, 0, r.out.n, f.ast.at.d[node], f.ast.at.d[body])
    rec_copy_out(f, r, first, f.ast.at.d[body], f.ast.to.d[body], true)
    put(r.out, 10)
    rec_keep(r)
}

// What was written goes to the end of its file
fn rec_keep(mut r: Recs) {
    ints_push(r.originEnd, r.origins.n)
    ints_push(r.file, r.outfile)
    ints_push(r.start, r.all.n)
    ints_push(r.len, r.out.n)
    put_slice(r.all, r.out.d, 0, r.out.n)
}

// The helper is at file scope, even when grad occurs inside a generic
// method. Bind exactly the free parameters of the actual input type.
// For example, Pair<Mat<n, n>, Vector<m>> needs <n, m> once each.
fn rec_free(mut t: Types, x: int, mut pars: Ints) {
    if (t.flags.d[x] & TF_PAR()) == 0 || ty_seen(t, x) { return }
    ty_keep(t, x, 0)
    let k = t.kind.d[x]
    let a = t.a.d[x]
    let b = t.b.d[x]
    if k == K_PAR() { ints_push(pars, x) ; return }
    if k == K_NOM() || k == K_TRAIT() || k == K_ITEM() {
        for i in irange(0, tl_len(t, b)) { rec_free(t, tl_at(t, b, i), pars) }
        return
    }
    if k == K_TUPLE() || k == K_DIMS() || k == K_FN() || k == K_DFN() {
        for i in irange(0, tl_len(t, a)) { rec_free(t, tl_at(t, a, i), pars) }
        if k == K_FN() || k == K_DFN() { rec_free(t, b, pars) }
        return
    }
    rec_free(t, a, pars)
    if k == K_ARR() || k == K_SIMD() { rec_free(t, b, pars) }
}

// In a field declared as T: Layer (including List<T>), enter by the
// declared interface. The result has one representation for all impls.
fn rec_field_owner(mut f: Front, t: int, d: int) -> int {
    let pars = info(f, d, I_GENS())
    let args = f.ty.b.d[t]
    let base = f.ix.stk.n
    for i in irange(0, tl_len(f.ty, args)) {
        let tr = rec_dynamic(f, tl_at(f.ty, pars, i))
        if tr == 0 { ints_push(f.ix.stk, tl_at(f.ty, args, i)) }
        else { ints_push(f.ix.stk, ty_make(f.ty, K_DYN(), ty_subst(f.ty, tr, pars, args), 0)) }
    }
    return ty_make(f.ty, K_NOM(), d, stk_list(f, base))
}

// The function that brings type number x onto the tape, and the second form of a structure
fn rec_write_enter(mut f: Front, mut r: Recs, x: int) {
    let t = ty_full(f.ty, r.tys.d[x])
    r.out.n = 0
    put_str(r.out, "pub fn enter_recorded_")
    put_int(r.out, x)
    if (f.ty.flags.d[t] & TF_PAR()) != 0 {
        mut pars = ints_new(4)
        f.ty.stamp += 1
        rec_free(f.ty, t, pars)
        if pars.n > 0 {
            put(r.out, 60)
            for i in irange(0, pars.n) {
                if i > 0 { put_str(r.out, ", ") }
                let p = pars.d[i]
                put_whole_type(r.out, f, p)
                let bounds = f.pa.bounds.d[f.ty.a.d[p]]
                if bounds != 0 { put_str(r.out, ": ") ; put_bounds(r.out, f, bounds, 0) }
            }
            put(r.out, 62)
        }
    }
    rec_fragment(r.out, r.prefix, "($rec_t: record.Recorder, $rec_x: ")
    put_whole_type(r.out, f, t)
    rec_fragment(r.out, r.prefix, ", $rec_leaf: bool) -> ")
    put_rec_type(r.out, f, t)
    put_str(r.out, " { ")
    mut v = bytes_new(32)
    if !rec_struct(f, t) {
        rec_fragment(v, r.prefix, "$rec_x")
        put_entered(f, r, t, v, 0)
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
    let gens = dec(f.ast, node, R_GENS())
    let bare = dec_has(f.ast, node, RF_TUPLE())
    let owner = rec_field_owner(f, t, d)
    if owner == t { put_second(r.out, f, d) } else { put_rec_type(r.out, f, t) }
    put(r.out, 40)
    for i in irange(0, list_len(f.ast, fields)) {
        let p = list_at(f.ast, fields, i)
        if i > 0 { put_str(r.out, ", ") }
        v.n = 0
        rec_fragment(v, r.prefix, "$rec_x.")
        if bare { put_int(v, i) } else {
            put_name(r.out, f.nm, f.ast.a.d[p])
            put_str(r.out, ": ")
            put_name(v, f.nm, f.ast.a.d[p])
        }
        put_entered(f, r, field_type(f, owner, d, field_rec(f, d, i)), v, 0)
    }
    put_str(r.out, ") }") ; put(r.out, 10)
    // Emit the recorded struct definition only once per declaration (supports multiple generic instantiations)
    mut emitted = false
    for s in irange(0, r.sdone.n) { if r.sdone.d[s] == d { emitted = true } }
    if emitted { rec_origin(r, 0, r.out.n, f.ast.at.d[node], f.ast.at.d[node]) ; rec_keep(r) ; return }
    ints_push(r.sdone, d)
    // the structure itself
    put_str(r.out, "pub struct ")
    put_second_name(r.out, f, d)
    mut written = 0
    if put_rec_gens(r.out, f, gens, written) == 1 { put(r.out, 62) }
    put_str(r.out, if bare { "(" } else { " { " })
    for i in irange(0, list_len(f.ast, fields)) {
        let p = list_at(f.ast, fields, i)
        if i > 0 { put_str(r.out, ", ") }
        put_str(r.out, "pub ")
        if !bare { put_name(r.out, f.nm, f.ast.a.d[p]) ; put_str(r.out, ": ") }
        put_written(f, r, f.ast.b.d[p], 0)
        let init = f.ast.c.d[p]
        if init != 0 { if rec_class(f, field_type(f, t, d, field_rec(f, d, i))) == 0 || f.ast.k.d[init] == N_NONE() {
            put_str(r.out, " = ")
            put_slice(r.out, f.src.text.d, f.ast.at.d[init], f.ast.to.d[init] - f.ast.at.d[init])
        } }
    }
    put_str(r.out, if bare { ")" } else { " }" })
    put(r.out, 10)
    rec_origin(r, 0, r.out.n, f.ast.at.d[node], f.ast.at.d[node])
    rec_keep(r)
}

// ---- the calls of nn ------------------------------------------------------------------------------------------------------------------------
// Which function of nn is called at n: 1 value_and_grad, 2 grad, 3 check_grad, 4/5 precision, 6/7 device, 0 another one
fn rec_entry(f: Front, n: int) -> int {
    if f.ast.k.d[n] != N_CALL() || rk(f.ast.rf.d[n]) != RK_DECL() { return 0 }
    let d = rnum(f.ast.rf.d[n])
    if pkg_of(f, d) != 1 || f.de.own.d[d] != 0 { return 0 }
    let name = f.de.name.d[d]
    let k = if name_is(f.nm, name, "value_and_grad") { 1 } else if name_is(f.nm, name, "grad") { 2 } else if name_is(f.nm, name, "check_grad") { 3 } else if name_is(f.nm, name, "value_and_grad_precision") { 4 } else if name_is(f.nm, name, "grad_precision") { 5 } else if name_is(f.nm, name, "value_and_grad_on") { 6 } else if name_is(f.nm, name, "grad_on") { 7 } else { 0 }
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

// A callable captured as a function has no written parameter or call
// to edit. The argument of grad is the leaf. Its receiver is constant.
fn rec_callback(mut f: Front, mut r: Recs, fa: int, fun: int, x: int, compare: bool) {
    let body = f.ast.c.d[f.ast.b.d[fun]]
    let ref = f.ast.rf.d[body]
    if rk(ref) != RK_METHOD() || (pkg_of(f, rnum(ref)) == 1 && !rec_layer_method(f, rnum(ref))) {
        rec_refuse(f, r, fun, "the call method needs a recorded form")
        return
    }
    let receiver = f.ast.a.d[callee(f, body)]
    let t = seen_type(f, receiver)
    let td = rec_virtual_call(f, rnum(ref), t)
    let target = if td > 0 { rnum(ref) } else { rec_target(f, r, body, rnum(ref)) }
    if target == 0 { return }
    let lift = rec_class(f, t) == 2
    let short = f.ast.d.d[fa] == 1
    rec_open(r, f.ast.at.d[fun], if short { f.ast.to.d[fa] } else { f.ast.to.d[fun] })
    if short { put_str(r.text, "f: ") }
    // Bind at this argument's position, outside the tape. Even check_grad,
    // which evaluates a plain copy many times, constructs the layer once.
    rec_fragment(r.text, r.prefix, "{ let $rec_layer = ")
    put_slice(r.text, f.src.text.d, f.ast.at.d[fun], f.ast.to.d[fun] - f.ast.at.d[fun])
    put_str(r.text, "; ")
    if compare { put(r.text, 40) }
    rec_fragment(r.text, r.prefix, "|$rec_t, $rec_v: ")
    put_rec_type(r.text, f, seen_type(f, x))
    put_str(r.text, "| ")
    if td > 0 {
        rec_request(r, td)
        rec_fragment(r.text, r.prefix, "$rec_layer")
        put_rec_slot(r.text, r, td)
        rec_fragment(r.text, r.prefix, "($rec_t, false)($rec_v)")
    } else {
        put_clone(r.text, f, r, rec_fn(r, target, 0))
        rec_fragment(r.text, r.prefix, "($rec_t, ")
        if lift {
            put_enter_call(r.text, f, r.tys, t)
            rec_fragment(r.text, r.prefix, "($rec_t, ")
        }
        rec_fragment(r.text, r.prefix, "$rec_layer")
        if lift { put_str(r.text, ", false)") }
        rec_fragment(r.text, r.prefix, ", $rec_v)")
    }
    if compare { rec_fragment(r.text, r.prefix, ", |$rec_v| $rec_layer($rec_v))") }
    put_str(r.text, " }")
    rec_close(r)
}

fn rec_site(mut f: Front, mut r: Recs, n: int, which: int) {
    let what = f.ast.a.d[n]
    let fa = rec_arg(f, n, 0)
    let xa = rec_arg(f, n, 1)
    if fa == 0 || xa == 0 { return }
    let fun = f.ast.a.d[fa]
    let x = f.ast.a.d[xa]
    let callback = f.ast.k.d[fun] == N_BLOCK() && f.ast.d.d[fun] == 1
    rec_edit(r, f.ast.at.d[what], f.ast.to.d[what], if which == 1 { "record.value_and_grad" } else if which == 2 { "record.grad" } else if which == 4 { "record.value_and_grad_precision" } else if which == 5 { "record.grad_precision" } else if which == 6 { "record.value_and_grad_on" } else if which == 7 { "record.grad_on" } else if callback { "record.check_layer_grad" } else { "record.check_grad" })
    r.self = 0
    r.want = 1
    r.var.n = 0
    if callback {
        rec_callback(f, r, fa, fun, x, which == 3)
    } else if f.ast.k.d[fun] == N_CLOSURE() {
        // Only what is declared inside is recorded; what the closure sees outside is a constant
        rec_vars(f, r, fun)
        let pars = f.ast.a.d[fun]
        if list_len(f.ast, pars) == 0 { rec_refuse(f, r, fun, "it takes the parameters") ; return }
        let p = list_at(f.ast, pars, 0)
        rec_edit(r, f.ast.at.d[p], f.ast.at.d[p], "$rec_t, ")
        rec_pattern(f, r, f.ast.a.d[p])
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
        let short = f.ast.d.d[fa] == 1
        rec_open(r, f.ast.at.d[fun], if short { f.ast.to.d[fa] } else { f.ast.to.d[fun] })
        if short { put_str(r.text, "f: ") }
        rec_fragment(r.text, r.prefix, "|$rec_t, $rec_v| ")
        put_clone(r.text, f, r, rec_fn(r, rnum(ref), 0))
        rec_fragment(r.text, r.prefix, "($rec_t, $rec_v)")
        rec_close(r)
    }
    if which == 3 { let s = rec_arg(f, n, 2) ; if s != 0 { if f.ast.b.d[s] == 0 { rec_edit(r, f.ast.at.d[s], f.ast.at.d[s], "step: ") } } }
    if which == 4 || which == 5 { let s = rec_arg(f, n, 2) ; if s != 0 { if f.ast.b.d[s] == 0 { rec_edit(r, f.ast.at.d[s], f.ast.at.d[s], "precision: ") } } }
    if which == 6 || which == 7 { let s = rec_arg(f, n, 2) ; if s != 0 { if f.ast.b.d[s] == 0 { rec_edit(r, f.ast.at.d[s], f.ast.at.d[s], "device: ") } } }
    // Insert after the last argument, before a trailing comma or comment.
    let args = f.ast.b.d[n]
    let close = f.ast.to.d[list_at(f.ast, args, list_len(f.ast, args) - 1)]
    rec_open(r, close, close)
    rec_fragment(r.text, r.prefix, ", enter: |$rec_t, $rec_v| ")
    let t = seen_type(f, x)
    if rec_class(f, t) != 2 { rec_refuse(f, r, x, "it holds no tensor of f32, so there is nothing to derive by") }
    mut v = bytes_new(16)
    if rec_dynamic(f, t) != 0 {
        let td = f.ty.a.d[rec_dynamic(f, t)]
        rec_request(r, td)
        rec_fragment(r.text, r.prefix, "$rec_v")
        put_rec_slot(r.text, r, td)
        rec_fragment(r.text, r.prefix, "($rec_t, true)")
    } else if is_tensor32(f, t) { rec_fragment(r.text, r.prefix, "$rec_t.enter($rec_v, true)") } else {
        put_enter_call(r.text, f, r.tys, t)
        rec_fragment(r.text, r.prefix, "($rec_t, $rec_v, true)")
    }
    if which == 3 && !callback {
        put_str(r.text, ", plain: ")
        put_slice(r.text, f.src.text.d, f.ast.at.d[fun], f.ast.to.d[fun] - f.ast.at.d[fun])
    }
    rec_close(r)
}

// Is there a call to be written anew? Only files from `first` on belong to the program
fn record_calls(f: Front, first: int) -> bool {
    if first >= f.src.starts.n { return false }
    let from = f.src.starts.d[first]
    // Check explicit layer contracts even when only saving or restoring
    // parameters. Such a program needs the same parameter visitor as training.
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] == D_TRAIT() && pkg_of(f, d) != 1 && rec_opted(f, d) { return true }
    }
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
        rec_copy(f, r, o, 0, f.ast.at.d[n], f.ast.to.d[n], false)
        p = f.ast.to.d[n]
        ints_push(edits, f.ast.at.d[n] - from)
        ints_push(edits, p - from)
        ints_push(edits, o.n - before)
    }
    put_slice(o, f.src.text.d, p, end - p)
    return order.n > 0
}

// A virtual slot is added to the in-memory copy, next to the original
// methods. The receiver is entered exactly once. The closure carries both
// its concrete recorded type and the originating tape across the vtable.
fn rec_write_slot(mut f: Front, mut r: Recs, owner: int, td: int, d: int) {
    let pos = f.ast.to.d[f.de.node.d[owner]] - 1
    if f.src.text.d[pos] != 125 { rec_refuse(f, r, f.de.node.d[owner], "write the layer methods inside braces") ; return }
    r.out.n = 0
    put(r.out, 10)
    put_str(r.out, "    fn ")
    put_slot_name(r.out, r, td)
    rec_fragment(r.out, r.prefix, "(self, $rec_t: record.Recorder, $rec_leaf: bool) -> ")
    put_traced_signature(r.out, f, d, 0, 0)
    if owner != td {
        let ty = impl_self(f, owner)
        rec_fragment(r.out, r.prefix, " { let $self_r = ")
        mut v = bytes_new(8)
        put_str(v, "self")
        put_entered(f, r, ty, v, 0)
        rec_fragment(r.out, r.prefix, "; record.Traced(|$rec_v| { record.check_layer($rec_t, $rec_v); record.layer_result($rec_t, ")
        put_clone(r.out, f, r, rec_fn(r, d, 0))
        rec_fragment(r.out, r.prefix, "($rec_t, $self_r, $rec_v)) }) }")
    } else if pkg_of(f, td) != 1 {
        // Defaults dispatch on the concrete Self. Parameter visitors borrow
        // one tensor at a time. A coordinated optimiser step additionally
        // checks the layout of each of its four operands.
        put(r.out, 10)
        put_str(r.out, "    fn ")
        put_slot_name(r.out, r, td)
        put_str(r.out, "_named(mut self, path: str, f: fn(str, [int], mut [f32])) { nn.visit_layer(mut self, path, f) }")
        put(r.out, 10)
        put_str(r.out, "    fn ")
        put_slot_name(r.out, r, td)
        put_str(r.out, "_view(self, path: str, f: fn(str, [int], [f32])) { nn.inspect_layer(self, path, f) }")
        put(r.out, 10)
        put_str(r.out, "    fn ")
        put_slot_name(r.out, r, td)
        put_str(r.out, "_values(mut self, f: fn(mut [f32])) { nn.visit_values(mut self, f) }")
        put(r.out, 10)
        put_str(r.out, "    fn ")
        put_slot_name(r.out, r, td)
        put_str(r.out, "_layout(self, mut out: List<u8>) { nn.describe_layer(self, mut out) }")
        put(r.out, 10)
        put_str(r.out, "    fn ")
        put_slot_name(r.out, r, td)
        put_str(r.out, "_get(self) -> nn.LayerState { nn.read_layer_state(self) }")
        put(r.out, 10)
        put_str(r.out, "    fn ")
        put_slot_name(r.out, r, td)
        put_str(r.out, "_set(mut self, state: nn.LayerState) { nn.put_layer_state(mut self, state) }")
    }
    put(r.out, 10)
    r.outfile = 0 - 1 - pos
    rec_keep(r)
}

// The ordinary Params walk cannot see fields behind a dyn value. Generate
// the adapter in the module of the trait so private layer types also work.
fn rec_write_params(mut f: Front, mut r: Recs, td: int) {
    let node = f.de.node.d[td]
    r.outfile = file_of(f, f.ast.at.d[node])
    r.out.n = 0
    put_str(r.out, "impl")
    mut written = 0
    if put_rec_gens(r.out, f, dec(f.ast, node, R_GENS()), written) != 0 { put(r.out, 62) }
    put_str(r.out, " nn.Params for dyn ")
    put_name(r.out, f.nm, f.de.name.d[td])
    put_args(r.out, f, info(f, td, I_GENS()))
    put_str(r.out, " {")
    put(r.out, 10)
    put_str(r.out, "fn each_named(mut self, path: str, f: fn(str, [int], mut [f32])) { self")
    put_rec_slot(r.out, r, td)
    put_str(r.out, "_named(path, f) }")
    put(r.out, 10)
    put_str(r.out, "fn each_view(self, path: str, f: fn(str, [int], [f32])) { self")
    put_rec_slot(r.out, r, td)
    put_str(r.out, "_view(path, f) }")
    put(r.out, 10)
    put_str(r.out, "fn each_run(mut self, f: fn(mut [f32])) { self")
    put_rec_slot(r.out, r, td)
    put_str(r.out, "_values(f) }")
    put(r.out, 10)
    put_str(r.out, "fn param_layout(self, mut out: List<u8>) { self")
    put_rec_slot(r.out, r, td)
    put_str(r.out, "_layout(mut out) }")
    put(r.out, 10)
    put_str(r.out, "fn each4(mut self, mut b: Self, mut c: Self, d: Self, f: fn(mut [f32], mut [f32], mut [f32], [f32])) { ")
    put_str(r.out, "mut u = self") ; put_rec_slot(r.out, r, td)
    put_str(r.out, "_get(); mut v = b") ; put_rec_slot(r.out, r, td)
    put_str(r.out, "_get(); mut w = c") ; put_rec_slot(r.out, r, td)
    put_str(r.out, "_get(); u.together(mut v, mut w, d") ; put_rec_slot(r.out, r, td)
    put_str(r.out, "_get(), f); b") ; put_rec_slot(r.out, r, td)
    put_str(r.out, "_set(v); c") ; put_rec_slot(r.out, r, td)
    put_str(r.out, "_set(w); self") ; put_rec_slot(r.out, r, td)
    put_str(r.out, "_set(u) }")
    put(r.out, 10)
    put(r.out, 125)
    put(r.out, 10)
    rec_origin(r, 0, r.out.n, f.ast.at.d[node], f.ast.at.d[node])
    rec_keep(r)
}

fn rec_write_virtual(mut f: Front, mut r: Recs, td: int) {
    let name = name_of_str(f.nm, "call")
    let tf = member_find(f, td, name)
    if tf <= 0 || !by_table(f, tf) || info(f, tf, I_NPAR()) != 2 || param_mut(f, tf, 0) || param_mut(f, tf, 1) {
        rec_refuse(f, r, f.de.node.d[td], "a differentiable trait needs fn call(self, x: Tensor<f32, ...>)")
        return
    }
    let result = info(f, tf, I_RESULT())
    if !is_tensor32(f, tl_at(f.ty, info(f, tf, I_PARAMS()), 1)) || (ty_head(f.ty, result) != TY_F32() && !is_tensor32(f, result)) {
        rec_refuse(f, r, f.de.node.d[tf], "call takes one tensor of f32 and returns another one or f32")
        return
    }
    rec_write_slot(f, r, td, td, tf)
    if pkg_of(f, td) != 1 { rec_write_params(f, r, td) }
    mut ck = check_new(f)
    for h in irange(1, f.de.kind.n) {
        if f.de.kind.d[h] != D_IMPL() { continue }
        let n = dec(f.ast, f.de.node.d[h], R_TRAIT())
        if n == 0 { continue }
        if f.de.state.d[h] == 0 && last_name(f, f.ast.a.d[n]) == f.de.name.d[td] { sig(f, h) }
        let tr = info(f, h, I_TRAIT())
        if tr == 0 || f.ty.a.d[tr] != td { continue }
        let d = member_find(f, h, name)
        if d <= 0 || !has_body(f, d) {
            rec_refuse(f, r, f.de.node.d[h], "each layer implements call with a body")
            return
        }
        check_body(f, ck, d)
        if f.dg.errors.n != 0 { r.bad = 1 ; return }
        rec_write_slot(f, r, h, td, d)
    }
}

// Writes copies of functions and structures until nobody asks for another one
fn record_more(mut f: Front, mut r: Recs) {
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] == D_TRAIT() && pkg_of(f, d) != 1 && rec_opted(f, d) { rec_request(r, d) }
    }
    while r.bad == 0 && (r.made < r.fns.n / 2 || r.tmade < r.tys.n || r.vmade < r.virtuals.n) {
        if r.made < r.fns.n / 2 { rec_write_fn(f, r, r.made) ; r.made += 1 }
        else if r.tmade < r.tys.n { rec_write_enter(f, r, r.tmade) ; r.tmade += 1 }
        else { rec_write_virtual(f, r, r.virtuals.d[r.vmade]) ; r.vmade += 1 }
    }
}
