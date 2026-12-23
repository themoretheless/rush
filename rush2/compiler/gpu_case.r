// Test cases for GPU kernels: a file of RIR whose first comment lines say how to launch the kernel. Every tool that runs
// kernels reads them here (gpu_ref.r in the interpreter of RIR, the back ends on a GPU or on its imitation).
//
//   ; kernel @saxpy$gpu 1000 1 1             the function and the rounds in x, y, z
//   ; buf y f32 1000 rand 1 -8 8             memory: name, format (as in loads), number of elements, contents
//   ; env 0 ptr y 0                          environment: offset, then  ptr BUF BYTES | i64 N | i32 N | f32 X | f64 X
//   ; ulp y 2                                results in this buffer may be off by 2 units in the last place
//   ; trap site 3 round 17 0 0 left 17 right 10      the failed check that has to be reported
//
// Contents:  zero | seq A STEP (integers) | rand SEED LO HI (evenly distributed between the integers LO and HI) |
//   bits SEED (any bits) | edge SEED (numbers at the limits of the format, and some of any size) | hex 00ff.. (bytes)
// Other words behind ; are comments. A file without `; kernel` is an error.
//
//   mut c = case_new()
//   case_read(c, m, text)          fills c; m must be the module the file holds: names are looked up there
//   c.mem, c.env                   first contents of all buffers one after the other (each aligned to 16), environment

struct Case {
    bad: int, msg: Bytes, line: int,
    fun: int, nx: int, ny: int, nz: int,
    buf: Ints, fmt: Ints, count: Ints, start: Ints, ulp: Ints,      // buffers: name, format, elements, place in mem, tolerance
    mem: Bytes, env: Bytes,
    rel: Ints,                                                      // offset in env, buffer, bytes
    trap: Ints,                                                     // site, x, y, z, left, right; empty = not said
    t: Bytes, word: Ints,                                           // the line that is read: start and end of its words
    num: Ints, seed: int
}

fn case_new() -> Case {
    return Case {
        bad: 0, msg: bytes_new(64), line: 0, fun: 0 - 1, nx: 1, ny: 1, nz: 1,
        buf: ints_new(8), fmt: ints_new(8), count: ints_new(8), start: ints_new(8), ulp: ints_new(8),
        mem: bytes_new(4096), env: bytes_new(256), rel: ints_new(16), trap: ints_new(8),
        t: bytes_new(256), word: ints_new(32), num: ints_new(4), seed: 0
    }
}

fn case_fail(mut c: Case, what: str) {
    if c.bad != 0 { return }
    c.bad = 1
    put_str(c.msg, "line ")
    put_int(c.msg, c.line)
    put_str(c.msg, ": ")
    put_str(c.msg, what)
}

// Bytes of one element
fn case_size(f: int) -> int {
    if f <= M_I8() { return 1 }
    if f <= M_I16() || f == M_F16() || f == M_BF16() { return 2 }
    if f <= M_I32() || f == M_F32() { return 4 }
    return 8
}

// ---- words of a line --------------------------------------------------------------------------------------------------
fn case_split(mut c: Case, text: Bytes, at: int, to: int) {
    c.t.n = 0
    put_slice(c.t, text.d, at, to - at)
    c.word.n = 0
    mut i = 0
    while i < c.t.n {
        while i < c.t.n && c.t.d[i] <= 32 { i += 1 }
        if i < c.t.n {
            ints_push(c.word, i)
            while i < c.t.n && c.t.d[i] > 32 { i += 1 }
            ints_push(c.word, i)
        }
    }
}

fn case_words(c: Case) -> int { return c.word.n / 2 }

fn case_is(c: Case, i: int, s: str) -> bool {
    if i >= case_words(c) { return false }
    let at = c.word.d[2 * i]
    let n = len(s)
    if c.word.d[2 * i + 1] - at != n { return false }
    mut j = 0
    while j < n {
        if c.t.d[at + j] != s[j] { return false }
        j += 1
    }
    return true
}

fn case_int(mut c: Case, i: int) -> int {
    if i >= case_words(c) {
        case_fail(c, "a number is missing")
        return 0
    }
    mut at = c.word.d[2 * i]
    let to = c.word.d[2 * i + 1]
    let minus = c.t.d[at] == 45
    if minus { at += 1 }
    mut x = 0
    while at < to {
        let d = c.t.d[at] - 48
        if d < 0 || d > 9 {
            case_fail(c, "this is not a whole number")
            return 0
        }
        x = x * 10 + d
        at += 1
    }
    return if minus { 0 - x } else { x }
}

// A decimal number as the bits of an f64 or f32
fn case_decimal(mut c: Case, i: int, wide: bool) -> int {
    if i >= case_words(c) {
        case_fail(c, "a number is missing")
        return 0
    }
    let at = c.word.d[2 * i]
    let minus = c.t.d[at] == 45
    dec_float(c.t.d, at + b2i(minus), c.word.d[2 * i + 1], c.num)
    if wide { return if minus { c.num.d[0] ^ (1 << 63) } else { c.num.d[0] } }
    return if minus { c.num.d[1] ^ 2147483648 } else { c.num.d[1] }
}

fn case_name(mut c: Case, mut m: Ir, i: int) -> int {
    if i >= case_words(c) {
        case_fail(c, "a name is missing")
        return 0
    }
    let at = c.word.d[2 * i]
    let skip = b2i(c.t.d[at] == 64)
    return name_of(m.names, c.t.d, at + skip, c.word.d[2 * i + 1] - at - skip)
}

fn case_format(mut c: Case, i: int) -> int {
    if case_is(c, i, "u8") { return M_U8() }
    if case_is(c, i, "i8") { return M_I8() }
    if case_is(c, i, "u16") { return M_U16() }
    if case_is(c, i, "i16") { return M_I16() }
    if case_is(c, i, "u32") { return M_U32() }
    if case_is(c, i, "i32") { return M_I32() }
    if case_is(c, i, "i64") { return M_I64() }
    if case_is(c, i, "f16") { return M_F16() }
    if case_is(c, i, "bf16") { return M_BF16() }
    if case_is(c, i, "f32") { return M_F32() }
    if case_is(c, i, "f64") { return M_F64() }
    case_fail(c, "unknown format; known are u8 i8 u16 i16 u32 i32 i64 f16 bf16 f32 f64")
    return 0
}

fn case_buffer(mut c: Case, m: Ir, name: int) -> int {
    mut i = 0
    while i < c.buf.n {
        if c.buf.d[i] == name { return i }
        i += 1
    }
    case_fail(c, "there is no buffer with this name")
    return 0
}

// ---- contents --------------------------------------------------------------------------------------------------------------
// 31 random bits
fn case_random(mut c: Case) -> int {
    c.seed = c.seed * 6364136223846793005 + 1442695040888963407
    return (c.seed >> 33) & 2147483647
}

// x / 2^shift in the format f
fn case_number(f: int, x: int, shift: int) -> int {
    if f <= M_I64() { return x >> shift }
    let q = if x < 0 { 0 - x } else { x }
    let sign = b2i(x < 0)
    if f == M_F64() { return (sign << 63) + round_bits(q, 0 - shift, 52, 0 - 1074, 971) }
    if f == M_F32() { return (sign << 31) + round_bits(q, 0 - shift, 23, 0 - 149, 104) }
    if f == M_F16() { return (sign << 15) + round_bits(q, 0 - shift, 10, 0 - 24, 5) }
    return (sign << 15) + round_bits(q, 0 - shift, 7, 0 - 133, 120)
}

fn case_any(mut c: Case) -> int {
    let high = case_random(c)
    let low = case_random(c)
    return (high << 33) ^ (low << 11) ^ (low >> 9)
}

// Any bits, but no signalling NaN: nothing says what becomes of one, and no operation makes one
fn case_bits(mut c: Case, f: int) -> int {
    let bits = 8 * case_size(f)
    let x = case_any(c) & (if bits == 64 { 0 - 1 } else { (1 << bits) - 1 })
    if f <= M_I64() || !case_is_nan(f, x) { return x }
    return bor(x, if f == M_F64() { 1 << 51 } else if f == M_F32() { 1 << 22 } else if f == M_F16() { 512 } else { 64 })
}

// Numbers where rules change: zeros, one, largest and smallest, infinities and NaN, powers of two and their neighbours
fn case_edge(mut c: Case, f: int) -> int {
    let bits = 8 * case_size(f)
    let r = case_random(c)
    let choice = r & 15
    let minus = (r >> 4) & 1
    let some = r >> 5
    if f > M_I64() {
        let mant = if f == M_F64() { 52 } else if f == M_F32() { 23 } else if f == M_F16() { 10 } else { 7 }
        let sign = minus << (bits - 1)
        let inf = ((1 << (bits - 1 - mant)) - 1) << mant
        if choice == 0 { return sign }
        if choice == 1 { return sign + inf }
        if choice == 2 { return sign + inf + (1 << (mant - 1)) }                                // NaN
        if choice == 3 { return sign + 1 + (some & 3) }                                         // smallest numbers
        if choice == 4 { return sign + (1 << mant) - 1 + (some & 3) }                           // around the smallest normal one
        if choice == 5 { return sign + inf - 1 - (some & 3) }                                   // largest numbers
        if choice < 11 { return sign ^ case_number(f, (some & 15) - 7, some >> 25) }            // small whole numbers and halves
        if choice < 13 { return sign ^ (case_number(f, 1, 0 - (some & 63)) + ((some >> 7) & 3) - 1) }     // around powers of two
        return case_bits(c, f)
    }
    if choice < 4 { return if minus != 0 { 0 - (some & 3) } else { some & 3 } }
    if choice < 7 { return (1 << (bits - 1)) - 1 + (some & 3) }                                 // largest and smallest signed
    if choice < 9 { return (1 << ((some >> 3) % bits)) + (some & 3) - 1 }
    if choice < 12 { return if minus != 0 { 0 - (some & 255) } else { some & 255 } }
    if choice < 13 { return if minus != 0 { 0 - some } else { some } }
    return case_any(c)
}

fn case_put(mut b: Bytes, x: int, size: int) {
    mut i = 0
    while i < size {
        put(b, (x >> (8 * i)) & 255)
        i += 1
    }
}

// The words from w on say what the n elements hold
fn case_fill(mut c: Case, f: int, n: int, w: int) {
    let size = case_size(f)
    mut i = 0
    if case_is(c, w, "zero") {
        while i < n * size {
            put(c.mem, 0)
            i += 1
        }
    } else if case_is(c, w, "seq") {
        let first = case_int(c, w + 1)
        let step = case_int(c, w + 2)
        while i < n {
            case_put(c.mem, case_number(f, first + i * step, 0), size)
            i += 1
        }
    } else if case_is(c, w, "rand") {
        c.seed = case_int(c, w + 1)
        let low = case_int(c, w + 2)
        let span = case_int(c, w + 3) - low
        case_random(c)
        while i < n {
            // Integers get every number of the range, floats fractions of 20 bits
            let r = case_random(c)
            let x = if f <= M_I64() { low + (r * (span + 1) >> 31) } else { (low << 20) + (r * span >> 11) }
            case_put(c.mem, case_number(f, x, if f <= M_I64() { 0 } else { 20 }), size)
            i += 1
        }
    } else if case_is(c, w, "bits") || case_is(c, w, "edge") {
        c.seed = case_int(c, w + 1)
        case_random(c)
        let edge = case_is(c, w, "edge")
        while i < n {
            case_put(c.mem, if edge { case_edge(c, f) } else { case_bits(c, f) }, size)
            i += 1
        }
    } else if case_is(c, w, "hex") {
        case_hex(c, w + 1, n * size)
    } else {
        case_fail(c, "unknown contents; known are zero, seq A STEP, rand SEED LO HI, bits SEED, edge SEED, hex BYTES")
    }
}

fn case_digit(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return ch - 48 }
    if ch >= 97 && ch <= 102 { return ch - 87 }
    return 0 - 1
}

// Bytes of the word w; missing ones are 0
fn case_hex(mut c: Case, w: int, bytes: int) {
    if w >= case_words(c) {
        case_fail(c, "hex needs its bytes behind it")
        return
    }
    let at = c.word.d[2 * w]
    let n = (c.word.d[2 * w + 1] - at) / 2
    mut i = 0
    while i < bytes {
        let high = if i < n { case_digit(c.t.d[at + 2 * i]) } else { 0 }
        let low = if i < n { case_digit(c.t.d[at + 2 * i + 1]) } else { 0 }
        if high < 0 || low < 0 {
            case_fail(c, "hex bytes are written with 0 to 9 and a to f")
            return
        }
        put(c.mem, high * 16 + low)
        i += 1
    }
}

// ---- lines ---------------------------------------------------------------------------------------------------------------------
fn case_line(mut c: Case, mut m: Ir) {
    if case_is(c, 0, "kernel") {
        c.fun = fun_find(m, case_name(c, m, 1))
        if c.fun < 0 { case_fail(c, "the module has no function with this name") }
        c.nx = case_int(c, 2)
        c.ny = case_int(c, 3)
        c.nz = case_int(c, 4)
        if c.nx < 0 || c.ny < 0 || c.nz < 0 || c.nx >= 2147483648 || c.ny >= 2147483648 || c.nz >= 2147483648 { case_fail(c, "the number of rounds must be below 2147483648 in each direction") }
    } else if case_is(c, 0, "buf") {
        let f = case_format(c, 2)
        let n = case_int(c, 3)
        if n < 0 || n > 67108864 { case_fail(c, "a buffer has 0 to 67108864 elements") }
        if c.bad == 0 && c.mem.n + n * case_size(f) > 67108864 { case_fail(c, "the buffers of a case have 64 MB together at most") }
        if c.bad != 0 { return }
        while (c.mem.n & 15) != 0 { put(c.mem, 0) }
        ints_push(c.buf, case_name(c, m, 1))
        ints_push(c.fmt, f)
        ints_push(c.count, n)
        ints_push(c.start, c.mem.n)
        ints_push(c.ulp, 0)
        case_fill(c, f, n, 4)
    } else if case_is(c, 0, "env") {
        case_env(c, m)
    } else if case_is(c, 0, "ulp") {
        let b = case_buffer(c, m, case_name(c, m, 1))
        c.ulp.d[b] = case_int(c, 2)
    } else if case_is(c, 0, "trap") {
        ints_push(c.trap, case_int(c, 2))
        ints_push(c.trap, case_int(c, 4))
        ints_push(c.trap, case_int(c, 5))
        ints_push(c.trap, case_int(c, 6))
        ints_push(c.trap, case_int(c, 8))
        ints_push(c.trap, case_int(c, 10))
    }
}

fn case_env(mut c: Case, mut m: Ir) {
    let at = case_int(c, 1)
    let small = case_is(c, 2, "i32") || case_is(c, 2, "f32")
    if at < 0 || at > 1048576 || (at & (if small { 3 } else { 7 })) != 0 {
        case_fail(c, "the offset must be a multiple of the size of the number")
        return
    }
    while c.env.n < at + (if small { 4 } else { 8 }) { put(c.env, 0) }
    mut x = 0
    if case_is(c, 2, "ptr") {
        ints_push(c.rel, at)
        ints_push(c.rel, case_buffer(c, m, case_name(c, m, 3)))
        ints_push(c.rel, case_int(c, 4))
    } else if case_is(c, 2, "i64") || case_is(c, 2, "i32") {
        x = case_int(c, 3)
    } else if case_is(c, 2, "f32") || case_is(c, 2, "f64") {
        x = case_decimal(c, 3, !small)
    } else {
        case_fail(c, "the environment holds ptr BUF BYTES, i64 N, i32 N, f32 X or f64 X")
    }
    set_u32(c.env, at, x & 4294967295)
    if !small { set_u32(c.env, at + 4, (x >> 32) & 4294967295) }
}

// Reads the comment lines of the file; the module has been read from the same text
fn case_read(mut c: Case, mut m: Ir, text: Bytes) {
    c.bad = 0
    c.msg.n = 0
    c.line = 0
    c.fun = 0 - 1
    c.buf.n = 0
    c.fmt.n = 0
    c.count.n = 0
    c.start.n = 0
    c.ulp.n = 0
    c.mem.n = 0
    c.env.n = 0
    c.rel.n = 0
    c.trap.n = 0
    mut at = 0
    while at < text.n && c.bad == 0 {
        mut to = at
        while to < text.n && text.d[to] != 10 { to += 1 }
        c.line += 1
        if text.d[at] == 59 {
            case_split(c, text, at + 1, to)
            case_line(c, m)
        }
        at = to + 1
    }
    if c.bad == 0 && c.fun < 0 { case_fail(c, "no line begins with ; kernel") }
    while (c.env.n & 7) != 0 { put(c.env, 0) }
}

// ---- results --------------------------------------------------------------------------------------------------------------------
fn case_is_nan(f: int, x: int) -> bool {
    if f == M_F64() { return (x & 9223372036854775807) > (2047 << 52) }
    if f == M_F32() { return (x & 2147483647) > (255 << 23) }
    if f == M_F16() { return (x & 32767) > (31 << 10) }
    if f == M_BF16() { return (x & 32767) > (255 << 7) }
    return false
}

fn case_at(b: Bytes, at: int, size: int) -> int {
    mut x = 0
    mut i = 0
    while i < size {
        x += b.d[at + i] << (8 * i)
        i += 1
    }
    return x
}

// Distance of two numbers of the same format in units of the last place; the numbers of both signs form one line
fn case_distance(f: int, x: int, y: int) -> int {
    let half = 1 << (8 * case_size(f) - 1)
    let a = if (x & half) != 0 { 0 - (x & (half - 1)) } else { x }
    let b = if (y & half) != 0 { 0 - (y & (half - 1)) } else { y }
    return if a < b { b - a } else { a - b }
}

// The first element that differs from what it has to be, -1 when none does. All NaN count as equal
fn case_differs(c: Case, b: int, want: Bytes, have: Bytes) -> int {
    let f = c.fmt.d[b]
    let size = case_size(f)
    mut i = 0
    while i < c.count.d[b] {
        let at = c.start.d[b] + i * size
        let x = case_at(want, at, size)
        let y = case_at(have, at, size)
        if x != y {
            let same = f > M_I64() && case_is_nan(f, x) && case_is_nan(f, y)
            let near = f > M_I64() && c.ulp.d[b] > 0 && !case_is_nan(f, x) && !case_is_nan(f, y) && case_distance(f, x, y) <= c.ulp.d[b]
            if !same && !near { return i }
        }
        i += 1
    }
    return 0 - 1
}

// One line for every buffer: its name and its bytes, 64 to a group
fn case_print(mut o: Bytes, c: Case, m: Ir, mem: Bytes) {
    mut b = 0
    while b < c.buf.n {
        put_name(o, m.names, c.buf.d[b])
        put(o, 32)
        mut i = 0
        while i < c.count.d[b] * case_size(c.fmt.d[b]) {
            put_hex(o, mem.d[c.start.d[b] + i], 2)
            i += 1
        }
        put(o, 10)
        b += 1
    }
}

// trap: site, x, y, z, left, right
fn case_print_trap(mut o: Bytes, trap: Ints) {
    if trap.n == 0 { return }
    put_str(o, "trap site ")
    put_int(o, trap.d[0])
    put_str(o, " round ")
    put_int(o, trap.d[1])
    put(o, 32)
    put_int(o, trap.d[2])
    put(o, 32)
    put_int(o, trap.d[3])
    put_str(o, " left ")
    put_int(o, trap.d[4])
    put_str(o, " right ")
    put_int(o, trap.d[5])
    put(o, 10)
}

// Says how the results differ; true when they do not
fn case_compare(mut o: Bytes, c: Case, m: Ir, want: Bytes, want_trap: Ints, have: Bytes, have_trap: Ints) -> bool {
    mut same = want_trap.n == have_trap.n
    mut i = 0
    while i < want_trap.n && same {
        if want_trap.d[i] != have_trap.d[i] { same = false }
        i += 1
    }
    if !same {
        put_str(o, "  expected ")
        if want_trap.n == 0 { put_str(o, "no failed check") ; put(o, 10) } else { case_print_trap(o, want_trap) }
        put_str(o, "  got ")
        if have_trap.n == 0 { put_str(o, "no failed check") ; put(o, 10) } else { case_print_trap(o, have_trap) }
    }
    mut b = 0
    while b < c.buf.n {
        let at = case_differs(c, b, want, have)
        if at >= 0 {
            let size = case_size(c.fmt.d[b])
            put_str(o, "  ")
            put_name(o, m.names, c.buf.d[b])
            put(o, 91)
            put_int(o, at)
            put_str(o, "]: expected ")
            put_hex(o, case_at(want, c.start.d[b] + at * size, size), 2 * size)
            put_str(o, ", got ")
            put_hex(o, case_at(have, c.start.d[b] + at * size, size), 2 * size)
            put(o, 10)
            same = false
        }
        b += 1
    }
    return same
}
