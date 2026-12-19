// CLI entrypoint for Rush Hub (.NET Aspire-style local orchestrator & telemetry dashboard)
// Usage: rush hub [hub.toml | Rush.toml | stack.json | port] [manifest]

fn hub_cli_is_digits(s: str) -> int {
    let n = len(s)
    if n <= 0 { return 0 }
    mut b = u8_buf(n + 2)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        let ch = b[i]
        if ch < 48 || ch > 57 { return 0 }
        i += 1
    }
    return 1
}

fn hub_cli_dirname(path: str) -> str {
    let n = len(path)
    if n <= 0 { return "" }
    mut b = u8_buf(n + 2)
    u8_write_str(b, 0, path)
    mut last = -1
    mut i = 0
    while i < n {
        if b[i] == 47 { last = i }
        i += 1
    }
    if last < 0 { return "" }
    if last == 0 { return "/" }
    return io_string(b, 0, last)
}

fn cli_main() -> int {
    mut port = 8790
    mut explicit_port = 0
    mut has_stack = 0
    mut stack_path = ""
    if io_argc() >= 1 {
        let arg0 = io_arg(0)
        if hub_str_eq_lit(arg0, "-h") != 0 || hub_str_eq_lit(arg0, "--help") != 0 {
            mut hb = u8_buf(96)
            mut hp = u8_write_str(hb, 0, "Usage: rush hub [hub.toml | Rush.toml | stack.json | port] [manifest]")
            hb[hp] = 10
            hp += 1
            io_write(1, hb, 0, hp)
            return 0
        }
        let n0 = len(arg0)
        if n0 > 0 {
            if hub_cli_is_digits(arg0) != 0 {
                mut b0 = u8_buf(n0 + 4)
                u8_write_str(b0, 0, arg0)
                let p0 = hub_parse_i64(b0, 0, n0)
                if p0 > 0 && p0 < 65536 {
                    port = p0
                    explicit_port = 1
                }
            } else {
                stack_path = arg0
                has_stack = 1
            }
        }
    }
    if io_argc() >= 2 {
        stack_path = io_arg(1)
        if len(stack_path) > 0 { has_stack = 1 }
    }

    if has_stack == 0 {
        if io_stat("hub.toml", 1) >= 0 {
            stack_path = "hub.toml"
            has_stack = 1
        } else if io_stat("Rush.toml", 1) >= 0 {
            stack_path = "Rush.toml"
            has_stack = 1
        } else if io_stat("stack.json", 1) >= 0 {
            stack_path = "stack.json"
            has_stack = 1
        }
    }

    mut st = hub_store_new()
    mut stack = hub_stack_new(port)
    let tests_env = io_env("RUSH_TEST_OUT")
    mut tests_dir = ".tests"
    if len(tests_env) > 0 { tests_dir = tests_env }
    if len(tests_dir) > 0 && hub_str_eq_lit(tests_dir, "none") == 0 && hub_str_eq_lit(tests_dir, "off") == 0 {
        hub_store_load_tests_dir(st, tests_dir, 0)
    }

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
                let base_dir = hub_cli_dirname(stack_path)
                hub_stack_load_auto(stack, raw, 0, got, base_dir)
                if explicit_port == 0 {
                    port = hub_stack_port(stack)
                } else {
                    hub_stack_set_port(stack, port)
                }
            }
            io_close(fd)
        }
    }

    let tls_mode = io_env("RUSH_HUB_TLS")
    let tls_cert = io_env("RUSH_HUB_TLS_CERT")
    let tls_key = io_env("RUSH_HUB_TLS_KEY")
    let tls_client_ca = io_env("RUSH_HUB_TLS_CLIENT_CA")
    mut srv = if len(tls_cert) > 0 && len(tls_key) > 0 {
        hub_server_bind_tls(port, tls_cert, tls_key, st, stack)
    } else if hub_str_eq_lit(tls_mode, "auto") != 0 {
        hub_server_bind_tls_auto(port, st, stack)
    } else {
        hub_server_bind(port, st, stack)
    }
    if hub_server_fd(srv) < 0 { return 10 }
    if srv.is_tls != 0 && len(tls_client_ca) > 0 {
        let cafd = io_open(tls_client_ca, 0)
        if cafd >= 0 {
            mut cab = u8_buf(32768)
            mut catot = 0
            while catot < 32768 {
                let nr = io_read(cafd, cab, catot, 32768 - catot)
                if nr <= 0 { break }
                catot += nr
            }
            io_close(cafd)
            if catot > 0 {
                hub_server_set_client_ca_pem(srv, io_string(cab, 0, catot), 1)
            }
        }
    }
    let bound = hub_server_port(srv)

    if hub_stack_count(stack) > 0 {
        hub_stack_start_all(stack, st, 3000)
    }

    mut msg = u8_buf(256)
    mut mp = 0
    if srv.is_tls != 0 {
        mp = u8_write_str(msg, 0, "Rush Hub listening on https://127.0.0.1:")
    } else {
        mp = u8_write_str(msg, 0, "Rush Hub listening on http://127.0.0.1:")
    }
    mp += u8_write_int(msg, mp, bound)
    msg[mp] = 47; mp += 1
    let fp = hub_server_cert_fingerprint(srv)
    if srv.is_tls != 0 && len(fp) > 0 {
        mp += u8_write_str(msg, mp, " (sha256:")
        mp += u8_write_str(msg, mp, fp)
        msg[mp] = 41; mp += 1
    }
    msg[mp] = 10; mp += 1
    io_write(1, msg, 0, mp)

    hub_server_serve_forever(srv)
    hub_stack_stop_all(stack)
    hub_server_close(srv)
    return 0
}

cli_main()
