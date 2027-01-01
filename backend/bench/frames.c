// SPDX-License-Identifier: MIT
// Permute of are-we-fast-yet by hand, as units that are functions would do it (docs/design/mir-functions.md, section 1): small ints with
// tests of tag and overflow, bounds, a poll, a limit of depth, and a status after each call. gcc -O1 [-DEAGER] [-DINL] frames.c
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#define U(x) __builtin_expect(!!(x),0)
typedef int64_t i64; typedef struct{const void*t;i64*data;i64 size,cap;}L; typedef struct{const void*cls;i64 count,sum;L*v;}O;
typedef struct{const void*fn;const void*ip;i64*base;i64 ret;void*gen,*jret;}F;
volatile char intr; volatile i64 to_step=-1; volatile i64 fr_last=1<<30; i64 file[1<<16]; F frames[4096]; i64 nframes; char fnA,fnB;
typedef struct{i64 v,st;}R;
#ifdef EAGER
#define PUSH(f,shift) do{fr->ip=&fnA+shift; nframes++; fr[1].fn=f; fr[1].base=r+shift; fr[1].ret=shift; fr[1].gen=0; fr[1].jret=0; r[0]=(i64)o; r[1]=n; for(int k=3;k<7;k++) ((volatile i64*)r)[shift+k]=0; }while(0)
#define POP nframes--
#else
#define PUSH(f,shift)
#define POP
#endif
#define POLL if(U(intr)||U(to_step>=0)||U((i64)(fr-frames)>=fr_last)) return (R){0,1}
#ifdef INL
#define SW static inline __attribute__((always_inline))
#else
#define SW __attribute__((noinline))
#endif
SW R swap(O*o,i64 i,i64 j,i64*r,F*fr){
#ifndef INL
 POLL;
#endif
 L*v=o->v; if(U((i|j)&1)||U((uint64_t)(i>>1)>=(uint64_t)v->size)||U((uint64_t)(j>>1)>=(uint64_t)v->size)) return (R){0,2};
 i64 t=v->data[i>>1]; v->data[i>>1]=v->data[j>>1]; v->data[j>>1]=t; return (R){0,0};}
__attribute__((noinline)) R perm(O*o,i64 n,i64*r,F*fr){
 POLL; i64 c; if(U(o->count&1)||U(__builtin_add_overflow(o->count,2,&c))) return (R){0,3}; o->count=c;
 if(n!=2){ i64 m; if(U(__builtin_sub_overflow(n,2,&m))) return (R){0,4};
  PUSH(&fnA,4); R q=perm(o,m,r+4,fr+1); if(U(q.st)) return q; POP;
  for(i64 i=n-4;i>=0;i-=2){ if(U(intr)||U(to_step>=0)) return (R){0,5};
   PUSH(&fnB,4); q=swap(o,m,i,r+4,fr+1); if(U(q.st)) return q; POP;
   PUSH(&fnA,4); q=perm(o,m,r+4,fr+1); if(U(q.st)) return q; POP;
   PUSH(&fnB,4); q=swap(o,m,i,r+4,fr+1); if(U(q.st)) return q; POP; }
 } else { i64 s; if(U(__builtin_mul_overflow(o->sum>>1,62,&s))||U(o->v->size==0)) return (R){0,6}; s+=o->v->data[0]; o->sum=s&131070; }
 return (R){0,0};}
int main(){ double best=1e9; O o; i64 d[7]; L l={0,d,7,8}; o.v=&l; for(int t=0;t<20;t++){ struct timespec a,b; clock_gettime(CLOCK_MONOTONIC,&a);
 for(int k=0;k<300;k++){ o.count=o.sum=0; for(int i=0;i<7;i++)d[i]=2*i; R q=perm(&o,14,file,frames); if(q.st)return 1; }
 clock_gettime(CLOCK_MONOTONIC,&b); double ms=(b.tv_sec-a.tv_sec)*1e3+(b.tv_nsec-a.tv_nsec)/1e6; if(ms<best)best=ms;} printf("%.1f ms  count %ld\n",best,(long)o.count/2);}
