// Commands of `rush` that belong to the server: mcp, allow, and the tools as commands with their arguments as JSON.

fn mcp_help(mut b: Bytes) {
    put_str(b, "       rush card [library | grammar | from LANGUAGE]    examples and syntax") ; put(b, 10)
    put_str(b, "       rush search TEXT [--json] | docs NAME [--json] | explain CODE") ; put(b, 10)
    put_str(b, "       rush mcp --no-project check --json [ARGS]    check an isolated draft or compare tries") ; put(b, 10)
    put_str(b, "       rush mcp [install]              the server for agents; install says how it is connected") ; put(b, 10)
}

// The status when the command line is one of ours, -1 = it belongs to the driver
fn mcp_started() -> int {
    if io_argc() == 0 { return 0 - 1 }
    mut a = bytes_new(32)
    put_str(a, io_arg(0))
    // The program starts itself with these two: the first process of the cells, and one that makes a connection. They speak over descriptor 3
    if name_eq(a, "worker") && io_argc() > 5 { return worker_main() }
    if name_eq(a, "net") && io_argc() > 4 { return net_main() }
    if name_eq(a, "mcp") || name_eq(a, "allow") || name_eq(a, "card") || name_eq(a, "explain") || name_eq(a, "search") || name_eq(a, "docs") { return mcp_main() }
    if (name_eq(a, "edit") || name_eq(a, "prove")) && io_argc() > 1 {
        mut b = bytes_new(32)
        put_str(b, io_arg(1))
        if name_eq(b, "--json") {
            if !name_eq(a, "prove") || io_argc() == 2 || (io_argc() > 2 && len(io_arg(2)) > 0 && io_arg(2)[0] == 123) { return mcp_main() }
        }
    }
    return 0 - 1
}

// [OPTION]... [mcp [OPTION]...] starts the server; mcp add | accept NAME, allow RIGHT, NAME --json are commands
fn mcp_main() -> int {
    mut s = sys_new()
    mut sv = server_new(s)
    if !server_load(sv) { return cli_fail(sv, "the files of the toolchain are not complete (agent/, spec/); RUSH_HOME names their folder") }
    mut root = bytes_new(256)
    mut a = bytes_new(32)
    mut b = bytes_new(32)
    mut i = 0
    mut word = 0 - 1
    mut standalone = false
    while i < io_argc() && word < 0 {
        a.n = 0
        put_str(a, io_arg(i))
        if name_eq(a, "--no-project") { standalone = true ; i += 1 ; continue }
        let used = option_at(sv, i, root)
        if used < 0 { return 2 }
        i += used
        if used == 0 {
            if name_eq(a, "mcp") {
                i += 1
                if i < io_argc() { if io_arg(i)[0] != 45 { word = i } }
            } else { word = i }
        }
    }
    if standalone && root.n > 0 { return cli_fail(sv, "choose either --no-project or --root DIR") }
    if word >= 0 {
        a.n = 0
        put_str(a, io_arg(word))
        if word + 1 < io_argc() { put_str(b, io_arg(word + 1)) }
        if name_eq(a, "card") || name_eq(a, "explain") { return cli_page(sv, word, a, b) }
    }
    // Keep an isolated draft independent of unrelated .rush files in the
    // working directory. With no project, project rights are absent too.
    if !standalone { pj_find(sv, root) }
    conf_load(sv)
    if word < 0 { server_main(sv) ; return 0 }
    if name_eq(a, "allow") { return allow_main(sv, word + 1) }
    if name_eq(a, "add") { return mcp_add_main(sv, word + 1) }
    if name_eq(a, "install") { return mcp_install(sv) }
    if name_eq(a, "accept") { return mcp_accept(sv, b) }
    if name_eq(a, "docs") || (name_eq(a, "search") && !name_eq(b, "--json")) { return cli_search(sv, word, b, name_eq(a, "docs")) }
    if name_eq(b, "--json") { return cli_tool(sv, word) }
    return cli_fail(sv, "commands: mcp, mcp install, mcp add NAME -- COMMAND, mcp accept NAME, allow RIGHT, NAME --json [ARGUMENTS]")
}

// Read the same bundled pages as resources/read. A language name is checked by resource_fixed,
// including when RUSH_HOME points at a directory instead of the built-in bundle.
fn cli_page(mut sv: Server, word: int, cmd: Bytes, arg: Bytes) -> int {
    let count = io_argc() - word - 1
    mut uri = bytes_new(64)
    if name_eq(cmd, "explain") {
        if count != 1 || arg.n != 5 || arg.d[0] != 69 { return cli_fail(sv, "usage: rush explain E0308") }
        for i in irange(1, arg.n) { if !is_num(arg.d[i]) { return cli_fail(sv, "usage: rush explain E0308") } }
        put_str(uri, "rush://diag/")
        put_slice(uri, arg.d, 0, arg.n)
    } else if count == 0 { put_str(uri, "rush://card") }
    else if count == 1 && name_eq(arg, "library") { put_str(uri, "rush://card/library") }
    else if count == 1 && name_eq(arg, "grammar") { put_str(uri, "rush://grammar") }
    else if count == 2 && name_eq(arg, "from") { put_str(uri, "rush://card/from/") ; put_str(uri, io_arg(word + 2)) }
    else { return cli_fail(sv, "usage: rush card [library | grammar | from rust|python|swift|typescript|cpp|cuda|metal]") }
    mut page = bytes_new(16384)
    if !resource_fixed(sv, uri, page) {
        if name_eq(cmd, "explain") { return cli_fail(sv, "no page for this code. See the message from rush check --json.") }
        return cli_fail(sv, "unknown card. Try rush card, rush card library or rush card from python")
    }
    fd_write_all(sv.s, 1, page.d, 0, page.n)
    return 0
}

// Takes the option at word i: how many words it has, 0 = this is no option, -1 = it is wrong (said already)
fn option_at(mut sv: Server, i: int, mut root: Bytes) -> int {
    mut a = bytes_new(32)
    put_str(a, io_arg(i))
    if name_eq(a, "--trust-outer") { sv.op.outer = 1 ; return 1 }
    if name_eq(a, "--debug") { sv.op.debug = 1 ; return 1 }
    if name_eq(a, "--play") { sv.op.play = 1 ; return 1 }
    if a.n < 2 || a.d[0] != 45 { return 0 }
    if i + 1 >= io_argc() { cli_fail(sv, "options: --root DIR or --no-project, --role read|prove, --memory MB, --memory-all MB, --disk MB, --time SECONDS, --trust-outer, --debug") ; return 0 - 1 }
    mut v = bytes_new(32)
    put_str(v, io_arg(i + 1))
    if name_eq(a, "--root") { put_slice(root, v.d, 0, v.n) ; return 2 }
    if name_eq(a, "--role") {
        if name_eq(v, "read") { sv.op.role = 1 ; return 2 }
        if name_eq(v, "prove") { sv.op.role = 2 ; return 2 }
        cli_fail(sv, "a role is `read` or `prove`")
        return 0 - 1
    }
    mut n = 0
    for k in irange(0, min2(v.n, 9)) { if is_num(v.d[k]) { n = n * 10 + v.d[k] - 48 } else { n = 0 - 1000000000 } }
    if name_eq(a, "--memory") {
        if n < 64 || n > 1048576 { cli_fail(sv, "--memory is a number of megabytes from 64 to 1048576") ; return 0 - 1 }
        sv.op.mem = n * 1048576
        return 2
    }
    if name_eq(a, "--memory-all") {
        if n < 64 || n > 1048576 { cli_fail(sv, "--memory-all is a number of megabytes from 64 to 1048576") ; return 0 - 1 }
        sv.op.all = n * 1048576
        return 2
    }
    if name_eq(a, "--disk") {
        if n < 4 || n > 1048576 { cli_fail(sv, "--disk is a number of megabytes from 4 to 1048576") ; return 0 - 1 }
        sv.op.disk = n * 1048576
        return 2
    }
    // For tests: the waits of runs.r are so many times shorter
    if name_eq(a, "--hurry") { sv.op.hurry = min2(max2(n, 1), 1000) ; return 2 }
    if name_eq(a, "--time") {
        if n < 1 || n > 600 { cli_fail(sv, "--time is a number of seconds from 1 to 600") ; return 0 - 1 }
        sv.op.time = n * 1000000000
        return 2
    }
    cli_fail(sv, "options: --root DIR or --no-project, --role read|prove, --memory MB, --memory-all MB, --disk MB, --time SECONDS, --trust-outer, --debug")
    return 0 - 1
}

// rush mcp install: how a host starts this server. It is printed; nothing is written. The line for Claude Code was compared with its help text,
// `claude mcp add --help`; lines for others belong here only when somebody has compared them
fn mcp_install(mut sv: Server) -> int {
    mut o = bytes_new(2048)
    mut me = bytes_new(256)
    j_all(me, sv.tx.me)
    put_str(o, "Nothing was changed. Put the lines for your program where they belong; the server works in the folder in which it is started,") ; put(o, 10)
    put_str(o, "or in the one that --root names.") ; put(o, 10) ; put(o, 10)
    put_str(o, "Claude Code, in the folder of the project:") ; put(o, 10)
    put_str(o, "  claude mcp add rush -- ") ; put_shell(o, sv.tx.me) ; put_str(o, " mcp") ; put(o, 10) ; put(o, 10)
    put_str(o, "Any other host: a server that speaks over standard input and output (stdio), with") ; put(o, 10)
    put_str(o, "  command:   ") ; put_slice(o, sv.tx.me.d, 0, sv.tx.me.n) ; put(o, 10)
    put_str(o, "  arguments: mcp") ; put(o, 10)
    put_str(o, "Most hosts have a file for this; the entry holds these two under a name such as rush:") ; put(o, 10)
    put_str(o, "  {") ; put(o, 34) ; put_str(o, "command") ; put(o, 34) ; put_str(o, ": ") ; put_slice(o, me.d, 0, me.n) ; put_str(o, ", ") ; put(o, 34) ; put_str(o, "args") ; put(o, 34) ; put_str(o, ": [") ; put(o, 34) ; put_str(o, "mcp") ; put(o, 34) ; put_str(o, "]}") ; put(o, 10)
    put_str(o, "A host that starts servers in no particular folder needs the arguments: mcp --root /path/of/the/project") ; put(o, 10) ; put(o, 10)
    put_str(o, "Rights of cells and servers of other tools: rush allow RIGHT, rush mcp add NAME -- COMMAND") ; put(o, 10)
    fd_write_all(sv.s, 1, o.d, 0, o.n)
    return 0
}
// A path as a word of the shell
fn put_shell(mut o: Bytes, p: Bytes) {
    mut plain = p.n > 0
    for i in irange(0, p.n) { let c = p.d[i] ; if !word_sign(c) && c != 47 && c != 46 && c != 45 { plain = false } }
    if plain { put_slice(o, p.d, 0, p.n) ; return }
    put(o, 39)
    for k in irange(0, p.n) { if p.d[k] == 39 { put(o, 39) ; put(o, 92) ; put(o, 39) ; put(o, 39) } else { put(o, p.d[k]) } }
    put(o, 39)
}
