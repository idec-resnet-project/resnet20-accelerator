#ifndef RESNET20_DMA_H
#define RESNET20_DMA_H

#include "xaxidma.h"
#include "xtime_l.h"

enum { BIAS_DMA, FEATURE_DMA, KERNEL_DMA, RESULT_DMA, DMA_COUNT };

typedef struct {
    XAxiDma instance;
    XTime started;
    int timing_active;
} timed_dma_t;

typedef struct {
    XTime init_ticks;
    XTime transfer_ticks[DMA_COUNT];
} dma_profile_t;

extern dma_profile_t dma_profile;

int dma_init(timed_dma_t dma[DMA_COUNT]);
int dma_start(timed_dma_t dma[DMA_COUNT], unsigned int channel, UINTPTR address, u32 length);
int dma_poll(timed_dma_t dma[DMA_COUNT], unsigned int channel);
int dma_wait(timed_dma_t dma[DMA_COUNT], unsigned int required_channel);
void dma_record_pending(timed_dma_t dma[DMA_COUNT]);

#endif
