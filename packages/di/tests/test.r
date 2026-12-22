// Unit tests for di (Pure.DI) — returns 0 on success, non-zero unique code on failure.

fn t_di_buf_nl(s: str) -> u8_buf {
    let n = len(s)
    mut b = u8_buf(n + 8)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        if b[i] == 94 { b[i] = 10 }
        else if b[i] == 39 { b[i] = 34 }
        i += 1
    }
    return b
}

fn test_builder_api_and_emit() -> int {
    mut sp = di_spec_new(16, 32, 8)
    if di_set_composition(sp, "ShopApp") != 0 { return 101 }
    let _a = di_add_arg(sp, "cfg", "AppConfig", "")
    let b_pool = di_bind(sp, "PgPool", "PgPool", di_singleton(), di_flag_disposable() + di_flag_threadsafe(), "make_pool", "")
    let b_repo = di_bind(sp, "dyn Repo", "PgRepo", di_scoped(), di_flag_disposable(), "", "")
    let b_sms = di_bind(sp, "dyn Notifier", "SmsNotifier", di_transient(), di_flag_none(), "", "sms")
    let b_svc = di_bind(sp, "OrderSvc", "", di_transient(), di_flag_none(), "", "")

    // Add deps out of order to exercise linked-list storage per binding
    if di_bind_add_dep(sp, b_svc, "repo", "dyn Repo", "") < 0 { return 102 }
    if di_bind_add_dep(sp, b_pool, "cfg", "AppConfig", "") < 0 { return 103 }
    if di_bind_add_dep(sp, b_svc, "notifier", "dyn Notifier", "sms") < 0 { return 104 }
    if di_bind_add_dep(sp, b_repo, "pool", "PgPool", "") < 0 { return 105 }
    if di_add_root(sp, "pool", "PgPool", "", 0) < 0 { return 106 }
    if di_add_root(sp, "order_svc", "OrderSvc", "", 1) < 0 { return 107 }
    if b_sms < 0 { return 108 }

    if di_arg_count(sp) != 1 || di_binding_count(sp) != 4 || di_root_count(sp) != 2 { return 109 }
    if di_dep_count(sp) != 4 || sp.deps.target_kind[0] != di_target_none() { return 125 }
    if di_resolve(sp) != 0 { return 110 }
    if di_err(sp) != di_ok() || sp.deps.target_kind[0] != di_target_binding() { return 126 }
    if sp.deps.target_kind[1] != di_target_arg() { return 127 }

    mut inject = di_spec_new(4, 8, 4)
    for i in 0..8 {
        if di_add_inject(inject, "T", "cfg", "") != i { return 128 }
    }
    if di_add_inject(inject, "T", "cfg", "") != -di_err_cap() { return 129 }
    if di_err(inject) != di_err_cap() || di_err_idx(inject) != 8 || di_err_pos(inject) != 0 { return 130 }

    mut out = u8_buf(32768)
    let n = di_emit(sp, out, 32768)
    if n <= 0 { return 111 }

    if u8_find(out, 0, n, "struct ShopApp {") < 0 { return 112 }
    if u8_find(out, 0, n, "di_scope: Scope") < 0 { return 113 }
    if u8_find(out, 0, n, "di_scope_lock: atomic_i64") < 0 { return 114 }
    if u8_find(out, 0, n, "SyncGate") < 0 { return 115 }
    if u8_find(out, 0, n, "struct ShopAppScope {") < 0 { return 116 }
    if u8_find(out, 0, n, "pub fn ShopApp_new(mut cfg: AppConfig) -> ShopApp") < 0 { return 117 }
    if u8_find(out, 0, n, "pub fn ShopApp_close(mut comp: ShopApp) -> int") < 0 { return 118 }
    if u8_find(out, 0, n, "pub fn ShopApp_scope_new() -> ShopAppScope") < 0 { return 119 }
    if u8_find(out, 0, n, "pub fn ShopApp_scope_close(mut sc: ShopAppScope) -> int") < 0 { return 120 }
    if u8_find(out, 0, n, "pub fn ShopApp_pool(mut comp: ShopApp) -> PgPool") < 0 { return 121 }
    if u8_find(out, 0, n, "pub fn ShopApp_order_svc(mut comp: ShopApp, mut sc: ShopAppScope) -> OrderSvc") < 0 { return 122 }
    if u8_find(out, 0, n, "pub fn ShopApp_with_order_svc(mut comp: ShopApp, f: fn(OrderSvc) -> int) -> int") < 0 { return 125 }
    if u8_find(out, 0, n, "impl ShopApp {") < 0 { return 126 }
    if u8_find(out, 0, n, "fn with_order_svc(mut self, f: fn(OrderSvc) -> int) -> int") < 0 { return 127 }
    if u8_find(out, 0, n, "impl Disposable for ShopApp {") < 0 { return 128 }
    if u8_find(out, 0, n, "impl ShopAppScope {") < 0 { return 129 }
    if u8_find(out, 0, n, "impl Disposable for ShopAppScope {") < 0 { return 130 }
    if u8_find(out, 0, n, "scope_register(sc_ref,") < 0 { return 123 }

    // Mermaid diagram check
    let mn = di_emit_mermaid(sp, out, 32768)
    if mn <= 0 { return 131 }
    if u8_find(out, 0, mn, "graph TD") < 0 { return 132 }
    if u8_find(out, 0, mn, "classDef singleton") < 0 { return 133 }
    if u8_find(out, 0, mn, "arg_0([") < 0 || u8_find(out, 0, mn, "arg cfg: AppConfig") < 0 { return 134 }
    if u8_find(out, 0, mn, "PgPool (singleton, disposable, threadsafe)") < 0 { return 135 }
    if u8_find(out, 0, mn, "scoped_root order_svc: OrderSvc") < 0 { return 136 }
    if u8_find(out, 0, mn, "notifier [sms]") < 0 { return 137 }
    if u8_find_byte(out, 0, mn, 92) >= 0 { return 139 }

    // Overflow check
    mut tiny = u8_buf(32)
    if di_emit(sp, tiny, 32) != 0 - di_err_cap() { return 124 }
    if di_emit_mermaid(sp, tiny, 32) != 0 - di_err_cap() { return 138 }
    return 0
}

fn test_parser_autowiring_and_out_of_order() -> int {
    // Directives appear BEFORE struct/fn declarations and include dyn, tags, factories, impl blocks, strings
    let src = "// @di composition App^// @di arg cfg: AppConfig^// @di bind PgPool singleton, disposable, threadsafe via make_pg_pool^// @di bind dyn OrderRepo -> PgOrderRepo scoped disposable^// @di bind dyn Notifier -> EmailNotifier tag 'email'^// @di bind dyn Notifier -> SmsNotifier tag 'sms'^// @di bind OrderService^// @di inject OrderService.notifier tag 'sms'^// @di root pool_root: PgPool^// @di scoped_root order_root: OrderService^struct AppConfig { dsn: str, hits: atomic_i64 }^struct PgPool { dsn: str }^struct PgOrderRepo { pool: PgPool }^struct EmailNotifier {}^struct SmsNotifier {}^struct OrderService { repo: dyn OrderRepo, notifier: dyn Notifier }^impl OrderRepo for PgOrderRepo { fn ok(self) -> int { let s = '// @di bind Fake'; return 1 } }^pub fn make_pg_pool(cfg: AppConfig) -> PgPool { return PgPool { dsn: cfg.dsn } }^"
    let sb = t_di_buf_nl(src)
    mut sp = di_spec_new(32, 64, 16)
    if di_parse(sb, 0, len(src), sp) != 0 { return 201 }
    if di_binding_count(sp) != 5 { return 202 }
    if di_resolve(sp) != 0 { return 203 }

    mut out = u8_buf(32768)
    let n = di_emit(sp, out, 32768)
    if n <= 0 { return 204 }
    if u8_find(out, 0, n, "make_pg_pool(d0)") < 0 { return 205 }
    if u8_find(out, 0, n, "OrderService { repo: d0, notifier: d1 }") < 0 { return 206 }
    // SmsNotifier is binding index 3, so OrderService must call _App_resolve_3
    if u8_find(out, 0, n, "_App_resolve_3(comp)") < 0 { return 207 }
    // Make sure string inside impl didn't register a Fake binding
    if u8_find(out, 0, n, "Fake") >= 0 { return 208 }
    return 0
}

fn test_validation_errors() -> int {
    mut sp = di_spec_new(16, 32, 8)
    mut msg = u8_buf(256)

    // 1. Missing composition
    if di_resolve(sp) != di_err_missing_comp() { return 301 }
    let mn = di_format_error(sp, msg, 256)
    if mn <= 0 || u8_find(msg, 0, mn, "composition") < 0 { return 302 }

    // 2. Duplicate binding
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    di_bind(sp, "A", "A", di_transient(), 0, "", "")
    di_bind(sp, "A", "A", di_singleton(), 0, "", "")
    if di_resolve(sp) != di_err_duplicate_binding() { return 303 }

    // 3. Duplicate root
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    di_bind(sp, "A", "A", di_transient(), 0, "", "")
    di_add_root(sp, "r", "A", "", 0)
    di_add_root(sp, "r", "A", "", 0)
    if di_resolve(sp) != di_err_duplicate_root() { return 304 }

    // 4. Missing dependency includes missing contract & owner
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    let b0 = di_bind(sp, "A", "A", di_transient(), 0, "", "")
    di_bind_add_dep(sp, b0, "x", "Missing", "")
    if di_resolve(sp) != di_err_missing_dep() { return 305 }
    let mdn = di_format_error(sp, msg, 256)
    if u8_find(msg, 0, mdn, "Missing") < 0 || u8_find(msg, 0, mdn, "A") < 0 { return 318 }

    // 5. Ambiguous dependency (arg + binding share same type & tag)
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    di_add_arg(sp, "x", "int", "")
    di_bind(sp, "int", "int", di_transient(), 0, "", "")
    let ba = di_bind(sp, "A", "A", di_transient(), 0, "", "")
    di_bind_add_dep(sp, ba, "x", "int", "")
    if di_resolve(sp) != di_err_ambiguous() { return 306 }

    // 6. 2-node cycle: A -> B -> A
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    let c0 = di_bind(sp, "A", "A", di_transient(), 0, "", "")
    let c1 = di_bind(sp, "B", "B", di_transient(), 0, "", "")
    di_bind_add_dep(sp, c0, "b", "B", "")
    di_bind_add_dep(sp, c1, "a", "A", "")
    if di_resolve(sp) != di_err_cycle() { return 307 }
    let cn = di_format_error(sp, msg, 256)
    if u8_find(msg, 0, cn, "A -> B -> A") < 0 { return 308 }

    // 7. 3-node cycle: A -> B -> C -> A
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    let t0 = di_bind(sp, "A", "A", di_transient(), 0, "", "")
    let t1 = di_bind(sp, "B", "B", di_transient(), 0, "", "")
    let t2 = di_bind(sp, "C", "C", di_transient(), 0, "", "")
    di_bind_add_dep(sp, t0, "b", "B", "")
    di_bind_add_dep(sp, t1, "c", "C", "")
    di_bind_add_dep(sp, t2, "a", "A", "")
    if di_resolve(sp) != di_err_cycle() { return 309 }
    let c3n = di_format_error(sp, msg, 256)
    if u8_find(msg, 0, c3n, "A -> B -> C -> A") < 0 { return 319 }

    // 8. Direct captive dependency: singleton -> scoped
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    let cs = di_bind(sp, "S", "S", di_singleton(), 0, "", "")
    let _cr = di_bind(sp, "R", "R", di_scoped(), 0, "", "")
    di_bind_add_dep(sp, cs, "r", "R", "")
    if di_resolve(sp) != di_err_captive_dep() { return 310 }
    let kn = di_format_error(sp, msg, 256)
    if u8_find(msg, 0, kn, "S -> R") < 0 { return 311 }

    // 9. Transitive captive dependency: singleton -> transient -> scoped
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    let ks = di_bind(sp, "S", "S", di_singleton(), 0, "", "")
    let km = di_bind(sp, "M", "M", di_transient(), 0, "", "")
    let _kr = di_bind(sp, "R", "R", di_scoped(), 0, "", "")
    di_bind_add_dep(sp, ks, "m", "M", "")
    di_bind_add_dep(sp, km, "r", "R", "")
    if di_resolve(sp) != di_err_captive_dep() { return 312 }
    let k3n = di_format_error(sp, msg, 256)
    if u8_find(msg, 0, k3n, "S -> M -> R") < 0 { return 320 }

    // 10. Non-scoped root depending on scoped binding
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    di_bind(sp, "R", "R", di_scoped(), 0, "", "")
    di_add_root(sp, "bad_root", "R", "", 0)
    if di_resolve(sp) != di_err_scoped_in_root() { return 313 }

    // 11. Parser error: unknown factory
    let bad_fn_s = "// @di composition E^// @di bind A via no_such_fn^struct A { x: int }^"
    let bad_fn = t_di_buf_nl(bad_fn_s)
    if di_parse(bad_fn, 0, len(bad_fn_s), sp) != di_err_unknown_factory() { return 314 }

    // 12. Parser error: unknown impl struct
    let bad_st_s = "// @di composition E^// @di bind NoSuch^"
    let bad_st = t_di_buf_nl(bad_st_s)
    if di_parse(bad_st, 0, len(bad_st_s), sp) != di_err_unknown_impl() { return 315 }

    // 13. Parser error: bad option syntax
    let bad_opt_s = "// @di composition E^// @di bind A bogus^struct A { x: int }^"
    let bad_opt = t_di_buf_nl(bad_opt_s)
    if di_parse(bad_opt, 0, len(bad_opt_s), sp) != di_err_syntax() { return 316 }

    // 14. Disposable transient in non-scoped root rejected
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    di_bind(sp, "D", "D", di_transient(), di_flag_disposable(), "", "")
    di_add_root(sp, "bad", "D", "", 0)
    if di_resolve(sp) != di_err_scoped_in_root() { return 317 }

    return 0
}

fn test_autobind_extends_and_override() -> int {
    // Multi-level concrete auto-bind (OrderService -> Helper -> PgPool) + extends/override
    let src_s = "// @di composition App^// @di bind PgPool singleton^// @di bind dyn Repo -> PgRepo scoped^// @di scoped_root svc: OrderService^// @di composition TestApp extends App^// @di override dyn Repo -> FakeRepo^struct PgPool {}^struct PgRepo { pool: PgPool }^struct FakeRepo {}^struct Helper { pool: PgPool, repo: dyn Repo }^struct OrderService { helper: Helper }^"
    let sb = t_di_buf_nl(src_s)
    mut sp = di_spec_new(32, 64, 16)
    mut out = u8_buf(32768)

    // 1. Base App: auto-binds OrderService & Helper, resolves PgRepo
    if di_parse_named(sb, 0, len(src_s), "App", sp) != 0 { return 401 }
    if di_resolve(sp) != 0 { return 402 }
    if di_binding_count(sp) != 4 { return 403 }
    let na = di_emit(sp, out, 32768)
    if na <= 0 { return 404 }
    if u8_find(out, 0, na, "PgRepo { pool: d0 }") < 0 { return 405 }
    if u8_find(out, 0, na, "FakeRepo") >= 0 { return 406 }
    if u8_find(out, 0, na, "pub fn App_with_svc(") < 0 { return 407 }

    // 2. Derived TestApp: overrides dyn Repo -> FakeRepo, keeps PgPool singleton & auto-bound chain
    if di_parse_named(sb, 0, len(src_s), "TestApp", sp) != 0 { return 408 }
    if di_resolve(sp) != 0 { return 409 }
    let nt = di_emit(sp, out, 32768)
    if nt <= 0 { return 410 }
    if u8_find(out, 0, nt, "struct TestApp {") < 0 { return 411 }
    if u8_find(out, 0, nt, "FakeRepo {  }") < 0 { return 412 }
    if u8_find(out, 0, nt, "PgRepo") >= 0 { return 413 }

    // 3. Unknown override target via Builder API
    di_spec_reset(sp)
    di_set_composition(sp, "E")
    if di_override(sp, "Nope", "Nope", di_transient(), 0, "", "") != 0 - di_err_unknown_override() { return 414 }

    // 4. Unknown base composition in extends
    let bad_base_s = "// @di composition Child extends Ghost^struct A {}^"
    let bad_base = t_di_buf_nl(bad_base_s)
    if di_parse_named(bad_base, 0, len(bad_base_s), "Child", sp) != di_err_unknown_base() { return 415 }

    // 5. Override target missing via directive
    let bad_ov_s = "// @di composition App^// @di bind A^// @di override B -> A^struct A {}^"
    let bad_ov = t_di_buf_nl(bad_ov_s)
    if di_parse_named(bad_ov, 0, len(bad_ov_s), "App", sp) != di_err_unknown_override() { return 416 }

    // 6. Auto-bind fails cleanly on unbound dyn Trait
    let bad_dyn_s = "// @di composition App^// @di root svc: Svc^struct Svc { repo: dyn MissingRepo }^"
    let bad_dyn = t_di_buf_nl(bad_dyn_s)
    if di_parse(bad_dyn, 0, len(bad_dyn_s), sp) != 0 { return 417 }
    if di_resolve(sp) != di_err_missing_dep() { return 418 }
    return 0
}

fn run_tests() -> int {
    mut rc = test_builder_api_and_emit()
    if rc != 0 { return rc }
    rc = test_parser_autowiring_and_out_of_order()
    if rc != 0 { return rc }
    rc = test_validation_errors()
    if rc != 0 { return rc }
    rc = test_autobind_extends_and_override()
    if rc != 0 { return rc }
    return 0
}

run_tests()
