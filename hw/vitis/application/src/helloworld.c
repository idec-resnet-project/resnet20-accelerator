#include <math.h>
#include <stdio.h>

#include "platform.h"
#include "xil_printf.h"
#include "xstatus.h"

#include "configure.h"
#include "dummy/ref_IO.h"
#include "model/model.h"
#include "model/resnet20.h"
#include "utile/SNR.h"

int main(void)
{
    int16_t rst[MODEL_OUTPUT_COUNT];
    xil_printf("[main] init FPGA platform...\r\n");
    init_platform();


    xil_printf("[main] Run Testbench (model: %s)...\r\n", MODEL_NAME);
    if (run_model(ref_input, rst) != XST_SUCCESS) {
        puts("FAIL");
        cleanup_platform();
        return 1;
    }

    double snr_db = calculate_snr_db(rst, ref_output);
    int passed = snr_db >= SNR_PASS_DB;
    if (isfinite(snr_db)) {
        int hundredths = (int)(fabs(snr_db) * 100.0 + 0.5);
        xil_printf("[main] SNR: %s%d.%02d dB\r\n", snr_db < 0.0 ? "-" : "",
                   hundredths / 100, hundredths % 100);
    } else {
        const char *value = isnan(snr_db) ? "NaN" : (snr_db < 0.0 ? "-inf" : "+inf");
        xil_printf("[main] SNR: %s dB\r\n", value);
    }
    xil_printf("[main] result: %s (%d)\r\n", passed ? "PASS" : "FAIL", passed);
    cleanup_platform();
    return passed ? 0 : 1;
}
