// The image writer as a program of its own, for tests and for looking at its results.
//
//   tool_image run OPTIONS              puts a program into memory and runs it
//   tool_image write FILE OPTIONS       writes a program, or a library with -d
//   tool_image session FILE...          several programs in memory at once; each may call the
//                                       exported functions of those in front of it
//   tool_image fuzz SEED TIMES FILE...  links damaged copies of object files, archives, libraries,
//              for a file, a library or the memory, and runs none of it; with -l NAME in the list
//
//   -o FILE    the program: text form of an object (objtext.r); without it _main of the files runs
//   -f FILE    an object file or an archive      -r FILE    the runtime, an object file
//   -l NAME    a library                         -d         write a library
//   -n         leave out the names of functions  -t TIMES   load and run that often
//   -i NAME    install name of the library       -p PATH    where to look for libraries
//   -e         a program exports the symbols of its object files as a library does
//   -x         first of all options: write for Linux, all files are of the format ELF

fn arg_is(i: int, s: str) -> bool {
    let a = io_arg(i)
    if len(a) != len(s) { return false }
    for k in irange(0, len(s)) {
        if a[k] != s[k] { return false }
    }
    return true
}

fn arg_int(i: int) -> int {
    let a = io_arg(i)
    mut v = 0
    for k in irange(0, len(a)) { v = v * 10 + a[k] - 48 }
    return v
}

fn tell(mut b: Bytes) {
    put(b, 10)
    write_out(2, b)
}

struct Tool { entry: int, times: int }

fn tool_file(i: int) -> Bytes {
    mut b = read_file(io_arg(i))
    if b.n < 0 {
        mut s = bytes_new(100)
        put_str(s, "cannot read ")
        put_str(s, io_arg(i))
        tell(s)
        die("stopped")
    }
    return b
}

fn tool_options(mut t: Tool, mut h: Host, mut l: Link, mut m: Ir, mut o: Obj, from: int) {
    mut i = from
    while i < io_argc() {
        if arg_is(i, "-o") {
            i += 1
            t.entry = read_obj(m, o, tool_file(i))
            if m.bad != 0 { tell(m.msg) }
        } else if arg_is(i, "-f") || arg_is(i, "-r") {
            let runtime = arg_is(i, "-r")
            i += 1
            link_file(l, tool_file(i), io_arg(i), runtime)
        } else if arg_is(i, "-l") {
            i += 1
            link_library(h, l, io_arg(i))
        } else if arg_is(i, "-d") {
            l.opts.dylib = true
        } else if arg_is(i, "-x") {
            l.opts.linux = true
        } else if arg_is(i, "-e") {
            l.opts.share = true
        } else if arg_is(i, "-n") {
            l.opts.names = false
        } else if arg_is(i, "-t") {
            i += 1
            t.times = arg_int(i)
        } else if arg_is(i, "-i") {
            i += 1
            put_str(l.opts.install, io_arg(i))
        } else if arg_is(i, "-p") {
            i += 1
            let name = name_of_str(l.names, io_arg(i))
            ints_push(l.opts.rpaths, name)
        } else {
            die("unknown option")
        }
        i += 1
    }
}

// Runs an image and tells how it ended: 0 = finished
fn tool_start(mut h: Host, mut g: Image) -> int {
    mut out = bytes_new(1024)
    let failed = image_start(h, g)
    image_flush(h, g)
    if failed != 0 {
        image_message(h, g, out)
        write_out(2, out)
        return 3
    }
    put_str(out, "result ")
    put_int(out, g.value)
    put(out, 10)
    write_out(1, out)
    return 0
}

fn tool_run(mut t: Tool, mut h: Host, mut l: Link, m: Ir, o: Obj) -> int {
    mut status = 0
    mut i = 0
    while i < t.times && status == 0 {
        mut g = image_load(h, l, m, o, t.entry)
        if l.bad != 0 {
            tell(l.msg)
            return 2
        }
        status = tool_start(h, g)
        image_unload(h, l, g)
        i += 1
    }
    return status
}

// Loads the programs from argument i on, each while those in front of it stay loaded
fn tool_session(mut h: Host, mut l: Link, i: int) -> int {
    if i >= io_argc() { return 0 }
    mut m = ir_new()
    mut o = obj_new()
    let entry = read_obj(m, o, tool_file(i))
    mut g = image_load(h, l, m, o, entry)
    if l.bad != 0 {
        tell(l.msg)
        return 2
    }
    image_publish(l, g)
    mut status = tool_start(h, g)
    if status == 0 { status = tool_session(h, l, i + 1) }
    if status == 0 { status = tool_start(h, g) }
    image_unload(h, l, g)
    return status
}

// ---- damaged files --------------------------------------------------------------------------------
fn random(mut state: Ints, n: int) -> int {
    mut x = state.d[0]
    x = x ^ (x << 13)
    x = x ^ ((x >> 7) & 0x1FFFFFFFFFFFFFF)
    x = x ^ (x << 17)
    state.d[0] = x
    return ((x >> 11) & 0xFFFFFFFFFFFF) % n
}

// Changes a few numbers of a file, most of them near the start, where the tables are described
fn damage(mut state: Ints, mut b: Bytes) {
    mut n = 1 + random(state, 4)
    while n > 0 && b.n >= 8 {
        let reach = if random(state, 3) > 0 { min2(b.n, 1200) } else { b.n }
        let at = random(state, reach)
        let how = random(state, 8)
        if how < 3 {
            b.d[at] = random(state, 256)
        } else if how == 3 {
            b.d[at] = b.d[at] ^ (1 << random(state, 8))
        } else {
            let place = min2(at, b.n - 4) & ~3
            let old = get_u32(b, place)
            mut x = random(state, 1 << 32)
            if how == 4 { x = old + 1 + random(state, 40) }
            if how == 5 { x = old - 1 - random(state, 40) }
            if how == 6 { x = 0x7FFFFFF0 + random(state, 32) }
            set_u32(b, place, x)
        }
        n -= 1
    }
    if random(state, 8) == 0 { b.n = random(state, b.n + 1) }
}

fn is_elf(b: Bytes) -> bool {
    if b.n < 64 { return false }
    return get_u32(b, 0) == ELF_MAGIC()
}

fn is_library(b: Bytes) -> bool {
    if b.n < 64 { return false }
    if is_elf(b) { return b.d[16] == 3 }
    return get_u32(b, 0) == 0xFEEDFACF && get_u32(b, 12) == 6
}

// The files on the command line as they are on the disk, one after the other
struct Samples { all: Bytes, start: Ints, arg: Ints, libs: Ints, state: Ints }

fn samples_read(first: int) -> Samples {
    mut x = Samples { all: bytes_new(65536), start: ints_new(16), arg: ints_new(16), libs: ints_new(16), state: ints_new(8) }
    mut i = first
    while i < io_argc() {
        if arg_is(i, "-l") {
            i += 1
            ints_push(x.libs, i)
        } else {
            let b = tool_file(i)
            ints_push(x.arg, i)
            ints_push(x.start, x.all.n)
            put_slice(x.all, b.d, 0, b.n)
        }
        i += 1
    }
    ints_push(x.start, x.all.n)
    return x
}

// Hands all files to the linker, one of them damaged
fn fuzz_files(mut h: Host, mut l: Link, mut x: Samples, mut b: Bytes) {
    for i in irange(0, x.libs.n) { link_library(h, l, io_arg(x.libs.d[i])) }
    let victim = random(x.state, x.arg.n)
    for i in irange(0, x.arg.n) {
        b.n = 0
        put_slice(b, x.all.d, x.start.d[i], x.start.d[i + 1] - x.start.d[i])
        let library = is_library(b)
        if i == victim { damage(x.state, b) }
        if library {
            let at = l.files.bytes.n
            put_slice(l.files.bytes, b.d, 0, b.n)
            let id = name_of_str(l.names, "library")
            if l.opts.linux { elf_lib_enter(l, at, b.n, id) } else { link_lib_enter(l, at, b.n, id, 0) }
        } else {
            link_file(l, b, io_arg(x.arg.d[i]), false)
        }
    }
}

fn tool_fuzz(mut h: Host, mut l: Link, m: Ir, o: Obj) -> int {
    mut x = samples_read(3)
    x.state.d[0] = arg_int(1) * 7919 + 88172645463325252
    let times = arg_int(2)
    mut b = bytes_new(65536)
    mut name = bytes_new(8)
    put_str(name, "fuzz")
    mut g = image_new(l)
    // The files are all for the system of the first one, an archive is recognized by its option
    put_slice(b, x.all.d, 0, min2(x.all.n, 64))
    let linux = is_elf(b)
    mut linked = 0
    mut round = 0
    while round < times {
        link_reset(l)
        let how = random(x.state, 3)
        l.opts.linux = linux
        l.opts.dylib = how == 0
        fuzz_files(h, l, x, b)
        if how == 2 {
            if image_link(h, l, g, m, o, 0 - 1) {
                linked += 1
                image_unmap(h, l, g)
            }
        } else if link_make(h, l, m, o, 0 - 1, name) {
            linked += 1
        }
        round += 1
    }
    b.n = 0
    put_int(b, times)
    put_str(b, " damaged files, linked in spite of it ")
    put_int(b, linked)
    put(b, 10)
    write_out(1, b)
    return 0
}

fn main() -> int {
    mut h = host_new()
    mut l = link_new(h)
    mut m = ir_new()
    mut o = obj_new()
    mut t = Tool { entry: 0 - 1, times: 1 }
    if io_argc() < 2 { die("usage: tool_image run | write | session | fuzz, see tool_image.r") }
    if arg_is(0, "session") { return tool_session(h, l, 1) }
    if arg_is(0, "fuzz") { return tool_fuzz(h, l, m, o) }
    if arg_is(0, "run") {
        tool_options(t, h, l, m, o, 1)
        if l.bad == 0 && m.bad == 0 { return tool_run(t, h, l, m, o) }
    } else if arg_is(0, "write") {
        tool_options(t, h, l, m, o, 2)
        if l.bad == 0 && m.bad == 0 {
            if link_write(h, l, m, o, t.entry, io_arg(1)) { return 0 }
        }
    } else {
        die("unknown command")
    }
    if l.bad != 0 { tell(l.msg) }
    return 1
}
