@echo off
if "%~1"=="" (
    echo Usage: %~nx0 COM3 [--baud 115200] [--output resnet20-accelerator/tb/on-board/tb.log]
    exit /b 1
)

start "UART Testbench" /D "%~dp0.." cmd.exe /d /k python resnet20-accelerator\tb\on-board\tb.py %*
exit /b 0
make 