#include <math.h>
#include <stdio.h>
#include <string.h>
#include "rush.h"

typedef char rush_check_result_size[sizeof(RushAsmResult) == 32 ? 1 : -1];
_Static_assert(sizeof(RushAsmBuf) == 24, "RushAsmBuf must be 24 bytes");
_Static_assert(offsetof(RushAsmBuf, data) == 0, "RushAsmBuf.data offset must be 0");
_Static_assert(offsetof(RushAsmBuf, len) == 8, "RushAsmBuf.len offset must be 8");
_Static_assert(offsetof(RushAsmBuf, elem_size) == 16, "RushAsmBuf.elem_size offset must be 16");
_Static_assert(sizeof(RushAsmStr) == 8, "RushAsmStr header must be 8 bytes");
_Static_assert(offsetof(RushAsmStr, len) == 0, "RushAsmStr.len offset must be 0");
_Static_assert(offsetof(RushAsmStr, bytes) == 8, "RushAsmStr.bytes offset must be 8");

// A library caller may combine flags that the CLI filters before compilation.
static int check_io_modes(void) {
    const char source[] = "io_argc()";
    const uint32_t modes[] = {0, RUSH_FLAG_CODE_MODE, RUSH_FLAG_TEST,
                              RUSH_FLAG_CODE_MODE | RUSH_FLAG_TEST};
    for (size_t i = 0; i < sizeof modes / sizeof modes[0]; ++i) {
        for (uint32_t io = 0; io <= RUSH_FLAG_IO; io += RUSH_FLAG_IO) {
            uint32_t flags = io | modes[i];
            RushAsmProg *p = rush_asm_compile(source, sizeof source - 1, flags);
            int allowed = p != NULL;
            if (p) rush_asm_free(p);
            if (allowed != (flags == RUSH_FLAG_IO)) {
                fprintf(stderr, "abi_smoke: io_argc flags=%u allowed=%d\n", flags, allowed);
                return 1;
            }
        }
    }
    return 0;
}

int main(void) {
    if (check_io_modes()) return 10;
    if (rush_abi_version() != RUSH_ABI_VERSION) {
        fprintf(stderr, "abi_smoke: library ABI %d, header %d\n", rush_abi_version(), RUSH_ABI_VERSION);
        return 7;
    }
    RushAsmProg *prog = rush_asm_compile("21 * 2", 6, 0);
    if (!prog) {
        fprintf(stderr, "abi_smoke: rush_asm_compile failed\n");
        return 1;
    }
    RushAsmResult res;
    if (rush_asm_exec(prog, &res) != 0 || res.ok != 0 || res.type != RUSH_TY_INT || res.val_bits != 42u) {
        fprintf(stderr, "abi_smoke: unexpected exec result ok=%lld type=%lld val=%llu\n",
                (long long)res.ok, (long long)res.type, (unsigned long long)res.val_bits);
        rush_asm_free(prog);
        return 2;
    }
    rush_asm_free(prog);

    const double a[4] = {1.0, 2.0, 3.0, 4.0};
    const double b[4] = {1.0, 2.0, 3.0, 4.0};
    const double dot = rush_simd_vec4_dot(a, b);
    if (fabs(dot - 30.0) > 1e-12) {
        fprintf(stderr, "abi_smoke: unexpected dot=%f\n", dot);
        return 3;
    }

    const double a2[8] = {1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0};
    const double b2[8] = {1.0, 2.0, 3.0, 4.0, 1.0, 2.0, 3.0, 4.0};
    double out2[2] = {0.0, 0.0};
    rush_simd_vec4_dot_many(out2, a2, b2, 2);
    if (fabs(out2[0] - 30.0) > 1e-12 || fabs(out2[1] - 70.0) > 1e-12) {
        fprintf(stderr, "abi_smoke: unexpected dot_many=(%f, %f)\n", out2[0], out2[1]);
        return 4;
    }

    const char *sess_src = "fn init() { 10 } fn query(s, x) { s + x }";
    RushSession *sess = rush_asm_session_new(sess_src, strlen(sess_src));
    if (!sess) {
        fprintf(stderr, "abi_smoke: rush_asm_session_new failed\n");
        return 5;
    }
    int64_t sess_out = 0;
    if (rush_asm_session_run(sess, 32, &sess_out) != 0 || sess_out != 42) {
        fprintf(stderr, "abi_smoke: unexpected session result=%lld\n", (long long)sess_out);
        rush_asm_session_free(sess);
        return 6;
    }
    rush_asm_session_free(sess);

    int64_t ramp[4] = {0, 0, 0, 0};
    RushAsmBuf ramp_buf = {ramp, 4, 8};
    int64_t ramp_n = rush_io_ramp64(&ramp_buf, 0, 4, 10, 5, 0);
    if (ramp_n != 4 || ramp[0] != 10 || ramp[1] != 15 || ramp[2] != 20 || ramp[3] != 25) {
        fprintf(stderr, "abi_smoke: unexpected ramp64 n=%lld vals=(%lld,%lld,%lld,%lld)\n",
                (long long)ramp_n, (long long)ramp[0], (long long)ramp[1],
                (long long)ramp[2], (long long)ramp[3]);
        return 8;
    }

    unsigned char rec_data[] = "alpha\nbeta\ngamma\n";
    RushAsmBuf rec_buf = {rec_data, (int64_t)(sizeof(rec_data) - 1), 1};
    _Alignas(RushAsmStr) unsigned char needle_storage[sizeof(RushAsmStr) + 2];
    RushAsmStr *needle = (RushAsmStr *)needle_storage;
    needle->len = 2;
    needle->bytes[0] = 't';
    needle->bytes[1] = 'a';
    int64_t rec_n = rush_asm_u8_count_records(&rec_buf, rec_buf.len, '\n', needle);
    if (rec_n != 1) {
        fprintf(stderr, "abi_smoke: unexpected count_records=%lld\n", (long long)rec_n);
        return 9;
    }

    printf("C ABI smoke passed (RushAsmResult=%zu, RushAsmBuf=%zu, dot=%.1f, dot_many=(%.1f, %.1f), session=%lld, ramp=%lld, records=%lld)\n",
           sizeof(RushAsmResult), sizeof(RushAsmBuf), dot, out2[0], out2[1],
           (long long)sess_out, (long long)ramp_n, (long long)rec_n);
    return 0;
}
