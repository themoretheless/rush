// Texts that pass the check and are seldom meant: notes N6 (spec 8.1), angles that look like degrees, and `m[k] += v` in a map that is still empty.

// A literal that cannot be a vertical field of view in radians, but is in (0, 180) degrees.
// Check the declaration itself so a user-defined field called fov keeps the ordinary diagnostic.
fn camera_degrees(mut f: Front, n: int, wa: int) -> bool {
    if f.ast.k.d[wa] != D_FIELD() || !name_is(f.nm, f.ast.a.d[wa], "fov") { return false }
    if f.ast.k.d[n] == N_INT() {
        if f.ast.a.d[n] >= 180 { return false }
    } else {
        // The bits of 180.0 as an f64
        if f.ast.k.d[n] != N_FLOAT() || f.ast.a.d[n] >= 0x4066800000000000 { return false }
    }
    let scene = tab_get(f.ix.tab, KT_CHILD(1), name_of_str(f.nm, "scene"))
    if scene == 0 || f.ix.nmod.d[scene] < 0 { return false }
    let camera = tab_get(f.ix.tab, KT_MODULE(f.ix.nmod.d[scene]), name_of_str(f.nm, "Camera"))
    if camera <= 0 || f.de.kind.d[camera] != D_STRUCT() { return false }
    let field = field_find(f, camera, f.ast.a.d[wa])
    return field >= 0 && f.de.pool.d[field_rec(f, camera, field) + FI_NODE()] == wa
}

// 45 for a part or parameter that is an angle: its default is radians(…), or its name says it. More than a full turn is meant in degrees
fn angle_test(mut f: Front, n: int, wa: int) {
    let k = f.ast.k.d[n]
    mut x = n
    if k == N_UN() && f.ast.a.d[n] == OP_NEG() { x = f.ast.b.d[n] }
    if f.ast.k.d[x] != N_INT() && f.ast.k.d[x] != N_FLOAT() { return }
    if wa == 0 || (f.ast.k.d[wa] != D_PARAM() && f.ast.k.d[wa] != D_FIELD()) { return }
    // TAU is 6.283…: positive floats compare like their bits
    mut large = false
    if f.ast.k.d[x] == N_INT() { large = f.ast.a.d[x] > 6 } else { large = f.ast.a.d[x] > 4618760256179416344 && f.ast.a.d[x] < 9218868437227405312 }
    if !large { return }
    let name = f.ast.a.d[wa]
    mut angle = name_is(f.nm, name, "angle") || name_is(f.nm, name, "yaw") || name_is(f.nm, name, "pitch") || name_is(f.nm, name, "roll")
    let y = f.ast.c.d[wa]
    if !angle && y != 0 {
        if f.ast.k.d[y] == N_CALL() { let g = f.ast.a.d[y] ; if f.ast.k.d[g] == N_NAME() { angle = name_is(f.nm, f.ast.a.d[g], "radians") } }
    }
    if !angle { return }
    let d = err_at(f, 346, n)
    tell_name(f, name)
    say(f, " is an angle in radians; ")
    say_node(f, n)
    say(f, " is more than a full turn, so it is meant in degrees")
    why(f, d, f.ast.at.d[wa])
    say(f, "the angle is declared here")
    let camera = camera_degrees(f, n, wa)
    fix_node(f, d, n, b2i(camera))
    if camera { say(f, "std.geom.") }
    say(f, "radians(")
    say_node(f, n)
    say(f, ")")
}

// ---- texts --------------------------------------------------------------------------------------------------------------------
// "hello {name}" without f, when a variable has this name
fn note_braces(mut f: Front, mut c: Check, n: int) {
    let s = f.ast.a.d[n]
    let end = s + f.ast.b.d[n]
    mut i = s
    while i < end {
        if f.src.lits.d[i] == 123 {
            mut j = i + 1
            while j < end && is_word_char(f.src.lits.d[j]) { j += 1 }
            if j > i + 1 && j < end && f.src.lits.d[j] == 125 && (f.src.lits.d[i + 1] < 48 || f.src.lits.d[i + 1] > 57) {
                let v = c.vis.d[name_of(f.nm, f.src.lits.d, i + 1, j - i - 1)]
                if v != 0 && f.src.text.d[f.ast.at.d[n]] == 34 {
                    let d = err_at(f, 1601, n)
                    say(f, "without `f` in front the text has the letters `{")
                    say_name(f, f.lo.name.d[v])
                    say(f, "}`, not the value")
                    fix(f, d, f.ast.at.d[n], f.ast.at.d[n], 0)
                    say(f, "f")
                    return
                }
            }
            i = j
        }
        i += 1
    }
}

// {r.body}: bytes in an f-string print as numbers
fn note_bytes(mut f: Front, mut c: Check, x: int, h: int) {
    let d = err_at(f, 1602, x)
    say(f, "this prints the numbers of the bytes")
    if f.ast.k.d[x] == N_FIELD() && name_is(f.nm, f.ast.b.d[x], "body") {
        fix_node(f, d, x, 0)
        say_operand(f, f.ast.a.d[x])
        say(f, ".text()")
        if passes(f, c, nom2(f, LANG_RESULT(), TY_STR(), ty_make(f.ty, K_NOM(), f.lang.d[LANG_ERROR()], 0))) == 1 { say(f, "?") } else { say(f, ".unwrap()") }
        return
    }
    fix_node(f, d, x, 0)
    say(f, "str.from_utf8(")
    say_node(f, x)
    say(f, ")")
    if passes(f, c, nom2(f, LANG_RESULT(), TY_STR(), ty_make(f.ty, K_NOM(), f.lang.d[LANG_ERROR()], 0))) == 1 { say(f, "?") } else { say(f, ".unwrap()") }
    fix_node(f, d, x, 0)
    say_operand(f, x)
    say(f, ".to_hex()")
}

// ---- m[k] += v in a map that is empty ---------------------------------------------------------------------------------------------
// The change `m[k] += v` at place p, value type t. Kept until the body has been read: when nothing else puts entries into m, it can only fail
fn map_added(mut f: Front, mut c: Check, n: int, p: int, t: int) {
    if f.ast.k.d[p] != N_INDEX() { return }
    let m = f.ast.a.d[p]
    if f.ast.k.d[m] != N_NAME() || rk(f.ast.rf.d[m]) != RK_LOCAL() { return }
    let v = rnum(f.ast.rf.d[m])
    if v < c.lo0 || map_kind(f, ty_head(f.ty, f.lo.ty.d[v])) != 1 || !made_alone(f, c, v) { return }
    let x = f.ast.c.d[made_by(c, v)]
    mut empty = f.ast.k.d[x] == N_MAP() && list_len(f.ast, f.ast.a.d[x]) == 0
    if f.ast.k.d[x] == N_CALL() && list_len(f.ast, f.ast.b.d[x]) == 0 && map_kind(f, ty_head(f.ty, f.ast.ty.d[x])) == 1 { empty = true }
    if !empty { return }
    ints_push(c.us.mp.added, v)
    ints_push(c.us.mp.added, p)
    ints_push(c.us.mp.added, t)
}

fn maps_empty(mut f: Front, mut c: Check) {
    mut i = 0
    while i < c.us.mp.added.n {
        let v = c.us.mp.added.d[i]
        let p = c.us.mp.added.d[i + 1]
        let t = ty_head(f.ty, c.us.mp.added.d[i + 2])
        i += 3
        if c.us.mp.filled.d[v - c.lo0] == 0 {
            let d = err_at(f, 414, p)
            tell_name(f, f.lo.name.d[v])
            say(f, " begins empty, and nothing else puts an entry into it: ")
            tell_node(f, p)
            say(f, " has no value yet")
            fix_node(f, d, p, 1)
            say_node(f, f.ast.a.d[p])
            say(f, ".entry(")
            say_node(f, list_at(f.ast, f.ast.b.d[p], 0))
            say(f, ", ")
            say_default(f, t)
            say(f, ")")
        }
    }
    c.us.mp.added.n = 0
}
