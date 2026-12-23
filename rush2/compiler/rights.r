// Rights (spec 5.1) as texts, and the comparison that decides whether one covers what a program wants to open.
// Nothing here calls the system: the server (for cells and tests) and the library (for programs that a person started) use the
// same functions, so there is one answer. Opening itself: door.r in the server.
//
// Normal form: fs.read:/folder/  fs.read:/file  fs.write:...  net:host:port  net:host:port:local  listen:address:port  proc:/program  env:NAME
// mcp:server.tool  edit  deps. Paths are absolute, without "." "..", double slashes; a folder ends with a slash.
// A right without the part behind the colon covers everything of its kind; only a person can give it.

// home, root (the project; empty = none), conf (the folder of rights.toml): real paths without a slash at the end
struct RightPlaces { home: Bytes, root: Bytes, conf: Bytes }

fn RK_READ() -> int { return 1 }
fn RK_WRITE() -> int { return 2 }
fn RK_NET() -> int { return 3 }
fn RK_LISTEN() -> int { return 4 }
fn RK_PROC() -> int { return 5 }
fn RK_ENV() -> int { return 6 }
fn RK_MCP() -> int { return 7 }
fn RK_EDIT() -> int { return 8 }
fn RK_DEPS() -> int { return 9 }

fn right_word(k: int) -> str {
    if k == 1 { return "fs.read" }
    if k == 2 { return "fs.write" }
    if k == 3 { return "net" }
    if k == 4 { return "listen" }
    if k == 5 { return "proc" }
    if k == 6 { return "env" }
    if k == 7 { return "mcp" }
    if k == 8 { return "edit" }
    if k == 9 { return "deps" }
    return ""
}

// The bytes from `at` begin with s
// Bytes of the ending of a source file, .rush or .r; 0 = it is none
fn source_end(d: u8_buf, at: int, last: int) -> int {
    if last - at > 5 { if run_is(d, last - 5, last, ".rush") { return 5 } }
    if last - at > 2 { if run_is(d, last - 2, last, ".r") { return 2 } }
    return 0
}

fn run_is(d: u8_buf, at: int, last: int, s: str) -> bool {
    let n = len(s)
    if at + n > last { return false }
    for i in irange(0, n) {
        if d[at + i] != s[i] { return false }
    }
    return true
}

// Kind of a right, 0 = none of ours. mcp.NAME is accepted for mcp:NAME, because that is how source writes it
fn right_kind(d: u8_buf, at: int, last: int) -> int {
    for k in irange(1, 10) {
        let w = right_word(k)
        if run_is(d, at, last, w) {
            let e = at + len(w)
            if e == last { return k }
            if d[e] == 58 || (k == 7 && d[e] == 46) { return k }
        }
    }
    return 0
}

fn low(c: int) -> int { if c >= 65 && c <= 90 { return c + 32 } ; return c }
fn upper(c: int) -> int { if c >= 97 && c <= 122 { return c - 32 } ; return c }
fn is_num(c: int) -> bool { return c >= 48 && c <= 57 }
fn word_sign(c: int) -> bool {
    if c >= 97 && c <= 122 { return true }
    if c >= 65 && c <= 90 { return true }
    return is_num(c) || c == 95
}

// ---- paths --------------------------------------------------------------------------------------------
// On Windows a path begins with a drive: C:/folder/file. The places of this machine show whether it has drives
fn has_drive(d: u8_buf, at: int, last: int) -> bool {
    if last - at < 3 { return false }
    if d[at + 1] != 58 || d[at + 2] != 47 { return false }
    let c = low(d[at])
    return c >= 97 && c <= 122
}
fn with_drives(p: RightPlaces) -> bool { return has_drive(p.home.d, 0, p.home.n) || has_drive(p.root.d, 0, p.root.n) }

// The absolute form of a path as a program writes it: relative to the project, absolute, or ~/...
fn path_full(p: RightPlaces, d: u8_buf, at: int, last: int, mut o: Bytes, mut e: Bytes) -> bool {
    if at >= last { put_str(e, "the path is empty") ; return false }
    if last - at > 1000 { put_str(e, "the path is too long") ; return false }
    for i in irange(at, last) {
        if d[i] < 32 || d[i] == 127 { put_str(e, "the path contains a control character") ; return false }
    }
    let base = o.n
    mut i = at
    if d[at] == 126 {
        if at + 1 < last && d[at + 1] != 47 { put_str(e, "write ~/ for the home folder; other users are not known") ; return false }
        put_slice(o, p.home.d, 0, p.home.n)
        i = at + 1
    } else {
        if with_drives(p) && (d[at] == 47 || has_drive(d, at, last)) {
            // Without a drive of its own it is that of the project. Two slashes, the name of another machine, are left as they are
            if d[at] != 47 { put(o, upper(d[at])) ; put(o, 58) ; i = at + 2 } else {
                if at + 1 < last && d[at + 1] == 47 { put(o, 47) } else {
                    if has_drive(p.root.d, 0, p.root.n) { put_slice(o, p.root.d, 0, 2) } else { put_slice(o, p.home.d, 0, 2) }
                }
            }
        } else {
            if d[at] != 47 {
                if p.root.n == 0 { put_str(e, "there is no project folder here: write an absolute path") ; return false }
                put_slice(o, p.root.d, 0, p.root.n)
            }
        }
    }
    mut folder = false
    while i < last {
        while i < last && d[i] == 47 { i += 1 ; folder = true }
        if i == last { break }
        mut k = i
        while k < last && d[k] != 47 { k += 1 }
        folder = false
        if k - i == 1 && d[i] == 46 {
            folder = true
        } else {
            if k - i == 2 && d[i] == 46 && d[i + 1] == 46 { put_str(e, "`..` is not allowed: write the path from the project folder, or an absolute one") ; return false }
            if k - i > 255 { put_str(e, "a name in the path is too long") ; return false }
            put(o, 47)
            put_slice(o, d, i, k - i)
        }
        i = k
    }
    if folder || o.n == base { put(o, 47) }
    path_first_name(o, base)
    return true
}

// The disk with the data of the user has a second name: /System/Volumes/Data/Users is /Users. Files are reported under the first one
fn path_first_name(mut o: Bytes, base: int) {
    while o.n - base >= 20 {
        mut t = bytes_new(20)
        path_fold(o.d, base, base + 20, t)
        if t.n != 20 { return }
        if !run_is(t.d, 0, 20, "/system/volumes/data") { return }
        if o.n - base == 20 { o.n = base ; put(o, 47) ; return }
        if o.d[base + 20] != 47 { return }
        for i in irange(base + 20, o.n) { o.d[i - 20] = o.d[i] }
        o.n -= 20
    }
}

// Is the path below the folder (which ends with a slash) or equal to it?
fn path_below(folder: Bytes, d: u8_buf, at: int, last: int) -> bool {
    if last - at < folder.n {
        // the folder itself, written without the slash
        return last - at == folder.n - 1 && same_run(folder.d, 0, d, at, folder.n - 1)
    }
    return same_run(folder.d, 0, d, at, folder.n)
}

// The sign of three bytes at d[at], 0 when there is none
fn sign_of_3(d: u8_buf, at: int, last: int) -> int {
    if at + 3 > last { return 0 }
    if d[at] < 224 || d[at] > 239 { return 0 }
    return three_to_one(d[at], d[at + 1], d[at + 2])
}
fn three_to_one(a: int, b: int, c: int) -> int { return ((a & 15) << 12) + ((b & 63) << 6) + (c & 63) }

// A mark without width: some file systems do not see it in a name
fn no_width(u: int) -> bool { return u == 65279 || (u >= 8204 && u <= 8207) || (u >= 8234 && u <= 8238) || (u >= 8298 && u <= 8303) }

// A path as file systems compare names: small letters, the long s is an s, the Kelvin sign a k, the sign fi two letters.
// Only for the comparison with forbidden places; the folder of a right counts byte by byte
fn path_fold(d: u8_buf, at: int, last: int, mut o: Bytes) {
    mut i = at
    while i < last {
        let c = d[i]
        let u = sign_of_3(d, i, last)
        if no_width(u) { i += 3 } else {
            if u == 8490 || u == 64257 {
                if u == 8490 { put(o, 107) } else { put_str(o, "fi") }
                i += 3
            } else {
                mut long = false
                if c == 197 && i + 2 <= last { long = d[i + 1] == 191 }
                if long { put(o, 115) ; i += 2 } else { put(o, low(c)) ; i += 1 }
            }
        }
    }
}

// Does a name behind `from` begin with a dot?
fn has_dot_name(d: u8_buf, from: int, last: int) -> bool {
    mut start = true
    mut i = from
    while i < last {
        if no_width(sign_of_3(d, i, last)) { i += 3 } else {
            if start && d[i] == 46 { return true }
            start = d[i] == 47
            i += 1
        }
    }
    return false
}

// Is `path` the place `folder` (with `tail` behind it), or below it? As file systems compare names
fn place_in(path: u8_buf, at: int, last: int, folder: Bytes, tail: str) -> bool {
    if folder.n == 0 { return false }
    mut a = bytes_new(last - at + 1)
    mut b = bytes_new(folder.n + 32)
    path_fold(path, at, last, a)
    path_fold(folder.d, 0, folder.n, b)
    put_str(b, tail)
    if a.n < b.n { return false }
    if !same_run(a.d, 0, b.d, 0, b.n) { return false }
    if a.n == b.n { return true }
    return a.d[b.n] == 47
}

// RightPlaces that no right covers. The path is the one that the system reports. 0 = allowed; otherwise what to say (place_why)
fn place_never(p: RightPlaces, d: u8_buf, at: int, last: int, write: bool) -> int {
    if place_in(d, at, last, p.conf, "") { return 1 }
    if place_in(d, at, last, p.home, "/library") { return 2 }
    if place_in(d, at, last, p.home, "/.config/rush") { return 1 }
    if run_is(d, at, last, "/dev/") { return 3 }
    if run_is(d, at, last, "/.vol/") || run_is(d, at, last, "/.nofollow/") || run_is(d, at, last, "/.resolve/") { return 6 }
    if !write { return 0 }
    mut t = bytes_new(last - at + 1)
    path_fold(d, at, last, t)
    mut k = t.n
    while k > 0 && t.d[k - 1] != 47 { k -= 1 }
    let n = t.n - k
    if n >= 5 { if run_is(t.d, t.n - 5, t.n, ".rush") { return 4 } }
    if n >= 2 { if run_is(t.d, t.n - 2, t.n, ".r") { return 4 } }
    if n == 9 { if run_is(t.d, k, t.n, "rush.toml") || run_is(t.d, k, t.n, "rush.lock") { return 5 } }
    return 0
}

fn place_why(code: int) -> str {
    if code == 1 { return "rights are changed only with `rush allow` in a terminal" }
    if code == 2 { return "no right covers ~/Library" }
    if code == 3 { return "devices cannot be opened" }
    if code == 4 { return "source changes with the tool `edit`, not with fs.write" }
    if code == 6 { return "this is a second name of a file: write its ordinary path" }
    return "packages change with dev.deps; rush.toml is written by a person"
}

// ---- hosts ---------------------------------------------------------------------------------------------
// Reads an address of four numbers, only in the usual form (no 0x7f.1, no 017.0.0.1). Appends 4 bytes; false: not one
fn ip4_read(d: u8_buf, at: int, last: int, mut o: Bytes) -> bool {
    mut i = at
    for part in irange(0, 4) {
        if part > 0 {
            if i >= last || d[i] != 46 { return false }
            i += 1
        }
        let from = i
        mut v = 0
        while i < last && is_num(d[i]) && i - from < 4 { v = v * 10 + d[i] - 48 ; i += 1 }
        if i == from || v > 255 || i - from > 3 || (d[from] == 48 && i - from > 1) { return false }
        put(o, v)
    }
    return i == last
}

fn hex_of(c: int) -> int {
    if is_num(c) { return c - 48 }
    let k = low(c)
    if k >= 97 && k <= 102 { return k - 87 }
    return 0 - 1
}

// Reads an address with colons; appends 16 bytes
fn ip6_read(d: u8_buf, at: int, last: int, mut o: Bytes) -> bool {
    mut head = bytes_new(16)
    mut gap = 0 - 1
    mut i = at
    if last - at < 2 { return false }
    if d[i] == 58 {
        if d[i + 1] != 58 { return false }
        gap = 0
        i += 2
    }
    while i < last {
        if head.n > 14 { return false }
        let from = i
        mut v = 0
        while i < last && hex_of(d[i]) >= 0 && i - from < 5 { v = v * 16 + hex_of(d[i]) ; i += 1 }
        if i < last && d[i] == 46 {
            // the last four bytes may be written as 1.2.3.4
            if head.n > 12 { return false }
            if !ip4_read(d, from, last, head) { return false }
            i = last
            break
        }
        if i == from || i - from > 4 { return false }
        put(head, v >> 8)
        put(head, v)
        if i == last { break }
        if d[i] != 58 { return false }
        i += 1
        if i == last { return false }
        if d[i] == 58 {
            if gap >= 0 { return false }
            gap = head.n
            i += 1
        }
    }
    if gap < 0 && head.n != 16 { return false }
    if gap >= 0 && head.n > 14 { return false }
    for k in irange(0, 16) {
        if gap < 0 || k < gap { put(o, head.d[k]) } else {
            if k < 16 - (head.n - gap) { put(o, 0) } else { put(o, head.d[k - (16 - head.n)]) }
        }
    }
    return true
}

// Can everybody reach this address (4 or 16 bytes at `at`)? Our own machine, the local network, the services of a cloud and
// everything that is reserved cannot be reached with the name of a host
fn ip_public(a: u8_buf, at: int, n: int) -> bool {
    if n == 4 { return ip4_public(a[at], a[at + 1], a[at + 2]) }
    if n != 16 { return false }
    let w = (a[at] << 8) + a[at + 1]
    let x = (a[at + 2] << 8) + a[at + 3]
    mut zeros = 0
    while zeros < 16 && a[at + zeros] == 0 { zeros += 1 }
    // ::ffff:1.2.3.4 is an address of the older kind
    if zeros == 10 && a[at + 10] == 255 && a[at + 11] == 255 { return ip4_public(a[at + 12], a[at + 13], a[at + 14]) }
    // 64:ff9b::1.2.3.4, a translated one
    if w == 100 && x == 65435 {
        mut rest = 0
        for i in irange(4, 12) { rest += a[at + i] }
        if rest != 0 { return false }
        return ip4_public(a[at + 12], a[at + 13], a[at + 14])
    }
    if w < 8192 || w > 16383 { return false }
    if w == 8193 && (x < 512 || x == 3512) { return false }
    if w == 8194 { return false }
    if w == 16383 && x < 4096 { return false }
    return true
}

fn ip4_public(a: int, b: int, c: int) -> bool {
    if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
    if a == 100 && b >= 64 && b < 128 { return false }
    if a == 169 && b == 254 { return false }
    if a == 172 && b >= 16 && b < 32 { return false }
    if a == 192 && b == 168 { return false }
    if a == 192 && b == 0 && (c == 0 || c == 2) { return false }
    if a == 192 && b == 88 && c == 99 { return false }
    if a == 198 && (b == 18 || b == 19) { return false }
    if a == 198 && b == 51 && c == 100 { return false }
    if a == 203 && b == 0 && c == 113 { return false }
    return true
}

// The normal form of a host: small letters; an address with colons in brackets. star: *.name is allowed too
fn host_norm(d: u8_buf, at: int, last: int, star: bool, mut o: Bytes, mut e: Bytes) -> bool {
    mut a = at
    mut z = last
    if z - a > 2 && d[a] == 91 && d[z - 1] == 93 { a += 1 ; z -= 1 }
    if z <= a || z - a > 253 { put_str(e, "a host has 1 to 253 letters") ; return false }
    mut t = bytes_new(32)
    if ip4_read(d, a, z, t) { put_slice(o, d, a, z - a) ; return true }
    t.n = 0
    if ip6_read(d, a, z, t) {
        put(o, 91)
        for i in irange(0, 8) {
            if i > 0 { put(o, 58) }
            put_hex(o, (t.d[i * 2] << 8) + t.d[i * 2 + 1], 4)
        }
        put(o, 93)
        return true
    }
    mut i = a
    if z - a > 2 && d[a] == 42 && d[a + 1] == 46 {
        if !star { put_str(e, "`*.name` covers hosts that nobody has read: only a person can give it, in a terminal") ; return false }
        put(o, 42) ; put(o, 46)
        i = a + 2
    }
    mut label = 0
    mut letters = false
    mut dots = 0
    while i < z {
        let c = low(d[i])
        if c == 46 {
            if label == 0 || d[i - 1] == 45 { put_str(e, "this is not the name of a host") ; return false }
            label = 0
            dots += 1
            letters = false
        } else {
            if !(is_num(c) || (c >= 97 && c <= 122) || c == 45 || c == 95) || label == 63 || (label == 0 && c == 45) {
                put_str(e, "a host is written in ASCII letters, digits, dots and hyphens, without `http://` and without a path")
                return false
            }
            if c >= 97 || c == 45 { letters = true }
            label += 1
        }
        put(o, c)
        i += 1
    }
    // "2130706433" and "0x7f.1" would be read as addresses by the system
    if label == 0 || !letters || d[z - 1] == 45 { put_str(e, "write an address as 93.184.215.14 or [2606:2800::1]") ; return false }
    if run_is(d, a, z, "0x") || run_is(d, a, z, "0X") { put_str(e, "write an address as 93.184.215.14 or [2606:2800::1]") ; return false }
    return true
}

// host:port in the normal form; want: port when none is written
fn host_port(d: u8_buf, at: int, last: int, star: bool, want: int, mut o: Bytes, mut e: Bytes) -> bool {
    mut z = last
    mut port = want
    mut colons = 0
    mut shut = at
    for i in irange(at, last) {
        if d[i] == 58 { colons += 1 ; z = i }
        if d[i] == 93 { shut = i }
    }
    // More than one colon and no bracket behind them: an address with colons without a port
    if colons > 1 && shut == at { z = last }
    if colons > 1 && z < shut { z = last }
    if z < last {
        port = 0
        if last - z < 2 || last - z > 6 { put_str(e, "the port is missing or too long") ; return false }
        for i in irange(z + 1, last) {
            if !is_num(d[i]) { put_str(e, "a port is a number from 1 to 65535") ; return false }
            port = port * 10 + d[i] - 48
        }
    }
    // Port 0 of `listen` (want is 0 there): one that the system chooses. It covers only the same question
    if (port < 1 && !(want == 0 && z < last)) || port > 65535 { put_str(e, "a port is a number from 1 to 65535") ; return false }
    if !host_norm(d, at, z, star, o, e) { return false }
    put(o, 58)
    put_int(o, port)
    return true
}

// Both in normal form host:port; *.name covers every name below
fn host_covers(r: u8_buf, ra: int, rz: int, w: u8_buf, wa: int, wz: int) -> bool {
    if rz - ra > 2 && r[ra] == 42 {
        let tail = rz - ra - 1
        // at least one letter in front of ".name:port"
        if wz - wa <= tail { return false }
        return same_run(r, ra + 1, w, wz - tail, tail)
    }
    if rz - ra != wz - wa { return false }
    return same_run(r, ra, w, wa, rz - ra)
}

// Is the host in host:port (normal form) an address that means no machine? `connect` takes 0.0.0.0 and :: for this one
fn host_none(d: u8_buf, at: int, last: int) -> bool {
    mut z = last
    while z > at && d[z - 1] != 58 { z -= 1 }
    z -= 1
    mut t = bytes_new(32)
    if ip4_read(d, at, z, t) { return t.d[0] == 0 }
    t.n = 0
    if z - at < 4 || d[at] != 91 { return false }
    if !ip6_read(d, at + 1, z - 1, t) { return false }
    mut sum = 0
    for i in irange(0, 10) { sum += t.d[i] }
    if sum != 0 { return false }
    if t.d[10] == 255 && t.d[11] == 255 { return t.d[12] == 0 }
    for i in irange(10, 16) { sum += t.d[i] }
    return sum == 0
}

// Is the host in host:port (normal form) `localhost`, or an address that is not public?
fn host_inner(d: u8_buf, at: int, last: int) -> bool {
    mut z = last
    while z > at && d[z - 1] != 58 { z -= 1 }
    z -= 1
    if z - at == 9 { if run_is(d, at, z, "localhost") { return true } }
    mut t = bytes_new(32)
    if ip4_read(d, at, z, t) { return !ip_public(t.d, 0, 4) }
    t.n = 0
    if z - at < 4 || d[at] != 91 { return false }
    return ip6_read(d, at + 1, z - 1, t) && !ip_public(t.d, 0, 16)
}

// ---- rights ----------------------------------------------------------------------------------------------
// Writes the normal form of a right to o. false: it is not one, e holds the advice.
// broad: a right without its argument is allowed, because a person writes it
fn right_norm(p: RightPlaces, d: u8_buf, at: int, last: int, broad: bool, mut o: Bytes, mut e: Bytes) -> bool {
    let k = right_kind(d, at, last)
    if k == 0 {
        put_str(e, "rights are fs.read:PATH, fs.write:PATH, net:HOST, listen:PORT, proc:PROGRAM, env:NAME, mcp:SERVER.TOOL")
        return false
    }
    let word = right_word(k)
    put_str(o, word)
    if k >= 8 {
        if at + len(word) < last { put_str(e, "this right has no argument") ; return false }
        return true
    }
    let a = at + len(word) + 1
    if a >= last {
        if broad { return true }
        put_str(e, "name the place: a right for everything can only be given by a person in a terminal")
        return false
    }
    put(o, 58)
    if k == 1 || k == 2 { return right_path(p, d, a, last, k == 2, broad, o, e) }
    if k == 3 {
        for i in irange(a, last) { if d[i] == 47 { put_str(e, "a host is written without `http://` and without a path: net:example.com") ; return false } }
        // A host of the own network says so
        let near = near_right(d, a, last)
        mut end = last
        if near { end = last - 6 }
        let host = o.n
        if !host_port(d, a, end, broad, 443, o, e) { return false }
        if host_none(o.d, host, o.n) { put_str(e, "this address names no machine: write 127.0.0.1 or [::1] for this one") ; return false }
        if near { put_str(o, ":local") }
        return true
    }
    if k == 4 {
        for i in irange(a, last) {
            if d[i] == 58 { return host_port(d, a, last, false, 0, o, e) }
        }
        put_str(o, "127.0.0.1:")
        mut port = 0
        for i in irange(a, last) {
            if !is_num(d[i]) || last - a > 5 { put_str(e, "write listen:8080 or listen:0.0.0.0:8080") ; return false }
            port = port * 10 + d[i] - 48
        }
        if port > 65535 { put_str(e, "a port is a number from 1 to 65535") ; return false }
        put_int(o, port)
        return true
    }
    if k == 5 {
        // Program Files (x86) is an ordinary folder there
        let drive = with_drives(p) && has_drive(d, a, last)
        for i in irange(a, last) {
            let known = word_sign(d[i]) || d[i] == 45 || d[i] == 46 || d[i] == 43 || d[i] == 47 || (drive && (i == a + 1 || d[i] == 32 || d[i] == 40 || d[i] == 41))
            if !known || (d[a] != 47 && !drive && d[i] == 47) {
                put_str(e, "a program is a name like `git` or an absolute path")
                return false
            }
        }
        put_slice(o, d, a, last - a)
        return true
    }
    mut dots = 0
    for i in irange(a, last) {
        if d[i] == 46 && k == 7 { dots += 1 } else {
            if !word_sign(d[i]) && !(d[i] == 45 && k == 7) { put_str(e, "this name contains something that is not a letter, a digit or `_`") ; return false }
        }
    }
    if k == 7 && (dots != 1 || d[a] == 46 || d[last - 1] == 46) { put_str(e, "the right is one tool: mcp:SERVER.TOOL") ; return false }
    put_slice(o, d, a, last - a)
    return true
}

fn near_right(d: u8_buf, at: int, last: int) -> bool {
    if last - at <= 6 { return false }
    return run_is(d, last - 6, last, ":local")
}

fn right_path(p: RightPlaces, d: u8_buf, at: int, last: int, write: bool, broad: bool, mut o: Bytes, mut e: Bytes) -> bool {
    let from = o.n
    // Whoever writes a star means many files; read as the name of one it would be a question about nothing
    for i in irange(at, last) { if d[i] == 42 { put_str(e, "`*` has no meaning in a path: `out/` covers everything below it") ; return false } }
    if !path_full(p, d, at, last, o, e) { return false }
    let folder = o.d[o.n - 1] == 47
    // The home folder and everything above it is too much, also without the slash (that would allow to list it)
    mut own = bytes_new(o.n + 1)
    put_slice(own, o.d, from, o.n - from)
    if !folder { put(own, 47) }
    if path_below(own, p.home.d, 0, p.home.n) { put_str(e, "no right covers the home folder or a folder above it: name a folder below") ; return false }
    if folder && write {
        if p.root.n == 0 || !place_in(o.d, from, o.n - 1, p.root, "") || o.n - 1 - from <= p.root.n {
            put_str(e, "fs.write covers one file, or a folder below the project folder (not the project folder itself)")
            return false
        }
    }
    mut z = o.n
    if folder { z -= 1 }
    let never = place_never(p, o.d, from, z, write)
    if never != 0 { put_str(e, place_why(never)) ; return false }
    if write && !broad {
        // Other programs obey what is written there: hooks, settings, keys. The project itself may be below such a name
        mut inner = from
        if p.root.n > 0 && place_in(o.d, from, z, p.root, "") { inner = from + p.root.n }
        if has_dot_name(o.d, inner, z) {
            put_str(e, "only a person can allow writing to a name that begins with a dot, in a terminal")
            return false
        }
    }
    return true
}

// Does the right r cover the wish w? Both in normal form; paths in w are real paths, a folder without its slash
fn right_covers(r: Bytes, w: Bytes) -> bool {
    let k = right_kind(r.d, 0, r.n)
    if k == 0 || k != right_kind(w.d, 0, w.n) { return false }
    let a = len(right_word(k)) + 1
    if k >= 8 { return true }
    // This machine and the own network are never meant by a right that does not name them
    if r.n < a { return k != 3 || !(near_right(w.d, a, w.n) || host_inner(w.d, a, w.n)) }
    if w.n <= a { return false }
    if k == 3 { return host_covers(r.d, a, r.n, w.d, a, w.n) }
    if k > 2 {
        if r.n != w.n { return false }
        return same_run(r.d, a, w.d, a, r.n - a)
    }
    if r.d[r.n - 1] != 47 {
        if r.n != w.n { return false }
        return same_run(r.d, a, w.d, a, r.n - a)
    }
    // Below the folder, and no name behind it begins with a dot
    if w.n < r.n {
        if w.n != r.n - 1 { return false }
        return same_run(r.d, a, w.d, a, w.n - a)
    }
    if !same_run(r.d, a, w.d, a, r.n - a) { return false }
    return !has_dot_name(w.d, r.n, w.n)
}

// Text for people: put_plain shows signs that nobody can see as numbers, here also those that have a use in some scripts
fn put_seen(mut o: Bytes, d: u8_buf, at: int, last: int) {
    mut from = at
    mut i = at
    while i < last {
        let u = sign_of_3(d, i, last)
        if no_width(u) {
            put_plain(o, d, from, i - from)
            put(o, 92) ; put_str(o, "u{") ; put_hex(o, u, 4) ; put(o, 125)
            i += 3
            from = i
        } else { i += 1 }
    }
    put_plain(o, d, from, last - from)
}

// A right as a person reads it: paths of the project from its folder, the home folder as ~
fn put_right(p: RightPlaces, d: u8_buf, at: int, last: int, mut o: Bytes) {
    let k = right_kind(d, at, last)
    let a = at + len(right_word(k)) + 1
    if (k != 1 && k != 2) || a >= last {
        mut z = last
        // The port everybody means is left out
        if k == 3 && last - a > 4 { if run_is(d, last - 4, last, ":443") { z = last - 4 } }
        mut from = at
        if k == 4 && run_is(d, a, last, "127.0.0.1:") { put_str(o, "listen:") ; from = a + 10 }
        put_seen(o, d, from, z)
        return
    }
    put_slice(o, d, at, a - at)
    put_right_path(p, d, a, last, o)
}

fn put_right_path(p: RightPlaces, d: u8_buf, at: int, last: int, mut o: Bytes) {
    if p.root.n > 0 && place_in(d, at, last, p.root, "") && same_run(d, at, p.root.d, 0, p.root.n) {
        if last - at <= p.root.n + 1 { put_str(o, "./") } else { put_seen(o, d, at + p.root.n + 1, last) }
        return
    }
    if p.home.n > 0 && last - at > p.home.n && same_run(d, at, p.home.d, 0, p.home.n) && d[at + p.home.n] == 47 {
        put(o, 126)
        put_seen(o, d, at + p.home.n, last)
        return
    }
    put_seen(o, d, at, last)
}
