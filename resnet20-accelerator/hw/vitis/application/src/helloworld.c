#include <stdint.h>
#include <stdio.h>

#include "platform.h"
#include "xil_printf.h"
#include "xstatus.h"

#include "model/model.h"
#include "utile/DMA.h"
#include "utile/UART.h"

typedef struct {
    unsigned int image_count;
    model_image_timing_t model_total;
} processing_profile_t;

static void send_profile(const processing_profile_t *profile);

int main(void)
{
    static uint8_t image[MODEL_INPUT_COUNT];
    processing_profile_t profile = {0};

    xil_printf("[main] init platform...\n\r");
    init_platform();

    xil_printf("[main] start testbench...\n\r");
    xil_printf("[main] run model\n\r");
    uart_send_command('s');

    for (;;) {
        uint8_t command = uart_receive_command();
        if (command == 'r') {
            send_profile(&profile);
            continue;
        }
        if (command != 'i')
            continue;

        model_image_timing_t timing;
        uint8_t predicted;
        uart_receive_image(image, sizeof(image));
        int status = process_image(image, &predicted, &timing);
        profile.model_total.total_ticks += timing.total_ticks;
        profile.model_total.norm_ticks += timing.norm_ticks;
        profile.model_total.pl_wait_ticks += timing.pl_wait_ticks;
        ++profile.image_count;

        if (status != XST_SUCCESS) {
            uart_send_command('E');
            cleanup_platform();
            return 1;
        }
        uart_send_class(predicted);
    }
}

static void send_timing(const char *label, XTime ticks, unsigned int image_count, XTime total_ticks)
{
    double total_ms = (double)ticks * 1000.0 / COUNTS_PER_SECOND;
    double average_ms = total_ms / image_count;
    char share[16] = "--";
    char line[128];

    if (total_ticks)
        snprintf(share, sizeof(share), "%.3f%%", 100.0 * (double)ticks / total_ticks);

    snprintf(line, sizeof(line), "%-31s %13.4f %13.3f %10s\r\n",
             label, average_ms, total_ms, share);
    xil_printf("%s", line);
}

static void send_profile(const processing_profile_t *profile)
{
    static const char *const dma_names[DMA_COUNT] = {
        [BIAS_DMA] = "    DMA 0 Bias MM2S",
        [FEATURE_DMA] = "    DMA 1 Feature MM2S",
        [KERNEL_DMA] = "    DMA 2 Kernel MM2S",
        [RESULT_DMA] = "    DMA 3 Result S2MM wait"
    };
    static const char divider[] = "----------------------------------------------------------------------\r\n";
    unsigned int image_count = profile->image_count;
    XTime processing_ticks = profile->model_total.total_ticks;
    XTime total_ticks = uart_image_rx_ticks + processing_ticks;

    uart_send_command('r');
    xil_printf("\r\nPS timing report (%u images)\r\n", image_count);
    if (image_count > 0) {
        char header[80];
        snprintf(header, sizeof(header), "%-31s %13s %13s %10s\r\n",
                 "Stage", "Avg (ms/img)", "Total (ms)", "Share");
        xil_printf("%s%s", header, divider);
        send_timing("Total", total_ticks, image_count, total_ticks);
        send_timing("  UART image reception", uart_image_rx_ticks, image_count, total_ticks);
        send_timing("  PS processing total", processing_ticks, image_count, total_ticks);
        send_timing("    Image normalization", profile->model_total.norm_ticks, image_count, total_ticks);
        send_timing("    DMA initialization", dma_profile.init_ticks, image_count, total_ticks);
        for (unsigned int channel = 0; channel < DMA_COUNT; ++channel)
            send_timing(dma_names[channel], dma_profile.transfer_ticks[channel], image_count, total_ticks);
        send_timing("    PL completion wait", profile->model_total.pl_wait_ticks, image_count, total_ticks);
        xil_printf("%s", divider);
        xil_printf("Total includes UART image reception and processing through class selection.\r\n");
        xil_printf("DMA timing ends at idle or error. Result S2MM also waits for PL output.\r\n");
        xil_printf("PL wait measures DONE polling after input DMA waits. Intervals can overlap.\r\n");
    } else {
        xil_printf("No images received.\r\n");
    }
    uart_send_command('d');
    xil_printf("\r\n");
}
