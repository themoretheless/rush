// The ELF format of Linux on ARM64: object files and libraries that are read, programs and
// libraries that are written. Object files for x86-64 are read too, for pe.r. It works on the tables of image.r like macho.r, and no tool of the
// system takes part. Overview: docs/image.md.

fn ELF_MAGIC() -> int { return 0x464C457F }
fn ELF_CPU() -> int { return 183 }              // AArch64
fn elf_cpu(l: Link) -> int { return if l.opts.x64 { 62 } else { ELF_CPU() } }
fn ELF_SEC() -> int { return 64 }               // bytes of a row in the table of sections
fn ELF_SYM() -> int { return 24 }               // of a symbol and of a reference
fn ELF_REL() -> int { return 24 }

// ---- object files ---------------------------------------------------------------------------
// Compilers and the runtime give every function and every datum a section of its own, so a
// section is a piece that is kept or dropped as a whole. ObjFile is described in macho.r
fn elf_u16(l: Link, f: ObjFile, at: int) -> int { return l.files.bytes.d[f.at + at] + (l.files.bytes.d[f.at + at + 1] << 8) }

fn elf_read(mut l: Link, mut f: ObjFile) {
    elf_sections(l, f, false)
    if l.bad == 0 { obj_pieces(l, f) }
    if l.bad == 0 { elf_symbols(l, f) }
    mut s = 0
    while s < f.to.n && l.bad == 0 {
        if l.secs.seg.d[f.to.d[s]] != SEG_NONE() && f.nrel.d[s] > 0 { elf_refs(l, f, s) }
        s += 1
    }
}

// Notes which symbols a member of an archive defines
fn elf_offers(mut l: Link, mut f: ObjFile) {
    elf_sections(l, f, true)
    mut i = 1
    while i < f.nsyms && l.bad == 0 {
        let p = f.syms + ELF_SYM() * i
        let text = obj_u32(l, f, p)
        if l.files.bytes.d[f.at + p + 4] >= 16 && elf_u16(l, f, p + 6) != 0 && text < f.texts_size { obj_offer(l, f, text) }
        i += 1
    }
}

// The kind of a file: 1 = object file, 3 = program or library; 0 = l.bad tells why it is none for this processor
fn elf_type(mut l: Link, f: ObjFile) -> int {
    if !obj_has(f, 0, 64) {
        obj_bad(l, f, "is too short for an object file")
        return 0
    }
    // 64 bits, lowest byte first, version 1
    if (obj_u32(l, f, 4) & 0xFFFFFF) != 0x010102 || elf_u16(l, f, 18) != elf_cpu(l) {
        obj_bad(l, f, "is made for another processor")
        return 0
    }
    return elf_u16(l, f, 16)
}

// Number of sections, 0 = l.bad tells what is wrong with their table
fn elf_count(mut l: Link, f: ObjFile) -> int {
    let n = elf_u16(l, f, 60)
    if elf_u16(l, f, 58) == ELF_SEC() && elf_u16(l, f, 62) < n && obj_has(f, obj_u64(l, f, 40), ELF_SEC() * n) { return n }
    obj_bad(l, f, "is damaged: the table of sections does not fit")
    return 0
}

// peek = only the symbols are wanted
fn elf_sections(mut l: Link, mut f: ObjFile, peek: bool) {
    let kind = elf_type(l, f)
    if kind != 1 { obj_bad(l, f, "is an ELF file but not an object file") }
    if l.bad != 0 { return }
    let n = elf_count(l, f)
    if n == 0 { return }
    let at = obj_u64(l, f, 40)
    let names = at + ELF_SEC() * elf_u16(l, f, 62)
    let texts = obj_u64(l, f, names + 24)
    let size = obj_u64(l, f, names + 32)
    if !elf_texts(l, f, texts, size) { return }
    mut i = 0
    while i < n && l.bad == 0 {
        let p = at + ELF_SEC() * i
        if obj_u32(l, f, p + 4) == 2 { elf_symtab(l, f, p, n) }
        if !peek && l.bad == 0 { elf_section(l, f, p, texts, size) }
        i += 1
    }
    i = 0
    while i < n && !peek && l.bad == 0 {
        let p = at + ELF_SEC() * i
        let tag = obj_u32(l, f, p + 4)
        if tag == 4 || tag == 9 { elf_table_of_refs(l, f, p, tag) }
        if tag == 17 { elf_group(l, f, p) }
        i += 1
    }
}

// Do names stand there, and does a zero at the end close each that starts inside?
fn elf_texts(mut l: Link, f: ObjFile, at: int, size: int) -> bool {
    mut good = obj_has(f, at, size) && size > 0
    if good { good = l.files.bytes.d[f.at + at + size - 1] == 0 }
    if !good { obj_bad(l, f, "is damaged: a table of names does not fit") }
    return good
}

fn elf_symtab(mut l: Link, mut f: ObjFile, p: int, n: int) {
    let link = obj_u32(l, f, p + 40)
    let size = obj_u64(l, f, p + 32)
    f.syms = obj_u64(l, f, p + 24)
    if link >= n || !obj_has(f, f.syms, size) {
        obj_bad(l, f, "is damaged: the symbol table does not fit")
        return
    }
    let q = obj_u64(l, f, 40) + ELF_SEC() * link
    f.texts = obj_u64(l, f, q + 24)
    f.texts_size = obj_u64(l, f, q + 32)
    if elf_texts(l, f, f.texts, f.texts_size) { f.nsyms = size / ELF_SYM() }
}

fn elf_section(mut l: Link, mut f: ObjFile, p: int, texts: int, texts_size: int) {
    let text = obj_u32(l, f, p)
    let tag = obj_u32(l, f, p + 4)
    let from = obj_u64(l, f, p + 24)
    let bytes = obj_u64(l, f, p + 32)
    let align = max2(obj_u64(l, f, p + 48), 1)
    if text >= texts_size {
        obj_bad(l, f, "is damaged: the name of a section does not fit")
        return
    }
    let name = name_of(l.names, l.files.bytes.d, f.at + texts + text, obj_text_size(l, f.at + texts + text))
    let flags = obj_u64(l, f, p + 8)
    let to = elf_place(l, f, name, tag, flags)
    let fits = bytes >= 0 && bytes <= 0xF0000000 && (tag == 8 || obj_has(f, from, bytes))
    if l.secs.seg.d[to] != SEG_NONE() && l.bad == 0 {
        if !fits {
            obj_bad(l, f, "is damaged: a section does not fit")
        } else if (align & (align - 1)) != 0 {
            obj_bad(l, f, "is damaged: a section has an impossible alignment")
        } else if align > link_most_align(l) {
            obj_bad(l, f, "a section wants to be aligned to more than a page")
        }
    }
    let kind = l.secs.kind.d[to] & 255
    ints_push(f.to, to)
    ints_push(f.addr, 0)
    ints_push(f.bytes, if fits { bytes } else { 0 })
    ints_push(f.from, from)
    ints_push(f.align, align)
    ints_push(f.kind, kind)
    ints_push(f.rel, 0)
    ints_push(f.nrel, 0)
    // Bit 21: the author wants it to stay
    let stays = (flags & 0x200000) != 0 && !f.runtime && l.secs.seg.d[to] != SEG_NONE()
    ints_push(f.keep, b2i(stays || kind == SEC_INITS() || kind == SEC_FINIS()))
}

// The section of the image that takes a section of a file. One whose name is an identifier keeps it, because
// programs ask for its borders by this name. With the others it only counts what may be done with them
fn elf_place(mut l: Link, f: ObjFile, name: int, tag: int, flags: int) -> int {
    let write = (flags & 1) != 0
    let code = (flags & 4) != 0
    let zero = tag == 8
    // What is not in memory while the program runs, notes, and how to leave functions
    let unwind = name_is(l.names, name, ".eh_frame") || link_name_starts(l.names, name, ".gcc_except_table")
    if (flags & 2) == 0 || (flags & 0x80000000) != 0 || tag == 7 || unwind { return link_sec_of(l, SEG_NONE(), name, SEC_PLAIN(), 0) }
    if (tag != 1 && !zero && (tag < 14 || tag > 16)) || (write && code) || (zero && code) || (flags & 0x800) != 0 {
        obj_bad(l, f, "a section has a type that is not supported: ")
        put_name(l.msg, l.names, name)
        return 0
    }
    if l.opts.windows && ((flags & 0x400) != 0 || tag >= 14) {
        obj_bad(l, f, if tag >= 14 { "has routines that are to be called at the start or the end, which is not supported for Windows" } else { "has thread variables, which are not supported for Windows" })
        return 0
    }
    if (flags & 0x400) != 0 { return link_sec_named(l, SEG_DATA(), if zero { "__tbss" } else { "__tdata" }, if zero { SEC_VALUES_ZERO() } else { SEC_VALUES() }, if zero { 4 } else { 3 }) }
    if tag >= 14 { return link_sec_named(l, SEG_CONST(), if tag == 15 { "__fini_array" } else { "__init_array" }, if tag == 15 { SEC_FINIS() } else { SEC_INITS() }, 2) }
    let c = if l.names.size.d[name] > 0 { l.names.text.d[l.names.start.d[name]] } else { 0 }
    let fixed = write && link_name_starts(l.names, name, ".data.rel.ro")    // addresses, constant once they are known
    // Windows has constants apart from code and fills in addresses among them
    let seg = if (fixed || (l.opts.windows && !write && !code)) && !zero { SEG_CONST() } else if write || zero { SEG_DATA() } else { SEG_CODE() }
    let kind = if zero { SEC_ZERO() } else if code { SEC_CODE() } else { SEC_PLAIN() }
    let rank = if zero { 5 } else if seg == SEG_DATA() { 1 } else { 2 }
    if c == 95 || (c >= 97 && c <= 122) || (c >= 65 && c <= 90) { return link_sec_of(l, seg, name, kind, rank) }
    if code { return link_sec_named(l, seg, "__text", kind, 0) }
    return link_sec_named(l, seg, if zero { "__bss" } else if seg == SEG_DATA() { "__data" } else { "__const" }, kind, rank)
}

// A table of references belongs to the section with the number at 44
fn elf_table_of_refs(mut l: Link, mut f: ObjFile, p: int, tag: int) {
    let s = obj_u32(l, f, p + 44)
    let from = obj_u64(l, f, p + 24)
    let size = obj_u64(l, f, p + 32)
    if s >= f.to.n || !obj_has(f, from, size) {
        obj_bad(l, f, "is damaged: the references of a section do not fit")
        return
    }
    if l.secs.seg.d[f.to.d[s]] == SEG_NONE() { return }
    if tag == 9 || f.nrel.d[s] != 0 {
        obj_bad(l, f, "is damaged: a section has references of an unusual form")
        return
    }
    f.rel.d[s] = from
    f.nrel.d[s] = size / ELF_REL()
}

// Sections that several files may bring, such as the body of an inline function. The first file wins
fn elf_group(mut l: Link, mut f: ObjFile, p: int) {
    let from = obj_u64(l, f, p + 24)
    let size = obj_u64(l, f, p + 32)
    let sym = obj_u32(l, f, p + 44)
    mut text = 0
    if sym < f.nsyms { text = obj_u32(l, f, f.syms + ELF_SYM() * sym) }
    if !obj_has(f, from, size) || size < 4 || (size & 3) != 0 || sym >= f.nsyms || text >= f.texts_size {
        obj_bad(l, f, "is damaged: a group of sections does not fit")
        return
    }
    let name = name_of(l.names, l.files.bytes.d, f.at + f.texts + text, obj_text_size(l, f.at + f.texts + text))
    if (obj_u32(l, f, from) & 1) == 0 || name == 0 { return }
    while l.find.group.n <= name { ints_push(l.find.group, 0) }
    if l.find.group.d[name] == 0 { l.find.group.d[name] = f.file + 1 }
    if l.find.group.d[name] == f.file + 1 { return }
    mut at = 4
    while at < size {
        let s = obj_u32(l, f, from + at)
        if s >= f.to.n {
            obj_bad(l, f, "is damaged: a group has a section that does not exist")
            return
        }
        f.to.d[s] = link_sec_named(l, SEG_NONE(), "__again", SEC_PLAIN(), 0)
        f.nrel.d[s] = 0
        f.keep.d[s] = 0
        at += 4
    }
}

// ---- symbols of object files -----------------------------------------------------------------------
fn elf_symbols(mut l: Link, mut f: ObjFile) {
    f.row.n = 0
    ints_room(f.row, f.nsyms)
    mut i = 0
    while i < f.nsyms && l.bad == 0 {
        ints_push(f.row, elf_symbol(l, f, f.syms + ELF_SYM() * i))
        i += 1
    }
}

// The row of one symbol, -1 = nothing can refer to it
fn elf_symbol(mut l: Link, f: ObjFile, p: int) -> int {
    let text = obj_u32(l, f, p)
    let tag = l.files.bytes.d[f.at + p + 4]
    let bind = tag >> 4
    let sect = elf_u16(l, f, p + 6)
    let value = obj_u64(l, f, p + 8)
    if text >= f.texts_size {
        obj_bad(l, f, "is damaged: the name of a symbol does not fit")
        return 0 - 1
    }
    let place = f.at + f.texts + text
    let number = sect == 0xFFF1                 // a value and no place
    let common = sect == 0xFFF2
    if (tag & 15) == 4 { return 0 - 1 }         // the name of a source file
    if sect >= f.to.n && !number && !common {
        obj_bad(l, f, "is damaged: a symbol belongs to a section that does not exist")
        return 0 - 1
    }
    if bind == 0 {
        // Nobody looks up a local name, so it is not entered into the table
        if sect == 0 || number || common { return link_row_new(l, 0 - 1 - place, if number { ROW_NUMBER() } else { ROW_NOWHERE() }, value, 0, f.file) }
        return link_row_new(l, 0 - 1 - place, obj_where(l, f, sect, value), obj_offset(f, sect, value), 0, f.file)
    }
    let name = name_of(l.names, l.files.bytes.d, place, obj_text_size(l, place))
    if (bind != 1 && bind != 2 && bind != 10) || (tag & 15) == 10 || (common && bind != 1) {
        obj_bad(l, f, "has a symbol of a type that is not supported: ")
        put_name(l.msg, l.names, name)
        return 0 - 1
    }
    if common { return elf_common(l, f, name, value, obj_u64(l, f, p + 16)) }
    // Another file has brought the same group of sections: its symbols are taken from there
    mut wanted = sect == 0
    if !wanted && !number { wanted = l.secs.seg.d[f.to.d[sect]] == SEG_NONE() }
    if wanted { return obj_wanted(l, f, name, bind == 2) }
    let r = link_row_named(l, name, f.file)
    mut flags = SYM_GLOBAL()
    if bind != 1 { flags += SYM_WEAK() }
    // Hidden and internal: private to the files that are linked
    let seen = l.files.bytes.d[f.at + p + 5] & 3
    if seen == 1 || seen == 2 { flags += SYM_HIDDEN() }
    if number { link_row_define(l, r, ROW_NUMBER(), value, flags, f.file) } else { link_row_define(l, r, obj_where(l, f, sect, value), obj_offset(f, sect, value), flags, f.file) }
    return r
}

// Room without a value; the largest wish wins, a definition wins over all
fn elf_common(mut l: Link, f: ObjFile, name: int, align: int, size: int) -> int {
    if size < 0 || size > 0xF0000000 || align < 1 || align > link_most_align(l) || (align & (align - 1)) != 0 {
        obj_bad(l, f, "is damaged: a common symbol is too large")
        return 0 - 1
    }
    let r = link_row_named(l, name, f.file)
    if l.rows.piece.d[r] == ROW_NOWHERE() {
        l.rows.piece.d[r] = ROW_COMMON()
        l.rows.off.d[r] = 0
    }
    if l.rows.piece.d[r] == ROW_COMMON() {
        l.rows.off.d[r] = max2(l.rows.off.d[r], size)
        l.rows.lib.d[r] = max2(l.rows.lib.d[r], align)
    }
    return r
}

// Names every linker defines: the first byte of the image, and __start_NAME and __stop_NAME, the borders
// of a section whose name is an identifier
fn elf_borders(mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        let name = l.rows.name.d[r]
        if l.rows.piece.d[r] == ROW_NOWHERE() && name >= 0 {
            if name_is(l.names, name, "__dso_handle") || name_is(l.names, name, "__ehdr_start") || name_is(l.names, name, "__executable_start") {
                l.rows.piece.d[r] = ROW_BASE()
            } else if link_name_starts(l.names, name, "__start_") && l.names.size.d[name] > 8 {
                l.rows.off.d[r] = elf_bordered(l, name, 8)
                l.rows.piece.d[r] = ROW_FIRST()
            } else if link_name_starts(l.names, name, "__stop_") && l.names.size.d[name] > 7 {
                l.rows.off.d[r] = elf_bordered(l, name, 7)
                l.rows.piece.d[r] = ROW_LAST()
            }
        }
        r += 1
    }
}

// The section a border is asked for. One that does not exist is made: both borders of an empty section are
// the same place
fn elf_bordered(mut l: Link, name: int, skip: int) -> int {
    l.text.n = 0
    put_slice(l.text, l.names.text.d, l.names.start.d[name] + skip, l.names.size.d[name] - skip)
    let wanted = name_of(l.names, l.text.d, 0, l.text.n)
    mut s = 0
    while s < l.secs.seg.n {
        if l.secs.name.d[s] == wanted && l.secs.seg.d[s] != SEG_NONE() { return s }
        s += 1
    }
    return link_sec_new(l, SEG_DATA(), wanted, SEC_PLAIN(), 1)
}

// ---- references of object files ----------------------------------------------------------------------
// Kind of a reference, 0 = not supported
fn elf_ref_kind(tag: int) -> int {
    if tag == 257 { return R_ABS() }
    if tag == 260 { return R_HERE() }
    if tag == 261 || tag == 314 { return R_HERE32() }
    if tag == 273 || tag == 280 { return R_NEAR19() }
    if tag == 274 { return R_NEAR21() }
    if tag == 275 || tag == 276 { return R_PAGE() }
    if tag == 277 || tag == 278 || (tag >= 284 && tag <= 286) || tag == 299 { return R_LOW() }
    if tag == 279 { return R_NEAR14() }
    if tag == 282 || tag == 283 { return R_CALL() }
    if tag == 311 { return R_GOTPAGE() }
    if tag == 312 { return R_GOTLOW() }
    if tag == 541 { return R_VARPAGE() }
    if tag == 542 { return R_VARLOW() }
    if tag == 549 { return R_VARHIGH() }
    if (tag >= 550 && tag <= 559) || tag == 570 || tag == 571 { return R_VARREST() }
    if tag >= 562 && tag <= 564 { return R_VARCALL() + tag - 562 }
    if tag == 569 { return R_VARCALL() + 3 }
    return 0
}

// The same for x86-64. `loads` = the instruction is a mov that may become a lea, so the cell can be saved
fn elf_ref_kind_x64(tag: int, loads: bool) -> int {
    if tag == 1 { return R_ABS() }
    if tag == 2 { return R_PC32() }
    if tag == 4 { return R_CALL() }
    if tag == 9 { return R_CELLPC32() }
    if tag == 10 { return R_ABSU32() }
    if tag == 11 { return R_ABS32() }
    if tag == 24 { return R_HERE() }
    if tag == 41 || tag == 42 { return if loads { R_GOTPC32() } else { R_CELLPC32() } }
    return 0
}

// Files count a distance from the place of its four bytes, the kinds of obj.r from their end
fn elf_ref_x64(mut l: Link, mut f: ObjFile, s: int, at: int, tag: int, sym: int, add: int) {
    mut loads = false
    if at >= 2 && at <= f.bytes.d[s] - 4 && add == 0 - 4 && !link_sec_is_zero(f.kind.d[s]) {
        let p = f.at + f.from.d[s] + at
        loads = l.files.bytes.d[p - 2] == 0x8B && (l.files.bytes.d[p - 1] & 0xC7) == 5
    }
    let kind = elf_ref_kind_x64(tag, loads)
    let near = kind == R_PC32() || kind == R_CALL() || kind == R_CELLPC32() || kind == R_GOTPC32()
    elf_ref_enter(l, f, s, at, tag, kind, sym, if near { add + 4 } else { add })
}

fn elf_refs(mut l: Link, mut f: ObjFile, s: int) {
    f.r_at.n = 0
    f.r_kind.n = 0
    f.r_to.n = 0
    f.r_add.n = 0
    f.r_minus.n = 0
    mut i = 0
    while i < f.nrel.d[s] && l.bad == 0 {
        let p = f.rel.d[s] + ELF_REL() * i
        let tag = obj_u32(l, f, p + 8)
        if l.opts.x64 {
            if tag != 0 { elf_ref_x64(l, f, s, obj_u64(l, f, p), tag, obj_u32(l, f, p + 12), obj_u64(l, f, p + 16)) }
        } else if tag != 0 && tag != 256 { elf_ref(l, f, s, obj_u64(l, f, p), tag, obj_u32(l, f, p + 12), obj_u64(l, f, p + 16)) }
        i += 1
    }
    if l.bad == 0 { obj_refs_store(l, f, s) }
}

fn elf_ref(mut l: Link, mut f: ObjFile, s: int, at: int, tag: int, sym: int, add: int) {
    elf_ref_enter(l, f, s, at, tag, elf_ref_kind(tag), sym, add)
}

fn elf_ref_enter(mut l: Link, mut f: ObjFile, s: int, at: int, tag: int, kind: int, sym: int, add: int) {
    if kind == 0 || (add != 0 && (kind == R_GOTPAGE() || kind == R_GOTLOW() || kind == R_VARPAGE() || kind == R_VARLOW())) {
        obj_bad(l, f, "has a reference of a type that is not supported: ")
        put_int(l.msg, tag)
        // Addresses that fill several instructions or four bytes
        if l.opts.x64 { return }
        if tag == 258 || tag == 259 || (tag >= 263 && tag <= 270) { put_str(l.msg, "; it has to be compiled with -fPIC") }
        return
    }
    let wide = if kind == R_ABS() || kind == R_HERE() { 8 } else { 4 }
    if at < 0 || at > f.bytes.d[s] - wide || link_sec_is_zero(f.kind.d[s]) {
        obj_bad(l, f, "is damaged: a reference lies outside of its section")
        return
    }
    mut to = 0 - 1
    if sym < f.nsyms { to = f.row.d[sym] }
    if to < 0 {
        obj_bad(l, f, "is damaged: a reference to a symbol that does not exist")
        return
    }
    let q = l.rows.piece.d[to]
    if q >= 0 {
        if l.secs.seg.d[l.pieces.sec.d[q]] == SEG_NONE() {
            obj_bad(l, f, "has a reference to a section that is not linked: ")
            put_name(l.msg, l.names, l.secs.name.d[l.pieces.sec.d[q]])
            return
        }
    }
    if (kind == R_ABS32() || kind == R_ABSU32()) && q >= 0 {
        elf_ref_narrow(l, f, to)
        return
    }
    if kind == R_ABS() && l.secs.seg.d[f.to.d[s]] == SEG_CODE() {
        obj_bad(l, f, "has an address among constants or code, which is known only when the program starts; it has to be compiled with -fPIC")
        return
    }
    ints_push(f.r_at, at)
    ints_push(f.r_kind, kind)
    ints_push(f.r_to, to)
    ints_push(f.r_add, add)
    ints_push(f.r_minus, 0 - 1)
}

// Four bytes hold no address: programs stand above four gigabytes
fn elf_ref_narrow(mut l: Link, f: ObjFile, to: int) {
    obj_bad(l, f, "wants an address in four bytes: ")
    let n = l.msg.n
    link_put_row(l.msg, l, to)
    // The symbol of a section has no name
    if l.msg.n == n { put_name(l.msg, l.names, l.secs.name.d[l.pieces.sec.d[l.rows.piece.d[to]]]) }
    put_str(l.msg, "; it has to be reached from rip (-fPIC)")
}

// The kinds from R_HERE() on: see image.r
fn elf_ref_apply(mut l: Link, at: int, i: int, place: int) {
    let kind = l.refs.kind.d[i]
    let to = l.refs.to.d[i]
    let add = l.refs.add.d[i]
    if kind >= R_PC32() {
        elf_ref_apply_x64(l, at, kind, to, place, add)
        return
    }
    if kind >= R_VARPAGE() {
        elf_var_apply(l, at, kind, to, place, add)
        return
    }
    mut d = place + add - at
    if place == LINK_NO_PLACE() {
        if kind != R_HERE32() || l.rows.stub.d[to] == 0 {
            link_fail(l, "a distance to a symbol outside of the image is asked for")
            return
        }
        d = link_row_branch(l, to) + add - at
    }
    if kind == R_HERE() {
        set_u64(l.out, at, d)
    } else if kind == R_HERE32() {
        if d < 0 - 0x80000000 || d >= 0x80000000 { link_ref_far(l, at) }
        set_u32(l.out, at, d)
    } else if kind == R_NEAR21() {
        if d < 0 - 0x100000 || d >= 0x100000 { link_ref_far(l, at) }
        set_u32(l.out, at, (get_u32(l.out, at) & 0x9F00001F) + ((d & 3) << 29) + (((d >> 2) & 0x7FFFF) << 5))
    } else {
        let bits = if kind == R_NEAR19() { 19 } else { 14 }
        let mask = ((1 << bits) - 1) << 5
        if (d & 3) != 0 || d < 0 - (2 << bits) || d >= (2 << bits) { link_ref_far(l, at) }
        set_u32(l.out, at, (get_u32(l.out, at) & ~mask) + ((d << 3) & mask))
    }
}

fn elf_ref_apply_x64(mut l: Link, at: int, kind: int, to: int, place: int, add: int) {
    if kind == R_CELLPC32() || (kind == R_GOTPC32() && place == LINK_NO_PLACE()) {
        link_ref_near(l, at, link_cell_place(l, to) + add)
    } else if kind == R_GOTPC32() {
        link_ref_near_direct(l, at, place)
    } else if kind == R_PC32() {
        if place != LINK_NO_PLACE() {
            link_ref_near(l, at, place + add)
        } else if link_fail(l, "a distance to a symbol outside of the image is asked for: ") {
            link_put_row(l.msg, l, to)
        }
    } else {
        // A number: the file that defines it may come after the one that uses it
        let v = l.rows.off.d[to] + add
        let low = if kind == R_ABS32() { 0 - 0x80000000 } else { 0 }
        if l.rows.piece.d[to] != ROW_NUMBER() {
            if link_fail(l, "an address is wanted in four bytes: ") { link_put_row(l.msg, l, to) }
        } else if v < low || v > low + 0xFFFFFFFF {
            if link_fail(l, "a number does not fit into four bytes: ") { link_put_row(l.msg, l, to) }
        } else {
            set_u32(l.out, at, v)
        }
    }
}

// ---- thread variables -----------------------------------------------------------------------------------
// The register TPIDR_EL0 of a thread points to two words of the system, behind them stand the variables of
// the program. So their distance is a constant in a program; in a library the system fills it in at the start
fn elf_var_offset(l: Link, place: int) -> int {
    mut align = 1
    mut s = 0
    while s < l.secs.seg.n {
        let kind = l.secs.kind.d[s] & 255
        if kind == SEC_VALUES() || kind == SEC_VALUES_ZERO() { align = max2(align, l.secs.align.d[s]) }
        s += 1
    }
    return link_align(16, align) + place - link_values(l)
}

// The eight bytes at `at` hold the distance of the thread variable whose first value is at a place
fn elf_fix_var(mut l: Link, at: int, place: int) {
    if !l.opts.dylib {
        set_u64(l.out, at, elf_var_offset(l, place))
        return
    }
    ints_push(l.fixes.at, at)
    ints_push(l.fixes.to, place - link_values(l))
    ints_push(l.fixes.add, FIX_VAR())
}

fn elf_var_apply(mut l: Link, at: int, kind: int, to: int, place: int, add: int) {
    mut known = l.rows.piece.d[to] >= 0
    if known { known = link_is_value(l, l.rows.piece.d[to]) }
    if !known {
        if link_fail(l, "a thread variable of another library is asked for: ") { link_put_row(l.msg, l, to) }
        return
    }
    if kind == R_VARPAGE() {
        link_ref_page(l, at, link_cell_place(l, to))
        return
    }
    if kind == R_VARLOW() {
        link_ref_low(l, at, link_cell_place(l, to))
        return
    }
    if l.opts.dylib {
        if link_fail(l, "the files of a library have to be compiled with -ftls-model=initial-exec because of the thread variable ") { link_put_row(l.msg, l, to) }
        return
    }
    let d = elf_var_offset(l, place) + add
    if d < 0 || d >= 0x1000000 {
        link_ref_far(l, at)
        return
    }
    if kind == R_VARHIGH() {
        set_u32(l.out, at, (get_u32(l.out, at) & 0xFFC003FF) + ((d >> 12) << 10))
    } else if kind == R_VARREST() {
        link_ref_low(l, at, d)
    } else if kind == R_VARCALL() {
        // The four instructions that ask the system become movz, movk and two that do nothing; the
        // distance stands in x0 behind them as before
        set_u32(l.out, at, 0xD2A00000 + ((d >> 16) << 5))
    } else if kind == R_VARCALL() + 1 {
        set_u32(l.out, at, 0xF2800000 + ((d & 0xFFFF) << 5))
    } else {
        set_u32(l.out, at, 0xD503201F)
    }
}

// ---- libraries -------------------------------------------------------------------------------------------------
// Libraries of a program have numbers: the five of the C library, then those the author gave. When a program is
// linked on another system, or on a Linux with a newer C library, the result is the same: what the C library
// exports, and since when, stands in elf_names.r
fn ELF_LIBS() -> int { return 5 }

fn elf_lib_name(mut l: Link, n: int) -> int {
    if n == 0 { return name_of_str(l.names, "libc.so.6") }
    if n == 1 { return name_of_str(l.names, "libm.so.6") }
    if n == 2 { return name_of_str(l.names, "libpthread.so.0") }
    if n == 3 { return name_of_str(l.names, "libdl.so.2") }
    if n == 4 { return name_of_str(l.names, "librt.so.1") }
    return l.libs.name.d[n - ELF_LIBS() + 1]
}

// Reads the names of the C library, once: l.find.system = 1 + number of the library + 8 * minor version
fn elf_known(mut l: Link) {
    if l.find.system.n > 0 { return }
    mut b = bytes_new(16384)
    mut text = bytes_new(100)
    for lib in irange(0, ELF_LIBS()) {
        for version in irange(17, 32) {
            b.n = 0
            elf_names(b, lib, version)
            mut p = 0
            while p + 2 <= b.n {
                text.n = b.d[p] - 35
                let n = b.d[p + 1] - 35
                put_slice(text, b.d, p + 2, n)
                p += 2 + n
                let name = name_of(l.names, text.d, 0, text.n)
                while l.find.system.n <= name { ints_push(l.find.system, 0) }
                l.find.system.d[name] = 1 + lib + 8 * version
            }
        }
    }
}

// The name of a version of the C library
fn elf_version(mut l: Link, minor: int) -> int {
    l.text.n = 0
    put_str(l.text, "GLIBC_2.")
    put_int(l.text, minor)
    return name_of(l.names, l.text.d, 0, l.text.n)
}

// Finds the library of every symbol nobody defines: rows.lib = its number + 1. The C library goes first for
// the runtime and last for everybody else
fn elf_imports(mut l: Link) {
    mut r = 0
    while r < l.rows.name.n {
        let f = l.rows.flags.d[r]
        if (f & SYM_USED()) != 0 && l.rows.piece.d[r] == ROW_NOWHERE() {
            let name = l.rows.name.d[r]
            mut lib = 0
            if name >= 0 && name < l.find.lib.n { lib = l.find.lib.d[name] }
            if lib > 0 { lib += ELF_LIBS() - 1 }
            if name >= 0 && name < l.find.system.n && (lib == 0 || (f & SYM_SYSTEM()) != 0) {
                if l.find.system.d[name] > 0 { lib = 1 + ((l.find.system.d[name] - 1) & 7) }
            }
            l.rows.lib.d[r] = lib
            if lib == 0 && (f & SYM_OPTIONAL()) == 0 { link_missing(l, r) }
        }
        r += 1
    }
}

// Name of the version of an imported symbol, 0 = its library has none
fn elf_row_version(mut l: Link, r: int) -> int {
    let name = l.rows.name.d[r]
    if l.rows.lib.d[r] <= ELF_LIBS() { return elf_version(l, (l.find.system.d[name] - 1) >> 3) }
    return l.find.version.d[name]
}

// Adds a library: a path, or a name alone. "z", "libz.so" and "libz.so.1" are looked for where Linux keeps
// its libraries, so this works on Linux only; a path works everywhere. The C library is always there
fn elf_library(mut h: Host, mut l: Link, path: str) -> bool {
    if l.opts.windows {
        if link_fail(l, "libraries cannot be added to a program for Windows: ") { put_str(l.msg, path) }
        return false
    }
    mut b = bytes_new(len(path) + 64)
    put_str(b, path)
    mut cut = 0                         // behind the last slash
    mut dot = false
    for i in irange(0, b.n) {
        if b.d[i] == 47 { cut = i + 1 }
        if b.d[i] == 46 { dot = true }
    }
    if cut > 0 {
        if elf_lib_try(h, l, b) { return true }
    } else {
        mut t = bytes_new(b.n + 64)
        if !dot { put_str(t, "lib") }
        put_slice(t, b.d, 0, b.n)
        if !dot { put_str(t, ".so") }
        if link_text_starts(t, "libc.so") || link_text_starts(t, "libm.so") || link_text_starts(t, "libpthread.so") || link_text_starts(t, "libdl.so") || link_text_starts(t, "librt.so") { return true }
        for i in irange(0, 4) {
            mut full = bytes_new(b.n + 64)
            put_str(full, if i == 0 { "/usr/lib/aarch64-linux-gnu/" } else if i == 1 { "/lib/aarch64-linux-gnu/" } else if i == 2 { "/usr/lib64/" } else { "/usr/lib/" })
            put_slice(full, t.d, 0, t.n)
            if elf_lib_try(h, l, full) { return true }
        }
    }
    if link_fail(l, "there is no library ") {
        put_str(l.msg, path)
        put_str(l.msg, " for Linux on ARM64")
        if cut == 0 && !l.sys.linux { put_str(l.msg, "; on another system its path has to be given") }
    }
    return false
}

fn link_text_starts(b: Bytes, s: str) -> bool {
    if b.n < len(s) { return false }
    for i in irange(0, len(s)) {
        if b.d[i] != s[i] { return false }
    }
    return true
}

fn elf_lib_try(mut h: Host, mut l: Link, mut path: Bytes) -> bool {
    put(path, 0)
    path.n -= 1
    let at = l.files.bytes.n
    let size = link_file_append(h, l, path)
    if size < 0 { return false }
    let id = name_of(l.names, path.d, 0, path.n)
    // The caller tells what is wrong, by its name
    let before = l.bad
    let good = elf_lib_enter(l, at, size, id)
    if before == 0 { l.bad = 0 }
    return good
}

// Reads what a library at a place of l.files exports and enters it. false = it is none for this processor
fn elf_lib_enter(mut l: Link, at: int, size: int, path: int) -> bool {
    mut f = obj_file_new()
    f.file = 0 - 1
    f.at = at
    f.size = size
    if !obj_has(f, 0, 64) { return false }
    if obj_u32(l, f, 0) != ELF_MAGIC() || (obj_u32(l, f, 4) & 0xFFFFFF) != 0x010102 || elf_u16(l, f, 16) != 3 || elf_u16(l, f, 18) != elf_cpu(l) { return false }
    let n = elf_count(l, f)
    // Its symbols, their versions, the names of these, and what the dynamic linker reads
    mut syms = 0
    mut vers = 0
    mut defs = 0
    mut tags = 0
    for i in irange(0, n) {
        let p = obj_u64(l, f, 40) + ELF_SEC() * i
        let tag = obj_u32(l, f, p + 4)
        if tag == 11 { syms = p }
        if tag == 0x6FFFFFFF { vers = p }
        if tag == 0x6FFFFFFD { defs = p }
        if tag == 6 { tags = p }
    }
    if syms == 0 || l.bad != 0 { return false }
    elf_symtab(l, f, syms, n)
    if l.bad != 0 { return false }
    mut names = ints_new(16)
    if defs != 0 { elf_lib_versions(l, f, defs, names) }
    let name = elf_lib_soname(l, f, tags, path)
    let lib = link_lib_new(l, name, path, 0, 0 - 1, 0, 0, 0)
    let table = if vers != 0 { obj_u64(l, f, vers + 24) } else { 0 }
    let versioned = vers != 0 && obj_has(f, table, 2 * f.nsyms)
    for i in irange(1, f.nsyms) {
        let p = f.syms + ELF_SYM() * i
        let text = obj_u32(l, f, p)
        let tag = l.files.bytes.d[at + p + 4]
        let v = if versioned { elf_u16(l, f, table + 2 * i) } else { 1 }
        // Global and defined; an older version of a symbol is hidden
        if tag >= 16 && elf_u16(l, f, p + 6) != 0 && text < f.texts_size && v > 0 && v < 0x8000 { elf_lib_symbol(l, f, text, lib, if v < names.n { names.d[v] } else { 0 }) }
    }
    return true
}

fn elf_lib_symbol(mut l: Link, f: ObjFile, text: int, lib: int, version: int) {
    let place = f.at + f.texts + text
    let name = name_of(l.names, l.files.bytes.d, place, obj_text_size(l, place))
    while l.find.lib.n <= name {
        ints_push(l.find.lib, 0)
        ints_push(l.find.version, 0)
    }
    if l.find.lib.d[name] != 0 { return }
    l.find.lib.d[name] = lib + 1
    l.find.version.d[name] = version
}

// names: by number of a version its name
fn elf_lib_versions(mut l: Link, f: ObjFile, defs: int, mut names: Ints) {
    let at = obj_u64(l, f, defs + 24)
    let size = obj_u64(l, f, defs + 32)
    if !obj_has(f, at, size) { return }
    mut p = at
    mut turns = 0
    while p >= at && p + 28 <= at + size && turns < 32768 {
        let number = elf_u16(l, f, p + 4) & 0x7FFF
        let aux = p + obj_u32(l, f, p + 12)
        if aux + 8 <= at + size && number > 1 {
            let text = obj_u32(l, f, aux)
            while names.n <= number { ints_push(names, 0) }
            if text < f.texts_size { names.d[number] = name_of(l.names, l.files.bytes.d, f.at + f.texts + text, obj_text_size(l, f.at + f.texts + text)) }
        }
        let step = obj_u32(l, f, p + 16)
        if step == 0 { return }
        p += step
        turns += 1
    }
}

// The name programs ask for: what the library calls itself, or that of its file
fn elf_lib_soname(mut l: Link, f: ObjFile, tags: int, path: int) -> int {
    let at = if tags != 0 { obj_u64(l, f, tags + 24) } else { 0 }
    let size = if tags != 0 { obj_u64(l, f, tags + 32) } else { 0 }
    mut p = at
    while obj_has(f, at, size) && p + 16 <= at + size {
        let text = obj_u64(l, f, p + 8)
        if obj_u64(l, f, p) == 14 && text >= 0 && text < f.texts_size { return name_of(l.names, l.files.bytes.d, f.at + f.texts + text, obj_text_size(l, f.at + f.texts + text)) }
        p += 16
    }
    let start = l.names.start.d[path]
    let end = start + l.names.size.d[path]
    mut cut = start
    for i in irange(start, end) {
        if l.names.text.d[i] == 47 { cut = i + 1 }
    }
    l.text.n = 0
    put_slice(l.text, l.names.text.d, cut, end - cut)
    return name_of(l.names, l.text.d, 0, l.text.n)
}

// ---- programs and libraries on the disk ------------------------------------------------------------------------
// A file begins with its header and what the dynamic linker reads: symbols, their versions, addresses to fill in.
// Code and constants follow, then the segment that is read only as soon as these addresses are known, then data.
// In memory each segment has pages of 64 KiB of its own, in the file they follow each other without a gap. Tables
// for the debugger stand at the end
struct ElfFile {
    head: Bytes, nsegs: int,            // header and table of segments
    secs: Bytes, nsecs: int,            // table of sections
    names: Bytes,                       // their names
    tags: Bytes,                         // what the dynamic linker reads first
    texts: Bytes, text: Ints,           // names for it; by name in l.names the place there
    rows: Ints, num: Ints,              // the symbols it sees: rows from number 1 on; by row its number
    nundef: int,                        // the first so many come from libraries
    ver: Ints,                          // by symbol: the number of its version
    vers: Ints, libs: Ints,             // versions from number 2 on: name, library
    size: Ints,                         // by row: bytes of an exported function of the module
    note_at: int, hash_at: int, syms_at: int, texts_at: int, vers_at: int, need_at: int, need_n: int,
    rels_at: int, room: int, nrels: int, nplaces: int,      // room = most references there can be
    first: int, begin: int, fini: int,  // rows: what the program starts with, what the system starts with, what ends a library
    inits: int,                         // place of the routine that calls the constructors, 0 = there are none
    dynamic: int, last: int             // pieces: tags, the address of what is called when a library goes
}

fn elf_new() -> ElfFile {
    return ElfFile {
        head: bytes_new(1024), nsegs: 0, secs: bytes_new(4096), nsecs: 0, names: bytes_new(512), tags: bytes_new(512),
        texts: bytes_new(4096), text: ints_new(64), rows: ints_new(64), num: ints_new(64), nundef: 0, ver: ints_new(64),
        vers: ints_new(8), libs: ints_new(8), size: ints_new(64),
        note_at: 0, hash_at: 0, syms_at: 0, texts_at: 0, vers_at: 0, need_at: 0, need_n: 0, rels_at: 0, room: 0, nrels: 0, nplaces: 0,
        first: 0 - 1, begin: 0 - 1, fini: 0 - 1, inits: 0, dynamic: 0, last: 0
    }
}

fn elf_set_u16(mut b: Bytes, at: int, v: int) {
    b.d[at] = v & 255
    b.d[at + 1] = (v >> 8) & 255
}

fn elf_put_u16(mut b: Bytes, v: int) {
    put(b, v)
    put(b, v >> 8)
}

// The place in the file of a segment or of something in it: they lie closer together than in memory
fn elf_shift(l: Link, seg: int) -> int {
    let first = l.segs.at.d[1] - l.segs.end.d[0]
    if seg == SEG_CODE() { return 0 }
    return if seg == SEG_CONST() { first } else { first + l.segs.at.d[2] - l.segs.end.d[1] }
}

fn elf_file_place(l: Link, seg: int, place: int) -> int { return place - elf_shift(l, seg) }

// Place of a name among the names for the dynamic linker
fn elf_text(l: Link, mut x: ElfFile, name: int) -> int {
    if x.texts.n == 0 { put(x.texts, 0) }
    while x.text.n <= name { ints_push(x.text, 0) }
    if x.text.d[name] == 0 && l.names.size.d[name] > 0 {
        x.text.d[name] = x.texts.n
        put_name(x.texts, l.names, name)
        put(x.texts, 0)
    }
    return x.text.d[name]
}

// The hash the format prescribes for names
fn elf_hash(l: Link, name: int) -> int {
    let at = l.names.start.d[name]
    let n = l.names.size.d[name]
    mut h = 0
    mut i = 0
    while i < n {
        h = (h << 4) + l.names.text.d[at + i]
        h = (h ^ ((h & 0xF0000000) >> 24)) & 0x0FFFFFFF
        i += 1
    }
    return h
}

// Symbols for the dynamic linker: those of libraries, then the exported ones
fn elf_dynamic_symbols(mut l: Link, m: Ir, o: Obj, mut x: ElfFile) {
    let n = l.rows.name.n
    ints_fill(x.num, n, 0)
    ints_fill(x.size, n, 0)
    mut r = 0
    while r < n {
        if l.rows.lib.d[r] > 0 && (l.rows.flags.d[r] & SYM_USED()) != 0 {
            x.num.d[r] = ints_push(x.rows, r) + 1
            elf_text(l, x, l.rows.name.d[r])
            ints_push(x.ver, elf_ask_version(l, x, l.rows.lib.d[r] - 1, elf_row_version(l, r)))
        }
        r += 1
    }
    x.nundef = x.rows.n
    r = 0
    while r < n {
        if mach_row_exported(l, r) {
            x.num.d[r] = ints_push(x.rows, r) + 1
            elf_text(l, x, l.rows.name.d[r])
            ints_push(x.ver, 1)
        }
        r += 1
    }
    mut i = 0
    while i < m.fun.n && x.rows.n > x.nundef {
        if (m.fun.attr[i] & A_EXPORT()) != 0 && obj_sym_known(o, m.fun.name[i]) {
            let row = link_row_named(l, link_c_name(l, m, m.fun.name[i]), 0 - 1)
            if row < n { x.size.d[row] = o.syms.size.d[m.fun.name[i]] }
        }
        i += 1
    }
}

// Number of a version of a library, 1 = none is asked for
fn elf_ask_version(l: Link, mut x: ElfFile, lib: int, version: int) -> int {
    if version == 0 { return 1 }
    mut i = 0
    while i < x.vers.n {
        if x.vers.d[i] == version && x.libs.d[i] == lib { return i + 2 }
        i += 1
    }
    elf_text(l, x, version)
    ints_push(x.libs, lib)
    return ints_push(x.vers, version) + 2
}

// The section of constructors or destructors, -1 = there are none
fn elf_array(l: Link, kind: int) -> int {
    mut s = 0
    while s < l.secs.seg.n {
        if (l.secs.kind.d[s] & 255) == kind && l.secs.first.d[s] >= 0 { return s }
        s += 1
    }
    return 0 - 1
}

fn elf_put_tag(mut x: ElfFile, tag: int, value: int) {
    put_u64(x.tags, tag)
    put_u64(x.tags, value)
}

fn elf_put_array(l: Link, mut x: ElfFile, kind: int, tag: int, size_tag: int) {
    let s = elf_array(l, kind)
    if s < 0 { return }
    elf_put_tag(x, tag, l.secs.at.d[s])
    elf_put_tag(x, size_tag, l.secs.size.d[s])
}

// Written twice: the first time only its length matters
fn elf_put_dynamic(mut l: Link, mut x: ElfFile) {
    let dylib = l.opts.dylib
    x.tags.n = 0
    // The libraries of the author first, the C library last: names without versions are looked for in this order
    mut i = ELF_LIBS()
    while i < l.libs.name.n + ELF_LIBS() - 1 {
        elf_put_tag(x, 1, elf_text(l, x, elf_lib_name(l, i)))
        i += 1
    }
    i = ELF_LIBS() - 1
    while i >= 0 {
        mut used = i == 0
        mut r = 0
        while r < x.nundef && !used {
            used = l.rows.lib.d[x.rows.d[r]] == i + 1
            r += 1
        }
        if used { elf_put_tag(x, 1, elf_text(l, x, elf_lib_name(l, i))) }
        i -= 1
    }
    if dylib { elf_put_tag(x, 14, elf_text(l, x, name_of(l.names, l.opts.install.d, 0, l.opts.install.n))) }
    if l.opts.rpaths.n > 0 {
        l.text.n = 0
        i = 0
        while i < l.opts.rpaths.n {
            if i > 0 { put(l.text, 58) }
            put_name(l.text, l.names, l.opts.rpaths.d[i])
            i += 1
        }
        elf_put_tag(x, 29, elf_text(l, x, name_of(l.names, l.text.d, 0, l.text.n)))
    }
    elf_put_tag(x, 4, x.hash_at)
    elf_put_tag(x, 5, x.texts_at)
    elf_put_tag(x, 6, x.syms_at)
    elf_put_tag(x, 10, x.texts.n)
    elf_put_tag(x, 11, ELF_SYM())
    elf_put_tag(x, 7, x.rels_at)
    elf_put_tag(x, 8, ELF_REL() * x.nrels)
    elf_put_tag(x, 9, ELF_REL())
    elf_put_tag(x, 0x6FFFFFF9, x.nplaces)
    elf_put_tag(x, 0x6FFFFFF0, x.vers_at)
    if x.vers.n > 0 {
        elf_put_tag(x, 0x6FFFFFFE, x.need_at)
        elf_put_tag(x, 0x6FFFFFFF, elf_need_libs(x))
    }
    if dylib { elf_put_array(l, x, SEC_INITS(), 25, 27) }
    elf_put_array(l, x, SEC_FINIS(), 26, 28)
    // BIND_NOW: all addresses are filled in at the start, afterwards the segment is read only. Variables of
    // threads in a library have fixed places (STATIC_TLS); its own functions are its own (SYMBOLIC)
    elf_put_tag(x, 30, if dylib { 10 + (if link_values(l) != LINK_NO_PLACE() { 16 } else { 0 }) } else { 8 })
    elf_put_tag(x, 0x6FFFFFFB, if dylib { 1 } else { 0x08000001 })
    if !dylib { elf_put_tag(x, 21, 0) }         // a place for the debugger
    elf_put_tag(x, 0, 0)
}

// Number of libraries whose versions are asked for
fn elf_need_libs(x: ElfFile) -> int {
    mut n = 0
    mut i = 0
    while i < x.libs.n {
        if elf_need_is_first(x, i) { n += 1 }
        i += 1
    }
    return n
}

// Is this the first version of its library in the table?
fn elf_need_is_first(x: ElfFile, i: int) -> bool {
    mut k = 0
    while k < i {
        if x.libs.d[k] == x.libs.d[i] { return false }
        k += 1
    }
    return true
}

// The most references there can be: cells, addresses in data, the routine of a library
fn elf_room(l: Link, o: Obj) -> int {
    mut n = l.cells.n + 2
    mut i = 0
    while i < o.rels.kind.n {
        if o.rels.kind.d[i] == R_ABS() { n += 1 }
        i += 1
    }
    mut p = 0
    while p < l.pieces.sec.n {
        if l.pieces.live.d[p] != 0 {
            i = l.pieces.ref.d[p]
            let end = i + l.pieces.nref.d[p]
            while i < end {
                if l.refs.kind.d[i] == R_ABS() || l.refs.kind.d[i] == R_CELL() { n += 1 }
                i += 1
            }
        }
        p += 1
    }
    return n
}

fn ELF_INTERP_BYTES() -> int { return 27 }

// Places of all tables in front of the code
fn elf_measure(mut l: Link, mut x: ElfFile) {
    mut at = ELF_SEC() + 56 * x.nsegs
    if !l.opts.dylib { at += ELF_INTERP_BYTES() }
    x.note_at = link_align(at, 4)
    x.hash_at = link_align(x.note_at + 36, 8)
    x.syms_at = link_align(x.hash_at + 4 * (3 + elf_buckets(x) + x.rows.n), 8)
    x.texts_at = x.syms_at + ELF_SYM() * (x.rows.n + 1)
    x.vers_at = link_align(x.texts_at + x.texts.n, 2)
    x.need_at = link_align(x.vers_at + 2 * (x.rows.n + 1), 8)
    x.need_n = 16 * elf_need_libs(x) + 16 * x.vers.n
    x.rels_at = x.need_at + x.need_n
    l.head = x.rels_at + ELF_REL() * x.room
}

fn elf_buckets(x: ElfFile) -> int { return max2(x.rows.n - x.nundef, 1) }

// ---- header and table of segments ----
fn elf_put_segment(mut x: ElfFile, tag: int, rights: int, at: int, place: int, bytes: int, size: int, align: int) {
    put_u32(x.head, tag)
    put_u32(x.head, rights)
    put_u64(x.head, at)
    put_u64(x.head, place)
    put_u64(x.head, place)
    put_u64(x.head, bytes)
    put_u64(x.head, size)
    put_u64(x.head, align)
    x.nsegs += 1
}

// Written twice: the first time only the number of segments matters
fn elf_put_head(mut l: Link, mut x: ElfFile, start: int, sections: int) {
    let dylib = l.opts.dylib
    let count = x.nsegs
    let rights = 6                      // to read and write; 5 is to read and execute
    x.head.n = 0
    x.nsegs = 0
    put_u32(x.head, ELF_MAGIC())
    put_u32(x.head, 0x00010102)
    put_u64(x.head, 0)
    elf_put_u16(x.head, 3)              // position independent
    elf_put_u16(x.head, ELF_CPU())
    put_u32(x.head, 1)
    put_u64(x.head, start)
    put_u64(x.head, 64)
    put_u64(x.head, sections)
    put_u32(x.head, 0)
    elf_put_u16(x.head, 64)
    elf_put_u16(x.head, 56)
    elf_put_u16(x.head, count)
    elf_put_u16(x.head, ELF_SEC())
    elf_put_u16(x.head, x.nsecs)
    elf_put_u16(x.head, max2(x.nsecs - 1, 0))
    if !dylib {
        elf_put_segment(x, 6, 4, 64, 64, 56 * count, 56 * count, 8)
        elf_put_segment(x, 3, 4, 64 + 56 * count, 64 + 56 * count, ELF_INTERP_BYTES(), ELF_INTERP_BYTES(), 1)
    }
    elf_put_segment(x, 1, 5, 0, 0, l.segs.fill.d[0], l.segs.end.d[0], l.page)
    // Up to the end of its last page of 64 KiB, so that all of it can become read only
    let fixed = l.segs.at.d[1]
    let fixed_at = elf_file_place(l, 1, fixed)
    let fixed_size = link_align(l.segs.end.d[1], l.page) - fixed
    elf_put_segment(x, 1, rights, fixed_at, fixed, l.segs.fill.d[1] - fixed, fixed_size, l.page)
    let data = l.segs.at.d[2]
    if l.segs.end.d[2] > data { elf_put_segment(x, 1, rights, elf_file_place(l, 2, data), data, l.segs.fill.d[2] - data, l.segs.end.d[2] - data, l.page) }
    let tags = l.pieces.at.d[x.dynamic]
    elf_put_segment(x, 2, rights, elf_file_place(l, 1, tags), tags, x.tags.n, x.tags.n, 8)
    elf_put_segment(x, 4, 4, x.note_at, x.note_at, 36, 36, 4)
    elf_put_values(l, x)
    elf_put_segment(x, 0x6474E551, rights, 0, 0, 0, 0, 16)       // the stack is not executable
    elf_put_segment(x, 0x6474E552, 4, fixed_at, fixed, l.segs.fill.d[1] - fixed, fixed_size, 1)
}

// First values of thread variables
fn elf_put_values(l: Link, mut x: ElfFile) {
    let from = link_values(l)
    if from == LINK_NO_PLACE() { return }
    mut fill = from
    mut end = from
    mut align = 1
    mut s = 0
    while s < l.secs.seg.n {
        let kind = l.secs.kind.d[s] & 255
        if (kind == SEC_VALUES() || kind == SEC_VALUES_ZERO()) && l.secs.size.d[s] > 0 {
            end = max2(end, l.secs.at.d[s] + l.secs.size.d[s])
            if kind == SEC_VALUES() { fill = max2(fill, l.secs.at.d[s] + l.secs.size.d[s]) }
            align = max2(align, l.secs.align.d[s])
        }
        s += 1
    }
    elf_put_segment(x, 7, 4, elf_file_place(l, 2, from), from, fill - from, end - from, align)
}

// ---- tables for the dynamic linker ----
fn elf_fill_tables(mut l: Link, mut x: ElfFile) {
    if !l.opts.dylib {
        mut b = bytes_new(32)
        put_str(b, "/lib/ld-linux-aarch64.so.1")
        put(b, 0)
        buf_copy(l.out.d, ELF_SEC() + 56 * x.nsegs, b.d, 0, b.n)
    }
    buf_copy(l.out.d, x.texts_at, x.texts.d, 0, x.texts.n)
    let buckets = elf_buckets(x)
    let chains = x.hash_at + 8 + 4 * buckets
    set_u32(l.out, x.hash_at, buckets)
    set_u32(l.out, x.hash_at + 4, x.rows.n + 1)
    mut i = 0
    while i < x.rows.n {
        let r = x.rows.d[i]
        let at = x.syms_at + ELF_SYM() * (i + 1)
        set_u32(l.out, at, x.text.d[l.rows.name.d[r]])
        if i < x.nundef {
            l.out.d[at + 4] = if (l.rows.flags.d[r] & SYM_OPTIONAL()) != 0 { 0x20 } else { 0x10 }
        } else {
            elf_set_symbol(l, x, at, r, 0x10)
            set_u64(l.out, at + 16, x.size.d[r])
            let b = x.hash_at + 8 + 4 * (elf_hash(l, l.rows.name.d[r]) % buckets)
            set_u32(l.out, chains + 4 * (i + 1), get_u32(l.out, b))
            set_u32(l.out, b, i + 1)
        }
        elf_set_u16(l.out, x.vers_at + 2 * (i + 1), x.ver.d[i])
        i += 1
    }
    elf_fill_versions(l, x)
    elf_fill_refs(l, x)
    elf_put_dynamic(l, x)
    buf_copy(l.out.d, l.pieces.at.d[x.dynamic], x.tags.d, 0, x.tags.n)
}

// Kind, section and value of a symbol inside of the image
fn elf_set_symbol(mut l: Link, x: ElfFile, at: int, r: int, bind: int) {
    let s = l.pieces.sec.d[l.rows.piece.d[r]]
    let value = link_is_value(l, l.rows.piece.d[r])
    let code = (l.secs.kind.d[s] & SEC_CODE()) != 0
    let weak = bind != 0 && (l.rows.flags.d[r] & SYM_WEAK()) != 0
    l.out.d[at + 4] = (if weak { 0x20 } else { bind }) + (if value { 6 } else if code { 2 } else { 1 })
    elf_set_u16(l.out, at + 6, elf_index(l, s))
    set_u64(l.out, at + 8, link_row_place(l, r) - (if value { link_values(l) } else { 0 }))
}

fn elf_fill_versions(mut l: Link, x: ElfFile) {
    mut at = x.need_at
    let end = at + x.need_n
    mut i = 0
    while i < x.vers.n {
        if elf_need_is_first(x, i) {
            // A library, behind it its versions
            let lib = x.libs.d[i]
            mut n = 0
            mut k = i
            while k < x.vers.n {
                if x.libs.d[k] == lib {
                    n += 1
                    let p = at + 16 * n
                    set_u32(l.out, p, elf_hash(l, x.vers.d[k]))
                    elf_set_u16(l.out, p + 6, k + 2)
                    set_u32(l.out, p + 8, x.text.d[x.vers.d[k]])
                    set_u32(l.out, p + 12, 16)
                }
                k += 1
            }
            set_u32(l.out, at + 16 * n + 12, 0)
            elf_set_u16(l.out, at, 1)
            elf_set_u16(l.out, at + 2, n)
            let name = elf_lib_name(l, lib)
            set_u32(l.out, at + 4, x.text.d[name])
            set_u32(l.out, at + 8, 16)
            let next = 16 + 16 * n
            set_u32(l.out, at + 12, if at + next < end { next } else { 0 })
            at += next
        }
        i += 1
    }
}

// Addresses that are filled in at the start: places in the image first, their number is told to the dynamic linker
fn elf_fill_refs(mut l: Link, mut x: ElfFile) {
    if l.fixes.at.n > x.room {
        link_fail(l, "the linker has miscounted the addresses of the image")
        return
    }
    let cells = if l.parts.cells >= 0 { link_part_place(l, l.parts.cells) } else { 0 }
    x.nrels = 0
    for turn in irange(0, 2) {
        mut i = 0
        while i < l.fixes.at.n {
            let to = l.fixes.to.d[i]
            let add = l.fixes.add.d[i]
            let plain = to >= 0 && add != FIX_VAR()
            if plain == (turn == 0) {
                let at = x.rels_at + ELF_REL() * x.nrels
                let place = l.fixes.at.d[i]
                set_u64(l.out, at, place)
                if plain {
                    set_u64(l.out, at + 8, 1027)                    // RELATIVE
                    set_u64(l.out, at + 16, to + (add << 56))
                } else if to >= 0 {
                    set_u64(l.out, at + 8, 1030)                    // TLS_TPREL
                    set_u64(l.out, at + 16, to)
                } else {
                    let cell = place >= cells && place < cells + 8 * l.cells.n
                    set_u64(l.out, at + 8, (x.num.d[0 - 1 - to] << 32) + (if cell { 1025 } else { 257 }))   // GLOB_DAT, ABS64
                    set_u64(l.out, at + 16, add)
                }
                x.nrels += 1
            }
            i += 1
        }
        if turn == 0 { x.nplaces = x.nrels }
    }
}

// ---- sections and symbols for the debugger ----
// Sections in front of those of the image: the tables above, a library has no name of a dynamic linker
fn elf_before(l: Link) -> int { return if l.opts.dylib { 7 } else { 8 } }

// Number of a section in the table
fn elf_index(l: Link, s: int) -> int { return elf_before(l) + l.secs.index.d[s] }

fn elf_put_section(mut x: ElfFile, tag: int, flags: int, place: int, at: int, size: int, align: int) {
    put_u32(x.secs, x.names.n)
    put_u32(x.secs, tag)
    put_u64(x.secs, flags)
    put_u64(x.secs, place)
    put_u64(x.secs, at)
    put_u64(x.secs, size)
    put_u64(x.secs, 0)
    put_u64(x.secs, align)
    put_u64(x.secs, 0)
    x.nsecs += 1
}

// The name of the section put last, the section it refers to, a number about it, bytes of a row
fn elf_put_section_name(mut x: ElfFile, name: str, link: int, info: int, row: int) {
    put_str(x.names, name)
    put(x.names, 0)
    let at = x.secs.n - ELF_SEC()
    set_u32(x.secs, at + 40, link)
    set_u32(x.secs, at + 44, info)
    set_u64(x.secs, at + 56, row)
}

fn elf_put_sections(mut l: Link, mut x: ElfFile, syms: int, nlocal: int, texts: int, texts_n: int) {
    let sym = elf_before(l) - 4
    let end = ELF_SEC() + 56 * x.nsegs
    x.secs.n = 0
    x.nsecs = 0
    x.names.n = 0
    elf_put_section(x, 0, 0, 0, 0, 0, 0)
    elf_put_section_name(x, "", 0, 0, 0)
    if !l.opts.dylib {
        elf_put_section(x, 1, 2, end, end, ELF_INTERP_BYTES(), 1)
        elf_put_section_name(x, ".interp", 0, 0, 0)
    }
    elf_put_section(x, 7, 2, x.note_at, x.note_at, 36, 4)
    elf_put_section_name(x, ".note.gnu.build-id", 0, 0, 0)
    elf_put_section(x, 5, 2, x.hash_at, x.hash_at, 4 * (3 + elf_buckets(x) + x.rows.n), 8)
    elf_put_section_name(x, ".hash", sym, 0, 4)
    elf_put_section(x, 11, 2, x.syms_at, x.syms_at, ELF_SYM() * (x.rows.n + 1), 8)
    elf_put_section_name(x, ".dynsym", sym + 1, 1, ELF_SYM())
    elf_put_section(x, 3, 2, x.texts_at, x.texts_at, x.texts.n, 1)
    elf_put_section_name(x, ".dynstr", 0, 0, 0)
    elf_put_section(x, 0x6FFFFFFF, 2, x.vers_at, x.vers_at, 2 * (x.rows.n + 1), 2)
    elf_put_section_name(x, ".gnu.version", sym, 0, 2)
    elf_put_section(x, 0x6FFFFFFE, 2, x.need_at, x.need_at, x.need_n, 8)
    elf_put_section_name(x, ".gnu.version_r", sym + 1, elf_need_libs(x), 0)
    elf_put_section(x, 4, 2, x.rels_at, x.rels_at, ELF_REL() * x.nrels, 8)
    elf_put_section_name(x, ".rela.dyn", sym, 0, ELF_REL())
    mut i = 0
    while i < l.segs.order.n {
        elf_put_image_section(l, x, l.segs.order.d[i], sym + 1)
        i += 1
    }
    if l.opts.names {
        elf_put_section(x, 2, 0, 0, syms, texts - syms, 8)
        elf_put_section_name(x, ".symtab", x.nsecs, nlocal, ELF_SYM())
        elf_put_section(x, 3, 0, 0, texts, texts_n, 1)
        elf_put_section_name(x, ".strtab", 0, 0, 0)
    }
}

fn elf_put_image_section(mut l: Link, mut x: ElfFile, s: int, texts: int) {
    let seg = l.secs.seg.d[s]
    let kind = l.secs.kind.d[s] & 255
    let zero = link_sec_is_zero(kind)
    let dynamic = s == l.pieces.sec.d[x.dynamic]
    let value = kind == SEC_VALUES() || kind == SEC_VALUES_ZERO()
    let tag = if zero { 8 } else if kind == SEC_INITS() { 14 } else if kind == SEC_FINIS() { 15 } else if dynamic { 6 } else { 1 }
    let flags = 2 + (if seg != SEG_CODE() { 1 } else { 0 }) + (if (l.secs.kind.d[s] & SEC_CODE()) != 0 { 4 } else { 0 }) + (if value { 0x400 } else { 0 })
    elf_put_section(x, tag, flags, l.secs.at.d[s], elf_file_place(l, seg, l.secs.at.d[s]), l.secs.size.d[s], l.secs.align.d[s])
    let name = l.secs.name.d[s]
    if name_is(l.names, name, "__const") {
        put_str(x.names, if seg == SEG_CODE() { ".rodata" } else { ".data.rel.ro" })
    } else if name_is(l.names, name, "__stubs") {
        put_str(x.names, ".plt")
    } else if link_name_starts(l.names, name, "__") {
        put(x.names, 46)
        put_slice(x.names, l.names.text.d, l.names.start.d[name] + 2, l.names.size.d[name] - 2)
    } else {
        put_name(x.names, l.names, name)
    }
    elf_put_section_name(x, "", if dynamic { texts } else { 0 }, 0, if dynamic { 16 } else if kind == SEC_CELLS() { 8 } else { 0 })
}

// Marks of compilers and assemblers are of no use to anybody: names that begin with $, a dot or L
fn elf_row_is_mark(l: Link, r: int) -> bool {
    let name = l.rows.name.d[r]
    let c = if name >= 0 { l.names.text.d[l.names.start.d[name]] } else { l.files.bytes.d[0 - 1 - name] }
    return c == 36 || c == 46 || c == 76 || c == 0
}

// All symbols, those only this file knows first; the number of these
fn elf_symbols_all(mut l: Link, m: Ir, o: Obj, x: ElfFile, mut b: Bytes) -> int {
    put(b, 0)
    for i in irange(0, 3) { put_u64(l.out, 0) }
    mut n = 1
    mut i = 0
    while i < o.funs.name.n && l.parts.text >= 0 {
        let f = fun_find(m, o.funs.name.d[i])
        mut shown = false
        if f >= 0 { shown = (m.fun.attr[f] & A_EXPORT()) != 0 }
        if !shown {
            put_u32(l.out, b.n)
            put_u32(l.out, 2 + (elf_index(l, l.pieces.sec.d[l.parts.text]) << 16))
            put_u64(l.out, link_part_place(l, l.parts.text) + o.funs.start.d[i])
            put_u64(l.out, o.funs.size.d[i])
            put_name(b, m.names, o.funs.name.d[i])
            put(b, 0)
            n += 1
        }
        i += 1
    }
    mut local = n
    for turn in irange(0, 2) {
        mut r = 0
        while r < l.rows.name.n {
            let p = l.rows.piece.d[r]
            mut there = p >= 0 && mach_row_exported(l, r) == (turn == 1)
            if there { there = l.pieces.live.d[p] != 0 && l.secs.size.d[l.pieces.sec.d[p]] > 0 && !elf_row_is_mark(l, r) }
            if there {
                let at = l.out.n
                put_u64(l.out, b.n)
                put_u64(l.out, 0)
                put_u64(l.out, x.size.d[r])
                elf_set_symbol(l, x, at, r, 16 * turn)
                link_put_row(b, l, r)
                put(b, 0)
                n += 1
            }
            r += 1
        }
        if turn == 0 { local = n }
    }
    return local
}

// ---- routines the linker writes itself ----
fn ELF_BEGIN_BYTES() -> int { return 52 }
fn ELF_MAIN_BYTES() -> int { return LINK_START_BYTES() + 4 }
fn ELF_INITS_BYTES() -> int { return 100 }

// The first instructions of a program. The C library is prepared by __libc_start_main(main, argc, argv,
// init, fini, rtld_fini, end of the stack), which calls init, then main, then exit. It gets a routine init
// of ours: up to version 2.33 nobody else calls the constructors of a program
fn elf_put_begin(mut l: Link, at: int, main: int, inits: int, begin: int) {
    set_u32(l.out, at, 0xD280001D)              // mov x29, #0
    set_u32(l.out, at + 4, 0xD280001E)          // mov x30, #0
    set_u32(l.out, at + 8, 0xAA0003E5)          // mov x5, x0
    set_u32(l.out, at + 12, 0xF94003E1)         // ldr x1, [sp]
    set_u32(l.out, at + 16, 0x910023E2)         // add x2, sp, #8
    set_u32(l.out, at + 20, 0x910003E6)         // mov x6, sp
    link_put_address(l, at + 24, 0, main)
    if inits != 0 {
        link_put_address(l, at + 32, 3, inits)
    } else {
        set_u32(l.out, at + 32, 0xD2800003)     // mov x3, #0
        set_u32(l.out, at + 36, 0xD503201F)     // nop
    }
    set_u32(l.out, at + 40, 0xD2800004)         // mov x4, #0
    set_u32(l.out, at + 44, 0x94000000)         // bl __libc_start_main
    link_ref_branch(l, at + 44, begin)
    set_u32(l.out, at + 48, 0xD4200000)         // brk #0
}

// Calls the constructors between two places with the arguments of main
fn elf_put_inits(mut l: Link, at: int, from: int, end: int) {
    set_u32(l.out, at, 0xA9BC7BFD)              // stp x29, x30, [sp, #-64]!
    set_u32(l.out, at + 4, 0x910003FD)          // mov x29, sp
    set_u32(l.out, at + 8, 0xA90153F3)          // stp x19, x20, [sp, #16]
    set_u32(l.out, at + 12, 0xA9025BF5)         // stp x21, x22, [sp, #32]
    set_u32(l.out, at + 16, 0xF9001BF7)         // str x23, [sp, #48]
    set_u32(l.out, at + 20, 0xAA0003F5)         // mov x21, x0
    set_u32(l.out, at + 24, 0xAA0103F6)         // mov x22, x1
    set_u32(l.out, at + 28, 0xAA0203F7)         // mov x23, x2
    link_put_address(l, at + 32, 19, from)
    link_put_address(l, at + 40, 20, end)
    set_u32(l.out, at + 48, 0xEB14027F)         // cmp x19, x20
    set_u32(l.out, at + 52, 0x540000E0)         // b.eq behind the loop
    set_u32(l.out, at + 56, 0xF8408669)         // ldr x9, [x19], #8
    set_u32(l.out, at + 60, 0xAA1503E0)         // mov x0, x21
    set_u32(l.out, at + 64, 0xAA1603E1)         // mov x1, x22
    set_u32(l.out, at + 68, 0xAA1703E2)         // mov x2, x23
    set_u32(l.out, at + 72, 0xD63F0120)         // blr x9
    set_u32(l.out, at + 76, 0x17FFFFF9)         // b to the comparison
    set_u32(l.out, at + 80, 0xF9401BF7)         // ldr x23, [sp, #48]
    set_u32(l.out, at + 84, 0xA9425BF5)         // ldp x21, x22, [sp, #32]
    set_u32(l.out, at + 88, 0xA94153F3)         // ldp x19, x20, [sp, #16]
    set_u32(l.out, at + 92, 0xA8C47BFD)         // ldp x29, x30, [sp], #64
    set_u32(l.out, at + 96, 0xD65F03C0)         // ret
}

// The symbols a file starts with. A program is entered through the C library
fn elf_first(mut l: Link, mut x: ElfFile, rush: bool) {
    if l.opts.dylib && !rush { return }
    let name = name_of_str(l.names, if l.opts.dylib { "rt_image_add" } else if rush { "rt_start" } else { "main" })
    x.first = link_row_named(l, name, 0 - 1)
    link_row_flag(l, x.first, SYM_USED())
    if l.opts.dylib { return }
    x.begin = link_row_named(l, name_of_str(l.names, "__libc_start_main"), 0 - 1)
    link_row_flag(l, x.begin, SYM_USED() + SYM_CALLED())
}

// Whoever has asked to be called at the end of the process is called when the library goes
fn elf_last(mut l: Link, mut x: ElfFile) {
    let exit = name_of_str(l.names, "__cxa_atexit")
    if !l.opts.dylib || exit >= l.find.row.n { return }
    let r = l.find.row.d[exit] - 1
    if r < 0 { return }
    if (l.rows.flags.d[r] & SYM_USED()) == 0 { return }
    x.fini = link_row_named(l, name_of_str(l.names, "__cxa_finalize"), 0 - 1)
    link_row_flag(l, x.fini, SYM_USED() + SYM_CALLED())
}

// Pieces the linker makes itself: the routines above, the information block, for a library the addresses of
// what is called when it is loaded and when it goes
fn elf_pieces(mut l: Link, m: Ir, o: Obj, mut x: ElfFile, rush: bool) {
    let dylib = l.opts.dylib
    let code = link_sec_named(l, SEG_CODE(), "__text", SEC_CODE(), 0)
    x.inits = b2i(!dylib && elf_array(l, SEC_INITS()) >= 0)
    mut size = if dylib { 0 } else { ELF_BEGIN_BYTES() + x.inits * ELF_INITS_BYTES() }
    if rush { size += if dylib { LINK_INIT_BYTES() } else { ELF_MAIN_BYTES() } }
    if x.fini >= 0 { size += LINK_INIT_BYTES() }
    l.parts.glue = link_piece_own(l, code, size, 4)
    if rush { link_info_new(l, m, o, link_sec_named(l, SEG_CODE(), "__rush_info", SEC_PLAIN(), 6)) }
    if rush && dylib { l.parts.inits = link_piece_own(l, link_sec_named(l, SEG_CONST(), "__init_array", SEC_INITS(), 2), 8, 8) }
    if x.fini >= 0 { x.last = link_piece_own(l, link_sec_named(l, SEG_CONST(), "__fini_array", SEC_FINIS(), 2), 8, 8) }
}

// Fills the pieces of elf_pieces; the place of the first instruction
fn elf_start(mut l: Link, o: Obj, x: ElfFile, entry: int, rush: bool) -> int {
    mut at = link_part_place(l, l.parts.glue)
    let info = if rush { link_part_place(l, l.parts.info) } else { 0 }
    if l.opts.dylib {
        if rush {
            link_put_init(l, at, info, link_row_place(l, x.first))
            link_fix_place(l, link_part_place(l, l.parts.inits), at)
            at += LINK_INIT_BYTES()
        }
        if x.fini >= 0 {
            link_put_init(l, at, 0, link_row_branch(l, x.fini))
            link_fix_place(l, link_part_place(l, x.last), at)
        }
        return 0
    }
    mut main = link_row_place(l, x.first)
    mut next = at + ELF_BEGIN_BYTES()
    if rush {
        set_u32(l.out, next, 0xD2800003)        // mov x3, #0: only macOS passes a fourth argument
        link_put_start(l, next + 4, info, link_part_place(l, l.parts.text) + o.syms.off.d[entry], main)
        main = next
        next += ELF_MAIN_BYTES()
    }
    if x.inits != 0 {
        let s = elf_array(l, SEC_INITS())
        elf_put_inits(l, next, l.secs.at.d[s], l.secs.at.d[s] + l.secs.size.d[s])
    }
    elf_put_begin(l, at, main, if x.inits != 0 { next } else { 0 }, link_row_branch(l, x.begin))
    return at
}

// ---- writing ----
// Moves the segments together and appends what only tools read
fn elf_finish(mut l: Link, m: Ir, o: Obj, mut x: ElfFile, start: int) {
    elf_fill_tables(l, x)
    if l.bad != 0 { return }
    for seg in irange(1, 3) {
        let from = l.segs.at.d[seg]
        buf_copy(l.out.d, elf_file_place(l, seg, from), l.out.d, from, l.segs.fill.d[seg] - from)
    }
    l.out.n = elf_file_place(l, 2, l.segs.fill.d[2])
    link_pad(l.out, 8)
    let syms = l.out.n
    mut b = bytes_new(4096)
    let nlocal = if l.opts.names { elf_symbols_all(l, m, o, x, b) } else { 0 }
    let texts = l.out.n
    put_slice(l.out, b.d, 0, b.n)
    elf_put_sections(l, x, syms, nlocal, texts, b.n)
    elf_put_section(x, 3, 0, 0, l.out.n, 0, 1)
    elf_put_section_name(x, ".shstrtab", 0, 0, 0)
    set_u64(x.secs, x.secs.n - ELF_SEC() + 32, x.names.n)
    put_slice(l.out, x.names.d, 0, x.names.n)
    link_pad(l.out, 8)
    let table = l.out.n
    put_slice(l.out, x.secs.d, 0, x.secs.n)
    elf_put_head(l, x, start, table)
    buf_copy(l.out.d, 0, x.head.d, 0, x.head.n)
    elf_identity(l, x)
}

// The note with the identity of the file, made of its hashes: the same program has the same one
fn elf_identity(mut l: Link, x: ElfFile) {
    set_u32(l.out, x.note_at, 4)
    set_u32(l.out, x.note_at + 4, 20)
    set_u32(l.out, x.note_at + 8, 3)
    set_u32(l.out, x.note_at + 12, 0x00554E47)  // GNU
    let end = l.out.n
    let pages = (end + 4095) / 4096
    let table = link_align(end, 64)
    bytes_room(l.out, 32 * pages + 256)
    mach_hash(l, 0, end, 4096, table)
    let sum = link_align(table + 32 * pages, 64)
    mach_hash(l, table, 32 * pages, link_align(32 * pages, 64), sum)
    buf_copy(l.out.d, x.note_at + 16, l.out.d, sum, 20)
}

// Links a program or a library for Linux and leaves the whole file in l.out: see link_make
fn elf_make(mut l: Link, m: Ir, o: Obj, entry: int) -> bool {
    if l.opts.x64 { return !link_fail(l, "programs for Linux are made for ARM64 only") }
    let rush = o.text.n > 0
    mut x = elf_new()
    link_begin(l, false)
    link_program(l, m, o, entry)
    if rush && !l.opts.dylib && entry < 0 { link_fail(l, "the program has no entry") }
    elf_first(l, x, rush)
    link_files(l)
    if l.bad != 0 { return false }
    if l.opts.dylib || l.opts.share { link_offers(l) }
    link_reach(l)
    elf_last(l, x)
    elf_known(l)
    elf_imports(l)
    if x.first >= 0 && l.bad == 0 {
        if l.rows.piece.d[x.first] < 0 {
            if link_fail(l, "the files do not define ") { link_put_row(l.msg, l, x.first) }
        }
    }
    link_cells(l)
    if l.bad != 0 { return false }
    elf_pieces(l, m, o, x, rush)
    elf_dynamic_symbols(l, m, o, x)
    x.room = elf_room(l, o)
    // Which sections and segments there are does not depend on the size of the tables in front of them
    elf_put_dynamic(l, x)
    x.dynamic = link_piece_own(l, link_sec_named(l, SEG_CONST(), "__dynamic", SEC_PLAIN(), 1), x.tags.n, 8)
    link_layout(l)
    elf_put_head(l, x, 0, 0)
    elf_measure(l, x)
    link_layout(l)
    if l.bad != 0 { return false }
    link_fill(l, m, o)
    link_refs(l)
    if l.bad != 0 { return false }
    let start = elf_start(l, o, x, entry, rush)
    if l.bad == 0 { elf_finish(l, m, o, x, start) }
    return l.bad == 0
}
