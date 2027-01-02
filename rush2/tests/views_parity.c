// Run bench/views_parity.sh on macOS arm64. Compare full outputs before timing.
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <math.h>
typedef int64_t I;
typedef uint64_t U;
typedef double D;
typedef struct {void *p; I n,w;} B;
typedef struct {I n; unsigned char data[4096];} S;
typedef struct {D v[4];} Four;
#define BOTH(t,f,...) extern t rush_##f(__VA_ARGS__); extern t rk_##f(__VA_ARGS__)
BOTH(int,abi_version,void);
BOTH(D,simd_vec4_dot,D*,D*);
BOTH(Four,simd_vec4_dot4,D*,D*,D*,D*,D*,D*,D*,D*);
BOTH(void,simd_vec4_dot_many,D*,D*,D*,I);
BOTH(I,asm_vec4_dot_many,B*,B*,B*,I);
BOTH(I,asm_vec4_dot4,B*,B*,B*);
BOTH(void,simd_vec4_add,D*,D*,D*);
BOTH(void,simd_vec4_fma,D*,D*,D*,D*);
BOTH(D,simd_f64_sum,D*,I);
BOTH(U,asm_str_hash,S*);
BOTH(U,asm_u8_hash,B*,I,I);
BOTH(I,asm_str_eq,S*,S*);
BOTH(I,asm_u8_eq,B*,I,I,S*);
BOTH(I,asm_u8_find,B*,I,I,S*);
BOTH(I,asm_u8_find_byte,B*,I,I,I);
BOTH(I,asm_u8_crc32c,B*,I,I,I);
BOTH(I,asm_u8_crc32,B*,I,I,I);
BOTH(I,asm_u8_le,B*,I,I);
BOTH(I,asm_u8_put_le,B*,I,I,I);
BOTH(I,asm_u8_ht_lookup,B*,B*,B*,B*,B*,S*,I);
BOTH(I,io_mask64,B*,I,I,I,I,B*);
BOTH(I,io_compact64,B*,I,I,B*,B*);
BOTH(I,io_top64,B*,B*,I,B*,B*,I);
BOTH(D,io_neumaier,B*,I,I);
BOTH(D,io_dot32,B*,I,I,I);
BOTH(D,io_dot32x,B*,I,B*,I,I);
static U ns(void) {
    struct timespec t;
    assert(!clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t));
    return t.tv_sec*1000000000ULL+t.tv_nsec;
}
static U bits(D x){U v;memcpy(&v,&x,8);return v;}
static D x[4096], y[4096];
static float z[4096];
static I masks[64], numbers[4096];
static S s,t,needle={2,{253,254}};
typedef struct { I ids[4097]; D out[4097]; } Output;
static Output results[2];
static volatile U sink;
static U run(int id,int side,I n,const char **name) {
    Output *r=&results[side];
    B a={x,n,8}, b={y,n,8}, c={r->out,n,8}, d={r->ids,n,8};
    B raw={s.data,n,1}, floats={z,n*4,1}, data={numbers,n,8}, mask={masks,64,8}, dst={r->ids,n,1};
    I k=n<17?n:17;
    I row=0,offset=0;
    static U hash;
    B rows={&row,1,8}, hashes={&hash,1,8}, offsets={&offset,1,8}, lengths={&s.n,1,8};
#define CALL(f,...) (*name=#f,(side ? rk_##f(__VA_ARGS__) : rush_##f(__VA_ARGS__)))
    switch(id) {
    case 0:return CALL(abi_version);
    case 1:return bits(CALL(simd_vec4_dot,x,y));
    case 2:{Four q=CALL(simd_vec4_dot4,x,y,x+4,y+4,x+8,y+8,x+12,y+12);memcpy(r->out,&q,sizeof q);return 4;}
    case 3:CALL(simd_vec4_dot_many,r->out,x,y,n/4);return n/4;
    case 4:return CALL(asm_vec4_dot_many,&c,&a,&b,n/4);
    case 5:return CALL(asm_vec4_dot4,&c,&a,&b);
    case 6:CALL(simd_vec4_add,r->out,x,y);return 4;
    case 7:CALL(simd_vec4_fma,r->out,x,y,x);return 4;
    case 8:return bits(CALL(simd_f64_sum,x,n));
    case 9:hash=CALL(asm_str_hash,&s);return hash;
    case 10:return CALL(asm_u8_hash,&raw,0,n);
    case 11:return CALL(asm_str_eq,&s,&t);
    case 12:return CALL(asm_u8_eq,&raw,0,n,&t);
    case 13:return CALL(asm_u8_find,&raw,0,n,&needle);
    case 14:return CALL(asm_u8_find_byte,&raw,0,n,254);
    case 15:return CALL(asm_u8_crc32c,&raw,0,n,0);
    case 16:return CALL(asm_u8_crc32,&raw,0,n,0);
    case 17:return CALL(asm_u8_le,&raw,0,8);
    case 18:return CALL(asm_u8_put_le,&dst,0,8,12345);
    case 19:return CALL(asm_u8_ht_lookup,&rows,&hashes,&raw,&offsets,&lengths,&s,0);
    case 20:return CALL(io_mask64,&data,0,n,0,1,&d);
    case 21:return CALL(io_compact64,&data,0,n,&mask,&d);
    case 22:return CALL(io_top64,&a,&raw,n,&d,&c,k);
    case 23:return bits(CALL(io_neumaier,&a,0,n));
    case 24:return bits(CALL(io_dot32,&floats,0,0,n));
    case 25:return bits(CALL(io_dot32x,&floats,0,&floats,0,n));
    default:__builtin_trap();
    }
}
int main(void) {
    for(I i=0;i<4096;i++){
        x[i]=(i%47-19)*0.125;y[i]=1.0/(1+i);z[i]=(float)y[i];
        numbers[i]=i%13-6;s.data[i]=i%251;masks[i/64]=0x5555555555555555;
    }
    t=s;
    assert(rk_abi_version()==1);
    S digits={9,"123456789"};B bytes={digits.data,9,1};
    assert(rk_asm_u8_crc32c(&bytes,0,9,0)==0xe3069283);
    assert(rk_asm_u8_crc32(&bytes,0,9,0)==0xcbf43926);
    assert(rk_asm_u8_le(&bytes,8,2)==-1);
    assert(rk_asm_u8_find_byte(&bytes,0,9,'9')==8);
    puts("kernel,n,round,rush1_ns,rush2_ns,result_bits");
    I sizes[]={0,1,3,4,7,8,15,16,17,31,32,63,64,65,127,128,129,1024,4096};
    for(unsigned j=0;j<sizeof sizes/sizeof *sizes;j++){
        I n=sizes[j];s.n=t.n=n;
        for(int id=0;id<26;id++){
            const char *name;
            memset(results,0xa5,sizeof results);
            U a=run(id,0,n,&name),b=run(id,1,n,&name);
            if(a!=b || memcmp(results,results+1,sizeof(Output))){
                fprintf(stderr,"%s differs at %lld\n",name,(long long)n);return 1;
            }
            if(id==19)assert(b==0);
            if(n<1024)continue;
            int reps=2000;
            for(int round=0;round<11;round++){
                double time[2];
                for(int pass=0;pass<2;pass++){
                    int side=(pass+round)%2;
                    U start=ns(),sum=0;
                    for(int r=0;r<reps;r++)sum+=run(id,side,n,&name);
                    time[side]=(double)(ns()-start)/reps;
                    sink=sum;
                }
                printf("%s,%lld,%d,%.3f,%.3f,%llu\n",name,(long long)n,round,time[0],time[1],(unsigned long long)b);
            }
        }
    }
}
