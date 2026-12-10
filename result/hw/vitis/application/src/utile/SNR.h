#ifndef SNR_H
#define SNR_H

#include <math.h>
#include <stdint.h>

#include "../model/model.h"

static inline double calculate_snr_db(const int16_t actual[MODEL_OUTPUT_COUNT],
                                      const float reference[MODEL_OUTPUT_COUNT])
{
    double signal_power = 0.0;
    double error_power = 0.0;

    for (int i = 0; i < MODEL_OUTPUT_COUNT; ++i) {
        double expected = reference[i];
        double error = expected - actual[i] / 1024.0;
        signal_power += expected * expected;
        error_power += error * error;
    }

    if (signal_power == 0.0)
        return -INFINITY;
    if (error_power == 0.0)
        return INFINITY;

    return 10.0 * log10(signal_power / error_power);
}

#endif
