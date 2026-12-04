#include <string.h>

#include "xaxidma.h"
#include "xil_cache.h"
#include "xil_io.h"
#include "xparameters.h"
#include "xstatus.h"
#include "xtime_l.h"

#include "model.h"
#include "resnet20.h"

#define MODEL_DONE_MASK  0x10000000U
#define MODEL_ERROR_MASK 0x80000000U
#define COMPLETION_TIMEOUT_TICKS ((XTime)COMPLETION_TIMEOUT_SECONDS * COUNTS_PER_SECOND)

static int wait_dma(XAxiDma *dma, int direction)
{
    u32 channel = direction == XAXIDMA_DMA_TO_DEVICE
        ? XAXIDMA_TX_OFFSET : XAXIDMA_RX_OFFSET;
    XTime start, now;

    XTime_GetTime(&start);
    do {
        u32 status = XAxiDma_ReadReg(dma->RegBase, channel + XAXIDMA_SR_OFFSET);
        if (status & XAXIDMA_ERR_ALL_MASK)
            return XST_FAILURE;
        if (status & XAXIDMA_IDLE_MASK)
            return XST_SUCCESS;
        XTime_GetTime(&now);
    } while (now - start < COMPLETION_TIMEOUT_TICKS);

    return XST_FAILURE;
}

int run_model(const int16_t input[], int16_t output[MODEL_OUTPUT_COUNT])
{
    enum { BIAS_DMA, FEATURE_DMA, KERNEL_DMA, RESULT_DMA, DMA_COUNT };
    const u16 device_ids[DMA_COUNT] = {
        XPAR_AXI_DMA_0_DEVICE_ID, XPAR_AXI_DMA_1_DEVICE_ID,
        XPAR_AXI_DMA_2_DEVICE_ID, XPAR_AXI_DMA_3_DEVICE_ID
    };
    const UINTPTR config_addr = XPAR_AXI_BOTTLENECK_0_BASEADDR;
    XAxiDma dma[DMA_COUNT];
    /* Keep the DMA receive buffer on its own Cortex-A9 cache line. */
    int16_t result[16] __attribute__((aligned(32)));
    const u32 result_bytes = MODEL_OUTPUT_COUNT * sizeof(result[0]);
    u32 cin = 0;
    u32 weight_offset = 0;

    for (int i = 0; i < DMA_COUNT; ++i) {
        XAxiDma_Config *config = XAxiDma_LookupConfig(device_ids[i]);
        if (config == NULL || XAxiDma_CfgInitialize(&dma[i], config) != XST_SUCCESS)
            return XST_FAILURE;
    }

    for (size_t i = 0; i < sizeof(instruction) / sizeof(instruction[0]); ++i) {
        const instruction_t *inst = &instruction[i];
        u32 command;

        if (inst->output_enable) {
            Xil_DCacheInvalidateRange((UINTPTR)result, sizeof(result));
            if (XAxiDma_SimpleTransfer(&dma[RESULT_DMA], (UINTPTR)result,
                                     result_bytes, XAXIDMA_DEVICE_TO_DMA) != XST_SUCCESS)
                return XST_FAILURE;
        }

        memcpy(&command, inst, sizeof(command));
        Xil_Out32(config_addr, command);

        if (inst->input_enable) {
            cin = inst->channels + 1;
            u32 feature_bytes = (inst->width + 1) * (inst->height + 1)
                * cin * sizeof(input[0]);
            Xil_DCacheFlushRange((UINTPTR)input, feature_bytes);
            if (XAxiDma_SimpleTransfer(&dma[FEATURE_DMA], (UINTPTR)input,
                                     feature_bytes, XAXIDMA_DMA_TO_DEVICE) != XST_SUCCESS
                || wait_dma(&dma[FEATURE_DMA], XAXIDMA_DMA_TO_DEVICE) != XST_SUCCESS)
                return XST_FAILURE;
        }

        if (inst->mac_enable) {
            u32 cout = inst->channels + 1;
            u32 kernel_bytes = (inst->width + 1) * (inst->height + 1)
                * cin * cout * sizeof(input[0]);
            u32 bias_bytes = cout * sizeof(input[0]);
            UINTPTR kernel_addr = RESNET20_WEIGHT_DDR_ADDR + weight_offset;
            UINTPTR bias_addr = kernel_addr + kernel_bytes;

            if (XAxiDma_SimpleTransfer(&dma[KERNEL_DMA], kernel_addr,
                                     kernel_bytes, XAXIDMA_DMA_TO_DEVICE) != XST_SUCCESS
                || XAxiDma_SimpleTransfer(&dma[BIAS_DMA], bias_addr,
                                         bias_bytes, XAXIDMA_DMA_TO_DEVICE) != XST_SUCCESS
                || wait_dma(&dma[KERNEL_DMA], XAXIDMA_DMA_TO_DEVICE) != XST_SUCCESS
                || wait_dma(&dma[BIAS_DMA], XAXIDMA_DMA_TO_DEVICE) != XST_SUCCESS)
                return XST_FAILURE;

            weight_offset += kernel_bytes + bias_bytes;
            if (!inst->is_skip)
                cin = cout;
        }

        XTime start, now;
        XTime_GetTime(&start);
        for (;;) {
            u32 status = Xil_In32(config_addr);
            if (status & MODEL_ERROR_MASK)
                return XST_FAILURE;
            if (status & MODEL_DONE_MASK)
                break;
            XTime_GetTime(&now);
            if (now - start >= COMPLETION_TIMEOUT_TICKS)
                return XST_FAILURE;
        }

        if (inst->output_enable) {
            if (wait_dma(&dma[RESULT_DMA], XAXIDMA_DEVICE_TO_DMA) != XST_SUCCESS)
                return XST_FAILURE;
            Xil_DCacheInvalidateRange((UINTPTR)result, sizeof(result));
            memcpy(output, result, result_bytes);
        }
    }

    return XST_SUCCESS;
}
