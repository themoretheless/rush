// TOML as JSON text, for rights.toml and rush.toml: tables, dotted and quoted keys, texts on one line, numbers, true and false, lists,
// tables on one line. No dates, no texts over several lines, no lists of tables: these files do not use them, and a clear refusal is
// better than a wrong right.

// Rows: 0 state (1 a table, 2 a value), 1 the table around + 1, 2 text: key, 3 text: value as JSON
struct Toml { b: Bytes, at: int, line: int, t: Rows, st: Store, bad: int }

fn toml_json(b: Bytes, mut o: Bytes, mut e: Bytes) -> bool {
    mut m = Toml { b: bytes_new(b.n + 1), at: 0, line: 1, t: tb_new(4), st: store_new(4096), bad: 0 }
    put_slice(m.b, b.d, 0, b.n)
    mut here = 0
    tb_row(m.t, 1)
    while true {
        toml_space(m, true)
        if m.at >= m.b.n { break }
        if m.t.n > 20000 { put_str(e, "the file is too large") ; return false }
        if m.b.d[m.at] == 91 {
            m.at += 1
            if toml_c(m) == 91 { return toml_why(m, "lists of tables ([[name]]) are not known here", e) }
            here = toml_path(m, 0)
            if here < 0 || toml_c(m) != 93 { return toml_why(m, "the head of a table is [name] or [\"/path\"]", e) }
            m.at += 1
        } else {
            if !toml_pair(m, here) { return toml_why(m, "a line is `key = value`; texts stand in double quotes", e) }
        }
        toml_space(m, false)
        if m.at < m.b.n && toml_c(m) != 10 { return toml_why(m, "there is something behind the value", e) }
    }
    toml_put(m, 0, o)
    return true
}

fn toml_why(m: Toml, s: str, mut e: Bytes) -> bool { put_str(e, "line ") ; put_int(e, m.line) ; put_str(e, ": ") ; put_str(e, s) ; return false }
fn toml_c(m: Toml) -> int { if m.at >= m.b.n { return 0 } ; return m.b.d[m.at] }

// Over blanks and comments; lines: over line ends as well
fn toml_space(mut m: Toml, lines: bool) {
    while m.at < m.b.n {
        let c = m.b.d[m.at]
        if c == 35 { while m.at < m.b.n && m.b.d[m.at] != 10 { m.at += 1 } ; continue }
        if c == 10 && !lines { return }
        if c == 10 { m.line += 1 }
        if c != 32 && c != 9 && c != 13 && c != 10 { return }
        m.at += 1
    }
}

// One part of a key: a word, or a text in quotes
fn toml_key(mut m: Toml, mut o: Bytes) -> bool {
    toml_space(m, false)
    let c = toml_c(m)
    if c == 34 || c == 39 { return toml_text(m, o) }
    while m.at < m.b.n && (word_sign(m.b.d[m.at]) || m.b.d[m.at] == 45) { put(o, m.b.d[m.at]) ; m.at += 1 }
    return o.n > 0
}

// The table inside of `around` with this key, made if it is missing. -1: there is a value with this name
fn toml_table(mut m: Toml, around: int, key: Bytes) -> int {
    for r in irange(0, m.t.n) {
        if tb(m.t, r, 1) == around + 1 { if st_is(m.st, tb(m.t, r, 2), key) { if tb(m.t, r, 0) == 1 { return r } ; return 0 - 1 } }
    }
    let r = tb_row(m.t, 1)
    tb_set(m.t, r, 1, around + 1)
    tb_set(m.t, r, 2, st_of(m.st, key))
    return r
}

// a.b."c d": the table with this path
fn toml_path(mut m: Toml, from: int) -> int {
    mut here = from
    while true {
        mut k = bytes_new(32)
        if !toml_key(m, k) { return 0 - 1 }
        here = toml_table(m, here, k)
        toml_space(m, false)
        if here < 0 || toml_c(m) != 46 { return here }
        m.at += 1
    }
    return here
}

fn toml_pair(mut m: Toml, table: int) -> bool {
    mut here = table
    mut k = bytes_new(32)
    if !toml_key(m, k) { return false }
    toml_space(m, false)
    while toml_c(m) == 46 {
        here = toml_table(m, here, k)
        if here < 0 { return false }
        m.at += 1
        k.n = 0
        if !toml_key(m, k) { return false }
        toml_space(m, false)
    }
    if toml_c(m) != 61 { return false }
    m.at += 1
    for r in irange(0, m.t.n) { if tb(m.t, r, 1) == here + 1 { if st_is(m.st, tb(m.t, r, 2), k) { return false } } }
    mut o = bytes_new(64)
    if !toml_value(m, o, 0) { return false }
    let r = tb_row(m.t, 2)
    tb_set(m.t, r, 1, here + 1)
    tb_set(m.t, r, 2, st_of(m.st, k))
    tb_set(m.t, r, 3, st_of(m.st, o))
    return true
}

// A text; the place stands behind it. \ is understood in double quotes
fn toml_text(mut m: Toml, mut o: Bytes) -> bool {
    let q = toml_c(m)
    m.at += 1
    if toml_c(m) == q { m.at += 1 ; return toml_c(m) != q }
    while m.at < m.b.n {
        let c = m.b.d[m.at]
        m.at += 1
        if c == q { return true }
        if c == 10 { return false }
        if c == 92 && q == 34 {
            let x = toml_c(m)
            m.at += 1
            if x == 110 { put(o, 10) }
            if x == 116 { put(o, 9) }
            if x == 34 || x == 92 { put(o, x) }
            if x != 110 && x != 116 && x != 34 && x != 92 { return false }
        } else { put(o, c) }
    }
    return false
}

fn toml_value(mut m: Toml, mut o: Bytes, depth: int) -> bool {
    toml_space(m, false)
    let c = toml_c(m)
    if depth > 20 { return false }
    if c == 34 || c == 39 {
        mut t = bytes_new(64)
        if !toml_text(m, t) { return false }
        j_all(o, t)
        return true
    }
    if c == 91 || c == 123 {
        m.at += 1
        if c == 91 { j_arr(o) } else { j_obj(o) }
        while true {
            toml_space(m, true)
            if toml_c(m) == c + 2 { m.at += 1 ; break }
            if c == 123 {
                mut k = bytes_new(32)
                if !toml_key(m, k) { return false }
                toml_space(m, false)
                if toml_c(m) != 61 { return false }
                m.at += 1
                j_sep(o)
                j_quote(o, k.d, 0, k.n)
                put(o, 58)
            }
            if !toml_value(m, o, depth + 1) { return false }
            toml_space(m, true)
            if toml_c(m) == 44 { m.at += 1 } else { if toml_c(m) != c + 2 { return false } }
        }
        if c == 91 { j_shut(o) } else { j_end(o) }
        return true
    }
    let from = m.at
    while m.at < m.b.n && (word_sign(m.b.d[m.at]) || m.b.d[m.at] == 45 || m.b.d[m.at] == 43 || m.b.d[m.at] == 46) { m.at += 1 }
    if m.at == from { return false }
    if run_is(m.b.d, from, m.at, "true") && m.at - from == 4 { j_bool(o, true) ; return true }
    if run_is(m.b.d, from, m.at, "false") && m.at - from == 5 { j_bool(o, false) ; return true }
    // A number in the common part of both languages
    mut digits = 0
    for i in irange(from, m.at) {
        let d = m.b.d[i]
        if is_num(d) { digits += 1 } else { if d != 95 && d != 46 && !(d == 45 && i == from) { return false } }
    }
    if digits == 0 || (m.b.d[from] == 48 && m.at - from > 1 && m.b.d[from + 1] != 46) { return false }
    j_sep(o)
    for i in irange(from, m.at) { if m.b.d[i] != 95 { put(o, m.b.d[i]) } }
    return true
}

fn toml_put(m: Toml, table: int, mut o: Bytes) {
    j_obj(o)
    for r in irange(0, m.t.n) {
        if tb(m.t, r, 1) == table + 1 {
            mut k = bytes_new(32)
            st_get(m.st, tb(m.t, r, 2), k)
            j_sep(o)
            j_quote(o, k.d, 0, k.n)
            put(o, 58)
            if tb(m.t, r, 0) == 1 { toml_put(m, r, o) } else { st_get(m.st, tb(m.t, r, 3), o) }
        }
    }
    j_end(o)
}
