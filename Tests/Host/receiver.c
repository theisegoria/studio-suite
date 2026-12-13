/* Standalone C99 consumer. Clock, output and fixture verification stay outside
 * the poll interval. Count allocator callbacks and direct header heap calls.
 * This guard does not interpose on private system-library allocations. */
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
static unsigned direct;
#define malloc(n) (++direct, malloc(n))
#define calloc(n,z) (++direct, calloc(n,z))
#define realloc(p,n) (++direct, realloc(p,n))
#define free(p) (++direct, free(p))
#include "studiolink.h"
#undef malloc
#undef calloc
#undef realloc
#undef free

#define CHECK(x) do { if (!(x)) { fprintf(stderr,"Host check failed at line %d: %s\n",__LINE__,#x); exit(1); } } while (0)
enum { PROBES=90 };
static uint64_t now(void) {
    struct timespec t;
    CHECK(clock_gettime(CLOCK_MONOTONIC,&t)==0);
    return (uint64_t)t.tv_sec*1000000000u+(uint64_t)t.tv_nsec;
}
static void until(uint64_t deadline) {
    for (;;) {
        uint64_t stamp=now();
        if (stamp>=deadline) break;
        uint64_t left=deadline-stamp;
        struct timespec t={(time_t)(left/1000000000u),(long)(left%1000000000u)};
        if (nanosleep(&t,NULL)==0) break;
        CHECK(errno==EINTR);
    }
}
typedef struct { unsigned opened,closed; } meter;
static void *allocate(void *p,size_t bytes) { ((meter *)p)->opened++; return malloc(bytes); }
static void release(void *p,void *ptr) { ((meter *)p)->closed++; free(ptr); }
static void gate(sl_link *l,int load) {
    uint64_t end=now()+10000000000ull;
    while (load ? (faccessat(l->dir,"ready-A",F_OK,0) || faccessat(l->dir,"ready-B",F_OK,0))
                : faccessat(l->dir,"ready-latency",F_OK,0)) {
        CHECK(now()<end);
        until(now()+500000);
    }
    int fd=openat(l->dir,"go",O_CREAT|O_EXCL|O_WRONLY,0600);
    CHECK(fd>=0 && !close(fd));
}
static void verify(sl_link *l,const sl_ticket *t,int sender,int ordinal,int latency) {
    const char *format=sender ? "io.github.theisegoria.hapticcomposer":"host.fixture";
    char expected[160],actual[160],id[24];
    int n=snprintf(expected,sizeof(expected),"{\"format\":\"%s\",\"schemaVersion\":1,\"ordinal\":%d}",format,ordinal);
    if (latency) snprintf(id,sizeof(id),"probe-%d",ordinal%4);
    else snprintf(id,sizeof(id),"%c-%d",sender?'B':'A',ordinal%16);
    CHECK(!strcmp(id,t->assetId) && t->formatVersion==1 && !strcmp(t->authority,"presentation"));
    CHECK(!strcmp(t->assetKind,sender ? "hapticrules":"facestyle"));
    CHECK(!strcmp(t->tool,sender ? "haptic-composer":"face-animation"));
    CHECK(n>0 && n<(int)sizeof(actual) && t->bytes==(uint64_t)n);
    CHECK(pread(sl_asset_fd(l),actual,(size_t)n,0)==n && !memcmp(actual,expected,(size_t)n));
    CHECK(!sl_ack(l,t->seq+1,"applied","wrong sequence"));
    CHECK(sl_ack(l,t->seq,"applied","fixture verified"));
    CHECK(sl_asset_fd(l)==-1);
}
static void load_test(sl_link *l) {
    sl_ticket t;
    CHECK(sl_poll(l,&t)==SL_IDLE);
    gate(l,1);
    uint64_t start=now(),last[2]={0,0};
    int seen[2]={0,0},changes=0,previous=-1;
    for (uint64_t seq=1;seq<=1000;) {
        int status=sl_poll(l,&t);
        CHECK(now()-start<90000000000ull);
        if (status==SL_IDLE) { until(now()+100000); continue; }
        CHECK(status==SL_READY && t.seq==seq);
        int sender=!strcmp(t.tool,"haptic-composer");
        CHECK(t.seq>last[sender] && seen[sender]<500);
        if (previous>=0 && previous!=sender) changes++;
        previous=sender;
        last[sender]=t.seq;
        verify(l,&t,sender,seen[sender]++,0);
        seq++;
    }
    CHECK(seen[0]==500 && seen[1]==500 && changes>1);
    CHECK(sl_poll(l,&t)==SL_IDLE);
    printf("Load · 1000/1000, 500 per process, %d sender switches, %.3f s including acknowledgements\n",
           changes,(now()-start)*1e-9);
}
static void latency_test(sl_link *l,const char *file) {
    sl_ticket t;
    uint64_t returns[PROBES],idle=0;
    unsigned samples=0, frame=0,misses=0;
    CHECK(sl_poll(l,&t)==SL_IDLE);
    gate(l,0);
    uint64_t start=now();
    for (int i=0;i<PROBES;) {
        CHECK(frame<1200);
        uint64_t deadline=start+(++frame*1000000000ull)/60;
        until(deadline);
        uint64_t before=now();
        int status=sl_poll(l,&t);
        uint64_t after=now();
        if (before-deadline>16666666ull) misses++;
        if (status==SL_IDLE) { idle+=after-before; samples++; continue; }
        CHECK(status==SL_READY && t.seq==(unsigned)i+1);
        returns[i]=after;
        verify(l,&t,0,i++,1);
    }
    CHECK(samples>0 && sl_poll(l,&t)==SL_IDLE);
    printf("60 Hz · %u frames, %u over one frame late, %u idle polls averaging %.3f µs\n",
           frame,misses,samples,idle/(1000.0*samples));
    FILE *out=fopen(file,"w");
    CHECK(out);
    for (int i=0;i<PROBES;i++) fprintf(out,"%" PRIu64 "\n",returns[i]);
    CHECK(!fclose(out));
}
static int compare(const void *a,const void *b) {
    double x=*(const double *)a,y=*(const double *)b;
    return (x>y)-(x<y);
}
static void report(const char *timestamps,const char *returns) {
    FILE *pub=fopen(timestamps,"r"), *got=fopen(returns,"r");
    CHECK(pub && got);
    double delay[PROBES],span=0;
    int under=0;
    uint64_t a,b,c,prior=0;
    for (int i=0;i<PROBES;i++) {
        CHECK(fscanf(pub,"%" SCNu64 " %" SCNu64,&a,&b)==2 && fscanf(got,"%" SCNu64,&c)==1);
        CHECK(a>prior && b>=a && c>=a);
        prior=b;
        double elapsed=(c-a)*1e-6;
        delay[i]=elapsed;
        if (elapsed<100) under++;
        if ((b-a)*1e-6>span) span=(b-a)*1e-6;
    }
    CHECK(fscanf(pub,"%" SCNu64,&a)==EOF && fscanf(got,"%" SCNu64,&a)==EOF);
    fclose(pub); fclose(got);
    qsort(delay,PROBES,sizeof(double),compare);
    printf("Commit rename start to poll return · %.3f ms median, %.3f ms p95, %.3f ms max, %d/%d below 100 ms, max rename bracket %.3f ms\n",
           (delay[44]+delay[45])/2,delay[85],delay[89],under,PROBES,span);
}
int main(int argc,char **argv) {
    CHECK(argc>=3);
    if (!strcmp(argv[1],"report")) { CHECK(argc==4); report(argv[2],argv[3]); return 0; }
    meter counts={0,0};
    sl_allocator allocator={&counts,allocate,release};
    sl_link *l=sl_open(argv[2],&allocator);
    CHECK(l && counts.opened==1);
    sl_ticket t;
    if (!strcmp(argv[1],"load")) load_test(l);
    else if (!strcmp(argv[1],"bad")) {
        CHECK(sl_poll(l,&t)==SL_REJECTED && t.seq==1 && sl_asset_fd(l)<0);
        CHECK(sl_poll(l,&t)==SL_REJECTED && t.seq==2 && sl_asset_fd(l)<0);
        CHECK(sl_poll(l,&t)==SL_IDLE);
    } else { CHECK(argc==4 && !strcmp(argv[1],"latency")); latency_test(l,argv[3]); }
    CHECK(counts.opened==1 && counts.closed==0 && !direct);
    sl_close(l);
    CHECK(counts.closed==1 && !direct);
    l=sl_open(argv[2],&allocator);
    CHECK(l && sl_poll(l,&t)==SL_IDLE); /* Resume beyond every durable acknowledgement. */
    if (!strcmp(argv[1],"load")) {
        uint64_t start=now();
        for (int i=0;i<20000;i++) CHECK(sl_poll(l,&t)==SL_IDLE);
        printf("Idle · 20000 warm polls averaging %.3f µs, zero post-open allocator or direct heap calls\n",
               (now()-start)/2e7);
    }
    sl_close(l);
    CHECK(counts.opened==2 && counts.closed==2 && !direct);
    return 0;
}
