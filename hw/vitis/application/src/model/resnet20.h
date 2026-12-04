#ifndef __CNN__
#define __CNN__

#include "../configure.h"

#define WEIGHT_FILE "resnet20.bin"

/* Packed register values from the TB model program. Stride and dimensions
 * store value - 1. MAC instructions use kernel dimensions and output channels.
 */
static const instruction_t instruction[] = {
    /* Input and initial convolution */
    {.input_enable = 1,
     .stride = 0, .padding = 0, .width = 31, .height = 31, .channels = 2},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 15},

    /* 16-channel stage */
    {.is_skip = 1,
     .stride = 0, .padding = 0, .width = 31, .height = 31, .channels = 15},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 15},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 15},
    {.is_skip = 1,
     .stride = 0, .padding = 0, .width = 31, .height = 31, .channels = 15},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 15},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 15},
    {.is_skip = 1,
     .stride = 0, .padding = 0, .width = 31, .height = 31, .channels = 15},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 15},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 15},

    /* 32-channel stage */
    {.mac_enable = 1, .is_skip = 1,
     .stride = 1, .padding = 0, .width = 0, .height = 0, .channels = 31},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 1, .padding = 1, .width = 2, .height = 2, .channels = 31},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 31},
    {.is_skip = 1,
     .stride = 0, .padding = 0, .width = 15, .height = 15, .channels = 31},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 31},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 31},
    {.is_skip = 1,
     .stride = 0, .padding = 0, .width = 15, .height = 15, .channels = 31},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 31},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 31},

    /* 64-channel stage */
    {.mac_enable = 1, .is_skip = 1,
     .stride = 1, .padding = 0, .width = 0, .height = 0, .channels = 63},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 1, .padding = 1, .width = 2, .height = 2, .channels = 63},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 63},
    {.is_skip = 1,
     .stride = 0, .padding = 0, .width = 7, .height = 7, .channels = 63},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 63},
    {.relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 63},
    {.is_skip = 1,
     .stride = 0, .padding = 0, .width = 7, .height = 7, .channels = 63},
    {.relu_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 63},
    {.gap_enable = 1, .relu_enable = 1, .residual_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 1, .width = 2, .height = 2, .channels = 63},

    /* Fully connected output */
    {.output_enable = 1, .mac_enable = 1,
     .stride = 0, .padding = 0, .width = 0, .height = 0, .channels = 9},
};

#endif
