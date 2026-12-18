// ---------------------------------------------------------------------------
// 4. Async & Parallel Zero-Allocation Multi-Document YAML Streaming Engine
// ---------------------------------------------------------------------------

struct YamlRing4 {
    s0: Mutex<u8_buf>,
    s1: Mutex<u8_buf>,
    s2: Mutex<u8_buf>,
    s3: Mutex<u8_buf>,
    slot_cap: int,
    total_len: int,
    chunk_size: int
}

pub fn yaml_ring4_new(slot_cap: int) -> YamlRing4 {
    mut b0 = u8_buf(slot_cap)
    mut b1 = u8_buf(slot_cap)
    mut b2 = u8_buf(slot_cap)
    mut b3 = u8_buf(slot_cap)
    return YamlRing4 {
        s0: mutex(b0), s1: mutex(b1), s2: mutex(b2), s3: mutex(b3),
        slot_cap: slot_cap, total_len: 0, chunk_size: slot_cap
    }
}

pub fn yaml_ring4_new_stream(slot_cap: int, total_len: int, chunk_size: int) -> YamlRing4 {
    mut b0 = u8_buf(slot_cap)
    mut b1 = u8_buf(slot_cap)
    mut b2 = u8_buf(slot_cap)
    mut b3 = u8_buf(slot_cap)
    return YamlRing4 {
        s0: mutex(b0), s1: mutex(b1), s2: mutex(b2), s3: mutex(b3),
        slot_cap: slot_cap, total_len: total_len, chunk_size: chunk_size
    }
}

pub fn yaml_ring4_init_free(free_ch) -> int {
    free_ch.send(0)
    free_ch.send(1)
    free_ch.send(2)
    free_ch.send(3)
    return 0
}

pub fn yaml_ring4_pack(slot: int, n: int) -> int {
    return (slot << 32) + (n & 4294967295)
}

pub fn yaml_ring4_slot(msg: int) -> int { return msg >> 32 }
pub fn yaml_ring4_len(msg: int) -> int { return msg & 4294967295 }

pub fn yaml_ring4_write_chunk(ring: YamlRing4, slot: int, src: u8_buf, src_off: int, n: int) -> int {
    if n > ring.slot_cap { return -8 }
    if slot == 0 { return ring.s0.lock(b => buf_copy(b, 0, src, src_off, n)) }
    if slot == 1 { return ring.s1.lock(b => buf_copy(b, 0, src, src_off, n)) }
    if slot == 2 { return ring.s2.lock(b => buf_copy(b, 0, src, src_off, n)) }
    return ring.s3.lock(b => buf_copy(b, 0, src, src_off, n))
}

// Incremental cross-chunk multi-document YAML stream parser with carry stitching
// and zero-copy parsing on complete in-chunk documents.
struct YamlDocStream {
    carry: u8_buf,
    // meta[0]=carry_len, meta[1]=docs_ok, meta[2]=bytes_ok, meta[3]=err, meta[4]=cur_line_start
    meta: i64_buf,
    tape: YamlTape,
    max_doc: int
}

pub fn yaml_doc_stream_new(max_doc_bytes: int, node_cap: int, scratch_cap: int) -> YamlDocStream {
    return YamlDocStream {
        carry: u8_buf(max_doc_bytes),
        meta: i64_buf(8),
        tape: yaml_tape_new(node_cap, 32, scratch_cap, 64),
        max_doc: max_doc_bytes
    }
}

fn yaml_parse_all_docs_in(src: u8_buf, start: int, end: int, mut tape: YamlTape, mut meta: i64_buf) -> int {
    mut p = start
    while p < end {
        let rc = yaml_parse_next_doc(src, p, end, tape)
        if rc == -1 { break }
        if rc != 0 { meta[3] = rc; return rc }
        meta[1] = meta[1] + 1
        meta[2] = meta[2] + (yaml_tape_next_pos(tape) - p)
        p = yaml_tape_next_pos(tape)
    }
    return 0
}

// Appends/stitches lines from chunk[0..n] cleanly, handling arbitrary split points (even inside `---`!),
// and immediately parses completed documents without per-doc or per-chunk allocations.
pub fn yaml_doc_stream_feed_chunk(mut st: YamlDocStream, chunk: u8_buf, n: int) -> int {
    if st.meta[3] != 0 { return st.meta[3] }
    mut p = 0

    // Fast path when carry is empty: find last line-start `---` inside chunk, parse preceding docs zero-copy!
    if st.meta[0] == 0 && n >= 128 {
        mut cut = -1
        mut s = 0
        while s + 3 <= n {
            let hit = yaml_find_doc_sep(chunk, s, n)
            if hit < 0 { break }
            cut = hit
            s = hit + 3
        }
        if cut > 0 {
            let err = yaml_parse_all_docs_in(chunk, 0, cut, st.tape, st.meta)
            if err != 0 { return err }
            let rem = n - cut
            if rem > st.max_doc { st.meta[3] = 8; return 8 }
            buf_copy(st.carry, 0, chunk, cut, rem)
            st.meta[0] = rem
            // Point cur_line_start to last incomplete line in carry
            mut r = rem - 1
            while r >= 0 && st.carry[r] != 10 { r -= 1 }
            st.meta[4] = r + 1
            return 0
        }
    }

    // Line-by-line carry stitching (handles tiny chunks & split `---` / `...` seamlessly)
    while p < n {
        let nl = u8_find_byte(chunk, p, n, 10)
        if nl < 0 {
            let rem = n - p
            let cl = st.meta[0]
            if cl + rem > st.max_doc { st.meta[3] = 8; return 8 }
            buf_copy(st.carry, cl, chunk, p, rem)
            st.meta[0] = cl + rem
            return 0
        }
        let line_piece = (nl - p) + 1
        let cl = st.meta[0]
        if cl + line_piece > st.max_doc { st.meta[3] = 8; return 8 }
        buf_copy(st.carry, cl, chunk, p, line_piece)
        let new_cl = cl + line_piece
        st.meta[0] = new_cl

        let ls = st.meta[4]
        let is_sep = yaml_is_doc_start_at(st.carry, ls, new_cl)
        if is_sep != 0 && ls > 0 {
            // Document boundary reached at `ls`: parse st.carry[0..ls]!
            let err = yaml_parse_all_docs_in(st.carry, 0, ls, st.tape, st.meta)
            if err != 0 { return err }
            // Shift remaining `---...\n` line (length new_cl - ls) to carry[0..]
            let tail_len = new_cl - ls
            buf_copy(st.carry, 0, st.carry, ls, tail_len)
            st.meta[0] = tail_len
            st.meta[4] = tail_len
        } else {
            st.meta[4] = new_cl
        }
        p = nl + 1
    }
    return 0
}

pub fn yaml_doc_stream_finish(mut st: YamlDocStream) -> int {
    if st.meta[3] != 0 { return st.meta[3] }
    let cl = st.meta[0]
    if cl > 0 {
        st.meta[0] = 0
        st.meta[4] = 0
        return yaml_parse_all_docs_in(st.carry, 0, cl, st.tape, st.meta)
    }
    return 0
}

pub fn yaml_doc_stream_docs(st: YamlDocStream) -> int { return st.meta[1] }
pub fn yaml_doc_stream_bytes(st: YamlDocStream) -> int { return st.meta[2] }
pub fn yaml_doc_stream_err(st: YamlDocStream) -> int { return st.meta[3] }

// Async producer (4 args max)
pub fn yaml_async_doc_producer(work_ch, free_ch, ring: YamlRing4, src: u8_buf) -> int {
    mut off = 0
    mut chunks = 0
    let total_len = ring.total_len
    let chunk_size = ring.chunk_size
    while off < total_len {
        mut n = chunk_size
        if off + n > total_len { n = total_len - off }
        if n > ring.slot_cap { n = ring.slot_cap }
        let slot = free_ch.recv()
        yaml_ring4_write_chunk(ring, slot, src, off, n)
        work_ch.send(yaml_ring4_pack(slot, n))
        off += n
        chunks += 1
    }
    work_ch.send(-1)
    return chunks
}

fn yaml_consume_slot(mut st: YamlDocStream, ring: YamlRing4, slot: int, n: int) -> int {
    if slot == 0 { return ring.s0.lock(b => yaml_doc_stream_feed_chunk(st, b, n)) }
    if slot == 1 { return ring.s1.lock(b => yaml_doc_stream_feed_chunk(st, b, n)) }
    if slot == 2 { return ring.s2.lock(b => yaml_doc_stream_feed_chunk(st, b, n)) }
    return ring.s3.lock(b => yaml_doc_stream_feed_chunk(st, b, n))
}

// Async consumer (4 args max)
pub fn yaml_async_doc_consumer(work_ch, free_ch, ring: YamlRing4, sizes_packed: int) -> int {
    let max_doc = sizes_packed >> 32
    let scratch_cap = sizes_packed & 4294967295
    mut st = yaml_doc_stream_new(max_doc, 256, scratch_cap)
    mut failed = 0
    while 1 {
        let msg = work_ch.recv()
        if msg < 0 { break }
        let slot = yaml_ring4_slot(msg)
        let n = yaml_ring4_len(msg)
        if failed == 0 {
            let err = yaml_consume_slot(st, ring, slot, n)
            if err != 0 { failed = err }
        }
        free_ch.send(slot)
    }
    if failed != 0 { return 0 - failed }
    let ferr = yaml_doc_stream_finish(st)
    if ferr != 0 { return 0 - ferr }
    return yaml_doc_stream_docs(st)
}

pub fn yaml_async_stream_docs(
    src: u8_buf,
    total_len: int,
    chunk_size: int,
    max_doc_bytes: int
) -> int {
    let ring = yaml_ring4_new_stream(chunk_size, total_len, chunk_size)
    let work_ch = chan(8)
    let free_ch = chan(8)
    yaml_ring4_init_free(free_ch)

    let sizes = (max_doc_bytes << 32) + (max_doc_bytes & 4294967295)
    let prod = spawn yaml_async_doc_producer(work_ch, free_ch, ring, src)
    let cons = spawn yaml_async_doc_consumer(work_ch, free_ch, ring, sizes)

    let _c = await prod
    let docs = await cons
    work_ch.close()
    free_ch.close()
    return docs
}

// Zero-alloc batch multi-doc YAML writer directly into locked slot buffer.
fn yaml_serialize_batch_into(
    mut b: u8_buf,
    slot_cap: int,
    start_id: int,
    batch_count: int
) -> int {
    mut p = 0
    mut i = 0
    while i < batch_count {
        let id = start_id + i
        if p + 96 > slot_cap { return -8 }
        // "---\nid: "
        b[p] = 45; b[p + 1] = 45; b[p + 2] = 45; b[p + 3] = 10
        u8_write_str(b, p + 4, "id: ")
        p += 8
        p += u8_write_int(b, p, id)
        // "\nok: "
        b[p] = 10; u8_write_str(b, p + 1, "ok: "); p += 5
        if (id & 1) != 0 {
            u8_put_le(b, p, 4, 1702195828)
            p += 4
        } else {
            u8_put_le(b, p, 4, 1936482662)
            b[p + 4] = 101
            p += 5
        }
        // "\nscore: "
        b[p] = 10; u8_write_str(b, p + 1, "score: "); p += 8
        p = yaml_write_f64_into(b, p, slot_cap, float(id % 1000) * 0.25)
        if p < 0 { return p }
        if p + 32 > slot_cap { return -8 }
        // "\nregion: eu-central-1\n"
        b[p] = 10
        let rlen = u8_write_str(b, p + 1, "region: eu-central-1")
        p += 1 + rlen
        b[p] = 10
        p += 1
        i += 1
    }
    return p
}

fn yaml_fill_writer_slot(ring: YamlRing4, slot: int, start_id: int, batch_count: int) -> int {
    let scap = ring.slot_cap
    if slot == 0 { return ring.s0.lock(b => yaml_serialize_batch_into(b, scap, start_id, batch_count)) }
    if slot == 1 { return ring.s1.lock(b => yaml_serialize_batch_into(b, scap, start_id, batch_count)) }
    if slot == 2 { return ring.s2.lock(b => yaml_serialize_batch_into(b, scap, start_id, batch_count)) }
    return ring.s3.lock(b => yaml_serialize_batch_into(b, scap, start_id, batch_count))
}

pub fn yaml_async_writer_producer(work_ch, free_ch, ring: YamlRing4, counts_packed: int) -> int {
    let total_docs = counts_packed >> 32
    let batch_size = counts_packed & 4294967295
    mut id = 0
    mut total_bytes = 0
    while id < total_docs {
        mut n = batch_size
        if id + n > total_docs { n = total_docs - id }
        let slot = free_ch.recv()
        let written = yaml_fill_writer_slot(ring, slot, id, n)
        if written < 0 { work_ch.send(-1); return written }
        total_bytes += written
        work_ch.send(yaml_ring4_pack(slot, written))
        id += n
    }
    work_ch.send(-1)
    return total_bytes
}

fn yaml_sink_read_slot(ring: YamlRing4, slot: int, n: int) -> int {
    if slot == 0 { return ring.s0.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n }) }
    if slot == 1 { return ring.s1.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n }) }
    if slot == 2 { return ring.s2.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n }) }
    return ring.s3.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n })
}

pub fn yaml_async_sink_consumer(work_ch, free_ch, ring: YamlRing4) -> int {
    mut tot = 0
    while 1 {
        let msg = work_ch.recv()
        if msg < 0 { break }
        let slot = yaml_ring4_slot(msg)
        let n = yaml_ring4_len(msg)
        tot += yaml_sink_read_slot(ring, slot, n)
        free_ch.send(slot)
    }
    return tot
}

pub fn yaml_async_serialize_docs(total_docs: int, batch_size: int, slot_cap: int) -> int {
    let ring = yaml_ring4_new(slot_cap)
    let work_ch = chan(8)
    let free_ch = chan(8)
    yaml_ring4_init_free(free_ch)

    let counts = (total_docs << 32) + (batch_size & 4294967295)
    let prod = spawn yaml_async_writer_producer(work_ch, free_ch, ring, counts)
    let cons = spawn yaml_async_sink_consumer(work_ch, free_ch, ring)

    let pw = await prod
    let cb = await cons
    work_ch.close()
    free_ch.close()
    if pw < 0 { return pw }
    if pw != cb { return -9 }
    return cb
}

pub fn yaml_doc_range_worker(src: u8_buf, start: int, end: int, scratch_cap: int) -> int {
    mut t = yaml_tape_new(256, 32, scratch_cap, 64)
    mut p = start
    mut count = 0
    while p < end {
        let rc = yaml_parse_next_doc(src, p, end, t)
        if rc == -1 { break }
        if rc != 0 { return 0 - rc }
        count += 1
        p = yaml_tape_next_pos(t)
    }
    return count
}

pub fn yaml_par_parse_docs(src: u8_buf, total_len: int, scratch_cap: int) -> int {
    if total_len <= 0 { return 0 }
    if total_len < 1024 {
        return yaml_doc_range_worker(src, 0, total_len, scratch_cap)
    }
    let q1 = total_len / 4
    let q2 = total_len / 2
    let q3 = (total_len * 3) / 4

    mut c1 = yaml_find_doc_sep(src, q1, total_len)
    if c1 < 0 { c1 = total_len }
    mut c2 = yaml_find_doc_sep(src, q2, total_len)
    if c2 < 0 { c2 = total_len }
    if c2 < c1 { c2 = c1 }
    mut c3 = yaml_find_doc_sep(src, q3, total_len)
    if c3 < 0 { c3 = total_len }
    if c3 < c2 { c3 = c2 }

    let t0 = spawn yaml_doc_range_worker(src, 0, c1, scratch_cap)
    let t1 = spawn yaml_doc_range_worker(src, c1, c2, scratch_cap)
    let t2 = spawn yaml_doc_range_worker(src, c2, c3, scratch_cap)
    let t3 = spawn yaml_doc_range_worker(src, c3, total_len, scratch_cap)

    let r0 = await t0
    let r1 = await t1
    let r2 = await t2
    let r3 = await t3
    if r0 < 0 { return r0 }
    if r1 < 0 { return r1 }
    if r2 < 0 { return r2 }
    if r3 < 0 { return r3 }
    return r0 + r1 + r2 + r3
}

struct YamlTapeSpec {
    node_cap: int,
    float_cap: int,
    scratch_cap: int,
    max_depth: int
}

pub fn yaml_tape_spec(node_cap: int, float_cap: int, scratch_cap: int, max_depth: int) -> YamlTapeSpec {
    return YamlTapeSpec {
        node_cap: node_cap,
        float_cap: float_cap,
        scratch_cap: scratch_cap,
        max_depth: max_depth
    }
}

pub fn yaml_span_pack(start: int, end: int) -> int {
    return (start << 32) + (end & 4294967295)
}

pub fn yaml_parse_tape_range(src: u8_buf, span_packed: int, spec: YamlTapeSpec) -> YamlTape {
    let start = span_packed >> 32
    let end = span_packed & 4294967295
    mut t = yaml_tape_new(spec.node_cap, spec.float_cap, spec.scratch_cap, spec.max_depth)
    yaml_parse_tape(src, start, end, t)
    return t
}

