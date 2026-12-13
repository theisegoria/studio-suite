/* A complete extended SLB1 transaction or no surface update. */
#include "studiolink.h"
#include <assert.h>

static int sample(int present, const char *alternate) {
    unsigned char bytes[512] = {'S','L','B','1',0,0,0,0};
    const char *paths[] = {"height.u16","manifest.json","scene.gltf",
                           "volume/bricks.json","volume/material.u8","volume/sdf.i16"};
    size_t cursor=8;
    for (int i=0;i<6;i++) if (present & (1<<i)) {
        const char *p=(i==4 && alternate)?alternate:paths[i];
        size_t length=strlen(p);
        assert(cursor+11+length<=sizeof(bytes));
        bytes[4]++;
        bytes[cursor]=(unsigned char)length;
        bytes[cursor+2]=1;
        memcpy(bytes+cursor+10,p,length);
        bytes[cursor+10+length]=1;
        cursor+=11+length;
    }
    sl_bundle bundle;
    return sl_bundle_open(&bundle,bytes,cursor);
}
int main(void) {
    for (int mask=0;mask<64;mask++) {
        int valid=(mask&2) && ((mask&56)==0 || mask==63);
        assert(sample(mask,NULL)==valid);
    }
    assert(!sample(63,"volume/extra.bin"));
    assert(!sample(63,"volume/../mesh"));
    assert(!sample(63,"volume/material.u8/child"));
    assert(!sample(63,"volume/material.u8.bak"));
    puts("SLB1 volume membership checks passed");
    return 0;
}
