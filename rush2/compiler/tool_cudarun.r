// tool_cudarun LIBRARY SCRIPT KERNELS.rir
//   plays a script against the launcher (cuda.r) and the imitation of the driver and prints what happens, for tests of
//   everything around the kernels: parts, several tasks, memory that runs out, errors of the driver.
//
//   Commands, one in a line, # begins a comment:
//     open                          opens the library
//     kernel NAME ENV DIMS          compiles @NAME$gpu of KERNELS.rir
//     broken NAME ENV DIMS LINE     the same, but this line of the text is damaged
//     block a BYTES                 a is a block of the runtime;  raw a BYTES  = memory outside of blocks, aligned to 256
//     set a FROM COUNT VALUE STEP   i32 numbers from the host
//     go NAME NX NY NZ TASK ARGS    launch. An argument is a number or a:MODE:BYTES:OFFSET (memory, MODE as in cuda.r)
//     wait TASK                     says how the launches of the task ended
//     show a FROM COUNT             i32 numbers;  sum a FROM COUNT  = their sum
//     keep a BYTES                  nobody changes it any more
//     drop a                        the block goes away
//     log                           calls of the driver since the last time;  count  = counters
//     cost N   stop N               see fakecuda.c
//     name   close

struct Play {
    lib: str, c: Cuda, m: Ir, line: Case,
    at: i64_buf, kind: i64_buf,         // memory a to z: address; 1 = block, 2 = raw
    names: Ints, w: i64_buf, job: i64_buf, env: i64_buf, rel: i64_buf, o: Bytes
}

fn main() -> int {
    mut p = Play {
        lib: io_arg(0), c: cuda_new(), m: ir_new(), line: case_new(),
        at: i64_buf(26), kind: i64_buf(26), names: ints_new(8), w: i64_buf(8), job: i64_buf(8), env: i64_buf(512), rel: i64_buf(1536), o: bytes_new(65536)
    }
    let text = read_file(io_arg(1))
    let source = read_file(io_arg(2))
    if text.n < 0 || source.n < 0 { return play_end(p, "cannot read the files") }
    read_ir(p.m, source)
    if p.m.bad == 0 { verify_ir(p.m) }
    if p.m.bad != 0 {
        put_slice(p.o, p.m.msg.d, 0, p.m.msg.n)
        return play_end(p, "")
    }
    mut i = 0
    while i < text.n {
        mut e = i
        while e < text.n && text.d[e] != 10 { e += 1 }
        case_split(p.line, text, i, e)
        if case_words(p.line) > 0 && text.d[i] != 35 {
            put_str(p.o, "> ")
            put_slice(p.o, text.d, i, e - i)
            put(p.o, 10)
            play_line(p)
        }
        i = e + 1
    }
    write_out(1, p.o)
    return 0
}

fn play_end(mut p: Play, what: str) -> int {
    put_str(p.o, what)
    put(p.o, 10)
    write_out(1, p.o)
    return 2
}

fn play_word(p: Play, i: int, s: str) -> bool { return case_is(p.line, i, s) }
fn play_byte(p: Play, i: int, k: int) -> int { return p.line.t.d[p.line.word.d[2 * i] + k] }

// Number of word i, from character k on; K, M, G multiply. :  ends it
fn play_int(p: Play, i: int, k: int) -> int {
    mut at = p.line.word.d[2 * i] + k
    let end = p.line.word.d[2 * i + 1]
    let minus = p.line.t.d[at] == 45
    if minus { at += 1 }
    mut x = 0
    while at < end && p.line.t.d[at] >= 48 && p.line.t.d[at] <= 57 {
        x = x * 10 + p.line.t.d[at] - 48
        at += 1
    }
    if at < end {
        let ch = p.line.t.d[at]
        if ch == 75 { x = x << 10 }
        if ch == 77 { x = x << 20 }
        if ch == 71 { x = x << 30 }
    }
    return if minus { 0 - x } else { x }
}

// Part k of a word with colons
fn play_part(p: Play, i: int, k: int) -> int {
    let start = p.line.word.d[2 * i]
    let end = p.line.word.d[2 * i + 1]
    mut n = 0
    mut at = start
    while at < end {
        if p.line.t.d[at] == 58 {
            n += 1
            if n == k { return play_int(p, i, at + 1 - start) }
        }
        at += 1
    }
    return 0
}

fn play_find(mut p: Play, name: str) -> int { return cuda_symbol(p.c, cuda_library(p.c, p.lib), name) }

fn play_copy(mut p: Play, to: int, from: int, n: int) {
    p.w[0] = to
    p.w[1] = from
    p.w[2] = n
    host_copy(p.w)
}

fn play_say(mut p: Play, what: str, status: int, wrong: bool) {
    put_str(p.o, what)
    put_int(p.o, status)
    if wrong {
        put_str(p.o, "  ")
        put_slice(p.o, p.c.msg.d, 0, p.c.msg.n)
    }
    put(p.o, 10)
}

fn play_line(mut p: Play) {
    let mem = if case_words(p.line) > 1 { play_byte(p, 1, 0) - 97 } else { 0 }
    if play_word(p, 0, "open") {
        let good = cuda_open(p.c, p.lib)
        play_say(p, "  open ", if good { 0 } else { 2 }, !good)
        if p.c.s.open == 1 { cuda_hooks(p.c, play_find(p, "fake_block_of"), play_find(p, "fake_now"), play_find(p, "fake_stop")) }
    } else if play_word(p, 0, "kernel") || play_word(p, 0, "broken") { play_kernel(p) }
    else if play_word(p, 0, "block") || play_word(p, 0, "raw") {
        let block = play_word(p, 0, "block")
        let n = play_int(p, 2, 0)
        let make = play_find(p, if block { "fake_block_new" } else { "malloc" })
        cuda_c(p.c, make, if block { n } else { n + 256 }, 0, 0, 0, 0)
        p.at[mem] = if block { p.c.h[9] } else { (p.c.h[9] + 255) & (0 - 256) }
        p.kind[mem] = if block { 1 } else { 2 }
    } else if play_word(p, 0, "set") {
        mut i = 0
        while i < play_int(p, 3, 0) {
            p.w[4] = play_int(p, 4, 0) + i * play_int(p, 5, 0)
            play_copy(p, p.at[mem] + 4 * (play_int(p, 2, 0) + i), host_addr_i(p.w) + 32, 4)
            i += 1
        }
    } else if play_word(p, 0, "go") { play_go(p) }
    else if play_word(p, 0, "wait") { play_wait(p) }
    else if play_word(p, 0, "show") || play_word(p, 0, "sum") { play_show(p, mem) }
    else if play_word(p, 0, "keep") { cuda_keep(p.c, p.at[mem], play_int(p, 2, 0)) }
    else if play_word(p, 0, "drop") { play_drop(p, mem) }
    else if play_word(p, 0, "log") { play_log(p) }
    else if play_word(p, 0, "count") {
        let count = play_find(p, "fake_count")
        mut k = 0
        put_str(p.o, "  launches ")
        while k < 11 {
            cuda_c(p.c, count, k, 0, 0, 0, 0)
            if k == 0 || k >= 3 {
                if k == 3 { put_str(p.o, ", bytes in ") }
                if k == 4 { put_str(p.o, " out ") }
                if k == 5 { put_str(p.o, ", objects ") }
                if k > 5 { put(p.o, 32) }
                put_int(p.o, p.c.h[9])
            }
            k += 1
        }
        put(p.o, 10)
    } else if play_word(p, 0, "cost") { cuda_c(p.c, play_find(p, "fake_cost"), play_int(p, 1, 0), 0, 0, 0, 0) }
    else if play_word(p, 0, "stop") { cuda_c(p.c, play_find(p, "fake_stop_at"), play_int(p, 1, 0), 0, 0, 0, 0) }
    else if play_word(p, 0, "name") {
        put_str(p.o, "  ")
        cuda_name(p.c, p.o)
        put(p.o, 10)
    } else if play_word(p, 0, "close") { cuda_close(p.c) }
    else { put_str(p.o, "  unknown command") ; put(p.o, 10) }
}

fn play_kernel(mut p: Play) {
    let s = p.line.word.d[2]
    mut full = bytes_new(64)
    put_slice(full, p.line.t.d, s, p.line.word.d[3] - s)
    put_str(full, "$gpu")
    let name = name_of(p.m.names, full.d, 0, full.n)
    let f = fun_find(p.m, name)
    if f < 0 {
        put_str(p.o, "  no such function")
        put(p.o, 10)
        return
    }
    mut k = gpu_new()
    gpu_expand(k, p.m, f)
    gpu_tidy(k, p.m)
    mut x = ptx_new(80)
    mut text = bytes_new(8192)
    if !ptx_kernel(x, p.m, k.f, name, play_int(p, 2, 0), play_int(p, 3, 0), text) {
        put_slice(p.o, p.m.msg.d, 0, p.m.msg.n)
        put(p.o, 10)
        return
    }
    if play_word(p, 0, "broken") {
        // A word that no assembler knows in the middle of the line
        mut line = play_int(p, 4, 0)
        mut i = 0
        while i < text.n && line > 1 {
            if text.d[i] == 10 { line -= 1 }
            i += 1
        }
        while i < text.n && text.d[i] != 32 { i += 1 }
        if i > 0 && i < text.n { text.d[i - 1] = 63 }
    }
    let n = cuda_kernel(p.c, text)
    ints_push(p.names, name)
    ints_push(p.names, n)
    play_say(p, "  kernel ", n, n < 0)
}

fn play_go(mut p: Play) {
    let s = p.line.word.d[2]
    mut full = bytes_new(64)
    put_slice(full, p.line.t.d, s, p.line.word.d[3] - s)
    put_str(full, "$gpu")
    let name = name_of(p.m.names, full.d, 0, full.n)
    mut k = 0 - 1
    mut i = 0
    while i < p.names.n {
        if p.names.d[i] == name { k = p.names.d[i + 1] }
        i += 2
    }
    mut rows = 0
    i = 6
    while i < case_words(p.line) {
        let ch = play_byte(p, i, 0)
        if ch >= 97 && ch <= 122 {
            let at = p.at[ch - 97] + play_part(p, i, 3)
            p.env[i - 6] = at
            p.rel[3 * rows] = 8 * (i - 6)
            p.rel[3 * rows + 1] = play_part(p, i, 2)
            p.rel[3 * rows + 2] = play_part(p, i, 1)
            rows += 1
        } else {
            p.env[i - 6] = play_int(p, i, 0)
        }
        i += 1
    }
    p.job[0] = host_addr_i(p.env)
    p.job[1] = 8 * (i - 6)
    p.job[2] = host_addr_i(p.rel)
    p.job[3] = rows
    p.job[4] = play_int(p, 2, 0)
    p.job[5] = play_int(p, 3, 0)
    p.job[6] = play_int(p, 4, 0)
    p.job[7] = play_int(p, 5, 0)
    let e = cuda_launch(p.c, k, p.job)
    play_say(p, "  launch ", e, e != 0)
}

fn play_wait(mut p: Play) {
    let status = cuda_wait(p.c, play_int(p, 1, 0))
    play_say(p, "  ended ", status, status == 2)
    if status == 1 {
        put_str(p.o, "  site ")
        put_int(p.o, p.c.rec[0])
        put_str(p.o, " round ")
        mut i = 1
        while i < 6 {
            put_int(p.o, p.c.rec[i])
            put(p.o, 32)
            i += 1
        }
        put(p.o, 10)
    }
}

fn play_show(mut p: Play, mem: int) {
    let sum = play_word(p, 0, "sum")
    let from = play_int(p, 2, 0)
    let n = play_int(p, 3, 0)
    mut total = 0
    mut i = 0
    while i < n {
        p.w[4] = 0
        play_copy(p, host_addr_i(p.w) + 32, p.at[mem] + 4 * (from + i), 4)
        let x = (p.w[4] << 32) >> 32
        total += x
        if !sum {
            put(p.o, 32)
            put_int(p.o, x)
        }
        i += 1
    }
    if sum {
        put_str(p.o, "  ")
        put_int(p.o, total)
    }
    put(p.o, 10)
}

fn play_drop(mut p: Play, mem: int) {
    if p.kind[mem] == 1 {
        cuda_c(p.c, play_find(p, "fake_block_of"), p.at[mem], host_addr_i(p.w) + 32, 0, 0, 0)
        p.w[7] = 0
        play_copy(p, host_addr_i(p.w) + 56, p.w[6], 8)
        if p.w[7] != 0 { cuda_forget(p.c, p.w[7], p.w[4], p.w[5]) }
        cuda_c(p.c, play_find(p, "fake_block_free"), p.at[mem], 0, 0, 0, 0)
    }
    p.kind[mem] = 0
}

fn play_log(mut p: Play) {
    cuda_c(p.c, play_find(p, "fake_log"), 0, 0, 0, 0, 0)
    let from = p.c.h[9]
    mut b = bytes_new(8)
    put(b, 0)
    mut i = 0
    mut fresh = true
    while i < 100000 {
        play_copy(p, host_addr(b.d), from + i, 1)
        if b.d[0] == 0 { break }
        if fresh { put_str(p.o, "  | ") }
        put(p.o, b.d[0])
        fresh = b.d[0] == 10
        i += 1
    }
    cuda_c(p.c, play_find(p, "fake_log_clear"), 0, 0, 0, 0, 0)
}
