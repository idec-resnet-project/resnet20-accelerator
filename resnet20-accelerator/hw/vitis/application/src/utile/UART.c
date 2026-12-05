#include "UART.h"

#include "xparameters.h"
#include "xuartps_hw.h"

XTime uart_image_rx_ticks;

void uart_send_command(uint8_t command)
{
    XUartPs_SendByte(STDOUT_BASEADDRESS, ';');
    XUartPs_SendByte(STDOUT_BASEADDRESS, command);
}

uint8_t uart_receive_command(void)
{
    while (XUartPs_RecvByte(STDIN_BASEADDRESS) != ';') {
    }

    uint8_t command;
    do {
        command = XUartPs_RecvByte(STDIN_BASEADDRESS);
    } while (command == ';');
    return command;
}

void uart_receive_image(uint8_t image[], size_t length)
{
    XTime start, end;

    XTime_GetTime(&start);
    for (size_t i = 0; i < length; ++i)
        image[i] = XUartPs_RecvByte(STDIN_BASEADDRESS);
    XTime_GetTime(&end);
    uart_image_rx_ticks += end - start;
}

void uart_send_class(uint8_t predicted)
{
    XUartPs_SendByte(STDOUT_BASEADDRESS, '0' + predicted);
}
