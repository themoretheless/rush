// Machine code of a program before it has addresses: what a back end produces
// and what the image writer (Mach-O file or memory) consumes. docs/ir.md

// ---- sections ------------------------------------------------------------------
fn S_TEXT() -> int { return 1 }
fn S_RO() -> int { return 2 }           // constants
fn S_DATA() -> int { return 3 }         // writable, with contents
fn S_ZERO() -> int { return 4 }         // writable, zero at start

// ---- relocations: what stands at an offset of a section ---------------------------
fn R_CALL() -> int { return 1 }         // bl or b to a symbol; a jump in between may change x17
fn R_PAGE() -> int { return 2 }         // adrp, page of a symbol of this image
fn R_LOW() -> int { return 3 }          // add, load or store: low 12 bits of the address
fn R_GOTPAGE() -> int { return 4 }      // adrp, page of the cell that holds the address of a C symbol
fn R_GOTLOW() -> int { return 5 }       // ldr x, low 12 bits of the address of that cell
fn R_ABS() -> int { return 6 }          // eight bytes: the address
// 7 to 31 belong to the image writer (image.r). On x86-64 a distance counts from the end of its four bytes:
fn R_PC32() -> int { return 32 }        // to a symbol of this image
fn R_GOTPC32() -> int { return 33 }     // to the cell that holds the address of a C symbol

struct Rels { at: Ints, sect: Ints, kind: Ints, name: Ints, add: Ints }

// Indexed by name (the names of the module): section 0 = not defined in this program
struct Syms { sect: Ints, off: Ints, size: Ints }

// ---- tables for messages ------------------------------------------------------------
// The code of a failed check calls rt_trapped; `at` is the offset of the return
// address. left and right tell where the operands are at that moment:
// kind + (number << 8)
fn L_NONE() -> int { return 0 }
fn L_X() -> int { return 1 }            // register x, 64 bits
fn L_W() -> int { return 2 }            // register w, 32 bits
fn L_CONST() -> int { return 3 }        // the number itself
fn L_STACK() -> int { return 4 }        // 8 bytes at sp + number
fn L_D() -> int { return 5 }
fn L_S() -> int { return 6 }
struct Traps { at: Ints, site: Ints, left: Ints, right: Ints, leaf: Ints }  // leaf = 1: x16 holds the caller's return address, there is no frame record

// Return addresses of calls and the place in the source, for the list of callers
struct Lines { at: Ints, pos: Ints }

struct Funs { name: Ints, start: Ints, size: Ints }

struct Obj {
    text: Bytes, ro: Bytes, data: Bytes, zero: int,
    rels: Rels, syms: Syms,
    traps: Traps, lines: Lines, funs: Funs,
    linux: bool,                        // for Linux: whoever makes the object says so before the back end begins
    x64: bool, windows: bool            // machine code for x86-64; for Windows
}

fn obj_new() -> Obj {
    return Obj {
        text: bytes_new(65536), ro: bytes_new(4096), data: bytes_new(4096), zero: 0,
        rels: Rels { at: ints_new(1024), sect: ints_new(1024), kind: ints_new(1024), name: ints_new(1024), add: ints_new(1024) },
        syms: Syms { sect: ints_new(1024), off: ints_new(1024), size: ints_new(1024) },
        traps: Traps { at: ints_new(1024), site: ints_new(1024), left: ints_new(1024), right: ints_new(1024), leaf: ints_new(1024) },
        lines: Lines { at: ints_new(1024), pos: ints_new(1024) },
        funs: Funs { name: ints_new(256), start: ints_new(256), size: ints_new(256) },
        linux: false, x64: false, windows: false
    }
}

fn obj_rel(mut o: Obj, sect: int, at: int, kind: int, name: int, add: int) {
    ints_push(o.rels.at, at)
    ints_push(o.rels.sect, sect)
    ints_push(o.rels.kind, kind)
    ints_push(o.rels.name, name)
    ints_push(o.rels.add, add)
}

fn obj_sym(mut o: Obj, name: int, sect: int, off: int, size: int) {
    while o.syms.sect.n <= name {
        ints_push(o.syms.sect, 0)
        ints_push(o.syms.off, 0)
        ints_push(o.syms.size, 0)
    }
    o.syms.sect.d[name] = sect
    o.syms.off.d[name] = off
    o.syms.size.d[name] = size
}

fn obj_trap(mut o: Obj, at: int, site: int, left: int, right: int, leaf: int) {
    ints_push(o.traps.at, at)
    ints_push(o.traps.site, site)
    ints_push(o.traps.left, left)
    ints_push(o.traps.right, right)
    ints_push(o.traps.leaf, leaf)
}

fn obj_line(mut o: Obj, at: int, pos: int) {
    ints_push(o.lines.at, at)
    ints_push(o.lines.pos, pos)
}

// Copies the data of a module into its sections and defines their names
fn obj_data(mut o: Obj, m: Ir) {
    mut i = 0
    while i < m.dat.name.n {
        let align = m.dat.align.d[i]
        let size = m.dat.size.d[i]
        let mode = m.dat.mode.d[i]
        if mode == 2 {
            while (o.zero & (align - 1)) != 0 { o.zero += 1 }
            obj_sym(o, m.dat.name.d[i], S_ZERO(), o.zero, size)
            o.zero += size
        } else if mode == 1 {
            while (o.data.n & (align - 1)) != 0 { put(o.data, 0) }
            obj_sym(o, m.dat.name.d[i], S_DATA(), o.data.n, size)
            obj_data_rels(o, m, i, S_DATA(), o.data.n)
            put_slice(o.data, m.bytes.d, m.dat.start.d[i], size)
        } else {
            while (o.ro.n & (align - 1)) != 0 { put(o.ro, 0) }
            obj_sym(o, m.dat.name.d[i], S_RO(), o.ro.n, size)
            obj_data_rels(o, m, i, S_RO(), o.ro.n)
            put_slice(o.ro, m.bytes.d, m.dat.start.d[i], size)
        }
        i += 1
    }
}

fn obj_data_rels(mut o: Obj, m: Ir, i: int, sect: int, base: int) {
    mut k = 0
    while k < m.dat.nrel.d[i] {
        let p = m.dat.rel.d[i] + 2 * k
        obj_rel(o, sect, base + m.pool.d[p], R_ABS(), m.pool.d[p + 1], 0)
        k += 1
    }
}
