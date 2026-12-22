// Test suite for `log` package. Returns 0 on success.

fn t_has(hay: u8_buf, n: int, needle: str) -> int {
    if n < len(needle) { return 0 }
    if u8_find(hay, 0, n, needle) >= 0 { return 1 }
    return 0
}

fn test_levels() -> int {
    if log_level_trace() != 1 { return 101 }
    if log_level_debug() != 5 { return 102 }
    if log_level_info() != 9 { return 103 }
    if log_level_warn() != 13 { return 104 }
    if log_level_error() != 17 { return 105 }
    if log_level_fatal() != 21 { return 106 }

    if log_level_parse("trace") != 1 { return 107 }
    if log_level_parse("DEBUG") != 5 { return 108 }
    if log_level_parse("Info") != 9 { return 109 }
    if log_level_parse("WARN") != 13 { return 110 }
    if log_level_parse("warning") != 13 { return 111 }
    if log_level_parse("Error") != 17 { return 112 }
    if log_level_parse("FATAL") != 21 { return 113 }
    if log_level_parse("unknown") != 9 { return 114 }
    return 0
}

fn test_text_logger() -> int {
    mut l = logger_new_fd("api", log_level_info(), log_fmt_text(), -1)
    if log_debug(l, "skip me") != 0 { return 201 }
    if log_trace(l, "skip me too") != 0 { return 202 }
    if logger_emitted_count(l) != 0 { return 203 }

    logger_set_trace(l, "0123456789abcdef0123456789abcdef", "0123456789abcdef")
    mut e = log_entry_new(log_level_warn(), "slow query")
    log_field_str(e, "table", "orders")
    log_field_int(e, "rows", 42)
    log_field_f64(e, "ms", 12.5)
    log_field_bool(e, "cached", 0)
    if log_write_entry(l, e) != 1 { return 204 }
    if logger_emitted_count(l) != 1 { return 205 }

    let n = logger_buf_len(l)
    if t_has(l.out, n, "WARN api [trace=0123456789abcdef0123456789abcdef span=0123456789abcdef] slow query") == 0 { return 206 }
    if t_has(l.out, n, "table=orders rows=42 ms=12.500 cached=false") == 0 { return 207 }

    logger_clear_trace(l)
    logger_buf_reset(l)
    if logger_buf_len(l) != 0 { return 208 }
    if log_error(l, "boom") != 1 { return 209 }
    let n2 = logger_buf_len(l)
    if t_has(l.out, n2, "trace=") != 0 { return 210 }
    if t_has(l.out, n2, "ERROR api boom") == 0 { return 211 }
    return 0
}

fn test_json_logger() -> int {
    mut l = logger_new_fd("worker", log_level_debug(), log_fmt_json(), -1)
    logger_set_trace(l, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbb")
    mut e = log_entry_new(log_level_info(), "job finished")
    log_field_str(e, "queue", "emails")
    log_field_int(e, "attempt", 2)
    log_field_f64(e, "secs", 1.25)
    log_field_bool(e, "ok", 1)
    if log_write_entry(l, e) != 1 { return 301 }

    let n = logger_buf_len(l)
    if n <= 0 { return 302 }
    mut tape = json_tape_new(128, 16, 1024, 16)
    let rc = json_parse_tape(l.out, 0, n, tape)
    if rc != 0 || json_tape_err(tape) != 0 { return 303 }

    let svc = json_tape_obj_get(l.out, tape, 0, "service")
    if svc < 0 || json_tape_str_eq(l.out, tape, svc, "worker") == 0 { return 304 }
    let lv = json_tape_obj_get(l.out, tape, 0, "level")
    if lv < 0 || json_tape_str_eq(l.out, tape, lv, "INFO") == 0 { return 305 }
    let sev = json_tape_obj_get(l.out, tape, 0, "severity")
    if sev < 0 || json_tape_i64(tape, sev) != 9 { return 306 }
    let tr = json_tape_obj_get(l.out, tape, 0, "trace_id")
    if tr < 0 || json_tape_str_eq(l.out, tape, tr, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") == 0 { return 307 }
    let fields = json_tape_obj_get(l.out, tape, 0, "fields")
    if fields < 0 { return 308 }
    let q = json_tape_obj_get(l.out, tape, fields, "queue")
    if q < 0 || json_tape_str_eq(l.out, tape, q, "emails") == 0 { return 309 }
    let att = json_tape_obj_get(l.out, tape, fields, "attempt")
    if att < 0 || json_tape_i64(tape, att) != 2 { return 310 }
    let ok = json_tape_obj_get(l.out, tape, fields, "ok")
    if ok < 0 || json_tape_bool(tape, ok) != 1 { return 311 }
    return 0
}

fn test_from_env() -> int {
    mut l = logger_from_env("default_svc")
    logger_set_fd(l, -1)
    if log_fatal(l, "check") != 1 { return 401 }
    if logger_buf_len(l) <= 0 { return 402 }
    return 0
}

fn t_emit_stack_inner(mut e: LogEntry) -> int {
    return log_field_stack(e, 16)
}

fn test_sync_stack_field() -> int {
    mut l = logger_new_fd("svc", log_level_info(), log_fmt_json(), -1)
    mut e = log_entry_new(log_level_error(), "db fail")
    if t_emit_stack_inner(e) != 1 { return 501 }
    if log_write_entry(l, e) != 1 { return 502 }
    let n = logger_buf_len(l)
    if t_has(l.out, n, "exception.stacktrace") == 0 { return 503 }
    if t_has(l.out, n, "t_emit_stack_inner") == 0 && t_has(l.out, n, "0x") == 0 { return 504 }
    return 0
}

fn t_async_err_inner(al: AsyncLogger) -> int {
    return async_log_error_traced(al, "async boom", "11112222333344445555666677778888", "aaaabbbbccccdddd")
}

// The first queued record owns only bytes 0..639 of its 1024-byte slot.
fn test_async_slot_bounds() -> int {
    let al = async_logger_start("bounds", log_level_info(), log_fmt_text(), -1, 8, 5)
    mut text = u8_buf(1025)
    mut i = 0
    while i < len(text) {
        text[i] = 65
        i += 1
    }
    let s = io_string(text, 0, len(text))
    let sent = async_log_emit(al, log_level_info(), s, s, s, 0)
    let flushed = async_logger_flush(al, 2000)
    let closed = async_logger_close(al)
    if sent != 1 || flushed != 1 || closed != 1 { return 617 }
    return al.arena.lock(a => {
        mut rc = 0
        if a.slot_meta[2] != 512 || a.slot_meta[3] != 64 || a.slot_meta[4] != 64 { rc = 618 }
        if a.slot_text[511] != 65 || a.slot_text[575] != 65 || a.slot_text[639] != 65 { rc = 619 }
        if a.slot_text[640] != 0 || a.slot_text[1024] != 0 { rc = 620 }
        rc
    })
}

fn test_async_logger() -> int {
    let al = async_logger_start("async_svc", log_level_info(), log_fmt_json(), -1, 16, 20)
    if async_log_info(al, "started ok") != 1 { return 601 }
    // Repeated error from the same call site exercises the PC-hash symbolication cache
    mut i = 0
    while i < 3 {
        if t_async_err_inner(al) != 1 { return 602 }
        i += 1
    }
    if async_logger_flush(al, 2000) != 1 { return 603 }
    let n = async_logger_out_len(al)
    if n <= 0 { return 604 }
    if async_logger_emitted(al) != 4 { return 605 }
    if async_logger_dropped(al) != 0 { return 606 }
    if async_logger_cache_hits(al) < 1 { return 607 }
    mut snap = u8_buf(n + 8)
    let sn = async_logger_copy_out(al, snap, 0, n)
    if t_has(snap, sn, "started ok") == 0 { return 608 }
    if t_has(snap, sn, "async boom") == 0 { return 609 }
    if t_has(snap, sn, "exception.stacktrace") == 0 { return 610 }
    if t_has(snap, sn, "11112222333344445555666677778888") == 0 { return 611 }
    if t_has(snap, sn, "t_async_err_inner") == 0 && t_has(snap, sn, "0x") == 0 { return 612 }
    if async_logger_close(al) != 1 { return 613 }

    // Non-blocking drop check when flooding a tiny queue
    let al2 = async_logger_start("drop_svc", log_level_info(), log_fmt_text(), -1, 8, 50)
    mut j = 0
    while j < 200 {
        async_log_error(al2, "flood")
        j += 1
    }
    let _f = async_logger_flush(al2, 2000)
    let _c = async_logger_close(al2)
    if async_logger_emitted(al2) + async_logger_dropped(al2) != 200 { return 614 }

    // A warning passes the level of a warning and not that of an error
    let al3 = async_logger_start("level_svc", log_level_warn(), log_fmt_text(), -1, 8, 50)
    if async_log_info(al3, "quiet") != 0 || async_log_warn(al3, "careful") != 1 { return 615 }
    let _f3 = async_logger_flush(al3, 2000)
    let _c3 = async_logger_close(al3)
    if async_logger_emitted(al3) != 1 { return 616 }

    mut l = logger_new_fd("lv", log_level_error(), log_fmt_text(), -1)
    if log_warn(l, "one") != 0 || logger_emitted_count(l) != 0 { return 617 }
    logger_set_level(l, log_level_warn())
    if log_warn(l, "two") != 1 || log_info(l, "three") != 0 || logger_emitted_count(l) != 1 { return 618 }
    return 0
}

fn test_template_logger() -> int {
    let tpl = "Order {order_id} for {item} x{qty} ({{total}}={total_cents}) {missing}"
    mut lt = logger_new_fd("orders", log_level_info(), log_fmt_text(), -1)
    mut e = log_tpl(log_level_info(), tpl)
    log_field_int(e, "order_id", 1001)
    log_field_str(e, "item", "pizza")
    log_field_int(e, "qty", 2)
    log_field_int(e, "total_cents", 2580)
    log_field_str(e, "region", "eu")
    if log_write_entry(lt, e) != 1 { return 701 }
    let tn = logger_buf_len(lt)
    if t_has(lt.out, tn, "Order 1001 for pizza x2 ({total}=2580) {missing}") == 0 { return 702 }
    if t_has(lt.out, tn, "order_id=1001 item=pizza qty=2 total_cents=2580 region=eu") == 0 { return 703 }

    mut lj = logger_new_fd("orders", log_level_info(), log_fmt_json(), -1)
    if log_write_entry(lj, e) != 1 { return 704 }
    let jn = logger_buf_len(lj)
    mut tape = json_tape_new(128, 16, 2048, 16)
    if json_parse_tape(lj.out, 0, jn, tape) != 0 || json_tape_err(tape) != 0 { return 705 }
    let msg_i = json_tape_obj_get(lj.out, tape, 0, "message")
    if msg_i < 0 || json_tape_str_eq(lj.out, tape, msg_i, "Order 1001 for pizza x2 ({total}=2580) {missing}") == 0 { return 706 }
    let tpl_i = json_tape_obj_get(lj.out, tape, 0, "template")
    if tpl_i < 0 || json_tape_str_eq(lj.out, tape, tpl_i, tpl) == 0 { return 707 }
    let th_i = json_tape_obj_get(lj.out, tape, 0, "template_hash")
    if th_i < 0 || json_tape_i64(tape, th_i) == 0 { return 708 }
    if json_tape_i64(tape, th_i) != log_template_hash(tpl) { return 709 }
    let fields = json_tape_obj_get(lj.out, tape, 0, "fields")
    if fields < 0 { return 710 }
    if json_tape_i64(tape, json_tape_obj_get(lj.out, tape, fields, "order_id")) != 1001 { return 711 }
    if json_tape_str_eq(lj.out, tape, json_tape_obj_get(lj.out, tape, fields, "item"), "pizza") == 0 { return 712 }
    if json_tape_i64(tape, json_tape_obj_get(lj.out, tape, fields, "qty")) != 2 { return 713 }
    return 0
}

fn run_all() -> int {
    mut rc = test_levels()
    if rc != 0 { return rc }
    rc = test_text_logger()
    if rc != 0 { return rc }
    rc = test_json_logger()
    if rc != 0 { return rc }
    rc = test_from_env()
    if rc != 0 { return rc }
    rc = test_sync_stack_field()
    if rc != 0 { return rc }
    rc = test_async_slot_bounds()
    if rc != 0 { return rc }
    rc = test_async_logger()
    if rc != 0 { return rc }
    rc = test_template_logger()
    if rc != 0 { return rc }
    return 0
}

run_all()
