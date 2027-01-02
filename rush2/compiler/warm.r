// Machine code of the library that is ready before anybody asks. The process from which all cells come compiles agent/cell/warm.rush once; what
// the library has made for it lies in memory as one image, and a cell that needs the same function calls it there instead of compiling it.
//
// "The same" is decided by content: the key of a function is a hash of its RIR, of the data and checks it names and of the keys of the
// functions it calls. Nothing comes from a cell of a user: the image is made before the first one, from the library alone.

// key, at: hash and address of each function; h: the hashes of the present module, function by function (0 = none), work: scratch
struct Warm { key: Ints, at: Ints, h: Ints, own: Ints, from: Ints, calls: Ints, work: Ints }

fn warm_new() -> Warm { return Warm { key: ints_new(256), at: ints_new(256), h: ints_new(256), own: ints_new(256), from: ints_new(256), calls: ints_new(1024), work: ints_new(1024) } }

fn warm_mix(h: int, x: int) -> int {
    let y = (h ^ x) & 4611686018427387903
    // Products stay below 2^62
    let z = ((y & 1073741823) * 1099511627) ^ ((y >> 30) * 1610612741)
    return (z ^ (z >> 29)) & 4611686018427387903
}

// Small functions are better expanded where they are called
fn warm_worth(m: Ir, f: int) -> bool {
    if (m.fun.attr[f] & (A_COLD() + A_NOINLINE())) != 0 { return true }
    mut n = 0
    mut b = m.fun.first[f]
    while b >= 0 {
        mut v = m.blk.first[b]
        while v >= 0 { n += 1 ; v = m.ins.nx[v] }
        if n >= 60 { return true }
        b = m.blk.nx[b]
    }
    return false
}

// The text of function f without what differs from program to program: numbers of values and blocks count from its beginning, names of data
// and checks are replaced by what they say, names of functions by nothing (their keys follow in w.calls)
fn warm_text(mut w: Warm, m: Ir, f: int, mut t: Bytes, data: Ints, mut vals: Ints, mut blks: Ints) -> int {
    t.n = 0
    put_fun(t, m, f)
    mut h = 1469598103934665
    mut nv = 0
    mut nb = 0
    w.work.n = 0
    // Its own name stands in front of the first bracket and says nothing
    mut p = 0
    while p < t.n && t.d[p] != 40 { p += 1 }
    while p < t.n {
        let c = t.d[p]
        let number = p + 1 < t.n && is_num(t.d[min2(p + 1, t.n - 1)])
        if (c == 37 || (c == 98 && (p == 0 || !word_sign(t.d[p - 1])))) && number {
            mut x = 0
            p += 1
            while p < t.n && is_num(t.d[p]) { x = x * 10 + t.d[p] - 48 ; p += 1 }
            if c == 37 {
                if vals.d[x] == 0 { nv += 1 ; vals.d[x] = nv ; ints_push(w.work, x) }
                h = warm_mix(h, 1000003 + vals.d[x])
            } else {
                if blks.d[x] == 0 { nb += 1 ; blks.d[x] = nb ; ints_push(w.work, 0 - 1 - x) }
                h = warm_mix(h, 2000003 + blks.d[x])
            }
            continue
        }
        if c == 64 {
            mut z = p + 1
            while z < t.n && t.d[z] != 40 && t.d[z] != 44 && t.d[z] != 41 && t.d[z] != 32 && t.d[z] != 10 { z += 1 }
            let name = name_seek(m.names, t.d, p + 1, z - p - 1)
            let g = if name >= 0 { fun_find(m, name) } else { 0 - 1 }
            if g >= 0 { ints_push(w.calls, g) ; h = warm_mix(h, 3000017) }
            else if name >= 0 && name < data.n && data.d[min2(max2(name, 0), data.n - 1)] != 0 {
                if data.d[name] < 0 { h = 0 ; break }
                h = warm_mix(h, data.d[name])
            }
            else { for i in irange(p, z) { h = warm_mix(h, t.d[i]) } }
            p = z
            continue
        }
        if c == 115 && run_is(t.d, p, t.n, "site ") {
            mut x = 0
            p += 5
            while p < t.n && is_num(t.d[p]) { x = x * 10 + t.d[p] - 48 ; p += 1 }
            h = warm_mix(warm_mix(warm_mix(h, m.sites.kind.d[x]), m.sites.line.d[x]), m.sites.col.d[x])
            continue
        }
        h = warm_mix(h, c)
        p += 1
    }
    for i in irange(0, w.work.n) { let x = w.work.d[i] ; if x >= 0 { vals.d[x] = 0 } else { blks.d[0 - 1 - x] = 0 } }
    return h
}

// The number of a name that exists, -1 = there is none
fn name_seek(t: Names, d: u8_buf, at: int, n: int) -> int {
    let h = hash_bytes(d, at, n, t.key)
    mut i = h & (len(t.slots) - 1)
    while t.slots[i] != 0 {
        let id = t.slots[i] - 1
        if t.hash.d[id] == h && t.size.d[id] == n { if same_run(t.text.d, t.start.d[id], d, at, n) { return id } }
        i = (i + 1) & (len(t.slots) - 1)
    }
    return 0 - 1
}

// Fills w.h with the keys of all functions of the module
fn warm_keys(mut w: Warm, m: Ir) {
    // What data say; -1: they can change or lead to functions, so whoever names them has no key
    mut data = ints_new(m.names.start.n + 8)
    ints_fill(data, m.names.start.n, 0)
    for i in irange(0, m.dat.name.n) {
        mut h = warm_mix(77, m.dat.align.d[i])
        if m.dat.mode.d[i] != 0 || m.dat.nrel.d[i] > 0 { h = 0 - 1 } else { for p in irange(0, m.dat.size.d[i]) { h = warm_mix(h, m.bytes.d[m.dat.start.d[i] + p]) } }
        data.d[m.dat.name.d[i]] = h
    }
    mut vals = ints_new(m.ins.n + 8)
    ints_fill(vals, m.ins.n + 1, 0)
    mut blks = ints_new(m.ins.n + 8)
    ints_fill(blks, m.ins.n + 1, 0)
    mut t = bytes_new(65536)
    w.own.n = 0
    w.from.n = 0
    w.calls.n = 0
    for f in irange(0, m.fun.n) {
        ints_push(w.from, w.calls.n)
        ints_push(w.own, if m.fun.first[f] >= 0 { warm_text(w, m, f, t, data, vals, blks) } else { 0 })
    }
    ints_push(w.from, w.calls.n)
    w.h.n = 0
    for f2 in irange(0, m.fun.n) { ints_push(w.h, w.own.d[f2]) }
    // Each round takes in what lies one call deeper; a function that calls one without a key has none
    mut next = ints_new(m.fun.n + 8)
    for round in irange(0, 24) {
        next.n = 0
        for f3 in irange(0, m.fun.n) {
            mut h2 = w.own.d[f3]
            for c in irange(w.from.d[f3], w.from.d[f3 + 1]) { if h2 != 0 { h2 = if w.h.d[w.calls.d[c]] == 0 { 0 } else { warm_mix(h2, w.h.d[w.calls.d[c]]) } } }
            ints_push(next, h2)
        }
        for f4 in irange(0, m.fun.n) { w.h.d[f4] = next.d[f4] }
    }
}

// A reused function has a body in the earlier image. Keep its declaration:
// direct calls still use the Rush signature and need a valid function index
// for attributes, result registers and the call's register clobber set.
fn warm_use(mut w: Warm, mut m: Ir) -> int {
    if w.key.n == 0 { return 0 }
    warm_keys(w, m)
    mut n = 0
    for f in irange(0, m.fun.n) {
        if m.fun.first[f] < 0 || w.h.d[f] == 0 { continue }
        for i in irange(0, w.key.n) {
            if w.key.d[i] != w.h.d[f] { continue }
            m.fun.first[f] = 0 - 1
            m.fun.last[f] = 0 - 1
            w.h.d[f] = 0 - 1 - i
            n += 1
            break
        }
    }
    return n
}

// The linker learns where they are
fn warm_link(w: Warm, m: Ir, mut l: Link) {
    if w.key.n == 0 { return }
    for f in irange(0, min2(m.fun.n, w.h.n)) { if w.h.d[f] < 0 { link_known(l, link_c_name(l, m, m.fun.name[f]), w.at.d[0 - 1 - w.h.d[f]]) } }
}

// In the first process, when nobody asks for anything: compiles the program and keeps its image
fn warm_make(mut v: Worker, text: Bytes) -> bool {
    mut name = bytes_new(16)
    put_str(name, "warm")
    v.svc.code.n = 0
    put_slice(v.svc.code, text.d, 0, text.n)
    whole_begin(v.svc)
    svc_ready(v)
    diags_drop(v.svc.f, 0)
    let list = code_parse(v.svc, name, false, false)
    whole_check(v.svc, list, v.svc.file, false)
    mut good = count_errors(v.svc.f) == 0
    mut main = 0
    for d in irange(1, v.svc.f.de.kind.n) { if v.svc.f.de.kind.d[d] == D_FN() && v.svc.f.de.name.d[d] == NM_MAIN() && pkg_of(v.svc.f, d) == 0 { main = d } }
    mut g = low_new(v.svc.f)
    mut o = obj_new()
    mut why = bytes_new(100)
    mut none = ints_new(8)
    if good && main != 0 { good = whole_lower(v.svc, g, main, none, false, why) }
    if good && main != 0 {
        warm_keys(v.svc.w.warm, g.m)
        for f in irange(0, g.m.fun.n) {
            if g.m.fun.first[f] >= 0 && v.svc.w.warm.h.d[f] != 0 && warm_worth(g.m, f) { g.m.fun.attr[f] = bor(g.m.fun.attr[f], A_EXPORT()) } else { v.svc.w.warm.h.d[f] = 0 }
        }
        good = whole_code(g, o, 1, why)
    }
    if good && main != 0 {
        mut l = link_new(v.svc.w.job.h)
        cell_names(v.svc.w.job.h, l)
        mut im = image_load(v.svc.w.job.h, l, g.m, o, name_of_str(g.m.names, "main"))
        good = l.bad == 0
        if good {
            for f2 in irange(0, v.svc.w.warm.h.n) {
                if v.svc.w.warm.h.d[f2] == 0 { continue }
                let at = image_address(im, o, g.m.fun.name[f2])
                if at != 0 { ints_push(v.svc.w.warm.key, v.svc.w.warm.h.d[f2]) ; ints_push(v.svc.w.warm.at, at) }
            }
        }
    }
    v.svc.code.n = 0
    return good
}
