// embed("file"), embed_text("file"): files of a package as values (spec 7.1).
//
// The name is checked here; who opens the file is the program around the compiler, because the rules for that belong to the machine it runs on:
//   embed_open(mut f, p, name, mut to) -> int       reads the file `name` below the folder of package p into `to`; an answer EO_*
// It opens no link on the way and tells a dependency's file only when the hash in rush.lock covers it.

fn EO_GOOD() -> int { return 0 }
fn EO_MISSING() -> int { return 1 }
fn EO_LINK() -> int { return 2 }        // a link, or a folder on the way is one
fn EO_LARGE() -> int { return 3 }
fn EO_LOCK() -> int { return 4 }        // no file of this dependency that the hash covers
fn EO_FAILED() -> int { return 5 }      // no file, no right to read it, a failure of the machine
fn EMBED_MOST() -> int { return 67108864 }

// What is wrong with the name of a file: "" = nothing
fn embed_name(b: Bytes) -> str {
    if b.n == 0 { return "the name is empty" }
    if b.n > 1000 { return "the name is too long" }
    if b.d[0] == 47 { return "it begins at the root of the disk; names begin at the folder of the package" }
    mut from = 0
    for i in irange(0, b.n + 1) {
        let c = if i < b.n { b.d[i] } else { 47 }
        if c == 0 || c == 92 { return "a name has no zero and no backslash; folders are separated by /" }
        if c == 47 {
            if i == from { return "a part of the name is empty" }
            if b.d[from] == 46 { return "no part of the name begins with a dot: neither the folder above nor hidden files can be embedded" }
            from = i + 1
        }
    }
    return ""
}

// A call of one of the two; text = embed_text
fn kv_embed(mut f: Front, mut g: Low, n: int, text: bool) -> int {
    let ty = ty_of(f, g, n)
    let list = f.ast.b.d[n]
    let x = f.ast.a.d[list_at(f.ast, list, 0)]
    if kv_free(f, g, x) != 0 {
        let e = low_err(f, g, 525, x)
        say(f, "the name of an embedded file has to be known while compiling")
        why(f, e, f.ast.at.d[x])
        say(f, "write the text here; a file whose name comes later is read with fs.read")
        g.dead = 1
        return none_of(f, g, ty)
    }
    mut name = bytes_new(64)
    if f.ast.k.d[x] == N_STR() { put_slice(name, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]) } else {
        let v = if kv_works(f, g, x) { kv_closed(f, g, x) } else { ex(f, g, x) }
        if g.dead == 1 { return none_of(f, g, ty) }
        if !kv_text(f, g, v, name) { ice(f, g, "the name of a file that is not known", x) ; g.dead = 1 ; return none_of(f, g, ty) }
    }
    let r = embed_row(f, pkg_of(f, g.s.ac.d.d[g.s.act]), name)
    let how = f.va.files.d[r + 2]
    let wrong = if how == 0 - 1 { embed_name(name) } else { "" }
    if how == EO_GOOD() {
        let b = f.va.files.d[r + 3]
        if text && !utf8_all(f.va.bytes.d, f.va.at.d[b], f.va.size.d[b]) {
            embed_error(f, g, x, name)
            say(f, " is no text in UTF-8")
            embed_why(f, g, x, "`embed` gives the bytes of any file")
            return none_of(f, g, ty)
        }
        return val2(g, kv_address(f, g, b), num(g, f.va.size.d[b]))
    }
    embed_error(f, g, x, name)
    say(f, " cannot be embedded")
    embed_why(f, g, x, if len(wrong) > 0 { wrong } else if how == EO_MISSING() { "there is no such file below the folder of the package" }
        else if how == EO_LINK() { "it is a link, or a folder on the way is one; put the file itself there" }
        else if how == EO_LARGE() { "it has more than 64 MiB; read it when the program runs" }
        else if how == EO_LOCK() { "the hash of this package in rush.lock does not cover the file" } else { "it is no file, or it cannot be read" })
    return none_of(f, g, ty)
}

fn embed_error(mut f: Front, mut g: Low, x: int, name: Bytes) {
    low_err(f, g, 525, x)
    put(f.dg.text, 96)
    put_slice(f.dg.text, name.d, 0, name.n)
    put(f.dg.text, 96)
}
fn embed_why(mut f: Front, mut g: Low, x: int, s: str) {
    why(f, f.dg.code.n - 1, f.ast.at.d[x])
    say(f, s)
    g.dead = 1
}

// The row of f.va.files for this file: package, name, answer (-1 = the name is not allowed), blob. Every file is read once
fn embed_row(mut f: Front, p: int, name: Bytes) -> int {
    let nm = name_of(f.nm, name.d, 0, name.n)
    mut i = 0
    while i < f.va.files.n {
        if f.va.files.d[i] == p && f.va.files.d[i + 1] == nm { return i }
        i += 4
    }
    mut how = 0 - 1
    mut b = 0
    if len(embed_name(name)) == 0 {
        mut to = bytes_new(4096)
        how = embed_open(f, p, name, to)
        if how == EO_GOOD() && to.n > EMBED_MOST() { how = EO_LARGE() }
        if how == EO_GOOD() { b = kv_blob(f, to, 0, to.n, 1, f.va.files, 0, 0) }
    }
    ints_push(f.va.files, p)
    ints_push(f.va.files, nm)
    ints_push(f.va.files, how)
    ints_push(f.va.files, b)
    return i
}

// The bytes of a text value whose address and length are known
fn kv_text(mut f: Front, mut g: Low, v: int, mut o: Bytes) -> bool {
    let known = text_known(g, v)
    if known >= 0 { put_name(o, g.m.names, known) ; return true }
    let p = real(g, part(g, v, 0))
    let n = real(g, part(g, v, 1))
    if p < 0 || !is_kst(g, n) { return false }
    if cval(g, n) == 0 { return true }
    if g.m.ins.op[p] != O_ADDR() { return false }
    let b = imap_get(g.s.ext.consts.of, g.m.ins.x[p] + 1) - 1
    if b < 0 { return false }
    if cval(g, n) > f.va.size.d[b] { return false }
    put_slice(o, f.va.bytes.d, f.va.at.d[b], cval(g, n))
    return true
}

fn utf8_all(d: u8_buf, at: int, n: int) -> bool {
    mut i = at
    let end = at + n
    while i < end {
        let c = d[i]
        let k = if c < 128 { 1 } else if c < 194 { 0 } else if c < 224 { 2 } else if c < 240 { 3 } else if c < 245 { 4 } else { 0 }
        if k == 0 || i + k > end { return false }
        if k > 1 {
            let e = d[i + 1]
            // Too long forms, halves of pairs, numbers above 10ffff
            if e < (if c == 224 { 160 } else if c == 240 { 144 } else { 128 }) || e > (if c == 237 { 159 } else if c == 244 { 143 } else { 191 }) { return false }
            for j in irange(2, k) { if (d[i + j] & 192) != 128 { return false } }
        }
        i += k
    }
    return true
}
