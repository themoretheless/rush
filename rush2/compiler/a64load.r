// Runs an object in the compiler's own process, for tests: code in memory made for it,
// data within reach of adrp, relocations, detours for C functions that are far away.

struct Loaded {
    base: int, size: int,               // code
    data: int,                          // constants, data, zeroes, addresses of C symbols in this order
    ro: int, rw: int, zero: int, got: int,
    cell: Ints,                         // by name: cell with its address + 1
    detour: Ints,                       // by name: offset of its detour in the code + 1
    code: Bytes, mem: Bytes,
    v: i64_buf, h: Host,
    bad: int                            // name of a symbol that nobody defines
}

fn ld_align(x: int, to: int) -> int { return (x + to - 1) & (0 - to) }

fn ld_map(mut h: Host, at: int, size: int, prot: int, flags: int) -> int { return host_c6(h, "mmap", at, size, prot, flags, 0 - 1, 0) }

// Address of a C function, 0 when there is none
fn ld_find(mut l: Loaded, m: Ir, name: int) -> int {
    l.h.name.n = 0
    put_name(l.h.name, m.names, name)
    put(l.h.name, 0)
    let at = host_find(l.h.name.d)
    if at == 0 && l.bad < 0 { l.bad = name }
    return at
}

fn ld_defined(o: Obj, name: int) -> bool {
    if name >= o.syms.sect.n { return false }
    return o.syms.sect.d[name] != 0
}

fn ld_address(l: Loaded, o: Obj, name: int) -> int {
    let sect = o.syms.sect.d[name]
    let off = o.syms.off.d[name]
    if sect == S_TEXT() { return l.base + off }
    if sect == S_RO() { return l.data + l.ro + off }
    if sect == S_DATA() { return l.data + l.rw + off }
    return l.data + l.zero + off
}

fn ld_new(o: Obj, m: Ir) -> Loaded {
    mut l = Loaded { base: 0, size: 0, data: 0, ro: 0, rw: 0, zero: 0, got: 0, cell: ints_new(64), detour: ints_new(64), code: bytes_new(o.text.n + 65536), mem: bytes_new(4096), v: i64_buf(16), h: host_new(), bad: 0 - 1 }
    ints_fill(l.cell, m.names.start.n, 0)
    ints_fill(l.detour, m.names.start.n, 0)
    return l
}

// Makes the copy of the code with a detour for every C function that is called
fn ld_code(mut l: Loaded, o: Obj, m: Ir) {
    put_slice(l.code, o.text.d, 0, o.text.n)
    mut cells = 0
    mut i = 0
    while i < o.rels.at.n {
        let name = o.rels.name.d[i]
        let kind = o.rels.kind.d[i]
        if kind == R_CALL() && !ld_defined(o, name) && l.detour.d[name] == 0 {
            while (l.code.n & 7) != 0 { put_u32(l.code, W_NOP()) }
            l.detour.d[name] = l.code.n + 1
            // ldr x17, #8; br x17; address. x16 carries the address of the caller of a failed check
            put_u32(l.code, enc_literal(1) + (2 << 5) + 17)
            put_u32(l.code, W_BR() + (17 << 5))
            put_u64(l.code, ld_find(l, m, name))
        }
        if (kind == R_GOTPAGE() || kind == R_GOTLOW()) && l.cell.d[name] == 0 {
            cells += 1
            l.cell.d[name] = cells
        }
        i += 1
    }
    l.ro = 0
    l.rw = ld_align(o.ro.n, 4096)
    l.zero = l.rw + ld_align(o.data.n, 4096)
    l.got = l.zero + ld_align(o.zero, 4096)
    l.size = ld_align(l.code.n, 16384)
    bytes_room(l.mem, l.got + 8 * cells)
    l.mem.n = l.got + 8 * cells
}

fn ld_page(w: int, from: int, to: int) -> int {
    let d = (to >> 12) - (from >> 12)
    return w + ((d & 3) << 29) + (((d >> 2) & 0x7FFFF) << 5)
}

fn ld_relocate(mut l: Loaded, o: Obj, i: int) {
    let at = o.rels.at.d[i]
    let kind = o.rels.kind.d[i]
    let name = o.rels.name.d[i]
    if kind == R_ABS() {
        let base = if o.rels.sect.d[i] == S_RO() { l.ro } else { l.rw }
        mut k = 0
        let x = if ld_defined(o, name) { ld_address(l, o, name) + o.rels.add.d[i] } else { 0 }
        while k < 8 {
            l.mem.d[base + at + k] = (x >> (8 * k)) & 255
            k += 1
        }
        return
    }
    let w = get_u32(l.code, at)
    let here = l.base + at
    if kind == R_CALL() {
        let to = if ld_defined(o, name) { ld_address(l, o, name) } else { l.base + l.detour.d[name] - 1 }
        set_u32(l.code, at, w + (((to - here) >> 2) & 0x3FFFFFF))
        return
    }
    let got = kind == R_GOTPAGE() || kind == R_GOTLOW()
    let to = if got { l.data + l.got + 8 * (l.cell.d[name] - 1) } else { ld_address(l, o, name) + o.rels.add.d[i] }
    if kind == R_PAGE() || kind == R_GOTPAGE() { set_u32(l.code, at, ld_page(w, here, to)) }
    else if kind == R_LOW() { set_u32(l.code, at, w + ((to & 4095) << 10)) }
    else { set_u32(l.code, at, w + (((to & 4095) >> 3) << 10)) }
}

fn ld_copy(mut l: Loaded, to: int, from: int, n: int) {
    l.v[0] = to
    l.v[1] = from
    l.v[2] = n
    host_copy(l.v)
}

// Puts the program into memory; false when memory or a C function is missing
fn ld_load(mut l: Loaded, o: Obj, m: Ir) -> bool {
    ld_code(l, o, m)
    l.base = ld_map(l.h, 0, l.size, 7, 6146)
    l.data = ld_map(l.h, l.base + l.size, ld_align(l.mem.n + 1, 16384), 3, 4098)
    if l.base == 0 - 1 || l.data == 0 - 1 { return false }
    let far = l.data - l.base
    if far >= 1 << 31 || far < 0 - (1 << 31) { return false }
    mut i = 0
    while i < m.names.start.n {
        if l.cell.d[i] != 0 {
            let x = ld_find(l, m, i)
            mut k = 0
            while k < 8 {
                l.mem.d[l.got + 8 * (l.cell.d[i] - 1) + k] = (x >> (8 * k)) & 255
                k += 1
            }
        }
        i += 1
    }
    i = 0
    while i < o.ro.n {
        l.mem.d[l.ro + i] = o.ro.d[i]
        i += 1
    }
    i = 0
    while i < o.data.n {
        l.mem.d[l.rw + i] = o.data.d[i]
        i += 1
    }
    i = 0
    while i < o.rels.at.n {
        ld_relocate(l, o, i)
        i += 1
    }
    if l.bad >= 0 { return false }
    ld_copy(l, l.data, host_addr(l.mem.d), l.mem.n)
    host_c(l.h, "pthread_jit_write_protect_np", 0, 0, 0, 0)
    ld_copy(l, l.base, host_addr(l.code.d), l.code.n)
    host_c(l.h, "pthread_jit_write_protect_np", 1, 0, 0, 0)
    host_c(l.h, "sys_icache_invalidate", l.base, l.code.n, 0, 0)
    return true
}
