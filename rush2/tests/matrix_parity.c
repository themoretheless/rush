// Compare the numerical kernels with the same worker pool on both sides.
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
typedef int64_t I;
typedef uint64_t U;
typedef struct {void *p; I n,w;} B;
typedef void (*Chunk)(void *,I,I);
extern void rt_par_on(Chunk,void*,I,I,I);
void rush_par_try_exec(void *group,Chunk f,void *env,I start,I end,I grain){
    assert(start==0);
    rt_par_on(f,env,end,grain,0);
}
#define BOTH(t,f,...) extern t rush_##f(__VA_ARGS__); extern t rk_##f(__VA_ARGS__)
BOTH(I,asm_f64_matmul,B*,B*,B*,I,I,I);
BOTH(I,asm_f32_matmul,B*,B*,B*,I,I,I);
BOTH(double,asm_f32_dot,B*,B*);
BOTH(I,asm_f32_matvec,B*,B*,B*,I,I);
BOTH(I,asm_q8_0_matvec,B*,B*,B*,I,I);
BOTH(I,asm_q4_0_matvec,B*,B*,B*,I,I);
BOTH(I,asm_f32_rms_norm,B*,B*,U,B*);
BOTH(I,asm_f32_softmax,B*,B*);
BOTH(I,asm_f32_axpy,B*,B*,U);
BOTH(I,asm_f32_rope,B*,I,I,I,U,I);
#define ARG1 double
#define ARG2 double,double
#define RUSH_MATH(name,n) BOTH(double,math_##name,ARG##n);
#include "math_cases.inc"
#undef RUSH_MATH
static U bits(double x){ U v; memcpy(&v,&x,8); return v; }
static U now(void){
    struct timespec t;assert(!clock_gettime(CLOCK_MONOTONIC_RAW,&t));
    return t.tv_sec*1000000000ULL+t.tv_nsec;
}
static volatile U sink;
static void report(const char *name,int n,int round,double *t){
    printf("%s,%d,%d,%.3f,%.3f\n",name,n,round,t[0],t[1]);
}
static void scalar(void){
    double args[]={-INFINITY,-10,-1,-0.,0.,0x1p-1074,0.25,1.,3.,INFINITY,NAN};
#define INPUT1 x
#define INPUT2 x,0.75
#define RUSH_MATH(name,n) do { \
    for(unsigned i=0;i<sizeof args/sizeof *args;i++){ \
        double x=args[i]; \
        assert(bits(rush_math_##name(INPUT##n))==bits(rk_math_##name(INPUT##n))); \
    } \
    for(int r=0;r<11;r++){double times[2]; \
        for(int p=0;p<2;p++){int side=(r+p)%2;U start=now(),sum=0; \
            for(int j=0;j<65536;j++){double x=(1+(j&4095))/4096.;sum+=bits(side?rk_math_##name(INPUT##n):rush_math_##name(INPUT##n));} \
            times[side]=(now()-start)/65536.;sink=sum; \
        }report("math_"#name,65536,r,times); \
    } \
} while(0);
#include "math_cases.inc"
}
enum {N=32768};
// Keep the guard area and cache-line alignment identical on both sides.
_Alignas(64) static double a[N],b[N],out[2][N+8];
_Alignas(64) static float x[N],y[N],z[2][N+16];
static uint8_t q4[N],q8[N+2048];
static U run(int id,int side,I n,const char **name){
    I rows=n/32;
    B A={a,n,8},B0={b,n,8},C={out[side],n,8};
    B X={x,n,4},Y={y,n,4},Z={z[side],n,4};
    B Q4={q4,rows*18,1},Q8={q8,rows*34,1};
#define CALL(f,...) (*name=#f,(side?rk_##f(__VA_ARGS__):rush_##f(__VA_ARGS__)))
    switch(id){
    case 0:return CALL(asm_f64_matmul,&A,&B0,&C,rows,32,rows<32?rows:32);
    case 1:return CALL(asm_f32_matmul,&X,&Y,&Z,rows,32,rows<32?rows:32);
    case 2:return bits(CALL(asm_f32_dot,&X,&Y));
    case 3:return CALL(asm_f32_matvec,&X,&Y,&Z,rows,32);
    case 4:return CALL(asm_q8_0_matvec,&Q8,&Y,&Z,rows,32);
    case 5:return CALL(asm_q4_0_matvec,&Q4,&Y,&Z,rows,32);
    case 6:return CALL(asm_f32_rms_norm,&X,&Y,bits(1e-5),&Z);
    case 7:return CALL(asm_f32_softmax,&X,&Z);
    case 8:return CALL(asm_f32_axpy,&Z,&Y,bits(0.75));
    case 9:return CALL(asm_f32_rope,&Z,rows,32,3,bits(10000.),n%2);
    default:__builtin_trap();
    }
}
int main(void){
    puts("kernel,n,round,rush1_ns,rush2_ns");
    scalar();
    for(int i=0;i<N;i++){
        a[i]=x[i]=(float)(i%17-8)/16;b[i]=y[i]=(float)(i%11-5)/8;
    }
    for(int i=0;i<N/32;i++){
        q4[i*18+1]=q8[i*34+1]=0x3c;
        for(int j=2;j<34;j++){q8[34*i+j]=i+j;if(j<18)q4[18*i+j]=i+j;}
    }
    int sizes[]={32,63,97,256,1024,16384,32768};
    for(unsigned i=0;i<sizeof sizes/sizeof *sizes;i++){
        int n=sizes[i];
        for(int id=0;id<10;id++){
            const char *name;
            memset(out,0xa5,sizeof out);
            for(int side=0;side<2;side++)memcpy(z[side],x,sizeof x);
            U u=run(id,0,n,&name),v=run(id,1,n,&name);
            if(u!=v || (id!=2 && u!=1) || memcmp(out[0],out[1],sizeof out[0]) || memcmp(z[0],z[1],sizeof z[0])){
                fprintf(stderr,"%s mismatch at %d: %llu %llu\n",name,n,(unsigned long long)u,(unsigned long long)v);return 1;
            }
            if(n!=1024)continue;
            for(int r=0;r<11;r++){
                double times[2];
                for(int p=0;p<2;p++){
                    int side=(p+r)%2;
                    U start=now(),sum=0;
                    int reps=id==8?4096:100;
                    for(int t=0;t<reps;t++)sum+=run(id,side,n,&name);
                    times[side]=(double)(now()-start)/reps;sink=sum;
                }
                report(name,n,r,times);
            }
            assert(!memcmp(z[0],z[1],sizeof z[0]));
        }
    }
}
