#include <string.h>

#include "xil_cache.h"
#include "xil_io.h"
#include "xparameters.h"
#include "xstatus.h"
#include "xtime_l.h"

#include "model.h"
#include "resnet20.h"
#include "../utile/DMA.h"

#define MODEL_DONE_MASK  0x10000000U
#define MODEL_ERROR_MASK 0x80000000U
#define COMPLETION_TIMEOUT_TICKS ((XTime)COMPLETION_TIMEOUT_SECONDS * COUNTS_PER_SECOND)

void normalize(const uint8_t image[MODEL_INPUT_COUNT], int16_t input[MODEL_INPUT_COUNT])
{
    static const double mean[MODEL_INPUT_CHANNELS] = {0.4914, 0.4822, 0.4465};
    static const double stddev[MODEL_INPUT_CHANNELS] = {0.2023, 0.1994, 0.2010};

    for (int ch = 0; ch < MODEL_INPUT_CHANNELS; ++ch) {
        for (int pixel = 0; pixel < MODEL_INPUT_PIXELS_PER_CHANNEL; ++pixel) {
            int i = ch * MODEL_INPUT_PIXELS_PER_CHANNEL + pixel;
            double scaled = (image[i] / 255.0 - mean[ch]) / stddev[ch] * 1024.0;
            input[i] = (int16_t)(scaled + (scaled < 0.0 ? -0.5 : 0.5));
        }
    }
}

static int wait_for_pl(UINTPTR config_addr, timed_dma_t dma[DMA_COUNT],
                       int poll_result, XTime *pl_wait_ticks)
{
    XTime start, now;
    int status = XST_FAILURE;

    XTime_GetTime(&start);
    do {
        if (poll_result && dma_poll(dma, RESULT_DMA) != XST_SUCCESS)
            break;
        u32 pl_status = Xil_In32(config_addr);
        if (pl_status & MODEL_ERROR_MASK)
            break;
        if (pl_status & MODEL_DONE_MASK) {
            status = XST_SUCCESS;
            break;
        }
        XTime_GetTime(&now);
    } while (now - start < COMPLETION_TIMEOUT_TICKS);
    XTime_GetTime(&now);
    *pl_wait_ticks += now - start;
    return status;
}

int run_model(const int16_t input[], int16_t output[MODEL_OUTPUT_COUNT],
              XTime *pl_wait_ticks)
{
    const UINTPTR config_addr = XPAR_AXI_BOTTLENECK_0_BASEADDR;
    timed_dma_t dma[DMA_COUNT] = {0};
    /* Keep the DMA receive buffer on its own Cortex-A9 cache line. */
    int16_t result[16] __attribute__((aligned(32)));
    const u32 result_bytes = MODEL_OUTPUT_COUNT * sizeof(result[0]);
    u32 cin = 0;
    u32 weight_offset = 0;

    *pl_wait_ticks = 0;
    if (dma_init(dma) != XST_SUCCESS)
        return XST_FAILURE;

    for (size_t i = 0; i < sizeof(instruction) / sizeof(instruction[0]); ++i) {
        const instruction_t *inst = &instruction[i];
        u32 command;

        if (inst->output_enable) {
            Xil_DCacheInvalidateRange((UINTPTR)result, sizeof(result));
            if (dma_start(dma, RESULT_DMA, (UINTPTR)result, result_bytes) != XST_SUCCESS)
                goto failed;
        }

        memcpy(&command, inst, sizeof(command));
        Xil_Out32(config_addr, command);

        if (inst->input_enable) {
            cin = inst->channels + 1;
            u32 feature_bytes = (inst->width + 1) * (inst->height + 1)
                * cin * sizeof(input[0]);
            Xil_DCacheFlushRange((UINTPTR)input, feature_bytes);
            if (dma_start(dma, FEATURE_DMA, (UINTPTR)input, feature_bytes) != XST_SUCCESS
                || dma_wait(dma, FEATURE_DMA) != XST_SUCCESS)
                goto failed;
        }

        if (inst->mac_enable) {
            u32 cout = inst->channels + 1;
            u32 kernel_bytes = (inst->width + 1) * (inst->height + 1)
                * cin * cout * sizeof(input[0]);
            u32 bias_bytes = cout * sizeof(input[0]);
            UINTPTR kernel_addr = RESNET20_WEIGHT_DDR_ADDR + weight_offset;
            UINTPTR bias_addr = kernel_addr + kernel_bytes;

            if (dma_start(dma, KERNEL_DMA, kernel_addr, kernel_bytes) != XST_SUCCESS
                || dma_start(dma, BIAS_DMA, bias_addr, bias_bytes) != XST_SUCCESS
                || dma_wait(dma, KERNEL_DMA) != XST_SUCCESS
                || dma_wait(dma, BIAS_DMA) != XST_SUCCESS)
                goto failed;

            weight_offset += kernel_bytes + bias_bytes;
            if (!inst->is_skip)
                cin = cout;
        }

        if (wait_for_pl(config_addr, dma, inst->output_enable, pl_wait_ticks) != XST_SUCCESS)
            goto failed;

        if (inst->output_enable) {
            if (dma_wait(dma, RESULT_DMA) != XST_SUCCESS)
                goto failed;
            Xil_DCacheInvalidateRange((UINTPTR)result, sizeof(result));
            memcpy(output, result, result_bytes);
        }
    }

    return XST_SUCCESS;

failed:
    dma_record_pending(dma);
    return XST_FAILURE;
}

int process_image(const uint8_t image[MODEL_INPUT_COUNT], uint8_t *predicted,
                  model_image_timing_t *timing)
{
    static int16_t input[MODEL_INPUT_COUNT] __attribute__((aligned(32)));
    int16_t output[MODEL_OUTPUT_COUNT];
    XTime start, normalized, finished, pl_wait_ticks;

    XTime_GetTime(&start);
    normalize(image, input);
    XTime_GetTime(&normalized);

    int status = run_model(input, output, &pl_wait_ticks);
    if (status == XST_SUCCESS) {
        uint8_t predicted_class = 0;
        for (int i = 1; i < MODEL_OUTPUT_COUNT; ++i) {
            if (output[i] > output[predicted_class])
                predicted_class = i;
        }
        *predicted = predicted_class;
    }
    XTime_GetTime(&finished);

    *timing = (model_image_timing_t) {
        .total_ticks = finished - start,
        .norm_ticks = normalized - start,
        .pl_wait_ticks = pl_wait_ticks
    };
    return status;
}
