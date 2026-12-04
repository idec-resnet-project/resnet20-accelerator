@echo off
if "%~1"=="" (
    echo Usage: %~nx0 COM3 [--baud 115200] [--output tb/on-board/tb.log]
    exit /b 1
)

start "UART Testbench" /D "%~dp0.." cmd.exe /d /k uv run --no-project --with pyserial --with pillow python tb\on-board\tb.py %*

exit /b 0
