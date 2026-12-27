// The Mach-O format of macOS: object files and libraries that are read, programs and
// libraries that are written. No tool of the system takes part. Overview: docs/image.md.

fn MACH_CPU() -> int { return 0x0100000C }   // arm64

// ---- object files ---------------------------------------------------------------------------
// A file may be damaged or made to do harm: every number read from it is checked before it
// serves as a place or a count. Places inside a file are counted from its start.
struct ObjFile {
    file: int,                          // number in l.files
    at: int, size: int,                 // where it stands in l.files.bytes
    runtime: bool,
    apart: bool,                        // symbols divide sections into independent pieces
    syms: int, nsyms: int, texts: int, texts_size: int,
    // by section
    to: Ints,                           // section of the image
    addr: Ints, bytes: Ints, from: Ints, align: Ints, kind: Ints, rel: Ints, nrel: Ints, keep: Ints,
    first: Ints, count: Ints,           // its pieces
    row: Ints,                          // by symbol: its row, -1 = none
    piece0: int,                        // number of the first piece of this file
    sect: Ints, start: Ints,            // by piece of this file: its section and offset there
    // references of one section
    r_at: Ints, r_kind: Ints, r_to: Ints, r_add: Ints, r_minus: Ints
}

fn obj_file_new() -> ObjFile {
    return ObjFile {
        file: 0, at: 0, size: 0, runtime: false, apart: false, syms: 0, nsyms: 0, texts: 0, texts_size: 0,
        to: ints_new(32), addr: ints_new(32), bytes: ints_new(32), from: ints_new(32), align: ints_new(32),
            kind: ints_new(32), rel: ints_new(32), nrel: ints_new(32), keep: ints_new(32),
        first: ints_new(32), count: ints_new(32), row: ints_new(256), piece0: 0, sect: ints_new(256), start: ints_new(256),
        r_at: ints_new(256), r_kind: ints_new(256), r_to: ints_new(256), r_add: ints_new(256), r_minus: ints_new(256)
    }
}

fn obj_bad(mut l: Link, f: ObjFile, what: str) {
    if link_fail(l, "") {
        link_put_file(l.msg, l, f.file)
        put_str(l.msg, ": ")
        put_str(l.msg, what)
    }
}

// Is there room for n bytes at a place of the file?
fn obj_has(f: ObjFile, at: int, n: int) -> bool { return at >= 0 && n >= 0 && at <= f.size && n <= f.size - at }

fn obj_u32(l: Link, f: ObjFile, at: int) -> int { return get_u32(l.files.bytes, f.at + at) }
fn obj_u64(l: Link, f: ObjFile, at: int) -> int { return get_u64(l.files.bytes, f.at + at) }

// Adds an object file or an archive of them; it is read when an image is made. The text of errors
// calls it `label`
fn link_file(mut l: Link, b: Bytes, label: str, runtime: bool) {
    while (l.files.bytes.n & 15) != 0 { put(l.files.bytes, 0) }
    let at = l.files.bytes.n
    let name = name_of_str(l.names, label)
    put_slice(l.files.bytes, b.d, 0, b.n)
    if b.n >= 8 {
        // !<arch>
        if get_u64(b, 0) == 0x0A3E686372613C21 {
            archive_members(l, at, b.n, name, runtime)
            return
        }
    }
    link_file_new(l, at, b.n, name, runtime, false)
}

fn link_file_new(mut l: Link, at: int, size: int, label: int, runtime: bool, lazy: bool) {
    ints_push(l.files.start, at)
    ints_push(l.files.size, size)
    ints_push(l.files.label, label)
    ints_push(l.files.runtime, b2i(runtime))
    ints_push(l.files.lazy, b2i(lazy))
}

// Decimal digits at a place of l.files, at most n of them
fn link_file_number(l: Link, at: int, n: int) -> int {
    mut v = 0
    mut i = 0
    while i < n {
        let c = l.files.bytes.d[at + i]
        if c < 48 || c > 57 { return v }
        v = v * 10 + c - 48
        i += 1
    }
    return v
}

fn archive_bad(mut l: Link, label: int) {
    if link_fail(l, "") {
        put_name(l.msg, l.names, label)
        put_str(l.msg, " is a damaged archive")
    }
}

// Enters the members of an archive: a header of 60 bytes in front of each, long names behind the header
fn archive_members(mut l: Link, start: int, size: int, label: int, runtime: bool) {
    let end = start + size
    mut at = start + 8
    mut long = 0                        // the member // of archives for Linux: names that do not fit a header
    mut long_end = 0
    while at + 60 <= end {
        let bytes = link_file_number(l, at + 48, 10)
        if at + 60 + bytes > end || l.files.bytes.d[at + 58] != 96 {
            archive_bad(l, label)
            return
        }
        mut from = at + 60
        mut name = at
        mut n = 16
        // #1/20: the first 20 bytes of the member are its name
        if l.files.bytes.d[at] == 35 && l.files.bytes.d[at + 1] == 49 && l.files.bytes.d[at + 2] == 47 {
            n = min2(link_file_number(l, at + 3, 13), bytes)
            name = from
            from += n
        } else if l.files.bytes.d[at] == 47 && l.files.bytes.d[at + 1] == 47 {
            long = from
            long_end = from + bytes
        } else if l.files.bytes.d[at] == 47 && l.files.bytes.d[at + 1] >= 48 && l.files.bytes.d[at + 1] <= 57 {
            // /123 = the name at this place of the member //
            name = long + link_file_number(l, at + 1, 10)
            n = min2(long_end - name, 255)
            if n <= 0 {
                archive_bad(l, label)
                return
            }
        }
        // __.SYMDEF and / are tables of symbols, the files tell the same
        let c = if n > 0 { l.files.bytes.d[name] } else { 47 }
        if c != 47 && !(c == 95 && n > 8 && l.files.bytes.d[name + min2(n, 3) - 1] == 46) {
            l.text.n = 0
            put_name(l.text, l.names, label)
            put(l.text, 40)
            mut i = 0
            while i < n && l.files.bytes.d[name + i] > 32 && l.files.bytes.d[name + i] != 47 {
                put(l.text, l.files.bytes.d[name + i])
                i += 1
            }
            put(l.text, 41)
            let id = name_of(l.names, l.text.d, 0, l.text.n)
            link_file_new(l, from, at + 60 + bytes - from, id, runtime, true)
        }
        at += 60 + bytes + (bytes & 1)
    }
}

// Reads all files. The runtime comes last: what it asks the system for stays with the system,
// whatever names the program and other files define
fn link_files(mut l: Link) {
    if l.files.start.n == 0 { return }
    mut f = obj_file_new()
    for turn in irange(0, 2) {
        mut i = 0
        while i < l.files.start.n {
            if l.files.runtime.d[i] == turn && l.bad == 0 {
                if l.files.lazy.d[i] != 0 { obj_offers(l, f, i) } else { obj_read(l, f, i) }
            }
            i += 1
        }
        link_members(l, f, turn)
    }
    link_commons(l)
    if l.opts.linux { elf_borders(l) } else {
        link_borders(l)
        link_selectors(l)
    }
}

// Reads the members of archives that define what somebody asks for. Reading one adds rows at the end
fn link_members(mut l: Link, mut f: ObjFile, turn: int) {
    mut r = 0
    while r < l.rows.name.n && l.bad == 0 {
        let name = l.rows.name.d[r]
        if name >= 0 && name < l.find.member.n && l.rows.piece.d[r] == ROW_NOWHERE() && (l.rows.flags.d[r] & SYM_OPTIONAL()) == 0 {
            let file = l.find.member.d[name] - 1
            if file >= 0 {
                if l.files.runtime.d[file] == turn {
                    l.find.member.d[name] = 0
                    obj_read(l, f, file)
                }
            }
        }
        r += 1
    }
}

// Notes which symbols a member of an archive defines; the first member wins
fn obj_offers(mut l: Link, mut f: ObjFile, file: int) {
    obj_open(l, f, file)
    if !obj_is_right(l, f) { return }
    if l.opts.linux {
        elf_offers(l, f)
        return
    }
    obj_header(l, f, true)
    mut i = 0
    while i < f.nsyms && l.bad == 0 {
        let p = f.syms + 16 * i
        let tag = l.files.bytes.d[f.at + p + 4]
        let text = obj_u32(l, f, p)
        // External and defined in a section, not for the debugger
        if (tag & 0xE1) == 1 && (tag & 0x0E) != 0 && text < f.texts_size { obj_offer(l, f, text) }
        i += 1
    }
}

fn obj_offer(mut l: Link, f: ObjFile, text: int) {
    let name = name_of(l.names, l.files.bytes.d, f.at + f.texts + text, obj_text_size(l, f.at + f.texts + text))
    while l.find.member.n <= name { ints_push(l.find.member, 0) }
    if l.find.member.d[name] == 0 { l.find.member.d[name] = f.file + 1 }
}

// Is this a file for the system the image is made for?
fn obj_is_right(mut l: Link, f: ObjFile) -> bool {
    if !obj_has(f, 0, 4) {
        obj_bad(l, f, "is too short for an object file")
        return false
    }
    let elf = obj_u32(l, f, 0) == ELF_MAGIC()
    if elf && !l.opts.linux { obj_bad(l, f, "is made for Linux, the program for macOS") }
    if !elf && l.opts.linux { obj_bad(l, f, if l.opts.windows { "is not an object file in the form of Linux (ELF), which programs for Windows are made of" } else { "is not an object file for Linux (ELF)" }) }
    return elf == l.opts.linux
}

// Bytes of a name that is closed by a zero
fn obj_text_size(l: Link, at: int) -> int {
    mut n = 0
    while l.files.bytes.d[at + n] != 0 { n += 1 }
    return n
}

fn obj_open(mut l: Link, mut f: ObjFile, file: int) {
    f.file = file
    f.at = l.files.start.d[file]
    f.size = l.files.size.d[file]
    f.runtime = l.files.runtime.d[file] != 0
    f.apart = false
    f.nsyms = 0
    f.syms = 0
    f.texts = 0
    f.texts_size = 0
    f.to.n = 0
    f.addr.n = 0
    f.bytes.n = 0
    f.from.n = 0
    f.align.n = 0
    f.kind.n = 0
    f.rel.n = 0
    f.nrel.n = 0
    f.keep.n = 0
}

fn obj_read(mut l: Link, mut f: ObjFile, file: int) {
    obj_open(l, f, file)
    if !obj_is_right(l, f) { return }
    if l.opts.linux {
        elf_read(l, f)
        return
    }
    obj_header(l, f, false)
    if l.bad == 0 { obj_pieces(l, f) }
    if l.bad == 0 { obj_symbols(l, f) }
    mut s = 0
    while s < f.to.n && l.bad == 0 {
        if l.secs.seg.d[f.to.d[s]] != SEG_NONE() && f.nrel.d[s] > 0 { obj_refs(l, f, s) }
        if name_is(l.names, l.secs.name.d[f.to.d[s]], "__compact_unwind") { obj_unwind(l, f, s) }
        s += 1
    }
}

// The header and the load commands; peek = only the symbols are wanted
fn obj_header(mut l: Link, mut f: ObjFile, peek: bool) {
    mut c = LinkCursor { p: f.at, end: f.at + f.size, bad: false }
    mach_fat_slice(l, c)
    f.at = c.p
    f.size = c.end - c.p
    if f.size < 32 {
        obj_bad(l, f, "is too short for an object file")
        return
    }
    if obj_u32(l, f, 0) != 0xFEEDFACF {
        obj_bad(l, f, "is not an object file for this processor")
        return
    }
    if obj_u32(l, f, 4) != MACH_CPU() || (obj_u32(l, f, 8) & 0xFFFFFF) > 1 {
        obj_bad(l, f, "is made for another processor")
        return
    }
    if obj_u32(l, f, 12) != 1 {
        obj_bad(l, f, "is a Mach-O file but not an object file")
        return
    }
    f.apart = (obj_u32(l, f, 24) & 0x2000) != 0
    let ncmds = obj_u32(l, f, 16)
    let end = 32 + obj_u32(l, f, 20)
    if end > f.size {
        obj_bad(l, f, "is damaged: the load commands do not fit")
        return
    }
    mut at = 32
    mut i = 0
    while i < ncmds && l.bad == 0 {
        if at + 8 > end {
            obj_bad(l, f, "is damaged: a load command does not fit")
            return
        }
        let cmd = obj_u32(l, f, at)
        let size = obj_u32(l, f, at + 4)
        if size < 8 || at + size > end {
            obj_bad(l, f, "is damaged: a load command has a wrong size")
            return
        }
        if cmd == 0x19 && !peek {
            obj_sections(l, f, at, size)
        } else if cmd == 2 {
            obj_symtab(l, f, at, size)
        } else if cmd == 0x32 && size >= 12 {
            if obj_u32(l, f, at + 8) != 1 { obj_bad(l, f, "is made for another system than macOS") }
        }
        at += size
        i += 1
    }
}

fn obj_symtab(mut l: Link, mut f: ObjFile, at: int, size: int) {
    if size < 24 {
        obj_bad(l, f, "is damaged: the command of the symbol table is too short")
        return
    }
    f.syms = obj_u32(l, f, at + 8)
    f.nsyms = obj_u32(l, f, at + 12)
    f.texts = obj_u32(l, f, at + 16)
    f.texts_size = obj_u32(l, f, at + 20)
    if !obj_has(f, f.syms, 16 * f.nsyms) || !obj_has(f, f.texts, f.texts_size) {
        obj_bad(l, f, "is damaged: the symbol table does not fit")
        return
    }
    // A zero at the end closes every name that starts inside
    if f.nsyms > 0 {
        if f.texts_size == 0 || l.files.bytes.d[f.at + f.texts + max2(f.texts_size, 1) - 1] != 0 { obj_bad(l, f, "is damaged: the names of symbols are not closed") }
    }
}

// A name of at most 16 bytes, padded with zeros
fn obj_name16(mut l: Link, f: ObjFile, at: int) -> int {
    mut n = 0
    while n < 16 && l.files.bytes.d[f.at + at + n] != 0 { n += 1 }
    return name_of(l.names, l.files.bytes.d, f.at + at, n)
}

fn obj_sections(mut l: Link, mut f: ObjFile, at: int, size: int) {
    if size < 72 {
        obj_bad(l, f, "is damaged: a segment command is too short")
        return
    }
    let n = obj_u32(l, f, at + 64)
    if f.to.n + n > 255 || 72 + 80 * n > size {
        obj_bad(l, f, "is damaged: wrong number of sections")
        return
    }
    mut i = 0
    while i < n && l.bad == 0 {
        let p = at + 72 + 80 * i
        let addr = obj_u64(l, f, p + 32)
        let bytes = obj_u64(l, f, p + 40)
        let from = obj_u32(l, f, p + 48)
        let align = obj_u32(l, f, p + 52)
        let rel = obj_u32(l, f, p + 56)
        let nrel = obj_u32(l, f, p + 60)
        let kind = obj_u32(l, f, p + 64)
        if addr < 0 || bytes < 0 || bytes > 0xF0000000 || addr > (1 << 60) {
            obj_bad(l, f, "is damaged: a section has an impossible address or size")
        } else if align > 14 {
            obj_bad(l, f, "a section wants to be aligned to more than a page")
        } else if !link_sec_is_zero(kind) && !obj_has(f, from, bytes) {
            obj_bad(l, f, "is damaged: a section does not fit")
        } else if !obj_has(f, rel, 8 * nrel) {
            obj_bad(l, f, "is damaged: the references of a section do not fit")
        } else {
            ints_push(f.to, obj_section(l, f, obj_name16(l, f, p + 16), obj_name16(l, f, p), kind))
            ints_push(f.addr, addr)
            ints_push(f.bytes, bytes)
            ints_push(f.from, from)
            ints_push(f.align, 1 << align)
            ints_push(f.kind, kind & 255)
            ints_push(f.rel, rel)
            ints_push(f.nrel, nrel)
            // no_dead_strip; what the runtime marks so (its table of symbols) stays only if it is read
            ints_push(f.keep, b2i((kind & 0x10000000) != 0 && !f.runtime || (kind & 255) == SEC_INITS()))
        }
        i += 1
    }
}

// The section of the image that takes a section of a file
fn obj_section(mut l: Link, f: ObjFile, seg: int, name: int, flags: int) -> int {
    let tag = flags & 255
    let kind = tag + (flags & SEC_CODE())
    // Notes for debuggers and linkers. How to leave a function is among them, obj_unwind reads it
    if (flags & 0x02000000) != 0 || name_is(l.names, name, "__eh_frame") || name_is(l.names, seg, "__DWARF") || name_is(l.names, seg, "__LD") || name_is(l.names, seg, "__LLVM") {
        return link_sec_of(l, SEG_NONE(), name, SEC_PLAIN(), 0)
    }
    let known = tag <= 5 || tag == 9 || tag == 11 || tag == 12 || tag == 14 || (tag >= 17 && tag <= 19)
    if !known {
        obj_bad(l, f, "a section has a type that is not supported: ")
        put_name(l.msg, l.names, name)
        return 0
    }
    if name_is(l.names, seg, "__TEXT") && !link_sec_is_zero(tag) {
        return link_sec_of(l, SEG_CODE(), name, kind, if name_is(l.names, name, "__text") { 0 } else { 2 })
    }
    if name_is(l.names, seg, "__DATA_CONST") && !link_sec_is_zero(tag) { return link_sec_of(l, SEG_CONST(), name, kind, 2) }
    if name_is(l.names, seg, "__DATA") || name_is(l.names, seg, "__DATA_DIRTY") {
        if tag == SEC_INITS() || link_sec_is_const(l, name) { return link_sec_of(l, SEG_CONST(), name, kind, 2) }
        if link_sec_is_zero(tag) && tag != SEC_VALUES_ZERO() { return link_sec_of(l, SEG_DATA(), name, SEC_ZERO(), 5) }
        return link_sec_of(l, SEG_DATA(), name, kind, if tag >= 17 { if tag == SEC_VARS() { 2 } else { tag - 14 } } else { 1 })
    }
    obj_bad(l, f, "a section stands in a segment that is not supported: ")
    put_name(l.msg, l.names, seg)
    return 0
}

// Sections of __DATA nobody writes to after the addresses in them are known
fn link_sec_is_const(l: Link, name: int) -> bool {
    if name_is(l.names, name, "__const") || name_is(l.names, name, "__cfstring") || name_is(l.names, name, "__objc_imageinfo") { return true }
    return name_is(l.names, name, "__objc_classlist") || name_is(l.names, name, "__objc_catlist") || name_is(l.names, name, "__objc_protolist")
}

// Divides the sections. Every symbol starts a piece unless it says it does not (.alt_entry)
fn obj_pieces(mut l: Link, mut f: ObjFile) {
    l.keys.n = 0
    mut s = 0
    while s < f.to.n {
        ints_push(l.keys, s << 40)
        s += 1
    }
    mut i = 0
    while i < f.nsyms && f.apart {
        let p = f.syms + 16 * i
        let tag = l.files.bytes.d[f.at + p + 4]
        let sect = l.files.bytes.d[f.at + p + 5] - 1
        if (tag & 0xEE) == 0x0E && sect >= 0 && sect < f.to.n && (obj_u32(l, f, p + 4) & 0x02000000) == 0 {
            let off = obj_u64(l, f, p + 8) - f.addr.d[sect]
            if off > 0 && off <= f.bytes.d[sect] { ints_push(l.keys, (sect << 40) + off) }
        }
        i += 1
    }
    link_sort(l.keys, l.spare)
    f.first.n = 0
    f.count.n = 0
    f.sect.n = 0
    f.start.n = 0
    f.piece0 = l.pieces.sec.n
    i = 0
    s = 0
    while s < f.to.n {
        ints_push(f.first, f.start.n)
        while i < l.keys.n && (l.keys.d[i] >> 40) == s {
            let off = l.keys.d[i] & 0xFFFFFFFFFF
            if f.start.n == f.first.d[s] || off > f.start.d[f.start.n - 1] {
                ints_push(f.sect, s)
                ints_push(f.start, off)
            }
            i += 1
        }
        if (l.secs.kind.d[f.to.d[s]] & SEC_CODE()) != 0 && f.start.n - f.first.d[s] > 1 { obj_glue(l, f, s) }
        let end = f.start.n
        ints_push(f.count, end - f.first.d[s])
        mut k = f.first.d[s]
        while k < end {
            let off = f.start.d[k]
            obj_piece(l, f, s, off, (if k + 1 < end { f.start.d[k + 1] } else { f.bytes.d[s] }) - off)
            k += 1
        }
        s += 1
    }
}

// Assembly may refer to a label inside another piece without a word about it in the table of
// references: the assembler fills in the distance itself. Such pieces, and what stands between
// them, become one piece
fn obj_glue(mut l: Link, mut f: ObjFile, s: int) {
    let first = f.first.d[s]
    let n = f.start.n - first
    let bytes = f.at + f.from.d[s]
    // By piece: the last one it has to stay together with
    ints_fill(l.spare, n, 0)
    mut any = false
    mut own = 0
    mut at = 0
    while at + 4 <= f.bytes.d[s] {
        while own + 1 < n && f.start.d[first + own + 1] <= at { own += 1 }
        let d = link_code_distance(l, bytes + at)
        if d != 0 {
            let to = at + d
            let inside = to >= f.start.d[first + own] && (own + 1 == n || to < f.start.d[first + min2(own + 1, n - 1)])
            if !inside && to >= 0 && to < f.bytes.d[s] {
                let other = link_piece_find(f.start, first, n, to) - first
                let low = min2(own, other)
                l.spare.d[low] = max2(l.spare.d[low], max2(own, other))
                any = true
            }
        }
        at += 4
    }
    if !any { return }
    mut last = 0 - 1
    mut kept = first
    mut i = 0
    while i < n {
        if i > last {
            f.start.d[kept] = f.start.d[first + i]
            kept += 1
        }
        last = max2(last, l.spare.d[i])
        i += 1
    }
    f.start.n = kept
    f.sect.n = kept
}

fn obj_piece(mut l: Link, f: ObjFile, s: int, off: int, size: int) {
    let align = f.align.d[s]
    let src = if link_sec_is_zero(f.kind.d[s]) { 0 - 1 } else { f.at + f.from.d[s] + off }
    let phase = (f.addr.d[s] + off) & (align - 1)
    let p = link_piece_new(l, f.to.d[s], src, size, align, phase)
    if f.keep.d[s] != 0 { link_reach_piece(l, p) }
}

// Number of the piece that holds an offset of a section, counted inside the file
fn obj_piece_at(f: ObjFile, s: int, off: int) -> int { return link_piece_find(f.start, f.first.d[s], f.count.d[s], off) }

// The last of n sorted numbers from place `first` on that is not larger than x
fn link_piece_find(v: Ints, first: int, n: int, x: int) -> int {
    mut lo = first
    mut hi = first + n - 1
    while lo < hi {
        let mid = (lo + hi + 1) / 2
        if v.d[mid] <= x { lo = mid } else { hi = mid - 1 }
    }
    return lo
}

// ---- symbols --------------------------------------------------------------------------------------
fn obj_symbols(mut l: Link, mut f: ObjFile) {
    f.row.n = 0
    ints_room(f.row, f.nsyms)
    mut i = 0
    while i < f.nsyms && l.bad == 0 {
        ints_push(f.row, obj_symbol(l, f, f.syms + 16 * i))
        i += 1
    }
}

// The row of one symbol of a file
fn obj_symbol(mut l: Link, f: ObjFile, p: int) -> int {
    let text = obj_u32(l, f, p)
    let tag = l.files.bytes.d[f.at + p + 4]
    let sect = l.files.bytes.d[f.at + p + 5] - 1
    let desc = obj_u32(l, f, p + 4) >> 16
    let value = obj_u64(l, f, p + 8)
    if (tag & 0xE0) != 0 { return 0 - 1 }
    if text >= f.texts_size {
        obj_bad(l, f, "is damaged: the name of a symbol does not fit")
        return 0 - 1
    }
    let place = f.at + f.texts + text
    let what = tag & 0x0E
    if (tag & 1) == 0 {
        // Nobody looks up a local name, so it is not entered into the table
        if what == 0x0E { return link_row_new(l, 0 - 1 - place, obj_where(l, f, sect, value), obj_offset(f, sect, value), 0, f.file) }
        return link_row_new(l, 0 - 1 - place, if what == 2 { ROW_NUMBER() } else { ROW_NOWHERE() }, value, 0, f.file)
    }
    let name = name_of(l.names, l.files.bytes.d, place, obj_text_size(l, place))
    if what == 0 {
        if value == 0 { return obj_wanted(l, f, name, (desc & 0x40) != 0) }
        // Room without a value; the largest wish wins, a definition wins over all
        let align = (desc >> 8) & 15
        if value < 0 || value > 0xF0000000 || align > 14 {
            obj_bad(l, f, "is damaged: a common symbol is too large")
            return 0 - 1
        }
        let r = link_row_named(l, name, f.file)
        if l.rows.piece.d[r] == ROW_NOWHERE() {
            l.rows.piece.d[r] = ROW_COMMON()
            l.rows.off.d[r] = 0
        }
        if l.rows.piece.d[r] == ROW_COMMON() {
            l.rows.off.d[r] = max2(l.rows.off.d[r], value)
            l.rows.lib.d[r] = max2(l.rows.lib.d[r], 1 << align)
        }
        return r
    }
    if what != 0x0E && what != 2 {
        obj_bad(l, f, "has a symbol of a type that is not supported: ")
        put_name(l.msg, l.names, name)
        return 0 - 1
    }
    // Private to the files that are linked: seen here, not exported
    let r = link_row_named(l, name, f.file)
    mut flags = SYM_GLOBAL()
    if (desc & 0x80) != 0 { flags += SYM_WEAK() }
    if (tag & 0x10) != 0 { flags += SYM_HIDDEN() }
    if (desc & 0x20) != 0 && !f.runtime { flags += SYM_KEEP() }
    if what == 2 {
        link_row_define(l, r, ROW_NUMBER(), value, flags, f.file)
    } else {
        link_row_define(l, r, obj_where(l, f, sect, value), obj_offset(f, sect, value), flags, f.file)
    }
    return r
}

// Piece and offset in the piece of an address in a section
fn obj_where(mut l: Link, f: ObjFile, s: int, address: int) -> int {
    if s < 0 || s >= f.to.n {
        obj_bad(l, f, "is damaged: a symbol belongs to a section that does not exist")
        return ROW_NOWHERE()
    }
    let off = address - f.addr.d[s]
    if off < 0 || off > f.bytes.d[s] {
        obj_bad(l, f, "is damaged: a symbol lies outside of its section")
        return ROW_NOWHERE()
    }
    return f.piece0 + obj_piece_at(f, s, off)
}

fn obj_offset(f: ObjFile, s: int, address: int) -> int {
    if s < 0 || s >= f.to.n { return 0 }
    let off = address - f.addr.d[s]
    return off - f.start.d[obj_piece_at(f, s, off)]
}

// A symbol the file does not define itself
fn obj_wanted(mut l: Link, f: ObjFile, name: int, optional: bool) -> int {
    let fresh = name >= l.find.row.n || l.find.row.d[name] == 0
    mut r = link_row_named(l, name, f.file)
    if f.runtime {
        let p = l.rows.piece.d[r]
        let owner = l.rows.file.d[r]
        let foreign = p != ROW_NOWHERE() && (owner < 0 || l.files.runtime.d[max2(owner, 0)] == 0)
        if foreign { r = link_row_apart(l, name, f.file) }
        link_row_flag(l, r, SYM_SYSTEM())
    }
    if optional {
        if fresh { link_row_flag(l, r, SYM_OPTIONAL()) }
    } else {
        l.rows.flags.d[r] = l.rows.flags.d[r] & ~SYM_OPTIONAL()
    }
    return r
}

// The program or another file defines a name the runtime wants from the system: it gets a row of its own
fn link_row_apart(mut l: Link, name: int, file: int) -> int {
    mut r = l.rows.name.n - 1
    while r >= 0 {
        if l.rows.name.d[r] == name && (l.rows.flags.d[r] & SYM_SYSTEM()) != 0 { return r }
        r -= 1
    }
    return link_row_new(l, name, ROW_NOWHERE(), 0, 0, file)
}

fn link_row_define(mut l: Link, r: int, piece: int, off: int, flags: int, file: int) {
    let old = l.rows.piece.d[r]
    if old != ROW_NOWHERE() && old != ROW_COMMON() {
        if (flags & SYM_WEAK()) != 0 { return }
        if (l.rows.flags.d[r] & SYM_WEAK()) == 0 {
            if link_fail(l, "") {
                link_put_row(l.msg, l, r)
                put_str(l.msg, " is defined twice: by ")
                link_put_file(l.msg, l, l.rows.file.d[r])
                put_str(l.msg, " and by ")
                link_put_file(l.msg, l, file)
            }
            return
        }
    }
    l.rows.piece.d[r] = piece
    l.rows.off.d[r] = off
    l.rows.lib.d[r] = 0
    l.rows.file.d[r] = file
    l.rows.flags.d[r] = bor(l.rows.flags.d[r] & ~(SYM_WEAK() + SYM_OPTIONAL() + SYM_HIDDEN()), flags)
}

// Room for common symbols nobody gave a value
fn link_commons(mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        if l.rows.piece.d[r] == ROW_COMMON() {
            let sec = link_sec_named(l, SEG_DATA(), "__common", SEC_ZERO(), 5)
            l.rows.piece.d[r] = link_piece_new(l, sec, 0 - 1, l.rows.off.d[r], max2(l.rows.lib.d[r], 1), 0)
            l.rows.off.d[r] = 0
            l.rows.lib.d[r] = 0
        }
        r += 1
    }
}

// Names every linker defines: the first byte of the image, borders of sections
// (section$start$__DATA$__name, section$end$__DATA$__name)
fn link_borders(mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        let name = l.rows.name.d[r]
        if l.rows.piece.d[r] == ROW_NOWHERE() && name >= 0 {
            if name_is(l.names, name, "___dso_handle") || name_is(l.names, name, "__mh_execute_header") || name_is(l.names, name, "__mh_dylib_header") {
                l.rows.piece.d[r] = ROW_BASE()
            } else if link_name_starts(l.names, name, "section$start$") {
                l.rows.off.d[r] = link_sec_bordered(l, name, 14)
                l.rows.piece.d[r] = ROW_FIRST()
            } else if link_name_starts(l.names, name, "section$end$") {
                l.rows.off.d[r] = link_sec_bordered(l, name, 12)
                l.rows.piece.d[r] = ROW_LAST()
            }
        }
        r += 1
    }
}

// Calls of methods in Objective-C: clang refers to _objc_msgSend$NAME and leaves it to the linker to
// make this routine, which loads the selector and goes on to objc_msgSend. When the program starts,
// the system replaces the addresses of names in __objc_selrefs by those of the selectors
fn link_selectors(mut l: Link) {
    let rows = l.rows.name.n
    mut r = 0
    while r < rows && l.bad == 0 {
        let name = l.rows.name.d[r]
        if name >= 0 && l.rows.piece.d[r] == ROW_NOWHERE() {
            if link_name_starts(l.names, name, "_objc_msgSend$") { link_selector(l, r) }
        }
        r += 1
    }
}

fn link_selector(mut l: Link, r: int) {
    let name = l.rows.name.d[r]
    let size = l.names.size.d[name] - 14
    let send_name = name_of_str(l.names, "_objc_msgSend")
    let send = link_row_named(l, send_name, l.rows.file.d[r])
    let text = l.files.bytes.n
    put_slice(l.files.bytes, l.names.text.d, l.names.start.d[name] + 14, size)
    put(l.files.bytes, 0)
    let texts = link_sec_named(l, SEG_CODE(), "__objc_methname", SEC_TEXTS(), 2)
    let method = link_piece_new(l, texts, text, size + 1, 1, 0)
    let cells = link_sec_named(l, SEG_DATA(), "__objc_selrefs", SEC_POINTERS(), 1)
    let cell = link_piece_new(l, cells, l.files.bytes.n, 8, 8, 0)
    put_u64(l.files.bytes, 0)
    link_ref_add(l, cell, 0, R_ABS(), 0 - 1 - method)
    let codes = link_sec_named(l, SEG_CODE(), "__objc_stubs", SEC_CODE(), 2)
    let code = link_piece_new(l, codes, l.files.bytes.n, 20, 4, 0)
    put_u32(l.files.bytes, 0x90000001)          // adrp x1, page of the cell
    put_u32(l.files.bytes, 0xF9400021)          // ldr x1, [x1, its low bits]
    put_u32(l.files.bytes, 0x90000010)          // adrp x16, page of the address of objc_msgSend
    put_u32(l.files.bytes, 0xF9400210)          // ldr x16, [x16, its low bits]
    put_u32(l.files.bytes, 0xD61F0200)          // br x16
    link_ref_add(l, code, 0, R_PAGE(), 0 - 1 - cell)
    link_ref_add(l, code, 4, R_LOW(), 0 - 1 - cell)
    link_ref_add(l, code, 8, R_GOTPAGE(), send)
    link_ref_add(l, code, 12, R_GOTLOW(), send)
    link_row_define(l, r, code, 0, SYM_GLOBAL() + SYM_HIDDEN(), l.rows.file.d[r])
}

// Adds a reference to the newest piece; the references of a piece stand together
fn link_ref_add(mut l: Link, piece: int, at: int, kind: int, to: int) {
    if l.pieces.nref.d[piece] == 0 { l.pieces.ref.d[piece] = l.refs.at.n }
    l.pieces.nref.d[piece] += 1
    ints_push(l.refs.at, at)
    ints_push(l.refs.kind, kind)
    ints_push(l.refs.to, to)
    ints_push(l.refs.add, 0)
    ints_push(l.refs.minus, 0 - 1)
}

fn link_name_starts(t: Names, id: int, s: str) -> bool {
    let n = len(s)
    if t.size.d[id] < n { return false }
    let at = t.start.d[id]
    mut i = 0
    while i < n {
        if t.text.d[at + i] != s[i] { return false }
        i += 1
    }
    return true
}

// The section a border is asked for: SEGMENT$SECTION from place `skip` of the name. One that
// does not exist is made: both borders of an empty section are the same place
fn link_sec_bordered(mut l: Link, name: int, skip: int) -> int {
    let at = l.names.start.d[name]
    let n = l.names.size.d[name]
    mut p = skip
    while p < n && l.names.text.d[at + p] != 36 { p += 1 }
    l.text.n = 0
    if p + 1 < n { put_slice(l.text, l.names.text.d, at + p + 1, n - p - 1) }
    let wanted = name_of(l.names, l.text.d, 0, l.text.n)
    let code = l.names.text.d[at + min2(skip + 2, n - 1)] == 84       // __TEXT
    mut s = 0
    while s < l.secs.seg.n {
        if l.secs.name.d[s] == wanted && (l.secs.seg.d[s] == SEG_CODE()) == code { return s }
        s += 1
    }
    return link_sec_new(l, if code { SEG_CODE() } else { SEG_DATA() }, wanted, SEC_PLAIN(), if code { 2 } else { 1 })
}

// ---- references of object files ----------------------------------------------------------------------
// Kinds of relocations of arm64: 0 UNSIGNED, 1 SUBTRACTOR, 2 BRANCH26, 3 PAGE21, 4 PAGEOFF12,
// 5 GOT_LOAD_PAGE21, 6 GOT_LOAD_PAGEOFF12, 7 POINTER_TO_GOT, 8 TLVP_LOAD_PAGE21,
// 9 TLVP_LOAD_PAGEOFF12, 10 ADDEND
fn obj_refs(mut l: Link, mut f: ObjFile, s: int) {
    f.r_at.n = 0
    f.r_kind.n = 0
    f.r_to.n = 0
    f.r_add.n = 0
    f.r_minus.n = 0
    mut add = 0                         // from ADDEND, for the entry that follows
    mut minus = 0 - 1                   // from SUBTRACTOR
    mut place = 0 - 1                   // both belong to the same place
    mut i = 0
    while i < f.nrel.d[s] {
        let p = f.rel.d[s] + 8 * i
        let at = obj_u32(l, f, p)
        let word = obj_u32(l, f, p + 4)
        let tag = word >> 28
        let bytes = 1 << ((word >> 25) & 3)
        if at > f.bytes.d[s] - bytes || (place >= 0 && at != place) || link_sec_is_zero(f.kind.d[s]) {
            obj_bad(l, f, "is damaged: a reference lies outside of its section")
            return
        }
        let num = word & 0xFFFFFF
        let named = (word & 0x08000000) != 0
        if named && num >= f.nsyms && tag != 10 {
            obj_bad(l, f, "is damaged: a reference to a symbol that does not exist")
            return
        }
        if tag == 10 && place < 0 {
            add = if num >= 0x800000 { num - 0x1000000 } else { num }
            place = at
        } else if tag == 1 && place < 0 && named && bytes >= 4 {
            minus = f.row.d[num]
            place = at
        } else {
            obj_ref(l, f, s, at, word, add, minus)
            add = 0
            minus = 0 - 1
            place = 0 - 1
        }
        if l.bad != 0 { return }
        i += 1
    }
    if place >= 0 { obj_bad(l, f, "is damaged: half of a reference is missing") }
    if l.bad == 0 { obj_refs_store(l, f, s) }
}

// Kind of a reference, 0 = not supported. The length is the number of bytes as a power of two
fn obj_ref_kind(tag: int, length: int, minus: bool) -> int {
    if tag == 0 && minus { return if length == 3 { R_DIFF() } else { R_DIFF32() } }
    if minus { return 0 }
    if tag == 0 && length == 3 { return R_ABS() }
    if tag == 7 { return if length == 3 { R_CELL() } else { R_CELLREL() } }
    if length != 2 { return 0 }
    if tag == 2 { return R_CALL() }
    if tag == 3 { return R_PAGE() }
    if tag == 4 { return R_LOW() }
    // The descriptor of a thread variable is found like the address of a symbol
    if tag == 5 || tag == 8 { return R_GOTPAGE() }
    if tag == 6 || tag == 9 { return R_GOTLOW() }
    return 0
}

// One reference: kind, target and what is added to it
fn obj_ref(mut l: Link, mut f: ObjFile, s: int, at: int, word: int, extra: int, minus: int) {
    let length = (word >> 25) & 3
    let num = word & 0xFFFFFF
    let named = (word & 0x08000000) != 0
    mut kind = if length >= 2 { obj_ref_kind(word >> 28, length, minus >= 0) } else { 0 }
    if kind == 0 || (!named && kind != R_ABS()) || (extra != 0 && kind != R_CALL() && kind != R_PAGE() && kind != R_LOW()) {
        obj_bad(l, f, "has a reference of a type that is not supported: ")
        put_int(l.msg, word >> 28)
        return
    }
    mut add = extra
    if kind == R_ABS() || kind == R_DIFF() || kind == R_DIFF32() {
        let inside = f.at + f.from.d[s] + at
        let low = get_u32(l.files.bytes, inside)
        add = if length == 3 { get_u64(l.files.bytes, inside) } else if low >= 0x80000000 { low - 0x100000000 } else { low }
    }
    mut to = 0 - 1
    mut t = 0 - 1                       // section of a target that is found by its address
    mut off = 0
    if named {
        to = f.row.d[num]
        if to < 0 {
            obj_bad(l, f, "is damaged: a reference to a symbol of the debugger")
            return
        }
        // A name and a distance may lead out of a literal into the next one
        let k = l.rows.piece.d[to] - f.piece0
        if add != 0 && k >= 0 && kind != R_DIFF() && kind != R_DIFF32() {
            if obj_is_literal(f.kind.d[f.sect.d[k]]) {
                t = f.sect.d[k]
                off = f.start.d[k] + l.rows.off.d[to] + add
            }
        }
    } else {
        t = num - 1
        if t < 0 || t >= f.to.n {
            obj_bad(l, f, "is damaged: a reference to a section that does not exist")
            return
        }
        off = add - f.addr.d[t]
    }
    if t >= 0 {
        if off < 0 || off > f.bytes.d[t] {
            obj_bad(l, f, "is damaged: a reference leads out of its section")
            return
        }
        let k = obj_piece_at(f, t, off)
        to = 0 - 1 - (f.piece0 + k)
        add = off - f.start.d[k]
    }
    let p = if to < 0 { 0 - 1 - to } else { l.rows.piece.d[to] }
    if p >= 0 {
        if l.secs.seg.d[l.pieces.sec.d[p]] == SEG_NONE() {
            obj_bad(l, f, "has a reference to a section that is not linked: ")
            put_name(l.msg, l.names, l.secs.name.d[l.pieces.sec.d[p]])
            return
        }
    }
    if kind == R_ABS() && obj_is_value(l, f, p) { kind = R_VAROFF() }
    ints_push(f.r_at, at)
    ints_push(f.r_kind, kind)
    ints_push(f.r_to, to)
    ints_push(f.r_add, add)
    ints_push(f.r_minus, minus)
}

fn obj_is_literal(kind: int) -> bool { return (kind >= 2 && kind <= 4) || kind == 14 }

// Does a reference lead to the first value of a thread variable? The descriptor wants its offset
fn obj_is_value(l: Link, f: ObjFile, p: int) -> bool {
    if p < f.piece0 { return false }
    let kind = f.kind.d[f.sect.d[p - f.piece0]]
    return kind == SEC_VALUES() || kind == SEC_VALUES_ZERO()
}

// Appends the references of a section in the order of their places, so that those of a piece stand together
fn obj_refs_store(mut l: Link, f: ObjFile, s: int) {
    link_order(l, f.r_at)
    mut k = f.first.d[s]
    let last = k + f.count.d[s] - 1
    l.pieces.ref.d[f.piece0 + k] = l.refs.at.n
    mut i = 0
    while i < l.keys.n {
        let r = l.keys.d[i] & 0xFFFFFFFF
        let at = f.r_at.d[r]
        let kind = f.r_kind.d[r]
        while k < last && f.start.d[k + 1] <= at {
            k += 1
            l.pieces.ref.d[f.piece0 + k] = l.refs.at.n
        }
        let wide = kind == R_ABS() || kind == R_DIFF() || kind == R_CELL() || kind == R_VAROFF() || kind == R_HERE()
        if at - f.start.d[k] + (if wide { 8 } else { 4 }) > l.pieces.size.d[f.piece0 + k] {
            obj_bad(l, f, "is damaged: a symbol starts in the middle of a reference")
            return
        }
        ints_push(l.refs.at, at - f.start.d[k])
        ints_push(l.refs.kind, kind)
        ints_push(l.refs.to, f.r_to.d[r])
        ints_push(l.refs.add, f.r_add.d[r])
        ints_push(l.refs.minus, f.r_minus.d[r])
        l.pieces.nref.d[f.piece0 + k] += 1
        i += 1
    }
}

// ---- exceptions: how to leave the functions of an object file ---------------------------------------------
// The section __LD,__compact_unwind has 32 bytes for a function: its address, its size and a code of
// 32 bits, the addresses of the routine and of the tables for exceptions
fn obj_unwind(mut l: Link, mut f: ObjFile, s: int) {
    let first = l.unwind.piece.n
    let n = f.bytes.d[s] / 32
    if link_sec_is_zero(f.kind.d[s]) { return }
    mut i = 0
    while i < n {
        let p = f.from.d[s] + 32 * i
        let code = obj_u32(l, f, p + 12)
        ints_push(l.unwind.piece, 0 - 1)
        ints_push(l.unwind.off, 0)
        ints_push(l.unwind.size, obj_u32(l, f, p + 8))
        // Kind 3 refers to a section that is left out
        ints_push(l.unwind.code, if (code & 0x0F000000) == 0x03000000 { 0 } else { code & 0x0FFFFFFF })
        ints_push(l.unwind.who, 0 - 1)
        ints_push(l.unwind.table, 0 - 1)
        ints_push(l.unwind.table_off, 0)
        ints_push(l.unwind.done, 0)
        i += 1
    }
    i = 0
    while i < f.nrel.d[s] && l.bad == 0 {
        let p = f.rel.d[s] + 8 * i
        obj_unwind_ref(l, f, s, first, obj_u32(l, f, p), obj_u32(l, f, p + 4))
        i += 1
    }
    i = first
    while i < l.unwind.piece.n && l.bad == 0 {
        if l.unwind.piece.d[i] < 0 { obj_bad(l, f, "is damaged: a row for exceptions belongs to no function") }
        i += 1
    }
}

// One address in a row
fn obj_unwind_ref(mut l: Link, f: ObjFile, s: int, first: int, at: int, word: int) {
    let k = first + at / 32
    let field = at & 31
    let num = word & 0xFFFFFF
    let named = (word & 0x08000000) != 0
    // Only an address of eight bytes can stand there
    if (word & 0xF7000000) != 0x06000000 || at + 8 > f.bytes.d[s] / 32 * 32 || (named && num >= f.nsyms) || (!named && (num == 0 || num > f.to.n)) {
        obj_bad(l, f, "is damaged: a wrong reference in a row for exceptions")
        return
    }
    if field == 16 {
        if named { l.unwind.who.d[k] = f.row.d[num] }
        if !named || l.unwind.who.d[k] < 0 { obj_bad(l, f, "is damaged: a routine for exceptions without a name") }
        return
    }
    // A function may give way to one with the same name in another file, which has its own row
    // there: the address is looked up in this file
    mut address = obj_u64(l, f, f.from.d[s] + at)
    mut sect = num - 1
    if named {
        sect = l.files.bytes.d[f.at + f.syms + 16 * num + 5] - 1
        address += obj_u64(l, f, f.syms + 16 * num + 8)
    }
    let piece = obj_where(l, f, sect, address)
    if l.bad != 0 { return }
    if field == 0 {
        l.unwind.piece.d[k] = piece
        l.unwind.off.d[k] = obj_offset(f, sect, address)
    } else if field == 24 {
        l.unwind.table.d[k] = piece
        l.unwind.table_off.d[k] = obj_offset(f, sect, address)
    } else {
        obj_bad(l, f, "is damaged: a wrong reference in a row for exceptions")
    }
}

// ---- references of object files in the image ----------------------------------------------------------------
fn link_refs(mut l: Link) {
    mut p = 0
    while p < l.pieces.sec.n && l.bad == 0 {
        if l.pieces.live.d[p] != 0 {
            mut i = l.pieces.ref.d[p]
            let end = i + l.pieces.nref.d[p]
            while i < end {
                link_ref_apply(l, l.pieces.at.d[p] + l.refs.at.d[i], i)
                i += 1
            }
        }
        p += 1
    }
}

fn link_ref_apply(mut l: Link, at: int, i: int) {
    let kind = l.refs.kind.d[i]
    let to = l.refs.to.d[i]
    let add = l.refs.add.d[i]
    let place = if to < 0 { l.pieces.at.d[0 - 1 - to] } else { link_row_place(l, to) }
    if kind == R_CALL() {
        link_ref_branch(l, at, (if to < 0 { place } else { link_row_branch(l, to) }) + add)
    } else if kind == R_PAGE() {
        link_ref_page(l, at, place + add)
    } else if kind == R_LOW() {
        link_ref_low(l, at, place + add)
    } else if kind == R_GOTPAGE() {
        link_ref_page(l, at, if place == LINK_NO_PLACE() { link_cell_place(l, to) } else { place })
    } else if kind == R_GOTLOW() {
        if place == LINK_NO_PLACE() { link_ref_low(l, at, link_cell_place(l, to)) } else { link_ref_low_direct(l, at, place) }
    } else if kind == R_ABS() {
        if to < 0 { link_fix_place(l, at, place + add) } else { link_fix_row(l, at, to, add) }
    } else if kind == R_CELL() {
        link_fix_place(l, at, link_cell_place(l, to))
    } else if kind == R_CELLREL() {
        set_u32(l.out, at, link_cell_place(l, to) - at)
    } else if kind == R_VAROFF() {
        set_u64(l.out, at, place + add - link_values(l))
    } else if kind >= R_HERE() {
        elf_ref_apply(l, at, i, place)
    } else {
        link_ref_distance(l, at, kind, place, link_row_place(l, l.refs.minus.d[i]), add)
    }
}

fn link_ref_distance(mut l: Link, at: int, kind: int, to: int, from: int, add: int) {
    if to == LINK_NO_PLACE() || from == LINK_NO_PLACE() {
        link_fail(l, "a distance to a symbol outside of the image is asked for")
        return
    }
    let d = to - from + add
    if kind == R_DIFF() { set_u64(l.out, at, d) } else { set_u32(l.out, at, d) }
}

// Start of the first values of thread variables
fn link_values(l: Link) -> int {
    mut at = LINK_NO_PLACE()
    mut s = 0
    while s < l.secs.seg.n {
        let kind = l.secs.kind.d[s] & 255
        if (kind == SEC_VALUES() || kind == SEC_VALUES_ZERO()) && l.secs.size.d[s] > 0 { at = min2(at, l.secs.at.d[s]) }
        s += 1
    }
    return at
}

// ---- libraries -----------------------------------------------------------------------------------------------
// A place in l.files that is read number by number; bad = the end was passed
struct LinkCursor { p: int, end: int, bad: bool }

fn cursor_byte(l: Link, mut c: LinkCursor) -> int {
    if c.p >= c.end || c.p < 0 {
        c.bad = true
        return 0
    }
    c.p += 1
    return l.files.bytes.d[c.p - 1]
}

// Seven bits per byte, the lowest first
fn cursor_uleb(l: Link, mut c: LinkCursor) -> int {
    mut v = 0
    mut shift = 0
    while shift < 63 {
        let b = cursor_byte(l, c)
        v += (b & 127) << shift
        if b < 128 { return v }
        shift += 7
    }
    c.bad = true
    return 0
}

// Does the list of exports of a library contain a name? The list is a tree whose edges are parts of names
fn cursor_trie_has(l: Link, start: int, size: int, name: int) -> bool {
    let text = l.names.start.d[name]
    let n = l.names.size.d[name]
    mut c = LinkCursor { p: start, end: start + size, bad: false }
    mut done = 0
    while !c.bad {
        let info = cursor_uleb(l, c)
        if done == n { return info > 0 && !c.bad }
        c.p += info
        mut children = cursor_byte(l, c)
        mut found = false
        while children > 0 && !found && !c.bad {
            // The edge: does the name go on like this?
            mut k = done
            mut same = true
            mut b = cursor_byte(l, c)
            while b != 0 && !c.bad {
                if k >= n { same = false } else if l.names.text.d[text + k] != b { same = false }
                k += 1
                b = cursor_byte(l, c)
            }
            let to = cursor_uleb(l, c)
            if same && k > done {
                if to >= size { return false }
                found = true
                done = k
                c.p = start + to
            }
            children -= 1
        }
        if !found { return false }
    }
    return false
}

// Reads the load commands of a library at a place of l.files and enters it. path is what dlopen
// understands, handle 0 = it lies on the disk and its own list of exports is used
fn link_lib_enter(mut l: Link, at: int, size: int, path: int, handle: int) -> bool {
    let end = at + size
    if size < 32 { return false }
    if get_u32(l.files.bytes, at) != 0xFEEDFACF || get_u32(l.files.bytes, at + 4) != MACH_CPU() || get_u32(l.files.bytes, at + 12) != 6 { return false }
    let ncmds = get_u32(l.files.bytes, at + 16)
    let last = at + 32 + get_u32(l.files.bytes, at + 20)
    if last > end { return false }
    mut name = 0
    mut version = 0
    mut compat = 0
    mut trie = 0
    mut trie_size = 0
    mut p = at + 32
    mut i = 0
    while i < ncmds && p + 8 <= last {
        let cmd = get_u32(l.files.bytes, p)
        let n = get_u32(l.files.bytes, p + 4)
        if n < 8 || p + n > last { return false }
        if cmd == 13 && n > 24 {
            let from = get_u32(l.files.bytes, p + 8)
            version = get_u32(l.files.bytes, p + 16)
            compat = get_u32(l.files.bytes, p + 20)
            mut k = min2(from, n)
            while k < n && l.files.bytes.d[p + k] != 0 { k += 1 }
            if from < n { name = name_of(l.names, l.files.bytes.d, p + from, k - from) }
        } else if cmd == 0x80000033 && n >= 16 {
            trie = get_u32(l.files.bytes, p + 8)
            trie_size = get_u32(l.files.bytes, p + 12)
        } else if (cmd == 0x22 || cmd == 0x80000022) && n >= 48 {
            trie = get_u32(l.files.bytes, p + 40)
            trie_size = get_u32(l.files.bytes, p + 44)
        }
        p += n
        i += 1
    }
    if name == 0 || trie + trie_size > size && handle == 0 { return false }
    link_lib_new(l, name, path, handle, if handle == 0 { at + trie } else { 0 - 1 }, trie_size, version, compat)
    return true
}

// Appends the bytes of a file to l.files; the number of bytes, -1 = it cannot be read
fn link_file_append(mut h: Host, mut l: Link, path: Bytes) -> int {
    let at = l.files.bytes.n
    let fd = host_c(h, "open", host_addr(path.d), 0, 0, 0) & 0xFFFFFFFF
    if fd >= 0x80000000 { return 0 - 1 }
    while true {
        bytes_room(l.files.bytes, 65536)
        let k = io_read(fd, l.files.bytes.d, l.files.bytes.n, 65536)
        if k <= 0 { break }
        l.files.bytes.n += k
    }
    io_close(fd)
    return l.files.bytes.n - at
}

// Appends the header and the load commands of an image of this process to l.files
fn link_header_append(mut l: Link, header: int) {
    l.sys.v[0] = host_addr_i(l.sys.v) + 32
    l.sys.v[1] = header
    l.sys.v[2] = 32
    host_copy(l.sys.v)
    let n = 32 + (l.sys.v[6] >> 32)
    bytes_room(l.files.bytes, n)
    l.sys.v[0] = host_addr(l.files.bytes.d) + l.files.bytes.n
    l.sys.v[1] = header
    l.sys.v[2] = n
    host_copy(l.sys.v)
    l.files.bytes.n += n
}

// Enters a library of the system. These are not on the disk but in the cache of the dynamic
// linker, which knows their names and versions. Nothing else is opened here: a library runs
// code when it is opened
fn link_lib_system(mut h: Host, mut l: Link, path: Bytes) -> bool {
    let text = host_addr(path.d)
    if (host_c(h, "_dyld_shared_cache_contains_path", text, 0, 0, 0) & 255) != 1 { return false }
    let handle = host_at(h, l.sys.dlopen, text, 0x101, 0, 0, 0, 0)
    if handle == 0 { return false }
    // The path may be another name of the library; the image with the same handle knows the true one
    mut i = host_c(h, "_dyld_image_count", 0, 0, 0, 0) & 0xFFFFFFFF
    while i > 0 {
        i -= 1
        let name = host_c(h, "_dyld_get_image_name", i, 0, 0, 0)
        // RTLD_LAZY + RTLD_NOLOAD + RTLD_FIRST
        if name != 0 && host_at(h, l.sys.dlopen, name, 0x111, 0, 0, 0, 0) == handle {
            let at = l.files.bytes.n
            link_header_append(l, host_c(h, "_dyld_get_image_header", i, 0, 0, 0))
            let id = name_of(l.names, path.d, 0, path.n)
            return link_lib_enter(l, at, l.files.bytes.n - at, id, handle)
        }
    }
    return false
}

fn link_lib_try(mut h: Host, mut l: Link, mut path: Bytes) -> bool {
    put(path, 0)
    path.n -= 1
    let at = l.files.bytes.n
    let size = link_file_append(h, l, path)
    if size < 0 { return link_lib_system(h, l, path) }
    mut c = LinkCursor { p: at, end: at + size, bad: false }
    mach_fat_slice(l, c)
    let id = name_of(l.names, path.d, 0, path.n)
    return link_lib_enter(l, c.p, c.end - c.p, id, 0)
}

// A file for several processors: narrows c to the part for this one. Its numbers are big endian
fn mach_fat_slice(l: Link, mut c: LinkCursor) {
    let at = c.p
    let size = c.end - at
    if size < 8 { return }
    if mach_get_big(l, at) != 0xCAFEBABE { return }
    let n = mach_get_big(l, at + 4)
    mut i = 0
    while i < n && 28 + 20 * i <= size {
        let p = at + 8 + 20 * i
        let from = mach_get_big(l, p + 8)
        let bytes = mach_get_big(l, p + 12)
        if mach_get_big(l, p) == MACH_CPU() && from + bytes <= size {
            c.p = at + from
            c.end = at + from + bytes
            return
        }
        i += 1
    }
}

fn mach_get_big(l: Link, at: int) -> int {
    return (l.files.bytes.d[at] << 24) + (l.files.bytes.d[at + 1] << 16) + (l.files.bytes.d[at + 2] << 8) + l.files.bytes.d[at + 3]
}

fn link_text_ends(b: Bytes, s: str) -> bool {
    let n = len(s)
    if b.n < n { return false }
    for i in irange(0, n) {
        if b.d[b.n - n + i] != s[i] { return false }
    }
    return true
}

// Adds a library: a path, or a name alone. "Metal.framework" and "libz.dylib" are looked for where
// the system keeps them, "z" is /usr/lib/libz.dylib or a framework. Symbols are bound to the first
// library that exports them, the system comes last
fn link_library(mut h: Host, mut l: Link, path: str) -> bool {
    if l.opts.linux { return elf_library(h, l, path) }
    mut b = bytes_new(len(path) + 64)
    put_str(b, path)
    mut cut = 0                         // behind the last slash
    for i in irange(0, b.n) {
        if b.d[i] == 47 { cut = i + 1 }
    }
    mut leaf = bytes_new(b.n)
    put_slice(leaf, b.d, cut, b.n - cut)
    let framework = link_text_ends(leaf, ".framework")
    if framework { leaf.n -= 10 }
    mut good = false
    if framework {
        mut t = bytes_new(b.n + 64)
        if cut == 0 { put_str(t, "/System/Library/Frameworks/") }
        put_slice(t, b.d, 0, b.n)
        put(t, 47)
        put_slice(t, leaf.d, 0, leaf.n)
        good = link_lib_try(h, l, t)
    } else if cut > 0 {
        good = link_lib_try(h, l, b)
    } else if link_text_ends(b, ".dylib") {
        mut t = bytes_new(b.n + 64)
        put_str(t, "/usr/lib/")
        put_slice(t, b.d, 0, b.n)
        good = link_lib_try(h, l, t)
    } else {
        mut t = bytes_new(b.n + 64)
        put_str(t, "/usr/lib/lib")
        put_slice(t, b.d, 0, b.n)
        put_str(t, ".dylib")
        good = link_lib_try(h, l, t)
        if !good {
            t.n = 0
            put_str(t, "/System/Library/Frameworks/")
            put_slice(t, b.d, 0, b.n)
            put_str(t, ".framework/")
            put_slice(t, b.d, 0, b.n)
            good = link_lib_try(h, l, t)
        }
    }
    if !good {
        if link_fail(l, "there is no library ") {
            put_str(l.msg, path)
            put_str(l.msg, " for this processor")
        }
    }
    return good
}

fn link_lib_exports(mut h: Host, mut l: Link, lib: int, name: int) -> bool {
    if l.libs.trie.d[lib] >= 0 { return cursor_trie_has(l, l.libs.trie.d[lib], l.libs.trie_size.d[lib], name) }
    let from = l.names.start.d[name]
    let size = l.names.size.d[name]
    // dlsym puts the underscore in front itself
    if size < 2 || l.names.text.d[from] != 95 { return false }
    l.text.n = 0
    put_slice(l.text, l.names.text.d, from + 1, size - 1)
    put(l.text, 0)
    return host_at(h, l.sys.dlsym, l.libs.handle.d[lib], host_addr(l.text.d), 0, 0, 0, 0) != 0
}

// Finds the library of every symbol nobody defines: rows.lib = its number + 1
fn link_imports(mut h: Host, mut l: Link) {
    let n = l.libs.name.n
    mut r = 0
    while r < l.rows.name.n {
        let f = l.rows.flags.d[r]
        if (f & SYM_USED()) != 0 && l.rows.piece.d[r] == ROW_NOWHERE() && l.rows.lib.d[r] == 0 {
            // Number 0 is the system: first for the runtime, last for everybody else
            mut i = if (f & SYM_SYSTEM()) != 0 { 0 } else { 1 }
            let end = i + n
            while i < end && l.rows.name.d[r] >= 0 {
                if link_lib_exports(h, l, i % n, l.rows.name.d[r]) {
                    l.rows.lib.d[r] = i % n + 1
                    break
                }
                i += 1
            }
            if l.rows.lib.d[r] == 0 && (f & SYM_OPTIONAL()) == 0 { link_missing(l, r) }
        }
        r += 1
    }
}

// ---- programs and libraries on the disk ------------------------------------------------------------------------
// Offsets in the file are equal to places in the image up to the end of the data; tables for the
// dynamic linker, the debugger and the kernel follow in the segment __LINKEDIT
struct MachFile {
    head: Bytes, ncmds: int,            // header and load commands
    link_at: int, link_vm: int,         // __LINKEDIT in the file and in memory
    fix_at: int, fix_n: int,            // addresses to fill in at the start
    trie_at: int, trie_n: int,          // exported symbols
    funs_at: int, funs_n: int,          // where functions start
    syms_at: int, nlocal: int, nout: int, nundef: int,
    cells_at: int, ncells: int,         // symbols of the cells and jumps
    texts: Bytes, texts_at: int, texts_n: int,
    sign_at: int, sign_n: int,
    uuid: int,                          // place of the identity of the file in its header
    start: int,                         // place of the first instruction
    imports: Ints, adds: Ints,          // rows of libraries whose addresses are filled in
    order: Ints, sym: Ints              // rows in the table of symbols; row to number there
}

fn mach_new() -> MachFile {
    return MachFile {
        head: bytes_new(4096), ncmds: 0, link_at: 0, link_vm: 0, fix_at: 0, fix_n: 0, trie_at: 0, trie_n: 0, funs_at: 0, funs_n: 0,
        syms_at: 0, nlocal: 0, nout: 0, nundef: 0, cells_at: 0, ncells: 0, texts: bytes_new(4096), texts_at: 0, texts_n: 0, sign_at: 0, sign_n: 0,
        uuid: 0, start: 0, imports: ints_new(64), adds: ints_new(64), order: ints_new(64), sym: ints_new(64)
    }
}

fn mach_base(l: Link) -> int { return if l.opts.dylib { 0 } else { 0x100000000 } }

fn mach_log2(x: int) -> int {
    mut n = 0
    while (1 << n) < x { n += 1 }
    return n
}

// ---- header and load commands ----
fn mach_put_u16(mut b: Bytes, v: int) {
    put(b, v)
    put(b, v >> 8)
}

fn mach_put_cmd(mut x: MachFile, cmd: int, size: int) {
    put_u32(x.head, cmd)
    put_u32(x.head, size)
    x.ncmds += 1
}

fn mach_put_name16(mut b: Bytes, name: str) {
    put_str(b, name)
    for i in irange(len(name), 16) { put(b, 0) }
}

// A command that names a part of __LINKEDIT
fn mach_put_part(mut x: MachFile, cmd: int, at: int, size: int) {
    mach_put_cmd(x, cmd, 16)
    put_u32(x.head, at)
    put_u32(x.head, size)
}

// A command that ends with a text: head bytes in front of it are written by the caller
fn mach_put_text(mut x: MachFile, l: Link, name: int, padded: int) {
    let from = x.head.n
    put_name(x.head, l.names, name)
    while x.head.n - from < padded { put(x.head, 0) }
}

fn mach_seg_there(l: Link, seg: int) -> bool { return l.segs.end.d[seg] > l.segs.at.d[seg] }

fn mach_segment(mut l: Link, mut x: MachFile, seg: int) {
    mut n = 0
    mut i = 0
    while i < l.segs.order.n {
        if l.secs.seg.d[l.segs.order.d[i]] == seg { n += 1 }
        i += 1
    }
    let at = l.segs.at.d[seg]
    mach_put_cmd(x, 0x19, 72 + 80 * n)
    mach_put_name16(x.head, if seg == SEG_CODE() { "__TEXT" } else if seg == SEG_CONST() { "__DATA_CONST" } else { "__DATA" })
    put_u64(x.head, mach_base(l) + at)
    put_u64(x.head, link_align(l.segs.end.d[seg], l.page) - at)
    put_u64(x.head, at)
    put_u64(x.head, link_align(l.segs.fill.d[seg], l.page) - at)
    let rights = if seg == SEG_CODE() { 5 } else { 3 }
    put_u32(x.head, rights)
    put_u32(x.head, rights)
    put_u32(x.head, n)
    put_u32(x.head, if seg == SEG_CONST() { 16 } else { 0 })        // read only after the addresses are filled in
    i = 0
    while i < l.segs.order.n {
        let s = l.segs.order.d[i]
        if l.secs.seg.d[s] == seg {
            let from = x.head.n
            put_name(x.head, l.names, l.secs.name.d[s])
            while x.head.n < from + 16 { put(x.head, 0) }
            mach_put_name16(x.head, if seg == SEG_CODE() { "__TEXT" } else if seg == SEG_CONST() { "__DATA_CONST" } else { "__DATA" })
            let kind = l.secs.kind.d[s] & 255
            put_u64(x.head, mach_base(l) + l.secs.at.d[s])
            put_u64(x.head, l.secs.size.d[s])
            put_u32(x.head, if link_sec_is_zero(kind) { 0 } else { l.secs.at.d[s] })
            put_u32(x.head, mach_log2(l.secs.align.d[s]))
            put_u64(x.head, 0)
            put_u32(x.head, l.secs.kind.d[s])
            // Cells and jumps know their symbols through a table: jumps first
            put_u32(x.head, if kind == SEC_CELLS() { l.stubs.n } else { 0 })
            put_u32(x.head, if kind == SEC_STUBS() { LINK_STUB_BYTES() } else { 0 })
            put_u32(x.head, 0)
        }
        i += 1
    }
}

fn mach_plain_segment(mut x: MachFile, name: str, vm: int, vm_size: int, at: int, size: int, rights: int) {
    mach_put_cmd(x, 0x19, 72)
    mach_put_name16(x.head, name)
    put_u64(x.head, vm)
    put_u64(x.head, vm_size)
    put_u64(x.head, at)
    put_u64(x.head, size)
    put_u32(x.head, rights)
    put_u32(x.head, rights)
    put_u64(x.head, 0)
}

fn mach_library(mut l: Link, mut x: MachFile, cmd: int, name: int, version: int, compat: int) {
    let n = link_align(l.names.size.d[name] + 1, 8)
    mach_put_cmd(x, cmd, 24 + n)
    put_u32(x.head, 24)
    put_u32(x.head, 2)
    put_u32(x.head, version)
    put_u32(x.head, compat)
    mach_put_text(x, l, name, n)
}

// Written twice: the first time only its length matters
fn mach_head(mut l: Link, mut x: MachFile) {
    let base = mach_base(l)
    let dylib = l.opts.dylib
    x.head.n = 0
    x.ncmds = 0
    for i in irange(0, 4) { put_u64(x.head, 0) }
    if !dylib { mach_plain_segment(x, "__PAGEZERO", 0, base, 0, 0, 0) }
    mach_segment(l, x, SEG_CODE())
    if mach_seg_there(l, SEG_CONST()) { mach_segment(l, x, SEG_CONST()) }
    if mach_seg_there(l, SEG_DATA()) { mach_segment(l, x, SEG_DATA()) }
    let link_size = x.sign_at + x.sign_n - x.link_at
    mach_plain_segment(x, "__LINKEDIT", base + x.link_vm, link_align(link_size, l.page), x.link_at, link_size, 1)
    if dylib { mach_library(l, x, 13, name_of(l.names, l.opts.install.d, 0, l.opts.install.n), 1 << 16, 1 << 16) }
    mach_put_part(x, 0x80000034, x.fix_at, x.fix_n)
    mach_put_part(x, 0x80000033, x.trie_at, x.trie_n)
    mach_put_cmd(x, 2, 24)
    put_u32(x.head, x.syms_at)
    put_u32(x.head, x.nlocal + x.nout + x.nundef)
    put_u32(x.head, x.texts_at)
    put_u32(x.head, x.texts_n)
    mach_put_cmd(x, 11, 80)
    put_u32(x.head, 0)
    put_u32(x.head, x.nlocal)
    put_u32(x.head, x.nlocal)
    put_u32(x.head, x.nout)
    put_u32(x.head, x.nlocal + x.nout)
    put_u32(x.head, x.nundef)
    for i in irange(0, 3) { put_u64(x.head, 0) }
    put_u32(x.head, if x.ncells > 0 { x.cells_at } else { 0 })
    put_u32(x.head, x.ncells)
    for i in irange(0, 2) { put_u64(x.head, 0) }
    if !dylib {
        mach_put_cmd(x, 14, 32)
        put_u32(x.head, 12)
        put_str(x.head, "/usr/lib/dyld")
        for i in irange(0, 7) { put(x.head, 0) }
    }
    mach_put_cmd(x, 27, 24)
    x.uuid = x.head.n
    put_u64(x.head, 0)
    put_u64(x.head, 0)
    mach_put_cmd(x, 0x32, 24)
    put_u32(x.head, 1)
    put_u32(x.head, l.opts.os)
    put_u32(x.head, l.opts.sdk)
    put_u32(x.head, 0)
    if !dylib {
        mach_put_cmd(x, 0x80000028, 24)
        put_u64(x.head, x.start)
        put_u64(x.head, 0)
    }
    mut i = 0
    while i < l.libs.name.n {
        mach_library(l, x, 12, l.libs.name.d[i], l.libs.version.d[i], l.libs.compat.d[i])
        i += 1
    }
    i = 0
    while i < l.opts.rpaths.n {
        let n = link_align(l.names.size.d[l.opts.rpaths.d[i]] + 13, 8)
        mach_put_cmd(x, 0x8000001C, n)
        put_u32(x.head, 12)
        mach_put_text(x, l, l.opts.rpaths.d[i], n - 12)
        i += 1
    }
    mach_put_part(x, 0x26, x.funs_at, x.funs_n)
    mach_put_part(x, 0x1D, x.sign_at, x.sign_n)
    set_u32(x.head, 0, 0xFEEDFACF)
    set_u32(x.head, 4, MACH_CPU())
    set_u32(x.head, 12, if dylib { 6 } else { 2 })
    set_u32(x.head, 16, x.ncmds)
    set_u32(x.head, 20, x.head.n - 32)
    // NOUNDEFS, DYLDLINK, TWOLEVEL; PIE for programs, NO_REEXPORTED_DYLIBS for libraries; HAS_TLV_DESCRIPTORS
    set_u32(x.head, 24, 0x85 + (if dylib { 0x100000 } else { 0x200000 }) + (if link_values(l) != LINK_NO_PLACE() { 0x800000 } else { 0 }))
}

// ---- addresses the dynamic linker fills in ----
// Every address is an entry of a chain that starts anew in each page; the entries stand where
// the addresses will be. Format 6: targets are counted from the start of the image
fn mach_fixups(mut l: Link, mut x: MachFile) {
    link_order(l, l.fixes.at)
    if l.keys.n > 0 {
        if (l.keys.d[0] >> 32) < l.segs.end.d[0] {
            link_fail(l, "an address stands in a section that is read only from the start; constants with addresses belong to __DATA,__const")
            return
        }
    }
    x.imports.n = 0
    x.adds.n = 0
    let wide = mach_imports(l, x)
    x.fix_at = l.out.n
    let nseg = (if l.opts.dylib { 2 } else { 3 }) + b2i(mach_seg_there(l, SEG_CONST())) + b2i(mach_seg_there(l, SEG_DATA()))
    for i in irange(0, 4) { put_u64(l.out, 0) }
    set_u32(l.out, x.fix_at + 4, 32)
    let table = l.out.n
    put_u32(l.out, nseg)
    for i in irange(0, nseg) { put_u32(l.out, 0) }
    mut index = if l.opts.dylib { 1 } else { 2 }
    mut i = 0
    for seg in irange(1, 3) {
        if mach_seg_there(l, seg) {
            let end = l.segs.end.d[seg]
            let from = i
            while i < l.keys.n && (l.keys.d[i] >> 32) < end { i += 1 }
            if i > from {
                while ((l.out.n - table) & 7) != 0 { put(l.out, 0) }
                set_u32(l.out, table + 4 + 4 * index, l.out.n - table)
                mach_chain(l, x, seg, from, i, wide)
            }
            index += 1
        }
    }
    link_pad(l.out, 4)
    mach_import_names(l, x, wide)
    x.fix_n = l.out.n - x.fix_at
}

// Numbers for the symbols of libraries. An entry has room for 0..255 to be added to an address;
// true = something else is added: the table of symbols needs the form that holds a sum for each
fn mach_imports(mut l: Link, mut x: MachFile) -> bool {
    mut wide = false
    ints_fill(l.work, l.rows.name.n, 0)
    mut i = 0
    while i < l.keys.n {
        let k = l.keys.d[i] & 0xFFFFFFFF
        let to = l.fixes.to.d[k]
        if to < 0 {
            let r = 0 - 1 - to
            let add = l.fixes.add.d[k]
            if add < 0 || add > 255 {
                // A number of its own for this sum
                wide = true
                ints_push(x.adds, add)
                l.fixes.add.d[k] = 0
                l.fixes.to.d[k] = 0 - 1 - ints_push(x.imports, r)
            } else {
                if l.work.d[r] == 0 {
                    ints_push(x.adds, 0)
                    l.work.d[r] = ints_push(x.imports, r) + 1
                }
                l.fixes.to.d[k] = 0 - l.work.d[r]
            }
        }
        i += 1
    }
    return wide
}

// The chain of the entries l.keys from..end in one segment
fn mach_chain(mut l: Link, x: MachFile, seg: int, from: int, end: int, wide: bool) {
    let start = l.segs.at.d[seg]
    let pages = ((l.keys.d[end - 1] >> 32) - start) / l.page + 1
    if pages > 65535 { link_fail(l, "too many pages of data with addresses") }
    put_u32(l.out, 22 + 2 * pages)
    mach_put_u16(l.out, l.page)
    mach_put_u16(l.out, 6)
    put_u64(l.out, start)
    put_u32(l.out, 0)
    mach_put_u16(l.out, pages)
    let first = l.out.n
    mut page = 0
    while page < pages {
        mach_put_u16(l.out, 0xFFFF)
        page += 1
    }
    mut last = 0 - 1                    // page of the entry in front
    mut i = from
    while i < end {
        let at = l.keys.d[i] >> 32
        let k = l.keys.d[i] & 0xFFFFFFFF
        page = (at - start) / l.page
        if (at & 3) != 0 {
            if link_fail(l, "an address stands at a place that is not a multiple of four, place ") { put_int(l.msg, at) }
            return
        }
        if page != last {
            l.out.d[first + 2 * page] = (at - start) & (l.page - 1) & 255
            l.out.d[first + 2 * page + 1] = ((at - start) & (l.page - 1)) >> 8
            last = page
        }
        mut next = 0
        if i + 1 < end {
            let d = (l.keys.d[i + 1] >> 32) - at
            if d == 0 {
                if link_fail(l, "two addresses stand at the same place ") { put_int(l.msg, at) }
                return
            }
            if (at - start + d) / l.page == page { next = d >> 2 }
        }
        let to = l.fixes.to.d[k]
        if to >= 0 {
            set_u64(l.out, at, to + (l.fixes.add.d[k] << 36) + (next << 51))
        } else {
            set_u64(l.out, at, (0 - 1 - to) + (l.fixes.add.d[k] << 24) + (next << 51) + (1 << 63))
        }
        i += 1
    }
}

// Symbols of libraries: number of the library, may it be missing, name. The wide form has more
// room for all of them and a number of 64 bits to add
fn mach_import_names(mut l: Link, mut x: MachFile, wide: bool) {
    let head = x.fix_at
    set_u32(l.out, head + 8, l.out.n - head)
    set_u32(l.out, head + 16, x.imports.n)
    set_u32(l.out, head + 20, if wide { 3 } else { 1 })
    x.texts.n = 0
    put(x.texts, 0)
    mut i = 0
    while i < x.imports.n {
        let r = x.imports.d[i]
        let optional = b2i((l.rows.flags.d[r] & SYM_OPTIONAL()) != 0)
        if wide {
            put_u32(l.out, l.rows.lib.d[r] + (optional << 16))
            put_u32(l.out, x.texts.n)
            put_u64(l.out, x.adds.d[i])
        } else {
            put_u32(l.out, l.rows.lib.d[r] + (optional << 8) + (x.texts.n << 9))
        }
        link_put_row(x.texts, l, r)
        put(x.texts, 0)
        i += 1
    }
    if !wide && x.texts.n >= (1 << 23) { link_fail(l, "too many symbols of libraries") }
    set_u32(l.out, head + 12, l.out.n - head)
    put_slice(l.out, x.texts.d, 0, x.texts.n)
    link_pad(l.out, 8)
}

// ---- exported symbols: a tree whose edges are parts of names ----
struct MachTrie {
    rows: Ints,                         // sorted by name
    row: Ints,                          // by node: the symbol that ends here, -1 = none
    child: Ints, next: Ints,            // first node below, next node beside
    text: Ints, size: Ints,             // the edge that leads here: place in l.names.text
    at: Ints                            // offset in the table
}

fn mach_trie_new() -> MachTrie {
    return MachTrie { rows: ints_new(16), row: ints_new(16), child: ints_new(16), next: ints_new(16), text: ints_new(16), size: ints_new(16), at: ints_new(16) }
}

// Does the image offer a symbol to others? Rush functions say so themselves; a library also
// offers what the object files of its author define, but nothing of the runtime
fn mach_row_exported(l: Link, r: int) -> bool {
    let f = l.rows.flags.d[r]
    let p = l.rows.piece.d[r]
    if p < 0 || l.rows.name.d[r] < 0 { return false }
    if l.pieces.live.d[p] == 0 { return false }
    if (f & SYM_EXPORT()) != 0 { return true }
    if !(l.opts.dylib || l.opts.share) || (f & SYM_GLOBAL()) == 0 || (f & SYM_HIDDEN()) != 0 || l.rows.file.d[r] < 0 { return false }
    return l.files.runtime.d[l.rows.file.d[r]] == 0
}

fn mach_name_less(t: Names, a: int, b: int) -> bool {
    let n = min2(t.size.d[a], t.size.d[b])
    let x = t.start.d[a]
    let y = t.start.d[b]
    mut i = 0
    while i < n {
        let d = t.text.d[x + i] - t.text.d[y + i]
        if d != 0 { return d < 0 }
        i += 1
    }
    return t.size.d[a] < t.size.d[b]
}

// Merge sort of rows by name
fn mach_rows_sort(mut l: Link, mut v: Ints) {
    let n = v.n
    mut w = 1
    ints_fill(l.spare, n, 0)
    while w < n {
        mut a = 0
        while a < n {
            let mid = min2(a + w, n)
            let end = min2(a + 2 * w, n)
            mut i = a
            mut j = mid
            while a < end {
                mut left = i < mid
                if left && j < end { left = !mach_name_less(l.names, l.rows.name.d[v.d[j]], l.rows.name.d[v.d[i]]) }
                if left {
                    l.spare.d[a] = v.d[i]
                    i += 1
                } else {
                    l.spare.d[a] = v.d[j]
                    j += 1
                }
                a += 1
            }
        }
        buf_copy(v.d, 0, l.spare.d, 0, n)
        w = w * 2
    }
}

// The node for the names from..end, which agree in the first `depth` bytes
fn mach_trie_node(mut t: MachTrie, l: Link, from: int, end: int, depth: int, text: int, size: int) -> int {
    let node = ints_push(t.row, 0 - 1)
    ints_push(t.child, 0 - 1)
    ints_push(t.next, 0 - 1)
    ints_push(t.text, text)
    ints_push(t.size, size)
    ints_push(t.at, 0)
    mut i = from
    let first = l.rows.name.d[t.rows.d[i]]
    if l.names.size.d[first] == depth {
        t.row.d[node] = t.rows.d[i]
        i += 1
    }
    mut last = 0 - 1
    while i < end {
        let name = l.rows.name.d[t.rows.d[i]]
        let at = l.names.start.d[name]
        mut j = i + 1
        while j < end && l.names.text.d[l.names.start.d[l.rows.name.d[t.rows.d[j]]] + depth] == l.names.text.d[at + depth] { j += 1 }
        // Sorted names agree as far as the first and the last one do
        let other = l.rows.name.d[t.rows.d[j - 1]]
        let n = min2(l.names.size.d[name], l.names.size.d[other])
        mut k = depth
        while k < n && l.names.text.d[at + k] == l.names.text.d[l.names.start.d[other] + k] { k += 1 }
        let below = mach_trie_node(t, l, i, j, k, at + depth, k - depth)
        if last < 0 { t.child.d[node] = below } else { t.next.d[last] = below }
        last = below
        i = j
    }
    return node
}

fn mach_uleb_size(v: int) -> int {
    mut n = 1
    mut x = v >> 7
    while x > 0 {
        n += 1
        x = x >> 7
    }
    return n
}

fn mach_put_uleb(mut b: Bytes, v: int) {
    mut x = v
    while x > 127 {
        put(b, (x & 127) + 128)
        x = x >> 7
    }
    put(b, x)
}

// Flags and address of a symbol
fn mach_trie_size(l: Link, r: int) -> int { return 1 + mach_uleb_size(link_row_place(l, r)) }

fn mach_exports(mut l: Link, mut x: MachFile) {
    x.trie_at = l.out.n
    x.trie_n = 0
    mut t = mach_trie_new()
    mut r = 0
    while r < l.rows.name.n {
        if mach_row_exported(l, r) { ints_push(t.rows, r) }
        r += 1
    }
    if t.rows.n == 0 { return }
    mach_rows_sort(l, t.rows)
    mach_trie_node(t, l, 0, t.rows.n, 0, 0, 0)
    // Offsets are written with as few bytes as they need, so they are counted until nothing moves
    mut again = true
    while again {
        again = false
        mut at = 0
        mut node = 0
        while node < t.row.n {
            if t.at.d[node] != at {
                t.at.d[node] = at
                again = true
            }
            at += if t.row.d[node] >= 0 { 1 + mach_trie_size(l, t.row.d[node]) } else { 1 }
            at += 1
            mut c = t.child.d[node]
            while c >= 0 {
                at += t.size.d[c] + 1 + mach_uleb_size(t.at.d[c])
                c = t.next.d[c]
            }
            node += 1
        }
    }
    mut node = 0
    while node < t.row.n {
        r = t.row.d[node]
        if r >= 0 {
            // Weak definitions and descriptors of thread variables say what they are
            let thread = (l.secs.kind.d[l.pieces.sec.d[l.rows.piece.d[r]]] & 255) == SEC_VARS()
            put(l.out, mach_trie_size(l, r))
            put(l.out, 4 * b2i((l.rows.flags.d[r] & SYM_WEAK()) != 0) + b2i(thread))
            mach_put_uleb(l.out, link_row_place(l, r))
        } else {
            put(l.out, 0)
        }
        mut n = 0
        mut c = t.child.d[node]
        while c >= 0 {
            n += 1
            c = t.next.d[c]
        }
        put(l.out, n)
        c = t.child.d[node]
        while c >= 0 {
            put_slice(l.out, l.names.text.d, t.text.d[c], t.size.d[c])
            put(l.out, 0)
            mach_put_uleb(l.out, t.at.d[c])
            c = t.next.d[c]
        }
        node += 1
    }
    link_pad(l.out, 8)
    x.trie_n = l.out.n - x.trie_at
}

// ---- exceptions: the section __TEXT,__unwind_info ----
// It leads from an address to the code of its function: a list of pages, in each page the starts
// of functions in order. What stands between functions gets the code 0, which ends the program
// when an exception arrives there: code of the module has no exceptions, it must not be left
fn MACH_UNWIND_PAGE() -> int { return 511 }  // rows of a page, which has 4096 bytes

// Rows of functions that stay, in the order of their places: l.keys as link_order leaves it. The
// numbers of the rows that are written stand in l.work, -1 - row = the end of its function
fn mach_unwind_rows(mut l: Link) {
    l.unwind.at.n = 0
    mut i = 0
    while i < l.unwind.piece.n {
        let p = l.unwind.piece.d[i]
        let live = l.pieces.live.d[p] != 0 && l.unwind.off.d[i] < l.pieces.size.d[p]
        // Place + 1, 0 = dropped: while the header has no size yet the first function stands at 0
        ints_push(l.unwind.at, if live { l.pieces.at.d[p] + l.unwind.off.d[i] + 1 } else { 0 })
        i += 1
    }
    link_order(l, l.unwind.at)
    l.work.n = 0
    mut end = 0
    mut last = 0
    i = 0
    while i < l.keys.n {
        let at = (l.keys.d[i] >> 32) - 1
        let k = l.keys.d[i] & 0xFFFFFFFF
        // Two rows for one function: one of them is enough
        if at >= end {
            if at > end && end > 0 { ints_push(l.work, 0 - 1 - last) }
            ints_push(l.work, k)
            end = at + max2(l.unwind.size.d[k], 4)
            last = k
        }
        i += 1
    }
    if end > 0 { ints_push(l.work, 0 - 1 - last) }
}

// Routines for exceptions: every row gets the number of its routine + 1 in l.unwind.done
fn mach_unwind_routines(mut l: Link, mut who: Ints) {
    mut i = 0
    while i < l.work.n {
        let k = l.work.d[i]
        if k >= 0 {
            let r = l.unwind.who.d[k]
            mut j = 0
            while j < who.n && who.d[j] != r { j += 1 }
            if r >= 0 && j == who.n { ints_push(who, r) }
            l.unwind.done.d[k] = if r >= 0 { j + 1 } else { 0 }
        }
        i += 1
    }
    if who.n > 3 { link_fail(l, "the object files need more than three routines for exceptions") }
}

fn mach_unwind_tables(l: Link) -> int {
    mut n = 0
    mut i = 0
    while i < l.work.n {
        if l.work.d[i] >= 0 { n += b2i(l.unwind.table.d[l.work.d[i]] >= 0) }
        i += 1
    }
    return n
}

// The section is made after a first layout: places move a little when the header gets its size,
// but the functions of one section keep their distances
fn mach_unwind_measure(mut l: Link) {
    mach_unwind_rows(l)
    if l.work.n == 0 { return }
    mut who = ints_new(8)
    mach_unwind_routines(l, who)
    let pages = (l.work.n + MACH_UNWIND_PAGE() - 1) / MACH_UNWIND_PAGE()
    let size = 28 + 4 * who.n + 12 * (pages + 1) + 8 * mach_unwind_tables(l) + 8 * pages + 8 * l.work.n
    l.parts.unwind = link_piece_own(l, link_sec_named(l, SEG_CODE(), "__unwind_info", SEC_PLAIN(), 5), size, 4)
}

fn mach_unwind_place(l: Link, i: int) -> int {
    let k = l.work.d[i]
    if k >= 0 { return l.pieces.at.d[l.unwind.piece.d[k]] + l.unwind.off.d[k] }
    let last = 0 - 1 - k
    return l.pieces.at.d[l.unwind.piece.d[last]] + l.unwind.off.d[last] + max2(l.unwind.size.d[last], 4)
}

fn mach_unwind_fill(mut l: Link) {
    let base = link_part_place(l, l.parts.unwind)
    let n = l.work.n
    let pages = (n + MACH_UNWIND_PAGE() - 1) / MACH_UNWIND_PAGE()
    mut who = ints_new(8)
    mach_unwind_routines(l, who)
    let index = 28 + 4 * who.n
    let tables = index + 12 * (pages + 1)
    let rows = tables + 8 * mach_unwind_tables(l)
    set_u32(l.out, base, 1)
    set_u32(l.out, base + 4, 28)
    set_u32(l.out, base + 8, 0)                 // no codes shared by all pages
    set_u32(l.out, base + 12, 28)
    set_u32(l.out, base + 16, who.n)
    set_u32(l.out, base + 20, index)
    set_u32(l.out, base + 24, pages + 1)
    mut i = 0
    while i < who.n {
        set_u32(l.out, base + 28 + 4 * i, link_cell_place(l, who.d[i]))
        i += 1
    }
    mut table = tables
    i = 0
    while i < n {
        let page = i / MACH_UNWIND_PAGE()
        let start = rows + page * (8 + 8 * MACH_UNWIND_PAGE())
        let at = mach_unwind_place(l, i)
        if i == page * MACH_UNWIND_PAGE() {
            set_u32(l.out, base + index + 12 * page, at)
            set_u32(l.out, base + index + 12 * page + 4, start)
            set_u32(l.out, base + index + 12 * page + 8, table)
            set_u32(l.out, base + start, 2)     // a page of plain rows
            set_u32(l.out, base + start + 4, 8 + (min2(n - i, MACH_UNWIND_PAGE()) << 16))
        }
        let k = l.work.d[i]
        mut code = 0
        if k >= 0 {
            code = l.unwind.code.d[k] + (l.unwind.done.d[k] << 28)
            if l.unwind.table.d[k] >= 0 {
                code += 0x40000000
                set_u32(l.out, base + table, at)
                set_u32(l.out, base + table + 4, l.pieces.at.d[l.unwind.table.d[k]] + l.unwind.table_off.d[k])
                table += 8
            }
        }
        set_u32(l.out, base + start + 8 + 8 * (i - page * MACH_UNWIND_PAGE()), at)
        set_u32(l.out, base + start + 12 + 8 * (i - page * MACH_UNWIND_PAGE()), code)
        i += 1
    }
    set_u32(l.out, base + index + 12 * pages, mach_unwind_place(l, n - 1))
    set_u32(l.out, base + index + 12 * pages + 4, 0)
    set_u32(l.out, base + index + 12 * pages + 8, table)
}

// ---- where functions start, for the debugger and profilers ----
fn mach_functions(mut l: Link, o: Obj, mut x: MachFile) {
    l.keys.n = 0
    mut i = 0
    while i < o.funs.start.n && l.parts.text >= 0 {
        ints_push(l.keys, link_part_place(l, l.parts.text) + o.funs.start.d[i])
        i += 1
    }
    i = 0
    while i < l.pieces.sec.n {
        let kind = l.secs.kind.d[l.pieces.sec.d[i]]
        let code = (kind & 255) == SEC_PLAIN() && (kind & SEC_CODE()) != 0
        if code && l.pieces.live.d[i] != 0 && l.pieces.size.d[i] > 0 { ints_push(l.keys, l.pieces.at.d[i]) }
        i += 1
    }
    link_sort(l.keys, l.spare)
    x.funs_at = l.out.n
    mut last = 0
    i = 0
    while i < l.keys.n {
        if l.keys.d[i] > last {
            mach_put_uleb(l.out, l.keys.d[i] - last)
            last = l.keys.d[i]
        }
        i += 1
    }
    put(l.out, 0)
    link_pad(l.out, 8)
    x.funs_n = l.out.n - x.funs_at
}

// ---- symbols ----
fn mach_put_symbol(mut l: Link, text: int, tag: int, sect: int, desc: int, value: int) {
    put_u32(l.out, text)
    put_u32(l.out, tag + (sect << 8) + (desc << 16))
    put_u64(l.out, value)
}

// Marks of the assembler are of no use to anybody
fn mach_row_is_mark(l: Link, r: int) -> bool {
    let name = l.rows.name.d[r]
    let c = if name >= 0 { l.names.text.d[l.names.start.d[name]] } else { l.files.bytes.d[0 - 1 - name] }
    return c == 76 || c == 108 || c == 0
}

fn mach_row_symbol(mut l: Link, mut x: MachFile, r: int, tag: int) {
    let s = l.pieces.sec.d[l.rows.piece.d[r]]
    mach_put_symbol(l, x.texts.n, tag, l.secs.index.d[s], if (l.rows.flags.d[r] & SYM_WEAK()) != 0 { 0x80 } else { 0 }, mach_base(l) + link_row_place(l, r))
    link_put_row(x.texts, l, r)
    put(x.texts, 0)
}

// Local symbols, then exported ones, then those of libraries: the format wants this order
fn mach_symbols(mut l: Link, m: Ir, o: Obj, mut x: MachFile) {
    x.texts.n = 0
    put(x.texts, 0)
    x.syms_at = l.out.n
    x.nlocal = 0
    mut i = 0
    if l.opts.names && l.parts.text >= 0 {
        let base = mach_base(l) + link_part_place(l, l.parts.text)
        let sect = l.secs.index.d[l.pieces.sec.d[l.parts.text]]
        while i < o.funs.name.n {
            let f = fun_find(m, o.funs.name.d[i])
            let shown = if f < 0 { false } else { (m.fun.attr[f] & A_EXPORT()) != 0 }
            if !shown {
                mach_put_symbol(l, x.texts.n, 0x0E, sect, 0, base + o.funs.start.d[i])
                put(x.texts, 95)
                put_name(x.texts, m.names, o.funs.name.d[i])
                put(x.texts, 0)
                x.nlocal += 1
            }
            i += 1
        }
    }
    let n = l.rows.name.n
    mut r = 0
    while r < n && l.opts.names {
        let p = l.rows.piece.d[r]
        if p >= 0 && !mach_row_exported(l, r) {
            if l.pieces.live.d[p] != 0 && l.secs.size.d[l.pieces.sec.d[p]] > 0 && !mach_row_is_mark(l, r) {
                mach_row_symbol(l, x, r, 0x0E)
                x.nlocal += 1
            }
        }
        r += 1
    }
    x.nout = 0
    r = 0
    while r < n {
        if mach_row_exported(l, r) {
            mach_row_symbol(l, x, r, 0x0F)
            x.nout += 1
        }
        r += 1
    }
    x.nundef = 0
    ints_fill(x.sym, n, 0 - 1)
    r = 0
    while r < n {
        if l.rows.lib.d[r] > 0 && (l.rows.flags.d[r] & SYM_USED()) != 0 {
            x.sym.d[r] = x.nlocal + x.nout + x.nundef
            mach_put_symbol(l, x.texts.n, 1, 0, (l.rows.lib.d[r] << 8) + (if (l.rows.flags.d[r] & SYM_OPTIONAL()) != 0 { 0x40 } else { 0 }), 0)
            link_put_row(x.texts, l, r)
            put(x.texts, 0)
            x.nundef += 1
        }
        r += 1
    }
    mach_cells(l, x)
    x.texts_at = l.out.n
    put_slice(l.out, x.texts.d, 0, x.texts.n)
    link_pad(l.out, 8)
    x.texts_n = l.out.n - x.texts_at
}

// Which symbol every jump and every cell belongs to
fn mach_cells(mut l: Link, mut x: MachFile) {
    x.cells_at = l.out.n
    x.ncells = l.stubs.n + l.cells.n
    mut i = 0
    while i < x.ncells {
        let r = if i < l.stubs.n { l.stubs.d[i] } else { l.cells.d[i - l.stubs.n] }
        put_u32(l.out, if x.sym.d[r] >= 0 { x.sym.d[r] } else { 0x80000000 })
        i += 1
    }
}

// ---- signature: the kernel starts nothing without one ----
fn mach_put_big(mut b: Bytes, v: int) {
    put(b, v >> 24)
    put(b, v >> 16)
    put(b, v >> 8)
    put(b, v)
}

fn MACH_SIGN_PAGE() -> int { return 4096 }

fn mach_sign_size(end: int, name: int) -> int {
    let pages = (end + MACH_SIGN_PAGE() - 1) / MACH_SIGN_PAGE()
    return link_align(20 + 88 + name + 1 + 32 * pages, 8)
}

// Hashes `bytes` bytes of l.out in pages and writes the digests to l.out at `to`
fn mach_hash(mut l: Link, from: int, bytes: int, page: int, to: int) {
    l.sys.v[0] = host_addr(l.out.d) + from
    l.sys.v[1] = bytes
    l.sys.v[2] = page
    l.sys.v[3] = host_addr(l.out.d) + to
    host_sha256(l.sys.v)
}

// An ad hoc signature: hashes of all pages, no certificate. The marks tell codesign that a
// linker made it and that it may be replaced. The identity of the file is made of the same hashes
fn mach_sign(mut l: Link, x: MachFile, name: Bytes) {
    let at = x.sign_at
    let pages = (at + MACH_SIGN_PAGE() - 1) / MACH_SIGN_PAGE()
    let hashes = 88 + name.n + 1
    mach_put_big(l.out, 0xFADE0CC0)
    mach_put_big(l.out, x.sign_n)
    mach_put_big(l.out, 1)
    mach_put_big(l.out, 0)
    mach_put_big(l.out, 20)
    mach_put_big(l.out, 0xFADE0C02)
    mach_put_big(l.out, hashes + 32 * pages)
    mach_put_big(l.out, 0x20400)
    mach_put_big(l.out, 0x20002)             // adhoc, linker-signed
    mach_put_big(l.out, hashes)
    mach_put_big(l.out, 88)
    mach_put_big(l.out, 0)
    mach_put_big(l.out, pages)
    mach_put_big(l.out, at)
    put(l.out, 32)
    put(l.out, 2)                       // SHA-256
    put(l.out, 0)
    put(l.out, mach_log2(MACH_SIGN_PAGE()))
    for i in irange(0, 6) { mach_put_big(l.out, 0) }
    // Segment with the code: start and size in the file, 1 = the main program
    mach_put_big(l.out, 0)
    mach_put_big(l.out, 0)
    mach_put_big(l.out, 0)
    mach_put_big(l.out, link_align(l.segs.fill.d[0], l.page))
    mach_put_big(l.out, 0)
    mach_put_big(l.out, if l.opts.dylib { 0 } else { 1 })
    put_slice(l.out, name.d, 0, name.n)
    put(l.out, 0)
    let table = at + 20 + hashes
    bytes_room(l.out, 32 * pages + 64)
    while l.out.n < at + x.sign_n { put(l.out, 0) }
    mach_hash(l, 0, at, MACH_SIGN_PAGE(), table)
    // Behind the end there is room for one more digest
    mach_hash(l, table, 32 * pages, link_align(32 * pages, 64), l.out.n)
    buf_copy(l.out.d, x.uuid, l.out.d, l.out.n, 16)
    l.out.d[x.uuid + 6] = (l.out.d[x.uuid + 6] & 15) + 0x80
    l.out.d[x.uuid + 8] = (l.out.d[x.uuid + 8] & 63) + 0x80
    let page = x.uuid / MACH_SIGN_PAGE()
    mach_hash(l, page * MACH_SIGN_PAGE(), min2(MACH_SIGN_PAGE(), at - page * MACH_SIGN_PAGE()), MACH_SIGN_PAGE(), table + 32 * page)
}

// ---- writing ----
// Behind the file a new one takes its place at once: a program that is running keeps the old
// one, and nobody ever sees half of a file
fn link_file_write(mut h: Host, mut l: Link, path: str) -> bool {
    mut name = bytes_new(len(path) + 16)
    put_str(name, path)
    put(name, 0)
    mut t = bytes_new(len(path) + 16)
    put_str(t, path)
    put_str(t, ".XXXXXX")
    put(t, 0)
    let fd = host_c(h, "mkstemp", host_addr(t.d), 0, 0, 0) & 0xFFFFFFFF
    if fd >= 0x80000000 {
        if link_fail(l, "cannot make a file next to ") { put_str(l.msg, path) }
        return false
    }
    let bad = write_out(fd, l.out) != 0 || (host_c(h, "fchmod", fd, 493, 0, 0) & 0xFFFFFFFF) != 0
    io_close(fd)
    if bad || (host_c(h, "rename", host_addr(t.d), host_addr(name.d), 0, 0) & 0xFFFFFFFF) != 0 {
        host_c(h, "unlink", host_addr(t.d), 0, 0, 0)
        if link_fail(l, "cannot write ") { put_str(l.msg, path) }
        return false
    }
    return true
}

// Everything behind the data, and the header in front. name: what the signature calls the file
fn mach_finish(mut l: Link, m: Ir, o: Obj, mut x: MachFile, name: Bytes) {
    link_pad(l.out, l.page)
    x.link_at = l.out.n
    x.link_vm = link_align(max2(max2(l.segs.end.d[0], l.segs.end.d[1]), l.segs.end.d[2]), l.page)
    mach_fixups(l, x)
    if l.bad != 0 { return }
    mach_exports(l, x)
    mach_functions(l, o, x)
    mach_symbols(l, m, o, x)
    link_pad(l.out, 16)
    x.sign_at = l.out.n
    x.sign_n = mach_sign_size(l.out.n, name.n)
    mach_head(l, x)
    buf_copy(l.out.d, 0, x.head.d, 0, x.head.n)
    mach_sign(l, x, name)
}

// The symbol a file starts with, or the one its routine of initialization calls; it is part of the
// image together with everything it needs. -1 = a library without a module needs none
fn mach_first(mut l: Link, rush: bool) -> int {
    if l.opts.dylib && !rush { return 0 - 1 }
    let name = name_of_str(l.names, if l.opts.dylib { "_rt_image_add" } else if rush { "_rt_start" } else { "_main" })
    let r = link_row_named(l, name, 0 - 1)
    link_row_flag(l, r, SYM_USED())
    return r
}

// Pieces the linker makes itself for a module: start routine, information block, and for a
// library the offset of the routine that is called when it is loaded
fn mach_pieces(mut l: Link, m: Ir, o: Obj) {
    let dylib = l.opts.dylib
    l.parts.glue = link_piece_own(l, link_sec_named(l, SEG_CODE(), "__text", SEC_CODE(), 0), if dylib { LINK_INIT_BYTES() } else { LINK_START_BYTES() }, 4)
    link_info_new(l, m, o, link_sec_named(l, SEG_CODE(), "__rush_info", SEC_PLAIN(), 6))
    if dylib { l.parts.inits = link_piece_own(l, link_sec_named(l, SEG_CODE(), "__init_offsets", SEC_INIT_OFFSETS(), 5), 4, 4) }
}

// Fills the pieces of mach_pieces
fn mach_start(mut l: Link, o: Obj, mut x: MachFile, first: int, entry: int) {
    let glue = link_part_place(l, l.parts.glue)
    let info = link_part_place(l, l.parts.info)
    let to = link_row_place(l, first)
    if l.opts.dylib {
        link_put_init(l, glue, info, to)
        set_u32(l.out, link_part_place(l, l.parts.inits), glue)
    } else {
        link_put_start(l, glue, info, link_part_place(l, l.parts.text) + o.syms.off.d[entry], to)
    }
    x.start = glue
}

// Links a program, or a library when l.opts.dylib is set, and leaves the whole file in l.out.
// entry = name of a function () -> i64 of the module. Without a module the object files alone make
// the program and _main starts it. false: l.bad and l.msg tell why
fn link_make(mut h: Host, mut l: Link, m: Ir, o: Obj, entry: int, name: Bytes) -> bool {
    if l.opts.linux { return elf_make(l, m, o, entry) }
    if l.sys.linux { return !link_fail(l, "programs for macOS can be linked only on macOS, which knows what its libraries export") }
    let rush = o.text.n > 0
    mut x = mach_new()
    link_begin(l, false)
    link_program(l, m, o, entry)
    if rush && !l.opts.dylib && entry < 0 { link_fail(l, "the program has no entry") }
    let first = mach_first(l, rush)
    link_files(l)
    if l.bad != 0 { return false }
    if l.opts.dylib || l.opts.share { link_offers(l) }
    link_reach(l)
    link_imports(h, l)
    if first >= 0 && l.bad == 0 {
        if l.rows.piece.d[first] < 0 {
            if link_fail(l, "the files do not define ") { link_put_row(l.msg, l, first) }
        }
    }
    link_cells(l)
    if l.bad != 0 { return false }
    if rush { mach_pieces(l, m, o) }
    // Which sections there are does not depend on the length of the header, so it can be measured
    link_layout(l)
    mach_unwind_measure(l)
    link_layout(l)
    mach_head(l, x)
    l.head = x.head.n + 32
    link_layout(l)
    if l.bad != 0 { return false }
    link_fill(l, m, o)
    link_refs(l)
    if l.parts.unwind >= 0 { mach_unwind_fill(l) }
    if l.bad != 0 { return false }
    if rush { mach_start(l, o, x, first, entry) } else if first >= 0 { x.start = link_row_place(l, first) }
    mach_finish(l, m, o, x, name)
    return l.bad == 0
}

// The same, written to the disk
fn link_write(mut h: Host, mut l: Link, m: Ir, o: Obj, entry: int, path: str) -> bool {
    mut name = bytes_new(len(path) + 1)
    mut i = 0
    while i < len(path) {
        if path[i] == 47 { name.n = 0 } else { put(name, path[i]) }
        i += 1
    }
    // Without a name of its own a library is found where it was written, on Linux where libraries are looked for
    let nameless = l.opts.install.n == 0
    if nameless { if l.opts.linux { put_slice(l.opts.install, name.d, 0, name.n) } else { put_str(l.opts.install, path) } }
    let good = link_make(h, l, m, o, entry, name)
    if nameless { l.opts.install.n = 0 }
    if !good { return false }
    return link_file_write(h, l, path)
}

// Symbols of the author's object files are what a library is made for
fn link_offers(mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        let f = l.rows.flags.d[r]
        let file = l.rows.file.d[r]
        if (f & SYM_GLOBAL()) != 0 && (f & SYM_HIDDEN()) == 0 && file >= 0 && l.rows.piece.d[r] >= 0 {
            if l.files.runtime.d[file] == 0 { link_row_flag(l, r, SYM_KEEP()) }
        }
        r += 1
    }
}

// Writes a program made of a module and the runtime; m.bad and m.msg tell why it did not work
fn image_file(mut h: Host, mut m: Ir, mut o: Obj, runtime: Bytes, entry: int, path: str) -> bool {
    mut l = link_new(h)
    l.opts.linux = o.linux
    link_file(l, runtime, "the runtime", true)
    if link_write(h, l, m, o, entry, path) { return true }
    m.bad = 1
    m.msg.n = 0
    put_slice(m.msg, l.msg.d, 0, l.msg.n)
    return false
}
