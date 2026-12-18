// Pure-Rush `?` try-operator test with Result/Option DU and `|` pipes (returns 1337 on pass)
enum Res {
    Ok(int),
    Err(int)
}

enum Opt {
    None,
    Some(int)
}

fn check_pos(x) {
    if x < 0 { return Res.Err(100) }
    return Res.Ok(x + 1)
}

fn double_ok(x) {
    if x > 50 { return Res.Err(200) }
    return Res.Ok(x * 2)
}

fn pipeline_ok(x) {
    let v = x | check_pos()? | double_ok()? | check_pos()?
    return Res.Ok(v)
}

fn pipeline_ret(x) {
    return x | check_pos()? | double_ok()
}

fn unwrap_or(r, fallback) {
    return match r {
        Res.Ok(v) => v,
        Res.Err(e) => fallback + e
    }
}

fn half(x) {
    if x % 2 != 0 { return Opt.None }
    return Opt.Some(x / 2)
}

fn quarter(x) {
    let a = half(x)?
    let b = half(a)?
    return Opt.Some(b)
}

let r1 = unwrap_or(pipeline_ok(10), 0)
let r2 = unwrap_or(pipeline_ok(-5), 1000)
let r3 = unwrap_or(pipeline_ok(60), 1000)
let r4 = unwrap_or(pipeline_ret(5), 0)
let r5 = unwrap_or(pipeline_ret(-1), 1000)
let o1 = match quarter(40) { Opt.Some(v) => v, Opt.None => -1 }
let o2 = match quarter(10) { Opt.Some(v) => v, Opt.None => -1 }

if (r1 + r2 + r3 + r4 + r5 == 3435) && (o1 == 10) && (o2 == -1) { 1337 } else { 0 }
