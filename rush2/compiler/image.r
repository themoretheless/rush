// An image: a program with every part in its place.
//
// The bytes of an image stand in l.out; offsets there equal distances in memory. What is
// linked, the layout, the references and the tables for messages are the same for all ways
// an image is used: macho.r, elf.r and pe.r write it to a file for macOS, Linux and Windows, the
// last part of this file puts it into memory and runs it. Object files are read by the first two
// into the same tables.
// What the runtime expects of an image: docs/runtime.md. Overview: docs/image.md.

// ---- segments, sections, pieces --------------------------------------------------------
fn SEG_CODE() -> int { return 0 }       // code and constants without addresses
fn SEG_CONST() -> int { return 1 }      // constants with addresses: read only as soon as these are written
fn SEG_DATA() -> int { return 2 }
fn SEG_NONE() -> int { return 3 }       // sections of object files that are left out

// Types of sections are the numbers of the Mach-O format, the upper bits are its attributes
fn SEC_PLAIN() -> int { return 0 }
fn SEC_ZERO() -> int { return 1 }         // zero at start, no bytes in the file
fn SEC_TEXTS() -> int { return 2 }        // strings that end with a zero byte
fn SEC_POINTERS() -> int { return 5 }     // addresses of such strings
fn SEC_CELLS() -> int { return 6 }        // addresses of symbols
fn SEC_STUBS() -> int { return 8 }        // jumps to symbols of libraries
fn SEC_INITS() -> int { return 9 }        // addresses of routines called at the start
fn SEC_FINIS() -> int { return 10 }       // and of those called at the end
fn SEC_VALUES() -> int { return 17 }      // first values of thread variables
fn SEC_VALUES_ZERO() -> int { return 18 }
fn SEC_VARS() -> int { return 19 }        // descriptors of thread variables
fn SEC_INIT_OFFSETS() -> int { return 22 }
fn SEC_CODE() -> int { return 0x80000400 }

// By segment: start, end of the contents, end including the zero part. order: sections by place, empty ones left out
struct LinkSegs { at: Ints, fill: Ints, end: Ints, order: Ints }

struct LinkSecs {
    seg: Ints, name: Ints, kind: Ints,
    rank: Ints,                         // order inside the segment
    align: Ints, at: Ints, size: Ints,
    first: Ints, last: Ints,            // chain of its pieces
    index: Ints                         // number in the file, from 1
}

// The smallest part that is kept or dropped and placed as a whole: a section of the program,
// a function or a datum of an object file. Its address is `phase` modulo `align`
struct LinkPieces {
    sec: Ints, size: Ints, align: Ints, phase: Ints,
    src: Ints,                          // its bytes in l.files, -1 = zero or made by the linker
    ref: Ints, nref: Ints,              // its references
    next: Ints, live: Ints, at: Ints
}

// ---- symbols -----------------------------------------------------------------------------
// name: number in l.names, or -1 - place of the text in l.files for names nobody looks up
struct LinkRows {
    name: Ints,
    piece: Ints,                        // the piece that defines it or one of ROW_*
    off: Ints,                          // offset in the piece, or the value itself
    flags: Ints, file: Ints,            // file: who defines it or asked for it first, -1 = the program
    lib: Ints,                          // number of the library that exports it, 0 = none
    cell: Ints, stub: Ints              // number + 1 of the cell with its address and of the jump to it
}
fn ROW_NOWHERE() -> int { return 0 - 1 }
fn ROW_NUMBER() -> int { return 0 - 2 }  // off is the value: an address in this process or a constant
fn ROW_FIRST() -> int { return 0 - 3 }   // start of section off
fn ROW_LAST() -> int { return 0 - 4 }    // end of section off
fn ROW_BASE() -> int { return 0 - 5 }    // first byte of the image
fn ROW_COMMON() -> int { return 0 - 6 }  // off bytes, zero at start, not placed yet

fn SYM_GLOBAL() -> int { return 1 }      // other files see it
fn SYM_WEAK() -> int { return 2 }        // gives way to another definition
fn SYM_EXPORT() -> int { return 4 }
fn SYM_OPTIONAL() -> int { return 8 }    // may be missing: its address is 0 then
fn SYM_SYSTEM() -> int { return 16 }     // asked for by the runtime: the system goes first
fn SYM_KEEP() -> int { return 32 }       // never dropped
fn SYM_HIDDEN() -> int { return 64 }     // other files that are linked see it, users of the image do not
fn SYM_USED() -> int { return 256 }
fn SYM_CALLED() -> int { return 512 }    // a branch leads to it
fn SYM_LOADED() -> int { return 1024 }   // its address is loaded from a cell
fn SYM_CELL() -> int { return 2048 }     // the cell itself is asked for

// References of object files. to: a row, or -1 - a piece. Kinds go on from those of obj.r
struct LinkRefs { at: Ints, kind: Ints, to: Ints, add: Ints, minus: Ints }
fn R_DIFF() -> int { return 7 }         // eight bytes: distance from the symbol `minus`
fn R_DIFF32() -> int { return 8 }
fn R_CELL() -> int { return 9 }         // eight bytes: address of the cell of a symbol
fn R_CELLREL() -> int { return 10 }     // four bytes: distance from here to that cell
fn R_VAROFF() -> int { return 11 }      // eight bytes: offset among the first values of thread variables
// Object files for Linux: distances from the place itself
fn R_HERE() -> int { return 12 }        // eight bytes
fn R_HERE32() -> int { return 13 }
fn R_NEAR21() -> int { return 14 }      // adr
fn R_NEAR19() -> int { return 15 }      // b.cond, cbz and loads of literals
fn R_NEAR14() -> int { return 16 }      // tbz
// and thread variables, whose distance from the thread register is known when the program is linked
fn R_VARPAGE() -> int { return 17 }     // adrp, page of the cell with the distance
fn R_VARLOW() -> int { return 18 }      // ldr x, low 12 bits of the address of that cell
fn R_VARHIGH() -> int { return 19 }     // add, bits 12 to 23 of the distance
fn R_VARREST() -> int { return 20 }     // add, load or store: low 12 bits of the distance
fn R_VARCALL() -> int { return 21 }     // up to 24: the four instructions that ask the system for the distance
// Object files for x86-64, beside the kinds of obj.r
fn R_CELLPC32() -> int { return 34 }    // distance to the cell of a symbol, in an instruction that needs the cell itself
fn R_ABS32() -> int { return 35 }       // four bytes: a number that is no address, read with its sign
fn R_ABSU32() -> int { return 36 }      // the same, read without a sign

// Addresses that are known when the program starts. to: a place, or -1 - a row of a library;
// add: the highest 8 bits of the address of a place, what is added to the address of a row.
// FIX_VAR() there: `to` is an offset among the first values of thread variables, whose distance from the
// thread register is wanted
fn FIX_VAR() -> int { return 256 }
struct LinkFixes { at: Ints, to: Ints, add: Ints }

// ---- inputs ------------------------------------------------------------------------------
// lazy: a member of an archive, read when somebody asks for a symbol of it
struct LinkFiles { bytes: Bytes, start: Ints, size: Ints, label: Ints, runtime: Ints, lazy: Ints }
struct LinkLibs {
    name: Ints,                         // what the file of the program says
    path: Ints, handle: Ints,           // for dlopen
    trie: Ints, trie_size: Ints,        // its exports in l.files, -1 = ask the system
    version: Ints, compat: Ints
}

// Pieces of the program and those the linker makes; -1 = there is none
struct LinkParts { text: int, ro: int, data: int, zero: int, glue: int, stubs: int, cells: int, info: int, unwind: int, inits: int, task: int }

struct LinkOpts {
    dylib: bool,                        // a library instead of a program
    linux: bool,                        // for Linux: files of the format ELF
    x64: bool,                          // machine code for x86-64, otherwise for ARM64
    windows: bool,                      // for Windows, together with `linux`: what is read is ELF, what is written is not
    names: bool,                        // the names of functions are written
    share: bool,                        // symbols of object files are exported by a program too, not only by a library
    os: int, sdk: int,                  // versions: major << 16 + minor << 8
    install: Bytes,                     // name of the library for others
    rpaths: Ints                        // places to look for libraries
}

// Functions of the system the loader needs, looked up once
struct LinkSys {
    mmap: int, munmap: int, mprotect: int, writable: int, flush: int,
    dlopen: int, dlsym: int, symbol: int,
    linux: bool,                        // the system this process runs on
    v: i64_buf,                         // arguments of the host layer
    own: i64_buf                        // the memory of l.out while it shows an image
}

// What the information block will hold. string: by name, offset of its string; site: by site, its
// number in the block + 1; file: by name, number of the file + 1
struct LinkInfo {
    string: Ints, site: Ints, file: Ints,
    nsites: int, nfiles: int,
    context: Ints, ncontexts: int,      // context to its number, 0 = no row leads to it; how many have one
    words: int, texts: int              // size of the tables in words of 8 bytes, bytes of the strings
}

// What the names of the module mean, by their numbers
struct LinkMod {
    row: Ints,                          // row + 1 of a name the module does not define
    place: Ints, branch: Ints, cell: Ints       // where it is, where calls go, where its address stands
}

// By C name
struct LinkFind {
    row: Ints,                          // its row + 1
    address: Ints,                      // its address in this process: 0 = not asked yet, -1 = none
    member: Ints,                       // the member of an archive that defines it + 1
    // For Linux, elf.r
    group: Ints,                        // the file that brought the group with this name + 1
    lib: Ints, version: Ints,           // number of the library that exports it + 1, the name of its version
    system: Ints                        // the same of the C library, see elf_known
}

// How to leave a function when an exception passes through it: what C++ and Objective-C say about
// the functions of their object files. Compiled programs have no exceptions
struct LinkUnwind {
    piece: Ints, off: Ints, size: Ints, // the function
    code: Ints,                         // which registers it saved and where
    who: Ints,                          // row of the routine that knows its tables, -1 = none
    table: Ints, table_off: Ints,       // piece with its tables, -1 = none
    at: Ints, done: Ints
}

struct Link {
    out: Bytes,
    names: Names,
    segs: LinkSegs, secs: LinkSecs, pieces: LinkPieces, rows: LinkRows, refs: LinkRefs, fixes: LinkFixes,
    files: LinkFiles, libs: LinkLibs, parts: LinkParts, opts: LinkOpts, sys: LinkSys, info: LinkInfo,
    find: LinkFind, unwind: LinkUnwind,
    mod: LinkMod,
    outer: Ints,                        // names the module does not define
    words: i64_buf,                     // shows a part of l.out as numbers of 64 bits
    cells: Ints, stubs: Ints,           // rows
    work: Ints, keys: Ints, spare: Ints,
    text: Bytes,
    memory: bool, base: int,            // the image runs in this process, at this address
    head: int,                          // bytes in front of the first section
    page: int,
    bad: int, msg: Bytes                // first problem
}

fn LINK_NO_PLACE() -> int { return 1 << 62 }

fn link_new(mut h: Host) -> Link {
    mut l = Link {
        out: bytes_new(65536), names: names_new(),
        segs: LinkSegs { at: ints_new(8), fill: ints_new(8), end: ints_new(8), order: ints_new(32) },
        secs: LinkSecs { seg: ints_new(32), name: ints_new(32), kind: ints_new(32), rank: ints_new(32), align: ints_new(32),
            at: ints_new(32), size: ints_new(32), first: ints_new(32), last: ints_new(32), index: ints_new(32) },
        pieces: LinkPieces { sec: ints_new(64), size: ints_new(64), align: ints_new(64), phase: ints_new(64), src: ints_new(64),
            ref: ints_new(64), nref: ints_new(64), next: ints_new(64), live: ints_new(64), at: ints_new(64) },
        rows: LinkRows { name: ints_new(64), piece: ints_new(64), off: ints_new(64), flags: ints_new(64),
            file: ints_new(64), lib: ints_new(64), cell: ints_new(64), stub: ints_new(64) },
        refs: LinkRefs { at: ints_new(64), kind: ints_new(64), to: ints_new(64), add: ints_new(64), minus: ints_new(64) },
        fixes: LinkFixes { at: ints_new(64), to: ints_new(64), add: ints_new(64) },
        files: LinkFiles { bytes: bytes_new(4096), start: ints_new(8), size: ints_new(8), label: ints_new(8), runtime: ints_new(8), lazy: ints_new(8) },
        libs: LinkLibs { name: ints_new(8), path: ints_new(8), handle: ints_new(8), trie: ints_new(8),
            trie_size: ints_new(8), version: ints_new(8), compat: ints_new(8) },
        parts: LinkParts { text: 0, ro: 0, data: 0, zero: 0, glue: 0, stubs: 0, cells: 0, info: 0, unwind: 0, inits: 0, task: 0 },
        opts: LinkOpts { dylib: false, linux: false, x64: false, windows: false, names: true, share: false, os: 0, sdk: 0, install: bytes_new(64), rpaths: ints_new(8) },
        sys: link_sys_find(h),
        info: LinkInfo { string: ints_new(64), site: ints_new(64), file: ints_new(64), context: ints_new(64), ncontexts: 0, nsites: 0, nfiles: 0, words: 0, texts: 0 },
        find: LinkFind { row: ints_new(64), address: ints_new(64), member: ints_new(64), group: ints_new(64), lib: ints_new(64), version: ints_new(64), system: ints_new(64) },
        unwind: LinkUnwind { piece: ints_new(8), off: ints_new(8), size: ints_new(8), code: ints_new(8), who: ints_new(8),
            table: ints_new(8), table_off: ints_new(8), at: ints_new(8), done: ints_new(8) },
        mod: LinkMod { row: ints_new(64), place: ints_new(64), branch: ints_new(64), cell: ints_new(64) },
        outer: ints_new(64), words: i64_buf(2), cells: ints_new(64), stubs: ints_new(64),
        work: ints_new(64), keys: ints_new(64), spare: ints_new(64), text: bytes_new(256),
        memory: false, base: 0, head: 0, page: 0, bad: 0, msg: bytes_new(256)
    }
    // Library number 0 is the system: dlopen with RTLD_LAZY + RTLD_FIRST. On Linux dlopen(0) is the program
    // with all its libraries
    h.name.n = 0
    put_str(h.name, "/usr/lib/libSystem.B.dylib")
    let name = name_of(l.names, h.name.d, 0, h.name.n)
    put(h.name, 0)
    let system = if l.sys.dlopen == 0 { 0 } else if l.sys.linux { host_at(h, l.sys.dlopen, 0, 1, 0, 0, 0, 0) } else { host_at(h, l.sys.dlopen, host_addr(h.name.d), 0x101, 0, 0, 0, 0) }
    link_lib_new(l, name, name, system, 0 - 1, 0, (1359 << 16) + (40 << 8) + 3, 1 << 16)
    link_reset(l)
    return l
}

// path: what dlopen understands; trie: place of the list of exports in l.files, -1 = ask the system
fn link_lib_new(mut l: Link, name: int, path: int, handle: int, trie: int, trie_size: int, version: int, compat: int) -> int {
    ints_push(l.libs.path, path)
    ints_push(l.libs.handle, handle)
    ints_push(l.libs.trie, trie)
    ints_push(l.libs.trie_size, trie_size)
    ints_push(l.libs.version, version)
    ints_push(l.libs.compat, compat)
    return ints_push(l.libs.name, name)
}

// Forgets files, libraries and options; addresses that were looked up stay known
fn link_reset(mut l: Link) {
    l.files.bytes.n = 0
    l.files.start.n = 0
    l.files.size.n = 0
    l.files.label.n = 0
    l.files.runtime.n = 0
    l.files.lazy.n = 0
    l.libs.name.n = 1
    l.libs.path.n = 1
    l.libs.handle.n = 1
    l.libs.trie.n = 1
    l.libs.trie_size.n = 1
    l.libs.version.n = 1
    l.libs.compat.n = 1
    l.find.lib.n = 0
    l.find.version.n = 0
    l.opts.dylib = false
    l.opts.linux = l.sys.linux
    l.opts.x64 = false
    l.opts.windows = false
    l.opts.names = true
    l.opts.share = false
    l.opts.os = (14 << 16) + (4 << 8)       // os_sync_wait_on_address appeared there
    l.opts.sdk = 15 << 16
    l.opts.install.n = 0
    l.opts.rpaths.n = 0
    l.bad = 0
    l.msg.n = 0
}

// Only the first problem is kept; true = this is it, details may follow in l.msg
fn link_fail(mut l: Link, what: str) -> bool {
    if l.bad != 0 { return false }
    l.bad = 1
    l.msg.n = 0
    put_str(l.msg, what)
    return true
}

fn link_begin(mut l: Link, memory: bool) {
    l.memory = memory
    // Linux may have pages of 64 KiB
    l.page = if l.opts.windows { 4096 } else if l.opts.linux { 65536 } else { 16384 }
    l.base = 0
    l.head = 0
    l.secs.seg.n = 0
    l.secs.name.n = 0
    l.secs.kind.n = 0
    l.secs.rank.n = 0
    l.secs.align.n = 0
    l.secs.at.n = 0
    l.secs.size.n = 0
    l.secs.first.n = 0
    l.secs.last.n = 0
    l.secs.index.n = 0
    l.pieces.sec.n = 0
    l.pieces.size.n = 0
    l.pieces.align.n = 0
    l.pieces.phase.n = 0
    l.pieces.src.n = 0
    l.pieces.ref.n = 0
    l.pieces.nref.n = 0
    l.pieces.next.n = 0
    l.pieces.live.n = 0
    l.pieces.at.n = 0
    l.rows.name.n = 0
    l.rows.piece.n = 0
    l.rows.off.n = 0
    l.rows.flags.n = 0
    l.rows.file.n = 0
    l.rows.lib.n = 0
    l.rows.cell.n = 0
    l.rows.stub.n = 0
    l.refs.at.n = 0
    l.refs.kind.n = 0
    l.refs.to.n = 0
    l.refs.add.n = 0
    l.refs.minus.n = 0
    l.fixes.at.n = 0
    l.fixes.to.n = 0
    l.fixes.add.n = 0
    l.unwind.piece.n = 0
    l.unwind.off.n = 0
    l.unwind.size.n = 0
    l.unwind.code.n = 0
    l.unwind.who.n = 0
    l.unwind.table.n = 0
    l.unwind.table_off.n = 0
    l.unwind.done.n = 0
    l.cells.n = 0
    l.stubs.n = 0
    l.work.n = 0
    l.parts.glue = 0 - 1
    l.parts.info = 0 - 1
    l.parts.unwind = 0 - 1
    l.parts.inits = 0 - 1
    l.parts.task = 0 - 1
    ints_fill(l.find.row, l.names.start.n, 0)
    ints_fill(l.find.member, l.names.start.n, 0)
    l.find.group.n = 0
}

// ---- tables -------------------------------------------------------------------------------
fn link_align(x: int, a: int) -> int { return (x + a - 1) & (0 - a) }

// The largest alignment an address can have. Windows puts images at multiples of 64 KiB
fn link_most_align(l: Link) -> int { return if l.opts.windows { 65536 } else { l.page } }

fn link_sec_is_zero(kind: int) -> bool {
    let t = kind & 255
    return t == 1 || t == 12 || t == 18
}

fn link_sec_new(mut l: Link, seg: int, name: int, kind: int, rank: int) -> int {
    ints_push(l.secs.name, name)
    ints_push(l.secs.kind, kind)
    ints_push(l.secs.rank, rank)
    ints_push(l.secs.align, 1)
    ints_push(l.secs.at, 0)
    ints_push(l.secs.size, 0)
    ints_push(l.secs.first, 0 - 1)
    ints_push(l.secs.last, 0 - 1)
    ints_push(l.secs.index, 0)
    return ints_push(l.secs.seg, seg)
}

// The section with this name and type, a new one if there is none
fn link_sec_of(mut l: Link, seg: int, name: int, kind: int, rank: int) -> int {
    mut s = 0
    while s < l.secs.seg.n {
        if l.secs.name.d[s] == name && l.secs.seg.d[s] == seg && (l.secs.kind.d[s] & 255) == (kind & 255) {
            l.secs.kind.d[s] = bor(l.secs.kind.d[s], kind)
            return s
        }
        s += 1
    }
    return link_sec_new(l, seg, name, kind, rank)
}

fn link_sec_named(mut l: Link, seg: int, name: str, kind: int, rank: int) -> int {
    let id = name_of_str(l.names, name)
    return link_sec_of(l, seg, id, kind, rank)
}

fn link_piece_new(mut l: Link, sec: int, src: int, size: int, align: int, phase: int) -> int {
    ints_push(l.pieces.size, size)
    ints_push(l.pieces.align, align)
    ints_push(l.pieces.phase, phase)
    ints_push(l.pieces.src, src)
    ints_push(l.pieces.ref, 0)
    ints_push(l.pieces.nref, 0)
    ints_push(l.pieces.next, 0 - 1)
    ints_push(l.pieces.live, 0)
    ints_push(l.pieces.at, 0)
    let p = ints_push(l.pieces.sec, sec)
    if align > l.secs.align.d[sec] { l.secs.align.d[sec] = align }
    let last = l.secs.last.d[sec]
    if last < 0 { l.secs.first.d[sec] = p } else { l.pieces.next.d[last] = p }
    l.secs.last.d[sec] = p
    return p
}

// A piece that is always there
fn link_piece_own(mut l: Link, sec: int, size: int, align: int) -> int {
    let p = link_piece_new(l, sec, 0 - 1, size, align, 0)
    l.pieces.live.d[p] = 1
    return p
}

fn link_row_new(mut l: Link, name: int, piece: int, off: int, flags: int, file: int) -> int {
    ints_push(l.rows.name, name)
    ints_push(l.rows.piece, piece)
    ints_push(l.rows.off, off)
    ints_push(l.rows.flags, flags)
    ints_push(l.rows.file, file)
    ints_push(l.rows.lib, 0)
    ints_push(l.rows.cell, 0)
    return ints_push(l.rows.stub, 0)
}

// The row of a C name, a new one without a definition when nobody asked for the name before
fn link_row_named(mut l: Link, name: int, file: int) -> int {
    while l.find.row.n <= name { ints_push(l.find.row, 0) }
    let have = l.find.row.d[name]
    if have > 0 { return have - 1 }
    let r = link_row_new(l, name, ROW_NOWHERE(), 0, SYM_GLOBAL(), file)
    l.find.row.d[name] = r + 1
    return r
}

// The C name of a name of the module: the same, on macOS with an underscore in front
fn link_c_name(mut l: Link, m: Ir, name: int) -> int {
    l.text.n = 0
    if !l.opts.linux { put(l.text, 95) }
    put_name(l.text, m.names, name)
    return name_of(l.names, l.text.d, 0, l.text.n)
}

fn link_row_flag(mut l: Link, r: int, flag: int) { l.rows.flags.d[r] = bor(l.rows.flags.d[r], flag) }

fn link_put_row(mut b: Bytes, l: Link, r: int) {
    let name = l.rows.name.d[r]
    if name >= 0 {
        put_name(b, l.names, name)
        return
    }
    mut p = 0 - 1 - name
    while l.files.bytes.d[p] != 0 {
        put(b, l.files.bytes.d[p])
        p += 1
    }
}

fn link_put_file(mut b: Bytes, l: Link, file: int) {
    if file < 0 { put_str(b, "the program") } else { put_name(b, l.names, l.files.label.d[file]) }
}

// ---- the program ---------------------------------------------------------------------------
fn obj_sym_known(o: Obj, name: int) -> bool {
    if name >= o.syms.sect.n { return false }
    return o.syms.sect.d[name] != 0
}

// Largest alignment of the data that goes to one section
fn link_data_align(m: Ir, mode: int) -> int {
    mut a = 16
    mut i = 0
    while i < m.dat.name.n {
        if m.dat.mode.d[i] == mode { a = max2(a, m.dat.align.d[i]) }
        i += 1
    }
    return a
}

// Sections, exported functions and outer names of the program
fn link_program(mut l: Link, m: Ir, o: Obj, entry: int) {
    let code = link_sec_named(l, SEG_CODE(), "__text", SEC_CODE(), 0)
    l.parts.text = if o.text.n > 0 { link_piece_own(l, code, o.text.n, 64) } else { 0 - 1 }
    // Constants with addresses in them cannot share a segment with code
    let fixed = link_outer_names(l, m, o)
    let seg = if fixed || l.opts.windows { SEG_CONST() } else { SEG_CODE() }
    l.parts.ro = link_piece_own(l, link_sec_named(l, seg, "__const", SEC_PLAIN(), 3), o.ro.n, link_data_align(m, 0))
    l.parts.data = link_piece_own(l, link_sec_named(l, SEG_DATA(), "__data", SEC_PLAIN(), 1), o.data.n, link_data_align(m, 1))
    // Last of all: whatever its size is, everything else stays within reach
    l.parts.zero = link_piece_own(l, link_sec_named(l, SEG_DATA(), "__bss", SEC_ZERO(), 7), o.zero, link_data_align(m, 2))
    let most = link_most_align(l)
    if link_data_align(m, 0) > most || link_data_align(m, 1) > most || link_data_align(m, 2) > most { link_fail(l, "data cannot be aligned to more than a page") }
    l.keys.n = 0
    ints_room(l.keys, m.fun.n)
    mut exported = 0
    mut i = 0
    while i < m.fun.n {
        l.keys.d[exported] = m.fun.name[i]
        if (m.fun.attr[i] & A_EXPORT()) != 0 { exported += 1 }
        i += 1
    }
    i = 0
    while i < exported {
        let name = l.keys.d[i]
        if obj_sym_known(o, name) {
            let r = link_row_named(l, link_c_name(l, m, name), 0 - 1)
            l.rows.piece.d[r] = l.parts.text
            l.rows.off.d[r] = o.syms.off.d[name]
            link_row_flag(l, r, SYM_EXPORT() + SYM_KEEP())
        }
        i += 1
    }
    if entry >= 0 {
        if !obj_sym_known(o, entry) {
            if link_fail(l, "the entry of the program is not defined: ") { put_name(l.msg, m.names, entry) }
        }
    }
}

// Names the module does not define become rows; the kind of the reference tells what is needed.
// The first loop only looks: a loop without calls runs several times faster. true = there are
// addresses among the constants
fn link_outer_names(mut l: Link, m: Ir, o: Obj) -> bool {
    ints_fill(l.mod.row, m.names.start.n, 0)
    l.outer.n = 0
    let known = o.syms.sect.n
    let n = o.rels.at.n
    l.keys.n = 0
    ints_room(l.keys, n)
    mut outer = 0
    mut fixed = false
    mut i = 0
    while i < n {
        let name = o.rels.name.d[i]
        l.keys.d[outer] = i
        if name >= known || o.syms.sect.d[name] == 0 { outer += 1 }
        if o.rels.kind.d[i] == R_ABS() && o.rels.sect.d[i] == S_RO() { fixed = true }
        i += 1
    }
    i = 0
    while i < outer {
        let k = l.keys.d[i]
        let name = o.rels.name.d[k]
        if l.mod.row.d[name] == 0 {
            ints_set(l.mod.row, name, link_row_named(l, link_c_name(l, m, name), 0 - 1) + 1)
            ints_push(l.outer, name)
        }
        link_row_flag(l, l.mod.row.d[name] - 1, link_ref_need(o.rels.kind.d[k]))
        i += 1
    }
    return fixed
}

fn link_ref_need(kind: int) -> int {
    if kind == R_CALL() { return SYM_USED() + SYM_CALLED() }
    if kind == R_GOTPAGE() || kind == R_GOTLOW() || kind == R_GOTPC32() { return SYM_USED() + SYM_LOADED() }
    if kind == R_CELL() || kind == R_CELLREL() || kind == R_VARPAGE() || kind == R_VARLOW() || kind == R_CELLPC32() { return SYM_USED() + SYM_CELL() }
    return SYM_USED()
}

// ---- what is reached -------------------------------------------------------------------------
fn link_reach_piece(mut l: Link, p: int) {
    if l.pieces.live.d[p] != 0 { return }
    l.pieces.live.d[p] = 1
    ints_push(l.work, p)
}

fn link_reach_section(mut l: Link, s: int) {
    mut p = l.secs.first.d[s]
    while p >= 0 {
        link_reach_piece(l, p)
        p = l.pieces.next.d[p]
    }
}

fn link_reach_row(mut l: Link, r: int) {
    let p = l.rows.piece.d[r]
    if p >= 0 {
        link_reach_piece(l, p)
    } else if p == ROW_FIRST() || p == ROW_LAST() {
        // Who asks for the borders of a table reads all of it. The borders of code are asked for
        // to tell whether an address lies inside, which keeps nothing
        let s = l.rows.off.d[r]
        if (l.secs.kind.d[s] & SEC_CODE()) == 0 { link_reach_section(l, s) }
    }
}

// Does the code of a piece run on into the piece behind it? Assembly may be written like that, but not
// for x86-64, where instructions cannot be read from their end
fn link_runs_on(l: Link, p: int) -> bool {
    if l.opts.x64 { return false }
    if l.pieces.src.d[p] < 0 || (l.secs.kind.d[l.pieces.sec.d[p]] & 0x80000000) == 0 { return false }
    mut at = l.pieces.src.d[p] + l.pieces.size.d[p]
    if p + 1 >= l.pieces.src.n { return false }
    if l.pieces.src.d[p + 1] != at || l.pieces.sec.d[p + 1] != l.pieces.sec.d[p] { return false }
    // Padding stands behind the last instruction
    while at - 4 >= l.pieces.src.d[p] {
        at -= 4
        if get_u32(l.files.bytes, at) != 0xD503201F { return !link_is_out(get_u32(l.files.bytes, at)) }
    }
    return true
}

// Marks what the program and everything that must stay lead to. The rest is dropped
fn link_reach(mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        if (l.rows.flags.d[r] & (SYM_USED() + SYM_KEEP())) != 0 { link_reach_row(l, r) }
        r += 1
    }
    link_reach_all(l)
    while link_reach_unwind(l) { link_reach_all(l) }
}

// Follows the references of everything that was marked
fn link_reach_all(mut l: Link) {
    while l.work.n > 0 {
        let q = ints_pop(l.work)
        if link_runs_on(l, q) { link_reach_piece(l, q + 1) }
        mut i = l.pieces.ref.d[q]
        let end = i + l.pieces.nref.d[q]
        while i < end {
            let to = l.refs.to.d[i]
            if to >= 0 {
                link_row_flag(l, to, link_ref_need(l.refs.kind.d[i]))
                link_reach_row(l, to)
            } else {
                link_reach_piece(l, 0 - 1 - to)
            }
            let minus = l.refs.minus.d[i]
            if minus >= 0 {
                link_row_flag(l, minus, SYM_USED())
                link_reach_row(l, minus)
            }
            i += 1
        }
    }
}

// A function that stays needs its tables for exceptions, which may lead to other functions.
// Nobody looks for these tables in memory. true = something was marked
fn link_reach_unwind(mut l: Link) -> bool {
    mut any = false
    mut i = 0
    while i < l.unwind.piece.n && !l.memory {
        if l.unwind.done.d[i] == 0 && l.pieces.live.d[l.unwind.piece.d[i]] != 0 {
            l.unwind.done.d[i] = 1
            let who = l.unwind.who.d[i]
            if who >= 0 {
                link_row_flag(l, who, SYM_USED() + SYM_CELL())
                link_reach_row(l, who)
            }
            if l.unwind.table.d[i] >= 0 { link_reach_piece(l, l.unwind.table.d[i]) }
            any = true
        }
        i += 1
    }
    return any
}

// Symbols that lie outside of the image get cells with their addresses and jumps through these
fn link_cells(mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        let f = l.rows.flags.d[r]
        let inside = l.rows.piece.d[r] != ROW_NOWHERE() && l.rows.piece.d[r] != ROW_NUMBER()
        if (f & SYM_USED()) != 0 {
            if (f & SYM_CELL()) != 0 || (!inside && (f & (SYM_CALLED() + SYM_LOADED())) != 0) { l.rows.cell.d[r] = ints_push(l.cells, r) + 1 }
            if !inside && (f & SYM_CALLED()) != 0 { l.rows.stub.d[r] = ints_push(l.stubs, r) + 1 }
        }
        r += 1
    }
    l.parts.cells = if l.cells.n > 0 { link_piece_own(l, link_sec_named(l, SEG_CONST(), "__got", SEC_CELLS(), 0), 8 * l.cells.n, 8) } else { 0 - 1 }
    let kind = SEC_CODE() + SEC_STUBS()
    l.parts.stubs = if l.stubs.n > 0 { link_piece_own(l, link_sec_named(l, SEG_CODE(), "__stubs", kind, 1), link_stub_bytes(l) * l.stubs.n, 4) } else { 0 - 1 }
}

// ---- layout ----------------------------------------------------------------------------------
// Gives every piece its place. Sections of a segment follow each other by rank, those without
// bytes last; segments start at pages. In a file for Linux they start on a new page, but as far into it as the
// one in front reached: elf.r moves them together, so that the file has no gaps
fn link_layout(mut l: Link) {
    l.segs.at.n = 0
    l.segs.fill.n = 0
    l.segs.end.n = 0
    l.segs.order.n = 0
    link_values_align(l)
    mut at = 0
    mut seg = 0
    while seg < 3 {
        ints_push(l.segs.at, at)
        if seg == SEG_CODE() { at = l.head }
        mut fill = at
        mut rank = 0
        while rank < 8 {
            mut s = 0
            while s < l.secs.seg.n {
                if l.secs.seg.d[s] == seg && l.secs.rank.d[s] == rank {
                    at = link_sec_layout(l, s, at)
                    if l.secs.size.d[s] > 0 {
                        ints_push(l.segs.order, s)
                        l.secs.index.d[s] = l.segs.order.n
                        if !link_sec_is_zero(l.secs.kind.d[s]) { fill = at }
                    }
                }
                s += 1
            }
            rank += 1
        }
        ints_push(l.segs.fill, fill)
        ints_push(l.segs.end, at)
        if !l.opts.linux || l.opts.windows || l.memory { at = link_align(at, l.page) } else if (at & (l.page - 1)) != 0 { at += l.page }
        seg += 1
    }
    // References reach four gigabytes; less is allowed so that nothing has to be counted twice
    if at < 0 || at > 0xF0000000 { link_fail(l, "the image is larger than 3.75 gigabytes") }
    if l.segs.fill.d[2] >= (1 << 30) { link_fail(l, "the contents of the image are larger than a gigabyte") }
}

// First values of thread variables are copied as one block, so the block needs the largest alignment
fn link_values_align(mut l: Link) {
    mut align = 1
    for turn in irange(0, 2) {
        mut s = 0
        while s < l.secs.seg.n {
            let kind = l.secs.kind.d[s] & 255
            if kind == SEC_VALUES() || kind == SEC_VALUES_ZERO() {
                align = max2(align, l.secs.align.d[s])
                l.secs.align.d[s] = align
            }
            s += 1
        }
    }
}

fn link_sec_layout(mut l: Link, s: int, from: int) -> int {
    let start = link_align(from, l.secs.align.d[s])
    mut at = start
    mut p = l.secs.first.d[s]
    while p >= 0 {
        if l.pieces.live.d[p] != 0 {
            at += (l.pieces.phase.d[p] - at) & (l.pieces.align.d[p] - 1)
            l.pieces.at.d[p] = at
            at += l.pieces.size.d[p]
        }
        p = l.pieces.next.d[p]
    }
    l.secs.at.d[s] = start
    l.secs.size.d[s] = at - start
    // An empty section leaves no gap
    if at == start { return from }
    return at
}

fn link_part_place(l: Link, p: int) -> int { return l.pieces.at.d[p] }

// Place of a symbol, LINK_NO_PLACE() when it is outside of the image and out of reach
fn link_row_place(l: Link, r: int) -> int {
    let p = l.rows.piece.d[r]
    let off = l.rows.off.d[r]
    if p >= 0 { return l.pieces.at.d[p] + off }
    if p == ROW_FIRST() { return l.secs.at.d[off] }
    if p == ROW_LAST() { return l.secs.at.d[off] + l.secs.size.d[off] }
    if p == ROW_BASE() { return 0 }
    if p == ROW_NUMBER() && l.memory {
        // adrp reaches four gigabytes; the image itself is smaller than what is left out here
        let d = off - l.base
        if off > 0 && d > 0 - 0xF0000000 && d < 0xF0000000 { return d }
    }
    return LINK_NO_PLACE()
}

// Place of the cell of a symbol
fn link_cell_place(l: Link, r: int) -> int { return link_part_place(l, l.parts.cells) + 8 * (l.rows.cell.d[r] - 1) }

// Where a branch to a symbol goes: straight if it lies within 128 megabytes of every place in the code
fn link_row_branch(l: Link, r: int) -> int {
    let to = link_row_place(l, r)
    if to != LINK_NO_PLACE() && l.rows.stub.d[r] == 0 { return to }
    if to != LINK_NO_PLACE() && to > l.segs.end.d[0] - 0x8000000 && to < 0x8000000 { return to }
    return link_part_place(l, l.parts.stubs) + link_stub_bytes(l) * (l.rows.stub.d[r] - 1)
}

// ---- addresses inside the image ----------------------------------------------------------------
// The eight bytes at `at` hold the address of the place `to`
fn link_fix_place(mut l: Link, at: int, to: int) {
    if l.memory {
        set_u64(l.out, at, l.base + to)
        return
    }
    // The dynamic linker has 36 bits for the place and takes the highest 8 bits of an address
    // as they are: C++ marks names of types there
    let place = to & 0xFFFFFFFFFFFFFF
    if place >= (1 << 36) {
        if link_fail(l, "an address leads out of the program, place ") { put_int(l.msg, at) }
        return
    }
    ints_push(l.fixes.at, at)
    ints_push(l.fixes.to, place)
    ints_push(l.fixes.add, (to >> 56) & 255)
}

// The eight bytes at `at` hold the address of a symbol
fn link_fix_row(mut l: Link, at: int, r: int, add: int) {
    let p = l.rows.piece.d[r]
    if p == ROW_NUMBER() {
        set_u64(l.out, at, l.rows.off.d[r] + add)
    } else if p == ROW_NOWHERE() {
        set_u64(l.out, at, 0)
        if l.rows.lib.d[r] > 0 {
            ints_push(l.fixes.at, at)
            ints_push(l.fixes.to, 0 - 1 - r)
            ints_push(l.fixes.add, add)
        }
    } else if p >= 0 && l.opts.linux && link_is_value(l, p) {
        elf_fix_var(l, at, link_row_place(l, r) + add)
    } else {
        link_fix_place(l, at, link_row_place(l, r) + add)
    }
}

// Is a piece the first value of a thread variable?
fn link_is_value(l: Link, p: int) -> bool {
    let kind = l.secs.kind.d[l.pieces.sec.d[p]] & 255
    return kind == SEC_VALUES() || kind == SEC_VALUES_ZERO()
}

// ---- contents ----------------------------------------------------------------------------------
// Bytes of all pieces with zeros between them, then the references of the program
fn link_fill(mut l: Link, m: Ir, o: Obj) {
    l.fixes.at.n = 0
    l.fixes.to.n = 0
    l.fixes.add.n = 0
    let end = l.segs.fill.d[2]
    l.out.n = 0
    bytes_room(l.out, end + 8)          // numbers of 64 bits may end behind the last byte
    mut cursor = 0
    mut i = 0
    while i < l.segs.order.n {
        let s = l.segs.order.d[i]
        // Memory is zero already, a file needs the bytes between the segments
        if l.memory { cursor = max2(cursor, l.segs.at.d[l.secs.seg.d[s]]) }
        if !link_sec_is_zero(l.secs.kind.d[s]) { cursor = link_sec_fill(l, o, s, cursor) }
        i += 1
    }
    // The end of a section may be empty pieces
    link_zero(l.out, cursor, end)
    l.out.n = end
    link_cells_fill(l)
    if l.parts.info >= 0 { link_info_fill(l, m, o) }
    link_names(l, m, o)
    link_refs_of_program(l, o)
}

fn link_sec_fill(mut l: Link, o: Obj, s: int, from: int) -> int {
    mut cursor = from
    mut p = l.secs.first.d[s]
    while p >= 0 {
        if l.pieces.live.d[p] != 0 && l.pieces.size.d[p] > 0 {
            let at = l.pieces.at.d[p]
            let size = l.pieces.size.d[p]
            link_zero(l.out, cursor, at)
            if l.pieces.src.d[p] >= 0 {
                buf_copy(l.out.d, at, l.files.bytes.d, l.pieces.src.d[p], size)
            } else if p == l.parts.ro {
                buf_copy(l.out.d, at, o.ro.d, 0, size)
            } else if p == l.parts.data {
                buf_copy(l.out.d, at, o.data.d, 0, size)
            } else if p != l.parts.text && p != l.parts.info && p != l.parts.cells && p != l.parts.unwind {
                link_zero(l.out, at, at + size)
            }
            cursor = at + size
        }
        p = l.pieces.next.d[p]
    }
    return cursor
}

fn link_zero(mut b: Bytes, from: int, to: int) {
    mut i = from
    while i < to {
        b.d[i] = 0
        i += 1
    }
}

// Zeros up to a multiple of a power of two
fn link_pad(mut b: Bytes, align: int) {
    let n = link_align(b.n, align) - b.n
    bytes_room(b, n)
    link_zero(b, b.n, b.n + n)
    b.n += n
}

fn link_cells_fill(mut l: Link) {
    mut i = 0
    while i < l.cells.n {
        link_fix_row(l, link_part_place(l, l.parts.cells) + 8 * i, l.cells.d[i], 0)
        i += 1
    }
    i = 0
    while i < l.stubs.n {
        link_put_stub(l, link_part_place(l, l.parts.stubs) + link_stub_bytes(l) * i, link_cell_place(l, l.stubs.d[i]))
        i += 1
    }
}

// Fills l.mod: where every name of the module is, where calls to it go, where its address stands.
// An address that is within reach needs no cell; the load becomes an addition then
fn link_names(mut l: Link, m: Ir, o: Obj) {
    let n = m.names.start.n
    ints_fill(l.mod.cell, n, LINK_NO_PLACE())
    ints_fill(l.spare, 5, 0)
    if l.parts.text >= 0 { l.spare.d[S_TEXT()] = link_part_place(l, l.parts.text) }
    l.spare.d[S_RO()] = link_part_place(l, l.parts.ro)
    l.spare.d[S_DATA()] = link_part_place(l, l.parts.data)
    l.spare.d[S_ZERO()] = link_part_place(l, l.parts.zero)
    // Names behind the last definition are outer ones
    let known = min2(n, o.syms.sect.n)
    ints_fill(l.mod.place, n, LINK_NO_PLACE())
    ints_fill(l.mod.branch, n, LINK_NO_PLACE())
    mut i = 0
    while i < known {
        let s = o.syms.sect.d[i]
        if s != 0 {
            let at = l.spare.d[s] + o.syms.off.d[i]
            l.mod.place.d[i] = at
            l.mod.branch.d[i] = at
        }
        i += 1
    }
    i = 0
    while i < l.outer.n {
        let name = l.outer.d[i]
        let r = l.mod.row.d[name] - 1
        let to = link_row_place(l, r)
        l.mod.place.d[name] = to
        if l.rows.stub.d[r] > 0 || to != LINK_NO_PLACE() { l.mod.branch.d[name] = link_row_branch(l, r) }
        if to == LINK_NO_PLACE() && l.rows.cell.d[r] > 0 { l.mod.cell.d[name] = link_cell_place(l, r) }
        i += 1
    }
}

// ---- ARM64: instructions with addresses in them ---------------------------------------------------
fn LINK_STUB_BYTES() -> int { return 12 }

// b, br, ret, brk, udf: nothing behind them is reached
fn link_is_out(w: int) -> bool {
    return (w & 0xFC000000) == 0x14000000 || (w & 0xFFFFFC1F) == 0xD61F0000 || (w & 0xFFFFFC1F) == 0xD65F0000 || (w & 0xFFE0001F) == 0xD4200000 || (w & 0xFFFF0000) == 0
}

// Distance to the place an instruction of l.files names, 0 = it names none: branches, adr and
// loads of literals
fn link_code_distance(l: Link, at: int) -> int {
    let op = l.files.bytes.d[at + 3]
    mut from = 0
    mut bits = 0
    if (op & 0x7C) == 0x14 {
        bits = 26
    } else if op == 0x54 || (op & 0x7E) == 0x34 || (op & 0x3B) == 0x18 {
        from = 5
        bits = 19
    } else if (op & 0x7E) == 0x36 {
        from = 5
        bits = 14
    } else if (op & 0x9F) == 0x10 {
        from = 5
        bits = 19
    } else {
        return 0
    }
    let w = get_u32(l.files.bytes, at)
    let v = (w >> from) & ((1 << bits) - 1)
    return (v - ((v >> (bits - 1)) << bits)) * 4
}

// adrp, ldr, br through x17. x16 is left alone: a failed check in a function without a frame
// record keeps the return address of its caller there on the way to rt_trapped
fn link_put_stub(mut l: Link, at: int, cell: int) {
    if l.opts.x64 {
        link_put_jump(l, at, cell)
        return
    }
    set_u32(l.out, at, 0x90000011)
    set_u32(l.out, at + 4, 0xF9400231)
    set_u32(l.out, at + 8, 0xD61F0220)
    link_ref_page(l, at, cell)
    link_ref_low(l, at + 4, cell)
}

fn link_ref_far(mut l: Link, at: int) {
    if link_fail(l, "a reference does not reach its target, place ") { put_int(l.msg, at) }
}

fn link_ref_odd(mut l: Link, at: int) {
    if link_fail(l, "a load or store needs an aligned address, place ") { put_int(l.msg, at) }
}

// bl, b: 26 bits, counted in instructions; call, jmp of x86-64
fn link_ref_branch(mut l: Link, at: int, to: int) {
    if l.opts.x64 {
        link_ref_near(l, at, to)
        return
    }
    let d = to - at
    if d < 0 - 0x8000000 || d >= 0x8000000 || (d & 3) != 0 {
        link_ref_far(l, at)
        return
    }
    set_u32(l.out, at, (get_u32(l.out, at) & 0xFC000000) + ((d >> 2) & 0x3FFFFFF))
}

// adrp: 21 bits, counted in pages of 4096 bytes
fn link_ref_page(mut l: Link, at: int, to: int) {
    let d = (to >> 12) - (at >> 12)
    if d < 0 - 0x100000 || d >= 0x100000 {
        link_ref_far(l, at)
        return
    }
    set_u32(l.out, at, (get_u32(l.out, at) & 0x9F00001F) + ((d & 3) << 29) + (((d >> 2) & 0x7FFFF) << 5))
}

// The low 12 bits of an address: an addition, or a load or store that counts in its own size
fn link_ref_low(mut l: Link, at: int, to: int) {
    let old = get_u32(l.out, at)
    let low = to & 4095
    mut shift = 0
    if (old & 0x3B000000) == 0x39000000 {
        shift = if (old & 0xC4800000) == 0x04800000 { 4 } else { old >> 30 }
    } else if (old & 0x7F800000) != 0x11000000 {
        if link_fail(l, "an address is asked for in an instruction that cannot hold it, place ") { put_int(l.msg, at) }
        return
    }
    if (low & ((1 << shift) - 1)) != 0 {
        link_ref_odd(l, at)
        return
    }
    set_u32(l.out, at, (old & 0xFFC003FF) + ((low >> shift) << 10))
}

// ldr x, [x, low bits of a cell] becomes an addition when the address itself is within reach
fn link_ref_low_direct(mut l: Link, at: int, to: int) {
    let old = get_u32(l.out, at)
    if (old & 0xFFC00000) != 0xF9400000 {
        if link_fail(l, "the address of a symbol is loaded by an unusual instruction, place ") { put_int(l.msg, at) }
        return
    }
    set_u32(l.out, at, 0x91000000 + ((to & 4095) << 10) + (old & 1023))
}

// References of the program. There are tens of thousands of them in a large one, so the usual kinds
// are written out here and work on whole instructions. The rest is only noted and done
// afterwards: a loop without calls runs several times faster
fn link_refs_of_program(mut l: Link, o: Obj) {
    if l.opts.x64 {
        link_refs_x64(l, o)
        return
    }
    let n = o.rels.at.n
    let base = l.spare.d[S_TEXT()]
    if o.text.n > 0 {
        buf_copy(l.out.d, base, o.text.d, 0, o.text.n)
        link_words(l, base, o.text.n)
    }
    l.keys.n = 0
    ints_room(l.keys, n)
    mut far = 0 - 1
    mut odd = 0 - 1
    mut rare = 0
    mut i = 0
    while i < n {
        let kind = o.rels.kind.d[i]
        if kind == R_ABS() {
            l.keys.d[rare] = i
            rare += 1
        } else {
            let name = o.rels.name.d[i]
            let at = o.rels.at.d[i]
            let add = o.rels.add.d[i]
            let pair = l.words[at >> 3]
            let half = (at & 4) << 3
            let old = pair >> half
            mut mask = 0
            mut bits = 0
            if kind == R_CALL() {
                let d = l.mod.branch.d[name] + add - at - base
                if d < 0 - 0x8000000 || d >= 0x8000000 || (d & 3) != 0 { far = at }
                mask = 0x3FFFFFF
                bits = d >> 2
            } else {
                let to = l.mod.place.d[name] + add
                if kind == R_PAGE() {
                    let d = (to >> 12) - ((at + base) >> 12)
                    if d < 0 - 0x100000 || d >= 0x100000 { far = at }
                    mask = 0x60FFFFE0
                    bits = ((d & 3) << 29) + ((d & 0x1FFFFC) << 3)
                } else if kind == R_LOW() && (old & 0x7F800000) == 0x11000000 {
                    mask = 0x3FFC00
                    bits = to << 10
                } else if kind == R_LOW() && (old & 0x3B000000) == 0x39000000 {
                    // A load or store counts in its own size; one of 16 bytes says so in another place
                    mut shift = (old >> 30) & 3
                    if (old & 0xC4800000) == 0x04800000 { shift = 4 }
                    if (to & ((1 << shift) - 1)) != 0 { odd = at }
                    mask = 0x3FFC00
                    bits = ((to & 4095) >> shift) << 10
                } else {
                    l.keys.d[rare] = i
                    rare += 1
                }
            }
            l.words[at >> 3] = pair ^ (((old ^ bits) & mask) << half)
        }
        i += 1
    }
    if far >= 0 { link_ref_far(l, far) }
    if odd >= 0 { link_ref_odd(l, odd) }
    i = 0
    while i < rare {
        link_ref_rare(l, o, l.keys.d[i])
        i += 1
    }
}

// l.words shows so many bytes of l.out from a place that is a multiple of 8
fn link_words(mut l: Link, at: int, bytes: int) {
    l.sys.v[0] = host_addr(l.out.d) + at
    l.sys.v[1] = (bytes + 7) / 8
    host_window_i(l.words, l.sys.v)
}

fn link_ref_rare(mut l: Link, o: Obj, i: int) {
    let name = o.rels.name.d[i]
    let kind = o.rels.kind.d[i]
    let at = l.spare.d[o.rels.sect.d[i]] + o.rels.at.d[i]
    let add = o.rels.add.d[i]
    let to = l.mod.place.d[name]
    let cell = l.mod.cell.d[name]
    if kind == R_LOW() {
        link_ref_low(l, at, to + add)
    } else if kind == R_ABS() {
        let r = l.mod.row.d[name] - 1
        if r >= 0 { link_fix_row(l, at, r, add) } else { link_fix_place(l, at, to + add) }
    } else if kind == R_GOTPAGE() {
        link_ref_page(l, at, if cell == LINK_NO_PLACE() { to } else { cell })
    } else if cell == LINK_NO_PLACE() {
        link_ref_low_direct(l, at, to)
    } else {
        link_ref_low(l, at, cell)
    }
}

// ---- x86-64: instructions with addresses in them ----------------------------------------------------
fn link_stub_bytes(l: Link) -> int { return if l.opts.x64 { 8 } else { LINK_STUB_BYTES() } }

// jmp [rip + distance to a cell], and two bytes nobody reaches. No register changes
fn link_put_jump(mut l: Link, at: int, cell: int) {
    set_u32(l.out, at, 0x000025FF)
    set_u32(l.out, at + 4, 0xCCCC0000)
    link_ref_near(l, at + 2, cell)
}

// The four bytes at `at` hold the distance from their end
fn link_ref_near(mut l: Link, at: int, to: int) {
    let d = to - at - 4
    if d < 0 - 0x80000000 || d >= 0x80000000 {
        link_ref_far(l, at)
        return
    }
    set_u32(l.out, at, d)
}

// mov reg, [rip + distance to a cell] becomes lea when the address itself is within reach
fn link_ref_near_direct(mut l: Link, at: int, to: int) {
    if l.out.d[at - 2] != 0x8B || (l.out.d[at - 1] & 0xC7) != 5 {
        if link_fail(l, "the address of a symbol is loaded by an unusual instruction, place ") { put_int(l.msg, at) }
        return
    }
    l.out.d[at - 2] = 0x8D
    link_ref_near(l, at, to)
}

// References of the program
fn link_refs_x64(mut l: Link, o: Obj) {
    if o.text.n > 0 { buf_copy(l.out.d, l.spare.d[S_TEXT()], o.text.d, 0, o.text.n) }
    mut i = 0
    while i < o.rels.at.n && l.bad == 0 {
        let kind = o.rels.kind.d[i]
        let name = o.rels.name.d[i]
        let at = l.spare.d[o.rels.sect.d[i]] + o.rels.at.d[i]
        let add = o.rels.add.d[i]
        if kind == R_CALL() {
            link_ref_near(l, at, l.mod.branch.d[name] + add)
        } else if kind == R_PC32() {
            link_ref_near(l, at, l.mod.place.d[name] + add)
        } else if kind == R_GOTPC32() {
            let cell = l.mod.cell.d[name]
            if cell == LINK_NO_PLACE() { link_ref_near_direct(l, at, l.mod.place.d[name]) } else { link_ref_near(l, at, cell) }
        } else if kind == R_ABS() {
            link_ref_rare(l, o, i)
        } else {
            if link_fail(l, "the program has a reference that x86-64 does not know: ") { put_int(l.msg, kind) }
        }
        i += 1
    }
}

// ---- ARM64: routines the linker writes itself --------------------------------------------------------
fn LINK_ENTER_BYTES() -> int { return 40 }
fn LINK_START_BYTES() -> int { return 20 }
fn LINK_INIT_BYTES() -> int { return 12 }

// Image in memory: rt_run calls this with x0 = { address of the entry, its result }
fn link_put_enter(mut l: Link, at: int) {
    set_u32(l.out, at, 0xA9BE7BFD)          // stp x29, x30, [sp, #-32]!
    set_u32(l.out, at + 4, 0x910003FD)      // mov x29, sp
    set_u32(l.out, at + 8, 0xF9000BF3)      // str x19, [sp, #16]
    set_u32(l.out, at + 12, 0xAA0003F3)     // mov x19, x0
    set_u32(l.out, at + 16, 0xA9400009)     // ldp x9, x0, [x0]
    set_u32(l.out, at + 20, 0xD63F0120)     // blr x9
    set_u32(l.out, at + 24, 0xF9000660)     // str x0, [x19, #8]
    set_u32(l.out, at + 28, 0xF9400BF3)     // ldr x19, [sp, #16]
    set_u32(l.out, at + 32, 0xA8C27BFD)     // ldp x29, x30, [sp], #32
    set_u32(l.out, at + 36, 0xD65F03C0)     // ret
}

// Program in a file: x0..x3 hold what the system passes to main; x4 = information block, x5 = entry
fn link_put_start(mut l: Link, at: int, info: int, entry: int, start: int) {
    link_put_address(l, at, 4, info)
    link_put_address(l, at + 8, 5, entry)
    set_u32(l.out, at + 16, 0x14000000)     // b _rt_start
    link_ref_branch(l, at + 16, start)
}

// Library in a file: makes the information block known when the library is loaded
fn link_put_init(mut l: Link, at: int, info: int, add: int) {
    link_put_address(l, at, 0, info)
    set_u32(l.out, at + 8, 0x14000000)      // b _rt_image_add
    link_ref_branch(l, at + 8, add)
}

// adrp and add
fn link_put_address(mut l: Link, at: int, reg: int, to: int) {
    set_u32(l.out, at, 0x90000000 + reg)
    set_u32(l.out, at + 4, 0x91000000 + reg * 33)
    link_ref_page(l, at, to)
    link_ref_low(l, at + 4, to)
}

// Merge sort, tmp is work space
fn link_sort(mut v: Ints, mut tmp: Ints) {
    let n = v.n
    ints_fill(tmp, n, 0)
    mut w = 1
    while w < n {
        mut a = 0
        while a < n {
            let mid = min2(a + w, n)
            let end = min2(a + 2 * w, n)
            mut i = a
            mut j = mid
            while a < end {
                if i < mid && (j >= end || v.d[i] <= v.d[j]) {
                    tmp.d[a] = v.d[i]
                    i += 1
                } else {
                    tmp.d[a] = v.d[j]
                    j += 1
                }
                a += 1
            }
        }
        buf_copy(v.d, 0, tmp.d, 0, n)
        w = w * 2
    }
}

// l.keys: rows of a table in the order of their offsets, offset << 32 + number of the row
fn link_order(mut l: Link, at: Ints) {
    ints_room(l.keys, at.n)
    mut sorted = true
    mut last = 0
    mut i = 0
    while i < at.n {
        let x = at.d[i]
        l.keys.d[i] = (x << 32) + i
        if x < last { sorted = false }
        last = x
        i += 1
    }
    l.keys.n = at.n
    if !sorted { link_sort(l.keys, l.spare) }
}

// ---- information block (docs/runtime.md, section 3) --------------------------------------------------
// The block is a run of numbers of 32 bits, two in a word, and the strings behind them. Every table
// starts at a whole word. A program has tens of thousands of rows, so what they lead to is marked
// first and gets its number then. The rows are written last, at their place in the image, without
// looking back
fn LINK_INFO_HEAD() -> int { return 10 }      // words

// Makes room for the block in a section. Offset 0 of the strings holds the empty one
fn link_info_new(mut l: Link, m: Ir, o: Obj, sec: int) {
    link_info_mark(l, m, o)
    link_info_strings(l, m)
    l.info.words = LINK_INFO_HEAD() + 2 * o.traps.at.n + 2 * o.lines.at.n + (3 * o.funs.start.n + 1) / 2 + 4 * l.info.nsites + (l.info.nfiles + 1) / 2 + 2 * l.info.ncontexts
    l.parts.info = link_piece_own(l, sec, 8 * l.info.words + l.info.texts, 8)
}

fn link_info_fill(mut l: Link, m: Ir, o: Obj) {
    let at = link_part_place(l, l.parts.info)
    let traps = LINK_INFO_HEAD()
    let lines = traps + 2 * o.traps.at.n
    let funs = lines + 2 * o.lines.at.n
    let sites = funs + (3 * o.funs.start.n + 1) / 2
    let files = sites + 4 * l.info.nsites
    let contexts = files + (l.info.nfiles + 1) / 2
    link_words(l, at, 8 * l.info.words)
    l.words[0] = 0x31464E4948535552             // RUSHINF1
    l.words[1] = if l.parts.text >= 0 { link_part_place(l, l.parts.text) - at } else { 0 }
    l.words[2] = o.text.n
    l.words[3] = o.traps.at.n + (traps << 35)
    l.words[4] = o.lines.at.n + (lines << 35)
    l.words[5] = o.funs.start.n + (funs << 35)
    l.words[6] = l.info.nsites + (sites << 35)
    l.words[7] = l.info.nfiles + (files << 35)
    l.words[8] = 8 * l.info.words + (l.info.texts << 32)
    l.words[9] = l.info.ncontexts + (contexts << 35)
    link_info_traps(l, o, traps)
    link_info_lines(l, o, lines)
    link_info_funs(l, o, funs)
    link_info_sites(l, m, sites)
    link_info_files(l, files)
    link_info_contexts(l, m, contexts)
    link_info_texts(l, m, at + 8 * l.info.words)
}

// Marks the sites some check still refers to, and the files and names that rows lead to
fn link_info_mark(mut l: Link, m: Ir, o: Obj) {
    ints_fill(l.info.string, m.names.start.n, 0)
    ints_fill(l.info.file, m.names.start.n, 0)
    // Text of RIR has numbers of sites without rows
    mut sites = m.sites.kind.n
    mut i = 0
    while i < o.traps.site.n {
        if o.traps.site.d[i] >= sites { sites = o.traps.site.d[i] + 1 }
        i += 1
    }
    ints_fill(l.info.site, sites, 0)
    i = 0
    while i < o.traps.site.n {
        l.info.site.d[o.traps.site.d[i]] = 1
        i += 1
    }
    i = 0
    while i < o.lines.pos.n {
        l.info.file.d[pos_file(o.lines.pos.d[i])] = 1
        i += 1
    }
    i = 0
    while i < o.funs.name.n {
        l.info.string.d[o.funs.name.d[i]] = 1
        i += 1
    }
    // Contexts that rows of lines lead to, with those around them
    ints_fill(l.info.context, m.at.n / 2 + 1, 0)
    l.info.ncontexts = 0
    for r in irange(0, o.lines.pos.n) {
        mut c = pos_context(o.lines.pos.d[r])
        while c != 0 && l.info.context.d[c] == 0 {
            l.info.ncontexts += 1
            l.info.context.d[c] = l.info.ncontexts
            l.info.file.d[pos_file(context_call(m, c))] = 1
            l.info.string.d[context_name(m, c)] = 1
            c = pos_context(context_call(m, c))
        }
    }
    mut used = 0
    i = 0
    while i < sites {
        if l.info.site.d[i] != 0 {
            used += 1
            l.info.site.d[i] = used
            if i < m.sites.kind.n {
                l.info.file.d[m.sites.file.d[i]] = 1
                l.info.string.d[m.sites.text.d[i]] = 1
                l.info.string.d[m.sites.left.d[i]] = 1
                l.info.string.d[m.sites.right.d[i]] = 1
            }
        }
        i += 1
    }
    l.info.nsites = used
}

// Gives the strings of all marked names their offsets and numbers the files. The empty name is also
// the one of file 0, the unknown one
fn link_info_strings(mut l: Link, m: Ir) {
    let n = m.names.start.n
    mut files = 1
    mut size = 4
    mut i = 1
    l.info.file.d[0] = 1
    l.info.string.d[0] = 0
    while i < n {
        if l.info.file.d[i] != 0 {
            files += 1
            l.info.file.d[i] = files
            l.info.string.d[i] = 1
        }
        if l.info.string.d[i] != 0 {
            l.info.string.d[i] = size
            size += 4 + ((m.names.size.d[i] + 3) & ~3)
        }
        i += 1
    }
    l.info.nfiles = files
    l.info.texts = size
    // The number of a file has 16 bits in the rows of lines
    if files > 65536 { link_fail(l, "the program has more than 65535 files") }
}

// The strings, each behind its length, with zeros up to a multiple of 4
fn link_info_texts(mut l: Link, m: Ir, base: int) {
    let n = m.names.start.n
    set_u32(l.out, base, 0)
    mut i = 1
    while i < n {
        if l.info.string.d[i] != 0 {
            let at = base + l.info.string.d[i]
            let bytes = m.names.size.d[i]
            let from = m.names.start.d[i]
            l.out.d[at] = bytes & 255
            l.out.d[at + 1] = (bytes >> 8) & 255
            l.out.d[at + 2] = (bytes >> 16) & 255
            l.out.d[at + 3] = bytes >> 24
            mut k = 0
            while k < bytes {
                l.out.d[at + 4 + k] = m.names.text.d[from + k]
                k += 1
            }
            while (k & 3) != 0 {
                l.out.d[at + 4 + k] = 0
                k += 1
            }
        }
        i += 1
    }
}

// Four numbers: return address, site (upper bit: no frame record), operands
fn link_info_traps(mut l: Link, o: Obj, first: int) {
    link_order(l, o.traps.at)
    let n = o.traps.at.n
    mut i = 0
    while i < n {
        let k = l.keys.d[i] & 0xFFFFFFFF
        let site = l.info.site.d[o.traps.site.d[k]] - 1 + (o.traps.leaf.d[k] << 31)
        l.words[first + 2 * i] = o.traps.at.d[k] + (site << 32)
        l.words[first + 2 * i + 1] = (o.traps.left.d[k] & 0xFFFFFFFF) + (o.traps.right.d[k] << 32)
        i += 1
    }
}

// Four numbers: return address, line, column and file, context
fn link_info_lines(mut l: Link, o: Obj, first: int) {
    link_order(l, o.lines.at)
    let n = o.lines.at.n
    mut i = 0
    while i < n {
        let k = l.keys.d[i] & 0xFFFFFFFF
        let pos = o.lines.pos.d[k]
        l.words[first + 2 * i] = o.lines.at.d[k] + (pos_line(pos) << 32)
        l.words[first + 2 * i + 1] = link_info_place(l, pos) + (l.info.context.d[pos_context(pos)] << 32)
        i += 1
    }
}

fn link_info_place(l: Link, pos: int) -> int { return pos_col(pos) + (((l.info.file.d[pos_file(pos)] - 1) & 65535) << 16) }

// Four numbers: context of the call that was expanded, its line, column and file, name of the function it called
fn link_info_contexts(mut l: Link, m: Ir, first: int) {
    for i in irange(1, m.at.n / 2 + 1) {
        let c = l.info.context.d[i]
        if c == 0 { continue }
        let pos = context_call(m, i)
        l.words[first + 2 * c - 2] = l.info.context.d[pos_context(pos)] + (pos_line(pos) << 32)
        l.words[first + 2 * c - 1] = link_info_place(l, pos) + (l.info.string.d[context_name(m, i)] << 32)
    }
}

// Three numbers: start, size, name
fn link_info_funs(mut l: Link, o: Obj, first: int) {
    link_order(l, o.funs.start)
    let n = o.funs.start.n
    mut i = 0
    while i < n {
        let k = l.keys.d[i] & 0xFFFFFFFF
        let name = l.info.string.d[o.funs.name.d[k]]
        let w = first + ((3 * i) >> 1)
        if (i & 1) == 0 {
            l.words[w] = o.funs.start.d[k] + (o.funs.size.d[k] << 32)
            l.words[w + 1] = name
        } else {
            l.words[w] += o.funs.start.d[k] << 32
            l.words[w + 1] = o.funs.size.d[k] + (name << 32)
        }
        i += 1
    }
}

// Eight numbers: kind, file, line, column, text, names of the operands, 0
fn link_info_sites(mut l: Link, m: Ir, first: int) {
    let known = m.sites.kind.n
    let n = l.info.site.n
    mut w = first
    mut i = 0
    while i < n {
        if l.info.site.d[i] != 0 {
            if i < known {
                l.words[w] = m.sites.kind.d[i] + (m.sites.shape.d[i] << 16) + ((l.info.file.d[m.sites.file.d[i]] - 1) << 32)
                l.words[w + 1] = m.sites.line.d[i] + (m.sites.col.d[i] << 32)
                l.words[w + 2] = l.info.string.d[m.sites.text.d[i]] + (l.info.string.d[m.sites.left.d[i]] << 32)
                l.words[w + 3] = l.info.string.d[m.sites.right.d[i]]
            } else {
                l.words[w] = 16
                l.words[w + 1] = 0
                l.words[w + 2] = 0
                l.words[w + 3] = 0
            }
            w += 4
        }
        i += 1
    }
}

// One number: the name
fn link_info_files(mut l: Link, first: int) {
    l.words[first + (l.info.nfiles - 1) / 2] = 0
    mut i = 0
    while i < l.info.file.n {
        let file = l.info.file.d[i] - 1
        if file >= 0 {
            let w = first + (file >> 1)
            if (file & 1) == 0 { l.words[w] = l.info.string.d[i] } else { l.words[w] += l.info.string.d[i] << 32 }
        }
        i += 1
    }
}

// ---- functions of this process ---------------------------------------------------------------------------
fn host_named(mut h: Host, name: str) -> int {
    h.name.n = 0
    put_str(h.name, name)
    put(h.name, 0)
    return host_find(h.name.d)
}

fn host_at(mut h: Host, at: int, a: int, b: int, c: int, d: int, e: int, f: int) -> int {
    h.args[0] = at
    h.args[1] = a
    h.args[2] = b
    h.args[3] = c
    h.args[4] = d
    h.args[5] = e
    h.args[6] = f
    h.args[7] = 0
    h.args[8] = 0
    return host_call(h.args)
}

fn link_sys_find(mut h: Host) -> LinkSys {
    let linux = host_named(h, "__libc_start_main") != 0
    return LinkSys {
        mmap: host_named(h, "mmap"), munmap: host_named(h, "munmap"), mprotect: host_named(h, "mprotect"),
        writable: host_named(h, "pthread_jit_write_protect_np"), flush: if linux { host_named(h, "rt_code_flush") } else { host_named(h, "sys_icache_invalidate") },
        dlopen: host_named(h, "dlopen"), dlsym: host_named(h, "dlsym"), symbol: host_named(h, "rt_symbol"), linux: linux,
        v: i64_buf(8), own: i64_buf(2)
    }
}

// Address of a routine of the runtime that is part of this process, 0 = there is none
fn runtime_find(mut h: Host, symbol: int, name: str) -> int {
    if symbol == 0 { return 0 }
    h.name.n = 0
    put_str(h.name, name)
    return host_at(h, symbol, host_addr(h.name.d), h.name.n, 0, 0, 0, 0)
}

// Tells later images where a C name is; 0 = forget it
fn link_known(mut l: Link, name: int, address: int) {
    while l.find.address.n <= name { ints_push(l.find.address, 0) }
    l.find.address.d[name] = address
}

// Address of a C name in this process, 0 = there is none. The runtime comes first, then the
// libraries in the order they were given, the system last. A name that is private to its file
// (< 0) is nobody else's
fn link_address(mut h: Host, mut l: Link, name: int) -> int {
    if name < 0 { return 0 }
    if name < l.find.address.n {
        if l.find.address.d[name] != 0 { return max2(l.find.address.d[name], 0) }
    }
    let skip = b2i(!l.opts.linux)               // the underscore of macOS
    let from = l.names.start.d[name]
    let size = l.names.size.d[name] - skip
    if size < 1 || (skip == 1 && l.names.text.d[from] != 95) { return 0 }
    l.text.n = 0
    put_slice(l.text, l.names.text.d, from + skip, size)
    put(l.text, 0)
    let text = host_addr(l.text.d)
    mut at = 0
    if size > 3 && l.text.d[0] == 114 && l.text.d[1] == 116 && l.text.d[2] == 95 && l.sys.symbol != 0 { at = host_at(h, l.sys.symbol, text, size, 0, 0, 0, 0) }
    mut i = 1
    while i <= l.libs.name.n && at == 0 {
        let lib = l.libs.handle.d[i % l.libs.name.n]    // number 0, the system, comes last
        if lib != 0 { at = host_at(h, l.sys.dlsym, lib, text, 0, 0, 0, 0) }
        i += 1
    }
    // The kernels are not in the table of the runtime, but this program shows them: RTLD_DEFAULT
    if at == 0 && size > 3 && l.text.d[0] == 114 && l.text.d[1] == 107 && l.text.d[2] == 95 { at = host_at(h, l.sys.dlsym, if l.opts.linux { 0 } else { 0 - 2 }, text, 0, 0, 0, 0) }
    link_known(l, name, if at == 0 { 0 - 1 } else { at })
    return at
}

// Every symbol nobody defines is told, not only the first; l.bad = 2 while the list grows
fn link_missing(mut l: Link, r: int) {
    if l.bad == 0 {
        link_fail(l, "nobody defines ")
        l.bad = 2
    } else if l.bad == 2 && l.msg.n < 4000 {
        put_str(l.msg, ", ")
    } else {
        return
    }
    link_put_row(l.msg, l, r)
    put_str(l.msg, ", asked for by ")
    link_put_file(l.msg, l, l.rows.file.d[r])
}

// Rows without a definition get the address they have in this process
fn link_addresses(mut h: Host, mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        if (l.rows.flags.d[r] & SYM_USED()) != 0 && l.rows.piece.d[r] == ROW_NOWHERE() {
            let at = link_address(h, l, l.rows.name.d[r])
            if at != 0 || (l.rows.flags.d[r] & SYM_OPTIONAL()) != 0 {
                l.rows.piece.d[r] = ROW_NUMBER()
                l.rows.off.d[r] = at
            } else {
                link_missing(l, r)
            }
        }
        r += 1
    }
}

// The system prepares thread variables, classes and selectors of the files it opens, not those of an
// image in memory
fn link_refuse(mut l: Link) {
    mut p = 0
    while p < l.pieces.sec.n && l.bad == 0 {
        let sec = l.pieces.sec.d[p]
        let name = l.secs.name.d[sec]
        if l.pieces.live.d[p] != 0 && (l.secs.kind.d[sec] & 255) == SEC_VARS() {
            link_fail(l, "an object file has thread variables: these work only in a program that is written to a file")
        } else if l.pieces.live.d[p] != 0 && link_name_starts(l.names, name, "__objc_") && !name_is(l.names, name, "__objc_imageinfo") {
            link_fail(l, "an object file is Objective-C: this works only in a program that is written to a file")
        }
        p += 1
    }
}

// ---- images in memory ------------------------------------------------------------------------------------
struct Image {
    base: int, size: int,               // the memory it occupies; base 0 = not loaded
    code: int, code_size: int,          // machine code of the program
    info: int,                          // information block
    entry: int, enter: int,             // address of the entry and of the routine that calls it
    task: int,                          // two records of tasks: the program, the end of its region
    trap: int,                          // what failed at the last start
    state: int,                         // 0 not started, 2 finished, 3 a check failed
    value: int,                         // result of the entry
    symbol: int,                        // rt_symbol
    v: i64_buf
}

fn image_new(l: Link) -> Image {
    return Image { base: 0, size: 0, code: 0, code_size: 0, info: 0, entry: 0, enter: 0, task: 0, trap: 0, state: 0, value: 0, symbol: l.sys.symbol, v: i64_buf(8) }
}

// Room for the record of docs/runtime.md, section 2, and for what the runtime adds to it; behind it
// { function, its argument, afterwards its result } for the routine of link_put_enter
fn IMAGE_TASK_BYTES() -> int { return 1024 }
fn IMAGE_TASK_TRAP() -> int { return 80 }

fn image_poke(mut g: Image, at: int, value: int) {
    g.v[3] = value
    g.v[0] = at
    g.v[1] = host_addr_i(g.v) + 24
    g.v[2] = 8
    host_copy(g.v)
}

fn image_peek(mut g: Image, at: int) -> int {
    g.v[0] = host_addr_i(g.v) + 24
    g.v[1] = at
    g.v[2] = 8
    host_copy(g.v)
    return g.v[3]
}

// Takes memory for the whole image at once, so that everything is within reach of adrp.
// Only the code may be executed: the rest is mapped anew without that right
fn image_map(mut h: Host, mut l: Link, mut g: Image) {
    let code = link_align(l.segs.end.d[0], l.page)
    let size = link_align(l.segs.end.d[2], l.page)
    if l.sys.linux {
        // PROT_READ + WRITE, MAP_PRIVATE + ANONYMOUS; image_close takes the right to write from the code
        g.base = host_at(h, l.sys.mmap, 0, size, 3, 0x22, 0 - 1, 0)
        if g.base == 0 - 1 {
            g.base = 0
            link_fail(l, "the system gives no memory for the program")
        }
        g.size = size
        l.base = g.base
        return
    }
    // PROT_READ + WRITE + EXEC, MAP_PRIVATE + ANON + JIT
    let base = host_at(h, l.sys.mmap, 0, size, 7, 0x1802, 0 - 1, 0)
    if base == 0 - 1 {
        link_fail(l, "the system gives no memory for code; a compiler with a hardened runtime needs the entitlement com.apple.security.cs.allow-jit")
        return
    }
    if size > code {
        // PROT_READ + WRITE, MAP_PRIVATE + ANON + FIXED
        let rest = host_at(h, l.sys.mmap, base + code, size - code, 3, 0x1012, 0 - 1, 0)
        if rest != base + code {
            host_at(h, l.sys.munmap, base, size, 0, 0, 0, 0)
            link_fail(l, "the system gives no memory for the data of the program")
            return
        }
    }
    g.base = base
    g.size = size
    l.base = base
}

fn image_unmap(mut h: Host, l: Link, mut g: Image) {
    if g.base != 0 { host_at(h, l.sys.munmap, g.base, g.size, 0, 0, 0, 0) }
    g.base = 0
}

// From here on l.out shows the memory of the image: everything is written where it will stand.
// On macOS this thread may write to code or execute it, never both; on Linux the code of an image is
// not executable before it is finished
fn image_open(mut h: Host, mut l: Link, g: Image) {
    l.sys.own[0] = g.base
    l.sys.own[1] = g.size
    host_window(l.out.d, l.sys.own)
    if !l.sys.linux { host_at(h, l.sys.writable, 0, 0, 0, 0, 0, 0) }
}

fn image_close(mut h: Host, mut l: Link) {
    host_window(l.out.d, l.sys.own)
    if !l.sys.linux { host_at(h, l.sys.writable, 1, 0, 0, 0, 0, 0) }
    host_at(h, l.sys.flush, l.base, l.segs.fill.d[0], 0, 0, 0, 0)
    if l.sys.linux {
        // PROT_READ + EXEC. A system that forbids new code (SELinux without execmem) says so here
        if (host_at(h, l.sys.mprotect, l.base, link_align(l.segs.end.d[0], l.page), 5, 0, 0, 0) & 0xFFFFFFFF) != 0 { link_fail(l, "the system does not allow code that is made while a program runs") }
    }
    let const_size = l.segs.at.d[2] - l.segs.at.d[1]
    if const_size > 0 { host_at(h, l.sys.mprotect, l.base + l.segs.at.d[1], const_size, 1, 0, 0, 0) }
}

// Links the program into the memory of this process. Nothing of it runs yet
fn image_link(mut h: Host, mut l: Link, mut g: Image, m: Ir, o: Obj, entry: int) -> bool {
    link_begin(l, true)
    link_program(l, m, o, entry)
    link_files(l)
    if l.bad != 0 { return false }
    link_reach(l)
    link_refuse(l)
    link_addresses(h, l)
    link_cells(l)
    l.parts.glue = link_piece_own(l, link_sec_named(l, SEG_CODE(), "__text", SEC_CODE(), 0), LINK_ENTER_BYTES(), 4)
    link_info_new(l, m, o, link_sec_named(l, SEG_CONST(), "__rush_info", SEC_PLAIN(), 5))
    l.parts.task = link_piece_own(l, link_sec_named(l, SEG_DATA(), "__task", SEC_ZERO(), 6), 2 * (IMAGE_TASK_BYTES() + 16), 16)
    link_layout(l)
    if l.bad == 0 { image_map(h, l, g) }
    if l.bad != 0 { return false }
    image_open(h, l, g)
    link_fill(l, m, o)
    link_refs(l)
    link_put_enter(l, link_part_place(l, l.parts.glue))
    image_close(h, l)
    if l.bad != 0 { image_unmap(h, l, g) }
    return l.bad == 0
}

// Puts a program into memory. entry = name of a function () -> i64 of the module, -1 = none.
// Files added with link_file become part of it. base stays 0 when l.bad tells a problem
fn image_load(mut h: Host, mut l: Link, m: Ir, o: Obj, entry: int) -> Image {
    mut g = image_new(l)
    if !image_link(h, l, g, m, o, entry) { return g }
    g.code_size = o.text.n
    if l.parts.text >= 0 { g.code = g.base + link_part_place(l, l.parts.text) }
    if entry >= 0 { g.entry = g.code + o.syms.off.d[entry] }
    g.enter = g.base + link_part_place(l, l.parts.glue)
    g.task = g.base + link_part_place(l, l.parts.task)
    g.info = g.base + link_part_place(l, l.parts.info)
    let add = runtime_find(h, g.symbol, "rt_image_add")
    if add != 0 {
        if (host_at(h, add, g.info, 0, 0, 0, 0, 0) & 0xFFFFFFFF) == 0 {
            image_unmap(h, l, g)
            link_fail(l, "the runtime knows as many programs as it can")
            return g
        }
    }
    image_inits(h, l, g)
    return g
}

// Object files may bring routines that are to be called before anything else
fn image_inits(mut h: Host, l: Link, mut g: Image) {
    mut s = 0
    while s < l.secs.seg.n {
        if (l.secs.kind.d[s] & 255) == SEC_INITS() {
            mut at = 0
            while at < l.secs.size.d[s] {
                host_at(h, image_peek(g, g.base + l.secs.at.d[s] + at), 0, 0, 0, 0, 0, 0)
                at += 8
            }
        }
        s += 1
    }
}

// Runs the entry as a task: 0 = it finished and g.value holds its result, 1 = a check failed.
// What the region of the task still holds is closed and given back as at the end of a program in a
// file; a check may fail in there as well
fn image_start(mut h: Host, mut g: Image) -> int {
    mut failed = image_task(h, g, g.task, g.entry, 0)
    g.value = image_peek(g, g.task + IMAGE_TASK_BYTES() + 8)
    let free = runtime_find(h, g.symbol, "rt_region_free")
    if failed == 0 && free != 0 { failed = image_task(h, g, g.task + IMAGE_TASK_BYTES() + 16, free, g.task) }
    g.state = if failed == 0 { 2 } else { 3 }
    return failed
}

// Calls fn(x) as the root of the task whose record stands at an address
fn image_task(mut h: Host, mut g: Image, task: int, f: int, x: int) -> int {
    let env = task + IMAGE_TASK_BYTES()
    host_c(h, "memset", task, 0, IMAGE_TASK_BYTES(), 0)
    image_poke(g, env, f)
    image_poke(g, env + 8, x)
    g.trap = task + IMAGE_TASK_TRAP()
    let run = runtime_find(h, g.symbol, "rt_run")
    if run != 0 { return host_at(h, run, task, g.enter, env, 0, 0, 0) & 0xFFFFFFFF }
    host_at(h, g.enter, env, 0, 0, 0, 0, 0)
    return 0
}

// Writes what the program has put out and the runtime still holds; > 0 = number of an error
fn image_flush(mut h: Host, g: Image) -> int {
    let flush = runtime_find(h, g.symbol, "rt_flush")
    if flush == 0 { return 0 }
    return host_at(h, flush, 0, 0, 0, 0, 0, 0) & 0xFFFFFFFF
}

// What the failed check of the last start says; the image must still be loaded
fn image_message(mut h: Host, g: Image, mut b: Bytes) {
    let text = runtime_find(h, g.symbol, "rt_trap_text")
    if text == 0 || g.state != 3 { return }
    bytes_room(b, 65536)
    b.n += host_at(h, text, g.trap, host_addr(b.d) + b.n, 65536, 0, 0, 0)
}

// Address of a function of the module inside an image, 0 = the module does not define it
fn image_address(g: Image, o: Obj, name: int) -> int {
    if !obj_sym_known(o, name) || g.code == 0 { return 0 }
    return g.code + o.syms.off.d[name]
}

// The function image_start runs from now on: any () -> i64 of the module, for a file with many
// tests. false = the module does not define it
fn image_select(mut g: Image, o: Obj, name: int) -> bool {
    let at = image_address(g, o, name)
    if at != 0 { g.entry = at }
    return at != 0
}

// Later images find the exported functions of the image loaded last, and the symbols of its
// object files, under their C names
fn image_publish(mut l: Link, g: Image) {
    mut r = 0
    while r < l.rows.name.n {
        let p = l.rows.piece.d[r]
        if l.rows.name.d[r] >= 0 && (l.rows.flags.d[r] & SYM_GLOBAL()) != 0 && p >= 0 {
            if l.pieces.live.d[p] != 0 { link_known(l, l.rows.name.d[r], g.base + link_row_place(l, r)) }
        }
        r += 1
    }
}

// Nobody may be running code of the image, and nobody may call into it afterwards
fn image_unload(mut h: Host, mut l: Link, mut g: Image) {
    if g.base == 0 { return }
    let forget = runtime_find(h, g.symbol, "rt_image_remove")
    if forget != 0 { host_at(h, forget, g.info, 0, 0, 0, 0, 0) }
    mut name = 0
    while name < l.find.address.n {
        if l.find.address.d[name] >= g.base && l.find.address.d[name] < g.base + g.size { l.find.address.d[name] = 0 }
        name += 1
    }
    image_unmap(h, l, g)
}

// Loads a program and runs it once. The image stays loaded for image_message and for whoever
// holds addresses in it; m.bad and m.msg tell why it could not be loaded
fn image_run(mut h: Host, mut m: Ir, mut o: Obj, entry: int) -> Image {
    mut l = link_new(h)
    mut g = image_load(h, l, m, o, entry)
    if l.bad != 0 {
        m.bad = 1
        m.msg.n = 0
        put_slice(m.msg, l.msg.d, 0, l.msg.n)
        return g
    }
    image_start(h, g)
    return g
}
