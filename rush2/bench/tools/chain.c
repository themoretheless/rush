#include <stdio.h>
#include <stdint.h>
#include <libproc.h>
#include <sys/resource.h>
#include <unistd.h>
#define F(n) extern double n(double*, long);
F(v1loop)F(short_)F(unroll2)F(unroll4)F(unroll8)F(intv1)F(intun4)
static uint64_t cyc(void){struct rusage_info_v4 r;proc_pid_rusage(getpid(),RUSAGE_INFO_V4,(rusage_info_t*)&r);return r.ri_cycles;}
#define N 10000
#define T(n) {double best=1e9;for(int k=0;k<9;k++){uint64_t c0=cyc();for(int r=0;r<2000;r++)n(buf,N);uint64_t c1=cyc();double x=(double)(c1-c0)/2000/N;if(x<best)best=x;}printf("%-8s %.3f cycles per element\n",#n,best);}
int main(){static double buf[N];for(int i=0;i<N;i++)buf[i]=i;
T(v1loop)T(short_)T(unroll2)T(unroll4)T(unroll8)T(intv1)T(intun4)}
