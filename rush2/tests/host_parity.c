// All 21 single-owner entry points on macOS ARM64. No Rush 1 runtime needed.
#include <assert.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
typedef int64_t I;
typedef struct {void *p; I n,w;} B;
typedef struct {I n; char data[1024];} S;
#define API(t,name,...) extern t rk_io_##name(__VA_ARGS__)
API(I,mtl_open,void);
API(I,mtl_close,I);
API(S*,mtl_name,I);
API(S*,mtl_error,void);
API(I,mtl_info,I,I);
API(I,mtl_buffer,I,I);
API(I,mtl_upload,I,I,B*,I,I);
API(I,mtl_read,I,I,B*,I,I);
API(I,mtl_compile,I,S*,S*);
API(I,mtl_dispatch_async,I,B*,I,I,I,I);
API(I,mtl_run,I,B*,I,I,I,I);
API(I,mtl_wait,I);
API(B*,mtl_view_u8,I);
API(B*,mtl_view_f64,I);
API(B*,mtl_view_i64,I);
API(I,ort_open,S*,I,I);
API(I,ort_close,I);
API(S*,ort_name,I,I);
API(I,ort_run,I,I,I,B*,B*);
extern void rk_mtl_destroy(void),rk_ort_destroy(void);

static void *worker(void *unused) {
    assert(rk_io_mtl_open()==-22 && rk_io_ort_close(1)==-22);
    return NULL;
}
static void metal(void) {
    I d=rk_io_mtl_open();
    assert(d>0 && rk_io_mtl_name(d)->n>0 && rk_io_mtl_name(-1)->n==0);
    assert(rk_io_mtl_error()->n==0 && rk_io_mtl_buffer(d,0)==-22);
    I a=rk_io_mtl_buffer(d,17);
    assert(a>0 && rk_io_mtl_info(a,0)==2);
    B *f=rk_io_mtl_view_f64(a), *v=rk_io_mtl_view_i64(a);
    assert(f && v && f->n==2 && v->p==f->p);
    double number=3.25;
    memcpy(f->p,&number,8);
    assert(!memcmp(v->p,&number,8));
    assert(!rk_io_mtl_close(a));
    I b=rk_io_mtl_buffer(d,17);
    assert(b>0 && b!=a && rk_io_mtl_info(a,0)==-22);
    B *view=rk_io_mtl_view_u8(b);
    assert(view && view->n==17);
    unsigned char bytes[19]={0};
    B host={bytes,19,1},ids={&b,1,8};
    assert(rk_io_mtl_upload(b,0,&host,1,17)==17);
    S code={0,"kernel void inc(device uchar *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a[i] += 1; }"};
    code.n=strlen(code.data);
    S name={3,"inc"};
    I p=rk_io_mtl_compile(d,&code,&name);
    assert(p>0 && !rk_io_mtl_run(p,&ids,17,1,1,8));
    I t=rk_io_mtl_dispatch_async(p,&ids,17,1,1,8);
    assert(t>0 && rk_io_mtl_close(b)==-22 && rk_io_mtl_read(b,0,&host,1,17)==-22);
    assert(!rk_io_mtl_wait(t) && rk_io_mtl_wait(t)==-22);
    assert(rk_io_mtl_read(b,0,&host,1,17)==17);
    for(int i=1;i<=17;i++) assert(bytes[i]==2);
    assert(!bytes[0] && !bytes[18]);
    assert(!rk_io_mtl_close(d));
    rk_mtl_destroy();
    rk_mtl_destroy();
}
static void ort(S *path) {
    I h=rk_io_ort_open(path,1,0);
    assert(h>0);
    S *name=rk_io_ort_name(h,0);
    assert(name->n==2 && !strcmp(name->data,"in"));
    I data[]={1,-2,3};
    float out[3]={0},want[]={1,-2,3};
    B a={data,3,8},b={out,11,1};
    assert(rk_io_ort_run(h,1,3,&a,&b)==-34);
    b.n=12;
    assert(rk_io_ort_run(h,1,3,&a,&b)==6 && !memcmp(out,want,12));
    assert(!rk_io_ort_close(h) && rk_io_ort_close(h)==-22);
    I h2=rk_io_ort_open(path,1,0);
    assert(h2>0 && h2!=h);
    rk_ort_destroy();
    assert(rk_io_ort_close(h2)==-22);
    rk_ort_destroy();
}
int main(int argc,char **argv) {
    assert(argc==2 && strlen(argv[1])<1024);
    S path={strlen(argv[1])};
    strcpy(path.data,argv[1]);
    pthread_t thread;
    assert(!pthread_create(&thread,NULL,worker,NULL));
    assert(!pthread_join(thread,NULL));
    puts("round,metal_ns,ort_ns");
    for(int i=0;i<6;i++){
        uint64_t t=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        metal();
        uint64_t m=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        ort(&path);
        uint64_t end=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        printf("%d,%llu,%llu\n",i,m-t,end-m);
    }
}
