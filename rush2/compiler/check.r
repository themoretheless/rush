// Types of bodies: what every node means, which function a name calls, what is converted into what.
//
// One walk over the tree of a body. check_expr is told which type the surrounding code would like (0 = any) and
// returns the type of the value the node makes; check_to also converts the value to a type that is required, or
// explains why that is impossible. Unknown types are variables of types.r. Number constants and empty containers
// wait for their uses; a conversion that depends on such a type waits in `wait` until the body has been read.
// docs/checked.md describes what stands in the tree afterwards.
//
// Files: check.r (state, scopes, flow, names, dispatch), check_conv.r (conversions), check_num.r (operators),
// check_call.r (calls, methods, closures), check_place.r (places, indices), check_stmt.r, check_pat.r, check_tensor.r,
// check_msg.r (texts of the messages).

// Which variables have a value, and whether the present place can be reached.
// una: triples (local, state, node of the first assignment) of the variables declared without a value;
// state bits: 1 = may have no value, 2 = may have one. snap: saved states of open branches
struct Reach { una: Ints, snap: Ints, dead: int }

// Uses of variables, by number of the local minus the first one of the body: time of the last read and of the one
// before it, of the last change, node of that change, place or 0 whose copy the variable is, the closure that listed it
// last, the value of its `let`. Behind them lists of the whole body
struct Adds { quiet: Ints,                  // closures whose effects are mistakes: the values of a lazy text
              added: Ints, filled: Ints, adding: int, // m[k] += v: variable, place, type; for each variable 1 = something else changes it
              refs: Ints, moves: Ints, watch: int, // check_alive.r
              bodies: Ints,                 // HTTP bodies passed as text: diagnostic, function, parameter
              recv: int }                   // receiver of the method whose arguments are read
struct Uses { read: Ints, before: Ints, change: Ints, chnode: Ints, copyof: Ints, capof: Ints, value: Ints, log: Ints, seq: int,
              caps: Ints,                   // outer variables that the open closures use
              insts: Ints,                  // nodes with type arguments
              got: Ints,                    // answers of method_find and assoc_find
              wall: int,                    // variables below this number belong to the code around a task
              meta: int,                    // open loops over the fields of a type
              todo: Ints,                   // functions that are used and whose bodies nobody has read yet
              edges: Ints,                  // what bodies name: EDGE_SIZE() numbers each, check_effect.r
              drops: Ints,                  // calls whose result nobody uses, DROP_SIZE() numbers each
              holds: Ints,                  // calls of `with` and `with_both`, in the same form
              hid: Ints,                    // calls nobody writes: function, type arguments, position
              cell: int,                    // body of a cell: the value of its last expression is shown
              defs0: int,                   // unknowns with a default that belong to bodies around this one
              needless: int,                // receiver of a method or source of a loop: an iter() there says nothing new
              grow: int,                    // literal that begins a variable with `mut`: its rows are lists that grow
              claim: int,                   // condition of `assert`: 1, `assert … by exhaust`: 2
              num: Ints, asint: Ints,       // for each variable: the number it is a name of; 1 = used as an integer
              starts: Ints,                 // repairs `mut s = 0.0` and their variables
              brk: Ints,                    // values of `break`: record of the loop, node, type
              mp: Adds,
              callee: int,                  // function whose arguments are given
              block: int,                   // innermost block that is being read
              early: int }                  // argument that has been read before its call

struct Check {
    d: int,                             // declaration whose body is checked, 0 = statements of a file
    module: int, selfty: int,           // its module, the type of Self
    ret: int, retn: int,                // type of results (0 = not known yet), node that says so
    own: int, clo: int,                 // owner of new variables, closure that is being checked or 0
    depth: int, nest: int,              // blocks around the present place, calls of check_expr on the stack
    wk: int, wa: int,                   // why the next expression must have the wanted type: WHY_* and its data; 0 = it need not
    lo0: int, var0: int,                // first local and first type variable of the body
    patlo: int, orm: int, patmu: int,   // patterns: first local of the pattern, inside a second alternative, names are places
    loopnow: int, unused: int,          // record of the innermost loop in `loops`, expression whose value nobody uses
    contract: int,                      // inside a clause of a contract: CT_*
    vis: Ints, jn: Ints,                // name to visible local; journal of (name, hidden local)
    late: Ints, wait: Ints, consts: Ints, // unfinished nodes, waiting conversions, constants to compare with their type
    loops: Ints, pend: Ints,            // open loops LP_*, closures whose body waits for the types of its parameters
    fl: Reach, us: Uses, pm: Pats,
    work: Ints, out: Ints, nm: Ints
}

// Its tables are its own: nothing in it leads to f, which goes on beside it
fn check_empty() -> Check {
    return Check {
        d: 0, module: 0, selfty: 0, ret: 0, retn: 0, own: 0, clo: 0, depth: 0, nest: 0, wk: 0, wa: 0, lo0: 0, var0: 0,
        patlo: 0, orm: 0, patmu: 0, loopnow: 0, unused: 0, contract: 0,
        vis: ints_new(4096), jn: ints_new(256), late: ints_new(1024), wait: ints_new(64), consts: ints_new(256),
        loops: ints_new(64), pend: ints_new(16),
        fl: Reach { una: ints_new(16), snap: ints_new(64), dead: 0 },
        us: Uses { read: ints_new(64), before: ints_new(64), change: ints_new(64), chnode: ints_new(64), copyof: ints_new(64), capof: ints_new(64), value: ints_new(64),
                   log: ints_new(64), seq: 0, caps: ints_new(64), insts: ints_new(256), got: ints_new(16), wall: 0, meta: 0, todo: ints_new(256), edges: ints_new(1024), drops: ints_new(64), holds: ints_new(16), hid: ints_new(64), cell: 0, defs0: 0, needless: 0, grow: 0, claim: 0,
                   num: ints_new(64), asint: ints_new(64), starts: ints_new(16), brk: ints_new(16), mp: Adds { quiet: ints_new(16), added: ints_new(16), filled: ints_new(64), adding: 0, refs: ints_new(16), moves: ints_new(16), watch: 0, bodies: ints_new(4), recv: 0 }, callee: 0, block: 0, early: 0 },
        pm: pats_new(), work: ints_new(256), out: ints_new(64), nm: ints_new(128) }
}

fn check_new(mut f: Front) -> Check {
    mut c = check_empty()
    check_begin(f, c)
    return c
}

fn check_begin(mut f: Front, mut c: Check) {
    ck_names(f, c)
    // Local 0 means none
    if f.lo.name.n == 0 { local_new(f, c, 0, 0, 0, 0, 0) }
}

// Clauses of contracts
fn CT_NONE() -> int { return 0 }
fn CT_PRE() -> int { return 1 }       // requires, invariants and measures of loops
fn CT_POST() -> int { return 2 }      // ensures: `result` and `old`
fn CT_STRUCT() -> int { return 3 }    // invariant of a structure: its fields are known by their names

// Names with a meaning for the checker, in the order of the text below; more of them have numbers NM_*
fn CN_NEW() -> int { return 0 }
fn CN_FROM() -> int { return 1 }
fn CN_ITER() -> int { return 2 }
fn CN_ITER_MUT() -> int { return 3 }
fn CN_INDEX() -> int { return 4 }
fn CN_INDEX_MUT() -> int { return 5 }
fn CN_INDEX_SET() -> int { return 6 }
fn CN_NTH() -> int { return 7 }
fn CN_NAME() -> int { return 8 }
fn CN_SHAPE() -> int { return 9 }
fn CN_COUNT() -> int { return 10 }
fn CN_FIELDS() -> int { return 11 }
fn CN_VARIANTS() -> int { return 12 }
fn CN_TYPE() -> int { return 13 }
fn CN_DOC() -> int { return 14 }
fn CN_HAS_DEFAULT() -> int { return 15 }
fn CN_AT() -> int { return 16 }
fn CN_DEFAULT() -> int { return 17 }
fn CN_IS() -> int { return 18 }
fn CN_PARTIAL() -> int { return 19 }
fn CN_FOR_EACH() -> int { return 20 }
fn CN_ENTRY() -> int { return 21 }
fn CN_IS_STRUCT() -> int { return 22 }
fn CN_IS_ENUM() -> int { return 23 }
fn CN_IS_NUMBER() -> int { return 24 }
fn CN_LAST() -> int { return 25 }
fn CN_EACH() -> int { return 26 }
fn CN_NEXT() -> int { return 27 }
fn CN_WITH() -> int { return 28 }
fn CN_WITH_BOTH() -> int { return 29 }
fn CN_SHOW() -> int { return 30 }
fn CN_ATTR() -> int { return 31 }
fn CN_SET() -> int { return 32 }         // of a Partial, with CN_HAS, CN_PART
fn CN_HAS() -> int { return 33 }
fn CN_PART() -> int { return 34 }
fn CN_BROKEN() -> int { return 45 }
fn CN_BUILD() -> int { return 35 }
fn CN_FIELDS_OF() -> int { return 36 }
fn CN_VARIANTS_OF() -> int { return 37 }
fn CN_PICKED() -> int { return 38 }       // Option.picked: the element that `chain[i]` names

fn CN_VALUE_OF() -> int { return 39 }
fn CN_VALUE_BYTES() -> int { return 40 }
fn CN_VALUE_SHOWN() -> int { return 41 }
fn CN_VALUE_JSON() -> int { return 42 }
fn CN_TOVALUE() -> int { return 43 }

fn CN_FROM_INT() -> int { return 44 }

fn ck_names(mut f: Front, mut c: Check) {
    c.nm.n = 0
    words_of(f.nm, "new from iter iter_mut index index_mut index_set nth name shape count fields variants Type doc has_default at default is partial for_each entry is_struct is_enum is_number last each next with with_both show attr set has part build fields_of variants_of picked value_of value_bytes value_shown value_json ToValue from_int broken", c.nm)
}

// ---- scopes ------------------------------------------------------------------------------
fn scope_in(mut c: Check) -> int {
    c.depth += 1
    return c.jn.n
}

fn scope_out(mut f: Front, mut c: Check, mark: int) {
    while c.jn.n > mark {
        c.jn.n -= 2
        let name = c.jn.d[c.jn.n]
        let v = c.vis.d[name]
        c.vis.d[name] = c.jn.d[c.jn.n + 1]
        local_ends(f, c, v)
    }
    c.depth -= 1
}

// A new variable that is not visible yet
fn local_new(mut f: Front, mut c: Check, name: int, n: int, ty: int, mu: int, kind: int) -> int {
    let v = ints_push(f.lo.name, name)
    ints_push(f.lo.node, n)
    ints_push(f.lo.ty, ty)
    ints_push(f.lo.mu, mu)
    ints_push(f.lo.own, c.own)
    ints_push(f.lo.kind, kind)
    ints_push(f.lo.depth, c.depth)
    ints_push(c.us.read, 0)
    ints_push(c.us.before, 0)
    ints_push(c.us.change, 0)
    ints_push(c.us.chnode, 0)
    ints_push(c.us.copyof, 0)
    ints_push(c.us.capof, 0)
    ints_push(c.us.value, 0)
    ints_push(c.us.num, 0)
    ints_push(c.us.asint, 0)
    ints_push(c.us.mp.filled, 0)
    return v
}

fn local_show(mut f: Front, mut c: Check, v: int) {
    let name = f.lo.name.d[v]
    if name >= c.vis.n { ck_room(f, c) }
    ints_push(c.jn, name)
    ints_push(c.jn, c.vis.d[name])
    c.vis.d[name] = v
}

// The table of visible names covers every name that exists
fn ck_room(f: Front, mut c: Check) {
    let need = f.nm.start.n + 64
    ints_room(c.vis, need)
    while c.vis.n < need { ints_push(c.vis, 0) }
}

// ---- flow --------------------------------------------------------------------------------
// flow_open ... flow_alt after every alternative ... flow_close. Record in snap: number of variables, dead and the states
// at the beginning, then dead and states of the alternatives joined so far
fn reach_open(mut c: Check) -> int {
    let at = ints_push(c.fl.snap, c.fl.una.n)
    ints_push(c.fl.snap, c.fl.dead)
    mut i = 0
    while i < c.fl.una.n { ints_push(c.fl.snap, c.fl.una.d[i + 1]) ; i += 3 }
    ints_push(c.fl.snap, 1)
    i = 0
    while i < c.fl.una.n { ints_push(c.fl.snap, 0) ; i += 3 }
    return at
}

// The present state is one more way to the common end
fn reach_join(mut c: Check, at: int) {
    if c.fl.dead != 0 { return }
    let n = c.fl.snap.d[at] / 3
    let to = at + 2 + n
    c.fl.snap.d[to] = 0
    for i in irange(0, n) { c.fl.snap.d[to + 1 + i] = bor(c.fl.snap.d[to + 1 + i], c.fl.una.d[i * 3 + 1]) }
}

// Back to the state at the beginning
fn reach_back(mut c: Check, at: int) {
    let n = c.fl.snap.d[at] / 3
    c.fl.dead = c.fl.snap.d[at + 1]
    for i in irange(0, n) { c.fl.una.d[i * 3 + 1] = c.fl.snap.d[at + 2 + i] }
}

fn reach_alt(mut c: Check, at: int) {
    reach_join(c, at)
    reach_back(c, at)
}

fn reach_close(mut c: Check, at: int) {
    let n = c.fl.snap.d[at] / 3
    c.fl.dead = c.fl.snap.d[at + 2 + n]
    if c.fl.dead == 0 {
        for i in irange(0, n) { c.fl.una.d[i * 3 + 1] = c.fl.snap.d[at + 3 + n + i] }
    }
    c.fl.snap.n = at
}

fn una_find(c: Check, v: int) -> int {
    mut i = c.fl.una.n - 3
    while i >= 0 {
        if c.fl.una.d[i] == v { return i }
        i -= 3
    }
    return 0 - 1
}

// ---- uses --------------------------------------------------------------------------------
fn var_read(mut c: Check, v: int) {
    c.us.seq += 1
    c.us.before.d[v - c.lo0] = c.us.read.d[v - c.lo0]
    c.us.read.d[v - c.lo0] = c.us.seq
}

// The last read was only the way to a place that changes
fn var_unread(mut c: Check, v: int) { c.us.read.d[v - c.lo0] = c.us.before.d[v - c.lo0] }

fn var_change(mut f: Front, mut c: Check, v: int, n: int) {
    c.us.seq += 1
    c.us.change.d[v - c.lo0] = c.us.seq
    c.us.chnode.d[v - c.lo0] = n
    if c.us.mp.adding == 0 { c.us.mp.filled.d[v - c.lo0] = 1 }
    if c.loopnow != 0 || c.clo != 0 { ints_push(c.us.log, v) }
    if c.us.mp.watch != 0 { alive_change(c, v, n, 0) }
    if c.clo > v { ints_push(c.us.mp.moves, c.clo) ; ints_push(c.us.mp.moves, v) }
    if c.clo > v { closure_notes(f, c, c.clo, v, n) }
}

// Closure q changes the outer variable v in node n: remembered at the number of the closure
fn closure_notes(mut f: Front, mut c: Check, q: int, v: int, n: int) {
    if v >= q || c.us.chnode.d[q - c.lo0] != 0 { return }
    c.us.chnode.d[q - c.lo0] = n
    c.us.copyof.d[q - c.lo0] = v
    f.lo.mu.d[q] = 1
}

// At the end of a loop or closure: what the body reads before it changes it is read again in the next round or call
fn uses_round(mut c: Check, logfrom: int, seqfrom: int, outer: bool) {
    for i in irange(logfrom, c.us.log.n) {
        let x = c.us.log.d[i] - c.lo0
        if c.us.read.d[x] > seqfrom {
            c.us.seq += 1
            c.us.read.d[x] = c.us.seq
        }
    }
    if !outer { c.us.log.n = logfrom }
}

// A variable leaves its scope: was it any use?
fn local_ends(mut f: Front, mut c: Check, v: int) {
    let x = v - c.lo0
    if f.lo.kind.d[v] == LK_WAITS() { closure_never(f, c, v) ; return }
    if f.lo.kind.d[v] != LK_VAR() || f.lo.ty.d[v] == 0 { return }
    if c.us.read.d[x] >= c.us.change.d[x] && c.us.read.d[x] > 0 { return }
    let name = f.lo.name.d[v]
    if f.nm.text.d[f.nm.start.d[name]] == 95 { return }
    msg_unread(f, c, v, x)
}

// ---- results -------------------------------------------------------------------------------
fn typed(mut f: Front, mut c: Check, n: int, ty: int) -> int {
    f.ast.ty.d[n] = ty
    if (f.ty.flags.d[ty] & TF_VAR()) != 0 { ints_push(c.late, n) }
    return ty
}

fn refer(mut f: Front, mut c: Check, n: int, ref: int, ty: int) -> int {
    f.ast.rf.d[n] = ref
    return typed(f, c, n, ty)
}

// An unknown type that belongs to node n
fn fresh(mut f: Front, class: int, n: int) -> int { return ty_var(f.ty, class, f.ast.at.d[n]) }

// The type the parent of n sees
// Shared by recording and lowering. The standalone prover includes only the front end.
fn is_tensor(f: Front, ty: int) -> bool {
    return f.ty.kind.d[ty] == K_NOM() && f.ty.a.d[ty] == f.lang.d[LANG_TENSOR()] && f.lang.d[LANG_TENSOR()] != 0
}

fn seen_type(f: Front, n: int) -> int {
    let v = f.ast.cv.d[n]
    if v == 0 { return f.ast.ty.d[n] }
    return v >> 32
}

fn kind_of(f: Front, ty: int) -> int { return f.ty.kind.d[ty_head(f.ty, ty)] }

// The type arguments of a type of kind K_NOM whose declaration is a certain one
fn is_nom(f: Front, ty: int, decl: int) -> bool { return decl != 0 && f.ty.kind.d[ty] == K_NOM() && f.ty.a.d[ty] == decl }
fn is_opt(f: Front, ty: int) -> bool { return is_nom(f, ty, f.lang.d[LANG_OPTION()]) }
fn is_res(f: Front, ty: int) -> bool { return is_nom(f, ty, f.lang.d[LANG_RESULT()]) }
fn is_list(f: Front, ty: int) -> bool { return is_nom(f, ty, f.lang.d[LANG_LIST()]) }
fn is_string(f: Front, ty: int) -> bool { return is_nom(f, ty, f.lang.d[LANG_STRING()]) }
fn is_text(f: Front, ty: int) -> bool { return ty == TY_STR() || is_string(f, ty) }
fn nom_arg(f: Front, ty: int, i: int) -> int { return ty_head(f.ty, tl_at(f.ty, f.ty.b.d[ty], i)) }


fn nom1(mut f: Front, lang: int, arg: int) -> int { return ty_make(f.ty, K_NOM(), f.lang.d[lang], tl_one(f.ty, arg)) }
fn nom2(mut f: Front, lang: int, a: int, b: int) -> int { return ty_make(f.ty, K_NOM(), f.lang.d[lang], tl_two(f.ty, a, b)) }

// The class of an unknown type, -1 = the type is known
fn var_class(f: Front, ty: int) -> int {
    if f.ty.kind.d[ty] != K_VAR() { return 0 - 1 }
    return f.ty.vclass.d[f.ty.a.d[ty]]
}

// ---- expressions ----------------------------------------------------------------------------
// The value of n where a certain type is only a hint
fn check_hint(mut f: Front, mut c: Check, n: int, want: int) -> int {
    c.wk = 0
    return check_expr(f, c, n, want)
}

// The value of n where `want` is required, for the reason (wk, wa). Returns the type the value has afterwards
// `-> mut T { self.items[i] }`: the place itself is the result, `mut` in front of it is understood
fn place_result(mut f: Front, n: int) {
    let k = f.ast.k.d[n]
    if (k != N_NAME() && k != N_FIELD() && k != N_INDEX() && k != N_TUPAT()) || !place_like(f, n) { return }
    let x = node4(f.ast, k, f.ast.at.d[n], f.ast.to.d[n], f.ast.a.d[n], f.ast.b.d[n], f.ast.c.d[n], f.ast.d.d[n])
    f.ast.rf.d[x] = f.ast.rf.d[n]
    f.ast.k.d[n] = N_MUT()
    f.ast.a.d[n] = x
    f.ast.b.d[n] = 0
    f.ast.c.d[n] = 0
    f.ast.d.d[n] = 0
}

fn check_to(mut f: Front, mut c: Check, n: int, want: int, wk: int, wa: int) -> int {
    c.wk = wk
    c.wa = wa
    if n == c.us.early {
        c.us.early = 0
        return convert(f, c, n, f.ast.ty.d[n], want, wk, wa)
    }
    if (wk == WHY_RESULT() || wk == WHY_CLOSURE()) && want > TY_F64() { if kind_of(f, want) == K_MUT() { place_result(f, n) } }
    if want == TY_F32() || want == TY_F64() { if wk == WHY_PARAM() || wk == WHY_FIELD() { angle_test(f, n, wa) } }
    let have = check_expr(f, c, n, want)
    if wk == WHY_INDEX() || wk == WHY_COUNT() || (wk == WHY_PARAM() && want >= TY_I8() && want <= TY_U64()) { int_use(f, c, n) }
    return convert(f, c, n, have, want, wk, wa)
}

fn check_expr(mut f: Front, mut c: Check, n: int, want: int) -> int {
    let k = f.ast.k.d[n]
    if k == N_NAME() { return ck_name(f, c, n, want) }
    if k == N_INT() { return ck_int(f, c, n, want) }
    if k == N_STR() {
        if want > TY_F64() { let made = ck_template(f, c, n, want) ; if made != 0 { return made } }
        f.ast.ty.d[n] = TY_STR()
        if f.ast.b.d[n] > 2 { note_braces(f, c, n) }
        return TY_STR()
    }
    if k == N_FLOAT() { return ck_float(f, c, n, want) }
    if k == N_BOOL() { f.ast.ty.d[n] = TY_BOOL() ; return TY_BOOL() }
    c.nest += 1
    if c.nest > 910 {
        c.nest -= 1
        return too_deep(f, c, n)
    }
    let t = check_expr2(f, c, n, want, k)
    c.nest -= 1
    return t
}

fn too_deep(mut f: Front, mut c: Check, n: int) -> int {
    let d = err(f, 340, f.ast.at.d[n], f.ast.to.d[n])
    say(f, "this expression is nested too deeply")
    why(f, d, f.ast.at.d[n])
    say(f, "put a part of it into a variable or a function")
    return typed(f, c, n, TY_ERR())
}

fn check_expr2(mut f: Front, mut c: Check, n: int, want: int, k: int) -> int {
    if k == N_BIN() { return ck_bin(f, c, n, want) }
    if k == N_CALL() { return ck_call(f, c, n, want) }
    if k == N_FIELD() { return ck_field(f, c, n, want) }
    if k == N_INDEX() { return ck_index(f, c, n, want) }
    if k == N_IF() || k == N_CONST_IF() { return ck_if(f, c, n, want) }
    if k == N_BLOCK() {
        if want != 0 && f.ast.b.d[n] == 0 { if map_kind(f, want_inner(f, want)) != 0 { empty_map(f, n) ; if f.ast.k.d[n] == N_MAP() { return ck_map(f, c, n, want) } } }
        return ck_block(f, c, n, want)
    }
    if k == N_UN() { return ck_un(f, c, n, want) }
    if k == N_MATCH() { return ck_match(f, c, n, want) }
    if k == N_CLOSURE() { return ck_closure(f, c, n, want) }
    if k == N_FSTR() {
        if want > TY_F64() { let made = ck_template(f, c, n, want) ; if made != 0 { return made } }
        return ck_ftext(f, c, n)
    }
    if k == N_TRY() { return ck_try(f, c, n, want) }
    if k == N_TUPLE() { return ck_tuple(f, c, n, want) }
    if k == N_ARRAY() { return ck_array(f, c, n, want) }
    if k == N_MAP() { return ck_map(f, c, n, want) }
    if k == N_CHAR() { return ck_char(f, c, n, want) }
    if k == N_NONE() { return ck_none(f, c, n, want) }
    if k == N_UNIT() { return typed(f, c, n, TY_UNIT()) }
    if k == N_TUPAT() { return ck_tupat(f, c, n) }
    if k == N_INST() { return ck_inst(f, c, n, want) }
    if k == N_CHAIN() { return ck_chain(f, c, n) }
    if k == N_MUT() { return ck_mut(f, c, n, want) }
    if k == N_RANGE() { return ck_range(f, c, n) }
    if k == N_REPEAT() { return ck_repeat(f, c, n, want) }
    if k == N_LOOP() { return ck_loop(f, c, n, want) }
    if k == N_IS() { return ck_is(f, c, n) }
    return check_expr3(f, c, n, want, k)
}

fn check_expr3(mut f: Front, mut c: Check, n: int, want: int, k: int) -> int {
    if k == N_BYTES() { return typed(f, c, n, ty_run(f.ty, TY_U8())) }
    if k == N_REGION() { return ck_inner_block(f, c, n, want) }
    if k == N_SCOPE() { return ck_scope(f, c, n, want) }
    if k == N_ATTEMPT() { return ck_attempt(f, c, n, want) }
    if k == N_SPAWN() { return ck_spawn(f, c, n) }
    if k == N_HOLE() { return ck_hole(f, c, n, want) }
    if k == N_REDUCE() { return ck_reduce(f, c, n, want) }
    if k == N_OLD() { return ck_old(f, c, n, want) }
    if k == N_QUANT() { return ck_quant(f, c, n) }
    if k == N_FROMEND() { return ck_fromend(f, c, n) }
    if k == N_LETCOND() { return ck_letcond_alone(f, c, n) }
    if k >= N_LET() && k <= N_TLET() { return check_stmt(f, c, n) }
    return typed(f, c, n, TY_ERR())
}
