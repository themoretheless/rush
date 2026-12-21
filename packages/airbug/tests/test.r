// Test suite for `airbug` package. Returns 0 on success.

fn t_eq_str(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut ba = u8_buf(n + 2)
    u8_write_str(ba, 0, a)
    return u8_eq(ba, 0, n, b)
}

fn atomic_max(a: atomic_i64, v: int) {
    while 1 {
        let cur = a.load()
        if v <= cur { break }
        if a.cas(cur, v) == 1 { break }
    }
}

fn new_special_fixture(t: AbT, setups: atomic_i64, cleanups: atomic_i64) -> int {
    setups.add(1)
    ab_cleanup(t, () => {
        cleanups.add(1)
        return 0
    })
    return 42
}

fn test_group_10_shared_setup() -> int {
    let setup_cnt = atomic_i64(0)
    let cleanup_cnt = atomic_i64(0)
    let cleanup_ok = atomic_i64(0)
    let sub_sum = atomic_i64(0)
    let active = atomic_i64(0)
    let max_seen = atomic_i64(0)
    let db_ready = atomic_i64(0)

    mut r = ab_runner_silent("group10")
    ab_runner_jobs(r, 4)

    for i in irange(0, 7) {
        let val = i + 1
        ab_run(r, "plain", (t: AbT) => {
            ab_t_eq(t, "val", val, val)
            return 0
        })
    }

    ab_run(r, "with_db", (t: AbT) => {
        setup_cnt.add(1)
        db_ready.store(1)
        ab_cleanup(t, () => {
            cleanup_cnt.add(1)
            if sub_sum.load() == 60 {
                cleanup_ok.store(1)
            }
            db_ready.store(0)
            return 0
        })
        ab_sub_par(t, "insert", (st: AbT) => {
            ab_t_eq(st, "db_ready", db_ready.load(), 1)
            let c = active.add(1) + 1
            atomic_max(max_seen, c)
            io_sleep(15)
            sub_sum.add(10)
            active.add(-1)
            return 0
        })
        ab_sub_par(t, "update", (st: AbT) => {
            ab_t_eq(st, "db_ready", db_ready.load(), 1)
            let c = active.add(1) + 1
            atomic_max(max_seen, c)
            io_sleep(15)
            sub_sum.add(20)
            active.add(-1)
            return 0
        })
        ab_sub_par(t, "delete", (st: AbT) => {
            ab_t_eq(st, "db_ready", db_ready.load(), 1)
            let c = active.add(1) + 1
            atomic_max(max_seen, c)
            io_sleep(15)
            sub_sum.add(30)
            active.add(-1)
            return 0
        })
        return 0
    })

    if ab_runner_finish(r) != 0 { return 501 }
    if ab_runner_passed(r) != 10 { return 502 }
    if ab_runner_failed(r) != 0 { return 503 }
    if setup_cnt.load() != 1 { return 504 }
    if cleanup_cnt.load() != 1 { return 505 }
    if cleanup_ok.load() != 1 { return 506 }
    if db_ready.load() != 0 { return 507 }
    if max_seen.load() < 2 { return 508 }
    return 0
}

fn test_per_test_fixture_lifo_and_fail_cleanup() -> int {
    let setups = atomic_i64(0)
    let cleanups = atomic_i64(0)
    let order = atomic_i64(0)

    mut r = ab_runner_silent("fixture_lifo")
    for i in irange(0, 7) {
        ab_run(r, "plain", (t: AbT) => {
            ab_t_ok(t, "ok", 1)
            return 0
        })
    }
    ab_run(r, "special_1", (t: AbT) => {
        let f = new_special_fixture(t, setups, cleanups)
        ab_t_eq(t, "f", f, 42)
        return 0
    })
    ab_run(r, "special_2", (t: AbT) => {
        let f = new_special_fixture(t, setups, cleanups)
        ab_cleanup(t, () => { order.store(order.load() * 10 + 1); return 0 })
        ab_cleanup(t, () => { order.store(order.load() * 10 + 2); return 0 })
        ab_cleanup(t, () => { order.store(order.load() * 10 + 3); return 0 })
        ab_t_eq(t, "f", f, 42)
        return 0
    })
    ab_run(r, "special_fail", (t: AbT) => {
        let _f = new_special_fixture(t, setups, cleanups)
        ab_t_ok(t, "expected_fail", 0)
        return 0
    })

    if ab_runner_finish(r) != 1 { return 601 }
    if ab_runner_passed(r) != 9 { return 602 }
    if ab_runner_failed(r) != 1 { return 603 }
    if setups.load() != 3 { return 604 }
    if cleanups.load() != 3 { return 605 }
    if order.load() != 321 { return 606 }
    return 0
}

fn test_global_jobs_limit() -> int {
    // jobs = 2 with 6 parallel tests -> max_seen == 2
    let active2 = atomic_i64(0)
    let max2 = atomic_i64(0)
    mut r2 = ab_runner_silent("jobs2")
    ab_runner_jobs(r2, 2)
    for i in irange(0, 6) {
        ab_run_par(r2, "p", (t: AbT) => {
            let c = active2.add(1) + 1
            atomic_max(max2, c)
            io_sleep(15)
            active2.add(-1)
            return 0
        })
    }
    if ab_runner_finish(r2) != 0 { return 701 }
    if ab_runner_passed(r2) != 6 { return 702 }
    if max2.load() != 2 { return 703 }

    // jobs = 1 with 4 parallel tests -> strictly sequential (max_seen == 1)
    let active1 = atomic_i64(0)
    let max1 = atomic_i64(0)
    mut r1 = ab_runner_silent("jobs1")
    ab_runner_jobs(r1, 1)
    for i in irange(0, 4) {
        ab_run_par(r1, "p", (t: AbT) => {
            let c = active1.add(1) + 1
            atomic_max(max1, c)
            io_sleep(5)
            active1.add(-1)
            return 0
        })
    }
    if ab_runner_finish(r1) != 0 { return 704 }
    if ab_runner_passed(r1) != 4 { return 705 }
    if max1.load() != 1 { return 706 }
    return 0
}

fn test_group_limit_and_nested_parallel() -> int {
    let active_g = atomic_i64(0)
    let max_g = atomic_i64(0)
    mut rg = ab_runner_silent("group_limit")
    ab_runner_jobs(rg, 4)
    ab_run(rg, "capped", (t: AbT) => {
        ab_limit(t, 2)
        for i in irange(0, 5) {
            ab_sub_par(t, "s", (st: AbT) => {
                let c = active_g.add(1) + 1
                atomic_max(max_g, c)
                io_sleep(15)
                active_g.add(-1)
                return 0
            })
        }
        return 0
    })
    if ab_runner_finish(rg) != 0 { return 801 }
    if ab_runner_passed(rg) != 5 { return 802 }
    if max_g.load() < 1 || max_g.load() > 2 { return 803 }

    // Nested parallel groups under jobs = 2 must finish without deadlock & barrier cleanups run after children.
    let done = atomic_i64(0)
    let parent_ok = atomic_i64(0)
    mut rn = ab_runner_silent("nested_par")
    ab_runner_jobs(rn, 2)
    ab_run_par(rn, "outer_a", (t: AbT) => {
        let local_done = atomic_i64(0)
        ab_cleanup(t, () => {
            if local_done.load() == 3 { parent_ok.add(1) }
            return 0
        })
        for i in irange(0, 3) {
            ab_sub_par(t, "inner", (st: AbT) => {
                io_sleep(5)
                local_done.add(1)
                done.add(1)
                return 0
            })
        }
        return 0
    })
    ab_run_par(rn, "outer_b", (t: AbT) => {
        let local_done = atomic_i64(0)
        ab_cleanup(t, () => {
            if local_done.load() == 3 { parent_ok.add(1) }
            return 0
        })
        for i in irange(0, 3) {
            ab_sub_par(t, "inner", (st: AbT) => {
                io_sleep(5)
                local_done.add(1)
                done.add(1)
                return 0
            })
        }
        return 0
    })
    if ab_runner_finish(rn) != 0 { return 804 }
    if ab_runner_passed(rn) != 6 { return 805 }
    if done.load() != 6 || parent_ok.load() != 2 { return 806 }
    return 0
}

fn test_resource_semaphore() -> int {
    let sem = ab_sem(2)
    let active = atomic_i64(0)
    let max_seen = atomic_i64(0)
    mut r = ab_runner_silent("sem_res")
    ab_runner_jobs(r, 4)
    for i in irange(0, 5) {
        ab_run_par(r, "gpu", (t: AbT) => {
            ab_acquire(t, sem)
            let c = active.add(1) + 1
            atomic_max(max_seen, c)
            io_sleep(15)
            active.add(-1)
            return 0
        })
    }
    if ab_runner_finish(r) != 0 { return 901 }
    if ab_runner_passed(r) != 5 { return 902 }
    if max_seen.load() < 1 || max_seen.load() > 2 { return 903 }
    if sem.avail.load() != 2 { return 904 }
    return 0
}

fn test_filter_shuffle_probe_skip() -> int {
    let setup_cnt = atomic_i64(0)
    let clean_cnt = atomic_i64(0)
    let ran_insert = atomic_i64(0)
    let ran_other = atomic_i64(0)

    mut rf = ab_runner_silent("filter")
    ab_runner_filter(rf, "with_db/insert")
    ab_run(rf, "plain_1", (t: AbT) => { ran_other.add(1); return 0 })
    ab_run(rf, "with_db", (t: AbT) => {
        setup_cnt.add(1)
        ab_cleanup(t, () => { clean_cnt.add(1); return 0 })
        ab_sub(t, "insert", (st: AbT) => { ran_insert.add(1); return 0 })
        ab_sub(t, "update", (st: AbT) => { ran_other.add(1); return 0 })
        ab_sub(t, "delete", (st: AbT) => { ran_other.add(1); return 0 })
        return 0
    })
    if ab_runner_finish(rf) != 0 { return 1001 }
    if ab_runner_passed(rf) != 1 || ab_runner_failed(rf) != 0 { return 1002 }
    if setup_cnt.load() != 1 || clean_cnt.load() != 1 { return 1003 }
    if ran_insert.load() != 1 || ran_other.load() != 0 { return 1004 }

    // Deterministic shuffle with same seed produces identical order.
    let seq1 = atomic_i64(0)
    let seq2 = atomic_i64(0)
    mut rs1 = ab_runner_silent("shuf1")
    ab_runner_shuffle(rs1, 42)
    ab_run(rs1, "a", (t: AbT) => { seq1.store(seq1.load() * 10 + 1); return 0 })
    ab_run(rs1, "b", (t: AbT) => { seq1.store(seq1.load() * 10 + 2); return 0 })
    ab_run(rs1, "c", (t: AbT) => { seq1.store(seq1.load() * 10 + 3); return 0 })
    ab_run(rs1, "d", (t: AbT) => { seq1.store(seq1.load() * 10 + 4); return 0 })
    ab_run(rs1, "e", (t: AbT) => { seq1.store(seq1.load() * 10 + 5); return 0 })
    ab_runner_finish(rs1)

    mut rs2 = ab_runner_silent("shuf2")
    ab_runner_shuffle(rs2, 42)
    ab_run(rs2, "a", (t: AbT) => { seq2.store(seq2.load() * 10 + 1); return 0 })
    ab_run(rs2, "b", (t: AbT) => { seq2.store(seq2.load() * 10 + 2); return 0 })
    ab_run(rs2, "c", (t: AbT) => { seq2.store(seq2.load() * 10 + 3); return 0 })
    ab_run(rs2, "d", (t: AbT) => { seq2.store(seq2.load() * 10 + 4); return 0 })
    ab_run(rs2, "e", (t: AbT) => { seq2.store(seq2.load() * 10 + 5); return 0 })
    ab_runner_finish(rs2)

    if seq1.load() != seq2.load() { return 1005 }
    if seq1.load() < 10000 { return 1006 }

    // Bridge ab_t_probe + ab_t_merge + ab_t_skip
    mut rp = ab_runner_silent("probe_skip")
    ab_run(rp, "skip_me", (t: AbT) => { ab_t_skip(t, "not needed"); return 0 })
    ab_run(rp, "probe_ok", (t: AbT) => {
        mut p = ab_t_probe(t)
        ab_eq(p, "x", 7, 7)
        ab_t_merge(t, p)
        return 0
    })
    ab_run(rp, "probe_bad", (t: AbT) => {
        mut p = ab_t_probe(t)
        ab_eq(p, "x", 7, 8)
        ab_t_merge(t, p)
        return 0
    })
    if ab_runner_finish(rp) != 1 { return 1007 }
    if ab_runner_passed(rp) != 1 || ab_runner_failed(rp) != 1 || ab_runner_skipped(rp) != 1 { return 1008 }
    return 0
}

fn _push_ev(ev: Mutex<Vec<int>>, code: int) -> int {
    ev.lock(v => { v.push(code); 0 })
    return 0
}

fn _eq_seq(ev: Mutex<Vec<int>>, want: Vec<int>) -> int {
    mut ok = 1
    ev.lock(v => {
        if v.len() != want.len() {
            ok = 0
        } else {
            for i in irange(0, v.len()) {
                if v.get(i) != want.get(i) { ok = 0 }
            }
        }
        0
    })
    return ok
}

fn test_named_group_hooks_order() -> int {
    mut ev_v = vec_new<int>(0)
    let ev = mutex(ev_v)
    let ba_cnt = atomic_i64(0)
    let aa_cnt = atomic_i64(0)
    let be_cnt = atomic_i64(0)
    let ae_cnt = atomic_i64(0)

    mut r = ab_runner_silent("named_group_hooks")
    for i in irange(0, 7) {
        ab_run(r, "plain", (t: AbT) => {
            ab_t_ok(t, "ok", 1)
            return 0
        })
    }

    // First lookup: attach multiple ordered before/after hooks to "with_db".
    let g1 = ab_group(r, "with_db")
    ab_before_all(g1, () => { ba_cnt.add(1); _push_ev(ev, 11); return 0 })
    ab_before_all(g1, () => { ba_cnt.add(1); _push_ev(ev, 12); return 0 })
    ab_before_each(g1, (st: AbT) => { be_cnt.add(1); _push_ev(ev, 21); return 0 })
    ab_before_each(g1, (st: AbT) => { be_cnt.add(1); _push_ev(ev, 22); return 0 })
    ab_after_each(g1, (st: AbT) => { ae_cnt.add(1); _push_ev(ev, 31); return 0 })
    ab_after_each(g1, (st: AbT) => { ae_cnt.add(1); _push_ev(ev, 32); return 0 })
    ab_after_all(g1, () => { aa_cnt.add(1); _push_ev(ev, 41); return 0 })
    ab_after_all(g1, () => { aa_cnt.add(1); _push_ev(ev, 42); return 0 })

    // Verify read-only lookup.
    if ab_find_group(r, "with_db") <= 0 { return 1101 }
    if ab_find_group(r, "missing") != -1 { return 1102 }

    // Second lookup: find the exact same group and attach 3 subtests.
    let g2 = ab_group(r, "with_db")
    ab_sub(g2, "insert", (st: AbT) => {
        _push_ev(ev, 100)
        ab_cleanup(st, () => { _push_ev(ev, 101); return 0 })
        return 0
    })
    ab_sub(g2, "update", (st: AbT) => {
        _push_ev(ev, 200)
        ab_cleanup(st, () => { _push_ev(ev, 201); return 0 })
        return 0
    })
    ab_sub(g2, "delete", (st: AbT) => {
        _push_ev(ev, 300)
        ab_cleanup(st, () => { _push_ev(ev, 301); return 0 })
        return 0
    })

    if ab_runner_finish(r) != 0 { return 1103 }
    if ab_runner_passed(r) != 10 || ab_runner_failed(r) != 0 { return 1104 }
    if ba_cnt.load() != 2 || aa_cnt.load() != 2 { return 1105 }
    if be_cnt.load() != 6 || ae_cnt.load() != 6 { return 1106 }

    mut want = vec_new<int>(0)
    // before_all in registration order: 11 -> 12
    want.push(11); want.push(12)
    // insert: be(21 -> 22) -> body(100) -> cleanup(101) -> ae(32 -> 31)
    want.push(21); want.push(22); want.push(100); want.push(101); want.push(32); want.push(31)
    // update: be(21 -> 22) -> body(200) -> cleanup(201) -> ae(32 -> 31)
    want.push(21); want.push(22); want.push(200); want.push(201); want.push(32); want.push(31)
    // delete: be(21 -> 22) -> body(300) -> cleanup(301) -> ae(32 -> 31)
    want.push(21); want.push(22); want.push(300); want.push(301); want.push(32); want.push(31)
    // after_all in reverse LIFO order: 42 -> 41
    want.push(42); want.push(41)
    if _eq_seq(ev, want) == 0 { return 1107 }
    return 0
}

fn test_nested_group_hooks_and_fail() -> int {
    mut ev_v = vec_new<int>(0)
    let ev = mutex(ev_v)

    mut r = ab_runner_silent("nested_hooks")
    ab_runner_before_all(r, () => { _push_ev(ev, 1); return 0 })
    ab_runner_after_all(r, () => { _push_ev(ev, 9); return 0 })
    ab_runner_before_each(r, (t: AbT) => { _push_ev(ev, 10); return 0 })
    ab_runner_after_each(r, (t: AbT) => { _push_ev(ev, 90); return 0 })

    let db = ab_group(r, "with_db")
    ab_before_each(db, (t: AbT) => { _push_ev(ev, 20); return 0 })
    ab_after_each(db, (t: AbT) => { _push_ev(ev, 80); return 0 })

    let tx = ab_group(r, "with_db/tx")
    ab_before_each(tx, (t: AbT) => { _push_ev(ev, 30); return 0 })
    ab_after_each(tx, (t: AbT) => { _push_ev(ev, 70); return 0 })

    ab_sub(tx, "failing_leaf", (t: AbT) => {
        _push_ev(ev, 50)
        ab_cleanup(t, () => { _push_ev(ev, 60); return 0 })
        ab_t_ok(t, "boom", 0)
        return 0
    })

    if ab_runner_finish(r) != 1 { return 1201 }
    if ab_runner_passed(r) != 0 || ab_runner_failed(r) != 1 { return 1202 }

    mut want = vec_new<int>(0)
    // runner.ba(1) -> be: 10(runner) -> 20(db) -> 30(tx) -> body(50) -> cleanup(60) -> ae: 70(tx) -> 80(db) -> 90(runner) -> runner.aa(9)
    want.push(1)
    want.push(10); want.push(20); want.push(30)
    want.push(50); want.push(60)
    want.push(70); want.push(80); want.push(90)
    want.push(9)
    if _eq_seq(ev, want) == 0 { return 1203 }
    return 0
}

fn test_group_par_with_hooks_and_limit() -> int {
    let active = atomic_i64(0)
    let max_seen = atomic_i64(0)
    let be_cnt = atomic_i64(0)
    let ae_cnt = atomic_i64(0)
    let aa_ok = atomic_i64(0)
    let done = atomic_i64(0)

    mut r = ab_runner_silent("group_par_hooks")
    ab_runner_jobs(r, 4)

    let gp = ab_group_par(r, "par_db")
    ab_limit(gp, 2)
    ab_before_each(gp, (st: AbT) => { be_cnt.add(1); return 0 })
    ab_after_each(gp, (st: AbT) => { ae_cnt.add(1); return 0 })
    ab_after_all(gp, () => {
        if done.load() == 4 && ae_cnt.load() == 4 { aa_ok.store(1) }
        return 0
    })
    for i in irange(0, 4) {
        ab_sub_par(gp, "case", (st: AbT) => {
            let c = active.add(1) + 1
            atomic_max(max_seen, c)
            io_sleep(15)
            done.add(1)
            active.add(-1)
            return 0
        })
    }

    ab_run_par(r, "sibling", (t: AbT) => { ab_t_ok(t, "ok", 1); return 0 })

    if ab_runner_finish(r) != 0 { return 1301 }
    if ab_runner_passed(r) != 5 || ab_runner_failed(r) != 0 { return 1302 }
    if be_cnt.load() != 4 || ae_cnt.load() != 4 { return 1303 }
    if aa_ok.load() != 1 { return 1304 }
    if max_seen.load() < 1 || max_seen.load() > 2 { return 1305 }
    return 0
}

fn test_group_filter_skips_unmatched_hooks() -> int {
    // Filter matches "with_db/insert" -> hooks run once, only insert runs.
    let ba1 = atomic_i64(0)
    let aa1 = atomic_i64(0)
    let be1 = atomic_i64(0)
    let ae1 = atomic_i64(0)
    let ran1 = atomic_i64(0)
    mut r1 = ab_runner_silent("grp_flt_hit")
    ab_runner_filter(r1, "with_db/insert")
    ab_run(r1, "plain_1", (t: AbT) => { ran1.add(100); return 0 })
    let g1 = ab_group(r1, "with_db")
    ab_before_all(g1, () => { ba1.add(1); return 0 })
    ab_after_all(g1, () => { aa1.add(1); return 0 })
    ab_before_each(g1, (st: AbT) => { be1.add(1); return 0 })
    ab_after_each(g1, (st: AbT) => { ae1.add(1); return 0 })
    ab_sub(g1, "insert", (st: AbT) => { ran1.add(1); return 0 })
    ab_sub(g1, "update", (st: AbT) => { ran1.add(10); return 0 })
    if ab_runner_finish(r1) != 0 { return 1401 }
    if ab_runner_passed(r1) != 1 || ran1.load() != 1 { return 1402 }
    if ba1.load() != 1 || aa1.load() != 1 || be1.load() != 1 || ae1.load() != 1 { return 1403 }

    // Filter matches "plain_1" -> with_db hooks must run 0 times.
    let ba2 = atomic_i64(0)
    let aa2 = atomic_i64(0)
    let be2 = atomic_i64(0)
    let ae2 = atomic_i64(0)
    let ran2 = atomic_i64(0)
    mut r2 = ab_runner_silent("grp_flt_miss")
    ab_runner_filter(r2, "plain_1")
    ab_run(r2, "plain_1", (t: AbT) => { ran2.add(1); return 0 })
    let g2 = ab_group(r2, "with_db")
    ab_before_all(g2, () => { ba2.add(1); return 0 })
    ab_after_all(g2, () => { aa2.add(1); return 0 })
    ab_before_each(g2, (st: AbT) => { be2.add(1); return 0 })
    ab_after_each(g2, (st: AbT) => { ae2.add(1); return 0 })
    ab_sub(g2, "insert", (st: AbT) => { ran2.add(10); return 0 })
    if ab_runner_finish(r2) != 0 { return 1404 }
    if ab_runner_passed(r2) != 1 || ran2.load() != 1 { return 1405 }
    if ba2.load() != 0 || aa2.load() != 0 || be2.load() != 0 || ae2.load() != 0 { return 1406 }
    return 0
}

fn test_group_parallel_attribute() -> int {
    // 1. ab_parallel_limit(g, 2) with plain ab_sub (no _par): genuinely parallel and capped at 2.
    let active1 = atomic_i64(0)
    let max1 = atomic_i64(0)
    mut r1 = ab_runner_silent("par_attr_limit")
    ab_runner_jobs(r1, 4)
    let g = ab_group(r1, "fast")
    ab_parallel_limit(g, 2)
    if ab_is_parallel(g) != 1 || ab_is_serial(g) != 0 { return 1501 }
    for i in irange(0, 5) {
        ab_sub(g, "case", (st: AbT) => {
            let c = active1.add(1) + 1
            atomic_max(max1, c)
            io_sleep(15)
            active1.add(-1)
            return 0
        })
    }
    if ab_runner_finish(r1) != 0 { return 1502 }
    if ab_runner_passed(r1) != 5 || max1.load() != 2 { return 1503 }

    // 2. Inheritance: ab_runner_parallel propagates to plain ab_run and nested outer/inner;
    //    ab_serial on sibling exclusive_db keeps it exclusive AND forces its ab_sub_par children sequential.
    let plain_active = atomic_i64(0)
    let plain_max = atomic_i64(0)
    let inner_active = atomic_i64(0)
    let inner_max = atomic_i64(0)
    let db_active = atomic_i64(0)
    let db_max = atomic_i64(0)
    let db_overlap = atomic_i64(0)

    mut r2 = ab_runner_silent("par_attr_inherit")
    ab_runner_jobs(r2, 4)
    ab_runner_parallel(r2)
    for i in irange(0, 4) {
        ab_run(r2, "plain", (t: AbT) => {
            let c = plain_active.add(1) + 1
            atomic_max(plain_max, c)
            io_sleep(15)
            plain_active.add(-1)
            return 0
        })
    }
    let inner = ab_group(r2, "outer/inner")
    for i in irange(0, 3) {
        ab_sub(inner, "leaf", (st: AbT) => {
            let c = inner_active.add(1) + 1
            atomic_max(inner_max, c)
            io_sleep(15)
            inner_active.add(-1)
            return 0
        })
    }
    let db = ab_group(r2, "exclusive_db")
    ab_serial(db)
    if ab_is_serial(db) != 1 || ab_is_parallel(db) != 0 { return 1504 }
    for i in irange(0, 3) {
        ab_sub_par(db, "step", (st: AbT) => {
            if plain_active.load() > 0 || inner_active.load() > 0 {
                db_overlap.add(1)
            }
            let c = db_active.add(1) + 1
            atomic_max(db_max, c)
            io_sleep(10)
            db_active.add(-1)
            return 0
        })
    }
    if ab_runner_finish(r2) != 0 { return 1505 }
    if ab_runner_passed(r2) != 10 { return 1506 }
    if plain_max.load() < 2 { return 1507 }
    if inner_max.load() < 2 { return 1508 }
    if db_max.load() != 1 || db_overlap.load() != 0 { return 1509 }

    // 3. Global RUSH_TEST_JOBS=1 / ab_runner_jobs(r, 1) overrides ab_parallel(g).
    let act3 = atomic_i64(0)
    let max3 = atomic_i64(0)
    mut r3 = ab_runner_silent("par_attr_jobs1")
    ab_runner_jobs(r3, 1)
    let g3 = ab_group(r3, "fast")
    ab_parallel(g3)
    for i in irange(0, 4) {
        ab_sub(g3, "case", (st: AbT) => {
            let c = act3.add(1) + 1
            atomic_max(max3, c)
            io_sleep(5)
            act3.add(-1)
            return 0
        })
    }
    if ab_runner_finish(r3) != 0 { return 1510 }
    if ab_runner_passed(r3) != 4 || max3.load() != 1 { return 1511 }
    return 0
}

fn _t_read_file(path: str) -> str {
    let sz = io_stat(path, 0)
    if sz <= 0 { return "" }
    let fd = io_open(path, 0)
    if fd < 0 { return "" }
    mut buf = u8_buf(sz + 1)
    mut done = 0
    while done < sz {
        let got = io_read(fd, buf, done, sz - done)
        if got <= 0 { break }
        done += got
    }
    io_close(fd)
    return io_string(buf, 0, done)
}

fn _t_has(hay: str, needle: str) -> int {
    let hl = len(hay)
    let nl = len(needle)
    if nl == 0 { return 1 }
    if hl < nl { return 0 }
    mut b = u8_buf(hl + 1)
    u8_write_str(b, 0, hay)
    if u8_find(b, 0, hl, needle) >= 0 { return 1 }
    return 0
}

fn _t_kv_str(key: str, val: str) -> str {
    mut b = _ab_buf(len(key) + len(val) + 8)
    _ab_byte(b, 34); _ab_add(b, key); _ab_byte(b, 34); _ab_byte(b, 58)
    _ab_byte(b, 34); _ab_add(b, val); _ab_byte(b, 34)
    return _ab_str(b)
}

fn _t_kv_int(key: str, val: int) -> str {
    mut b = _ab_buf(len(key) + 32)
    _ab_byte(b, 34); _ab_add(b, key); _ab_byte(b, 34); _ab_byte(b, 58)
    _ab_int(b, val)
    return _ab_str(b)
}

fn test_results_written_to_dot_tests() -> int {
    mut base_b = _ab_buf(128)
    _ab_add(base_b, "/tmp/rush_ab_dot_tests_")
    _ab_int(base_b, io_now_ms())
    _ab_byte(base_b, 95)
    _ab_int(base_b, io_serial())
    let base = _ab_str(base_b)
    let out_dir = _ab_join_path(base, ".tests")
    io_mkdir(base)

    mut fmsg = _ab_buf(32)
    _ab_add(fmsg, "bad ")
    _ab_byte(fmsg, 34)
    _ab_add(fmsg, "quoted")
    _ab_byte(fmsg, 34)
    _ab_add(fmsg, " value")
    let fail_str = _ab_str(fmsg)

    mut r = ab_runner_silent("orders")
    ab_runner_out_dir(r, out_dir)
    ab_run(r, "plain_ok", (t: AbT) => { ab_t_ok(t, "ok", 1); return 0 })
    ab_run(r, "plain_skip", (t: AbT) => { ab_t_skip(t, "later"); return 0 })
    let g = ab_group(r, "with_db")
    ab_t_meta(g, "Orders", "Checkout", "Pay", "critical")
    ab_t_tag(g, "smoke")
    ab_t_owner(g, "team-pay")
    ab_t_layer(g, "api")
    ab_sub(g, "ok", (st: AbT) => {
        ab_t_tag(st, "fast")
        ab_t_step(st, "open tx")
        ab_t_param(st, "env", "local")
        ab_t_attach(st, "sql", "SELECT 1")
        ab_t_issue(st, "ORD-42")
        ab_t_tms(st, "TC-7")
        ab_t_eq(st, "x", 2, 2)
        return 0
    })
    ab_sub(g, "bad", (st: AbT) => { ab_t_fail(st, fail_str); return 0 })

    let rc = ab_runner_finish(r)
    let rep_path = ab_runner_report_path(r)
    let want_path = _ab_join_path(out_dir, "orders.json")
    let latest_path = _ab_join_path(out_dir, "latest.json")

    let content = _t_read_file(want_path)
    let latest = _t_read_file(latest_path)

    io_unlink(want_path)
    io_unlink(latest_path)
    io_rmdir(out_dir)
    io_rmdir(base)

    mut esc_q = _ab_buf(32)
    _ab_add(esc_q, "bad ")
    _ab_byte(esc_q, 92); _ab_byte(esc_q, 34)
    _ab_add(esc_q, "quoted")
    _ab_byte(esc_q, 92); _ab_byte(esc_q, 34)
    _ab_add(esc_q, " value")

    if rc != 1 { return 1601 }
    if t_eq_str(rep_path, want_path) == 0 { return 1602 }
    if len(content) == 0 || t_eq_str(content, latest) == 0 { return 1603 }
    if _t_has(content, _t_kv_str("suite", "orders")) == 0 { return 1604 }
    if _t_has(content, _t_kv_str("status", "fail")) == 0 { return 1605 }
    if _t_has(content, _t_kv_int("passed", 2)) == 0 { return 1606 }
    if _t_has(content, _t_kv_int("failed", 1)) == 0 { return 1607 }
    if _t_has(content, _t_kv_int("skipped", 1)) == 0 { return 1608 }
    if _t_has(content, _t_kv_str("name", "with_db/ok")) == 0 { return 1609 }
    if _t_has(content, _t_kv_str("name", "with_db/bad")) == 0 { return 1610 }
    if _t_has(content, _ab_str(esc_q)) == 0 { return 1611 }
    if _t_has(content, _t_kv_str("epic", "Orders")) == 0 { return 1612 }
    if _t_has(content, _t_kv_str("feature", "Checkout")) == 0 { return 1613 }
    if _t_has(content, _t_kv_str("story", "Pay")) == 0 { return 1614 }
    if _t_has(content, _t_kv_str("severity", "critical")) == 0 { return 1615 }
    if _t_has(content, _t_kv_str("tags", "smoke,fast")) == 0 { return 1616 }
    if _t_has(content, _t_kv_str("owner", "team-pay")) == 0 { return 1617 }
    if _t_has(content, _t_kv_str("layer", "api")) == 0 { return 1618 }
    if _t_has(content, "open tx") == 0 { return 1619 }
    if _t_has(content, "SELECT 1") == 0 { return 1620 }
    if _t_has(content, "ORD-42") == 0 { return 1621 }
    if _t_has(content, "TC-7") == 0 { return 1622 }
    if _t_has(content, "local") == 0 { return 1623 }
    return 0
}

fn run_all() -> int {
    mut s = ab_probe("airbug_pkg")
    if ab_ok(s, "ok", 1) != 1 { return 101 }
    if ab_eq(s, "eq", 42, 42) != 1 { return 102 }
    if ab_eq(s, "neq", 1, 2) != 0 { return 103 }
    if ab_str_eq(s, "seq", "rush", "rush") != 1 { return 104 }

    mut c = ab_clock(1000)
    if ab_clock_now(c) != 1000 { return 201 }
    if ab_clock_advance(c, 250) != 1250 { return 202 }
    ab_clock_set(c, 5000)
    if ab_clock_now(c) != 5000 { return 203 }

    mut m = ab_mock(1, "calc")
    ab_expect(m, 7, 49, 1, 1)
    if ab_call(m, 7) != 49 { return 301 }
    if ab_verify_mock(s, m) != 1 { return 302 }

    let root = ab_span_start(s, "root")
    let child = ab_span_child(s, root, "child")
    let tp_r = ab_traceparent(root)
    let tp_c = ab_traceparent(child)
    if len(tp_r) != 55 || len(tp_c) != 55 { return 401 }
    if t_eq_str(root.trace_id, child.trace_id) == 0 { return 402 }
    if t_eq_str(child.parent_span_id, root.span_id) == 0 { return 403 }
    ab_span_end(s, child, 1)
    ab_span_end(s, root, 1)

    mut checks = ab_check_new()
    if ab_check_ok(checks, "passes", 1) != 1 { return 404 }
    if ab_check_ok(checks, "fails", 0) != 0 { return 405 }
    if ab_check_eq(checks, "eq", 1, 2) != 0 { return 406 }
    if ab_check_approx(checks, "approx", 0.0, 1.0, 0.1) != 0 { return 407 }
    if checks.passed != 1 || checks.failed != 3 { return 408 }

    mut rc = test_group_10_shared_setup()
    if rc != 0 { return rc }
    rc = test_per_test_fixture_lifo_and_fail_cleanup()
    if rc != 0 { return rc }
    rc = test_global_jobs_limit()
    if rc != 0 { return rc }
    rc = test_group_limit_and_nested_parallel()
    if rc != 0 { return rc }
    rc = test_resource_semaphore()
    if rc != 0 { return rc }
    rc = test_filter_shuffle_probe_skip()
    if rc != 0 { return rc }
    rc = test_named_group_hooks_order()
    if rc != 0 { return rc }
    rc = test_nested_group_hooks_and_fail()
    if rc != 0 { return rc }
    rc = test_group_par_with_hooks_and_limit()
    if rc != 0 { return rc }
    rc = test_group_filter_skips_unmatched_hooks()
    if rc != 0 { return rc }
    rc = test_group_parallel_attribute()
    if rc != 0 { return rc }
    rc = test_results_written_to_dot_tests()
    if rc != 0 { return rc }
    return 0
}

run_all()
