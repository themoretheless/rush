// Differential test of the loop backends: random programs made of nested
// loops, with more variables than registers, must give one answer in every
// compiler named on the command line.
//
//   rush --io tests/rush/fuzz_loops.r -- WORKDIR PROGRAMS SEED RUSH RUSH...
//
// The first program with different answers stays in WORKDIR/fuzz.r.

struct Gen {
    text: u8_buf,
    len: int,
    seed: int,
    nvars: int,
    nfloats: int,
    names: int,
    depth: int,
    loops: i64_buf
}

fn rnd(mut g: Gen, n: int) -> int {
    g.seed = (g.seed * 1103515245 + 12345) & 0x7FFFFFFFFFFF
    return (g.seed >> 16) % n
}

// A string literal keeps its backslashes: here "\n" ends a line
fn put(mut g: Gen, s: str) -> int {
    assert(g.len + len(s) < len(g.text), "the generated program is too long")
    mut i = 0
    while i < len(s) {
        if s[i] == 92 {
            g.text[g.len] = 10
            i += 1
        } else {
            g.text[g.len] = s[i]
        }
        g.len += 1
        i += 1
    }
    return 0
}

fn put_int(mut g: Gen, value: int) -> int {
    mut v = value
    if v < 0 {
        put(g, "-")
        v = -v
    }
    mut p = 1
    while v / p >= 10 { p = p * 10 }
    while p > 0 {
        g.text[g.len] = 48 + v / p % 10
        g.len += 1
        p = p / 10
    }
    return 0
}

fn put_var(mut g: Gen) -> int {
    put(g, "v")
    return put_int(g, rnd(g, g.nvars))
}

fn put_float(mut g: Gen) -> int {
    put(g, "f")
    return put_int(g, rnd(g, g.nfloats))
}

fn put_name(mut g: Gen) -> int {
    if g.depth > 0 && rnd(g, 3) == 0 {
        put(g, "i")
        return put_int(g, g.loops[rnd(g, g.depth)])
    }
    return put_var(g)
}

fn put_buffer(mut g: Gen) -> int {
    let k = rnd(g, 3)
    if k == 0 { return put(g, "a") }
    if k == 1 { return put(g, "b") }
    return put(g, "c")
}

fn put_atom(mut g: Gen) -> int {
    let c = rnd(g, 100)
    if c < 60 { return put_name(g) }
    if c < 70 {
        put(g, "k")
        return put_int(g, rnd(g, 2))
    }
    if c < 74 { return put_reader(g) }
    if c < 83 {
        let k = rnd(g, 9)
        if k == 0 { return put(g, "4095") }
        if k == 1 { return put(g, "65537") }
        if k == 2 { return put(g, "-1") }
        if k == 3 { return put(g, "-123456789012") }
        return put_int(g, k * k - 16)
    }
    put_buffer(g)
    put(g, "[")
    if g.depth > 0 && rnd(g, 3) == 0 {
        // A plain index: the fast versions of a loop live on these
        put(g, "i")
        put_int(g, g.loops[g.depth - 1])
        put(g, " + ")
        put_int(g, rnd(g, 5) - 1)
    } else {
        put_name(g)
        put(g, " & 31")
    }
    return put(g, "]")
}

fn put_masked(mut g: Gen, mask: int) -> int {
    put_name(g)
    put(g, " & ")
    return put_int(g, mask)
}

// Routines of the runtime: reading ones as a value, writing ones as a statement
fn put_reader(mut g: Gen) -> int {
    let k = rnd(g, 4)
    if k == 0 { put(g, "u8_le(d, ") } else if k == 1 { put(g, "u8_eq(d, ") } else { put(g, "u8_find_byte(d, ") }
    put_masked(g, 31)
    if k == 0 { return put(g, ", 4)") }
    if k == 1 { return put(g, ", 2, s)") }
    put(g, ", ")
    if k == 2 { put_int(g, 32) } else { put_masked(g, 63) }
    put(g, ", ")
    put_expr(g, 0)
    return put(g, ")")
}

fn put_writer(mut g: Gen) -> int {
    let k = rnd(g, 5)
    if k == 0 {
        put(g, "u8_put_le(d, ")
        put_masked(g, 31)
        put(g, ", 4, ")
        put_expr(g, 1)
        return put(g, ")\n")
    }
    if k == 1 {
        put(g, "buf_fill(")
        if rnd(g, 3) == 0 { put(g, "d") } else { put_buffer(g) }
        put(g, ", ")
        put_expr(g, 1)
        return put(g, ")\n")
    }
    if k == 2 {
        put(g, "d[")
        put_masked(g, 31)
        put(g, "] = ")
        put_expr(g, 1)
        return put(g, "\n")
    }
    put_var(g)
    put(g, " = buf_copy(")
    let bytes = rnd(g, 2) == 0
    if bytes { put(g, "d") } else { put_buffer(g) }
    put(g, ", ")
    put_masked(g, 15)
    put(g, ", ")
    if bytes { put(g, "d") } else { put_buffer(g) }
    put(g, ", ")
    put_masked(g, 15)
    put(g, ", ")
    if rnd(g, 3) == 0 { put_int(g, rnd(g, 9)) } else { put_masked(g, 15) }
    return put(g, ")\n")
}

fn put_op(mut g: Gen) -> int {
    let k = rnd(g, 7)
    if k < 2 { return put(g, " + ") }
    if k < 4 { return put(g, " - ") }
    if k == 4 { return put(g, " * ") }
    if k == 5 { return put(g, " ^ ") }
    return put(g, " & ")
}

fn put_expr(mut g: Gen, deep: int) -> int {
    let c = rnd(g, 100)
    if deep <= 0 || c < 25 { return put_atom(g) }
    if c >= 93 {
        if rnd(g, 2) == 0 { put(g, "g(") } else { put(g, "h(") }
        put_expr(g, deep - 1)
        put(g, ", ")
        put_expr(g, deep - 1)
        return put(g, ")")
    }
    put(g, "(")
    put_expr(g, deep - 1)
    if c < 75 {
        put_op(g)
        put_expr(g, deep - 1)
    } else {
        if c < 79 { put(g, " << ") } else if c < 83 { put(g, " >> ") } else if c < 88 { put(g, " / ") } else { put(g, " % ") }
        put_int(g, rnd(g, 9) + 1)
    }
    return put(g, ")")
}

fn put_test(mut g: Gen) -> int {
    put_expr(g, 1)
    let k = rnd(g, 4)
    if k == 0 { put(g, " < ") } else if k == 1 { put(g, " >= ") } else if k == 2 { put(g, " != ") } else { put(g, " > ") }
    put_expr(g, 1)
    if rnd(g, 4) == 0 {
        if rnd(g, 2) == 0 { put(g, " && ") } else { put(g, " || ") }
        put_atom(g)
        put(g, " < ")
        put_atom(g)
    }
    return 0
}

fn put_block(mut g: Gen, deep: int, n: int) -> int {
    mut i = 0
    while i < n {
        put_stmt(g, deep)
        i += 1
    }
    return 0
}

fn put_loop(mut g: Gen, deep: int) -> int {
    let id = g.names
    g.names += 1
    put(g, "for i")
    put_int(g, id)
    put(g, " in irange(")
    put_int(g, rnd(g, 3))
    if rnd(g, 3) == 0 {
        put(g, ", ")
        put_int(g, rnd(g, 10))
    } else {
        put(g, ", n")
    }
    put(g, ") {\n")
    g.loops[g.depth] = id
    g.depth += 1
    put_block(g, deep, 2 + rnd(g, 7))
    g.depth -= 1
    return put(g, "}\n")
}

fn put_stmt(mut g: Gen, deep: int) -> int {
    let c = rnd(g, 100)
    if c < 8 {
        // Two variables change places: a cycle of moves
        let id = g.names
        g.names += 1
        let x = rnd(g, g.nvars)
        let y = rnd(g, g.nvars)
        put(g, "let t")
        put_int(g, id)
        put(g, " = v")
        put_int(g, x)
        put(g, "\nv")
        put_int(g, x)
        put(g, " = v")
        put_int(g, y)
        put(g, "\nv")
        put_int(g, y)
        put(g, " = t")
        put_int(g, id)
        return put(g, "\n")
    }
    if c < 18 {
        put_buffer(g)
        put(g, "[")
        put_name(g)
        put(g, " & 15] = ")
        put_expr(g, 1)
        return put(g, "\n")
    }
    if c < 22 { return put_writer(g) }
    if c < 27 && g.nfloats > 0 {
        put_float(g)
        put(g, " = ")
        put_float(g)
        put(g, " * 0.5 + float(")
        put_var(g)
        return put(g, " & 255)\n")
    }
    if c < 42 && deep > 0 {
        put(g, "if ")
        put_test(g)
        put(g, " {\n")
        put_block(g, deep - 1, 1 + rnd(g, 3))
        if rnd(g, 2) == 0 {
            put(g, "} else {\n")
            put_block(g, deep - 1, 1 + rnd(g, 3))
        }
        return put(g, "}\n")
    }
    if c < 47 && g.depth > 0 {
        put(g, "if ")
        put_test(g)
        let k = rnd(g, 5)
        if k == 0 {
            put(g, " { return ")
            put_var(g)
            return put(g, " }\n")
        }
        if k < 3 { return put(g, " { break }\n") }
        return put(g, " { continue }\n")
    }
    if c < 62 && deep > 0 && g.depth < 3 { return put_loop(g, deep - 1) }
    put_var(g)
    if rnd(g, 2) == 0 { put(g, " = ") } else { put(g, " += ") }
    put_expr(g, 2)
    return put(g, "\n")
}

fn put_program(mut g: Gen, seed: int) -> int {
    g.len = 0
    g.seed = seed * 7919 + 1
    g.names = 0
    g.depth = 0
    g.nvars = 3 + rnd(g, 32)
    g.nfloats = rnd(g, 5)
    put(g, "fn g(x: int, y: int) -> int { return x * 3 - y }\n")
    put(g, "fn h(x: int, y: int) -> int { mut s = x; if y > x { s = y - 1 }; for z in irange(0, 2) { s += z ^ y }; return s }\n")
    put(g, "fn f(n: int, k0: int, k1: int, mut a: i64_buf, mut b: i64_buf, mut c: i64_buf, mut d: u8_buf, s: str) -> int {\n")
    mut i = 0
    while i < g.nvars {
        put(g, "mut v")
        put_int(g, i)
        put(g, " = ")
        put_int(g, rnd(g, 199) - 99)
        put(g, "\n")
        i += 1
    }
    i = 0
    while i < g.nfloats {
        put(g, "mut f")
        put_int(g, i)
        put(g, " = ")
        put_int(g, i + 1)
        put(g, ".5\n")
        i += 1
    }
    put_loop(g, 2)
    if rnd(g, 3) == 0 { put_loop(g, 1) }
    put(g, "mut m = 0\n")
    i = 0
    while i < g.nvars {
        put(g, "m = m * 31 + v")
        put_int(g, i)
        put(g, "\n")
        i += 1
    }
    i = 0
    while i < g.nfloats {
        put(g, "if f")
        put_int(g, i)
        put(g, " > 100.0 { m += 77 }\n")
        i += 1
    }
    put(g, "for q in irange(0, 16) { m = m * 31 + a[q] + b[q] * 3 + c[q] }\nfor q in irange(0, 32) { m = m * 31 + d[q] }\nreturn m\n}\n")
    put(g, "mut a = i64_buf(16); mut b = i64_buf(16); mut c = i64_buf(16); mut d = u8_buf(32)\n")
    put(g, "for q in irange(0, 16) { a[q] = q * 7 - 30; b[q] = q * q; c[q] = 5 - q; d[q] = q % 5; d[q + 16] = q & 3 }\nlet s = str_from_u8(d, 1, 2)\n")
    return put(g, "let r = f(9, 12345, -7, a, b, c, d, s)\nr * 1000003 + f(14, -3, 99, a, b, c, d, s)\n")
}

fn open_empty(path: str) -> int {
    let fd = io_open(path, 5)
    assert(fd >= 0 && io_truncate(fd, 0) == 0, "cannot write to the work directory")
    return fd
}

// Exit code of the compiler; its output goes to out_p, its messages to err_p
fn answer(rush: str, src_p: str, out_p: str, err_p: str) -> int {
    mut cmd = u8_buf(len(rush) + len(src_p) + 2)
    u8_write_str(cmd, 0, rush)
    u8_write_str(cmd, len(rush) + 1, src_p)
    let fd = open_empty(out_p)
    let efd = open_empty(err_p)
    let rc = io_run(cmd, len(cmd), fd, efd)
    io_close(fd)
    io_close(efd)
    return rc
}

fn read_into(path: str, mut dst: u8_buf) -> int {
    let fd = io_open(path, 0)
    if fd < 0 { return 0 }
    let n = io_read(fd, dst, 0, len(dst))
    io_close(fd)
    return n
}

fn parse_int(s: str) -> int {
    mut v = 0
    for i in irange(0, len(s)) { v = v * 10 + s[i] - 48 }
    return v
}

fn path_in(dir: str, name: str) -> str {
    mut b = u8_buf(len(dir) + len(name) + 1)
    u8_write_str(b, 0, dir)
    b[len(dir)] = 47
    u8_write_str(b, len(dir) + 1, name)
    return io_string(b, 0, len(b))
}

fn fuzz(dir: str, programs: int, seed: int) -> int {
    mut g = Gen { text: u8_buf(1 << 20), len: 0, seed: 0, nvars: 1, nfloats: 0, names: 0, depth: 0, loops: i64_buf(8) }
    let src_p = path_in(dir, "fuzz.r")
    let out_p = path_in(dir, "fuzz.out")
    let err_p = path_in(dir, "fuzz.err")
    mut want = u8_buf(64)
    mut got = u8_buf(64)
    mut ran = 0
    mut s = seed
    while s < seed + programs {
        put_program(g, s)
        let fd = open_empty(src_p)
        assert(io_write(fd, g.text, 0, g.len) == g.len, "short write")
        io_close(fd)
        let rc = answer(io_arg(3), src_p, out_p, err_p)
        let n = read_into(out_p, want)
        mut k = 4
        while k < io_argc() {
            let rc2 = answer(io_arg(k), src_p, out_p, err_p)
            let n2 = read_into(out_p, got)
            mut same = 0
            if rc == rc2 && n == n2 { same = 1 }
            mut j = 0
            while j < n && same != 0 {
                if want[j] != got[j] { same = 0 }
                j += 1
            }
            if same == 0 { return -s - 1 }
            k += 1
        }
        if rc == 0 { ran += 1 }
        s += 1
    }
    return ran
}

let programs = parse_int(io_arg(1))
let ran = fuzz(io_arg(0), programs, parse_int(io_arg(2)))
assert(ran >= 0, "two compilers disagree, see fuzz.r in the work directory")
// A generator whose programs are rejected would test nothing
assert(ran * 10 > programs * 9, "too many generated programs do not compile")
ran
