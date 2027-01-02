// What the toolchain knows about the library before the library itself can be asked: an index over the declarations of spec/api and
// agent/dev.rush, with the other names from aliases.txt. Search and rush://std/MODULE answer from it.
//
// The form of these files: `// module NAME: layer N, effect ...` begins a module; a declaration stands on one line, several of them are
// two spaces apart; `// text` behind it is its documentation; types, impls and traits may have a body in braces.

// it: rows of KN_COLS numbers, one for each declaration; mod: rows of name, end of name, end of the heading, end of the module, its
// words from agent/words.txt (from, to in `alias`)
struct Known { text: Bytes, it: Ints, mod: Ints, alias: Bytes, head: Ints }
fn KN_WIDE() -> int { return 6 }      // numbers in a row of mod

fn KN_AT() -> int { return 0 }        // the declaration: where it begins and ends
fn KN_NAME() -> int { return 2 }      // its name, from and to
fn KN_OWN() -> int { return 4 }       // the type or trait it belongs to, from and to; equal = none
fn KN_DOC() -> int { return 6 }       // one line of documentation, from and to
fn KN_MOD() -> int { return 8 }       // row of the module
fn KN_KIND() -> int { return 9 }      // 1 function, 2 type, 3 constant; + 16: the owner is a kind of types (Num, Int, Float)
fn KN_OTHER() -> int { return 10 }    // other names in `alias`, from and to
fn KN_NEXT() -> int { return 12 }     // the next declaration with this hash of the name + 1
fn KN_HEAD() -> int { return 13 }     // the header of the impl or trait around it, from and to
fn KN_WORDS() -> int { return 15 }    // the words of its type, from and to in `alias`
fn KN_HINTS() -> int { return 17 }    // search terms for this declaration, never spellings accepted by the compiler
fn KN_COLS() -> int { return 19 }

fn known_new() -> Known {
    mut h = ints_new(1024)
    ints_fill(h, 1024, 0)
    return Known { text: bytes_new(65536), it: ints_new(4096), mod: ints_new(256), alias: bytes_new(1024), head: h }
}
fn kn_count(k: Known) -> int { return k.it.n / KN_COLS() }
fn kn(k: Known, i: int, col: int) -> int { return k.it.d[i * KN_COLS() + col] }
fn kn_is(k: Known, at: int, to: int, s: str) -> bool { return to - at == len(s) && run_is(k.text.d, at, to, s) }

// ---- reading -----------------------------------------------------------------------------------------------
// Adds a file. Every file begins a new row of modules, so what stands in front of the first heading belongs to `core`
fn known_add(mut k: Known, file: Bytes) {
    let at = k.text.n
    put_slice(k.text, file.d, 0, file.n)
    put(k.text, 10)
    kn_items(k, at, k.text.n, 0, 0, 0)
    if k.mod.n > 0 { k.mod.d[k.mod.n - KN_WIDE() + 3] = k.text.n }
}

fn kn_line_end(k: Known, at: int, to: int) -> int {
    mut z = at
    while z < to && k.text.d[z] != 10 { z += 1 }
    return z
}

// The end of a text with balanced brackets that begins at `at`: in front of the character `until`, of a line end or a comment
fn kn_span(k: Known, at: int, to: int, until: int) -> int {
    mut depth = 0
    mut quote = false
    for i in irange(at, to) {
        let c = k.text.d[i]
        if c == 34 { quote = !quote }
        if !quote {
            if depth == 0 && (c == until || c == 10 || (c == 47 && k.text.d[i + 1] == 47)) { return i }
            // Two functions on one line are two spaces apart
            if depth == 0 && c == 32 && run_is(k.text.d, i, to, "  fn ") { return i }
            if c == 40 || c == 91 || c == 123 { depth += 1 }
            if c == 41 || c == 93 || c == 125 { if depth == 0 { return i } ; depth -= 1 }
        }
    }
    return to
}

// The brace that closes the one at `at`
fn kn_close(k: Known, at: int, to: int) -> int {
    mut depth = 0
    mut quote = false
    mut i = at
    while i < to {
        let c = k.text.d[i]
        if c == 10 { quote = false }
        if !quote && c == 47 && k.text.d[i + 1] == 47 { i = kn_line_end(k, i, to) ; continue }
        if c == 34 { quote = !quote }
        if !quote {
            if c == 123 { depth += 1 }
            if c == 125 { depth -= 1 ; if depth == 0 { return i } }
        }
        i += 1
    }
    return to
}

fn kn_word_end(k: Known, at: int, to: int) -> int {
    mut z = at
    while z < to && word_sign(k.text.d[z]) { z += 1 }
    return z
}

fn kn_push(mut k: Known, at: int, end: int, name: int, name_to: int, own: int, own_to: int, kind: int) {
    mut to = end
    while to > at && k.text.d[to - 1] <= 32 { to -= 1 }
    let i = kn_count(k)
    ints_push(k.it, at) ; ints_push(k.it, to)
    ints_push(k.it, name) ; ints_push(k.it, name_to)
    ints_push(k.it, own) ; ints_push(k.it, own_to)
    ints_push(k.it, 0) ; ints_push(k.it, 0)
    ints_push(k.it, k.mod.n / KN_WIDE() - 1)
    ints_push(k.it, kind)
    ints_push(k.it, 0) ; ints_push(k.it, 0)
    let h = hash_bytes(k.text.d, name, name_to - name, 31) & 1023
    ints_push(k.it, k.head.d[h])
    for z in irange(KN_HEAD(), KN_COLS()) { ints_push(k.it, 0) }
    k.head.d[h] = i + 1
}

// What was read since `first` stands in the impl or trait whose header is at..to
fn kn_headed(mut k: Known, first: int, at: int, to: int) {
    for i in irange(first, kn_count(k)) { k.it.d[i * KN_COLS() + KN_HEAD()] = at ; k.it.d[i * KN_COLS() + KN_HEAD() + 1] = to }
}

// Reads the declarations between at and to; own: the type they belong to; kind: 16 when that is a kind of types
fn kn_items(mut k: Known, at: int, to: int, own: int, own_to: int, kind: int) {
    mut i = at
    mut first = kn_count(k)
    // A comment on a line of its own that begins with the name of the next declaration
    mut above = 0
    mut above_to = 0
    mut seen = first
    while i < to {
        if above > 0 && kn_count(k) > seen {
            let n = kn(k, seen, KN_NAME() + 1) - kn(k, seen, KN_NAME())
            if kn(k, seen, KN_DOC() + 1) == 0 && above + n < above_to { if same_run(k.text.d, above, k.text.d, kn(k, seen, KN_NAME()), n) { k.it.d[seen * KN_COLS() + KN_DOC()] = above ; k.it.d[seen * KN_COLS() + KN_DOC() + 1] = above_to } }
            above = 0
        }
        seen = kn_count(k)
        let c = k.text.d[i]
        if c == 10 { first = kn_count(k) }
        if c <= 32 { i += 1 ; continue }
        if c == 47 && k.text.d[i + 1] == 47 {
            let e = kn_line_end(k, i, to)
            if own_to == 0 && run_is(k.text.d, i, e, "// module ") { kn_module(k, i + 10, e) }
            // Behind declarations: it belongs to all of this line, or to those that it names
            if first == kn_count(k) && !run_is(k.text.d, i, e, "// module ") { above = i + 3 ; above_to = e }
            kn_doc(k, first, i + 3, e)
            i = e
            continue
        }
        let w = kn_word_end(k, i, to)
        if k.mod.n == 0 { let line = kn_line_end(k, at, i) ; kn_module(k, line, line) }
        if kn_is(k, i, w, "impl") { i = kn_impl(k, i, to) ; if kn_lines(k, i, to) { first = kn_count(k) } ; continue }
        let name = w + 1
        let name_to = kn_word_end(k, name, to)
        if kn_is(k, i, w, "fn") {
            let e = kn_span(k, i, to, 0)
            kn_push(k, i, e, name, name_to, own, own_to, 1 + kind)
            i = max2(e, i + 1)
            continue
        }
        if kn_is(k, i, w, "const") || kn_is(k, i, w, "type") {
            let e = kn_span(k, i, to, 0)
            kn_push(k, i, e, name, name_to, own, own_to, 3 - b2i(k.text.d[i] == 116))
            i = max2(e, i + 1)
            continue
        }
        if kn_is(k, i, w, "struct") || kn_is(k, i, w, "enum") || kn_is(k, i, w, "trait") { i = kn_type(k, i, name, name_to, to) ; if kn_lines(k, i, to) { first = kn_count(k) } ; continue }
        // Something else: the rest of the line says nothing to us
        i = max2(kn_line_end(k, i, to), i + 1)
    }
}

// `gelu: exact; silu: ...` or `gelu with ...` behind several functions: each gets its own part, the others what stands in front of the first
fn kn_doc(mut k: Known, first: int, at: int, e: int) {
    let last = kn_count(k)
    mut whose = 0 - 1
    mut from = at
    mut p = at
    while p <= e {
        let begins = p == at || (p > at + 1 && p < e && k.text.d[p - 1] == 32 && k.text.d[p - 2] == 59)
        mut next = 0 - 1
        if p < e && begins && last - first > 1 {
            let z = kn_word_end(k, p, e)
            if z > p && z < e && (k.text.d[z] == 58 || (k.text.d[z] == 32 && p == at)) {
                for n in irange(first, last) { if kn(k, n, KN_NAME() + 1) - kn(k, n, KN_NAME()) == z - p { if same_run(k.text.d, kn(k, n, KN_NAME()), k.text.d, p, z - p) { next = n } } }
            }
        }
        if p == e || next >= 0 {
            mut to = p
            while to > from && (k.text.d[to - 1] == 32 || k.text.d[to - 1] == 59) { to -= 1 }
            if to > from {
                for n2 in irange(first, last) {
                    if (whose < 0 || whose == n2) && kn(k, n2, KN_DOC() + 1) == 0 { k.it.d[n2 * KN_COLS() + KN_DOC()] = from ; k.it.d[n2 * KN_COLS() + KN_DOC() + 1] = to }
                }
            }
            whose = next
            from = p
        }
        p += 1
    }
}

// Did the declaration that ends at i take more than one line? Then its closing brace stands alone
fn kn_lines(k: Known, i: int, to: int) -> bool {
    if i < 2 || i > to { return false }
    mut b = i - 1
    while b > 0 && k.text.d[b] != 10 { if k.text.d[b] != 125 && k.text.d[b] > 32 { return false } ; b -= 1 }
    return true
}

fn kn_module(mut k: Known, at: int, e: int) {
    let last = k.mod.n - KN_WIDE() + 3
    if k.mod.n > 0 { k.mod.d[last] = min2(k.mod.d[last], at - 10) }
    mut z = at
    while z < e && (word_sign(k.text.d[z]) || k.text.d[z] == 46) { z += 1 }
    ints_push(k.mod, at) ; ints_push(k.mod, z) ; ints_push(k.mod, e) ; ints_push(k.mod, k.text.n)
    ints_push(k.mod, 0) ; ints_push(k.mod, 0)
}

// struct NAME ..., enum NAME ..., trait NAME { functions }
fn kn_type(mut k: Known, i: int, name: int, name_to: int, to: int) -> int {
    let brace = kn_span(k, i, to, 123)
    if brace >= to || k.text.d[brace] != 123 { kn_push(k, i, brace, name, name_to, 0, 0, 2) ; return max2(brace, i + 1) }
    let e = min2(kn_close(k, brace, to) + 1, to)
    let trait_ = k.text.d[i] == 116
    let one = kn_line_end(k, i, to) >= e
    if one || !trait_ { kn_push(k, i, e, name, name_to, 0, 0, 2) } else { kn_push(k, i, brace, name, name_to, 0, 0, 2) }
    if trait_ { let first = kn_count(k) ; kn_items(k, brace + 1, e - 1, name, name_to, 0) ; kn_headed(k, first, i, brace) }
    return e
}

// impl<T: Num> T { ... }, impl Trait for Type { ... }
fn kn_impl(mut k: Known, i: int, to: int) -> int {
    let brace = kn_span(k, i, to, 123)
    if brace >= to || k.text.d[brace] != 123 { return max2(brace, i + 4) }
    let e = min2(kn_close(k, brace, to) + 1, to)
    mut p = i + 4
    mut bound = 0
    mut bound_to = 0
    if k.text.d[p] == 60 {
        mut depth = 0
        while p < brace {
            if k.text.d[p] == 60 { depth += 1 }
            if k.text.d[p] == 62 { depth -= 1 ; if depth == 0 { break } }
            if depth == 1 && bound == 0 && k.text.d[p] == 58 { bound = p + 2 ; bound_to = kn_word_end(k, p + 2, brace) }
            p += 1
        }
        p += 1
    }
    for q in irange(p, brace) { if run_is(k.text.d, q, brace, " for ") { p = q + 5 ; bound = 0 } }
    while p < brace && k.text.d[p] <= 32 { p += 1 }
    mut z = kn_word_end(k, p, brace)
    if z == p { while z < brace && k.text.d[z] > 32 { z += 1 } }
    // `impl<T: Num> T`: the functions of every number
    let every = bound > 0 && z - p == 1 && k.text.d[p] == k.text.d[i + 5]
    let first = kn_count(k)
    if every { kn_items(k, brace + 1, e - 1, bound, bound_to, 16) } else { kn_items(k, brace + 1, e - 1, p, z, 0) }
    kn_headed(k, first, i, brace)
    return e
}

// The other names: `OWNER.NAME: other other`, a line for each function
fn known_alias(mut k: Known, file: Bytes) {
    let base = k.alias.n
    put_slice(k.alias, file.d, 0, file.n)
    put(k.alias, 10)
    mut from = base
    for i in irange(base, k.alias.n) {
        if k.alias.d[i] == 10 {
            if i > from && k.alias.d[from] != 35 { kn_alias_line(k, from, i, KN_OTHER()) }
            from = i + 1
        }
    }
}

fn kn_alias_line(mut k: Known, from: int, to: int, col: int) {
    mut dot = from
    while dot < to && k.alias.d[dot] != 46 { dot += 1 }
    mut colon = dot
    while colon < to && k.alias.d[colon] != 58 { colon += 1 }
    if colon >= to { mut type_ends = from ; while type_ends < to && k.alias.d[type_ends] != 58 { type_ends += 1 } ; if type_ends < to { kn_alias_type(k, from, type_ends, to) } ; return }
    let n = colon - dot - 1
    let h = hash_bytes(k.alias.d, dot + 1, n, 31) & 1023
    mut i = k.head.d[h] - 1
    while i >= 0 {
        let at = kn(k, i, KN_NAME())
        if kn(k, i, KN_NAME() + 1) - at == n && same_run(k.text.d, at, k.alias.d, dot + 1, n) {
            if kn_owner_is(k, i, k.alias, from, dot) {
                k.it.d[i * KN_COLS() + col] = colon + 1
                k.it.d[i * KN_COLS() + col + 1] = to
            }
        }
        i = kn(k, i, KN_NEXT()) - 1
    }
}

// `Type: Other`
fn kn_alias_type(mut k: Known, from: int, colon: int, to: int) {
    let n = colon - from
    mut i = k.head.d[hash_bytes(k.alias.d, from, n, 31) & 1023] - 1
    while i >= 0 {
        let at = kn(k, i, KN_NAME())
        if (kn(k, i, KN_KIND()) & 15) == 2 && kn(k, i, KN_NAME() + 1) - at == n {
            if same_run(k.text.d, at, k.alias.d, from, n) { k.it.d[i * KN_COLS() + KN_OTHER()] = colon + 1 ; k.it.d[i * KN_COLS() + KN_OTHER() + 1] = to }
        }
        i = kn(k, i, KN_NEXT()) - 1
    }
}

// Words of modules and types: `NAME: word word`. A dotted key names one declaration instead.
fn known_words(mut k: Known, file: Bytes) {
    let base = k.alias.n
    put_slice(k.alias, file.d, 0, file.n)
    put(k.alias, 10)
    mut from = base
    for i in irange(base, k.alias.n) {
        if k.alias.d[i] == 10 {
            mut c = from
            while c < i && word_sign(k.alias.d[c]) { c += 1 }
            if c > from && k.alias.d[c] == 46 { kn_alias_line(k, from, i, KN_HINTS()) }
            if c > from && k.alias.d[c] == 58 {
                for m in irange(0, k.mod.n / KN_WIDE()) {
                    if kn_module_is(k, m, k.alias, from, c) { k.mod.d[m * KN_WIDE() + 4] = c + 1 ; k.mod.d[m * KN_WIDE() + 5] = i }
                }
                for n in irange(0, kn_count(k)) {
                    mut a = kn(k, n, KN_OWN())
                    mut z = kn(k, n, KN_OWN() + 1)
                    if z == a && kn(k, n, KN_KIND()) == 2 { a = kn(k, n, KN_NAME()) ; z = kn(k, n, KN_NAME() + 1) }
                    if z - a == c - from { if same_run(k.text.d, a, k.alias.d, from, c - from) { k.it.d[n * KN_COLS() + KN_WORDS()] = c + 1 ; k.it.d[n * KN_COLS() + KN_WORDS() + 1] = i } }
                }
            }
            from = i + 1
        }
    }
}

// Is this the type of the declaration, or its module when it has no type? `[]` means a run
fn kn_owner_is(k: Known, i: int, d: Bytes, at: int, to: int) -> bool {
    let a = kn(k, i, KN_OWN())
    let z = kn(k, i, KN_OWN() + 1)
    if z == a { return kn_module_is(k, kn(k, i, KN_MOD()), d, at, to) }
    if to - at == 2 && d.d[at] == 91 && d.d[at + 1] == 93 { return k.text.d[a] == 91 }
    if z - a != to - at { return false }
    return kn_same(k, a, d, at, to - at)
}
fn kn_module_is(k: Known, m: int, d: Bytes, at: int, to: int) -> bool {
    let a = k.mod.d[m * KN_WIDE()]
    if k.mod.d[m * KN_WIDE() + 1] - a != to - at { return false }
    return kn_same(k, a, d, at, to - at)
}
// The same letters, small or large
fn kn_same(k: Known, a: int, d: Bytes, at: int, n: int) -> bool {
    if n <= 0 { return false }
    for i in irange(0, n) { if low(k.text.d[a + i]) != low(d.d[at + i]) { return false } }
    return true
}

// ---- texts --------------------------------------------------------------------------------------------------------
// fs.read_text, image.Image.blit, Option.map. What is known everywhere has no module in front
fn put_known_name(k: Known, i: int, mut o: Bytes) {
    let m = kn(k, i, KN_MOD())
    let a = k.mod.d[m * KN_WIDE()]
    if k.mod.d[m * KN_WIDE() + 1] > a && !kn_is(k, a, k.mod.d[m * KN_WIDE() + 1], "core") { put_slice(o, k.text.d, a, k.mod.d[m * KN_WIDE() + 1] - a) ; put(o, 46) }
    let w = kn(k, i, KN_OWN())
    if kn(k, i, KN_OWN() + 1) > w { put_slice(o, k.text.d, w, kn(k, i, KN_OWN() + 1) - w) ; put(o, 46) }
    put_slice(o, k.text.d, kn(k, i, KN_NAME()), kn(k, i, KN_NAME() + 1) - kn(k, i, KN_NAME()))
}

fn put_known_sig(k: Known, i: int, mut o: Bytes) {
    let w = kn(k, i, KN_OWN())
    if kn(k, i, KN_OWN() + 1) > w {
        if kn(k, i, KN_KIND()) >= 16 { put_str(o, "every ") }
        put_slice(o, k.text.d, w, kn(k, i, KN_OWN() + 1) - w)
        put_str(o, ": ")
    }
    mut space = false
    for p in irange(kn(k, i, KN_AT()), kn(k, i, KN_AT() + 1)) {
        let c = k.text.d[p]
        if c <= 32 { space = true } else {
            if space { put(o, 32) }
            space = false
            put(o, c)
        }
    }
}

// Its line of documentation and what the module does outside
fn put_known_doc(k: Known, i: int, mut o: Bytes) {
    let a = kn(k, i, KN_DOC())
    if kn(k, i, KN_DOC() + 1) > a { put_slice(o, k.text.d, a, kn(k, i, KN_DOC() + 1) - a) }
    let m = kn(k, i, KN_MOD())
    if k.mod.d[m * KN_WIDE() + 2] <= k.mod.d[m * KN_WIDE() + 1] { return }
    for p in irange(k.mod.d[m * KN_WIDE() + 1], k.mod.d[m * KN_WIDE() + 2]) {
        if run_is(k.text.d, p, k.mod.d[m * KN_WIDE() + 2], ", effect") {
            mut z = p + 2
            while z < k.mod.d[m * KN_WIDE() + 2] && !run_is(k.text.d, z, k.mod.d[m * KN_WIDE() + 2], ". ") && k.text.d[z] != 59 { z += 1 }
            if o.n > 0 { put(o, 32) }
            put(o, 91)
            put_slice(o, k.text.d, p + 2, z - p - 2)
            put(o, 93)
            return
        }
    }
}

// The declarations of a module as they are written; without a name the list of all modules
fn put_known_module(k: Known, name: Bytes, mut o: Bytes) {
    for m in irange(0, k.mod.n / KN_WIDE()) {
        let a = k.mod.d[m * KN_WIDE()]
        if name.n == 0 {
            if k.mod.d[m * KN_WIDE() + 2] > k.mod.d[m * KN_WIDE() + 1] { put_slice(o, k.text.d, a, k.mod.d[m * KN_WIDE() + 2] - a) ; put(o, 10) }
        } else {
            if kn_module_is(k, m, name, 0, name.n) {
                put_str(o, "// module ")
                put_slice(o, k.text.d, a, k.mod.d[m * KN_WIDE() + 3] - a)
                while o.n > 0 && o.d[o.n - 1] == 10 { o.n -= 1 }
                put(o, 10)
            }
        }
    }
}

// ---- finding ------------------------------------------------------------------------------------------------------------
// A query may be a pasted call. Keep the path, including the receiver, but leave the arguments out of the search.
// Only rewrite name-shaped parts. A type like `([f32]) -> f32` and natural-language questions go through unchanged.
fn search_names(q: Bytes) -> Bytes {
    mut out = bytes_new(q.n + 1)
    mut p = 0
    while p < q.n {
        let c = q.d[p]
        if c <= 32 || c == 124 { put(out, c) ; p += 1 ; continue }
        let start = out.n
        let from = p
        while p < q.n {
            let x = q.d[p]
            if word_sign(x) || x == 46 || x == 91 || x == 93 { put(out, x) ; p += 1 ; continue }
            if x == 58 && p + 1 < q.n && q.d[p + 1] == 58 { put(out, 46) ; p += 2 ; continue }
            if x == 33 && p + 1 < q.n && q.d[p + 1] == 40 { p += 1 ; continue }
            if p == from || (x != 60 && x != 40) { break }
            let close = if x == 60 { 62 } else { 41 }
            mut depth = 1
            mut quote = 0
            p += 1
            while p < q.n && depth > 0 {
                let ch = q.d[p]
                p += 1
                if quote != 0 {
                    if ch == 92 && p < q.n { p += 1 } else if ch == quote { quote = 0 }
                } else if ch == 34 || ch == 39 { quote = ch }
                else if ch == x { depth += 1 }
                else if ch == close { depth -= 1 }
            }
            if depth != 0 { out.n = start ; put_slice(out, q.d, from, q.n - from) ; return out }
            if x == 40 { break }
        }
        if p < q.n && (q.d[p] == 63 || q.d[p] == 33) { p += 1 }
        mut e = p
        while e < q.n && q.d[e] <= 32 { e += 1 }
        if out.n == start || (e < q.n && q.d[e] != 124) {
            out.n = start
            e = from
            while e < q.n && q.d[e] != 124 { e += 1 }
            put_slice(out, q.d, from, e - from)
        }
        p = e
    }
    return out
}

// readText, readtext and read_text. An exact spelling scores higher.
fn kn_compact(k: Known, at: int, size: int, q: Bytes, a: int, z: int) -> bool {
    mut p = a
    for i in irange(at, at + size) {
        if k.text.d[i] == 95 { continue }
        if p >= z || low(k.text.d[i]) != low(q.d[p]) { return false }
        p += 1
    }
    return p == z
}

// How well a declaration fits the part of a query between a and z; 0 = not at all. The scale is that of score_one
fn kn_score(k: Known, i: int, q: Bytes, a: int, last: int) -> int {
    if q.d[a] == 40 { return kn_fits(k, i, q, a, last) }
    mut z = last
    while z > a && !word_sign(q.d[z - 1]) { z -= 1 }
    mut many = false
    mut dot = a - 1
    for p in irange(a, z) {
        if q.d[p] <= 32 { many = true }
        if q.d[p] == 46 && !many { dot = p }
    }
    if q.d[a] == 91 && dot < a { return kn_fits(k, i, q, a, last) }
    if z <= a { return 0 }
    if many {
        // `read text` may be read_text
        mut one = bytes_new(z - a)
        for p in irange(a, z) { if q.d[p] <= 32 { put(one, 95) } else { put(one, q.d[p]) } }
        let name = kn(k, i, KN_NAME())
        if kn(k, i, KN_NAME() + 1) - name == one.n && kn_same(k, name, one, 0, one.n) { return 90 }
        if kn_other(k, i, one, 0, one.n) { return 88 }
        return kn_words(k, i, q, a, z)
    }
    // A name, perhaps with its type or module in front
    let at = kn(k, i, KN_NAME())
    let size = kn(k, i, KN_NAME() + 1) - at
    let n = z - dot - 1
    mut placed = dot < a
    if !placed { placed = kn_front_is(k, i, q, a, dot) }
    if kn_listed(k, kn(k, i, KN_HINTS()), kn(k, i, KN_HINTS() + 1), q, a, z) { return 96 }
    // Built-in types such as Map and List only have impl blocks in the index. `Map` asks for its methods, `map` for the function.
    let owner = kn(k, i, KN_OWN())
    if dot < a && kn(k, i, KN_KIND()) == 2 && size == n && same_run(k.text.d, at, q.d, a, n) { return 102 }
    if dot < a && kn(k, i, KN_OWN() + 1) - owner == n && same_run(k.text.d, owner, q.d, a, n) { return 101 }
    if size == n && kn_same(k, at, q, dot + 1, n) { if dot < a { return 100 } ; if placed { return 98 } ; return 40 }
    if kn_other(k, i, q, dot + 1, z) { if placed { return 95 } ; return 38 }
    if size > n && n >= 3 && kn_compact(k, at, size, q, dot + 1, z) { if placed { return 93 } ; return 37 }
    if !placed { return 0 }
    if n >= 2 && size > n && kn_same(k, at, q, dot + 1, n) { return 80 }
    // The name of a type or a module finds what is in it, behind the type itself
    if dot < a {
        let w = kn(k, i, KN_OWN())
        if kn(k, i, KN_OWN() + 1) - w == n && kn_same(k, w, q, a, n) { return 45 }
        if kn_module_is(k, kn(k, i, KN_MOD()), q, a, z) { return 44 }
        // HashMap finds Map and what it can do
        if kn_listed(k, kn(k, i, KN_WORDS()), kn(k, i, KN_WORDS() + 1), q, a, z) { if kn(k, i, KN_KIND()) == 2 { return 43 } ; return 42 }
        let m = kn(k, i, KN_MOD()) * KN_WIDE()
        if kn_listed(k, k.mod.d[m + 4], k.mod.d[m + 5], q, a, z) { return 30 }
    }
    if n < 3 { return 0 }
    for p in irange(at + 1, at + size - n + 1) { if kn_same(k, p, q, dot + 1, n) { return 60 } }
    return 0
}

// Does the text in front of the last dot name the type, the module, or module.Type?
fn kn_front_is(k: Known, i: int, q: Bytes, a: int, dot: int) -> bool {
    mut d = dot
    while d > a && q.d[d - 1] != 46 { d -= 1 }
    if d == a {
        if kn_owner_is(k, i, q, a, dot) || kn_module_is(k, kn(k, i, KN_MOD()), q, a, dot) { return true }
        if kn_listed(k, kn(k, i, KN_WORDS()), kn(k, i, KN_WORDS() + 1), q, a, dot) { return true }
        let m = kn(k, i, KN_MOD()) * KN_WIDE()
        if kn_listed(k, k.mod.d[m + 4], k.mod.d[m + 5], q, a, dot) { return true }
        if kn_is(k, kn(k, i, KN_OWN()), kn(k, i, KN_OWN() + 1), "[T]") {
            if q.d[a] == 91 && q.d[dot - 1] == 93 || dot - a == 4 && run_is(q.d, a, dot, "List") { return true }
        }
        // f32.sqrt, str.len: a kind of types stands for each of them
        return kn(k, i, KN_KIND()) >= 16 && (run_is(q.d, a, dot, "f32") || run_is(q.d, a, dot, "f64") || run_is(q.d, a, dot, "int") || run_is(q.d, a, dot, "u") || run_is(q.d, a, dot, "i"))
    }
    if kn_module_is(k, kn(k, i, KN_MOD()), q, a, dot) { return true }
    if d - a == 4 && run_is(q.d, a, d, "std.") { return kn_owner_is(k, i, q, d, dot) }
    return kn_owner_is(k, i, q, d, dot) && kn_module_is(k, kn(k, i, KN_MOD()), q, a, d - 1)
}

// Is it one of the other names?
fn kn_other(k: Known, i: int, q: Bytes, a: int, z: int) -> bool { return kn_listed(k, kn(k, i, KN_OTHER()), kn(k, i, KN_OTHER() + 1), q, a, z) }
fn kn_listed(k: Known, first: int, to: int, q: Bytes, a: int, z: int) -> bool {
    mut from = first
    while from < to {
        while from < to && k.alias.d[from] <= 32 { from += 1 }
        mut e = from
        while e < to && k.alias.d[e] > 32 { e += 1 }
        if e - from == z - a && e > from { if low_run(k.alias, from, q, a, z - a) { return true } }
        from = e
    }
    return false
}

// Several words: each counts by the place where it is found, and one of them has to be a name
fn kn_words(k: Known, i: int, q: Bytes, a: int, z: int) -> int {
    mut words = 0
    mut sum = 0
    mut best = 0
    mut all = true
    mut p = a
    while p < z {
        mut e = p
        while e < z && word_sign(q.d[e]) { e += 1 }
        if e > p {
            let s = kn_word(k, i, q, p, e)
            if s == 0 && !kn_small(q, p, e) { all = false }
            if s > 0 || !kn_small(q, p, e) { words += 1 }
            sum += s
            best = max2(best, s)
        }
        p = e + 1
    }
    if words == 0 || best < 16 { return 0 }
    // Who has all words comes before who has some, whatever these are worth
    if all { return 61 + min2(sum / words, 40) / 2 }
    return min2(sum / words, 40) * 3 / 2
}

// A word that says nothing by itself
fn kn_small(q: Bytes, p: int, e: int) -> bool {
    let n = e - p
    if n > 4 { return false }
    if n == 1 { return true }
    let list = " an as at by do in is it me my of on or to and can for get has how the use via with from into that this "
    for i in irange(0, len(list) - n - 1) {
        if list[i] == 32 && list[i + n + 1] == 32 {
            mut same = true
            for c in irange(0, n) { if low(q.d[p + c]) != list[i + 1 + c] { same = false } }
            if same { return true }
        }
    }
    return false
}

fn kn_word(k: Known, i: int, q: Bytes, p: int, e: int) -> int {
    let at = kn(k, i, KN_NAME())
    let to = kn(k, i, KN_NAME() + 1)
    let n = e - p
    if to - at == n && kn_same(k, at, q, p, n) { return 40 }
    // f64 is the type of what every Num has
    if kn(k, i, KN_KIND()) >= 16 && (run_is(q.d, p, e, "f32") || run_is(q.d, p, e, "f64") || run_is(q.d, p, e, "int") || run_is(q.d, p, e, "i32") || run_is(q.d, p, e, "u8")) { return 40 }
    if kn_other(k, i, q, p, e) { return 36 }
    // A part of the name between underlines, also without the s of a plural
    mut one = n
    if n > 3 && low(q.d[e - 1]) == 115 { one = n - 1 }
    for c in irange(at, to - one + 1) {
        if (c == at || k.text.d[c - 1] == 95) && kn_same(k, c, q, p, one) { return 24 }
    }
    let w = kn(k, i, KN_OWN())
    let size = kn(k, i, KN_OWN() + 1) - w
    if size >= one && size <= one + 3 && size > 0 { if kn_same(k, w, q, p, one) { return 18 } }
    if kn_listed(k, kn(k, i, KN_WORDS()), kn(k, i, KN_WORDS() + 1), q, p, e) { return 17 }
    if kn_module_is(k, kn(k, i, KN_MOD()), q, p, e) || kn_module_is(k, kn(k, i, KN_MOD()), q, p, p + one) { return 16 }
    let m = kn(k, i, KN_MOD()) * KN_WIDE()
    if kn_listed(k, k.mod.d[m + 4], k.mod.d[m + 5], q, p, e) { return 16 }
    if n < 3 { return 0 }
    for c in irange(kn(k, i, KN_DOC()), kn(k, i, KN_DOC() + 1) - one + 1) { if kn_same(k, c, q, p, one) { return 8 } }
    for c in irange(at, kn(k, i, KN_AT() + 1) - one + 1) { if kn_same(k, c, q, p, one) { return 5 } }
    return 0
}

// All declarations that fit; hits: score, -1, 0, number, as search_defs gives them. dev: only the functions of the toolchain
fn known_search(k: Known, query: Bytes, dev: bool, std: bool, mut hits: Ints) {
    for i in irange(0, kn_count(k)) {
        if (dev || std) && kn_dev(k, i) != dev { continue }
        mut best = 0
        mut from = 0
        for p in irange(0, query.n + 1) {
            mut ends = p == query.n
            if !ends { ends = query.d[p] == 124 }
            if ends {
                mut a = from
                mut z = p
                while a < z && query.d[a] <= 32 { a += 1 }
                while z > a && query.d[z - 1] <= 32 { z -= 1 }
                if z > a { best = max2(best, kn_score(k, i, query, a, z)) }
                from = p + 1
            }
        }
        if best > 0 {
            ints_push(hits, best * 8 + 1 + b2i((kn(k, i, KN_KIND()) & 15) == 1))
            ints_push(hits, 0 - 1)
            ints_push(hits, 0)
            ints_push(hits, i)
        }
    }
}
fn kn_dev(k: Known, i: int) -> bool {
    let m = kn(k, i, KN_MOD())
    let a = k.mod.d[m * KN_WIDE()]
    let z = k.mod.d[m * KN_WIDE() + 1]
    return kn_is(k, a, z, "dev") || run_is(k.text.d, a, z, "dev.")
}

// ---- finding by type ---------------------------------------------------------------------------------------------------------
// `([f32], int) -> f32`: the query is a type without unknowns; names in the <...> of the function or of its impl stand for any type.
// The receiver counts as the first parameter

// Cuts a text of types into signs: words, numbers, `->`, single characters. Rows of from, to
fn ty_cut(d: Bytes, at: int, to: int, mut o: Ints) {
    mut i = at
    while i < to {
        let c = d.d[i]
        mut z = i + 1
        if word_sign(c) { while z < to && word_sign(d.d[z]) { z += 1 } } else {
            if c == 45 && z < to { if d.d[z] == 62 { z += 1 } }
        }
        if c > 32 { ints_push(o, i) ; ints_push(o, z) }
        i = z
    }
}
fn ty_same(a: Bytes, x: Ints, i: int, b: Bytes, y: Ints, j: int) -> bool {
    let n = x.d[i * 2 + 1] - x.d[i * 2]
    if y.d[j * 2 + 1] - y.d[j * 2] != n { return false }
    return same_run(a.d, x.d[i * 2], b.d, y.d[j * 2], n)
}
fn ty_char(a: Bytes, x: Ints, i: int) -> int {
    if i < 0 || i * 2 >= x.n || x.d[i * 2 + 1] - x.d[i * 2] != 1 { return 0 }
    return a.d[x.d[i * 2]]
}

// The end of one type that begins at sign i: in front of a comma, a closing bracket or `!` on its level
fn ty_end(a: Bytes, x: Ints, i: int) -> int {
    mut depth = 0
    mut k = i
    while k * 2 < x.n {
        let c = ty_char(a, x, k)
        if depth == 0 && k > i && (c == 44 || c == 33 || c == 63 || c == 59) { return k }
        if c == 41 || c == 93 || c == 62 { if depth == 0 { return k } ; depth -= 1 }
        if c == 40 || c == 91 || c == 60 { depth += 1 }
        k += 1
    }
    return k
}

// The parameters of the declaration as types without names, then `->` and the result; `self` is the type of the impl
fn put_shape(k: Known, i: int, mut o: Bytes) {
    let to = kn(k, i, KN_AT() + 1)
    mut p = kn(k, i, KN_NAME() + 1)
    mut depth = 0
    while p < to && !(depth == 0 && k.text.d[p] == 40) {
        if k.text.d[p] == 60 { depth += 1 }
        if k.text.d[p] == 62 { depth -= 1 }
        p += 1
    }
    put(o, 40)
    p += 1
    depth = 0
    mut skip = true
    while p < to {
        let c = k.text.d[p]
        if depth == 0 && c == 41 { break }
        if skip {
            // `name:` or `mut self`
            let e = kn_word_end(k, p, to)
            if kn_is(k, p, e, "mut") { put_str(o, "mut ") ; p = e + 1 ; continue }
            if kn_is(k, p, e, "self") { put_owner_type(k, i, o) ; p = e ; skip = false ; continue }
            if k.text.d[e] == 58 { p = e + 2 ; skip = false ; continue }
            skip = false
        }
        if c == 40 || c == 91 || c == 60 { depth += 1 }
        if c == 41 || c == 93 || (c == 62 && k.text.d[p - 1] != 45) { depth -= 1 }
        // A default is no part of the type
        if depth == 0 && c == 61 { while p < to && !(depth == 0 && (k.text.d[p] == 44 || k.text.d[p] == 41)) { if k.text.d[p] == 40 || k.text.d[p] == 91 { depth += 1 } ; if k.text.d[p] == 41 || k.text.d[p] == 93 { depth -= 1 } ; p += 1 } ; continue }
        put(o, c)
        if depth == 0 && c == 44 { skip = true ; p += 1 ; while p < to && k.text.d[p] <= 32 { p += 1 } ; continue }
        p += 1
    }
    put_slice(o, k.text.d, p, to - p)
}

// The type an impl is for, as it is written
fn put_owner_type(k: Known, i: int, mut o: Bytes) {
    let z = kn(k, i, KN_HEAD() + 1)
    mut p = kn(k, i, KN_HEAD()) + 4
    mut depth = 0
    if k.text.d[p] == 60 {
        while p < z { if k.text.d[p] == 60 { depth += 1 } ; if k.text.d[p] == 62 { depth -= 1 } ; p += 1 ; if depth == 0 { break } }
    }
    for q in irange(p, z) { if run_is(k.text.d, q, z, " for ") { p = q + 5 } }
    while p < z && k.text.d[p] <= 32 { p += 1 }
    mut e = z
    while e > p && k.text.d[e - 1] <= 32 { e -= 1 }
    put_slice(o, k.text.d, p, e - p)
}

// Is this word one of the unknowns in <...> behind the name of the function or of its impl? 0 no, 1 any type, 2 a number (Num), 3 Int, 4 Float
fn ty_unknown(k: Known, i: int, a: Bytes, from: int, to: int) -> int {
    for part in irange(0, 2) {
        mut p = kn(k, i, KN_NAME() + 1)
        mut z = kn(k, i, KN_AT() + 1)
        if part == 1 { p = kn(k, i, KN_HEAD()) + 4 ; z = kn(k, i, KN_HEAD() + 1) }
        if p >= z || k.text.d[p] != 60 { continue }
        mut depth = 0
        mut fresh = true
        while p < z {
            let c = k.text.d[p]
            if c == 60 { depth += 1 }
            if c == 62 { depth -= 1 ; if depth == 0 { break } }
            if depth == 1 && fresh && word_sign(c) {
                let e = kn_word_end(k, p, z)
                if e - p == to - from {
                    if same_run(k.text.d, p, a.d, from, to - from) {
                        if run_is(k.text.d, e, z, ": Num") { return 2 }
                        if run_is(k.text.d, e, z, ": Int") { return 3 }
                        if run_is(k.text.d, e, z, ": Float") { return 4 }
                        return 1
                    }
                }
                fresh = false
                p = e
                continue
            }
            if depth == 1 && c == 44 { fresh = true }
            p += 1
        }
    }
    return 0
}

// Is this word a number of the kind?
fn ty_number(d: Bytes, at: int, to: int, kind: int) -> bool {
    let real = run_is(d.d, at, to, "f32") || run_is(d.d, at, to, "f64")
    if real { return kind != 3 && to - at == 3 }
    if kind == 4 { return false }
    if run_is(d.d, at, to, "int") { return to - at == 3 }
    if to - at > 3 || (d.d[at] != 105 && d.d[at] != 117) { return false }
    if to - at == 2 { return d.d[at + 1] == 56 }
    return run_is(d.d, at + 1, to, "16") || run_is(d.d, at + 1, to, "32") || run_is(d.d, at + 1, to, "64")
}

// spec/api/0-core.rush writes e.g. dot as ([T], [T]) -> Total<T>. Match a concrete result only after T has been bound.
fn ty_total(s: Bytes, x: Ints, p: int, q: Bytes, y: Ints, r: int, b: Ints) -> bool {
    if ty_char(s, x, p + 1) != 60 || ty_char(s, x, p + 3) != 62 { return false }
    let mean = run_is(s.d, x.d[p * 2], x.d[p * 2 + 1], "Mean")
    if !mean && !run_is(s.d, x.d[p * 2], x.d[p * 2 + 1], "Total") { return false }
    for u in irange(0, b.n / 3) {
        let t = b.d[u * 3 + 1]
        if b.d[u * 3 + 2] != t + 1 || !ty_same(s, x, b.d[u * 3], s, x, p + 2) { continue }
        let at = y.d[t * 2]
        let end = y.d[t * 2 + 1]
        let a = y.d[r * 2]
        let z = y.d[r * 2 + 1]
        if (end - at == 3 && run_is(q.d, at, end, "f16")) || (end - at == 4 && run_is(q.d, at, end, "bf16")) { return z - a == 3 && run_is(q.d, a, z, "f32") }
        if !ty_number(q, at, end, 2) { return false }
        if ty_number(q, at, end, 3) {
            if mean { return z - a == 3 && run_is(q.d, a, z, "f64") }
            if !run_is(q.d, at, end, "int") && !run_is(q.d, at + 1, end, "64") { return z - a == 3 && run_is(q.d, a, z, "int") }
        }
        return ty_same(q, y, t, q, y, r)
    }
    return false
}

fn kn_fits(k: Known, i: int, q: Bytes, a: int, z: int) -> int {
    if (kn(k, i, KN_KIND()) & 15) != 1 { return 0 }
    mut s = bytes_new(256)
    put_shape(k, i, s)
    mut x = ints_new(64)
    mut y = ints_new(64)
    ty_cut(s, 0, s.n, x)
    ty_cut(q, a, z, y)
    // What an unknown stands for: its sign in x, then where that type begins and ends in y
    mut b = ints_new(16)
    mut p = 0
    mut r = 0
    mut exact = 50
    while p * 2 < x.n && r * 2 < y.n {
        if ty_same(s, x, p, q, y, r) { p += 1 ; r += 1 ; continue }
        if ty_total(s, x, p, q, y, r, b) { p += 4 ; r += 1 ; continue }
        // `mut` of a parameter may be left out in the query
        if x.d[p * 2 + 1] - x.d[p * 2] == 3 { if run_is(s.d, x.d[p * 2], s.n, "mut") { p += 1 ; exact = 46 ; continue } }
        let kind = ty_unknown(k, i, s, x.d[p * 2], x.d[p * 2 + 1])
        if kind == 0 { return ty_rest(s, x, p, q, y, r, exact) }
        let e = ty_end(q, y, r)
        if e == r { return 0 }
        if kind > 1 { if e - r != 1 || !ty_number(q, y.d[r * 2], y.d[r * 2 + 1], kind) { return 0 } }
        for u in irange(0, b.n / 3) {
            if ty_same(s, x, b.d[u * 3], s, x, p) {
                if b.d[u * 3 + 2] - b.d[u * 3 + 1] != e - r { return 0 }
                for c in irange(0, e - r) { if !ty_same(q, y, b.d[u * 3 + 1] + c, q, y, r + c) { return 0 } }
            }
        }
        ints_push(b, p) ; ints_push(b, r) ; ints_push(b, e)
        exact = min2(exact, 44)
        p += 1
        r = e
    }
    return ty_rest(s, x, p, q, y, r, exact)
}

// Both must be at their end; an error that the query does not name is no difference
fn ty_rest(s: Bytes, x: Ints, p: int, q: Bytes, y: Ints, r: int, exact: int) -> int {
    if r * 2 < y.n { return 0 }
    if p * 2 >= x.n { return exact }
    if ty_char(s, x, p) == 33 { return exact - 4 }
    // The query ends behind the parameters: the result is open
    if ty_char(q, y, r - 1) == 41 && x.d[p * 2 + 1] - x.d[p * 2] == 2 { return exact - 6 }
    return 0
}
