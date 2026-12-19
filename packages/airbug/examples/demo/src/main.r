// Runnable demo showcasing airbug groups, hooks, parallelism attributes,
// resource semaphores, Allure/TestOps metadata, and .tests/*.json reports.
//
// Run from repo root:
//   ./build/rush pkg --manifest-dir packages/airbug/examples/demo run
// View in Rush Hub:
//   ./build/rush hub 8790

fn demo_eq_str(a: str, b: str) -> int {
    let n = len(a)
    if n != len(b) { return 0 }
    if n == 0 { return 1 }
    mut buf = u8_buf(n + 2)
    u8_write_str(buf, 0, a)
    return u8_eq(buf, 0, n, b)
}

fn demo_default_jobs(mut r: AbRunner) -> int {
    if len(io_env("RUSH_TEST_JOBS")) == 0 && len(io_env("AIRBUG_JOBS")) == 0 {
        ab_runner_jobs(r, 4)
    }
    return 0
}

fn demo_print_line(s: str) -> int {
    mut b = u8_buf(len(s) + 4)
    mut p = u8_write_str(b, 0, s)
    b[p] = 10
    p += 1
    io_write(1, b, 0, p)
    return 0
}

fn demo_print_summary(suite: str, passed: int, failed: int, skipped: int, report: str) -> int {
    mut b = u8_buf(256)
    mut p = u8_write_str(b, 0, "[demo] suite=")
    p += u8_write_str(b, p, suite)
    p += u8_write_str(b, p, " pass=")
    p += u8_write_int(b, p, passed)
    p += u8_write_str(b, p, " fail=")
    p += u8_write_int(b, p, failed)
    p += u8_write_str(b, p, " skip=")
    p += u8_write_int(b, p, skipped)
    if len(report) > 0 {
        p += u8_write_str(b, p, " report=")
        p += u8_write_str(b, p, report)
    }
    b[p] = 10
    p += 1
    io_write(1, b, 0, p)
    return 0
}

fn demo_run_orders(all_pass: int) -> int {
    let suite_setups = atomic_i64(0)
    let suite_teardowns = atomic_i64(0)
    let db_ready = atomic_i64(0)
    let db_setup_cnt = atomic_i64(0)
    let db_teardown_cnt = atomic_i64(0)
    let tx_opened = atomic_i64(0)
    let tx_rolled_back = atomic_i64(0)
    let gateway_sem = ab_sem(1)

    mut r = ab_runner("orders")
    demo_default_jobs(r)

    ab_t_meta(r.root, "Checkout", "Order Service", "Core flows", "normal")
    ab_t_description(r.root, "Core order calculation, repository CRUD, and payment processing test suite.")
    ab_t_owner(r.root, "@orders-team")
    ab_t_layer(r.root, "unit")

    ab_runner_before_all(r, () => {
        suite_setups.add(1)
        return 0
    })
    ab_runner_after_all(r, () => {
        suite_teardowns.add(1)
        return 0
    })

    // 3 fast unit tests
    ab_run(r, "calc_subtotal", (t: AbT) => {
        ab_t_description(t, "Sums three line-item amounts and asserts the exact subtotal in cents.")
        ab_t_tag(t, "smoke")
        ab_t_tms(t, "ORD-001")
        ab_t_param(t, "items", "3")
        ab_t_step(t, "sum line items")
        io_sleep(4)
        ab_t_eq(t, "subtotal_cents", 1200 + 2500 + 1290, 4990)
        return 0
    })

    ab_run(r, "apply_promo_code", (t: AbT) => {
        ab_t_tag(t, "promo")
        ab_t_tms(t, "ORD-002")
        ab_t_param(t, "code", "SAVE10")
        ab_t_step(t, "apply 10% discount")
        io_sleep(6)
        ab_t_eq(t, "discounted_cents", 4990 - 499, 4491)
        return 0
    })

    ab_run(r, "validate_currency", (t: AbT) => {
        ab_t_tag(t, "smoke")
        ab_t_tms(t, "ORD-003")
        ab_t_param(t, "currency", "USD")
        ab_t_step(t, "check ISO 4217 code")
        io_sleep(5)
        ab_t_str_eq(t, "currency", "USD", "USD")
        return 0
    })

    // 1 skipped test
    ab_run(r, "legacy_xml_export", (t: AbT) => {
        ab_t_description(t, "Legacy v1 XML invoice export retained for reference while disabled.")
        ab_t_tag(t, "legacy")
        ab_t_skip(t, "deprecated v1 XML format disabled")
        return 0
    })

    // Named parallel group with concurrency limit 2 and scoped hooks
    let db = ab_group(r, "with_db")
    ab_parallel_limit(db, 2)
    ab_t_meta(db, "Checkout", "Order Repository", "CRUD lifecycle", "critical")
    ab_t_description(db, "Parallel DB CRUD tests (limit 2) wrapped in shared before_all/after_all and per-test tx rollback.")
    ab_t_owner(db, "@data-team")
    ab_t_layer(db, "integration")
    ab_t_tag(db, "db")

    ab_before_all(db, () => {
        db_setup_cnt.add(1)
        db_ready.store(1)
        return 0
    })
    ab_after_all(db, () => {
        db_ready.store(0)
        db_teardown_cnt.add(1)
        return 0
    })
    ab_before_each(db, (t: AbT) => {
        tx_opened.add(1)
        ab_t_step(t, "begin tx")
        return 0
    })
    ab_after_each(db, (t: AbT) => {
        tx_rolled_back.add(1)
        ab_t_step(t, "rollback tx")
        return 0
    })

    ab_sub(db, "insert", (t: AbT) => {
        ab_t_param(t, "table", "orders")
        ab_t_tms(t, "ORD-101")
        ab_t_attach(t, "sql", "INSERT INTO orders VALUES (101, 4990)")
        ab_cleanup(t, () => {
            ab_t_step(t, "release temp statement")
            return 0
        })
        ab_t_step(t, "insert row")
        ab_t_eq(t, "db_ready", db_ready.load(), 1)
        io_sleep(20)
        ab_t_ok(t, "inserted_id_positive", 101 > 0)
        return 0
    })

    ab_sub(db, "update", (t: AbT) => {
        ab_t_param(t, "status", "paid")
        ab_t_tms(t, "ORD-102")
        ab_t_step(t, "update order status")
        ab_t_eq(t, "db_ready", db_ready.load(), 1)
        io_sleep(25)
        ab_t_str_eq(t, "status", "paid", "paid")
        return 0
    })

    ab_sub(db, "delete", (t: AbT) => {
        ab_t_param(t, "soft_delete", "true")
        ab_t_tms(t, "ORD-103")
        ab_t_step(t, "mark deleted_at")
        ab_t_eq(t, "db_ready", db_ready.load(), 1)
        io_sleep(18)
        ab_t_ok(t, "deleted_flag", 1)
        return 0
    })

    // Named serial group guarded by a shared resource semaphore
    let pay = ab_group(r, "payments")
    ab_serial(pay)
    ab_t_meta(pay, "Checkout", "Payments", "Card processing", "blocker")
    ab_t_description(pay, "Sequential card gateway tests guarded by a single-slot resource semaphore.")
    ab_t_owner(pay, "@billing-team")
    ab_t_layer(pay, "api")
    ab_t_tag(pay, "payments")

    ab_sub(pay, "authorize_card", (t: AbT) => {
        ab_acquire(t, gateway_sem)
        ab_t_param(t, "provider", "stripe")
        ab_t_tms(t, "PAY-201")
        ab_t_step(t, "send auth request")
        io_sleep(12)
        ab_t_step(t, "verify auth token")
        ab_t_eq(t, "http_status", 200, 200)
        return 0
    })

    ab_sub(pay, "capture_payment", (t: AbT) => {
        ab_acquire(t, gateway_sem)
        ab_t_param(t, "amount_cents", "4990")
        ab_t_tms(t, "PAY-202")
        ab_t_attach(t, "receipt", "txn_9f82a1 status=captured amount=4990")
        ab_t_step(t, "capture authorized funds")
        io_sleep(14)
        ab_t_eq(t, "http_status", 200, 200)
        return 0
    })

    ab_sub(pay, "refund_expired_card", (t: AbT) => {
        ab_t_description(t, "Simulates refunding an expired card (HTTP 402 vs 200) to showcase Allure Defects and issue links.")
        ab_acquire(t, gateway_sem)
        ab_t_param(t, "card_exp", "2023-01")
        ab_t_tms(t, "PAY-203")
        ab_t_issue(t, "PAY-402")
        ab_t_step(t, "submit refund to gateway")
        io_sleep(10)
        if all_pass != 0 {
            ab_t_step(t, "fallback to store credit")
            ab_t_eq(t, "http_status", 200, 200)
        } else {
            ab_t_attach(t, "gateway_response", "402 card_expired: original auth window closed")
            ab_t_eq(t, "http_status", 402, 200)
        }
        return 0
    })

    ab_runner_finish(r)
    demo_print_summary("orders", ab_runner_passed(r), ab_runner_failed(r), ab_runner_skipped(r), ab_runner_report_path(r))
    mut hb = u8_buf(192)
    mut hp = u8_write_str(hb, 0, "[demo] hooks suite=")
    hp += u8_write_int(hb, hp, suite_setups.load())
    hp += u8_write_str(hb, hp, "/")
    hp += u8_write_int(hb, hp, suite_teardowns.load())
    hp += u8_write_str(hb, hp, " db_all=")
    hp += u8_write_int(hb, hp, db_setup_cnt.load())
    hp += u8_write_str(hb, hp, "/")
    hp += u8_write_int(hb, hp, db_teardown_cnt.load())
    hp += u8_write_str(hb, hp, " db_each=")
    hp += u8_write_int(hb, hp, tx_opened.load())
    hp += u8_write_str(hb, hp, "/")
    hp += u8_write_int(hb, hp, tx_rolled_back.load())
    hb[hp] = 10
    hp += 1
    io_write(1, hb, 0, hp)
    return 0
}

fn demo_run_auth() -> int {
    mut ra = ab_runner("auth")
    demo_default_jobs(ra)

    let tok = ab_group(ra, "tokens")
    ab_parallel(tok)
    ab_t_meta(tok, "Identity", "JWT", "Token rotation", "critical")
    ab_t_description(tok, "Parallel JWT issuance, refresh rotation, and global session revocation checks.")
    ab_t_owner(tok, "@security-team")
    ab_t_layer(tok, "api")
    ab_t_tag(tok, "security")

    ab_sub(tok, "issue_access_token", (t: AbT) => {
        ab_t_param(t, "alg", "EdDSA")
        ab_t_tms(t, "AUTH-101")
        ab_t_step(t, "sign JWT payload")
        io_sleep(10)
        ab_t_step(t, "verify exp claim")
        ab_t_eq(t, "ttl_sec", 900, 900)
        return 0
    })

    ab_sub(tok, "refresh_rotation", (t: AbT) => {
        ab_t_param(t, "rotate", "true")
        ab_t_tms(t, "AUTH-102")
        ab_t_step(t, "exchange refresh token")
        io_sleep(15)
        ab_t_step(t, "invalidate previous jti")
        ab_t_ok(t, "old_jti_revoked", 1)
        return 0
    })

    ab_sub(tok, "revoke_session", (t: AbT) => {
        ab_t_param(t, "scope", "global")
        ab_t_tms(t, "AUTH-103")
        ab_t_step(t, "purge session cache")
        io_sleep(12)
        ab_t_eq(t, "active_sessions", 0, 0)
        return 0
    })

    ab_runner_finish(ra)
    demo_print_summary("auth", ab_runner_passed(ra), ab_runner_failed(ra), ab_runner_skipped(ra), ab_runner_report_path(ra))
    return 0
}

fn demo_main() -> int {
    let all_pass = demo_eq_str(io_env("DEMO_ALL_PASS"), "1")
    demo_run_orders(all_pass)
    demo_run_auth()
    demo_print_line("[demo] done. Inspect .tests/ or start Hub: ./build/rush hub 8790")
    return 0
}

demo_main()
