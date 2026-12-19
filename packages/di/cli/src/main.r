// CLI wrapper for Pure.DI codegen (`di` over `codegen` + `lifecycle`).
// Usage: rush --io --status <cli> -- <in1.r> [in2.r ...] [--comp <Name>] [--mermaid] [-o <output.r>]

fn di_cli_write_all(fd: int, buf: u8_buf, total: int) -> int {
    mut wrote = 0
    while wrote < total {
        let nw = io_write(fd, buf, wrote, total - wrote)
        if nw <= 0 { return -1 }
        wrote += nw
    }
    return 0
}

fn di_cli_print_err(sp: DiSpec) -> int {
    mut eb = u8_buf(1024)
    let en = di_format_error(sp, eb, 1024)
    if en > 0 {
        eb[en] = 10
        let _w = di_cli_write_all(2, eb, en + 1)
    }
    return 0
}

struct _DiCliBuf {
    data: u8_buf,
    len: int,
    cap: int
}

fn _di_cli_buf_grow(mut b: _DiCliBuf, extra: int) -> int {
    if b.len + extra <= b.cap { return 0 }
    mut nc = b.cap
    if nc < 4096 { nc = 4096 }
    while nc < b.len + extra { nc = nc * 2 }
    mut nd = u8_buf(nc)
    if b.len > 0 { buf_copy(nd, 0, b.data, 0, b.len) }
    b.data = nd
    b.cap = nc
    return 0
}

fn _di_cli_read_file_append(mut b: _DiCliBuf, path: str) -> int {
    let fd = io_open(path, 0)
    if fd < 0 { return 3 }
    let fsize = io_seek(fd, 0, 2)
    if fsize < 0 { io_close(fd); return 4 }
    let _sk = io_seek(fd, 0, 0)

    _di_cli_buf_grow(b, fsize + 4)
    mut got = 0
    while got < fsize {
        let nr = io_read(fd, b.data, b.len + got, fsize - got)
        if nr <= 0 { break }
        got += nr
    }
    io_close(fd)
    b.len = b.len + got
    b.data[b.len] = 10
    b.len = b.len + 1
    return 0
}

fn di_cli_main() -> int {
    let argc = io_argc()
    if argc < 1 { return 2 }

    mut inputs = array(64, "")
    mut n_inputs = 0
    mut out_path = ""
    mut comp_name = ""
    mut mermaid = 0

    mut i = 0
    while i < argc {
        let a = io_arg(i)
        if str_eq(a, "-o") != 0 {
            i += 1
            if i >= argc { return 2 }
            out_path = io_arg(i)
        } else if str_eq(a, "--comp") != 0 {
            i += 1
            if i >= argc { return 2 }
            comp_name = io_arg(i)
        } else if str_eq(a, "--mermaid") != 0 {
            mermaid = 1
        } else {
            if n_inputs >= 64 { return 2 }
            inputs[n_inputs] = a
            n_inputs += 1
        }
        i += 1
    }

    if n_inputs <= 0 { return 2 }

    mut src = _DiCliBuf { data: u8_buf(16384), len: 0, cap: 16384 }
    mut fi = 0
    while fi < n_inputs {
        let rc = _di_cli_read_file_append(src, inputs[fi])
        if rc != 0 { return rc }
        fi += 1
    }

    mut sp = di_spec_new(256, 1024, 128)
    let perr = di_parse_named(src.data, 0, src.len, comp_name, sp)
    if perr != 0 {
        di_cli_print_err(sp)
        return 10 + perr
    }

    let rerr = di_resolve(sp)
    if rerr != 0 {
        di_cli_print_err(sp)
        return 20 + rerr
    }

    let out_cap = 2 * 1024 * 1024
    mut out = u8_buf(out_cap)
    mut out_len = 0
    if mermaid != 0 {
        out_len = di_emit_mermaid(sp, out, out_cap)
    } else {
        out_len = di_emit(sp, out, out_cap)
    }
    if out_len < 0 {
        di_cli_print_err(sp)
        return 30 - out_len
    }

    if len(out_path) > 0 {
        let wfd = io_open(out_path, 5)
        if wfd < 0 { return 5 }
        let _tr = io_truncate(wfd, 0)
        let wr = di_cli_write_all(wfd, out, out_len)
        io_close(wfd)
        if wr != 0 { return 6 }
    } else {
        if di_cli_write_all(1, out, out_len) != 0 { return 6 }
    }
    return 0
}

di_cli_main()
