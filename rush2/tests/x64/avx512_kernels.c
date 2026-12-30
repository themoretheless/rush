// Standalone SysV ABI test. Return the failing source line, zero for success.
// Inputs are small integers so reassociation cannot change a correct result.
#if __STDC_HOSTED__
#include <stdio.h>
#endif
typedef long I;
extern void rt_product_f32(I*);
extern void rt_product_f64(I*);
extern I rt_x64_features(void);
extern float rk_dot_f32_avx512(float*, float*, I);
extern float rk_dot_bf16_avx512(unsigned short*, unsigned short*, I);
extern void rk_gemv_f32_avx512(I,I,float*,I,float*,float*);
extern void rk_gemv_f64_avx512(I,I,double*,I,double*,double*);
extern I rt_product_f32_work(I*);
extern I rt_product_f64_work(I*);
extern void rk_gemm_f32_t_avx512(I,I,I,float*,I,float*,I,float*,I,I,I);
extern void rk_gemm_f64_avx512(I,I,I,double*,I,double*,I,double*,I,I);
#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)

static unsigned short bf(float x) {
    union { float x; unsigned u; } v = { x };
    return v.u >> 16;
}

int main(void) {
    static float a[4096],b[4096],c[4096];
    static double x[4096],y[4096],z[4096];
    static unsigned char work[16384];
    static unsigned short u[128],v[128];
    I flags = rt_x64_features();
#if __STDC_HOSTED__
    printf("runtime flags=%#lx\n", (unsigned long)flags);
#endif
    CHECK(flags == rt_x64_features());
    CHECK((flags & 3) == 3); // AVX2 + FMA are the minimum for the fallback.
    for (I i=0;i<4096;i++) {
        x[i]=a[i]=(i*3+i/7)%11-5;
        y[i]=b[i]=(i*7+i/5)%13-6;
        if (i<128) { u[i]=bf(a[i]); v[i]=bf(b[i]); }
    }
    for (I n=0;n<=97;n++) {
        I ld=n+3;
        c[3]=z[3]=333;
        rk_gemv_f32_avx512(3,n,a,ld,b,c);
        rk_gemv_f64_avx512(3,n,x,ld,y,z);
        for (I i=0;i<3;i++) {
            double dot=0;
            for (I k=0;k<n;k++) dot+=x[i*ld+k]*y[k];
            CHECK(c[i]==dot && z[i]==dot);
            if (!i) {
                CHECK(rk_dot_f32_avx512(a,b,n)==dot);
                CHECK(rk_dot_bf16_avx512(u,v,n)==dot);
            }
        }
        CHECK(c[3]==333 && z[3]==333);
    }
    const I sizes[][3]={{1,1,1},{6,32,8},{7,35,13},{13,65,3},{3,8,0},{6,17,5}};
    for (unsigned s=0;s<sizeof sizes/sizeof *sizes;s++)
    for (I beta=0;beta<=1;beta++)
    for (I mode=0;mode<5;mode++) {
        I turn=mode&3;
        I m=sizes[s][0], n=sizes[s][1], k=sizes[s][2];
        I la=(turn&1?m:k)+3, lb=(turn&2?k:n)+2, lc=n+4;
        for (I i=0;i<(m+1)*lc;i++) c[i]=z[i]=23;
        if (mode==4) {
            I rf[]={m,n,k,(I)a,la,(I)b,lb,(I)c,lc,(I)work,beta};
            I rd[]={m,n,k,(I)x,la,(I)y,lb,(I)z,lc,(I)work,beta};
            CHECK(rt_product_f32_work(rf)<=(I)sizeof work);
            CHECK(rt_product_f64_work(rd)<=(I)sizeof work);
            rt_product_f32(rf);
            rt_product_f64(rd);
        } else {
            rk_gemm_f32_t_avx512(m,n,k,a,la,b,lb,c,lc,beta,turn);
            if (!turn) rk_gemm_f64_avx512(m,n,k,x,la,y,lb,z,lc,beta);
        }
        for (I i=0;i<=m;i++) for (I j=0;j<lc;j++) {
            double want=23;
            if (i<m && j<n) {
                want*=beta;
                for (I p=0;p<k;p++)
                    want+=x[turn&1?p*la+i:i*la+p]*y[turn&2?j*lb+p:p*lb+j];
            }
            CHECK(c[i*lc+j]==want);
            if (!turn) CHECK(z[i*lc+j]==want);
        }
    }
    // beta is the initial accumulator, including for the six-row ZMM path.
    // (1 + 2^24) - 2^24 rounds to zero. Adding beta last would return 1.
    for (I i=0;i<12;i++) a[i]=1;
    for (I j=0;j<32;j++) { b[j]=16777216; b[32+j]=-16777216; }
    for (I i=0;i<192;i++) c[i]=1;
    I rec[]={6,32,2,(I)a,2,(I)b,32,(I)c,32,0,1};
    rt_product_f32(rec);
    for (I i=0;i<192;i++) CHECK(c[i]==0);
    return 0;
}
