// Zero-alloc @@AIRBUG|* wire protocol parser & batch ingester.
// Wire format matches `std/airbug.r` records separated by `|` (ASCII 124).

pub fn hub_parse_i64(buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    mut i = off
    let end = off + n
    mut neg = 0
    if buf[i] == 45 {
        neg = 1
        i += 1
    } else if buf[i] == 43 {
        i += 1
    }
    mut acc = 0
    while i < end {
        let ch = buf[i]
        if ch >= 48 && ch <= 57 {
            acc = acc * 10 + (ch - 48)
        } else {
            break
        }
        i += 1
    }
    if neg != 0 { return -acc }
    return acc
}

pub fn hub_parse_f64(buf: u8_buf, off: int, n: int) -> float {
    if n <= 0 { return 0.0 }
    mut i = off
    let end = off + n
    mut neg = 0
    if buf[i] == 45 {
        neg = 1
        i += 1
    } else if buf[i] == 43 {
        i += 1
    }
    mut whole = 0.0
    while i < end {
        let ch = buf[i]
        if ch >= 48 && ch <= 57 {
            whole = whole * 10.0 + float(ch - 48)
            i += 1
        } else {
            break
        }
    }
    mut frac = 0.0
    mut div = 1.0
    if i < end && buf[i] == 46 {
        i += 1
        while i < end {
            let ch = buf[i]
            if ch >= 48 && ch <= 57 {
                frac = frac * 10.0 + float(ch - 48)
                div = div * 10.0
                i += 1
            } else {
                break
            }
        }
    }
    let val = whole + (frac / div)
    if neg != 0 { return -val }
    return val
}

fn hub_slice_eq(buf: u8_buf, off: int, n: int, lit: str) -> int {
    let ll = len(lit)
    if n != ll { return 0 }
    if ll == 0 { return 1 }
    return u8_eq(buf, off, n, lit)
}

// Splits `buf[start..end]` by `|` (124) into `offs[i], lens[i]`, up to `max_fields`.
fn hub_split_pipes(buf: u8_buf, start: int, end: int, mut offs: i64_buf, mut lens: i64_buf, max_fields: int) -> int {
    mut count = 0
    mut p = start
    while count < max_fields {
        let pipe = u8_find_byte(buf, p, end, 124)
        offs[count] = p
        if pipe < 0 || pipe >= end {
            lens[count] = end - p
            count += 1
            break
        }
        lens[count] = pipe - p
        count += 1
        p = pipe + 1
        if p == end && count < max_fields {
            offs[count] = end
            lens[count] = 0
            count += 1
            break
        }
    }
    return count
}

pub fn hub_ingest_line(mut st: HubStore, buf: u8_buf, start: int, end: int) -> int {
    mut s = start
    mut e = end
    while s < e && (buf[s] == 32 || buf[s] == 9) { s += 1 }
    while e > s && (buf[e - 1] == 13 || buf[e - 1] == 10) { e -= 1 }
    if e - s < 10 { return 0 }
    if u8_eq(buf, s, 9, "@@AIRBUG|") == 0 { return 0 }

    mut ingested = 0
    region {
        mut offs = i64_buf(24)
        mut lens = i64_buf(24)
        let nf = hub_split_pipes(buf, s, e, offs, lens, 22)
        if nf >= 3 {
            let k_off = offs[1]
            let k_len = lens[1]

            if hub_slice_eq(buf, k_off, k_len, "SPAN") != 0 && nf >= 11 {
                mut args = i64_buf(16)
                mut k = 0
                while k < 6 {
                    args[k * 2] = offs[2 + k]
                    args[k * 2 + 1] = lens[2 + k]
                    k += 1
                }
                args[12] = hub_parse_i64(buf, offs[8], lens[8])
                args[13] = hub_parse_i64(buf, offs[9], lens[9])
                args[14] = hub_parse_i64(buf, offs[10], lens[10])
                hub_store_add_span(st, buf, args)
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "LOG") != 0 && nf >= 7 {
                mut args = i64_buf(10)
                args[0] = offs[2]; args[1] = lens[2]
                args[2] = offs[3]; args[3] = lens[3]
                args[4] = offs[4]; args[5] = lens[4]
                args[6] = offs[6]; args[7] = lens[6]
                args[8] = hub_parse_i64(buf, offs[5], lens[5])
                hub_store_add_log(st, buf, args)
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "METRIC") != 0 && nf >= 8 {
                mut args = i64_buf(8)
                args[0] = offs[2]; args[1] = lens[2]
                args[2] = offs[4]; args[3] = lens[4]
                args[4] = offs[6]; args[5] = lens[6]
                args[6] = hub_parse_i64(buf, offs[7], lens[7])
                let val = hub_parse_f64(buf, offs[5], lens[5])
                hub_store_add_metric(st, buf, args, val)
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "TEST_START") != 0 && nf >= 4 {
                mut args = i64_buf(16)
                args[0] = offs[2]; args[1] = lens[2]
                args[2] = offs[3]; args[3] = lens[3]
                if nf >= 5 { args[4] = offs[4]; args[5] = lens[4] }
                if nf >= 6 { args[6] = offs[5]; args[7] = lens[5] }
                if nf >= 7 { args[8] = offs[6]; args[9] = lens[6] }
                if nf >= 8 { args[10] = offs[7]; args[11] = lens[7] }
                if nf >= 9 { args[12] = offs[8]; args[13] = lens[8] }
                args[14] = hub_store_current_run_id(st)
                args[15] = 0
                hub_store_begin_test(st, buf, args)
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "STEP") != 0 && nf >= 5 {
                mut tseq = hub_store_find_test_rev(st, buf, offs[2], lens[2], offs[3], lens[3], 1)
                if tseq < 0 { tseq = hub_store_find_test_rev(st, buf, offs[2], lens[2], offs[3], lens[3], 0) }
                if tseq < 0 {
                    mut bargs = i64_buf(16)
                    bargs[0] = offs[2]; bargs[1] = lens[2]
                    bargs[2] = offs[3]; bargs[3] = lens[3]
                    bargs[14] = hub_store_current_run_id(st)
                    tseq = hub_store_begin_test(st, buf, bargs)
                }
                hub_store_add_test_detail(st, tseq, 0, buf, offs[4], lens[4], 0, 0)
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "ATTACH") != 0 && nf >= 6 {
                mut tseq = hub_store_find_test_rev(st, buf, offs[2], lens[2], offs[3], lens[3], 1)
                if tseq < 0 { tseq = hub_store_find_test_rev(st, buf, offs[2], lens[2], offs[3], lens[3], 0) }
                if tseq < 0 {
                    mut bargs = i64_buf(16)
                    bargs[0] = offs[2]; bargs[1] = lens[2]
                    bargs[2] = offs[3]; bargs[3] = lens[3]
                    bargs[14] = hub_store_current_run_id(st)
                    tseq = hub_store_begin_test(st, buf, bargs)
                }
                hub_store_add_test_detail(st, tseq, 1, buf, offs[4], lens[4], offs[5], lens[5])
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "TESTOPS") != 0 && nf >= 6 {
                mut tseq = hub_store_find_test_rev(st, buf, offs[2], lens[2], offs[3], lens[3], 1)
                if tseq < 0 { tseq = hub_store_find_test_rev(st, buf, offs[2], lens[2], offs[3], lens[3], 0) }
                if tseq < 0 {
                    mut bargs = i64_buf(16)
                    bargs[0] = offs[2]; bargs[1] = lens[2]
                    bargs[2] = offs[3]; bargs[3] = lens[3]
                    bargs[14] = hub_store_current_run_id(st)
                    tseq = hub_store_begin_test(st, buf, bargs)
                }
                let sub_o = offs[4]; let sub_l = lens[4]
                let val_o = offs[5]; let val_l = lens[5]
                if hub_slice_eq(buf, sub_o, sub_l, "owner") != 0 {
                    hub_store_set_test_field(st, tseq, 18, buf, val_o, val_l)
                } else if hub_slice_eq(buf, sub_o, sub_l, "layer") != 0 {
                    hub_store_set_test_field(st, tseq, 20, buf, val_o, val_l)
                } else if hub_slice_eq(buf, sub_o, sub_l, "description") != 0 {
                    hub_store_add_test_detail(st, tseq, 4, buf, val_o, val_l, 0, 0)
                } else if hub_slice_eq(buf, sub_o, sub_l, "param") != 0 {
                    let eq = u8_find_byte(buf, val_o, val_o + val_l, 61)
                    if eq > val_o {
                        hub_store_add_test_detail(st, tseq, 2, buf, val_o, eq - val_o, eq + 1, (val_o + val_l) - (eq + 1))
                    } else {
                        hub_store_add_test_detail(st, tseq, 2, buf, val_o, val_l, 0, 0)
                    }
                } else if hub_slice_eq(buf, sub_o, sub_l, "link") != 0 {
                    let col = u8_find_byte(buf, val_o, val_o + val_l, 58)
                    if col > val_o {
                        hub_store_add_test_detail(st, tseq, 3, buf, val_o, col - val_o, col + 1, (val_o + val_l) - (col + 1))
                    } else {
                        hub_store_add_test_detail(st, tseq, 3, buf, val_o, val_l, 0, 0)
                    }
                }
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "SUITE_END") != 0 && nf >= 6 {
                let rid = hub_store_next_run_id(st)
                mut largs = i64_buf(12)
                largs[0] = offs[2]; largs[1] = lens[2]
                largs[2] = rid
                largs[3] = hub_parse_i64(buf, offs[3], lens[3])
                largs[4] = hub_parse_i64(buf, offs[4], lens[4])
                largs[5] = hub_parse_i64(buf, offs[5], lens[5])
                largs[8] = io_now_ms()
                largs[9] = 0
                hub_store_add_launch(st, buf, largs)
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "TEST_END") != 0 && nf >= 6 {
                mut tst = 2
                if hub_slice_eq(buf, offs[4], lens[4], "pass") != 0 {
                    tst = 0
                } else if hub_slice_eq(buf, offs[4], lens[4], "fail") != 0 {
                    tst = 1
                }
                mut args = i64_buf(8)
                args[0] = offs[2]; args[1] = lens[2]
                args[2] = offs[3]; args[3] = lens[3]
                args[4] = tst
                args[5] = hub_parse_i64(buf, offs[5], lens[5])
                if nf >= 7 {
                    args[6] = offs[6]
                    args[7] = lens[6]
                }
                hub_store_finish_test(st, buf, args)
                ingested = 1
            } else if hub_slice_eq(buf, k_off, k_len, "BENCH") != 0 && nf >= 16 {
                mut args = i64_buf(6)
                args[0] = offs[2]; args[1] = lens[2]
                args[2] = offs[3]; args[3] = lens[3]
                args[4] = hub_parse_i64(buf, offs[15], lens[15])
                if nf >= 19 {
                    args[5] = hub_parse_i64(buf, offs[18], lens[18])
                }
                mut vals = f64_buf(4)
                vals[0] = hub_parse_f64(buf, offs[4], lens[4])
                vals[1] = hub_parse_f64(buf, offs[5], lens[5])
                vals[2] = hub_parse_f64(buf, offs[6], lens[6])
                vals[3] = hub_parse_f64(buf, offs[9], lens[9])
                hub_store_add_bench(st, buf, args, vals)
                ingested = 1
            }
        }
    }
    return ingested
}

pub fn hub_ingest_bytes(mut st: HubStore, buf: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return 0 }
    mut count = 0
    mut p = off
    let end = off + n
    while p < end {
        let nl = u8_find_byte(buf, p, end, 10)
        mut line_end = nl
        if nl < 0 || nl >= end {
            line_end = end
        }
        if hub_ingest_line(st, buf, p, line_end) != 0 {
            count += 1
        }
        p = line_end + 1
    }
    return count
}
