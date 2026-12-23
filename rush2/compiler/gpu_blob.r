// What a kernel looks like for the launchers (runtime/arm64/gpu.S for Metal, cuda.r for CUDA): one piece of read-only data
// with up to three texts for the compiler of the vendor, what must be true for the numbers of a launch for each of them, and
// the places in the source its checks belong to. Contract: docs/gpu.md, section 4.
//
//   mut b = gpu_blob_new()
//   gpu_blob_begin(b, GPU_METAL())
//   gpu_blob_level(b, text, rows, count, sites)    most assumptions first; the last level must have no condition
//   gpu_blob_end(b, m, name)                       name of the function in the texts. b.o is the blob
//
// Little endian, places are counted from the beginning of the blob:
//   0  "RushGPU1"            16 u32 target           24 u64 place of the name
//   8  u64 all bytes         20 u32 levels           32 u32 place, u32 bytes of the block with the sites
//   40 three levels of 48 bytes: u64 place and bytes of the text, place and number of the rows (gpu_range.r, 16 bytes each),
//      place and number of the checks (4 bytes each: where in that block the row of its site stands)
// The block has the form of an information block (docs/runtime.md, section 3) without code: only sites, files and strings.
// Name and texts end with a zero that is not counted, and so does the blob.

fn GPU_METAL() -> int { return 1 }
fn GPU_CUDA() -> int { return 2 }
fn GPU_LEVELS() -> int { return 3 }
fn GPU_BLOB_LEVELS() -> int { return 40 }       // place of the levels, bytes of one
fn GPU_BLOB_LEVEL() -> int { return 48 }

struct GpuBlob {
    o: Bytes,
    row: Ints, sites: Ints,             // by site of the module: number of its row + 1; the sites that have one
    string: Ints, strings: Ints,        // the same for names: place of the string
    file: Ints, files: Ints             // and for names of files: their number
}
fn gpu_blob_new() -> GpuBlob {
    return GpuBlob {
        o: bytes_new(16384), row: ints_new(256), sites: ints_new(32),
        string: ints_new(1024), strings: ints_new(64), file: ints_new(1024), files: ints_new(8)
    }
}

fn gpu_blob_begin(mut b: GpuBlob, target: int) {
    b.o.n = 0
    put_str(b.o, "RushGPU1")
    put_u64(b.o, 0)
    put_u32(b.o, target)
    while b.o.n < GPU_BLOB_LEVELS() + GPU_LEVELS() * GPU_BLOB_LEVEL() { put(b.o, 0) }
}

fn gpu_blob_word(mut o: Bytes, at: int, v: int) {
    set_u32(o, at, v)
    set_u32(o, at + 4, v >> 32)
}

fn gpu_blob_align(mut o: Bytes) { while (o.n & 7) != 0 { put(o, 0) } }

// The same text again needs less than before: its rows and sites take the place of those of the level before
fn gpu_blob_level(mut b: GpuBlob, text: Bytes, rows: Bytes, count: int, sites: Ints) {
    mut n = get_u32(b.o, 20)
    mut place = b.o.n
    if n > 0 {
        let before = GPU_BLOB_LEVELS() + (n - 1) * GPU_BLOB_LEVEL()
        if get_u32(b.o, before + 8) == text.n && gpu_blob_same(b.o, get_u32(b.o, before), text) {
            n -= 1
            place = get_u32(b.o, before)
            b.o.n = place + text.n + 1
        }
    }
    let row = GPU_BLOB_LEVELS() + n * GPU_BLOB_LEVEL()
    if place == b.o.n {
        put_slice(b.o, text.d, 0, text.n)
        put(b.o, 0)
    }
    gpu_blob_align(b.o)
    gpu_blob_word(b.o, row, place)
    gpu_blob_word(b.o, row + 8, text.n)
    gpu_blob_word(b.o, row + 16, b.o.n)
    gpu_blob_word(b.o, row + 24, count)
    put_slice(b.o, rows.d, 0, 16 * count)
    gpu_blob_word(b.o, row + 32, b.o.n)
    gpu_blob_word(b.o, row + 40, sites.n)
    for i in irange(0, sites.n) { put_u32(b.o, sites.d[i]) }        // gpu_blob_end puts the places of the rows here
    gpu_blob_align(b.o)
    set_u32(b.o, 20, n + 1)
}

fn gpu_blob_same(o: Bytes, at: int, text: Bytes) -> bool {
    mut i = 0
    while i < text.n {
        if o.d[at + i] != text.d[i] { return false }
        i += 1
    }
    return true
}

fn gpu_blob_end(mut b: GpuBlob, m: Ir, name: Bytes) {
    gpu_blob_word(b.o, 24, b.o.n)
    put_slice(b.o, name.d, 0, name.n)
    put(b.o, 0)
    gpu_blob_align(b.o)
    for i in irange(0, get_u32(b.o, 20)) {
        let level = GPU_BLOB_LEVELS() + i * GPU_BLOB_LEVEL()
        for j in irange(0, get_u32(b.o, level + 40)) {
            let at = get_u32(b.o, level + 32) + 4 * j
            let site = get_u32(b.o, at)
            while b.row.n <= site { ints_push(b.row, 0) }
            if b.row.d[site] == 0 { b.row.d[site] = ints_push(b.sites, site) + 1 }
            set_u32(b.o, at, INFO_HEAD() + 32 * (b.row.d[site] - 1))
        }
    }
    gpu_blob_info(b, m)
    put_u64(b.o, 0)
    gpu_blob_word(b.o, 8, b.o.n)
}

// ---- the places in the source --------------------------------------------------------------------------------------------------
fn INFO_HEAD() -> int { return 72 }

fn gpu_blob_info(mut b: GpuBlob, m: Ir) {
    let at = b.o.n
    put_str(b.o, "RUSHINF1")
    while b.o.n < at + INFO_HEAD() { put(b.o, 0) }
    ints_push(b.files, 0)
    b.strings.n = 1                                     // the first one is the empty string
    b.strings.d[0] = 4                                  // and holds the bytes of all of them
    for i in irange(0, b.sites.n) {
        let s = b.sites.d[i]
        // Text of RIR has numbers of sites without rows
        let known = s < m.sites.kind.n
        put_u32(b.o, if known { m.sites.kind.d[s] } else { 16 })
        put_u32(b.o, if known { gpu_blob_file(b, m.sites.file.d[s]) } else { 0 })
        put_u32(b.o, if known { m.sites.line.d[s] } else { 0 })
        put_u32(b.o, if known { m.sites.col.d[s] } else { 0 })
        put_u32(b.o, if known { gpu_blob_string(b, m, m.sites.text.d[s]) } else { 0 })
        put_u32(b.o, if known { gpu_blob_string(b, m, m.sites.left.d[s]) } else { 0 })
        put_u32(b.o, if known { gpu_blob_string(b, m, m.sites.right.d[s]) } else { 0 })
        put_u32(b.o, INFO_HEAD() + 32 * i)
        b.row.d[s] = 0
    }
    set_u32(b.o, at + 48, b.sites.n)
    set_u32(b.o, at + 52, INFO_HEAD())
    set_u32(b.o, at + 56, b.files.n)
    set_u32(b.o, at + 60, b.o.n - at)
    for f in irange(0, b.files.n) {
        put_u32(b.o, gpu_blob_string(b, m, b.files.d[f]))
        if f > 0 { b.file.d[b.files.d[f]] = 0 }
    }
    set_u32(b.o, at + 64, b.o.n - at)
    set_u32(b.o, at + 68, b.strings.d[0])
    put_u32(b.o, 0)
    for w in irange(1, b.strings.n) {
        let name = b.strings.d[w]
        put_u32(b.o, m.names.size.d[name])
        put_name(b.o, m.names, name)
        while (b.o.n & 3) != 0 { put(b.o, 0) }
        b.string.d[name] = 0
    }
    set_u32(b.o, 32, at)
    set_u32(b.o, 36, b.o.n - at)
    gpu_blob_align(b.o)
    b.sites.n = 0
    b.files.n = 0
}

// Place of the string of a name; the strings follow in the order of b.strings
fn gpu_blob_string(mut b: GpuBlob, m: Ir, name: int) -> int {
    if name == 0 { return 0 }
    while b.string.n <= name { ints_push(b.string, 0) }
    if b.string.d[name] == 0 {
        ints_push(b.strings, name)
        b.string.d[name] = b.strings.d[0]
        b.strings.d[0] += 4 + ((m.names.size.d[name] + 3) & (0 - 4))
    }
    return b.string.d[name]
}

// File 0 is the unknown one
fn gpu_blob_file(mut b: GpuBlob, name: int) -> int {
    if name == 0 { return 0 }
    while b.file.n <= name { ints_push(b.file, 0) }
    if b.file.d[name] == 0 { b.file.d[name] = ints_push(b.files, name) }
    return b.file.d[name]
}

// ---- the kernels of a program --------------------------------------------------------------------------------------------------
// The lowering adds a row for every loop that may run on the GPU. Afterwards the back end of the machine (msl_kernels, ptx_kernels)
// replaces the functions NAME$gpu by data: the blob, and the record NAME$launch the call of rt_gpu_loop names: four words,
// 0 (the launcher keeps the handle there), address and bytes of the blob, 1 = always on the GPU
struct GpuKernels {
    fun: Ints, always: Ints, rounds: Ints,      // function; 1 = whatever the size of the loop is; most rounds of loops of a thread
    first: Ints,                                // where its fields begin
    off: Ints, name: Ints, addr: Ints           // fields of the environment: offset, name for readers, 1 = an address
}
fn gpu_kernels_new() -> GpuKernels {
    return GpuKernels { fun: ints_new(16), always: ints_new(16), rounds: ints_new(16), first: ints_new(16), off: ints_new(64), name: ints_new(64), addr: ints_new(64) }
}
fn GPU_ROUNDS() -> int { return 1 << 24 }

fn gpu_kernel_add(mut ks: GpuKernels, fun: int, always: int, rounds: int) {
    ints_push(ks.fun, fun)
    ints_push(ks.always, always)
    ints_push(ks.rounds, if rounds < 1 { GPU_ROUNDS() } else { rounds })
    ints_push(ks.first, ks.off.n)
}

fn gpu_kernel_field(mut ks: GpuKernels, offset: int, name: int, address: int) {
    ints_push(ks.off, offset)
    ints_push(ks.name, name)
    ints_push(ks.addr, address)
}

// Offsets of the addresses in the environment of kernel i
fn gpu_kernel_addresses(ks: GpuKernels, i: int, mut out: Ints) {
    out.n = 0
    mut j = ks.first.d[i]
    let end = if i + 1 < ks.first.n { ks.first.d[i + 1] } else { ks.off.n }
    while j < end {
        if ks.addr.d[j] != 0 { ints_push(out, ks.off.d[j]) }
        j += 1
    }
}

// The name of the kernel's loop with something else behind it: NAME$gpu gives NAME$launch
fn gpu_name_with(mut m: Ir, name: int, tail: str) -> int {
    mut o = bytes_new(64)
    put_name(o, m.names, name)
    if o.n > 4 { if o.d[o.n - 4] == 36 && o.d[o.n - 3] == 103 && o.d[o.n - 2] == 112 && o.d[o.n - 1] == 117 { o.n -= 4 } }
    put_str(o, tail)
    return name_of(m.names, o.d, 0, o.n)
}

// Puts the blob of kernel i into the module and makes its record
fn gpu_kernel_data(ks: GpuKernels, mut m: Ir, i: int, blob: Bytes) {
    let name = m.fun.name[ks.fun.d[i]]
    let data = gpu_name_with(m, name, "$kernel")
    mut at = m.bytes.n
    put_slice(m.bytes, blob.d, 0, blob.n)
    dat_add(m, data, 8, at, blob.n, 0)
    at = m.bytes.n
    put_u64(m.bytes, 0)
    put_u64(m.bytes, 0)
    put_u64(m.bytes, blob.n)
    put_u64(m.bytes, ks.always.d[i])
    dat_add(m, gpu_name_with(m, name, "$launch"), 8, at, 32, 1)
    dat_ptr(m, 8, data)
    // Nobody compiles the function for the processor any more
    m.fun_of.d[name] = 0
    m.fun.first[ks.fun.d[i]] = 0 - 1
    m.fun.last[ks.fun.d[i]] = 0 - 1
}

// The copies of a kernel with everything expanded stand at the end of the module. gpu_cut takes them away
struct GpuMark { fun: int, blk: int, ins: int, pool: int }
fn gpu_mark(m: Ir) -> GpuMark { return GpuMark { fun: m.fun.n, blk: m.blk.n, ins: m.ins.n, pool: m.pool.n } }
fn gpu_cut(mut m: Ir, g: GpuMark) {
    mut f = g.fun
    while f < m.fun.n {
        m.fun_of.d[m.fun.name[f]] = 0
        f += 1
    }
    m.fun.n = g.fun
    m.blk.n = g.blk
    m.ins.n = g.ins
    m.pool.n = g.pool
}
