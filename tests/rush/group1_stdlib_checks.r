use math
use collections
use json
use result

// Group 1 stdlib checks (#260-#265). Returns 1337 on success.

fn test_result_combinators() -> int {
    let s1 = Option.Some(42)
    let n1: Option<int> = Option.None
    let r1 = opt_ok_or(s1, "miss")
    let r2 = opt_ok_or(n1, "miss")
    if r1.is_ok() != 1 || r1.unwrap() != 42 { return 1 }
    if r2.is_err() != 1 || r2.unwrap_err() != "miss" { return 2 }

    if res_ok(r1).unwrap_or(-1) != 42 { return 3 }
    if res_ok(r2).is_none() != 1 { return 4 }
    if res_err(r1).is_none() != 1 { return 5 }
    if res_err(r2).unwrap_or("") != "miss" { return 6 }

    if opt_or(n1, Option.Some(7)).unwrap() != 7 { return 7 }
    if opt_or(s1, Option.Some(7)).unwrap() != 42 { return 8 }
    let r_ok99: Result<int, str> = Result.Ok(99)
    if res_or(r2, r_ok99).unwrap() != 99 { return 9 }
    if res_or(r1, r_ok99).unwrap() != 42 { return 10 }
    if opt_and(s1, Option.Some("ok")).unwrap() != "ok" { return 11 }
    if opt_and(n1, Option.Some("ok")).is_none() != 1 { return 12 }
    let r_yes: Result<str, str> = Result.Ok("yes")
    if res_and(r1, r_yes).unwrap() != "yes" { return 13 }
    if res_and(r2, r_yes).is_err() != 1 { return 14 }
    return 0
}

fn test_string_utils() -> int {
    if str_equals("abc", "abc") != 1 || str_equals("abc", "abd") != 0 { return 20 }
    if str_starts_with("rush-lang", "rush") != 1 || str_starts_with("rush", "rust") != 0 { return 21 }
    if str_ends_with("rush-lang", "lang") != 1 || str_ends_with("rush", "long") != 0 { return 22 }
    if str_index_of("ababa", "ba") != 1 || str_last_index_of("ababa", "ba") != 3 { return 23 }
    if str_index_of("abc", "z") != -1 || str_contains("hello", "ell") != 1 { return 24 }
    if str_trim_start("   hi  ") != "hi  " { return 25 }
    if str_trim_end("   hi  ") != "   hi" { return 26 }
    if str_trim("   hi  ") != "hi" { return 27 }
    if str_trim("   ") != "" { return 28 }
    if str_to_lower_ascii("RuSh_01!") != "rush_01!" { return 29 }
    if str_to_upper_ascii("RuSh_01!") != "RUSH_01!" { return 30 }
    if str_repeat("ab", 3) != "ababab" || str_repeat("ab", 0) != "" { return 31 }

    mut ok = i64_buf(1)
    if str_parse_int("0", ok) != 0 || ok[0] != 1 { return 32 }
    if str_parse_int("+12345", ok) != 12345 || ok[0] != 1 { return 33 }
    if str_parse_int("-98765", ok) != -98765 || ok[0] != 1 { return 34 }
    let min_i64 = -9223372036854775807 - 1
    if str_parse_int("-9223372036854775808", ok) != min_i64 || ok[0] != 1 { return 35 }
    let _bad1 = str_parse_int("9223372036854775808", ok)
    if ok[0] != 0 { return 36 }
    let _bad2 = str_parse_int("12x", ok)
    if ok[0] != 0 { return 37 }
    let _bad3 = str_parse_int("", ok)
    if ok[0] != 0 { return 38 }
    return 0
}

fn test_bitset_ringbuf() -> int {
    mut bs = bitset_new(200)
    if bitset_count(bs) != 0 { return 40 }
    if bitset_set(bs, 0) != 1 || bitset_set(bs, 63) != 1 || bitset_set(bs, 199) != 1 { return 41 }
    if bitset_set(bs, 200) != 0 || bitset_set(bs, -1) != 0 { return 42 }
    if bitset_test(bs, 0) != 1 || bitset_test(bs, 63) != 1 || bitset_test(bs, 199) != 1 { return 43 }
    if bitset_test(bs, 64) != 0 || bitset_count(bs) != 3 { return 44 }
    bitset_clear(bs, 63)
    if bitset_test(bs, 63) != 0 || bitset_count(bs) != 2 { return 45 }
    bitset_clear_all(bs)
    if bitset_count(bs) != 0 { return 46 }

    mut rb = ring_buf_new(3)
    if ring_buf_is_empty(rb) != 1 || ring_buf_cap(rb) != 3 { return 50 }
    if ring_buf_push(rb, 10) != 1 || ring_buf_push(rb, 20) != 1 || ring_buf_push(rb, 30) != 1 { return 51 }
    if ring_buf_is_full(rb) != 1 || ring_buf_push(rb, 40) != 0 { return 52 }
    if ring_buf_peek(rb, -1) != 10 || ring_buf_pop(rb, -1) != 10 { return 53 }
    if ring_buf_push(rb, 40) != 1 { return 54 }
    if ring_buf_pop(rb, -1) != 20 || ring_buf_pop(rb, -1) != 30 || ring_buf_pop(rb, -1) != 40 { return 55 }
    if ring_buf_pop(rb, -99) != -99 || ring_buf_len(rb) != 0 { return 56 }
    ring_buf_push(rb, 7)
    ring_buf_clear(rb)
    if ring_buf_is_empty(rb) != 1 { return 57 }
    return 0
}

fn test_sort_and_search() -> int {
    mut a = i64_buf[5, -3, 9, 1, 5, 0, -3, 42, 1]
    i64_sort(a, 9)
    if i64_is_sorted(a, 9) != 1 { return 60 }
    if a[0] != -3 || a[1] != -3 || a[8] != 42 { return 61 }
    if i64_lower_bound(a, 9, 5) != 5 || i64_upper_bound(a, 9, 5) != 7 { return 62 }
    if i64_binary_search(a, 9, 9) != 7 || i64_binary_search(a, 9, 100) != -1 { return 63 }
    let u = i64_dedup_sorted(a, 9)
    if u != 6 || a[0] != -3 || a[1] != 0 || a[5] != 42 { return 64 }

    mut fa = f64_buf[3.5, -1.25, 2.0, 0.0, 9.75]
    f64_sort(fa, 5)
    if f64_is_sorted(fa, 5) != 1 { return 65 }
    if f64_binary_search(fa, 5, 2.0) != 2 || f64_binary_search(fa, 5, 4.0) != -1 { return 66 }
    return 0
}

fn tq(s: str) -> str {
    let n = len(s)
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        if b[i] == 39 { b[i] = 34 }
        i += 1
    }
    return str_from_u8(b, 0, n)
}

fn test_json_and_math_helpers() -> int {
    if json_null() != "null" { return 70 }
    if json_kv_bool("ok", 1) != tq("'ok':true") { return 71 }
    if json_kv_null("err") != tq("'err':null") { return 72 }
    let doc = tq("{'ok':true,'no':false,'n':7}")
    if json_get_bool(doc, "ok") != 1 || json_get_bool(doc, "no") != 0 || json_get_bool(doc, "x") != -1 { return 73 }
    if json_get_int_or(doc, "n", -1) != 7 || json_get_int_or(doc, "miss", -1) != -1 { return 74 }
    if json_get_str_or(doc, "miss", "def") != "def" { return 75 }

    if min_i64(3, -2) != -2 || max_i64(3, -2) != 3 { return 80 }
    if abs_i64(-15) != 15 || clamp_i64(20, 0, 10) != 10 { return 81 }
    if gcd(54, 24) != 6 || lcm(12, 18) != 36 || lcm(0, 5) != 0 { return 82 }
    if is_pow2(64) != 1 || is_pow2(63) != 0 || is_pow2(0) != 0 { return 83 }
    if next_pow2(1) != 1 || next_pow2(5) != 8 || next_pow2(16) != 16 { return 84 }
    if approx_eq(inverse_lerp(10.0, 20.0, 15.0), 0.5, 1e-9) != 1 { return 85 }
    if approx_eq(smoothstep(0.0, 1.0, 0.5), 0.5, 1e-9) != 1 { return 86 }
    let nan = 0.0 / 0.0
    let inf = 1.0 / 0.0
    if is_nan(nan) != 1 || is_nan(1.0) != 0 { return 87 }
    if is_inf(inf) != 1 || is_inf(nan) != 0 || is_inf(1.0) != 0 { return 88 }
    return 0
}

fn run_all() -> int {
    mut rc = test_result_combinators()
    if rc != 0 { return rc }
    rc = test_string_utils()
    if rc != 0 { return rc }
    rc = test_bitset_ringbuf()
    if rc != 0 { return rc }
    rc = test_sort_and_search()
    if rc != 0 { return rc }
    rc = test_json_and_math_helpers()
    if rc != 0 { return rc }
    return 1337
}

run_all()
