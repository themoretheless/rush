// The PE format of Windows on x86-64: programs that are written. It works on the tables of image.r like elf.r, which also
// reads the object files: the runtime is assembled as ELF for every system but macOS. No tool of the system takes part.
//
// The image lies in memory as it is laid out in l.out: a page for the headers, code (.text), constants (.rdata) with the
// tables of imports, data and zeros (.data), and behind them the list of the places with addresses (.reloc). In the file the
// sections follow each other at multiples of 512 bytes. The same input gives the same bytes: there is no time in the file.
//
// Functions of Windows (pe_names.r) are named by object files in two ways: __imp_NAME is the cell with the address of NAME,
// as for every compiler of this system; NAME alone is a jump through this cell.

fn PE_BASE() -> int { return 0x140000000 }      // where the image wants to stand; the system moves it
fn PE_FILE_ALIGN() -> int { return 512 }
fn PE_HEAD() -> int { return 64 }               // the header of DOS, which only says where the real one begins
fn PE_OPTIONAL() -> int { return 240 }          // bytes of the second header
fn PE_SECTION() -> int { return 40 }
// In memory. Windows 11 starts nothing larger; distances of 32 bits with their sign would reach a little further
fn PE_MOST() -> int { return 0x77000000 }
fn PE_START_BYTES() -> int { return 27 }
fn PE_JUMP_BYTES() -> int { return 8 }
// Main thread. Compiled code moves rsp by up to 64 KiB without touching what lies between, but Windows hands out a stack page
// by page and only to who touches the next one. So all of it is there from the start
fn PE_STACK() -> int { return 8 << 20 }

struct PeFile {
    lib: Ints,                          // by name in l.names: number of the library that exports it + 1
    num: Ints,                          // by name: number of its import + 1
    names: Ints, libs: Ints, cell: Ints, // by import: name, library, offset of its cell
    row: Ints, of: Ints, bare: Ints,    // rows that ask: the import, 1 = NAME, 0 = __imp_NAME
    asked: Ints,                        // by row: 1 = the program itself asks
    cells: int, tables: int, jumps: int, // pieces: cells, what the system reads to fill them, jumps; -1 = there are none
    ncells: int, lists: int,            // cells with the zero behind those of each library; where `table` has its list of them
    table: Bytes, moves: Bytes,         // contents of .rdata about imports, of .reloc
    head: Bytes, secs: Bytes, nsecs: int, // headers, table of sections
    code: int, consts: int,             // bytes of code and of everything else in the file
    start: int, moves_at: int           // places
}

fn pe_new() -> PeFile {
    return PeFile {
        lib: ints_new(1024), num: ints_new(1024), names: ints_new(64), libs: ints_new(64), cell: ints_new(64),
        row: ints_new(64), of: ints_new(64), bare: ints_new(64), asked: ints_new(64), cells: 0 - 1, tables: 0 - 1, jumps: 0 - 1, ncells: 0, lists: 0,
        table: bytes_new(4096), moves: bytes_new(4096), head: bytes_new(1024), secs: bytes_new(256), nsecs: 0, code: 0, consts: 0, start: 0, moves_at: 0
    }
}

// Links for Windows on x86-64 from now on; directly after link_new or link_reset
fn link_windows(mut l: Link) {
    l.opts.linux = true
    l.opts.x64 = true
    l.opts.windows = true
}

// ---- imports ---------------------------------------------------------------------------------------------------------------
fn pe_known(mut l: Link, mut x: PeFile) {
    mut b = bytes_new(16384)
    for lib in irange(0, PE_LIBS()) {
        b.n = 0
        pe_names(b, lib)
        mut from = 0
        for i in irange(0, b.n) {
            if b.d[i] == 32 {
                let name = name_of(l.names, b.d, from, i - from)
                while x.lib.n <= name { ints_push(x.lib, 0) }
                x.lib.d[name] = lib + 1
                from = i + 1
            }
        }
    }
}

// The function a name asks for: what stands behind __imp_, or the name itself
fn pe_function(mut l: Link, name: int) -> int {
    if !link_name_starts(l.names, name, "__imp_") { return name }
    l.text.n = 0
    put_slice(l.text, l.names.text.d, l.names.start.d[name] + 6, l.names.size.d[name] - 6)
    return name_of(l.names, l.text.d, 0, l.text.n)
}

// Finds the library of every symbol nobody defines
fn pe_imports(mut l: Link, mut x: PeFile) {
    let n = l.rows.name.n
    ints_fill(x.asked, n, 0)
    for i in irange(0, l.outer.n) { x.asked.d[l.mod.row.d[l.outer.d[i]] - 1] = 1 }
    mut r = 0
    while r < n {
        if (l.rows.flags.d[r] & SYM_USED()) != 0 && l.rows.piece.d[r] == ROW_NOWHERE() {
            let name = l.rows.name.d[r]
            let f = if name < 0 { 0 } else { pe_function(l, name) }
            // Compiled code passes arguments in other registers than Windows expects, and it would call the cell instead of
            // what stands in it: only object files name functions of Windows
            mut there = f < x.lib.n && x.asked.d[r] == 0
            if there { there = x.lib.d[f] != 0 }
            if there {
                ints_push(x.row, r)
                ints_push(x.of, pe_import(x, f))
                ints_push(x.bare, b2i(f == name))
            } else if (l.rows.flags.d[r] & SYM_OPTIONAL()) == 0 {
                link_missing(l, r)
            }
        }
        r += 1
    }
}

// Number of the import of a function
fn pe_import(mut x: PeFile, f: int) -> int {
    while x.num.n <= f { ints_push(x.num, 0) }
    if x.num.d[f] == 0 {
        x.num.d[f] = ints_push(x.names, f) + 1
        ints_push(x.libs, x.lib.d[f] - 1)
        ints_push(x.cell, 0)
    }
    return x.num.d[f] - 1
}

// Pieces for the imports. The rows that ask for them are defined by these pieces from now on
fn pe_import_pieces(mut l: Link, mut x: PeFile) {
    if x.names.n == 0 { return }
    x.ncells = 0
    for lib in irange(0, PE_LIBS()) {
        mut any = false
        for i in irange(0, x.names.n) {
            if x.libs.d[i] == lib {
                x.cell.d[i] = 8 * x.ncells
                x.ncells += 1
                any = true
            }
        }
        if any { x.ncells += 1 }
    }
    pe_put_imports(l, x, 0, 0)
    x.cells = link_piece_own(l, link_sec_named(l, SEG_CONST(), "__imports", SEC_CELLS(), 0), 8 * x.ncells, 8)
    x.tables = link_piece_own(l, link_sec_named(l, SEG_CONST(), "__import_names", SEC_PLAIN(), 1), x.table.n, 8)
    mut jumps = 0
    for i in irange(0, x.row.n) { jumps += x.bare.d[i] }
    if jumps > 0 { x.jumps = link_piece_own(l, link_sec_named(l, SEG_CODE(), "__jumps", SEC_CODE(), 1), PE_JUMP_BYTES() * jumps, 8) }
    jumps = 0
    for i in irange(0, x.row.n) {
        let r = x.row.d[i]
        if x.bare.d[i] == 1 {
            l.rows.piece.d[r] = x.jumps
            l.rows.off.d[r] = PE_JUMP_BYTES() * jumps
            jumps += 1
        } else {
            l.rows.piece.d[r] = x.cells
            l.rows.off.d[r] = x.cell.d[x.of.d[i]]
        }
    }
}

// What the system reads to fill the cells: a row of 20 bytes for each library, for each cell the place of a name, the names.
// at, cells: places of this table and of the cells. Written twice: the first time only its length matters
fn pe_put_imports(mut l: Link, mut x: PeFile, at: int, cells: int) {
    mut used = 0
    for lib in irange(0, PE_LIBS()) { used += b2i(pe_first(x, lib) >= 0) }
    let lists = link_align(20 * (used + 1), 8)
    x.lists = lists
    x.table.n = 0
    bytes_room(x.table, lists + 8 * x.ncells)
    link_zero(x.table, 0, lists + 8 * x.ncells)
    x.table.n = lists + 8 * x.ncells
    mut row = 0
    for lib in irange(0, PE_LIBS()) {
        let first = pe_first(x, lib)
        if first >= 0 {
            set_u32(x.table, row, at + lists + x.cell.d[first])
            set_u32(x.table, row + 12, at + x.table.n)
            set_u32(x.table, row + 16, cells + x.cell.d[first])
            pe_lib_name(x.table, lib)
            put(x.table, 0)
            row += 20
        }
    }
    for i in irange(0, x.names.n) {
        if (x.table.n & 1) != 0 { put(x.table, 0) }
        set_u64(x.table, lists + x.cell.d[i], at + x.table.n)
        elf_put_u16(x.table, 0)                 // a guess where the name stands in the library
        put_name(x.table, l.names, x.names.d[i])
        put(x.table, 0)
    }
}

// The first import from a library, -1 = there is none
fn pe_first(x: PeFile, lib: int) -> int {
    for i in irange(0, x.names.n) {
        if x.libs.d[i] == lib { return i }
    }
    return 0 - 1
}

fn pe_fill_imports(mut l: Link, mut x: PeFile) {
    if x.names.n == 0 { return }
    let at = link_part_place(l, x.tables)
    let cells = link_part_place(l, x.cells)
    pe_put_imports(l, x, at, cells)
    buf_copy(l.out.d, at, x.table.d, 0, x.table.n)
    // In the file the cells hold the same as the lists
    buf_copy(l.out.d, cells, x.table.d, x.lists, 8 * x.ncells)
    for i in irange(0, x.row.n) {
        if x.bare.d[i] == 1 { link_put_jump(l, link_row_place(l, x.row.d[i]), cells + x.cell.d[x.of.d[i]]) }
    }
}

// ---- places with addresses ---------------------------------------------------------------------------------------------------
// Writes the addresses for the place the image wants, and lists where they stand: by pages, each with its place, the size of
// its list and two bytes for each address
fn pe_moves(mut l: Link, mut x: PeFile) {
    link_order(l, l.fixes.at)
    x.moves.n = 0
    mut page = 0 - 1
    mut from = 0
    for i in irange(0, l.keys.n) {
        let k = l.keys.d[i] & 0xFFFFFFFF
        let at = l.fixes.at.d[k]
        if l.fixes.to.d[k] < 0 || l.fixes.add.d[k] == FIX_VAR() {
            link_fail(l, "an address is wanted that this system cannot give")
            return
        }
        set_u64(l.out, at, PE_BASE() + l.fixes.to.d[k] + (l.fixes.add.d[k] << 56))
        if at >> 12 != page {
            pe_moves_end(x, from)
            page = at >> 12
            from = x.moves.n
            put_u32(x.moves, page << 12)
            put_u32(x.moves, 0)
        }
        elf_put_u16(x.moves, 0xA000 + (at & 4095))
    }
    // An image without addresses still says that it can be moved
    if x.moves.n == 0 {
        put_u32(x.moves, x.start & ~4095)
        put_u32(x.moves, 0)
        elf_put_u16(x.moves, 0)
    }
    pe_moves_end(x, from)
}

fn pe_moves_end(mut x: PeFile, from: int) {
    if x.moves.n == from { return }
    if (x.moves.n & 3) != 0 { elf_put_u16(x.moves, 0) }
    set_u32(x.moves, from + 4, x.moves.n - from)
}

// ---- headers -----------------------------------------------------------------------------------------------------------------
// A section: the place in memory, its bytes there, those of them that stand in the file, and where
fn pe_put_section(mut x: PeFile, name: str, place: int, size: int, bytes: int, at: int, rights: int) {
    put_str(x.secs, name)
    for i in irange(len(name), 8) { put(x.secs, 0) }
    put_u32(x.secs, size)
    put_u32(x.secs, place)
    put_u32(x.secs, bytes)
    put_u32(x.secs, if bytes > 0 { at } else { 0 })
    put_u64(x.secs, 0)
    put_u32(x.secs, 0)
    put_u32(x.secs, rights)
    x.nsecs += 1
}

fn pe_put_table(mut b: Bytes, at: int, size: int) {
    put_u32(b, if size > 0 { at } else { 0 })
    put_u32(b, size)
}

// first: bytes of the headers in the file. The sum stays 0: only drivers need one
fn pe_put_head(mut l: Link, mut x: PeFile, first: int) {
    x.head.n = 0
    put_u32(x.head, 0x00005A4D)                 // MZ
    while x.head.n < PE_HEAD() - 4 { put(x.head, 0) }
    put_u32(x.head, PE_HEAD())
    put_u32(x.head, 0x00004550)                 // PE
    elf_put_u16(x.head, 0x8664)
    elf_put_u16(x.head, x.nsecs)
    put_u32(x.head, 0)                          // time
    put_u64(x.head, 0)
    elf_put_u16(x.head, PE_OPTIONAL())
    elf_put_u16(x.head, 0x22)                   // a program that knows addresses above two gigabytes
    elf_put_u16(x.head, 0x20B)                  // 64 bits
    elf_put_u16(x.head, 0)
    put_u32(x.head, x.code)
    put_u32(x.head, x.consts)
    put_u32(x.head, link_align(l.segs.end.d[2], 512) - link_align(l.segs.fill.d[2], 512))
    put_u32(x.head, x.start)
    put_u32(x.head, l.head)
    put_u64(x.head, PE_BASE())
    put_u32(x.head, l.page)
    put_u32(x.head, PE_FILE_ALIGN())
    put_u32(x.head, 6)                          // versions: of the system, of the program, of the subsystem
    put_u32(x.head, 0)
    put_u32(x.head, 6)
    put_u32(x.head, 0)
    put_u32(x.head, link_align(x.moves_at + x.moves.n, l.page))
    put_u32(x.head, first)
    put_u32(x.head, 0)
    elf_put_u16(x.head, 3)                      // console
    elf_put_u16(x.head, 0x8160)                 // moved anywhere in 64 bits, data is not executed, knows of terminal servers
    put_u64(x.head, PE_STACK())
    put_u64(x.head, PE_STACK())
    put_u64(x.head, 1 << 20)                    // the heap of the system
    put_u64(x.head, 4096)
    put_u32(x.head, 0)
    put_u32(x.head, 16)
    for i in irange(0, 16) {
        if i == 1 && x.names.n > 0 {
            pe_put_table(x.head, link_part_place(l, x.tables), x.table.n)
        } else if i == 5 {
            pe_put_table(x.head, x.moves_at, x.moves.n)
        } else if i == 12 && x.names.n > 0 {
            pe_put_table(x.head, link_part_place(l, x.cells), 8 * x.ncells)
        } else {
            pe_put_table(x.head, 0, 0)
        }
    }
    put_slice(x.head, x.secs.d, 0, x.secs.n)
}

// ---- writing -----------------------------------------------------------------------------------------------------------------
// The first instructions: no caller, rsp a multiple of 16, rt_start(information block, entry)
fn pe_start(mut l: Link, mut x: PeFile, info: int, entry: int, start: int) {
    let at = link_part_place(l, l.parts.glue)
    set_u32(l.out, at, 0x8348ED31)              // xor ebp, ebp
    set_u32(l.out, at + 4, 0x8D48F0E4)          // and rsp, -16
    set_u32(l.out, at + 8, 0x0000003D)          // lea rdi, [rip + distance]
    link_ref_near(l, at + 9, info)
    set_u32(l.out, at + 13, 0x00358D48)         // lea rsi, [rip + distance]
    link_ref_near(l, at + 16, entry)
    l.out.d[at + 20] = 0xE8                     // call
    link_ref_near(l, at + 21, start)
    l.out.d[at + 25] = 0x0F                     // ud2: it does not come back
    l.out.d[at + 26] = 0x0B
    x.start = at
}

// Moves the sections together, appends the list of addresses and puts the headers in front
fn pe_finish(mut l: Link, mut x: PeFile) {
    x.moves_at = link_align(l.segs.end.d[2], l.page)
    let first = link_align(PE_HEAD() + 24 + PE_OPTIONAL() + 4 * PE_SECTION(), PE_FILE_ALIGN())
    mut at = first
    for seg in irange(0, 3) {
        let from = if seg == SEG_CODE() { l.head } else { l.segs.at.d[seg] }
        let bytes = max2(l.segs.fill.d[seg] - from, 0)
        let size = l.segs.end.d[seg] - from
        if size > 0 {
            let room = link_align(bytes, PE_FILE_ALIGN())
            bytes_room(l.out, at + room - l.out.n + 8)
            buf_copy(l.out.d, at, l.out.d, from, bytes)
            link_zero(l.out, at + bytes, at + room)
            pe_put_section(x, if seg == SEG_CODE() { ".text" } else if seg == SEG_CONST() { ".rdata" } else { ".data" }, from, size, room, at,
                if seg == SEG_CODE() { 0x60000020 } else if seg == SEG_CONST() { 0x40000040 } else { 0xC0000040 })
            if seg == SEG_CODE() { x.code = room } else { x.consts += room }
            at += room
        }
    }
    let room = link_align(x.moves.n, PE_FILE_ALIGN())
    pe_put_section(x, ".reloc", x.moves_at, x.moves.n, room, at, 0x42000040)
    x.consts += room
    l.out.n = at
    put_slice(l.out, x.moves.d, 0, x.moves.n)
    link_pad(l.out, PE_FILE_ALIGN())
    pe_put_head(l, x, first)
    buf_copy(l.out.d, 0, x.head.d, 0, x.head.n)
    link_zero(l.out, x.head.n, first)
}

// Links a program for Windows and leaves the whole file in l.out: see link_make
fn pe_make(mut l: Link, m: Ir, o: Obj, entry: int) -> bool {
    if !l.opts.windows { return !link_fail(l, "pe_make: link_windows was not called") }
    if l.opts.dylib { return !link_fail(l, "libraries for Windows cannot be made") }
    if o.text.n == 0 || entry < 0 { return !link_fail(l, "the program has no entry") }
    mut x = pe_new()
    link_begin(l, false)
    link_program(l, m, o, entry)
    let start = link_row_named(l, name_of_str(l.names, "rt_start"), 0 - 1)
    link_row_flag(l, start, SYM_USED())
    link_files(l)
    if l.bad != 0 { return false }
    link_reach(l)
    pe_known(l, x)
    pe_imports(l, x)
    if l.bad != 0 { return false }
    pe_import_pieces(l, x)
    link_cells(l)
    l.parts.glue = link_piece_own(l, link_sec_named(l, SEG_CODE(), "__text", SEC_CODE(), 0), PE_START_BYTES(), 16)
    link_info_new(l, m, o, link_sec_named(l, SEG_CONST(), "__rush_info", SEC_PLAIN(), 6))
    l.head = l.page
    link_layout(l)
    if l.segs.end.d[2] > PE_MOST() { link_fail(l, "the image is larger than Windows can load") }
    if l.bad != 0 { return false }
    link_fill(l, m, o)
    link_refs(l)
    pe_fill_imports(l, x)
    pe_start(l, x, link_part_place(l, l.parts.info), link_part_place(l, l.parts.text) + o.syms.off.d[entry], link_row_place(l, start))
    pe_moves(l, x)
    if link_align(l.segs.end.d[2], l.page) + x.moves.n > PE_MOST() { link_fail(l, "the image is larger than Windows can load") }
    if l.bad == 0 { pe_finish(l, x) }
    return l.bad == 0
}

// The same, written to the disk
fn pe_write(mut l: Link, m: Ir, o: Obj, entry: int, path: str) -> bool {
    if !pe_make(l, m, o, entry) { return false }
    let fd = io_open(path, 1)
    mut good = fd >= 0
    if good {
        good = write_out(fd, l.out) == 0
        io_close(fd)
    }
    if !good { if link_fail(l, "cannot write ") { put_str(l.msg, path) } }
    return good
}
