#include <math.h>
#include <stdio.h>
#include <string.h>
#include "rush.h"

typedef char rush_check_result_size[sizeof(RushAsmResult) == 32 ? 1 : -1];

int main(void) {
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

    printf("C ABI smoke passed (RushAsmResult=%zu, dot=%.1f, dot_many=(%.1f, %.1f), session=%lld)\n",
           sizeof(RushAsmResult), dot, out2[0], out2[1], (long long)sess_out);
    return 0;
}
