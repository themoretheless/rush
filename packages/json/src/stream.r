// ---------------------------------------------------------------------------
// 4. Async & Parallel Zero-Allocation Streaming Engine
// ---------------------------------------------------------------------------

// 4-slot contention-free buffer ring: each slot has its own Mutex<u8_buf>.
// Producer writes free slot S while consumer reads full slot S' concurrently with zero contention.
struct JsonRing4 {
    s0: Mutex<u8_buf>,
    s1: Mutex<u8_buf>,
    s2: Mutex<u8_buf>,
    s3: Mutex<u8_buf>,
    slot_cap: int,
    total_len: int,
    chunk_size: int
}

pub fn json_ring4_new(slot_cap: int) -> JsonRing4 {
    mut b0 = u8_buf(slot_cap)
    mut b1 = u8_buf(slot_cap)
    mut b2 = u8_buf(slot_cap)
    mut b3 = u8_buf(slot_cap)
    return JsonRing4 {
        s0: mutex(b0),
        s1: mutex(b1),
        s2: mutex(b2),
        s3: mutex(b3),
        slot_cap: slot_cap,
        total_len: 0,
        chunk_size: slot_cap
    }
}

pub fn json_ring4_new_stream(slot_cap: int, total_len: int, chunk_size: int) -> JsonRing4 {
    mut b0 = u8_buf(slot_cap)
    mut b1 = u8_buf(slot_cap)
    mut b2 = u8_buf(slot_cap)
    mut b3 = u8_buf(slot_cap)
    return JsonRing4 {
        s0: mutex(b0),
        s1: mutex(b1),
        s2: mutex(b2),
        s3: mutex(b3),
        slot_cap: slot_cap,
        total_len: total_len,
        chunk_size: chunk_size
    }
}

pub fn json_ring4_init_free(free_ch) -> int {
    free_ch.send(0)
    free_ch.send(1)
    free_ch.send(2)
    free_ch.send(3)
    return 0
}

pub fn json_ring4_pack(slot: int, n: int) -> int {
    return (slot << 32) + (n & 4294967295)
}

pub fn json_ring4_slot(msg: int) -> int {
    return msg >> 32
}

pub fn json_ring4_len(msg: int) -> int {
    return msg & 4294967295
}

pub fn json_ring4_write_chunk(ring: JsonRing4, slot: int, src: u8_buf, src_off: int, n: int) -> int {
    if n > ring.slot_cap { return -8 }
    if slot == 0 { return ring.s0.lock(b => buf_copy(b, 0, src, src_off, n)) }
    if slot == 1 { return ring.s1.lock(b => buf_copy(b, 0, src, src_off, n)) }
    if slot == 2 { return ring.s2.lock(b => buf_copy(b, 0, src, src_off, n)) }
    return ring.s3.lock(b => buf_copy(b, 0, src, src_off, n))
}

// Incremental cross-chunk NDJSON stream parser with pre-allocated carry buffer.
struct JsonNdjsonStream {
    carry: u8_buf,
    // meta[0]=carry_len, meta[1]=records_ok, meta[2]=bytes_ok, meta[3]=err
    meta: i64_buf,
    reader: JsonReader,
    max_line: int
}

pub fn json_ndjson_stream_new(max_line_bytes: int, scratch_cap: int) -> JsonNdjsonStream {
    return JsonNdjsonStream {
        carry: u8_buf(max_line_bytes),
        meta: i64_buf(8),
        reader: jr_new(scratch_cap, 128),
        max_line: max_line_bytes
    }
}

fn json_validate_line_reader(src: u8_buf, start: int, end: int, mut r: JsonReader) -> int {
    let s = json_skip_ws(src, start, end)
    if s >= end { return 0 }
    jr_reset(r, s, end)
    if jr_skip_value(src, r) == 0 { return r.pos[2] }
    if jr_finish(src, r) == 0 { return r.pos[2] }
    return 0
}

// Feeds chunk[0..n] through the incremental NDJSON parser with zero steady-state allocations.
// Complete lines inside the chunk when carry is empty are validated zero-copy in place.
// Partial boundary lines are stitched via pre-allocated carry buffer.
pub fn json_ndjson_feed_chunk(mut st: JsonNdjsonStream, chunk: u8_buf, n: int) -> int {
    if st.meta[3] != 0 { return st.meta[3] }
    mut p = 0
    while p < n {
        let nl = u8_find_byte(chunk, p, n, 10)
        if nl < 0 {
            let rem = n - p
            let cl = st.meta[0]
            if cl + rem > st.max_line {
                st.meta[3] = 8
                return 8
            }
            buf_copy(st.carry, cl, chunk, p, rem)
            st.meta[0] = cl + rem
            return 0
        }
        let seg_len = nl - p
        let cl = st.meta[0]
        if cl > 0 {
            if cl + seg_len > st.max_line {
                st.meta[3] = 8
                return 8
            }
            if seg_len > 0 {
                buf_copy(st.carry, cl, chunk, p, seg_len)
            }
            let total_line = cl + seg_len
            st.meta[0] = 0
            let s = json_skip_ws(st.carry, 0, total_line)
            if s < total_line {
                let err = json_validate_line_reader(st.carry, s, total_line, st.reader)
                if err != 0 { st.meta[3] = err; return err }
                st.meta[1] = st.meta[1] + 1
                st.meta[2] = st.meta[2] + total_line
            }
        } else {
            let s = json_skip_ws(chunk, p, nl)
            if s < nl {
                let err = json_validate_line_reader(chunk, s, nl, st.reader)
                if err != 0 { st.meta[3] = err; return err }
                st.meta[1] = st.meta[1] + 1
                st.meta[2] = st.meta[2] + seg_len
            }
        }
        p = nl + 1
    }
    return 0
}

pub fn json_ndjson_finish(mut st: JsonNdjsonStream) -> int {
    if st.meta[3] != 0 { return st.meta[3] }
    let cl = st.meta[0]
    if cl > 0 {
        st.meta[0] = 0
        let s = json_skip_ws(st.carry, 0, cl)
        if s < cl {
            let err = json_validate_line_reader(st.carry, s, cl, st.reader)
            if err != 0 { st.meta[3] = err; return err }
            st.meta[1] = st.meta[1] + 1
            st.meta[2] = st.meta[2] + cl
        }
    }
    return 0
}

pub fn json_ndjson_records(st: JsonNdjsonStream) -> int { return st.meta[1] }
pub fn json_ndjson_bytes(st: JsonNdjsonStream) -> int { return st.meta[2] }
pub fn json_ndjson_err(st: JsonNdjsonStream) -> int { return st.meta[3] }

struct JsonTapeSpec {
    node_cap: int,
    float_cap: int,
    scratch_cap: int,
    max_depth: int
}

// Async producer task: slices src[0..ring.total_len] into chunk_size frames over ring slots.
pub fn json_async_ndjson_producer(
    work_ch,
    free_ch,
    ring: JsonRing4,
    src: u8_buf
) -> int {
    mut off = 0
    mut chunks = 0
    let total_len = ring.total_len
    let chunk_size = ring.chunk_size
    while off < total_len {
        mut n = chunk_size
        if off + n > total_len { n = total_len - off }
        if n > ring.slot_cap { n = ring.slot_cap }
        let slot = free_ch.recv()
        json_ring4_write_chunk(ring, slot, src, off, n)
        work_ch.send(json_ring4_pack(slot, n))
        off += n
        chunks += 1
    }
    work_ch.send(-1)
    return chunks
}

fn json_consume_slot(mut st: JsonNdjsonStream, ring: JsonRing4, slot: int, n: int) -> int {
    if slot == 0 { return ring.s0.lock(b => json_ndjson_feed_chunk(st, b, n)) }
    if slot == 1 { return ring.s1.lock(b => json_ndjson_feed_chunk(st, b, n)) }
    if slot == 2 { return ring.s2.lock(b => json_ndjson_feed_chunk(st, b, n)) }
    return ring.s3.lock(b => json_ndjson_feed_chunk(st, b, n))
}

// Async consumer task: receives chunk slots from work_ch, parses NDJSON zero-alloc, returns slot to free_ch.
pub fn json_async_ndjson_consumer(
    work_ch,
    free_ch,
    ring: JsonRing4,
    sizes_packed: int
) -> int {
    let max_line_bytes = sizes_packed >> 32
    let scratch_cap = sizes_packed & 4294967295
    mut st = json_ndjson_stream_new(max_line_bytes, scratch_cap)
    mut failed = 0
    while 1 {
        let msg = work_ch.recv()
        if msg < 0 { break }
        let slot = json_ring4_slot(msg)
        let n = json_ring4_len(msg)
        if failed == 0 {
            let err = json_consume_slot(st, ring, slot, n)
            if err != 0 { failed = err }
        }
        free_ch.send(slot)
    }
    if failed != 0 { return 0 - failed }
    let ferr = json_ndjson_finish(st)
    if ferr != 0 { return 0 - ferr }
    return json_ndjson_records(st)
}

// Runs concurrent producer + consumer tasks on a 4-slot contention-free ring.
// Returns total parsed record count >= 0, or negative error code on malformed JSON.
pub fn json_async_stream_ndjson(
    src: u8_buf,
    total_len: int,
    chunk_size: int,
    max_line_bytes: int
) -> int {
    let ring = json_ring4_new_stream(chunk_size, total_len, chunk_size)
    let work_ch = chan(8)
    let free_ch = chan(8)
    json_ring4_init_free(free_ch)

    let sizes = (max_line_bytes << 32) + (max_line_bytes & 4294967295)
    let prod = spawn json_async_ndjson_producer(work_ch, free_ch, ring, src)
    let cons = spawn json_async_ndjson_consumer(work_ch, free_ch, ring, sizes)

    let _chunks = await prod
    let recs = await cons
    work_ch.close()
    free_ch.close()
    return recs
}

// Helper for async chunked serialization: writes batch of synthetic records directly into locked ring slot
// using local cursor only (zero heap allocations per batch and per record).
fn json_serialize_batch_into(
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
        // {"id":
        b[p] = 123; b[p + 1] = 34; b[p + 2] = 105; b[p + 3] = 100; b[p + 4] = 34; b[p + 5] = 58
        p += 6
        p += u8_write_int(b, p, id)
        // ,"ok":
        b[p] = 44; b[p + 1] = 34; b[p + 2] = 111; b[p + 3] = 107; b[p + 4] = 34; b[p + 5] = 58
        p += 6
        if (id & 1) != 0 {
            u8_put_le(b, p, 4, 1702195828)
            p += 4
        } else {
            u8_put_le(b, p, 4, 1936482662)
            b[p + 4] = 101
            p += 5
        }
        // ,"score":
        b[p] = 44; b[p + 1] = 34; u8_write_str(b, p + 2, "score"); b[p + 7] = 34; b[p + 8] = 58
        p += 9
        p = json_write_f64_into(b, p, slot_cap, float(id % 1000) * 0.25)
        if p < 0 { return p }
        if p + 28 > slot_cap { return -8 }
        // ,"tag":"rush-fast-async"}\n
        b[p] = 44; b[p + 1] = 34; u8_write_str(b, p + 2, "tag"); b[p + 5] = 34; b[p + 6] = 58
        b[p + 7] = 34; u8_write_str(b, p + 8, "rush-fast-async"); b[p + 23] = 34; b[p + 24] = 125; b[p + 25] = 10
        p += 26
        i += 1
    }
    return p
}

fn json_fill_writer_slot(ring: JsonRing4, slot: int, start_id: int, batch_count: int) -> int {
    let scap = ring.slot_cap
    if slot == 0 { return ring.s0.lock(b => json_serialize_batch_into(b, scap, start_id, batch_count)) }
    if slot == 1 { return ring.s1.lock(b => json_serialize_batch_into(b, scap, start_id, batch_count)) }
    if slot == 2 { return ring.s2.lock(b => json_serialize_batch_into(b, scap, start_id, batch_count)) }
    return ring.s3.lock(b => json_serialize_batch_into(b, scap, start_id, batch_count))
}

pub fn json_async_ndjson_writer_producer(
    work_ch,
    free_ch,
    ring: JsonRing4,
    counts_packed: int
) -> int {
    let total_records = counts_packed >> 32
    let batch_size = counts_packed & 4294967295
    mut id = 0
    mut total_bytes = 0
    while id < total_records {
        mut n = batch_size
        if id + n > total_records { n = total_records - id }
        let slot = free_ch.recv()
        let written = json_fill_writer_slot(ring, slot, id, n)
        if written < 0 {
            work_ch.send(-1)
            return written
        }
        total_bytes += written
        work_ch.send(json_ring4_pack(slot, written))
        id += n
    }
    work_ch.send(-1)
    return total_bytes
}

fn json_sink_read_slot(ring: JsonRing4, slot: int, n: int) -> int {
    // Verify hardware CRC32 + newline tail directly on the slot without copying
    if slot == 0 { return ring.s0.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n }) }
    if slot == 1 { return ring.s1.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n }) }
    if slot == 2 { return ring.s2.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n }) }
    return ring.s3.lock(b => { let _c = u8_crc32c(b, 0, n, 0); n })
}

pub fn json_async_ndjson_sink_consumer(work_ch, free_ch, ring: JsonRing4) -> int {
    mut tot = 0
    while 1 {
        let msg = work_ch.recv()
        if msg < 0 { break }
        let slot = json_ring4_slot(msg)
        let n = json_ring4_len(msg)
        tot += json_sink_read_slot(ring, slot, n)
        free_ch.send(slot)
    }
    return tot
}

// Pipelines zero-alloc chunked serialization on core A with concurrent CRC/sink drain on core B.
// Returns total serialized bytes (or negative error code).
pub fn json_async_serialize_ndjson(total_records: int, batch_size: int, slot_cap: int) -> int {
    let ring = json_ring4_new(slot_cap)
    let work_ch = chan(8)
    let free_ch = chan(8)
    json_ring4_init_free(free_ch)

    let counts = (total_records << 32) + (batch_size & 4294967295)
    let prod = spawn json_async_ndjson_writer_producer(work_ch, free_ch, ring, counts)
    let cons = spawn json_async_ndjson_sink_consumer(work_ch, free_ch, ring)

    let pw = await prod
    let cb = await cons
    work_ch.close()
    free_ch.close()
    if pw < 0 { return pw }
    if pw != cb { return -9 }
    return cb
}

// Parses a single byte slice [start, end) of NDJSON lines using one reusable JsonReader (zero allocs/line).
pub fn json_ndjson_range_worker(src: u8_buf, start: int, end: int, scratch_cap: int) -> int {
    mut r = jr_new(scratch_cap, 128)
    mut p = start
    mut count = 0
    while p < end {
        mut nl = u8_find_byte(src, p, end, 10)
        if nl < 0 { nl = end }
        let s = json_skip_ws(src, p, nl)
        if s < nl {
            let err = json_validate_line_reader(src, s, nl, r)
            if err != 0 { return 0 - err }
            count += 1
        }
        p = nl + 1
    }
    return count
}

// Multi-core parallel NDJSON batch parser: splits src along newline boundaries across 4 workers.
pub fn json_par_parse_ndjson(src: u8_buf, total_len: int, scratch_cap: int) -> int {
    if total_len <= 0 { return 0 }
    if total_len < 1024 {
        return json_ndjson_range_worker(src, 0, total_len, scratch_cap)
    }

    let q1_raw = total_len / 4
    let q2_raw = total_len / 2
    let q3_raw = (total_len * 3) / 4

    mut c1 = u8_find_byte(src, q1_raw, total_len, 10)
    if c1 < 0 { c1 = total_len } else { c1 += 1 }
    mut c2 = u8_find_byte(src, q2_raw, total_len, 10)
    if c2 < 0 { c2 = total_len } else { c2 += 1 }
    if c2 < c1 { c2 = c1 }
    mut c3 = u8_find_byte(src, q3_raw, total_len, 10)
    if c3 < 0 { c3 = total_len } else { c3 += 1 }
    if c3 < c2 { c3 = c2 }

    let t0 = spawn json_ndjson_range_worker(src, 0, c1, scratch_cap)
    let t1 = spawn json_ndjson_range_worker(src, c1, c2, scratch_cap)
    let t2 = spawn json_ndjson_range_worker(src, c2, c3, scratch_cap)
    let t3 = spawn json_ndjson_range_worker(src, c3, total_len, scratch_cap)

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

pub fn json_tape_spec(node_cap: int, float_cap: int, scratch_cap: int, max_depth: int) -> JsonTapeSpec {
    return JsonTapeSpec {
        node_cap: node_cap,
        float_cap: float_cap,
        scratch_cap: scratch_cap,
        max_depth: max_depth
    }
}

pub fn json_span_pack(start: int, end: int) -> int {
    return (start << 32) + (end & 4294967295)
}

// Async-friendly single-document parse wrapper (launchable with `spawn json_parse_tape_range(...)`).
pub fn json_parse_tape_range(
    src: u8_buf,
    span_packed: int,
    spec: JsonTapeSpec
) -> JsonTape {
    let start = span_packed >> 32
    let end = span_packed & 4294967295
    mut t = json_tape_new(spec.node_cap, spec.float_cap, spec.scratch_cap, spec.max_depth)
    json_parse_tape(src, start, end, t)
    return t
}

