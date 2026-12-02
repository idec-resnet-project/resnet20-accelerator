#include <stdio.h>

void print_progress(double percent, double elapsed_s, double eta_min)
{
    printf("\r[progress] %6.2f%% | total %8.1f min | remain %6.1f min",
           percent, elapsed_s, eta_min);
    fflush(stdout);
}