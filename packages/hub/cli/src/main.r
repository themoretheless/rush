// CLI entrypoint for Rush Hub (.NET Aspire-style local orchestrator & telemetry dashboard)
// Usage: rush-pkg run -- --io [port] [stack.json]

fn cli_main() -> int {
    mut port = 8790
    mut has_stack = 0
    mut stack_path = ""
    if io_argc() >= 1 {
        let arg0 = io_arg(0)
        let n0 = len(arg0)
        if n0 > 0 {
            mut b0 = u8_buf(n0 + 4)
            u8_write_str(b0, 0, arg0)
            let p0 = hub_parse_i64(b0, 0, n0)
            if p0 > 0 && p0 < 65536 {
                port = p0
            }
        }
    }
    if io_argc() >= 2 {
        stack_path = io_arg(1)
        if len(stack_path) > 0 { has_stack = 1 }
    }

    mut st = hub_store_new()
    mut stack = hub_stack_new(port)

    if has_stack != 0 {
        let fd = io_open(stack_path, 0)
        if fd >= 0 {
            let fsize = io_seek(fd, 0, 2)
            let _sk = io_seek(fd, 0, 0)
            if fsize > 0 && fsize <= 1048576 {
                mut raw = u8_buf(fsize + 8)
                mut got = 0
                while got < fsize {
                    let nr = io_read(fd, raw, got, fsize - got)
                    if nr <= 0 { break }
                    got += nr
                }
                hub_stack_load_json(stack, raw, 0, got)
            }
            io_close(fd)
        }
    }

    mut srv = hub_server_bind(port, st, stack)
    if hub_server_fd(srv) < 0 { return 10 }
    let bound = hub_server_port(srv)

    if hub_stack_count(stack) > 0 {
        hub_stack_start_all(stack, st, 3000)
    }

    mut msg = u8_buf(128)
    mut mp = u8_write_str(msg, 0, "Rush Hub listening on http://127.0.0.1:")
    mp += u8_write_int(msg, mp, bound)
    msg[mp] = 47; msg[mp + 1] = 10; mp += 2
    io_write(1, msg, 0, mp)

    hub_server_serve_forever(srv)
    hub_stack_stop_all(stack)
    hub_server_close(srv)
    return 0
}

cli_main()
