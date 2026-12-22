// Test suite for `airbug` package. Returns 0 on success.
// To verify the emitted protocol and local compiler as well, concatenate
// src/lib.r and this file into a temporary program and run it again with
//   "$rush" --io "$program" -- --check-events "$rush" "$program"
// or with the compiled program
//   "$exe" --check-events "$rush" "$exe"
// Use absolute paths so the child can run in a fresh working directory.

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
    ab_t_description(g, "inherit this description")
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
    if !_t_has(content, _t_kv_str("description", "inherit this description")) { return 1624 }
    return 0
}

fn test_suite_contract() -> int {
    mut s = ab_probe("contract")
    s.filter = "pair"
    s.tag_filter = "fast"
    ab_meta(s, "math", "ordering", "pairs", "minor")
    ab_tag(s, "unit")
    if ab_test(s, "pair") || s.in_test { return 1701 }
    ab_tag(s, "fast")
    if !t_eq_str(s.tags, "unit,fast") || !t_eq_str(s.story, "pairs") { return 1702 }
    if ab_test(s, "other") || ab_skip(s, "other", "filtered") || s.skipped != 0 { return 1703 }
    if ab_step(s, "early") || ab_attach(s, "id", "early") { return 1704 }
    let name = ab_case_name("pair", 3, "edge")
    if !t_eq_str(name, "pair[3:edge]") || !t_eq_str(ab_case_name("pair", 2, ""), "pair[2]") { return 1705 }
    if !ab_test(s, name) || !ab_step(s, "setup") || !ab_attach(s, "id", "42") { return 1706 }
    if !ab_ne(s, "distinct", -2, 2) || !ab_lt(s, "lt", -1, 0) || !ab_gt(s, "gt", 1, 0) { return 1707 }
    if !ab_ge(s, "ge", 3, 3) || !ab_le(s, "le", 3, 3) { return 1708 }
    if !ab_approx(s, "relative", 101.0, 100.0, 0.01, 0.0) || !ab_approx(s, "absolute", 0.125, 0.0, 0.0, 0.125) { return 1709 }
    if !ab_str_has(s, "substring", "inside", "sid") { return 1710 }
    let values = i64_buf[-3,0,4]
    if !ab_sorted(s, "ordered", values) || !ab_unique(s, "unique", values) { return 1711 }
    if !ab_subset(s, "matches", i64_buf[4,-3], values) || !ab_buf_eq(s, "equal", values, i64_buf[-3,0,4]) { return 1712 }
    if !ab_skip(s, "pair skip", "pending") || s.passed != 1 || s.skipped != 1 || s.in_test { return 1713 }
    let matrix = ab_matrix_name("pair", "x", "y")
    if !t_eq_str(matrix, "pair[x,y]") || !ab_test(s, matrix) { return 1714 }
    if ab_subset(s, "twice", i64_buf[4,4], values) || !_t_has(s.cur_fail_msg, "missing element 4") { return 1715 }
    if ab_sorted(s, "order", i64_buf[2,1]) || ab_unique(s, "dup", i64_buf[2,1,2]) { return 1716 }
    if ab_buf_eq(s, "index", values, i64_buf[-3,1,4]) || !_t_has(s.cur_fail_msg, "idx 1 got 0") { return 1717 }
    if ab_ne(s, "same", 5, 5) || ab_lt(s, "strict", 1, 1) || ab_gt(s, "strict", 1, 1) { return 1718 }
    if ab_ge(s, "less", 1, 2) || ab_le(s, "more", 2, 1) || ab_str_has(s, "missing", "abc", "AB") { return 1719 }
    if ab_approx(s, "outside", 0.25, 0.0, 0.0, 0.125) || ab_end(s) || s.failed != 1 { return 1720 }
    if !ab_test(s, "pair checks") || s.cur_fail || len(s.cur_fail_msg) != 0 { return 1721 }
    mut checks = ab_check_new()
    if !ab_check_assert(s, checks) { return 1722 }
    ab_check_eq(checks, "count", 1, 2)
    ab_check_ok(checks, "visible", 0)
    if ab_check_assert(s, checks) || !_t_has(s.cur_fail_msg, "CheckReport(2 failed)") { return 1723 }
    if !_t_has(s.cur_fail_msg, "count") || !_t_has(s.cur_fail_msg, "visible") { return 1724 }
    if ab_finish(s) != 1 || s.failed != 2 || s.passed != 1 || s.skipped != 1 { return 1725 }
    return 0
}

fn test_property_replay() -> int {
    mut r = ab_rng(17)
    let choices = i64_buf[-9,4,71]
    ab_rng_u64(r)
    ab_rng_save(r)
    let f = ab_rng_f64(r)
    let v = ab_rng_choice(r, choices)
    if f < 0.0 || f > 1.0 || (v != -9 && v != 4 && v != 71) { return 1801 }
    ab_rng_restore(r)
    if f != ab_rng_f64(r) || v != ab_rng_choice(r, choices) { return 1802 }
    let edges = ab_boundaries_i64()
    if len(edges) != 7 || edges[0] != 0 || edges[1] != 1 || edges[2] != -1 { return 1803 }
    if edges[3] != 2147483647 || edges[4] != -2147483648 || edges[5] != 9223372036854775807 || edges[6] != -edges[5] { return 1804 }

    mut s = ab_probe("properties")
    mut p = ab_prop(19, 12)
    mut count = 0
    while ab_prop_next(p) {
        let n = ab_prop_i64(p, -7, 11)
        if !ab_prop_assert(p, s, n >= -7 && n <= 11, "bounds") { return 1805 }
        count += 1
    }
    if count != 12 || s.cur_fail { return 1806 }
    // Start with a known counterexample and force the shrinker through
    // both passing and failing candidates on its way to the first failure.
    mut bad = ab_prop(23, 4)
    while ab_prop_next(bad) {
        let n = ab_prop_i64(bad, 100, 100)
        ab_prop_assert(bad, s, n < 17, "cap")
    }
    if bad.step != 1 || bad.shrink_steps <= 1 || bad.best_fail != 17 { return 1807 }
    if !s.cur_fail || !_t_has(s.cur_fail_msg, "seed=23, shrunk=17") { return 1808 }
    return 0
}

fn test_ordered_mocks() -> int {
    mut s = ab_probe("calls")
    mut m = ab_mock(1, "reads")
    if ab_expect_any(m, -1, 3, 3) != 0 { return 1901 }
    ab_returns_seq(m, i64_buf[11,22], 2)
    if ab_call(m, 7) != 11 || ab_call(m, 9) != 22 || ab_call(m, 3) != -1 { return 1902 }
    if ab_capture_count(m) != 3 || ab_capture_at(m, 0) != 7 || ab_capture_at(m, 2) != 3 { return 1903 }
    if !ab_verify_mock(s, m) || ab_call(m, 8) != 0 || ab_verify_mock(s, m) { return 1904 }

    mut seq = ab_seq("request")
    mut first = ab_mock(2, "write")
    mut last = ab_mock(3, "close")
    if ab_expect_seq(first, seq, 0, 42, 12) != 0 || ab_expect_seq(last, seq, 1, 0, 14) != 0 { return 1905 }
    if ab_call_seq(first, seq, 42) != 12 || ab_verify_seq(s, seq) { return 1906 }
    if ab_call_seq(last, seq, 77) != 14 || !ab_verify_seq(s, seq) { return 1907 }
    if !ab_verify_mock(s, first) || !ab_verify_mock(s, last) || ab_capture_at(last, 0) != 77 { return 1908 }
    mut wrong = ab_seq("reverse")
    ab_expect_seq(first, wrong, 0, 8, 21)
    ab_expect_seq(last, wrong, 0, 9, 22)
    if ab_call_seq(last, wrong, 9) != 0 || wrong.cursor != 0 || wrong.violated != 1 { return 1909 }
    if ab_verify_seq(s, wrong) || ab_verify_mock(s, last) { return 1910 }
    return 0
}

// Each chain shares a failure handle with its suite. Deliberate failures
// must be observed by ab_end, then cleared by the next ab_test.
fn test_fluent_values() -> int {
    mut s = ab_probe("values")
    if !ab_test(s, "integers") { return 2001 }
    let value = assert<int>(s, 42) | named("counter") | because("answer") | equal(42) | not_equal(41)
    if value.val != 42 || !t_eq_str(value.label, "counter") || !t_eq_str(value.reason, "answer") { return 2002 }
    let order = value | greater_than(41) | greater_or_equal(42) | less_than(43) | less_or_equal(42)
    let ranges = order | between(42, 42) | not_between(5, 6) | between_exclusive(41, 43)
    let arithmetic = ranges | positive | non_negative | non_zero | even | divisible_by(7) | close_to(44, 2)
    let set = arithmetic | one_of(1, 42) | one_of_three(0, 1, 42) | be_true
    odd(assert<int>(s, 7))
    let z = assert<int>(s, 0) | non_positive | non_negative | be_false
    if set.val != 42 || z.val != 0 || !ab_end(s) { return 2003 }
    ab_test(s, "exclusive endpoint")
    between_exclusive(assert<int>(s, 7), 7, 10)
    if ab_end(s) { return 2004 }
    ab_test(s, "zero divisor")
    divisible_by(assert<int>(s, 42), 0)
    if ab_end(s) { return 2005 }

    ab_test(s, "numbers")
    let n = assert<num>(s, 1.25) | approximately(1.0, 0.25) | not_approximately(1.0, 0.125) | not_nan | positive_number
    finite(assert<num>(s, 1.0))
    is_nan(assert<num>(s, 0.0 / 0.0))
    negative_number(assert<num>(s, -1.5))
    zero_number(assert<num>(s, 0.0))
    is_infinite(assert<num>(s, 1.0 / 0.0))
    if n.val != 1.25 || !ab_end(s) { return 2006 }
    ab_test(s, "nan is not infinite")
    is_infinite(assert<num>(s, 0.0 / 0.0))
    if ab_end(s) { return 2007 }
    ab_test(s, "outside tolerance")
    approximately(assert<num>(s, 1.25), 1.0, 0.125)
    if ab_end(s) { return 2008 }

    ab_test(s, "text")
    let text = assert<str>(s, "Rush42") | equal_string("Rush42") | not_equal_string("rush42") | equal_ignore_case("rUSh42")
    let subs = text | contain("sh4") | not_contain("SH") | start_with("Ru") | not_start_with("ush") | end_with("42") | not_end_with("h4")
    let sizes = subs | not_empty | not_blank | ascii_only | length_equal(6) | length_greater_than(5) | length_less_than(7) | length_between(6, 6)
    digits_only(assert<str>(s, "042"))
    blank(assert<str>(s, "   "))
    if !t_eq_str(sizes.val, "Rush42") || !ab_end(s) { return 2009 }
    ab_test(s, "invalid digits")
    digits_only(assert<str>(s, "3a"))
    if ab_end(s) { return 2010 }
    ab_test(s, "strict length")
    length_less_than(assert<str>(s, "abc"), 3)
    if ab_end(s) { return 2011 }

    ab_test(s, "time")
    let elapsed = assert_elapsed(s, clock_ns() - 2500000)
    if elapsed.val < 2500 || !t_eq_str(elapsed.label, "elapsed_us") { return 2012 }
    let limit = assert<int>(s, 2000) | faster_than_us(2000) | faster_than_ms(2)
    if limit.val != 2000 || !ab_end(s) { return 2013 }
    ab_test(s, "over limit")
    faster_than_ms(assert<int>(s, 2001), 2)
    if ab_end(s) || s.passed != 4 || s.failed != 7 { return 2014 }
    return 0
}

fn test_sequence_prefix() -> int {
    mut s = ab_probe("prefix")
    let values = i64_buf[1,2,2,-9]
    let other = i64_buf[1,2,2,0]
    ab_test(s, "bounded")
    assert_i64_sequence_equal(s, values, other, 3, "same prefix")
    assert_i64_contain(s, values, 3, 2, "present")
    assert_i64_not_contain(s, values, 3, -9, "outside prefix")
    assert_i64_sorted_ascending(s, values, 3, "ascending")
    assert_i64_sorted_descending(s, i64_buf[3,2,2,1], 4, "descending")
    assert_i64_all_positive(s, values, 3, "positive")
    assert_i64_sum_equal(s, values, 3, 5, "sum")
    if !ab_end(s) { return 2101 }
    ab_test(s, "unequal tail")
    assert_i64_sequence_equal(s, values, other, 4, "mismatch")
    if ab_end(s) { return 2102 }
    ab_test(s, "negative tail")
    assert_i64_all_positive(s, values, 4, "negative")
    if ab_end(s) { return 2103 }
    ab_test(s, "out of order")
    assert_i64_sorted_ascending(s, values, 4, "unsorted")
    if ab_end(s) { return 2104 }
    ab_test(s, "sum includes tail")
    assert_i64_sum_equal(s, values, 4, 5, "wrong sum")
    if ab_end(s) { return 2105 }
    return 0
}

fn test_benchmark_samples() -> int {
    mut b = ab_bench_new("clamped", 0, 1)
    if b.iters != 1 || b.samples != 3 || len(b.sample_ns) != 3 { return 2201 }
    let large = ab_bench_new("large", 7, 200)
    if large.iters != 7 || large.samples != 100 || len(large.sample_ns) != 100 { return 2202 }
    let auto = ab_bench_auto("auto", 3, 4)
    if auto.iters != 300 || auto.samples < 3 || auto.samples > 100 { return 2203 }

    mut n = 0
    while ab_bench_next(b) {
        if b.idx != n || b.pause_t0 != 0 || b.paused_ns != 0 { return 2204 }
        ab_bench_pause(b)
        let t0 = b.pause_t0
        ab_bench_pause(b)
        if t0 <= 0 || b.pause_t0 != t0 { return 2205 }
        ab_bench_resume(b)
        let paused = b.paused_ns
        ab_bench_resume(b)
        if paused < 0 || b.pause_t0 != 0 || b.paused_ns != paused { return 2206 }
        if ab_black_box(n - 1) != n - 1 || ab_black_box_f64(-1.25) != -1.25 { return 2207 }
        n += 1
    }
    if n != 3 || b.idx != 3 { return 2208 }
    for i in 0..n { if b.sample_ns[i] < 0.0 { return 2209 } }
    return 0
}

fn test_runner_mode() -> int {
    mut r = ab_runner_silent("serial")
    ab_runner_parallel(r)
    if !ab_is_parallel(r.root) { return 2301 }
    ab_runner_serial(r)
    if ab_is_parallel(r.root) || !ab_is_serial(r.root) { return 2302 }
    ab_run(r, "different", (t: AbT) => {
        ab_t_str_eq(t, "test name", t.name, "different")
        ab_t_ne(t, "values", 2, 3)
        return 0
    })
    ab_run(r, "equal", (t: AbT) => {
        ab_t_ne(t, "values", 3, 3)
        return 0
    })
    if ab_runner_finish(r) != 1 || ab_runner_passed(r) != 1 || ab_runner_failed(r) != 1 { return 2303 }
    let key = "rush-airbug-unconfigured-fixture"
    if !t_eq_str(ab_container_host(key), "127.0.0.1") || ab_container_port(key) != 0 { return 2304 }
    if len(ab_container_addr(key)) != 0 || len(ab_container_id(key)) != 0 { return 2305 }
    return 0
}

// These events go to stdout, including BENCH even for a probe. A child
// process keeps them separate from the package's single numeric result.
fn emit_fixture_events() -> int {
    if !t_eq_str(io_env("AIRBUG_RUN_DIR"), ".") || len(io_env("AIRBUG_RUSH_BIN")) == 0 { return 2401 }
    mut s = ab_suite("wire")
    if ab_owner(s, "early") || ab_link(s, "", "empty") || ab_param(s, "", "empty") { return 2402 }
    ab_meta(s, "core", "math", "division", "minor")
    ab_tag(s, "fast")
    if !ab_test(s, "example") { return 2403 }
    if !ab_owner(s, "team") || !ab_layer(s, "unit") || !ab_description(s, "left|right") { return 2404 }
    if !ab_link(s, "doc", "intro") || !ab_issue(s, "BUG-1") || !ab_tms(s, "TC-7") { return 2405 }
    if !ab_param(s, "seed", "7") || !ab_log(s, "info", "log|entry") || !ab_metric(s, "latency", 2.125, "ms") { return 2406 }
    if ab_finish(s) != 0 || s.passed != 1 { return 2407 }

    mut r = ab_runner("worker")
    ab_runner_out_dir(r, "")
    ab_run(r, "inner", (t: AbT) => {
        ab_t_log(t, "debug", "custom|line")
        return 0
    })
    if ab_runner_finish(r) != 0 || ab_runner_passed(r) != 1 { return 2408 }
    let key = "cache-1"
    if !t_eq_str(ab_container_host(key), "local") || ab_container_port(key) != 5231 { return 2409 }
    if !t_eq_str(ab_container_addr(key), "local:5231") || !t_eq_str(ab_container_id(key), "fixture") { return 2410 }

    if !t_eq_str(ab_hub_url(), "local-hub") || !t_eq_str(ab_service_url(key), "primary") { return 2414 }
    if !t_eq_str(ab_conn_str(key), "test-db") { return 2415 }

    // Deterministic samples isolate quantiles and thresholds from the clock.
    mut p = ab_probe("stats")
    mut b = ab_bench_auto("sample", 1, 3)
    if b.samples != 5 { return 2411 }
    ab_bench_baseline(b)
    ab_bench_params(b, "size=8")
    ab_bench_category(b, "local")
    ab_bench_alloc(b, 16)
    b.sample_ns[0] = 12.0
    b.sample_ns[1] = 10.0
    b.sample_ns[2] = 1000.0
    b.sample_ns[3] = 11.0
    b.sample_ns[4] = 13.0
    if !ab_bench_finish(p, b, 10.0, 20.0) || p.cur_fail { return 2412 }
    if ab_bench_finish(p, b, 10.0, 19.0) || !_t_has(p.cur_fail_msg, "bench regression") { return 2413 }
    return 0
}

fn test_generated_source() -> int {
    mut s = ab_probe("codegen")
    let code = "let n = 7; n * 6"
    if !ab_codegen_check(s, "valid", code) || !ab_codegen_run(s, "value", code, "42") { return 2501 }
    if !ab_codegen_fail(s, "unknown", "unknown_airbug_member(5)", "error[E010]") { return 2502 }
    if ab_codegen_run(s, "wrong value", code, "43") || !_t_has(s.cur_fail_msg, "output missing 43") { return 2503 }
    if ab_codegen_fail(s, "valid input", code, "") || !_t_has(s.cur_fail_msg, "expected compile failure") { return 2504 }
    let path = ".airbug/snapshots/fixture.snap"
    if io_stat(path, 0) >= 0 { return 2505 }
    s.update_snaps = 1
    if !ab_codegen_snap(s, "fixture", code) || !t_eq_str(_t_read_file(path), code) { return 2506 }
    s.update_snaps = 0
    if !ab_snap(s, "fixture", code) || ab_snap(s, "fixture", "different") { return 2507 }
    if !t_eq_str(_t_read_file(path), code) { return 2508 }
    return 0
}

fn test_captured_events(rush: str, program: str) -> int {
    if !_ab_starts(rush, "/") || !_ab_starts(program, "/") { return 2601 }
    mut name = _ab_buf(80)
    _ab_add(name, "/tmp/rush_airbug_events_")
    _ab_int(name, io_now_ms())
    _ab_byte(name, 95)
    _ab_int(name, io_serial())
    let dir = _ab_str(name)
    if io_mkdir(dir) != 0 { return 2602 }
    let path = _ab_join_path(dir, "events")
    let fd = io_open(path, 2)
    if fd < 0 { io_rmdir(dir); return 2603 }
    mut cmd = _ab_buf(512)
    _ab_arg(cmd, "/usr/bin/env")
    _ab_arg(cmd, "-C")
    _ab_arg(cmd, dir)
    _ab_add(cmd, "AIRBUG_RUSH_BIN=")
    _ab_arg(cmd, rush)
    _ab_arg(cmd, "AIRBUG_RUN_DIR=.")
    _ab_arg(cmd, "AIRBUG_BENCH_RUNS=5")
    _ab_arg(cmd, "AIRBUG_BENCH_OUTLIERS=remove-upper")
    _ab_arg(cmd, "AIRBUG_CONTAINER_CACHE_1_HOST=local")
    _ab_arg(cmd, "AIRBUG_CONTAINER_CACHE_1_PORT=5231")
    _ab_arg(cmd, "AIRBUG_CONTAINER_CACHE_1_ID=fixture")
    _ab_arg(cmd, "RUSH_HUB_URL=local-hub")
    _ab_arg(cmd, "AIRBUG_HUB=fallback")
    _ab_arg(cmd, "SERVICES__CACHE_1__HTTP=primary")
    _ab_arg(cmd, "SERVICES__CACHE_1__HTTPS=secondary")
    _ab_arg(cmd, "CONNECTIONSTRINGS__CACHE_1=test-db")
    _ab_arg(cmd, "AIRBUG_CONTAINER_CACHE_1_ADDR=local:5231")
    if _ab_ends(program, ".r") {
        _ab_arg(cmd, rush)
        _ab_arg(cmd, "--io")
        _ab_arg(cmd, program)
        _ab_arg(cmd, "--")
    } else {
        _ab_arg(cmd, program)
    }
    _ab_arg(cmd, "--emit-events")
    let status = io_run(cmd.data, cmd.n, fd, fd)
    io_close(fd)
    let lines = _t_read_file(path)
    io_unlink(path)
    io_unlink(_ab_join_path(dir, ".airbug/snapshots/fixture.snap"))
    io_rmdir(_ab_join_path(dir, ".airbug/snapshots"))
    io_rmdir(_ab_join_path(dir, ".airbug"))
    if io_rmdir(dir) != 0 { return 2604 }
    if status != 0 || !_ab_ends(lines, io_string(u8_buf[10,48,10], 0, 3)) { return 2605 }
    if !_t_has(lines, "@@AIRBUG|TEST_START|wire|example|core|math|division|minor|fast") { return 2606 }
    if !_t_has(lines, "TESTOPS|wire|example|owner|team") || !_t_has(lines, "TESTOPS|wire|example|layer|unit") { return 2607 }
    if !_t_has(lines, "TESTOPS|wire|example|description|left right") || !_t_has(lines, "TESTOPS|wire|example|param|seed=7") { return 2608 }
    if !_t_has(lines, "link|doc:intro") || !_t_has(lines, "link|issue:BUG-1") || !_t_has(lines, "link|tms:TC-7") { return 2609 }
    if !_t_has(lines, "LOG|wire|example|info|") || !_t_has(lines, "|log entry") { return 2610 }
    if !_t_has(lines, "METRIC|wire|example|latency|2.125|ms|") || !_t_has(lines, "SUITE_END|wire|1|0|0") { return 2611 }
    if !_t_has(lines, "LOG|worker|inner|debug|") || !_t_has(lines, "|custom line") { return 2612 }
    if !_t_has(lines, "BENCH|stats|sample|12.000|10.000|13.000|11.500|") || !_t_has(lines, "|1|4|1|16|size=8|local") { return 2613 }
    return 0
}

// A loopback stub reads the complete payload before replying. No address
// from the environment participates in the request.
fn serve_local_ingest(listener: int, ok: int) -> int {
    let fd = io_net_accept(listener, 3000)
    if fd < 0 { return 0 }
    mut req = u8_buf(512)
    let payload = "@@AIRBUG|LOG|s|t|INFO|1|local"
    mut n = 0
    while n < 512 {
        let nr = io_net_read(fd, req, n, 512 - n, 1000)
        if nr <= 0 { break }
        n += nr
        let pos = u8_find(req, 0, n, payload)
        if pos >= 0 && n == pos + len(payload) + 1 && req[n-1] == 10 { break }
    }
    mut reply = _ab_buf(64)
    if ok { _ab_add(reply, "HTTP/1.1 204 No Content") } else { _ab_add(reply, "HTTP/1.1 503 Busy") }
    _ab_byte(reply, 13); _ab_byte(reply, 10)
    _ab_byte(reply, 13); _ab_byte(reply, 10)
    let sent = io_net_write(fd, reply.data, 0, reply.n, 1000)
    io_close(fd)
    if sent != reply.n || u8_find(req, 0, n, "POST /api/v1/ingest/airbug HTTP/1.1") != 0 { return 0 }
    if u8_find(req, 0, n, "Content-Length: 30") < 0 { return 0 }
    let pos = u8_find(req, 0, n, payload)
    return pos > 0 && pos + len(payload) + 1 == n && req[n-1] == 10
}

fn test_local_ingest(ok: int) -> int {
    let listener = io_listen("127.0.0.1", 0, 1)
    if listener < 0 { return 2701 }
    let port = io_socket(listener, 1)
    if port <= 0 { io_close(listener); return 2702 }
    let server = spawn serve_local_ingest(listener, ok)
    let accepted = ab_hub_push_line("127.0.0.1", port, "@@AIRBUG|LOG|s|t|INFO|1|local")
    let received = await server
    io_close(listener)
    if !received || accepted != ok { return 2703 }
    return 0
}

fn run_all() -> int {
    if io_argc() == 1 && t_eq_str(io_arg(0), "--emit-events") {
        let events = emit_fixture_events()
        if events != 0 { return events }
        let generated = test_generated_source()
        if generated != 0 { return generated }
        let success = test_local_ingest(1)
        if success != 0 { return success }
        return test_local_ingest(0)
    }
    if io_argc() == 3 && t_eq_str(io_arg(0), "--check-events") {
        let captured = test_captured_events(io_arg(1), io_arg(2))
        if captured != 0 { return captured }
    }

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

    mut rc = test_suite_contract()
    if rc != 0 { return rc }
    rc = test_property_replay()
    if rc != 0 { return rc }
    rc = test_ordered_mocks()
    if rc != 0 { return rc }
    rc = test_fluent_values()
    if rc != 0 { return rc }
    rc = test_sequence_prefix()
    if rc != 0 { return rc }
    rc = test_benchmark_samples()
    if rc != 0 { return rc }
    rc = test_runner_mode()
    if rc != 0 { return rc }
    rc = test_group_10_shared_setup()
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
