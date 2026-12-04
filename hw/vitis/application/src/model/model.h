#ifndef MODEL_H
#define MODEL_H

#include <stdint.h>
#define MODEL_NAME "ResNet20"

enum { MODEL_OUTPUT_COUNT = 10 };

int run_model(const int16_t input[], int16_t output[MODEL_OUTPUT_COUNT]);

#endif
