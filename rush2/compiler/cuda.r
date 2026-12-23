// The launcher for cards of NVIDIA. It needs only the library of the driver (525 or later), nothing of the toolkit, and
// loads it when the first kernel is wanted. docs/gpu.md, section 4.
//
//   mut c = cuda_new()
//   cuda_hooks(c, block_of, now, stop)     addresses of C functions: rt_block_of, rt_now, and one that says whether a task
//                                          has to end, asked with its number (0 = there is none)
//   cuda_open(c, path)                     true = there is a card; path = the library, "" = where the driver puts it
//   let k = cuda_kernel(c, text)           text from ptx.r; number of the kernel, -1 = see c.msg
//   cuda_launch(c, k, job)                 puts a launch behind those that are pending: 0, or 2 = see c.msg
//   cuda_wait(c, task)                     waits for all launches of the task. 0 = done, 1 = a check failed (c.rec: number
//                                          of the check, x, y, z, left, right of the first one), 2 = see c.msg, 3 = stopped
//   cuda_keep(c, address, bytes)           nobody changes this memory any more: it stays on the card
//   cuda_forget(c, word, block, bytes)     a block of the runtime goes away (rt_block_hook)
//   cuda_forget_range(c, address, bytes)   kept memory outside of blocks goes away
//   cuda_close(c)
//
// One thread at a time: the runtime takes its lock of the GPU around every call.
//
// job, 8 words: address and bytes of the environment, address and number of the rows of relocations, nx, ny, nz, task.
// A row: offset of an address in the environment, bytes behind it, mode: 1 read, 2 written, 4 all of it is overwritten.
//
// Where the memory is while a kernel runs:
//   the card reads the page tables of the host (Grace)    addresses stay as they are
//   integrated card (Jetson)                              blocks are registered, a kernel gets their address on the card
//   everything else                                       every block has a twin on the card. What a kernel reads is copied
//                                                         there once until the next wait, what it writes is copied back by
//                                                         the wait. No page faults, no managed memory: they cost more, and
//                                                         Windows does not have them
// When the card is full, twins go that no pending launch uses. If that is not enough, the kernel works on the memory of the
// host through the bus.
//
// All launches of all tasks since the last wait are one batch. Whoever waits first ends it: results go back to the host,
// and the verdict of the other tasks is kept until they ask.

struct CudaHooks { block_of: int, now: int, stop: int }
struct CudaState {
    open: int,                          // 0 = not tried, 1 = ready, 2 = there is no card, 3 = lost after a broken kernel
    how: int, driver: int, sm: int, total: int, cores: int, device: int,
    grid_y: int, grid_z: int,           // most blocks of threads in one launch
    ctx: int, stream: int,
    epoch: int,                         // number of the batch
    recs: int, recs_host: int, nrec: int,           // records of failed checks: on the card, where they arrive, how many are used
    queued: int, waiting: int,          // work since the last wait: expected ns of its launches, number of launches and copies
    since: int, turn: int,              // when its first launch was made (0 = there is none), number of the wait
    pinned: int,                        // registered bytes
    chunk: int, chunk_size: int, chunk_at: int,     // memory on the card for frames and long environments
    cut: int,                           // 1 = the last launch left parts out because a check of its task had failed
    label: int,                         // c.rec[6] tells it when a check of the next launch fails, see cuda_blob.r
    err: int
}
struct Cuda {
    h: i64_buf, f: i64_buf, out: i64_buf, w: i64_buf,           // words for calls, the functions, their results
    par: i64_buf, ptr: i64_buf, cfg: i64_buf, rel: i64_buf,     // parameters of the kernel, their addresses, the launch
    rec: i64_buf, empty: i64_buf, shape: i64_buf,               // sides of the blocks of threads
    name: Bytes, msg: Bytes, why: Bytes, log: u8_buf, texts: Bytes,      // why = reason of the last status 2
    k: Ints, d: Ints, gone: Ints,                               // kernels, blocks, free rows of d
    // Tables of ranges, see rows_at: address, bytes, ..
    kept: Ints,                         // .. on the card (0 = not now), batch
    have: Ints,                         // what the twins of blocks hold in this batch
    dirty: Ints,                        // .. card - host: what the next wait copies back
    staged: Ints,                       // .. card - host: memory outside of blocks in this batch
    outer: Ints,                        // the same for one launch, before it has a place
    cap: Ints,                          // CP_*: what a launch captures
    pool: Ints, old: Ints,              // bytes, on the card: spare pieces, and those that are spare after this batch
    parts: Ints,                        // PA_*: launches of this batch
    owe: Ints,                          // OW_*: tasks that have not heard yet how their launches ended
    who: CudaHooks, s: CudaState
}

fn CUDA_ENV_WORDS() -> int { return 512 }
fn CUDA_RECS() -> int { return 256 }                // launches with checks before somebody looks whether one failed
fn CUDA_REC_WORDS() -> int { return 5 }
fn CUDA_LONG() -> int { return 100000000 }          // ns a launch may take in one part
fn CUDA_FIRST() -> int { return 4096 }              // rounds of the first part of a kernel whose speed is not known: about as
                                                    // many as a card runs at the same time
fn CUDA_ROUNDS() -> int { return 4294967294 }       // rounds of a part: their number has 32 bits, all ones = none
fn CUDA_SLOW() -> int { return 1000000000000000 }   // femtoseconds: nothing counts as slower than a second for a round
fn CUDA_CHUNK() -> int { return 1048576 }

fn CM_DIRECT() -> int { return 1 }
fn CM_MAP() -> int { return 2 }
fn CM_COPY() -> int { return 3 }

// Rows of c.k, one for each kernel
fn KER_HASH() -> int { return 0 }
fn KER_HASH2() -> int { return 1 }
fn KER_AT() -> int { return 2 }           // its text in c.texts
fn KER_LEN() -> int { return 3 }
fn KER_FUN() -> int { return 4 }
fn KER_MODULE() -> int { return 5 }
fn KER_ENV() -> int { return 6 }
fn KER_BYREF() -> int { return 7 }
fn KER_DIMS() -> int { return 8 }
fn KER_CHECKS() -> int { return 9 }
fn KER_MOST() -> int { return 10 }        // threads of a block
fn KER_RATE() -> int { return 11 }        // femtoseconds for a round, 0 = not measured yet
fn KER_SEEN() -> int { return 12 }        // wait in which it was found slower
fn KER_SIZE() -> int { return 13 }

// Rows of c.d, one for each block the card has seen; the word of the block holds the number of the row + 1
fn D_START() -> int { return 0 }
fn D_BYTES() -> int { return 1 }
fn D_DEV() -> int { return 2 }
fn D_EPOCH() -> int { return 3 }        // the last batch that used it
fn D_KIND() -> int { return 4 }         // of the twin: TW_*
fn D_PIN() -> int { return 5 }          // 1 = the block is registered, 2 = the driver refused
fn D_MOVED() -> int { return 6 }        // bytes copied so far
fn D_SIZE() -> int { return 7 }
fn TW_NONE() -> int { return 0 }
fn TW_DEVICE() -> int { return 1 }
fn TW_MAPPED() -> int { return 2 }

// Rows of c.parts
fn PA_TASK() -> int { return 0 }
fn PA_REC() -> int { return 1 }         // number of its record, -1 = the kernel has no checks
fn PA_NX() -> int { return 2 }
fn PA_NY() -> int { return 3 }
fn PA_X() -> int { return 4 }           // where the part begins
fn PA_Y() -> int { return 5 }
fn PA_Z() -> int { return 6 }
fn PA_KERNEL() -> int { return 7 }
fn PA_LABEL() -> int { return 8 }       // c.s.label at the launch
fn PA_SIZE() -> int { return 9 }

// Rows of c.cap: address, bytes, ..
fn CP_MODE() -> int { return 2 }        // 0 = only read, 2 = written, 4 = overwritten, its old contents were not copied
fn CP_PLACE() -> int { return 3 }       // word of the environment
fn CP_BLOCK() -> int { return 4 }       // row of c.d, -1 = kept, or outside of blocks
fn CP_CARD() -> int { return 5 }        // address on the card
fn CP_SIZE() -> int { return 6 }

// Rows of c.owe: task, 1 2 or 3, the record, the label of the launch
fn OW_SIZE() -> int { return 9 }

// ---- the functions of the driver ----------------------------------------------------------------------------------------
fn DF_INIT() -> int { return 0 }
fn DF_VERSION() -> int { return 1 }
fn DF_COUNT() -> int { return 2 }
fn DF_DEVICE() -> int { return 3 }
fn DF_NAME() -> int { return 4 }
fn DF_ATTRIBUTE() -> int { return 5 }
fn DF_TOTAL() -> int { return 6 }
fn DF_FLAGS() -> int { return 7 }
fn DF_RETAIN() -> int { return 8 }
fn DF_RELEASE() -> int { return 9 }
fn DF_CURRENT() -> int { return 10 }
fn DF_LOAD() -> int { return 11 }
fn DF_FUNCTION() -> int { return 12 }
fn DF_UNLOAD() -> int { return 13 }
fn DF_FUN_ATTRIBUTE() -> int { return 14 }
fn DF_LAUNCH() -> int { return 15 }
fn DF_STREAM() -> int { return 16 }
fn DF_STREAM_END() -> int { return 17 }
fn DF_WAIT() -> int { return 18 }
fn DF_QUERY() -> int { return 19 }
fn DF_ALLOC() -> int { return 20 }
fn DF_FREE() -> int { return 21 }
fn DF_HOST_ALLOC() -> int { return 22 }
fn DF_HOST_FREE() -> int { return 23 }
fn DF_REGISTER() -> int { return 24 }
fn DF_UNREGISTER() -> int { return 25 }
fn DF_POINTER() -> int { return 26 }
fn DF_IN() -> int { return 27 }
fn DF_OUT() -> int { return 28 }
fn DF_ERROR() -> int { return 29 }
fn DF_ALL() -> int { return 30 }

fn cuda_fn_name(i: int) -> str {
    if i == DF_INIT() { return "cuInit" }
    if i == DF_VERSION() { return "cuDriverGetVersion" }
    if i == DF_COUNT() { return "cuDeviceGetCount" }
    if i == DF_DEVICE() { return "cuDeviceGet" }
    if i == DF_NAME() { return "cuDeviceGetName" }
    if i == DF_ATTRIBUTE() { return "cuDeviceGetAttribute" }
    if i == DF_TOTAL() { return "cuDeviceTotalMem" }
    if i == DF_FLAGS() { return "cuDevicePrimaryCtxSetFlags" }
    if i == DF_RETAIN() { return "cuDevicePrimaryCtxRetain" }
    if i == DF_RELEASE() { return "cuDevicePrimaryCtxRelease" }
    if i == DF_CURRENT() { return "cuCtxSetCurrent" }
    if i == DF_LOAD() { return "cuModuleLoadDataEx" }
    if i == DF_FUNCTION() { return "cuModuleGetFunction" }
    if i == DF_UNLOAD() { return "cuModuleUnload" }
    if i == DF_FUN_ATTRIBUTE() { return "cuFuncGetAttribute" }
    if i == DF_LAUNCH() { return "cuLaunchKernelEx" }
    if i == DF_STREAM() { return "cuStreamCreate" }
    if i == DF_STREAM_END() { return "cuStreamDestroy" }
    if i == DF_WAIT() { return "cuStreamSynchronize" }
    if i == DF_QUERY() { return "cuStreamQuery" }
    if i == DF_ALLOC() { return "cuMemAlloc" }
    if i == DF_FREE() { return "cuMemFree" }
    if i == DF_HOST_ALLOC() { return "cuMemHostAlloc" }
    if i == DF_HOST_FREE() { return "cuMemFreeHost" }
    if i == DF_REGISTER() { return "cuMemHostRegister" }
    if i == DF_UNREGISTER() { return "cuMemHostUnregister" }
    if i == DF_POINTER() { return "cuMemHostGetDevicePointer" }
    if i == DF_IN() { return "cuMemcpyHtoDAsync" }
    if i == DF_OUT() { return "cuMemcpyDtoHAsync" }
    return "cuGetErrorString"
}

fn cuda_new() -> Cuda {
    return Cuda {
        h: i64_buf(16), f: i64_buf(DF_ALL()), out: i64_buf(8), w: i64_buf(8),
        par: i64_buf(8 + CUDA_ENV_WORDS()), ptr: i64_buf(8), cfg: i64_buf(8), rel: i64_buf(3 * CUDA_ENV_WORDS()),
        rec: i64_buf(8), empty: i64_buf(CUDA_RECS() * CUDA_REC_WORDS()), shape: i64_buf(4),
        name: bytes_new(128), msg: bytes_new(256), why: bytes_new(256), log: u8_buf(8192), texts: bytes_new(65536),
        k: ints_new(64), d: ints_new(64), gone: ints_new(8), kept: ints_new(16), have: ints_new(16), dirty: ints_new(16),
        staged: ints_new(16), outer: ints_new(16), cap: ints_new(16), pool: ints_new(16), old: ints_new(8),
        parts: ints_new(64), owe: ints_new(16),
        who: CudaHooks { block_of: 0, now: 0, stop: 0 },
        s: CudaState {
            open: 0, how: 0, driver: 0, sm: 0, total: 0, cores: 0, device: 0, grid_y: 0, grid_z: 0, ctx: 0, stream: 0, epoch: 1, cut: 0, label: 0,
            recs: 0, recs_host: 0, nrec: 0, queued: 0, waiting: 0, since: 0, turn: 0, pinned: 0, chunk: 0, chunk_size: 0, chunk_at: 0, err: 0
        }
    }
}

fn cuda_hooks(mut c: Cuda, block_of: int, now: int, stop: int) {
    c.who.block_of = block_of
    c.who.now = now
    c.who.stop = stop
}

// Calls any C function; the result has 32 bits
fn cuda_c(mut c: Cuda, address: int, a: int, b: int, d: int, e: int, g: int) -> int {
    c.h[0] = address
    c.h[1] = a
    c.h[2] = b
    c.h[3] = d
    c.h[4] = e
    c.h[5] = g
    host_call(c.h)
    return (c.h[9] << 32) >> 32
}

// Calls the driver. Its error stays in c.s.err
fn cu(mut c: Cuda, f: int, a: int, b: int, d: int, e: int) -> int {
    c.s.err = cuda_c(c, c.f[f], a, b, d, e, 0)
    return c.s.err
}

fn cuda_now(mut c: Cuda) -> int {
    if c.who.now == 0 { return 0 }
    cuda_c(c, c.who.now, 0, 0, 0, 0, 0)
    return c.h[9]
}

fn cuda_copy(mut c: Cuda, to: int, from: int, n: int) {
    c.w[0] = to
    c.w[1] = from
    c.w[2] = n
    host_copy(c.w)
}

// ---- errors ---------------------------------------------------------------------------------------------------------------
fn cuda_say(mut c: Cuda, what: str) {
    c.msg.n = 0
    put_str(c.msg, what)
}

fn cuda_say_c(mut c: Cuda, address: int) {
    let n = c.msg.n
    c.name.n = 0
    while c.name.n < 128 { put(c.name, 0) }
    // The text of the driver: byte after byte, nobody says how long it is
    mut i = 0
    while i < 120 {
        cuda_copy(c, host_addr(c.name.d), address + i, 1)
        if c.name.d[0] == 0 { return }
        put(c.msg, c.name.d[0])
        i += 1
    }
}

// Errors after which the driver refuses everything until the program ends
fn cuda_is_fatal(e: int) -> bool { return e == 700 || e == 702 || e == 709 || e == 710 || (e >= 714 && e <= 719) }

// Message for the last error of the driver, which came from function f
fn cuda_error(mut c: Cuda, f: int, repair: str) -> int {
    let e = c.s.err
    cuda_say(c, "CUDA: ")
    put_str(c.msg, cuda_fn_name(f))
    put_str(c.msg, " says ")
    c.out[7] = 0
    if c.f[DF_ERROR()] != 0 { cuda_c(c, c.f[DF_ERROR()], e, host_addr_i(c.out) + 56, 0, 0, 0) }
    if c.out[7] != 0 { cuda_say_c(c, c.out[7]) } else { put_str(c.msg, "error") }
    put_str(c.msg, " (")
    put_int(c.msg, e)
    put_str(c.msg, "); ")
    if cuda_is_fatal(e) {
        put_str(c.msg, "the card does not work for this program any more, start it again. The kernel or the front end is wrong: checked kernels cannot cause this")
        cuda_end(c)
    } else {
        put_str(c.msg, repair)
    }
    return 2
}

fn cuda_reason(mut c: Cuda) {
    c.why.n = 0
    put_slice(c.why, c.msg.d, 0, c.msg.n)
}

// For calls that never fail while everything is in order: what the card does afterwards is not known
fn cuda_lost(mut c: Cuda, f: int) {
    cuda_error(c, f, "the card does not work for this program any more, start it again")
    if c.s.open == 1 { cuda_end(c) }
}

// The context goes at once: kernels that still run must not reach memory of the host that somebody gives back
fn cuda_end(mut c: Cuda) {
    c.s.open = 3
    cuda_reason(c)
    cuda_let_go(c)
}

// ---- start ------------------------------------------------------------------------------------------------------------------
fn cuda_library(mut c: Cuda, path: str) -> int {
    c.name.n = 0
    put_str(c.name, path)
    put(c.name, 0)
    let e = c.name.n
    put_str(c.name, "dlopen")
    put(c.name, 0)
    mut n = bytes_new(16)
    put_slice(n, c.name.d, e, c.name.n - e)
    // 2 = RTLD_NOW
    cuda_c(c, host_find(n.d), host_addr(c.name.d), 2, 0, 0, 0)
    return c.h[9]
}

fn cuda_symbol(mut c: Cuda, lib: int, name: str) -> int {
    c.name.n = 0
    put_str(c.name, "dlsym")
    put(c.name, 0)
    let find = host_find(c.name.d)
    c.name.n = 0
    put_str(c.name, name)
    put(c.name, 0)
    cuda_c(c, find, lib, host_addr(c.name.d), 0, 0, 0)
    return c.h[9]
}

fn cuda_none(mut c: Cuda, what: str) -> bool {
    cuda_say(c, what)
    c.s.open = 2
    return false
}

fn cuda_attribute(mut c: Cuda, a: int) -> int {
    c.out[0] = 0
    if cu(c, DF_ATTRIBUTE(), host_addr_i(c.out), a, c.s.device, 0) != 0 { return 0 }
    return c.out[0] & 4294967295
}

fn cuda_open(mut c: Cuda, path: str) -> bool {
    if c.s.open == 1 { return true }
    if c.s.open != 0 { return false }
    mut lib = 0
    if len(path) > 0 { lib = cuda_library(c, path) } else {
        lib = cuda_library(c, "libcuda.so.1")
        if lib == 0 { lib = cuda_library(c, "libcuda.so") }
    }
    if lib == 0 { return cuda_none(c, "CUDA: there is no driver library; install the driver of the card") }
    // One symbol by name, the driver itself hands out the others in the versions that belong to CUDA 12.0
    let get = cuda_symbol(c, lib, "cuGetProcAddress_v2")
    if get == 0 { return cuda_none(c, "CUDA: the driver is too old; 525 is the first that works") }
    mut i = 0
    while i < DF_ALL() {
        c.name.n = 0
        put_str(c.name, cuda_fn_name(i))
        put(c.name, 0)
        c.out[0] = 0
        c.out[1] = 0
        let e = cuda_c(c, get, host_addr(c.name.d), host_addr_i(c.out), 12000, 0, host_addr_i(c.out) + 8)
        c.f[i] = c.out[0]
        if e != 0 || c.f[i] == 0 { return cuda_none(c, "CUDA: the driver is too old; 525 is the first that works") }
        i += 1
    }
    return cuda_start(c)
}

fn cuda_start(mut c: Cuda) -> bool {
    if cu(c, DF_INIT(), 0, 0, 0, 0) != 0 {
        cuda_error(c, DF_INIT(), "no card can be used")
        c.s.open = 2
        return false
    }
    let out = host_addr_i(c.out)
    c.out[0] = 0
    cu(c, DF_COUNT(), out, 0, 0, 0)
    if (c.out[0] & 4294967295) == 0 { return cuda_none(c, "CUDA: the driver sees no card") }
    // CUDA_VISIBLE_DEVICES chooses which card is number 0
    c.out[0] = 0
    if cu(c, DF_DEVICE(), out, 0, 0, 0) != 0 { return cuda_no_start(c, DF_DEVICE()) }
    c.s.device = c.out[0] & 4294967295
    cu(c, DF_VERSION(), out, 0, 0, 0)
    c.s.driver = c.out[0] & 4294967295
    c.s.sm = cuda_attribute(c, 75) * 10 + cuda_attribute(c, 76)
    if c.s.sm < 80 { return cuda_none(c, "CUDA: the card is older than Ampere (sm_80)") }
    c.s.cores = cuda_attribute(c, 16)
    c.s.grid_y = cuda_limit(cuda_attribute(c, 6))
    c.s.grid_z = cuda_limit(cuda_attribute(c, 7))
    let pageable = cuda_attribute(c, 88)
    let integrated = cuda_attribute(c, 18)
    c.s.how = CM_COPY()
    if integrated != 0 { c.s.how = CM_MAP() }
    if pageable != 0 { if cuda_attribute(c, 100) != 0 || integrated != 0 { c.s.how = CM_DIRECT() } }
    c.out[0] = 0
    cu(c, DF_TOTAL(), out, c.s.device, 0, 0)
    c.s.total = c.out[0]
    // 4 = threads that wait sleep. Somebody else in the program may have started the context: then his flags stay
    cu(c, DF_FLAGS(), c.s.device, 4, 0, 0)
    c.out[0] = 0
    if cu(c, DF_RETAIN(), out, c.s.device, 0, 0) != 0 { return cuda_no_start(c, DF_RETAIN()) }
    c.s.ctx = c.out[0]
    if cu(c, DF_CURRENT(), c.s.ctx, 0, 0, 0) != 0 { return cuda_no_start(c, DF_CURRENT()) }
    if cu(c, DF_STREAM(), out, 1, 0, 0) != 0 { return cuda_no_start(c, DF_STREAM()) }
    c.s.stream = c.out[0]
    if cu(c, DF_ALLOC(), out, 8 * CUDA_REC_WORDS() * CUDA_RECS(), 0, 0) != 0 { return cuda_no_start(c, DF_ALLOC()) }
    c.s.recs = c.out[0]
    if cu(c, DF_HOST_ALLOC(), out, 8 * CUDA_REC_WORDS() * CUDA_RECS(), 0, 0) != 0 { return cuda_no_start(c, DF_HOST_ALLOC()) }
    c.s.recs_host = c.out[0]
    c.s.open = 1
    if !cuda_clean(c, CUDA_RECS()) { return cuda_no_start(c, DF_IN()) }
    return true
}

fn cuda_limit(n: int) -> int { return if n < 1 || n > 65535 { 65535 } else { n } }

fn cuda_no_start(mut c: Cuda, f: int) -> bool {
    cuda_error(c, f, "the card cannot be used")
    cuda_let_go(c)
    c.s.open = 2
    return false
}

// Gives back what cuda_start took
fn cuda_let_go(mut c: Cuda) {
    if c.s.chunk != 0 { cu(c, DF_FREE(), c.s.chunk, 0, 0, 0) }
    if c.s.recs != 0 { cu(c, DF_FREE(), c.s.recs, 0, 0, 0) }
    if c.s.recs_host != 0 { cu(c, DF_HOST_FREE(), c.s.recs_host, 0, 0, 0) }
    if c.s.stream != 0 { cu(c, DF_STREAM_END(), c.s.stream, 0, 0, 0) }
    if c.s.ctx != 0 { cu(c, DF_RELEASE(), c.s.device, 0, 0, 0) }
    c.s.chunk = 0
    c.s.recs = 0
    c.s.recs_host = 0
    c.s.stream = 0
    c.s.ctx = 0
}

// Makes the first n records empty: all ones, no round has failed
fn cuda_clean(mut c: Cuda, n: int) -> bool {
    if n == 0 { return true }
    mut i = 0
    while i < n * CUDA_REC_WORDS() {
        c.empty[i] = 0 - 1
        i += 1
    }
    return cu(c, DF_IN(), c.s.recs, host_addr_i(c.empty), 8 * CUDA_REC_WORDS() * n, c.s.stream) == 0
}

// ---- kernels ------------------------------------------------------------------------------------------------------------------
// The number behind a word of the first line, see ptx_head
fn cuda_head(t: Bytes, word: str) -> int {
    let n = len(word)
    mut i = 0
    while i + n < t.n && t.d[i] != 10 {
        if t.d[i] == 32 {
            mut j = 0
            while j < n && t.d[i + 1 + j] == word[j] { j += 1 }
            if j == n && t.d[i + 1 + n] == 32 {
                mut x = 0
                i += n + 2
                while i < t.n && t.d[i] >= 48 && t.d[i] <= 57 && x < 1000000000000 {
                    x = x * 10 + t.d[i] - 48
                    i += 1
                }
                return x
            }
        }
        i += 1
    }
    return 0 - 1
}

fn cuda_kernel(mut c: Cuda, text: Bytes) -> int {
    if c.s.open != 1 { return cuda_closed(c) }
    let h1 = hash_bytes(text.d, 0, text.n, 7)
    let h2 = hash_bytes(text.d, 0, text.n, 1000003)
    mut k = 0
    while k * KER_SIZE() < c.k.n {
        let r = k * KER_SIZE()
        if c.k.d[r + KER_HASH()] == h1 && c.k.d[r + KER_HASH2()] == h2 && c.k.d[r + KER_LEN()] == text.n {
            // The whole text decides: nobody can get the kernel of somebody else by a made up hash
            mut i = 0
            let at = c.k.d[r + KER_AT()]
            while i < text.n && c.texts.d[at + i] == text.d[i] { i += 1 }
            if i == text.n { return k }
        }
        k += 1
    }
    if cuda_head(text, "rush-ptx") != 1 || cuda_head(text, "env") < 0 || cuda_head(text, "env") > 8 * CUDA_ENV_WORDS() {
        cuda_say(c, "CUDA: this is not the text of a kernel for this launcher; compile the program again")
        return 0 - 1
    }
    return cuda_compile(c, text, h1, h2)
}

fn cuda_closed(mut c: Cuda) -> int {
    if c.s.open == 0 { cuda_say(c, "CUDA: cuda_open comes first") }
    if c.s.open == 3 {
        c.msg.n = 0
        put_slice(c.msg, c.why.d, 0, c.why.n)
    }
    return 0 - 1
}

fn cuda_compile(mut c: Cuda, text: Bytes, h1: int, h2: int) -> int {
    let out = host_addr_i(c.out)
    if cu(c, DF_CURRENT(), c.s.ctx, 0, 0, 0) != 0 { cuda_error(c, DF_CURRENT(), "the card cannot be used") ; return 0 - 1 }
    let at = c.texts.n
    put_slice(c.texts, text.d, 0, text.n)
    put(c.texts, 0)
    // Two options: 5 and 6, where errors of the assembler go and how much room there is
    c.w[4] = 5 + (6 << 32)
    c.w[5] = host_addr(c.log)
    c.w[6] = 8191
    c.log[0] = 0
    c.out[0] = 0
    c.s.err = cuda_c(c, c.f[DF_LOAD()], out, host_addr(c.texts.d) + at, 2, host_addr_i(c.w) + 32, host_addr_i(c.w) + 40)
    if c.s.err != 0 {
        c.texts.n = at
        cuda_error(c, DF_LOAD(), "the assembler of the driver does not take the kernel. ")
        mut i = 0
        while i < 2000 && c.log[i] != 0 {
            put(c.msg, c.log[i])
            i += 1
        }
        return 0 - 1
    }
    let module = c.out[0]
    // The name of the entry stands at the end of the first line
    mut e = 0
    while text.d[e] != 10 { e += 1 }
    mut s = e
    while s > 0 && text.d[s - 1] != 32 { s -= 1 }
    c.name.n = 0
    put_slice(c.name, text.d, s, e - s)
    put(c.name, 0)
    if cu(c, DF_FUNCTION(), out, module, host_addr(c.name.d), 0) != 0 {
        cuda_error(c, DF_FUNCTION(), "the text does not hold the kernel it announces")
        cu(c, DF_UNLOAD(), module, 0, 0, 0)
        c.texts.n = at
        return 0 - 1
    }
    let fun = c.out[0]
    c.out[0] = 0
    cu(c, DF_FUN_ATTRIBUTE(), out, 0, fun, 0)
    let most = c.out[0] & 4294967295
    let k = c.k.n / KER_SIZE()
    ints_push(c.k, h1)
    ints_push(c.k, h2)
    ints_push(c.k, at)
    ints_push(c.k, text.n)
    ints_push(c.k, fun)
    ints_push(c.k, module)
    ints_push(c.k, cuda_head(text, "env"))
    ints_push(c.k, cuda_head(text, "byref"))
    ints_push(c.k, min2(max2(cuda_head(text, "dims"), 1), 3))
    ints_push(c.k, cuda_head(text, "checks"))
    ints_push(c.k, if most < 1 || most > 1024 { 256 } else { most })
    ints_push(c.k, 0)
    ints_push(c.k, 0)
    return k
}
