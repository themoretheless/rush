// The files of the toolchain that the server reads: descriptions of the tools, the card, documents, declarations, modules of cells. They stand inside
// of the program as one block (home_object in tools/parts.sh): for each file a line `name bytes`, its text, a line end. RUSH_HOME names a folder
// that is read instead, for work on the toolchain itself. In paths the block is the folder `inside:`

fn home_inside(home: Bytes) -> bool { return run_is(home.d, 0, home.n, "inside:") }

// The text of a file of the toolchain, by its whole path. false: there is none
fn tool_file(mut s: Sys, path: Bytes, mut o: Bytes) -> bool {
    if home_inside(path) {
        let b = back_inside(s.h, "rush_home", "rush_home_end")
        mut p = 0
        while p < b.n {
            let name = p
            while b.d[p] != 32 { p += 1 }
            let size = p - name
            let n = inside_number(b, p + 1)
            while b.d[p] != 10 { p += 1 }
            p += 1
            if size == path.n - 8 { if same_run(b.d, name, path.d, 8, size) { put_slice(o, b.d, p, n) ; return true } }
            p += n + 1
        }
        return false
    }
    let fd = fd_open_at(s, 0 - 2, path, 4, 0)
    if fd < 0 { return false }
    let ok = fd_all(s, fd, 16777216, o)
    fd_close(s, fd)
    return ok
}
fn inside_number(b: Bytes, at: int) -> int {
    mut n = 0
    mut p = at
    while is_num(b.d[p]) { n = n * 10 + b.d[p] - 48 ; p += 1 }
    return n
}

// The files directly in a folder of the toolchain, as dir_names writes them: `f`, the name, a zero
fn tool_folder(mut s: Sys, path: Bytes, mut names: Bytes) {
    if !home_inside(path) {
        let fd = fd_open_at(s, 0 - 2, path, 1048580, 0)
        if fd >= 0 { dir_names(s, fd, 4000, names) }
        return
    }
    let b = back_inside(s.h, "rush_home", "rush_home_end")
    mut p = 0
    while p < b.n {
        let name = p
        while b.d[p] != 32 { p += 1 }
        let size = p - name
        let own = path.n - 8
        if size > own + 1 {
            if same_run(b.d, name, path.d, 8, own) && b.d[name + own] == 47 {
                mut deep = false
                for i in irange(name + own + 1, p) { if b.d[i] == 47 { deep = true } }
                if !deep { put(names, 102) ; put_slice(names, b.d, name + own + 1, size - own - 1) ; put(names, 0) }
            }
        }
        let n = inside_number(b, p + 1)
        while b.d[p] != 10 { p += 1 }
        p += 2 + n
    }
}
