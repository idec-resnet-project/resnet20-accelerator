#ifndef __CONFIGURE_H
#define __CONFIGURE_H

#include <stdint.h>

#define RESNET20_WEIGHT_DDR_ADDR 0x1FF00000
#define SNR_PASS_DB               50.0
#define COMPLETION_TIMEOUT_SECONDS 60U

typedef struct instruction_t {
    uint32_t input_enable    : 1;  /* [0] */
    uint32_t output_enable   : 1;  /* [1] */
    uint32_t gap_enable      : 1;  /* [2] */
    uint32_t pooling_enable  : 1;  /* [3] */
    uint32_t relu_enable     : 1;  /* [4] */
    uint32_t residual_enable : 1;  /* [5] */
    uint32_t mac_enable      : 1;  /* [6] */
    uint32_t is_skip         : 1;  /* [7] */
    uint32_t stride   		 : 1;  /* [8] */
    uint32_t padding         : 1;  /* [9] */
    uint32_t width    		 : 6;  /* [15:10] */
    uint32_t height   		 : 6;  /* [21:16] */
    uint32_t channels		 : 6;  /* [27:22] */
    uint32_t reserved        : 4;  /* [31:28], zero on write */
} instruction_t;

#endif
