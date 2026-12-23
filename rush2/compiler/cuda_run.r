// Memory, launches and waiting of the launcher in cuda.r

// ---- tables of ranges -----------------------------------------------------------------------------------------------------------
// Rows of 4 words by address: address, bytes, and two more. The ranges of a table never overlap

// The first row that ends behind p
fn rows_at(t: Ints, p: int) -> int {
    mut lo = 0
    mut hi = t.n / 4
    while lo < hi {
        let mid = (lo + hi) / 2
        if t.d[4 * mid] + t.d[4 * mid + 1] <= p { lo = mid + 1 } else { hi = mid }
    }
    return 4 * lo
}

fn rows_put(mut t: Ints, at: int, p: int, n: int, x: int) {
    mut i = 0
    while i < 4 {
        ints_push(t, 0)
        i += 1
    }
    i = t.n - 1
    while i >= at + 4 {
        t.d[i] = t.d[i - 4]
        i -= 1
    }
    t.d[at] = p
    t.d[at + 1] = n
    t.d[at + 2] = x
    t.d[at + 3] = 0
}

fn rows_cut(mut t: Ints, from: int, to: int) {
    mut i = to
    while i < t.n {
        t.d[from + i - to] = t.d[i]
        i += 1
    }
    t.n -= to - from
}

// Adds a range. Rows that it touches become one row with it when their third word is the same
fn rows_join(mut t: Ints, p: int, n: int, x: int) {
    mut from = rows_at(t, p - 1)
    if from < t.n { if t.d[from] + t.d[from + 1] == p && t.d[from + 2] != x { from += 4 } }
    mut lo = p
    mut hi = p + n
    mut to = from
    while to < t.n && t.d[to] <= hi && t.d[to + 2] == x {
        lo = min2(lo, t.d[to])
        hi = max2(hi, t.d[to] + t.d[to + 1])
        to += 4
    }
    if to == from {
        rows_put(t, from, p, n, x)
        return
    }
    t.d[from] = lo
    t.d[from + 1] = hi - lo
    rows_cut(t, from + 4, to)
}

// Takes a row of n numbers out of a table without order; the last row takes its place
fn cuda_cut(mut t: Ints, at: int, n: int) {
    mut i = 0
    while i < n {
        t.d[at + i] = t.d[t.n - n + i]
        i += 1
    }
    t.n -= n
}

// ---- memory of the card ------------------------------------------------------------------------------------------------------
// n bytes on the card, 0 when there is no room even after everything that is not in use has gone
fn cuda_alloc(mut c: Cuda, n: int) -> int {
    mut i = 0
    while i < c.pool.n {
        if c.pool.d[i] == n {
            let p = c.pool.d[i + 1]
            cuda_cut(c.pool, i, 2)
            return p
        }
        i += 2
    }
    while true {
        c.out[0] = 0
        if cu(c, DF_ALLOC(), host_addr_i(c.out), n, 0, 0) == 0 { return c.out[0] }
        if c.s.err != 2 { return 0 }
        if !cuda_make_room(c) {
            c.s.err = 2
            return 0
        }
    }
    return 0
}

// Gives back memory of the card that this batch does not use: spare pieces, then what was used longest ago
fn cuda_make_room(mut c: Cuda) -> bool {
    if c.pool.n > 0 {
        cu(c, DF_FREE(), c.pool.d[c.pool.n - 1], 0, 0, 0)
        c.pool.n -= 2
        return true
    }
    mut best = 0 - 1
    mut age = c.s.epoch
    mut i = 0
    while i < c.d.n {
        if c.d.d[i + D_KIND()] == TW_DEVICE() && c.d.d[i + D_EPOCH()] < age {
            age = c.d.d[i + D_EPOCH()]
            best = i
        }
        i += D_SIZE()
    }
    mut kept = 0 - 1
    i = 0
    while i < c.kept.n {
        if c.kept.d[i + 2] != 0 && c.kept.d[i + 3] < age {
            age = c.kept.d[i + 3]
            kept = i
        }
        i += 4
    }
    if kept >= 0 {
        // The row stays: the next launch that reads this memory brings it again
        cuda_drop_kept(c, kept)
        return true
    }
    if best < 0 { return false }
    cu(c, DF_FREE(), c.d.d[best + D_DEV()], 0, 0, 0)
    c.d.d[best + D_DEV()] = 0
    c.d.d[best + D_KIND()] = TW_NONE()
    return true
}

// There is no room. 1 = there will be when the pending launches are through, 2 = error
fn cuda_full(mut c: Cuda, last: bool) -> int {
    if c.s.err == 2 && !last && c.parts.n > 0 { return 1 }
    return cuda_error(c, DF_ALLOC(), "the memory of the card is full: give the kernel less at once, or end regions that are no longer needed")
}

// Registers a block with the driver: copies become twice as fast, and kernels can reach it through the bus
fn cuda_pin(mut c: Cuda, r: int) -> bool {
    if c.d.d[r + D_PIN()] != 0 { return c.d.d[r + D_PIN()] == 1 }
    // 1 = for all contexts, 2 = with an address on the card
    let e = cu(c, DF_REGISTER(), c.d.d[r + D_START()], c.d.d[r + D_BYTES()], 3, 0)
    c.d.d[r + D_PIN()] = if e == 0 { 1 } else { 2 }
    if e == 0 { c.s.pinned += c.d.d[r + D_BYTES()] }
    return e == 0
}

// Gives the block an address on the card. 0 = it has one, 1 = when the pending launches are through, 2 = error
fn cuda_twin(mut c: Cuda, r: int, last: bool) -> int {
    if c.d.d[r + D_KIND()] != TW_NONE() { return 0 }
    if c.s.how == CM_COPY() {
        let p = cuda_alloc(c, c.d.d[r + D_BYTES()])
        if p != 0 {
            c.d.d[r + D_DEV()] = p
            c.d.d[r + D_KIND()] = TW_DEVICE()
            return 0
        }
        if c.s.err != 2 || (!last && c.parts.n > 0) { return cuda_full(c, last) }
    }
    if cuda_pin(c, r) {
        c.out[0] = 0
        if cu(c, DF_POINTER(), host_addr_i(c.out), c.d.d[r + D_START()], 0, 0) == 0 {
            c.d.d[r + D_DEV()] = c.out[0]
            c.d.d[r + D_KIND()] = TW_MAPPED()
            return 0
        }
    }
    if c.s.how == CM_COPY() || cuda_is_fatal(c.s.err) {
        if !cuda_is_fatal(c.s.err) { c.s.err = 2 }
        return cuda_full(c, true)
    }
    // An integrated card that cannot register memory gets copies
    c.s.how = CM_COPY()
    return cuda_twin(c, r, last)
}

fn cuda_in(mut c: Cuda, r: int, p: int, n: int) -> bool {
    let before = c.d.d[r + D_MOVED()]
    c.d.d[r + D_MOVED()] = before + n
    // Worth it when the block comes back again and again. A quarter of what the card has is enough for all together
    if before >= 2097152 && c.d.d[r + D_PIN()] == 0 && c.s.pinned + c.d.d[r + D_BYTES()] <= c.s.total / 4 { cuda_pin(c, r) }
    c.s.waiting += 1
    if cu(c, DF_IN(), c.d.d[r + D_DEV()] + p - c.d.d[r + D_START()], p, n, c.s.stream) == 0 { return true }
    cuda_error(c, DF_IN(), "the memory that the kernel reads cannot be copied")
    return false
}

// Brings n bytes at p to the twin of block r, except what it has already. Only these bytes count as present afterwards:
// the task may change everything else before the next launch
fn cuda_cover(mut c: Cuda, r: int, p: int, n: int) -> bool {
    let end = p + n
    mut at = p
    mut i = rows_at(c.have, p)
    while at < end {
        mut to = end
        mut next = end
        if i < c.have.n {
            if c.have.d[i] < end {
                to = max2(at, c.have.d[i])
                next = c.have.d[i] + c.have.d[i + 1]
            }
        }
        if at < to { if !cuda_in(c, r, at, to - at) { return false } }
        at = next
        i += 4
    }
    rows_join(c.have, p, n, 0)
    return true
}

// The row of the block with this address, -1 = it is no memory of a block. c.out[0..2] = its start, size, word
fn cuda_block(mut c: Cuda, p: int) -> int {
    if c.who.block_of == 0 { return 0 - 1 }
    if cuda_c(c, c.who.block_of, p, host_addr_i(c.out), 0, 0, 0) != 1 { return 0 - 1 }
    cuda_copy(c, host_addr_i(c.out) + 24, c.out[2], 8)
    if c.out[3] > 0 { return (c.out[3] - 1) * D_SIZE() }
    mut r = c.d.n
    if c.gone.n > 0 { r = ints_pop(c.gone) } else {
        mut i = 0
        while i < D_SIZE() {
            ints_push(c.d, 0)
            i += 1
        }
    }
    c.d.d[r + D_START()] = c.out[0]
    c.d.d[r + D_BYTES()] = c.out[1]
    c.d.d[r + D_DEV()] = 0
    c.d.d[r + D_EPOCH()] = 0
    c.d.d[r + D_KIND()] = TW_NONE()
    c.d.d[r + D_PIN()] = 0
    c.d.d[r + D_MOVED()] = 0
    c.out[3] = r / D_SIZE() + 1
    cuda_copy(c, c.out[2], host_addr_i(c.out) + 24, 8)
    return r
}

// ---- memory that never changes ---------------------------------------------------------------------------------------------------
fn cuda_keep(mut c: Cuda, p: int, n: int) {
    if c.s.open != 1 || c.s.how != CM_COPY() || n <= 0 { return }
    let at = rows_at(c.kept, p)
    // What is kept in part stays as it is, the rest goes the ordinary way
    if at < c.kept.n { if c.kept.d[at] < p + n { return } }
    rows_put(c.kept, at, p, n, 0)
    // The block has to say when it goes
    cuda_block(c, p)
}

// The address on the card of kept memory, 0 = it is not kept, or there is no room for it
fn cuda_kept(mut c: Cuda, p: int, n: int) -> int {
    let at = rows_at(c.kept, p)
    if at >= c.kept.n { return 0 }
    let start = c.kept.d[at]
    let size = c.kept.d[at + 1]
    if p < start || p + n > start + size { return 0 }
    c.kept.d[at + 3] = c.s.epoch
    if c.kept.d[at + 2] == 0 {
        // It lies in its piece as it lies in the memory of the host, so all alignments stay
        let q = cuda_alloc(c, size + (start & 255))
        if q == 0 { return 0 }
        c.s.waiting += 1
        if cu(c, DF_IN(), q + (start & 255), start, size, c.s.stream) != 0 {
            cu(c, DF_FREE(), q, 0, 0, 0)
            return 0
        }
        c.kept.d[at + 2] = q + (start & 255)
    }
    return c.kept.d[at + 2] + p - start
}

fn cuda_drop_kept(mut c: Cuda, at: int) {
    if c.kept.d[at + 2] == 0 { return }
    cu(c, DF_FREE(), c.kept.d[at + 2] - (c.kept.d[at] & 255), 0, 0, 0)
    c.kept.d[at + 2] = 0
}

// ---- memory outside of blocks: frames and constants ------------------------------------------------------------------------------------
// n bytes on the card that belong to this batch, 0 = there is no room
fn cuda_piece(mut c: Cuda, n: int) -> int {
    let size = (n + 255) & (0 - 256)
    if c.s.chunk_at + size > c.s.chunk_size {
        let more = max2(size, CUDA_CHUNK())
        let q = cuda_alloc(c, more)
        if q == 0 { return 0 }
        if c.s.chunk != 0 {
            // The old chunk is a spare piece when the batch is over
            ints_push(c.old, c.s.chunk_size)
            ints_push(c.old, c.s.chunk)
        }
        c.s.chunk = q
        c.s.chunk_size = more
        c.s.chunk_at = 0
    }
    c.s.chunk_at += size
    return c.s.chunk + c.s.chunk_at - size
}

// Copies the ranges of c.outer for this batch. A piece keeps its place as long as launches may use it, so one that
// overlaps an old piece only in part has to wait for them
fn cuda_outside(mut c: Cuda, last: bool) -> int {
    mut i = 0
    while i < c.outer.n {
        let p = c.outer.d[i]
        let n = c.outer.d[i + 1]
        let s = rows_at(c.staged, p)
        mut there = false
        if s < c.staged.n {
            there = c.staged.d[s] <= p && p + n <= c.staged.d[s] + c.staged.d[s + 1]
            if !there && c.staged.d[s] < p + n { return 1 }
        }
        if !there {
            let q = cuda_piece(c, n + (p & 255))
            if q == 0 { return cuda_full(c, last) }
            c.s.waiting += 1
            if cu(c, DF_IN(), q + (p & 255), p, n, c.s.stream) != 0 { return cuda_error(c, DF_IN(), "the memory that the kernel reads cannot be copied") }
            rows_put(c.staged, s, p, n, q + (p & 255) - p)
        }
        i += 4
    }
    return 0
}

// ---- what a launch captures ------------------------------------------------------------------------------------------------------------
// Fills c.cap, brings the memory to the card and puts its addresses there into the environment, which stands in c.par from
// word 8 on. whole = the kernel has no checks, so memory with mode 4 needs no copy: no round leaves a hole in it.
// 0 = done, 1 = there is a way when the pending launches are through, 2 = error
fn cuda_bring(mut c: Cuda, rows: int, bytes: int, whole: bool, last: bool) -> int {
    c.cap.n = 0
    c.outer.n = 0
    mut i = 0
    while i < rows {
        let at = c.rel[3 * i]
        let n = c.rel[3 * i + 1]
        if at < 0 || at + 8 > bytes || (at & 7) != 0 || n < 0 {
            cuda_say(c, "CUDA: a relocation lies outside of the environment; the front end is wrong")
            return 2
        }
        let p = c.par[8 + at / 8]
        if p != 0 && n > 0 { if !cuda_capture(c, p, n, c.rel[3 * i + 2], at / 8, whole) { return 2 } }
        i += 1
    }
    let e = cuda_outside(c, last)
    if e != 0 { return e }
    i = 0
    while i < c.cap.n {
        let e2 = cuda_place(c, i, last)
        if e2 != 0 { return e2 }
        c.par[8 + c.cap.d[i + CP_PLACE()]] = c.cap.d[i + CP_CARD()]
        i += CP_SIZE()
    }
    return 0
}

fn cuda_capture(mut c: Cuda, p: int, n: int, mode: int, place: int, whole: bool) -> bool {
    let kept = if (mode & 6) == 0 { cuda_kept(c, p, n) } else { 0 }
    mut r = 0 - 1
    if kept == 0 {
        r = cuda_block(c, p)
        if r < 0 { rows_join(c.outer, p, n, 0) } else {
            if n > c.d.d[r + D_BYTES()] - (p - c.d.d[r + D_START()]) {
                cuda_say(c, "CUDA: a captured piece of memory is longer than its block; the row of relocations is wrong")
                return false
            }
            // From now on it cannot be thrown out to make room for the others
            c.d.d[r + D_EPOCH()] = c.s.epoch
        }
    }
    ints_push(c.cap, p)
    ints_push(c.cap, n)
    ints_push(c.cap, if whole && (mode & 5) == 4 && r >= 0 { 4 } else if (mode & 6) != 0 { 2 } else { 0 })
    ints_push(c.cap, place)
    ints_push(c.cap, r)
    ints_push(c.cap, kept)
    return true
}

fn cuda_place(mut c: Cuda, i: int, last: bool) -> int {
    if c.cap.d[i + CP_CARD()] != 0 { return 0 }
    let p = c.cap.d[i]
    let r = c.cap.d[i + CP_BLOCK()]
    if r < 0 {
        c.cap.d[i + CP_CARD()] = p + c.staged.d[rows_at(c.staged, p) + 2]
        return 0
    }
    let e = cuda_twin(c, r, last)
    if e != 0 { return e }
    c.cap.d[i + CP_CARD()] = c.d.d[r + D_DEV()] + p - c.d.d[r + D_START()]
    if c.d.d[r + D_KIND()] == TW_MAPPED() || c.cap.d[i + CP_MODE()] == 4 { return 0 }
    return if cuda_cover(c, r, p, c.cap.d[i + 1]) { 0 } else { 2 }
}

// After the launch: what the kernel wrote has to go back, and the card has the newest state of it. all = every part of the
// launch has been started; if not, memory that was never copied to the card has holes and the host keeps what it had
fn cuda_marks(mut c: Cuda, all: bool) {
    mut i = 0
    while i < c.cap.n {
        let p = c.cap.d[i]
        let n = c.cap.d[i + 1]
        let mode = c.cap.d[i + CP_MODE()]
        let r = c.cap.d[i + CP_BLOCK()]
        mut back = mode != 0 && (mode != 4 || all)
        if r >= 0 { if c.d.d[r + D_KIND()] == TW_MAPPED() { back = false } }
        if back {
            rows_join(c.dirty, p, n, c.cap.d[i + CP_CARD()] - p)
            if r >= 0 { rows_join(c.have, p, n, 0) }
        }
        i += CP_SIZE()
    }
}

// ---- verdicts -----------------------------------------------------------------------------------------------------------------------------
fn cuda_owes(c: Cuda, task: int) -> int {
    mut i = 0
    while i < c.owe.n {
        if c.owe.d[i] == task { return i }
        i += OW_SIZE()
    }
    return 0 - 1
}

// Remembers how the launches of a task ended, with the record in c.rec. The first verdict stays
fn cuda_judge(mut c: Cuda, task: int, status: int) {
    if cuda_owes(c, task) >= 0 { return }
    ints_push(c.owe, task)
    ints_push(c.owe, status)
    mut i = 0
    while i < 7 {
        ints_push(c.owe, c.rec[i])
        i += 1
    }
    if status == 2 && c.s.open == 1 { cuda_reason(c) }
}

// An error that hits everybody who has launches in this batch
fn cuda_judge_all(mut c: Cuda) {
    mut i = 0
    while i < c.parts.n {
        cuda_judge(c, c.parts.d[i + PA_TASK()], 2)
        i += PA_SIZE()
    }
}

// Did a check fail in this part? Its record has arrived; what it says goes to c.rec: number of the check, x, y, z,
// left, right, label
fn cuda_failed(mut c: Cuda, part: int) -> bool {
    let i = c.parts.d[part + PA_REC()]
    if i < 0 { return false }
    cuda_copy(c, host_addr_i(c.cfg), c.s.recs_host + 8 * CUDA_REC_WORDS() * i, 8 * CUDA_REC_WORDS())
    if c.cfg[0] == 0 - 1 { return false }
    let round = (c.cfg[0] >> 32) & 4294967295
    let nx = c.parts.d[part + PA_NX()]
    let ny = c.parts.d[part + PA_NY()]
    c.rec[0] = c.cfg[0] & 4294967295
    c.rec[1] = round % nx + c.parts.d[part + PA_X()]
    c.rec[2] = round / nx % ny + c.parts.d[part + PA_Y()]
    c.rec[3] = round / nx / ny + c.parts.d[part + PA_Z()]
    c.rec[4] = (c.cfg[1] & 4294967295) + (c.cfg[2] << 32)
    c.rec[5] = (c.cfg[3] & 4294967295) + (c.cfg[4] << 32)
    c.rec[6] = c.parts.d[part + PA_LABEL()]
    return true
}

// Waits until the card is done with everything: looks for 20 microseconds, then sleeps in the driver
fn cuda_sync(mut c: Cuda) -> bool {
    if c.s.waiting == 0 { return true }
    let t = cuda_now(c)
    mut turns = 0
    mut e = cu(c, DF_QUERY(), c.s.stream, 0, 0, 0)
    let busy = e == 600
    while e == 600 && turns < 1000 && cuda_now(c) - t <= 20000 {
        e = cu(c, DF_QUERY(), c.s.stream, 0, 0, 0)
        turns += 1
    }
    if e == 600 { e = cu(c, DF_WAIT(), c.s.stream, 0, 0, 0) }
    if e != 0 {
        cuda_lost(c, DF_WAIT())
        return false
    }
    c.s.turn = (c.s.turn + 1) % 1000
    if busy { cuda_slower(c, cuda_now(c) - c.s.since) }
    c.s.queued = 0
    c.s.waiting = 0
    c.s.since = 0
    return true
}

// The card was busy for this long. When its kernels were expected to need less than half of that, they count as slower from
// now on: how much a round has to do may depend on what the launch captured
fn cuda_slower(mut c: Cuda, took: int) {
    if took < 1000000 || took < 2 * c.s.queued { return }
    let times = min2(took / max2(c.s.queued, 1), 1000000)
    mut i = 0
    while i < c.parts.n {
        let r = c.parts.d[i + PA_KERNEL()]
        if r >= 0 {
            // Every kernel once, however many launches it had
            if c.k.d[r + KER_SEEN()] != c.s.epoch * 1000 + c.s.turn {
                c.k.d[r + KER_SEEN()] = c.s.epoch * 1000 + c.s.turn
                c.k.d[r + KER_RATE()] = if c.k.d[r + KER_RATE()] > CUDA_SLOW() / times { CUDA_SLOW() } else { c.k.d[r + KER_RATE()] * times }
            }
        }
        i += PA_SIZE()
    }
}

// Waits for all launches so far and looks at their records: a verdict for every task whose checks failed. The records are
// free again. false = the card is lost
fn cuda_verdicts(mut c: Cuda) -> bool {
    let n = c.s.nrec
    if c.s.open == 1 && n > 0 {
        c.s.waiting += 1
        if cu(c, DF_OUT(), c.s.recs_host, c.s.recs, 8 * CUDA_REC_WORDS() * n, c.s.stream) != 0 { cuda_lost(c, DF_OUT()) }
    }
    if c.s.open == 1 { cuda_sync(c) }
    c.s.nrec = 0
    if c.s.open != 1 {
        cuda_judge_all(c)
        return false
    }
    // Of every task one row stays: it still has to fetch its results
    mut failed = false
    mut rows = 0
    mut i = 0
    while i < c.parts.n {
        if cuda_failed(c, i) {
            cuda_judge(c, c.parts.d[i + PA_TASK()], 1)
            failed = true
        }
        mut k = 0
        while k < rows && c.parts.d[k + PA_TASK()] != c.parts.d[i + PA_TASK()] { k += PA_SIZE() }
        if k == rows {
            c.parts.d[k + PA_TASK()] = c.parts.d[i + PA_TASK()]
            c.parts.d[k + PA_REC()] = 0 - 1
            c.parts.d[k + PA_KERNEL()] = 0 - 1
            rows += PA_SIZE()
        }
        i += PA_SIZE()
    }
    c.parts.n = rows
    if failed {
        if !cuda_clean(c, n) {
            cuda_lost(c, DF_IN())
            cuda_judge_all(c)
            return false
        }
    }
    return true
}

// Ends the batch: verdicts, then results to the host. The copies wait for the kernels, so the time of both stays apart
fn cuda_settle(mut c: Cuda) {
    cuda_verdicts(c)
    mut i = 0
    while i < c.dirty.n && c.s.open == 1 {
        let p = c.dirty.d[i]
        c.s.waiting += 1
        if cu(c, DF_OUT(), p, p + c.dirty.d[i + 2], c.dirty.d[i + 1], c.s.stream) != 0 {
            cuda_error(c, DF_OUT(), "the results cannot be copied")
            cuda_judge_all(c)
            break
        }
        i += 4
    }
    if c.s.open == 1 { if !cuda_sync(c) { cuda_judge_all(c) } }
    while c.old.n > 0 {
        let p = ints_pop(c.old)
        ints_push(c.pool, ints_pop(c.old))
        ints_push(c.pool, p)
    }
    c.have.n = 0
    c.staged.n = 0
    c.dirty.n = 0
    c.parts.n = 0
    c.s.chunk_at = 0
    c.s.epoch += 1
}

fn cuda_wait(mut c: Cuda, task: int) -> int {
    mut mine = false
    mut i = 0
    while i < c.parts.n && !mine {
        mine = c.parts.d[i + PA_TASK()] == task
        i += PA_SIZE()
    }
    if mine {
        if c.s.open == 1 { cuda_ready(c) }
        cuda_settle(c)
    }
    let r = cuda_owes(c, task)
    if r < 0 { return 0 }
    let status = c.owe.d[r + 1]
    i = 0
    while i < 7 {
        c.rec[i] = c.owe.d[r + 2 + i]
        i += 1
    }
    cuda_cut(c.owe, r, OW_SIZE())
    if status == 2 {
        c.msg.n = 0
        put_slice(c.msg, c.why.d, 0, c.why.n)
    }
    return status
}

// ---- launches -----------------------------------------------------------------------------------------------------------------------
fn cuda_ready(mut c: Cuda) -> bool {
    if c.s.open != 1 {
        cuda_closed(c)
        return false
    }
    if cu(c, DF_CURRENT(), c.s.ctx, 0, 0, 0) == 0 { return true }
    cuda_lost(c, DF_CURRENT())
    return false
}

fn cuda_launch(mut c: Cuda, k: int, job: i64_buf) -> int {
    if !cuda_ready(c) { return 2 }
    let r = k * KER_SIZE()
    let bytes = job[1]
    let rows = job[3]
    if k < 0 || r >= c.k.n {
        cuda_say(c, "CUDA: there is no such kernel; the front end is wrong")
        return 2
    }
    if bytes < 0 || bytes > c.k.d[r + KER_ENV()] || rows < 0 || rows > CUDA_ENV_WORDS() {
        cuda_say(c, "CUDA: the environment of a launch does not belong to its kernel; the front end is wrong")
        return 2
    }
    if job[4] < 0 || job[5] < 0 || job[6] < 0 || max2(max2(job[4], job[5]), job[6]) > 2147483647 {
        cuda_say(c, "CUDA: a side of the grid has more than 2^31 - 1 rounds; split it into two indices")
        return 2
    }
    if (c.k.d[r + KER_DIMS()] < 3 && job[6] > 1) || (c.k.d[r + KER_DIMS()] < 2 && job[5] > 1) {
        cuda_say(c, "CUDA: the kernel was made for fewer dimensions than the launch has; the front end is wrong")
        return 2
    }
    if job[4] == 0 || job[5] == 0 || job[6] == 0 { return 0 }
    // The task has failed already, it hears so at its next wait
    if cuda_owes(c, job[7]) >= 0 { return 0 }
    mut e = cuda_prepare(c, r, job, false)
    if e == 1 {
        cuda_settle(c)
        if !cuda_ready(c) { return 2 }
        if cuda_owes(c, job[7]) >= 0 { return 0 }
        e = cuda_prepare(c, r, job, true)
    }
    if e != 0 { return 2 }
    e = cuda_grid(c, r, job)
    c.s.cut = e & 1
    cuda_marks(c, e == 0)
    // Nobody waits for a launch that did not begin: nothing of it may stay behind
    if e == 2 { cuda_settle(c) }
    return e & 2
}

// Environment, memory and the parameters that are the same for all parts. Result as of cuda_bring
fn cuda_prepare(mut c: Cuda, r: int, job: i64_buf, last: bool) -> int {
    let par = host_addr_i(c.par)
    mut i = 0
    while i < CUDA_ENV_WORDS() + 8 {
        c.par[i] = 0
        i += 1
    }
    cuda_copy(c, par + 64, job[0], job[1])
    cuda_copy(c, host_addr_i(c.rel), job[2], 24 * job[3])
    c.cap.n = 0
    if c.s.how != CM_DIRECT() {
        let e = cuda_bring(c, job[3], job[1], c.k.d[r + KER_CHECKS()] == 0, last)
        if e != 0 { return e }
    }
    c.par[1] = job[4] + (job[5] << 32)
    c.par[2] = job[6]
    i = 0
    while i < 6 {
        c.ptr[1 + i] = par + 8 + 4 * i
        i += 1
    }
    c.ptr[0] = par
    c.ptr[7] = par + 64
    if c.k.d[r + KER_BYREF()] == 0 { return 0 }
    // A long environment lies in the memory of the card. Its own place for every launch: the last one may not have begun
    let q = cuda_piece(c, c.k.d[r + KER_ENV()])
    if q == 0 { return cuda_full(c, last) }
    c.s.waiting += 1
    if cu(c, DF_IN(), q, par + 64, c.k.d[r + KER_ENV()], c.s.stream) != 0 { return cuda_error(c, DF_IN(), "the environment of the kernel cannot be copied") }
    c.par[4] = q
    c.ptr[7] = par + 32
    return 0
}

// Indices that this launch uses: a kernel for three may get a loop with one
fn cuda_dims(c: Cuda, r: int, job: i64_buf) -> int { return min2(c.k.d[r + KER_DIMS()], if job[6] > 1 { 3 } else if job[5] > 1 { 2 } else { 1 }) }

// The shape of the blocks of threads: rows of 32 threads run together, so x is the long side. thick = in z
fn cuda_shape(mut c: Cuda, r: int, job: i64_buf, flat: bool) {
    let most = c.k.d[r + KER_MOST()]
    let dims = cuda_dims(c, r, job)
    let bx = min2(job[4], min2(if dims == 1 { 256 } else { 32 }, most))
    let left = max2(1, min2(256, most) / bx)
    mut by = 1
    if dims > 1 { by = min2(job[5], if flat || dims == 2 { left } else { max2(1, left / 2) }) }
    by = max2(1, min2(by, CUDA_ROUNDS() / job[4]))
    c.shape[0] = bx
    c.shape[1] = by
    c.shape[2] = 1
    if dims == 3 && !flat { c.shape[2] = min2(min2(job[6], 64), max2(1, left / by)) }
}

// The grid in parts, one behind the other along the last axis, so the first part with a failed check has the lowest round.
// Reasons for a cut: 65535 blocks in y and in z, 2^32 - 2 rounds, and time: a part takes not much more than CUDA_LONG, so
// that a task can be stopped and no watchdog ends the kernel. A layer that is too much for one part is cut along y
// 0 = everything is on its way, 1 = the task has ended before, 2 = error
fn cuda_grid(mut c: Cuda, r: int, job: i64_buf) -> int {
    let dims = cuda_dims(c, r, job)
    if dims < 3 {
        cuda_shape(c, r, job, false)
        return cuda_axis(c, r, job, dims, 0)
    }
    let layer = job[4] * job[5]
    mut z = 0
    while z < job[6] {
        cuda_shape(c, r, job, false)
        let rate = c.k.d[r + KER_RATE()]
        let fits = if rate == 0 { 2 * CUDA_FIRST() } else { CUDA_LONG() * 1000000 / rate }
        if layer <= fits && layer <= CUDA_ROUNDS() / c.shape[2] && (job[5] + c.shape[1] - 1) / c.shape[1] <= c.s.grid_y { return cuda_axis(c, r, job, 3, z) }
        cuda_shape(c, r, job, true)
        let e = cuda_axis(c, r, job, 2, z)
        if e != 0 { return e }
        z += 1
    }
    return 0
}

// Parts along an axis: 1 = x, 2 = y in the layer z0, 3 = z from z0 on
fn cuda_axis(mut c: Cuda, r: int, job: i64_buf, axis: int, z0: int) -> int {
    let side = if axis < 3 { job[3 + axis] } else { job[6] - z0 }
    let thick = c.shape[axis - 1]
    // Rounds in one row of blocks across the axis
    let row = thick * (if axis > 1 { job[4] } else { 1 }) * (if axis > 2 { job[5] } else { 1 })
    let blocks = (side + thick - 1) / thick
    mut most = max2(1, CUDA_ROUNDS() / row)
    if axis > 1 { most = min2(most, if axis == 2 { c.s.grid_y } else { c.s.grid_z }) }
    mut at = 0
    while at < blocks {
        let fit = cuda_fit(c.k.d[r + KER_RATE()], row, blocks - at)
        let look = c.k.d[r + KER_RATE()] == 0 || fit < blocks - at
        let take = min2(fit, most)
        let rounds = min2(take * row, side * (row / thick) - at * row)
        if look || c.s.queued > CUDA_LONG() || c.s.waiting >= 64 || c.s.nrec == CUDA_RECS() {
            if !cuda_verdicts(c) { return 2 }
            if cuda_owes(c, job[7]) >= 0 { return 1 }
            if at == 0 || !look { if cuda_stopped(c, job[7]) { return 1 } }
        }
        let t = if look { cuda_now(c) } else { 0 }
        let e = cuda_part(c, r, job, axis, z0, at, take)
        if e != 0 { return e }
        at += take
        if look {
            if !cuda_verdicts(c) { return 2 }
            c.k.d[r + KER_RATE()] = min2(max2(min2(cuda_now(c) - t, 1000000000000) * 1000000 / rounds, 1), CUDA_SLOW())
            if cuda_owes(c, job[7]) >= 0 { return 1 }
            if at < blocks && cuda_stopped(c, job[7]) { return 1 }
        } else {
            let rate = c.k.d[r + KER_RATE()]
            c.s.queued += if rate > 1000000000000000000 / rounds { 1000000000000 } else { rounds * rate / 1000000 }
        }
    }
    return 0
}

fn cuda_stopped(mut c: Cuda, task: int) -> bool {
    if c.who.stop == 0 { return false }
    if cuda_c(c, c.who.stop, task, 0, 0, 0, 0) == 0 { return false }
    cuda_judge(c, task, 3)
    return true
}

// How many rows of blocks the next part should have, for a kernel that takes rate femtoseconds a round
fn cuda_fit(rate: int, row: int, blocks: int) -> int {
    let rounds = if rate == 0 { CUDA_FIRST() } else { CUDA_LONG() / 2 * 1000000 / rate }
    // The rest goes at once when it takes less than two parts
    if blocks <= 2 * rounds / row { return blocks }
    return max2(1, rounds / row)
}

// Starts take rows of blocks of the axis, from number at on
fn cuda_part(mut c: Cuda, r: int, job: i64_buf, axis: int, z0: int, at: int, take: int) -> int {
    let from = at * c.shape[axis - 1]
    let gx = if axis == 1 { take } else { (job[4] + c.shape[0] - 1) / c.shape[0] }
    let gy = if axis == 2 { take } else if axis == 3 { (job[5] + c.shape[1] - 1) / c.shape[1] } else { 1 }
    let checks = c.k.d[r + KER_CHECKS()] > 0
    let x0 = if axis == 1 { from } else { 0 }
    let y0 = if axis == 2 { from } else { 0 }
    let z1 = if axis == 3 { z0 + from } else { z0 }
    ints_push(c.parts, job[7])
    ints_push(c.parts, if checks { c.s.nrec } else { 0 - 1 })
    ints_push(c.parts, job[4])
    ints_push(c.parts, job[5])
    ints_push(c.parts, x0)
    ints_push(c.parts, y0)
    ints_push(c.parts, z1)
    ints_push(c.parts, r)
    ints_push(c.parts, c.s.label)
    c.par[0] = c.s.recs + 8 * CUDA_REC_WORDS() * c.s.nrec
    if checks { c.s.nrec += 1 }
    c.par[2] = job[6] + (x0 << 32)
    c.par[3] = y0 + (z1 << 32)
    c.cfg[0] = gx + (gy << 32)
    c.cfg[1] = (if axis == 3 { take } else { 1 }) + (c.shape[0] << 32)
    c.cfg[2] = c.shape[1] + (c.shape[2] << 32)
    c.cfg[3] = 0
    c.cfg[4] = c.s.stream
    c.cfg[5] = 0
    c.cfg[6] = 0
    if c.s.since == 0 { c.s.since = cuda_now(c) }
    c.s.waiting += 1
    if cu(c, DF_LAUNCH(), host_addr_i(c.cfg), c.k.d[r + KER_FUN()], host_addr_i(c.ptr), 0) == 0 { return 0 }
    return cuda_error(c, DF_LAUNCH(), "the driver does not start the kernel")
}

// ---- the end ----------------------------------------------------------------------------------------------------------------------------
fn cuda_forget_range(mut c: Cuda, p: int, bytes: int) {
    if c.s.open != 1 { return }
    let from = rows_at(c.kept, p)
    mut to = from
    mut used = false
    while to < c.kept.n && c.kept.d[to] < p + bytes {
        if c.kept.d[to + 3] == c.s.epoch { used = true }
        to += 4
    }
    if from == to || !cuda_ready(c) { return }
    if used { cuda_settle(c) }
    mut i = from
    while i < to {
        cuda_drop_kept(c, i)
        i += 4
    }
    rows_cut(c.kept, from, to)
}

fn cuda_forget(mut c: Cuda, word: int, block: int, bytes: int) {
    let r = (word - 1) * D_SIZE()
    if word < 1 || r >= c.d.n { return }
    if c.d.d[r + D_START()] != block { return }
    cuda_forget_range(c, block, bytes)
    if c.s.open == 1 && c.d.d[r + D_EPOCH()] == c.s.epoch { if cuda_ready(c) { cuda_settle(c) } }
    if c.s.open == 1 && c.d.d[r + D_KIND()] == TW_DEVICE() {
        // The next block of this size takes the twin over
        if c.pool.n < 128 {
            ints_push(c.pool, c.d.d[r + D_BYTES()])
            ints_push(c.pool, c.d.d[r + D_DEV()])
        } else if cuda_ready(c) { cu(c, DF_FREE(), c.d.d[r + D_DEV()], 0, 0, 0) }
    }
    if c.s.open == 1 && c.d.d[r + D_PIN()] == 1 {
        if cuda_ready(c) { cu(c, DF_UNREGISTER(), block, 0, 0, 0) }
        c.s.pinned -= c.d.d[r + D_BYTES()]
    }
    c.d.d[r + D_START()] = 0
    c.d.d[r + D_KIND()] = TW_NONE()
    c.d.d[r + D_PIN()] = 0
    c.d.d[r + D_EPOCH()] = 0
    ints_push(c.gone, r)
}

// Gives everything back. Blocks that still exist forget the card
fn cuda_close(mut c: Cuda) {
    if c.s.open == 1 { if cuda_ready(c) { cuda_settle(c) } }
    mut i = 0
    while i < c.d.n {
        if c.d.d[i + D_START()] != 0 {
            c.w[7] = 0
            if cuda_block(c, c.d.d[i + D_START()]) == i { cuda_copy(c, c.out[2], host_addr_i(c.w) + 56, 8) }
            cuda_forget(c, i / D_SIZE() + 1, c.d.d[i + D_START()], c.d.d[i + D_BYTES()])
        }
        i += D_SIZE()
    }
    if c.s.open == 1 {
        while cuda_make_room(c) { c.s.err = 0 }
        i = 0
        while i < c.k.n {
            cu(c, DF_UNLOAD(), c.k.d[i + KER_MODULE()], 0, 0, 0)
            i += KER_SIZE()
        }
    }
    cuda_let_go(c)
    c.s.open = 2
    c.k.n = 0
    c.texts.n = 0
    cuda_say(c, "CUDA: closed")
}

// ---- for the front end ---------------------------------------------------------------------------------------------------------------------
// Is a launch worth it? rounds of about cost nanoseconds each on one core. A launch with its wait takes about 50
// microseconds together with the copies, and what a few cores do meanwhile
fn cuda_worth(rounds: int, cost: int) -> bool { return rounds >= 2000 && rounds * max2(cost, 1) > 200000 }

// Name of the card, for reports
fn cuda_name(mut c: Cuda, mut o: Bytes) {
    c.name.n = 0
    while c.name.n < 120 { put(c.name, 0) }
    if c.s.open != 1 { return }
    cu(c, DF_NAME(), host_addr(c.name.d), 120, c.s.device, 0)
    mut i = 0
    while i < 119 && c.name.d[i] != 0 {
        put(o, c.name.d[i])
        i += 1
    }
}
