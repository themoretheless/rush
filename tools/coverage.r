// Which public functions no test reaches: neither named in a test nor called,
// through any number of functions, by one that is.
//
//   rush --io tools/coverage.r -- LIMIT SOURCES... -- TESTS...
//
// Names them and fails when more than LIMIT are left, so a new public function
// comes with a test. A limit of 0 lists all of them. The names are compared as words of the text: what this
// calls reached may still go untested on some of its paths, what it calls
// unreached is certain.

struct Names {
    text: u8_buf,       // all names, one after another
    used: int,
    off: i64_buf,
    size: i64_buf,
    count: int,
    slot: i64_buf,      // hash table of name + 1
    mask: int,
    source: i64_buf,    // file + 1 that defines a public function of that name
    head: i64_buf,      // last edge of the name
    seen: i64_buf
}

struct Edges { to: i64_buf, next: i64_buf, count: int }

struct Text { data: u8_buf, len: int }

fn names_new(cap: int) -> Names {
    return Names {
        text: u8_buf(cap * 24), used: 0, off: i64_buf(cap), size: i64_buf(cap), count: 0,
        slot: i64_buf(cap * 2), mask: cap * 2 - 1,
        source: i64_buf(cap), head: i64_buf(cap), seen: i64_buf(cap)
    }
}

fn is_letter(c: int) -> bool { return c == 95 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }

fn is_digit(c: int) -> bool { return c >= 48 && c <= 57 }

fn name_id(mut n: Names, b: u8_buf, at: int, size: int) -> int {
    let word = str_from_u8(b, at, size)
    mut s = str_hash(word) & n.mask
    while n.slot[s] != 0 {
        let k = n.slot[s] - 1
        if n.size[k] == size && u8_eq(n.text, n.off[k], size, word) { return k }
        s = (s + 1) & n.mask
    }
    let k = n.count
    assert(k * 2 < n.mask && n.used + size <= len(n.text), "too many names")
    n.slot[s] = k + 1
    n.off[k] = n.used
    n.size[k] = size
    buf_copy(n.text, n.used, b, at, size)
    n.used += size
    n.count += 1
    return k
}

fn read_text(path: str) -> Text {
    let fd = io_open(path, 0)
    assert(fd >= 0, "cannot open a source file")
    let size = io_seek(fd, 0, 2)
    io_seek(fd, 0, 0)
    mut data = u8_buf(size + 4)
    mut at = 0
    while at < size {
        let n = io_read(fd, data, at, size - at)
        assert(n > 0, "cannot read a source file")
        at += n
    }
    io_close(fd)
    return Text { data: data, len: size }
}

// The next word at or behind p, or -1. Comments never hold one; strings do
// for a test, whose cases are programs in themselves.
fn next_word(b: u8_buf, n: int, p0: int, strings: bool) -> int {
    mut p = p0
    while p < n {
        let c = b[p]
        if is_letter(c) { return p }
        if is_digit(c) {
            while p < n && (is_letter(b[p]) || is_digit(b[p])) { p += 1 }
        } else if c == 47 && b[p + 1] == 47 {
            while p < n && b[p] != 10 { p += 1 }
        } else if c == 34 && !strings {
            p += 1
            while p < n && b[p] != 34 {
                if b[p] == 92 { p += 1 }
                p += 1
            }
            p += 1
        } else {
            p += 1
        }
    }
    return -1
}

fn word_end(b: u8_buf, p0: int) -> int {
    mut p = p0
    while is_letter(b[p]) || is_digit(b[p]) { p += 1 }
    return p
}

fn word_is(b: u8_buf, p: int, e: int, s: str) -> bool { return e - p == len(s) && u8_eq(b, p, e - p, s) }

// Every word between the braces of a function is an edge from its name
fn scan_source(t: Text, file: int, mut n: Names, mut e: Edges) -> int {
    let b = t.data
    mut p = next_word(b, t.len, 0, false)
    mut public = false
    while p >= 0 {
        mut q = word_end(b, p)
        if word_is(b, p, q, "pub") {
            public = true
        } else if word_is(b, p, q, "fn") {
            let at = next_word(b, t.len, q, false)
            if at < 0 { return 0 }
            q = word_end(b, at)
            let id = name_id(n, b, at, q - at)
            if public { n.source[id] = file + 1 }
            public = false
            while q < t.len && b[q] != 123 { q += 1 }
            mut depth = 0
            mut at_word = next_word(b, t.len, q, false)
            while q < t.len {
                if q == at_word {
                    let end = word_end(b, q)
                    assert(e.count < len(e.to), "too many calls")
                    e.to[e.count] = name_id(n, b, q, end - q)
                    e.next[e.count] = n.head[id]
                    e.count += 1
                    n.head[id] = e.count
                    q = end
                    at_word = next_word(b, t.len, q, false)
                } else {
                    // Braces inside strings and comments do not count
                    if b[q] == 34 {
                        q += 1
                        while q < t.len && b[q] != 34 {
                            if b[q] == 92 { q += 1 }
                            q += 1
                        }
                    } else if b[q] == 47 && b[q + 1] == 47 {
                        while q < t.len && b[q] != 10 { q += 1 }
                    } else if b[q] == 123 {
                        depth += 1
                    } else if b[q] == 125 {
                        depth -= 1
                    }
                    q += 1
                    if depth == 0 { break }
                }
            }
        } else if !word_is(b, p, q, "comptime") && !word_is(b, p, q, "async") {
            public = false
        }
        p = next_word(b, t.len, q, false)
    }
    return 0
}

fn mark(mut n: Names, e: Edges, mut stack: i64_buf, first: int) -> int {
    if n.seen[first] != 0 { return 0 }
    mut top = 1
    stack[0] = first
    n.seen[first] = 1
    while top > 0 {
        top -= 1
        mut k = n.head[stack[top]]
        while k != 0 {
            let to = e.to[k - 1]
            if n.seen[to] == 0 {
                n.seen[to] = 1
                stack[top] = to
                top += 1
            }
            k = e.next[k - 1]
        }
    }
    return 0
}

fn say(mut out: u8_buf, at: int) -> int {
    io_write(1, out, 0, at)
    return 0
}

fn report(n: Names, first: int, last: int, limit: int) -> int {
    mut out = u8_buf(65536)
    mut left = 0
    mut public = 0
    for k in irange(0, n.count) { if n.source[k] != 0 && n.seen[k] == 0 { left += 1 } }
    let list = left > limit
    left = 0
    for f in irange(first, last) {
        mut here = 0
        mut at = 0
        for k in irange(0, n.count) {
            if n.source[k] == f + 1 {
                public += 1
                if n.seen[k] == 0 {
                    if here == 0 { at = u8_write_str(out, 0, io_arg(f)); at += u8_write_str(out, at, ":") }
                    here += 1
                    out[at] = 32
                    buf_copy(out, at + 1, n.text, n.off[k], n.size[k])
                    at += n.size[k] + 1
                }
            }
        }
        if here > 0 && list {
            out[at] = 10
            say(out, at + 1)
        }
        left += here
    }
    mut at = u8_write_int(out, 0, left)
    at += u8_write_str(out, at, " of ")
    at += u8_write_int(out, at, public)
    at += u8_write_str(out, at, " public functions are reached by no test, the limit is ")
    at += u8_write_int(out, at, limit)
    out[at] = 10
    say(out, at + 1)
    return left
}

fn number(s: str) -> int {
    mut v = 0
    for i in irange(0, len(s)) {
        assert(s[i] >= 48 && s[i] <= 57, "the limit is a number")
        v = v * 10 + s[i] - 48
    }
    return v
}

fn coverage() -> int {
    let limit = number(io_arg(0))
    mut n = names_new(65536)
    mut e = Edges { to: i64_buf(600000), next: i64_buf(600000), count: 0 }
    mut a = 1
    while a < io_argc() && io_arg(a) != "--" {
        scan_source(read_text(io_arg(a)), a, n, e)
        a += 1
    }
    let last = a
    assert(last > 1 && last < io_argc() - 1, "usage: LIMIT SOURCES... -- TESTS...")
    mut stack = i64_buf(65536)
    a += 1
    while a < io_argc() {
        let t = read_text(io_arg(a))
        mut p = next_word(t.data, t.len, 0, true)
        while p >= 0 {
            let q = word_end(t.data, p)
            mark(n, e, stack, name_id(n, t.data, p, q - p))
            p = next_word(t.data, t.len, q, true)
        }
        a += 1
    }
    let left = report(n, 1, last, limit)
    assert(left <= limit, "a new public function needs a test")
    return 0
}

let done = coverage()
