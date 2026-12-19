// Native pure-Rush environment checker (`rush doctor`).
// Compiled AOT via --io --status --emit-asm to build/libexec/doctor.

fn print_str(s: str) {
    let n = len(s)
    if n <= 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut done = 0
    while done < n {
        let w = io_write(1, b, done, n - done)
        if w <= 0 { return -1 }
        done += w
    }
    return 0
}

fn print_line(s: str) {
    print_str(s)
    mut nl = u8_buf(1)
    nl[0] = 10
    io_write(1, nl, 0, 1)
    return 0
}

fn file_exists(path: str) -> int {
    if len(path) == 0 { return 0 }
    if io_stat(path, 1) >= 0 { return 1 }
    return 0
}

fn is_exec_file(path: str) -> int {
    if len(path) == 0 { return 0 }
    let mode = io_stat(path, 1)
    if mode < 0 { return 0 }
    if (mode & 61440) != 32768 { return 0 } // S_IFREG
    if (mode & 73) == 0 { return 0 }        // X bits
    return 1
}

fn check_core(label: str, path: str, exec_req: int) -> int {
    mut ok = 0
    if exec_req != 0 {
        ok = is_exec_file(path)
    } else {
        ok = file_exists(path)
    }
    if ok != 0 {
        print_str("[ok]   ")
        print_str(label)
        print_str(": ")
        print_line(path)
        return 0
    }
    print_str("[fail] ")
    print_str(label)
    print_str(": missing (")
    print_str(path)
    print_line(")")
    return 1
}

fn check_optional_list(label: str, env_name: str, p1: str, p2: str, hint: str) -> int {
    let ev = io_env(env_name)
    if len(ev) > 0 && file_exists(ev) != 0 {
        print_str("[ok]   ")
        print_str(label)
        print_str(": ")
        print_str(ev)
        print_str(" (via ")
        print_str(env_name)
        print_line(")")
        return 0
    }
    if file_exists(p1) != 0 {
        print_str("[ok]   ")
        print_str(label)
        print_str(": ")
        print_line(p1)
        return 0
    }
    if file_exists(p2) != 0 {
        print_str("[ok]   ")
        print_str(label)
        print_str(": ")
        print_line(p2)
        return 0
    }
    print_str("[warn] ")
    print_str(label)
    print_str(": not found (")
    print_str(hint)
    print_line(")")
    return 0
}

fn check_optional_file(label: str, p1: str, p2: str, p3: str, p4: str) -> int {
    if len(p1) > 0 && file_exists(p1) != 0 {
        print_str("[ok]   "); print_str(label); print_str(": "); print_line(p1)
        return 0
    }
    if len(p2) > 0 && file_exists(p2) != 0 {
        print_str("[ok]   "); print_str(label); print_str(": "); print_line(p2)
        return 0
    }
    if len(p3) > 0 && file_exists(p3) != 0 {
        print_str("[ok]   "); print_str(label); print_str(": "); print_line(p3)
        return 0
    }
    if len(p4) > 0 && file_exists(p4) != 0 {
        print_str("[ok]   "); print_str(label); print_str(": "); print_line(p4)
        return 0
    }
    print_str("[warn] "); print_str(label); print_line(": not found")
    return 0
}

fn check_rush_bin() -> int {
    let env_bin = io_env("RUSH_BIN")
    if len(env_bin) > 0 && is_exec_file(env_bin) != 0 {
        print_str("[ok]   rush: "); print_line(env_bin)
        return 0
    }
    if is_exec_file("./build/rush") != 0 {
        print_str("[ok]   rush: "); print_line(io_realpath("./build/rush"))
        return 0
    }
    if is_exec_file("./bin/rush") != 0 {
        print_str("[ok]   rush: "); print_line(io_realpath("./bin/rush"))
        return 0
    }
    if is_exec_file("../bin/rush") != 0 {
        print_str("[ok]   rush: "); print_line(io_realpath("../bin/rush"))
        return 0
    }
    print_line("[warn] rush: binary not found in ./build/rush, ./bin/rush, or ../bin/rush (set RUSH_BIN)")
    return 0
}

fn check_metal_note() -> int {
    let fwk = "/System/Library/Frameworks/Metal.framework/Metal"
    if file_exists(fwk) != 0 {
        print_line("[ok]   metal: /System/Library/Frameworks/Metal.framework")
    } else {
        print_line("[warn] metal: framework not detected")
    }
    return 0
}

fn main() -> int {
    print_line("rush doctor — environment check")
    mut failures = 0

    failures += check_core("clang", "/usr/bin/clang", 1)
    failures += check_core("git", "/usr/bin/git", 1)
    check_rush_bin()

    check_optional_file("libexec/pkg", "./build/libexec/pkg", "./libexec/pkg", "../libexec/pkg", "/usr/local/libexec/rush/pkg")
    check_optional_file("libexec/mcp", "./build/libexec/mcp", "./libexec/mcp", "../libexec/mcp", "/usr/local/libexec/rush/mcp")
    check_optional_file("libexec/doctor", "./build/libexec/doctor", "./libexec/doctor", "../libexec/doctor", "/usr/local/libexec/rush/doctor")
    check_optional_file("libexec/hub", "./build/libexec/hub", "./libexec/hub", "../libexec/hub", "/usr/local/libexec/rush/hub")
    check_optional_file("include/rush.h", "./include/rush.h", "../include/rush.h", "", "")

    check_optional_list(
        "openssl3",
        "RUSH_SSL_DYLIB",
        "/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib",
        "/usr/local/opt/openssl@3/lib/libssl.3.dylib",
        "optional for TLS/HTTP2/HTTP3; override via RUSH_SSL_DYLIB"
    )
    check_optional_list(
        "libsodium",
        "RUSH_SODIUM_DYLIB",
        "/opt/homebrew/opt/libsodium/lib/libsodium.dylib",
        "/usr/local/opt/libsodium/lib/libsodium.dylib",
        "optional for AEAD; override via RUSH_SODIUM_DYLIB"
    )
    check_metal_note()

    if failures > 0 {
        print_line("doctor: core check failed")
        return 1
    }
    print_line("doctor: core toolchain OK")
    return 0
}

main()
