// Run via bench/packed_parity.sh. Both versions consume the same borrowed views.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef int64_t I;
typedef uint64_t U;
typedef struct { void *p; I n, width; } B;
// Only the unrelated parallel GEMM entry in the legacy object needs this symbol.
void rush_par_try_exec(void) { abort(); }
#define DECL(t, f, ...) extern t rush_##f(__VA_ARGS__); extern t rk_##f(__VA_ARGS__)

DECL(I, io_gather8, B *, B *, B *, I, I, B *, B *, B *);
DECL(I, io_ramp64, B *, I, I, I, I, I);
DECL(I, io_concat8, B *, I, B *, B *);
DECL(I, io_token8, B *, I, I, B *);
DECL(I, io_words8, B *, I, I, B *);
DECL(I, asm_u8_count_records, B *, I, I, const void *);
DECL(I, asm_u8_gram_add, B *, I, I, I, I, B *, B *, B *);
DECL(I, io_scatter32, B *, I, I, B *, I, I);
DECL(double, io_sparse_tile8, B *, I, I, B *, I, I, I);
DECL(I, io_tile8, B *, I, B *, I, I, I);
DECL(I, io_tile8x4, B *, I, B *, I, I, I);
DECL(I, io_matvec8, B *, I, B *, I, I, I, B *, B *);
DECL(I, asm_f32_swiglu, B *, B *, B *);
DECL(I, io_doti8, B *, I, B *, I, I);
DECL(I, io_pack_i8, B *, I, B *, I, I);
DECL(double, io_unit8, B *, I, B *, I, I);
DECL(I, io_normalize32, B *, B *, I, I);
DECL(I, asm_f64_filter_gt, B *, I, B *);
DECL(I, asm_buf_gather, B *, B *, B *, I);
DECL(I, asm_f64_scatter_add, B *, B *, B *, I);
DECL(I, asm_buf_gather2, B *, B *, B *, B *, I);
DECL(I, asm_buf_gather_join3, B *, B *, B *, B *, B *, B *, B *, B *);
DECL(U, crc32_hash, const void *, I);
DECL(I, simd_skip_ws, const void *, I, I);
DECL(I, simd_scan_ident, const void *, I, I);

enum { N = 1024, R = 11 };
static unsigned char text[N*4], spaces[N], ident[N];
static I spans[N+2], ids[N], pairs[N];
static double values[N];
static float floats[N];
static U out[2][3][3*N+8];
static struct { I n; char data[8]; } needle = {2, "ab"};
static B raw, table, index1, flat, token, dense, src, matrix, gate, vals;
static B a, b, c, bytes, words, act, y;
static I n;

static void setup(int size) {
    n = size;
    spans[0] = 1;
    for (I i=0; i<n; i++) {
        spans[i+2] = (i<<32)|1;
        ids[i] = n-1-i;
        pairs[i] = (0x3f800000LL<<32)|i;
        floats[i] = (i%43-21)*0.03125f;
        values[i] = floats[i];
    }
    raw = (B){text,n,1};
    table = (B){spans,n+2,8};
    flat = (B){spans+2,n,8};
    index1 = (B){ids,n,8};
    token = (B){"zz",2,1};
    dense = (B){floats,4*n,1};
    src = (B){pairs,8*n,1};
    matrix = (B){text,4*n,1};
    gate = (B){floats,n,4};
    vals = (B){values,n,8};
    a = (B){out[0][0],n,8};
    b = (B){out[0][1],n,8};
    c = (B){out[0][2],3*n,8};
    bytes = (B){a.p,4*n,1};
    words = (B){a.p,n,1};
    act = (B){a.p,n,4};
    y = (B){a.p,4,8};
}

static U bits(double x) { U v; memcpy(&v,&x,8); return v; }
#define CASE(i,f,...) case i: *name=#f; return side ? rk_##f(__VA_ARGS__) : rush_##f(__VA_ARGS__)
#define FP(i,f,...) case i: *name=#f; return bits(side ? rk_##f(__VA_ARGS__) : rush_##f(__VA_ARGS__))
static U call(int id, int side, const char **name) {
    switch (id) {
    CASE(0,io_gather8,&raw,&table,&index1,0,n,&words,&b,&c);
    CASE(1,io_ramp64,&a,0,n,3,7,13);
    CASE(2,io_concat8,&words,0,&raw,&flat);
    CASE(3,io_token8,&raw,0,n,&token);
    CASE(4,io_words8,&raw,0,n,&a);
    CASE(5,asm_u8_count_records,&raw,n,10,&needle);
    CASE(6,asm_u8_gram_add,&raw,0,n,3,1,&a,&b,&c);
    CASE(7,io_scatter32,&src,0,n,&bytes,0,n);
    FP(8,io_sparse_tile8,&src,0,n,&bytes,0,4,n);
    CASE(9,io_tile8,&raw,0,&bytes,0,4,n);
    CASE(10,io_tile8x4,&matrix,0,&bytes,0,4,n);
    CASE(11,io_matvec8,&raw,0,&matrix,4,4,n,&vals,&y);
    CASE(12,asm_f32_swiglu,&gate,&gate,&act);
    CASE(13,io_doti8,&raw,0,&raw,0,n);
    CASE(14,io_pack_i8,&dense,0,&words,0,n);
    FP(15,io_unit8,&dense,0,&words,0,n);
    CASE(16,io_normalize32,&vals,&bytes,0,n);
    CASE(17,asm_f64_filter_gt,&vals,0,&a);
    CASE(18,asm_buf_gather,&a,&vals,&index1,n);
    CASE(19,asm_f64_scatter_add,&a,&index1,&vals,n);
    CASE(20,asm_buf_gather2,&a,&vals,&index1,&index1,n);
    CASE(21,asm_buf_gather_join3,&a,&b,&c,&vals,&vals,&vals,&index1,&index1);
    CASE(22,crc32_hash,text,n);
    CASE(23,simd_skip_ws,spaces,n,0);
    CASE(24,simd_scan_ident,ident,n,0);
    default: abort();
    }
}

static clockid_t timer = CLOCK_MONOTONIC_RAW;
static U now(void) {
    struct timespec t;
    if (clock_gettime(timer, &t)) abort();
    return t.tv_sec*1000000000ULL+t.tv_nsec;
}
int main(void) {
    if (getenv("RUSH_BENCH_THREAD_CPU")) {
        timer = CLOCK_THREAD_CPUTIME_ID;
        fputs("Timing with CLOCK_THREAD_CPUTIME_ID\n", stderr);
    }
    for (int i=0;i<4*N;i++) text[i]="ab cdef\n"[i%8];
    memset(spaces,' ',N);
    memset(ident,'a',N);
    puts("kernel,round,n,repeats,rush1_ns,rush2_ns,result_bits");
    for (int id=0;id<25;id++) {
        const char *name=NULL;
        for (int r=-4;r<R;r++) {
            int size = r==-4 ? 64 : r==-3 ? 252 : r==-2 ? 516 : N;
            int reps = r< -1 ? 1 : r==-1 ? 100 : 6000;
            U result[2]={0}, elapsed[2];

            for (int k=0;k<2;k++) {
                int s=k^(r&1);
                // Use the very same addresses on both sides, including writes.
                memset(out[0],0,sizeof out[0]);
                setup(size);
                // Gram hash table capacity must be a power of two.
                if (id==6) { a.n=b.n=N; c.n=3*N; }
                U start=now();
                for (int j=0;j<reps;j++) result[s]=call(id,s,&name);
                elapsed[s]=now()-start;
                if (!k) memcpy(out[1],out[0],sizeof out[0]);
            }
            if (result[0]!=result[1] || memcmp(out[0],out[1],sizeof out[0]) ||
                (id!=22 && (I)result[0]<0)) {
                fprintf(stderr,"%s n=%d returned %lld vs %lld or buffers differ\n",
                        name,size,(long long)result[0],(long long)result[1]);
                return 1;
            }
            if (r>=0) printf("%s,%d,%d,%d,%.3f,%.3f,%llx\n",name,r,size,reps,
                elapsed[0]/(double)reps,elapsed[1]/(double)reps,(unsigned long long)result[0]);
        }
    }
}
