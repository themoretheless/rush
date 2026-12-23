#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <libproc.h>
#include <sys/resource.h>
#include <unistd.h>
#define F(n) extern void n(long, void*);
F(fmla_vec)F(fmla_lane)F(fadd_vec)F(fmla_dep)F(fadd_dep)F(fdiv2)F(fsqrt2)F(fdivs)F(ldpq)F(fmla_lane_ld)
static void cyc(uint64_t*c,uint64_t*i){struct rusage_info_v4 r;proc_pid_rusage(getpid(),RUSAGE_INFO_V4,(rusage_info_t*)&r);*c=r.ri_cycles;*i=r.ri_instructions;}
#define T(n) {double best=1e9;for(int k=0;k<9;k++){uint64_t c0,i0,c1,i1;cyc(&c0,&i0);n(2000000,buf);cyc(&c1,&i1);double x=(double)(c1-c0)/2000000;if(x<best)best=x;}printf("%-14s %.2f cycles per 16 ops = %.2f ops/cycle\n",#n,best,16/best);}
int main(){static double buf[64];
T(fmla_vec)T(fmla_lane)T(fmla_lane_ld)T(fadd_vec)T(fmla_dep)T(fadd_dep)T(fdiv2)T(fdivs)T(fsqrt2)T(ldpq)}
