#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/test.c" <<'EOF'
#include "CaptionRing.h"
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
static CaptionRing ring;
enum { Loops = 5120, Block = 960 };
static void *produce(void *ignored) {
    (void)ignored;
    int16_t samples[Block];
    for (int i=0; i<Loops; ++i) {
        for (int j=0;j<Block;j++) samples[j] = (i*Block+j)%32000;
        while (captionWrite(&ring,samples,Block) == 0) {}
    }
    return NULL;
}
int main(void) {
    int16_t silence[CaptionCapacity]={0}, output[1537];
    assert(captionWrite(&ring,silence,CaptionCapacity)==CaptionCapacity);
    assert(captionWrite(&ring,silence,1)==0);
    captionClear(&ring);
    pthread_t thread;
    assert(pthread_create(&thread,NULL,produce,NULL)==0);
    int pos=0;
    while (pos < Loops*Block) {
        int count=(int)captionRead(&ring,output,1537);
        for(int i=0;i<count;++i) assert(output[i] == (pos+i)%32000);
        pos+=count;
    }
    pthread_join(thread,NULL);
    assert(memcmp(ring.samples,silence,sizeof(silence))==0);
    assert(captionRead(&ring,output,1537)==0);
    printf("PASS: %d samples, concurrent producer/consumer, bounded overflow, wrap, zero on read\n",pos);
}
EOF
cc -I Examples/CellUseDemo -Wall -Wextra -Werror -std=c11 -O2 -pthread "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
