#include <stdint.h>

#include "platform.h"
#include "xparameters.h"
#include "xstatus.h"
#include "xuartps_hw.h"

#include "model/model.h"

enum {
    CHANNEL_COUNT = 3,
    PIXELS_PER_CHANNEL = 32 * 32,
    IMAGE_BYTES = CHANNEL_COUNT * PIXELS_PER_CHANNEL
};

static void receive_image(uint8_t image[IMAGE_BYTES])
{
    for (int i = 0; i < IMAGE_BYTES; ++i)
        image[i] = XUartPs_RecvByte(STDIN_BASEADDRESS);
}

static void normalize_image(const uint8_t image[IMAGE_BYTES], int16_t input[IMAGE_BYTES])
{
    static const double mean[CHANNEL_COUNT] = {0.4914, 0.4822, 0.4465};
    static const double stddev[CHANNEL_COUNT] = {0.2023, 0.1994, 0.2010};

    for (int ch = 0; ch < CHANNEL_COUNT; ++ch) {
        for (int pixel = 0; pixel < PIXELS_PER_CHANNEL; ++pixel) {
            int i = ch * PIXELS_PER_CHANNEL + pixel;
            double scaled = (image[i] / 255.0 - mean[ch]) / stddev[ch] * 1024.0;
            input[i] = (int16_t)(scaled + (scaled < 0.0 ? -0.5 : 0.5));
        }
    }
}

int main(void)
{
    static uint8_t image[IMAGE_BYTES];
    static int16_t input[IMAGE_BYTES] __attribute__((aligned(32)));
    int16_t output[MODEL_OUTPUT_COUNT];

    init_platform();
    XUartPs_SendByte(STDOUT_BASEADDRESS, 's');

    for (;;) {
        receive_image(image);
        normalize_image(image, input);
        if (run_model(input, output) != XST_SUCCESS) {
            XUartPs_SendByte(STDOUT_BASEADDRESS, 'E');
            cleanup_platform();
            return 1;
        }

        int predicted = 0;
        for (int i = 1; i < MODEL_OUTPUT_COUNT; ++i) {
            if (output[i] > output[predicted])
                predicted = i;
        }
        XUartPs_SendByte(STDOUT_BASEADDRESS, '0' + predicted);
    }
}
