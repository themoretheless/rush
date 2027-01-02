// One compilation, from texts to a checked program: files of the program and of the library, rounds of repairs, places in the text of the
// author, the time of every step. Contract: docs/driver.md
//
//   job_new() -> Job
//   job_library(mut j, dir) -> bool             the library: what lies inside of this program, or the folder dir when it is not empty
//   job_open(mut j, path) -> bool               the program: a file, or the package it belongs to, or a folder
//   job_file(mut j, name, text) -> int          a text that is no file
//   job_front(mut j, deep) -> Front             reads, collects, checks; certain repairs are applied and everything is read again
//   job_step(mut j, name)                       what was done since the last call is the step `name`
//
// The texts lie in the job, so that every round reads them into new tables. The files in front of j.lib are the library.

struct JobSteps { name: Bytes, from: Ints, cpu: Ints, ins: Ints }

// Local packages are separate, untrusted compilation units. Each row
// points into names: alias start, path start, end, device, file id, busy.
struct JobDeps { names: Bytes, rows: Ints, problem: Bytes, own: int, project: Bytes }

fn job_deps_new() -> JobDeps {
    return JobDeps { names: bytes_new(64), rows: ints_new(16), problem: bytes_new(64), own: 0 - 1, project: bytes_new(32) }
}

struct Job {
    h: Host,
    name: Bytes, nfrom: Ints, nsize: Ints,      // files: name
    text: Bytes, tfrom: Ints, tsize: Ints,      // text as it is now, zero-based in `text`
    afrom: Ints, asize: Ints,                   // text of the author
    lib: int, main: int,                        // number of files of the library; file that was named, -1 = none
    home: Bytes,                                // folder in which embed() finds files, like root
    root: Bytes,                                // folder of the package with a slash at the end; what its module names leave out
    rounds: int,                                // rounds that changed a text
    rec: int,                                   // recorded copies (record.r): 0 when a call asks for them, 1 they stand in the texts, 2 never
    rows: Ints, edits: Ints,                    // changes in their order: rows (file, first, number of triples); triples of fixes_apply
    path: Bytes, info: i64_buf,                 // scratch
    msg: Bytes,                                 // why something failed
    steps: JobSteps, deps: JobDeps,
    cpu: int, ins: int,                         // at the last call of job_step
    tab: Bytes,                                 // decompressed rush_tables when valid, n == 0 when none
    dotr: bool,                                 // files that end with .r are read too (job_dotr)
    target: int,                                // Vars.target of the checker: 0 = this machine, 2 = Linux on ARM64, 5 = Windows on x86-64
    cases: int, seed: int,                      // inputs of a test, the seed of all: rush test --cases, --seed
    kept: Bytes                                 // values of the constants of the library that lies inside of this program, empty for any other library
    // Address of the tables that the front end has after reading that library (snap.r), 0 = none; the library is then not read
}

fn job_new() -> Job {
    return Job { h: host_new(), name: bytes_new(4096), nfrom: ints_new(64), nsize: ints_new(64), text: bytes_new(65536), tfrom: ints_new(64), tsize: ints_new(64),
                 afrom: ints_new(64), asize: ints_new(64), lib: 0, main: 0 - 1, home: bytes_new(16), root: bytes_new(16), rounds: 0, rec: 0, rows: ints_new(16), edits: ints_new(64),
                 path: bytes_new(1024), info: i64_buf(64), msg: bytes_new(200),
                 steps: JobSteps { name: bytes_new(200), from: ints_new(32), cpu: ints_new(32), ins: ints_new(32) }, deps: job_deps_new(),
                 cpu: 0, ins: 0, tab: bytes_new(8), dotr: false, target: 0, cases: 256, seed: 20250101, kept: bytes_new(8) }
}

// Does the path begin at a root, so that the working directory does not matter? On Windows: C:/, C: or //machine/share
fn path_whole(p: Bytes) -> bool {
    if p.n > 0 { if p.d[0] == 47 { return true } }
    if !host_windows() || p.n < 2 { return false }
    return p.d[1] == 58 && (bor(p.d[0], 32) >= 97 && bor(p.d[0], 32) <= 122)
}

// ---- files of the system ------------------------------------------------------------------------------------------------------
// The routines of the runtime (docs/system.md): zero or more, or minus the number of an error
fn file_open(mut h: Host, path: Bytes, how: int) -> int { return host_c(h, "rt_any_open", host_addr(path.d), path.n, how, 420) }

// 0 = there is nothing, 1 a file, 2 a folder, 3 something else. info[1] is the size
fn file_kind(mut h: Host, path: Bytes, info: i64_buf) -> int {
    if host_c(h, "rt_any_info", host_addr(path.d), path.n, host_addr_i(info), 1) != 0 { return 0 }
    return if info[0] == 1 || info[0] == 2 { info[0] } else { 3 }
}

// Makes folder `path` for the user alone when it is missing. True: it is a folder, no link, it belongs to the user, and nobody else may look into it
// or write there. What the compiler keeps in such a place is run later, so nothing less will do
fn folder_private(mut h: Host, path: Bytes, info: i64_buf) -> bool {
    mut name = bytes_new(path.n + 1)
    put_slice(name, path.d, 0, path.n)
    put(name, 0)
    host_c(h, "mkdir", host_addr(name.d), 448, 0, 0)
    // read, folder, no link at the end
    let fd = file_open(h, path, 1 + 64 + 128)
    if fd < 0 { return false }
    let known = host_c(h, "rt_fd_info", fd, host_addr_i(info), 0, 0) == 0
    host_c(h, "rt_fd_close", fd, 0, 0, 0)
    // Words of the information (runtime/arm64/sys.inc): 0 = kind, 9 = rights, 10 = owner
    return known && info[0] == 2 && info[10] == (host_c(h, "geteuid", 0, 0, 0, 0) & 4294967295) && (info[9] & 63) == 0
}

// The bytes of a file; n < 0: minus the number of the error. At most 16 MiB (spec 7.5)
fn file_bytes(mut h: Host, path: Bytes) -> Bytes {
    mut b = bytes_new(65536)
    let fd = file_open(h, path, 1)
    if fd < 0 { b.n = fd ; return b }
    while b.n <= 16777216 {
        bytes_room(b, 65536)
        let k = host_c(h, "rt_fd_read", fd, host_addr(b.d) + b.n, len(b.d) - b.n, 0)
        if k < 0 { b.n = k ; break }
        if k == 0 { break }
        b.n += k
    }
    host_c(h, "rt_fd_close", fd, 0, 0, 0)
    if b.n > 16777216 { b.n = 0 - 27 }
    return b
}

// The new text of a file: written beside it, then renamed, so nobody ever sees half of it. 0 or minus the number of an error
fn file_write(mut h: Host, path: Bytes, text: Bytes, mode: int) -> int {
    mut other = bytes_new(path.n + 16)
    put_slice(other, path.d, 0, path.n)
    put_str(other, ".rush-")
    put_int(other, host_c(h, "getpid", 0, 0, 0, 0))
    let fd = file_open(h, other, 2 + 8 + 32)
    if fd < 0 { return fd }
    mut bad = 0
    if text.n > 0 { bad = min2(0, host_c(h, "rt_fd_write", fd, host_addr(text.d), text.n, 0)) }
    if mode != 0 { host_c(h, "rt_fd_mode", fd, mode, 0, 0) }
    host_c(h, "rt_fd_close", fd, 0, 0, 0)
    put(other, 0)
    mut to = bytes_new(path.n + 1)
    put_slice(to, path.d, 0, path.n)
    put(to, 0)
    if bad == 0 { if (host_c(h, "rename", host_addr(other.d), host_addr(to.d), 0, 0) & 0xFFFFFFFF) != 0 { bad = 0 - 5 } }
    if bad != 0 { host_c(h, "unlink", host_addr(other.d), 0, 0, 0) }
    return bad
}

fn put_error(mut b: Bytes, mut h: Host, code: int) {
    mut t = bytes_new(200)
    let n = host_c(h, "rt_error_text", 0 - code, host_addr(t.d), 200, 0)
    if n > 0 { t.n = n ; put_slice(b, t.d, 0, n) } else { put_str(b, "error ") ; put_int(b, 0 - code) }
}

fn copy_of(b: Bytes) -> Bytes {
    mut c = bytes_new(b.n)
    put_slice(c, b.d, 0, b.n)
    return c
}

fn ends_with(b: Bytes, s: str) -> bool {
    let n = len(s)
    if b.n < n { return false }
    for i in irange(0, n) { if b.d[b.n - n + i] != s[i] { return false } }
    return true
}

// Entries of a folder into the list of names (each with a slash at the end when it is a folder); what begins with a dot is left out
fn folder_list(mut h: Host, path: Bytes, mut names: Bytes, mut at: Ints) -> int {
    mut here = bytes_new(path.n + 2)
    if path.n == 0 { put(here, 46) } else { put_slice(here, path.d, 0, path.n) }
    let fd = file_open(h, here, 1 + 64)
    if fd < 0 { return fd }
    mut area = i64_buf(8192)
    mut words = u8_buf(8)
    mut v = i64_buf(3)
    mut n = 0
    while true {
        n = host_c(h, "rt_dir_read", fd, host_addr_i(area), 65536, 0)
        if n <= 0 { break }
        mut p = 0
        for i in irange(0, n) {
            let kind = area[p]
            let size = area[p + 4]
            bytes_room(names, size + 1)
            v[0] = host_addr(names.d) + names.n
            v[1] = host_addr_i(area) + 8 * p + 40
            v[2] = size
            host_copy(v)
            if names.d[names.n] != 46 {
                ints_push(at, names.n)
                names.n += size
                if kind == 2 { put(names, 47) }
            }
            p += 5 + (size + 7) / 8
        }
    }
    host_c(h, "rt_fd_close", fd, 0, 0, 0)
    ints_push(at, names.n)
    return min2(n, 0)
}

// ---- the files of a compilation ---------------------------------------------------------------------------------------------------
fn job_file(mut j: Job, name: Bytes, text: Bytes) -> int {
    let id = ints_push(j.nfrom, j.name.n)
    ints_push(j.nsize, name.n)
    put_slice(j.name, name.d, 0, name.n)
    ints_push(j.tfrom, j.text.n)
    ints_push(j.tsize, text.n)
    ints_push(j.afrom, j.text.n)
    ints_push(j.asize, text.n)
    put_slice(j.text, text.d, 0, text.n)
    return id
}

fn job_fail(mut j: Job, name: Bytes, code: int) -> bool {
    j.msg.n = 0
    put_str(j.msg, "error: ")
    put_slice(j.msg, name.d, 0, name.n)
    if code == 0 - 27 { put_str(j.msg, " is larger than 16 MiB") }
    else {
        put_str(j.msg, " cannot be read: ")
        put_error(j.msg, j.h, code)
    }
    return false
}

fn job_read_file(mut j: Job, path: Bytes, name: Bytes) -> int {
    let text = file_bytes(j.h, path)
    if text.n < 0 {
        job_fail(j, path, text.n)
        return 0 - 1
    }
    return job_file(j, name, text)
}

// All *.rush below a folder, and *.r when dotr is set, in the order of their names. dir ends with a slash or is empty; prefix stands in front of the names.
// A folder with a rush.toml of its own is another package
fn job_folder(mut j: Job, dir: Bytes, prefix: Bytes, depth: int) -> bool {
    mut names = bytes_new(4096)
    mut at = ints_new(64)
    let bad = folder_list(j.h, dir, names, at)
    if bad < 0 { return job_fail(j, dir, bad) }
    let order = names_order(names, at)
    mut p = bytes_new(256)
    mut q = bytes_new(256)
    for i in irange(0, order.n) {
        let from = at.d[order.d[i]]
        let size = at.d[order.d[i] + 1] - from
        p.n = 0 ; put_slice(p, dir.d, 0, dir.n) ; put_slice(p, names.d, from, size)
        q.n = 0 ; put_slice(q, prefix.d, 0, prefix.n) ; put_slice(q, names.d, from, size)
        if names.d[from + size - 1] == 47 {
            if depth > 30 || job_has(j, p, "rush.toml") { continue }
            if !job_folder(j, p, q, depth + 1) { return false }
        }
        else if ends_with(p, ".rush") { if job_read_file(j, p, q) < 0 { return false } }
        else if j.dotr && ends_with(p, ".r") {
            put_str(p, "ush")
            let two = file_kind(j.h, p, j.info) == 1
            p.n -= 3
            if two {
                j.msg.n = 0
                put_str(j.msg, "error: ")
                put_slice(j.msg, p.d, 0, p.n)
                put_str(j.msg, " stands beside a file of the same name that ends with .rush; a module is one file")
                return false
            }
            if job_read_file(j, p, q) < 0 { return false }
        }
    }
    return true
}

// A program whose main file is main.r has its modules in files that end with .r or .rush. With main.rush, files that end with .r are left alone:
// they may be old ones, or of another language
fn job_dotr(mut j: Job, dir: Bytes) -> bool { return job_has(j, dir, "main.r") && !job_has(j, dir, "main.rush") }

fn is_main(path: Bytes, name: str) -> bool {
    if !ends_with(path, name) { return false }
    let n = path.n - len(name)
    if n == 0 { return true }
    return path.d[n - 1] == 47
}

// The numbers of names in the order of their bytes
fn names_order(names: Bytes, at: Ints) -> Ints {
    mut order = ints_new(max2(8, at.n))
    for i in irange(0, at.n - 1) {
        ints_push(order, i)
        mut k = i
        while k > 0 {
            if !name_less(names, at, i, order.d[k - 1]) { break }
            order.d[k] = order.d[k - 1]
            k -= 1
        }
        order.d[k] = i
    }
    return order
}

fn name_less(names: Bytes, at: Ints, a: int, b: int) -> bool {
    let na = at.d[a + 1] - at.d[a]
    let nb = at.d[b + 1] - at.d[b]
    for i in irange(0, min2(na, nb)) {
        let x = names.d[at.d[a] + i]
        let y = names.d[at.d[b] + i]
        if x != y { return x < y }
    }
    return na < nb
}

// Does the folder have this file? dir ends with a slash or is empty
fn job_has(mut j: Job, dir: Bytes, name: str) -> bool {
    j.path.n = 0
    put_slice(j.path, dir.d, 0, dir.n)
    put_str(j.path, name)
    return file_kind(j.h, j.path, j.info) == 1
}

// ---- the library ---------------------------------------------------------------------------------------------------------------------
// Inside of this program it is one block: for each file a line "name bytes", its text and a line end (tools/parts.sh)
// whole: the texts are wanted and nothing that was computed from them
fn job_library(mut j: Job, dir: Bytes, whole: bool) -> bool {
    if dir.n > 0 {
        mut d = bytes_new(dir.n + 1)
        put_slice(d, dir.d, 0, dir.n)
        if d.d[d.n - 1] != 47 { put(d, 47) }
        mut prefix = bytes_new(8)
        put_str(prefix, "std/")
        if !job_folder(j, d, prefix, 0) { return false }
    } else {
        j.kept = back_inside(j.h, "rush_values", "rush_values_end")
        let std = back_inside(j.h, "rush_std", "rush_std_end")
        if !whole {
            j.tab = back_inside(j.h, "rush_tables", "rush_tables_end")
            if !snap_check(host_addr(j.tab.d), j.tab.n, host_addr(std.d), std.n) {
                j.tab.n = 0
            }
        } else {
            j.tab.n = 0
        }
        job_inside_bytes(j, std)
    }
    j.lib = j.nfrom.n
    if j.lib == 0 { put_str(j.msg, "error: this program was built without a library; name its folder with --std") }
    return j.lib > 0
}

// The files of the library that lies inside of this program. When its tables are there, only their names: nobody reads the texts
fn job_inside_bytes(mut j: Job, b: Bytes) {
    mut p = 0
    while p < b.n {
        mut name = bytes_new(64)
        while p < b.n && b.d[p] != 32 { put(name, b.d[p]) ; p += 1 }
        p += 1
        mut size = 0
        while p < b.n && b.d[p] != 10 { size = size * 10 + b.d[p] - 48 ; p += 1 }
        p += 1
        mut text = bytes_new(16)
        if j.tab.n == 0 { put_slice(text, b.d, p, min2(size, b.n - p)) }
        p += size + 1
        job_file(j, name, text)
    }
}

// ---- the program ----------------------------------------------------------------------------------------------------------------------
// The folder part of a path, with its slash
fn folder_of(path: Bytes) -> Bytes {
    mut d = bytes_new(path.n + 4)
    mut n = 0
    for i in irange(0, path.n) { if path.d[i] == 47 { n = i + 1 } }
    put_slice(d, path.d, 0, n)
    return d
}

// A file alone, unless it belongs to a package: the folder with rush.toml around it, or its own folder when it is called main.rush
// `rush test std/image.rush`: a file with the name of a module of the library is worked on. It stands in the place of the one in the library,
// so that it keeps its rights and the others see it. The name is what follows the last folder std
fn job_replaces(mut j: Job, path: Bytes) -> bool {
    for i in irange(0, j.lib) {
        let n = j.nsize.d[i]
        if n > path.n { continue }
        if path.n > n { if path.d[path.n - n - 1] != 47 { continue } }
        mut same = true
        for k in irange(0, n) { if path.d[path.n - n + k] != j.name.d[j.nfrom.d[i] + k] { same = false } }
        if !same { continue }
        if j.tab.n != 0 {
            // Its tables hold the old text: the library is read after all
            let own = copy_of(path)
            j.nfrom.n = 0 ; j.nsize.n = 0 ; j.tfrom.n = 0 ; j.tsize.n = 0 ; j.afrom.n = 0 ; j.asize.n = 0 ; j.name.n = 0 ; j.text.n = 0
            j.tab.n = 0
            let std = back_inside(j.h, "rush_std", "rush_std_end")
            job_inside_bytes(j, std)
            if job_read_file(j, own, own) < 0 { return false }
        }
        let last = j.nfrom.n - 1
        j.tfrom.d[i] = j.tfrom.d[last]
        j.tsize.d[i] = j.tsize.d[last]
        j.afrom.d[i] = j.afrom.d[last]
        j.asize.d[i] = j.asize.d[last]
        j.nfrom.n = last ; j.nsize.n = last ; j.tfrom.n = last ; j.tsize.n = last ; j.afrom.n = last ; j.asize.n = last
        j.main = i
        // Another library than the one whose constants were computed
        j.kept.n = 0
        j.tab.n = 0
        return true
    }
    return true
}

fn job_open(mut j: Job, path: Bytes) -> bool {
    let kind = file_kind(j.h, path, j.info)
    if kind == 0 {
        j.msg.n = 0
        put_str(j.msg, "error: there is no file ")
        put_slice(j.msg, path.d, 0, path.n)
        return false
    }
    mut dir = bytes_new(path.n + 4)
    if kind == 2 {
        put_slice(dir, path.d, 0, path.n)
        if dir.d[dir.n - 1] != 47 { put(dir, 47) }
        if dir.n == 2 && dir.d[0] == 46 { dir.n = 0 }
    } else { dir = folder_of(path) }
    let whole = kind == 2 || is_main(path, "main.rush") || is_main(path, "main.r")
    let found = job_package(j, dir)
    j.home.n = 0
    if found { put_slice(j.home, j.root.d, 0, j.root.n) } else { put_slice(j.home, dir.d, 0, dir.n) }
    if !found && !whole {
        j.main = job_read_file(j, path, path)
        return j.main >= 0 && job_replaces(j, path)
    }
    if !found { j.root.n = 0 ; put_slice(j.root, dir.d, 0, dir.n) }
    mut root = bytes_new(j.root.n + 1)
    put_slice(root, j.root.d, 0, j.root.n)
    j.dotr = (kind == 1 && is_main(path, "main.r")) || job_dotr(j, root)
    if !job_folder(j, root, root, 0) { return false }
    // The file that was named, or main.rush, or main.r
    mut want = bytes_new(path.n + 16)
    if kind == 2 { put_slice(want, dir.d, 0, dir.n) ; put_str(want, if job_dotr(j, dir) { "main.r" } else { "main.rush" }) } else { put_slice(want, path.d, 0, path.n) }
    for i in irange(j.lib, j.nfrom.n) { if j.nsize.d[i] == want.n { if same_part(j.name, j.nfrom.d[i], want) { j.main = i } } }
    if kind == 1 && j.main < 0 { j.main = job_read_file(j, path, path) }
    return true
}

fn same_part(b: Bytes, at: int, t: Bytes) -> bool {
    for i in irange(0, t.n) { if b.d[at + i] != t.d[i] { return false } }
    return true
}

// Looks for rush.toml in dir and the folders above it, first in the path as it was written, then above the working directory
fn job_package(mut j: Job, dir: Bytes) -> bool {
    mut d = bytes_new(dir.n + 64)
    put_slice(d, dir.d, 0, dir.n)
    while true {
        if job_has(j, d, "rush.toml") {
            j.root.n = 0
            put_slice(j.root, d.d, 0, d.n)
            return true
        }
        if d.n <= 1 { break }
        d.n -= 1
        while d.n > 0 && d.d[d.n - 1] != 47 { d.n -= 1 }
    }
    if path_whole(dir) { return false }
    d.n = 0
    for i in irange(0, 12) {
        put_str(d, "../")
        if job_has(j, d, "rush.toml") {
            j.root.n = 0
            put_slice(j.root, d.d, 0, d.n)
            return true
        }
    }
    return false
}

// The file `name` below the folder of package p, for consts_embed.r. The routine of the runtime refuses links and .. on the way in the same
// call that opens, and gives nothing but files and folders
fn embed_open(mut f: Front, p: int, name: Bytes, mut to: Bytes) -> int {
    if p == 1 { return EO_MISSING() }
    if p != 0 { return EO_LOCK() }                      // there are no packages of others yet, so no hash covers it
    mut h = host_new()
    mut dir = bytes_new(f.src.home.n + 8)
    if f.src.home.n == 0 { put(dir, 46) } else { put_slice(dir, f.src.home.d, 0, f.src.home.n) }
    let folder = file_open(h, dir, 1 + 64)
    if folder < 0 { return EO_FAILED() }
    let fd = host_c(h, "rt_path_open", folder, host_addr(name.d), name.n, 1)
    host_c(h, "rt_fd_close", folder, 0, 0, 0)
    if fd < 0 { return if fd == 0 - 2 { EO_MISSING() } else if fd == 0 - 62 { EO_LINK() } else { EO_FAILED() } }
    mut k = 1
    while k > 0 && to.n <= EMBED_MOST() {
        bytes_room(to, 65536)
        k = host_c(h, "rt_fd_read", fd, host_addr(to.d) + to.n, len(to.d) - to.n, 0)
        if k > 0 { to.n += k }
    }
    host_c(h, "rt_fd_close", fd, 0, 0, 0)
    return if k < 0 { EO_FAILED() } else if to.n > EMBED_MOST() { EO_LARGE() } else { EO_GOOD() }
}

// ---- the front end ---------------------------------------------------------------------------------------------------------------------
// Files from..to of the job: one package, whose files all go through the lexer before the first one is parsed
fn job_read(mut j: Job, mut f: Front, mut lx: Lexer, mut p: Parser, from: int, to: int) {
    let first = f.src.starts.n - from
    p.own = first + from
    mut t = bytes_new(65536)
    for i in irange(from, to) {
        t.n = 0
        put_slice(t, j.text.d, j.tfrom.d[i], j.tsize.d[i])
        file_add(f, name_of(f.nm, j.name.d, j.nfrom.d[i], j.nsize.d[i]), t)
    }
    for k in irange(first + from, first + to) { lex_file(f, lx, k) }
    job_step(j, "lex")
    for m in irange(first + from, first + to) {
        ints_push(f.mods, parse_file(f, p, m))
        ints_push(f.modfile, m)
    }
    job_step(j, "parse")
}

// Library, then program, up to the declarations
// The library read from its texts, up to its declarations
fn job_collect_library(mut j: Job, mut f: Front, deep: int) {
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    job_read(j, f, lx, p, 0, j.lib)
    collect(f)
    // What is wrong with the library itself concerns whoever checks the library: tests/std.sh
    if deep == 0 { diags_drop(f, 0) }
    // Its tokens have served: whoever reads tokens begins at the first one of his file. They were a third of the tables that lie inside
    f.src.tk.n = 0 ; f.src.ts.n = 0 ; f.src.te.n = 0 ; f.src.tv.n = 0 ; f.src.tnl.n = 0
    job_step(j, "collect")
}

fn job_own_end(j: Job) -> int { return if j.deps.own < 0 { j.nfrom.n } else { j.deps.own } }

fn job_package_roots(mut f: Front, d: JobDeps) {
    mut k = 0
    while k < d.rows.n {
        let p = 2 + k / 6
        let a = d.rows.d[k]
        let b = d.rows.d[k + 1]
        let c = d.rows.d[k + 2]
        let name = name_of(f.nm, d.names.d, a, b - a)
        let prefix = name_of(f.nm, d.names.d, b, c - b)
        let node = node_new(f, name, 0, p)
        ints_push(f.ix.roots, prefix)
        ints_push(f.ix.roots, p)
        ints_push(f.ix.roots, node)
        k += 6
    }
}

fn job_reserved_name(mut f: Front, name: int, at: int, package: bool) {
    if name != f.ix.nname.d[1] && tab_first(f.ix.tab, KT_CHILD(1), name) < 0 { return }
    // Loose files may have neighbours with the same name as an optional
    // library module. Reserve the language and compiler integrations
    // (check_lib.r) even there. A manifest opts into the full module set.
    if !package && name != f.ix.nname.d[1] && !name_is(f.nm, name, "core") &&
       !name_is(f.nm, name, "json") && !name_is(f.nm, name, "sql") && !name_is(f.nm, name, "http") { return }
    err(f, 802, at, at + 1)
    tell_name(f, name)
    say(f, " is a library module. Choose another file or package name")
}

fn job_package_check(j: Job, mut f: Front) {
    if j.lib >= j.nfrom.n { return }
    let main = if j.main >= j.lib { j.main } else { j.lib }
    let list = f.mods.d[main]
    let at = if list_len(f.ast, list) > 0 { f.ast.at.d[list_at(f.ast, list, 0)] } else { f.src.starts.d[main] }
    if j.deps.problem.n != 0 {
        err(f, 803, at, at + 1)
        put_slice(f.dg.text, j.deps.problem.d, 0, j.deps.problem.n)
    }
    if j.deps.project.n > 0 {
        let name = name_of(f.nm, j.deps.project.d, 0, j.deps.project.n)
        job_reserved_name(f, name, at, true)
    }
    for i in irange(0, j.deps.rows.n / 6) {
        let name = f.ix.nname.d[root_of(f, i + 2)]
        job_reserved_name(f, name, at, true)
    }
    for m in irange(j.lib, j.nfrom.n) {
        if m == j.main { continue }
        let node = f.ix.mnode.d[m]
        if f.ix.nup.d[node] != root_of(f, f.ix.mpkg.d[m]) { continue }
        let name = f.ix.nname.d[node]
        job_reserved_name(f, name, at, j.deps.own >= 0)
        if f.ix.mpkg.d[m] == 0 && f.ix.npkg.d[node] > 1 {
            err(f, 802, at, at + 1)
            tell_name(f, name)
            say(f, " is also a dependency. Choose another module name")
        }
    }
}

fn job_collect(mut j: Job, mut f: Front, deep: int) {
    if j.main >= 0 && j.main < j.lib { f.src.mine = j.main }
    if deep == 0 && j.tab.n != 0 { snap_read(f, host_addr(j.tab.d)) ; job_step(j, "tables") } else { job_collect_library(j, f, deep) }
    // The first node that does not belong to the library
    f.src.own = f.ast.k.n
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    put_slice(f.src.home, j.home.d, 0, j.home.n)
    // Names of modules begin below the folder of the program: one further up may be called like a module of the library
    if j.home.n > 0 {
        words_init(f)
        ints_push(f.ix.roots, name_of(f.nm, j.home.d, 0, j.home.n))
        ints_push(f.ix.roots, 0)
        ints_push(f.ix.roots, 0)
    }
    job_package_roots(f, j.deps)
    job_read(j, f, lx, p, j.lib, j.nfrom.n)
    collect(f)
    job_package_check(j, f)
    job_step(j, "collect")
}

// deep, how much of the library is looked at: 0 = what the program reaches, declarations as well as bodies, so a mistake in a module that
// a program does not use does not refuse it; 1 = all signatures; 2 = all bodies too
fn job_new_front(j: Job) -> Front {
    mut f = front_new()
    f.va.lenient = 1
    f.va.target = j.target
    put_slice(f.va.kept, j.kept.d, 0, j.kept.n)
    ints_push(f.opt, j.cases)
    ints_push(f.opt, j.seed)
    return f
}
fn job_front(mut j: Job, deep: int) -> Front {
    mut f = job_new_front(j)
    while true {
        job_collect(j, f, deep)
        // Spellings of other languages are written anew before anything is checked: the tree is made for reading on only
        if j.rounds < 8 && job_foreign(f) {
            if job_spell(j) {
                f = job_new_front(j)
                continue
            }
        }
        if deep > 0 { sig_all(f, 1) }
        for i in irange(0, j.deps.rows.n / 6) { sig_all(f, i + 2) }
        sig_all(f, 0)
        job_step(j, "signatures")
        check_program(f, deep > 1)
        say_end(f)
        job_step(j, "check")
        // Lengths in types that had to be computed first: the same sources once more (consts_len.r)
        if lens_more(f) { f = lens_front(f) ; continue }
        // Derivatives: recorded copies of the functions stand in the texts from now on (record.r)
        if f.dg.errors.n == 0 && j.rec == 0 && record_calls(f, j.lib) {
            if !job_record(j, f) { break }
            j.rounds += 1
            f = job_new_front(j)
            continue
        }
        if f.dg.errors.n == 0 || j.rounds >= 8 || !job_repair(j, f, 0) { break }
        j.rounds += 1
        f = job_new_front(j)
    }
    if f.dg.errors.n == 0 { sums_check(f) }
    if f.dg.errors.n == 0 { secret_check(f) ; job_step(j, "secrets") }
    if j.rec == 2 && f.dg.errors.n == 0 { fix_struct_names(f, j.lib) ; job_fix_spellings(f) }
    if j.rounds > 0 { job_told(j, f) }
    return f
}

// A lower-case structure name is accepted while editing. For `fix`
// recognise its type annotations, constructor calls and patterns after
// resolution. A blind rename would also change fields, values and imports.
fn struct_spelling(f: Front, n: int, mut roles: Table) {
    let k = f.ast.k.d[n]
    let rf = rk(f.ast.rf.d[n])
    mut p = 0
    if k == Y_NAME() || k == P_CTOR() { p = f.ast.a.d[n] }
    if k == N_CALL() && rf == RK_NEW() { p = callee(f, n) }
    if (k == N_NAME() || k == N_FIELD() || k == N_INST()) && rf == RK_TYPE() { p = n }
    if p == 0 { return }
    if f.ast.k.d[p] == N_INST() { p = f.ast.a.d[p] }
    if f.ast.k.d[p] != N_NAME() && f.ast.k.d[p] != N_FIELD() { return }
    mut t = ty_head(f.ty, f.ast.ty.d[n])
    if f.ty.kind.d[t] == K_META() { t = ty_head(f.ty, f.ty.a.d[t]) }
    if f.ty.kind.d[t] != K_NOM() { return }
    let d = f.ty.a.d[t]
    let name = last_name(f, p)
    if f.de.name.d[d] != name || tab_get(roles, 0, name) != d { return }
    let at = if f.ast.k.d[p] == N_FIELD() { name_at(f, p) } else { f.ast.at.d[p] }
    tab_add(roles, 1, at, d)
}

fn fix_struct_names(mut f: Front, first: int) {
    if first >= f.src.starts.n || f.dg.errors.n != 0 { return }
    let start = f.src.starts.d[first]
    mut roles = table_new()
    mut names = ints_new(4)
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] != D_STRUCT() || decl_at(f, d) < start { continue }
        let name = f.de.name.d[d]
        let c = name_first(f, name)
        if c < 97 || c > 122 { continue }
        if tab_get(roles, 0, name) != 0 { tab_add(roles, 2, name, 1) ; continue }
        mut b = bytes_new(32)
        put_name(b, f.nm, name)
        b.d[0] = c - 32
        let upper = name_of(f.nm, b.d, 0, b.n)
        if tab_get(f.ix.tab, KT_PRELUDE(), upper) != 0 { continue }
        ints_push(names, name)
        tab_add(roles, 0, name, d)
        tab_add(roles, 1, decl_at(f, d), d)
        tab_add(roles, 3, upper, name)
    }
    if names.n == 0 { return }
    for n in irange(f.src.own, f.ast.k.n) { struct_spelling(f, n, roles) }
    // Keep a spelling if the proposed name occurs in the project or if
    // any occurrence could have a meaning that the pass does not know.
    for i in irange(f.src.ft.d[first], f.src.tk.n) {
        if f.src.tk.d[i] != TK_NAME() { continue }
        let id = f.src.tv.d[i]
        let other = tab_get(roles, 3, id)
        if other != 0 { tab_add(roles, 2, other, 1) }
        let d = tab_get(roles, 0, id)
        if d == 0 { continue }
        if tab_get(roles, 1, f.src.ts.d[i]) != d { tab_add(roles, 2, id, 1) }
        else { tab_add(roles, 4, id, f.src.ts.d[i]) }
    }
    for j in irange(0, names.n) {
        let id = names.d[j]
        if tab_get(roles, 2, id) != 0 { continue }
        mut e = tab_first(roles, 4, id)
        mut file = 0 - 1
        while e >= 0 {
            let at = roles.val.d[e]
            let i = file_of(f, at)
            if i != file {
                if f.dg.code.n >= 900 { return }
                let x = err(f, 1401, at, at + f.nm.size.d[id])
                say(f, "structure names begin with a capital letter")
                fix(f, x, at, at + 1, 1)
                file = i
            } else { fix_also(f, at, at + 1) }
            put(f.dg.text, name_first(f, id) - 32)
            e = roles.next.d[e]
        }
    }
}

// Only `rush fix` canonicalises spellings that already have a meaning. Use the
// checked tree so names declared by a program keep their meaning.
fn job_fix_spellings(mut f: Front) {
    for n in irange(f.src.own, f.ast.k.n) {
        if f.dg.code.n >= 900 { break }
        let k = f.ast.k.d[n]
        if k == Y_NAME() && f.ast.ty.d[n] == TY_INT() {
            let x = f.ast.a.d[n]
            if f.ast.k.d[x] == N_NAME() && f.ast.a.d[x] == FW_I64() {
                let d = err_at(f, 1401, x)
                say(f, "the usual name for `i64` is `int`")
                fix_node(f, d, x, 1)
                say(f, "int")
            }
        }
        if k == N_CALL() && rk(f.ast.rf.d[n]) == RK_DECL() { job_fix_call(f, n, rnum(f.ast.rf.d[n])) }
        if k == N_CALL() && rk(f.ast.rf.d[n]) == RK_METHOD() && name_is(f.nm, f.de.name.d[rnum(f.ast.rf.d[n])], "is_numeric") {
            // A char can be a Unicode number outside 0..9. Only shorten a known
            // ASCII literal, including one introduced by an immutable binding.
            let g = f.ast.a.d[n]
            mut x = f.ast.a.d[g]
            if f.ast.k.d[g] != N_FIELD() || pkg_of(f, rnum(f.ast.rf.d[n])) != 1 || ty_head(f.ty, f.ast.ty.d[x]) != TY_CHAR() { continue }
            if f.ast.k.d[x] == N_NAME() && rk(f.ast.rf.d[x]) == RK_LOCAL() { x = let_value(f, rnum(f.ast.rf.d[x])) }
            if f.ast.k.d[x] == N_CHAR() && f.ast.a.d[x] < 128 {
                let digit = err_at(f, 1401, g)
                say(f, "for ASCII this is a digit test")
                fix(f, digit, name_at(f, g), f.ast.to.d[g], 1)
                say(f, "is_digit")
            }
        }
        if k == N_ARM() && f.ast.k.d[f.ast.c.d[n]] == N_BLOCK() {
            let stmt = w_bare(f, f.ast.c.d[n])
            if f.ast.k.d[stmt] == N_FOR() || f.ast.k.d[stmt] == N_WHILE() {
                let d1 = err_at(f, 1401, stmt)
                say(f, "a loop in a match arm stands in braces")
                fix_before(f, d1, stmt, 1)
                say(f, "{ ")
                fix_also(f, f.ast.to.d[stmt], f.ast.to.d[stmt])
                say(f, " }")
            }
        }
        if k == N_FOR() { job_fix_iter(f, f.ast.b.d[n]) }
    }
}

fn job_fix_call(mut f: Front, n: int, h: int) {
    if h <= 0 || f.de.kind.d[h] != D_FN() { return }
    let g = f.ast.a.d[n]
    let list = f.ast.b.d[n]
    if f.ast.k.d[g] != N_NAME() && f.ast.k.d[g] != N_FIELD() { return }
    if list != 0 {
        // args_types has established that these are all type arguments.
        if info(f, h, I_NPAR()) != 0 { return }
        for i in irange(0, list_len(f.ast, list)) {
            let a = list_at(f.ast, list, i)
            if f.ast.rf.d[a] != RK_TYPE() || f.ast.b.d[a] != 0 || f.ast.c.d[a] != 0 { return }
        }
        let start = f.ast.to.d[g]
        let end = f.ast.to.d[n] - 1
        if start >= end || f.src.text.d[start] != 40 || f.src.text.d[end] != 41 { return }
        let d = err_at(f, 1401, n)
        say(f, "type arguments stand in angle brackets")
        fix(f, d, start, start + 1, 1)
        say(f, "<")
        fix_also(f, end, end + 1)
        say(f, ">()")
        return
    }
    // Drop .new only for library constructors that simply return T().
    if f.ast.k.d[g] != N_FIELD() || f.ast.b.d[g] != FW_NEW() || pkg_of(f, h) != 1 { return }
    let body = dec(f.ast, f.de.node.d[h], R_BODY())
    if f.ast.k.d[body] != N_BLOCK() || f.ast.a.d[body] != 0 { return }
    let call = f.ast.b.d[body]
    if f.ast.k.d[call] != N_CALL() || f.ast.b.d[call] != 0 { return }
    let obj = f.ast.a.d[g]
    mut head = obj
    if f.ast.k.d[obj] == N_INST() { head = f.ast.a.d[obj] }
    if f.ast.k.d[head] != N_NAME() || f.ast.k.d[f.ast.a.d[call]] != N_NAME() || f.ast.a.d[head] != f.ast.a.d[f.ast.a.d[call]] { return }
    if f.ast.to.d[g] != f.ast.to.d[obj] + 4 { return }
    let msg = err_at(f, 1401, g)
    say(f, "the type itself constructs an empty value")
    fix(f, msg, f.ast.to.d[obj], f.ast.to.d[g], 1)
}

fn job_fix_iter(mut f: Front, n: int) {
    if f.ast.k.d[n] != N_CALL() || f.ast.b.d[n] != 0 || rk(f.ast.rf.d[n]) != RK_METHOD() { return }
    let g = f.ast.a.d[n]
    if f.ast.k.d[g] != N_FIELD() || f.ast.b.d[g] != word(f, WR_ITER_MUT()) || pkg_of(f, rnum(f.ast.rf.d[n])) != 1 { return }
    let x = f.ast.a.d[g]
    if f.ast.k.d[x] != N_NAME() || f.ast.to.d[n] != f.ast.to.d[x] + 11 || !is_list(f, ty_head(f.ty, f.ast.ty.d[x])) { return }
    let d = err_at(f, 1401, n)
    say(f, "a loop visits the places of a list with `in mut xs`")
    fix_node(f, d, n, 1)
    say(f, "mut ")
    say_node(f, x)
}

// The texts with recorded copies; false: something cannot be recorded, the message is made
fn job_record(mut j: Job, mut f: Front) -> bool {
    mut r = recs_new(f)
    return job_record_with(j, f, r)
}

fn job_record_with(mut j: Job, mut f: Front, mut r: Recs) -> bool {
    mut texts = ints_new(8)
    mut o = bytes_new(65536)
    mut edits = ints_new(16)
    // every file first, because calls in one file ask for functions of another
    for i in irange(j.lib, j.nfrom.n) {
        let from = o.n
        record_file(f, r, i, o, edits)
        if r.bad == 1 { return false }
        ints_push(texts, from)
        ints_push(texts, o.n - from)
        ints_push(texts, j.edits.n)
        ints_push(texts, edits.n / 3)
        for k in irange(0, edits.n) { ints_push(j.edits, edits.d[k]) }
    }
    record_more(f, r)
    j.rec = 1
    if r.bad == 1 { return false }
    if j.tab.n != 0 {
        // A snapshot normally leaves only file names in the job. Once a
        // library declaration is extended, the next front reads all texts.
        for k in irange(0, r.file.n) {
            let x = r.file.d[k]
            let file = if x < 0 { file_of(f, 0 - 1 - x) } else { x }
            if file >= j.lib { continue }
            j.tab.n = 0
            for i in irange(0, j.lib) {
                j.tfrom.d[i] = j.text.n
                j.tsize.d[i] = file_end(f, i) - f.src.starts.d[i]
                j.afrom.d[i] = j.text.n
                j.asize.d[i] = j.tsize.d[i]
                put_slice(j.text, f.src.text.d, f.src.starts.d[i], j.tsize.d[i])
            }
            break
        }
    }
    for i in irange(0, j.nfrom.n) {
        let t = 4 * (i - j.lib)
        let start = j.text.n
        if i < j.lib {
            mut changed = false
            for k in irange(0, r.file.n) {
                let x = r.file.d[k]
                if x == i || (x < 0 && file_of(f, 0 - 1 - x) == i) { changed = true ; break }
            }
            if !changed { continue }
            put_slice(j.text, f.src.text.d, f.src.starts.d[i], file_end(f, i) - f.src.starts.d[i])
        } else { put_slice(j.text, o.d, texts.d[t], texts.d[t + 1]) }
        j.tfrom.d[i] = start
        put(j.text, 10)
        job_record_copies(j, f, r, i)
        let row = j.rows.n
        if i >= j.lib {
            ints_push(j.rows, i)
            ints_push(j.rows, texts.d[t + 2])
            ints_push(j.rows, texts.d[t + 3])
        }
        j.tsize.d[i] = j.text.n - j.tfrom.d[i]
        if r.virtuals.n > 0 { job_record_slots(j, f, r, i, row) }
    }
    return true
}

// Addresses in copies are relative to the end of the unmodified file:
// the ordinary edits will have been undone first by place_told. A negative
// count denotes a list of ranges (copy start, end, source start, end).
fn job_record_copies(mut j: Job, f: Front, r: Recs, i: int) {
    let from = f.src.starts.d[i]
    let first = j.edits.n
    let base = j.text.n
    for k in irange(0, r.file.n) {
        if r.file.d[k] != i { continue }
        let offset = file_end(f, i) - from + 1 + j.text.n - base
        mut a = if k > 0 { r.originEnd.d[k - 1] } else { 0 }
        while a < r.originEnd.d[k] {
            ints_push(j.edits, offset + r.origins.d[a])
            ints_push(j.edits, offset + r.origins.d[a + 1])
            ints_push(j.edits, r.origins.d[a + 2] - from)
            ints_push(j.edits, r.origins.d[a + 3] - from)
            a += 4
        }
        put_slice(j.text, r.all.d, r.start.d[k], r.len.d[k])
    }
    if j.edits.n == first { return }
    ints_push(j.rows, i)
    ints_push(j.rows, first)
    ints_push(j.rows, (first - j.edits.n) / 4)
}

// Slot positions refer to the original text. Translate through the
// replacements of gradient calls, then keep a second source map for the
// insertions. Neither the library nor a file of the program is edited.
fn job_record_slots(mut j: Job, f: Front, r: Recs, i: int, row: int) {
    let from = f.src.starts.d[i]
    let to = file_end(f, i)
    let base = j.tfrom.d[i]
    let size = j.tsize.d[i]
    let edits = j.edits.n
    mut pos = 0
    mut last = from - 1
    mut expanded = bytes_new(64)
    while true {
        mut best = 0 - 1
        mut next = to
        for k in irange(0, r.file.n) {
            let x = 0 - 1 - r.file.d[k]
            if x > last && x < next { best = k ; next = x }
        }
        if best < 0 { break }
        last = next
        mut at = next - from
        if i >= j.lib {
            for a in irange(0, j.rows.d[row + 2]) {
                let e = j.rows.d[row + 1] + a * 3
                if j.edits.d[e + 1] <= next - from { at += j.edits.d[e + 2] - (j.edits.d[e + 1] - j.edits.d[e]) }
            }
        }
        put_slice(expanded, j.text.d, base + pos, at - pos)
        pos = at
        put_slice(expanded, r.all.d, r.start.d[best], r.len.d[best])
        ints_push(j.edits, at)
        ints_push(j.edits, at)
        ints_push(j.edits, r.len.d[best])
    }
    if edits == j.edits.n { return }
    put_slice(expanded, j.text.d, base + pos, size - pos)
    ints_push(j.rows, i)
    ints_push(j.rows, edits)
    ints_push(j.rows, (j.edits.n - edits) / 3)
    j.tfrom.d[i] = j.text.n
    j.tsize.d[i] = expanded.n
    put_slice(j.text, expanded.d, 0, expanded.n)
}

// Did the parser rewrite something? Notes 1500 to 1599
fn job_foreign(f: Front) -> bool {
    for d in irange(0, f.dg.code.n) { if f.dg.code.d[d] >= 1500 && f.dg.code.d[d] < 1600 { return true } }
    return false
}

// Reads the files of the program alone until no such spelling is left; false when nothing could be written
fn job_spell(mut j: Job) -> bool {
    mut some = false
    while j.rounds < 8 {
        mut f = front_new()
        mut lx = lexer_new(f)
        mut p = parser_new(f)
        job_read(j, f, lx, p, j.lib, j.nfrom.n)
        if !job_foreign(f) { return some }
        if !job_repair(j, f, j.lib) { return some }
        some = true
        j.rounds += 1
    }
    return some
}

// Certain repairs, written into the texts of the program. first: the file of the job that is number 0 in f
fn job_repair(mut j: Job, mut f: Front, first: int) -> bool {
    mut some = false
    for i in irange(j.lib, j.nfrom.n) {
        mut o = bytes_new(j.tsize.d[i] + 256)
        let n = fixes_apply(f, i - first, 1, o)
        if n > 0 {
            some = true
            ints_push(j.rows, i)
            ints_push(j.rows, j.edits.n)
            ints_push(j.rows, f.dg.edits.n / 3)
            for k in irange(0, f.dg.edits.n) { ints_push(j.edits, f.dg.edits.d[k]) }
            j.tfrom.d[i] = j.text.n
            j.tsize.d[i] = o.n
            put_slice(j.text, o.d, 0, o.n)
        }
    }
    return some
}

// The tables get the texts of the author as well, and how to get from the texts that were checked to them: messages name places there
fn job_told(mut j: Job, mut f: Front) {
    for i in irange(0, j.nfrom.n) { ints_push(f.src.was, 0) }
    mut t = bytes_new(65536)
    for r in irange(0, j.rows.n / 3) {
        let i = j.rows.d[3 * r]
        if f.src.was.d[i] == 0 {
            t.n = 0
            put_slice(t, j.text.d, j.afrom.d[i], j.asize.d[i])
            f.src.was.d[i] = file_add(f, name_of(f.nm, j.name.d, j.nfrom.d[i], j.nsize.d[i]), t)
        }
        ints_push(f.src.wrows, i)
        ints_push(f.src.wrows, j.rows.d[3 * r + 1])
        ints_push(f.src.wrows, j.rows.d[3 * r + 2])
    }
    for k in irange(0, j.edits.n) { ints_push(f.src.wedits, j.edits.d[k]) }
}

// ---- the time of the steps -----------------------------------------------------------------------------------------------------------------
// Instructions of this process so far (macOS counts them for everybody), 0 = nobody knows
fn work_done(mut h: Host, mut v: i64_buf) -> int {
    let pid = host_c(h, "getpid", 0, 0, 0, 0)
    if host_named(h, "proc_pid_rusage") == 0 { return 0 }
    if (host_c(h, "proc_pid_rusage", pid, 4, host_addr_i(v), 0) & 0xFFFFFFFF) != 0 { return 0 }
    return v[31]
}

fn job_step(mut j: Job, name: str) {
    let cpu = host_c(j.h, "rt_clock_cpu", 0, 0, 0, 0)
    let ins = work_done(j.h, j.info)
    let k = ints_push(j.steps.from, j.steps.name.n)
    put_str(j.steps.name, name)
    ints_push(j.steps.cpu, cpu - j.cpu)
    ints_push(j.steps.ins, ins - j.ins)
    j.cpu = cpu
    j.ins = ins
}

// One line for each step; steps of the same name (rounds) are added up
fn job_times(mut j: Job, mut b: Bytes) {
    mut cpu = 0
    mut ins = 0
    for i in irange(0, j.steps.from.n) {
        mut first = true
        for k in irange(0, i) { if step_same(j, i, k) { first = false } }
        if !first { continue }
        mut c = 0
        mut n = 0
        for m in irange(i, j.steps.from.n) { if step_same(j, i, m) { c += j.steps.cpu.d[m] ; n += j.steps.ins.d[m] } }
        cpu += c
        ins += n
        job_time(j, b, i, c, n)
    }
    job_time(j, b, 0 - 1, cpu, ins)
}

fn step_end(j: Job, i: int) -> int { return if i + 1 < j.steps.from.n { j.steps.from.d[i + 1] } else { j.steps.name.n } }
fn step_same(j: Job, a: int, b: int) -> bool {
    let n = step_end(j, a) - j.steps.from.d[a]
    if step_end(j, b) - j.steps.from.d[b] != n { return false }
    for i in irange(0, n) { if j.steps.name.d[j.steps.from.d[a] + i] != j.steps.name.d[j.steps.from.d[b] + i] { return false } }
    return true
}

fn job_time(j: Job, mut b: Bytes, i: int, cpu: int, ins: int) {
    let from = b.n
    if i < 0 { put_str(b, "all") } else { put_slice(b, j.steps.name.d, j.steps.from.d[i], step_end(j, i) - j.steps.from.d[i]) }
    while b.n < from + 14 { put(b, 32) }
    put_wide(b, cpu / 1000000, 6)
    put(b, 46)
    put(b, 48 + (cpu / 100000) % 10)
    put(b, 48 + (cpu / 10000) % 10)
    put_str(b, " ms")
    put_wide(b, ins / 1000000, 8)
    put(b, 46)
    put(b, 48 + (ins / 100000) % 10)
    put_str(b, " M instructions")
    put(b, 10)
}

fn put_wide(mut b: Bytes, x: int, width: int) {
    mut n = 1
    mut y = x
    while y >= 10 { n += 1 ; y = y / 10 }
    for i in irange(n, width) { put(b, 32) }
    put_int(b, x)
}

// The tables of the library that lies inside of this program, for tools/build_rush.sh. It fails when reading the library changes what belongs
// to the run (f.va), because that is not among them
fn job_tables(mut j: Job, mut o: Ints) -> bool {
    mut f = job_new_front(j)
    mut before = snap_new(false)
    snap_Values(before, f.va)
    job_collect_library(j, f, 0)
    mut after = snap_new(false)
    snap_Values(after, f.va)
    if before.out.n != after.out.n { return false }
    for i in irange(0, before.out.n) { if before.out.d[i] != after.out.d[i] { return false } }
    let std = back_inside(j.h, "rush_std", "rush_std_end")
    let at = host_addr(std.d)
    let bytes = std.n
    mut s = snap_new(false)
    snap_Front(s, f)
    ints_push(o, SNAP_MAGIC())
    ints_push(o, bytes)
    ints_push(o, snap_sum(at, bytes))
    ints_push(o, SNAP_HEAD() + s.out.n)
    for k in irange(0, s.out.n) { ints_push(o, s.out.d[k]) }
    return true
}
