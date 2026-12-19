// OTLP/HTTP JSON ingestion adapters feeding decoded spans/logs/metrics into HubStore.

pub fn hub_ingest_otlp_traces(mut st: HubStore, src: u8_buf, off: int, n: int) -> int {
    mut count = 0
    region {
        mut dec = otlp_decoded_spans_new(256)
        let rc = otlp_decode_traces(src, off, n, dec)
        if rc < 0 {
            count = -1
        } else {
            mut args = i64_buf(16)
            mut ext = i64_buf(4)
            mut bargs = i64_buf(16)
            mut i = 0
            while i < rc {
                let b = i * 16
                let eb = i * 4
                // HubStore span: [0..1]=suite(service), [2..3]=test(scope), [4..5]=trace,
                // [6..7]=span, [8..9]=parent, [10..11]=name, [12]=t0_ns, [13]=t1_ns, [14]=status
                args[0] = dec.items[b + 0];  args[1] = dec.items[b + 1]
                args[2] = dec.items[b + 2];  args[3] = dec.items[b + 3]
                args[4] = dec.items[b + 4];  args[5] = dec.items[b + 5]
                args[6] = dec.items[b + 6];  args[7] = dec.items[b + 7]
                args[8] = dec.items[b + 8];  args[9] = dec.items[b + 9]
                args[10] = dec.items[b + 10]; args[11] = dec.items[b + 11]
                args[12] = dec.items[b + 12]
                args[13] = dec.items[b + 13]
                args[14] = dec.items[b + 14]
                ext[0] = dec.extras[eb + 0]; ext[1] = dec.extras[eb + 1]
                ext[2] = dec.extras[eb + 2]; ext[3] = dec.extras[eb + 3]
                hub_store_add_span_ext(st, dec.text, args, ext)
                if args[14] == 2 && (ext[1] > 0 || ext[3] > 0) {
                    bargs[0] = args[0]; bargs[1] = args[1]
                    bargs[2] = 0; bargs[3] = 0
                    bargs[4] = ext[0]; bargs[5] = ext[1]
                    bargs[6] = args[10]; bargs[7] = args[11]
                    bargs[8] = 0; bargs[9] = 0
                    bargs[10] = args[4]; bargs[11] = args[5]
                    bargs[12] = args[6]; bargs[13] = args[7]
                    bargs[14] = ext[2]; bargs[15] = ext[3]
                    mut ts_ms = args[13] / 1000000
                    if ts_ms <= 0 { ts_ms = io_now_ms() }
                    hub_bridge_otlp_error_to_sentry(st, dec.text, bargs, ts_ms)
                }
                i += 1
            }
            count = rc
        }
    }
    return count
}

pub fn hub_ingest_otlp_logs(mut st: HubStore, src: u8_buf, off: int, n: int) -> int {
    mut count = 0
    region {
        mut dec = otlp_decoded_logs_new(512)
        let rc = otlp_decode_logs(src, off, n, dec)
        if rc < 0 {
            count = -1
        } else {
            mut args = i64_buf(10)
            mut ext = i64_buf(8)
            mut bargs = i64_buf(16)
            mut i = 0
            while i < rc {
                let b = i * 12
                let eb = i * 8
                // HubStore log: [0..1]=suite(service), [2..3]=test(scope),
                // [4..5]=level, [6..7]=msg(body), [8]=time_ms
                args[0] = dec.items[b + 0]; args[1] = dec.items[b + 1]
                args[2] = dec.items[b + 2]; args[3] = dec.items[b + 3]
                args[4] = dec.items[b + 4]; args[5] = dec.items[b + 5]
                args[6] = dec.items[b + 6]; args[7] = dec.items[b + 7]
                args[8] = dec.items[b + 8]
                ext[0] = dec.items[b + 10]; ext[1] = dec.items[b + 11]
                ext[2] = dec.extras[eb + 2]; ext[3] = dec.extras[eb + 3]
                ext[4] = dec.extras[eb + 4]; ext[5] = dec.extras[eb + 5]
                ext[6] = dec.extras[eb + 6]; ext[7] = dec.extras[eb + 7]
                hub_store_add_log_ext(st, dec.text, args, ext)
                if dec.items[b + 9] >= 17 && ext[3] > 0 {
                    bargs[0] = args[0]; bargs[1] = args[1]
                    bargs[2] = 0; bargs[3] = 0
                    bargs[4] = args[6]; bargs[5] = args[7]
                    bargs[6] = args[2]; bargs[7] = args[3]
                    bargs[8] = 0; bargs[9] = 0
                    bargs[10] = ext[0]; bargs[11] = ext[1]
                    bargs[12] = dec.extras[eb + 0]; bargs[13] = dec.extras[eb + 1]
                    bargs[14] = ext[2]; bargs[15] = ext[3]
                    mut ts_ms = args[8]
                    if ts_ms <= 0 { ts_ms = io_now_ms() }
                    hub_bridge_otlp_error_to_sentry(st, dec.text, bargs, ts_ms)
                }
                i += 1
            }
            count = rc
        }
    }
    return count
}

pub fn hub_ingest_otlp_metrics(mut st: HubStore, src: u8_buf, off: int, n: int) -> int {
    mut count = 0
    region {
        mut dec = otlp_decoded_metrics_new(256)
        let rc = otlp_decode_metrics(src, off, n, dec)
        if rc < 0 {
            count = -1
        } else {
            mut args = i64_buf(8)
            mut i = 0
            while i < rc {
                let b = i * 8
                // HubStore metric: [0..1]=suite(service), [2..3]=name, [4..5]=unit, [6]=time_ms
                args[0] = dec.items[b + 0]; args[1] = dec.items[b + 1]
                args[2] = dec.items[b + 2]; args[3] = dec.items[b + 3]
                args[4] = dec.items[b + 4]; args[5] = dec.items[b + 5]
                args[6] = dec.items[b + 6]
                hub_store_add_metric(st, dec.text, args, dec.vals[i])
                i += 1
            }
            count = rc
        }
    }
    return count
}
