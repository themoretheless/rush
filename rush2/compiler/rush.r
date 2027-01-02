// rush: the program. Command line and order of the steps, contract: docs/driver.md
//
//   rush FILE [ARGS]               compiles into memory and runs; `rush run FILE [ARGS]`, `rush run -e CODE`, `rush -` (standard input)
//   rush check [FILE]              messages and notes; --json as data
//   rush test [FILE] [NAME]        tests, each in a process of its own; NAME: those whose name contains it
//                                  On Windows both write an .exe into a private folder, start it and take it away again (rush_windows.r)
//   rush build FILE [-o OUT]       an executable; --target linux-arm64, windows-x86_64: for another system
//   rush fmt [FILE...]             canonical text; --show prints it, --check only says which files would change
//   rush fix [FILE]                writes the certain repairs; --show prints the text
//   rush asm [FILE] [NAME]         machine code with its places in the source; rush ir [FILE]: the program as RIR
//   rush mcp [OPTIONS]             the server for agents on standard input and output; rush mcp install | add | accept, rush allow RIGHT (mcpmain.r)
//   rush kernel [FILE] [NAME]      loops with par(gpu) as text for the GPU; --target metal, cuda or rir, --all every text (rush_kernel.r)
// Without FILE: the package around the working directory.
// Options: --std DIR the library from a folder; --interp runs in the interpreter; --time the work of every step; --threads N; --allow RIGHT;
//          --debug tests clauses with loops too. `rush check --library`: every message about the library, one in a line, with --all about
//          its bodies too. For tests of the compiler: --all checks every body of the library, --raw --O0 --O1 the
//          level of the optimiser, --verify looks at the module after every pass, --steps N ends endless loops of the interpreter,
//          --no-tables reads the library from its texts although its tables lie inside (snap.r),
//          --copies lowers without the answers of the memory analysis: every value that is taken is a copy (the way back, slower); -m is the rule
//          --unproved proves nothing, every check stays (much faster for large programs)
//          -p leaves out the checks that are proved; --paranoid (-P) keeps them, and one that fails says that it was proved
// Exit status: 0; 1 errors of the program or of its main; 2 wrong use; 101 a failed check; 70 a mistake of the compiler

fn GO_NONE() -> int { return 0 }
fn GO_RUN() -> int { return 1 }
fn GO_CHECK() -> int { return 2 }
fn GO_TEST() -> int { return 3 }
fn GO_BUILD() -> int { return 4 }
fn GO_FMT() -> int { return 5 }
fn GO_FIX() -> int { return 6 }
fn GO_ASM() -> int { return 7 }
fn GO_IR() -> int { return 8 }
fn GO_KERNEL() -> int { return 9 }
fn GO_PROVE() -> int { return 10 }
fn GO_RIGHTS() -> int { return 11 }
fn GO_AUDIT() -> int { return 12 }
fn GO_CONTRACTS() -> int { return 13 }

fn SF_CONTRACTS() -> int { return 1 }
fn SF_NO_CACHE() -> int { return 2 }
fn SF_SANDBOX() -> int { return 4 }
fn SF_RIGHTS_FILE() -> int { return 8 }

struct RunOptions { allow: Ints, bare: bool, http: Ints, entry: int, loopback: int, replay_window: bool }

struct Rush {
    cmd: int,
    interp: bool, nogpu: bool, json: bool, time: bool, all: bool, debug: bool, show: bool, only: bool, copies: bool, trace: bool, unproved: bool, // only: `fmt --check`
    safety: int,                                // bitmask SF_*
    inner: int,                                 // about the library: 1 = check it, 2 = write its constants, 4 = write its tables, 8 = read its texts anew
    proofs: int,                                // 1 = what is proved is not tested, 2 = it is tested and a failure says so
    level: int, verify: bool, steps: int, jobs: int, threads: int, cases: int, seed: int,
    std: int, out: int, code: int,              // numbers of the arguments with these values, -1 = not given
    input: bool,                                // the program comes from standard input
    files: Ints,                                // numbers of the arguments that are neither options nor the command
    rest: int,                                  // first argument of the program that runs
    run: RunOptions,                            // --allow, --only-allow, ordered --expect-http responses
    target: int,                                // KT_* for `rush kernel`, TARGET_LINUX, TARGET_WINDOWS for `rush build`
    bad: int                                    // argument that nobody understands, -1 = none
}

// rush pack lz4|lzfse IN OUT   compress an embedded blob with macOS libcompression into RSHZ0001
fn rush_pack() -> int {
    mut algo = 0
    if io_argc() == 4 {
        let kind = io_arg(1)
        if same_str(kind, "lz4") { algo = 256 }
        else if same_str(kind, "lzfse") { algo = 2049 }
    }
    if algo == 0 {
        mut e = bytes_new(64)
        put_str(e, "usage: rush pack lz4|lzfse IN OUT") ; put(e, 10)
        write_out(2, e)
        return 2
    }
    let in_path = io_arg(2)
    let fd = io_open(in_path, 0)
    if fd < 0 {
        mut e = bytes_new(128)
        put_str(e, "rush pack: cannot open ") ; put_str(e, in_path) ; put(e, 10)
        write_out(2, e)
        return 1
    }
    mut raw = bytes_new(65536)
    while true {
        bytes_room(raw, 65536)
        let n = io_read(fd, raw.d, raw.n, 65536)
        if n <= 0 { break }
        raw.n += n
    }
    io_close(fd)
    mut h = host_new()
    mut out = bytes_new(raw.n + 65536)
    back_pack(h, algo, raw, out)
    mut out_path = bytes_new(128)
    put_str(out_path, io_arg(3))
    let rc = file_write(h, out_path, out, 0)
    if rc != 0 {
        mut e = bytes_new(128)
        put_str(e, "rush pack: cannot write ") ; put_str(e, io_arg(3)) ; put(e, 10)
        write_out(2, e)
        return 1
    }
    return 0
}

fn main() -> int {
    // rush mcp, rush allow, and the processes that the server starts (mcpmain.r)
    let served = mcp_started()
    if served >= 0 { return served }
    if io_argc() > 0 && same_str(io_arg(0), "pack") { return rush_pack() }
    if io_argc() >= 2 && same_str(io_arg(0), "kernel") && same_str(io_arg(1), "--tc") {
        mut o = bytes_new(4096)
        if io_argc() != 3 {
            ptc_line(o, "error: expected exactly one kernel name after kernel --tc")
            write_out(2, o)
            return 1
        }
        if !ptx_tc_emit(o, io_arg(2)) {
            ptc_line(o, "error: unknown --tc kernel (expected: mma_f16, mma_bf16, mma_tf32, mma_fp8, wmma_f16, flash_attn_f16)")
            write_out(2, o)
            return 1
        }
        write_out(1, o)
        return 0
    }
    mut r = Rush { cmd: GO_NONE(), interp: false, nogpu: false, json: false, time: false, all: false, debug: false, show: false, only: false, copies: false, trace: false, unproved: false, safety: 0, inner: 0, proofs: 0, level: 1, verify: false,
                   steps: 1 << 62, jobs: 4, threads: 0, cases: 256, seed: 0 - 1, std: 0 - 1, out: 0 - 1, code: 0 - 1, input: false, files: ints_new(16), rest: io_argc(),
                   run: RunOptions { allow: ints_new(8), bare: false, http: ints_new(8), entry: 0 - 1, loopback: 0 - 1, replay_window: false }, target: KT_METAL(), bad: 0 - 1 }
    if io_argc() == 1 && (same_str(io_arg(0), "--help") || same_str(io_arg(0), "-h")) { return rush_usage(r, true) }
    if !rush_options(r) { return rush_usage(r, false) }
    if r.run.entry >= 0 && r.cmd != GO_RUN() && r.cmd != GO_BUILD() { return rush_usage(r, false) }
    if r.run.loopback >= 0 && (r.cmd != GO_RUN() || !loopback_port(io_arg(r.run.loopback))) { return rush_usage(r, false) }
    if r.run.replay_window && (r.cmd != GO_RUN() || r.interp || r.inner != 0) { return rush_usage(r, false) }
    if r.run.http.n != 0 {
        if r.cmd != GO_RUN() || r.interp || host_windows() || r.inner != 0 { return http_usage() }
        for i in irange(0, r.run.http.n) {
            if !http_expectation(arg_bytes(r.run.http.d[i])) { return http_usage() }
        }
    }
    mut j = job_new()
    j.cases = r.cases
    // The system it is built for is this one unless --target names another
    if host_windows() && r.cmd != GO_KERNEL() && r.target == KT_METAL() { r.target = TARGET_WINDOWS() }
    if r.target == TARGET_LINUX() || r.target == TARGET_WINDOWS() {
        if (r.cmd == GO_RUN() || r.cmd == GO_TEST()) && !(host_windows() && r.target == TARGET_WINDOWS()) {
            mut b = bytes_new(100)
            put_str(b, if r.target == TARGET_WINDOWS() { "error: a program for Windows cannot run here; `rush build --target windows-x86_64` makes it, check knows the target as well" } else { "error: a program for Linux cannot run here; `rush build --target linux-arm64` makes it, check and asm know the target as well" })
            put(b, 10)
            write_out(2, b)
            return 2
        }
        if r.cmd == GO_ASM() && r.target == TARGET_WINDOWS() {
            mut b2 = bytes_new(100)
            put_str(b2, "error: asm shows only code for ARM64") ; put(b2, 10)
            write_out(2, b2)
            return 2
        }
        j.target = if r.target == TARGET_WINDOWS() { 5 } else { 2 }
    }
    if r.seed >= 0 { j.seed = str_number(io_arg(r.seed)) }
    if r.cmd == GO_FMT() { return rush_fmt(r, j) }
    if !job_library(j, arg_path(r.std), r.inner != 0 || r.all || j.target != (if host_windows() { 5 } else { 0 })) { return job_refused(j) }
    // Keep the parsed library snapshot. Its native constant values are
    // target-specific and kept_take skips them for the interpreter.
    if r.interp { j.target = j.target + 8 }
    if (r.inner & 4) != 0 { return library_tables(r, j) }
    if (r.inner & 2) != 0 { return library_values(r, j) }
    if (r.inner & 1) != 0 { return library_check(r, j) }
    if r.cmd == GO_CONTRACTS() {
        if r.files.n < 1 || !same_str(io_arg(r.files.d[0]), "lock") {
            mut ce = bytes_new(64)
            put_str(ce, "usage: rush contracts lock [FILE]") ; put(ce, 10)
            write_out(2, ce)
            return 2
        }
        mut cfiles = ints_new(8)
        for ci in irange(1, r.files.n) { ints_push(cfiles, r.files.d[ci]) }
        r.files = cfiles
    }
    if !rush_program(r, j) { return job_refused(j) }
    if !r.input && r.code < 0 && job_has(j, copy_of(j.root), "rush.toml") {
        j.deps.own = j.nfrom.n
        rush_manifest(j, copy_of(j.root), 0)
        if j.deps.problem.n != 0 && j.lib == j.nfrom.n { j.msg = j.deps.problem ; return job_refused(j) }
    }
    job_step(j, "read")
    if r.cmd == GO_RUN() { return rush_run(r, j) }
    if r.cmd == GO_CHECK() { return rush_check(r, j) }
    if r.cmd == GO_TEST() { return rush_test(r, j) }
    if r.cmd == GO_FIX() { return rush_fix(r, j) }
    if r.cmd == GO_PROVE() { return rush_prove_cmd(r, j) }
    if r.cmd == GO_RIGHTS() { return rush_rights_cmd(r, j) }
    if r.cmd == GO_AUDIT() { return rush_audit_cmd(r, j) }
    if r.cmd == GO_CONTRACTS() { return rush_contracts_cmd(r, j) }
    return rush_output(r, j)
}

// ---- the command line -------------------------------------------------------------------------------------------------------------
// Bytes of an argument; empty when there is none
fn arg_bytes(i: int) -> Bytes {
    mut b = bytes_new(64)
    if i >= 0 { put_str(b, io_arg(i)) }
    return b
}

// The same for a path: a person on Windows may write it with `\`, everything here looks for `/`
fn arg_path(i: int) -> Bytes {
    mut b = arg_bytes(i)
    if host_windows() { for k in irange(0, b.n) { if b.d[k] == 92 { b.d[k] = 47 } } }
    return b
}

fn same_str(s: str, t: str) -> bool {
    if len(s) != len(t) { return false }
    for i in irange(0, len(s)) { if s[i] != t[i] { return false } }
    return true
}

fn command_of(s: str) -> int {
    if same_str(s, "run") { return GO_RUN() }
    if same_str(s, "check") { return GO_CHECK() }
    if same_str(s, "test") { return GO_TEST() }
    if same_str(s, "build") { return GO_BUILD() }
    if same_str(s, "fmt") { return GO_FMT() }
    if same_str(s, "fix") { return GO_FIX() }
    if same_str(s, "asm") { return GO_ASM() }
    if same_str(s, "ir") { return GO_IR() }
    if same_str(s, "kernel") { return GO_KERNEL() }
    if same_str(s, "prove") { return GO_PROVE() }
    if same_str(s, "rights") { return GO_RIGHTS() }
    if same_str(s, "audit") { return GO_AUDIT() }
    if same_str(s, "contracts") { return GO_CONTRACTS() }
    return GO_NONE()
}

// Everything behind the file of `run` belongs to the program
fn rush_options(mut r: Rush) -> bool {
    mut i = 0
    while i < io_argc() {
        let s = io_arg(i)
        let next = if i + 1 < io_argc() { i + 1 } else { 0 - 1 }
        mut two = false
        if len(s) == 1 && s[0] == 45 { r.input = true }
        else if len(s) == 0 || s[0] != 45 {
            if r.cmd == GO_NONE() && r.files.n == 0 { r.cmd = command_of(s) ; if r.cmd != GO_NONE() { i += 1 ; continue } ; r.cmd = GO_RUN() }
            ints_push(r.files, i)
            if r.cmd == GO_RUN() { r.rest = i + 1 ; return true }
        }
        else if same_str(s, "--interp") { r.interp = true }
        else if same_str(s, "--no-gpu") { r.nogpu = true }
        else if same_str(s, "--json") { r.json = true }
        else if same_str(s, "--time") { r.time = true }
        else if same_str(s, "--all") { r.all = true }
        else if same_str(s, "--debug") { r.debug = true }
        else if same_str(s, "--release") { r.debug = false }
        else if same_str(s, "--show") { r.show = true }
        else if same_str(s, "--library") { r.inner = bor(r.inner, 1) }
        else if same_str(s, "--constants") { r.inner = bor(r.inner, 3) }
        else if same_str(s, "--tables") { r.inner = bor(r.inner, 5) }
        else if same_str(s, "--no-tables") { r.inner = bor(r.inner, 8) }
        else if same_str(s, "--copies") { r.copies = true }
        else if same_str(s, "--unproved") { r.unproved = true }
        else if same_str(s, "--contracts") { r.safety = bor(r.safety, SF_CONTRACTS()) }
        else if same_str(s, "--no-proof-cache") { r.safety = bor(r.safety, SF_NO_CACHE()) }
        else if same_str(s, "--sandbox") { r.safety = bor(r.safety, SF_SANDBOX()) }
        else if same_str(s, "--rights-file") { r.safety = bor(r.safety, SF_RIGHTS_FILE()) }
        else if same_str(s, "-p") { r.proofs = 1 }
        else if same_str(s, "--paranoid") || same_str(s, "-P") { r.proofs = 2 }
        else if same_str(s, "-m") { r.copies = false }
        else if same_str(s, "-M") { r.trace = true }
        else if same_str(s, "--verify") { r.verify = true }
        else if same_str(s, "--replay-window") && !r.run.replay_window { r.run.replay_window = true }
        else if same_str(s, "--raw") { r.level = 0 - 1 }
        else if same_str(s, "--O0") { r.level = 0 }
        else if same_str(s, "--O1") { r.level = 1 }
        else if same_str(s, "--check") { if r.cmd == GO_FMT() { r.only = true } else { r.cmd = GO_CHECK() } }
        else if same_str(s, "--test") { r.cmd = GO_TEST() }
        else {
            two = true
            if next < 0 { r.bad = i ; return false }
            if same_str(s, "--std") { r.std = next }
            else if same_str(s, "--target") {
                r.target = target_of(io_arg(next))
                if r.target == 0 { r.bad = next ; return false }
            }
            else if same_str(s, "-o") { r.out = next }
            else if same_str(s, "-e") {
                r.code = next
                if r.cmd == GO_NONE() { r.cmd = GO_RUN() }
                if r.cmd == GO_RUN() { r.rest = next + 1 ; return true }
            }
            else if same_str(s, "--allow") || same_str(s, "--only-allow") { ints_push(r.run.allow, next) ; if same_str(s, "--only-allow") { r.run.bare = true } }
            else if same_str(s, "--expect-http") { ints_push(r.run.http, next) }
            else if same_str(s, "--entry") && r.run.entry < 0 { r.run.entry = next }
            else if same_str(s, "--llm-loopback") && r.run.loopback < 0 { r.run.loopback = next }
            else if same_str(s, "--steps") { r.steps = str_number(io_arg(next)) }
            else if same_str(s, "--cases") { r.cases = max2(1, str_number(io_arg(next))) }
            else if same_str(s, "--seed") { r.seed = next }
            else if same_str(s, "--jobs") { r.jobs = max2(1, str_number(io_arg(next))) }
            else if same_str(s, "--threads") { r.threads = max2(1, str_number(io_arg(next))) }
            else { r.bad = i ; return false }
        }
        i += if two { 2 } else { 1 }
    }
    if r.cmd == GO_NONE() && r.input { r.cmd = GO_RUN() }
    return r.cmd != GO_NONE()
}

// Of --target: the system a program is built for, beside the languages of the GPUs
fn TARGET_LINUX() -> int { return 100 }
fn TARGET_WINDOWS() -> int { return 101 }

fn target_of(s: str) -> int {
    if same_str(s, "metal") { return KT_METAL() }
    if same_str(s, "cuda") { return KT_CUDA() }
    if same_str(s, "rir") { return KT_RIR() }
    if same_str(s, "linux-arm64") { return TARGET_LINUX() }
    if same_str(s, "windows-x86_64") { return TARGET_WINDOWS() }
    return 0
}

fn str_number(s: str) -> int {
    mut x = 0
    for i in irange(0, len(s)) { if s[i] >= 48 && s[i] <= 57 { x = x * 10 + s[i] - 48 } }
    return x
}

// Only a canonical decimal port may enter the launch record. This option
// names an endpoint. It grants no network rights.
fn loopback_port(s: str) -> bool {
    if len(s) < 1 || len(s) > 5 || s[0] == 48 { return false }
    for i in irange(0, len(s)) { if !is_num(s[i]) { return false } }
    return str_number(s) <= 65535
}

fn rush_usage(r: Rush, help: bool) -> int {
    mut b = bytes_new(1024)
    if r.bad >= 0 { put_str(b, "error: rush does not know ") ; put_str(b, io_arg(r.bad)) ; put(b, 10) }
    put_str(b, "usage: rush FILE [ARGS]                run a program")                ; put(b, 10)
    put_str(b, "       rush run -e CODE | rush -       a program from the command line, from standard input") ; put(b, 10)
    put_str(b, "       rush check | test | build | fmt | fix | asm | kernel | prove | rights | audit | contracts lock [FILE]") ; put(b, 10)
    mcp_help(b)
    put_str(b, "       rush check --json -e CODE       check a draft with ?name holes without running it") ; put(b, 10)
    put_str(b, "options: --std DIR --interp --time --json --allow RIGHT --only-allow RIGHT --rights-file --sandbox") ; put(b, 10)
    put_str(b, "         --contracts --no-proof-cache -p --paranoid --threads N -o OUT") ; put(b, 10)
    put_str(b, "         run/build --entry NAME       start at a parameterless function instead of main") ; put(b, 10)
    put_str(b, "         run --llm-loopback PORT      local LLM APIs without provider keys, needs net:127.0.0.1:PORT") ; put(b, 10)
    put_str(b, "         run --replay-window          read one window trace from stdin and print frame hashes") ; put(b, 10)
    put_str(b, "         run --expect-http 'GET http://127.0.0.1:8080/path 404'  (repeat in order)") ; put(b, 10)
    write_out(if help { 1 } else { 2 }, b)
    return if help { 0 } else { 2 }
}

fn job_refused(mut j: Job) -> int {
    put(j.msg, 10)
    write_out(2, j.msg)
    return 2
}

// ---- the program -------------------------------------------------------------------------------------------------------------------
fn rush_program(r: Rush, mut j: Job) -> bool {
    mut name = bytes_new(16)
    if r.code >= 0 {
        put_str(name, "cell.rush")
        j.main = job_file(j, name, arg_bytes(r.code))
        return true
    }
    if r.input {
        put_str(name, "stdin.rush")
        mut text = bytes_new(65536)
        while text.n <= 16777216 {
            bytes_room(text, 65536)
            let k = io_read(0, text.d, text.n, 65536)
            if k <= 0 { break }
            text.n += k
        }
        j.main = job_file(j, name, text)
        return true
    }
    if r.files.n > 0 { return job_open(j, arg_path(r.files.d[0])) }
    if job_package(j, name) {
        j.home = copy_of(j.root)
        j.dotr = job_dotr(j, copy_of(j.root))
        return job_folder(j, copy_of(j.root), copy_of(j.root), 0)
    }
    j.msg.n = 0
    put_str(j.msg, "error: there is no rush.toml in this folder or above it; name a file")
    return false
}

// Read local dependencies as ordinary, untrusted packages. This path
// neither fetches anything nor grants rights from project configuration.
fn rush_dep_error(mut j: Job, what: str, name: Bytes) -> bool {
    put_str(j.deps.problem, what)
    put_slice(j.deps.problem, name.d, 0, name.n)
    return false
}

fn rush_dep_name(alias: Bytes) -> bool {
    if alias.n == 0 { return false }
    for i in irange(0, alias.n) {
        let c = alias.d[i]
        if c == 95 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) { continue }
        if i == 0 || c < 48 || c > 57 { return false }
    }
    return true
}

fn rush_local_dep(mut j: Job, alias: Bytes, dir: Bytes, depth: int) -> bool {
    if depth > 32 || j.deps.rows.n >= 6 * 512 { return rush_dep_error(j, "dependency tree too large at ", alias) }
    if !job_has(j, dir, "rush.toml") || file_kind(j.h, dir, j.info) != 2 {
        return rush_dep_error(j, "no local package with rush.toml in ", dir)
    }
    let device = j.info[7]
    let id = j.info[6]
    mut k = 0
    while k < j.deps.rows.n {
        let start = j.deps.rows.d[k]
        let same = j.deps.rows.d[k + 1] - start == alias.n && same_part(j.deps.names, start, alias)
        if device == j.deps.rows.d[k + 3] && id == j.deps.rows.d[k + 4] {
            if j.deps.rows.d[k + 5] != 0 { return rush_dep_error(j, "dependency cycle through ", alias) }
            if same { return true }
            return rush_dep_error(j, "two aliases for local dependency ", dir)
        }
        if same { return rush_dep_error(j, "two packages named ", alias) }
        k += 6
    }
    ints_push(j.deps.rows, j.deps.names.n)
    put_slice(j.deps.names, alias.d, 0, alias.n)
    ints_push(j.deps.rows, j.deps.names.n)
    put_slice(j.deps.names, dir.d, 0, dir.n)
    ints_push(j.deps.rows, j.deps.names.n)
    ints_push(j.deps.rows, device)
    ints_push(j.deps.rows, id)
    ints_push(j.deps.rows, 1)
    let dotr = j.dotr
    j.dotr = job_dotr(j, dir)
    let first = j.nfrom.n
    let ok = job_folder(j, dir, dir, 0)
    j.dotr = dotr
    if !ok || first == j.nfrom.n { return rush_dep_error(j, "cannot read package sources in ", dir) }
    if !rush_manifest(j, dir, depth) { return false }
    j.deps.rows.d[k + 5] = 0
    return true
}

fn rush_manifest(mut j: Job, dir: Bytes, depth: int) -> bool {
    mut path = copy_of(dir)
    put_str(path, "rush.toml")
    let text = file_bytes(j.h, path)
    mut json = bytes_new(512)
    mut data = json_new()
    if text.n < 0 || !toml_json(text, json, j.deps.problem) || !json_load(data, json.d, 0, json.n) {
        return rush_dep_error(j, " cannot read ", path)
    }
    if depth == 0 { js_text(data, js_get(data, 0, "name"), j.deps.project) }
    let deps = js_get(data, 0, "deps")
    if deps < 0 { return true }
    if js_kind(data, deps) != 7 { return rush_dep_error(j, "expected a [deps] table in ", path) }
    mut k = deps + 2
    while k < js_next(data, deps) {
        mut alias = bytes_new(32)
        js_text(data, k, alias)
        if !rush_dep_name(alias) { return rush_dep_error(j, "invalid dependency name ", alias) }
        let local = js_get(data, k + 2, "path")
        if js_get(data, k + 2, "git") >= 0 {
            return rush_dep_error(j, "no verified local checkout for dependency ", alias)
        }
        if js_size(data, local) == 0 { return rush_dep_error(j, "missing path for dependency ", alias) }
        mut folder = bytes_new(128)
        js_text(data, local, folder)
        mut next = bytes_new(128)
        if !path_whole(folder) { put_slice(next, dir.d, 0, dir.n) }
        put_slice(next, folder.d, 0, folder.n)
        if next.d[next.n - 1] != 47 { put(next, 47) }
        if !rush_local_dep(j, alias, next, depth + 1) { return false }
        k = js_next(data, k + 2)
    }
    return true
}

// Writes the messages; true when nothing may run
fn rush_tell(r: Rush, mut j: Job, mut f: Front, fd: int, notes: bool) -> bool {
    mut o = bytes_new(4096)
    if r.json { diags_json(f, o) ; put(o, 10) }
    else if f.dg.errors.n > 0 || notes {
        if host_c(j.h, "rt_fd_is_term", fd, 0, 0, 0) == 1 { diags_colour(f, o) } else { diags_text(f, o) }
    }
    if j.rounds > 0 && !r.json && j.rec != 1 { job_changes(j, f, o) }
    write_out(fd, o)
    return f.dg.errors.n > 0
}

// The lines that were repaired in memory
fn job_changes(mut j: Job, f: Front, mut o: Bytes) {
    mut shown_rows = 0
    for i in irange(j.lib, j.nfrom.n) {
        if j.tfrom.d[i] == j.afrom.d[i] { continue }
        let end = j.tfrom.d[i] + j.tsize.d[i]
        mut p = j.tfrom.d[i]
        while p < end {
            mut q = p
            while q < end && j.text.d[q] != 10 { q += 1 }
            // The line of the author at the same place
            let at = place_told(f, f.src.starts.d[i] + p - j.tfrom.d[i])
            let row = line_row(f, at)
            let from = f.src.lines.d[row]
            let size = row_end(f, row) - from
            mut same = size == q - p
            if same { for k in irange(0, size) { if f.src.text.d[from + k] != j.text.d[p + k] { same = false } } }
            if !same {
                if shown_rows == 0 { put_str(o, "repaired in memory, `rush fix` writes it:") ; put(o, 10) }
                shown_rows += 1
                if shown_rows <= 20 {
                    put_str(o, "  ")
                    put_place(o, f, f.src.starts.d[i] + p - j.tfrom.d[i], i)
                    put_str(o, " | ")
                    shown(o, j.text.d, p, q, 200, 0)
                    put(o, 10)
                }
            }
            p = q + 1
        }
    }
    if shown_rows > 20 { put_str(o, "  and ") ; put_int(o, shown_rows - 20) ; put_str(o, " more lines") ; put(o, 10) }
}

// Obligations: what can never hold is an error, what is not proved keeps its test
fn rush_prove_with(r: Rush, mut j: Job, mut f: Front, mut o: Ob, full: bool) {
    if f.dg.errors.n > 0 || r.unproved { return }
    proof_cache_load(r, j, o)
    proofs_want(o, full)
    for d in irange(1, f.de.kind.n) {
        let k = f.de.kind.d[d]
        if (k == D_FN() || k == D_TEST() || k == D_BENCH()) && (r.all || full || is_mine(f, d)) { prove_body(f, o, d) }
    }
    proof_cache_save(r, j, o)
    say_end(f)
    job_step(j, "prove")
}

fn rush_prove(r: Rush, mut j: Job, mut f: Front) {
    if f.dg.errors.n > 0 || r.unproved { return }
    mut o = ob_new(f)
    // Nobody uses the outcomes of checks here: proofs where the author has said something, a quick walk for what certainly fails
    rush_prove_with(r, j, f, o, false)
}

fn rush_times(r: Rush, mut j: Job) {
    if !r.time { return }
    mut b = bytes_new(2048)
    job_times(j, b)
    write_out(2, b)
}

// Rules X and M (E0401, E0402) need the first walk of the lowering and the memory analysis: main and every function of the program that has no
// parameters of types. What the lowering cannot do yet is no matter for `check`
fn memory_check(r: Rush, mut j: Job, mut f: Front) {
    mut g = low_new(f)
    for d in irange(1, f.de.kind.n) {
        if !is_mine(f, d) { continue }
        if f.de.kind.d[d] == D_TEST() { inst_of(f, g, d, 0, IK_TEST()) }
        if f.de.kind.d[d] != D_FN() || !has_body(f, d) || info(f, d, I_GENS()) != 0 { continue }
        let own = f.de.own.d[d]
        if own > 0 { if f.de.kind.d[own] != D_IMPL() || info(f, own, I_GENS()) != 0 { continue } }
        inst_of(f, g, d, 0, IK_FN())
    }
    let mark = diags_mark(f)
    f.va.left = 100000000
    mut e = eval_new(f)
    if lower_first(f, g, e, 0) && g.t.lost == 0 {
        mut w = flow_make()
        flow_solve(g.t, w)
        if w.er.n > 0 { flow_say(f, g.t, w) }
        if f.dg.errors.n == 0 && w.cp.n > 0 { flow_say_copies(f, g.t, w) }
    }
    job_step(j, "memory")
    say_end(f)
    for i in irange(0, f.dg.errors.n) { if f.dg.code.d[f.dg.errors.d[i]] >= 900 { diags_drop(f, mark) ; return } }
}

// ---- check, fix, fmt ---------------------------------------------------------------------------------------------------------------------
fn rush_check(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, if r.all { 2 } else { 0 })
    rush_prove(r, j, f)
    if f.dg.errors.n == 0 { memory_check(r, j, f) }
    // Machine-readable data goes to stdout. Human diagnostics share
    // the same stream as those of run and build.
    let bad = rush_tell(r, j, f, if r.json { 1 } else { 2 }, true)
    mut cbad = 0
    if !bad && (r.safety & SF_CONTRACTS()) != 0 { cbad = rush_check_contracts(r, j, f) }
    rush_times(r, j)
    return if bad || cbad != 0 { 1 } else { 0 }
}

// The values of the library's constants, for tools/build_rush.sh (consts_kept.r)
fn write_inner_out(r: Rush, mut j: Job, o: Bytes) -> int {
    if r.out >= 0 {
        mut p = bytes_new(128)
        put_str(p, io_arg(r.out))
        let rc = file_write(j.h, p, o, 0)
        return if rc == 0 { 0 } else { FAILED_COMPILER() }
    }
    write_out(1, o)
    return 0
}

fn library_values(r: Rush, mut j: Job) -> int {
    j.kept.n = 0
    mut f = job_front(j, 2)
    mut o = bytes_new(65536)
    kept_write(f, o)
    return write_inner_out(r, j, o)
}

// The tables of the library as a file of numbers (snap.r)
fn library_tables(r: Rush, mut j: Job) -> int {
    mut o = ints_new(1048576)
    if !job_tables(j, o) { return FAILED_COMPILER() }
    mut b = bytes_new(8 * o.n)
    mut v = i64_buf(3)
    v[0] = host_addr(b.d)
    v[1] = host_addr_i(o.d)
    v[2] = 8 * o.n
    host_copy(v)
    b.n = 8 * o.n
    return write_inner_out(r, j, b)
}

// The library alone: every message, one in a line
fn library_check(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, if r.all { 2 } else { 1 })
    // With -p also what its functions promise (notrap, prove) and nobody can prove
    if r.proofs > 0 { rush_prove(r, j, f) }
    mut o = bytes_new(4096)
    for i in irange(0, f.dg.errors.n) {
        let d = f.dg.errors.d[i]
        put_place(o, f, f.dg.at.d[d], 0 - 1)
        put_str(o, ": ")
        put_code(o, f.dg.code.d[d])
        put_str(o, " ")
        shown(o, f.dg.text.d, f.dg.msg.d[d], f.dg.msg.d[d] + f.dg.msgn.d[d], MOST_TEXT(), 0)
        put(o, 10)
    }
    write_out(1, o)
    rush_times(r, j)
    return b2i(f.dg.errors.n > 0)
}

fn rush_fix(r: Rush, mut j: Job) -> int {
    j.rec = 2
    mut f = job_front(j, 0)
    // Spellings of other languages are only notes; they are written too
    if job_repair(j, f, 0) { j.rounds += 1 }
    mut b = bytes_new(1024)
    mut bad = 0
    for i in irange(j.lib, job_own_end(j)) {
        if r.show && j.main >= 0 && i != j.main { continue }
        if j.tfrom.d[i] == j.afrom.d[i] && !r.show { continue }
        mut text = bytes_new(j.tsize.d[i])
        put_slice(text, j.text.d, j.tfrom.d[i], j.tsize.d[i])
        if r.show { write_out(1, text) ; continue }
        mut path = bytes_new(j.nsize.d[i])
        put_slice(path, j.name.d, j.nfrom.d[i], j.nsize.d[i])
        bad += rush_write(j, path, text, b, "repaired ")
    }
    write_out(2, b)
    if bad > 0 { return 2 }
    if f.dg.errors.n > 0 && !r.show { return b2i(rush_tell(r, j, f, 2, false)) }
    return 0
}

// Writes a file and says so; 1 when that failed
fn rush_write(mut j: Job, path: Bytes, text: Bytes, mut said: Bytes, what: str) -> int {
    file_kind(j.h, path, j.info)
    let how = file_write(j.h, path, text, j.info[9])
    if how != 0 {
        put_str(said, "error: ")
        put_slice(said, path.d, 0, path.n)
        put_str(said, " cannot be written: ")
        put_error(said, j.h, how)
    } else {
        put_str(said, what)
        put_slice(said, path.d, 0, path.n)
    }
    put(said, 10)
    return b2i(how != 0)
}

// The canonical text of files; without names of the package. Needs neither library nor types
fn rush_fmt(r: Rush, mut j: Job) -> int {
    if r.input || r.code >= 0 || r.files.n == 0 { if !rush_program(r, j) { return job_refused(j) } }
    for i in irange(0, r.files.n) {
        let path = arg_path(r.files.d[i])
        let kind = file_kind(j.h, path, j.info)
        if kind == 2 {
            mut d = copy_of(path)
            if d.d[d.n - 1] != 47 { put(d, 47) }
            j.dotr = job_dotr(j, d)
            if !job_folder(j, d, d, 0) { return job_refused(j) }
        } else if job_read_file(j, path, path) < 0 { return job_refused(j) }
    }
    mut said = bytes_new(1024)
    mut status = 0
    for k in irange(0, job_own_end(j)) { status = max2(status, fmt_one(r, j, k, said)) }
    write_out(2, said)
    return status
}

fn fmt_one(r: Rush, mut j: Job, i: int, mut said: Bytes) -> int {
    mut f = front_new()
    mut lx = lexer_new(f)
    mut p = parser_new(f)
    mut t = bytes_new(j.tsize.d[i] + 8)
    put_slice(t, j.text.d, j.tfrom.d[i], j.tsize.d[i])
    mut path = bytes_new(64)
    put_slice(path, j.name.d, j.nfrom.d[i], j.nsize.d[i])
    file_add(f, name_of(f.nm, path.d, 0, path.n), t)
    lex_file(f, lx, 0)
    let list = parse_file(f, p, 0)
    say_end(f)
    mut o = bytes_new(t.n + 256)
    if f.dg.errors.n > 0 || !format_file(f, list, 0, o) {
        diags_text(f, said)
        if r.show || r.input { write_out(1, t) }
        return 1
    }
    if r.show || r.input || r.code >= 0 { write_out(1, o) ; return 0 }
    mut same = o.n == t.n
    if same { for k in irange(0, o.n) { if o.d[k] != t.d[k] { same = false } } }
    if same { return 0 }
    if r.only { put_slice(said, path.d, 0, path.n) ; put_str(said, " is not in canonical form") ; put(said, 10) ; return 1 }
    return 2 * rush_write(j, path, o, said, "wrote ")
}

// ---- lowering and running --------------------------------------------------------------------------------------------------------------------
// The selected top-level function of this program, 0 = no main, -1 = invalid --entry.
fn main_of(mut f: Front, mut j: Job, entry: int) -> int {
    mut name = name_of_str(f.nm, "main")
    if entry >= 0 { name = name_of_str(f.nm, io_arg(entry)) }
    mut found = 0
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] != D_FN() || f.de.name.d[d] != name || f.de.own.d[d] != 0 || pkg_of(f, d) != 0 { continue }
        if j.main >= 0 && f.modfile.d[f.de.mod.d[d]] != j.main { continue }
        if entry >= 0 && found != 0 { found = 0 ; break }
        found = d
    }
    if entry < 0 { return found }
    if found > 0 {
        let n = f.de.node.d[found]
        let clauses = dec(f.ast, n, R_CLAUSES())
        mut needs = false
        for i in irange(0, list_len(f.ast, clauses)) {
            if f.ast.a.d[list_at(f.ast, clauses, i)] == CL_REQUIRES() { needs = true }
        }
        if !needs && dec(f.ast, n, R_BODY()) != 0 && dec(f.ast, n, R_GENS()) == 0 && info(f, found, I_NPAR()) == 0 { return found }
    }
    j.msg.n = 0
    put_str(j.msg, "error: --entry needs one top-level function with a body, no parameters, type parameters or preconditions: ")
    put_str(j.msg, io_arg(entry))
    return 0 - 1
}

// RIR of everything that main or the tests reach: 0, or the exit status: 1 = a constant of the program has a mistake, 70 = the compiler has one
fn rush_lower_with(r: Rush, mut j: Job, mut f: Front, mut g: Low, start: int, mut obs: Ob, has_obs: bool) -> int {
    if r.debug || r.cmd == GO_TEST() { g.s.dbg = 1 }
    if r.cmd == GO_TEST() { for d in irange(1, f.de.kind.n) { if f.de.kind.d[d] == D_TEST() && is_mine(f, d) { inst_of(f, g, d, 0, IK_TEST()) } } }
    if r.cmd == GO_CHECK() { f.va.left = 100000000 }
    if r.proofs > 0 {
        if has_obs {
            proofs_give(obs, g, r.proofs == 2)
        } else {
            mut obs2 = ob_new(f)
            proof_cache_load(r, j, obs2)
            proofs_make(f, obs2)
            proof_cache_save(r, j, obs2)
            proofs_give(obs2, g, r.proofs == 2)
            job_step(j, "proofs")
        }
    }
    mut e = eval_new(f)
    mut good = lower_first(f, g, e, start)
    job_step(j, "lower, first")
    if good {
        mut w = flow_make()
        // Copies need the analysis too: it says in which region they lie. Without a complete trace they lie in that of the task
        let blind = g.t.lost == 1
        if r.copies { w.off = FL_COPIES() }
        if !blind { flow_solve(g.t, w) ; job_step(j, "memory") ; if r.trace { trace_show(f, g, w) } }
        // E0401 and E0402 are for the author, in every mode. Anything else is a mistake of the compiler or its library, and going on would make
        // wrong code
        if w.er.n > 0 { if flow_say(f, g.t, w) > 0 { flow_stop(f, g.t, w) } }
        good = f.dg.errors.n == 0
        if good && !r.copies && !blind && w.cp.n > 0 {
            let mark = diags_mark(f)
            flow_say_copies(f, g.t, w)
            if f.dg.code.n > mark && !r.json {
                say_end(f)
                mut notes = bytes_new(4096)
                let col = b2i(host_c(j.h, "rt_fd_is_term", 2, 0, 0, 0) == 1)
                mut shown_cp = 0
                for k in irange(mark, f.dg.code.n) {
                    if !diag_note(f, k) { continue }
                    if shown_cp == MOST_SHOWN() { break }
                    shown_cp += 1
                    paint(notes, col, 34)
                    put_str(notes, "note[")
                    put_code(notes, f.dg.code.d[k])
                    put_str(notes, "]")
                    paint(notes, col, 0)
                    put_str(notes, ": ")
                    shown(notes, f.dg.text.d, f.dg.msg.d[k], f.dg.msg.d[k] + f.dg.msgn.d[k], MOST_TEXT(), 0)
                    put_str(notes, " (")
                    put_place(notes, f, f.dg.at.d[k], 0 - 1)
                    put_str(notes, ")")
                    put(notes, 10)
                }
                let total_cp = f.dg.code.n - mark
                if total_cp > shown_cp { put_str(notes, "and ") ; put_int(notes, total_cp - shown_cp) ; put_str(notes, " more notes") ; put(notes, 10) }
                write_out(2, notes)
            }
            diags_drop(f, mark)
        }
        if good { good = lower_second(f, g, e, b2i(blind)) }
        if good && !r.copies && g.s.me.lost == 1 { say_copied(f, g) }
    }
    job_step(j, "lower, second")
    if good && f.dg.errors.n == 0 && r.cmd != GO_KERNEL() {
        mut notes = bytes_new(256)
        // Programs for Windows have no way to a graphics card yet: their par(gpu) runs on the processor
        gpu_starts(f, g.m, g.s.ext.tasks.gpu, g.s.ext.tasks.spans, notes, r.nogpu || r.interp || r.target == TARGET_WINDOWS())
        if notes.n > 0 { write_out(2, notes) }
        if g.s.ext.tasks.gpu.n > 0 { job_step(j, "kernels") }
    }
    if !good || f.dg.errors.n > 0 {
        mut o = bytes_new(4096)
        say_end(f)
        diags_text(f, o)
        if f.dg.errors.n == 0 { put_str(o, "error: the lowering stopped without a message") ; put(o, 10) }
        write_out(2, o)
        for i in irange(0, f.dg.errors.n) { if f.dg.code.d[f.dg.errors.d[i]] >= 900 { return FAILED_COMPILER() } }
        return if f.dg.errors.n > 0 { 1 } else { FAILED_COMPILER() }
    }
    if r.proofs == 2 {
        let text = name_of_str(g.m.names, "proved, but failed")
        for k in irange(0, g.s.ext.say.sites.n) { g.m.sites.text.d[g.s.ext.say.sites.d[k]] = text }
    }
    verify_ir(g.m)
    job_step(j, "verify")
    return if rush_broken(g.m) { FAILED_COMPILER() } else { 0 }
}

// A mistake of the compiler, found by the verifier or a pass
fn rush_broken(mut m: Ir) -> bool {
    if m.bad == 0 { return false }
    mut b = bytes_new(256)
    put_str(b, "error: a mistake of the compiler: ")
    put_slice(b, m.msg.d, 0, m.msg.n)
    put(b, 10)
    write_out(2, b)
    return true
}

fn http_usage() -> int {
    mut b = bytes_new(160)
    put_str(b, "error: --expect-http needs 'METHOD http://127.0.0.1:PORT/PATH STATUS' and native in-process rush run")
    put(b, 10)
    write_out(2, b)
    return 2
}

// Exact, literal loopback URLs only. This never grants a right. Do not
// accept credentials, fragments, ambiguous authorities or pattern matching.
fn http_expectation(b: Bytes) -> bool {
    let d = b.d
    mut a = 0
    while a < b.n && d[a] != 32 { a += 1 }
    if !run_is(d, 0, b.n, "GET ") && !run_is(d, 0, b.n, "POST ") && !run_is(d, 0, b.n, "PUT ") && !run_is(d, 0, b.n, "PATCH ") && !run_is(d, 0, b.n, "DELETE ") && !run_is(d, 0, b.n, "HEAD ") && !run_is(d, 0, b.n, "OPTIONS ") { return false }
    let host = " http://127.0.0.1:"
    if !run_is(d, a, b.n, host) { return false }
    a += len(host)
    let end = b.n - 4
    if a >= end || d[a] == 48 || d[end] != 32 { return false }
    mut port = 0
    while a < end && d[a] >= 48 && d[a] <= 57 {
        port = port * 10 + d[a] - 48
        if port > 65535 { return false }
        a += 1
    }
    if port == 0 || a >= end || d[a] != 47 { return false }
    for i in irange(a, end) { if d[i] < 33 || d[i] > 126 || d[i] == 35 || d[i] == 92 { return false } }
    return d[end + 1] >= 50 && d[end + 1] <= 53 && byte_is_digit(d[end + 2]) && byte_is_digit(d[end + 3])
}

// The runtime compares every observed response to the next immutable record.
// Check the count independently at the end, also when the program catches a
// client error. Do not replace traps or another failure of the program.
fn run_with_http(r: Rush, mut j: Job, mut im: Image) -> int {
    mut plan = i64_buf(4 + 2 * r.run.http.n)
    plan[1] = r.run.http.n
    mut lines = bytes_new(1024)
    for i in irange(0, r.run.http.n) {
        let line = io_arg(r.run.http.d[i])
        plan[4 + i * 2] = lines.n
        plan[5 + i * 2] = len(line)
        put_str(lines, line)
    }
    for i in irange(0, r.run.http.n) { plan[4 + i * 2] += host_addr(lines.d) }
    host_c(j.h, "rt_http_expect_set", host_addr_i(plan), 0, 0, 0)
    let status = back_start(j.h, im)
    host_c(j.h, "rt_http_expect_set", 0, 0, 0, 0)
    if status != 0 { return status }
    mut b = bytes_new(120)
    let ok = plan[0] == r.run.http.n && plan[2] == 0 && plan[3] == r.run.http.n
    if !ok { put_str(b, "error: incomplete or unexpected HTTP transcript, ") }
    put_str(b, "HTTP responses: ")
    put_int(b, plan[3])
    put(b, 47)
    put_int(b, r.run.http.n)
    if ok { put_str(b, " matched in order") }
    put(b, 10)
    write_out(2, b)
    return b2i(!ok)
}

fn rush_run(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, if r.all { 2 } else { 0 })
    mut obs = ob_new(f)
    let has_obs = r.proofs > 0
    if has_obs { rush_prove_with(r, j, f, obs, true) } else { rush_prove(r, j, f) }
    if rush_tell(r, j, f, 2, false) { return 1 }
    let start = main_of(f, j, r.run.entry)
    if start < 0 { return job_refused(j) }
    if start == 0 {
        j.msg.n = 0
        put_str(j.msg, "error: the program has no main and no statements outside of functions")
        return job_refused(j)
    }
    mut g = low_new(f)
    let made = rush_lower_with(r, j, f, g, start, obs, has_obs)
    if made != 0 { return made }
    let entry = name_of_str(g.m.names, "main")
    if r.interp {
        mut vm = vm_new(g.m)
        vm_strict(vm, g.m, true)
        vm.steps = r.steps
        rush_times(r, j)
        if !rush_interp_start(r, j, vm) { return rush_no_sandbox() }
        return back_interp(vm, j.h, g.m, fun_find(g.m, entry))
    }
    if host_windows() {
        mut given = bytes_new(1024)
        rush_rights(r, j, given)
        if (r.safety & SF_SANDBOX()) != 0 { return rush_no_sandbox() }
        return windows_run(r, j, g.m, entry, given)
    }
    mut o = obj_new()
    if !rush_code(r, g.m, o) { rush_broken(g.m) ; return FAILED_COMPILER() }
    job_step(j, "machine code")
    mut l = link_new(j.h)
    mut im = image_load(j.h, l, g.m, o, entry)
    if l.bad != 0 { put(l.msg, 10) ; write_out(2, l.msg) ; return FAILED_COMPILER() }
    mut rt = bytes_new(1024)
    rush_rights(r, j, rt)
    rush_begin_with(r, j, rt)
    if g.s.ext.tasks.gpu.n > 0 { kernels_folder(j) }
    job_step(j, "load")
    rush_times(r, j)
    if (r.safety & SF_SANDBOX()) != 0 {
        if !rush_os_sandbox(rt) { return rush_no_sandbox() }
    }
    if host_named(j.h, "rt_memory_start") != 0 { host_c(j.h, "rt_memory_start", 0, 0, 0, 0) }
    if r.run.http.n != 0 { return run_with_http(r, j, im) }
    return back_start(j.h, im)
}

fn rush_interp_start(r: Rush, mut j: Job, mut vm: Vm) -> bool {
    mut rt = bytes_new(1024)
    rush_rights(r, j, rt)
    rush_begin_with(r, j, rt)
    if (r.safety & SF_SANDBOX()) != 0 && !rush_os_sandbox(rt) { return false }
    vm.s.crew.io.on = true
    return true
}

fn rush_no_sandbox() -> int {
    mut b = bytes_new(160)
    put_str(b, if host_windows() { "error: --sandbox failed: there is none on Windows yet" } else { "error: --sandbox failed: cannot apply OS sandbox (already sandboxed or denied by kernel)" })
    put(b, 10)
    write_out(2, b)
    return 2
}

// Compiled kernels are kept for the next run, in a folder that nobody else may touch: what lies there runs on the GPU
fn kernels_folder(mut j: Job) {
    let home = home_of(j.h)
    if home.n == 0 || home.d[0] != 47 { return }
    mut path = bytes_new(home.n + 64)
    put_slice(path, home.d, 0, home.n)
    put_str(path, "/Library/Caches/rush")
    if !folder_private(j.h, path, j.info) { return }
    put_str(path, "/kernels")
    if !folder_private(j.h, path, j.info) { return }
    put(path, 0)
    host_c(j.h, "rt_gpu_archive", host_addr(path.d), 0, 0, 0)
}

// What the program may do and what it was called with
fn rush_begin(r: Rush, mut j: Job) {
    mut t = bytes_new(1024)
    rush_rights(r, j, t)
    rush_begin_with(r, j, t)
}

fn rush_begin_with(r: Rush, mut j: Job, t: Bytes) {
    host_c(j.h, "rt_rights_set", host_addr(t.d), t.n, 0, 0)
    if r.threads > 0 { host_c(j.h, "rt_threads_set", r.threads, 0, 0, 0) }
    // Name of the program, then its arguments, as C strings
    let n = io_argc() - r.rest + 1
    mut text = bytes_new(4096)
    mut at = ints_new(16)
    ints_push(at, 0)
    if j.main >= 0 { put_slice(text, j.name.d, j.nfrom.d[j.main], j.nsize.d[j.main]) }
    put(text, 0)
    for i in irange(r.rest, io_argc()) { ints_push(at, text.n) ; put_str(text, io_arg(i)) ; put(text, 0) }
    mut list = i64_buf(n + 1)
    for k in irange(0, n) { list[k] = host_addr(text.d) + at.d[k] }
    list[n] = 0
    host_c(j.h, "rt_args", n, host_addr_i(list), 0, 0)
}

// The path without links and dots, as the system reports it, without a slash at the end; empty when there is none
fn real_path(mut h: Host, path: Bytes) -> Bytes {
    mut out = bytes_new(4096)
    mut whole = bytes_new(4096)
    if path.n == 0 { return out }
    if !path_whole(path) {
        whole.n = max2(0, host_c(h, "rt_here", host_addr(whole.d), 4096, 0, 0))
        put(whole, 47)
    }
    put_slice(whole, path.d, 0, path.n)
    let n = host_c(h, "rt_real_path", host_addr(whole.d), whole.n, host_addr(out.d), 4096)
    out.n = max2(0, n)
    while out.n > 1 && out.d[out.n - 1] == 47 { out.n -= 1 }
    return out
}

fn env_bytes(mut h: Host, name: str) -> Bytes {
    mut b = bytes_new(1024)
    mut n = bytes_new(32)
    put_str(n, name)
    mut v = i64_buf(8)
    if host_c(h, "rt_env_text", host_addr(n.d), n.n, host_addr_i(v), 0) != 0 { return b }
    mut c = i64_buf(3)
    bytes_room(b, v[1])
    c[0] = host_addr(b.d)
    c[1] = v[0]
    c[2] = v[1]
    host_copy(c)
    b.n = v[1]
    return b
}

// The folder of the user
fn home_of(mut h: Host) -> Bytes {
    mut b = env_bytes(h, if host_windows() { "USERPROFILE" } else { "HOME" })
    if host_windows() { for k in irange(0, b.n) { if b.d[k] == 92 { b.d[k] = 47 } } }
    return b
}

fn put_fact(mut t: Bytes, word: str, value: Bytes) {
    if value.n == 0 { return }
    put_str(t, word)
    put(t, 32)
    put_slice(t, value.d, 0, value.n)
    put(t, 10)
}

// The rights of a program that a person starts: those of a cell and what --allow names (spec 5.1)
fn rush_rights(r: Rush, mut j: Job, mut t: Bytes) {
    mut p = RightPlaces { home: real_path(j.h, home_of(j.h)), root: bytes_new(16), conf: bytes_new(16) }
    mut dot = bytes_new(4)
    if j.root.n > 0 { put_slice(dot, j.root.d, 0, j.root.n) } else { put(dot, 46) }
    p.root = real_path(j.h, dot)
    put_slice(p.conf, p.home.d, 0, p.home.n)
    put_str(p.conf, "/.config/rush")
    put_fact(t, "home", p.home)
    put_fact(t, "root", p.root)
    put_fact(t, "conf", p.conf)
    if r.run.loopback >= 0 { put_fact(t, "llm.loopback", arg_bytes(r.run.loopback)) }
    if r.run.replay_window { put_str(t, "window.replay stdin") ; put(t, 10) }
    if !r.run.bare {
        mut one = bytes_new(64)
        put_str(one, "fs.read:./")
        rush_allow(p, one, t)
    }
    if (r.safety & SF_RIGHTS_FILE()) != 0 { rush_load_rights_file(p, j, t) }
    for i in irange(0, r.run.allow.n) { rush_allow(p, arg_bytes(r.run.allow.d[i]), t) }
}

fn rush_allow(p: RightPlaces, right: Bytes, mut t: Bytes) {
    mut o = bytes_new(256)
    mut e = bytes_new(256)
    if right_norm(p, right.d, 0, right.n, true, o, e) { put_fact(t, "allow", o) ; return }
    mut b = bytes_new(256)
    put_str(b, "error: --allow ")
    put_slice(b, right.d, 0, right.n)
    put_str(b, ": ")
    put_slice(b, e.d, 0, e.n)
    die_with(b)
}

fn die_with(mut b: Bytes) {
    put(b, 10)
    write_out(2, b)
    mut h = host_new()
    host_c(h, "_exit", 2, 0, 0, 0)
}

// ---- build, asm, ir -----------------------------------------------------------------------------------------------------------------------------
fn rush_output(r: Rush, mut j: Job) -> int {
    // For kernels --all means their texts
    mut f = job_front(j, if r.all && r.cmd != GO_KERNEL() { 2 } else { 0 })
    mut obs = ob_new(f)
    let has_obs = r.proofs > 0
    if has_obs { rush_prove_with(r, j, f, obs, true) } else { rush_prove(r, j, f) }
    if rush_tell(r, j, f, 2, false) { return 1 }
    let start = main_of(f, j, r.run.entry)
    if start < 0 { return job_refused(j) }
    if start == 0 { j.msg.n = 0 ; put_str(j.msg, "error: the program has no main") ; return job_refused(j) }
    mut g = low_new(f)
    let made = rush_lower_with(r, j, f, g, start, obs, has_obs)
    if made != 0 { return made }
    let entry = name_of_str(g.m.names, "main")
    mut b = bytes_new(65536)
    if r.cmd == GO_KERNEL() {
        let status = kernels_show(b, f, g.m, g.s.ext.tasks.gpu, g.s.ext.tasks.spans, arg_bytes(if r.files.n > 1 { r.files.d[1] } else { 0 - 1 }), r.target, r.all)
        write_out(1, b)
        return status
    }
    if r.cmd == GO_IR() {
        if r.level == 1 { rush_times(r, j) } else {
            mut p = opt_new()
            opt_run(g.m, p, 1)
        }
        put_ir(b, g.m)
        write_out(1, b)
        return 0
    }
    mut o = obj_new()
    o.linux = r.target == TARGET_LINUX()
    o.windows = r.target == TARGET_WINDOWS()
    if !rush_code(r, g.m, o) { rush_broken(g.m) ; return FAILED_COMPILER() }
    job_step(j, "machine code")
    if r.cmd == GO_ASM() {
        for i in irange(0, o.funs.name.n) {
            mut wanted = r.files.n < 2
            for k in irange(1, r.files.n) { if name_has(g.m.names, o.funs.name.d[i], arg_bytes(r.files.d[k])) { wanted = true } }
            if wanted { back_words(b, g.m, o, i) }
        }
        write_out(1, b)
        rush_times(r, j)
        return 0
    }
    // The name without .rush or .r, in the working directory
    mut out = arg_path(r.out)
    if out.n == 0 {
        let whole = folder_of(arg_path(if r.files.n > 0 { r.files.d[0] } else { 0 - 1 }))
        let path = arg_path(if r.files.n > 0 { r.files.d[0] } else { 0 - 1 })
        put_slice(out, path.d, whole.n, path.n - whole.n)
        if ends_with(out, ".rush") { out.n -= 5 } else if ends_with(out, ".r") { out.n -= 2 }
        if out.n == 0 { put_str(out, "a.out") }
        if o.windows { put_str(out, ".exe") }
    }
    mut l = link_new(j.h)
    if o.windows { link_windows(l) } else { l.opts.linux = o.linux }
    let runtime = back_runtime(j.h, o.linux, o.windows)
    if o.windows && runtime.n == 0 { j.msg.n = 0 ; put_str(j.msg, "error: this compiler was built without the runtime for Windows") ; return job_refused(j) }
    link_file(l, runtime, "the runtime", true)
    let dir = folder_of(out)
    mut name = bytes_new(64)
    put_slice(name, out.d, dir.n, out.n - dir.n)
    let linked = if o.windows { pe_make(l, g.m, o, entry) } else { link_make(j.h, l, g.m, o, entry, name) }
    if !linked { put(l.msg, 10) ; write_out(2, l.msg) ; return FAILED_COMPILER() }
    let how = file_write(j.h, out, l.out, 493)
    if how != 0 { job_fail(j, out, how) ; return job_refused(j) }
    job_step(j, "write")
    rush_times(r, j)
    return 0
}

// Machine code for the system of o. x86-64 has no instructions that load and store records
fn rush_code(r: Rush, mut m: Ir, mut o: Obj) -> bool {
    m.apple_kernels = !o.windows && !o.linux
    if !o.windows { return back_code(m, o, r.level, r.verify) }
    o.x64 = true
    if r.level >= 0 {
        mut p = opt_new()
        p.check = b2i(r.verify)
        m.ops.flags[O_NO_RECORDS()] = 1
        opt_run(m, p, r.level)
        if m.bad != 0 { return false }
    }
    x64_module(m, o)
    return m.bad == 0
}

// Does the name contain this text?
fn name_has(t: Names, id: int, part: Bytes) -> bool {
    let s = t.start.d[id]
    for i in irange(0, t.size.d[id] - part.n + 1) {
        mut same = true
        for k in irange(0, part.n) { if t.text.d[s + i + k] != part.d[k] { same = false ; break } }
        if same { return true }
    }
    return false
}

// ---- tests ---------------------------------------------------------------------------------------------------------------------------------------------
// Every test runs in a copy of this process, r.jobs at a time; what it writes is shown when it fails
fn rush_test(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, if r.all { 2 } else { 0 })
    mut obs = ob_new(f)
    let has_obs = r.proofs > 0
    if has_obs { rush_prove_with(r, j, f, obs, true) } else { rush_prove(r, j, f) }
    if rush_tell(r, j, f, 2, false) { return 1 }
    mut g = low_new(f)
    let made = rush_lower_with(r, j, f, g, 0, obs, has_obs)
    if made != 0 { return made }
    mut funs = ints_new(64)
    mut names = ints_new(64)
    for x in irange(0, g.s.ist.d.n) {
        if g.s.ist.kind.d[x] != IK_TEST() { continue }
        let name = f.de.name.d[g.s.ist.d.d[x]]
        if r.files.n > 1 { if !name_has(f.nm, name, arg_bytes(r.files.d[1])) { continue } }
        ints_push(funs, g.s.ist.name.d[x])
        ints_push(names, name)
    }
    // Every test is a program of its own there
    let own = host_windows()
    if own && !r.interp {
        mut given = bytes_new(1024)
        rush_rights(r, j, given)
        let rights = windows_rights(g.m, given)
        for y in irange(0, funs.n) { funs.d[y] = windows_entry(g.m, funs.d[y], rights, given.n, r.threads) }
    }
    mut o = obj_new()
    o.windows = own
    if !r.interp { if !rush_code(r, g.m, o) { rush_broken(g.m) ; return FAILED_COMPILER() } }
    job_step(j, "machine code")
    rush_times(r, j)
    mut good = 0
    mut b = bytes_new(4096)
    mut first = 0
    while first < funs.n {
        let last = min2(funs.n, first + r.jobs)
        mut pids = ints_new(16)
        for i in irange(first, last) {
            let c = if own && !r.interp { windows_test(j.h, g.m, o, funs.d[i], i) } else if own { Child { pid: 0, from: 0 - 1 } } else { child_start(j.h) }
            if c.pid == 0 && !own {
                let ended = test_run(r, j, g, o, funs.d[i])
                child_exit(j.h, ended)
            }
            ints_push(pids, c.pid)
            ints_push(pids, c.from)
        }
        for i2 in irange(first, last) {
            let c2 = Child { pid: pids.d[2 * (i2 - first)], from: pids.d[2 * (i2 - first) + 1] }
            mut said = bytes_new(1024)
            mut status = 0
            if !own { child_read(j.h, c2, said) ; status = child_end(j.h, c2) }
            else if r.interp { status = test_interp(r, j, g, funs.d[i2]) }
            else { status = windows_ended(j.h, c2, said) }
            put_str(b, if status == 0 { "ok      " } else { "FAILED  " })
            put_name(b, f.nm, names.d[i2])
            put(b, 10)
            if status == 0 { good += 1 } else {
                put_slice(b, said.d, 0, said.n)
                if status != 1 && status != FAILED_CHECK() { put_str(b, "  ended with status ") ; put_int(b, status) ; put(b, 10) }
            }
        }
        first = last
    }
    put_int(b, good)
    put_str(b, " passed, ")
    put_int(b, funs.n - good)
    put_str(b, " failed")
    put(b, 10)
    write_out(1, b)
    return b2i(good < funs.n)
}

// What it writes goes to our output at once when it does not run in a process of its own
fn test_interp(r: Rush, mut j: Job, mut g: Low, fun: int) -> int {
    mut vm = vm_new(g.m)
    vm_strict(vm, g.m, true)
    vm.steps = r.steps
    if !rush_interp_start(r, j, vm) { return rush_no_sandbox() }
    return back_interp(vm, j.h, g.m, fun_find(g.m, fun))
}

fn test_run(r: Rush, mut j: Job, mut g: Low, o: Obj, fun: int) -> int {
    child_limit(j.h, 60)
    if r.interp { return test_interp(r, j, g, fun) }
    mut l = link_new(j.h)
    mut im = image_load(j.h, l, g.m, o, fun)
    if l.bad != 0 { put(l.msg, 10) ; write_out(2, l.msg) ; return FAILED_COMPILER() }
    rush_begin(r, j)
    return back_start(j.h, im)
}
