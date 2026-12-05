#ifndef MODEL_H
#define MODEL_H

#include <stdint.h>
#include "xtime_l.h"

#define MODEL_NAME "ResNet20"

enum {
    MODEL_INPUT_CHANNELS = 3,
    MODEL_INPUT_PIXELS_PER_CHANNEL = 32 * 32,
    MODEL_INPUT_COUNT = MODEL_INPUT_CHANNELS * MODEL_INPUT_PIXELS_PER_CHANNEL,
    MODEL_OUTPUT_COUNT = 10
};

typedef struct {
    XTime total_ticks;
    XTime norm_ticks;
    XTime pl_wait_ticks;
} model_image_timing_t;

void normalize(const uint8_t image[MODEL_INPUT_COUNT], int16_t input[MODEL_INPUT_COUNT]);
int run_model(const int16_t input[], int16_t output[MODEL_OUTPUT_COUNT],
              XTime *pl_wait_ticks);
int process_image(const uint8_t image[MODEL_INPUT_COUNT], uint8_t *predicted,
                  model_image_timing_t *timing);

#endif
