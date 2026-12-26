#pragma once
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>

// Single producer (RemoteIO), single consumer (the caption pump). Never
// allocate or wait on an audio callback. Keep at most one second of mono PCM.
enum { CaptionCapacity = 48000 };
typedef struct {
    _Atomic(uint64_t) head, tail;
    int16_t samples[CaptionCapacity];
} CaptionRing;

static inline size_t captionWrite(CaptionRing *ring, const int16_t *input, size_t count) {
    uint64_t head = atomic_load_explicit(&ring->head,memory_order_relaxed);
    uint64_t tail = atomic_load_explicit(&ring->tail,memory_order_acquire);
    if (count > CaptionCapacity - (head-tail)) return 0;
    size_t at = head % CaptionCapacity;
    size_t first = count < CaptionCapacity-at ? count : CaptionCapacity-at;
    memcpy(ring->samples+at,input,first*sizeof(*input));
    memcpy(ring->samples,input+first,(count-first)*sizeof(*input));
    atomic_store_explicit(&ring->head,head+count,memory_order_release);
    return count;
}

static inline size_t captionRead(CaptionRing *ring, int16_t *output, size_t capacity) {
    uint64_t tail = atomic_load_explicit(&ring->tail,memory_order_relaxed);
    uint64_t head = atomic_load_explicit(&ring->head,memory_order_acquire);
    size_t count = head-tail < capacity ? head-tail : capacity;
    size_t at = tail % CaptionCapacity;
    size_t first = count < CaptionCapacity-at ? count : CaptionCapacity-at;
    memcpy(output,ring->samples+at,first*sizeof(*output));
    memcpy(output+first,ring->samples,(count-first)*sizeof(*output));
    // Erase consumed audio before the producer may reuse its space.
    memset(ring->samples+at,0,first*sizeof(*output));
    memset(ring->samples,0,(count-first)*sizeof(*output));
    atomic_store_explicit(&ring->tail,tail+count,memory_order_release);
    return count;
}

// Only after AudioOutputUnitStop/Dispose and with the consumer excluded.
static inline void captionClear(CaptionRing *ring) {
    memset(ring->samples,0,sizeof(ring->samples));
    atomic_store(&ring->tail,0);
    atomic_store(&ring->head,0);
}
