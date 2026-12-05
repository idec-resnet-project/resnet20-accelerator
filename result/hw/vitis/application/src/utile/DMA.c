#include <stddef.h>

#include "DMA.h"

#include "../configure.h"
#include "xparameters.h"
#include "xstatus.h"

#define COMPLETION_TIMEOUT_TICKS ((XTime)COMPLETION_TIMEOUT_SECONDS * COUNTS_PER_SECOND)

dma_profile_t dma_profile;

int dma_init(timed_dma_t dma[DMA_COUNT])
{
    static const u16 device_ids[DMA_COUNT] = {
        [BIAS_DMA] = XPAR_AXI_DMA_0_DEVICE_ID,
        [FEATURE_DMA] = XPAR_AXI_DMA_1_DEVICE_ID,
        [KERNEL_DMA] = XPAR_AXI_DMA_2_DEVICE_ID,
        [RESULT_DMA] = XPAR_AXI_DMA_3_DEVICE_ID
    };
    XTime start, end;
    int status = XST_SUCCESS;

    XTime_GetTime(&start);
    for (unsigned int channel = 0; channel < DMA_COUNT; ++channel) {
        XAxiDma_Config *config = XAxiDma_LookupConfig(device_ids[channel]);
        if (config == NULL || XAxiDma_CfgInitialize(&dma[channel].instance, config) != XST_SUCCESS) {
            status = XST_FAILURE;
            break;
        }
    }
    XTime_GetTime(&end);
    dma_profile.init_ticks += end - start;
    return status;
}

int dma_start(timed_dma_t dma[DMA_COUNT], unsigned int channel, UINTPTR address, u32 length)
{
    int direction = channel == RESULT_DMA ? XAXIDMA_DEVICE_TO_DMA : XAXIDMA_DMA_TO_DEVICE;
    timed_dma_t *transfer = &dma[channel];

    transfer->timing_active = 1;
    XTime_GetTime(&transfer->started);
    return XAxiDma_SimpleTransfer(&transfer->instance, address, length, direction);
}

static void dma_record(timed_dma_t dma[DMA_COUNT], unsigned int channel, XTime end)
{
    dma_profile.transfer_ticks[channel] += end - dma[channel].started;
    dma[channel].timing_active = 0;
}

int dma_poll(timed_dma_t dma[DMA_COUNT], unsigned int channel)
{
    timed_dma_t *transfer = &dma[channel];
    if (!transfer->timing_active)
        return XST_SUCCESS;

    u32 offset = channel == RESULT_DMA ? XAXIDMA_RX_OFFSET : XAXIDMA_TX_OFFSET;
    u32 status = XAxiDma_ReadReg(transfer->instance.RegBase, offset + XAXIDMA_SR_OFFSET);
    if (status & XAXIDMA_ERR_ALL_MASK)
        return XST_FAILURE;
    if (status & XAXIDMA_IDLE_MASK) {
        XTime now;
        XTime_GetTime(&now);
        dma_record(dma, channel, now);
    }
    return XST_SUCCESS;
}

int dma_wait(timed_dma_t dma[DMA_COUNT], unsigned int required_channel)
{
    XTime start, now;

    XTime_GetTime(&start);
    do {
        /* Observe other active channels while this channel is pending. */
        for (unsigned int channel = 0; channel < DMA_COUNT; ++channel) {
            if (dma_poll(dma, channel) != XST_SUCCESS)
                return XST_FAILURE;
        }
        if (!dma[required_channel].timing_active)
            return XST_SUCCESS;
        XTime_GetTime(&now);
    } while (now - start < COMPLETION_TIMEOUT_TICKS);

    return XST_FAILURE;
}

void dma_record_pending(timed_dma_t dma[DMA_COUNT])
{
    XTime now;
    XTime_GetTime(&now);
    for (unsigned int channel = 0; channel < DMA_COUNT; ++channel) {
        if (dma[channel].timing_active)
            dma_record(dma, channel, now);
    }
}
