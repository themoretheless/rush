// Certificates of earlier builds: pv_load takes a file of them, pv_save writes those that this build used.
//
// An entry stands under the hash of its goal. It names the facts that it uses by their hashes, and nodes by their places in
// a walk over goal and facts. Goal and facts are always made anew from the present program, and an entry that fits is only a
// proposal: the checker goes through it as if it had been found now. So the file needs no trust. A damaged or planted entry
// is not accepted, and the search begins as if it were not there.
//
//     file      "RPC", 1, entry*
//     entry     key (6 bytes), size of the rest, proof or formula
//     proof     number of facts, fact*, number of nodes, place*, text of the certificate
//     fact      0, hash: a fact; 1, hash: a fact that only gives names; 2, hash, hash: a head and the candidate that is used there
//     formula   number of nodes, node*: a candidate that a template made, no program contains it

struct PvPast {
    on: bool,
    text: Bytes, at: Ints, end: Ints, key: Ints, mark: Ints, slots: i64_buf,      // entries: place, end, key; 1 = used in this build, 2 = refused
    hash: Ints, name: Ints, all: Ints,                                            // of nodes, of names of the caller; unknowns
    uh: Ints, un: Ints, us: i64_buf,                                              // unknowns with equal names: their hash, how many there are
    walk: Ints, seen: Ints, place: Ints, stamp: int, near: Ints, tick: int,       // walk: nodes in its order; last walk that met a node, place in it
    todo: Ints,
    w: Bytes, pos: int, stop: int, bad: bool,                                     // entry that is written, part that is read
    kind: Ints, want: Ints, got: Ints, other: Ints,                               // facts of an entry: hash, fact, hash of the candidate or candidate
    look: int, only: bool,                                                        // next try of a search; nothing else than entries may answer
    hits: int, lost: int                                                          // questions that were answered from here, and others
}

fn pa_new() -> PvPast {
    return PvPast { on: false, text: bytes_new(16), at: ints_new(16), end: ints_new(16), key: ints_new(16), mark: ints_new(16), slots: i64_buf(64),
                    hash: ints_new(1024), name: ints_new(64), all: ints_new(64), uh: ints_new(64), un: ints_new(64), us: i64_buf(256),
                    walk: ints_new(256), seen: ints_new(1024), place: ints_new(1024), stamp: 0, near: ints_new(1024), tick: 0, look: 0, only: false, todo: ints_new(64),
                    w: bytes_new(256), pos: 0, stop: 0, bad: false, kind: ints_new(16), want: ints_new(16), got: ints_new(16), other: ints_new(16), hits: 0, lost: 0 }
}

// The next function: nodes are numbered from the start, entries stay
fn pa_reset(mut a: PvPast) {
    a.hash.n = 0
    a.name.n = 0
    a.all.n = 0
    if a.uh.n > 0 {
        a.uh.n = 0
        a.un.n = 0
        ro_clear(a.us, 0, len(a.us), 1)
    }
    a.seen.n = 0
    a.place.n = 0
    a.near.n = 0
}

// ---- what the caller does ---------------------------------------------------------------------------------
// Uses the certificates in this text, and keeps from now on those that are found
fn pv_load(mut p: Prover, b: Bytes) {
    p.ce.past.on = true
    if b.n < 4 || b.n > 67108864 { return }
    if b.d[0] != 82 || b.d[1] != 80 || b.d[2] != 67 || b.d[3] != 1 { return }
    let base = p.ce.past.text.n
    put_slice(p.ce.past.text, b.d, 4, b.n - 4)
    p.ce.past.pos = base
    p.ce.past.stop = p.ce.past.text.n
    p.ce.past.bad = false
    while p.ce.past.pos < p.ce.past.stop {
        let at = p.ce.past.pos
        let key = pa_six(p.ce.past)
        let size = pa_num(p.ce.past)
        if p.ce.past.bad || size > p.ce.past.stop - p.ce.past.pos { break }
        pa_enter(p.ce.past, key, at, p.ce.past.pos + size, 0)
        p.ce.past.pos += size
    }
}

// Writes the certificates that were used since pv_load, those of the file first and in their order
fn pv_save(p: Prover, mut out: Bytes) {
    put_str(out, "RPC")
    put(out, 1)
    mut e = 0
    while e < p.ce.past.at.n {
        if p.ce.past.mark.d[e] == 1 { put_slice(out, p.ce.past.text.d, p.ce.past.at.d[e], p.ce.past.end.d[e] - p.ce.past.at.d[e]) }
        e += 1
    }
}

// A number that stands for the text of a name and is the same in the next build; name 0 is the function that is proved now. Unknowns
// without it are told apart by their order alone, then a change at the beginning of a function makes the certificates behind it useless
fn pv_name(mut p: Prover, name: int, hash: int) {
    if name < 0 { return }
    while p.ce.past.name.n <= name { ints_push(p.ce.past.name, 0) }
    p.ce.past.name.d[name] = hash
}

// ---- hashes: two polynomials over the prime 2^31 - 1 ------------------------------------------------------------
fn pa_mix(h: int, x: int) -> int {
    let lo = x & NU_LOW31()
    let hi = (x >> 31) & NU_LOW31()
    let a = m31((h & NU_LOW31()) * 1103515245 + lo * 3 + hi + 1)
    let b = m31(((h >> 31) & NU_LOW31()) * 1220703125 + hi * 5 + lo + 7)
    return (b << 31) + a
}

fn pa_cut(h: int) -> int { return (h ^ (h >> 14)) & 281474976710655 }

// How many unknowns with this hash came before
fn pa_count(mut a: PvPast, h: int) -> int {
    if a.uh.n * 2 >= len(a.us) {
        a.us = i64_buf(len(a.us) * 2)
        mut i = 0
        while i < a.uh.n {
            mut r = a.uh.d[i] & (len(a.us) - 1)
            while a.us[r] != 0 { r = (r + 1) & (len(a.us) - 1) }
            a.us[r] = i + 1
            i += 1
        }
    }
    let mask = len(a.us) - 1
    mut q = h & mask
    while a.us[q] != 0 {
        let j = a.us[q] - 1
        if a.uh.d[j] == h {
            a.un.d[j] += 1
            return a.un.d[j]
        }
        q = (q + 1) & mask
    }
    ints_push(a.un, 0)
    a.us[q] = ints_push(a.uh, h) + 1
    return 0
}

fn pa_name(a: PvPast, name: int) -> int { return if name >= 0 && name < a.name.n { a.name.d[name] } else { 0 } }

// Hashes of the nodes that are new. Equal formulas have equal hashes, also when the variables of their quantifiers are different nodes
fn pa_hashes(mut p: Prover) {
    mut n = p.ce.past.hash.n
    while n < p.t.k.n {
        let k = p.t.k.d[n]
        let a = p.t.a.d[n]
        mut h = 0
        if k == X_INT() { h = pa_mix(pa_mix(k, a), p.t.b.d[n]) }
        if k > X_INT() {
            if k == X_VAR() || k == X_FUN() || k == X_IDX() {
                h = pa_mix(k, pa_name(p.ce.past, a))
                if k != X_IDX() {
                    h = pa_mix(h, pa_count(p.ce.past, h))
                    ints_push(p.ce.past.all, n)
                }
            } else {
                h = pa_mix(pa_mix(k, p.ce.past.hash.d[a]), p.ce.past.hash.d[p.t.b.d[n]])
                h = pa_mix(pa_mix(h, p.ce.past.hash.d[p.t.c.d[n]]), p.ce.past.hash.d[p.t.d.d[n]])
            }
        }
        ints_push(p.ce.past.hash, h)
        ints_push(p.ce.past.seen, 0)
        ints_push(p.ce.past.place, 0)
        ints_push(p.ce.past.near, 0)
        n += 1
    }
}

// The question: a goal, or a candidate with the values that its unknowns have on an edge
fn pa_key(p: Prover, goal: int, edge: int) -> int {
    mut h = pa_mix(pa_name(p.ce.past, 0), p.ce.past.hash.d[goal])
    if edge != 0 {
        let l = p.lp.eh.d[edge]
        mut i = 0
        while i < p.fc.hd.vn.d[l] {
            h = pa_mix(h, p.ce.past.hash.d[p.fc.hd.vars.d[p.fc.hd.vat.d[l] + i]])
            h = pa_mix(h, p.ce.past.hash.d[p.fc.hd.next.d[p.fc.hd.nat.d[edge] + i]])
            i += 1
        }
    }
    return pa_cut(h)
}

fn pa_key_of(p: Prover, formula: int) -> int { return pa_cut(pa_mix(9, p.ce.past.hash.d[formula])) }

fn pa_fact(p: Prover, f: int) -> int {
    let n = p.fc.tr.f.d[f]
    if n >= 0 { return pa_cut(p.ce.past.hash.d[n]) }
    let l = 0 - n
    mut h = pa_mix(3, p.ce.past.hash.d[p.fc.tr.guard.d[f]])
    mut i = 0
    while i < p.fc.hd.vn.d[l] {
        h = pa_mix(h, p.ce.past.hash.d[p.fc.hd.vars.d[p.fc.hd.vat.d[l] + i]])
        i += 1
    }
    return pa_cut(h)
}

// ---- entries ------------------------------------------------------------------------------------------------
// The index looks at 16 places at most: entries for which there is no room are lost, whatever a file contains
fn pa_index(mut a: PvPast, e: int) {
    let mask = len(a.slots) - 1
    mut q = a.key.d[e] & mask
    mut i = 0
    while i < 16 {
        if a.slots[q] == 0 {
            a.slots[q] = e + 1
            return
        }
        q = (q + 1) & mask
        i += 1
    }
}

fn pa_enter(mut a: PvPast, key: int, at: int, end: int, mark: int) -> int {
    ints_push(a.at, at)
    ints_push(a.end, end)
    ints_push(a.mark, mark)
    let e = ints_push(a.key, key)
    if a.key.n * 4 > len(a.slots) {
        a.slots = i64_buf(len(a.slots) * 4)
        mut i = 0
        while i <= e {
            pa_index(a, i)
            i += 1
        }
    } else { pa_index(a, e) }
    return e
}

// The next entry with this key, from try number i on; its number + 1, 0 = there is no more. a.look = the next try
fn pa_seek(mut a: PvPast, key: int, from: int) -> int {
    mut i = from
    while i < 16 {
        let e = a.slots[(key + i) & (len(a.slots) - 1)] - 1
        i += 1
        if e < 0 { return 0 }
        if a.key.d[e] == key && a.mark.d[e] != 2 {
            a.look = i
            return e + 1
        }
    }
    return 0
}

// Goes to the content of an entry
fn pa_begin(mut a: PvPast, e: int) {
    a.pos = a.at.d[e] + 6
    a.stop = a.end.d[e]
    a.bad = false
    pa_num(a)
}

fn pa_byte(mut a: PvPast) -> int {
    if a.pos >= a.stop {
        a.bad = true
        return 0
    }
    a.pos += 1
    return a.text.d[a.pos - 1]
}

fn pa_num(mut a: PvPast) -> int {
    mut v = 0
    while v < 36028797018963968 && !a.bad {
        let b = pa_byte(a)
        v = v * 128 + (b & 127)
        if b < 128 { return v }
    }
    a.bad = true
    return 0
}

fn pa_six(mut a: PvPast) -> int {
    mut v = 0
    mut i = 0
    while i < 6 {
        v = v * 256 + pa_byte(a)
        i += 1
    }
    return v
}

fn pa_put(mut b: Bytes, v: int) {
    if v >= 128 { pa_high(b, v >> 7) }
    put(b, v & 127)
}

fn pa_high(mut b: Bytes, v: int) {
    if v >= 128 { pa_high(b, v >> 7) }
    put(b, (v & 127) + 128)
}

fn pa_put_six(mut b: Bytes, v: int) {
    mut i = 40
    while i >= 0 {
        put(b, (v >> i) & 255)
        i -= 8
    }
}

// Adds the entry in a.w, or finds the same one. Returns its number + 1
fn pa_add(mut a: PvPast, key: int) -> int {
    mut e = pa_seek(a, key, 0)
    while e != 0 {
        pa_begin(a, e - 1)
        if a.stop - a.pos == a.w.n {
            mut i = 0
            while i < a.w.n {
                if a.text.d[a.pos + i] != a.w.d[i] { break }
                i += 1
            }
            if i == a.w.n {
                a.mark.d[e - 1] = 1
                return e
            }
        }
        e = pa_seek(a, key, a.look)
    }
    let at = a.text.n
    pa_put_six(a.text, key)
    pa_put(a.text, a.w.n)
    put_slice(a.text, a.w.d, 0, a.w.n)
    return pa_enter(a, key, at, a.text.n, 1) + 1
}

// ---- walks ---------------------------------------------------------------------------------------------------
fn pa_start(mut a: PvPast) {
    a.stamp += 1
    a.walk.n = 0
}

// Everything below this node that the walk has not met yet, until there are so many nodes
fn pa_visit(mut p: Prover, root: int, most: int) {
    p.ce.past.todo.n = 0
    ints_push(p.ce.past.todo, root)
    while p.ce.past.todo.n > 0 && p.ce.past.walk.n < most {
        let n = ints_pop(p.ce.past.todo)
        if n > 0 {
            if p.ce.past.seen.d[n] != p.ce.past.stamp {
                p.ce.past.seen.d[n] = p.ce.past.stamp
                p.ce.past.place.d[n] = ints_push(p.ce.past.walk, n)
                // proofs name the quotient that belongs to a rest and the minimum that belongs to a maximum
                let k = p.t.k.d[n]
                if k == X_MOD() || k == X_MAX() {
                    ints_push(p.ce.past.todo, tm_make(p, if k == X_MOD() { X_DIV() } else { X_MIN() }, p.t.a.d[n], p.t.b.d[n], 0, 0))
                    pa_hashes(p)
                } else { pa_children(p.ce.past.todo, p.t, n) }
            }
        }
    }
}

// The first child comes to the top
fn pa_children(mut out: Ints, t: Terms, n: int) {
    let k = t.k.d[n]
    if k == X_INT() || k == X_IDX() { return }
    if t.d.d[n] != 0 { ints_push(out, t.d.d[n]) }
    if t.c.d[n] != 0 { ints_push(out, t.c.d[n]) }
    if t.b.d[n] != 0 { ints_push(out, t.b.d[n]) }
    if k != X_VAR() && k != X_FUN() { ints_push(out, t.a.d[n]) }
}

// Goal, new values on the edge, and the facts of this entry, always in this order
fn pa_sources(mut p: Prover, goal: int, edge: int, most: int) {
    pa_start(p.ce.past)
    pa_visit(p, goal, most)
    if edge != 0 {
        let l = p.lp.eh.d[edge]
        mut j = 0
        while j < p.fc.hd.vn.d[l] {
            pa_visit(p, p.fc.hd.next.d[p.fc.hd.nat.d[edge] + j], most)
            j += 1
        }
    }
    mut i = 0
    while i < p.ce.past.kind.n {
        pa_source(p, i, most)
        i += 1
    }
}

fn pa_source(mut p: Prover, i: int, most: int) {
    let f = p.ce.past.got.d[i]
    let n = p.fc.tr.f.d[f]
    if n > 0 { pa_visit(p, n, most) } else {
        pa_visit(p, p.fc.tr.guard.d[f], most)
        if p.ce.past.kind.d[i] == 2 { pa_visit(p, p.fc.hd.cf.d[p.ce.past.other.d[i]], most) }
    }
}

// Does node n stand below this one? Children have smaller numbers than their parents
fn pa_inside(mut p: Prover, root: int, n: int, most: int) -> bool {
    mut left = most
    p.ce.past.todo.n = 0
    ints_push(p.ce.past.todo, root)
    while p.ce.past.todo.n > 0 && left > 0 {
        let x = ints_pop(p.ce.past.todo)
        if x == n { return true }
        if x > n {
            if p.ce.past.near.d[x] != p.ce.past.tick {
                p.ce.past.near.d[x] = p.ce.past.tick
                pa_children(p.ce.past.todo, p.t, x)
                left -= 1
            }
        }
    }
    return false
}

// ---- looking for a proof ---------------------------------------------------------------------------------------
// Is there a certificate for this question? Then it is p.cert. It may use candidates that are not invariants yet (p.b.loose)
fn pa_find(mut p: Prover, goal: int, edge: int) -> bool {
    if !p.ce.past.on { return false }
    pa_hashes(p)
    let key = pa_key(p, goal, edge)
    mut e = pa_seek(p.ce.past, key, 0)
    while e != 0 {
        let next = p.ce.past.look
        if pa_open(p, e - 1, goal, edge) {
            p.ce.past.hits += 1
            return true
        }
        e = pa_seek(p.ce.past, key, next)
    }
    p.ce.past.lost += 1
    return false
}

fn pa_open(mut p: Prover, e: int, goal: int, edge: int) -> bool {
    pa_begin(p.ce.past, e)
    let facts = pa_num(p.ce.past)
    p.ce.past.kind.n = 0
    p.ce.past.want.n = 0
    p.ce.past.got.n = 0
    p.ce.past.other.n = 0
    if facts > 60 { return false }
    mut i = 0
    while i < facts {
        let k = ints_push(p.ce.past.kind, pa_byte(p.ce.past))
        ints_push(p.ce.past.want, pa_six(p.ce.past))
        ints_push(p.ce.past.got, 0)
        ints_push(p.ce.past.other, if p.ce.past.kind.d[k] == 2 { pa_six(p.ce.past) } else { 0 })
        i += 1
    }
    // nodes and text stay where they are until the facts are found
    let pos = p.ce.past.pos
    let stop = p.ce.past.stop
    if p.ce.past.bad || !pa_facts(p) { return false }
    p.ce.past.pos = pos
    p.ce.past.stop = stop
    p.ct.text.n = 0
    p.ct.names.n = 0
    p.ct.used.n = 0
    p.ct.cands.n = 0
    i = 0
    while i < facts {
        if p.ce.past.kind.d[i] != 1 {
            ints_push(p.ct.used, p.ce.past.got.d[i])
            ints_push(p.ct.cands, p.ce.past.other.d[i])
        }
        i += 1
    }
    let nodes = pa_num(p.ce.past)
    if nodes > stop - pos { return false }
    mut most = 0
    i = 0
    while i < nodes {
        let x = pa_num(p.ce.past)
        most = max2(most, x + 1)
        ints_push(p.ct.names, x)
        i += 1
    }
    if p.ce.past.bad { return false }
    put_slice(p.ct.text, p.ce.past.text.d, p.ce.past.pos, stop - p.ce.past.pos)
    pa_sources(p, goal, edge, most)
    if most > p.ce.past.walk.n { return false }
    i = 0
    while i < nodes {
        p.ct.names.d[i] = p.ce.past.walk.d[p.ct.names.d[i]]
        i += 1
    }
    p.b.loose = edge != 0 || aq_loose(p)
    if !p.b.loose {
        if !cert_ok(p.ct, p.t, p.fc.tr, p.fc.hd, p.fc.here, goal) {
            p.ce.past.mark.d[e] = 2
            return false
        }
    }
    p.cert = pc_keep(p, goal)
    p.ce.from.d[p.cert] = e + 1
    p.spent = 1 + (p.ct.text.n >> 4)
    p.why = UN_NONE()
    return true
}

// Looks for the facts on the way from here to the root, then for the candidates
fn pa_facts(mut p: Prover) -> bool {
    let n = p.ce.past.want.n
    mut left = n
    mut f = p.fc.here
    while f != 0 && left > 0 {
        let h = pa_fact(p, f)
        mut j = 0
        while j < n {
            if p.ce.past.want.d[j] == h && p.ce.past.got.d[j] == 0 {
                p.ce.past.got.d[j] = f
                left -= 1
            }
            j += 1
        }
        f = p.fc.tr.up.d[f]
    }
    if left > 0 { return false }
    mut i = 0
    while i < n {
        if p.ce.past.kind.d[i] == 2 {
            let l = 0 - p.fc.tr.f.d[p.ce.past.got.d[i]]
            let c = if l > 0 { pa_cand(p, l, p.ce.past.other.d[i]) } else { 0 }
            if c == 0 { return false }
            p.ce.past.other.d[i] = c
        }
        i += 1
    }
    return true
}

// The candidate of loop l with this hash. If there is none it is made from its formula, as a template would do it
fn pa_cand(mut p: Prover, l: int, h: int) -> int {
    mut c = p.lp.newest.d[l]
    while c != 0 {
        if pa_cut(p.ce.past.hash.d[p.fc.hd.cf.d[c]]) == h { return if p.lp.dead.d[c] != 0 { 0 } else { c } }
        c = p.lp.next.d[c]
    }
    if p.lp.count.d[l] > 100 { return 0 }
    mut e = pa_seek(p.ce.past, pa_cut(pa_mix(9, h)), 0)
    while e != 0 {
        let next = p.ce.past.look
        let f = pa_formula(p, e - 1)
        pa_hashes(p)
        if f != 0 {
            if pa_cut(p.ce.past.hash.d[f]) == h {
                c = lu_offer(p, l, f)
                return if p.lp.dead.d[c] != 0 { 0 } else { c }
            }
        }
        e = pa_seek(p.ce.past, pa_cut(pa_mix(9, h)), next)
    }
    return 0
}

// ---- formulas of candidates ----------------------------------------------------------------------------------------
// Kinds of nodes: 1 number, 2 formula, 3 function, 4 arguments. The kind of a node with these children, 0 = it is not allowed
fn pa_type(k: int, a: int, b: int, c: int) -> int {
    if k >= X_ADD() && k <= X_AND() { return b2i(a == 1) * b2i(b == 1) * b2i(c == 0) }
    if k == X_IF() { return b2i(a == 2) * b2i(b == 1) * b2i(c == 1) }
    if k == X_APP() { return b2i(a == 3) * b2i(b == 4) * b2i(c == 0) }
    if k == X_LIST() { return if a == 1 && (b == 0 || b == 4) && c == 0 { 4 } else { 0 } }
    if k >= X_LE() && k <= X_EQ() { return 2 * b2i(a == 1) * b2i(b == 1) * b2i(c == 0) }
    if k == X_NOT() { return 2 * b2i(a == 2) * b2i(b == 0) * b2i(c == 0) }
    if k == X_BOTH() || k == X_EITHER() { return 2 * b2i(a == 2) * b2i(b == 2) * b2i(c == 0) }
    return 0
}

// The nodes made so far stand in walk, their kinds in todo
fn pa_formula(mut p: Prover, e: int) -> int {
    pa_begin(p.ce.past, e)
    let count = pa_num(p.ce.past)
    if count < 1 || count > 64 { return 0 }
    p.ce.past.walk.n = 0
    p.ce.past.todo.n = 0
    mut i = 0
    mut n = 0
    mut kind = 0
    while i < count {
        let k = pa_byte(p.ce.past)
        n = 0
        kind = 0
        if k == X_INT() {
            let h = pa_num(p.ce.past)
            let l = pa_num(p.ce.past)
            let m = pa_num(p.ce.past)
            if p.ce.past.bad || h >= 2 * NU_MOST() || l > NU_LOW31() || m > NU_LOW31() { return 0 }
            n = tm_make(p, k, if (h & 1) == 1 { 0 - 1 - (h >> 1) } else { h >> 1 }, (l << 31) + m, 0, 0)
            kind = 1
        } else {
            if k == X_VAR() || k == X_FUN() {
                n = pa_unknown(p, k, pa_six(p.ce.past))
                kind = if k == X_VAR() { 1 } else { 3 }
            } else {
                let a = i - pa_num(p.ce.past)
                let b = i - pa_num(p.ce.past)
                let c = i - pa_num(p.ce.past)
                if p.ce.past.bad || a < 0 || b < 0 || c < 0 { return 0 }
                kind = pa_type(k, pa_kind(p.ce.past, a, i), pa_kind(p.ce.past, b, i), pa_kind(p.ce.past, c, i))
                if kind == 0 { return 0 }
                n = tm_make(p, k, pa_made(p.ce.past, a, i), pa_made(p.ce.past, b, i), pa_made(p.ce.past, c, i), 0)
            }
        }
        if p.ce.past.bad || n == 0 { return 0 }
        ints_push(p.ce.past.walk, n)
        ints_push(p.ce.past.todo, kind)
        i += 1
    }
    if kind != 2 { return 0 }
    return n
}

// Child number a of node number i, a = i means that there is none
fn pa_kind(a: PvPast, child: int, i: int) -> int { return if child < i { a.todo.d[child] } else { 0 } }
fn pa_made(a: PvPast, child: int, i: int) -> int { return if child < i { a.walk.d[child] } else { 0 } }

fn pa_unknown(p: Prover, k: int, h: int) -> int {
    mut i = p.ce.past.all.n - 1
    while i >= 0 {
        let n = p.ce.past.all.d[i]
        if pa_cut(p.ce.past.hash.d[n]) == h && p.t.k.d[n] == k { return n }
        i -= 1
    }
    return 0
}

// Writes a formula, children first; the nodes that are written stand in walk. Its place + 1, 0 = it cannot be written
fn pa_gather(mut p: Prover, n: int) -> int {
    mut i = 0
    while i < p.ce.past.walk.n {
        if p.ce.past.walk.d[i] == n { return i + 1 }
        i += 1
    }
    let k = p.t.k.d[n]
    let a = p.t.a.d[n]
    let b = p.t.b.d[n]
    if p.ce.past.walk.n > 60 { p.ce.past.bad = true }
    if p.ce.past.bad { return 0 }
    if k == X_INT() {
        put(p.ce.past.w, k)
        pa_put(p.ce.past.w, if a < 0 { (0 - 1 - a) * 2 + 1 } else { a * 2 })
        pa_put(p.ce.past.w, b >> 31)
        pa_put(p.ce.past.w, b & NU_LOW31())
        return ints_push(p.ce.past.walk, n) + 1
    }
    if k == X_VAR() || k == X_FUN() {
        put(p.ce.past.w, k)
        pa_put_six(p.ce.past.w, pa_cut(p.ce.past.hash.d[n]))
        return ints_push(p.ce.past.walk, n) + 1
    }
    if k == X_IDX() || (k >= X_PICK() && k <= X_PART()) || k >= X_ALL() {
        p.ce.past.bad = true
        return 0
    }
    let x = pa_gather(p, a)
    let y = if b != 0 { pa_gather(p, b) } else { 0 }
    let z = if p.t.c.d[n] != 0 { pa_gather(p, p.t.c.d[n]) } else { 0 }
    if p.ce.past.bad { return 0 }
    let own = p.ce.past.walk.n + 1
    put(p.ce.past.w, k)
    pa_put(p.ce.past.w, own - x)
    pa_put(p.ce.past.w, if y == 0 { 0 } else { own - y })
    pa_put(p.ce.past.w, if z == 0 { 0 } else { own - z })
    return ints_push(p.ce.past.walk, n) + 1
}

// ---- keeping what was found -------------------------------------------------------------------------------------------
// The checker refused certificate c. True: it came from an earlier build, now it is out and the search may begin
fn pa_drop(mut p: Prover, c: int) -> bool {
    if p.ce.from.d[c] == 0 { return false }
    p.ce.past.mark.d[p.ce.from.d[c] - 1] = 2
    return true
}

// Certificate c was accepted: it goes into the next file. One with nodes that nobody can name is searched again next time
fn pa_note(mut p: Prover, c: int, edge: int) {
    if !p.ce.past.on || c <= 0 { return }
    pa_hashes(p)
    let from = p.ce.from.d[c]
    if from != 0 { p.ce.past.mark.d[from - 1] = 1 }
    p.ce.past.kind.n = 0
    p.ce.past.want.n = 0
    p.ce.past.got.n = 0
    p.ce.past.other.n = 0
    mut i = p.ce.uat.d[c]
    let used = pc_end(p.ce.uat, c, p.ce.used.n)
    if used - i > 40 { return }
    while i < used {
        let cand = p.ce.cands.d[i]
        ints_push(p.ce.past.kind, if cand != 0 { 2 } else { 0 })
        ints_push(p.ce.past.got, p.ce.used.d[i])
        ints_push(p.ce.past.other, cand)
        if cand != 0 { pa_note_cand(p, p.fc.hd.cf.d[cand]) }
        i += 1
    }
    if from != 0 { return }
    pa_sources(p, p.ce.goal.d[c], edge, 100000)
    i = p.ce.nat.d[c]
    let names = pc_end(p.ce.nat, c, p.ce.names.n)
    while i < names {
        if !pa_help(p, p.ce.names.d[i], p.ce.place.d[c]) { return }
        i += 1
    }
    p.ce.past.w.n = 0
    pa_put(p.ce.past.w, p.ce.past.kind.n)
    i = 0
    while i < p.ce.past.kind.n {
        put(p.ce.past.w, p.ce.past.kind.d[i])
        pa_put_six(p.ce.past.w, pa_fact(p, p.ce.past.got.d[i]))
        if p.ce.past.kind.d[i] == 2 { pa_put_six(p.ce.past.w, pa_cut(p.ce.past.hash.d[p.fc.hd.cf.d[p.ce.past.other.d[i]]])) }
        i += 1
    }
    pa_put(p.ce.past.w, names - p.ce.nat.d[c])
    i = p.ce.nat.d[c]
    while i < names {
        pa_put(p.ce.past.w, p.ce.past.place.d[p.ce.names.d[i]])
        i += 1
    }
    put_slice(p.ce.past.w, p.ce.text.d, p.ce.at.d[c], pv_size(p, c))
    p.ce.from.d[c] = pa_add(p.ce.past, pa_key(p, p.ce.goal.d[c], edge))
}

// The walk must meet this node. If it does not, another fact above the place of the question gives the name
fn pa_help(mut p: Prover, n: int, here: int) -> bool {
    if p.ce.past.seen.d[n] == p.ce.past.stamp { return true }
    p.ce.past.tick += 1
    mut f = here
    mut left = 400
    while f != 0 && left > 0 {
        let r = p.fc.tr.f.d[f]
        if r > 0 {
            if pa_inside(p, r, n, 100) {
                ints_push(p.ce.past.got, f)
                ints_push(p.ce.past.other, 0)
                pa_source(p, ints_push(p.ce.past.kind, 1), 100000)
                return p.ce.past.seen.d[n] == p.ce.past.stamp
            }
        }
        left -= 1
        f = p.fc.tr.up.d[f]
    }
    return false
}

fn pa_note_cand(mut p: Prover, f: int) {
    let key = pa_cut(pa_mix(9, pa_cut(p.ce.past.hash.d[f])))
    let e = pa_seek(p.ce.past, key, 0)
    if e != 0 {
        p.ce.past.mark.d[e - 1] = 1
        return
    }
    p.ce.past.walk.n = 0
    p.ce.past.w.n = 0
    p.ce.past.bad = false
    pa_gather(p, f)
    if p.ce.past.bad { return }
    // the number of nodes stands in front of them
    let count = p.ce.past.walk.n
    put(p.ce.past.w, 0)
    mut i = p.ce.past.w.n - 1
    while i > 0 {
        p.ce.past.w.d[i] = p.ce.past.w.d[i - 1]
        i -= 1
    }
    p.ce.past.w.d[0] = count
    pa_add(p.ce.past, key)
}
