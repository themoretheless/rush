// `rush mcp`: the server process. One loop waits for everything; no part of it ever waits for one thing alone.

fn server_new(mut s: Sys) -> Server {
    mut key = bytes_new(32)
    put_random(s, key, 32)
    mut tx = Texts { tools: bytes_new(16384), instr: bytes_new(1024), prompts: json_new(), home: bytes_new(128), me: bytes_new(128), key: key, grants: bytes_new(256), bad: bytes_new(64) }
    mut pl = RightPlaces { home: bytes_new(64), root: bytes_new(128), conf: bytes_new(128) }
    mut op = Opts { outer: 0, debug: 0, cores: 4, order: 0, kept: 0, json: 0, kq: 0 - 1, role: 0, conf: 0, code: 0, helper: 0, misses: 0, mem: CELL_MEMORY(), time: CELL_TIME(), disk: CELL_DISK(), play: 0, all: min2(ALL_MEMORY(), machine_memory(s) / 4), told: 0, hurry: 1, late: 0, benches: 0, tried: 0, wrong: 0, asked: 0 }
    mut sv = Server { s: s, net: net_new(), st: store_new(262144), p: polls_new(), q: json_new(), w: json_new(), a: json_new(), b: json_new(), sch: json_new(), cfg: json_new(),
        tx: tx, pj: project_new(), pl: pl, op: op, zy: zygote_new(), rq: tb_new(R_COLS()), run: tb_new(U_COLS()), wk: tb_new(W_COLS()), se: tb_new(S_COLS()), sub: tb_new(3),
        im: tb_new(M_COLS()), hp: tb_new(H_COLS()), fds: tb_new(FD_COLS()), keep: tb_new(6), o: bytes_new(65536), x: bytes_new(4096), y: bytes_new(4096), z: bytes_new(65536),
        t: bytes_new(65536), l: ints_new(16), now: 0 }
    mut r = bytes_new(32)
    put_random(sv.s, r, 32)
    // Hash keys of the readers: odd and not guessable
    sv.q.key = bor(le32(r.d, 0) & 1073741823, 1)
    sv.w.key = bor(le32(r.d, 4) & 1073741823, 1)
    sv.a.key = bor(le32(r.d, 8) & 1073741823, 1)
    sv.net.id = st_new(sv.st)
    return sv
}

// Reads everything that belongs to the toolchain and the user. false: the installation is not complete
fn server_load(mut sv: Server) -> bool {
    put_exe_path(sv.s, sv.tx.me)
    mut name = bytes_new(16)
    put_str(name, "RUSH_HOME")
    if !env_get(sv.s, name, sv.tx.home) { home_find(sv) }
    mut file = bytes_new(32768)
    if !home_file(sv, "agent/tools.json", file) { return false }
    mut card = bytes_new(16384)
    if !home_file(sv, "spec/card.md", card) { return false }
    mut full = bytes_new(32768)
    card_fill(card, file, true, full)
    if !json_load(sv.sch, full.d, 0, full.n) { return false }
    tool_texts(sv)
    file.n = 0
    if !home_file(sv, "agent/instructions.txt", file) { return false }
    card_fill(card, file, false, sv.tx.instr)
    while sv.tx.instr.n > 0 && sv.tx.instr.d[sv.tx.instr.n - 1] == 10 { sv.tx.instr.n -= 1 }
    file.n = 0
    if !home_file(sv, "agent/prompts.json", file) { return false }
    if !json_load(sv.tx.prompts, file.d, 0, file.n) { return false }
    sv.op.cores = min2(max2(sysi(sv.s, C_SYSCONF(), 58, 0, 0, 0), 2), 12)
    mut t = bytes_new(128)
    name.n = 0
    put_str(name, "HOME")
    if env_get(sv.s, name, t) {
        while t.n > 1 && t.d[t.n - 1] == 47 { t.n -= 1 }
        put_real(sv.s, t, sv.pl.home)
    }
    // The file with the rights of the user; tests put it somewhere else
    t.n = 0
    name.n = 0
    put_str(name, "RUSH_CONFIG")
    if !env_get(sv.s, name, t) { put_slice(t, sv.pl.home.d, 0, sv.pl.home.n) ; put_str(t, "/.config/rush") }
    put_real(sv.s, t, sv.pl.conf)
    sv.op.kq = kq_new(sv.s)
    sv.zy.kq = kq_new(sv.s)
    return true
}

// The toolchain lies beside the program or some folders above it
fn home_find(mut sv: Server) {
    if host_named(sv.s.h, "rush_home") != 0 { sv.tx.home.n = 0 ; put_str(sv.tx.home, "inside:") ; return }
    mut n = sv.tx.me.n
    for up in irange(0, 4) {
        while n > 0 && sv.tx.me.d[n - 1] != 47 { n -= 1 }
        if n < 2 { return }
        n -= 1
        sv.tx.home.n = 0
        put_slice(sv.tx.home, sv.tx.me.d, 0, n)
        mut t = bytes_new(16)
        if home_file(sv, "agent/tools.json", t) { return }
    }
}

// Lines for people go to standard error, never to standard output
fn log_line(mut sv: Server, what: str, x: Bytes) {
    mut o = bytes_new(256)
    put_str(o, "rush mcp: ") ; put_str(o, what)
    put_plain(o, x.d, 0, min2(x.n, 1000))
    put(o, 10)
    fd_write(sv.s, 2, o.d, 0, o.n)
}

// Tags of the places that are waited for
fn TAG_IN() -> int { return 1 }
fn TAG_OUT() -> int { return 2 }
fn TAG_ZY() -> int { return 3 }
fn TAG_KQ() -> int { return 4 }
fn TAG_FORK() -> int { return 5 }
fn TAG_WK() -> int { return 1000 }        // + row * 2, + 1 for the printed text
fn TAG_HP() -> int { return 100000 }      // + row * 2, + 1 for the side of the worker
fn TAG_IM() -> int { return 200000 }      // + row * 2, + 1 for writing

fn server_polls(mut sv: Server) {
    polls_clear(sv.p)
    // A host that does not read its answers gets no new ones
    if sv.net.eof == 0 && sv.net.o.n < 67108864 && sv.rq.live < 4096 { polls_add(sv.p, sv.net.fin, 1, TAG_IN()) }
    if sv.net.o.n > sv.net.sent { polls_add(sv.p, sv.net.fout, 4, TAG_OUT()) }
    polls_add(sv.p, sv.zy.sock, 1, TAG_ZY())
    polls_add(sv.p, sv.zy.kq, 1, TAG_FORK())
    if sv.hp.live + sv.im.live > 0 { polls_add(sv.p, sv.op.kq, 1, TAG_KQ()) }
    for w in irange(0, sv.wk.n) {
        let state = tb(sv.wk, w, 0)
        if state != 0 && state != 5 {
            mut what = 1
            if st_size(sv.st, tb(sv.wk, w, W_OB())) > 0 { what = 5 }
            polls_add(sv.p, tb(sv.wk, w, W_SOCK()), what, TAG_WK() + w * 2)
            if state == 3 { polls_add(sv.p, tb(sv.wk, w, W_OUT()), 1, TAG_WK() + w * 2 + 1) }
        }
    }
    help_polls(sv)
    im_polls(sv)
}

fn server_event(mut sv: Server, tag: int, seen: int) {
    if tag == TAG_IN() { net_read(sv) ; return }
    if tag == TAG_OUT() { net_write(sv) ; return }
    if tag == TAG_ZY() { if sv.zy.sock >= 0 { zy_read(sv) } ; return }
    if tag == TAG_KQ() { help_ends(sv) ; return }
    if tag == TAG_FORK() { forks_seen(sv) ; return }
    if tag >= TAG_IM() { im_event(sv, tag - TAG_IM(), seen) ; return }
    if tag >= TAG_HP() { help_event(sv, (tag - TAG_HP()) / 2, ((tag - TAG_HP()) & 1) == 1, seen) ; return }
    let w = (tag - TAG_WK()) / 2
    if ((tag - TAG_WK()) & 1) == 1 {
        if tb(sv.wk, w, 0) == 3 { wk_out(sv, w) }
        return
    }
    if tb(sv.wk, w, 0) == 0 || tb(sv.wk, w, 0) == 5 { return }
    if (seen & 4) != 0 { wk_flush(sv, w) }
    if (seen & 57) != 0 { wk_read(sv, w) }
}

// The number of the thing behind a tag: another one when its row was used again
fn tag_serial(sv: Server, g: int) -> int {
    if g < TAG_HP() { return tb(sv.wk, (g - TAG_WK()) / 2, W_SER()) }
    if g < TAG_IM() { return tb(sv.hp, (g - TAG_HP()) / 2, H_ID()) }
    return tb(sv.im, (g - TAG_IM()) / 2, M_PID())
}

// Everything that has a limit of time. Returns ns until the next one is reached, -1 = nothing has one
fn server_watch(mut sv: Server) -> int {
    mut next = run_watch(sv)
    next = sooner(next, wk_watch(sv))
    next = sooner(next, strays(sv))
    next = sooner(next, help_watch(sv))
    let im = im_next(sv)
    if im >= 0 { next = sooner(next, im * 1000000) }
    return next
}

fn server_drained(sv: Server) -> bool {
    return sv.net.eof == 1 && sv.rq.live == 0 && sv.net.o.n == 0
}

// One round: wait, look, work. Rows may be used again while the events of one round are handled, so a worker is looked at
// only if it is the one that was waited for
fn server_round(mut sv: Server, most: int) {
    // What has no time left ends before work is given out and answers are sent: this may free a place or finish a request. Then the
    // same functions say when to look again; if they still changed something, nobody waits
    server_watch(sv)
    pump(sv)
    let mark = sv.run.live + sv.wk.live * 1000 + sv.rq.live * 1000000
    let next = server_watch(sv)
    net_write(sv)
    // The first watch or pump can finish the last request before mark is
    // taken. After EOF no new message will wake an idle worker or the CLI.
    if server_drained(sv) || sv.net.broken != 0 { return }
    server_polls(sv)
    mut ms = most
    if next >= 0 {
        let k = next / 1000000 + 1
        if ms < 0 || k < ms { ms = k }
    }
    if mark != sv.run.live + sv.wk.live * 1000 + sv.rq.live * 1000000 { ms = 0 }
    let n = polls_wait(sv.s, sv.p, ms)
    sv.now = now_ns(sv.s)
    if n <= 0 { return }
    mut serials = ints_new(sv.p.n)
    for i in irange(0, sv.p.n) {
        let g = sv.p.tag.d[i]
        mut v = 0
        if g >= TAG_WK() { v = tag_serial(sv, g) }
        ints_push(serials, v)
    }
    let count = sv.p.n
    for i in irange(0, count) {
        let seen = polls_seen(sv.p, i)
        if seen != 0 {
            let g = sv.p.tag.d[i]
            mut same = true
            if g >= TAG_WK() { same = tag_serial(sv, g) == serials.d[i] }
            if same { server_event(sv, g, seen) }
        }
    }
}

fn server_main(mut sv: Server) {
    fd_flags(sv.s, 0, false)
    // Only what can be waited for: a file as standard input is always ready
    if fd_stat(sv.s, 0) { if sv.s.w[0] == 0 { fd_flags(sv.s, 0, true) } }
    if fd_stat(sv.s, 1) { if sv.s.w[0] == 0 { fd_flags(sv.s, 1, true) } }
    sysi(sv.s, C_SIGNAL(), 13, 1, 0, 0)
    // A program of the desktop gives its children 256 descriptors; each connection and each written file of a cell needs one here
    proc_limit_up(sv.s, L_OPEN(), 10240)
    sv.now = now_ns(sv.s)
    while sv.net.broken == 0 {
        if server_drained(sv) { break }
        if sv.net.eof == 1 && sv.op.kq != 0 - 9 {
            // The host is leaving: what runs may end within two seconds
            sv.op.kq = 0 - 9
            sv.net.srv = 0
            subs_close(sv)
            for r in irange(0, sv.rq.n) {
                if tb(sv.rq, r, 0) != 0 { tb_set(sv.rq, r, R_WAIT(), min2(tb(sv.rq, r, R_WAIT()), sv.now + 2000000000)) }
            }
        }
        server_round(sv, 0 - 1)
    }
    server_end(sv)
}

// Stops everything that belongs to us. The zygote would do it as well when its socket ends
fn server_end(mut sv: Server) {
    for e in irange(0, sv.se.n) { se_free(sv, e) }
    for u in irange(0, sv.run.n) { if tb(sv.run, u, 0) != 0 { run_stop(sv, u) } }
    for w in irange(0, sv.wk.n) { wk_drop(sv, w) }
    help_end(sv)
    im_end(sv)
    if sv.zy.state != 0 {
        fd_close(sv.s, sv.zy.sock)
        // While it compiles the library it does not hear us; all that came from it was stopped above
        if sv.zy.warm == 1 { proc_kill(sv.s, sv.zy.pid, 9) }
        proc_reap(sv.s, sv.zy.pid, true)
    }
}
