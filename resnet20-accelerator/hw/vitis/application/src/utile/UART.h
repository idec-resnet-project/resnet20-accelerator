#ifndef RESNET20_UART_H
#define RESNET20_UART_H

#include <stddef.h>
#include <stdint.h>

#include "xtime_l.h"

extern XTime uart_image_rx_ticks;

void uart_send_command(uint8_t command);
uint8_t uart_receive_command(void);
void uart_receive_image(uint8_t image[], size_t length);
void uart_send_class(uint8_t predicted);

#endif
