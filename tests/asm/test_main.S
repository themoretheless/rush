// Rush Pure ARM64 ASM Test Suite (8/8 suites, 0 C files)

#include "defs.inc"

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_hdr:        .asciz "=== Rush Pure-ASM Test Suite (12/12) ===\n"
.Ls_pass:       .asciz "PASS\n"
.Ls_fail:       .asciz "FAIL\n"
.Ls_summary:    .asciz "=== Summary: "
.Ls_slash8:     .asciz "/12 passed ===\n"

.Ls_t1:         .asciz "[1/12] ISA & multi-core pool ............ "
.Ls_t2:         .asciz "[2/12] Hardware CRC32 & NEON SIMD ....... "
.Ls_t3:         .asciz "[3/12] LSE Chase-Lev 10k work-stealing .. "
.Ls_t4:         .asciz "[4/12] LSE Vyukov MPMC 4P/4C channel .... "
.Ls_t5:         .asciz "[5/12] Sync JIT (FMA, loops, fib(20)) ... "
.Ls_t6:         .asciz "[6/12] Multi-core async/spawn/par_fib ... "
.Ls_t7:         .asciz "[7/12] Multi-core par_sum/count/par_for . "
.Ls_t8:         .asciz "[8/12] End-to-end spawn+chan script ..... "
.Ls_t9:         .asciz "[9/12] Typed buffers fill/copy/compound . "
.Ls_t10:        .asciz "[10/12] Strings, u8_find/eq/CRC32/memchr  "
.Ls_t11:        .asciz "[11/12] Struct ptrs, bitwise ops, irange  "
.Ls_t12:        .asciz "[12/12] Compiled RushAsmProg reuse API .. "

// Test data strings
.Ls_crc_in:     .asciz "hello_rush"
.Ls_ws_in:      .asciz "   \t\nhello"
.Ls_id_in:      .asciz "foo_bar123+1"

// Test Rush scripts
.Ls_s5_arith:   .asciz "1 + 2 * 3 - 4"
.Ls_s5_fma:     .asciz "fn f(a, b, c) { return c + a * b }; f(2.0, 3.0, 5.0)"
.Ls_s5_while:   .asciz "mut s = 0; mut i = 0; while i < 10 { if i % 2 == 0 { s += i }; i += 1 }; s"
.Ls_s5_for:     .asciz "mut s = 0; for i in range_iter(1, 11) { s += i }; s"
.Ls_s5_fib:     .asciz "fn fib(n) { if n <= 1 { return n }; return fib(n-1) + fib(n-2) }; fib(20)"

.Ls_s6_async:   .asciz "async fn sq(x) { return x * x }; await sq(12)"
.Ls_s6_pfib:    .asciz "fn par_fib(n) { if n <= 1 { return n }; if n <= 18 { return par_fib(n-1) + par_fib(n-2) }; let t = spawn par_fib(n-1); let b = par_fib(n-2); return await t + b }; par_fib(26)"
.Ls_s6_race:    .asciz "let t1 = spawn { 100 + 23 }; let t2 = spawn { 200 + 45 }; let r = task_race(t1, t2); await t1; await t2; r"

.Ls_s7_psum:    .asciz "range_iter(0, 100000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | par_sum()"
.Ls_s7_ssum:    .asciz "range_iter(0, 100000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | sum()"
.Ls_s7_pcnt:    .asciz "range_iter(0, 100000) | filter(x => x % 7 == 0) | par_count()"
.Ls_s7_scnt:    .asciz "range_iter(0, 100000) | filter(x => x % 7 == 0) | count()"
.Ls_s7_pfor:    .asciz "let ch = chan(256); par_for(0, 200, i => { send(ch, i) }); close(ch); mut s = 0; mut k = 0; while k < 200 { s += recv(ch); k += 1 }; s"

.Ls_period_0: .asciz "range_iter(7, 94) | map(i => i * 4 + 2) | filter(j => j % 6 == 0) | sum()"
.Ls_period_1: .asciz "range_iter(1, 80) | filter(i => i % 7 != 0) | count()"
.Ls_period_2: .asciz "range_iter(3, 45) | map(t => t * 3 + 2) | sum()"
.Ls_period_3: .asciz "range_iter(1, 32) | map(t => t * 9223372036854775807 + 9) | filter(t => t % 3 == 0) | count()"
.Ls_period_4: .asciz "range_iter(0, 100) | filter(i => i % 5 == 2) | count()"

.Ls_leaf_add: .asciz "fn inc(n) { return n + 1 }; mut i = 0; while i < 1000 { i = inc(i) }; i"
.Ls_leaf_sub: .asciz "fn dec(n) { n - 4095 }; dec(4100)"
.Ls_leaf_other: .asciz "fn f(n) { return 7 - n }; f(3)"
.Ls_mod_0: .asciz "fn f(n) { return range_iter(13, n) | map(x => x * 6 + 4) | filter(y => y % 10 == 0) | sum() }; f(100)"
.Ls_mod_1: .asciz "fn f(n) { return range_iter(17, n) | map(x => x * 6 + 3) | filter(y => y % 10 == 0) | count() }; f(100)"
.Ls_mod_2: .asciz "fn f(n) { return range_iter(0, n) | map(x => x * 0 + 6) | filter(y => y % 3 == 0) | sum() }; f(100)"
.Ls_mod_3: .asciz "fn f(n) { return range_iter(0, n) | map(x => x * 2 + 1) | filter(y => y % 251 == 0) | par_count() }; f(5000)"
.Ls_bound_expr: .asciz "range_iter(1 + 2, 100) | sum()"
.Ls_folded_fn: .asciz "fn f(n) { return n + (range_iter(3, 100) | sum()) }; f(7)"
.Ls_nested_sum: .asciz "fn f(n) { return range_iter(0, n) | sum() }; f(10)"
.Ls_nested_map: .asciz "fn f(n) { return range_iter(0, n) | map(i => i * 2 + 1) | sum() }; f(10)"
.Ls_nested_short: .asciz "fn f(n) { return range_iter(0, n) | filter(i => i % 3 == 0) | count() }; f(10)"
.Ls_nested_spawn: .asciz "fn f() { let t = spawn { 12 }; return await t + 3 }; f()"
.Ls_nested_for: .asciz "fn f() { par_for(0, 4, i => { i + 1 }); return 73 }; f()"
.Ls_s8_e2e:
    .asciz "let ch = chan(16)\nlet p1 = spawn { for i in range_iter(1, 501) { send(ch, i) }; 0 }\nlet p2 = spawn { for i in range_iter(1, 501) { send(ch, i) }; 0 }\nmut s = 0\nmut n = 0\nwhile n < 1000 { s += recv(ch); n += 1 }\nawait p1\nawait p2\nclose(ch)\nif num_threads() >= 2 { s } else { -1 }"
.Ls_s8_cons:
    .asciz "let ch = chan(8)\nlet p1 = spawn { for i in range_iter(1, 101) { send(ch, i) }; 0 }\nlet p2 = spawn { for i in range_iter(101, 201) { send(ch, i) }; 0 }\nlet cons = spawn { mut s = 0; mut v = recv(ch); while v > 0 { s += v; v = recv(ch) }; s }\nawait p1\nawait p2\nclose(ch)\nawait cons"

.Ls_s9_bufs:
    .asciz "mut ib = i64_buf(8)\nbuf_fill(ib, 10)\nib[0] += 5\nib[1] -= 3\nib[2] *= 4\nib[3] /= 2\nib[4] %= 7\nmut dst = i64_buf(8)\nbuf_copy(dst, 2, ib, 0, 5)\nmut fb = f64_buf(4)\nbuf_fill(fb, 2.5)\nfb[1] += 1.5\nmut ub = u8_buf(6)\nbuf_fill(ub, 65)\nub[2] += 2\nmut b0 = i64_buf(0)\nbuf_fill(b0, 9)\nmut b1 = i64_buf(1)\nbuf_fill(b1, 11)\nmut b3 = i64_buf(3)\nbuf_fill(b3, 13)\nmut b5 = i64_buf(5)\nbuf_fill(b5, 17)\nmut b17 = i64_buf(17)\nbuf_fill(b17, 19)\nlet f_ok = (b1[0] == 11 && b3[0] == 13 && b3[2] == 13 && b5[0] == 17 && b5[4] == 17 && b17[0] == 19 && b17[15] == 19 && b17[16] == 19)\nlet bad_n = i64_buf(-5)\nlet bad_hi = i64_buf(1073741825)\nlet ok = (f_ok && len(ib) == 8 && len(bad_n) == 0 && len(bad_hi) == 0 && dst[2] == 15 && dst[3] == 7 && dst[4] == 40 && dst[5] == 5 && dst[6] == 3 && int(fb[1]) == 4 && ub[0] == 65 && ub[2] == 67 && ib[99] == 0)\nif ok { 900 } else { -1 }"

.Ls_s10_str:
    .asciz "mut u = u8_buf(64)\nlet w1 = u8_write_str(u, 0, \"d-\")\nlet w2 = u8_write_int(u, w1, -4096)\nlet w3 = u8_write_str(u, w1 + w2, \" wal note\")\nu8_write_int(u, 40, 0)\nu8_write_str(u, 20, \"xyz\")\nmut b2 = u8_buf(48)\nu8_write_str(b2, 5, \"waX_0123456\")\nu8_write_str(b2, 15, \"wal\")\nu8_write_str(b2, 45, \"end\")\nmut b3 = u8_buf(96)\nbuf_fill(b3, 97)\nu8_write_str(b3, 15, \"waZ\")\nu8_write_str(b3, 63, \"waL\")\nu8_write_str(b3, 70, \"wal\")\nb3[31] = 120\nmut eqb = u8_buf(32)\nu8_write_str(eqb, 0, \"0123456789abcdefghij\")\nlet eq_ok = (u8_eq(eqb, 0, 0, \"\") && u8_eq(eqb, 0, 1, \"0\") && !u8_eq(eqb, 0, 1, \"x\") && u8_eq(eqb, 0, 4, \"0123\") && u8_eq(eqb, 0, 7, \"0123456\") && u8_eq(eqb, 0, 8, \"01234567\") && u8_eq(eqb, 0, 9, \"012345678\") && u8_eq(eqb, 0, 15, \"0123456789abcde\") && u8_eq(eqb, 0, 16, \"0123456789abcdef\") && u8_eq(eqb, 0, 20, \"0123456789abcdefghij\") && !u8_eq(eqb, 0, 20, \"X123456789abcdefghij\") && !u8_eq(eqb, 0, 20, \"0123456789Xbcdefghij\") && !u8_eq(eqb, 0, 20, \"0123456789abcdefghiX\"))\nlet f64_ok = (u8_find(b3, 0, 96, \"wal\") == 70 && u8_find(b3, 63, 96, \"waL\") == 63 && u8_find(b3, 15, 96, \"waZ\") == 15 && u8_find(b3, 71, 96, \"wal\") == -1 && u8_find_byte(b3, 0, 96, 120) == 31 && u8_find_byte(b3, 0, 31, 120) == -1 && u8_find_byte(b3, 31, 32, 120) == 31)\nlet ok1 = (w1 == 2 && w2 == 5 && u[40] == 48 && u8_eq(u, 0, w1 + w2, \"d--4096\"))\nlet f1 = u8_find(u, 0, 30, \"wal\")\nlet f2 = u8_find(u, 0, 30, \"nope\")\nlet fb = u8_find_byte(u, 0, 30, 119)\nlet fb_oob = u8_find_byte(u, 3, 18, 122)\nlet fb_in = u8_find_byte(u, 20, 25, 122)\nlet fe_1 = u8_find(b2, 0, 48, \"z\") == -1 && u8_find(b2, 0, 48, \"X\") == 7\nlet fe_2 = u8_find(b2, 0, 48, \"al\") == 16 && u8_find(b2, 0, 48, \"wal\") == 15\nlet fe_3 = u8_find(b2, 0, 48, \"end\") == 45 && u8_find(b2, 0, 47, \"end\") == -1 && u8_find(b2, 3, 10, \"\") == 3\nlet hok = (u8_hash(u, 0, w1 + w2) == str_hash(\"d--4096\") && hash_i64(42) != 0 && hash_i64(42) == hash_i64(42))\nif eq_ok && f64_ok && ok1 && f1 == 8 && f2 == -1 && fb == 8 && fb_oob == -1 && fb_in == 22 && fe_1 && fe_2 && fe_3 && hok { 1000 } else { -1 }"

.Ls_s11_struct:
    .asciz "struct Item { id: int, score: float, arr: i64_buf }\nfn make_item(n: int, base_s: float) -> Item {\n  mut a = i64_buf(n)\n  for i in irange(0, n) { a[i] = (i << 2) ^ (i & 3) }\n  return Item { id: n, score: base_s * 2.0, arr: a }\n}\nfn sum_item(it: Item) -> int {\n  mut acc: int = (it.id >> 1) + int(it.score)\n  for i in irange(0, it.id) { acc += it.arr[i] }\n  return acc\n}\nmut zero_trip: int = 0\nfor z in irange(5, 5) { zero_trip += 1 }\nfor z in irange(10, 5) { zero_trip += 1 }\nmut brk_s: int = 0\nfor b in irange(0, 10) { if b == 4 { break }; brk_s += b }\nmut nest_s: int = 0\nfor o in irange(0, 3) { for ii in irange(0, 2) { nest_s += o + ii } }\nmut wings = i64_buf(4); wings[0] = 0; wings[1] = 1; wings[2] = 0; wings[3] = 1\nmut cnts = i64_buf(2)\nfor k in irange(0, 4) { cnts[wings[k]] += 1 }\nmut tots = f64_buf(3); tots[0] = 1.5; tots[1] = 2.5; tots[2] = 3.0\nmut fsums = f64_buf(2)\nfor k in irange(0, 3) { let u: int = k % 2; fsums[u] += tots[k] }\nmut oob = i64_buf(2); oob[0] = 11; oob[99] = 55; oob[-1] = 66\nlet m: int = 3; let pm: int = 2; let pv: int = 6; let mv: int = 4\nmut bp = i64_buf(2); bp[0] = 4; bp[1] = 5\nlet s04_ok = (zero_trip == 0 && brk_s == 6 && nest_s == 9 && cnts[0] == 2 && cnts[1] == 2 && int(fsums[0] * 2.0) == 9 && int(fsums[1] * 2.0) == 5 && oob[0] == 11 && oob[1] == 0 && oob[99] == 0 && (pv & pm) == 2 && (pv & pm + 1) == 2 && bp[0] == mv && bp[1] != mv && bp[0] == m + 1)\nlet x = make_item(6, 3.5)\nif s04_ok { sum_item(x) } else { -1 }"

// Keep early and late more than 1 MiB apart. The cold arm also exercises
// a long conditional branch sharing the islands with both spawn addresses.
.Ls_s6_far_thunks:
    .ascii "fn early(n: int) -> int { return n * 3 }; "
    .ascii "fn pad(n: int) -> int { mut x = n; if n < 0 { mut b = i64_buf(1); "
    .rept 16384
    .ascii "b[x]=b[x]+n;"
    .endr
    .ascii " }; return x }; "
    .ascii "fn last(n: int) -> int { let a = spawn early(n); return await a }; "
    .ascii "fn late(n: int) -> int { return n * 7 }; "
    .asciz "let r = early(1) + pad(2) + last(3); let b = spawn late(4); r + await b"

.Ls_reloc_limit:
    .ascii "fn f(n) { return n }; "
    .rept MAX_RELOCS+1
    .ascii "f(1); "
    .endr
    .byte 0
.Ls_s12_reuse:
    .asciz "mut b = i64_buf(100)\nmut zero_ok: int = 1\nfor i in irange(0, 100) {\n  if b[i] != 0 { zero_ok = 0 }\n  b[i] = i + 1\n}\nmut s = 0\nfor i in irange(0, 100) { s += b[i] }\nif zero_ok { s } else { -1 }"
.Ls_s12_large:
    .asciz "mut a1 = i64_buf(80000)\nmut a2 = i64_buf(80000)\nmut big = i64_buf(250000)\na1[79999] = 7\na2[0] = 8\nbig[249999] = 9\na1[79999] + a2[0] + big[249999] + a1[0] + big[0]"

.Lnum_0: .asciz "mut i = -7; while i < 27 { i = i + 1 }; i"
.Lnum_1: .asciz "mut i = 11; while i < 9 { i = i + 1 }; i"
.Lnum_2: .asciz "mut i = 9009; while i > 4095 { i = i - 1 }; i"
.Lnum_3: .asciz "mut i = 10; while i > 16 { i = i - 1 }; i"
.Lnum_4: .asciz "fn down(x) { return x - 1 }; mut i = 10; while i > 5 { i = down(i) }; i"
.Lnum_5: .asciz "fn up(x) { mut y = x; while y < 18 { y = y + 1 }; return y }; up(3) + up(21)"
.Lnum_6: .asciz "mut i = 2; while i < 18 { i = i + 1 }"
.Lnum_7: .asciz "mut i = 1; while i < 8 { i = i + 2 }; i"
.Lnum_8: .asciz "mut i = 1; while i <= 8 { i = i + 1 }; i"
.Lnum_9: .asciz "let j = 12; mut i = 1; while i < 8 { i = j + 1 }; i"
.Lnum_10: .asciz "mut i = 1; while i < 8 { i = i + 1; if i == 4 { break } }; i"
.Lnum_11: .asciz "mut i = 1; mut sum = 0; while i < 8 { i = i + 1; sum += i }; sum"
.Lnum_12: .asciz "mut x = 11; if x > 0 { while x < 40 { x = x + 1 } }; x"
.Lnum_13: .asciz "fn g(n) { if n <= 5 { return n }; return g(n - 2) + g(n - 3) }; g(17)"
.Lnum_14: .asciz "fn h(k) { if k <= 0 { return k }; return h(k-1) + h(k-3) }; h(12)"
.Lnum_15: .asciz "fn z(m) { if m <= 1 { return m }; return z(m-1) + z(m-1) }; z(14)"
.Lnum_16: .asciz "fn r(m) { if m <= 1 { return m }; return r(m-1) + r(m-2) }; r(-2)"
.Lnum_17: .asciz "fn r(m) { if m <= 1 { return m }; return r(m-1) - r(m-2) }; r(11)"
.Lnum_18: .asciz "fn f(n) { if n <= 1 { return 2 }; return f(n-1) + f(n-2) }; f(8)"
.Lnum_19: .asciz "fn f(n) { if n <= 1 { return n }; return f(n-1) + g(n-2) }; fn g(n) { return n + 7 }; f(8)"
.Lnum_20: .asciz "fn t(n) { if n <= 12 { if n <= 1 { return n }; return t(n-1) + t(n-2) }; return n * 100 }; t(8) + t(13)"
.Lnum_21: .asciz "fn t(n) { if n <= 1 { return n }; if n <= 12 { return t(n-1) + t(n-2) }; return n + 3 }; t(12) + t(13)"
.Lnum_22: .asciz "fn t(n) { if n <= 12 { if n <= 1 { return n }; return t(n-1) + t(n-2) }; let task = spawn t(n-1); let b = t(n-2); return await task - b }; t(13)"

.Lnum_records:
    .ascii "fn test_records() { mut b = u8_buf(13); "
    .ascii "let n = u8_write_str(b,0,\"abaaba||z|aba\"); "
    .ascii "if u8_count_records(b, n, 124, \"aba\") != 2 { return -1 }; "
    .ascii "if u8_count_records(b, 6, 124, \"aba\") != 1 { return -2 }; "
    .ascii "if u8_count_records(b, n, 124, \"a|\") != 0 { return -3 }; "
    .ascii "if u8_count_records(b, n, 124, \"\") != 4 { return -4 }; "
    .ascii "if u8_count_records(b, n, 124, \"ba\") != 2 { return -5 }; "
    .ascii "if u8_count_records(b, n, 124, \"z\") != 1 { return -6 }; "
    .ascii "if u8_count_records(b, -1, 124, \"\") != 0 { return -7 }; "
    .ascii "return 7 }; "
    .asciz "test_records()"

.section __DATA_CONST,__const
.p2align 3
.Lnumeric_cases:
    .quad .Lnum_records, 7
    .quad .Lnum_0, 27
    .quad .Lnum_1, 11
    .quad .Lnum_2, 4095
    .quad .Lnum_3, 10
    .quad .Lnum_4, 5
    .quad .Lnum_5, 39
    .quad .Lnum_6, 0
    .quad .Lnum_7, 9
    .quad .Lnum_8, 9
    .quad .Lnum_9, 13
    .quad .Lnum_10, 4
    .quad .Lnum_11, 35
    .quad .Lnum_12, 40
    .quad .Lnum_13, 151
    .quad .Lnum_14, -110
    .quad .Lnum_15, 8192
    .quad .Lnum_16, -2
    .quad .Lnum_17, -1
    .quad .Lnum_18, 68
    .quad .Lnum_19, 71
    .quad .Lnum_20, 1321
    .quad .Lnum_21, 160
    .quad .Lnum_22, 55
    .quad 0, 0

.section __TEXT,__const
.align 3
.Lv4_a:     .double 1.0, 2.0, 3.0, 4.0
.Lv4_b:     .double 5.0, 6.0, 7.0, 8.0
.Lv4_c:     .double 1.5, 2.5, 3.5, 4.5
.Lf16_arr:  .double 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0
.Lf_70:     .double 70.0
.Lf_11:     .double 11.0
.Lf_136:    .double 136.0
.Lf_11_5:   .double 11.5

.section __TEXT,__text,regular,pure_instructions
.align 2

// Helper: eval cstr x0 -> writes RushAsmResult to x1, returns w0 = 0 ok / -1 err
.Leval_cstr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1
    bl _strlen
    mov x1, x0
    mov x0, x19
    mov w2, #0
    mov x3, x20
    bl _rush_asm_eval
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Work-stealing LSE increment job: x0 = uint64_t *counter
.Lws_inc_job:
    mov x9, #1
    ldaddal x9, x10, [x0]
    mov x0, #0
    ret

// MPMC producer job: x0 = RushChannel *ch -> sends 1..1000
.Lmp_prod_job:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, #1
1:
    cmp x20, #1000
    b.gt 2f
    mov x0, x19
    mov x1, x20
    bl _rush_chan_send
    add x20, x20, #1
    b 1b
2:
    mov x0, #0
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// MPMC consumer job: x0 = RushChannel *ch -> returns sum of received values
.Lmp_cons_job:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // ch
    mov x20, #0                 // sum
1:
    mov x0, x19
    add x1, sp, #32             // &val
    mov x2, #1                  // block=1
    bl _rush_chan_recv
    cbz x0, 2f
    ldr x1, [sp, #32]
    add x20, x20, x1
    b 1b
2:
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Print PASS or FAIL depending on w0 == 1, update passed count in x19
.Lreport_case:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cbz w0, 1f
    add x19, x19, #1
    mov w0, #1
    adrp x1, .Ls_pass@PAGE
    add x1, x1, .Ls_pass@PAGEOFF
    bl _rush_write_cstr
    b 2f
1:
    mov w0, #1
    adrp x1, .Ls_fail@PAGE
    add x1, x1, .Ls_fail@PAGEOFF
    bl _rush_write_cstr
2:
    ldp x29, x30, [sp], #16
    ret

.globl _main
_main:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]

    mov x19, #0                 // passed count

    // Header
    mov w0, #1
    adrp x1, .Ls_hdr@PAGE
    add x1, x1, .Ls_hdr@PAGEOFF
    bl _rush_write_cstr

    // =================================================================
    // [1/8] ISA Report & Multi-core Pool
    // =================================================================
    bl _rush_isa_report
    mov w0, #1
    adrp x1, .Ls_t1@PAGE
    add x1, x1, .Ls_t1@PAGEOFF
    bl _rush_write_cstr
    bl _rush_num_threads
    cmp w0, #2
    cset w0, hs
    bl .Lreport_case

    // =================================================================
    // [2/8] Hardware CRC32 & NEON SIMD
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t2@PAGE
    add x1, x1, .Ls_t2@PAGEOFF
    bl _rush_write_cstr

    mov w20, #1                 // ok flag
    adrp x0, .Ls_crc_in@PAGE
    add x0, x0, .Ls_crc_in@PAGEOFF
    mov x1, #10
    bl _rush_crc32_hash
    mov x21, x0
    cbz x21, .Lt2_fail
    adrp x0, .Ls_crc_in@PAGE
    add x0, x0, .Ls_crc_in@PAGEOFF
    mov x1, #10
    bl _rush_crc32_hash
    cmp x0, x21
    b.ne .Lt2_fail

    adrp x0, .Ls_ws_in@PAGE
    add x0, x0, .Ls_ws_in@PAGEOFF
    mov x1, #10
    mov x2, #0
    bl _rush_simd_skip_ws
    cmp x0, #5
    b.ne .Lt2_fail

    adrp x0, .Ls_id_in@PAGE
    add x0, x0, .Ls_id_in@PAGEOFF
    mov x1, #12
    mov x2, #0
    bl _rush_simd_scan_ident
    cmp x0, #10
    b.ne .Lt2_fail

    adrp x0, .Lv4_a@PAGE
    add x0, x0, .Lv4_a@PAGEOFF
    adrp x1, .Lv4_b@PAGE
    add x1, x1, .Lv4_b@PAGEOFF
    bl _rush_simd_vec4_dot
    adrp x0, .Lf_70@PAGE
    add x0, x0, .Lf_70@PAGEOFF
    ldr d1, [x0]
    fcmp d0, d1
    b.ne .Lt2_fail

    // HFA return order and aliasing: (a,b), (a,a), (b,b), (a,c).
    adrp x0, .Lv4_a@PAGE
    add x0, x0, .Lv4_a@PAGEOFF
    adrp x1, .Lv4_b@PAGE
    add x1, x1, .Lv4_b@PAGEOFF
    mov x2, x0
    mov x3, x0
    mov x4, x1
    mov x5, x1
    mov x6, x0
    adrp x7, .Lv4_c@PAGE
    add x7, x7, .Lv4_c@PAGEOFF
    bl _rush_simd_vec4_dot4
    mov x0, #70
    scvtf d4, x0
    fcmp d0, d4
    b.ne .Lt2_fail
    fmov d4, #30.0
    fcmp d1, d4
    b.ne .Lt2_fail
    mov x0, #174
    scvtf d4, x0
    fcmp d2, d4
    b.ne .Lt2_fail
    mov x0, #35
    scvtf d4, x0
    fcmp d3, d4
    b.ne .Lt2_fail

    // vec4_fma: out[1] = 2.5 + 2.0 * 6.0 = 14.5, out[0] = 1.5 + 1.0*5.0 = 6.5
    sub sp, sp, #32
    mov x0, sp
    adrp x1, .Lv4_a@PAGE
    add x1, x1, .Lv4_a@PAGEOFF
    adrp x2, .Lv4_b@PAGE
    add x2, x2, .Lv4_b@PAGEOFF
    adrp x3, .Lv4_c@PAGE
    add x3, x3, .Lv4_c@PAGEOFF
    bl _rush_simd_vec4_fma
    ldr d0, [sp, #0]
    ldr d1, [sp, #8]
    fadd d0, d0, d1             // 6.5 + 14.5 = 21.0
    add sp, sp, #32
    fmov d2, #11.0
    // check d0 == 21.0: actually verify out[1] - out[0] == 8.0 or vec4_sum
    fmov x0, d0
    // double 21.0 = 0x4035000000000000
    movz x1, #0x4035, lsl #48
    cmp x0, x1
    b.ne .Lt2_fail

    adrp x0, .Lf16_arr@PAGE
    add x0, x0, .Lf16_arr@PAGEOFF
    mov x1, #16
    bl _rush_simd_f64_sum
    adrp x0, .Lf_136@PAGE
    add x0, x0, .Lf_136@PAGEOFF
    ldr d1, [x0]
    fcmp d0, d1
    b.eq .Lt2_rep
.Lt2_fail:
    mov w20, #0
.Lt2_rep:
    mov w0, w20
    bl .Lreport_case

    // =================================================================
    // [3/8] LSE Chase-Lev 10k work-stealing pool
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t3@PAGE
    add x1, x1, .Ls_t3@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #96             // [0..63]=group, [64]=counter
    str xzr, [sp, #64]
    mov x0, sp
    bl _rush_group_init

    mov x20, #0                 // i = 0..9999
    adrp x21, .Lws_inc_job@PAGE
    add x21, x21, .Lws_inc_job@PAGEOFF
    add x22, sp, #64
1:
    movz x1, #10000
    cmp x20, x1
    b.hs 2f
    mov x0, sp
    mov x1, x21
    mov x2, x22
    mov x3, #0
    mov x4, #0
    mov x5, #0
    bl _rush_jit_spawn
    add x20, x20, #1
    b 1b
2:
    mov x0, sp
    bl _rush_group_drain
    mov x0, sp
    bl _rush_group_free_tasks
    ldr x0, [sp, #64]
    add sp, sp, #96
    movz x1, #10000
    cmp x0, x1
    cset w0, eq
    bl .Lreport_case

    // =================================================================
    // [4/8] LSE Vyukov MPMC 4P/4C channel
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t4@PAGE
    add x1, x1, .Ls_t4@PAGEOFF
    bl _rush_write_cstr

    mov x0, #64
    bl _rush_chan_create
    mov x20, x0                 // ch

    // Assert empty try_recv == 0
    sub sp, sp, #176            // [0..63]=grp, [64..95]=prods(4*8), [96..127]=cons(4*8), [128..159]=sums(4*8), [160]=tmp
    mov x0, x20
    add x1, sp, #160
    mov x2, #0
    bl _rush_chan_recv
    mov w21, w0                 // should be 0

    mov x0, sp
    bl _rush_group_init

    // Spawn 4 consumers first
    mov x22, #0
    adrp x23, .Lmp_cons_job@PAGE
    add x23, x23, .Lmp_cons_job@PAGEOFF
1:
    cmp x22, #4
    b.hs 2f
    mov x0, sp
    mov x1, x23
    mov x2, x20
    mov x3, #0
    mov x4, #0
    mov x5, #0
    bl _rush_jit_spawn
    add x1, sp, #96
    str x0, [x1, x22, lsl #3]
    add x22, x22, #1
    b 1b
2:
    // Spawn 4 producers
    mov x22, #0
    adrp x23, .Lmp_prod_job@PAGE
    add x23, x23, .Lmp_prod_job@PAGEOFF
3:
    cmp x22, #4
    b.hs 4f
    mov x0, sp
    mov x1, x23
    mov x2, x20
    mov x3, #0
    mov x4, #0
    mov x5, #0
    bl _rush_jit_spawn
    add x1, sp, #64
    str x0, [x1, x22, lsl #3]
    add x22, x22, #1
    b 3b
4:
    // Wait producers
    add x0, sp, #64
    mov x1, #4
    mov x2, #0
    bl _rush_task_all

    // Close channel so consumers drain and exit
    mov x0, x20
    bl _rush_chan_close

    // Wait consumers and collect sums
    add x0, sp, #96
    mov x1, #4
    add x2, sp, #128
    bl _rush_task_all

    // Check total sum == 4 * 500500 = 2002000
    ldr x0, [sp, #128]
    ldr x1, [sp, #136]
    add x0, x0, x1
    ldr x1, [sp, #144]
    add x0, x0, x1
    ldr x1, [sp, #152]
    add x22, x0, x1

    // Assert post-close try_recv == 0
    mov x0, x20
    add x1, sp, #160
    mov x2, #0
    bl _rush_chan_recv
    orr w21, w21, w0            // must still be 0

    mov x0, sp
    bl _rush_group_drain
    mov x0, sp
    bl _rush_group_free_tasks
    mov x0, x20
    bl _rush_chan_free
    add sp, sp, #176

    mov w0, #0
    cbnz w21, .Lt4_rep
    // 2002000 = 0x1E8C50
    movz x1, #0x1E, lsl #16
    movk x1, #0x8C50
    cmp x22, x1
    cset w0, eq
.Lt4_rep:
    bl .Lreport_case

    // =================================================================
    // [5/8] Sync JIT (arithmetic, FMA, if/else, while, for, fib(20))
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t5@PAGE
    add x1, x1, .Ls_t5@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    mov w20, #1

    adrp x0, .Ls_s5_arith@PAGE
    add x0, x0, .Ls_s5_arith@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt5_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, #3
    b.ne .Lt5_fail

    adrp x0, .Ls_s5_fma@PAGE
    add x0, x0, .Ls_s5_fma@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt5_fail
    ldr d0, [sp, #RES_VAL_OFF]
    adrp x0, .Lf_11@PAGE
    add x0, x0, .Lf_11@PAGEOFF
    ldr d1, [x0]
    fcmp d0, d1
    b.ne .Lt5_fail

    adrp x0, .Ls_s5_while@PAGE
    add x0, x0, .Ls_s5_while@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt5_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, #20
    b.ne .Lt5_fail

    adrp x0, .Ls_s5_for@PAGE
    add x0, x0, .Ls_s5_for@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt5_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, #55
    b.ne .Lt5_fail

    adrp x0, .Ls_s5_fib@PAGE
    add x0, x0, .Ls_s5_fib@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt5_fail
    ldr x0, [sp, #RES_VAL_OFF]
    movz x1, #6765
    cmp x0, x1
    b.ne .Lt5_fail
    adrp x21, .Lnumeric_cases@PAGE
    add x21, x21, .Lnumeric_cases@PAGEOFF
.Lcheck_numeric:
    ldp x22, x23, [x21], #16
    cbz x22, .Lt5_done
    mov x0, x22
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lnumeric_failure
    ldp x9, x10, [sp, #RES_TY_OFF]
    cbnz x9, .Lnumeric_failure
    cmp x10, x23
    b.eq .Lcheck_numeric
.Lnumeric_failure:
    mov w0, #2
    mov x1, x22
    bl _rush_write_cstr
.Lt5_fail:
    mov w20, #0
.Lt5_done:
    add sp, sp, #RES_SIZE
    mov w0, w20
    bl .Lreport_case

    // =================================================================
    // [6/8] Multi-core async / spawn / await / par_fib(26) / task_race
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t6@PAGE
    add x1, x1, .Ls_t6@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    mov w20, #1

    adrp x0, .Ls_s6_async@PAGE
    add x0, x0, .Ls_s6_async@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt6_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, #144
    b.ne .Lt6_fail

    adrp x0, .Ls_s6_pfib@PAGE
    add x0, x0, .Ls_s6_pfib@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt6_fail
    ldr x0, [sp, #RES_VAL_OFF]
    // 121393 = 0x1DA31
    movz x1, #0x1, lsl #16
    movk x1, #0xDA31
    cmp x0, x1
    b.ne .Lt6_fail

    adrp x0, .Ls_s6_far_thunks@PAGE
    add x0, x0, .Ls_s6_far_thunks@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt6_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, #42
    b.ne .Lt6_fail

    adrp x0, .Ls_s6_race@PAGE
    add x0, x0, .Ls_s6_race@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt6_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, #123
    b.eq .Lt6_done
    cmp x0, #245
    b.eq .Lt6_done
.Lt6_fail:
    mov w20, #0
.Lt6_done:
    add sp, sp, #RES_SIZE
    mov w0, w20
    bl .Lreport_case

    // =================================================================
    // [7/8] Multi-core par_sum / par_count / par_for parity
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t7@PAGE
    add x1, x1, .Ls_t7@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    mov w20, #1

    adrp x0, .Ls_s7_ssum@PAGE
    add x0, x0, .Ls_s7_ssum@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt7_fail
    ldr x21, [sp, #RES_VAL_OFF]

    adrp x0, .Ls_s7_psum@PAGE
    add x0, x0, .Ls_s7_psum@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt7_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, x21
    b.ne .Lt7_fail

    adrp x0, .Ls_s7_scnt@PAGE
    add x0, x0, .Ls_s7_scnt@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt7_fail
    ldr x21, [sp, #RES_VAL_OFF]

    adrp x0, .Ls_s7_pcnt@PAGE
    add x0, x0, .Ls_s7_pcnt@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt7_fail
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, x21
    b.ne .Lt7_fail

    // Independent answers: both execution modes share the same chunk code.
    .macro check_period script, expected
    adrp x0, \script@PAGE
    add x0, x0, \script@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt7_fail
    ldr x0, [sp, #RES_VAL_OFF]
    mov x1, #\expected
    cmp x0, x1
    b.ne .Lt7_fail
    .endm
    check_period .Ls_period_0, 5742
    check_period .Ls_period_1, 68
    check_period .Ls_period_2, 3045
    check_period .Ls_period_3, 11
    check_period .Ls_period_4, 20
    check_period .Ls_leaf_add, 1000
    check_period .Ls_leaf_sub, 5
    check_period .Ls_leaf_other, 4
    check_period .Ls_mod_0, 5780
    check_period .Ls_mod_1, 0
    check_period .Ls_mod_2, 600
    check_period .Ls_mod_3, 20
    check_period .Ls_bound_expr, 4947
    check_period .Ls_folded_fn, 4954
    check_period .Ls_nested_sum, 45
    check_period .Ls_nested_map, 100
    check_period .Ls_nested_short, 4
    check_period .Ls_nested_spawn, 15
    check_period .Ls_nested_for, 73

    adrp x0, .Ls_s7_pfor@PAGE
    add x0, x0, .Ls_s7_pfor@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, .Lt7_fail
    ldr x0, [sp, #RES_VAL_OFF]
    movz x1, #19900
    cmp x0, x1
    b.eq .Lt7_done
.Lt7_fail:
    mov w20, #0
.Lt7_done:
    add sp, sp, #RES_SIZE
    mov w0, w20
    bl .Lreport_case

    // =================================================================
    // [8/8] End-to-end spawn + chan Rush script
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t8@PAGE
    add x1, x1, .Ls_t8@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    adrp x0, .Ls_s8_e2e@PAGE
    add x0, x0, .Ls_s8_e2e@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    mov w20, w0
    ldr x21, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE

    mov w0, #0
    cbnz w20, 2f
    // 2 * (500 * 501 / 2) = 250500 = 0x3D284
    movz x1, #0x3, lsl #16
    movk x1, #0xD284
    cmp x21, x1
    b.ne 2f

    // Also test spawned consumer drained via await p1; await p2; close(ch); await cons
    sub sp, sp, #RES_SIZE
    adrp x0, .Ls_s8_cons@PAGE
    add x0, x0, .Ls_s8_cons@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    mov w20, w0
    ldr x21, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE
    mov w0, #0
    cbnz w20, 2f
    // 200 * 201 / 2 = 20100 = 0x4E84
    movz x1, #0x4E84
    cmp x21, x1
    cset w0, eq
2:
    bl .Lreport_case

    // =================================================================
    // [9/12] Typed buffers (fill, copy, compound ops, OOB safety)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t9@PAGE
    add x1, x1, .Ls_t9@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    adrp x0, .Ls_s9_bufs@PAGE
    add x0, x0, .Ls_s9_bufs@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    mov w20, w0
    ldr x21, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE
    mov w0, #0
    cbnz w20, 90f
    cmp x21, #900
    cset w0, eq
90:
    bl .Lreport_case

    // =================================================================
    // [10/12] Strings, u8_write_int, u8_find/byte, u8_eq, CRC32
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t10@PAGE
    add x1, x1, .Ls_t10@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    adrp x0, .Ls_s10_str@PAGE
    add x0, x0, .Ls_s10_str@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    mov w20, w0
    ldr x21, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE
    mov w0, #0
    cbnz w20, 100f
    cmp x21, #1000
    cset w0, eq
100:
    bl .Lreport_case

    // =================================================================
    // [11/12] Pointer-based structs, bitwise ops (&, ^, <<, >>), irange
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t11@PAGE
    add x1, x1, .Ls_t11@PAGEOFF
    bl _rush_write_cstr

    sub sp, sp, #RES_SIZE
    adrp x0, .Ls_s11_struct@PAGE
    add x0, x0, .Ls_s11_struct@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    mov w20, w0
    ldr x21, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE
    mov w0, #0
    cbnz w20, 110f
    // id=6 -> (6>>1)=3, score=7.0 -> 3+7=10; i=0..5: (0^0)+(4^1)+(8^2)+(12^3)+(16^0)+(20^1) = 0+5+10+15+16+21 = 67 -> 77
    cmp x21, #77
    cset w0, eq
110:
    bl .Lreport_case

    // =================================================================
    // [12/12] Compiled RushAsmProg reuse API (3x exec + arena reset)
    // =================================================================
    mov w0, #1
    adrp x1, .Ls_t12@PAGE
    add x1, x1, .Ls_t12@PAGEOFF
    bl _rush_write_cstr

    // A missing relocation would leave an unpatched call. Never execute it.
    adrp x20, .Ls_reloc_limit@PAGE
    add x20, x20, .Ls_reloc_limit@PAGEOFF
    mov x0, x20
    bl _strlen
    mov x1, x0
    mov x0, x20
    mov w2, #0
    bl _rush_asm_compile
    cbz x0, 120f
    bl _rush_asm_free
    mov w21, #0
    b 129f
120:
    adrp x20, .Ls_s12_reuse@PAGE
    add x20, x20, .Ls_s12_reuse@PAGEOFF
    mov x0, x20
    bl _strlen
    mov x1, x0
    mov x0, x20
    mov w2, #0
    bl _rush_asm_compile
    mov x20, x0                 // RushAsmProg*
    mov w21, #0
    cbz x20, 129f
    sub sp, sp, #RES_SIZE
    mov w22, #0
    mov w21, #1
121:
    cmp w22, #3
    b.hs 123f
    mov x0, x20
    mov x1, sp
    bl _rush_asm_exec
    cbnz w0, 128f
    ldr x0, [sp, #RES_VAL_OFF]
    movz x1, #5050
    cmp x0, x1
    b.ne 128f
    add w22, w22, #1
    b 121b
123:
    mov x0, x20
    mov x1, #0
    bl _rush_asm_exec
    cmp w0, #-1
    b.ne 128f

    // Three dynamic executions must each see fresh zeroed arena data.
    // Keep the last word as a sentinel for the end of the output slice.
    str xzr, [sp, #24]
    mov x0, x20
    mov x1, sp
    mov x2, #3
    bl _rush_asm_exec_i64_many
    cbnz w0, 128f
    ldp x0, x1, [sp]
    ldp x2, x3, [sp, #16]
    mov x4, #5050
    cmp x0, x4
    ccmp x1, x4, #0, eq
    ccmp x2, x4, #0, eq
    ccmp x3, #0, #0, eq
    b.ne 128f

    // Overflow (>1 MiB) and large (>256 KiB) slab arena test across two evals
    adrp x0, .Ls_s12_large@PAGE
    add x0, x0, .Ls_s12_large@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, 128f
    ldr x0, [sp, #RES_VAL_OFF]
    cmp x0, #24
    b.ne 128f

    adrp x0, .Ls_s12_reuse@PAGE
    add x0, x0, .Ls_s12_reuse@PAGEOFF
    mov x1, sp
    bl .Leval_cstr
    cbnz w0, 128f
    ldr x0, [sp, #RES_VAL_OFF]
    movz x1, #5050
    cmp x0, x1
    b.eq 122f
128:
    mov w21, #0
122:
    add sp, sp, #RES_SIZE
    mov x0, x20
    bl _rush_asm_free
129:
    mov w0, w21
    bl .Lreport_case

    // Summary & exit code
    mov w0, #1
    adrp x1, .Ls_summary@PAGE
    add x1, x1, .Ls_summary@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    mov x1, x19
    bl _rush_write_u64
    mov w0, #1
    adrp x1, .Ls_slash8@PAGE
    add x1, x1, .Ls_slash8@PAGEOFF
    bl _rush_write_cstr

    bl _rush_pool_shutdown
    cmp x19, #12
    cset w0, ne                 // 0 if 12/12, 1 otherwise

    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
