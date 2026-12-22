// ---------------------------------------------------------------------------
// 1. Zero-Allocation Flat Tape DOM (YamlTape)
// ---------------------------------------------------------------------------

struct YamlTape {
    kinds: u8_buf,
    a: i64_buf,
    b: i64_buf,
    floats: f64_buf,
    scratch: u8_buf,
    stack: i64_buf,
    modes: u8_buf,
    indents: i64_buf,
    counts: i64_buf,
    anchor_off: i64_buf,
    anchor_len: i64_buf,
    anchor_idx: i64_buf,
    // meta[0]=len, meta[1]=float_len, meta[2]=scratch_len, meta[3]=err,
    // meta[4]=err_pos, meta[5]=anchor_count, meta[6]=next_doc_pos
    meta: i64_buf,
    tmp: i64_buf,
    f_tmp: f64_buf,
    cap: int,
    float_cap: int,
    scratch_cap: int,
    max_depth: int,
    max_anchors: int
}

pub fn yaml_tape_new(node_cap: int, float_cap: int, scratch_cap: int, max_depth: int) -> YamlTape {
    let max_anc = 128
    return YamlTape {
        kinds: u8_buf(node_cap),
        a: i64_buf(node_cap),
        b: i64_buf(node_cap),
        floats: f64_buf(float_cap),
        scratch: u8_buf(scratch_cap),
        stack: i64_buf(max_depth),
        modes: u8_buf(max_depth),
        indents: i64_buf(max_depth),
        counts: i64_buf(max_depth),
        anchor_off: i64_buf(max_anc),
        anchor_len: i64_buf(max_anc),
        anchor_idx: i64_buf(max_anc),
        meta: i64_buf(8),
        tmp: i64_buf(8),
        f_tmp: f64_buf(2),
        cap: node_cap,
        float_cap: float_cap,
        scratch_cap: scratch_cap,
        max_depth: max_depth,
        max_anchors: max_anc
    }
}

pub fn yaml_tape_reset(mut t: YamlTape) -> int {
    t.meta[0] = 0
    t.meta[1] = 0
    t.meta[2] = 0
    t.meta[3] = 0
    t.meta[4] = 0
    t.meta[5] = 0
    t.meta[6] = 0
    return 0
}

pub fn yaml_tape_len(t: YamlTape) -> int { return t.meta[0] }
pub fn yaml_tape_err(t: YamlTape) -> int { return t.meta[3] }
pub fn yaml_tape_err_pos(t: YamlTape) -> int { return t.meta[4] }
pub fn yaml_tape_next_pos(t: YamlTape) -> int { return t.meta[6] }
pub fn yaml_tape_kind(t: YamlTape, idx: int) -> int { return t.kinds[idx] }
pub fn yaml_tape_i64(t: YamlTape, idx: int) -> int { return t.a[idx] }

pub fn yaml_tape_resolve(t: YamlTape, idx0: int) -> int {
    mut idx = idx0
    mut hops = 0
    while idx >= 0 && t.kinds[idx] == 12 && hops < 16 {
        idx = t.a[idx]
        hops += 1
    }
    return idx
}

pub fn yaml_tape_has_alias_cycle(t: YamlTape, idx0: int) -> int {
    mut idx = idx0
    mut hops = 0
    while idx >= 0 && t.kinds[idx] == 12 && hops < 16 {
        idx = t.a[idx]
        hops += 1
    }
    if idx >= 0 && t.kinds[idx] == 12 { return 1 }
    return 0
}

pub fn yaml_tape_f64(t: YamlTape, idx0: int) -> float {
    let idx = yaml_tape_resolve(t, idx0)
    let k = t.kinds[idx]
    if k == 5 { return t.floats[t.a[idx]] }
    if k == 4 { return float(t.a[idx]) }
    return 0.0
}

pub fn yaml_tape_bool(t: YamlTape, idx0: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    if t.kinds[idx] == 3 { return 1 }
    return 0
}

pub fn yaml_tape_next(t: YamlTape, idx: int) -> int {
    let k = t.kinds[idx]
    if k == 8 || k == 10 { return t.a[idx] + 1 }
    return idx + 1
}

pub fn yaml_tape_str_eq(src: u8_buf, t: YamlTape, idx0: int, target: str) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    let k = t.kinds[idx]
    let off = t.a[idx]
    let slen = t.b[idx]
    if k == 6 { return u8_eq(src, off, slen, target) }
    if k == 7 { return u8_eq(t.scratch, off, slen, target) }
    return 0
}

pub fn yaml_tape_copy_str(src: u8_buf, t: YamlTape, idx0: int, mut dst: u8_buf, dst_off: int) -> int {
    let idx = yaml_tape_resolve(t, idx0)
    let k = t.kinds[idx]
    let off = t.a[idx]
    let slen = t.b[idx]
    if k == 6 { return buf_copy(dst, dst_off, src, off, slen) }
    if k == 7 { return buf_copy(dst, dst_off, t.scratch, off, slen) }
    return 0
}

pub fn yaml_tape_map_get(src: u8_buf, t: YamlTape, map_idx0: int, key: str) -> int {
    let map_idx = yaml_tape_resolve(t, map_idx0)
    if t.kinds[map_idx] != 8 { return -1 }
    let end_idx = t.a[map_idx]
    mut cur = map_idx + 1
    while cur < end_idx {
        if yaml_tape_str_eq(src, t, cur, key) != 0 {
            return yaml_tape_resolve(t, cur + 1)
        }
        cur = yaml_tape_next(t, cur + 1)
    }
    return -1
}

pub fn yaml_tape_seq_get(t: YamlTape, seq_idx0: int, elem_i: int) -> int {
    let seq_idx = yaml_tape_resolve(t, seq_idx0)
    if t.kinds[seq_idx] != 10 || elem_i < 0 { return -1 }
    let end_idx = t.a[seq_idx]
    mut cur = seq_idx + 1
    mut n = 0
    while cur < end_idx {
        if n == elem_i { return yaml_tape_resolve(t, cur) }
        cur = yaml_tape_next(t, cur)
        n += 1
    }
    return -1
}

fn yaml_tape_emit(mut t: YamlTape, k: int, va: int, vb: int) -> int {
    let n = t.meta[0]
    if n >= t.cap {
        t.meta[3] = 8
        return -1
    }
    t.kinds[n] = k
    t.a[n] = va
    t.b[n] = vb
    t.meta[0] = n + 1
    return n
}

fn yaml_buf_slice_eq(a: u8_buf, aoff: int, alen: int, b: u8_buf, boff: int, blen: int) -> int {
    if alen != blen { return 0 }
    mut i = 0
    while i + 8 <= alen {
        if u8_le(a, aoff + i, 8) != u8_le(b, boff + i, 8) { return 0 }
        i += 8
    }
    while i < alen {
        if a[aoff + i] != b[boff + i] { return 0 }
        i += 1
    }
    return 1
}

fn yaml_tape_reg_anchor(mut t: YamlTape, src: u8_buf, aoff: int, alen: int, node_idx: int) -> int {
    if alen <= 0 { return 0 }
    let cnt = t.meta[5]
    mut i = 0
    while i < cnt {
        if yaml_buf_slice_eq(src, t.anchor_off[i], t.anchor_len[i], src, aoff, alen) != 0 {
            t.anchor_idx[i] = node_idx
            return 0
        }
        i += 1
    }
    if cnt >= t.max_anchors {
        t.meta[3] = 8
        return 8
    }
    t.anchor_off[cnt] = aoff
    t.anchor_len[cnt] = alen
    t.anchor_idx[cnt] = node_idx
    t.meta[5] = cnt + 1
    return 0
}

fn yaml_tape_lookup_anchor(t: YamlTape, src: u8_buf, aoff: int, alen: int) -> int {
    mut i = t.meta[5] - 1
    while i >= 0 {
        if yaml_buf_slice_eq(src, t.anchor_off[i], t.anchor_len[i], src, aoff, alen) != 0 {
            // An alias inside its own container would make the document endless
            let node = yaml_tape_resolve(t, t.anchor_idx[i])
            if (t.kinds[node] == 8 || t.kinds[node] == 10) && t.a[node] == 0 { return -1 }
            return t.anchor_idx[i]
        }
        i -= 1
    }
    return -1
}

fn yaml_scan_name_end(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    while p < end {
        let c = src[p]
        if c <= 32 || c == 44 || c == 91 || c == 93 || c == 123 || c == 125 { break }
        p += 1
    }
    return p
}

// Emits a single- or double-quoted YAML string starting at p0 (at '\'' or '"') into Tape `t`.
// Returns byte index after closing quote, or -1 on error (sets t.meta[3..4]).
fn yaml_tape_parse_quoted(src: u8_buf, p0: int, end: int, mut t: YamlTape, anc_off: int, anc_len: int) -> int {
    let qchar = src[p0]
    if qchar == 39 {
        let err = yaml_parse_squote(src, p0 + 1, end, t.scratch, t.meta[2], t.scratch_cap, t.tmp)
        if err != 0 { t.meta[3] = err; t.meta[4] = t.tmp[0]; return -1 }
        mut kind = 6
        if t.tmp[3] != 0 {
            kind = 7
            t.meta[2] = t.meta[2] + t.tmp[2]
        }
        let idx = yaml_tape_emit(t, kind, t.tmp[1], t.tmp[2])
        if idx < 0 { t.meta[4] = p0; return -1 }
        if anc_len > 0 {
            if yaml_tape_reg_anchor(t, src, anc_off, anc_len, idx) != 0 { t.meta[4] = p0; return -1 }
        }
        return t.tmp[0]
    }

    let q = yaml_scan_dquote_fast(src, p0 + 1, end)
    if q >= 0 {
        let idx = yaml_tape_emit(t, 6, p0 + 1, q - (p0 + 1))
        if idx < 0 { t.meta[4] = p0; return -1 }
        if anc_len > 0 {
            if yaml_tape_reg_anchor(t, src, anc_off, anc_len, idx) != 0 { t.meta[4] = p0; return -1 }
        }
        return q + 1
    }
    let soff = t.meta[2]
    let err = yaml_unescape_dquote(src, p0 + 1, end, t.scratch, soff, t.scratch_cap, t.tmp)
    if err != 0 { t.meta[3] = err; t.meta[4] = t.tmp[0]; return -1 }
    let new_soff = t.tmp[1]
    t.meta[2] = new_soff
    let idx = yaml_tape_emit(t, 7, soff, new_soff - soff)
    if idx < 0 { t.meta[4] = p0; return -1 }
    if anc_len > 0 {
        if yaml_tape_reg_anchor(t, src, anc_off, anc_len, idx) != 0 { t.meta[4] = p0; return -1 }
    }
    return t.tmp[0]
}

fn yaml_tape_emit_plain(
    src: u8_buf,
    start: int,
    end: int,
    mut t: YamlTape,
    anc_off: int,
    anc_len: int
) -> int {
    let kind = yaml_classify_plain(src, start, end, t.tmp, t.f_tmp)
    mut idx = -1
    if kind == 1 || kind == 2 || kind == 3 {
        mut bv = 0
        if kind == 3 { bv = 1 }
        idx = yaml_tape_emit(t, kind, bv, 0)
    } else if kind == 4 {
        idx = yaml_tape_emit(t, 4, t.tmp[1], 0)
    } else if kind == 5 {
        let fi = t.meta[1]
        if fi >= t.float_cap { t.meta[3] = 8; t.meta[4] = start; return -1 }
        t.floats[fi] = t.f_tmp[0]
        t.meta[1] = fi + 1
        idx = yaml_tape_emit(t, 5, fi, 0)
    } else {
        idx = yaml_tape_emit(t, 6, start, end - start)
    }
    if idx < 0 { t.meta[4] = start; return -1 }
    if anc_len > 0 {
        if yaml_tape_reg_anchor(t, src, anc_off, anc_len, idx) != 0 {
            t.meta[4] = start; return -1
        }
    }
    return idx
}

fn yaml_flow_skip_ws(src: u8_buf, p0: int, end: int) -> int {
    mut p = p0
    while p < end {
        let c = src[p]
        if c == 32 || c == 9 || c == 10 || c == 13 {
            p += 1
        } else if c == 35 {
            p = yaml_after_eol(src, p, end)
        } else {
            return p
        }
    }
    return p
}

// Parses a YAML flow value ('{' / '[') completely into `t` starting at `p0`.
// Returns index right after closing '}' / ']', or -1 on error.
fn yaml_tape_parse_flow(
    src: u8_buf,
    p0: int,
    end: int,
    mut t: YamlTape,
    base_depth: int,
    anc_off0: int,
    anc_len0: int
) -> int {
    mut p = p0
    mut depth = base_depth
    mut anc_off = anc_off0
    mut anc_len = anc_len0
    // state: 0=expect value, 1=expect key or '}', 3=expect mandatory key, 2=expect ',' or '}' / ']'
    mut state = 0

    while 1 {
        if state == 1 || state == 3 {
            p = yaml_flow_skip_ws(src, p, end)
            if p >= end { t.meta[3] = 1; t.meta[4] = p; return -1 }
            if state == 1 && src[p] == 125 {
                let top = t.stack[depth - 1]
                let cnt = t.counts[depth - 1]
                let end_idx = yaml_tape_emit(t, 9, top, cnt)
                if end_idx < 0 { t.meta[4] = p; return -1 }
                t.a[top] = end_idx
                t.b[top] = cnt
                p += 1
                depth -= 1
                if depth == base_depth { return p }
                state = 2
            } else {
                // Parse flow map key
                let ck = src[p]
                if ck == 34 || ck == 39 {
                    p = yaml_tape_parse_quoted(src, p, end, t, 0, 0)
                    if p < 0 { return -1 }
                } else {
                    let ke = yaml_scan_plain_end(src, p, end, 1, 1)
                    if ke <= p { t.meta[3] = 2; t.meta[4] = p; return -1 }
                    if yaml_tape_emit(t, 6, p, ke - p) < 0 { t.meta[4] = p; return -1 }
                    p = ke
                }
                p = yaml_flow_skip_ws(src, p, end)
                if p >= end || src[p] != 58 { t.meta[3] = 2; t.meta[4] = p; return -1 }
                p += 1
                t.counts[depth - 1] = t.counts[depth - 1] + 1
                state = 0
            }
        } else if state == 2 {
            p = yaml_flow_skip_ws(src, p, end)
            if p >= end { t.meta[3] = 1; t.meta[4] = p; return -1 }
            let ch = src[p]
            let mode = t.modes[depth - 1]
            if ch == 44 {
                p += 1
                if mode == 3 {
                    p = yaml_flow_skip_ws(src, p, end)
                    if p < end && src[p] == 125 {
                        // Trailing comma allowed in YAML flow collections!
                        let top = t.stack[depth - 1]
                        let cnt = t.counts[depth - 1]
                        let end_idx = yaml_tape_emit(t, 9, top, cnt)
                        if end_idx < 0 { t.meta[4] = p; return -1 }
                        t.a[top] = end_idx
                        t.b[top] = cnt
                        p += 1
                        depth -= 1
                        if depth == base_depth { return p }
                        state = 2
                    } else {
                        state = 3
                    }
                } else {
                    p = yaml_flow_skip_ws(src, p, end)
                    if p < end && src[p] == 93 {
                        let top = t.stack[depth - 1]
                        let cnt = t.counts[depth - 1]
                        let end_idx = yaml_tape_emit(t, 11, top, cnt)
                        if end_idx < 0 { t.meta[4] = p; return -1 }
                        t.a[top] = end_idx
                        t.b[top] = cnt
                        p += 1
                        depth -= 1
                        if depth == base_depth { return p }
                        state = 2
                    } else {
                        state = 0
                    }
                }
            } else if mode == 3 && ch == 125 {
                let top = t.stack[depth - 1]
                let cnt = t.counts[depth - 1]
                let end_idx = yaml_tape_emit(t, 9, top, cnt)
                if end_idx < 0 { t.meta[4] = p; return -1 }
                t.a[top] = end_idx
                t.b[top] = cnt
                p += 1
                depth -= 1
                if depth == base_depth { return p }
                state = 2
            } else if mode == 4 && ch == 93 {
                let top = t.stack[depth - 1]
                let cnt = t.counts[depth - 1]
                let end_idx = yaml_tape_emit(t, 11, top, cnt)
                if end_idx < 0 { t.meta[4] = p; return -1 }
                t.a[top] = end_idx
                t.b[top] = cnt
                p += 1
                depth -= 1
                if depth == base_depth { return p }
                state = 2
            } else {
                t.meta[3] = 2; t.meta[4] = p; return -1
            }
        } else {
            // state == 0: value inside flow collection
            p = yaml_flow_skip_ws(src, p, end)
            if p >= end { t.meta[3] = 1; t.meta[4] = p; return -1 }
            mut ch = src[p]
            if ch == 38 {
                let ae = yaml_scan_name_end(src, p + 1, end)
                if ae <= p + 1 { t.meta[3] = 2; t.meta[4] = p; return -1 }
                anc_off = p + 1
                anc_len = ae - (p + 1)
                p = yaml_flow_skip_ws(src, ae, end)
                if p >= end { t.meta[3] = 1; t.meta[4] = p; return -1 }
                ch = src[p]
            }
            if ch == 123 {
                if depth >= t.max_depth { t.meta[3] = 6; t.meta[4] = p; return -1 }
                if depth > base_depth && t.modes[depth - 1] == 4 {
                    t.counts[depth - 1] = t.counts[depth - 1] + 1
                }
                let open_idx = yaml_tape_emit(t, 8, 0, 0)
                if open_idx < 0 { t.meta[4] = p; return -1 }
                if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, open_idx); anc_len = 0 }
                t.stack[depth] = open_idx
                t.modes[depth] = 3
                t.counts[depth] = 0
                depth += 1
                p += 1
                state = 1
            } else if ch == 91 {
                if depth >= t.max_depth { t.meta[3] = 6; t.meta[4] = p; return -1 }
                if depth > base_depth && t.modes[depth - 1] == 4 {
                    t.counts[depth - 1] = t.counts[depth - 1] + 1
                }
                let open_idx = yaml_tape_emit(t, 10, 0, 0)
                if open_idx < 0 { t.meta[4] = p; return -1 }
                if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, open_idx); anc_len = 0 }
                t.stack[depth] = open_idx
                t.modes[depth] = 4
                t.counts[depth] = 0
                depth += 1
                p = yaml_flow_skip_ws(src, p + 1, end)
                if p < end && src[p] == 93 {
                    let end_idx = yaml_tape_emit(t, 11, open_idx, 0)
                    if end_idx < 0 { t.meta[4] = p; return -1 }
                    t.a[open_idx] = end_idx
                    t.b[open_idx] = 0
                    p += 1
                    depth -= 1
                    if depth == base_depth { return p }
                    state = 2
                } else {
                    state = 0
                }
            } else {
                if depth > base_depth && t.modes[depth - 1] == 4 {
                    t.counts[depth - 1] = t.counts[depth - 1] + 1
                }
                if ch == 42 {
                    let ae = yaml_scan_name_end(src, p + 1, end)
                    let target = yaml_tape_lookup_anchor(t, src, p + 1, ae - (p + 1))
                    if target < 0 { t.meta[3] = 10; t.meta[4] = p; return -1 }
                    let idx = yaml_tape_emit(t, 12, target, 0)
                    if idx < 0 { t.meta[4] = p; return -1 }
                    if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, idx); anc_len = 0 }
                    p = ae
                } else if ch == 34 || ch == 39 {
                    p = yaml_tape_parse_quoted(src, p, end, t, anc_off, anc_len)
                    anc_len = 0
                    if p < 0 { return -1 }
                } else {
                    let pe = yaml_scan_plain_end(src, p, end, 0, 1)
                    if yaml_tape_emit_plain(src, p, pe, t, anc_off, anc_len) < 0 { return -1 }
                    anc_len = 0
                    p = pe
                }
                if depth == base_depth { return p }
                state = 2
            }
        }
    }
    return p
}

fn yaml_pop_containers_down_to(mut t: YamlTape, mut depth: int, target_depth: int) -> int {
    while depth > target_depth {
        depth -= 1
        let top = t.stack[depth]
        let cnt = t.counts[depth]
        let mode = t.modes[depth]
        mut end_kind = 9
        if mode == 2 || mode == 4 { end_kind = 11 }
        let end_idx = yaml_tape_emit(t, end_kind, top, cnt)
        if end_idx < 0 { return -1 }
        t.a[top] = end_idx
        t.b[top] = cnt
    }
    return depth
}

// Iterative YAML 1.2 document parser into pre-allocated YamlTape (zero heap allocations).
// If `stop_at_doc_end != 0`, stops cleanly at `...` or next `---` for multi-doc streams.
fn yaml_parse_doc_internal(
    src: u8_buf,
    start: int,
    end: int,
    mut t: YamlTape,
    stop_at_doc_end: int
) -> int {
    yaml_tape_reset(t)
    mut linfo = t.tmp
    mut depth = 0
    mut ls = start
    mut saw_explicit_start = 0

    // Skip leading blank lines, comments, and optional opening `---`
    mut lead_done = 0
    while lead_done == 0 {
        let lerr = yaml_next_content_line(src, ls, end, linfo)
        if lerr != 0 { t.meta[3] = lerr; t.meta[4] = linfo[1]; return lerr }
        let mk = linfo[3]
        if mk == 1 {
            saw_explicit_start = 1
            // Handle content after `---` on same line (e.g. `--- true` or `--- {}`)
            let after_dashes = yaml_skip_spaces(src, linfo[1] + 3, end)
            if after_dashes < end && yaml_is_eol_byte(src[after_dashes]) == 0 && src[after_dashes] != 35 {
                // Single-line scalar/flow value right after `---`
                let ch0 = src[after_dashes]
                if ch0 == 123 || ch0 == 91 {
                    let fp = yaml_tape_parse_flow(src, after_dashes, end, t, 0, 0, 0)
                    if fp < 0 { return t.meta[3] }
                    let nx = yaml_skip_inline_comment(src, fp, end)
                    if nx < 0 { t.meta[3] = 2; t.meta[4] = fp; return 2 }
                    ls = nx
                } else if ch0 == 34 || ch0 == 39 {
                    let qp = yaml_tape_parse_quoted(src, after_dashes, end, t, 0, 0)
                    if qp < 0 { return t.meta[3] }
                    let nx = yaml_skip_inline_comment(src, qp, end)
                    if nx < 0 { t.meta[3] = 2; t.meta[4] = qp; return 2 }
                    ls = nx
                } else if ch0 == 124 || ch0 == 62 {
                    let berr = yaml_parse_block_scalar(src, after_dashes, end, -1, t.scratch, t.meta[2], t.scratch_cap, t.tmp)
                    if berr != 0 { t.meta[3] = berr; t.meta[4] = t.tmp[0]; return berr }
                    let soff = t.meta[2]
                    t.meta[2] = t.tmp[1]
                    if yaml_tape_emit(t, 7, soff, t.tmp[1] - soff) < 0 { return t.meta[3] }
                    ls = t.tmp[0]
                } else {
                    let pe = yaml_scan_plain_end(src, after_dashes, end, 0, 0)
                    if yaml_tape_emit_plain(src, after_dashes, pe, t, 0, 0) < 0 { return t.meta[3] }
                    ls = yaml_after_eol(src, pe, end)
                }
                let lerr2 = yaml_next_content_line(src, ls, end, linfo)
                if lerr2 != 0 { t.meta[3] = lerr2; t.meta[4] = linfo[1]; return lerr2 }
                if linfo[3] == 2 {
                    t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end)
                } else {
                    t.meta[6] = linfo[0]
                }
                if stop_at_doc_end == 0 && linfo[3] != 3 && linfo[3] != 2 {
                    t.meta[3] = 7; t.meta[4] = linfo[1]; return 7
                }
                return 0
            }
            ls = yaml_after_eol(src, linfo[1] + 3, end)
            lead_done = 1
        } else if mk == 2 {
            // `...` before content: skip if inside multi-doc stream, else empty doc
            ls = yaml_after_eol(src, linfo[1] + 3, end)
            if stop_at_doc_end != 0 {
                // Keep skipping stray `...` lines until real doc or EOF
            } else {
                yaml_tape_emit(t, 1, 0, 0)
                t.meta[6] = ls
                return 0
            }
        } else if mk == 3 {
            // EOF
            t.meta[6] = end
            if stop_at_doc_end != 0 {
                if saw_explicit_start == 0 { return -1 }
                yaml_tape_emit(t, 1, 0, 0)
                return 0
            }
            t.meta[3] = 1; t.meta[4] = end
            return 1
        } else {
            lead_done = 1
        }
    }

    // Check first real content line of document
    let ferr = yaml_next_content_line(src, ls, end, linfo)
    if ferr != 0 { t.meta[3] = ferr; t.meta[4] = linfo[1]; return ferr }
    if linfo[3] != 0 {
        // Explicit `---` followed by `---`, `...`, or EOF -> empty null document
        yaml_tape_emit(t, 1, 0, 0)
        if linfo[3] == 2 { t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end) }
        else { t.meta[6] = linfo[0] }
        return 0
    }

    ls = linfo[0]
    mut p = linfo[1]
    mut ind = linfo[2]
    mut anc_off = 0
    mut anc_len = 0
    // expecting_value = 0 means expecting container item at `(p, ind)` on current line
    // expecting_value = 1 means we are right after `key:` or `- ` on the same line at `p`
    mut expecting_value = 1
    mut parent_col = -1

    while 1 {
        if expecting_value != 0 {
            p = yaml_skip_spaces(src, p, end)
            // Optional `&anchor` before value (can be followed by inline value OR child container on next line)
            if p < end && src[p] == 38 {
                let ae = yaml_scan_name_end(src, p + 1, end)
                if ae <= p + 1 { t.meta[3] = 2; t.meta[4] = p; return 2 }
                anc_off = p + 1
                anc_len = ae - (p + 1)
                p = yaml_skip_spaces(src, ae, end)
            }

            if p >= end || yaml_is_eol_byte(src[p]) != 0 || (src[p] == 35 && p > ls && src[p - 1] == 32) {
                // Value is NOT on this line -> inspect next content line!
                ls = yaml_after_eol(src, p, end)
                let nerr = yaml_next_content_line(src, ls, end, linfo)
                if nerr != 0 { t.meta[3] = nerr; t.meta[4] = linfo[1]; return nerr }
                let mk = linfo[3]
                let nind = linfo[2]
                let np = linfo[1]
                let can_same_seq = depth > 0 && t.modes[depth - 1] == 1 && nind == parent_col && mk == 0 && yaml_is_seq_dash(src, np, end) != 0

                if mk != 0 || nind < parent_col || (nind == parent_col && can_same_seq == 0) {
                    // Empty scalar -> NULL
                    let ni = yaml_tape_emit(t, 1, 0, 0)
                    if ni < 0 { t.meta[4] = p; return t.meta[3] }
                    if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, ni); anc_len = 0 }
                    if depth == 0 {
                        t.meta[6] = linfo[0]
                        return 0
                    }
                    expecting_value = 0
                    ls = linfo[0]
                    p = np
                    ind = nind
                    if mk != 0 || nind < t.indents[depth - 1] {
                        // Dedent / end of doc will be processed at top of loop when expecting_value == 0
                    }
                } else {
                    // Child starts on this next line at (np, nind)!
                    ls = linfo[0]
                    p = np
                    ind = nind
                    parent_col = nind - 1
                    expecting_value = 1
                }
            } else {
                // Value or container starts inline at `p`!
                let ch = src[p]
                let colon_pos = yaml_find_line_colon(src, p, end)
                if yaml_is_seq_dash(src, p, end) != 0 {
                    if depth >= t.max_depth { t.meta[3] = 6; t.meta[4] = p; return 6 }
                    let sidx = yaml_tape_emit(t, 10, 0, 0)
                    if sidx < 0 { t.meta[4] = p; return t.meta[3] }
                    if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, sidx); anc_len = 0 }
                    let col = p - ls
                    t.stack[depth] = sidx
                    t.modes[depth] = 2
                    t.indents[depth] = col
                    t.counts[depth] = 0
                    depth += 1
                    ind = col
                    linfo[3] = 0
                    expecting_value = 0
                } else if colon_pos >= 0 {
                    if depth >= t.max_depth { t.meta[3] = 6; t.meta[4] = p; return 6 }
                    let midx = yaml_tape_emit(t, 8, 0, 0)
                    if midx < 0 { t.meta[4] = p; return t.meta[3] }
                    if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, midx); anc_len = 0 }
                    let col = p - ls
                    t.stack[depth] = midx
                    t.modes[depth] = 1
                    t.indents[depth] = col
                    t.counts[depth] = 0
                    depth += 1
                    ind = col
                    linfo[3] = 0
                    expecting_value = 0
                } else if ch == 123 || ch == 91 {
                    let fp = yaml_tape_parse_flow(src, p, end, t, depth, anc_off, anc_len)
                    anc_len = 0
                    if fp < 0 { return t.meta[3] }
                    let nx = yaml_skip_inline_comment(src, fp, end)
                    if nx < 0 { t.meta[3] = 2; t.meta[4] = fp; return 2 }
                    if depth == 0 {
                        let derr = yaml_next_content_line(src, nx, end, linfo)
                        if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                        if linfo[3] == 2 { t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end) }
                        else { t.meta[6] = linfo[0] }
                        if stop_at_doc_end == 0 && linfo[3] != 3 && linfo[3] != 2 {
                            t.meta[3] = 7; t.meta[4] = linfo[1]; return 7
                        }
                        return 0
                    }
                    let derr = yaml_next_content_line(src, nx, end, linfo)
                    if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                    ls = linfo[0]; p = linfo[1]; ind = linfo[2]
                    expecting_value = 0
                } else if ch == 124 || ch == 62 {
                    mut bpar = parent_col
                    if depth > 0 { bpar = t.indents[depth - 1] }
                    let berr = yaml_parse_block_scalar(src, p, end, bpar, t.scratch, t.meta[2], t.scratch_cap, t.tmp)
                    if berr != 0 { t.meta[3] = berr; t.meta[4] = t.tmp[0]; return berr }
                    let soff = t.meta[2]
                    t.meta[2] = t.tmp[1]
                    let sidx = yaml_tape_emit(t, 7, soff, t.tmp[1] - soff)
                    if sidx < 0 { t.meta[4] = p; return t.meta[3] }
                    if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, sidx); anc_len = 0 }
                    if depth == 0 {
                        let derr = yaml_next_content_line(src, t.tmp[0], end, linfo)
                        if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                        if linfo[3] == 2 { t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end) }
                        else { t.meta[6] = linfo[0] }
                        return 0
                    }
                    let derr = yaml_next_content_line(src, t.tmp[0], end, linfo)
                    if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                    ls = linfo[0]; p = linfo[1]; ind = linfo[2]
                    expecting_value = 0
                } else if ch == 42 {
                    let ae = yaml_scan_name_end(src, p + 1, end)
                    let target = yaml_tape_lookup_anchor(t, src, p + 1, ae - (p + 1))
                    if target < 0 { t.meta[3] = 10; t.meta[4] = p; return 10 }
                    let aidx = yaml_tape_emit(t, 12, target, 0)
                    if aidx < 0 { t.meta[4] = p; return t.meta[3] }
                    if anc_len > 0 { yaml_tape_reg_anchor(t, src, anc_off, anc_len, aidx); anc_len = 0 }
                    let nx = yaml_skip_inline_comment(src, ae, end)
                    if nx < 0 { t.meta[3] = 2; t.meta[4] = ae; return 2 }
                    if depth == 0 {
                        let derr = yaml_next_content_line(src, nx, end, linfo)
                        if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                        if linfo[3] == 2 { t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end) }
                        else { t.meta[6] = linfo[0] }
                        return 0
                    }
                    let derr = yaml_next_content_line(src, nx, end, linfo)
                    if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                    ls = linfo[0]; p = linfo[1]; ind = linfo[2]
                    expecting_value = 0
                } else if ch == 34 || ch == 39 {
                    let qp = yaml_tape_parse_quoted(src, p, end, t, anc_off, anc_len)
                    anc_len = 0
                    if qp < 0 { return t.meta[3] }
                    let nx = yaml_skip_inline_comment(src, qp, end)
                    if nx < 0 { t.meta[3] = 2; t.meta[4] = qp; return 2 }
                    if depth == 0 {
                        let derr = yaml_next_content_line(src, nx, end, linfo)
                        if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                        if linfo[3] == 2 { t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end) }
                        else { t.meta[6] = linfo[0] }
                        if stop_at_doc_end == 0 && linfo[3] != 3 && linfo[3] != 2 {
                            t.meta[3] = 7; t.meta[4] = linfo[1]; return 7
                        }
                        return 0
                    }
                    let derr = yaml_next_content_line(src, nx, end, linfo)
                    if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                    ls = linfo[0]; p = linfo[1]; ind = linfo[2]
                    expecting_value = 0
                } else {
                    // Plain inline scalar
                    let pe = yaml_scan_plain_end(src, p, end, 0, 0)
                    if yaml_tape_emit_plain(src, p, pe, t, anc_off, anc_len) < 0 { return t.meta[3] }
                    anc_len = 0
                    let nx = yaml_after_eol(src, pe, end)
                    if depth == 0 {
                        let derr = yaml_next_content_line(src, nx, end, linfo)
                        if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                        if linfo[3] == 2 { t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end) }
                        else { t.meta[6] = linfo[0] }
                        if stop_at_doc_end == 0 && linfo[3] != 3 && linfo[3] != 2 {
                            t.meta[3] = 7; t.meta[4] = linfo[1]; return 7
                        }
                        return 0
                    }
                    let derr = yaml_next_content_line(src, nx, end, linfo)
                    if derr != 0 { t.meta[3] = derr; t.meta[4] = linfo[1]; return derr }
                    ls = linfo[0]; p = linfo[1]; ind = linfo[2]
                    expecting_value = 0
                }
            }
        } else {
            // expecting_value == 0: close containers above `ind`, or stop on document boundary `---`/`...`/EOF.
            let mk = linfo[3]
            if mk != 0 {
                depth = yaml_pop_containers_down_to(t, depth, 0)
                if depth < 0 { t.meta[4] = p; return t.meta[3] }
                if mk == 2 {
                    t.meta[6] = yaml_after_eol(src, linfo[1] + 3, end)
                } else {
                    t.meta[6] = linfo[0]
                }
                return 0
            }

            while depth > 0 && ind < t.indents[depth - 1] {
                depth -= 1
                let top = t.stack[depth]
                let cnt = t.counts[depth]
                let mode = t.modes[depth]
                mut ek = 9
                if mode == 2 { ek = 11 }
                let eidx = yaml_tape_emit(t, ek, top, cnt)
                if eidx < 0 { t.meta[4] = p; return t.meta[3] }
                t.a[top] = eidx
                t.b[top] = cnt
            }

            if depth == 0 {
                if stop_at_doc_end != 0 {
                    t.meta[6] = ls
                    return 0
                }
                t.meta[3] = 7
                t.meta[4] = p
                return 7
            }

            if depth >= 2 && ind == t.indents[depth - 1] && t.modes[depth - 1] == 2 && t.modes[depth - 2] == 1 && t.indents[depth - 2] == ind && yaml_is_seq_dash(src, p, end) == 0 {
                depth = yaml_pop_containers_down_to(t, depth, depth - 1)
                if depth < 0 { t.meta[4] = p; return t.meta[3] }
            }

            let cur_ind = t.indents[depth - 1]
            let cur_mode = t.modes[depth - 1]
            if ind != cur_ind {
                t.meta[3] = 3
                t.meta[4] = p
                return 3
            }

            if cur_mode == 1 {
                // Block mapping entry at `cur_ind`
                if yaml_is_seq_dash(src, p, end) != 0 {
                    // Misaligned '-' inside map at same indent
                    t.meta[3] = 3; t.meta[4] = p; return 3
                }
                let colon = yaml_find_line_colon(src, p, end)
                if colon < 0 {
                    t.meta[3] = 2; t.meta[4] = p; return 2
                }
                let ck = src[p]
                if ck == 34 || ck == 39 {
                    let kp = yaml_tape_parse_quoted(src, p, colon, t, 0, 0)
                    if kp < 0 { return t.meta[3] }
                } else {
                    mut ke = colon
                    while ke > p && (src[ke - 1] == 32 || src[ke - 1] == 9) { ke -= 1 }
                    if yaml_tape_emit(t, 6, p, ke - p) < 0 { t.meta[4] = p; return t.meta[3] }
                }
                t.counts[depth - 1] = t.counts[depth - 1] + 1
                parent_col = cur_ind
                p = colon + 1
                expecting_value = 1
            } else {
                // Block sequence entry at `cur_ind`
                if yaml_is_seq_dash(src, p, end) == 0 {
                    t.meta[3] = 2; t.meta[4] = p; return 2
                }
                t.counts[depth - 1] = t.counts[depth - 1] + 1
                parent_col = cur_ind
                p += 1
                expecting_value = 1
            }
        }
    }
    return 0
}

pub fn yaml_parse_tape(src: u8_buf, start: int, end: int, mut t: YamlTape) -> int {
    return yaml_parse_doc_internal(src, start, end, t, 0)
}

// Multi-document YAML iterator using the same YamlTape (zero allocs across documents).
// Returns 0 on parsed document (next pos saved in yaml_tape_next_pos(t)),
//         -1 on clean EOF (no more documents),
//         or positive error code on syntax/indent error.
pub fn yaml_parse_next_doc(src: u8_buf, start: int, end: int, mut t: YamlTape) -> int {
    return yaml_parse_doc_internal(src, start, end, t, 1)
}

