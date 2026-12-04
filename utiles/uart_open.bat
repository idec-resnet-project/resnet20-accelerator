@echo off
if "%~1"=="" (
    echo Usage: %~nx0 COM5 [--baud 115200] [--output hw/uart.log]
    exit /b 1
)

start "UART Monitor" /D "%~dp0.." cmd.exe /d /k "echo Starting UART logger on %~1... & uv run --no-project --with pyserial python utiles\uart_log.py %*"

exit /b 0