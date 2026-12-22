// A formatter for the part of the layout nobody argues about: indentation by
// open brackets, no spaces at the end of a line, one empty line at most, one
// line end at the end of the file. Everything inside a line stays as written.
//
//   rush --io tools/fmt.r -- FILES...           rewrite them
//   rush --io tools/fmt.r -- --check FILES...   name those that would change
//
// The unit of indentation is the one the file starts with, two spaces or
// four. A file is only written when the compiler's own scanner reads the same
// tokens from the result, so formatting never changes a program.

struct Text { data: u8_buf, len: int }

fn read_text(path: str) -> Text {
    let fd = io_open(path, 0)
    assert(fd >= 0, "cannot open the file")
    let size = io_seek(fd, 0, 2)
    io_seek(fd, 0, 0)
    mut data = u8_buf(size + 16)
    mut at = 0
    while at < size {
        let n = io_read(fd, data, at, size - at)
        assert(n > 0, "cannot read the file")
        at += n
    }
    io_close(fd)
    return Text { data: data, len: size }
}

// A new file beside the old one takes its place at once, so an interrupted
// run leaves the old text
fn write_text(path: str, t: Text) -> int {
    let beside = path + ".fmt"
    let fd = io_open(beside, 5)
    assert(fd >= 0 && io_truncate(fd, 0) == 0, "cannot write beside the file")
    mut at = 0
    while at < t.len {
        let n = io_write(fd, t.data, at, t.len - at)
        assert(n > 0, "cannot write beside the file")
        at += n
    }
    assert(io_close(fd) == 0 && io_rename(beside, path) == 0, "cannot replace the file")
    return 0
}

fn is_blank(c: int) -> bool { return c == 32 || c == 9 || c == 13 }

// Spaces of the first indented line that is not a comment: 2 or 4
fn unit_of(t: Text) -> int {
    mut p = 0
    while p < t.len {
        mut q = p
        while q < t.len && t.data[q] == 32 { q += 1 }
        let c = t.data[q]
        if q - p == 2 && c != 47 && c != 10 { return 2 }
        if q - p >= 4 && c != 47 && c != 10 { return 4 }
        while q < t.len && t.data[q] != 10 { q += 1 }
        p = q + 1
    }
    return 4
}

struct Scan {
    level: i64_buf,     // indentation of the line each open bracket stands on
    depth: int,
    state: int          // 0 = code, 1 = inside a string, 2 = inside /* */
}

// Follows the brackets of b[from..to], which starts on a line indented by
// `first`; returns where a comment to the end of the line starts, or `to`
fn follow(mut s: Scan, b: u8_buf, from: int, to: int, first: int) -> int {
    mut p = from
    mut level = first
    while p < to {
        let c = b[p]
        if s.state == 1 {
            if c == 92 { p += 1 } else if c == 34 { s.state = 0 }
        } else if s.state == 2 {
            if c == 42 && b[p + 1] == 47 { s.state = 0; p += 1 }
        } else if c == 34 {
            s.state = 1
        } else if c == 47 && b[p + 1] == 42 {
            s.state = 2
            p += 1
        } else if c == 47 && b[p + 1] == 47 {
            return p
        } else if c == 40 || c == 91 || c == 123 {
            assert(s.depth < len(s.level), "too many open brackets")
            s.level[s.depth] = level
            s.depth += 1
        } else if c == 41 || c == 93 || c == 125 {
            // What opens behind it stands where the closed one did
            if s.depth > 0 {
                s.depth -= 1
                level = s.level[s.depth]
            }
        }
        p += 1
    }
    return to
}

// A line that goes on with the expression above it
fn goes_on(b: u8_buf, p: int) -> bool {
    let c = b[p]
    let d = b[p + 1]
    return (c == 46 && d != 46) || (c == 124 && d != 125) || (c == 38 && d == 38)
}

// ... and one the line above asked for: it ends with an operator
fn asks_for_more(b: u8_buf, last: int) -> bool {
    let c = b[last]
    return c == 43 || c == 45 || c == 42 || c == 47 || c == 37 || c == 38 || c == 124 || c == 61 || c == 60 || c == 94
}

fn format(t: Text) -> Text {
    let unit = unit_of(t)
    mut out = Text { data: u8_buf(t.len * 2 + 4096), len: 0 }
    mut s = Scan { level: i64_buf(1024), depth: 0, state: 0 }
    mut p = 0
    mut empty = 0
    mut more = false
    while p < t.len {
        mut e = p
        while e < t.len && t.data[e] != 10 { e += 1 }
        let next = e + 1
        if s.state != 0 {
            // The rest of a string or of a comment keeps every byte
            assert(out.len + e - p + 1 <= len(out.data), "the lines grow too much")
            follow(s, t.data, p, e, 0)
            buf_copy(out.data, out.len, t.data, p, e - p)
            out.len += e - p
            out.data[out.len] = 10
            out.len += 1
            empty = 0
        } else {
            mut q = p
            while q < e && is_blank(t.data[q]) { q += 1 }
            if q == e {
                empty += 1
            } else {
                if empty > 0 && out.len > 0 { out.data[out.len] = 10; out.len += 1 }
                empty = 0
                // Brackets that close at the start of a line belong to the line
                // that opened them
                let c = t.data[q]
                mut level = 0
                if s.depth > 0 {
                    level = s.level[s.depth - 1]
                    if c != 41 && c != 93 && c != 125 { level += 1 }
                }
                mut shown = level
                if goes_on(t.data, q) { shown += 1; level += 1 } else if more { shown += 1 }
                mut last = follow(s, t.data, q, e, level) - 1
                while last > q && is_blank(t.data[last]) { last -= 1 }
                // A line with nothing but a comment leaves the question open
                if last >= q && !(t.data[q] == 47 && t.data[q + 1] == 47) { more = s.state == 0 && asks_for_more(t.data, last) }
                if s.state == 0 { while is_blank(t.data[e - 1]) { e -= 1 } }
                assert(out.len + shown * unit + e - q + 2 <= len(out.data), "the lines grow too much")
                for i in irange(0, shown * unit) { out.data[out.len + i] = 32 }
                out.len += shown * unit
                buf_copy(out.data, out.len, t.data, q, e - q)
                out.len += e - q
                out.data[out.len] = 10
                out.len += 1
            }
        }
        p = next
    }
    return out
}

// Kinds and texts of the tokens, without their places
fn same_tokens(a: Text, b: Text) -> bool {
    mut ta = i64_buf(a.len + 8)
    mut tb = i64_buf(b.len + 8)
    let na = io_tokens(a.data, a.len, ta)
    let nb = io_tokens(b.data, b.len, tb)
    if na < 0 || na != nb { return false }
    for i in irange(0, na) {
        let n = (ta[i] >> 8) & 0xFFFFFF
        // The low half: length, whether a line ends in front (of no interest at
        // the end of the file), kind
        let mask = if i == na - 1 { 0xFFFFFF7F } else { 0xFFFFFFFF }
        if (ta[i] & mask) != (tb[i] & mask) { return false }
        if io_compare(a.data, ta[i] >> 32, b.data, tb[i] >> 32, n) != 0 { return false }
    }
    return true
}

fn same_text(a: Text, b: Text) -> bool { return a.len == b.len && io_compare(a.data, 0, b.data, 0, a.len) == 0 }

fn say(what: str, path: str) -> int {
    mut out = u8_buf(len(what) + len(path) + 1)
    let n = u8_write_str(out, 0, what)
    u8_write_str(out, n, path)
    out[len(out) - 1] = 10
    io_write(1, out, 0, len(out))
    return 0
}

fn run() -> int {
    assert(io_argc() > 0, "usage: rush --io tools/fmt.r -- [--check] FILES...")
    let check = io_arg(0) == "--check"
    mut changed = 0
    mut broken = 0
    for i in irange(if check { 1 } else { 0 }, io_argc()) {
        let path = io_arg(i)
        let old = read_text(path)
        let new = format(old)
        if !same_tokens(old, new) {
            broken += 1
            say("not understood, left alone: ", path)
        } else if !same_text(old, new) {
            changed += 1
            if check { say("would change: ", path) } else { write_text(path, new); say("formatted: ", path) }
        }
    }
    assert(broken == 0, "some files were left alone")
    assert(!check || changed == 0, "some files are not formatted")
    return 0
}

let done = run()
