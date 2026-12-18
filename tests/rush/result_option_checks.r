use result

fn find_positive(x: int) -> Option<int> {
    if x <= 0 { return Option<int>.None }
    return Option<int>.Some(x * 3)
}

fn chain_opt(x: int) -> Option<int> {
    let a = find_positive(x)?
    let b = find_positive(a)?
    return Option<int>.Some(b + 1)
}

fn parse_step(x: int) -> Result<int, str> {
    if x < 0 { return Result<int, str>.Err("negative") }
    if x > 100 { return Result<int, str>.Err("too_big") }
    return Result<int, str>.Ok(x + 10)
}

fn scale_step(x: int) -> Result<int, str> {
    if x == 50 { return Result<int, str>.Err("forbidden_50") }
    return Result<int, str>.Ok(x * 2)
}

fn pipe_res(x: int) -> Result<int, str> {
    let v = x | parse_step()? | scale_step()?
    return Result<int, str>.Ok(v)
}

struct PipeItem { n: int }
impl PipeItem {
    fn weight(self) -> int { return self.n }
}

fn bump_one(x: int) -> int { return x + 1 }

fn sum_try(a: int, b: int) -> Result<int, str> {
    let total = parse_step(a)? + parse_step(b)?
    return Result<int, str>.Ok(total)
}

struct DbError { url: str, msg: str }
struct HttpError { status: int, msg: str }

impl Error for DbError {
    fn kind(self) -> str { return "db" }
    fn message(self) -> str { return self.msg }
}

impl Error for HttpError {
    fn kind(self) -> str { return "http" }
    fn message(self) -> str { return self.msg }
    fn code(self) -> int { return self.status }
}

fn call_service(mode: int) -> Result<int, dyn Error> {
    if mode == 1 {
        return Result<int, dyn Error>.Err(dyn Error(DbError { url: "pg://prod:5432", msg: "timeout" }))
    }
    if mode == 2 {
        return Result<int, dyn Error>.Err(dyn Error(HttpError { status: 499, msg: "client closed" }))
    }
    return Result<int, dyn Error>.Ok(200)
}

fn wrap_service(mode: int) -> Result<int, dyn Error> {
    let v = call_service(mode)?
    return Result<int, dyn Error>.Ok(v + 1)
}

fn run_tests() -> int {
    // 1. Option<int>
    let o_ok = chain_opt(4)
    let o_bad = chain_opt(-2)
    if o_ok.is_some() != 1 || o_ok.is_none() != 0 { return 1 }
    if o_bad.is_some() != 0 || o_bad.is_none() != 1 { return 2 }
    if o_ok.unwrap() != 37 || o_ok.expect("bad") != 37 { return 3 }
    if o_bad.unwrap_or(99) != 99 { return 4 }

    // 2. Option<str>
    let os = Option<str>.Some("rush")
    let on = Option<str>.None
    if !str_eq(os.expect("missing"), "rush") { return 5 }
    if !str_eq(on.unwrap_or("fallback"), "fallback") { return 6 }

    // 3. Result<int, str> + `|` + `?`
    let r1 = pipe_res(5)
    let r2 = pipe_res(-3)
    let r3 = pipe_res(40)
    if r1.is_ok() != 1 || r1.is_err() != 0 { return 7 }
    if r1.unwrap() != 30 || r1.unwrap_or(0) != 30 { return 8 }
    if !str_eq(r1.unwrap_err_or("none"), "none") { return 9 }

    if r2.is_err() != 1 || r2.unwrap_or(555) != 555 { return 10 }
    if !str_eq(r2.unwrap_err(), "negative") { return 11 }
    if !str_eq(r3.expect_err("expected err"), "forbidden_50") { return 12 }

    // 4. Result<str, int>
    let rs = Result<str, int>.Ok("valid")
    let re = Result<str, int>.Err(404)
    if !str_eq(rs.unwrap(), "valid") { return 13 }
    if !str_eq(re.unwrap_or("err"), "err") || re.unwrap_err() != 404 { return 14 }

    // 5. trait Error + `is` + `as` + `as?`
    let svc_ok = wrap_service(0)
    match svc_ok {
        Result.Ok(v) => { if v != 201 { return 15 } },
        Result.Err(_) => { return 16 }
    }

    let svc_db = wrap_service(1)
    match svc_db {
        Result.Ok(_) => { return 17 },
        Result.Err(err) => {
            if !(err is DbError) || (err is HttpError) { return 18 }
            if err.code() != 0 || !str_eq(err.kind(), "db") { return 19 }
            if err is DbError {
                let db = err as DbError
                if !str_eq(db.url, "pg://prod:5432") || db.code() != 0 { return 20 }
            } else {
                return 21
            }
            match err as? DbError {
                Option.Some(db) => {
                    if !str_eq(db.url, "pg://prod:5432") { return 22 }
                },
                Option.None => { return 23 }
            }
            match err as? HttpError {
                Option.Some(_) => { return 24 },
                Option.None => {}
            }
        }
    }

    let svc_http = wrap_service(2)
    match svc_http {
        Result.Ok(_) => { return 25 },
        Result.Err(err) => {
            if !(err is HttpError) || (err is DbError) { return 26 }
            if err.code() != 499 || !str_eq(err.kind(), "http") { return 27 }
            let http = err as HttpError
            if http.status != 499 || http.code() != 499 { return 28 }
            if (err as HttpError).status != 499 { return 29 }
            match err as? HttpError {
                Option.Some(h) => {
                    if h.status != 499 { return 30 }
                },
                Option.None => { return 31 }
            }
        }
    }

    // 6. Pattern matching with `is Type var` (top-level `match`, nested `match`, and `if let`)
    let raw_db = dyn Error(DbError { url: "pg://replica:5432", msg: "down" })
    let pm_top = match raw_db {
        is HttpError _ => 0,
        is DbError db => {
            if !str_eq(db.url, "pg://replica:5432") || db.code() != 0 { return 32 }
            11
        },
        _ => 0
    }
    if pm_top != 11 { return 33 }

    let pm_nested_db = match wrap_service(1) {
        Result.Ok(_) => 0,
        Result.Err(is HttpError _) => 0,
        Result.Err(is DbError db) => {
            if !str_eq(db.url, "pg://prod:5432") { return 34 }
            22
        },
        Result.Err(_) => 0
    }
    if pm_nested_db != 22 { return 35 }

    let pm_nested_http = match wrap_service(2) {
        Result.Ok(_) => 0,
        Result.Err(is DbError _) => 0,
        Result.Err(is HttpError http) => http.status,
        Result.Err(other) => other.code()
    }
    if pm_nested_http != 499 { return 36 }

    let mut matched_if_let = 0
    if let is DbError db = raw_db {
        if str_eq(db.url, "pg://replica:5432") {
            matched_if_let = 1
        }
    }
    if matched_if_let != 1 { return 37 }

    let mut matched_nested_if_let = 0
    if let Result.Err(is HttpError http) = svc_http {
        if http.status == 499 {
            matched_nested_if_let = 1
        }
    }
    if matched_nested_if_let != 1 { return 38 }

    // 7. F#-style pipe precedence (`|` below arithmetic, `.` and `?` above arithmetic)
    let p_arith = 5 + 3 * 2 | scale_step()
    if p_arith.unwrap_or(0) != 22 { return 39 }

    let it1 = PipeItem { n: 4 }
    let it2 = PipeItem { n: 3 }
    let p_combo = it1.weight() + it2.weight() * 2 | bump_one() | scale_step()
    if p_combo.unwrap_or(0) != 22 { return 40 }

    let p_try = sum_try(5, 10)
    if p_try.unwrap_or(0) != 35 { return 41 }

    return 1337
}

run_tests()
