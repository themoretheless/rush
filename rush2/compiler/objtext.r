// Text form of an object, for tests of the image writer without a back end. One item per line,
// numbers in decimal, bytes in hex:
//
//   text HEX, ro HEX, data HEX, zero BYTES
//   sym NAME SECTION OFFSET SIZE ALIGN        section 2 constants, 3 data, 4 zero
//   fun NAME START SIZE ATTRIBUTES
//   rel SECTION OFFSET KIND NAME ADD
//   site KIND FILE LINE COLUMN TEXT LEFT RIGHT        a word, _ = nothing
//   trap OFFSET SITE LEFT RIGHT LEAF
//   line OFFSET FILE LINE COLUMN
//   entry NAME

struct ObjText { s: Bytes, p: int, entry: int }

fn ot_blank(mut r: ObjText) {
    while r.p < r.s.n && r.s.d[r.p] == 32 { r.p += 1 }
}

fn ot_word(mut r: ObjText, mut m: Ir) -> int {
    ot_blank(r)
    let at = r.p
    while r.p < r.s.n && r.s.d[r.p] > 32 { r.p += 1 }
    if r.p - at == 1 && r.s.d[at] == 95 { return 0 }
    return name_of(m.names, r.s.d, at, r.p - at)
}

fn ot_int(mut r: ObjText) -> int {
    ot_blank(r)
    mut neg = false
    if r.p < r.s.n && r.s.d[r.p] == 45 {
        neg = true
        r.p += 1
    }
    mut v = 0
    while r.p < r.s.n && r.s.d[r.p] >= 48 && r.s.d[r.p] <= 57 {
        v = v * 10 + r.s.d[r.p] - 48
        r.p += 1
    }
    if neg { return 0 - v }
    return v
}

fn ot_hex(mut r: ObjText, mut b: Bytes) {
    ot_blank(r)
    while r.p + 1 < r.s.n && r.s.d[r.p] > 32 {
        let hi = r.s.d[r.p]
        let lo = r.s.d[r.p + 1]
        put(b, (if hi <= 57 { hi - 48 } else { hi - 87 }) * 16 + (if lo <= 57 { lo - 48 } else { lo - 87 }))
        r.p += 2
    }
}

// Fills the object and the parts of the module the image writer looks at. The entry, -1 = none
fn read_obj(mut m: Ir, mut o: Obj, text: Bytes) -> int {
    mut r = ObjText { s: bytes_new(text.n), p: 0, entry: 0 - 1 }
    put_slice(r.s, text.d, 0, text.n)
    // A packed position has only 13 bits for the interned file name.
    // Reserve those names before thousands of function and relocation names.
    while r.p < r.s.n {
        ot_blank(r)
        if r.p < r.s.n && r.s.d[r.p] == 108 {
            let tag = ot_word(r, m)
            if name_is(m.names, tag, "line") {
                ot_int(r)
                ot_word(r, m)
            }
        }
        while r.p < r.s.n && r.s.d[r.p] != 10 { r.p += 1 }
        r.p += 1
    }
    r.p = 0
    while r.p < r.s.n && m.bad == 0 {
        ot_line(r, m, o)
        while r.p < r.s.n && r.s.d[r.p] != 10 { r.p += 1 }
        r.p += 1
    }
    return r.entry
}

fn ot_line(mut r: ObjText, mut m: Ir, mut o: Obj) {
    let w = ot_word(r, m)
    if name_is(m.names, w, "text") {
        ot_hex(r, o.text)
    } else if name_is(m.names, w, "ro") {
        ot_hex(r, o.ro)
    } else if name_is(m.names, w, "data") {
        ot_hex(r, o.data)
    } else if name_is(m.names, w, "zero") {
        o.zero = ot_int(r)
    } else if name_is(m.names, w, "sym") {
        let name = ot_word(r, m)
        let sect = ot_int(r)
        let off = ot_int(r)
        let size = ot_int(r)
        dat_add(m, name, ot_int(r), 0, size, sect - 2)
        obj_sym(o, name, sect, off, size)
    } else if name_is(m.names, w, "fun") {
        let name = ot_word(r, m)
        let start = ot_int(r)
        let size = ot_int(r)
        fun_new(m, name, 0, 0, 0, 0, ot_int(r))
        obj_sym(o, name, S_TEXT(), start, size)
        ints_push(o.funs.name, name)
        ints_push(o.funs.start, start)
        ints_push(o.funs.size, size)
    } else if name_is(m.names, w, "rel") {
        let sect = ot_int(r)
        let at = ot_int(r)
        let kind = ot_int(r)
        let name = ot_word(r, m)
        obj_rel(o, sect, at, kind, name, ot_int(r))
    } else if name_is(m.names, w, "site") {
        let kind = ot_int(r)
        let file = ot_word(r, m)
        let line = ot_int(r)
        let col = ot_int(r)
        let s = site_new(m, kind, file, line, col, ot_word(r, m))
        m.sites.left.d[s] = ot_word(r, m)
        m.sites.right.d[s] = ot_word(r, m)
    } else if name_is(m.names, w, "trap") {
        let at = ot_int(r)
        let site = ot_int(r)
        let left = ot_int(r)
        let right = ot_int(r)
        obj_trap(o, at, site, left, right, ot_int(r))
    } else if name_is(m.names, w, "line") {
        let at = ot_int(r)
        let file = ot_word(r, m)
        let line = ot_int(r)
        obj_line(o, at, pos_make(file, line, ot_int(r)))
    } else if name_is(m.names, w, "entry") {
        r.entry = ot_word(r, m)
    } else if w != 0 {
        m.bad = 1
        put_str(m.msg, "unknown item of an object: ")
        put_name(m.msg, m.names, w)
    }
}
